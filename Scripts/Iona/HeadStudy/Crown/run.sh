#!/bin/bash
# Offline gallery build. No edits to the application bundle or working gallery.
set -euo pipefail
if [[ $# != 3 ]]; then echo "Usage: bash run.sh Studio-38 Studio-39 new-directory" >&2; exit 2; fi
here="$(cd "$(dirname "$0")" && pwd)"
portraits="$(cd "$1/Projects" && pwd)"
walks="$(cd "$2/Projects" && pwd)"
(cd "$portraits" && shasum -a 256 -c "$here/sources.sha256")
(cd "$walks" && shasum -a 256 -c "$here/walks.sha256")
mkdir "$3"
out="$(cd "$3" && pwd)"
mkdir "$out/Projects" "$out/Walk"
products="${PRODUCTS:-$PWD/.build/Film/Build/Products/Release}"
scratch="$(mktemp -d "$PWD/.build/crown.XXXXXXXX")"
export TMPDIR="$scratch/"
compile() {
    xcrun swiftc -O -j 2 -swift-version 5 -target arm64-apple-macos15.0 \
      -module-cache-path "$scratch/cache" -I "$products" -I Sources/PolyGeometry/include \
      -L "$products" "$@" -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz
}
compile "$here/read.swift" -o "$scratch/read"
compile "$here/apply.swift" -o "$scratch/apply"
for actor in Evan Kenji Amara Priya; do
    mkdir "$scratch/$actor"
    cd "$scratch/$actor"
    ../read "$portraits/$actor.macpoly"
    "${PYTHON:-python3}" -B "$here/flow.py"
    style=()
    if [[ -e wave.txt ]]; then style=(wave); fi
    ../apply "$portraits/$actor.macpoly" "$out/Projects/$actor.macpoly" ${style[@]+"${style[@]}"}
    ../apply "$walks/$actor.macpoly" "$out/Walk/$actor.macpoly" ${style[@]+"${style[@]}"}
done
"${PYTHON:-python3}" -B "$here/verify.py" "$portraits" "$walks" "$out"
