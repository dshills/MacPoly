#!/bin/bash
# Run from any directory with a built MacPolyCLI scheme. Override PRODUCTS for a separate build.
set -euo pipefail
cd "$(dirname "$0")/../.."
p=${PRODUCTS:-"$PWD/.build/DerivedData/Build/Products/Debug"}
blender=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
mkdir -p .build
out=$(mktemp -d "$PWD/.build/character.XXXXXX")
echo "Character challenge evidence in $out"
xcrun swiftc -parse-as-library -target arm64-apple-macos15.0 -swift-version 6 -O -j 2 \
  -module-cache-path "$PWD/.build/CharacterModules" -I "$p" -I Sources/PolyGeometry/include -L "$p" \
  -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Parity/challenge_character.swift Scripts/Parity/challenge_character_return.swift -o "$out/character"
"$out/character" "$out"
"$blender" -b -t 2 --factory-startup --disable-autoexec --offline-mode --python-exit-code 1 \
  --python Scripts/Parity/challenge_character_blender.py -- "$out"
"$out/character" --return "$out"
