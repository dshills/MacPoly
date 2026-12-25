"""The little golem of MossGolem: river stones that float close together, a cap of moss with a bellflower, and its poses.

It looks along +Z with Y up. X is its left. Its origin lies between its feet. Every stone is stiff and belongs to one bone.
"""
import heapq, random, struct, zlib
from math import acos, asin, atan2
from kit import *


# ---- Turning --------------------------------------------------------------------
def spin(axis, degrees):
    """A turn as three rows."""
    x, y, z = unit(axis); a = degrees * pi / 180; c, s = cos(a), sin(a); k = 1 - c
    return ((c + x * x * k, x * y * k - z * s, x * z * k + y * s), (y * x * k + z * s, c + y * y * k, y * z * k - x * s), (z * x * k - y * s, z * y * k + x * s, c + z * z * k))


def apply(r, p): return (dot(r[0], p), dot(r[1], p), dot(r[2], p))
def both(a, b): return tuple(tuple(sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)) for i in range(3))
def turn(pitch=0, yaw=0, roll=0): return both(spin((0, 1, 0), yaw), both(spin((1, 0, 0), pitch), spin((0, 0, 1), roll)))
SAME = turn()
def turned_back(r): return tuple(zip(*r))


def along(down, front):
    """The turn that brings -Y to `down` and keeps +Z near `front`."""
    y = mul(unit(down), -1); z = unit(sub(front, mul(y, dot(front, y)))); x = cross(y, z)
    return tuple((x[i], y[i], z[i]) for i in range(3))


# ---- Stones -----------------------------------------------------------------------
def ball(n):
    """Points and faces of a cube blown up to a ball, n squares along each edge."""
    points, faces, known = [], [], {}
    def at(p):
        key = tuple(round(c * 1000) for c in p)
        if key not in known: known[key] = len(points); points.append(unit(tuple(c * (1.0 + .0) for c in p)))
        return known[key]
    grid = [sin((2 * i / n - 1) * pi / 4) / cos((2 * i / n - 1) * pi / 4) for i in range(n + 1)]
    for a, b, c in (((1, 0, 0), (0, 1, 0), (0, 0, 1)), ((0, 1, 0), (0, 0, 1), (1, 0, 0)), ((0, 0, 1), (1, 0, 0), (0, 1, 0))):
        for s in (-1, 1):
            for i in range(n):
                for j in range(n):
                    q = [at(add(mul(c, s), add(mul(a, grid[u]), mul(b, grid[v])))) for u, v in ((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1))]
                    faces.append(tuple(q if s > 0 else q[::-1]))
    return points, faces


def lighter(m, goal, weight=None, even=2e-7, rim=2):
    """Merges points where the shape loses least, until `goal` triangles are left. Points gather at edges and leave the planes."""
    P = list(m.points); T = [(f[0], f[i], f[i + 1], s) for f, s in zip(m.faces, m.slots) for i in range(1, len(f) - 1)]
    T = [f for f in T if len({*f[:3]}) == 3]
    Q = [[0.0] * 10 for _ in P]; at = [set() for _ in P]; sides = {}
    def plane(i, n, d, w):
        a, b, c = n
        for k, v in enumerate((a * a, a * b, a * c, a * d, b * b, b * c, b * d, c * c, c * d, d * d)): Q[i][k] += v * w
    for k, f in enumerate(T):
        n = cross(sub(P[f[1]], P[f[0]]), sub(P[f[2]], P[f[0]])); area = length(n)
        for i in f[:3]: at[i].add(k)
        for a, b in ((f[0], f[1]), (f[1], f[2]), (f[2], f[0])): sides.setdefault((min(a, b), max(a, b)), []).append(k)
        if area < 1e-14: continue
        n = mul(n, 1 / area)
        for i in f[:3]: plane(i, n, -dot(n, P[f[0]]), area * (weight(P[i]) if weight else 1))
    for (a, b), ks in sides.items():                       # open rims stay in place
        if len(ks) == 1:
            f = T[ks[0]]; n = cross(sub(P[f[1]], P[f[0]]), sub(P[f[2]], P[f[0]])); e = sub(P[b], P[a]); w = unit(cross(e, n))
            for i in (a, b): plane(i, w, -dot(w, P[a]), dot(e, e) * rim)
    def cost(q, p):
        x, y, z = p
        return q[0] * x * x + 2 * q[1] * x * y + 2 * q[2] * x * z + 2 * q[3] * x + q[4] * y * y + 2 * q[5] * y * z + 2 * q[6] * y + q[7] * z * z + 2 * q[8] * z + q[9]
    def best(a, b):
        q = [x + y for x, y in zip(Q[a], Q[b])]; pa, pb = P[a], P[b]; e = dot(sub(pa, pb), sub(pa, pb))
        tries = [pa, pb, mix(pa, pb, .5)]
        A, B, C = (q[0], q[1], q[2]), (q[1], q[4], q[5]), (q[2], q[5], q[7]); r = (-q[3], -q[6], -q[8]); bc = cross(B, C); det = dot(A, bc)
        if abs(det) > 1e-3 * (q[0] + q[4] + q[7]) ** 3:
            x = mul(add(add(mul(bc, r[0]), mul(cross(C, A), r[1])), mul(cross(A, B), r[2])), 1 / det)
            if dot(sub(x, tries[2]), sub(x, tries[2])) < e: tries.append(x)
        c, p = min((max(cost(q, p), 0), p) for p in tries)
        return c + even * e, p
    stamp = [0] * len(P); alive = [True] * len(T); left = len(T); heap = []
    def push(a, b): c, p = best(a, b); heapq.heappush(heap, (c, a, b, stamp[a], stamp[b], p))
    for a, b in sides: push(a, b)
    def near(i): return {j for k in at[i] for j in T[k][:3]} - {i}
    while left > goal and heap:
        c, a, b, sa, sb, p = heapq.heappop(heap)
        if stamp[a] != sa or stamp[b] != sb: continue
        shared = at[a] & at[b]
        if not shared or len(near(a) & near(b)) != len(shared): continue
        good = True
        for i in (a, b):
            for k in at[i] - shared:
                f = T[k][:3]; old = [P[j] for j in f]; new = [p if j == i else P[j] for j in f]
                u, v = cross(sub(old[1], old[0]), sub(old[2], old[0])), cross(sub(new[1], new[0]), sub(new[2], new[0]))
                e = max(length(sub(new[x], new[y])) for x, y in ((0, 1), (1, 2), (2, 0)))
                if dot(u, v) < .35 * length(u) * length(v) or length(v) < .12 * e * e: good = False; break
            if not good: break
        if not good: continue
        for k in shared:
            alive[k] = False; left -= 1
            for j in T[k][:3]: at[j].discard(k)
        for k in list(at[b]): T[k] = tuple(a if j == b else j for j in T[k][:3]) + (T[k][3],); at[a].add(k)
        at[b] = set(); P[a] = p; Q[a] = [x + y for x, y in zip(Q[a], Q[b])]; stamp[a] += 1; stamp[b] = -1
        for j in near(a): push(a, j)
    out, order = Mesh(), {}
    for k, f in enumerate(T):
        if alive[k]:
            for i in f[:3]:
                if i not in order: order[i] = out.point(P[i])
            out.face(tuple(order[i] for i in f[:3]), f[3], True)
    return out


class Shape:
    """A river stone as a distance for every direction: a flat egg with a few broad worn planes and a soft edge between them.
    planes: (way, how far out, 1 = not worn at all). soft: higher is a crisper edge."""
    def __init__(self, radii, planes, seed=1, square=2.15, soft=16, lump=.035):
        self.radii, self.planes, self.seed, self.square, self.soft, self.lump = radii, [(unit(n), far) for n, far in planes], seed, square, soft, lump

    def __call__(self, d):
        a, k, p = self.radii, self.square, self.soft
        q = tuple(d[i] / a[i] for i in range(3))
        near = sum(abs(c) ** k for c in q) ** (1 / k)
        total = near ** p + sum((x / far) ** p for x, far in ((dot(q, n), far) for n, far in self.planes) if x > 0)
        r = total ** (-1 / p)
        return mul(d, r * (1 + self.lump * noise(q[0] * r * 1.3, q[1] * r * 1.3, q[2] * r * 1.3, self.seed)))

    def worn(self, d):
        """1 in the middle of a worn plane, about a half on an edge, 0 on the round rest."""
        a, k, p = self.radii, self.square, self.soft
        q = tuple(d[i] / a[i] for i in range(3)); near = sum(abs(c) ** k for c in q) ** (p / k)
        parts_ = [(x / far) ** p for x, far in ((dot(q, n), far) for n, far in self.planes) if x > 0]
        return max(parts_, default=0) / (near + sum(parts_))


def stone(shape, goal, at=(0, 0, 0), hidden=None, n=11, weight=None):
    m = Mesh(); points, faces = ball(n)
    for d in points: m.point(shape(d))
    for f in faces:
        if hidden is None or not all(hidden(points[i]) for i in f): m.face(f, 0, True)
    m = lighter(m, goal, weight); m.points = [add(at, p) for p in m.points]
    return m


# ---- Measures, in meters ------------------------------------------------------------
HIP = (0, .151, 0)                              # the body turns here


EYE, BALL = .037, .078                           # seen radius of an eye, radius of the ball it is cut from


class Boulder(Shape):
    """The body: a wide top, a worn face, a full chin, a chip and a crack on its right cheek, and two hollows for the eyes."""
    CRACK = [(-.98, -.22, .55), (-.74, -.34, .70), (-.70, -.52, .70), (-.46, -.62, .74)]

    def ready(self):
        self.eyes = {}
        for s in (1, -1):
            d = unit((s * .345, -.03, 1)); e = .20; right = cross((0, 1, 0), d); up = (0, 1, 0); f = self.plain
            out = unit(cross(sub(f(unit(add(d, mul(right, e)))), f(unit(sub(d, mul(right, e))))), sub(f(unit(add(d, mul(up, e)))), f(unit(sub(d, mul(up, e)))))))
            self.eyes[s] = (f(d), out)
        self.path = [self.plain(unit(d)) for d in self.CRACK]
        return self

    def plain(self, d):
        p = super().__call__(d); front = smoothstep(.15, .8, d[2])
        k = 1 + .035 * front * exp(-((d[1] + .42) / .22) ** 2) + .03 * front * exp(-((d[1] - .42) / .2) ** 2)
        return mul((p[0] * (1 + .08 * d[1]), p[1], p[2]), k)

    def __call__(self, d):
        p = self.plain(d); q = p
        for c, out in self.eyes.values():
            far = length(sub(p, c)); q = sub(q, mul(out, .015 * (1 - smoothstep(EYE * .92, EYE * 1.28, far))))
            low = smoothstep(.1, .9, (c[1] - p[1]) / max(far, 1e-6))              # the cheek swells a little under the eye: a soft lower lid
            q = add(q, mul(add(out, (0, .5, 0)), .0045 * low * exp(-((far - EYE * 1.22) / .012) ** 2)))
        for i, (a, b) in enumerate(zip(self.path, self.path[1:])):
            e = sub(b, a); u = clamp(dot(sub(p, a), e) / dot(e, e)); far = length(sub(p, add(a, mul(e, u)))); w = .011 * (1 - .28 * (i + u))
            q = sub(q, mul(unit(p), 0)) if far > w else mul(q, 1 - .055 * (1 - far / w))
        return q


BODY = Boulder((.160, .152, .146), [((.05, 1, -.12), .80), ((0, -.10, 1), .84), ((-1, .10, .45), .87), ((1, -.15, .25), .90), ((-.02, -1, 0), .86), ((.35, .5, -1), .86), ((-.75, -.62, .62), .90)], 9, 2.2, 18, .03).ready()
BODY_AT = (0, .122, .004)                       # its middle above the hip
SHOULDER = (.176, .150, .002)
LEG = (.078, -.012, .000)
UPPER, LOWER = .122, .138                        # shoulder to elbow, elbow to wrist


class Cushion:
    """A soft cushion of moss over the top of a stone. reach is how far down it comes at each angle, in degrees."""
    def __init__(self, shape, reach, thick, seed=3, lean=(0, 1, 0), cushions=30, size=.40):
        rng = random.Random(seed); self.shape, self.reach, self.thick = shape, reach, thick
        y = unit(lean); z = unit(sub((0, 0, 1), mul(y, y[2]))); self.axes = (cross(y, z), y, z)
        self.pads = [(unit((rng.gauss(0, 1), abs(rng.gauss(0, 1)) * .9 - .15, rng.gauss(0, 1))), rng.uniform(.7, 1.25) * size) for _ in range(cushions)]

    def pad(self, d): return max(0, max(1 - (length(sub(d, u)) / r) ** 2 for u, r in self.pads))

    def where(self, d):
        """The angle around, the angle down, and the share of the way to the rim."""
        x, y, z = (dot(d, e) for e in self.axes); a, t = atan2(x, z), acos(clamp(y, -1, 1))
        return a, t, t * 180 / pi / self.reach(a)

    def at(self, d, part):
        p = self.shape(d); swell = self.thick * (.40 + 1.15 * self.pad(d) ** .75) * (1 + .15 * smoothstep(.45, .80, part))
        if part > .80: v = min(1, (part - .80) / .20); swell = swell * sqrt(1 - v * v) - .004 * v
        return add(p, mul(unit(p), swell))

    def __call__(self, d): return self.at(d, self.where(d)[2])


def moss(c, at, goal, around_=72, rings=18, even=2e-6):
    m, (x, y, z), rows = Mesh(), c.axes, []
    def place(t, a, part): return m.point(add(at, c.at(add(mul(y, cos(t)), add(mul(x, sin(t) * sin(a)), mul(z, sin(t) * cos(a)))), part)))
    top = place(0, 0, 0)
    for j in range(1, rings + 1):
        q = j / rings; rows.append([place(c.reach(tau * i / around_) * q * pi / 180, tau * i / around_, q) for i in range(around_)])
    for i in range(around_): m.face((top, rows[0][i], rows[0][(i + 1) % around_]), 1, True)
    for a, b in zip(rows, rows[1:]):
        for i in range(around_): m.face((a[i], b[i], b[(i + 1) % around_], a[(i + 1) % around_]), 1, True)
    return lighter(m, goal, None, even, .25)


def tongues(base, *drops):
    """A rim: base(angle) and soft tongues (angle in degrees, width, how much longer)."""
    def reach(a):
        r = base(a)
        for c, w, l in drops:
            d = abs((a * 180 / pi - c + 180) % 360 - 180) / w
            if d < 1: r += l * (1 - d * d) ** 1.5
        return r + 2.5 * sin(a * 7 + 1) + 1.6 * sin(a * 11)
    return reach


LOOKS = {}                                      # (id of a mesh, face) -> (name of a small painted field, place in it for each corner)


def eye(side):
    """The glowing part of an eye: a cap of a ball that lies in its hollow, built around the middle of the ball, so it can turn and look.
    It reaches under the stone all around."""
    out = BODY.eyes[side][1]; right = unit(cross((0, 1, 0), out)); up = cross(out, right); n = 12; m = Mesh(); edge = 40 * pi / 180
    def ring(u, k): return [m.point(mul(add(mul(out, cos(u)), mul(add(mul(right, cos(tau * (i + k) / n)), mul(up, sin(tau * (i + k) / n))), sin(u))), BALL)) for i in range(n)]
    def spot(u, i, k): return (.5 + .5 * u / edge * cos(tau * (i + k) / n), .5 - .5 * u / edge * sin(tau * (i + k) / n))
    levels = [(edge, 0), (edge * .70, 0), (edge * .33, 0)]; rows = [ring(*l) for l in levels]; top = m.point(mul(out, BALL))
    def face(corners, spots): LOOKS[id(m), len(m.faces)] = ("eye", spots); m.face(corners, 2, True)
    for (u, ku), (v, kv), a, b in zip(levels, levels[1:], rows, rows[1:]):
        for i in range(n): j = i + 1; face((a[i], a[j % n], b[j % n], b[i]), (spot(u, i, ku), spot(u, j, ku), spot(v, j, kv), spot(v, i, kv)))
    for i in range(n): face((rows[-1][i], rows[-1][(i + 1) % n], top), (spot(levels[-1][0], i, 0), spot(levels[-1][0], i + 1, 0), (.5, .5)))
    return m


def lid(side):
    """A lid of stone that slides down over the eye, a slightly wider shell about the same middle. Like a real one it hangs between the two corners of the eye, so its edge stays calm on the way down. Built closed."""
    out = BODY.eyes[side][1]; right = unit(cross((0, 1, 0), out)); up = cross(out, right); n, rows = 5, 3; m = Mesh(); edge = 36 * pi / 180; ball_ = BALL + .0028; ids, spots = [], []
    for j in range(rows + 1):
        for i in range(n + 1):
            a, b = (2 * i / n - 1) * 38 * pi / 180, (2 * j / rows - 1) * edge; d = (sin(a), cos(a) * sin(b), cos(a) * cos(b)); far = acos(d[2]) / max(1e-9, sqrt(d[0] ** 2 + d[1] ** 2)) / edge
            ids.append(m.point(mul(add(mul(right, d[0]), add(mul(up, d[1]), mul(out, d[2]))), ball_))); spots.append((clamp(.5 + .5 * d[0] * far), clamp(.5 - .5 * d[1] * far)))
    for j in range(rows):
        for i in range(n):
            k = j * (n + 1) + i; q = (k, k + 1, k + n + 2, k + n + 1); LOOKS[id(m), len(m.faces)] = ("lid", tuple(spots[c] for c in q)); m.face(tuple(ids[c] for c in q), 0, True)
    return m


def lids(where, open_):
    """Turns both lids. 1: they rest out of sight in the stone above the eyes. 0: closed. On the way the inner ends are a little higher, which looks gentle."""
    for s, n in ((1, "L"), (-1, "R")):
        out = BODY.eyes[s][1]; lift = spin(out, -5 * s * (1 - smoothstep(.86, 1, open_)))
        where[f"lid.{n}"] = (both(where["head"][0], both(lift, spin(unit(cross((0, 1, 0), out)), -72 * open_))), where[f"eye.{n}"][1])
    return where


def tufts(m, c, at):
    """Short tufts of three blades along the edge of the moss, and a few on top."""
    x, y, z = c.axes; q = random.Random(17)
    def on(t, a): d = add(mul(y, cos(t)), add(mul(x, sin(t) * sin(a)), mul(z, sin(t) * cos(a)))); return add(at, c.at(d, c.where(d)[2]))
    for i in range(38):
        crown = i >= 27; a = tau * (i + q.uniform(-.3, .3)) / 27 if not crown else tau * (i - 27) / 11 + q.uniform(-.3, .3); part = q.uniform(.955, .985) if not crown else q.uniform(.25, .66); t = c.reach(a) * part * pi / 180
        p = on(t, a); down = unit(sub(on(t + .04, a), p)); side = unit(sub(on(t, a + .04), p)); out = unit(cross(side, down)); out = out if dot(out, sub(p, at)) > 0 else mul(out, -1)
        front = max(0, cos(a)) ** 2 * (not crown); long = q.uniform(.021, .030) * (1 - .42 * front) * (1 if not crown else 1.05); root = sub(p, mul(out, .004))
        for k in (-1, 0, 1):
            way = unit(add(add(mul(out, .42 if not crown else 1), mul(down, 1 if not crown else .15)), mul(side, (.42 if not crown else .5) * k + q.uniform(-.12, .12)))); e = mul(unit(add(side, mul(down, .3 * k))), .0062 if not crown else .0052); b = add(root, mul(side, (.0088 if not crown else .0040) * k)); tip = add(b, mul(way, long * (1 if k == 0 else .78)))
            LOOKS[id(m), len(m.faces)] = ("tuft", ((0, 1), (1, 1), (.5, 0))); f = (m.point(sub(b, e)), m.point(add(b, e)), m.point(tip)); m.face(f, 1, True)


def eyeball(side):
    p, out = BODY.eyes[side]
    return add(BODY_AT, sub(p, mul(out, BALL + .0015)))


# ---- The flower on its head, in two stiff-jointed parts --------------------------------
STEM = [(0, -.008, 0), (.004, .026, -.006), (.004, .056, -.004), (-.002, .084, .010)]


def leaf(m, root, way, long, wide, slot=1, cup=.5, steps=((0, .14), (.30, .85), (.62, 1), (1, 0))):
    """A leaf with a fold along its middle."""
    across = unit(cross(way, (0, 1, 0))); up = cross(across, way); rows = []
    for t, w in steps:
        c = add(root, add(mul(way, long * t), mul(up, long * cup * (t - 1.1 * t * t))))
        rows.append([m.point(add(c, add(mul(across, wide * w * k), mul(up, wide * w * .3 * abs(k))))) for k in ((-1, 0, 1) if w else (0,))])
    sheet(m, rows, [t for t, _ in steps], "leaf", slot)


def sheet(m, rows, ts, name, slot):
    """Faces between rows of three points (or one at the tip). Across runs u, along runs v."""
    def face(c, uv): LOOKS[id(m), len(m.faces)] = (name, uv); m.face(c, slot, True)
    for a, b, s, t in zip(rows, rows[1:], ts, ts[1:]):
        for k in range(2):
            if len(b) == 1: face((a[k], a[k + 1], b[0]), ((k / 2, s), (k / 2 + .5, s), (.5, t)))
            else: face((a[k], a[k + 1], b[k + 1], b[k]), ((k / 2, s), (k / 2 + .5, s), (k / 2 + .5, t), (k / 2, t)))


def stem(part):
    m, points = Mesh(), curve_(STEM, 6)
    points = points[:4] if part == 0 else points[3:]
    base = (0, 0, 0) if part == 0 else points[0]
    m.join(tube([sub(p, base) for p in points], [.0062 - .0004 * i for i in range(len(points))], 5, 1))
    if part == 0:
        for way, long in ((unit((-.75, .42, .55)), .060), (unit((.7, .55, -.5)), .052)): leaf(m, curve_(STEM, 6)[2], way, long, .017)
    else:                                        # five round petals about a golden middle
        tip = sub(points[-1], base); way = unit((-.62, .50, .62)); a, b = frame(way)
        for i in range(5):
            q = tau * i / 5 + .3; o = add(mul(a, cos(q)), mul(b, sin(q))); e = cross(way, o)
            rows = [[m.point(add(tip, add(mul(o, r), add(mul(e, w * k), mul(way, h - .003 * abs(k)))))) for k in ((-1, 0, 1) if w else (0,))] for r, w, h in ((.006, .005, .002), (.022, .0150, .009), (.035, .0140, .010), (.0425, 0, .006))]
            for r in rows: r.reverse()
            sheet(m, rows, (0, .43, .8, 1), "petal", 3)
        ring = [m.point(add(tip, add(mul(way, .008), add(mul(a, .0115 * cos(tau * i / 7)), mul(b, .0115 * sin(tau * i / 7)))))) for i in range(7)]; top = m.point(add(tip, mul(way, .017)))
        for i in range(7):
            LOOKS[id(m), len(m.faces)] = ("middle", tuple((.5 + .45 * cos(tau * j / 7), .5 + .45 * sin(tau * j / 7)) for j in (i, i + 1)) + ((.5, .5),)); m.face((ring[i], ring[(i + 1) % 7], top), 3, True)
    return m


def curve_(points, steps):
    n, out = len(points) - 1, []
    for i in range(steps + 1):
        t = n * i / steps; k = min(int(t), n - 1); f = t - k
        a, b, c, d = points[max(k - 1, 0)], points[k], points[k + 1], points[min(k + 2, n)]
        out.append(tuple(.5 * (2 * q + (r - p) * f + (2 * p - 5 * q + 4 * r - w) * f * f + (3 * q - p - 3 * r + w) * f ** 3) for p, q, r, w in zip(a, b, c, d)))
    return out


SNAIL = 1.66                                    # its size


def snail(hidden=0.0, reach=0.0):
    """The tiny thing in its hand. Looks along +Z. hidden: how far its feelers are drawn in. reach: how far the left one stretches ahead. Both 0 to 1."""
    m = Mesh(); k = SNAIL
    m.join(tube([(0, .0062, -.024), (0, .0062, -.004), (0, .0068, .014), (0, .015, .024)], [.002, .0062, .0062, .0048], 6)); body = len(m.faces)
    m.join(lathe([(0, -.0085), (.010, -.007), (.0145, 0), (.010, .007), (0, .0085)], 10), (0, .0205, -.004), (0, 0, 90)); shell = len(m.faces)
    for s in (-1, 1):
        tip = (s * lerp(.006, .0025, hidden), lerp(.031, .0185, hidden), lerp(.032, .0262, hidden)); tip = add(tip, mul((-.001, .0025, .0130), reach if s > 0 else 0))
        m.join(tube([(s * .002, .0138, .0225), tip], [.0021, .0028], 5))
    m.points = [mul(p, k) for p in m.points]
    for i, f in enumerate(m.faces):
        if body <= i < shell: LOOKS[id(m), i] = ("shell", tuple((.5 + (m.points[c][2] / k + .004) / .031, .5 - (m.points[c][1] / k - .0205) / .031) for c in f))
        else: LOOKS[id(m), i] = ("snail", tuple((clamp((m.points[c][2] / k + .026) / .062), clamp(1 - m.points[c][1] / k / .034)) for c in f))
    return m


# ---- All parts: name, bone, mesh -------------------------------------------------------
SURFACE = {}


def parts():
    """Every part at its bone's origin. SURFACE keeps the fine shape behind each stone and each cushion for the painter."""
    SURFACE["Body"] = (BODY, BODY_AT)
    # The moss touches the top of the eyes, hangs longer over its right cheek and lower still at the back.
    face = tongues(lambda a: 93 - 28 * max(0, cos(a)) ** 1.3 + 8 * max(0, -cos(a)), (-50, 14, 10), (-68, 14, 25), (-90, 15, 14), (-108, 15, 24), (-134, 17, 12), (-24, 12, 3), (5, 11, 5), (34, 11, 5), (54, 14, 15), (80, 15, 7), (104, 16, 16), (138, 18, 8), (165, 17, 18), (-162, 17, 15))
    near_eye = lambda p: 1 + 7 * max(1 - smoothstep(.03, .07, length(sub(p, c))) for c, _ in BODY.eyes.values()) + 5 * (1 - smoothstep(.01, .03, min(length(sub(p, mix(a, b, .5))) for a, b in zip(BODY.path, BODY.path[1:]))))
    out = [("Body", "body", stone(BODY, 880, BODY_AT, lambda d: d[1] > .62 and d[2] < .7, 34, near_eye))]
    pads = Cushion(BODY.plain, face, .018, 3, (0, 1, 0), 40, .40); SURFACE["Moss Cap"] = (pads, BODY_AT); cap = moss(pads, BODY_AT, 1210, 110, 24)
    for (x, z), long in (((-.42, -.30), .078), ((.50, -.45), .070), ((.62, .30), .058)):      # three soft clumps on top
        d = unit((x, 1, z)); root = add(BODY_AT, mul(BODY.plain(d), 1.02)); a, b = frame(d)
        for k, (turn_, l) in enumerate(((.3, 1), (2.5, .8), (4.4, .65))):
            leaf(cap, root, unit(add(d, mul(add(mul(a, cos(turn_)), mul(b, sin(turn_))), .55))), long * l, long * .19, 1, .5, ((0, .7), (.45, 1), (.85, .62), (1, 0)))
    tufts(cap, pads, BODY_AT); out.append(("Moss Cap", "body", cap))
    for s, name in ((1, "L"), (-1, "R")): out += [(f"Eye.{name}", f"eye.{name}", eye(s)), (f"Lid.{name}", f"lid.{name}", lid(s))]
    out += [("Stem", "stem", stem(0)), ("Flower", "bell", stem(1))]
    # Every stone its own: radii, worn planes. Front of a limb is +Z, its outer side is +X on the left.
    own = {
        "Shoulder": (((.058, .046, .050), [((.5, 1, .3), .84), ((.6, -.3, 1), .78), ((-.2, -.5, -1), .82)]), ((.054, .050, .054), [((-.9, .5, .5), .78), ((-.1, -.6, 1), .80), ((.4, .2, -1), .86)])),
        "Upper Arm": (((.036, .033, .031), [((.8, .2, .8), .76), ((-1, .1, -.3), .82)]), ((.040, .031, .034), [((-.4, .3, 1), .76), ((.5, -.4, -1), .80)])),
        "Forearm": (((.056, .070, .044), [((.75, .25, 1), .74), ((-.85, -.2, .7), .80), ((.1, .3, -1), .78)]), ((.052, .073, .047), [((-.55, -.25, 1), .73), ((.9, .35, .5), .80), ((-.6, .2, -1), .78)])),
        "Palm": (((.053, .037, .031), [((.1, .1, 1), .74), ((.1, -.1, -1), .74), ((.9, .6, 0), .86)]), ((.051, .039, .032), [((-.25, 0, 1), .74), ((.1, .3, -1), .76), ((-.8, -.6, .2), .84)])),
        "Fingers": (((.051, .034, .025), [((0, .15, 1), .74), ((.3, -.3, -1), .76), ((.8, -.8, .2), .82)]), ((.048, .036, .027), [((.2, -.2, 1), .74), ((-.2, .2, -1), .76), ((-.9, -.5, 0), .82)])),
        "Thumb": (((.018, .030, .017), [((.3, .2, 1), .74), ((-.6, 0, -1), .8)]), ((.019, .028, .018), [((-.3, -.2, 1), .74), ((.7, .1, -1), .8)])),
        "Leg": (((.053, .041, .047), [((.4, .2, 1), .78), ((1, -.1, -.2), .82), ((-.5, 0, -1), .84)]), ((.051, .043, .050), [((-.7, .3, .9), .77), ((.8, -.2, .5), .84), ((-.3, 0, -1), .82)])),
        "Foot": (((.060, .036, .078), [((0, -1, 0), .76), ((.25, 1, .35), .76), ((1, .3, .5), .84)]), ((.063, .036, .074), [((0, -1, 0), .76), ((-.35, 1, .15), .76), ((.7, .3, 1), .84)])),
    }
    for s, name in ((1, "L"), (-1, "R")):
        k = 0 if s > 0 else 20
        def make(part, goal, at, hidden=None): r, planes = own[part][s < 0]; shape = Shape(r, planes, 11 + k); SURFACE[f"{part}.{name}"] = (shape, at); return stone(shape, goal, at, hidden)
        r, planes = own["Shoulder"][s < 0]; top = Shape(r, planes, 11 + k)
        at = (s * .008, -.012, 0); lean = unit((s * .35, 1, 0))
        rim = tongues(lambda a: 60, (s * 80, 45, 22), (20 * s, 30, 10), (200, 40, 14))
        green = Cushion(top, rim, .011, 6 + k, lean, 9, .7); SURFACE[f"Shoulder Moss.{name}"] = (green, at)
        out += [(f"Shoulder.{name}", f"arm.{name}", make("Shoulder", 110, at, lambda d: dot(d, lean) > .75)), (f"Shoulder Moss.{name}", f"arm.{name}", moss(green, at, 140, 40, 9))]
        out.append((f"Upper Arm.{name}", f"arm.{name}", make("Upper Arm", 84, (0, -.092, 0))))
        out.append((f"Forearm.{name}", f"forearm.{name}", make("Forearm", 220, (0, -.066, .002))))
        # A mitten: palm, one broad stone for the fingers, a thumb toward the body.
        out.append((f"Palm.{name}", f"hand.{name}", make("Palm", 136, (0, -.034, 0))))
        out.append((f"Fingers.{name}", f"fingers.{name}", make("Fingers", 136, (0, -.034, .002))))
        out.append((f"Thumb.{name}", f"thumb.{name}", make("Thumb", 70, (0, -.024, 0))))
        out.append((f"Leg.{name}", f"leg.{name}", make("Leg", 130, (0, -.040, 0))))
        out.append((f"Foot.{name}", f"foot.{name}", make("Foot", 160, (0, 0, .014))))
    return out


def inside(shape, at, bone, p):
    """How far a point lies outside a stone. Below zero it lies within."""
    r, o = bone; q = sub(tuple(sum(r[k][i] * (p[k] - o[k]) for k in range(3)) for i in range(3)), at); far = length(q)
    return far - length(shape(mul(q, 1 / far)))


def settle(s, body, foot, way, place, touch):
    """Slides a leg stone between body and foot. touch 0: rests against the body. .5: the same air above and below."""
    n = "L" if s > 0 else "R"; shape, at = SURFACE[f"Leg.{n}"]; fs, fa = SURFACE[f"Foot.{n}"]
    rim = [add(at, shape(d)) for d in RIM]
    for _ in range(3):
        pts = [add(place, apply(way, p)) for p in rim]
        up = min(inside(BODY.plain, BODY_AT, body, p) for p, d in zip(pts, RIM) if d[1] > 0); low = min(inside(fs, fa, foot, p) for p, d in zip(pts, RIM) if d[1] < 0)
        place = add(place, apply(way, (0, up - (touch if up + low > 0 else .5) * (up + low), 0)))
    GAPS.append((n, up, low)); return way, place


RIM = [unit((sin(b) * sin(a), cos(b), sin(b) * cos(a))) for b in (.12, .4, .7, pi - .7, pi - .4, pi - .12) for a in (tau * i / 9 for i in range(9))]
GAPS = []


# ---- Poses ---------------------------------------------------------------------------------
def bones(body=(0, 0, 0), lean=(0, 0, 0), feet=None, hands=None, stalk=(0, 0), curl=None, look=None, touch=.5, snail=None):
    """Where every bone stands: name -> (turn, place).
    body: shift of the hip. lean: pitch, yaw, roll of the body. feet: side -> (x, y, z, pitch, yaw). hands: side -> (wrist, elbow points to, fingers point to, palm faces)."""
    feet, hands, curl = feet or {}, hands or {}, curl or {}
    out = {}
    r = turn(*lean); hip = add(HIP, body)
    def on(p): return add(hip, apply(r, p))
    out["body"] = (r, hip); out["chest"], out["head"] = (r, on((0, .10, 0))), (r, on((0, .20, 0)))
    head = add(BODY_AT, add(BODY.plain(unit((-.12, 1, .05))), (0, .010, 0)))
    r1 = both(r, turn(stalk[0], 0, 0)); out["stem"] = (r1, on(head))
    out["bell"] = (both(r1, turn(stalk[1], 0, 0)), add(on(head), apply(r1, curve_(STEM, 6)[3])))
    for s, n in ((1, "L"), (-1, "R")):
        x, y, z, pitch, yaw = feet.get(s, (s * .086, 0, 0, 0, s * 14))
        foot = turn(pitch, yaw); ankle = (x, y + .0275, z)
        out[f"foot.{n}"] = (foot, ankle)
        top = on((s * LEG[0], LEG[1], LEG[2])); knee = add(ankle, apply(foot, (0, .036, -.004)))
        middle = mix(top, knee, .5); way = along(sub(knee, top), apply(both(r, SAME), (0, 0, 1)))
        out[f"thigh.{n}"] = (r, top); out[f"leg.{n}"] = settle(s, (r, hip), out[f"foot.{n}"], way, add(middle, apply(way, (0, .040, 0))), touch)
        a = on((s * SHOULDER[0], SHOULDER[1], SHOULDER[2]))
        wrist, elbow_to, fingers_to, palm_to = hands.get(s, ((s * .262, .134, .035), (s * .8, 0, -1), (-s * .12, -1, .12), (-s * .6, 0, -1)))
        d = sub(wrist, a); far = min(length(d), (UPPER + LOWER) * .998); d = unit(d); wrist = add(a, mul(d, far))
        q = (UPPER ** 2 - LOWER ** 2 + far * far) / (2 * far); h = sqrt(max(0, UPPER ** 2 - q * q))
        side = unit(sub(elbow_to, mul(d, dot(elbow_to, d))))
        elbow = add(a, add(mul(d, q), mul(side, h)))
        ahead = mul(side, -1)
        out[f"arm.{n}"] = (along(sub(elbow, a), ahead), a)
        out[f"forearm.{n}"] = (along(sub(wrist, elbow), ahead), elbow)
        hand = along(fingers_to, palm_to); out[f"hand.{n}"] = (hand, wrist)
        bend = curl.get(s, 20)
        out[f"fingers.{n}"] = (both(hand, spin((1, 0, 0), -bend)), add(wrist, apply(hand, (0, -.066, .002))))
        out[f"thumb.{n}"] = (both(hand, both(spin((0, 0, 1), s * 48), spin((1, 0, 0), -30))), add(wrist, apply(hand, (s * .050, -.022, .010))))
    f = out["fingers.L"]; out["snail"] = (turn(-14, 232, 0), add(f[1], add(apply(f[0], (0, -.024, .025)), (0, .0105, 0))))
    if snail is None and look != "snail":                 # it rides on the moss, beside the flower
        d = unit((.22, 1, .62)); out["snail"] = (both(r, turn(24, 25, -8)), on(add(BODY_AT, add(SURFACE["Moss Cap"][0](d), (0, .0005, 0)))))
    aim = add(out["snail"][1], (0, .03, 0)) if look == "snail" else look
    for s, n in ((1, "L"), (-1, "R")):
        c, way = eyeball(s), BODY.eyes[s][1]
        to = unit(add(mul(way, .55), (0, 0, .45)))
        if aim: v = sub(aim, on(c)); to = unit(tuple(sum(r[k][i] * v[k] for k in range(3)) for i in range(3)))
        far = acos(clamp(dot(way, to), -1, 1)); axis = cross(way, to)
        out[f"eye.{n}"] = (both(r, spin(axis, min(far * 180 / pi, 10))) if length(axis) > 1e-6 else r, on(c))
    return lids(out, 1)


LOOK = dict(body=(0, .006, .010), lean=(17, 14, -7), stalk=(4, 10),
            feet={1: (.090, 0, .022, 0, 14), -1: (-.088, .0105, -.035, 9, -14)},
            hands={1: ((.284, .160, .190), (.2, -1, -.3), (.42, .16, .8), (-.1, 1, -.1)), -1: ((-.262, .150, -.055), (-.7, .1, -1), (-.25, -1, -.25), (.5, 0, -1))}, curl={1: 24, -1: 20}, look="snail", touch=.0)
STAND = dict()
WAVE = dict(body=(-.012, .002, 0), lean=(-4, 0, 4), stalk=(-6, -6), hands={1: ((.318, .420, .045), (.9, -.8, -.2), (.18, 1, 0), (0, .05, 1))}, curl={1: 2, -1: 25})


def between(a, b, u):
    """A pose on the way from a to b."""
    if isinstance(a, dict): return {k: between(a[k], b[k], u) for k in a}
    if isinstance(a, tuple): return tuple(between(x, y, u) for x, y in zip(a, b))
    return lerp(a, b, u)


REST = dict(body=(0, 0, 0), lean=(0, 0, 0), stalk=(0, 0), feet={s: (s * .086, 0, 0, 0, s * 14) for s in (1, -1)}, curl={1: 20, -1: 20},
            hands={s: ((s * .262, .134, .035), (s * .8, 0, -1), (-s * .12, -1, .12), (-s * .6, 0, -1)) for s in (1, -1)})


def drift(where, t, much=1.0):
    """The stones hover: every one floats a millimeter or two in its own time."""
    for i, name in enumerate(sorted(n for n in where if n[:3] != "lid")):
        kind = name.split(".")[0]; r, p = where[name]; a = tau * t + i * 2.4
        far = {"arm": .0018, "forearm": .0026, "hand": .0022, "fingers": .0014, "thumb": .0022}.get(kind, 0) * much
        if far: where[name] = (both(r, turn(1.6 * much * sin(a), 0, 1.3 * much * cos(a + 1))), add(p, (far * .5 * cos(a), far * sin(a), far * .5 * sin(a + 2))))
    return where


def blink(t, *times):
    """How far the eyes are open, 1 to 0. Times and t in frames."""
    return min((smoothstep(1.1, 4.4, abs(t - at)) for at in times), default=1)


def idle(f):
    """Breathing, hovering, a look around and two blinks."""
    t = f / 96; a = tau * t; side = .30 * sin(a) * smoothstep(0, .25, abs(sin(a)))
    p = dict(REST, body=(.003 * sin(a), .0035 * sin(2 * a) + .002, 0), lean=(1.5 + 1.2 * sin(2 * a - .6), 6 * sin(a), 1.2 * sin(a)), stalk=(4 * sin(2 * a - 1.4), 5 * sin(2 * a - 2.2)), look=(1.6 * sin(a), .30 + .1 * cos(a), 1.4))
    return lids(drift(bones(**p), t), blink(f, 34, 78, 84)), 0, 0


SEAT = []


def carried(where):
    """The finger carries the snail: it keeps the place that it has on the finger in frame 0."""
    r, p = where["fingers.L"]; back = turned_back(r)
    if not SEAT: SEAT.append((both(back, where["snail"][0]), apply(back, sub(where["snail"][1], p))))
    where["snail"] = (both(r, SEAT[0][0]), add(p, apply(r, SEAT[0][1]))); return where


def look(f):
    """It studies the snail. The snail gets shy and draws in its feelers. It waits, the snail trusts it again and stretches a feeler out to it, and it answers with a small nod."""
    if f and not SEAT: look(0)
    t = f / 120; a = tau * t; shy = smoothstep(34, 40, f) * (1 - smoothstep(66, 88, f)); near = smoothstep(26, 42, f) * (1 - smoothstep(48, 74, f))
    hello = smoothstep(84, 95, f) * (1 - smoothstep(107, 118, f)); nod = smoothstep(92, 100, f) * (1 - smoothstep(102, 115, f))
    p = dict(LOOK, body=(.004 * near, .006 + .002 * sin(2 * a), .010 + .008 * near), lean=(17 + 3.5 * near + 2.6 * nod + .7 * sin(2 * a), 14 + 2 * near + 1.3 * nod, -7 - 3 * near - 3.0 * nod), stalk=(4 + 4 * sin(2 * a), 10 + 7 * sin(2 * a - .9) - 7 * sin(-.9)))
    return lids(carried(drift(bones(**p), t, .5)), blink(f, 58, 104)), shy, hello


def wave(f):
    """The left arm goes up, waves three times and comes down."""
    up = smoothstep(2, 16, f) * (1 - smoothstep(56, 70, f)); mid = sin(pi * up); w = sin(tau * (f - 14) / 14) * smoothstep(12, 20, f) * (1 - smoothstep(50, 58, f))
    goal = dict(REST, body=WAVE["body"], lean=WAVE["lean"], stalk=WAVE["stalk"], curl=WAVE["curl"], hands={1: WAVE["hands"][1], -1: REST["hands"][-1]})
    p = between(REST, goal, up); wrist, elbow, fingers, palm = p["hands"][1]
    p["hands"][1] = (add(wrist, (.05 * mid + .020 * w, 0, .05 * mid)), elbow, add(fingers, (1.0 * mid + .42 * w, 0, .3 * mid)), add(palm, (0, -.8 * mid, 0)))
    p["lean"] = add(p["lean"], (0, 5 * up, 1.6 * w)); p["stalk"] = (p["stalk"][0], p["stalk"][1] + 9 * w); p["look"] = (.3 * up, .32, 1.5)
    return lids(drift(bones(**p), f / 72, .6), blink(f, 8, 62)), 0, 0


def stroll(f): return lids(drift(bones(**walk(f / 32)), f / 32, .5), blink(f, 21)), 0, 0


CLIPS = {"Look at the Snail": (120, look), "Idle": (96, idle), "Walk": (32, stroll), "Wave": (72, wave)}


def walk(t):
    """One moment of the walk, t from 0 to 1. A heavy waddle: the whole stone tips over the foot that stands."""
    feet, hands = {}, {}
    for s in (1, -1):
        p = (t + (0 if s > 0 else .5)) % 1                 # 0: this foot touches the ground in front
        if p < .56: z, y, pitch = lerp(.062, -.062, p / .56), 0, 0
        else:
            q = (p - .56) / .44
            z, y, pitch = lerp(-.062, .062, smoothstep(0, 1, q)), .038 * sin(pi * q), 22 * sin(pi * q) * (1 - 1.9 * q)
        feet[s] = (s * .084, y, z, pitch, s * 12)
        swing = -cos(tau * p)
        hands[s] = ((s * .338, .150 + .022 * swing * swing, .02 + .080 * swing), (s * 1.6, .3, -1), (-s * .1, -1, .12 + .35 * swing), (-s * .6, 0, -1))
    tip = sin(tau * (t - .03))                              # over the left foot while it carries
    return dict(body=(.026 * tip, .010 * abs(tip) + .007, 0), lean=(7 + 2 * cos(2 * tau * t), 9 * cos(tau * t), -13 * tip), feet=feet, hands=hands, stalk=(9 * cos(2 * tau * t + 1), 12 * cos(2 * tau * t)), curl={1: 24, -1: 24})


# ---- The skeleton --------------------------------------------------------------------------------
ABOVE = {"body": None, "chest": "body", "head": "chest", "stem": "head", "bell": "stem", "snail": None}
for _n in "LR": ABOVE |= {f"eye.{_n}": "head", f"lid.{_n}": "head", f"arm.{_n}": "chest", f"forearm.{_n}": f"arm.{_n}", f"hand.{_n}": f"forearm.{_n}", f"fingers.{_n}": f"hand.{_n}", f"thumb.{_n}": f"hand.{_n}", f"thigh.{_n}": "body", f"leg.{_n}": f"thigh.{_n}", f"foot.{_n}": f"leg.{_n}"}      # chest, head and thighs hold no stone: with them the bones are those that games know from people
TITLE = {"body": "Hips", "bell": "Flower", "snail": "Perch", "arm.L": "UpperArm.L", "arm.R": "UpperArm.R", "leg.L": "Shin.L", "leg.R": "Shin.R"}


def title(bone): return TITLE.get(bone, bone[0].upper() + bone[1:])


def joints():
    """The skeleton in its rest pose, parents first."""
    rest = bones(**STAND); out = [{"name": "Root", "translation": [0, 0, 0], "boneLength": .06}]
    for b, up in ABOVE.items():
        p = rest[b][1]; o = rest[up][1] if up else (0, 0, 0)
        out.append({"name": title(b), "parentName": title(up) if up else "Root", "translation": [round(v, 6) for v in sub(p, o)], "boneLength": .04})
    return out


def axis_angle(r):
    c = clamp((r[0][0] + r[1][1] + r[2][2] - 1) / 2, -1, 1); a = acos(c); n = (r[2][1] - r[1][2], r[0][2] - r[2][0], r[1][0] - r[0][1])
    if a < 1e-7: return (0, 1, 0), 0
    if length(n) < 1e-6: k = max(range(3), key=lambda i: r[i][i]); n = tuple((r[i][k] + r[k][i]) / 2 + (i == k) for i in range(3))
    return unit(n), a * 180 / pi


def moves(where, rest):
    """What each bone does, measured from the rest pose, parents first. The snail is a prop that stands straight on its bone, so its bone takes the whole turn."""
    out, now = [], {None: (SAME, (0, 0, 0), (0, 0, 0))}
    for b, up in ABOVE.items():
        r = where[b][0] if b == "snail" else both(where[b][0], turned_back(rest[b][0])); at = rest[b][1]; pr, pt, po = now[up]
        carried = add(pt, apply(pr, sub(at, po))); now[b] = (r, where[b][1], at)
        axis, degrees = axis_angle(both(r, turned_back(pr)))
        out.append({"bone": title(b), "offset": [round(v, 6) for v in sub(where[b][1], carried)]})
        out.append({"bone": title(b), "axis": [round(v, 7) for v in axis], "degrees": round(degrees, 5)})
    return out


def whole():
    """All stones in one mesh in the rest pose: mesh, places in the picture for each corner, and the points of each bone."""
    places, fields, _ = layout(); rest = bones(**STAND); m, uv, owns = Mesh(), [], {}
    for name, bone, part in PARTS:
        r, p = rest[bone]; base = len(m.points)
        for q in part.points: m.point(add(p, apply(r, q)))
        owns.setdefault(title(bone), []).extend(range(base + 1, len(m.points) + 1))
        for i, f in enumerate(part.faces):
            m.face(tuple(base + c for c in f), 0, True); uv.append(places[name, i] if (name, i) in places else place_in(fields, LOOKS[id(part), i]))
    return m, uv, owns, fields


def posed(pose, extra=True):
    """All parts in a pose, as (name, mesh)."""
    where, out = (pose if "body" in pose and "foot.L" in pose else bones(**pose)), []
    for name, bone, m in PARTS:
        r, p = where[bone]; q = Mesh(); q.points = [add(p, apply(r, v)) for v in m.points]; q.faces, q.slots, q.smooth = m.faces, m.slots, m.smooth
        out.append((name, q))
    if extra:
        r, p = where["snail"]
        q = snail(); q.points = [add(p, apply(r, v)) for v in q.points]; out.append(("Snail", q))
    return out


PARTS = parts()


# ---- The picture: one shared set for golem and snail ------------------------------------------
SIZE, MARGIN = 1024, 5
FIELDS = {"eye": (116, 116), "leaf": (30, 80), "petal": (44, 62), "middle": (30, 30), "stem": (10, 30), "shell": (84, 84), "snail": (72, 44), "lid": (72, 72), "tuft": (12, 30)}    # small painted fields, in pixels


def charts():
    """Lays every stone out flat: a front and a back, a top for moss. name -> (width, height, [(part, face, places in pixels at scale 1)])."""
    out = {}
    for name, bone, m in PARTS:
        kind = name.split(".")[0]
        for i, f in enumerate(m.faces):
            if (id(m), i) in LOOKS: continue
            if kind in ("Stem", "Flower"): LOOKS[id(m), i] = ("stem", tuple((.5, clamp(1 - (m.points[c][1] + .01) / .08)) for c in f)); continue
            shape, at = SURFACE[name]; mossy = isinstance(shape, Cushion)
            if mossy: axis, up, radii = shape.axes[1], mul(shape.axes[2], -1), shape.shape.__self__.radii if hasattr(shape.shape, "__self__") else shape.shape.radii
            else:
                radii = shape.radii; axis, up = ((0, 1, 0), (0, 0, -1)) if kind == "Foot" else ((0, 0, 1), (0, 1, 0))
            q = [unit(tuple((m.points[c][k] - at[k]) / radii[k] for k in range(3))) for c in f]
            side = 1 if mossy or dot(add(add(q[0], q[1]), q[2]), axis) > 0 else -1
            axis = mul(axis, side); right = cross(up, axis); spots = []
            for d in q:
                x, y, z = dot(d, right), dot(d, up), dot(d, axis); flat = sqrt(x * x + y * y); far = acos(clamp(z, -1, 1)) / max(flat, 1e-9)
                spots.append((x * far * length(tuple(right[k] * radii[k] for k in range(3))), -y * far * length(tuple(up[k] * radii[k] for k in range(3)))))
            k = {"Body": 1.12 if side > 0 else .85, "Moss Cap": 1.0, "Foot": 1.0 if side > 0 else .45}.get(kind, 1.0)
            out.setdefault((name, side), []).append((name, i, [(u * k, v * k) for u, v in spots]))
    return out


def fit(boxes, size):
    """Places boxes from the bottom left up. Gives None when they do not fit."""
    line, out = [(0, 0, size)], {}
    for name, (w, h) in sorted(boxes.items(), key=lambda b: (-b[1][1], -b[1][0], str(b[0]))):
        best = None
        for i, (x, _, _) in enumerate(line):
            if x + w > size: break
            y = max(l[1] for l in line[i:] if l[0] < x + w)
            if y + h <= size and (best is None or (y, x) < best): best = (y, x)
        if best is None: return None
        y, x = best; out[name] = (x, y); new = []
        for a, b, c in line:
            if a < x: new.append((a, b, min(c, x)))
            if c > x + w: new.append((max(a, x + w), b, c))
        line = sorted(new + [(x, y + h, x + w)])
    return out


def layout():
    """(part, face) -> places in the picture from 0 to 1, and for the painter where each field and chart lies."""
    flat = charts(); lo, hi, best = 200.0, 3000.0, None
    ends = {n: (min(p[0] for _, _, s in c for p in s), min(p[1] for _, _, s in c for p in s), max(p[0] for _, _, s in c for p in s), max(p[1] for _, _, s in c for p in s)) for n, c in flat.items()}
    for _ in range(16):
        k = (lo + hi) / 2
        boxes = {n: (ceil((e[2] - e[0]) * k) + 2 * MARGIN, ceil((e[3] - e[1]) * k) + 2 * MARGIN) for n, e in ends.items()} | {("field", n): (w + 2 * MARGIN, h + 2 * MARGIN) for n, (w, h) in FIELDS.items()}
        spots = fit(boxes, SIZE)
        if spots: lo, best = k, (k, spots)
        else: hi = k
    k, spots = best; places = {}
    for n, c in flat.items():
        for part, i, s in c: places[part, i] = [((u - ends[n][0]) * k + spots[n][0] + MARGIN, (v - ends[n][1]) * k + spots[n][1] + MARGIN) for u, v in s]
    fields = {n: (spots["field", n][0] + MARGIN, spots["field", n][1] + MARGIN, *FIELDS[n]) for n in FIELDS}
    return places, fields, k


def place_in(fields, look):
    name, spots = look; x, y, w, h = fields[name]
    return [(x + 1 + u * (w - 2), y + 1 + v * (h - 2)) for u, v in spots]


def soft_normals(m):
    n = [(0.0, 0.0, 0.0)] * len(m.points)
    for f in m.faces:
        o = m.points[f[0]]; a = (0.0, 0.0, 0.0)
        for i in range(1, len(f) - 1): a = add(a, cross(sub(m.points[f[i]], o), sub(m.points[f[i + 1]], o)))
        for i in f: n[i] = add(n[i], a)
    return [unit(v) if length(v) > 1e-16 else (0, 1, 0) for v in n]


# Colors are linear.
SLATE, STEEL, PALE, OCHRE, LEMON = (.088, .124, .170), (.180, .240, .300), (.400, .465, .510), (.46, .25, .045), (.58, .43, .13)
SHADE, GREEN, TIP = (.014, .044, .014), (.062, .175, .026), (.26, .40, .050)


def patches():
    """Where lichen grows: part -> [(way, radius in meters)]. Only a few."""
    return {"Body": [(unit((-.62, -.02, .80)), .0), (unit((.80, -.38, .52)), .021), (unit((-.30, -.74, .62)), .015), (unit((-.80, -.55, -.1)), .024)], "Forearm.R": [(unit((-.5, .3, .9)), .017)], "Forearm.L": [(unit((.5, -.3, .9)), .013), (unit((-.75, .1, .8)), .012)],
            "Foot.L": [(unit((.1, .9, .7)), .015)], "Foot.R": [(unit((-.75, .55, .2)), .017)], "Shoulder.R": [(unit((-.7, -.4, .8)), .012)], "Palm.R": [(unit((.1, .2, 1)), .010)], "Leg.L": [(unit((.5, -.1, .9)), .011)]}


class Painter:
    """Color, relief, gloss and glow for one place on one part."""
    def __init__(self, name, up):
        self.name, self.up = name, up; self.shape, self.at = SURFACE[name]; self.kind = name.split(".")[0]; self.seed = sum(map(ord, name)) % 97
        self.lichen = [(self.shape(d) if self.kind != "Body" else BODY.plain(d), r) for d, r in patches().get(name, ())]
        self.moss = isinstance(self.shape, Cushion)

    def ring(self, d):
        """How far from the nearer eye, in eye radii."""
        return min(length(sub(BODY.plain(d), c)) for c, _ in BODY.eyes.values()) / EYE

    def crack(self, p):
        """1 in a fine crack."""
        if noise(p[0] * 13, p[1] * 13, p[2] * 13, self.seed + 5) < .16: return 0
        return 1 - smoothstep(.012, .055, abs(noise(p[0] * 26, p[1] * 26, p[2] * 26, self.seed)))

    def spot(self, p):
        return max((1 - smoothstep(.72, .95, length(sub(p, c)) / r * (1 + .30 * noise(p[0] * 120, p[1] * 120, p[2] * 120, 9)) if r else 2) for c, r in self.lichen), default=0)

    def strand(self, d):
        a, t, q = self.shape.where(d)
        k = 1 if self.kind == "Moss Cap" else .36                                       # a small stone, but the same moss
        return noise(sin(a) * 11 * k * max(.3, sin(t)), cos(a) * 11 * k * max(.3, sin(t)), t * 3.2 * k + self.seed + .5 * noise(a * 2 * k, t * 5 * k, 0, 4), 2)

    def height(self, d, p):
        if self.moss: return .0016 * self.strand(d) + .0004 * noise(p[0] * 210, p[1] * 210, p[2] * 210, 3)
        return .0007 * noise(p[0] * 70, p[1] * 70, p[2] * 70, self.seed) - .0012 * self.crack(p) + .0007 * self.spot(p)

    def point(self, d):
        p = self.shape(d); return add(p, mul(unit(p), self.height(d, p)))

    def color(self, d, p, n):
        """Color, openness (red of the gloss picture), roughness, glow."""
        light = clamp(.5 + .5 * dot(self.up, n)); brush = fbm(p[0] * 24, p[1] * 24, p[2] * 24, 2, self.seed); glow = (0, 0, 0)
        if self.moss:
            c = self.shape.pad(d); q = self.shape.where(d)[2]; s = self.strand(d)
            tone = clamp(c ** .6 * .85 + .35 * s + .12 * brush)
            col = mix(SHADE, GREEN, smoothstep(0, .55, tone)); col = mix(col, TIP, smoothstep(.55, 1.15, tone + .30 * (light - .6)) * .80)
            fringe = smoothstep(.60, .92, q) * (1 - smoothstep(.97, 1.03, q)); col = mix(col, TIP, .16 * fringe * clamp(.6 + s))
            open_ = (1 - .55 * smoothstep(.93, 1.02, q)) * lerp(.62, 1, smoothstep(0, .4, c))
            return mul(col, .66 + .46 * light), open_, .92, glow
        w = self.shape.worn(d); edge = 4 * w * (1 - w); far = 9.0
        col = mix(SLATE, STEEL, clamp(.62 + .9 * brush)); col = mix(col, PALE, clamp(.62 * smoothstep(.45, .95, w) + .42 * edge * clamp(.75 + 1.6 * brush)))
        col = mul(col, .60 + .52 * light)
        if self.kind == "Body":
            far = self.ring(d)
            open_ = lerp(.42, 1, smoothstep(.90, 1.42, far)); a, t, q = self.shape_rim.where(d); open_ *= lerp(.50, 1, smoothstep(1.0, 1.22, q))
            line = min(length(sub(BODY.plain(d), mix(a, b, u / 6))) for a, b in zip(BODY.path, BODY.path[1:]) for u in range(7))
            col = mul(col, lerp(.38, 1, smoothstep(.002, .0085, line))); col = mix(col, PALE, .35 * smoothstep(.008, .011, line) * (1 - smoothstep(.011, .016, line)))
            warm = 1 - smoothstep(.95, 1.55, far); glow = mul((1, .52, .13), .10 * warm); col = mix(col, (.16, .105, .06), .60 * (1 - smoothstep(.95, 1.38, far)))
        else:
            r = self.shape.radii[1]; open_ = lerp(.55, 1, 1 - smoothstep(.62, 1.0, abs(p[1]) / r)) if self.kind != "Foot" else lerp(1, .5, smoothstep(.1, -.6, p[1] / r))
            if self.kind in ("Shoulder",): open_ = lerp(open_, .6, smoothstep(.2, .7, d[1]))
        k = self.crack(p) * smoothstep(1.15, 1.5, far); col = mul(col, 1 - .62 * k)
        s = self.spot(p); grain = noise(p[0] * 260, p[1] * 260, p[2] * 260, 5); col = mix(col, mul(mix(OCHRE, LEMON, clamp(.45 + 1.3 * grain)), .72 + .4 * light), .9 * s)
        return mul(col, lerp(.72, 1, open_)), open_, lerp(clamp(.70 - .16 * w + .12 * brush, .45, .85), .95, s), glow


def field(name, u, v):
    """The small painted fields. u to the right, v down, both 0 to 1. Color, roughness, glow."""
    if name == "eye":
        x, y = (u - .5) * 80, (.5 - v) * 80; far = sqrt(x * x + y * y)                    # degrees from the middle of the ball. The stone frames it at 28
        dark = 1 - smoothstep(10.2, 14.6, far); ring = exp(-((far - 16.8) / 2.8) ** 2); rim = smoothstep(20, 29, far)
        g = mix((1, .70, .25), (.78, .40, .075), rim); g = mix(g, (1, .86, .48), .85 * ring); g = mul(g, 1 + .10 * y / 28)
        amber = mix((.115, .036, .006), (.030, .008, .002), 1 - smoothstep(2, 11, far)); amber = mix(amber, (.36, .13, .02), smoothstep(-3, -12, y) * .55)
        spark = 1 - smoothstep(1.5, 3.3, sqrt((x + 4.6) ** 2 + (y - 5.2) ** 2)); g = mix(g, amber, dark); g = mix(g, (.95, .80, .52), .85 * spark)
        return mix((.10, .05, .012), (.02, .008, .002), dark), .38, g
    n = noise(u * 9, v * 5, 1, 7)
    if name == "leaf": return mul(mix(mix(SHADE, GREEN, smoothstep(0, .45, v)), TIP, smoothstep(.35, 1, v) * .9), (.80 + .25 * n) * (1 - .30 * exp(-((u - .5) / .06) ** 2)) * (1.12 if u < .5 else .9)), .75, (0, 0, 0)
    if name == "petal": return mix(mul(mix((.86, .60, .16), (.88, .86, .80), smoothstep(.05, .42, v)), 1 - .13 * exp(-((u - .5) / .05) ** 2) - .06 * abs(sin(u * 22)) * (1 - v)), (.93, .92, .90), .5 * smoothstep(.6, 1, v)), .70, mul(mix((.50, .30, .08), (.62, .55, .40), smoothstep(.05, .5, v)), .62)
    if name == "middle": far = sqrt((u - .5) ** 2 + (v - .5) ** 2) * 2; return mul(mix((.95, .60, .06), (.62, .27, .015), smoothstep(.2, .9, far)), 1 + .5 * noise(u * 16, v * 16, 0, 2)), .8, (0, 0, 0)
    if name == "tuft": c = mix((.17, .30, .040), (.040, .115, .018), smoothstep(.1, .8, v)); return c, .9, mul(c, .35)          # some light comes through the thin blades
    if name == "lid":                                                                       # stone, lighter above, with the line where it meets the lower lid
        x, y = (u - .5) * 72, (.5 - v) * 72; seam = y + 15 - 9 * (x / 28) ** 2; c = mul(mix(SLATE, STEEL, clamp(.80 + .7 * fbm(u * 3, v * 3, 4, 2, 7))), 1.12 + .012 * y); c = mix(c, PALE, .22 * exp(-((y - 7) / 9) ** 2) * exp(-(x / 17) ** 2))
        c = mul(c, 1 - .22 * (1 - smoothstep(-3, 0, seam))); return mul(c, 1 - .80 * exp(-(seam / 1.7) ** 2)), .66, (0, 0, 0)
    if name == "stem": return mix((.16, .26, .04), (.05, .12, .02), v), .7, (0, 0, 0)
    if name == "shell":
        x, y = u - .5, v - .5; far = sqrt(x * x + y * y) * 2; a = atan2(y, x); turn_ = (far * 2.6 - a / tau) % 1; groove = min(turn_, 1 - turn_) * 2
        c = mix((.62, .30, .055), (.86, .56, .17), smoothstep(.1, .8, groove)); c = mix(c, (.36, .13, .025), .65 * (1 - smoothstep(0, .28, groove)))
        return mul(c, 1.12 - .45 * v + .12 * noise(a * 7, far * 4, 0, 3)), .34, mul(c, .50 * (1.15 - .5 * v))          # the sun shines through it
    return mul(mix((.62, .47, .30), (.34, .22, .13), smoothstep(.45, 1, v)), 1 + .25 * n), .42, mul((.62, .42, .24), .17 * (1.1 - v))


def paint():
    """The four pictures as rows of bytes: color, relief, gloss (red openness, green roughness, blue metal), glow."""
    places, fields, scale = layout(); N = SIZE; stand = bones(**STAND)
    out = [[None] * (N * N) for _ in range(4)]; owner = bytearray(N * N)
    rim = next(SURFACE[n][0] for n in ("Moss Cap",))
    for name, bone, m in PARTS:
        if name not in SURFACE: continue
        r = stand[bone][0]; ink = Painter(name, tuple(r[1][k] for k in range(3))); ink.shape_rim = rim; at = ink.at; soft = soft_normals(m)
        for i, f in enumerate(m.faces):
            if (name, i) not in places: continue
            (x0, y0), (x1, y1), (x2, y2) = s = places[name, i]; area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
            if abs(area) < 1e-9: continue
            P = [sub(m.points[c], at) for c in f]; e1, e2 = sub(P[1], P[0]), sub(P[2], P[0])
            tu, tv = mul(sub(mul(e1, y2 - y0), mul(e2, y1 - y0)), 1 / area), mul(sub(mul(e2, x1 - x0), mul(e1, x2 - x0)), 1 / area)
            slack = 2.2 / max(1, max(abs(x1 - x0) + abs(y1 - y0), abs(x2 - x1) + abs(y2 - y1), abs(x0 - x2) + abs(y0 - y2)))       # a little beyond the edge, so that no gap shows
            for y in range(max(0, floor(min(y0, y1, y2)) - 2), min(N, ceil(max(y0, y1, y2)) + 2)):
                for x in range(max(0, floor(min(x0, x1, x2)) - 2), min(N, ceil(max(x0, x1, x2)) + 2)):
                    j = y * N + x
                    if owner[j] == 2: continue
                    px, py = x + .5, y + .5; b1 = ((px - x0) * (y2 - y0) - (x2 - x0) * (py - y0)) / area; b2 = ((x1 - x0) * (py - y0) - (px - x0) * (y1 - y0)) / area; b0 = 1 - b1 - b2; low = min(b0, b1, b2)
                    if low < -slack or low < 0 and owner[j]: continue
                    owner[j] = 2 if low >= 0 else 1
                    p = add(mul(P[0], b0), add(mul(P[1], b1), mul(P[2], b2))); d = unit(p); u, v = frame(d); h = .0011 / max(length(p), .02)
                    a = ink.point(d); fine = cross(sub(ink.point(unit(add(d, mul(u, h)))), a), sub(ink.point(unit(add(d, mul(v, h)))), a))
                    fine = unit(fine) if length(fine) > 1e-14 else d
                    if dot(fine, d) < 0: fine = mul(fine, -1)
                    n = unit(add(mul(soft[f[0]], b0), add(mul(soft[f[1]], b1), mul(soft[f[2]], b2))))
                    if ink.moss: fine = unit(mix(fine, n, smoothstep(.78, .95, ink.shape.where(d)[2])))
                    if ink.kind == "Body": fine = unit(mix(n, fine, smoothstep(1.30, 1.75, ink.ring(d))))          # the shape itself holds the sockets, and their steep walls get few pixels
                    if dot(fine, n) < .35: fine = unit(add(fine, mul(n, .6)))
                    tx = unit(sub(tu, mul(n, dot(tu, n)))); ty = cross(n, tx); ty = ty if dot(ty, tv) > 0 else mul(ty, -1)
                    col, open_, rough, glow = ink.color(d, ink.shape(d), fine)
                    out[0][j], out[1][j], out[2][j], out[3][j] = col, (dot(fine, tx), dot(fine, ty), dot(fine, n)), (open_, rough, 0), glow
    for name, (x0, y0, w, h) in fields.items():
        for y in range(y0 - MARGIN, y0 + h + MARGIN):
            for x in range(x0 - MARGIN, x0 + w + MARGIN):
                if not (0 <= x < N and 0 <= y < N): continue
                col, rough, glow = field(name, clamp((x + .5 - x0) / w), clamp((y + .5 - y0) / h)); j = y * N + x; owner[j] = 2
                out[0][j], out[1][j], out[2][j], out[3][j] = col, (0, 0, 1), (1, rough, 0), glow
    edge = [j for j in range(N * N) if owner[j]]                                           # let the colors run a few pixels into the free room
    for _ in range(MARGIN):
        grown = []
        for j in edge:
            x, y = j % N, j // N
            for k in ((j - 1) if x else -1, (j + 1) if x < N - 1 else -1, j - N, (j + N) if y < N - 1 else -1):
                if k >= 0 and not owner[k]:
                    owner[k] = 1; grown.append(k)
                    for o in out: o[k] = o[j]
        edge = grown
    free = ((.10, .14, .17), (0, 0, 1), (1, .7, 0), (0, 0, 0)); pictures = []
    for k, o in enumerate(out):
        code = (lambda c: [int(255 * (1.055 * clamp(v) ** (1 / 2.4) - .055 if v > .0031308 else 12.92 * max(0, v)) + .5) for v in c]) if k in (0, 3) else (lambda c: [int(127.5 + 127.5 * clamp(v, -1, 1) + .5) for v in c]) if k == 1 else (lambda c: [int(255 * clamp(v) + .5) for v in c])
        pictures.append([bytes(q for x in range(N) for q in code(o[y * N + x] or free[k])) for y in range(N)])
    return pictures, places, fields, scale


def png(path, rows):
    """Writes a picture. Every row is kept as the difference to its neighbors, in the way that packs smallest."""
    w = len(rows[0]) // 3; chunk = lambda k, d: struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d)); plain, clever, last = bytearray(), bytearray(), bytes(w * 3)
    def guess(a, b, c):
        p = a + b - c; x, y, z = abs(p - a), abs(p - b), abs(p - c); return a if x <= y and x <= z else b if y <= z else c
    for r in rows:
        left, corner = bytes(3) + r[:-3], bytes(3) + last[:-3]
        ways = [bytes((v - a) & 255 for v, a in zip(r, left)), bytes((v - b) & 255 for v, b in zip(r, last)), bytes((v - (a + b) // 2) & 255 for v, a, b in zip(r, left, last)), bytes((v - guess(a, b, c)) & 255 for v, a, b, c in zip(r, left, last, corner))]
        k = min(range(4), key=lambda i: sum(min(v, 256 - v) for v in ways[i])); clever += bytes([k + 1]) + ways[k]; plain += b"\x02" + ways[1]; last = r
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, len(rows), 8, 2, 0, 0, 0)) + chunk(b"IDAT", min((zlib.compress(bytes(d), 9) for d in (plain, clever)), key=len)) + chunk(b"IEND", b""))
    return str(path)
