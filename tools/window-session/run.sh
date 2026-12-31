#!/bin/bash
# Use only in a dedicated macOS test session. The test apps take focus.
set -euo pipefail
if [[ ${1:-} != --test-session ]]; then echo "Pass --test-session in a dedicated GUI session"; exit 2; fi
work=$(mktemp -d /tmp/gureum-session.XXXXXXXX)
finish() {
  touch "$work/done"
  sleep 1
  rm -rf -- "$work"
}
trap finish EXIT
xcrun swiftc -swift-version 5 tools/window-session/fixture/main.swift -o "$work/Fixture"
for name in TestEditor TestChat; do
  app="$work/$name.app"
  mkdir -p "$app/Contents/MacOS"
  cp "$work/Fixture" "$app/Contents/MacOS/$name"
  info="$app/Contents/Info.plist"
  plutil -create xml1 "$info"
  plutil -insert CFBundleIdentifier -string "org.gureum.session.$name" "$info"
  plutil -insert CFBundleName -string "$name" "$info"
  plutil -insert CFBundleExecutable -string "$name" "$info"
  plutil -insert CFBundleVersion -string 1 "$info"
  plutil -insert CFBundlePackageType -string APPL "$info"
  codesign --force --sign - --timestamp=none "$app"
done
xcrun swiftc -swift-version 5 OSXCore/WindowModePolicy.swift OSXCore/FrontWindow.swift \
  tools/window-session/observer/main.swift -o "$work/observer"
"$work/observer" "$work"
