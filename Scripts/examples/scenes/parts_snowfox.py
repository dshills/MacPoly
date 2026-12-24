"""Shapes, fur and painted images for the fox in the snow.

Bodies are smooth blends of simple solids (a distance field), turned into quads. Fur is stored as small tiles:
each tile faces the way its hairs point and carries their color and length, and geometry nodes grow tufts on it.
"""
import struct
import zlib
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
TILE = .016          # how far one tile spreads its tufts to the side
UNIT_AREA = 24e-6    # area of a tile whose hairs have the plain length


def tuft(rng, hairs, length_, width, spread, segments, bend, stray, gather=.35):
    """Hairs along +Y from the origin. UV: across the hair, and 0 at the root to 1 at the tip."""
    m = SkinMesh()
    lean = rng.uniform(0, tau)
    lean = (cos(lean) * bend, 0, sin(lean) * bend)
    for h in range(hairs):
        a, r = rng.uniform(0, tau), spread * sqrt(rng.random())
        root = (cos(a) * r, 0, sin(a) * r)
        l = length_ * rng.uniform(.68, 1.08)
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
    """One long thin triangle that faces along the hair, lying across it."""
    across = unit(cross(normal, hair))
    along = cross(hair, across)
    turn = rng.uniform(-.35, .35)
    across = unit(add(across, mul(along, turn)))
    up = cross(hair, across)
    h = 2 * UNIT_AREA * size / TILE
    p = sub(p, mul(normal, .0015))
    a, b, c = add(p, mul(across, -TILE / 2)), add(p, mul(across, TILE / 2)), add(p, mul(up, h))
    if dot(cross(sub(b, a), sub(c, a)), hair) < 0: a, b = b, a
    m.add([a, b, c], [(0, 1, 2)], [[(white, black)] * 3], slot, False)


def grow(m, points, faces, field, look, count, rng, slots=(0, 1)):
    """Spread tiles over a surface. look(p, n) gives None or (hair direction, size, white, black, density, kind)."""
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
    k = 0
    for i in range(count):
        want = total * (i + rng.random()) / count
        while table[k][0] < want and k < len(table) - 1: k += 1
        _, a, b, c, n = table[k]
        u, v = sqrt(rng.random()), rng.random()
        p = add(add(mul(a, 1 - u), mul(b, u * (1 - v))), mul(c, u * v))
        if field:
            n = gradient(field, p)
            p = sub(p, mul(n, field(p)))
        info = look(p, n)
        if info is None: continue
        hair, size, white, black, _, kind = info
        tile(m, p, unit(hair), n, size, clamp(white), clamp(black), slots[kind], rng)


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
    for k, (tiles, tufts, each, tiles_total) in enumerate(layers):
        a, b, scatter, copies = f"Tiles {k + 1}", f"Tuft {k + 1}", f"Roots {k + 1}", f"Fur {k + 1}"
        steps += [{"do": "add", "kind": "separateGeometry", "name": a, "settings": {"domain": "face"}},
                  {"do": "add", "kind": "separateGeometry", "name": b, "settings": {"domain": "face"}},
                  {"do": "connect", "from": source, "fromSocket": "Geometry" if source == "Group Input" else "Rest", "to": a, "toSocket": "Geometry"},
                  {"do": "connect", "from": a, "fromSocket": "Rest", "to": b, "toSocket": "Geometry"},
                  {"do": "add", "kind": "distributePointsOnFaces", "name": scatter, "settings": {"count": int(tiles_total * each), "seed": 11 + k, "minScale": .82, "maxScale": 1.15}},
                  {"do": "add", "kind": "instanceOnPoints", "name": copies, "settings": {"alignNormal": True}},
                  {"do": "connect", "from": a, "fromSocket": "Selected", "to": scatter, "toSocket": "Geometry"},
                  {"do": "connect", "from": scatter, "fromSocket": "Points", "to": copies, "toSocket": "Points"},
                  {"do": "connect", "from": b, "fromSocket": "Selected", "to": copies, "toSocket": "Instance"}]
        source = b
        fields += [(a, pick_slot(tiles)), (b, pick_slot(tufts)), (scatter, program({
            "area": ("faceArea",), "unit": ("constant", {}, UNIT_AREA), "size": ("divide", {"a": "area", "b": "unit"}), "even": ("divide", {"a": "unit", "b": "area"}),
            "uv": ("uv",), "w": ("x", {"vector": "uv"}), "b": ("y", {"vector": "uv"}), "seed": ("constant", {}, 5 + k), "luck": ("random", {"seed": "seed"}),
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


# ---- The forest behind, already out of focus --------------------------------
SKY = (.27, .33, .46)


def wall_angle(u): s = 2 * u - 1; return pi * (.26 * s + .74 * s ** 5)     # more pixels in front of the camera
def wall_height(v): return -1.5 + 10.2 * (.55 * v + .45 * v * v)


def paint_forest(path, sun, W=1400, H=360, seed=7):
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
    top = 1.35                                   # the picture holds light up to this
    return write_png(path, W, H, lambda x, y: srgb([clamp(v / top) for v in image[y][x]])), top


def forest_wall(radius, centre, tall):
    m = SkinMesh()
    cols, rows = 56, 8
    points = [(centre[0] + radius * sin(wall_angle(i / cols)), wall_height(j / rows) * tall, centre[1] - radius * cos(wall_angle(i / cols))) for j in range(rows + 1) for i in range(cols + 1)]
    faces, uvs = [], []
    for j in range(rows):
        for i in range(cols):
            q = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
            faces.append(tuple(b * (cols + 1) + a for a, b in q))
            uvs.append([(lerp(.5 / 1400, 1 - .5 / 1400, a / cols), 1 - b / rows) for a, b in q])
    return m.add(points, faces, uvs, 0)
