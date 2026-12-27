#!/usr/bin/env python3
"""Compare two MacPoly builds on the same examples. See README.md for usage."""
import argparse
import filecmp
import json
import math
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BUILD = ROOT / ".build" / "example-comparison"
FRAMES = list(range(0, 97, 8))


def run(command, **options):
    result = subprocess.run(command, text=True, capture_output=True, **options)
    if result.returncode:
        details = result.stderr.strip() or result.stdout.strip()
        raise RuntimeError(f"{command[0]} exited {result.returncode} {details[-1000:]}")
    return result.stdout


def compile_probe(products, destination):
    libraries = ["PolyStorage", "PolyEvaluation", "PolyCore", "PolyGeometry"]
    if (products / "libPolyAutomation.a").exists():
        libraries.append("PolyAutomation")
    run(["xcrun", "swiftc", "-j", "2", "-swift-version", "6", "-target", "arm64-apple-macosx15.0",
         "-module-cache-path", BUILD / "modules", "-I", products, "-I", ROOT / "Sources/PolyGeometry/include",
         "-L", products, *["-l" + name for name in libraries], "-lc++", "-lz",
         HERE / "evaluate_examples.swift", "-o", destination])
    return destination


def evaluate(probe, package):
    samples = json.loads(run([probe, package]))
    if [sample["frame"] for sample in samples] != FRAMES:
        raise ValueError(f"{probe} returned incomplete or unordered frames")
    return samples


def compare_frames(before, after, tolerance):
    for left, right in zip(before, after):
        label = f"frame {left['frame']}"
        if left["diagnostics"] != right["diagnostics"]:
            yield f"{label} diagnostics {left['diagnostics']} -> {right['diagnostics']}"
        a, b = left["matrices"], right["matrices"]
        for key in sorted(a.keys() ^ b.keys()):
            yield f"{label} {'removed' if key in a else 'added'} {key}"
        for key in sorted(a.keys() & b.keys()):
            if len(a[key]) != 16 or len(b[key]) != 16:
                raise ValueError(f"{label} invalid matrix for {key}")
            for i, (x, y) in enumerate(zip(a[key], b[key])):
                if not math.isclose(x, y, rel_tol=0, abs_tol=tolerance):
                    yield f"{label} {key} column {i // 4} row {i % 4} changed from {x} to {y}"
                    break


def objects(package):
    rows = json.loads((package / "scene.json").read_bytes())["objects"]
    if isinstance(rows, dict):
        return {obj.get("id", key): obj for key, obj in rows.items()}
    return {obj["id"]: obj for obj in rows}


def save_pair(builds, package, scratch):
    scene = objects(package)
    if not scene:
        raise ValueError("no object to rename")
    target = next(iter(scene))
    name = "Comparison Rename"
    if scene[target].get("name") == name:
        name += " 2"
    request = json.dumps({"version": 1, "label": "Rename", "commands": [
        {"op": "object.rename", "id": target, "name": name}]})
    outputs = []
    for build, side in zip(builds, ("before", "after")):
        output = scratch / f"{side}.macpoly"
        run([build / "macpoly", "automate", package, "--request", "-", "--output", output], input=request)
        if objects(output).get(target, {}).get("name") != name:
            raise ValueError(f"{side} build did not persist the rename of {target}")
        outputs.append(output)
    return outputs


def compare_packages(before, after):
    def files(root, prefix=Path()):
        # Propagate directory read errors so an unreadable subtree cannot pass as empty.
        for path in (root / prefix).iterdir():
            relative = prefix / path.name
            if path.is_symlink():
                raise ValueError(f"unexpected symbolic link in saved package {relative}")
            if path.is_dir():
                yield from files(root, relative)
            else:
                yield relative

    a, b = set(files(before)), set(files(after))
    for path in sorted(a | b):
        if path not in b:
            yield f"removed {path}"
        elif path not in a:
            yield f"added {path}"
        elif not filecmp.cmp(before / path, after / path, shallow=False):
            yield f"changed {path}"


def compare(args, scratch):
    builds = [args.before.resolve(), args.after.resolve()]
    packages = args.packages or sorted((ROOT / "Examples").glob("*.macpoly"))
    if not packages:
        raise ValueError("no example packages found")
    if args.mode == "evaluate":
        probes = {}
        for build in builds:
            if build not in probes:
                probes[build] = compile_probe(build, scratch / f"probe-{len(probes)}")
    failed = 0
    for package in packages:
        try:
            package = package.resolve(strict=True)
            summary = ""
            if args.mode == "evaluate":
                samples = [evaluate(probes[build], package) for build in builds]
                times = [statistics.median(s["milliseconds"] for s in frames) for frames in samples]
                summary = f" ({len(FRAMES)} frames, median {times[0]:.3f} -> {times[1]:.3f} ms)"
                differences = list(compare_frames(*samples, args.tolerance))
            else:
                with tempfile.TemporaryDirectory(dir=scratch) as folder:
                    differences = list(compare_packages(*save_pair(builds, package, Path(folder))))
            if differences:
                failed += 1
                print(f"DIFF {package.name}{summary} ({len(differences)} differences)")
                for item in differences[:20]:
                    print(" ", item)
            else:
                print(f"OK {package.name}{summary}", flush=True)
        except (OSError, ValueError, KeyError, TypeError, RuntimeError) as error:
            failed += 1
            print(f"ERROR {package} {error}", file=sys.stderr)
    print(f"{len(packages)} packages compared, {failed} failed")
    return int(failed != 0)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["evaluate", "save"])
    parser.add_argument("before", type=Path, help="baseline Xcode products directory")
    parser.add_argument("after", type=Path, help="candidate Xcode products directory")
    parser.add_argument("packages", nargs="*", type=Path, help="defaults to all Examples/*.macpoly")
    parser.add_argument("--tolerance", type=float, default=1e-8, help="absolute matrix tolerance for evaluate")
    args = parser.parse_args()
    if not math.isfinite(args.tolerance) or args.tolerance < 0:
        parser.error("tolerance must be finite and nonnegative")
    try:
        BUILD.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=BUILD) as scratch:
            return compare(args, Path(scratch))
    except (OSError, RuntimeError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    sys.exit(main())
