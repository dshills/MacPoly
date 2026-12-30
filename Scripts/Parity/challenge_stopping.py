"""CPU study of calibrated stopping on synthetic dark samples. Run with Blender Python.

    python3 -B Scripts/Parity/challenge_stopping.py > .build/stopping.json

All rules see the same independent sample stream and stop before requesting the
next value. Double precision isolates selection bias from guide quantization.
Streams model opaque surfaces. Guarded rules defer stopping at zero measured
variance below .01. Unguarded caps use a strict comparison even at zero.
These are stress cases, not fitted models of a particular scene's transport.
"""
import argparse
import json

import numpy as np

RULES = {"existing": (None, False), "1x": (1, False), "2x": (2, False),
         "4x": (4, False), "8x": (8, False), "2xGuard": (2, True), "4xGuard": (4, True)}
MINIMUM, LIMIT = 256, 1024
# Baseline, symmetric jitter, spike probability and additional brightness.
CASES = {
    "zero": (0., 0., 0., 0.),
    "constant": (.0017, 0., 0., 0.),
    "nearConstant": (.0017, .00001, .005, .18),
    "quiet": (.0017, .0004, 0., 0.),
    "bright": (.12, .004, .005, .18),
    "dark": (.0017, .0012, .005, .18),
    "rarer": (.0017, .0012, .002, .45),
    "constantPrefix": (.0017, 0., .005, .18),
    "blackPrefix": (0., 0., .005, .18),
}


def stopped(mean, error, factor, guard):
    """Strict standard error test. A zero capped denominator never passes."""
    scale = np.maximum(mean, .08)
    if factor is not None:
        scale = np.minimum(scale, factor*mean)
    accepted = error < .0075*scale
    if guard:
        accepted &= np.logical_not((error == 0) & (mean < .01))
    return accepted


def exact(base, probability, spike, minimum=MINIMUM, limit=LIMIT):
    """Enumerate probability mass by number of hits for a two-valued stream."""
    # Each row starts with probability one at zero hits. Remove stopped paths
    # before branching, otherwise the recursion implicitly counts them twice.
    active = np.ones((len(RULES), 1))
    totals = np.zeros((len(RULES), 3))
    for n in range(1, limit+1):
        mass = np.zeros((len(RULES), n+1))
        mass[:, :-1] = active*(1-probability)
        mass[:, 1:] += active*probability
        active = mass
        if n < minimum:
            continue
        hits = np.arange(n+1)
        mean = base + spike*hits/n
        error = spike*np.sqrt(hits*(n-hits)/(n-1))/n
        for row, (factor, guard) in enumerate(RULES.values()):
            done = (n == limit) | stopped(mean, error, factor, guard)
            p = active[row, done]
            totals[row] += (p.sum(), p@mean[done], n*p.sum())
            active[row, done] = 0
    if not np.allclose(totals[:, 0], 1, atol=1e-12, rtol=0):
        raise ValueError("Lost probability mass")
    return {key: dict(mean=float(row[1]), samples=float(row[2])) for key, row in zip(RULES, totals)}


def simulate(base, jitter, probability, spike, trials, seed):
    if base < jitter or jitter < 0 or spike < 0 or not 0 <= probability <= 1 or trials < 2:
        raise ValueError("Invalid light distribution or trial count")
    rng = np.random.default_rng(seed)
    truth = base + probability*spike
    values = np.zeros((len(RULES)+1, trials))
    counts = np.zeros_like(values, dtype=int)
    mean, m2 = np.zeros(trials), np.zeros(trials)
    for n in range(1, LIMIT+1):
        x = base + jitter*(2*(rng.random(trials) < .5)-1) + spike*(rng.random(trials) < probability)
        delta = x-mean
        mean += delta/n
        m2 += delta*(x-mean)
        if n < MINIMUM:
            continue
        error = np.sqrt(m2/(n*(n-1)))
        for row, (factor, guard) in enumerate(RULES.values()):
            done = (counts[row] == 0) & stopped(mean, error, factor, guard)
            counts[row, done] = n
            values[row, done] = mean[done]
    # Continue the same streams to the fixed budget even if every rule stopped.
    for row in range(len(values)):
        remaining = counts[row] == 0
        values[row, remaining] = mean[remaining]
        counts[row, remaining] = LIMIT
    results = {}
    for rule, samples, estimate in zip([*RULES, "fixed"], counts, values):
        paired = estimate-mean
        results[rule] = dict(samples=float(samples.mean()), fractionAt256=float((samples == MINIMUM).mean()),
                             bias=float(estimate.mean()-truth),
                             relativeBias=float(estimate.mean()/truth-1) if truth else None,
                             rmse=float(np.sqrt(np.mean((estimate-truth)**2))),
                             shiftVsFixed=float(paired.mean()),
                             shiftStdError=float(paired.std(ddof=1)/np.sqrt(trials)))
    report = dict(base=base, jitter=jitter, probability=probability, spike=spike, expected=truth,
                  noSpikeBy256=(1-probability)**MINIMUM, rules=results)
    if jitter == 0 and probability > 0:
        report["exact"] = exact(base, probability, spike)
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trials", type=int, default=16384)
    parser.add_argument("--seed", type=int, default=563)
    args = parser.parse_args()
    report = {key: simulate(*params, args.trials, args.seed) for key, params in CASES.items()}
    print(json.dumps(dict(seed=args.seed, trials=args.trials, cases=report), allow_nan=False, indent=2))
