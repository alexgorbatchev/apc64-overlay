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
