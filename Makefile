# Run the one-request OpenRouter check:  make openrouter-check [MODEL=openai/gpt-6.2-astra]
MODEL ?=

.PHONY: openrouter-check suggest-check
openrouter-check:
	@xcodebuild -scheme openrouter-check -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData -destination-timeout 5 -quiet build
	@.build/DerivedData/Build/Products/Debug/openrouter-check $(if $(MODEL),--model $(MODEL))

# Send the sample recorded ii-V-I take and print the parsed note sequence:  make suggest-check [MODEL=...]
suggest-check:
	@xcodebuild -scheme openrouter-check -destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData -destination-timeout 5 -quiet build
	@.build/DerivedData/Build/Products/Debug/openrouter-check --suggest $(if $(MODEL),--model $(MODEL)) $(if $(FOLLOWUP),--followup '$(FOLLOWUP)')
