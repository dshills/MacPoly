"""Dim daylight in MidCenturyLounge, check MCP persistence and measure each light's effect."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time

from fixtures import ROOT, digest, write_json
from motion import mcp
from production_frames import decode, require, validate, varied

SOURCE = ROOT / "Examples/MidCenturyLounge.macpoly"
DAYLIGHT = {"WindowSun": 11, "WindowSunSoftbox": 5.5}
LAMPS = {"PendantWarmLight": 5, "FloorLampGlow": 3.2}
SIZE = (640, 360)


def inventory(package):
    return {str(p.relative_to(package)): digest(p) for p in package.rglob("*") if p.is_file()}


def prepare(cli, out):
    """One persistent edit session. Refuse a mixed valid/invalid change before the final save."""
    sun, dim = (out / (name + ".macpoly") for name in ("sun", "dim"))
    names = [*DAYLIGHT, *LAMPS]
    inspect = [("light_edit", dict(action="inspect", light=name)) for name in names]
    calls = []
    for (name, initial), path in zip(DAYLIGHT.items(), (sun, dim)):
        calls.append(("light_edit", dict(action="set", light=name, intensity=initial/8)))
        if path == dim:
            calls.append(("light_edit", dict(action="set", light=name, color=[0, 1, 0], intensity=-1)))
        calls.append(("scene_save", dict(path=str(path), saveCopy=True)))
    replies = mcp(cli, SOURCE, calls, expect_error=True)
    require([r["isError"] for r in replies] == [False, False, False, True, False], replies)
    first, saved, second, rejected, final = [json.loads(r["content"][0]["text"]) for r in replies]
    require("intensity" in rejected["message"] and saved["writtenRevision"] == 1
            and final["writtenRevision"] == 2, "Rejected edit changed revision or failed for wrong reason")
    write_json(out / "edit.json", replies)

    scene = json.loads((SOURCE / "scene.json").read_bytes())
    lights = {obj["name"]: obj for obj in scene["objects"] if obj["kind"] == "light"}
    require(len(scene["objects"]) == 73 and
            {k: v["light"]["intensity"] for k, v in lights.items()} == {**DAYLIGHT, **LAMPS},
            "Unexpected lounge fixture")
    baseline = mcp(cli, SOURCE, inspect)
    for row, name in zip(baseline, names):
        require(row["light"] == name and row["id"] == lights[name]["id"] and
                row["intensity"] == lights[name]["light"]["intensity"], "Incorrect initial report")
    original = inventory(SOURCE)
    for name, path, changed in zip(DAYLIGHT, (sun, dim), (first, second)):
        lights[name]["light"]["intensity"] /= 8
        expected = baseline[names.index(name)]
        expected["intensity"] /= 8
        require(changed == expected and mcp(cli, path, inspect) == baseline, f"{path.stem} MCP mismatch")
        require(json.loads((path / "scene.json").read_bytes()) == scene, f"{path.stem} scene mismatch")
        files = inventory(path)
        require(files.keys() == original.keys() and
                all(files[p] == h for p, h in original.items() if p not in ("scene.json", "manifest.json")),
                f"{path.stem} payload changed")
    return {"day": SOURCE, "sun": sun, "dim": dim}


def render(cli, package, path):
    env = {k: os.environ[k] for k in ("HOME", "PATH", "TMPDIR") if k in os.environ}
    start = time.perf_counter()
    receipt = json.loads(subprocess.check_output([
        cli, "render-tiles", package, "--engine", "metal", "--frame", "0",
        "--width", str(SIZE[0]), "--height", str(SIZE[1]), "--spp", "4", "--bounces", "4",
        "--tile-size", "256", "--no-denoise", "--json", "--output", path], env=env, timeout=180))
    elapsed = time.perf_counter() - start
    write_json(path.with_suffix(".json"), receipt)
    validate(receipt, path, SIZE, 256, False)
    pixels = decode(path, *SIZE)
    require(varied(pixels) and min(pixels[3::4]) == 255, "Expected an opaque, nonuniform lounge")
    luma = [(2126*r + 7152*g + 722*b)/10000 for r, g, b in zip(pixels[::4], pixels[1::4], pixels[2::4])]
    return luma, dict(seconds=elapsed, meanLuma=sum(luma)/len(luma), pngSHA256=digest(path))


def check_drop(before, after):
    drop = 1 - sum(after)/sum(before)
    darker = sum(a - b >= 1 for a, b in zip(before, after)) / len(before)
    require(drop > 0.01 and darker > 0.05, f"Insufficient dimming: mean drop {drop}, darker fraction {darker}")
    return dict(meanDrop=drop, darkerFraction=darker)


def run(cli, out):
    out.mkdir(parents=True, exist_ok=False)
    os.environ.update(MACPOLY_SIMULATE_NO_METAL="1", MACPOLY_ISOLATED_DEFAULTS="1")
    identity, original = digest(cli), inventory(SOURCE)
    start = time.perf_counter()
    packages = prepare(cli, out)
    report = dict(cliSHA256=identity, editAndReopenSeconds=time.perf_counter() - start, frames={})
    previous = None
    for name, package in packages.items():
        current, frame = render(cli, package, out / (name + ".png"))
        if previous is not None:
            frame.update(check_drop(previous, current))
        report["frames"][name] = frame
        previous = current
    require(digest(cli) == identity and inventory(SOURCE) == original, "CLI or original package changed")
    write_json(out / "report.json", report)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    run(args.cli.resolve(), args.out.resolve())
