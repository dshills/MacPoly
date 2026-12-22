#!/usr/bin/env python3
"""Compare rigs, skins, shape keys and constraints between MacPoly and Blender.

The native probe authors a scene and prints evaluated positions. Blender prints
the same from the .blend file. Then MacPoly reads its own file, the copy that
Blender saved, and a second save, and every result has to agree again.
"""
import argparse
import json
from math import isfinite
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

TOLERANCE = 2e-4


def difference(a, b, path=""):
    """The largest number difference and where it is. Structure must match."""
    if isinstance(a, dict):
        assert set(a) == set(b), f"{path}: {sorted(set(a) ^ set(b))}"
        return max((difference(a[k], b[k], f"{path}/{k}") for k in a), default=(0, path))
    if isinstance(a, list):
        assert len(a) == len(b), f"{path}: {len(a)} and {len(b)} entries"
        return max((difference(x, y, path) for x, y in zip(a, b)), default=(0, path))
    assert isinstance(a, bool) == isinstance(b, bool), f"{path}: {a} and {b}"
    if isinstance(a, (int, float)) and not isinstance(a, bool):
        assert isfinite(a) and isfinite(b), f"{path}: {a} and {b}"
        return (abs(a - b), path)
    assert a == b, f"{path}: {a} and {b}"
    return (0, path)


def main():
    scripts = Path(__file__).resolve().parent
    repo = scripts.parents[1]
    parser = argparse.ArgumentParser()
    parser.add_argument("--products", type=Path, default=repo / ".build/dd/Build/Products/Debug")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    products = args.products.resolve()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="character-", dir=args.output.parent) as temp:
        root = Path(temp).resolve()
        probe = root / "probe"

        def run(*command, env=None):
            # A guarded Blender crash exits with its signal number.
            result = subprocess.run(command, env=env, text=True, capture_output=True, timeout=300)
            if result.returncode != 0:
                raise RuntimeError(f"{command[0]} exited {result.returncode}\n{result.stdout[-1500:]}\n{result.stderr[-1500:]}")
            return result

        def blender(name):
            out = run(args.blender, "--background", "--factory-startup", "--disable-autoexec", "--python-exit-code", "1",
                      "--python", scripts / "blend_character_blender.py", "--", root, name,
                      env=dict(os.environ, HOME=str(root), TMPDIR=str(root))).stdout
            assert "CHECK OK" in out, out[-1500:]
            return json.loads((root / f"{name}.measured.json").read_text())

        run("xcrun", "swiftc", "-parse-as-library", "-target", "arm64-apple-macos15.0", "-swift-version", "6",
            "-module-cache-path", root / "cache", "-I", products, "-I", repo / "Sources/PolyGeometry/include",
            "-L", products, "-lPolyExchange", "-lPolyStorage", "-lPolyEvaluation", "-lPolyCore", "-lPolyGeometry",
            "-lc++", "-lz", scripts / "blend_character.swift", "-o", probe)
        authored = run(probe, "author", root / "Character.blend")
        source = json.loads(authored.stdout)
        report = {"losses": [x[5:] for x in authored.stderr.splitlines() if x.startswith("LOSS ")], "errors": {}, "failed": []}

        def compare(label, other, keys, source=source, inexact=("Leg", "Shin", "Orbit")):
            other["constraintsKept"] = other.get("constraints", {})
            for key in keys:
                if key == "frames":
                    for part in ["objects", "vertices", "bones", "shapes"]:
                        # Sampled motion holds exact values at whole frames only.
                        a = {t: dict(v[part]) for t, v in source["frames"].items()}
                        b = {t: {k: x for k, x in v[part].items() if not k.endswith(" (target)")} for t, v in other["frames"].items()}
                        for sampled in inexact:
                            for side in [a, b]:
                                side["13.5"].pop(sampled, None)
                        worst, where = difference(a, b)
                        report["errors"][f"{label} {part}"] = [worst, where]
                        if worst > TOLERANCE:
                            report["failed"].append(f"{label} {part} differs by {worst} at {where}")
                else:
                    worst, where = difference(source[key], other[key])
                    report["errors"][f"{label} {key}"] = [worst, where]
                    if worst > TOLERANCE:
                        report["failed"].append(f"{label} {key} differs by {worst} at {where}")

        shared = ["frames", "weights", "rest", "collections"]
        measured = blender("Character")
        report["blender"] = {k: measured[k] for k in ["ik", "users", "invalid", "editMode", "actions"]}
        compare("Blender", measured, shared)
        if measured["invalid"]:
            report["failed"].append(f"invalid constraints {measured['invalid']}")
        if not all(error <= 1e-4 for error in measured["editMode"].values()):
            report["failed"].append(f"edit mode moves bones: {measured['editMode']}")
        # The sampled orbit is the only constraint without a counterpart.
        source["constraintsKept"] = {k: v for k, v in source["constraints"].items() if k != "Orbit"}
        for name, error in measured["ik"].items():
            if not error <= 5e-4:
                report["failed"].append(f"IK {name} reaches other joints when switched on: {error}")
        native = shared + ["counts", "constraintsKept"]
        first = json.loads(run(probe, "describe", root / "Character.blend", root / "Again.blend").stdout)
        compare("MacPoly reopened", first, native)
        resaved = json.loads(run(probe, "describe", root / "Character-resaved.blend").stdout)
        compare("Blender resaved", resaved, native)
        compare("Second save", json.loads(run(probe, "describe", root / "Again.blend").stdout), native)
        compare("Second save in Blender", blender("Again"), shared)
        # A character that an artist made in Blender. Quaternion easing is
        # sampled at whole frames, so the fractional frame is left out.
        artist = blender("Artist")
        kept = json.loads(run(probe, "describe", root / "Artist.blend", root / "ArtistAgain.blend").stdout)
        compare("Artist file", kept, shared, artist, ("Puppet", "Doll"))
        compare("Artist file saved by MacPoly", blender("ArtistAgain"), shared, artist, ("Puppet", "Doll"))
        args.output.write_text(json.dumps(report, indent=2, sort_keys=True))
    for name, (worst, where) in report["errors"].items():
        print(f"{name}: {worst:.2e} {where if worst > TOLERANCE else ''}")
    print("IK switched on in Blender:", report["blender"]["ik"])
    for failure in report["failed"]:
        print("FAILED", failure)
    raise SystemExit(1 if report["failed"] else 0)


if __name__ == "__main__":
    main()
