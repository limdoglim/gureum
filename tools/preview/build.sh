#!/bin/bash
# Build a standalone, ad-hoc signed IMK app with the Command Line Tools.
set -euo pipefail
if [[ $# != 2 || ${1:-} != /* || ${2:-} != /* || ${2:-} == / ]]; then
  echo 'usage: bash tools/preview/build.sh /absolute/work /absolute/output' >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
work=$1
out=$2
frameworks=${FRAMEWORKS:-/Library/Input Methods/Gureum.app/Contents/Frameworks}
mkdir -p "$out"
dest="$out/GureumPreview.app"
if [[ -e "$dest" || -L "$dest" ]]; then
  echo "Output already exists. Choose a fresh output directory: $dest" >&2
  exit 1
fi
# A local temporary directory avoids iCloud/File Provider attaching Finder
# metadata to the bundle during code signing in a synced checkout.
stage=$(mktemp -d "${TMPDIR:-/tmp}/gureum-preview.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
app="$stage/GureumPreview.app"
contents="$app/Contents"
exe="$contents/MacOS/GureumPreview"
fw="$contents/Frameworks/Hangul.framework"

mkdir -p "$contents/MacOS" "$contents/Frameworks"
cp -RX "$frameworks/Hangul.framework" "$fw"
for file in keyboards/hangul-keyboard-2-full.xml hanja/{hanjac,hanjar,hanjaw,mssymbol,emoji,emoji_ko}.txt; do
  if [[ ! -s "$fw/Resources/$file" ]]; then
    echo "Missing Hangul.framework resource: $file" >&2
    exit 1
  fi
done
minimum=${MACOSX_DEPLOYMENT_TARGET:-$(xcrun swiftc -print-target-info | python3 -c 'import json,sys; print(json.load(sys.stdin)["target"]["triple"].split("macosx")[-1])')}
python3 "$here/prepare.py" "$root" "$work" "$stage" "$minimum"
extra=(-D GUREUM_PREVIEW)
if [[ ${GUREUM_CAPS_PROBE:-0} == 1 ]]; then extra+=(-D GUREUM_CAPS_PROBE); fi
xcrun swiftc -swift-version 5 "${extra[@]}" -O -whole-module-optimization -module-name GureumPreview \
  -target "$(uname -m)-apple-macosx$minimum" \
  -module-cache-path "$stage/cache" -I "$work/headers" -I "$work/modules" \
  "$work"/modules/lib{SwiftIOKit,SwiftCoreServices,Fuse}.a \
  -F "$contents/Frameworks" -framework Hangul -framework InputMethodKit -framework IOKit \
  -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' \
  "$stage"/sources/*.swift "$root/Preferences/TISInputSource+.swift" "$here/DirectCaps.swift" "$here/PreviewCaps.swift" "$here/main.swift" -o "$exe"
plutil -lint "$contents/Info.plist" "$contents"/Resources/*.lproj/InfoPlist.strings
codesign --force --sign - --timestamp=none "$fw"
bash "$root/tools/setup/build.sh" settings "$app" "$contents/Helpers" "$stage/cache"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"
otool -L "$exe"
mv "$app" "$dest"
echo "Built $dest"
