#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${1:?Choose a new evidence directory}"
: "${2:?Supply the Debug or Release products directory}"
mkdir "$1"
run=$(cd "$1" && pwd -P)
products=$(cd "$2" && pwd -P)
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 -module-cache-path "$run/cache" \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyStorage -lPolyMetal -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -lz \
  Tests/PolyMetalTests/ShaderPassFixture.swift Scripts/Parity/shader_aov.swift -o "$run/make"
"$run/make" "$run/Panel.macpoly"
images=()
engines=(cpu)
if [[ "${MACPOLY_CHECK_METAL:-0}" == 1 ]]; then engines+=(metal); fi
for engine in "${engines[@]}"
do
  for image in native replay
  do
    "$products/macpoly" render-tiles "$run/Panel.macpoly" --output "$run/$engine-$image.exr" --engine "$engine" \
      --width 32 --height 32 --tile-size 16 --passes --spp 8 --bounces 2 --no-denoise --transparent \
      --checkpoint-dir "$run/checkpoints-$engine" --json > "$run/$engine-$image.json"
  done
  cmp "$run/$engine-native.exr" "$run/$engine-replay.exr"
  images+=("$run/$engine-native.exr")
done
"${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup --disable-autoexec \
  --threads 1 --python-exit-code 1 --python Scripts/Parity/shader_aov.py -- "$run/blender.json" "${images[@]}"
cmp Fixtures/Parity/ShaderAOV/reference.json "$run/blender.json"
