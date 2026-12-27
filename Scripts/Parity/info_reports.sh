#!/bin/bash
# Compile only the actual editor state and its direct dependencies. No app launch.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
products=${1:-"$root/.build/DerivedData/Build/Products/Release"}
work=${2:?"usage: bash Scripts/Parity/info_reports.sh <matching products> <fresh directory>"}
mkdir "$work"
xcrun swiftc -j 1 -target "$(uname -m)-apple-macos15.0" -swift-version 6 \
    -module-cache-path "$work/cache" -parse-as-library -whole-module-optimization \
    -module-name InfoReportsProbe -I "$products" -I "$root/Sources/PolyGeometry/include" \
    "$root/Scripts/Parity/info_reports.swift" \
    "$root/Sources/MacPoly"/{DocumentEditorState,UserPreferences,EditorCameraController,SculptLevelsView,GroomInspector}.swift \
    -L "$products" -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz -o "$work/info-reports"
"$work/info-reports" --isolated-defaults
