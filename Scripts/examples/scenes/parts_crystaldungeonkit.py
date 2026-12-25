"""Pieces of the crystal dungeon kit. Everything snaps on a grid of 2 meters.

How the pieces meet: every wall piece shows its room side at Z = 0 and has its body behind it, down to Z = -THICK.
Where two pieces join (X = -1 and X = 1, or 2 m from a corner) all of them end in the same outline, RIM. Some courses
end there in a joint and others run straight through, so no upright seam gives the grid away.
Floors meet in a joint JOINT below their top. While a piece is built, the slot of a face is the name of its surface.
"""
from kit import *

THICK, JOINT, SINK = .5, .05, .012       # body of a wall, depth of a floor joint, how far end caps stand back
COURSES = (-JOINT, .60, 1.35, 2.15, 2.90, 3.48, 4.0)
THROUGH = {2: .11, 5: .27}       # courses that run through the joint, and how far they stand out there
LIFT = (.22, .11, .11, .10, .07, .27)
BEVEL = (.11, .085, .085, .085, .06, .11)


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


def cushion(m, poly, lift, bevel, to3, open_sides=(), rng=None, slot="stone", steps=2, chip=0.0):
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
    if steps > 1: rings.append(ring(.32, lift * .68, 0))
    rings.append(ring(1, lift, bevel * .22))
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


def mark(m, to3, size=.42, lift=.05, slot="carving", bar=True, sides=(-1, 1)):
    """The sign of the kit: a crown of three shards on a bar. `to3(u, v, w)` lays it on a surface.
    With one side only it is cut at u = 0, so that two pieces together complete it."""
    def kite(foot, angle, long, wide):
        c, s = cos(angle), sin(angle)
        def p(along, across, w): return m.point(to3(foot[0] + s * along + c * across, foot[1] + c * along - s * across, w))
        q = [p(0, 0, 0), p(long * .70, wide, 0), p(long, 0, 0), p(long * .70, -wide, 0)]
        t = p(long * .66, 0, lift)
        for i in range(4):
            if len(sides) == 2 or foot[0] or (i in (0, 1)) == (sides[0] > 0): m.face((q[i], q[(i + 1) % 4], t), slot)
    kite((0, size * .17), 0, size * .83, size * .17)
    for k in sides: kite((k * size * .27, size * .17), k * .30, size * .56, size * .13)
    if bar:  # the ground they grow from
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
            line += [(h * .68, y0 + b * .32), (h, y0 + b), (h, y1 - b), (h * .68, y1 - b * .32)]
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
                cushion(m, poly, lift, b, to3, sides, rng, "carving" if k in (0, 5) else "stone")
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
    mark(m, lambda u, v, d: (u, 1.80 + v, -.175 + d), .46, .05, "iron")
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


FLAGS = (((-1, -1), (-.15, -1), (-.22, -.28), (-1, -.36)), ((-.15, -1), (1, -1), (1, -.42), (-.205, -.42)), ((-1, -.36), (-.22, -.28), (-.22, .40), (-1, .30)),
         ((-.205, -.42), (.42, -.42), (.36, .40), (-.22, .40), (-.22, -.28)), ((.42, -.42), (1, -.42), (1, .22), (.373, .22)), ((-1, .30), (-.22, .40), (-.30, 1), (-1, 1)),
         ((-.22, .40), (.36, .40), (.373, .22), (.62, .22), (.55, 1), (-.30, 1)), ((.62, .22), (1, .22), (1, 1), (.55, 1)))


def slab(m, poly, rng, lift=JOINT, slot="floor", b=.045, steps=2): cushion(m, list(poly), lift, b, flat, (), rng, slot, steps)


def floor_flags():
    m, rng = Mesh(), random.Random(2)
    def cells():
        x = [-1, -.38, .30, 1]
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
    stack(m, [ring8(.50, -JOINT, 1), ring8(.50, .30, 1), ring8(.44, .36, 1), ring8(.43, .52, .5), ring8(.36, .60)])
    stack(m, [ring8(.335, .58), ring8(.35, .64), ring8(.35, 1.22), ring8(.32, 1.27)]); stack(m, [ring8(.31, 1.26), ring8(.335, 1.31), ring8(.325, 2.10), ring8(.30, 2.15)])
    stack(m, [ring8(.29, 2.14), ring8(.315, 2.19), ring8(.31, 2.86), ring8(.28, 2.91)])
    stack(m, [ring8(.36, 2.88), ring8(.38, 2.93), ring8(.38, 3.02), ring8(.35, 3.07)])
    stack(m, [ring8(.31, 3.06), ring8(.33, 3.18, .2), ring8(.44, 3.58, .9), ring8(.52, 3.66, 1), ring8(.52, 3.94, 1), ring8(.47, 4.0, 1)])
    for q in range(4):
        a = q * pi / 2
        def lay(u, v, w): z = .325 + w + v * .275; return (u * cos(a) + z * sin(a), 3.14 + v, -u * sin(a) + z * cos(a))
        mark(m, lay, .34, .05)
    return stout(m)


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
    for a, b in zip(rows, rows[1:]):
        for i in range(6): m.face((a[(i + 1) % 6], a[i], b[i], b[(i + 1) % 6]), "iron")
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
        stone(m, brick(*x, 0, h, *z), .03, "y-", rng, "iron")
    for k in range(3):  # planks
        y0, y1 = .05 + .155 * k, .05 + .155 * (k + 1)
        stone(m, brick(-w + .05, w - .05, y0, y1, d - .05, d), .022, "x- x+", rng, "wood", 0, "z-"); stone(m, brick(-w + .05, w - .05, y0, y1, -d, -d + .05), .022, "x- x+", rng, "wood", 0, "z+")
        for s in (-1, 1): x = sorted((s * w, s * (w - .05))); stone(m, brick(*x, y0, y1, -d + .05, d - .05), .022, "z- z+", rng, "wood", 0, f"x{'-' if s > 0 else '+'}")
    q = [m.point((x * .92, h - .10, z * .9)) for x, z in out]; t = m.point((.05, h + .10, -.02)); m_ = [m.point((x * .5, h + .03, z * .5)) for x, z in out]
    for i in range(4): j = (i + 1) % 4; m.face((q[i], q[j], m_[j], m_[i]), "gold"); m.face((m_[i], m_[j], t), "gold")
    for i in range(7):  # coins on the pile
        a = i * 2.4; c = [(0, 0)] ; r = .062
        coin = Mesh(); stack(coin, [[(r * cos(tau * j / 6), y, r * sin(tau * j / 6)) for j in range(6)] for y in (0, .02)], "gold")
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
    for x in (-w - .03, -.075, w - .10): band(x, x + (.15 if x == -.075 else .13), .09, "iron")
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
        wave = .035 * sin(u * 5.2 + v * 1.2) * (.25 + v) + .05 * v * v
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
    put("Window Wall", -3, 1, -6); put("Archway", 0, 1, -6); put("Broken Wall", 3, 1, -6)
    put("Wall", -6, 0, -3, 90); put("Door Frame", -6, 0, -1, 90); put("Outer Corner", -6, 0, 2, 180)
    put("Wall", 6, 0, -3, -90); put("Window Wall", 6, 0, -1, -90); put("Outer Corner", 6, 0, 2, 90)
    # The nave
    for x, turn in ((-2, 0), (2, 180)):
        put("Pillar", x, 0, -2); put("Ceiling Rib", x, 4, -2, turn)
    put("Pillar", -4, 0, 2); put("Broken Pillar", 4, 0, 2, -60)
    for x in (-3, 3): put("Railing", x, 1, -4)
    for x in (-5, 5): put("Railing", x, 1, -4)
    put("Railing", -1, 0, 2.0)
    # Treasure and light
    put("Crystal Large", 0, 1, -7.1, 10); put("Chest", 0, 1, -4.9); put("Brazier", -2.75, 1, -5, 20); put("Brazier", 2.75, 1, -5, -20)
    put("Brazier", -2.9, 0, 1.2, 40); put("Banner", -5, 4.2, -5.9); put("Banner", 5, 4.2, -5.9); put("Banner", -7, 3.2, 2.1); put("Banner", 7, 3.2, 2.1)
    put("Crystal Large", -4.3, -1, 4.0, 30); put("Crystal Large", 5.9, -1, 4.0, 200); put("Crystal Medium", -2.7, -1, 2.9, 140); put("Crystal Medium", 3.0, -1, 3.0, 80); put("Crystal Small", -6.3, -1, 5.1); put("Crystal Medium", -7.2, -1, 3.2, 250); put("Rubble", -5.4, -1, 5.6, 30); put("Rubble", 5.3, -1, 5.7, 100)
    put("Crystal Medium", 5.2, 0, -.2, 70); put("Crystal Small", 3.3, 0, .5, 40); put("Crystal Small", -5.4, 0, -2.6, 90); put("Rubble", 4.6, 0, -3.1, 20); put("Rubble", 3.5, 1, -5.4, 120); put("Rubble", 3.0, 0, 5.1, 60)
    put("Crystal Small", -1.2, 0, 5.2, 10); put("Railing", -1, 0, 6)
    return out


STEPS = {"Door Frame": ("Door Leaf", HINGE, -62), "Chest": ("Chest Lid", LID, 0), "Brazier": ("Brazier Flame", (0, 1.05, 0), 0)}
