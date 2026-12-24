"""Parts of an old stone smithy. Metres, Y up. Wooden parts lie along local X, because the wood grain runs that way."""
from kit import *
from scenes.parts_product import spline, resample, offset, plate, turned


def upright(m):
    """Lay a mesh built along Y down along X. Turn the object by (0, 0, 90) to stand it up again."""
    return m.bend(lambda x, y, z: (y, -x, z))


def ringed(m, rows, slot=0, smooth=True, caps=True, slots=None):
    """Join closed rings of points, which run counterclockwise seen against the direction of the rows."""
    ids = []
    for k, row in enumerate(rows):
        ids.append([m.point(p) for p in row])
        if k:
            a, b, n = ids[-2], ids[-1], len(row)
            for i in range(n):
                j = (i + 1) % n
                m.face((a[i], a[j], b[j], b[i]), slots(k - 1, i) if slots else slot, smooth)
    if caps:
        m.face(ids[0][::-1], slot)
        m.face(ids[-1], slot)
    return m


def key(p): return tuple(round(c, 7) for c in p)


def lofted_uvs(m, lofts):
    """Give each loft (a list of rings) a band of the UV map of its own, and each other face a small cell at the top."""
    places, bands = {}, len(lofts)
    for b, rows in enumerate(lofts):
        for j, row in enumerate(rows):
            for i, p in enumerate(row): places[key(p)] = (b, i / len(row), j / (len(rows) - 1))
    def uvs():
        cell = 0
        for f in m.faces:
            q = [places.get(key(m.points[i])) for i in f]
            if len(f) > 4 or None in q or len({c[0] for c in q}) > 1:
                n = m.normal(f)
                u, v = frame(n)
                ps = [(dot(m.points[i], u), dot(m.points[i], v)) for i in f]
                x0, y0 = min(p[0] for p in ps), min(p[1] for p in ps)
                size = max(max(p[0] for p in ps) - x0, max(p[1] for p in ps) - y0) or 1
                cx, cy = (cell % 40) / 40, .90 + .025 * (cell // 40)
                cell += 1
                for x, y in ps:
                    yield cx + (x - x0) / size * .02 + .002
                    yield cy + (y - y0) / size * .02 + .002
                continue
            wide = max(c[1] for c in q) - min(c[1] for c in q) > .5
            for b, u, v in q:
                yield (u + 1 if wide and u < .5 else u) * .97 + .01
                yield (b + .02 + .96 * v) * .88 / bands
    m.corner_uvs = uvs
    return m


def round_rect(a, b, ra, rb, corner=6, side=4):
    """Counterclockwise points of a rectangle with half sides a and b and elliptic corners."""
    ra, rb = min(ra, a * .999), min(rb, b * .999)
    out = []
    corners = ((a - ra, b - rb, 0), (-a + ra, b - rb, 1), (-a + ra, -b + rb, 2), (a - ra, -b + rb, 3))
    for k, (cx, cy, q) in enumerate(corners):
        arc = [(cx + ra * cos(pi / 2 * (q + i / corner)), cy + rb * sin(pi / 2 * (q + i / corner))) for i in range(corner + 1)]
        out += arc
        nx, ny, nq = corners[(k + 1) % 4]
        end = (nx + ra * cos(pi / 2 * nq), ny + rb * sin(pi / 2 * nq))
        out += [mix(arc[-1], end, i / side) for i in range(1, side)]
    return out


def curve(points, x):
    """A smooth value between (x, value) pairs."""
    if x <= points[0][0]: return points[0][1]
    for (x0, a), (x1, b) in zip(points, points[1:]):
        if x <= x1:
            t = (x - x0) / (x1 - x0)
            return lerp(a, b, t * t * (3 - 2 * t))
    return points[-1][1]


# ---- Iron ----------------------------------------------------------------
def anvil():
    """London pattern. The horn points along +X, the face is at y = 0.34. Slots: 0 iron, 1 the dark holes."""
    m = Mesh()
    top = .34
    # Feet and waist.
    rows = []
    for y in (0, .003, .022, .041, .0445, .048, .056, .068, .082, .098, .118, .14, .165, .19, .215):
        a = curve([(0, .205), (.044, .203), (.056, .186), (.118, .120), (.15, .112), (.215, .150)], y)
        b = curve([(0, .140), (.044, .138), (.056, .124), (.118, .068), (.15, .060), (.215, .060)], y)
        foot = 1 - smoothstep(.05, .12, y)
        ring = []
        for x, z in round_rect(a, b, .012 + .02 * (1 - foot), .012 + .02 * (1 - foot), 3, 9):
            u, v = x / a, z / b
            z *= 1 - .15 * foot * (1 - smoothstep(.15, .72, abs(u))) * smoothstep(.6, 1, abs(v))
            x *= 1 - .07 * foot * (1 - smoothstep(.15, .72, abs(v))) * smoothstep(.6, 1, abs(u))
            ring.append((x + .0011 * noise(x * 40, y * 40, z * 40, 3), y, z + .0013 * noise(x * 30, y * 30, z * 30, 5)))
        rows.append(ring[::-1])
    lofts = []
    low = [[(p[0] * .985, 0, p[2] * .985) for p in rows[0]]] + [[(p[0], p[1] + (.004 if k == 0 else 0), p[2]) for p in r] for k, r in enumerate(rows)]
    ringed(m, low)
    lofts.append(low)
    # Heel, face, table and horn.
    xs = [-.335, -.333, -.328] + [lerp(-.32, .124, i / 11) for i in range(12)] + [.1262, .1285, .14, .188] + [lerp(.20, .465, i / 13) for i in range(14)] + [.476, .479]
    rows = []
    for x in xs:
        horn = clamp((x - .188) / (.479 - .188))
        up = top if x < .125 else top - .017
        if horn > 0: up = top - .017 + .012 * horn ** 1.6 - .012 * smoothstep(.9, 1, horn)
        up -= .0016 * exp(-((x + .02) / .09) ** 2)
        down = curve([(-.335, .286), (-.30, .280), (-.13, .205), (.0, .185), (.188, .185)], x)
        if horn > 0: down = lerp(.185, top - .032, horn ** .62)
        b = .064 if x < .125 else .060
        if horn > 0: b = .060 * max(0, 1 - horn ** 1.75) ** .72 + .0035
        end = clamp((x + .335) / .008)
        b *= .955 + .045 * end ** .5
        h, mid = (up - down) / 2 * (.96 + .04 * end ** .5), (up + down) / 2
        soft = smoothstep(0, .16, horn)
        ra, rb = lerp(.0045, b, soft), lerp(.0045, h, soft)
        ring = []
        for z, y in round_rect(b, h, ra, rb, 4, 3):
            dent = .0009 * noise(x * 60, y * 60, z * 60, 9) * smoothstep(.5, 1, abs(z) / b)
            chip = .0022 * max(0, noise(x * 55, z * 20, 1, 2) - .35) * (1 - soft) * (1 if y > 0 else 0)
            ring.append((x, mid + y - chip, z + dent))
        rows.append(ring[::-1])
    ringed(m, rows)
    m.join(box(.024, .0006, .024, slot=1), (-.262, top - .0001, .008)).join(cylinder(.0075, .0006, 10, slot=1), (-.302, top - .0001, -.022))
    return lofted_uvs(m, lofts + [rows])


def blade(length_x=.80, wide=.043, thick=.0060, tang=.13):
    """A sword blade with a fuller, still black from the hammer. Its tip points to +X, and it lies flat on y = 0."""
    m, rows = Mesh(), []
    n = 46
    for i in range(n + 1):
        t = i / n
        x = lerp(-tang, length_x, t)
        if x < 0:
            k = smoothstep(-.018, 0, x)
            w, h, f = lerp(.0095 + .003 * (x + tang) / tang, wide, k ** 1.4), lerp(.0036, thick, k), 0
        else:
            s = x / length_x
            w = wide * (1 - .24 * s) * (1 - smoothstep(.86, 1.0, s) ** 1.7 * .97)
            h, f = thick * (1 - .25 * s) * (1 - .55 * smoothstep(.9, 1, s)), smoothstep(.0, .05, s) * (1 - smoothstep(.60, .74, s))
        w += .0007 * noise(x * 26, 3, 0, 4)
        sway = .0016 * sin(x * 5 + 1)
        up = [(-1, 0), (-.93, .32), (-.55, .82), (-.36, 1.0), (-.22, 1 - .42 * f), (0, 1 - .52 * f), (.22, 1 - .42 * f), (.36, 1.0), (.55, .82), (.93, .32), (1, 0)]
        ring = [(x, thick + h * v + .0004 * noise(x * 70, u * 3, 1, 8), sway + w * u) for u, v in up] + [(x, thick - h * v, sway + w * u) for u, v in up[-2:0:-1]]
        rows.append(ring)
    ringed(m, rows)
    return lofted_uvs(m, [rows])


def hammer(kind=0):
    """Slots: 0 steel, 1 ash handle. The handle runs along X, the head stands at x = 0 along Z. It lies on y = 0."""
    m = Mesh()
    r = .024
    rows = []
    shape = [(-.066, .020, .5), (-.063, .0225, .5), (-.040, .0225, .5), (-.030, .018, .4), (-.022, .0245, .16), (.022, .0245, .16), (.030, .0195, .16)]
    shape += [(.052, (.020, .010), .2), (.071, (.0205, .0035), .2), (.073, (.0195, .0020), .2)] if kind == 0 else [(.040, .0225, .5), (.063, .0225, .5), (.066, .020, .5)]
    for z, size, corner in shape:
        a, b = size if isinstance(size, tuple) else (size, size)
        rows.append([(x, y + r, z) for x, y in round_rect(a, b, a * corner, b * corner, 2, 1)])
    ringed(m, rows)
    path = [(-.032 + .39 * i / 22) for i in range(23) if i % 2 == 0]
    rows = []
    for i, x in enumerate(path):
        t = i / 11
        a = curve([(0, .0125), (.1, .0125), (.35, .0105), (.75, .0145), (.96, .0155), (1, .012)], t)
        rows.append([(x, r + .0008 * sin(9 * t) + a * 1.25 * sin(tau * k / 10), -a * .82 * cos(tau * k / 10)) for k in range(10)])
    ringed(m, rows, 1)
    return m


def tongs(long=.50, spread=.05, jaw=0):
    """Blacksmith's tongs that hang from their joint: jaws up, handles down. The joint is at the origin, flat in XY."""
    m = Mesh()
    for s in (-1, 1):
        z = .0045 * s
        path = spline([(s * .010, .115, 0), (s * (.030 + .012 * jaw), .085, 0), (s * (.024 + .016 * jaw), .045, z * .6), (-s * .001, .0, z), (-s * .022, -.05, z * .7), (-s * spread * .8, -.18, 0), (-s * spread, -.34, 0), (-s * spread * .84, -long, 0)], 3)
        n = len(path) - 1
        rows = []
        for i, p in enumerate(path):
            t = i / n
            d = unit(sub(path[min(n, i + 1)], path[max(0, i - 1)]))
            side = (d[1], -d[0], 0)
            a = curve([(0, .0075), (.12, .0065), (.40, .0135), (.5, .0085), (1, .0048)], t)
            b = curve([(0, .008), (.12, .0065), (.40, .0048), (.5, .0055), (1, .0048)], t)
            rows.append([add(p, add(mul(side, a * cos(tau * k / 7)), (0, 0, b * sin(tau * k / 7)))) for k in range(7)])
        ringed(m, rows)
    m.join(cylinder(.0085, .026, 8), (0, 0, -.013), (90, 0, 0))
    return m


def horseshoe():
    """Flat on y = 0, open toward +Z."""
    m, rows, n = Mesh(), [], 20
    for i in range(n + 1):
        a = lerp(-1.02, 1.02, i / n) * pi * .78
        t = abs(2 * i / n - 1)
        r = .058 + .006 * t
        c = (r * sin(a), -r * cos(a) * 1.13)
        d = unit((cos(a), sin(a) * 1.13, 0))
        side = (d[1], -d[0])
        w = lerp(.0125, .0075, t ** 1.5)
        ring = [(w, 0), (w, .007), (w * .7, .0085), (w * .42, .0085), (w * .30, .0055), (w * .02, .0055), (-w * .1, .0085), (-w * .8, .0085), (-w, .0065), (-w, 0)]
        rows.append([(c[0] + side[0] * u, v, c[1] + side[1] * u) for u, v in ring])
    ringed(m, rows)
    # The heels turn up a little.
    if m.normal(m.faces[0])[1] > .5: m.faces = [f[::-1] for f in m.faces]
    return m


def link(long=.036, wide=.0135, r=.0042):
    path = [(wide * cos(a), (long - wide) * (.5 if sin(a) >= 0 else -.5) * 1.0 + wide * sin(a), 0) for a in (tau * (i + .5) / 10 for i in range(10))]
    return tube(path, r * 1.12, 4, closed=True)


def chain(points, scale=1.0):
    """Links along a line of points."""
    m, one = Mesh(), link()
    pitch = .036 * .78 * scale * 1.12
    total = sum(length(sub(b, a)) for a, b in zip(points, points[1:]))
    line = resample(points, max(2, round(total / pitch)))
    for i, p in enumerate(line):
        d = unit(sub(line[min(len(line) - 1, i + 1)], line[max(0, i - 1)]))
        u, v = frame(d)
        if i % 2: u, v = v, mul(u, -1)
        base = len(m.points)
        m.points += [add(p, mul(add(add(mul(u, q[0]), mul(d, q[1])), mul(cross(u, d), q[2])), scale)) for q in one.points]
        for f in one.faces: m.face([base + k for k in f], 0, True)
    return m


def hook(size=.1):
    """An iron S hook that hangs in XY from the origin."""
    s = size
    return tube(spline([(.22 * s, -.12 * s, 0), (.12 * s, .06 * s, 0), (-.08 * s, .02 * s, 0), (0, -.3 * s, 0), (.02 * s, -.6 * s, 0), (.22 * s, -.92 * s, 0), (.0, -1.12 * s, 0), (-.24 * s, -.9 * s, 0)], 3), [.055 * s] * 21 + [.035 * s], 6)


# ---- Wood ----------------------------------------------------------------
def timber(long, high, deep, seed=1, slot=0, twist=.0):
    """A hewn beam along X, centred on the origin, with worn corners and adze marks."""
    m, rows, n = Mesh(), [], max(5, round(long / .19))
    for i in range(n + 1):
        x = lerp(-long / 2, long / 2, i / n)
        ring = []
        for z, y in round_rect(deep / 2, high / 2, .016, .016, 1, 2):
            d = 1 + .035 * noise(x * 7, y * 14, z * 14, seed) + .02 * noise(x * 2, y * 2, z * 2, seed + 4)
            ring.append((x + (.004 * noise(y * 40, z * 40, i, seed) if i in (0, n) else 0), y * d + .010 * noise(x * .9, 0, 0, seed + 9), z * d + .010 * noise(x * .8, 5, 0, seed + 2)))
        rows.append(ring[::-1])
    return ringed(m, rows, slot)


def stump(radius=.27, height=.50):
    """An oak stump for the anvil, along X (see upright). Slots: 0 bark, 1 cut wood, 2 iron."""
    m, n = Mesh(), 46
    levels = [0, .015] + [height * i / 9 for i in range(1, 9)] + [height - .018, height - .004, height]
    def r(a, y):
        flare = .10 * (1 - smoothstep(0, .20, y)) * (1 + .7 * sin(3 * a + 1) * .5 + .3 * sin(5 * a))
        bark = ridged(a * 3.2 + .6 * noise(a * 2, y * 5, 0, 3), y * 2.2, 0, 4, 7)
        lip = 1 - .05 * smoothstep(height - .014, height, y) - .03 * (1 - smoothstep(0, .012, y))
        return radius * (1 + flare + .025 * sin(2 * a + .5) + .018 * sin(3 * a)) * lip - .020 * (1 - bark) * (1 - .55 * smoothstep(height - .06, height, y))
    def wrap(a): return a
    rows = []
    for y in levels:
        row = []
        for i in range(n):
            a = -tau * i / n
            f = i / n
            k = r(a, y)
            if f > .93: k = lerp(k, r(a + tau, y), (f - .93) / .07)
            row.append((k * cos(a), y, k * sin(a)))
        rows.append(row)
    ids = m.grid(rows, True, 0, True)
    rim = rows[-1]
    inner = [[(p[0] * s, height + .0016 * noise(p[0] * s * 60, p[2] * s * 60, 0, 2) - .004 * exp(-((s - 1) / .04) ** 2) - .003 * max(0, noise(p[0] * s * 9, p[2] * s * 9, 0, 6)), p[2] * s) for p in rim] for s in (1, .95, .75, .45, .15)]
    top = m.grid(inner, True, 1, True)
    m.face(top[-1], 1, True)
    for y in (.13, .40):
        band = [max(r(-tau * i / n, y + d) for d in (-.012, 0, .012)) + .004 for i in range(n)]
        band = [sum(band[(i + k) % n] for k in range(-3, 4)) / 7 + .006 for i in range(n)]
        prof = [(-.004, -.019), (.0055, -.018), (.0055, .018), (-.004, .019)]
        rows = [[((band[i] + o) * cos(-tau * i / n), y + v, (band[i] + o) * sin(-tau * i / n)) for i in range(n)] for o, v in prof]
        m.grid(rows, True, 2, True)
        for a in (.6, 1.1, 2.4):
            i = round(a / tau * n)
            m.join(sphere(.0085, 6, 4, 2), ((band[i] + .004) * cos(-a), y, (band[i] + .004) * sin(-a)))
    return upright(m)


def barrel(radius=.29, height=.74, staves=22, fill=.90):
    """Two staves of an open cask along X (see upright), to repeat 11 times round it. Slots: 0 oak, 1 iron, 2 water."""
    m = Mesh()
    def r(y): return radius * (1 - .115 * (2 * y / height - 1) ** 2)
    rng = random.Random(5)
    for k in range(2):
        a0, a1 = -tau * k / staves, -tau * (k + 1) / staves
        g, lift, push = .012, rng.uniform(-.006, .004), rng.uniform(-.0015, .0015)
        rows = []
        for i in range(7):
            y = (height + lift) * i / 6
            q = r(min(y, height)) + push
            line = [(a0 - g, q - .005)] + [(lerp(a0 - g * 1.6, a1 + g * 1.6, j / 2), q) for j in range(3)] + [(a1 + g, q - .005), (a1 + .002, q - .022), (a0 - .002, q - .022)]
            rows.append([(w * cos(a), y, w * sin(a)) for a, w in line])
        ringed(m, rows)
    for y, h in ((.035, .034), (.185, .028), (height - .215, .028), (height - .06, .034)):
        prof = [(-.002, -h / 2), (.0045, -h / 2 + .001), (.0045, h / 2 - .001), (-.002, h / 2)]
        rows = [[((r(y + v) + .002 + o) * cos(-tau * i / 44), y + v, (r(y + v) + .002 + o) * sin(-tau * i / 44)) for i in range(5)] for o, v in prof]
        m.grid(rows, slot=1)
    level = height * fill
    q = r(level) - .012
    m.grid([[(q * s * cos(-tau * i / 44), level, q * s * sin(-tau * i / 44)) for i in range(5)] for s in (1, .6, .2, 0)], slot=2)
    return upright(m)


def teardrop(long, wide, n=36):
    """A bellows board: narrow at x = 0, round at x = long."""
    side = [(0, .035)] + [(long * t, wide * (.16 + .84 * sin(pi / 2 * min(1, t / .66)) ** 1.35) * (1 if t < .66 else sqrt(max(0, 1 - ((t - .66) / .34) ** 2.3)))) for t in (i / 30 for i in range(1, 31))]
    return resample([(x, -y) for x, y in side] + [(x, y) for x, y in reversed(side[:-1])], n)


def bellows(long=.95, wide=.30, open_angle=17):
    """Along X with its nozzle at x = 0 pointing to -X. Slots: 0 oak boards, 1 leather, 2 iron, 3 brass studs."""
    m = Mesh()
    line = teardrop(long, wide)
    n = len(line)
    def lift(x, z, t, out=0.0):
        """A place between the lower board (t = 0) and the upper one (t = 1)."""
        a = open_angle * pi / 180 * t
        return (x * cos(a), .03 + x * sin(a), z)
    board = plate(line, .026, .005)           # outline (x, y) raised along Y or Z, see below
    ys = [p[1] for p in board.points]
    flat = max(ys) - min(ys) < .03
    if not flat: board = Mesh().join(board, rot=(90, 0, 0))
    low = min(p[1] for p in board.points)
    board = board.bend(lambda x, y, z: (x, y - low, z))
    m.join(board, (0, .004, 0))
    c, s = cos(open_angle * pi / 180), sin(open_angle * pi / 180)
    m.join(Mesh().join(board).bend(lambda x, y, z: (x * c - y * s, .03 + x * s + y * c, z)))
    rows, folds = [], 4
    for j in range(folds * 4 + 1):
        t = j / (folds * 4)
        row = []
        for i, (x, z) in enumerate(line):
            a, b = line[i - 1], line[(i + 1) % n]
            d = unit((b[0] - a[0], b[1] - a[1], 0))
            big = smoothstep(.02, .5, x / long)
            fold = .030 * big * (abs(cos(pi * folds * t)) ** .7 - 1) + .004 * noise(i * .5, t * 9, 0, 3) * sin(pi * t)
            p = (x + d[1] * fold, z - d[0] * fold)
            row.append(lift(p[0], p[1], t))
        rows.append(row)
    base = Mesh()
    base.grid(rows, True, 1, True)
    if base.normal(base.faces[n * 8 + 2])[1] and dot(base.normal(base.faces[len(base.faces) // 2 + n // 4]), sub(base.points[base.faces[len(base.faces) // 2 + n // 4][0]], (long * .5, .15, 0))) < 0:
        base.faces = [f[::-1] for f in base.faces]
    m.join(base)
    for i in range(3, n - 2, 2):
        x, z = line[i]
        d = .0035
        m.join(sphere(.0066, 5, 3, 3), (x, .018, z * 1.0 + (d if z > 0 else -d)), scale=(1, 1, .6))
        p = lift(x, z, 1)
        m.join(sphere(.0066, 5, 3, 3), (p[0] - .013 * s, p[1] + .013 * c, z + (d if z > 0 else -d)), scale=(1, 1, .6))
    m.join(tube([(.05, .035, 0), (-.03, .035, 0), (-.13, .035, 0), (-.30, .035, 0), (-.31, .035, 0)], [.040, .036, .026, .019, .022], 12, 2))
    # Handle on the upper board.
    hx = long * .97
    m.join(tube([(hx * c, .05 + hx * s, 0), ((hx + .10) * c, .05 + (hx + .10) * s, 0), ((hx + .20) * c, .05 + (hx + .20) * s, 0)], [.018, .015, .019], 12, 0))
    for k in (.35, .62):
        x = long * k
        w = wide * (.93 if k > .5 else .86)
        m.join(box(.045, .012, w * 1.7, .003, 1, 0).bend(lambda a, b, z: ((x + a) * c - (.026 + b) * s, .03 + (x + a) * s + (.026 + b) * c, z)))
    return m


# ---- Arms on the wall ----------------------------------------------------
def sword(long=.84):
    """A finished sword along X with its tip at +X, flat in XY. Slots: 0 bright steel, 1 dark steel, 2 leather grip, 3 brass."""
    m, rows, n = Mesh(), [], 16
    for i in range(n + 1):
        s = i / n
        x = long * s
        w = .027 * (1 - .32 * s) * (1 - smoothstep(.88, 1, s) ** 1.8 * .98)
        h, f = .0034 * (1 - .4 * s), 1 - smoothstep(.62, .72, s)
        up = [(-1, 0), (-.40, .92), (-.30, 1), (-.18, 1 - .6 * f), (.18, 1 - .6 * f), (.30, 1), (.40, .92), (1, 0)]
        rows.append([(x, -w * u, h * v) for u, v in up] + [(x, -w * u, -h * v) for u, v in up[-2:0:-1]])
    crisp = Mesh()
    ringed(crisp, rows, smooth=False)
    m.join(crisp)
    guard = spline([(.030, .118, 0), (.010, .070, 0), (.0, .0, 0), (.010, -.070, 0), (.030, -.118, 0)], 2)
    m.join(tube(guard, [lerp(.0095, .0066, 1 - abs(2 * i / (len(guard) - 1) - 1)) for i in range(len(guard))], 7, 1))
    m.join(sphere(.0125, 7, 5, 1), (.031, .120, 0)).join(sphere(.0125, 7, 5, 1), (.031, -.120, 0))
    grip = [(-.004 - .15 * i / 18, 0, 0) for i in range(19)]
    m.join(tube(grip, [.0125 * (1 + .18 * sin(pi * i / 18)) + (.0009 if i % 2 else -.0006) for i in range(19)], 9, 2))
    m.join(tube([(-.076, 0, 0), (-.083, 0, 0)], .0162, 9, 3))
    m.join(lathe(turned([(0, -.013), (.017, -.013), (.0265, -.007), (.0285, 0), (.0265, .007), (.017, .013), (0, .013)], steps=1), 16, 1, crease=80), (-.178, 0, 0), (90, 0, 0))
    return m


def shield(radius=.31):
    """A round shield that faces +Z. Slots: 0 red boards, 1 pale boards, 2 iron, 3 rawhide."""
    m = Mesh()
    def dish(x, y): return .045 * (1 - (x * x + y * y) / radius ** 2)
    count, w = 7, 2 * radius / 7
    for k in range(count):
        x0, x1 = -radius + k * w + .0015, -radius + (k + 1) * w - .0015
        rows = []
        for j in range(11):
            v = sin(pi / 2 * (2 * j / 10 - 1))
            row = []
            for i in range(4):
                x = lerp(x0, x1, i / 3)
                y = v * sqrt(max(0, radius ** 2 * .985 - x * x))
                edge = .0035 * (1 if i in (0, 3) else 0)
                row.append((x, y, dish(x, y) - edge + .0008 * noise(x * 40, y * 6, k, 3)))
            rows.append(row)
        ids = [[m.point(p) for p in row] for row in rows]
        for a, b in zip(ids, ids[1:]):
            for i in range(3):
                p = m.points[a[i]]
                q = m.points[b[i + 1]]
                cx, cy = (p[0] + q[0]) / 2, (p[1] + q[1]) / 2
                m.face((a[i], a[i + 1], b[i + 1], b[i]), 0 if (cx * cy > 0) else 1, True)
    ring, tr = [], 48
    prof = [(-.030, .0035), (-.028, .0065), (-.004, .0055), (.006, -.002), (-.002, -.015)]
    rows = [[((radius + o) * cos(tau * i / tr), (radius + o) * sin(tau * i / tr), dish((radius + min(0, o)), 0) + z) for i in range(tr)] for o, z in prof]
    m.grid(rows, True, 3 if False else 2, True, flip=False)
    for i in range(16):
        a = tau * (i + .5) / 16
        m.join(sphere(.0075, 6, 4, 2), ((radius - .016) * cos(a), (radius - .016) * sin(a), .0125), scale=(1, 1, .7))
    boss = lathe(turned([(.105, .0), (.106, .004), (.084, .006)], [(.084, .006), (.078, .012), (.074, .030), (.056, .056), (.030, .070), (.010, .074), (0, .075)], steps=1), 24, 2, crease=50)
    m.join(boss, (0, 0, .038), (90, 0, 0))
    for i in range(8):
        a = tau * i / 8
        m.join(sphere(.0075, 6, 4, 2), (.095 * cos(a), .095 * sin(a), .043))
    return m


# ---- Masonry -------------------------------------------------------------
def fieldstone(w, h, d, rng, m, at, slot):
    """One rough stone that bulges toward +Z from a mortar bed."""
    nx, ny = 4 if w > .2 else 3, 3
    seed = rng.randrange(1000)
    tilt, tilt2 = rng.uniform(-.05, .05), rng.uniform(-.06, .06)
    us = [-1] + [(1 - .030 / w) * (2 * i / (nx - 2) - 1) for i in range(nx - 1)] + [1]
    vs = [-1, -(1 - .030 / h), (1 - .030 / h), 1]
    rows = []
    for j in range(ny + 1):
        v = vs[j]
        row = []
        for i in range(nx + 1):
            u = us[i]
            pu, pv = u * (1 - .06 * v * v), v * (1 - .06 * u * u)
            rim = max(abs(u), abs(v))
            e = 1 if rim < .9 else 0
            x, y = pu * w / 2, pv * h / 2
            j2 = .010 * noise(x * 12, y * 12, seed, 2)
            z = d * e * (.8 + .30 * noise((x + at[0]) * 9, (y + at[1]) * 9, seed, 5) + .15 * noise(x * 26, y * 26, seed, 6)) + (x * tilt + y * tilt2) * e
            row.append((at[0] + x + j2, at[1] + y + .010 * noise(x * 12, y * 12, seed, 3), at[2] + z - .012 * (1 - e)))
        rows.append(row)
    m.grid(rows, slot=slot, smooth=True)


def rubble(width, height, seed=1, opening=None, tones=3, course=.17, long=.30, keep=None):
    """A wall of rough stone in uneven courses, facing +Z, from x = -width/2 and y = 0. opening is (x0, x1, y0, y1).
    Slots: `tones` stones, then mortar."""
    rng, m, y = random.Random(seed), Mesh(), 0.0
    cuts = [opening[2], opening[3]] if opening else []
    while y < height - 1e-6:
        h = course * rng.uniform(.68, 1.35)
        for c in cuts:
            if y < c - 1e-6 and y + h > c - course * .45: h = c - y
        if height - y - h < course * .5: h = height - y
        spans = [(-width / 2, width / 2)]
        if opening and y + h / 2 > opening[2] and y + h / 2 < opening[3]: spans = [(-width / 2, opening[0]), (opening[1], width / 2)]
        for a, b in spans:
            x = a
            while x < b - 1e-6:
                w = long * rng.uniform(.5, 1.45) * (.7 + .3 * h / course)
                if b - x - w < long * .4: w = b - x
                if not keep or keep(x + w / 2, y + h / 2):
                    fieldstone(w - .004, h - .004, rng.uniform(.040, .066), rng, m, (x + w / 2, y + h / 2, 0), rng.randrange(tones))
                x += w
        y += h
    def bed(x0, x1, y0, y1):
        nx, ny = max(1, round((x1 - x0) / 2)), max(1, round((y1 - y0) / 2))
        m.grid([[(lerp(x0, x1, i / nx), lerp(y0, y1, j / ny), -.004 + .004 * noise(i * .9, j * .9, 0, seed)) for i in range(nx + 1)] for j in range(ny + 1)], slot=tones)
    if opening:
        x0, x1, y0, y1 = opening
        bed(-width / 2, x0, 0, height); bed(x1, width / 2, 0, height); bed(x0, x1, 0, y0); bed(x0, x1, y1, height)
    else: bed(-width / 2, width / 2, 0, height)
    return m


BRICK, COURSE, BED = .218, .074, .011


def face_brick(w, h, d):
    """The part of a brick that shows: its face and round edges down into the mortar."""
    m, e = Mesh(), .0075
    out = [m.point(p) for p in ((-w / 2, -h / 2, d / 2 - .010), (w / 2, -h / 2, d / 2 - .010), (w / 2, h / 2, d / 2 - .010), (-w / 2, h / 2, d / 2 - .010))]
    top = [m.point(p) for p in ((-w / 2 + e, -h / 2 + e, d / 2), (w / 2 - e, -h / 2 + e, d / 2), (w / 2 - e, h / 2 - e, d / 2), (-w / 2 + e, h / 2 - e, d / 2))]
    m.face(top)
    for i in range(4): m.face((out[i], out[(i + 1) % 4], top[(i + 1) % 4], top[i]))
    return m


def bricks(m, width, height, rng, place, tone, keep=None, deep=.05, bond=0, mortar=5):
    """Bricks on a flat wall that faces +Z, x from -width/2. place(x, y, z) puts a point in the room, tone(x, y) picks a slot."""
    rows = max(1, round(height / COURSE))
    ch = height / rows
    for r in range(rows):
        shift = BRICK / 2 if (r + bond) % 2 else 0
        x = -width / 2 - shift
        while x < width / 2 - 1e-6:
            a, b = max(x, -width / 2), min(x + BRICK, width / 2)
            x += BRICK
            if b - a < .025: continue
            c, y = (a + b) / 2, (r + .5) * ch
            if keep and not keep(a, b, r * ch, (r + 1) * ch): continue
            one = face_brick(b - a - BED * .5, ch - BED * .5, deep)
            seed, push = rng.randrange(999), rng.uniform(-.004, .004)
            turn = rng.uniform(-.012, .012)
            base = len(m.points)
            for p in one.points:
                q = (p[0], p[1], p[2])
                n = .0022 * noise(q[0] * 45, q[1] * 45, q[2] * 45 + seed, 7)
                m.points.append(place(c + q[0] - q[1] * turn, y + q[1] + q[0] * turn, q[2] + push + n))
            slot = tone(c, y)
            for f in one.faces: m.face([base + i for i in f], slot, False)
    nx, ny = max(1, round(width / 2)), max(1, round(height / 2))
    if not keep:
        m.grid([[place(lerp(-width / 2, width / 2, i / nx), lerp(0, height, j / ny), deep / 2 - .008) for i in range(nx + 1)] for j in range(ny + 1)], slot=mortar)


def flagstones(width, depth, cell=.46, seed=3, tones=4):
    """Worn irregular paving with its top near y = 0, made from the cells round scattered points. Copies side by side fit together. Slots: tones, then earth."""
    rng, m = random.Random(seed), Mesh()
    nx, nz = round(width / cell), round(depth / cell)
    seeds = {}
    nz += nz % 2
    shake = {(i, j): (rng.uniform(-.27, .27), rng.uniform(-.25, .25)) for i in range(nx) for j in range(nz)}
    for i in range(-2, nx + 2):
        for j in range(-2, nz + 2):
            a, b = shake[i % nx, j % nz]
            seeds[i, j] = ((i + .5 + (.5 if j % 2 else 0) + a) * width / nx - width / 2, (j + .5 + b) * depth / nz - depth / 2)
    for (i, j), c in seeds.items():
        if not (0 <= i < nx and 0 <= j < nz): continue
        poly = [(c[0] - 1, c[1] - 1), (c[0] + 1, c[1] - 1), (c[0] + 1, c[1] + 1), (c[0] - 1, c[1] + 1)]
        for a in range(-2, 3):
            for b in range(-2, 3):
                o = seeds.get((i + a, j + b))
                if not o or (a, b) == (0, 0): continue
                mx, my, dx, dy = (c[0] + o[0]) / 2, (c[1] + o[1]) / 2, o[0] - c[0], o[1] - c[1]
                out = []
                for p, q in zip(poly, poly[1:] + poly[:1]):
                    sp, sq = (p[0] - mx) * dx + (p[1] - my) * dy, (q[0] - mx) * dx + (q[1] - my) * dy
                    if sp <= 0: out.append(p)
                    if sp * sq < 0: out.append(tuple(mix(p, q, sp / (sp - sq))))
                poly = out
        line = resample(poly, 20, True)
        # Round the corners.
        for _ in range(0): line = [tuple((line[k - 1][d] + 2 * line[k][d] + line[(k + 1) % 20][d]) / 4 for d in (0, 1)) for k in range(20)]
        line = [(x + .008 * noise(x * 16, y * 16, 0, 4), y + .008 * noise(x * 16, y * 16, 5, 4)) for x, y in line]
        slot, h, sx, sz = rng.randrange(tones), rng.uniform(-.006, .005), rng.uniform(-.012, .012), rng.uniform(-.012, .012)
        area = sum(length((p[0] - c[0], p[1] - c[1], 0)) for p in line) / 20
        rows = []
        for s, y in ((-.005, -.03), (-.007, -.006), (-.020, .0006), (-.5 * area, .001)):
            row = []
            for x, z in line:
                d = length((x - c[0], z - c[1], 0))
                k = max(.02, 1 + s / d)
                x, z = c[0] + (x - c[0]) * k, c[1] + (z - c[1]) * k
                row.append((x, y + h + sx * (x - c[0]) + sz * (z - c[1]) + .0035 * fbm(x * 9, z * 9, 0, 3, 6) - .004 * max(0, noise(x * 3, z * 3, 0, 8)), z))
            rows.append(row)
        ids = m.grid(rows, True, slot, True)
        m.face(ids[-1], slot, True)
        if m.normal(m.faces[-1])[1] < 0:
            k = len(m.faces) - 20 * 3 - 1
            m.faces[k:] = [f[::-1] for f in m.faces[k:]]
    g = Mesh()
    g.join(heightfield(width, depth, lambda x, z: -.016 + .004 * noise(x * 8, z * 8, 0, 2), 4, 4), slot=tones)
    return m.join(g)


# ---- Coal, fire and sparks -----------------------------------------------
def lump(rng, size, m, at, slot, hot=None, detail=2):
    """A broken piece of coal. hot is the slot of its glowing lower side."""
    seed = rng.randrange(10 ** 6)
    one = rock(size, seed, detail, .5, rng.uniform(.65, .9))
    turn = (rng.uniform(0, 360), rng.uniform(0, 360), rng.uniform(0, 360))
    base, start = len(m.points), len(m.faces)
    m.join(one.set(smooth=False), at, turn, slot=slot)
    if hot is not None:
        for k in range(start, len(m.faces)):
            f = m.faces[k]
            y = sum(m.points[i][1] for i in f) / len(f) - at[1]
            if y < size * rng.uniform(-.25, .35): m.slots[k] = hot


def coal_heap(radius, height, count, size, seed=1, squash=.75, hot=0.0):
    """Lumps on a mound at y = 0. Slots: 0 to 1 coal, 2 dull red, 3 orange, 4 yellow. hot is the radius that glows."""
    rng, m = random.Random(seed), Mesh()
    def y(x, z): return height * max(0, 1 - (x / radius) ** 2 - (z / (radius * squash)) ** 2) ** .8
    mound = heightfield(radius * 2, radius * 2 * squash, lambda x, z: y(x, z) - .006, 12, 12, base=None)
    m.join(mound, slot=0)
    if hot:
        for k, f in enumerate(m.faces):
            c = m.points[f[0]]
            d = hypot(c[0], c[2] / squash)
            if d < hot: m.slots[k] = 4 if d < hot * .5 else 3
    for _ in range(count):
        a, r = rng.uniform(0, tau), sqrt(rng.random()) * radius * 1.04
        x, z = r * cos(a), r * sin(a) * squash
        s = size * rng.uniform(.55, 1.35)
        d = r / hot if hot else 9
        if d < 1.15:
            top = rng.choice((0, 1, 2, 2, 3) if d < .55 else (0, 0, 1, 2))
            under = 4 if d < .45 else 3 if d < .85 else 2
            lump(rng, s, m, (x, y(x, z) + s * .30, z), top, under, 3)
        else: lump(rng, s, m, (x, y(x, z) + s * .30, z), rng.randrange(2))
    return m


def spark_burst(count, seed, reach=.5, up=1.0):
    """Bright streaks that fly out of the origin and fall in arcs. Slots: 0 white, 1 yellow, 2 orange."""
    rng, m = random.Random(seed), Mesh()
    for _ in range(count):
        a, rise = rng.uniform(0, tau), rng.uniform(.30, 1.35) * up
        v = rng.uniform(.25, 1) ** 1.2 * reach * 4.6
        vx, vz, vy = cos(a) * cos(rise) * v, sin(a) * cos(rise) * v, sin(rise) * v
        t0 = rng.uniform(.03, .28)
        t1 = t0 + rng.uniform(.010, .038)
        pts = []
        for i in range(3):
            t = lerp(t0, t1, i / 2)
            pts.append((vx * t, vy * t - 4.0 * t * t, vz * t))
        if pts[0][1] < .004 or pts[-1][1] < .004: continue
        r = rng.uniform(.0004, .0009)
        slot = 0 if t0 < .10 else 1 if t0 < .19 else 2
        m.join(tube(pts, [r * .25, r, r * .6], 3, slot, caps=False))
        if rng.random() < .16:
            for _ in range(4):
                d = unit((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1)))
                m.join(tube([pts[-1], add(pts[-1], mul(d, rng.uniform(.006, .018)))], [r * .7, r * .2], 3, slot, caps=False))
    return m


def fir(height, seed=1, tiers=11, points=13):
    """A dark conifer to see from far away."""
    rng, m = random.Random(seed), Mesh()
    for k in range(tiers):
        f = k / tiers
        y, r = height * (.10 + .84 * f), height * .20 * (1 - f) ** .85 + .02
        tip, turn = m.point((0, y + height * .16, 0)), rng.uniform(0, 1)
        ring = []
        for i in range(points * 2):
            a, s = tau * (i + turn) / points / 2, (rng.uniform(.8, 1.15) if i % 2 else rng.uniform(.45, .6)) * r
            ring.append(m.point((s * cos(a), y - (.30 * s if i % 2 else 0), s * sin(a))))
        for i in range(points * 2): m.face((ring[(i + 1) % (points * 2)], ring[i], tip))
    return m
