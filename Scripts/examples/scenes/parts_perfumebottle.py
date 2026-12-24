"""Cut glass, light focused through it, roses, silk and wet stone for the PerfumeBottle scene."""
import struct
import zlib
from scenes.parts_product import *


# ---- Pictures ------------------------------------------------------------
def png(path, width, height, rows):
    """rows holds bytes, three for each pixel, from top to bottom."""
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    raw = b"".join(b"\0" + bytes(r) for r in rows)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
                     + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
    return str(path)


def srgb(x):
    x = clamp(x)
    return int(255 * (12.92 * x if x <= .0031308 else 1.055 * x ** (1 / 2.4) - .055) + .5)


class Mapped(Mesh):
    """A mesh with its own picture coordinates: uv(point) or a table made while building."""
    def __init__(self, uv=None):
        super().__init__()
        self.function, self.table = uv, {}

    def put(self, p, uv):
        p = tuple(map(float, p))
        self.table[p] = uv
        return self.point(p)

    def corner_uvs(self):
        for f in self.faces:
            for c in f:
                p = self.points[c]
                yield from (self.function(p) if self.function else self.table[p])


# ---- Cut glass -----------------------------------------------------------
def cut(planes, chamfer=0.0):
    """The solid inside a list of (normal, distance) planes, as (plane number, corners) facets.
    chamfer planes each edge down, as a glass cutter does."""
    def solid(planes):
        out = []
        for i, (n, d) in enumerate(planes):
            u, v = frame(n)
            c = mul(n, d)
            poly = [add(c, add(mul(u, 50 * a), mul(v, 50 * b))) for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
            for j, (m, e) in enumerate(planes):
                if j == i: continue
                new = []
                for p, q in zip(poly, poly[1:] + poly[:1]):
                    a, b = dot(p, m) - e, dot(q, m) - e
                    if a <= 1e-9: new.append(p)
                    if (a < -1e-9 and b > 1e-9) or (a > 1e-9 and b < -1e-9): new.append(mix(p, q, a / (a - b)))
                poly = new
                if len(poly) < 3: break
            if len(poly) >= 3:
                if dot(cross(sub(poly[1], poly[0]), sub(poly[2], poly[0])), n) < 0: poly.reverse()
                out.append((i, poly))
        return out
    planes = [(unit(n), d / length(n)) for n, d in planes]
    count = len(planes)
    if chamfer:
        found = solid(planes)
        key = lambda p: tuple(round(x, 5) for x in p)
        corners = {}
        for i, poly in found:
            for p in poly: corners.setdefault(key(p), set()).add(i)
        extra, done = [], set()
        for i, poly in found:
            for p, q in zip(poly, poly[1:] + poly[:1]):
                shared = (corners[key(p)] & corners[key(q)]) - {i}
                for j in shared:
                    if (min(i, j), max(i, j)) in done or length(sub(p, q)) < 1e-4: continue
                    done.add((min(i, j), max(i, j)))
                    n = unit(add(planes[i][0], planes[j][0]))
                    bend = acos(clamp(dot(planes[i][0], planes[j][0]), -1, 1))
                    extra.append((n, dot(n, p) - chamfer * sin(bend / 2)))
        planes += extra
    return planes, solid(planes), count


SHOULDER, TOP = 2.50, 3.36


def body_planes():
    """The bottle: it widens from the foot to the shoulders, then two rows of long facets close in to the neck."""
    p = [((0, -1, 0), 0), ((0, 1, 0), TOP)]
    def wall(angle, reach, y, lean):
        """A plane that faces `angle` and passes `reach` from the axis at height y. lean is its tilt upward."""
        a, b = angle * pi / 180, lean * pi / 180
        p.append(((sin(a) * cos(b), sin(b), cos(a) * cos(b)), reach * cos(b) + y * sin(b)))
    for a in (0, 180): wall(a, .56, 0, -2.4)
    for a in (90, 270): wall(a, .76, 0, -6.5)
    for a in (50, 130, 230, 310): wall(a, .80, 0, -4.2)
    for a in (0, 180): wall(a, .665, SHOULDER + .02, 22)
    for a in (90, 270): wall(a, 1.045, SHOULDER - .06, 40)
    for a in (50, 130, 230, 310): wall(a, .985, SHOULDER - .12, 33)
    for a in (24, 156, 204, 336): wall(a, .79, SHOULDER + .10, 36)
    for a in (72, 108, 252, 288): wall(a, .93, SHOULDER + .14, 46)
    for a in (0, 180): wall(a, .47, 0, -44)
    for a in (90, 270): wall(a, .66, 0, -44)
    for a in (50, 130, 230, 310): wall(a, .70, 0, -44)
    return p


LEVEL = 2.18


class Body(Mesh):
    """The left half of the reflection picture belongs to the front, the right half to every other face."""
    def corner_uvs(self):
        for f in self.faces:
            n = self.normal(f)
            side = unit(cross((0, 1, 0), n)) if abs(n[1]) < .99 else (1, 0, 0)
            points = [self.points[c] for c in f]
            for p in points:
                a = dot(p, side)
                if n[2] > .95: yield .25 + a / 4
                else: yield .75 + (a - sum(dot(q, side) for q in points) / len(points)) / 4
                yield 1 - p[1] / 3.4


def glass_body():
    """Slots: 0 the wide faces, 1 facets, 2 ground edges."""
    planes, facets, count = cut(body_planes(), .024)
    m = Body()
    for i, poly in facets:
        n = planes[i][0]
        slot = 2 if i >= count else (0 if abs(n[1]) < .2 else 1)
        m.face([m.point(q) for q in poly], slot)
    return m


# The blown inside of the bottle: half width, half depth and squareness at each height.
INSIDE = spline([(.02, .01, 2.0, .52), (.36, .22, 2.2, .525), (.56, .34, 2.6, .58), (.655, .405, 2.9, .72), (.69, .425, 3.0, .98), (.78, .465, 3.0, 1.65),
                 (.845, .495, 3.0, 2.22), (.83, .49, 2.8, 2.42), (.70, .45, 2.5, 2.64), (.48, .37, 2.2, 2.88), (.28, .27, 2.0, 3.08), (.26, .26, 2.0, 3.28)], 3)


def oval(a, b, power, angle):
    c, q = cos(angle), sin(angle)
    r = (abs(c / a) ** power + abs(q / b) ** power) ** (-1 / power)
    return r * c, r * q


def inside_at(y):
    for p, q in zip(INSIDE, INSIDE[1:]):
        if q[3] >= y: return mix(p, q, (y - p[3]) / (q[3] - p[3]))
    return INSIDE[-1]


def cavity(sides=60):
    """The inner wall, which faces inward. Slots: 0 dry, 1 wet. Returns it with the outline of the liquid."""
    rim = LEVEL + .035
    rows = [p for p in INSIDE if abs(p[3] - rim) > .02]
    def ring(p): return [(x, p[3], z) for x, z in (oval(*p[:3], -tau * i / sides) for i in range(sides))]
    wet = [p for p in rows if p[3] < rim] + [inside_at(rim)]
    dry = [inside_at(rim)] + [p for p in rows if p[3] > rim]
    m = Mapped(lambda p: (.5 + p[0] / 2, 1 - p[1] / 3.4))
    ids = m.grid([ring(p) for p in wet], True, 1)
    m.face(ids[0][::-1], 1, True)
    m.grid([ring(p) for p in dry], True, 0)
    if dot(m.normal(m.faces[len(wet) * sides // 2]), m.points[m.faces[len(wet) * sides // 2][0]]) > 0:
        m.faces = [f[::-1] for f in m.faces]
    return m, [(x, z) for x, _, z in ring(inside_at(rim))]


def inside_planes(sides=26):
    """Flat pieces that stand in for the inner wall while light is followed through it."""
    out = [((0, -1, 0), -.525), ((0, 1, 0), 3.2)]
    for y in (.55, .64, .85, 1.4, 1.95, 2.3, 2.5, 2.75, 2.98):
        p, q = inside_at(y - .012), inside_at(y + .012)
        for i in range(sides):
            a = tau * (i + .5) / sides
            (x0, z0), (x1, z1) = oval(*p[:3], a), oval(*q[:3], a)
            x2, z2 = oval(*p[:3], a + .01)
            n = unit(cross((x1 - x0, q[3] - p[3], z1 - z0), (x2 - x0, 0, z2 - z0)))
            if n[0] * x0 + n[2] * z0 < 0: n = mul(n, -1)
            out.append((n, max(dot(n, (x0, p[3], z0)), dot(n, (x1, q[3], z1)))))
    return out


def inside_normal(p):
    """The true direction of the curved wall, with the slight waves of blown glass."""
    a, b, power, _ = inside_at(p[1])
    a1, b1, _, _ = inside_at(p[1] + .01)
    x, z = p[0], p[2]
    nx = abs(x / a) ** (power - 1) / a * (1 if x > 0 else -1)
    nz = abs(z / b) ** (power - 1) / b * (1 if z > 0 else -1)
    slope = -(abs(nx * x) * (a1 - a) / a + abs(nz * z) * (b1 - b) / b) / .01
    n = unit((nx, slope, nz))
    return unit(add(n, (.05 * noise(x * 3, p[1] * 2.3, z * 3, 1), .04 * noise(x * 3, p[1] * 2.3, z * 3, 2), .05 * noise(x * 3, p[1] * 2.3, z * 3, 3))))


def liquid_top(line):
    """The surface of the perfume, which climbs a little where it meets the wall."""
    line = resample(line, 64, closed=True)
    m, rows = Mesh(), []
    for inset in (0, .008, .02, .04, .07, .12):
        rows.append([(x * (1 - inset / hypot(x, z)), LEVEL + .035 * exp(-inset / .022), z * (1 - inset / hypot(x, z))) for x, z in line])
    ids = m.grid(rows, True)
    m.face(ids[-1], 0, True)
    if m.normal(m.faces[-1])[1] < 0: m.faces = [f[::-1] for f in m.faces]
    return m


def stopper():
    """A drop of clear crystal cut in six rows of facets, each row turned half a step from the last.
    Slots: 0 clear, 1 edges, 2 facets that mirror a dark flag, 3 facets that mirror a softbox."""
    planes = [((0, -1, 0), 0)]
    for k, (r, y, lean) in enumerate(((.33, .10, -38), (.455, .36, -14), (.475, .56, 8), (.375, .86, 25), (.225, 1.17, 31), (.06, 1.44, 38))):
        for i in range(8):
            a, b = tau * (i + .5 * (k % 2)) / 8, lean * pi / 180
            n = (sin(a) * cos(b), sin(b), cos(a) * cos(b))
            planes.append((n, r * cos(b) + y * sin(b)))
    planes, facets, count = cut(planes, .007)
    m = Mesh()
    rng = random.Random(9)
    tones = [rng.choice((0, 0, 2, 2, 3)) for _ in range(count)]
    for i, poly in facets: m.face([m.point(q) for q in poly], 1 if i >= count else tones[i])
    return m


def bead(m, at, normal, size, seed=0):
    """A drop of water that clings to a surface."""
    u, v = frame(normal)
    rng = random.Random(seed)
    long, turn = rng.uniform(1, 1.3), rng.uniform(0, pi)
    u, v = add(mul(u, cos(turn)), mul(v, sin(turn))), sub(mul(v, cos(turn)), mul(u, sin(turn)))
    sides, rings = 10, 4
    rows = []
    for j in range(rings + 1):
        a = pi / 2 * j / rings
        rows.append([add(at, add(mul(normal, size * .55 * sin(a) + .0015), add(mul(u, size * long * cos(a) * cos(tau * i / sides)), mul(v, size * cos(a) * sin(tau * i / sides)))))
                     for i in range(sides)])
    base = len(m.faces)
    ids = m.grid(rows[:-1], True)
    m.face(ids[-1], 0, True)
    m.face(ids[0][::-1], 0, True)
    if dot(m.normal(m.faces[base]), sub(rows[0][0], at)) < 0:
        for k in range(base, len(m.faces)): m.faces[k] = m.faces[k][::-1]


# ---- Light through the glass ---------------------------------------------
def _refract(d, n, eta):
    """n faces the ray. Returns the bent ray and the share that passes, or None when all of it bounces."""
    c = -dot(d, n)
    k = 1 - eta * eta * (1 - c * c)
    if k <= 0: return None
    t = sqrt(k)
    rs, rp = (eta * c - t) / (eta * c + t), (c - eta * t) / (c + eta * t)
    return unit(add(mul(d, eta), mul(n, eta * c - t))), 1 - (rs * rs + rp * rp) / 2


def cached(make):
    import hashlib, os, pickle
    def run(*a, **k):
        folder = os.environ.get("PERFUME_CACHE")
        if not folder: return make(*a, **k)
        code = open(__file__).read()
        code = code[:code.index("def bead(")] + code[code.index("def light_pattern("):code.index("# ---- Rose and")]
        path = f"{folder}/{hashlib.md5((code + repr((a, k))).encode()).hexdigest()}.pickle"
        if not os.path.exists(path): pickle.dump(make(*a, **k), open(path, "wb"))
        return pickle.load(open(path, "rb"))
    return run


@cached
def light_pattern(sun, turn, size, origin, span, rays=230000, seed=5):
    """Follow sunlight through glass and perfume to the ground. The result counts how many times brighter than plain
    sunlight each place is, in red, green and blue. origin and span give the square of ground in the picture."""
    outer, _, _ = cut(body_planes(), .022)
    inner = inside_planes()
    rng = random.Random(seed)
    def curved(wall, p):
        if wall[1] < -.98: return wall
        n = inside_normal(p)
        return n if dot(n, wall) > .6 else wall
    ca, sa = cos(turn * pi / 180), sin(turn * pi / 180)
    d0 = (sun[0] * ca - sun[2] * sa, sun[1], sun[0] * sa + sun[2] * ca)
    u, v = frame(d0)
    cells = [[0.0] * (size * size) for _ in range(3)]
    wide, high = 1.32, 1.95
    area = 4 * wide * high / rays
    pixel = (span / size) ** 2 * abs(d0[1])
    def waves(n, p, k=.24):
        """Fire-polished glass is never quite flat. These slow waves gather the light into threads."""
        x, y, z = p[0] * 3.4, p[1] * 2.6, p[2] * 3.4
        return unit(add(n, (k * (noise(x, y, z, 31) + .4 * noise(2 * x, 2 * y, 2 * z, 34)), k * noise(x, y, z, 32), k * (noise(x, y, z, 33) + .4 * noise(2 * x, 2 * y, 2 * z, 35)))))
    def leave(planes, p, d):
        best, face = 1e9, None
        for n, e in planes:
            s = dot(n, d)
            if s > 1e-9:
                t = (e - dot(n, p)) / s
                if t < best: best, face = t, n
        return best, face
    def enter(planes, p, d):
        low, high, face = -1e9, 1e9, None
        for n, e in planes:
            s, h = n[0] * d[0] + n[1] * d[1] + n[2] * d[2], e - (n[0] * p[0] + n[1] * p[1] + n[2] * p[2])
            if s > 1e-12: high = min(high, h / s)
            elif s < -1e-12:
                t = h / s
                if t > low: low, face = t, n
            elif h < 0: return None, None
            if low > high: return None, None
        return (low, face) if low > 1e-7 else (None, None)
    absorb = (.05, .42, 1.35)
    side = int(sqrt(rays))
    for k in range(side * side):
        a, b = ((k % side + rng.random()) / side * 2 - 1) * wide, ((k // side + rng.random()) / side * 2 - 1) * high
        p = add((0, 1.7, 0), add(mul(u, a), add(mul(v, b), mul(d0, -8))))
        t, n = enter(outer, p, d0)
        if t is None: continue
        channel = k % 3
        glass, juice = (1.500, 1.514, 1.53)[channel], (1.360, 1.366, 1.373)[channel]
        p, power = add(p, mul(d0, t)), 1.0
        got = _refract(d0, waves(n, p), 1 / glass)
        if not got: continue
        d, share = got
        power *= share
        inside = False
        for _ in range(14):
            if not inside:
                far, face = leave(outer, p, d)
                near, wall = enter(inner, p, d)
                if near is not None and near < far:
                    p = add(p, mul(d, near))
                    wall = curved(wall, p)
                    if dot(d, wall) > -.01: break
                    got = _refract(d, wall, glass / (juice if p[1] < LEVEL else 1.0))
                    if got: d, share = got; power *= share; inside = True
                    else: d = sub(d, mul(wall, 2 * dot(d, wall)))
                else:
                    p = add(p, mul(d, far))
                    bent = waves(face, p)
                    if dot(d, bent) < .01: break
                    got = _refract(d, mul(bent, -1), glass)
                    if got:
                        d, share = got
                        power *= share
                        if d[1] < -.05 and p[1] > .02:
                            q = add(p, mul(d, -p[1] / d[1]))
                            x, z = q[0] * ca + q[2] * sa, -q[0] * sa + q[2] * ca
                            i, j = (x - origin[0]) / span * size, (z - origin[1]) / span * size
                            i0, j0 = floor(i - .5), floor(j - .5)
                            if 0 <= i0 < size - 1 and 0 <= j0 < size - 1:
                                fx, fz = i - .5 - i0, j - .5 - j0
                                e = power * 3 * area / pixel
                                c = cells[channel]
                                c[j0 * size + i0] += e * (1 - fx) * (1 - fz); c[j0 * size + i0 + 1] += e * fx * (1 - fz)
                                c[(j0 + 1) * size + i0] += e * (1 - fx) * fz; c[(j0 + 1) * size + i0 + 1] += e * fx * fz
                        break
                    d = sub(d, mul(face, 2 * dot(d, face)))
            else:
                far, face = leave(inner, p, d)
                wet = p[1] < LEVEL - 1e-6 or (abs(p[1] - LEVEL) < 1e-6 and d[1] < 0)
                cross_at = (LEVEL - p[1]) / d[1] if abs(d[1]) > 1e-9 else -1
                if 1e-6 < cross_at < far:
                    if wet: power *= exp(-absorb[channel] * cross_at)
                    p = add(p, mul(d, cross_at))
                    p = (p[0], LEVEL, p[2])
                    n = (0, 1, 0) if d[1] < 0 else (0, -1, 0)
                    got = _refract(d, n, juice if wet else 1 / juice)
                    if got: d, share = got; power *= share
                    else: d = (d[0], -d[1], d[2])
                    continue
                if wet: power *= exp(-absorb[channel] * far)
                p = add(p, mul(d, far))
                face = curved(face, p)
                if dot(d, face) < .01: break
                got = _refract(d, mul(face, -1), (juice if wet else 1.0) / glass)
                if got: d, share = got; power *= share; inside = False
                else: d = sub(d, mul(face, 2 * dot(d, face)))
    return cells


def soften(cells, size):
    """Smooth the scattered light widely and keep the bright threads fine."""
    def box(c, r):
        for step, line in ((1, size), (size, 1)):
            out = [0.0] * len(c)
            for k in range(size):
                start, total = k * line, 0.0
                for i in range(-r, size):
                    if i + r < size: total += c[start + (i + r) * step]
                    if i - r - 1 >= 0: total -= c[start + (i - r - 1) * step]
                    if i >= 0: out[start + i * step] = total / (2 * r + 1)
            c = out
        return c
    fine = [box(box(c, 1), 1) for c in cells]
    wide = [box(box(c, 7), 6) for c in cells]
    middle = [box(box(c, 2), 2) for c in cells]
    out = [[0.0] * (size * size) for _ in range(3)]
    for i in range(size * size):
        level = (wide[0][i] + wide[1][i] + wide[2][i]) / 3
        a, b = smoothstep(.18, .7, level), smoothstep(.04, .30, level)
        for k in range(3): out[k][i] = lerp(lerp(wide[k][i], middle[k][i], b), fine[k][i], a)
    return out


# ---- Rose and silk -------------------------------------------------------
def petal(m, turn, reach, long, lip, wide, seed, nu=8, nv=13, spiral=.05, mid=6.0, base=.05, start=.74):
    """One petal round the Y axis: a cup of radius `reach` whose edge rolls out by `lip` degrees."""
    rng = random.Random(seed)
    phase, heart, tilt = rng.uniform(0, 9), rng.uniform(.03, .11), rng.uniform(-.08, .08)
    rows = []
    for j in range(nv + 1):
        v, row = j / nv, []
        for i in range(nu + 1):
            u = 2 * i / nu - 1
            size = long * (1 - (.08 + .5 * min(reach, .48)) * abs(u) ** 3.2 + heart * exp(-(u / .30) ** 2) + tilt * u)
            s, r, y, steps = v * size, base, 0.0, 16
            flare = max(reach - base, .01) * 1.1
            for k in range(steps):
                q = s * (k + .5) / steps
                a = 80 * (1 - smoothstep(0, flare * 1.8, q))
                w = q / long
                a += mid * smoothstep(.2, .6, w) + lip * (.62 + .75 * u * u) * smoothstep(start - .16 * u * u, 1.0, w)
                a *= pi / 180
                r += sin(a) * s / steps
                y += cos(a) * s / steps
            ruffle = .034 * smoothstep(.5, 1, v) * (sin(3.4 * u + phase) + .4 * sin(8 * u + phase * 2)) * clamp(reach * 2.4)
            shape = (.34 + .66 * smoothstep(0, .55, v)) * (1 - .10 * smoothstep(.75, 1, v))
            angle = turn + u * wide * shape / max(reach, .07)
            r = max(.010, r + spiral * u + ruffle + .010 * noise(u * 2 + seed, v * 2, 0, seed))
            row.append(m.put((r * cos(angle), y + ruffle * .5, r * sin(angle)), (.5 + .49 * u, .99 - .98 * v)))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for i in range(nu): m.face((a[i], b[i], b[i + 1], a[i + 1]), 0, True)


def rose(count=34, seed=3):
    """A rose that has half opened: a tight wound heart, then deep cups whose outer edges roll back."""
    m, rng = Mapped(), random.Random(seed)
    for i in range(count):
        t = i / (count - 1)
        petal(m, i * 2.39996 + rng.uniform(-.15, .15), .03 + .40 * t + .10 * t ** 4, lerp(1.12, 1.50, t ** 1.2) + rng.uniform(-.09, .09) * smoothstep(.15, .5, t),
              lerp(-26, 165, smoothstep(.10, .85, t)) + rng.uniform(-28, 28) * t, lerp(.15, .54, t ** .7), seed * 100 + i,
              spiral=lerp(.028, .07, t), mid=lerp(-5, 13, smoothstep(.3, .8, t)) + 17 * smoothstep(.75, 1, t), start=lerp(.82, .69, t))
    return m


def loose_petal(seed, curl=1.0):
    m = Mapped()
    rng = random.Random(seed)
    nu, nv, rows = 10, 12, []
    a, b = rng.uniform(-.2, .2), rng.uniform(0, 6)
    for j in range(nv + 1):
        v, row = j / nv, []
        for i in range(nu + 1):
            u = 2 * i / nu - 1
            half = .40 * sin(pi * min(1, (.10 + .90 * v) ** .75 * .62 + .02)) * (1 - .35 * smoothstep(.75, 1, v) ** 2)
            x = u * half * (1 + a * v)
            z = (v - .5) * .92 * (1 - .13 * u * u * smoothstep(.4, 1, v))
            y = curl * (.36 * x * x / .16 * (.6 + .4 * v) * .5 + .24 * (v - .35) ** 2 * 1.6 + .10 * smoothstep(.75, 1, v) * (1 + .4 * sin(5 * u + b)))
            y += .012 * sin(9 * u + b) * smoothstep(.5, 1, v) + .006 * noise(u * 4, v * 4, seed, 2)
            row.append(m.put((x, y, z), (.5 + .49 * u, .99 - .98 * v)))
        rows.append(row)
    for p, q in zip(rows, rows[1:]):
        for i in range(nu): m.face((p[i], q[i], q[i + 1], p[i + 1]), 0, True)
    return m


def leaf(long=1.0, wide=.30, seed=1, fold=.35):
    m, rows, nu, nv = Mesh(), [], 8, 26
    for j in range(nv + 1):
        v, row = j / nv, []
        for i in range(nu + 1):
            u = 2 * i / nu - 1
            saw = 1 + .07 * ((v * 13) % 1 - .5) * smoothstep(0, .1, v) * smoothstep(1, .9, v)
            half = wide * sin(pi * v ** .8) ** .85 * saw
            vein = .012 * abs(sin(pi * (v * 8 - abs(u) * 1.6))) * (1 - abs(u))
            row.append((u * half, fold * abs(u) * half + vein - .32 * long * (v - .15) ** 2 + .015 * sin(7 * v + 3 * u + seed), v * long))
        rows.append(row)
    m.grid(rows, flip=True)
    return m


def ribbon(path, width, seed=2, across=10, count=130):
    """Silk along (x, y, z, roll in degrees, width factor) points, with soft folds along it."""
    line = resample(spline(path, 24), count)
    m, rows, u = Mesh(), [], None
    for i, q in enumerate(line):
        p, t = q[:3], i / (count - 1)
        a, b = line[max(0, i - 1)][:3], line[min(count - 1, i + 1)][:3]
        d = unit(sub(b, a))
        side = unit(cross(d, (0, .25, 1)))
        up = cross(side, d)
        roll = q[3] * pi / 180
        x = add(mul(side, cos(roll)), mul(up, sin(roll)))
        n = cross(d, x)
        row = []
        for k in range(across + 1):
            w = (2 * k / across - 1)
            lift = .055 * sin(w * 4.2 + 9 * t + seed) + .03 * sin(w * 8 - 15 * t) + .16 * (w * w - .4) * sin(11 * t + seed)
            row.append(add(p, add(mul(x, w * width * q[4] / 2), mul(n, lift * width))))
        rows.append(row)
    m.grid(rows)
    return m
