#!/usr/bin/env python3
"""Q32. Compare editable .blend actions with evaluated native world matrices."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


def main():
    scripts = Path(__file__).resolve().parent
    repo = scripts.parents[1]
    parser = argparse.ArgumentParser()
    parser.add_argument("--products", type=Path, default=repo / ".build/DerivedData/Build/Products/Release")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--cli", type=Path)
    parser.add_argument("--author", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    products = args.products.resolve()
    cli = args.cli.resolve() if args.cli else products / "macpoly"
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="motion-", dir=args.output.parent) as temp:
        root = Path(temp).resolve()
        isolated = dict(HOME=str(root), TMPDIR=str(root), PATH="/nonexistent")
        author = args.author.resolve() if args.author else root / "probe"

        def run(*cmd, env=None, code=0):
            result = subprocess.run(cmd, env=env, text=True, capture_output=True, timeout=180)
            if result.returncode != code:
                raise RuntimeError(f"{cmd} exited {result.returncode}\n{result.stdout[-700:]}\n{result.stderr[-700:]}")
            return result.stdout

        if not args.author:
            run("xcrun", "swiftc", "-parse-as-library", "-target", "arm64-apple-macos15.0",
                "-swift-version", "6", "-module-cache-path", root / "cache",
                "-I", products, "-I", repo / "Sources/PolyGeometry/include", "-L", products,
                "-lPolyStorage", "-lPolyEvaluation", "-lPolyCore", "-lPolyGeometry", "-lc++", "-lz",
                scripts / "blend_motion.swift", "-o", author)

        def native(*command, code=0):
            return run(cli, "blend", *command, env=isolated, code=code)

        def blender(mode):
            return run(args.blender, "--background", "--factory-startup", "--disable-autoexec", "--threads", "1",
                       "--python-exit-code", "1", "--python", scripts / "blend_motion_blender.py", "--", mode, root,
                       env=dict(os.environ, HOME=str(root), TMPDIR=str(root), OMP_NUM_THREADS="1"))

        def save(doc, name):
            path = root / (name + ".blend")
            report = json.loads(native("preflight", doc))
            assert not report["errors"] and "animated" in report["format"], report
            actual = json.loads(native("save", doc, path, "--accept-losses"))
            assert report == actual
            return dict(notes=report["notes"], objects=report["objects"], bytes=path.stat().st_size,
                        sha256=hashlib.sha256(path.read_bytes()).hexdigest())

        def read(name):
            doc = root / (name + ".macpoly")
            native("convert", root / (name + ".blend"), doc, "--accept-losses")
            return doc

        def world(source):
            return json.loads((root / (source + ".world")).read_text())

        def measured(doc, real=False):
            return json.loads(run(author, "milestone" if real else "read", doc, env=isolated))

        def compare(a, b, real=False):
            assert set(a) == set(b) and len(a) == (12 if real else 4)
            maximum = distance = 0
            for name in a:
                assert len(a[name]) == (287 if real else 193)
                for left, right in zip(a[name], b[name], strict=True):
                    assert len(left) == 16 and all(map(math.isfinite, left + right))
                    maximum = max(maximum, *(abs(x-y) for x, y in zip(left, right, strict=True)))
                    distance = max(distance, math.dist(left[3::4], right[3::4]))
            assert max(distance, maximum) < 1e-5, (maximum, distance)
            return dict(matrixMaxAbsolute=maximum, originMaxMeters=distance, objects=len(a),
                        samplesPerObject=287 if real else 193)

        milestone = repo / "docs/milestones/Pendulum.macpoly"
        source = root / "Source.macpoly"
        run(author, "author", source, env=isolated)
        refused = root / "Refused.blend"
        native("save", source, refused, code=4)
        assert not refused.exists()
        native_file = save(source, "Pendulum")
        assert native_file == save(source, "Repeat")
        full = save(milestone, "Milestone")
        log = blender("first")
        cycle = root / "Cycle.macpoly"
        native("convert", root / "Cycle.blend", cycle, "--accept-losses", code=4)
        assert not cycle.exists()
        foreign = read("Foreign")
        returned = save(foreign, "Returned")
        log += blender("return")
        original, edited = world("Pendulum"), world("Edited")
        for a, b in zip(original["Bob"], edited["Bob"], strict=True):
            assert abs(b[3]-a[3]-0.125) < 1e-5
        comparisons = {
            "nativeToBlender": compare(measured(source), original),
            "blenderToNativeReopen": compare(original, measured(read("Pendulum"))),
            "editedToNative": compare(edited, measured(read("Edited"))),
            "blenderXYZToNative": compare(world("Foreign"), measured(foreign)),
            "blenderXYZRoundTrip": compare(world("Foreign"), world("Returned")),
            "milestoneToBlender": compare(measured(milestone, True), world("Milestone"), True),
            "milestoneToNativeReopen": compare(world("Milestone"), measured(read("Milestone"), True), True),
        }
        log += blender("parents")
        for name in ("KeepWorld", "KeepAxes"):
            doc = read(name)
            comparisons[name] = compare(world(name), measured(doc))
            save(doc, name+"Returned")
        log += blender("parents-return")
        for name in ("KeepWorld", "KeepAxes"):
            comparisons[name+"Returned"] = compare(world(name), world(name+"Returned"))
        log += blender("orders")
        for order in ("XYZ", "XZY", "YXZ", "YZX", "ZXY", "ZYX", "AXIS_ANGLE"):
            comparisons[order] = compare(world(order), measured(read(order)))
        for order in ("XYZ", "XZY", "YXZ", "YZX", "ZXY", "ZYX"):
            stagger = "Stagger" + order
            comparisons[stagger] = compare(world(stagger), measured(read(stagger)))
        for name in ("Shift", "Fast", "Slow", "Reverse", "Loop", "ReverseLoop",
                     "PartialLoop", "ShortLoop", "TailLoop", "BackLoop"):
            comparisons[name] = compare(world(name), measured(read(name)))
        fractional = ("PartialLoop", "ShortLoop", "TailLoop", "BackLoop")
        for name in fractional:
            save(root / (name + ".macpoly"), name+"Returned")
        log += blender("fractional-return")
        for name in fractional:
            comparisons[name+"Returned"] = compare(world(name), world(name+"Returned"))
        blocked = ["JumpLoop", "MuteTrack", "AnimatedTime", "NoNLA"]
        for name in blocked:
            rejected = root / (name + ".macpoly")
            native("convert", root / (name + ".blend"), rejected, "--accept-losses", code=3)
            assert not rejected.exists()
        result = dict(build=(root / "build").read_text(), comparisons=comparisons, pendulum=native_file,
                      milestone=full, returned=returned, editMeters=0.125, repeatIdentical=True,
                      refused=["no loss approval", "cycles modifier", *blocked],
                      warnings=sorted(set(x for x in log.splitlines() if x.startswith("Warning:"))))
        args.output.write_text(json.dumps(result, indent=2, sort_keys=True)+"\n")


if __name__ == "__main__":
    main()
