#!/bin/bash
# Run from either revision with its own current Release build. To compare revisions,
# use this same script and interactive_mesh.swift in each checkout, then diff the five
# final digests. W01 covers modifier timing separately (Scripts/Parity/w01.py).
# Usage: bash Scripts/Parity/interactive_mesh.sh [.build/DD/Build/Products/Release]
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${1:-.build/DerivedData/Build/Products/Release}"
work=$(mktemp -d "$PWD/.build/interactive_mesh.XXXXXX")
echo "Measurements in $work"
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 -O \
    -module-cache-path "$work/cache" -I "$products" -L "$products" -I Sources/PolyGeometry/include \
    -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -lz Scripts/Parity/interactive_mesh.swift -o "$work/profile"
for i in 1 2 3; do
    "$work/profile" 256 > "$work/$i.csv" 2> "$work/$i.hash"
    cmp "$work/1.hash" "$work/$i.hash"
done
cat "$work/1.hash"
python3 - "$work" <<'PY'
from collections import defaultdict
import csv
from pathlib import Path
from statistics import median
import sys

times = defaultdict(list)
for batch in range(1, 4):
    with (Path(sys.argv[1]) / f"{batch}.csv").open() as stream:
        for operation, trial, duration in csv.reader(stream):
            if int(trial) >= 0:
                times[operation].append(int(duration))
for pair in [("planar", "planarPacket"), ("translate", "display"), ("sculpt", "sculptPreview")]:
    times[" + ".join(pair)] = [sum(x) for x in zip(*(times[k] for k in pair))]
for operation, durations in times.items():
    assert len(durations) == 27
    print(f"{operation:28} {median(durations)/1e6:8.3f} ms")
PY
