#!/bin/bash
# Use the same rebuilt Hangul.framework for Preview 1 and Preview 2.
set -euo pipefail
work=${1:?absolute work directory}
old=${2:?absolute path to Preview 1 OSXCore}
export FRAMEWORKS="$work/Frameworks"
export GUREUM_COMMON_MARK=1
xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 -O \
  OSXCore/WindowModePolicy.swift OSXCore/FrontWindow.swift tools/window-check/main.swift -o "$work/window-check"
"$work/window-check" --self-test | tee "$work/window-check.tsv"
for kind in previous candidate; do
  src="$old"
  if [[ "$kind" == candidate ]]; then src="$PWD/OSXCore"; fi
  bash tools/compare/build.sh "$work" "$kind" "$src"
  "$work/$kind" --windows 2>"$work/$kind.log" | tee "$work/$kind-focus.tsv" || { tail -50 "$work/$kind.log"; exit 1; }
  "$work/$kind" 10 2>>"$work/$kind.log" | tee "$work/$kind-engine.tsv"
  awk -F '\t' '$1=="check" && $3==1 {checks++} $1=="run" && $4==10 && $5==10 {runs++}
    END {exit !(checks==16 && runs==10)}' "$work/$kind-engine.tsv"
done
awk -F '\t' '$1=="focus" && $3==20 && $4==20 {ok++} END {exit !(ok==20)}' "$work/candidate-focus.tsv"
