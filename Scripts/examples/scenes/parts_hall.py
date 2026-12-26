"""The hall around the breaking urn, and the painting on the urn: a hunt of our own, a meander, rays and tongues."""
from kit import *
from scenes.parts_effects import odd, smooth_line
from scenes.parts_places import Pen

BELLY = .25  # Radius of the urn where the hunt runs
AROUND = tau * BELLY
TALL = .74
CLAY, SLIP = (.56, .19, .08), (.035, .022, .02)

# Animals that run to the left, in centimeters: lines through (x, y, width).
STAG = [
    [(6.0, 7.7, 2.5), (8, 7.4, 3.3), (10.5, 7.6, 2.5), (13, 7.7, 3.0), (14.3, 7.3, 2.2)],
    [(6.6, 8, 2.8), (5.4, 9.6, 1.8), (4.7, 10.9, 1.15)],
    [(4.8, 10.9, 1.25), (3.7, 10.6, 1.0), (2.5, 10.05, .55)],
    [(5, 11.2, .55), (5.9, 11.5, .15)],
    [(4.5, 11.2, .36), (4.9, 12.2, .32), (6.0, 12.9, .28), (7.8, 13.1, .12)],
    [(4.8, 12.0, .26), (4.0, 13.1, .1)], [(5.7, 12.7, .26), (5.5, 13.9, .1)], [(6.7, 13.0, .24), (6.9, 14.0, .1)],
    [(6.5, 6.8, 1.9), (4.7, 5.7, 1.05), (3.1, 5.1, .6), (2.0, 3.9, .42), (1.4, 3.4, .62)],
    [(7.1, 6.5, 1.8), (5.8, 4.9, .95), (4.4, 4.0, .55), (3.8, 2.6, .4), (3.3, 2.0, .58)],
    [(13.4, 7.0, 2.8), (14.9, 5.3, 1.35), (16.2, 4.3, .72), (17.9, 3.0, .48), (18.7, 2.8, .62)],
    [(12.8, 6.8, 2.5), (13.8, 4.8, 1.25), (14.9, 3.5, .66), (16.3, 1.9, .44), (17.1, 1.6, .58)],
    [(14.8, 8.1, .9), (15.9, 8.8, .2)]]
HOUND = [
    [(5, 6, 2.2), (7, 5.9, 2.5), (9.5, 6.3, 1.4), (11.6, 6.2, 2.0), (12.4, 5.8, 1.5)],
    [(5.2, 6.3, 1.8), (4.0, 7.3, 1.15)], [(4.1, 7.5, 1.3), (2.8, 7.2, .9), (1.4, 6.75, .48)], [(4.2, 8.0, .7), (5.4, 7.9, .2)],
    [(5, 5.4, 1.3), (3.6, 4.4, .7), (2.2, 4.0, .4), (1.0, 3.5, .46)], [(5.5, 5.1, 1.2), (4.7, 3.7, .62), (3.5, 2.8, .38), (2.4, 2.4, .46)],
    [(12, 5.6, 1.9), (13.3, 4.3, .9), (14.4, 3.5, .5), (15.9, 2.5, .42)], [(11.6, 5.3, 1.7), (12.4, 3.7, .8), (13.4, 2.7, .45), (14.8, 1.5, .42)],
    [(12.6, 6.6, .5), (14, 7.5, .36), (15.2, 8.7, .18)]]


def paint_urn(s):
    """Dark slip on clay. x runs around the belly, y is the height above the foot."""
    pen = Pen(2048, 1024, AROUND, TALL)

    def band(low, high): pen.fill([(-.01, low), (AROUND + .01, low), (AROUND + .01, high), (-.01, high)])

    for low, high in ((0, .055), (.070, .076), (.232, .246), (.254, .258), (.292, .297), (.446, .451), (.459, .463), (.518, .522), (.530, .545), (.605, .628), (.688, .692), (.712, TALL)): band(low, high)
    # Rays that rise from the foot.
    for k in range(28):
        x, w = AROUND * (k + .5) / 28, AROUND / 28
        pen.fill([(x - .43 * w, .084), (x + .43 * w, .084), (x + .07 * w, .222), (x - .07 * w, .222)])
    # Buds on a line below the hunt.
    for k in range(60):
        x = AROUND * (k + .5) / 60
        pen.fill([(x + .0085 * cos(a) * (1 if sin(a) < 0 else .75), .272 + .0125 * sin(a)) for a in (tau * i / 16 for i in range(16))])
    hunt(pen)
    # The meander: one endless line that turns in and out again.
    n, low, high = 26, .469, .512
    step, w = AROUND / n, .0062
    tall = high - low - w
    for k in range(n):
        def at(a, b): return ((k + a) * step, low + w / 2 + b * tall)
        pen.stroke([at(0, 0), at(0, 1), at(.80, 1), at(.80, .32), at(.36, .32), at(.36, .66), at(.56, .66)], w)
        pen.stroke([at(0, 0), at(1, 0)], w)
    # Tongues on the shoulder.
    for k in range(52):
        x, w = AROUND * (k + .5) / 52, AROUND / 52
        if k % 4 == 3: pen.dot((x, .575), .0055)
        else: pen.fill([(x - .33 * w, .555), (x + .33 * w, .555)] + [(x + .36 * w * cos(a), .590 + .008 * sin(a)) for a in (pi * i / 8 for i in range(9))])
    # Leaves on both sides of a stem around the neck. A meter of picture covers half a meter of clay there, so all is drawn wider.
    pen.stroke([(0, .658), (AROUND, .658)], .003)
    for k in range(24):
        x, side = AROUND * (k + .5) / 24, 1 if k % 2 else -1
        line = [(x - .018, .658, .002), (x - .004, .658 + side * .009, .013), (x + .012, .658 + side * .017, .010), (x + .024, .658 + side * .021, .002)]
        smooth = smooth_line(line, 6)
        pen.stroke([p[:2] for p in smooth], [max(.0005, p[2]) for p in smooth])
    return pen.picture(s, "Urn Painting", CLAY, SLIP)


def hunt(pen):
    """Four stags and four hounds, with a small plant between them. Fine lines are scratched through the slip."""
    ground, step = .2975, AROUND / 4
    for k in range(4):
        x = k * step + .004
        for animal, start, size in ((STAG, x, .0103), (HOUND, x + .205, .0102)):
            def at(p, start=start, size=size): return (start + p[0] * size, ground + p[1] * size)
            def scratch(points, width=.0011): pen.stroke([at(p) for p in smooth_line(points, 6)], width, value=0)
            for line in animal:
                smooth = smooth_line(line, 6)
                pen.stroke([at(p) for p in smooth], [max(.0004, p[2] * size) for p in smooth])
            if animal is STAG:
                pen.dot(at((3.95, 10.85)), .0013, 0)
                scratch([(5.4, 8.9), (6.6, 8.6), (7.6, 7.6), (7.5, 6.3)])
                scratch([(12.4, 8.9), (12.0, 7.8), (12.5, 6.5), (13.6, 5.9)])
                for i in range(5): pen.dot(at((8.5 + .82 * i, 8.0 - .12 * abs(i - 2))), .0014, 0)
                for i in range(4): pen.dot(at((8.9 + .82 * i, 7.2)), .0011, 0)
            else:
                pen.dot(at((3.1, 7.4)), .0011, 0)
                scratch([(4.5, 6.9), (5.5, 6.7), (6.3, 5.9), (6.1, 5.0)])
                scratch([(11.2, 7.0), (10.9, 6.2), (11.4, 5.2)])
                scratch([(3.9, 6.6), (4.9, 7.4)], .0016)
        # A small plant, and a star above each hound.
        px = x + .378
        pen.stroke([(px, ground), (px + .001, ground + .055)], .0022)
        for i in range(3):
            for side in (-1, 1): pen.stroke([(px, ground + .014 + .014 * i), (px + side * .006, ground + .020 + .014 * i), (px + side * .013, ground + .028 + .014 * i)], [.001, .0062, .0008])
        pen.stroke([(px + .001, ground + .05), (px + .001, ground + .062), (px + .001, ground + .072)], [.002, .008, .001])
        for i in range(8): pen.dot((x + .300 + .0095 * cos(tau * i / 8), ground + .118 + .0095 * sin(tau * i / 8)), .0026)
        pen.dot((x + .300, ground + .118), .0034)


# ---- The hall ------------------------------------------------------------
def slab(m, corners, depth, cut, slot=0, wear=0.0, seed=0):
    """A stone that shows only its front: a flat face with sloped, slightly worn edges. Corners run counterclockwise, seen from the front."""
    middle = mul(tuple(map(sum, zip(*corners))), 1 / len(corners))
    out = unit(cross(sub(corners[1], corners[0]), sub(corners[2], corners[1])))
    back = [m.point(sub(c, mul(out, depth))) for c in corners]
    front = []
    for i, c in enumerate(corners):
        far = cut * (1 + wear * odd(seed * 17 + i) ** 3)
        front.append(m.point(add(c, mul(unit(sub(middle, c)), far * 1.41))))
    m.face(front, slot)
    for i in range(len(corners)):
        j = (i + 1) % len(corners)
        m.face((back[i], back[j], front[j], front[i]), slot)


def wall(m, wide, tall, block=1.18, course=.53, opening=None, seed=0, tones=2, gap=.008):
    """Stones in rows on the plane z = 0, facing +Z, with x from 0 to `wide`. `opening` is (middle, half width, height where the arch starts)."""
    rows = round(tall / course)
    course = tall / rows
    for r in range(rows):
        low, high = r * course, (r + 1) * course
        ends = [0.0]
        x = -block * (.5 if r % 2 else 0) - .12 * odd(seed + r)
        while x < wide - .25:
            x += block * (.88 + .24 * odd(seed * 7 + r * 31 + len(ends)))
            if x > .25: ends.append(min(x, wide) if x < wide - .25 else wide)
        spans = list(zip(ends, ends[1:]))
        if opening:
            middle, half, start = opening
            reach = half if low < start else sqrt(max(0, half * half - (low - start) ** 2))
            if reach > .05:
                a, b = middle - reach, middle + reach
                spans = [(p, min(q, a)) for p, q in spans if p < a - .02] + [(max(p, b), q) for p, q in spans if q > b + .02]
        for i, (p, q) in enumerate(spans):
            n = seed * 13 + r * 57 + i
            z = .012 * (odd(n) - .5)
            slab(m, [(p + gap, low + gap, z), (q - gap, low + gap, z), (q - gap, high - gap, z), (p + gap, high - gap, z)], .03, .014, int(odd(n + 5) * tones * .999), 2.5, n)


def arch_stones(m, middle, half, start, deep, wide=.36, count=15):
    """The stones around an arch that stands out from the wall, its posts, and the inside of the opening."""
    def at(turn, r, z): return (middle + r * cos(turn), start + r * sin(turn), z)
    z = .09
    for k in range(count):
        a, b = pi * k / count, pi * (k + 1) / count
        key = k == count // 2
        far = half + wide + (.12 if key else 0)
        slab(m, [at(a + .004, half, z + .03 * key), at(a + .004, far, z + .03 * key), at(b - .004, far, z + .03 * key), at(b - .004, half, z + .03 * key)], .12, .012, k % 2, 1.5, 900 + k)
        # The curved underside
        for i in range(2):
            u, v = a + (b - a) * i / 2, a + (b - a) * (i + 1) / 2
            m.face([m.point(at(*p)) for p in ((u, half + .01, z), (v, half + .01, z), (v, half + .01, z - deep), (u, half + .01, z - deep))], 0, True)
    rows = 5
    for side in (-1, 1):
        for r in range(rows):
            low, high = start * r / rows + .006, start * (r + 1) / rows - .006
            x0, x1 = sorted((middle + side * half, middle + side * (half + wide)))
            slab(m, [(x0, low, z), (x1, low, z), (x1, high, z), (x0, high, z)], .12, .012, r % 2, 1.5, 950 + r)
            x = middle + side * (half + .01)
            q = [(x, low, z), (x, high, z), (x, high, z - deep), (x, low, z - deep)]
            m.face([m.point(p) for p in (q[::-1] if side > 0 else q)], 0)
        # A ledge that carries the arch
        x0, x1 = sorted((middle + side * (half - .05), middle + side * (half + wide + .06)))
        slab(m, [(x0, start - .10, z + .05), (x1, start - .10, z + .05), (x1, start + .03, z + .05), (x0, start + .03, z + .05)], .16, .02, 0)


def floor_stones(m, xs, zs, size=1.0, gap=.006, tones=4, skip=lambda x, z: False):
    """A floor of worn slabs whose tops lie at 0 or a hair below, with joints between them."""
    for i in range(*xs):
        for k in range(*zs):
            x, z = (i + (.5 if k % 2 == 0 else 0)) * size, (k + .25) * size
            if skip(x, z): continue
            n, h = (i + 40) * 31 + k + 40, size / 2 - gap
            y, tilt = -.002 - .005 * odd(n + 500), .006 * (odd(n + 900) - .5)
            slab(m, [(x - h, y, z + h), (x + h, y, z + h), (x + h, y + tilt, z - h), (x - h, y + tilt, z - h)], .025, .010, int(odd(n) * tones * .999), 2.5, n)


def fluted(height, drums=4, flutes=16, steps=8):
    """A shaft of stone drums. Its flutes are round hollows between narrow ridges, which are chipped where two drums meet."""
    m, n = Mesh(), flutes * steps

    def ring(y, chips, shrink=0.0):
        w, points = 1.08 - .14 * (y / height) ** 1.2, []
        for k in range(n):
            t, turn = (k % steps + .5) / steps, tau * (k + .5) / n
            hollow = sqrt(1 - min(1, abs(t - .5) / .43) ** 2)
            chip = chips * max(0, odd(k // steps * 7 + round(y * 100) + (k % steps > steps // 2)) - .55) * (1 - hollow)
            r = (.30 - .036 * hollow - chip - shrink) * w
            points.append(m.point((r * cos(turn), y, r * sin(turn))))
        return points

    for d in range(drums):
        low, high = height * (d + .06 * (odd(d) - .5) * (d > 0)) / drums, height * (d + 1 + .06 * (odd(d + 1) - .5) * (d < drums - 1)) / drums
        rows = [ring(low + .002, 0, .012), ring(low + .010, .05), ring(low + .07, 0), ring(high - .07, 0), ring(high - .010, .05), ring(high - .002, 0, .012)]
        for a, b in zip(rows, rows[1:]):
            for k in range(n):
                j = (k + 1) % n
                m.face((a[k], b[k], b[j], a[j]), 0, True)
    return m


def wreath():
    """A laurel wreath in low relief, open at the top, tied at the bottom. It faces +Z and stands 1 cm out."""
    m = Mesh()

    def leaf(at, turn, long, wide):
        c, s_ = cos(turn), sin(turn)
        def p(x, y, z): return m.point((at[0] + x * c - y * s_, at[1] + x * s_ + y * c, z))
        rib = [p(long * t, 0, .003 + .009 * sin(pi * min(1, t * 1.1 + .05))) for t in (0, .3, .65, 1)]
        for side in (1, -1):
            edge = [p(long * t, side * wide * w, 0) for t, w in ((.02, .1), (.3, .5), (.65, .42), (.98, .02))]
            for i in range(3):
                q = (rib[i], rib[i + 1], edge[i + 1], edge[i])
                m.face(q if side > 0 else q[::-1], 0, True)

    for side in (1, -1):
        for k in range(9):
            a = -pi / 2 + side * (.20 + .27 * k)
            at, along = (.105 * cos(a), .105 * sin(a)), a + side * pi / 2
            for lean in (.50, -.50): leaf(at, along + side * lean, .052 - .0018 * k, .021)
            leaf(at, along, .046, .018)
        leaf((0, -.105), -pi / 2 + side * .5, .062, .016)
    for k in range(10):
        a, b = tau * k / 10, tau * (k + 1) / 10
        m.face((m.point((0, -.105, .016)), m.point((.013 * cos(a), -.105 + .013 * sin(a), .002)), m.point((.013 * cos(b), -.105 + .013 * sin(b), .002))), 0, True)
    return m


# How many triangles the larger shards need. Those that are not listed are small already. This holds for the urn in BreakingUrn
# with its 170 pieces, which always breaks along the same lines.
SHARDS = {
    2: 309, 4: 164, 7: 88, 9: 190, 11: 131, 12: 64, 22: 189, 27: 238, 34: 75, 38: 115, 41: 69, 43: 299, 44: 138, 46: 97, 49: 157, 54: 63, 60: 178, 62: 147, 65: 80, 66: 255, 70: 265, 71: 168, 72: 77,
    76: 109, 84: 109, 85: 157, 86: 103, 87: 167, 90: 103, 92: 286, 94: 145, 97: 446, 108: 437, 110: 101, 111: 87, 112: 115, 121: 98, 123: 82, 129: 104, 131: 143, 133: 142, 134: 287, 135: 186, 144:
    189, 146: 180, 148: 206, 150: 66, 152: 64, 153: 151, 156: 232, 159: 136, 160: 208, 163: 353}


def thin_shards(s):
    """A break copies the fine mesh of the urn onto every shard. Half a millimeter of play saves most of it and cannot be seen."""
    jobs = [("Urn", 2600)] + [(f"Urn Piece {n}", count) for n, count in SHARDS.items()]
    for i in range(0, len(jobs), 10):
        s.tool("build_steps", label="Lighter Shards", steps=[{"op": "mesh.reduce", "id": name, "triangles": count, "symmetric": False} for name, count in jobs[i:i + 10]])
