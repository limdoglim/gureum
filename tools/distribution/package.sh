#!/bin/bash
# Build from pinned sources in a fresh staging directory. Never install or register an IME.
set -euo pipefail
if [[ $# != 2 || $1 != /* || $2 != /* || $1 == / || $2 == / || $(uname -m) != arm64 ]]; then
  echo 'usage: bash tools/distribution/package.sh /absolute/work /absolute/output (Apple Silicon)' >&2
  exit 2
fi
root=$(cd "$(dirname "$0")/../.." && pwd)
source "$root/tools/distribution/signing.sh"
work=$1
out=$2
version=1.13.3-preview.20
build=113.3.20
name=GureumPreview-$version
mkdir -p "$work" "$out"
archive="$out/$name-arm64.zip"
developer="$out/$name-developer-arm64.zip"
for file in "$archive" "$developer"; do
  if [[ -e "$file" || -L "$file" ]]; then
    echo "Refusing to overwrite $file" >&2
    exit 1
  fi
done
stage=$(mktemp -d /tmp/gureum-pkg.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT
# The only app users open is Gureum.app. Build its payload outside the
# developer kit so neither ZIP exposes another copy of the input method.
package="$stage/$name"
mkdir -p "$package/build" "$package/sources"
export MACOSX_DEPLOYMENT_TARGET=14.0
export FRAMEWORKS="$work/Frameworks"
cd "$root"
GUREUM_EXPORT_SOURCES="$package/sources" bash tools/compare/deps.sh "$work"
bash tools/distribution/hangul.sh "$work"
bash tools/preview/build.sh "$work" "$stage"
bash tools/setup/build.sh setup "$stage/GureumPreview.app" "$stage" "$work/modules/cache"
compiler=(-O -warnings-as-errors -target arm64-apple-macosx14.0 -module-cache-path "$work/modules/cache")
xcrun swiftc "${compiler[@]}" -swift-version 6 tools/right-key/GureumRightKey.swift -o "$package/build/GureumRightKey"
xcrun swiftc "${compiler[@]}" -swift-version 5 tools/live-check/{main,TextEdit}.swift -o "$package/build/GureumLiveCheck"
for exe in "$package"/build/*; do
  gureum_sign_code "$exe"
done
xcrun swiftc "${compiler[@]}" -swift-version 5 -D GUREUM_INSTALLER_TEST \
  tools/setup/{Installer,InstallerTest}.swift -o "$stage/install-test"
xcrun swiftc "${compiler[@]}" -swift-version 5 -D GUREUM_RESTART_TEST -parse-as-library \
  tools/setup/{Restart,RestartTests,Actions,Diagnostics,Installer,Preferences}.swift -o "$stage/restart-test"
"$stage/restart-test"

# Ship the exact source, data, licenses and build scripts needed to rebuild
# offline. Never copy a work tree, module cache or an installed application.
for dir in setup live-check right-key preview compare distribution window-check; do
  mkdir -p "$package/tools/$dir"
  for file in tools/"$dir"/*.{md,swift,py,sh}; do
    if [[ -f "$file" ]]; then cp -X "$file" "$package/tools/$dir/"; fi
  done
done
mkdir -p "$package"/{docs,OSX/Assets.xcassets,OSX/Icons,OSXCore/data/keyboards,OSXCore/data/hanja,Preferences}
cp -RX docs/ime-stability docs/window-modes docs/preview-* "$package/docs/"
cp -X OSX/Info.plist "$package/OSX/"
cp -X OSX/Icons/COPYING "$package/OSX/Icons/"
cp -RX OSX/Assets.xcassets/{AppIcon.appiconset,han2.imageset,qwerty.imageset} "$package/OSX/Assets.xcassets/"
cp -X OSXCore/*.swift "$package/OSXCore/"
cp -X OSXCore/data/keyboards/*.xml "$package/OSXCore/data/keyboards/"
cp -X OSXCore/data/hanja/{emoji,emoji_ko,hanjac,hanjar,hanjaw}.txt "$package/OSXCore/data/hanja/"
cp -X Preferences/TISInputSource+.swift "$package/Preferences/"
cp -X COPYING "$package/"
sed -e 's|](\.\./\.\./docs/|](docs/|g' -e 's|](\.\./right-key/|](tools/right-key/|g' -e 's|](\.\./live-check/|](tools/live-check/|g' tools/distribution/README.md > "$package/README.md"
printf '\n[배포 서명과 이전 버전 호환성 검사](tools/distribution/SIGNING.md)\n' >> "$package/README.md"
ditto --norsrc --noextattr -c -k --keepParent "$stage/Gureum.app" "$stage/app.zip"
ditto --norsrc --noextattr -c -k --keepParent "$package" "$stage/developer.zip"

# Test exactly what users extract. The helper's self-test alone accepts an
# empty payload for the installed settings window, so check nesting separately.
ditto -x -k "$stage/app.zip" "$stage/check"
cd "$stage/check"
[[ $(ls -A) == Gureum.app ]]
app="$PWD/Gureum.app/Contents"
preview="$app/Resources/GureumPreview.app"
[[ $(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist") == org.youknowone.Gureum.preview.setup ]]
[[ $(plutil -extract GureumPreviewVersion raw -o - "$preview/Contents/Info.plist") == "$version" ]]
for contents in "$app" "$preview/Contents" "$preview/Contents/Helpers/GureumSettings.app/Contents"; do
  [[ $(plutil -extract CFBundleVersion raw -o - "$contents/Info.plist") == "$build" ]]
done
for license in Gureum Icons Fuse SwiftUp libhangul libhangul-objc; do
  [[ -s "$preview/Contents/Resources/Licenses/$license.txt" ]]
done
gureum_verify_code Gureum.app org.youknowone.Gureum.preview.setup
gureum_verify_imk "$preview"
if [[ -n ${GUREUM_PREVIOUS_IMK-} ]]; then
  gureum_verify_continuity "$GUREUM_PREVIOUS_IMK" "$preview"
fi
executable=$(plutil -extract CFBundleExecutable raw -o - "$app/Info.plist")
"$app/MacOS/$executable" --self-test
"$preview/Contents/Helpers/GureumSettings.app/Contents/MacOS/GureumSettings" --self-test
"$preview/Contents/MacOS/GureumPreview" --self-test
"$preview/Contents/Helpers/GureumFocus" --self-test
"$stage/install-test" "$preview"

ditto -x -k "$stage/developer.zip" "$stage/dev-check"
cd "$stage/dev-check/$name"
[[ -z $(find . -name '*.app' -print -quit) ]]
for file in COPYING sources/{libhangul,objc}/COPYING sources/{fuse,swiftup}/LICENSE \
  tools/distribution/{package.sh,signing.sh,SIGNING.md} tools/setup/RestartTests.swift OSXCore/InputController.swift; do
  [[ -s "$file" ]]
done
for exe in build/*; do
  gureum_verify_code "$exe"
  "$exe" --self-test
done
python3 tools/live-check/compare.py --self-test
mv "$stage/developer.zip" "$developer"
mv "$stage/app.zip" "$archive"
shasum -a 256 "$archive" "$developer"
