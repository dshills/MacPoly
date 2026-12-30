#!/usr/bin/env python3
"""Check grouped Blender actions and editable, time-stretched NLA through conversion, editing and reopening."""
import argparse
from fractions import Fraction
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from blend_inspect import mcp, require


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
TICKS = 27_720_000 // 25


def expected(info, count):
    """Solve travel along the three straight segments without reading Blender curves."""
    rate = Fraction(info["old"], info["new"])
    start = Fraction(info["start"]) / rate
    period = 8 * Fraction(info["scale"]) / rate
    end = start + count * period
    samples = []
    for quarter in range(4, 337):
        frame = Fraction(quarter, 4)
        if frame < start or frame > end:
            samples.append([0, 0, 0])
            continue
        phase = 1 if frame == end else ((frame - start) / period) % 1
        if info["name"] == "NearLimit":
            samples.append([float(min(41, 1 + 160 * phase)), 0, 0])
            continue
        x = 9 - 8 * phase if info["reverse"] else 1 + 8 * phase
        y = min(2, max(-2, x - 5))
        z = min(Fraction(3, 2), x / 2, 5 - x / 2)
        samples.append(list(map(float, (x, y, z))))
    return [start * TICKS, end * TICKS, count, TICKS, 9 * TICKS], samples


def grouped_positions(info):
    """A direct action holds its ends. The NLA strip plays frames 1–9 at 3–11."""
    mode = info["binding"]
    if mode != "Direct" and info["state"] == "Muted":
        return [[2, -3, 4]] * 49  # Saved location, with no contributing curves.
    samples = []
    for quarter in range(4, 53):
        frame = quarter / 4
        x = min(9, frame) if mode == "Direct" else min(9, max(1, frame - 2))
        if mode == "Nothing" and not 3 <= frame <= 11:
            x = 0
        base = [x, 2*x, -x]
        if info.get("overlay"):
            ramp = max(0, x-5)
            top = base if info["shared"] else [2-ramp, 3-2*ramp, 4-2*ramp]
            weight = max(0, min(1, (frame - 3)/2, (11 - frame)/2))
            combine = {"REPLACE": lambda a, b: b, "ADD": lambda a, b: a + b,
                       "SUBTRACT": lambda a, b: a - b, "MULTIPLY": lambda a, b: a * b}[info["overlay"]]
            base = [(1-weight)*a + weight*combine(a, b) for a, b in zip(base, top)]
        samples.append(base)
    return samples


def distance(a, b, count):
    require(len(a) == len(b) == count and all(len(v) == 3 and all(map(math.isfinite, v)) for v in a+b),
            "Missing or invalid world samples")
    error = max(math.dist(u, v) for u, v in zip(a, b))
    require(error < 1e-5, f"Carriage position differs by {error} m")
    return error


def compare(samples, blender, oracle, count):
    return dict(blenderToOracle=distance(blender, oracle, count),
                nativeToOracle=distance(samples, oracle, count),
                nativeToBlender=distance(samples, blender, count))


def convert_group_clients(cli, run, folder, refusal):
    mcp_project = folder / "MCP.macpoly"
    script_project = folder / "Python.macpoly"
    session = folder / "Session.macpoly"
    settings = dict(path=str(folder / "original.blend"), destination=str(mcp_project), acceptLosses=True)
    reply, = mcp(cli, run, ("convert_blend", settings))
    script = folder / "convert.py"
    script.write_text('import macpoly\nwith macpoly.script("Carriage", needs=["tools.run"]) as scene:\n'
                      '    scene.tools.convert_blend(path="original.blend", destination="Python.macpoly", '
                      'accept_losses=True)\n')
    result = run(cli, "script", "run", script, "--libraries", ROOT / "Scripts", "--json", "--allow", "tools.run",
                 "--files", folder, "--output", session, code=3 if refusal else 0)
    if refusal:
        require(reply.get("isError") and refusal in reply["content"][0]["text"], reply)
        require(refusal in result and not any(p.exists() for p in (mcp_project, script_project, session)), result)
    else:
        require(not reply.get("isError") and session.is_dir(), reply)
    return {"mcpReopened": mcp_project, "pythonReopened": script_project}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--products", type=Path, default=ROOT / ".build/DerivedData/Build/Products/Debug")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    products = args.products.resolve()
    cli = products / "macpoly"
    args.output.parent.mkdir(parents=True, exist_ok=True)
    report = {}
    with TemporaryDirectory(dir=args.output.parent, prefix="nla-") as temp:
        root = Path(temp).resolve()
        probe = root / "probe"
        env = dict(os.environ, HOME=str(root), MACPOLY_SIMULATE_NO_METAL="1", MACPOLY_ISOLATED_DEFAULTS="1")

        def run(*cmd, stdin=None, code=0):
            result = subprocess.run(cmd, env=env, text=True, input=stdin, capture_output=True, timeout=180)
            require(result.returncode == code, f"{cmd} exited {result.returncode}\n{result.stderr[-600:]}\n{result.stdout[-600:]}")
            return result.stdout if not code else result.stderr + result.stdout

        run("xcrun", "swiftc", "-parse-as-library", "-j", "2", "-swift-version", "6", "-target",
            "arm64-apple-macos15.0", "-I", products, "-L", products, "-I", ROOT / "Sources/PolyGeometry/include",
            "-lPolyEvaluation", "-lPolyStorage", "-lPolyCore", "-lPolyGeometry", "-lc++", "-lz",
            HERE / "production_motion.swift", "-o", probe)
        cases = root / "cases"
        cases.mkdir()
        run(args.blender, "-b", "--factory-startup", "--disable-autoexec", "--offline-mode", "-t", "1",
            "--python-exit-code", "1", "--python", HERE / "production_motion_blender.py", "--", cases)

        for folder in sorted(cases.iterdir()):
            info = json.loads((folder / "motion.json").read_text())
            source = folder / "original.blend"
            digest = hashlib.sha256(source.read_bytes()).hexdigest()
            project = folder / "converted.macpoly"
            inventory = json.loads(run(cli, "blend", "inspect", source))
            warnings = inventory["conversionLosses"]
            require(any("Time Stretching" in note for note in warnings) == (info["old"] != info["new"]), warnings)
            if "binding" in info:
                positions = grouped_positions(info)
                require(info["original"] == positions, f"Unexpected Blender group evaluation in {folder.name}")
                clients = convert_group_clients(cli, run, folder, info["refusal"])
            if info["refusal"]:
                error = run(cli, "blend", "convert", source, project, "--accept-losses", code=4)
                require(info["refusal"] in error and not project.exists(), error)
                report[folder.name] = dict(refused=error.strip())
                continue
            if info["old"] != info["new"]:
                run(cli, "blend", "convert", source, project, code=4)
                require(not project.exists(), "Converted without approval")
            run(cli, "blend", "convert", source, project, "--accept-losses")
            if "binding" in info:
                errors = {}
                if info.get("overlay"):
                    compact = folder / "layered.blend"
                    run(cli, "blend", "save", project, compact, "--accept-losses", "--editable-motion")
                    clients["compactReopened"] = folder / "reopened.macpoly"
                    run(cli, "blend", "convert", compact, clients["compactReopened"], "--accept-losses")
                for stage, path in {"converted": project, **clients}.items():
                    samples = json.loads(run(probe, path, "--groups"))
                    errors[stage] = compare(samples, info["original"], positions, 49)
                report[folder.name] = dict(samplesPerStage=49, maxMeters=errors)
                continue
            errors = {}

            def measure(path, stage, count):
                data = json.loads(run(probe, path))
                timing, oracle = expected(info, count)
                require(data["timing"] == timing and data["reversed"] == info["reverse"], data["timing"])
                require(data["sourceKeys"] == [k*TICKS for k in (1, 3, 7, 9)], "Source action was retimed")
                blender = info["original" if count == 3 else "trimmed"]
                errors[stage] = compare(data["samples"], blender, oracle, 333)
                return data

            original = measure(project, "converted", 3)
            end = expected(info, 2)[0][1] / TICKS
            edit = dict(operation="trim", edge="end", clip="Scene Motion", frame=float(end), strips=[original["strip"]])
            saved = folder / "MCP.macpoly"

            def session(*args, stdin):
                return run(*args, "--file", project, "--all-tools", stdin=stdin)

            changed, refused, copied = mcp(cli, session, ("animation_strips", edit),
                                           ("animation_strips", dict(edit, strips=[])),
                                           ("scene_save", dict(path=str(saved), saveCopy=True)))
            require(not changed.get("isError") and refused.get("isError") and not copied.get("isError"),
                    (changed, refused, copied))
            measure(saved, "mcpReopened", 2)
            script = folder / "trim.py"
            script.write_text('import macpoly\nwith macpoly.script("Carriage", needs=["tools.run"]) as scene:\n'
                              f'    scene.tools.animation_strips(**{edit!r})\n')
            edited = folder / "Python.macpoly"
            cmd = [cli, "script", "run", script, "--libraries", ROOT / "Scripts", "--project", project,
                   "--output", edited, "--json"]
            run(*cmd, code=3)
            require(not edited.exists(), "Edited without script permission")
            run(*cmd, "--allow", "tools.run")
            measure(edited, "pythonReopened", 2)
            compact = folder / "edited.blend"
            run(cli, "blend", "save", edited, compact, "--accept-losses", "--editable-motion")
            reopened = folder / "reopened.macpoly"
            run(cli, "blend", "convert", compact, reopened, "--accept-losses")
            measure(reopened, "compactReopened", 2)
            require(json.loads(run(probe, project)) == original and hashlib.sha256(source.read_bytes()).hexdigest() == digest,
                    "An edit changed its source")
            report[folder.name] = dict(samplesPerStage=333, trimEnd=float(end), maxMeters=errors)
    args.output.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
