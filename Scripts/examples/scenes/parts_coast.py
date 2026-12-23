"""Shared parts for the waterside scenes. Same rules as kit.py: metres, Y up, base at Y = 0 unless noted.

Plain boxes are cheap to store, so most hard parts are made of them and get their round edges from a live bevel modifier.
"""
from math import log
from kit import *


def round_edges(s, name, width=0.012, segments=2):
    s.modifier(name, "bevel", width=width, segments=segments, filter="angle", angleDegrees=40)


def rounded_blocks(s, name, m, materials, at=(0, 0, 0), rot=(0, 0, 0), width=0.012, segments=2):
    """Add a mesh whose plain closed blocks get a live bevel. The app cannot bevel open or very thin shapes, so those
    stay in `name` and the blocks become a second object, `name` + "Blocks"."""
    m.clean()
    parent = list(range(len(m.points)))
    def root(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i
    edges = {}
    for f in m.faces:
        for a, b in zip(f, f[1:] + f[:1]):
            parent[root(a)] = root(b)
            edges[min(a, b), max(a, b)] = edges.get((min(a, b), max(a, b)), 0) + 1
    open_ = {root(a) for (a, b), n in edges.items() if n != 2} | {root(f[0]) for f, soft in zip(m.faces, m.smooth) if soft}
    open_ |= {root(a) for a, b in edges if length(sub(m.points[a], m.points[b])) < 2.5 * width}
    for suffix, wanted in (("", True), ("Blocks", False)):
        keep = [i for i, f in enumerate(m.faces) if (root(f[0]) in open_) == wanted]
        part, seen = Mesh(), {}
        for i in keep:
            for v in m.faces[i]:
                if v not in seen: seen[v] = part.point(m.points[v])
            part.face([seen[v] for v in m.faces[i]], m.slots[i], m.smooth[i])
        s.mesh(name + suffix, part, materials, at, rot)
    round_edges(s, name + "Blocks", width, segments)


def sea(s, name, material, eye, heading, spread=95.0, near=1.0, far=1500.0, rows=70, columns=54, wave=0.05, size=2.2,
        along=0.45, level=0.0, seed=3, calm=60.0, subdivide=2, chop=0.012):
    """Water that is fine near the camera and coarse at the horizon. `eye` is the camera's (x, z) and `heading` its
    direction in degrees, 0 toward -Z and positive toward +X. Waves run about `size` metres long and fade after `calm`.
    Returns the water height as a function of (x, z)."""
    def y(x, z, distance):
        fade = 1 / (1 + (distance / calm) ** 2)
        a = noise(x / size * along, z / size, 0, seed) + 0.5 * noise(x / size * 1.1 + 4, z / size * 2.1, 0, seed + 1)
        swell = 1 - abs(noise(x / size * .3 + 9, z / size * .55 + .3 * a, 0, seed + 2))
        return level + wave * fade * (0.8 * a + 1.2 * swell * swell - 0.5)
    m, grid = Mesh(), []
    for j in range(rows + 1):
        distance = near * (far / near) ** (j / rows)
        row = []
        for i in range(columns + 1):
            a = (heading + spread * (i / columns - 0.5)) * pi / 180
            x, z = eye[0] + distance * sin(a), eye[1] - distance * cos(a)
            row.append((x, y(x, z, distance), z))
        grid.append(row)
    m.grid(grid)
    s.mesh(name, m, material)
    if subdivide:
        s.modifier(name, "subdivide", levels=subdivide, viewportLevels=1)
    if chop:
        s.modifier(name, "displace", strength=chop, noiseScale=1.7, octaves=4, seed=seed)

    def height(x, z):
        dx, dz = x - eye[0], z - eye[1]
        j = clamp(log(max(near, hypot(dx, dz)) / near) / log(far / near) * rows, 0, rows - 1e-6)
        i = clamp((((atan2(dx, -dz) * 180 / pi - heading + 180) % 360 - 180) / spread + 0.5) * columns, 0, columns - 1e-6)
        a, b, u, v = int(i), int(j), i % 1, j % 1
        return lerp(lerp(grid[b][a][1], grid[b][a + 1][1], u), lerp(grid[b + 1][a][1], grid[b + 1][a + 1][1], u), v)
    return height


def out(m):
    """Turn a roughly convex part the right way round."""
    n = len(m.points)
    c = mul((sum(p[0] for p in m.points), sum(p[1] for p in m.points), sum(p[2] for p in m.points)), 1 / n)
    if sum(dot(m.normal(f), sub(m.points[f[0]], c)) for f in m.faces) < 0:
        m.faces = [f[::-1] for f in m.faces]
    return m


def bar(a, b, w, h=None, slot=0):
    """A square bar between two points."""
    d = sub(b, a)
    u, v = frame(d)
    m, h = Mesh(), h or w
    c = [m.point(add(p, add(mul(u, x * w / 2), mul(v, y * h / 2)))) for p in (a, b) for x, y in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
    for f in ((0, 1, 2, 3), (7, 6, 5, 4), (1, 0, 4, 5), (2, 1, 5, 6), (3, 2, 6, 7), (0, 3, 7, 4)):
        m.face([c[i] for i in f], slot)
    return out(m)


def sheet(rows, slot=0, smooth=True):
    """A single thin surface through rows of points. Use a double-sided material."""
    m = Mesh()
    m.grid(rows, slot=slot, smooth=smooth)
    return m


# ---- Stonework -----------------------------------------------------------
def slabs(width, depth, stone=0.6, gap=0.015, thick=0.1, seed=1, tones=3, lift=0.006, running=True):
    """Paving of plain boxes with tops near Y = 0. Add round_edges(). Slots: `tones` stone colours."""
    rng = random.Random(seed)
    m, rows = Mesh(), max(1, round(depth / stone))
    d = depth / rows
    for r in range(rows):
        x = -width / 2
        first = True
        while x < width / 2 - 1e-6:
            w = stone * rng.uniform(.8, 1.7) * (.6 if first and r % 2 and running else 1)
            first = False
            e = min(x + w, width / 2)
            if width / 2 - e < stone * .35: e = width / 2
            m.join(box(e - x - gap, thick, d - gap), ((x + e) / 2, -thick + rng.uniform(-lift, lift), -depth / 2 + (r + .5) * d),
                   (rng.uniform(-.3, .3), 0, rng.uniform(-.3, .3)), slot=rng.randrange(tones))
            x = e
    return m


def blocks(width, height, depth, course=0.3, block=0.6, gap=0.012, seed=1, tones=2, keep=None, rough=0.02):
    """A wall of plain boxes facing +Z, for round_edges(). Slots: `tones` stones, then mortar."""
    rng = random.Random(seed)
    m, rows = Mesh(), max(1, round(height / course))
    ch = height / rows
    for r in range(rows):
        x, first = -width / 2, True
        while x < width / 2 - 1e-6:
            w = block * rng.uniform(.75, 1.35) * (.5 if first and r % 2 else 1)
            first = False
            e = min(x + w, width / 2)
            if width / 2 - e < block * .4: e = width / 2
            if not keep or keep((x + e) / 2, (r + .5) * ch):
                m.join(box(e - x - gap, ch - gap, depth), ((x + e) / 2, r * ch + gap / 2, rng.uniform(0, rough)), slot=rng.randrange(tones))
            x = e
    if not keep:
        m.join(box(width - .02, height - .02, depth - .03), (0, .01, 0), slot=tones)
    return m


def hump(x, span, rise, power=2.0):
    """The deck line of a footbridge: flat at both ends and rounded on top."""
    t = clamp(abs(x) / (span / 2))
    return rise * (1 - t ** power) ** 1.35


def bridge(span=7.0, width=2.4, rise=2.0, thick=0.45, landing=1.2, sides=36, parapet=0.85, steps=True, balusters=True):
    """A humped stone footbridge along X over water at Y = 0. Its deck ends `thick` above Y = 0 at x = +-(span/2 + landing).
    Slots: 0 spandrel brick, 1 pale stone, 2 step and deck stone. `places` lists where balusters stand, for footbridge()."""
    m, half, reach = Mesh(), width / 2, span / 2 + landing
    m.places = []
    def deck(x): return thick + hump(x, reach * 2, rise)
    def under(x): return (rise - 0.05) * sqrt(max(0.0, 1 - (x / (span / 2)) ** 2))
    xs = [-span / 2 * cos(pi * i / sides) for i in range(sides + 1)]
    for z, s in ((half, 1), (-half, -1)):
        rows = [[(x, under(x), z) for x in xs], [(x, deck(x), z) for x in xs]]
        m.join(sheet(rows, 0, False) if s > 0 else sheet([r[::-1] for r in rows], 0, False))
        for e in (-1, 1):
            q = [(e * span / 2, -.6, z), (e * reach, -.6, z), (e * reach, deck(reach), z), (e * (span / 2 + landing * .5), deck(span / 2 + landing * .5), z), (e * span / 2, deck(span / 2), z)]
            m.face([m.point(p) for p in (q if e * s > 0 else q[::-1])], 0)
    m.grid([[(x, under(x), half) for x in xs], [(x, under(x), -half) for x in xs]], slot=0, flip=True)
    for i in range(sides):
        a, b = pi * i / sides, pi * (i + 1) / sides
        def ring(t, r): return (-(span / 2 + r) * cos(t), max(0, (rise - .05 + r) * sin(t)))
        g, big = .012, .09 if i == sides // 2 else 0
        q = [ring(a + g, 0), ring(b - g, 0), ring(b - g, .3 + big), ring(a + g, .3 + big)]
        for z in (half, -half):
            m.join(out(prism(q, .1 + big)), (0, 0, z), slot=1)
    if steps:
        n = max(8, round(2 * reach / .34))
        for i in range(n):
            x = -reach + (i + .5) * 2 * reach / n
            y = max(deck(x - reach / n), deck(x + reach / n))
            m.join(box(2 * reach / n + .02, .16, width - .1), (x, y - .14, 0), slot=2)
    else:
        line = [-reach + 2 * reach * i / 40 for i in range(41)]
        m.grid([[(x, deck(x) + .02, half) for x in line], [(x, deck(x) + .02, -half) for x in line]], slot=2)
    line = [-reach + 2 * reach * i / 44 for i in range(45)]
    for z in (half - .02, -half + .02):
        for low, high, w in ((-.06, .12, .3), (parapet, parapet + .14, .34)):
            sect = [(-w / 2, low), (w / 2, low), (w / 2, high), (-w / 2, high)]
            rows = [[(x, deck(x) + y, z + dz) for x in line] for dz, y in sect + sect[:1]]
            for a, b, (ny, nz) in zip(rows, rows[1:], ((-1, 0), (0, 1), (1, 0), (0, -1))):
                strip = sheet([a, b], 1, False)
                n = strip.normal(strip.faces[22])
                m.join(strip if n[1] * ny + n[2] * nz > 0 else _flipped(strip))
            for x, turn in ((-reach, 1), (reach, -1)):
                m.face([m.point((x, deck(x) + y, z + dz)) for dz, y in sect[::turn]], 1)
        if balusters:
            count = round(2 * reach / .26)
            m.places += [(x, deck(x) + .11, z) for x in (-reach + (i + .5) * 2 * reach / count for i in range(count))]
        else:
            m.grid([[(x, deck(x) + .1, z + .1) for x in line], [(x, deck(x) + parapet, z + .1) for x in line]], slot=0)
            m.grid([[(x, deck(x) + .1, z - .1) for x in line], [(x, deck(x) + parapet, z - .1) for x in line]], slot=0, flip=True)
        for x in (-reach, reach):
            m.join(box(.42, parapet + .3, .42), (x, deck(x) - .05, z), slot=1).join(box(.52, .1, .52), (x, deck(x) + parapet + .25, z), slot=1)
            m.join(sphere(.17, 16, 8), (x, deck(x) + parapet + .5, z), slot=1)
    return m


def baluster(height=0.7, r=0.075, sides=7, slot=0):
    h = height
    return lathe([(r * .9, 0), (r * .9, h * .08), (r * .5, h * .14), (r, h * .36), (r * .42, h * .74), (r * .62, h * .82), (r * .9, h * .93), (r * .9, h)], sides, slot, crease=180)


# ---- Venetian buildings --------------------------------------------------
def ogee(width, spring, steps=7, grow=0.0, foot=0.0):
    """Outline of a gothic opening, counterclockwise from the lower right. `grow` widens it evenly."""
    r = width / 2 + grow
    top = width / 2 * 1.5 + grow * 1.6
    p = [(r, spring), (r, spring + top * .42), (r * .13, spring + top * .62), (0, spring + top)]
    curve = [tuple(sum(c * q[k] for c, q in zip(((1-t)**3, 3*t*(1-t)**2, 3*t*t*(1-t), t**3), p)) for k in (0, 1)) for t in (i / steps for i in range(steps + 1))]
    side = [(r, foot - grow * 0)] + curve
    return side + [(-x, y) for x, y in reversed(side[:-1])]


def gothic_window(width=0.9, height=2.2, depth=0.14, columns=True, sill=True):
    """Stands on Y = 0 against a wall at Z = 0, facing +Z. Slots: 0 stone, 1 glass, 2 glazing bars."""
    m, spring = Mesh(), height - width * .75
    inner, outer, hood = ogee(width, spring), ogee(width, spring, grow=.1), ogee(width, spring, grow=.17)
    m.join(prism(outer, depth, hole=inner), (0, 0, depth / 2), slot=0)
    m.join(prism(hood[1:-1], depth + .05, hole=outer[1:-1]), (0, 0, depth / 2 + .025), slot=0)
    m.join(prism(inner, .01), (0, 0, .035), slot=1)
    m.join(box(.04, height - .1, .04), (0, 0, .055), slot=2)
    for k in range(1, 5): m.join(box(width, .028, .03), (0, spring * k / 4.3, .055), slot=2)
    for x in (-.25, .25): m.join(box(.02, spring, .03), (x * width, 0, .055), slot=2)
    top = height + .27
    m.join(lathe([(0, 0), (.05, .02), (.03, .07), (.075, .13), (.04, .19), (0, .3)], 8, crease=180), (0, top - .06, depth * .6), slot=0)
    if columns:
        for x in (-width / 2 - .045, width / 2 + .045):
            m.join(lathe([(.075, 0), (.075, .05), (.05, .09), (.045, spring - .2), (.06, spring - .17), (.05, spring - .14), (.09, spring - .03), (.09, spring), (0, spring)], 8, crease=60), (x, 0, depth), slot=0)
    if sill:
        m.join(box(width + .5, .09, depth + .16), (0, -.09, depth / 2 + .04), slot=0).join(box(width + .36, .07, depth + .08), (0, -.16, depth / 2 + .02), slot=0)
    return m


def quatrefoil(r=0.3, depth=0.12, slot=0, dark=1):
    m = Mesh()
    def outline(size, lobe): return [((size + lobe * abs(cos(2 * a)) ** .7) * cos(a), (size + lobe * abs(cos(2 * a)) ** .7) * sin(a)) for a in (tau * i / 32 for i in range(32))]
    circle = [(r * cos(tau * i / 32), r * sin(tau * i / 32)) for i in range(32)]
    m.join(prism(circle, depth, hole=outline(r * .42, r * .38)), (0, 0, depth / 2), slot=slot)
    m.join(prism(outline(r * .43, r * .4), .01), (0, 0, .03), slot=dark)
    return m


def loggia(bays=4, bay=1.0, height=2.5):
    """A row of gothic windows under quatrefoils, in one stone frame. Slots as gothic_window."""
    m, w = Mesh(), bay * bays
    for i in range(bays):
        m.join(gothic_window(bay * .74, height, sill=False), (-w / 2 + (i + .5) * bay, 0, 0))
    for i in range(bays - 1):
        m.join(quatrefoil(bay * .3), (-w / 2 + (i + 1) * bay, height + .02, 0))
    m.join(box(w + .3, .1, .3), (0, height + bay * .42, .15), slot=0).join(box(w + .16, .08, .22), (0, height + bay * .42 - .08, .11), slot=0)
    for x in (-w / 2 - .06, w / 2 + .06): m.join(box(.12, height + bay * .4, .2), (x, 0, .1), slot=0)
    return m


def balcony(width=1.6, depth=0.55, height=0.85):
    """Slab at Y = 0 against a wall at Z = 0. Slot 0 stone."""
    m = Mesh()
    m.join(box(width, .1, depth), (0, -.1, depth / 2)).join(box(width - .1, .06, depth - .05), (0, -.16, depth / 2 - .02))
    n = max(2, round(width / .75))
    bracket = [(0, 0), (.1, .05), (.13, .16), (depth * .55, .24), (depth * .85, .3), (depth * .85, .38), (0, .38)]
    for i in range(n):
        x = -width / 2 + .16 + (width - .32) * i / (n - 1)
        m.join(prism(bracket, .13), (x, -.54, 0), (0, -90, 0))
    m.join(box(width, .08, .15), (0, height - .08, depth - .09))
    for x in (-1, 1):
        m.join(box(.12, height - .08, .12), (x * (width / 2 - .07), 0, depth - .09)).join(box(.12, .08, depth), (x * (width / 2 - .07), height - .08, depth / 2))
        for k in range(2): m.join(baluster(height - .08, .05), (x * (width / 2 - .07), 0, .12 + k * .17))
    n = round((width - .3) / .17)
    for i in range(n): m.join(baluster(height - .08, .05), (-width / 2 + .22 + (width - .44) * i / max(1, n - 1), 0, depth - .09))
    return m


def shutters(width=0.9, height=1.5, slats=13, arch=False):
    """A pair of open louvred shutters beside a window `width` wide. Slot 0."""
    m, w = Mesh(), width / 2
    for side in (-1, 1):
        x = side * (width / 2 + .12 + w / 2)
        for dx in (-1, 1): m.join(box(.06, height, .04), (x + dx * (w / 2 - .03), 0, .05))
        for y in (0, height * .48, height - .07): m.join(box(w - .1, .07, .036), (x, y, .05))
        for i in range(slats):
            y = .1 + (height - .2) * i / slats
            if abs(y - height * .48) < .06: continue
            m.join(box(w - .1, .012, .055), (x, y, .05), (38, 0, 0))
        for y in (.2, height - .25): m.join(box(.12, .03, .02), (x - side * w * .42, y, .08))
    return m


def square_window(width=0.85, height=1.35, across=2, down=3):
    """Stone surround with a small cornice. Slots: 0 stone, 1 glass, 2 frame."""
    m = Mesh()
    f = .12
    for x in (-1, 1): m.join(box(f, height, .12), (x * (width + f) / 2, 0, .06), slot=0)
    m.join(box(width + 2 * f, f, .12), (0, height, .06), slot=0).join(box(width + 2 * f + .16, .07, .22), (0, height + f, .11), slot=0)
    m.join(box(width + 2 * f + .12, .09, .24), (0, -.09, .12), slot=0)
    w = window(width, height, across, down, .06, .06, .025)
    m.join(Mesh().join(w), (0, 0, .045))
    n = len(m.faces) - len(w.faces)
    m.slots[n:] = [2 if k == 0 else 1 for k in m.slots[n:]]
    return m


def water_door(width=1.2, height=2.6):
    """A round-headed stone doorway with a panelled door. Slots: 0 stone, 1 wood, 2 iron."""
    m, r = Mesh(), width / 2
    spring = height - r
    def outline(g): return [(r + g, 0)] + [((r + g) * cos(pi * i / 16), spring + (r + g) * sin(pi * i / 16)) for i in range(17)] + [(-r - g, 0)]
    m.join(prism(outline(.2), .16, hole=outline(0)), (0, 0, .08), slot=0)
    m.join(prism(outline(0), .02), (0, 0, .03), slot=1)
    for i in range(9):
        a, b = pi * i / 9 + .02, pi * (i + 1) / 9 - .02
        q = [((r + g) * cos(t), spring + (r + g) * sin(t)) for g, t in ((.02, a), (.27 if i != 4 else .36, a), (.27 if i != 4 else .36, b), (.02, b))]
        m.join(out(prism(q, .2)), (0, 0, .1), slot=0)
    for x in (-1, 1):
        m.join(box(.3, spring * .1, .24), (x * (r + .1), spring - spring * .05, .1), slot=0).join(box(.3, .3, .24), (x * (r + .1), 0, .1), slot=0)
        for j, (y, h) in enumerate(((.12, .5), (.72, .62), (1.44, .48))):
            if y + h < spring + .1: m.join(box(r * .7, h, .03), (x * r * .5, y, .05), slot=1).join(box(r * .5, h - .12, .03), (x * r * .5, y + .06, .068), slot=1)
        m.join(torus(.045, .01, 14, 6), (x * .09, 1.15, .09), (90, 0, 0), slot=2)
    m.join(box(.03, height - .05, .03), (0, 0, .055), slot=1).join(box(width, .07, .05), (0, spring, .06), slot=1)
    for i in range(1, 6):
        a = pi * i / 6
        m.join(bar((0, spring + .06, .06), (r * cos(a), spring + r * sin(a), .06), .02), slot=2)
    return m


def patch(radius=0.6, seed=1, squash=0.6):
    """Bare brick where plaster has come off: a thin ragged shape on a wall at Z = 0."""
    q = [(radius * (1 + .45 * noise(cos(a) * 1.5 + seed, sin(a) * 1.5) + .18 * noise(cos(a) * 6, sin(a) * 6 + seed)) * cos(a),
          radius * squash * (1 + .45 * noise(cos(a) * 1.5 + seed, sin(a) * 1.5) + .18 * noise(cos(a) * 6, sin(a) * 6 + seed)) * sin(a)) for a in (tau * i / 34 for i in range(34))]
    m = prism(q, .012)
    keep = [i for i, f in enumerate(m.faces) if m.normal(f)[2] > -.5]
    m.faces, m.slots, m.smooth = ([values[i] for i in keep] for values in (m.faces, m.slots, m.smooth))
    return m


def cornice(width, depth=0.45, spacing=0.22):
    """Moulded stone with small blocks below, on top of a wall. Y = 0 is its underside; the wall is at Z = 0."""
    m = Mesh()
    for y, h, d in ((0, .1, .12), (.24, .09, depth * .7), (.33, .07, depth * .85), (.4, .1, depth)):
        m.join(box(width + d * .8, h, d + .3), (0, y, d / 2 - .15))
    n = round(width / spacing)
    for i in range(n): m.join(box(spacing * .5, .14, depth * .55), (-width / 2 + (i + .5) * width / n, .1, depth * .275))
    return m


def chimney(height=1.6):
    """The flared chimney of Venice. Slots: 0 plaster, 1 stone."""
    m = Mesh()
    m.join(box(.42, height * .62, .42), slot=0).join(box(.52, .07, .52), (0, height * .6, 0), slot=1)
    m.join(lathe([(.2, height * .62), (.42, height * .94), (.45, height * .94), (.45, height), (.36, height), (.3, height * .9), (0, height * .9)], 20), slot=0)
    return m


# ---- Boats ---------------------------------------------------------------
def hull(length, beam, keel, sheer, thick=0.03, stations=30, across=14, fine=0.72, full=1.35, floor=0.12):
    """An open boat along Z with its bow at +Z. beam, keel and sheer are functions of t, 0 at the stern and 1 at the bow.
    Slots: 0 outside, 1 inside, 2 rail."""
    m = Mesh()
    def section(t, inset):
        b, k, s = max(0.0, beam(t) - inset), keel(t) + inset, sheer(t)
        row = []
        for j in range(across + 1):
            a = pi * (j / across - .5)
            x = b * (1 if a > 0 else -1) * abs(sin(a)) ** fine
            y = k + (s - k) * (1 - cos(a) ** full)
            if inset: y = max(y, k + floor)
            row.append((x, y, length * (t - .5)))
        return row
    ts = [i / stations for i in range(stations + 1)]
    outside, inside = [section(t, 0) for t in ts], [section(t, thick) for t in ts]
    m.grid(outside, slot=0, flip=False)
    m.grid(inside, slot=1, flip=True)
    m.join(out(tube([r[0] for r in outside], thick * .9, 6)), slot=2).join(out(tube([r[-1] for r in outside], thick * .9, 6)), slot=2)
    if m.normal(m.faces[across // 2])[1] > 0:
        n = 2 * stations * across
        m.faces[:n] = [f[::-1] for f in m.faces[:n]]
    if beam(0) > .02:
        for row, flip in ((outside[0], 0), (inside[0], 1)):
            ids = [m.point(p) for p in row]
            m.face(ids if flip else ids[::-1], flip)
    return m


def deck(length, beam, sheer, t0, t1, steps=12, across=8, camber=0.05, drop=0.0, slot=0):
    """A cambered deck between two places along a hull."""
    rows = []
    for i in range(steps + 1):
        t = lerp(t0, t1, i / steps)
        b = beam(t)
        rows.append([(b * u, sheer(t) - drop + camber * (1 - u * u) * min(1, b * 3), length * (t - .5)) for u in (2 * j / across - 1 for j in range(across + 1))])
    m = sheet(rows[::-1], slot)
    if m.normal(m.faces[0])[1] < 0: m.faces = [f[::-1] for f in m.faces]
    return m


def gondola(length=8.4):
    """A gondola with its bow at +Z, floating at Y = 0. Slots: 0 lacquer, 1 brass, 2 velvet, 3 wood, 4 steel."""
    m, k = Mesh(), length / 8.4
    def beam(t): return .68 * k * sin(pi * clamp(t * .985 + .0075)) ** .62
    def low(t): return k * (-.12 + .98 * abs(2 * t - 1) ** 3.6)
    def high(t): return k * (.42 + .92 * abs(2 * t - 1) ** 3.2)
    m.join(hull(length, beam, low, high, .035 * k, 34, 12, floor=.08))
    m.slots = [(0, 3, 1)[i] if i < 3 else i for i in m.slots]
    for t0, t1 in ((.70, .985), (.02, .26)):
        m.join(deck(length, beam, high, t0, t1, camber=.07, drop=.01), slot=0)
        for u in (-.55, .55):
            line = [(beam(t) * u, high(t) + .055 * k, length * (t - .5)) for t in (lerp(t0, t1, i / 14) for i in range(15))]
            m.join(tube(line, .012 * k, 5), slot=1)
        t = t0 if t0 > .5 else t1
        m.join(box(beam(t) * 1.6, .3 * k, .05), (0, high(t) - .24 * k, length * (t - .5)), slot=0)
        m.join(box(beam(t) * 1.6, .03, .07), (0, high(t) + .03 * k, length * (t - .5)), slot=1)
    # The steel prow: an S-shaped blade with six teeth forward and one back.
    blade = [(-.02, -.62), (.1, -.5), (.16, -.3)]
    for i in range(6): blade += [(.17, -.24 + i * .1), (.36, -.225 + i * .1), (.36, -.165 + i * .1), (.17, -.16 + i * .1)]
    blade += [(.17, .4), (.3, .5), (.34, .64), (.26, .78), (.1, .84), (-.04, .8), (.06, .7), (.07, .56), (.0, .42), (.02, .1), (-.2, .09), (-.2, .03), (.02, .02), (.02, -.2), (-.06, -.45)]
    m.join(prism([(x * k, y * k) for x, y in blade], .025 * k), (0, high(1) - .02 * k, length / 2 - .02), (0, -90, 0), slot=4)
    m.join(tube([(0, high(0) - .1 * k, -length / 2 + .05), (0, high(0) + .22 * k, -length / 2 - .06), (0, high(0) + .34 * k, -length / 2 + .04), (0, high(0) + .27 * k, -length / 2 + .12)], [.05 * k, .035 * k, .025 * k, .01 * k], 8), slot=4)
    # Seats
    z = -.5 * k
    back = [(.52 * cos(pi * i / 14), .16 + .5 * sin(pi * i / 14) ** .8) for i in range(15)]
    back = [(.52, 0), *back, (-.52, 0)]
    m.join(prism([(x * k, y * k) for x, y in back], .12 * k), (0, .22 * k, z - .4 * k), (-10, 0, 0), slot=2)
    m.join(tube([(x * k, y * k, 0) for x, y in back], .026 * k, 6), (0, .22 * k, z - .33 * k), (-10, 0, 0), slot=1)
    m.join(box(1.0 * k, .18 * k, .6 * k, .07 * k, 3), (0, .14 * k, z), slot=2)
    for x in (-.25, .25): m.join(box(.44 * k, .13 * k, .5 * k, .06 * k, 3), (x * k, .3 * k, z + .02), slot=2)
    for x in (-1, 1):
        m.join(box(.34 * k, .16 * k, .4 * k, .05 * k, 2), (x * .32 * k, .16 * k, z + 1.25 * k), slot=2).join(box(.34 * k, .36 * k, .07 * k, .03 * k, 2), (x * .32 * k, .28 * k, z + 1.45 * k), slot=2)
        for t in (.33, .42, .62): m.join(lathe([(0, 0), (.05, 0), (.025, .04), (.045, .1), (.02, .15), (0, .19)], 8, crease=180), (x * beam(t) * .99, high(t) + .01, length * (t - .5)), scale=k, slot=1)
    m.join(box(.8 * k, .015, 1.7 * k), (0, -.02 * k + .02, z + .9 * k), slot=2)
    # Rowlock and oar
    t = .24
    p = (beam(t) * .95, high(t), length * (t - .5))
    m.join(tube([p, add(p, (.02, .22 * k, .05)), add(p, (.1 * k, .38 * k, -.03)), add(p, (.03 * k, .52 * k, .06))], [.06 * k, .05 * k, .045 * k, .03 * k], 8), slot=3)
    a, b = add(p, (-.3 * k, .85 * k, -1.0 * k)), add(p, (1.0 * k, -.75 * k, 1.75 * k))
    m.join(tube([a, mix(a, b, .5), mix(a, b, .72)], [.026 * k, .03 * k, .03 * k], 8), slot=3)
    d = sub(b, a)
    m.join(bar(mix(a, b, .7), b, .15 * k, .025 * k), slot=3)
    return m


def yacht(length=9.0, mast=12.0, heel_side=1, jib=True, boom_angle=14.0):
    """A sloop under sail, bow at +Z, floating at Y = 0.
    Slots: 0 hull, 1 teak, 2 white cabin, 3 dark glass, 4 metal, 5 sail, 6 rope, 7 stripe."""
    m, L = Mesh(), length
    def beam(t): return L * .152 * (clamp(t / .42) * .3 + .7 if t < .42 else 1) * (1 if t < .42 else max(0.0, 1 - ((t - .42) / .58) ** 2.1) ** .82)
    def low(t): return -L * .045 + L * .085 * max(0, (t - .62) / .38) ** 2.2 + L * .06 * max(0, (.22 - t) / .22) ** 1.5
    def high(t): return L * (.098 + .035 * (t - .35) ** 2 * 4 * (1 if t > .35 else .35))
    body = hull(L, beam, low, high, .04, 34, 16, .62, 1.5)
    keep = [i for i, k in enumerate(body.slots) if k != 1]
    body.faces, body.slots, body.smooth = [body.faces[i] for i in keep], [body.slots[i] for i in keep], [body.smooth[i] for i in keep]
    body.slots = [2 if k == 2 else k for k in body.slots]
    m.join(body)
    # A stripe just below the rail, laid on the hull.
    for side in (-1, 1):
        rows = []
        for f in (.80, .87):
            a = acos((1 - f) ** (1 / 1.5))
            rows.append([(side * (beam(t) * sin(a) ** .62 + .006), low(t) + (high(t) - low(t)) * f, L * (t - .5)) for t in (i / 34 * .985 for i in range(35))])
        strip = sheet(rows, 7)
        if strip.normal(strip.faces[5])[0] * side < 0: strip.faces = [f[::-1] for f in strip.faces]
        m.join(strip)
    m.join(deck(L, beam, high, 0, .995, 26, 8, .06), slot=1)
    for k in range(-4, 5):
        line = [(beam(t) * k * .2, high(t) + .06 * (1 - (k * .2) ** 2) * min(1, beam(t) * 3) + .001, L * (t - .5)) for t in (lerp(.58, .97, i / 10) for i in range(11))]
        m.join(tube(line, .005, 4, caps=False), slot=3)
    # Cabin with a rounded roof, tapering forward
    z0, z1, base = -L * .10, L * .21, high(.5) + .02
    rows = []
    for i in range(13):
        f = i / 12
        z, w = lerp(z0, z1, f), L * .098 * (1 - .42 * f ** 2)
        h = L * .062 * smoothstep(1.02, .72, f) + .015
        sect = [(w, 0), (w * .97, h * .75), (w * .86, h * .98), (w * .45, h * 1.12), (0, h * 1.16)]
        rows.append([(x, base + y, z) for x, y in sect + [(-x, y) for x, y in sect[-2::-1]]])
    m.join(out(sheet(rows, 2)))
    m.face([m.point(p) for p in rows[0]][::1], 2)
    m.join(box(L * .06, L * .055, .03), (0, base, z0 - .01), slot=3)
    for side in (-1, 1):
        for f0, f1 in ((.08, .3), (.36, .55)):
            q = []
            for f, y in ((f0, .28), (f1, .28), (f1 - .02, .68), (f0 + .03, .68)):
                w = L * .098 * (1 - .42 * f ** 2) * (1 - .03 * y / .75)
                q.append((side * (w + .012), base + y * L * .062 * smoothstep(1.02, .72, f), lerp(z0, z1, f)))
            ids = [m.point(p) for p in q]
            m.face(ids if side < 0 else ids[::-1], 3)
        m.join(tube([(side * L * .07, base + L * .068, z0 + .1), (side * L * .066, base + L * .085, z0 + .3), (side * L * .055, base + L * .08, lerp(z0, z1, .55)), (side * L * .053, base + L * .064, lerp(z0, z1, .62))], .014, 6), slot=1)
        m.join(box(.06, L * .035, L * .24, .015, 1), (side * L * .088, high(.25), -L * .24), slot=2)
        m.join(cylinder(.075, .13, 14, .06, .01), (side * L * .088, high(.25) + L * .035, -L * .18), slot=4)
        m.join(box(L * .045, .05, L * .22), (side * L * .062, high(.25) + .03, -L * .24), slot=1)
    m.join(box(L * .055, .4, .1, .03, 1), (0, high(.2), -L * .31), slot=2).join(torus(.32, .016, 28, 6), (0, high(.2) + .55, -L * .322), (80, 0, 0), slot=4)
    for i in range(6): m.join(tube([(0, high(.2) + .55, -L * .322), (.32 * cos(tau * i / 6), high(.2) + .55 + .32 * sin(tau * i / 6), -L * .322 + .05 * sin(tau * i / 6))], .008, 4), slot=4)
    # Rails
    for side in (-1, 1):
        posts = [(side * beam(t) * .95, high(t), L * (t - .5)) for t in (.03, .16, .3, .44, .58, .72, .85, .94)]
        for p in posts: m.join(cylinder(.014, .62, 6), p, slot=4)
        for h in (.32, .6): m.join(tube([add(p, (0, h, 0)) for p in posts], .007, 4), slot=4)
    nose = high(.97)
    m.join(tube([(-beam(.94) * .95, high(.94) + .6, L * .44), (-.12, nose + .66, L * .5), (.12, nose + .66, L * .5), (beam(.94) * .95, high(.94) + .6, L * .44)], .016, 6), slot=4)
    m.join(tube([(-beam(.03) * .95, high(.03) + .6, -L * .47), (beam(.03) * .95, high(.03) + .6, -L * .47)], .016, 6), slot=4)
    # Rig
    zm, foot = L * .06, high(.56) + L * .06
    top = foot + mast
    m.join(tube([(0, foot - .1, zm), (0, lerp(foot, top, .6), zm), (0, top, zm)], [.075, .07, .04], 12), slot=4)
    for f, w in ((.4, .115), (.7, .085)): m.join(tube([(-L * w, lerp(foot, top, f) + .1, zm - .08), (0, lerp(foot, top, f), zm), (L * w, lerp(foot, top, f) + .1, zm - .08)], [.016, .03, .016], 6), slot=4)
    for side in (-1, 1):
        a = (side * beam(.55) * .93, high(.55), zm - .1)
        m.join(tube([a, (side * L * .115, lerp(foot, top, .4) + .1, zm - .08), (side * L * .085, lerp(foot, top, .7) + .1, zm - .08), (0, top - .15, zm)], .007, 4), slot=4)
        m.join(tube([add(a, (0, 0, -.12)), (0, lerp(foot, top, .4), zm)], .006, 4), slot=4)
    bow, stern = (0, high(.98) + .03, L * .475), (0, high(.02) + .02, -L * .485)
    m.join(tube([bow, (0, top - .1, zm)], .009, 4), slot=4).join(tube([stern, (0, top, zm)], .007, 4), slot=4)
    m.join(tube([(0, top, zm), (0, top + .45, zm)], .006, 4), slot=4).join(box(.02, .12, .26), (0, top + .2, zm - .13), slot=7)
    # Sails
    angle = boom_angle * pi / 180 * heel_side
    tack, long = (0, foot + .55, zm - .1), L * .43
    def along(d, y, belly): return (tack[0] + sin(angle) * d + cos(angle) * belly * heel_side, y, tack[2] - cos(angle) * d + sin(angle) * belly)
    m.join(tube([(0, tack[1] - .1, zm), along(long + .2, tack[1] - .1, 0)], .055, 10), slot=4)
    m.join(tube([along(long * .6, tack[1] - .15, 0), (0, high(.25) + .1, -L * .2)], .01, 4), slot=6)
    height = top - .35 - tack[1]
    def main(u, v):
        chord = long * ((1 - v) ** .86 * .95 + .05) + long * .07 * sin(pi * v) 
        return along(chord * u, tack[1] + height * v + .1 * u * (1 - v), chord * (.13 * sin(pi * u ** .75) + .16 * v * u))
    m.join(sheet([[main(i / 12, j / 22) for i in range(13)] for j in range(23)], 5))
    for v in (.2, .4, .6, .8): m.join(tube([main(i / 8, v) for i in range(9)], .013, 4), slot=6)
    for v in (.1, .3, .5, .7, .9): m.join(tube([main(i / 8, v) for i in range(9)], .005, 4), slot=6)
    if jib:
        head, clew = mix(bow, (0, top - .1, zm), .9), (heel_side * L * .1, foot + .5, zm - L * .09)
        def genoa(u, v):
            a = mix(add(bow, (0, .25, 0)), head, v)
            c = mix(clew, head, v ** .94)
            p = mix(a, c, u)
            belly = L * .062 * sin(pi * u ** .8) * (1 - v) ** .6
            return (p[0] + heel_side * belly, p[1] - .12 * sin(pi * u) * (1 - v), p[2])
        m.join(sheet([[genoa(i / 12, j / 22) for i in range(13)] for j in range(23)], 5))
        for v in (.12, .28, .44, .6, .76): m.join(tube([genoa(i / 8, v) for i in range(9)], .005, 4), slot=6)
        m.join(tube([clew, (heel_side * L * .1, high(.3) + .1, -L * .16)], .01, 4), slot=6)
    return m


def skiff(length=3.8):
    """A clinker rowing boat, bow at +Z. Slots: 0 painted outside, 1 bare wood, 2 rail, 3 iron."""
    k, m = length / 3.8, Mesh()
    def beam(t): return .66 * k * (min(1, .62 + t * .9) if t < .42 else max(0, 1 - ((t - .42) / .58) ** 2.3) ** .8)
    def low(t): return k * (-.1 + .34 * max(0, (t - .6) / .4) ** 2)
    def high(t): return k * (.42 + .32 * (t - .4) ** 2 * (2.4 if t > .4 else .8))
    m.join(hull(length, beam, low, high, .03, 26, 14, .75, 1.2, floor=.05))
    for f in (.3, .5, .7, .86):
        a = acos((1 - f) ** (1 / 1.2))
        for side in (-1, 1): m.join(tube([(side * (beam(t) * sin(a) ** .75 + .004), low(t) + (high(t) - low(t)) * f, length * (t - .5)) for t in (i / 20 * .98 for i in range(21))], .012, 4), slot=0)
    for t in (.16, .42, .66): m.join(box(beam(t) * 1.74, .035, .24 * k), (0, high(t) - .16 * k, length * (t - .5)), slot=1)
    for t in (.1, .2, .3, .5, .58, .76, .84):
        rib = [(beam(t) * .95 * (1 if a > 0 else -1) * abs(sin(a)) ** .75, low(t) + .05 + (high(t) - low(t) - .05) * (1 - cos(a) ** 1.2), length * (t - .5)) for a in (pi * (j / 12 - .5) for j in range(13))]
        m.join(tube(rib, .014, 4), slot=1)
    for x in (-.05, .02):
        a, b = (x * k - .12, .4 * k, -1.35 * k), (x * k + .16, .46 * k, 1.1 * k)
        m.join(tube([a, mix(a, b, .74)], .02, 8), slot=1).join(bar(mix(a, b, .72), b, .12, .02), slot=1)
    for side in (-1, 1): m.join(torus(.05, .01, 12, 5), (side * beam(.4) * .98, high(.4) + .055, -.38 * k), (90, 0, 0), slot=3).join(cylinder(.012, .06, 6), (side * beam(.4) * .98, high(.4) - .02, -.38 * k), slot=3)
    return m


# ---- Harbour things ------------------------------------------------------
def palina(height=3.4, r=0.085, turns=5):
    """A striped mooring pole. Slots: 0 red, 1 white, 2 gold."""
    m, sides, rows = Mesh(), 16, 22
    ids = []
    for j in range(rows + 1):
        size, twist = r * (1 - .12 * j / rows), -tau * turns * j / rows
        ids.append([m.point((size * cos(-tau * i / sides + twist), height * j / rows, size * sin(-tau * i / sides + twist))) for i in range(sides)])
    for j in range(rows):
        for i in range(sides):
            k = (i + 1) % sides
            m.face((ids[j][i], ids[j][k], ids[j+1][k], ids[j+1][i]), int(i >= sides / 2), True)
    m.join(lathe([(r * .9, 0), (r * 1.1, .02), (r * .75, .05), (r * 1.05, .12), (r * .8, .18), (r * .2, .23), (0, .3)], 12, crease=180), (0, height, 0), slot=2)
    return m


def bricola(height=2.6, seed=1):
    """Three timber piles bound together. Slots: 0 timber, 1 iron, 2 weed."""
    m, rng = Mesh(), random.Random(seed)
    for k in range(3):
        a = tau * k / 3 + .4
        foot, top = (.3 * cos(a), -.8, .3 * sin(a)), (.12 * cos(a), height + rng.uniform(-.2, .15), .12 * sin(a))
        path = [mix(foot, top, i / 14) for i in range(15)]
        radii = [.13 * (1 - .12 * abs(sin(i * 1.7 + k))) * (.72 if 5 <= i <= 6 else 1) for i in range(15)]
        m.join(tube(path, radii, 12), slot=0)
        m.join(tube([mix(foot, top, .15), mix(foot, top, .34)], .137, 12, caps=False), slot=2)
    for y in (height * .62, height * .68): m.join(torus(.27, .025, 24, 6), (0, y, 0), slot=1)
    return m


def lantern(size=0.5, sides=6):
    """A framed glass lantern standing on Y = 0. Slots: 0 iron, 1 lit glass."""
    m, k = Mesh(), size / .5
    low, high = .105 * k, .17 * k
    m.join(lathe([(0, 0), (.05 * k, 0), (.05 * k, .03 * k), (low * 1.12, .05 * k), (low * 1.12, .075 * k), (0, .075 * k)], sides * 2), slot=0)
    y0, y1 = .075 * k, .36 * k
    corners = [(cos(tau * i / sides), sin(tau * i / sides)) for i in range(sides)]
    ids = [[m.point((r * x, y, r * z)) for x, z in corners] for r, y in ((low * .96, y0), (high * .96, y1))]
    for i in range(sides):
        j = (i + 1) % sides
        m.face((ids[0][j], ids[0][i], ids[1][i], ids[1][j]), 1)
        (x, z), (u, w) = corners[i], corners[j]
        m.join(bar((low * x, y0, low * z), (high * x, y1, high * z), .016 * k), slot=0)
        m.join(bar((high * x, y1, high * z), (high * u, y1, high * w), .026 * k), slot=0)
        m.join(bar((low * x, y0, low * z), (low * u, y0, low * w), .022 * k), slot=0)
        f = .62
        r, y = lerp(low, high, f), lerp(y0, y1, f)
        m.join(bar((r * x, y, r * z), (r * u, y, r * w), .008 * k), slot=0)
    m.join(lathe([(0, y1), (high * 1.2, y1), (high * 1.18, y1 + .02 * k), (high * .62, y1 + .085 * k), (high * .58, y1 + .12 * k), (high * .66, y1 + .13 * k), (high * .2, y1 + .19 * k), (.03 * k, y1 + .2 * k), (.035 * k, y1 + .23 * k), (0, y1 + .29 * k)], sides * 2, crease=20), slot=0)
    return m


def lamp(height=3.3, arms=1, size=0.55, sides=6):
    """A cast-iron street lamp. arms 0 puts one lantern on top, 1 hangs one toward +X, 2 or 3 add side lanterns.
    Slots: 0 iron, 1 lit glass."""
    m, h = Mesh(), height
    m.join(box(.42, .08, .42, .015, 1)).join(lathe([(.17, .08), (.17, .2), (.13, .26), (.145, .34), (.12, .5), (.085, .62), (.1, .66), (.1, .7), (.06, .76)], 20, crease=60))
    rows = [[((r * (1 - .1 * (i % 2))) * cos(-tau * i / 24), y, r * (1 - .1 * (i % 2)) * sin(-tau * i / 24)) for i in range(24)] for r, y in ((.058, .74), (.042, h * .82))]
    m.grid(rows, True, flip=False)
    if m.normal(m.faces[-24])[0] < 0: m.faces[-24:] = [f[::-1] for f in m.faces[-24:]]
    m.join(lathe([(.042, h * .8), (.07, h * .81), (.07, h * .825), (.045, h * .84), (.035, h * .97), (.06, h * .975), (.06, h * .985), (0, h)], 16, crease=60))
    lamps = []
    if arms == 0: lamps = [(0, h * .985, 0)]
    if arms == 1:
        m.join(sphere(.05, 14, 8), (0, h + .03, 0))
        a = .52
        m.join(tube([(0, h * .93, 0), (a * .5, h * .97, 0), (a, h * .965, 0)], .018, 8))
        m.join(tube([(.02, h * .8, 0), (a * .34, h * .83, 0), (a * .58, h * .9, 0), (a * .5, h * .945, 0), (a * .36, h * .93, 0), (a * .38, h * .9, 0)], .012, 6))
        m.join(tube([(a, h * .965, 0), (a, h * .945, 0)], .012, 6))
        lamps = [(a, h * .945 - .64 * size / .5, 0)]
    if arms > 1:
        lamps = [(0, h * .985, 0)]
        for k in range(arms if arms > 2 else 2):
            t = tau * k / max(2, arms)
            c, d = cos(t), sin(t)
            m.join(tube([(0, h * .78, 0), (.2 * c, h * .74, .2 * d), (.4 * c, h * .755, .4 * d), (.44 * c, h * .8, .44 * d)], .018, 8))
            m.join(tube([(.1 * c, h * .765, .1 * d), (.16 * c, h * .81, .16 * d), (.27 * c, h * .81, .27 * d), (.26 * c, h * .775, .26 * d)], .011, 6))
            lamps.append((.44 * c, h * .8, .44 * d))
    for p in lamps: m.join(lantern(size, sides), p, (0, 45 if sides == 4 else 0, 0))
    return m


def barrel(height=0.9, r=0.3):
    """Slots: 0 oak, 1 iron."""
    m = lathe([(0, 0), (r * .8, 0), *[(r * (.8 + .2 * sin(pi * i / 8)), height * i / 8) for i in range(9)], (r * .72, height), (r * .72, height - .03), (0, height - .03)], 24, crease=60)
    for f in (.08, .27, .73, .92): m.join(lathe([(r * (.805 + .2 * sin(pi * f)), height * f - .025), (r * (.825 + .2 * sin(pi * f)), height * f), (r * (.805 + .2 * sin(pi * f)), height * f + .025)], 24), slot=1)
    return m


def crate(w=0.6, h=0.45, d=0.45):
    m = Mesh()
    for i in range(4):
        y = .02 + (h - .02) * i / 4
        for z in (-1, 1): m.join(box(w, h / 4 - .02, .02), (0, y, z * (d / 2 - .01)))
        for x in (-1, 1): m.join(box(.02, h / 4 - .02, d - .04), (x * (w / 2 - .01), y, 0))
    for x in (-1, 1):
        for z in (-1, 1): m.join(box(.05, h, .05), (x * (w / 2 - .045), 0, z * (d / 2 - .045)))
    m.join(box(w - .04, .02, d - .04), (0, .02, 0))
    return m


def coil(r=0.28, turns=4, rope=0.022):
    """A coiled rope lying on the ground."""
    n = 28 * turns
    return tube([((r - rope * .5 * (i / 28 % 1) - (i // 56) * rope * 1.8) * cos(tau * i / 28), rope + rope * 1.9 * ((i / 28) % 2), (r - rope * .5 * (i / 28 % 1) - (i // 56) * rope * 1.8) * sin(tau * i / 28)) for i in range(n)], rope, 6)


def pot(height=0.8, r=0.36):
    """A clay planter. Slots: 0 clay, 1 soil."""
    m = lathe([(0, 0), (r * .62, 0), (r * .66, height * .06), (r * .6, height * .1), (r * .86, height * .42), (r * .98, height * .72), (r * .94, height * .84), (r * 1.1, height * .88), (r * 1.13, height * .95), (r * 1.08, height), (r * .92, height), (r * .88, height * .88)], 36, crease=50)
    return m.join(lathe([(r * .9, height * .9), (0, height * .92)], 24), slot=1)


# ---- Thatch and plants ---------------------------------------------------
def thatch(low, high, y0, y1, courses=12, thick=0.12, seed=1, tones=3, shag=0.5, curve=0.0, lining=True):
    """Layered straw between a lower outline and an upper one: counterclockwise (x, z) points, the same number in each.
    Each course hangs over the next with a ragged edge. curve above 0 makes the slope hollow.
    Without `lining` each strand is one face, for double-sided straw. Slots: straw tones."""
    m, rng, n = Mesh(), random.Random(seed), len(low)
    step = 1 / courses
    centre = (sum(p[0] for p in high) / n, sum(p[1] for p in high) / n)
    def at(i, t, lift):
        i %= n
        x, z = lerp(low[i][0], high[i][0], t), lerp(low[i][1], high[i][1], t)
        a, b = low[i - 1], low[(i + 1) % n]
        nx, nz = b[1] - a[1], a[0] - b[0]
        s = hypot(nx, nz) or 1
        if nx * (low[i][0] - centre[0]) + nz * (low[i][1] - centre[1]) < 0: s = -s
        y = lerp(y0, y1, t + curve * t * (t - 1))
        slope = hypot(low[i][0] - high[i][0], low[i][1] - high[i][1]) / hypot(y1 - y0, .01)
        return (x + nx / s * lift, y + lift * min(1.5, slope), z + nz / s * lift)
    for c in range(courses):
        t0, t1 = c * step, min(1, (c + 1.35) * step)
        top = [at(i, t1, thick * .1) for i in range(n)]
        low_edge = [at(i, t0 - step * shag * rng.random() * (.9 if c else .5), thick * rng.uniform(.75, 1.1)) for i in range(n)]
        under = [at(i, t0 + step * .15, thick * .1) for i in range(n)]
        a, b, d = ([m.point(p) for p in row] for row in (low_edge, top, under))
        for i in range(n):
            j = (i + 1) % n
            if low[i] == low[j]: continue
            tone = rng.randrange(tones)
            for q in ((a[i], a[j], b[j], b[i]), (d[i], d[j], a[j], a[i]))[:2 if lining else 1]:
                m.face(q, tone)
    return m if m.normal(m.faces[0])[1] > 0 or dot(m.normal(m.faces[0]), sub(m.points[m.faces[0][0]], (centre[0], y0, centre[1]))) > 0 else _flipped(m)


def _flipped(m):
    m.faces = [f[::-1] for f in m.faces]
    return m


def rounded(w, d, n=80, power=6.0):
    """Counterclockwise (x, z) outline between a rectangle and an ellipse, evenly spaced."""
    raw = [((abs(cos(a)) ** (2 / power)) * (1 if cos(a) > 0 else -1) * w / 2, (abs(sin(a)) ** (2 / power)) * (1 if sin(a) > 0 else -1) * d / 2) for a in (tau * i / 720 for i in range(720))]
    total = [0.0]
    for p, q in zip(raw, raw[1:] + raw[:1]): total.append(total[-1] + hypot(q[0] - p[0], q[1] - p[1]))
    line, k = [], 0
    for i in range(n):
        want = total[-1] * i / n
        while total[k + 1] < want: k += 1
        line.append(raw[k])
    return line


def tulip(height=0.45, seed=1, bloom=0.075, open_=0.35):
    """One flower. Slots: 0 stem and leaves, 1 petals, 2 darker petals."""
    m, rng = Mesh(), random.Random(seed)
    lean, a0 = rng.uniform(.02, .12) * height, rng.uniform(0, tau)
    path = [(lean * t * t * cos(a0), height * t, lean * t * t * sin(a0)) for t in (0, .35, .7, 1)]
    m.join(tube(path, .0075 * height / .45, 5, caps=False), slot=0)
    b = bloom
    for k in range(6):
        a, inner = a0 + tau * k / 6, k % 2
        rows = []
        for j in range(5):
            v = j / 4
            r = b * ((.18 + .75 * sin(pi * min(1, v * .62 + .02)) ** .8) * (1 - .1 * inner) + open_ * .35 * max(0, v - .5) - .12 * (v > .9))
            half = (.62, .66, .6, .42, .07)[j]
            rows.append([(path[-1][0] + r * (1 - .1 * abs(u)) * cos(a + u * half * 1.05), height + b * 1.75 * v * (1 - .1 * abs(u)) - .004, path[-1][2] + r * (1 - .1 * abs(u)) * sin(a + u * half * 1.05)) for u in (-1, 0, 1)])
        m.join(sheet(rows, 1 + inner))
    for k in range(rng.choice((2, 3))):
        a = a0 + 1 + k * 2.3
        long, w = height * rng.uniform(.75, 1.0), height * .075
        rows = []
        for j in range(6):
            v = j / 5
            r, y = long * .42 * v ** 1.4 + .005, long * (v - .32 * v ** 3)
            half = w * sin(pi * min(1, v * .86 + .14)) ** .8
            rows.append([(r * cos(a) - u * half * sin(a), y + abs(u) * half * .5, r * sin(a) + u * half * cos(a)) for u in (-1, 0, 1)])
        m.join(sheet(rows, 0))
    return m


def tulips(width, depth, rows=4, gap=0.13, seed=1, height=0.45):
    """A strip of tulips in rows along X, on Y = 0. Slots as tulip."""
    rng, m = random.Random(seed), Mesh()
    kinds = [tulip(height * rng.uniform(.85, 1.12), seed * 10 + k, open_=rng.uniform(.1, .6)) for k in range(6)]
    for r in range(rows):
        for i in range(round(width / gap)):
            m.join(rng.choice(kinds), (-width / 2 + (i + .5 + rng.uniform(-.28, .28)) * gap, 0, -depth / 2 + (r + .5 + rng.uniform(-.2, .2)) * depth / rows), (0, rng.uniform(0, 360), 0), rng.uniform(.88, 1.1))
    return m


def cypress(height=6.0, seed=1, sprays=2600, tones=2):
    """A slim cypress made of small upright sprays. Slots: 0 bark, then leaf tones."""
    rng, m = random.Random(seed), Mesh()
    m.join(cylinder(height * .018, height * .9, 8, height * .004))
    for _ in range(sprays):
        t = rng.random() ** .85
        r = height * .085 * (sin(pi * min(1, t * .8 + .16)) ** .8) * (1 + .2 * noise(t * 9, seed)) * rng.uniform(.75, 1.05)
        a = rng.uniform(0, tau)
        p = (r * cos(a), height * (.05 + .93 * t), r * sin(a))
        s, lean = height * .026 * rng.uniform(.7, 1.3), rng.uniform(.1, .5)
        side = (-sin(a) * s * .3, 0, cos(a) * s * .3)
        tip = add(p, (cos(a) * s * lean, s * 1.5, sin(a) * s * lean))
        m.face([m.point(q) for q in (p, add(mix(p, tip, .45), side), tip, sub(mix(p, tip, .45), side))], 1 + rng.randrange(tones), True)
    return m


def crag(radius, height, seed=1, flat=0.45, sides=96, rings=34, strata=7.0, rough=0.25, sink=1.0, squash=1.0):
    """A sea cliff with ledges and broken faces. Its flat top is at `height`, about `flat` of the radius wide.
    Slots: 0 rock, 1 turf, 2 wet foot. `foot` lists its outline at the waterline."""
    m, grid = Mesh(), []
    def spread(a, t):
        c, s = cos(a), sin(a)
        big = 1 + .28 * noise(c * 1.4 + seed, s * 1.4, t * .8, seed) + .12 * noise(c * 4, s * 4 + seed, t * 2, seed)
        cut = ridged(c * 2.4 + seed, s * 2.4, t * 1.5, 4, seed) - .5
        ledge = (floor(t * strata) + smoothstep(.55, 1, t * strata % 1)) / strata
        prof = lerp(1.0, flat, lerp(t, ledge, .65) ** 1.15)
        return radius * prof * (big + rough * cut * (1 - .5 * t))
    for j in range(rings + 1):
        t = j / rings
        row = []
        for i in range(sides):
            a = tau * i / sides
            r = spread(a, t)
            row.append((r * cos(a), lerp(-sink, height, t) + .12 * height * noise(cos(a) * 3, sin(a) * 3, seed + t * 3, seed) * sin(pi * t), r * sin(a) * squash))
        grid.append(row)
    m.foot = [grid[round(rings * sink / (height + sink))][i] for i in range(sides)]
    for j in range(1, 7):
        f = 1 - j / 6
        grid.append([(p[0] * f, height + .06 * height * noise(p[0] * f * .8, p[2] * f * .8, 0, seed) * (1 - f) * 0 + .1 * (1 - f * f) + .05 * noise(p[0] * f * 2, p[2] * f * 2), p[2] * f) for p in grid[rings]])
    m.grid(grid, True, 0, True, flip=True)
    for k, f in enumerate(m.faces):
        y = sum(m.points[i][1] for i in f) / len(f)
        up = abs(m.normal(f)[1])
        if k // sides >= rings - 1 or (up > .75 and y > height * .55): m.slots[k] = 1
        elif y < .32 + .12 * noise(m.points[f[0]][0], m.points[f[0]][2]): m.slots[k] = 2
    return m


# ---- Putting things in a scene -------------------------------------------
class Stock:
    """Parts that are used many times. The first use stores the mesh and later ones share it."""
    def __init__(self, scene):
        self.scene, self.kinds, self.used, self.source = scene, {}, {}, {}

    def add(self, key, make, materials, bevel=0.0):
        self.kinds[key] = (key, make, [materials] if isinstance(materials, str) else materials, bevel)

    def variant(self, key, original, materials):
        """The same mesh in other materials."""
        root, make, _, bevel = self.kinds[original]
        self.kinds[key] = (root, make, [materials] if isinstance(materials, str) else materials, bevel)

    def put(self, key, at, yaw=0.0, scale=1.0, tilt=0.0):
        root, make, materials, bevel = self.kinds[key]
        n = self.used[key] = self.used.get(key, 0) + 1
        name = key if n == 1 else f"{key}_{n}"
        if root not in self.source:
            self.source[root] = (name, materials)
            self.scene.mesh(name, make(), materials, at, (tilt, yaw, 0), scale)
            if bevel: round_edges(self.scene, name, bevel, 1)
            return name
        source, first = self.source[root]
        self.scene.instance(source, name, at, (tilt, yaw, 0), scale)
        for slot, (old, new) in enumerate(zip(first, materials)):
            if old != new: self.scene.tool("material_assign", object=name, material=new, slot=slot)
        return name


def turned(p, yaw, at):
    return add(rotate(p, (0, yaw, 0)), at)


def footbridge(s, name, materials, at=(0, 0, 0), yaw=0.0, **shape):
    """A bridge() whose balusters are shared copies. Materials: spandrel, pale stone, deck."""
    m = bridge(**shape)
    tall = shape.get("parapet", 0.85) - .1
    rounded_blocks(s, name, m, materials, at, (0, yaw, 0), .014, 1)
    stock = Stock(s)
    stock.add(name + "Baluster", lambda: baluster(tall, sides=12), materials[1])
    for p in m.places: stock.put(name + "Baluster", turned(p, yaw, at), yaw)
    return m


def _outside(a, b, gaps):
    """The pieces of a to b that lie outside every gap."""
    parts = [(a, b)]
    for g, h in gaps:
        parts = [q for p, r in parts for q in ((p, min(r, g)), (max(p, h), r)) if q[1] - q[0] > .05]
    return parts


def shell(width, height, depth=4.0, base=0.8, lines=(), seed=1, patches=5, quoins=True, gaps=()):
    """The plain part of a palazzo: wall, plinth, string courses, corner stones and bare brick.
    Its front is at Z = 0 and faces +Z. Slots: 0 plaster, 1 stone, 2 brick, 3 damp foot."""
    rng, m = random.Random(seed), Mesh()
    m.join(box(width, height, depth), (0, 0, -depth / 2), slot=0)
    x = -width / 2
    while x < width / 2 - .01:
        w = min(rng.uniform(.7, 1.2), width / 2 - x)
        if width / 2 - x - w < .3: w = width / 2 - x
        for a, b in _outside(x, x + w, gaps):
            m.join(box(b - a - .015, base * .55, .1), ((a + b) / 2, 0, .0), slot=3).join(box(b - a - .015, base * .43, .1), ((a + b) / 2, base * .56, 0), slot=1)
        x += w
    for a, b in _outside(-width / 2 - .02, width / 2 + .02, gaps): m.join(box(b - a, .07, .16), ((a + b) / 2, base, 0), slot=1)
    for y in lines: m.join(box(width + .06, .11, .18), (0, y, 0), slot=1).join(box(width + .03, .06, .12), (0, y - .06, 0), slot=1)
    if quoins:
        n = int((height - base) / .36)
        for i in range(n):
            w = .5 if i % 2 else .32
            for e in (-1, 1): m.join(box(w, .33, .07), (e * (width / 2 - w / 2 + .02), base + .1 + i * .36, .0), slot=1)
    for _ in range(patches):
        low = rng.random() < .6
        r = rng.uniform(.35, .8)
        m.join(patch(r, rng.random() * 99), (rng.uniform(-.42, .42) * width, base + r * .5 if low else rng.uniform(.3, .9) * height, .002), slot=2)
    return m


def eave_tiles(width=2.0, slope=1.1, sides=4):
    """Two metres of half-round tiles down a gentle slope toward +Z. Slots: 3 tile tones."""
    rng, m, columns, courses = random.Random(4), Mesh(), round(width / .2), max(2, round(slope / .36))
    w, l = width / columns, slope / courses
    for c in range(courses):
        for k in range(columns):
            x, z0, z1 = -width / 2 + (k + .5) * w, c * l, (c + 1.15) * l
            rows = [[(x + w * .52 * f * cos(pi - pi * i / sides), lift + w * .46 * f * sin(pi * i / sides), z) for i in range(sides + 1)] for z, lift, f in ((z0, 0, .86), (z1, .03, 1))]
            tone = rng.randrange(3)
            m.grid(rows, slot=tone, flip=True)
            m.face([m.point(p) for p in rows[1]][::-1], tone)
    m.join(box(width, .05, slope), (0, -.06, slope / 2), slot=2)
    return m


def campanile(height=16.0, w=2.6):
    """The bell tower of Saint Mark's. Slots: 0 brick, 1 stone, 2 copper, 3 dark, 4 gold."""
    m, shaft = Mesh(), height * .56
    m.join(box(w * 1.16, .5, w * 1.16), slot=1).join(box(w * 1.08, .3, w * 1.08), (0, .5, 0), slot=1)
    m.join(box(w * .95, shaft, w * .95), (0, .6, 0), slot=0)
    for yaw in range(0, 360, 90):
        for i in range(5): m.join(box(w * .1, shaft - .3, w * .03), turned((w * (i - 2) * .22, .7, w * .487), yaw, (0, 0, 0)), (0, yaw, 0), slot=0)
        for i in range(4):
            m.join(out(prism([(w * .06 * cos(pi * k / 8), w * .06 * sin(pi * k / 8)) for k in range(9)], w * .03)), turned((w * (i - 1.5) * .22, shaft + .15, w * .487), yaw, (0, 0, 0)), (0, yaw, 0), slot=0)
            if i % 2: m.join(box(.07, .34, .03), turned((w * (i - 1.5) * .22, shaft * (.25 + .3 * (i // 2)), w * .478), yaw, (0, 0, 0)), (0, yaw, 0), slot=3)
    y = shaft + .6
    m.join(box(w * 1.06, .14, w * 1.06), (0, y - .1, 0), slot=1).join(box(w * 1.16, .12, w * 1.16), (0, y + .04, 0), slot=1)
    y, belfry = y + .16, height * .105
    m.join(box(w * .7, belfry, w * .7), (0, y, 0), slot=3)
    for yaw in range(0, 360, 90):
        for i in range(4):
            m.join(arch(w * .17, belfry * .92, w * .035, w * .1, 5), turned(((i - 1.5) * w * .235, y, w * .47), yaw, (0, 0, 0)), (0, yaw, 0), slot=1)
        for i in range(5): m.join(cylinder(w * .03, belfry * .8, 6), turned(((i - 2) * w * .235, y, w * .5), yaw, (0, 0, 0)), slot=1)
        m.join(box(w * 1.04, belfry * .14, w * .14), turned((0, y + belfry * .9, w * .46), yaw, (0, 0, 0)), (0, yaw, 0), slot=1)
    m.join(lathe([(.3, 0), (.24, .1), (.17, .35), (0, .42)], 16), (0, y + belfry * .4, w * .38), slot=4)
    y += belfry * 1.03
    m.join(box(w * 1.2, .14, w * 1.2), (0, y, 0), slot=1)
    attic = height * .085
    m.join(box(w * .92, attic, w * .92), (0, y + .14, 0), slot=0)
    for yaw in range(0, 360, 90):
        m.join(box(w * .5, attic * .66, .05), turned((0, y + .14 + attic * .16, w * .47), yaw, (0, 0, 0)), (0, yaw, 0), slot=1)
        for e in (-1, 1): m.join(box(w * .09, attic, .06), turned((e * w * .42, y + .14, w * .46), yaw, (0, 0, 0)), (0, yaw, 0), slot=1)
    y += .14 + attic
    m.join(box(w * 1.06, .14, w * 1.06), (0, y, 0), slot=1)
    top = height * .97
    rows = [[(x * lerp(w * .48, .05, t), lerp(y + .14, top, t), z * lerp(w * .48, .05, t)) for x, z in ((1, 1), (-1, 1), (-1, -1), (1, -1))] for t in (i / 10 for i in range(11))]
    m.grid(rows, True, 2, False, flip=True)
    for x, z in ((1, 1), (-1, 1), (-1, -1), (1, -1)): m.join(bar((x * w * .48, y + .14, z * w * .48), (x * .05, top, z * .05), .06), slot=2)
    m.join(lathe([(0, 0), (.09, .04), (.1, .1), (.04, .2), (.09, .34), (.06, .52), (.05, .6), (.06, .66), (0, .74)], 12, crease=180), (0, top, 0), slot=4)
    for e in (-1, 1): m.join(out(prism([(0, 0), (.22, .16), (.26, .42), (.08, .2)], .03)) if e > 0 else out(prism([(0, 0), (-.08, .2), (-.26, .42), (-.22, .16)], .03)), (0, top + .28, -.02), slot=4)
    return m


def quay(s, stock, name, x0, x1, z0, z1, top, side, materials, edge=0.42):
    """A stone quay between x0 and x1 with its water edge at x0 when side is 1, or at x1 when it is -1.
    Materials: edge stone, damp wall, then 3 paving tones."""
    rng, m = random.Random(len(name)), Mesh()
    x = x0 if side > 0 else x1
    z = z0
    while z < z1 - .01:
        d = rng.uniform(.9, 1.5)
        if z1 - z - d < .5: d = z1 - z
        m.join(box(edge, .2, d - .014), (x + side * (edge / 2 - .05), top - .2 + rng.uniform(-.006, .006), z + d / 2), slot=0)
        z += d
    rows = max(1, round((top + .5) / .3))
    for r in range(rows):
        z = z0
        while z < z1 - .01:
            d = min(rng.uniform(.5, .95), z1 - z)
            y = top - .2 - (r + 1) * .3
            m.join(box(.3, .285, d - .015), (x + side * (.17 + rng.uniform(0, .02)), y, z + d / 2), slot=1 if y < .28 else 0)
            z += d
    s.mesh(name, m, materials[:2])
    round_edges(s, name, .016, 1)
    wide = x1 - x0 - edge + .05
    key = f"Paving{round(wide * 100)}"
    if key not in stock.kinds: stock.add(key, lambda: slabs(wide, 4.0, .42, .012, .1, 5), materials[2:5], .008)
    n = max(1, ceil((z1 - z0) / 4))
    for i in range(n):
        stock.put(key, ((x + side * (edge - .05 + wide / 2)), top - .012, z0 + 2 + i * 4 - max(0, n * 4 - (z1 - z0)) * (i == n - 1)), 180 * (i % 2))


def venice_materials(s):
    s.material("OldBrick", (.36, .13, .075), .9, surfacePattern="brick", patternScale=4.2)
    s.material("DampStone", (.13, .14, .10), .45)
    s.material("DarkGlass", (.02, .03, .035), .06)
    s.material("WindowLead", (.10, .055, .03), .55)
    s.material("DoorWood", (.10, .035, .018), .5)
    s.material("ShutterGreen", (.03, .10, .07), .6)
    s.material("ShutterBrown", (.13, .055, .03), .65)
    s.material("PavingA", (.27, .255, .235), .72)
    s.material("PavingB", (.21, .20, .19), .66)
    s.material("PavingC", (.33, .31, .28), .78)
    s.material("RoofA", (.42, .15, .075), .82)
    s.material("RoofB", (.32, .11, .06), .85)
    s.material("RoofC", (.48, .21, .11), .8)
    s.material("PaintRed", (.42, .025, .025), .45)
    s.material("PaintWhite", (.72, .69, .62), .5)
    s.material("PaintBlue", (.03, .08, .24), .45)
    s.material("PileWood", (.12, .075, .045), .85, surfacePattern="woodGrain", patternScale=3)
    s.material("GeraniumLeaf", (.07, .2, .04), .6, doubleSided=True)
    s.material("GeraniumRed", (.62, .02, .03), .5, doubleSided=True)
    s.material("Steel", (.55, .57, .6), .22, 1.0)


def venice_stock(s, stone, glow, iron, lacquer="GondolaLacquer", brass="PolishedBrass", velvet="CrimsonVelvet"):
    stock = Stock(s)
    dark, lead = "DarkGlass", "WindowLead"
    stock.add("GothicDark", gothic_window, [stone, dark, lead])
    stock.variant("GothicLit", "GothicDark", [stone, glow, lead])
    stock.add("LoggiaLit", lambda: loggia(4, 1.0, 2.5), [stone, glow, lead])
    stock.variant("LoggiaDark", "LoggiaLit", [stone, dark, lead])
    stock.add("SquareDark", square_window, [stone, dark, lead])
    stock.variant("SquareLit", "SquareDark", [stone, glow, lead])
    stock.add("ShuttersGreen", lambda: shutters(.85, 1.35), "ShutterGreen")
    stock.variant("ShuttersBrown", "ShuttersGreen", "ShutterBrown")
    stock.add("BalconyWide", lambda: balcony(4.5, .6), stone)
    stock.add("BalconySmall", lambda: balcony(1.5, .5), stone)
    stock.add("DoorArch", water_door, [stone, "DoorWood", iron])
    stock.add("Eaves", eave_tiles, ["RoofA", "RoofB", "RoofC"])
    stock.add("ChimneyPot", chimney, ["PavingC", stone])
    stock.add("PalinaRed", palina, ["PaintRed", "PaintWhite", brass])
    stock.variant("PalinaBlue", "PalinaRed", ["PaintBlue", "PaintWhite", brass])
    stock.add("Bricola", bricola, ["PileWood", iron, "DampStone"])
    stock.add("WindowBox", window_box, ["RoofA", "GeraniumLeaf", "GeraniumRed"])
    stock.add("WallLantern", wall_lantern, [iron, glow])
    return stock


def window_box(width=1.0, seed=2):
    """A clay trough of geraniums. Slots: 0 clay, 1 leaves, 2 flowers."""
    rng, m = random.Random(seed), Mesh()
    m.join(box(width, .17, .2, .02, 1), (0, 0, .1), slot=0)
    for _ in range(190):
        p = (rng.uniform(-.5, .5) * width, .16 + abs(rng.gauss(0, .09)), .1 + rng.gauss(0, .07))
        a, tilt, r = rng.uniform(0, tau), rng.uniform(-.7, .7), rng.uniform(.025, .045)
        m.face([m.point(add(p, (r * cos(a + k * tau / 5), r * tilt * sin(k * tau / 5), r * sin(a + k * tau / 5)))) for k in range(5)][::-1], 1, True)
    for _ in range(26):
        c = (rng.uniform(-.5, .5) * width, rng.uniform(.26, .42), .12 + rng.gauss(0, .07))
        m.join(sphere(rng.uniform(.022, .04), 6, 4), c, slot=2)
    return m


def wall_lantern():
    """A lantern on a scrolled bracket, standing out from a wall at Z = 0. Slots: 0 iron, 1 lit glass."""
    m = Mesh()
    m.join(box(.1, .5, .02), (0, -.1, .01)).join(tube([(0, .32, 0), (0, .38, .25), (0, .34, .5)], .014, 6))
    m.join(tube([(0, 0, .01), (0, .06, .2), (0, .22, .34), (0, .3, .28), (0, .24, .2)], .01, 5))
    return m.join(lantern(.45), (0, -.24, .5))


def palazzo(s, stock, name, wall, stone, width, height, at, yaw, floors, base=.8, seed=1, depth=4.0, roof=True, chimneys=()):
    """A canal front made of a shell and shared parts. floors is a list of (height, [(x, part), ...]).
    A part may name several kinds joined by "+". Its corner is at `at` and its front faces `yaw`."""
    lines = [y - .45 for y, _ in floors[1:]]
    half = {"DoorArch": .78, "GothicDark": .56, "GothicLit": .56}
    gaps = [(x - half[p.split("+")[0]], x + half[p.split("+")[0]]) for y, items in floors if y < base for x, p in items if p.split("+")[0] in half]
    s.mesh(name, shell(width, height, depth, base, lines, seed, gaps=gaps), [wall, stone, "OldBrick", "DampStone"], at, (0, yaw, 0))
    s.mesh(name + "Cornice", cornice(width), stone, turned((0, height, 0), yaw, at), (0, yaw, 0))
    for y, items in floors:
        for x, parts in items:
            for part in parts.split("+"):
                lift = -.16 if part.startswith("Balcony") else 0
                out_ = .24 if part == "WindowBox" else 0
                stock.put(part, turned((x, y + lift, out_), yaw, at), yaw)
    if roof:
        n = max(1, round(width / 2))
        for i in range(n):
            stock.put("Eaves", turned((-width / 2 + (i + .5) * width / n, height + .78, -.55), yaw, at), yaw, (width / n / 2, 1, 1), 16)
        s.mesh(name + "Roof", prism([(.0, 0), (0, .3), (-depth / 2, .3 + depth * .14), (-depth, .3), (-depth, 0)][::-1], width - .05), "RoofB", turned((0, height + .42, -.5), yaw, at), (0, yaw - 90, 0))
    for x, z in chimneys: stock.put("ChimneyPot", turned((x, height + .8, z), yaw, at), yaw)


def lit_lamp(s, stock, key, at, yaw, offset, color=(1.0, .62, .24), power=20.0, reach=12.0):
    """A lamp with a light just outside its glass. `offset` is the lantern's place on the lamp."""
    name = stock.put(key, at, yaw)
    p = turned(offset, yaw, at)
    s.tool("object_add_light", name=name + "Light", kind="point", position=list(p), color=list(color), intensity=power, range=reach, castsShadows=True)


# ---- Lighthouses, cottages and shore life --------------------------------
def lighthouse(height=9.6, low=1.38, high=0.84, stripes=5, doorway=True, far=False):
    """`far` makes a light version for the distance. Slots: 0 white, 1 red, 2 iron, 3 lantern glass, 4 beacon, 5 dark window, 6 stone, 7 door."""
    m, shaft, k_ = Mesh(), height * .76, 2 if far else 1
    def r(y): return high + (low - high) * (1 - y / shaft) ** 1.35
    m.join(lathe([(0, 0), (low * 1.2, 0), (low * 1.2, .22), (low * 1.12, .28), (low * 1.12, .5), (low * 1.03, .56), (0, .56)], 64 // k_, crease=30), slot=6)
    for k in range(stripes):
        a, b = lerp(.5, shaft, k / stripes), lerp(.5, shaft, (k + 1) / stripes)
        m.join(lathe([(r(lerp(a, b, i / 4)), lerp(a, b, i / 4)) for i in range(5)], 48 // k_), slot=k % 2)
    for k, (y, yaw) in enumerate(((shaft * .3, 28), (shaft * .52, 28), (shaft * .74, 28), (shaft * .42, -62), (shaft * .66, -62))):
        w = Mesh().join(box(.42, .1, .2), (0, -.1, 0), slot=6)
        q = [(.17, 0), *[(.17 * cos(pi * i / 8), .42 + .17 * sin(pi * i / 8)) for i in range(9)], (-.17, 0)]
        o = [(.25, -.02), *[(.25 * cos(pi * i / 8), .42 + .25 * sin(pi * i / 8)) for i in range(9)], (-.25, -.02)]
        w.join(prism(o, .16, hole=q), slot=6).join(prism(q, .1), slot=5).join(box(.02, .55, .13), slot=0).join(box(.34, .02, .13), (0, .28, 0), slot=0)
        m.join(w, turned((0, y, r(y) - .01), yaw, (0, 0, 0)), (0, yaw, 0))
    if doorway: m.join(water_door(.72, 1.55).set(), turned((0, .28, r(.3) + .02), 28, (0, 0, 0)), (0, 28, 0))
    if doorway:
        n = len(water_door(.72, 1.55).faces)
        m.slots[-n:] = [(6, 7, 2)[k] for k in m.slots[-n:]]
        for i in range(2): m.join(box(1.0 + i * .3, .15, .3 + i * .3), turned((0, .14 - i * .14, low * 1.2 + .12 + i * .1), 28, (0, 0, 0)), (0, 28, 0), slot=6)
    g = high * 1.62
    m.join(lathe([(high, shaft - .02), (high * 1.06, shaft + .02), (high * 1.1, shaft + .1), (high * 1.32, shaft + .3), (g, shaft + .36), (g, shaft + .46), (0, shaft + .46)], 64 // k_), slot=1)
    for p, yaw in around(16, high * 1.12): m.join(prism([(0, 0), (.3, .22), (.3, .3), (0, .3)], .07), add(p, (0, shaft + .04, 0)), (0, yaw - 90, 0), slot=0)
    y = shaft + .46
    for p, _ in around(24 // k_, g - .06): m.join(cylinder(.013, .72, 5), add(p, (0, y, 0)), slot=2)
    for h, thick in ((.36, .012), (.72, .022)): m.join(torus(g - .06, thick, 40 // k_, 5), (0, y + h, 0), slot=2)
    room, tall = high * .82, height * .125
    m.join(lathe([(0, y), (room * 1.06, y), (room * 1.06, y + .26), (0, y + .26)], 48 // k_), slot=1)
    y0, y1, n = y + .26, y + .26 + tall, 12 // k_
    m.join(lathe([(room * .97, y0), (room * .97, y1)], 48 // k_), slot=3)
    ring = [(room * cos(tau * i / n), room * sin(tau * i / n)) for i in range(n)]
    for i in range(n):
        (x, z), (u, w) = ring[i], ring[(i + 1) % n]
        for a, b in (((x, y0, z), (u, (y0 + y1) / 2, w)), ((u, y0, w), (x, (y0 + y1) / 2, z)), ((x, (y0 + y1) / 2, z), (u, y1, w)), ((u, (y0 + y1) / 2, w), (x, y1, z))):
            m.join(bar(a, b, .022), slot=2)
    for h in (y0, (y0 + y1) / 2, y1): m.join(torus(room, .02, 30 // k_, 5), (0, h, 0), slot=2)
    lens = [(.0, y0 + .05)]
    for i in range(12):
        t = i / 11
        size = room * (.3 + .2 * sin(pi * t))
        lens += [(size, y0 + .1 + (tall - .2) * t), (size * .88, y0 + .1 + (tall - .2) * (t + .035))]
    m.join(lathe(lens + [(0, y1 - .06)], 28 // k_, crease=20), slot=4)
    top = y1
    m.join(lathe([(0, top), (room * 1.34, top), (room * 1.36, top + .06), (room * 1.12, top + .14), (room * .98, top + .3), (room * .7, top + .56), (room * .36, top + .74), (room * .2, top + .8), (room * .2, top + .94), (.05, top + 1.0), (0, top + 1.0)], 48 // k_, crease=40), slot=1)
    for p, yaw in around(12, room * 1.0): m.join(bar(add(p, (0, top + .28, 0)), (p[0] * .37, top + .75, p[2] * .37), .025), slot=2)
    m.join(sphere(.09, 20, 12), (0, top + 1.08, 0), slot=2).join(tube([(0, top + 1.1, 0), (0, top + 1.7, 0)], .012, 6), slot=2)
    m.join(bar((-.28, top + 1.45, 0), (.24, top + 1.45, 0), .014), slot=2).join(prism([(.2, -.06), (.34, 0), (.2, .06)], .014), (0, top + 1.45, 0), slot=2).join(prism([(-.36, -.08), (-.2, -.05), (-.2, .05), (-.36, .08)], .014), (0, top + 1.45, 0), slot=2)
    m.beacon = (0, (y0 + y1) / 2, 0)
    return m


def slates(width, slope, courses=11, columns=16, seed=1, thick=.018):
    """Lapped roof slates down from the origin toward +Z. Slots: 3 tones."""
    rng, m, w, l = random.Random(seed), Mesh(), width / columns, slope / courses
    for c in range(courses):
        for k in range(columns + c % 2):
            x = -width / 2 + (k + .5 - (c % 2) * .5) * w
            a, b = max(-width / 2, x - w / 2), min(width / 2, x + w / 2)
            m.join(box(b - a - .008, thick, l * 1.35), ((a + b) / 2, .012 + rng.uniform(0, .004), (c + .62) * l), (3.5 + rng.uniform(-.4, .4), 0, 0), slot=rng.randrange(3))
    return m


def cottage(s, stock, name, at, yaw, materials, width=2.6, depth=2.0, wall=1.7, pitch=42.0):
    """A small whitewashed house with a slate roof. materials: wall, trim stone, 3 slates, door, glow, lead, iron, chimney pots.
    The front faces +Z before it is turned."""
    plaster, trim, a, b, c, wood, glow, lead, iron, pots = materials
    rise = depth / 2 * sin(pitch * pi / 180) / cos(pitch * pi / 180)
    m = Mesh().join(box(width, wall, depth), slot=0)
    for e in (-1, 1): m.join(prism([(-depth / 2, 0), (depth / 2, 0), (0, rise)], .16), (e * (width / 2 - .08), wall, 0), (0, 90, 0), slot=0)
    m.join(box(width + .08, .22, depth + .08), slot=1)
    n = int((wall - .25) / .26)
    for i in range(n):
        for e in (-1, 1):
            for f in (-1, 1): m.join(box(.34 if i % 2 else .2, .235, .2 if i % 2 else .34), (e * (width / 2 - (.15 if i % 2 else .08)), .24 + i * .26, f * (depth / 2 - (.08 if i % 2 else .15))), slot=1)
    m.join(box(.5, rise + .75, .42), (-width / 2 + .3, wall - .05, 0), slot=0).join(box(.6, .1, .52), (-width / 2 + .3, wall + rise + .66, 0), slot=1)
    for e in (-.11, .11): m.join(lathe([(.07, 0), (.085, .22), (.1, .24), (.1, .28), (.06, .28), (.06, .1)], 14), (-width / 2 + .3 + e, wall + rise + .76, 0), slot=2)
    rounded_blocks(s, name, m, [plaster, trim, pots], at, (0, yaw, 0), .018, 1)
    slope = depth / 2 / cos(pitch * pi / 180) + .16
    s.mesh(name + "Roof", slates(width + .3, slope, 12, 17), [a, b, c], turned((0, wall + rise + .03, 0), yaw, at), (pitch, yaw, 0))
    # Turning about X then Y puts the back slope the other way round.
    s.instance(name + "Roof", name + "RoofBack", turned((0, wall + rise + .03, 0), yaw, at), (pitch, yaw + 180, 0))
    ridge = Mesh()
    for i in range(9): ridge.join(lathe([(.09, 0), (.1, .38)], 10, sweep=180), (-width / 2 - .15 + i * (width + .3) / 9, wall + rise - .01, 0), (0, 0, -90))
    ridge.join(box(width + .3, .05, .1), (0, wall + rise - .02, 0))
    s.mesh(name + "Ridge", ridge, trim, at, (0, yaw, 0))
    key = name + "Window"
    stock.add(key, lambda: square_window(.5, .72), [trim, glow, lead])
    for x in (-width * .3, width * .3): stock.put(key, turned((x, .72, depth / 2), yaw, at), yaw)
    stock.put(key, turned((width / 2, .72, 0), yaw, at), yaw + 90)
    s.mesh(name + "Door", water_door(.6, 1.4), [trim, wood, iron], turned((0, .05, depth / 2), yaw, at), (0, yaw, 0))
    s.mesh(name + "Step", box(1.0, .12, .5, .02), trim, turned((0, 0, depth / 2 + .28), yaw, at), (0, yaw, 0))


def gull(span=0.9, lift=0.35):
    """A gliding gull, beak toward +Z. Slots: 0 white, 1 grey, 2 yellow. Needs double-sided materials."""
    k, m = span / .9, Mesh()
    m.join(lathe([(0, -.2), (.018, -.18), (.045, -.06), (.05, .04), (.035, .12), (.035, .17), (.025, .2), (0, .215)], 12, crease=180), (0, 0, 0), (90, 0, 0), slot=0)
    m.join(lathe([(.012, 0), (0, .05)], 6), (0, 0, .205), (95, 0, 0), slot=2)
    for e in (-1, 1):
        rows = []
        for i in range(8):
            t = i / 7
            x, y = .45 * t, .14 * lift / .35 * sin(pi * min(1, t * .95) * .75) + .02
            chord = lerp(.13, .02, t ** 1.4)
            back = -.06 - .13 * max(0, t - .45)
            rows.append([(e * x, y, back + chord), (e * x, y + .012, back + chord * .5), (e * x, y, back)])
        w = sheet(rows, 1)
        w.slots = [1 if i // 2 < 5 else 0 for i in range(len(w.faces))]
        m.join(w)
    m.join(sheet([[(-.02, 0, -.15), (.02, 0, -.15)], [(-.06, 0, -.27), (.06, 0, -.27)]], 0))
    return Mesh().join(m, scale=k)


def froth(spots, water, seed=1):
    """Broken white water made of many small flat bubbles. spots are (x, z, radius, bubbles, stretch, turn in degrees)
    and `water` is the height function of sea()."""
    rng, m = random.Random(seed), Mesh()
    for x0, z0, radius, count, stretch, turn_ in spots:
        c, s = cos(turn_ * pi / 180), sin(turn_ * pi / 180)
        for _ in range(count):
            a, d = rng.uniform(0, tau), radius * rng.random() ** .75
            u, v = d * cos(a) * stretch, d * sin(a)
            x, z = x0 + u * c - v * s, z0 + u * s + v * c
            if noise(x * 2.6, z * 2.6, 0, seed) < -.12 + .5 * (d / radius - .5): continue
            r = .014 + .06 * rng.random() ** 2.4
            n = 7 if r > .045 else 5
            y, tilt, a0 = water(x, z) + .035 + rng.uniform(0, .02), rng.uniform(-.25, .25), rng.uniform(0, tau)
            m.face([m.point((x + r * 1.5 * rng.uniform(.8, 1.15) * cos(a0 - k * tau / n), y + r * tilt * cos(k * tau / n), z + r * rng.uniform(.8, 1.15) * sin(a0 - k * tau / n))) for k in range(n)], 0, True)
    return m


def shore_froth(foot, step=5, radius=.6, count=70, push=.25, seed=1):
    """Spots for froth() along a rock's waterline."""
    rng, n, out_ = random.Random(seed), len(foot), []
    cx, cz = sum(p[0] for p in foot) / n, sum(p[2] for p in foot) / n
    for i in range(0, n, step):
        x, z = foot[i][0], foot[i][2]
        d = hypot(x - cx, z - cz) or 1
        k = rng.uniform(.5, 1.4)
        out_.append((x + (x - cx) / d * push, z + (z - cz) / d * push, radius * k, round(count * k), 1.7, atan2(z - cz, x - cx) * 180 / pi + 90))
    return out_


def basalt_column(seed=1, height=6.0, r=.45):
    """A six-sided basalt column with its top at Y = 0, split into drums. Slots: 0 rock, 1 paler top."""
    rng, m, y = random.Random(seed), Mesh(), 0.0
    corners = [(r * rng.uniform(.93, 1.03) * cos(tau * i / 6), r * rng.uniform(.93, 1.03) * sin(tau * i / 6)) for i in range(6)]
    while y > -height:
        h = rng.uniform(.5, 1.25)
        dx, dz, k = rng.uniform(-.012, .012), rng.uniform(-.012, .012), rng.uniform(.975, 1.0)
        low, top = ([m.point((x * k + dx, yy + (rng.uniform(-.05, .05) if y == 0 and yy == 0 else 0), z * k + dz)) for x, z in corners] for yy in (y - h + .012, y))
        for i in range(6):
            j = (i + 1) % 6
            m.face((low[j], low[i], top[i], top[j]), 0)
        m.face(top[::-1], 1 if y == 0 else 0)
        m.face(low, 0)
        y -= h
    return m


def basalt(s, name, materials, at, radius, height, flat=.6, seed=1, squash=.86, r=.45, wild=.5, ragged=.25, kinds=4):
    """A headland of basalt columns that steps down to the sea. Returns its outline at the waterline."""
    rng = random.Random(seed)
    stock = Stock(s)
    for k in range(kinds): stock.add(f"{name}Column{k}", lambda k=k: basalt_column(seed * 7 + k, height + 2.2, r), materials, .025)
    def edge(a): return radius * (1 + ragged * (noise(cos(a) * 1.7 + seed, sin(a) * 1.7, 0, seed) + .5 * noise(cos(a) * 4 + seed, sin(a) * 4, 0, seed + 1)))
    n = ceil(radius * 1.6 / r)
    for i in range(-n, n + 1):
        for j in range(-n, n + 1):
            x, z = r * 1.5 * i, r * 1.732 * (j + .5 * (i % 2))
            d, a = hypot(x, z / squash), atan2(z / squash, x)
            f = d / edge(a)
            if f > 1.06 or (f > .97 and rng.random() < .5): continue
            drop = clamp((f - flat) / (1 - flat))
            y = height * (1 - drop ** 1.5 * .97) + (rng.uniform(-wild, wild) * height * .28 * min(1, drop * 3) if f > flat else rng.uniform(-.1, -.03))
            y = min(height + (.05 if f > flat else -.02), max(-.25, y))
            stock.put(f"{name}Column{rng.randrange(kinds)}", (at[0] + x, at[1] + y, at[2] + z), 60 * rng.randrange(6), 1, rng.uniform(-.8, .8))
    return [(at[0] + edge(a) * .99 * cos(a), 0, at[2] + edge(a) * .99 * sin(a) * squash) for a in (tau * i / 96 for i in range(96))]


def windswept(height=2.6, reach=1.9, seed=1, needles=1300):
    """A pine bent by the wind toward +X, with flat pads of needles. Slots: 0 bark, 1 needles."""
    rng, m, tips = random.Random(seed), Mesh(), []
    trunk = [(reach * .55 * (i / 10) ** 1.7 + .05 * sin(i * 1.3), height * .92 * (i / 10) ** .85, .06 * sin(i * .9)) for i in range(11)]
    m.join(tube(trunk, [height * .038 * (1 - .75 * i / 10) + .006 for i in range(11)], 9, caps=False))
    for k in range(11):
        p = trunk[4 + k * 6 // 11]
        a, long = rng.uniform(-1.9, 1.9) if k % 4 else rng.uniform(2.2, 4.0), reach * rng.uniform(.3, .62) * (1 if k % 4 else .55)
        path = [add(p, (long * f * cos(a), long * (.38 * f - .12 * f * f), long * f * sin(a) * .8)) for f in (0, .3, .6, 1)]
        m.join(tube(path, [.026, .02, .014, .006], 5, caps=False))
        tips += [(path[2], .75), (path[3], 1.0), (mix(path[1], path[2], .5), .5)]
    tips.append((trunk[-1], 1.0))
    for _ in range(needles):
        c, size = rng.choice(tips)
        a, r = rng.uniform(0, tau), reach * .2 * size * sqrt(rng.random())
        p = add(c, (r * cos(a), .03 + .14 * height / 2.6 * rng.random() * (1 - r / reach * 2), r * sin(a)))
        d = unit((cos(a) * .8 + .5, rng.uniform(.2, 1.3), sin(a) * .8))
        u, _v = frame(d)
        s_ = .13 * rng.uniform(.7, 1.3)
        side = mul(u, s_ * .16)
        m.face([m.point(q) for q in (p, add(add(p, mul(d, s_ * .5)), side), add(p, mul(d, s_)), sub(add(p, mul(d, s_ * .5)), side))], 1, True)
    return m


def pier(length=8.0, width=2.6, top=0.72, bays=4, seed=1, rail=False):
    """A timber jetty along Z with its deck at `top`. Slots: 0 and 1 planks, 2 piles, 3 wet timber, 4 iron, 5 rope."""
    rng, m = random.Random(seed), Mesh()
    n = round(length / .17)
    for i in range(n):
        m.join(box(width * rng.uniform(.985, 1.015), .05, length / n - .012), (rng.uniform(-.02, .02), top - .05 + rng.uniform(-.004, .003), -length / 2 + (i + .5) * length / n), (0, rng.uniform(-.4, .4), 0), slot=rng.randrange(2))
    for x in (-.36, 0, .36): m.join(box(.12, .16, length - .1), (x * width, top - .21, 0), slot=2)
    for i in range(bays + 1):
        z = -length / 2 + .2 + (length - .4) * i / bays
        m.join(box(width + .2, .14, .13), (0, top - .34, z), slot=2)
        for e in (-1, 1):
            x, h = e * (width / 2 + .06), top + rng.uniform(.28, .42)
            m.join(lathe([(0, -1.2), (.125, -1.2), (.12, .16 + rng.uniform(-.04, .05))], 14), (x, 0, z), slot=3)
            m.join(lathe([(.12, .1), (.118, h - .02), (.1, h), (0, h + .012)], 14), (x, 0, z), slot=2)
            m.join(torus(.125, .014, 16, 5), (x, top + .1, z), slot=4)
            if rail:
                m.join(lathe([(.075, top + .2), (.07, top + 1.0), (.085, top + 1.02), (.085, top + 1.06), (.03, top + 1.12), (0, top + 1.12)], 12), (x, 0, z), slot=2)
        if rail and i < bays:
            z2 = -length / 2 + .2 + (length - .4) * (i + 1) / bays
            for e in (-1, 1):
                x = e * (width / 2 + .06)
                for y in (top + .55, top + .92):
                    m.join(tube([(x, y - .5 * (length / bays) * .16 * t * (1 - t) * 4 * .4, lerp(z, z2, t)) for t in (k / 8 for k in range(9))], .017, 6, caps=False), slot=5)
    return m


def heeled(m, degrees):
    """Lean a boat about its long axis."""
    return m.bend(lambda x, y, z: rotate((x, y, z), (0, 0, degrees)))


def trim(m, size, slot=0):
    """Leave out faces of one slot that are thinner than `size`: twigs that the leaves hide."""
    keep = [i for i, f in enumerate(m.faces) if m.slots[i] != slot or min(length(sub(m.points[a], m.points[b])) for a, b in zip(f, f[1:] + f[:1])) >= size]
    m.faces, m.slots, m.smooth = ([values[i] for i in keep] for values in (m.faces, m.slots, m.smooth))
    return m
