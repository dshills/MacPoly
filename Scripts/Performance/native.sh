#!/bin/bash
# Link identical benchmark sources to each build, including when the older
# build predates deterministic mesh UUIDs in the benchmark CLI.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# -ne 3 ]]; then
  echo "Usage: Scripts/Performance/native.sh OLD_DERIVED_DATA NEW_DERIVED_DATA NEW_OUTPUT_DIRECTORY" >&2
  exit 2
fi
mkdir "$3"
build() {
  local lib="$1/Build/Products/Release"
  # Before the module split, automation was part of PolyCore.
  local automation=""
  if [[ -f "$lib/libPolyAutomation.a" ]]; then automation=-lPolyAutomation; fi
  xcrun swiftc -swift-version 6 -O -whole-module-optimization -target arm64-apple-macos15.0 \
    -I "$lib" -L "$lib" -I Sources/PolyGeometry/include -lPolyMCP -lPolyExchange -lPolyJobs \
    -lPolyMetal -lPolyEvaluation -lPolyStorage $automation -lPolyCore -lPolyGeometry -lc++ -lz \
    -module-name MacPolyCLI Sources/MacPolyCLI/*.swift -o "$2"
}
build "$1" "$3/before"
build "$2" "$3/after"
for side in before after; do
  "$3/$side" benchmark --seed 421 --json > "$3/$side.json"
done
python3 - "$3" <<'PY'
import json
import sys
from pathlib import Path

folder = Path(sys.argv[1])
before, after = [json.loads((folder / name).read_text()) for name in ("before.json", "after.json")]
if not before["fixtureDigestsSHA256"] or before["fixtureDigestsSHA256"] != after["fixtureDigestsSHA256"]:
    sys.exit("Mesh fixture digests differ")
if before["package100MiBStorage"]["payloadBytes"] != after["package100MiBStorage"]["payloadBytes"]:
    sys.exit("Package sizes differ")
for key, report in before.items():
    if not isinstance(report, dict) or "measurementKind" not in report:
        continue
    other = after[key]
    if report["status"] != "pass" or other["status"] != "pass":
        sys.exit(f"{key} did not pass on both builds. Check the JSON reports.")
    for field in ("latencyMs", "secondaryLatencyMs"):
        if report.get(field):
            print(key, field, report[field]["median"], other[field]["median"])
PY
