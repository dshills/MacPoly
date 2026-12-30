#!/bin/bash
# Single-portrait art study. Start from the intact silver-crest study.
set -euo pipefail
if [[ $# != 2 ]]; then echo "Usage: bash run.sh Studio-53/Fuller new-folder" >&2; exit 2; fi
here="$(cd "$(dirname "$0")" && pwd)"
src="$(cd "$1" && pwd)"
(cd "$src" && shasum -a 256 -c "$here/source.sha256")
mkdir "$2"
out="$(cd "$2" && pwd)"
mkdir "$out/Projects"
products="${PRODUCTS:-$PWD/.build/Film/Build/Products/Release}"
work="$(mktemp -d "$PWD/.build/poise.XXXXXXXX")"
export TMPDIR="$work/"
compile() {
    xcrun swiftc -O -j 2 -swift-version 5 -target arm64-apple-macos15.0 \
        -module-cache-path "$work/cache" -I "$products" -I Sources/PolyGeometry/include \
        -L "$products" "$@" -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz
}
compile "$here/read.swift" -o "$work/read"
compile "$here/main.swift" "$here/adjust.swift" "$here/drape.swift" -o "$work/finish"
compile "$here/../ExpressionFrame/read.swift" -o "$work/motion"
compile "$here/body.swift" -o "$work/bodycheck"
cd "$work"
mkdir original revised
python="${PYTHON:-python3}"
./read "$src/Projects/Kenji.macpoly"
"$python" -B "$here/drape.py" shift
./finish "$src/Projects/Kenji.macpoly" shift "$out/Projects/Kenji.macpoly"
(cd original && ../motion "$src/Projects" Kenji)
(cd revised && ../motion "$out/Projects" Kenji)
"$python" -B "$here/../Silver/verify.py" original/Kenji revised/Kenji
(cd revised && "$python" -B "$here/../ExpressionFrame/check.py" Kenji)
mkdir attached
./bodycheck "$out" attached
