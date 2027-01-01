#!/bin/bash
# File-backed preferences in a fresh private directory. GUI launch is separate.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$(mktemp -d /tmp/gureum-rules.XXXXXXXX)
app="$root/RuleListQA.app"
bin="$app/Contents/MacOS/RuleListQA"
mkdir -p "$app/Contents/MacOS"
info="$app/Contents/Info.plist"
plutil -create xml1 "$info"
plutil -insert CFBundleIdentifier -string org.gureum.qa.RuleList "$info"
plutil -insert CFBundleExecutable -string RuleListQA "$info"
plutil -insert CFBundleName -string RuleListQA "$info"
plutil -insert CFBundleVersion -string 1 "$info"
plutil -insert CFBundlePackageType -string APPL "$info"
xcrun swiftc -parse-as-library -swift-version 5 -warnings-as-errors \
  -target "$(uname -m)-apple-macosx14.0" -module-cache-path "${SWIFT_MODULECACHE_PATH:-$root/cache}" \
  tools/setup/{Preferences,PreviewScene,AppRules}.swift IntegrationTests/RuleList/RuleList.swift -o "$bin"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
"$bin" test
"$bin" verify
echo "$app"
