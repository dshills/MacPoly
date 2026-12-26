#!/bin/bash
# Local round trip. Usage: bash Scripts/Parity/mirror_axes.sh NEW_FOLDER [Debug]
set -euo pipefail
cd "$(dirname "$0")/../.."
cli="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/${2:-Release}/macpoly"
mkdir "$1"
out=$(cd "$1" && pwd)
mkdir "$out/profile"
oracle() {
    HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
    "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b -t 1 --factory-startup --disable-autoexec "$@" \
        --python-exit-code 1 --python Scripts/Parity/mirror_axes.py -- "$out"
}
oracle
"$cli" blend convert "$out/Input.blend" "$out/After.macpoly" --accept-losses > "$out/read.json"
"$cli" blend save "$out/After.macpoly" "$out/After.blend" --accept-losses > "$out/write.json"
oracle "$out/After.blend"
python3 - "$out" <<'PY'
import json
from pathlib import Path
import sys

out = Path(sys.argv[1])
expected, actual = [json.loads((out / (name + ".json")).read_text()) for name in ("reference", "After")]
for stage in ('original','edited','axes'):
    for name, value in expected[stage].items():
        assert value == actual[stage][name], (stage, name)
print('Matched all six stacks before and after editing.')
