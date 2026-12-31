#!/bin/bash
# Build from pinned sources in a fresh staging directory. Never install or register an IME.
set -euo pipefail
if [[ $# != 2 || $1 != /* || $2 != /* || $1 == / || $2 == / || $(uname -m) != arm64 ]]; then
  echo 'usage: bash tools/distribution/package.sh /absolute/work /absolute/output (Apple Silicon)' >&2
  exit 2
fi
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$1
out=$2
name=GureumPreview-1.13.3-preview.4
mkdir -p "$work" "$out"
archive="$out/$name-arm64.zip"
if [[ -e "$archive" || -L "$archive" ]]; then
  echo "Refusing to overwrite $archive" >&2
  exit 1
fi
stage=$(mktemp -d /tmp/gureum-pkg.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT
package="$stage/$name"
mkdir -p "$package/build" "$package/sources"
export MACOSX_DEPLOYMENT_TARGET=14.0
export FRAMEWORKS="$work/Frameworks"
cd "$root"
GUREUM_EXPORT_SOURCES="$package/sources" bash tools/compare/deps.sh "$work"
bash tools/distribution/hangul.sh "$work"
bash tools/preview/build.sh "$work" "$package"
compiler=(-O -warnings-as-errors -target arm64-apple-macosx14.0 -module-cache-path "$work/modules/cache")
xcrun swiftc "${compiler[@]}" -swift-version 6 tools/right-key/GureumRightKey.swift -o "$package/build/GureumRightKey"
xcrun swiftc "${compiler[@]}" -swift-version 5 tools/live-check/{main,TextEdit}.swift -o "$package/build/GureumLiveCheck"
for exe in "$package"/build/*; do
  codesign --force --sign - --timestamp=none "$exe"
done
bash tools/setup/build.sh setup "$package/GureumPreview.app" "$package" "$work/modules/cache"
xcrun swiftc "${compiler[@]}" -swift-version 5 -D GUREUM_INSTALLER_TEST \
  tools/setup/{Installer,InstallerTest}.swift -o "$stage/install-test"
for dir in setup live-check right-key preview compare distribution window-check; do
  mkdir -p "$package/tools/$dir"
  for file in tools/"$dir"/*.{md,swift,py,sh}; do
    if [[ -f "$file" ]]; then cp -X "$file" "$package/tools/$dir/"; fi
  done
done
mkdir -p "$package/docs"
cp -RX docs/ime-stability docs/window-modes docs/preview-3 docs/preview-4 "$package/docs/"
cp -X COPYING "$package/"
sed -e 's|](\.\./\.\./docs/|](docs/|g' -e 's|](\.\./right-key/|](tools/right-key/|g' -e 's|](\.\./live-check/|](tools/live-check/|g' tools/distribution/README.md > "$package/README.md"
ditto --norsrc --noextattr -c -k --keepParent "$package" "$stage/test.zip"
ditto -x -k "$stage/test.zip" "$stage/check"
cd "$stage/check/$name"
codesign --verify --deep --strict --verbose=2 GureumPreview.app
codesign --verify --deep --strict GureumSetup.app
GureumSetup.app/Contents/MacOS/GureumSetup --self-test
GureumPreview.app/Contents/Helpers/GureumSettings.app/Contents/MacOS/GureumSettings --self-test
"$stage/install-test" "$PWD/GureumPreview.app"
for exe in build/*; do
  codesign --verify --strict "$exe"
  "$exe" --self-test
done
python3 tools/live-check/compare.py --self-test
GureumPreview.app/Contents/MacOS/GureumPreview --self-test
mv "$stage/test.zip" "$archive"
shasum -a 256 "$archive"
