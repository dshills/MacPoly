#!/bin/bash
# Exercise the app's MacCad desk and file watcher without opening any windows.
set -euo pipefail
cd "$(dirname "$0")/../.."
lib="${MACPOLY_DERIVED_DATA:-.build/DD}/Build/Products/Debug"
if [[ "$lib" != /* ]]; then lib="$PWD/$lib"; fi
bin="$lib/MacPoly.app/Contents/MacOS"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/macpoly-cad-link.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -swift-version 6 -parse-as-library -target arm64-apple-macos15.0 \
  -I Sources/PolyGeometry/include -I "$lib" -L "$lib" -Xlinker -rpath -Xlinker "$bin" \
  "$bin/MacPoly.debug.dylib" Scripts/Parity/cad_link.swift -o "$tmp/test"
MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_RECOVERY_DIR="$tmp/Recovery" HOME="$tmp" CFFIXED_USER_HOME="$tmp" "$tmp/test" "$tmp"
