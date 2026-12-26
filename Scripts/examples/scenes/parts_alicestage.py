"""Alice's own stage: a round marble terrace in the Queen's garden, early in the morning.

Somebody has begun to paint the white roses of the big hedge arch red, as in Carroll's book, and has left the pot behind.
The garden faces a camera at the front right of her, turned by TURN. Color, mist and distance are painted into the points."""
import random
from math import sin, cos, pi, tau, sqrt, radians, atan2
from scenes import parts_fighter as F
from scenes.parts_fighter import rgb, mix, lerp, smoothstep, noise, fbm, unit, add, sub, mul, cross, dot, length, clamp, tube, lathe, torus, rotate, put, Paint

TURN = -21.5
POT, HAZE = (1.02, .001, -.62), .22  # where the paint stands, and how far the arch lies in the morning mist
MIST, CREAM, ROSE, SAGE, BRASS = (rgb(c) for c in ("#e9edcf", "#f3e6d2", "#cf8f84", "#a9b79a", "#c9963c"))
DEEP, LEAF, FRESH, SUNNY = (rgb(c) for c in ("#123a2c", "#2c6b3f", "#5c9a48", "#b9c95e"))
WHITE, BLUSH, RED, WINE = (rgb(c) for c in ("#fff6ea", "#e6c4b4", "#a8101f", "#5a0714"))
LOOK = {  # name: kind, settings of the drawn look
    "Garden Marble": ("stone", dict(line=.8, innerLine=.25, paper=.15, speckle=0, shadowColor=[.44, .36, .52], accentColor=[.36, .28, .42], receivedShadow=1, contact=1, contactSize=.05, lampLight=0)),
    "Garden Lawn": ("scenery", dict(line=0, innerLine=0, rim=0, shadowColor=[.42, .58, .62], receivedShadow=1, lampLight=0)),
    "Garden Leaf": ("scenery", dict(line=0, innerLine=0, rim=.1, shadowColor=[.40, .58, .60], accentColor=[.24, .40, .46])),
    "Garden Rose": ("cloth", dict(line=.25, innerLine=.30, innerTint=1, inkColor=[.20, .05, .07], paper=0, foldShade=.6, foldSize=.02, shadowColor=[.80, .62, .66], accentColor=[.6, .42, .5])),
    "Garden Wood": ("wood", {}), "Garden Metal": ("metal", {}), "Garden Tin": ("cloth", dict(line=.7, paper=0, folds=0, shadowColor=[.60, .58, .66])), "Garden Paint": ("cloth", dict(line=.6, paper=0, folds=0)),
    "Garden Far": ("flat", dict(line=0, innerLine=0, rim=0, paper=0, contact=0)),
}


def materials(s):
    for name, (kind, more) in LOOK.items():
        s.material(name, (1, 1, 1), .8, 0, doubleSided=True)
        s.tool("material_anime", materials=[name], action="set", preset=kind, **more)


def slab(m, r0, r1, a0, a1, color, seed, gap=.006, top=.0, vein=1.0):
    """One piece of a round floor, with a small round edge and veins in its color."""
    nr, na = max(3, int((r1 - r0) / .020)), max(3, int((a1 - a0) * r1 / .022))
    rnd = random.Random(seed); tone, turn, ox = rnd.uniform(.90, 1.04), rnd.uniform(0, 3), rnd.uniform(0, 90)
    rows = []
    for i in range(nr + 3):
        row = []
        for j in range(na + 3):
            u, v = clamp((i - 1) / nr), clamp((j - 1) / na)
            edge = i in (0, nr + 2) or j in (0, na + 2)
            r = lerp(r0 + gap, r1 - gap, u); a = lerp(a0 + gap / max(r, .05), a1 - gap / max(r, .05), v)
            x, z = r * sin(a), r * cos(a)
            p, q = x * cos(turn) + z * sin(turn), z * cos(turn) - x * sin(turn)
            line = abs(noise(p * .9 + .7 * fbm(p * 1.6, q * 1.6, ox, 3), q * 2.1 + ox + .5 * p, seed * .7)) + .03 * noise(p * 9, q * 9, ox)
            c = mix(color, mul(color, .80), .55 * smoothstep(.2, .7, fbm(x * 1.5, z * 1.5, ox, 3) + .3))
            c = mix(c, mix(mul(color, .52), ROSE, .4), vein * smoothstep(-.25, .35, fbm(p, q, ox + 5, 2)) * (.62 * smoothstep(.035, .0, line) + .22 * smoothstep(.13, .02, line)))
            m.now = mul(c, tone * (.72 if edge else 1))
            row.append(m.point((x, top - (.012 if edge else 0), z)))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for j in range(len(a) - 1): m.face((a[j], b[j], b[j + 1], a[j + 1]), 0, True)


def terrace():
    m = Paint(CREAM)
    for k in range(8):  # the heart of the floor: a rose with eight petals between cream
        a = tau * (k + .5) / 8
        slab(m, .0, .62, a, a + tau / 8, ROSE if k % 2 else CREAM, 10 + k)
    for k in range(16): slab(m, .70, 1.38, tau * (k + .5) / 16, tau * (k + 1.5) / 16, CREAM if k % 2 else SAGE, 30 + k)
    for k in range(24): slab(m, 1.38, 1.62, tau * k / 24, tau * (k + 1) / 24, ROSE, 60 + k, vein=.6)
    for k in range(20): slab(m, 1.62, 2.50, tau * (k + .3) / 20, tau * (k + 1.3) / 20, CREAM, 90 + k)
    for k in range(28): slab(m, 2.50, 3.30, tau * (k + .4) / 28, tau * (k + 1.4) / 28, mix(CREAM, SAGE, .35 * (k % 3 == 0)), 120 + k)
    for k in range(32): slab(m, 3.30, 3.62, tau * k / 32, tau * (k + 1) / 32, ROSE, 160 + k, vein=.6)
    m.now = mul(CREAM, .8)
    m.join(lathe([(3.60, -.004), (3.68, -.02), (3.70, -.05), (3.66, -.085), (3.62, -.10), (3.62, -.20)], 160))
    base = len(m.faces); m.now = mul(ROSE, .35)
    c = [m.point((3.61 * sin(tau * k / 96), -.009, 3.61 * cos(tau * k / 96))) for k in range(96)]; o = m.point((0, -.009, 0))
    for k in range(96): m.face((o, c[k], c[(k + 1) % 96]), 0, True)
    return m


def inlay():
    m = Paint(BRASS)
    for r in (.66, 1.38, 2.50):
        ring = [[((r + d) * sin(tau * k / 160), .0015, (r + d) * cos(tau * k / 160)) for k in range(160)] for d in ((-.032, .032) if r < 1 else (-.007, .007))]
        m.grid(ring, True, 0, True)
    return m


def leaf(m, p, out, size, color, rnd):
    """A folded leaf that lies almost flat on the clipped hedge."""
    n = unit(add(out, (rnd.uniform(-.55, .55), rnd.uniform(-.35, .75), rnd.uniform(-.55, .55))))
    side = unit(cross(n, (rnd.uniform(-1, 1), rnd.uniform(-1, 1), rnd.uniform(-1, 1)))); along = cross(side, n)
    w, l = size * .30, size
    m.now = mul(color, .82); a = m.point(sub(p, mul(along, l * .5))); m.now = color
    b = m.point(add(add(p, mul(side, w)), mul(n, size * .10))); d = m.point(add(sub(p, mul(side, w)), mul(n, size * .10)))
    m.now = mix(color, SUNNY, .25); c = m.point(add(add(p, mul(along, l * .5)), mul(n, size * .06)))
    m.face((a, b, c), 0, False); m.face((a, c, d), 0, False)


def green(p, out, rnd, far=0.0, low=0.0, high=3.5):
    """The color of a leaf: deep below, sunny on top and toward the morning light on the right."""
    sun = clamp(.30 + .45 * out[1] + .30 * out[0] + .30 * (p[1] - low) / (high - low) + .9 * noise(p[0] * 1.7, p[1] * 1.7, p[2] * 1.7) + rnd.uniform(-.16, .16))
    c = mix(DEEP, LEAF, smoothstep(.0, .4, sun)); c = mix(c, FRESH, smoothstep(.35, .75, sun)); c = mix(c, SUNNY, .65 * smoothstep(.72, 1.05, sun))
    return mix(c, MIST, far)


OPEN, TOP, WALL, SPAN = 1.42, 2.02, 2.05, 2.05  # half the opening, where its round part begins, height of the hedge, half the outer arch


def inner(x): return TOP + sqrt(max(0, OPEN ** 2 - x * x)) if abs(x) < OPEN else -.16
def outer(x): return max(WALL + .05 * sin(2.1 * x), TOP + .12 + sqrt(max(0, SPAN ** 2 - x * x)) if abs(x) < SPAN else 0)


def arch(z=-4.7, deep=.9, wide=6.5, seed=3, count=15000, far=0.0, size=.085):
    rnd = random.Random(seed); m = Paint(mix(DEEP, MIST, far))
    xs = [-wide + 2 * wide * i / 120 for i in range(121)]
    for front in (z + deep / 2 - .05, z - deep / 2 + .05):
        for low, high in ((-wide, -OPEN), (-OPEN, OPEN), (OPEN, wide)):
            line = [lerp(low, high, i / 40) for i in range(41)]
            m.grid([[(x, lerp(inner(min(max(x, low + 1e-4), high - 1e-4)), outer(x) - .13, t / 6), front) for x in line] for t in range(7)], False, 0, True)
    edge = [(-OPEN, -.16), *[(-OPEN * cos(pi * k / 40), TOP + OPEN * sin(pi * k / 40)) for k in range(41)], (OPEN, -.16)]
    m.grid([[(x * 1.02, y + .02, zz) for x, y in edge] for zz in (z - deep / 2, z + deep / 2)], False, 0, True)
    m.grid([[(x, outer(x) - .13, zz) for x in xs] for zz in (z - deep / 2, z + deep / 2)], False, 0, True)
    made = 0
    while made < count:
        part = rnd.random()
        if part < .72:
            x, y = rnd.uniform(-wide, wide), rnd.uniform(-.16, 4.2)
            if not inner(x) < y < outer(x): continue
            soft = min(1, (outer(x) - y) / .16); out = unit((0, 1 - soft, .35 + soft)); p = (x, y, z + deep / 2 - .10 * (1 - soft))
        elif part < .88:
            k = rnd.random()
            if k < .42: x, y, out = -OPEN, k / .42 * (TOP + .16) - .16, (1, 0, .3)
            elif k < .84: x, y, out = OPEN, (k - .42) / .42 * (TOP + .16) - .16, (-1, 0, .3)
            else: a = rnd.uniform(0, pi); x, y, out = OPEN * cos(a), TOP + OPEN * sin(a), (-cos(a), -sin(a), .3)
            p = (x, y, z + rnd.uniform(-.5, .5) * deep)
        else:
            x = rnd.uniform(-wide, wide); p, out = (x, outer(x), z + rnd.uniform(-.5, .5) * deep), (0, 1, .2)
        bump = .05 * noise(p[0] * 3, p[1] * 3, p[2] * 3) + rnd.uniform(-.02, .05)
        out = unit(out); leaf(m, add(p, mul(out, bump)), out, size * rnd.uniform(.7, 1.3), green(p, out, rnd, far), rnd); made += 1
    return m


def rose(m, at, out, size, painted, rnd):
    """An open rose of three rings of petals round a bud. `painted` from 0 to 1 is how far down the red has run."""
    n = unit(out); side = unit(cross((0, 1, 0), n)) if abs(n[1]) < .95 else (1, 0, 0); up = cross(n, side)
    drip = [rnd.uniform(-.25, .25) for _ in range(12)]
    def tone(p, inside):
        c = mix(BLUSH, WHITE, inside)
        if painted <= 0: return mix(c, BLUSH, HAZE * .55)
        q = sub(p, at); a = atan2(dot(q, side), dot(q, up)) / tau * 12
        cover = 1 - 2 * painted + drip[int(a) % 12]
        return mix(mix(WINE, RED, inside) if dot(q, (0, 1, 0)) / size > cover else c, BLUSH, HAZE * .55)
    for ring, (count, reach, low, high, curl) in enumerate(((6, 1.0, -.10, .26, .34), (5, .84, -.02, .44, .24), (5, .66, .06, .58, .15), (4, .47, .14, .68, .06), (3, .29, .20, .74, .0))):
        wide = pi / count * 1.22  # each petal reaches under the next one
        for k in range(count):
            a = tau * (k + .41 * ring) / count + rnd.uniform(-.16, .16); big = rnd.uniform(.88, 1.10); rows = []
            for i in range(6):
                t = i / 5; row = []
                for j in range(8):
                    v = j / 3.5 - 1; w = v * wide; b = a + w
                    r = reach * (.22 + .78 * sin(pi / 2 * t) ** 1.2) * (1 - .30 * abs(v) ** 2.6 * t) * (1 + .07 * (1 - abs(v)) * t * (ring < 3)) + curl * .35 * smoothstep(.75, 1, t) + .035 * v  # one side inside, the other outside
                    h = lerp(low, high, t ** 1.4) * (1 - .16 * v * v * t) - curl * .55 * smoothstep(.72, 1, t) + (.05 * (1 - v * v) if i == 5 else 0)
                    p = add(at, mul(add(add(mul(side, big * r * sin(b)), mul(up, big * r * cos(b))), mul(n, h)), size))
                    m.now = tone(p, clamp(.10 + .95 * t - .10 * ring)); row.append(m.point(p))
                rows.append(row)
            for x, y in zip(rows, rows[1:]):
                for j in range(7): m.face((x[j], x[j + 1], y[j + 1], y[j]), 0, True)
    rows = []  # the rolled heart
    for i in range(3):
        row = []
        for j in range(22):
            q = j / 21; b = q * tau * 1.7; r = .05 + .17 * q; p = add(at, mul(add(add(mul(side, r * sin(b)), mul(up, r * cos(b))), mul(n, lerp(.25, .74 - .05 * q, i / 2))), size))
            m.now = tone(p, .25 + .35 * i); row.append(m.point(p))
        rows.append(row)
    for x, y in zip(rows, rows[1:]):
        for j in range(21): m.face((x[j], x[j + 1], y[j + 1], y[j]), 0, True)


def roses(z=-4.7, deep=.9, seed=8):
    """Roses round the arch: painted on the right, still white on the left, and dripping between."""
    rnd, m, places = random.Random(seed), Paint(), []
    while len(places) < 88:
        a = rnd.uniform(-.30, pi + .30); r = rnd.gauss((OPEN + SPAN) / 2 + .02, .15)
        x, y = r * cos(a), TOP + r * sin(a)
        if a < 0 or a > pi: x, y = (1 if a < 0 else -1) * r, TOP - (abs(a) if a < 0 else a - pi) * 5.2
        size = rnd.choice((.075, .095, .12, .145, .165)) * rnd.uniform(.92, 1.08)
        if not inner(x) + .05 < y < outer(x) - .02 or y < .3 or any(length(sub((x, y, 0), q)) < (size + w) * .86 for q, w in places): continue
        places.append(((x, y, 0), size))
        rose(m, (x, y, z + deep / 2 + .055 + .25 * size), (rnd.uniform(-.75, .75), rnd.uniform(-.25, .75), 1), size, clamp(smoothstep(-.55, .75, x + rnd.uniform(-.35, .35)) * 1.25), rnd)
    m.now = mix(RED, BLUSH, HAZE * .55)
    for (x, y, _), size in places:  # paint that ran on down the leaves
        if -.5 < x < 1.5 and rnd.random() < .75:
            dx, long = rnd.uniform(-.5, .5) * size, rnd.uniform(.10, .30); low = max(inner(x + dx) + .04, y - size * .8 - long); high = y - size * .6
            if high - low > .05: m.join(tube([(x + dx + .004 * sin(9 * t), lerp(high, low, t), z + deep / 2 + .075) for t in (0, .3, .6, .85, 1)], [.006, .005, .005, .007, .009], 8))
    return m


def topiary(kind, seed, far, size=.10, count=1500):
    """A clipped cone or a stack of balls on a short trunk, at the origin."""
    rnd = random.Random(seed); m = Paint(mix(rgb("#4a3424"), MIST, far)); m.join(tube([(0, 0, 0), (0, .5, 0)], .05, 8))
    m.now = mix(DEEP, MIST, far)
    balls = ((0, .62, .50), (0, 1.32, .36), (0, 1.84, .24))
    if kind == "cone": m.join(lathe([(.02, .3), (.52, .32), (.02, 2.6)], 24))
    else: [m.join(lathe([(r * .95 * sin(pi * i / 12) + .001, y - r * .95 * cos(pi * i / 12)) for i in range(13)], 20)) for _, y, r in balls]
    for _ in range(count):
        a = rnd.uniform(0, tau)
        if kind == "cone": t = 1 - sqrt(rnd.random()); r = .52 * (1 - t); out = unit((sin(a), .24, cos(a))); p = (r * sin(a), .32 + 2.28 * t, r * cos(a))
        else:
            _, y, r = rnd.choices(balls, [q[2] ** 2 for q in balls])[0]; v = rnd.uniform(-1, 1); q = sqrt(1 - v * v); out = (q * sin(a), v, q * cos(a)); p = (r * out[0], y + r * out[1], r * out[2])
        leaf(m, p, out, size * rnd.uniform(.7, 1.3), green(p, out, rnd, far, .2, 2.6), rnd)
    return m


def lawn():
    m, rnd = Paint(), random.Random(5)
    def color(x, z):
        far = smoothstep(4, 26, -z)
        c = mix(LEAF, FRESH, clamp(.45 + .8 * fbm(x * .5, z * .5, 2, 3))); c = mix(c, SUNNY, .45 * smoothstep(.1, .5, fbm(x * .25 + 4, z * .8, 7, 3)))
        return mix(c, MIST, far * .92)
    rows = []
    for i in range(101):
        z = 9 - 45 * (i / 100) ** 1.4; row = []
        for j in range(101):
            x = (j / 50 - 1) * (9 + .8 * abs(z)); m.now = color(x, z); row.append(m.point((x, -.13, z)))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for j in range(100): m.face((a[j], a[j + 1], b[j + 1], b[j]), 0, True)
    for _ in range(9000):  # blades, closest together along the edge of the terrace
        a, r = rnd.uniform(0, tau), 3.66 + abs(rnd.gauss(0, 1.1)); x, z = r * sin(a), r * cos(a); h, b = rnd.uniform(.05, .13), rnd.uniform(0, tau)
        if abs(x) < .62 and z < 0: continue
        c = color(x, z); m.now = mul(c, .7); p, q = m.point((x + .007 * cos(b), -.13, z + .007 * sin(b))), m.point((x - .007 * cos(b), -.13, z - .007 * sin(b)))
        m.now = mix(c, SUNNY, .4); m.face((p, q, m.point((x + rnd.uniform(-.04, .04), -.13 + h, z + rnd.uniform(-.04, .04)))), 0, False)
    return m


def path():
    """Cream slabs from the terrace through the arch into the mist."""
    m, rnd = Paint(), random.Random(9)
    for k in range(26):
        z = -3.72 - .62 * k; far = smoothstep(4, 24, -z); w = .56
        for side in (-1, 1):
            m.now = mix(mul(CREAM, rnd.uniform(.78, .98)), MIST, far); x0, x1 = (side * .012, side * w)
            c = [m.point(q) for q in ((x0, -.105, z), (x1, -.105, z), (x1, -.105, z - .59), (x0, -.105, z - .59))]; m.face(c, 0, False)
    return m


def sky():
    """Teal above, gold where the sun comes up on the right, and long thin clouds."""
    m = Paint(); high, middle, low, gold, cloud, under = (rgb(c) for c in ("#3f93a6", "#8cc4bf", "#d6e2c2", "#ffd58a", "#fff3d8", "#e6bf9e"))
    rows = []
    for i in range(171):
        t = i / 170; row = []
        for j in range(261):
            a = lerp(-1.15, 1.15, j / 260); y = -2 + 34 * t ** 1.25; e = y / 32
            c = mix(low, middle, smoothstep(.02, .30, e)); c = mix(c, high, smoothstep(.24, .85, e))
            c = mix(c, gold, .85 * smoothstep(.75, .0, sqrt((a - .22) ** 2 * 4 + (e - .06) ** 2 * 7)))
            g = a + .5 * e; d = fbm(g * 2.6 + 5.1, e * 9 - a * .9 + .5 * fbm(g * 5, e * 9, 2, 3), 4.4, 6) + .10 * noise(a * 1.4, e * 3, 9)
            c = mix(c, under, .35 * smoothstep(.10, .30, d) * smoothstep(.55, .1, e)); c = mix(c, cloud, .80 * smoothstep(.12, .48, d))
            m.now = c; row.append(m.point((38 * sin(a), y, -38 * cos(a))))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for j in range(260): m.face((a[j], a[j + 1], b[j + 1], b[j]), 0, True)
    return m


def pot():
    """A tin pot of red paint with a brush across it, and the paint that ran over."""
    tin, wood, wet = Paint(rgb("#aebab8")), Paint(rgb("#a86f3a")), Paint(RED)
    tin.join(lathe([(.001, .004), (.098, .004), (.104, .012), (.112, .20), (.120, .206), (.120, .216), (.112, .216), (.106, .20), (.104, .17)], 40))
    tin.join(torus(.108, .005, 48, 8), at=(0, .07, 0)); tin.join(tube([(.118 * cos(pi * k / 16), .20 - .15 * sin(pi * k / 16) * .8, .118 * .2 * sin(pi * k / 16) + .10 * sin(pi * k / 16)) for k in range(17)], .0035, 8))
    wood.join(tube([(-.16, .236, .02), (.02, .232, .0), (.20, .240, -.03)], [.009, .012, .010], 12))
    wet.join(lathe([(.111, .209), (.05, .210), (.001, .210)], 40))
    wet.join(tube([(.17, .239, -.026), (.215, .238, -.032), (.265, .218, -.040)], [.017, .024, .006], 12))
    for a, long in ((.4, .15), (.75, .10), (1.2, .19), (2.0, .08)):
        wet.join(tube([((.121 - .010 * t) * sin(a), .219 - long * t, (.121 - .010 * t) * cos(a)) for t in (0, .25, .5, .75, 1)], [.007, .006, .005, .006, .008], 8))
    for x, z, r, k in ((.16, .16, .085, 1), (.33, .10, .022, 2), (.30, .22, .030, 3), (.05, .30, .015, 4), (.42, .20, .012, 5)):
        o = wet.point((x, .006, z)); c = [wet.point((x + r * (1 + .18 * sin(3 * a + k) + .10 * sin(5 * a)) * cos(a), .002, z + r * (1 + .18 * sin(3 * a + k)) * .8 * sin(a))) for a in (tau * q / 32 for q in range(32))]
        for q in range(32): wet.face((o, c[(q + 1) % 32], c[q]), 0, True)
    return tin, wood, wet


def petals(seed=4):
    m, rnd = Paint(), random.Random(seed)
    for _ in range(46):
        a, r = rnd.uniform(0, tau), 3.4 * sqrt(rnd.random()); x, z, b, q = r * sin(a), r * cos(a), rnd.uniform(0, tau), rnd.uniform(.028, .045)
        if r < .7: continue
        c = RED if rnd.random() < .45 else WHITE; rows = []
        for i in range(7):
            row = []
            for j in range(7):
                u, v = i / 6, j / 3 - 1; px, pz = q * v * sin(pi * (.10 + .74 * u)) ** .7, q * 1.7 * (u - .5) * (1 - .12 * v * v)
                m.now = mix(mul(c, .75), c, u); row.append(m.point((x + px * cos(b) + pz * sin(b), .003 + q * (.34 * v * v + .55 * u ** 3), z - px * sin(b) + pz * cos(b))))
            rows.append(row)
        for e, f in zip(rows, rows[1:]):
            for j in range(6): m.face((e[j], e[j + 1], f[j + 1], f[j]), 0, True)
    return m


def stage(s, quick=False):
    """Add the garden around the origin. Alice stands on the terrace at height 0."""
    rot = (0, TURN, 0)
    put(s, "Terrace", terrace(), "Garden Marble", rot=rot); put(s, "Terrace Inlay", inlay(), "Garden Metal", rot=rot); put(s, "Rose Petals", petals(), "Garden Rose")
    put(s, "Lawn", lawn(), "Garden Lawn", rot=rot); put(s, "Garden Path", path(), "Garden Marble", rot=rot); put(s, "Morning Sky", sky(), "Garden Far", rot=rot)
    n = .3 if quick else 1
    put(s, "Hedge Arch", arch(count=int(34000 * n), far=HAZE), "Garden Leaf", rot=rot); put(s, "Arch Roses", roses(), "Garden Rose", rot=rot)
    put(s, "Far Hedge", arch(z=-15, wide=11, seed=6, count=int(9000 * n), far=.46, size=.17), "Garden Far", rot=rot)
    for k, (x, z, kind, scale) in enumerate(((-1.15, -7.4, "balls", 1.0), (1.2, -7.4, "balls", 1.0), (-1.3, -10.4, "cone", 1.0), (1.35, -10.4, "cone", 1.0), (-2.9, -2.9, "cone", .86), (3.3, -2.5, "balls", .92))):
        put(s, f"Topiary {k + 1}", topiary(kind, 20 + k, clamp((-z - 3) / 26), count=int(2600 * n)), "Garden Far" if z < -5 else "Garden Leaf", at=rotate((x, -.13, z), rot), scale=(scale,) * 3)
    for name, m, look in zip(("Paint Pot", "Paint Brush", "Red Paint"), pot(), ("Garden Tin", "Garden Wood", "Garden Paint")): put(s, name, m, look, at=rotate(POT, rot), rot=(0, 20, 0))


def light(s, glowing=("Anime Hair", "Anime Cloth", "Anime Leather", "Anime Metal", "Anime Stone", "Hammer Alice Gloves"), gold=1):
    """The morning: soft light from the front left that lays her shadow on the marble, and the low sun behind her on the right.
    A drawn rim takes the color of the main light, so a warm lamp behind her brings the gold."""
    s.tool("environment_set", preset="studio", backgroundColor=[.55, .72, .66], exposureStops=0, ambientIntensity=.42, hdriVisibleInBackground=False)
    s.tool("object_add_light", name="Key", kind="directional", position=[-4.6, 4.0, 1.9], target=[0, 1, 0], intensity=3, color=[1.04, .97, .86], castsShadows=True)
    s.tool("object_add_light", name="Rim", kind="directional", position=[4.2, 2.8, -1.8], target=[0, 1, 0], intensity=4.5, color=[1, .80, .48], castsShadows=False)
    s.tool("object_add_light", name="Dawn", kind="point", position=[2.5, 2.3, -.95], intensity=30, color=[1, .60, .20], castsShadows=False)
    for name in glowing: s.tool("material_anime", materials=[name], action="set", rim=1, rimWidth=.8, **(dict(lampLight=gold) if name in ("Anime Hair", "Anime Stone", "Anime Metal") else {}))
    s.tool("configure_post_process", preset="off"); s.tool("configure_post_process", ssaoEnabled=False, toneMapper="neutral", exposureStops=0)
