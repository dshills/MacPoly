"""Shapes, fur and painted images for the fox in the snow.

Bodies are smooth blends of simple solids (a distance field), turned into quads. Fur is stored as small tiles:
each tile faces the way its hairs point and carries their color and length, and geometry nodes grow tufts on it.
"""
import hashlib
import json
import math
import struct
import subprocess
import uuid
import zlib
from core import BINARY
from kit import *


# ---- Images --------------------------------------------------------------
def write_png(path, width, height, pixel):
    """pixel(x, y) gives sRGB 0 to 1. Row 0 is the top."""
    rows = bytearray()
    for y in range(height):
        rows.append(0)
        for x in range(width):
            rows += bytes(int(clamp(c) * 255 + .5) for c in pixel(x, y))
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b""))
    return str(path)


def srgb(c): return tuple(12.92 * x if x <= .0031308 else 1.055 * x ** (1 / 2.4) - .055 for x in c)


# ---- A mesh with its own UVs --------------------------------------------
class SkinMesh(Mesh):
    """Keeps one UV pair for each corner."""
    def __init__(self):
        super().__init__()
        self.uv = []

    def add(self, points, faces, uvs, slot, smooth=True):
        base = len(self.points)
        self.points += [tuple(map(float, p)) for p in points]
        for f, u in zip(faces, uvs):
            self.face([base + i for i in f], slot, smooth)
            self.uv.append(u)
        return self

    def plain(self, mesh, slot, uv=(0.0, 0.0), move=None):
        points = [move(p) for p in mesh.points] if move else mesh.points
        return self.add(points, mesh.faces, [[uv] * len(f) for f in mesh.faces], slot)

    def clean(self, tolerance=1e-6): return self

    def corner_uvs(self):
        for u in self.uv:
            for a, b in u:
                yield a
                yield b


# ---- Distance fields -----------------------------------------------------
def blend(a, b, k):
    h = max(k - abs(a - b), 0.0) / k
    return min(a, b) - h * h * k * .25


def cone(a, b, ra, rb):
    """A capsule that changes from one radius to another."""
    d = sub(b, a)
    l2 = dot(d, d)
    def f(p):
        q = (p[0] - a[0], p[1] - a[1], p[2] - a[2])
        t = (q[0] * d[0] + q[1] * d[1] + q[2] * d[2]) / l2
        t = 0.0 if t < 0 else 1.0 if t > 1 else t
        x, y, z = q[0] - d[0] * t, q[1] - d[1] * t, q[2] - d[2] * t
        return sqrt(x * x + y * y + z * z) - ra - (rb - ra) * t
    return f


def egg(c, r, tilt=0.0):
    """An ellipsoid, tilted in the X-Y plane."""
    ca, sa = cos(tilt * pi / 180), sin(tilt * pi / 180)
    low = min(r)
    def f(p):
        x, y, z = p[0] - c[0], p[1] - c[1], p[2] - c[2]
        x, y = x * ca + y * sa, -x * sa + y * ca
        k = sqrt((x / r[0]) ** 2 + (y / r[1]) ** 2 + (z / r[2]) ** 2)
        g = sqrt((x / r[0] ** 2) ** 2 + (y / r[1] ** 2) ** 2 + (z / r[2] ** 2) ** 2)
        return k * (k - 1) / g if g > 1e-9 else -low
    return f


def joined(parts):
    """parts: (field, blend width) in order."""
    def f(p):
        d = parts[0][0](p)
        for g, k in parts[1:]:
            d = blend(d, g(p), k)
        return d
    return f


def gradient(f, p, e=.0015):
    return unit((f((p[0] + e, p[1], p[2])) - f((p[0] - e, p[1], p[2])),
                 f((p[0], p[1] + e, p[2])) - f((p[0], p[1] - e, p[2])),
                 f((p[0], p[1], p[2] + e)) - f((p[0], p[1], p[2] - e))))


def polygonize(f, low, high, cell):
    """Quads on f = 0 (surface nets), outside counterclockwise. Points are drawn onto the surface."""
    n = [int(ceil((b - a) / cell)) + 1 for a, b in zip(low, high)]
    values = {}
    def value(i, j, k):
        key = (i, j, k)
        v = values.get(key)
        if v is None:
            v = values[key] = f((low[0] + i * cell, low[1] + j * cell, low[2] + k * cell))
        return v
    # A coarse pass finds the blocks that the surface can pass through.
    step, blocks = 4, []
    for i in range(0, n[0], step):
        for j in range(0, n[1], step):
            for k in range(0, n[2], step):
                c = (low[0] + (i + 2) * cell, low[1] + (j + 2) * cell, low[2] + (k + 2) * cell)
                if abs(f(c)) < cell * step * 1.35:
                    blocks.append((i, j, k))
    ids, points = {}, []
    corners = [(a, b, c) for a in (0, 1) for b in (0, 1) for c in (0, 1)]
    cells = []
    for bi, bj, bk in blocks:
        for i in range(bi, bi + step):
            for j in range(bj, bj + step):
                for k in range(bk, bk + step):
                    inside = [value(i + a, j + b, k + c) < 0 for a, b, c in corners]
                    if any(inside) and not all(inside):
                        total, count = [0, 0, 0], 0
                        for x, u in enumerate(corners):
                            for y in range(x + 1, 8):
                                w = corners[y]
                                if sum(abs(s - t) for s, t in zip(u, w)) == 1 and inside[x] != inside[y]:
                                    a, b = value(i + u[0], j + u[1], k + u[2]), value(i + w[0], j + w[1], k + w[2])
                                    t = a / (a - b)
                                    for z in range(3): total[z] += u[z] + (w[z] - u[z]) * t
                                    count += 1
                        p = tuple(low[z] + ((i, j, k)[z] + total[z] / count) * cell for z in range(3))
                        # Onto the surface, but not onto the point of the next cell.
                        q = sub(p, mul(gradient(f, p), max(-cell * .3, min(cell * .3, f(p)))))
                        p = tuple(max(low[z] + (i, j, k)[z] * cell + cell * .04, min(low[z] + (i, j, k)[z] * cell + cell * .96, q[z])) for z in range(3))
                        ids[(i, j, k)] = len(points)
                        points.append(p)
                        cells.append((i, j, k))
    faces = []
    for (i, j, k) in cells:
        here = value(i, j, k) < 0
        for axis, (u, w) in enumerate((((0, 1, 0), (0, 0, 1)), ((0, 0, 1), (1, 0, 0)), ((1, 0, 0), (0, 1, 0)))):
            step1 = [0, 0, 0]; step1[axis] = 1
            there = value(i + step1[0], j + step1[1], k + step1[2]) < 0
            if here == there: continue
            q = [ids.get((i - u[0] * a - w[0] * b, j - u[1] * a - w[1] * b, k - u[2] * a - w[2] * b)) for a, b in ((0, 0), (1, 0), (1, 1), (0, 1))]
            if None in q: continue
            faces += halves(points, tuple(q) if here else tuple(q[::-1]))
    # Where two sheets touch along an edge, loosen those faces.
    shared = {}
    for n, face in enumerate(faces):
        for a, b in zip(face, face[1:] + face[:1]): shared.setdefault((min(a, b), max(a, b)), []).append(n)
    for n in {n for users in shared.values() if len(users) > 2 for n in users}:
        copies = [points[i] for i in faces[n]]
        faces[n] = tuple(range(len(points), len(points) + len(copies)))
        points += copies
    # Where separate fans meet in one point, give each fan its own.
    around = {}
    for n, face in enumerate(faces):
        for i in face: around.setdefault(i, []).append(n)
    for i, users in around.items():
        groups = []
        for n in users:
            face = faces[n]
            at = face.index(i)
            ends = {face[at - 1], face[(at + 1) % len(face)]}
            near = [g for g in groups if g[0] & ends]
            for g in near: groups.remove(g)
            groups.append((ends.union(*(g[0] for g in near)), sum((g[1] for g in near), [n])))
        for _, fan in groups[1:]:
            points.append(points[i])
            for n in fan: faces[n] = tuple(len(points) - 1 if j == i else j for j in faces[n])
    return points, faces


def halves(points, q):
    """A quad, or two triangles when it is strongly bent."""
    if len(set(q)) < 4: return []
    p = [points[i] for i in q]
    def turn(a, b, c): return cross(sub(p[b], p[a]), sub(p[c], p[a]))
    first, second = (turn(0, 1, 2), turn(0, 2, 3)), (turn(1, 2, 3), turn(1, 3, 0))
    def score(pair): return dot(unit(pair[0]), unit(pair[1])) if min(map(length, pair)) > 1e-10 else -1
    if min(score(first), score(second)) > .6: return [q]
    if score(first) >= score(second): return [(q[0], q[1], q[2]), (q[0], q[2], q[3])]
    return [(q[1], q[2], q[3]), (q[1], q[3], q[0])]


# ---- Fur -----------------------------------------------------------------
UNIT_AREA = 10e-6    # area of a tile whose hairs have the plain length
# The path tracer lets a triangle under half a square millimeter face straight up. Such hairs shine as pale flecks,
# so no hair may be smaller than this (twice its area, in square meters).
SMALLEST = 1.05e-6


def tuft(rng, hairs, length_, width, spread, segments, bend, stray, gather=.35, shortest=.68):
    """Hairs along +Y from the origin. UV: across the hair, and 0 at the root to 1 at the tip."""
    m = SkinMesh()
    lean = rng.uniform(0, tau)
    lean = (cos(lean) * bend, 0, sin(lean) * bend)
    for h in range(hairs):
        a, r = rng.uniform(0, tau), spread * sqrt(rng.random())
        root = (cos(a) * r, 0, sin(a) * r)
        l = length_ * lerp(shortest, 1.10, (h + rng.random()) / hairs)
        off = (rng.gauss(0, stray), 0, rng.gauss(0, stray))
        turn, shade = rng.uniform(0, tau), (h % 8 + .5) / 8
        rings = []
        for i in range(segments + 1):
            t = i / segments
            c = (root[0] * lerp(1, gather, t) + (lean[0] + off[0]) * l * t * t, l * t * (1 - .12 * t * bend), root[2] * lerp(1, gather, t) + (lean[2] + off[2]) * l * t * t)
            if i == segments:
                rings.append([c])
            else:
                w = width * .5 * (1 - .35 * t) * rng.uniform(.9, 1.1)
                rings.append([(c[0] + w * cos(turn + k * tau / 3), c[1], c[2] + w * sin(turn + k * tau / 3)) for k in range(3)])
        points, faces, uvs, at = [], [], [], []
        for ring in rings:
            at.append(len(points)); points += ring
        for i in range(segments):
            v0, v1 = i / segments, (i + 1) / segments
            for k in range(3):
                j = (k + 1) % 3
                if i == segments - 1:
                    faces.append((at[i] + j, at[i] + k, at[i + 1])); uvs.append([(shade, v0), (shade, v0), (shade, .985)])
                else:
                    faces.append((at[i] + j, at[i] + k, at[i + 1] + k, at[i + 1] + j)); uvs.append([(shade, v0), (shade, v0), (shade, v1), (shade, v1)])
        m.add(points, faces, uvs, 0)
    return m


def tile(m, p, hair, normal, size, white, black, slot, rng):
    """One small triangle that faces along the hair, lying across it. Its tufts begin in it, a little under the skin."""
    across = unit(cross(normal, hair))
    along = cross(hair, across)
    turn = rng.uniform(-.5, .5)
    across = unit(add(across, mul(along, turn)))
    up = cross(hair, across)
    if dot(up, normal) < 0: up = mul(up, -1)
    w = 2.4 * sqrt(UNIT_AREA * size)
    h = 2 * UNIT_AREA * size / w
    p = sub(p, mul(normal, .0006 + .0020 * size))
    a, b, c = add(p, mul(across, -w / 2)), add(p, mul(across, w / 2)), add(p, mul(up, h))
    if dot(cross(sub(b, a), sub(c, a)), hair) < 0: a, b = b, a
    white, black = (1.0 if v > .84 else min(7, int(v * 7 + rng.random())) / 7 for v in (white, black))
    m.add([a, b, c], [(0, 1, 2)], [[(white, black)] * 3], slot, False)


def grow(m, points, faces, field, look, count, rng, slots=(0, 1)):
    """Spread tiles over a surface. look(p, n) gives None or (hair direction, size, white, black, density, kind), and
    on thin shells also how far above the skin the tufts begin, so that no root comes out on the other side."""
    total, table = 0.0, []
    for f in faces:
        for i in range(1, len(f) - 1):
            a, b, c = points[f[0]], points[f[i]], points[f[i + 1]]
            q = cross(sub(b, a), sub(c, a))
            area = length(q) * .5
            if area < 1e-12: continue
            middle = mul(add(add(a, b), c), 1 / 3)
            n = gradient(field, middle) if field else mul(q, .5 / area)
            info = look(middle, n)
            if info is None: continue
            total += area * info[4]
            table.append((total, a, b, c, n))
    # Many places to choose from; each tile takes the one farthest from the tiles already there, so no gaps stay.
    pool, k = [], 0
    for i in range(count * 5):
        want = total * (i + rng.random()) / (count * 5)
        while table[k][0] < want and k < len(table) - 1: k += 1
        _, a, b, c, n = table[k]
        u, v = sqrt(rng.random()), rng.random()
        p = add(add(mul(a, 1 - u), mul(b, u * (1 - v))), mul(c, u * v))
        if field:
            n = gradient(field, p)
            p = sub(p, mul(n, field(p)))
        info = look(p, n)
        if info: pool.append((p, n, info))
    rng.shuffle(pool)
    reach = sqrt(total / count) * .86           # the usual gap at density 1
    cells, taken = {}, 0
    for shrink in (1, .88, .76, .64, .5, .3, 0):
        rest = []
        for item in pool:
            p, n, info = item
            gap = reach * shrink / sqrt(max(.2, info[4]))
            key = tuple(int(v // reach) for v in p)
            r = int(gap // reach) + 1
            near = (q for dx in range(-r, r + 1) for dy in range(-r, r + 1) for dz in range(-r, r + 1) for q in cells.get((key[0] + dx, key[1] + dy, key[2] + dz), ()))
            if taken >= count or any((q[0] - p[0]) ** 2 + (q[1] - p[1]) ** 2 + (q[2] - p[2]) ** 2 < gap * gap for q in near):
                rest.append(item); continue
            cells.setdefault(key, []).append(p); taken += 1
            hair, size, white, black, _, kind = info[:6]
            if len(info) > 6: p = add(p, mul(n, info[6]))
            tile(m, p, unit(hair), n, size, clamp(white), clamp(black), slots[kind], rng)
        pool = rest
        if taken >= count: break


def smallest_hair(tuft_, scale):
    """Twice the area of the smallest triangle of a tuft at this scale."""
    return min(length(cross(sub(tuft_.points[f[1]], tuft_.points[f[0]]), sub(tuft_.points[f[2]], tuft_.points[f[0]]))) for f in tuft_.faces) * scale * scale


def usual_gap(m, slot):
    """How far the tiles of one kind usually stand from their neighbors."""
    middles = [mul(add(add(*(m.points[i] for i in f[:2])), m.points[f[2]]), 1 / 3) for f, k in zip(m.faces, m.slots) if k == slot]
    some = middles[::max(1, len(middles) // 150)]
    gaps = sorted(min(length(sub(p, q)) for q in middles if q is not p) for p in some)
    return gaps[len(gaps) // 2]


def lay(flow, n, lift):
    """Comb a direction flat onto the surface, then raise it by `lift` degrees."""
    t = sub(flow, mul(n, dot(flow, n)))
    t = unit(t) if length(t) > 1e-5 else frame(n)[0]
    a = lift * pi / 180
    return add(mul(t, cos(a)), mul(n, sin(a)))


# ---- Geometry nodes ------------------------------------------------------
def value(v):
    if isinstance(v, bool): return {"bool": {"_0": v}}
    if isinstance(v, int): return {"int": {"_0": v}}
    if isinstance(v, float): return {"float": {"_0": v}}
    return {"color" if len(v) == 4 else "vec3": {"_0": list(map(float, v))}}


def program(nodes, **outputs):
    """nodes: id -> (operation, {input: id}, constant)."""
    items = []
    for name, spec in nodes.items():
        op, inputs, constant = spec + ({}, None)[len(spec) - 1:]
        item = {"id": name, "op": op, "inputs": inputs or {}, "muted": False}
        if constant is not None: item["value"] = value(constant)
        items.append(item)
    return json.dumps({"version": 1, "sockets": [], "groups": [], "nodes": items, "outputs": outputs})


import json


def pick_slot(slot):
    return program({"slot": ("materialIndex",), "want": ("constant", {}, slot), "same": ("equal", {"a": "slot", "b": "want"})}, selection="same")


def fur_graph(s, name, layers, orange, dark, white, black):
    """layers: (tile slot, tuft slot, tufts for each tile). Everything in slots above them stays as it is."""
    steps = [{"do": "remove", "node": n} for n in ()]
    fields = []
    source, last = "Group Input", None
    for k, (tiles, tufts, each, tiles_total, apart) in enumerate(layers):
        a, b, scatter, copies = f"Tiles {k + 1}", f"Tuft {k + 1}", f"Roots {k + 1}", f"Fur {k + 1}"
        steps += [{"do": "add", "kind": "separateGeometry", "name": a, "settings": {"domain": "face"}},
                  {"do": "add", "kind": "separateGeometry", "name": b, "settings": {"domain": "face"}},
                  {"do": "connect", "from": source, "fromSocket": "Geometry" if source == "Group Input" else "Rest", "to": a, "toSocket": "Geometry"},
                  {"do": "connect", "from": a, "fromSocket": "Rest", "to": b, "toSocket": "Geometry"},
                  {"do": "add", "kind": "distributePointsOnFaces", "name": scatter, "settings": {"count": int(tiles_total * each), "seed": 11 + k, "minScale": .92, "maxScale": 1.10, "distanceMin": apart}},
                  {"do": "add", "kind": "instanceOnPoints", "name": copies, "settings": {"alignNormal": True}},
                  {"do": "connect", "from": a, "fromSocket": "Selected", "to": scatter, "toSocket": "Geometry"},
                  {"do": "connect", "from": scatter, "fromSocket": "Points", "to": copies, "toSocket": "Points"},
                  {"do": "connect", "from": b, "fromSocket": "Selected", "to": copies, "toSocket": "Instance"}]
        source = b
        fields += [(a, pick_slot(tiles)), (b, pick_slot(tufts)), (scatter, program({
            "area": ("faceArea",), "unit": ("constant", {}, UNIT_AREA), "size": ("divide", {"a": "area", "b": "unit"}), "even": ("divide", {"a": "unit", "b": "area"}),
            "uv": ("uv",), "w": ("x", {"vector": "uv"}), "b": ("y", {"vector": "uv"}), "seed": ("constant", {}, 5 + k), "any": ("random", {"seed": "seed"}), "six": ("constant", {}, 6.0), "five": ("constant", {}, 5.0),
            "wide": ("multiply", {"a": "any", "b": "six"}), "step": ("floor", {"value": "wide"}), "luck": ("divide", {"a": "step", "b": "five"}),       # few tints, so that it can be exported
            "orange": ("constant", {}, (*orange, 1)), "dark": ("constant", {}, (*dark, 1)), "white": ("constant", {}, (*white, 1)), "black": ("constant", {}, (*black, 1)),
            "coat": ("mixColor", {"a": "orange", "b": "dark", "factor": "luck"}), "pale": ("mixColor", {"a": "coat", "b": "white", "factor": "w"}),
            "all": ("mixColor", {"a": "pale", "b": "black", "factor": "b"})}, color="all", density="even", scale="size"))]
        if last is None: last = (copies, "Geometry")
        else:
            steps += [{"do": "add", "kind": "joinGeometry", "name": f"Coat {k + 1}"},
                      {"do": "connect", "from": last[0], "fromSocket": last[1], "to": f"Coat {k + 1}", "toSocket": "GeometryA"},
                      {"do": "connect", "from": copies, "fromSocket": "Geometry", "to": f"Coat {k + 1}", "toSocket": "GeometryB"}]
            last = (f"Coat {k + 1}", "Geometry")
    steps += [{"do": "add", "kind": "joinGeometry", "name": "Skin and Fur"},
              {"do": "connect", "from": source, "fromSocket": "Rest", "to": "Skin and Fur", "toSocket": "GeometryA"},
              {"do": "connect", "from": last[0], "fromSocket": last[1], "to": "Skin and Fur", "toSocket": "GeometryB"},
              {"do": "connect", "from": "Skin and Fur", "fromSocket": "Geometry", "to": "Group Output", "toSocket": "Geometry"}]
    s.tool("geo_nodes_edit_graph", object=name, steps=steps)
    for node, text in fields:
        s.tool("geo_nodes_edit_fields", object=name, node=node, programJSON=text)


# ---- Skin painted as fur ----------------------------------------------------
def paint_coat(path, points, faces, infos, coat, scale, strokes, seed=3, width=512, long_=.020, region=None):
    """Paint fur on the skin and give the UVs for it. infos: (flow, size, white, black) for each point.
    Every face goes to one of six flat views (left, right, above, below, front, back) that share one picture."""
    rng = random.Random(seed)
    views = {}
    for k, f in enumerate(faces):
        a, b, c = points[f[0]], points[f[1]], points[f[2]]
        n = cross(sub(b, a), sub(c, a))
        axis = max(range(3), key=lambda i: abs(n[i]) * (1.0, .85, 1.0)[i])
        where = region(k, mul(add(add(a, b), c), 1 / 3)) if region else 0       # parts that hide each other get views of their own
        views.setdefault((axis, n[axis] > 0, where), []).append(k)
    boxes, x, y, tall = [], 3, 3, 0
    for (axis, sign, where), group in sorted(views.items(), key=lambda v: -len(v[1])):
        u, v = ((2, 1), (0, 2), (0, 1))[axis]
        us = [points[i][u] for k in group for i in faces[k]]
        vs = [points[i][v] for k in group for i in faces[k]]
        w, h = int((max(us) - min(us)) * scale) + 5, int((max(vs) - min(vs)) * scale) + 5
        if x + w > width: x, y, tall = 3, y + tall + 3, 0
        boxes.append((u, v, min(us), max(vs), x, y, group))
        x += w + 3; tall = max(tall, h)
    height = y + tall + 3
    cell = [None] * (width * height)
    uvs = [None] * len(faces)
    for u, v, u0, v0, ox, oy, group in boxes:
        def at(p): return ox + 2 + (p[u] - u0) * scale, oy + 2 + (v0 - p[v]) * scale
        for k in group:
            f = faces[k]
            q = [at(points[i]) for i in f]
            uvs[k] = [(a / width, b / height) for a, b in q]
            for j in range(1, len(f) - 1):
                (x0, y0), (x1, y1), (x2, y2) = q[0], q[j], q[j + 1]
                area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
                if abs(area) < 1e-6: continue
                I = [infos[f[0]], infos[f[j]], infos[f[j + 1]]]
                for yy in range(int(min(y0, y1, y2) - 1), int(max(y0, y1, y2)) + 2):
                    for xx in range(int(min(x0, x1, x2) - 1), int(max(x0, x1, x2)) + 2):
                        px, py = xx + .5, yy + .5
                        b = ((px - x0) * (y2 - y0) - (x2 - x0) * (py - y0)) / area
                        c = ((x1 - x0) * (py - y0) - (px - x0) * (y1 - y0)) / area
                        a = 1 - b - c
                        inside = min(a, b, c)
                        if inside < -.35 or not 0 <= xx < width or not 0 <= yy < height: continue
                        old = cell[yy * width + xx]
                        if old and inside < 0: continue
                        g = [a * m + b * n + c * o for m, n, o in zip(*[(i[0][u], i[0][v], i[1], i[2], i[3]) for i in I])]
                        cell[yy * width + xx] = g
    def color(white, black, luck): return coat(clamp(white), clamp(black), luck)
    image = [mul(color(c[3], c[4], .45), .80) if c else None for c in cell]
    places = [i for i, c in enumerate(cell) if c]
    for s in range(strokes):
        shade = s / strokes                       # dark strokes first, light tips last
        i = places[int(rng.random() * len(places))]
        dx, dy, size, white, black = cell[i]
        l = hypot(dx, dy)
        if l < .15: a = rng.uniform(0, tau); dx, dy, l = cos(a), sin(a), 1
        turn = rng.gauss(0, .16)
        dx, dy = dx / l, -dy / l
        dx, dy = dx - dy * turn, dy + dx * turn
        # Each stroke takes one side of a border, so borders turn into ragged points.
        white = smoothstep(.30, .70, white + rng.gauss(0, .13))
        black = smoothstep(.36, .74, black + rng.gauss(0, .10)) if black > .30 else black * .8
        c = mul(color(white, black, rng.random()), lerp(.74, 1.02, shade) * rng.uniform(.90, 1.08))
        n = max(3, int(long_ * scale * max(.22, size) * rng.uniform(.6, 1.1)))
        x0, y0 = i % width + rng.random(), i // width + rng.random()
        for k in range(n):
            t = k / n
            fx, fy = x0 + dx * k - .5, y0 + dy * k - .5
            xx, yy = int(fx), int(fy)
            for ax, ay, w in ((0, 0, (1 - fx + xx) * (1 - fy + yy)), (1, 0, (fx - xx) * (1 - fy + yy)), (0, 1, (1 - fx + xx) * (fy - yy)), (1, 1, (fx - xx) * (fy - yy))):
                if not (0 <= xx + ax < width and 0 <= yy + ay < height): continue
                j = (yy + ay) * width + xx + ax
                if image[j] is None: continue
                image[j] = mix(image[j], mul(c, lerp(.82, 1.12, t)), w * .85 * (1 - t ** 3))
    # A few pixels past the borders, so that no seam shows.
    for _ in range(3):
        new = list(image)
        for y in range(height):
            for x in range(width):
                if image[y * width + x] is None:
                    near = [image[b * width + a] for a, b in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)) if 0 <= a < width and 0 <= b < height and image[b * width + a]]
                    if near: new[y * width + x] = near[0]
        image = new
    empty = coat(0, 0, .5)
    write_png(path, width, height, lambda x, y: srgb([clamp(v) for v in (image[y * width + x] or empty)]))
    return uvs


def leather(size, seed=5):
    """Fine bumps like the skin of a nose. In MacPoly green points down in such a picture."""
    rng = random.Random(seed)
    spots = [(rng.random() * size, rng.random() * size, rng.uniform(3.4, 5.6)) for _ in range(260)]
    high = [[0.0] * size for _ in range(size)]
    for x0, y0, r in spots:
        for y in range(int(y0 - r), int(y0 + r) + 2):
            for x in range(int(x0 - r), int(x0 + r) + 2):
                d = hypot(x - x0, y - y0) / r
                if d < 1: high[y % size][x % size] = max(high[y % size][x % size], sqrt(1 - d * d))
    def normal(x, y):
        gx = high[y][(x + 1) % size] - high[y][x - 1]
        gy = high[(y + 1) % size][x] - high[y - 1][x]
        return tuple(v * .5 + .5 for v in unit((-gx * .75, -gy * .75, 1)))
    return normal


# ---- The forest behind, already out of focus --------------------------------
SKY = (.27, .33, .46)


def wall_angle(u): s = 2 * u - 1; return pi * (.26 * s + .74 * s ** 5)     # more pixels in front of the camera
def wall_height(v): return -1.5 + 10.2 * (.55 * v + .45 * v * v)


def paint_forest(sun, W=1400, H=360, seed=7):
    """A soft dawn forest around the horizon. `sun` is the angle of the sun from the middle, in radians."""
    rng = random.Random(seed)
    angles = [wall_angle((x + .5) / W) for x in range(W)]
    heights = [wall_height(1 - (y + .5) / H) for y in range(H)]
    glow = [exp(-((a - sun) / .15) ** 2) for a in angles]
    wide = [exp(-((a - sun) / .42) ** 2) for a in angles]
    image = []
    for h in heights:
        row = []
        low = exp(-max(h, 0) / 4.2)
        for x in range(W):
            sky = mix(SKY, (.80, .46, .28), .75 * wide[x] * exp(-max(h, 0) / 9))
            sky = mix(sky, (1.35, .72, .30), glow[x] * exp(-((h - 4) / 6) ** 2) * .85)
            mist = mix((.10, .15, .25), (.95, .47, .20), wide[x] * .55 + glow[x] * .3)
            row.append(list(mix(sky, mist, .55 * low)))
        image.append(row)
    def dab(cx, half, alpha, color, y0=0, y1=H):
        """A soft upright band. cx(y) and half(y) are in pixels."""
        for y in range(max(0, y0), min(H, y1)):
            c, w = cx(y), half(y)
            for x in range(int(c - w * 2.2), int(c + w * 2.2) + 1):
                q = (x + .5 - c) / w
                a = alpha(y) * exp(-q ** 4 * .5)
                if a < .004: continue
                p = image[y][x % W]
                for k in range(3): p[k] += (color[k] - p[k]) * a
    def pixel_of(angle):
        lo, hi = 0.0, 1.0
        for _ in range(24):
            m = (lo + hi) / 2
            if wall_angle(m) < angle: lo = m
            else: hi = m
        return lo * W
    def row_of(h): return min(range(H), key=lambda y: abs(heights[y] - h))
    for layer, (count, dark, haze, size) in enumerate(((150, .62, .62, 1.0), (90, .78, .38, 1.5), (46, .90, .16, 2.3))):
        for i in range(count):
            a = wall_angle((i + rng.random()) / count)
            scale = .30 / (.26 + .74 * 5 * (2 * (i + .5) / count - 1) ** 4)
            x0 = pixel_of(a)
            warm = exp(-((a - sun) / .24) ** 2)
            color = mix((.022, .038, .062), (.13, .18, .27), haze)
            color = mix(color, (.62, .27, .11), warm * (.30 + haze * .5))
            base = row_of(.2 - layer * .35)
            if rng.random() < .42:      # a pine: a tall soft triangle
                top = row_of(rng.uniform(5, 12) * (.8 + .12 * layer))
                wide_ = rng.uniform(22, 38) * size * scale
                dab(lambda y: x0, lambda y: max(1.5, wide_ * ((y - top) / (base - top)) * (.86 + .14 * sin(y * .32))), lambda y: dark * .85 * smoothstep(top - 1, top + 14, y), mix(color, (.05, .09, .10), .25), top, base)
            else:                       # a birch or another bare trunk
                lean, w = rng.uniform(-.05, .05), rng.uniform(3.0, 6.5) * size * scale ** .7
                tone = mix(color, (.42, .44, .52), .5) if rng.random() < .5 else color
                dab(lambda y: x0 + lean * (base - y), lambda y: w * (.55 + .45 * y / base), lambda y: dark * smoothstep(-30, 60, y), tone, 0, base)
    # Snow on the ground, and light that leaks through the branches.
    for y in range(H):
        t = smoothstep(.75, -.35, heights[y])
        rise = smoothstep(5.4, 8.5, heights[y])          # the tops melt into the sky
        for x in range(W):
            ground = mix((.27, .36, .56), (.95, .62, .42), .6 * wide[x] + .3 * glow[x])
            p = image[y][x]
            for k in range(3): p[k] += (ground[k] - p[k]) * t + (SKY[k] - p[k]) * rise
    for i in range(330):
        a = sun + rng.gauss(0, .17) if i < 230 else rng.uniform(-pi, pi)
        x0, y0 = pixel_of(clamp(a, -3.1, 3.1)), row_of(rng.uniform(.9, 9))
        r = rng.uniform(.07, .20)
        near = 2 * x0 / W - 1
        rx = r / (14 * pi * (.26 + .74 * 5 * near ** 4) * 2 / W)
        ry = r / (.30 * abs(heights[min(H - 1, y0 + 1)] - heights[max(0, y0 - 1)]) / 2)
        power = rng.uniform(.10, .42) * (.35 + .9 * exp(-((a - sun) / .25) ** 2))
        color = mix((1.5, .85, .42), (1.4, 1.15, .85), rng.random())
        for y in range(int(y0 - ry - 1), int(y0 + ry + 2)):
            if not 0 <= y < H: continue
            for x in range(int(x0 - rx - 1), int(x0 + rx + 2)):
                d = hypot((x + .5 - x0) / rx, (y + .5 - y0) / ry)
                q = power * smoothstep(1.06, .92, d) * (.72 + .28 * d ** 3)
                if q <= 0: continue
                p = image[y][x % W]
                for k in range(3): p[k] += color[k] * q * .55
    # One pass of blur across, wrapping round.
    def soften(row, n):
        out = []
        sums = [sum(row[(i) % len(row)][k] for i in range(-n, n + 1)) for k in range(3)]
        for x in range(len(row)):
            out.append([v / (2 * n + 1) for v in sums])
            for k in range(3): sums[k] += row[(x + n + 1) % len(row)][k] - row[(x - n) % len(row)][k]
        return out
    image = [soften(soften(row, 3), 3) for row in image]
    for row in image:                            # the film look takes color away, so start with more of it
        for x, c in enumerate(row):
            grey = .3 * c[0] + .6 * c[1] + .1 * c[2]
            row[x] = [max(0, grey + (v - grey) * 1.55) for v in c]
    return [[[min(v, 1.35) * .72 for v in c] for c in row] for row in image]


# ---- The sky picture: forest, birches and the snow far away -------------------
# The surroundings are a sky picture and no objects. MacPoly's live view stretches one shadow picture over all objects,
# so a wall of trees around the scene would cost the fox its shadow. The lower half holds the bright snow: in the live
# view that is the light the snow throws back at the fox. In realistic pictures the real snow covers it.
SHADE, SUNLIT = (.50, .55, .68), (1.62, 1.24, 1.04)      # light from the snow in the forest's shade and in the sun


def far_snow(W, sun, seed=11):
    """Low drifts at the forest's foot, for the sky picture: a function (column, elevation, light behind) -> light.
    Three rows of drifts lie behind each other, with blurred bushes, grass and trunk feet between them."""
    rng = random.Random(seed)
    angle = [atan2(cos(p), -sin(p)) for p in (((x + .5) / W - .5) * tau for x in range(W))]
    def around(x, size, k, octaves=2):
        """Uneven values along the horizon that close to a ring."""
        return fbm(cos(angle[x]) / size, sin(angle[x]) / size, k * 7.3, octaves, seed + k)
    layers = []
    for k, (middle, swing, size, soft, haze) in enumerate(((-.0225, .0085, .060, .0030, .42), (-.0278, .0075, .042, .0025, .18), (-.0335, .0060, .050, .0022, 0))):
        columns = []
        for x in range(W):
            near_sun = exp(-(((angle[x] - sun + pi) % tau - pi) / .42) ** 2)
            columns.append((middle + swing * around(x, size, k), smoothstep(-.18, .28, around(x, size * .8, k + 5)) * (.12 + .88 * near_sun), .5 + .5 * around(x, size * .6, k + 9)))
        layers.append((columns, soft, haze))
    # What stands on the first two rows: (column, half width, foot, height, darkness, kind)
    things = [{}, {}]
    def put(row, a, half, tall, dark, kind):
        x0 = (atan2(-cos(a), sin(a)) / tau + .5) * W
        foot = max(columns[int(x0) % W][0] for columns, _, _ in layers[row:]) - .0015      # not hidden by a nearer drift
        warm = exp(-(((a - sun + pi) % tau - pi) / .30) ** 2)
        color = mix((.17, .19, .26), (.36, .20, .13), warm)
        reach = half * W / tau * 2.4
        for x in range(int(x0 - reach), int(x0 + reach) + 1):
            things[row].setdefault(x % W, []).append(((x + .5 - x0) / (half * W / tau), foot, tall, dark, kind, color))
    for i in range(120):
        a, row, kind = (i + rng.random()) / 120 * tau - pi, rng.randrange(2), rng.choice("bbgt")
        if kind == "b":                                  # a bush: a few round heads close together
            for _ in range(3): put(row, a + rng.gauss(0, .005), rng.uniform(.0035, .0070), rng.uniform(.005, .011), rng.uniform(.20, .34), kind)
        elif kind == "g":                                # a tuft of grass
            for _ in range(4): put(row, a + rng.gauss(0, .003), rng.uniform(.0014, .0022), rng.uniform(.006, .013), rng.uniform(.22, .36), kind)
        else: put(row, a, rng.uniform(.0026, .0046), rng.uniform(.030, .045), rng.uniform(.28, .42), kind)
    # In front of the camera a few are placed by hand, in the gaps beside the fox and the birches.
    for row, a, half, tall, dark, kind in ((0, -.249, .0062, .0100, .42, "b"), (0, -.243, .0048, .0075, .38, "b"), (1, -.219, .0018, .0105, .40, "g"), (1, -.215, .0016, .0085, .36, "g"),
                                           (0, -.082, .0070, .0105, .42, "b"), (0, -.074, .0052, .0080, .40, "b"), (1, -.060, .0017, .0110, .42, "g"), (1, -.056, .0016, .0090, .38, "g"), (1, -.063, .0015, .0080, .36, "g"),
                                           (0, -.046, .0036, .0380, .34, "t"), (0, -.018, .0040, .0420, .36, "t"), (0, -.006, .0060, .0090, .42, "b"), (0, .001, .0050, .0070, .36, "b")):
        put(row, a, half, tall, dark, kind)
    def light(x, e, c):
        for row, (columns, soft, haze) in enumerate(layers):
            edge, sunny, tone = columns[x]
            cover = smoothstep(edge + soft, edge - soft, e)
            if cover > 0:
                deep = edge - e
                snow = mix((.60, .625, .72), (.42, .475, .635), smoothstep(-.001, .0085, deep) * (.55 + .45 * tone))
                snow = mix(snow, (.98, .76, .62), .85 * sunny * exp(-((deep - .0022) / .0040) ** 2))
                c = mix(c, mix(snow, c, haze * (1 - smoothstep(0, .010, deep))), cover)
            if row < 2:
                for q, foot, tall, dark, kind, color in things[row].get(x, ()):
                    up = (e - foot) / (tall if kind == "t" else tall * 1.4)
                    if kind == "b": a = exp(-q * q - max(0, up) ** 2 * 2.2)
                    elif kind == "g": a = exp(-q * q) * smoothstep(1.1, .2, up)
                    else: a = exp(-abs(q) ** 3) * smoothstep(1, .25, up)
                    c = mix(c, color, (dark if kind == "t" else dark * 1.45) * a * smoothstep(-.0030, .0010, e - foot))
        return c
    return light


VIEW = -.125                                             # the camera looks this way, .135 to each side
BOUNCE = (1.54985, 1.19292, 1.00998), (0.97608, 0.79699, 0.70756)     # the sky picture's light: mean of the lower half, and on what faces the camera


def around(a, b): return abs((a - b + pi) % tau - pi)
def outside(a): return smoothstep(.155, .26, around(a, VIEW))      # 0 in the camera's picture, 1 where only turned views look


def evening(W, sun, seed=5):
    """The same evening beside the camera's picture: warm trunks and spots of golden light between the trees, fewer and
    fainter away from the sun. For every column a glow, the trunks (share, color) and the spots (elevation, reach, light)."""
    rng = random.Random(seed)
    angle = [atan2(cos(p), -sin(p)) for p in (((x + .5) / W - .5) * tau for x in range(W))]
    def column(a): return (atan2(-cos(a), sin(a)) / tau + .5) * W
    def near(a): return .05 + .95 * exp(-max(0, around(a, sun) - .25) / .75)
    glow = [outside(a) * near(a) * smoothstep(-.35, .45, fbm(cos(a) / .11, sin(a) / .11, 4, 2, seed)) for a in angle]
    trunks, spots = [[] for _ in angle], [[] for _ in angle]
    for i in range(100):
        a, half = (i + rng.random()) / 100 * tau - pi, rng.uniform(.005, .017)
        share, color = rng.uniform(.25, .72) * near(a) * outside(a), mix((.44, .21, .10), (.27, .18, .14), rng.random())
        x0, w, lean, foot = column(a), half * W / tau, rng.uniform(-1.1, 1.1) * .06 / half * .17, rng.uniform(-.016, .003)
        for x in range(int(x0 - w * 3.6), int(x0 + w * 3.6) + 1): trunks[x % W].append((share, (x + .5 - x0) / w, lean, foot, color))
    for _ in range(330):                                 # the light comes through in gaps, a few spots at each
        a, e = rng.uniform(-pi, pi), rng.uniform(.012, .105)
        if rng.random() > near(a): continue
        for _ in range(rng.choice((1, 2, 3, 4))):
            b, up, r = a + rng.gauss(0, .020), max(.008, e + rng.gauss(0, .014)), rng.uniform(.0050, .0125)
            light = mul(mix((1.5, .80, .36), (1.4, 1.10, .75), rng.random() ** 1.5), rng.uniform(.07, .24) * (.45 + .55 * near(a)) * outside(b))
            x0, w = column(b), r * W / tau
            for x in range(int(x0 - w * 1.2), int(x0 + w * 1.2) + 1): spots[x % W].append((up, r, ((x + .5 - x0) / w) ** 2, light))
    def light(x, e, c):
        up = smoothstep(-.020, .004, e) * smoothstep(.150, .085, e)
        if up <= 0: return c
        c = add(c, mul((.085, .038, .010), glow[x] * up))
        for share, q, lean, foot, color in trunks[x]:
            c = mix(c, color, share * up * smoothstep(foot - .008, foot + .010, e) * exp(-abs((q - lean * e / .1) * (1 + 3.5 * max(0, e))) ** 3))
        for at, r, q, color in spots[x]:
            d = sqrt(q + ((e - at) / r) ** 2)
            if d < 1.15: c = add(c, mul(color, smoothstep(1.15, .82, d) * (.72 + .28 * min(1, d) ** 3)))
        return c
    return light


def balance(rows):
    """Keep the light that the picture throws at the fox as it is: what was painted elsewhere is taken from the deep
    snow, which the real snow hides. Two bands of it, because there are two values to keep."""
    H, W = len(rows), len(rows[0])
    bands = lambda e: (smoothstep(-.22, -.40, e) * smoothstep(-1.0, -.8, e), smoothstep(-.8, -1.0, e))
    share = [outside(atan2(cos(p), -sin(p))) for p in (((x // 16 * 16 + 8) / W - .5) * tau for x in range(W))]      # only where something was painted
    have, gain, sizes = [[0.0] * 3, [0.0] * 3], [[0.0] * 2, [0.0] * 2], [0.0, 0.0]
    faces = [max(0, sin(((x + .5) / W - .5) * tau)) for x in range(W)]
    for y, row in enumerate(rows):
        e = pi / 2 - (y + .5) / H * pi
        for x in range(0, W, 4):
            for i, k in enumerate((cos(e) * (e < 0), cos(e) ** 2 * faces[x])):
                if not k: continue
                sizes[i] += k
                for c in range(3): have[i][c] += row[x][c] * k
                for j, b in enumerate(bands(e)): gain[i][j] += b * k * share[x]
    (a, b), (c, d) = ([v / sizes[i] for v in gain[i]] for i in (0, 1))
    miss = [[BOUNCE[i][k] - have[i][k] / sizes[i] for k in range(3)] for i in (0, 1)]
    more = [((miss[0][k] * d - miss[1][k] * b) / (a * d - b * c), (miss[1][k] * a - miss[0][k] * c) / (a * d - b * c)) for k in range(3)]
    for y, row in enumerate(rows):
        p, q = bands(pi / 2 - (y + .5) / H * pi)
        if p or q: rows[y] = [tuple(v + (p * m[0] + q * m[1]) * t for v, m in zip(c, more)) for c, t in zip(row, share)]
    return rows


def panorama(eye, forest, trees, bark, W=3584):
    """The whole view around `eye`, as rows of light from the zenith down. Trees: (mesh, position, turn, scale)."""
    H, high, wide = W // 2, len(forest), len(forest[0])
    centre, radius, tall = (.3, 1.0), 14, .30            # the forest is painted for a round wall of this size
    turns = [wall_angle((x + .5) / wide) for x in range(wide)]
    levels = [wall_height(1 - (y + .5) / high) for y in range(high)]
    # To the sides the painting is stretched, and the uneven edges of its pines (one wave in 20 rows) would become level
    # stripes. Three even blurs over 21 rows take them out. In front the painting stays as it is.
    side = [smoothstep(.24, .50, abs(a + .17)) for a in turns]
    soft = forest
    for _ in range(3):
        sums = [[sum(soft[clamp(d, 0, high - 1)][x][k] for d in range(-10, 11)) for k in range(3)] for x in range(wide)]
        done = []
        for y in range(high):
            done.append([tuple(v / 21 for v in q) for q in sums])
            new, old = soft[min(high - 1, y + 11)], soft[max(0, y - 10)]
            for q, n, o in zip(sums, new, old):
                for k in range(3): q[k] += n[k] - o[k]
        soft = done
    forest = [[mix(forest[y][x], soft[y][x], side[x]) if side[x] else forest[y][x] for x in range(wide)] for y in range(high)]
    def place(values, v, up):
        """Where v lies between sorted values, as a fraction of an index."""
        lo, hi = 0, len(values) - 1
        if (v <= values[0]) == up: return 0.0
        if (v >= values[-1]) == up: return float(hi)
        while hi - lo > 1:
            m = (lo + hi) // 2
            if (values[m] <= v) == up: lo = m
            else: hi = m
        return lo + (v - values[lo]) / (values[hi] - values[lo])
    columns = []
    for x in range(W):
        phi = ((x + .5) / W - .5) * tau
        dx, dz = cos(phi), sin(phi)
        ox, oz = eye[0] - centre[0], eye[2] - centre[1]
        b = ox * dx + oz * dz
        far = -b + sqrt(b * b - ox * ox - oz * oz + radius * radius)
        columns.append((dx, dz, far, place(turns, atan2(ox + far * dx, -(oz + far * dz)), True)))
    lamps = [(unit((.12, .94, .32)), (1.7, 1.67, 1.6)), (unit((.72, .62, .50)), (1.3, 1.15, .95)), (unit((-.72, .62, -.44)), (.70, .85, 1.05))]
    rows, drifts, warm = [], far_snow(W, -.27), evening(W, -.27)
    rng, seen_at = random.Random(8), [atan2(c[0], -c[1]) for c in columns]
    beside = [outside(a) for a in seen_at]
    # Beside the camera's picture the sunlight lies on the far snow in patches, and turns to the color of the real snow
    # where that ends, so that its edge does not show.
    wave = [.0065 * fbm(cos(a) / .13, sin(a) / .13, 2, 3, 31) for a in seen_at]
    patch = [smoothstep(-.25, .35, fbm(cos(a) / .17, sin(a) / .17, 6, 3, 32)) for a in seen_at]
    for y in range(H):
        e = pi / 2 - (y + .5) / H * pi
        step = 1 if -.07 < e < .16 else 16
        above, below, lit = smoothstep(.10, .24, e), smoothstep(-.0390, -.0460, e), smoothstep(-.046, -.066, e)
        row = []
        for x in range(0, W, step):
            dx, dz, far, px = columns[min(W - 1, x + step // 2)]
            c = (0, 0, 0)
            if above < 1 and below < 1:
                q = place(levels, (eye[1] + far * math.tan(e)) / tall, False)
                i, j = min(int(px), wide - 2), min(int(q), high - 2)
                a, b = px - i, q - j
                c = tuple((forest[j][i][k] * (1 - a) + forest[j][i + 1][k] * a) * (1 - b) + (forest[j + 1][i][k] * (1 - a) + forest[j + 1][i + 1][k] * a) * b for k in range(3))
            if above > 0:
                d = (cos(e) * dx, sin(e), cos(e) * dz)
                top = mix((.095, .10, .11), (.06, .065, .075), smoothstep(.2, .8, d[1]))
                for way, light in lamps: top = add(top, mul(light, max(0, dot(way, d)) ** 12))
                c = mix(c, top, above)
            if step == 1 and beside[x]: c = warm(x, e, c)
            if step == 1 and e < .03 and below < 1: c = drifts(x, e, c)
            if below > 0:
                ground, at = mix(SHADE, SUNLIT, lit), min(W - 1, x + step // 2)
                if beside[at] and e > -.24:
                    low = e + wave[at] * smoothstep(-.069, -.052, e)
                    near = mix((1.02, 1.0, 1.08), (1.42, 1.16, 1.04), patch[at] * smoothstep(-.0695, -.055, e))
                    near = mix(near, SUNLIT, smoothstep(-.10, -.22, e))
                    ground = mix(ground, mix(mix(SHADE, (.60, .64, .76), smoothstep(-.040, -.050, low)), near, smoothstep(-.043, -.067, low)), beside[at])
                c = mix(c, ground, below)
            if step == 1 and beside[x]: c = mul(c, 1 + .010 * beside[x] * (rng.random() - .5))      # a little noise against steps in the 8 bits
            row += [c] * step
        rows.append(row[:W])
    def heap(a, at, base, half):
        """Height of the snow heaped around a trunk beside the camera's picture."""
        d = (a - at) / half
        return base + .0068 * exp(-(d / 2.3) ** 2) + .0022 * exp(-((d - .75) / .55) ** 2) + .0012 * exp(-((d + .9) / .45) ** 2) + .0014 * exp(-((d - 2.6) / .9) ** 2)
    feet = []
    for m, at, turn, k in trees:
        a, far = atan2(at[0] - eye[0], eye[2] - at[2]), hypot(at[0] - eye[0], at[2] - eye[2])
        if outside(a) < 1: continue
        base = atan2(at[1] - eye[1], far)
        half = max(hypot(p[0], p[2]) for p in m.points if p[1] < .3) * k / far
        feet.append((a, base, half))
        to_sun = 1 if ((-.27 - a + pi) % tau - pi) > 0 else -1
        x0 = int((atan2(-cos(a), sin(a)) / tau + .5) * W)
        for y in range(H):
            e = pi / 2 - (y + .5) / H * pi
            if not -.07 < e < -.02: continue
            for x in range(x0 - 60, x0 + 61):
                d = (x + .5 - ((atan2(-cos(a), sin(a)) / tau + .5) * W)) / W * tau
                c, top = rows[y][x % W], heap(a + d, a, base, half)
                deep = top - e
                cover = smoothstep(-.0010, .0014, deep) * exp(-(d / (half * 3.6)) ** 4) * smoothstep(.0170, .0040, deep)
                if cover > 0:                           # the heap: warm on the sun's side, blue on the other
                    lit = smoothstep(-1.4, 2.4, d / half * to_sun) * smoothstep(.0110, .0010, deep)
                    c = mix(c, mix((.56, .61, .75), (.98, .84, .76), lit), cover * .9)
                    c = mul(c, 1 - .34 * exp(-(d / (half * 1.05)) ** 4) * exp(-max(0, deep) / .0016))
                # The trunk's own shadow, dark at the foot and wider and paler away from the sun.
                away = clamp((base + .0050 - e) / .021, 0, 1)
                q = (d + to_sun * (away * .062 + half * .5)) / (half * (1.0 + 1.6 * away))
                shade = .80 * exp(-q * q) * smoothstep(-.0010, .0016, deep) * (1 - away) ** .9
                rows[y][x % W] = mix(c, (c[0] * .42, c[1] * .50, c[2] * .66), shade)
    fine = 3                                            # the birches are drawn three times finer
    ink = {}
    for m, at, turn, k in trees:
        points = [sub(add(rotate(mul(p, k), (0, turn, 0)), at), eye) for p in m.points]
        normals = [(0.0, 0.0, 0.0)] * len(points)
        for f in m.faces:
            n = cross(sub(points[f[1]], points[f[0]]), sub(points[f[2]], points[f[0]]))
            for i in f: normals[i] = add(normals[i], n)
        base = atan2(at[1] - eye[1], hypot(at[0] - eye[0], at[2] - eye[2]))
        stands = next((f for f in feet if around(f[0], atan2(at[0] - eye[0], eye[2] - at[2])) < 1e-6), None)
        seen = [((atan2(p[2], p[0]) / tau + .5) * W * fine, (.5 - atan2(p[1], hypot(p[0], p[2])) / pi) * H * fine, length(p)) for p in points]
        for f, uv in zip(m.faces, m.uv):
            for q in ((0, 1, 2), (0, 2, 3)):
                a, b, c = (seen[f[i]] for i in q)
                if max(a[0], b[0], c[0]) - min(a[0], b[0], c[0]) > W: continue
                area = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
                if abs(area) < 1e-9: continue
                for y in range(int(min(a[1], b[1], c[1])), int(max(a[1], b[1], c[1])) + 1):
                    if not -.06 < pi / 2 - (y + .5) / (H * fine) * pi < .20: continue
                    for x in range(int(min(a[0], b[0], c[0])), int(max(a[0], b[0], c[0])) + 1):
                        X, Y = x + .5, y + .5
                        v = ((X - a[0]) * (c[1] - a[1]) - (Y - a[1]) * (c[0] - a[0])) / area
                        w = ((b[0] - a[0]) * (Y - a[1]) - (b[1] - a[1]) * (X - a[0])) / area
                        if v < 0 or w < 0 or v + w > 1: continue
                        z = a[2] * (1 - v - w) + b[2] * v + c[2] * w
                        if (x, y) in ink and ink[x, y][0] <= z: continue
                        n = unit(add(add(mul(normals[f[q[0]]], 1 - v - w), mul(normals[f[q[1]]], v)), mul(normals[f[q[2]]], w)))
                        U, V = (sum(uv[q[i]][k_] * t for i, t in enumerate((1 - v - w, v, w))) for k_ in (0, 1))
                        way = unit(points[f[q[0]]])
                        side = -dot(n, unit((way[0], 0, way[2])))
                        glow = max(0, dot(n, unit((-.24, .2, -.97)))) * .9
                        light = add(mul((.66, .68, .72), .35 + .65 * max(0, side)), mul((1, .6, .32), glow))
                        foot = smoothstep(base + .0005, base + .0035, pi / 2 - Y / (H * fine) * pi + .0012 * side)     # it sinks into a small heap of snow
                        color = tuple(p_ * q_ for p_, q_ in zip(bark(U, V), light))
                        if stands:                      # beside the camera's picture the heap can be seen, and the trunk darkens toward it
                            up = pi / 2 - Y / (H * fine) * pi - heap(atan2(way[0], -way[2]), stands[0], base, stands[2])
                            if up > -.0008: ink[x, y] = (z, mul(color, .55 + .45 * smoothstep(0, .012, up)))
                            continue
                        if foot > 0: ink[x, y] = (z, mix(mul(SHADE, 1.10), color, foot))
    drawn = {}
    for (x, y), (_, c) in ink.items(): drawn.setdefault((x // fine % W, y // fine), []).append(c)
    for (x, y), found in drawn.items():
        share = len(found) / fine ** 2
        rows[y][x] = mix(rows[y][x], mul(tuple(sum(c[k] for c in found) for k in range(3)), 1 / len(found)), min(1, share))
    return balance(rows)


def sky_file(path, rows):
    """Write rows of light as a Radiance picture."""
    width = len(rows[0])
    out = bytearray(f"#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y {len(rows)} +X {width}\n".encode())
    for row in rows:
        coded = []
        for c in row:
            m, e = math.frexp(max(c))
            k = m * 256 / max(c)
            coded.append((int(c[0] * k), int(c[1] * k), int(c[2] * k), e + 128))
        out += bytes((2, 2, width >> 8, width & 255))
        for channel in range(4):
            values = bytes(c[channel] for c in coded)
            i = 0
            while i < width:                             # runs of equal bytes, and other bytes as they are
                run = 1
                while i + run < width and run < 127 and values[i + run] == values[i]: run += 1
                if run > 3:
                    out += bytes((128 + run, values[i])); i += run
                    continue
                start = i
                while i < width and i - start < 128 and not (i + 3 < width and values[i] == values[i + 1] == values[i + 2] == values[i + 3]): i += 1
                out += bytes((i - start,)) + values[start:i]
    path.write_bytes(out)
    return path


def open_with_sky(s, folder, name, rows):
    """Begin with a project whose sky is our own picture. The app imports such a sky from a file, and a tool cannot,
    so the picture goes into a saved empty project, which is then opened."""
    package = folder / "sky.macpoly"
    calls = [("scene_new", {"template": "empty", "name": name}), ("scene_save", {"path": str(package)})]
    requests = [{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-03-26", "clientInfo": {"name": "MacPolyExamples", "version": "3.0"}}}]
    requests += [{"jsonrpc": "2.0", "id": i, "method": "tools/call", "params": {"name": t, "arguments": a}} for i, (t, a) in enumerate(calls, 2)]
    subprocess.run([BINARY, "mcp"], input="\n".join(map(json.dumps, requests)) + "\n", text=True, capture_output=True, timeout=900, check=True)
    if not package.exists(): raise RuntimeError("The empty project could not be saved.")
    picture = sky_file(folder / "sky.hdr", rows).read_bytes()
    digest = hashlib.sha256(picture).hexdigest()
    (package / "images").mkdir(exist_ok=True)
    (package / f"images/{digest}.hdr").write_bytes(picture)
    scene = json.loads((package / "scene.json").read_text())
    key = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{name}/sky"))
    scene["resources"].setdefault("imageResources", []).append({"displayName": "Winter Forest.hdr", "extension": "hdr", "id": key, "sha256": digest})
    scene["environment"].update(hdriImageID=key, hdriVisibleInBackground=True, hdriBackgroundBlur=0)
    data = json.dumps(scene, separators=(",", ":"), sort_keys=True).encode()
    (package / "scene.json").write_bytes(data)
    manifest = json.loads((package / "manifest.json").read_text())
    for entry in manifest["inventory"]:
        if entry["path"] == "scene.json": entry.update(bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
    manifest["inventory"].append({"bytes": len(picture), "path": f"images/{digest}.hdr", "sha256": digest})
    manifest["inventory"].sort(key=lambda e: e["path"])
    (package / "manifest.json").write_text(json.dumps(manifest, separators=(",", ":"), sort_keys=True))
    s.tool("scene_open", path=str(package))
