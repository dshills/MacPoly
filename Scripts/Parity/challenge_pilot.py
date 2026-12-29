"""CPU reference for independent pilot sampling. Run with Blender Python and -B.

Model opaque, calibrated two-valued IID samples in double precision. The
published rule checks every sample from 256, ignoring GPU quantization and
batching. Work counts include the pilot. Ratios measure sample cost, not time.
C and D vary only the luminance transition used for a one-time budget choice.
"""
import json
import math

import numpy as np

from challenge_stopping import LIMIT, MINIMUM, stopped

PILOT, WEIGHT = 64, 1/8
BUDGETS = (MINIMUM, 384, 512, 768, LIMIT)
RAMPS = {"floor": None, "C": (.0025, .0075), "D": (.003, .005)}
# Base, additional brightness, probability of that addition.
CASES = {"zero": (0., 0., 0.), "constant": (.0017, 0., 0.),
         "rare": (.0017, .18, .005), "blackPrefix": (0., .18, .005),
         "edge": (0., .02, .20), "symmetric": (0., .008, .5),
         "mixed": (0., .05, .08), "bright": (.12, .18, .005)}


def budget(mean, sigma, ramp):
    """Predict the first passing total count from the frozen pilot statistics."""
    scale = np.maximum(.08, mean)
    if ramp:
        t = np.clip((mean-ramp[0])/(ramp[1]-ramp[0]), 0., 1.)
        scale = np.minimum(scale, 2*mean + (scale-2*mean)*t*t*(3-2*t))
    n = np.full_like(mean, LIMIT, dtype=int)
    for count in reversed(BUDGETS[:-1]):
        passed = sigma < .0075*np.maximum(scale, 1e-7)*math.sqrt(count)
        if ramp:
            passed &= (mean >= .01) | (sigma > 0)
        n[passed] = count
    return n


def estimate(pilot_mean, fresh_mean):
    """Use every sample once. The second mean covers the remaining N-64 draws."""
    return WEIGHT*pilot_mean + (1-WEIGHT)*fresh_mean


def published(base, spike, p):
    """Absorb stopped probability mass at each count and retain two moments."""
    active = np.ones(1)
    mass = work = bias = mse = 0.
    for n in range(1, LIMIT+1):
        active = np.convolve(active, [1-p, p])
        if n < MINIMUM:
            continue
        k = np.arange(n+1)
        error = spike*np.sqrt(k*(n-k)/(n-1))/n
        done = (n == LIMIT) | stopped(base+spike*k/n, error, None, False)
        weights = active[done]
        diff = spike*(k[done]/n-p)
        mass += weights.sum()
        work += n*weights.sum()
        bias += weights@diff
        mse += weights@(diff*diff)
        active[done] = 0
    if abs(mass-1) > 1e-12:
        raise ArithmeticError("Lost probability mass")
    return dict(samples=work, bias=bias, variance=mse-bias*bias, mse=mse)


def study(base, spike, p):
    if not all(math.isfinite(x) for x in (base, spike, p)) or min(base, spike) < 0 or not 0 <= p <= 1:
        raise ValueError("Invalid light distribution")
    truth, var = base+spike*p, spike**2*p*(1-p)
    baseline = published(base, spike, p)
    result = dict(expected=truth, published=baseline, fixed1024Variance=var/LIMIT)
    # At equal total work over many independent runs, variance scales with
    # variance times expected samples. Averaging never removes baseline bias.
    published_cost = baseline["variance"]*baseline["samples"]
    k = np.arange(PILOT+1)
    prob = np.array([math.comb(PILOT, j)*p**j*(1-p)**(PILOT-j) for j in range(PILOT+1)])
    pilot = base+spike*k/PILOT
    sigma = spike*np.sqrt(k*(PILOT-k)/(PILOT*(PILOT-1)))
    for key, ramp in RAMPS.items():
        n = budget(pilot, sigma, ramp)
        work = prob@n
        # Conditional on the pilot, fresh samples have known mean and variance.
        # The fixed pilot coefficient prevents a budget-dependent mean shift.
        delta = estimate(pilot, truth)-truth
        bias = prob@delta
        mse = prob@(delta**2 + (1-WEIGHT)**2*var/(n-PILOT))
        variance = mse-bias**2
        # Negative controls: use a pooled mean or replay the first 64 samples
        # as part of the second block. Each can couple signal to the budget.
        pooled = prob@((pilot-truth)*PILOT/n)
        replay = prob@(estimate(pilot, truth+(pilot-truth)*PILOT/(n-PILOT))-truth)
        # Equal mean work compares against var/E[N], an idealized fixed budget.
        # Matching the count distribution instead compares against var*E[1/N].
        result[key] = dict(samples=work, workVsPublished=work/baseline["samples"],
                           bias=bias, variance=variance, mse=mse,
                           varianceWorkVsPublished=variance*work/published_cost if published_cost else None,
                           varianceVsSameCounts=variance/(var*(prob@(1/n))) if var else None,
                           varianceVsMeanWork=variance*work/var if var else None,
                           pooledBias=pooled, replayBias=replay)
    return result


if __name__ == "__main__":
    print(json.dumps({key: study(*case) for key, case in CASES.items()}, indent=2, allow_nan=False))
