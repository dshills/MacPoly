#!/bin/bash
# Run from the MacPoly root. PRODUCTS must point to matching built libraries.
set -euo pipefail
cd "$(dirname "$0")/../.."
products=${PRODUCTS:?Expected MacPoly Build/Products/Debug or Release}
work="$PWD/.build/Portrait"
mkdir -p "$work/tmp" "$work/cache"
export TMPDIR="$work/tmp/" XDG_CACHE_HOME="$work/cache" MACPOLY_ISOLATED_DEFAULTS=1
compile() {
  local source=$1
  shift
  xcrun swiftc -j 2 -swift-version 6 -target arm64-apple-macos15.0 \
    -module-cache-path "$work/cache" -I "$products" -L "$products" \
    -I Sources/PolyGeometry/include "$@" -lPolyExchange -lPolyStorage -lPolyEvaluation \
    -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ \
    "Scripts/Portrait/$source.swift" -o "$work/$source"
}
mode=${1:?Expected build, detail, finish, check or measure}
shift
case "$mode" in
  build)
    lee=${1:?Expected Optical.macpoly}
    mira=${2:?Expected Mira.macpoly}
    out=${3:?Expected a new directory}
    shift 3
    compile Grooms -O -parse-as-library Scripts/Portrait/MakeGrooms.swift
    mkdir "$out"
    cp "$(dirname "$mira")"/{CREDIT.md,Infinite-Scan_License.txt} "$out/"
    echo 'Added original fitted scalp, brows, lashes, facial fuzz and strand materials.' >> "$out/CREDIT.md"
    "$work/Grooms" "$lee" "$mira" "$out" "$@" ;;
  check)
    dir=${1:?Expected a generated study directory}
    compile CheckGrooms -Onone -lPolyMCP -lPolyMetal -lPolyJobs
    for portrait in Lee Mira; do
      "$products/macpoly" script run Scripts/Portrait/comb.py --project "$dir/$portrait.macpoly" \
        --output "$dir/${portrait}Trim.macpoly" --libraries "$PWD/Scripts" \
        --allow tools.run,document.edit,document.read --json
    done
    compile Grooms -O -parse-as-library Scripts/Portrait/MakeGrooms.swift
    mkdir "$dir/Retained"
    "$work/Grooms" "$dir/LeeTrim.macpoly" "$dir/MiraTrim.macpoly" "$dir/Retained"
    "$work/CheckGrooms" "$dir" ;;
  detail)
    compile Detail -O -parse-as-library Scripts/Portrait/Grooms.swift
    "$work/Detail" "$@" ;;
  finish)
    compile Finish -O -parse-as-library Scripts/Portrait/Grooms.swift
    "$work/Finish" "$@" ;;
  measure)
    compile MeasureGrooms -O
    "$work/MeasureGrooms" "$@" ;;
  *) echo "Unknown groom command" >&2; exit 1 ;;
esac
