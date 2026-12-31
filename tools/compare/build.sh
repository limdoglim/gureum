#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
work=${1:?absolute build directory}
kind=${2:?build label}
source=${3:?path to OSXCore}
fw=${FRAMEWORKS:-/Library/Input Methods/Gureum.app/Contents/Frameworks}
[[ "$work" == /* && "$kind" =~ ^[A-Za-z0-9_-]+$ && -f "$source/InputController.swift" ]] || exit 2
dest=$(mktemp -d "$work/$kind-src.XXXXXXXX")
trap 'rm -rf -- "$dest"' EXIT
python3 "$here/adapter.py" "$source" "$dest"
clang -fobjc-arc -fmodules -fmodules-cache-path="$work/modules/cache" -c "$root/GureumTests/MockInputClient.m" -o "$dest/mock.o"
options=(-D GUREUM_WINDOW_TEST)
if [[ ${GUREUM_TEST_SELECTION:-0} == 1 ]]; then
  options+=(-D GUREUM_PREVIEW)
  cp "$here/SelectionCases.swift" "$dest/"
fi
if [[ -f "$source/WindowModes.swift" ]]; then options+=(-D CANDIDATE_WINDOWS); fi
swiftc -swift-version 5 -D DEBUG "${options[@]}" -module-cache-path "$work/modules/cache" \
 -I "$work/headers" -I "$work/modules" "$work"/modules/lib{SwiftIOKit,SwiftCoreServices,Fuse}.a -F "$fw" -framework Hangul -framework InputMethodKit \
 -Xlinker -rpath -Xlinker "$fw" -import-objc-header "$root/GureumTests/MockInputClient.h" \
 -module-name GureumCore -whole-module-optimization -O "$dest"/*.swift "$dest/mock.o" "$here/WindowCases.swift" "$here/main.swift" -o "$work/$kind"
