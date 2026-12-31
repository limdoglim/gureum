#!/bin/bash
# Build a temporary AppKit app to exercise NSWorkspace from another process.
set -euo pipefail
work=${1:?absolute work directory}
app=$(mktemp -d "$work/probe.XXXXXXXX")/WindowCheck.app
mkdir -p "$app/Contents/MacOS"
info="$app/Contents/Info.plist"
plutil -create xml1 "$info"
plutil -insert CFBundleIdentifier -string org.gureum.window-check "$info"
plutil -insert CFBundleExecutable -string WindowCheck "$info"
plutil -insert CFBundlePackageType -string APPL "$info"
plutil -insert CFBundleName -string WindowCheck "$info"
plutil -insert LSUIElement -bool YES "$info"
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -O \
  OSXCore/WindowModePolicy.swift OSXCore/FrontWindow.swift tools/window-check/main.swift \
  -o "$app/Contents/MacOS/WindowCheck"
codesign --force --sign - --timestamp=none "$app"
"$app/Contents/MacOS/WindowCheck" --self-test
