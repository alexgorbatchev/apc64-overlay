set shell := ["zsh", "-cu"]
setup:
	@swift --version
run: build
	.build/debug/apc64-overlay
build:
	swift build
test:
	swift test
check: test build
	@echo "APC64 Overlay checks passed"
# Re-render the README screenshots into docs/images (deterministic HUD renders, no desktop capture).
readme-images:
	APC64_README_IMAGE_DIR="$PWD/docs/images" swift test --filter testRenderReadmeImagesWhenRequested
