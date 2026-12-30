#!/bin/bash
# Regenerate the four private gallery kits. Run from the MacPoly checkout.
set -euo pipefail
if [[ $# != 2 ]]; then echo "Usage: bash run.sh <Studio-37> <new directory>" >&2; exit 2; fi
here="$(cd "$(dirname "$0")" && pwd)"
source_dir="$(cd "$1" && pwd)"
(cd "$source_dir/Projects" && shasum -a 256 -c "$here/sources.sha256")
mkdir "$2"
out="$(cd "$2" && pwd)"
mkdir "$out/Projects"
products="${PRODUCTS:-$PWD/.build/DD/Build/Products/Debug}"
scratch="$(mktemp -d "$PWD/.build/contact.XXXXXXXX")"
export TMPDIR="$scratch/"
actors=(Kenji Evan Amara Priya)
compile() {
    xcrun swiftc -O -j 2 -swift-version 5 -target arm64-apple-macos15.0 \
      -module-cache-path "$scratch/cache" -I "$products" -I Sources/PolyGeometry/include \
      -L "$products" "$@" -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz
}
compile "$here/read.swift" -o "$scratch/read"
compile -parse-as-library "$here/Rig.swift" -o "$scratch/rig"
cd "$scratch"
./read "$source_dir/Projects" "${actors[@]}"
"${PYTHON:-python3}" -B "$here/fit.py" "${actors[@]}"
./rig "$source_dir/Projects" "$out/Projects" "${actors[@]}"
"${PYTHON:-python3}" -B "$here/verify.py" "${actors[@]}"
for actor in "${actors[@]}"; do
    mkdir -p "$out/Portraits/$actor"
    cp "$source_dir/Portraits/$actor/Front.png" "$out/Portraits/$actor/"
done
