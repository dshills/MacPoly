#!/bin/bash
# Run after a testable local build with the four portrait starter kits.
set -euo pipefail
cd "$(dirname "$0")/../../.."
products=${1:?"Pass the absolute Debug products directory"}
scripts=Scripts/Iona/Ensemble
mkdir -p .build
scratch=$(mktemp -d "$PWD/.build/body-check.XXXXXXXX")
echo "Results in $scratch"
export MACPOLY_OFFSCREEN=1 MACPOLY_ISOLATED_DEFAULTS=1
export CFFIXED_USER_HOME="$scratch/home" MACPOLY_RECOVERY_DIR="$scratch/recovery"
mkdir -p "$CFFIXED_USER_HOME" "$MACPOLY_RECOVERY_DIR"
bin="$products/MacPoly.app/Contents/MacOS"
flags=(-j 2 -parse-as-library -swift-version 5 -module-cache-path "$scratch/modules" -I "$products" -I Sources/PolyGeometry/include -L "$products")
xcrun swiftc "${flags[@]}" -Xlinker -rpath -Xlinker "$bin" "$bin/MacPoly.debug.dylib" "$scripts/BodyCheck.swift" -o "$scratch/check"
"$scratch/check" LocalAssets/CharacterStudio/Kenji.macpoly "$scratch/Kenji.macpoly"
python3 "$scripts/hosts.py" "$products/macpoly" "$scratch/clients"
if [[ ${2:-} == --customize || ${2:-} == --acting || ${2:-} == --style || ${2:-} == --look ]]; then
    xcrun swiftc "${flags[@]}" -Xlinker -rpath -Xlinker "$bin" "$bin/MacPoly.debug.dylib" "$scripts/CustomizeCheck.swift" -o "$scratch/customize"
    "$scratch/customize" "$scratch/Kenji.macpoly" "$scratch/Edited.macpoly"
    python3 -B "$scripts/customize.py" "$products/macpoly" "$scratch/clients" "$scratch/custom"
fi
if [[ ${2:-} == --acting || ${2:-} == --style || ${2:-} == --look ]]; then
    xcrun swiftc "${flags[@]}" -Xlinker -rpath -Xlinker "$bin" "$bin/MacPoly.debug.dylib" "$scripts/ActingCheck.swift" -o "$scratch/acting"
    "$scratch/acting" "$scratch/Edited.macpoly" "$scratch/Acted.macpoly"
    python3 -B "$scripts/acting.py" "$products/macpoly" "$scratch/custom" "$scratch/performances"
fi
if [[ ${2:-} == --style || ${2:-} == --look ]]; then
    xcrun swiftc "${flags[@]}" -Xlinker -rpath -Xlinker "$bin" "$bin/MacPoly.debug.dylib" "$scripts/StyleCheck.swift" -o "$scratch/style"
    "$scratch/style" "$scratch/Acted.macpoly" "$scratch/Styled.macpoly"
    python3 -B "$scripts/style.py" "$products/macpoly" "$scratch/performances" "$scratch/styled"
    xcrun swiftc "${flags[@]}" -O "$scripts/StyleMotion.swift" -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz -o "$scratch/motion"
    "$scratch/motion" "$scratch/Styled.macpoly" "$scratch/styled/"*/Styled.macpoly
fi
if [[ ${2:-} == --look ]]; then
    xcrun swiftc "${flags[@]}" -Xlinker -rpath -Xlinker "$bin" "$bin/MacPoly.debug.dylib" "$scripts/LookCheck.swift" -o "$scratch/look"
    "$scratch/look" "$scratch/styled/Kenji/Styled.macpoly" "$scratch/native"
    python3 -B "$scripts/look.py" "$products/macpoly" "$scratch/styled" "$scratch/views" --native "$scratch/native"
fi
if [[ ${2:-} == --render ]]; then
    xcrun swiftc "${flags[@]}" -O "$scripts/Proof.swift" -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz -o "$scratch/shoot"
    for name in kenji evan amara priya; do
        "$scratch/shoot" "$scratch/clients/$name.macpoly" "$scratch/$name" 640 16 0
    done
fi
