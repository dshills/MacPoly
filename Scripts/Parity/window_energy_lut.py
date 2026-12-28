"""Offline GGX table experiment. No renderer, Swift interpreter or saved frames needed."""
from array import array
from functools import lru_cache
import json
import math
import random
from statistics import fmean
from struct import Struct

from window_energy import _integral, directional, hemispherical_average


INTERVALS = 24
FLOAT = Struct("f")


def f32(x):
    return FLOAT.unpack(FLOAT.pack(x))[0]


def reference(r, mu):
    if not .04 <= r <= 1 or not 0 <= mu <= 1:
        raise ValueError("Expected roughness in [0.04, 1] and view cosine in [0, 1]")
    if mu == 0:
        return 1.  # Correlated Smith grazing limit.
    if mu < .01:
        # Extend the reference grid near the horizon. The fully rough
        # closed form checks the extra quadrature needed close to zero.
        return _integral(r, mu, 512 if mu < 1e-4 else 256 if mu < .001 else 128)
    return directional(r, mu, 64)


@lru_cache(maxsize=None)
def average(r):
    return hemispherical_average(r, 96)


def cosine(r, y):
    # Invert y = sqrt((1 + alpha) * mu / (alpha + mu)).
    return r*r*y*y / (r*r + (1 - y*y))


def make_table():
    # Each row ends with the cosine-weighted average at that roughness.
    packed = array("H")
    for i in range(INTERVALS + 1):
        r = .04 + .96*i/INTERVALS
        row = [reference(r, cosine(r, j/INTERVALS)) for j in range(INTERVALS + 1)]
        packed.extend(round(value * 65535) for value in row + [average(r)])
    return packed


def lookup(table, r, mu):
    if not .04 <= r <= 1 or not 0 <= mu <= 1:
        raise ValueError("Outside the table")
    r, mu = f32(r), f32(mu)
    a = f32(r*r)
    x = f32(f32(r - f32(.04)) * f32(INTERVALS / .96))
    # Adapt the angle spacing to the lobe width before the square root.
    warped = f32(f32(f32(1 + a) * mu) / f32(mu + a))
    y = f32(INTERVALS * f32(math.sqrt(warped)))
    x, y = min(x, INTERVALS), min(y, INTERVALS)
    i, j = min(int(x), INTERVALS-1), min(int(y), INTERVALS-1)
    stride = INTERVALS + 2

    def mix(a, b, t):
        return f32(a + f32(f32(b - a) * t))

    def at(row, col):
        return f32(table[row * stride + col] / 65535)

    def along(row):
        return mix(at(row, j), at(row, j+1), y-j)

    return mix(along(i), along(i+1), x-i), mix(at(i, stride-1), at(i+1, stride-1), x-i)


def original(r, m):
    """Frozen b566fa844 scalar approximation in double precision."""
    a = r*r
    bias = -.141 + .761*a + 1.87*m + .995*m*a - .921*m*m - .661*a*a
    loss = a*a * max(0., 1.98*m/(m + 1.43*a)**3 + bias)
    return 1/(1 + loss), 1/(1 + 1.6*a*a)


def gain(energy, avg):
    tint = .45 + .55/21
    return 1 + tint * avg * (1/energy - 1) / (1 - tint * (1 - avg))


def off_grid(low, high, rows):
    """One jittered roughness per stratum, mixing linear and logarithmic cosines."""
    rng = random.Random(99318)
    for i in range(rows):
        r = low + (high - low) * (i + rng.random()) / rows
        for j in range(84):
            yield r, (j + rng.random()) / 84
            yield r, 10**(-5 * (j + rng.random()) / 84)


def boundaries():
    # Roughness endpoints, Metal's minimum opaque width and the window.
    for r in (.04, .05, .65, 1.):
        yield r, 0.
        for j in range(513):
            yield r, 10**(-5 * j / 512)


def summarize(errors):
    ordered = sorted(errors)
    peak, _, r, mu = ordered[-1]
    return dict(peakFurnaceError=peak, worstRoughness=r, worstCosine=mu,
                rmsFurnaceError=math.sqrt(fmean(e[0]**2 for e in errors)),
                p99FurnaceError=ordered[math.ceil(.99 * len(errors)) - 1][0],
                peakGrayGainError=max(e[1] for e in errors))


def compare(table, cases):
    before, after = [], []
    for r, mu in cases:
        energy = reference(r, mu)
        gray = gain(energy, average(r))
        for results, (e, a) in ((before, original(r, mu)), (after, lookup(table, r, mu))):
            results.append((abs(energy/e - 1), abs(gain(e, a)/gray - 1), r, mu))
    return dict(count=len(after), original=summarize(before), candidate=summarize(after))


def benchmark():
    table = make_table()
    window = (.65, 1.)
    gray = gain(reference(*window), average(window[0]))
    return dict(side=INTERVALS + 1, bytes=len(table) * table.itemsize,
                offGrid=compare(table, off_grid(.05, 1., 124)),
                belowPoint05=compare(table, off_grid(.04, .05, 12)),
                boundaries=compare(table, boundaries()),
                windowGainError=gain(*lookup(table, *window)) / gray - 1,
                originalWindowGainError=gain(*original(*window)) / gray - 1)


if __name__ == "__main__":
    print(json.dumps(benchmark(), indent=2, allow_nan=False))
