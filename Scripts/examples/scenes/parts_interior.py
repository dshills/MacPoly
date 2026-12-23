"""Parts shared by the interior scenes: mouldings, panelling, parquet, curtains, seating, glasses, books,
a grand piano, gothic stonework, glazing and indoor plants. Metres, Y up, base at Y = 0 unless noted."""
from kit import *

BUILD_TOOLS = ("object_add_primitive", "object_add_rounded_box", "object_add_archway", "object_add_fluted_column",
               "object_add_midcentury_chair", "object_add_wine_glass", "object_add_pendant_lamp", "object_add_procedural_tree",
               "scene_scatter_objects", "object_add_grand_piano", "object_add_piano_bench", "object_add_jukebox",
               "object_add_gramophone", "object_add_espresso_machine", "object_add_fireplace", "object_add_pillar_candle",
               "object_add_gemstone", "object_add_bookshelf", "object_add_chandelier", "object_add_rose_window",
               "object_add_pipe_organ", "object_add_lantern_post", "object_add_fountain", "object_add_geodesic_dome",
               "object_add_planter")


def bare(s, extra=(), change=None):
    """Replay the first version without its shapes: materials, lights, look and camera stay.
    `change` may also name a scene-wide tool, such as environment_set."""
    from core import first_calls
    first = dict(first_calls(s.name))
    change = dict(change or {})
    wide = {tool: change.pop(tool) for tool in list(change) if tool in first}
    s.base(drop=[t for t in BUILD_TOOLS if t in first] + list(extra) + list(wide), change=change)
    for tool, args in wide.items(): s.tool(tool, **{**first[tool], **args})


# ---- Sweeps and mouldings --------------------------------------------------
def _runs(points, closed, crease):
    """Split a 2D line at its sharp corners into runs of indices."""
    n = len(points)
    def angle(i):
        a, b, c = points[i - 1], points[i], points[(i + 1) % n]
        t = atan2(c[1] - b[1], c[0] - b[0]) - atan2(b[1] - a[1], b[0] - a[0])
        return abs((t + pi) % tau - pi) * 180 / pi
    if closed:
        sharp = [i for i in range(n) if angle(i) > crease]
        if not sharp: return [list(range(n))], True
        return [[(a + k) % n for k in range((b - a - 1) % n + 2)] for a, b in zip(sharp, sharp[1:] + sharp[:1])], False
    sharp = [0] + [i for i in range(1, n - 1) if angle(i) > crease] + [n - 1]
    return [list(range(a, b + 1)) for a, b in zip(sharp, sharp[1:])], False


def sweep(path, profile, closed=False, slot=0, crease=30.0, ring=False, caps=False):
    """Run a profile along a path in the XY plane, with mitred corners. The profile is (offset, z), and offset points to the
    right of the path, which is outward for a counterclockwise path. Going counterclockwise in (offset, z) faces outward.
    ring closes the profile."""
    m, n = Mesh(), len(path)
    def way(i, j):
        d = hypot(path[j][0] - path[i][0], path[j][1] - path[i][1]) or 1
        return (path[j][1] - path[i][1]) / d, -(path[j][0] - path[i][0]) / d
    mitre = []
    for i in range(n):
        a = way(i - 1, i) if closed or i else way(0, 1)
        b = way(i, (i + 1) % n) if closed or i < n - 1 else way(n - 2, n - 1)
        k = 1 / max(.25, 1 + a[0] * b[0] + a[1] * b[1])
        mitre.append(((a[0] + b[0]) * k, (a[1] + b[1]) * k))
    lines, loop = _runs(path, closed, crease)
    shapes, whole = _runs(profile, ring, crease)
    for shape in shapes:
        if whole: shape = shape + shape[:1]
        for line in lines:
            m.grid([[(path[i][0] + mitre[i][0] * profile[k][0], path[i][1] + mitre[i][1] * profile[k][0], profile[k][1])
                     for i in line] for k in shape], loop, slot)
    if caps and ring:
        for i in (0, n - 1):
            ids = [m.point((path[i][0] + mitre[i][0] * o, path[i][1] + mitre[i][1] * o, z)) for o, z in profile]
            for f in triangles(profile):
                f = [ids[j] for j in f]
                m.face(f if i else f[::-1], slot)
    return m


def rect(w, h, y=0.0):
    """A counterclockwise rectangle, centred in X, from y up."""
    return [(-w / 2, y), (w / 2, y), (w / 2, y + h), (-w / 2, y + h)]


def circle(r, n=64, x=0.0, y=0.0, start=0.0):
    return [(x + r * cos(start + tau * i / n), y + r * sin(start + tau * i / n)) for i in range(n)]


def smooth_line(points, steps=6):
    """A Catmull-Rom curve through points of any dimension."""
    out, n = [], len(points)
    for i in range(n - 1):
        a, b, c, d = points[max(0, i - 1)], points[i], points[i + 1], points[min(n - 1, i + 2)]
        for k in range(steps):
            t = k / steps
            out.append(tuple(.5 * (2 * q + (r - p) * t + (2 * p - 5 * q + 4 * r - s) * t * t + (3 * q - p - 3 * r + s) * t ** 3)
                             for p, q, r, s in zip(a, b, c, d)))
    return out + [tuple(points[-1])]


def bead(r, x=0.0, z=0.0, n=6):
    """Half a round moulding: from the inner side over the top to the outer side."""
    return [(x + r * cos(pi - pi * i / n), z + r * sin(pi * i / n)) for i in range(n + 1)][::-1]


PICTURE = [(.0, 0), (.0, .022), (-.006, .030), (-.016, .032), (-.024, .026), (-.030, .016), (-.040, .014), (-.046, .008), (-.05, 0)]


def picture_frame(w, h, size=1.0, slot=0, y=0.0):
    """A mitred frame moulding around a w by h rectangle, lying on z = 0 and facing +Z."""
    return sweep(rect(w, h, y), [(o * size, z * size) for o, z in PICTURE], True, slot)


def rail(length_x, profile, slot=0):
    """A straight moulding along X, facing +Z. The profile is (z, y) from bottom to top."""
    m = Mesh()
    shapes, _ = _runs(profile, False, 25)
    for shape in shapes:
        m.grid([[(x, profile[k][1], profile[k][0]) for x in (-length_x / 2, length_x / 2)] for k in shape], slot=slot)
    back = min(0, min(z for z, _ in profile))
    for (z0, y0), (z1, y1) in zip(profile, profile[1:]):
        for x, turn in ((-length_x / 2, -1), (length_x / 2, 1)):
            if y1 > y0: m.face([m.point((x, y, z)) for z, y in ((back, y0), (back, y1), (z1, y1), (z0, y0))][::turn], slot)
    return m


def cornice(size=.3):
    """A crown moulding profile for rail(): from the wall out to the top."""
    return [(z * size, y * size) for z, y in ((.0, 0), (.08, 0), (.08, .1), (.14, .13), (.17, .2), (.18, .3), (.24, .4), (.36, .48), (.5, .52),
                                              (.5, .6), (.62, .62), (.70, .68), (.76, .78), (.84, .86), (.84, 1.0), (.0, 1.0))]


SKIRTING = [(0, 0), (.025, 0), (.025, .13), (.020, .14), (.018, .155), (.010, .165), (.008, .18), (0, .18)]
CHAIR_RAIL = [(0, 0), (.012, 0), (.018, .012), (.034, .02), (.040, .032), (.036, .046), (.022, .052), (.016, .062), (0, .064)]


def panel_wall(width, height, bays, dado=.95, slot=0, trim=1, margin=.16, crown=.32, gap=None):
    """Panelling that faces +Z, with its flat face on z = 0: skirting, dado panels, chair rail, tall panels and a crown moulding.
    Slots: `slot` the wall and `trim` the panel mouldings. gap(x) is True where a bay has no panels."""
    m = Mesh()
    m.join(box(width, height, .06), (0, 0, -.03), slot=slot)
    m.join(rail(width, SKIRTING), slot=slot)
    m.join(rail(width, CHAIR_RAIL), (0, dado, 0), slot=trim)
    m.join(rail(width, cornice(crown)), (0, height - crown, 0), slot=slot)
    b = width / bays
    for i in range(bays):
        x = -width / 2 + b * (i + .5)
        if gap and gap(x): continue
        w = b - margin
        low, tall = dado - .18 - .2, height - crown - dado - .064 - margin * 1.3
        m.join(picture_frame(w, low), (x, .27, 0), slot=trim)
        m.join(picture_frame(w, tall, 1.15), (x, dado + .064 + margin * .6, 0), slot=trim)
        m.join(picture_frame(w - .16, tall - .16, .5), (x, dado + .144 + margin * .6, 0), slot=trim)
    return m


# ---- Floors ----------------------------------------------------------------
def slab(m, corners, y=0.0, chamfer=.0015, drop=.004, slot=0):
    """A flat piece with a small chamfer, from corners in (x, z) that run counterclockwise seen from above with x right, -z up."""
    n = len(corners)
    cx, cz = sum(c[0] for c in corners) / n, sum(c[1] for c in corners) / n
    top, low = [], []
    for x, z in corners:
        d = hypot(x - cx, z - cz)
        k = 1 - chamfer * 1.6 / d
        top.append(m.point((cx + (x - cx) * k, y, cz + (z - cz) * k)))
        low.append(m.point((x, y - drop, z)))
    m.face(top, slot)
    for i in range(n):
        j = (i + 1) % n
        m.face((low[i], low[j], top[j], top[i]), slot)


def herringbone(cells=3, board=.09, ratio=5, seed=1, tones=3, gap=.0012):
    """A herringbone patch that repeats every `size` metres in X and Z. Returns (mesh, size)."""
    rng, m = random.Random(seed), Mesh()
    l, w, h = board * ratio, board, sqrt(.5)
    turn = lambda a, b: ((a - b) * h, -(a + b) * h)
    span = int(cells * ratio)
    size = 2 * span * w * h
    for r in range(-2 * span, 2 * span + 1):
        for c in range(-2 * span, 2 * span + 1):
            for up in (0, 1):
                k = c * 2 * ratio + r
                a, b = (k * w, r * w) if not up else ((k + ratio) * w, (r - ratio + 1) * w)
                p = [(a, b), (a + l, b), (a + l, b + w), (a, b + w)] if not up else [(a, b), (a + w, b), (a + w, b + l), (a, b + l)]
                x, z = turn(sum(q[0] for q in p) / 4, sum(q[1] for q in p) / 4)
                if not (-size / 2 - 1e-6 <= x < size / 2 - 1e-6 and -size / 2 - 1e-6 <= z < size / 2 - 1e-6): continue
                ca, cb = sum(q[0] for q in p) / 4, sum(q[1] for q in p) / 4
                p = [turn(ca + (q[0] - ca) * (1 - 2 * gap / l if not up else 1 - 2 * gap / w),
                          cb + (q[1] - cb) * (1 - 2 * gap / w if not up else 1 - 2 * gap / l)) for q in p]
                slab(m, p, rng.uniform(-.0006, .0003), slot=rng.randrange(tones))
    return m, size


def tile_floor(s, name, mesh, size, materials, x0, x1, z0, z1, y=0.0):
    """Cover a rectangle with copies of a square patch."""
    nx, nz = ceil((x1 - x0) / size), ceil((z1 - z0) / size)
    for i in range(nx):
        for j in range(nz):
            at = (x0 + (i + .5) * size, y, z0 + (j + .5) * size)
            if i == j == 0: s.mesh(name, mesh, materials, at)
            else: s.instance(name, f"{name}_{i}_{j}", at)


def checker(tile=.6, seed=1, gap=.003):
    """Two by two marble tiles. Slots: 0 light, 1 dark. Returns (mesh, size)."""
    m = Mesh()
    for i in (0, 1):
        for j in (0, 1):
            x, z, h = (i - .5) * tile, (j - .5) * tile, tile / 2 - gap / 2
            slab(m, [(x - h, z + h), (x + h, z + h), (x + h, z - h), (x - h, z - h)], 0, .002, .006, (i + j) % 2)
    return m, tile * 2


def boards(length_x, width_z, board=.16, seed=1, tones=3, run=1.8):
    """Staggered floorboards along X with their top on Y = 0."""
    rng, m = random.Random(seed), Mesh()
    n = round(width_z / board)
    w = width_z / n
    for j in range(n):
        x, z = -length_x / 2 - rng.random() * run * .8, -width_z / 2 + (j + .5) * w
        while x < length_x / 2:
            e = x + run * rng.uniform(.6, 1.2)
            a, b = max(x, -length_x / 2), min(e, length_x / 2)
            if b - a > .02:
                slab(m, [(a + .001, z + w / 2 - .001), (b - .001, z + w / 2 - .001), (b - .001, z - w / 2 + .001), (a + .001, z - w / 2 + .001)],
                     rng.uniform(-.0008, .0004), slot=rng.randrange(tones))
            x = e
    return m


# ---- Cloth -----------------------------------------------------------------
def curtain(width, height, folds=9, depth=.09, seed=1, steps=8, rows=14, gather=0.0, tie=None, slot=0):
    """A pleated curtain that hangs from Y = height and faces +Z. gather narrows it at the tie height, given as a fraction."""
    rng = random.Random(seed)
    phase = [rng.uniform(-.25, .25) for _ in range(folds + 2)]
    size = [rng.uniform(.75, 1.2) for _ in range(folds + 2)]
    m, lines = Mesh(), []
    for j in range(rows + 1):
        v = j / rows
        pull = 1 - gather * exp(-((v - tie) / .16) ** 2) - gather * .35 * smoothstep(tie, 0, v) if tie else 1
        line = []
        for i in range(folds * steps + 1):
            u = i / steps
            k = int(u)
            soft = lerp(size[k], size[k + 1], u - k)
            a = tau * (u + .6 * lerp(phase[k], phase[k + 1], u - k) * (1 - v))
            z = depth * soft * (sin(a) + .25 * sin(2 * a + 1)) * lerp(1.05, .75, v) * (1.25 - .25 * pull)
            x = (u / folds - .5) * width * pull + .25 * depth * cos(a) * (1 - .4 * v)
            line.append((x, v * height, z + .02 * noise(u * .8, v * 3, seed)))
        lines.append(line)
    m.grid(lines, slot=slot)
    return m


def cushion(w, h, d, crown=.03, nx=12, nz=12, buttons=(), slot=0, piping=.006, dent=.03, corner=.07):
    """A boxed seat cushion with welted seams, on Y = 0. buttons are (x, z) places on the top."""
    m = Mesh()
    line = lambda n: [sin(pi / 2 * (2 * i / n - 1)) for i in range(n + 1)]
    def place(u, v): return w / 2 * u * (1 - corner * abs(v) ** 6), d / 2 * v * (1 - corner * abs(u) ** 6)
    def top(u, v):
        x, z = place(u, v)
        y = h + crown * (max(0, (1 - u ** 4) * (1 - v ** 4))) ** .5
        return (x, y - sum(dent * exp(-((x - a) ** 2 + (z - b) ** 2) / .0016) + dent * .45 * exp(-((x - a) ** 2 + (z - b) ** 2) / .012) for a, b in buttons), z)
    m.grid([[top(u, v) for u in line(nx)] for v in line(nz)], slot=slot, flip=True)
    m.grid([[(x, -.3 * (y - h), z) for x, y, z in (top(u, v) for u in line(nx))] for v in line(nz)], slot=slot)
    edge = [(u, -1) for u in line(nx)] + [(1, v) for v in line(nz)[1:]] + [(u, 1) for u in line(nx)[-2::-1]] + [(-1, v) for v in line(nz)[-2:0:-1]]
    seam = [place(u, v) for u, v in edge]
    bulge = lambda t: 1 + .09 * h / max(w, d) * 4 * t * (1 - t) * 2
    m.grid([[(x * bulge(t), h * t, z * bulge(t)) for x, z in seam] for t in (0, .25, .5, .75, 1)], True, slot, flip=True)
    if piping:
        for y in (0, h): m.join(tube([(x * 1.004, y, z * 1.004) for x, z in seam], piping, 4, slot, True))
    for a, b in buttons:
        y = min(p[1] for p in m.points if p[1] > h * .6 and hypot(p[0] - a, p[2] - b) < .06) if m.points else h
        m.join(sphere(1, 10, 6, slot), (a, h + crown * .8 - dent * 1.25, b), scale=(.013, .008, .013))
    return m


def blade(path, half_w, half_h, up=(0, 1, 0), sides=12, slot=0, power=2.6):
    """A solid with an oval section that changes along a path: arms, legs and handles in carved wood."""
    m, rings, n = Mesh(), [], len(path)
    pick = lambda v, i: v[i] if isinstance(v, (list, tuple)) else v
    for i, p in enumerate(path):
        d = unit(sub(path[min(n - 1, i + 1)], path[max(0, i - 1)]))
        side = unit(cross(up, d))
        top = cross(d, side)
        ring = []
        for k in range(sides):
            a = tau * k / sides
            c, s_ = cos(a), sin(a)
            r = (abs(c) ** power + abs(s_) ** power) ** (-1 / power)
            ring.append(add(p, add(mul(side, pick(half_w, i) * r * c), mul(top, pick(half_h, i) * r * s_))))
        rings.append(ring)
    ids = m.grid(rings, True, slot)
    m.face(ids[0][::-1], slot)
    m.face(ids[-1], slot)
    return m


def lounge_chair(buttons=True):
    """A walnut and velvet mid-century armchair that faces +Z. Slots: 0 wood, 1 upholstery, 2 brass."""
    m = Mesh()
    for s in (-1, 1):
        x = s * .355
        front = smooth_line([(x + s * .025, 0, .345), (x + s * .012, .20, .325), (x, .40, .305), (x, .565, .285)], 4)
        m.join(blade(front, [lerp(.011, .020, min(1, i / 8)) for i in range(13)], [lerp(.011, .024, min(1, i / 8)) for i in range(13)], (0, 0, 1), 10))
        back = smooth_line([(x + s * .025, 0, -.40), (x + s * .01, .22, -.335), (x, .40, -.29), (x, .59, -.315)], 4)
        m.join(blade(back, [lerp(.011, .020, min(1, i / 8)) for i in range(13)], [lerp(.011, .024, min(1, i / 8)) for i in range(13)], (0, 0, 1), 10))
        arm = smooth_line([(x, .560, .375), (x, .577, .30), (x + s * .008, .588, .10), (x + s * .008, .592, -.12), (x, .598, -.27), (x - s * .01, .602, -.36)], 4)
        m.join(blade(arm, [.014 + .024 * sin(pi * min(1, .16 + .9 * i / 20)) ** .8 for i in range(21)], .0125, sides=12))
        m.join(blade([(x - s * .012, .325, .32), (x - s * .012, .310, 0), (x - s * .012, .285, -.33)], .012, .026, sides=8))
        for z in (.343, -.398): m.join(cylinder(.0125, .035, 12, .0135, slot=2), (x + s * .025, 0, z))
    for y, z in ((.325, .305), (.285, -.30)):
        m.join(blade([(-.355, y, z), (0, y, z), (.355, y, z)], .012, .024, sides=8))
    lean = lambda y: -.265 - (y - .34) * .27
    for y in (.44, .80):
        m.join(blade(smooth_line([(-.315, y, lean(y) - .055), (0, y, lean(y) - .085), (.315, y, lean(y) - .055)], 4), .010, .026, sides=8))
    for k in range(9):
        x = -.28 + .07 * k
        z = -.055 - .03 * (1 - (x / .315) ** 2)
        m.join(cylinder(.0065, .36, 8), (x, .44, lean(.44) + z), (-15.1, 0, 0))
    for s in (-1, 1): m.join(blade([(s * .315, .29, -.30), (s * .315, .55, lean(.55) - .055), (s * .315, .84, lean(.84) - .055)], .011, .018, (0, 0, 1), 8))
    places = [(-.16, -.02), (.16, -.02)]
    m.join(cushion(.64, .10, .62, .034, buttons=(), slot=1), (0, .335, .005), (-3.5, 0, 0))
    back_buttons = [(x, z) for z in (-.09, .10) for x in (-.17, 0, .17)] if buttons else ()
    m.join(cushion(.64, .085, .47, .034, 14, 12, back_buttons, 1), (0, .665, -.352), (75, 0, 0))
    return m


def fluted(height, r, flutes=20, slot=0, taper=.15):
    """A fluted shaft on a turned base and plinth, with few faces."""
    m, sides, rows, low = Mesh(), flutes * 4, [], r * .75
    for t in (0, .025, .3, .6, .975, 1):
        size, cut = r * (1 - taper * t ** 1.6), 0 if t in (0, 1) else .09
        rows.append([(size * (1 - cut * (0, .75, 1, .75)[i % 4]), lerp(low, height, t), tau * i / sides) for i in range(sides)])
    m.grid([[(q * cos(a), y, q * sin(a)) for q, y, a in row] for row in rows], True, slot, True, flip=True)
    m.join(box(r * 2.7, r * .28, r * 2.7, r * .04, 1, slot))
    ring = lambda y, out, h: [(out + h * .5 * sin(pi * i / 5), y + h * i / 5) for i in range(6)]
    return m.join(lathe([(0, r * .28), *ring(r * .28, r * 1.12, r * .24), (r * 1.06, r * .54), *ring(r * .56, r * 1.03, r * .16), (r, r * .76), (0, r * .76)], 40 if r > .22 else 26, slot))


def doric(height, r, flutes=20, slot=0):
    """A fluted column with a turned capital."""
    m, y = fluted(height - r * 1.1, r, flutes, slot), height - r * 1.1
    m.join(lathe([(0, y - .001), (r * .85, y - .001), (r * .92, y + r * .05), (r * .86, y + r * .10), (r * .86, y + r * .3), (r * .92, y + r * .34), (r * .92, y + r * .42), (r * 1.06, y + r * .6), (r * 1.22, y + r * .74), (r * 1.24, y + r * .8), (0, y + r * .8)], 40 if r > .22 else 26, slot))
    return m.join(box(r * 2.7, r * .3, r * 2.7, r * .04, 1, slot), (0, y + r * .8, 0))


def bergere():
    """A Louis XV armchair that faces +Z. Slots: 0 gilded wood, 1 upholstery."""
    m = Mesh()
    def cabriole(x, z, s, f):
        p = smooth_line([(x + s * .035, 0, z + f * .05), (x + s * .01, .05, z + f * .02), (x, .16, z), (x + s * .025, .30, z + f * .025), (x, .36, z)], 4)
        m.join(tube(p, [.022, .017, .013, .012, .012, .013, .014, .016, .018, .021, .025, .029, .032, .033, .033, .033, .032], 8))
        m.join(sphere(.026, 12, 8), (x + s * .035, .02, z + f * .05), scale=(1, .8, 1))
    for s in (-1, 1):
        cabriole(s * .29, .28, s, 1)
        cabriole(s * .25, -.27, s, -1)
        arm = smooth_line([(s * .31, .37, .16), (s * .33, .46, .15), (s * .345, .56, .19), (s * .34, .60, .14), (s * .325, .605, -.02), (s * .285, .66, -.24)], 4)
        m.join(tube(arm, .018, 8))
        m.join(sphere(.027, 12, 8), (s * .346, .575, .20))
        m.join(blade([(s * .335, .622, .11), (s * .33, .63, .03), (s * .32, .635, -.07)], [.018, .026, .018], [.008, .014, .008], sides=10, slot=1))
    apron = smooth_line([(-.31, .345, .29), (-.16, .355, .325), (0, .325, .34), (.16, .355, .325), (.31, .345, .29)], 4)
    m.join(blade(apron, .016, .036, sides=8))
    m.join(blade([(-.27, .355, -.28), (.27, .355, -.28)], .016, .034, sides=8))
    for s in (-1, 1): m.join(blade([(s * .305, .355, .28), (s * .30, .355, 0), (s * .265, .355, -.28)], .016, .034, sides=8))
    m.join(cushion(.58, .10, .54, .05, slot=1), (0, .375, .015))
    outline = smooth_line([(.23, 0), (.26, .18), (.285, .36), (.25, .50), (.13, .545), (0, .585), (-.13, .545), (-.25, .50), (-.285, .36), (-.26, .18), (-.23, 0)], 3)
    m.join(sweep(outline, [(.022, 0), (.026, .018), (.012, .032), (-.006, .026), (-.018, .012), (-.018, -.012), (0, -.02), (.02, -.014)], True, 0, 50, ring=True), (0, .43, -.27), (-13, 0, 0))
    pad = Mesh()
    n = len(outline)
    for sign, bulge in ((1, .055), (-1, .02)):
        rings = [[(x * k, .3 + (y - .3) * k, sign * bulge * (1 - k ** 3) ** .6) for x, y in outline] for k in (.96, .85, .65, .4, .15)]
        ids = pad.grid(rings, True, 1, flip=sign < 0)
        pad.face(ids[-1] if sign > 0 else ids[-1][::-1], 1, True)
    m.join(pad, (0, .43, -.27), (-13, 0, 0))
    for k, r in ((-1, .02), (0, .03), (1, .02)):
        m.join(sphere(r, 12, 8), (k * .045, .43 + .60 * cos(.227), -.27 - .60 * sin(.227) + .012), scale=(1, 1, .6))
    return m


# ---- Table things ----------------------------------------------------------
def wine_glass(height=.24, bowl=.045, fill=.45, slot=0, liquid=1, sides=30):
    """A thin glass with wine. Slots: glass, then wine."""
    m, h = Mesh(), height
    out = [(0, 0), (bowl * .86, 0), (bowl * .86, .0015), (bowl * .3, .006), (.0042, .016), (.0035, h * .25), (.004, h * .44), (bowl * .35, h * .48), (bowl * .78, h * .56),
           (bowl, h * .68), (bowl * .97, h * .82), (bowl * .82, h)]
    back = [(bowl * .82 - .0012, h), (bowl * .97 - .0014, h * .82), (bowl - .0014, h * .68), (bowl * .78 - .0014, h * .56 + .001), (bowl * .35, h * .48 + .003), (0, h * .465)]
    m.join(lathe(smooth_line(out[:4], 1)[:4] + smooth_line(out[4:], 2) + smooth_line(back, 2), sides, slot, crease=70))
    if fill:
        level = lerp(.5, .9, fill)
        curve = [(0, h * .47), (bowl * .34, h * .486), (bowl * .76, h * .565), (bowl * .975 - .001, h * .675)]
        curve = [p for p in smooth_line(curve, 4) if p[1] < h * level]
        m.join(lathe(curve + [(0, curve[-1][1])], sides, liquid, crease=60))
    return m


def book(w, h, d, seed=1, cover=0, pages=1):
    """A closed book lying flat, spine at -X."""
    m = Mesh()
    m.join(box(w - .006, h - .006, d - .008, .001, 1, pages), (.001, .003, 0))
    for y in (0, h - .003): m.join(box(w, .003, d, .001, 1, cover), (0, y, 0))
    m.join(blade([(-w / 2, h / 2, -d / 2), (-w / 2, h / 2, d / 2)], .005, h / 2, sides=10, slot=cover, power=3))
    return m


def book_row(width, height=.26, depth=.17, seed=1, tones=5, gilt=None, lean=True):
    """Upright books with their spines facing +Z. Slots: `tones` cloth colours, then pages, then gilt when asked for."""
    rng, m, x = random.Random(seed), Mesh(), -width / 2
    while x < width / 2 - .02:
        w = min(rng.uniform(.018, .046), width / 2 - x)
        if rng.random() < .05 and lean:
            x += .05
            continue
        h, tone = height * rng.uniform(.72, .98), rng.randrange(tones)
        d = depth * rng.uniform(.88, 1)
        b = Mesh()
        arc = [(-w / 2 + w * i / 4, d / 2 + .006 * sin(pi * i / 4)) for i in range(5)]
        b.grid([[(px, y, pz) for px, pz in arc] for y in (0, h)], slot=tone)
        for s in (-1, 1): b.join(box(.0025, h, d), (s * (w / 2 - .00125), 0, 0), slot=tone)
        b.join(box(w - .005, h - .006, d - .008), (0, .003, 0), slot=tones)
        if gilt is not None and w > .022:
            for f in rng.choice(((.1, .82), (.12, .2, .84, .9), (.08, .7, .88))):
                b.grid([[(px * 1.01, y, pz + .0008) for px, pz in arc] for y in (h * f, h * f + .004)], slot=tones + 1)
        m.join(b, (x + w / 2, 0, 0), (0, 0, 0))
        x += w + .001
    return m


def candle(height=.2, radius=.02, wax=0, flame=1, wick=2):
    """A candle with a soft melted rim and a flame. Slots: wax, flame, wick."""
    m = Mesh()
    r = radius
    m.join(lathe([(0, 0), (r, 0), (r * 1.02, height * .5), (r, height - r * .2), (r * .93, height), (r * .82, height - r * .05), (r * .5, height - r * .28), (0, height - r * .3)], 16, wax, crease=80))
    m.join(cylinder(r * .06, r * .7, 6, slot=wick), (0, height - r * .3, 0))
    f = max(.012, min(.024, r * .8))
    m.join(lathe([(0, 0), (f * .30, f * .3), (f * .42, f * .8), (f * .34, f * 1.5), (f * .16, f * 2.3), (0, f * 3.1)], 10, flame, crease=180), (0, height + r * .12, 0))
    return m


# ---- Grand piano -----------------------------------------------------------
def grand_piano(lid=38.0, fine=True):
    """A concert grand with real keys, strings, plate, dampers, pedals and an open lid. The player sits at +Z, the lid opens to +X.
    The keyboard front is on z = 1.2. Without `fine` it has fewer strings and no tuning pins, for a piano seen from afar. Slots: 0 lacquer, 1 gold plate and brass, 2 ivory, 3 ebony, 4 felt, 5 steel strings, 6 spruce, 7 copper strings."""
    m, w = Mesh(), .77
    flat = lambda part, y: m.join(part, (0, y, 1.2), (-90, 0, 0))
    line = [(w, .25), (w, .5), (w, .8), (.735, 1.04), (.61, 1.28), (.42, 1.52), (.27, 1.76), (.17, 2.0), (.11, 2.2), (.02, 2.42), (-.16, 2.56),
            (-.42, 2.61), (-.64, 2.55), (-.75, 2.38), (-w, 2.12), (-w, 1.3), (-w, .25)]
    curve = smooth_line(line, 4)
    flat(sweep(curve, [(0, .006), (0, .31), (-.004, .314), (-.036, .314), (-.04, .31), (-.04, .0), (-.006, .0)], ring=True, crease=40, caps=True), .665)
    def inset(d):
        out = []
        for i, p in enumerate(curve):
            a, b = curve[max(0, i - 1)], curve[min(len(curve) - 1, i + 1)]
            q = hypot(b[0] - a[0], b[1] - a[1])
            out.append((p[0] - d * (b[1] - a[1]) / q, p[1] + d * (b[0] - a[0]) / q))
        return out
    flat(prism(inset(.03), .012, 6), .80)
    flat(prism(inset(.02), .02, 0), .675)
    # The cast plate: an edge that follows the rim, struts, and round openings.
    flat(sweep(inset(.045), [(0, 0), (0, .016), (-.02, .022), (-.06, .018), (-.075, .004), (-.08, 0)], slot=1, crease=50), .845)
    flat(sweep(inset(.125), bead(.006), slot=1), .860)
    m.join(box(1.44, .016, .17, .005, 1, 1), (0, .852, 1.2 - .50))
    inner = inset(.09)
    def far(x):
        best = [p for p in inner if p[1] > .85]
        return min(best, key=lambda p: abs(p[0] - x) - p[1] * .02)[1] if x < .68 else .95
    for x, x2 in ((-.36, -.50), (-.04, -.22), (.26, .10), (.50, .40)):
        m.join(blade([(x, .885, 1.2 - .55), (lerp(x, x2, .5), .893, 1.2 - (.55 + far(x2)) / 2), (x2, .885, 1.2 - far(x2))], .011, .018, sides=8, slot=1))
    m.join(blade([(-.62, .878, 1.2 - .75), (-.35, .882, 1.2 - 1.5), (-.05, .878, 1.2 - 2.15)], .014, .012, sides=8, slot=3))
    m.join(blade(smooth_line([(.66, .868, 1.2 - .86), (.42, .868, 1.2 - 1.22), (.16, .868, 1.2 - 1.6), (-.06, .868, 1.2 - 2.0), (-.3, .868, 1.2 - 2.28)], 4), .014, .012, sides=8, slot=3))
    for i in range(0, 62, 1 if fine else 3):
        x = lerp(-.24, .67, i / 61)
        end = lerp(x, x - .10, i / 61) if x > .4 else x - .05
        y = min(far(end), 2.3) - .02
        m.join(tube([(x, .882, 1.2 - .47), (end, .880, 1.2 - y)], .0011, 3, 5, caps=False))
        for k in (0, 1) if fine else (): m.join(tube([(0, 0, 0), (0, .028, 0)], .0032, 5, 5), (x + .004 * k, .866, 1.2 - .44 + .028 * k))
    for i in range(24):
        t = i / 23
        m.join(tube([(lerp(-.69, -.30, t), .896, 1.2 - .47), (lerp(-.40, -.02, t), .894, 1.2 - lerp(2.45, 1.98, t))], .0024, 4, 7, caps=False))
        if fine: m.join(tube([(0, 0, 0), (0, .034, 0)], .0032, 5, 5), (lerp(-.69, -.30, t), .866, 1.2 - .44))
    for i in range(66 if fine else 0):
        x = lerp(-.68, .50, i / 65)
        m.join(box(.011, .034, .055, slot=3), (x - .02, .897, 1.2 - .70))
        m.join(box(.010, .008, .075, slot=4), (x - .02, .889, 1.2 - .70))
    # Keyboard, cheeks, fall board and key slip.
    m.join(box(1.54, .06, .40, .006, 2), (0, .625, 1.2 - .20))
    m.join(box(1.30, .050, .022, .005, 2), (0, .672, 1.2 - .012))
    side = [(0, .0), (.27, .0), (.27, .31), (.225, .31), (.19, .29), (.165, .24), (.14, .19), (.10, .165), (.03, .16), (.006, .15), (0, .13)]
    for s in (-1, 1):
        m.join(prism(side, .055), (s * .7425, .665, 1.2), (0, 90, 0))
        m.join(box(.075, .075, .15, .006, 2), (s * .655, .665, 1.2 - .09))
    pitch = 1.225 / 52
    for i in range(52):
        x = -1.225 / 2 + (i + .5) * pitch
        h = pitch / 2 - .0005
        slab(m, [(x - h, 1.177), (x + h, 1.177), (x + h, 1.027), (x - h, 1.027)], .732, .0014, .018, 2)
        if (i + 5) % 7 not in (2, 6) and i < 51:
            m.join(Mesh().join(box(.0105, .012, .095, .002 if fine else 0, 1, 3)).bend(lambda a, b, c: (a * (1 - 10 * b), b, c - 6 * b * max(0, c) * .2)), (x + pitch / 2, .732, 1.2 - .126))
    m.join(box(1.232, .004, .012, slot=4), (0, .733, 1.2 - .176))
    m.join(rail(1.225, [(.0, 0), (.018, .004), (.016, .07), (.006, .13), (-.028, .195), (-.04, .20)]), (0, .735, 1.2 - .20))
    m.join(rail(.22, [(.0, 0), (.0012, .0002), (.0012, .012), (0, .012)], 1), (0, .835, 1.2 - .1838 + .001), (-9, 0, 0))
    m.join(box(1.46, .022, .20, .004, 1), (0, .945, 1.2 - .32))
    # Music desk.
    desk = Mesh()
    desk.join(box(.92, .022, .12, .005, 1), (0, 0, .02))
    desk.join(sweep(smooth_line([(-.42, .02), (.42, .02), (.43, .13), (.36, .225), (.18, .255), (0, .27), (-.18, .255), (-.36, .225), (-.43, .13), (-.42, .02)], 4)[:-1],
                    [(0, -.007), (0, .007), (-.05, .007), (-.05, -.007)], True, 0, 40, ring=True), (0, 0, -.03), (-16, 0, 0))
    desk.join(prism(rect(.80, .19, .035), .008), (0, 0, -.034), (-16, 0, 0))
    m.join(desk, (0, .968, 1.2 - .40))
    # Lid: main leaf with the front leaf folded back on it.
    top = Mesh()
    grown = inset(-.016)
    leaf = [(w + .016, .42)] + [p for p in grown if p[1] > .43] + [(-w, .42)]
    leaf = [(max(x, -w), y) for x, y in leaf]
    top.join(prism([(x + w, y) for x, y in leaf], .020), (0, .010, 0), (-90, 0, 0))
    top.join(prism([(0, .43), (2 * w + .016, .43), (2 * w + .016, .60), (0, .60)], .018), (0, .031, 0), (-90, 0, 0))
    m.join(top, (-w, .982, 1.2), (0, 0, lid))
    a = lid * pi / 180
    reach = 1.44 * cos(a)
    m.join(blade([(-w + 1.44, .97, 1.2 - .92), (-w + reach * cos(a), .982 + reach * sin(a), 1.2 - .92)], .008, .015, (0, 0, 1), 8))
    m.join(cylinder(.014, .012, 12, slot=1), (-w + 1.44, .972, 1.2 - .92))
    for y in (.75, 1.35, 1.95): m.join(cylinder(.007, .09, 10, slot=1), (-w - .004, .984, 1.2 - y), (90, 0, 0))
    # Legs, casters and pedal lyre.
    leg = lathe([(0, .09), (.026, .09), (.026, .115), (.032, .125), (.027, .14), (.036, .30), (.049, .47), (.055, .54), (.048, .555), (.060, .575), (.066, .60), (.066, .628), (0, .628)], 28 if fine else 16, crease=50)
    for x, z in ((-.64, .24), (.64, .24), (-.30, 2.18)):
        m.join(leg, (x, 0, 1.2 - z))
        m.join(lathe([(0, .055), (.021, .055), (.028, .075), (.028, .092), (0, .092)], 20 if fine else 12, 1), (x, 0, 1.2 - z))
        m.join(cylinder(.027, .018, 20, bevel=.004, slot=1), (x - .009, .027, 1.2 - z), (0, 0, -90))
    for s in (-1, 1):
        m.join(tube(smooth_line([(s * .085, .64, 1.2 - .42), (s * .115, .52, 1.2 - .42), (s * .06, .36, 1.2 - .42), (s * .095, .16, 1.2 - .42)], 4), .013, 10))
        m.join(tube([(s * .08, .15, 1.2 - .47), (s * .08, .64, 1.2 - .85)], .006, 6, 1))
    m.join(box(.27, .055, .13, .008, 2), (0, .105, 1.2 - .42))
    for x in (-.065, 0, .065):
        m.join(tube([(x * .4, .14, 1.2 - .42), (x * .4, .64, 1.2 - .42)], .004, 6, 1))
        m.join(blade(smooth_line([(x, .118, 1.2 - .37), (x, .122, 1.2 - .30), (x, .108, 1.2 - .23), (x, .100, 1.2 - .19)], 3), [.010, .010, .010, .011, .013, .016, .020, .024, .021, .012], .005, sides=10, slot=1))
    return m


def piano_bench():
    """A tufted artist bench. Slots: 0 lacquer, 1 leather, 2 brass."""
    m = Mesh()
    spots = [(x, z) for x in (-.27, -.09, .09, .27) for z in (-.08, .08)] + [(x, 0) for x in (-.36, -.18, 0, .18, .36)]
    m.join(cushion(.86, .055, .37, .03, 32, 18, spots, 1, .005, .022, .03), (0, .43, 0))
    m.join(box(.84, .10, .35, .008, 2), (0, .33, 0))
    for x in (-.37, .37):
        for z in (-.13, .13):
            m.join(lathe([(0, 0), (.014, 0), (.017, .02), (.020, .20), (.026, .31), (.03, .335), (0, .335)], 20, crease=50), (x, 0, z))
            m.join(cylinder(.0165, .03, 16, .0185, slot=2), (x, 0, z))
    for s in (-1, 1):
        m.join(cylinder(.032, .03, 24, bevel=.006, slot=2), (s * .425, .38, 0), (0, 0, -s * 90))
    return m


# ---- Gothic stonework ------------------------------------------------------
def pointed(width, spring=0.0, sharp=1.0, n=14):
    """The inner line of an arch from its right foot over the top to its left foot. sharp is radius / width: 0.5 is round, 1 is equilateral."""
    r, h = width * sharp, width / 2
    top = acos((r - h) / r)
    right = [(h - r + r * cos(top * i / n), spring + r * sin(top * i / n)) for i in range(n + 1)]
    line = ([(h, 0)] if spring > 0 else []) + right
    return line + [(-x, y) for x, y in reversed(line[:-1])]


def arch_rise(width, sharp=1.0): return sqrt((width * sharp) ** 2 - (width * sharp - width / 2) ** 2)


def moulded_arch(width, spring, sharp=1.0, size=.3, depth=.6, n=14, slot=0):
    """An arch with stepped, rounded orders on both faces. size is its thickness."""
    d, s = depth / 2, size
    front = [(s, d * .62), (s * .94, d * .72), (s * .8, d * .72), (s * .74, d * .8), (s * .74, d * .92), (s * .64, d), (s * .52, d), (s * .44, d * .9), (s * .42, d * .74), (s * .32, d * .72),
             (s * .26, d * .8), (s * .16, d * .82), (s * .08, d * .74), (s * .08, d * .5), (0, d * .42)]
    return sweep(pointed(width, spring, sharp, n), [(s, -d * .62)] + front + [(o, -z) for o, z in reversed(front)][:-1], ring=True, slot=slot, crease=28)


def stem(height, r, sides=14, base=True, slot=0):
    """A slim gothic shaft with a turned base and a bell capital."""
    line = [(0, 0), (r * 1.9, 0), (r * 1.9, r * .5), (r * 1.55, r * .7), (r * 1.7, r * 1.0), (r * 1.35, r * 1.35), (r * 1.15, r * 1.5), (r, r * 1.8)] if base else [(r, 0)]
    c = min(r * 4.2, height * .12)
    line += [(r, height - c), (r * 1.22, height - c * .95), (r * 1.22, height - c * .88), (r * 1.02, height - c * .84), (r * 1.08, height - c * .5), (r * 1.5, height - c * .24), (r * 1.95, height - c * .2), (r * 1.95, height), (0, height)]
    return lathe(line, sides, slot, crease=32)


def cluster(height, core=.26, shafts=8, r=.07, leaves=True, slot=0, plinth=.32):
    """A clustered gothic pier: round core, attached shafts, moulded plinth and a leafy capital."""
    m = Mesh()
    foot = core + r
    m.join(lathe([(0, 0), (foot * 1.42, 0), (foot * 1.42, plinth * .55), (foot * 1.34, plinth * .66), (foot * 1.34, plinth * .9), (foot * 1.25, plinth), (0, plinth)], 8, slot, smooth=False), rot=(0, 22.5, 0))
    m.join(cylinder(core, height - plinth, 24, slot=slot), (0, plinth, 0))
    for p, _ in around(shafts, core + r * .55):
        m.join(stem(height - plinth - .16, r, 10, slot=slot), (p[0], plinth, p[2]))
    m.join(lathe([(0, height - .16), (foot * 1.28, height - .16), (foot * 1.34, height - .10), (foot * 1.45, height - .06), (foot * 1.45, height), (0, height)], 8, slot, smooth=False), rot=(0, 22.5, 0))
    if leaves:
        for ring, (y, size) in enumerate(((height - .58, .20), (height - .40, .23))):
            for p, turn in around(shafts * 2, core + r * 1.35, ring * pi / shafts / 2):
                leaf = Mesh()
                curl = [(0, 0, 0), (0, size * .45, .02), (0, size * .85, .055), (0, size, .105), (0, size * .9, .135)]
                leaf.grid([[(q[0] + x * width, q[1], q[2] - abs(x) * .012) for x in (-1, 0, 1)] for q, width in zip(curl, (.03, .055, .06, .045, .014))], slot=slot)
                m.join(leaf, (p[0], y, p[2]), (0, turn, 0))
    return m


def rib_vault(width, depth, sharp=.72, rib=.075, n=10, web=0, stone=1, wall_ribs=True):
    """One ribbed bay that springs from Y = 0 at its four corners and is seen from below. Slots: web, stone."""
    m = Mesh()
    r, h = width * sharp, width / 2
    rise = arch_rise(width, sharp)
    def height(u): return sqrt(max(0, r * r - (abs(u) * h + r - h) ** 2))
    for turn in range(4):
        rows = []
        for j in range(n + 1):
            t = j / n
            row = []
            for i in range(2 * n + 1):
                s = i / n - 1
                a, b = s * t, t
                x, z = ((a, b), (b, -a), (-a, -b), (-b, a))[turn]
                row.append((x * h, height(s * t) + .10 * (1 - t) * t * (1 - abs(s)) * rise * .4, z * depth / 2))
            rows.append(row)
        m.grid(rows, slot=web)
    for s in (-1, 1):
        line = [(u * h, height(u) - rib * .3, u * s * depth / 2) for u in (sin(pi / 2 * i / 14) for i in range(-14, 15))]
        for size, drop in ((1.0, 0), (.55, rib * .85)):
            m.join(tube([(x, y - drop, z) for x, y, z in line], rib * size, 8, stone, caps=False))
    m.join(lathe([(0, -.10), (.05, -.10), (.09, -.07), (.13, -.06), (.15, -.02), (.16, .06), (0, .06)], 20, stone), (0, rise - rib, 0), scale=(rib / .07,) * 3)
    if wall_ribs:
        for z in (-depth / 2, depth / 2):
            m.join(tube([(u * h, height(u) - rib * .2, z) for u in (sin(pi / 2 * i / 14) for i in range(-14, 15))], rib * 1.3, 8, stone, caps=False))
        for x in (-h, h):
            m.join(tube([(x, height(u) - rib * .2, u * depth / 2) for u in (sin(pi / 2 * i / 14) for i in range(-14, 15))], rib * 1.1, 8, stone, caps=False))
    return m


def foil(count, r, n=8, start=pi / 2):
    """A foiled opening: `count` round lobes about the centre."""
    out, spread = [], pi / count
    c = r / (1 + sin(spread))
    lobe = c * sin(spread) * 1.02
    for k in range(count):
        a = start + tau * k / count
        for i in range(n):
            b = a - (pi / 2 + spread) * .98 + (pi + 2 * spread) * .98 * i / n
            out.append((c * cos(a) + lobe * cos(b), c * sin(a) + lobe * sin(b)))
    return out


def ring_bar(points, size, slot=0, closed=True, crease=30):
    """A stone tracery bar with a rounded nose on both faces, centred on z = 0."""
    s = size
    half = [(s, 0), (s * .8, s * .8), (0, s * 1.3), (-s * .8, s * .8), (-s, 0)]
    return sweep(points, half + [(o, -z) for o, z in half[-2:0:-1]], closed, slot, max(crease, 40), ring=True)


def rose_sector(radius=2.4, petals=12, stone=0, lead=1, glass=2, colours=5, seed=3):
    """One petal of a rose window that faces +Z about the origin: moulded rim, a petal light, a foiled roundel and leaded glass.
    Slots: stone, lead, then `colours` glass slots. See rose_window()."""
    rng, m, r = random.Random(seed), Mesh(), radius
    half = pi / petals
    def arc(q, n=8): return [(q * cos(lerp(-half, half, i / n)), q * sin(lerp(-half, half, i / n))) for i in range(n + 1)]
    m.join(sweep(arc(r, 10), [(.0, -.20), (.22, -.20), (.26, -.12), (.26, .14), (.20, .20), (.13, .17), (.10, .22), (.03, .22), (.0, .14), (-.05, .12), (-.09, .16), (-.12, .10), (-.12, -.10), (-.05, -.14)], False, stone, 28, ring=True))
    b = r * .017
    inner, middle = r * .20, r * .62
    m.join(ring_bar(arc(inner, 4), b * 1.35, stone, False)); m.join(ring_bar(arc(middle, 7), b * 1.1, stone, False))
    m.join(ring_bar([(inner * (.55 + .27 * (1 - (2 * i / 6 - 1) ** 2) ** .5) * cos(a), inner * (.55 + .27 * (1 - (2 * i / 6 - 1) ** 2) ** .5) * sin(a)) for i, a in ((i, lerp(-half, half, i / 6)) for i in range(7))], b * .6, stone, False))
    outer, small = (middle + r * .96) / 2, (r * .96 - middle) / 2
    for a in (-half,):
        c, s_ = cos(a), sin(a)
        m.join(ring_bar([(c * t, s_ * t) for t in (inner, middle * .84)], b, stone, False)); m.join(ring_bar([(c * t, s_ * t) for t in (middle, r * .95)], b * .8, stone, False))
    reach = middle * .86
    w = reach * sin(half)
    m.join(ring_bar([(reach * cos(half) + w * sin(q), -w * cos(q)) for q in (pi * i / 12 for i in range(13))], b * .9, stone, False))
    m.join(ring_bar(circle(small * .92, 28, outer), b, stone)); m.join(ring_bar([(outer + x, y) for x, y in foil(4, small * .80, 5, 0)], b * .55, stone))
    # Separate panes with lead between.
    rings = [(inner * .02, inner * .55, 1), (inner * .55, inner, 1), (inner, r * .33, 2), (r * .33, r * .47, 2), (r * .47, middle, 4), (middle, outer, 4), (outer, r * .97, 4)]
    for q, (r0, r1, n) in enumerate(rings):
        for i in range(n):
            a0, a1 = lerp(-half, half, i / n), lerp(-half, half, (i + 1) / n)
            bow = lambda q_: [(q_ * cos(lerp(a0, a1, t / 3)), q_ * sin(lerp(a0, a1, t / 3))) for t in range(4)]
            tone = (q * 2 + i % 2 + (1 if rng.random() < .22 else 0)) % colours
            pane = bow(r1) + bow(r0)[::-1]
            for z, turn in ((.004, 1), (-.004, -1)): m.face([m.point((x, y, z)) for x, y in pane][::turn], glass + tone)
            m.join(tube([(r0 * cos(a0), r0 * sin(a0), 0), (r1 * cos(a0), r1 * sin(a0), 0)], .009, 4, lead, caps=False))
        if r1 < r * .95: m.join(tube([(x, y, 0) for x, y in arc(r1, 6)], .010, 4, lead, caps=False))
    return m


def rose_window(s, name, radius, materials, at, petals=12, side=False, **more):
    """Add a whole rose window, facing +Z, or +X with `side`. Its petals share one mesh."""
    m = rose_sector(radius, petals, **more)
    if side: m = Mesh().join(m, rot=(0, 90, 0))
    for k in range(petals):
        turn = (360 / petals * k, 0, 0) if side else (0, 0, 360 / petals * k)
        if k: s.instance(name, f"{name}_{k}", at, turn)
        else: s.mesh(name, m, materials, at, turn)


def lancet(width, height, lights=2, stone=0, lead=1, glass=2, colours=5, seed=1, sharp=1.0):
    """A traceried window that faces +Z, with its sill on Y = 0. Slots: stone, lead, then `colours` glass slots."""
    rng, m = random.Random(seed), Mesh()
    rise = arch_rise(width, sharp)
    spring = height - rise
    outline = pointed(width, spring, sharp, 12)
    m.join(sweep(outline, [(.16, -.10), (.16, .06), (.10, .14), (.05, .10), (.0, .12), (-.03, .06), (-.03, -.06), (0, -.10)], ring=True, slot=stone, crease=28))
    m.join(box(width + .32, .10, .30, .02, 1, stone), (0, -.08, .02))
    w = width / lights
    b = width * .017
    low = spring * .98
    for i in range(1, lights): m.join(ring_bar([(-width / 2 + w * i, 0), (-width / 2 + w * i, low)], b, stone, False))
    for i in range(lights):
        x = -width / 2 + w * (i + .5)
        m.join(ring_bar([(x + px, low + py) for px, py in pointed(w * .97, 0, 1.0, 8)], b, stone, False))
    top = low + arch_rise(w) * .72 + width * .20
    r = width * .205
    m.join(ring_bar(circle(r, 36, 0, top), b, stone))
    m.join(ring_bar([(x, top + y) for x, y in foil(6 if lights > 2 else 4, r * .88, 5)], b * .7, stone))
    def half(y): return width / 2 if y <= spring else max(0, sqrt(max(0, (width * sharp) ** 2 - (y - spring) ** 2)) - (width * sharp - width / 2))
    rows, cols = round(height / (w * .42)), lights * 3
    for j in range(rows):
        y0, y1 = height * j / rows, height * (j + 1) / rows
        for i in range(cols):
            u0, u1 = 2 * i / cols - 1, 2 * (i + 1) / cols - 1
            pane = [(u0 * half(y0), y0), (u1 * half(y0), y0), (u1 * half(y1), y1), (u0 * half(y1), y1)]
            border = i % 3 != 1
            tone = j % 2 if border else 2 + (j // 2 + i // 3) % (colours - 2) if j % 4 < 3 else 0
            if rng.random() < .04: tone = rng.randrange(colours)
            for z, turn in ((.004, 1), (-.004, -1)): m.face([m.point((x, y, z)) for x, y in pane][::turn], glass + tone)
        m.join(box(2 * half(y0), .012, .014, slot=lead), (0, y0 - .006, 0))
    for i in range(1, cols):
        u = 2 * i / cols - 1
        m.join(tube([(u * half(height * j / rows), height * j / rows, 0) for j in range(rows)], .006, 4, lead, caps=False))
    return m


def ashlar(width, height, course=.36, block=.8, seed=1, tones=2, gap=.006, inside=None, relief=.006):
    """A wall face of cut stones that faces +Z on z = 0, cheap enough for a whole nave. inside(x, y) is True where stones are left out."""
    rng, m = random.Random(seed), Mesh()
    n = max(1, round(height / course))
    ch = height / n
    for j in range(n):
        x = -width / 2 - rng.random() * block * .7
        while x < width / 2:
            e = x + block * rng.uniform(.7, 1.25)
            a, b, y0, y1 = max(x, -width / 2), min(e, width / 2), j * ch, (j + 1) * ch
            x = e
            if b - a < .03 or inside and inside((a + b) / 2, (y0 + y1) / 2): continue
            z = rng.uniform(-relief, relief) * .6
            c = min(.012, (b - a) / 3)
            low = [m.point(p) for p in ((a + gap / 2, y0 + gap / 2, -.03), (b - gap / 2, y0 + gap / 2, -.03), (b - gap / 2, y1 - gap / 2, -.03), (a + gap / 2, y1 - gap / 2, -.03))]
            top = [m.point(p) for p in ((a + c, y0 + c, z), (b - c, y0 + c, z), (b - c, y1 - c, z), (a + c, y1 - c, z))]
            tone = rng.randrange(tones)
            m.face(top, tone)
            for i in range(4): m.face((low[i], low[(i + 1) % 4], top[(i + 1) % 4], top[i]), tone)
    return m


def pew(width=2.2):
    """A church pew that faces -Z, toward the altar. One wood slot."""
    m = Mesh()
    side = [(-.30, 0), (.30, 0), (.30, .06), (.25, .10), (.25, .40), (.303, .46), (.312, .62), (.298, .80), (.32, .90), (.28, .955), (.21, .96), (.165, .91), (.19, .80), (.16, .63), (.07, .53), (-.15, .505), (-.24, .47), (-.25, .42), (-.21, .36), (-.24, .10), (-.30, .06)]
    for x in (-width / 2, width / 2):
        end = prism(side, .06)
        m.join(end, (x, 0, 0), (0, -90, 0))
        for f in (-1, 1): m.join(picture_frame(.30, .26, .45), (x + f * .030, .10, 0), (0, f * 90, 0))
    m.join(box(width, .035, .40, .01, 1), (0, .42, -.02))
    m.join(box(width, .10, .025, .004, 1), (0, .32, -.18))
    m.join(box(width, .46, .025, .004, 1), (0, .44, .20), (9, 0, 0))
    m.join(box(width, .05, .07, .014, 2), (0, .895, .275))
    n = max(2, round(width / .55))
    for i in range(n): m.join(picture_frame(width / n - .08, .26, .5), (-width / 2 + (i + .5) * width / n, .53, .232), (9, 0, 0))
    m.join(box(width, .02, .14, .005, 1), (0, .62, .33))
    return m


# ---- Plants ----------------------------------------------------------------
def leaf_blade(m, base, out, size, width, droop=.5, fold=.18, slot=0, steps=5, wave=0.0, shape=1.0, phase=0.0):
    """A broad leaf on two rows of quads, folded along its rib. shape above 1 moves the widest part toward the tip."""
    flat = unit((out[0], 0, out[2])) if hypot(out[0], out[2]) > 1e-3 else (1, 0, 0)
    side = (-flat[2], 0, flat[0])
    rows = []
    d = unit(out)
    p = base
    for i in range(steps + 1):
        t = i / steps
        w = width * sin(pi * t ** shape) ** .75 if 0 < t < 1 else width * .04
        up = unit(cross(side, d))
        if up[1] < 0: up = mul(up, -1)
        lift = fold * w + wave * w * sin(phase + i * 2.4)
        rows.append([add(p, add(mul(side, -w), mul(up, lift))), p, add(p, add(mul(side, w), mul(up, lift)))])
        p = add(p, mul(d, size / steps))
        d = unit(add(d, (0, -droop / steps, 0)))
    m.grid(rows, slot=slot)


def prune(m, size, slot=0):
    """Drop the thinnest twigs of a kit tree, which its leaves hide."""
    keep = [i for i, f in enumerate(m.faces) if m.slots[i] != slot or min(length(sub(m.points[a], m.points[b])) for a, b in zip(f, f[1:] + f[:1])) > size]
    m.faces, m.slots, m.smooth = [m.faces[i] for i in keep], [m.slots[i] for i in keep], [m.smooth[i] for i in keep]
    return m


def fiddle_fig(height=1.9, seed=4, leaves=95, size=.27):
    """An indoor fig tree. Slots: 0 bark, 1 and 2 leaves."""
    rng, m = random.Random(seed), Mesh()
    for k, (x, z, h) in enumerate(((0, 0, 1.0), (.045, .03, .82), (-.04, .025, .70))):
        line = smooth_line([(x, 0, z), (x * 1.6 + rng.uniform(-.03, .03), h * height * .35, z * 1.8), (x * 3 + rng.uniform(-.05, .05), h * height * .7, z * 3), (x * 4.2, h * height * .97, z * 4)], 5)
        m.join(tube(line, [lerp(.017, .006, i / 15) for i in range(16)], 8))
        n = round(leaves * h / 2.52)
        for i in range(n):
            t = lerp(.36, 1.0, (i + rng.random() * .5) / n)
            p = line[min(15, round(t * 15))]
            a = i * 2.4 + k
            rise = lerp(.05, 1.1, max(0, t - .35) / .65) + rng.uniform(-.2, .2)
            out = unit((cos(a), rise, sin(a)))
            q = add(p, mul(out, .05))
            m.join(tube([p, q], .0028, 4, 0, caps=False))
            leaf_blade(m, q, out, size * rng.uniform(.75, 1.1), size * .30, rng.uniform(.5, 1.1), .16, 1 + (rng.random() < .4), 5, .12, 1.35, rng.random() * 6)
    return m


def fern(radius=.55, seed=1, fronds=16, pairs=15, tones=2, droop=1.0):
    """Arching fronds with real leaflets. One slot for each tone."""
    rng, m = random.Random(seed), Mesh()
    for k in range(fronds):
        a, r = k * 2.4, radius * rng.uniform(.7, 1.1)
        out, side = (cos(a), 0, sin(a)), (-sin(a), 0, cos(a))
        rise = rng.uniform(.7, 1.35)
        spine = [add(mul(out, r * t), (0, r * (rise * t - droop * rise * .85 * t * t), 0)) for t in (i / pairs for i in range(pairs + 1))]
        tone = rng.randrange(tones)
        m.join(tube(spine[::3], .004 * radius / .5, 3, tone, caps=False))
        for i in range(1, pairs + 1):
            t = i / pairs
            w = r * .25 * sin(pi * min(1, t * .8 + .2)) ** .8 + .008
            for s in (-1, 1):
                p = spine[i - 1] if i > 1 else spine[1]
                tip = add(add(p, mul(side, s * w)), add(mul(out, w * .35), (0, -w * .22, 0)))
                mid = mix(p, tip, .45)
                m.face([m.point(q) for q in (p, add(mid, mul(out, -r * .018)), tip, add(mid, add(mul(out, r * .034), (0, .003, 0))))], tone, True)
    return m


def banana(height=2.6, seed=1, leaves=9, stem_slot=0):
    """A banana plant with torn leaves. Slots: 0 stem, 1 and 2 leaves."""
    rng, m = random.Random(seed), Mesh()
    m.join(tube([(0, 0, 0), (.02, height * .25, 0), (.03, height * .5, .02)], [height * .035, height * .028, height * .018], 10, stem_slot))
    for k in range(leaves):
        a = k * 2.4 + rng.uniform(-.2, .2)
        out, side = (cos(a), 0, sin(a)), (-sin(a), 0, cos(a))
        size, rise = height * rng.uniform(.50, .66), rng.uniform(.7, 1.5)
        root = (.03, height * lerp(.36, .5, k / leaves), .02)
        n = 14
        spine = [add(root, add(mul(out, size * t * .9), (0, size * (rise * t - (.55 + .45 * rise) * t * t), 0))) for t in (i / n for i in range(n + 1))]
        m.join(tube(spine[::2], [.016 * height / 2.6 * (1 - .8 * i / 7) for i in range(8)], 5, 1, caps=False))
        w = size * .19
        tone = 1 + rng.randrange(2)
        for s in (-1, 1):
            for i in range(3, n):
                t0, t1 = i / n, (i + 1) / n
                e = lambda t: w * sin(pi * min(1, (t - .18) / .82) ** .8) ** .6 if t > .18 else 0
                tear = rng.uniform(.0, .05) * size if rng.random() < .55 else 0
                sag = rng.uniform(.25, .5)
                a0, a1 = add(spine[i], add(mul(side, s * e(t0)), (0, -e(t0) * sag, 0))), add(spine[i + 1], add(mul(side, s * e(t1)), add(mul(out, -tear), (0, -e(t1) * sag, 0))))
                q = [m.point(p) for p in (spine[i], a0, a1, spine[i + 1])]
                m.face(q if s > 0 else q[::-1], tone, True)
    return m


def monstera(radius=.6, seed=1, leaves=16, size=.32):
    """Split-leaf philodendron. Slots: 0 stems, 1 and 2 leaves."""
    rng, m = random.Random(seed), Mesh()
    cuts = 6
    for k in range(leaves):
        a = k * 2.4
        reach = radius * lerp(.35, 1.0, (k + .5) / leaves)
        top = (cos(a) * reach, radius * lerp(1.7, .55, k / leaves) * rng.uniform(.9, 1.1), sin(a) * reach)
        m.join(tube(smooth_line([(0, 0, 0), (top[0] * .4, top[1] * .7, top[2] * .4), top], 4), .006, 5, 0, caps=False))
        out = unit((cos(a), -.35, sin(a)))
        side = (-sin(a), 0, cos(a))
        up = cross(side, out)
        if up[1] < 0: up = mul(up, -1)
        s, tone = size * rng.uniform(.75, 1.15), 1 + rng.randrange(2)
        def at(u, v): return add(top, add(add(mul(out, u * s), mul(side, v * s)), mul(up, s * (.10 * abs(v) - .22 * u * u + .02 * sin(9 * v)))))
        wide = lambda u: .52 * max(0, sin(pi * min(1, (u + .22) / 1.22) ** .75)) ** .7
        for sign in (-1, 1):
            for c in range(cuts):
                u0, u1 = lerp(-.12, .92, c / cuts), lerp(-.12, .92, (c + 1) / cuts)
                gap = .30 if 0 < c else .1
                q = [m.point(p) for p in (at(max(0, u0), 0), at(u0 + .03, sign * wide(u0) * .5), at(u0 + .10 * (1 - c / cuts) + .03, sign * wide(u0 + .04)), at(lerp(u0, u1, 1 - gap * .4) + .10, sign * wide(u1) * .98), at(lerp(u0, u1, 1 - gap * .55) + .03, sign * wide(u1) * .5), at(max(.02, u1), 0))]
                m.face(q if sign > 0 else q[::-1], tone, True)
    return m


def trailing(radius=.3, drop=.7, strands=26, seed=1, tones=2, leaf=.05):
    """A hanging basket plant: trailing stems with small leaves. One slot for each tone."""
    rng, m = random.Random(seed), Mesh()
    for k in range(strands):
        a, r = k * 2.4, radius * rng.uniform(.75, 1.15)
        fall = drop * rng.uniform(.35, 1.1)
        line = smooth_line([(0, .02, 0), (cos(a) * r * .6, .10 * rng.uniform(.6, 1.6), sin(a) * r * .6), (cos(a) * r, -.02, sin(a) * r), (cos(a) * r * 1.1, -fall, sin(a) * r * 1.1)], 5)
        m.join(tube(line[::3], .003, 3, 0, caps=False))
        for p in line[2:]:
            for _ in range(2):
                b = rng.uniform(0, tau)
                leaf_blade(m, p, (cos(b), rng.uniform(-.4, .4), sin(b)), leaf * rng.uniform(.8, 1.4), leaf * .36, .7, .1, rng.randrange(tones), 2)
    return m


def urn(height=.8, radius=.5, slot=0, soil=1):
    """A turned garden urn on a square foot, with soil. Slots: stone, soil."""
    h, r = height, radius
    m = Mesh()
    m.join(box(r * 1.15, h * .09, r * 1.15, .012, 2, slot))
    line = [(0, .09), (.50, .09), (.52, .13), (.44, .17), (.30, .21), (.24, .27), (.26, .31), (.34, .33), (.34, .36), (.30, .38), (.50, .44), (.74, .54), (.84, .66), (.82, .78), (.80, .84),
            (.86, .87), (.86, .90), (.92, .92), (1.0, .955), (1.0, .985), (.96, 1.0), (.88, .985), (.80, .95), (.76, .86)]
    m.join(lathe([(x * r, y * h) for x, y in line], 44, slot, crease=40))
    m.join(lathe([(r * .78, h * .90), (r * .4, h * .925), (0, h * .93)], 32, soil))
    for k in range(20):
        m.join(blade(smooth_line([(0, h * .42, r * .47), (0, h * .53, r * .745), (0, h * .64, r * .855)], 3), [.004, .02, .032, .036, .034, .022, .004], .010 * r / .5, (0, .5, 1), 6, slot), rot=(0, 18 * k, 0))
    return m


def lamp_post(height=2.9, slot=0, glow=1, glass=2):
    """A Victorian garden lantern on a turned iron post. Slots: iron, lamp, glass."""
    m, h = Mesh(), height
    m.join(lathe([(0, 0), (.17, 0), (.17, .06), (.14, .10), (.12, .22), (.145, .26), (.10, .32), (.065, .42), (.05, .55), (.062, .57), (.05, .60), (.036, .75), (.030, h - .72), (.05, h - .68), (.032, h - .64), (.03, h - .56), (.075, h - .52), (.02, h - .50), (0, h - .50)], 24, slot, crease=40))
    m.join(tube([(-.16, h - .74, 0), (.16, h - .74, 0)], .011, 8, slot))
    for s in (-1, 1): m.join(sphere(.02, 10, 6, slot), (s * .165, h - .74, 0))
    m.join(lathe([(.075, h - .50), (.125, h - .16)], 6, glass, smooth=False))
    for p, _ in around(6, 1, pi / 6): m.join(tube([(p[0] * .078, h - .50, p[2] * .078), (p[0] * .128, h - .16, p[2] * .128)], .006, 6, slot))
    m.join(lathe([(.10, h - .165), (.155, h - .16), (.155, h - .145), (.10, h - .06), (.045, h - .02), (.03, h), (.018, h + .03), (.026, h + .05), (0, h + .085)], 6, slot, smooth=False))
    m.join(lathe([(0, h - .46), (.022, h - .45), (.036, h - .38), (.03, h - .30), (0, h - .25)], 16, glow, crease=180))
    return m


# ---- Church things ---------------------------------------------------------
def holed_wall(width, height, thick, x, y, r, n=72):
    """A slab on Y = 0 with a round hole at (x, y)."""
    angles = sorted([tau * i / n for i in range(n)] + [atan2(b - y, a - x) % tau for a in (-width / 2, width / 2) for b in (0, height)])
    outer = []
    for a in angles:
        c, s_ = cos(a), sin(a)
        reach = min([((width / 2 if c > 0 else -width / 2) - x) / c if abs(c) > 1e-9 else 1e9, ((height if s_ > 0 else 0) - y) / s_ if abs(s_) > 1e-9 else 1e9])
        outer.append((x + reach * c, y + reach * s_))
    return prism(outer, thick, hole=[(x + r * cos(a), y + r * sin(a)) for a in angles])


def blind_arcade(count, pitch=.8, height=2.0, slot=0):
    """Small arches on slim shafts against a wall, facing +Z on z = 0."""
    m, w = Mesh(), pitch - .13
    shaft = stem(height - arch_rise(w, .8) - .12, .035, 10)
    for i in range(count + 1): m.join(shaft, (pitch * (i - count / 2), .20, .09))
    for i in range(count):
        line = pointed(w, 0, .8, 7)
        m.join(sweep(line, [(.075, 0), (.075, .08), (.05, .13), (.02, .13), (.0, .09), (-.015, .05), (-.015, 0)], crease=28), (pitch * (i + .5 - count / 2), height - arch_rise(w, .8) + .08, 0))
    m.join(box(pitch * count + .16, .20, .22, .02, 2), (0, 0, .09))
    return m.join(rail(pitch * count + .16, [(0, 0), (.10, .02), (.14, .05), (.15, .09), (0, .13)]), (0, height + .16, 0)).set(slot)


def candle_stand(height=1.25, wax=.42, r=.045):
    """A turned brass pricket stand with one large candle. Slots: brass, wax, flame, wick."""
    m, h = Mesh(), height
    m.join(lathe(smooth_line([(.16, .05), (.13, .09), (.06, .12), (.035, .17), (.055, .21), (.03, .26), (.022, h * .45), (.05, h * .50), (.022, h * .55), (.020, h * .82), (.045, h * .87), (.02, h * .90), (.04, h * .94), (.115, h * .975), (.125, h)], 3) + [(0, h - .01)], 32, crease=60))
    for p, turn in around(3, .15): m.join(blade([(p[0] * .5, .09, p[2] * .5), (p[0] * 1.05, .035, p[2] * 1.05), (p[0] * 1.25, .012, p[2] * 1.25)], [.018, .024, .026], [.016, .014, .012], sides=8))
    c = candle(wax, r)
    c.slots = [k + 1 for k in c.slots]
    return m.join(c, (0, h - .01, 0))
