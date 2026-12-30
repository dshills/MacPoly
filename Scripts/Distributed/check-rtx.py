#!/usr/bin/env python3
"""Gate the four 96 × 64 Chart films from a CUDA/OptiX worker against geometry and M1.

Usage: python3 Scripts/Distributed/check-rtx.py <folder>
Exit 0 for a passing chart, 1 for a failed gate, 2 for missing or malformed inputs.
This check does not qualify other scenes, motion or mixed-device scheduling.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import struct

from compare import PIXEL, compare

FIXTURES = Path(__file__).resolve().parents[2] / "Fixtures" / "Distributed"
CHART = "b606ace55bc3cf4a6c4b067346b7f0d4804320be75fe8aebeb5bdd17ecf92a88"
M1 = "fa9fa6627fc15b8122fb636af811839cb5745ed5f4b61475628fb1d06e5d7116"
# Two rectangles wholly inside the lit objects, away from their silhouettes.
LIT = [(10, 19, 20, 24), (66, 19, 20, 24)]
EDGE_PIXELS = 1.0
LIMIT = 2e-5


def checked_bytes(path, expected):
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != expected:
        raise ValueError(f"Fixture digest changed: {path}")
    return data


def cross(p, a, b):
    return (a[0] - p[0]) * (b[1] - p[1]) - (a[1] - p[1]) * (b[0] - p[0])


def texture_at(pixels, uv):
    """The chart's 2 × 2 texture has binary primaries, identical in linear and sRGB."""
    x, y = (2 * v - 0.5 for v in uv)
    left, top = math.floor(x), math.floor(y)
    dx, dy = x - left, y - top
    rgb = [0., 0., 0.]
    for i, wx in [(left, 1 - dx), (left + 1, dx)]:
        for j, wy in [(top, 1 - dy), (top + 1, dy)]:
            texel = pixels[2 * (j % 2) + (i % 2)]
            for k in range(3):
                rgb[k] += texel[k] / 255 * wx * wy
    return (*rgb, 1.)


def references(scene, chart):
    """Project the two frontoparallel cards analytically at pixel centers.

    Both are at constant Z under an identity view. Screen-space area ratios
    therefore give the actual object-space barycentrics, including the mirror.
    """
    def blob(key, fmt):
        return list(struct.iter_unpack(fmt, checked_bytes(chart / "blobs" / key, key)))

    mesh = scene["meshes"][0]
    vertices = blob(mesh["positions"], "<3f")
    uv = blob(mesh["uvs"], "<2f")
    normals = blob(mesh["normals"], "<3f")
    indices = blob(mesh["indices"], "<3I")
    pixels = blob(scene["materials"][0]["texture"]["rgba"], "<4B")
    width, height = scene["width"], scene["height"]
    projection = scene["camera"]["projection"]
    triangles = []
    for instance, obj in enumerate(scene["instances"], 1):
        m = obj["transform"]
        xy = []
        for x, y, z in vertices:
            depth = -(z + m[14])
            sx = (m[0] * x + m[12]) * projection[0] / depth
            sy = (m[5] * y + m[13]) * projection[5] / depth
            xy.append((width * (1 + sx) / 2, height * (1 - sy) / 2))
        for primitive, tri in enumerate(indices, 1):
            a, b, c = (xy[i] for i in tri)
            area = cross(a, b, c)
            edges = [(b, c), (c, a), (a, b)]
            altitudes = [abs(area) / math.dist(p, q) for p, q in edges]
            triangles.append((instance, primitive, tri, area, edges, altitudes))

    zero = (0.,) * 4
    for y in range(height):
        for x in range(width):
            pos = (x + .5, y + .5)
            for instance, primitive, tri, area, edges, heights in triangles:
                weights = [cross(pos, a, b) / area for a, b in edges]
                margin = min(w * d for w, d in zip(weights, heights))
                if margin < -EDGE_PIXELS:
                    continue
                # Suppress ambiguous edge pixels on either side of each triangle.
                if margin <= EDGE_PIXELS:
                    break
                tex = [sum(w * uv[i][k] for w, i in zip(weights, tri)) for k in range(2)]
                # Mirroring X leaves the authored +Z normal facing the camera.
                normal = [sum(w * normals[i][k] for w, i in zip(weights, tri)) for k in range(3)]
                yield x, y, (instance, primitive, *weights[1:]), (*normal, 1.), texture_at(pixels, tex)
                break
            else:
                yield x, y, zero, zero, zero


def diagnostics(folder, scene, chart):
    films = {}
    hashes = {}
    count = scene["width"] * scene["height"]
    for name in ("ids", "albedo", "normals"):
        file = folder / (name + ".rgba")
        with file.open("rb") as stream:
            data = stream.read(count * PIXEL.size + 1)
        if len(data) != count * PIXEL.size:
            raise ValueError(f"Wrong film size: {file}")
        hashes[name] = hashlib.sha256(data).hexdigest()
        films[name] = list(PIXEL.iter_unpack(data))
        if not all(math.isfinite(v) for pixel in films[name] for v in pixel):
            raise ValueError(f"Nonfinite component: {file}")

    groups = {}
    errors = {name: dict(limit=tol, failed_pixels=0, maximum=0.)
              for name, tol in [("identifiers", 0), ("hit_flags", 0), ("barycentrics", LIMIT),
                                ("normals", LIMIT), ("albedo", LIMIT)]}

    def measure(name, actual, expected, x, y):
        stats = errors[name]
        delta = max(abs(a - b) for a, b in zip(actual, expected))
        if delta > stats["maximum"]:
            stats.update(maximum=delta, x=x, y=y, actual=actual, expected=expected)
        if delta > stats["limit"]:
            stats["failed_pixels"] += 1

    for x, y, ids, normal, albedo in references(scene, chart):
        i = y * scene["width"] + x
        group = f"instance{ids[0]}_primitive{ids[1]}" if ids[0] else "background"
        groups[group] = groups.get(group, 0) + 1
        measure("identifiers", films["ids"][i][:2], ids[:2], x, y)
        measure("hit_flags", (films["normals"][i][3], films["albedo"][i][3]), (normal[3], albedo[3]), x, y)
        measure("barycentrics", films["ids"][i][2:], ids[2:], x, y)
        measure("normals", films["normals"][i][:3], normal[:3], x, y)
        measure("albedo", films["albedo"][i][:3], albedo[:3], x, y)
    if len(groups) != 5:
        raise ValueError("Missing diagnostic reference coverage")
    return dict(passed=all(not e["failed_pixels"] for e in errors.values()),
                sha256=hashes, checked_pixels=groups, edge_exclusion_pixels=EDGE_PIXELS,
                excluded=count - sum(groups.values()), components=errors)


def check(folder, fixtures=FIXTURES):
    chart = fixtures / "Chart"
    scene = json.loads(checked_bytes(chart / "scene.json", CHART))
    checks = diagnostics(folder, scene, chart)
    paths = [str(fixtures / "M1.rgba"), str(folder / "chart.rgba")]
    beauty = compare(paths, scene["width"], scene["height"], "cross", 64, LIT)
    if beauty["inputs"]["reference"]["sha256"] != M1:
        raise ValueError("M1 reference digest changed")
    return dict(passed=checks["passed"] and beauty["numeric_pass"], scene=CHART,
                diagnostics=checks, beauty=beauty)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", type=Path)
    args = parser.parse_args()
    try:
        report = check(args.folder)
    except (OSError, ValueError) as error:
        parser.error(str(error))
    print(json.dumps(report, allow_nan=False, indent=2))
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
