"""Compare through-pane and open-window light independently of the Cycles default."""
import json
import math
from pathlib import Path
from statistics import fmean
import sys


def check(ok, message):
    if not ok:
        raise ValueError(message)


def compare(cycles, captures):
    expected = dict(device="CPU", sky=204/512, glossyDefault=1, filter="BLACKMAN_HARRIS",
                    filterWidth=1.5, maxBounces=4, adaptive=False, denoise=False)
    check(all(cycles[k] == v for k, v in expected.items()), "Unexpected Cycles setup")
    trials = {}
    for row in cycles["rows"]:
        key = row["glossy"], row["glass"], row["seed"]
        check(key not in trials and type(row["glass"]) is bool and row["side"] == 48
              and row["spp"] == 2048 and 0 < row["mean"] < 1, "Invalid Cycles frame")
        trials[key] = row["mean"]
    seeds = range(200, 204)
    check(set(trials) == {(g, p, s) for g in (0, .5, 1) for p in (True, False) for s in seeds},
          "Incomplete Cycles pairs")
    for s in seeds:
        check(trials[0, True, s] > trials[.5, True, s] > trials[1, True, s],
              "Filter effect not reproduced")
        check(all(abs(trials[g, False, s] / trials[0, False, s] - 1) < .01 for g in (.5, 1)),
              "Open control changed")
    pairs = {f"cycles-{g}": [fmean(trials[g, p, s] for s in seeds) for p in (False, True)]
             for g in (0, .5, 1)}
    for engine in ("cpu", "metal"):
        pair = []
        check(captures[engine + "-open"]["device"] == captures[engine + "-glass"]["device"],
              "Device changed")
        for pane in ("open", "glass"):
            data = captures[engine + "-" + pane]
            check(data["glassPane"] is (pane == "glass") and data["engine"] == engine and
                  data["device"] and (data["device"] == "CPU") == (engine == "cpu") and
                  (data["side"], data["batch"], data["budget"]) == (48, 16, 0), "Wrong control")
            rows = data["rows"]
            check([r["start"] for r in rows] == list(range(262144, 270336, 2048)), "Mismatched samples")
            values, seen = [], set()
            for row in rows:
                check(row["samples"] == 2048 and len(row["rgb"]) == 48*48*3 and
                      all(type(v) in (float, int) and math.isfinite(v) and v >= 0 for v in row["rgb"]), "Invalid capture")
                image = tuple(row["rgb"])
                check(image not in seen and min(image) != max(image), "Uniform or repeated frame")
                seen.add(image)
                light = fmean(image)
                check(abs(light - pairs["cycles-0"][len(pair)]) <= .00030, "Unfiltered light changed")
                values.append(light)
            pair.append(fmean(values))
        check(abs(pair[1] - pairs["cycles-0"][1]) < abs(pair[1] - pairs["cycles-1"][1]),
              "Native light no longer closer to the unfiltered control")
        pairs[engine] = pair
    # Single crossing, normal incidence, two lossless surfaces. The finite
    # aperture and roughness in the real scene make this an approximate check.
    reflectance = ((1.5 - 1) / (1.5 + 1))**2
    estimate = (1 - reflectance)**2
    for name in ("cycles-0", "cpu", "metal"):
        a, b = pairs[name]
        check(abs(b / a - estimate) <= .02, "Unexpected two-interface transmission")
    return dict(blender=cycles["blender"], build=cycles["build"], normalTransmission=estimate,
                measurements={k: dict(open=a, glass=b, ratio=b/a) for k, (a, b) in pairs.items()})


if __name__ == "__main__":
    root = Path(sys.argv[1])
    control = json.loads((root / "filter/filter.json").read_text())
    trials = {p.stem: json.loads(p.read_text()) for p in root.glob("*-*.json")
              if p.stem in ("cpu-glass", "cpu-open", "metal-glass", "metal-open")}
    print(json.dumps(compare(control, trials), indent=2, allow_nan=False))
