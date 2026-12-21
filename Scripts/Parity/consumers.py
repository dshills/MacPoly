"""Validate generated Q04 GLB and USDZ pairs in three independent consumer APIs."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import tempfile

from consumer_path import tower_position
from fixtures import motion, references

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]

CASES = ("Windmill", "Orbit")
POSE_FRAME = 12
ENGINES = ("blender", "usd", "godot", "godot-default")
PROFILE = references()["motion"]


def schedule(glb):
    """Sample integer frames, true GLB keys, quarter points and unseen subframes."""
    data = glb.read_bytes()
    n, kind = struct.unpack_from("<I4s", data, 12)
    if kind != b"JSON" or data[20+n+4:20+n+8] != b"BIN\0":
        raise ValueError("Expected generated GLB with embedded animation buffer")
    doc = json.loads(data[20:20+n])
    if glb.stem.endswith("-pose"):
        if doc.get("animations"):
            raise ValueError("Expected frozen GLB with no animation")
        return [POSE_FRAME]
    clip, = [a for a in doc["animations"] if a["name"] == PROFILE["clip"]]
    times_by_track = [list(range(PROFILE["lastFrame"] + 1))]
    for sampler in clip["samplers"]:
        accessor = doc["accessors"][sampler["input"]]
        if accessor["type"] != "SCALAR" or accessor["componentType"] != 5126:
            raise ValueError("Expected scalar float key times")
        view = doc["bufferViews"][accessor["bufferView"]]
        offset = 28 + n + view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
        times = [struct.unpack_from("<f", data, offset + i * view.get("byteStride", 4))[0] * 24
                 for i in range(accessor["count"])]
        if not times or not all(0 <= f <= 48 for f in times) or any(b <= a for a, b in zip(times, times[1:])):
            raise ValueError("Invalid key times")
        times_by_track.append(times)
    if not any(0 in t and 48 in t for t in times_by_track[1:]):
        raise ValueError("No complete animated track with a terminal key")
    frames = set()
    for times in times_by_track:
        frames.update(times)
        for left, right in zip(times, times[1:]):
            frames.update(left + (right-left)*t for t in (1/7, 1/4, 1/2, 5/7, 3/4))
    return sorted(frames)


def orientation_error(actual, expected):
    length = math.hypot(*actual)
    if len(actual) != 4 or abs(length - 1) > 0.0001:
        raise ValueError("Invalid quaternion")
    dot = sum(a*b for a, b in zip(actual, expected)) / length
    return math.degrees(2*math.acos(min(1.0, abs(dot))))


def expected_motion(case, frame):
    case = case.removesuffix("-pose")
    if case not in (*CASES, "FollowPath"):
        raise ValueError(f"Unknown motion case {case}")
    expected = motion(frame, orbit=case == "Orbit")
    if case == "FollowPath":
        expected["Tower"] = tower_position(frame)
    return expected


def summarize(case, frames, observed):
    if len(observed["samples"]) != len(frames) or not frames:
        raise ValueError("Incomplete consumer samples")
    worst = {}
    for frame, (tower, tip, rotor, scales) in zip(frames, observed["samples"]):
        if len(scales) != 9 or not all(math.isfinite(x) for x in [*tower, *tip, *rotor, *scales]):
            raise ValueError("Nonfinite observation")
        expected = expected_motion(case, frame)
        errors = {"towerMM": math.dist(tower, expected["Tower"]) * 1000,
                  "tipMM": math.dist(tip, expected["Tip"]) * 1000,
                  "scale": max(abs(s - 1) for s in scales),
                  "rotorDegrees": orientation_error(rotor, expected["RotorXYZW"])}
        for name, error in errors.items():
            if name not in worst or error > worst[name]["error"]:
                worst[name] = {"frame": frame, "error": error}
    passed = (max(worst[key]["error"] for key in ("towerMM", "tipMM"))
              <= PROFILE["positionToleranceMeters"]*1000
              and worst["scale"]["error"] <= 0.0001
              and worst["rotorDegrees"]["error"] <= PROFILE["angularToleranceDegrees"])
    return {"status": "pass" if passed else "fail", "version": observed["version"],
            "sampleCount": len(frames), "worst": worst}


def evaluate(inputs, out, cases=CASES):
    results = {}
    for case in cases:
        frames = schedule(inputs / f"{case}.glb")
        report = json.loads((out / f"{case}-khronos.json").read_text())
        issues = report["issues"]
        problem = issues["numErrors"] or issues["numWarnings"] or issues["truncated"]
        validation = {"version": report["validatorVersion"], "errors": issues["numErrors"],
                      "warnings": issues["numWarnings"], "status": "fail" if problem else "pass"}
        results[case] = {"khronos": validation}
        for engine in ENGINES:
            obs = json.loads((out / f"{case}-{engine}.json").read_text())
            if engine in ("godot", "godot-default"):
                expected_fps = 240 if engine == "godot" else "default"
                if obs["bakeFPS"] != expected_fps:
                    raise ValueError("Godot profile mismatch")
            sample_times = frames
            if engine == "usd":
                sample_times = sorted(set(frames + obs["stageSamples"]))
            results[case][engine] = summarize(case, sample_times, obs)
    failures = [f"{name}/{key}" for name, row in results.items() for key, value in row.items()
                if value["status"] != "pass"]
    profile_failed = any(not f.endswith("/godot-default") for f in failures)
    return {"cases": results, "failures": failures, "explicitImportSettings": {"godotBakeFPS": 240},
            "explicitProfile": "fail" if profile_failed else "pass",
            "defaultConsumerGap": any(f.endswith("/godot-default") for f in failures),
            "inputSHA256": {case + ext: hashlib.sha256((inputs / (case + ext)).read_bytes()).hexdigest()
                            for case in cases for ext in (".glb", ".usdz")}}


def run(inputs, out, blender, godot, validator, include_path=False, include_pose=False):
    cases = CASES + (("FollowPath",) if include_path else ())
    if include_pose:
        cases += tuple(case + "-pose" for case in cases)
    inputs, out = Path(inputs).resolve(), Path(out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    if any(out.iterdir()):
        raise ValueError("Select an empty output directory for consumer evidence")
    frames = {case: schedule(inputs / (case + ".glb")) for case in cases}
    (out / "schedule.json").write_text(json.dumps(frames))
    run_tools(inputs, out, blender, godot, validator)
    result = evaluate(inputs, out, cases)
    (out / "summary.json").write_text(json.dumps(result, indent=2, allow_nan=False) + "\n")
    return result


def run_tools(inputs, out, blender, godot, validator, *options):
    """Read the selected files with independent consumers in a disposable profile."""
    with tempfile.TemporaryDirectory(prefix="mp-import-") as tmp:
        env = {k: v for k, v in os.environ.items()
               if not k.startswith(("BLENDER_", "PYTHON")) and k != "OCIO"}
        env.update(BLENDER_USER_RESOURCES=tmp, HOME=tmp, TMPDIR=tmp)
        commands = [
            ["node", HERE / "consumer_validate.cjs", validator, inputs, out],
            [blender, "--background", "--factory-startup", "--disable-autoexec",
             "--python-exit-code", "1", "--python", HERE / "consumer_blender.py", "--", inputs, out, *options],
            [godot, "--headless", "--log-file", out / "godot.log", "--path", tmp,
             "--script", HERE / "consumer_godot.gd", "--", inputs, out, *options],
        ]
        for command in commands:
            subprocess.run(command, cwd=tmp, env=env, check=True, timeout=180)


def reader_arguments(p):
    p.add_argument("--output", type=Path, required=True)
    p.add_argument("--blender", default=os.getenv("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender"))
    p.add_argument("--godot", default=os.getenv("GODOT", "/Applications/Godot.app/Contents/MacOS/Godot"))
    p.add_argument("--validator", type=Path, default=ROOT / ".build/parity/tools/node_modules/gltf-validator")
    p.add_argument("--require-default", action="store_true", help="Also fail on Godot's default import profile")


def accepted(summary, require_default):
    return summary["explicitProfile"] == "pass" and not (require_default and summary["defaultConsumerGap"])


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--input", type=Path, required=True)
    reader_arguments(p)
    p.add_argument("--include-pose", action="store_true", help="Also check frame 12 files named <case>-pose.*")
    p.add_argument("--include-path", action="store_true", help="Require FollowPath.glb and FollowPath.usdz")
    args = p.parse_args()
    result = run(args.input.resolve(), args.output.resolve(), args.blender, args.godot, args.validator.resolve(),
                 args.include_path, args.include_pose)
    print("Explicit import profile:", result["explicitProfile"], "Failures:", result["failures"])
    raise SystemExit(int(not accepted(result, args.require_default)))
