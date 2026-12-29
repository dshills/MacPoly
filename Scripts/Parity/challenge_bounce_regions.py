"""Compare like surface interiors and audit early stopping on the front crop."""
import argparse
import json
from pathlib import Path

import numpy as np

from challenge_bounces import PATCHES, SEEDS, SPP, acquire, arguments, layers, validate
from challenge_car_convergence import classify
from challenge_controls import SCENES
from verify import file_hash, require

BLOCK = 256
SURFACES = {"front": {"ApexV12Hypercar": 426, "Underside": 457},
            "wall": {"StudioWall": 744}, "ring": {"Watch": 1024}}


def masks(control):
    names, owner, _, interior = classify(json.loads(control.read_bytes()))
    result = {}
    for tag, surfaces in SURFACES.items():
        _, x, y = PATCHES[tag]
        for name, count in surfaces.items():
            if tag == "ring":
                mask = np.ones((32, 32), dtype=bool)
            else:
                mask = (interior & (owner == names.index(name)))[y:y+32, x:x+32]
            require(mask.sum() == count, f"Changed projected region {name}")
            result[name] = mask
    return result


def read_pair(root, patch, depth, engine):
    rows = json.loads((root / "report.json").read_bytes())["patches"][patch][str(depth)][engine]
    files = [root / f"{patch}-{depth}" / f"{engine}-{SPP}-{s}.exr" for s in SEEDS[engine]]
    require([file_hash(f) for f in files] == [r["sha256"] for r in rows], "Changed input EXR")
    return [layers(f, engine)[0]["combined"] for f in files]


def fixed_pair(source, folder, cli, render):
    for start in SEEDS["macpoly"]:
        blocks = []
        for seed in range(start, start+SPP, BLOCK):
            path = folder / f"macpoly-{BLOCK}-{seed}.exr"
            args = arguments("macpoly", 7, seed, path, cli, None, source, "front")
            args[args.index("--spp")+1] = str(BLOCK)
            if render:
                acquire(args, path, "macpoly")
            require(json.loads(path.with_suffix(".command.json").read_bytes()) == args, "Block command changed")
            receipt = json.loads(path.with_suffix(".json").read_bytes())
            require(receipt["documentHash"] == SCENES["Hypercar"][1] and not receipt["warnings"]
                    and receipt["result"]["indirectClamp"] == 10, "Unexpected block")
            validate(receipt, path, (32, 32), 128, False, seed, BLOCK)
            blocks.append(layers(path, "macpoly")[0]["combined"])
        yield np.mean(blocks, axis=0)


def measure(source, baseline, off, folder, cli, render):
    control = source / "Hypercar.json"
    require(file_hash(control) == SCENES["Hypercar"][2], "Changed Hypercar")
    identity = json.loads((baseline / "report.json").read_bytes())["cli"]
    if render:
        require(file_hash(cli) == identity, "Use the same CLI as the depth sweep")
    regions = masks(control)
    fixed = list(fixed_pair(source, folder, cli, render))
    if render:
        require(file_hash(cli) == identity, "CLI changed")
    results = {}
    for patch, surfaces in SURFACES.items():
        for depth in (0, 1, 7):
            frames = {e: read_pair(baseline, patch, depth, e) for e in SEEDS}
            if depth:
                frames["unfiltered"] = read_pair(off, patch, depth, "cycles")
            if patch == "front" and depth == 7:
                frames["fixed"] = fixed
            for name in surfaces:
                result = {e: [float(frame[regions[name]].mean()) for frame in pair]
                          for e, pair in frames.items()}
                results.setdefault(name, {})[str(depth)] = result
    return results


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("source", "baseline", "off", "blocks"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--render", action="store_true")
    args = parser.parse_args()
    results = measure(args.source.resolve(), args.baseline.resolve(), args.off.resolve(),
                      args.blocks.resolve(), args.cli.resolve(), args.render)
    print(json.dumps(results, indent=2, allow_nan=False))
