VERSION := $(shell cat VERSION)
export PATH := $(HOME)/.blood/bin:$(PATH)

.PHONY: bootstrap project mac wasm

bootstrap:
	./scripts/build-core.sh
	$(MAKE) project

project:
	cd Xcode && xcodegen generate --quiet

mac: project
	xcodebuild -quiet -project Xcode/ZeroBlocker.xcodeproj -scheme ZeroBlockerHost_macOS \
		-configuration Release -destination 'generic/platform=macOS' \
		-derivedDataPath build/DerivedData MARKETING_VERSION=$(VERSION) build
	rm -rf build/ZeroBlocker.app
	ditto build/DerivedData/Build/Products/Release/ZeroBlocker.app build/ZeroBlocker.app

wasm:
	./scripts/build-wasm.sh
