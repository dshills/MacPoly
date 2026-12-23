"""Shared parts for the landmark scenes: lattice girders, crystals, sky islands, street lamps and small trim."""
import random
import kit
from kit import *


# ---- Small helpers -------------------------------------------------------
def strut(m, a, b, w, slot=0, deep=None):
    """An open square bar from a to b, w wide."""
    u, v = frame(sub(b, a))
    d = deep or w
    ends = [[m.point(add(p, add(mul(u, x * w / 2), mul(v, y * d / 2)))) for x, y in ((1, 1), (-1, 1), (-1, -1), (1, -1))] for p in (a, b)]
    for k in range(4):
        j = (k + 1) % 4
        m.face((ends[0][k], ends[0][j], ends[1][j], ends[1][k]), slot)


def truss(m, a, b, across, width, bays, w, slot=0):
    """A flat lattice girder: two chords with a zigzag between them. `across` points from chord to chord."""
    side = mul(unit(across), width / 2)
    strut(m, add(a, side), add(b, side), w, slot)
    strut(m, sub(a, side), sub(b, side), w, slot)
    for i in range(bays):
        s = 1 if i % 2 else -1
        strut(m, add(mix(a, b, i / bays), mul(side, s)), add(mix(a, b, (i + 1) / bays), mul(side, -s)), w * .7, slot)


def bead(p, r, slot, m):
    """An eight-sided light bulb."""
    c = [m.point(add(p, d)) for d in ((r, 0, 0), (0, 0, -r), (-r, 0, 0), (0, 0, r), (0, r, 0), (0, -r, 0))]
    for k in range(4):
        j = (k + 1) % 4
        m.face((c[k], c[j], c[4]), slot, True)
        m.face((c[j], c[k], c[5]), slot, True)


def curve(points, steps=8):
    """A smooth line through 2D or 3D points."""
    out = []
    for i in range(len(points) - 1):
        p = [points[max(0, min(len(points) - 1, i + k))] for k in (-1, 0, 1, 2)]
        for s in range(steps):
            t = s / steps
            out.append(tuple(.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t ** 3) for a, b, c, d in zip(*p)))
    return out + [tuple(points[-1])]


def quad(m, corners, slot=0, smooth=False):
    m.face([m.point(p) for p in corners], slot, smooth)


def lofted(m, sections, slot=0, smooth=True, caps=True):
    """Join closed outlines of equal size. Outlines run counterclockwise seen against the direction of travel."""
    ids = m.grid(sections, True, slot, smooth)
    if caps:
        m.face(ids[0][::-1], slot)
        m.face(ids[-1], slot)


def ring_text(m, letters, radius, size, depth, z, slot, weight=.16):
    """Roman numerals around a clock face in the XY plane, upright from the centre."""
    for hour, word in enumerate(letters):
        a = tau * (hour + 1) / 12
        out, right = (sin(a), cos(a), 0), (cos(a), -sin(a), 0)
        widths = {"I": .34, "V": .72, "X": .74}
        total = sum(widths[c] for c in word)
        x = -total / 2
        for c in word:
            mid = x + widths[c] / 2
            x += widths[c]
            w = widths[c] * .34
            strokes = {"I": (((0, -.5), (0, .5)),), "V": (((-w, .5), (0, -.5)), ((w, .5), (0, -.5))), "X": (((-w, .5), (w, -.5)), ((w, .5), (-w, -.5)))}[c]
            for i, (p, q) in enumerate(strokes):
                ends = [add(add(mul(out, radius + size * v), mul(right, size * (mid + u))), (0, 0, z)) for u, v in (p, q)]
                bar(m, *ends, size * weight * (.6 if i else 1), depth, slot)


def bar(m, a, b, w, d, slot=0, taper=1.0):
    """A closed flat bar in the XY plane, d thick toward +Z."""
    t = unit(sub(b, a))
    s = (-t[1], t[0], 0)
    e = [(add(a, mul(s, w / 2))), sub(a, mul(s, w / 2)), sub(b, mul(s, w / 2 * taper)), add(b, mul(s, w / 2 * taper))]
    front = [m.point((p[0], p[1], p[2] + d)) for p in e]
    back = [m.point(p) for p in e]
    m.face(front, slot)
    for i in range(4):
        j = (i + 1) % 4
        m.face((front[j], front[i], back[i], back[j]), slot)


# ---- Eiffel Tower --------------------------------------------------------
_HALF = ((0, 62.5), (57, 34.5), (115, 19.0), (196, 9.0), (276, 5.0))
_LEG = ((0, 25.0), (57, 15.5), (115, 10.5), (186, 9.9), (276, 9.9))


def _on(table, y):
    for (y0, a), (y1, b) in zip(table, table[1:]):
        if y <= y1:
            return a * (b / a) ** ((y - y0) / (y1 - y0))
    return table[-1][1]


def tower_quarter():
    """One leg and one face of the Eiffel Tower in metres. Four of them, turned about Y, make the tower.
    Slots: 0 iron, 1 gilt trim, 2 lights, 3 masonry."""
    m = Mesh()
    def o(y): return _on(_HALF, y)
    def i(y): return max(0.0, o(y) - _on(_LEG, y))
    def leg(levels, wide, chord):
        for y0, y1 in zip(levels, levels[1:]):
            corner = lambda y: ((o(y), y, o(y)), (i(y), y, o(y)), (i(y), y, i(y)), (o(y), y, i(y)))
            low, high = corner(y0), corner(y1)
            for k in range(4):
                j = (k + 1) % 4
                strut(m, low[k], high[k], chord)
                n = cross(sub(low[j], low[k]), sub(high[k], low[k]))
                for a, b in ((low[k], high[j]), (low[j], high[k])):
                    if k in (0, 3): truss(m, a, b, cross(n, sub(b, a)), wide, 7, chord * .42)
                    else: strut(m, a, b, chord * .6)
                if k in (0, 3): truss(m, high[k], high[j], (0, 1, 0), wide, 6, chord * .42)
                else: strut(m, high[k], high[j], chord * .7)
                for t in (.25, .5, .75):
                    bead(add(mix(low[k], high[k], t), mul(unit(n), -.6)), .42, 2, m)
    leg((4, 18, 31, 43, 54), 1.7, 1.25)
    leg((63, 77, 90, 102, 112), 1.25, .95)
    levels, y = [121.0], 121.0
    while y < 268:
        y += max(5.6, o(y) * .9)
        levels.append(min(y, 272.0))
    for y0, y1 in zip(levels, levels[1:]):
        a, b, c, d = o(y0), o(y1), i(y0), i(y1)
        strut(m, (a, y0, a), (b, y1, b), 1.0)
        if c > .4:
            for s in (-1, 1): strut(m, (s * c, y0, a), (s * d, y1, b), .7)
            for s in (-1, 1):
                strut(m, (s * a, y0, a), (s * d, y1, b), .5)
                strut(m, (s * c, y0, a), (s * b, y1, b), .5)
        strut(m, (-a, y0, a), (b, y1, b), .55)
        strut(m, (a, y0, a), (-b, y1, b), .55)
        strut(m, (-b, y1, b), (b, y1, b), .6)
        for t in (.3, .8):
            y = lerp(y0, y1, t)
            bead((o(y), y, o(y) + .5), .42, 2, m)
    # The great arch between the legs.
    rings = []
    for extra in (0, 1.6, 5.2):
        ring = []
        for k in range(41):
            a = pi * k / 40
            y = 12 + (37 + extra) * sin(a)
            ring.append(((36.5 + extra) * cos(a), y, o(max(0, y)) + .3))
        rings.append(ring)
    for ring, w in zip(rings, (1.1, .5, 1.0)):
        for a, b in zip(ring, ring[1:]):
            if a[1] > 13: strut(m, a, b, w)
    for k in range(1, 40):
        if rings[0][k][1] < 15: continue
        strut(m, rings[0][k], rings[1][k], .4, 1)
        strut(m, rings[1][k], rings[2][min(40, k + 1)], .4)
        strut(m, rings[1][min(40, k + 1)], rings[2][k], .4)
        if k % 2: bead(add(rings[2][k], (0, 0, .8)), .42, 2, m)
    # Two galleries.
    for y, half, hole, high in ((55, 37.5, 15, 6.5), (113, 21.5, 7, 5)):
        for lift, w, slot in ((0, 1.1, 0), (high * .55, .8, 1), (high, .5, 0)):
            strut(m, (-half, y + lift, half), (half, y + lift, half), w, slot)
        n = round(half)
        for k in range(n):
            x0, x1 = -half + 2 * half * k / n, -half + 2 * half * (k + 1) / n
            strut(m, (x0, y, half), (x0, y + high, half), .45)
            strut(m, (x0, y, half), ((x0 + x1) / 2, y + high * .5, half), .3, 1)
            strut(m, (x1, y, half), ((x0 + x1) / 2, y + high * .5, half), .3, 1)
            if k % 2: bead(((x0 + x1) / 2, y + high * .55, half + .7), .45, 2, m)
        for lift, flip in ((.3, True), (high * .5, False)):
            q = [(-half, y + lift, half), (half, y + lift, half), (hole, y + lift, hole), (-hole, y + lift, hole)]
            quad(m, q[::-1] if flip else q)
        g = half * .72
        quad(m, [(-g, y + high * .5, g), (g, y + high * .5, g), (g * .97, y + high * 1.5, g * .97), (-g * .97, y + high * 1.5, g * .97)], 0)
        for k in range(n):
            x = -g + 2 * g * (k + .5) / n
            m.join(box(g / n * 1.1, high * .55, .3), (x, y + high * .75, g), slot=2 if k % 3 else 1)
    # Masonry feet.
    for x, z in ((o(4), o(4)), (i(4), o(4)), (i(4), i(4)), (o(4), i(4))):
        m.join(box(7.5, 1.4, 7.5, .3, 1), (x, 0, z), slot=3)
        m.join(box(5.5, 2.9, 5.5, .5, 1), (x, 1.4, z), slot=3)
    return m


def tower_top():
    """The summit of the tower, from 270 m. Slots as tower_quarter."""
    m = Mesh()
    m.join(box(13, 1, 13, .2, 1), (0, 271, 0))
    m.join(box(18, 1.4, 18, .3, 1), (0, 273, 0), slot=1)
    m.join(box(13, 4.5, 13, .3, 1), (0, 274.4, 0))
    for turn in range(4):
        for k in range(6):
            m.join(box(1.5, 2.2, .3), rotate((-5 + 2 * k, 275.6, 6.5), (0, 90 * turn, 0)), (0, 90 * turn, 0), slot=2)
        for k in range(10):
            a, b = (rotate((-8.6 + 1.9 * k, y, 8.6), (0, 90 * turn, 0)) for y in (274.4, 277))
            strut(m, a, b, .25)
        strut(m, *(rotate((s * 8.6, 277, 8.6), (0, 90 * turn, 0)) for s in (-1, 1)), .3, 1)
    m.join(box(9, 3.4, 9, .4, 1), (0, 278.9, 0))
    m.join(box(10.5, .8, 10.5, .3, 1), (0, 282.3, 0), slot=1)
    for (x, _, z), turn in around(4, 4.2, pi / 4): m.join(tube([(x, 283, z), (x * .8, 288, z * .8), (x * .3, 292, z * .3)], .45, 6))
    m.join(lathe([(0, 283), (3.4, 283), (3.4, 287), (0, 287)], 24, 2))
    m.join(lathe([(0, 287), (4.2, 287), (4, 288.4), (2.9, 291), (1.2, 292.8), (1.1, 296), (0, 296)], 24, 1))
    m.join(lathe([(0, 296), (1.7, 296), (1.7, 299), (0, 299)], 16, 2))
    m.join(lathe([(0, 299), (1.2, 299), (.8, 303), (.6, 318), (.35, 319), (.3, 330), (0, 331)], 12))
    for y in (305, 309, 313): m.join(torus(1.5, .18, 20, 6), (0, y, 0))
    return m


def add_tower(s, name, height, at, turn, iron, trim, light, masonry):
    k, slots = height / 331, [iron, trim, light, masonry]
    s.mesh(name, tower_quarter(), slots, at, (0, turn, 0), k)
    for q in range(1, 4):
        s.instance(name, f"{name}_Side{q + 1}", at, (0, turn + 90 * q, 0), k)
    s.mesh(f"{name}_Summit", tower_top(), slots[:3], at, (0, turn, 0), k)


# ---- Crystals and islands ------------------------------------------------
def crystal(m, height, radius, at=(0, 0, 0), rot=(0, 0, 0), seed=1, sides=6):
    """A quartz point with flat facets. Slots: 0 and 1 for the sides, 2 for the point."""
    rng = random.Random(seed)
    c = Mesh()
    turn = rng.uniform(0, tau)
    reach = [radius * rng.uniform(.8, 1.12) for _ in range(sides)]
    def ring(scale, y, jitter):
        return [c.point((cos(turn - tau * k / sides) * reach[k] * scale, y + rng.uniform(-jitter, jitter), sin(turn - tau * k / sides) * reach[k] * scale)) for k in range(sides)]
    low, high = ring(.84, 0, 0), ring(1, height * .68, height * .05)
    edge = ring(.93, height * .72, height * .04)
    tip = c.point((radius * rng.uniform(-.22, .22), height, radius * rng.uniform(-.22, .22)))
    for k in range(sides):
        j = (k + 1) % sides
        c.face((low[j], low[k], high[k], high[j])[::-1], k % 2)
        c.face((high[j], high[k], edge[k], edge[j])[::-1], 2)
        c.face((edge[j], edge[k], tip)[::-1], 2 if k % 2 else 1)
    if dot(c.normal(c.faces[0]), sub(c.points[c.faces[0][0]], (0, 0, 0))) < 0:
        c.faces = [f[::-1] for f in c.faces]
    m.join(c, at, rot)


def cluster(count=11, height=1.0, spread=.5, seed=1):
    """Crystals that lean out from one middle point. Slots as crystal."""
    rng = random.Random(seed)
    m = Mesh()
    crystal(m, height, height * .17, seed=seed)
    for k in range(1, count):
        a, far = k * 2.4, spread * sqrt(k / count) * rng.uniform(.8, 1.15)
        h = height * (1 - .62 * far / spread) * rng.uniform(.6, 1.05)
        lean = 38 * far / spread * rng.uniform(.6, 1.2)
        crystal(m, h, h * rng.uniform(.13, .2), (cos(a) * far, -h * .06, sin(a) * far), (lean * sin(a), 0, -lean * cos(a)), seed + k)
    return m


def island(radius=2.0, depth=2.6, seed=1, roots=16, around_n=84, rows=34, lump=.12):
    """A torn-off piece of ground with a flat grassy top, ledges of rock below and hanging roots.
    The top is near Y = 0. Slots: 0 turf, 1 pale rock, 2 dark rock, 3 roots."""
    rng = random.Random(seed)
    m = Mesh()
    def rim(a): return radius * (1 + .26 * fbm(cos(a) * 1.3 + seed, sin(a) * 1.3, 0, 4, seed))
    def top(x, z): return lump * radius * (fbm(x / radius * 1.7, z / radius * 1.7, seed, 4, seed) + .2)
    angles = [-tau * k / around_n for k in range(around_n)]
    turf = [[(rim(a) * t * cos(a), top(rim(a) * t * cos(a), rim(a) * t * sin(a)) * (1 - t ** 6) - .05 * radius * t ** 8, rim(a) * t * sin(a)) for a in angles]
            for t in (1.03, 1.0, .96, .88, .76, .6, .42, .22, .002)]
    turf.insert(0, [(p[0] * .985, p[1] - .055 * radius * (1 + .8 * noise(p[0] * 9 / radius, p[2] * 9 / radius, 0, seed)), p[2] * .985) for p in turf[0]])
    m.grid(turf, True, 0, True)
    lean = (rng.uniform(-.2, .2) * radius, rng.uniform(-.2, .2) * radius)
    rock_rows = []
    for j in range(rows + 1):
        t = j / rows
        row = []
        for a in angles:
            c, d = cos(a), sin(a)
            deep = depth * (.62 + .55 * (.5 + .5 * fbm(c * 1.7, d * 1.7, seed + 4, 3, seed + 9)))
            layer = t * 8 + .7 * noise(c * 2, d * 2, t * 2, seed)
            ledge = 1 + .10 * (1 - (layer % 1.0)) ** .6 - .05
            shape = (1 - t) ** .8 * (1 - .28 * sin(pi * t)) + .03 * (1 - t)
            r = rim(a) * shape * ledge * (1 + .5 * (1 - .4 * t) * fbm(c * 2.6 + 3, d * 2.6, t * 3.4, 5, seed + 3))
            row.append((max(.004 * radius, r) * c + lean[0] * t * t, -deep * t - .05 * radius, max(.004 * radius, r) * d + lean[1] * t * t))
        rock_rows.append(row)
    first = len(m.faces)
    m.grid(rock_rows, True, 1, False, flip=True)
    for f in range(first, len(m.faces)):
        y = m.points[m.faces[f][0]][1]
        p = m.points[m.faces[f][0]]
        if noise(y * 7 / depth + .6 * noise(p[0], p[2], 0, seed), seed, 0, seed) > .05: m.slots[f] = 2
    for k in range(roots):
        a = tau * (k + rng.random() * .7) / roots
        r = rim(a) * rng.uniform(.86, .98)
        long, p, path = depth * rng.uniform(.25, .8), (r * cos(a), -.05 * radius, r * sin(a)), []
        for i in range(9):
            path.append(p)
            p = add(p, (rng.uniform(-.05, .05) * radius - cos(a) * .012 * radius, -long / 8, rng.uniform(-.05, .05) * radius - sin(a) * .012 * radius))
        w = radius * rng.uniform(.003, .008)
        m.join(tube(path, [w * (1 - .8 * i / 8) for i in range(9)], 5, 3, caps=False))
    m.top = top
    m.rim = rim
    return m


# ---- Street furniture ----------------------------------------------------
def street_lamp(height=3.6, sides=6):
    """A cast-iron gas lamp with a glazed lantern. Slots: 0 iron, 1 lit glass, 2 gilt."""
    m = Mesh()
    h = height
    m.join(lathe([(0, 0), (.21, 0), (.21, .06), (.17, .1), (.17, .34), (.19, .38), (.15, .46), (.1, .56), (.12, .62), (.075, .74),
                  (.06, 1.0), (.078, 1.05), (.055, 1.1), (.042, h * .62), (.06, h * .635), (.038, h * .65), (.032, h * .74), (.06, h * .755), (.02, h * .775), (0, h * .775)], 24, crease=30))
    for k in range(8):
        a = tau * k / 8
        m.join(tube([(cos(a) * .1, .54, sin(a) * .1), (cos(a) * .155, .44, sin(a) * .155), (cos(a) * .178, .33, sin(a) * .178), (cos(a) * .178, .12, sin(a) * .178)], .012, 6))
    y = h * .665
    m.join(tube([(-.3, y, 0), (.3, y, 0)], .013, 8))
    for x in (-.3, .3): m.join(sphere(.026, 12, 8), (x, y, 0), slot=2)
    low, high, base, top = .1, .19, h * .785, h * .785 + .42
    def at(k, r, y): return (r * cos(tau * k / sides), y, r * sin(tau * k / sides))
    for k in range(sides):
        strut(m, at(k, low, base), at(k, high, top), .018)
        strut(m, at(k, low, base), at(k + 1, low, base), .022)
        strut(m, at(k, high, top), at(k + 1, high, top), .026)
        mid = .7
        strut(m, at(k, lerp(low, high, mid), lerp(base, top, mid)), at(k + 1, lerp(low, high, mid), lerp(base, top, mid)), .009)
        q = [at(k, low * .95, base), at(k, high * .95, top), at(k + 1, high * .95, top), at(k + 1, low * .95, base)]
        quad(m, q, 1)
        strut(m, at(k, high, top), at(k, .05, top + .17), .014)
        bead(at(k, high, top + .045), .026, 2, m)
        curl = at(k, .05, h * .775), at(k, .12, h * .75), at(k, .115, base - .005)
        m.join(tube(curve(curl, 4), .008, 5))
    m.join(lathe([(high * 1.02, top), (.12, top + .1), (.055, top + .17), (.055, top + .22), (.085, top + .235), (.05, top + .27), (.018, top + .3), (.026, top + .33), (.008, top + .4), (0, top + .42)], sides * 4, crease=30))
    return m


def baluster(height=.8, radius=.085):
    """A turned stone baluster."""
    h, r = height, radius
    m = lathe([(r * .9, h * .08), (r * .95, h * .11), (r * .55, h * .16), (r * .75, h * .22), (r, h * .34), (r * .85, h * .46), (r * .45, h * .66),
               (r * .4, h * .78), (r * .7, h * .81), (r * .5, h * .85), (r * .85, h * .91), (r * .9, h * .93)], 12, crease=50)
    for y in (0, h * .92): m.join(box(r * 2, h * .08, r * 2, r * .1, 1), (0, y, 0))
    return m


def balustrade(length_x, height=.95, count=10, thick=.26):
    """A stone balustrade along X, centred, with a pier at its left end."""
    m = Mesh()
    m.join(box(length_x, height * .14, thick, .015, 1))
    m.join(box(length_x, height * .12, thick * 1.12, .025, 2), (0, height * .88, 0))
    b = baluster(height * .74, thick * .3)
    for k in range(count):
        m.join(b, (-length_x / 2 + length_x * (k + .75) / (count + .5), height * .14, 0))
    m.join(box(thick * 1.5, height * 1.05, thick * 1.5, .02, 1), (-length_x / 2, 0, 0))
    m.join(box(thick * 1.8, height * .08, thick * 1.8, .025, 1), (-length_x / 2, height * 1.05, 0))
    return m


def setts(width, depth, long=.24, short=.14, gap=.014, seed=1, tones=3, crown=.012):
    """Worn granite setts laid in courses, with only the faces that can be seen. The next patch fits at `width` and `depth`."""
    rng = random.Random(seed)
    m = Mesh()
    rows, n = round(depth / short), round(width / long)
    w, d = width / n, depth / rows
    for r in range(rows):
        shift = .5 * (r % 2) * w
        for k in range(n):
            x, z = -width / 2 + (k + .25) * w + shift, -depth / 2 + (r + .5) * d
            y, slot = rng.uniform(-.006, .004), rng.randrange(tones)
            a, b, e = w / 2 - gap / 2, d / 2 - gap / 2, .018
            jig = [rng.uniform(-.008, .008) for _ in range(8)]
            outer = [(x + sx * a, -.05, z + sz * b) for sx, sz in ((-1, -1), (-1, 1), (1, 1), (1, -1))]
            inner = [(x + sx * (a - e) + jig[i], y, z + sz * (b - e) + jig[i + 4]) for i, (sx, sz) in enumerate(((-1, -1), (-1, 1), (1, 1), (1, -1)))]
            lo, hi = [m.point(p) for p in outer], [m.point(p) for p in inner]
            top = m.point((x, y + crown, z))
            for i in range(4):
                j = (i + 1) % 4
                m.face((lo[i], lo[j], hi[j], hi[i]), slot, True)
                m.face((hi[i], hi[j], top), slot, True)
    return m


def far_tree(*args, twig=.012, **more):
    """A kit tree without the twigs that are too thin to see from a distance."""
    m = tree(*args, **more)
    keep = [i for i, f in enumerate(m.faces) if m.slots[i] or length(sub(m.points[f[0]], m.points[f[1]])) > twig]
    m.faces, m.slots, m.smooth = ([x[i] for i in keep] for x in (m.faces, m.slots, m.smooth))
    return m


def arc(radius, thick, start, sweep, steps, z=0, sides=8, slot=0):
    """Part of a ring in the XY plane, in degrees."""
    return tube([(radius * cos((start + sweep * k / steps) * pi / 180), radius * sin((start + sweep * k / steps) * pi / 180), z) for k in range(steps + 1)], thick, sides, slot, caps=False)


def slim_column(height, radius, flutes=20):
    """A fluted column with sharp ridges, turned base and capital, for about a third of the triangles of kit.column."""
    m, r, sides = Mesh(), radius, flutes * 5
    low, high, rows = r * .75, height - r * 1.1, []
    for t in (0, .012, .03, .3, .6, .97, .988, 1):
        size, deep = r * (1 - .16 * t ** 1.6), .12 * smoothstep(.004, .03, t) * smoothstep(.996, .97, t)
        rows.append([(size * (1 - deep * sin(pi * (i % 5) / 5) ** .7) * cos(tau * i / sides), lerp(low, high, t), size * (1 - deep * sin(pi * (i % 5) / 5) ** .7) * sin(tau * i / sides)) for i in range(sides)])
    for k in range(flutes):
        m.grid([[row[(5 * k + i) % sides] for i in range(6)] for row in rows], slot=0, flip=True)
    def round_(y, out, h): return [(out + h * .5 * sin(pi * i / 6), y + h * i / 6) for i in range(7)]
    m.join(box(r * 2.7, r * .28, r * 2.7, r * .04, 1))
    m.join(lathe([(r * 1.1, r * .28), *round_(r * .28, r * 1.12, r * .24), (r * 1.06, r * .54), *round_(r * .56, r * 1.03, r * .16), (r, r * .76)], 40))
    y = high
    m.join(lathe([(r * .8, y), *round_(y, r * .85, r * .1), (r * .86, y + r * .14), (r * .9, y + r * .4), (r * 1.02, y + r * .6), (r * 1.22, y + r * .76), (r * 1.25, y + r * .8)], 40))
    m.join(box(r * 2.7, r * .3, r * 2.7, r * .04, 1), (0, y + r * .8, 0))
    return m


def leafy_cone(height=4.0, radius=.5, leaves=2600, leaf=.12, seed=1):
    """A clipped cypress. Slots: 0 trunk, 1 and 2 leaves."""
    rng = random.Random(seed)
    m = Mesh()
    m.join(cylinder(radius * .16, height * .5, 10))
    m.join(lathe([(0, height * .06), (radius * .62, height * .12), (radius * .72, height * .35), (radius * .42, height * .7), (0, height * .95)], 16, 2))
    for _ in range(leaves):
        t = rng.random() ** 1.25
        r = radius * (sin(pi * min(1, t * 1.6 + .22) / 2) if t < .49 else 1) * (1 - t) ** .62 * 1.18 * rng.uniform(.82, 1.05)
        a = rng.uniform(0, tau)
        p = (r * cos(a), height * (.05 + .93 * t), r * sin(a))
        kit._leaf(m, p, (cos(a) * .7, 1.1, sin(a) * .7), leaf, rng, rng.choice((1, 1, 2)), 1.4)
    return m


def star_field(count=500, radius=300.0, size=.5, seed=1, low=.05, facing=(0, 0, -1), spread=1.2, light=False):
    """Small far stars around a view direction. Slots: 0 white, 1 blue, 2 warm. `light` makes eight-sided ones."""
    rng = random.Random(seed)
    m = Mesh()
    while count:
        d = unit((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1)))
        if d[1] < low or acos(clamp(dot(d, facing), -1, 1)) > spread: continue
        count -= 1
        r, slot = size * (.35 + rng.random() ** 5 * 1.5), rng.choice((0, 0, 1, 2))
        if light: m.join(sphere(r, 4, 2, slot), mul(d, radius))
        else: bead(mul(d, radius), r, slot, m)
    return m


def sky_haze(s, tint, distance=235.0, rough=.22, size=(620, 420), tilt=0):
    """A far sheet of frosted glass. It softens the coarse stars of the built-in skies and can darken them.
    `tilt` leans its top toward the camera, so that it does not mirror a sun or moon behind the camera."""
    s.material("SkyHaze", tint, rough, transmission=1.0, ior=1.45)
    if tilt:
        s.mesh("SkyHaze", box(size[0], size[1], 1), "SkyHaze", (0, -90, -distance - 60), (tilt, 0, 0))
        return
    s.tool("object_add_primitive", kind="cube", name="SkyHaze", size=1.0, translation=[0, size[1] / 2 - 60, -distance], scale=[size[0], size[1], 1.0], material="SkyHaze")


def night_sky(s, seed, tint=(.92, .92, .98), count=70, rough=.22):
    """The built-in night skies have coarse, square stars: soften them and add small sharp ones. For a camera facing -Z."""
    s.material("SkyStar", (1, 1, 1), 1.0, emissive=[2.2, 2.2, 2.4])
    s.mesh("Stars", star_field(count, 200, .3, seed, .08, light=True), ["SkyStar"] * 3)
    sky_haze(s, tint, rough=rough, tilt=20)
