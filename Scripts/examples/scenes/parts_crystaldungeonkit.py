"""Pieces of the crystal dungeon kit. Everything snaps on a grid of 2 meters.

How the pieces meet: every wall piece shows its room side at Z = 0 and has its body behind it, down to Z = -THICK.
Where two pieces join (X = -1 and X = 1, or 2 m from a corner) all of them end in the same outline, RIM. Some courses
end there in a joint and others run straight through, so no upright seam gives the grid away.
Floors meet in a joint JOINT below their top. While a piece is built, the slot of a face is the name of its surface.
"""
import struct
import zlib

from kit import *

THICK, JOINT, SINK = .5, .05, .012       # body of a wall, depth of a floor joint, how far end caps stand back
COURSES = (-JOINT, .60, 1.35, 2.15, 2.90, 3.48, 4.0)
THROUGH = {2: .11, 5: .27}       # courses that run through the joint, and how far they stand out there
LIFT = (.22, .11, .11, .10, .07, .27)
BEVEL = (.11, .085, .085, .085, .06, .11)
DETAIL = 0                       # 0 is the full piece. 1 and 2 make the builders leave out bevels and carving, for view from afar


# ---- Stones -----------------------------------------------------------------
def inset(poly, by):
    """Move each side of a convex outline inwards by its own amount."""
    n, lines = len(poly), []
    for i in range(n):
        (x0, y0), (x1, y1) = poly[i], poly[(i + 1) % n]
        d = hypot(x1 - x0, y1 - y0)
        nx, ny = -(y1 - y0) / d, (x1 - x0) / d
        lines.append((nx, ny, nx * x0 + ny * y0 + by[i]))
    out = []
    for i in range(n):
        (a, b, c), (d, e, f) = lines[i - 1], lines[i]
        k = a * e - b * d
        out.append(poly[i] if abs(k) < 1e-9 else ((c * e - b * f) / k, (a * f - c * d) / k))
    return out


def cushion(m, poly, lift, bevel, to3, open_sides=(), rng=None, slot="stone", steps=2, keep=False):
    """A stone that swells out of a flat joint. Sides in `open_sides` go on in the next piece, so they stay exact."""
    n = len(poly)
    rng = rng or random.Random(1)
    ends = min(bevel, .3 * min(abs(poly[1][0] - poly[0][0]), abs(poly[2][0] - poly[-1][0]) if n == 4 else 9)) if to3 is not flat and n == 4 else bevel
    def ring(k, h, wobble):
        pts, out = inset(poly, [0 if i in open_sides else (ends if i % 2 else bevel) * k for i in range(n)]), []
        for i, (u, v) in enumerate(pts):
            free = i not in open_sides and (i - 1) % n not in open_sides
            if free and wobble: u, v = u + rng.uniform(-wobble, wobble), v + rng.uniform(-wobble, wobble)
            out.append((u, v, h + (rng.uniform(-.018, .012) if free and wobble else 0)))
        return out
    rings = [[(u, v, 0.0) for u, v in poly]]
    if steps > 1 and not DETAIL: rings.append(ring(.32, lift * .68, 0))
    top = ring(1, lift, bevel * .22)
    if keep or open_sides or (DETAIL < 2 and steps > DETAIL): rings.append(top)
    else: rings = [[(u, v, lift if to3 is flat else 0) for u, v in poly]]
    ids = [[m.point(to3(*p)) for p in r] for r in rings]
    for a, b in zip(ids, ids[1:]):
        for i in range(n):
            if i in open_sides: continue
            j = (i + 1) % n
            m.face((a[i], a[j], b[j], b[i]), slot)
    m.face(tuple(ids[-1]), slot)
    return m


def stone(m, corners, bevel=.05, skip="", rng=None, slot="stone", wear=.0, plain="", seal=""):
    """A cut stone from 8 corners, ordered by x, then y, then z (0 or 1 each). Hidden sides in `skip` ("x-", "z+" ...)
    get no face and no bevel towards them, those in `plain` only lose the bevel. A side in
    `seal` stays open to its neighbor on the grid and is closed a little further in."""
    if rng and wear: corners = [add(p, tuple(rng.uniform(-wear, wear) for _ in range(3))) for p in corners]
    def sides(text): return {("xyz".index(s[0]), 1 if s[1] == "+" else 0) for s in text.split()}
    hidden = sides(skip + " " + seal); gone = hidden | sides(plain)
    if DETAIL: gone = {(k, side) for k in range(3) for side in (0, 1)}
    def at(bits): return corners[bits[0] * 4 + bits[1] * 2 + bits[2]]
    def place(bits, axis):  # the corner of the face across `axis`
        p = q = at(bits)
        for k in range(3):
            if k == axis or (k, bits[k]) in gone: continue
            other = list(bits); other[k] ^= 1
            e = sub(at(other), p)
            q = add(q, mul(unit(e), min(bevel, length(e) * .45)))
        return m.point(q)
    all_bits = [(a, b, c) for a in (0, 1) for b in (0, 1) for c in (0, 1)]
    ids = {(b, k): place(b, k) for b in all_bits for k in range(3)}
    def turned(loop, out):
        n = (0, 0, 0)
        for a, b in zip(loop[1:], loop[2:]): n = add(n, cross(sub(m.points[a], m.points[loop[0]]), sub(m.points[b], m.points[loop[0]])))
        return loop if dot(n, out) > 0 else loop[::-1]
    middle = mul(tuple(map(sum, zip(*corners))), 1 / 8)
    def face(loop, bits_list):
        c = mul(tuple(map(sum, zip(*(m.points[i] for i in loop)))), 1 / len(loop))
        m.face(turned(tuple(loop), sub(c, middle)), slot)
    for k in range(3):
        i, j = [q for q in range(3) if q != k]
        for side in (0, 1):
            if (k, side) in hidden: continue
            loop = []
            for a, b in ((0, 0), (1, 0), (1, 1), (0, 1)):
                bits = [0, 0, 0]; bits[k], bits[i], bits[j] = side, a, b
                loop.append(ids[tuple(bits), k])
            face(loop, None)
    for k, side in sides(seal):
        edge = [m.points[ids[b, j]] for b in all_bits if b[k] == side for j in range(3) if j != k]
        i, j = [q for q in range(3) if q != k]
        c = mul(tuple(map(sum, zip(*edge))), 1 / len(edge))
        edge = sorted(set(edge), key=lambda p: atan2(p[j] - c[j], p[i] - c[i]))
        loop = []
        for p in edge: q = list(p); q[k] += -SINK if side else SINK; loop.append(m.point(q))
        out = [0, 0, 0]; out[k] = 1 if side else -1
        m.face(turned(tuple(loop), out), slot)
    for k in range(3):  # bevels along axis k
        i, j = [q for q in range(3) if q != k]
        for a in (0, 1):
            for b in (0, 1):
                if (i, a) in gone or (j, b) in gone: continue
                p, q = [0, 0, 0], [0, 0, 0]
                p[i] = q[i] = a; p[j] = q[j] = b; q[k] = 1
                p, q = tuple(p), tuple(q)
                face([ids[p, i], ids[q, i], ids[q, j], ids[p, j]], None)
    for b in all_bits:
        if not any((k, b[k]) in gone for k in range(3)): face([ids[b, 0], ids[b, 1], ids[b, 2]], None)
    return m


def brick(x0, x1, y0, y1, z0, z1): return [(x, y, z) for x in (x0, x1) for y in (y0, y1) for z in (z0, z1)]


def shard(m, height, radius, at=(0, 0, 0), tilt=(0, 0, 0), sides=6, seed=1, slot="crystal"):
    """One crystal: it widens towards its shoulder and ends in a slanted point."""
    rng = random.Random(seed)
    part, spin = Mesh(), rng.uniform(0, tau)
    lean, tip = rng.uniform(0, tau), rng.uniform(.10, .34) * radius
    def ring(r, y, slant): return [part.point((r * cos(a), y + slant * r * cos(a - lean), r * sin(a))) for a in (spin - tau * (i + (.18 if i % 2 else 0)) / sides for i in range(sides))]
    a, b = ring(radius * .74, 0, 0), ring(radius, height * rng.uniform(.62, .72), .55)
    top = part.point((tip * cos(lean), height, tip * sin(lean)))
    for i in range(sides):
        j = (i + 1) % sides
        part.face((a[i], a[j], b[j], b[i]), slot); part.face((b[i], b[j], top), slot)
    m.join(part, at, tilt)
    return m


def mark(m, to3, size=.42, lift=.05, slot="gold", bar=True, sides=(-1, 1)):
    """The sign of the kit: a crown of three shards on a bar. `to3(u, v, w)` lays it on a surface.
    With one side only it is cut at u = 0, so that two pieces together complete it."""
    def kite(foot, angle, long, wide):
        c, s = cos(angle), sin(angle)
        def p(along, across, w): return m.point(to3(foot[0] + s * along + c * across, foot[1] + c * along - s * across, w))
        if DETAIL:  # flat, and lifted off the wall
            f = [p(0, 0, lift * .6), p(long * .70, wide, lift * .6), p(long, 0, lift * .6), p(long * .70, -wide, lift * .6)]
            half = [f[0], f[1], f[2]] if sides[0] > 0 else [f[0], f[2], f[3]]
            m.face(tuple(f if len(sides) == 2 or foot[0] else half), slot)
            return
        q = [p(0, 0, 0), p(long * .70, wide, 0), p(long, 0, 0), p(long * .70, -wide, 0)]
        t = p(long * .66, 0, lift)
        for i in range(4):
            if len(sides) == 2 or foot[0] or (i in (0, 1)) == (sides[0] > 0): m.face((q[i], q[(i + 1) % 4], t), slot)
    kite((0, size * .17), 0, size * .83, size * .17)
    for k in sides if DETAIL < 2 else (): kite((k * size * .27, size * .17), k * .30, size * .56, size * .13)
    if bar and DETAIL:
        for k in sides if DETAIL < 2 else (): m.face(tuple(m.point(to3(*p)) for p in ((0, 0, lift * .6), (k * size * .50, size * .04, lift * .6), (k * size * .62, size * .10, lift * .6), (0, size * .10, lift * .6)))[::k], slot)
    elif bar:  # the ground they grow from
        for k in sides:
            q = [m.point(to3(*p)) for p in ((0, 0, 0), (k * size * .50, size * .04, 0), (k * size * .62, size * .10, 0), (0, size * .13, 0), (0, size * .07, lift * .7), (k * size * .52, size * .08, lift * .7))]
            for f in ((0, 1, 5, 4), (4, 5, 2, 3), (1, 2, 5)): m.face(tuple(q[i] for i in f)[::k], slot)
    return m


# ---- Walls ------------------------------------------------------------------
def rim():
    """The outline in which every wall piece ends, as (out, up), from the foot to the top."""
    line = [(0.0, COURSES[0])]
    for k, (y0, y1) in enumerate(zip(COURSES, COURSES[1:])):
        if k in THROUGH:
            h, b = THROUGH[k], BEVEL[k]
            line += [(h, y0 + b), (h, y1 - b)] if DETAIL else [(h * .68, y0 + b * .32), (h, y0 + b), (h, y1 - b), (h * .68, y1 - b * .32)]
        line.append((0.0, y1))
    return line


def split(a, b, rng, most=1.15):
    """Joints between a and b: pieces of uneven length."""
    n = max(1, round((b - a) / rng.uniform(.78, 1.0)))
    while (b - a) / n > most: n += 1
    cuts = [a + (b - a) * (i + (rng.uniform(-.26, .26) if 0 < i < n else 0)) / n for i in range(n + 1)]
    return cuts


def courses(m, u0, u1, to3, rng, ends=(True, True), hole=None, frieze=True, top=6, bare=0.0):
    """The room side of a wall from u0 to u1. `ends` says which ends are joints of the grid. `hole(v)` is half the
    width of an opening around u = 0 at height v, measured under the middle of its frame."""
    for k in range(top):
        y0, y1, h, b = COURSES[k], COURSES[k + 1], LIFT[k], BEVEL[k]
        spans = [((u0, u0), (u1, u1))]
        if hole and hole(y0) > 0: spans = [((u0, u0), (-hole(y0), -hole(y1))), ((hole(y0), hole(y1)), (u1, u1))]
        for (l0, l1), (r0, r1) in spans:
            left, right = min(l0, l1) if l0 == l1 else max(l0, l1), max(r0, r1) if r0 == r1 else min(r0, r1)
            if k == 4 and frieze:
                cuts = [left] + [c for c in (u0 + i for i in range(1, round(u1 - u0))) if left + .25 < c < right - .25] + [right]
            else: cuts = split(left, right, rng)
            for i, (a, c) in enumerate(zip(cuts, cuts[1:])):
                a0, a1 = (l0, l1) if i == 0 else (a, a)
                c0, c1 = (r0, r1) if i == len(cuts) - 2 else (c, c)
                sides = set()
                if k in THROUGH:
                    if a0 == u0 and ends[0]: sides.add(3)
                    if c0 == u1 and ends[1]: sides.add(1)
                poly = [(a0, y0), (c0, y0), (c1, y1), (a1, y1)]
                if a1 >= c1 - 1e-6: poly = [(a0, y0), (c0, y0), (c1, y1)]
                lift = THROUGH[k] if k in THROUGH else h + (rng.uniform(-.03, .05) if k in (1, 3) else 0)
                cushion(m, poly, lift, b, to3, sides, rng, "carving" if k in (0, 5) else "stone", keep=k in THROUGH)
                if k == 4 and frieze and abs(c - a - 1) < .02 and abs(a + c) / 2 > bare:
                    mid = (a + c) / 2
                    mark(m, lambda u, v, w: to3(mid + u, y0 + .11 + v, h + w - .012), .42, .10)


def back(m, u0, u1, to3, rng, hole=None, rows=(-JOINT, 1.35, 2.90, 4.0)):
    """The plain rear side, with fewer and larger stones."""
    for k, (y0, y1) in enumerate(zip(rows, rows[1:])):
        spans = [((u0, u0), (u1, u1))]
        if hole and hole(y0) > 0: spans = [((u0, u0), (-hole(y0), -hole(y1))), ((hole(y0), hole(y1)), (u1, u1))]
        for (l0, l1), (r0, r1) in spans:
            wide = r0 - l0 > 1.3
            mid = lerp(l0, r0, .5 + (.12 if k % 2 else -.1))
            parts = [((l0, l1), (mid, mid)), ((mid, mid), (r0, r1))] if wide else [((l0, l1), (r0, r1))]
            for (a0, a1), (c0, c1) in parts:
                poly = [(a0, y0), (c0, y0), (c1, y1), (a1, y1)]
                if a1 >= c1 - 1e-6: poly = poly[:3]
                cushion(m, poly, .05, .07, to3, (), rng, "stone", steps=1)


def cap(m, to3, u, side, height=4.0):
    """Closes the end of a wall a little behind the joint, so that two pieces never share a face."""
    line = [(w, v) for w, v in rim()] + [(-THICK, height), (-THICK, COURSES[0])]
    ids = [m.point(to3(u - side * SINK, v, w)) for w, v in line]
    m.face(tuple(ids if side < 0 else ids[::-1]), "stone")


def lid(m, points): m.face(tuple(m.point(p) for p in points), "stone")


def front(u, v, w): return u, v, w
def rear(u, v, w): return -u, v, -THICK - w


def wall(seed=3):
    m, rng = Mesh(), random.Random(seed)
    courses(m, -1, 1, front, rng)
    back(m, -1, 1, rear, rng)
    for side in (-1, 1): cap(m, front, side, side)
    lid(m, ((-1, 4, 0), (1, 4, 0), (1, 4, -THICK), (-1, 4, -THICK)))
    return m


class Arch:
    """A pointed opening. `half` is half its width, `crown` the height of the middle of its frame, `radius` that
    of each side, `ring` the depth of the stones around it."""
    def __init__(self, half, crown, radius, ring, foot=0.0):
        self.half, self.radius, self.ring, self.foot = half, radius, ring, foot
        self.spring = crown - sqrt((radius + ring / 2) ** 2 - (radius - half) ** 2)

    def crown(self, out=0.0): return self.spring + sqrt((self.radius + out) ** 2 - (self.radius - self.half) ** 2)

    def width(self, v, out=0.0):
        if v < self.foot - 1e-9: return 0.0
        if v <= self.spring: return self.half + out
        d = (self.radius + out) ** 2 - (v - self.spring) ** 2
        return max(0.0, self.half - self.radius + sqrt(d)) if d > 0 else 0.0

    def hole(self, v):
        w = self.width(v, self.ring * .5)
        return w if w > .02 and v < self.crown(self.ring * .5) - .01 else 0.0

    def frame(self, m, rng, jambs, stones, z0, z1, key=.16, key_top=None, bevel=.05, limit=9.0):
        """Upright stones and a ring of wedges that go through the whole wall."""
        for side in (-1, 1):
            cuts = [self.foot + (self.spring - self.foot) * i / jambs for i in range(jambs + 1)]
            for i, (a, b) in enumerate(zip(cuts, cuts[1:])):
                deep = min(self.ring + (.10 if i % 2 == 0 else -.05), limit - self.half)
                x = sorted((side * self.half, side * (self.half + deep)))
                stone(m, brick(*x, a, b, z0, z1), bevel, "y-" if i == 0 else "", rng, "carving", 0, "z-")
            last = [acos((self.radius - self.half + key * k) / (self.radius + o)) for o, k in ((0, .75), (self.ring, 1.15))]
            for i in range(stones):
                out = self.ring * (1.0 + (.10 if i % 2 else -.02))
                pts = []
                for o in (0, out):
                    for q in (i, i + 1):
                        a = last[0 if o == 0 else 1] * q / stones
                        r = self.radius + o
                        pts.append((side * (self.half - self.radius + r * cos(a)), self.spring + r * sin(a)))
                stone(m, [(x, y, z) for x, y in (pts[0], pts[1], pts[2], pts[3]) for z in (z0, z1)], bevel, "", rng, "carving", 0, "z-")
        y0, y1 = self.spring + self.radius * sin(acos((self.radius - self.half + key * .75) / self.radius)) - .05, key_top or self.crown(self.ring) + .08
        stone(m, [(x, y, z) for x, y in ((-key * .8, y0), (-key * 1.5, y1), (key * .8, y0), (key * 1.5, y1)) for z in (z0 - .04, z1 + .07)], bevel, "", rng, "carving", 0, "z-")
        return y0, y1


def wall_with(arch, seed, half=1.0, stones=3, jambs=2, key=.18, key_top=None, sign=.36):
    m, rng = Mesh(), random.Random(seed)
    courses(m, -half, half, front, rng, hole=arch.hole)
    back(m, -half, half, rear, rng, hole=arch.hole, rows=COURSES)
    for side in (-1, 1): cap(m, front, side * half, side)
    lid(m, ((-half, 4, 0), (half, 4, 0), (half, 4, -THICK), (-half, 4, -THICK)))
    y0, y1 = arch.frame(m, rng, jambs, stones, -THICK - .10, .25, key, key_top, .07, half - .06)
    if sign: mark(m, lambda u, v, w: (u, (y0 + y1) / 2 - sign * .42 + v, .32 - .005 + w), sign, .07)
    return m


WINDOW = Arch(.46, COURSES[4], 1.05, .30, foot=1.35)
DOOR = Arch(.68, COURSES[4], 1.50, .30, foot=-JOINT)
GATE = Arch(1.30, COURSES[5], 2.45, .42, foot=-JOINT)


def window_wall():
    m = wall_with(WINDOW, 11, jambs=1, stones=3)
    rng = random.Random(4)
    stone(m, brick(-.90, .90, 1.16, 1.42, -THICK - .15, .36), .07, "", rng, "carving", 0, "z-")
    for x in (-.22, 0, .22): bar(m, (x, 1.38, -.24), (x, WINDOW.crown() + .03 - abs(x) * .75, -.24), .04)
    for y in (1.80,): bar(m, (-.47, y, -.24), (.47, y, -.24), .032)
    return m


def bar(m, a, b, r, slot="iron", sides=4, end=None):
    """A plain rod with flat sides and closed ends."""
    d = unit(sub(b, a)); u, v = frame(d)
    rows = [[m.point(add(p, add(mul(u, q * cos(tau * (i + .5) / sides)), mul(v, q * sin(tau * (i + .5) / sides))))) for i in range(sides)] for p, q in ((a, r), (b, end or r))]
    for i in range(sides): m.face((rows[0][i], rows[0][(i + 1) % sides], rows[1][(i + 1) % sides], rows[1][i]), slot)
    m.face(tuple(rows[0][::-1]), slot); m.face(tuple(rows[1]), slot)


def door_frame(): return wall_with(DOOR, 21, jambs=2, stones=3)
def archway(): return wall_with(GATE, 31, half=2.0, stones=4, jambs=2, key=.27, key_top=3.96, sign=.50)


def door_leaf():
    """The door itself. Its origin is the hinge at the foot, on the left side."""
    m, rng, w = Mesh(), random.Random(6), DOOR.half
    cuts = [-w + .02 + (2 * w - .04) * i / 5 for i in range(6)]
    for a, b in zip(cuts, cuts[1:]):
        top = lambda x: DOOR.spring + sqrt(max(0, (DOOR.radius - .02) ** 2 - (DOOR.radius - w + abs(x)) ** 2)) - .01
        ya, yb = top(a + .02), top(b - .02)
        stone(m, [(x, y, z) for x, t in ((a, ya), (b, yb)) for y in (.02, t) for z in (-.30, -.18)], .022, "", rng, "wood")
    for y in (.42, 1.55):
        stone(m, brick(-w + .03, w - .16, y, y + .15, -.33, -.13), .03, "", rng, "iron")
        for x in (-.42, -.1, .24): stone(m, brick(x - .04, x + .04, y + .035, y + .115, -.14, -.09), .02, "z-", rng, "iron")
    ring = [(.40 + .10 * cos(tau * i / 8), 1.10 + .10 * sin(tau * i / 8), -.12) for i in range(8)]
    m.join(tube(ring, .022, 4, "iron", True).set("iron", False))
    stone(m, brick(.34, .46, 1.15, 1.27, -.19, -.09), .025, "", rng, "iron")
    mark(m, lambda u, v, d: (u, 1.80 + v, -.175 + d), .46, .05)
    return m.bend(lambda x, y, z: (x + w - .02, y, z + .24))


HINGE = (-DOOR.half + .02, 0, -.24)


def broken_wall():
    """Whole at both ends, burst open between them."""
    m, rng = Mesh(), random.Random(8)
    gap = {0: None, 1: (-.34, .30), 2: (-.46, .58), 3: (-.62, .44), 4: (-.50, .70), 5: (-.72, .62)}
    for k in range(6):
        y0, y1 = COURSES[k], COURSES[k + 1]
        spans = [(-1, 1)] if gap[k] is None else [(-1, gap[k][0]), (gap[k][1], 1)]
        for a, b in spans:
            cuts = split(a, b, rng) if b - a > .9 else [a, b]
            for i, (p, q) in enumerate(zip(cuts, cuts[1:])):
                sides = ({3} if p == -1 and k in THROUGH else set()) | ({1} if q == 1 and k in THROUGH else set())
                lift = THROUGH.get(k, LIFT[k])
                cushion(m, [(p, y0), (q, y0), (q, y1), (p, y1)], lift, BEVEL[k], front, sides, rng, "carving" if k in (0, 5) else "stone")
                cushion(m, [(-q, y0), (-p, y0), (-p, y1), (-q, y1)], .05, .06, rear, (), rng, "stone", steps=1)
        if gap[k]:  # rough ends of the stones that face the gap, and the tops that lie open
            for side, x in zip((1, -1), gap[k]):
                bulge = rng.uniform(.08, .16)
                q = [(x, y0, 0), (x, y0, -THICK), (x, y1, -THICK), (x, y1, 0)]
                c = (x + side * bulge, (y0 + y1) / 2 + rng.uniform(-.1, .1), -THICK / 2 + rng.uniform(-.1, .1))
                ids, t = [m.point(p) for p in q], m.point(c)
                for i in range(4): m.face((ids[i], ids[(i + 1) % 4], t)[::side], "stone")
        above = gap.get(k + 1)
        for side in (0, 1):
            here = (gap[k][side] if gap[k] else 0)
            over = above[side] if above else (-1, 1)[side]
            lo, hi = sorted((here, over))
            open_top = (over < here) if side == 0 else (over > here)
            if hi - lo < 1e-6: continue
            ids = [m.point(p) for p in ((lo, y1, 0), (hi, y1, 0), (hi, y1, -THICK), (lo, y1, -THICK))]
            m.face(tuple(ids if open_top else ids[::-1]), "stone")
    for side in (-1, 1): cap(m, front, side, side)
    for i, (x, y, z, h, r, t) in enumerate(((.02, .42, -.22, 2.75, .35, (5, 0, 4)), (-.16, .48, -.08, 1.75, .25, (17, 0, 23)), (.22, .48, -.14, 2.0, .26, (12, 0, -19)), (.10, .50, .02, 1.15, .19, (40, 0, -8)), (-.04, .50, -.44, 1.35, .20, (-30, 0, 6)))):
        shard(m, h, r, (x, y, z), t, 6, 40 + i)
    return m


def inner_corner():
    """Two walls that meet around a corner of the room. The origin is that corner, the walls run along +X and +Z."""
    m, rng = Mesh(), random.Random(12)
    def side_x(u, v, w): return u, v, w
    def side_z(u, v, w): return w, v, -u
    courses(m, 0, 2, side_x, rng, (False, True), bare=.6); courses(m, -2, 0, side_z, rng, (True, False), bare=.6)
    back(m, -2, .5, lambda u, v, w: (-u, v, -THICK - w), rng); back(m, -.5, 2, lambda u, v, w: (-THICK - w, v, u), rng)
    cap(m, side_x, 2, 1); cap(m, side_z, -2, -1)
    lid(m, ((-.5, 4, -.5), (0, 4, 0), (2, 4, 0), (2, 4, -.5))); lid(m, ((-.5, 4, -.5), (-.5, 4, 2), (0, 4, 2), (0, 4, 0)))
    # A slender pier covers the seam and carries a corbel.
    for y0, y1, w in ((-JOINT, .66, .50), (.66, 1.75, .36), (1.75, 2.84, .35), (2.84, 3.42, .48), (3.42, 4.012, .62)):
        stone(m, [(-.02, y0, -.02), (-.02, y0, w), (-.02, y1, -.02), (-.02, y1, w), (w, y0, -.02), (w * .80, y0, w * .80), (w, y1, -.02), (w * .80, y1, w * .80)], .035, "x- z-" + (" y-" if y0 < 0 else ""), rng, "carving")
    return m


def outer_corner():
    """Two walls around a corner that stands into the room. The walls run along +X and +Z, the room lies outside."""
    m, rng = Mesh(), random.Random(14)
    def side_x(u, v, w): return -u, v, -w
    def side_z(u, v, w): return -w, v, u
    courses(m, -2, 0, side_x, rng, (True, False), bare=.6); courses(m, 0, 2, side_z, rng, (False, True), bare=.6)
    back(m, .5, 2, lambda u, v, w: (u, v, THICK + w), rng); back(m, -2, -.5, lambda u, v, w: (THICK + w, v, -u), rng)
    cap(m, side_x, -2, -1); cap(m, side_z, 2, 1)
    lid(m, ((0, 4, 0), (.5, 4, .5), (2, 4, .5), (2, 4, 0))); lid(m, ((0, 4, 0), (0, 4, 2), (.5, 4, 2), (.5, 4, .5)))
    for k, (y0, y1) in enumerate(zip(COURSES, COURSES[1:])):
        a, b = (.72, .42) if k % 2 else (.42, .72)
        p = .34 if k in (0, 5) else .20
        y1 += .012 if k == 5 else 0  # never in one plane with the top of the wall
        stone(m, brick(-p, a, y0, y1, -p, b), .085, "x+ z+" + (" y-" if k == 0 else ""), rng, "carving", 0)
    return m


# ---- Floors -----------------------------------------------------------------
def flat(u, v, w): return u, w - JOINT, -v


def skirt(m, deep=.24):
    """A short edge below the joint, set back so that neighbors never share a face."""
    a = 1 - .03
    top = [m.point((x, -JOINT, z)) for x, z in ((-1, 1), (1, 1), (1, -1), (-1, -1))]
    mid = [m.point((x * a, -JOINT - .01, z * a)) for x, z in ((-1, 1), (1, 1), (1, -1), (-1, -1))]
    low = [m.point((x * a, -deep, z * a)) for x, z in ((-1, 1), (1, 1), (1, -1), (-1, -1))]
    for i in range(4):
        j = (i + 1) % 4
        m.face((mid[i], mid[j], top[j], top[i]), "stone"); m.face((low[i], low[j], mid[j], mid[i]), "stone")
    m.face(tuple(low[::-1]), "stone")


def slab(m, poly, rng, lift=JOINT, slot="floor", b=.045, steps=2): cushion(m, list(poly), lift, b, flat, (), rng, slot, steps)


def floor_flags():
    m, rng = Mesh(), random.Random(2)
    def cells():
        yield from (((-1, -1), (-.2, -1), (-.2, -.34), (-1, -.34)), ((-.2, -1), (1, -1), (1, -.34), (-.2, -.34)), ((-1, -.34), (-.48, -.34), (-.48, .36), (-1, .36)),
                    ((-.48, -.34), (.46, -.34), (.46, .36), (-.48, .36)), ((.46, -.34), (1, -.34), (1, .36), (.46, .36)), ((-1, .36), (.08, .36), (.08, 1), (-1, 1)), ((.08, .36), (1, .36), (1, 1), (.08, 1)))
    for c in cells(): slab(m, c, rng)
    skirt(m)
    return m


def floor_seal():
    """A round seal: eight wedges around a star of the kit's sign."""
    m, rng = Mesh(), random.Random(5)
    n, r0, r1 = 8, .30, .80
    p = lambda r, i: (r * cos(tau * i / n + pi / 8), r * sin(tau * i / n + pi / 8))
    slab(m, [p(r0, i) for i in range(n)], rng, JOINT + .015, "carving")
    for i in range(n): slab(m, (p(r0, i), p(r1, i), p(r1, i + 1), p(r0, i + 1)), rng, JOINT)
    for q in range(4):  # the rest of the square: four straight borders and four corners
        t = q * pi / 2
        turn = lambda a: (round(a[0] * cos(t) - a[1] * sin(t), 9), round(a[0] * sin(t) + a[1] * cos(t), 9))
        a, b = p(r1, 0), p(r1, -1)
        slab(m, [turn(c) for c in (b, (1, b[1]), (1, a[1]), a)], rng)
        d = p(r1, 1)
        slab(m, [turn(c) for c in (a, (1, a[1]), (1, 1), (d[0], 1), d)], rng)
        mark(m, lambda u, v, w: flat(*turn((v + .37, -u)), w + JOINT - .006), .36, .022, bar=False)
    skirt(m)
    return m


def floor_cracked():
    """Slabs heaved up by crystals that grow from below."""
    m, rng = Mesh(), random.Random(9)
    cells = (((-1, -1), (.10, -1), (-.02, -.40), (-1, -.30)), ((.10, -1), (1, -1), (1, -.20), (.34, -.30), (-.02, -.40)), ((-1, -.30), (-.02, -.40), (-.22, .12), (-1, .34)),
             ((.34, -.30), (1, -.20), (1, .50), (.42, .36)), ((-1, .34), (-.22, .12), (-.02, .50), (-.16, 1), (-1, 1)), ((-.02, .50), (.42, .36), (1, .50), (1, 1), (-.16, 1)))
    for i, c in enumerate(cells): slab(m, c, rng, JOINT + (0, .03, .015, .035, .02, .0)[i], b=.055)
    hollow = ((-.02, -.40), (.34, -.30), (.42, .36), (-.02, .50), (-.22, .12))
    ids = [m.point(flat(*p, 0)) for p in hollow]; low = m.point((.10, -.22, -.05))
    for i in range(5): m.face((ids[i], ids[(i + 1) % 5], low), "stone")
    for i, (x, z, h, r, t) in enumerate(((.10, -.06, .62, .115, (6, 0, -5)), (-.04, .06, .40, .085, (16, 0, 24)), (.24, .06, .36, .08, (20, 0, -26)), (.14, -.24, .30, .07, (-26, 0, -8)))): shard(m, h, r, (x, -.18, z), t, 6, 60 + i)
    skirt(m)
    return m


def ledge():
    """The side of a raised floor or of a drop: 2 m wide, 1 m high, its top level with the floor at Y = 0."""
    m, rng = Mesh(), random.Random(16)
    for k, (y0, y1, h, cuts) in enumerate(((-1, -.52, .05, (-1, -.35, .42, 1)), (-.52, -.27, .03, (-1, -.62, .1, .6, 1)), (-.27, -JOINT, .13, (-1, -.12, 1)))):
        for a, b in zip(cuts, cuts[1:]): cushion(m, [(a, y0), (b, y0), (b, y1), (a, y1)], h + (rng.uniform(0, .02) if k < 2 else 0), .045, front, (), rng, "carving" if k == 2 else "stone")
    for x in (-1, 1):
        ids = [m.point((x * (1 - SINK), y, z)) for y, z in ((-1, 0), (-1, -.3), (-JOINT - .01, -.3), (-JOINT - .01, 0))]
        m.face(tuple(ids if x > 0 else ids[::-1]), "stone")
    return m


# ---- Ways up and across -----------------------------------------------------
def stairs():
    """Five steps, 1 m up over 2 m. They climb towards -Z and end level with a floor 1 m higher."""
    m, rng = Mesh(), random.Random(18)
    n, rise, run = 5, .2, .4
    for i in range(n):
        y, z = rise * i, 1 - run * i
        cuts = (-1, -.28, .40, 1) if i % 2 else (-1, .12, 1)
        for a, b in zip(cuts, cuts[1:]):
            # One stone gives the riser and the tread. Its joint lies on the grid at both ends.
            low = y - JOINT
            nose, e = .045, .035
            p = [m.point(q) for q in ((a, low, z), (b, low, z), (b - e, y + .03, z + nose * .8), (a + e, y + .03, z + nose * .8), (b - e, y + rise - .035, z + nose), (a + e, y + rise - .035, z + nose),
                                      (b - e, y + rise, z + nose - .035), (a + e, y + rise, z + nose - .035), (b - e, y + rise, z - run + .01), (a + e, y + rise, z - run + .01),
                                      (b, y + rise - JOINT, z - run), (a, y + rise - JOINT, z - run), (b, y + rise - JOINT, z), (a, y + rise - JOINT, z))]
            if DETAIL:  # riser and tread, at first with the edge between them
                q = [m.point(c) for c in ((a, low, z + nose), (b, low, z + nose), (b, y + rise - .035, z + nose), (a, y + rise - .035, z + nose), (b, y + rise, z + nose - .035), (a, y + rise, z + nose - .035), (b, y + rise, z - run), (a, y + rise, z - run))]
                for f in ((0, 1, 2, 3), (3, 2, 4, 5), (5, 4, 6, 7)) if DETAIL < 2 else ((0, 1, 4, 5), (5, 4, 6, 7)): m.face(tuple(q[k] for k in f), "floor" if f[0] == 5 else "carving")
                continue
            for f in ((0, 1, 2, 3), (3, 2, 4, 5), (5, 4, 6, 7), (7, 6, 8, 9), (9, 8, 10, 11), (1, 12, 4, 2), (12, 10, 8, 6), (12, 6, 4), (13, 0, 3, 5), (11, 13, 7, 9), (13, 5, 7)): m.face(tuple(p[k] for k in f), "floor" if f == (7, 6, 8, 9) else "carving")
        for x in (-1, 1):  # the closed side below, a little behind the joint
            s = x * (1 - SINK)
            ids = [m.point((s, *q)) for q in ((0, z), (0, z - run), (y + rise - JOINT, z - run), (y + rise - JOINT, z))]
            m.face(tuple(ids if x > 0 else ids[::-1]), "stone")
    ids = [m.point(p) for p in ((1 - SINK, 0, -1 + .01), (-1 + SINK, 0, -1 + .01), (-1 + SINK, 1 - JOINT, -1 + .01), (1 - SINK, 1 - JOINT, -1 + .01))]
    m.face(tuple(ids), "stone")
    return m


def bridge():
    """A deck of 2 by 2 m on a flat arch, open below. Pieces join along Z."""
    m, rng = Mesh(), random.Random(20)
    cuts = (-1, -.52, 0, .46, 1)
    for i, (a, b) in enumerate(zip(cuts, cuts[1:])):
        mid = (.18, -.24, .3, -.1)[i]
        for p, q in ((-1, mid), (mid, 1)): slab(m, ((p, a), (q, a), (q, b), (p, b)), rng)
    radius, low, n = 1.35, -.86, 7
    drop = lambda z: -.34 - (radius - sqrt(radius ** 2 - z * z)) * 1.2
    for side in (-1, 1):
        for i in range(n):  # wedges of the arch, which carry the edge stones
            z0, z1 = -1 + 2 * i / n, -1 + 2 * (i + 1) / n
            x = sorted((side * .62, side * .98))
            stone(m, [(a, -.06 if y else drop((z0, z1)[q]), (z0, z1)[q]) for a in x for y in (0, 1) for q in (0, 1)], .045, f"x{'-' if side > 0 else '+'}" + (" z-" if i == 0 else "") + (" z+" if i == n - 1 else ""), rng, "carving", 0, "y+")
        for i in range(3):
            z0, z1 = -1 + 2 * i / 3, -1 + 2 * (i + 1) / 3
            x = sorted((side * .74, side * 1.0))
            stone(m, brick(*x, -.17, .20, z0, z1), .06, "", rng, "carving", seal=("z-" if i == 0 else "") + ("z+" if i == 2 else ""))
    for end in (-1, 1):
        z, low = end * .98, drop(.98)
        ids = [m.point(p) for p in ((-.97, low, z), (.97, low, z), (.97, -JOINT - .01, z), (-.97, -JOINT - .01, z))]
        m.face(tuple(ids[::end]), "stone")
    rows = [[(x, drop(-1 + 2 * i / n), -1 + 2 * i / n) for x in (-.62, .62)] for i in range(n + 1)]
    ids = m.grid(rows, False, "stone", False, flip=False)
    return m


def railing():
    """Shards of stone between two rails. Half a post stands at each end, so two pieces make a whole one."""
    m, rng = Mesh(), random.Random(22)
    for side in (-1, 1):
        x = sorted((side * 1.0, side * .82)); o = "x+" if side > 0 else "x-"
        stone(m, brick(*x, 0, .21, -.19, .19), .04, "y-", rng, "carving", seal=o)
        x = sorted((side * 1.0, side * .87))
        stone(m, brick(*x, .21, .97, -.135, .135), .03, "y- y+", rng, "carving", seal=o)
        x = sorted((side * 1.0, side * .80))
        stone(m, brick(*x, .97, 1.14, -.20, .20), .05, "", rng, "carving", seal=o)
        q = [m.point(p) for p in ((side, 1.13, -.13), (side, 1.13, .13), (side * .87, 1.13, .13), (side * .87, 1.13, -.13), (side, 1.34, 0))]
        for f in ((1, 2, 4), (2, 3, 4), (3, 0, 4)): m.face(tuple(q[i] for i in f)[::-side], "carving")
    stone(m, brick(-.88, .88, 0, .16, -.13, .13), .035, "x- x+ y-", rng, "carving")
    stone(m, brick(-.88, .88, .80, .97, -.115, .115), .04, "x- x+", rng, "carving")
    for i in range(5):
        c, half = -.62 + .31 * i, .10
        p = [m.point(q) for q in ((c, .14, 0), (c + half, .52, 0), (c, .83, 0), (c - half, .52, 0), (c, .50, .085), (c, .50, -.085))]
        if DETAIL > 1: m.face((p[0], p[1], p[2], p[3]), "carving"); m.face((p[3], p[2], p[1], p[0]), "carving"); continue
        for k in range(4): m.face((p[k], p[(k + 1) % 4], p[4]), "carving"); m.face((p[(k + 1) % 4], p[k], p[5]), "carving")
    return m


def ring8(r, y, square=0.0):
    """Eight corners between a circle and a square with cut corners."""
    c = r * lerp(.4142, .62, square)
    return [(r, y, -c), (r, y, c), (c, y, r), (-c, y, r), (-r, y, c), (-r, y, -c), (-c, y, -r), (c, y, -r)]


def stack(m, levels, slot="carving", closed=True):
    """Rings of equal length on top of each other. Neighboring rings share their points."""
    rows = [[m.point(p) for p in r] for r in levels]
    n = len(rows[0])
    for a, b in zip(rows, rows[1:]):
        for i in range(n): m.face((a[(i + 1) % n], a[i], b[i], b[(i + 1) % n]), slot)
    if closed: m.face(tuple(rows[-1][::-1]), slot)
    return rows


def stout(m): return m.bend(lambda x, y, z: (x * 1.16, y, z * 1.16))


def pillar():
    m = Mesh()
    if DETAIL:
        rings = ((.50, -JOINT, 1), (.50, .30, 1), (.43, .40, 1), (.36, .60, 0), (.345, 1.25, 0), (.325, 1.28, 0), (.32, 2.13, 0), (.305, 2.16, 0), (.30, 2.88, 0), (.38, 2.93, 0), (.37, 3.05, 0), (.32, 3.10, .1), (.45, 3.60, .9), (.52, 3.66, 1), (.50, 4, 1))
        stack(m, [ring8(*r) for k, r in enumerate(rings) if DETAIL < 2 or k in (0, 1, 3, 11, 13, 14)])
        pillar_signs(m)
        return stout(m)
    stack(m, [ring8(.50, -JOINT, 1), ring8(.50, .30, 1), ring8(.44, .36, 1), ring8(.43, .52, .5), ring8(.36, .60)])
    stack(m, [ring8(.335, .58), ring8(.35, .64), ring8(.35, 1.22), ring8(.32, 1.27)]); stack(m, [ring8(.31, 1.26), ring8(.335, 1.31), ring8(.325, 2.10), ring8(.30, 2.15)])
    stack(m, [ring8(.29, 2.14), ring8(.315, 2.19), ring8(.31, 2.86), ring8(.28, 2.91)])
    stack(m, [ring8(.36, 2.88), ring8(.38, 2.93), ring8(.38, 3.02), ring8(.35, 3.07)])
    stack(m, [ring8(.31, 3.06), ring8(.33, 3.18, .2), ring8(.44, 3.58, .9), ring8(.52, 3.66, 1), ring8(.52, 3.94, 1), ring8(.47, 4.0, 1)])
    pillar_signs(m)
    return stout(m)


def pillar_signs(m):
    for q in range(4):
        a = q * pi / 2
        def lay(u, v, w): z = .325 + w + v * .275; return (u * cos(a) + z * sin(a), 3.14 + v, -u * sin(a) + z * cos(a))
        mark(m, lay, .34, .05)


def broken_pillar():
    m, rng = Mesh(), random.Random(3)
    stack(m, [ring8(.50, -JOINT, 1), ring8(.50, .30, 1), ring8(.44, .36, 1), ring8(.43, .52, .5), ring8(.36, .60)])
    stack(m, [ring8(.335, .58), ring8(.35, .64), ring8(.35, 1.22), ring8(.32, 1.27)])
    top = [(x, 1.95 + .42 * x / .33 + rng.uniform(-.13, .13), z) for x, _, z in ring8(.325, 0)]
    rows = stack(m, [ring8(.31, 1.26), ring8(.335, 1.31), top], closed=False)
    c = m.point((.06, 1.72, -.02))
    for i in range(8): m.face((rows[-1][(i + 1) % 8], rows[-1][i], c), "stone")
    drum = Mesh()
    stack(drum, [ring8(.27, -.40), ring8(.31, -.36), ring8(.31, .34), ring8(.27, .39)]); drum.face(tuple(drum.point(p) for p in ring8(.27, -.40)), "carving")
    m.join(drum, (.70, .30, .52), (0, 34, 90))
    for i, (x, z, h, r, t) in enumerate(((0, 0, 1.25, .17, (3, 0, 10)), (-.13, .08, .80, .12, (18, 0, 30)), (.12, -.10, .5, .085, (-22, 0, -14)))): shard(m, h, r, (x, 1.62, z), t, 6, 80 + i)
    return stout(m)


RIB = Arch(2.0, 0, 2.5, .0)


def ceiling_rib():
    """Half of a pointed rib, 2 m wide. It stands on a pillar at X = 0 and meets its mirror image at X = 2."""
    m, rng = Mesh(), random.Random(24)
    # The rib follows a circle around (2.6, 0) that starts upright above the pillar.
    rad, depth, half, n = 2.6, .50, .24, 6
    inner, outer = rad - depth / 2, rad + depth / 2
    end = [acos((rad - 2.0) / r) for r in (inner, outer)]
    for i in range(n):
        q = []
        for r, e in zip((outer, inner), end[::-1]):
            for k in (i, i + 1): a = e * k / n; q.append((min(1.96, rad - r * cos(a)), r * sin(a)))
        w = half + (.02 if i % 2 else 0)
        stone(m, [(x, y, z) for x, y in q for z in (-w, w)], .045, ("y-" if i == 0 else "") + (" y+" if i == n - 1 else ""), rng, "carving")
    top = outer * sin(end[1])
    # Half a boss hangs at the crown and carries the sign.
    low = inner * sin(end[0])
    q = [(1.70, low - .10), (2.0, low - .34), (2.0, top + .10), (1.70, top + .05)]
    a, b = [m.point((x, y, -.33)) for x, y in q], [m.point((x, y, .33)) for x, y in q]
    m.face(tuple(b), "carving"); m.face(tuple(a[::-1]), "carving")
    for i in (0, 2, 3): j = (i + 1) % 4; m.face((a[i], a[j], b[j], b[i]), "carving")
    end = 2 - SINK
    m.face(tuple(m.point(p) for p in ((end, low - .32, .33), (end, low - .32, -.33), (end, top + .10, -.33), (end, top + .10, .33))), "carving")
    for z in (-1, 1): mark(m, lambda u, v, w: (2 + u * z, low - .20 + v, z * (.33 + w)), .52, .07, sides=(-z,))
    stone(m, brick(-.46, .46, 0, .20, -.42, .42), .06, "y-", rng, "carving")
    return m


# ---- Things to find -----------------------------------------------------------
def brazier():
    """A bowl held by three shards. The flame is an object of its own."""
    m, rng = Mesh(), random.Random(26)
    def r6(r, y): return [(r * cos(tau * i / 6), y, -r * sin(tau * i / 6)) for i in range(6)][::-1]
    rows = [[m.point(p) for p in r6(r, y)] for r, y in ((.10, .66), (.30, .74), (.46, 1.0), (.50, 1.02), (.50, 1.10), (.42, 1.10), (.34, .92))]
    for k, (a, b) in enumerate(zip(rows, rows[1:])):
        for i in range(6): m.face((a[(i + 1) % 6], a[i], b[i], b[(i + 1) % 6]), "gold" if k in (2, 3, 4) else "iron")
    m.face(tuple(rows[-1][::-1]), "coal"); m.face(tuple(rows[0]), "iron")
    for k in range(3):
        a = tau * k / 3 + pi / 6
        leg = Mesh()
        p = [leg.point(q) for q in ((.44, 0, 0), (.36, .52, .12), (.55, 1.34, 0), (.36, .52, -.12), (.53, .58, 0), (.20, .50, 0))]
        for f in ((0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4), (1, 0, 5), (2, 1, 5), (3, 2, 5), (0, 3, 5)): leg.face(tuple(p[i] for i in f)[::-1], "iron")
        m.join(leg, (0, 0, 0), (0, a * 180 / pi, 0))
    stack(m, [ring8(.20, .28), ring8(.24, .33), ring8(.24, .40), ring8(.20, .45)], "iron"); m.face(tuple(m.point(p) for p in ring8(.20, .28)), "iron")
    for i in range(6): m.join(rough(.13, 30 + i, "coal"), (.22 * cos(tau * i / 6 + .3), 1.03, .22 * sin(tau * i / 6 + .3)))
    return m


def flame():
    """Three tongues around a taller one."""
    m = Mesh()
    for i, (x, z, h, r) in enumerate(((0, 0, .95, .17), (.17, .05, .58, .12), (-.13, .12, .66, .12), (-.04, -.17, .50, .11))):
        rows = [[m.point((x + k * cos(tau * j / 5 + i) + bend, y, z - k * sin(tau * j / 5 + i))) for j in range(5)] for y, k, bend in ((0, r * .55, 0), (h * .28, r, .015), (h * .58, r * .62, -.02 if i % 2 else .03))]
        t, b = m.point((x + (.05 if i % 2 else -.04), h, z)), m.point((x, -.05, z))
        for p, q in zip(rows, rows[1:]):
            for j in range(5): m.face((p[j], p[(j + 1) % 5], q[(j + 1) % 5], q[j]), "flame")
        for j in range(5): m.face((rows[-1][j], rows[-1][(j + 1) % 5], t), "flame"); m.face((rows[0][(j + 1) % 5], rows[0][j], b), "flame")
    return m


def rough(radius, seed, slot="stone", squash=.8, bevel=0):
    """A small broken stone with 20 faces."""
    rng, g, m = random.Random(seed), (1 + sqrt(5)) / 2, Mesh()
    pts = [unit(p) for p in ((-1, g, 0), (1, g, 0), (-1, -g, 0), (1, -g, 0), (0, -1, g), (0, 1, g), (0, -1, -g), (0, 1, -g), (g, 0, -1), (g, 0, 1), (-g, 0, -1), (-g, 0, 1))]
    for p in pts: m.point(mul((p[0], p[1] * squash, p[2]), radius * rng.uniform(.78, 1.16)))
    for f in ((0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11), (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8), (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9), (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1)): m.face(f, slot)
    return m


CHEST = (.62, .40, .52)  # half width, half depth, height of the box


def chest():
    """The box with its treasure. The lid is an object of its own."""
    m, rng = Mesh(), random.Random(28)
    w, d, h = CHEST
    out = [(-w, d), (w, d), (w, -d), (-w, -d)]
    for i, (sx, sz) in enumerate(((-1, 1), (1, 1), (1, -1), (-1, -1))):  # iron corners with feet
        x, z = sorted((sx * (w - .10), sx * (w + .03))), sorted((sz * (d - .10), sz * (d + .03)))
        stone(m, brick(*x, 0, h, *z), .03, "y-", rng, "gold")
    for k in range(3):  # planks
        y0, y1 = .05 + .155 * k, .05 + .155 * (k + 1)
        stone(m, brick(-w + .05, w - .05, y0, y1, d - .05, d), .022, "x- x+", rng, "wood", 0, "z-"); stone(m, brick(-w + .05, w - .05, y0, y1, -d, -d + .05), .022, "x- x+", rng, "wood", 0, "z+")
        for s in (-1, 1): x = sorted((s * w, s * (w - .05))); stone(m, brick(*x, y0, y1, -d + .05, d - .05), .022, "z- z+", rng, "wood", 0, f"x{'-' if s > 0 else '+'}")
    q = [m.point((x * .92, h - .10, z * .9)) for x, z in out]; t = m.point((.05, h + .10, -.02)); m_ = [m.point((x * .5, h + .03, z * .5)) for x, z in out]
    for i in range(4): j = (i + 1) % 4; m.face((q[i], q[j], m_[j], m_[i]), "hoard"); m.face((m_[i], m_[j], t), "hoard")
    for i in range(7):  # coins on the pile
        a = i * 2.4; c = [(0, 0)] ; r = .062
        coin = Mesh(); stack(coin, [[(r * cos(tau * j / 6), y, r * sin(tau * j / 6)) for j in range(6)] for y in (0, .02)], "coin")
        m.join(coin, (.36 * cos(a) * (.5 + .07 * i), h + .015 + .01 * (i % 3), .20 * sin(a)), (18 * cos(a), 0, 20 * sin(a)))
    shard(m, .30, .06, (-.22, h - .06, .02), (10, 0, 28), 5, 90); shard(m, .24, .05, (.27, h - .05, .08), (22, 0, -20), 5, 91)
    return m


def chest_lid():
    """A lid of five flat staves. The origin is its hinge, at the back."""
    m, rng = Mesh(), random.Random(30)
    w, d, h = CHEST
    arc = [(d * -cos(pi * i / 5) * 1.03, .37 * sin(pi * i / 5) ** .8 + .03 if 0 < i < 5 else .03) for i in range(6)]
    def band(x0, x1, grow, slot):
        rows = [[(x, y * (1 + grow * 1.5) - (.03 if i in (0, 5) else 0), z * (1 + grow)) for i, (z, y) in enumerate(arc)] for x in (x0, x1)]
        a, b = [[m.point(p) for p in r] for r in rows]
        for i in range(5): m.face((a[i], b[i], b[i + 1], a[i + 1])[::-1], slot)
        m.face(tuple(a[::-1]), slot); m.face(tuple(b), slot)
        m.face((a[0], a[5], b[5], b[0])[::-1], slot)
    band(-w + .02, w - .02, 0, "wood")
    for x in (-w - .03, -.075, w - .10): band(x, x + (.15 if x == -.075 else .13), .09, "gold")
    stone(m, brick(-.13, .13, -.16, .13, d + .0, d + .11), .035, "z-", rng, "gold")
    mark(m, lambda u, v, k: (u, -.11 + v, d + .105 + k), .19, .025, "gold", bar=False)
    return m.bend(lambda x, y, z: (x, y, z + d))


LID = (0, CHEST[2], -CHEST[1])


def banner():
    """A long cloth on a rod. Its origin is on the wall, at the height of the rod."""
    m, rng, w, long = Mesh(), random.Random(32), .52, 2.35
    bar(m, (-w - .14, 0, .16), (w + .14, 0, .16), .038, "iron", 6)
    for s in (-1, 1):
        q = Mesh(); p = [q.point(k) for k in ((0, .09, 0), (.055, 0, 0), (0, 0, .055), (-.055, 0, 0), (0, 0, -.055), (0, -.13, 0))]
        for i in range(4): a, b = p[1 + i], p[1 + (i + 1) % 4]; q.face((b, a, p[0]), "gold"); q.face((a, b, p[5]), "gold")
        m.join(q, (s * (w + .16), 0, .16), (0, 0, s * -90))
        stone(m, brick(s * .34 - .04, s * .34 + .04, -.06, .06, 0, .15), .02, "z-", rng, "iron")
    cols, rows = 6, 8
    def cloth(i, j, back=0):
        u, v = i / cols * 2 - 1, j / rows
        tail = {0: .74, 1: .87, 2: .82, 3: 1.0, 4: .82, 5: .87, 6: .74}[i]
        y = -v * long * lerp(1, tail, v)
        wave = .035 * sin(u * 5.2 + v * 1.2) * (.25 + v) + .09 * v * v
        return (u * w * (1 - .06 * sin(pi * v)), y, .16 + (.045 if j == 0 else .03) + wave - back * .024)
    a, b = [[[m.point(cloth(i, j, k)) for i in range(cols + 1)] for j in range(rows + 1)] for k in (0, 1)]
    for j in range(rows):
        for i in range(cols): m.face((a[j + 1][i], a[j + 1][i + 1], a[j][i + 1], a[j][i]), "cloth"); m.face((b[j][i], b[j][i + 1], b[j + 1][i + 1], b[j + 1][i]), "cloth")
    edge = [(0, i) for i in range(cols + 1)] + [(j, cols) for j in range(1, rows + 1)] + [(rows, i) for i in range(cols - 1, -1, -1)] + [(j, 0) for j in range(rows - 1, 0, -1)]
    for p, q in zip(edge, edge[1:] + edge[:1]): m.face((a[p[0]][p[1]], a[q[0]][q[1]], b[q[0]][q[1]], b[p[0]][p[1]]), "cloth")
    return m


def rubble():
    m, rng = Mesh(), random.Random(34)
    for x, y, z, w, h, d, r in ((-.28, .0, -.10, .62, .36, .46, (4, 24, 3)), (.42, .0, -.16, .44, .32, .52, (-5, -38, 6)), (.05, .0, .36, .50, .28, .36, (6, 70, -4)), (.02, .30, -.10, .54, .30, .38, (12, -14, 20)), (-.62, .0, .32, .30, .22, .26, (0, 40, 8)), (.74, .0, .34, .26, .20, .24, (10, 15, 0))):
        part = Mesh(); stone(part, brick(-w/2, w/2, 0, h, -d/2, d/2), .055, "", rng, "stone", .035); m.join(part, (x, y - .02, z), r)
    for i, (x, z, r) in enumerate(((-.20, .62, .10), (.38, .60, .08), (.98, .02, .09), (-.86, -.02, .11), (.20, -.54, .10), (-.52, -.50, .08))): m.join(rough(r, i), (x, r * .5, z))
    return m


def cluster(shards, seed):
    m = Mesh()
    for i, (x, z, h, r, tx, tz) in enumerate(shards): shard(m, h, r, (x, -.04, z), (tx, 0, tz), 6, seed + i)
    return m


def crystal_small():
    return cluster(((0, 0, .55, .10, 3, -4), (.13, .04, .36, .075, 10, -26), (-.13, .05, .42, .08, 12, 24), (.02, .15, .27, .065, 34, -4), (.03, -.13, .33, .07, -26, 6), (-.20, .17, .17, .05, 30, 38)), 100)


def crystal_medium():
    m = cluster(((0, 0, 1.45, .22, -3, 5), (.28, .06, 1.02, .165, 7, -20), (-.27, .05, .86, .16, 10, 25), (.08, .29, .62, .13, 32, -9), (-.08, -.27, .95, .15, -22, 6), (.46, .25, .44, .10, 28, -36), (-.45, .26, .38, .09, 30, 38), (.36, -.24, .5, .11, -26, -30)), 110)
    for i in range(5): a = i * 1.26 + .4; m.join(rough(.13 + .03 * (i % 3), 50 + i), (.55 * cos(a), .03, .50 * sin(a)))
    return m


def crystal_large():
    m = cluster(((0, -.05, 3.1, .44, 3, -3), (.55, .05, 2.25, .32, 6, -17), (-.58, 0, 1.95, .31, 5, 19), (.12, .52, 1.35, .25, 26, -5), (-.20, -.52, 2.15, .29, -15, 8), (.95, .30, 1.10, .20, 18, -34), (-.98, .34, .95, .19, 20, 36), (-.42, .66, .80, .16, 34, 20), (.62, .72, .66, .14, 38, -22), (.55, -.50, 1.25, .21, -22, -22), (1.22, -.10, .58, .13, -4, -44)), 130)
    for i in range(9): a = i * .698 + .2; m.join(rough(.20 + .06 * (i % 3), 70 + i), (1.12 * cos(a), .04, .98 * sin(a)))
    return m


# name, builder, group: the pieces in the order of the sheet
KIT = (("Floor Flagstones", floor_flags), ("Floor Seal", floor_seal), ("Floor Cracked", floor_cracked), ("Floor Ledge", ledge),
       ("Wall", wall), ("Window Wall", window_wall), ("Broken Wall", broken_wall), ("Inner Corner", inner_corner), ("Outer Corner", outer_corner), ("Archway", archway), ("Door Frame", door_frame), ("Door Leaf", door_leaf),
       ("Stairs", stairs), ("Bridge", bridge), ("Railing", railing), ("Pillar", pillar), ("Broken Pillar", broken_pillar), ("Ceiling Rib", ceiling_rib),
       ("Brazier", brazier), ("Brazier Flame", flame), ("Chest", chest), ("Chest Lid", chest_lid), ("Banner", banner), ("Rubble", rubble), ("Crystal Small", crystal_small), ("Crystal Medium", crystal_medium), ("Crystal Large", crystal_large))


# These pieces build their own simpler versions. All others leave it to the app.
OWN_LEVELS = ("Floor Flagstones", "Floor Seal", "Floor Cracked", "Floor Ledge", "Wall", "Window Wall", "Broken Wall", "Inner Corner", "Outer Corner", "Archway", "Door Frame", "Door Leaf", "Stairs", "Bridge", "Railing", "Pillar", "Ceiling Rib")


def simpler(name, level):
    """The same piece with fewer triangles: 1 for about half, 2 for about a quarter."""
    global DETAIL
    DETAIL = level
    try: return dict(KIT)[name]().clean()
    finally: DETAIL = 0


# ---- The treasure hall --------------------------------------------------------
def hall():
    """Where each copy stands: (piece, (x, y, z), turn). Everything sits on the grid. Z = 6 is the open front."""
    out = []
    def put(name, x, y, z, turn=0): out.append((name, (x, y, z), turn))
    cells, LANDING = (-5, -3, -1, 1, 3, 5), (-1, 1, 3)
    for i, x in enumerate(cells):  # the raised back row, the hall floor and the front edge beyond the chasm
        put("Floor Flagstones", x, 1, -5, 90 * (i % 4))
        for j, z in enumerate((-3, -1, 1)):
            if z == -3 and abs(x) == 1: continue
            put("Floor Cracked" if (x, z) in ((-5, 1), (3, 1)) else "Floor Flagstones", x, 0, z, 90 * ((i * 3 + j) % 4))
        if x in LANDING: put("Floor Flagstones", x, 0, 5, 90 * ((i + 1) % 4))
    for i, x in enumerate((-1, 1)): put("Stairs", x, 0, -3); put("Floor Flagstones", x, 1, -7, 180 * i)
    out[:] = [o for o in out if not (o[0] == "Floor Flagstones" and o[1] in ((-1, 0, -1), (1, 0, -1)))]
    for x in (-1, 1): put("Floor Seal", x, 0, -1)
    for x in cells:
        if abs(x) > 1: put("Floor Ledge", x, 1, -4)
        if x != 1: put("Floor Ledge", x, 0, 2)
        if x in LANDING: put("Floor Ledge", x, 0, 6)
        if x in LANDING and x != 1: put("Floor Ledge", x, 0, 4, 180)
    put("Bridge", 1, 0, 3); put("Floor Ledge", -2, 0, 5, -90); put("Floor Ledge", 4, 0, 5, 90)
    # Walls: the back stands on the raised row, the sides on the hall floor.
    put("Inner Corner", -6, 1, -6); put("Inner Corner", 6, 1, -6, -90)
    put("Window Wall", -3, 1, -6); put("Archway", 0, 1, -6); put("Door Frame", 3, 1, -6)
    put("Wall", -6, 0, -3, 90); put("Broken Wall", -6, 0, -1, 90); put("Outer Corner", -6, 0, 2, 180)
    put("Wall", 6, 0, -3, -90); put("Window Wall", 6, 0, -1, -90); put("Outer Corner", 6, 0, 2, 90)
    # The nave
    for x, turn in ((-2, 0), (2, 180)):
        put("Pillar", x, 0, -2); put("Ceiling Rib", x, 4, -2, turn)
    put("Pillar", -4, 0, 2); put("Broken Pillar", 4, 0, 2, -60)
    for x in (-3, 3): put("Railing", x, 1, -4)
    for x in (-5, 5): put("Railing", x, 1, -4)
    put("Railing", -1, 0, 2.0)
    # Treasure and light
    put("Crystal Large", 0, 1, -7.1, 10); put("Floor Seal", 0, 1.22, -5); put("Chest", 0, 1.22, -4.95); put("Brazier", -1.72, 1, -5.25, 20); put("Brazier", 1.72, 1, -5.25, -20)
    put("Brazier", -2.9, 0, 1.2, 40); put("Banner", -5, 4.2, -5.9); put("Banner", 5, 4.2, -5.9); put("Banner", -7, 3.2, 2.1); put("Banner", 7, 3.2, 2.1)
    put("Crystal Large", -4.3, -1, 4.0, 30); put("Crystal Large", 5.9, -1, 4.0, 200); put("Crystal Medium", -2.7, -1, 2.9, 140); put("Crystal Medium", 3.0, -1, 3.0, 80); put("Crystal Small", -6.3, -1, 5.1); put("Crystal Medium", -7.2, -1, 3.2, 250); put("Rubble", -5.4, -1, 5.6, 30); put("Rubble", 5.3, -1, 5.7, 100)
    put("Crystal Medium", 5.2, 0, -.2, 70); put("Crystal Small", 3.3, 0, .5, 40); put("Crystal Small", -5.3, 0, -3.1, 90); put("Rubble", 4.6, 0, -3.1, 20); put("Rubble", -4.9, 0, -.9, 120); put("Rubble", 3.0, 0, 5.1, 60)
    put("Crystal Small", -1.2, 0, 5.2, 10)
    return out


# moving parts: name, place of the hinge, turn about X and Y in the hall
STEPS = {"Door Frame": ("Door Leaf", HINGE, (0, -62)), "Chest": ("Chest Lid", LID, (-68, 0)), "Brazier": ("Brazier Flame", (0, 1.05, 0), (0, 0))}


# ---- Collision ----------------------------------------------------------------
def block(x0, x1, y0, y1, z0=-.60, z1=.12): return {"shape": "box", "center": [round((a + b) / 2, 4) for a, b in ((x0, x1), (y0, y1), (z0, z1))], "size": [round(b - a, 4) for a, b in ((x0, x1), (y0, y1), (z0, z1))]}


def around(arch, half):
    """Boxes around an opening, which stays free: two sides, three along each arc, one above and one below."""
    out = [block(-half, -arch.half, 0, 4), block(arch.half, half, 0, 4), block(-arch.half, arch.half, arch.crown(arch.ring * .6), 4)]
    if arch.foot > 0: out.append(block(-arch.half, arch.half, 0, arch.foot + .06))
    last = acos((arch.radius - arch.half) / arch.radius)
    for side in (-1, 1):
        for i in range(3):
            a, r = last * (i + .5) / 3, arch.radius + arch.ring / 2
            out.append({"shape": "box", "center": [round(side * (arch.half - arch.radius + r * cos(a)), 4), round(arch.spring + r * sin(a), 4), -.24], "size": [arch.ring, round(2 * (arch.radius + arch.ring) * sin(last / 6), 4), .72], "rotationDegrees": [0, 0, round(side * a * 180 / pi, 3)]})
    return out


def solids():
    """The shapes of all pieces with an opening."""
    return {"Archway": around(GATE, 2), "Door Frame": around(DOOR, 1), "Window Wall": around(WINDOW, 1), "Broken Wall": [block(-1, 1, 0, .62), block(-1, -.5, .6, 4), block(.5, 1, .6, 4)],
            "Bridge": [block(-1, 1, -.42, 0, -1, 1), block(-1, -.74, 0, .2, -1, 1), block(.74, 1, 0, .2, -1, 1)]}


# ---- Laying the pieces on the shared picture ------------------------------------
SHEET = 2048  # pixels
# Regions of the shared picture: first corner, size of one cell, cells across and down. Pixels, from the top left.
CELLS = {"stone": (0, 0, 512, 320, 4, 2), "damp": (0, 640, 512, 256, 4, 1), "trim": (0, 896, 1024, 128, 2, 2), "floor": (0, 1152, 512, 320, 4, 1), "carving": (0, 1472, 512, 320, 2, 1),
         "cloth": (1024, 1472, 1024, 320, 1, 1), "wood": (0, 1792, 512, 128, 1, 2), "iron": (512, 1792, 256, 256, 1, 1), "gold": (768, 1792, 256, 256, 1, 1), "crystal": (1024, 1792, 64, 256, 8, 1),
         "flame": (1536, 1792, 64, 256, 4, 1), "coal": (1792, 1792, 256, 128, 1, 1), "hoard": (1792, 1920, 128, 128, 1, 1), "coin": (1920, 1920, 128, 128, 1, 1)}
EDGE = .10  # this much of every stone, in meters, uses the border of its cell, so worn edges are equally wide on all stones


def parts_of(m):
    """Faces that hang together and share a surface: one stone, one plank, one crystal."""
    root = list(range(len(m.points)))
    def find(i):
        while root[i] != i: root[i] = root[root[i]]; i = root[i]
        return i
    for f in m.faces:
        for i in f[1:]: root[find(i)] = find(f[0])
    out = {}
    for k, (f, slot) in enumerate(zip(m.faces, m.slots)): out.setdefault((find(f[0]), slot), []).append(k)
    return [(slot, faces) for (_, slot), faces in sorted(out.items(), key=lambda e: e[1][0])]


def spread(p, size, edge):
    """0 to 1 along one side of a stone. Its border keeps its width whatever the size of the stone."""
    b, part = min(EDGE, size * .3), edge
    p = clamp(p, 0, size)
    if p < b: return part * p / b
    if p > size - b: return 1 - part * (size - p) / b
    return part + (1 - 2 * part) * (p - b) / max(1e-9, size - 2 * b)


def unwrap(m):
    """Gives every corner its place on the shared picture. Call it after clean()."""
    where = {}
    def cell(kind, pick, u, v, gap=3):
        x, y, w, h, across, down = CELLS[kind]
        pick %= across * down
        return ((x + pick % across * w + gap + u * (w - 2 * gap)) / SHEET, (y + pick // across * h + gap + v * (h - 2 * gap)) / SHEET)
    for slot, faces in parts_of(m):
        ids = sorted({i for k in faces for i in m.faces[k]})
        pts = [m.points[i] for i in ids]
        center = [(min(p[k] for p in pts) + max(p[k] for p in pts)) / 2 for k in range(3)]
        pick = int(abs(center[0] * 5.3 + center[1] * 9.1 + center[2] * 6.7) + .37)  # by place, so all detail levels wear the same stones
        if slot in ("crystal", "flame"):
            count = {}
            for k in faces:
                for i in m.faces[k]: count[i] = count.get(i, 0) + 1
            tip, foot = m.points[max(ids, key=lambda i: count[i])], [m.points[i] for i in ids if count[i] == 2]
            if slot == "flame": tip, foot = max(pts, key=lambda p: p[1]), [min(pts, key=lambda p: p[1])]
            foot = mul(tuple(map(sum, zip(*foot))), 1 / len(foot))
            axis, long = unit(sub(tip, foot)), length(sub(tip, foot))
            for n, k in enumerate(faces):
                side = unit(cross(axis, m.normal(m.faces[k])))
                s = [dot(m.points[i], side) for i in m.faces[k]]
                lo, hi = min(s), max(s)
                a = atan2(dot(m.normal(m.faces[k]), frame(axis)[0]), dot(m.normal(m.faces[k]), frame(axis)[1]))
                column = pick + int((a + pi) / tau * 6 + .5) * 3
                where[k] = [cell(slot, column, (q - lo) / (hi - lo), 1 - clamp(dot(sub(m.points[i], foot), axis) / long)) for q, i in zip(s, m.faces[k])]
            continue
        if slot == "cloth":
            for k in faces: where[k] = [cell(slot, 0, clamp((.12 - m.points[i][1]) / 2.50), clamp(m.points[i][0] / 1.06 + .5)) for i in m.faces[k]]
            continue
        # The stone's own axes: across its largest face, and across the largest face at a right angle to that one.
        area = {}
        for k in faces:
            f, n = m.faces[k], (0, 0, 0)
            for a, b in zip(f[1:], f[2:]): n = add(n, cross(sub(m.points[a], m.points[f[0]]), sub(m.points[b], m.points[f[0]])))
            area[k] = n
        total, whole = (0, 0, 0), sum(length(n) for n in area.values())
        for n in area.values(): total = add(total, n)
        open_shell = length(total) > .45 * whole
        x = unit(total) if open_shell else unit(max(area.values(), key=length))
        if max(map(abs, x)) > .98: k = max(range(3), key=lambda q: abs(x[q])); x = tuple(1.0 if q == k else 0.0 for q in range(3))
        others = [n for n in area.values() if abs(dot(unit(n), x)) < .5]
        y = max(others, key=length) if others and not open_shell else ((0, 1, 0) if abs(x[1]) < .9 else (0, 0, 1))
        y = unit(sub(y, mul(x, dot(y, x))))
        axes = (x, y, cross(x, y))
        low = [min(dot(p, a) for p in pts) for a in axes]; size = [max(dot(p, a) for p in pts) - q for a, q in zip(axes, low)]
        bottom, top = min(p[1] for p in pts), max(p[1] for p in pts)
        for k in faces:
            n = unit(area[k])
            q = 0 if open_shell else max(range(3), key=lambda a: abs(dot(n, axes[a])))
            i, j = [a for a in range(3) if a != q]
            kind = slot
            long = max(size[i], size[j]) > 2.6 * min(size[i], size[j])
            if slot in ("stone", "carving") and top < .68 and bottom < .1 and top - bottom > .2 and not long: kind = "damp"
            if slot == "wood" or (long and slot in ("stone", "carving", "floor")):
                if slot != "wood": kind = "trim"
                if size[i] < size[j]: i, j = j, i
            elif abs(axes[i][1]) > abs(axes[j][1]): i, j = j, i
            down = axes[j] if axes[j][1] < 0 or (axes[j][1] == 0 and axes[j][2] > 0) else mul(axes[j], -1)
            right = cross(mul(down, -1), n if q is None else (mul(axes[q], 1 if dot(n, axes[q]) > 0 else -1)))
            du, dv = [min(dot(p, right) for p in pts), max(dot(p, right) for p in pts)], [min(dot(p, down) for p in pts), max(dot(p, down) for p in pts)]
            where[k] = [cell(kind, pick, spread(dot(m.points[c], right) - du[0], du[1] - du[0], .10), spread(dot(m.points[c], down) - dv[0], dv[1] - dv[0], .16)) for c in m.faces[k]]
    m.corner_uvs = lambda: (v for k in range(len(m.faces)) for uv in where[k] for v in uv)
    return m


# ---- The shared picture set ------------------------------------------------------
def png(path, rows):
    """rows hold bytes, three for each pixel, from top to bottom."""
    wide, raw, above = len(rows[0]) // 3, bytearray(), bytes(len(rows[0]))
    for row in rows:
        raw += b"\2" + bytes((a - b) & 255 for a, b in zip(row, above)); above = row
    def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", wide, len(rows), 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))
    return str(path)


def cloud(w, h, cx, cy, rng):
    """Soft spots of about cx by cy pixels, as rows of values from -1 to 1."""
    nx, ny = int(w / cx) + 3, int(h / cy) + 3
    knots = [[rng.uniform(-1, 1) for _ in range(nx)] for _ in range(ny)]
    steps = [(int(x / cx), smoothstep(0, 1, x / cx % 1)) for x in range(w)]
    wide = [[row[i] + (row[i + 1] - row[i]) * t for i, t in steps] for row in knots]
    out = []
    for y in range(h):
        j, t = int(y / cy), smoothstep(0, 1, y / cy % 1)
        out.append([a + (b - a) * t for a, b in zip(wide[j], wide[j + 1])])
    return out


def scratches(w, h, rng, count, long, width):
    """Fine cracks: a depth from 0 to 1 for the pixels they touch."""
    marks = {}
    for _ in range(count):
        x, y = rng.choice(((rng.uniform(.1, .9) * w, h * rng.choice((.10, .90))), (w * rng.choice((.07, .93)), rng.uniform(.2, .8) * h)))
        a = atan2(h / 2 - y, w / 2 - x) + rng.uniform(-.7, .7)
        n = int(long * rng.uniform(.6, 1.2))
        for i in range(n):
            if i % 14 == 0: a += rng.uniform(-.75, .75)
            x, y, r = x + cos(a), y + sin(a), width * (1 - i / n) + .5
            for yy in range(int(y - r), int(y + r) + 2):
                for xx in range(int(x - r), int(x + r) + 2):
                    if 0 <= xx < w and 0 <= yy < h: marks[xx, yy] = max(marks.get((xx, yy), 0), clamp(1.2 - hypot(xx - x, yy - y) / r))
    return marks


# sRGB colors of each surface: body, worn edge, joint
PAINT = {"stone": ((106, 116, 141), (182, 196, 216), (36, 38, 60)), "damp": ((82, 94, 118), (146, 164, 184), (24, 28, 44)), "trim": ((126, 137, 164), (204, 214, 228), (44, 46, 68)),
         "floor": ((112, 118, 144), (178, 188, 206), (34, 36, 56)), "carving": ((126, 137, 164), (204, 214, 228), (44, 46, 68)), "wood": ((112, 68, 46), (186, 128, 82), (34, 18, 20)),
         "iron": ((56, 58, 74), (138, 144, 164), (20, 20, 30)), "gold": ((228, 162, 58), (255, 222, 138), (112, 58, 26)), "coal": ((48, 30, 32), (120, 52, 30), (16, 10, 14))}
SHINE = {"stone": (.84, 0), "damp": (.62, 0), "trim": (.76, 0), "carving": (.76, 0), "floor": (.66, 0), "wood": (.72, 0), "iron": (.50, .6), "gold": (.38, .5), "coal": (.95, 0)}


def stone_cell(kind, w, h, seed):
    """One stone as rows of (r, g, b, height, gloss, metal): darker below, bright where its edges are worn, dark in the joint."""
    rng = random.Random(seed)
    body, worn, joint = PAINT[kind]
    rough, metal = SHINE[kind]
    shift = [rng.uniform(-9, 9) for _ in range(3)] if kind in ("stone", "floor", "damp") else (0, 0, 0)
    tone = rng.uniform(.93, 1.08) if kind in ("stone", "floor", "damp", "wood") else 1
    body = [c * tone + q * .7 for c, q in zip(body, shift)]
    grain = kind == "wood"
    big, brush, fine = cloud(w, h, 120, 90, rng), cloud(w, h, *((150, 7) if grain else (46, 20)), rng), cloud(w, h, *((60, 3) if grain else (9, 7)), rng)
    ragged = cloud(w, h, 38, 30, rng)
    cracks = scratches(w, h, rng, {"stone": 2, "damp": 2, "floor": 3, "trim": 2, "carving": 1, "wood": 1}.get(kind, 0), 130, 2.4)
    moss, tuft = (cloud(w, h, 74, 40, rng), cloud(w, h, 17, 13, rng)) if kind == "damp" else (None, None)
    fall = {"stone": .30, "damp": .42, "trim": .20, "carving": .28, "floor": .10}.get(kind, .16)
    bx, by, rows = w * .10, h * .16, []
    for y in range(h):
        v, dy = y / h, min(y, h - 1 - y) / by
        light, up = 1 + fall * (.5 - v), 1 - .5 * smoothstep(.25, .75, v)
        row = []
        for x, a, b, c, e in zip(range(w), big[y], brush[y], fine[y], ragged[y]):
            dx = min(x, w - 1 - x) / bx
            d = (dx if dx < dy else dy) + e * .08
            t = light * (1 + .09 * a + .055 * b + .02 * c)
            r, g, q = body[0] * t, body[1] * t, body[2] * t * (1 + .03 * a)
            z, gloss = .8 + .05 * b + .03 * c, rough + .06 * b
            if d < .5:
                k = 1 - d / .5 if d > 0 else 1
                k = k * k * .92
                r, g, q, z = r + (joint[0] - r) * k, g + (joint[1] - g) * k, q + (joint[2] - q) * k, z - .5 * k
                gloss += .1 * k
            if .35 < d < 1.45:
                k = (1 - abs(d - .88) / .55) * up * (.62 + .55 * e + .25 * c)
                if k > 0: k = min(.85, k); r, g, q, gloss = r + (worn[0] - r) * k, g + (worn[1] - g) * k, q + (worn[2] - q) * k, gloss - .08 * k
            if moss:
                k = (v - .62) * 1.9 + moss[y][x] * .62 + .20 * tuft[y][x] + .05 * c - .36
                r, g, q, gloss = r * (1.10 - .42 * v), g * (1.08 - .34 * v), q * (1.06 - .28 * v), gloss - .22 * v
                if k > 0:
                    k = min(1, k * 4.5); s = .92 + .22 * tuft[y][x] + .10 * b + .06 * c + .35 * (1 - k)
                    r, g, q, gloss, z = r + (76 * s - r) * k, g + (98 * s - g) * k, q + (62 * s - q) * k, gloss + (.95 - gloss) * k, z + .16 * k + .07 * tuft[y][x] * k
            k = cracks.get((x, y))
            if k: r, g, q, z = r * (1 - .6 * k), g * (1 - .6 * k), q * (1 - .55 * k), z - .35 * k
            row.append((r, g, q, z, gloss, metal))
        rows.append(row)
    return rows


def crown(x, y, size):
    """How far a point lies inside the sign of the kit, as in mark(): 0 outside, up to 1 on a ridge."""
    best = 0.0
    for foot, a, long, wide in ((0, 0, size * .83, size * .17), (-size * .27, -.30, size * .56, size * .13), (size * .27, .30, size * .56, size * .13)):
        px, py = x - foot, y - size * .17
        along, across = px * sin(a) + py * cos(a), abs(px * cos(a) - py * sin(a))
        if 0 < along < long:
            half = wide * (along / (long * .7) if along < long * .7 else (long - along) / (long * .3))
            if across < half: best = max(best, 1 - across / max(half, 1e-6))
    if abs(x) < size * .62 and abs(y - size * (.03 + .07 * abs(x) / size)) < size * .035: best = max(best, .7)
    return best


def cloth_cell(w, h):
    rng, rows = random.Random(41), []
    folds, weave, big = cloud(w, h, 260, 26, rng), cloud(w, h, 5, 5, rng), cloud(w, h, 140, 90, rng)
    tails = (.74, .87, .82, 1.0, .82, .87, .74)
    for y in range(h):
        x_, row = (y / h - .5) * 1.06, []
        i = clamp((x_ / .52 + 1) * 3, 0, 5.999)
        end = 2.35 * lerp(tails[int(i)], tails[int(i) + 1], i % 1)
        side = .52 - abs(x_)
        for x, f, n, b in zip(range(w), folds[y], weave[y], big[y]):
            u = x / w * 2.50 - .12
            border = min(side, end - u, u - .02)
            t = (1.10 - .34 * u / 2.35) * (1 + .20 * f + .05 * n + .07 * b)
            r, g, q, z, gloss, metal = 138 * t, 24 * t, 46 * t, .5 + .15 * f + .06 * n, .88, 0
            sign = crown(x_, 1.36 - u, .60)
            if .045 < border < .085 or sign > 0:
                k = 1 if sign == 0 else .72 + .45 * sign
                r, g, q, z, gloss, metal = 226 * k * (1 + .12 * f), 160 * k * (1 + .12 * f), 62 * k, z + .15 + .3 * sign, .42, .7
            elif border < .045 or border < .10: r, g, q = r * .62, g * .62, q * .70
            row.append((r, g, q, z, gloss, metal))
        rows.append(row)
    return rows


def ramp(stops, t):
    for (a, p), (b, q) in zip(stops, stops[1:]):
        if t <= b: return mix(p, q, (t - a) / (b - a))
    return stops[-1][1]


VIOLET = ((0, (40, 14, 92)), (.22, (88, 32, 176)), (.50, (70, 92, 232)), (.76, (48, 186, 246)), (1, (176, 255, 255)))
FIRE = ((0, (255, 236, 150)), (.25, (255, 204, 84)), (.55, (255, 132, 30)), (.85, (232, 62, 18)), (1, (170, 28, 16)))


def glow_cell(kind, w, h, seed):
    """One facet of a crystal or a flame, foot at the bottom. Its rows also hold what it gives off as light."""
    rng, rows = random.Random(seed), []
    tone, veil, thin = (.62, 1.0, .78, 1.12, .70, .92, 1.06, .84)[seed % 8], cloud(w, h, 26, 60, rng), cloud(w, h, 8, 40, rng)
    for y in range(h):
        t, row = 1 - y / (h - 1), []
        for x, a, b in zip(range(w), veil[y], thin[y]):
            side = min(x, w - 1 - x) / (w * .5)
            if kind == "crystal":
                c = ramp(VIOLET, clamp(t + .10 * a))
                k, edge = tone * (1 + .16 * a + .06 * b), clamp(1 - side / .16) * (.35 + .5 * t)
                c = [q * k + (255 - q * k) * edge * z for q, z in zip(c, (.55, .75, .8))]
                shine = (.10 + .80 * t ** 1.3) * (1 + .25 * a) + .22 * edge
                row.append((*[q * .50 for q in c], .5 + .1 * b, .16 + .06 * a, 0, *[q * min(1, shine) for q in c]))
            else:
                c = ramp(FIRE, clamp(t + .10 * a + .06 * b))
                row.append((*[q * .12 for q in c], .5, .9, 0, *[q * (1.0 if side > .3 else .82 + .6 * side) for q in c]))
        rows.append(row)
    return rows


def hoard_cell(w, h, single):
    """A heap of coins, or one large coin. Gold that glows a little by itself."""
    rng = random.Random(41)
    coins = [(w / 2, h / 2, w * .49, 1)] if single else [(rng.uniform(0, w), rng.uniform(0, h), rng.uniform(9, 13), .45 + .55 * i / 150) for i in range(150)]
    rows = [[(120, 52, 8, .1, .5, .6, 60, 18, 0)] * w for _ in range(h)]
    for cx, cy, r, top in coins:  # later coins lie on earlier ones
        tone = rng.uniform(.86, 1)
        for y in range(max(0, int(cy - r)), min(h, int(cy + r) + 1)):
            for x in range(max(0, int(cx - r)), min(w, int(cx + r) + 1)):
                d = hypot(x - cx, y - cy) / r
                if d > 1: continue
                rim = smoothstep(.62, .74, d) * (1 - smoothstep(.90, 1, d)); k = tone * (.74 + .26 * rim) * (1 - .55 * smoothstep(.90, 1, d)) * (.75 + .25 * top)
                rows[y][x] = (250 * k, 205 * k, 30 * k, top * (.72 + .22 * rim), .34, .6, 140 * k, 104 * k, 4 * k)
    return rows


def pictures(folder):
    """Paints the picture set: color with 2048 pixels, and relief, gloss and glow with 1024."""
    color = [bytearray(SHEET * 3) for _ in range(SHEET)]
    half = SHEET // 2
    relief, gloss, glow, dusk = ([bytearray(fill * half) for _ in range(half)] for fill in (b"\x80\x80\xff", b"\xff\xcc\x00", b"\0\0\0", b"\0\0\0"))
    for kind, (x0, y0, w, h, across, down) in CELLS.items():
        for n in range(across * down):
            left, top = x0 + n % across * w, y0 + n // across * h
            rows = hoard_cell(w, h, kind == "coin") if kind in ("hoard", "coin") else cloth_cell(w, h) if kind == "cloth" else glow_cell(kind, w, h, n) if kind in ("crystal", "flame") else stone_cell(kind, w, h, sum(map(ord, kind)) * 10 + n)
            strong = {"gold": 1.6, "iron": 2.0, "hoard": 2.4, "coin": 2.4, "crystal": 0, "flame": 0, "cloth": 2.2, "wood": 2.6}.get(kind, 4.2)
            for y, row in enumerate(rows):
                color[top + y][left * 3:(left + w) * 3] = bytes(0 if c < 0 else 255 if c > 255 else int(c) for p in row for c in p[:3])
                if y % 2: continue
                up, below = rows[max(0, y - 2)], rows[min(h - 1, y + 2)]
                a, b, c = bytearray(), bytearray(), bytearray()
                for x in range(0, w, 2):
                    p = row[x]
                    nx, ny = (row[max(0, x - 2)][3] - row[min(w - 1, x + 2)][3]) * strong, (up[x][3] - below[x][3]) * strong
                    k = 127 / sqrt(nx * nx + ny * ny + 1)
                    a += bytes((int(128 + nx * k), int(128 + ny * k), int(128 + k)))  # MacPoly reads green as pointing down the picture
                    b += bytes((int(255 * clamp(.35 + p[3] * .85)), int(255 * clamp(p[4])), int(255 * p[5])))
                    if len(p) > 6: c += bytes(int(clamp(q, 0, 255)) for q in p[6:])
                yy, i, j = (top + y) // 2, left // 2 * 3, (left + w) // 2 * 3
                relief[yy][i:j], gloss[yy][i:j] = a, b
                if c: glow[yy][i:j] = c
                if kind == "crystal":  # the same crystals in the dark, weaker and brightest at their tips
                    k = .22 + .78 * smoothstep(.15, 1, 1 - y / h) ** 1.4
                    dusk[yy][i:j] = bytes(int(q * k) for q in c)
    return {name: png(folder / f"{name}.png", rows) for name, rows in (("Dungeon Color", color), ("Dungeon Relief", relief), ("Dungeon Gloss", gloss), ("Dungeon Glow", glow), ("Dungeon Dusk Glow", dusk))}


# ---- The stage: a cave drawn tight around the hall --------------------------------
# Crystals of the kit that stand in the dark, away from the hall: (piece, place, turn, size). The rock around them is painted with their light.
FAR = (("Crystal Large", (-11.7, -2.0, 11.6), 75, .9), ("Crystal Large", (-11.0, -1.3, 1.4), 40, .85), ("Crystal Medium", (-8.8, -1.2, 6.0), 160, .8), ("Crystal Large", (11.9, -1.9, 9.9), 280, .9), ("Crystal Large", (11.3, -1.3, .6), 130, .85),
       ("Crystal Medium", (-11.1, -1.8, 9.7), 30, .9), ("Crystal Small", (-9.3, -1.45, 7.1), 80, 1.3), ("Crystal Small", (-12.6, -1.3, 3.2), 200, 1.5), ("Crystal Medium", (-9.9, -1.15, .6), 120, .8), ("Crystal Small", (-11.9, -1.7, 10.4), 10, 1.4),
       ("Crystal Medium", (11.0, -1.45, 6.6), 200, 1.1), ("Crystal Small", (9.4, -1.3, 7.6), 20, 1.2), ("Crystal Small", (12.4, -1.3, 1.6), 140, 1.6), ("Crystal Medium", (10.2, -1.15, -.8), 60, .8), ("Crystal Small", (12.7, -1.7, 10.6), 300, 1.5))
PILLARS = ((-10.9, 4.9, 1.15, 5), (-13.0, 9.6, 1.0, 6), (-12.2, -2.6, 1.3, 7), (11.6, 3.9, 1.2, 8), (13.0, 8.8, 1.0, 9), (11.9, -4.2, 1.2, 10))


def ground(x, z):
    """Height of the cave floor. Level where the kit stands, then it breaks away towards the edges."""
    out = max(0, z - 6.9, (abs(x) - 8.3) * .55)
    return -1.0 - .62 * out ** .85 if out else -1.0


def cave():
    """The walls: around the back, then straight forward on both sides."""
    m, rng, n = Mesh(), random.Random(77), 46
    path = [(13.9, 15.7 - 2.1 * i) for i in range(8)] + [(13.9 * cos(pi * i / 31), -.7 - 10.4 * sin(pi * i / 31)) for i in range(1, 32)] + [(-13.9, 1.0 + 2.1 * i) for i in range(8)]
    rows = []
    for j in range(9):
        y, row = -4.2 + 1.72 * j, []
        for x, z in path:
            r = 1 - .11 * abs(noise(x * .33, y * .42, z * .33, 5)) - .05 * noise(x * .9, y * 1.1, z * .9, 6) - .012 * j
            row.append((x * r + rng.uniform(-.2, .2), y + rng.uniform(-.35, .35), -.6 + (z + .6) * (r if z < 0 else 1) + rng.uniform(-.2, .2)))
        rows.append(row)
    for j, (a, b) in enumerate(zip(rows, rows[1:])):
        for i in range(len(path) - 1):
            p = [m.point(q) for q in (a[i], a[i + 1], b[i + 1], b[i])]
            for f in (((0, 1, 2), (0, 2, 3)) if (i + j) % 2 else ((0, 1, 3), (1, 2, 3))): m.face(tuple(p[k] for k in f), "rock")
    if m.normal(m.faces[len(path)])[2] < 0: m.faces = [f[::-1] for f in m.faces]
    for x, z, r, seed in PILLARS:  # stalagmites that have met their stalactites
        rows = []
        for j in range(11):
            y = ground(x, z) - .5 + 1.12 * j
            q = r * (.52 + .62 * ((j - 5) / 5) ** 2)
            rows.append([(x + q * (1 + .20 * noise(k * 1.7, y * .8, seed, 3)) * cos(tau * k / 9 + .2 * j), y, z + q * (1 + .20 * noise(k * 1.7, y * .8, seed, 4)) * sin(tau * k / 9 + .2 * j)) for k in range(9)])
        for j, (a, b) in enumerate(zip(rows, rows[1:])):
            for k in range(9):
                p = [m.point(q) for q in (a[(k + 1) % 9], a[k], b[k], b[(k + 1) % 9])]
                for f in ((0, 1, 2), (0, 2, 3)): m.face(tuple(p[c] for c in f), "rock")
    tunnel(m)
    return m


MOUTH, OUT = (-11.0, 7.6), unit((14.4, 0, 13.0))  # where the tunnel opens, and the way out of it


def tunnel_at(right, up, back):
    """A place in the tunnel, as seen by somebody who stands before it."""
    return (MOUTH[0] + OUT[2] * right - OUT[0] * back, ground(*MOUTH) + .05 + up, MOUTH[1] - OUT[0] * right - OUT[2] * back)


def tunnel(m):
    """An outcrop with a tunnel that bends to the left. Its light is around the corner: one sees only the walls it reaches."""
    shape = ((-1.1, 0), (-1.0, .26), (-1.08, .50), (-.82, .68), (-.66, .88), (-.25, .92), (.08, 1.0), (.42, .87), (.76, .82), (.88, .54), (1.08, .30), (1.12, 0))
    rng = random.Random(90)
    def ring(back, shift, w, h, wild=.07):
        return [m.point(tunnel_at(shift + u * w * rng.uniform(1 - wild, 1 + wild), v * h * rng.uniform(1 - wild, 1 + wild) - (.5 if back < 0 or w > 1.5 and v == 0 else 0), back + rng.uniform(-wild, wild))) for u, v in shape]
    inside = [ring(*r) for r in ((0, 0, 1.30, 2.95), (.45, -.04, 1.12, 2.55), (.90, -.20, .98, 2.25), (1.30, -.52, .86, 1.95), (1.65, -1.0, .74, 1.65), (1.95, -1.75, .62, 1.35))]
    outside = [inside[0], ring(-.28, .05, 1.72, 3.45), ring(.35, .1, 2.35, 4.2, .10), ring(1.5, .15, 2.9, 5.2, .10), ring(2.5, .2, 3.3, 6.4, .10)]
    for rows, slot, flip in ((inside, "tunnel", 1), (outside, "rock", 0)):
        for a, b in zip(rows, rows[1:]):
            for i in range(12 - (slot == "rock")):  # the outcrop has no underside
                j = (i + 1) % 12
                for f in ((a[i], a[j], b[j]), (a[i], b[j], b[i])): m.face(f[::-1] if flip else f, slot)
    m.face(tuple(inside[-1][::-1]), "tunnel")
    for k, (right, back, r) in enumerate(((.92, .35, .34), (-.78, .55, .40), (.62, .95, .26), (-.30, 1.0, .17), (.28, .45, .13), (.10, 1.35, .22))): m.join(rough(r, 300 + k, "tunnel", .8), tunnel_at(right, r * .3, back), (k * 23, k * 71, 0))
    for right, back, r, low, high in ((-.55, .95, .17, -.1, .95), (.80, 1.15, .13, -.1, .62), (.30, .80, .15, 2.5, 1.55), (-.38, .55, .12, 2.6, 1.85), (.62, .5, .10, 2.4, 1.75)):  # dripstones, from the floor and from the roof
        foot = [m.point(add(tunnel_at(right, low, back), (r * cos(tau * i / 5), 0, r * sin(tau * i / 5)))) for i in range(5)]; tip = m.point(tunnel_at(right + .03, high, back))
        for i in range(5): f = (foot[(i + 1) % 5], foot[i], tip); m.face(f if high > low else f[::-1], "tunnel")


def crag(m, x0, x1, y0, y1, z0, z1, rough_=.22):
    """A block of rock that stays inside its box. It fills the space behind and below the pieces."""
    size = (x1 - x0, y1 - y0, z1 - z0)
    n = [max(1, round(s / .85)) for s in size]
    def at(k, i, j, side):
        u, v = [q for q in range(3) if q != k]
        t = [0, 0, 0]; t[k], t[u], t[v] = side, i / n[u], j / n[v]
        p = [q + s * w for q, s, w in zip((x0, y0, z0), size, t)]
        out = []
        for q, s, w in zip(p, size, t): out.append(q + (.5 - w) * 2 * min(rough_, s * .2) * (.5 + .5 * noise(p[0] * 1.7, p[1] * 1.7 + q * .3, p[2] * 1.7, 12)) ** 1.2 * 1.3)
        return tuple(out)
    for k in range(3):
        u, v = [q for q in range(3) if q != k]
        for side in (0, 1):
            ids = [[m.point(at(k, i, j, side)) for i in range(n[u] + 1)] for j in range(n[v] + 1)]
            for j in range(n[v]):
                for i in range(n[u]):
                    a, b, c, d = ids[j][i], ids[j][i + 1], ids[j + 1][i + 1], ids[j + 1][i]
                    for f in (((a, b, c), (a, c, d)) if (i + j) % 2 else ((a, b, d), (b, c, d))): m.face(f if (side == 1) == (k != 1) else f[::-1], "rock")


def boulder(m, at, r, seed, squash=.75): m.join(rough(r, seed, "slab", squash), at, (seed * 37 % 50 - 25, seed * 71 % 360, seed * 53 % 40 - 20))


def ground_rock():
    """The floor of broken slabs, boulders on it, and the rock that carries the raised floors of the hall."""
    m, rng = Mesh(), random.Random(78)
    nx, nz, step = 22, 18, 1.42
    knots = [[(-15.4 + 30.8 * i / nx + (rng.uniform(-.42, .42) if 0 < i < nx else 0), -11.4 + 26.4 * j / nz + (rng.uniform(-.42, .42) if 0 < j < nz else 0)) for i in range(nx + 1)] for j in range(nz + 1)]
    for j in range(nz):
        for i in range(nx):
            q = [knots[j][i], knots[j + 1][i], knots[j + 1][i + 1], knots[j][i + 1]]
            cx, cz = sum(p[0] for p in q) / 4, sum(p[1] for p in q) / 4
            if abs(cx) < 7.2 and -8 < cz < 1: continue  # under the hall nobody looks
            dx, dz = cx - MOUTH[0], cz - MOUTH[1]
            if .75 < -dx * OUT[0] - dz * OUT[2] < 3 and abs(dx * OUT[2] - dz * OUT[0]) < 1.6: continue  # the tunnel has its own floor
            parts_ = [q] if rng.random() < .45 else [[q[0], q[1], q[2]], [q[0], q[2], q[3]]] if rng.random() < .5 else [[q[0], q[1], q[3]], [q[1], q[2], q[3]]]
            for poly in parts_:
                a, b = sum(p[0] for p in poly) / len(poly), sum(p[1] for p in poly) / len(poly)
                calm = abs(a) < 8.3 and b < 6.9  # crystals and rubble of the hall stand here
                top, tip = ground(a, b) + (rng.uniform(-.05, .02) if calm else rng.uniform(-.30, .24)), .015 if calm else .075
                lean = (rng.uniform(-tip, tip), rng.uniform(-tip, tip))
                gap = lambda p, by: (p[0] + (a - p[0]) * by, p[1] + (b - p[1]) * by)
                rows = []
                for by, down in ((.045, 1.7), (.045, .10), (.10, 0)):
                    rows.append([m.point((x, top - down + (x - a) * lean[0] + (z - b) * lean[1], z)) for x, z in (gap(p, by) for p in poly)])
                k = len(poly)
                for low, high, slot in ((rows[0], rows[1], "side"), (rows[1], rows[2], "edge")):
                    for c in range(k): e = (c + 1) % k; m.face((low[c], low[e], high[e], high[c]), slot)
                m.face(tuple(rows[-1]), "slab")
    for k, (x, z, r) in enumerate(((-8.4, 6.9, .62), (-7.7, 7.7, .34), (-9.6, 4.9, .80), (-9.0, 3.9, .42), (-9.0, 7.9, .3), (-10.7, 10.2, .85), (-9.4, 9.4, .4), (-2.7, 7.6, .36), (-3.4, 8.3, .24), (3.3, 7.8, .30), (-10.6, 2.3, .5),
                                   (8.2, 5.2, .58), (8.9, 6.1, .32), (7.7, 7.4, .46), (9.9, 4.6, .78), (10.6, 8.7, .85), (9.3, 9.6, .45), (12.2, 5.6, .7), (9.8, 1.4, .55), (8.6, 2.9, .36), (12.0, -.9, .8), (-12.0, .4, .8), (7.5, 1.6, .85), (8.4, .9, .62), (7.6, .1, .9), (6.7, 2.0, .5), (8.2, -1.4, .8), (7.4, -2.8, .95), (-7.6, 1.5, .85), (-6.7, 1.9, .5), (-8.5, .7, .6), (-7.7, -.1, .8), (6.9, 8.6, .26))):
        boulder(m, (x, ground(x, z) + r * .30, z), r, 200 + k)
    for box_ in ((-7.0, -6.04, -1.2, -.07, -6.8, 1.7), (6.04, 7.0, -1.2, -.07, -6.8, 1.7), (-7.4, -6.04, -.2, .93, -6.9, -4.05), (6.04, 7.4, -.2, .93, -6.9, -4.05),
                 (-6.9, -2.06, -1.2, .93, -8.6, -6.04), (2.06, 6.9, -1.2, .93, -8.6, -6.04), (-3.3, 3.0, -1.2, 5.4, -9.9, -8.35), (-3.0, -2.08, -1, 5.1, -8.7, -6.56), (3.0, 6.9, .8, 5.3, -9.6, -8.0),
                 (-8.9, -7.2, -1, 3.2, -3.6, 1.0)): crag(m, *box_)
    return m


BACK = (.010, .012, .030)  # the dark behind the cave, linear
STAGE = 256  # pixels of the stage pictures: four bands of 64 lines, from the top rock, slabs, edges and tunnel


def stage_picture(path, glow):
    """Each band runs from the far dark at the left to clear at the right. Down the band the light of nearby crystals grows."""
    rows = []
    shine = ((0, (.007, .010, .026)), (.35, (.014, .016, .055)), (.7, (.040, .034, .150)), (1, (.070, .085, .300)))
    color = ((.030, .034, .066), (.058, .062, .098), (.088, .095, .145))
    mouth = ((0, (.012, .012, .026)), (.3, (.040, .026, .030)), (.6, (.22, .105, .045)), (.85, (.75, .36, .12)), (1, (1, .62, .26)))
    curve = lambda c: 255 * (12.92 * c if c <= .0031308 else 1.055 * c ** (1 / 2.4) - .055)
    for y in range(STAGE):
        band, t, row = y // 64, y % 64 / 63, bytearray()
        for x in range(STAGE):
            k = smoothstep(0, 1, x / (STAGE - 1))
            if band == 3: c = mix(BACK, ramp(mouth, t), k) if glow else (0, 0, 0)
            elif glow: c = mix(BACK, mul(ramp(shine, t), (1, .55, .9)[band]), k)
            else: c = mul(color[band], k)
            row += bytes(int(clamp(curve(q) + .5, 0, 255)) for q in c)  # no grain: stretched over a wall it would draw lines
        rows.append(bytes(row))
    return png(path, rows)


def stage_uvs(m):
    """Places the corners of the stage on its pictures and leaves one material."""
    lit = [(x, y + .6, z, 2.3 * k if "Medium" in name else 1.5 * k) for name, (x, y, z), _, k in FAR] + [(-4.3, -.6, 4, 2.2), (5.9, -.6, 4, 2.2), (-7.2, -.6, 3.2, 1.6), (0, 2.4, -7.6, 2.0)]
    def place(p, slot):
        clear = smoothstep(16, 13, p[2]) * (smoothstep(11.0, 7.5, p[1]) if slot == "rock" else 1)
        t = sum(.85 * max(0, 1 - length(sub(p, q[:3])) / (q[3] * 2.4)) ** 2 for q in lit)
        if slot == "rock" and p[0] < -7: t += .30 * smoothstep(-6, 4, p[2])  # the moon does not reach this side
        return clear, {"rock": 0, "slab": 1, "side": 0, "edge": 2}[slot], 1 - 1 / (1 + 1.6 * t)
    light, out = tunnel_at(-1.35, .75, 1.6), []
    for n, (f, slot) in enumerate(zip(m.faces, m.slots)):
        if slot == "tunnel":  # painted with the light around the corner: it fades with distance and on faces turned away
            for i in f:
                to = sub(light, m.points[i]); far = length(to)
                t = (.16 + .84 * max(0, dot(m.normal(f), to) / far)) * 1.7 / (1 + (far / 1.15) ** 2.2)
                out += [.99, (194 + 60 * clamp(t)) / STAGE]
            continue
        shade = (n * 7919 % 97 / 97 - .5) * (.24 if slot == "rock" else .10)
        for c, i in enumerate(f):
            u, band, t = place(m.points[i], slot)
            out += [.01 + .98 * u, (band * 64 + 2 + 60 * clamp(t + (shade if band < 3 else 0))) / STAGE]
    m.slots = [0] * len(m.faces)
    m.corner_uvs = lambda: iter(out)
    return m
