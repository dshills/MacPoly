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
# The application writer must work with no Blender executable on its search path.
for scene in Paint Photo External; do
  PATH=/nonexistent "$cli" blend convert "$out/$scene.blend" "$out/$scene.macpoly" --accept-losses > "$out/$scene.json"
done
for scene in Paint Photo; do
  PATH=/nonexistent "$cli" blend save "$out/$scene.macpoly" "$out/$scene-native.blend" --accept-losses > "$out/$scene-native.json"
  python3 Scripts/packed_blend.py "$out/$scene.macpoly" "$out/$scene-checked.blend" --cli "$cli" \
    --blender "$blender" --accept-losses
  cmp "$out/$scene-native.blend" "$out/$scene-checked.blend"
done
python3 - "$out" <<'PY'
import json
import sys
from pathlib import Path
out = Path(sys.argv[1])
assert not list((out / "External.macpoly/images").glob("*"))
for scene, suffix in [('Paint', 'png'), ('Photo', 'jpg')]:
    package = out / f"{scene}.macpoly"
    image, = (package / "images").glob("*")
    assert image.read_bytes() == (out / f"Cobalt.{suffix}").read_bytes()
    assert (out / f"{scene}-native.blend").read_bytes().count(image.read_bytes()) == 1
    materials = [json.loads(p.read_bytes()) for p in (package / "materials").glob("*.json")]
    assert len(materials) == 2
    for mat in materials:
        assert mat["textures"]["baseColor"]["imageSHA256"] == image.stem
        assert abs(mat["roughnessFactor"] - {"Glaze": .243, "Matte": .861}[mat["name"]]) < 1e-6
        assert abs(mat["metallicFactor"] - .72) < 1e-6
print("Verified native PNG and JPEG packing, shared images, shader links, external exclusion and deterministic saves")
PY
