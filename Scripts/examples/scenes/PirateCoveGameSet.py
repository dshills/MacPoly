"""A low-poly pirate cove: a set of game assets, shown in a bright lagoon.

Every prop is one object with its origin at the foot, detail levels and a collision shape. All of them share one small
palette picture, so an engine draws the set with one material (plus one for lantern glow and one for the water)."""
from kit import *
from scenes.parts_studio import camera
from scenes.parts_piratecovegameset import *

SUN = (-16.0, 20.0, 19.5)
# The shore, from the far left round the front to the right. Land lies on its left and in front.
SHORE = ((-30, -31), (-14, -27), (-8.8, -21), (-7.6, -14.5), (-6.6, -9), (-5.0, -4.6), (-4.6, -1.0), (-3.6, 2.4), (-.8, 4.7), (3.2, 5.6), (7.4, 5.9), (11.0, 7.6), (15.5, 11.5), (22, 17), (34, 24))
PADS = (((-9.6, -4.2), 4.0, .95), ((-9.2, -12.2), 2.4, 1.15), ((-13.6, -8.6), 2.6, 1.8), ((-14.6, -15.2), 2.8, 4.3))
SKULL, ARCH = (-1.5, 0, -28.5), (17.0, 0, -20.0)
SIZE = .93
SHIP, HEADING = (5.5, 0, -5.8), 37.0


def curve(points, steps=6):
    p, out = [tuple(2 * a - b for a, b in zip(points[0], points[1])), *points, tuple(2 * a - b for a, b in zip(points[-1], points[-2]))], []
    for a, b, c, d in zip(p, p[1:], p[2:], p[3:]):
        for k in range(steps):
            t = k / steps
            out.append(tuple(.5 * (2 * b[i] + (c[i] - a[i]) * t + (2 * a[i] - 5 * b[i] + 4 * c[i] - d[i]) * t * t + (3 * b[i] - a[i] - 3 * c[i] + d[i]) * t ** 3) for i in range(2)))
    return out + [points[-1]]


STAGE = (0, -15, 33, 27.5)  # the round base of the set: middle x and z, half width and half depth
LINE = curve(SHORE)
LAND = LINE + [(60, 24), (60, 60), (-60, 60), (-60, -31)]
_shore = {}


def shore(x, z):
    """Meters inland, negative in the water."""
    key = (round(x, 3), round(z, 3))
    if key not in _shore:
        best, inside = 1e9, False
        for (ax, az), (bx, bz) in zip(LINE, LINE[1:]):
            dx, dz = bx - ax, bz - az
            t = clamp(((x - ax) * dx + (z - az) * dz) / (dx * dx + dz * dz))
            best = min(best, (x - ax - dx * t) ** 2 + (z - az - dz * t) ** 2)
        for (ax, az), (bx, bz) in zip(LAND, LAND[1:] + LAND[:1]):
            if (az > z) != (bz > z) and x < ax + (z - az) * (bx - ax) / (bz - az): inside = not inside
        _shore[key] = (1 if inside else -1) * sqrt(best) + .45 * noise(x * .30, z * .30, 0, 5)
    return _shore[key]


def ground(x, z):
    s = shore(x, z)
    if s < 0: return max(-3.4, .155 * s - .034 * s * s + .06 * noise(x * .8, z * .8, 0, 8) * smoothstep(0, -2, s))
    y = .95 * (1 - exp(-s / 3.6)) + .10 * noise(x * .5, z * .5, 0, 3) * smoothstep(1, 4, s)
    y += 3.4 * smoothstep(8.6, 5.2, hypot((x + 15.8) * .85, z + 16.0)) * smoothstep(.5, 3.5, s)
    y += 1.2 * smoothstep(7.5, 12, s) * smoothstep(4, -2, z)
    for (a, b), r, h in PADS:
        k = smoothstep(r * 1.5, r * .85, hypot(x - a, z - b))
        y = lerp(y, h, k)
    return y


def rim(x, z): return hypot((x - STAGE[0]) / STAGE[2], (z - STAGE[1]) / STAGE[3])


def round_grid(rng, cell, shake):
    """Uneven triangles that end in a clean ellipse. Returns points (x, z) and faces."""
    cx, cz, a, b = STAGE
    nx, nz, points, faces = ceil(a / cell) + 1, ceil(b / cell) + 1, {}, []
    for j in range(-nz, nz + 1):
        for i in range(-nx, nx + 1):
            x, z = cx + i * cell, cz + j * cell
            k, near = rim(x, z), cell / min(a, b)
            if k > 1 + near: continue
            if k > 1 - near * .55: x, z = cx + (x - cx) / k, cz + (z - cz) / k
            else: x, z = x + rng.uniform(-shake, shake) * cell, z + rng.uniform(-shake, shake) * cell
            points[i, j] = (x, z)
    for i, j in points:
        q = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
        if (i + j) % 2: tris = ((0, 3, 2), (0, 2, 1))
        else: tris = ((0, 3, 1), (1, 3, 2))
        for f in tris:
            f = [q[k] for k in f]
            if not all(k in points for k in f): continue
            (ax, az), (bx, bz), (dx, dz) = (points[k] for k in f)
            if (bz - az) * (dx - ax) - (bx - ax) * (dz - az) > .02: faces.append(f)
    return points, faces


def skirt(m, low, slot):
    """Close the outer edge of the set down to one height."""
    use = {}
    for f in m.faces:
        for a, b in zip(f, f[1:] + f[:1]): use.setdefault((min(a, b), max(a, b)), []).append((a, b))
    foot = {}
    for (a, b), found in use.items():
        if len(found) > 1 or min(rim(m.points[k][0], m.points[k][2]) for k in (a, b)) < .985: continue
        a, b = found[0]
        for k in (a, b): foot.setdefault(k, m.point((m.points[k][0], low, m.points[k][2])))
        m.face((b, a, foot[a], foot[b]), slot)
    part_corners(m)


def seabed(s):
    """Sand on the beach and under the shallows, grass and rock behind it."""
    rng, m, ids = random.Random(3), Mesh(), {}
    points, faces = round_grid(rng, 1.42, .30)
    for f in faces:
        if max(ground(*points[k]) for k in f) < -2.3: continue
        for k in f:
            if k not in ids: ids[k] = m.point((points[k][0], ground(*points[k]), points[k][1]))
        p = [m.points[ids[k]] for k in f]
        x, y, z = (sum(q[k] for q in p) / 3 for k in range(3))
        f = [ids[k] for k in f]
        k, up, patch = shore(x, z), abs(m.normal(f)[1]), noise(x * .35, z * .35, 0, 12)
        if k < .55 + .3 * patch: slot = ("wet", .50 + .10 * smoothstep(-3, 0, k) + rng.uniform(-.05, .05)) if k > -.6 else ("sand", .50 + .10 * patch + rng.uniform(-.07, .07))
        elif up < .74: slot = ("stone", .52 + rng.uniform(-.08, .08))
        elif k > 6.2 + 2.2 * patch and z < 5 and hypot(x + 9.6, z + 2) > 4.6: slot = ("grass", .46 + .14 * patch + rng.uniform(-.06, .06))
        else: slot = ("sand", .58 + .12 * patch + rng.uniform(-.05, .05))
        m.face(f, slot)
    skirt(m, -4.2, ("stone", .5))
    asset(s, "Beach", m, up=.06, rise=0, vary=.02, flat=1)


def depth_tone(x, z):
    d = -ground(x, z)
    near = clamp(.02 + .24 * clamp(d / .9) + .30 * smoothstep(.5, 3.3, d) + .12 * smoothstep(-2, -20, z) * smoothstep(1, 3, d))
    return lerp(near, 1.0, smoothstep(.62, 1.0, rim(x, z)) * smoothstep(-18, -32, z) * smoothstep(1, 3, d))


def lagoon(s):
    """Clear at the shore and deep farther out. The color changes from point to point and from face to face."""
    rng, m, ids = random.Random(6), Mesh(), {}
    points, faces = round_grid(rng, 1.85, .34)
    for f in faces:
        if min(ground(*points[k]) for k in f) > .10: continue
        for k in f:
            if k not in ids: ids[k] = m.point((points[k][0], rng.uniform(-.03, .03), points[k][1]))
        f = [ids[k] for k in f]
        m.face(f, ("sea", .5))
    skirt(m, -4.2, ("sea", .7))
    asset(s, "Lagoon", m, vary=.03, flat=1, tone=lambda x, y, z: depth_tone(x, z) if y > -1 else .66)


def ribbon(m, path, width, y, closed=True, gaps=(), slot=("foam", .6), rng=None):
    """A flat band of foam along points on the water."""
    n, made = len(path), {}
    def side(k):
        a, b = path[(k - 1) % n if closed else max(0, k - 1)], path[(k + 1) % n if closed else min(n - 1, k + 1)]
        d = hypot(b[0] - a[0], b[1] - a[1]) or 1
        w = width * (.62 + .55 * abs(noise(path[k][0] * 1.7, path[k][1] * 1.7, 0, 44)) * 2) / 2
        nx, nz = (b[1] - a[1]) / d * w, -(b[0] - a[0]) / d * w
        return (path[k][0] + nx, y, path[k][1] + nz), (path[k][0] - nx, y, path[k][1] - nz)
    def pair_at(k):
        if k not in made: made[k] = [m.point(p) for p in side(k)]
        return made[k]
    for i in range(n if closed else n - 1):
        if any(a <= i / n < b for a, b in gaps): continue
        (a, b), (c, d) = pair_at(i), pair_at((i + 1) % n)
        f = [a, b, d, c]
        m.face(f if m.normal(f)[1] > 0 else f[::-1], slot)


def contour(level, x0, x1, z0, z1, c):
    """Lines where the shore distance has one value, joined to paths."""
    links = {}
    nx, nz = int((x1 - x0) / c), int((z1 - z0) / c)
    v = {(i, j): shore(x0 + i * c, z0 + j * c) - level for i in range(nx + 1) for j in range(nz + 1)}
    def cut(p, q):
        t = v[p] / (v[p] - v[q])
        return (p, q) if p < q else (q, p), (x0 + (p[0] + (q[0] - p[0]) * t) * c, z0 + (p[1] + (q[1] - p[1]) * t) * c)
    place = {}
    for i in range(nx):
        for j in range(nz):
            for t in (((i, j), (i + 1, j), (i + 1, j + 1)), ((i, j), (i + 1, j + 1), (i, j + 1))):
                hits = [cut(t[k], t[(k + 1) % 3]) for k in range(3) if (v[t[k]] < 0) != (v[t[(k + 1) % 3]] < 0)]
                if len(hits) == 2:
                    for key, p in hits: place[key] = p
                    links.setdefault(hits[0][0], []).append(hits[1][0]); links.setdefault(hits[1][0], []).append(hits[0][0])
    paths, seen = [], set()
    for start in sorted(links, key=lambda k: len(links[k])):
        if start in seen: continue
        path, here = [], start
        while here is not None:
            seen.add(here); path.append(place[here])
            here = next((k for k in links[here] if k not in seen), None)
        if len(path) > 8:
            path = [tuple(sum(q[k] for q in path[max(0, i - 2):i + 3]) / len(path[max(0, i - 2):i + 3]) for k in (0, 1)) for i in range(len(path))]
            paths.append(path[::3])
    return paths


def foam(s, rings):
    rng, m = random.Random(9), Mesh()
    for level, w, keep in ((-.25, .34, 2.0), (-1.25, .17, .12), (-2.6, .11, -.16)):
        for path in contour(level, -14, 22, -27, 16, .6):
            run = []
            for p in path + [None]:
                if p and (noise(p[0] * .45, p[1] * .45, level, 70) < keep): run.append(p); continue
                if len(run) > 3: ribbon(m, run, w, .045, False)
                run = []
    for x, z, r, stretch, turn in rings:
        a0 = turn * pi / 180
        for k, (grow, w) in enumerate(((1.0, .28), (1.0 + .55 / r ** .6, .13))):
            n = max(14, round(r * 7 * max(1, stretch) ** .5))
            path = []
            if any(rim(x + g, z) > .97 for g in (-r, r)): continue
            for i in range(n):
                a = tau * i / n
                if stretch > 1.4: a += .30 * sin(2 * a)  # more points at the ends
                q = r * grow * (1 + .11 * noise(cos(a) * 1.1 + x, sin(a) * 1.1 + z, 0, 21) * 2)
                px, pz = q * cos(a), q * sin(a) * stretch
                path.append((x + px * cos(a0) + pz * sin(a0), z - px * sin(a0) + pz * cos(a0)))
            start = rng.random()
            gaps = () if k == 0 else [((start + g) % 1, (start + g) % 1 + rng.uniform(.12, .22)) for g in (0, .34, .66)]
            ribbon(m, path, w * min(1.3, .7 + r * .15), .05 + .004 * k, True, gaps)
    for i in range(90):  # small glints and wavelets on open water
        x, z = rng.uniform(-4, 30), rng.uniform(-36, 10)
        if rim(x, z) > .93 or ground(x, z) > -.9 or hypot(x - SHIP[0], z - SHIP[2]) < 5: continue
        l, w = rng.uniform(.35, 1.1), rng.uniform(.03, .06)
        path = [(x + (q - .5) * l, z + .12 * l * sin(pi * q)) for q in (0, .33, .66, 1)]
        ribbon(m, path, w * 1.6, .05, False, slot=("foam", .15))
    asset(s, "Foam", m, up=0, rise=0, vary=.03)


def layers(y, x, z): return .17 * sin(y * 3.3 + 1.1 * noise(x * .2, z * .2, 0, 14)) + .11 * sin(y * 7.1 + x * .15)


def paint_rock(m, seed, green=5.0, dark=None, stone="stone", grass="grass"):
    """dark(x, y, z) gives 1 deep inside a cave and 0 outside."""
    rng = random.Random(seed)
    m.slots = []
    for f in m.faces:
        x, y, z = (sum(m.points[i][k] for i in f) / 3 for k in range(3))
        up, dent = m.normal(f)[1], .5 + .5 * sin(y * 3.3 + 1.1 * noise(x * .2, z * .2, 0, 14))
        cave = dark(x, y, z) if dark else 0
        if up > .55 and y > green + .5 * noise(x * .4, z * .4, 0, 9): m.slots.append((grass, .42 + rng.uniform(-.07, .08)))
        elif y < .40: m.slots.append((stone, .26 + rng.uniform(-.05, .05)))
        else: m.slots.append((stone, lerp(.48 + .20 * dent + .10 * noise(x * .4, y * .4, z * .4, 6) + rng.uniform(-.04, .04), .02, cave)))
    return m


# Two weathered hollows and a cleft: (middle, radii, tilt in degrees). They are uneven, so the face is found late.
HOLLOWS = (((-2.15, 5.55, 3.3), (1.30, .95, 1.9), 12), ((1.95, 5.75, 3.2), (1.02, 1.12, 1.8), -14), ((-.05, 3.95, 4.1), (.42, .72, 1.5), 8))


def hollow(x, y, z):
    best = 1e9
    for (cx, cy, cz), r, tilt in HOLLOWS:
        a = tilt * pi / 180
        dx, dy = x - cx, y - cy
        best = min(best, ball((dx * cos(a) + dy * sin(a), dy * cos(a) - dx * sin(a), z - cz), (0, 0, 0), r))
    return best


def sea_cave(x, y, z): return ball((x + .12 * y, max(y, -.2), z), (.3, -.2, 3.6), (2.7, 2.35, 4.6))


def headland(x, y, z):
    """A broad island of stepped cliffs with one tall dome, below 0 inside."""
    p = (x, y, z)
    d = soft(ball(p, (0, 3.4, -1.2), (5.0, 6.0, 4.7)), ball(p, (-1.2, -.6, -1.8), (13.2, 4.6, 6.2)), 1.6)
    d = soft(d, ball(p, (-7.4, 1.6, -1.8), (4.6, 5.0, 4.4)), 1.5)
    d = soft(d, ball(p, (6.6, .9, -1.4), (4.4, 4.2, 4.2)), 1.4)
    d = soft(d, ball(p, (11.4, -.2, -.4), (3.4, 2.2, 2.8)), 1.0)
    d = soft(d, ball(p, (-12.2, -.2, -.6), (2.8, 2.6, 2.8)), 1.0)
    step = (y + .5 * noise(x * .22, z * .22, 0, 52)) / 2.15  # cliffs that step back over ledges
    d += .85 * ((step - floor(step)) ** 2 - .4) * smoothstep(.3, 1.2, y)
    return d + .45 * layers(y, x, z) + .55 * noise(x * .34, y * .3, z * .34, 31)


def cliff(x, y, z): return max(headland(x, y, z), -hollow(x, y, z), -sea_cave(x, y, z))


def face_of(x, y):
    """How far the cliff reaches to the front at one place."""
    z = 7.0
    while z > -4 and headland(x, y, z) > 0: z -= .12
    return z


def top_of(x, z):
    y = 11.0
    while y > 0 and headland(x, y, z) > 0: y -= .08
    return y


def skull_rock():
    """A headland worn by the sea, with a cave that the water runs into. Its hollows look like a skull only by accident."""
    dark = lambda x, y, z: max(.62 * smoothstep(.35, -.1, hollow(x, y, z) - .18) * smoothstep(4.6, 2.4, z), smoothstep(.4, -.1, sea_cave(x, y, z) - .2) * smoothstep(4.6, 1.2, z))
    m = paint_rock(nets(cliff, (-16.5, -1.6, -8.4), (15.5, 10.4, 6), 1.03, 5, .07), 5, 3.3, dark, "farstone", "fargrass")
    rng = random.Random(77)  # vines that hang over the ledges
    for x, y, l in ((-3.3, 8.0, 2.4), (-2.5, 8.2, 1.9), (3.1, 7.9, 2.6), (3.8, 6.9, 2.2), (-5.4, 5.8, 2.6), (-6.3, 6.1, 3.2), (-8.3, 6.0, 2.5), (-9.4, 5.0, 2.2), (.5, 8.9, 1.5), (8.7, 4.1, 2.0)):
        n, out, ids = 5, -9, []
        for k in range(n + 1):
            v = y - l * k / n
            out = max(out - .25, face_of(x, v) + .10)
            w = (.34 + .16 * (k % 2)) * (1 - .75 * (k / n) ** 2)
            ids.append([m.point((x + s * w + .10 * sin(k * 1.7 + x), v, out + .05 * (s == 0))) for s in (-1, 0, 1)])
        for a, b in zip(ids, ids[1:]):
            for k in (0, 1): m.face((b[k], b[k + 1], a[k + 1], a[k]), ("fargrass", .34 + .16 * k + rng.uniform(-.07, .07)))
    return m


FALL = (6.1, 4.3)  # where the waterfall leaves its ledge: x and height, in the space of the rock


def waterfall():
    """Falling water in strips of different brightness, with foam where it lands. Its origin is the pool."""
    m, rng, rows, out = Mesh(), random.Random(4), [], -9
    x0, top = FALL
    n, cols = 9, 5
    foot = max(face_of(x0, .3), face_of(x0, 1.2)) + .35
    for k in range(n + 1):
        v = top * (1 - k / n)
        out = max(out + .02, face_of(x0, v) + .16) if k else face_of(x0, top) - .5
        w = .62 + .34 * (k / n)
        rows.append([m.point(((c / cols - .5) * 2 * w + rng.uniform(-.04, .04), v + (.25 if k == 0 else 0) + .02, out - foot + .10 * (c % 2))) for c in range(cols + 1)])
    shade = [(.25, .75, .45, .9, .35)[c] for c in range(cols)]
    for a, b in zip(rows, rows[1:]):
        for c in range(cols): m.face((b[c], b[c + 1], a[c + 1], a[c]), ("cloud", shade[c] + rng.uniform(-.12, .1)))
    for k in range(6): m.join(blob(rng.uniform(.24, .42), "cloud", .7, k, 0, .10, (1.2, .7, 1)), (-1.05 + .42 * k, .06, out - foot + rng.uniform(.05, .4)))
    return m, foot


def side_arch():
    def f(x, y, z):
        q = hypot(x * .92, (y + .4) * .80) - 3.4
        d = hypot(q, z) - (1.35 + .16 * y - .10 * x)
        d = soft(d, ball((x, y, z), (-4.6, .3, .2), (2.5, 3.0, 2.2)), 1.0)
        d = soft(d, ball((x, y, z), (4.9, .5, 0), (2.3, 4.6, 2.1)), 1.0)
        return d + layers(y, x, z) * .8 + .5 * noise(x * .4, y * .4, z * .4, 77)
    return paint_rock(nets(f, (-8, -1.6, -3.6), (8, 7.6, 3.6), .92, 8, .08), 8, 4.6, None, "farstone", "fargrass")


def sea_stack():
    def f(x, y, z):
        d = ball((x - .10 * y, y, z), (0, 2.2, 0), (1.5 - .06 * y, 4.2, 1.4))
        return soft(d, ball((x, y, z), (.8, .1, .4), (2.1, 1.0, 1.7)), .7) + layers(y, x, z) + .3 * noise(x * .7, y * .5, z * .7, 13)
    return paint_rock(nets(f, (-3.4, -1.4, -3), (4, 7, 3), .68, 9), 9, 5.2)


def rocks(s):
    asset(s, "Skull Rock", skull_rock(), SKULL, 0, rise=.10)
    fall, foot = waterfall()
    asset(s, "Waterfall", fall, (SKULL[0] + FALL[0], 0, SKULL[2] + foot), 0, up=0, rise=0, vary=.02)
    asset(s, "Rock Arch", side_arch(), ARCH, -24, rise=.12)
    asset(s, "Sea Stack", sea_stack(), (21.5, 0, -30), 20, 1.1, rise=.12)
    copy(s, "Sea Stack", "Sea Stack 2", 10.6, -29.5, 160, .62, y=0)
    asset(s, "Palm Rock", boulder(1.25, 21, "stone", .52, 2, .8, "grass"), (13.8, -.35, .3), 30, 1.0)
    asset(s, "Beach Rock", boulder(.62, 33, "stone", .50), (6.9, ground(6.9, 6.6) - .08, 6.6), 20)
    for i, (x, z, turn, k) in enumerate(((8.0, 6.3, 120, .62), (-4.5, 5.2, 200, .85), (-5.9, -10.6, 60, 1.5), (-5.6, -8.6, 250, .9), (-7.4, 1.2, 80, .7), (15.2, 1.1, 150, .9), (3.9, -14.5, 300, 1.3), (-2.4, 3.1, 10, .55), (9.3, 7.4, 310, .4), (-3.2, -15.5, 100, 1.2))):
        copy(s, "Beach Rock", f"Beach Rock {i + 2}", x, z, turn, k, y=-.18 * k if ground(x, z) < 0 else None)
    for i, (x, z, turn, k) in enumerate(((-11.7, -11.9, 100, .9), (-16.4, -10.6, 220, 1.1), (-17.4, -4.0, 10, 1.2))): copy(s, "Palm Rock", f"Palm Rock {i + 2}", x, z, turn, k, sink=.25)


# ---- Placing ---------------------------------------------------------------------
def put(s, name, mesh, x, z, turn=0.0, scale=1.0, sink=.03, y=None, **more):
    return asset(s, name, mesh, (x, ground(x, z) - sink if y is None else y, z), turn, scale, **more)


def copy(s, source, name, x, z, turn=0.0, scale=1.0, sink=.03, y=None, tilt=(0, 0)):
    s.instance(source, name, (x, ground(x, z) - sink if y is None else y, z), (tilt[0], turn, tilt[1]), scale)
    s.copies.setdefault(source, []).append(name)
    return name


def jetty(s):
    """Straight pieces and bends snap together. A bend turns the other way when it is laid from its far end."""
    x, z, a, counts = -5.6, .15, 97.0, {}
    make = {"Jetty Straight": jetty_straight, "Jetty Bend": jetty_bend, "Jetty End": jetty_end}
    ends = []
    for kind, way in (("Jetty Straight", 1), ("Jetty Bend", 1), ("Jetty Bend", -1), ("Jetty Straight", 1), ("Jetty Bend", 1), ("Jetty End", 1)):
        n = counts[kind] = counts.get(kind, 0) + 1
        r, q = a * pi / 180, TURN * pi / 180
        ex, ez = BEND * (1 - cos(q)), BEND * sin(q)
        px, pz, turn = x, z, a
        if kind == "Jetty Bend" and way < 0:
            turn = a + 180 - TURN
            t = turn * pi / 180
            px, pz = x - (ex * cos(t) + ez * sin(t)), z - (-ex * sin(t) + ez * cos(t))
        if n == 1: asset(s, kind, make[kind](), (px, 0, pz), turn, rise=.10)
        else: copy(s, kind, f"{kind} {n}", px, pz, turn, y=0)
        ends.append((kind, x, z, a))
        if kind == "Jetty Bend":
            if way > 0: x, z, a = x + ex * cos(r) + ez * sin(r), z - ex * sin(r) + ez * cos(r), a + TURN
            else: x, z, a = px, pz, a - TURN
        else: x, z = x + 3 * sin(r), z + 3 * cos(r)
    return ends


def cove(s):
    treasure_trail(s)
    s.aboard = lambda name, parent, at, turn, k: (s.tool("object_reparent", object=name, parent=parent, preserveWorld=False), s.place(name, at, (0, turn, 0), k))
    asset(s, "Pirate Ship", ship(), SHIP, HEADING, SIZE, rise=.10)
    s.walk = jetty(s)
    _, ex, ez, ea = s.walk[-1]
    r = ea * pi / 180
    _, mx, mz, ma = s.walk[3]
    s.mate = (mx + 1.2 * sin(ma * pi / 180), mz + 1.2 * cos(ma * pi / 180))
    s.landing = lambda u, v: (ex + u * cos(r) + v * sin(r), ez - u * sin(r) + v * cos(r))
    put(s, "Tavern", tavern(), -9.7, -4.4, 34, 1.02, y=1.02)
    put(s, "Round Hut", round_hut(), -9.2, -12.2, 38, 1.0, y=1.15)
    put(s, "Fisher Hut", fisher_hut(), -13.7, -8.8, 48, 1.0, y=1.75)
    put(s, "Watchtower", watchtower(), -14.6, -15.2, 32, 1.05, y=4.3)
    asset(s, "Rowboat", rowboat(), (-1.5, .04, 2.0), 128, 1.12)

    tall = palm_tree([(0, -.3, 0), (.25, 1.7, .1), (.8, 3.9, .15), (1.55, 6.3, .1)], .24, .15, 12, 2.5, 3)
    bent = palm_tree([(0, -.3, 0), (.9, .75, 0), (2.2, 2.0, .1), (3.1, 3.7, .15)], .25, .16, 11, 2.35, 5)
    put(s, "Tall Palm", tall, -13.0, -2.2, 200, 1.05)
    for i, (x, z, turn, k) in enumerate(((-7.0, -8.6, 100, .80), (-16.6, -6.4, 90, 1.1), (-12.6, -12.6, 250, .9), (-17.8, -12.9, 320, .95), (-7.9, -16.4, 60, .85), (-14.2, 1.6, 150, 1.0))): copy(s, "Tall Palm", f"Tall Palm {i + 2}", x, z, turn, k)
    put(s, "Bent Palm", bent, -5.9, -6.4, -6, 1.1)
    copy(s, "Bent Palm", "Bent Palm 2", 13.6, .5, 150, .85, y=.55)
    copy(s, "Bent Palm", "Bent Palm 3", -11.9, 4.9, 12, 1.1)
    copy(s, "Bent Palm", "Bent Palm 4", SKULL[0] + 1.1, SKULL[2] - 1.4, 200, .80, y=top_of(1.1, -1.4) - .15)
    copy(s, "Tall Palm", "Tall Palm 8", SKULL[0] - 7.2, SKULL[2] - 1.6, 120, .62, y=top_of(-7.2, -1.6) - .15)
    copy(s, "Bent Palm", "Bent Palm 5", ARCH[0] + 3.7, ARCH[2] - 1.6, 140, .75, y=4.4)
    put(s, "Fan Palm", fan_palm(), -13.4, -.2, 0, 1.0)
    for i, (x, z, turn, k) in enumerate(((-12.9, -5.9, 80, 1.1), (-11.2, -14.2, 190, .9), (-8.1, 4.5, 300, .95), (-16.0, 0.2, 130, 1.2))): copy(s, "Fan Palm", f"Fan Palm {i + 2}", x, z, turn, k)
    put(s, "Hibiscus", fern(2), -6.0, -3.2, 0, .9)
    for i, (x, z, turn, k) in enumerate(((-12.7, -1.2, 60, 1.1), (-7.3, 2.9, 140, 1.0), (-11.6, -10.0, 20, 1.0), (-7.1, -13.4, 230, .9), (-16.6, -13.6, 90, 1.0), (-8.6, 5.6, 280, 1.15), (-13.1, -14.0, 320, .9))): copy(s, "Hibiscus", f"Hibiscus {i + 2}", x, z, turn, k)
    put(s, "Grass", grass_tuft(1), -5.9, 4.2, 0, 1.1)
    rng = random.Random(77)
    count, tries = 2, 0
    while count < 27 and tries < 900:
        tries += 1
        x, z = rng.uniform(-18, -4), rng.uniform(-17, 6)
        if shore(x, z) < 3.4 or any(hypot(x - a, z - b) < r * .95 for (a, b), r, _ in PADS): continue
        copy(s, "Grass", f"Grass {count}", x, z, rng.uniform(0, 360), rng.uniform(.8, 1.3)); count += 1

    # The story in front: a chest dug out of the sand.
    put(s, "Treasure Chest", treasure_chest(), 3.0, 7.35, -14, 1.18, sink=.05)
    asset(s, "Sand Heap", sand_heap(3), (4.35, ground(4.35, 6.9) + .02, 6.85), 15, 1.0, rise=.1); put(s, "Shovel", shovel(), 4.55, 6.75, 30, 1.05, sink=-.22, tilt=(6, -12))
    put(s, "Barrel", barrel(), -4.9, 2.1, 0); copy(s, "Barrel", "Barrel 2", -5.5, 2.75, 60, .95)
    copy(s, "Barrel", "Barrel 3", 7.9, 7.0, 20, .95, y=ground(7.9, 7.0) + .30, tilt=(86, 0))
    put(s, "Coconut Barrel", barrel("grass"), -4.2, 3.0, 40, .95)
    put(s, "Crate", crate(1), 6.7, 7.45, 24, 1.0)
    copy(s, "Crate", "Crate 2", 6.65, 7.4, 52, .66, y=ground(6.7, 7.45) + .75)
    u = s.landing(-.85, 1.75); copy(s, "Crate", "Crate 3", *u, ea + 12, .85, y=HIGH)
    copy(s, "Crate", "Crate 4", -6.0, 1.7, 10, .95)
    u = s.landing(-.95, .85); copy(s, "Barrel", "Barrel 4", *u, 10, .85, y=HIGH)
    u = s.landing(1.0, .55); asset(s, "Rope Coil", rope_coil(), (u[0], HIGH, u[1]), ea + 200, .8)
    copy(s, "Rope Coil", "Rope Coil 2", 5.65, 7.9, 60, .8)
    put(s, "Anchor", anchor(), -4.0, 5.6, 28, 1.05, sink=.18, tilt=(-7, 11))
    put(s, "Cannon", cannon(), -1.5, 6.5, 58, 1.12, sink=.02)
    put(s, "Cannonballs", cannonballs(), -2.75, 7.15, 20, .82, sink=.01)
    copy(s, "Cannon", "Cannon 2", -11.6, .1, 80, 1.1)
    put(s, "Flag", flag_pole(), 9.6, 7.6, -30, .92, sink=.02)
    asset(s, "Crew Flag", pirate_flag(1.75, 1.15, .17, 2)); s.aboard("Crew Flag", "Flag", (.08, 3.92, 0), 0, 1.0)
    put(s, "Lantern Post", lantern_post(), -5.5, 1.35, 20, 1.05)
    copy(s, "Lantern Post", "Lantern Post 2", -7.6, -10.2, 200, 1.0)
    u = s.landing(1.10, 2.35); asset(s, "Lantern", lantern_head(), (u[0], HIGH, u[1]), 20, 1.15)
    copy(s, "Lantern", "Lantern 2", 2.05, 7.75, 50, 1.1)
    put(s, "Parrot on a Post", parrot_post(), 5.45, 7.15, -14, 1.05, sink=.02)
    put(s, "Crab", crab(), 4.35, 8.15, -22, 1.05, sink=.0)
    copy(s, "Crab", "Crab 2", 2.15, 8.75, 40, .8, sink=0)
    put(s, "Scallop Shell", shell("scallop"), -2.6, 9.6, 200, .95, sink=.0); put(s, "Sea Snail Shell", shell("snail"), -4.4, 7.8, 30, 1.1, sink=.01); put(s, "Starfish", starfish(), -1.6, 8.0, 10, 1.0, sink=-.005)
    for i, (x, z, t, k) in enumerate(((5.6, 6.5, 80, .8), (-6.2, 6.9, 300, 1.0))): copy(s, "Scallop Shell", f"Scallop Shell {i + 2}", x, z, t, k, sink=0)
    copy(s, "Sea Snail Shell", "Sea Snail Shell 2", 7.6, 8.2, 160, .95, sink=.01); copy(s, "Starfish", "Starfish 2", 8.7, 6.5, 50, 1.0, sink=-.005); copy(s, "Starfish", "Starfish 3", 1.6, 4.4, 130, 1.3, sink=-.01)
    # Cargo that sails along with the ship, and the barrel tables of the tavern.
    for source, name, parent, at, turn, k in (("Barrel", "Deck Barrel", "Pirate Ship", (-.85, 1.05, 1.3), 20, .72), ("Crate", "Deck Crate", "Pirate Ship", (.80, 1.05, 1.0), 24, .75), ("Barrel", "Deck Barrel 2", "Pirate Ship", (.95, 1.62, 4.1), 70, .55),
                                              ("Barrel", "Barrel Table", "Tavern", (-1.88, .20, 2.60), 30, .82), ("Barrel", "Barrel Table 2", "Tavern", (1.97, .20, 2.60), 24, .82),
                                              ("Crew Flag", "Ship Flag", "Pirate Ship", (0, 11.95, -.55), -8, 1.12), ("Crew Flag", "Tower Flag", "Watchtower", (.03, 9.36, 0), 12, .80),
                                              ("Lantern", "Ship Lantern", "Pirate Ship", (0, 3.62, -5.55), 0, 1.25), ("Lantern", "Tavern Lantern", "Tavern", (-1.02, 1.36, 2.17), 0, 1.0),
                                              ("Lantern", "Post Lantern", "Lantern Post", (.54, 1.40, 0), 15, 1.05), ("Lantern", "Post Lantern 2", "Lantern Post 2", (.54, 1.40, 0), 15, 1.05), ("Rope Coil", "Boat Rope", "Rowboat", (0, -.08, .92), 0, .52)):
        copy(s, source, name, 0, 0, y=0); s.aboard(name, parent, at, turn, k)
    # The gangplank joins the landing to the deck.
    a, b = s.landing(1.25, 1.5), HEADING * pi / 180
    hull = (SHIP[0] - 1.9 * cos(b) + 0 * sin(b), SHIP[2] + 1.9 * sin(b))
    s.plank_gap = (a, hull)
    asset(s, "Gangplank", gangplank(), (a[0], HIGH + .02, a[1]), atan2(hull[0] - a[0], hull[1] - a[1]) * 180 / pi, 1.0)


PIRATE = dict(shoes="#3a2030", eyes="#1c1628")


def pirate(s, name, x, z, y, turn, moves, height, colors, wear, build="hero", width=None):
    """A person with things worn on bones. Each thing is (label, mesh, bone, offset in the character's own space, turn, scale)."""
    more = {} if width is None else {"width": width}
    s.tool("character_add", name=name, detail="lowPoly", build=build, height=height, moves=[], translation=[x, y, z], turnDegrees=turn, colors={**PIRATE, **colors}, **more)
    # Things are put on while the arms are straight out. The moves come after that, because they change the pose.
    for label, mesh, bone, off, rot, scale in wear:
        o = rotate(off, (0, turn, 0))
        asset(s, label, mesh, (x + o[0], y + o[1], z + o[2]), turn + rot, scale, rise=.06)
        s.tool("object_attach_to_bone", action="attach", object=label, bone=bone, character=name)
        s.worn.append(label)
    s.tool("character_moves", skeleton=f"{name} Rig", name=name, moves=moves)
    s.triangles[name] = 754


def treasure_trail(s):
    """A dashed line in the sand that ends at a red cross, like on a map."""
    m, mark = Mesh(), (-.75, 8.75)
    path = [(-6.1, 7.7), (-5.0, 8.55), (-3.9, 8.95), (-2.9, 8.75), (-1.9, 8.55)]
    for (a, b), (c, d) in zip(path, path[1:]):
        for q in (.18, .68):
            x, z = lerp(a, c, q), lerp(b, d, q)
            m.join(chunk(.13, .09, .33, "wet", .30, .02), (x - mark[0], ground(x, z) - ground(*mark) - .01, z - mark[1]), (0, atan2(c - a, d - b) * 180 / pi, 0))
    for a in (42, -50): m.join(chunk(.17, .10, 1.05, "red", .62, .025), (0, -.03, 0), (0, a, 0))
    put(s, "Treasure Mark", m, *mark, 0)


FRAMES = 432


def people(s):
    s.tool("clip_create", name="Cove Life", fps=30, startFrame=0, endFrame=FRAMES - 1, terminalKeyFrame=FRAMES)
    j = 1.16
    tall, k = 1.96, 1.96 / 1.6  # places below were measured on a figure of 1.6 m
    x, z = .75, 7.1
    pirate(s, "Captain", x, z, ground(x, z) - .01, 14, ["swordReady"], tall, dict(top="#1f4f7a", bottom="#f0dcb4", skin="#d99a72", hair="#3a1c22"),
           (("Captain Hat", tricorn(), "Head", (0, 1.395 * k, 0), 0, 1.02 * k), ("Captain Eye Patch", eye_patch(), "Head", (.065 * k, 1.315 * k, .168 * k), 0, 1.0 * k), ("Captain Beard", beard(), "Head", (0, 1.20 * k, .150 * k), 0, .92 * k),
            ("Captain Sash", sash(), "Hips", (0, .80 * k, 0), 0, .98 * k), ("Captain Sabre", sabre(), "Hand.R", (-.7234 * k, 1.1241 * k, .0), 0, 1.12 * k)))
    pirate(s, "First Mate", *s.mate, HIGH, 24, ["idle"], 1.6 * j, dict(top="#fbeed2", bottom="#8a2a3c", skin="#a8683f", hair="#2a1622"),
           (("Mate Bandana", bandana(), "Head", (0, 1.405 * j, -.01), 0, .98 * j), ("Mate Eye Patch", eye_patch(), "Head", (-.065 * j, 1.315 * j, .168 * j), 0, j), ("Mate Sash", sash(.19, "teal"), "Hips", (0, .80 * j, 0), 0, j)))
    s.tool("rig_animate", skeleton="First Mate Rig", clip="First Mate Wave", fps=30, loopFrame=72, keys=wave(24))


def wave(turn):
    """The right hand waves high and the left one rests on the hip. Hands move from where they are with the arms straight out."""
    keys, world = [], lambda v: list(rotate(v, (0, turn, 0)))
    for f, swing, lean in ((0, 0, 0), (9, 1, .4), (18, -1, .8), (27, 1, 1), (36, -1, .8), (45, 1, .5), (54, -.6, .2), (63, .2, 0)):
        keys.append({"frame": f, "moves": [
            {"bone": "Spine", "axis": world((0, 0, 1)), "degrees": 3 * lean}, {"bone": "Head", "axis": world((0, 0, 1)), "degrees": -5 * lean},
            {"bone": "Hand.R", "offset": world((.20 - .15 * swing, .69 - .03 * abs(swing), .14))},
            {"bone": "Hand.L", "offset": world((-.44, -.35, .07))}]})
    return keys


def motion(s):
    s.tool("object_add_empty", name="Gulls Circle", translation=[2.5, 11.2, -12])
    asset(s, "Gull", gull(), (0, 0, 0), 0, 1.0, rise=.05)
    spots = (("Gull", 7.5, 1.0, 0, 1.0), ("Gull 2", 8.8, 2.1, 38, .85), ("Gull 3", 6.4, .3, 150, .9), ("Gull 4", 9.6, 1.4, 215, .8))
    for name, r, y, a, k in spots:
        q = a * pi / 180
        if name != "Gull": s.instance("Gull", name)
        s.tool("object_reparent", object=name, parent="Gulls Circle", preserveWorld=False)
        s.place(name, (r * sin(q), y, r * cos(q)), (0, a + 90, 20), k)
    key = lambda o, c, f, v, i="cubicHermite": s.tool("keyframe_insert", clip="Cove Life", object=o, channel=c, frame=f, value=v, interpolation=i)
    for k in range(9): key("Gulls Circle", "rotation", 54 * k, [0, 45 * k, 0], "linear")
    for k in range(25):
        f, w = 18 * k, tau * k / 12
        key("Pirate Ship", "rotation", f, [.7 * sin(w), HEADING + .4 * sin(w / 2), 1.6 * cos(w)], "linear")
        key("Pirate Ship", "translation", f, [SHIP[0], .05 * sin(w), SHIP[2]])
        key("Rowboat", "rotation", f, [2.0 * sin(w), 128 + 2 * sin(w / 2), 2.6 * cos(w + 1)], "linear")
        key("Rowboat", "translation", f, [-1.5, .04 + .03 * cos(w), 2.0])
    for clip, long in (("Captain Sword Ready", 54), ("First Mate Wave", 72)):
        for k in range(FRAMES // long):
            if long == 72 and k in (2, 3, 4): clip = "First Mate Idle"  # waves, rests and waves again
            elif long == 72: clip = "First Mate Wave"
            layer = {} if k == 0 else {"layer": f"Layer {2 if clip.startswith('Captain') else 3}"}
            s.tool("animation_strips", operation="add", clip="Cove Life", source=clip, frame=k * long, **layer)
    s.tool("animation_clip", clip="Cove Life", activate=True)


CONVEX = ("Barrel", "Coconut Barrel", "Beach Rock", "Palm Rock", "Sea Stack", "Crab", "Rope Coil", "Scallop Shell", "Sea Snail Shell", "Starfish", "Cannonballs", "Lantern", "Shovel", "Parrot on a Post", "Cannon", "Anchor")
EXACT = ("Pirate Ship", "Rowboat", "Jetty Straight", "Jetty Bend", "Jetty End", "Gangplank", "Watchtower", "Skull Rock", "Rock Arch", "Tavern", "Fisher Hut", "Treasure Chest")
TRUNK = {"Tall Palm": (.22, 3.0), "Bent Palm": (.25, 1.6), "Fan Palm": (.3, 1.2), "Lantern Post": (.16, 2.2), "Flag": (.16, 4.0)}
NONE = ("Hibiscus", "Grass", "Gull", "Crew Flag")
PROPS = (*CONVEX, *EXACT, *TRUNK, *NONE, "Crate", "Round Hut")


def game_ready(s):
    """Detail levels and collision shapes."""
    for name in PROPS:
        if name in TRUNK:
            r, h = TRUNK[name]; shapes = [{"shape": "capsule", "radius": r, "height": h, "center": [0, h / 2, 0]}]
        else: shapes = [] if name in NONE else [{"shape": "convex" if name in CONVEX else "mesh" if name in EXACT else "box"}]
        levels = [{"triangles": .5, "below": .25}, {"triangles": .22, "below": .10}] if s.triangles[name] > 300 else [{"triangles": .5, "below": .12}]
        s.tool("game_asset_set", objects=[name, *s.copies.get(name, ())], levels=levels, collision=shapes)


def sky(s):
    """A curved, painted sky close behind the set. It stays near, because the live view shares one shadow map between everything."""
    m, n, (cx, cz, a, b) = Mesh(), 34, STAGE
    heights = ((-4.2, 0), (0, .0), (2.4, .20), (4.6, .36), (8.5, .56), (15, .82), (22, 1.0))
    ids = []
    for y, _ in heights:
        ids.append([m.point((cx + a * .998 * cos(q), y, cz + b * .998 * sin(q))) for q in (pi * (.94 + 1.12 * i / n) for i in range(n + 1))])
    for p, q in zip(ids, ids[1:]):
        for i in range(n):
            f = (p[i], p[i + 1], q[i + 1], q[i])
            o = m.points[f[0]]
            m.face(f if dot(m.normal(f), (o[0] - cx, 0, o[2] - cz)) < 0 else f[::-1], ("sky", 0))
    def tone(x, y, z):
        for (a, t), (b, u) in zip(heights, heights[1:]):
            if y <= b + .01: return lerp(t, u, clamp((y - a) / (b - a)))
        return 1.0
    asset(s, "Sky", m, vary=0, tone=tone)
    isle = Mesh()
    for x, z, r, h, k in ((-20, -34.5, 7, 5.4, 1), (-11, -39, 6, 3.4, 2), (12, -39.2, 7, 3.6, 3), (26, -29.0, 4.5, 4.0, 4)):
        isle.join(boulder(r, k * 7, "isle", .42 + .05 * (k % 2), 1, h / r), (x, -r * .22, z), (0, 0, 0), (1, 1, .45))
    asset(s, "Far Islands", isle, rise=.25, vary=.03)
    asset(s, "Cloud", cloud(3), (-17, 14.0, -36), 6, 1.55, rise=.0, vary=.02)
    s.instance("Cloud", "Cloud 2", (15.5, 17.2, -39), (0, 186, 0), 1.75); s.instance("Cloud", "Cloud 3", (8.5, 10.0, -41.0), (0, -8, 0), 1.25); s.instance("Cloud", "Cloud 4", (26.5, 11.5, -28), (0, -42, 0), 1.35)


def build(s):
    s.triangles, s.copies, s.worn = {}, {}, []
    s.tool("scene_new", template="empty", name="Pirate Cove Game Set")
    s.width, s.height, s.spp, s.bounces, s.denoise = 2560, 1600, 224, 6, True
    s.usdz_animation, s.frame = False, 20
    s.tool("image_add", name="Cove Palette Colors", cellSize=4, colors=palette())
    s.material("Cove Palette", (1, 1, 1), .82)
    s.material("Lantern Glow", (1, 1, 1), .5, emissive=[1.5, 1.1, .6])
    s.material("Lagoon Water", (1, 1, 1), .12)
    s.material("Bright Sky", (0, 0, 0), 1.0, 1.0, emissive=[1, 1, 1])
    s.tool("build_steps", label="Palette", steps=[
        *({"op": "material.texture", "materialID": m, "channel": "baseColor", "imageID": "Cove Palette Colors"} for m in ("Cove Palette", "Lantern Glow", "Lagoon Water")),
        *({"op": "material.texture", "materialID": m, "channel": "emissive", "imageID": "Cove Palette Colors"} for m in ("Lantern Glow", "Bright Sky")),
        {"op": "material.set", "materialID": "Lagoon Water", "settings": {"alphaMode": "blend"}}])
    seabed(s); lagoon(s); rocks(s); cove(s); people(s); motion(s)
    b = HEADING * pi / 180
    foam(s, [(SHIP[0] + .5 * sin(b), SHIP[2] + .5 * cos(b), 2.05, 2.75, HEADING), (-1.5, 2.0, .95, 1.75, 128), (13.8, .3, 1.75, .95, 30), (15.2, 1.1, .85, 1, 0), (3.9, -14.5, 1.1, 1, 0), (-3.2, -15.5, 1.05, 1, 0),
             (SKULL[0] + FALL[0], SKULL[2] + 4.6, 1.5, .8, 0), (SKULL[0] + 11.4, SKULL[2] + .2, 3.7, .85, 0), (SKULL[0] - 4.6, SKULL[2] + 4.4, 2.0, .7, 0),
             (ARCH[0] - 4.2, ARCH[2] - 1.6, 2.9, .95, 24), (ARCH[0] + 4.4, ARCH[2] + 2.0, 2.7, .95, 24), (21.7, -30, 2.6, .9, 0), (10.8, -29.5, 1.6, .9, 0)])
    sky(s); game_ready(s)
    s.tool("environment_set", preset="daylight", backgroundColor=[.030, .347, .723], exposureStops=0.0, ambientIntensity=.62, hdriVisibleInBackground=False)
    s.tool("object_add_light", name="Sun", kind="directional", position=list(SUN), target=[0, 0, 0], intensity=4.2, color=[1, .88, .68], castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="neutral", vignetteIntensity=.12)
    camera(s, "Cove View", (.9, 8.0, 23.6), (.3, 3.55, -4.0), 33)
