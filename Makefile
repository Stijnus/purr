# Purr — a native macOS app built with Xcode.
#
# `make` builds the Release app and refreshes build/Purr.app. Keeping this
# standard entry point means the app builds the same way from a terminal, from
# an IDE, and from Craft Anything's build check (which recognizes `make`).

PROJECT := Purr.xcodeproj
SCHEME := Purr
CONFIG := Release
DERIVED := .build-release
APP := build/Purr.app
BUILT := $(DERIVED)/Build/Products/$(CONFIG)/Purr.app

.PHONY: all build install test clean icon release art

all: build

build:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) \
		-configuration $(CONFIG) -derivedDataPath $(DERIVED) \
		ARCHS=arm64 ONLY_ACTIVE_ARCH=NO build
	@mkdir -p build
	@rm -rf "$(APP)"
	ditto "$(BUILT)" "$(APP)"
	@./scripts/sign-local.sh "$(APP)"
	@echo "Built $(APP)"

# Build, sign with a stable local identity, install into /Applications, and relaunch.
install: build
	@osascript -e 'tell application "Purr" to quit' 2>/dev/null || true
	@sleep 1
	@rm -rf /Applications/Purr.app
	@ditto "$(APP)" /Applications/Purr.app
	@codesign --verify --deep --strict /Applications/Purr.app
	@open /Applications/Purr.app
	@echo "Installed /Applications/Purr.app"

test: build
	"$(APP)/Contents/MacOS/Purr" --self-test
	"$(APP)/Contents/MacOS/Purr" --integration-test

clean:
	rm -rf "$(DERIVED)" "$(APP)" dist

# Regenerate every AppIcon size from scripts/make_icon.swift.
icon:
	swift scripts/make_icon.swift Purr/Resources/Assets.xcassets/AppIcon.appiconset

# Signed app, DMG, zip and SHA-256 checksums in dist/. See scripts/release.sh.
release:
	./scripts/release.sh

# Re-capture the README screenshots and redraw the brand assets.
# Needs a logged-in GUI session and Pillow; your settings are restored afterwards.
art:
	./scripts/capture_screenshots.sh
