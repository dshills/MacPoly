#!/bin/bash
# Use this checkout's built app objects, replacing only the application entry point.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd -P)
products=${1:-"$root/.build/DerivedData/Build/Products/Release"}
work=${2:?"usage: bash Scripts/Parity/info_reports.sh <matching products> <fresh directory>"}

refuse() {
    echo "Info & Reports: $1 Supply matching full MacPoly app products and intermediates." >&2
    exit 1
}

[[ -d "$products" ]] || refuse "Missing products directory: $products."
products=$(cd "$products" && pwd -P)
config=${products##*/}
arch=$(uname -m)
[[ "$config" == Debug || "$config" == Release ]] || refuse "Expected Debug or Release products."
[[ -x "$products/MacPoly.app/Contents/MacOS/MacPoly" && -s "$products/MacPoly.swiftmodule/$arch-apple-macos.swiftmodule" ]] ||
    refuse "Missing MacPoly app or $arch module."

objects="${products%/Products/*}/Intermediates.noindex/MacPoly.build/$config/MacPoly.build/Objects-normal/$arch"
[[ -s "$objects/MacPoly.LinkFileList" ]] || refuse "Missing $config app link list."
grep -Fxq "$root/Sources/MacPoly/DocumentEditorState.swift" "$objects/MacPoly.SwiftFileList" ||
    refuse "App source list does not match this checkout."

libraries=(-lPolyMCP -lPolyJobs -lPolyMetal -lPolyExchange -lPolyStorage -lPolyEvaluation)
if [[ -d "$root/Sources/PolyAutomation" ]]; then libraries+=(-lPolyAutomation); fi
libraries+=(-lPolyCore -lPolyGeometry)
for lib in "${libraries[@]}"; do
    [[ -s "$products/lib${lib#-l}.a" ]] || refuse "Missing lib${lib#-l}.a."
done

mkdir "$work"
work=$(cd "$work" && pwd -P)
# Like keyboard.py, use the linker's list rather than globbing stale objects.
# Whole-module Release builds may not have a separable @main.
entry=0 editor=0 preferences=0
while IFS= read -r obj || [[ -n "$obj" ]]; do
    [[ -n "$obj" ]] || continue
    [[ "${obj%/*}" == "$objects" && "$obj" == *.o && -f "$obj" && -s "$obj" && ! -L "$obj" ]] ||
        refuse "Missing or mismatched object: $obj."
    case "${obj##*/}" in
        MacPolyApp.o) entry=$((entry + 1)); continue ;;
        DocumentEditorState.o) editor=1 ;;
        UserPreferences.o) preferences=1 ;;
    esac
    printf '%s\n' "$obj"
done < "$objects/MacPoly.LinkFileList" > "$work/editor.list"
[[ $entry == 1 && $editor == 1 && $preferences == 1 ]] ||
    refuse "Need separate app entry and editor objects. Try Debug products."

xcrun swiftc -j 1 -target "$arch-apple-macos15.0" -swift-version 6 \
    -module-cache-path "$work/cache" -parse-as-library -whole-module-optimization \
    -module-name InfoReportsProbe -I "$products" -I "$root/Sources/PolyGeometry/include" \
    "$root/Scripts/Parity/info_reports.swift" \
    -Xlinker -filelist -Xlinker "$work/editor.list" -L "$products" "${libraries[@]}" -lc++ -lz \
    -framework SceneKit -framework ModelIO -framework ImageIO -framework Security -o "$work/info-reports"
HOME="$work" CFFIXED_USER_HOME="$work" MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_SIMULATE_NO_METAL=1 \
    "$work/info-reports" --isolated-defaults
