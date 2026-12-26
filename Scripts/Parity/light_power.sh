#!/bin/bash
# Read Blender light power into a package, save it back and measure all three stages.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir "${1:?Choose a fresh folder}"
out=$(cd "$1" && pwd)
lib="${2:?Pass built MacPoly products}"
mkdir "$out"/{profile,cache}
blender() {
    HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
        "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b -t 1 --factory-startup --disable-autoexec "$@" \
        --python-exit-code 1 --python Scripts/Parity/light_power_blender.py -- "$out"
}
blender
xcrun swiftc -target arm64-apple-macos15.0 -swift-version 6 -module-cache-path "$out/cache" \
    -I "$lib" -I Sources/PolyGeometry/include -L "$lib" -lPolyStorage -lPolyEvaluation -lPolyCore -lPolyGeometry \
    -lc++ -lz Scripts/Parity/light_power.swift -o "$out/probe"
for stage in Native Reopened; do
    input=Lights
    if [[ $stage = Reopened ]]; then input=Returned; fi
    "$lib/macpoly" blend convert "$out/$input.blend" "$out/$stage.macpoly" --accept-losses >"$out/$stage.read"
    "$out/probe" "$out/$stage.macpoly" >"$out/$stage.json"
    if [[ $stage = Native ]]; then
        "$lib/macpoly" blend save "$out/$stage.macpoly" "$out/Returned.blend" --accept-losses >"$out/save.json"
        blender "$out/Returned.blend"
    fi
done
python3 - "$out" <<'PY'
import json
from pathlib import Path
import sys

p = Path(sys.argv[1])
source = json.loads((p / "reference.json").read_text())
assert set(source) == {"AREA", "Shared", "POINT", "SUN", "SPOT"}
for name in ["Native", "Returned", "Reopened"]:
    data = json.loads((p / (name + ".json")).read_text())
    assert set(data) == set(source)
    errors = {}
    for lamp, curve in source.items():
        assert len(curve) == len(data[lamp]) == 193 and max(curve) > 2 * min(curve)
        errors[lamp] = max(abs(a-b) for a,b in zip(curve, data[lamp]))
    print(name, errors)
    assert max(errors.values()) < 0.0005
PY
