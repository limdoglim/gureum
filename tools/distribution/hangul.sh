#!/bin/bash
# Build a relocatable, separately replaceable Hangul.framework from the fork's pinned dependencies.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
work=${1:?absolute dependency directory}
c="$work/libhangul"
obj="$work/objc"
export MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-14.0}
if [[ ! -f "$obj/Hangul/HGInputContext.m" || ! -f "$c/hangul/hangulkeyboard.c" ]]; then
  echo "Prepare sources with tools/compare/deps.sh first." >&2
  exit 1
fi
fw="$work/Frameworks/Hangul.framework"
version="$fw/Versions/A"
res="$version/Resources"
objects=$(mktemp -d "$work/hgobjects.XXXXXXXX")
trap 'rm -rf -- "$objects"' EXIT
mkdir -p "$res/hanja" "$res/keyboards"
cp "$root"/OSXCore/data/keyboards/*.xml "$res/keyboards/"
cp "$root"/OSXCore/data/hanja/{emoji,emoji_ko,hanjac,hanjar,hanjaw}.txt "$res/hanja/"
cp "$c/data/hanja/mssymbol.txt" "$res/hanja/"
for path in "$c"/hangul/{hangulctype,hangulinputcontext,hangulkeyboard,hanja}.c "$obj"/Hangul/{HGCharacter,HGHanja,HGInputContext}.m; do
  flags=(-Wall)
  if [[ $path == *.m ]]; then flags=(-fobjc-arc -fmodules -fmodules-cache-path="$work/modules/cache"); fi
  xcrun clang -O2 "${flags[@]}" -I "$c/hangul" -DHAVE_GLOB_H=1 -DENABLE_EXTERNAL_KEYBOARDS=1 \
      '-DLIBHANGUL_DATA_DIR="/usr/share/libhangul"' -c "$path" -o "$objects/$(basename "$path").o"
done
xcrun clang -dynamiclib -framework Foundation -lexpat -install_name '@rpath/Hangul.framework/Versions/A/Hangul' \
  -o "$version/Hangul" "$objects"/*.o
ln -sfn A "$fw/Versions/Current"
ln -sfn Versions/Current/Hangul "$fw/Hangul"
ln -sfn Versions/Current/Resources "$fw/Resources"
cat >"$res/Info.plist" <<'END'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Hangul</string>
<key>CFBundleIdentifier</key><string>org.gureum.preview.Hangul</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
</dict></plist>
END
codesign --sign - --force --timestamp=none "$fw"
codesign --verify --strict "$fw"
