#!/bin/bash
# Usage: bash Scripts/Parity/workflow_edit_latency.sh .build/p37/framed
set -euo pipefail
cd "$(dirname "$0")/../.."
input=${1:?Supply a directory with the matched public Mira camera fixtures}
mkdir -p .build
out=$(mktemp -d "$PWD/.build/edit-latency.XXXXXX")
echo "Evidence in $out"
bin=${PRODUCTS:-$PWD/.build/DerivedData/Build/Products/Debug}
app="$bin/MacPoly.app/Contents/MacOS"
link=(-Xlinker -rpath -Xlinker "$app" "$app/MacPoly.debug.dylib")
if [[ ${LIBRARY_ONLY:-0} = 1 ]]; then
  link=(-D LIBRARY_ONLY -O -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz)
fi
xcrun swiftc -swift-version 6 -parse-as-library -target arm64-apple-macos15.0 -j 2 \
  -I Sources/PolyGeometry/include -I "$bin" -L "$bin" -module-cache-path "$PWD/.build/LatencyModules" \
  "${link[@]}" Scripts/Parity/workflow_edit_latency.swift -o "$out/probe"
mkdir "$out/home" "$out/temp"
MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_RECOVERY_DIR="$out/home/Recovery" HOME="$out/home" \
  CFFIXED_USER_HOME="$out/home" TMPDIR="$out/temp/" "$out/probe" "$input" "$out/results.json"
