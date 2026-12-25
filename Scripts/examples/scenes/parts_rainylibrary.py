"""The sleeping cat, the books, the wood, the knitting and the painted images for RainyLibrary.

The cat is a smooth blend of simple solids (a distance field) turned into a mesh. Its fur is stored as small tiles that
face along the hair and carry its color and length; geometry nodes grow tufts on them."""
import struct
import subprocess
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


def jpeg(path, quality=70):
    """A painted picture as JPEG, with macOS's own converter: a quarter of the size."""
    out = str(path)[:-4] + ".jpg"
    subprocess.run(["/usr/bin/sips", "-s", "format", "jpeg", "-s", "formatOptions", str(quality), str(path), "--out", out], check=True, capture_output=True)
    return out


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

    def clean(self, tolerance=2e-6):
        """Merge the ends of zero-length edges and drop empty faces, and keep the UVs."""
        root = list(range(len(self.points)))
        def find(i):
            while root[i] != i:
                root[i] = root[root[i]]
                i = root[i]
            return i
        for f in self.faces:
            for a, b in zip(f, f[1:] + f[:1]):
                if a != b and length(sub(self.points[a], self.points[b])) < tolerance: root[find(a)] = find(b)
        kept, seen, order, points = [], set(), {}, []
        for f, u, slot, smooth_ in zip(self.faces, self.uv, self.slots, self.smooth):
            f = [find(i) for i in f]
            pairs = [(i, v) for i, v, before in zip(f, u, f[-1:] + f[:-1]) if i != before]
            f = tuple(i for i, _ in pairs)
            if len(f) < 3 or len(set(f)) < len(f) or tuple(sorted(f)) in seen: continue
            o, area = self.points[f[0]], (0.0, 0.0, 0.0)
            for a, b in zip(f[1:], f[2:]): area = add(area, cross(sub(self.points[a], o), sub(self.points[b], o)))
            if length(area) < 1e-11: continue
            seen.add(tuple(sorted(f)))
            for i in f:
                if i not in order:
                    order[i] = len(points)
                    points.append(self.points[i])
            kept.append((tuple(order[i] for i in f), [v for _, v in pairs], slot, smooth_))
        self.points = points
        self.faces, self.uv, self.slots, self.smooth = ([k[n] for k in kept] for n in range(4))
        return self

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


def tile(m, p, hair, normal, size, white, black, slot, rng, wide=TILE):
    """One long thin triangle that faces along the hair, lying across it."""
    across = unit(cross(normal, hair))
    along = cross(hair, across)
    turn = rng.uniform(-.35, .35)
    across = unit(add(across, mul(along, turn)))
    up = cross(hair, across)
    h = 2 * UNIT_AREA * size / wide
    p = sub(p, mul(normal, .0012))
    a, b, c = add(p, mul(across, -wide / 2)), add(p, mul(across, wide / 2)), add(p, mul(up, h))
    if dot(cross(sub(b, a), sub(c, a)), hair) < 0: a, b = b, a
    m.add([a, b, c], [(0, 1, 2)], [[(white, black)] * 3], slot, False)


def grow(m, points, faces, field, look, count, rng, slots=(0, 1), wide=TILE):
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
        tile(m, p, unit(hair), n, size, clamp(white), clamp(black), slots[kind], rng, wide)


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


# ---- The cat, curled up. X right, Y up, Z toward the camera, on Y = 0 ------
# Neck, shoulder, ribs, waist and hips lie on one curve that runs round the back.
SPINE = [((.112, .082, .070), .050), ((.158, .080, .018), .068), ((.128, .090, -.052), .081), ((.040, .099, -.092), .088),
         ((-.060, .100, -.086), .089), ((-.140, .092, -.036), .086), ((-.172, .070, .030), .066)]
TAIL_LINE = [((-.196, .046, .010), .024), ((-.222, .036, .070), .023), ((-.186, .032, .138), .023), ((-.112, .031, .184), .023),
             ((-.030, .031, .206), .022), ((.045, .033, .206), .019), ((.100, .036, .186), .010)]
PAW = (-.040, .070, .176)


def cat_body_field():
    parts = [(cone(a, b, ra, rb), .05 if i else 0) for i, ((a, ra), (b, rb)) in enumerate(zip(SPINE, SPINE[1:]))]
    parts += [(egg((0, .045, .0), (.135, .050, .085)), .05),
              (turned_egg((-.108, .070, .072), (.088, .064, .058), 24), .035),          # thigh
              (turned_egg((.140, .062, .062), (.052, .054, .062), 10), .04),            # shoulder blade
              (cone((-.055, .030, .118), (.030, .024, .142), .027, .021), .02),         # hind foot, half hidden
              (cone((.120, .045, .100), (.030, .050, .150), .030, .023), .03),          # fore leg
              (cone((.030, .050, .150), PAW, .022, .0185), .012)]
    for k in (-1, 0, 1):                                                              # toes
        parts.append((egg((PAW[0] - .016 + .003 * abs(k), PAW[1] - .001, PAW[2] + .003 + k * .0098), (.0125, .0098, .0068)), .005))
    return joined(parts)


def turned_egg(c, r, yaw):
    f = egg((0, 0, 0), r)
    ca, sa = cos(yaw * pi / 180), sin(yaw * pi / 180)
    def g(p):
        x, y, z = p[0] - c[0], p[1] - c[1], p[2] - c[2]
        return f((x * ca - z * sa, y, x * sa + z * ca))
    return g


def along(line, p):
    """Share of the way along a line, distance walked, and direction there."""
    best, walked = (1e9, 0, 0, (1, 0, 0)), 0.0
    for i, ((a, _), (b, _)) in enumerate(zip(line, line[1:])):
        d = sub(b, a)
        l = length(d)
        t = clamp(dot(sub(p, a), d) / (l * l))
        gap = length(sub(p, add(a, mul(d, t))))
        if gap < best[0]: best = (gap, (i + t) / (len(line) - 1), walked + t * l, unit(d))
        walked += l
    return best[1:]


def cat_body_look(p, n):
    x, y, z = p
    if n[1] < -.35 and y < .035: return None
    t, walked, d = along(SPINE, p)
    paw = smoothstep(.052, .030, length(sub(p, (PAW[0] - .004, PAW[1], PAW[2]))))
    leg = smoothstep(.060, .030, length(sub(p, add(PAW, (.045, -.016, -.018)))))
    flow = add(d, (0, -.42 - .35 * smoothstep(.10, .04, y), .10 * n[2]))
    thigh = smoothstep(.075, .045, length(sub(p, (-.108, .080, .100))))
    flow = mix(flow, (-.45, -.80, .30), thigh * .8)
    flow = mix(flow, (-1, -.05, .1), max(paw, leg))
    size = .74 + .30 * smoothstep(.10, .0, t) + .22 * smoothstep(.07, .025, y)
    size = lerp(size, .20, paw)
    size = lerp(size, .42, leg * (1 - paw))
    size *= 1 + .12 * noise(x * 26, y * 26, z * 26, 3)
    wave = walked / .056 + .45 * noise(x * 10, y * 10, z * 10, 4) + .10 * noise(x * 34, y * 34, z * 34, 9)
    stripe = smoothstep(.12, .55, sin(tau * wave)) * smoothstep(.030, .075, y)
    # A dark line along the back, broken here and there.
    stripe = max(stripe, .85 * smoothstep(.90, .985, n[1]) * smoothstep(.12, .15, y))
    stripe *= 1 - max(paw, leg)
    chest = smoothstep(.085, .045, length(sub(p, (.100, .040, .125))))
    white = max(paw, .9 * leg, chest, .55 * smoothstep(.050, .020, y))
    dense = 1.0 if z > -.06 or n[1] > .45 else .55
    kind = 0 if size > .55 else 1
    if kind: dense = 3.4 if paw > .3 else 2.6
    return lay(flow, n, lerp(17, 12, paw)), size, white, stripe * (1 - white) * .92, dense, kind


def cat_tail_field():
    return joined([(cone(a, b, ra, rb), .02) for (a, ra), (b, rb) in zip(TAIL_LINE, TAIL_LINE[1:])])


def cat_tail_look(p, n):
    if n[1] < -.55: return None
    t, walked, d = along(TAIL_LINE, p)
    size = lerp(.72, .98, smoothstep(.0, .35, t)) * (1 + .2 * noise(p[0] * 30, p[1] * 30, p[2] * 30, 8))
    size = lerp(size, .80, smoothstep(.75, 1, t))
    ring = smoothstep(.0, .65, sin(tau * walked / .062 + .8 * noise(p[0] * 20, p[1] * 20, p[2] * 20, 2)))
    tip = smoothstep(.86, .93, t + .02 * noise(p[0] * 50, p[1] * 50, p[2] * 50, 4))
    return lay(add(d, (0, .05, 0)), n, 21), size, tip, ring * (1 - tip) * .92, 1.0, 0


# ---- The head. The nose points along +X, Y is up ---------------------------
LID = [(.0465, -.0005, .0125), (.0425, -.0020, .0190), (.0370, -.0008, .0262), (.0300, .0035, .0325), (.0235, .0085, .0365)]


def cat_head_field():
    parts = [(egg((-.006, .006, 0), (.047, .040, .045)), 0),
             (egg((.022, .012, 0), (.028, .026, .030)), .02),
             (cone((.030, .004, 0), (.0540, -.0085, 0), .0185, .0100), .016)]
    for k in (1, -1):
        parts += [(egg((.006, -.014, k * .028), (.033, .024, .022)), .022),              # cheek
                  (egg((.0330, .0075, k * .0220), (.0130, .0110, .0125)), .010),         # closed eye
                  (egg((.0480, -.0160, k * .0098), (.0145, .0100, .0115)), .006)]        # whisker pad
    parts += [(egg((.0400, -.0265, 0), (.0135, .0075, .0110)), .006), (cone((-.030, -.012, 0), (-.060, -.030, 0), .040, .044), .04)]
    return joined(parts)


def cat_head_look(p, n):
    x, y, z = p
    a = abs(z)
    k = 1 if z > 0 else -1
    if x < -.066 or length(sub(p, (.0650, -.0070, 0))) < .0096: return None
    q = (x, y, a)
    _, _, _ = 0, 0, 0
    lid = min(length(sub(q, mix(u, v, i / 3))) for u, v in zip(LID, LID[1:]) for i in range(4))
    back = smoothstep(.040, .0, x)
    flow = add((-1, .32 * smoothstep(-.006, .01, y), 0), mul((0, -.35, k * .8), smoothstep(.012, -.012, y)))
    flow = mix(flow, (-.35, -1, k * .25), smoothstep(-.45, -.85, n[1]))
    size = lerp(.105, .30, smoothstep(.050, .018, x) * smoothstep(-.012, .012, y))
    size = max(size, lerp(.085, .19, smoothstep(.050, .015, x)))
    size = lerp(size, .50, smoothstep(.010, -.030, x))
    ruff = smoothstep(.022, -.012, x) * smoothstep(.006, -.022, y)
    size = lerp(size, .82, ruff)
    size = lerp(size, .85, smoothstep(-.030, -.055, x))
    size *= 1 + .18 * noise(x * 70, y * 70, z * 70, 2)
    grain = .0022 * noise(x * 120, y * 120, z * 120, 6)
    # White: muzzle, chin, throat and a thin blaze that ends between the eyes.
    muzzle = smoothstep(.0290, .0235, length((x - .050, (y + .0195) * 1.05, z * .92)) + grain)
    blaze = smoothstep(.0052, .0030, a + grain + .0026 * smoothstep(.0, .022, y)) * smoothstep(.026, .012, y) * smoothstep(.02, .035, x)
    white = max(muzzle, blaze, smoothstep(-.021, -.029, y + grain * 2) * smoothstep(-.05, -.02, x + .0))
    pale = .62 * smoothstep(.0085, .0045, lid)                                         # light rims around the eyes
    # Dark: the M on the brow, a line from the corner of the eye and one over the cheek.
    dark = 0.0
    if y > .010:
        for line in (.0065, .0170, .0275):
            bow = line * (1 + .30 * smoothstep(.02, .045, y)) + .0030 * sin(x * 210)
            dark = max(dark, smoothstep(.0034, .0014, abs(a - bow) + grain * .6))
        dark *= smoothstep(.0145, .021, y) * smoothstep(-.050, -.030, x + .012)
    for (u, v) in (((.021, .009, .040), (-.022, .000, .050)), ((.028, -.012, .034), (-.012, -.022, .049))):
        d = sub(v, u)
        t = clamp(dot(sub(q, u), d) / dot(d, d))
        dark = max(dark, smoothstep(.0048, .0020, length(sub(q, add(u, mul(d, t)))) + grain) * .95)
    white = max(white, pale * (1 - dark))
    dark *= 1 - max(muzzle, blaze)
    kind = 0 if size > .55 else 1
    lift = lerp(13, 26, back)
    brow = smoothstep(.004, .016, y) * (1 - back)
    return lay(flow, n, lift + 5 * brow), size, white, dark * .95, (1.0 if kind == 0 else lerp(4.6, 2.6, back) * (1 + .5 * brow)), kind


EAR_TALL = .058


def cat_ear_point(a, t, side, out=0.0):
    w = .0290 * (1 - t ** 1.75) ** .82
    cup = .0125 * (1 - t * .6)
    q = (-(1 - a * a) * cup + out - .006 * t * t, t * EAR_TALL, a * w)
    q = rotate(q, (side * 20, 0, 0))
    q = rotate(q, (0, -side * 28, 0))
    return add(q, (-.006 - .006 * t, .031, side * .0270))


def cat_ear(side):
    n, m = 12, 14
    front = [[cat_ear_point(2 * i / n - 1, j / m * .975, side) for i in range(n + 1)] for j in range(m + 1)]
    behind = [[cat_ear_point(2 * i / n - 1, j / m * .975, side, -.0028 * (1 - (2 * i / n - 1) ** 2)) for i in range(n + 1)] for j in range(m + 1)]
    inner = [(j * (n + 1) + i, j * (n + 1) + i + 1, (j + 1) * (n + 1) + i + 1, (j + 1) * (n + 1) + i) for j in range(m) for i in range(n)]
    def good(ps, fs, want):
        f = fs[len(fs) // 2]
        q = cross(sub(ps[f[1]], ps[f[0]]), sub(ps[f[2]], ps[f[0]]))
        return fs if q[0] * want > 0 else [g[::-1] for g in fs]
    points, back = [p for r in front for p in r], [p for r in behind for p in r]
    return (points, good(points, inner, 1)), (back, good(back, inner, -1))


def cat_ear_look(side, inside):
    tip, root = cat_ear_point(0, .975, side), cat_ear_point(0, 0, side)
    up = unit(sub(tip, root))
    def look(p, n):
        t = clamp(dot(sub(p, root), up) / EAR_TALL)
        rim = [cat_ear_point(a, t * .975, side) for a in (-1, 1)]
        edge = min(length(sub(p, q)) for q in rim)
        if inside:
            near = min(rim, key=lambda q: length(sub(p, q)))
            if (edge > .010 and t > .3) or edge < .0035 or t > .82: return None
            flow = add(mul(up, .8), mul(unit(sub(cat_ear_point(0, t, side), near)), .7))
            size = lerp(.34, .12, smoothstep(.05, .75, t))
            return lay(flow, n, 24), size, .55, 0, .9, 1
        if edge < .0022: return None
        return lay(up, n, 10), lerp(.20, .10, t), 0, .30 + .60 * smoothstep(.25, .80, t), 2.6, 1
    return look


def onto(field, p, off=0.0):
    for _ in range(6):
        p = sub(p, mul(gradient(field, p), field(p) - off))
    return p


def cat_face_parts():
    """Slots: 0 closed eyes and lips, 1 nose, 2 whiskers"""
    m = SkinMesh()
    field = cat_head_field()
    def base(p): return joined([(egg((.0632, -.0056, 0), (.0046, .0043, .0074)), 0), (egg((.0634, -.0102, 0), (.0036, .0038, .0031)), .004)])(p)
    holes = [cone((.0682, -.0080, k * .0026), (.0640, -.0072, k * .0060), .0012, .0008) for k in (1, -1)]
    groove = cone((.0680, -.0085, 0), (.0665, -.0145, 0), .0005, .0004)
    def nose(p):
        d = base(p)
        for h in holes + [groove]: d = -blend(-d, h(p), .0008)
        return d
    points, faces = polygonize(nose, (.057, -.0155, -.0090), (.071, .001, .0090), .0014)
    m.add(points, faces, [[(0, 0)] * len(f) for f in faces], 1)
    rng = random.Random(4)
    for k in (1, -1):
        line = [onto(field, (x, y, k * z), .0028) for x, y, z in LID]
        line = [tuple(line[0])] + line[1:]
        path = smooth(line, 5)
        n = len(path) - 1
        m.plain(tube(path, [.00165 * (.45 + .75 * sin(pi * min(1, i / n * .9 + .08))) for i in range(n + 1)], 6), 0)
        for j in range(4):                                 # a few lashes at the outer corner
            p = path[n - 1 - j * 3]
            m.plain(tube([p, add(p, (-.0020, -.0030, k * .0035)), add(p, (-.0050, -.0042, k * .0070))], [.0004, .0003, .0001], 3), 0)
        lip = [onto(field, p, .0013) for p in ((.0625, -.0145, k * .0004), (.0610, -.0190, k * .0022), (.0570, -.0225, k * .0080), (.0480, -.0225, k * .0160), (.0400, -.0190, k * .0215))]
        path = smooth(lip, 4)
        m.plain(tube(path, [.00075 * (1 - .75 * i / (len(path) - 1)) for i in range(len(path))], 5), 0)
        for i in range(11):
            row = i % 4
            p = onto(field, (.0520 - .0045 * (i // 4), -.0115 - .0034 * row, k * .017), 0)
            d = unit((.05 - .30 * (i // 4) + rng.uniform(-.08, .08), .30 - .20 * row + rng.uniform(-.05, .05), k * 1.0))
            l = rng.uniform(.050, .074)
            m.plain(tube([add(p, add(mul(d, l * t), (-.30 * l * t * t, -.30 * l * t * t, 0))) for t in (0, .2, .4, .6, .8, 1)],
                         [.00046, .00044, .00038, .0003, .0002, .00006], 3), 2)
        for i in range(3):
            p = onto(field, (.036, .0185, k * (.016 + .004 * i)), 0)
            d = unit((.45, 1, k * (.2 + .25 * i)))
            m.plain(tube([add(p, add(mul(d, .036 * t), (-.012 * t * t, 0, 0))) for t in (0, .35, .7, 1)], [.00032, .00028, .0002, .00006], 4), 2)
    return m


def smooth(points, steps=6):
    out, n = [], len(points)
    for i in range(n - 1):
        a, b, c, d = points[max(0, i - 1)], points[i], points[i + 1], points[min(n - 1, i + 2)]
        for k in range(steps):
            t = k / steps
            out.append(tuple(.5 * (2 * q + (r - p) * t + (2 * p - 5 * q + 4 * r - s) * t * t + (3 * q - p - 3 * r + s) * t ** 3) for p, q, r, s in zip(a, b, c, d)))
    return out + [tuple(points[-1])]


PINK = .00601          # the tile width that marks the inside of an ear
COAT, COAT2, CREAM, RUST = (.80, .335, .085), (.66, .235, .050), (.92, .84, .72), (.250, .062, .012)


def furred(s, name, surfaces, count, seed, at, rot, scale=1, each=(2.0, 2.0), under=.0035):
    """surfaces: (points, faces, field, look, share of tiles, tile width)"""
    rng = random.Random(seed)
    m = SkinMesh()
    for points, faces, field, look, share, wide in surfaces:
        grow(m, points, faces, field, look, int(count * share), rng, wide=wide)
    sizes = [0.0, 0.0]
    for f, slot in zip(m.faces, m.slots):
        a, b, c = (m.points[i] for i in f)
        sizes[slot] += length(cross(sub(b, a), sub(c, a))) * .5 / UNIT_AREA
    tiles = [m.slots.count(k) for k in (0, 1)]
    long_, short = tuft(rng, 9, .031, .00115, .0072, 2, .20, .085, .80), tuft(rng, 14, .032, .0024, .0205, 1, .12, .07, .98)
    m.add(long_.points, long_.faces, long_.uv, 2)
    m.add(short.points, short.faces, short.uv, 3)
    for points, faces, field, look, share, wide in surfaces:
        colors = []
        for p in points:
            info = look(p, gradient(field, p) if field else (0, 1, 0))
            colors.append((2, 0) if wide == PINK else (clamp(info[2]), clamp(info[3])) if info else (.6, 0))
        skin = [sub(p, mul(gradient(field, p), under)) for p in points] if field else points
        m.add(skin, faces, [[(lerp(.03, .86, colors[i][0]) if colors[i][0] <= 1 else .985, lerp(.97, .03, colors[i][1])) for i in f] for f in faces], 4)
    s.mesh(name, m, ["Cat Fur", "Cat Fur", "Cat Fur", "Cat Fur", "Cat Skin"], at, rot, scale)
    fur_graph(s, name, [(i, i + 2, each[i], sizes[i]) for i in (0, 1) if tiles[i]], COAT, COAT2, CREAM, RUST)
    print(f"  {name}: {tiles} tiles, {int(tiles[0] * each[0] * 81 + tiles[1] * each[1] * 33):,} triangles of fur")


HEAD_AT, HEAD_TURN, HEAD_SIZE = (.060, .104, .128), (-9, -104, -7), 1.24


def cat(s, folder, at, yaw=0.0, size=1.0):
    s.tool("image_add", name="Hair Shade", path=write_png(folder / "hair.png", 8, 32, lambda x, y: srgb([
        (lerp(.52, 1.0, (y / 31) ** .8) * (.86 + .14 * ((x * 5) % 8) / 7)) * k for k in (1, lerp(.88, 1, y / 31), lerp(.78, 1, y / 31))])))
    def skin(x, y):
        if x == 15: return srgb((.74, .25, .19))
        return srgb(mul(mix(RUST, mix(mix(COAT, COAT2, .5), CREAM, min(1, x / 13)), y / 15), .74))
    s.tool("image_add", name="Cat Colors", path=write_png(folder / "skin.png", 16, 16, skin))
    s.material("Cat Fur", (1, 1, 1), .56, subsurface=.14, subsurfaceColor=[1, .50, .20])
    s.material("Cat Skin", (1, 1, 1), .85)
    s.tool("build_steps", label="Cat colors", steps=[
        {"op": "material.texture", "materialID": "Cat Fur", "channel": "baseColor", "imageID": "Hair Shade", "settings": {"wrap": "clampToEdge"}},
        {"op": "material.texture", "materialID": "Cat Skin", "channel": "baseColor", "imageID": "Cat Colors", "settings": {"wrap": "clampToEdge"}}])
    s.material("Closed Eyes", (.012, .005, .004), .6)
    s.material("Pink Nose", (.86, .27, .23), .38, clearcoat=.5, clearcoatRoughness=.3, subsurface=.4, subsurfaceColor=[1, .35, .28])
    s.material("Whiskers", (.95, .92, .86), .35, emissive=[.16, .145, .12])
    turn = (0, yaw, 0)
    def place(p): return add(at, rotate(mul(p, size), turn))
    f = cat_body_field()
    points, faces = polygonize(f, (-.29, -.01, -.21), (.27, .22, .22), .0268)
    furred(s, "Sleeping Cat", [(points, faces, f, cat_body_look, 1, .020)], 1250, 1, at, turn, size, (6.6, 6.6))
    f = cat_tail_field()
    points, faces = polygonize(f, (-.27, -.01, -.04), (.13, .09, .25), .0147)
    furred(s, "Cat Tail", [(points, faces, f, cat_tail_look, 1, .018)], 520, 2, at, turn, size, (4.65, 2))
    f = cat_head_field()
    points, faces = polygonize(f, (-.115, -.085, -.065), (.075, .055, .065), .0104)
    parts = [(points, faces, f, cat_head_look, .80, .0085)]
    for side in (1, -1):
        (a, b), (c, d) = cat_ear(side)
        parts += [(a, b, None, cat_ear_look(side, True), .04, PINK), (c, d, None, cat_ear_look(side, False), .05, .006)]
    q, rot = place(HEAD_AT), (HEAD_TURN[0], HEAD_TURN[1] + yaw, HEAD_TURN[2])
    furred(s, "Cat Head", parts, 1850, 3, q, rot, HEAD_SIZE * size, (5.0, 6.1), .0024)
    s.mesh("Cat Face", cat_face_parts(), ["Closed Eyes", "Pink Nose", "Whiskers"], q, rot, HEAD_SIZE * size)


# ---- Materials that need pictures -------------------------------------------
def wood_picture(path, light, dark, seed=1, W=512, H=1024, bumps=None):
    """Old oiled wood: growth rings in long arches, fine fibers and open pores that run up the picture. `bumps` gets their relief."""
    relief = [[0.0] * W for _ in range(H)]
    colors = []
    for y in range(H):
        v, row = y / H, []
        for x in range(W):
            u = x / W
            c = u - .5 + .16 * noise(v * 1.7, 3, 0, seed)
            bend = 15 * sqrt(c * c + .010 + .05 * (v - .5) ** 2) + .55 * noise(u * 5, v * 2.2, 0, seed + 1)
            ring = bend % 1
            late = smoothstep(.35, .93, ring) * smoothstep(1.0, .95, ring)          # slow to darken, then a sharp edge
            fiber = noise(u * 170, v * 5, 0, seed + 2)
            fine = noise(u * 75, v * 2.4, 0, seed + 4)
            pore = smoothstep(.34, .74, noise(u * 210, v * 24, 0, seed + 3)) * (.45 + .55 * (1 - late))
            t = clamp(.56 - .20 * late + .08 * fine + .06 * fiber + .16 * noise(u * 2, v * 2, 4, seed))
            row.append(mul(mix(dark, light, t), 1 - .26 * pore))
            relief[y][x] = .22 * fiber + .12 * fine - .95 * pore - .20 * late
        colors.append(row)
    if bumps:
        def slope(x, y):
            gx = relief[y][min(W - 1, x + 1)] - relief[y][max(0, x - 1)]
            gy = relief[min(H - 1, y + 1)][x] - relief[max(0, y - 1)][x]
            return tuple(k * .5 + .5 for k in unit((-gx * .55, -gy * .55, 1)))
        write_png(bumps, W, H, slope)
    return write_png(path, W, H, lambda x, y: srgb(colors[y][x]))


SPINES = 32
def spine_picture(path, W=1024, H=512, seed=5):
    """32 book spines, 16 across and 2 down. The last one is paper."""
    rng = random.Random(seed)
    tones = [(.30, .035, .030), (.030, .085, .060), (.030, .055, .13), (.42, .22, .045), (.12, .045, .025), (.48, .38, .24), (.17, .030, .070), (.045, .11, .13),
             (.22, .11, .045), (.60, .50, .36), (.050, .045, .050), (.36, .10, .035)]
    cells = []
    for k in range(SPINES):
        c = mul(tones[k % len(tones)], rng.uniform(.75, 1.25))
        gold = (.75, .48, .14) if sum(c) < .75 else (.22, .08, .035)
        bands = sorted(rng.uniform(.06, .94) for _ in range(rng.choice((2, 3, 4))))
        if rng.random() < .6: bands = [.09, .115, .885, .91]
        top, tall = rng.uniform(.18, .30), rng.uniform(.18, .38)
        label = mul(rng.choice(tones), .8) if rng.random() < .4 else None
        words = [(rng.uniform(.05, .95), rng.uniform(.02, .06)) for _ in range(30)]
        cells.append((c, gold, bands, top, tall, label, words, rng.random()))
    def pixel(x, y):
        k = x * 16 // W + 16 * (y * 2 // H)
        u, v = (x * 16 / W) % 1, (y * 2 / H) % 1
        if k == SPINES - 1:
            return srgb(mul((.74, .62, .44), .80 + .20 * noise(u * 40, v * 1.5, 0, 3) + .06 * noise(u * 9, v * 9, 0, 4)))
        c, gold, bands, top, tall, label, words, luck = cells[k]
        c = mul(c, 1 + .28 * noise(u * 7 + k, v * 26, 0, 2) + .14 * noise(u * 20, v * 80, 0, 8))
        rub = smoothstep(.10, .0, min(u, 1 - u)) * .5 + smoothstep(.03, .0, min(v, 1 - v))
        c = mix(c, add(mul(c, 1.6), (.05, .035, .02)), clamp(rub + .3 * noise(u * 9, v * 40, 0, 5)) * .7)
        if label and top - .04 < v < top + tall + .04 and .06 < u < .94: c = label
        if any(abs(v - b) < .006 for b in bands): c = gold
        # Rows of small marks where the title stands. They read as lettering from a step away.
        if top < v < top + tall:
            row = (v - top) / tall * 9
            if .25 < row % 1 < .75 and int(row) % 3 != 2:
                w = .20 + .16 * ((int(row) * 7 + k) % 5) / 5
                if abs(u - .5) < w and noise(u * 26 + k * 3, int(row) * 5, 0, 7) > -.25: c = gold
        elif luck > .5 and hypot((u - .5) * .55, v - .78) < .035: c = gold
        return srgb(c)
    return write_png(path, W, H, pixel)


def page_picture(path, W=320, H=440):
    rng = random.Random(8)
    lines = []
    for row in range(30):
        x, words = .13, []
        if row % 9 == 0: x += .06
        end = .87 if row % 9 != 8 else rng.uniform(.35, .7)
        while x < end:
            w = rng.uniform(.02, .085)
            words.append((x, min(end, x + w))); x += w + .014
        lines.append(words)
    def pixel(x, y):
        u, v = x / W, y / H
        c = mul((.86, .77, .60), .95 + .05 * noise(u * 5, v * 6, 0, 1) - .10 * smoothstep(.06, .0, min(u, v, 1 - u, 1 - v)))
        row = (v - .10) / .80 * 30
        if 0 <= row < 30 and .28 < row % 1 < .72:
            for a, b in lines[int(row)]:
                if a < u < b and noise(u * 170, v * 260, 0, 2) > -.35: c = mix(c, (.10, .075, .055), .72)
        return srgb(c)
    return write_png(path, W, H, pixel)


def linen_picture(path, base, stripe=None, size=192):
    def pixel(x, y):
        warp = .5 + .5 * sin(tau * x / 4), .5 + .5 * sin(tau * y / 4)
        over = warp[0] if (x // 4 + y // 4) % 2 else warp[1]
        c = base
        if stripe and (x // 8) % 12 in (0, 2): c = stripe
        return srgb(mul(c, .72 + .30 * over + .10 * noise(x * .4, y * .05, 0, 3) + .10 * noise(x * .05, y * .4, 0, 4)))
    return write_png(path, size, size, pixel)


def rug_picture(path, W=440, H=300):
    red, navy, cream, gold = (.26, .035, .030), (.025, .045, .095), (.60, .48, .32), (.44, .24, .07)
    def pixel(x, y):
        # Folded into one quarter, so that it mirrors like a woven rug.
        u, v = abs(x + .5 - W / 2) / (W / 2), abs(y + .5 - H / 2) / (H / 2)
        px, py = (1 - u) * W / 2, (1 - v) * H / 2
        edge = min(px, py)
        c = red
        if edge < 8: c = navy
        elif edge < 11: c = cream
        elif edge < 36:
            k = (px if py < px else py) / 24
            c = navy
            d = abs(k % 1 - .5) + abs((edge - 23.5) / 26)
            if d < .40: c = gold
            if d < .28: c = red
            if d < .12: c = cream
        elif edge < 39: c = cream
        elif edge < 43: c = gold
        else:
            d = u * 1.0 + v * .95
            a = atan2(v, u + 1e-6)
            star = hypot(u * 1.25, v) * (1 + .13 * cos(a * 12))
            if d < .98: c = navy
            if abs(d - .98) < .02: c = cream
            if star < .52: c = red
            if abs(star - .52) < .025 or abs(star - .30) < .02: c = gold
            if star < .20: c = cream
            if star < .12: c = navy
            f = hypot((u * 7) % 1 - .5, (v * 5) % 1 - .5)
            if star > .58 and f < .22: c = gold if d < .98 else navy
            if star > .58 and f < .10: c = cream
        c = mul(c, .82 + .20 * noise(x * .9, y * .9, 0, 2) + .22 * noise(x * .02, y * .025, 0, 3) + .08 * noise(x * .03, y * 1.2, 0, 6))
        return srgb(mix(c, (.33, .24, .17), clamp(.22 + .30 * noise(x * .015, y * .02, 0, 9))))
    return write_png(path, W, H, pixel)


def city_picture(path, W=1400, H=800, seed=21):
    """A wet city at blue hour, far out of focus: soft towers and large round lights."""
    rng = random.Random(seed)
    rows = []
    for y in range(H):
        v = 1 - y / H
        rows.append([list(mul(mix((.075, .165, .37), (.010, .030, .110), smoothstep(.30, .85, v)), 1 + .22 * fbm(x * .006, y * .010, 0, 3, 3))) for x in range(W)])
    for layer, (count, tone, blur, low, high) in enumerate(((17, (.036, .080, .19), 14, .34, .74), (14, (.018, .042, .110), 9, .22, .56), (11, (.008, .018, .050), 7, .10, .36))):
        for i in range(count):
            c = (i + rng.uniform(.1, .9)) / count * W
            half, top = rng.uniform(.018, .045) * W * (1 + .3 * layer), (1 - rng.uniform(low, high)) * H
            gable = rng.random() < .5
            for x in range(max(0, int(c - half - blur * 2)), min(W, int(c + half + blur * 2))):
                side = smoothstep(half + blur, half - blur, abs(x - c))
                t = top + (abs(x - c) * .9 if gable else 0)
                for y in range(max(0, int(t - blur * 2)), H):
                    a = side * smoothstep(t - blur, t + blur, y) * .92
                    p = rows[y][x]
                    for k in range(3): p[k] += (tone[k] - p[k]) * a
    hues = [(1.6, .56, .09)] * 7 + [(1.6, .80, .24)] * 5 + [(1.4, .24, .06)]
    placed = []
    for i in range(1500):
        x0, y0 = rng.random() * W, H * (1 - clamp(rng.gauss(.36, .12), .03, .74))
        r = lerp(5, 21, rng.random() ** 1.6)
        if len(placed) > 170 or any(hypot(x0 - a, y0 - b) < r + c + 3 for a, b, c in placed): continue
        placed.append((x0, y0, r))
        power, hue, e = lerp(.16, .62, rng.random() ** 1.5), rng.choice(hues), 2.5 + r * .14
        for y in range(max(0, int(y0 - r - e - 1)), min(H, int(y0 + r + e + 2))):
            for x in range(max(0, int(x0 - r - e - 1)), min(W, int(x0 + r + e + 2))):
                d = hypot(x - x0, y - y0)
                q = power * smoothstep(r + e, r - e, d) * (.84 + .16 * min(1, d / r) ** 3)
                if q > 0:
                    p = rows[y][x]
                    for k in range(3): p[k] += (hue[k] - .6 * p[k]) * q
    top = 1.6
    return write_png(path, W, H, lambda x, y: srgb([clamp(c / top) for c in rows[y][x]])), top


def steam_picture(path, W=128, H=256):
    """White with the wisps in the opacity, 8 bits each."""
    raw = bytearray()
    for y in range(H):
        raw.append(0)
        v = 1 - y / H
        for x in range(W):
            u, a = x / W * 2 - 1, 0.0
            for k, (at, wide, power) in enumerate(((-.10, .20, .60), (.12, .24, .50))):
                c = at * (1 + .5 * v) + (.10 + .62 * v) * noise(v * 2.4 + k * 3, k * 5.3, 1) + .10 * v * noise(v * 5.5, k * 9.1, 2)
                d = (u - c) / (wide * (.55 + 1.3 * v))
                a += power * exp(-d * d * (1.1 if d > 0 else 2.6)) * (.65 + .5 * noise(u * 3 + k, v * 5, 7))
            a *= smoothstep(0, .16, v) * smoothstep(.95, .25, v) * smoothstep(1, .6, abs(u))
            raw += bytes((255, 255, 255, int(clamp(a) * 52)))
    def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))
    return str(path)


# ---- Wood, books, cloth ------------------------------------------------------
class Wood(SkinMesh):
    """Boards with round edges. The grain follows the long side of each."""
    def __init__(self, seed=1):
        super().__init__()
        self.rng = random.Random(seed)

    def board(self, w, h, d, at=(0, 0, 0), rot=(0, 0, 0), bevel=.004, steps=1, slot=0):
        return self.solid(box(w, h, d, bevel, steps), at, rot, max(range(3), key=lambda k: (w, h, d)[k]), slot)

    def solid(self, m, at=(0, 0, 0), rot=(0, 0, 0), long_=1, slot=0):
        u0, v0, wide, tall = self.rng.random() * 3, self.rng.random() * 3, .34 * self.rng.uniform(.75, 1.7), .80 * self.rng.uniform(.8, 1.9)
        uvs = []
        for f in m.faces:
            n = m.normal(f)
            across = [k for k in range(3) if k != long_]
            k = across[0] if abs(n[across[0]]) < abs(n[across[1]]) else across[1]
            uvs.append([(u0 + m.points[i][k] / wide + (.37 if k == across[0] else 0), v0 + m.points[i][long_] / tall) for i in f])
        points = [add(rotate(p, rot) if any(rot) else p, at) for p in m.points]
        return self.add(points, m.faces, uvs, slot)


def book(m, w, h, d, design, move, whole=False):
    """A book that stands on Y = 0 with its spine toward +Z, w wide. move places its points."""
    u0, v0 = (design % 16) / 16, (design // 16) / 2
    def spine(a, b): return (u0 + lerp(.004, .0585, a), v0 + lerp(.006, .494, 1 - b))
    def flat(a, b): return (u0 + .0045, v0 + lerp(.05, .45, b))
    def paper(a, b): return (15 / 16 + lerp(.006, .056, a), .5 + lerp(.02, .48, b))
    r = min(w * .22, .006)
    line = [(-w / 2, -d / 2), (-w / 2, d / 2 - r), (0, d / 2), (w / 2, d / 2 - r), (w / 2, -d / 2)]
    points = [move((x, y, z)) for y in (0, h) for x, z in line]
    side = [flat(0, 0), flat(0, 0), flat(0, 1), flat(0, 1)]
    m.add(points, [(1, 2, 7, 6), (2, 3, 8, 7)], [[spine(a, 0), spine(b, 0), spine(b, 1), spine(a, 1)] for a, b in ((0, .5), (.5, 1))], 0, True)
    m.add(points, [(0, 1, 6, 5), (3, 4, 9, 8)], [side, side], 0, False)
    # The rim of the cover, then paper a little lower and further back.
    t, low, front = min(.0025, w * .16), .003, d / 2 - r - .001
    top = [move((x, h, z)) for x, z in line + [(w / 2 - t, -d / 2), (w / 2 - t, front), (-w / 2 + t, front), (-w / 2 + t, -d / 2)]]
    m.add(top, [(1, 7, 8, 0), (4, 5, 6, 3), (2, 3, 6, 7, 1)], [[flat(0, .5)] * n for n in (4, 4, 5)], 0, False)
    page = [paper(0, 0), paper(1, 0), paper(1, 1), paper(0, 1)]
    q = [move((x, h - low, z)) for x, z in ((-w / 2 + t, front), (w / 2 - t, front), (w / 2 - t, -d / 2 + .003), (-w / 2 + t, -d / 2 + .003))]
    m.add(q, [(0, 1, 2, 3)], [page], 0, False)
    if whole:
        q = [move((x, y, -d / 2 + .003)) for x, y in ((-w / 2 + t, 0), (w / 2 - t, 0), (w / 2 - t, h - low), (-w / 2 + t, h - low))]
        m.add(q, [(1, 0, 3, 2)], [page], 0, False)
        m.add(points[:5], [(4, 3, 2, 1, 0)], [[flat(0, .5)] * 5], 0, False)


def shelf_of_books(width, height, seed, gap=None):
    """A row on Y = 0 whose spines are near Z = 0, centred in X. `gap` leaves (start, end) free for an object."""
    rng = random.Random(seed)
    m = SkinMesh()
    x, last = -width / 2 + .004, -1
    def pick():
        nonlocal last
        k = rng.randrange(SPINES - 1)
        while k == last: k = rng.randrange(SPINES - 1)
        last = k
        return k
    while x < width / 2 - .02:
        if gap and gap[0] <= x < gap[1]: x = gap[1]; continue
        end = gap[0] if gap and x < gap[0] else width / 2
        kind = rng.random()
        if kind < .13 and end - x > .20:                           # a lying stack
            y, w = 0.0, rng.uniform(.17, .21)
            for _ in range(rng.randrange(2, 5)):
                t, d, l = rng.uniform(.018, .040), rng.uniform(.12, .15), w * rng.uniform(.82, 1)
                if y + t > height - .02: break
                yaw, at, c = rng.uniform(-7, 7), (x + w / 2 + rng.uniform(-.006, .006), y, -d / 2 - .012), pick()
                book(m, t, l, d, c, lambda p: add(at, rotate((p[1] - l / 2, t / 2 - p[0], p[2]), (0, yaw, 0))))
                y += t + .0005
            x += w + .008
        elif kind < .62 and end - x > .16:                         # a set of the same height
            h, d, c = rng.uniform(.62, .90) * height, rng.uniform(.125, .165), pick()
            for i in range(rng.randrange(2, 6)):
                t = rng.uniform(.020, .034)
                if x + t > end: break
                z = -d / 2 - .010 + rng.uniform(-.006, .004)
                x0 = x + t / 2
                k = c if h < .2 else pick()
                hh = h * rng.uniform(.95, 1.03)
                book(m, t, min(hh, height - .012), d, k, lambda p: add((x0, 0, z), p))
                x += t + .0008
        else:
            t, h, d = rng.uniform(.013, .042), rng.uniform(.58, .93) * height, rng.uniform(.115, .175)
            if x + t > end - .001:
                t = end - x - .001
                if t < .011:
                    x = end if gap and x < gap[0] else width
                    continue
            lean = rng.uniform(7, 15) if rng.random() < .16 and end - x > .10 else 0
            a = lean * pi / 180
            room = t * cos(a) + h * sin(a)
            if lean and x + room > end: lean = a = 0
            if lean:                                               # leans to the left on the book before it
                x0, z = x + h * sin(a), -d / 2 - .012
                c = pick()
                book(m, t, h, d, c, lambda p: add((x0, 0, z), rotate((p[0] + t / 2, p[1], p[2]), (0, 0, lean))))
                x += room + .004
            else:
                x0, z, c = x + t / 2, -d / 2 - .010 + rng.uniform(-.012, .004), pick()
                book(m, t, h, d, c, lambda p: add((x0, 0, z), p))
                x += t + rng.uniform(.0005, .003)
    return m


def knitted(place, across, rows, gauge, skip=None):
    """Chunky stitches. place(u, v) gives (point, normal) with u, v in stitches. Two leaning strands make each V."""
    m = SkinMesh()
    for j in range(rows):
        for i in range(across):
            if skip and skip(place(i + .5, j + .5)[0]): continue
            for side in (-1, 1):
                rings = []
                line = [(.5 + side * .06, -.36, -.20), (.5 + side * .27, .30, .85), (.5 + side * .42, 1.02, .05)]
                size = (.17, .33, .20)
                for (a, b, up), r in zip(line, size):
                    p, n = place(i + a, j + b)
                    q, _ = place(i + a + .1, j + b)
                    t = unit(sub(q, p))
                    p = add(p, mul(n, up * gauge * .34))
                    rings.append([add(p, add(mul(t, r * gauge * cos(pi * (k * 1.3 / 3 - .15)) * .98), mul(n, r * gauge * sin(pi * (k * 1.3 / 3 - .15))))) for k in range(4)])
                points = [p for ring in rings for p in ring]
                faces = [(k * 4 + c, k * 4 + (c + 1) % 4, k * 4 + 4 + (c + 1) % 4, k * 4 + 4 + c) for k in range(2) for c in range(3)]
                a, b, c = (points[z] for z in faces[4][:3])
                middle = mul(add(add(rings[1][0], rings[1][1]), add(rings[1][2], rings[1][3])), .25)
                if dot(cross(sub(b, a), sub(c, a)), sub(points[faces[4][0]], middle)) < 0: faces = [f[::-1] for f in faces]
                m.add(points, faces, [[(0, 0)] * 4] * len(faces), 0)
    return m


def stuffed(size, at, rot, blocks, fill=.135, n=20, steps=260, seed=1, leftovers=()):
    """A square pillow as cloth: two sheets sewn along the edge, filled, then left to sag against its neighbors.
    blocks(p) gives (depth, direction out) where p is inside something. Returns the points in place, the faces and the seam."""
    rng = random.Random(seed)
    ids, points, seam = {}, [], []
    for side in (1, -1):
        for j in range(n + 1):
            for i in range(n + 1):
                edge = i in (0, n) or j in (0, n)
                if side < 0 and edge: ids[(side, i, j)] = ids[(1, i, j)]; continue
                a, b = 2 * i / n - 1, 2 * j / n - 1
                bulge = 0 if edge else size * .16 * ((1 - a * a) * (1 - b * b)) ** .5
                ids[(side, i, j)] = len(points)
                points.append(add(at, rotate((a * size / 2, (b + 1) * size / 2, side * bulge + rng.uniform(-.0006, .0006)), rot)))
    seam = [ids[(1, i, 0)] for i in range(n)] + [ids[(1, n, j)] for j in range(n)] + [ids[(1, i, n)] for i in range(n, 0, -1)] + [ids[(1, 0, j)] for j in range(n, 0, -1)]
    faces, links, cell = [], {}, size / n
    for side in (1, -1):
        g = lambda i, j: ids[(side, i, j)]
        for j in range(n):
            for i in range(n):
                q = (g(i, j), g(i + 1, j), g(i + 1, j + 1), g(i, j + 1))
                faces.append(q if side > 0 else q[::-1])
                for a, b in ((q[0], q[2]), (q[1], q[3])): links[(min(a, b), max(a, b))] = (cell * sqrt(2), .16)
        for j in range(n + 1):
            for i in range(n + 1):
                for di, dj in ((1, 0), (0, 1)):
                    if i + di <= n and j + dj <= n:
                        a, b = g(i, j), g(i + di, j + dj)
                        links[(min(a, b), max(a, b))] = (cell, .5)
                    if i + 2 * di <= n and j + 2 * dj <= n:
                        a, b = g(i, j), g(i + 2 * di, j + 2 * dj)
                        links.setdefault((min(a, b), max(a, b)), (cell * 2, .018))
    links = [(a, b, l, k) for (a, b), (l, k) in links.items()]
    P, Q, home, want = [list(p) for p in points], [list(p) for p in points], points, fill * size ** 3
    for step in range(steps):
        calm = step / steps
        volume, push = 0.0, [[0.0, 0.0, 0.0] for _ in P]
        for a, b, c, d in faces:
            pa, pb, pc, pd = P[a], P[b], P[c], P[d]
            ux, uy, uz, vx, vy, vz = pc[0] - pa[0], pc[1] - pa[1], pc[2] - pa[2], pd[0] - pb[0], pd[1] - pb[1], pd[2] - pb[2]
            nx, ny, nz = (uy * vz - uz * vy) * .5, (uz * vx - ux * vz) * .5, (ux * vy - uy * vx) * .5
            volume += ((pa[0] + pc[0]) * .5 - at[0]) * nx + ((pa[1] + pc[1]) * .5 - at[1]) * ny + ((pa[2] + pc[2]) * .5 - at[2]) * nz
            for k in (a, b, c, d): push[k][0] += nx; push[k][1] += ny; push[k][2] += nz
        press = max(0.0, min(2.5, 1.0 + 5.0 * (1 - volume / 3 / want))) * .0011 / (cell * cell)
        for k, (p, q) in enumerate(zip(P, Q)):
            for z in range(3):
                v = (p[z] - q[z]) * (.90 - .12 * calm)
                q[z] = p[z]
                p[z] += v + push[k][z] * press * .5 + (home[k][z] - p[z]) * .0035
            p[1] -= .00016
        for _ in range(3):
            for a, b, l, k in links:
                p, q = P[a], P[b]
                x, y, z = q[0] - p[0], q[1] - p[1], q[2] - p[2]
                d = sqrt(x * x + y * y + z * z) or 1e-9
                f = (d - l) / d * k * .5
                if d < l and k > .1: f *= .16                          # cloth folds more easily than it stretches
                x *= f; y *= f; z *= f
                p[0] += x; p[1] += y; p[2] += z; q[0] -= x; q[1] -= y; q[2] -= z
        for p, q in zip(P, Q):
            for deep, out in blocks(p):
                for z in range(3):
                    p[z] += out[z] * deep
                    q[z] += (p[z] - q[z]) * .5                          # rubs instead of sliding
    return [tuple(p) for p in P], faces, seam


def corner_folds(a, b, waves, seed):
    """Folds that fan out of the corners of a pillow, -1 to 1. a and b run from 0 to 1."""
    total = 0.0
    for k, (u, v) in enumerate(((a, b), (1 - a, b), (a, 1 - b), (1 - a, 1 - b))):
        r, turn = hypot(u, v), atan2(v, u + 1e-6)
        total += sin(turn * waves + seed + k * 1.9 + 1.2 * noise(r * 5, k * 3, 0, seed)) * exp(-(r / .30) ** 2) * smoothstep(.02, .12, r) * smoothstep(0, .10, min(u, v))
    return total


def cloth_pictures(color, bumps, size=448):
    """Gray cloth, to be tinted by each material: threads, folds from the corners and puckers along the seam."""
    high = []
    for y in range(size):
        b, row = y / (size - 1), []
        for x in range(size):
            a = x / (size - 1)
            edge = min(a, b, 1 - a, 1 - b)
            t = a if min(b, 1 - b) < min(a, 1 - a) else b
            pucker = sin(t * 95 + 5 * noise(t * 9, b > .5, a > .5, 3)) * exp(-edge / .030) * (.6 + .5 * noise(t * 14, 2, 0, 4))
            row.append((corner_folds(a, b, 13, 4) + .5 * fbm(a * 4, b * 4, 0, 3, 5), pucker,
                        abs(sin(pi * x / 4)) if (x // 4 + y // 4) % 2 else abs(sin(pi * y / 4)), noise(x * .5, y * .06, 0, 6) + noise(x * .06, y * .5, 0, 7)))
        high.append(row)
    def height(x, y):
        fold, pucker, thread, slub = high[min(size - 1, max(0, y))][min(size - 1, max(0, x))]
        return fold * 7.5 + pucker * 2.0 + thread * .42 + slub * .16
    def slope(x, y): return tuple(k * .5 + .5 for k in unit(((height(x - 1, y) - height(x + 1, y)) * .75, (height(x, y - 1) - height(x, y + 1)) * .75, 1)))
    def tone(x, y):
        fold, pucker, thread, slub = high[y][x]
        return srgb([clamp(.60 + .22 * thread + .07 * slub + .12 * fold + .08 * pucker)] * 3)
    return write_png(color, size, size, tone), write_png(bumps, size, size, slope)


def pillow_mesh(points, faces, seam, size, n=20, seed=2):
    """Slots: 0 cloth, 1 piping. The picture of the cloth covers each side once."""
    m = SkinMesh()
    normals, place = [(0, 0, 0)] * len(points), {}
    for k, f in enumerate(faces):
        q = cross(sub(points[f[2]], points[f[0]]), sub(points[f[3]], points[f[1]]))
        for i in f: normals[i] = add(normals[i], q)
        i, j, back = k % n, k // n % n, k >= n * n
        c = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
        for v, (a, b) in zip(f, c[::-1] if back else c): place[v] = (a / n, b / n)
    points = [add(p, mul(unit(normals[i]), .046 * size * corner_folds(*place[i], 7, seed))) for i, p in enumerate(points)]
    for k in range(len(faces)):
        i, j, back = k % n, k // n % n, k >= n * n
        c = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
    # Crumpled quads become triangles. At a corner both sheets share two sewn edges, so the cut runs through the corner.
    whole, corners = [], {seam[0], seam[n], seam[2 * n], seam[3 * n]}
    for f in faces:
        at = next((z for z in range(4) if f[z] in corners), None)
        if at is None: whole += halves(points, f)
        else:
            a, b, c, d = f[at:] + f[:at]
            whole += [(a, b, c), (a, c, d)]
    m.add(points, whole, [[place[i] for i in f] for f in whole], 0)
    m.plain(tube([points[k] for k in seam[::2]], .0052, 5, closed=True), 1)
    return m


def nest(wide, deep, high):
    """The round velvet cushion under the cat: a sunken middle, a fat rim and folds that run to the edge."""
    m = SkinMesh()
    sides, rings = 52, 11
    def at(a, t):
        """t runs from the middle of the top over the rim to the bottom."""
        fold = .5 + .5 * sin(a * 15 + 1.3 * sin(a * 4))
        if t < .62:
            r = t / .62 * .80
            y = high * (.52 + .44 * smoothstep(.40, .80, r))
            y += high * .11 * (fold - .5) * smoothstep(.45, .76, r) + high * .10 * noise(cos(a) * r * 4, sin(a) * r * 4, 0, 6)
        else:
            b = (t - .62) / .38 * pi
            r = .80 + .20 * sin(b) * (.94 + .06 * fold)
            y = high * (.48 + .48 * cos(b)) * (1 if b > pi / 2 else 1 + .06 * (fold - .5))
        k = (abs(cos(a)) ** 2.6 + abs(sin(a)) ** 2.6) ** (-1 / 2.6)
        return (wide / 2 * r * k * cos(a), y, -deep / 2 * r * k * sin(a))
    rows = [[at(tau * i / sides, max(.02, j / (rings + 3))) for i in range(sides)] for j in range(rings + 4)]
    points = [p for r in rows for p in r]
    faces = [(j * sides + i, (j + 1) * sides + i, (j + 1) * sides + (i + 1) % sides, j * sides + (i + 1) % sides) for j in range(len(rows) - 1) for i in range(sides)]
    points.append((0, high * .52, 0))
    faces += [(len(points) - 1, i, (i + 1) % sides) for i in range(sides)]
    m.add(points, faces, [[(points[k][0] / .2, points[k][2] / .2) for k in f] for f in faces], 0)
    piping = [at(tau * i / sides, .62 + .38 * .46) for i in range(sides)]
    m.plain(tube([mul(p, 1) for p in piping], .0055, 5, closed=True), 1)
    return m


# ---- The window --------------------------------------------------------------
def arch_line(w, low, spring, rise, n=22):
    """Counterclockwise from the lower left corner."""
    line = [(-w / 2, low), (-w / 6, low), (w / 6, low), (w / 2, low), (w / 2, (low + spring) / 2)]
    return line + [(w / 2 * cos(pi * i / n), spring + rise * sin(pi * i / n)) for i in range(n + 1)] + [(-w / 2, (low + spring) / 2)]


def ring_wall(hole, box_):
    """The hole's points and the points of a rectangle around it at the same angles, corners included."""
    x0, x1, y0, y1 = box_
    cx, cy = 0.0, (min(p[1] for p in hole) + max(p[1] for p in hole)) / 2
    def cut(p):
        dx, dy = p[0] - cx, p[1] - cy
        t = min((x1 - cx) / dx if dx > 1e-9 else 1e9, (x0 - cx) / dx if dx < -1e-9 else 1e9, (y1 - cy) / dy if dy > 1e-9 else 1e9, (y0 - cy) / dy if dy < -1e-9 else 1e9)
        return (cx + dx * t, cy + dy * t)
    points = list(hole)
    for corner in ((x0, y0), (x1, y0), (x1, y1), (x0, y1)):
        d = (corner[0] - cx, corner[1] - cy)
        for i in range(len(points)):
            a, b = points[i], points[(i + 1) % len(points)]
            ca = d[0] * (a[1] - cy) - d[1] * (a[0] - cx)
            cb = d[0] * (b[1] - cy) - d[1] * (b[0] - cx)
            if ca <= 0 < cb and (a[0] - cx) * d[0] + (a[1] - cy) * d[1] > 0:
                t = ca / (ca - cb)
                if 1e-6 < t < 1 - 1e-6: points.insert(i + 1, (lerp(a[0], b[0], t), lerp(a[1], b[1], t)))
                break
    outer = [cut(p) for p in points]
    for corner in ((x0, y0), (x1, y0), (x1, y1), (x0, y1)):
        k = min(range(len(outer)), key=lambda i: hypot(outer[i][0] - corner[0], outer[i][1] - corner[1]))
        outer[k] = corner
    return outer, points


def rain_picture(path, W=1120, H=824, seed=12):
    """Drops and trails on the pane, mostly clear: a bright lower rim, a thin soft edge and a small highlight."""
    rng = random.Random(seed)
    image = [[(0.0, 0.0, 0.0, 0.0)] * W for _ in range(H)]
    def lay_on(x, y, c, a):
        if not (0 <= x < W and 0 <= y < H) or a <= .003: return
        r0, g0, b0, a0 = image[y][x]
        t = a + a0 * (1 - a)
        image[y][x] = tuple((n * a + o * a0 * (1 - a)) / t for n, o in zip(c, (r0, g0, b0))) + (t,)
    def drop(cx, cy, r, tint):
        squash, lean = rng.uniform(1.0, 1.25), rng.uniform(-.12, .12)
        for y in range(int(cy - r * 1.4 - 2), int(cy + r * 1.4 + 3)):
            for x in range(int(cx - r * 1.3 - 2), int(cx + r * 1.3 + 3)):
                v = (y + .5 - cy) / (r * squash)
                u = (x + .5 - cx) / r + lean * v
                d = hypot(u, v)
                inside = smoothstep(1 + .7 / r, 1 - .7 / r, d)
                if inside <= 0: continue
                rim = smoothstep(.50, .92, d)
                low, high = smoothstep(-.1, .9, v), smoothstep(.1, .9, -v)
                lay_on(x, y, (.04, .08, .18), inside * rim * high * .32)
                lay_on(x, y, tint, inside * (.08 + .74 * rim * low + .10 * low))
                lay_on(x, y, (1, 1, 1), inside * .85 * smoothstep(.34, .12, hypot(u + .32, (v + .38) * 1.2)))
    cool, warm = (.62, .78, 1.0), (1.0, .78, .48)
    for _ in range(17):                                      # running drops
        x0, y0, l, r = rng.uniform(20, W - 20), rng.uniform(H * .35, H * .97), rng.uniform(90, 330), rng.uniform(5.4, 8.4)
        k = rng.random() * 99
        for i in range(int(l)):
            t = i / l
            x, w = x0 + 7 * noise(i * .018, k, 0, 5) - 7 * noise(0, k, 0, 5), r * lerp(.62, .22, t) * (1 + .25 * noise(i * .09, k, 0, 6))
            for dx in range(-6, 7):
                q = abs(int(x) + dx + .5 - x) / w
                if q < 1.3: lay_on(int(x) + dx, int(y0) - i, cool, (.05 + .24 * smoothstep(.45, .9, q)) * smoothstep(1.3, .95, q) * (1 - t) ** .6)
        drop(x0, y0, r, warm if rng.random() < .4 else cool)
    spots = []
    for _ in range(2600):
        r = lerp(1.9, 8.8, rng.random() ** 2.9)
        x, y = rng.uniform(4, W - 4), rng.uniform(4, H - 4)
        if len(spots) > 300 or any(hypot(x - a, y - b) < (r + c) * 1.8 + 5 for a, b, c in spots): continue
        spots.append((x, y, r))
        drop(x, y, r, warm if rng.random() < .35 else cool)
    raw = bytearray()
    for row in image:
        raw.append(0)
        for c in row: raw += bytes([int(clamp(v) * 255 + .5) for v in srgb(c[:3])] + [int(clamp(c[3]) * 255 + .5)])
    def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))
    return str(path)


def open_book(w=.150, h=.215):
    """Lies on Y = 0, top away from the viewer. Slots: 0 page, 1 page edges, 2 cover."""
    m = SkinMesh()
    n = 10
    def rise(t): return .006 + .024 * (sin(pi * min(1, t * 1.25) ** .62) ** .8 if t < .8 else 0) * (1 - t) ** .35 + .010 * (1 - t)
    for side in (-1, 1):
        rows = []
        for z in (h / 2, 0, -h / 2):
            rows.append([(side * w * t, rise(t) + (.0015 if side > 0 else 0), z) for t in (i / n for i in range(n + 1))])
        points = [p for r in rows for p in r]
        faces, uvs = [], []
        for j in range(2):
            for i in range(n):
                q = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
                if side < 0: q = q[::-1]
                faces.append(tuple(b * (n + 1) + a for a, b in q))
                uvs.append([((a / n if side > 0 else 1 - a / n), 1 - b / 2) for a, b in q])
        m.add(points, faces, uvs, 0)
        for z, flip in ((h / 2, 1), (-h / 2, -1)):
            top = [(side * w * i / n, rise(i / n), z) for i in range(n + 1)]
            points = top + [(p[0], .003, z) for p in top]
            faces = [(n + 1 + i, n + 2 + i, i + 1, i) for i in range(n)]
            if side * flip < 0: faces = [f[::-1] for f in faces]
            m.add(points, faces, [[(0, 0)] * 4] * n, 1)
        q = [(side * w, y, z) for y, z in ((.003, h / 2), (.003, -h / 2), (rise(1), -h / 2), (rise(1), h / 2))]
        m.add(q, [(0, 1, 2, 3) if side > 0 else (3, 2, 1, 0)], [[(0, 0)] * 4], 1)
    m.plain(box(w * 2 + .012, .004, h + .010, .0015, 1), 2)
    return m


def vine(points, seed, leaf=.042, slot=1):
    """A trailing stem with heart-shaped leaves. Slots: 0 stem, 1 and 2 leaves."""
    rng = random.Random(seed)
    m = SkinMesh()
    line = smooth(points, 5)
    m.plain(tube(line, [.0022 * (1 - .6 * i / len(line)) for i in range(len(line))], 5), 0)
    for i in range(2, len(line), 2):
        p = line[i]
        a = i * 2.4 + rng.uniform(-.5, .5)
        out = unit((cos(a), .25, abs(sin(a)) * .9 + .15))
        stem = add(p, mul(out, leaf * .55))
        m.plain(tube([p, stem], .0010, 3, caps=False), 0)
        size = leaf * rng.uniform(.65, 1.25) * (1 - .35 * i / len(line))
        d = unit(add(mul(out, .55), (0, -1, .12)))
        side = unit(cross(d, (out[0], .3, out[2] + .4)))
        up = cross(side, d)
        if up[2] < 0: up = mul(up, -1)
        q = [stem]
        rows = [(.10, .34), (.34, .50), (.62, .36), (.86, .13)]
        left = [add(stem, add(add(mul(d, (t - .12) * size), mul(side, -w * size)), mul(up, .10 * size * w * 2))) for t, w in rows]
        mid = [add(stem, add(mul(d, t * size), mul(up, -.10 * size * t * t))) for t, _ in rows]
        right = [add(stem, add(add(mul(d, (t - .12) * size), mul(side, w * size)), mul(up, .10 * size * w * 2))) for t, w in rows]
        tip = add(stem, add(mul(d, 1.08 * size), mul(up, -.16 * size)))
        q += left + mid + right + [tip]
        faces = [(0, 1, 5), (0, 5, 9)] + [(1 + k, 2 + k, 6 + k, 5 + k) for k in range(3)] + [(5 + k, 6 + k, 10 + k, 9 + k) for k in range(3)] + [(4, 13, 8), (8, 13, 12)]
        a, b, c = q[1], q[2], q[6]
        if cross(sub(b, a), sub(c, a))[2] < 0: faces = [f[::-1] for f in faces]
        m.add(q, faces, [[(0, 0)] * len(f) for f in faces], rng.choice((1, 1, 2)))
    return m
