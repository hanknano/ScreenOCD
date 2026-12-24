#!/bin/bash
# Pictures of the panel with invented displays: scripts/pictures.sh <language> <folder> [--all]. Puts nothing on the screen.
set -euo pipefail
cd "$(dirname "$0")/.."
LANGUAGE="$1"; TO="$2"
mkdir -p "$TO"
W=build/pictures
rm -rf build/pictures
mkdir -p "$W/src" "$W/P.app/Contents/MacOS" "$W/P.app/Contents/Resources"
cp Sources/ScreenOCD/*.swift Sources/ScreenOCDCore/*.swift scripts/Pictures.swift "$W/src/"
sed -i '' '/^import ScreenOCDCore$/d' "$W"/src/*.swift
# What the app keeps to itself, the pictures have to reach.
sed -i '' '/^@main$/,$d' "$W/src/App.swift"
sed -i '' 's/private(set) var rows/var rows/' "$W/src/Controls.swift"
sed -i '' -e 's/private final class Model/final class Model/' -e 's/private struct Sign/struct Sign/' "$W/src/PanelWindow.swift"
sed -i '' 's/private struct HintView/struct HintView/' "$W/src/Hint.swift"
swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macos14.0" -module-name Pictures "$W"/src/*.swift -o "$W/raw"
vtool -set-build-version macos 14.0 "$(xcrun --show-sdk-version)" -replace -output "$W/P.app/Contents/MacOS/P" "$W/raw" 2>/dev/null
cp -R Sources/ScreenOCD/Resources/*.lproj "$W/P.app/Contents/Resources/"
cat > "$W/P.app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>screenocd.pictures</string><key>CFBundleExecutable</key><string>P</string><key>CFBundleDevelopmentRegion</key><string>en</string><key>LSUIElement</key><true/></dict></plist>
P
codesign --force --sign - "$W/P.app" 2>/dev/null
"$W/P.app/Contents/MacOS/P" "$TO" ${3:+"$3"} -AppleLanguages "($LANGUAGE)"
