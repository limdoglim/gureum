#!/bin/bash
# Builds the embedded settings window first, then one user-facing app containing the signed IMK payload.
set -euo pipefail
kind=$1
preview=$2
out=$3
cache=$4
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=tools/distribution/signing.sh
source "$here/../distribution/signing.sh"
only=0
if [[ "$kind" == setup-only ]]; then
  only=1
  kind=setup
fi
case "$kind" in
  settings) name=GureumSettings; title="구름 미리보기" ;;
  setup) name=Gureum; title="구름 미리보기"; gureum_verify_imk "$preview" ;;
  *) exit 2 ;;
esac
bundle="$out/$name.app"
[[ ! -e "$bundle" && ! -L "$bundle" && -f "$preview/Contents/Info.plist" ]]
contents="$bundle/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
icon=GureumPreview.icns
cp -X "$preview/Contents/Resources/$icon" "$contents/Resources/$icon"
python3 - "$contents/Info.plist" "$kind" "$name" "$title" "$only" <<'PY'
import plistlib, sys
path, kind, name, title, only = sys.argv[1:]
with open(path, "wb") as f:
    plistlib.dump(dict(CFBundleName=title, CFBundleDisplayName=title, CFBundleExecutable=name,
                       CFBundleIdentifier="org.youknowone.Gureum.preview." + kind,
                       CFBundleDevelopmentRegion="ko", CFBundleIconFile="GureumPreview.icns",
                       CFBundlePackageType="APPL", CFBundleVersion="113.3.21",
                       GureumSetupRevision=int(only),
                       CFBundleShortVersionString="1.13.3", LSMinimumSystemVersion="14.0",
                       NSHighResolutionCapable=True, NSPrincipalClass="NSApplication"), f)
PY
if [[ $kind == settings || "$only" == 1 ]]; then
  xcrun swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" \
    -module-cache-path "$cache" "$here"/*.swift -o "$contents/MacOS/$name"
else
  cp -X "$preview/Contents/Helpers/GureumSettings.app/Contents/MacOS/GureumSettings" "$contents/MacOS/$name"
fi
if [[ $kind == setup ]]; then cp -RX "$preview" "$contents/Resources/"; fi
gureum_sign_code "$bundle"
gureum_verify_code "$bundle" "org.youknowone.Gureum.preview.$kind"
if [[ "$only" == 1 ]]; then
  gureum_verify_continuity "$preview" "$contents/Resources/GureumPreview.app"
fi
