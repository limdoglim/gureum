#!/bin/bash
# Never run this on a developer's Mac. Input source registration is user-wide.
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]]
[[ ${GITHUB_REPOSITORY:-} == limdoglim/gureum && $(uname -m) == arm64 ]]
case "${1:-}" in
  1) digest=f4d722a699e7d6c820b0b2cb3dfce859c09d2933a2ca9416c539319e880773dd ;;
  2) digest=467bcdd89c0bdb55556a08bbe3e88f46aff0a218f3dd140d100bf56cc93e85e9 ;;
  *) exit 2 ;;
esac
sw_vers
arch
version="1.13.3-preview.$1"
app="$HOME/Library/Input Methods/GureumPreview.app"
[[ ! -e "$app" && ! -L "$app" ]]
work=$(mktemp -d /tmp/gureum-installed.XXXXXXXX)
src=IntegrationTests/InstalledPreview
url="https://github.com/limdoglim/gureum/releases/download/v$version/GureumPreview-$version-arm64.zip"
curl -fsSL --retry 2 --proto '=https' --proto-redir '=https' "$url" -o "$work/preview.zip"
echo "$digest  $work/preview.zip" | shasum -a 256 -c -
ditto -x -k "$work/preview.zip" "$work"
package="$work/GureumPreview-$version"
codesign --verify --deep --strict "$package/GureumPreview.app"
test "$(plutil -extract GureumPreviewVersion raw -o - "$package/GureumPreview.app/Contents/Info.plist")" = "$version"
xcrun swiftc -swift-version 5 -parse-as-library Preferences/TISInputSource+.swift "$src/Source.swift" -o "$work/source"
xcrun swiftc -swift-version 5 -parse-as-library Preferences/TISInputSource+.swift "$src/Client.swift" -o "$work/Entity"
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
if ! "$work/source" install "$work"; then
  "$package/build/GureumLiveCheck" --preview --dry-run || true
  exit 3
fi
status=0
python3 -u "$src/run.py" "$work" "$1" || status=$?
touch "$work/done"
sleep 1
"$work/source" select "$work"
if "$package/build/GureumLiveCheck" --preview --dry-run; then
  "$package/build/GureumLiveCheck" --preview --live --trials 3 || { echo "TextEdit live check incomplete"; status=4; }
else
  echo "TextEdit unavailable"
fi
exit "$status"
