#!/bin/bash
# Produce a standalone, ad-hoc signed test client in a chosen build folder.
# Never install or launch it. Refuse to overwrite an existing bundle.
set -euo pipefail
[[ $# == 1 && -d "$1" ]]
root="$(cd "$(dirname "$0")/../.." && pwd)"
dest="$1/WindowProbe.app"
[[ ! -e "$dest" && ! -L "$dest" ]]
# A synced output directory may attach Finder metadata to any .app. Sign
# only in a private local directory, without touching file provider metadata.
stage="$(mktemp -d /tmp/gureum-window-probe.XXXXXXXX)"
trap 'rm -rf "$stage"' EXIT
app="$stage/WindowProbe.app"
mkdir -p "$app/Contents/MacOS"
info="$app/Contents/Info.plist"
plutil -create xml1 "$info"
plutil -insert CFBundleIdentifier -string org.gureum.qa.WindowProbe "$info"
plutil -insert CFBundleName -string WindowProbe "$info"
plutil -insert CFBundleExecutable -string WindowProbe "$info"
plutil -insert CFBundleVersion -string 1 "$info"
plutil -insert CFBundlePackageType -string APPL "$info"
plutil -insert LSMinimumSystemVersion -string 14.0 "$info"
MACOSX_DEPLOYMENT_TARGET=14.0 xcrun swiftc -parse-as-library -swift-version 5 -warnings-as-errors \
  -module-cache-path "${SWIFT_MODULECACHE_PATH:-$stage/cache}" "$root/OSXCore/FrontWindow.swift" "$root/Preferences/TISInputSource+.swift" "$root/tools/live-check/WindowProbe.swift" \
  -o "$app/Contents/MacOS/WindowProbe"
codesign --force --timestamp=none --sign - "$app"
codesign --verify --deep --strict "$app"
mkdir "$dest"
ditto --norsrc --noextattr "$app" "$dest"
codesign --verify --deep "$dest"
