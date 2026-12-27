#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${1:?Choose a fresh evidence directory}"
: "${2:?Supply the matching Debug or Release products directory}"
mkdir "$1"
run=$(cd "$1" && pwd -P)
products=$(cd "$2" && pwd -P)
cli=${MACPOLY_CLI:-"$products/macpoly"}
xcrun swiftc -swift-version 6 -target arm64-apple-macos15.0 -module-cache-path "$run/cache" \
  -I "$products" -L "$products" -I Sources/PolyGeometry/include \
  -lPolyStorage -lPolyExchange -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Parity/collection_export.swift -o "$run/fixture"
"$run/fixture" "$run"
args=("$run/sample.macpoly" --recipe "$run/jobs.json" --json)
"$cli" exchange collection-preflight "${args[@]}" > "$run/review.json"
publish=("$cli" exchange collection-export "${args[@]}" --output "$run/out")
if "${publish[@]}" > "$run/denied.json"; then exit 1; fi
test ! -e "$run/out"
# Only the known, reviewed conversion losses are allowed in this fixture.
"${publish[@]}" --allow-loss materials,hierarchy,lighting > "$run/publish.json"
if "${publish[@]}" --allow-loss materials,hierarchy,lighting > "$run/repeated.json"; then exit 1; fi
mv "$run/out" "$run/relocated"
mkdir "$run/profile"
export BLENDER_USER_RESOURCES="$run/profile" HOME="$run/profile" TMPDIR="$run/profile"
"${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup --disable-autoexec \
  --threads 1 --python-exit-code 1 --python Scripts/Parity/collection_export_blender.py -- "$run/relocated"
