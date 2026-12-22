#!/bin/bash
# Compare two existing Release builds with one headless Metal harness.
# PLAYBACK_FRAMES=480 EDIT_FRAMES=240 (multiples of 24). Both use 24 warmups.
# MAX_P95_RATIO=1.30 MAX_PEAK_INCREASE_MIB=64 MAX_GROWTH_MIB=128 MAX_PEAK_MIB=4096
# are local regression limits. No display presentation or event timing is inferred.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# -ne 3 ]]; then
  echo "Usage: Scripts/Performance/playback.sh OLD_DERIVED_DATA NEW_DERIVED_DATA NEW_OUTPUT_DIRECTORY" >&2
  exit 2
fi
mkdir "$3"
output="$(cd "$3" && pwd)"
build() {
  local lib="$1/Build/Products/Release" out="$output/$2"
  mkdir "$out"
  xcrun swiftc -swift-version 6 -O -target arm64-apple-macos15.0 -I "$lib" -L "$lib" \
    -I Sources/PolyGeometry/include -lPolyMetal -lPolyEvaluation -lPolyStorage -lPolyCore \
    -lPolyGeometry -lc++ -lz Scripts/Performance/Playback.swift -o "$out/bench"
  (cd "$lib"; shasum -a 256 libPoly{Core,Evaluation,Storage,Geometry,Metal}.a) > "$out/libraries.sha256"
}
build "$1" before
build "$2" after
xcrun swiftc --version > "$output/toolchain.txt"
shasum -a 256 Examples/KineticOrreryTrackedCameraStudio.macpoly/manifest.json > "$output/fixture.sha256"
for mode in playback edit; do
  frames="${PLAYBACK_FRAMES:-480}"
  if [[ "$mode" == edit ]]; then frames="${EDIT_FRAMES:-240}"; fi
  for side in before after; do
    echo "$side $mode, $frames frames at 1920x1080"
    "$output/$side/bench" "$mode" "$frames" "$output/$side/$mode.json"
  done
done
python3 - "$output" <<'PY'
import json, math, os, pathlib, sys

output = pathlib.Path(sys.argv[1])
limits = dict(MAX_P95_RATIO=1.30, MAX_PEAK_INCREASE_MIB=64, MAX_GROWTH_MIB=128, MAX_PEAK_MIB=4096)
for key, default in limits.items():
    value = float(os.environ.get(key, default))
    if not math.isfinite(value) or value < 0:
        sys.exit(f"Invalid {key}")
    limits[key] = value

def percentile(samples, field, p):
    ordered = sorted(s[field] for s in samples)
    return ordered[math.ceil(len(ordered) * p / 100) - 1]

def summary(run):
    samples = run["samples"]
    trace = [s["memory"] for s in samples]
    mib = 1024 ** 2
    return {
        "frames": len(samples),
        "medianMS": percentile(samples, "totalMS", 50),
        "p95MS": percentile(samples, "totalMS", 95),
        "p99MS": percentile(samples, "totalMS", 99),
        "evaluationP95MS": percentile(samples, "evaluationMS", 95),
        "peakMiB": max(t["peakFootprint"] for t in trace) / mib,
        "growthMiB": (trace[-1]["footprint"] - run["initial"]["footprint"]) / mib,
        "maxSampledMetalMiB": max(t["metalAllocated"] for t in trace) / mib,
    }

failures = []
report = {"limits": limits, "failures": failures}
for mode in ("playback", "edit"):
    pair = {}
    signatures = []
    for side in ("before", "after"):
        run = json.loads((output / side / (mode + ".json")).read_text())
        signatures.append([(s["frame"], s.get("pixelsSHA256")) for s in run["samples"]])
        pair[side] = metrics = summary(run)
        print(f"{mode} {side} median {metrics['medianMS']:.2f} ms, p95 {metrics['p95MS']:.2f} ms, "
              f"peak {metrics['peakMiB']:.1f} MiB, growth {metrics['growthMiB']:.1f} MiB")
    old, new = pair["before"], pair["after"]
    pair["p95Ratio"] = new["p95MS"] / old["p95MS"]
    pair["peakIncreaseMiB"] = new["peakMiB"] - old["peakMiB"]
    pair["pixelsMatch"] = signatures[0] == signatures[1]
    if not pair["pixelsMatch"]:
        failures.append(f"{mode} frame sequence or pixel mismatch")
    for observed, key in [(pair["p95Ratio"], "MAX_P95_RATIO"),
                          (pair["peakIncreaseMiB"], "MAX_PEAK_INCREASE_MIB"),
                          (new["growthMiB"], "MAX_GROWTH_MIB"),
                          (new["peakMiB"], "MAX_PEAK_MIB")]:
        if observed > limits[key]:
            failures.append(f"{mode} {observed:.4f} exceeds {key}={limits[key]}")
    report[mode] = pair

(output / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
if failures:
    sys.exit("\n".join(failures))
print("Sampled pixels matched. All headless regression checks passed.")
PY
