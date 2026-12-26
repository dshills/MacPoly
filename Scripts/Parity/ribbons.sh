#!/bin/bash
# Usage: bash Scripts/Parity/ribbons.sh path/to/new-folder [Release|Debug]
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/${2:-Release}"
mkdir "$1"
out=$(cd "$1" && pwd)
mkdir "$out/profile"
HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
  "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup --disable-autoexec \
  --threads 1 --python-exit-code 1 --python Scripts/Parity/ribbons_blender.py | tee "$out/blender.txt"
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lz -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ \
  Scripts/Parity/ribbons.swift -o "$out/ribbons"
"$out/ribbons" | tee "$out/macpoly.txt"
python3 - "$out" <<'PY'
import statistics
import sys
from pathlib import Path

for product in ('macpoly', 'blender'):
    lines = (Path(sys.argv[1]) / (product + '.txt')).read_text().splitlines()
    rows = [[float(item) for item in line.split()] for line in lines if line[:1].isdigit()]
    if [r[0] for r in rows] != list(range(11)):
        raise SystemExit(f'{product} produced an incomplete run')
    ms = statistics.median(r[1] for r in rows[1:])
    gap = statistics.median(r[4] for r in rows[1:]) * 1000
    print(f'{product} median {ms:.3f} ms, center gap {gap:.3f} mm')
    if any(not (0.018 < r[4] < 0.022 and r[2] > 0) for r in rows):
        raise SystemExit(f'{product} lost the crossing or exceeded the 2 mm tolerance.')
PY
