#!/bin/bash
# Build the MacPolyCLI Debug target first. Uses real Metal and an isolated SwiftUI window.
set -euo pipefail
cd "$(dirname "$0")/../.."
products="$(cd "$1" && pwd)"
testdir="$(mktemp -d "$PWD/.build/render-studio.XXXXXXXX")"
trap 'rm -rf "$testdir"' EXIT
flags=(-swift-version 6 -target arm64-apple-macos15.0
       -module-cache-path "$PWD/.build/distributed-rendering/cache"
       -I "$products" -I Sources/PolyGeometry/include -L "$products"
       -lPolyJobs -lPolyStorage -lPolyExchange -lPolyMetal -lPolyEvaluation
       -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz)
swiftc "${flags[@]}" Scripts/Distributed/ProofScene.swift -o "$testdir/fixture"
swiftc -parse-as-library "${flags[@]}" Scripts/Distributed/StudioOperator.swift -o "$testdir/operator"
# Compile the same panel and hint as the app without loading the rest of the editor.
{ echo 'import SwiftUI'; sed -n '/^struct StudioHint: View {/,/^}/p' Sources/MacPoly/StudioChrome.swift; } > "$testdir/StudioHint.swift"
swiftc -parse-as-library "${flags[@]}" -D DISTRIBUTED_PANEL_TEST Sources/MacPoly/DistributedPanel.swift \
       "$testdir/StudioHint.swift" Scripts/Distributed/PanelTest.swift -o "$testdir/panel"
settings=(192 128 1)
for option in "${@:2}"; do
    if [[ "$option" == --uhd ]]; then settings=(3840 2160 4); fi
done
job="$("$testdir/fixture" "$testdir" 2 "${settings[@]}")"
python3 -B Scripts/Distributed/check-studio.py "$products/macpoly" "$testdir/operator" "$job" --panel "${@:2}"
