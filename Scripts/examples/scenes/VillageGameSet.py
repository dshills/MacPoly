"""A low-poly medieval village: a set of game assets, shown as a floating island at golden hour.

Every prop is one object with its origin at the foot, detail levels and a collision shape. All of them share one small
palette picture, so an engine draws the set with one material (plus one for glowing windows and one for water)."""
from kit import *
from scenes.parts_studio import camera
from scenes.parts_villagegameset import *

SUN = (-10.5, 7.4, 11.5)
EYE, BACK = (6.5, 12.2, 35), (226, 168, 135)
WELL, HILL, BRIDGE = (-.75, 2.35), (-6.3, -3.9), (4.55, 1.7)
STREAM = ((6.3, -6.2), (6.0, -4.6), (5.0, -2.6), (4.6, -.6), (4.6, 1.7), (4.0, 3.9), (3.0, 5.8), (2.6, 8.2))
PATHS = ((((.6, -2.2), (-.2, -.6), WELL), .75), ((WELL, (1.4, 1.9), (2.6, 1.7), (6.6, 1.7), (7.2, .9), (6.8, -.3)), .62), ((WELL, (-2.9, .1), (-4.7, -.9), (-5.6, -2.2)), .95),
         ((WELL, (-4.2, 2.6), (-5.4, 2.7)), .6), ((WELL, (-1.6, 4.2), (-1.2, 6.0), (-1.6, 8.6)), .66))


def curve(points, steps=8):
    """A smooth line through points."""
    p, out = [sub_(points[0], points[1]), *points, sub_(points[-1], points[-2])], []
    for a, b, c, d in zip(p, p[1:], p[2:], p[3:]):
        for k in range(steps):
            t = k / steps
            out.append(tuple(.5 * (2 * b[i] + (c[i] - a[i]) * t + (2 * a[i] - 5 * b[i] + 4 * c[i] - d[i]) * t * t + (3 * b[i] - a[i] - 3 * c[i] + d[i]) * t ** 3) for i in (0, 1)))
    return out + [points[-1]]


def sub_(a, b): return 2 * a[0] - b[0], 2 * a[1] - b[1]


def away(x, z, line):
    """The distance from a line of points."""
    best = 1e9
    for (ax, az), (bx, bz) in zip(line, line[1:]):
        dx, dz = bx - ax, bz - az
        t = clamp(((x - ax) * dx + (z - az) * dz) / (dx * dx + dz * dz))
        best = min(best, (x - ax - dx * t) ** 2 + (z - az - dz * t) ** 2)
    return sqrt(best)


FLOW = curve(STREAM)
WAYS = [(curve(p, 5), w) for p, w in PATHS]


def edge(a):
    """The outline of the island, a soft rectangle with bays."""
    n = 2.9
    return ((abs(cos(a)) / 10.6) ** n + (abs(sin(a)) / 7.9) ** n) ** (-1 / n) + .28 * sin(3 * a + 1) + .16 * sin(7 * a + 2.2)


def ground(x, z):
    far = away(x, z, FLOW)
    y = 1.15 * smoothstep(4.6, 1.9, hypot((x - HILL[0]) * .9, z - HILL[1])) + .30 * smoothstep(6.6, 9.5, x) * smoothstep(4, 0, z)
    flat = min(smoothstep(2.6, 4.2, hypot(x - WELL[0], z - WELL[1])), smoothstep(.4, 1.6, min(away(x, z, w) for w, _ in WAYS)))
    y += .10 * noise(x * .8, z * .8, 0, 3) * flat
    return y - .55 * smoothstep(1.15, .85, far) - .2 * smoothstep(.8, .3, far) if z > -6.6 else y


def on_bank(x, z):
    """Points near the stream move onto one of two lines, so its banks are clean."""
    far = away(x, z, FLOW)
    if not .40 < far < 1.60 or z < -6.0: return x, z
    want, e = (.84 if far < 1.0 else 1.16), .01
    dx, dz = (away(x + e, z, FLOW) - far) / e, (away(x, z + e, FLOW) - far) / e
    return x + dx * (want - far), z + dz * (want - far)


def field(rings, sides, seed, jitter=.3):
    """The top of the island as uneven triangles. Returns the mesh and the points of its rim."""
    rng, m = random.Random(seed), Mesh()
    rows = [[(0.0, m.point((0, ground(0, 0), 0)))]]
    for r in range(1, rings + 1):
        n, row = max(6, round(sides * r / rings)), []
        for k in range(n):
            free = 0 if r == rings else jitter
            a = tau * (k + rng.uniform(-free, free) + .5 * (r % 2)) / n
            q = edge(a) * (r + rng.uniform(-free, free)) / rings
            x, z = q * cos(a), q * sin(a)
            if r < rings:
                for _ in range(3): x, z = on_bank(x, z)
            row.append((a, m.point((x, ground(x, z), z))))
        rows.append(row)
    first = rows[1]
    for i, p in enumerate(first): m.face((rows[0][0][1], first[(i + 1) % len(first)][1], p[1]))
    for inner, outer in zip(rows[1:], rows[2:]):
        i = j = 0
        near = min(range(len(outer)), key=lambda k: abs((outer[k][0] - inner[0][0] + pi) % tau - pi))
        outer = outer[near:] + outer[:near]
        while i < len(inner) or j < len(outer):
            a, b = inner[i % len(inner)][1], outer[j % len(outer)][1]
            if j >= len(outer) or (i < len(inner) and (i + 1) / len(inner) < (j + 1) / len(outer)): m.face((a, inner[(i + 1) % len(inner)][1], b)); i += 1
            else: m.face((a, outer[(j + 1) % len(outer)][1], b)); j += 1
    return m, [i for _, i in rows[-1]]


def island(s):
    rng = random.Random(5)
    m, rim = field(23, 104, 5)
    for i, f in enumerate(m.faces):
        x, y, z = mul(tuple(map(sum, zip(*(m.points[c] for c in f)))), 1 / 3)
        far, up = away(x, z, FLOW), m.normal(f)[1]
        way = min(away(x, z, line) - w for line, w in WAYS)
        square = hypot(x - WELL[0], z - WELL[1]) - 2.95
        patch = noise(x * .55, z * .55, 0, 12)
        if far < 1.13 and z > -6.6: slot = ("soil", .62 + rng.uniform(-.1, .1)) if y > -.32 else ("path", .34 + rng.uniform(-.1, .1))
        elif min(way, square) < .02: slot = ("path", .56 + .12 * patch + rng.uniform(-.06, .06))
        elif min(way, square) < .16: slot = ("grass", .38 + rng.uniform(-.05, .05))
        elif up < .72: slot = ("stone", .5) if far > 2 else ("grass", .42)
        else: slot = ("grass", .55 + .17 * patch + .10 * clamp(y) + rng.uniform(-.05, .05))
        m.slots[i] = slot
    above = rim
    for deep, out, slot in ((.16, 1.012, ("grass", .42)), (.40, 1.0, ("grass", .24)), (.44, .95, ("soil", .1))):
        row = [m.point((m.points[i][0] * out, m.points[i][1] - deep - (.10 * (k % 3) if deep == .40 else 0), m.points[i][2] * out)) for k, i in enumerate(rim)]
        for k in range(len(rim)):
            q = (k + 1) % len(rim)
            m.face((above[k], above[q], row[q], row[k]), slot)
        above = row
    asset(s, "Island Meadow", m, up=.10, rise=0, vary=.02)
    # The rock below: ledges with upright faces that catch the low sun, each narrower than the one above.
    m, n, rows = Mesh(), 40, []
    for k, (y, r) in enumerate(((-.30, .985), (-.85, .97), (-1.10, .91), (-2.15, .87), (-2.40, .75), (-3.65, .69), (-3.95, .54), (-5.3, .46), (-5.6, .32), (-6.9, .21))):
        row = []
        for i in range(n):
            a = tau * (i + .5 * (k % 2) + rng.uniform(-.25, .25)) / n
            q = edge(a) * r * (1 + (.05 + .02 * k) * noise(cos(a) * 3.2 + 5, sin(a) * 3.2, k * .7, 7) + rng.uniform(-.018, .018))
            high = max(0, ground(edge(a) * cos(a), edge(a) * sin(a))) * (1, .75, .55, .2, 0)[min(4, k)]  # the rock follows the hill
            row.append((q * cos(a), y + high + (rng.uniform(-.12, .12) + .5 * noise(cos(a) * 2, sin(a) * 2, k * .4, 9) if k > 1 else 0), q * sin(a)))
        rows.append(row)
    ids = m.grid(rows, True, 0, False, flip=False)
    tip = m.point((.3, -8.5, .2))
    for i in range(n): m.face((ids[-1][i], ids[-1][(i + 1) % n], tip))
    def layer(f):
        y = sum(m.points[i][1] for i in f) / len(f)
        if y > -.95: return ("soil", .62)
        if y > -1.5: return ("soil", .40)
        band = .10 if noise(y * 1.7, m.points[f[0]][0] * .5, 2, 4) > .1 else 0
        return ("cobble", .40 + band) if -3.9 < y < -2.3 else ("stone", .56 + band)
    if m.normal(m.faces[3])[0] * m.points[m.faces[3][0]][0] + m.normal(m.faces[3])[2] * m.points[m.faces[3][0]][2] < 0: m.faces = [f[::-1] for f in m.faces]
    m.slots = [layer(f) for f in m.faces]
    asset(s, "Island Rock", m, up=.24, rise=.06, vary=.09)
    m = Mesh()
    for i in range(10):  # stones caught in the soil
        a, y, size, turn = rng.uniform(0, tau), rng.uniform(-1.05, -.6), rng.uniform(.18, .42), rng.uniform(0, 360)
        r = edge(a) * .90
        if i % 2 == 0: m.join(boulder(size, i, "stone", .55, detail=1), (r * cos(a), y - .15, r * sin(a)), (0, turn, 0))
    asset(s, "Stones in the Cliff", m, rise=0)
    m = Mesh()
    for i in range(15):  # roots that hang out of the soil, mostly where people look
        a = (.12 + .29 * i if i < 10 else pi + .6 * (i - 9)) + rng.uniform(-.08, .08)
        r, w = edge(a) * .935, rng.uniform(.15, .25)
        p, lean = (r * cos(a), -.80, r * sin(a)), rng.uniform(-.25, .25)
        for k in range(4):
            q = (p[0] + cos(a) * (.10, .02, -.05, .06)[k] - sin(a) * lean * (1, -.6, .8, -.5)[k], p[1] - rng.uniform(.22, .50), p[2] + sin(a) * (.10, .02, -.05, .06)[k] + cos(a) * lean * (1, -.6, .8, -.5)[k])
            beam(m, p, q, w, w, "timber", .62, (cos(a), 0, sin(a)), 0, on_wall=True)
            p, w = q, w * .72
    asset(s, "Hanging Roots", m, rise=.1)
    asset(s, "Floating Stone", boulder(.62, 21, "stone", .62, True, detail=1), (-8.4, -5.2, 2.6), 20)
    for i, (x, y, z, k) in enumerate(((-5.6, -6.6, 3.2, .55), (8.6, -5.6, 2.4, .85), (6.0, -6.6, 2.6, .6), (8.9, -3.0, 2.0, .4), (-9.9, -6.4, 1.6, .42), (-3.2, -7.9, 2.4, .4), (4.0, -8.0, 2.0, .36))):
        copy(s, "Floating Stone", f"Floating Stone {i + 2}", x, z, 67 * i, k, y=y, tilt=(9 * (i % 3) - 9, 7 * (i % 2)))


def stream(s):
    rng, m = random.Random(7), Mesh()
    line = [p for p in FLOW if hypot(*p) < edge(atan2(p[1], p[0])) + .05]
    rows, tones = [], []
    for i, (x, z) in enumerate(line):
        a, b = line[max(0, i - 1)], line[min(len(line) - 1, i + 1)]
        d = unit((b[0] - a[0], 0, b[1] - a[1]))
        side, half = (d[2], 0, -d[0]), .98 if 0 < i else .5
        rows.append([(x + side[0] * half * u + d[0] * rng.uniform(-.06, .06), -.27 + rng.uniform(-.014, .014), z + side[2] * half * u + d[2] * rng.uniform(-.06, .06)) for u in (-1, -.72, -.36, .02, .38, .74, 1)])
    end = unit((line[-1][0] - line[-2][0], 0, line[-1][1] - line[-2][1]))
    ids = [[m.point(p) for p in row] for row in rows]
    for a, b in zip(ids, ids[1:]):
        for k in range(6):
            tone = (.62, .42, .30, .27, .42, .62)[k]
            for f in ((a[k], a[k + 1], b[k + 1]), (a[k], b[k + 1], b[k])):
                m.face(f, ("water", tone + rng.uniform(-.055, .055) + (.38 if rng.random() < .035 else 0)))
    if sum(m.normal(f)[1] for f in m.faces) < 0: m.faces = [f[::-1] for f in m.faces]
    asset(s, "Stream", m, up=0, rise=0, vary=0)
    # The stream leaves the island in thick strands that end in drops.
    m, (x, _, z), across = Mesh(), rows[-1][3], (end[2], 0, -end[0])
    for k in range(7):
        u, fall = -.80 + 1.6 * k / 6, (1.9, 2.7, 3.4, 2.9, 3.6, 2.6, 1.7)[k] + rng.uniform(-.2, .2)
        path = []
        for i in range(9):
            t = i / 8
            out = -.25 + .62 * min(1, t * 2.4) ** .8 + .10 * t
            path.append((x + across[0] * u * (1 - .25 * t) + end[0] * out, -.26 - fall * max(0, t - .07) ** 1.25 + .0, z + across[2] * u * (1 - .25 * t) + end[2] * out))
        for i, (p, q) in enumerate(zip(path, path[1:])):
            def cut(c, j):
                w, thick = lerp(.17, .03, (j / 8) ** 2.2), lerp(.09, .03, j / 8)
                down = unit(sub(path[min(8, j + 1)], path[max(0, j - 1)]))
                n = unit(cross(across, down))
                return [add(c, add(mul(across, a * w), mul(n, b * thick))) for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
            hexa(m, cut(p, i), cut(q, i + 1), ("water", (.50 if k % 2 else .72) + .05 * i + rng.uniform(-.08, .08)), (0,) if i == 7 else (0, 1))
        for i in range(3): m.join(blob(rng.uniform(.035, .075), "water", .85, i, -1), add(path[-1], (rng.uniform(-.12, .12), -.2 - .26 * i, rng.uniform(-.1, .1))))
    for i in range(9): m.join(blob(rng.uniform(.07, .13), "water", .92, i, 0), add((x, -.24, z), add(mul(across, -.85 + 1.7 * i / 8), mul(end, rng.uniform(.05, .28)))))
    asset(s, "Waterfall", m, up=.05, rise=0, vary=0)


def paving_stones(s):
    rng, m, x0, z0 = random.Random(9), Mesh(), *WELL
    radius = 1.38
    while radius < 3.0:
        n = round(tau * radius / .46)
        for i in range(n):
            a, r = tau * (i + rng.uniform(-.14, .14)) / n + radius, radius + rng.uniform(-.05, .05)
            if radius > 2.7 and rng.random() < .28: continue
            pebble(m, r * cos(a), .0, r * sin(a), rng.uniform(.20, .245), rng.uniform(.05, .085), rng, "cobble", .5 + rng.uniform(-.17, .17), rng.choice((5, 6, 6)), 1.05, a + pi / 2)
        radius += .40
    asset(s, "Cobbled Square", m, (x0, 0, z0), rise=0)
    m = Mesh()
    for (line, w) in WAYS:
        walked = 0
        for (ax, az), (bx, bz) in zip(line, line[1:]):
            far = hypot(bx - ax, bz - az)
            for _ in range(round(far / .17)):
                t, u = rng.random(), rng.uniform(-w, w) * .82
                x, z = lerp(ax, bx, t) - (bz - az) / far * u, lerp(az, bz, t) + (bx - ax) / far * u
                if hypot(x - x0, z - z0) < 3.15 or hypot((x - BRIDGE[0]) / 1.3, z - BRIDGE[1]) < 2.0 or hypot(x, z) > edge(atan2(z, x)) - .35 or away(x, z, FLOW) < 1.2: continue
                if any(hypot(x - a, z - b) < .40 for a, b in m.places) if hasattr(m, "places") else False: continue
                m.places = getattr(m, "places", []) + [(x, z)]
                pebble(m, x, ground(x, z), z, rng.uniform(.14, .23), .055, rng, "cobble", .5 + rng.uniform(-.16, .16), rng.choice((5, 6)), 1.15, rng.uniform(0, pi))
    asset(s, "Path Stones", m, rise=0)


def meadow(s):
    """Tufts of grass and flowers, as one object."""
    rng, m = random.Random(15), Mesh()
    for i in range(300):
        a, q = rng.uniform(0, tau), sqrt(rng.random())
        x, z = edge(a) * q * .97 * cos(a), edge(a) * q * .97 * sin(a)
        if away(x, z, FLOW) < 1.25 or min(away(x, z, line) - w for line, w in WAYS) < .15 or hypot(x - WELL[0], z - WELL[1]) < 3.2 or any(hypot(x - p[0], z - p[1]) < r for p, r in KEEP_OUT): continue
        if noise(x * .7, z * .7, 0, 31) < (-.12 if z < 3.5 else -.45): continue
        y = ground(x, z) - .02
        for k in range(3):
            b, h = rng.uniform(0, tau), rng.uniform(.13, .27)
            c = (x + .05 * cos(b), y, z + .05 * sin(b))
            tip = m.point((x + .13 * cos(b), y + h, z + .13 * sin(b)))
            ring = [m.point((c[0] + .034 * cos(b + tau * j / 3), y, c[2] + .034 * sin(b + tau * j / 3))) for j in range(3)]
            for j in range(3): m.face((ring[(j + 1) % 3], ring[j], tip), ("grass", .5 + rng.uniform(-.1, .22)))
        if rng.random() < .5:
            f = "white" if noise(x * .5, z * .5, 0, 40) > .15 else rng.choice(("plum", "gold", "red"))
            m.join(blob(rng.uniform(.05, .085), f, .7, i, -1), (x, y + .24, z))
    asset(s, "Meadow Flowers", m, rise=0)


KEEP_OUT = (((.7, -4.3), 2.9), ((-6.9, 2.4), 3.0), (HILL, 2.3), ((8.1, -2.4), 2.1), ((-3.7, -1.5), 1.6), ((-3.4, 5.4), 1.7))


def put(s, name, mesh, x, z, turn=0.0, scale=1.0, sink=.03, y=None, **more):
    asset(s, name, mesh, (x, ground(x, z) - sink if y is None else y, z), turn, scale, **more)
    return name


def copy(s, source, name, x, z, turn=0.0, scale=1.0, sink=.03, y=None, tilt=(0, 0)):
    s.instance(source, name, (x, ground(x, z) - sink if y is None else y, z), (tilt[0], turn, tilt[1]), scale)
    s.copies.setdefault(source, []).append(name)
    return name


def village(s):
    put(s, "Tall House", tall_house(), .7, -4.4, 4, .98, y=-.02)
    put(s, "Thatched Cottage", thatched_cottage(), -6.9, 2.3, 16, .95, y=-.06)
    put(s, "River Cottage", river_cottage(), 8.15, -2.5, -22, .98, sink=.16)
    put(s, "Windmill", windmill(), *HILL, 26, .92, sink=.12)
    hub, a = mul(HUB, .92), 26 * pi / 180
    asset(s, "Windmill Sails", windmill_sails(), (HILL[0] + hub[2] * sin(a), ground(*HILL) - .12 + hub[1], HILL[1] + hub[2] * cos(a)), 26, .92, rise=0)
    s.tool("object_reparent", object="Windmill Sails", parent="Windmill")
    put(s, "Well", well(), *WELL, 24, 1.0, y=.02)
    put(s, "Market Stall", market_stall(), -3.7, -1.55, 30, 1.0)
    put(s, "Hay Cart", hay_cart(), -4.2, 5.35, 58, .95)
    put(s, "Stone Bridge", stone_bridge(), *BRIDGE, 0, 1.0, y=.0)
    put(s, "Signpost", signpost(), 2.35, 3.75, 14)
    put(s, "Lantern Post", lantern_post(), 2.45, -1.0, 190)
    copy(s, "Lantern Post", "Lantern Post 2", 7.05, 2.75, 160)
    copy(s, "Lantern Post", "Lantern Post 3", -3.75, 3.35, -20)

    put(s, "Barrel", barrel(), 3.15, -2.55, 0)
    copy(s, "Barrel", "Barrel 2", 3.25, -3.35, 70, .95)
    copy(s, "Barrel", "Barrel 3", -5.25, -.55, 30)
    put(s, "Apple Barrel", barrel("red"), -1.75, -2.65, 15)
    put(s, "Crate", crate(1), -5.45, .15, 12)
    copy(s, "Crate", "Crate 2", 2.95, -1.75, 38, .9)
    copy(s, "Crate", "Crate 3", 3.02, -1.76, 10, .62, y=.66)
    copy(s, "Crate", "Crate 4", -2.9, 4.95, 20, .8)
    put(s, "Sack", sack(), -4.7, .15, 0)
    copy(s, "Sack", "Sack 2", -4.45, .55, 80, .9, tilt=(0, 8))
    copy(s, "Sack", "Sack 3", 8.75, -.55, 40)
    put(s, "Grain Sack", sack("straw"), -2.35, -2.9, 0)

    put(s, "Fence", fence(), 6.0, 5.75, 24)
    for i, (x, z, turn) in enumerate(((7.75, 5.55, -14), (9.12, 4.95, 62), (9.68, 3.2, 84), (-6.2, 6.98, 2), (-7.92, 6.5, -34))): copy(s, "Fence", f"Fence {i + 2}", x, z, turn)

    put(s, "Pine Tree", pine_tree(1), -9.1, -1.2, 0, 1.08)
    for i, (x, z, turn, k) in enumerate(((-9.3, -4.0, 80, .86), (-8.2, -6.0, 200, 1.05), (-3.0, -6.6, 140, .92), (4.0, -6.4, 30, 1.12), (9.5, -5.2, 100, .95), (-9.7, .9, 45, .72))): copy(s, "Pine Tree", f"Pine Tree {i + 2}", x, z, turn, k)
    put(s, "Apple Tree", apple_tree(2), 8.45, 2.75, 20, .92)
    copy(s, "Apple Tree", "Apple Tree 2", -3.2, -4.4, 160, .85)
    put(s, "Golden Birch", golden_birch(3), 8.2, -5.9, 0, 1.1)
    copy(s, "Golden Birch", "Golden Birch 2", 3.6, -4.9, 120, .85)
    copy(s, "Golden Birch", "Golden Birch 3", -9.35, 4.3, 60, .9)

    put(s, "Mossy Rock", boulder(.62, 21, moss=True), 6.9, -6.5, 0)
    put(s, "Rock", boulder(.42, 33), 5.2, -6.9, 0)
    for i, (x, z, turn, k) in enumerate(((3.55, .1, 60, .8), (5.75, 3.6, 130, 1.0), (2.0, 6.7, 200, 1.05), (5.6, -1.7, 20, .75), (3.0, 4.3, 300, .55), (-8.9, 3.4, 90, 1.0))): copy(s, "Rock", f"Rock {i + 2}", x, z, turn, k)
    for i, (x, z, turn, k) in enumerate(((4.2, 6.6, 70, .8), (-7.9, -2.2, 160, .7), (7.4, -6.3, 250, .7))): copy(s, "Mossy Rock", f"Mossy Rock {i + 2}", x, z, turn, k)
    put(s, "Flower Bush", bush(4), 2.95, -5.5, 0, 1.0)
    for i, (x, z, turn, k) in enumerate(((-1.55, -3.0, 40, .85), (-5.1, 4.9, 100, .95), (6.3, -3.3, 200, .8), (9.7, -.6, 20, .9), (.55, 7.0, 300, .85), (-8.9, 2.3, 60, .8))): copy(s, "Flower Bush", f"Flower Bush {i + 2}", x, z, turn, k)

    put(s, "Sheep", sheep(1), 6.75, 4.55, 235)
    copy(s, "Sheep", "Sheep 2", 7.75, 4.75, 330, .78)
    put(s, "Chicken", chicken(), .85, 5.6, 60, 1.15)
    put(s, "Brown Hen", chicken("orange"), .15, 5.95, 160, 1.05)
    copy(s, "Chicken", "Chicken 2", 1.5, 5.05, 250, .8)
    put(s, "Vegetable Garden", vegetable_garden(), -6.65, 5.6, 92, .84)
    put(s, "Wood Pile", wood_pile(), 3.35, -4.0, 94, 1.05)
    asset(s, "Duck", duck(), (3.75, -.20, 4.45), 200, 1.15)
    copy(s, "Duck", "Duck 2", 3.25, 5.15, 170, .95, y=-.21)
    copy(s, "Duck", "Duck 3", 5.35, -3.35, 20, 1.1, y=-.20)
    asset(s, "Bunting", bunting((0, 0, 0), (3.95, -.95, 1.1), .5, 12), (2.75, 3.75, -2.25), rise=0)
    asset(s, "Bunting 2", bunting((0, 0, 0), (-3.75, -.75, .1), .42, 11), (-1.35, 3.75, -2.3), rise=0)
    asset(s, "Cloud", cloud(3), (-11.6, 4.4, -7.5), 12, 1.0, rise=.2)
    copy(s, "Cloud", "Cloud 2", 11.2, -7.0, 192, .85, y=6.0)
    copy(s, "Cloud", "Cloud 3", -8.4, 3.2, 8, .8, y=-4.9)
    for i, (x, y, z, turn, k) in enumerate(((-25.5, -5, -24, 5, 1.1), (2.5, 2.6, -30, 170, 1.1), (15.2, -1.8, -26, 20, .8), (-16, -9.6, -10, 200, .8), (12.4, -4.5, 5, 12, .75), (5.2, -7.6, 6, 185, .45))):
        copy(s, "Cloud", f"Cloud {i + 4}", x, z, turn, k, y=y)
    asset(s, "Chimney Smoke", smoke(), (-.45, 6.55, -5.3), 0, .9, rise=0)


# ---- People ------------------------------------------------------------------
def straw_hat():
    return turned([(0, 0), (.33, -.03), (.35, .0), (.17, .055), (.155, .16), (.10, .21), (0, .215)], 10, "straw", .55).join(turned([(.165, .05), (.182, .05), (.168, .105), (.15, .105)], 10, "red", .5))


def headscarf():
    return blob(.20, "red", .52, 2, 1, .03, (1.05, .92, 1.05), .1)


def apron(ramp="white"):
    m = Mesh()
    rows = [[(x * w, y, .115 + .035 * (1 - x * x) + out) for x in (-1, -.5, 0, .5, 1)] for y, w, out in ((.0, .13, .02), (-.12, .16, .035), (-.30, .19, .06))]
    for a, b in zip(rows, rows[1:]):
        for i in range(4): hexa(m, [a[i], a[i + 1], b[i + 1], b[i]], [add(p, (0, 0, .02)) for p in (a[i], a[i + 1], b[i + 1], b[i])], (ramp, .62))
    return m


FRAMES, STRIDE = 432, .925  # 14.4 seconds, and the speed of the miller's feet


def villager(s, name, x, z, turn, moves, height, colors, build="hero", speed=1.0, y=0.0, wear=()):
    """A person with things worn on bones. `wear` holds (name, mesh, bone, height, forward)."""
    s.tool("character_add", name=name, detail="lowPoly", build=build, height=height, moves=moves, speed=speed, fps=30 if "walk" in moves else 15, translation=[x, y, z], turnDegrees=turn, colors=colors)
    a = turn * pi / 180
    for label, mesh, bone, up, out in wear:
        asset(s, label, mesh, (x + out * sin(a), y + up, z + out * cos(a)), turn, 1, rise=0)
        s.tool("object_attach_to_bone", action="attach", object=label, bone=bone, character=name)
    s.triangles[name] = 754


def people(s):
    radius, start = STRIDE * FRAMES / 30 / tau, -118
    def round_the_well(turn): return [WELL[0] + radius * cos(turn * pi / 180), .075, WELL[1] - radius * sin(turn * pi / 180)]
    x, y, z = round_the_well(start)
    villager(s, "Miller", x, z, 180 + start, ["walk"], 1.42, dict(top="#3f6f9c", bottom="#6b4434", shoes="#3d2430", skin="#eab088", hair="#7a3f22", eyes="#231a26"), speed=.92, y=y,
             wear=(("Straw Hat", straw_hat(), "Head", 1.265, .0), ("Miller Apron", apron("burlap"), "Hips", .80, .0)))
    villager(s, "Market Woman", 1.05, -.75, 8, ["idle"], 1.34, dict(top="#c8473a", bottom="#f0dfc0", shoes="#3d2430", skin="#f0bd98", hair="#b8622a", eyes="#231a26"), y=.0,
             wear=(("Head Scarf", headscarf(), "Head", 1.24, -.035), ("Market Apron", apron("white"), "Hips", .755, .0)))
    villager(s, "Village Boy", 1.75, 6.0, 275, ["idle"], 1.0, dict(top="#e0a63a", bottom="#3c6b6b", shoes="#3d2430", skin="#eab088", hair="#4a2a22", eyes="#231a26"), "small", y=ground(1.75, 6.0))
    s.tool("clip_create", name="Village Life", fps=30, startFrame=0, endFrame=FRAMES - 1, terminalKeyFrame=FRAMES)
    for k in range(9):
        s.tool("keyframe_insert", clip="Village Life", object="Windmill Sails", channel="rotation", frame=54 * k, value=[0, 0, -45 * k])
    for k in range(37):  # one round of the well
        turn = start + 10 * k
        s.tool("keyframe_insert", clip="Village Life", object="Miller", channel="translation", frame=12 * k, value=round_the_well(turn))
        s.tool("keyframe_insert", clip="Village Life", object="Miller", channel="rotation", frame=12 * k, value=[0, 180 + turn, 0])
    for i, (clip, long, label) in enumerate((("Miller Walk", 24, "Miller walks"), ("Market Woman Idle", 72, "Market Woman"), ("Village Boy Idle", 72, "Village Boy"))):
        for k in range(FRAMES // long):
            s.tool("animation_strips", operation="add", clip="Village Life", source=clip, frame=k * long, **({"layer": f"Layer {i + 2}"} if k else {}))
    s.tool("animation_clip", clip="Village Life", activate=True)


COLLISION = {  # everything else gets a box
    "convex": ("Barrel", "Apple Barrel", "Sack", "Grain Sack", "Rock", "Mossy Rock", "Windmill", "Well", "Sheep", "Chicken", "Brown Hen", "Flower Bush"),
    "mesh": ("Stone Bridge", "Market Stall", "Hay Cart", "Island Meadow"), "trunk": ("Pine Tree", "Apple Tree", "Golden Birch", "Lantern Post", "Signpost")}
PROPS = ("Tall House", "Thatched Cottage", "River Cottage", "Windmill", "Windmill Sails", "Well", "Market Stall", "Hay Cart", "Stone Bridge", "Signpost", "Lantern Post", "Barrel", "Apple Barrel",
         "Crate", "Sack", "Grain Sack", "Fence", "Pine Tree", "Apple Tree", "Golden Birch", "Mossy Rock", "Rock", "Flower Bush", "Sheep", "Chicken", "Brown Hen", "Duck", "Vegetable Garden", "Wood Pile", "Chimney Smoke")


def game_ready(s):
    """Detail levels and collision shapes."""
    for name in PROPS:
        kind = next((k for k, names in COLLISION.items() if name in names), "box")
        shape = {"shape": "capsule", "radius": .2, "height": 2.4, "center": [0, 1.2, 0]} if kind == "trunk" else {"shape": kind}
        levels = [{"triangles": .5, "below": .25}, {"triangles": .22, "below": .10}] if s.triangles[name] > 300 else [{"triangles": .5, "below": .12}]
        s.tool("game_asset_set", objects=[name, *s.copies.get(name, ())], levels=levels, collision=[] if name in ("Windmill Sails", "Chimney Smoke") else [shape])


def backdrop(s, eye):
    """A painted sky behind the village: blue above, cream, then peach. Its sides fade into the background color.
    It lies opposite the camera, so the sun never meets it."""
    size, rng, stops = 384, random.Random(8), ((0, (232, 170, 134)), (.36, (240, 190, 152)), (.55, (247, 219, 187)), (.74, (203, 217, 219)), (1, (150, 189, 211)))
    def color(u, v):
        i = max(k for k in range(4) if stops[k][0] <= v)
        c = mix(stops[i][1], stops[i + 1][1], (v - stops[i][0]) / (stops[i + 1][0] - stops[i][0]))
        side = smoothstep(.0, .22, u) * smoothstep(1, .78, u) * smoothstep(1.0, .90, v)
        grain = rng.random() + rng.random() - .5  # a grain of one step hides the steps between 8-bit colors
        return bytes(int(clamp(q + grain, 0, 255)) for q in mix(BACK, c, side))
    path = s._temp / "Painted Sky.png"
    png(path, size, size, [b"".join(color((i + .5) / size, 1 - (j + .5) / size) for i in range(size)) for j in range(size)])
    s.tool("image_add", name="Painted Sky Colors", path=str(path))
    s.material("Painted Sky", (0, 0, 0), 1, 1, emissive=[.80, .80, .80], ior=1.0)  # black metal reflects nothing, so no shadow shows on it
    s.tool("build_steps", label="Sky", steps=[{"op": "material.texture", "materialID": "Painted Sky", "channel": "emissive", "imageID": "Painted Sky Colors"}])
    f = unit((-eye[0], -eye[1], -eye[2])); right = unit(cross(f, (0, 1, 0))); up, m = cross(right, f), Mesh()
    def far(i, j):
        a, b = (i / 12 - .5) * 2.3, (j / 8 - .5) * 1.5
        return tuple(46 * (f[k] * cos(a) * cos(b) + right[k] * sin(a) * cos(b) + up[k] * sin(b)) for k in range(3))
    m.grid([[far(i, j) for i in range(13)] for j in range(9)])
    m.corner_uvs = lambda: (w for j in range(8) for i in range(12) for a, b in ((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)) for w in (a / 12, 1 - b / 8))
    s.mesh("Painted Sky", m, "Painted Sky")


def build(s):
    s.triangles, s.copies = {}, {}
    s.tool("scene_new", template="empty", name="Village Game Set")
    s.width, s.height, s.spp, s.bounces, s.denoise = 2560, 1600, 256, 6, True
    s.usdz_animation = False
    s.tool("image_add", name="Village Palette Colors", cellSize=4, colors=palette())
    s.material("Village Palette", (1, 1, 1), .85)
    s.material("Warm Light", (.3, .3, .3), .5, emissive=[.95, .82, .6])
    s.material("Clear Water", (1, 1, 1), .14)
    s.tool("build_steps", label="Palette", steps=[
        *({"op": "material.texture", "materialID": m, "channel": "baseColor", "imageID": "Village Palette Colors"} for m in ("Village Palette", "Warm Light", "Clear Water")),
        {"op": "material.texture", "materialID": "Warm Light", "channel": "emissive", "imageID": "Village Palette Colors"}])
    island(s); stream(s); paving_stones(s); meadow(s)
    village(s); people(s); game_ready(s)
    s.tool("environment_set", preset="daylight", backgroundColor=[.72, .45, .31], exposureStops=.28, ambientIntensity=.68, hdriVisibleInBackground=False)
    s.tool("object_add_light", name="Evening Sun", kind="directional", position=list(SUN), target=[0, 0, 0], intensity=5.6, color=[1, .74, .44], castsShadows=True)
    for name, (x, z), turn in (("Lantern Glow", (2.45, -1.0), 190), ("Lantern Glow 2", (7.05, 2.75), 160), ("Lantern Glow 3", (-3.75, 3.35), -20)):
        a = turn * pi / 180
        s.tool("object_add_light", name=name, kind="point", position=[x + .54 * cos(a), ground(x, z) + 1.62, z - .54 * sin(a)], intensity=2.6, range=3.6, color=[1, .52, .18], castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="neutral")
    backdrop(s, EYE)
    camera(s, "Village View", EYE, (.1, .38, 0), 47.5)
