"""Verify Solstice Cycles captures and stage a separate reference using predeclared same-seed replays.

Run with Blender's bundled Python. Inputs are read-only. No renderer runs here.
"""
import argparse
import json
import math
from pathlib import Path
from shutil import copyfile
import sys
from tempfile import TemporaryDirectory

import numpy as np
import OpenEXR

import studio_batches as ref
from studio_report import verify_reference
from verify import file_hash, require

PAIRS, FIRST, CONTROL = 32, 10, 1453
FLAG, AGREEMENT, CONVERGENCE = .03, 1e-5, .005
DRIVER = Path(__file__).with_name("studio_reference.py")
BLENDER = Path("/Applications/Blender.app/Contents/MacOS/Blender")


def relative(reference, frame):
    """Linear RGB RMS normalized by the first argument, including every pixel."""
    energy = np.sum(reference**2)
    require(energy > 0, "Empty reference")
    return float(np.sqrt(np.sum((frame-reference)**2)/energy))


def load(folder, seed, inputs, device):
    stem = folder / f"cycles-{ref.BATCH}-{seed}"
    image, report, receipt = (stem.with_suffix(ext) for ext in (".exr", ".json", ".receipt"))
    require(all(p.is_file() and not p.is_symlink() for p in (image, report, receipt)), f"Incomplete batch {stem}")
    record = dict(inputs=inputs, seed=seed, image=file_hash(image), report=file_hash(report))
    require(json.loads(receipt.read_bytes()) == record, f"Receipt mismatch {stem}")
    info = json.loads(report.read_bytes())
    expected = dict(fixture="Solstice.json", engine="cycles", version=ref.PINNED, triangles=24836,
                    device=device, seed=seed, samples=ref.BATCH, width=ref.SHAPE[1], height=ref.SHAPE[0])
    require(expected.items() <= info.items() and type(info["seconds"]) in (int, float)
            and math.isfinite(info["seconds"]) and info["seconds"] > 0, f"Invalid batch report {stem}")
    with OpenEXR.File(str(image)) as exr:
        header = exr.header()
        bounds = ((0, 0), (ref.SHAPE[1]-1, ref.SHAPE[0]-1))
        require(len(exr.parts) == 1 and set(exr.channels()) == {"RGBA"} and
                all(np.array_equal(header[k], bounds) for k in ("dataWindow", "displayWindow")) and
                header.get("Software") == f"Blender {ref.PINNED}" and
                header.get("cycles.ViewLayer.samples") == str(ref.BATCH), f"Unexpected EXR {image}")
        rgba = exr.channels()["RGBA"].pixels
        require(rgba.shape == (*ref.SHAPE[:2], 4) and rgba.dtype == np.float32 and
                np.isfinite(rgba).all() and (rgba[..., 3] == 1).all(), f"Invalid studio frame {image}")
        rgb = rgba[..., :3].astype(np.float64)
    return rgb, dict(image=record["image"], report=record["report"], receipt=file_hash(receipt))


def audit(studio, replay_a, replay_b, output, blender=BLENDER):
    folders = dict(original=studio.resolve(), replayA=replay_a.resolve(), replayB=replay_b.resolve())
    require(len(set(folders.values())) == 3, "Use distinct capture folders")
    require(not output.exists() and not output.is_symlink() and
            all(folder not in output.resolve().parents for folder in folders.values()), "Choose a fresh separate output")
    inputs = dict(blender=ref.REFERENCES[ref.PINNED][1], driver=file_hash(DRIVER), studio=file_hash(studio/"Solstice.json"),
                  batch=ref.BATCH, roots=list(ref.ROOTS), seedStep=2)
    require(file_hash(blender) == inputs["blender"] and
            json.loads((studio/"reference-inputs.json").read_bytes()) == inputs, "Unpinned Blender or inputs")
    require(all(file_hash(p/"Solstice.json") == inputs["studio"] for p in folders.values()), "Changed Solstice fixture")
    schedule = [seed for pair in ref.seeds(PAIRS) for seed in pair]
    device = json.loads((studio/f"cycles-{ref.BATCH}-{schedule[0]}.json").read_bytes())["device"]
    require(isinstance(device, list) and len(device) == 1 and isinstance(device[0], str) and device[0],
            "Expected a single Cycles device")
    anchor = sum(load(studio, seed, inputs, device)[0] for seed in schedule[:FIRST])/FIRST
    sums = np.zeros((2, *ref.SHAPE), np.float64)
    decisions = []
    for i, seed in enumerate(schedule):
        rgb, hashes = load(studio, seed, inputs, device)
        sums[i % 2] += rgb
        error = relative(anchor, rgb)
        decisions.append(dict(seed=seed, original=hashes, relativeToFirstTen=error,
                              flagged=error > FLAG, selected="original"))
    require(len({e["original"]["image"] for e in decisions}) == len(schedule), "Repeated original capture")
    original = relative(*sums)
    print(f"Original A/B relative RMS {original:.10g}", file=sys.stderr, flush=True)

    # Complete the original scan before considering any replacement. No retries
    # are chosen by their closeness to the mean or to another renderer.
    for entry in decisions:
        seed = entry["seed"]
        if seed == CONTROL or entry["flagged"]:
            source, hashes = load(studio, seed, inputs, device)
            require(hashes == entry["original"], f"Changed original {seed}")
            a, entry["replayA"] = load(replay_a, seed, inputs, device)
            require(entry["replayA"]["image"] != hashes["image"], f"Copied original {seed}")
            entry["originalToA"] = relative(source, a)
            if seed == CONTROL:
                require(not entry["flagged"] and entry["originalToA"] <= AGREEMENT, "Control failed")
                continue
            b, entry["replayB"] = load(replay_b, seed, inputs, device)
            require(len({entry[k]["image"] for k in folders}) == 3, f"Repeated capture {seed}")
            entry.update(originalToB=relative(source, b), replayAToB=relative(a, b))
            require(entry["originalToA"] > FLAG and entry["originalToB"] > FLAG and
                    entry["replayAToB"] <= AGREEMENT, f"Replay rule failed for seed {seed}")
            entry["selected"] = "replayA"

    # Copy entire captures, then sum in canonical order so verify_reference
    # can reproduce the exact float64 reduction and float32 mean images.
    with TemporaryDirectory(dir=output.parent, prefix=".solstice-") as tmp:
        stage = Path(tmp)/"verified"
        stage.mkdir()
        copyfile(studio/"Solstice.json", stage/"Solstice.json")
        copyfile(studio/"reference-inputs.json", stage/"reference-inputs.json")
        sums.fill(0)
        records = []
        for i, entry in enumerate(decisions):
            seed, selected = entry["seed"], entry["selected"]
            stem = f"cycles-{ref.BATCH}-{seed}"
            for suffix, key in ((".exr", "image"), (".json", "report"), (".receipt", "receipt")):
                dest = stage/(stem+suffix)
                copyfile(folders[selected]/dest.name, dest)
                require(file_hash(dest) == entry[selected][key], f"Changed file {dest.name}")
            records.append(json.loads((stage/(stem+".receipt")).read_bytes()))
            sums[i % 2] += ref.check_image(stage/(stem+".exr"))
        corrected = relative(*sums)
        require(corrected <= CONVERGENCE, f"Corrected reference did not converge: {corrected}")
        sums /= PAIRS
        total = PAIRS * ref.BATCH
        images = {}
        for name, rgb in zip(("A", "B", "mean"), (*sums, sums.mean(axis=0))):
            target = stage/f"reference-{total}-{name}.exr"
            images[target.name] = ref.emit(target, rgb)
        manifest = stage/f"reference-{total}.json"
        ref.frozen_json(manifest, dict(sppPerReference=total, relativeRMSE=corrected, converged=True,
                                      images=images, records=records))
        verify_reference(stage, PAIRS)
        evidence = dict(inputs=inputs, device=device, control=CONTROL, first=schedule[:FIRST],
                        flagAbove=FLAG, agreementLimit=AGREEMENT, convergenceLimit=CONVERGENCE,
                        originalRelativeRMSE=original, correctedRelativeRMSE=corrected, decisions=decisions,
                        inputSHA256=file_hash(stage/"reference-inputs.json"), manifestSHA256=file_hash(manifest),
                        images=images)
        ref.frozen_json(stage/"replay-audit.json", evidence)
        require(not output.exists() and not output.is_symlink(), "Output appeared during verification")
        stage.rename(output)
    return evidence


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("studio", "replayA", "replayB", "output"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--blender", type=Path, default=BLENDER)
    args = parser.parse_args()
    result = audit(args.studio, args.replayA, args.replayB, args.output, args.blender)
    print(json.dumps(dict(replaced=[d["seed"] for d in result["decisions"] if d["flagged"]],
                          correctedRelativeRMSE=result["correctedRelativeRMSE"])))
