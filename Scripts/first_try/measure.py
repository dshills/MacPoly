"""Measures a finished GLB: solid lengths along lines, cuts through it, and pieces that hang in the air.

Plain Python and none of MacPoly's code, so that a mistake there cannot hide itself here.
"""
import json
import math
import struct

NUMBERS = {5120: ("b", 127), 5121: ("B", 255), 5122: ("h", 32767), 5123: ("H", 65535), 5125: ("I", None), 5126: ("f", None)}
WIDTH = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}
ONE = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]


def times(a, b):
    """Both matrices are in columns, as glTF stores them."""
    return [sum(a[k * 4 + r] * b[c * 4 + k] for k in range(4)) for c in range(4) for r in range(4)]


def move(m, p):
    return tuple(m[r] * p[0] + m[4 + r] * p[1] + m[8 + r] * p[2] + m[12 + r] for r in range(3))


def place(node):
    if "matrix" in node:
        return node["matrix"]
    x, y, z, w = node.get("rotation", (0, 0, 0, 1))
    s, t = node.get("scale", (1, 1, 1)), node.get("translation", (0, 0, 0))
    turn = [1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w), 2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w),
            2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y)]
    return [v for c in range(3) for v in (*[turn[c * 3 + r] * s[c] for r in range(3)], 0)] + [*t, 1]


def sub(a, b): return (a[0] - b[0], a[1] - b[1], a[2] - b[2])
def dot(a, b): return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
def cross(a, b): return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


class Piece:
    """Faces that hang together, of one object."""
    def __init__(self, name, triangles, materials):
        self.name, self.triangles, self.materials = name, triangles, materials
        points = [p for t in triangles for p in t]
        self.low, self.high = tuple(map(min, zip(*points))), tuple(map(max, zip(*points)))
        self.size = sub(self.high, self.low)
        self.volume = sum(dot(a, cross(b, c)) for a, b, c in triangles) / 6
        self.boxes = [(tuple(map(min, zip(*t))), tuple(map(max, zip(*t)))) for t in triangles]


class Asset:
    def __init__(self, path):
        data = open(path, "rb").read()
        magic, _, total = struct.unpack_from("<III", data)
        if magic != 0x46546C67 or total > len(data):
            raise ValueError("This is not a complete GLB file.")
        at, chunks = 12, {}
        while at + 8 <= total:
            size, kind = struct.unpack_from("<II", data, at)
            chunks[kind] = data[at + 8:at + 8 + size]
            at += 8 + size
        self.file, self.binary = json.loads(chunks[0x4E4F534A]), chunks.get(0x004E4942, b"")
        packed = {"KHR_draco_mesh_compression", "EXT_meshopt_compression"} & set(self.file.get("extensionsRequired", []))
        if packed:
            raise ValueError(f"Export without {', '.join(sorted(packed))}.")
        self.materials, self.nodes, self.pieces, self.triangles = self.file.get("materials", []), {}, [], 0
        scenes = self.file.get("scenes") or [{"nodes": []}]
        for root in scenes[self.file.get("scene", 0)].get("nodes", []):
            self.walk(root, ONE, 0)
        if not self.pieces:
            raise ValueError("The file has no faces.")
        self.low = tuple(min(p.low[a] for p in self.pieces) for a in range(3))
        self.high = tuple(max(p.high[a] for p in self.pieces) for a in range(3))
        self.size = sub(self.high, self.low)
        self.reach = math.dist(self.low, self.high)

    def numbers(self, index):
        a = self.file["accessors"][index]
        if "sparse" in a or "bufferView" not in a:
            raise ValueError("Sparse numbers are not read here.")
        view, (code, most), width = self.file["bufferViews"][a["bufferView"]], NUMBERS[a["componentType"]], WIDTH[a["type"]]
        start, form = view.get("byteOffset", 0) + a.get("byteOffset", 0), "<" + code * width
        rows = [struct.unpack_from(form, self.binary, start + i * view.get("byteStride", struct.calcsize(form))) for i in range(a["count"])]
        return [tuple(max(v / most, -1) for v in row) for row in rows] if a.get("normalized") and most else rows

    def walk(self, index, above, depth):
        if depth > 200:
            raise ValueError("The objects are nested too deeply.")
        node = self.file["nodes"][index]
        name, world = node.get("name", f"node {index}"), times(above, place(node))
        self.nodes.setdefault(name, world)
        if "mesh" in node:
            found = []
            for part in self.file["meshes"][node["mesh"]]["primitives"]:
                if part.get("mode", 4) != 4:
                    continue
                points = [move(world, p) for p in self.numbers(part["attributes"]["POSITION"])]
                order = [r[0] for r in self.numbers(part["indices"])] if "indices" in part else range(len(points))
                if dot(world[0:3], cross(world[4:7], world[8:11])) < 0:  # A mirrored object turns its faces round.
                    order = list(order)[::-1]
                found += [((points[order[i]], points[order[i + 1]], points[order[i + 2]]), part.get("material")) for i in range(0, len(order) - 2, 3)]
            self.triangles += len(found)
            self.pieces += pieces(name, found)
        for child in node.get("children", []):
            self.walk(child, world, depth + 1)

    # Lines and cuts

    def solid(self, axis, at, leave_out=()):
        """Where a line along an axis runs through something, as (from, to). at gives the other two coordinates in x, y, z order."""
        b, c = [i for i in range(3) if i != axis]
        # Off the exact place, so that the line does not run along an edge.
        u, v = at[0] + self.reach * 1.37e-6, at[1] + self.reach * 2.11e-6
        spans = []
        for piece in self.pieces:
            if piece.name in leave_out or not (piece.low[b] <= u <= piece.high[b] and piece.low[c] <= v <= piece.high[c]):
                continue
            hits = []
            for (p, q, r), (low, high) in zip(piece.triangles, piece.boxes):
                if not (low[b] <= u <= high[b] and low[c] <= v <= high[c]):
                    continue
                area = (q[b] - p[b]) * (r[c] - p[c]) - (r[b] - p[b]) * (q[c] - p[c])
                if area == 0:
                    continue
                s = ((u - p[b]) * (r[c] - p[c]) - (r[b] - p[b]) * (v - p[c])) / area
                t = ((q[b] - p[b]) * (v - p[c]) - (u - p[b]) * (q[c] - p[c])) / area
                if s >= 0 and t >= 0 and s + t <= 1:
                    hits.append((p[axis] + s * (q[axis] - p[axis]) + t * (r[axis] - p[axis]), 1 if area > 0 else -1))
            hits.sort()
            if sum(way for _, way in hits):  # Open here, so only the skin itself is certain.
                spans += [(h, h) for h, _ in hits]
                continue
            depth, start = 0, None
            for h, way in hits:
                if depth == 0:
                    start = h
                depth += way
                if depth == 0:
                    spans.append((start, h))
        return join(spans, self.reach * 1e-5)

    def cut(self, axis, at, rows=150, leave_out=()):
        """The separate shapes where a plane cuts through, each with its box and area."""
        b, c = [i for i in range(3) if i != axis]
        step, before, spans, group = self.size[b] / rows, [], [], []

        def root(i):
            while group[i] != i:
                i = group[i]
            return i

        for row in range(rows):
            place, now = self.low[b] + (row + 0.5) * step, []
            for start, end in self.solid(c, (at, place) if axis < b else (place, at), leave_out):
                now.append(len(spans))
                group.append(len(spans))
                spans.append((place, start, end))
                for other in before:
                    if start <= spans[other][2] and spans[other][1] <= end:
                        group[root(other)] = root(now[-1])
            before = now
        shapes = {}
        for i, (place, start, end) in enumerate(spans):
            low, high, area = shapes.get(root(i), ((math.inf, math.inf), (-math.inf, -math.inf), 0))
            shapes[root(i)] = ((min(low[0], place - step / 2), min(low[1], start)), (max(high[0], place + step / 2), max(high[1], end)), area + (end - start) * step)
        return [{"low": low, "high": high, "size": (high[0] - low[0], high[1] - low[1]), "area": area} for low, high, area in shapes.values()]

    # What stands on what

    def loose(self):
        """Names of pieces that nothing holds, down to the ground at y = 0."""
        near = min(max(self.reach * 0.001, 0.0003), 0.003)
        held = [i for i, p in enumerate(self.pieces) if p.low[1] <= self.low[1] + near]
        left = set(range(len(self.pieces))) - set(held)
        while held and left:
            one = self.pieces[held.pop()]
            for i in [i for i in left if touch(one, self.pieces[i], near)]:
                left.remove(i)
                held.append(i)
        return sorted({self.pieces[i].name for i in left})


def join(spans, gap):
    result = []
    for start, end in sorted(spans):
        if result and start <= result[-1][1] + gap:
            result[-1] = (result[-1][0], max(end, result[-1][1]))
        else:
            result.append((start, end))
    return result


def pieces(name, found):
    if not found:
        return []
    points = [p for t, _ in found for p in t]
    grain = max(max(max(p[a] for p in points) - min(p[a] for p in points) for a in range(3)) * 1e-5, 1e-7)
    top, at = [], {}

    def root(i):
        while top[i] != i:
            top[i] = top[top[i]]
            i = top[i]
        return i

    keys = []
    for triangle, _ in found:
        own = []
        for p in triangle:
            key = tuple(round(v / grain) for v in p)
            if key not in at:
                at[key] = len(top)
                top.append(len(top))
            own.append(at[key])
        for other in own[1:]:
            top[root(other)] = root(own[0])
        keys.append(own[0])
    groups = {}
    for (triangle, material), key in zip(found, keys):
        group = groups.setdefault(root(key), ([], set()))
        group[0].append(triangle)
        group[1].add(material)
    return [Piece(name, *group) for group in groups.values()]


def touch(a, b, near):
    low, high = [max(a.low[i], b.low[i]) - near for i in range(3)], [min(a.high[i], b.high[i]) + near for i in range(3)]
    if any(low[i] > high[i] for i in range(3)):
        return False

    def inside(piece):
        return sorted(((box, t) for t, box in zip(piece.triangles, piece.boxes) if all(box[0][i] <= high[i] and box[1][i] >= low[i] for i in range(3))), key=lambda e: e[0][0][0])

    ours, theirs = inside(a), inside(b)
    first = 0
    widest = max((box[1][0] - box[0][0] for box, _ in theirs), default=0)
    for box, t in ours:
        while first < len(theirs) and theirs[first][0][0][0] < box[0][0] - near - widest:
            first += 1
        for other, s in theirs[first:]:
            if other[0][0] > box[1][0] + near:
                break
            if all(other[0][i] <= box[1][i] + near and other[1][i] >= box[0][i] - near for i in range(3)) and apart(t, s) <= near:
                return True
    return within(a.triangles[0][0], b) or within(b.triangles[0][0], a)


def within(p, piece):
    """In the middle of a piece, by the angle its faces fill around the point."""
    if any(p[i] < piece.low[i] or p[i] > piece.high[i] for i in range(3)):
        return False
    total = 0
    for triangle in piece.triangles:
        a, b, c = (sub(q, p) for q in triangle)
        x, y, z = (math.sqrt(dot(q, q)) for q in (a, b, c))
        total += 2 * math.atan2(dot(a, cross(b, c)), x * y * z + dot(a, b) * z + dot(b, c) * x + dot(c, a) * y)
    return abs(total) > 2 * math.pi


def apart(s, t):
    """How far two triangles are from each other."""
    for one, two in ((s, t), (t, s)):
        for i in range(3):
            if pierces(one[i], one[(i + 1) % 3], two):
                return 0
    return min(min(from_triangle(p, t) for p in s), min(from_triangle(p, s) for p in t),
               min(between(s[i], s[(i + 1) % 3], t[j], t[(j + 1) % 3]) for i in range(3) for j in range(3)))


def pierces(p, q, t):
    way, a, b = sub(q, p), sub(t[1], t[0]), sub(t[2], t[0])
    h = cross(way, b)
    d = dot(a, h)
    if abs(d) < 1e-18:
        return False
    s = sub(p, t[0])
    u, k = dot(s, h) / d, cross(s, a)
    v, along = dot(way, k) / d, dot(b, k) / d
    return u >= 0 and v >= 0 and u + v <= 1 and 0 <= along <= 1


def from_triangle(p, t):
    a, b = sub(t[1], t[0]), sub(t[2], t[0])
    n = cross(a, b)
    size = dot(n, n)
    if size > 0:
        d = sub(p, t[0])
        u, v = dot(cross(d, b), n) / size, dot(cross(a, d), n) / size
        if u >= 0 and v >= 0 and u + v <= 1:
            return abs(dot(d, n)) / math.sqrt(size)
    return min(between(p, p, t[i], t[(i + 1) % 3]) for i in range(3))


def between(p, q, r, s):
    """How far two lines with ends are from each other."""
    a, b, c = sub(q, p), sub(s, r), sub(p, r)
    aa, bb, bc, ab, ac = dot(a, a), dot(b, b), dot(b, c), dot(a, b), dot(a, c)
    if aa <= 1e-24:
        x, y = 0, min(max(bc / bb, 0), 1) if bb > 1e-24 else 0
    elif bb <= 1e-24:
        x, y = min(max(-ac / aa, 0), 1), 0
    else:
        d = aa * bb - ab * ab
        x = min(max((ab * bc - ac * bb) / d, 0), 1) if d > 1e-24 else 0
        y = (ab * x + bc) / bb
        if y < 0:
            x, y = min(max(-ac / aa, 0), 1), 0
        elif y > 1:
            x, y = min(max((ab - ac) / aa, 0), 1), 1
    return math.dist([p[i] + a[i] * x for i in range(3)], [r[i] + b[i] * y for i in range(3)])
