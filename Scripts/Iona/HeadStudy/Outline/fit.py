"""Measure the two frontal silhouettes of a previously fitted Crown study.

Calibrated to this four-portrait gallery with neutral backgrounds and visible ears.
Inputs are image pixels, metric head coordinates and CPU Vision pupil/face points.
No person-specific parameters or landmark picking. Dimensions below are in mm.
"""
import json
from pathlib import Path
import sys

import cv2
import numpy as np
from scipy.interpolate import LinearNDInterpolator, PchipInterpolator
from scipy.ndimage import gaussian_filter1d


def ease(x):
    t = np.clip(x, 0, 1)
    return t * t * (3 - 2 * t)


def outline(path, landmarks):
    image = cv2.imread(str(path)).astype(float)
    left, right = sorted([landmarks['rp'][0], landmarks['lp'][0]], key=lambda p: p[0])
    eye = (left + right) / 2
    height = landmarks['edge'][:, 1].max() - eye[1]
    # The camera distance and resolution differ. Register roll at the pupils
    # and normalize both to a nominal eye-to-chin height, not an absolute scan.
    scale = height / 108
    dx = (right - left) / np.linalg.norm(right - left)
    radius = np.arange(0, 120, .2)
    down = np.arange(-27, 134)
    results = []
    for sign in (-1, 1):
        across = radius[:, None] * dx * sign
        vertical = down[:, None] * dx[::-1] * [-1, 1]
        coords = eye + across[None] * scale + vertical[:, None] * scale
        i, j = coords.round().astype(int).transpose(2, 0, 1)
        pixels = image[j.clip(0, image.shape[0]-1), i.clip(0, image.shape[1]-1)]
        # Estimate the background independently on each side of every row.
        bg = np.median(pixels[:, -40:], 1)
        delta = np.linalg.norm(pixels - bg[:, None], axis=2)
        solid = cv2.blur((delta > 24).astype('f'), (12, 3)) > .68
        if not solid[32:137].any(axis=1).all():
            raise ValueError(f"Unreliable silhouette for {path}")
        results.append(radius[len(radius) - 1 - np.argmax(solid[:, ::-1], axis=1)])
    return gaussian_filter1d(np.mean(results, axis=0), 1.2)


def median(z, low, high):
    return np.median(z[low+27:high+28])


def lobe_edge(z):
    return np.argmin(np.gradient(z)[63:90]) + 36


def ears(points, grid, ref, old):
    # Reach and separation at eye level, and drop at the ear-to-jaw step.
    lobe = np.clip((lobe_edge(ref) - lobe_edge(old)) * .72, 0, 6.3)
    span = np.clip(median(ref - old, 7, 31) * 1.01, -3, 5.5)
    field = np.zeros_like(points)
    for sign, start in [(1, 159517), (-1, 166969)]:
        skin = grid[79:315].reshape(-1, 3)
        skin = skin[sign * skin[:, 0] > 42]
        surface = LinearNDInterpolator(skin[:, 1:], skin[:, 0] * sign)
        ear = points[start:start+7452].reshape(69, 108, 3)
        x, y, z = ear.transpose(2, 0, 1)
        cy = (y.max() + y.min()) * .5
        cz = (z.max() + z.min()) * .5
        # A small correction for excess slant following the rolled rim.
        tilt = -np.polyfit(y[17], z[17], 1)[0]
        new = ear.copy()
        new[:, :, 1] -= lobe * ease((cy + 8 - y) / 30)
        new[:, :, 2] += (y - cy) * np.clip(tilt - .24, 0, .24) - (z - cz) * .055
        before = surface(ear[:, :, 1:])
        after = surface(new[:, :, 1:])
        depth = x * sign - before
        root = max(0, depth[0].max() + 1.25)
        # The first loop is an open attachment. Index-based easing can invert
        # the folded underside. Ease in physical distance from the skull.
        mix = ease((depth - max(0, depth[0].max())) / 15)
        taper = ease((cy - y + 1) / 26) * np.clip(
            (np.median(old[62:68]) - np.median(old[90:95]) - 8) * .55, 0, 3.2)
        dx = after - before - root + mix * (span + root - taper + before - after)
        new[:, :, 0] += sign * dx
        if not np.isfinite(new).all() or np.min(after[0] - new[0, :, 0] * sign) < 1.24:
            raise ValueError("Ear root missed the temple surface")
        field[start:start+7452] = (new - ear).reshape(-1, 3)
    return field


def mandible(points, grid, ref, old):
    gap = ref - old
    angle = np.clip(median(gap, 65, 74), -1.6, 2)
    jaw = np.clip(median(gap, 80, 91) * .87, -2, 4.25)
    throat = np.clip(median(gap, 97, 102) * 1.12, -2, 5)
    slope = np.clip((median(ref, 105, 109) - median(ref, 97, 100)) * .13, -.18, .12)
    end = np.clip((median(ref, 102, 107) + 15*slope - median(old, 118, 121)) * .84, -5.5, 3)
    # Follow the mesh loops around the angle of the jaw. A hard change in
    # derivative here gives the face a visible shelf in three-quarter view.
    r = np.arange(437)[:, None]
    width = PchipInterpolator(
        [0, 251, 300, 342, 355, 368, 397, 414, 436],
        [0, 0, angle, jaw, jaw, throat, end, 0, 0])(r)
    width = gaussian_filter1d(width, 11, axis=0) * ease((r-240)/34) * ease((419-r)/14)
    field = np.zeros_like(points)
    x = grid[:, :, 0]
    view = field[:437*344].reshape(grid.shape)
    view[:, :, 0] = np.sign(x) * ease((abs(x) - 7) / 42) * width
    return field


def verify(grid, displacement):
    def normals(p):
        a, b = p[:-1], p[1:]
        c, d = np.roll(b, 1, axis=1), np.roll(a, 1, axis=1)
        return np.concatenate([np.cross(b-a, d-a), np.cross(d-c, b-c)])
    original = normals(grid)
    squared = np.sum(original * original, axis=2)
    for fraction in (.25, .5, .75, 1):
        new = normals(grid + fraction * displacement)
        projection = np.sum(new * original, axis=2)
        if not (projection > .35 * squared).all():
            raise ValueError("Inverted or collapsed patch")


def fit(src, name, marks):
    root = Path(name)
    points = np.fromfile(root / 'base', 'd').reshape(199795, 3) * 1000
    grid = points[:437*344].reshape(437, 344, 3)
    images = (f'Reference/{name}-Front.png', f'Portraits/{name}/Front.png')
    ref, old = [outline(src / f, marks[f]) for f in images]
    pinna = ears(points, grid, ref, old)
    jaw = mandible(points, grid, ref, old)
    for start in (159517, 166969):
        patch = slice(start, start+7452)
        verify(points[patch].reshape(69, 108, 3), pinna[patch].reshape(69, 108, 3))
    verify(grid[240:], jaw[:437*344].reshape(grid.shape)[240:])
    (pinna * .001).tofile(root / 'pinna')
    (jaw * .001).tofile(root / 'throat')


if __name__ == '__main__':
    records = {}
    for line in Path('marks').read_text().splitlines():
        path, data = line.split(' ', 1)
        records[path] = {k: np.array(v) for k, v in json.loads(data).items()}
    for actor in sys.argv[2:]:
        fit(Path(sys.argv[1]), actor, records)
