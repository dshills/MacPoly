"""Analyze the four neutral Watch EXRs. No rendering or Blender application required."""
import argparse
import json
from pathlib import Path

import numpy as np
import OpenEXR

from challenge_controls import TRIALS, compare
from studio_compare import read
from verify import require

W, H = 800, 560


def projection(scene):
    """Label visible surfaces using the frozen triangles and a 36 mm horizontal sensor."""
    forward, up = np.array(scene["forward"]), np.array(scene["up"])
    right = np.cross(forward, up)
    basis = np.stack((right, -up, forward), axis=1)
    require(np.allclose(basis.T @ basis, np.eye(3)), "Camera basis")
    focal = scene["focal"] * W / 36
    owner = np.full(H*W, -1, dtype=int)
    depth = np.full(H*W, np.inf)
    normals = np.zeros((H*W, 3))
    for label, obj in enumerate(scene["objects"]):
        xyz = (np.array(obj["points"]) - scene["at"]) @ basis
        triangles = np.column_stack((xyz, obj["normals"]))[np.array(obj["indices"]).reshape(-1, 3)]
        near = 0.1
        keep = triangles[:, :, 2] > near
        # The studio floor extends behind the camera. Clip crossing triangles.
        clipped = []
        for tri in triangles[keep.any(axis=1) & ~keep.all(axis=1)]:
            points = []
            for a, b in zip(tri, np.roll(tri, -1, axis=0)):
                if a[2] > near:
                    points.append(a)
                if (a[2] > near) != (b[2] > near):
                    points.append(a + (b-a)*((near-a[2])/(b[2]-a[2])))
            clipped.extend([points[0], p, q] for p, q in zip(points[1:], points[2:]))
        triangles = triangles[keep.all(axis=1)]
        if clipped:
            triangles = np.concatenate((triangles, clipped))
        xy = triangles[:, :, :2] * focal / triangles[:, :, 2:3] + [W/2-0.5, H/2-0.5]
        lo = np.maximum(np.ceil(xy.min(axis=1)).astype(int), 0)
        hi = np.minimum(np.floor(xy.max(axis=1)).astype(int), [W-1, H-1])
        sizes = np.maximum(hi-lo+1, 0)
        counts = sizes.prod(axis=1)
        ends = counts.cumsum()
        # Batch the integer pixel centers in each projected bounding box.
        start = 0
        while start < len(counts):
            offset = ends[start-1] if start else 0
            end = np.searchsorted(ends, offset + W*H, side="right")
            ids = np.arange(start, end).repeat(counts[start:end])
            index = np.arange(len(ids)) - (ends[ids] - counts[ids] - offset)
            y, x = np.divmod(index, sizes[ids, 0])
            y += lo[ids, 1]
            x += lo[ids, 0]
            a, b, c = xy[ids].transpose(1, 2, 0)
            u, v, p = b-a, c-a, np.stack((x, y))-a
            det = u[0]*v[1] - u[1]*v[0]
            with np.errstate(invalid="ignore", divide="ignore"):
                s = (p[0]*v[1] - p[1]*v[0])/det
                t = (u[0]*p[1] - u[1]*p[0])/det
            hit = (s >= -1e-9) & (t >= -1e-9) & (s+t <= 1.000000001)
            pixel = y[hit]*W+x[hit]
            w = np.column_stack((1-s[hit]-t[hit], s[hit], t[hit]))
            weights = w / triangles[ids[hit], :, 2]
            z = 1 / weights.sum(axis=1)
            np.minimum.at(depth, pixel, z)
            nearest = z == depth[pixel]
            owner[pixel[nearest]] = label
            normals[pixel[nearest]] = np.einsum("ij,ijk->ik", weights[nearest],
                                                triangles[ids[hit][nearest], :, 3:])
            start = end
    require((owner >= 0).all(), "Unclassified camera sample")
    y, x = np.indices((H, W))
    rays = (x[..., None]+.5-W/2)/focal*right - (y[..., None]+.5-H/2)/focal*up + forward
    position = scene["at"] + rays*depth.reshape(H, W, 1)
    distance = depth.reshape(H, W)*np.linalg.norm(rays, axis=2)
    normals /= np.linalg.norm(normals, axis=1, keepdims=True)
    require(np.isfinite(normals).all(), "Missing surface normal")
    n = normals.reshape(H, W, 3)
    reflected = rays - 2*(rays*n).sum(axis=2, keepdims=True)*n
    aligned = np.zeros((H, W), dtype=bool)
    for light in scene["lights"]:
        axis, vertical = np.array(light["forward"]), np.array(light["up"])
        horizontal = np.cross(axis, vertical)
        dot = reflected @ axis
        with np.errstate(invalid="ignore", divide="ignore"):
            t = ((light["at"] - position) @ axis) / dot
            offset = position - light["at"] + reflected*t[..., None]
            aligned |= ((dot < 0) & (t > 0) & (abs(offset @ horizontal) <= light["width"]/2)
                        & (abs(offset @ vertical) <= light["height"]/2))
    return owner.reshape(H, W), distance, aligned


def analyze(folder):
    # Validate the actual render receipts, sample ranges and frozen scene digest.
    controls = compare("Watch", folder)
    scene = json.loads((folder / "Watch.json").read_text())
    owner, depth, aligned = projection(scene)
    names = [obj["name"] for obj in scene["objects"]]
    frames, depth_checks = {}, []
    for engine, trials in TRIALS.items():
        frames[engine] = []
        for trial in trials:
            path = folder / f"{engine}-256-{trial}.exr"
            frames[engine].append(read(path)[0].astype(np.float64))
            if engine == "macpoly":
                measured = OpenEXR.File(str(path), separate_channels=True).channels()["ViewLayer.Depth.Z"].pixels
                median, p90 = np.percentile(abs(measured-depth), [50, 90])
                require(median < 0.0001 and p90 < 0.001, "Projection disagrees with saved depth")
                depth_checks.append(dict(median=median, p90=p90))

    c1, c2 = frames["cycles"]
    m1, m2 = frames["macpoly"]
    reference = (c1+c2)/2
    first, second = m1-c1, m2-c2
    gap = ((first+second)/2)**2
    # Average split dot products across both possible matchings. The same
    # estimate follows by subtracting the noise power of both pair means.
    repeat = (first*second + (m1-c2)*(m2-c1))/2
    noise = ((m1-m2)**2 + (c1-c2)**2)/4
    require(np.allclose(repeat, gap-noise, rtol=1e-10, atol=1e-14), "Split calculation")
    total = float(repeat.sum())
    require(total > 0, "No positive frame-wide excess above sampling variation")
    interior = np.ones_like(aligned)
    for i in range(-2, 3):
        for j in range(-2, 3):
            interior &= owner == np.roll(owner, (i, j), axis=(0, 1))
    interior[:2] = interior[-2:] = interior[:, :2] = interior[:, -2:] = False

    def metrics(mask):
        pixels = int(mask.sum())
        if not pixels:
            return None
        base = reference[mask]
        bias = [float(delta[mask].mean()/base.mean()) for delta in (first, second)]
        return dict(pixels=pixels, alignedPixels=int(aligned[mask].sum()),
                    splitBias=bias, bias=sum(bias)/2, repeatShare=float(repeat[mask].sum()/total),
                    relativeMSE=float(gap[mask].sum()/(base**2).sum()))

    regions = {}
    for i, name in enumerate(names):
        mask = owner == i
        if mask.any():
            regions[name] = dict(all=metrics(mask), interior=metrics(mask & interior),
                                 aligned=metrics(mask & aligned))
    # Rank complete non-overlapping tiles separately in each split.
    def peak(delta):
        tile = 32
        means = delta[:H//tile*tile].reshape(H//tile, tile, W//tile, tile, 3).mean(axis=(1, 3, 4))
        iy, ix = np.unravel_index(abs(means).argmax(), means.shape)
        y, x = int(iy)*tile, int(ix)*tile
        mask = np.zeros_like(aligned)
        mask[y:y+tile, x:x+tile] = True
        parts = {names[i]: int(n) for i, n in enumerate(np.bincount(owner[mask])) if n}
        return dict(x=x, y=y, size=tile, parts=parts, **metrics(mask))

    return dict(controls=controls, depthErrors=depth_checks, repeatFraction=total/float(gap.sum()),
                relativeRepeatRMS=float(np.sqrt(total/(reference**2).sum())),
                interior=metrics(interior), aligned=metrics(aligned), objects=regions,
                peakTiles=[peak(first), peak(second)])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path, help="Original pair-Watch directory with EXRs and receipts")
    args = parser.parse_args()
    print(json.dumps(analyze(args.folder.resolve()), indent=2, allow_nan=False))
