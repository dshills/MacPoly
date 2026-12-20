#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${1:?Choose a new evidence directory}"
: "${2:?Supply the Debug or Release products directory}"
mkdir "$1"
run=$(cd "$1" && pwd -P)
products=$(cd "$2" && pwd -P)
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 -module-cache-path "$run/cache" \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -lz Scripts/Parity/geometry_sockets.swift -o "$run/native"
"$run/native" "$run/native.json"
"${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup --disable-autoexec \
  --threads 1 --python-exit-code 1 --python Scripts/Parity/geometry_sockets_blender.py -- "$run/blender.json"
python3 Scripts/Parity/geometry_sockets.py "$run/native.json" "$run/blender.json" | tee "$run/report.json"
