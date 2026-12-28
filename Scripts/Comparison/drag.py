"""Compare one continuous vertex drag in Release MacPoly and headless Blender.

--seamed checks slides and lifts with custom corner normals on 8² and 32²
grids. --dense runs the 8² pair before the 128², 80-warm-step slide benchmark.
The default grid mode requires both ordinary slides and lifts to match.
"""
import argparse
import collections
import hashlib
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


def private_paths():
    # Xcode's target-only mode uses the home directory for DerivedData.
    for name in ("tmp", "Cache", "home", "Modules", "SwiftModules"):
        (BUILD / name).mkdir(parents=True, exist_ok=True)
    os.environ.update(HOME=str(BUILD / "home"), CFFIXED_USER_HOME=str(BUILD / "home"),
                      TMPDIR=str(BUILD / "tmp") + "/", XDG_CACHE_HOME=str(BUILD / "Cache"),
                      SWIFT_MODULECACHE_PATH=str(BUILD / "SwiftModules"), CLANG_MODULE_CACHE_PATH=str(BUILD / "Modules"),
                      PYTHONDONTWRITEBYTECODE="1")


def build():
    (BUILD / "Modules/Session.modulevalidation").touch()
    log = BUILD / "build.log"
    print("Building Release CPU libraries, log", log, flush=True)
    with log.open("w") as stream:
        subprocess.run(["xcodebuild", "-project", "MacPoly.xcodeproj", "-target", "PolyEvaluation",
                        "-configuration", "Release", "-jobs", "2", f"SYMROOT={BUILD}/Products",
                        f"OBJROOT={BUILD}/Intermediates", f"SHARED_PRECOMPS_DIR={BUILD}/Precompiled",
                        f"MODULE_CACHE_DIR={BUILD}/Modules", "COMPILER_INDEX_STORE_ENABLE=NO", "CODE_SIGNING_ALLOWED=NO",
                        f"CACHE_ROOT={BUILD}/Cache", f"CCHROOT={BUILD}/Cache", f"SDK_STAT_CACHE_DIR={BUILD}/Cache",
                        f"CLANG_MODULES_BUILD_SESSION_FILE={BUILD}/Modules/Session.modulevalidation",
                        f"COMPILATION_CACHE_CAS_PATH={BUILD}/Cache/CAS", "SWIFT_COMPILATION_MODE=wholemodule",
                        "SWIFT_NUM_THREADS=2", "build"],
                       stdout=stream, stderr=subprocess.STDOUT, check=True)
    compile_driver()


def compile_driver():
    subprocess.run(["swiftc", "-O", "-j", "2", "-swift-version", "6", "-parse-as-library", "-target", "arm64-apple-macosx15.0",
                    "-module-cache-path", BUILD / "SwiftModules", "-I", PRODUCTS, "-I", "Sources/PolyGeometry/include",
                    "-L", PRODUCTS, "-lPolyEvaluation", "-lPolyAutomation", "-lPolyCore", "-lPolyGeometry", "-lc++", "-lz",
                    HERE / "drag.swift", "-o", BUILD / "drag"], check=True)
    info = dict(head=revision(), swift=subprocess.check_output(["swiftc", "--version"], text=True,
                                                               stderr=subprocess.STDOUT).strip(),
                configuration="Release", driver_optimization="-O",
                driver_sha256=hashlib.sha256((HERE / "drag.swift").read_bytes()).hexdigest())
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
    n = gesture["n"]
    previous = 0
    for s, delta in zip(samples, gesture["offsets"]):
        if not previous < s["probe"] <= delta + EPS or not 0 <= s["edit_ms"] <= s["ms"]:
            raise ValueError(f"{path} stalled or invalid step: {s}")
        previous = s["probe"]
        if gesture.get("dense"):
            # Only native lifts split the four incident warped quads.
            splits = 4 if gesture["axis"] == 1 and path != "blender" else 0
            if s["cage_faces"] != n**2 + splits:
                raise ValueError(f"{path} unexpected cage connectivity: {s}")
        # The editable lift may split quads. The evaluated surface must still match.
        if (s["vertices"], s["faces"]) != (4 * (2*n+1)**2, 16*n*n) or abs(s["probe"] - 9*delta/16) > EPS:
            raise ValueError(f"{path} expected regular level-one Catmull-Clark result: {s}")
    if path == "scene":
        if not run["repeat_hits"]:
            raise ValueError("Unchanged scene did not reuse the mesh cache")
        if gesture.get("dense") and (run["repeat_display_hits"] != 2 or run["repeat_mesh_evals"] or run["repeat_display_builds"]):
            raise ValueError("Unexpected work on the unchanged scene")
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
        data.update(repeat_hits=run["repeat_hits"], repeat_display_hits=run.get("repeat_display_hits"),
                    cache_mib=samples[-1]["cache_bytes"] / 2**20,
                    peak_cache_mib=max(s["cache_bytes"] for s in samples) / 2**20,
                    **{k: sum(s[k] for s in samples) for k in ("mesh_hits", "prefix_stages", "display_hits")})
        if gesture.get("dense"):
            data.update(repeat_mesh_evals=run["repeat_mesh_evals"], repeat_display_builds=run["repeat_display_builds"])
            counters = ("mesh_evals", "mesh_hits", "prefix_stages", "display_builds", "display_hits", "transform_hits")
            data["warm_counters"] = {key: sum(s[key] for s in warm) for key in counters}
    print(f"  {path:7} cold {data['cold_ms']:7.3f}  p50 {data['p50_ms']:7.3f}  p95 {data['p95_ms']:7.3f} ms"
          f"  peak {data['peak_mib']:6.1f} MiB", flush=True)
    return data


def measure(folder, gesture):
    folder.mkdir()
    source = folder / "gesture.json"
    source.write_text(json.dumps(gesture))
    summary, surfaces = {}, {}
    dense = gesture.get("dense", False)
    for path in ("stack", "scene", "blender"):
        output = folder / f"{path}.json"
        cmd = [BUILD / "drag", source, path, output]
        env = None
        if path == "blender":
            env = dict(os.environ, OMP_NUM_THREADS="1", OPENBLAS_NUM_THREADS="1", VECLIB_MAXIMUM_THREADS="1")
            cmd = [BLENDER, "-b", "--factory-startup", "-t", "1", "--python-exit-code", "1",
                   "--python", HERE / "drag_blender.py", "--", source, output]
        with (folder / f"{path}.log").open("w") as log:
            subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT, check=True, env=env)
        run = json.loads(output.read_text())
        if dense and path != "blender":
            with Path(str(output) + ".bin").open("rb") as stream:
                h = hashlib.sha256()
                for chunk in iter(lambda: stream.read(1024*1024), b""):
                    h.update(chunk)
                digest = h.hexdigest()
            if path == "stack":
                summary["surface_sha256"] = digest
            elif digest != summary["surface_sha256"]:
                raise ValueError("Stack and scene produced different surfaces")
        elif not dense:
            surfaces[path] = run.pop("surface")
        summary[path] = summarize(path, run, gesture)
        if path == "blender":
            summary["version"] = f"{run['version']} {run['build']}"
    if dense:
        summary["internal"] = dict(equal=True)
        summary["cross"] = run["checks"]
        summary["blender_threads"] = run["threads"]
    else:
        summary["internal"] = compare(surfaces["stack"], surfaces["scene"])
        summary["cross"] = compare(surfaces["scene"], surfaces["blender"])
    print("  scene vs Blender", summary["cross"], flush=True)
    return summary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dense", action="store_true", help="8² correctness gates then 128² UV-seamed slide, 80 warm samples")
    mode.add_argument("--seamed", action="store_true", help="8² and 32² UV-seamed slides and lifts, 4 warm samples")
    parser.add_argument("--grids", type=int, nargs="+")
    parser.add_argument("--samples", type=int, help="warm steps per gesture (default 21)")
    parser.add_argument("--reuse", action="store_true", help="skip compilation, use existing private binary")
    parser.add_argument("--strict", action="store_true", help="accepted for compatibility (geometry checks are always strict)")
    args = parser.parse_args()
    if (args.dense or args.seamed) and (args.grids is not None or args.samples is not None):
        parser.error("Seamed modes fix both grids and sample counts")
    args.grids = args.grids or [8, 32]
    args.samples = 21 if args.samples is None else args.samples
    if not 1 <= args.samples <= 100 or len(set(args.grids)) != len(args.grids) or any(
            n < 4 or n > 64 or n % 2 for n in args.grids):
        parser.error("Use distinct even grids 4–64 and 1–100 warm samples")
    os.chdir(ROOT)
    private_paths()
    if not args.reuse:
        build()
    out = Path(tempfile.mkdtemp(dir=BUILD, prefix="run-"))
    print("Evidence", out, flush=True)
    report = dict(head=revision(), binary=json.loads((BUILD / "binary.json").read_text()),
                  macos=platform.mac_ver()[0], arch=platform.machine(), reused_binary=args.reuse, cases={})
    if args.dense or args.seamed:
        report["protocol"] = dict(quality="viewport", warmup_edits=SKIP, percentile="nearest rank",
                                  peak="Darwin process high-water RSS through last changed edit",
                                  final_capture="after timing and RSS samples", control="unchanged scene",
                                  topology="unwelded Mirror X, Catmull-Clark 1, Array x2 at +8 m X",
                                  gesture="+X slide or +Y lift at UV seam, split normals on outer quarters")
        if report["binary"].get("driver_sha256") != hashlib.sha256((HERE / "drag.swift").read_bytes()).hexdigest():
            raise ValueError("Rebuild the dense driver before reuse")
        cases = [(8, 0, 4), (8, 1, 4)]
        cases += [(128, 0, 80)] if args.dense else [(32, 0, 4), (32, 1, 4)]
        for n, axis, count in cases:
            name = f"{n}-seamed-{'lift' if axis else 'slide'}"
            print(name, flush=True)
            steps = count + SKIP
            offsets = [0.5 / n * i / steps for i in range(1, steps + 1)]
            case = measure(out / name, dict(n=n, axis=axis, dense=True, offsets=offsets))
            report["cases"][name] = case
            (out / "result.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
            if not case["cross"]["equal"]:
                raise SystemExit(f"{name} failed the strict geometry gate")
        return
    failed = False
    for n in args.grids:
        steps = args.samples + SKIP
        offsets = [0.5 / n * i / steps for i in range(1, steps + 1)]
        for axis, motion in enumerate(("slide", "lift")):
            name = f"{n}-{motion}"
            print(name, flush=True)
            case = measure(out / name, dict(n=n, axis=axis, offsets=offsets))
            report["cases"][name] = case
            failed |= not case["internal"]["equal"] or not case["cross"]["equal"]
            (out / "result.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    if failed:
        raise SystemExit("Geometry check failed. Inspect result.json and the per-case outputs.")


if __name__ == "__main__":
    main()
