#!/bin/bash
# Replay the two archived studies on the original Recognition project.
set -euo pipefail
if [[ $# != 2 ]]; then
    echo "Expected Studio-57 folder and a fresh output directory" >&2
    exit 2
fi
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../../.." && pwd)"
input="$(cd "$1" && pwd)"
sourceProject="$input/Projects/Mira.macpoly"
products="${PRODUCTS:-$root/.build/Film/Build/Products/Release}"
[[ -d "$products" && -d "$sourceProject" && -f "$input/CREDIT.md" && -f "$input/Infinite-Scan_License.txt" ]] ||
    { echo "Missing Release products, Recognition project or scan credits" >&2; exit 1; }
mkdir "$2"
out="$(cd "$2" && pwd)"
cp "$input/CREDIT.md" "$input/Infinite-Scan_License.txt" "$out/"
cat >> "$out/CREDIT.md" <<'TXT'

Studio 58 and 59. Revised Mira's eye materials, gaze and lid motion.
Refitted upper and lower lashes, blink deformation and skin textures.
TXT
work="$(mktemp -d "$root/.build/mira-refine.XXXXXXXX")"
export TMPDIR="$work/"
compile() {
    xcrun swiftc -O -j 2 -swift-version 5 -target arm64-apple-macos15.0 \
        -module-cache-path "$work/cache" -I "$products" -I "$root/Sources/PolyGeometry/include" \
        -L "$products" "$@" -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz
}
compile "$here/Eyes/main.swift" -o "$work/eyes"
compile "$here/Eyes/fixation.swift" -o "$work/fixation"
compile "$here/Lashes/main.swift" "$here/Lashes/Lash.swift" "$here/Lashes/Skin.swift" -o "$work/lashes"
compile "$here/Lashes/check.swift" -o "$work/check"
eyes="$out/Eyes.macpoly"
final="$out/Mira.macpoly"
"$work/eyes" "$sourceProject" "$eyes"
"$work/fixation" "$eyes" "$sourceProject"
"$work/lashes" "$eyes" "$final"
"$work/check" "$final" "$eyes"
