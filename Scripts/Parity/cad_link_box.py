#!/usr/bin/env python3
"""Write the made-up MacCad snapshots that the Live Link panel test links.

cad_link_box.py [--check]   Fixtures/Parity/cad/Before.cadlink and Teal.cadlink; --check compares only.

A box with a round hole, a six-sided dial that rises and turns in the hole, and a pad whose top can be sculpted.
Teal is a later revision of the same assembly: the box is 20 mm wider, teal and more metallic. No real product is in it.
"""
import json
import math
import pathlib
import sys

FOLDER = pathlib.Path(__file__).resolve().parents[2] / "Fixtures/Parity/cad"
LINK = "B0C5B0C5-0000-4000-8000-000000000001"
SOURCE = "b0c5b0c5-0000-4000-8000-000000000002"
BOX = "B0C5B0C5-0000-4000-8000-00000000000A"
DIAL = "B0C5B0C5-0000-4000-8000-00000000000B"
PAD = "B0C5B0C5-0000-4000-8000-00000000000C"
DEPTH, HEIGHT, HOLE = 50.0, 20.0, 12.0  # mm
FRAMES, RATE = 49, 24


def flat(points, digits=6):
    return [round(value, digits) + 0.0 for point in points for value in point]


def part(ident, name, points, faces, finish, sculpt=None):
    color, metallic, roughness = finish
    result = {"id": ident, "name": name, "editable": sculpt is not None, "positions": flat(points),
              "indices": [index for face in faces for index in face],
              "finish": {"color": color, "metallic": metallic, "roughness": roughness, "opacity": 1}}
    if sculpt:
        result["sculpt"] = sculpt
    return result


def rings(outer, inner):
    """A closed solid with a hole: four rings of points, joined all the way round. Both rings run counterclockwise."""
    n = len(outer)
    points = [(x, y, z) for z in (0.0, HEIGHT) for ring in (outer, inner) for x, y in ring]
    lower_out, lower_in, upper_out, upper_in = (k * n for k in range(4))
    faces = []
    for i in range(n):
        j = (i + 1) % n
        for a, b in ((lower_out, upper_out), (upper_out, upper_in), (upper_in, lower_in), (lower_in, lower_out)):
            faces += [(a + i, a + j, b + j), (a + i, b + j, b + i)]
    return points, faces


def box(width, center):
    cx, cy = center
    corners = [(0.0, 0.0), (width, 0.0), (width, DEPTH), (0.0, DEPTH)]
    turn = 2 * math.pi
    around = sorted({round(k * turn / 48, 12) for k in range(48)} |
                    {round(math.atan2(y - cy, x - cx) % turn, 12) for x, y in corners})
    outer, inner = [], []
    for angle in around:
        c, s = math.cos(angle), math.sin(angle)
        reach = min(((width - cx) / c if c > 1e-9 else -cx / c if c < -1e-9 else math.inf),
                    ((DEPTH - cy) / s if s > 1e-9 else -cy / s if s < -1e-9 else math.inf))
        outer.append((cx + reach * c, cy + reach * s))
        inner.append((cx + HOLE * c, cy + HOLE * s))
    return rings(outer, inner)


def dial(center):
    cx, cy = center
    low, high = 4.0, HEIGHT + 6
    ring = [(cx + 10 * math.cos(k * math.pi / 3), cy + 10 * math.sin(k * math.pi / 3)) for k in range(6)]
    points = [(x, y, z) for z in (low, high) for x, y in ring] + [(cx, cy, low), (cx, cy, high)]
    faces = []
    for i in range(6):
        j = (i + 1) % 6
        faces += [(i, j, 6 + j), (i, 6 + j, 6 + i), (12, j, i), (13, 6 + i, 6 + j)]
    return points, faces


def pad(corner):
    """A cushion of 24 by 34 mm on the box. Its rim stays; the top moves most in the middle."""
    x0, y0 = corner
    nx, ny, width, depth = 13, 17, 24.0, 34.0
    top, basis = [], []
    for row in range(ny):
        for column in range(nx):
            u, v = column / (nx - 1), row / (ny - 1)
            swell = 0.0 if u in (0, 1) or v in (0, 1) else math.sin(math.pi * u) * math.sin(math.pi * v)
            top.append((x0 + u * width, y0 + v * depth, HEIGHT + 2 + 2 * math.sqrt(swell)))
            basis.append([round(swell * share, 9) for share in ((1 - u) * (1 - v), u * (1 - v), (1 - u) * v, u * v)])
    faces = []
    for row in range(ny - 1):
        for column in range(nx - 1):
            a = row * nx + column
            faces += [(a, a + 1, a + nx + 1), (a, a + nx + 1, a + nx)]
    rim = [c for c in range(nx)] + [r * nx + nx - 1 for r in range(1, ny)]
    rim += [(ny - 1) * nx + c for c in range(nx - 2, -1, -1)] + [r * nx for r in range(ny - 2, 0, -1)]
    first = len(top)
    points = top + [(top[i][0], top[i][1], HEIGHT) for i in rim] + [(x0 + width / 2, y0 + depth / 2, HEIGHT)]
    for k, i in enumerate(rim):
        n = (k + 1) % len(rim)
        faces += [(i, first + k, first + n), (i, first + n, rim[n]), (len(points) - 1, first + n, first + k)]
    basis += [[0.0] * 4] * (len(points) - first)
    return points, faces, {"axis": [0, 0, 1], "limitMM": 4, "weights": [round(sum(b), 9) for b in basis],
                           "basis": [value for b in basis for value in b]}


def motion(center):
    """Up 12 mm and once around, then back to rest. Each pose is absolute, from the rest shape."""
    cx, cy = center
    frames = []
    for k in range(FRAMES):
        part_way = k / (FRAMES - 1)
        angle, lift = 2 * math.pi * part_way, 6 * (1 - math.cos(2 * math.pi * part_way))
        c, s = math.cos(angle), math.sin(angle)
        matrix = [c, s, 0, 0, -s, c, 0, 0, 0, 0, 1, 0, cx - c * cx + s * cy, cy - s * cx - c * cy, lift, 1]
        frames.append({"time": k / RATE, "poses": [{"id": DIAL, "matrix": [round(v, 12) + 0.0 for v in matrix]}]})
    return frames


def snapshot(revision, width, finish):
    center = (width - 24.0, DEPTH / 2)
    points, faces, sculpt = pad((8.0, 8.0))
    return {"version": 1, "linkID": LINK, "sourceID": SOURCE, "revision": revision, "units": "mm", "up": "Z",
            "parts": [part(DIAL, "Dial", *dial(center), ([0.93, 0.9, 0.84], 0.0, 0.45)),
                      part(BOX, "Box", *box(width, center), finish),
                      part(PAD, "Pad", points, faces, ([0.16, 0.17, 0.2], 0.0, 0.75), sculpt)],
            "frames": motion(center)}


def main():
    wanted = {"Before.cadlink": snapshot("BEF0BEF0-0000-4000-8000-000000000001", 80.0, ([0.95, 0.55, 0.3], 0.1, 0.4)),
              "Teal.cadlink": snapshot("7EA17EA1-0000-4000-8000-000000000002", 100.0, ([0.05, 0.55, 0.55], 0.67, 0.3))}
    stale = []
    for name, value in wanted.items():
        text, path = json.dumps(value, separators=(",", ":")) + "\n", FOLDER / name
        if "--check" in sys.argv[1:]:
            if not path.exists() or path.read_text() != text:
                stale.append(name)
        else:
            FOLDER.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
    if stale:
        sys.exit("Run Scripts/Parity/cad_link_box.py again: " + ", ".join(stale))


if __name__ == "__main__":
    main()
