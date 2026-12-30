"""Constrained nasal relief for the four fitted Head II studies, in mm.

Local source only. See Scripts/Portrait/CREDIT.md for the CC BY 3.0
Infinite 3D Head Scan by Lee Perry-Smith. Reproject one surface patch,
never the scan's color. The two views do not measure hidden anatomy.
"""
from pathlib import Path
import sys

import cv2
import numpy as np
from scipy.ndimage import (distance_transform_edt, gaussian_filter,
                           gaussian_filter1d, map_coordinates, minimum_filter)


def scan(path):
    # The pinned OBJ is in metres. Tilt to expose the floor of the nose.
    lines = path.read_text().splitlines()
    v = np.array([[float(x) for x in ln.split()[1:]] for ln in lines if ln.startswith("v ")]) * 1000
    t = v[:, 1] + .33 * (v[:, 2] - 53.4) + 36.3
    x = v[:, 0] - .84
    depth = np.full((301, 321), -100.)
    uv = np.stack([x * 4 + 160, t * 4 + 120], -1)
    for line in lines:
        if not line.startswith("f "):
            continue
        vs = [int(item.split("/")[0])-1 for item in line.split()[1:]]
        if np.max(v[vs, 2]) < 3:
            continue
        for index in range(1, len(vs)-1):
            ids = [vs[0], vs[index], vs[index+1]]
            xy, z = uv[ids], v[ids, 2]
            lo = np.maximum(0, np.floor(xy.min(0)).astype(int))
            hi = np.minimum([320, 300], np.ceil(xy.max(0)).astype(int))
            if (lo > hi).any():
                continue
            j, i = np.mgrid[lo[1]:hi[1]+1, lo[0]:hi[0]+1]
            a, b, c = xy
            u, w = b - a, c - a
            det = u[0]*w[1] - u[1]*w[0]
            if abs(det) < 1e-7:
                continue
            r, s = i - a[0], j - a[1]
            m = (r*w[1] - s*w[0])/det
            k = (u[0]*s - u[1]*r)/det
            valid = (m >= 0) & (k >= 0) & (m+k <= 1)
            z0 = z[0] + m*(z[1]-z[0]) + k*(z[2]-z[0])
            depth[j, i] = np.where(valid, np.maximum(z0, depth[j, i]), depth[j, i])

    nearest = distance_transform_edt(depth < 0, return_distances=False, return_indices=True)
    d = depth[tuple(nearest)]
    # Suppress scan-specific asymmetry without creating a mirrored seam.
    return gaussian_filter(.57*d + .43*d[:, ::-1], 4.9)


def profile(file, render=False):
    # All four side views face left against a neutral backdrop. Measure
    # the vertical extent of the tip within a narrow band of the extremum.
    image = cv2.imread(str(file))
    b, g, r = image.astype(float).transpose(2, 0, 1)
    skin = ((r-b > 12) & (r-g > 5) & (r > 38)) | (image.max(2) < 74)
    if render:
        skin = np.max(abs(image.astype(float)-image[:, :1].astype(float)), axis=2) > 14
    h, w = skin.shape
    clean = cv2.morphologyEx(skin.astype(np.uint8), cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
    edge = clean[:, :w//2].argmax(1).astype(float)
    if edge[int(.37*h):int(.57*h)].min() <= 0:
        raise ValueError(f"Unreliable outline in {file}")
    edge = gaussian_filter1d(edge, .002*h)
    first = int(.43*h)
    peak = first + edge[first:int(.528*h)].argmin()
    # Nominal 260 mm portrait crop, used only for size ratios.
    z = (edge[peak] - edge) * (260/h)
    y = (peak - np.arange(h)) * (260/h)
    t = y + .33*z
    band = np.flatnonzero((y > -22) & (y < 34) & (z > -1.75))
    sample = (y > -22) & (y < 34)
    u, v = t[sample][::-1], z[sample][::-1]
    return t[band[0]], t[band[-1]], np.interp(np.arange(-14, 10, .25), u, v)


def ease(t):
    t = np.clip(t, 0, 1)
    return t*t*(3-2*t)


def lookup(d, x, t):
    return map_coordinates(d, [4*t + 120, 4*x + 160], order=1, mode="nearest")


def fit(a, d, above, below, discrepancy):
    grid = a[:437*344].reshape(437, 344, 3)
    x, y, z = grid.transpose(2, 0, 1)
    bridge = grid[155:207, 171]
    _, cy, cz = bridge[np.argmax(bridge[:, 2])]
    r = np.arange(len(x))[:, None]
    t = y - cy + .33*(z-cz)
    height = np.clip(-t[233, 171]/17, .89, 1.16)
    u = t/height
    wing = (x[199, 206] - x[199, 136])/2
    width = np.clip(wing/18.5, .83, 1.13)
    taper = np.clip(1 - (cz-z[232, 171]-14)*.032, .8, 1.05)
    h = x/(width*(1 + (taper-1)*ease((u+13)/12)))

    h /= 1 + .16*np.exp(-((u+6)/6)**2 - (h/11)**4)

    def curve(j):
        return np.interp(t, t[122:262, j][::-1], z[122:262, j][::-1])

    flank = (curve(220) + curve(122))/2
    center = curve(171)
    upper = np.clip(above/5, .72, 1.45)
    lower = np.clip(-below/4.8, .72, 1.45)
    tt = (u + 1.35)/(lower + (upper-lower)*ease((u+4)/6))
    peak = cz - .22 + (lookup(d, 0*h, tt) - 53.1)*height
    core = center + .92*(peak-center)*ease((t+19)/7)*ease((15-t)/9)

    # Register each folded edge to the existing opening. The bridge and
    # the rim have different slopes, so use a separate lateral coordinate.
    socket = -.5*(t[210, 190] + t[210, 152])
    ext = ease((abs(h)-1)/6)*ease((7-u)/10)
    w = u + np.clip(socket/height-10, 0, 3.3)*ext
    hub, edge, apex = lookup(d, h, w), lookup(d, 0*h + 23, w), lookup(d, 0*h, w)
    depth = np.clip((core-flank)/np.maximum(apex-edge, 5), .6, 1.25)
    target = core + (hub-apex)*depth
    arc = np.exp(-((abs(h)-14.9)/4.2)**2 - ((w+10)/4.9)**2)
    pocket = np.exp(-((abs(h)-8.5)/3.7)**2 - ((w+10.4)/3.2)**2)
    target += 2.1*arc - pocket*(.85 + .45*np.maximum(0, target-z))
    mask = (ease((u+21)/7)*ease((24-u)/13)*ease((23.5-abs(h))/6)
            * ease((z-53)/8)*ease((r-118)/24)*ease((260-r)/18))
    dz = gaussian_filter(10*np.tanh((target-z)*mask/10), [2.7, 1.55])
    rise = ease((above-below-6)/6)
    roof = np.exp(-((abs(h)-9.5)/5.5)**2 - ((w+10.3)/5.3)**2)
    dy = (2.25 + .48*rise)*roof - .75*arc
    delta = np.zeros_like(a)
    field = delta[:437*344].reshape(grid.shape)
    field[:, :, 2] = dz
    field[:, :, 1] = -.24*dz + gaussian_filter(mask*dy, [2.6, 1.4])
    # Only give the scan room to move the silhouette where the reference
    # actually disagrees. Preserve the lateral cartilage in either case.
    admit = ease((discrepancy - .25)/.55)
    field *= (admit + (1-admit)*ease((abs(h)-2)/6))[:, :, None]
    return .91*delta


def normals(p):
    grid = p[:437*344].reshape(437, 344, 3)[85:292, 72:274]
    a, b = grid[:-1], grid[1:]
    c, d = np.roll(b, 1, axis=1), np.roll(a, 1, axis=1)
    return np.stack([np.cross(b-a, d-a), np.cross(d-c, b-c),
                     np.cross(c-b, a-b), np.cross(a-d, c-d)])


def constrain(a, delta):
    # Test both diagonals and soften the correction near squeezed cells.
    field = delta[:437*344].reshape(437, 344, 3)[85:292, 72:274]
    before = normals(a)
    area = (before*before).sum(-1)
    for _ in range(36):
        projected = (before*normals(a+delta)).sum(-1)/area
        if projected.min() > .45:
            return delta
        weight = 1/np.maximum(1, (1-projected.min(0))/.54)
        pad = np.pad(weight, ((1, 0), (0, 0)), mode="edge")
        field *= gaussian_filter(minimum_filter(pad, (13, 9)), (4, 3))[:, :, None]
    raise ValueError("Unsafe compression at nose")


if __name__ == "__main__":
    src = Path(sys.argv[1])
    depth = scan(Path(sys.argv[2]))
    for name in sys.argv[3:]:
        a = np.fromfile(Path(name)/"base", "d").reshape(199795, 3)*1000
        above, below, original = profile(src/"Reference"/(name+"-Side.png"))
        _, _, baseline = profile(src/"Portraits"/name/"Profile.png", render=True)
        discrepancy = np.mean(abs(original-baseline))
        delta = constrain(a, fit(a, depth, above, below, discrepancy))
        size = np.linalg.norm(delta, axis=1)
        if not np.isfinite(size).all() or not 0 < size.max() < 14:
            raise ValueError(f"Unsafe displacement in {name}")
        print(name, "rim support", above, below, "maximum shift (mm)", size.max(), flush=True)
        (.001*delta).tofile(Path(name)/"ridge")
