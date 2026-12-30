#!/bin/bash
# Offline gallery study. Source photographs and editable packages stay private.
set -euo pipefail
if [[ $# != 3 ]]; then echo "Usage: bash run.sh Studio-47 scan-folder new-folder" >&2; exit 2; fi
here="$(cd "$(dirname "$0")" && pwd)"
src="$(cd "$1" && pwd)"
(cd "$src" && shasum -a 256 -c "$here/../Auricle/source.sha256")
scan="$(cd "$2" && pwd)"
(cd "$scan" && echo "762544f36d38048ac1ea6ff3f2438171d516d32c44d126756664d0fccbbe1553  head.OBJ" | shasum -a 256 -c -)
mkdir "$3"
out="$(cd "$3" && pwd)"
cp Scripts/Portrait/CREDIT.md "$scan/Infinite-Scan_License.txt" "$out/"
printf '\nStudio 50 samples nasal relief from the scan, then registers and blends the smoothed geometry into four original models. No scanned color maps or full scan meshes are included.\n' >> "$out/CREDIT.md"
products="${PRODUCTS:-$PWD/.build/Film/Build/Products/Release}"
work="$(mktemp -d "$PWD/.build/cartilage.XXXXXXXX")"
export TMPDIR="$work/"
compile() {
    xcrun swiftc -O -j 2 -swift-version 5 -target arm64-apple-macos15.0 \
      -module-cache-path "$work/cache" -I "$products" -I Sources/PolyGeometry/include \
      -L "$products" "$@" -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz
}
compile "$here/../ExpressionFrame/read.swift" -o "$work/read"
compile "$here/../Outline/apply.swift" -o "$work/apply"
names=(Kenji Priya Evan Amara)
cd "$work"
./read "$src/Projects" "${names[@]}"
"${PYTHON:-python3}" -B "$here/relief.py" "$src" "$scan/head.OBJ" "${names[@]}"
./apply "$src/Projects" "$out/Projects" --nasal "${names[@]}"
mkdir reopened
cd reopened
../read "$out/Projects" "${names[@]}"
"${PYTHON:-python3}" -B "$here/../Auricle/check.py" --nasal "${names[@]}"
