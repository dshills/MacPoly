"""Parts shared by the mountain and castle scenes: eroded peaks, crags, spruces, cut stone, towers and slate roofs."""
from kit import *


# ---- Mountains and ground ------------------------------------------------
def eroded(width, depth, height, lift, seed=1, n=90, rounds=36, talus=1.5):
    """Heights of a mountain carved by running water, as rows[j][i] over n x n squares.
    lift(x, z) from 0 to 1 says where the land rises."""
    rng = random.Random(seed)
    k = n + 1
    dx, dz = width / n, depth / n
    xs = [width * (i / n - .5) for i in range(k)]
    zs = [depth * (j / n - .5) for j in range(k)]
    up = [max(0.0, lift(x, z)) * (1 + .45 * fbm(x * 5 / width, z * 5 / width, 0, 3, seed)) for z in zs for x in xs]
    h = [u * .3 + .05 * rng.random() for u in up]
    around8 = [(-1, 0, dx), (1, 0, dx), (0, -1, dz), (0, 1, dz)] + [(a, b, hypot(dx, dz)) for a in (-1, 1) for b in (-1, 1)]
    near = [[(j + b) * k + i + a for a, b, _ in around8 if 0 <= i + a < k and 0 <= j + b < k] for j in range(k) for i in range(k)]
    far = [[d for a, b, d in around8 if 0 <= i + a < k and 0 <= j + b < k] for j in range(k) for i in range(k)]
    cell = (width / 90) ** 2
    for _ in range(rounds):
        order = sorted(range(k * k), key=h.__getitem__)
        to, gap = list(range(k * k)), [1.0] * (k * k)
        for c in order:
            best = 0.0
            for m, d in zip(near[c], far[c]):
                s = (h[c] - h[m]) / d
                if s > best: best, to[c], gap[c] = s, m, d
        area = [dx * dz / cell] * (k * k)
        for c in reversed(order):
            if to[c] != c: area[to[c]] += area[c]
        for c in order:
            raised = h[c] + up[c] * .12
            if to[c] == c:
                h[c] = raised if up[c] > .02 else h[c]
                continue
            cut = .42 * sqrt(area[c]) / (gap[c] / (width / 90))
            h[c] = max((raised + cut * h[to[c]]) / (1 + cut), h[to[c]])
    top = max(h)
    scale = height / top
    h = [v * scale for v in h]
    for _ in range(6):
        for c in range(k * k):
            for m, d in zip(near[c], far[c]):
                over = h[c] - h[m] - talus * d
                if over > 0:
                    h[c] -= over * .25
                    h[m] += over * .25
    return [h[j * k:(j + 1) * k] for j in range(k)]


def sampler(rows, width, depth):
    """height(x, z) between the points of a height grid."""
    n = len(rows) - 1
    def y(x, z):
        u, v = clamp((x / width + .5) * n, 0, n - 1e-6), clamp((z / depth + .5) * n, 0, n - 1e-6)
        i, j = int(u), int(v)
        return lerp(lerp(rows[j][i], rows[j][i+1], u - i), lerp(rows[j+1][i], rows[j+1][i+1], u - i), v - j)
    return y


def normals(m):
    total = [(0.0, 0.0, 0.0)] * len(m.points)
    for f in m.faces:
        n = m.normal(f)
        for i in f: total[i] = add(total[i], n)
    return [unit(t) for t in total]


def paint(m, field, slot, only=None):
    """Give `slot` to the part of the surface where field(point, normal) is positive, with a clean cut edge."""
    up = normals(m)
    value = [field(p, n) for p, n in zip(m.points, up)]
    faces, slots, smooth, cuts = m.faces, m.slots, m.smooth, {}
    m.faces, m.slots, m.smooth = [], [], []
    def cut(a, b):
        key = (min(a, b), max(a, b))
        if key not in cuts:
            a, b = key
            t = clamp(value[a] / (value[a] - value[b]), .3, .7)
            cuts[key] = m.point(mix(m.points[a], m.points[b], t))
        return cuts[key]
    todo = []
    for f, k, s in zip(faces, slots, smooth):
        mixed = len({value[i] > 0 for i in f}) == 2 and (only is None or k in only)
        todo += [(q, k, s) for q in ([(f[0], a, b) for a, b in zip(f[1:], f[2:])] if mixed else (f,))]
    for f, k, s in todo:
        inside = [value[i] > 0 for i in f]
        if (only is not None and k not in only) or not any(inside):
            m.face(f, k, s)
        elif all(inside):
            m.face(f, slot, s)
        else:
            for half, wanted, kind in ((True, True, slot), (False, False, k)):
                part = []
                for a, b, ia, ib in zip(f, f[1:] + f[:1], inside, inside[1:] + inside[:1]):
                    if ia == wanted: part.append(a)
                    if ia != ib: part.append(cut(a, b))
                if len(part) > 2: m.face(part, kind, s)
    return m


def peaks(width, depth, height, lift, seed=1, n=80, snow=.45, rough=.0, meadow=0.0, rounds=90, talus=3.2, steep=.62):
    """A range of eroded peaks. Slots: 0 low ground, 1 rock, 2 snow. Also returns height(x, z).
    Made to be finished with a subdivide and a displace modifier."""
    rows = eroded(width, depth, height, lift, seed, n, rounds, talus)
    y = sampler(rows, width, depth)
    f = 14 / width
    m = heightfield(width, depth, lambda x, z: y(x, z) + height * rough * fbm(x * f * 2, z * f * 2, 0, 3, seed + 9), n, n).set(1)
    if meadow:
        paint(m, lambda p, q: meadow - p[1] / height + .5 * (q[1] - .8) + .06 * noise(p[0] * f * 2, p[2] * f * 2, 0, seed), 0)
    paint(m, lambda p, q: p[1] / height - snow + .7 * (q[1] - steep) + .12 * noise(p[0] * f * 2, p[2] * f * 2, 0, seed + 3), 2)
    m.smooth = [k != 1 for k in m.slots]
    return m, y


def mountains(s, name, materials, at, width, depth, height, lift, rot=(0, 0, 0), broken=1.0, levels=1, **more):
    """Add peaks() with the modifiers that break its rock into crags. Returns height(x, z)."""
    m, y = peaks(width, depth, height, lift, **more)
    s.mesh(name, m, materials, at, rot)
    s.modifier(name, "subdivide", levels=levels)
    k = 96 / width
    s.modifier(name, "displace", strength=1.2 * broken / k, noiseScale=.6 * k, octaves=5)
    s.modifier(name, "displace", strength=.45 * broken / k, noiseScale=1.5 * k, octaves=5, seed=5)
    return y


def hump(x0, z0, rx, rz, power=1.0):
    """A lift function: one round rise."""
    return lambda x, z: max(0.0, 1 - hypot((x - x0) / rx, (z - z0) / rz)) ** power


def crag(radius, height, seed=1, sides=120, steps=22, top=.72, ledges=5, wobble=.16, flat=.06):
    """A rock island with steep broken sides and a nearly level top. Slots: 0 rock, 1 top."""
    m, rows = Mesh(), []
    def ring(t):
        row = []
        for i in range(sides):
            a = tau * i / sides
            c, s = cos(a), sin(a)
            edge = 1 + wobble * (fbm(c * 2.2, s * 2.2, seed, 4, seed) * 1.6)
            step = (t * ledges) % 1
            out = lerp(1.0, top, (t + .5 * (smoothstep(.55, 1, step) - step) / ledges))
            out += .11 * (ridged(c * 3, s * 3, t * 1.6, 4, seed) - .5) * (1 - .5 * t)
            r = radius * edge * out
            row.append((r * c, height * t + height * .05 * fbm(c * 5, s * 5, t * 3, 3, seed) * (0 if t == 0 else 1), r * s))
        return row
    for j in range(steps + 1): rows.append(ring(j / steps))
    rim = rows[-1]
    for q in (.93, .82, .66, .48, .3, .14):
        rows.append([(x * q, height + flat * height * fbm(x * q * .35, z * q * .35, 0, 3, seed) + (y - height) * q ** 8 + height * .02, z * q) for x, y, z in rim])
    ids = m.grid(rows, True, 0, True, flip=True)
    middle = m.point((0, height * 1.02, 0))
    last = ids[-1]
    for i in range(sides): m.face((last[(i + 1) % sides], last[i], middle), 0, True)
    paint(m, lambda p, q: (q[1] - .78) * 1.4 + .25 * noise(p[0] * .8, p[2] * .8, 0, seed) + (p[1] / height - .85) * 1.2, 1)
    m.smooth = [k != 0 for k in m.slots]
    return m


def spruce(height=7.0, seed=1, spread=.2, branches=190, twigs=11, snow=0.0, bare=.08):
    """A spruce with drooping boughs and hanging twigs. Slots: 0 bark, 1 needles, 2 lighter needles, 3 snow."""
    rng = random.Random(seed)
    m = Mesh()
    m.join(cylinder(height * .017, height * .985, 9, height * .002))
    for b in range(branches):
        f = (b / (branches - 1)) ** 1.12
        y = height * (bare + (.985 - bare) * f)
        a = b * 2.39996 + rng.uniform(-.25, .25)
        r = height * (spread * (1 - f) ** .8 * rng.uniform(.8, 1.12) * smoothstep(-.06, .1, f) + .012)
        out, side = (cos(a), 0, sin(a)), (-sin(a), 0, cos(a))
        rise = lerp(-.02, .55, f)
        def at(s): return add((0, y + r * (rise * s - .62 * s * s + .22 * s ** 4), 0), mul(out, r * s))
        count = max(3, round(twigs * (.35 + .65 * (1 - f))))
        tone = 1 if rng.random() < .62 else 2
        for i in range(count):
            s = .1 + .9 * i / count
            p, w = at(s), r * .4 * (1 - s * .72) + height * .006
            for sign in (-1, 1):
                d = add(add(mul(side, sign * w), mul(out, w * rng.uniform(.5, .9))), (0, -w * rng.uniform(.25, .6), 0))
                half, q = mix((0, 0, 0), d, .45), at(min(1, s + 1.25 / count))
                c = [p, add(p, add(half, mul(out, -w * .1))), add(p, d), add(mix(p, q, .7), mul(half, .9))]
                ids = [m.point(v) for v in c]
                m.face(ids if sign < 0 else ids[::-1], tone, False)
        m.face([m.point(v) for v in (at(.85), add(at(1), mul(side, -r * .07)), at(1.12), add(at(1), mul(side, r * .07)))], tone)
        if rng.random() < snow and r > height * .02:
            left, right, n = [], [], 4
            for i in range(n + 1):
                s = .22 + .8 * i / n
                w = r * .26 * (1 - s * .6) * sin(pi * min(1, .2 + .72 * i / n)) * rng.uniform(.8, 1.15)
                c = add(at(s), (0, height * .005, 0))
                left.append((add(add(c, mul(side, -w)), (0, -w * .34, 0)), add(c, (0, height * .006, 0)), add(add(c, mul(side, w)), (0, -w * .34, 0))))
            m.grid(left, slot=3, flip=True)
    return m


# ---- Cut stone -----------------------------------------------------------
def stones(m, at, w, h, course=.3, block=.55, lift=.05, gap=.012, seed=1, tones=3, keep=None, interlock=False, bends=1, edge=.02, slot=0):
    """Faces of cut stones on a surface. at(u, v, d) gives the point u along, v up and d out from it.
    Needs a wall behind it, which shows as mortar. interlock shifts whole rows, so copies fit side by side."""
    rng = random.Random(seed)
    rows = max(1, round(h / course))
    ch = h / rows
    for r in range(rows):
        shift = rng.uniform(.15, .85) * block * (1 if interlock else -1)
        n = max(1, round(w / block))
        cuts = [0.0]
        for _ in range(n if interlock else n + 1): cuts.append(cuts[-1] + rng.uniform(.7, 1.35))
        size = (w if interlock else w + block) / cuts[-1]
        cuts = [shift + c * size for c in cuts]
        if not interlock: cuts = [0.0] + [c for c in cuts if block * .3 < c < w - block * .3] + [w]
        for a, b in zip(cuts, cuts[1:]):
            u0, u1, v0, v1 = a + gap, b - gap, r * ch + gap, (r + 1) * ch - gap
            if keep and not keep(a, b, r * ch, (r + 1) * ch): continue
            stone(m, at, u0, u1, v0, v1, lift * rng.uniform(.7, 1.25), min(edge, (u1 - u0) / 3, (v1 - v0) / 3), slot + rng.randrange(tones), bends)
    return m


def stone(m, at, u0, u1, v0, v1, d, e, slot, bends=1):
    low, high = [], []
    us = [u0 + (u1 - u0) * i / bends for i in range(bends + 1)]
    vs = [u0 + e + (u1 - u0 - 2 * e) * i / bends for i in range(bends + 1)]
    a = [m.point(at(u, v0, 0)) for u in us]
    b = [m.point(at(u, v0 + e, d)) for u in vs]
    c = [m.point(at(u, v1 - e, d)) for u in vs]
    f = [m.point(at(u, v1, 0)) for u in us]
    for i in range(bends):
        for p, q in ((a, b), (b, c), (c, f)): m.face((p[i], p[i+1], q[i+1], q[i]), slot)
    m.face((a[0], b[0], c[0], f[0]), slot)
    m.face((b[-1], a[-1], f[-1], c[-1]), slot)


def flat(origin, turn=0.0):
    """A place function for stones() on an upright wall. turn 0 faces +Z, 90 faces +X."""
    a = turn * pi / 180
    c, s = cos(a), sin(a)
    return lambda u, v, d: (origin[0] + u * c + d * s, origin[1] + v, origin[2] - u * s + d * c)


def round_wall(radius, flare=0.0, height=1.0):
    """A place function for stones() around a tower. flare widens the foot."""
    def at(u, v, d):
        r = radius + flare * (1 - v / height) ** 2 + d
        return (r * sin(u / radius), v, r * cos(u / radius))
    return at


def slates(m, at, w, h, row=.2, width=.2, thick=.018, seed=1, tones=3, span=None, slot=0, round_end=True, lap=1.5):
    """Overlapping slates. at(u, v, d): v is 0 at the eave. span(v) gives the start and end of a row in u."""
    rng = random.Random(seed)
    rows = max(1, round(h / row))
    row = h / rows
    for r in range(rows):
        v0, v1 = r * row, min(h, (r + lap) * row)
        u0, u1 = span(r * row) if span else (0, w)
        n = max(1, round((u1 - u0) / width))
        s = (u1 - u0) / n
        for i in range(n):
            a = u0 + (i + (.5 if r % 2 else 0)) * s
            b, t = a + s * .96, thick * rng.uniform(.9, 1.7)
            if not span and b > w + s * .2: b = w
            if b - a < s * .2: continue
            tone = slot + rng.randrange(tones)
            drop = row * .22 if round_end else 0
            low = [(a, v0 + drop), (lerp(a, b, .25), v0 + drop * .25), (lerp(a, b, .75), v0 + drop * .25), (b, v0 + drop)] if round_end else [(a, v0), (b, v0)]
            front = [m.point(at(u, v, t * 2)) for u, v in low]
            back = [m.point(at(u, v, t * .6)) for u, v in low]
            m.face(front + [m.point(at(b, v1, thick * .3)), m.point(at(a, v1, thick * .3))], tone)
            for p, q, x, y in zip(front, front[1:], back, back[1:]): m.face((x, y, q, p), tone)
    return m


# ---- Towers --------------------------------------------------------------
class Towers:
    """Round towers that share their stones, battlements and roofs, so each more tower costs little.
    stone: three stone colours and mortar. slate: three slate colours. The rest are single names."""
    R, STOREY = 2.0, 2.4

    def __init__(self, s, stone, slate, metal, glow, prefix="Tower", merlons=12, pitch=2.2, course=.3, block=.6):
        self.s, self.prefix, self.count = s, prefix, 0
        R, H = self.R, self.STOREY
        quarter = R * pi / 2
        self.parts = {}
        def part(name, mesh, materials): self.parts[name] = (f"{prefix}{name}", mesh, materials)
        part("Wall", stones(Mesh(), round_wall(R - .04), quarter, H, course, block, seed=3, interlock=True, bends=2), stone[:3])
        part("Foot", stones(Mesh(), round_wall(R - .02, .3, 1.2), quarter, 1.2, .4, .8, lift=.06, seed=8, interlock=True, bends=2), stone[:3])
        core = lathe([(R + .3, 0), (R + .14, .4), (R + .03, .8), (R - .03, 1.2), (R - .03, H)], 48)
        part("Core", core, stone[3])
        part("Crown", self.crown(R, merlons), [*stone[:3], stone[3]])
        self.pitch = pitch
        cone = R * .97
        run = hypot(cone, cone * pitch)
        def on(u, v, d):
            t = v / run
            r = cone * (1 - t) + cone * .1 * max(0, 1 - t * 4) ** 2 + d * .9
            return (r * sin(u), cone * pitch * t + d * .4, r * cos(u))
        def span(v): return (0, pi / 3)
        m = Mesh()
        rows = 24
        for r in range(rows):
            v = run * .985 * r / rows
            many = max(1, round(cone * (1 - v / run) * pi / 3 / .23))
            slates(m, lambda u, w, d, v=v: on(u, v + w, d), pi / 3, run / rows, run / rows, pi / 3 / many, seed=r + 1, span=lambda _, r=r, many=many: (0 if r % 2 else pi / 6 / many,) + (pi / 3 + (0 if r % 2 else pi / 6 / many),))
        part("Slates", m, slate)
        roof = lathe([(cone * 1.1, -.02), (cone * 1.02, cone * pitch * .06), (cone * .75, cone * pitch * .25), (.02, cone * pitch * .985)], 48)
        roof.join(lathe([(0, -.03), (cone * 1.1, -.02)], 48))
        part("Cone", roof, slate[1])
        top = cone * pitch
        part("Finial", lathe([(.09, 0), (.1, .1), (.05, .16), (.05, .3), *[(.05 + .1 * sin(pi * i / 8), .3 + .2 * i / 8) for i in range(9)], (.03, .52), (.02, .9), *[(.02 + .04 * sin(pi * i / 6), .9 + .08 * i / 6) for i in range(7)], (.012, 1.0), (0, 1.5)], 20), metal)
        part("Slit", self.slit(), [stone[0], stone[1], glow])
        self.made = set()

    def crown(self, R, merlons):
        """Corbels, a walkway and battlements, from Y = 0 to 1.75."""
        m = Mesh()
        many = merlons * 2
        for i in range(many):
            a = 360 * i / many
            for w, h, d, y in ((.24, .2, .22, 0), (.26, .2, .4, .2)):
                b = box(w, h, d)
                p = rotate((0, 0, R + d / 2 - .1), (0, a, 0))
                m.join(b, (p[0], y, p[2]), (0, a, 0), slot=i % 3)
        m.join(lathe([(R - .1, .4), (R + .36, .4), (R + .4, .44), (R + .4, .56), (R + .36, .6), (R + .3, .6), (R + .3, 1.0), (R - .05, 1.0), (R - .05, .62), (0, .62)], 64, slot=3))
        ring = tau * (R + .3)
        stones(m, lambda u, v, d: (((R + .29 + d) * sin(u / (R + .3))), .6 + v, (R + .29 + d) * cos(u / (R + .3))), ring, .42, .21, .5, lift=.04, seed=5, interlock=True, bends=2)
        for i in range(merlons):
            a = 360 * (i + .5) / merlons
            w = tau * R / merlons * .62
            p = rotate((0, 0, R + .14), (0, a, 0))
            m.join(box(w, .65, .4, .025, 1), (p[0], 1.0, p[2]), (0, a, 0), slot=i % 3)
            m.join(box(w + .1, .1, .52, .03, 1), (p[0], 1.65, p[2]), (0, a, 0), slot=(i + 2) % 3)
        return m

    @staticmethod
    def slit(w=.34, h=1.15):
        """A narrow window with a stone surround on the plane Z = 0. Slots: 0 and 1 stone, 2 glow."""
        m = Mesh()
        t = .17
        for sign in (-1, 1):
            for i in range(4): m.join(box(t + (.07 if i % 2 else 0), h / 4 - .008, .2, .018, 1), (sign * (w / 2 + (t + (.07 if i % 2 else 0)) / 2), h * i / 4, 0), slot=i % 2)
        m.join(box(w + .55, .14, .3, .025, 1), (0, -.145, 0))
        m.join(box(w + .5, .2, .22, .025, 1), (0, h, 0), slot=1)
        m.join(box(w, h, .02), (0, 0, -.06), slot=2)
        m.join(box(.028, h, .03), (0, 0, -.035), slot=1)
        for i in range(1, 4): m.join(box(w, .024, .026), (0, h * i / 4, -.035), slot=1)
        return m

    def put(self, part, at, rot=(0, 0, 0), scale=(1, 1, 1)):
        name, mesh, materials = self.parts[part]
        self.count += 1
        if part not in self.made:
            self.made.add(part)
            self.s.mesh(name, mesh, materials, at, rot, scale)
        else:
            self.s.instance(name, f"{self.prefix}_{part}_{self.count}", at, rot, scale)

    def tower(self, at, radius, height, roof=True, crown=True, windows=(), foot=True, pitch=1.0, turn=0.0):
        """height is up to the battlements. windows: (degrees about Y from +Z, height, scale)."""
        x, y, z = at
        k = radius / self.R
        floors = max(1, round(height / (self.STOREY * k ** .5)))
        sy = height / (floors * self.STOREY)
        for f in range(floors):
            base = y + f * self.STOREY * sy
            if f == 0: self.put("Core", (x, base, z), (0, 0, 0), (k, sy, k))
            for q in range(4): self.put("Wall", (x, base, z), (0, turn + 90 * q + 137 * f, 0), (k, sy, k))
        core = f"{self.prefix}_Shaft_{self.count}"
        self.s.mesh(core, lathe([(radius - .035 * k, 0), (radius - .035 * k, height + .1)], 48), self.parts["Core"][2], at)
        if foot:
            for q in range(4): self.put("Foot", (x, y, z), (0, turn + 90 * q, 0), (k, k, k))
        top = y + height
        if crown:
            self.put("Crown", (x, top, z), (0, turn, 0), (k, k, k))
            top += .72 * k
        if roof:
            r = k * (.98 if crown else 1.16)
            for q in range(6): self.put("Slates", (x, top, z), (0, 60 * q, 0), (r, r * pitch, r))
            self.put("Cone", (x, top, z), (0, 0, 0), (r, r * pitch, r))
            self.put("Finial", (x, top + self.R * .97 * self.pitch * r * pitch * .965, z), (0, 0, 0), k ** .5)
        for turn_, up, size in windows:
            p = rotate((0, 0, radius + .015), (0, turn_, 0))
            self.put("Slit", (x + p[0], y + up, z + p[2]), (0, turn_, 0), size)
        return top


def mats(s, name, colors, rough, **more):
    """One material for each colour, named name1, name2 and so on."""
    names = []
    for i, c in enumerate(colors, 1):
        names.append(f"{name}{i}")
        s.material(names[-1], c, rough + .04 * (i - 1), **more)
    return names


# ---- Walls, arches and bridges -------------------------------------------
def arched_wall(x0, x1, height, depth, arches, course=.3, block=.55, ring=.34, seed=1, tones=3, interlock=False, ends=(False, False), base=0.0, soffit=True, lift=.045):
    """A cut stone wall along X with round arches (centre x, radius, spring height) through it, centred in Z.
    Slots: `tones` stone colours, then mortar. interlock lets copies fit side by side. ends dresses the two ends."""
    m, z = Mesh(), depth / 2
    outline = [(x0, base)]
    for cx, r, spring in arches:
        outline.append((cx - r, base))
        outline += [(cx - r * cos(pi * i / 24), spring + r * sin(pi * i / 24)) for i in range(25)]
        outline.append((cx + r, base))
    outline += [(x1, base), (x1, height), (x0, height)]
    m.join(prism(outline, depth), slot=tones)
    low = min([a[2] for a in arches], default=base)
    low = base + max(1, round((low - base) / course)) * course if arches else base
    edges = [x0] + [e for cx, r, _ in arches for e in (cx - r, cx + r)] + [x1]
    for side, turn in ((z, 0), (-z, 180)):
        for i in range(0, len(edges), 2):
            a, b = edges[i], edges[i + 1]
            if b - a > .05 and low > base:
                stones(m, flat((a if turn == 0 else b, base, side), turn), b - a, low - base, course, block, lift, seed=seed + i + turn, tones=tones)
        def free(u0, u1, v0, v1):
            p, q = (x0 + u0, x0 + u1) if turn == 0 else (x1 - u1, x1 - u0)
            for cx, r, spring in arches:
                for x in (p, (p + q) / 2, q, clamp(cx, p, q)):
                    if hypot(x - cx, max(0, low + v0 - spring)) < r + ring * .2: return False
            return True
        stones(m, flat((x0 if turn == 0 else x1, low, side), turn), x1 - x0, height - low, course, block, lift, seed=seed + 50 + turn, tones=tones, keep=free, interlock=interlock)
        for cx, r, spring in arches:
            n = max(7, round(pi * r / .34)) | 1
            sign = 1 if turn == 0 else -1
            def at(u, v, d): return (cx - sign * (r + v) * cos(u), spring + (r + v) * sin(u), side + sign * d)
            for i in range(n):
                key = i == n // 2
                stone(m, at, pi * i / n + .012 / r, pi * (i + 1) / n - .012 / r, 0, ring * (1.3 if key else 1), lift * (2.2 if key else 1.6), .03 if r > .8 else .015, (i * 2 + seed) % tones)
    if soffit:
        for cx, r, spring in arches:
            def under(u, v, d): return (cx - (r - d) * cos(u / r), spring + (r - d) * sin(u / r), v - z)
            stones(m, under, pi * r, depth, block, course * 1.2, lift * .6, seed=seed + 7, tones=tones)
            if spring > base:
                stones(m, flat((cx - r, base, z), 90), depth, spring - base, course, block, lift * .6, seed=seed + 11, tones=tones)
                stones(m, flat((cx + r, base, -z), -90), depth, spring - base, course, block, lift * .6, seed=seed + 12, tones=tones)
    if ends[0]: stones(m, flat((x0, base, -z), -90), depth, height - base, course, block, lift, seed=seed + 13, tones=tones)
    if ends[1]: stones(m, flat((x1, base, z), 90), depth, height - base, course, block, lift, seed=seed + 14, tones=tones)
    return m


def battlement(length_x, depth, merlon=.75, gap=.5, height=.75, seed=1, tones=3):
    """A walkway edge along X with merlons on the +Z side, on Y = 0. Slots: stone colours."""
    m = Mesh()
    rng = random.Random(seed)
    m.join(box(length_x, .16, depth + .22, .03, 1), slot=1)
    n = max(1, round((length_x + gap) / (merlon + gap)))
    pitch = (length_x + gap) / n
    z = depth / 2 - .1
    m.join(box(length_x, .42, .34, .02, 1), (0, .16, z), slot=0)
    for i in range(n):
        x = -length_x / 2 + pitch * (i + .5) - gap / 2
        w = pitch - gap
        m.join(box(w / 2 - .008, height, .36, .025, 1), (x - w / 4, .58, z), slot=rng.randrange(tones))
        m.join(box(w / 2 - .008, height, .36, .025, 1), (x + w / 4, .58, z), slot=rng.randrange(tones))
        m.join(box(w + .1, .1, .48, .03, 1), (x, .58 + height, z), slot=rng.randrange(tones))
    return m


def torch(size=1.0):
    """A wall torch that leans out toward +Z from the plane Z = 0. Slots: 0 iron, 1 flame."""
    m = Mesh()
    m.join(box(.12, .34, .03, .01, 1), (0, -.17, .015))
    m.join(tube([(0, -.08, .02), (0, -.1, .16), (0, -.02, .28), (0, .1, .3)], .018, 8))
    m.join(lathe([(0, .08), (.05, .09), (.09, .2), (.11, .3), (.095, .3), (.07, .2), (0, .18)], 16), (0, 0, .3))
    for i in range(6):
        a = tau * i / 6
        m.join(tube([(.1 * cos(a), .29, .3 + .1 * sin(a)), (.125 * cos(a), .4, .3 + .125 * sin(a))], .008, 5))
    for x, z, h, lean in ((0, 0, .34, .02), (.03, .02, .24, -.03), (-.03, .01, .2, -.02)):
        flame = lathe([(0, 0), (.035, .03), (.055, .09), (.045, .16), (.02, .26), (0, .34)], 14, crease=180)
        m.join(flame.bend(lambda a, b, c: (a + lean * sin(b * 12), b, c)), (x, .2, .3 + z), (0, 0, 0), h / .34, slot=1)
    if size != 1: m.bend(lambda x, y, z: (x * size, y * size, z * size))
    return m


def plank_door(width, height, seed=1, boards=6):
    """A round-headed door leaf pair on Y = 0 facing +Z. Slots: 0 and 1 wood, 2 iron."""
    rng = random.Random(seed)
    m, r = Mesh(), width / 2
    spring = height - r
    for i in range(boards):
        a, b = -r + width * i / boards + .006, -r + width * (i + 1) / boards - .006
        tops = [(x, spring + sqrt(max(0, r * r - x * x))) for x in (b, (a + b) / 2, a)]
        m.join(prism([(a, 0), (b, 0), *tops], .07 + rng.uniform(0, .015)), slot=i % 2)
    for y in (.18, .5, .8):
        for s in (-1, 1): m.join(box(r * .86, .07, .02, .006, 1), (s * r * .52, spring * y + .1, .05), slot=2)
        for i in range(boards): m.join(sphere(.02, 5, 3), (-r + width * (i + .5) / boards, spring * y + .135, .06), slot=2)
    for s in (-1, 1): m.join(torus(.07, .012, 16, 6), (s * .12, spring * .62, .075), (90, 0, 0), slot=2)
    return m


def banner(width, height, seed=1, folds=2.5, nx=12, ny=16):
    """Hanging cloth on the plane Z = 0, down from the origin. Slot 0. Give it doubleSided=True."""
    m = Mesh()
    m.grid([[(width * (i / nx - .5), -height * (1 - j / ny), .05 * width * sin(folds * tau * i / nx + seed + j * .12) * (1 - j / ny) ** .5) for i in range(nx + 1)] for j in range(ny + 1)])
    return m


def crossed_banner(width, height, bar=.085):
    """A white diagonal cross on blue cloth, down from the origin. Slots: 0 field, 1 cross. Materials need doubleSided=True."""
    m = Mesh()
    n = 24
    for i in range(n):
        x0, x1 = i / n - .5, (i + 1) / n - .5
        def p(x, v): return m.point((width * x, height * (v - .5) - height / 2, .05 * width * sin(x * 14 + v * 2) * (.5 - v + .1)))
        def cuts(x): return [-.5, clamp(-abs(x) - bar, -.5, .5), clamp(-abs(x) + bar, -.5, .5), clamp(abs(x) - bar, -.5, .5), clamp(abs(x) + bar, -.5, .5), .5]
        a, b = cuts(x0), cuts(x1)
        a, b = sorted(a), sorted(b)
        middle = min(abs(x0), abs(x1)) < bar
        for k in range(5):
            m.face([p(x0, a[k] + .5), p(x1, b[k] + .5), p(x1, b[k+1] + .5), p(x0, a[k+1] + .5)], 1 if k in (1, 3) or (middle and k == 2) else 0, True)
    return m


def lozenge_banner(width, height, across=4, down=7):
    """Bavarian lozenges in two colours, hanging down from the origin. Materials need doubleSided=True."""
    m = Mesh()
    def p(u, v): return m.point((width * u, -height * v, .05 * width * sin(u * 14 + v * 2) * (v + .1)))
    n, rows = across * 2, down * 2
    ids = [[p(i / n - .5, j / rows) for i in range(n + 1)] for j in range(rows + 1)]
    for j in range(rows):
        for i in range(n):
            a, b, c, d = ids[j + 1][i], ids[j + 1][i + 1], ids[j][i + 1], ids[j][i]
            if (i + j) % 2: pair = ((a, b, d), (i + j + 1) // 2 + (i - j + 1) // 2), ((b, c, d), (i + j + 1) // 2 + (i - j + 1) // 2 + 1)
            else: pair = ((a, b, c), (i + j) // 2 + (i - j) // 2 + 1), ((a, c, d), (i + j) // 2 + (i - j) // 2)
            for face, tone in pair: m.face(face, tone % 2, True)
    return m


def tufts(radius, blades=170, height=.22, seed=1, tones=2):
    """A round patch of grass or heather to copy about."""
    return grass(radius * 2, radius * 2, blades, height, seed, where=lambda x, z: hypot(x, z) < radius, tones=tones)


# ---- Snow and chalets ----------------------------------------------------
class Group:
    """Places parts relative to one spot that is turned about Y."""
    def __init__(self, s, name, at, turn=0.0):
        self.s, self.name, self.at, self.turn, self.made = s, name, at, turn, {}

    def spot(self, at, rot=(0, 0, 0)):
        around = (0, self.turn, 0)
        x, y, z = (rotate(rotate(v, rot), around) for v in ((1, 0, 0), (0, 1, 0), (0, 0, 1)))
        side = sqrt(x[0] ** 2 + x[1] ** 2)
        turned = (atan2(y[2], z[2]), atan2(-x[2], side), atan2(x[1], x[0])) if side > 1e-6 else (atan2(-z[1], y[1]), atan2(-x[2], side), 0)
        return add(rotate(at, around), self.at), tuple(a * 180 / pi for a in turned)

    def add(self, name, mesh, materials, at=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
        """The first use of a name makes the mesh. Later uses make copies. mesh may be a function."""
        self.made[name] = self.made.get(name, 0) + 1
        full = f"{self.name}{name}"
        if self.made[name] == 1: self.s.mesh(full, mesh() if callable(mesh) else mesh, materials, *self.spot(at, rot), scale)
        else: self.s.instance(full, f"{full}{self.made[name]}", *self.spot(at, rot), scale)


def snow_roof(half, depth, pitch, thick=.26, seed=1, nx=36, nz=18, ragged=0.0):
    """Snow over a gable roof whose ridge runs along Z through the origin. half is the width of one slope in X."""
    m = Mesh()
    def edge(t): return 1.0 if abs(t) < .9 else sqrt(max(0, 1 - ((abs(t) - .9) / .1) ** 2))
    def at(i, j):
        u, v = 2 * i / nx - 1, 2 * j / nz - 1
        u = (abs(u) ** .8) * (1 if u > 0 else -1)
        v = (abs(v) ** .8) * (1 if v > 0 else -1)
        x = u * half * (1 + ragged * fbm(v * 5, seed, 0, 2, seed) * smoothstep(.5, 1, abs(u)))
        z = v * depth / 2
        t = thick * edge(u) * edge(v) * (1 + .35 * fbm(x * .9, z * .9, 0, 3, seed))
        return (x, -sqrt((x * pitch) ** 2 + (.35 * thick) ** 2) + .35 * thick + t * sqrt(1 + pitch * pitch) - (.02 if t < .001 else 0), z)
    m.grid([[at(i, j) for i in range(nx + 1)] for j in range(nz + 1)], flip=True)
    return m


def icicles(length_x, count=30, size=.32, seed=1):
    """A row of icicles hanging from Y = 0 along X."""
    rng = random.Random(seed)
    m = Mesh()
    for _ in range(count):
        h = size * rng.random() ** 1.7 + .05
        m.join(lathe([(0, -h), (.012 + h * .02, -h * .5), (.02 + h * .05, 0), (0, .01)], 5, crease=100), (rng.uniform(-.5, .5) * length_x, 0, rng.uniform(-.02, .02)))
    return m


def shutter_window(w=.8, h=1.05, shutters=True, box_=True, seed=1):
    """A window with mullions, shutters and a snowy flower box, on the wall plane Z = 0, base at Y = 0.
    Slots: 0 frame, 1 glow, 2 shutter, 3 dark wood, 4 snow, 5 leaves, 6 curtain."""
    m = Mesh()
    f = .07
    for x in (-1, 1): m.join(box(f, h, .12, .012, 1), (x * (w - f) / 2, 0, .03))
    for y in (0, h - f): m.join(box(w, f, .12, .012, 1), (0, y, .03))
    m.join(box(.045, h - 2 * f, .06, .008, 1), (0, f, .03))
    for y in (1, 2): m.join(box(w - 2 * f, .03, .05), (0, h * y / 3, .03))
    m.join(box(w - 2 * f, h - 2 * f, .01), (0, f, .005), slot=1)
    for s in (-1, 1):
        cloth = Mesh()
        cloth.grid([[(s * lerp(w / 2 - f, w * (.2 - .13 * k / 6), i / 8), f + (h - 2 * f) * k / 6, .014 + .006 * sin(i * 1.9)) for i in range(9)] for k in range(7)], flip=s > 0)
        m.join(cloth, slot=6)
    m.join(box(w + .16, .06, .2, .012, 1), (0, -.06, .06), slot=3).join(box(w + .14, .08, .16, .012, 1), (0, h, .05), slot=3)
    m.join(box(w + .12, .05, .17, .024, 2), (0, h + .075, .06), slot=4)
    if shutters:
        for s in (-1, 1):
            x = s * (w / 2 + w * .25 + .02)
            for a in (-1, 1): m.join(box(.05, h, .035, .008, 1), (x + a * (w * .25 - .025), 0, .03), slot=2)
            for y in (0, h / 2 - .025, h - .05): m.join(box(w * .5, .05, .035, .008, 1), (x, y, .03), slot=2)
            n = round(h / .085)
            for i in range(n): m.join(box(w * .5 - .08, .06, .012), (x, .04 + (h - .1) * i / n, .025), (-24, 0, 0), slot=2)
    if box_:
        m.join(box(w + .08, .17, .2, .015, 1), (0, -.24, .16), slot=3)
        rng = random.Random(seed)
        for _ in range(34): _leaf_at(m, (rng.uniform(-.5, .5) * w, -.08, .16 + rng.uniform(-.07, .07)), rng, 5)
        m.join(sphere(1, 16, 8), (0, -.075, .16), scale=(w * .5, .05, .09), slot=4)
    return m


def _leaf_at(m, p, rng, slot, size=.12):
    a, h = rng.uniform(0, tau), rng.uniform(.5, 1) * size
    tip = (p[0] + cos(a) * size * .5, p[1] + h, p[2] + sin(a) * size * .5)
    side = (-sin(a) * size * .16, 0, cos(a) * size * .16)
    c = mix(p, tip, .5)
    m.face([m.point(q) for q in (p, add(c, side), tip, sub(c, side))], slot)


def baluster(h=.72):
    """A flat, cut-out board baluster."""
    side = [(.035, 0), (.055, .1), (.03, .2), (.062, .36), (.03, .52), (.055, .62), (.035, h)]
    m = Mesh()
    m.join(prism(side + [(-x, y) for x, y in reversed(side)], .028))
    return m


def beam(m, a, b, w, d, slot, z):
    """A timber on a wall in the XY plane from a to b."""
    size, turn = hypot(b[0] - a[0], b[1] - a[1]), atan2(b[1] - a[1], b[0] - a[0])
    m.join(box(size, w, d, .012, 1), ((a[0] + b[0]) / 2 + sin(turn) * w / 2, (a[1] + b[1]) / 2 - cos(turn) * w / 2, z), (0, 0, turn * 180 / pi), slot=slot)
    return m


CHALET = ("stone", "wood", "frame", "glow", "shutter", "snow", "leaf", "ice", "iron", "plaster")


def chalet(s, name, at, turn, look, W=8.4, D=7.0, stone_h=2.6, wood_h=2.6, pitch=.5, eave=1.25, framed=False, chimney=True):
    """A snow-covered alpine house. Its gable faces +Z. look maps each word in CHALET to a material,
    with four names for stone (three tones and mortar) and three for wood."""
    g = Group(s, name, at, turn)
    st, wd = look["stone"], look["wood"]
    wall = wd if not framed else [look["plaster"]] * 3
    # Stone floor, with the door in front
    m = arched_wall(-W / 2, W / 2, stone_h, .4, [(-W * .02, .62, 1.55)], .3, .55, .22, seed=3)
    g.add("", m, st, (0, 0, D / 2 - .2))
    g.add("StoneBack", lambda: arched_wall(-W / 2, W / 2, stone_h, .4, [], .42, .9, seed=5), st, (0, 0, -D / 2 + .2))
    for x in (-1, 1): g.add("StoneSide", lambda: arched_wall(-D / 2, D / 2, stone_h, .4, [], .42, .9, seed=7), st, (x * (W / 2 - .2), 0, 0), (0, 90 * x, 0))
    g.add("Door", lambda: plank_door(1.22, 2.15), [wd[0], wd[1], look["iron"]], (-W * .02, 0, D / 2 - .28))
    m = Mesh()
    for i in range(2): m.join(box(2.0 - .4 * i, .13, .9 - .35 * i, .03, 1), (0, .13 * i, 0), slot=i)
    g.add("Step", m, st[:3], (-W * .02, 0, D / 2 + .4))
    # Upper floor and gables
    top, ridge = stone_h + wood_h, stone_h + wood_h + W / 2 * pitch
    w2 = W + .5
    def boards(m, u0, width, y0, y1, z, face, peak=False):
        row = .24
        for r in range(round((y1 - y0) / row)):
            y = y0 + r * row
            half = width / 2 if not peak else (y1 - y - row * .6) / (y1 - y0) * width / 2
            if half < .15: continue
            stones(m, flat((u0 - half if face == 0 else u0 + half, y, z), face), 2 * half, row, row, 2.6, .035, .004, seed=r + int(z * 7), tones=3, edge=.022)
    if framed:
        for z, face in ((D / 2 + .25, 0),):
            m = Mesh()
            m.join(box(w2, wood_h, .1), (0, stone_h, z * .995 - (.05 if z > 0 else -.05)), slot=3)
            m.join(prism([(-w2 / 2, 0), (w2 / 2, 0), (0, w2 / 2 * pitch)], .1), (0, top, z - (.05 if z > 0 else -.05)), slot=3)
            sign = 1 if z > 0 else -1
            zz = z + sign * .02
            xs = [-w2 / 2 + .1 + (w2 - .2) * i / 6 for i in range(7)]
            for x in xs: beam(m, (x, stone_h), (x, top), .17, .08, int(abs(x) * 10) % 2, zz)
            for y in (stone_h + .08, stone_h + .85, top - .08): beam(m, (-w2 / 2, y), (w2 / 2, y), .17, .09, 1, zz)
            for i in (0, 5): beam(m, (xs[i], stone_h + (.95 if i else top - stone_h - .1)), (xs[i+1], stone_h + (top - stone_h - .1 if i else .95)), .13, .07, 0, zz)
            for i in range(6):
                beam(m, (xs[i], stone_h + .15), (xs[i+1], stone_h + .8), .11, .06, 2, zz)
                beam(m, (xs[i], stone_h + .8), (xs[i+1], stone_h + .15), .11, .06, 2, zz)
            for i in range(1, 6): beam(m, (xs[i], top), (xs[i], top + (w2 / 2 - abs(xs[i])) * pitch), .15, .08, 1, zz)
            beam(m, (-w2 * .27, top + w2 * .23 * pitch), (w2 * .27, top + w2 * .23 * pitch), .15, .085, 0, zz)
            for turned in (0, 180): g.add("Gable", m, [*wd, look["plaster"]], rot=(0, turned, 0))
        for x in (-1, 1):
            m = Mesh()
            m.join(box(D + .4, wood_h, .1), (0, stone_h, -.05), slot=3)
            xs = [-(D + .4) / 2 + .1 + (D + .2) * i / 5 for i in range(6)]
            for q in xs: beam(m, (q, stone_h), (q, top), .17, .08, 1, .02)
            for y in (stone_h + .08, stone_h + .85, top - .08): beam(m, (-(D + .4) / 2, y), ((D + .4) / 2, y), .17, .09, 1, .02)
            for i in range(5): beam(m, (xs[i], stone_h + .15), (xs[i+1], stone_h + .8), .11, .06, 2, .02)
            g.add("SideFrame", m, [*wd, look["plaster"]], (x * w2 / 2, 0, 0), (0, 90 * x, 0))
    else:
        for z, face in ((D / 2 + .25, 0),):
            m = Mesh()
            m.join(box(w2 - .02, wood_h, .1), (0, stone_h, z - (.05 if z > 0 else -.05)), slot=1)
            m.join(prism([(-w2 / 2, 0), (w2 / 2, 0), (0, w2 / 2 * pitch)], .1), (0, top, z - (.05 if z > 0 else -.05)), slot=1)
            boards(m, 0, w2, stone_h, top, z, face)
            boards(m, 0, w2, top, top + w2 / 2 * pitch, z, face, True)
            sign = 1 if z > 0 else -1
            for x in (-w2 / 2 + .09, w2 / 2 - .09): m.join(box(.2, wood_h, .2, .02, 1), (x, stone_h, z - sign * .02), slot=1)
            for turned in (0, 180): g.add("Gable", m, wd, rot=(0, turned, 0))
        for x in (-1, 1):
            def side():
                m = Mesh()
                m.join(box(D + .48, wood_h, .1), (0, stone_h, -.05), slot=1)
                boards(m, 0, D + .5, stone_h, top, 0, 0)
                return m
            g.add("SideWall", side, wd, (x * w2 / 2, 0, 0), (0, 90 * x, 0))
    m = Mesh()
    for x in range(round(w2 / .55) + 1): m.join(box(.16, .2, D + .9, .02, 1), (-w2 / 2 + .1 + (w2 - .2) * x / round(w2 / .55), stone_h - .12, 0), slot=x % 2)
    g.add("Joists", m, wd)
    # Balcony
    out, by, front = 1.05, stone_h + .06, D / 2 + .25
    m = Mesh()
    bw = w2 + .7
    m.join(planks(bw, out, 5, .05), (0, by + .05, front + out / 2))
    m.join(box(bw, .2, .1, .02, 1), (0, by - .16, front + out - .05), slot=1)
    for y, h, d in ((.12, .09, .09), (.9, .1, .15)): m.join(box(bw, h, d, .02, 1), (0, by + y, front + out - .08), slot=1)
    for x in range(6): m.join(box(.13, .98, .13, .02, 1), (-bw / 2 + .065 + (bw - .13) * x / 5, by, front + out - .08), slot=0)
    for sign in (-1, 1):
        for y, h in ((.12, .09), (.9, .1)): m.join(box(.09, h, out - .1, .015, 1), (sign * (bw / 2 - .05), by + y, front + out / 2 - .05), slot=1)
    for x in range(4):
        px = -w2 / 2 + .3 + (w2 - .6) * x / 3
        m.join(tube([(px, by - .75, front - .2), (px, by - .35, front + .3), (px, by - .1, front + .8)], [.08, .07, .08], 8), slot=0)
    g.add("Balcony", m, wd)
    n = round(bw / .2)
    for i in range(n):
        if (i + .5) * 5 / n % 1 < .5 / n * 5: continue
        g.add("Baluster", baluster, wd[2], (-bw / 2 + bw * (i + .5) / n, by + .2, front + out - .08))
    for sign in (-1, 1):
        for i in range(4): g.add("Baluster", baluster, wd[2], (sign * (bw / 2 - .05), by + .2, front + .12 + .2 * i), (0, 90, 0))
    g.add("RailSnow", lambda: box(bw - .1, .09, .15, .045, 3), look["snow"], (0, by + 1.0, front + out - .08))
    # Windows
    win = [look["frame"], look["glow"], look["shutter"], wd[1], look["snow"], look["leaf"], look["curtain"]]
    for x in (-.32, 0, .32): g.add("Window", lambda: shutter_window(.82, 1.12, seed=2), win, (x * w2, stone_h + 1.0, front + .04))
    for x in (-.31, .29): g.add("Window", None, win, (x * W, 1.0, D / 2 + .085))
    g.add("AtticWindow", lambda: shutter_window(.62, .72, box_=False), win, (0, top + .5, front + .04))
    for sign in (-1, 1):
        for z in (-.25, .25):
            g.add("Window", None, win, (sign * (w2 / 2 + .04), stone_h + 1.0, z * D), (0, 90 * sign, 0))
            g.add("Window", None, win, (sign * (W / 2 + .085), 1.0, z * D), (0, 90 * sign, 0))
    # Roof
    half, depth = w2 / 2 + eave, D + .5 + 2 * eave
    m, slope = Mesh(), atan2(pitch, 1)
    run = half / cos(slope)
    for sign in (-1, 1):
        turn_ = -sign * slope * 180 / pi
        c = (sign * half / 2, ridge - half / 2 * pitch, 0)
        m.join(box(run, .08, depth, .012, 1), c, (0, 0, turn_), slot=1)
        for i in range(12): m.join(box(run - .1, .13, .1, .01, 1), (c[0] - sign * .13 * sin(slope), c[1] - .13 * cos(slope), -depth / 2 + .25 + (depth - .5) * i / 11), (0, 0, turn_), slot=0)
        for z in (-1, 1): m.join(box(run + .06, .3, .07, .015, 1), (c[0] - sign * .16 * sin(slope), c[1] - .17, z * (depth / 2 + .01)), (0, 0, turn_), slot=2)
    for x in (-w2 / 2 + .1, -w2 / 4, 0, w2 / 4, w2 / 2 - .1): m.join(box(.2, .22, depth - .15, .025, 1), (x, ridge - abs(x) * pitch - .36, 0), slot=1)
    g.add("Roof", m, wd)
    g.add("RoofSnow", lambda: snow_roof(half + .06, depth + .12, pitch, .32, 3), look["snow"], (0, ridge + .06, 0))
    for sign in (-1, 1): g.add("Icicles", lambda: icicles(depth - .3, 30), look["ice"], (sign * (half + .02), ridge - half * pitch - .02, 0), (0, 90, 0))
    if chimney:
        g.add("Chimney", lambda: arched_wall(-.42, .42, 2.0, .7, [], .2, .32, seed=4, ends=(True, True), lift=.03), st, (W * .22, ridge - W * .22 * pitch - .5, -D * .16))
        m = Mesh()
        m.join(box(1.04, .1, .9, .03, 1), slot=1)
        for x in (-1, 1): m.join(box(.12, .3, .8, .02, 1), (x * .4, .1, 0), slot=0)
        m.join(box(1.1, .08, .96, .02, 1), (0, .4, 0), slot=2)
        g.add("ChimneyCap", m, st[:3], (W * .22, ridge - W * .22 * pitch + 1.5, -D * .16))
        g.add("ChimneySnow", lambda: box(1.08, .2, .94, .09, 3), look["snow"], (W * .22, ridge - W * .22 * pitch + 1.98, -D * .16))
    # Firewood
    rng, m = random.Random(5), Mesh()
    for r in range(5):
        for c in range(10 - r % 2):
            q = rng.uniform(.062, .078)
            m.join(cylinder(q, .5 + rng.uniform(-.05, .05), 7), (-.82 + .15 * c + .075 * (r % 2), .07 + .128 * r, -.25), (90, 0, rng.uniform(0, 60)), slot=rng.randrange(3))
    g.add("Firewood", m, wd, (W * .29, 0, D / 2 + .32))
    return g


def drifts(width, depth, function, nx=70, nz=50, soft=.05):
    """Wind-blown snow over function(x, z)."""
    return heightfield(width, depth, lambda x, z: function(x, z) + soft * fbm(x * .7, z * 1.3, 0, 4, 77), nx, nz)


def lantern_post(height=3.4, snow=True):
    """An iron street lantern on a turned post. Slots: 0 iron, 1 glow, 2 glass, 3 snow."""
    m, h = Mesh(), height
    m.join(lathe([(.2, 0), (.2, .06), (.16, .1), (.13, .3), (.1, .42), (.12, .46), (.075, .52), (.06, 1.0), (.075, 1.03), (.055, 1.07), (.042, h - .72), (.07, h - .68), (.05, h - .62), (.05, h - .58), (.13, h - .54), (0, h - .54)], 28))
    for s in (-1, 1): m.join(tube([(0, h - 1.0, 0), (s * .16, h - .98, 0), (s * .28, h - .93, 0), (s * .3, h - .87, 0), (s * .25, h - .85, 0)], .014, 7))
    y0, y1, a0, a1 = h - .53, h - .12, .11, .17
    for i in range(6):
        a, b = tau * i / 6, tau * (i + 1) / 6
        p, q = (a0 * cos(a), y0, a0 * sin(a)), (a1 * cos(a), y1, a1 * sin(a))
        m.join(tube([p, q], .011, 6))
        for r, y in ((a0, y0), (a1, y1)): m.join(tube([(r * cos(a), y, r * sin(a)), (r * cos(b), y, r * sin(b))], .012, 6))
    m.join(lathe([(a0 * .84, y0), (a1 * .84, y1)], 6, smooth=False), slot=2)
    m.join(lathe([(.21, y1 - .01), (.2, y1 + .02), (.12, y1 + .1), (.05, y1 + .17), (.05, y1 + .2), (.03, y1 + .22), (.035, y1 + .26), (0, y1 + .3)], 6, smooth=False, crease=10))
    m.join(lathe([(.21, y1 - .01), (0, y1 - .01)][::-1], 6))
    m.join(cylinder(.022, .14, 10), (0, y0, 0)).join(lathe([(0, 0), (.03, .035), (.035, .08), (.018, .15), (0, .2)], 14, crease=180), (0, y0 + .13, 0), slot=1)
    if snow: m.join(lathe([(.215, y1 + .015), (.22, y1 + .05), (.15, y1 + .15), (.06, y1 + .215), (0, y1 + .23)], 24, crease=90), slot=3)
    return m


def cobbles(size=3.0, stone_=.2, seed=1):
    """A square of cobbles on Y = 0 that fits beside copies of itself. Slots: three stone colours."""
    return stones(Mesh(), lambda u, v, d: (u - size / 2, d - .045, size / 2 - v), size, size, stone_, stone_ * 1.15, .045, .009, seed, interlock=True, edge=.035)


def sky_glow(s, name, at, power, color=(1, .6, .25), reach=8, shadows=True):
    s.tool("object_add_light", name=name, kind="point", position=list(at), color=list(color), intensity=power, range=reach, castsShadows=shadows)
