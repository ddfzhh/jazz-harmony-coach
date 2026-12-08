# Run the one-request OpenRouter check:  make openrouter-check [MODEL=anthropic/claude-sonnet-4.6]
MODEL ?=

.PHONY: openrouter-check
openrouter-check:
	@xcodebuild -scheme openrouter-check -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData -destination-timeout 5 -quiet build
	@.build/DerivedData/Build/Products/Debug/openrouter-check $(if $(MODEL),--model $(MODEL))
