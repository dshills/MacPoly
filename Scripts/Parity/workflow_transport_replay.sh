#!/bin/bash
# Run from the repo root after building testable Debug libraries.
# bash Scripts/Parity/workflow_transport_replay.sh .build/transport
# REPEATS=8 ROW_CONTROL=1 bash Scripts/Parity/workflow_transport_replay.sh .build/revised path/to/Edited.macpoly
# Extra arguments replace the default scenes. Render time excludes evaluation and evidence writes.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=${1:?Supply a fresh evidence directory}
shift
repeats=${REPEATS:-6}
row=${ROW_CONTROL:-0}
[[ "$repeats" =~ ^([2-9]|[1-9][0-9]|100)$ && "$row" =~ ^[01]$ ]] || {
  echo "Expected REPEATS=2..100 and ROW_CONTROL=0 or 1" >&2
  exit 2
}
if [[ $# == 0 ]]; then
  set -- Examples/{CinematicWatchMacro,MidCenturyLounge,HypercarStudioReveal}.macpoly
fi
for scene in "$@"; do
  [[ -f "$scene/manifest.json" ]] || { echo "Missing package: $scene" >&2; exit 2; }
done
case "$out/" in *.macpoly/*) echo "Choose a directory outside the input packages" >&2; exit 2 ;; esac
mkdir -p "$(dirname "$out")"
mkdir "$out"
out=$(cd "$out" && pwd -P)
echo "Evidence in $out"
lib=${MACPOLY_PRODUCTS:-${MACPOLY_DERIVED_DATA:-$PWD/.build/DerivedData}/Build/Products/Debug}
git rev-parse HEAD > "$out/revision.txt"
shasum -a 256 "$lib"/libPoly{Metal,Evaluation,Core,Automation,Storage,Geometry}.a > "$out/libraries.sha256"
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O -j 2 \
  -module-cache-path "$out/modules" -I Sources/PolyGeometry/include -I "$lib" -L "$lib" \
  -lPolyMetal -lPolyEvaluation -lPolyCore -lPolyAutomation -lPolyStorage -lPolyGeometry -lc++ -lz \
  Scripts/Parity/workflow_transport_replay.swift -o "$out/probe"
failed=0
index=0
for scene in "$@"; do
  index=$((index + 1))
  folder="$out/$index-$(basename "$scene" .macpoly)"
  mkdir "$folder" "$folder/home"
  echo "Checking $scene"
  MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_RECOVERY_DIR="$folder/home/Recovery" HOME="$folder/home" \
    CFFIXED_USER_HOME="$folder/home" TMPDIR="$folder/home/" \
    "$out/probe" "$scene" "$folder" "$repeats" "$row" 2>&1 | tee "$folder/render.log" || failed=1
  [[ -s "$folder/report.json" ]] || failed=1
done
shasum -a 256 -c "$out/libraries.sha256"
exit "$failed"
