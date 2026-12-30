#!/bin/bash
# Run the app manager without launching the app or requesting a Metal device.
set -euo pipefail
cd "$(dirname "$0")/../.."
p=${PRODUCTS:-"$PWD/.build/DerivedData/Build/Products/Debug"}
mkdir -p .build
out=$(mktemp -d "$PWD/.build/render-history.XXXXXX")
echo "Render history evidence in $out"
# Same-file extension replays late events through the private manager callback.
cat Sources/MacPoly/RenderJobManager.swift Scripts/Parity/challenge_render_history.swift > "$out/Probe.swift"
xcrun swiftc -parse-as-library -target arm64-apple-macos15.0 -swift-version 6 -j 2 \
  -module-cache-path "$PWD/.build/HistoryModules" -I "$p" -I Sources/PolyGeometry/include -L "$p" \
  -lPolyJobs -lPolyMetal -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
  "$out/Probe.swift" Sources/MacPoly/GraphicsResetNotice.swift -o "$out/probe"
TMPDIR="$out/" "$out/probe" "$out"
