XCODE := $(shell tools/xcode.sh)
ifneq ($(XCODE),)
export DEVELOPER_DIR ?= $(XCODE)/Contents/Developer
endif
# Old make does not pass exported variables to $(shell), and git may need this one.
X = xcodebuild -project WiFiMap.xcodeproj -quiet -allowProvisioningUpdates -allowProvisioningDeviceRegistration $(shell DEVELOPER_DIR='$(DEVELOPER_DIR)' tools/version.sh)
APP = WiFi Map.app

.PHONY: mac phone mac-build phone-build test check project demo
check:
	@xcodebuild -version >/dev/null 2>&1 || { echo "Install Xcode from the App Store, open it once, then try again."; exit 1; }
	@command -v xcodegen >/dev/null || { echo "Run: brew install xcodegen"; exit 1; }
	@python3 tools/setup.py
project: check
	@mkdir -p build/Shortcut
	@xcodegen generate --quiet
mac-build: project
	$(X) -scheme WiFiMapMac -configuration Release -derivedDataPath build/dd-mac build
mac: mac-build
	@# `open` only focuses a running copy, which would keep the old version alive.
	-@pkill -x "WiFi Map" && sleep 1
	open "build/dd-mac/Build/Products/Release/$(APP)"
DEST = generic/platform=iOS
phone-build: project
	@python3 tools/setup.py --phone
	@python3 tools/make-shortcut.py
	@$(X) -scheme WiFiMapPhone -configuration Release -destination '$(DEST)' -derivedDataPath build/dd-ios build
# Building for the plugged-in phone lets Apple register it, which a new account needs.
phone: check
	@ID=$$(python3 tools/install-phone.py) && $(MAKE) phone-build DEST="id=$$ID" && \
	PHONE="$$ID" python3 tools/install-phone.py "build/dd-ios/Build/Products/Release-iphoneos/$(APP)"
test:
	npm test
	python3 -m unittest discover -s tools/test
	cd SurveyKit && xcrun swift test
demo:
	@echo "Open http://localhost:8123/?demo"; python3 -m http.server 8123 --bind 127.0.0.1 -d Viewer
