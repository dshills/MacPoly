"""Restyle the long, loosely curled guides of the contact studies, in mm.

Inputs are the four local studies. Select the treatment by groom shape rather
than filename. Keep the cut, colour, guide IDs, bindings and motion channels.
"""
from pathlib import Path

import numpy as np
from scipy.interpolate import CubicSpline
from scipy.spatial import cKDTree


def smooth(a, b, t):
    u = np.clip((t - a) / (b - a), 0, 1)
    return u * u * (3 - 2 * u)


def mix(a, b, k):
    return a + (b - a) * k[:, None, None]


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), .0001)


def forelock(guide, root, side, crest, loose, u):
    x, y, z = root.T
    q = abs(x)
    arch = smooth(57, 15, q)

    def offset(outer, inner):
        return np.array(outer)[None] + arch[:, None] * (np.array(inner) - np.array(outer))

    # Arches move out from the part, dip over the temples and turn back.
    lateral = offset([0, 7, 15, 22, 25, 21, 14], [0, 9, 24, 42, 60, 74, 77])
    height = offset([0, 8, 12, 4, -3, 2, 14], [0, 11, 12, -1, -10, -4, 8])
    depth = offset([0, 3, 3, -2, -15, -29, -39], [0, 7, 9, 8, 3, -10, -31])
    lateral += np.minimum(0, 67 - (q[:, None] + lateral)) * .69
    height += crest[:, None] * np.array([0, 3, 5, 5, 2, 1, 4])
    depth += crest[:, None] * np.array([0, 2, 3, 1, 2, 5, 4])
    offsets = np.stack([side[:, None] * lateral, height, depth], axis=2)
    curve = CubicSpline(np.linspace(0, 1, 7), offsets, axis=1)(u)
    band = smooth(19, 48, z) * smooth(49, 76, y) * smooth(114, 87, y)
    return mix(guide, root[:, None] + curve, band * (1 - loose * .38))


def temples(guide, root, length, crest, t):
    # Sweep around the ear, starting tangent to an approximate skull.
    x, y, z = root.T
    aft = smooth(0, -82, z)
    axis = unit(np.stack([x * .1, 4 - 45 * aft, -65 + 48 * aft], 1))
    direction = unit(root - [0, 25, -22])
    axis = unit(axis - direction * (direction * axis).sum(1, keepdims=True))
    theta = np.minimum(1.6, length / 100)[:, None, None] * t
    sphere = direction[:, None] * np.cos(theta) + axis[:, None] * np.sin(theta)
    radius = 1 / np.linalg.norm(sphere / [66, 96, 82], axis=-1, keepdims=True)
    lift = (12 + 2 * crest[:, None, None]) * np.sin(np.pi * .9 * t)
    strand = sphere * (radius + lift) + [0, 25, -22]
    strand += (root - strand[:, 0])[:, None] * (1 - t) ** 2
    mask = smooth(22, 52, abs(x)) * smooth(12, 50, y) * smooth(115, 90, y) * smooth(-81, -18, z)
    return mix(guide, strand, .79 * mask)


def locks(features):
    # A farthest-point covering gives clumps of consistent physical size
    # across all three highlight layers, regardless of local density.
    rng = np.random.default_rng(557)
    remaining = np.full(len(features), np.inf)
    picks = []
    while remaining.max() > 13:
        i = np.argmax(remaining)
        picks.append(i)
        remaining = np.minimum(remaining, np.linalg.norm(features - features[i], axis=1))
    _, label = cKDTree(features[picks]).query(features + rng.normal(0, 1.35, features.shape))
    return np.array(picks)[label], rng.uniform(0, np.pi * 2, len(picks))[label]


def clearance(out, jitter, t, phase, grid):
    # Estimate signed height at the nearest posed skin sample. This checks
    # guide points, not continuous curves or the interpolated children.
    normal = np.cross(np.gradient(grid, axis=0), np.roll(grid, 1, axis=1) - np.roll(grid, -1, axis=1))
    normals = unit(normal).reshape(-1, 3)
    base = grid.reshape(-1, 3)
    if np.median((normals * (base - [0, 24, -22])).sum(1)) < 0:
        normals = -normals
    surface = cKDTree(base)

    def measure():
        _, closest = surface.query(out[:, 1:])
        outward = normals[closest]
        return ((out[:, 1:] - base[closest]) * outward).sum(-1), outward

    # Relax the wispy edges into the bulk, leaving some flyaways.
    height, outward = measure()
    factor = .21 + .59 * smooth(0, .97, jitter)[:, None]
    compress = factor * np.maximum(0, height - 14) * .63
    fill = smooth(.1, .95, jitter)[:, None] * np.minimum(height * .61, 4.4)
    out[:, 1:] += ((fill - compress) * smooth(0, .32, t[0, 1:, 0]))[:, :, None] * outward
    # Brush the outside of the fringe towards the temple. Use a soft limit
    # for projecting tips so the silhouette keeps a few irregular strands.
    x, y, z = out.transpose(2, 0, 1)
    envelope = np.hypot(x * 1.1, z + 16)
    weight = smooth(48, 75, y) * smooth(4, 39, z) * smooth(0, .19, t[0, :, 0])
    excess = np.logaddexp(0, (envelope - 87) / 3) * 3
    x -= weight * excess * .39 * np.sign(x)
    z -= weight * excess * .70
    y -= weight * (2 + 3 * smooth(108, 75, y[:, 0])[:, None]) * smooth(16, 42, abs(x))
    y += weight * 2.8 * np.sin(t[0, :, 0] * 8 + phase[:, None] * .72)
    z += weight * 1.8 * np.sin(t[0, :, 0] * 9 + phase[:, None])
    for _ in range(3):
        gap, outward = measure()
        out[:, 1:] += np.maximum(0, .85 - gap)[:, :, None] * outward
    gap, _ = measure()
    if not np.isfinite(out).all() or gap.min() < .75:
        raise ValueError("Check the fitted guides against the scalp")
    print("Minimum estimated guide point height (mm)", gap.min())


def style(points, grid):
    root = points[:, 0]
    x, y, z = root.T
    length = np.linalg.norm(np.diff(points, axis=1), axis=2).sum(1)
    direct = np.linalg.norm(points[:, -1] - root, axis=1) / length
    strength = smooth(65, 98, np.median(length)) * smooth(.845, .71, np.median(direct))
    print("Median length, straightness and wave strength", np.median(length), np.median(direct), strength)
    if strength < .01:
        return None

    # Local averaging on each side of the part, across colour layers.
    side = np.where(x - 1.6 * np.sin(y * .15) > 0, 1., -1.)
    tree = cKDTree(np.column_stack([root, side * 12]))
    dist, index = tree.query(tree.data, k=36)
    weights = np.exp(-.5 * (dist / 6.5) ** 2)
    weights /= weights.sum(1)[:, None]
    span = points - root[:, None]
    base = np.einsum('ij,ijkl->ikl', weights, span[index]) + root[:, None]
    jitter = np.mod(np.sin(x * 33.4 + y * 9.2 + z * .3) * 13758, 1)
    loose = .10 + .15 * jitter + .42 * smooth(.945, 1, jitter)
    crest = np.sin(.24 * abs(x) + .33 * y - .22 * z) + .4 * np.sin(.12 * x + .44 * z)
    u = np.linspace(0, 1, points.shape[1])
    t = u[None, :, None]
    guide = forelock(mix(base, points, loose), root, side, crest, loose, u)
    guide = temples(guide, root, length, crest, t)
    seed, phase = locks(tree.data)
    lock = guide[seed]
    normal = unit(lock - [0, 24, -23])
    tangent = unit(np.gradient(lock, axis=1))
    across = unit(np.cross(normal, tangent))
    p = phase[:, None, None]
    angle = p + (1.65 + .16 * np.sin(p)) * np.pi * 2 * t
    roll = 6.45 * (normal * np.sin(angle) + across * np.cos(angle)) * np.sin(t * np.pi * .82)
    fan = (root - root[seed])[:, None] * (1 - smooth(0, .51, t) * .65)
    guide = (lock + roll + fan) * .67 + (.23 * guide + .10 * points)
    guide = mix(guide, points, .03 + .44 * smooth(.98, 1, jitter))
    guide[:, 0] = root
    out = points + strength * (guide - points)
    high = smooth(80, 132, out[:, :, 1]) * smooth(0, .25, u)
    out[:, :, 1] -= high * np.maximum(0, out[:, :, 1] - 116) * .29
    clearance(out, jitter, t, phase, grid)
    if not np.array_equal(out[:, 0], root):
        raise ValueError("A hair anchor moved")
    return out


if __name__ == "__main__":
    counts = [int(v) for v in Path("counts").read_text().split()]
    layers = [np.fromfile(f"input-{i}.bin").reshape(k, -1, 3) * 1000 for i, k in enumerate(counts)]
    scalp = np.fromfile("base").reshape(-1, 3)[:344 * 437].reshape(437, 344, 3) * 1000
    result = style(np.concatenate(layers), scalp)
    if result is not None:
        for i, layer in enumerate(np.split(result, np.cumsum(counts)[:-1])):
            (layer * .001).tofile(f"wave-{i}.bin")
        Path("wave.txt").write_text("4 .44 .052")
