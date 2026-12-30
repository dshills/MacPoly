#!/bin/bash
# Offline four-head study. The seed files and reference images stay local.
set -euo pipefail
if [[ $# != 2 ]]; then echo "Usage: bash run.sh source-folder new-folder" >&2; exit 2; fi
here="$(cd "$(dirname "$0")" && pwd)"
src="$(cd "$1" && pwd)"
(cd "$src" && shasum -a 256 -c "$here/source.sha256")
mkdir "$2"
out="$(cd "$2" && pwd)"
mkdir "$out/Projects"
products="${PRODUCTS:-$PWD/.build/Film/Build/Products/Release}"
work="$(mktemp -d "$PWD/.build/aperture.XXXXXXXX")"
export TMPDIR="$work/"
compile() {
    xcrun swiftc -O -j 2 -swift-version 5 -target arm64-apple-macos15.0 \
        -module-cache-path "$work/cache" -I "$products" -I Sources/PolyGeometry/include \
        -L "$products" "$@" -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz
}
compile "$here/../ExpressionFrame/read.swift" -o "$work/read"
compile "$here/../ExpressionFrame/measure.swift" -o "$work/measure"
compile "$here/main.swift" "$here/stage.swift" -o "$work/apply"
cd "$work"
names=(Kenji Priya Amara Evan)
python="${PYTHON:-python3}"
for folder in References Renders; do
    mkdir -p Inputs/"$folder"
    (cd "$src/Inputs/$folder" && "$work/measure" *.png > "$work/Inputs/$folder/marks")
done
./read "$src/seed" "${names[@]}"
"$python" -B "$here/warp.py" "${names[@]}"
./apply "$src/seed" "$out/Projects" "${names[@]}"
mkdir loaded
cd loaded
../read "$out/Projects" "${names[@]}"
"$python" -B "$here/../ExpressionFrame/check.py" "${names[@]}"
"$python" -B "$here/rings.py" "${names[@]}"
