#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
cli="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/${2:-Release}/macpoly"
mkdir "$1"
out=$(cd "$1" && pwd)
mkdir "$out/profile"
blender=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
  "$blender" -b --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/blend_packed.py -- "$out"
for scene in Paint External; do
  "$cli" blend convert "$out/$scene.blend" "$out/$scene.macpoly" --accept-losses > "$out/$scene.json"
done
python3 - "$out" <<'PY'
import json
import sys
from pathlib import Path
out = Path(sys.argv[1])
package = out / "Paint.macpoly"
assert not list((out / "External.macpoly/images").glob("*"))
image, = (package / "images").glob("*")
assert image.read_bytes() == (out / "Cobalt.png").read_bytes()
mat, = [json.loads(p.read_bytes()) for p in (package / "materials").glob("*.json")]
assert mat["textures"]["baseColor"]["imageSHA256"] == image.stem
assert abs(mat["roughnessFactor"] - .243) < 1e-6 and abs(mat["metallicFactor"] - .72) < 1e-6
PY
python3 Scripts/packed_blend.py "$out/Paint.macpoly" "$out/Returned.blend" --cli "$cli" --blender "$blender" --accept-losses
