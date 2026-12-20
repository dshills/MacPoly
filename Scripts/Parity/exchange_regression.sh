#!/bin/bash
# Recheck shared geometry, materials and character deformation after exchange changes.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir "$1"
out=$(cd "$1" && pwd)
blender="${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}"
reader=("$blender" --background --factory-startup --disable-autoexec -t 2 --python-exit-code 1 --python)
bash Scripts/Parity/placement_exchange.sh "$out/placements" Release
bash Scripts/Parity/tiles.sh "$out/cloth" Release 2048
"${reader[@]}" Scripts/Parity/tile_consumer.py -- "$out/cloth"
mkdir "$out/character"
cp -R docs/milestones/P09-Medusa.macpoly "$out/character/Medusa.macpoly"
bash Scripts/Parity/medusa.sh "$out/character" Release export
"${reader[@]}" Scripts/Parity/rig_consumer.py -- "$out/character/Tide.glb" "$out/character/consumer.json" \
    --reference "$out/character/Native.json"
