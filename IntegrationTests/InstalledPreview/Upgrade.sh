#!/bin/bash
# Called only between the hosted preview.5 registration and preview.10 typing tests.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]]
[[ ${GITHUB_REPOSITORY:-} == limdoglim/gureum && ${VERSION:-} == 10 && $# == 2 ]]
work=$1
package=$2
[[ "$work" =~ ^/tmp/gureum-installed\.[A-Za-z0-9]{8}$ && ! -L "$work" && -f "$work/original" ]]
[[ "$package" == "$work/GureumPreview-1.13.3-preview.10" && ! -L "$package" ]]
app="$HOME/Library/Input Methods/GureumPreview.app"
bundle="$package/Gureum.app"
source="$bundle/Contents/Resources/GureumPreview.app"
[[ ! -L "$app" && ! -L "$bundle" && ! -L "$source" && ! -e "$work/upgrade" ]]
codesign --verify --strict --deep -R='identifier "org.youknowone.Gureum.preview.setup"' "$bundle"
codesign --verify --strict --deep -R='identifier "org.youknowone.inputmethod.Gureum.preview"' "$app"
test "$(plutil -extract GureumPreviewVersion raw -o - "$app/Contents/Info.plist")" = 1.13.3-preview.5
xcrun swiftc -swift-version 5 -parse-as-library \
  tools/setup/{Restart,Actions,Diagnostics,Installer,Preferences}.swift \
  IntegrationTests/InstalledPreview/Upgrade.swift -o "$work/upgrade"
"$work/upgrade" "$source"
