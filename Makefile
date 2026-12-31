VERSION := $(shell cat VERSION)
COMMIT := $(shell git rev-parse --short HEAD)
export PATH := $(HOME)/.blood/bin:$(PATH)

.PHONY: bootstrap project mac test check-youtube wasm

bootstrap:
	./scripts/build-core.sh
	$(MAKE) project

project:
	cd Xcode && xcodegen generate --quiet

mac: project
	xcodebuild -quiet -project Xcode/ZeroBlocker.xcodeproj -scheme ZeroBlockerHost_macOS \
		-configuration Release -destination 'generic/platform=macOS' \
		-derivedDataPath .build/DerivedData MARKETING_VERSION=$(VERSION) GIT_COMMIT=$(COMMIT) \
		-archivePath .build/ZeroBlocker.xcarchive archive
	rm -rf build/ZeroBlocker.app
	ditto .build/ZeroBlocker.xcarchive/Products/Applications/ZeroBlocker.app build/ZeroBlocker.app

test: project
	xcodebuild -quiet -project Xcode/ZeroBlocker.xcodeproj -scheme ZeroBlockerTests \
		-destination 'platform=macOS,arch=arm64' -derivedDataPath .build/DerivedData test

check-youtube:
	node --test --test-reporter=dot tests/webextension/youtube.test.mjs
	mkdir -p .build
	swiftc -O scripts/check-youtube.swift -o .build/check-youtube
	.build/check-youtube

wasm:
	./scripts/build-wasm.sh
