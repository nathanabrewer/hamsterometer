# Hamsterometer build helpers.
#
#   make test       unit tests for the measurement and history code
#   make install    build, sign and install to /Applications, then launch
#   make appstore   build the sandboxed (App Store) variant into build/
#   make project    regenerate Hamsterometer.xcodeproj from project.yml
#   make icon       regenerate the app icon PNGs
#
# Signing uses the personal team's (2T95U247C9) Developer ID Application
# certificate. Two copies of it are in the keychain; this hash is the one
# codesign can use non-interactively. List candidates with:
#   security find-identity -v -p codesigning | grep 2T95U247C9
SIGN_ID ?= EC43D1EEB00350BBE12E7CA8404184D5CBC070F9
CONFIG  ?= Release
DERIVED := build/DerivedData
PRODUCT := $(DERIVED)/Build/Products/$(CONFIG)/Hamsterometer.app

.PHONY: project test build appstore install run icon clean

project:
	xcodegen generate

test:
	cd HamsterometerKit && swift test

# Unsandboxed variant for this Mac: same app, plus the top-process list.
build: project
	xcodebuild -project Hamsterometer.xcodeproj -scheme Hamsterometer -configuration $(CONFIG) \
	  -destination 'platform=macOS,arch=arm64' \
	  -derivedDataPath $(DERIVED) CODE_SIGNING_ALLOWED=NO \
	  HAMSTEROMETER_ENTITLEMENTS=Hamsterometer-Direct.entitlements build -quiet
	scripts/sign.sh "$(PRODUCT)" "$(SIGN_ID)" App/Hamsterometer-Direct.entitlements

appstore: project
	xcodebuild -project Hamsterometer.xcodeproj -scheme Hamsterometer -configuration Release \
	  -destination 'generic/platform=macOS' \
	  -derivedDataPath build/AppStore CODE_SIGNING_ALLOWED=NO build -quiet
	scripts/sign.sh build/AppStore/Build/Products/Release/Hamsterometer.app "$(SIGN_ID)" App/Hamsterometer.entitlements

install: build
	-osascript -e 'tell application id "com.nathanabrewer.hamsterometer" to quit' 2>/dev/null
	-pkill -x Hamsterometer
	rm -rf /Applications/Hamsterometer.app
	ditto "$(PRODUCT)" /Applications/Hamsterometer.app
	open /Applications/Hamsterometer.app

run: install

icon:
	swift scripts/make-icon.swift App/Resources/Assets.xcassets/AppIcon.appiconset

clean:
	rm -rf build
