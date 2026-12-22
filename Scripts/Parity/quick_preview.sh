#!/bin/bash
# Exercise MacPoly's own AppKit objects without sending events to the desktop.
set -euo pipefail
cd "$(dirname "$0")/../.."
lib="${MACPOLY_DERIVED_DATA:-.build/DerivedData}/Build/Products/Debug"
bin="$PWD/$lib/MacPoly.app/Contents/MacOS"
if [[ "$lib" == /* ]]; then bin="$lib/MacPoly.app/Contents/MacOS"; fi
tmp=$(mktemp -d "${TMPDIR:-/tmp}/macpoly-quick-preview.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -swift-version 6 -parse-as-library -target arm64-apple-macos15.0 \
  -I Sources/PolyGeometry/include -I "$lib" -L "$lib" -Xlinker -rpath -Xlinker "$bin" \
  "$bin/MacPoly.debug.dylib" Scripts/Parity/quick_preview.swift -o "$tmp/test"
MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_RECOVERY_DIR="$tmp/Recovery" HOME="$tmp" CFFIXED_USER_HOME="$tmp" "$tmp/test" "$@"
