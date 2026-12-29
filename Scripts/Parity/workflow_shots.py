"""Automated artist workflow. Keep interactive latency separate from CLI delivery."""
import argparse
import hashlib
import json
import os
from pathlib import Path
from statistics import median
import time

from challenge_lounge import check_drop, inventory
from fixtures import digest, write_json
from motion import mcp
from production_frames import ROOT, decode, require, varied
from workflow_delivery import run as delivery

WATCH = "CinematicWatchMacro"
LOUNGE = "MidCenturyLounge"
SHOTS = {WATCH: {"MacroBokehCam": (56, 70)},
         LOUNGE: {"WindowSun": (11, 1.375), "WindowSunSoftbox": (5.5, 0.6875)}}
SIZE = 768, 432


def check_scene(name, source, copy):
    expected = json.loads((source / "scene.json").read_bytes())
    objects = {o["name"]: o for o in expected["objects"]}
    for item, (before, after) in SHOTS[name].items():
        obj = objects[item]
        key = "focalLengthMM" if name == WATCH else "intensity"
        require(obj[obj["kind"]][key] == before, "Source parameter changed")
        obj[obj["kind"]][key] = after
    require(json.loads((copy / "scene.json").read_bytes()) == expected, "Unexpected scene mutation")
    a, b = inventory(source), inventory(copy)
    require(a.keys() == b.keys() and all(a[k] == b[k] for k in a.keys() - {"scene.json", "manifest.json", "render.json"}),
            "Mesh, material or animation changed")


def edit(cli, name, source, folder):
    folder.mkdir()
    camera = name == WATCH
    kind, key = ("camera", "focalLength") if camera else ("light", "intensity")
    tool = kind + "_edit"
    inspect = [(tool, {"action": "inspect", kind: obj}) for obj in SHOTS[name]]
    calls = [(tool, {"action": "set", kind: obj, key: values[1]}) for obj, values in SHOTS[name].items()]
    path = folder / "Edited.macpoly"
    start = time.perf_counter()
    results = mcp(cli, source, calls + [("scene_save", dict(path=str(path), saveCopy=True))])
    saved = time.perf_counter() - start
    start = time.perf_counter()
    reopened = mcp(cli, path, inspect)
    read = time.perf_counter() - start
    require(results[-1]["writtenRevision"] == len(calls) and results[:-1] == reopened, "Wrong reopened state")
    check_scene(name, source, path)
    require(json.loads((path / "render.json").read_bytes()) == json.loads((source / "render.json").read_bytes()),
            "Unrequested render settings change")
    bad = (tool, {"action": "set", kind: next(iter(SHOTS[name])), key: -1})
    rejected, *preserved = mcp(cli, path, [bad] + inspect, expect_error=True)
    message = json.loads(rejected["content"][0]["text"])["message"]
    require(rejected["isError"] and ("focal" if camera else "intensity") in message.lower() and
            [json.loads(obj["content"][0]["text"]) for obj in preserved] == reopened, "Invalid edit was not atomic")
    write_json(folder / "responses.json", dict(saved=results, reopened=reopened, rejected=message))
    return path, dict(editSave=saved, reopenInspect=read)


def native(name, source, folder):
    record = json.loads((folder / "native.json").read_bytes())
    require(record["scene"] == name, "Wrong native project")
    if name in SHOTS:
        check_scene(name, source, folder / "Edited.macpoly")
    keys = ["open", "edit", "undo", "redo", "undo2", "redo2", "undo3", "redo3"]
    require([s["action"] for s in record["samples"]] == keys, "Missing native event")
    images = [decode(folder / (k + ".png"), *SIZE) for k in keys]
    require(varied(images[0]) and varied(images[1]) and images[0] != images[1], "No visible edit")
    mismatches = {}
    for k, pixels in enumerate(images):
        ref = images[k % 2]
        if pixels != ref:
            delta = [abs(x-y) for x, y in zip(pixels, ref)]
            mismatches[keys[k]] = dict(pixels=sum(any(delta[i:i+4]) for i in range(0, len(delta), 4)),
                                       maxChannel=max(delta))
    if "burst" in record:
        burst = record["burst"]
        require(len(burst["commands"]) == 21 and burst["observedDrafts"], "No draft during rapid changes")
        pixels = decode(folder / "burst.png", *SIZE)
        require(pixels != images[1], "Burst left the previous revision on screen")
        if pixels != images[0]:
            delta = [abs(x-y) for x, y in zip(pixels, images[0])]
            record["burst"]["pixelFailure"] = dict(
                pixels=sum(any(delta[i:i+4]) for i in range(0, len(delta), 4)), maxChannel=max(delta))
    record["pixelFailures"] = mismatches
    record["rgba"] = [hashlib.sha256(p).hexdigest() for p in images]
    return record


def run(cli, panel, out):
    out.mkdir(parents=True)
    os.environ.update(MACPOLY_ISOLATED_DEFAULTS="1", MACPOLY_SIMULATE_NO_METAL="1")
    build = digest(cli)
    failures = {}
    for name in SHOTS:
        source = ROOT / ("Examples/" + name + ".macpoly")
        original = inventory(source)
        folder = out / name
        folder.mkdir()
        native_report = native(name, source, panel / name)
        edits_run = [edit(cli, name, source, folder / f"edit-{i}") for i in range(3)]
        changed = edits_run[0][0]
        trials = [v for _, v in edits_run]
        output = folder / "delivery"
        data = delivery(cli, source, changed, output, 0, None)["renders"]
        if name == LOUNGE:
            def luma(p):
                return [(2126*r + 7152*g + 722*b)/10000 for r, g, b in zip(p[::4], p[1::4], p[2::4])]
            data["dim"] = check_drop(luma(decode(output / "original.png", *SIZE)),
                                     luma(decode(output / "changed.png", *SIZE)))
        require(inventory(source) == original and digest(cli) == build, "Input changed")
        samples = native_report["samples"][1:]
        stages = [dict(name=label, seconds=median(row[key] for row in trials))
                  for key, label in [("editSave", "MCP edit + save"), ("reopenInspect", "Reopen + inspect")]]
        stages.append(dict(name="Metal revised PNG", seconds=median(data[k]["seconds"] for k in ("changed","repeat","repeat2"))))
        report = dict(project=name, task="Change 56 to 70 mm" if name == WATCH else "Reduce both daylight lights to 1/8",
                      stages=stages, native=native_report, mcp=trials, renders=data, cliSHA256=build,
                      nativeMedianDraft=median(s["draft"] for s in samples) if all("draft" in s for s in samples) else None,
                      nativeMedianReady=median(s["ready"] for s in samples),
                      checks=["Native undo/redo scene history", "MCP refusal and reopen", "Cache invalidation", "Full reuse"],
                      limitations=["Native Debug panel timings are image availability, not monitor presentation.",
                                   "Release CLI measurements include process startup."])
        report["nativeExact"] = not native_report["pixelFailures"] and "pixelFailure" not in native_report.get("burst", {})
        if not report["nativeExact"]:
            failures[name] = dict(native_report["pixelFailures"])
            if "pixelFailure" in native_report.get("burst", {}):
                failures[name]["burst"] = native_report["burst"]["pixelFailure"]
        write_json(folder / "workflow.json", report)
    require(not failures, f"Native exact pixel replay failed: {failures}")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("cli", type=Path)
    p.add_argument("native", type=Path)
    p.add_argument("out", type=Path)
    args = p.parse_args()
    run(args.cli.resolve(), args.native.resolve(), args.out.resolve())
