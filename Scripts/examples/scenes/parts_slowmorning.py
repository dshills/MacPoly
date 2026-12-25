"""Parts for SlowMorning: painted pictures, grids that carry their own UV map, food, glass and flowers.

One unit is ten centimeters of the real table, because the renderer's smallest distances suit larger things.
Most colors come from one small picture, "Breakfast Colors": each row is a gradient, and the UV map picks the tone.
That keeps shaded detail such as a browned crust at no extra size.
"""
from array import array
from base64 import b85decode
from math import *
import random
import struct
import zlib
from kit import Mesh, add, sub, mul, dot, cross, unit, length, mix, clamp, smoothstep, lerp, noise, fbm, frame, rotate


# ---- Pictures ------------------------------------------------------------
def png(path, width, height, pixel):
    """Write pixel(x, y) -> (r, g, b) or (r, g, b, a), 0 to 255 in sRGB."""
    rows, deep = [], None
    for y in range(height):
        row = bytearray()
        for x in range(width):
            c = pixel(x, y)
            deep = len(c)
            row += bytes(max(0, min(255, int(v + .5))) for v in c)
        rows.append(b"\1" + bytes(row[:deep]) + bytes((row[i] - row[i - deep]) & 255 for i in range(deep, len(row))))
    def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    head = struct.pack(">IIBBBBB", width, height, 8, 6 if deep == 4 else 2, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head) + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b""))


def hexes(text): return [tuple(int(c[i:i + 2], 16) for i in (0, 2, 4)) for c in text.split()]


TONES = {
    "crust": hexes("fbe9b8 f5d48c eab353 d68d2c b56a1a 874512 562a0c"),
    "figskin": hexes("8a8a4e 77504f 54284a 3a1a3c 2a122e 4a3a5a"),
    "figflesh": hexes("a8292f c23b45 d95f62 b93440 d77a70 f0c9a8 f7ecd2 efe6c4 6b3a55"),
    "berry": hexes("1c2140 2b3563 445390 6c7cb4 9aa8cf"),
    "daisy": hexes("e2e4b8 f6f3e6 fdfbf4 ffffff"),
    "yolk": hexes("8a4a08 c97d0c eba91c f7cf45"),
    "cornflower": hexes("43267c 4640b4 4a61da 6a8bee a6bdf8"),
    "leaf": hexes("2c4820 476c2d 698d3e 95af5a c0cc86"),
    "buttercup": hexes("c98a06 f0b90f fbd52e ffe768"),
    "beech": hexes("8a5a30 b17c46 cda066 dfba84"),
    "butter": hexes("e9c765 f3db8c f9e9b0 fdf4d2"),
    "straw": hexes("8f7440 b99a5c d8bf84 ead9ab"),
    "clay": hexes("7a4a30 9c6644 b9815a cf9d76"),
}
ROWS = list(TONES)


def tones(path):
    def pixel(x, y):
        stops = TONES[ROWS[min(len(ROWS) - 1, y // 16)]]
        t = x / 255 * (len(stops) - 1)
        i = min(len(stops) - 2, int(t))
        return mix(stops[i], stops[i + 1], t - i)
    png(path, 256, 16 * len(ROWS), pixel)


def tone(row, t): return (clamp(t, .01, .99), (ROWS.index(row) + .5) / len(ROWS))


# ---- Grids with a UV map ---------------------------------------------------
class Sheet(Mesh):
    """A mesh whose faces keep one UV for each corner."""
    def __init__(self):
        super().__init__()
        self.uvs = []

    def clean(self, tolerance=2e-5):
        """As Mesh.clean, and the UV map follows."""
        root = list(range(len(self.points)))
        def find(i):
            while root[i] != i:
                root[i] = root[root[i]]
                i = root[i]
            return i
        for f in self.faces:
            for a, b in zip(f, f[1:] + f[:1]):
                if find(a) != find(b) and length(sub(self.points[a], self.points[b])) < tolerance: root[find(a)] = find(b)
        kept, seen = [], set()
        def keep(corners, slot, smooth):
            key = tuple(sorted(i for i, _ in corners))
            if key in seen or length(self.area([i for i, _ in corners])) < 1e-9: return
            seen.add(key)
            kept.append((corners, slot, smooth))
        for f, uv, slot, smooth in zip(self.faces, self.uvs, self.slots, self.smooth):
            c = []
            for i, t in zip(map(find, f), uv):
                if all(i != k for k, _ in c): c.append((i, t))
            if len(c) < 3: continue
            ids = [i for i, _ in c]
            if len(c) == 4:
                p, whole = [self.points[i] for i in ids], self.normal(ids)
                turns = [dot(unit(cross(sub(p[(k + 1) % 4], p[k]), sub(p[k - 1], p[k]))), whole) for k in range(4)]
            if len(c) == 4 and min(turns) < .55:
                for part in ((c[:3], [c[0]] + c[2:]) if length(sub(self.points[ids[0]], self.points[ids[2]])) <= length(sub(self.points[ids[1]], self.points[ids[3]])) else (c[1:], [c[3]] + c[:2])):
                    keep(part, slot, smooth)
            else: keep(c, slot, smooth)
        order = {}
        for c, _, _ in kept:
            for i, _ in c: order.setdefault(i, len(order))
        self.points = [self.points[i] for i in order]
        self.faces = [tuple(order[i] for i, _ in c) for c, _, _ in kept]
        self.uvs = [tuple(t for _, t in c) for c, _, _ in kept]
        self.slots, self.smooth = [k[1] for k in kept], [k[2] for k in kept]
        return self

    def area(self, f):
        o, total = self.points[f[0]], (0.0, 0.0, 0.0)
        for a, b in zip(f[1:], f[2:]): total = add(total, cross(sub(self.points[a], o), sub(self.points[b], o)))
        return total

    def corner_uvs(self):
        for f in self.uvs:
            for u, v in f:
                yield u
                yield v

    def poly(self, corners, uv, slot=0, smooth=True):
        self.face(corners, slot, smooth)
        self.uvs.append(tuple(uv))

    def rows(self, rows, uv, closed=False, slot=0, flip=False):
        """Quads between rows of points. uv(i, j, point) gives the UV; j runs one past the end of a closed row.
        A row whose points all meet becomes a pole."""
        ids = []
        for row in rows:
            if max(length(sub(p, row[0])) for p in row) < 1e-7: ids.append([self.point(row[0])] * len(row))
            else: ids.append([self.point(p) for p in row])
        n = len(rows[0])
        for i in range(len(rows) - 1):
            for j in range(n if closed else n - 1):
                k = (j + 1) % n
                q = [(ids[i][j], uv(i, j, rows[i][j])), (ids[i][k], uv(i, j + 1, rows[i][k])),
                     (ids[i + 1][k], uv(i + 1, j + 1, rows[i + 1][k])), (ids[i + 1][j], uv(i + 1, j, rows[i + 1][j]))]
                if flip: q.reverse()
                seen, kept = set(), []
                for a, b in q:
                    if a not in seen: seen.add(a); kept.append((a, b))
                if len(kept) > 2: self.poly([a for a, _ in kept], [b for _, b in kept], slot)
        return ids

    def put(self, other, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0, slot=None):
        s = (scale,) * 3 if isinstance(scale, (int, float)) else scale
        base = len(self.points)
        for p in other.points: self.points.append(add(rotate((p[0] * s[0], p[1] * s[1], p[2] * s[2]), rot), at))
        for f, k, m, uv in zip(other.faces, other.slots, other.smooth, other.uvs):
            self.poly([base + i for i in f], uv, k if slot is None else slot, m)
        return self


def turned(profile, sides, uv, wobble=None, slot=0, into=None):
    """Turn (radius, height) points about Y, from bottom to top on the outside. wobble(angle, r, y, i) -> (r, y)."""
    m = into or Sheet()
    rows = []
    for i, (r, y) in enumerate(profile):
        row = []
        for j in range(sides):
            a = tau * j / sides
            q, h = wobble(a, r, y, i) if wobble and r > 1e-6 else (r, y)
            row.append((q * cos(a), h, -q * sin(a)))
        rows.append(row)
    m.rows(rows, uv, True, slot)
    return m


def pipe(path, radius, sides, uv, into=None, slot=0, squash=1.0, up=None):
    """A tube along points, closed at both ends. radius(t) and uv(t, k / sides)."""
    m = into or Sheet()
    n, rows, u = len(path), [], None
    for i, p in enumerate(path):
        d = unit(sub(path[min(n - 1, i + 1)], path[max(0, i - 1)]))
        u = unit(cross(up, d)) if up else (frame(d)[0] if u is None else unit(sub(u, mul(d, dot(u, d)))))
        v = cross(d, u)
        r = radius(i / (n - 1))
        rows.append([add(p, add(mul(u, r * cos(tau * k / sides)), mul(v, r * squash * sin(tau * k / sides)))) for k in range(sides)])
    rows = [[path[0]] * sides] + rows + [[path[-1]] * sides]
    m.rows(rows, lambda i, j, p: uv(clamp((i - 1) / (n - 1)), j / sides), True, slot)
    return m


def curve(points, steps):
    """A smooth line through the points."""
    out, p = [], [points[0], *points, points[-1]]
    for i in range(1, len(p) - 2):
        for k in range(steps):
            t = k / steps
            out.append(tuple(.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t ** 3)
                             for a, b, c, d in zip(p[i - 1], p[i], p[i + 1], p[i + 2])))
    return out + [points[-1]]


# ---- Linen -----------------------------------------------------------------
# A sheet of 88 by 64 points, solved as cloth: gathered, dropped on the table and pressed flat under the plate.
LINEN_ACROSS, LINEN_DOWN, LINEN_STEP = 88, 64, .064


def linen_points():
    raw, n = zlib.decompress(b85decode(LINEN)), LINEN_ACROSS * LINEN_DOWN
    axes = []
    for c in range(3):
        part = raw[c * n * 2:(c + 1) * n * 2]
        total, line = 0, []
        for low, high in zip(part[:n], part[n:]):
            step = low | high << 8
            total += step - 65536 if step > 32767 else step
            line.append(total / 4000)
        axes.append(line)
    # The front hem settles on the table, so that nobody looks in under a fold.
    down = lambda k: .15 + .85 * smoothstep(0, 9, LINEN_DOWN - 1 - k // LINEN_ACROSS)
    return [(x, .012 + (y - .012) * down(k), z) for k, (x, y, z) in enumerate(zip(*axes))]


def rest_height(points, x, z, radius):
    """The highest cloth under something round that stands at x, z, or the table."""
    return max((p[1] for p in points if hypot(p[0] - x, p[2] - z) < radius), default=0.0)


def nestle(cloth, mesh, x, z, turn, scale=(1, 1, 1), sink=.17, reach=.075):
    """Set a mesh down on the cloth so that it sinks in a little, and let the cloth cradle it. Changes `cloth`, returns the place."""
    points = [rotate(tuple(a * b for a, b in zip(p, scale)), turn) for p in mesh.points]
    cell, under = .035, {}
    for px, py, pz in points:
        for i in (-1, 0, 1):
            for j in (-1, 0, 1):
                key = round((px + x) / cell) + i, round((pz + z) / cell) + j
                under[key] = min(under.get(key, 9.0), py)
    below = [(k, under[key]) for k, p in enumerate(cloth) if (key := (round(p[0] / cell), round(p[2] / cell))) in under]
    touch = max([cloth[k][1] - low for k, low in below] + [-low for _, low in below])
    y = max(touch - sink, .012 - min(p[1] for p in points))
    for k, low in below:
        gap = y + low - .004 - cloth[k][1]
        if gap < 0: cloth[k] = (cloth[k][0], max(.008, cloth[k][1] + gap), cloth[k][2])
        elif gap < reach: cloth[k] = (cloth[k][0], cloth[k][1] + gap * (1 - (gap / reach) ** 2), cloth[k][2])
    return (x, y, z)


def linen(points):
    m, n = Sheet(), LINEN_ACROSS
    rows = [points[j * n:(j + 1) * n - 18] for j in range(LINEN_DOWN)]
    m.rows(rows, lambda i, j, p: (j * LINEN_STEP / .5, i * LINEN_STEP / .5), flip=True)
    # Woven stripes along both short sides, in slot 1.
    across = n - 19
    m.slots = [1 if k % across in (6, 7, 8, 10, 12, 13, 14, across - 7, across - 8, across - 9, across - 11) else 0 for k in range(len(m.faces))]
    return m


def weave(folder):
    """One repeat of 32 by 32 linen threads, thick and thin: a color picture and a normal map."""
    rng = random.Random(4)
    size, count = 256, 32
    cell = size / count
    across = [[rng.gauss(0, 1) for _ in range(count)] for _ in range(2)]
    slub = [[noise(k * 7.1, i * .35, 0, 5 + s) for i in range(count)] for s in range(2) for k in range(count)]
    def height(x, y):
        i, j = int(x / cell) % count, int(y / cell) % count
        u, v = (x / cell) % 1 - .5, (y / cell) % 1 - .5
        warp = (i + j) % 2 == 0
        a = .40 + .06 * across[0][i] + .05 * slub[i][j]
        b = .40 + .06 * across[1][j] + .05 * slub[count + j][i]
        hw = max(0, 1 - (u / a) ** 2) ** .5 * (1 if warp else .62) * (1 - .5 * v * v)
        hf = max(0, 1 - (v / b) ** 2) ** .5 * (.62 if warp else 1) * (1 - .5 * u * u)
        return (hw, across[0][i] + slub[i][j]) if hw > hf else (hf, across[1][j] + slub[count + j][i])
    table = [[height(x + .5, y + .5) for x in range(size)] for y in range(size)]
    def color(x, y):
        h, t = table[y][x]
        k = .70 + .30 * h + .022 * t
        return (240 * k, 231 * k, 214 * k)
    def normal(x, y):
        dx = table[y][(x + 1) % size][0] - table[y][x - 1][0]
        dy = table[(y + 1) % size][x][0] - table[y - 1][x][0]
        nx, ny, nz = unit((-dx * .9, dy * .9, 1))
        return (127.5 + 127.5 * nx, 127.5 + 127.5 * ny, 127.5 + 127.5 * nz)
    png(folder / "weave.png", size, size, color)
    png(folder / "weave-bumps.png", size, size, normal)


# ---- Croissant ---------------------------------------------------------------
def croissant(seed=3):
    """Rolled dough: the middle turn lies on top and every next turn slips out from under it toward the tips."""
    rng, m = random.Random(seed), Sheet()
    turn = .93
    def center(s):
        a = 1.20 * s
        return (turn * sin(a), 0, turn * (1 - cos(a)) * .85), unit((cos(a), 0, sin(a) * .85))
    def body(s):
        return .026 + .365 * max(0.0, 1 - abs(s) ** 1.45) ** 1.12
    edges = [.17, .40, .60, .77, 1.0]
    sizes = {(way, e): e + d for way, row in ((-1, (.03, .05, -.01, .02, 0)), (1, (-.03, -.02, .045, .01, 0))) for e, d in zip(edges, row)}
    around = 36
    qs = [0, .14, .30, .46, .60, .70, .77, .785, .85, .865, .925, .94, .98, 1.0, 1.0, .985]
    lips = {(way, e): (way * rng.uniform(.05, .085), rng.uniform(1.2, 2.5), rng.uniform(0, 90)) for way in (-1, 1) for e in edges}
    def band(k, side):
        """k = 0 is the middle turn, which has a lip on both sides."""
        low, high = (-.30 * pi, 1.30 * pi) if k < 4 else (-.5 * pi, 1.5 * pi)
        puff, tag = rng.uniform(.75, 1.2), k * 3 + side + 20
        def edge(e, a, way=side):
            lean, phase, mark = lips[way, e]
            return sizes[way, e] + (lean * cos(a - phase) + .018 * noise(a * 2.2, mark, 1.7) + .007 * noise(a * 8, mark, 5)) * (1 - .55 * e)
        rows, shade = [], []
        steps = [(-1, q) for q in reversed(qs[4:])] + [(1, .5)] + [(1, q) for q in qs[4:]] if k == 0 else [(side, q) for q in (qs if k < 4 else qs[:-2])]
        for n, (way, q) in enumerate(steps):
            curl = (len(steps) - 1 - n) if way * (1 if k else way) > 0 or k else n
            curl = min(n, len(steps) - 1 - n) if k == 0 else len(steps) - 1 - n
            row, tones_ = [], []
            for j in range(around + 1):
                a = lerp(low, high, j / around)
                if k == 0: s = way * edge(edges[0], a, way) * ((q - .5) / .5)
                else:
                    inner = edge(edges[k - 1], a) - .07
                    outer = edge(edges[k], a) if k < 4 else 1.0
                    s = side * lerp(inner, outer, q)
                c, d = center(s)
                r = body(s)
                bulge = sin(pi * clamp(q * .80 + (.10 if k else .1))) ** .8 if k else 1 - .35 * (2 * q - 1) ** 2
                stair = (.013 + .005 * noise(a * 3, tag, 8)) * ((q >= .785) + (q >= .865) + (q >= .94)) * (1 if k else .30)
                lift = .052 * puff * bulge * (1 - .25 * k / 4) - (0 if k == 0 else .045 * (1 - smoothstep(0, .3, q))) - stair * .55
                if k == 4: lift *= 1 - .8 * smoothstep(.6, 1, q)
                if curl < 2: lift -= (.022, .058)[1 - curl] if k < 4 else 0
                grain = noise(s * 26, a * 1.6, tag) * .006 + noise(s * 7, a * 3.4, tag + 9) * .013 + abs(noise(s * 13, a * 7, tag + 4)) * .007
                r += lift + grain
                x, y = cos(a) * r * 1.08, sin(a) * r * .94
                floor_ = -.27 * (r / .4) ** .5
                if y < floor_: y = floor_ + (y - floor_) * .12
                n3 = cross(d, (0, 1, 0))
                row.append(add(c, add(mul(n3, x), (0, y, 0))))
                t = .17 + .09 * noise(tag * 1.7, 3) + .47 * smoothstep(.12, .75, q if k else abs(2 * q - 1) * .4 + .33) + 3.4 * grain + .17 * noise(s * 5, a * 2, tag + 2) + .10 * sin(a)
                t += .10 * smoothstep(.70, .76, q) - (.16 * (.775 < q < .80) + .13 * (.86 < q < .88) + .12 * (.935 < q < .95)) * (1 if k else .25)
                t += .06 * noise(s * 40, a * 2.5, tag + 6)
                if a < 0 or a > pi: t -= .22 * smoothstep(0, .9, -a if a < 0 else a - pi)
                if curl < 2: t = .30 + .15 * noise(a * 9, tag, 3) if curl == 0 else .85
                if k == 4 and q > .8: t += .12
                tones_.append(clamp(t, .04, .97))
            rows.append(row); shade.append(tones_)
        if k == 4:
            tip = mul((sum(p[0] for p in rows[-1]), sum(p[1] for p in rows[-1]), sum(p[2] for p in rows[-1])), 1 / (around + 1))
            rows += [[mix(p, tip, .35) for p in rows[-1]], [tip] * (around + 1)]
            shade += [[.8] * (around + 1), [.7] * (around + 1)]
        m.rows(rows, lambda i, j, p: tone("crust", shade[i][j]), flip=(side > 0 if k else True))
    for k in range(4, 0, -1):
        for side in (-1, 1): band(k, side)
    band(0, 1)
    # Paper-thin flakes that lifted from the edges while baking.
    for way, e in list(lips):
        if e == 1.0: continue
        lean, phase, mark = lips[way, e]
        for _ in range(2 if e < .5 else 3):
            a0, wide, long, lift = rng.uniform(.05, .85) * pi, rng.uniform(.16, .42), rng.uniform(.035, .060), rng.uniform(.001, .006)
            rows, dark = [], rng.uniform(.56, .70)
            for q in (0, .5, 1):
                row = []
                for j in range(7):
                    u = j / 6 * 2 - 1
                    a = a0 + u * wide * (1 - .15 * q)
                    s = way * (sizes[way, e] + lean * cos(a - phase) * (1 - .55 * e) - long * (1 - q) + long * .30 * q * (noise(j * 1.7, mark, a0) - abs(u)))
                    c, d = center(s)
                    r = body(s) + .027 + (.006 + lift * q ** 1.6) * (1 - u * u) - .024 * u * u
                    row.append(add(c, add(mul(cross(d, (0, 1, 0)), cos(a) * r * 1.08), (0, sin(a) * r * .94, 0))))
                rows.append(row)
            m.rows(rows, lambda i, j, p: tone("crust", dark - .10 * (i == 0) + .06 * (i == 2)), flip=way > 0)
    drop = min(p[1] for p in m.points)
    m.points = [(x, y - drop, z) for x, y, z in m.points]
    return m


def flakes(places, seed=5):
    """Thin curled crumbs of crust, at (x, y, z, size)."""
    rng, m = random.Random(seed), Sheet()
    for x, y, z, size in places:
        w, d, bend, t = size * rng.uniform(.6, 1.2), size * rng.uniform(.35, .8), rng.uniform(.2, .9), rng.uniform(.25, .85)
        turn, tilt = rng.uniform(0, 360), rng.uniform(-16, 16)
        rag = [[rng.uniform(.70, 1.18) for _ in range(4)] for _ in range(3)]
        rows = []
        for thick in (0, 1):
            for i in (range(3) if thick == 0 else range(2, -1, -1)):
                rows.append([rotate(((j / 3 - .5) * w * rag[i][j], (size * bend * ((j / 3 - .5) ** 2) * 1.4 + size * .10 * rag[i][3 - j] - (0 if thick == 0 else size * .07)),
                              (i / 2 - .5) * d * rag[2 - i][j]), (tilt, turn, tilt * .5)) for j in range(4)])
        low = min(p[1] for r in rows for p in r)
        rows = [[(p[0] + x, p[1] - low + y + .002, p[2] + z) for p in r] for r in rows]
        m.rows(rows + [rows[0]], lambda i, j, p: tone("crust", t + .1 * ((i + j) % 2)), flip=True)
    return m


# ---- Fruit -------------------------------------------------------------------
FIG = [(0, 0), (.06, .004), (.13, .02), (.22, .08), (.285, .18), (.30, .28), (.275, .385), (.215, .475), (.14, .55), (.085, .61), (.062, .66), (.052, .72), (.046, .765), (0, .772)]


def fig_radius(a, r, y, seed=0):
    rib = .030 * cos(a * 14 + 2.2 * noise(a * 2, y * 2, seed)) * smoothstep(.02, .2, y) * smoothstep(.8, .35, y) * r / .3
    return r * (1 + .07 * noise(cos(a) * 1.3, sin(a) * 1.3, y * 2 + seed)) + rib * .30


def fig():
    def uv(i, j, p):
        a = j / 40 * tau
        t = .74 - .62 * smoothstep(.45, .76, p[1]) + .16 * noise(cos(a) * 2, sin(a) * 2, p[1] * 5) + .10 * cos(a * 14)
        return tone("figskin", t)
    return turned(FIG, 40, uv, lambda a, r, y, i: (fig_radius(a, r, y), y))


def half_fig(seed=1):
    """Cut from stem to base. The cut lies in the plane z = 0 and faces +Z. Slot 0 is skin, slot 1 is wet flesh."""
    m, sides = Sheet(), 26
    rows = []
    for r, y in FIG:
        rows.append([(fig_radius(pi * j / sides + pi, r, y, seed) * cos(pi * j / sides + pi) if r else 0, y,
                      fig_radius(pi * j / sides + pi, r, y, seed) * sin(pi * j / sides + pi) if r else 0) for j in range(sides + 1)])
    m.rows(rows, lambda i, j, p: tone("figskin", .72 - .62 * smoothstep(.45, .76, p[1]) + .14 * noise(j * .5, p[1] * 6, seed)), flip=True)
    outline = [r[0] for r in rows] + [r[-1] for r in reversed(rows)][1:-1]
    # Even steps round the outline.
    outline = [p for k, p in enumerate(outline) if k == 0 or length(sub(p, outline[k - 1])) > 1e-6]
    total = [0]
    for a, b in zip(outline, outline[1:] + outline[:1]): total.append(total[-1] + length(sub(a, b)))
    n, ring = 46, []
    for k in range(n):
        want, i = total[-1] * k / n, 0
        while total[i + 1] < want: i += 1
        ring.append(mix(outline[i], outline[(i + 1) % len(outline)], (want - total[i]) / (total[i + 1] - total[i])))
    heart, levels = (0, .27, 0), [1, .985, .955, .90, .84, .77, .69, .60, .51, .42, .33, .24, .15, .07, 0]
    cut, shade = [], []
    for i, q in enumerate(levels):
        row, line = [], []
        for k, p in enumerate(ring):
            seed_bump = noise(k * .9, i * 1.25, seed + 3)
            wet = smoothstep(.95, .74, q)
            pith = .010 * smoothstep(1, .95, q) - .006 * smoothstep(.95, .8, q)
            z = pith + wet * (.018 * seed_bump + .012 * noise(k * 2.1, i * 2.3, seed + 5)) - .045 * smoothstep(.35, 0, q)
            jitter = 1 + wet * smoothstep(.1, .4, q) * .05 * noise(k * 1.7, i * 1.9, seed + 7)
            row.append(add(mix(heart, p, q * jitter if q < .95 else q), (0, 0, z if q else z)))
            if q > .985: t = .97
            else: t = lerp(.05, .84, smoothstep(.55, .955, q + .05 * noise(k * .45, 1, seed))) + wet * (.20 * seed_bump + .12 * noise(k * 1.9, i * 2.2, seed + 9))
            line.append(t)
        if q == 0: row = [row[0]] * n
        cut.append(row); shade.append(line)
    m.rows(cut, lambda i, j, p: tone("figflesh", shade[i][j % n]), True, 1, flip=True)
    rng = random.Random(seed)
    for _ in range(46):  # seeds
        k, i = rng.randrange(n), rng.randrange(5, 12)
        c = add(mix(cut[i][k], cut[i + 1][(k + 1) % n], rng.random()), (0, 0, .002))
        turn, size = rng.uniform(0, 180), rng.uniform(.007, .011)
        at = [m.point(add(c, rotate((x * size, y * size * .7, z * size * .7), (0, 0, turn)))) for x, y, z in ((1.4, 0, 0), (0, 1, 0), (-1.4, 0, 0), (0, -1, 0), (0, 0, 1))]
        for a in range(4): m.poly((at[a], at[(a + 1) % 4], at[4]), [tone("figflesh", .80)] * 3, 1)
    return m


def blueberry():
    r = .078
    profile = [(r * sin(pi * i / 11) if i else 0, -r * .92 * cos(pi * i / 11)) for i in range(10)]
    top = profile[-1][1]
    profile += [(r * .40, top + .006), (r * .33, top + .012), (r * .26, top - .006), (r * .12, top - .012), (0, top - .010)]
    def wobble(a, q, y, i):
        return (q * (1 + (.16 * cos(5 * a) if i in (10, 11) else 0)), y + (.007 * cos(5 * a) if i in (10, 11) else 0))
    def uv(i, j, p):
        a = j / 18 * tau
        return tone("berry", (.52 + .34 * noise(cos(a) * 1.5, sin(a) * 1.5, p[1] * 14)) if i < 10 else (.62 if i < 12 else .06))
    return turned(profile, 18, uv, wobble)


# ---- Pottery, glass ------------------------------------------------------------
def pot_wobble(amount, seed):
    def f(a, r, y, i):
        k = 1 + amount * noise(cos(a) * .9 + seed, sin(a) * .9, y * .8) + amount * .25 * noise(cos(a) * 3, sin(a) * 3 + seed, y * 9)
        return r * k, y + amount * .5 * noise(cos(a) * 1.2 + 7, sin(a) * 1.2, seed) * smoothstep(0, .2, y)
    return f


def stoneware(path, size, seed, base, rim, across=1.0):
    """Speckled glaze seen from above, browner where it thins over the rim."""
    rng = random.Random(seed)
    specks = {}
    for _ in range(int(size * 2.1)):
        x, y, r = rng.uniform(0, size), rng.uniform(0, size), rng.choice((.6, .8, 1.0, 1.0, 1.5, 2.4)) * size / 640
        k = rng.uniform(.25, .85)
        for j in range(int(y - r - 1), int(y + r + 2)):
            for i in range(int(x - r - 1), int(x + r + 2)):
                c = clamp(r + .5 - hypot(i - x, j - y)) * k
                if c > specks.get((i, j), 0): specks[i, j] = c
    def pixel(x, y):
        u, v = (x + .5) / size * 2 - 1, (y + .5) / size * 2 - 1
        cloud = fbm(u * 3, v * 3, seed, 3, seed)
        ring = .5 + .5 * sin(hypot(u, v) * 70 + 2 * cloud)
        c = [b * (1 + .035 * cloud - .012 * ring) for b in base]
        edge = smoothstep(.945, .985, hypot(u, v) + .012 * noise(atan2(v, u) * 6, 1, 0, seed)) * .8
        c = mix(c, rim, edge)
        return mix(c, (92, 66, 46), specks.get((x, y), 0) * .85)
    png(path, size, size, pixel)


def cup_glaze(path, width=640, height=320, seed=8):
    """Blue-gray glaze poured over toasted clay. The edge of the glaze runs down in drips. V = 0 is the rim."""
    rng = random.Random(seed)
    drips = [(rng.random(), rng.uniform(.010, .024), rng.uniform(.03, .12)) for _ in range(11)]
    specks = {}
    for _ in range(900):
        x, y, r, k = rng.uniform(0, width), rng.uniform(0, height), rng.choice((.7, .9, 1.2, 1.8)), rng.uniform(.3, .9)
        for j in range(int(y - r - 1), int(y + r + 2)):
            for i in range(int(x - r - 1), int(x + r + 2)):
                specks[i % width, j] = max(specks.get((i % width, j), 0), clamp(r + .5 - hypot(i - x, j - y)) * k)
    line = []
    for x in range(width):
        u = x / width
        y = .74 + .025 * noise(cos(u * tau) * 1.6, sin(u * tau) * 1.6, 3)
        for c, w, d in drips:
            t = min(abs(u - c), 1 - abs(u - c)) / w
            y += d * max(0, 1 - t * t) ** .6 if t < 1 else 0
        line.append(y)
    def pixel(x, y):
        a, v = x / width * tau, y / height
        cloud = fbm(cos(a) * 2, sin(a) * 2, v * 4, 3, seed)
        streak = noise(cos(a) * 14, sin(a) * 14, v * 2.5, seed)
        clay = [c * (1 + .10 * cloud + .05 * streak) for c in (190, 137, 98)]
        thick = clamp((line[x] - v) * 8)
        glaze = mix((112, 134, 142), (141, 166, 172), clamp(.5 + .55 * cloud + .25 * streak))
        glaze = mix(glaze, (84, 108, 120), .55 * smoothstep(.55, 0, thick))
        glaze = mix((158, 118, 86), glaze, smoothstep(.0, .035, v + .006 * cloud))
        c = mix(clay, glaze, clamp((line[x] - v) * height * .7))
        return mix(c, (64, 48, 40), specks.get((x, y), 0) * .7)
    png(path, width, height, pixel)


def sheen(path, width=256, height=128):
    """What a clear glass shows: a tall window mirrored on its left, a thin one on its right, a bright lip and foot.
    U runs round the glass, with .75 toward the camera. V = 0 is the lip."""
    def pixel(x, y):
        a, v = (x + .5) / width - .75, (y + .5) / height
        a = (a + .5) % 1 - .5
        edge = .34 * exp(-((abs(a) - .235) / .016) ** 2)
        pane = smoothstep(-.178, -.168, a) * smoothstep(-.112, -.122, a) * smoothstep(.16, .20, v) * smoothstep(.80, .74, v) * (1 - .85 * smoothstep(.012, .006, abs(v - .44)))
        thin = smoothstep(.160, .166, a) * smoothstep(.182, .176, a) * smoothstep(.2, .3, v) * smoothstep(.85, .6, v)
        lip = max(smoothstep(.030, .012, v), .8 * smoothstep(.955, .985, v))
        return (255, 255, 250, 255 * clamp(.055 + 1.3 * edge + .58 * pane + .34 * thin + .60 * lip))
    png(path, width, height, pixel)


def crema(path, size=384):
    rng = random.Random(2)
    bubbles = [(.93 * sqrt(rng.random()) if k > 60 else rng.uniform(.88, .97), rng.uniform(0, tau), rng.choice((1.0, 1.3, 1.8, 2.6))) for k in range(230)]
    foam = {}
    for r, a, s in bubbles:
        cx, cy = size / 2 * (1 + r * cos(a)), size / 2 * (1 + r * sin(a))
        for j in range(int(cy - s - 1), int(cy + s + 2)):
            for i in range(int(cx - s - 1), int(cx + s + 2)):
                d = hypot(i - cx, j - cy) / s
                if d < 1.15: foam[i, j] = .5 if d > .6 else -.35
    def pixel(x, y):
        u, v = (x + .5) / size * 2 - 1, (y + .5) / size * 2 - 1
        r, a = hypot(u, v), atan2(v, u)
        a += 2.2 * r
        p, q = r * cos(a) * 2.1, r * sin(a) * 2.1
        p, q = p + .9 * fbm(p, q, 1, 3, 1), q + .9 * fbm(p + 5, q, 2, 3, 2)
        t = .52 + .85 * fbm(p * 1.7, q * 1.7, 0, 4, 3)
        t += .25 * (1 - abs(noise(p * 4, q * 4, 4))) ** 6
        c = mix((128, 66, 24), (214, 154, 84), clamp(t))
        c = mix(c, (238, 194, 128), smoothstep(.72, 1.15, t) * .7)
        c = mix(c, (66, 28, 10), smoothstep(.90, .985, r + .02 * noise(a * 3, 0)))
        k = 1 + .5 * foam.get((x, y), 0)
        return tuple(b * k for b in c)
    png(path, size, size, pixel)


# ---- Outdoors ----------------------------------------------------------------
def garden(path, width=640, height=420):
    """A garden far out of focus: sky through leaves, sunlit bushes, and round spots of light."""
    rng = random.Random(12)
    field = []
    for y in range(height):
        v = y / height
        for x in range(width):
            u = x / width * 1.52
            n = fbm(u * 3.2, v * 3.2, 0, 3, 2)
            m = noise(u * 1.6 + 4, v * 1.7, 0, 6)
            top = clamp(1.25 - 2.6 * v + .9 * m)
            green = mix((.05, .11, .030), (.30, .46, .11), clamp(.45 + .8 * n + .35 * m))
            c = mix(green, (.80, .92, .74), top * top * .85)
            c = mix(c, (.42, .44, .16), .5 * clamp(1.6 * v - .9 + .5 * n))
            field.append(list(c))
    for _ in range(330):
        r = rng.uniform(7, 24)
        x, y = rng.uniform(0, width), rng.triangular(0, height, height * .28)
        light = rng.random() ** 2.2 * (.62 if y < height * .55 else .30)
        tint = rng.choice(((1, .95, .66), (.88, 1, .55), (.66, .92, .42), (1, 1, .88), (.55, .8, .35)))
        for j in range(max(0, int(y - r - 1)), min(height, int(y + r + 2))):
            for i in range(max(0, int(x - r - 1)), min(width, int(x + r + 2))):
                d = hypot(i - x, j - y)
                k = clamp((r - d) * .45 + .5) * light * (.72 + .28 * (d / r) ** 3)
                if k > 0:
                    p = field[j * width + i]
                    for c in range(3): p[c] = p[c] + (tint[c] * 1.15 - p[c] * .5) * k
    # A little softness hides the pixels.
    for _ in range(2):
        for line in range(height):
            row = field[line * width:(line + 1) * width]
            field[line * width:(line + 1) * width] = [[(row[max(0, i - 1)][c] + 2 * row[i][c] + row[min(width - 1, i + 1)][c]) / 4 for c in range(3)] for i in range(width)]
        for i in range(width):
            row = [field[j * width + i] for j in range(height)]
            for j in range(height): field[j * width + i] = [(row[max(0, j - 1)][c] + 2 * row[j][c] + row[min(height - 1, j + 1)][c]) / 4 for c in range(3)]
    png(path, width, height, lambda x, y: tuple(255 * clamp(c) ** (1 / 2.2) for c in field[y * width + x]))


def steam(path, width=256, height=512):
    """White, with two soft wisps in the opacity that widen, lean and curl over as they rise."""
    def pixel(x, y):
        u, v = x / width * 2 - 1, 1 - y / height
        # Bend the space slowly, more with height, so that the wisps roll instead of running straight.
        bend = .06 + .50 * v
        x1 = u + bend * (.60 * noise(u * 1.3, v * 3.4, 3) + .30 * noise(u * 2.9, v * 6.8, 8))
        y1 = v + bend * .34 * noise(u * 2.2, v * 2.8, 14)
        a = 0.0
        for at, sway, turns, start, wide, power in ((-.14, .42, 8.5, .4, .085, .95), (.16, .34, 10.5, 2.4, .060, .70), (.02, .30, 6.0, 4.4, .26, .30)):
            c = at + sway * y1 * sin(y1 * turns + start)
            d = (x1 - c) / (wide * (.7 + 2.6 * v))
            # Each wisp is dense on one side and trails off softly on the other.
            a += power * exp(-d * d * (2.2 if d < 0 else .55)) * (.55 + .45 * noise(x1 * 3.0 + at * 9, y1 * 5.5, 21))
        a *= smoothstep(0, .16, v) * (1 - smoothstep(.30, .92, v)) * smoothstep(1, .55, abs(u))
        return (255, 255, 255, 255 * clamp(a * .36))
    png(path, width, height, pixel)


# ---- Flowers -------------------------------------------------------------------
def petal(m, row, long, wide, turn, lift, curl, tones_, steps=5, across=3, root=.02, notch=0.0, cup=.0, seed=0):
    """One petal that points away from the middle. lift is the start angle in degrees, curl bends it over its length."""
    rows = []
    a, y, r = lift * pi / 180, 0.0, root
    for i in range(steps + 1):
        t = i / steps
        w = wide * sin(pi * clamp(.10 + .82 * t ** .85)) ** .75 * (1 if i < steps else .62)
        line = []
        for j in range(across + 1):
            s = j / across * 2 - 1
            reach = r - (notch * long * (abs(s * across) % 2 > .9) if i == steps else 0) - .10 * wide * s * s * t
            line.append(rotate((reach, y + cup * wide * s * s + .05 * wide * noise(seed * 3.1 + j, t * 3), s * w / 2), (0, turn, 0)))
        rows.append(line)
        a += curl * pi / 180 / steps
        r += cos(a) * long / steps
        y += sin(a) * long / steps
    m.rows(rows, lambda i, j, p: tone(row, lerp(tones_[0], tones_[1], i / steps) + .05 * noise(j * 2, seed, i)))


def daisy(seed=1, petals=17, droop=-28):
    rng, m = random.Random(seed), Sheet()
    for k in range(petals):
        petal(m, "daisy", .235 * rng.uniform(.9, 1.08), .072, 360 * k / petals + rng.uniform(-5, 5), rng.uniform(8, 24), droop + rng.uniform(-14, 14), (.18, .95), 4, 2, .055, cup=.10, seed=k)
    dome = [(0, -.035), (.05, -.025), (.078, .005), (.075, .032), (.058, .052), (.034, .064), (0, .066)]
    turned(dome, 14, lambda i, j, p: tone("yolk", .25 + .16 * i + .22 * ((i + j) % 2)), lambda a, r, y, i: (r * (1 + .05 * cos(7 * a + i * 2)), y), into=m)
    return m


def cornflower(seed=2):
    rng, m = random.Random(seed), Sheet()
    for k in range(10):
        petal(m, "cornflower", .20 * rng.uniform(.88, 1.1), .135, 36 * k + rng.uniform(-6, 6), rng.uniform(28, 46), rng.uniform(-24, 4), (.22, .86), 4, 5, .02, notch=.30, cup=-.18, seed=k + 40)
    for k in range(9):
        petal(m, "cornflower", .11 * rng.uniform(.8, 1.1), .035, 40 * k + 13, rng.uniform(55, 80), -20, (.02, .20), 3, 1, .01, seed=k)
    cup = [(0, -.15), (.035, -.14), (.052, -.10), (.045, -.045), (.028, .0), (0, .01)]
    turned(cup, 9, lambda i, j, p: tone("leaf", .30 + .25 * ((i + j) % 2)), into=m)
    return m


def buttercup(seed=3):
    rng, m = random.Random(seed), Sheet()
    for k in range(5): petal(m, "buttercup", .15, .145, 72 * k + rng.uniform(-6, 6), 22, 50, (.30, .85), 4, 3, .012, cup=.16, seed=k)
    turned([(0, -.02), (.03, 0), (.034, .025), (.02, .045), (0, .048)], 9, lambda i, j, p: tone("buttercup", .1 + .5 * ((i + j) % 2)), into=m)
    return m


def lace(seed=4):
    """Queen Anne's lace: a flat head of tiny white flowers on thin rays."""
    rng, m = random.Random(seed), Sheet()
    heads = [(0, 0)] + [(.13, tau * k / 6 + .3) for k in range(6)] + [(.25, tau * k / 11) for k in range(11)]
    for r, a in heads:
        top = (r * cos(a), .22 - .35 * r * r + rng.uniform(-.01, .01), r * sin(a))
        pipe([(0, 0, 0), add(mul(top, .55), (0, .02 - .06 * r, 0)), top], lambda t: .005, 3, lambda t, k: tone("leaf", .6), into=m)
        for _ in range(6):
            d, b, size = .062 * sqrt(rng.random()), rng.uniform(0, tau), rng.uniform(.018, .027)
            c = add(top, (d * cos(b), .012 - d * .25 + rng.uniform(0, .01), d * sin(b)))
            tilt, turn = rng.uniform(-28, 28), rng.uniform(0, 360)
            ring = [add(c, rotate((size * (1 if k % 2 else .72) * cos(tau * k / 8), .004 * (k % 2), -size * (1 if k % 2 else .72) * sin(tau * k / 8)), (tilt, turn, tilt))) for k in range(8)]
            ids = [m.point(p) for p in ring]
            m.poly(ids, [tone("daisy", .45 + .5 * (k % 2)) for k in range(8)], 0, False)
    return m


def oat(seed=6):
    """A nodding grass head."""
    rng, m = random.Random(seed), Sheet()
    path = curve([(0, 0, 0), (.02, .25, .02), (.10, .47, .03), (.24, .58, .05)], 4)
    pipe(path, lambda t: .008 * (1 - .6 * t), 4, lambda t, k: tone("straw", .35 + .3 * t), into=m)
    for k in range(13):
        t = .25 + .75 * k / 12
        p = path[min(len(path) - 1, int(t * (len(path) - 1)))]
        a, out = rng.uniform(0, tau), .10 * (1.2 - t) + .03
        tip = add(p, (out * cos(a), .02 - .05 * t, out * sin(a)))
        pipe([p, add(mix(p, tip, .6), (0, .03, 0)), tip], lambda u: .003, 3, lambda u, q: tone("straw", .5), into=m)
        grain = [tip, add(tip, (.006, -.02, 0)), add(tip, (.010, -.055, .004)), add(tip, (.012, -.10, .006))]
        pipe(grain, lambda u: .003 + .017 * sin(pi * u) ** .7, 5, lambda u, q: tone("straw", .45 + .5 * u + .15 * (q > .5)), into=m)
    return m


def leaf(m, base, direction, long, wide, droop, seed=0, folded=.25):
    d = unit(direction)
    side = unit(cross(d, (0, 1, 0)))
    up = cross(side, d)
    rows, p, a = [], base, 0.0
    for i in range(7):
        t = i / 6
        w = wide * (sin(pi * clamp(.05 + .95 * t)) ** .8) * (1 - .35 * t) + .002
        here = unit(add(mul(d, cos(a)), mul(up, -sin(a))))
        above = unit(cross(side, here))
        rows.append([add(p, add(mul(side, s * w / 2), mul(above, folded * w * abs(s) + .06 * w * noise(i * 1.3, s + seed)))) for s in (-1, -.5, 0, .5, 1)])
        p = add(p, mul(here, long / 6))
        a += droop / 6
    m.rows(rows, lambda i, j, p: tone("leaf", .30 + .30 * i / 6 + (.22 if j == 2 else 0) + .12 * noise(i * .8, j, seed)))
    return m


LINEN = r"""c-rl}2YeKD{{KJQchd_^n%Dsg2qK;p3yOOBg+o01+0TO5PEZjWDn&Ykp3o9VAb~WJklxE?lT9|s_TGD$Ei<!iexKRhgfu*V_y6<z|L^x;Hf%PVndiLc^{$^`VSYFq4uJ<A4&w%nKPZv~gP}ku2;Ktk;1C3nLh5QQ6zn@~2>Jc~km>v@&*T~cimWFW?CN*AJw7xLCXvY`uqO^61diBN$GG8e0M_f>HmwZ{5*zWm$X+-eaEK*Vx298MNBx+)|LDixma8?@8&-aFR&0aaZm$mugzzx&h+-q)e?(t`KZw=naF{IKKrk2}z!7v1{3?W+WGbg!GNAMNQG5HY&vv%!_{ZOSWlM|B;c_`0ZjaYb>`Y)n(MKq>9FKtmZnMp0HM{+RVDu3p*nt3XgvX#TxlAIt6GM&FzpcyWYny-h`|3QA)oHhwEKa8r4FsZgM4$xs@tE-;%wcsotY8lU3bv>k0n85$0TO8)F15^p_>>oZ_@!JW%U}J<=4PG4YEWq`HnSb^N3SqAhz%`@af4pF1GYPTfhg4<Q3KfPM=%Wh=rmf~R;9t~5uRM1(V^?!^Tx-yB8ycc7HKUytpgpDE*K6)!MDb^ezya5IlcZs1dK)0AT~eZLov*cx~wkPsCPTL2fjZoP*;8X#-?VSMb*cZ8g*i|+fVEr5iS}Hq0p3w8$&@9hTX6Si(o-GMfedk>h&QAilMN}V>iLp<{g_Wl%i7~tvMqys<}-)T7$4phs2B^G>(DeqJ9hb+#a_V4Mesm*B|Bj5s%LYVhQzn+%{NOvGo93+p+C~t<4$@x2j%jl(PFGp$Qxpjn0_+VlsHV-Uybkmhct$7K;nN*W>YeyeNwJV7DxP+c}Zq;)b<(LM^Ynh^<w3Hj3R*YX`Xzi`@|!02lG1{)o>2Hp-1k9SmSza4l{(iun;I@6^Etb^oz%_Oz-5m$J)5`o79$4LVGQL9itnWqu#(8xj|bi4lke2j+3Zu*;1E{npkK`Tg3aUB4EIq;***TeY&fB96^J!rbVlizZ$G!4ND0A!5NF<3=xl06RfqxiP<??o6XvQn)RPBX2*xyHKcQ=a&dQ!Li)1BF4oq5Zf_(BN{}ogJ9HccQ~D1L{odQU)Oc~K$WC7Z}Wi`jiBU2tsaXycu0oGCXI3Z80H^LiD)?ZqjpDfFMv2KHW%#CHaE!>RYwZ?gk@WP$`>gcGPAkP%U-(-4vS;)7QhDe^bcaA?u)(YH5qKM*Vxsg>M1zgDrwsD)$UexPtM+A1ri*=4MyWZ7K;8D3xH^x#bOw|6ZFSy#_Src!($c6B=z|<!k*(_ep4WpT-<q}ZP05({Dwk9k!C`$ND77mgI66hH-JU-jedbAuR*GDxpbPI^6GwJ@wXrBW-Hqc{F*2BMW9i0qu@x1@VmVjkpsjp{lmC}ej7YT0COq?2Dd}eR>zYyZh3oMv2@_fk2@O7gN0;-z~N9lkxCefMyi2-&~HP?Kul`PkNHeOh0`H!>rwP(zW4TlZdui)Z%zrlF%^P?g)*kYOw<E=5Y&rcQHz8AC^*K9DS@Fr6oJ)pt5wt^7Z-i8>f1{)&VkQ=t2O&Wm(3j%n5e<?Fw_lF$qVEd#vObys7(L?ZOmiUnJp5jvgy~qy_wZ7%wPNIu@UA*b%+Wae#Gxb+)mi*f!$cNJPdvje}aPnjKXe@$7Q!!)oR|+SO5A$gS6qdcYmn0#ERbK0ud7;{5%j3ft@Zd?1Irqqz<u%HbQxiizpH>Y?KwRS^Cy#VQ=O?-_H_yBVG$!<^~75+-n2_aXDNbm(vxize52Qyi6txhGC!2)UoN=XE$|7F0OrLL#-K&opw}AfKv8h#4w-B?s5Y-5{L$cf5_x$YWstJpU3BM`#kcTH<o-<EN1U~_1)tlH-h^8{vm20mLCLoU6g}3?M}DL7PI(rj77nqcK9(AL400I!}=#yX7mcqe!S|(M$n$UXr!(TVq>j56vB67K9o4#M}VC%uz#rf#JDIp9I#QCf9S<0zp0ZpY+Utzj?|0!K=6aUI%sU9c!R?Lmu<AdAmczAbK0D+(+<Fcp*B>|01$*Pc#Y~yKYi+*Tp=&(?H4z-+E70cpFW>2YB4xJf)ZN*jC+2)#cX$@5sR(B;^^xL67xr^56E*A^kh)>ot&*JSMB1+%Ga&@q(JEfeHsCpdp*8L^9CK(gCJh7AIOVOaJg(|i_1rV9l&DH7SO<8aVIVvm;k;JhWHWr>Gzj^TP5f0e(m)=T!)XqfSwAzgANB$2Zp^q7)F9%1jKJ7nhY?Rm`DH^M1|9X4vGtG#UibkkQYTQbsJWGa7H9LyXNoTRqDMy&_Td(0EF-&e!mx3<#jt9-T<KD_@a;>Ltv}f?!iDT0e#(W!eZk3BiZNofi~eKW>F08JNU+{yE&@*Utaw<TLdF6i{0&T0Of(}QIEx7^T0MM?2lmaH=IN{^V+R8H@FzY=>VA*lY-C;WH5+6kTbpjqAmRV#qX+>y+{A~)=sw7>oOW0E|U!*t_p>XT9eCVF*>m*7XR8s7z2ux%?1N7>T<XVFcygROmHgLW_Q~yF4WPn`PGllh-AfI|Ks}#t;eNTnca4+g$ObXHYoK@he2;gLs2aBJ>hI0f}tLV4F>z5019OCV6pu0Ivh@i!)$T7WjP<exw}i<vhCe3PK#WyPNoKZNo&Ty(COC8wRW3MV?knA9RDR84g#lx;PyEk9s=xkc|Z~JM2aNhGU;s|hhAs*nCpLj=f@gV|M5>h-rr?~^&+XsWw)BGXfWv3%hXnzMq%<1>y!vKyajv*;|>T<%;$E2s0d<UuJpk~<Y8W$T4{h?I=SBK9?1N3U4cYi`u#^+>I^P}fUmWgv{pAbzsDd|TCFOX!4r%ue{h1mH9`*uK^y@sJVf-PAb5N(4~jSqa<R?<YXu4?qAlCF?if$gvh&j)i<M5JpjU1&$P`ZC0k2V}Fx!+8tveW*A|n=uw?a|7Lx2qY3i=V~WL_@<s-j6Q6lt6;-9Wz)v3DH!{y>Me@8r7mxdMk-&@D7*g+e154q+C#!faKERj@y@%87EJ&EQYO@^Fx-3y2qF76KB~ZCCek1qP>6%j;2kJi@#!`x-RTl3&&z<JxSZ&OQzJwbB#B15P!tRwGh4h-8WiL9F|>KrsgrQzh^qF`WaOeO3v(l?Sv{^>QRYg{q8<N`<yz&ku*&%}zxpN1^U*<6Dtn2r;Tn4!uxf1&IR+TWp}lgS&^gcx0>uTpt*8&HSc%t`4><xon{gv2|u2yeKht9sliMlL0nx+eF%d#x5PmW6WzZJIrE%!55qGVr@Q<F@%kH4*{`^`n|^9+Nv(C!zAwN6k1SNP;$IjXc83cI#j3i*aU4nt*o_K?s6FoPPfBpRq~atXuAShM4PgICq4uQ0ZwR(VqPt$vVx<rs(M;E5-aLe)t|fAZ&p?wI#R3hcvS2zrH0$sXG6V2fVp9vNMu5ztu4AhBQo%(Auc!x$aJ8sSKU@x#!(wZO*QRu2Zoxu$}SC<^{v^*s+DfU($5wdM9mzX7enl_KBd#G;ft(TDB9(Nfmn%O9rYRbiVf?2pQhzPF<Y(URunbLTz<bx)Yvd!vGiWZsglE(ThZ00S998=PNIludHqI@zQ5mu1&11a<SD!=77B#cL1GDn>f7=QT2<<fbEm7tpjx3OZkxbj7gyz1OJKsGJt_mgqu=ay`w*{P)Gc#a_+46GaB#IAH9NEvk1mKJT%fq$(p7M#L8fXwb)-yavpNyP&^usqsar~GB~HxmR`yAaDsHb9tfgU}$EEG*x7bA;3h%J7G6KFAA_6SBwkI6v8Ys@bBvQ8=+jpMta_f{9w?(RV8hdLR#10UDR<THL6!MfdyTJ$(u^`~;oYHowCopPWojrJyBOKxSRF&Dq{i=@RJI?ev{D_{{ueVzqCK<b3NZi%%XeAo6QXsQf)GCw9YH+{`uEwckOWmWn(+6*JgbDKl7Ixk_j*6ST?Ks;6BF^5|*k^`qN<L3w0X+=0t5jyaRBkfM_)5D~p@w~0o)*@0%RT;JV7S7e<Y+Ju_JTLP;<CIZx#0Yc!;LDt+lBZPO)UzSRm_(dydYG(W{t_LRv67vPM^UpAJ8DEk#BJ8d)3~+u;C9}d6*W(MpOv;&21N|M2gys{Z%5B$!T<=j=tu8t6erAwfKl}$7r${G)A+mtyyBzaCsKL-z2tp41AErL(|{js2aNwL)h<?RF(6zy{Gq=42TDGcCFTh7<+(YbONE#3s#O!v(0KWS`{r79KDg(EOLYJQP{jjsRfO312GvwNH`J?ku_Jq&aGstRkg<odX&9w3a3_}c6&8^nawWaYhbVzu-hC~i(S)pp;BTN*R^P|u-~q6dW|ZVKdM7uXt;)l-JC*o9j!9sKuJM|M$5j$vl)3kI-grBH#iJpxdSXhKnt}yOkL;lI*gj;i(E%A>~|SpkJ01{jL-o*>@g~M1bs?2->7Amx5zEJ_VbN;8^4KbM%_le)vl78K>-DWq07cUf3#F)>M1Ul`G~t%Ru61(V9{|hcsb)tvD;jPz;57Si?ppxVz%kod4)o|s<Eoy3A(4nZc!QC2ysuvDX+*l-f5Iw%563Wz%hu!>$ZCXBa)4HXrnjf2!R7GmD*|+_K1u&yOEoFqSa*L6j#f<V48P0O$Hbk>~-s#5AD3D(6{HD>-P}iVPJ-LW6|4fLklACC5zqe15bXJ$?7!7<OZAFZW_qXC|20TWoKIqXb?=JPEZbj!nU4Mo3pqk;e{g=z-!>3fDg>ZgYJq(Smaq4yTe1=p!9-4%&a%t9d^4#T(lE(NJDeZ`CbPoa)bsx3~@<|w(hv3)-@c;>I7Z`8yH@&KxlA<6^xaGP^dS0Z!=PbLFWS#9@rdqo1${t)@p;3e<8C>?jx4_#H{Kw)^Gp$jKDf@a%+Jci4F_E--GwIhHvb_+p!RdLMDO6>2t#X?6k3ednwOIayI<BljDv|0%2gb;`s87Jt2R~>Q6g@k<kVs4vp1;!F!02vzVbj+(=-HeE+w5#daLr3ZbjBUE^Nk{-5ApxW>K4y~h1N#=TZ|u5qt%|NFT`*SP<UT+%fit}>T&)%-@fDqPZkl@8b9>>Br4oc&+Gy*5W(<6h%liAx&iPHW`-5#Pq^=g>Gu5!>U`xWtL6)UeN>N59Hk*z)rMPZ$rmT;znb)I?ec!65w3?@G5W82HzNKUg6;CH|`_qqY7c-#7Db`^&0*a>#6Frc*;<%;^o0sENr5aWn=4_XRvs3Nt<}8S=m=^NxS4AeEhJbrFA|<0B`hrY6zDK_42Lw)~eJuh8<=d|hS7=nFR1h<gq`%=>)tolCziH;4V<r1X#z^CPG~NKQyjV1bj6NhFVnL}4by`;Cs2c~35zCMmom@kBmrN=Z&lPNtJ7h}E66=&dbZ-`&6Ut5ZS)ZRx&tVcpm17e0LW&S&@ayJ-_=&P=t5tN}de@j?kn@hmdzqNT>UUEvTljv0cHwEI^qhA&;{b%nw~9B4+5i(}CkDGZkdO}l^1kFO_{tliXNPF$YV%g_J2b=&eq_ph$7K`HYeyq(Hx*85P@?I9&5CneEf4<(U-1yMLmrO@N)ar2+OMU+>mp)l|;Ii8C8$y5@VIbm9oQ(;YiboKYo>o$E^g3Mf*#qZs}pz))>-2Jz`BGTkLS1q3=E^Rc!CWjknmojl`9D<N=h)(v{0%Q^+HFetJyZw!&y-o@pBC(Qix1U7D$<)MIx3Sbh&$MM<u1?GU=7jy`_s)wNzezmyxA_l!Rq0G$@V9p#^OWXv!mz>WM#zcDlcvXEeo`1`Bsg^_okmNZw)nv~c6pcCi-f4GWR}NEra=%DqD;DTHbpH%Z&<c+p&@I(__pucL}ymmHa&XJOIfP8x&QO-Gf7?9`68d!=0HLu5*^qZhJfF~i4HA7qf=97KQ>!;sZs0oc|*+9q_Ex3AO}e_2xs27crGLnV^bGBJh}0RVE*oY-tV`!uUWigeKYxv<sZIrqbTP{l_}tJI#HYyqNGn@kw_FWIS>x{0|-V=ng2*iZ;jA}p(rIK8G>OF3qwgXI!;QR_u#DvUjR>7aGUCaY3WgJ<EQkzH}899ul26iKY8bI>c#K2bdXqx!-WFbm`oChOr=mMVKO}qceqGt3+MYeT%8ZY!U-uPmn*<b@M2_$LWRha?|JAJ53kpjHp|DMzLDF0?m6YwmzKU$lK$4Fwacc+_I<Ebl#=Fmx&08C5r;d26dJgGh{j4H*&LLKcTZ3Yj4m%4prtciPK?A%^oHpE5Q7oGr!HP{6U^<kQZU2hFKgL5ZmV4V{Oh~q4{gr;<QDz8uRqJPBqoGV;$!zTdcf|dG8s%7%M+hYHQOkY?jZMTQN)Xc6VgI<GypM^JWvAaqb8A&(6qlSx!K#xk=g=tf8#WLj34~_%Ae|zKFT?~!e8>!N56Gq3@U_&Ljj0P@mWxM94n5QYNxWO9v^+`?O3-dfWTgIGTn<%&=51xLrM!eg7I-U5}JPh(z$R`lZyG+zJ{ZZ3cp>krqJ`mzJg!ous6Q>VWtA7Q>hF(3CE$Z*XpMy#K$ued<aaY(-LmF-PUHpQLBp_j|aj`pP!ZBA*Y9J7=zBjefZ2J&)%kO5z?MNl=IPq(hpwSr(Li<|JbYHW3MjzqTEWNQJHCp3<?wqAnqU|F(IA>Sx`4QA&xcuCReW^;Iq5KGzvXT^#v1HFd5hzW(H}@07kp%nH4u^x;@MG?OA5p{^oZb)80E)^y{4+UoKg;xgVoOxO8$j=tqzcJs~+c4(g=_De0*YDVc88x;#FRzKjG6$0(^(JD!Aks0j!}4?%ds{Fh#sBr!j-<@?#y@4kILZq@I3r{3`&UUl#DN9_qL8kNRihLK<p)HI09Or4QNuAM{+#U}+3DyV5z7&sMYBzpZJ<^-}eoQQd;i5P|IBU8f@AANs$61wQK<?datZ8R<0eCp&c_q42e?BNe8f~ia@u$U3{27_3b3X(2uRyyUveYb_39xoCkL73C-3DJU-MARE%O(a=ENhBo52$AU?C=R3C^75yDz2UCM(<;CHy7so8@^iNQ9m;t6-WT@^NQpEOl^z#QCxtPD_+St<<+>F7`14OsGD}q!w>Qkd9S%POhY}#4j|z0a;^IhXI80`Gpd=_9ckk-2Us{;X+xz|L;5+AQ4!$+3WA(j{d{b*7u}C<DnV6Ko45L2c13cv9iAkZHd!M{F)zrmNcp(}cv%(Ap0EOWIi-92!0meuPSU43VOZ<v0-!8Hj?m9fMaCcqRru#IzpI`X56NV7tLCFkeTtYfXe>YBtJpQD~$xzY6yOusSQCQY!4h2b6*g;O9AQT4Tg&33&Mu3q}Jju_zahAh4XWfsB<ayc6^!JJy&is>c`rRcDe%4NB+0;&IJcAK`-DJq-pe9qTuB7XdDJ86#53E{3<&?B2TzEWgM;R<E6bF=mSad%^ii?9V5*-iCS{$dq9$WK>Ca(&6=5T%SuZz1sU;4<Z3~fBku5;l`R&w&>bjan#sU#Rpnvg`f7&rNrCsr<|wVf*$x|uA@6N)1dBp*UeBqIR|jRE;_a%j@S^W1!B>65;4>B3#jH9J>Qk1bpH^jBpbS{SywgXH)r6H}8Q;&YmyHO42hXl#07^6aI5T^MZ6za&JNv>-~NLw*Q=F$N3F2Yv{EgW;rwPfV5yQ|3XE)Q`)1OFo_2yk`FVw~mQOEXd>X1;X@+sflr<KoEliBpQ=NC#%CDO6qNYd3YY9yP#Ye1QiZIV_*`Q4swmkf-paQ*29Y^VjYV@d*Tqg^Z2uhP0Masuz^QSOryI!7z_$+JcC9iQv%K)E1pUw1vOy|rzcKZ@XRCh*4!#3a206??86xh2%Miq#e=Nb56$rm*y8W``chBjy3`Y|-h2DA+5TH*Bzg@F%;kg<s5ps2XOa=ZFM*KXmVo$ufyCRNdiL&6U4Fg7OC17-JRv3n3`#-T#0i*_dFOqp8tX0ZXR|q(53*PP<<3XfvXk$<J4N3ufWzSsIfw+ww1f$hlfq6bjD$ZE3pIKt^ZGmQTY3-DP*gAVFk@hxjA5Vy(&8xi#9I?gro=fjf^jP{>bfdE!L~g)chOtNwW;$Sx&v#g)!<Yt;DIqp{FK}8o?_<<4Q~7|Cn{<>Rl$VxN%t<l$KPC7BlWRj;4mfN_v5sLcqZf4+kAX`d|JxGzts;k?w(h&;?BGNXIo#8nlkVH>84JeJ>Yd%y`<zD7A>3}5OW4hFs?pWdNQY8<EIAGpLk&r+H}4~jz+;a#-N~H5{pTvldiufVL*x{-0^v#P;~lb%i1|NJ@Q3mAdTcso^$s!N9TaUWi*8+-S+U~*PFRqp~~S2|E0J-XaDgkvD;6*@v-F#(T4N&DwG*V_TxB8W#U-k^c1htH*wKSJ>NZX)p2%z_1f#sKR@I4mk!HPW>4|hNOSH>=Ql{KW;l7?!w=tvbks?l77L8e7s*=-GBeNjcxm)0OI}>$X)JD3qRe=zAEaD-TsVHt9FkIw-!LnnMCbp~JW&7pV)2H>vmV{h;F*5^19ALb#^U*Kb-Te6ch_V0PquY6a#5;N=OERm#(TxJCl8+MvHQX|Jon-}q_wDC5lBp9c<d-MjU1Zw$Q@`8-xWtkC%;u7>^b&7aOTVN7rvLPj$iQX!+3qU^X5e?Uay07*E35d2usU3M$p@=9z1F3t+P_yoo6!7H7j7&?awY>9Bw*Wt0kpRVY+Q7jS`%?^toG9#h3K)6Q4WKDXspHe16Rn_rILc9h$Rp)vUhL70#6F6THFX*^fOrOL8cqL4(DErXLKfe{Sxg#WzC(<+-_45;SS{(iiXZ)tqlLQl?C2x-4*ze$(SCm-x;d?VvCEu13r|FsJ70=N^9k*Cx-*=RSBkP`IzmMN5cFoBQz6#gjGXHl3CsIEw}0c<7m%rp~$d{@dfsoZ>SL8W(=!(<|<9H&=9;nb)NU>^{bf#ZN3-pvyeKnfZ^bPGQAc#$T5&eCW$6=k%vOe0MJI;I2XonVCLs#XtU<+LLqSEDvRn!K_avF_%&(@zd{IeCIThw7j@YWMIsBeCcd=M>W?IpFoCE<~;h`Be(dAw&XaU-CoIU-aIq+r3V+haNIKe$qzn!94pv&@}h~7a@VR4U%0XV(C(rEqI}!zU_y&~2nq+n3Af#|@CKT;qq+qI?~DhQ-fF6-(Nmdm)9+vT+VeLU3bq~Sn*4F0fP47yfqyM|;IBV-#y|0|b&vTjohWH;x5m$X;iH#slxFQJ7MQ)1c(T(;OJfD*lOewwOS%5$Su-YJ{Kg)mk2dT6hnVbI1ugxSrEmXp`5l(*Z?@G#OMh>YmcNedUvb|vUzH;ZKK%79YW}vo0i7~%^Yg1;y;+&F?Yz?K_EF<0E*E`jl4WiXRG%=3OiR1*mWe?HR~$%SCC;9%?^I2E;KlbpTt3TI@WY0D)4Xpkv{kQ9EBxSzr#{ZJ-TsgD|Gc5)_Z^q?{_u5AuX*PVUEZFYZZ9K|frs#5kP=Uk+<`blELISP8I#hJQYkvq#OYoId7|F}J@Co5A1s@pJp1GKIg*KQo~pn2+g)wzo`3GcBgz|JTmSLg{=M7EWbU|W54^W#u_b?3PLBn;e!;Ae1CNg*2Sf11aFEQPhusboEQ}^hV5HAYm2_H2ako74*-u|CO%b2^{$G2$6Q12!U%O+8YV(R^?;YSyT=m`B2UYtv<iV3CO`7x9*Y1alwjbtT$=A<cJU5jVmy$>)(WXk`(;49~m`O|)FMYy|cicVG*3ktsX20|MjxU~ObsSp%`SvpSp&yId&aZMEdHsP^yE)J^KWzM4D09tr(VXRv+&uTm1-A1$_g27@?!0^Ujkn%0dwP0uVtn%LPbN%Yf>9#q(&>Gy=?fnQgKm#0{q9$`99{n?wQ<MVuYRvG+_2_!MgCU_1#6yL_FaQ-?pJ$0oLcwwSB0MYKKbOyyXI3bZv63-fIegPtn{h3FJ3%n#^i|;r`$7*nM4f*X*8ck3r)D~-Z}p6F6Z=RA8y?9+f$y4zkT)Ho>J3wD-TxW{A+IW`d40DU7$-_v2W{r!rk8=?}2Y#lkw#PleI_x^-aDWtb5~Gv+lZU!R@!)IOF=8A6P<Tf;P%vg>1g`>t{|0%ecnrE56&Y^{c0mGvBTL?nIMr(y|}U<*l2i`2Ed)tj!cq7JQ!ZK9sZJ0LSb}`P<H&f1e@W|M}NN<`9KOp-r7RY5KI8*U!9h_Pq8G7Klq^(P^v+Q<6hYt=gLQ>^BDwue(Q|`OTN>54NMzpIn=HV#8w9-uK?$nA?ladTGNuv$(r9mm0t-@Wz*SY<}9Zf6cl=BN`%8sc9)pCW{uAK5-KH0OCN>XQU=3PMkn;=?qpZ`LS>J9sc=I^^SK}|9+w0cijW;ZqNMTG4F|YU;U+|&z1D>mtWp4&)s=e1Wlbu_usVk#22hHUw)CNf>E4GNsb2%(I1Xu(yggJo12=FJ}E7Q=2Yq3fz-#pKbHB!67zw#Uiz`db^Ywy7QD4<%QM);4R3x?D7WG_y|nJ{)QX))c$8Zf&$NkxD-Ld%)9}Mrr$wOKhXEIdAe_#kfUf4V*qs<_3Yg<DgAJw5+fa0F(=yw^_h0(#ynX7EtDao2a>Lv4Wxsy0E>nv75+DBH?K|WrcU6RLU-ry(q8h>MU-mvO*zw(&KB)<em8tPy?LtqCCsRV<AmVU%$f-#TIt>gGQ&t_VIPx+n_v4q>9OwHdKmO(V*H=D2wL9axpR?MW0c`ThPoGB5?<;lPwc?d0;u<n*Qa|0j3O@QxR=?in3qoWF2W!drL<WPZWW^(HFg(WLq+}+>d~iedi7%#CfAjWdITF1bzw^ti-EYq1o!q_sI9mrJ_>Hgr^Y+f|$4m>~{O9vGo3po6B)-1s&G@`8_KW>!fD$s=AQ~x5OG-&dkuu{0ULXyf5|=_kXMLD;a>F9Q&u{<htRv0RtVvmUAZzvH`rTVHDzsj2AZ^Jj4`D@z+pl}`r;ir6%6{M5mHP6}uP2^gcT^Dw_@R*52GPl2EK7__c0t5PD={$YPog8VXAc!@eae&h?#HJ*^X{;fwYu;6c;lD%Yxb|(TJH|ILi68$p4?d65?;Fg*Ef<Xe)*}$F!|*lR?#nfpQAxAk2e@VN%2%#d>oC=FoNO$#!E*qAvGMj{<GrjcM>bsy|+Vg|7#C8&SrPh?tkmse<WX6`(1^HgtDG^_YPrs7kcmKn?Ji-{M+gsZ13b3*FTRJZYeb(0iPEv3!!)_J%I@ZQBgQdW77RjjK;u|9^9Dw>tp)g-(6qMeE0kRp_FVsC1x#Jy>_wi_pkG;6xOU|4+h!nz=LbI{_8Q)*|*-vQuwF5^376T;gNQ`6Q$6DR%<Ac%7~{T!6acAVkO6i94LuQnfBt&-LFomU;Ei9$<(zOpWNK})B3X_%2Qvx5?A=sQ8_7n?qk=fc=kD8pW3lJf&J5p4=!56lV1ArFP001GLH?3PYmgFp?JV0yZotaMq*-WB7}j(IPKQ=cYJ<_?7)W19@~^}iuNqCZhvcCq4xS0-d-fypV5v@oU=Gy?VA45;S1m2(!c42mv`{|wDf1*pWRo?Loqv=oQ7M?UJ$qtC4f(;Pn?pHnn;DhI4N%anhj5riheoV?Q$l6)lj-7E%&vRzqa{rdwLnQ?$||p`VBWTJ(Hf_eE!s{?#z`BeNtv5$0a}b_lb>_aAMGorA;Qmb|;Lv5jvGJX&^p5iAG^CA%7_G!B5`4O?4`x#uW5V_^7;T&jaiaAA9}C0Bz1AcVP7;N@{WniS^+3`Nf;&H-Ell*%poir?BpLDxs}A7)J_%6o3MV-Ht(Yu%Mn`WhBLUyzvt#9$(VKuRor^E2xmeLF$Y*a@vaCasKe=Q=b=@l5hRXE#?M+D@=iI_%OHT_-oMN<xAep7Q4aVJ#8UFpaHEcIWCBVS!AmTO`pne2hudmlsFV+CE`wZ{K7|XLPfo5mlI{oeBl_kZR4a<s~%nXQzM)>XC6z!HzCwX&t^1KZoISO<NKccp-$rohM~lnWF1VQ(i2%wAWRO}P1vLvEN>{OJAP6kjY<ysY<AL&o0Bn^M1xh%q??}25)K@^zw4`IkG;C1J#hVPsV<GtGvToxN?Xso8QlHI?Jr~vs9lVBJWMBHVJ3@8rm>hItJQA7uDc-t4b%GL(i53<GUm3~QCd8UkuWLAt#ZUA-*ZUsZ+OqW<F9w$^U870gk&m&x#8KLmh^Y*Tim)TdCF_8sL9Ptzym=t1uT!LVAaG3*=!CgHhET(pG1k>29EwCFlg`}=R`kg9QhH#N9-_s|HyAIA2srqmjTeY+z~JF(cH*eqmLPU8V5TZ@JHOSKU}_o%SVr)jscH{y%Kk%Fe5Ky^tFuSLgQ-(;lu42tM@qCkHf{s;o@VtgNlrmVvL2*_}u8zxS|c2i;n`2_2KZyz#-_$7c^)tK7xz?5qC^@L*oR)kh!DM;PN};L^wYBk}ium3VT`qA@Dfd5veialE!iecNr0J<FH2CGCp_sE>O&E_^^N(H>1Y}*yzGA!rT$u@uOiZcKm`f!fnI3_~;^nUm=c1`4bwOLu2F^3b#K<kI{u`$U!6O-YD)M_>asT%N-Fb!@02<a=BEDS0y0mN_F6J?H{T|!+te9p|4;reuernx-8(s6Jkt8k5d?i7pT~Aqta%agczMXqf{8dg+_9r%SsG45r;;f1|K)x@hjOoyna9<T{o-&jHoNaoidIi$6ggQ3_PmfjoE*^z#Els&~WGCqhQ1HVyx@&KhX?FfQJkmQ(Q-xJ1k&^Kx6CQxKfNTc(l1VKBk$BH_{AC<B_#=obllb6cYZ2;E^Hphttl;_#=(zrNhCadfd1}6n@3CknwTe9zFWtS9aR?4P*=#8eN2krP286j%^^3T}h({mT|!N@TqEy)5b<^MBnih8abnlZDOOjW19Yz=AIF_D^0%mcqhD)kH;G_t}ywI+cihbQ{#9Q8n1mr`1k|L2)|r;(!bJFaHTnMOzh!T2LAyTzv6IxnLA!Z8yl_v#@sQ*7#|h%_~-=2|BSf!$k>F&7SYiq=8v&gm?MZSe7SOs4XP`-=HFw-a<7Q}V=gp4_YW3Re_q@_;Ql!*gkO1B9pwI-4EVG8J6`tw$5?#)UB_D&LVqxckM_Yht95+%dh?IhzyGE{kK$forTZt$9h2;%>>WO@L*oq3S6W$*y}ps72|j!s06|w6TE{i_3d^mLTzr&!$F`|I$sO$x2p?xzJ$8nM#=+vFu%pMAQMX6N6%e}8Y8D^o0>@6E5dKHF@v?V(E;MRn9=E!Txj!>*;~4e=8j*c}*aybC79ZiFQ5P}t=EjxE*4UeBqtXK(HSyzP@BHCc9Lu3ACE%#(aM%iJv=7DwkG(rNQuAT++Nh>B{v9=Z{EC0Y-aV3w|IuVV-T;h`yF7^MOVeu9YPCkA)#(gko?O(*5sHXSES5@Ta-~LZG&|zvGK?x$oV>G}%jI@;bGq8=OV1qsebb&}XU-K|C@!yU>+Kf^h=agk;0bI3pGKpJaJ5>MSSaFk@rH2~1lM8@B_{=~R<BXe!{v5&b#<{@sxF+!*uL}7iQN2x!s3bsHsA_{5p0wz6e2_Rs^wzQ0JoPfigG0q8Q`i7CbQKIB{IDhn^nf^>F)0C;&e2Y=N;X>V_#NIUVg#(qKam2A0KcBv0{RYY1L7CH7cn@!0Q<hMlXc0S1wnob!Lmr?xn<&9451x-veam>TIto&OWen_o0(#&YnAa_Cj@M|A0Us6h*NyZa@>YSEEr##r@!VqF7)rp@TxDHCgR;CrV?WW`kDL%LVp!wp0}y+qW|#D?2yuOm=Q*b1z>&a3l6c3>J!np$Hd%RdT7Iua8e)#li?zCX)k!4Hk#X;R?`5PQ6CbPjK0d<++FV>^XEi=S<G=69u)Mz-dBZ)ZU1}gx^RSwTj@Xm2&YwA72=~43S7e=nJ?&2pbH$;1CHjtEB_I-QApyx{{Oo_hcMBm3=DnXij-6cR)yNLs$YVpsLj>0<2cZg#8h5Bk};Z5jx0~O0CiAbbDY=Fyzw826)^qPHS~R*518`j-5Pt<UrPi`pzCcal~bLBLP8I0W9&Qkns6}L98gkl>>p5YQ4qo@_F4pKVp>g0k^ZM;>@AF8Ap$wIFfPT^rcn~j|g3na8TYTm#K<uN|jthgmzSPp*U)<9B`Eylg;TyiT`NKq7?LXbJ+F8Co}dP$~ty*-=3_Zy7sPqVa(NoSTSJ4DOE}(;3{RJXvRd%6-V_20xQ*8ixc+x1Bl0_67jk_+o}tW?%SW4bu?q={@hDV9o+-sSY*azAYKR)!I1=7A&uq3pj6Tb7YM9U>us<X4TXGmwWt>)TiNM@8Hckn_wU$sthlzhy;l&6t|6=hTy!#F62OA!je?_GNhE$_T#eD;K>|?Nr4jaU+Utvs?LU~6b!f-7{dt!fnmYPKl3`#1OT0)Xe4|t-<udUgHsXPZzCd7*a%#2C1S43Ogc$_f&eqDjBL|NjJGy(z&J)Ge^^F|9L~>c!h((0KDG}!=6mqE~8n`hTfW8rX<%GQ&z18av;$fSpyQ8V}<e?+SkL}yK^}xA`nwsVwp+qVc4`v!+t%LxlN(io8A(Ij26R{wSo_2_<RD+^Kd<-EJa!b3~Y74TC96Nbv`)@l>mQ+^OwDp4>2?NE0;!4EeXK|`frcf#6a;XfwL2yN}L<c$$0Za%?aLt}jIN(uqw^W?YJa+2X?%y^a&abE_tL*~jN+sgKTqCTFY)O1EP!Px<1wTYo7_v7SXo@J;Xh)$Stl~Bno;;p&>cHk-cIT9qmt1V(Ng@^vf+NQfsJMQCT&>e6iPvIrOkPp!_n-n3T&+fDFj$-+$fN42K6fhTOy>5DTQbj=m0YOk5XfZFLkDF50Sc~ELhk_vYYcit^kQQ6#vCUl>{S7KHF|^9=EYGp`(oaiyi<FB{bgTnX-WS1+Fo!`gF3{b0hj~8cz2&frqrACN@*liVqq2uG{SR4!hwL$0j>k_YuZZBoy|SG<>zh3i%Rlyi`oRh2ZRoiSnNjq4bFvedIWNnN^dbJC6VeNjHIMwD1xJ0t-)dgWkT0pdj8zWog05Wbgtxl&Y4SGiA-_X-l)EWyJa$%0}KWsYOojqI1<64!7!A_A_l9~T8+j4`jN?^?W`!wJ@DJlyK;&OPan^38UO(!8}eI32ax|ncv?8!+yOc0#zw1A8N)`;J6O`9T)oL+F=`au)rH5m{REs=l$UklB1Z)D2lhr&H>N|R49ay~UEE%Q(xBHGZAQg#t|Yb(5ocPB)?_vtl;W=1{EUsiWaJj-A3Ks;*DIET*q2Hqmt}~I2OxpvUESOso=9Uf=uFl@a4ZhR(MTiQ1|q@&d@JBoo!s)%_LGH$rw(QnxAqC;YK>AhC_`ie@`4ajiaNMGJ-mLg)@;<7YzDb#1Xn`LCMu0utJi6bCWAuIQIzrXZ%57-<sRODy1KJZAXVwKL@6A?io_s)L8&V1mGF7Iz5%JuYSf#oQE)6^BDq26s|N84<}AH(pfP*P#(lXZ1)2Mf6g746_!5;?uaOUNg+hTyp$6X4JWg{Pr2PIqzRX}V8B7+vJUVAZsXz&Nlxs9-fn_}xGk)EkU0jsCZ|~{K_U_&RkxHZ2sR!ds06MQsrPJ$mIzQ8o+BM>V0fF3Tw}5F(Cl?E2+(>noDKuJwYt(7g;+CA>w`LYyJbPf*k)lR+H@9D?02GZPQh|j7Jf1+N)EW#1z20uNc~Q4fF60XpW&k#r^+bgy`j8|V#&RI8#$Yt+wesGJ`?nrEUs0I3bI+OT)=qZUfJm+bSE7`GO3CN-^zda0wccbj8jLof+UW54KuZ*gloq=gRK%zhAd8}jEm0fIAXv->wW#UT&V6Sq%Ch%t&n#)`=xFQc16OS_>Qpi*7#TS|e4rW;kVd14tu*Nk7LV7il?ufwi`}F(5@4YSBpYbgV&Dj=&Sp28Kt6UC@86SCUX_2~_r2$8+dA5s+xrznoaj|@$v{^}H|R)mjmcs*n@r|c({QiVV0OCgdbwDlGTDtfps@^8A5i~@wgiS1x!D8TtwvGZ@qNcG)|O^%+jgR&rM<PGi6heJbb4T~T)=7P3;@TdOjZj3n=La_C}h9eVzN3NMuk|SG}%mglUXYv435-`e!fUza3dbOwyWU4(W1Jl)4MhwENpCVsjqG6Bed7)!9?EG*4YnCkQ=Qwzy*&Pus48*QHRBBcNi36a6+5KU^0T)9T*JM?dt&=8etT%ORKXE<<~V_$k?<qucoc7uClI6sMPBKSS{tYv-<_SJ}IcCfJ<ysEjEYO9}0M^W}7u4g&AD3Q70!nCl>a!xAXNDtILm>IcE=_scEUm+_L3(MQdAKMO7<LtO7Bm)5v<;JNx-PJt7?_rZx*u!eX6FJUM;-fY$*oKqC{&)E1}Rpi>duh0kfK?@~MLR&N-QUpjWGvc2K-_TLT^H@7#Gmo;*F`D&ZhsFm|NIQ;|MF233fur`3TT5J;{R)dKV^}!aCK`E2UwRYI5S1KeTURzByTVc1Gok85r&O2GgZZF#V>#lPR9ZeM_HSHYEfB|-z6#X5X0Y100PhqrJ?KZ2`3b^+4s2o-Y?DM)T1~6U&IbANJ8o0Qwtdgy?*-U1Xgh|Rym$195k8JuqyQZV{Qpu&})|O70-Rsox*_{KzUUrWRL|lYR;5=zo!h2St%fPVHtW^<Qo6D>cv|TKy=vLXRI)jG<8Cwd9JNjBq|GqivQhP^DNm+eUZ9UK6@mi&v&VET>XSYbL1I@u^i$t##olS%rI00~^-Ql$ARWgOvWU(1U%>`#ly0vz*O6?+1J$)BT+xgu^yEh#!ZR>0-yI9>&S<xakyS;|~&OV8#o5NSA!4Rzj=?+4~pp&nSL@~i7$QG>%B)HjP5H+4XS<KN`^fI}f#0o0w%iDzf%EMds7qxb^RbH&Dt1PYJh;<IPp^qn)_IL9n#7wFJt5(pnK%tTxh;l6i)@m_;RSc2Hf`;4^MO_NDL?E?O5~vnVb(>h)d}@0}K}%O>L;0oJ>XOn1u1IBZ7=%K(7}PN^YJlFN0oH0Gt5?7Ug(70F#SCf|D2XN=zcvq8D;BUjL~dqkyhqT)mZ-Y(_hy`H>h5l>zEo3lvFK7;_khCcFn}3EG%z3}h9{8}tb6su+SLFbCS)eKRx_w>dN48>b^My#oYKzz&dPGGCwWR*SjFj*=>+9R4&*g-^>7-hYHG_1OY1tid&OptO$q9$0Ibg<Qy3U0l*HQ1<Z3pVjG$Nn?-_}DtkoIy!n(YivJP(Dx!iht>h;qYwt-%SQPGqQ8gN%{cUxUeU1d>WWphVYPrugZ(G%rgAdIeqq5}=kgm;}0R09)XvmxS1lR?^?f97IaN5%2OrE>a=n<j@;e1%2VRd^z=rn9$~(^OYqU3&gvU2|&}uV3c$+vOslgdnycjLgvBMc+Jw0gw$w6VbpxB{M2H#d)R8ttAKdob7e9CeOMqpj4R5g6h2dYIaXAx4o&puKYq#RegOu8&psW>d}g&GO<7uTewBI;Lm)0q#YUb#Iw<C*7jEwlr%IK?%#H@)qqiwubT`R4Q540X;F21cTX>;t*O4M=t5a-O=WclXqqN3Vv<Q@Vq(b`yQLwD%;t;0wG#qF&_HWxOKE9sW6}PthpQ!a1W%ZlMs}Li{f(8iZ5(b7m)+V_Q+lDavZ}1Co+|@Wo7-nqfQ3Mm8wE#({`+;2wycYAjV4WRO<8Sy$)U{|MO|vxi^WZzNO7qJ+}7r{&aUpBu8!9F@}lC3OC^OB9ef2Ckz78j3Pf0pD;iw;2p`cBP^~UvvC$yusHv?l%iOv%x0b8J5FdH+RHjqf*VEa-=70&2)6ra2QdCw^e73NWCsF7vHrQiTN7fJG*s3$Org~IMfOT4;?i&o6f!2nG%IuxnvP$YWMpD>=B}`BA%KCb{JK3F_?k-MSeR=W4@}k_l3XV{$G}`R28*m5j5(q^@0xtza9l&ZMXuYDhy}2g;!1n#QWz}pWjp29W>60N%e;-)CvN>H{?B?pyi{-^<PF`pRt8KM~D1uhdvm)k3H6Y;NYZ<ZHA;4hMYo$Hx#*$;Z_a4tLt7%h^(in(`njUW#^7?@ion2k+^%Z3mCAnESRow!<1oVHvwWve_;o$v&LBENfRjIWREMd1=+}mE2dvNdJ?1J*fmVWPqDHOMlnh;VC^!IT(Iys%7HdK_I&CD!p>l+x5o9qq;?6N3gDu`p#a|Han5^%LTP})FgP>Fh)z^eMt@tl0n8acXzn<j-^UJ}^}Cc|zvyOZ5iU0HrU>tJ>bx1T3aTS3KkxlD3FG=D{+%PV)`a=-;(t%j&>N+G8z_weCkr*h6#baZwIgE!1hLG11TY7`Iju-WXk#+u5alNm>f+j+gcVuQ`$a5$YtS)}MlMsim~xzU?`ih-8mlShx80^Exoy&SH2!u(s9F00e)PziXPj`r5ZnzA$d_nxlh^166R;y>O6WH2X2m)hdt+`p+*5uXvaj#N@^&AF2&va_>ua*NvqJ)KhWoJBKmJJ8V};dOPiw=`519NKlHq@%a1i?6j2|DmtLrUMhAG_rsbU3Q#sC1EcigIcAM^V`bLo;iIQa8DPui1{3zbJ~4(ry-#7o8<j~+gw+CZ0FwG`fe_}TWSO{*g^l*Mpm-18;C>P7b5low*joEyYb@rbGfIpPi3DzUoTd2IZFEcC36`L&<quPZbw^FMb55mS>>HQ>^7dpOo(8!nzV{BTmW7LmcNl+r&7uIZ8a4a&Yd}Z3J83rOosF}aO^j%dUmQC1fopX)6v#gyl?IHLN=dQUnj8=UbEXRCJn)j-9Ho$aZ&u=Z^Qpu=Fe`)_@4sf|GV3t<U&`4`yYV+92dV@-2ZKG%AeiwYH{&v-2YB4bhYe-uIYPKxmQhJ=>G>gBwyoR<Nh~up{v79x>{WP8uzN|`yb4<*ZlV1!iBC57rHv!|0EKVt`7E3aG|Ti{SWgo>FQwr9T)mfxye@t`~M;LYUqGp<Km+~9s2(w_x}Mn`QPQ*Rp1W$jOkV2{%7Fit5S9TZ>tYiHQ%7C!2OR6{$KSv^)m"""
