set shell := ["zsh", "-cu"]

app := ".build/PadCoach.app"
# Releases are ad-hoc signed unless a Developer ID identity is supplied.
signing_identity := env("PADCOACH_SIGNING_IDENTITY", "-")

setup:
	@swift --version
run: build
	.build/debug/padcoach
build:
	swift build
test:
	swift test
check: test build
	@echo "PadCoach checks passed"
# Re-render the README screenshots into docs/images (deterministic HUD renders, no desktop capture).
readme-images:
	PADCOACH_README_IMAGE_DIR="$PWD/docs/images" swift test --filter testRenderReadmeImagesWhenRequested

# Build the release app bundle into .build/PadCoach.app; version sets CFBundleShortVersionString.
bundle version="0.0.0":
	swift build -c release --product padcoach
	rm -rf {{ app }}
	mkdir -p {{ app }}/Contents/MacOS {{ app }}/Contents/Resources
	cp "$(swift build -c release --show-bin-path)/padcoach" {{ app }}/Contents/MacOS/
	cp packaging/Info.plist {{ app }}/Contents/Info.plist
	plutil -replace CFBundleShortVersionString -string {{ quote(version) }} {{ app }}/Contents/Info.plist
	plutil -replace CFBundleVersion -string {{ quote(version) }} {{ app }}/Contents/Info.plist
	cp Sources/APC64Kit/Resources/apc64-faceplate.png {{ app }}/Contents/Resources/
	codesign --force --sign {{ quote(signing_identity) }} --timestamp=none {{ app }}
	codesign --verify --strict {{ app }}

# Package the app for a GitHub release into dist/ (asset names stay fixed so install.sh can fetch the latest).
release-archives version:
	just bundle {{ quote(version) }}
	test "$({{ app }}/Contents/MacOS/padcoach --version)" = "padcoach {{ version }}"
	rm -rf dist
	mkdir dist
	tar -czf dist/PadCoach_darwin_arm64.tar.gz -C .build PadCoach.app
	cd dist && shasum -a 256 PadCoach_darwin_arm64.tar.gz > checksums.txt
