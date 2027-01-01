#!/bin/bash
# Never run this on a developer's Mac. Input source registration is user-wide.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]]
[[ ${GITHUB_REPOSITORY:-} == limdoglim/gureum ]]
case "${1:-}" in
  1) digest=f4d722a699e7d6c820b0b2cb3dfce859c09d2933a2ca9416c539319e880773dd ;;
  2) digest=467bcdd89c0bdb55556a08bbe3e88f46aff0a218f3dd140d100bf56cc93e85e9 ;;
  3) digest=0fce526eb9e12bf325eceb700b2228dd4b0a0840acc898a97772d15f7b39a751 ;;
  4) digest=54ba2bc2b84bc0294bb2705413b9470a60c894da636e0e88e67d7510b204fe59 ;;
  16) digest=1f2def9d44bce64f6ed710a85f590a17206a3b0c8f21e558156334ebff3935a1 ;;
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
python3 -B "$src/test_observations.py"
package="$work/GureumPreview-$version"
# The upgrade has a pinned predecessor and a locally built candidate. Both
# use exactly the same account, input-method path and session, in sequence.
platform=$(uname -m)
[[ $platform == x86_64 || $platform == arm64 ]]
baseline="$1"
if [[ $1 == 16 ]]; then baseline=5; fi
previous="1.13.3-preview.$baseline"
initial="$work/GureumPreview-$previous"
export MACOSX_DEPLOYMENT_TARGET=14.0
export FRAMEWORKS="$work/deps/Frameworks"
if [[ $1 == 16 ]]; then
  echo "Upgrade candidate: checked out preview.16 $GITHUB_SHA"
  test "$(git rev-parse HEAD)" = "$GITHUB_SHA"
fi
if [[ $platform == arm64 ]]; then
  echo "Test baseline: unmodified public arm64 archive $previous"
  url="https://github.com/limdoglim/gureum/releases/download/v$previous/GureumPreview-$previous-arm64.zip"
  curl -fsSL --retry 2 --proto '=https' --proto-redir '=https' "$url" -o "$work/preview.zip"
  echo "$digest  $work/preview.zip" | shasum -a 256 -c -
  ditto -x -k "$work/preview.zip" "$work"
  if [[ $1 == 16 ]]; then
    codesign --verify --deep --strict -R='identifier "org.youknowone.Gureum.preview.setup"' "$work/Gureum.app"
    mkdir "$initial"
    ditto "$work/Gureum.app/Contents/Resources/GureumPreview.app" "$initial/GureumPreview.app"
  fi
else
  case "$baseline" in
    1) sha=c23cdefda280a99ba1f88389eff7fb7db2656d03 ;;
    2) sha=62fc19af24ca10b04da536cbfe670f289ac86ef1 ;;
    3) sha=6359e79ee0af82c3f3bff677960dfed72941fcc8 ;;
    4) sha=717affca3aa42530bd44ea9e5bee11c19692c403 ;;
    5) sha=877cecfafb7c5b2e8dd5c44773076910c36db88a ;;
  esac
  echo "Test baseline: Intel build from $sha"
  git init -q "$work/revision"
  git -C "$work/revision" fetch --no-tags --depth=1 https://github.com/limdoglim/gureum.git "$sha"
  git -C "$work/revision" checkout --detach FETCH_HEAD
  test "$(git -C "$work/revision" rev-parse HEAD)" = "$sha"
fi
if [[ $platform == x86_64 || $1 == 16 ]]; then
  root="$work/revision/tools"
  if [[ $1 == 16 ]]; then root="$PWD/tools"; fi
  bash "$root/compare/deps.sh" "$work/deps"
  bash "$root/distribution/hangul.sh" "$work/deps"
  if [[ $platform == x86_64 && $1 == 16 ]]; then
    bash "$work/revision/tools/preview/build.sh" "$work/deps" "$initial"
  fi
  bash "$root/preview/build.sh" "$work/deps" "$package"
  mkdir -p "$package/build"
  xcrun swiftc -swift-version 5 -O "$root"/live-check/{main,TextEdit}.swift -o "$package/build/GureumLiveCheck"
  codesign --force --sign - --timestamp=none "$package/build/GureumLiveCheck"
fi
verify_preview() {
  codesign --verify --deep --strict "$1"
  test "$(plutil -extract GureumPreviewVersion raw -o - "$1/Contents/Info.plist")" = "$2"
}
verify_preview "$initial/GureumPreview.app" "$previous"
if [[ $1 == 16 ]]; then
  bash tools/setup/build.sh setup "$package/GureumPreview.app" "$package" "$work/deps/modules/cache"
  bundle="$package/Gureum.app"
  codesign --verify --strict --deep -R='identifier "org.youknowone.Gureum.preview.setup"' "$bundle"
  verify_preview "$bundle/Contents/Resources/GureumPreview.app" "$version"
  "$bundle/Contents/MacOS/Gureum" --self-test
  "$bundle/Contents/Resources/GureumPreview.app/Contents/MacOS/GureumPreview" --self-test
fi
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
mv "$initial/GureumPreview.app" "$app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/GureumPreview" --self-test
if ! "$work/source" install "$work" || ! "$work/source" check "$work"; then
  "$package/build/GureumLiveCheck" --preview --dry-run || true
  exit 3
fi
if [[ $1 == 16 ]]; then
  "$work/source" observe-rules "$work"
  bash "$src/Upgrade.sh" "$work" "$package"
  verify_preview "$app" "$version"
  "$work/source" check "$work"
fi
status=0
python3 -Bu "$src/run.py" "$work" "$1" || status=$?
touch "$work/done"
sleep 1
"$work/source" select "$work"
if [[ $1 == 16 ]]; then "$work/source" observe-rules "$work"; fi
if "$package/build/GureumLiveCheck" --preview --dry-run; then
  "$work/check" --preview --live --trials 3 || { echo "TextEdit live check incomplete"; status=4; }
else
  echo "TextEdit unavailable"
fi
if [[ $1 == 3 || $1 == 4 || $1 == 16 ]]; then
  xcrun swiftc -swift-version 5 -parse-as-library "$src/SettingsCheck.swift" -o "$work/settingscheck"
  "$work/settingscheck" || status=5
fi
# Read only system diagnostics for the test input method, never typed text.
if [[ $status != 0 ]]; then
  /usr/bin/log show --last 5m --style compact --predicate 'process == "GureumPreview" AND eventMessage CONTAINS "GureumCaps"' | tail -32 || true
  /usr/bin/log show --last 3m --style compact --predicate 'process == "GureumPreview" AND (messageType == error OR messageType == fault)' | tail -18 || true
fi
exit "$status"
