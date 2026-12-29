#!/bin/bash
# Offline comparison for the five registered portraits. All paths are local.
set -euo pipefail
if [ "$#" -ne 3 ]; then
  echo "Usage: bash replay.sh FOUNDATION REFERENCES NEW_RESULTS" >&2
  exit 64
fi
absolute() { (cd "$1" && pwd -P); }
src=$(absolute "$(dirname "$0")")
foundation=$(absolute "$1")
references=$(absolute "$2")
mkdir "$3"
work=$(absolute "$3")
cd "$src/../../.."
run="$PWD/.build/human"
P="${P:-$PWD/.build/DD/Build/Products/Debug}"
export TMPDIR="$PWD/.build/tmp/" PYTHONPYCACHEPREFIX="$work/python"
mkdir -p "$TMPDIR" "$run/cache" "$work"/{before,after,refs,fit,Before,After,Projects}
actors=(Kenji Amara Priya Evan Iona)
for actor in "${actors[@]}"; do
  test -d "$foundation/$actor.macpoly"
  for view in Front Side; do
    ln -s "$references/$actor-$view.png" "$work/refs/$actor-$view.png"
  done
done
compile(){ xcrun swiftc -j 2 -swift-version 5 -O -target arm64-apple-macos15.0 -module-cache-path "$run/cache" -I "$P" -I Sources/PolyGeometry/include -L "$P" "$@" -lPolyMetal -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz; }
compile "$src/main.swift" -o "$work/solve"
compile "$src/Render.swift" -o "$work/shoot"
xcrun swiftc -j 2 -O -module-cache-path "$run/cache" "$src/Measure.swift" -o "$work/marks"
"$work/marks" "$work/refs" "$work/refs/"*.png
"$work/shoot" "$foundation" "$work/Before" 640 16 0,1 "${actors[@]}"
"$work/marks" "$work/before" "$work/Before/"*.png
python3 "$src/metrics.py" "$work" "${actors[@]}"
"$work/solve" "$foundation" "$work" "$work/Before" "$work/Projects" "${actors[@]}"
"$work/shoot" "$work/Projects" "$work/After" 640 16 0,1 "${actors[@]}"
"$work/marks" "$work/after" "$work/After/"*.png
python3 "$src/score.py" "$work" "${actors[@]}"
