#!/bin/bash
# Run with a testable Debug build and a study XVII, XXXVII (--finish), XXXVIII (--contact) or LVI (--scan) project.
set -euo pipefail
cd "$(dirname "$0")/../../.."
P="${1:?absolute Debug product directory}"
project="${2:?absolute path to a study .macpoly project}"
mode="${3:---legacy}"
[[ "$mode" == "--legacy" || "$mode" == "--finish" || "$mode" == "--contact" || "$mode" == "--scan" ]] || exit 64
run="$(mktemp -d "$PWD/.build/head-study.XXXXXXXX")"
host="$P/MacPoly.app/Contents/MacOS"
mkdir "$run/Home" "$run/Temp" "$run/Recovery" "$run/cache"
export TMPDIR="$run/Temp/"
src=Scripts/Iona/HeadStudy
xcrun swiftc -parse-as-library -j 2 -swift-version 5 -target arm64-apple-macos15.0 \
 -module-cache-path "$run/cache" -I "$P" -I Sources/PolyGeometry/include -L "$P" \
 -Xlinker -rpath -Xlinker "$host" "$host/MacPoly.debug.dylib" "$src/studioProof.swift" -o "$run/studioProof"
export MACPOLY_OFFSCREEN=1 MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_RECOVERY_DIR="$run/Recovery"
frame=38
if [[ "$mode" == "--contact" ]]; then frame=16; fi
if [[ "$mode" == "--scan" ]]; then frame=0; fi
HOME="$run/Home" CFFIXED_USER_HOME="$run/Home" "$run/studioProof" "$project" "$run" Head "$frame" capture "$mode" | tee "$run/session.log"
python3 "$src/skin-mcp.py" "$P/macpoly" "$project" "$run" "$mode"
"$P/macpoly" script run "$src/sliders.py" --project "$project" --libraries "$PWD/Scripts" --output "$run/script.macpoly" --allow tools.run --json > "$run/script.json"
python3 - "$run" <<'PY'
import json, pathlib,sys
d=pathlib.Path(sys.argv[1])
expected=next(s.split()[2] for s in (d/'session.log').read_text().splitlines() if s.startswith('Native base '))
result=json.loads((d/'script.json').read_bytes())
assert result['documentHash']==expected and result['status']=='ok'
print('Matched Studio and Python',expected,d)
PY
if "$P/macpoly" script run "$src/refusal.py" --project "$project" --libraries "$PWD/Scripts" --output "$run/rejected.macpoly" --allow tools.run --json > "$run/refusal.log" 2>&1; then
  echo "Expected an invalid key to cancel the script." >&2
  exit 1
fi
test ! -e "$run/rejected.macpoly"
grep -q "Shape key 'Unknown shape' was not found" "$run/refusal.log"
