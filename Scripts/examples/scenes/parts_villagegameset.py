"""Chunky low-poly building kit for the village game set.

Every asset takes its colors from one small picture of color ramps, so the whole set shares one material.
While an asset is built, the slot of a face is a pair (ramp name, tone from 0 dark to 1 light).
"""
import struct, zlib
from kit import *
from scenes.parts_studio import icosphere

RAMPS = {  # from shade to sunlight, sRGB
    "grass": ("#3d6140", "#74973e", "#b0be47", "#e4d164"), "leaf": ("#264f45", "#437a42", "#7fa53f", "#c8c750"),
    "pine": ("#1b3f4a", "#25645a", "#4b8d55", "#a0b657"), "gold": ("#9c4a24", "#d67c28", "#f2ac38", "#ffdf73"),
    "red roof": ("#5e2130", "#ad4228", "#e46c34", "#faa95c"), "teal roof": ("#1c3a52", "#28636f", "#46938d", "#94c9a6"),
    "straw": ("#85451f", "#c98431", "#edb850", "#fce08c"), "plaster": ("#a98270", "#d8b999", "#f3dfbd", "#fff5dc"),
    "timber": ("#35202a", "#573029", "#824c31", "#b67a4a"), "wood": ("#623829", "#94593a", "#c4884c", "#eabb78"),
    "stone": ("#4a435f", "#756d82", "#a59b9f", "#ddd0bd"), "cobble": ("#695a6b", "#94837f", "#c3ae95", "#ecdcb8"),
    "path": ("#80563c", "#b08250", "#d8b075", "#f0d49c"), "soil": ("#3a2532", "#643a35", "#935d40", "#bf8a54"),
    "water": ("#16526e", "#23859a", "#5cc0c8", "#eef6ff"), "iron": ("#1d1c28", "#363545", "#5a5a6c", "#9094a2"),
    "white": ("#a898a8", "#dccfc8", "#f8eede", "#fffaf0"), "red": ("#6d1b2c", "#b32b2f", "#e04a38", "#ff8a5e"),
    "blue": ("#1d2f58", "#2f558c", "#4f86b8", "#97c4dc"), "plum": ("#40214f", "#74387a", "#ab5c9a", "#e59fbf"),
    "orange": ("#a53d1c", "#dc6a20", "#f8952f", "#ffc863"), "green": ("#2f5c2c", "#5a8f30", "#92bd3c", "#d4e070"),
    "glow": ("#e86f1c", "#ff9a30", "#ffbe55", "#ffe09a"), "burlap": ("#76563f", "#a78460", "#d0ae82", "#eed6aa"),
}
ROWS, TONES = list(RAMPS), 32


def palette():
    """The picture: one row for each ramp, dark to light."""
    def color(ramp, t):
        stops = [tuple(int(c[i:i + 2], 16) for i in (1, 3, 5)) for c in RAMPS[ramp]]
        i = min(2, int(t * 3))
        return "#" + "".join(f"{round(v):02x}" for v in mix(stops[i], stops[i + 1], t * 3 - i))
    return [[color(r, k / (TONES - 1)) for k in range(TONES)] for r in ROWS]


def png(path, width, height, rows):
    """Write a picture. Each row is bytes, three for each pixel, from the top down."""
    def part(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
                     + part(b"IDAT", zlib.compress(b"".join(b"\0" + r for r in rows), 9)) + part(b"IEND", b""))


def uv(ramp, t): return ((.5 + clamp(t, 0, 1) * (TONES - 1)) / TONES, (ROWS.index(ramp) + .5) / len(ROWS))


def asset(s, name, m, at=(0, 0, 0), turn=0.0, scale=1.0, up=.12, rise=.14, vary=.05, tilt=(0, 0)):
    """Add a finished asset. Faces that look up are lighter, and every asset grows lighter towards its top."""
    from core import b64
    m.clean()
    low, high = min(p[1] for p in m.points), max(p[1] for p in m.points)
    rng, uvs, slots = random.Random(name.rstrip(" 0123456789")), [], []
    for f, (ramp, t) in zip(m.faces, m.slots):
        n = m.normal(f)
        t += up * n[1] + rng.uniform(-vary, vary)
        for i in f:
            uvs += uv(ramp, t + (rise * ((m.points[i][1] - low) / max(.01, high - low) - .5) if ramp != "glow" else 0))
        slots.append({"glow": 1, "water": 2}.get(ramp, 0))
    used = sorted(set(slots))
    s.tool("build_steps", label=name, steps=[
        {"op": "mesh.add", "id": name, "meshID": name + " Mesh", "name": name, "positions": b64("d", (v for p in m.points for v in p)),
         "counts": b64("I", (len(f) for f in m.faces)), "indices": b64("I", (i for f in m.faces for i in f)), "uvs": b64("f", uvs),
         "materials": b64("I", [used.index(k) for k in slots])},
        *({"op": "material.assign", "id": name, "slot": i, "materialID": ("Village Palette", "Warm Light", "Clear Water")[k]} for i, k in enumerate(used))])
    s.place(name, at, (tilt[0], turn, tilt[1]), scale)
    s.triangles[name] = sum(len(f) - 2 for f in m.faces)
    return name


# ---- Solids --------------------------------------------------------------
def block(w, h, d, ramp, t=.5, bevel=.04, taper=1.0, under=False, face=""):
    """A box on Y = 0. Bevels go only where people look, which keeps an asset light: along the upright edges of posts,
    around the top of flat stones, and around the front (+Z) of stones in a wall (`face="front"`).
    Only `under` gives it a lower side, which mostly rests on something."""
    slot, x, z, c = (ramp, t), w / 2, d / 2, min(bevel, w / 3, d / 3, h / 2.2)
    if bevel < .025:
        m = box(w, h, d).set(slot, False)
    else:
        m = Mesh()
        if face == "front":
            rows = [[(x - i, i, k), (x - i, h - i, k), (i - x, h - i, k), (i - x, i, k)] for k, i in ((-z, 0), (z - c, 0), (z, c))]
        elif h > 1.5 * max(w, d):
            rows = [[(x, y, z - c), (x - c, y, z), (c - x, y, z), (-x, y, z - c), (-x, y, c - z), (c - x, y, -z), (x - c, y, -z), (x, y, c - z)][::-1] for y in (0, h)]
        else:
            rows = [[(x - i, y, i - z), (i - x, y, i - z), (i - x, y, z - i), (x - i, y, z - i)] for y, i in ((0, 0), (h - c, 0), (h, c))]
        ids = m.grid(rows, True, slot, False)
        m.face(ids[-1], slot)
        if under: m.face(ids[0][::-1], slot)
        if m.normal(m.faces[-2 if under else -1])[2 if face else 1] < 0: m.faces = [f[::-1] for f in m.faces]
    return m.bend(lambda x, y, z: (x * lerp(1, taper, y / h), y, z * lerp(1, taper, y / h))) if taper != 1 else m


def hexa(m, low, high, slot, skip=()):
    """A solid between two quads, always facing outward. `skip` leaves out hidden sides."""
    p = list(low) + list(high)
    i = [m.point(q) for q in p]
    middle = mul(tuple(map(sum, zip(*p))), 1 / 8)
    for k, f in enumerate(((0, 1, 2, 3), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7))):
        if k in skip: continue
        g = tuple(i[k] for k in f)
        center = mul(tuple(map(sum, zip(*(p[k] for k in f)))), .25)
        m.face(g if dot(m.normal(g), sub(center, middle)) > 0 else g[::-1], slot)


def beam(m, a, b, w, d, ramp="timber", t=.45, out=(0, 0, 1), bevel=.02, on_wall=False):
    """A bar from a to b. `d` is its size along `out`. A bar on a wall needs no back and no ends."""
    y = unit(sub(b, a))
    z = unit(sub(out, mul(y, dot(out, y))))
    x, p, q = cross(y, z), w / 2, d / 2
    c = min(max(bevel, .022), w / 3, d / 3)
    if on_wall and w <= .115: ring = [(p, -q), (p, q), (-p, q), (-p, -q)]
    elif on_wall: ring = [(p, -q), (p, q - c), (p - c, q), (c - p, q), (-p, q - c), (-p, -q)]
    elif bevel <= 0: ring = [(p, -q), (p, q), (-p, q), (-p, -q)]
    else: ring = [(p, c - q), (p, q - c), (p - c, q), (c - p, q), (-p, q - c), (-p, c - q), (c - p, -q), (p - c, -q)]
    part = Mesh()
    ids = part.grid([[add(e, add(mul(x, u), mul(z, v))) for u, v in ring] for e in (a, b)], not on_wall, (ramp, t), False, flip=True)
    if not on_wall: part.face(ids[0], (ramp, t)); part.face(ids[1][::-1], (ramp, t))
    return m.join(part)


def turned(profile, sides, ramp, t=.5, turn=0.0):
    m = lathe(profile, sides, 0, False).set((ramp, t), False)
    return m.bend(lambda x, y, z: rotate((x, y, z), (0, turn, 0))) if turn else m


def blob(radius, ramp, t=.5, seed=1, detail=1, rough=.12, squash=(1, 1, 1), light=.16, half=False):
    """An uneven faceted ball, lighter on top. Detail -1 is a tiny bud with eight faces, and `half` leaves out the lower side."""
    rng, m = random.Random(seed), icosphere(radius, max(0, detail))
    if detail < 0:
        m = Mesh()
        for p in ((1, 0, 0), (0, 0, 1), (-1, 0, 0), (0, 0, -1), (0, 1, 0), (0, -1, 0)): m.point(mul(p, radius * 1.15))
        for i in range(4): m.face(((i + 1) % 4, i, 4)); m.face((i, (i + 1) % 4, 5))
    if half:
        keep = [f for f in m.faces if m.normal(f)[1] > -.25]
        m.faces, m.slots, m.smooth = keep, [0] * len(keep), [False] * len(keep)
    m.points = [mul(p, rng.uniform(1 - rough, 1 + rough)) for p in m.points]
    m.bend(lambda x, y, z: (x * squash[0], y * squash[1], z * squash[2]))
    m.smooth = [False] * len(m.faces)
    m.slots = [(ramp, t + light * m.normal(f)[1] + rng.uniform(-.05, .05)) for f in m.faces]
    return m


def boulder(radius, seed, ramp="stone", t=.5, moss=False, detail=2):
    """A stone with large flat faces, standing on Y = 0."""
    rng, m = random.Random(seed), icosphere(radius, detail)
    cuts = [(unit((rng.gauss(0, 1), rng.gauss(.2, .8), rng.gauss(0, 1))), rng.uniform(.62, .86) * radius) for _ in range(13)]
    def cut(x, y, z):
        p = (x, y, z)
        for n, far in cuts:
            over = dot(p, n) - far
            if over > 0: p = sub(p, mul(n, over))
        return p[0] * 1.15, max(-.3 * radius, p[1] * .85) + .28 * radius, p[2]
    m.bend(cut).set((ramp, t), False)
    m.slots = [("grass", .55) if moss and m.normal(f)[1] > .8 else (ramp, t + .12 * m.normal(f)[1]) for f in m.faces]
    return m


def pebble(m, x, y, z, radius, height, rng, ramp="cobble", t=.5, sides=6, stretch=1.0, turn=0.0):
    """A paving stone without the underside, which nobody sees."""
    a0, rings = rng.uniform(0, tau), []
    spread = [rng.uniform(.86, 1.1) for _ in range(sides)]
    for k, h in ((1.08, -.03), (.86, height)):
        row = []
        for i in range(sides):
            a = -(a0 + tau * i / sides)
            p, q = radius * k * spread[i] * cos(a) * stretch, radius * k * spread[i] * sin(a)
            row.append(m.point((x + p * cos(turn) - q * sin(turn), y + h, z + p * sin(turn) + q * cos(turn))))
        rings.append(row)
    for a, b in zip(rings, rings[1:]):
        for i in range(sides):
            j = (i + 1) % sides
            m.face((a[i], a[j], b[j], b[i]), (ramp, t))
    m.face(tuple(rings[-1]), (ramp, t + .06))


def ring_blocks(m, radius, y, count, h, d, ramp, rng, t=.5, offset=0.0, bevel=.035, top=False):
    """Stones that follow a circle."""
    for i in range(count):
        wide = tau * radius / count
        stone = block(wide * .95, h * rng.uniform(.94, 1.0), d * rng.uniform(.94, 1.06), ramp, t + rng.uniform(-.12, .12), bevel, face="top" if top else "front")
        a = tau * (i + offset) / count
        stone.bend(lambda x, v, z: ((radius + z) * sin(a + x / radius), v + y, (radius + z) * cos(a + x / radius)))
        m.join(stone)


# ---- Roofs, windows and doors ----------------------------------------------
def slope_of(width, rise, sag):
    """The height of a roof above the wall top at a distance from the ridge. It hollows a little and flares at the eaves."""
    a = width / 2
    def h(x): return rise * (1 - x / a) - sag * sin(pi * x / a) if x <= a else -(x - a) * (rise - sag * pi) / a
    return h


def roof(width, depth, rise, ramp, rows=8, cols=9, over=.42, front=.38, sag=.16, thick=.07, sway=.14, seed=1, t=.5, ragged=0.0, cap="same", board="timber"):
    """A gable roof with its ridge along Z, standing on the wall top. Each tile is a wedge."""
    rng, m, h = random.Random(seed), Mesh(), slope_of(width, rise, sag)
    X, L = width / 2 + over, depth + 2 * front
    def place(side, x, lift, z):
        e = .01
        n = unit((h(x - e) - h(x + e), 2 * e, 0)) if x > e else unit((rise / (width / 2), 1, 0))
        return side * (x + n[0] * lift), h(x) + n[1] * lift, z
    for side in (1, -1):
        for lift, down in ((-.025, False), (-.09, True)):  # the boards below the tiles follow the sway of the ridge
            sheet = Mesh()
            sheet.grid([[place(side, X * k / 4, lift, (L - .06) * (q / 3 - .5)) for q in range(4)] for k in range(5)], slot=("timber", .3), smooth=False)
            if (sheet.normal(sheet.faces[0])[1] < 0) != down: sheet.faces = [f[::-1] for f in sheet.faces]
            m.join(sheet)
        for r in range(rows):
            x0, x1 = X * max(0, r / rows - .02), X * (r + 1.16) / rows
            edges = [0.0] + [(c + (.5 if r % 2 else 1)) / cols for c in range(cols)] + ([1.0] if r % 2 else [])
            for a, b in zip(edges, edges[1:]):
                z0, z1 = -L / 2 + a * L + .008, -L / 2 + b * L - .008
                low = x1 + rng.uniform(-ragged, ragged) + rng.uniform(-.015, .015)
                top, end = thick * .5, thick * rng.uniform(1.35, 1.8)
                hexa(m, [place(side, x0, 0, z0), place(side, low, thick * .35, z0), place(side, low, thick * .35, z1), place(side, x0, 0, z1)],
                     [place(side, x0, top, z0), place(side, low, end, z0 + .015), place(side, low, end, z1 - .015), place(side, x0, top, z1)],
                     (ramp, t + rng.choice((-.14, -.06, 0, 0, .05, .13)) + .10 * (1 - r / rows)), (0, 5) if r < rows - 1 else (5,))
    pieces = max(5, round(L / .42))
    for i in range(pieces):  # the ridge
        cap_block = block(.32 + thick * 2.4, .15 + thick, L / pieces * .97, ramp if cap == "same" else cap, t + .12 + rng.uniform(-.08, .08), .045)
        m.join(cap_block, (0, rise - thick * .7, -L / 2 + L * (i + .5) / pieces), (rng.uniform(-2, 2), rng.uniform(-3, 3), rng.uniform(-3, 3)))
    for z in (-L / 2 - .02, L / 2 + .02):  # boards that finish the gables
        for side in (1, -1):
            for k in range(5):
                x0, x1 = (X + .02) * k / 5, (X + .02) * (k + 1) / 5
                hexa(m, [place(side, x0, -.17, z - .05), place(side, x1, -.17, z - .05), place(side, x1, .10, z - .05), place(side, x0, .10, z - .05)],
                     [place(side, x0, -.17, z + .05), place(side, x1, -.17, z + .05), place(side, x1, .10, z + .05), place(side, x0, .10, z + .05)], (board, .62), (3, 5) if k < 4 else (5,))
    m.bend(lambda x, y, z: (x, y + sway * (2 * z / L) ** 2 * clamp((y + .6) / (rise + .6)), z))
    return m


def gable(width, depth, rise, sag, ramp="plaster", t=.6):
    """The wall under the roof, from front to back."""
    h, a = slope_of(width, rise - .06, sag), width / 2
    top = [(-a * (1 - k / 5), h(a * (1 - k / 5))) for k in range(1, 5)] + [(0, rise - .06)] + [(a * k / 5, h(a * k / 5)) for k in range(1, 5)]
    m = Mesh()
    points = [(-a, 0)] + top + [(a, 0)]
    for z in (depth / 2, -depth / 2):
        for p, q in zip(points, points[1:]):  # upright strips stay clean when the mesh is made simpler
            c = [m.point((x, y, z)) for x, y in ((p[0], 0), (q[0], 0), q, p)]
            m.face(c if z > 0 else c[::-1], (ramp, t))
    return m


def without_back(m):
    """Leave out the sides that lie against a wall."""
    keep = [i for i, f in enumerate(m.faces) if m.normal(f)[2] > -.93]
    m.faces, m.slots, m.smooth = ([values[i] for i in keep] for values in (m.faces, m.slots, m.smooth))
    return m


def window(w=.62, h=.74, shutters="", flowers="", bars=(1, 1), arched=False):
    """Looks along +Z, with the middle of its sill at the origin."""
    m, rng = Mesh(), random.Random(w * 100)
    m.face([m.point(p) for p in ((-w / 2, 0, .06), (w / 2, 0, .06), (w / 2, h, .06), (-w / 2, h, .06))], ("glow", .55))
    for x in (-w / 2, w / 2): m.join(block(.10, h + .1, .14, "timber", .5, .02), (x, -.04, .03))
    m.join(block(w + .26, .11, .17, "timber", .55, .025), (0, h - .01, .035)).join(block(w + .30, .10, .24, "timber", .6, .025), (0, -.09, .06))
    for i in range(bars[0]): beam(m, (-w / 2 + w * (i + 1) / (bars[0] + 1), 0, .06), (-w / 2 + w * (i + 1) / (bars[0] + 1), h, .06), .045, .05, t=.4, on_wall=True)
    for i in range(bars[1]): beam(m, (-w / 2, h * (i + 1.1) / (bars[1] + 1), .06), (w / 2, h * (i + 1.1) / (bars[1] + 1), .06), .045, .05, t=.4, on_wall=True)
    if shutters:
        for side in (-1, 1):
            leaf = Mesh()
            for k in range(2): leaf.join(block(w * .25, h * rng.uniform(.97, 1.02), .05, shutters, .5 + .1 * k, .012), ((k - .5) * w * .26, 0, 0))
            for y in (.14, .72): leaf.join(block(w * .5, .07, .04, shutters, .32, 0), (0, h * y, .035))
            m.join(leaf, (side * (w * .78 + .07), 0, .06), (0, side * -9, rng.uniform(-2, 2)))
    if flowers:
        m.join(block(w + .16, .17, .22, "wood", .4, .025), (0, -.2, .17))
        for i in range(6):
            x = -w / 2 + w * i / 5
            m.join(blob(.085, "leaf", .5, i, -1), (x, .0, .17 + rng.uniform(-.03, .04)))
            m.join(blob(.055, (flowers, "white", flowers)[i % 3], .6, i, -1), (x + .03, .085, .20 + rng.uniform(-.05, .05)))
    return without_back(m)


def door(w=.85, h=1.45, ramp="wood", t=.45):
    """An arched door with iron bands and two steps. Looks along +Z."""
    def outline(r, top): return [(-r, 0)] + [(-r * cos(pi * k / 6), top + r * .8 * sin(pi * k / 6)) for k in range(7)] + [(r, 0)]
    m = prism(outline(w / 2 + .13, h - w * .4)[::-1], .22, ("timber", .55), hole=outline(w / 2, h - w * .4)[::-1])
    for i in range(4):
        x0, x1 = -w / 2 + w * i / 4 + .006, -w / 2 + w * (i + 1) / 4 - .006
        def top(x): return h - w * .4 + w * .4 * sqrt(max(0, 1 - (2 * x / w) ** 2)) + .015
        hexa(m, [(x0, 0, 0), (x1, 0, 0), (x1, 0, .05), (x0, 0, .05)], [(x0, top(x0), 0), (x1, top(x1), 0), (x1, top(x1), .05), (x0, top(x0), .05)], (ramp, t + (.0, .1, -.05, .06)[i]))
    for y in (.3, .92): m.join(block(w * .72, .075, .03, "iron", .4, 0), (-w * .1, y, .06))
    m.join(blob(.05, "straw", .7, 3, 0), (w * .3, .66, .09))
    m.join(block(w + .55, .13, .52, "stone", .6, .035), (0, -.13, .28)).join(block(w + .85, .14, .85, "stone", .52, .035), (0, -.27, .42))
    return without_back(m)


def wall_frame(m, w, y0, y1, turn, out, bays, braces=(), t=.42, thick=.13, rails=()):
    """Timbers on one wall. `bays` are the places of the posts from -1 to 1, `braces` are (from, to, low, high) in the same measure."""
    face = Mesh()
    for y in (y0, y1): beam(face, (-w / 2, y, 0), (w / 2, y, 0), .17, thick + .03, t=t + .04, on_wall=True)
    for y in rails: beam(face, (-w / 2, y, 0), (w / 2, y, 0), .11, thick - .02, t=t, on_wall=True)
    for b in bays: beam(face, (b * w / 2, y0, 0), (b * w / 2, y1, 0), .13, thick, t=t, on_wall=True)
    for a, b, low, high in braces: beam(face, (a * w / 2, lerp(y0, y1, low), 0), (b * w / 2, lerp(y0, y1, high), 0), .11, thick - .03, t=t + .03, on_wall=True)
    m.join(face, rotate((0, 0, out), (0, turn, 0)), (0, turn, 0))


def on_wall(m, part, turn, u, y, out): return m.join(part, rotate((u, y, out), (0, turn, 0)), (0, turn, 0))


def corners(m, w, d, y0, y1, size=.22, t=.4):
    for x in (-1, 1):
        for z in (-1, 1): m.join(block(size, y1 - y0, size, "timber", t, .03), (x * w / 2, y0, z * d / 2))


def footing(m, w, d, h, rng, ramp="stone"):
    """A foundation of large stones."""
    m.join(block(w, h * .9, d, ramp, .32, .02))
    for turn, long, out in ((0, w, d / 2), (90, d, w / 2), (180, w, d / 2), (270, d, w / 2)):
        n, u = max(4, round(long / .5)), -long / 2
        cuts = sorted(rng.uniform(-.1, .1) + (i + 1) / n for i in range(n - 1)) + [1]
        for c in cuts:
            v = -long / 2 + c * long
            on_wall(m, block(v - u - .02, h * rng.uniform(.88, 1.05), .22, ramp, .5 + rng.uniform(-.14, .14), .045, face="front"), turn, (u + v) / 2, 0, out - .02)
            u = v


def chimney(h, rng):
    m = Mesh()
    levels = int(h / .26)
    for k in range(levels):
        size = lerp(.66, .52, k / levels)
        for side in (-1, 1):
            long = k % 2
            m.join(block(size if long else size / 2 - .01, .25, size / 2 - .01 if long else size, "stone", .5 + rng.uniform(-.14, .14), .035),
                   (0 if long else side * size / 4, k * .26, side * size / 4 if long else 0), (0, rng.uniform(-2, 2), 0))
    m.join(block(.74, .13, .74, "stone", .62, .035), (0, levels * .26, 0)).join(block(.40, .16, .40, "red roof", .4, .03, .8), (0, levels * .26 + .12, 0))
    return m


def crooked(m, lean=(.02, .01), swell=.02, twist=0.0):
    """Nothing in this village is quite straight."""
    def f(x, y, z):
        k, a = 1 + swell * y, twist * y * pi / 180
        x, z = x * k, z * k
        return x * cos(a) + z * sin(a) + lean[0] * y * y * .3, y, -x * sin(a) + z * cos(a) + lean[1] * y * y * .3
    return m.bend(f)


# ---- Houses ----------------------------------------------------------------
def tall_house():
    rng, m = random.Random(11), Mesh()
    w, d, w2, d2 = 3.3, 3.5, 3.8, 4.0
    footing(m, w + .16, d + .16, .42, rng)
    m.join(block(w, 1.75, d, "plaster", .5, .02), (0, .3, 0)).join(block(w2, 1.6, d2, "plaster", .6, .02), (0, 2.1, 0))
    corners(m, w, d, .36, 2.1); corners(m, w2, d2, 2.12, 3.72, .24)
    for x in [-1.55 + .775 * i for i in range(5)]:  # beam ends carry the upper floor
        m.join(block(.17, .2, .5, "timber", .5, .03), (x, 1.9, d / 2 + .16))
    for z in [-1.5 + i for i in range(4)]:
        for side in (-1, 1): m.join(block(.5, .2, .17, "timber", .5, .03), (side * (w / 2 + .16), 1.9, z))
    wall_frame(m, w, .46, 2.0, 0, d / 2, (-.28, .28))
    wall_frame(m, w2, 2.2, 3.66, 0, d2 / 2, (-.42, .42), ((-1, -.42, .55, 0), (1, .42, .55, 0)))
    for turn in (90, 270):
        wall_frame(m, d, .46, 2.0, turn, w / 2, (-.35, .35), ((-1, -.35, 0, 1), (1, .35, 0, 1)))
        wall_frame(m, d2, 2.2, 3.66, turn, w2 / 2, (-.34, .34), ((-1, -.34, 1, 0), (1, .34, 1, 0)))
    wall_frame(m, w, .46, 2.0, 180, d / 2, (0,), ((-1, 0, 0, 1), (1, 0, 0, 1)))
    wall_frame(m, w2, 2.2, 3.66, 180, d2 / 2, (0,), ((-1, 0, 1, 0), (1, 0, 1, 0)))
    on_wall(m, door(.86, 1.42, "teal roof", .55), 0, 0, .44, d / 2 + .02)
    for x in (-1.08, 1.08): on_wall(m, window(.56, .72), 0, x, .95, d / 2 + .02)
    on_wall(m, window(.92, .84, bars=(2, 1), flowers="red"), 0, 0, 2.62, d2 / 2 + .02)
    for x in (-1.36, 1.36): on_wall(m, window(.44, .62), 0, x, 2.86, d2 / 2 + .02)
    for turn, out, o2 in ((90, w / 2, w2 / 2), (270, w / 2, w2 / 2)):
        on_wall(m, window(.6, .72, shutters="teal roof"), turn, 0, .98, out + .02)
        on_wall(m, window(.6, .74, shutters="teal roof", flowers="orange"), turn, 0, 2.66, o2 + .02)
    top = Mesh()
    top.join(gable(w2, d2, 2.55, .2)).join(roof(w2, d2, 2.55, "red roof", 8, 9, seed=3, sag=.2))
    for z, turn in ((d2 / 2, 0), (-d2 / 2, 180)):
        g = Mesh()
        beam(g, (-1.0, .98, 0), (1.0, .98, 0), .13, .12, on_wall=True)
        beam(g, (0, 1.05, 0), (0, 2.3, 0), .13, .11, on_wall=True)
        for x in (-1, 1): beam(g, (x * .55, .1, 0), (x * .55, .95, 0), .11, .10, on_wall=True); beam(g, (x * 1.55, .06, 0), (x * .62, .9, 0), .10, .09, on_wall=True)
        if turn == 0: g.join(window(.5, .56), (0, .25, .02))
        top.join(g, (0, 0, z), (0, turn, 0))
    # A dormer looks out of the right side of the roof.
    little = Mesh()
    little.join(block(1.02, .82, 1.5, "plaster", .6, .02), (0, 0, -.7)).join(window(.5, .56), (0, .14, .06))
    for x in (-.5, .5): beam(little, (x, 0, .04), (x, .84, .04), .11, .1)
    little.join(gable(1.02, 1.5, .62, .04), (0, .8, -.7)).join(roof(1.02, 1.5, .62, "red roof", 3, 4, .2, .16, .04, .055, .03, 7), (0, .8, -.7))
    top.join(little, (1.36, .55, .1), (0, 90, 0))
    m.join(top, (0, 3.7, 0), (0, 0, 1.2))
    m.join(chimney(2.1, rng), (-1.05, 4.45, -.85), (0, 0, -2))
    return crooked(m, (.012, .004), .012, .5)


def thatched_cottage():
    rng, m = random.Random(21), Mesh()
    w, d = 3.3, 4.6
    footing(m, w + .2, d + .2, .5, rng)
    m.join(block(w, 1.6, d, "plaster", .62, .02), (0, .35, 0))
    corners(m, w, d, .42, 1.95, .24)
    wall_frame(m, w, .54, 1.88, 0, d / 2, (-.4, .4), ((-1, -.4, 0, .8), (1, .4, 0, .8)))
    wall_frame(m, w, .54, 1.88, 180, d / 2, (-.4, .4), ((-1, -.4, 0, 1), (1, .4, 0, 1)))
    for turn in (90, 270): wall_frame(m, d, .54, 1.88, turn, w / 2, (-.5, 0, .5), ((-1, -.5, 1, 0), (1, .5, 1, 0)))
    on_wall(m, window(.8, .74, bars=(2, 1), flowers="plum"), 0, 0, .98, d / 2 + .02)
    on_wall(m, door(.84, 1.36, "blue", .5), 90, .0, .5, w / 2 + .02)
    for z in (-1.22, 1.22): on_wall(m, window(.56, .66, shutters="blue", flowers="red"), 90, z, 1.0, w / 2 + .02)
    for z in (-1.1, 1.1): on_wall(m, window(.56, .66, shutters="blue"), 270, z, 1.0, w / 2 + .02)
    top = Mesh()
    top.join(gable(w, d, 2.25, .06)).join(roof(w, d, 2.25, "straw", 5, 13, .55, .46, .06, .17, .26, 5, .48, ragged=.06, cap="straw", board="wood"))
    for z, turn in ((d / 2, 0), (-d / 2, 180)):
        g = Mesh()
        beam(g, (-.95, .88, 0), (.95, .88, 0), .13, .12, on_wall=True)
        for x in (-1, 1): beam(g, (x * .5, .08, 0), (x * .3, .88, 0), .11, .1, on_wall=True)
        beam(g, (0, .9, 0), (0, 2.0, 0), .12, .1, on_wall=True)
        top.join(g, (0, 0, z), (0, turn, 0))
    m.join(top, (0, 1.95, 0), (0, 0, -1.4))
    m.join(chimney(2.1, rng), (-.75, 2.5, -1.35), (0, 0, 2))
    return crooked(m, (-.012, .01), .015, -.6)


def river_cottage():
    rng, m = random.Random(31), Mesh()
    w, d = 2.7, 2.9
    footing(m, w + .2, d + .2, .85, rng)
    m.join(block(w, 1.55, d, "plaster", .56, .02), (0, .72, 0))
    corners(m, w, d, .8, 2.22, .22)
    wall_frame(m, w, .88, 2.16, 0, d / 2, (-.2, ), ((1, .55, .55, 0),))
    wall_frame(m, w, .88, 2.16, 180, d / 2, (0,), ((-1, 0, 0, 1), (1, 0, 0, 1)))
    for turn in (90, 270): wall_frame(m, d, .88, 2.16, turn, w / 2, (-.42, .42), ((-1, -.42, 0, 1), (1, .42, 0, 1)))
    on_wall(m, door(.8, 1.34, "red roof", .5), 0, -.72, .52, d / 2 + .04)
    on_wall(m, window(.66, .68, flowers="orange", bars=(1, 1)), 0, .52, 1.25, d / 2 + .02)
    for turn in (90, 270): on_wall(m, window(.58, .66, shutters="red roof"), turn, 0, 1.24, w / 2 + .02)
    top = Mesh()
    top.join(gable(w, d, 2.3, .2)).join(roof(w, d, 2.3, "teal roof", 8, 8, .4, .36, .2, .07, .13, 9))
    for z, turn in ((d / 2, 0), (-d / 2, 180)):
        g = Mesh()
        beam(g, (-.72, .92, 0), (.72, .92, 0), .12, .12, on_wall=True)
        beam(g, (0, .95, 0), (0, 2.05, 0), .12, .1, on_wall=True)
        if turn == 0: g.join(window(.42, .5), (0, .24, .02))
        top.join(g, (0, 0, z), (0, turn, 0))
    m.join(top, (0, 2.22, 0), (0, 0, 1.6))
    m.join(chimney(1.9, rng), (.72, 3.0, -.7), (0, 0, 2))
    return crooked(m, (.016, 0), .02, .8)


def windmill():
    """The tower. The hub of the sails is at HUB."""
    rng, m = random.Random(41), Mesh()
    turn = 22.5
    for k in range(4): ring_blocks(m, 1.78 - .07 * k, k * .36, 15, .35, .34, "stone", rng, .5, .5 * (k % 2), .045)
    m.join(turned([(0, 0), (1.62, 0), (1.42, 1.45), (0, 1.45)], 8, "stone", .3, turn))
    m.join(turned([(0, 1.35), (1.50, 1.35), (1.18, 4.75), (0, 4.75)], 8, "plaster", .6, turn))
    def rim(y): return lerp(1.50, 1.18, (y - 1.35) / 3.4)
    for i in range(8):
        a, b = radians8(i), radians8(i + 1)
        def p(ang, y, out=.02): return ((rim(y) + out) * sin(ang), y, (rim(y) + out) * cos(ang))
        middle = (sin((a + b) / 2), 0, cos((a + b) / 2))
        beam(m, p(a, 1.4), p(a, 4.75), .17, .17, t=.42, out=(sin(a), 0, cos(a)))
        for y in (1.48, 3.1, 4.66): beam(m, p(a, y), p(b, y), .16, .15, t=.46, out=middle, on_wall=True)
        if i % 2: beam(m, p(a, 1.6, 0), p(b, 3.0, 0), .11, .11, t=.45, out=middle, on_wall=True)
        else: beam(m, p(a, 4.6, 0), p(b, 3.2, 0), .11, .11, t=.45, out=middle, on_wall=True)
    front = Mesh().join(door(.86, 1.42, "red roof", .5))
    m.join(front, (0, .12, 1.80), (-3, 0, 0))
    for y, k in ((3.45, 0), (2.05, 90), (3.45, 270), (2.05, 270)):
        out = rim(y) * cos(pi / 8) + .02
        m.join(window(.5, .62, flowers="red" if k == 90 else ""), rotate((0, y, out), (0, k, 0)), (-5 if k == 0 else 0, k, 0))
    # A gallery to reach the sails.
    for i in range(24):
        a = tau * i / 24
        m.join(block(.44, .08, .72, "wood", .5 + rng.uniform(-.14, .14), .015), (1.68 * sin(a), 1.92 + rng.uniform(-.01, .01), 1.68 * cos(a)), (0, i * 15, 0))
    for i in range(8):
        a, b = tau * i / 8, tau * (i + 1) / 8
        out, q = (sin(a), 0, cos(a)), (sin(b), 0, cos(b))
        beam(m, add(mul(out, 1.40), (0, 1.35, 0)), add(mul(out, 1.92), (0, 1.92, 0)), .12, .12, t=.5, out=(cos(a), 0, -sin(a)))
        beam(m, add(mul(out, 1.94), (0, 1.94, 0)), add(mul(out, 1.98), (0, 2.62, 0)), .10, .10, "wood", .45, out)
        beam(m, add(mul(out, 1.97), (0, 2.56, 0)), add(mul(q, 1.97), (0, 2.56, 0)), .09, .12, "wood", .55, out)
        beam(m, add(mul(out, 1.95), (0, 2.26, 0)), add(mul(q, 1.95), (0, 2.26, 0)), .06, .06, "wood", .5, out)
    # The cap: rings of wedge tiles.
    def cap(u): return 1.62 * (1 - u) ** .82 + .05, 4.62 + 2.25 * u - .12 * sin(pi * u)
    for r in range(7):
        n = (16, 16, 14, 12, 10, 8, 6)[r]
        r0, y0 = cap(r / 7 - (.03 if r else 0)); r1, y1 = cap(min(1, (r + 1.1) / 7))
        for i in range(n):
            a, b = tau * (i + .5 * (r % 2)) / n + .01, tau * (i + 1 + .5 * (r % 2)) / n - .01
            def c(rad, y, ang): return rad * sin(ang), y, rad * cos(ang)
            fat = rng.uniform(.10, .15)
            hexa(m, [c(r0, y0, a), c(r0, y0, b), c(r1 * .9, y1 - .02, b), c(r1 * .9, y1 - .02, a)],
                 [c(r0 + fat, y0 + .07, a), c(r0 + fat, y0 + .07, b), c(r1 + .03, y1 + .05, b), c(r1 + .03, y1 + .05, a)], ("red roof", .5 + rng.choice((-.13, -.05, 0, .06, .13)) + .015 * r), (0,))
    m.join(turned([(0, 4.55), (1.5, 4.6), (0, 4.75)], 16, "timber", .3))
    m.join(turned([(0, 6.7), (.12, 6.72), (.09, 7.0), (.15, 7.08), (0, 7.3)], 6, "straw", .6))
    m.join(block(.62, .62, 1.3, "timber", .5, .05, under=True), (0, HUB[1] - .31, .85))
    m.join(block(.80, .14, 1.36, "red roof", .5, .03), (0, HUB[1] + .3, .84))
    return m


def radians8(i): return tau * (i + .5) / 8


HUB = (0.0, 5.12, 1.72)


def windmill_sails():
    """Four sails around the origin, in the X-Y plane."""
    rng, m = random.Random(43), Mesh()
    m.join(turned([(0, -.22), (.26, -.18), (.22, .2), (.1, .32), (0, .34)], 8, "iron", .55).bend(lambda x, y, z: (x, -z, y)))
    for q in range(4):
        sail = Mesh()
        beam(sail, (0, .1, .02), (0, 3.15, .02), .15, .15, "wood", .5)
        for i in range(7): beam(sail, (-.12, .78 + .36 * i, .02), (.80, .78 + .36 * i, -.10), .055, .055, "wood", .45, bevel=0)
        for x, z in ((.42, -.04), (.80, -.10)): beam(sail, (x, .72, z), (x, 3.0, z), .055, .055, "wood", .55, bevel=0)
        for i in range(6):  # cloth, one panel between two bars
            y0, y1 = .80 + .36 * i, 1.10 + .36 * i
            hexa(sail, [(.09, y0, .03), (.79, y0, -.07), (.79, y1, -.07), (.09, y1, .03)], [(.09, y0, .055), (.79, y0, -.045), (.79, y1, -.045), (.09, y1, .055)],
                 (("white", .62) if i % 2 else ("red", .55)) if i in (4, 5) else ("white", .55 + .05 * (i % 2)))
        m.join(sail, rot=(0, 0, 90 * q + 40))
    return m


# ---- Square ------------------------------------------------------------------
def well():
    rng, m = random.Random(51), Mesh()
    ring_blocks(m, .98, 0, 12, .16, .42, "stone", rng, .42, 0, .03, True)
    for k in range(3): ring_blocks(m, .84, .14 + k * .25, 11, .245, .26, "stone", rng, .52, .5 * (k % 2), .04)
    ring_blocks(m, .85, .88, 9, .13, .38, "stone", rng, .72, .25, .035, True)
    m.join(turned([(.73, 0), (.73, .85)], 11, "stone", .12)).join(turned([(.70, .85), (.70, .1)], 11, "stone", .2)).join(turned([(.71, .62), (0, .62)], 11, "water", .4))
    for x in (-.86, .86): m.join(block(.16, 1.75, .18, "timber", .5, .03), (x, .85, 0), (0, 0, x * -2))
    beam(m, (-.95, 1.72, 0), (1.05, 1.76, 0), .11, .11, "wood", .5, bevel=.02)
    m.join(turned([(0, -.38), (.13, -.38), (.13, .38), (0, .38)], 8, "burlap", .5), (.0, 1.74, 0), (0, 0, 90))
    beam(m, (1.05, 1.76, 0), (1.05, 2.02, .16), .06, .06, "iron", .5, (1, 0, 0)); beam(m, (1.05, 2.0, .16), (1.27, 2.0, .16), .06, .06, "wood", .6, bevel=0)
    beam(m, (.05, 1.66, .10), (.05, 1.28, .10), .035, .035, "burlap", .6, bevel=0)
    m.join(bucket(), (.05, .95, .10), (4, 20, 3))
    top = Mesh().join(roof(1.5, 1.05, .72, "red roof", 4, 5, .22, .14, .05, .055, .05, 13))
    m.join(top, (0, 2.52, 0), (0, 90, 1.5))
    for x in (-.86, .86):
        for z in (-1, 1): beam(m, (x, 2.18, 0), (x, 2.55, z * .5), .09, .09, t=.5, out=(1, 0, 0))
    return m


def bucket():
    m = Mesh().join(turned([(0, 0), (.13, 0), (.17, .28), (0, .28)], 8, "wood", .5))
    for y, r in ((.05, .15), (.21, .175)): m.join(turned([(r - .01, y), (r, y), (r + .004, y + .04), (r - .01, y + .04)], 8, "iron", .5))
    for x in (-.15, .15): beam(m, (x, .26, 0), (0, .5, 0), .025, .025, "iron", .4, bevel=0)
    return m


def fruit_box(ramps, seed, w=.52, d=.44):
    """A tilted box full of fruit."""
    rng, m = random.Random(seed), Mesh()
    m.join(block(w, .05, d, "wood", .35, 0))
    for x in (-w / 2, w / 2): m.join(block(.04, .17, d, "wood", .5, 0), (x, 0, 0))
    for z in (-d / 2, d / 2): m.join(block(w + .04, .17, .04, "wood", .58, 0), (0, 0, z))
    for i in range(4):
        for j in range(2):
            m.join(blob(.100, ramps[(i + j) % len(ramps)], .55, seed + i * 7 + j, 0, .06, half=True), (-w / 2 + w * (i + .5) / 4, .15 + rng.uniform(0, .05), -d / 2 + d * (j + .5) / 2), (rng.uniform(-12, 12), rng.uniform(0, 90), 0))
    return m


def market_stall():
    rng, m = random.Random(61), Mesh()
    w, d = 2.5, 1.35
    for x in (-w / 2, w / 2):
        for z, h in ((-d / 2, 2.55), (d / 2, 2.12)): m.join(block(.13, h, .13, "wood", .42, .025), (x, 0, z), (0, 0, rng.uniform(-1, 1)))
    beam(m, (-w / 2 - .1, 2.08, d / 2), (w / 2 + .1, 2.08, d / 2), .1, .1, "wood", .5); beam(m, (-w / 2 - .1, 2.5, -d / 2), (w / 2 + .1, 2.5, -d / 2), .1, .1, "wood", .5)
    for i in range(7): m.join(block(w / 7 - .012, .78 * rng.uniform(.98, 1.0), .07, "wood", .48 + rng.uniform(-.12, .12), .012), (-w / 2 + w * (i + .5) / 7, .06, .46))
    for x in (-w / 2, w / 2): m.join(block(.07, .72, .9, "wood", .42, .012), (x, .08, .0))
    m.join(block(w + .22, .09, 1.05, "wood", .62, .025), (0, .84, .1))
    m.join(block(w - .1, .4, .5, "wood", .4, .02), (0, .9, -.2))
    for i, r in enumerate((("red",), ("orange", "gold"), ("green", "green"), ("plum",))):
        m.join(fruit_box(r, 70 + i), (-.93 + .62 * i, .99, .36), (14, rng.uniform(-3, 3), 0))
        m.join(fruit_box((("green",), ("red", "gold"), ("orange",), ("gold",))[i], 80 + i, .52, .4), (-.93 + .62 * i, 1.33, -.2), (12, rng.uniform(-3, 3), 0))
    # The awning sags between its stripes and ends in a scalloped edge.
    n, z0, z1 = 9, -d / 2 - .12, d / 2 + .5
    def cloth(x, v): return (x, lerp(2.66, 1.98, v) - .10 * sin(pi * v), lerp(z0, z1, v))
    W = w + .46
    for i in range(n):
        a, b, slot = -W / 2 + W * i / n, -W / 2 + W * (i + 1) / n, ("red", .55) if i % 2 == 0 else ("white", .66)
        for k in range(4):
            q = [cloth(a, k / 4), cloth(b, k / 4), cloth(b, (k + 1) / 4), cloth(a, (k + 1) / 4)]
            hexa(m, q, [add(p, (0, .045, 0)) for p in q], slot)
        x, y, z = cloth((a + b) / 2, 1)
        flap = prism([(-W / n / 2, .02), (-W / n / 2, -.16), (-W / n / 4, -.26), (W / n / 4, -.26), (W / n / 2, -.16), (W / n / 2, .02)], .045, slot)
        m.join(flap, (x, y + .02, z), (rng.uniform(-8, 2), 0, 0))
    for x in (-.55, .5):  # onions and herbs hang from the front bar
        for k in range(4): m.join(blob(.055, "gold" if x < 0 else "green", .5, k, 0), (x + rng.uniform(-.04, .04), 1.98 - .085 * k, d / 2 + .02))
    return m


def hay_cart():
    rng, m = random.Random(71), Mesh()
    for x in (-.62, .62): beam(m, (x, .66, -1.1), (x * .82, .60, 2.25), .11, .13, "wood", .45, (1, 0, 0))
    for i in range(7): m.join(block(1.42, .06, .28, "wood", .5 + rng.uniform(-.12, .12), .012), (0, .73, -.92 + .3 * i))
    for side in (-1, 1):
        for y in (.98, 1.22): beam(m, (side * (.68 + (y - .8) * .35), y, -1.12), (side * (.68 + (y - .8) * .35), y, 1.05), .1, .05, "wood", .55, (1, 0, 0))
        for z in (-1.0, 0, .93): beam(m, (side * .66, .74, z), (side * .88, 1.36, z), .08, .08, "wood", .42, (0, 0, 1))
        wheel = Mesh()
        for i in range(12):
            a = tau * i / 12
            part = block(.36, .13, .11, "wood", .42 + rng.uniform(-.08, .08), .02)
            wheel.join(part, (.60 * sin(a), .60 * cos(a), 0), (0, 0, -i * 30))
        wheel.bend(lambda x, y, z: (x, y, z))
        for i in range(8): beam(wheel, (0, 0, 0), (.62 * sin(tau * i / 8), .62 * cos(tau * i / 8), 0), .07, .06, "wood", .55, bevel=0)
        wheel.join(turned([(0, -.13), (.13, -.13), (.10, .14), (0, .16)], 8, "iron", .5), rot=(90, 0, 0))
        m.join(wheel, (side * .86, .72, -.05), (0, 90 * side, 0))
    beam(m, (-.95, .7, -.05), (.95, .7, -.05), .1, .1, "timber", .4)
    hay = icosphere(1, 2)
    r2 = random.Random(5)
    hay.points = [mul(p, r2.uniform(.9, 1.08)) for p in hay.points]
    hay.bend(lambda x, y, z: (x * .84, max(-.05, y) * .95 * (1 - .12 * z), z * 1.12)).set(("straw", .6), False)
    hay.slots = [("straw", .5 + .2 * hay.normal(f)[1] + r2.uniform(-.12, .12)) for f in hay.faces]
    m.join(hay, (0, .80, -.05))
    for i in range(18):  # loose straws
        a, up_ = r2.uniform(0, tau), r2.uniform(.15, 1.35)
        out = (cos(a) * cos(up_) * .84, sin(up_) * .95, sin(a) * cos(up_) * 1.12)
        beam(m, add((0, .8, -.05), mul(out, .9)), add((r2.uniform(-.1, .1), .8 + r2.uniform(-.08, .12), -.05), mul(out, 1.2)), .022, .022, "straw", .8, (1, 0, .1), 0)
    beam(m, (.25, 1.35, .2), (.62, 2.5, .55), .05, .05, "wood", .6, bevel=0)  # the pitchfork
    beam(m, (0, 0, 2.0), (0, .62, 2.0), .09, .09, "wood", .4); beam(m, (-.52, .62, 2.05), (.52, .62, 2.05), .08, .08, "wood", .5)
    return m


def barrel(lid=""):
    m = turned([(0, 0), (.27, 0), (.36, .24), (.37, .46), (.36, .66), (.28, .9), (.24, .9), (.24, .85), (0, .85)], 10, "wood", .45)
    rng = random.Random(3)
    tones = [rng.uniform(-.1, .1) for _ in range(10)]
    def column(f):
        c = mul(tuple(map(sum, zip(*(m.points[i] for i in f)))), 1 / len(f))
        return tones[int((atan2(c[2], c[0]) % tau) / tau * 10) % 10]
    m.slots = [("wood", .48 + column(f)) for f in m.faces]
    for y, r in ((.10, .322), (.31, .375), (.56, .378), (.76, .33)):
        m.join(turned([(r - .03, y), (r, y), (r + .004, y + .075), (r - .03, y + .075)], 10, "iron", .5))
    if lid:
        for i in range(14):
            a = i * 2.4
            m.join(blob(.095, lid, .55, i, 0, .06, half=True), (.017 * i * cos(a), .92 - .003 * i, .017 * i * sin(a)))
    return m


def crate(seed=1):
    rng, m, a = random.Random(seed), Mesh(), .72
    m.join(block(a - .08, a - .04, a - .08, "wood", .3, 0), (0, .02, 0))
    for turn in (0, 90, 180, 270):
        side = Mesh()
        for i in range(4): side.join(block(a / 4 - .012, a - .06, .05, "wood", .5 + rng.uniform(-.13, .13), .01), (-a / 2 + a * (i + .5) / 4, .03, 0))
        for y in (.0, a - .12): side.join(block(a + .02, .12, .06, "wood", .62, .018), (0, y, .035))
        beam(side, (-a / 2 + .06, .1, .03), (a / 2 - .06, a - .1, .03), .1, .05, "wood", .56, bevel=.01)
        m.join(side, rotate((0, 0, a / 2 - .03), (0, turn, 0)), (0, turn, 0))
    for x in (-1, 1):
        for z in (-1, 1): m.join(block(.13, a + .02, .13, "wood", .4, .02), (x * (a / 2 - .01), 0, z * (a / 2 - .01)))
    for i in range(4): m.join(block(a - .03, .05, a / 4 - .012, "wood", .6 + rng.uniform(-.12, .12), .01), (0, a - .03, -a / 2 + a * (i + .5) / 4))
    return m


def sack(open_=""):
    m = turned([(0, 0), (.25, .0), (.33, .13), (.32, .32), (.22, .52), (.10, .60), (.17, .72), (.08, .70), (0, .66)] if not open_ else
               [(0, 0), (.25, 0), (.34, .14), (.33, .34), (.28, .50), (.33, .54), (.27, .57), (.23, .48), (0, .48)], 9, "burlap", .5)
    def lump(x, y, z): return 1 + .16 * noise(x * 6, y * 6, z * 6, 4)  # equal points move alike, so no gaps open
    m.bend(lambda x, y, z: (x * lump(x, y, z), y, z * lump(x, y, z)))
    if open_:
        for i in range(16): m.join(blob(.075, open_, .55, i, 0, .08, half=True), (.021 * i ** .85 * cos(i * 2.4), .52 - .003 * i, .021 * i ** .85 * sin(i * 2.4)))
    else: m.join(turned([(.09, .57), (.13, .575), (.13, .62), (.09, .625)], 9, "red", .5))
    return m


def fence():
    m = Mesh()
    for x, h, lean in ((-.78, 1.0, 2), (.0, .92, -3), (.78, 1.04, -1)): m.join(block(.17, h, .15, "wood", .42, .035, .88), (x, -.06, 0), (0, 0, lean))
    for y, a in ((.36, .03), (.70, -.04)): beam(m, (-.95, y - a, .09), (.95, y + a, .09), .13, .07, "wood", .58, bevel=.02)
    return m


def lantern_post():
    m = Mesh()
    m.join(turned([(0, 0), (.27, 0), (.24, .18), (.15, .24), (0, .24)], 8, "stone", .5)).join(block(.15, 2.35, .15, "timber", .5, .03, .85), (0, .15, 0), (0, 0, 1))
    m.join(turned([(0, 0), (.12, .02), (0, .17)], 6, "timber", .6), (-.04, 2.47, 0))
    beam(m, (-.16, 2.28, 0), (.62, 2.36, 0), .1, .1, t=.55); beam(m, (.0, 1.86, 0), (.40, 2.3, 0), .07, .07, t=.5)
    beam(m, (.54, 2.33, 0), (.54, 2.16, 0), .03, .03, "iron", .5, bevel=0)
    m.join(lantern(), (.54, 1.72, 0))
    return m


def lantern():
    m = Mesh()
    m.join(turned([(0, 0), (.15, 0), (.15, .05), (0, .05)], 6, "iron", .5)).join(turned([(0, .05), (.10, .05), (.125, .31), (0, .31)], 6, "glow", .7))
    m.join(turned([(0, .30), (.20, .30), (.07, .43), (.04, .47), (0, .47)], 6, "iron", .55))
    for i in range(6):
        a = tau * i / 6
        beam(m, (.118 * cos(a), .04, .118 * sin(a)), (.140 * cos(a), .31, .140 * sin(a)), .025, .025, "iron", .5, bevel=0)
    return m


def signpost():
    m = Mesh().join(block(.17, 2.05, .17, "timber", .5, .035, .85), (0, -.05, 0), (0, 0, -2))
    for y, turn, ramp, long in ((1.62, 14, "wood", .95), (1.30, 166, "wood", .82), (.98, -24, "wood", .74)):
        board = prism([(-.18, -.12), (long - .16, -.12), (long, 0), (long - .16, .12), (-.18, .12), (-.12, 0)], .07, (ramp, .62))
        for k in (.1, long - .25): board.join(blob(.022, "iron", .5, 1, 0), (k * .3, 0, .04))
        for k in range(3): board.join(block(.14, .035, .012, "timber", .35, 0), (.16 + .17 * k, -.02 + .012 * (k % 2), .037)).join(block(.14, .035, .012, "timber", .35, 0), (.16 + .17 * k, -.02, -.037))
        m.join(board, (0, y, 0), (0, turn, 3 if turn < 90 else -3))
    m.join(boulder(.2, 4, detail=1), (.17, -.04, .1)).join(boulder(.15, 9, detail=1), (-.15, -.04, .12))
    return m


def stone_bridge():
    """Spans the stream along X."""
    rng, m = random.Random(91), Mesh()
    half, wide = 2.15, 1.7
    def deck(x): return .10 + .86 * cos(pi / 2 * clamp(abs(x) / half)) ** 1.15
    def under(x): return -.75 + 1.28 * sqrt(max(0, 1 - (x / 1.36) ** 2)) if abs(x) < 1.36 else -.75
    xs = [-half + 2 * half * i / 18 for i in range(19)]
    for a, b in zip(xs, xs[1:]):
        hexa(m, [(a, under(a), -wide / 2), (b, under(b), -wide / 2), (b, under(b), wide / 2), (a, under(a), wide / 2)],
             [(a, deck(a), -wide / 2), (b, deck(b), -wide / 2), (b, deck(b), wide / 2), (a, deck(a), wide / 2)], ("stone", .42 + rng.uniform(-.1, .1)))
    for i in range(17):  # paving
        a = -half + 2 * half * (i + .5) / 17
        slope = atan2(deck(a + .05) - deck(a - .05), .1) * 180 / pi
        cut = rng.uniform(-.2, .2)
        for z0, z1 in ((-.68, cut), (cut, .68)):
            m.join(block(.255, .1, z1 - z0 - .02, "cobble", .55 + rng.uniform(-.12, .12), .025), (a, deck(a) - .035, (z0 + z1) / 2), (0, 0, slope))
    for z in (-wide / 2 - .05, wide / 2 + .05):
        for i in range(11):  # the arch
            t = pi * (i + .5) / 11
            m.join(block(.36, .34, .24, "stone", .62 + rng.uniform(-.12, .12), .04), (1.40 * cos(t), -.75 + 1.32 * sin(t), z), (0, 0, t * 180 / pi - 90))
        for i in range(11):  # the parapet
            a = -half + 2 * half * (i + .5) / 11
            slope = atan2(deck(a + .05) - deck(a - .05), .1) * 180 / pi
            m.join(block(.385, .36, .26, "stone", .5 + rng.uniform(-.13, .13), .04), (a, deck(a) - .05, z), (0, 0, slope))
            m.join(block(.41, .11, .36, "stone", .74 + rng.uniform(-.08, .08), .03), (a, deck(a) + .31, z), (0, 0, slope))
        for x in (-half - .1, half + .1):
            m.join(block(.46, 1.12, .46, "stone", .5, .05), (x, -.35, z)).join(block(.56, .14, .56, "stone", .74, .04), (x, .77, z)).join(blob(.2, "stone", .66, 5, 1, .04), (x, 1.04, z))
    return m


# ---- Nature --------------------------------------------------------------------
def pine_tree(seed=1, tiers=5):
    rng, m = random.Random(seed), Mesh()
    m.join(turned([(0, 0), (.24, 0), (.14, .22), (.12, .9), (0, .9)], 7, "timber", .45))
    for k in range(tiers):
        q = k / (tiers - 1)
        r, y, h, n = lerp(1.12, .40, q ** .9), .52 + .60 * k, lerp(1.15, .95, q), 14
        a0, ring, inner = rng.uniform(0, tau), [], []
        for i in range(n):
            a = -(a0 + tau * i / n)
            tip = i % 2 == 0
            rad = r * (rng.uniform(.96, 1.1) if tip else .78)
            ring.append(m.point((rad * cos(a), y - (.16 if tip else 0) * lerp(1, .6, q) + rng.uniform(-.03, .03), rad * sin(a))))
        for i in range(n):
            a = -(a0 + tau * i / n)
            inner.append(m.point((r * .42 * cos(a), y + h * .48, r * .42 * sin(a))))
        top, under = m.point((rng.uniform(-.03, .03), y + h, rng.uniform(-.03, .03))), m.point((0, y + .16, 0))
        for i in range(n):
            j, tone = (i + 1) % n, .34 + .34 * q + rng.uniform(-.06, .06)
            m.face((ring[i], ring[j], inner[j], inner[i]), ("pine", tone))
            m.face((inner[i], inner[j], top), ("pine", tone + .12))
            m.face((ring[j], ring[i], under), ("pine", .1))
    return m


def limb(m, path, radii, ramp="timber", t=.45, sides=6):
    m.join(tube(path, radii, sides).set((ramp, t), False))


def apple_tree(seed=1, fruit="red"):
    rng, m = random.Random(seed), Mesh()
    m.join(turned([(0, 0), (.34, 0), (.20, .22), (.17, .7), (0, .7)], 8, "timber", .5))
    for a in (0.4, 2.4, 4.4): limb(m, [(0, .62, 0), (.30 * cos(a), 1.1, .30 * sin(a)), (.62 * cos(a), 1.6, .62 * sin(a))], [.14, .10, .06])
    crown = [((0, 2.32, 0), .92), ((.74, 1.92, .22), .62), ((-.72, 1.86, .25), .60), ((.1, 1.80, .72), .58), ((-.12, 1.88, -.74), .60), ((.42, 2.62, -.30), .52), ((-.42, 2.58, .22), .50)]
    for i, (c, r) in enumerate(crown):
        leaf = blob(r, "leaf", .42 + .09 * (c[1] - 1.8), seed * 10 + i, 1, .10, light=.20)
        m.join(leaf, c)
    for i in range(16):
        c, r = crown[rng.randrange(1, 7)]
        n = unit((rng.gauss(0, 1) + c[0], rng.uniform(-.5, .5), rng.gauss(0, 1) + c[2]))
        m.join(blob(.095, fruit, .58, i, 0, .05), add(c, mul(n, r * 1.0)))
    return m


def golden_birch(seed=1):
    rng, m = random.Random(seed), Mesh()
    m.join(turned([(0, 0), (.17, 0), (.115, .2), (.09, 2.2), (0, 2.2)], 7, "white", .5))
    for i in range(7):
        a, y = i * 2.2, .3 + .19 * i
        m.join(block(.10, .035, .03, "timber", .2, 0), (.105 * sin(a), y, .105 * cos(a)), (0, a * 180 / pi, 0))
    for a, y in ((.5, 1.1), (3.4, 1.35)): limb(m, [(0, y, 0), (.28 * cos(a), y + .45, .28 * sin(a))], [.05, .03], "white", .5, 5)
    for i, (x, y, z, r, tall) in enumerate(((0, 1.72, 0, .66, 1.05), (.26, 2.35, .12, .50, 1.15), (-.24, 2.45, -.1, .52, 1.2), (.02, 3.1, .02, .42, 1.35))):
        m.join(blob(r, "gold", .42 + .10 * i, seed * 10 + i, 1, .12, (1, tall, 1), .2), (x, y, z))
    return m


def bush(seed=1, flower="plum"):
    rng, m = random.Random(seed), Mesh()
    for i, (x, z, r) in enumerate(((0, 0, .42), (.36, .08, .30), (-.33, .12, .32), (.05, .30, .27))):
        m.join(blob(r, "leaf", .46, seed * 10 + i, 1, .10, (1, .88, 1), .2), (x, r * .62, z))
    for i in range(11):
        a, h = rng.uniform(0, tau), rng.uniform(.25, .62)
        m.join(blob(.05, flower, .62, i, -1), (.50 * cos(a) * (1.1 - h * .6), h, .10 + .38 * sin(a) * (1.1 - h * .5)))
    return m


def sheep(seed=1):
    rng, m = random.Random(seed), Mesh()
    m.join(blob(.36, "white", .62, 2, 2, .07, (.92, .86, 1.28), .14, half=True), (0, .56, 0))
    for x in (-.17, .17):
        for z in (-.25, .25): m.join(block(.095, .34, .10, "iron", .35, .02, 1.1), (x, 0, z))
    head = Mesh().join(block(.23, .25, .34, "iron", .42, .06)).join(blob(.15, "white", .70, 4, 1, .08, (1, .7, .9)), (0, .25, -.05))
    for x in (-1, 1): head.join(block(.18, .055, .10, "iron", .5, .02), (x * .19, .15, -.06), (0, 0, x * -18)).join(blob(.026, "white", .8, 1, 0), (x * .105, .16, .13))
    m.join(head, (0, .62, .48), (14, 0, 0)).join(blob(.10, "white", .66, 8, 0), (0, .62, -.50))
    return m


def chicken(ramp="white"):
    m = Mesh()
    body = icosphere(.17, 1).bend(lambda x, y, z: (x * .82, y * (.95 if y < 0 else .72) + max(0, -z) * .55 + max(0, z) * .35, z * 1.22))
    m.join(body.set((ramp, .58), False), (0, .25, 0))
    for x, turn in ((-.05, -12), (0, 0), (.05, 12)): m.join(block(.05, .22, .09, ramp, .48, .012), (x, .34, -.17), (-38, turn, 0))
    m.join(blob(.085, ramp, .66, 3, 1, .04, (.9, 1.15, .95)), (0, .44, .16))
    for x in (-1, 1): m.join(block(.05, .13, .2, ramp, .42, .015), (x * .135, .2, -.02), (0, 0, x * -8)).join(blob(.016, "iron", .1, 1, 0), (x * .073, .465, .19))
    hexa(m, [(-.03, .42, .23), (.03, .42, .23), (.03, .46, .23), (-.03, .46, .23)], [(-.006, .425, .31), (.006, .425, .31), (.006, .435, .31), (-.006, .435, .31)], ("orange", .55))
    for z, h in ((.11, .05), (.155, .065), (.20, .05)): m.join(block(.028, h, .045, "red", .55, 0), (0, .52, z))
    m.join(block(.03, .055, .03, "red", .5, 0), (0, .365, .235))
    for x in (-.055, .055): m.join(block(.02, .12, .02, "orange", .5, 0), (x, .01, .01)).join(block(.075, .018, .10, "orange", .5, 0), (x, 0, .035))
    return m


def smoke(seed=1):
    rng, m = random.Random(seed), Mesh()
    for i in range(4): m.join(blob(.13 + .065 * i, "white", .62, i, 1 if i > 1 else 0, .08), (.05 * i * i * .55, .12 + .36 * i + .03 * i * i, rng.uniform(-.08, .08)))
    return m


# ---- Small stories ---------------------------------------------------------------
def vegetable_garden():
    """Three beds with cabbages, pumpkins and carrots."""
    rng, m = random.Random(101), Mesh()
    for k in range(3):
        x = (k - 1) * .86
        m.join(turned([(0, 0), (.42, 0), (.30, .16), (0, .19)], 8, "soil", .38).bend(lambda a, y, c: (a * .92, y, c * 2.35)), (x, 0, 0))
        for i in range(5 if k != 1 else 4):
            z = -.78 + 1.56 * i / (4 if k != 1 else 3)
            if k == 0:  # cabbages
                m.join(blob(.13, "green", .72, i, 1, .06, half=True), (x, .25, z))
                for a in range(5):
                    q = tau * a / 5 + i
                    tip, side = (x + .27 * cos(q), .30, z + .27 * sin(q)), (-sin(q) * .11, 0, cos(q) * .11)
                    foot = (x + .05 * cos(q), .15, z + .05 * sin(q))
                    hexa(m, [sub(foot, side), add(foot, side), add(tip, side), sub(tip, side)], [add(p, (0, .025, 0)) for p in (sub(foot, side), add(foot, side), add(tip, side), sub(tip, side))], ("green", .45), (0,))
            elif k == 1:  # pumpkins
                r = rng.uniform(.17, .24)
                ball = turned([(0, -.75), (.55, -.7), (1, -.15), (.95, .3), (.45, .68), (0, .55)], 10, "orange", .5)
                ball.bend(lambda a, y, c: (a * (1 + .09 * cos(5 * atan2(c, a))), y, c * (1 + .09 * cos(5 * atan2(c, a)))))
                m.join(ball, (x + rng.uniform(-.06, .06), .16 + r * .72, z), (rng.uniform(-8, 8), rng.uniform(0, 90), 6), r)
                beam(m, (x, .16 + r * 1.2, z), (x + .04, .16 + r * 1.75, z + .02), .05, .05, "green", .3, (0, 0, 1), 0)
            else:  # carrots
                m.join(turned([(0, 0), (.055, .03), (.05, .06), (0, .07)], 6, "orange", .6), (x, .16, z))
                for a in range(3):
                    q = tau * a / 3 + i
                    beam(m, (x, .2, z), (x + .10 * cos(q), .44, z + .10 * sin(q)), .035, .035, "leaf", .66, (sin(q), 0, -cos(q)), 0)
    return m


def wood_pile():
    rng, m = random.Random(111), Mesh()
    for row, n in enumerate((5, 4, 3)):
        for i in range(n):
            r = rng.uniform(.125, .15)
            log = turned([(0, 0), (r, 0), (r, 1.0), (0, 1.0)], 7, "timber", .55, rng.uniform(0, 50))
            for k, f in enumerate(log.faces):
                if abs(log.normal(f)[1]) > .9: log.slots[k] = ("wood", .8)
            m.join(log, ((i - (n - 1) / 2) * .29, .14 + row * .245, -.5 + rng.uniform(-.05, .05)), (90, 0, 0))
    for x in (-.80, .80): m.join(block(.09, .72, .09, "wood", .4, 0), (x, 0, 0))
    return m


def duck():
    m = Mesh()
    m.join(icosphere(.17, 1).bend(lambda x, y, z: (x * .85, max(-.06, y * .72) + max(0, -z - .08) * .7, z * 1.3)).set(("burlap", .5), False))
    m.join(blob(.085, "white", .7, 5, 1, .03), (0, .11, .14)).join(blob(.085, "leaf", .3, 3, 1, .03), (0, .20, .16)).join(block(.075, .025, .11, "orange", .6, 0), (0, .17, .25))
    for x in (-1, 1): m.join(block(.04, .10, .22, "wood", .3, 0), (x * .13, .0, -.04), (0, 0, x * -10))
    return m


def bunting(a, b, sag=.55, count=11):
    """Little flags on a line between two points."""
    m, ramps = Mesh(), ("red", "gold", "teal roof", "white")
    def at(t): return add(mix(a, b, t), (0, -sag * 4 * t * (1 - t), 0))
    d = unit((b[0] - a[0], 0, b[2] - a[2]))
    n = (-d[2], 0, d[0])
    for i in range(count + 1): beam(m, at(i / (count + 1)), at((i + 1) / (count + 1)), .025, .025, "burlap", .5, n, 0)
    for i in range(count):
        c, lean = at((i + .8) / (count + .6)), .07 * sin(i * 2.1)
        ids = [[m.point(add(c, add(mul(d, u), add((0, v, 0), mul(n, w + lean * (-v * 3)))))) for u, v in ((-.13, 0), (0, -.34), (.13, 0))] for w in (.012, -.012)]
        slot = (ramps[i % 4], .6)
        for f in (ids[0], ids[1][::-1]): m.face(f if (m.normal(f)[0] * n[0] + m.normal(f)[2] * n[2] > 0) == (f is ids[0]) else f[::-1], slot)
    return m


def cloud(seed=1):
    """A flat-bottomed cloud."""
    rng, m = random.Random(seed), Mesh()
    for x, z, r in ((0, 0, .78), (.82, .1, .55), (-.86, .06, .58), (1.42, 0, .33), (-1.45, .1, .32), (.35, .42, .45), (-.42, -.32, .5)):
        ball = blob(r, "white", .72, seed * 10 + int(x * 10), 1 if r > .4 else 0, .06, (1.1, .9, .95), .22)
        m.join(ball, (x, .30 + r * .35, z))
    return m.bend(lambda x, y, z: (x, max(0, y), z))
