#!/bin/bash
# Usage: bash Scripts/Parity/radial_benchmark.sh <before-products> <after-products> <new-output-folder>
# Both product directories should contain the same build configuration, e.g. Debug.
set -euo pipefail
if [[ $# != 3 ]]; then
    echo "Supply previous and current Products directories and a fresh scratch directory." >&2
    exit 2
fi
repo=$(cd "$(dirname "$0")/../.." && pwd)
before=$1
after=$2
out=$3
mkdir "$out"
mkdir "$out/before" "$out/after"
bench="$repo/Scripts/Parity/radial_benchmark"
compile() {
    local products=$1
    local output=$2
    shift 2
    xcrun --sdk macosx swiftc -parse-as-library -swift-version 6 -O \
        -module-cache-path "$output/cache" -I "$products" -L "$products" \
        -I "$repo/Sources/PolyGeometry/include" -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry \
        -lc++ -lz "$@" "$bench.swift" -o "$output/run"
}
# The previous engine can evaluate the same hand-wired graph once supplied.
# Both trials exclude graph construction, decoding and package I/O.
compile "$after" "$out/after"
compile "$before" "$out/before" -D BEFORE
echo "MacPoly starter"
"$out/after/run" "$out/after"
cp "$out/after/graph.json" "$out/before/graph.json"
echo "MacPoly earlier evaluator with the equivalent supplied graph"
"$out/before/run" "$out/before"
cmp "$out/before/points.json" "$out/after/points.json"
# Blender measures dependency graph update plus Python instance readback.
# Compare transforms directly. The timing paths and compilers differ.
"${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup \
    --disable-autoexec --threads 4 --python-exit-code 1 --python "$bench.py" -- "$out/after"
