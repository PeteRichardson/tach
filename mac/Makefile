# Tach.app: the live display in a window.
APP        := build/DerivedData/Build/Products/Release/Tach.app
INSTALLED  := /Applications/Tach.app
XCODEBUILD := xcodebuild -quiet -project Tach.xcodeproj -scheme Tach -derivedDataPath build/DerivedData

.PHONY: app test install project icon clean

app: project
	$(XCODEBUILD) -configuration Release build

test: project
	$(XCODEBUILD) test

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
