"""Replay the transport comparison with held-out neutral Cycles frames."""
import argparse
import json
from pathlib import Path
from shutil import copyfile, copytree

import numpy as np
from challenge_controls import SCENES, render, rms
from challenge_quality import REFERENCE, first_passing, load_frame
from production_cycles import save
from verify import file_hash, require

TRIALS = {
    "Hypercar": {768: (81920, 90112), 1024: (65536, 73728)},
    "Watch": {128: (32768, 40960)},
    "Lounge": {512: (49152, 57344)},
}


# Separate follow-up after the first passing pairs. A fresh 768 pair tests
# the narrow margin on Hypercar without reusing the original sample ranges.
BRACKET = {
    "Hypercar": {640: (98304, 106496), 704: (114688, 122880), 768: (131072, 139264)},
    "Watch": {96: (98304, 106496)},
    "Lounge": {320: (98304, 106496)},
}


def reference(name, source):
    require(file_hash(source / (name + ".json")) == SCENES[name][2], "Unexpected control")
    rows = [load_frame(source, name, "cycles", 1024, seed) for seed in REFERENCE]
    hashes = [r["sha256"] for _, r in rows]
    expected = json.loads((source / "quality.json").read_text())["reference"]
    require(hashes == [r["sha256"] for r in expected], "Reference files changed")
    a, b = [frame for frame, _ in rows]
    ref = (a + b) / 2
    require(0 < rms(a - b) / (2 * rms(ref)) < .05, "Unexpected reference noise")
    return ref, hashes


def score(folder, name, ref, schedule=TRIALS):
    rows = {}
    scale = rms(ref)
    for spp, starts in schedule[name].items():
        pair = []
        previous = None
        for start in starts:
            frame, row = load_frame(folder, name, "macpoly", spp, start)
            require(not np.array_equal(frame, previous), "Duplicate trial")
            row.update(relativeRMS=rms(frame - ref) / scale,
                       meanBias=float(frame.mean() / ref.mean() - 1))
            pair.append(row)
            previous = frame
        rows[spp] = pair
    return dict(trials=rows, firstPass=first_passing(rows, .05))


def sidecar_hash(cli):
    for base in (cli.parent / "Shaders", cli.parent):
        shader = base / "MacPolyPathTracer.metal"
        if shader.is_file():
            return file_hash(shader)
    return None


def run(source, out, name, cli=None, schedule=TRIALS):
    folder = out / name
    ref, hashes = reference(name, source)
    if cli is not None:
        binary = file_hash(cli)
        shader = sidecar_hash(cli)
        folder.mkdir(parents=True, exist_ok=False)
        copytree(source / (name + ".macpoly"), folder / (name + ".macpoly"))
        copyfile(source / (name + ".json"), folder / (name + ".json"))
        for spp, starts in schedule[name].items():
            for start in starts:
                render(name, folder, "macpoly", start, cli, None, spp=spp)
        require(file_hash(cli) == binary and sidecar_hash(cli) == shader,
                "CLI or shader changed during render")
    else:
        prior = json.loads((folder / "report.json").read_text())
        binary = prior["cli"]
        shader = prior["sidecarSHA256"]
    result = dict(cli=binary, sidecarSHA256=shader, referenceSHA256=hashes,
                  **score(folder, name, ref, schedule))
    if cli is not None:
        save(folder / "report.json", result)
    else:
        require(json.loads(json.dumps(result)) == prior, "Changed trial data")
    print(name, result["firstPass"], flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("controls", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--render", type=Path, metavar="CLI", help="Render in fresh scene directories")
    parser.add_argument("--scene", choices=TRIALS, action="append")
    parser.add_argument("--bracket", action="store_true", help="Run the lower-budget follow-up in its own directory")
    args = parser.parse_args()
    for scene in args.scene or TRIALS:
        run(args.controls.resolve() / ("pair-" + scene), args.out.resolve(), scene,
            args.render.resolve() if args.render else None, BRACKET if args.bracket else TRIALS)
