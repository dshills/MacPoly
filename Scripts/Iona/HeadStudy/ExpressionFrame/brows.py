"""Fit existing Head Study brow tubes from a front photo. Run from the study directory."""
import json
from pathlib import Path
import sys

import cv2
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates
from scipy.spatial import cKDTree

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Waterline"))
from waterline import surf


# The 88th strand on each side has two tip vertices in the outer block.
# Material selection alone misses the hairs sharing the lash material.
STRANDS = np.r_[180436:182018, 191667:195125,
                189059:190641, 195125:198583].reshape(560, 6, 3)


def pigment(folder, mesh):
    marks = json.loads((folder / "reference.json").read_text())
    a, b = sorted([marks["lp"][0], marks["rp"][0]])
    eyes = np.array([a, b])
    iris = np.array([mesh[i:i+80, :2].mean(0) for i in (187299, 178676)])
    dx, dy = np.diff(eyes, axis=0)[0]
    scale = np.hypot(dx, dy) / np.linalg.norm(iris[1] - iris[0])
    transform = np.array([[dx, dy], [dy, -dx]]) / np.linalg.norm(iris[1] - iris[0])

    image = cv2.imread(str(folder / "Front.png"), cv2.IMREAD_GRAYSCALE)
    if image is None or not np.isfinite(scale) or scale <= 0:
        raise ValueError("Expected a front photo and two distinct pupil landmarks")
    # Normalize against the forehead immediately above each brow to distinguish
    # the softer ends from the dense dark peaks under different lights.
    field = gaussian_filter(image.astype(float), 0.84 * scale)
    above = gaussian_filter(field, 2.0 * scale)
    mask = np.zeros_like(image)
    for arc in np.split(np.asarray(marks["brow"]), 2):
        cv2.fillConvexPoly(mask, cv2.convexHull(arc.round().astype(np.int32)), 1)
    light = above[np.maximum(0, np.arange(len(above)) - round(10 * scale))]
    contrast = np.clip(1 - field / np.maximum(light, 1), 0, 1)
    peak = np.clip(np.percentile(contrast[mask == 1], 90), .24, .8)

    def sample(xy):
        uv = (xy - iris.mean(0)) @ transform + eyes.mean(0)
        return map_coordinates(contrast, uv[..., ::-1].transpose(2, 0, 1), order=1)

    return sample, peak


def fit(folder):
    mesh = np.fromfile(folder / "base", "<f8").reshape(199795, 3) * 1000
    hair = mesh[STRANDS]
    center = hair.mean(2)
    radial = hair - center[:, :, None]
    radii = np.linalg.norm(radial, axis=3).mean(2)
    if not (np.all((.03 < radii[:, 1]) & (radii[:, 1] < .22))
            and np.all(radii[:, -1] < .02) and np.all(center[:, 0, 1] > 10)):
        raise ValueError("Unexpected brow tube layout")
    sample, peak = pigment(folder, mesh)
    xy = center[:, :, :2]
    density = np.clip(sample(xy) / peak, 0, 1)
    # Vary effective spacing by feathering crowded roots. Keep their centers
    # anchored to the original skin instead of perturbing attachment positions.
    distance = cKDTree(center[:, 0]).query(center[:, 0], k=2)[0][:, 1]
    rng = np.random.default_rng(43)
    strength = np.clip(.65 * density[:, 0] + .35 * density[:, 1:4].mean(1), 0, 1)
    radius = (.031 + .045 * peak) * (.41 + .66 * strength)
    radius *= np.clip(.62 + distance, .68, 1.05)
    radius *= np.clip(rng.normal(1, .17, len(hair)), .64, 1.35)
    # Give hairs outside the photograph's contour less reach. Follow the
    # existing curved strand in depth, keeping its original tapered sections.
    t = np.linspace(0, 1, 6)
    length = np.clip(.73 + .22 * density[:, -2] + rng.normal(0, .08, len(hair)), .61, 1.04)
    along = 5 * t * length[:, None]
    i = np.minimum(along.astype(int), 4)
    j = np.arange(len(hair))[:, None]
    path = center[j, i] + (center[j, i+1] - center[j, i]) * (along-i)[..., None]
    # Bend some tips into the reference ridge rather than combing all in parallel.
    axis = np.array([0., 1.2])
    bias = np.clip((sample(xy + axis) - sample(xy - axis)) / peak, -.65, .65)
    bend = (.96 * bias.mean(1) + rng.normal(0, .23, len(hair)))[:, None] * t**1.6
    path[:, :, 1] += bend
    # Vary where the first segment emerges, especially in sparse regions.
    # Preserve the original depth profile over the curved forehead so tips
    # cannot cut back into the ridge when redirected.
    surface = mesh[:437*344].reshape(437, 344, 3)[32:100, 35:308]
    z, valid = surf(surface, path[:, :, 0], path[:, :, 1])
    if not valid.all():
        raise ValueError("Brow outside forehead patch")
    surface_z = z.reshape(path.shape[:2])
    clearance = path[:, :, 2] - surface_z
    if np.any(clearance[:, 0] >= 0):
        raise ValueError("Brow roots must be seated under the skin")
    clearance[:, 1] *= np.clip(.45 + .53 * strength + rng.normal(0, .22, len(hair)), .25, 1.)
    path[:, 1:, 2] = surface_z[:, 1:] + np.maximum(
        clearance[:, 1:], [.075, .13, .17, .19, .22])
    width = radius[:, None] * np.array([.69, .92, 1., .69, .34, .07])
    width[:, -1] = np.maximum(width[:, -1], .0025)
    result = path[:, :, None] + radial * (width/radii)[:, :, None, None]
    delta = np.zeros_like(mesh)
    delta[STRANDS] = result - hair
    if not np.isfinite(delta).all() or np.linalg.norm(delta, axis=1).max() >= 7:
        raise ValueError("Invalid brow fit or shift outside the 7 mm study bound")
    (delta / 1000).astype("<f8").tofile(folder / "browshift")
    print(folder, "peak contrast %.3f, mean radius %.3f mm, max move %.3f mm" %
          (peak, radius.mean(), np.linalg.norm(delta, axis=1).max()))


if __name__ == "__main__":
    cv2.setNumThreads(1)
    for name in sys.argv[1:]:
        fit(Path(name))
