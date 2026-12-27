#!/bin/bash
# Run only this repository's fixed test program. The application uses no Python process.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
products="$2"
mkdir "$1"
run="$(cd "$1" && pwd)"
mkdir "$run/profile"
xcrun swiftc -target arm64-apple-macos15.0 -swift-version 6 -module-cache-path "$run/cache" \
  -I "$root/Sources/PolyGeometry/include" -I "$products" -L "$products" \
  -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz "$here/console.swift" -o "$run/console"
HOME="$run/profile" TMPDIR="$run/profile" BLENDER_USER_RESOURCES="$run/profile" \
  "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup --threads 1 \
  --disable-autoexec --python-exit-code 1 --python "$here/console_blender.py" -- "$run/reference.json"
"$run/console" "$here/console_blender.py" "$run/reference.json" | tee "$run/comparison.txt"
