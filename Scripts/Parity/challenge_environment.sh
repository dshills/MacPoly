#!/bin/bash
# Run from a clean checkout after building the tracked project.
set -euo pipefail
cd "$(dirname "$0")/../.."
products=${1:-"$PWD/.build/DerivedData/Build/Products/Release"}
mkdir -p .build
out=$(mktemp -d "$PWD/.build/environment.XXXXXX")
echo "Environment evidence $out"
git rev-parse HEAD | tee "$out/revision.txt"
shasum -a 256 "$products"/libPoly{Evaluation,Storage,Automation,Core,Geometry}.a > "$out/libraries.txt"
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 -O -j 2 \
  -module-cache-path "$PWD/.build/EnvironmentModules" -I "$products" -L "$products" \
  -I Sources/PolyGeometry/include -lPolyEvaluation -lPolyStorage -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Parity/challenge_environment.swift -o "$out/challenge"
"$out/challenge" "$out/Autumn.macpoly" 2>&1 | tee "$out/report.txt"
