"""The little golem of MossGolem: river stones that float close together, a cap of moss with a bellflower, and its poses.

It looks along +Z with Y up. X is its left. Its origin lies between its feet. Every stone is stiff and belongs to one bone.
"""
import heapq, random
from math import acos, asin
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


def stone(shape, goal, at=(0, 0, 0), hidden=None, n=11, weight=None):
    m = Mesh(); points, faces = ball(n)
    for d in points: m.point(shape(d))
    for f in faces:
        if hidden is None or not all(hidden(points[i]) for i in f): m.face(f, 0, True)
    m = lighter(m, goal, weight); m.points = [add(at, p) for p in m.points]
    return m


# ---- Measures, in meters ------------------------------------------------------------
HIP = (0, .148, 0)                              # the body turns here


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


def moss(shape, at, reach, thick, goal, around_=72, rings=18, seed=3, lean=(0, 1, 0), cushions=30, size=.40, even=2e-6):
    """A soft cushion of moss over the top of a stone. reach is how far down it comes at each angle, in degrees."""
    m = Mesh(); rng = random.Random(seed)
    y = unit(lean); z = unit(sub((0, 0, 1), mul(y, y[2]))); x = cross(y, z)
    pads = [(unit((rng.gauss(0, 1), abs(rng.gauss(0, 1)) * .9 - .15, rng.gauss(0, 1))), rng.uniform(.7, 1.25) * size) for _ in range(cushions)]
    top, rows = None, []
    def place(t, a, part):
        d = add(mul(y, cos(t)), add(mul(x, sin(t) * sin(a)), mul(z, sin(t) * cos(a))))
        p = shape(d); c = max((1 - (length(sub(d, u)) / r) ** 2 for u, r in pads), default=0)
        swell = thick * (.40 + 1.15 * max(0, c) ** .75)
        if part > .80: v = (part - .80) / .20; swell = swell * sqrt(max(0, 1 - v * v)) * 1.15 - .004 * v
        return m.point(add(at, add(p, mul(unit(p), swell))))
    top = place(0, 0, 0)
    for j in range(1, rings + 1):
        q = j / rings; rows.append([place(reach(tau * i / around_) * q * pi / 180, tau * i / around_, q) for i in range(around_)])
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


def eye(side):
    """The glowing part of an eye: a cap of a ball that lies in its hollow. Around the middle of the ball."""
    out = BODY.eyes[side][1]; a, b = frame(out); n = 12; m = Mesh(); edge = asin(EYE * 1.16 / BALL)
    rows = [[m.point(mul(add(mul(out, cos(u)), mul(add(mul(a, cos(tau * i / n)), mul(b, sin(tau * i / n))), sin(u))), BALL)) for i in range(n)] for u in (edge, edge * .5)]
    top = m.point(mul(out, BALL))
    for i in range(n): m.face((rows[0][i], rows[0][(i + 1) % n], rows[1][(i + 1) % n], rows[1][i]), 2, True); m.face((rows[1][i], rows[1][(i + 1) % n], top), 2, True)
    return m


def pupil(side):
    """The dark middle. It turns around the same ball, so it can look anywhere."""
    out = BODY.eyes[side][1]; a, b = frame(out); n = 10; m = Mesh()
    row = [m.point(mul(add(mul(out, cos(.285)), mul(add(mul(a, cos(tau * i / n)), mul(b, sin(tau * i / n))), sin(.285))), BALL * 1.012)) for i in range(n)]
    top = m.point(mul(out, BALL * 1.022))
    for i in range(n): m.face((row[i], row[(i + 1) % n], top), 4, True)
    return m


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
    for a, b in zip(rows, rows[1:]):
        if len(b) == 1: m.face((a[0], a[1], b[0]), slot, True); m.face((a[1], a[2], b[0]), slot, True)
        else:
            for k in range(2): m.face((a[k], a[k + 1], b[k + 1], b[k]), slot, True)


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
            rows = [[m.point(add(tip, add(mul(o, r), add(mul(e, w * k), mul(way, h - .003 * abs(k)))))) for k in ((-1, 0, 1) if w else (0,))] for r, w, h in ((.006, .005, .002), (.021, .0145, .009), (.034, .0135, .010), (.041, 0, .006))]
            for u, v in zip(rows, rows[1:]):
                if len(v) == 1: m.face((u[0], v[0], u[1]), 3, True); m.face((u[1], v[0], u[2]), 3, True)
                else:
                    for k in range(2): m.face((u[k], v[k], v[k + 1], u[k + 1]), 3, True)
        ring = [m.point(add(tip, add(mul(way, .008), add(mul(a, .0115 * cos(tau * i / 7)), mul(b, .0115 * sin(tau * i / 7)))))) for i in range(7)]; top = m.point(add(tip, mul(way, .017)))
        for i in range(7): m.face((ring[i], ring[(i + 1) % 7], top), 2, True)
    return m


def curve_(points, steps):
    n, out = len(points) - 1, []
    for i in range(steps + 1):
        t = n * i / steps; k = min(int(t), n - 1); f = t - k
        a, b, c, d = points[max(k - 1, 0)], points[k], points[k + 1], points[min(k + 2, n)]
        out.append(tuple(.5 * (2 * q + (r - p) * f + (2 * p - 5 * q + 4 * r - w) * f * f + (3 * q - p - 3 * r + w) * f ** 3) for p, q, r, w in zip(a, b, c, d)))
    return out


def snail():
    """The tiny thing in its hand. Looks along +Z."""
    m = Mesh()
    m.join(tube([(0, .004, -.024), (0, .004, -.004), (0, .006, .014), (0, .015, .024)], [.002, .0062, .0062, .0048], 6))
    m.join(lathe([(0, -.0085), (.010, -.007), (.0145, 0), (.010, .007), (0, .0085)], 10), (0, .0195, -.004), (0, 0, 90))
    for s in (-1, 1): m.join(tube([(s * .002, .017, .025), (s * .006, .031, .032)], [.0021, .0028], 5))
    return m


# ---- All parts: name, bone, mesh -------------------------------------------------------
def parts():
    """Every part at its bone's origin."""
    # The moss touches the top of the eyes, hangs longer over its right cheek and lower still at the back.
    face = tongues(lambda a: 93 - 28 * max(0, cos(a)) ** 1.3 + 8 * max(0, -cos(a)), (-50, 14, 10), (-68, 14, 25), (-90, 15, 14), (-108, 15, 24), (-134, 17, 12), (-24, 12, 3), (5, 11, 5), (34, 11, 5), (54, 14, 15), (80, 15, 7), (104, 16, 16), (138, 18, 8), (165, 17, 18), (-162, 17, 15))
    near_eye = lambda p: 1 + 7 * max(1 - smoothstep(.03, .07, length(sub(p, c))) for c, _ in BODY.eyes.values()) + 5 * (1 - smoothstep(.01, .03, min(length(sub(p, mix(a, b, .5))) for a, b in zip(BODY.path, BODY.path[1:]))))
    out = [("Body", "body", stone(BODY, 880, BODY_AT, lambda d: d[1] > .62 and d[2] < .7, 34, near_eye))]
    cap = moss(BODY.plain, BODY_AT, face, .018, 1230, 110, 24, 3, (0, 1, 0), 40, .40)
    for (x, z), long in (((-.42, -.30), .060), ((.50, -.45), .052), ((.62, .30), .042)):      # three soft clumps on top
        d = unit((x, 1, z)); root = add(BODY_AT, mul(BODY.plain(d), 1.02)); a, b = frame(d)
        for k, (turn_, l) in enumerate(((.3, 1), (2.5, .8), (4.4, .65))):
            leaf(cap, root, unit(add(d, mul(add(mul(a, cos(turn_)), mul(b, sin(turn_))), .55))), long * l, long * .17, 1, .5, ((0, .7), (.45, 1), (.85, .62), (1, 0)))
    out.append(("Moss Cap", "body", cap))
    for s, name in ((1, "L"), (-1, "R")): out += [(f"Eye.{name}", f"eye.{name}", eye(s)), (f"Pupil.{name}", f"gaze.{name}", pupil(s))]
    out += [("Stem", "stem", stem(0)), ("Flower", "bell", stem(1))]
    # Every stone its own: radii, worn planes. Front of a limb is +Z, its outer side is +X on the left.
    own = {
        "Shoulder": (((.058, .046, .050), [((.5, 1, .3), .84), ((.6, -.3, 1), .78), ((-.2, -.5, -1), .82)]), ((.054, .050, .054), [((-.9, .5, .5), .78), ((-.1, -.6, 1), .80), ((.4, .2, -1), .86)])),
        "Upper Arm": (((.036, .033, .031), [((.8, .2, .8), .76), ((-1, .1, -.3), .82)]), ((.040, .031, .034), [((-.4, .3, 1), .76), ((.5, -.4, -1), .80)])),
        "Forearm": (((.056, .070, .044), [((.75, .25, 1), .74), ((-.85, -.2, .7), .80), ((.1, .3, -1), .78)]), ((.052, .073, .047), [((-.55, -.25, 1), .73), ((.9, .35, .5), .80), ((-.6, .2, -1), .78)])),
        "Palm": (((.053, .037, .031), [((.1, .1, 1), .74), ((.1, -.1, -1), .74), ((.9, .6, 0), .86)]), ((.051, .039, .032), [((-.25, 0, 1), .74), ((.1, .3, -1), .76), ((-.8, -.6, .2), .84)])),
        "Fingers": (((.051, .034, .025), [((0, .15, 1), .74), ((.3, -.3, -1), .76), ((.8, -.8, .2), .82)]), ((.048, .036, .027), [((.2, -.2, 1), .74), ((-.2, .2, -1), .76), ((-.9, -.5, 0), .82)])),
        "Thumb": (((.018, .030, .017), [((.3, .2, 1), .74), ((-.6, 0, -1), .8)]), ((.019, .028, .018), [((-.3, -.2, 1), .74), ((.7, .1, -1), .8)])),
        "Leg": (((.052, .037, .046), [((.4, .2, 1), .78), ((1, -.1, -.2), .82), ((-.5, 0, -1), .84)]), ((.049, .039, .049), [((-.7, .3, .9), .77), ((.8, -.2, .5), .84), ((-.3, 0, -1), .82)])),
        "Foot": (((.060, .036, .078), [((0, -1, 0), .76), ((.25, 1, .35), .76), ((1, .3, .5), .84)]), ((.063, .036, .074), [((0, -1, 0), .76), ((-.35, 1, .15), .76), ((.7, .3, 1), .84)])),
    }
    for s, name in ((1, "L"), (-1, "R")):
        k = 0 if s > 0 else 20
        def make(part, goal, at, hidden=None): r, planes = own[part][s < 0]; return stone(Shape(r, planes, 11 + k), goal, at, hidden)
        r, planes = own["Shoulder"][s < 0]; top = Shape(r, planes, 11 + k)
        at = (s * .008, -.012, 0); lean = unit((s * .35, 1, 0))
        rim = tongues(lambda a: 60, (s * 80, 45, 22), (20 * s, 30, 10), (200, 40, 14))
        out += [(f"Shoulder.{name}", f"arm.{name}", make("Shoulder", 110, at, lambda d: dot(d, lean) > .75)), (f"Shoulder Moss.{name}", f"arm.{name}", moss(top, at, rim, .011, 140, 40, 9, 6 + k, lean, 9, .7))]
        out.append((f"Upper Arm.{name}", f"arm.{name}", make("Upper Arm", 84, (0, -.092, 0))))
        out.append((f"Forearm.{name}", f"forearm.{name}", make("Forearm", 220, (0, -.066, .002))))
        # A mitten: palm, one broad stone for the fingers, a thumb toward the body.
        out.append((f"Palm.{name}", f"hand.{name}", make("Palm", 136, (0, -.034, 0))))
        out.append((f"Fingers.{name}", f"fingers.{name}", make("Fingers", 136, (0, -.034, .002))))
        out.append((f"Thumb.{name}", f"thumb.{name}", make("Thumb", 70, (0, -.024, 0))))
        out.append((f"Leg.{name}", f"leg.{name}", make("Leg", 130, (0, -.040, 0))))
        out.append((f"Foot.{name}", f"foot.{name}", make("Foot", 160, (0, 0, .014))))
    return out


# ---- Poses ---------------------------------------------------------------------------------
def bones(body=(0, 0, 0), lean=(0, 0, 0), feet=None, hands=None, stalk=(0, 0), curl=None, look=None):
    """Where every bone stands: name -> (turn, place).
    body: shift of the hip. lean: pitch, yaw, roll of the body. feet: side -> (x, y, z, pitch, yaw). hands: side -> (wrist, elbow points to, fingers point to, palm faces)."""
    feet, hands, curl = feet or {}, hands or {}, curl or {}
    out = {}
    r = turn(*lean); hip = add(HIP, body)
    def on(p): return add(hip, apply(r, p))
    out["body"] = (r, hip)
    head = add(BODY_AT, add(BODY.plain(unit((-.12, 1, .05))), (0, .010, 0)))
    r1 = both(r, turn(stalk[0], 0, 0)); out["stem"] = (r1, on(head))
    out["bell"] = (both(r1, turn(stalk[1], 0, 0)), add(on(head), apply(r1, curve_(STEM, 6)[3])))
    for s, n in ((1, "L"), (-1, "R")):
        x, y, z, pitch, yaw = feet.get(s, (s * .086, 0, 0, 0, s * 14))
        foot = turn(pitch, yaw); ankle = (x, y + .0275, z)
        out[f"foot.{n}"] = (foot, ankle)
        top = on((s * LEG[0], LEG[1], LEG[2])); knee = add(ankle, apply(foot, (0, .036, -.004)))
        middle = mix(top, knee, .5); way = along(sub(knee, top), apply(both(r, SAME), (0, 0, 1)))
        out[f"leg.{n}"] = (way, add(middle, apply(way, (0, .040, 0))))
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
    f = out["fingers.L"]; out["snail"] = (turn(-14, 232, 0), add(f[1], add(apply(f[0], (0, -.024, .025)), (0, .0145, 0))))
    aim = add(out["snail"][1], (0, .03, 0)) if look == "snail" else look
    for s, n in ((1, "L"), (-1, "R")):
        c, way = eyeball(s), BODY.eyes[s][1]
        out[f"eye.{n}"] = (r, on(c))
        to = unit(add(mul(way, .55), (0, 0, .45)))
        if aim: v = sub(aim, on(c)); to = unit(tuple(sum(r[k][i] * v[k] for k in range(3)) for i in range(3)))
        far = acos(clamp(dot(way, to), -1, 1)); axis = cross(way, to)
        out[f"gaze.{n}"] = (both(r, spin(axis, min(far * 180 / pi, 10))) if length(axis) > 1e-6 else r, on(c))
    return out


LOOK = dict(body=(0, -.004, .010), lean=(17, 14, -11), stalk=(4, 10),
            feet={1: (.088, 0, .040, 0, 14), -1: (-.088, 0, -.035, 0, -14)},
            hands={1: ((.284, .160, .190), (.2, -1, -.3), (.42, .16, .8), (-.1, 1, -.1)), -1: ((-.262, .150, -.055), (-.7, .1, -1), (-.25, -1, -.25), (.5, 0, -1))}, curl={1: 24, -1: 20}, look="snail")
STAND = dict()
WAVE = dict(body=(-.012, 0, 0), lean=(-4, 0, 4), stalk=(-6, -6), hands={1: ((.318, .420, .045), (.9, -.8, -.2), (.18, 1, 0), (0, .05, 1))}, curl={1: 2, -1: 25})


def walk(t):
    """One moment of the walk, t from 0 to 1. A heavy waddle: the whole stone tips over the foot that stands."""
    feet, hands = {}, {}
    for s in (1, -1):
        p = (t + (0 if s > 0 else .5)) % 1                 # 0: this foot touches the ground in front
        if p < .56: z, y, pitch = lerp(.062, -.062, p / .56), 0, 0
        else:
            q = (p - .56) / .44
            z, y, pitch = lerp(-.062, .062, smoothstep(0, 1, q)), .050 * sin(pi * q), 22 * sin(pi * q) * (1 - 1.9 * q)
        feet[s] = (s * .084, y, z, pitch, s * 12)
        swing = -cos(tau * p)
        hands[s] = ((s * .338, .150 + .022 * swing * swing, .02 + .080 * swing), (s * 1.6, .3, -1), (-s * .1, -1, .12 + .35 * swing), (-s * .6, 0, -1))
    tip = sin(tau * (t - .03))                              # over the left foot while it carries
    return dict(body=(.026 * tip, .010 * abs(tip) - .006, 0), lean=(7 + 2 * cos(2 * tau * t), 9 * cos(tau * t), -13 * tip), feet=feet, hands=hands, stalk=(9 * cos(2 * tau * t + 1), 12 * cos(2 * tau * t)), curl={1: 24, -1: 24})


def posed(pose, extra=True):
    """All parts in a pose, as (name, mesh)."""
    where, out = bones(**pose), []
    for name, bone, m in PARTS:
        r, p = where[bone]; q = Mesh(); q.points = [add(p, apply(r, v)) for v in m.points]; q.faces, q.slots, q.smooth = m.faces, m.slots, m.smooth
        out.append((name, q))
    if pose is LOOK and extra:
        r, p = where["snail"]
        q = snail(); q.points = [add(p, apply(r, mul(v, 1.25))) for v in q.points]; out.append(("Snail", q))
    return out


PARTS = parts()
