"""Compare linear window energy and grain. This is not an image-fidelity or speed verdict."""
import argparse
import json
import math
from pathlib import Path
from statistics import fmean, median


def measure(row):
    values = row["pixels"]
    if (not isinstance(values, list) or len(values) != 48 * 48
            or not all(type(v) in (int, float) and math.isfinite(v) and v >= 0 for v in values)):
        raise ValueError("Expected 48 × 48 finite linear pixel averages")
    grain = math.sqrt(fmean((v - values[i - 1]) ** 2 for i, v in enumerate(values) if i % 48) / 2)
    if fmean(values) <= .001 or not math.isfinite(grain) or grain == 0:
        raise ValueError("Empty or constant render")
    return fmean(values), grain


def collect(report, cycles):
    common = dict(sky=204 / 512, side=48, maxBounces=4)
    if cycles:
        common.update(device="CPU", filter="BLACKMAN_HARRIS", width=1.5, denoise=False, adaptive=False)
        keys = {(g, spp, seed) for g in (0, 1) for spp in (64, 768) for seed in range(3)}
    else:
        common.update(block=16)
        keys = {(aimed, spp, (0 if spp == 64 else 192) + i * spp)
                for aimed, spp in ((False, 64), (True, 64), (True, 768)) for i in range(3)}
    if any(report[name] != value for name, value in common.items()):
        raise ValueError("Mismatched camera, sampling or lighting settings")
    result = {}
    seen = set()
    for row in report["rows"]:
        if cycles:
            if row["side"] != 48:
                raise ValueError("Wrong reference dimensions")
            key = row["glossy"], row["spp"], row["seed"]
        else:
            key = row["aimed"], row["spp"], row["start"]
        if key not in keys:
            raise ValueError(f"Duplicate or unexpected trial {key}")
        keys.remove(key)
        result[key] = measure(row)
        capture = tuple(row["pixels"])
        if capture in seen:
            raise ValueError(f"Repeated pixel capture for trial {key}")
        seen.add(capture)
    if keys:
        raise ValueError(f"Missing trials {keys}")
    return result


def compare(reference, candidate):
    cycles = collect(reference, True)
    metal = collect(candidate, False)

    def summary(rows, mode, spp):
        samples = [m for (flag, count, _), m in rows.items() if flag == mode and count == spp]
        return dict(mean=median(x for x, _ in samples), grain=median(x for _, x in samples))

    stats = {f"cyclesGlossy{g}_{s}": summary(cycles, g, s) for g in (0, 1) for s in (64, 768)}
    stats.update(metal64=summary(metal, True, 64), metal768=summary(metal, True, 768),
                 unassisted64=summary(metal, False, 64))
    target = stats["cyclesGlossy0_768"]["mean"]
    control = stats["cyclesGlossy1_768"]["mean"]
    failures = []
    for (aimed, spp, start), (mean, grain) in metal.items():
        if not aimed:
            continue
        if abs(mean - target) > .00030:
            failures.append(f"{spp}/{start} energy disagrees with unfiltered Cycles")
        if abs(mean - control) <= .00030:
            failures.append(f"{spp}/{start} could not distinguish the Filter Glossy control")
        if spp == 64:
            light, noise = metal[False, spp, start]
            if abs(mean - light) > .08 * light or grain >= .28 * noise:
                failures.append(f"{spp}/{start} window sampling failed the paired energy or grain limit")
    return dict(device=candidate["device"], blender=reference["blender"], build=reference["build"],
                medians=stats, matchedRelativeError=stats["metal768"]["mean"] / target - 1,
                filteredRelativeError=stats["metal768"]["mean"] / control - 1, failures=failures)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cycles", type=Path)
    parser.add_argument("metal", type=Path)
    args = parser.parse_args()
    try:
        result = compare(json.loads(args.cycles.read_text()), json.loads(args.metal.read_text()))
    except (ValueError, KeyError, TypeError, OSError, OverflowError) as exc:
        parser.error(str(exc))
    print(json.dumps(result, indent=2, allow_nan=False))
    raise SystemExit(1 if result["failures"] else 0)
