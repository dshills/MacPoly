#!/bin/bash
# Run with products from MacPolyCLI. No app launch or rendering.
set -euo pipefail
cd "$(dirname "$0")/../.."
p=${PRODUCTS:-"$PWD/.build/DerivedData/Build/Products/Release"}
base="$PWD/.build/p37"
mkdir -p "$base"
out=$(mktemp -d "$base/mira.XXXXXX")
echo "Mira workflow in $out"
mkdir -p "$out/home" "$out/temp"
export HOME="$out/home" CFFIXED_USER_HOME="$out/home" TMPDIR="$out/temp/"
xcrun swiftc -parse-as-library -target arm64-apple-macos15.0 -swift-version 6 -O -j 2 \
  -module-cache-path "$base/modules" -I "$p" -I Sources/PolyGeometry/include -L "$p" \
  -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Parity/workflow_mira.swift -o "$out/native"
"$out/native" "$out"
blender=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
"$blender" -b -t 2 --factory-startup --disable-autoexec --offline-mode --python-exit-code 1 \
  --python Scripts/Parity/workflow_mira_blender.py -- "$out"
cp "$out/workflow.json" "$base/workflow.json"
echo "$base/workflow.json"
