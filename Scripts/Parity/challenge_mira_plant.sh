#!/bin/bash
# Debug libraries expose the same pre-modifier mesh evaluation used by SceneEvaluator.
set -euo pipefail
input=$(cd "${1:?Pass the existing character challenge evidence directory}" && pwd)
if [[ $# -gt 1 ]]; then copy=$(cd "$2" && pwd); fi
cd "$(dirname "$0")/../.."
p=${PRODUCTS:-"$PWD/.build/DerivedData/Build/Products/Debug"}
mkdir -p .build
out=$(mktemp -d "$PWD/.build/mira-plant.XXXXXX")
echo "Foot rotation experiment in $out"
xcrun swiftc -target arm64-apple-macos15.0 -swift-version 6 -O -j 2 \
  -module-cache-path "$PWD/.build/CharacterModules" -I "$p" -I Sources/PolyGeometry/include -L "$p" \
  -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Parity/challenge_mira_plant.swift -o "$out/plant"
if [[ $# -eq 1 ]]; then
  "$out/plant" "$input" "$out/plant.json"
else
  "$out/plant" "$input" "$out/return.json" "$copy"
  python3 -B Scripts/Parity/challenge_mira_times.py "$input/Mira.glb" "$out"
fi
