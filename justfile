set shell := ["zsh", "-cu"]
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
