#!/bin/bash
# Replay one registered pair of local heads. Only the two input manifest revisions below are supported.
set -euo pipefail
if [[ $# != 3 ]]; then
    echo "Usage: bash run.sh Studio-55/Lighting/earlier.macpoly Portrait-Study new-folder" >&2
    exit 2
fi
here="$(cd "$(dirname "$0")" && pwd)"
seed="$(cd "$1" && pwd)"
study="$(cd "$2" && pwd)"
donor="$study/Head-4096.macpoly"
verify() { (cd "$1" && echo "$2  manifest.json" | shasum -a 256 -c -); }
verify "$seed" 21335aa5d6e3f6405537255c445096a89b8c2b389d4793a6dc8c94f602b67cda
verify "$donor" 6c381737b2cdec090cd8af67d5a7141196f7a57f55568d060116bd1b7b2a78f5
mkdir "$3"
out="$(cd "$3" && pwd)"
mkdir "$out/Projects"
cp "$study/CREDIT.md" "$study/Infinite-Scan_License.txt" "$out/"
cat >>"$out/CREDIT.md" <<'END'

Kenji • Studio 56 uses registered portions of the color, normal and depth
fields on another mesh, with frequency filtering, masking and new shading.
These changes are by MacPoly. Keep this credit with the derived work.
END
products="${PRODUCTS:-$PWD/.build/Film/Build/Products/Release}"
work="$(mktemp -d "$PWD/.build/scan-relief.XXXXXXXX")"
export TMPDIR="$work/"
compile() {
    xcrun swiftc -O -j 2 -swift-version 5 -target arm64-apple-macos15.0 \
        -module-cache-path "$work/cache" -I "$products" -I Sources/PolyGeometry/include \
        -L "$products" "$@" -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz
}
compile "$here/inspect.swift" -o "$work/inspect"
compile "$here/main.swift" "$here/tissue.swift" -o "$work/finish"
compile "$here/control.swift" -o "$work/control"
compile "$here/../ExpressionFrame/read.swift" -o "$work/motion"
if [[ "${RENDER:-0}" == 1 ]]; then
    compile -parse-as-library "$here/still.swift" -o "$work/still"
    compile -parse-as-library "$here/take.swift" -o "$work/take"
fi
cd "$work"
python="${PYTHON:-python3}"
./inspect "$donor" scan
./inspect "$seed" subject
"$python" -B "$here/relief.py"
./finish "$seed" "$donor" "$out/Projects/Kenji.macpoly" 1 depth.bin
./control "$out/Projects/Kenji.macpoly" "$seed" "$work"
export MP_SCAN_RELIEF=1
./motion "$work" Surface
./motion "$out/Projects" Kenji
"$python" -B "$here/validate.py" Surface Kenji
if [[ "${RENDER:-0}" == 1 ]]; then
    for name in Before Surface; do
        ./still "$name.macpoly" "$out/$name" 768 32 Front Three-quarter 36
    done
    ./still "$out/Projects/Kenji.macpoly" "$out/Views" 768 32 Front Three-quarter 36 Profile "Full length" "Portrait • motion"
    ./take "$out/Projects/Kenji.macpoly" frames
    ffmpeg -nostdin -loglevel error -framerate 30 -i 'frames/%02d.png' -vf 'scale=out_color_matrix=bt709,format=yuv420p' \
        -colorspace bt709 -color_primaries bt709 -color_trc bt709 -an -c:v libx264 -threads 2 -crf 13 -movflags faststart "$out/Kenji.mp4"
    ffmpeg -v error -xerror -i "$out/Kenji.mp4" -f null -
fi
echo "Review controls and intermediate files in $work"
