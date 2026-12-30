"""Audit adaptive renders against fixed blocks at the same sample addresses."""
import argparse
import json
from pathlib import Path

import numpy as np

from challenge_bounce_regions import BLOCK, masks
from challenge_bounces import SPP, acquire, layers, validate
from challenge_controls import SCENES
from production_cycles import command
from verify import file_hash, require

REGIONS = {"under": ("Hypercar", 274, 390, "Underside"),
           "wall": ("Hypercar", 697, 166, "StudioWall"),
           "ring": ("Watch", 576, 192, "Watch"),
           "corner": ("Lounge", 0, 320, None)}
# Disjoint from the two ranges used to identify the underside discrepancy.
STARTS = (196608, 204800)


def schedule(start):
    return [(SPP, start)] + [(BLOCK, seed) for seed in range(start, start+SPP, BLOCK)]


def identity(cli):
    shader = cli.with_name("MacPolyPathTracer.metal")
    return {"cli": file_hash(cli), "adjacentSource": file_hash(shader) if shader.exists() else None}


def read_trial(controls, out, cli, tag, spp, start, render):
    name, x, y, _ = REGIONS[tag]
    image = out / tag / f"macpoly-{spp}-{start}.exr"
    args = command("macpoly", spp, start, image, cli, None)
    args[2] = controls / ("pair-" + name) / (name + ".macpoly")
    args[args.index("--bounces")+1] = "8"
    args.extend(["--frame", "0", "--crop", f"{x},{y},32,32", "--passes"])
    args = list(map(str, args))
    if render:
        acquire(args, image, "macpoly")
    cmd = image.with_suffix(".command.json")
    receipt = image.with_suffix(".json")
    require(json.loads(cmd.read_bytes()) == args, f"Wrong sample command for {image}")
    record = json.loads(receipt.read_bytes())
    require(record["command"] == "render" and record["exitCode"] == 0 and not record["warnings"]
            and len(record["outputs"]) == 1 and record["outputs"][0]["kind"] == "exr"
            and record["documentHash"] == SCENES[name][1] and record["result"]["indirectClamp"] == 10,
            f"Wrong input or warning for {image}")
    validate(record, image, (32, 32), 128, False, start, spp)
    fields, _ = layers(image, "macpoly")
    return fields, {p.name: file_hash(p) for p in (image, cmd, receipt)}


def measure(adaptive, blocks, mask):
    require(len(blocks) == SPP // BLOCK and mask.any(), "Incomplete fixed control")
    result = {}
    for key, pixels in adaptive.items():
        fixed = np.mean([b[key][mask] for b in blocks], axis=0, dtype=np.float64)
        delta = pixels[mask] - fixed
        mean = float(fixed.mean())
        result[key] = dict(fixedMean=mean, shift=float(delta.mean()),
                           relativeShift=float(delta.mean()/mean) if mean > 0 else None,
                           rms=float(np.sqrt(np.mean(delta*delta))))
    require(result["combined"]["fixedMean"] > 0, "Empty reference")
    return result


def run(controls, out, cli, render):
    target = out / "report.json"
    signature = identity(cli)
    if render:
        out.mkdir(parents=True, exist_ok=False)
    else:
        prior = json.loads(target.read_bytes())
        require(prior["renderer"] == signature, "Changed renderer")
    for name, (_, _, digest) in SCENES.items():
        require(file_hash(controls / ("pair-" + name) / (name + ".json")) == digest,
                f"Changed {name} control")
    regions = masks(controls / "pair-Hypercar/Hypercar.json")
    report = {"renderer": signature, "regions": {}}
    for tag, (_, _, _, region) in REGIONS.items():
        mask = regions[region] if region else np.ones((32, 32), dtype=bool)
        rows = report["regions"][tag] = []
        for start in STARTS:
            frames, files = [], {}
            for n, seed in schedule(start):
                frame, hashes = read_trial(controls, out, cli, tag, n, seed, render)
                frames.append(frame)
                files.update(hashes)
            rows.append(dict(start=start, pixels=int(mask.sum()), sha256=files,
                             layers=measure(frames[0], frames[1:], mask)))
    require(identity(cli) == signature, "Renderer changed during audit")
    if render:
        with target.open("x") as stream:
            json.dump(report, stream, allow_nan=False, indent=2)
    else:
        require(prior == report, "Changed evidence")
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("controls", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--render", action="store_true")
    args = parser.parse_args()
    summary = run(args.controls.resolve(), args.out.resolve(), args.cli.resolve(), args.render)
    for tag, trials in summary["regions"].items():
        for row in trials:
            print(tag, row["start"], row["layers"]["combined"])
