#!/bin/bash
# One fitted local Mira. Never overwrite the original study or an existing output folder.
set -euo pipefail
if [[ $# != 2 ]]; then echo "Expected Portrait-Crown-Ends/Scenes new-output-folder" >&2;exit 2;fi
here="$(cd "$(dirname "$0")" && pwd)"
src="$(cd "$1" && pwd)"
portrait="$src/Mira-front-Rim.macpoly"
(cd "$portrait" && echo 'f39cea025e27eac03f63fb1c6f99a32eb915341a30aae553b79a0984efb7c9ec  manifest.json' | shasum -a 256 -c -)
mkdir "$2"
out="$(cd "$2" && pwd)"
mkdir "$out/Projects" "$out/Checks"
cp "$src/CREDIT.md" "$src/Infinite-Scan_License.txt" "$out/"
cat >>"$out/CREDIT.md" <<'TXT'

Recognition · Studio 57. This MacPoly derivative animates Mira, a fictional
adult character developed from the credited scan. Changes include new sculpt
fields, eyelids, wet line and brow motion, coordinated lash emitters, facial
animation, eye aiming, individual shape controls and studio lighting.
TXT
products="${PRODUCTS:-$PWD/.build/Film/Build/Products/Release}"
work="$(mktemp -d "$PWD/.build/recognition.XXXXXXXX")"
export TMPDIR="$work/"
compile() {
    xcrun swiftc -O -j 2 -swift-version 5 -target arm64-apple-macos15.0 \
        -module-cache-path "$work/cache" -I "$products" -I Sources/PolyGeometry/include \
        -L "$products" "$@" -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz
}
compile "$here/read.swift" -o "$work/read"
compile "$here/main.swift" -o "$work/compose"
compile "$here/poses.swift" -o "$work/poses"
compile -parse-as-library "$here/show.swift" -o "$work/show"
cd "$work"
python="${PYTHON:-python3}"
project="$out/Projects/Mira.macpoly"
./read "$portrait"
"$python" -B "$here/perform.py"
./compose "$portrait" "$project" | tee "$out/Checks/build.txt"
./poses "$project" "$portrait"
"$python" -B "$here/audit.py" | tee "$out/Checks/attachment.txt"
if [[ "${RENDER:-0}" == 1 ]]; then
    ./show "$project" "$out/Portraits" 672 36 44 26 44@Three-quarter 12@Eyes > "$out/Checks/stills.log" 2>&1
    ./show "$portrait" "$out/Previous" 672 36 0 > "$out/Checks/source.log" 2>&1
    ./show "$project" frames 352 10 movie > "$out/Checks/movie.log" 2>&1
    ffmpeg -nostdin -loglevel error -framerate 24 -i 'frames/%02d.png' -vf 'scale=out_color_matrix=bt709,format=yuv420p' -colorspace bt709 -color_primaries bt709 -color_trc bt709 -an -c:v libx264 -threads 2 -crf 12 -movflags faststart "$out/Mira.mp4"
    ffprobe -v error -select_streams v -show_entries stream=width,height,nb_frames,duration -of csv=p=0 "$out/Mira.mp4" |tee "$out/Checks/movie.txt"
    ffmpeg -v error -xerror -i "$out/Mira.mp4" -f null -
fi
