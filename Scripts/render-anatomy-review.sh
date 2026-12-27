#!/bin/bash
# With the focused Debug modules built, generate a fresh comparison under .build.
set -euo pipefail
cd "$(dirname "$0")/.."
derived="${MACPOLY_DERIVED_DATA:-$PWD/.build/DD}"
mode="${1:-}"
configuration=Debug
if [[ "$mode" == --timing || "$mode" == --readiness ]]; then configuration=Release; fi
products="$derived/Build/Products/$configuration"
test -f "$products/libPolyEvaluation.a" || { echo "Build the selected configuration of MacPoly-Focused first." >&2; exit 1; }
mkdir -p .build/anatomy
run=$(mktemp -d "$PWD/.build/anatomy/replay.XXXXXX")
echo "Replay in $run"
export TMPDIR="$run/tmp/" CLANG_MODULE_CACHE_PATH="$run/cache"
mkdir -p "$TMPDIR" "$CLANG_MODULE_CACHE_PATH"
dev="$(xcode-select -p)/Platforms/MacOSX.platform/Developer"
git rev-parse HEAD > "$run/revision"
compile() {
    xcrun swiftc -j 2 -O -swift-version 6 -enable-upcoming-feature ExistentialAny \
        -target "$(uname -m)-apple-macos15.0" -module-cache-path "$run/cache" \
        -I "$products" -I Sources/PolyGeometry/include -F "$dev/Library/Frameworks" \
        -I "$dev/usr/lib" -L "$dev/usr/lib" -L "$products" \
        -lPolyExchange -lPolyEvaluation -lPolyAutomation -lPolyStorage -lPolyCore -lPolyGeometry -lc++ "$@"
}
case "$mode" in
    --performance)
        shift
        [[ $# -gt 0 ]] || set -- Jump Idle Walk Reach Combined Breathing Retimed
        compile -parse-as-library Sources/PolyMetal/StudioSoftwarePreview.swift \
            Scripts/Parity/body-dynamics-performance{,-fixtures,-portrait}.swift -lz -o "$run/performance"
        "$run/performance" "$run/frames" "$@" | tee "$run/controls.log"
        if [[ " $* " == *" --movie "* ]] && command -v ffmpeg >/dev/null; then
            for folder in "$run/frames"/*; do
                bash Scripts/Parity/body-dynamics-performance-film.sh "$folder"
            done
        fi
        exit 0 ;;
    --pressure-checks)
        [[ $# == 1 ]] || exit 2
        compile -parse-as-library Scripts/Parity/body-dynamics-pressure{,-tests}.swift -o "$run/check"
        "$run/check" | tee "$run/pressure.log"
        compile -parse-as-library Scripts/Parity/body-dynamics-fit-checks.swift -o "$run/fit"
        "$run/fit" | tee "$run/fits.log"
        exit 0 ;;
    --pressure)
        shift
        fixture=poses
        layers=fitted
        for opt in "$@"; do
            case "$opt" in
                --run) fixture=upper ;;
                --loose|--stack|--swap)
                    [[ $layers == fitted ]] || { echo "Choose one panel configuration." >&2; exit 2; }
                    layers=${opt#--} ;;
                --theo|--high|--blouse|--sample|--measure-only|--off) ;;
                --export) echo "M10 is a pressure trial. Export would omit the correction." >&2; exit 2 ;;
                *) echo "Unknown pressure option $opt" >&2; exit 2 ;;
            esac
        done
        cp "Scripts/Parity/body-dynamics-$fixture.swift" "$run/main.swift"
        compile -D VOLUME_STUDY -D PRESSURE_STUDY Sources/PolyMetal/StudioSoftwarePreview.swift \
            Scripts/Parity/body-dynamics-{cage,volume,pressure,clothing}.swift "$run/main.swift" -o "$run/render"
        "$run/render" "$run/frames" "$@" | tee "$run/controls.log"
        python3 Scripts/Parity/body_dynamics_pressure_check.py "$run/frames" "$@" | tee "$run/report.log"
        for folder in "$run/frames" "$run/frames"/{0,50,100}; do
            [[ -f "$folder/contact.csv" ]] || continue
            title="Run · $layers"
            if [[ $fixture == poses ]]; then title="Lift and stop · $layers · support ${folder##*/}%"; fi
            if [[ "$*" == *--off* ]]; then title="$title · pressure disabled"; fi
            if [[ "$*" != *--measure-only* ]]; then
                python3 Scripts/Parity/body_dynamics_pressure.py "$folder" "$folder/replay.html" "$title"
            fi
        done
        exit 0 ;;
    --volume)
        shift
        fixture=poses
        for opt in "$@"; do
            case "$opt" in
                --seat|--run)
                    [[ $fixture == poses ]] || { echo "Choose either --seat or --run." >&2; exit 2; }
                    if [[ $opt == --seat ]]; then fixture=lower; else fixture=upper; fi ;;
                --theo|--high|--blouse|--sample|--measure-only) ;;
                --export) echo "M9 is a post-skin study. Scene and GLB export would omit the correction." >&2; exit 2 ;;
                *) echo "Unknown volume study option $opt" >&2; exit 2 ;;
            esac
        done
        cp "Scripts/Parity/body-dynamics-$fixture.swift" "$run/main.swift"
        compile -D VOLUME_STUDY Sources/PolyMetal/StudioSoftwarePreview.swift \
            Scripts/Parity/body-dynamics-{cage,volume}.swift "$run/main.swift" -o "$run/render"
        "$run/render" "$run/frames" --quick "$@" | tee "$run/controls.log"
        if [[ "$*" != *--measure-only* ]]; then
            title="Lean and recline"
            if [[ $fixture == lower ]]; then title="Sit and stand"; fi
            if [[ $fixture == upper ]]; then title="Running stride"; fi
            python3 Scripts/Parity/body_dynamics_volume.py "$run/frames" "$run/replay.html" "$title"
        fi
        exit 0 ;;
    --session|--panel)
        check="${mode#--}"
        bin="${MACPOLY_DEBUG_BIN:-$products/MacPoly.app/Contents/MacOS}"
        xcrun swiftc -j 2 -parse-as-library -swift-version 6 -target "$(uname -m)-apple-macos15.0" \
            -module-cache-path "$run/cache" -I Sources/PolyGeometry/include -I "$products" -L "$products" \
            -Xlinker -rpath -Xlinker "$bin" "$bin/MacPoly.debug.dylib" \
            "Scripts/Parity/body-dynamics-$check.swift" -o "$run/$check"
        MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_RECOVERY_DIR="$run/Recovery" HOME="$run" \
            MACPOLY_OFFSCREEN=1 MACPOLY_SIMULATE_NO_METAL=1 CFFIXED_USER_HOME="$run" "$run/$check" "$run" | tee "$run/$check.log"
        exit 0 ;;
    --readiness)
        cp Scripts/Parity/body-dynamics-timing.swift "$run/main.swift"
        xcrun swiftc -j 2 -swift-version 6 -O -target "$(uname -m)-apple-macos15.0" \
            -I "$products" -I Sources/PolyGeometry/include -L "$products" -module-cache-path "$run/cache" \
            -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
            Sources/PolyMetal/StudioSoftwarePreview.swift "$run/main.swift" -o "$run/time"
        for side in off on; do
            "$run/time" "--$side" --no-render | tee "$run/$side.log"
            "$run/time" "--$side" --natural "$run" | tee "$run/$side-natural.log"
        done
        "$run/time" --on --paired | tee "$run/paired.log"
        exit 0 ;;
    --timing)
        cp Scripts/Parity/body-dynamics-timing.swift "$run/main.swift"
        compile Sources/PolyMetal/StudioSoftwarePreview.swift "$run/main.swift" -o "$run/time"
        for side in off on; do "$run/time" "--$side" | tee "$run/$side.log"; done
        "$run/time" --on --paired | tee "$run/paired.log"
        exit 0 ;;
    --lower|--upper)
        shift
        cp "Scripts/Parity/body-dynamics-${mode#--}.swift" "$run/main.swift"
        compile Sources/PolyMetal/StudioSoftwarePreview.swift "$run/main.swift" -o "$run/render"
        "$run/render" "$run/frames" "$@" | tee "$run/controls.log"
        if [[ "$*" != *--measure-only* ]]; then
            python3 Scripts/Parity/body_dynamics_regions.py "$run/frames" "$run/replay.html" "$@"
        fi
        if [[ "$*" == *--export* ]]; then
            compile Scripts/Parity/body-dynamics-delivery.swift -o "$run/verify"
            "$run/verify" "$run/frames/Study.macpoly" "$run/frames/Study.glb" | tee "$run/surfaces.log"
        fi
        exit 0 ;;
    --mask)
        shift
        cp Scripts/Parity/body-dynamics-mask.swift "$run/main.swift"
        compile Sources/PolyMetal/StudioSoftwarePreview.swift "$run/main.swift" -o "$run/render"
        "$run/render" "$run/frames" "$@" | tee "$run/controls.log"
        if [[ "$*" != *--measure-only* ]]; then
            python3 Scripts/Parity/body_dynamics_mask.py "$run/frames" "$run/replay.html"
        fi
        if [[ "$*" == *--export* ]]; then
            compile Scripts/Parity/body-dynamics-delivery.swift -o "$run/verify"
            "$run/verify" "$run/frames/Left.macpoly" "$run/frames/Left.glb" | tee "$run/surfaces.log"
        fi
        exit 0 ;;
    --poses)
        shift
        cp Scripts/Parity/body-dynamics-poses.swift "$run/main.swift"
        compile Sources/PolyMetal/StudioSoftwarePreview.swift "$run/main.swift" -o "$run/render"
        "$run/render" "$run/frames" "$@" | tee "$run/controls.log"
        if [[ "$*" == *--export* ]]; then
            compile Scripts/Parity/body-dynamics-delivery.swift -o "$run/verify"
            "$run/verify" "$run/frames/Study.macpoly" "$run/frames/Study.glb" | tee "$run/surfaces.log"
        fi
        exit 0 ;;
esac
cp Scripts/Parity/body-dynamics.swift "$run/main.swift"
compile Sources/PolyMetal/StudioSoftwarePreview.swift "$run/main.swift" -o "$run/render"
"$run/render" "$run/frames" "$@" | tee "$run/controls.log"
python3 Scripts/Parity/body_dynamics_replay.py "$run/frames" "$run/replay.html"
echo "Open $run/replay.html"
if [[ "$*" == *--export* ]]; then
    compile Scripts/Parity/body-dynamics-delivery.swift -o "$run/verify"
    "$run/verify" "$run/frames/Morgan.macpoly" "$run/frames/Morgan.glb" | tee "$run/surfaces.log"
fi
