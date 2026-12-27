#!/bin/bash
# Run the native Q31 check on the actual embedded and signed worker.
set -eu
cd "$(dirname "$0")/../.."
bin="${MACPOLY_DERIVED_DATA:-$PWD/.build/DerivedData}/Build/Products/${1:-Release}"
worker="$bin/MacPoly.app/Contents/Helpers/macpoly-extension-worker"
python3 -c 'from Scripts.build_identity import check_worker; from pathlib import Path; import sys; check_worker(Path(sys.argv[1]))' "$worker"
scratch=$(mktemp -d)
printf 'external test only\n' > "$scratch/canary"
test -r "$scratch/canary"
env -i "$worker" --check-isolation "$scratch/canary"
xcrun swiftc -swift-version 6 -parse-as-library -target arm64-apple-macos15.0 \
  -I "$bin" -I Sources/PolyGeometry/include -L "$bin" \
  -lPolyExchange -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ Scripts/Parity/extensions.swift -o "$scratch/extensions"
"$scratch/extensions" Examples/Extensions "$worker"
