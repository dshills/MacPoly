#!/bin/bash
# PRODUCTS points to an existing MacPoly Build/Products/Release folder.
set -euo pipefail
cd "$(dirname "$0")/../.."
products=${PRODUCTS:-"$PWD/.build/DerivedData/Build/Products/Release"}
work="$PWD/.build/Portrait"
mkdir -p "$work/tmp" "$work/cache"
export TMPDIR="$work/tmp/" XDG_CACHE_HOME="$work/cache" MACPOLY_ISOLATED_DEFAULTS=1
case "${1:-}" in
  build)
    xcrun swiftc -O -j 2 -swift-version 6 -target arm64-apple-macos15.0 -parse-as-library \
      -module-cache-path "$work/cache" -I "$products" -L "$products" \
      -I Sources/PolyGeometry/include -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ \
      Scripts/Portrait/Study.swift -o "$work/study" ;;
  skin|eyes|mira)
    mode=$1
    sourceDir=${2:?Expected a source study directory}
    if [[ $mode == mira ]]; then
      author=Mira
      package=Optical
    elif [[ $mode == eyes ]]; then
      author=Eyes
      package=Skin
    else
      author=Skin
      package=Head-4096
    fi
    out=${3:?Expected a new output directory}
    [[ ! -e $out ]] || { echo 'Output already exists' >&2; exit 1; }
    xcrun swiftc -O -j 2 -swift-version 6 -target arm64-apple-macos15.0 \
      -module-cache-path "$work/cache" -I "$products" -L "$products" \
      -I Sources/PolyGeometry/include -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ \
      "Scripts/Portrait/$author.swift" -o "$work/$mode"
    mkdir "$out"
    cp "$sourceDir/CREDIT.md" "$sourceDir/Infinite-Scan_License.txt" "$out/"
    "$work/$mode" "$sourceDir/$package.macpoly" "$out"
    if [[ $mode == mira ]]; then
      echo 'Mira is a new sculpt with modified skin pigment on the fitted mesh.' >> "$out/CREDIT.md"
      portrait=Mira
    elif [[ $mode == eyes ]]; then
      portrait=Optical
      echo 'Modified the eyelids and added original optical eye geometry and textures.' >> "$out/CREDIT.md"
    fi
    if [[ $mode != skin ]]; then
      "$products/macpoly" script run Scripts/Portrait/aim.py --project "$out/$portrait.macpoly" \
        --output "$out/Scripted.macpoly" --libraries "$PWD/Scripts" \
        --allow document.edit,document.read,material.edit,material.read --json
    fi ;;
  check-eyes)
    # The internal MCP registry needs a Debug build with testing enabled.
    xcrun swiftc -Onone -j 2 -swift-version 6 -target arm64-apple-macos15.0 \
      -module-cache-path "$work/cache" -I "$products" -L "$products" \
      -I Sources/PolyGeometry/include -lPolyMCP -lPolyJobs -lPolyMetal -lPolyExchange \
      -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ \
      Scripts/Portrait/CheckEyes.swift -o "$work/check-eyes"
    shift
    "$work/check-eyes" "$@" ;;
  synthetic|scan)
    mode=$1
    out=${2:?Expected a new output directory}
    sourceDir=
    if [[ $mode == scan ]]; then
      archive=${3:?Expected the McGuire lpshead.zip archive}
      sha=cc683bb006de4c1770ffbf0ec6da64c02df0173398001013b3782814b6d619ca
      [[ $(shasum -a 256 < "$archive" | cut -d' ' -f1) == "$sha" ]] || { echo 'Unexpected scan archive' >&2; exit 1; }
      [[ ! -e $out ]] || { echo 'Output already exists' >&2; exit 1; }
      sourceDir=$(mktemp -d "$work/tmp/scan.XXXXXX")
      cleanup() {
        for file in head.OBJ lambertian.jpg bump.png Infinite-Scan_License.txt; do
          if [[ -f "$sourceDir/$file" ]]; then unlink "$sourceDir/$file"; fi
        done
        rmdir "$sourceDir"
      }
      trap cleanup EXIT
      unzip -q "$archive" head.OBJ lambertian.jpg bump.png Infinite-Scan_License.txt -d "$sourceDir"
    fi
    mkdir "$out"
    "$work/study" "$mode" "$out" "$sourceDir"
    if [[ $mode == scan ]]; then
      cp "$sourceDir/Infinite-Scan_License.txt" "$out/"
      cp Scripts/Portrait/CREDIT.md "$out/"
      # Reopen after removing the staging files, even on the same volume.
      cleanup
      trap - EXIT
    fi
    "$work/study" verify "$out" ;;
  render)
    "$work/study" verify "$2"
    export PRODUCTS="$products"
    shift
    python3 Scripts/Portrait/render.py "$@" ;;
  verify) "$work/study" verify "$2" ;;
  *) echo 'Expected build, synthetic, scan, skin, eyes, mira, check-eyes, render or verify' >&2; exit 2 ;;
esac
