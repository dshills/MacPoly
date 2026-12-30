#!/bin/bash
# Offline gallery study. Source photographs and editable packages stay private.
set -euo pipefail
if [[ $# != 2 ]]; then echo "Usage: bash run.sh Studio-40 new-folder" >&2; exit 2; fi
here="$(cd "$(dirname "$0")" && pwd)"
src="$(cd "$1" && pwd)"
(cd "$src" && shasum -a 256 -c "$here/source.sha256")
mkdir "$2"
out="$(cd "$2" && pwd)"
products="${PRODUCTS:-$PWD/.build/Film/Build/Products/Release}"
work="$(mktemp -d "$PWD/.build/outline.XXXXXXXX")"
export TMPDIR="$work/"
compile() {
    xcrun swiftc -O -j 2 -swift-version 5 -target arm64-apple-macos15.0 \
      -module-cache-path "$work/cache" -I "$products" -I Sources/PolyGeometry/include \
      -L "$products" "$@" -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz
}
compile "$here/../LidContact/read.swift" -o "$work/read"
compile "$here/apply.swift" -o "$work/apply"
compile "$here/measure.swift" -o "$work/measure"
names=(Kenji Priya Evan Amara)
(cd "$src" && "$work/measure" Reference/*-Front.png Portraits/*/Front.png > "$work/marks")
cd "$work"
./read "$src/Projects" "${names[@]}"
"${PYTHON:-python3}" -B "$here/fit.py" "$src" "${names[@]}"
for group in Projects Walk; do
    ./apply "$src/$group" "$out/$group" "${names[@]}"
done
mkdir reopened
cd reopened
../read "$out/Projects" "${names[@]}"
"${PYTHON:-python3}" -B "$here/verify.py" "${names[@]}"
