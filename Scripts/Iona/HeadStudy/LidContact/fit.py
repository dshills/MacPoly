"""Fit animated contact in mm on the pinned Studio 37 topology. File units are meters."""
from pathlib import Path
import sys
import numpy as np
from scipy import ndimage as nd
from scipy.interpolate import LinearNDInterpolator, NearestNDInterpolator

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "Waterline"))
from waterline import parts, surf

EYES = (174421, 183044)


def data(name, key):
    values = np.fromfile(Path(name) / key, '<f8').reshape(199795, 3) * 1000
    if not np.isfinite(values).all():
        raise ValueError("Nonfinite portrait coordinates")
    return values


def regions(i):
    # The tear line precedes the separate transparent caps in the revised kits.
    k = EYES[i]
    start = 198583 + 361 * i
    return slice(k + 4255, k + 6015), slice(start, start + 361)


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t*t*(3 - 2*t)


def grid(p):
    return p[:437*344].reshape(437, 344, 3)


def soften(closed, i, delta):
    """Smooth the pinched outer fold in tangent space. Keep each lash rigid."""
    k, side = EYES[i], (1, -1)[i]
    lash = np.arange(k + 8623 - 57*18, k + 8623).reshape(57, 18)
    roots = closed[lash[:, :3]].mean(1)
    rows = slice(66, 168)
    cols = slice(168, 302) if side == 1 else slice(42, 176)
    x, y, z = grid(closed)[rows, cols].transpose(2, 0, 1).copy()
    x *= side
    u, v = side * roots[-1, 0], roots[-1, 1]
    mask = smooth(7.6, 2.4, abs(x-u)) * smooth(10, 3.4, abs(y-v))
    bend = smooth(.3, 2.1, abs(y - np.interp(x, side*roots[:, 0], roots[:, 1])))
    weight = mask * (.84 + .14*bend)
    active = weight > 0
    # The index grid is uneven across the temple. Resample in physical space.
    near = (abs(x-u) < 16) & (abs(y-v) < 17)
    pts = np.c_[x[near], y[near]]
    xx, yy = np.mgrid[-13:13.01:.16, -15:15.01:.16]
    xx += u
    yy += v
    field = LinearNDInterpolator(pts, z[near])(xx, yy)
    missing = ~np.isfinite(field)
    field[missing] = NearestNDInterpolator(pts, z[near])(xx[missing], yy[missing])
    field = nd.gaussian_filter(field, [1.46*2/.16, 1.46*.82/.16])
    dz = np.zeros_like(z)
    uv = [(x[active]-xx.min())/.16, (y[active]-yy.min())/.16]
    dz[active] = (nd.map_coordinates(field, uv, order=3)-z[active])*weight[active]
    grid(delta)[rows, cols, 2] = dz
    shift = LinearNDInterpolator(pts, dz[near])(side*roots[:, 0], roots[:, 1])
    delta[lash, 2] = np.nan_to_num(shift)[:, None]


def solve(name):
    p = data(name, 'base')
    closed = p + data(name, 'Blink.key')
    delta = np.zeros_like(p)
    effect = np.zeros_like(p)
    moves = np.zeros((2, 2))
    for i in range(2):
        soften(closed, i, delta)
    for i, k in enumerate(EYES):
        iris, cap = regions(i)
        side = (1, -1)[i]
        head, eye, _, _ = parts(closed + delta, i)
        x, y, z = eye.reshape(-1, 3).T
        gap = (z - surf(head, x, y)[0]).reshape(37, 115)
        # Recover part of the buried depth while the aperture is still open.
        advance = nd.gaussian_filter1d(np.clip(-gap.max(0), 1.3, 3.55), 4)*.725
        for span in (slice(k, k + 6015), cap):
            effect[span, 2] = np.interp(side*p[span, 0], side*eye[18, :, 0], advance)
        _, white, pigment, _ = parts(p, i)
        radius = np.linalg.norm(p[cap, :2] - pigment[0].mean(0)[:2], axis=1)
        delta[cap, 2] -= .85*smooth(5.96, 1.55, radius)
        effect[iris, 2] += .17
        effect[cap, 2] += .12 - .38*smooth(5.1, 1.95, radius)
        effect[iris, 2] += .125
        effect[cap, 2] += .18

        # Keep the iris and transparent cap together at supported glance weights.
        down = parts(data(name, 'Look down.key'), i)[2]
        for j, label in enumerate(('Gaze', 'Look leftward')):
            gaze = parts(data(name, label + '.key'), i)[2]
            for w in (.25, .5, .75, 1.):
                for drop in (0., .5, 1.):
                    x, y, z = (pigment + w*gaze + drop*down).reshape(-1, 3).T
                    surface, inside = surf(white, x, y)
                    distance = (z - surface)[inside].min()
                    moves[j, i] = max(moves[j, i], (.09 - distance)/w)
    np.savetxt(Path(name) / 'moves', moves*.001)
    (delta*.001).tofile(Path(name) / 'shift')
    (effect*.001).tofile(Path(name) / 'effect')


if __name__ == '__main__':
    for name in sys.argv[1:]:
        solve(name)
