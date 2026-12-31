#!/bin/bash
# Never run this on a developer's Mac. Input source registration is user-wide.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]]
[[ ${GITHUB_REPOSITORY:-} == limdoglim/gureum ]]
case "${1:-}" in
  1) digest=f4d722a699e7d6c820b0b2cb3dfce859c09d2933a2ca9416c539319e880773dd ;;
  2) digest=467bcdd89c0bdb55556a08bbe3e88f46aff0a218f3dd140d100bf56cc93e85e9 ;;
  3) digest=0fce526eb9e12bf325eceb700b2228dd4b0a0840acc898a97772d15f7b39a751 ;;
  *) exit 2 ;;
esac
export VERSION="$1"
sw_vers
arch
version="1.13.3-preview.$1"
app="$HOME/Library/Input Methods/GureumPreview.app"
[[ ! -e "$app" && ! -L "$app" ]]
work=$(mktemp -d /tmp/gureum-installed.XXXXXXXX)
src=IntegrationTests/InstalledPreview
package="$work/GureumPreview-$version"
if [[ $(uname -m) == arm64 && "$digest" != build ]]; then
  echo "Test target: unmodified public arm64 archive"
  url="https://github.com/limdoglim/gureum/releases/download/v$version/GureumPreview-$version-arm64.zip"
  curl -fsSL --retry 2 --proto '=https' --proto-redir '=https' "$url" -o "$work/preview.zip"
  echo "$digest  $work/preview.zip" | shasum -a 256 -c -
  ditto -x -k "$work/preview.zip" "$work"
else
  [[ $(uname -m) == x86_64 || $(uname -m) == arm64 ]]
  if [[ $1 == 3 ]]; then
    echo "Test target: checked out F19 candidate $GITHUB_SHA"
    test "$(git rev-parse HEAD)" = "$GITHUB_SHA"
    root="$PWD/tools"
  else
    echo "Test target: Intel build from the immutable release commit"
    sha=c23cdefda280a99ba1f88389eff7fb7db2656d03
    if [[ $1 == 2 ]]; then sha=62fc19af24ca10b04da536cbfe670f289ac86ef1; fi
    git init -q "$work/revision"
    git -C "$work/revision" fetch --no-tags --depth=1 https://github.com/limdoglim/gureum.git "$sha"
    git -C "$work/revision" checkout --detach FETCH_HEAD
    test "$(git -C "$work/revision" rev-parse HEAD)" = "$sha"
    root="$work/revision/tools"
  fi
  export MACOSX_DEPLOYMENT_TARGET=14.0
  export FRAMEWORKS="$work/deps/Frameworks"
  bash "$root/compare/deps.sh" "$work/deps"
  bash "$root/distribution/hangul.sh" "$work/deps"
  bash "$root/preview/build.sh" "$work/deps" "$package"
  mkdir -p "$package/build"
  xcrun swiftc -swift-version 5 -O "$root"/live-check/{main,TextEdit}.swift -o "$package/build/GureumLiveCheck"
  codesign --force --sign - --timestamp=none "$package/build/GureumLiveCheck"
fi
codesign --verify --deep --strict "$package/GureumPreview.app"
test "$(plutil -extract GureumPreviewVersion raw -o - "$package/GureumPreview.app/Contents/Info.plist")" = "$version"
xcrun swiftc -swift-version 5 -parse-as-library Preferences/TISInputSource+.swift "$src/Source.swift" -o "$work/source"
xcrun swiftc -swift-version 5 -parse-as-library Preferences/TISInputSource+.swift "$src/Client.swift" -o "$work/Entity"
xcrun swiftc -swift-version 5 -parse-as-library OSXCore/FrontWindow.swift "$src/Keys.swift" -o "$work/keys"
for name in SessionEditor SessionChat; do
  dest="$work/$name.app"
  mkdir -p "$dest/Contents/MacOS"
  cp "$work/Entity" "$dest/Contents/MacOS/$name"
  info="$dest/Contents/Info.plist"
  plutil -create xml1 "$info"
  plutil -insert CFBundleIdentifier -string "org.gureum.integration.$name" "$info"
  plutil -insert CFBundleName -string "$name" "$info"
  plutil -insert CFBundleExecutable -string "$name" "$info"
  plutil -insert CFBundleVersion -string 1 "$info"
  plutil -insert CFBundlePackageType -string APPL "$info"
  codesign --force --sign - --timestamp=none "$dest"
done
# Use the same TextEdit fixture and document/PID checks as the public tool.
# Swap its process-directed delivery for a disposable-VM keyboard test only.
python3 "$src/textedit.py" tools/live-check/TextEdit.swift "$work/TextEdit.swift"
xcrun swiftc -swift-version 5 tools/live-check/main.swift "$work/TextEdit.swift" -o "$work/check"
"$work/check" --self-test
"$work/source" save "$work"
mkdir -p "$HOME/Library/Input Methods"
finish() {
  touch "$work/done"
  sleep 1
  "$work/source" restore "$work" || echo "Cleanup incomplete on disposable worker"
}
trap finish EXIT
mv "$package/GureumPreview.app" "$app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/GureumPreview" --self-test
if ! "$work/source" install "$work" || ! "$work/source" check "$work"; then
  "$package/build/GureumLiveCheck" --preview --dry-run || true
  exit 3
fi
status=0
python3 -u "$src/run.py" "$work" "$1" || status=$?
touch "$work/done"
sleep 1
"$work/source" select "$work"
if "$package/build/GureumLiveCheck" --preview --dry-run; then
  "$work/check" --preview --live --trials 3 || { echo "TextEdit live check incomplete"; status=4; }
else
  echo "TextEdit unavailable"
fi
if [[ $1 == 3 ]]; then
  xcrun swiftc -swift-version 5 -parse-as-library "$src/SettingsCheck.swift" -o "$work/settingscheck"
  "$work/settingscheck" || status=5
fi
# Read only system diagnostics for the test input method, never typed text.
if [[ $status != 0 ]]; then
  /usr/bin/log show --last 5m --style compact --predicate 'process == "GureumPreview" AND eventMessage CONTAINS "GureumCaps"' | tail -32 || true
  /usr/bin/log show --last 3m --style compact --predicate 'process == "GureumPreview" AND (messageType == error OR messageType == fault)' | tail -18 || true
fi
exit "$status"
