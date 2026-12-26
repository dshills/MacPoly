"""Supplement W01 with full result reads and explicit cache states.

This diagnostic pairs SceneEvaluator (including its display packet) with Blender's
dependency graph and loop triangulation. The read cost includes every xyz and UV,
converted to doubles for sums and squared norms. These are consumption checks.
Run geometry.py and subdivision.py for the separate topology/attribute oracles.
"""
import argparse
from collections import defaultdict
import csv
from datetime import datetime, timezone
import json
import math
import os
from pathlib import Path
from statistics import median
import subprocess
import tempfile

from verify import PRODUCTS, SEED, TRIALS, decision, file_hash, orders, require, stats

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
RELEASE = ROOT / ".build/DerivedData/Build/Products/Release"
OPERATIONS = ("MIRROR", "ARRAY", "SUBSURF", "STACK")
PROFILES = ("pose",) if os.getenv("W01_POSE") == "1" else ("disabled", "dirty", "resident")
COLUMNS = ("size operation profile trial evaluation_ns read_ns vertices faces corners triangles "
           "sum_x sum_y sum_z sum_xyz2 sum_u sum_v sum_uv2 mesh_hits display_hits mesh_solves triangulations").split()


def write(path, value):
    path.write_text(json.dumps(value, indent=2, allow_nan=False) + "\n")


def samples(path, product, sizes):
    result = {}
    with path.open(newline="") as stream:
        for row in csv.reader(stream):
            require(len(row) == len(COLUMNS), f"{path}: incomplete record")
            n, op, profile, trial = int(row[0]), row[1], row[2], int(row[3])
            key = (n, op, profile, trial)
            require(key not in result, f"{path}: duplicate {key}")
            evaluation, read = map(int, row[4:6])
            vertices, faces, corners, triangles = map(int, row[6:10])
            moments = tuple(map(float, row[10:17]))
            cache = tuple(map(int, row[17:]))
            copies = {"MIRROR": 2, "ARRAY": 4, "SUBSURF": 1, "STACK": 2}[op]
            side = 2*n if op in ("SUBSURF", "STACK") else n
            require(evaluation > 0 and read > 0 and all(map(math.isfinite, moments)),
                    f"{path}: invalid time or read {key}")
            require(vertices == copies*(side+1)**2 and faces == copies*side**2 and
                    corners == 4*faces and triangles == 2*faces, f"{path}: incomplete mesh {key}")
            hit = int(profile == "resident" and trial != -2)
            expected = (hit, hit, 1-hit, 1-hit) if product == "macpoly" else (-1,)*4
            require(cache == expected, f"{path}: cache state {cache}, expected {expected} for {key}")
            # Detect a stale dirty operand even if both products made the same mistake.
            if profile == "dirty":
                if op == "STACK":
                    actual, target = moments[0]/vertices, 3.5 + (trial + 3)/128
                else:
                    actual = moments[1]
                    target = (trial + 3)/2048 * (2 if op == "MIRROR" else 4)
                require(abs(actual-target) < 1e-5, f"{path}: stale edit {key}: {actual} vs {target}")
            if profile == "pose":
                # Center control has unit total influence per copy before subdivision,
                # and four after a single Catmull-Clark refinement on the interior.
                influence = {"MIRROR": 2, "ARRAY": 4, "SUBSURF": 4, "STACK": 8}[op]
                if op == "STACK" and os.getenv("W01_FOLD") == "1":
                    influence *= 8
                previous = result.get((n, op, profile, trial - 1))
                if previous:
                    require(abs(moments[1] - previous[1][1] - influence / 1024) < 1e-5,
                            f"{path}: stale pose {key}")
            result[key] = ((evaluation, read, evaluation + read), moments)
    expected = {(n, op, p, t) for n in sizes for op in OPERATIONS for p in PROFILES for t in range(-2, TRIALS)}
    require(set(result) == expected, f"{path}: incorrect trial set")
    return result


def check_pair(rows, durations):
    measured = defaultdict(list)
    for key, (native, moments) in rows["macpoly"].items():
        reference, expected = rows["blender"][key]
        for name, a, b in zip(COLUMNS[10:17], moments, expected):
            require(math.isclose(a, b, rel_tol=2e-6, abs_tol=1e-4),
                    f"{key}: {name} mismatch {a} vs {b}")
        if key[-1] >= 0:
            name = "-".join(map(str, key[:-1]))
            for metric, left, right in zip(("evaluation_ns", "read_ns", "total_ns"), native, reference):
                measured[name, metric].append((left, right))
    for key, trials in measured.items():
        durations[key].append(tuple(map(median, zip(*trials))))


def summarize(durations):
    results = defaultdict(dict)
    for (case, metric), values in durations.items():
        sides = dict(zip(PRODUCTS, map(stats, zip(*values))))
        interval = decision([a/b for a, b in values])
        results[case][metric] = {**sides, "ratios": [a/b for a, b in values],
                                 **{k: interval[k] for k in ("ratio", "lower", "upper")}}
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--blocks", type=int, default=20)
    parser.add_argument("--sizes", nargs="+", type=int, choices=(32, 128), default=[32, 128])
    parser.add_argument("--release", type=Path, default=RELEASE)
    parser.add_argument("--blender", type=Path, default=os.getenv("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    sequence = orders(args.blocks)
    require(len(args.sizes) == len(set(args.sizes)), "duplicate sizes")
    sizes = list(map(str, args.sizes))
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    binary = out / "w01-runner"
    release = args.release.resolve()
    blender = args.blender.resolve()
    build = ["swiftc", "-swift-version", "6", "-target", "arm64-apple-macos15.0", "-O",
             "-module-cache-path", ROOT / ".build/parity/swift-cache", "-I", release, "-L", release,
             "-I", ROOT / "Sources/PolyGeometry/include", "-lPolyEvaluation", "-lPolyCore", "-lPolyGeometry",
             "-lc++", "-lz", HERE / "w01.swift", "-o", binary]
    subprocess.run(build, check=True)
    inputs = [binary, blender, Path(__file__), HERE/"w01.swift", HERE/"w01_blender.py", HERE/"verify.py"]
    inputs += [release/f"libPoly{library}.a" for library in ("Core", "Evaluation", "Geometry")]
    hashes = {p.name: file_hash(p) for p in inputs}
    write(out/"plan.json", dict(started=datetime.now(timezone.utc).isoformat(), columns=COLUMNS, seed=SEED,
          orders=sequence, sha256=hashes, sizes=args.sizes, operations=OPERATIONS, profiles=PROFILES,
          warmups=2, measured=TRIALS, primary="total_ns", build=list(map(str, build)),
          blender="5.3.0 02f0899d78e3", cache_counters_unavailable=-1,
          disabled="MacPoly reference mode and fresh mesh. Blender fresh mesh, stack and object linked at start.",
          dirty="Center vertex Y on planar cages or first Array X interval of the curved UV-split stack.",
          pose="W01_POSE=1 animates a center shape key before the live modifiers.",
          strong_stack_lift=os.getenv("W01_FOLD") == "1",
          resident="No edits after first warmup. Both products still read every position and corner UV.",
          instrumentation="MacPoly display packet, Blender loop triangulation, then full coordinate and UV moments.",
          status="Diagnostic only. No cross-machine or editability qualification."))
    durations = defaultdict(list)
    raw = {}
    for i, order in enumerate(sequence):
        rows = {}
        for product in order:
            path = out / f"{i:03d}-{product}.csv"
            if product == "macpoly":
                with path.open("w") as stream:
                    subprocess.run([binary, *sizes], stdout=stream, check=True)
            else:
                with tempfile.TemporaryDirectory() as temp, path.with_suffix(".log").open("w") as log:
                    env = {k: v for k, v in os.environ.items() if not k.startswith(("BLENDER_", "PYTHON")) and k != "OCIO"}
                    env.update(HOME=temp, TMPDIR=temp, BLENDER_USER_RESOURCES=temp)
                    subprocess.run([blender, "--background", "--factory-startup", "--disable-autoexec",
                                    "--python-exit-code", "1", "--python", HERE/"w01_blender.py", "--", path, *sizes],
                                   env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
            rows[product] = samples(path, product, args.sizes)
            raw[path.name] = file_hash(path)
        check_pair(rows, durations)
        print(f"Checked pair {i+1}/{len(sequence)}", flush=True)
    require(hashes == {p.name: file_hash(p) for p in inputs}, "candidate changed during run")
    write(out/"summary.json", dict(blocks=args.blocks, raw_sha256=raw, cases=summarize(durations),
                                   status="diagnostic", finished=datetime.now(timezone.utc).isoformat()))


if __name__ == "__main__":
    main()
