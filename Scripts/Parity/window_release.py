"""Compare public CPU and Metal renders at fixed work and fixed wall time."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
from statistics import fmean, median
import subprocess

from window_gloss_compare import asymmetry_mse, collect, image_error, measure

STARTS = (0, 65536, 131072, 196608)


def validate(report, engine, start, budget, side=48):
    device = report["device"]
    if (report["engine"], report["side"], report["budget"], report["batch"]) != (engine, side, budget, 16):
        raise ValueError("Unexpected engine, dimensions, budget or block size")
    if not device or (device == "CPU") != (engine == "cpu"):
        raise ValueError("Wrong device")
    rows = report["rows"]
    if len(rows) != (1 if budget else 3):
        raise ValueError("Missing render")
    for i, row in enumerate(rows):
        if row["start"] != start + i * 64:
            raise ValueError("Unexpected first sample")
        samples = row["samples"]
        if type(samples) is not int or not 16 <= samples <= 65536 or samples % 16:
            raise ValueError("Invalid sample count")
        elapsed, preparation, end = row["elapsed"], row["preparation"], row["next"]
        if not (0 <= preparation <= elapsed and elapsed > 0 and math.isfinite(end)):
            raise ValueError("Invalid time")
        if budget:
            if not elapsed <= budget < end:
                raise ValueError("Incomplete deadline check")
        elif samples != 64 or elapsed != end:
            raise ValueError("Incorrect fixed work")
        rgb = row["rgb"]
        if (len(rgb) != side * side * 3 or not all(type(x) in (int, float)
                                                  and math.isfinite(x) and x >= 0 for x in rgb)):
            raise ValueError("Invalid linear RGB")
        if side == 48:
            light, _ = measure(dict(pixels=gray(rgb)))
        else:
            light = fmean(rgb)
        if abs(light - 0.00664636) > 0.00030:
            raise ValueError(f"Window energy changed: {light}")
    return rows


def gray(rgb):
    return [(r + g + b) / 3 for r, g, b in zip(rgb[::3], rgb[1::3], rgb[2::3])]


def numbers(row, target):
    image = gray(row["rgb"])
    light, grain = measure(dict(pixels=image))
    return dict(start=row["start"], spp=row["samples"], elapsed=row["elapsed"],
                preparation=row["preparation"], light=light, grain=grain,
                asymmetry=math.sqrt(asymmetry_mse(image)),
                relativeRMSE=image_error(image, target)["relativeRMSE"])


def compare_fixed(old, new):
    if len(old) != len(new) or any(a["start"] != b["start"] or a["samples"] != b["samples"]
                                  or a["rgb"] != b["rgb"] for a, b in zip(old, new)):
        raise ValueError("A matched sample range or RGB channel changed")
    return median(row["elapsed"] for row in old) / median(row["elapsed"] for row in new)


def render(exe, engine, side, start, budget, path):
    env = {k: os.environ[k] for k in ("PATH", "HOME", "TMPDIR") if k in os.environ}
    with path.with_suffix(".log").open("x") as log:
        subprocess.run([exe.resolve(), engine, str(side), str(budget), str(start), path.resolve()],
                       env=env, check=True, stdout=log, stderr=subprocess.STDOUT, timeout=180)
    report = json.loads(path.read_text())
    return report["device"], validate(report, engine, start, budget, side)


def large_frames(binary, previous, debug, out):
    """Repeated full frames with alternating order, kept separate from the 48-pixel reference."""
    variants = {"debugMetal": (debug, "metal"), "releaseMetal": (binary, "metal"),
                "releaseCPU": (binary, "cpu"), "previousCPU": (previous, "cpu")}
    out.mkdir(parents=True, exist_ok=False)
    elapsed = {key: [] for key in variants}
    ratios, devices = [], set()
    for i, start in enumerate(STARTS):
        block = {}
        for key in (list(variants) if i % 2 == 0 else reversed(variants)):
            exe, engine = variants[key]
            device, rows = render(exe, engine, 256, start, 0, out / f"{key}-{start}.json")
            if engine == "metal":
                devices.add(device)
            block[key] = rows
            elapsed[key].extend(r["elapsed"] for r in rows)
        if len(devices) != 1:
            raise ValueError("GPU changed between captures")
        ratios.append(compare_fixed(block["previousCPU"], block["releaseCPU"]))
        compare_fixed(block["debugMetal"], block["releaseMetal"])
    summary = {k: [min(v), median(v), max(v)] for k, v in elapsed.items()}
    result = dict(device=devices.pop(), elapsed=elapsed, summary=summary, ratios=ratios)
    (out / "summary.json").write_text(json.dumps(result, indent=2, allow_nan=False) + "\n")
    return result


def run(binary, reference, out, baseline=None, seconds=2, debug_metal=None, previous_metal=None):
    if previous_metal and (baseline or debug_metal):
        raise ValueError("Use separate runs for paired Metal and CPU comparisons")
    if debug_metal and not baseline:
        raise ValueError("The 256-pixel comparison requires a CPU baseline")
    if not 0 < seconds <= 10:
        raise ValueError("Choose a positive deadline up to 10 seconds")
    ref = json.loads(reference.read_text())
    trials = collect(ref, "holdout")
    target = list(map(fmean, zip(*(row.pixels for row in trials.values()))))
    out.mkdir(parents=True, exist_ok=False)

    def identity(path):
        with path.open("rb") as handle:
            digest = hashlib.sha256()
            for block in iter(lambda: handle.read(1024 * 1024), b""):
                digest.update(block)
        return digest.hexdigest()

    binaries = {"current": identity(binary)}
    if previous_metal:
        for path in (binary, previous_metal):
            if path.resolve().with_name("MacPolyPathTracer.metal").exists():
                raise ValueError("Remove the shader override from the benchmark directory")
        binaries["previousMetal"] = identity(previous_metal)
        if binaries["previousMetal"] == binaries["current"]:
            raise ValueError("Identical comparison binaries")
    if baseline:
        binaries["previous"] = identity(baseline)
        if binaries["previous"] == binaries["current"]:
            raise ValueError("Identical comparison binaries")
    if debug_metal:
        binaries["debugMetal"] = identity(debug_metal)
        if binaries["debugMetal"] == binaries["current"]:
            raise ValueError("Identical GPU comparison binaries")
    engines = ["previousMetal", "metal"] if previous_metal else ["cpu", "metal"] + (["old"] if baseline else [])
    devices, seen = {}, {k: set() for k in engines}
    fixed, timed = ({k: [] for k in engines} for _ in range(2))
    ratios = []

    def capture(key, start, budget):
        name = f"{key}-{'deadline' if budget else 'fixed'}-{start}"
        path = out / (name + ".json")
        engine = "metal" if key in ("metal", "previousMetal") else "cpu"
        exe = {"old": baseline, "previousMetal": previous_metal}.get(key, binary)
        device, rows = render(exe, engine, 48, start, budget, path)
        if devices.setdefault(key, device) != device:
            raise ValueError("Device changed between trials")
        if not budget:
            for row in rows:
                image = tuple(row["rgb"])
                if image in seen[key]:
                    raise ValueError("Repeated fixed-work image")
                seen[key].add(image)
        return rows

    for i, start in enumerate(STARTS):
        order = engines if i % 2 == 0 else engines[::-1]
        results = {k: capture(k, start, 0) for k in order}
        if previous_metal:
            if devices["previousMetal"] != devices["metal"]:
                raise ValueError("Different GPUs in paired comparison")
            ratios.append(compare_fixed(results["previousMetal"], results["metal"]))
        if baseline:
            ratios.append(compare_fixed(results["old"], results["cpu"]))
        for k in order:
            fixed[k].extend(numbers(row, target) for row in results[k])
            row, = capture(k, start, seconds)
            timed[k].append(numbers(row, target))
        print(start, {k: timed[k][-1]["spp"] for k in engines}, flush=True)

    if previous_metal and (identity(previous_metal) != binaries["previousMetal"] or identity(binary) != binaries["current"]):
        raise ValueError("Benchmark binary changed during the trial")
    summary = {}
    for k in engines:
        summary[k] = dict(device=devices[k], seconds64=median(r["elapsed"] for r in fixed[k]),
                          deadline={field: median(r[field] for r in timed[k])
                                    for field in ("spp", "grain", "light", "relativeRMSE", "asymmetry")})
    if ratios:
        summary["pairedSpeedup"] = median(ratios)
    results = dict(seconds=seconds, blender=ref["blender"], build=ref["build"], binaries=binaries,
                   summary=summary, ratios=ratios, fixed=fixed, timed=timed)
    if debug_metal:
        results["large"] = large_frames(binary, baseline, debug_metal, out / "large")
        if results["large"]["device"] != devices["metal"]:
            raise ValueError("GPU changed between image sizes")
    (out/"report.json").write_text(json.dumps(results, indent=2, allow_nan=False)+"\n")
    print(summary)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("binary", "reference", "out"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--baseline", type=Path)
    parser.add_argument("--previous-metal", type=Path, help="Pair two Release Metal builds at matched work and time")
    parser.add_argument("--debug-metal", type=Path, help="Also compare all four 256-pixel variants")
    parser.add_argument("--seconds", type=float, default=2)
    run(**vars(parser.parse_args()))
