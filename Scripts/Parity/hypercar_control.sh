#!/bin/bash
# bash Scripts/Parity/hypercar_control.sh .build/car-control [Release|Debug] [Hypercar|Watch|Lounge]
# Pass the resulting <fixture>.json as the final argument to studio_reference.py.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# -lt 1 || $# -gt 3 || ( ${2:-Release} != Release && ${2:-Release} != Debug ) ]]; then
  echo 'Expected a new output directory and optional Release or Debug' >&2
  exit 2
fi
fixture=${3:-Hypercar}
case "$fixture" in
  Hypercar) example=HypercarStudioReveal ;;
  Watch) example=CinematicWatchMacro ;;
  Lounge) example=MidCenturyLounge ;;
  *) echo "Expected Hypercar, Watch or Lounge" >&2; exit 2 ;;
esac
source_path=$(cd "Examples/$example.macpoly" && pwd -P)
parent=$(cd "$(dirname "$1")" && pwd -P)
out="$parent/$(basename "$1")"
if [[ "$out" == "$source_path"/* || -e "$out" || -L "$out" ]]; then
  echo 'Choose a new directory outside the source package' >&2
  exit 2
fi
products="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/${2:-Release}"
resources="${BLENDER_RESOURCES:-/Applications/Blender.app/Contents/Resources/5.3}"
mkdir -p .build
work=$(mktemp -d "$PWD/.build/hypercar.XXXXXX")
xcrun swiftc -module-cache-path "$PWD/.build/HypercarModules" -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O -j 2 \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Parity/hypercar_control.swift -o "$work/control"
"$resources/python/bin/python3.13" -B Scripts/Parity/film_color.py \
  "$resources/datafiles/colormanagement/config.ocio" "$work/agx.json" --size 33
mkdir "$out"
"$work/control" "$source_path" "$out" "$work/agx.json" "$fixture"
