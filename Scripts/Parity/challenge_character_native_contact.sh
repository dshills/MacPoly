#!/bin/bash
# Debug libraries expose the same pre-modifier mesh evaluation used by SceneEvaluator.
set -euo pipefail
input=$(cd "${1:?Pass the existing character challenge evidence directory}" && pwd)
cd "$(dirname "$0")/../.."
p=${PRODUCTS:-"$PWD/.build/DerivedData/Build/Products/Debug"}
mkdir -p .build
out=$(mktemp -d "$PWD/.build/native-contact.XXXXXX")
echo "Native contact evidence in $out"
xcrun swiftc -target arm64-apple-macos15.0 -swift-version 6 -O -j 2 \
  -module-cache-path "$PWD/.build/CharacterModules" -I "$p" -I Sources/PolyGeometry/include -L "$p" \
  -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Parity/challenge_character_native_contact.swift -o "$out/contact"
"$out/contact" "$input" "$out/contact.json"
