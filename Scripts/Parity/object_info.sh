#!/bin/bash
# Compare Object Info directly and through Realize Instances.
set -euo pipefail
: "${1:?Choose a fresh output directory}"
lib="$(cd "${2:?Supply a directory of MacPoly build products}" && pwd -P)"
if [[ -n "${BASELINE_PRODUCTS:-}" ]]; then old="$(cd "$BASELINE_PRODUCTS" && pwd -P)"; fi
mkdir "$1"
out="$(cd "$1" && pwd -P)"
cd "$(dirname "$0")/../.."
mkdir "$out/profile"
HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
    "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b -t 1 --factory-startup --disable-autoexec \
    --python-exit-code 1 --python Scripts/Parity/object_info_blender.py -- "$out/reference.json"

compare_object_info() {
    local use="$1" pass="$2"
    xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -module-cache-path "$out/cache" \
        -I "$use" -I Sources/PolyGeometry/include -L "$use" -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry \
        -lc++ -lz Scripts/Parity/object_info.swift -o "$out/$pass"
    "$out/$pass" "$out/reference.json" "$out/$pass.json"
    python3 - "$out/$pass.json" "$pass" <<'PY'
import json
from pathlib import Path
import sys

rows = json.loads(Path(sys.argv[1]).read_text())
metrics = ["localError", "worldError", "blenderWorldError"]
assert len(rows) == 24
passed = [r for r in rows if r["counts"] and all(r[k] <= 1e-5 for k in metrics)]
print(sys.argv[2], len(passed), "of", len(rows), "matched,", sum(r["vertices"] for r in rows), "vertices")
for k in metrics:
    print(k, max(r[k] for r in rows if r["counts"]))
if sys.argv[2] == "after":
    assert len(passed) == len(rows)
PY
}

if [[ -n "${old:-}" ]]; then compare_object_info "$old" before; fi
compare_object_info "$lib" after
