"""The little explorer for LanternExplorer: head, hair, coat, scarf, backpack and lantern, fitted to MacPoly's own rig in its rest pose."""
from kit import *
import json, struct, uuid, zlib
from core import b64
from kit import _hash


class Tint(Mesh):
    """A Mesh whose points carry a linear color. Set .now before adding points."""
    def __init__(self, now=(1, 1, 1)):
        super().__init__()
        self.now, self.colors = now, []

    def point(self, p):
        self.colors.append(self.now)
        return super().point(p)

    def join(self, other, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0, slot=None):
        super().join(other, at, rot, scale, slot)
        self.colors += getattr(other, "colors", None) or [self.now] * len(other.points)
        return self

    def paint(self, function):
        self.colors = [function(p, c) for p, c in zip(self.points, self.colors)]
        return self


def put(s, name, m, materials, at=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1), tile=1.0):
    """Like Scene.mesh, but keeps the colors of the points. `tile` is how often a texture repeats in a meter."""
    if isinstance(materials, str): materials = [materials]
    root = list(range(len(m.points)))
    def find(i):
        while root[i] != i: root[i] = i = root[root[i]]
        return i
    for f in m.faces:
        for a, b in zip(f, f[1:] + f[:1]):
            if a != b and length(sub(m.points[a], m.points[b])) < 1e-7: root[find(a)] = find(b)
    m.faces = [tuple(find(i) for i in f) for f in m.faces]
    keep = []
    for i, f in enumerate(m.faces):
        g = tuple(a for a, b in zip(f, f[-1:] + f[:-1]) if a != b)
        if len(g) > 2 and len(set(g)) == len(g): keep.append((g, m.slots[i], m.smooth[i], [q for q, a, b in zip(m.flow[i], f, f[-1:] + f[:-1]) if a != b] if getattr(m, "flow", None) else None))
    m.faces, m.slots, m.smooth = [k[0] for k in keep], [k[1] for k in keep], [k[2] for k in keep]
    order = {}
    for f in m.faces:
        for i in f: order.setdefault(i, len(order))
    points = [m.points[i] for i in order]
    colors = [m.colors[i] for i in order] if getattr(m, "colors", None) else None
    faces = [tuple(order[i] for i in f) for f in m.faces]
    m.points, m.faces = points, faces
    if colors: m.colors = colors
    ident = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}"))
    uvs = (x for k in keep for q in k[3] for x in q) if getattr(m, "flow", None) else (x * tile for x in m.corner_uvs())  # .flow: texture places given for each corner
    add_ = {"op": "mesh.add", "id": ident, "meshID": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}/mesh")), "name": name,
            "positions": b64("d", (v for p in points for v in p)), "counts": b64("I", map(len, faces)),
            "indices": b64("I", (i for f in faces for i in f)), "uvs": b64("f", uvs), "materials": b64("I", m.slots)}
    if colors: add_["colors"] = b64("f", (x for f in faces for i in f for x in (*colors[i], 1.0)[:4]))
    commands = [add_]
    smooth = [i for i, q in enumerate(m.smooth) if q]
    if smooth: commands.append({"op": "mesh.edit", "id": ident, "operation": "shadeSmooth", **({"target": "all"} if len(smooth) == len(faces) else {"faces": smooth})})
    s.tool("automation_run", request=json.dumps({"version": 1, "label": name, "commands": commands}, separators=(",", ":")))
    for slot, material in enumerate(materials): s.tool("material_assign", object=name, material=material, slot=slot)
    s.place(name, at, rot, scale)
    # The mesh writer compacts points in face order. Use that same map
    # for authored shape keys so their handles survive the reordering.
    for key, changes in getattr(m, "morphs", {}).items():
        offsets = {str(order[i]+1): delta for i, delta in changes.items() if i in order}
        s.tool("shape_key_add", object=name, name=key, vertexDeltas=offsets)
    return name


def save_png(path, rows, wide, color):
    """Write rows (each with a leading zero byte) as a PNG. Every row takes the filter that packs it best; the pixels stay exactly the same."""
    step = 3 if color == 2 else 1
    last, out = bytes(len(rows[0]) - 1), []
    for row in rows:
        now = bytes(row[1:])
        left = bytes(step) + now[:-step]
        corner = bytes(step) + last[:-step]
        def paeth(a, b, c):
            p = a + b - c
            x, y, z = abs(p - a), abs(p - b), abs(p - c)
            return a if x <= y and x <= z else b if y <= z else c
        tries = [now, bytes((v - a) & 255 for v, a in zip(now, left)), bytes((v - b) & 255 for v, b in zip(now, last)),
                 bytes((v - (a + b) // 2) & 255 for v, a, b in zip(now, left, last)), bytes((v - paeth(a, b, c)) & 255 for v, a, b, c in zip(now, left, last, corner))]
        k = min(range(5), key=lambda k: sum(min(v, 256 - v) for v in tries[k]))
        out.append(bytes([k]) + tries[k])
        last = now
    part = lambda k, d: struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", wide, len(rows), 8, color, 0, 0, 0)) + part(b"IDAT", zlib.compress(b"".join(out), 9)) + part(b"IEND", b""))


# ---- The misty distance ----------------------------------------------------
# The picture is painted as the explorer's camera sees it: across by compass angle, up by slope. Most of it serves the part in view.
VIEW = ((-96, 0.0), (-46, .10), (6, .90), (101, 1.0))
SLOPE0, SLOPE1 = -.11, .37
VEILS = ((.56, 1.3, .16), (.68, 2.2, .26), (.80, 3.6, .34), (.92, 5.5, .46))  # how far toward the wall, how high, how thick
MIST_LIGHT = 1.25


def across(turn):
    for (a, u), (b, v) in zip(VIEW, VIEW[1:]):
        if turn <= b: break
    return clamp(lerp(u, v, (turn - a) / (b - a)))


def turn_at(u):
    for (a, x), (b, y) in zip(VIEW, VIEW[1:]):
        if u <= y: break
    return lerp(a, b, (u - x) / (y - x))


def mist_color(turn, up, glow):
    """Air alone: gold behind the arch, then moss gold, then cool green to the sides."""
    dx, dy = turn - glow[0], up - glow[1]
    core, wide = exp(-(dx / 5.5) ** 2 - (dy / 6.5) ** 2), exp(-(dx / 15) ** 2 - (dy / 17) ** 2)
    c = mix((.100, .215, .200), (.40, .43, .20), wide)
    c = mix(c, (.86, .57, .205), core)
    return mul(c, 1 - .28 * smoothstep(9, 21, up)), core, wide


def forest_far(glow, wide=720, high=208):
    """Four layers of trunks, crowns and hills, each paler and softer than the one before it."""
    rng = random.Random(27)
    layers = []
    #   spacing, trunk width, strength, softness, hill, crown from, leaf size (all in degrees of view)
    for spacing, width, strong, soft, hill, crown, leafy in ((2.3, .42, .24, .22, 1.7, 9.0, .62), (4.4, .78, .40, .15, 1.3, 10.5, .40), (8.5, 1.35, .60, .10, .9, 12.0, .27), (15, 2.3, .78, .08, .4, 13.5, .20)):
        trunks, at = [], -100.0
        while at < 104:
            at += spacing * rng.uniform(.45, 1.6)
            if width > 1 and abs(at - glow[0]) < 2.6: continue  # the opening stays light
            trunks.append((at, width * rng.uniform(.55, 1.35), rng.uniform(-.09, .09), rng.uniform(0, 99), rng.uniform(5, 13), rng.choice((-1, 1)) * rng.uniform(.28, .62)))
        layers.append((trunks, width, strong, soft, hill, crown, leafy))
    # Trees that stand in the light of the opening, wide and dark enough to survive the soft focus of the lens.
    layers[0][0].extend([(-12.3, .50, .03, 7.0, 8.0, .40), (-10.1, .42, -.05, 31.0, 7.0, -.36), (-6.9, .55, .04, 12.0, 9.0, .45)])
    layers[1][0].extend([(-11.3, .74, -.04, 55.0, 8.5, .42), (-8.6, .92, .05, 83.0, 7.5, -.40)])
    turns = [turn_at((i + .5) / wide) for i in range(wide)]
    # Which trunks can touch a column at all.
    near = [[[q for q in trunks if abs(q[0] - a) < 2.5 * width + 13 * .62 + 2.2] for a in turns] for trunks, width, *_ in layers]
    hills = [[hill + .9 * noise(a * .16, 3.3 * k, 0, 5) + .35 * noise(a * .7, 7.1 * k, 0, 6) for a in turns] for k, (_, _, _, _, hill, _, _) in enumerate(layers)]
    rows = []
    for j in range(high):
        up = atan2(lerp(SLOPE1, SLOPE0, (j + .5) / high), 1) * 180 / pi
        bends = [[(at + lean * up + .30 * width * noise(up * .33, seed), w * (.5 - .010 * max(0, up)) + .55 * w * exp(-max(0, up - 1.0) * .9), at + lean * fork + .30 * width * noise(fork * .33, seed) + way * (up - fork), fork, w)
                  for at, w, lean, seed, fork, way in trunks] for trunks, width, *_ in layers]
        index = [{q[0]: b for q, b in zip(trunks, bend)} for (trunks, *_), bend in zip(layers, bends)]
        pale = [mul(mist_color(a, max(up, 1.5), glow)[0], 1.10) for a in turns]
        row = bytearray([0])
        for i, a in enumerate(turns):
            air, core, wide_ = mist_color(a, up, glow)
            c = air
            shade = mix(mix((.032, .100, .092), (.080, .105, .032), wide_), (.150, .125, .034), core)
            for k, (_, width, strong, soft, hill, crown, leafy) in enumerate(layers):
                rise = up - hills[k][i]
                q = 0.0 if rise > 1.4 else 1.0 if rise < -1.4 else smoothstep(.75, -.75, rise + .7 * noise(a / leafy * .30, 5 * k, up / leafy * .2, 9))
                if q < 1:
                    for trunk in near[k][i]:
                        x, w, x2, fork, full = index[k][trunk[0]]
                        d = abs(a - x) - w
                        if d < soft: q = max(q, smoothstep(soft, -soft, d))
                        if up > fork:
                            d = abs(a - x2) - full * .22 * (1 - .05 * (up - fork))
                            if d < soft: q = max(q, smoothstep(soft, -soft, d))
                    lift = up - crown - 2.6 * noise(a * .13, 11 * k, 0, 12) - 3.0 * core * (k > 0)
                    if lift > -3.6 and q < .92:
                        leaf = fbm(a / leafy * .22, up / leafy * .30, 3 * k, 3, 14) + .30 * noise(a / leafy, up / leafy * 1.2, 5 * k, 15)
                        q = max(q, .92 * smoothstep(-.04, .16, leaf + .085 * lift))
                c = mix(c, shade, min(.9, q * strong * (1 + .85 * core)))
                low = (.66 + .07 * k) * (1 - .45 * core) * exp(-max(0, rise) / (1.5 + .45 * k))  # mist that lies between this layer and the next
                if low > .01: c = mix(c, pale[i], low)
            row += bytes(int(255 * clamp(v / MIST_LIGHT) ** (1 / 2.2) + .5) for v in c)
        rows.append(bytes(row))
    return rows


def misty_distance(s, name, eye, ground, glow=(-10.7, 6.0)):
    """The far wall of forest, and four low veils of mist before it in which the real ground and trunks fade out."""
    wide = 720
    path = s._temp / f"{name}.png"
    save_png(path, forest_far(glow, wide), wide, 2)
    s.tool("image_add", path=str(path), name=f"{name} Picture")
    def reach(turn):
        """Where the look from the eye meets the oval wall."""
        dx, dz = sin(turn * pi / 180), -cos(turn * pi / 180)
        px, pz = (eye[0] + 4) / 18, eye[2] / 23.5
        a, b, c = (dx / 18) ** 2 + (dz / 23.5) ** 2, px * dx / 18 + pz * dz / 23.5, px * px + pz * pz - 1
        return (-b + sqrt(b * b - a * c)) / a, dx, dz
    m = Tint()
    m.flow = []
    turns = [-96, -86, -76, -66, -56] + [-46 + 2.6 * i for i in range(20)] + [6, 16, 28, 41, 55, 70, 85, 101]
    def place(turn, slope): return clamp(across(turn), .001, .999), clamp((SLOPE1 - slope) / (SLOPE1 - SLOPE0), .004, .996)
    ends = []
    for turn in turns:
        far, dx, dz = reach(turn)
        ends.append([(m.point((eye[0] + dx * far, y, eye[2] + dz * far)), place(turn, (y - eye[1]) / far)) for y in (-2.0, 9.6)])
    for a, b in zip(ends, ends[1:]):
        f = (a[0], b[0], b[1], a[1])
        m.face([v[0] for v in f], 0, True); m.flow.append([v[1] for v in f])
    s.material(name, (0, 0, 0), 1.0, emissive=[MIST_LIGHT] * 3, doubleSided=True)
    put(s, name, m, name)

    bank = "Low Mist"
    m = Tint()
    m.flow = []
    sweep = sorted({-100 + 200 * i / 24 for i in range(25)} | {-23 + 4 * i for i in range(9)})
    for far, high, thick in VEILS:
        grid = []
        for lift, part in ((-.06, .45), (.22 * high, 1), (.60 * high, .42), (high, 0)):
            row = []
            for a in sweep:
                a *= pi / 180
                x, z = -4 + 18 * far * sin(a), -23.5 * far * cos(a)
                turn = atan2(x - eye[0], eye[2] - z) * 180 / pi
                m.now = (0, 0, 0, thick * part * (1 - .65 * exp(-((turn - glow[0]) / 6) ** 2)))  # thin where the arch opens
                row.append((m.point((x, ground(x, z) + lift, z)), place(clamp(turn, -95, 100), .012)))
            grid.append(row)
        for a, b in zip(grid, grid[1:]):
            for i in range(len(sweep) - 1):
                f = (a[i], a[i + 1], b[i + 1], b[i])
                m.face([v[0] for v in f], 0, True); m.flow.append([v[1] for v in f])
    ident = str(uuid.uuid5(uuid.NAMESPACE_URL, s.name + bank))
    s.tool("automation_run", request=json.dumps({"version": 1, "label": bank, "commands": [
        {"op": "material.add", "materialID": ident, "name": bank, "settings": {"baseColor": [1, 1, 1, 1], "roughness": 1, "emissive": [MIST_LIGHT] * 3, "alphaMode": "blend", "doubleSided": True}}]}))
    for each in (name, bank):
        s.tool("build_steps", label=f"Picture of {each}", steps=[{"op": "material.texture", "materialID": each, "channel": "emissive", "imageID": f"{name} Picture"}])
    put(s, bank, m, bank)


def relief(s, name, kind, size=256, depth=1.0, low=.6):
    """Two small pictures that repeat without a seam: a gray one that varies the color, and the bumps that go with it."""
    def cell(x, y, w, h, seed): return _hash(x % w, y % h, 0, seed)
    def soft(u, v, w, h, seed):
        x, y = u * w, v * h
        i, j = floor(x), floor(y)
        a, b = x - i, y - j
        a, b = a * a * (3 - 2 * a), b * b * (3 - 2 * b)
        return lerp(lerp(cell(i, j, w, h, seed), cell(i + 1, j, w, h, seed), a), lerp(cell(i, j + 1, w, h, seed), cell(i + 1, j + 1, w, h, seed), a), b)
    def height(u, v):
        if kind == "bark":
            w = .035 * soft(u, v, 5, 3, 7) + .014 * soft(u, v, 12, 10, 8)
            a = 1 - abs(soft(u + w, v, 13, 3, 1))
            b = 1 - abs(soft(u + w * 1.5, v, 27, 7, 2))
            return .62 * a ** 1.6 + .26 * b ** 2 + .12 * soft(u, v, 60, 34, 3)
        if kind == "moss":
            return .5 + .24 * soft(u, v, 15, 15, 1) + .24 * soft(u, v, 34, 34, 2) + .20 * soft(u, v, 72, 72, 3)
        if kind == "knit":  # rows of stitches, each a little V
            x, y = u * 8, v * 12
            side = abs(x - floor(x) - .5) * 2
            y += side * .75
            return (sin(pi * (y - floor(y))) ** .7) * (sin(pi * abs(side * .96 + .02)) ** .5)
        x, y = (u + v) * 26, (u - v) * 26  # twill
        return .5 + .28 * sin(tau * x) * (.6 + .4 * sin(tau * y)) + .16 * soft(u, v, 60, 60, 4)
    h = [[height(i / size, j / size) for i in range(size)] for j in range(size)]
    lo, hi = min(map(min, h)), max(map(max, h))
    h = [[(x - lo) / (hi - lo) for x in row] for row in h]
    gray, bumps = [], []
    for j in range(size):
        a, b = bytearray([0]), bytearray([0])
        for i in range(size):
            q = int(255 * lerp(low, 1, h[j][i]) ** (1 / 2.2))
            a.append(q)
            dx, dy = (h[j][(i + 1) % size] - h[j][i - 1]) * depth * 4, (h[(j + 1) % size][i] - h[j - 1][i]) * depth * 4
            n = unit((-dx, -dy, 1))  # green points down the picture
            b += bytes(int(round(127.5 + 127.5 * k)) for k in n)
        gray.append(bytes(a)); bumps.append(bytes(b))
    for suffix, rows, color in (("Shade", gray, 0), ("Bumps", bumps, 2)):
        path = s._temp / f"{name} {suffix}.png"
        save_png(path, rows, size, color)
        s.tool("image_add", path=str(path), name=f"{name} {suffix}")


def cover(s, material, name, strength=1.0):
    """Lay the pictures of relief() on a material."""
    s.tool("build_steps", label=f"Texture of {material}", steps=[{"op": "material.texture", "materialID": material, "channel": "baseColor", "imageID": f"{name} Shade"},
                                 {"op": "material.texture", "materialID": material, "channel": "normal", "imageID": f"{name} Bumps"},
                                 {"op": "material.set", "materialID": material, "settings": {"normalScale": strength}}])


def curve(points, n):
    """n + 1 points on a smooth curve through the given ones."""
    p = [points[0], *points, points[-1]]
    out = []
    for i in range(n + 1):
        t = i / n * (len(points) - 1)
        k = min(int(t), len(points) - 2)
        t -= k
        a, b, c, d = p[k:k + 4]
        out.append(tuple(.5 * (2 * b[j] + (c[j] - a[j]) * t + (2 * a[j] - 5 * b[j] + 4 * c[j] - d[j]) * t * t + (3 * b[j] - a[j] - 3 * c[j] + d[j]) * t ** 3) for j in range(len(b))))
    return out


def strap(m, path, outward, width, thick, slot=0, sides=8, power=.6, caps=True):
    """A soft flat band along a path. outward(i, p) is the direction its flat side faces. width and thick may be functions of 0 to 1."""
    n, rows = len(path), []
    w = width if callable(width) else lambda t: width
    h = thick if callable(thick) else lambda t: thick
    for i, p in enumerate(path):
        d = unit(sub(path[min(n - 1, i + 1)], path[max(0, i - 1)]))
        o = outward(i, p) if callable(outward) else outward
        o = unit(sub(o, mul(d, dot(o, d))))
        side = cross(d, o)
        row = []
        for k in range(sides):
            a = tau * k / sides
            c, q = cos(a), sin(a)
            x, y = abs(c) ** power * (1 if c > 0 else -1), abs(q) ** power * (1 if q > 0 else -1)
            row.append(add(p, add(mul(side, x * w(i / (n - 1)) / 2), mul(o, y * h(i / (n - 1)) / 2))))
        rows.append(row)
    ids = m.grid(rows, True, slot, True, flip=True)
    if caps:
        m.face(ids[0], slot, True)
        m.face(ids[-1][::-1], slot, True)
    return m


def fix(m):
    """Turn a closed mesh right side out when its volume is negative."""
    v = 0
    for f in m.faces:
        a = m.points[f[0]]
        for b, c in zip(f[1:], f[2:]): v += dot(a, cross(m.points[b], m.points[c]))
    if v < 0: m.faces = [f[::-1] for f in m.faces]
    return m


# ---- Head ------------------------------------------------------------------
C = (0.0, .888, .004)
SKIN, BLUSH = (.80, .47, .32), (.78, .24, .17)


def bump(n, d, width):
    d = unit(d)
    return exp(-(acos(clamp(dot(n, d), -1, 1)) / width) ** 2)


def face_at(n, lift=0.0):
    """The skin of the head in direction n from its middle."""
    n = unit(n)
    low = smoothstep(.15, -1, n[1])
    x, y, z = n[0] * (.121 - .030 * low), n[1] * .128, n[2] * (.119 - .012 * low if n[2] > 0 else .122)
    out = lift
    for s in (-1, 1):
        out += .0085 * bump(n, (.62 * s, -.38, .72), .42) - .0085 * bump(n, (.40 * s, .02, .92), .24)
        out += .0035 * bump(n, (.34 * s, .36, .9), .22)
        out += .0028 * bump(n, (.115 * s, -.235, 1), .07)
    out += .0185 * bump(n, (0, -.20, 1), .082) + .004 * bump(n, (0, -.08, 1), .09)
    out += .0045 * bump(n, (0, -.60, 1), .10) + .0035 * bump(n, (0, -.475, 1), .07) - .002 * bump(n, (0, -.54, 1), .05)
    out += .009 * bump(n, (0, -.86, .72), .24)
    return add(C, add((x, y, z), mul(n, out)))


def head():
    """Slots: 0 skin, 1 eye white, 2 iris, 3 pupil and lashes, 4 glint, 5 mouth, 6 brow."""
    m = Tint(SKIN)
    axis_y = -.10
    rows = []
    sectors, rings = 32, 25
    for i in range(1, rings + 1):
        a = pi * (i / rings) ** 1.35
        rows.append([unit(add((0, axis_y * cos(a / 2), 0), (sin(a) * cos(tau * k / sectors), sin(a) * sin(tau * k / sectors), cos(a)))) for k in range(sectors)])
    pts = [[face_at(n) for n in row] for row in rows[:-1]]
    ids = m.grid(pts, True, 0, True, flip=True)
    for end, row, turn in ((face_at((0, axis_y, 1)), ids[0], 1), (face_at((0, 0, -1)), ids[-1], -1)):
        c = m.point(end)
        for k in range(sectors): m.face((c, row[k], row[(k + 1) % sectors])[::turn], 0, True)
    def tone(p, c):
        n = unit(sub(p, C))
        k = 0
        for s in (-1, 1): k += .62 * bump(n, (.60 * s, -.30, .75), .30)
        k += .12 * bump(n, (0, -.19, 1), .13) + .12 * bump(n, (0, -.95, .5), .3)
        c = mix(SKIN, BLUSH, clamp(k))
        return mix(c, mul(c, .72), .5 * (bump(n, (.40, .10, .92), .20) + bump(n, (-.40, .10, .92), .20)))
    m.paint(tone)
    m.now = SKIN
    m.join(tube([(0, .66, -.006), (0, .72, -.004), (0, .80, 0)], [.046, .040, .044], 14, caps=False))
    for s in (-1, 1):
        m.now = mix(SKIN, BLUSH, .35)
        ear = sphere(1, 12, 8)
        ear.bend(lambda x, y, z: (s * (.010 * x - .006 * exp(-((y / .5) ** 2 + (z / .5) ** 2)) * (x > 0)), .030 * y, .019 * z * (1 + .25 * y)))
        fix(ear)
        m.join(ear, (s * .121, .876, -.004), (0, -18 * s, 6 * s))
        # Eye, seated in its socket and looking a little up and aside.
        r, at = .0345, (s * .0480, .8900, .0765)
        m.now = (.86, .84, .80)
        m.join(sphere(r, 16, 8), at, slot=1)
        gaze = unit((-.10 + s * .03, .015, 1))
        u, v = frame(gaze)
        def cap(lift, half, slot, off=(0, 0), rings=5, sides=16):
            d0 = unit(add(gaze, add(mul(u, off[0]), mul(v, off[1]))))
            a, b = frame(d0)
            q = [[add(at, mul(unit(add(mul(d0, cos(half * i / rings)), mul(add(mul(a, cos(tau * k / sides)), mul(b, sin(tau * k / sides))), sin(half * i / rings)))), r * lift)) for k in range(sides)] for i in range(1, rings + 1)]
            i = m.grid(q, True, slot, True, flip=True)
            c = m.point(add(at, mul(d0, r * lift)))
            for k in range(sides): m.face((c, i[0][k], i[0][(k + 1) % sides]), slot, True)
        m.now = (.10, .035, .012); cap(1.012, .66, 2, rings=2)
        m.now = (.34, .145, .035); cap(1.018, .58, 2, rings=3)
        m.now = (.012, .010, .010); cap(1.026, .35, 3, rings=2)
        m.now = (1, 1, 1)
        cap(1.036, .125, 4, (-.20, .22), 2, 10)
        cap(1.034, .055, 4, (.20, -.20), 1, 8)
        # Upper and lower lid.
        for up, half, k in ((1, .98, 1.075), (-1, .62, 1.05)):
            ax = unit((s * .16, up * 1.0, .02 if up > 0 else .0))
            a, b = frame(ax)
            m.now = mix(SKIN, BLUSH, .22 if up > 0 else .10)
            q = []
            for i in range(1, 5):
                h = half * i / 4
                q.append([add(at, mul(unit(add(mul(ax, cos(h)), mul(add(mul(a, cos(tau * j / 18)), mul(b, sin(tau * j / 18))), sin(h)))), r * k)) for j in range(18)])
            q.append([add(at, mul(sub(p, at), .93)) for p in q[-1]])
            m.grid(q, True, 0, True, flip=True)
            if up > 0:
                rim = [p for p in q[-2] if p[2] > at[2] + .010]
                rim.sort(key=lambda p: p[0] * s)
                rim.append(add(rim[-1], (s * .0065, .0045, -.004)))
                m.now = (.02, .012, .010)
                n = len(rim) - 1
                m.join(tube(curve(rim, 12), [.0008 + .0021 * sin(pi * min(1, .12 + .62 * i / 12)) * (1 - .75 * max(0, i / 12 - .8) / .2) for i in range(13)], 6), slot=3)
        m.now = (.055, .022, .011)
        brow = [face_at((s * x, y, .92), .0035) for x, y in ((.19, .455), (.31, .520), (.46, .535), (.62, .478))]
        path = curve(brow, 9)
        strap(m, path, lambda i, p: sub(p, C), lambda t: .003 + .0095 * sin(pi * (.16 + .74 * t)) ** .8, .007, 6, 8, .9)
    m.now = (.16, .030, .025)
    smile = curve([face_at((x, y, 1), .0005) for x, y in ((-.27, -.468), (-.17, -.535), (0, -.555), (.17, -.535), (.27, -.468))], 14)
    m.join(tube(smile, [.0011 + .0017 * sin(pi * i / 14) ** .7 for i in range(15)], 6), slot=5)
    return m


# ---- Hair ------------------------------------------------------------------
def on_head(a, q, grow):
    """a: compass angle, 0 in front. q: way from the crown along the head, 1.57 is the widest part; beyond it hair hangs."""
    R = (.128, .134, .131)
    if q < pi / 2: w, y = sin(q), cos(q) * R[1]
    else: w, y = 1 - .10 * (q - pi / 2) ** 1.3, -(q - pi / 2) * .115
    return (C[0] + sin(a) * w * (R[0] + grow), C[1] + y + grow * max(0, cos(q)), C[2] - .004 + cos(a) * w * (R[2] + grow))


def hairline(a):
    """How far down hair reaches at each side."""
    f = abs((a + pi) % tau - pi)
    return lerp(lerp(.92, 1.72, smoothstep(.55, 1.05, f)), 2.56, smoothstep(1.0, 1.9, f))


def hair(seed=5):
    rng = random.Random(seed)
    base, light = (.115, .042, .016), (.30, .125, .042)
    m = Tint(mul(base, .55))
    rows = []
    for i in range(1, 9):
        rows.append([on_head(tau * k / 30, (hairline(tau * k / 30) - .22) * i / 8, .000 if i < 8 else -.012) for k in range(30)])
    ids = m.grid(rows, True, 0, True, flip=True)
    c = m.point(on_head(0, 0, 0))
    for k in range(30): m.face((c, ids[0][k], ids[0][(k + 1) % 30]), 0, True)
    part = -.55  # the parting, on the right side of the head
    def lock(a, q0, q1, sweep, w, lift, flick, curl=0.0):
        n = 6
        phase, tone = rng.uniform(0, tau), mix(base, light, rng.random() ** 1.6)
        path = []
        for i in range(n + 1):
            t = i / n
            q = lerp(q0, q1, t)
            ang = a + sweep * t ** 1.25 + curl * sin(t * 5 + phase)
            grow = .006 + lift * sin(pi * min(1, t * .9 + .08)) + flick * max(0, t - .55) ** 2 * 4.9
            path.append(on_head(ang, q, grow))
        before = len(m.points)
        m.now = tone
        def out(i, p): return sub(p, (C[0], min(p[1], C[1] + .02), C[2]))
        strap(m, path, out, lambda t: w * (.35 + .65 * smoothstep(0, .25, t)) * (1 - .93 * smoothstep(.45, 1, t)), lambda t: w * .55 * (.5 + .5 * smoothstep(0, .3, t)) * (1 - .9 * smoothstep(.5, 1, t)), 0, 5, 1.0)
        for i in range(before, len(m.points)):
            t = ((i - before) // 5) / n
            m.colors[i] = mix(mul(tone, .62), mix(tone, light, .35 * t), smoothstep(0, .5, t))
    # Under layer, then the outer ones; each lock has its own turn and length.
    for k in range(24):
        a = lerp(.95, tau - .95, k / 23) + rng.uniform(-.06, .06)
        lock(a, .75, hairline(a) + rng.uniform(-.12, .14), rng.uniform(-.18, .18), .046, .008, rng.choice((-.012, .004, .016, .022)), .03)
    for k in range(24):
        a = tau * k / 24 + rng.uniform(-.1, .1)
        f = abs((a + pi) % tau - pi)
        if f < .75: continue
        lock(a, .16, hairline(a) - rng.uniform(.30, .62), rng.uniform(-.25, .25), .050, .018, rng.uniform(.002, .02), .04)
    # Fringe: swept from the parting to the left side of the face, with a few loose strands.
    for k in range(9):
        a = part + .10 + k * .125
        lock(a - .10, .30, 1.10 + .10 * abs(k - 3) / 4 + rng.uniform(-.05, .06), .42 + .05 * k, .044, .020, .010, .02)
    for k in range(5):
        a = part - .06 - k * .13
        lock(a + .05, .30, 1.12 + .10 * k + rng.uniform(-.04, .05), -.40 - .03 * k, .042, .018, .010, .02)
    for s in (-1, 1):
        for k in range(4): lock(s * (.98 + .13 * k), .55, 2.12 + .10 * k + rng.uniform(-.05, .08), s * rng.uniform(-.06, .10), .042, .013, .012, .02)
    for k in range(7):  # a tousled crown
        a = tau * k / 7 + .3
        lock(a, .05, .85 + rng.uniform(-.1, .2), rng.uniform(.3, .8), .040, .026, .020, .05)
    lock(.1, .02, .50, 1.2, .020, .030, .055)
    lock(2.6, .02, .55, -1.0, .022, .034, .050)
    return m


# ---- Coat ------------------------------------------------------------------
COAT = ((.700, .044, .041, -.004), (.688, .058, .048, -.004), (.672, .076, .055, -.004), (.650, .092, .062, -.003), (.615, .098, .073, 0), (.570, .099, .080, 0), (.525, .099, .083, 0), (.480, .103, .087, 0),
        (.435, .112, .094, 0), (.390, .123, .103, 0), (.345, .135, .113, 0), (.300, .147, .123, 0), (.262, .156, .131, 0))


def coat_at(a, y, lift=0.0):
    """a: compass angle, 0 in front, +x at 90 degrees."""
    for (y1, x1, z1, c1), (y0, x0, z0, c0) in zip(COAT, COAT[1:]):
        if y >= y0 - 1e-9: break
    t = clamp((y1 - y) / (y1 - y0))
    x, z, c = lerp(x1, x0, t), lerp(z1, z0, t), lerp(c1, c0, t)
    k = smoothstep(.50, .27, y)
    fold = 1 + k * (.050 * sin(7 * a + 1.1) + .028 * sin(11 * a + 3.0)) + .012 * sin(4 * a + y * 38) * smoothstep(.66, .60, y)
    return (sin(a) * (x * fold + lift), y, c + cos(a) * (z * fold + lift))


def coat():
    """Slots: 0 wool, 1 lining and trim, 2 wood, 3 cord."""
    wool, dark = (.52, .205, .034), (.27, .095, .020)
    m = Tint(wool)
    n = 40
    ys = [c[0] for c in COAT]
    rows = [[coat_at(tau * k / n, y) for k in range(n)] for y in ys]
    rows += [[coat_at(tau * k / n, .2585, -.004) for k in range(n)], [coat_at(tau * k / n, .264, -.010) for k in range(n)], [coat_at(tau * k / n, .36, -.012) for k in range(n)]]
    m.grid(rows, True, 0, True, flip=True)
    for f in range(len(m.faces) - 2 * n, len(m.faces)): m.slots[f] = 1
    for s in (-1, 1):
        path, radii = [], []
        for i in range(17):
            t = i / 16
            x = lerp(.045, .352, t)
            path.append((s * x, .638 - .004 * sin(pi * t), -.001))
            radii.append(lerp(.047, .0375, smoothstep(0, .8, t)) * (1 + .045 * sin(i * 2.4) * smoothstep(.1, .3, t)))
        sleeve = tube(path, radii, 14, caps=False)
        m.now = wool
        m.join(sleeve)
        cuff = [(.318, .0425), (.314, .0455), (.322, .0475), (.350, .0475), (.359, .0455), (.357, .040), (.335, .034)]
        m.now = dark
        m.join(lathe([(r, x) for x, r in cuff], 16, crease=180), (0, .636, -.001), (0, 0, -90 * s), slot=1)
    def patch(a0, a1, y0, y1, lift, slot, nx=5, ny=5):
        g = []
        for j in range(ny + 1):
            row = []
            for i in range(nx + 1):
                edge = i in (0, nx) or j in (0, ny)
                u, v = (i - 1) / (nx - 2) if 0 < i < nx else (0 if i == 0 else 1), (j - 1) / (ny - 2) if 0 < j < ny else (0 if j == 0 else 1)
                row.append(coat_at(lerp(a0, a1, u), lerp(y0, y1, v), -.002 if edge else lift))
            g.append(row)
        m.grid(g, False, slot, True)
    m.now = mul(wool, .92)
    ys2 = [lerp(.690, .285, i / 13) for i in range(14)]
    g = [[coat_at(a, y, l) for a, l in ((-.30, -.002), (-.285, .006), (-.1, .008), (.12, .008), (.135, -.002))] for y in ys2]
    m.grid(g[::-1], False, 0, True)
    for s in (-1, 1):
        m.now = mul(wool, .95); patch(s * .95 - .34, s * .95 + .34, .335, .425, .006, 0)
        m.now = dark; patch(s * .95 - .37, s * .95 + .37, .418, .447, .011, 1)
    for y in (.625, .565, .505, .445):
        z = coat_at(-.08, y, .013)
        m.now = (.30, .135, .05)
        peg = lathe([(0, -.019), (.0035, -.018), (.0062, -.010), (.0068, 0), (.0062, .010), (.0035, .018), (0, .019)], 8, crease=180)
        m.join(peg, add(z, (.0, 0, .002)), (0, 0, 84), slot=2)
        m.now = (.12, .055, .022)
        for a0, a1 in ((-.08, -.50), (-.08, .42)):
            m.join(tube([coat_at(lerp(a0, a1, t), y + .0035 * sin(pi * t), .0095 - .004 * t) for t in (0, .33, .66, 1)], .0026, 6), slot=3)
    # Collar, mostly under the scarf.
    m.now = dark
    m.grid([[(sin(a) * r * 1.04, y + .010 * cos(a) * -1, -.004 + cos(a) * r) for a in (tau * k / 24 for k in range(24))] for y, r in ((.682, .056), (.705, .060), (.722, .062), (.722, .056), (.690, .046))], True, 1, True)
    return m


# ---- Scarf -----------------------------------------------------------------
RED, RED2 = (.62, .030, .018), (.40, .014, .012)


def scarf():
    m = Tint(RED)
    rng = random.Random(3)
    for (y, big, small, tilt, turn, ph) in ((.703, .070, .0275, 7, 0, 0), (.734, .061, .0265, -8, 40, 1.7)):
        rows = []
        for k in range(28):
            a = tau * k / 28
            row = []
            for j in range(12):
                b = tau * j / 12
                r = small * (1 + .16 * sin(3 * b + 2 * a + ph) + .07 * sin(5 * a + b * 2 + ph))
                q = (sin(a) * (big + .95 * r * cos(b)), r * .82 * sin(b), cos(a) * (big * 1.02 + .95 * r * cos(b)))
                row.append(add(rotate(q, (tilt, turn, tilt * .4)), (0, y, .002)))
            rows.append(row)
        rows.append(rows[0])
        base = len(m.points)
        ids = [[m.point(p) for p in row] for row in rows[:-1]]
        for i in range(28):
            for j in range(12): m.face((ids[i][j], ids[i][(j + 1) % 12], ids[(i + 1) % 28][(j + 1) % 12], ids[(i + 1) % 28][j])[::-1], 0, True)
    fix(m)
    m.paint(lambda p, c: mix(RED2, RED, clamp(.55 + 9 * (hypot(p[0], p[2]) - .066) + 6 * (p[1] - .715))))
    # The knot and the short end in front.
    m.now = RED
    knot = sphere(1, 14, 10).bend(lambda x, y, z: (.026 * x * (1 + .12 * sin(5 * y)), .024 * y, .018 * z))
    m.join(knot, (.030, .690, .090), (10, 15, 20))
    tail(m, curve([(.032, .690, .098), (.040, .650, .106), (.046, .600, .106), (.050, .550, .108), (.056, .505, .116)], 10), lambda i, p: (.25, .1, 1), .046, 9, rng)
    return m


def tail(m, path, outward, width, waves, rng):
    """A knitted end with ribs across and a fringe."""
    n = len(path) - 1
    before = len(m.points)
    strap(m, path, outward, lambda t: width * (.62 + .38 * smoothstep(0, .25, t)), lambda t: .0115, 0, 10, .75)
    for i in range(before, len(m.points)):
        t = ((i - before) // 10) / n
        m.colors[i] = (.78, .50, .26) if .80 < t < .86 else mix(RED2, RED, .35 + .65 * ((i - before) // 10 % 2))
    d, o = unit(sub(path[-1], path[-2])), outward(n, path[-1])
    side = unit(cross(d, o))
    m.now = RED
    for k in range(8):
        p = add(path[-1], mul(side, (k / 7 - .5) * width * .88))
        e = add(p, add(mul(d, rng.uniform(.022, .030)), mul(side, rng.uniform(-.004, .004))))
        m.join(tube([sub(p, mul(d, .004)), mix(p, e, .5), e], [.0024, .0030, .0014], 5))


def flying_tail():
    m = Tint(RED)
    path = curve([(.040, .722, -.020), (.082, .738, -.062), (.130, .722, -.098), (.180, .742, -.128), (.232, .728, -.165), (.290, .752, -.190)], 20)
    tail(m, path, lambda i, p: (.30 + .25 * sin(i * .55), 1, .55 * cos(i * .5)), .060, 14, random.Random(9))
    return m


# ---- Backpack ----------------------------------------------------------------
def pillow(w, h, d, power=.42, nu=12, nv=7):
    """A soft stuffed box, centred."""
    def s(x, p): return abs(x) ** p * (1 if x >= 0 else -1)
    rows = []
    for j in range(1, nv):
        b = pi * j / nv
        rows.append([(w / 2 * s(sin(b), power) * s(cos(tau * i / nu), power), -h / 2 * s(cos(b), power), d / 2 * s(sin(b), power) * s(sin(tau * i / nu), power)) for i in range(nu)])
    m = Mesh()
    ids = m.grid(rows, True, 0, True, flip=True)
    for y, row, t in ((-h / 2, ids[0], 1), (h / 2, ids[-1], -1)):
        c = m.point((0, y, 0))
        for i in range(nu): m.face((c, row[i], row[(i + 1) % nu])[::t], 0, True)
    return fix(m)


def backpack():
    """Slots: 0 leather, 1 dark leather, 2 brass, 3 blanket, 4 tin, 5 paper."""
    hide, dark, brass = (.27, .105, .036), (.115, .042, .017), (.75, .48, .16)
    m = Tint(hide)
    z = -.142
    m.join(pillow(.176, .205, .094), (0, .575, z))
    m.join(pillow(.120, .085, .040), (0, .535, z - .052))
    for s in (-1, 1): m.join(pillow(.046, .095, .066), (s * .100, .535, z))
    m.now = mul(hide, .72)
    flap = pillow(.188, .030, .112).bend(lambda x, y, q: (x, y - .16 * max(0, -q - .010), q))
    m.join(flap, (0, .678, z - .003), slot=0)
    for x in (-.048, .048):
        m.now = dark
        strap(m, curve([(x, .690, z - .035), (x, .672, z - .064), (x, .615, z - .070), (x, .565, z - .078), (x, .520, z - .076)], 10), (0, .2, -1), .015, .005, 1, 6)
        m.now = brass
        m.join(torus(.0095, .0018, 12, 5), (x, .588, z - .078), (90, 0, 0), slot=2)
    # Shoulder straps.
    for s in (-1, 1):
        m.now = dark
        p = curve([(s * .046, .640, z + .040), (s * .050, .690, -.060), (s * .056, .699, -.020), (s * .062, .682, .036), (s * .066, .640, .073), (s * .070, .580, .087), (s * .080, .520, .078), (s * .108, .490, .020), (s * .100, .495, -.050), (s * .080, .500, z + .035)], 26)
        strap(m, p, lambda i, q: sub(q, (s * .030, .60, -.01)), .022, .007, 1, 6)
        m.now = (.30, .18, .06)
        m.join(box(.026, .014, .004, .001, 1), (s * .068, .590, .0880), (0, s * 14, 0), slot=2)
    # Bedroll on top, rolled in a spiral, with two belts.
    y, r, long = .742, .043, .285
    m.now = (.17, .20, .085)
    ring = lambda q, x, k: [(x, y + q * k * sin(tau * i / 14) * (1 + .02 * sin(3 * i)), z + .012 + q * k * cos(tau * i / 14)) for i in range(14)]
    prof = [(-.5, .86), (-.49, .97), (-.44, 1.0), (-.31, 1.0), (-.285, .92), (-.26, 1.0), (-.1, 1.02), (.1, 1.02), (.26, 1.0), (.285, .92), (.31, 1.0), (.44, 1.0), (.49, .97), (.5, .86)]
    ids = m.grid([ring(r, x * long, k) for x, k in prof], True, 3, True, flip=True)
    m.face(ids[0], 3); m.face(ids[-1][::-1], 3)
    for s in (-1, 1):
        m.now = (.42, .36, .20)
        sp = [(s * (long / 2 + .0008), y + (.036 * (1 - t)) * sin(t * 17), z + .012 + (.036 * (1 - t)) * cos(t * 17)) for t in (i / 26 for i in range(25))]
        m.join(tube(sp, .0024, 4), slot=3)
        m.now = dark
        m.join(torus(r * 1.0, .0052, 16, 5), (s * .285 * long, y, z + .012), (0, 0, 90), slot=1)
    # A tin mug and a map.
    m.now = (.60, .58, .53)
    mug = lathe([(0, 0), (.019, 0), (.021, .003), (.0225, .040), (.0215, .040), (.020, .005), (0, .004)], 16)
    m.join(mug, (.142, .545, z - .010), (0, 0, 168), slot=4)
    m.join(torus(.012, .0024, 14, 5), (.166, .525, z - .010), (90, 0, 0), slot=4)
    m.now = (.66, .52, .32)
    m.join(tube([(-.106, .55, z), (-.128, .80, z - .014)], .0125, 12), slot=5)
    m.join(tube([(-.1275, .795, z - .0135), (-.1282, .801, z - .0141)], [.009, .008], 12), slot=5)
    return m


# ---- Lantern -----------------------------------------------------------------
def lantern():
    """Hangs from the origin. Slots: 0 brass, 1 dark iron, 2 glass, 3 glow."""
    m = Tint((.78, .47, .15))
    iron = (.07, .055, .045)
    top = -.072
    m.now = iron
    m.join(tube([(sin(a) * .030, top + .016 + cos(a) * .056, 0) for a in (lerp(-1.95, 1.95, i / 16) for i in range(17))], .0026, 6), slot=1)
    m.now = (.78, .47, .15)
    m.join(lathe([(0, top - .046), (.034, top - .046), (.036, top - .042), (.033, top - .036), (.022, top - .026), (.018, top - .016), (.021, top - .013), (.021, top - .009), (.012, top - .002), (.006, top + .004), (.0045, top + .010), (0, top + .011)], 24), slot=0)
    b = top - .128
    m.join(lathe([(0, b - .022), (.034, b - .022), (.038, b - .019), (.038, b - .010), (.034, b - .005), (.029, b), (0, b)], 24), slot=0)
    m.now = (1, .9, .7)
    m.join(lathe([(.024, b), (.029, b + .012), (.0325, b + .034), (.031, b + .056), (.026, b + .076), (.024, b + .083)], 24), slot=2)
    m.now = (1, 1, 1)
    m.join(lathe([(0, b + .002), (.008, b + .004), (.0165, b + .016), (.0180, b + .026), (.0135, b + .042), (.006, b + .058), (0, b + .070)], 14, crease=180), slot=3)
    m.now = iron
    for k in range(4):
        a = tau * k / 4 + pi / 4
        m.join(tube([(cos(a) * r, y, sin(a) * r) for r, y in ((.034, b - .004), (.0385, b + .020), (.039, b + .050), (.034, top - .040))], .0019, 5), slot=1)
    for y in (b + .020, b + .056): m.join(torus(.0375, .0014, 24, 5), (0, y, 0), slot=1)
    return m


def legs():
    """Trousers and boots. Slots: 0 cloth, 1 boot leather, 2 sole, 3 lace."""
    cloth, hide = (.085, .062, .040), (.155, .058, .022)
    m = Tint(cloth)
    for s in (-1, 1):
        m.now = cloth
        path = [(s * x, y, z) for x, y, z in ((.040, .440, 0), (.043, .400, 0), (.046, .350, 0), (.048, .300, .002), (.049, .250, .004), (.049, .215, .005), (.050, .180, .003), (.050, .160, .001), (.050, .145, 0), (.050, .120, 0))]
        m.join(tube(path, [.050, .054, .052, .048, .045, .045, .047, .046, .038, .030], 14, caps=False))
        m.now = hide
        leg = [(.030, .030), (.036, .045), (.0345, .070), (.034, .095), (.037, .125), (.040, .146)]
        m.join(lathe(leg, 16, crease=180), (s * .050, 0, -.002), slot=1)
        m.now = mul(hide, 1.45)
        m.join(lathe([(.038, .128), (.0445, .128), (.047, .134), (.0465, .150), (.043, .155), (.038, .150)], 16, crease=180), (s * .050, 0, -.002), slot=1)
        m.now = hide
        def shoe(x, y, z):
            toe = smoothstep(-.4, 1, z)
            return (s * .050 + x * (.030 + .006 * toe), .034 + y * (.030 - .006 * toe) + .004 * toe, .032 + z * .076)
        m.join(fix(sphere(1, 16, 10).bend(shoe)), slot=1)
        m.now = (.05, .03, .02)
        sole = lathe([(0, 0), (.95, 0), (1.03, .25), (1.03, .75), (.96, 1), (0, 1)], 18, crease=180).bend(lambda x, y, z: (s * .050 + x * (.033 + .005 * smoothstep(-.4, 1, z)), y * .019, .031 + z * .077))
        m.join(sole, slot=2)
        m.now = (.55, .42, .24)
        for k in range(4):
            y, z = lerp(.066, .118, k / 3), lerp(.044, .036, k / 3)
            m.join(tube([(s * .050 - .015, y, z - .006), (s * .050, y + .004, z), (s * .050 + .015, y, z - .006)], .0022, 5), slot=3)
    return m


def hands():
    """Fingerless wool gloves. Slots: 0 wool, 1 skin."""
    wool = (.115, .135, .055)
    m = Tint(wool)
    for s in (-1, 1):
        m.now = wool
        rows = [(.330, .024, .021), (.345, .025, .021), (.358, .027, .021), (.375, .043, .024), (.392, .050, .023), (.405, .048, .019), (.412, .040, .012)]
        strap(m, [(s * x, .637, .002) for x, _, _ in rows], (0, 1, 0), lambda t: rows[round(t * 6)][1] * 1.02, lambda t: rows[round(t * 6)][2] * 1.05, 0, 12, .85)
        for z, long in ((.0205, .054), (.0075, .061), (-.0055, .058), (-.0180, .047)):
            m.now = wool
            m.join(tube([(s * (.398 + k), .638, z) for k in (0, .010, .020, .024)], [.0082, .0084, .0084, .0074], 8), slot=0)
            m.now = SKIN
            m.join(tube([(s * (.415 + long * k), .638 - .002 * k, z) for k in (0, .25, .5, .75, .88, .96)], [.0068, .0070, .0068, .0066, .0056, .0032], 8), slot=1)
        m.now = wool
        m.join(tube([(s * .362, .634, .012), (s * .376, .633, .026), (s * .386, .631, .035)], [.0095, .0095, .0088], 8), slot=0)
        m.now = SKIN
        m.join(tube([(s * .383, .632, .032), (s * .395, .630, .043), (s * .405, .629, .050), (s * .409, .629, .053)], [.0076, .0077, .0066, .0036], 8), slot=1)
    return m


HAND = (-.165, .690, .185)


def explorer(s):
    """The rig with its moves, and everything the explorer is made of, wears and carries."""
    ident = lambda x: str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{x}"))
    s.tool("automation_run", request=json.dumps({"version": 1, "label": "Explorer", "commands": [
        {"op": "character.add", "id": ident("Body"), "skeletonID": ident("Explorer Rig"), "name": "Explorer", "detail": "lowPoly", "build": "small", "width": .8, "moves": ["idle", "walk", "run"]}]}))
    s.material("Skin", (1, 1, 1), .55, subsurface=.25, subsurfaceColor=[1, .35, .2])
    s.material("Eye White", (1, 1, 1), .12, clearcoat=1.0)
    s.material("Iris", (1, 1, 1), .10, clearcoat=1.0)
    s.material("Pupil", (1, 1, 1), .10, clearcoat=1.0)
    s.material("Eye Glint", (1, 1, 1), .2, emissive=[1.6, 1.5, 1.3])
    s.material("Mouth", (1, 1, 1), .5)
    s.material("Hair", (1, 1, 1), .42)
    s.material("Coat Wool", (1, 1, 1), .92)
    s.material("Coat Trim", (1, 1, 1), .85)
    s.material("Toggle Wood", (1, 1, 1), .45)
    s.material("Cord", (1, 1, 1), .8)
    s.material("Scarf Wool", (1, 1, 1), .95)
    s.material("Leather", (1, 1, 1), .48)
    s.material("Dark Leather", (1, 1, 1), .5)
    s.material("Brass", (1, 1, 1), .28, 1.0)
    s.material("Blanket", (1, 1, 1), .95)
    s.material("Tin", (1, 1, 1), .35, 1.0)
    s.material("Paper", (1, 1, 1), .85)
    s.material("Lantern Iron", (1, 1, 1), .45, .6)
    # The lantern's light hangs a hand's breadth before the glass, so pale glass would burn out to white. Dark amber glass lets the flame show through.
    s.tool("automation_run", request=json.dumps({"version": 1, "label": "Lantern Glass", "commands": [
        {"op": "material.add", "materialID": str(uuid.uuid5(uuid.NAMESPACE_URL, s.name + "Lantern Glass")), "name": "Lantern Glass", "settings": {"baseColor": [.02, .008, .002, .55], "roughness": .6, "emissive": [2.4, .62, .07], "alphaMode": "blend"}}]}))
    s.material("Lantern Flame", (0, 0, 0), 1.0, emissive=[30, 11, 1.8])

    # The free hand keeps its swing. The other one carries the lantern ahead at chest height in every move.
    s.material("Trousers", (1, 1, 1), .9)
    s.material("Boot Leather", (1, 1, 1), .42)
    s.material("Boot Sole", (1, 1, 1), .8)
    s.material("Glove Wool", (1, 1, 1), .95)
    relief(s, "Wool", "twill", 128, .5, .72)
    relief(s, "Knit", "knit", 128, .9, .55)
    relief(s, "Moss", "moss", 256, .9, .42)
    for name in ("Coat Wool", "Coat Trim", "Trousers"): cover(s, name, "Wool", .7)
    for name in ("Scarf Wool", "Glove Wool", "Blanket"): cover(s, name, "Knit", .9)
    for name in ("Leather", "Dark Leather", "Boot Leather"): cover(s, name, "Moss", .22)
    put(s, "Explorer Head", head(), ["Skin", "Eye White", "Iris", "Pupil", "Eye Glint", "Mouth", "Hair"])
    put(s, "Hair Locks", hair(), "Hair")
    put(s, "Trousers and Boots", legs(), ["Trousers", "Boot Leather", "Boot Sole", "Cord"], tile=9)
    put(s, "Hands", hands(), ["Glove Wool", "Skin"], tile=16)
    put(s, "Lantern", lantern(), ["Brass", "Lantern Iron", "Lantern Glass", "Lantern Flame"])
    put(s, "Coat", coat(), ["Coat Wool", "Coat Trim", "Toggle Wood", "Cord"], tile=9)
    put(s, "Scarf", scarf(), "Scarf Wool", tile=11)
    put(s, "Scarf End", flying_tail(), "Scarf Wool", tile=11)
    put(s, "Backpack", backpack(), ["Leather", "Dark Leather", "Brass", "Blanket", "Tin", "Paper"], tile=7)
    s.modifier("Hair Locks", "subdivide", levels=1)
    s.modifier("Scarf", "subdivide", levels=1)
    s.modifier("Explorer Head", "subdivide", levels=1)
    for name in ("Coat", "Trousers and Boots", "Hands"): s.tool("rig_shape_weights", object=name, skeleton="Explorer Rig")
    for clip, last in (("Explorer Idle", 72), ("Explorer Walk", 18), ("Explorer Run", 12)):
        s.tool("animation_edit", operation="delete", clip=clip, object="Hand IK.R Goal")
        for f, up in ((0, 0), (last // 4, .008), (last // 2, 0), (last * 3 // 4, .008), (last, 0)):
            s.tool("keyframe_insert", clip=clip, object="Hand IK.R Goal", channel="translation", frame=f, value=[HAND[0], HAND[1] + up, HAND[2]], interpolation="cubicHermite")
        for bone, angle in (("Fingers.R", 62), ("Fingertips.R", 70)):
            for f in (0, last): s.tool("rig_pose_edit", action="rotate", skeleton="Explorer Rig", bones=[bone], axis=[1, 0, 0], degrees=angle, clip=clip, frame=f)
    s.tool("modifier_shape", object="Scarf End", kind="waves", settings={"shape": "rows", "height": .011, "length": .15, "speed": .25, "angle": 0, "up": "y"})
    for name, bone in (("Explorer Head", "Head"), ("Hair Locks", "Head"), ("Scarf", "Chest"), ("Scarf End", "Chest"), ("Backpack", "Chest")):
        s.tool("object_attach_to_bone", action="attach", object=name, bone=bone, character="Explorer Rig")
    s.place("Lantern", (HAND[0], HAND[1] - .012, HAND[2] + .052))
    s.tool("object_attach_to_bone", action="attach", object="Lantern", bone="Hand.R", character="Explorer Rig", clip="Explorer Walk", frame=0)
    # The ready body only carries the rig, so nobody needs to see it.
    s.tool("objects_edit", objects=["Explorer"], visible=False, renderVisible=False)
