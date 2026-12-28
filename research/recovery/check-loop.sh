#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
stack --system-ghc build
stack --system-ghc exec -- ghc -Wall -Werror -package synaphe-ai -outputdir "$work" research/recovery/LoopProbe.hs -o "$work/probe"
for mode in Disposable AppSteps Resumable; do
  for cut in answered-lookup observed-lookup; do
    dir="$work/$mode-$cut"
    mkdir "$dir"
    status=0
    "$work/probe" "$dir" "$mode" "$cut" || status=$?
    test "$status" -eq 42
    status=0
    "$work/probe" "$dir" "$mode" resume || status=$?
    case "$mode/$cut" in
      Disposable/*) expected=5; code=0 ;;
      */answered-lookup) expected=2; code=43 ;;
      */observed-lookup) expected=3; code=0 ;;
    esac
    test "$status" -eq "$code"
    test "$(wc -l < "$dir/callbacks")" -eq "$expected"
    echo "$mode $cut callbacks=$expected resume_exit=$code"
  done
done
