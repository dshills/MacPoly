#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
cli="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/${2:-Release}/macpoly"
mkdir "$1"
out=$(cd "$1" && pwd)
mkdir "$out/profile"
blender() {
    HOME="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
      "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" -b --factory-startup --disable-autoexec "$@" \
      --python-exit-code 1 --python Scripts/Parity/blend_shading.py -- "$out"
}
blender
"$cli" blend convert "$out/Shading.blend" "$out/Test.macpoly" --accept-losses >"$out/read.json"
"$cli" blend save "$out/Test.macpoly" "$out/Returned.blend" --accept-losses >"$out/write.json"
blender "$out/Returned.blend"
