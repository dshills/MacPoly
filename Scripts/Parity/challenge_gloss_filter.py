"""Isolate the effect of Cycles Filter Glossy on full-frame cross-renderer error."""
import argparse
import json
from pathlib import Path
import numpy as np

from challenge_bounces import acquire
from challenge_controls import SCENES, rms
from challenge_quality import load_frame, REFERENCE
from challenge_transport import TRIALS, reference
from production_cycles import command, save
from verify import require


def compare(trials, refs):
    a, b = trials
    c, d = refs
    require(not np.array_equal(a, b) and not np.array_equal(c, d), "Duplicate render pair")
    ref = (c+d)/2
    scale = rms(ref)
    require(scale > 0 and rms(c-d)/(2*scale) < .05, "Noisy reference")
    # The signed cross product removes independent noise power in expectation.
    repeat = ((a-c)*(b-d)+(a-d)*(b-c))/2
    return dict(relativeRMS=[rms(v-ref)/scale for v in trials],
                bias=[float(v.mean()/ref.mean()-1) for v in trials],
                signedRepeatMSE=float(repeat.mean()),
                referenceNoise=rms(c-d)/(2*scale))


def measure(name, controls, delivery, out, blender, render):
    source = controls / ("pair-" + name)
    folder = out / name
    target = folder / "report.json"
    _, ref_hashes = reference(name, source)
    original, raw, records = [], [], []
    for seed in REFERENCE:
        image = folder / f"cycles-1024-{seed}.exr"
        args = command("cycles", 1024, seed, image, None, blender)
        args[args.index("--python")+1] = Path(__file__).with_name("challenge_watch_patch_blender.py")
        args[2:2] = ["--offline-mode", "-t", "2"]
        args.extend([source / (name + ".json"), "full", "unfiltered"])
        args = list(map(str, args))
        if render:
            acquire(args, image, "cycles")
        require(json.loads(image.with_suffix(".command.json").read_bytes()) == args, "Changed command")
        require(json.loads(image.with_suffix(".gloss.json").read_bytes()) == [1, 0], "Changed filter")
        a, _ = load_frame(source, name, "cycles", 1024, seed)
        b, row = load_frame(folder, name, "cycles", 1024, seed)
        require(not np.array_equal(a, b), "Filter comparison has no effect")
        original.append(a)
        raw.append(b)
        records.append(row)
    candidate = delivery / name
    receipt = json.loads((candidate / "report.json").read_bytes())
    require(receipt["referenceSHA256"] == ref_hashes, "Different primary reference")
    report = dict(defaultSHA256=ref_hashes, unfiltered=records, trials={})
    for spp, starts in TRIALS[name].items():
        trials, hashes = [], []
        for start in starts:
            frame, row = load_frame(candidate, name, "macpoly", spp, start)
            hashes.append(row["sha256"])
            trials.append(frame)
        require(hashes == [r["sha256"] for r in receipt["trials"][str(spp)]], "Changed candidate")
        report["trials"][str(spp)] = dict(candidateSHA256=hashes, default=compare(trials, original),
                                         unfiltered=compare(trials, raw))
    if render:
        save(target, report)
    else:
        require(json.loads(target.read_bytes()) == report, "Changed measurements")
    print(name, report["trials"], flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("controls", type=Path)
    parser.add_argument("delivery", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--scene", choices=SCENES, action="append")
    parser.add_argument("--render", action="store_true")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    for name in args.scene or TRIALS:
        measure(name, args.controls.resolve(), args.delivery.resolve(), args.out.resolve(),
                args.blender, args.render)
