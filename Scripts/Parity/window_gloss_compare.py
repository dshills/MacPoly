"""Compare glossy-window energy, local grain and linear mean-frame errors at matched sample counts."""
import argparse
import json
import math
from pathlib import Path
from statistics import fmean, median, stdev
from typing import NamedTuple


class Trial(NamedTuple):
    light: float
    grain: float
    pixels: tuple


def measure(row):
    values = row["pixels"]
    if (not isinstance(values, list) or len(values) != 48 * 48
            or not all(type(v) in (int, float) and math.isfinite(v) and v >= 0 for v in values)):
        raise ValueError("Expected 48 × 48 finite linear pixel averages")
    grain = math.sqrt(fmean((v - values[i - 1]) ** 2 for i, v in enumerate(values) if i % 48) / 2)
    light = fmean(values)
    if light <= .001 or not math.isfinite(light) or not math.isfinite(grain) or grain == 0:
        raise ValueError("Empty or constant render")
    return light, grain


def collect(report, renderer):
    common = dict(sky=204 / 512, side=48, maxBounces=4)
    is_cycles = renderer in ("cycles", "holdout")
    if is_cycles:
        common.update(device="CPU", filter="BLACKMAN_HARRIS", width=1.5, denoise=False, adaptive=False)
        if renderer == "holdout":
            keys = {(0, 8192, seed) for seed in range(100, 124)}
        else:
            keys = {(g, spp, seed) for g in (0, 1) for spp in (64, 768) for seed in range(3)}
    else:
        if renderer == "cpu":
            common.update(device="MacPoly CPU", calibrated=True, denoise=False, adaptive=False)
            aimed = report.get("windowProposal", False)  # Older captures used only visible normals.
            if type(aimed) is not bool:
                raise ValueError("Invalid CPU window proposal flag")
            modes = ((aimed, 64), (aimed, 768))
        else:
            common.update(block=16)
            modes = ((False, 64), (True, 64), (True, 768))
        keys = {(aimed, spp, (0 if spp == 64 else 192) + i * spp)
                for aimed, spp in modes for i in range(3)}
    if any(report[name] != value for name, value in common.items()):
        raise ValueError("Mismatched camera, sampling or lighting settings")
    result = {}
    seen = set()
    for row in report["rows"]:
        if is_cycles:
            if row["side"] != 48:
                raise ValueError("Wrong reference dimensions")
            key = row["glossy"], row["spp"], row["seed"]
        else:
            if type(row["aimed"]) is not bool:
                raise ValueError("Invalid window sampling flag")
            key = row["aimed"], row["spp"], row["start"]
        if key not in keys:
            raise ValueError(f"Duplicate or unexpected trial {key}")
        keys.remove(key)
        light, grain = measure(row)
        capture = tuple(row["pixels"])
        if is_cycles:
            # bpy image.pixels starts at the bottom, both native tracers at the top.
            capture = tuple(v for y in reversed(range(48)) for v in capture[y * 48:(y + 1) * 48])
        result[key] = Trial(light, grain, capture)
        if capture in seen:
            raise ValueError(f"Repeated pixel capture for trial {key}")
        seen.add(capture)
    if keys:
        raise ValueError(f"Missing trials {keys}")
    return result


def image_error(frame, reference):
    mse = fmean((x - y) ** 2 for x, y in zip(frame, reference))
    return dict(rmse=math.sqrt(mse), relativeRMSE=math.sqrt(mse / fmean(y * y for y in reference)))


def asymmetry_mse(frame):
    """Energy outside the square room's reflection and quarter-turn symmetries."""
    groups = {}
    for i, value in enumerate(frame):
        y, x = divmod(i, 48)
        a, b = min(x, 47 - x), min(y, 47 - y)
        groups.setdefault((min(a, b), max(a, b)), []).append(value)
    total = 0.0
    for values in groups.values():
        mean = fmean(values)
        total += math.fsum((v - mean) ** 2 for v in values)
    return total / len(frame)


def split_error(first, last):
    """Disjoint residual frames. Keep signed cross-products even when noise dominates."""
    # Half-sum MSE = half-difference MSE + mean product. Independent
    # zero-mean noise cancels in expectation in the product, not the squares.
    product = fmean(x * y for x, y in zip(first, last))
    offset = fmean(first) * fmean(last)
    return dict(pairMeanMSE=fmean(((x + y) / 2) ** 2 for x, y in zip(first, last)),
                halfDifferenceMSE=fmean(((x - y) / 2) ** 2 for x, y in zip(first, last)),
                crossMSE=product, offsetProduct=offset, centeredCrossMSE=product - offset)


def holdout_results(holdout, cycles, metal, native):
    fresh = collect(holdout, "holdout")
    if {t.pixels for t in fresh.values()} & {t.pixels for t in cycles.values()}:
        raise ValueError("Holdout reuses a paired Cycles frame")
    trials = [fresh[key] for key in sorted(fresh)]

    def average(group):
        return list(map(fmean, zip(*(t.pixels for t in group))))

    target = average(trials)
    # Split even and odd seeds before estimating the repeatable component.
    halves = [average(trials[i::2]) for i in range(2)]
    light = fmean(target)
    levels = [t.light for t in trials]
    scatter = fmean((x - y) ** 2 for t in trials for x, y in zip(t.pixels, target))
    result = dict(samplesPerPixel=sum(key[1] for key in fresh), mean=light,
                  seedMeanRange=[min(levels), max(levels)], meanSE=stdev(levels) / math.sqrt(len(trials)),
                  pixelRMSSE=math.sqrt(scatter / (len(trials) - 1)),
                  asymmetryRMS=math.sqrt(asymmetry_mse(target)))

    def diagnose(rows, mode):
        group = [rows[key] for key in sorted(rows) if key[:2] == (mode, 768)]
        frame = average(group)
        differences = [t.light - light for t in group]
        # Native adjacent trials share part of a 256-sample digital shift.
        # Use only the separated first and last trials for this cross-check.
        residuals = [[x - y for x, y in zip(t.pixels, half)]
                     for t, half in zip((group[0], group[-1]), halves)]
        residual = [x - y for x, y in zip(frame, target)]
        return dict(**image_error(frame, target), mean=fmean(frame),
                    asymmetryRMS=math.sqrt(asymmetry_mse(frame)),
                    asymmetricResidualMSE=asymmetry_mse(residual),
                    relativeMeanDifference=fmean(differences) / light,
                    trialMeanDifferences=differences, split=split_error(*residuals))

    # The original unfiltered Cycles trials serve as a same-engine control.
    result.update(cycles768=diagnose(cycles, 0), metal768=diagnose(metal, True))
    if native:
        result["cpu768"] = diagnose(native, next(iter(native))[0])
    return result


def compare(reference, candidate, cpu=None, holdout=None):
    cycles = collect(reference, "cycles")
    metal = collect(candidate, "metal")
    native = collect(cpu, "cpu") if cpu is not None else {}
    frames, scatter = {}, {}

    def summary(name, rows, mode, spp):
        samples = [m for (flag, count, _), m in rows.items() if flag == mode and count == spp]
        stack = [s.pixels for s in samples]
        frame = frames[name] = list(map(fmean, zip(*stack)))
        # RMS distance of a trial from its own renderer's per-pixel mean.
        scatter[name] = math.sqrt(fmean((x - y) ** 2 for trial in stack for x, y in zip(trial, frame)))
        return dict(mean=median(s.light for s in samples), grain=median(s.grain for s in samples))

    stats, errors = {}, {}
    for spp in (64, 768):
        for g in (0, 1):
            name = f"cyclesGlossy{g}_{spp}"
            stats[name] = summary(name, cycles, g, spp)
        variants = [(f"metal{spp}", metal, True)]
        if spp == 64:
            variants.append(("unassisted64", metal, False))
        if native:
            variants.append((f"cpu{spp}", native, cpu.get("windowProposal", False)))
        for name, rows, aimed in variants:
            stats[name] = summary(name, rows, aimed, spp)
        for name, _, _ in variants:
            refs = [f"cyclesGlossy{g}_{spp}" for g in (0, 1)]
            if native and name != f"cpu{spp}":
                refs.append(f"cpu{spp}")
            errors[name] = {ref: image_error(frames[name], frames[ref]) for ref in refs}

    target = stats["cyclesGlossy0_768"]["mean"]
    control = stats["cyclesGlossy1_768"]["mean"]
    failures = []
    for name in ("metal768", "cpu768"):
        if name in errors and errors[name]["cyclesGlossy0_768"]["rmse"] >= errors[name]["cyclesGlossy1_768"]["rmse"]:
            failures.append(f"{name} mean frame is not closer to unfiltered Cycles")

    def check_energy(trial, label):
        if abs(trial.light - target) > .00030:
            failures.append(f"{label} energy disagrees with unfiltered Cycles")
        if abs(trial.light - control) <= .00030:
            failures.append(f"{label} could not distinguish the Filter Glossy control")

    for (_, spp, start), trial in native.items():
        check_energy(trial, f"CPU {spp}/{start}")
    for (aimed, spp, start), trial in metal.items():
        if not aimed:
            continue
        check_energy(trial, f"{spp}/{start}")
        if spp == 64:
            plain = metal[False, spp, start]
            if abs(trial.light - plain.light) > .08 * plain.light or trial.grain >= .28 * plain.grain:
                failures.append(f"{spp}/{start} window sampling failed the paired energy or grain limit")
    result = dict(device=candidate["device"], blender=reference["blender"], build=reference["build"],
                  medians=stats, meanFrameErrors=errors, trialScatterRMS=scatter,
                  matchedRelativeError=stats["metal768"]["mean"] / target - 1,
                  filteredRelativeError=stats["metal768"]["mean"] / control - 1, failures=failures)
    if native:
        result["cpuWindowProposal"] = cpu.get("windowProposal", False)
    if holdout is not None:
        if any(holdout[k] != reference[k] for k in ("blender", "build")):
            raise ValueError("Holdout must use the paired Blender build")
        result["holdout"] = holdout_results(holdout, cycles, metal, native)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cycles", type=Path)
    parser.add_argument("metal", type=Path)
    parser.add_argument("--cpu", type=Path, help="MacPoly CPU reference capture")
    parser.add_argument("--holdout", type=Path, help="Independent high-sample Cycles capture")
    args = parser.parse_args()
    try:
        native = json.loads(args.cpu.read_text()) if args.cpu else None
        if args.cpu and not isinstance(native, dict):
            raise ValueError("Expected a MacPoly CPU capture")
        extra = json.loads(args.holdout.read_text()) if args.holdout else None
        if args.holdout and not isinstance(extra, dict):
            raise ValueError("Expected a holdout Cycles capture")
        result = compare(json.loads(args.cycles.read_text()), json.loads(args.metal.read_text()), native, extra)
    except (ValueError, KeyError, TypeError, OSError, OverflowError) as exc:
        parser.error(str(exc))
    print(json.dumps(result, indent=2, allow_nan=False))
    raise SystemExit(1 if result["failures"] else 0)
