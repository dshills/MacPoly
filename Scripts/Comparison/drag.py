"""Compare one continuous vertex drag in Release MacPoly and headless Blender."""
import argparse
import collections
import itertools
import json
import math
import os
from pathlib import Path
import platform
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BUILD = ROOT / ".build/drag"
PRODUCTS = BUILD / "Products/Release"
BLENDER = os.environ.get("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender")
EPS = 1e-5
NORMAL_EPS = 1e-4
SKIP = 3  # one cold step, then two settling steps


def revision():
    return subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()


def build():
    BUILD.mkdir(parents=True, exist_ok=True)
    log = BUILD / "build.log"
    print("Building Release CPU libraries, log", log, flush=True)
    with log.open("w") as stream:
        subprocess.run(["xcodebuild", "-project", "MacPoly.xcodeproj", "-target", "PolyEvaluation",
                        "-configuration", "Release", "-jobs", "4", f"SYMROOT={BUILD}/Products",
                        f"OBJROOT={BUILD}/Intermediates", f"SHARED_PRECOMPS_DIR={BUILD}/Precompiled",
                        f"MODULE_CACHE_DIR={BUILD}/Modules", "CODE_SIGNING_ALLOWED=NO", "build"],
                       stdout=stream, stderr=subprocess.STDOUT, check=True)
    subprocess.run(["swiftc", "-O", "-swift-version", "6", "-parse-as-library", "-target", "arm64-apple-macosx15.0",
                    "-module-cache-path", BUILD / "SwiftModules", "-I", PRODUCTS, "-I", "Sources/PolyGeometry/include",
                    "-L", PRODUCTS, "-lPolyEvaluation", "-lPolyCore", "-lPolyGeometry", "-lc++",
                    HERE / "drag.swift", "-o", BUILD / "drag"], check=True)
    info = dict(head=revision(), swift=subprocess.check_output(["swiftc", "--version"], text=True,
                                                               stderr=subprocess.STDOUT).strip(),
                configuration="Release", driver_optimization="-O")
    (BUILD / "binary.json").write_text(json.dumps(info, indent=2))


def compare(a, b):
    """Match unique positions, then polygons by correspondence, independent of enumeration."""
    def cell(p):
        return tuple(math.floor(v / EPS) for v in p)

    pa, pb = a["positions"], b["positions"]
    grid = collections.defaultdict(list)
    for j, p in enumerate(pb):
        grid[cell(p)].append(j)
    mapping = {}
    distances = []
    used = set()
    for i, p in enumerate(pa):
        neighbors = itertools.product(*(range(k - 1, k + 2) for k in cell(p)))
        hits = [j for key in neighbors for j in grid.get(key, ()) if math.dist(p, pb[j]) <= EPS]
        if not hits:
            continue
        if len(hits) != 1 or hits[0] in used:
            raise ValueError("Ambiguous vertex correspondence")
        j = hits[0]
        mapping[i] = j
        used.add(j)
        distances.append(math.dist(p, pb[j]))

    def key(face):
        return tuple(sorted(face["v"]))

    faces = {key(f): f for f in b["faces"]}
    if len(faces) != len(b["faces"]):
        raise ValueError("Duplicate faces")
    matched = corners = winding = uv_bad = normal_bad = tilted = 0
    max_uv = max_normal = 0.0
    for f in a["faces"]:
        loop = [mapping.get(i, -1) for i in f["v"]]
        g = faces.pop(tuple(sorted(loop)), None)
        if g is None:
            continue
        matched += 1
        tilted += math.dist(g["normal"], (0, 1, 0)) > NORMAL_EPS
        j = g["v"].index(loop[0])
        if loop != g["v"][j:] + g["v"][:j]:
            winding += 1
        for i, vertex in enumerate(loop):
            corners += 1
            error = math.dist(f["uv"][i], g["uv"][g["v"].index(vertex)])
            max_uv = max(max_uv, error)
            uv_bad += error > EPS
        error = math.dist(f["normal"], g["normal"])
        max_normal = max(max_normal, error)
        normal_bad += error > NORMAL_EPS
    missing_a, missing_b = len(pa) - len(mapping), len(pb) - len(mapping)
    extra_faces = len(a["faces"]) - matched
    return dict(equal=not any((missing_a, missing_b, extra_faces, faces, winding, uv_bad, normal_bad)),
                unmatched_vertices=[missing_a, missing_b], unmatched_faces=[extra_faces, len(faces)],
                matched_vertices=len(mapping), matched_faces=matched, matched_corners=corners,
                matched_tilted_faces=tilted,
                max_matched_position_error=max(distances, default=None), winding_errors=winding,
                uv_errors=uv_bad, max_uv_error=max_uv if matched else None,
                normal_errors=normal_bad, max_normal_error=max_normal if matched else None)


def summarize(path, run, gesture):
    samples = run["samples"]
    if len(samples) != len(gesture["offsets"]):
        raise ValueError("Missing steps")
    previous = 0
    for s, delta in zip(samples, gesture["offsets"]):
        if not previous < s["probe"] <= delta + EPS or not 0 <= s["edit_ms"] <= s["ms"]:
            raise ValueError(f"{path} stalled or invalid step: {s}")
        previous = s["probe"]
        if path == "blender" or gesture["axis"] == 0:
            n = gesture["n"]
            if (s["vertices"], s["faces"]) != (4 * (2*n+1)**2, 16*n*n) or abs(s["probe"] - 9*delta/16) > EPS:
                raise ValueError(f"Expected regular level-one Catmull-Clark result: {s}")
    if path == "scene" and not run["repeat_hits"]:
        raise ValueError("Unchanged scene did not reuse the mesh cache")
    warm = samples[SKIP:]

    def percentile(field, q):
        return sorted(s[field] for s in warm)[math.ceil(q * len(warm)) - 1]

    data = dict(cold_ms=samples[0]["ms"], p50_ms=percentile("ms", .5), p95_ms=percentile("ms", .95),
                edit_p50_ms=percentile("edit_ms", .5), warm_count=len(warm),
                setup_mib=run["setup_peak_bytes"] / 2**20, cold_mib=samples[0]["peak_bytes"] / 2**20,
                peak_mib=samples[-1]["peak_bytes"] / 2**20,
                final_probe=samples[-1]["probe"], cage_faces=samples[-1]["cage_faces"],
                vertices=samples[-1]["vertices"], faces=samples[-1]["faces"])
    if path == "scene":
        data.update(repeat_hits=run["repeat_hits"], cache_mib=samples[-1]["cache_bytes"] / 2**20,
                    **{k: sum(s[k] for s in samples) for k in ("mesh_hits", "prefix_stages", "display_hits")})
    print(f"  {path:7} cold {data['cold_ms']:7.3f}  p50 {data['p50_ms']:7.3f}  p95 {data['p95_ms']:7.3f} ms"
          f"  peak {data['peak_mib']:6.1f} MiB", flush=True)
    return data


def measure(folder, gesture):
    folder.mkdir()
    source = folder / "gesture.json"
    source.write_text(json.dumps(gesture))
    summary, surfaces = {}, {}
    for path in ("stack", "scene", "blender"):
        output = folder / f"{path}.json"
        cmd = [BUILD / "drag", source, path, output]
        if path == "blender":
            cmd = [BLENDER, "-b", "--factory-startup", "--python-exit-code", "1",
                   "--python", HERE / "drag_blender.py", "--", source, output]
        with (folder / f"{path}.log").open("w") as log:
            subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT, check=True)
        run = json.loads(output.read_text())
        surfaces[path] = run.pop("surface")
        summary[path] = summarize(path, run, gesture)
        if path == "blender":
            summary["version"] = f"{run['version']} {run['build']}"
    summary["internal"] = compare(surfaces["stack"], surfaces["scene"])
    summary["cross"] = compare(surfaces["scene"], surfaces["blender"])
    print("  scene vs Blender", summary["cross"], flush=True)
    return summary


def known_lift_gap(case, n):
    # Allow only the observed split-quad discrepancy. A full match is always welcome.
    cross = case["cross"]
    return (case["scene"]["cage_faces"] == n*n + 4
            and cross["unmatched_vertices"] == [132, 100]
            and cross["unmatched_faces"] == [176, 144]
            and not any(cross[k] for k in ("winding_errors", "uv_errors", "normal_errors")))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--grids", type=int, nargs="+", default=[8, 32])
    parser.add_argument("--samples", type=int, default=21, help="warm steps per gesture")
    parser.add_argument("--reuse", action="store_true", help="skip compilation, use existing private binary")
    parser.add_argument("--strict", action="store_true", help="fail even on known lift differences")
    args = parser.parse_args()
    if not 1 <= args.samples <= 100 or len(set(args.grids)) != len(args.grids) or any(
            n < 4 or n > 64 or n % 2 for n in args.grids):
        parser.error("Use distinct even grids 4–64 and 1–100 warm samples")
    os.chdir(ROOT)
    if not args.reuse:
        build()
    out = Path(tempfile.mkdtemp(dir=BUILD, prefix="run-"))
    print("Evidence", out, flush=True)
    report = dict(head=revision(), binary=json.loads((BUILD / "binary.json").read_text()),
                  macos=platform.mac_ver()[0], arch=platform.machine(), reused_binary=args.reuse, cases={})
    failed = False
    for n in args.grids:
        steps = args.samples + SKIP
        offsets = [0.5 / n * i / steps for i in range(1, steps + 1)]
        for axis, motion in enumerate(("slide", "lift")):
            name = f"{n}-{motion}"
            print(name, flush=True)
            case = measure(out / name, dict(n=n, axis=axis, offsets=offsets))
            report["cases"][name] = case
            known = axis == 1 and known_lift_gap(case, n)
            if known:
                print("  Known lift mismatch: four split cage quads", flush=True)
            failed |= not case["internal"]["equal"] or not (case["cross"]["equal"] or (known and not args.strict))
            (out / "result.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    if failed:
        raise SystemExit("Geometry check failed. Inspect result.json and the per-case outputs.")


if __name__ == "__main__":
    main()
