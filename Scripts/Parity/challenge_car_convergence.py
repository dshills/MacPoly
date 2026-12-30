"""Split Hypercar error and test 256 spp discoveries on independent higher-sample frames."""
import argparse
import hashlib
import json
from pathlib import Path

import numpy as np
import OpenEXR

from challenge_quality import EXTRA, REFERENCE, SCENES, TRIALS, load_frame
from challenge_watch_regions import projection
from production_cycles import save
from verify import file_hash, require


def fields(a, b, c, d):
    """Per-channel powers for two MacPoly frames and two Cycles frames."""
    reference = (c+d)/2
    gap = ((a+b)/2-reference)**2
    mac = ((a-b)/2)**2
    cycles = ((c-d)/2)**2
    repeat = ((a-c)*(b-d)+(a-d)*(b-c))/2
    single = ((a-reference)**2+(b-reference)**2)/2
    require(np.allclose(repeat, gap-mac-cycles, atol=1e-14, rtol=1e-10), "Pair power identity")
    require(np.allclose(single, repeat+2*mac+cycles, atol=1e-14, rtol=1e-10), "Single power identity")
    # Preserve signed estimates. Small regions can have negative repeat power.
    return dict(gap=gap, single=single, mac=mac, cycles=cycles, repeat=repeat,
                first=a-c, second=b-d, reference=reference,
                trialRMS=[float(np.linalg.norm(frame-reference)/np.linalg.norm(reference)) for frame in (a, b)])


def peaks(power, size, count=2):
    """Find disjoint windows of highest signed power on the discovery split only."""
    table = np.pad(power.sum(-1).cumsum(0).cumsum(1), ((1, 0), (1, 0)))
    scores = table[size:, size:]-table[:-size, size:]-table[size:, :-size]+table[:-size, :-size]
    result = []
    for _ in range(count):
        y, x = np.unravel_index(np.argmax(scores), scores.shape)
        require(scores[y, x] > 0, "No positive discovery window")
        result.append((int(x), int(y), size))
        scores[max(0, y-size+1):y+size, max(0, x-size+1):x+size] = -np.inf
    return result


def classify(scene):
    # The Watch projector expects every ray to hit. A plane 1 km behind
    # the car labels misses without modifying any of the native geometry.
    f, u = np.array(scene["forward"]), np.array(scene["up"])
    right = np.cross(f, u)
    plane = np.array(scene["at"])+1000*f
    corners = [plane+1000*(x*right+y*u) for x, y in [(-1,-1), (1,-1), (1,1), (-1,1)]]
    background = dict(name="Background", points=corners, indices=[0,1,2,0,2,3], normals=[-f]*4)
    objects = scene["objects"]+[background]
    owner, depth, _ = projection(dict(scene, objects=objects))
    depth[owner == len(objects)-1] = 0
    interior = np.ones_like(owner, dtype=bool)
    for i in range(-2, 3):
        for j in range(-2, 3):
            interior &= owner == np.roll(owner, (i, j), axis=(0, 1))
    interior[:2] = interior[-2:] = interior[:, :2] = interior[:, -2:] = False
    return [o["name"] for o in objects], owner, depth, interior


def validate_depth(depth, observed, interior):
    require(depth.shape == observed.shape and np.isfinite(observed).all(), "Invalid depth")
    median, p90 = np.percentile(abs(depth-observed)[interior], [50, 90])
    require(median < 0.0001 and p90 < 0.001, "Projected interior does not match native depth")
    return dict(median=float(median), p90=float(p90))


def check_unique(image, seen):
    fingerprint = hashlib.sha256(image.tobytes()).digest()
    require(fingerprint not in seen, "Duplicate linear pixels across trials")
    seen.add(fingerprint)


def summarize(values, mask, totals):
    ref = values["reference"][mask]
    base = float(np.sum(ref**2))
    power = {key: float(values[key][mask].sum()) for key in totals}
    bias = [float(values[key][mask].sum()/ref.sum()) for key in ("first", "second")] if ref.sum() > 0 else None
    return dict(pixels=int(mask.sum()), splitBias=bias,
                pairRelativeRMS=(power["gap"]/base)**0.5 if base else None,
                repeatShare=power["repeat"]/totals["repeat"], macNoiseShare=power["mac"]/totals["mac"],
                signedRepeatMSE=power["repeat"]/(3*int(mask.sum())),
                macSingleNoiseMSE=2*power["mac"]/(3*int(mask.sum())),
                cyclesSingleNoiseMSE=2*power["cycles"]/(3*int(mask.sum())))


def report(values, names, owner, interior, crops, probes=()):
    totals = {key: float(values[key].sum()) for key in ("repeat", "mac", "cycles", "gap", "single")}
    require(all(p > 0 for p in totals.values()), "No positive full-frame excess or variation")
    baseline = float((values["reference"]**2).sum())

    def breakdown(key, multiplier):
        return dict(relativeRMS=(totals[key]/baseline)**0.5,
                    macNoise=multiplier*totals["mac"]/totals[key],
                    referenceNoise=totals["cycles"]/totals[key],
                    repeat=totals["repeat"]/totals[key])

    def windows(items):
        regions = {}
        for x, y, size in items:
            require(0 <= x <= owner.shape[1]-size and 0 <= y <= owner.shape[0]-size and size > 0, "Invalid crop")
            mask = np.zeros_like(interior)
            mask[y:y+size, x:x+size] = True
            regions[f"{x},{y},{size},{size}"] = summarize(values, mask, totals)
        return regions

    parts = {name: summarize(values, owner == i, totals) for i, name in enumerate(names) if np.any(owner == i)}
    return dict(pairMeans=breakdown("gap", 1), singleVsMean=breakdown("single", 2),
                trialRelativeRMS=values["trialRMS"], full=summarize(values, np.ones_like(interior), totals),
                repeatRelativeRMS=(totals["repeat"]/baseline)**0.5,
                interior=summarize(values, interior, totals), parts=parts,
                crops=windows(crops), exploratory=windows(probes))


def analyze(original, current):
    geometry = SCENES["Hypercar"][2]
    for folder in (original, current):
        require(file_hash(folder / "Hypercar.json") == geometry, "Unexpected Hypercar control")
    scene = json.loads((original / "Hypercar.json").read_bytes())
    names, owner, depth, interior = classify(scene)
    frames, seen = {}, set()

    def pair(folder, engine, spp, trials):
        images = []
        for trial in trials:
            image, info = load_frame(folder, "Hypercar", engine, spp, trial)
            check_unique(image, seen)
            if engine == "macpoly":
                path = folder / f"{engine}-{spp}-{trial}.exr"
                observed = OpenEXR.File(str(path), separate_channels=True).channels()["ViewLayer.Depth.Z"].pixels
                info["interiorDepth"] = validate_depth(depth, observed, interior)
            frames[f"{engine}-{spp}-{trial}"] = info
            images.append(image)
        return images

    discovery = fields(*pair(original, "macpoly", 256, TRIALS["macpoly"]),
                       *pair(original, "cycles", 256, TRIALS["cycles"]))
    crops = peaks(discovery["repeat"], 128) + peaks(discovery["repeat"], 64)
    result = dict(sceneSHA256=geometry, frames=frames, discovery256=report(discovery, names, owner, interior, crops))
    # These diagnostic windows were identified in exploratory higher-sample
    # comparisons. Keep them separate from the independent discovery test.
    probes = [(672, 120, 128), (246, 343, 64)]
    refs = pair(current, "cycles", 1024, REFERENCE)
    for spp, starts in EXTRA["Hypercar"].items():
        values = fields(*pair(current, "macpoly", spp, starts), *refs)
        result[f"heldOut{spp}"] = report(values, names, owner, interior, crops, probes)
    power = [result[f"heldOut{spp}"]["full"]["macSingleNoiseMSE"] for spp in (512, 1024)]
    result["macNoisePowerRatio1024over512"] = power[1]/power[0]
    for size in (64, 128):
        keys = [f"{x},{y},{n},{n}" for x, y, n in crops if n == size]
        for split in ("discovery256", "heldOut512", "heldOut1024"):
            regions = result[split]["crops"]
            result[split][f"repeatShare{size}"] = sum(regions[key]["repeatShare"] for key in keys)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("original", type=Path, help="Original 256 spp pair-Hypercar directory")
    parser.add_argument("current", type=Path, help="Higher-sample pair-Hypercar directory")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    save(args.output, analyze(args.original.resolve(), args.current.resolve()))
