"""Run native on-screen W02–04 diagnostics using Release libraries and a real Metal display."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import statistics
import subprocess
import time

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
RELEASE = ROOT / ".build/DerivedData/Build/Products/Release"
LIMITS = {"solid": ("intervalMs", 20), "material": ("intervalMs", 40),
          "pick": ("latencyMs", 50), "edit": ("latencyMs", 75), "stack": ("latencyMs", None)}


def require(value, reason):
    if not value:
        raise ValueError(reason)


def summarize(doc, count, contend):
    require(doc["clock"] == "CAMetalDrawable.presentedTime" and doc["width"] == 1920 and
            doc["height"] == 1080 and doc["seed"] == 421, "unexpected measurement boundary")
    require(("cancelMs" in doc) == contend, "missing or unexpected cancellation")
    samples = doc["samples"]
    timeline = [("open", 0)] + [(name, step) for name in LIMITS for step in range(-3, count)]
    require([(r["workload"], r["step"]) for r in samples] == timeline, "wrong frame order")
    seen = set()
    last = last_frame = 0
    for serial, row in enumerate(samples, 1):
        require(row["packet"] not in seen and row["input"] == serial and row["frame"] > last_frame,
                "duplicate or stale frame")
        require(row["current"] or (row["workload"] in ("solid", "material") and row["step"] < count-1),
                "superseded interaction")
        seen.add(row["packet"])
        t = row["presentedTime"]
        require(last < t and 0 < row["inputTime"] <= row["drawTime"] <= t and math.isfinite(t),
                "invalid timestamps")
        require(abs(row["latencyMs"] - (t-row["inputTime"])*1000) < 1e-5, "incorrect latency")
        if row["workload"] != "open" and row["step"] >= 0:
            require(abs(row["intervalMs"] - (t-last)*1000) < 1e-5, "incorrect distinct frame interval")
        last, last_frame = t, row["frame"]
    results = {}
    for name, (field, limit) in LIMITS.items():
        rows = [r for r in samples if r["workload"] == name and r["step"] >= 0]
        if name in ("solid", "material"):
            require(len({r["camera"] for r in rows}) == count, "orbit did not move")
        if name in ("stack", "edit"):
            require(len({r["revision"] for r in rows}) == count, "missing edit")
        p95 = sorted(r[field] for r in rows)[math.ceil(count*0.95)-1]
        results[name] = dict(p95_ms=p95, boundary=field, budget_ms=limit,
                             mesh_upload_bytes=sum(r["meshUpload"] for r in rows),
                             gpu_blit_bytes=sum(r["meshBlit"] for r in rows))
    return dict(cases=results, open_ms=samples[0]["openToPresentMs"], peak_bytes=doc["peakBytes"],
                retries=doc["retries"], stale=doc["stale"], cancel_ms=doc.get("cancelMs"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--products", type=Path, default=RELEASE, help="Release library directory")
    parser.add_argument("--quick", action="store_true")
    parser.add_argument("--contended", action="store_true")
    args = parser.parse_args()
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    runner = out / "presentation"
    sources = [HERE / "presentation.swift", ROOT / "Sources/MacPolyCLI/BenchmarkFixtures.swift"]
    libraries = ["Jobs", "Metal", "Storage", "Evaluation", "Core", "Geometry"]
    subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-target", "arm64-apple-macos15.0",
                    "-O", "-I", args.products, "-L", args.products, "-I", ROOT / "Sources/PolyGeometry/include",
                    *["-lPoly" + lib for lib in libraries], "-lc++", *sources, "-o", runner], check=True)
    fixture = out / "Storage.macpoly"
    size = int(subprocess.check_output([runner, "--make-fixture", fixture], text=True, timeout=120))
    require(abs(size - (100 << 20)) <= (1 << 20), "wrong fixture size")
    count = 4 if args.quick else 60
    runs = []
    for i in range(1 if args.quick else 5):
        dest = out / f"run-{i}.json"
        start = time.monotonic()
        result = subprocess.run([runner, dest, str(count), fixture,
                                 *(["--contended"] if args.contended else [])], timeout=180)
        result.check_returncode()
        record = summarize(json.loads(dest.read_text()), count, args.contended)
        record["elapsed"] = time.monotonic() - start
        runs.append(record)
    summary = dict(runner_sha256=hashlib.sha256(runner.read_bytes()).hexdigest(), bytes=size, runs=runs,
                   open_median_ms=statistics.median(r["open_ms"] for r in runs),
                   worst_p95_ms={name: max(r["cases"][name]["p95_ms"] for r in runs) for name in LIMITS})
    (out / "summary.json").write_text(json.dumps(summary, indent=2, allow_nan=False) + "\n")
    print("Worst p95", summary["worst_p95_ms"], "Open median", summary["open_median_ms"])


if __name__ == "__main__":
    main()
