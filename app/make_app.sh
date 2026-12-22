#!/bin/zsh
# Builds Swoop and puts it in ~/Applications. Signed with the same certificate each time, so macOS keeps its permissions.
set -e
cd "${0:A:h}"
mkdir -p .build
swift build -c release > .build/release.log 2>&1 || { grep -E "error:" .build/release.log | head; exit 1; }
A=dist/Swoop.app; mkdir -p $A/Contents/MacOS $A/Contents/Resources
cp .build/release/Swoop $A/Contents/MacOS/Swoop; cp ../prompt.txt AppIcon.icns $A/Contents/Resources/
for b in .build/release/*.bundle(N); do cp -R $b $A/Contents/Resources/; done
cat > $A/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.isaacm2020.swoop</string>
<key>CFBundleName</key><string>Swoop</string>
<key>CFBundleExecutable</key><string>Swoop</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.4</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Swoop turns your voice into text on this Mac. No sound is saved or sent. Only the words of what you ask go to the AI.</string>
<key>NSAppleEventsUsageDescription</key><string>Swoop plays and pauses Spotify, and closes browser tabs when you ask.</string>
</dict></plist>
P
security find-identity -v -p codesigning | grep -q "Apple Development" && ID="Apple Development" || ID="-"      # "-": no certificate, macOS asks for permissions again after each build
codesign --force --deep --sign "$ID" $A 2>&1 | grep -v "replacing" || true
codesign --verify $A
mkdir -p ~/Applications && ditto $A ~/Applications/Swoop.app && echo "Installed ~/Applications/Swoop.app"
