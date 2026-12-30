"""Measure depth truncation on the neutral production controls with Blender Python."""
import argparse
import json
from pathlib import Path
import subprocess

from challenge_controls import SCENES
from challenge_watch_patch import layers
from production_cycles import command, save, cycles_timing
from production_frames import validate
from verify import file_hash, require

# Top-left film coordinates. Same sample addresses at each depth within a trial.
PATCHES = {"front": ("Hypercar", 274, 390), "wall": ("Hypercar", 697, 166),
           "ring": ("Watch", 576, 192)}
DEPTHS = (0, 1, 2, 3, 7)
SEEDS = {"cycles": (7511, 7512), "macpoly": (147456, 155648)}
SPP = 1024


def arguments(engine, depth, seed, image, cli, blender, source, patch):
    name, x, y = PATCHES[patch]
    args = command(engine, SPP, seed, image, cli, blender)
    if engine == "cycles":
        args[args.index("--python")+1] = Path(__file__).with_name("challenge_watch_patch_blender.py")
        args[2:2] = ["--offline-mode", "-t", "2"]
        args.extend([source / (name + ".json"), str(x), str(y), str(depth)])
    else:
        args[2] = source / (name + ".macpoly")
        args[args.index("--bounces")+1] = str(depth+1)
        args.extend(["--frame", "0", "--crop", f"{x},{y},32,32", "--passes"])
    return list(map(str, args))


def acquire(args, image, engine):
    print("Starting", image.parent.name, image.name, flush=True)
    image.parent.mkdir(parents=True, exist_ok=True)
    require(not any(image.parent.glob(image.stem + ".*")), "Existing trial")
    save(image.with_suffix(".command.json"), args)
    with image.with_suffix(".log").open("xb") as log:
        if engine == "cycles":
            subprocess.run(args, check=True, timeout=420, stdout=log, stderr=subprocess.STDOUT)
        else:
            with image.with_suffix(".json").open("xb") as receipt:
                subprocess.run(args, check=True, timeout=420, stdout=receipt, stderr=log)


def inspect(image, engine, depth, seed, patch):
    name, x, y = PATCHES[patch]
    triangles, document, _ = SCENES[name]
    receipt = json.loads(image.with_suffix(".json").read_bytes())
    if engine == "cycles":
        settings = json.loads(image.with_suffix(".settings.json").read_bytes())
        cycles_timing(receipt, settings, SPP, seed, fixture=name + ".json", triangles=triangles,
                      bounces=depth)
        require(json.loads(image.with_suffix(".crop.json").read_bytes()) ==
                [x, x+32, 528-y, 560-y], "Wrong crop")
    else:
        require(receipt["documentHash"] == document and not receipt["warnings"] and
                receipt["result"]["indirectClamp"] == 10 and receipt["exitCode"] == 0, "Wrong input")
        validate(receipt, image, (32, 32), 128, False, seed, SPP)
    fields, error = layers(image, engine)
    return dict(sha256=file_hash(image), reconstruction=error,
                **{key: float(value.mean()) for key, value in fields.items()})


def run(controls, out, cli, blender, render, unfiltered=False):
    target = out / "report.json"
    if render:
        out.mkdir(parents=True, exist_ok=False)
        identity = file_hash(cli)
    else:
        prior = json.loads(target.read_bytes())
        identity = prior["cli"]
    report = dict(cli=identity, patches={})
    for patch, (name, _, _) in PATCHES.items():
        source = controls / ("pair-" + name)
        require(file_hash(source / (name + ".json")) == SCENES[name][2], "Changed control")
        rows = report["patches"][patch] = {}
        for depth in ((1, 7) if unfiltered else DEPTHS):
            pair = rows[str(depth)] = {}
            engines = ("cycles",) if unfiltered else tuple(SEEDS)
            for engine in engines:
                seeds = SEEDS[engine]
                trials = pair[engine] = []
                for seed in seeds:
                    image = out / f"{patch}-{depth}" / f"{engine}-{SPP}-{seed}.exr"
                    args = arguments(engine, depth, seed, image, cli, blender, source, patch)
                    if unfiltered:
                        args.append("unfiltered")
                    if render:
                        acquire(args, image, engine)
                    require(args == json.loads(image.with_suffix(".command.json").read_bytes()),
                            "Changed trial settings")
                    if unfiltered:
                        require(json.loads(image.with_suffix(".gloss.json").read_bytes()) == [1, 0],
                                "Unexpected glossy filter")
                    trials.append(inspect(image, engine, depth, seed, patch))
                require(trials[0]["sha256"] != trials[1]["sha256"], "Duplicate trial")
            print(patch, depth, *[[round(t["combined"], 7) for t in pair[e]] for e in engines], flush=True)
    if render:
        require(file_hash(cli) == identity, "CLI changed")
        save(target, report)
    else:
        require(report == prior, "Changed trial data")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("controls", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--cli", type=Path, required=True)
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--render", action="store_true")
    parser.add_argument("--unfiltered", action="store_true",
                        help="Repeat Cycles at depths 1 and 7 with Filter Glossy off")
    args = parser.parse_args()
    run(args.controls.resolve(), args.out.resolve(), args.cli.resolve(), args.blender, args.render, args.unfiltered)
