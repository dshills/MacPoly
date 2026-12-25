"""Turtle, corals, fish, water pictures for the turtle reef scene. Standard library only.

One unit is one metre. The turtle is modelled facing +X, up +Y, its right side at +Z, and then turned with pose().
"""
from kit import *
from kit import _hash
from math import asin
from array import array
from base64 import b64encode
from pathlib import Path
import hashlib, inspect, json, multiprocessing, struct, subprocess, sys, tempfile, uuid, zlib


# ---- Small tools ---------------------------------------------------------
SUN = unit((.40, .84, -.36))          # from the scene toward the sun
TILE = 1.25                           # metres that one light pattern covers
def pack(code, values): return b64encode(array(code, values).tobytes()).decode("ascii")
def bell(x, w=1.0): return exp(-(x / w) ** 2)
def sunplace(p): return ((p[0] - p[1] * SUN[0] / SUN[1]) / TILE, (p[2] - p[1] * SUN[2] / SUN[1]) / TILE)


class Shape:
    """A smooth mesh. Every point has a linear color with alpha, and a place in the texture (by default where its sunlight comes from)."""
    def __init__(self): self.points, self.colors, self.uvs, self.faces, self.slots, self.wrap = [], [], [], [], [], {}

    def point(self, p, c=(1, 1, 1), uv=None):
        self.points.append((float(p[0]), float(p[1]), float(p[2]))); self.colors.append(c); self.uvs.append(uv)
        return len(self.points) - 1

    def face(self, f, slot=0):
        if len(set(f)) == len(f): self.faces.append(tuple(f)); self.slots.append(slot)

    def grid(self, rows, colors, uvs=None, slot=0, closed=False, flip=False):
        """rows[j][i], outside is where i x j points."""
        ids = [[self.point(p, colors[j][i], uvs[j][i] if uvs else None) for i, p in enumerate(row)] for j, row in enumerate(rows)]
        n = len(rows[0])
        for a, b in zip(ids, ids[1:]):
            for i in range(n if closed else n - 1):
                k = (i + 1) % n
                f = (a[i], a[k], b[k], b[i])
                self.face(f[::-1] if flip else f, slot)
        return ids

    def cap(self, ring, p, c, uv=None, slot=0, flip=False):
        t = self.point(p, c, uv)
        for i in range(len(ring)):
            f = (ring[i], ring[(i + 1) % len(ring)], t)
            self.face(f[::-1] if flip else f, slot)

    def join(self, other, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0, tint=None):
        base = len(self.points)
        for p, c, uv in zip(other.points, other.colors, other.uvs):
            self.point(add(rotate(mul(p, scale), rot), at), c if tint is None else tuple(a * b for a, b in zip(c, tint)), uv)
        for f, k in zip(other.faces, other.slots): self.face([base + i for i in f], k)
        return self

    def limb(self, path, radii, colors, sides=6, slot=0, tip=True, round_=False):
        """A tube that starts open (inside its parent) and ends round. With round_ it is a three-sided cage for a smooth shape."""
        if round_: sides, radii = 3, [r * 1.72 for r in radii]
        rows, tones, u = [], [], None
        for i, p in enumerate(path):
            d = unit(sub(path[min(i + 1, len(path) - 1)], path[max(i - 1, 0)]))
            u = frame(d)[0] if u is None else unit(sub(u, mul(d, dot(u, d))))
            v = cross(d, u)
            rows.append([add(p, add(mul(u, radii[i] * cos(tau * k / sides)), mul(v, radii[i] * sin(tau * k / sides)))) for k in range(sides)])
            tones.append([colors[i]] * sides)
        ids = self.grid(rows, tones, None, slot, True)
        if round_: self.face(ids[-1], slot)
        elif tip: self.cap(ids[-1], add(path[-1], mul(d, radii[-1] * .75)), colors[-1], None, slot)
        return ids


def tidy(m):
    """Close pinched corners and cut bent or crossed four-sided faces in two."""
    m.points = [tuple(round(v, 5) for v in p) for p in m.points]
    faces, slots, wrap, q = [], [], {}, m.points
    def area(a, b, c): return cross(sub(q[b], q[a]), sub(q[c], q[a]))
    for n, (f, k) in enumerate(zip(m.faces, m.slots)):
        out = []
        for i in f:
            if not out or length(sub(q[i], q[out[-1]])) > 2.5e-5: out.append(i)
        while len(out) > 1 and length(sub(q[out[0]], q[out[-1]])) <= 2.5e-5: out.pop()
        if len(out) < 3: continue
        halves = [tuple(out)]
        if len(out) == 4:
            a, b, c, d = out
            one, two, three, four = area(a, b, c), area(a, c, d), area(a, b, d), area(b, c, d)
            x, y = dot(unit(one), unit(two)), dot(unit(three), unit(four))
            if min(x, y) < .85 or min(map(length, (one, two, three, four))) < 1e-9: halves = [(a, b, c), (a, c, d)] if x >= y else [(a, b, d), (b, c, d)]
        for h in halves:
            if len(h) != 3 or (length(area(*h)) > 1e-9 and min(length(sub(q[h[i]], q[h[i - 1]])) for i in range(3)) > 2.5e-5):
                if n in m.wrap: wrap[len(faces)] = m.wrap[n]
                faces.append(h); slots.append(k)
    m.faces, m.slots, m.wrap = faces, slots, wrap


def put(s, name, m, materials, at=(0, 0, 0), rot=(0, 0, 0), scale=1, smooth=0):
    """`smooth` is how often MacPoly divides the faces to round the shape. The project then stores only the simple one."""
    if isinstance(materials, str): materials = [materials]
    tidy(m)
    order, points = {}, []
    for f in m.faces:
        for i in f:
            if i not in order: order[i] = len(points); points.append(i)
    uvs = [m.uvs[i] or sunplace(m.points[i]) for i in points]
    colors = [tuple(m.colors[i]) + ((1.0,) if len(m.colors[i]) == 3 else ()) for i in points]
    ids = [str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}{end}")) for end in ("", "/mesh")]
    corners = [order[i] for f in m.faces for i in f]
    request = {"version": 1, "label": name, "commands": [
        {"op": "mesh.add", "id": ids[0], "meshID": ids[1], "name": name, "positions": pack("d", [round(v, 5) for i in points for v in m.points[i]]),
         "counts": pack("I", [len(f) for f in m.faces]), "indices": pack("I", corners),
         "uvs": pack("f", [round(v, 4) for n, f in enumerate(m.faces) for i in f for v in (m.wrap[n].get(i) if n in m.wrap else None) or uvs[order[i]]]), "colors": pack("f", [round(v, 3) for i in corners for v in colors[i]]),
         "materials": pack("I", m.slots)},
        {"op": "mesh.edit", "id": ids[0], "operation": "shadeSmooth", "target": "all"}]}
    if all(min(c) == max(c) == 1 for c in colors): del request["commands"][0]["colors"]        # plain white needs no room
    s.tool("automation_run", request=json.dumps(request, separators=(",", ":")))
    for slot, material in enumerate(materials): s.tool("material_assign", object=name, material=material, slot=slot)
    if smooth: s.modifier(name, "subdivide", levels=smooth)
    s.place(name, at, rot, scale)
    return name


def spline(points, t):
    n = len(points) - 1
    t = clamp(t, 0, n); i = min(int(t), n - 1); f = t - i
    a, b, c, d = points[max(i - 1, 0)], points[i], points[i + 1], points[min(i + 2, n)]
    return tuple(.5 * (2 * q + (r - p) * f + (2 * p - 5 * q + 4 * r - w) * f * f + (3 * q - p - 3 * r + w) * f ** 3) for p, q, r, w in zip(a, b, c, d))
def curve(points, steps): return [spline(points, (len(points) - 1) * i / steps) for i in range(steps + 1)]


# ---- Pictures ------------------------------------------------------------
def srgb(x): return 12.92 * x if x <= .0031308 else 1.055 * x ** (1 / 2.4) - .055
_TONE = [255 * srgb(i / 4095) for i in range(4096)]
_JOB = None
def _line(y):
    width, height, color, channels, plain = _JOB
    rng, out = random.Random(y), bytearray()
    for x in range(width):
        for k, c in enumerate(color((x + .5) / width, (y + .5) / height)):
            c = 0. if c < 0 else 1. if c > 1 else c
            out.append(min(255, int((255 * c if plain or k == 3 else _TONE[int(c * 4095)]) + rng.random())))
    return bytes(out)


def paint(path, width, height, color, channels=3, plain=False, quality=88):
    """color(u, v) gives linear rgb, or rgba. v = 0 is the top line. Written as JPEG when there is no alpha."""
    global _JOB
    _JOB = (width, height, color, channels, plain)
    with multiprocessing.get_context("fork").Pool(2) as pool: rows = pool.map(_line, range(height), 8)
    raw = b"".join(b"\0" + r for r in rows)
    def part(tag, data): return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))
    png = path.with_suffix(".png")
    png.write_bytes(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6 if channels == 4 else 2, 0, 0, 0))
                    + part(b"IDAT", zlib.compress(raw, 9)) + part(b"IEND", b""))
    if channels == 3:
        subprocess.run(["/usr/bin/sips", "-s", "format", "jpeg", "-s", "formatOptions", str(quality), str(png), "--out", str(path)], check=True, capture_output=True)
        png.unlink()


# ---- Sunlight through ripples -------------------------------------------
LIGHT = 512
def _photons(job):
    seed, n, k = job
    rng = random.Random(seed)
    waves = _WAVES
    out = array("f", bytes(4 * LIGHT * LIGHT))
    for a in range(k, n, 10):
        for b in range(n):
            x, y = (a + rng.random()) / n, (b + rng.random()) / n
            gx = gy = 0.0
            for i, j, size, turn in waves:
                c = size * cos(tau * (i * x + j * y) + turn)
                gx += i * c; gy += j * c
            u, v = (x + gx) % 1 * LIGHT, (y + gy) % 1 * LIGHT
            i, j = int(u), int(v); f, g = u - i, v - j
            i %= LIGHT; j %= LIGHT; ii, jj = (i + 1) % LIGHT, (j + 1) % LIGHT
            out[j * LIGHT + i] += (1 - f) * (1 - g); out[j * LIGHT + ii] += f * (1 - g)
            out[jj * LIGHT + i] += (1 - f) * g; out[jj * LIGHT + ii] += f * g
    return out


def _waves():
    rng = random.Random(5); out = []
    for _ in range(26):
        a, k = rng.uniform(0, tau), rng.uniform(1.6, 6.2)
        i, j = round(k * cos(a)), round(k * sin(a))
        if i or j: out.append((i, j, .0155 / hypot(i, j) ** 1.75, rng.uniform(0, tau)))
    return out
_WAVES = _waves()
_LIGHT = None


def sunlight(folder):
    """The bright net that waves draw on the sea floor: rays bent by a rippled surface, gathered on a tile that repeats."""
    global _LIGHT
    path = folder / "light.bin"
    if not path.exists():
        n = 1500
        with multiprocessing.get_context("fork").Pool(2) as pool: parts = pool.map(_photons, [(k, n, k) for k in range(10)])
        mean = n * n / LIGHT ** 2
        total = array("f", [sum(v) / mean for v in zip(*parts)])
        path.write_bytes(total.tobytes())
    _LIGHT = array("f"); _LIGHT.frombytes(path.read_bytes())


def lit(uv, soft=1.0):
    """How much light arrives at a place of the tile: 1 on average, up to about 2.4 on the bright lines."""
    u, v = uv[0] % 1 * LIGHT, uv[1] % 1 * LIGHT
    i, j = int(u), int(v); f, g = u - i, v - j
    i %= LIGHT; j %= LIGHT; ii, jj = (i + 1) % LIGHT, (j + 1) % LIGHT
    x = lerp(lerp(_LIGHT[j * LIGHT + i], _LIGHT[j * LIGHT + ii], f), lerp(_LIGHT[jj * LIGHT + i], _LIGHT[jj * LIGHT + ii], f), g)
    return .50 + .62 * min(x, 3.4) ** .85


def _cells(u, v, n, seed):
    """Distance to the nearest of n x n scattered dots, in cells, and a number for that dot. It repeats at the edges."""
    x, y = u % 1 * n, v % 1 * n; i, j = int(x), int(y); best = (9.0, 0)
    for a in (i - 1, i, i + 1):
        for b in (j - 1, j, j + 1):
            k, l = a % n, b % n
            best = min(best, (hypot(x - a - .15 - .7 * _hash(k, l, 0, seed), y - b - .15 - .7 * _hash(k, l, 1, seed)), _hash(k, l, 2, seed)))
    return best
def reef_light(u, v):
    """The light pattern on a lively surface: patches, and little polyps with dark gaps."""
    a, p = _cells(u, v, 19, 81); b, q = _cells(u, v, 96, 82)
    c = lit((u, v)) / 2.0 * (.74 + .26 * p + .22 * q) * (1.06 - .42 * smoothstep(.35, .85, b)) * (1.04 - .16 * smoothstep(.3, .8, a))
    return (c, c * (1.03 - .10 * p), c * (1.06 - .22 * p))
def reef_relief(u, v):
    a, p = _cells(u, v, 19, 81); b, q = _cells(u, v, 96, 82)
    return .0075 * (1 - smoothstep(0, .85, a)) * (.4 + p) + .0034 * (1 - smoothstep(.05, .75, b)) * (.5 + q) - .0012 * (1 - smoothstep(0, .22, b))


# ---- Turtle: pose --------------------------------------------------------
YAW, PITCH, ROLL = -36.0, 6.0, 20.0
def pose(p):
    """From the turtle's own space to its place in the water, around its middle."""
    p = rotate(p, (ROLL, 0, 0)); p = rotate(p, (0, 0, PITCH)); return rotate(p, (0, YAW, 0))


# ---- Turtle: shell -------------------------------------------------------
SIDE = [(.845, .16), (.68, .24), (.52, .165), (.34, .30), (.16, .17), (-.02, .30), (-.20, .16), (-.37, .27), (-.54, .13), (-.69, .20), (-.83, .07)]
BREAKS = (.52, .16, -.20, -.54)
RIBS = [((.68, .24), (.757, .375)), ((.34, .30), (.33, .778)), ((-.02, .30), (-.09, .840)), ((-.37, .27), (-.52, .666)), ((-.69, .20), (-.775, .336))]
HEARTS = [(.565, 0), (.215, 0), (-.145, 0), (-.48, 0), (-.79, 0)]
RIBHEARTS = [(.74, .26), (.43, .36), (.05, .37), (-.33, .35), (-.64, .27), (-.80, .20)]
RING = .845


def _segment(x, z, a, b):
    dx, dz = b[0] - a[0], b[1] - a[1]
    t = clamp(((x - a[0]) * dx + (z - a[1]) * dz) / (dx * dx + dz * dz))
    return hypot(x - a[0] - dx * t, z - a[1] - dz * t)


def scute(x, z):
    """(number, growth center, distance to the nearest seam) for a place on the disc."""
    side = -1 if z < 0 else 1
    z = abs(z); r = hypot(x, z)
    if r > RING:
        a = atan2(z, x) * 180 / pi / 15 + .5
        k = int(a); near = abs(a - round(a)) * 15 * pi / 180 * r
        if k == 0: near = min(near, 9)
        t = k * 15 * pi / 180
        return 100 + k * side, (RING * cos(t) * 1.0, RING * sin(t) * side), min(near if k or a > .5 else 9, r - RING)
    near = RING - r
    w = 0.0
    for a, b in zip(SIDE, SIDE[1:]):
        if b[0] <= x <= a[0]: w = lerp(a[1], b[1], (a[0] - x) / (a[0] - b[0]))
        if abs(x - (a[0] + b[0]) / 2) < .45: near = min(near, _segment(x, z, a, b))
    if z < w or x > .845:
        k = sum(x < b for b in BREAKS)
        for b in BREAKS: near = min(near, abs(x - b)) if abs(x - b) < near else near
        return k, HEARTS[k], near
    k = 0
    for a, b in RIBS:
        if (x - a[0]) * (b[1] - a[1]) - (z - a[1]) * (b[0] - a[0]) < 0: k += 1
        near = min(near, _segment(x, z, a, b))
    h = RIBHEARTS[k]
    return (10 + k) * side, (h[0], h[1] * side), near


def shell_plan(x, z):
    """Disc to metres, seen from above."""
    r, a = hypot(x, z), atan2(z, x)
    c = cos(a)
    rim = 1 + .010 * cos(24 * a) * smoothstep(-.2, -.8, c) * smoothstep(.8, 1, r)
    return ((.505 * x - .010 * r) * rim - .018 * bell(a, .30) * r ** 3, .398 * z * (1 + .13 * c * r - .055 * c * c * r) * rim)


def shell_top(x, z, relief=True):
    r = min(1.0, hypot(x, z)); a = atan2(z, x); c = cos(a)
    px, pz = shell_plan(x, z)
    y = .218 * (.5 + .5 * cos(pi * r ** 1.38)) ** .68 * (1 + .10 * x)
    y += r ** 4 * (.034 * smoothstep(.5, 1, c) + .010 * smoothstep(-.5, -1, c) - .012 * sin(a) ** 2)
    if relief:
        y += .0045 * bell(z, .20) * smoothstep(.95, .6, r)          # a faint keel; the plates are in the relief picture
    return (px, y, pz)


def shell_mesh(around=58, along=19):
    m = Shape(); rows, uvs, tones = [], [], []
    for j in range(1, along + 1):
        r = (j / along) ** .92
        ring = [(r * cos(tau * i / around), r * sin(tau * i / around)) for i in range(around)]
        rows.append([shell_top(x, z) for x, z in ring]); uvs.append([(.5 + .495 * x, .5 + .495 * z) for x, z in ring])
        tones.append([(1, 1, 1)] * around)
    # The rim turns under in a round edge.
    for down, back in ((.006, 1.000), (.013, .992), (.018, .97), (.020, .93), (.012, .86)):
        ring = [(back * cos(tau * i / around), back * sin(tau * i / around)) for i in range(around)]
        low = [shell_top(x / back, z / back, False) for x, z in ring]
        rows.append([(shell_plan(x, z)[0], q[1] - down, shell_plan(x, z)[1]) for (x, z), q in zip(ring, low)])
        uvs.append([(.5 + .485 * x / back, .5 + .485 * z / back) for x, z in ring]); tones.append([(1.25, 1.2, 1.05)] * around)
    rows = [[pose(p) for p in row] for row in rows]
    ids = m.grid(rows, tones, uvs, 0, True)
    m.cap(ids[0], pose(shell_top(0, 0)), (1, 1, 1), (.5, .5), 0, True)
    return m


def belly_mesh(around=48, along=12):
    """The pale plate below, and the skin between it and the shell."""
    m = Shape(); rows, tones = [], []
    for j in range(1, along + 1):
        r = j / along * .93
        row, tone = [], []
        for i in range(around):
            a = tau * i / around
            x, z = r * cos(a), r * sin(a)
            px, pz = shell_plan(x, z)
            rise = smoothstep(lerp(.60, .80, smoothstep(.5, .8, cos(a))), .93, r)
            y = lerp(-.092 + .018 * r * r, shell_top(x, z, False)[1] - .022, rise)
            cuts = min([abs(x - c) for c in (.52, .25, -.04, -.33, -.6)] + [abs(z)] + ([abs(abs(z) - .52)] if abs(x) < .5 else [9]))
            y += .004 * smoothstep(0, .05, cuts) * (1 - rise)
            skin = smoothstep(.55, .75, r) * smoothstep(.45, .7, abs(cos(a)))
            y += skin * .004 * sin(38 * r + 3 * noise(x * 6, z * 6))
            n = .5 + .5 * noise(x * 9, z * 9, 0, 3)
            c = mix((.72, .56, .27), (.80, .68, .42), n)
            c = mix(c, (.36, .24, .10), .75 * bell(cuts, .018) * (1 - rise))
            c = mix(c, mix((.44, .38, .26), (.60, .52, .36), n), skin)
            row.append(pose((px, y, pz))); tone.append(c)
        rows.append(row); tones.append(tone)
    ids = m.grid(rows, tones, [[(.5, .5)] * around] * along, 0, True, True)
    m.cap(ids[0], pose((-.0, -.092, 0)), (.76, .62, .34), (.5, .5))
    # The short tail between the hind flippers.
    path = [(-.38, -.048, 0), (-.45, -.054, .002), (-.52, -.064, .006), (-.575, -.078, .012), (-.615, -.094, .018)]
    m.limb([pose(p) for p in path], [.046, .040, .029, .018, .009], [mix((.26, .20, .11), (.40, .32, .19), i / 4) for i in range(5)], 10)
    for i in range(len(m.points)): m.uvs[i] = m.uvs[i] or (.5, .5)
    return m


def shell_height(x, z):
    k, h, d = scute(x, z)
    r = hypot(x, z)
    if r > 1: x, z = x / r, z / r
    rings = .5 + .5 * sin(62 * d + 1.5 * noise(x * 7, z * 7, k, 2))
    return .0028 * smoothstep(0, .022, d) + .00045 * rings * smoothstep(.02, .06, d) + .0005 * fbm(x * 26, z * 26, k, 3, 9)


def shell_color(u, v):
    x, z = (u - .5) / .495, (v - .5) / .495
    r = hypot(x, z)
    if r > 1.0: x, z = x / r, z / r
    k, (hx, hz), d = scute(x, z)
    dx, dz = x - hx, z - hz
    away, turn = hypot(dx, dz), atan2(dz, dx)
    cx, cz = cos(turn), sin(turn)
    bend = away * 1.6 + .25 * noise(x * 5, z * 5, 1, 4)
    # Rays that start at the growth center: broad ones, thin ones and speckles.
    broad = noise(cx * 3.1 + k * 7.3, cz * 3.1, bend, 11)
    fine = noise(cx * 12 + k * 3.7, cz * 12, bend * 1.8, 12)
    hair = noise(cx * 34 + k, cz * 34, bend * 3, 13)
    ray = .43 + .30 * broad + .44 * fine + .46 * hair
    ray *= smoothstep(.01, .09, away) * .55 + .45
    grain = fbm(x * 42, z * 42, 0, 3, 5)
    dark, brown, amber, gold = (.020, .013, .005), (.085, .034, .008), (.36, .130, .018), (.80, .43, .080)
    t = clamp(ray + .10 * grain)
    c = mix(dark, brown, smoothstep(.12, .38, t)); c = mix(c, amber, smoothstep(.36, .58, t)); c = mix(c, gold, smoothstep(.60, .86, t))
    olive = smoothstep(.1, .6, noise(x * 2.6, z * 2.6, k * 1.7, 21))
    c = mix(c, (c[0] * .62, c[1] * .98, c[2] * 1.1), .55 * olive)
    c = mix(c, (.42, .27, .085), .45 * bell(d - .015, .006))
    c = mix(c, (.018, .011, .005), .92 * bell(d, .0065))
    if r > .97: c = mix(c, (.62, .45, .18), .6 * smoothstep(.97, 1, r))
    # Thin bright lines of light run over the shell.
    a, b = sunplace(pose(shell_top(x, z, False)))
    line = smoothstep(1.12, 1.95, lit((a * 2, b * 2)))
    return add(mul(c, .72 + .22 * lit((a, b)) + 1.25 * line), mul((.17, .13, .055), line))


def bumps(height, across, down):
    """The direction picture for a height in metres on a sheet of the given size."""
    def color(u, v):
        e = 1 / 1400
        dx = (height(u + e, v) - height(u - e, v)) / (2 * e * across); dy = (height(u, v + e) - height(u, v - e)) / (2 * e * down)
        n = unit((-dx, -dy, 1))
        return tuple(.5 + .5 * x for x in n)
    return color


# ---- Turtle: skin --------------------------------------------------------
class Skin:
    """A closed tube of points, rows along v and around u, with polygon plates spread over it."""
    def __init__(self, rows, sizes, seed, tries=9000, mirror=False):
        self.rows = rows; self.h, self.n = len(rows) - 1, len(rows[0])
        rng = random.Random(seed)
        self.seeds, self.cells, self.step = [], {}, .024
        for _ in range(tries):
            u, v = rng.random(), rng.random()
            size, p = sizes(u, v), self.at(u, v)
            for u2, q in ((u, p), (1.5 - u if u > .5 else .5 - u, None)) if mirror else ((u, p),):
                q = q or self.at(u2 % 1, v)
                if all(length(sub(q, o[0])) > min(size, o[1]) * .5 + size * .5 for o in self._near(q)):
                    item = (q, size, len(self.seeds)); self.seeds.append(item)
                    self.cells.setdefault(tuple(floor(x / self.step) for x in q), []).append(item)

    def _near(self, p):
        a, b, c = (floor(x / self.step) for x in p)
        for i in (a - 1, a, a + 1):
            for j in (b - 1, b, b + 1):
                for k in (c - 1, c, c + 1): yield from self.cells.get((i, j, k), ())

    def at(self, u, v):
        x, y = u % 1 * self.n, clamp(v) * self.h
        i, j = int(x) % self.n, min(int(y), self.h - 1); f, g = x - int(x), y - j
        k = (i + 1) % self.n; a, b = self.rows[j], self.rows[j + 1]
        return tuple((a[i][q] * (1 - f) + a[k][q] * f) * (1 - g) + (b[i][q] * (1 - f) + b[k][q] * f) * g for q in range(3))

    def plate(self, p):
        """(distance to the nearest seam, number of the plate, its size)"""
        one = two = 9.; which, size = 0, .01
        for q, s, k in self._near(p):
            d = length(sub(p, q)) - s * .30
            if d < one: two, one, which, size = one, d, k, s
            elif d < two: two = d
        return min(two - one, .03) * .5, which, size

    def normal(self, u, v):
        a = sub(self.at(u + .012, v), self.at(u - .012, v)); b = sub(self.at(u, min(1, v + .012)), self.at(u, max(0, v - .012)))
        n = unit(cross(a, b)); return n if dot(n, sub(self.at(u, v), self.at(u + .5, v))) > 0 else mul(n, -1)

    def mesh(self, m, tint=lambda j, i: (1, 1, 1), slot=0, closed_end=True):
        rows = [[pose(p) for p in row] for row in self.rows]
        mid = self.h // 3
        n = cross(sub(rows[mid][1], rows[mid][0]), sub(rows[mid + 1][0], rows[mid][0]))
        flip = dot(n, sub(rows[mid][0], rows[mid][self.n // 2])) < 0
        ids = [[m.point(row[i], tint(j, i), (i / self.n, j / self.h)) for i in range(self.n)] for j, row in enumerate(rows)]
        for j, (a, b) in enumerate(zip(ids, ids[1:])):
            for i in range(self.n):
                k = (i + 1) % self.n; f = (a[i], a[k], b[k], b[i]); m.face(f[::-1] if flip else f, slot)
                if k == 0: m.wrap[len(m.faces) - 1] = {a[0]: (1, j / self.h), b[0]: (1, (j + 1) / self.h)}
        t = m.point(tuple(sum(p[q] for p in rows[-1]) / self.n for q in range(3)), (1, 1, 1), (.5, 1))
        for i in range(self.n):
            k = (i + 1) % self.n; f = (ids[-1][i], ids[-1][k], t); m.face(f[::-1] if flip else f, slot)
            m.wrap[len(m.faces) - 1] = {t: ((i + .5) / self.n, 1), ids[-1][k]: ((i + 1) / self.n, 1)}
        return m


DARK, OLIVE, RUST, CREAM = (.050, .036, .020), (.120, .092, .036), (.200, .092, .036), (.70, .57, .33)


def blade(spine, chords, twist, thick, steps=46, around=40, side=1, round_=False):
    """A flipper: rows from the shoulder to the tip. u = .5 is the leading edge, u below .5 the upper side."""
    rows = []
    for j in range(steps + 1):
        t = j / steps
        k = 1 - (1 - t) ** 1.25
        p = spline(spine, k * (len(spine) - 1))
        d = unit(sub(spline(spine, min(1, k + .03) * (len(spine) - 1)), spline(spine, max(0, k - .03) * (len(spine) - 1))))
        w, h, turn = (spline([(x,) for x in q], k * (len(q) - 1))[0] for q in (chords, thick, twist))
        if round_: w *= sqrt(max(.07, 1 - max(0, (k - .50) / .50) ** 2.6))      # a round paddle
        up = unit(sub((0, 1, 0), mul(d, d[1])))
        back = cross(d, up)                                    # from the leading edge to the trailing edge
        c, q = cos(turn * pi / 180), sin(turn * pi / 180)
        back, up = add(mul(back, c), mul(up, q)), add(mul(up, c), mul(back, -q))
        row = []
        for i in range(around):
            a = tau * i / around
            x, y = cos(a), sin(a)
            hold = (.60 - .40 * x) * (1 - .25 * max(0, x) ** 3)
            wave = .0035 * sin(t * 34) * max(0, x) ** 2 * smoothstep(.2, .5, t)
            sag = -.10 * w * x * x * .5
            row.append(add(p, add(mul(back, w * (.5 * x + .06)), mul(up, y * h * hold + sag + wave))))
        rows.append(row)
    # Bend it down or up from the shoulder, more toward the tip, and swing it forward.
    if len(spine) > 5:
        drop, swing, roll = STROKE[side]
        root = spine[0]
        for j, row in enumerate(rows):
            k = smoothstep(-.05, .55, j / steps); far = smoothstep(.35, 1, j / steps)
            for i, p in enumerate(row):
                q = rotate(sub(p, root), (0, swing * k, 0)); q = rotate(q, (drop * k + drop * .25 * far, 0, 0)); row[i] = add(q, root)
    elif side in RELAX:
        drop, swing = RELAX[side]
        for j, row in enumerate(rows):
            k = smoothstep(0, .5, j / steps); row[:] = [add(rotate(rotate(sub(p, spine[0]), (0, swing * k, 0)), (drop * k, 0, 0)), spine[0]) for p in row]
    if side < 0: rows = [[(x, y, -z) for x, y, z in row] for row in rows]
    return rows


RELAX = {-1: (30, -10)}                                # the far hind flipper hangs a little lower
STROKE = {1: (36, 4, 0), -1: (-44, -26, 0)}            # degrees: down, forward
FRONT = dict(spine=[(.30, -.045, .17), (.385, -.040, .29), (.435, -.015, .43), (.400, .022, .575), (.300, .045, .70), (.180, .040, .80), (.095, .018, .855)],
             chords=(.150, .170, .195, .190, .160, .112, .045), twist=(4, 2, -4, -10, -15, -19, -22), thick=(.050, .044, .032, .023, .016, .011, .010))
HIND = dict(spine=[(-.330, -.050, .145), (-.405, -.060, .215), (-.475, -.085, .275), (-.540, -.120, .312), (-.595, -.160, .325)],
            chords=(.105, .115, .150, .185, .175), twist=(8, 25, 45, 60, 65), thick=(.040, .033, .023, .014, .008), round_=True)


def flipper_skin(which, side=1, fine=True):
    front = which == "front"
    rows = blade(**(FRONT if front else HIND), side=side, steps=(52 if fine else 21) if front else (30 if fine else 13), around=44 if fine else 14)
    if not fine: return Skin(rows, None, 0, 0)
    big = .036 if front else .026
    def sizes(u, v):
        lead = bell((u - .47), .085)
        return lerp(lerp(.0125, .017, smoothstep(.0, .35, u) if u < .5 else .5), big, lead) * lerp(1.05, .62, smoothstep(.55, 1, v))
    return Skin(rows, sizes, 4 if front else 9, 14000 if front else 7000)


def skin_color(skin, mottled=.5):
    def color(u, v):
        p = skin.at(u, v)
        d, k, size = skin.plate(p)
        a, b, c = (_hash(k, q, 3, 8) * .5 + .5 for q in (1, 2, 3))
        under = smoothstep(.54, .66, u) * smoothstep(1.0, .95, u)
        tone = mix(mix(DARK, OLIVE, a), RUST, .75 * b * b)
        tone = mul(tone, .72 + .75 * smoothstep(size * .42, 0, d) * .6 + .25 * c)
        pale = mix((.56, .47, .30), (.36, .31, .21), a * .7)
        tone = mix(tone, pale, under * (1 - .5 * (c > .72)))
        tone = mul(tone, 1 + .22 * fbm(p[0] * 90, p[1] * 90, p[2] * 90, 2, 3))
        seam = smoothstep(.0019 + .0009 * a, .0008, d)
        tone = mix(tone, mul(CREAM, .80 + .2 * a), seam * (.93 - .35 * under))
        q = pose(p)
        sun = lerp(1, lit(sunplace(q)), smoothstep(-.1, .45, dot(pose(skin.normal(u, v)), SUN)))
        return mul(tone, sun)
    return color


def skin_height(skin):
    def height(u, v):
        p = skin.at(u, v)
        d, k, size = skin.plate(p)
        return .0011 * smoothstep(0, .0035, d) + .0003 * fbm(p[0] * 130, p[1] * 130, p[2] * 130, 2, 5)
    return height


# Head: its own space has the snout toward +X and the eyes near X = .05.
HEAD = [(-.360, -.062, .050, .034, .034), (-.270, -.062, .070, .046, .052), (-.190, -.056, .070, .051, .058), (-.135, -.036, .066, .054, .058), (-.085, -.010, .068, .060, .058), (-.040, .003, .075, .067, .060),
        (.005, .006, .0765, .069, .060), (.045, .005, .070, .065, .056), (.080, .000, .056, .053, .049), (.106, -.007, .0415, .040, .040),
        (.124, -.013, .028, .029, .030), (.1335, -.017, .015, .017, .018), (.1365, -.018, .005, .006, .006)]
EYE = (.052, .021)
HEADAT = (.655, .022, 0)
HEADYAW, HEADPITCH, HEADROLL = -15.0, 3.0, -15.0


def head_place(p):
    """Turn the head on its neck, then put it in front of the shell."""
    t = smoothstep(-.21, -.04, p[0])
    q = sub(p, (-.14, -.03, 0))
    q = rotate(q, (HEADROLL * t, 0, 0)); q = rotate(q, (0, 0, HEADPITCH * t)); q = rotate(q, (0, HEADYAW * t, 0))
    return add(add(q, (-.14, -.03, 0)), HEADAT)


def eye_spot(side):
    """Middle of the eyeball in head space."""
    return (EYE[0] - .0035, EYE[1] + .0015, side * .0468)


def almond(x, y):
    """1 on the edge of the lids, less inside."""
    dx, dy = x - EYE[0], y - EYE[1]
    dx, dy = dx * .95 + dy * .30, dy * .95 - dx * .30
    return hypot(dx / .0205, dy / (.0130 if dy > 0 else .0115))


def mouth_line(x): return -.0225 - .010 * smoothstep(.055, .012, x) + .004 * smoothstep(.09, .13, x)


def head_rows(steps=104, around=104):
    rows = []
    for j in range(steps + 1):
        t = j / steps
        t = lerp(t, 1 - (1 - t) ** 1.6, .55)
        x, yc, w, top, low = spline(HEAD, t * (len(HEAD) - 1))
        row = []
        for i in range(around):
            a = tau * i / around                      # 0 is the right side, a quarter is the top
            c, q = cos(a), sin(a)
            e = 2 / 2.25
            z, y = w * abs(c) ** e * (1 if c > 0 else -1), (top if q > 0 else low) * abs(q) ** e * (1 if q > 0 else -1)
            out = unit((0, y / (top * low) , z / (w * w)))
            y += yc
            side = smoothstep(.25, .7, abs(c))
            push = 0.0
            e1 = almond(x, y)
            if abs(c) > .3:
                push += .0062 * bell(e1 - 1.32, .36) * (1.25 if y > EYE[1] else .8) - .0150 * smoothstep(1.06, .80, e1)
                push += .004 * bell(e1 - 1.9, .5) * (y > EYE[1])
            m = y - mouth_line(x)
            if x > .010: push += (-.0036 * bell(m, .0022) + .0016 * bell(m - .0055, .004) + .0010 * bell(m + .006, .004)) * smoothstep(.010, .028, x)
            push += .0045 * bell(x - .012, .024) * bell(y + .010, .022) * side      # cheek
            push -= .0040 * bell(x - .086, .015) * bell(y - .016, .016) * side      # in front of the eye
            push -= .0045 * bell(hypot(x - .1235, y - .0005, (abs(z) - .0125)), .0030)   # nostrils
            neck = smoothstep(-.055, -.11, x)
            push += neck * (.0032 * sin(x * 230 + 2.2 * noise(x * 20, c * 2.2, q * 2.2, 2)) + .0025 * noise(x * 40, c * 4, q * 4, 6))
            row.append(add((x, y, z), mul(out, push)))
        rows.append(row)
    return rows


def head_skin(fine=True):
    rows = head_rows() if fine else head_rows(38, 40)
    if not fine: return Skin(rows, None, 0, 0)
    def sizes(u, v):
        x = spline(HEAD, lerp(v, 1 - (1 - v) ** 1.6, .55) * (len(HEAD) - 1))[0]
        q = sin(tau * u)
        if x < -.065: return .0105
        top = smoothstep(.45, .95, q)
        size = lerp(.0215, .034, top)
        near = almond(x, spline(HEAD, 6)[1] + .065 * q)
        if abs(cos(tau * u)) > .3 and near < 2.6: size = .0125
        if q < -.3: size = .030
        return size
    s = Skin(rows, sizes, 6, 9000, True)
    s.raw = rows
    return s


def head_color(skin):
    def color(u, v):
        p = skin.at(u, v); x, y, z = p
        d, k, size = skin.plate(p)
        a, b, c = (_hash(k // 2, q, 5, 8) * .5 + .5 for q in (1, 2, 3))
        low = smoothstep(-.012, -.040, y - .25 * min(0, x + .06))
        horn = smoothstep(.096, .110, x + .20 * max(0, -y - .004)) * smoothstep(.022, .010, y)
        neck = smoothstep(-.060, -.095, x)
        tone = mix(mix(DARK, OLIVE, .35 + .5 * a), RUST, .85 * b)
        tone = mul(tone, .95 + .5 * smoothstep(size * .3, 0, d))
        pale = mix((.60, .50, .31), (.48, .38, .22), c)
        tone = mix(tone, pale, low)
        tone = mix(tone, mix((.20, .165, .105), pale, clamp(low + .2)), neck * .8)
        streak = .5 + .5 * noise(z * 260, x * 14, y * 14, 4)
        tone = mix(tone, mix((.46, .31, .13), (.17, .10, .04), streak * .8), horn * (1 - .35 * low))
        tone = mul(tone, 1 + .20 * fbm(x * 110, y * 110, z * 110, 2, 3))
        seam = smoothstep(.0019, .0007, d) * (1 - horn)
        tone = mix(tone, mul(CREAM, 1.0), seam * lerp(.95, .25, max(low, neck * .7)))
        near = almond(x, y)
        if abs(z) > .02:
            tone = mix(tone, (.050, .036, .024), smoothstep(1.45, 1.10, near)); tone = mix(tone, (.40, .31, .17), .75 * bell(near - 1.62, .13))
        if x > .010: tone = mix(tone, (.018, .012, .008), .92 * bell(y - mouth_line(x), .0018) * smoothstep(.010, .02, x))
        tone = mix(tone, (.012, .009, .007), bell(hypot(x - .1235, y - .0005, abs(z) - .0125), .0030))
        q = pose(head_place(p))
        up = unit((0, y + .005, z * .8))
        return mul(tone, lerp(1, lit(sunplace(q)), smoothstep(0, .6, dot(pose(up), SUN))))
    return color


def eyes():
    m = Shape()
    for side in (1, -1):
        at, look = eye_spot(side), unit((.42, .02, side))
        u, v = frame(look)
        rows, tones = [], []
        for j in range(1, 9):
            a = pi * .62 * j / 8
            rows.append([pose(head_place(add(at, mul(add(mul(look, cos(a) * (1.06 if a < .55 else 1)), add(mul(u, sin(a) * cos(tau * i / 16)), mul(v, sin(a) * sin(tau * i / 16)))), .0196)))) for i in range(16)])
            c = (.004, .004, .004) if a < .50 else mix((.070, .036, .012), (.028, .016, .007), smoothstep(.55, .95, a)) if a < .98 else (.10, .075, .055)
            tones.append([c] * 16)
        uv = [[(.5, .5)] * 16] * 8
        ids = m.grid(rows, tones, uv, 0, True, True)
        m.cap(ids[0], pose(head_place(add(at, mul(look, .0196 * 1.05)))), (.004, .004, .004), (.5, .5))
    return m


# ---- Corals --------------------------------------------------------------
def up_bend(d, amount): return unit(add(d, (0, amount, 0)))


def staghorn(seed, size=.62, level=4, low=(.40, .26, .22), high=(1.0, .90, .80), sides=6):
    rng, m = random.Random(seed), Shape()
    def grow(p, d, long, r, n):
        steps = 3
        path, radii, tones = [p], [r * 1.35], []
        for i in range(steps):
            d = unit(add(up_bend(d, .26), (rng.uniform(-.24, .24), rng.uniform(-.06, .12), rng.uniform(-.24, .24))))
            p = add(p, mul(d, long / steps)); path.append(p); radii.append(r * (1 - .42 * (i + 1) / steps) * rng.uniform(.93, 1.08))
        for i, q in enumerate(path):
            t = clamp(q[1] / size * .75 + (.42 * i / steps if n == 0 else 0))
            tones.append(mix(low, high, smoothstep(.05, 1, t)))
        radii[-1] *= .82
        m.limb(path, radii, tones, round_=True)
        if n:
            for k in range(rng.choice((2, 3, 3))):
                i = rng.randint(1, steps)
                u, v = frame(d); a = rng.uniform(0, tau)
                side = add(mul(u, cos(a)), mul(v, sin(a)))
                grow(path[i], unit(add(mul(d, .75), mul(side, rng.uniform(.65, 1.05)))), long * rng.uniform(.66, .88), radii[i] * .80, n - 1)
    for k in range(7):
        a = k * 2.4 + rng.random()
        grow((.05 * cos(a), -.05, .05 * sin(a)), unit((cos(a) * rng.uniform(.3, 1.0), .8, sin(a) * rng.uniform(.3, 1.0))), size * .36, size * .036, level - 1)
    return m


def cauliflower(seed, size=.24, low=(.30, .14, .13), high=(1.0, .80, .78), count=58):
    """A round colony of short branches with flat warty ends."""
    rng, m = random.Random(seed), Shape()
    for k in range(count):
        y = 1 - (k + .5) / count * 1.02
        a = k * 2.39996
        r = sqrt(max(0, 1 - y * y))
        d = unit(add((r * cos(a), y * .9 + .12, r * sin(a)), (rng.uniform(-.12, .12), 0, rng.uniform(-.12, .12))))
        long = size * rng.uniform(.84, 1.10)
        u, v = frame(d)
        side, wide = add(mul(u, cos(a * 3)), mul(v, sin(a * 3))), rng.uniform(1.2, 1.8)
        other = cross(d, side)
        rows, tones, n = [], [], 6
        for t, w in ((.45, .062), (.76, .088), (.95, .110), (1.03, .060)):
            bump = [1 + .22 * noise(i * 1.7, t * 9, k, seed) for i in range(n)]
            rows.append([add(mul(d, long * t), add(mul(side, size * w * wide * bump[i] * cos(tau * i / n)), mul(other, size * w * bump[i] * sin(tau * i / n)))) for i in range(n)])
            tones.append([mul(mix(low, high, smoothstep(.55, 1.0, t)), .85 + .3 * _hash(k, i, 1, seed) * .5 + .1) for i in range(n)])
        m.face(m.grid(rows, tones, None, 0, True)[-1])
    return m


def brain_ridge(u, v, radius=.34, wave=.040):
    """Winding ridges: many waves of one length in all directions, cut at their middle height. 0 in the valleys, 1 on the ridges."""
    a, b = pi * .60 * v, tau * u
    p = (radius * sin(a) * cos(b), radius * cos(a), radius * sin(a) * sin(b))
    f = 0.0
    for (x, y, z), t in _WINDING: f += cos((p[0] * x + p[1] * y + p[2] * z) * tau / wave + t)
    return f * .30
_r = random.Random(1)
_WINDING = [(mul(unit((_r.gauss(0, 1), _r.gauss(0, 1), _r.gauss(0, 1))), _r.uniform(.93, 1.07)), _r.uniform(0, tau)) for _ in range(18)]
def brain_color(u, v):
    f = brain_ridge(u, v)
    r, line = smoothstep(-.55, .55, f), bell(f - 1.1, .30) * .35
    c = mix((.055, .10, .030), (.60, .47, .16), r * (1 - line))
    a, b = pi * .60 * v, tau * u
    return mul(c, .62 + .22 * lit((.5 + .27 * sin(a) * cos(b), .5 + .27 * sin(a) * sin(b))) + .12 * noise(cos(b) * 3, sin(b) * 3, v * 5, 3))
def brain_height(u, v): f = brain_ridge(u, v); return .0085 * smoothstep(-.7, .7, f) - .0015 * bell(f - 1.1, .3)


def brain(seed, radius=.34, around=36, along=12):
    m = Shape(); rows, uvs = [], []
    for j in range(1, along + 1):
        a = pi * .60 * j / along; row = []
        for i in range(around):
            b = tau * i / around
            n = (sin(a) * cos(b), cos(a), sin(a) * sin(b))
            q = radius * (1 + .15 * fbm(n[0] * 1.7, n[1] * 1.7, n[2] * 1.7, 3, seed))
            row.append((n[0] * q, n[1] * q * .82, n[2] * q))
        rows.append(row); uvs.append([(i / around, j / along) for i in range(around)])
    ids = m.grid(rows, [[(1, 1, 1)] * around] * along, uvs, 0, True)
    for j in range(along - 1): m.wrap[j * around + around - 1] = {ids[j][0]: (1, (j + 1) / along), ids[j + 1][0]: (1, (j + 2) / along)}
    m.cap(ids[0], (0, radius * .82 * 1.02, 0), (1, 1, 1), (.5, 0), 0, True)
    n = len(m.faces)
    for i in range(around): m.wrap[n - around + i] = {ids[0][i]: (i / around, 1 / along), ids[0][(i + 1) % around]: ((i + 1) / around, 1 / along)}
    return m


def table(seed, radius=.62, high=.27, low=(.22, .125, .105), tip=(.66, .50, .25)):
    """A flat coral on a short foot, covered with little upright branches."""
    rng, m = random.Random(seed), Shape()
    n = 40
    def edge(a): return radius * (1 + .16 * fbm(cos(a) * 1.5, sin(a) * 1.5, seed, 3, seed) + .05 * abs(sin(a * 9 + 3 * noise(cos(a) * 2, sin(a) * 2, 0, seed))))
    def sheet(a, r): return high * (.86 + .22 * r ** 1.6) + .035 * noise(cos(a) * r * 2.2, sin(a) * r * 2.2, seed, 7)
    rows, tones = [], []
    for y, r in ((-.1, .30), (.10, .20), (.42, .16), (.70, .24), (.84, .45)):
        rows.append([(radius * r * cos(tau * i / n) * (1 + .15 * noise(cos(tau * i / n) * 2, sin(tau * i / n) * 2, y, seed)), high * y, radius * r * sin(tau * i / n)) for i in range(n)]); tones.append([mul(low, .55 + .4 * y)] * n)
    for r in (.70, .95, 1.0, .97, .72, .40, .10):
        k = len(rows)
        under = k < 7
        rows.append([(edge(a) * r * cos(a), sheet(a, r) + (-.026 if under else 0), edge(a) * r * sin(a)) for a in (tau * i / n for i in range(n))])
        tones.append([mul(low, .8) if under else mix(low, tip, .75 * smoothstep(.8, 1.0, r) + .12)] * n)
    ids = m.grid(rows, tones, None, 0, True, True)
    m.cap(ids[-1], (0, sheet(0, 0), 0), tones[-1][0], None, 0, True)
    for k in range(250):
        r = sqrt((k + .5) / 250) * .99; a = k * 2.39996 + rng.uniform(-.1, .1)
        e = edge(a) * r
        h = rng.uniform(.030, .055) * (1.1 - .3 * r)
        out = .45 * r ** 3 + rng.uniform(-.15, .15)
        p = (e * cos(a), sheet(a, r) - .004, e * sin(a))
        d = unit((cos(a) * out + rng.uniform(-.2, .2), 1, sin(a) * out + rng.uniform(-.2, .2)))
        w = rng.uniform(.012, .016)
        lift = .55 + .45 * r ** 2
        m.limb([p, add(p, mul(d, h))], [w * 1.2, w * .72], [mul(mix(low, tip, .25), lift), tip], round_=True)
    return m


def fan(seed, size=.75, low=(.16, .020, .085), high=(.92, .20, .42), count=350):
    """A sea fan: branches grow toward empty places in a flat sheet until they fill it, then small bridges close the lace."""
    rng = random.Random(seed)
    goals = []
    while len(goals) < count:
        x, y = rng.uniform(-.62, .62), rng.uniform(.10, 1.0)
        r = hypot(x / .60, (y - .50) / .50)
        if r < 1 + .10 * noise(x * 5, y * 5, 0, seed) and y > .10 + .45 * abs(x): goals.append((x, y))
    nodes, parent = [(0., 0.)], [-1]
    step = .027
    for i in range(6): nodes.append((.004 * i * (-1) ** i, step * (i + 1))); parent.append(i)
    best = [min((hypot(g[0] - q[0], g[1] - q[1]), k) for k, q in enumerate(nodes)) for g in goals]
    alive = set(range(count))
    for _ in range(110):
        pull = {}
        for g in alive: pull.setdefault(best[g][1], []).append(g)
        new = []
        for k, gs in pull.items():
            x, y = nodes[k]
            dx = sum((goals[g][0] - x) / max(1e-6, best[g][0]) for g in gs); dy = sum((goals[g][1] - y) / max(1e-6, best[g][0]) for g in gs) + .25
            n = hypot(dx, dy)
            if n < 1e-6: continue
            q = (x + step * dx / n + rng.uniform(-.004, .004), y + step * dy / n + rng.uniform(-.003, .003))
            if any(hypot(q[0] - nodes[c][0], q[1] - nodes[c][1]) < .006 for c in range(max(0, len(nodes) - 160), len(nodes))): continue
            nodes.append(q); parent.append(k); new.append(len(nodes) - 1)
        if not new: break
        for g in list(alive):
            for k in new:
                d = hypot(goals[g][0] - nodes[k][0], goals[g][1] - nodes[k][1])
                if d < best[g][0]: best[g] = (d, k)
            if best[g][0] < step * .95: alive.discard(g)
    load = [1.0] * len(nodes)
    for k in range(len(nodes) - 1, 0, -1): load[parent[k]] += load[k]
    def deep(q): return .16 * q[0] * q[0] - .07 * q[1] ** 2 + .035 * sin(q[0] * 7 + seed) * q[1] + .02 * noise(q[0] * 6, q[1] * 6, 0, seed)
    def at(q): return (q[0] * size, q[1] * size - .02, deep(q) * size)
    def wide(k): return size * (.0042 + .0015 * load[k] ** .50)
    m = Shape()
    made = {}
    for k in range(len(nodes)):
        j, nxt = parent[k], nodes[k]
        d = sub(at(nodes[k]), at(nodes[j])) if j >= 0 else (0, 1, 0)
        d = unit(d); side = unit(cross(d, (0, 0, 1))); up = cross(side, d)
        w = wide(k)
        n = 5 if load[k] > 60 else 3
        t = clamp(1 - log2(load[k]) / 9.5)
        made[k] = ([m.point(add(at(nodes[k]), add(mul(side, w * cos(tau * i / n)), mul(up, w * sin(tau * i / n)))), mix(low, high, t)) for i in range(n)], n)
    used = set()
    for k in range(1, len(nodes)):
        (a, n), (b, q) = made[parent[k]], made[k]
        if n != q or parent[k] in used:              # a second branch starts from its own ring
            a = [m.point(m.points[a[round(i * n / q) % n]], m.colors[a[0]]) for i in range(q)]
        else: used.add(parent[k])
        for i in range(q): m.face((a[i], a[(i + 1) % q], b[(i + 1) % q], b[i])[::-1])
    grid = {}
    for k, q in enumerate(nodes): grid.setdefault((floor(q[0] / .036), floor(q[1] / .036)), []).append(k)
    for k, q in enumerate(nodes):
        if load[k] > 14: continue
        c = (floor(q[0] / .036), floor(q[1] / .036)); near = []
        for i in (-1, 0, 1):
            for j in (-1, 0, 1):
                for o in grid.get((c[0] + i, c[1] + j), ()):
                    d = hypot(q[0] - nodes[o][0], q[1] - nodes[o][1])
                    if o > k and .014 < d < .036 and parent[o] != k and parent[k] != o and parent[o] != parent[k] and load[o] < 14: near.append((d, o))
        for d, o in sorted(near)[:1]:
            m.limb([at(q), at(nodes[o])], [size * .0032] * 2, [mul(high, .8)] * 2, 3, 0, False)
    return m


def log2(x):
    from math import log
    return log(max(x, 1e-9), 2)


def sponge(seed, count=6, high=.52, low=(.20, .055, .20), top=(.80, .36, .82)):
    rng, m = random.Random(seed), Shape()
    for k in range(count):
        a = k * 2.4; r = .062 * sqrt(k)
        h = high * rng.uniform(.45, 1.0) * (1 - .05 * k); w = rng.uniform(.030, .046)
        lean = (cos(a) * r * .9 + rng.uniform(-.05, .05), sin(a) * r * .9 + rng.uniform(-.05, .05))
        n, rows, tones = 9, [], []
        for t, q in ((-.12, .85), (.12, .82), (.38, 1.0), (.62, 1.05), (.85, 1.16), (.99, 1.20), (1.0, .86), (.80, .74), (.50, .60)):
            inner = len(rows) > 6
            c = (cos(a) * r + lean[0] * max(0, t) ** 1.7, h * t, sin(a) * r + lean[1] * max(0, t) ** 1.7)
            rows.append([add(c, (w * q * cos(b) * (1 + .13 * noise(cos(b) * 2.2, sin(b) * 2.2, t * 7 + k, seed)), .006 * sin(3 * b + k) * (t > .9), w * q * sin(b) * (1 + .13 * noise(cos(b) * 2.2 + 5, sin(b) * 2.2, t * 7 + k, seed)))) for b in (tau * i / n for i in range(n))])
            tones.append([mul(low, .35 if t < .8 else .8) if inner else mul(mix(low, top, smoothstep(0, 1, t)), 1 + .22 * noise(i * .9, t * 16, k, seed)) for i in range(n)])
        m.grid(rows, tones, None, 0, True, True)
    # tube rows run counterclockwise from above, so their outside needs the flip above
    return m


def lettuce(seed, size=.36, low=(.16, .20, .06), high=(.70, .88, .42), sheets=8):
    """Thin curled plates around a middle, pale at their growing edge."""
    rng, m = random.Random(seed), Shape()
    for k in range(sheets):
        a0 = k * 2.4; ring = .25 + .75 * k / sheets
        spread, n = rng.uniform(1.1, 1.7), 14
        rows, tones = [], []
        for j in range(6):
            t = j / 5
            row, tone = [], []
            for i in range(n + 1):
                u = 2 * i / n - 1
                a = a0 + u * spread * (.45 + .55 * t)
                reach = size * (.10 + ring * .92 * t ** .9) * (1 - .22 * u * u)
                rise = size * (.95 - .62 * ring) * t ** .75 * (1 - .25 * u * u) + size * .055 * t * t * sin(u * 7 + k * 2 + 1.5 * noise(u * 3, k, 0, seed)) + size * .05 * t
                row.append((reach * cos(a), rise - .02, reach * sin(a)))
                tone.append(mul(mix(low, high, .30 * t + .70 * smoothstep(.80, 1, max(t, abs(u) * t))), 1 + .16 * noise(u * 9, t * 6, k, seed)))
            rows.append(row); tones.append(tone)
        m.grid(rows, tones, None, 0, False, True)
    return m


def soft(seed, size=.42, low=(.62, .30, .26), high=(1.0, .26, .22), count=26):
    """A soft tree coral: clear swollen stems with tight bunches of polyps."""
    rng, m = random.Random(seed), Shape()
    def bunch(p, d, r):
        for i in range(11):
            y = 1 - 1.55 * (i + .5) / 11; a = i * 2.4; q = sqrt(max(0, 1 - y * y))
            u, v = frame(d)
            o = unit(add(mul(d, y), add(mul(u, q * cos(a)), mul(v, q * sin(a)))))
            w = r * .33
            m.limb([add(p, mul(o, r * .30)), add(p, mul(o, r))], [w * .7, w], [mul(high, .6), mul(high, rng.uniform(.9, 1.35))], round_=True)
    def grow(p, d, long, r, n):
        path = [p]
        for i in range(4):
            d = unit(add(d, (rng.uniform(-.2, .2), .12, rng.uniform(-.2, .2)))); p = add(p, mul(d, long / 4)); path.append(p)
        m.limb(path, [r * x for x in (1.2, 1.05, 1.0, .9, .7)], [mul(low, .8 + .06 * i) for i in range(5)], round_=True)
        if n == 0: bunch(p, d, size * .062 * rng.uniform(.85, 1.2)); return
        for k in range(4):
            u, v = frame(d); a = k * 1.7 + rng.random()
            grow(path[2 + k % 3], unit(add(mul(d, .8), add(mul(u, cos(a) * .85), mul(v, sin(a) * .85)))), long * rng.uniform(.52, .72), r * .62, n - 1)
    grow((0, -.04, 0), (0, 1, 0), size * .46, size * .085, 2)
    return m


def anemone(seed, size=.20, count=88):
    rng, m = random.Random(seed), Shape()
    low, high, tip = (.10, .085, .040), (.33, .29, .13), (.72, .22, .52)
    rows = [[(size * r * cos(tau * i / 12), size * y, size * r * sin(tau * i / 12)) for i in range(12)] for y, r in ((-.3, .62), (.1, .58), (.35, .72), (.42, .80), (.40, .60), (.36, .3))]
    ids = m.grid(rows, [[(.46, .13, .10)] * 12] * 4 + [[low] * 12] * 2, None, 0, True, True)
    m.cap(ids[-1], (0, size * .35, 0), low, None, 0, True)
    for k in range(count):
        r = sqrt((k + .5) / count); a = k * 2.39996
        p = (size * .80 * r * cos(a), size * .39, size * .80 * r * sin(a))
        flow = (.32, 0, .10)
        d = unit(add((cos(a) * r * 1.05, .95 - .45 * r, sin(a) * r * 1.05), flow))
        long, path = size * rng.uniform(.75, 1.10), [p]
        for i in range(4):
            d = unit(add(d, (rng.uniform(-.26, .26) + .05, rng.uniform(-.15, .16), rng.uniform(-.20, .20)))); p = add(p, mul(d, long / 4)); path.append(p)
        w = size * .046
        m.limb(path, [w * x for x in (1.0, .95, .85, .72, .86)], [low, mix(low, high, .6), high, mul(high, 1.1), tip], round_=True)
    return m


def clam(length_=.46):
    """Slots: 0 shell, 1 mantle."""
    m = Shape(); n, h = 32, 6
    L, H, W = length_, length_ * .56, length_ * .30
    def lip(u):
        fold = cos(tau * 4.5 * u + .4)
        env = sin(pi * clamp(u * .96 + .02)) ** .55
        return env, fold
    def valve(u, v, s):
        env, fold = lip(u)
        x = (u - .5) * L * (.45 + .55 * v ** .6)
        y = H * v * (.30 + .70 * env) + .050 * L / .46 * fold * v ** 2 * env
        z = s * (W * env * (sin(pi * .5 * v ** .7) * .85 + .15 * v) + .030 * fold * v * s * env * .9 + .012 * s * 0)
        ridges = 0
        return (x, y, z + s * ridges)
    for s in (1, -1):
        rows, tones = [], []
        for j in range(h + 1):
            v = j / h
            rows.append([valve(i / n, v, s) for i in range(n + 1)])
            tones.append([mul(mix((.30, .25, .17), (.88, .82, .68), smoothstep(.3, 1, v)), .8 + .35 * (.5 + .5 * sin(v * 58)) + .18 * noise(i * .3, j * .4, 0, 3)) for i in range(n + 1)])
        m.grid(rows, tones, None, 0, False, s < 0)
        rows2 = [[add(p, (0, -.004 * j, -s * (.010 + .006 * j))) for p in rows[-1]] for j in range(3)]
        m.grid([rows[-1]] + rows2, [tones[-1]] * 4, None, 0, False, s < 0)
    rows, tones = [], []
    for j in range(13):
        w = 2 * j / 12 - 1
        row, tone = [], []
        for i in range(n + 1):
            u = i / n
            env, fold = lip(u)
            a, b = valve(u, 1, 1), valve(u, 1, -1)
            t = .5 + .5 * w * .96
            p = mix(b, a, t)
            frill = .008 * sin(u * 31 + 3 * w) * abs(w) ** 6
            sag = .055 * (1 - w * w) ** .7 * env
            hole = .035 * bell(hypot((u - .62) / .06, w / .30))
            row.append((p[0], p[1] - .004 - sag - hole + .012 * abs(w) ** 4 + frill, p[2]))
            spots = smoothstep(.15, .55, noise(u * 60, w * 13, 0, 4))
            c = mix((.052, .110, .150), (.10, .26, .27), smoothstep(-.4, .5, noise(u * 22, w * 7, 0, 5)))
            c = mix(c, (.34, .52, .38), .55 * spots * smoothstep(.2, .7, abs(w))); c = mix(c, (.10, .035, .16), .8 * smoothstep(.35, .05, abs(w)))
            c = mix(c, (.02, .02, .05), bell(hypot((u - .62) / .04, w / .2)))
            tone.append(c)
        rows.append(row); tones.append(tone)
    m.grid(rows, tones, None, 1, False, True)
    return m


def boulder(seed, detail=13):
    m = Shape(); rows, tones = [], []
    n = detail * 2
    for j in range(1, detail):
        a = pi * j / detail; row, tone = [], []
        for i in range(n):
            d = (sin(a) * cos(tau * i / n), cos(a), sin(a) * sin(tau * i / n))
            r = 1 + .42 * fbm(d[0] * 1.7, d[1] * 1.7, d[2] * 1.7, 5, seed, .55) + .06 * abs(noise(d[0] * 9, d[1] * 9, d[2] * 9, seed))
            row.append((d[0] * r, d[1] * r * .72, d[2] * r)); tone.append(crust(d[0] * 2.3 + seed, d[1] * 2.3, d[2] * 2.3, d[1]))
        rows.append(row); tones.append(tone)
    ids = m.grid(rows, tones, None, 0, True)
    m.cap(ids[0], (0, .74, 0), tones[0][0], None, 0, True); m.cap(ids[-1], (0, -.74, 0), tones[-1][0])
    return m


def crust(x, y, z, up=1.0):
    """Reef rock: pink and violet crusts, ochre and green turf."""
    c = mix((.105, .070, .045), (.060, .066, .028), smoothstep(-.3, .4, noise(x * 1.3, y * 1.3, z * 1.3, 31)))
    c = mix(c, (.27, .055, .085), .80 * smoothstep(.02, .30, noise(x * 1.9, y * 1.9, z * 1.9, 32)))
    c = mix(c, (.12, .050, .155), .75 * smoothstep(.12, .38, noise(x * 1.6, y * 1.6, z * 1.6, 33)))
    c = mix(c, (.36, .145, .028), .80 * smoothstep(.26, .46, noise(x * 2.4, y * 2.4, z * 2.4, 34)))
    return mul(c, (.80 + .55 * fbm(x * 9, y * 9, z * 9, 3, 35)) * (.55 + .45 * smoothstep(-.6, .5, up)))


def carpet(seed, radius=.42, tufts=23):
    """Undergrowth: many small tufts of coral in mixed colors."""
    rng, m = random.Random(seed), Shape()
    tones = ((1.0, .30, .16), (.95, .16, .34), (1.0, .56, .10), (.42, .16, .62), (.38, .50, .10), (.92, .44, .40), (.16, .40, .34))
    for k in range(tufts):
        r = radius * sqrt((k + .5) / tufts); a = k * 2.4 + rng.uniform(-.3, .3); c = mul(rng.choice(tones), rng.uniform(.6, 1)); size = rng.uniform(.030, .075) * (1.25 - .5 * r / radius)
        for i in range(rng.randint(4, 6)):
            b = i * 2.4 + k; lean = rng.uniform(.2, .9)
            d = unit((cos(b) * lean, 1, sin(b) * lean)); p = (r * cos(a) + cos(b) * size * .22, -.03, r * sin(a) + sin(b) * size * .22)
            m.limb([p, add(p, mul(d, .03 + size * rng.uniform(.7, 1.2)))], [size * .19, size * rng.uniform(.10, .17)], [mul(c, .30), c], round_=True)
    return m


def rubble(seed, radius=.5, count=44):
    """Broken bits of old coral on the sand."""
    rng, m = random.Random(seed), Shape()
    for k in range(count):
        r, a, b = radius * rng.random() ** .7, rng.uniform(0, tau), rng.uniform(0, tau); w = rng.uniform(.006, .017); long = w * rng.uniform(1.5, 5)
        p = (r * cos(a), w * .3, r * sin(a)); q = add(p, (long * cos(b), rng.uniform(-.2, .5) * w, long * sin(b))); c = mul(mix((.62, .54, .42), (.46, .26, .24), rng.random() ** 2), rng.uniform(.6, 1))
        m.limb([p, q], [w, w * .7], [c, c], round_=True)
    return m


# ---- Fish ----------------------------------------------------------------
def fish(profile, color, long=.12, fat=.36, tail=.24, fork=.55, dorsal=.22, bend=0.0, rows_=9, around=6):
    """profile lists (place 0 to 1 from the snout, upper, lower) in body lengths. color(t, h, part) gives linear rgb; h is -1 to 1."""
    m = Shape(); rows, tones = [], []
    def sway(p): t = max(0, .35 - p[0]); return (p[0], p[1], p[2] + bend * t * t)
    for j in range(rows_ + 1):
        t = (j / rows_) ** 1.15
        up, low = spline([q[1:] for q in profile], t * (len(profile) - 1))
        w = fat * .5 * (up + low) * (1 - .35 * t)
        row, tone = [], []
        for i in range(around):
            a = tau * i / around
            y = (up if sin(a) > 0 else low) * sin(a)
            row.append(sway((.5 - t, y, w * cos(a)))); tone.append(color(t, y / max(up, low, 1e-6), 0))
        rows.append(row); tones.append(tone)
    ids = m.grid(rows, tones, None, 0, True)
    m.cap(ids[0], (.505, 0, 0), tones[0][0], None, 0, True); m.cap(ids[-1], sway((-.505, 0, 0)), tones[-1][0])
    def fin(points, part):
        # thin sheet with two sides
        for s in (1, -1):
            k = [m.point(sway((x, y, z + s * .002)), color(.5 - x, y, part)) for x, y, z in points]
            for i in range(1, len(k) - 1): m.face((k[0], k[i], k[i + 1])[::s], 0)
    t = tail
    fin([(-.47, 0, 0), (-.48, .030, 0), (-.50 - t * .55, t * .62, 0), (-.50 - t, t * .80, 0), (-.50 - t * (1 - fork * .6), t * .30, 0), (-.50 - t * (1 - fork), 0, 0)], 1)
    fin([(-.47, 0, 0), (-.50 - t * (1 - fork), 0, 0), (-.50 - t * (1 - fork * .6), -t * .30, 0), (-.50 - t, -t * .80, 0), (-.50 - t * .55, -t * .62, 0), (-.48, -.030, 0)], 1)
    def top(x): u, l = spline([q[1:] for q in profile], clamp(.5 - x) * (len(profile) - 1)); return u, l
    for s, start, end, high in ((0, .20, -.36, dorsal), (1, -.02, -.36, dorsal * .75)):
        base = [lerp(start, end, i / 6) for i in range(7)]
        y0 = [top(x)[s] * .92 for x in base]
        lift = [y + high * q for y, q in zip(y0, (0, .55, .72, .70, .66, .72, .30))]
        sign = -1 if s else 1
        for i in range(0, 6): fin([(base[i], sign * y0[i], 0), (base[i + 1], sign * y0[i + 1], 0), (base[i + 1] - .05, sign * lift[i + 1], 0), (base[i] - .05 * (i > 0), sign * lift[i], 0)], 2)
    for s in (1, -1):
        w = fat * .5 * sum(top(.22)) * .9
        fin([(.22, -.03, s * w), (.10, .03, s * (w + .035)), (.02, -.02, s * (w + .05)), (.10, -.07, s * (w + .025))], 3)
        # eye
        u, l = top(.37); wz = fat * .5 * (u + l) * .93
        c, o = (.37, u * .28, s * wz * .86), .023
        ring = [m.point(add(c, (o * cos(tau * i / 6), o * sin(tau * i / 6), s * .010)), (.85, .75, .35) if long > .09 else (.7, .7, .6)) for i in range(6)]
        t2 = m.point(add(c, (0, 0, s * .022)), (.003, .003, .003))
        inner = [m.point(add(c, (o * .66 * cos(tau * i / 6), o * .66 * sin(tau * i / 6), s * .018)), (.003, .003, .003)) for i in range(6)]
        for i in range(6):
            q = (i + 1) % 6
            m.face((ring[i], ring[q], inner[q], inner[i])[::s]); m.face((inner[i], inner[q], t2)[::s])
    m.points = [mul(p, long) for p in m.points]; m.uvs = [(.5, .5)] * len(m.points)
    return m


# ---- Water, light and dust ----------------------------------------------
FOG, HAZE = (.0055, .092, .185), .115
EYEPOINT = (0.0, 1.10, 2.78)
FAR, CEILING = 13.0, 4.6                 # radius of the painted water, height of the surface above the camera
GLOW = 3.2                               # brightness of white in the picture of the water
CLEAR = .50                              # how solid the upper part of the painted water is; sunlight passes it


def ripple(x, z):
    """Slope of the sea surface."""
    gx = gz = 0.0
    for a, k, size, t in _SWELL:
        c = size * cos(k * (x * cos(a) + z * sin(a)) + t)
        gx += c * cos(a); gz += c * sin(a)
    return gx, gz
_r = random.Random(3)
_SWELL = [(_r.uniform(-.9, .9) + (pi if _r.random() < .3 else 0) + .9, tau / w, .115 * w ** .12, _r.uniform(0, tau)) for w in (3.4, 2.5, 1.9, 1.45, 1.1, .85, .66, .5, .39, .3, .23, .18)]


def water_color(d, spread=None):
    """What one sees in direction d: open water, or the rippled surface from below. Linear rgb before the haze is taken out.
    `spread` holds directions inside the same dot of the picture; the edges of the bright patches are their average, so they have no steps."""
    x, y, z = d
    side = unit((SUN[0], 0, SUN[2])); flat = hypot(x, z)
    toward = (x * side[0] + z * side[2]) / max(flat, 1e-6)
    warm = clamp(.5 + .5 * toward) ** 2.2
    e = asin(clamp(y, -1, 1))
    deep, level, high = (.0008, .017, .055), FOG, mix((.006, .110, .215), (.018, .23, .33), warm)
    c = mix(deep, level, smoothstep(-.60, .02, e)) if e < .02 else mix(level, high, smoothstep(.02, .62, e))
    c = mix(c, (.018, .20, .31), .42 * warm * smoothstep(-.25, .35, e))
    if e > .06:
        t = CEILING / y
        px, pz = x * t, z * t
        gx, gz = ripple(px, pz)
        near = exp(-t * .060)
        # Light from the sky enters inside a window overhead; the ripples tear its edge into pieces.
        sun = dot(d, unit((SUN[0] * .95, .60, SUN[2] * 1.5)))
        glow = exp(-(1 - sun) * 9)
        edge = .63 - .27 * glow
        window = 0.0
        for a, b, c1 in spread or (d,):
            k = CEILING / b; g, h = ripple(a * k, c1 * k)
            window += smoothstep(edge - .085, edge + .120, b + (g * a + h * c1) * .95)
        window /= len(spread or (d,))
        sky = mix((.16, .56, .66), (1.5, 2.2, 2.1), glow)
        sky = add(sky, mul((2.2, 2.3, 2.0), exp(-(1 - sun) * 60)))
        below = mix((.005, .080, .160), (.016, .170, .265), clamp(.5 + 1.5 * gx))
        c = mix(c, mix(below, sky, window), near * smoothstep(.06, .24, e) * (.60 + .40 * window))
    # Soft shafts far away, fanning out from the sun.
    s = unit((SUN[0], SUN[1], SUN[2]))
    u, v = frame(s)
    a = atan2(dot(d, u), dot(d, v))
    def shaft(a): return max(0, .5 + .9 * noise(a * 7.5, 0, 0, 41) + .5 * noise(a * 19, 0, 0, 42))
    beam = shaft(a); meet = smoothstep(pi - .10, pi, abs(a)) / 2          # both ends of the turn around the sun come together
    if meet > 0: beam = lerp(beam, shaft(a - tau if a > 0 else a + tau), meet)
    c = add(c, mul((.030, .150, .150), beam * warm * smoothstep(-.42, .15, e) * smoothstep(.62, .28, e) * .75))
    return c




def clear_haze(c, solid=1.0):
    """The haze goes on top of the painted water, so take it out of the picture first."""
    f = 1 - exp(-HAZE * (FAR - .5))
    f = min(f, .88)
    return tuple(clamp((x - f * h) / (1 - f) / GLOW, 0, 1) for x, h in zip(c, FOG))


PANES = {"Open Water": (-62, 62, -40, 37, 2304, 1440), "Water Behind": (62, 298, -40, 37, 1152, 512), "Sunlit Surface": (-180, 180, 37, 90, 640, 640)}
ACROSS, ALONG = {"Open Water": 14, "Water Behind": 28}, 7
EDGE = 16                                # dots painted beyond the border of a pane: MacPoly repeats pictures, so a border without them mixes with the opposite one
DISC = 55.0                              # the surface overhead is a round picture, straight up in its middle, that reaches this many degrees down
def pane_way(name, u, v):
    """The direction at a place on a pane, 0 to 1 from border to border. The panes meet in exactly the same points."""
    if name == "Sunlit Surface":
        x, y = (u - .5) * 2 * DISC, (v - .5) * 2 * DISC; r = hypot(x, y); e = (90 - r) * pi / 180
        return (cos(e) * x / r, sin(e), cos(e) * y / r) if r > 1e-9 else (0.0, 1.0, 0.0)
    a0, a1, e0, e1, _, _ = PANES[name]
    a, e = lerp(a0, a1, u), lerp(e1, e0, v) * pi / 180
    a = (a - 360 if a > 180 else a) * pi / 180
    return (cos(e) * sin(a), sin(e), -cos(e) * cos(a))
def pane_size(name):
    w, h = PANES[name][4:]
    return (w, h) if name == "Sunlit Surface" else (w + 2 * EDGE, h + 2 * EDGE)
def pane_color(name):
    w, h = PANES[name][4:]; W, H = pane_size(name); round_ = name == "Sunlit Surface"
    dots = [(x / w, y / h) for x, y in ((-.42, -.14), (-.14, .42), (.14, -.42), (.42, .14), (-.28, .14), (.28, -.14))]
    dim = mul(FOG, (1 - CLEAR) * exp(-HAZE * (FAR - .5)))        # what the half clear surface shows of the water behind it
    def color(u, v):
        if not round_: u, v = (u * W - EDGE) / w, (v * H - EDGE) / h
        d = pane_way(name, u, v)
        c = water_color(d, [pane_way(name, u + x, v + y) for x, y in dots] if v < .55 or round_ else None)
        if round_: return clear_haze(sub(mix(FOG, c, smoothstep(.5, 8, from_opening(d))), dim))
        # Above the picture the water fades to what shows through the opening in the surface.
        rise = smoothstep(31, 37, asin(d[1]) * 180 / pi)
        if rise > 0: near = from_opening(d); c = mix(c, FOG, rise * (1 - smoothstep(.5, 2.2, near) * smoothstep(.5, 8, near)))
        return clear_haze(c)
    return color
def from_opening(d):
    """Metres from the opening in the surface, along the sun's path to the reef, high above the picture. A see-through surface would still
    throw a full shadow in the live view, while the realistic view lets part of the sun pass."""
    q = add(EYEPOINT, mul(d, FAR)); near = 9.0
    for i in range(7):
        t = (q[1] - lerp(-.4, 2.8, i / 6)) / SUN[1]; x, z = q[0] - t * SUN[0], q[2] - t * SUN[2]
        near = min(near, hypot(max(0, abs(x) - 7), max(0, -9 - z, z - 5)))
    return near
def opening(u, v): return (1, 1, 1, smoothstep(.5, 2.2, from_opening(pane_way("Sunlit Surface", u, v))))


def pane_mesh(name):
    m = Shape(); rows, uvs = [], []
    if name == "Sunlit Surface":
        # The lowest ring has the same points as the upper border of the panes below it.
        ring = [pane_way(n, i / ACROSS[n], 0) for n in ACROSS for i in range(ACROSS[n])]
        for j in range(ALONG):
            e = lerp(90, 37, (j + 1) / ALONG); flat = [unit((x, 0, z)) for x, _, z in ring]
            ways = ring if j == ALONG - 1 else [(x * cos(e * pi / 180), sin(e * pi / 180), z * cos(e * pi / 180)) for x, _, z in flat]
            r = (90 - e) / DISC / 2
            rows.append([m.point(add(EYEPOINT, mul(d, FAR)), (1, 1, 1), (.5 + r * f[0], .5 + r * f[2])) for d, f in zip(ways, flat)])
        top = m.point(add(EYEPOINT, (0, FAR, 0)), (1, 1, 1), (.5, .5)); n = len(ring)
        for i in range(n):
            k = (i + 1) % n; m.face((rows[0][k], top, rows[0][i]))
            for a, b in zip(rows, rows[1:]): m.face((b[k], a[k], a[i], b[i]))
        return m
    across, (w, h), (W, H) = ACROSS[name], PANES[name][4:], pane_size(name)
    for j in range(ALONG + 1):
        v = j / ALONG
        rows.append([add(EYEPOINT, mul(pane_way(name, i / across, v), FAR)) for i in range(across + 1)]); uvs.append([((EDGE + i / across * w) / W, (EDGE + v * h) / H) for i in range(across + 1)])
    m.grid(rows, [[(1, 1, 1)] * (across + 1)] * (ALONG + 1), uvs, 0, False, True)
    return m


def beam_alpha(u, v):
    """A soft sheaf of light, bright at the top."""
    side = sin(pi * u) ** 1.6
    streak = clamp(.42 + .85 * noise(u * 9 + 3, v * .35, 0, 51) + .5 * noise(u * 24, v * .5, 0, 52) + .2 * noise(u * 60, v * .8, 0, 53))
    return (1, 1, 1, side * streak * smoothstep(0, .10, v) * (1 - v) ** 1.25)


def beams(places):
    """Long soft sheets along the sunlight that face the camera."""
    m = Shape()
    for x, y, z, wide, long, strength in places:
        top = add((x, y, z), mul(SUN, long * .5)); low = sub((x, y, z), mul(SUN, long * .5))
        view = unit(sub(EYEPOINT, (x, y, z)))
        side = unit(cross(SUN, view))
        ids = [m.point(add(p, mul(side, k * w * wide / 2)), (1, 1, 1, strength), uv) for p, k, w, uv in ((top, -1, .75, (0, 0)), (top, 1, .75, (1, 0)), (low, 1, 1.25, (1, 1)), (low, -1, 1.25, (0, 1)))]
        n = cross(sub(m.points[ids[1]], m.points[ids[0]]), sub(m.points[ids[2]], m.points[ids[0]]))
        m.face(ids if dot(n, view) > 0 else ids[::-1])
    return m


def motes(seed, count, box, size):
    rng, m = random.Random(seed), Shape()
    for _ in range(count):
        p = tuple(rng.uniform(a, b) for a, b in box); r = size * rng.uniform(.4, 1.3)
        if length(sub(p, EYEPOINT)) < .8: continue
        c = [m.point(add(p, mul(d, r * rng.uniform(.6, 1.2))), (1, 1, 1), (.5, .5)) for d in ((1, -.5, -.6), (-1, -.5, -.6), (0, -.5, 1), (0, 1, 0))]
        for f in ((0, 1, 2), (0, 3, 1), (1, 3, 2), (2, 3, 0)): m.face([c[i] for i in f])
    return m


def bubble():
    m = Shape(); rows = [[(sin(pi * j / 5) * cos(tau * i / 8), cos(pi * j / 5) * .82, sin(pi * j / 5) * sin(tau * i / 8)) for i in range(8)] for j in range(1, 5)]
    ids = m.grid(rows, [[(1, 1, 1)] * 8] * 4, None, 0, True)
    m.cap(ids[0], (0, .82, 0), (1, 1, 1), None, 0, True); m.cap(ids[-1], (0, -.82, 0), (1, 1, 1))
    return m
