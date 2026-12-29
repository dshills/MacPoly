#!/bin/bash
# Run from a testable Debug build and a copy of the XX study. No source package writes.
set -euo pipefail
cd "$(dirname "$0")/../../.."
P="${1:?absolute Debug product directory}"
project="${2:?absolute path to a Phase XX or XXI .macpoly project}"
run="$(mktemp -d "$PWD/.build/head-study.XXXXXXXX")"
host="$P/MacPoly.app/Contents/MacOS"
mkdir "$run/Home" "$run/Temp" "$run/Recovery" "$run/cache"
export TMPDIR="$run/Temp/"
src=Scripts/Iona/HeadStudy
xcrun swiftc -parse-as-library -j 2 -swift-version 5 -target arm64-apple-macos15.0 \
 -module-cache-path "$run/cache" -I "$P" -I Sources/PolyGeometry/include -L "$P" \
 -Xlinker -rpath -Xlinker "$host" "$host/MacPoly.debug.dylib" "$src/eyesProof.swift" -o "$run/eyesProof"
export MACPOLY_OFFSCREEN=1 MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_RECOVERY_DIR="$run/Recovery"
HOME="$run/Home" CFFIXED_USER_HOME="$run/Home" "$run/eyesProof" "$project" "$run" Head 38 capture | tee "$run/session.log"
python3 "$src/eyes-mcp.py" "$P/macpoly" "$project" "$run"
"$P/macpoly" script run "$src/eyes.py" --project "$project" --libraries "$PWD/Scripts" --output "$run/script.macpoly" --allow material.read,material.edit --json > "$run/script.json"
python3 - "$run" <<'PY'
import json, pathlib,sys
d=pathlib.Path(sys.argv[1])
expected=next(s.split()[2] for s in (d/'session.log').read_text().splitlines() if s.startswith('Native base '))
result=json.loads((d/'script.json').read_bytes())
assert result['documentHash']==expected and result['status']=='ok'
print('Matched Studio and Python',expected,d)
PY
sed 's/"ior": 1.32/"ior": 0.99/' "$src/eyes.py" > "$run/refuse.py"
if "$P/macpoly" script run "$run/refuse.py" --project "$project" --libraries "$PWD/Scripts" --output "$run/rejected.macpoly" --allow material.read,material.edit --json > "$run/refuse.log" 2>&1; then
  echo "Expected the out-of-range index to be refused." >&2
  exit 1
fi
test ! -e "$run/rejected.macpoly"
grep -q "'ior' must be a number from 1 to 5" "$run/refuse.log"
