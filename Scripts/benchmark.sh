#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DERIVED_DATA="${MACPOLY_DERIVED_DATA:-$ROOT_DIR/.build/DerivedData}"
REPORTS_DIR="${MACPOLY_REPORTS_DIR:-$ROOT_DIR/.build/reports}"
BENCH_DIR="${MACPOLY_BENCH_DIR:-$ROOT_DIR/.build/benchmarks}"
OUT_JSON="$REPORTS_DIR/benchmark.json"
SKIP_BUILD=0
QUICK=0
SEED=421

usage() {
    cat <<'EOF'
Usage: Scripts/benchmark.sh [options]

Builds Release (arm64) MacPolyCLI & MacPoly and runs deterministic seed-421
benchmark workloads (ACCEPTANCE.md §3, SPEC.md PERF-01), emitting JSON samples
to .build/reports/benchmark.json.

Options:
  --output <path>   Output JSON path (default: .build/reports/benchmark.json)
  --quick           Reduced sample count for smoke runs (default: spec counts)
  --skip-build      Reuse existing Release build in MACPOLY_DERIVED_DATA
  -h, --help        Show this help message

Environment variables:
  MACPOLY_DERIVED_DATA   Derived data path (default: .build/DerivedData)
  MACPOLY_REPORTS_DIR    Reports directory (default: .build/reports)
  MACPOLY_BENCH_DIR      Benchmark scratch & fixtures dir (default: .build/benchmarks)
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --output)
            if [ $# -lt 2 ]; then echo "ERROR: --output requires a path" >&2; exit 2; fi
            OUT_JSON="$2"
            shift 2
            ;;
        --quick)
            QUICK=1
            shift
            ;;
        --skip-build)
            SKIP_BUILD=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "ERROR: Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

mkdir -p "$DERIVED_DATA" "$REPORTS_DIR" "$BENCH_DIR/fixtures" "$BENCH_DIR/runs" "$(dirname "$OUT_JSON")"

if [ ! -d "$ROOT_DIR/MacPoly.xcodeproj" ]; then
    "$ROOT_DIR/Scripts/bootstrap.sh"
fi

if [ "$SKIP_BUILD" -eq 0 ]; then
    echo "=== Building Release (arm64) MacPoly & MacPolyCLI ==="
    xcodebuild build \
        -project "$ROOT_DIR/MacPoly.xcodeproj" \
        -scheme MacPoly \
        -configuration Release \
        -derivedDataPath "$DERIVED_DATA" \
        ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
        >"$BENCH_DIR/release-build.log" 2>&1 || {
            echo "ERROR: Release build failed (see $BENCH_DIR/release-build.log)" >&2
            tail -n 40 "$BENCH_DIR/release-build.log" >&2 || true
            exit 1
        }
fi

CLI_BIN="$DERIVED_DATA/Build/Products/Release/macpoly"
APP_BIN="$DERIVED_DATA/Build/Products/Release/MacPoly.app/Contents/MacOS/MacPoly"

if [ ! -x "$CLI_BIN" ]; then
    echo "ERROR: Built Release CLI not found at $CLI_BIN" >&2
    exit 1
fi

echo "=== Running MacPoly Release Benchmarks (seed=$SEED, quick=$QUICK) ==="

python3 - "$ROOT_DIR" "$CLI_BIN" "$APP_BIN" "$BENCH_DIR" "$OUT_JSON" "$SEED" "$QUICK" <<'PY'
import datetime
import hashlib
import json
import math
import os
import platform
import random
import re
import shutil
import signal
import statistics
import struct
import subprocess
import sys
import time
import zlib
from pathlib import Path

from Scripts.build_identity import product_identity

root = Path(sys.argv[1])
cli_bin = Path(sys.argv[2])
app_bin = Path(sys.argv[3])
bench_dir = Path(sys.argv[4])
out_json = Path(sys.argv[5])
seed = int(sys.argv[6])
quick = bool(int(sys.argv[7]))
identity = product_identity(cli_bin.parent)

fixtures_dir = bench_dir / "fixtures"
runs_dir = bench_dir / "runs"
fixtures_dir.mkdir(parents=True, exist_ok=True)
runs_dir.mkdir(parents=True, exist_ok=True)


def run_out(cmd):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, check=False)
        return p.stdout.strip()
    except OSError:
        return ""


def nearest_rank_percentile(samples, pct):
    if not samples:
        return None
    s = sorted(samples)
    idx = max(0, min(len(s) - 1, math.ceil((pct / 100.0) * len(s)) - 1))
    return round(s[idx], 4)


def summarize_samples(samples, unit="ms"):
    if not samples:
        return {"count": 0, "unit": unit, "samples": [], "median": None, "p95": None, "min": None, "max": None}
    return {
        "count": len(samples),
        "unit": unit,
        "samples": [round(x, 4) for x in samples],
        "median": round(statistics.median(samples), 4),
        "p95": nearest_rank_percentile(samples, 95.0),
        "min": round(min(samples), 4),
        "max": round(max(samples), 4),
    }


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            chunk = f.read(65536)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def collect_machine_metadata():
    os_name = run_out(["sw_vers", "-productName"])
    os_ver = run_out(["sw_vers", "-productVersion"])
    os_build = run_out(["sw_vers", "-buildVersion"])
    chip = run_out(["sysctl", "-n", "machdep.cpu.brand_string"]) or platform.processor()
    cpu_cores = run_out(["sysctl", "-n", "hw.ncpu"])
    mem_bytes_s = run_out(["sysctl", "-n", "hw.memsize"])
    mem_bytes = int(mem_bytes_s) if mem_bytes_s.isdigit() else 0
    xcode_ver = " ".join(run_out(["xcodebuild", "-version"]).splitlines())
    sdk_ver = run_out(["xcrun", "--sdk", "macosx", "--show-sdk-version"])
    swift_ver = run_out(["swift", "--version"]).splitlines()[0] if run_out(["swift", "--version"]) else "unknown"
    commit = run_out(["git", "-C", str(root), "rev-parse", "HEAD"])
    dirty = bool(run_out(["git", "-C", str(root), "status", "--porcelain"]))
    batt = run_out(["pmset", "-g", "batt"])
    low_power = run_out(["pmset", "-g"])
    low_power_match = re.search(r"lowpowermode\s+(\d+)", low_power, re.IGNORECASE)
    gpu_info = run_out(["system_profiler", "SPDisplaysDataType"])
    gpu_cores_match = re.search(r"Total Number of Cores:\s*(\d+)", gpu_info)

    return {
        "osName": os_name,
        "osVersion": os_ver,
        "osBuild": os_build,
        "architecture": platform.machine(),
        "chip": chip,
        "cpuCores": int(cpu_cores) if cpu_cores.isdigit() else None,
        "gpuCores": int(gpu_cores_match.group(1)) if gpu_cores_match else None,
        "memoryBytes": mem_bytes,
        "memoryGiB": round(mem_bytes / (1024 ** 3), 2) if mem_bytes else None,
        "powerSource": "AC Power" if "AC Power" in batt else ("Battery" if "Battery" in batt else "unknown"),
        "lowPowerMode": bool(int(low_power_match.group(1))) if low_power_match else None,
        "configuration": "Release",
        "xcode": xcode_ver,
        "sdk": sdk_ver,
        "swift": swift_ver,
        "gitCommit": commit,
        "gitDirty": dirty,
    }


def timed_exec(cmd, cwd=None):
    """Run command via /usr/bin/time -l to capture wall ms and peak physical footprint bytes."""
    t0 = time.perf_counter()
    p = subprocess.run(
        ["/usr/bin/time", "-l", *cmd],
        cwd=cwd,
        capture_output=True,
        text=True,
        check=False,
    )
    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    stderr = p.stderr or ""
    peak_fp = None
    max_rss = None
    m_fp = re.search(r"(\d+)\s+peak memory footprint", stderr)
    if m_fp:
        peak_fp = int(m_fp.group(1))
    m_rss = re.search(r"(\d+)\s+maximum resident set size", stderr)
    if m_rss:
        max_rss = int(m_rss.group(1))
    return {
        "returncode": p.returncode,
        "elapsedMs": elapsed_ms,
        "peakFootprintBytes": peak_fp,
        "maxRSSBytes": max_rss,
        "stdout": p.stdout,
        "stderr": stderr,
    }


def generate_seed421_grid_obj(path: Path, cols: int, rows: int, rng_seed: int, offset_x: float = 0.0, offset_z: float = 0.0):
    """Deterministic sinusoidal height-field grid split into 2*cols*rows triangles (ACCEPTANCE.md §3)."""
    if path.is_file():
        return
    rng = random.Random(rng_seed)
    phase_x = rng.uniform(0.0, math.tau)
    phase_z = rng.uniform(0.0, math.tau)
    amp = 0.15
    lines = [f"# MacPoly deterministic benchmark grid {cols}x{rows} seed={rng_seed}\n"]
    # Vertices
    for r in range(rows + 1):
        fz = (r / rows) * 10.0 - 5.0 + offset_z
        for c in range(cols + 1):
            fx = (c / cols) * 20.0 - 10.0 + offset_x
            fy = amp * math.sin(fx * 0.8 + phase_x) * math.cos(fz * 0.8 + phase_z)
            lines.append(f"v {fx:.5f} {fy:.5f} {fz:.5f}\n")
    # Faces (two CCW triangles per quad)
    stride = cols + 1
    for r in range(rows):
        row0 = r * stride + 1
        row1 = (r + 1) * stride + 1
        for c in range(cols):
            i00 = row0 + c
            i10 = row0 + c + 1
            i11 = row1 + c + 1
            i01 = row1 + c
            lines.append(f"f {i00} {i01} {i11}\n")
            lines.append(f"f {i00} {i11} {i10}\n")
    path.write_text("".join(lines), encoding="utf-8")


def generate_deterministic_png(path: Path, width: int, height: int, rng_seed: int):
    """Generate a valid deterministic RGBA8 PNG without external dependencies."""
    if path.is_file():
        return
    rng = random.Random(rng_seed)
    # Build deterministic row pattern and compress with zlib
    row_base = bytes(rng.getrandbits(8) for _ in range(width * 4))
    raw = bytearray()
    for y in range(height):
        shift = (y * 13) % len(row_base)
        raw.append(0)  # filter type 0
        raw.extend(row_base[shift:])
        raw.extend(row_base[:shift])
    compressed = zlib.compress(bytes(raw), level=1)

    def png_chunk(ctype: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(ctype + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png_bytes = (
        b"\x89PNG\r\n\x1a\n"
        + png_chunk(b"IHDR", ihdr)
        + png_chunk(b"IDAT", compressed)
        + png_chunk(b"IEND", b"")
    )
    path.write_bytes(png_bytes)


def ensure_100mib_fixture(pkg_dir: Path, rng_seed: int):
    """Create a deterministic ~100 MiB payload package directory for I/O benchmarking."""
    marker = pkg_dir / ".ready"
    if marker.is_file():
        return
    pkg_dir.mkdir(parents=True, exist_ok=True)
    # Use deterministic 2048x2048 RGBA8 textures (~12-16 MiB raw each) + payload blob to hit 100 +/- 1 MiB
    images_dir = pkg_dir / "images"
    images_dir.mkdir(exist_ok=True)
    rng = random.Random(rng_seed)
    total = 0
    target_bytes = 100 * 1024 * 1024
    # Write 8 unique 2048x2048 deterministic PNGs
    for idx in range(8):
        p = images_dir / f"tex_{idx:02d}.png"
        generate_deterministic_png(p, 2048, 2048, rng_seed + idx * 17)
        total += p.stat().st_size
    # Top up with deterministic binary mesh payload if PNG compression shrunk below 99 MiB
    if total < target_bytes - (1024 * 1024):
        need = target_bytes - total
        blob = pkg_dir / "payload.bin"
        chunk = bytes(rng.getrandbits(8) for _ in range(1024 * 1024))
        with blob.open("wb") as f:
            rem = need
            while rem > 0:
                n = min(rem, len(chunk))
                f.write(chunk[:n])
                rem -= n
    marker.write_text("ok\n", encoding="utf-8")


# 1. Check if CLI provides a native `benchmark` subcommand
cli_bench_result = None
p_help = subprocess.run([str(cli_bin), "benchmark", "--help"], capture_output=True, text=True, check=False)
if p_help.returncode == 0:
    print("  -> Running native `macpoly benchmark` driver...")
    args = [str(cli_bin), "benchmark", "--seed", str(seed), "--json"]
    if quick:
        args.append("--quick")
    t_res = timed_exec(args)
    if t_res["returncode"] == 0:
        try:
            cli_bench_result = json.loads(t_res["stdout"])
        except json.JSONDecodeError:
            cli_bench_result = {"status": "error", "rawStdout": t_res["stdout"][:2000]}
    else:
        cli_bench_result = {"status": "fail", "exitCode": t_res["returncode"], "stderr": t_res["stderr"][:2000]}

# 2. Generate deterministic seed-421 geometry fixtures (ACCEPTANCE.md §3)
print("  -> Preparing deterministic seed-421 benchmark fixtures...")
fixture_hashes = {}

grid_50k = fixtures_dir / "grid_50k_seed421.obj"
generate_seed421_grid_obj(grid_50k, 250, 100, seed)
fixture_hashes["grid_50k_seed421.obj"] = sha256_file(grid_50k)

grid_250k = fixtures_dir / "grid_250k_seed421.obj"
generate_seed421_grid_obj(grid_250k, 500, 250, seed)
fixture_hashes["grid_250k_seed421.obj"] = sha256_file(grid_250k)

pkg_100m = fixtures_dir / "package_100mib_seed421"
ensure_100mib_fixture(pkg_100m, seed)
pkg_100m_bytes = sum(p.stat().st_size for p in pkg_100m.rglob("*") if p.is_file() and p.name != ".ready")

workloads = {}

# 3. 100 MiB local SSD open/save benchmark (5 distinct local copies)
print("  -> Measuring synthetic file copy and hash latency (5 distinct local copies)...")
copy_trials = 3 if quick else 5
save_ms = []
open_ms = []
for i in range(copy_trials):
    dst = runs_dir / f"copy_100mib_{i}"
    if dst.exists():
        shutil.rmtree(dst)
    t0 = time.perf_counter()
    shutil.copytree(pkg_100m, dst)
    # Flush directory/files to disk to approximate durable save
    for fp in dst.rglob("*"):
        if fp.is_file():
            with fp.open("rb") as f:
                os.fsync(f.fileno())
    save_ms.append((time.perf_counter() - t0) * 1000.0)

    # Read & SHA-256 verify all members (approximating DOC-01 verified package open)
    t1 = time.perf_counter()
    for fp in sorted(dst.rglob("*")):
        if fp.is_file() and fp.name != ".ready":
            _ = sha256_file(fp)
    open_ms.append((time.perf_counter() - t1) * 1000.0)
    shutil.rmtree(dst)

workloads["syntheticFileIO"] = {
    "measurementKind": "synthetic_file_copy_and_hash",
    "payloadBytes": pkg_100m_bytes,
    "payloadMiB": round(pkg_100m_bytes / (1024 * 1024), 2),
    "openReadVerifyMs": summarize_samples(open_ms, "ms"),
    "saveCopyFsyncMs": summarize_samples(save_ms, "ms"),
    "status": "unverified",
    "notes": "Diagnostic only. Synthetic PNG and filler bytes exercise filesystem copying and hashing.",
}

# Only the native reader and writer exercise real editable document packages.
# A successful kernel sample does not establish when an interactive view appeared.
native_storage = (cli_bench_result or {}).get("package100MiBStorage", {})
storage = {**native_storage, "storageKernelStatus": native_storage.get("status", "unverified")}
if storage["storageKernelStatus"] == "fail":
    storage.update(status="fail", reason="Native package verification or timing failed.")
elif quick:
    storage.update(status="unverified", reason="Quick run uses a smaller native package and two samples.")
elif not native_storage or "encodedPackageBytes" not in storage:
    storage.update(status="unverified", reason="No native result with measured encoded package size.")
elif abs(storage["encodedPackageBytes"] - 100 * 1024 * 1024) > 1024 * 1024:
    storage.update(status="fail", reason="Encoded package outside the 100 ± 1 MiB range.")
elif any(storage.get(key, {}).get("count") != 5 for key in ("latencyMs", "secondaryLatencyMs")):
    storage.update(status="unverified", reason="Missing five open and replacement samples.")
else:
    storage.update(status="unverified", reason="Native decode and save measured. Open to an editable view still needs presentation evidence.")
workloads["package100MiBStorage"] = storage

# 4. Windmill CLI inspect/validate + render cancellation benchmark (5 trials)
windmill_pkg = root / "Examples" / "Windmill.macpoly"
if windmill_pkg.exists():
    print("  -> Measuring Windmill CLI inspect/validate & render cancellation latency...")
    inspect_ms = []
    peak_fps = []
    for _ in range(3 if quick else 5):
        r = timed_exec([str(cli_bin), "inspect", str(windmill_pkg), "--json"])
        if r["returncode"] == 0:
            inspect_ms.append(r["elapsedMs"])
            if r["peakFootprintBytes"]:
                peak_fps.append(r["peakFootprintBytes"])
    workloads["windmillInspectCLI"] = {
        "latencyMs": summarize_samples(inspect_ms, "ms"),
        "peakFootprintBytes": max(peak_fps) if peak_fps else None,
        "status": "pass" if inspect_ms else "fail",
    }

    cancel_trials = 2 if quick else 5
    cancel_cleanup_ms = []
    cancel_exit_codes = []
    for i in range(cancel_trials):
        cdir = runs_dir / f"cancel_trial_{i}"
        if cdir.exists():
            shutil.rmtree(cdir)
        cdir.mkdir(parents=True)
        proc = subprocess.Popen(
            [str(cli_bin), "render", str(windmill_pkg), "--clip", "Turn", "--range", "0:47", "--output", str(cdir), "--json"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        time.sleep(0.15)
        t_sig = time.perf_counter()
        if proc.poll() is None:
            proc.send_signal(signal.SIGINT)
        try:
            proc.wait(timeout=10.0)
            cleanup_ms = (time.perf_counter() - t_sig) * 1000.0
            cancel_cleanup_ms.append(cleanup_ms)
            cancel_exit_codes.append(proc.returncode)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
            cancel_cleanup_ms.append(10000.0)
            cancel_exit_codes.append(-9)
        shutil.rmtree(cdir, ignore_errors=True)

    worst_cleanup = max(cancel_cleanup_ms) if cancel_cleanup_ms else None
    workloads["renderCancellation"] = {
        "targetAckMs": 250.0,
        "targetCleanupMaxMs": 5000.0,
        "cleanupMs": summarize_samples(cancel_cleanup_ms, "ms"),
        "exitCodes": cancel_exit_codes,
        "status": "pass" if (worst_cleanup is not None and worst_cleanup <= 5000.0) else "fail",
    }
else:
    workloads["renderCancellation"] = {
        "targetAckMs": 250.0,
        "targetCleanupMaxMs": 5000.0,
        "status": "unverified",
        "reason": f"Missing fixture: {windmill_pkg}",
    }

# 5. Retain the historical diagnostics in nativeDriverResult. No offscreen run measures presentation.
for key, desc, target in [
    ("solid250kTriangles1080p", "250,000 tri solid mode @ 1920x1080 (5x30s presentation timestamps)", {"p95Ms": 20.0}),
    ("material1MTriangles1080p", "1,000,000 tri material preview @ 1920x1080 + 8x 2048^2 textures", {"p95Ms": 40.0, "peakFootprintGiB": 4.0}),
    ("pickFeedback250k", "200 scripted picks on 250,000 tri scene (event-to-present)", {"p95Ms": 50.0}),
    ("localEdit50kTriangles", "200 local vertex moves on 50,000 tri grid (2% falloff)", {"p95Ms": 75.0}),
    ("coldLaunchEmptyWindow", "5 first launches after separate restarts", {"medianMs": 3000.0}),
]:
    if isinstance(cli_bench_result, dict) and key in cli_bench_result:
        workloads[key] = {**cli_bench_result[key], "status": "unverified",
                          "reason": "Offscreen or CPU diagnostic only. Display presentation was not captured."}
    else:
        workloads[key] = {
            "description": desc,
            "targets": target,
            "status": "unverified",
            "reason": "Requires live display presentation / interactive Metal viewport harness on physical target Mac tier (ACCEPTANCE.md §3)",
        }

report = {
    **identity,
    "schemaVersion": "1.0",
    "measurementScope": "offscreen and command diagnostics",
    "presentationGate": "unverified",
    "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
    "seed": seed,
    "quickMode": quick,
    "machine": collect_machine_metadata(),
    "fixtureDigestsSHA256": fixture_hashes,
    "nativeDriverResult": cli_bench_result,
    "workloads": workloads,
}

out_json.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
print(f"Benchmark report written to {out_json}")
PY
