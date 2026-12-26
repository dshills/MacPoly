#!/bin/bash
# Usage: MACPOLY_DERIVED_DATA=.build/DD bash Scripts/Parity/studio_pair.sh OUTPUT [Release|Debug] [BASELINE_CLI]
# Compare two calibrated 800x560 scenes from their saved MacPoly geometry. Leave all EXRs and receipts.
set -euo pipefail
cd "$(dirname "$0")/../.."
config="${2:-Release}"
products="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/$config"
blender="${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}"
resources="${BLENDER_RESOURCES:-/Applications/Blender.app/Contents/Resources/5.3}"
py="$resources/python/bin/python3.13"
spp="${SPP:-32}"
ref="${REFERENCE_SPP:-512}"
export PYTHONDONTWRITEBYTECODE=1
mkdir "$1"
out="$(cd "$1" && pwd -P)"
mkdir "$out/profile"
bash Scripts/Parity/solstice.sh "$out" "$config" studio swatches

render() {
    local cli="$1" stem="$work/$2"
    "$cli" render-tiles "$out/$scene.macpoly" --engine metal --width 800 --height 560 \
        --tile-size 128 --spp "$spp" --sample-start 0 --bounces 8 --clamp-indirect 10 \
        --no-denoise --passes --output "$stem.exr" --json > "$stem.json"
    "$py" Scripts/Parity/studio_compare.py "$work/cycles-$ref-11.exr" "$stem.exr" \
        --scene "$scene" --preview "$stem.png" --config "$resources/datafiles/colormanagement/config.ocio" \
        > "$stem-comparison.json"
    "$py" - "$stem.json" "$stem-comparison.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    render = json.load(f)["result"]
with open(sys.argv[2]) as f:
    comparison = json.load(f)
print(f"{sys.argv[1]}  {render['samplesPerPixel']} spp  {render['metrics']['elapsedMilliseconds']:.0f} ms  "
      f"relative RMSE {comparison['relativeRMSE']:.2%}  AgX SSIM {comparison['displaySSIM']:.5f}")
PY
}

for scene in Swatches Solstice; do
    work="$out/$scene"
    mkdir "$work"
    HOME="$out/profile" TMPDIR="$out/profile" BLENDER_USER_RESOURCES="$out/profile" \
        "$blender" --background --factory-startup --disable-autoexec --threads 3 --python-exit-code 1 \
        --python Scripts/Parity/blender_guard.py --python Scripts/Parity/studio_reference.py \
        -- "$work" cycles "$ref" 11 "$out/$scene.json" > "$work/cycles.log" 2>&1 || {
            tail -20 "$work/cycles.log"
            exit 1
        }
    if [[ -n "${3:-}" ]]; then render "$3" before; fi
    render "$products/macpoly" after
done
