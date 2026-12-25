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
import subprocess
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
    "leaf": hexes("2c4820 476c2d 698d3e 95af5a c0cc86"),
    "beech": hexes("8a5a30 b17c46 cda066 dfba84"),
    "steel": hexes("6d7478 a4abad d5d9d9 f6f5ef"),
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


# ---- Painted surfaces ----------------------------------------------------------
def jpeg(path, quality):
    """Rewrite a PNG as a much smaller JPEG beside it, with the picture tool of the Mac."""
    out = path.with_suffix(".jpg")
    subprocess.run(["/usr/bin/sips", "-s", "format", "jpeg", "-s", "formatOptions", str(quality), str(path), "--out", str(out)], check=True, capture_output=True)
    path.unlink()
    return out


def layer(width, height, across, down, seed=0):
    """Smooth noise from -1 to 1 that repeats at the borders, one row after another. Much faster than noise() for a whole picture."""
    rng = random.Random(seed * 7919 + across * 31 + down)
    ease = lambda f: f * f * (3 - 2 * f)
    xs = [(int(x * across / width), (int(x * across / width) + 1) % across, ease(x * across / width % 1)) for x in range(width)]
    grid = {}
    lattice = [[rng.uniform(-1, 1) for _ in range(across)] for _ in range(down)]
    def wide(j):
        if j not in grid:
            if len(grid) > 3: grid.clear()
            g = lattice[j]
            grid[j] = [g[i] + (g[k] - g[i]) * f for i, k, f in xs]
        return grid[j]
    for y in range(height):
        t = y * down / height
        a, b, f = wide(int(t)), wide((int(t) + 1) % down), ease(t % 1)
        yield [p + (q - p) * f for p, q in zip(a, b)]


def rows_png(path, width, height, rows):
    """Write rows of bytes, three for each pixel."""
    def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    packer = zlib.compressobj(1)
    data = b"".join([packer.compress(b"\0" + bytes(r)) for r in rows]) + packer.flush()
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", data) + chunk(b"IEND", b""))


def bumps(path, width, height, h, across, down, quality=82):
    """A normal map from heights. across and down turn a height step between neighbors into a slope.
    Green points down the picture, as MacPoly reads it."""
    def rows():
        for y in range(height):
            here, up, low = h[y * width:(y + 1) * width], h[(y - 1) % height * width:((y - 1) % height + 1) * width], h[(y + 1) % height * width:((y + 1) % height + 1) * width]
            out = bytearray(width * 3)
            out[0::3] = bytes([max(0, min(255, int(127.5 - 127.5 * (b - a) * across))) for a, b in zip(here[-1:] + here[:-1], here[1:] + here[:1])])
            out[1::3] = bytes([max(0, min(255, int(127.5 - 127.5 * (b - a) * down))) for a, b in zip(up, low)])
            out[2::3] = bytes([max(128, int(127.5 + 127.5 * sqrt(max(0.0, 1 - ((x - 127.5) ** 2 + (z - 127.5) ** 2) / 16256)))) for x, z in zip(out[0::3], out[1::3])])
            yield out
    rows_png(path, width, height, rows())
    return jpeg(path, quality)


def shine(path, width, height, values, quality=80):
    """Roughness from 0 to 1 in the green channel, where materials read it. Every second pixel each way is enough."""
    def rows():
        for y in range(0, height, 2):
            line = values[y * width:(y + 1) * width:2]
            out = bytearray(len(line) * 3)
            out[0::3] = b"\xff" * len(line)
            out[1::3] = bytes([max(0, min(255, int(255 * v))) for v in line])
            yield out
    rows_png(path, width // 2, height // 2, rows())
    return jpeg(path, quality)


def spot(h, width, height, cx, cy, rx, ry, turn, change):
    """Call change(index, distance) for every pixel inside an ellipse. The picture repeats."""
    c, s, big = cos(turn), sin(turn), max(rx, ry)
    for y in range(int(cy - big), int(cy + big) + 2):
        for x in range(int(cx - big), int(cx + big) + 2):
            dx, dy = x - cx, y - cy
            d = hypot((dx * c + dy * s) / rx, (dy * c - dx * s) / ry)
            if d < 1: change(y % height * width + x % width, d)


# ---- Wood ------------------------------------------------------------------------
def board(dark=(82, 54, 35), pale=(140, 102, 70), middle=.4, cut=30, taper=.05, rings=.09, pores=1.0, wear=1.0, stains=.5, knots=(), split=0, cups=()):
    """How one board looks. Colors are sRGB. The board is a flat cut through a tree trunk with round growth rings:
    middle: where the heart of the tree lies across the board, 0 to 1, or outside it for straight grain.
    cut, taper: how deep the cut is under the heart in pixels, and how much deeper it gets along the board. A small cut with taper gives arches.
    rings: growth rings for each pixel. pores, wear, stains: 0 for none, 1 for an open-grained, well used board.
    knots: (along 0 to 1, across 0 to 1, radius in pixels). split: length in pixels of a crack that starts at the left end.
    cups: marks of wet cups, (along 0 to 1, across 0 to 1, radius along and radius across in pixels)."""
    return dict(dark=dark, pale=pale, middle=middle, cut=cut, taper=taper, rings=rings, pores=pores, wear=wear, stains=stains, knots=knots, split=split, cups=cups)


def wood_maps(folder, name, boards, wide=3072, deep=288, seed=31):
    """Paint boards one above the other, the grain along U: name.jpg (color), name-bumps.jpg (normal) and name-shine.jpg (roughness).
    The picture repeats along U. V of board k runs from k / len(boards) to (k + 1) / len(boards)."""
    width, height = wide, len(boards) * deep
    rng, total, unit_ = random.Random(seed), width * height, wide / 3072
    mark, dull, dark = array("f", bytes(4 * total)), array("f", bytes(4 * total)), array("f", [1.0]) * total
    for b, look in enumerate(boards):
        top, wear = b * deep, look["wear"]
        # Pores are short dark slits that lie along the grain, a fraction of a millimeter wide.
        for _ in range(int(6200 * look["pores"] * total / len(boards) / 884736)):
            x, y, long = rng.randrange(width), top + rng.randrange(2, deep - 2), int(rng.triangular(4, 46, 9))
            k, slope = rng.uniform(.2, 1) ** 1.4, rng.uniform(-.02, .02)
            for i in range(long):
                at = min(height - 1, int(y + i * slope)) * width + (x + i) % width
                fade = k * min(1, 4 * min(i + 1, long - i) / long)
                mark[at] -= 1.5 * fade; dark[at] *= 1 - .60 * fade; dull[at] += .25 * fade
        for _ in range(int(9 * look["stains"])):  # old spills, darker toward their edge
            rx, ry, k = rng.uniform(60, 260), rng.uniform(14, 60), rng.uniform(.08, .26)
            def stain(i, d): dark[i] *= 1 - k * min(1, 3 * (1 - d)) * (.75 + .25 * d)
            spot(mark, width, height, rng.randrange(width), top + rng.uniform(ry, deep - ry), rx, ry, 0, stain)
        for n, (cu, cv, rx, ry) in enumerate(look["cups"]):
            cx, cy = cu * width, top + cv * deep
            for y in range(max(top, int(cy - ry * 1.2)), min(top + deep, int(cy + ry * 1.2))):
                for x in range(int(cx - rx * 1.2), int(cx + rx * 1.2)):
                    a, q = atan2((y - cy) / ry, (x - cx) / rx), hypot((x - cx) / rx, (y - cy) / ry)
                    wave = .014 * noise(cos(a) * 3, sin(a) * 3, n)
                    there = .15 + .85 * smoothstep(-.45, .25, noise(cos(a + 2.6) * 1.7 + 4, sin(a + 2.6) * 1.7, n) + .25 * noise(a * 9, n, 3) + .15)
                    line = exp(-((q - 1 - wave) / .030) ** 2) + .40 * exp(-((q - .93 - wave) / .05) ** 2) + .5 * exp(-((q - .84 - 2 * wave) / .018) ** 2) * (noise(a * 2, n) > 0)
                    dark[y * width + x % width] *= 1 - .62 * min(1, line) * there * (.85 + .3 * noise(x * .11, y * .3)) - .05 * (q < .93)
                    dull[y * width + x % width] -= .10 * min(1, line) * there
        for _ in range(int(26 * wear)):  # dents
            r_ = rng.uniform(4, 20)
            def dent(i, d, k=rng.uniform(.8, 2.4)): mark[i] -= k * (1 - d * d) ** 2 * r_ * .22; dark[i] *= 1 - .12 * (1 - d)
            spot(mark, width, height, rng.randrange(width), top + rng.uniform(r_, deep - r_), r_ * rng.uniform(1, 2.4), r_ * .8, rng.uniform(-.5, .5), dent)
        for _ in range(int(80 * wear)):  # knife marks and scratches, paler than the oiled surface
            x, y, turn, k = rng.randrange(width), top + rng.randrange(deep), rng.choice((rng.gauss(0, .3), rng.uniform(-1.4, 1.4))), rng.uniform(.25, 1.0) ** 1.5
            long, bend = int(rng.triangular(20, 380, 50)), rng.gauss(0, .0012)
            for i in range(long):
                turn += bend; x += cos(turn); y += sin(turn)
                if not top <= y < top + deep: break
                at, e = int(y) * width + int(x) % width, k * min(1, 5 * min(i + 1, long - i) / long)
                mark[at] -= 1.2 * e; dark[at] *= 1 + .30 * e; dull[at] += .14 * e
        for _ in range(int(5 * wear)):  # drying cracks
            x, y, long, k = rng.randrange(width), top + rng.uniform(20, deep - 20), rng.randrange(140, 620), rng.uniform(.6, 1)
            for i in range(long):
                y += rng.gauss(0, .16)
                if not top + 2 < y < top + deep - 3: break
                e = k * min(1, 6 * min(i, long - i) / long)
                for o in (0, 1): mark[int(y + o) * width + (x + i) % width] -= 3 * e; dark[int(y + o) * width + (x + i) % width] *= 1 - .75 * e
        y = top + .46 * deep
        for i in range(look["split"]):
            y += rng.gauss(.05, .30)
            half = 5.5 * (1 - i / look["split"]) ** .7
            for o in range(int(-half - 1), int(half + 2)):
                e = clamp(half + .5 - abs(o))
                mark[int(y + o) * width + i] -= 5 * e; dark[int(y + o) * width + i] *= 1 - .9 * e
    ring = [(.08 + .92 * (f / 256) ** 2.4) * smoothstep(256, 240, f) for f in range(256)]
    # Good and bad summers: every ring has its own width and strength.
    years = random.Random(seed + 5)
    warp, strong, at = [], [], 0.0
    for _ in range(4096):
        warp.append(at); at += years.uniform(.45, 1.6); strong.append(years.triangular(.25, 1.25, .6))
    steps_ = array("f", bytes(4 * 16384))  # the darkness of the wood at each quarter pixel of growth, filled for each board
    rough = array("f", bytes(4 * total))
    cells = lambda along, across, k: layer(width, height, max(2, round(along * unit_)), max(2, round(across * height / 1728)), seed + k)
    makers = [cells(90, 860, 1), cells(420, 1728, 2), cells(22, 60, 3), cells(7, 30, 4), cells(60, 24, 5), cells(900, 430, 6), cells(36, 420, 7)]
    def rows():
        for y in range(height):
            look, v = boards[y // deep], (y % deep + .5) / deep
            if y % deep == 0:
                r2 = random.Random(seed + y)
                p = [r2.uniform(0, tau) for _ in range(5)]
                far = []
                for x in range(width):  # the cut deepens slowly along most of the board and comes back quickly, so that the arches point one way
                    t = (x / width + p[0] / tau) % 1
                    f = smoothstep(0, 1, t / .62) * .5 + t / .62 * .5 if t < .62 else smoothstep(1, .62, t)
                    d = look["cut"] + look["taper"] * width * f + 9 * sin(tau * 3 * x / width + p[1]) + 5 * sin(tau * 7 * x / width + p[2])
                    far.append(d * d)
                bend = [11 * sin(tau * x / width + p[3]) + 5 * sin(tau * 3 * x / width + p[1]) + 2.5 * sin(tau * 8 * x / width + p[4]) for x in range(width)]
                (lr, lg, lb), high, count = look["dark"], look["pale"], look["rings"]
                year = 0
                for i in range(16384):
                    grown = i / 4 * count
                    while warp[year + 1] < grown: year += 1
                    steps_[i] = ring[int(255 * (grown - warp[year]) / (warp[year + 1] - warp[year]))] * strong[(year + y) % 4096]
                hr, hg, hb = (h - l for h, l in zip(high, look["dark"]))
            off = (v - look["middle"]) * deep
            grow = [sqrt(d + (off + e) * (off + e)) for d, e in zip(far, bend)]
            inside = {}
            for kx, kv, size in look["knots"]:
                dy = (v - kv) * deep
                for x in range(int(kx * width - size * 11), int(kx * width + size * 11)):
                    dx = (x - kx * width) / 1.5
                    d = hypot(dx, dy) / size
                    grow[x % width] += size * 1.9 * exp(-(dx / (size * 3.2)) ** 2 - (dy / (size * 1.6)) ** 2) * (1 if dy > 0 else -1) * min(1, abs(dy) / size)
                    if d < 1.35: inside[x % width] = d
            noises, start = [next(m) for m in makers], y * width
            edge, wear = smoothstep(.0, .10, min(v, 1 - v)), look["wear"]
            reds, greens, blues = [], [], []
            mr, dr, kr = mark[start:start + width], dull[start:start + width], dark[start:start + width]
            for x, (g, f, h, t, n, w, fl, st, m, d, k) in enumerate(zip(grow, *noises, mr, dr, kr)):
                late = steps_[int(4 * abs(g + 1.6 * w + .7 * f)) & 16383] * (.80 + .28 * n)
                if x in inside:
                    q = inside[x]
                    core = 1 if q < 1 else (1.35 - q) / .35
                    late = late * (1 - core) + core * (.75 + .35 * sin(q * 17 + 2 * w))
                    k *= 1 - .30 * core - (.35 if .92 < q < 1.08 else 0)
                pale = 1 - late + .20 * f + .16 * h + .10 * t + .16 * st
                bright = k * (1 + .13 * n + .08 * t + .07 * fl) * (.78 + .22 * edge)
                reds.append((lr + hr * pale) * bright); greens.append((lg + hg * pale) * bright); blues.append((lb + hb * pale) * bright)
                mr[x] = m + 1.0 * late + .55 * f + .50 * h + .25 * fl
                dr[x] = .78 - .30 * late + d + .07 * h + .06 * t - .16 * wear * (1 - edge) * (n > -.2)
            mark[start:start + width] = mr; rough[start:start + width] = dr
            out = bytearray(width * 3)
            for c, line in enumerate((reds, greens, blues)): out[c::3] = bytes([0 if v_ < 0 else 255 if v_ > 255 else int(v_) for v_ in line])
            yield out
    rows_png(folder / f"{name}.png", width, height, rows())
    jpeg(folder / f"{name}.png", 64)
    bumps(folder / f"{name}-bumps.png", width, height, mark, .085, .085, 54)
    shine(folder / f"{name}-shine.png", width, height, rough, 66)


BOARD_LONG = 7.2  # units along the picture of the boards
TABLE = [board((92, 58, 36), (150, 108, 72), .42, 20, .060, .080, knots=((.38, .34, 15),), stains=.6),
         board((62, 39, 25), (112, 77, 50), 1.7, 60, .030, .110, stains=1.0),
         board((102, 66, 40), (166, 122, 82), .56, 8, .085, .070, knots=((.74, .66, 20), (.2, .2, 7)), split=430, stains=.4),
         board((76, 53, 38), (128, 96, 70), -.8, 90, .020, .140, stains=.7, cups=((.5, .63, 134, 80),)),
         board((70, 42, 26), (126, 84, 54), .64, 34, .070, .100, knots=((.56, .3, 12),), stains=.8),
         board((166, 116, 70), (204, 156, 104), 2.0, 160, .010, .040, pores=.45, wear=.15, stains=0)]


def board_uv(k, along, over):
    """along in units, over from 0 to 1 across the board."""
    return (along / BOARD_LONG, (k + .012 + .976 * clamp(over)) / len(TABLE))


# ---- Honey -----------------------------------------------------------------------
def honey_maps(folder, name, thin=(255, 220, 146), deep=(240, 182, 92), cloudiness=.4, bubbles=1.0, crystals=.15, foam=1.0, wide=768, high=384, seed=12):
    """Paint honey: name.jpg (color), name-bumps.jpg (normal) and name-shine.jpg (roughness), and return the settings for its material.
    U runs round the jar and repeats, V from the honey's top edge to the bottom. Use it on closed shapes: the renderer deepens the color with the thickness.
    thin, deep: sRGB colors of streaks with less and more density. cloudiness: 0 for clear, 1 for milky honey.
    bubbles, crystals, foam: 0 for none, 1 for many bubbles, a grainy bottom and a full line of foam at the top edge."""
    rng, total = random.Random(seed), wide * high
    h, light, rough = array("f", bytes(4 * total)), array("f", bytes(4 * total)), array("f", [.03]) * total
    def bubble(x, y, size, k):
        def ball(i, d):
            light[i] += k * (-.50 if .72 < d else .30 if d > .4 else .55)  # a dark edge round a bright middle
            h[i] += size * .5 * sqrt(max(0.0, 1 - d * d))
        spot(h, wide, high, x, y, size, size, 0, ball)
    for _ in range(int(420 * bubbles)):  # they rise, so most of them hang near the top
        bubble(rng.randrange(wide), high * (.05 + .92 * rng.random() ** 1.7), rng.triangular(.9, 3.6, 1.2), rng.uniform(.25, .7))
    x = 0.0
    while x < wide * min(1, foam):
        size = rng.triangular(1.6, 7.0, 2.4)
        bubble(x, size + rng.uniform(0, 3), size, rng.uniform(.6, 1.0))
        if rng.random() < .8: bubble(x + rng.uniform(-3, 3), size * 2 + rng.uniform(2, 7), rng.uniform(1.2, 2.6), rng.uniform(.4, .8))
        x += size * rng.uniform(1.0, 1.7)
    for _ in range(int(5200 * crystals)):
        i = min(high - 1, int(high * (1 - .34 * rng.random() ** 1.8))) * wide + rng.randrange(wide)
        light[i] += rng.uniform(.2, .6); rough[i] += .2
    makers = [layer(wide, high, *a) for a in ((5, 9, seed + 1), (9, 34, seed + 2), (3, 4, seed + 3), (14, 70, seed + 4))]
    white = (255, 240, 196)
    def rows():
        for y in range(high):
            v, out = y / high, bytearray()
            for x, (slow, streak, wave, fine) in enumerate(zip(*(next(m) for m in makers))):
                at = y * wide + x
                fold = sin(9 * v + 3.2 * wave + 2.2 * slow)  # layers that slid over each other when the jar was filled
                t = .30 + .42 * v + .20 * fold + .24 * streak + .08 * fine
                c = mix(thin, deep, clamp(t))
                c = mix(c, white, clamp(.55 * foam * exp(-v / .018) + .25 * cloudiness * clamp(.4 + slow)))
                k = 1 + .55 * light[at]
                out += bytes(max(0, min(255, int(b * k))) for b in c)
                h[at] += .5 * fold + .35 * streak
            yield out
    rows_png(folder / f"{name}.png", wide, high, rows())
    jpeg(folder / f"{name}.png", 82)
    bumps(folder / f"{name}-bumps.png", wide, high, h, .05, .05, 74)
    shine(folder / f"{name}-shine.png", wide, high, rough, 70)
    return dict(transmission=1 - .55 * cloudiness, ior=1.49)


def label(path, width=360, height=230):
    """Cream paper with a thin frame, a small bee and the word Honey, written by hand."""
    ink = array("f", bytes(4 * width * height))
    def draw(points, thick, k=1.0):
        path_ = curve([(x, y, 0) for x, y in points], 14) if len(points) > 2 else [mix((*points[0], 0), (*points[1], 0), i / 40) for i in range(41)]
        for n, (a, b) in enumerate(zip(path_, path_[1:])):
            for q in (0, .5):
                x, y, _ = mix(a, b, q)
                w = thick * (1 + .22 * noise(n * .16, thick, x * .02))
                for j in range(int(y - w - 1), int(y + w + 2)):
                    for i in range(int(x - w - 1), int(x + w + 2)):
                        if 0 <= i < width and 0 <= j < height: ink[j * width + i] = max(ink[j * width + i], k * clamp(w + .5 - hypot(i - x, j - y)))
    size, left, base = 74, 66, 192
    ring = [(.90 + .24 * cos(a), .27 + .27 * sin(a)) for a in (i * tau / 8 + 1 for i in range(9))]
    for word in ([(0, -.02), (.02, 1)], [(.56, 0), (.54, 1.02)], [(-.04, .48), (.60, .54)], ring, [(1.30, .52), (1.31, 0)], [(1.31, .32), (1.42, .50), (1.58, .50), (1.65, .32), (1.66, 0)],
                 [(1.96, .26), (2.18, .30), (2.36, .36), (2.28, .54), (2.08, .52), (1.94, .28), (2.04, .04), (2.24, .00), (2.40, .12)], [(2.62, .52), (2.70, .22), (2.84, .08)], [(3.06, .54), (2.92, .16), (2.74, -.24), (2.52, -.30)]):
        draw([(left + x * size, base - y * size) for x, y in word], 3.4)
    cx, cy = 180, 66
    for way in (-1, 1): draw([(cx - 4, cy - 12), (cx + way * 20 - 6, cy - 44), (cx + way * 34 - 6, cy - 34), (cx + way * 16 - 2, cy - 14), (cx - 4, cy - 12)], 1.5)
    for way in (0, 1): draw([(cx + 36, cy - 5), (cx + 46, cy - 14 + 6 * way), (cx + 54, cy - 13 + 9 * way)], 1.3)
    draw([(12, 13), (width - 13, 12)], 1.1); draw([(13, height - 13), (width - 12, height - 14)], 1.1); draw([(12, 12), (13, height - 13)], 1.1); draw([(width - 13, 12), (width - 12, height - 13)], 1.1)
    def pixel(x, y):
        fiber = noise(x * .35, y * .35) + noise(x * .05, y * .06, 4)
        c = mul((244, 233, 208), 1 + .022 * fiber - .05 * smoothstep(10, 0, min(x, y, width - 1 - x, height - 1 - y)))
        q = ((x - cx) / 38) ** 2 + ((y - cy) / 17) ** 2
        if q < 1: c = mix((226, 160, 48), (70, 42, 22), 1 if q > .84 or sin((x - cx) * .42 + 1) > .25 or x > cx + 25 else 0)
        d = hypot(x - 292, y - 60)  # a honey thumbprint
        c = mix(c, (226, 178, 96), .30 * smoothstep(24, 20, d))
        return mix(c, (72, 44, 26), .92 * ink[y * width + x])
    png(path, width, height, pixel)


# ---- Crust -------------------------------------------------------------------------
CRUST_WIDE, CRUST_DEEP, CRUST_STRIPS = 1024, 128, 10  # nine turns of dough, and one strip for loose sheets


def crust_uv(strip, u, q): return (.004 + .992 * clamp(u), (strip + .02 + .96 * clamp(q)) / CRUST_STRIPS)


def crust(folder):
    """Every turn of dough gets a strip: U runs round it, V from under the turn before to its own lip."""
    width, deep, height = CRUST_WIDE, CRUST_DEEP, CRUST_DEEP * CRUST_STRIPS
    rng, total = random.Random(8), width * height
    h, stain, rough = array("f", bytes(4 * total)), array("f", bytes(4 * total)), array("f", bytes(4 * total))
    for _ in range(1500):  # blisters, most of them tiny
        r = rng.triangular(1.6, 9, 2.4)
        def blister(i, d, k=rng.uniform(.5, 1.2)):
            h[i] += k * r * .55 * (1 - d * d) ** .7
            stain[i] += .10 * k * (1 - d * d) - (.10 * k if d > .8 else 0)
        spot(h, width, height, rng.randrange(width), rng.randrange(height), r * rng.uniform(1, 2.2), r, rng.uniform(-.3, .3), blister)
    for _ in range(170):  # flakes of the top layer that baked darker, or came off and left a pale place
        r, k = rng.triangular(3, 13, 5), rng.choice((.08, .06, -.06, -.09))
        def flake(i, d, k=k, cut_=rng.uniform(.75, .95)):
            if d < cut_: stain[i] += k; h[i] += 2.0 if k > 0 else -1.8
            elif k > 0: stain[i] -= .08
        spot(h, width, height, rng.randrange(width), rng.randrange(height), r * rng.uniform(2.5, 6), r * rng.uniform(.4, .7), rng.uniform(-.12, .12), flake)
    # Every turn has its own seam: how wide it is, how much it slants, and how dark the ridge after it bakes. The tips are the darkest.
    bands = [(rng.uniform(.10, .19), rng.uniform(-.08, .08), rng.uniform(-.03, .03) + .045 * ((k + 1) // 2 if k < 9 else 0), rng.uniform(0, tau)) for k in range(CRUST_STRIPS)]
    stops = hexes("fbeac0 f5d797 eebd6c e2a04a cd8234 ae6424 87471a 5c2d12")
    table = [tuple(int(c) for c in mix(stops[min(6, int(i / 1023 * 7))], stops[min(6, int(i / 1023 * 7)) + 1], i / 1023 * 7 - min(6, int(i / 1023 * 7)))) for i in range(1024)]
    plates = [rng.uniform(-1, 1) for _ in range(997)]
    # Patches as wide as they are high: long thin ones would look like wood.
    makers = [layer(width, height, *a) for a in ((64, 190, 1), (46, 74, 2), (11, 15, 3), (30, 44, 4), (7, 22, 5), (78, 98, 6), (20, 30, 7), (340, 420, 8), (17, 34, 9))]
    def rows():
        for y in range(height):
            strip, q = y // deep, (y % deep + .5) / deep
            wrinkle, lump, blotch, patch, sweep, crackle, butter, fine, sway = (next(m) for m in makers)
            low, high = (-.5, 1.5) if strip in (7, 8) else (-.3, 1.3)
            first, slant, tint, phase = bands[strip]
            ridge = smoothstep(.62, .97, q)
            if strip == 0: q = .30 + .70 * abs(2 * q - 1)
            if strip in (7, 8): q *= .93
            start, out = y * width, bytearray(width * 3)
            hs, st, rs = h[start:start + width], stain[start:start + width], rough[start:start + width]
            colors = []
            for x, (a, l, n, p, sw, c, bu, f, wa) in enumerate(zip(wrinkle, lump, blotch, patch, sweep, crackle, butter, fine, sway)):
                top = .5 + .62 * sin(pi * (low + (high - low) * x / width))
                top = 0 if top < 0 else 1 if top > 1 else top
                place = q + .05 * sw + .04 * wa + slant * (x / width - .5) + .04 * sin(tau * x / width + phase) + .05 * p + .03 * l
                # The part brushed with egg bakes golden. On both sides the pale layers of the dough lie open.
                glaze = smoothstep(first, first + .17, place) if strip != 9 else 0
                bark = 1 - glaze
                step = (q * (15 if strip != 9 else 7) + 1.7 * sw + 1.6 * wa + .8 * l + .3 * a) % 1
                t = .27 + .05 * n + .06 * p + .03 * a + .03 * f + st[x] * .6 + glaze * (.08 + tint + .13 * top + .11 * n + .22 * ridge * top)
                # Thin layers: each ends in a fine ragged line that wanders round the ridge, breaks off and starts again.
                along = q * 9.5 + 1.2 * wa + 1.0 * sw + .42 * p + .34 * l + .18 * a
                whole = int(along + 40)
                leaf_ = along + 40 - whole
                show = glaze * smoothstep(-.10, .35, bu + .35 * n + .10)
                t += show * ((.15 if leaf_ < .055 else -.07 * smoothstep(.40, .055, leaf_)) + .055 * plates[(whole * 31 + strip * 101) % 997])
                t += bark * ((.13 if step < .09 else -.08 * (1 - step) if step < .5 else .05 * step) * (.7 + .5 * p)) - .04 * (1 - top) * bark
                t += .10 * smoothstep(.06, .0, q)
                lift = .7 * a + .9 * l + .45 * f + show * 3.0 * leaf_ + hs[x] * (.6 + .4 * bark) + bark * 5.0 * step
                if -.045 < c < .045 and p + .6 * bu > .22: t += .10; lift -= 1.3  # short cracks
                t = int(1023 * (0 if t < 0 else 1 if t > 1 else t))
                colors.append(table[t])
                hs[x] = lift
                rs[x] = .80 - glaze * (.17 + .24 * max(0, min(1, .5 + 1.2 * bu + .4 * n))) + .06 * f + (.10 * show if leaf_ < .10 else 0)
            for c in range(3): out[c::3] = bytes([v[c] for v in colors])
            h[start:start + width] = hs; rough[start:start + width] = rs
            yield out
    rows_png(folder / "crust.png", width, height, rows())
    jpeg(folder / "crust.png", 70)
    bumps(folder / "crust-bumps.png", width, height, h, .12, .12, 54)
    shine(folder / "crust-shine.png", width, height, rough, 78)


# ---- Fruit -----------------------------------------------------------------------
def fig_skin(folder, width=768, height=384):
    """Dark skin with fine ribs from stem to base, and a dusty bloom that fingers rubbed off. V = 0 is the stem."""
    h, rough = array("f", bytes(4 * width * height)), array("f", bytes(4 * width * height))
    stops = hexes("7f8450 6b5a4a 4d2a45 331733 25102a 1d0c22")
    makers = [layer(width, height, *a) for a in ((58, 3, 1), (150, 5, 2), (12, 6, 3), (40, 26, 4), (300, 200, 5), (7, 4, 6))]
    def rows():
        for y in range(height):
            v, out, line = y / height, bytearray(), y * width
            for x, (rib, thin, patch, rub, grain, wide) in enumerate(zip(*(next(m) for m in makers))):
                r = 1 - abs(rib) * 1.6
                t = clamp(.02 + 1.15 * smoothstep(.02, .42, v) + .10 * patch - .14 * r * (1 - v) + .05 * thin, 0, .999) * 5
                c = mix(stops[int(t)], stops[int(t) + 1], t % 1)
                dust = clamp(.34 + .55 * wide + .35 * rub + .22 * grain) * smoothstep(.10, .4, v) * .46
                pale = .30 * smoothstep(.55, .95, r) * smoothstep(.15, .5, v)
                out += bytes(int(a) for a in mix(mix(c, (104, 62, 84), pale), (136, 130, 156), dust))
                h[line + x] = 1.6 * rib + .9 * thin + .35 * grain
                rough[line + x] = .42 + .75 * dust + .04 * grain
            yield out
    rows_png(folder / "figskin.png", width, height, rows())
    jpeg(folder / "figskin.png", 84)
    bumps(folder / "figskin-bumps.png", width, height, h, .14, .10, 80)
    shine(folder / "figskin-shine.png", width, height, rough)


def fig_uv(p): return (.5 + p[0] / .70, 1 - (p[1] + .02) / .82)


def fig_flesh(folder, ring, size=512, seed=4):
    """The cut face, seen straight on: a white rim, then hundreds of threads that point to the hollow middle, with seeds between."""
    rng, total = random.Random(seed), size * size
    h, rough = array("f", bytes(4 * total)), array("f", [.62]) * total
    heart = (0, .27)
    polar = sorted((atan2(p[1] - heart[1], p[0] - heart[0]), hypot(p[0] - heart[0], p[1] - heart[1])) for p in ring)
    polar = [(polar[-1][0] - tau, polar[-1][1])] + polar + [(polar[0][0] + tau, polar[0][1])]
    reach, k = [], 0
    for i in range(720):
        a = -pi + tau * i / 720
        while polar[k + 1][0] < a: k += 1
        (a0, r0), (a1, r1) = polar[k:k + 2]
        reach.append(lerp(r0, r1, (a - a0) / max(1e-9, a1 - a0)))
    core = [min(r * .985, .292 + .008 * cos(3 * tau * i / 720)) for i, r in enumerate(reach)]  # the red part is round and leaves the neck pale
    def place(a, q):
        r = core[int((a + pi) / tau * 720) % 720] * q
        u, v = fig_uv((heart[0] + r * cos(a), heart[1] + r * sin(a)))
        return u * size, v * size
    color, soft, fine, wave = [None] * total, layer(size, size, 24, 28, 3), layer(size, size, 66, 78, 5), layer(size, size, 13, 13, 7)
    for y in range(size):
        for x, (n1, n2, n3) in enumerate(zip(next(soft), next(fine), next(wave))):
            px, py, n = ((x + .5) / size - .5) * .70 - heart[0], (1 - (y + .5) / size) * .82 - .02 - heart[1], .5 * n1 + .5 * n2
            at = int((atan2(py, px) + pi) / tau * 720) % 720
            far, q = hypot(px, py) / reach[at] + .004 * n3, hypot(px, py) / core[at] + .030 * n3 + .010 * n2
            c = mix((44, 5, 12), (150, 26, 38), smoothstep(.06, .62, q) + .15 * n)
            c = mix(c, (218, 112, 108), smoothstep(.70, .90, q))
            c = mix(c, mix((232, 208, 160), (246, 232, 198), .5 + .5 * n), smoothstep(.86, 1.06, q))
            c = mix(c, (150, 112, 92), smoothstep(.970, .988, far))
            c = mix(c, (52, 24, 44), smoothstep(.988, 1.0, far))
            color[y * size + x] = c
            h[y * size + x] = 4 * smoothstep(.82, .93, q) + .4 * n - 14 * smoothstep(.24, .04, q)
            rough[y * size + x] = .60 + .12 * n if q > .88 else .36
    def dab(x, y, r, tint, up, gloss, cover=1.0):
        for j in range(int(y - r), int(y + r) + 2):
            for i in range(int(x - r), int(x + r) + 2):
                d = hypot(i - x, j - y) / r
                if d < 1 and 0 <= i < size and 0 <= j < size:
                    at = j * size + i
                    color[at] = mix(color[at], tint, cover * min(1, 1.9 * (1 - d)))
                    if up > h[at]: h[at] += (up - h[at]) * (1 - d * d)
                    rough[at] = gloss
    # Thick wavy threads, pale along the top, with dark red between them.
    for n in range(900):
        a, q0 = rng.uniform(-pi, pi), rng.uniform(.30, .89) ** .8
        q0 = min(q0, .89)
        q1, sway, speed, start = max(.10, q0 - rng.uniform(.10, .24)), rng.uniform(.008, .034), rng.uniform(3, 7), rng.uniform(0, tau)
        thick, up = rng.uniform(1.9, 3.5), rng.uniform(3.0, 6.0)
        body, crest = rng.choice(((178, 48, 58), (196, 74, 78), (160, 36, 46))), rng.choice(((236, 178, 160), (226, 148, 136), (240, 196, 176), (214, 116, 112)))
        lean = rng.gauss(0, .10)
        path = [place(a + lean * t / 17 + sway * sin(speed * t / 17 + start) * (1 + t / 17), lerp(q0, q1, t / 17)) for t in (i * 17 / 69 for i in range(70))]
        deep = (q0 + q1) / 2
        body, crest = mix((92, 12, 22), body, smoothstep(.12, .60, deep)), mix((168, 58, 52), crest, smoothstep(.15, .75, deep))
        for i, (x, y) in enumerate(path): dab(x, y, thick * (1 - .25 * i / 69) + 1.2, (74, 8, 18), up * .3, .34, .8)
        for i, (x, y) in enumerate(path): dab(x, y, thick * (1 - .25 * i / 69), body, up * .8, .34)
        for i, (x, y) in enumerate(path): dab(x - .5, y - .6, thick * .55 * (1 - .2 * i / 69), mix(crest, body, .25 * (i < 12)), up, .30, .85)
    for n in range(150):  # seeds, most of them near the middle
        x, y = place(rng.uniform(-pi, pi), .05 + .66 * rng.random() ** .9)
        r, tint = rng.uniform(4.0, 5.8), rng.choice(((206, 138, 66), (222, 166, 92), (236, 194, 124), (190, 108, 52)))
        dab(x, y, r * 1.35, (96, 16, 22), 3.0, .36, .7)
        dab(x, y, r, tint, 8.0, .32)
        dab(x - 1, y - 1, r * .42, (252, 228, 176), 8.6, .26)
    rows_png(folder / "figflesh.png", size, size, (bytearray(max(0, min(255, int(v))) for p in color[y * size:(y + 1) * size] for v in p) for y in range(size)))
    jpeg(folder / "figflesh.png", 88)
    bumps(folder / "figflesh-bumps.png", size, size, h, .075, .075, 84)
    shine(folder / "figflesh-shine.png", size, size, rough)


def berry_skin(folder, width=384, height=192):
    """Nearly black skin under a pale powder that is rubbed off in places. V = 0 is the scar, V = 1 the middle of the crown."""
    rough = array("f", bytes(4 * width * height))
    makers = [layer(width, height, *a) for a in ((5, 4, 1), (14, 9, 2), (46, 30, 3), (190, 96, 4), (30, 5, 5))]
    def rows():
        for y in range(height):
            v, out = (y + .5) / height, bytearray()
            for x, (wide, patch, small, grain, smear) in enumerate(zip(*(next(m) for m in makers))):
                powder = smoothstep(-.50, .42, .55 * wide + .42 * patch + .22 * small + .20 * smear + .62 * (v - .42))
                powder = powder * (.80 + .13 * grain + .10 * small)
                c = mix((26, 28, 42), (38, 33, 52), clamp(.5 + .7 * patch))
                c = mix(c, (116, 128, 154), .74 * powder)
                if v > .80: c = mix(c, (30, 28, 36), smoothstep(.80, .84, v) * .85)
                if v > .90: c = mix(c, (26, 18, 26), smoothstep(.90, .95, v))
                if v < .055: c = mix((150, 118, 82), (92, 66, 54), clamp(v / .055 + .3 * small))
                out += bytes(max(0, min(255, int(a))) for a in c)
                rough[y * width + x] = .36 + .50 * powder if .055 < v < .9 else .85
            yield out
    rows_png(folder / "berry.png", width, height, rows())
    jpeg(folder / "berry.png", 86)
    shine(folder / "berry-shine.png", width, height, rough, 84)


# ---- Petals ------------------------------------------------------------------------
PETALS = ("daisy", "cornflower", "buttercup", "yolk")


def petal_uv(kind, s, t): return ((PETALS.index(kind) + .04 + .92 * clamp(s)) / 4, .02 + .96 * clamp(t))


def petals(folder, tile=192):
    """Four squares side by side. U runs across a petal and V from its root to its tip, with fine grooves along it."""
    width, height = tile * 4, tile
    h = array("f", bytes(4 * width * height))
    tints = [hexes("ecebb4 fbf5e2 fffbf0 fffdf8"), hexes("3c1e70 4634ac 5a5ed0 8f98ea"), hexes("d6b200 f0d214 fbe334 fdee6c"), hexes("8a4a08 c4790c e6a41c f2c244")]
    makers = [layer(width, height, *a) for a in ((56, 3, 1), (150, 5, 2), (20, 8, 3), (300, 120, 4))]
    def rows():
        for y in range(height):
            t, out = y / (height - 1), bytearray()
            for x, (groove, thin, patch, grain) in enumerate(zip(*(next(m) for m in makers))):
                kind, s = x // tile, (x % tile) / tile * 2 - 1
                f = clamp(t * 1.05 + .06 * patch, 0, .999) * 3
                c = mix(tints[kind][int(f)], tints[kind][int(f) + 1], f % 1)
                k = 1 - (.055, .20, .06, .10)[kind] * max(0, -groove) - .05 * abs(thin) - .06 * smoothstep(.8, 1, abs(s)) + .02 * grain
                out += bytes(max(0, min(255, int(v * k))) for v in c)
                h[y * width + x] = 1.7 * groove + .6 * thin + .25 * grain
            yield out
    rows_png(folder / "petals.png", width, height, rows())
    jpeg(folder / "petals.png", 88)
    bumps(folder / "petals-bumps.png", width, height, h, .16, .10, 84)


def worn(path, size, seed, base, lines, spots):
    """Roughness for a glaze that is used every day: thin scratches and dull places."""
    rng, rough = random.Random(seed), array("f", bytes(4 * size * size))
    clouds = layer(size, size, 7, 7, seed)
    fine = layer(size, size, 60, 60, seed + 1)
    for y in range(size): rough[y * size:(y + 1) * size] = array("f", [base + .07 * a + .025 * b for a, b in zip(next(clouds), next(fine))])
    for _ in range(spots):
        def rub(i, d, k=rng.uniform(.08, .24)): rough[i] += k * (1 - d * d)
        r = rng.uniform(5, 38) * size / 640
        spot(rough, size, size, rng.randrange(size), rng.randrange(size), r * 1.6, r, rng.uniform(0, pi), rub)
    for _ in range(lines):
        x, y, a, k, bend = rng.randrange(size), rng.randrange(size), rng.uniform(0, tau), rng.uniform(.10, .32), rng.gauss(0, .004)
        for i in range(rng.randrange(20, 190) * size // 640):
            a += bend; x += cos(a); y += sin(a)
            rough[int(y) % size * size + int(x) % size] += k
    shine(path, size, size, rough, 82)


# ---- Linen -----------------------------------------------------------------
# A sheet of 88 by 64 points, solved as cloth: gathered, dropped on the table and pressed flat under the plate.
LINEN_ACROSS, LINEN_DOWN, LINEN_STEP = 88, 64, .064


def linen_points(soften=2):
    """The cloth, with its folds softened a little."""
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
    points = [(x, .012 + (y - .012) * down(k), z) for k, (x, y, z) in enumerate(zip(*axes))]
    for _ in range(soften):
        old = points
        for j in range(1, LINEN_DOWN - 1):
            for i in range(1, LINEN_ACROSS - 1):
                k = j * LINEN_ACROSS + i
                around = [old[q] for q in (k - 1, k + 1, k - LINEN_ACROSS, k + LINEN_ACROSS)]
                points[k] = mix(old[k], mul((sum(p[0] for p in around), sum(p[1] for p in around), sum(p[2] for p in around)), .25), .5)
        points = list(points)
    return points


def rest_height(points, x, z, radius):
    """The highest cloth under something round that stands at x, z, or the table."""
    return max((p[1] for p in points if hypot(p[0] - x, p[2] - z) < radius), default=0.0)


def press(points, x, z, radius, height=.018):
    """Smooth the cloth down where something heavy stands."""
    for k, p in enumerate(points):
        top = height + 1.1 * max(0.0, hypot(p[0] - x, p[2] - z) - radius)
        if p[1] > top: points[k] = (p[0], top, p[2])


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


def loose_threads(points, seed=9):
    """Threads that came out of the hem on the left, and a few along the front."""
    rng, m, n = random.Random(seed), Sheet(), LINEN_ACROSS
    starts = [(points[j * n], points[j * n + 1]) for j in range(24, LINEN_DOWN) for _ in range(rng.choice((0, 0, 1, 1)))]
    starts += [(points[(LINEN_DOWN - 1) * n + i], points[(LINEN_DOWN - 2) * n + i]) for i in range(0, n - 18) if rng.random() < .15]
    for a, b in starts:
        out = unit((a[0] - b[0], 0, a[2] - b[2]))
        p, turn = add(a, (rng.uniform(-.03, .03) * out[2], .004, rng.uniform(-.03, .03) * out[0])), rng.gauss(0, .5)
        long, path = rng.choice((.04, .06, .08, .11, .22)) * rng.uniform(.7, 1.3), [mix(a, b, .2)]
        for i in range(4):
            path.append(p)
            turn += rng.gauss(0, .5)
            p = add(p, (long / 4 * (out[0] * cos(turn) - out[2] * sin(turn)), 0, long / 4 * (out[0] * sin(turn) + out[2] * cos(turn))))
            p = (p[0], max(.008, p[1] * .7), p[2])
        pipe(path, lambda t: .0045 * (1 - .4 * t), 3, lambda t, k: (.05 + .1 * t, .05 + .03 * k), into=m)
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
        k = .50 + .50 * h + .035 * t
        return (240 * k, 231 * k, 214 * k)
    def normal(x, y):
        dx = table[y][(x + 1) % size][0] - table[y][x - 1][0]
        dy = table[(y + 1) % size][x][0] - table[y - 1][x][0]
        nx, ny, nz = unit((-dx * 1.3, -dy * 1.3, 1))
        return (127.5 + 127.5 * nx, 127.5 + 127.5 * ny, 127.5 + 127.5 * nz)
    png(folder / "weave.png", size, size, color)
    png(folder / "weave-bumps.png", size, size, normal)


# ---- Croissant ---------------------------------------------------------------
def croissant(seed=3):
    """Rolled dough: the middle turn lies on top and every next turn slips out from under it toward the tips.
    Below each lip, thin sheets of baked dough stick out a little further each, with ragged edges."""
    rng, m = random.Random(seed), Sheet()
    turn = .93
    def center(s):
        a = 1.28 * s + .22 * s ** 3  # a crescent, its tips curl in
        return (turn * sin(a), 0, turn * (1 - cos(a)) * .85), unit((cos(a), 0, sin(a) * .85))
    def body(s, a):
        return (.026 + .365 * max(0.0, 1 - abs(s) ** 1.45) ** 1.12) * (1 + .055 * noise(s * 3.1, cos(a) * 1.1, sin(a) * 1.1 + 5))
    def place(s, a, r):
        c, d = center(s)
        x, y = cos(a) * r * 1.08, sin(a) * r * .94
        floor_ = -.27 * (r / .4) ** .5
        if y < floor_: y = floor_ + (y - floor_) * .12
        return add(c, add(mul(cross(d, (0, 1, 0)), x), (0, y, 0)))
    edges = [.17, .40, .60, .77, 1.0]
    sizes = {(way, e): e + d for way, row in ((-1, (.045, .070, .00, .030, 0)), (1, (-.04, -.040, .050, .00, 0))) for e, d in zip(edges, row)}
    around = 36
    lips = {(way, e): (way * rng.uniform(.045, .115), rng.uniform(1.2, 2.5), rng.uniform(0, 90)) for way in (-1, 1) for e in edges}
    puffs = {(k, side): rng.uniform(.80, 1.2) for k in range(5) for side in (-1, 1)}
    puffs[0, 1] = puffs[0, -1]
    def edge(e, a, way):
        lean, phase, mark = lips[way, e]
        return sizes[way, e] + (lean * cos(a - phase) + .020 * noise(a * 2.2, mark, 1.7) + .009 * noise(a * 7, mark, 5)) * (1 - .55 * e)
    def lift(k, side, q, a):
        """How high the turn stands over the roll: it rises from its seam and ends in a step."""
        up = .062 * puffs[k, side] * (1 - .20 * k / 4) * (1 + .22 * noise(a * 1.3, k * 5 + side, 3))
        if k == 0: return up * (1 - .22 * (1 - q) ** 2) - .010 * smoothstep(.86, 1, q)
        up = -.040 * (1 - smoothstep(0, .3, q)) + up * smoothstep(-.05, .72, q) - .010 * smoothstep(.86, 1, q)
        return up * (1 - .95 * smoothstep(.45, .97, q)) if k == 4 else up
    def band(k, side):
        """k = 0 is the middle turn, which has a lip on both sides."""
        low, high = (-.30 * pi, 1.30 * pi) if k < 4 else (-.5 * pi, 1.5 * pi)
        strip, tag = 0 if k == 0 else 2 * k - (side < 0), k * 3 + side + 20
        if k == 0: steps = [(w, q, u) for w, half in ((-1, (1, .92, .78, .58, .34, .14)), (1, (.14, .34, .58, .78, .92, 1))) for q in half for u in ([1, 0] if q == 1 and w < 0 else [0, 1] if q == 1 else [0])]
        elif k < 4: steps = [(side, q, u) for q, u in ((0, 0), (.18, 0), (.32, 0), (.46, 0), (.60, 0), (.73, 0), (.84, 0), (.93, 0), (1, 0), (1, 1))]
        else: steps = [(side, q, 0) for q in (0, .18, .32, .46, .60, .73, .84, .93, .98)]
        rows, vs = [], []
        for way, q, under in steps:
            row = []
            for j in range(around + 1):
                a = lerp(low, high, j / around)
                if k == 0: s = way * edge(edges[0], a, way) * q
                else:
                    inner = edge(edges[k - 1], a, side) - .07
                    outer = edge(edges[k], a, side) if k < 4 else 1.0
                    s = side * lerp(inner, outer, q)
                r = body(s, a) + lift(k, way, q, a)
                r += noise(s * 9, a * 1.7, tag) * .006 + noise(s * 6, a * 3.4, tag + 9) * .009 - .026 * under
                row.append(place(s - way * .022 * under, a, r))
            rows.append(row)
            v = (.5 + .5 * way * q) if k == 0 else q
            vs.append(clamp(v + (.0 if not under else (-.03 if v > .5 else .03))))
        if k == 4:
            tip = mul((sum(p[0] for p in rows[-1]), sum(p[1] for p in rows[-1]), sum(p[2] for p in rows[-1])), 1 / (around + 1))
            back = rows[-3]
            tip = add(tip, mul(unit(sub(tip, mul((sum(p[0] for p in back), sum(p[1] for p in back), sum(p[2] for p in back)), 1 / (around + 1)))), .045))
            rows += [[mix(p, tip, .45) for p in rows[-1]], [tip] * (around + 1)]
            vs += [.99, 1.0]
        m.rows(rows, lambda i, j, p: crust_uv(strip, j / around, vs[i]), flip=(side > 0 if k else True))
    for k in range(4, 0, -1):
        for side in (-1, 1): band(k, side)
    band(0, 1)
    # The layers of the dough, seen from the side at every lip.
    for way, e in list(lips):
        if e == 1.0: continue
        k, mark = edges.index(e), lips[way, e][2]
        low, high, n, thick = -.10 * pi, 1.10 * pi, 28, .0062 * (1 - .25 * k / 4)
        for i in range(4):
            offset, rows = rng.random(), []
            for q in (0, .6, 1):
                row = []
                for j in range(n + 1):
                    a = lerp(low, high, j / n)
                    out = .010 * (i + 1) * (1 + .75 * noise(a * 2.6, mark, i * 7)) + .012 * noise(a * 8.5, mark, i * 5 + 2) + .006 * rng.uniform(-1, 1) * (q == 1)
                    s = way * (edge(e, a, way) + lerp(-.035, out, q) * (1 - .30 * e))
                    top = body(s, a) + lift(k, way, 1, a) - thick * (i + .7)
                    curl = .010 * max(0.0, noise(a * 3.4, mark, i * 11 + 4) - .1) * (q == 1) - .003 * q
                    row.append(place(s, a, top + curl))
                rows.append(row)
            m.rows(rows, lambda r, j, p: crust_uv(9, (offset + .55 * j / n) % 1 if (offset + .55) < 1 else offset * .45 + .55 * j / n, (.04, .5, .97)[r]), flip=way > 0)
    # A few larger flakes that came loose on top.
    for way, e, a0, wide, long, up in ((1, .17, 1.30, .30, .085, .016), (-1, .17, 1.05, .22, .070, .012), (1, .40, 1.75, .26, .080, .014), (-1, .40, 1.45, .34, .075, .015), (1, .60, 1.2, .30, .06, .012), (-1, .60, 1.9, .3, .06, .010),
                                       (1, .17, .75, .20, .060, .030), (-1, .17, 1.62, .18, .055, .026), (1, .40, 1.15, .17, .050, .028), (-1, .40, .95, .20, .060, .030), (1, .60, 1.7, .22, .045, .022),
                                       (1, .17, 1.05, .16, .050, .040), (-1, .17, 1.38, .13, .045, .036), (1, .40, 1.42, .14, .045, .038), (-1, .40, 1.20, .15, .050, .040), (1, .60, 1.42, .13, .040, .030), (-1, .60, 1.35, .14, .040, .032)):
        k, rows = edges.index(e), []
        for q in (0, .35, .7, 1):
            row = []
            for j in range(8):
                u = j / 7 * 2 - 1
                a = a0 + u * wide * .62 * (1 - .25 * q + .12 * noise(q * 5, u * 3, a0))
                s = way * (edge(e, a, way) - .06 + long * (1 - q) * -1 + .012 * noise(j * 1.9, a0, q * 3))
                span = 1 - long / max(.1, e - (edges[k - 1] if k else 0)) * (1 - q)
                row.append(place(s, a, body(s, a) + lift(k, way, clamp(span - .2), a) + .004 + up * q ** 2 * (1 - .6 * u * u) - .006 * (abs(u) > .8)))
            rows.append(row)
        m.rows(rows, lambda i, j, p: crust_uv(2, .30 + .03 * j + a0 * .1, .60 + .10 * i), flip=way > 0)
    drop = min(p[1] for p in m.points)
    m.points = [(x, y - drop, z) for x, y, z in m.points]
    return m


def flakes(places, seed=5):
    """Thin curled crumbs of crust, at (x, y, z, size)."""
    rng, m = random.Random(seed), Sheet()
    for x, y, z, size in places:
        w, d, bend = size * rng.uniform(.6, 1.2), size * rng.uniform(.35, .8), rng.uniform(.2, .9)
        turn, tilt = rng.uniform(0, 360), rng.uniform(-18, 18)
        a, b = (3, 2) if size > .03 else (2, 1)
        u0, v0 = rng.uniform(0, .9), rng.uniform(.1, .7)
        rows = [[rotate(((j / a - .5) * w * rng.uniform(.65, 1.2), size * bend * ((j / a - .5) ** 2) * 1.5 + size * rng.uniform(.04, .14), (i / b - .5) * d * rng.uniform(.6, 1.2)), (tilt, turn, tilt * .5)) for j in range(a + 1)] for i in range(b + 1)]
        low = min(p[1] for r in rows for p in r)
        rows = [[(p[0] + x, p[1] - low + y + .002, p[2] + z) for p in r] for r in rows]
        m.rows(rows, lambda i, j, p: crust_uv(9, u0 + size * .8 * j, v0 + .12 * i))
    return m


# ---- Fruit -------------------------------------------------------------------
FIG = [(0, 0), (.06, .004), (.13, .02), (.22, .08), (.285, .18), (.30, .28), (.275, .385), (.215, .475), (.14, .55), (.085, .61), (.062, .66), (.052, .72), (.046, .765), (0, .772)]


def fig_radius(a, r, y, seed=0):
    rib = .030 * cos(a * 14 + 2.2 * noise(a * 2, y * 2, seed)) * smoothstep(.02, .2, y) * smoothstep(.8, .35, y) * r / .3
    return r * (1 + .07 * noise(cos(a) * 1.3, sin(a) * 1.3, y * 2 + seed)) + rib * .30


def skin_uv(turn, y): return (turn, .99 - .98 * clamp(y / .772))


def fig():
    return turned(FIG, 40, lambda i, j, p: skin_uv(j / 40, p[1]), lambda a, r, y, i: (fig_radius(a, r, y), y))


def half_fig(seed=1):
    """Cut from stem to base. The cut lies in the plane z = 0 and faces +Z. Slot 0 is skin, slot 1 is wet flesh."""
    m, sides = Sheet(), 30
    rows = []
    for r, y in FIG:
        rows.append([(fig_radius(pi * j / sides + pi, r, y, seed) * cos(pi * j / sides + pi) if r else 0, y,
                      fig_radius(pi * j / sides + pi, r, y, seed) * sin(pi * j / sides + pi) if r else 0) for j in range(sides + 1)])
    m.rows(rows, lambda i, j, p: skin_uv(.5 * j / sides, p[1]), flip=True)
    outline = [r[0] for r in rows] + [r[-1] for r in reversed(rows)][1:-1]
    # Even steps round the outline.
    outline = [p for k, p in enumerate(outline) if k == 0 or length(sub(p, outline[k - 1])) > 1e-6]
    total = [0]
    for a, b in zip(outline, outline[1:] + outline[:1]): total.append(total[-1] + length(sub(a, b)))
    n, ring = 60, []
    for k in range(n):
        want, i = total[-1] * k / n, 0
        while total[i + 1] < want: i += 1
        ring.append(mix(outline[i], outline[(i + 1) % len(outline)], (want - total[i]) / (total[i + 1] - total[i])))
    m.ring = ring
    heart, levels, cut = (0, .27, 0), [1, .985, .95, .90, .83, .72, .58, .43, .28, .14, 0], []
    for i, q in enumerate(levels):
        row = []
        for k, p in enumerate(ring):
            wet = smoothstep(.93, .76, q)
            z = .009 * smoothstep(1, .95, q) - .010 * smoothstep(.93, .84, q) + wet * (.016 * smoothstep(.45, .75, q) + .007 * noise(k * .8, i * 1.25, seed + 3)) - .085 * smoothstep(.40, 0, q)
            row.append(add(mix(heart, p, q), (0, 0, z)))
        cut.append([row[0]] * n if q == 0 else row)
    m.rows(cut, lambda i, j, p: fig_uv(p), True, 1, flip=True)
    return m


def blueberry():
    """A squashed ball with a five-pointed crown round a dark hollow, and the scar of its stem below."""
    r, sides = .078, 20
    profile = [(0, -r * .795), (r * .13, -r * .805), (r * .20, -r * .825)] + [(r * sin(pi * i / 11), -r * .84 * cos(pi * i / 11)) for i in range(1, 9)]
    top = r * .84 * cos(pi * 2.3 / 11)
    profile += [(r * .56, top + .002), (r * .53, top + .010), (r * .52, top + .019), (r * .47, top + .008), (r * .41, top - .010), (r * .18, top - .016), (0, top - .013)]
    point = lambda a: 1 - 2 * abs((5 * a / tau) % 1 - .5) * 2 + 0.0
    def wobble(a, q, y, i):
        if i == 13: return q * (1.04 + .16 * point(a) + .07 * cos(2 * a)), y + .011 * point(a) + .004 * cos(3 * a)
        if i in (12, 14): return q * (1 + .10 * point(a)), y + .003 * point(a)
        return q * (1 + .03 * cos(2 * a + 1) * (y > -.06)), y
    n = len(profile) - 1
    vs = [0, .03, .06] + [.06 + .74 * i / 8 for i in range(1, 9)] + [.82, .85, .88, .92, .95, .98, 1]
    return turned(profile, sides, lambda i, j, p: (j / sides, .01 + .98 * vs[i]), wobble)


# ---- Pottery, glass ------------------------------------------------------------
def pot_wobble(amount, seed):
    def f(a, r, y, i):
        k = 1 + amount * noise(cos(a) * .9 + seed, sin(a) * .9, y * .8) + amount * .25 * noise(cos(a) * 3, sin(a) * 3 + seed, y * 9)
        return r * k, y + amount * .28 * noise(cos(a) * .7 + 7, sin(a) * .7, seed) * smoothstep(0, .2, y)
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
        t = x / width - .70 + .006 * cloud
        sip = smoothstep(.075, .045, abs(t)) * smoothstep(.030 + .012 * streak, .012, v)
        c = mix(c, (96, 56, 30), .45 * sip)
        return mix(c, (64, 48, 40), specks.get((x, y), 0) * .7)
    png(path, width, height, pixel)


def butter_maps(folder, size=256):
    """Cold butter, freshly cut: creamy, a little mottled, with the faint marks of the knife. Color and relief."""
    rng, h = random.Random(12), array("f", bytes(4 * size * size))
    wavy, soft, fine = layer(size, size, 5, 4, 1), layer(size, size, 9, 9, 2), layer(size, size, 70, 70, 3)
    marks = [(rng.randrange(size), rng.uniform(1.2, 3.5), rng.uniform(.4, 1.3) * rng.choice((-1, 1))) for _ in range(26)]
    line = [sum(up * max(0.0, 1 - abs((x - at + size / 2) % size - size / 2) / wide) for at, wide, up in marks) for x in range(size)]
    def rows():
        for y in range(size):
            out = bytearray()
            for x, (w, s, f) in enumerate(zip(next(wavy), next(soft), next(fine))):
                mark = line[int(x + 9 * w + 16 * (y / size - .5) ** 2 * 4) % size] * clamp(.55 + .8 * s)
                h[y * size + x] = 2.0 * mark + 1.6 * s + .22 * f
                out += bytes(int(clamp(c, 0, 255)) for c in mix((246, 212, 142), (255, 233, 180), clamp(.5 + .32 * s + .10 * w + .20 * mark + .05 * f)))
            yield out
    rows_png(folder / "butter.png", size, size, rows())
    jpeg(folder / "butter.png", 82)
    bumps(folder / "butter-bumps.png", size, size, h, .10, .10, 80)


def butter():
    """A block with soft edges, two pats sliced off it that lean on each other, and what the knife left on the dish."""
    m = Sheet()
    def cut(size, at, rot, soft, seed):
        half, ids = [s / 2 for s in size], {}
        def point(p):
            key = tuple(round(c, 5) for c in p)
            if key not in ids:
                inner = [clamp(c, soft - s, s - soft) for c, s in zip(p, half)]
                out = add(inner, mul(unit(sub(p, inner)), soft))
                out = tuple(c + .005 * noise(p[k] * 5, p[k - 1] * 6 + k, seed) for k, c in enumerate(out))
                ids[key] = m.point(add(rotate(out, rot), at))
            return ids[key]
        for c in range(3):
            u, v = (c + 1) % 3, (c + 2) % 3
            ts = [[-half[k], soft - half[k], -.05 * half[k], half[k] - soft, half[k]] for k in (u, v)]
            for g in (-1, 1):
                for i in range(4):
                    for j in range(4):
                        ring = []
                        for a, b in ((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1))[::g]:
                            p = [0, 0, 0]
                            p[c], p[u], p[v] = g * half[c], ts[0][a], ts[1][b]
                            across, along = (p[2], p[1]) if c == 0 else (p[0], p[2]) if c == 1 else (p[0], p[1])  # knife marks run up the sides
                            ring.append((point(p), (.5 + across / .5 + seed * .13, .5 - along / .5)))
                        m.poly([k for k, _ in ring], [w for _, w in ring])
    cut((.40, .215, .25), (-.07, .1075, -.02), (0, 0, 0), .024, 1)
    cut((.050, .205, .245), (.205, .101, -.015), (0, 3, 17), .014, 2)
    cut((.050, .200, .240), (.285, .090, .000), (0, -5, 32), .014, 3)
    smear = [[(-.02 + .24 * a + .05 * b * b + .012 * noise(a * 5, b * 3), .004 + .020 * (1 - b * b) * (1 - abs(2 * a - 1) ** 3) * (1 + .5 * noise(a * 7, b * 5, 2)) - .006 * (abs(b) == 1), .19 + .035 * a + .042 * b * (1 - .55 * a) + .010 * noise(a * 6, b, 4)) for a in (i / 7 for i in range(8))] for b in (-1, -.5, 0, .5, 1)]
    m.rows(smear, lambda i, j, p: (j / 7, i / 16), flip=True)
    return m


def sheer_linen(path, seed, width=360, height=150):
    """Thin linen before a bright garden. U = 1 is the open edge. No two folds have the same width or depth; where one laps over
    the next, the cloth is double, darker and denser. Fine uneven threads run both ways."""
    rng = random.Random(seed)
    ends, depth = [0.0], []
    while ends[-1] < 1:
        ends.append(ends[-1] + rng.choice((.05, .08, .11, .17)) * rng.uniform(.85, 1.2)); depth.append(rng.choice((.35, .6, 1.0)) * rng.uniform(.8, 1.1))
    up, over = [rng.gauss(0, 1) for _ in range(width)], [rng.gauss(0, 1) for _ in range(height)]
    def pixel(x, y):
        u, v = (x + .5) / width, (y + .5) / height
        w = clamp(u + .030 * noise(v * 2.6, u * 4, seed) + .030 * (v - .5) * sin(u * 13 + seed), 0, .9999)
        k = next(i for i, e in enumerate(ends[1:]) if w < e)
        s, d = (w - ends[k]) / (ends[k + 1] - ends[k]), depth[k]
        hump = sin(pi * clamp(s) ** .70) ** 1.1
        lap = d * smoothstep(0, .07, s) * smoothstep(.46, .06, s)  # a quick start and a slow end
        hem = smoothstep(.955, .962, u + .004 * noise(v * 6, 2, seed))
        thread = .011 * up[x] + .005 * over[y]
        light = 1 - .50 * d * (1 - hump) - .30 * lap - .10 * hem + thread
        cover = (.27 + .20 * d * (1 - hump) + .30 * lap + .10 * hem + .8 * thread) * smoothstep(1.0, .955, u)
        return (252 * light, 244 * light, 226 * light, int(255 * clamp(cover, 0, .86)) & ~1)
    png(path, width, height, pixel)


def vase_glass(tint, glints, width=384, height=256):
    """The vase and its water as one picture: the cool green edge, the thick foot and the water line in `tint`,
    the light that they catch in `glints`. U runs round, with .75 toward the camera. V is the height, 1.24 at the lip."""
    line = lambda y, at, wide: exp(-((y - at) / wide) ** 2)
    wavy = [noise(cos(tau * x / width) * 4, sin(tau * x / width) * 4, 6) for x in range(width)]
    def place(x, y): return ((x + .5) / width - .75 + .5) % 1 - .5, (y + .5) / height * 1.24
    def light(x, y):
        a, h = place(x, y)
        wall = smoothstep(.15, .20, h) * smoothstep(1.18, 1.13, h)
        front = .72 + .28 * cos(tau * (a + .10))  # brighter where the window is
        side = (.62 * line(abs(a), .226, .007) + .22 * line(abs(a), .205, .016)) * smoothstep(.02, .06, h) * smoothstep(1.24, 1.20, h)
        # The window in the glass: two bright panes with a bar between, on the left, and a thin one on the right.
        pane = smoothstep(-.186, -.180, a) * smoothstep(-.118, -.124, a) * (1 - .85 * line(a, -.150, .004)) * (1 - .85 * line(h, .60, .014)) * smoothstep(.24, .30, h) * smoothstep(1.10, 1.02, h)
        thin = smoothstep(.150, .156, a) * smoothstep(.176, .170, a) * wall
        rim = (.95 * line(h, 1.228, .015) + .30 * line(h, 1.186, .006)) * front
        water = (.85 * line(h, .846, .010) + .25 * line(h, .806, .006)) * front
        foot = (.80 * line(h, .118, .009) + .62 * line(h, .024, .012) + .30 * smoothstep(.02, .04, h) * smoothstep(.11, .08, h) * smoothstep(.15, .5, wavy[x])) * front
        return clamp(.46 * pane + .34 * thin + side + rim + water + foot)
    def glow(x, y):
        k, h = light(x, y), place(x, y)[1]
        cool = .035 if h < .85 else .015  # water and glass are never quite colorless
        return (255 * clamp(k + .5 * cool), 255 * clamp(.99 * k + cool), 255 * clamp(.94 * k + .85 * cool))
    def body(x, y):
        a, h = place(x, y)
        k = .07 + (.09 if h < .85 else 0) + .60 * line(abs(a), .246, .022) + .36 * smoothstep(.13, .10, h) + .45 * line(h, .826, .010) + .45 * line(h, 1.205, .010) + .30 * line(h, .098, .008)
        return (104, 146, 126, 255 * clamp(max(k, 1.1 * light(x, y)), 0, .94))  # a glint fades with the glass, so the glass is denser there
    png(tint, width, height, body)
    png(glints, width, height, glow)


def vase_light(path, width=128, height=64):
    """What the low sun leaves on the table behind a vase of water: a soft shadow with a bright heart. U = 0 is at the foot."""
    def pixel(x, y):
        u, v = (x + .5) / width, (y + .5) / height * 2 - 1
        w = .40 + .10 * u
        shade = smoothstep(w + .22, w - .10, abs(v)) * smoothstep(0, .06, u) * smoothstep(1, .35, u)
        heart = exp(-(v / .26) ** 2) * smoothstep(.0, .30, u) * smoothstep(.85, .35, u)
        edge = .5 * exp(-((abs(v) - w * .82) / .05) ** 2) * smoothstep(.05, .2, u) * smoothstep(.7, .3, u)
        k = clamp(heart + .25 * edge)
        return mix((34, 22, 14), (255, 226, 170), k) + (255 * clamp(.42 * shade * (1 - k) + .26 * k),)
    png(path, width, height, pixel)


def behind_jar(p, x, z, eye=(.3, 4.3, 14)):
    """Does the camera see this point of the cloth only through the honey?"""
    t = [(at - e) / (q - e) for at, q, e in ((z, p[2], eye[2]),)][0]
    side, high = eye[0] + (p[0] - eye[0]) * t - x, eye[1] + (p[1] - eye[1]) * t
    return p[2] < z + .47 and abs(side) < .43 and high < .56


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
    """White, with a few thin threads in the opacity that drift apart, curl and fade as they rise."""
    rng, h = random.Random(4), array("f", bytes(4 * width * height))
    for n in range(9):
        x, side, speed, start = .5 + rng.uniform(-.10, .10), rng.uniform(-.12, .12), rng.uniform(7, 13), rng.uniform(0, tau)
        curl, power, top, thin = rng.uniform(.06, .13), rng.uniform(.4, 1.0), rng.uniform(.55, 1.0), rng.uniform(.7, 1.3)
        for i in range(700):
            t = i / 699 * top
            wave = curl * smoothstep(-.05, .30, t) * (sin(speed * t + start) + .45 * sin(2.3 * speed * t + 2 * start))
            cx = (x + side * t * 2 + wave) * width
            cy = (1 - t - .025 * sin(2 * speed * t + start) * t * 3) * height
            wide = thin * (4.5 + 20 * t)
            k = power * smoothstep(0, .06, t) * smoothstep(top * .8, top * .12, t) * (.6 + .4 * sin(9 * t + start * 3)) * .055 * (5 / wide) ** .5
            for yy in range(max(0, int(cy - wide * 1.6)), min(height, int(cy + wide * 1.6) + 1)):
                for xx in range(max(0, int(cx - wide * 2.4)), min(width, int(cx + wide * 2.4) + 1)):
                    d = (xx - cx) / wide * (1.5 if xx < cx else .8)  # sharp on one side, soft on the other
                    h[yy * width + xx] += k * exp(-d * d - ((yy - cy) / wide) ** 2)
    def pixel(x, y): return (255, 250, 242, 255 * (1 - exp(-h[y * width + x])) * .42 * smoothstep(0, .12, min(x, width - 1 - x) / width))
    png(path, width, height, pixel)


# ---- Flowers -------------------------------------------------------------------
def petal(m, kind, long, wide, turn, lift, curl, steps=5, across=3, root=.02, notch=0.0, cup=.0, seed=0):
    """One petal that points away from the middle. lift is the start angle in degrees, curl bends it over its length."""
    rng, rows = random.Random(seed), []
    a, y, r = lift * pi / 180, 0.0, root
    teeth = [(notch * long * rng.uniform(.5, 1.2) if abs(j - across / 2) % 2 > .9 else -notch * long * rng.uniform(0, .3)) for j in range(across + 1)]
    twist = rng.uniform(-.25, .25)
    for i in range(steps + 1):
        t = i / steps
        w = wide * sin(pi * clamp(.10 + .82 * t ** .85)) ** .75 * (1 if i < steps else .62)
        line = []
        for j in range(across + 1):
            s = j / across * 2 - 1
            reach = r - (teeth[j] if i == steps else 0) - .10 * wide * s * s * t
            groove = .035 * wide * (1 if j % 2 else -1) * sin(pi * min(1, t * 1.2))
            line.append(rotate((reach, y + cup * wide * s * s + twist * w * s * t + groove + .05 * wide * noise(seed * 3.1 + j, t * 3), s * w / 2), (0, turn, 0)))
        rows.append(line)
        a += curl * pi / 180 / steps
        r += cos(a) * long / steps
        y += sin(a) * long / steps
    m.rows(rows, lambda i, j, p: petal_uv(kind, j / across, i / steps))


def daisy(seed=1, petals=17, droop=-28):
    rng, m = random.Random(seed), Sheet()
    for k in range(petals):
        petal(m, "daisy", .235 * rng.uniform(.88, 1.08), .072, 360 * k / petals + rng.uniform(-5, 5), rng.uniform(8, 24), droop + rng.uniform(-18, 14), 4, 3, .055, notch=.035, cup=.16, seed=k)
    dome = [(0, -.035), (.05, -.025), (.078, .005), (.075, .032), (.058, .052), (.034, .064), (0, .066)]
    turned(dome, 14, lambda i, j, p: petal_uv("yolk", j / 14, .15 + .12 * i + .16 * ((i + j) % 2)), lambda a, r, y, i: (r * (1 + .05 * cos(7 * a + i * 2)), y), into=m)
    return m


def cornflower(seed=2):
    rng, m = random.Random(seed), Sheet()
    for k in range(10):
        petal(m, "cornflower", .20 * rng.uniform(.85, 1.12), .125, 36 * k + rng.uniform(-6, 6), rng.uniform(28, 48), rng.uniform(-24, 6), 4, 6, .02, notch=.34, cup=-.24, seed=k + 40)
    for k in range(9):
        petal(m, "cornflower", .11 * rng.uniform(.8, 1.1), .035, 40 * k + 13, rng.uniform(55, 80), -20, 3, 1, .01, seed=k)
    cup = [(0, -.15), (.035, -.14), (.052, -.10), (.045, -.045), (.028, .0), (0, .01)]
    turned(cup, 9, lambda i, j, p: tone("leaf", .30 + .25 * ((i + j) % 2)), into=m, slot=1)
    return m


def buttercup(seed=3):
    rng, m = random.Random(seed), Sheet()
    for k in range(5): petal(m, "buttercup", .15, .145, 72 * k + rng.uniform(-6, 6), 22, 50, 4, 3, .012, cup=.20, seed=k)
    turned([(0, -.02), (.03, 0), (.034, .025), (.02, .045), (0, .048)], 9, lambda i, j, p: petal_uv("buttercup", j / 9, .05 + .3 * ((i + j) % 2)), into=m)
    return m


def lace(seed=4):
    """Queen Anne's lace: a flat head of tiny white flowers on thin rays."""
    rng, m = random.Random(seed), Sheet()
    heads = [(0, 0)] + [(.13, tau * k / 6 + .3) for k in range(6)] + [(.25, tau * k / 11) for k in range(11)]
    for r, a in heads:
        top = (r * cos(a), .22 - .35 * r * r + rng.uniform(-.01, .01), r * sin(a))
        pipe([(0, 0, 0), add(mul(top, .55), (0, .02 - .06 * r, 0)), top], lambda t: .005, 3, lambda t, k: petal_uv("daisy", .5, .02), into=m)
        for _ in range(6):
            d, b, size = .062 * sqrt(rng.random()), rng.uniform(0, tau), rng.uniform(.018, .027)
            c = add(top, (d * cos(b), .012 - d * .25 + rng.uniform(0, .01), d * sin(b)))
            tilt, turn = rng.uniform(-28, 28), rng.uniform(0, 360)
            ring = [add(c, rotate((size * (1 if k % 2 else .72) * cos(tau * k / 8), .004 * (k % 2), -size * (1 if k % 2 else .72) * sin(tau * k / 8)), (tilt, turn, tilt))) for k in range(8)]
            ids = [m.point(p) for p in ring]
            m.poly(ids, [petal_uv("daisy", .5 + .4 * cos(k), .5 + .4 * (k % 2)) for k in range(8)], 0, False)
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
