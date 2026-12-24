"""The old forest for LanternExplorer: ground, giant trees, roots, ferns, mushrooms, ruin, light shafts."""
import struct, zlib
from kit import *
from scenes.parts_lanternexplorer import Tint, put, curve, strap, fix

BARK, BARK2 = (.105, .066, .040), (.23, .155, .095)
MOSS, MOSS2 = (.080, .150, .012), (.27, .37, .030)
EARTH, LITTER = (.085, .056, .034), (.20, .118, .045)


def path_x(z):
    d = max(0.0, -z)
    return (1.05 * sin(.42 * d) * smoothstep(0, 3.5, d) - .17 * d) if z < 0 else .10 * z * z * .35


def ground(x, z):
    off = abs(x - path_x(z))
    bank = smoothstep(.55, 3.4, off)
    h = .62 * bank + .035 * max(0, -z - 1.2) ** 1.05 + .35 * smoothstep(3, 9, off)
    rough = smoothstep(.25, 1.2, off)
    h += rough * (.16 * fbm(x * .55, z * .55, 3, 3) + .035 * noise(x * 2.3, z * 2.3, 1))
    near = smoothstep(.9, .35, hypot(x, z * .8))
    return h * (1 - near) + .012 * noise(x * 3, z * 3, 5) * (1 - near)


def earth():
    m = Tint()
    nx, nz = 36, 46
    def gx(i): u = 2 * i / nx - 1; return .1 + 11 * (abs(u) ** 1.75) * (1 if u > 0 else -1)
    def gz(j): v = j / nz; return 4.4 - 27 * v ** 1.75
    rows = []
    for j in range(nz + 1):
        z = gz(j)
        rows.append([(gx(i) + path_x(z) * min(1, 1), ground(gx(i) + path_x(z), z), z) for i in range(nx + 1)])
    m.grid(rows, False, 0, True, flip=False)
    if m.normal(m.faces[0])[1] < 0: m.faces = [f[::-1] for f in m.faces]
    def tone(p, c):
        x, y, z = p
        off = abs(x - path_x(z)) + .22 * noise(x * 2.1, z * 2.1, 7)
        moss = mix(MOSS, MOSS2, clamp(.42 + .8 * fbm(x * 1.4, z * 1.4, 2, 3)))
        dirt = mix(EARTH, LITTER, clamp(.35 + .9 * fbm(x * 2.6, z * 2.6, 9, 3)))
        deep = 1 - .42 * smoothstep(.7, 2.6, off) - .22 * smoothstep(.8, 2.6, z)  # darker to the edges of the view
        return mul(mix(dirt, mul(moss, .66), smoothstep(.30, .62, off)), max(.35, deep))
    return m.paint(tone)


def mossy(p, n, amount, seed=0):
    """Moss lies on what faces up and holds on in patches elsewhere."""
    k = clamp(amount + .75 * n[1] + .9 * fbm(p[0] * 1.9, p[1] * 1.3, p[2] * 1.9, 3, seed))
    k = smoothstep(.0, 1.05, k)
    r = clamp(.5 + .9 * noise(p[0] * 7, p[1] * 2.2, p[2] * 7, seed))
    return mix(mix(BARK, BARK2, r), mix(MOSS, MOSS2, clamp(.4 + .5 * r + .3 * n[1])), k)


def shade_bark(m, amount, seed):
    ns = [(0, 0, 0)] * len(m.points)
    for f in m.faces:
        n = m.normal(f)
        for i in f: ns[i] = add(ns[i], n)
    m.colors = [mossy(p, unit(n), amount(p) if callable(amount) else amount, seed) for p, n in zip(m.points, ns)]
    return m


def giant(seed, R=.75, H=7.5, lobes=7, twist=.35, lean=.0, cols=38, rows_n=19, roots=4):
    rng = random.Random(seed)
    at = [tau * k / lobes + rng.uniform(-.25, .25) for k in range(lobes)]
    size = [rng.uniform(.6, 1.15) for _ in at]
    m = Tint()
    rows = []
    def middle(y): return (lean * y + .16 * R * sin(y * .9 + seed), y, .16 * R * sin(y * .7 + 2 * seed))
    for j in range(rows_n + 1):
        y = -.25 + (H + .25) * (j / rows_n) ** 1.7
        row = []
        for i in range(cols):
            a = tau * i / cols
            b = a + twist * y
            r = R * (1 - .30 * smoothstep(0, H, y))
            flare = exp(-max(0, y + .05) / (.62 * R))
            for c, k in zip(at, size):
                d = abs((b - c - twist * .4 * y + pi) % tau - pi)
                r += R * k * (.95 * flare * exp(-(d / .27) ** 2) + .16 * exp(-(d / .33) ** 2) * exp(-max(0, y) / (3.2 * R)))
            r += R * (.10 * ridged(cos(b) * 2.6, y * .28, sin(b) * 2.6, 3, seed) - .05 + .05 * noise(cos(b) * 1.5, y * .8, sin(b) * 1.5, seed + 3))
            row.append(add(middle(y), (cos(a) * r, 0, -sin(a) * r)))
        rows.append(row)
    m.grid(rows, True, 0, True)
    for k in range(roots):
        a = at[k % lobes] - .0 + rng.uniform(-.1, .1)
        long, r0 = R * rng.uniform(2.0, 3.2), R * .27 * size[k % lobes]
        path, radii = [], []
        for i in range(11):
            t = i / 10
            d = R * .95 + long * t
            b = a + .30 * sin(t * 4 + k) * t
            path.append((cos(b) * d, r0 * (1.5 - 1.6 * t) - .09 * d * t - .30 * smoothstep(.55, 1, t), -sin(b) * d))
            radii.append(r0 * (1 - .90 * t) * (1 + .10 * sin(i * 1.9 + k)))
        m.join(tube(path, radii, 7, caps=False), slot=1)
    return shade_bark(m, lambda p: .80 - .22 * p[1] + .25 * clamp(p[0] / R, -1, 1), seed)


def ribbed(m, path, radii, sides=12, seed=0, tile=1.5, twist=.5):
    """A tube with ridges that run along it. Its texture runs along it too."""
    rng = random.Random(seed)
    ridge = [1 + (.15 if k % 2 else -.11) + rng.uniform(-.07, .07) for k in range(sides)]
    rings, along, u = [], [0.0], None
    for i, p in enumerate(path):
        d = unit(sub(path[min(i + 1, len(path) - 1)], path[max(i - 1, 0)]))
        u = frame(d)[0] if u is None else unit(sub(u, mul(d, dot(u, d))))
        v = cross(d, u)
        if i: along.append(along[-1] + length(sub(p, path[i - 1])))
        ring = []
        for k in range(sides):
            a = tau * k / sides + twist * along[-1]
            q = radii[i] * ridge[k] * (1 + .06 * sin(along[-1] * 9 + 2.3 * k))
            ring.append(m.point(add(p, add(mul(u, q * cos(a)), mul(v, q * sin(a))))))
        rings.append(ring)
    for i in range(len(path) - 1):
        for k in range(sides):
            j = (k + 1) % sides
            m.face((rings[i][k], rings[i][j], rings[i + 1][j], rings[i + 1][k]), 0, True)
            m.flow.append([(k / sides, along[i] * tile), ((k + 1) / sides, along[i] * tile), ((k + 1) / sides, along[i + 1] * tile), (k / sides, along[i + 1] * tile)])
    m.face(rings[-1], 0, True)
    m.flow.append([(k / sides, along[-1] * tile) for k in range(sides)])


def root_system(center, R, lines, seed=1):
    """Roots that leave the flare of a trunk, hug the ground, fork, taper and sink into it.
    A line is (compass angle in degrees with 90 toward the viewer, length, radius, bend, hump)."""
    m = Tint()
    m.flow = []
    cx, cz = center
    for n, (angle, long, r, bend, hump) in enumerate(lines):
        def spot(t, side=0.0):
            a = angle * pi / 180 + bend * t * t + .10 * sin(t * 6 + n) * t
            d = R * .80 + long * t
            q = side * smoothstep(0, 1, (t - .42) / .58) * long * .30
            return cx + cos(a) * d - sin(a) * q, cz + sin(a) * d + cos(a) * q
        def strand(t0, thick, side, steps, seed_):
            path, radii = [], []
            for i in range(steps + 1):
                t = t0 + (1 - t0) * i / steps
                x, z = spot(t, side)
                w = r * thick * (1 - .86 * t) * (1 + .09 * sin(t * 17 + n))
                y = ground(x, z) + R * .62 * exp(-t * long * 3.2) + w * .30 + hump * exp(-((t - .30) / .15) ** 2) - (w * 1.5 + .03) * smoothstep(.80, 1, t)
                path.append((x, y, z)); radii.append(max(w, .008))
            ribbed(m, path, radii, 10 if thick > .9 else 8, seed_, 1.5)
        strand(0, 1.0, .55, 11, seed * 31 + n)
        if long > 1.0: strand(.36, .78, -.75, 7, seed * 57 + n)
    ns = [(0, 0, 0)] * len(m.points)
    for f in m.faces:
        k = m.normal(f)
        for i in f: ns[i] = add(ns[i], k)
    m.colors = [mossy(p, unit(k), -.30 + .35 * max(0, k[1]), seed) for p, k in zip(m.points, ns)]
    return m


def fern(seed, fronds=9, size=.42, pairs=12):
    rng = random.Random(seed)
    m = Tint()
    for k in range(fronds):
        a = tau * k / fronds + rng.uniform(-.3, .3)
        long, rise = size * rng.uniform(.75, 1.15), rng.uniform(.75, 1.25)
        out, side = (cos(a), 0, sin(a)), (-sin(a), 0, cos(a))
        def at(t): return add(mul(out, long * t * (1 - .12 * t)), (0, long * (rise * t - .95 * rise * t * t * t - .10 * t * t), 0))
        m.now = (.10, .10, .025)
        m.join(tube([at(i / 6) for i in range(7)], [.0042 * (1 - .85 * i / 6) for i in range(7)], 3, caps=False))
        for i in range(pairs):
            t = .16 + .82 * i / (pairs - 1)
            p, q = at(t), at(min(1, t + .02))
            d = unit(sub(q, p))
            w = long * .30 * sin(pi * min(1, (t * .80 + .17))) ** .9 * (1.02 - .55 * t)
            for sg in (-1, 1):
                tip = add(add(p, mul(side, sg * w)), add(mul(d, w * .38), (0, -w * .22, 0)))
                wide = mul(d, long * .028)
                mid = add(mix(p, tip, .42), (0, w * .05, 0))
                m.now = mix((.060, .115, .015), (.20, .27, .040), clamp(t * .7 + rng.uniform(0, .3)))
                ids = [m.point(p), m.point(sub(mid, wide))]
                m.now = mix((.13, .20, .025), (.30, .34, .055), t)
                ids += [m.point(tip)]
                m.now = mix((.060, .115, .015), (.20, .27, .040), t)
                ids += [m.point(add(mid, wide))]
                m.face(ids if sg > 0 else ids[::-1], 0, True)
    return m


def tuft(seed, blades=26, height=.13, spread=.07):
    rng = random.Random(seed)
    m = Tint()
    for _ in range(blades):
        a, r = rng.uniform(0, tau), spread * sqrt(rng.random())
        x, z = cos(a) * r, sin(a) * r
        h, b = height * rng.uniform(.5, 1.25), a + rng.uniform(-.8, .8)
        w, l = .0045, h * rng.uniform(.25, .75)
        c, s = cos(b), sin(b)
        m.now = (.13, .22, .026)
        ids = [m.point((x + s * w, -.01, z - c * w)), m.point((x - s * w, -.01, z + c * w))]
        m.now = (.20, .29, .035)
        ids.append(m.point((x - s * w * .8 + c * l * .4, h * .65, z + c * w * .8 + s * l * .4)))
        m.now = (.44, .46, .080)
        ids.append(m.point((x + c * l, h, z + s * l)))
        m.now = (.20, .29, .035)
        ids.append(m.point((x + s * w * .8 + c * l * .4, h * .65, z - c * w * .8 + s * l * .4)))
        m.face(ids, 0, True)
    return m


def clover(seed=5, leaves=120, spread=.34, ferns=5):
    """A low patch of small round leaves and tiny ferns that softens the ground."""
    rng = random.Random(seed)
    m = Tint()
    for _ in range(leaves):
        a, r = rng.uniform(0, tau), spread * rng.random() ** .7
        round_leaf(m, (cos(a) * r, .030 * (1 - r / spread) + rng.uniform(.002, .014), sin(a) * r), rng.uniform(.010, .021), rng)
    for _ in range(ferns):
        a, r = rng.uniform(0, tau), spread * .7 * rng.random()
        little_fern(m, (cos(a) * r, 0, sin(a) * r), rng.uniform(.06, .11), rng)
    return m


def round_leaf(m, p, q, rng):
    b, tip, tilt = rng.uniform(0, tau), rng.uniform(-.35, .35), rng.uniform(-.35, .35)
    m.now = mix((.040, .115, .016), (.17, .31, .035), rng.random() ** 1.5)
    m.face([m.point((p[0] + q * cos(b + k * tau / 5), p[1] + q * (tip * cos(k * tau / 5) + tilt * sin(k * tau / 5)), p[2] - q * sin(b + k * tau / 5))) for k in range(5)], 0, True)


def little_fern(m, p, size, rng):
    for k in range(5):
        a = tau * k / 5 + rng.uniform(-.3, .3)
        c, s = cos(a), sin(a)
        for i in range(4):
            t = .25 + .22 * i
            w = size * .30 * (1.15 - t)
            y = size * (1.1 * t - .75 * t * t)
            for g in (-1, 1):
                ids = []
                for u, v, tone in ((t, 0, 0), (t + .06, .5 * g, .4), (t + .16, g, 1), (t + .15, .4 * g, .4)):
                    m.now = mix((.050, .12, .020), (.22, .33, .040), tone * .7 + .2 * t)
                    ids.append(m.point((p[0] + size * u * c - w * v * s, p[1] + y - .1 * w * abs(v), p[2] + size * u * s + w * v * c)))
                m.face(ids if g < 0 else ids[::-1], 0, True)


def meadow(clear, seed=9, count=650):
    """Small leaves that cover the floor near the viewer. They lie on the ground itself."""
    rng = random.Random(seed)
    m = Tint()
    done = 0
    while done < count:
        z = 3.0 - 3.6 * rng.random()
        x = path_x(z) + rng.choice((-1, 1)) * (.24 + 1.75 * rng.random() ** .8)
        if not clear(x, z) or noise(x * 2.6, z * 2.6, 21) < -.22: continue
        done += 1
        round_leaf(m, (x, ground(x, z) + rng.uniform(.012, .034), z), rng.uniform(.012, .026), rng)
    return m


def flowers(seed=2, count=9, spread=.15):
    """Slots: 0 green, 1 petals."""
    rng = random.Random(seed)
    m = Tint()
    for _ in range(count):
        a, r = rng.uniform(0, tau), spread * sqrt(rng.random())
        x, z, h, q = cos(a) * r, sin(a) * r, rng.uniform(.045, .105), rng.uniform(.009, .015)
        top = (x + rng.uniform(-.02, .02), h, z + rng.uniform(-.02, .02))
        m.now = (.10, .20, .025)
        m.join(tube([(x, -.01, z), mix((x, 0, z), top, .55), top], .0016, 3, caps=False))
        white = mix((.80, .80, .70), (.52, .60, .80), rng.random())
        for k in range(5):
            b = tau * k / 5
            ids = []
            for u, v, y, shade in ((.12, 0, 0, .75), (.75, -.42, .25, 1), (1.1, 0, .20, 1), (.75, .42, .25, 1)):
                m.now = mul(white, shade)
                ids.append(m.point((top[0] + q * (u * cos(b) - v * sin(b)), top[1] + q * y, top[2] - q * (u * sin(b) + v * cos(b)))))
            m.face(ids, 1, True)
        m.now = (.80, .48, .06)
        m.face([m.point((top[0] + q * .26 * cos(tau * k / 5), top[1] + q * .16, top[2] - q * .26 * sin(tau * k / 5))) for k in range(5)], 1, True)
    return m


def cushion(seed=3, r=.17):
    """A soft hump of moss."""
    m = Tint()
    rows = []
    for k, y in ((1.05, -.03), (.95, .012), (.72, .045), (.40, .066), (.0, .072)):
        rows.append([(cos(tau * i / 12) * r * k * (1 + .16 * sin(2 * tau * i / 12 + seed) + .08 * sin(5 * tau * i / 12)), y, -sin(tau * i / 12) * r * k * .85) for i in range(12)])
    m.grid(rows, True, 0, True)
    return m.paint(lambda p, c: mix((.055, .115, .010), (.25, .36, .035), clamp(p[1] / .075 + .5 * noise(p[0] * 14, p[2] * 14, seed))))


def leaf_blade(m, p, d, side, up, q, color, slot=1):
    """One leaf with a pointed oval outline and a fold along the middle."""
    edge = ((.16, .20), (.42, .31), (.72, .20))
    m.now = mul(color, .72)
    base = m.point(p)
    m.now = mul(color, 1.12)
    tip = m.point(add(p, add(mul(d, q), mul(up, -q * .12))))
    for g in (-1, 1):
        ids = [base]
        for x, y in edge:
            m.now = mul(color, .85 + .25 * x)
            ids.append(m.point(add(p, add(mul(d, q * x), add(mul(side, g * q * y), mul(up, q * (y * .42 - .10 * x)))))))
        ids.append(tip)
        m.face(ids if g < 0 else ids[::-1], slot, True)


GOLD, LIME, OLIVE = (.40, .28, .035), (.15, .29, .035), (.055, .120, .022)


def leaf_color(rng):
    k = rng.random()
    return mix(OLIVE, LIME, rng.random()) if k < .82 else mix(LIME, GOLD, rng.random())


def spray(seed, twigs=13, long=1.25, leaf=.066):
    """A thin branch with side twigs that hang a little. Leaves sit in turn on both sides of each twig."""
    rng = random.Random(seed)
    m = Tint(BARK)
    def at(t): return (long * t, -.32 * long * t * t + .05 * sin(t * 7), .09 * sin(t * 5 + seed))
    m.join(tube([at(i / 8) for i in range(9)], [.014 * (1 - .85 * i / 8) for i in range(9)], 4, caps=False))
    for k in range(twigs):
        t = .14 + .86 * k / (twigs - 1)
        p, g = at(t), 1 if k % 2 else -1
        if k == twigs - 1: g = 0
        d = unit((rng.uniform(.5, .9), rng.uniform(-.55, .05), g * rng.uniform(.6, 1)))
        size = long * rng.uniform(.20, .32) * (1.15 - .45 * t)
        def on(q): return add(p, add(mul(d, size * q), (0, -.30 * size * q * q, 0)))
        m.now = BARK
        m.join(tube([on(0), on(.5), on(1)], [.0042, .003, .0014], 3, caps=False))
        n = 9
        for i in range(n):
            q = .18 + .82 * i / (n - 1)
            u = unit(sub(on(min(1, q + .05)), on(q - .05)))
            out = unit(cross((0, 1, 0), u))
            s = 0 if i == n - 1 else (1 if i % 2 else -1)
            way = unit(add(add(mul(u, .55), mul(out, s * rng.uniform(.6, 1.0))), (0, rng.uniform(-.55, .10), 0)))
            side = unit(cross((rng.uniform(-.4, .4), 1, rng.uniform(-.4, .4)), way))
            leaf_blade(m, on(q), way, side, cross(way, side), leaf * rng.uniform(.7, 1.25), leaf_color(rng))
    return m


def mushrooms(seed=1):
    """Slots: 0 stem and gills, 1 cap."""
    rng = random.Random(seed)
    m = Tint()
    for x, z, h, r, tilt in ((0, 0, .120, .052, 6), (.066, .030, .078, .036, -14), (-.050, .046, .058, .028, 12), (.020, .078, .036, .018, -6)):
        cream, cap = (.66, .52, .34), mix((.50, .22, .06), (.66, .36, .11), rng.random())
        m.now = cream
        one = Tint(cream)
        one.join(lathe([(r * .30, -.02), (r * .24, h * .3), (r * .19, h * .75), (r * .20, h * .92)], 9, crease=180))
        one.join(lathe([(0, h * .90), (r * .5, h * .885), (r * .94, h * .84)], 11, crease=180))
        top = Tint(cap)
        prof = [(r * .94, h * .84), (r * 1.0, h * .845), (r * .99, h * .87), (r * .84, h * .90 + r * .30), (r * .52, h * .90 + r * .52), (r * .18, h * .90 + r * .62), (0, h * .90 + r * .63)]
        top.join(lathe(prof, 11, crease=180))
        top.paint(lambda p, c: mix(cream, c, smoothstep(.86, 1.02, p[1] / h) * .55 + .45))
        one.join(top, slot=1)
        m.join(one, (x, 0, z), (tilt, 40 * tilt, tilt * .6))
    return m


def stone(seed, r=.25):
    """A broken flat stone: six or seven uneven corners, a real edge, moss that creeps in from the side."""
    rng = random.Random(seed)
    m = Tint()
    n, c = 24, 6 + seed % 2
    corners = []
    for k in range(c):
        a = tau * (k + rng.uniform(-.27, .27)) / c
        q = r * rng.uniform(.84, 1.16)
        corners.append((cos(a) * q, sin(a) * q * .84))
    ring = []
    for i in range(n):
        t = i * c / n
        a, b = corners[int(t) % c], corners[(int(t) + 1) % c]
        x, z = mix(a, b, t % 1)
        w = 1 + .035 * noise(i * 1.7, seed) - .05 * max(0, 1 - 4 * min(t % 1, 1 - t % 1))
        ring.append((x * w, z * w))
    rows = []
    for k, y in ((.93, -.09), (1.03, -.03), (1.02, .012), (.97, .030), (.86, .036), (.5, .036), (.2, .035)):
        rows.append([(x * k, y + .005 * noise(x * 14 * k, z * 14 * k, seed), -z * k) for x, z in ring])
    ids = m.grid(rows, True, 0, True)
    m.face(ids[-1], 0, True)
    def tone(p, c_):
        g = clamp(.5 + .8 * noise(p[0] * 12, p[2] * 12, seed))
        e = smoothstep(.52, .92, hypot(p[0], p[2] / .84) / r + .55 * noise(p[0] * 9, p[2] * 9, seed + 4))
        rock = mix((.13, .125, .110), (.31, .29, .25), g)
        return mix(mul(rock, .6 if p[1] < .02 else 1), mix(MOSS, MOSS2, g), e * .95)
    return m.paint(tone)


def block(seed, w=.5, h=.32, d=.42):
    """A worn stone block with moss on top."""
    m = Tint()
    b = box(w, h, d, .035, 2)
    b.bend(lambda x, y, z: (x + .018 * noise(x * 5, y * 5, z * 5 + seed), y + .014 * noise(x * 5 + 9, y * 5, z * 5 + seed), z + .018 * noise(x * 5, y * 5 + 9, z * 5 + seed)))
    m.join(b)
    def tone(p, c):
        g = clamp(.5 + .9 * noise(p[0] * 6 + seed, p[1] * 6, p[2] * 6))
        return mix(mix((.20, .18, .14), (.36, .32, .25), g), mix(MOSS, MOSS2, g), smoothstep(.62, 1.0, p[1] / h + .5 * noise(p[0] * 5, p[2] * 5, seed)))
    return m.paint(tone)


def fallen_leaves(places, seed=4, size=.062):
    rng = random.Random(seed)
    m = Tint()
    for x, y, z in places:
        a = rng.uniform(0, tau)
        d = (cos(a), rng.uniform(-.05, .15), -sin(a))
        side = unit(cross((rng.uniform(-.2, .2), 1, rng.uniform(-.2, .2)), d))
        leaf_blade(m, (x, y, z), d, side, cross(d, side), size * rng.uniform(.6, 1.2), mix((.34, .13, .025), (.52, .33, .05), rng.random()), 0)
    return m


def distance(s, name, glow, wide=768, high=192):
    """The wall of mist far behind: three layers of paler and paler trunks and crowns, warm and bright round the arch, cool to the sides."""
    m = Tint()
    m.flow = []
    n, low, top = 40, -2.0, 9.6
    def spot(u):
        a = lerp(-105, 105, u) * pi / 180
        return -4 + 18 * sin(a), -23.5 * cos(a)
    ring = [spot(i / n) for i in range(n + 1)]
    a_, b_ = [m.point((x, low, z)) for x, z in ring], [m.point((x, top, z)) for x, z in ring]
    for i in range(n):
        f, q = (a_[i], a_[i + 1], b_[i + 1], b_[i]), [(i / n, 1), ((i + 1) / n, 1), ((i + 1) / n, 0), (i / n, 0)]
        x, z = ring[i]
        if dot(m.normal(f), (x + 4, 0, z)) > 0: f, q = f[::-1], q[::-1]
        m.face(f, 0, True); m.flow.append(q)
    rng = random.Random(8)
    layers = []
    for count, width, dark in ((30, .34, .42), (20, .60, .62), (13, .95, .82)):
        layers.append(([(rng.random() * 66, width * rng.uniform(.6, 1.4), rng.uniform(-.05, .05)) for _ in range(count)], dark))
    gu, gy = glow
    rows = []
    for j in range(high):
        y = lerp(top, low, (j + .5) / high)
        row = bytearray([0])
        for i in range(wide):
            u = (i + .5) / wide
            x = u * 66
            g = exp(-(((u - gu) * 66 / 6.5) ** 2 + ((y - gy) / 5.0) ** 2))
            far = exp(-((u - gu) * 66 / 15) ** 2)
            c = mix((.17, .31, .29), (.52, .60, .36), far)
            c = mix(c, (1.0, .77, .36), g)
            c = mul(c, 1 - .22 * smoothstep(3, 9.6, y))
            for k, (trunks, dark) in enumerate(layers):
                soft = .10 + .05 * k
                cover_ = 0.0
                for at, w, lean in trunks:
                    d = abs(x - at - lean * y) - w * (.5 + .45 * exp(-max(0, y + .2) * 1.3))
                    if d < soft: cover_ = max(cover_, smoothstep(soft, -soft, d))
                crown = smoothstep(.02, .20, fbm(x * .55 + 9 * k, y * .75, 4 + k, 3) + .16 * (y - 6.0 + .9 * k))
                bush = smoothstep(.0, .16, fbm(x * .8 + 5 * k, y * .9, 14 + k, 3) - .55 * (y - .9 + .35 * k))
                q = max(cover_, crown * .85, bush * .8) * dark * (1 - .50 * g)
                c = mix(c, mix(mix((.030, .085, .080), (.15, .22, .09), far), (.46, .40, .17), g), q)
                veil = .34 * exp(-max(0, y) * .55)  # mist between the layers lies low
                c = mix(c, mix((.24, .38, .34), (.72, .64, .36), max(g, far * .8)), veil)
            row += bytes(int(255 * clamp(v) ** (1 / 2.2) + .5) for v in c)
        rows.append(bytes(row))
    part = lambda k, d: struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))
    path = s._temp / f"{name}.png"
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", wide, high, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(b"".join(rows), 9)) + part(b"IEND", b""))
    s.tool("image_add", path=str(path), name=f"{name} Picture")
    s.material(name, (0, 0, 0), 1.0, emissive=[1.3, 1.16, .95], doubleSided=True)
    s.tool("build_steps", label=f"Picture of {name}", steps=[{"op": "material.texture", "materialID": name, "channel": "emissive", "imageID": f"{name} Picture"}])
    put(s, name, m, name)


def ivy(points, seed=1, leaf=.06, count=40):
    """A hanging vine with leaves. Slots: 0 stem, 1 leaves."""
    rng = random.Random(seed)
    m = Tint(BARK)
    c = curve(points, 14)
    m.join(tube(c, .007, 4, caps=False))
    for k in range(count):
        p = c[rng.randrange(len(c) - 1)]
        d = unit((rng.uniform(-1, 1), rng.uniform(-1, -.1), rng.uniform(-1, 1)))
        u, v = frame(d)
        q = leaf * rng.uniform(.6, 1.2)
        tone = mix((.07, .12, .014), (.22, .26, .035), rng.random())
        leaf_blade(m, p, d, u, v, q, tone)
    return m


def shaft(sun, long=9.0, width=.8, strength=.2, seed=1):
    """A sheet of light that contains the direction of the sun, so it throws no shadow. Its points fade out at every side."""
    m = Tint()
    rng = random.Random(seed)
    d = mul(unit(sun), -1)
    side = unit(cross(d, (0, .25, 1)))
    n, k = 5, 9
    rows = []
    edge = [0, .25, .65, 1, .55, .9, .5, .2, 0]
    for j in range(n + 1):
        t = j / n
        row = []
        for i in range(k):
            u = i / (k - 1) - .5
            m.now = (1, .78, .42, strength * edge[i] * sin(pi * min(1, .10 + .85 * t)) ** .8 * (0 if j in (0, n) else 1))
            row.append(m.point(add(mul(d, long * (t - .5)), mul(side, width * u * (.7 + .6 * t)))))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for i in range(k - 1): m.face((a[i], a[i + 1], b[i + 1], b[i]), 0, True)
    return m


def halo(sun, r=1.0, stretch=3.6, strength=.8, color=(1, .80, .46)):
    """A round glow for a viewer who looks almost toward the sun. It lies along the light, so it throws no shadow."""
    up = unit(sun)
    side = unit(cross((0, 1, 0), up))
    m = Tint()
    m.now = (*color, strength)
    c = m.point((0, 0, 0))
    last = None
    for q, a in ((.12, .72), (.25, .42), (.42, .20), (.65, .07), (1, 0)):
        m.now = (*color, strength * a)
        ring_ = [m.point(add(mul(side, cos(tau * i / 24) * r * q), mul(up, sin(tau * i / 24) * r * q * stretch))) for i in range(24)]
        for i in range(24):
            j = (i + 1) % 24
            m.face((c, ring_[i], ring_[j]) if last is None else (last[i], ring_[i], ring_[j], last[j]), 0, True)
        last = ring_
    return m


def motes(places, seed=1):
    rng = random.Random(seed)
    m = Tint()
    for x, y, z, r in places:
        o = [(x + r, y + r, z + r), (x - r, y - r, z + r), (x - r, y + r, z - r), (x + r, y - r, z - r)]
        i = [m.point(p) for p in o]
        for f in ((0, 2, 1), (0, 1, 3), (0, 3, 2), (1, 2, 3)): m.face(tuple(i[k] for k in f), 0, True)
    return m
