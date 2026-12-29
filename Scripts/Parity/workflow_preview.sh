#!/bin/bash
# Usage: bash Scripts/Parity/workflow_preview.sh .build/preview-run
set -euo pipefail
cd "$(dirname "$0")/../.."
out=${1:?Supply a fresh results folder}
mkdir -p "$(dirname "$out")"
mkdir "$out"
out=$(cd "$out" && pwd)
lib="${MACPOLY_DERIVED_DATA:-$PWD/.build/DerivedData}/Build/Products/Debug"
bin="$lib/MacPoly.app/Contents/MacOS"
xcrun swiftc -swift-version 6 -parse-as-library -target arm64-apple-macos15.0 \
  -I Sources/PolyGeometry/include -I "$lib" -L "$lib" -Xlinker -rpath -Xlinker "$bin" \
  -module-cache-path "$out/modules" "$bin/MacPoly.debug.dylib" Scripts/Parity/workflow_preview.swift -o "$out/probe"
for shot in CinematicWatchMacro MidCenturyLounge; do
  home="$out/$shot-home"
  mkdir "$home"
  MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_RECOVERY_DIR="$home/Recovery" HOME="$home" CFFIXED_USER_HOME="$home" \
    "$out/probe" "$shot" "$out/$shot"
done
