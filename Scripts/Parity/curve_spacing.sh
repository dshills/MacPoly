#!/bin/bash
# Compare six source paths through both curve sampling nodes.
set -euo pipefail
: "${1:?Choose a fresh output directory}"
lib="$(cd "${2:?Supply a directory of MacPoly build products}" && pwd -P)"
old="$(cd "${BASELINE_PRODUCTS:-$lib}" && pwd -P)"
mkdir "$1"
out="$(cd "$1" && pwd -P)"
cd "$(dirname "$0")/../.."
mkdir "$out/profile"
HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
    "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b -t 1 --factory-startup --disable-autoexec \
    --python-exit-code 1 --python Scripts/Parity/curve_spacing_blender.py -- "$out/reference.json"
for pass in before after; do
    args=()
    use="$lib"
    if [[ "$pass" == before ]]; then
        use="$old"
        if [[ "${COMPARE_SAME_MODES:-0}" != 1 ]]; then args=(--baseline); fi
    fi
    xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -module-cache-path "$out/cache" \
        -I "$use" -I Sources/PolyGeometry/include -L "$use" -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry \
        -lc++ -lz Scripts/Parity/curve_spacing.swift -o "$out/$pass"
    "$out/$pass" "$out/reference.json" "$out/$pass.json" ${args[@]+"${args[@]}"}
done
python3 - "$out" <<'PY'
from pathlib import Path
import json
import math
import statistics
import sys

def angle_degrees(a, b):
    cosine = sum(x * y for x, y in zip(a, b)) / (math.hypot(*a) * math.hypot(*b))
    return math.degrees(math.acos(max(-1.0, min(1.0, cosine))))


root = Path(sys.argv[1])
reference = json.loads((root / 'reference.json').read_text())
assert len(reference) == 24
for name in ['before', 'after']:
    rows = json.loads((root / (name+'.json')).read_text())
    assert len(rows) == len(reference)
    count, peak, matches = 0, 0, 0
    direction_matches, max_drift, max_angle = 0, 0, 0
    for a, b in zip(rows, reference):
        assert (a['label'], a['resample'], a['mode']) == (b['label'], b['resample'], b['mode'])
        actual, expected = a['positions'], b['positions']
        worst = max(math.dist(x, y) for x, y in zip(actual, expected))
        peak = max(peak, worst)
        count += len(actual)
        tolerance = 0.0001 if b['label'] == 'Links' else 0.000001
        if len(actual) == len(expected) and worst <= tolerance:
            matches += 1
        assert len(a['directions']) == len(actual) and len(b['directions']) == len(expected)
        drift = max(math.dist(x, y) for x, y in zip(a['directions'], b['directions']))
        max_drift = max(max_drift, drift)
        angle = max(angle_degrees(x, y) for x, y in zip(a['directions'], b['directions']))
        max_angle = max(max_angle, angle)
        if len(actual) == len(expected) and drift <= tolerance:
            direction_matches += 1
        if b['label']=='Links':
            print(name, a['mode'], 'resample', a['resample'], 'ms', statistics.median(a['ms']),
                  'Blender ms', statistics.median(b['ms']))
    print(name, matches, 'matched out of', len(rows), 'placements', count, 'peak drift over common indices', peak)
    print(name, direction_matches, 'direction matches out of', len(rows), 'peak direction vector difference', max_drift,
          'peak degrees over common indices', max_angle)
    if name == 'after':
        assert matches == direction_matches == len(reference)
PY
