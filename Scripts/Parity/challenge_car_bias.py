"""Trace neutral Hypercar control patches on the CPU. Run inside background Blender."""
import argparse
import json
from pathlib import Path
import sys

import numpy as np
import OpenEXR

sys.path.insert(0, str(Path(__file__).resolve().parent))
from challenge_car_convergence import check_unique, classify, fields, summarize, validate_depth
from challenge_quality import EXTRA, REFERENCE, SCENES, load_frame
from production_cycles import save
from verify import file_hash, require

# Top-left origins of the windows identified in the 256-sample controls.
REGIONS = {"front": (226, 342), "wall": (649, 118)}
W, H = 800, 560


def unit(v):
    return v / np.linalg.norm(v, axis=-1, keepdims=True)


def dot(a, b):
    return np.einsum("...i,...i->...", a, b)


def geometry(scene):
    from mathutils.bvhtree import BVHTree
    points, faces, normals = [], [], []
    for obj in scene["objects"]:
        faces.extend((np.asarray(obj["indices"]).reshape(-1, 3) + len(points)).tolist())
        points.extend(obj["points"])
        normals.extend(obj["normals"])
    tree = BVHTree.FromPolygons(points, faces, all_triangles=True)
    return tree, np.asarray(points), np.asarray(normals), np.asarray(faces)


def first_hit(scene, mesh, mask, depth):
    """Trace exact pinhole centers independently of the screen-space object masks."""
    tree, points, normals, faces = mesh
    f, up, eye = (np.asarray(scene[key]) for key in ("forward", "up", "at"))
    y, x = np.where(mask)
    dx = (x+.5-W/2)[:, None]
    dy = (y+.5-H/2)[:, None]
    rays = unit(f + (dx*np.cross(f, up)-dy*up)*36/(W*scene["focal"]))
    hits = [tree.ray_cast(eye, ray) for ray in rays]
    require(all(hit[2] is not None for hit in hits), "A projected surface was missed")
    distance = np.array([hit[3] for hit in hits])
    require(np.max(abs(distance-depth[mask])) < 1e-4, "Independent ray depth mismatch")
    xyz = eye + depth[mask, None]*rays
    indexes = faces[[hit[2] for hit in hits]]
    a, b, c = points[indexes].transpose(1, 0, 2)
    face = np.cross(b-a, c-a)
    weights = np.stack([dot(np.cross(p-xyz, q-xyz), face) for p, q in ((b,c),(c,a),(a,b))], axis=1)
    n = unit((normals[indexes]*weights[..., None]).sum(axis=1))
    return xyz, -rays, np.where(dot(n, rays)[:, None] > 0, -n, n)


def smith(cosine, alpha):
    return (np.sqrt(1 + alpha**2 * (1/np.maximum(cosine, 1e-8)**2-1))-1)/2


def ggx(nv, nl, nh, vh, roughness, metal):
    """Isotropic single-scattering conductor with correlated masking and Schlick reflectance."""
    alpha = roughness**2
    density = alpha**2 / (np.pi * (1+(alpha**2-1)*nh**2)**2)
    visibility = 1 / (1+smith(nv, alpha)+smith(nl, alpha))
    fresnel = metal + (1-metal)*(1-vh)**5
    return np.where(nl > 0, density*visibility*fresnel/(4*nv), 0)


def illuminate(tree, hit, panel, side, roughness, metal):
    """Uniform midpoint area quadrature with a CPU occlusion ray per contributing cell."""
    xyz, view, n = hit
    forward, up = (np.asarray(panel[k]) for k in ("forward", "up"))
    grid = (np.arange(side)+0.5)/side-0.5
    u, v = np.meshgrid(grid*panel["width"], grid*panel["height"])
    emitters = panel["at"] + u.reshape(-1, 1)*np.cross(forward, up) + v.reshape(-1, 1)*up
    flux = np.asarray(panel["color"]) * panel["watts"] / np.pi
    values = []
    for start in range(0, len(xyz), 64):
        idx = slice(start, start+64)
        point, normal, eye = (v[idx, None, :] for v in (xyz, n, view))
        delta = emitters-point
        d = np.linalg.norm(delta, axis=-1)
        light = delta/d[..., None]
        half = unit(light+eye)
        nl, nv = dot(normal, light), dot(normal, eye)
        brdf = ggx(nv, nl, dot(normal, half), dot(eye, half), roughness, metal)
        power = brdf*np.maximum(-dot(light, forward), 0)/d**2
        for i, j in zip(*np.nonzero(power)):
            ray = light[i, j]
            if tree.ray_cast(point[i, 0]+ray*5e-5, ray, d[i,j]-1e-4)[0] is not None:
                power[i,j] = 0
        values.append(power.mean(axis=1)[:, None]*flux)
    return np.concatenate(values)


def gain(nv, roughness, metal):
    """Evaluate the path tracer's multiple-scattering model without its lookup table.

    Integrate unit-Fresnel GGX over half vectors with density D(h) cos(theta_h).
    For a fixed view the reflected solid angle contributes a 4 (v dot h) Jacobian.
    """
    alpha = roughness**2
    u = (np.arange(192)+0.5)/192
    nh = 1/np.sqrt(1+alpha**2*u/(1-u))
    hx = np.sqrt(1-nh**2)*np.cos(2*np.pi*(np.arange(128)[:, None]+0.5)/128)

    def reflected(c):
        vh = np.sqrt(1-c*c)*hx + c*nh
        nl = 2*vh*nh-c
        return np.mean(np.where(nl > 0, vh/(nh*c*(1+smith(c, alpha)+smith(nl, alpha))), 0))

    angles = np.linspace(0.001, 1, 128)
    energy = np.array([reflected(c) for c in angles])
    avg = np.mean(np.interp(np.sqrt(u), angles, energy))
    loss = 1/np.interp(nv, angles, energy)-1
    tint = metal+(1-metal)/21
    return 1+tint*avg*loss/(1-tint*(1-avg))


def mirror_targets(scene, tree, hit):
    """Diagnostic central mirror direction only. Ignore non-mesh panel intersections."""
    xyz, view, n = hit
    rays = 2*dot(view, n)[:, None]*n-view
    ends = np.cumsum([len(o["indices"])//3 for o in scene["objects"]])
    labels = [o["name"] for o in scene["objects"]]+["miss"]
    counts = {}
    for point, direction in zip(xyz, rays):
        index = tree.ray_cast(point+direction*5e-5, direction)[2]
        key = labels[-1 if index is None else np.searchsorted(ends, index, side="right")]
        counts[key] = counts.get(key, 0)+1
    return counts


def estimate(scene, mesh, depth, mask):
    hit = first_hit(scene, mesh, mask, depth)
    nv = dot(hit[1], hit[2])
    material = scene["objects"][0]
    roughness, metal = material["rough"], material["color"][0]
    require(np.min(nv) > 0.001, "Grazing ray outside gain grid")
    correction = gain(nv, roughness, metal)[:, None]
    result = dict(mirrorHits=mirror_targets(scene, mesh[0], hit), meanGain=float(correction.mean()))
    for count in (8, 16):
        panels = {p["name"]: illuminate(mesh[0], hit, p, count, roughness, metal) for p in scene["lights"]}
        total = sum(panels.values())
        result[str(count)] = dict(singleScatter=total.mean(axis=0).tolist(),
                                  compensated=(correction*total).mean(axis=0).tolist(),
                                  byPanel={k: float((v*correction).mean()) for k, v in panels.items()})
    coarse, fine = (np.mean(result[k]["compensated"]) for k in ("8", "16"))
    require(fine > 0 and abs(coarse/fine-1) < 0.05, "Panel quadrature unstable")
    return result


def sample_stats(data, mask, totals):
    info = summarize(data, mask, totals)
    reference = data["reference"][mask]
    delta = (data["first"][mask]+data["second"][mask])/2
    info["cyclesRGB"] = reference.mean(axis=0).tolist()
    info["macRGB"] = (reference+delta).mean(axis=0).tolist()
    return info


def window(origin, size):
    x, y = origin
    require(0 <= x <= W-size and 0 <= y <= H-size and size > 0, "Out of frame")
    mask = np.zeros((H, W), dtype=bool)
    mask[y:y+size, x:x+size] = True
    return mask


def analyze(original, delivery):
    signature = SCENES["Hypercar"][2]
    for folder in (original, delivery):
        require(file_hash(folder/"Hypercar.json") == signature, "Unexpected reference geometry or lighting")
    scene = json.loads((original/"Hypercar.json").read_text())
    names, owner, depth, interior = classify(scene)
    require(all(o["color"] == [0.45]*3 and o["metal"] == 1 and o["rough"] == 0.45 for o in scene["objects"]),
            "Expected neutral GGX metal")
    mesh = geometry(scene)
    receipts, seen = {}, set()

    def load(folder, engine, trials):
        images = []
        for index in trials:
            frame, info = load_frame(folder, "Hypercar", engine, 1024, index)
            check_unique(frame, seen)
            key = f"{engine}-1024-{index}"
            if engine == "macpoly":
                image = OpenEXR.File(str(folder/(key+".exr")), separate_channels=True)
                info["depth"] = validate_depth(depth, image.channels()["ViewLayer.Depth.Z"].pixels, interior)
            receipts[f"{folder.name}/{key}"] = info
            images.append(frame)
        return images

    refs = load(original, "cycles", REFERENCE)
    values = {name: fields(*load(folder, "macpoly", EXTRA["Hypercar"][1024]), *refs)
              for name, folder in [("original", original), ("delivery", delivery)]}
    regions = {}
    for name, origin in REGIONS.items():
        for size in (128, 32):
            corner = [v+(128-size)//2 for v in origin]
            roi = window(corner, size)
            totals = {key: {k: float(f[k][roi].sum()) for k in ("mac", "cycles", "repeat", "gap")}
                      for key, f in values.items()}
            require(all(t["repeat"] > 0 and t["mac"] > 0 for t in totals.values()), "No measurable excess")
            parts = {}

            def stats(mask):
                return {key: sample_stats(f, mask, totals[key]) for key, f in values.items()}

            for label in np.unique(owner[roi]):
                surface = names[label]
                mask = roi & (owner == label)
                part = parts[surface] = dict(all=stats(mask))
                core = mask & interior
                if core.any():
                    part["interior"] = stats(core)
                    if size == 32 and surface != "Background":
                        direct = part["direct"] = estimate(scene, mesh, depth, core)
                        stats32 = part["interior"]["delivery"]
                        direct["combinedGap"] = float(np.mean(stats32["macRGB"])-np.mean(stats32["cyclesRGB"]))
                        fine = direct["16"]
                        direct["gainContribution"] = float(np.mean(fine["compensated"])-np.mean(fine["singleScatter"]))
            regions[f"{name}{size}"] = dict(origin=corner, whole=stats(roi), parts=parts)
    return dict(sceneSHA256=signature, frames=receipts, regions=regions)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("original", type=Path)
    parser.add_argument("delivery", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args(sys.argv[sys.argv.index("--")+1:])
    save(args.output, analyze(args.original.resolve(), args.delivery.resolve()))
