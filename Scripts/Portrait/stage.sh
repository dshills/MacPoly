#!/bin/bash
# PRODUCTS must point at matching MacPoly libraries on Apple silicon.
set -euo pipefail
cd "$(dirname "$0")/../.."
products=${PRODUCTS:?Expected Build/Products/Debug or Release}
work="$PWD/.build/Portrait"
mkdir -p "$work/tmp" "$work/cache"
export TMPDIR="$work/tmp/" XDG_CACHE_HOME="$work/cache" MACPOLY_ISOLATED_DEFAULTS=1 PYTHONDONTWRITEBYTECODE=1

compile() {
    local source=$1
    shift
    xcrun swiftc -j 2 -swift-version 6 -target arm64-apple-macos15.0 \
        -module-cache-path "$work/cache" -I "$products" -I Sources/PolyGeometry/include \
        "$@" -lc++ "Scripts/Portrait/$source.swift" -o "$work/$source"
}

libs=(-L "$products" -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry)
case "${1:-}" in
    build)
        compile Stage -O "${libs[@]}"
        "$work/Stage" "${2:?Expected the groom study}" "${3:?Expected a new scene directory}" ;;
    check)
        input=${2:?Expected the groom study}
        scenes=${3:?Expected the generated portrait scenes}
        check=${4:?Expected a new check directory}
        mkdir "$check"
        for name in Lee Mira; do
            "$products/macpoly" script run Scripts/Portrait/portrait.py --project "$input/$name.macpoly" \
                --output "$check/${name}Script.macpoly" --libraries "$PWD/Scripts" \
                --allow tools.run,document.edit,document.read --json
        done
        compile CheckStage -Onone -lPolyMCP -lPolyMetal -lPolyJobs "${libs[@]}"
        "$work/CheckStage" "$input" "$scenes" "$check" ;;
    editor)
        app="$products/MacPoly.app/Contents/MacOS"
        compile CheckStage -Onone -DEDITOR "$app/MacPoly.debug.dylib" -Xlinker -rpath -Xlinker "$app"
        MACPOLY_SIMULATE_NO_METAL=1 "$work/CheckStage" "${2:?Groom study}" "${3:?Scenes}" "${4:?Check directory}" ;;
    *) echo 'Expected build, check or editor' >&2; exit 1 ;;
esac
