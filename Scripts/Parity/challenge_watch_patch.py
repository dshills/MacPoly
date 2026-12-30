"""Run with Blender Python. Input is the original neutral pair-Watch folder."""
import argparse
import json
from pathlib import Path
import subprocess

import numpy as np
import OpenEXR

from challenge_controls import SCENES, TRIALS, compare
from production_cycles import command, cycles_timing
from production_frames import validate
from studio_compare import read
from verify import file_hash, require

SPP = 2048
RUNS = {"cycles": (7041, 7042), "macpoly": (16384, 24576)}
CROP = (576, 192, 32, 32)


def execute(engine, trial, image, cli, blender, source):
    args = command(engine, SPP, trial, image, cli, blender)
    if engine == "cycles":
        args[args.index("--python")+1] = Path(__file__).with_name("challenge_watch_patch_blender.py")
        args[2:2] = ["--offline-mode", "-t", "2"]
        args.append(source / "Watch.json")
    else:
        args[2] = source / "Watch.macpoly"
        args.extend(["--frame", "0", "--crop", ",".join(map(str, CROP)), "--passes"])
    print("Starting", image.name, flush=True)
    image.with_suffix(".command.json").write_text(json.dumps(list(map(str, args))))
    with image.with_suffix(".log").open("xb") as log:
        if engine == "cycles":
            subprocess.run(args, check=True, timeout=420, stdout=log, stderr=subprocess.STDOUT)
        else:
            with image.with_suffix(".json").open("xb") as receipt:
                subprocess.run(args, check=True, timeout=420, stdout=receipt, stderr=log)


def layers(path, engine):
    image = OpenEXR.File(str(path), separate_channels=True)
    channels = {}
    for index in range(len(image.parts)):
        part = image.channels(index)
        require(channels.keys().isdisjoint(part), "Duplicate EXR channel")
        channels.update(part)

    def rgb(*names):
        keys = [name for name in names if "ViewLayer." + name + ".R" in channels]
        require(len(keys) == 1, f"Missing or ambiguous {names} in {list(channels)}")
        arr = np.stack([channels[f"ViewLayer.{keys[0]}.{ch}"].pixels for ch in "RGB"], axis=-1)
        require(arr.shape == (32, 32, 3) and np.isfinite(arr).all(), f"Invalid {path} {keys}")
        return arr.astype(np.float64)

    combined = rgb("Combined")
    require(np.all(channels["ViewLayer.Combined.A"].pixels == 1), "Not opaque")
    if engine == "cycles":
        color = rgb("GlossCol", "Glossy Color")
        direct = rgb("GlossDir", "Glossy Direct") * color
        indirect = rgb("GlossInd", "Glossy Indirect") * color
    else:
        direct, indirect = rgb("Direct"), rgb("Indirect")
        require(np.max(abs(rgb("Emission"))) < 1e-6, "Unexpected light emission")
    error = float(np.max(abs(combined-direct-indirect)))
    require(np.allclose(combined, direct + indirect, atol=1e-5, rtol=1e-4),
            f"{path.name} direct and indirect fail reconstruction: max absolute error {error}")
    return {"combined": combined, "direct": direct, "indirect": indirect}, error


def verify_trial(engine, trial, image):
    receipt = json.loads(image.with_suffix(".json").read_bytes())
    triangles, document, _ = SCENES["Watch"]
    if engine == "macpoly":
        require(receipt["command"] == "render" and receipt["exitCode"] == 0 and
                len(receipt["outputs"]) == 1 and receipt["outputs"][0]["kind"] == "exr" and
                receipt["documentHash"] == document and receipt["result"]["indirectClamp"] == 10
                and not receipt["warnings"], "Wrong Watch or clamp")
        validate(receipt, image, (32, 32), 128, False, trial, SPP)
    else:
        settings = json.loads(image.with_suffix(".settings.json").read_bytes())
        cycles_timing(receipt, settings, SPP, trial, fixture="Watch.json", triangles=triangles)
        require(json.loads(image.with_suffix(".crop.json").read_bytes()) == [576, 608, 336, 368],
                "Wrong Cycles border")


def registration_layer(path, engine, combined):
    # The 256-sample Metal beauty has enough noise in this region to move
    # the apparent best match one row. Use the actual surface depth there.
    if engine == "macpoly":
        channel = OpenEXR.File(str(path), separate_channels=True).channels()["ViewLayer.Depth.Z"]
        require(np.isfinite(channel.pixels).all(), "Nonfinite depth")
        return channel.pixels.astype(float)
    return combined


def alignment(full, patch):
    # Compare with the low-spp controls at the intended crop and a one-pixel
    # displacement in every direction. Catch flipped Y axes and border rounding.
    x, y, w, h = CROP
    scores = {(dx, dy): float(np.sqrt(np.mean((patch - full[y+dy:y+dy+h, x+dx:x+dx+w])**2)))
              for dx in (-1, 0, 1) for dy in (-1, 0, 1)}
    require(min(scores, key=scores.get) == (0, 0), f"Crop registration failed: {scores}")
    return scores[0, 0]


def metrics(c1, c2, m1, m2, base):
    c, m = (c1+c2)/2, (m1+m2)/2
    gap = float(np.mean((m-c)**2))
    noise = float(np.mean((m1-m2)**2 + (c1-c2)**2)/4)
    return dict(cyclesMean=float(c.mean()), macpolyMean=float(m.mean()), meanDelta=float((m-c).mean()),
                biasVsCyclesCombined=float((m-c).mean()/base),
                splitBiasVsCyclesCombined=[float(pair.mean()/base) for pair in (m1-c1, m2-c2)],
                rms=gap**0.5, estimatedNoiseRMS=noise**0.5, signedExcessMSE=gap-noise)


def run(source, out, cli, blender, check_only):
    controls = compare("Watch", source)
    if not check_only:
        out.mkdir(parents=True, exist_ok=False)
    results = dict(crop=CROP, spp=SPP, controls=controls, trials={}, passes={})
    frames = []
    for engine, trials in RUNS.items():
        anchors = [source / f"{engine}-256-{i}.exr" for i in TRIALS[engine]]
        control = np.mean([registration_layer(p, engine, read(p)[0].astype(float)) for p in anchors], axis=0)
        for trial in trials:
            image = out / f"{engine}-{SPP}-{trial}.exr"
            if not check_only:
                execute(engine, trial, image, cli, blender, source)
            verify_trial(engine, trial, image)
            frame, error = layers(image, engine)
            frames.append(frame)
            aligned = alignment(control, registration_layer(image, engine, frame["combined"]))
            results["trials"][image.stem] = dict(sha256=file_hash(image), maxReconstructionError=error,
                                                 registrationRMS=aligned, layer="Z" if engine == "macpoly" else "RGB")
        require(not np.array_equal(frames[-1]["combined"], frames[-2]["combined"]), "Duplicate trials")
    base = np.mean([f["combined"] for f in frames[:2]])
    require(base > 0, "Dark reference")
    for key in frames[0]:
        results["passes"][key] = metrics(*(frame[key] for frame in frames), base)
    report = json.dumps(results, allow_nan=False, indent=2)
    if check_only:
        saved = json.loads((out / "report.json").read_bytes())
        for key, entry in results["trials"].items():
            require(saved["trials"][key]["sha256"] == entry["sha256"], "EXR changed after capture")
    else:
        (out / "report.json").write_text(report)
    print(report)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--cli", type=Path, default=Path(".build/DerivedData/Build/Products/Release/macpoly"))
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--check-only", action="store_true")
    args = parser.parse_args()
    run(args.source.resolve(), args.out.resolve(), args.cli.resolve(), args.blender, args.check_only)
