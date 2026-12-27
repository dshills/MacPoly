#!/bin/bash
# Export dressed walks that are built in code and compare bone rotations, wrists, hands and planted boots with
# background Blender. Two altered copies then prove that a bone which only turns wrongly is found.
# Usage: walk_rotation.sh <fresh output directory> <matching build products directory>
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${1:?Choose a fresh evidence directory}"
: "${2:?Supply the matching MacPoly build products directory}"
mkdir "$1"
run=$(cd "$1" && pwd -P)
products=$(cd "$2" && pwd -P)
mkdir "$run/profile" "$run/tmp"
export TMPDIR="$run/tmp/" PYTHONDONTWRITEBYTECODE=1
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 -module-cache-path "$run/cache" \
    -I "$products" -L "$products" -I Sources/PolyGeometry/include \
    -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
    Scripts/Parity/walk_rotation.swift -o "$run/sample"

compare() { # folder: leaves consumer.json also when the comparison fails
    local clip joints shapes frames fps
    IFS=$'\t' read -r clip joints shapes frames fps < <(python3 -c 'import json, sys
f = json.load(open(sys.argv[1])); print(*(f[k] for k in ("clip", "joints", "shapes", "frames", "fps")), sep="\t")' "$1/fixture.json")
    HOME="$run/profile" BLENDER_USER_RESOURCES="$run/profile" \
    "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup --disable-autoexec \
        --threads 2 --python-exit-code 1 --python Scripts/Parity/blender_guard.py --python Scripts/Parity/rig_consumer.py \
        -- "$1/Walk.glb" "$1/consumer.json" --reference "$1/reference.json" --bind "$1/bind.json" --action "$clip" \
        --fps "$fps" --frames "$frames" --joints "$joints" --shapes "$shapes" > "$1/blender.log" 2>&1
}

# Move, heading and wrist swing in degrees.
mkdir "$run/walk" "$run/carry"
"$run/sample" walk 0 40 "$run/walk" & first=$!
"$run/sample" carryWalk 75 40 "$run/carry" & second=$!
wait "$first"
wait "$second"

status=0
for name in walk carry; do
    compare "$run/$name" || { echo "Blender comparison of $name failed. See $run/$name/blender.log"; status=1; }
    if [ -f "$run/$name/consumer.json" ]; then python3 Scripts/Parity/walk_rotation.py report "$run/$name" || status=1; fi
done

while IFS=: read -r name bone; do
    mkdir "$run/$name"
    cp "$run/walk/fixture.json" "$run/walk/bind.json" "$run/walk/reference.json" "$run/$name/"
    python3 Scripts/Parity/walk_rotation.py freeze "$run/walk/Walk.glb" "$run/$name/Walk.glb" "$bone"
    if compare "$run/$name"; then echo "Blender accepted a frozen $bone"; status=1; fi
    python3 Scripts/Parity/walk_rotation.py report "$run/$name" --expect-failure "$bone" || status=1
done <<< $'frozen-twist:Forearm Twist.R\nfrozen-toes:Toes.L'
[ "$status" = 0 ] && echo "Walk rotation check passed"
exit "$status"
