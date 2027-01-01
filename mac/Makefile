# Tach.app, the live display in a window, and tachd, which sends the data to the USB device.
APP        := build/DerivedData/Build/Products/Release/Tach.app
INSTALLED  := /Applications/Tach.app
QUIET      := -quiet
XCODEBUILD := xcodebuild $(QUIET) -project Tach.xcodeproj -scheme Tach -derivedDataPath build/DerivedData

.PHONY: app daemon test install project icon clean

app: project
	$(XCODEBUILD) -configuration Release build

test: project
	$(XCODEBUILD) $(XCODEFLAGS) test

# tachd, for the USB device. This needs only the Xcode command line tools.
daemon:
	mkdir -p build
	swiftc -O -swift-version 6 -target $(shell uname -m)-apple-macos15.0 -o build/tachd \
		Daemon/*.swift Shared/Samplers.swift Shared/DataLine.swift

# Quit Tach before you install.
install: app
	rm -rf $(INSTALLED)
	ditto $(APP) $(INSTALLED)

project:
	xcodegen generate --quiet

# Draw the app icon again. The PNG files are in git.
icon:
	swift Scripts/make-icon.swift App/Assets.xcassets/AppIcon.appiconset

clean:
	rm -rf build Tach.xcodeproj
