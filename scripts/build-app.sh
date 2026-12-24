#!/bin/bash
# Builds build/ScreenOCD.app. SIGN_ID="Developer ID Application: …" signs for release; without it macOS asks before the first start.
# RELEASE=1 builds for both kinds of processor and packs build/ScreenOCD.zip.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-1.0.1}"
ARCHS=(); [ -n "${RELEASE:-}" ] && ARCHS=(--arch arm64 --arch x86_64)
swift build -c release --product ScreenOCD ${ARCHS[@]+"${ARCHS[@]}"}
APP=build/ScreenOCD.app
rm -rf build/ScreenOCD.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# SwiftPM marks the program as built for the oldest system it runs on, and macOS then draws the controls of that time.
vtool -set-build-version macos 14.0 "$(xcrun --show-sdk-version)" -replace -output "$APP/Contents/MacOS/ScreenOCD" "$(swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)/ScreenOCD"
# Debug entries hold the paths of the computer it was built on.
strip -S -x "$APP/Contents/MacOS/ScreenOCD"
cp -R Sources/ScreenOCD/Resources/*.lproj Sources/ScreenOCD/Resources/AppIcon.icns LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.hanknano.screenocd</string>
<key>CFBundleName</key><string>ScreenOCD</string>
<key>CFBundleExecutable</key><string>ScreenOCD</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force --options runtime --sign "${SIGN_ID:--}" "$APP"
if [ -n "${RELEASE:-}" ]; then rm -f build/ScreenOCD.zip; ditto -c -k --keepParent "$APP" build/ScreenOCD.zip; fi
echo "$APP"
