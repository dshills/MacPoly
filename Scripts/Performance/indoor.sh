#!/bin/bash
# Compare two MacPoly Products directories built in the same configuration.
# Run from a checkout that contains Examples/NeoTokyoCyberAlley.macpoly.
set -eu
cd "$(dirname "$0")/../.."
if [ "$#" -ne 3 ]; then
    echo 'Usage: Scripts/Performance/indoor.sh OLD_PRODUCTS NEW_PRODUCTS NEW_OUTPUT_DIRECTORY' >&2
    exit 2
fi
mkdir "$3"
for side in before after; do
    products="$1"
    if [ "$side" = after ]; then products="$2"; fi
    mkdir "$3/$side"
    xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 -I "$products" -L "$products" \
        -I Sources/PolyGeometry/include -lPolyMetal -lPolyEvaluation -lPolyStorage -lPolyCore -lPolyGeometry -lc++ -lz \
        Scripts/Performance/Indoor.swift -o "$3/$side/run"
done
"$3/after/run" "$3/after" 480 windowTruth
for side in before after after before; do
    "$3/$side/run" "$3/$side" 480 windowRaw window fire NeoTokyoCyberAlley | tee -a "$3/$side/results.log"
done
python3 - "$3" <<'PY'
import pathlib, sys, math
root = pathlib.Path(sys.argv[1])
for shot in ['fire', 'fire-1', 'fire-2', 'fire-3', 'fire-4', 'NeoTokyoCyberAlley']:
    a, b = [(root/side/(shot+'.rgba')).read_bytes() for side in ('before','after')]
    assert len(a) == len(b) == 480 * 270 * 4
    error = math.sqrt(sum((x-y)**2 for i,(x,y) in enumerate(zip(a,b)) if i%4 != 3) / (480 * 270 * 3))
    print(shot, 'RGB RMSE in 8-bit levels', round(error, 4))
    assert error < 2, 'Check renders for possible regression'
truth = (root/'after/windowTruth.rgba').read_bytes()
for side in ['before','after']:
    for scene in ['windowRaw','window']:
        test = (root/side/(scene+'.rgba')).read_bytes()
        assert len(test) == len(truth) == 480 * 270 * 4
        rms = math.sqrt(sum((a-b)**2 for i,(a,b) in enumerate(zip(test,truth)) if i%4 != 3) / (480*270*3))
        print(side, scene, 'RGB RMSE vs 512 spp in 8-bit levels', round(rms, 2))
PY
