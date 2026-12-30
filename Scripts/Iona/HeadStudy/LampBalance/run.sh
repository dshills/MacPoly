#!/bin/bash
# Local Head II replay. Never write into a gallery.
set -euo pipefail
if [[ $# != 2 ]]; then echo "Usage: bash run.sh Studio-47 new-folder" >&2; exit 2; fi
here="$(cd "$(dirname "$0")" && pwd)"
src="$(cd "$1" && pwd)"
(cd "$src" && shasum -a 256 -c "$here/../Auricle/source.sha256")
mkdir "$2"
out="$(cd "$2" && pwd)"
products="${PRODUCTS:-$PWD/.build/Film/Build/Products/Release}"
work="$(mktemp -d "$PWD/.build/portraitLight.XXXXXXXX")"
export TMPDIR="$work/"
xcrun swiftc -O -j 2 -swift-version 5 -target arm64-apple-macos15.0 \
    -module-cache-path "$work/cache" -I "$products" -I Sources/PolyGeometry/include \
    -L "$products" "$here/apply.swift" -o "$work/apply" \
    -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz
"$work/apply" "$src/Projects" "$out/Projects" Kenji Priya Amara Evan
python3 -B "$here/check.py" "$src" "$out"
