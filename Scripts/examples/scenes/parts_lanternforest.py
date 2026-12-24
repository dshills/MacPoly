"""The old forest for LanternExplorer: ground, giant trees, roots, ferns, mushrooms, ruin, light shafts."""
from kit import *
from scenes.parts_lanternexplorer import Tint, put, curve, strap, fix

BARK, BARK2 = (.105, .066, .040), (.23, .155, .095)
MOSS, MOSS2 = (.080, .150, .012), (.27, .37, .030)
EARTH, LITTER = (.115, .070, .038), (.30, .165, .050)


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
    nx, nz = 40, 50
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
        return mix(dirt, moss, smoothstep(.30, .62, off))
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


def giant(seed, R=.75, H=7.5, lobes=7, twist=.35, lean=.0, cols=38, rows_n=21, roots=6):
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
            path.append((cos(b) * d, r0 * (1.5 - 1.6 * t) - .09 * d * t + .10 * R * sin(t * 7 + k) * (1 - t) - .30 * smoothstep(.55, 1, t), -sin(b) * d))
            radii.append(r0 * (1 - .90 * t) * (1 + .10 * sin(i * 1.9 + k)))
        m.join(tube(path, radii, 7, caps=False), slot=1)
    return shade_bark(m, lambda p: .80 - .22 * p[1] + .25 * clamp(p[0] / R, -1, 1), seed)


def twisted_roots(lines, seed=1):
    """Roots of two or three strands that wind round each other and follow the ground. A line is (points (x, lift, z), radius, strands)."""
    m = Tint()
    rng = random.Random(seed)
    for points, r, strands in lines:
        n = 15
        c = curve(points, n)
        for s in range(strands):
            path, radii = [], []
            for i, (x, lift, z) in enumerate(c):
                t = i / n
                a = tau * s / strands + t * 8.5 + s
                q = r * (1 - .72 * t) * (1 + .12 * sin(i * 1.7 + s))
                path.append((x + q * .95 * cos(a) * .8, ground(x, z) + lift - .10 * smoothstep(.75, 1, t) + q * .35 + q * .95 * sin(a), z + q * .95 * cos(a) * .6))
                radii.append(q * (.78 if strands > 1 else 1.1))
            m.join(tube(path, radii, 7, caps=True))
    return shade_bark(m, .28, seed)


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
        m.now = (.085, .140, .016)
        ids = [m.point((x + s * w, -.01, z - c * w)), m.point((x - s * w, -.01, z + c * w))]
        m.now = (.20, .29, .035)
        ids.append(m.point((x - s * w * .8 + c * l * .4, h * .65, z + c * w * .8 + s * l * .4)))
        m.now = (.44, .46, .080)
        ids.append(m.point((x + c * l, h, z + s * l)))
        m.now = (.20, .29, .035)
        ids.append(m.point((x + s * w * .8 + c * l * .4, h * .65, z - c * w * .8 + s * l * .4)))
        m.face(ids, 0, True)
    return m


def clover(seed=5, leaves=150, spread=.34):
    """A low patch of small round leaves that softens the ground."""
    rng = random.Random(seed)
    m = Tint()
    for _ in range(leaves):
        a, r = rng.uniform(0, tau), spread * rng.random() ** .7
        x, z, q = cos(a) * r, sin(a) * r, rng.uniform(.010, .021)
        y, b = .030 * (1 - r / spread) + rng.uniform(.002, .014), rng.uniform(0, tau)
        m.now = mul(mix((.075, .17, .018), (.27, .40, .045), rng.random() ** 1.5), 1)
        tip, tilt = rng.uniform(-.35, .35), rng.uniform(-.35, .35)
        m.face([m.point((x + q * cos(b + k * tau / 5), y + q * (tip * cos(k * tau / 5) + tilt * sin(k * tau / 5)), z - q * sin(b + k * tau / 5))) for k in range(5)], 0, True)
    return m


def spray(seed, leaves=42, long=1.25, leaf=.105):
    """A thin branch that hangs a little, with real leaves on both sides."""
    rng = random.Random(seed)
    m = Tint(BARK)
    def at(t): return (long * t, -.32 * long * t * t + .05 * sin(t * 7), .09 * sin(t * 5 + seed))
    m.join(tube([at(i / 8) for i in range(9)], [.014 * (1 - .85 * i / 8) for i in range(9)], 4, caps=False))
    for k in range(leaves):
        t = .10 + .90 * (k + rng.random()) / leaves
        a = rng.uniform(0, tau)
        p = add(at(t), mul((0, cos(a), sin(a)), rng.uniform(.0, .20) * (1.1 - .6 * t)))
        d = unit((rng.uniform(.1, 1), rng.uniform(-.8, .15), rng.choice((-1, 1)) * rng.uniform(.3, 1)))
        u, v = frame(d)
        b = rng.uniform(-.7, .7)
        side, up = add(mul(u, cos(b)), mul(v, sin(b))), add(mul(u, -sin(b)), mul(v, cos(b)))
        q = leaf * rng.uniform(.65, 1.25)
        c = mix((.10, .16, .018), (.42, .36, .045), rng.random() ** 1.4)
        ids = []
        for x, y, z in ((0, 0, 0), (.38, -.30, .06), (1, 0, -.10), (.38, .30, .06)):
            m.now = mul(c, .75 + .5 * x)
            ids.append(m.point(add(p, add(mul(d, q * x), add(mul(side, q * y), mul(up, q * z))))))
        m.face(ids, 1, True)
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
        one.join(lathe([(0, h * .90), (r * .5, h * .885), (r * .94, h * .84)], 14, crease=180))
        top = Tint(cap)
        prof = [(r * .94, h * .84), (r * 1.0, h * .845), (r * .99, h * .87), (r * .84, h * .90 + r * .30), (r * .52, h * .90 + r * .52), (r * .18, h * .90 + r * .62), (0, h * .90 + r * .63)]
        top.join(lathe(prof, 14, crease=180))
        top.paint(lambda p, c: mix(cream, c, smoothstep(.86, 1.02, p[1] / h) * .55 + .45))
        one.join(top, slot=1)
        m.join(one, (x, 0, z), (tilt, 40 * tilt, tilt * .6))
    return m


def stone(seed, r=.24):
    rng = random.Random(seed)
    m = Tint()
    n = 14
    wob = [1 + .13 * sin(2 * tau * i / n + seed) + rng.uniform(-.07, .07) for i in range(n)]
    rows = []
    for k, y in ((.90, -.06), (1.02, -.01), (1.0, .018), (.90, .032), (.55, .036), (.2, .035)):
        rows.append([(cos(tau * i / n) * r * wob[i] * k, y + .006 * noise(i * .9, k * 5, seed), -sin(tau * i / n) * r * .82 * wob[i] * k) for i in range(n)])
    ids = m.grid(rows, True, 0, True)
    m.face(ids[-1], 0, True)
    def tone(p, c):
        g = clamp(.5 + .8 * noise(p[0] * 12, p[2] * 12, seed))
        e = smoothstep(.55, 1.0, hypot(p[0], p[2] / .82) / r + .35 * noise(p[0] * 9, p[2] * 9, seed + 4))
        return mix(mix((.17, .155, .125), (.30, .275, .225), g), mix(MOSS, MOSS2, g), e * .9)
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


def fallen_leaves(places, seed=4, size=.055):
    rng = random.Random(seed)
    m = Tint()
    for x, y, z in places:
        a, q = rng.uniform(0, tau), size * rng.uniform(.6, 1.25)
        c = mix((.42, .20, .035), (.50, .33, .06), rng.random())
        ids = []
        for u, v, h in ((-.5, 0, 0), (0, -.30, .10), (.5, 0, .04 + .3 * rng.random()), (0, .30, .10)):
            m.now = mul(c, .45 + .3 * rng.random())
            ids.append(m.point((x + q * (u * cos(a) - v * sin(a)), y + q * h, z - q * (u * sin(a) + v * cos(a)))))
        m.face(ids[::1], 0, True)
    return m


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
        ids = []
        for x, y in ((0, 0), (.35, -.42), (1, 0), (.35, .42)):
            m.now = mul(tone, .8 + .4 * x)
            ids.append(m.point(add(p, add(mul(d, q * x), mul(u, q * y)))))
        m.face(ids, 1, True)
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
        o = [(x + r, y, z), (x, y + r, z), (x, y, z + r), (x - r, y, z), (x, y - r, z), (x, y, z - r)]
        i = [m.point(p) for p in o]
        for f in ((0, 1, 2), (1, 3, 2), (3, 4, 2), (4, 0, 2), (1, 0, 5), (3, 1, 5), (4, 3, 5), (0, 4, 5)): m.face(tuple(i[k] for k in f), 0, True)
    return m
