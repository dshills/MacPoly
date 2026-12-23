"""A dojo at night: a Damascus katana on its stand, a suit of armour, a globe and candles in front of a tokonoma."""
from kit import *
from scenes.parts_japan import *


def katana(blade=1.05, sori=.045):
    """Lies along X with its edge up and the hilt at -X. Slots: 0 blade, 1 polished edge, 2 gold, 3 lacquer, 4 silk, 5 ray skin."""
    m, hilt = Mesh(), .30
    total = blade + hilt
    def y(x): return -sori * ((x - .3 * blade) / (total * .55)) ** 2
    n, rows = 36, []
    for i in range(n + 1):
        t = i / n
        x, k = blade * t, 1 - .28 * t
        tip = clamp((t - .955) / .045)
        w, h = .0040 * k * (1 - tip * .85), .030 * k
        top = h * (1 - .93 * tip ** 1.6)
        rows.append([(x, y(x) + b, a) for a, b in ((0, 0), (w * .8, .0025), (w, h * .33 * (1 - tip * .6)), (w * .55, max(.003, top * .68)), (0, max(.004, top)), (-w * .55, max(.003, top * .68)), (-w, h * .33 * (1 - tip * .6)), (-w * .8, .0025))])
    for j in range(8):
        m.grid([[r[j], r[(j + 1) % 8]] for r in rows], slot=1 if j in (3, 4) else 0, flip=True)
    m.join(sweep([(x, y(x) - .003, 0) for x in (0, .012, .024)], [(a * .0075, b * .02 + .018) for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))], 2))
    ring = [(.041 * cos(tau * i / 48) * (1 + .06 * cos(4 * tau * i / 48)), .044 * sin(tau * i / 48) * (1 + .06 * cos(4 * tau * i / 48))) for i in range(48)]
    m.join(prism([(a * .92, b * .92) for a, b in ring], .0045, 2, True).join(prism(ring, .007, 2, True, [(a * .86, b * .86) for a, b in ring])), (-.006, y(0) + .016, 0), (0, 90, 0))
    for k in range(8):
        a = tau * k / 8
        m.join(sphere(.0055, 10, 6, 2), (-.006, y(0) + .016 + .029 * sin(a), .029 * cos(a)), scale=(.9, 1, 1))
    def oval(size, slot, a, b):
        path = [(-.012 - hilt * lerp(a, b, i / 14), y(-.012 - hilt * lerp(a, b, i / 14)) + .015, 0) for i in range(15)]
        return sweep(path, [(size * .62 * cos(tau * i / 20), size * sin(tau * i / 20)) for i in range(20)], slot, crisp=False)
    m.join(oval(.0195, 5, 0, 1)).join(oval(.0212, 2, 0, .07)).join(oval(.0216, 2, .94, 1.02))
    turns = 11
    for sign in (-1, 1):
        for phase in (0, pi):
            path, ups = [], 84
            for i in range(ups + 1):
                t = lerp(.07, .94, i / ups)
                x, a = -.012 - hilt * t, sign * pi * turns * i / ups + phase
                lift = .0012 * sign * sin(2 * a)
                path.append((x, y(x) + .015 + (.0208 + lift) * sin(a), (.0133 + lift) * cos(a)))
            m.join(tube(path, .0032, 4, 4))
    return m


def scabbard(length_x=1.08, sori=.045):
    """Slots as katana()."""
    m = Mesh()
    def y(x): return -sori * ((x - .3 * 1.05) / (1.35 * .55)) ** 2
    def part(a, b, size, slot, n=20):
        return sweep([(x, y(x), 0) for x in (lerp(a, b, i / n) for i in range(n + 1))], [(size * .66 * cos(tau * i / 24), size * sin(tau * i / 24)) for i in range(24)], slot, crisp=False)
    m.join(part(0, length_x, .021, 3)).join(part(-.004, .022, .0225, 2, 2)).join(part(length_x - .05, length_x + .004, .0222, 2, 3)).join(part(.17, .185, .0226, 2, 2))
    for i in range(7): m.join(torus(.0215, .0036, 14, 4, 4), (.15 + .0075 * i, y(.15), 0), (0, 0, 90), (1, 1, .7))
    for k, (dx, drop) in enumerate(((.05, .11), (.09, .15))):
        cord = curve([(.16, y(.16) - .018, .012), (.16 + dx * .5, -.02 - drop * .7, .024), (.16 + dx * 1.5, -.02 - drop, .02), (.16 + dx * 2.6, -.02 - drop * .55, .02), (.16 + dx * 3.2, y(.4) - .016, .012)], 7)
        m.join(tube(cord, .0036, 7, 4))
    return m


def sword_stand(width=.62, height=.40):
    """Holds a blade above and its scabbard below. Slots: 0 lacquer, 1 gold."""
    m, h = Mesh(), height
    outline = [(-.055, 0), (.055, 0), (.05, .02), (.022, .05), (.02, h * .40), (.062, h * .41), (.078, h * .52), (.066, h * .53), (.054, h * .455), (.022, h * .455), (.02, h * .80), (.058, h * .81), (.076, h * .96), (.064, h * .97),
               (.048, h * .865), (.018, h * .865), (.012, h * .95), (-.018, h * .98), (-.03, h * .9), (-.026, .05), (-.05, .02)]
    for x in (-1, 1):
        m.join(prism(outline, .024, 0), (x * width / 2, .022, 0), (0, -90, 0))
        m.join(box(.07, .024, .19, .006, 2, 0), (x * width / 2, 0, .0))
        m.join(disc(.014, .03, 20, 1), (x * width / 2, h * .66, -.0), (0, 90, 0))
    m.join(box(width, .022, .04, .004, 1, 0), (0, h * .30, -.005)).join(box(width, .03, .05, .005, 1, 0), (0, .03, 0))
    m.join(disc(.02, .012, 28, 1), (0, h * .328, .018))
    return m


def armour():
    """A seated suit of armour on its chest, about 1.55 tall, facing +Z.
    Slots: 0 black lacquer, 1 red silk, 2 gold, 3 iron mask, 4 chest wood, 5 dark cloth."""
    m = Mesh()
    m.join(box(.50, .44, .44, .02, 2, 4))
    for x in (-1, 1): m.join(box(.05, .45, .455, .008, 1, 0), (x * .2, 0, 0))
    m.join(box(.52, .05, .46, .01, 1, 0), (0, .42, 0)).join(disc(.07, .02, 32, 2), (0, .24, .225))
    # Trunk: rows of laced plates.
    def band(y, a, b, h, flare, slot=0, turn=1.0, start=0.0):
        n = 32
        rows = []
        for up, out in ((0, flare + .008), (.004, flare + .012), (h * .5, flare * .5 + .008), (h * .92, .004), (h, 0), (h, -.012)):
            rows.append([((a + out) * sin(start + tau * turn * (i / n - .5)), y + up, (b + out) * cos(start + tau * turn * (i / n - .5))) for i in range(n + 1)])
        m.grid(rows, slot=slot)
    def lacing(y, a, b, h, count, turn=1.0, tones=(1,)):
        for i in range(count):
            t = tau * turn * ((i + .5) / count - .5)
            p = ((a + .012) * sin(t), y, (b + .012) * cos(t))
            m.join(box(.0125, h, .005, slot=tones[i % len(tones)]), p, (0, t * 180 / pi, 0))
    for i in range(6):
        y = .72 + i * .062
        a = .175 + .022 * sin(pi * i / 5) + .006 * i
        band(y, a, a * .72, .066, .010)
        lacing(y + .012, a + .004, a * .72 + .004, .04, 26)
    m.join(lathe([(.17, 0), (.185, .006), (.185, .03), (.17, .036)], 44, 2), (0, .71, 0), scale=(1.02, 1, .74))
    m.join(sweep(curve([(-.19, 1.09, .12), (-.1, 1.05, .155), (0, 1.035, .165), (.1, 1.05, .155), (.19, 1.09, .12)], 5), rect(.012, .03), 2))
    for x in (-1, 1): m.join(sweep(curve([(x * .13, 1.07, .13), (x * .15, 1.16, .06), (x * .14, 1.15, -.06), (x * .12, 1.05, -.13)], 5), rect(.06, .016), 0))
    m.join(sphere(.15, 28, 14, 5), (0, 1.07, 0), scale=(1.0, .55, .72))
    # Skirt panels.
    for k in range(7):
        t = tau * (k / 7)
        for j in range(4):
            y, out = .665 - j * .056, .19 + j * .020
            plate = Mesh().join(box(.150 + j * .006, .058, .009))
            plate.join(box(.150 + j * .006, .007, .012, slot=2 if j == 3 else 1), (0, 0, .001))
            for i in range(6): plate.join(box(.007, .040, .004, slot=1), (-.058 + .0232 * i, .014, .006))
            m.join(plate, (out * 1.05 * sin(t), y, out * .82 * cos(t)), (-14, t * 180 / pi, 0))
    # Shoulder guards.
    for x in (-1, 1):
        for j in range(6):
            y, out = 1.075 - j * .047, .235 + j * .012
            plate = Mesh()
            plate.grid([[(.125 * u, v, .035 * (1 - u * u)) for u in (i / 5 - 1 for i in range(11))] for v in (0, .05)], slot=0)
            plate.grid([[(.125 * u, v, .035 * (1 - u * u) + .003) for u in (i / 5 - 1 for i in range(11))] for v in (0, .008)], slot=2 if j in (0, 5) else 1)
            for i in range(8):
                u = -.85 + 1.7 * i / 7
                plate.join(box(.007, .032, .004, slot=1), (.125 * u, .012, .035 * (1 - u * u) + .002))
            m.join(plate, (x * out, y, .0), (-10, x * 82, 0))
    # Sleeves and gloves.
    for x in (-1, 1):
        m.join(tube(curve([(x * .21, 1.05, 0), (x * .275, .88, .05), (x * .235, .70, .15), (x * .17, .60, .20)], 6), [.062 - .0014 * i for i in range(19)], 18, 5))
        for j in range(4): m.join(box(.055, .10, .008, .003, 1, 0), (x * .236 + .016 * (j - 1.5), .69 - .012 * j, .195 + .003 * j), (28, x * -20, 0))
    # Mask and helmet.
    face = sphere(.092, 40, 24, 3)
    def shape(x, y, z):
        if z > 0:
            nose = .026 * exp(-((x / .014) ** 2)) * smoothstep(.035, -.012, y) * smoothstep(-.034, -.016, y)
            brow = .010 * exp(-((y - .030) / .010) ** 2) * smoothstep(.07, .02, abs(x))
            eye = -.016 * exp(-(((abs(x) - .034) / .017) ** 2) - ((y - .010) / .009) ** 2)
            mouth = -.012 * exp(-((x / .030) ** 2) - ((y + .046) / .008) ** 2)
            z += nose + brow + eye + mouth
        return (x * (1 - .25 * smoothstep(0, -.09, y)), y * 1.12, z)
    m.join(face.bend(shape), (0, 1.235, .045))
    for x in (-1, 1): m.join(tube(curve([(x * .008, 1.207, .150), (x * .03, 1.200, .146), (x * .052, 1.186, .126)], 4), [.0065, .007, .0068, .0062, .0056, .005, .004, .003, .001], 8, 5))
    m.join(lathe([(.085, 0), (.10, .012), (.105, .03), (.095, .045)], 32, 0), (0, 1.115, .03))
    bowl, ribs = [], 24
    for j in range(9):
        a = pi / 2 * j / 8
        bowl.append([(.132 * cos(a) * (1 + .022 * abs(cos(ribs / 2 * tau * i / 96)) ** 8) * cos(-tau * i / 96), .128 * sin(a), .150 * cos(a) * (1 + .022 * abs(cos(ribs / 2 * tau * i / 96)) ** 8) * sin(-tau * i / 96)) for i in range(96)])
    helmet = Mesh()
    helmet.grid(bowl[:-1], True, 0)
    helmet.join(lathe([(0, .118), (.034, .122), (.036, .128), (.024, .133), (.022, .143), (.012, .148), (0, .148)], 28, 2))
    helmet.join(lathe([(.134, -.010), (.139, -.004), (.139, .010), (.134, .016)], 56, 2), scale=(1, 1, 1.13))
    visor = [[((.134 + .055 * v * (1 - .3 * abs(u))) * sin(u * 1.05), -.004 - .022 * v * v, (.150 + .062 * v) * cos(u * 1.05)) for u in (i / 10 - 1 for i in range(21))] for v in (0, .33, .66, 1)]
    helmet.grid(visor, slot=0, flip=True)
    helmet.grid([[(p[0], p[1] - .004, p[2]) for p in row] for row in visor], slot=1)
    helmet.join(tube(visor[-1], .0035, 8, 2))
    for j in range(5):
        r, y = .140 + .021 * j, -.012 - .030 * j
        arc = [pi * (.33 + 1.34 * i / 24) for i in range(25)]
        helmet.grid([[((r + o) * sin(a), y + h, (r * 1.08 + o) * cos(a)) for a in arc] for h, o in ((-.034, .020), (0, 0))], slot=0)
        helmet.grid([[((r + o) * sin(a), y + h, (r * 1.08 + o) * cos(a)) for a in arc][::-1] for h, o in ((-.034, .018), (0, -.002))], slot=5)
        helmet.join(tube([((r + .020) * sin(a), y - .034, (r * 1.08 + .020) * cos(a)) for a in arc], .003, 6, 2 if j == 4 else 1))
    for x in (-1, 1):
        helmet.join(prism([(0, 0), (.055, .006), (.066, .05), (.04, .075), (0, .06)], .006, 0), (x * .128, -.045, .085), (0, x * 58, 0), (x, 1, 1))
        horn = curve([(.018, .012), (.075, .055), (.115, .15), (.112, .27)], 7)
        back = curve([(.112, .27), (.088, .16), (.052, .085), (.0, .045)], 7)
        helmet.join(prism([(0, .006), *horn, *back[1:]], .006, 2), (0, .015, .172), (-10, 0, 0), (x, 1, 1))
    helmet.join(disc(.030, .012, 32, 2), (0, .045, .178), (-10, 0, 0))
    m.join(helmet, (0, 1.295, .02))
    return m


def globe(radius=.30):
    """Slots: 0 sea, 1 land, 2 brass."""
    around, rings = 64, 32
    def land(p): return .02 if abs(p[1]) > .955 else fbm(p[0] * 1.6 + 3, p[1] * 1.9, p[2] * 1.6, 3, 21, .55) - .06
    grid = [[(cos(lat) * sin(lon), sin(lat), cos(lat) * cos(lon)) for lon in (tau * i / around for i in range(around))] for lat in (pi * (j / rings - .5) for j in range(1, rings))]
    m, ids, value, step = Mesh(), [], [], .48 * pi / rings
    for row in grid:
        ids.append([])
        for p in row:
            v, (a, b) = land(p), frame(p)
            slope = tuple((land(unit(add(p, mul(d, .01)))) - v) / .01 for d in (a, b))
            steep = slope[0] ** 2 + slope[1] ** 2
            move = add(mul(a, -v * slope[0] / (steep + 1e-9)), mul(b, -v * slope[1] / (steep + 1e-9)))
            if length(move) < step * max(.3, hypot(p[0], p[2])): p, v = unit(add(p, move)), 0.0
            ids[-1].append(m.point(mul(p, radius)))
            value.append(v)
    def cell(*f): m.face(f, int(sum(value[i] for i in f) > 0), True)
    for r0, r1 in zip(ids, ids[1:]):
        for i in range(around):
            k = (i + 1) % around
            q = (r0[i], r0[k], r1[k], r1[i])
            if min(value[c] for c in q) >= 0 or max(value[c] for c in q) <= 0: cell(*q)
            elif value[q[0]] * value[q[2]] == 0 and value[q[1]] * value[q[3]] < 0: cell(*q[:3]); cell(q[0], *q[2:])
            else: cell(*q[1:]); cell(q[3], *q[:2])
    for y, row in ((-radius, ids[0]), (radius, ids[-1])):
        pole = m.point((0, y, 0))
        for i in range(around):
            k = (i + 1) % around
            m.face((row[k], row[i], pole) if y < 0 else (row[i], row[k], pole), 1, True)
    for lat in (-60, -30, 0, 30, 60): m.join(torus(radius * 1.0015 * cos(lat * pi / 180), .0009, 40, 3, 2), (0, radius * 1.0015 * sin(lat * pi / 180), 0))
    return m


def globe_stand(radius=.30, height=.78):
    """Slots: 0 wood, 1 brass. The globe's centre is at `height`."""
    m, r, h = Mesh(), radius, height
    m.join(lathe([(r * 1.10, 0), (r * 1.32, 0), (r * 1.34, .008), (r * 1.34, .024), (r * 1.32, .032), (r * 1.10, .032), (r * 1.10, 0)], 64, 0), (0, h - .016, 0))
    m.join(lathe([(r * 1.12, .032), (r * 1.30, .032), (r * 1.30, .035), (r * 1.12, .035)], 64, 1), (0, h - .016, 0))
    for k in range(4):
        a = tau * (k + .5) / 4
        c, s = cos(a), sin(a)
        leg = curve([(r * 1.2, h - .02), (r * 1.18, h * .72), (r * .72, h * .42), (r * .9, h * .16), (r * 1.18, .02)], 6)
        m.join(tube([(q * c, y, q * s) for q, y in leg], [.02 + .008 * sin(pi * i / 24 * 3) ** 2 for i in range(25)], 10, 0))
        m.join(sphere(.026, 18, 10, 1), (r * 1.18 * c, .022, r * 1.18 * s))
        m.join(tube([(0, h * .42, 0), (r * .74 * c, h * .42, r * .74 * s)], .012, 10, 0))
    m.join(lathe([(0, h * .36), (.02, h * .37), (.045, h * .40), (.05, h * .43), (.03, h * .47), (.014, h * .5), (.012, h - r * 1.06), (0, h - r * 1.06)], 28, 1))
    circle = [(r * 1.07 * cos(t), h + r * 1.07 * sin(t), 0) for t in (tau * i / 64 for i in range(64))]
    m.join(tube(circle, .007, 6, 1, closed=True))
    axis = unit((sin(.41), cos(.41), 0))
    for e in (-1, 1): m.join(sphere(.014, 14, 8, 1), add((0, h, 0), mul(axis, e * r * 1.09)))
    return m


def scroll(w=.82, h=1.55):
    """A hanging scroll with an ink landscape. Slots: 0 brocade, 1 paper, 2 pale ink, 3 dark ink, 4 red, 5 roller."""
    m = Mesh()
    def quad(x0, y0, x1, y1, z, slot): m.face([m.point(p) for p in ((x0, y0, z), (x1, y0, z), (x1, y1, z), (x0, y1, z))], slot)
    quad(-w / 2, 0, w / 2, h, 0, 0)
    a, b0, b1 = w * .40, h * .16, h * .80
    quad(-a, b0, a, b1, .002, 1)
    m.join(box(w * 1.0, .012, .006, slot=4), (0, b0 - .03, .002)).join(box(w, .012, .006, slot=4), (0, b1 + .018, .002))
    def ridge(base, tall, seed, slot, z, x0=-1, x1=1):
        top = [(a * lerp(x0, x1, i / 60), base + tall * (ridged(lerp(x0, x1, i / 60) * 1.3 + seed, seed, 0, 5, seed) ** 1.4) * sin(pi * clamp(i / 60 * .96 + .02)) ** .6) for i in range(61)]
        for (x2, y2), (x3, y3) in zip(top, top[1:]): m.face([m.point(p) for p in ((x2, base - .10 * (y2 - base), z), (x3, base - .10 * (y3 - base), z), (x3, y3, z), (x2, y2, z))], slot)
    m.join(disc(.075, .001, 48, 4), (a * .38, h * .67, .003))
    ridge(h * .42, h * .30, 3, 2, .004, -.95, .7)
    ridge(h * .33, h * .20, 8, 3, .006, -.98, .15)
    ridge(h * .27, h * .10, 5, 2, .008, .1, .97)
    trunk = curve([(-a * .72, h * .19, .010), (-a * .60, h * .27, .010), (-a * .66, h * .34, .010), (-a * .46, h * .42, .010)], 6)
    m.join(tube(trunk, [.010 - .0004 * i for i in range(19)], 6, 3).bend(lambda x, y, z: (x, y, .010 + (z - .010) * .1)))
    rng = random.Random(2)
    for cx, cy, r in ((-.46, .43, .075), (-.62, .385, .06), (-.30, .40, .05), (-.74, .335, .045)):
        for _ in range(34):
            p, q = a * cx + rng.gauss(0, r), h * cy + rng.gauss(0, r * .28)
            t = rng.uniform(-.5, .5)
            m.face([m.point((p + u * cos(t), q + u * sin(t) + v, .012)) for u, v in ((-.018, 0), (0, -.004), (.018, 0), (0, .005))], 3)
    quad(a * .74, h * .20, a * .86, h * .20 + a * .13, .009, 4)
    for i in range(5): quad(a * .78, h * (.70 - .032 * i), a * (.86 + .02 * (i % 2)), h * (.70 - .032 * i) + .010, .009, 3); quad(a * .81, h * (.688 - .032 * i), a * .83, h * (.715 - .032 * i), .009, 3)
    for x in (-1, 1): quad(x * w * .30 - .012, h * .83, x * w * .30 + .012, h, .003, 1)
    for y, r in ((0, .020), (h, .012)):
        m.join(tube([(-w * .53, y, .006), (w * .53, y, .006)], r, 20, 5))
        for x in (-1, 1): m.join(lathe([(0, 0), (r * 1.25, 0), (r * 1.3, .01), (r * 1.1, .03), (0, .032)], 20, 5), (x * w * .53 if x > 0 else x * w * .53, y, .006), (0, 0, -90 * x))
    m.join(tube([(-w * .25, h, .006), (0, h + .13, 0), (w * .25, h, .006)], .003, 6, 3))
    return m


def table(w=2.1, d=.78, h=.42):
    """A low table with turned-in feet. Slots: 0 wood, 1 gold."""
    m = Mesh().join(planks(w, d, 3, .045, .0015, 3, .004, 1), (0, h, 0))
    for z in (-1, 1): m.join(box(w - .16, .085, .03, .004, 1), (0, h - .13, z * (d / 2 - .07)))
    for x in (-1, 1): m.join(box(.03, .085, d - .16, .004, 1), (x * (w / 2 - .1), h - .13, 0)).join(box(.045, .05, d + .01, .012, 2), (x * (w / 2 + .012), h - .045, 0))
    leg = curve([(0, h - .045), (.012, h * .6), (-.012, h * .25), (.016, 0)], 5)
    for x in (-1, 1):
        for z in (-1, 1):
            path = [(x * (w / 2 - .1 + p), q, z * (d / 2 - .07 + p * .6)) for p, q in leg[::-1]]
            m.join(sweep(path, rect(.07, .07, .008, -.035), up=(1, 0, 0)))
            m.join(box(.078, .035, .078, .004, 1, 1), (path[0][0], 0, path[0][2]))
    for x in (-.55, 0, .55):
        for z in (-1, 1): m.join(disc(.022, .036, 28, 1), (x, h - .088, z * (d / 2 - .07)))
    return m


def build(s):
    s.spp = 560  # dim room, grainy at the usual count
    s.base(drop=["object_add_primitive", "object_add_katana", "object_add_antique_globe", "object_add_ceramic_teapot", "object_add_pillar_candle", "environment_set",
                 "object_add_light", "DojoHeroCam", "configure_post_process"],
           change={"TamahaganeDamascus": dict(patternScale=16, roughness=.24, clearcoat=0),
                   "GiltBronzeTsuba": dict(patternScale=60, roughness=.3, baseColor=[.85, .6, .24, 1]),
                   "UrushiBlackLacquer": dict(roughness=.12),
                   "DojoHinokiTimber": dict(baseColor=[.10, .05, .026, 1], roughness=.42, clearcoat=.15, patternScale=8),
                   "TatamiWovenFloor": dict(baseColor=[.36, .32, .17, 1], surfacePattern="wovenRattan", patternScale=36),
                   "ShojiPlasterWall": dict(baseColor=[.40, .34, .25, 1], surfacePattern="venetianPlaster", patternScale=3, roughness=.9),
                   "AntiqueParchmentGlobe": dict(baseColor=[.20, .26, .24, 1], surfacePattern="none"),
                   "ImperialJadeVessel": dict(subsurface=.4, roughness=.15, baseColor=[.04, .24, .14, 1]),
                   "CandleFlameGlow": dict(emissive=[7, 4, 1.1]),
                   "BeeswaxCandleSSS": dict(baseColor=[.8, .62, .36, 1], roughness=.42),
                   "CrimsonSilkRunner": dict(patternScale=22, baseColor=[.26, .02, .025, 1]),
                   "ScrollSilkDark": dict(baseColor=[.07, .10, .10, 1], surfacePattern="goldFiligree", patternScale=14)})
    s.material("PolishedEdge", (.9, .92, .95), .10, 1.0)
    s.material("NavySilk", (.02, .03, .07), .75)
    s.material("RaySkin", (.7, .66, .56), .7)
    s.material("RedSilk", (.42, .03, .025), .65)
    s.material("MaskIron", (.10, .035, .028), .35, .3)
    s.material("DarkCloth", (.025, .028, .045), .9)
    s.material("LandParchment", (.62, .46, .24), .5)
    s.material("ScrollPaper", (.66, .58, .43), .9)
    s.material("InkPale", (.34, .32, .28), .9)
    s.material("InkDark", (.05, .048, .045), .9)
    s.material("Vermilion", (.55, .06, .03), .7)
    s.material("MatCloth", (.025, .035, .03), .9)
    s.material("MoonPaper", (.62, .66, .72), .9, emissive=[.10, .17, .34])
    s.material("MoonPaperDim", (.55, .6, .68), .9, emissive=[.065, .115, .24])
    s.material("CeilingBoard", (.16, .09, .05), .6, surfacePattern="woodGrain", patternScale=6)
    s.material("Blossom", (.85, .55, .6), .6, doubleSided=True)
    s.material("Ash", (.5, .5, .48), .5)

    # Room.
    mat = tatami(1.9, .95)
    s.mesh("DojoTatamiFloor", mat, ["TatamiWovenFloor", "MatCloth"], (-3.8, 0, -1.92))
    k = 1
    for row in range(6):
        for col in range(5):
            if row == col == 0: continue
            k += 1
            s.instance("DojoTatamiFloor", f"DojoTatamiFloor_{k}", (-3.8 + 1.9 * col + (.95 if row % 2 else 0), 0, -1.92 + .95 * row))
    room = Mesh()
    back = -2.42
    for x in (-3.95, -1.25, 1.25, 3.95): room.join(box(.15, 3.1, .15, .012, 1, 0), (x, 0, back))
    for y, t, d in ((2.12, .13, .17), (2.92, .16, .17), (-.02, .07, .16)): room.join(box(8.2, t, d, .01, 1, 0), (0, y, back))
    room.join(box(2.35, .20, 1.0, .015, 2, 0), (0, 0, back - .45)).join(box(2.5, 3.1, .05, slot=1), (0, 0, back - .95))
    for x in (-1, 1):
        room.join(box(.05, 3.1, .95, slot=1), (x * 1.24, 0, back - .47))
        room.join(box(2.55, .66, .04, slot=1), (x * 2.6, 2.25, back))
        for i in range(17): room.join(box(.022, .56, .03, slot=0), (x * 2.6 + (i / 16 - .5) * 2.4, 2.30, back + .035))
        for y in (2.44, 2.70): room.join(box(2.4, .02, .034, slot=0), (x * 2.6, y, back + .037))
        for e in (-1, 1): room.join(shoji(1.27, 2.02, 4, 8, .36, .05, .04, .014, (0, 2, 3), seed=int(7 + x + 3 * e)), (x * 2.6 + e * .62, .05, back + .02 * e))
    room.join(box(8.4, .05, 6, slot=4), (0, 3.08, back + 2.8))
    for i in range(8): room.join(box(.07, .08, 6, .006, 1, 0), (-3.9 + 1.114 * i, 3.0, back + 2.8))
    s.mesh("DojoBackWall", room, ["DojoHinokiTimber", "ShojiPlasterWall", "MoonPaper", "MoonPaperDim", "CeilingBoard"])
    side = Mesh()
    for i in range(4):
        side.join(box(.15, 3.1, .15, .012, 1, 0), (-2.9 + 1.93 * i, 0, 0))
        if i < 3: side.join(shoji(1.78, 2.02, 6, 8, .36, .05, .04, .014, (0, 2, 3), seed=i + 31), (-1.93 + 1.93 * i, .05, 0))
    for y, t in ((2.12, .13), (-.02, .07)): side.join(box(6, t, .16, .01, 1, 0), (0, y, 0))
    side.join(box(6, .9, .04, slot=1), (0, 2.2, 0))
    s.mesh("DojoLeftWall", side, ["DojoHinokiTimber", "ShojiPlasterWall", "MoonPaper", "MoonPaperDim"], (-4.1, 0, .5), (0, 90, 0))
    s.instance("DojoLeftWall", "DojoRightWall", (4.1, 0, .5), (0, -90, 0))
    s.mesh("TokonomaScroll", scroll(), ["ScrollSilkDark", "ScrollPaper", "InkPale", "InkDark", "Vermilion", "GiltBronzeTsuba"], (-.10, .62, back - .90))

    # Table with the sword.
    s.mesh("TokonomaAltar", table(), ["DojoHinokiTimber", "GiltBronzeTsuba"], (0, 0, -.45))
    top = .42
    runner = heightfield(1.5, .60, lambda x, z: .006 + .0015 * noise(x * 6, z * 6), 24, 10, base=0)
    s.mesh("CrimsonTableRunner", runner, "CrimsonSilkRunner", (0, top, -.45))
    s.mesh("KatanaStand", sword_stand(), ["UrushiBlackLacquer", "GiltBronzeTsuba"], (.02, top + .008, -.45))
    steel = ["TamahaganeDamascus", "PolishedEdge", "GiltBronzeTsuba", "UrushiBlackLacquer", "NavySilk", "RaySkin"]
    s.mesh("MasamuneDamascusKatana", katana(), steel, (-.36, top + .394, -.397), (0, 0, 1))
    s.mesh("KatanaScabbard", scabbard(), steel, (-.44, top + .235, -.392), (0, 0, 1))
    s.mesh("DojoJadeTeapot", teapot(.125, 28, False), ["ImperialJadeVessel", "ImperialJadeVessel", "GiltBronzeTsuba"], (-.82, top, -.28), (0, 24, 0))
    s.mesh("DojoTeaCup", teacup(.05, .055, 18), ["ImperialJadeVessel", "InkDark"], (-.60, top, -.16))
    wax = ["BeeswaxCandleSSS", "DojoLanternIron", "CandleFlameGlow", "GiltBronzeTsuba"]
    s.mesh("AltarCandle_Left", candle(.045, .22, 2, 30), wax, (-.92, top + .008, -.68))
    s.mesh("AltarCandle_Right", candle(.045, .17, 5, 30), wax, (.90, top + .008, -.62))
    s.instance("AltarCandle_Left", "FloorCandle_Left", (-1.62, .010, -.25), (0, 90, 0), 1.25)
    s.instance("AltarCandle_Right", "FloorCandle_Left2", (-1.42, .010, -.05), (0, 40, 0), 1.2)

    s.mesh("NavigatorLibraryGlobe", globe_stand(), ["DojoHinokiTimber", "GiltBronzeTsuba"], (1.62, 0, -1.0), (0, -30, 0))
    s.mesh("GlobeSphere", globe(), ["AntiqueParchmentGlobe", "LandParchment", "GiltBronzeTsuba"], (1.62, .78, -1.0), (0, 40, -23.5))
    s.mesh("SamuraiArmour", half(armour()), ["UrushiBlackLacquer", "RedSilk", "GiltBronzeTsuba", "MaskIron", "DojoHinokiTimber", "DarkCloth"], (-1.62, 0, -1.55), (0, 22, 0), (1.06,) * 3)
    mirrored(s, "SamuraiArmour", "x")

    # Spears on a wall rack and a vase in the alcove.
    rack = Mesh()
    for y in (.55, 1.62): rack.join(box(.86, .07, .05, .008, 1, 0), (0, y, 0)).join(box(.86, .02, .09, .005, 1, 0), (0, y - .02, .04))
    rack.join(box(.86, .05, .16, .008, 1, 0), (0, .02, .06))
    for i in range(4):
        x = -.33 + .22 * i
        rack.join(cylinder(.014, 1.78, 16, .012, slot=(3, 1, 3, 1)[i]), (x, .06, .07))
        for y in (1.40, 1.46, 1.52, 1.72, 1.78): rack.join(cylinder(.0165, .022, 16, slot=2), (x, y, .07))
        rack.join(cylinder(.0165, .05, 16, slot=2), (x, .065, .07))
        blade = [(-.012, 0), (.012, 0), (.02, .06), (.013, .15), (0, .27), (-.013, .15), (-.02, .06)] if i % 2 else [(-.012, 0), (.012, 0), (.016, .1), (.034, .22), (.060, .31), (.022, .27), (-.004, .17), (-.012, .08)]
        rack.join(prism(blade, .006, 4), (x, 1.84, .07))
    s.mesh("SpearRack", rack, ["DojoHinokiTimber", "RedSilk", "GiltBronzeTsuba", "UrushiBlackLacquer", "PolishedEdge"], (2.55, 0, back + .14))
    s.mesh("AlcoveVase", lathe([(0, 0), (.055, 0), *curve([(.06, .01), (.105, .09), (.09, .18), (.038, .25), (.045, .30)], 4), (.038, .30), (.03, .25), (0, .24)], 28, crease=70), "ImperialJadeVessel", (.72, .20, back - .5))
    twig, rng = Mesh(), random.Random(6)
    main = curve([(0, .25, 0), (.03, .42, .02), (.14, .58, .03), (.16, .74, .02), (.30, .86, .04)], 5)
    twig.join(tube(main, [.008 - .0003 * i for i in range(21)], 8))
    for i, d in ((8, (-.14, .12)), (12, (.14, .06)), (15, (-.10, .13))):
        part = curve([main[i], add(main[i], (d[0] * .5, d[1] * .4, .02)), add(main[i], (*d, .03))], 5)
        twig.join(tube(part, [.0045 - .0003 * i for i in range(11)], 6))
        main = main + part
    for _ in range(46):
        c = add(rng.choice(main[8:]), (rng.gauss(0, .012), rng.gauss(0, .012), rng.gauss(0, .012)))
        u, v = frame((rng.uniform(-1, 1), rng.uniform(-.2, 1), rng.uniform(0, 1.4)))
        for q in range(5):
            a = tau * q / 5
            o, w = add(mul(u, cos(a)), mul(v, sin(a))), add(mul(u, -sin(a)), mul(v, cos(a)))
            twig.face([twig.point(add(c, add(mul(o, .017 * e), mul(w, .017 * f)))) for e, f in ((.05, 0), (.6, -.42), (1, 0), (.6, .42))], 1, True)
    s.mesh("AlcoveBranch", twig, ["DojoHinokiTimber", "Blossom"], (.72, .20, back - .5))

    s.tool("environment_set", preset="keyFillRim", backgroundColor=[.01, .014, .02], exposureStops=0, ambientIntensity=.22, hdriRotationDegrees=70, hdriBackgroundBlur=.4, hdriVisibleInBackground=False)
    s.tool("add_area_light", name="BladeSpecKeySoftbox", position=[-1.2, 2.6, 1.5], target=[-.1, .65, -.5], color=[1, .80, .58], intensity=9, width=1.4, height=.8, castsShadows=True)
    s.tool("add_area_light", name="BladeStrip", position=[.2, 2.0, 2.4], target=[0, .8, -.4], color=[.95, .95, 1], intensity=5, width=2.6, height=.35, castsShadows=True)
    s.tool("add_area_light", name="MoonlitShojiRim", position=[3.6, 1.9, -.2], target=[-.1, .7, -.8], color=[.36, .56, 1], intensity=9, width=1.6, height=1.8, castsShadows=True)
    s.tool("add_area_light", name="AlcoveLight", position=[0, 2.75, back - .1], target=[-.05, 1.2, back - .9], color=[1, .74, .45], intensity=4, width=1.4, height=.2, castsShadows=True)
    s.tool("object_add_light", name="WarmCandleGlow_L", kind="point", position=[-1.30, .72, -.40], color=[1, .58, .2], intensity=1.6, range=4, castsShadows=True)
    s.tool("object_add_light", name="WarmCandleGlow_R", kind="point", position=[.98, .76, -.55], color=[1, .58, .2], intensity=1.0, range=4, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="kodak2383", filmGrain=.03, anamorphicGlare=.06, chromaticAberration=0, vignetteIntensity=.28, bloomIntensity=.25)
    s.tool("object_add_camera", name="DojoHeroCam", position=[.22, 1.22, 2.55], target=[.0, .84, -.9], focalLengthMM=30, setActive=True)
    s.fstop, s.focus = 5.6, 2.95
