#!/bin/bash
# Exercise the actual surface classifier without setting up a GPU device.
set -euo pipefail
cd "$(dirname "$0")/../.."
source_file="${1:-Sources/PolyMetal/OpenSurfaces.swift}"
work="$(mktemp -d "${TMPDIR:-/tmp}/MacPoly-rims.XXXXXXXX")"
trap 'rm -f "$work/main.swift" "$work/rims"; rmdir "$work"' EXIT
cp Scripts/Performance/SurfaceRims.swift "$work/main.swift"
xcrun swiftc -O -whole-module-optimization "$work/main.swift" "$source_file" -o "$work/rims"
SWIFT_DETERMINISTIC_HASHING=1 "$work/rims"
