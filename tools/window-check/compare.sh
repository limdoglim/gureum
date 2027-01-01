#!/bin/bash
# Use the same rebuilt Hangul.framework for Preview 1 and Preview 2.
set -euo pipefail
work=${1:?absolute work directory}
old=${2:?absolute path to Preview 1 OSXCore}
export FRAMEWORKS="$work/Frameworks"
export GUREUM_COMMON_MARK=1
bash tools/window-check/probe.sh "$work" | tee "$work/window-check.tsv"
for kind in previous candidate; do
  src="$old"
  if [[ "$kind" == candidate ]]; then src="$PWD/OSXCore"; fi
  bash tools/compare/build.sh "$work" "$kind" "$src"
  # The previous release lacks window rules. Allow a completed comparison
  # with mismatches, but never accept an invalid window set or a partial run.
  result=0
  "$work/$kind" --windows >"$work/$kind-focus.tsv" 2>"$work/$kind.log" || result=$?
  cat "$work/$kind-focus.tsv"
  if [[ $result != 0 ]]; then
    if [[ $kind != previous || $result != 1 ]] ||
      ! awk -F '\t' '$1=="focus-total" && $3==400 {full=1}
        $1=="window-result" && $2=="--windows" && $3=="FAILED" {done=1}
        END {exit !(full && done)}' "$work/$kind-focus.tsv"; then
      tail -50 "$work/$kind.log"
      exit "$result"
    fi
  fi
  "$work/$kind" 10 2>>"$work/$kind.log" | tee "$work/$kind-engine.tsv"
  awk -F '\t' '$1=="check" && $3==1 {checks++} $1=="run" && $4==10 && $5==10 {runs++}
    END {exit !(checks==16 && runs==10)}' "$work/$kind-engine.tsv"
done
awk -F '\t' '$1=="focus" && $3==20 && $4==20 {ok++} END {exit !(ok==20)}' "$work/candidate-focus.tsv"
