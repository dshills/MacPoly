"""Leaf Knight: the shapes, the skeleton and the poses. Meters, sole on Y = 0, facing +Z. His right hand (sword) is on -X."""
from math import asin
from kit import *

# ---- Skeleton: joint places in the rest pose --------------------------------
BONES = {"Hips": (None, (0, .37, 0)), "Spine": ("Hips", (0, .44, 0)), "Chest": ("Spine", (0, .53, 0)), "Head": ("Chest", (0, .685, .005)),
         "Crest": ("Head", (0, 1.02, .05))}
for side, k in (("R", -1), ("L", 1)):
    BONES |= {f"Upper Arm {side}": ("Chest", (k * .165, .625, 0)), f"Lower Arm {side}": (f"Upper Arm {side}", (k * .262, .512, 0)), f"Hand {side}": (f"Lower Arm {side}", (k * .345, .395, .018)),
              f"Upper Leg {side}": ("Hips", (k * .083, .355, 0)), f"Lower Leg {side}": (f"Upper Leg {side}", (k * .092, .215, .010)), f"Foot {side}": (f"Lower Leg {side}", (k * .097, .080, -.008)), f"Toes {side}": (f"Foot {side}", (k * .097, .004, .097))}
for name, x in (("R", -.13), ("C", 0), ("L", .13)):
    BONES |= {f"Cloak {name}": ("Chest", (x, .55, -.15)), f"Cloak Low {name}": (f"Cloak {name}", (x * 1.25, .36, -.20))}


def smooth_pair(a, b, t): return {a: 1 - t, b: t} if 0 < t < 1 else {b: 1.0} if t >= 1 else {a: 1.0}


# ---- Leaves ------------------------------------------------------------------
# (along, half width, how far the edge runs ahead of the rib): one bold beech leaf with a drawn-out tip
BROAD = ((0, .10, 0), (.06, .30, 0), (.11, .50, 0), (.17, .68, .01), (.23, .79, .01), (.30, .93, .02), (.38, 1.0, .02), (.46, .985, .02), (.54, .90, .02), (.62, .76, .02), (.71, .55, .02), (.80, .33, .01), (.90, .14, 0), (1, 0, 0))
PLAIN = ((0, .42), (.20, .86), (.44, 1.0), (.70, .70), (.88, .30), (1, 0))


def leaf(path, normal, width, shape=PLAIN, fold=.22, thick=.008, half=False, curl=(0, 0)):
    """A closed blade along a path (function of 0..1) with a sharp rib. `normal` is its face at the start; half adds a row between rib and edge, curl lifts the two edges toward the tip."""
    m = Mesh()
    face, back = [], []
    for t, w, *ahead in shape:
        p, d = path(t), unit(sub(path(min(1, t + .03)), path(max(0, t - .03))))
        n = unit(sub(normal, mul(d, dot(normal, d)))); side = cross(d, n); w *= width / 2
        ahead = mul(sub(path(min(1, t + (ahead or [0])[0])), p), 1)
        at = lambda u, lift: m.point(add(add(p, mul(ahead, u * u)), add(mul(side, u * w), mul(n, lift))))
        if w < 1e-6: face.append([at(0, 0)] * (5 if half else 3)); back.append(face[-1]); continue
        edge = (at(-1, curl[0] * w * t), at(1, curl[1] * w * t))
        rib, under = at(0, -fold * w), at(0, -fold * w - thick)
        if half:
            face.append([edge[0], at(-.5, .02 * w), rib, at(.5, .02 * w), edge[1]])
            back.append([edge[0], at(-.5, .02 * w - thick), under, at(.5, .02 * w - thick), edge[1]])
        else: face.append([edge[0], rib, edge[1]]); back.append([edge[0], under, edge[1]])
    for rows, flip in ((face, False), (back, True)):
        for a, b in zip(rows, rows[1:]):
            for i in range(len(a) - 1):
                q = []
                for c in (a[i], a[i + 1], b[i + 1], b[i]):
                    if c not in q: q.append(c)
                if len(q) > 2: m.face(q if flip else q[::-1], 0, True)
    for end, flip in ((0, False),):
        q = [*face[end], *back[end][-2:0:-1]]
        m.face(q, 0, True)
    return m


def curve(*p):
    """A smooth path through points."""
    p = [sub(mul(p[0], 2), p[1]), *p, sub(mul(p[-1], 2), p[-2])]
    def at(t):
        t = clamp(t) * (len(p) - 3); i = min(int(t), len(p) - 4); t -= i; a, b, c, d = p[i:i + 4]
        return tuple(.5 * (2 * b[k] + (c[k] - a[k]) * t + (2 * a[k] - 5 * b[k] + 4 * c[k] - d[k]) * t * t + (3 * b[k] - a[k] - 3 * c[k] + d[k]) * t ** 3) for k in range(3))
    return at


# ---- Helmet ------------------------------------------------------------------
TURNS = [a * pi / 180 for a in (0, 5, 12, 21, 32, 43, 54, 65, 76, 88, 101, 114, 127, 140, 153, 166)]
TURNS = [*TURNS, pi, *(-a for a in TURNS[:0:-1])]


def helm(a, v, out=0.0):
    """A point of the helmet: a around from the front, v from -1 (neck) to 1 (top)."""
    f = max(0, cos(a))
    if v >= 0: r, y = max(0, 1 - v ** 2.3) ** (1 / 2.1), .858 + .178 * v
    else: r, y = 1 - .24 * v * v - .05 * v ** 4, .858 + .168 * v
    x, z = (.176 * r + out) * sin(a), (.180 * r + out) * cos(a)
    low = smoothstep(.35, -.75, v)
    z += .046 * f ** 5 * low - .012 * low * (cos(a) < 0) * cos(a)
    y += (.030 * (1 - cos(a)) / 2 - .012 * f ** 3) * smoothstep(-.2, -1, v)
    return x, y + out * .4 * max(0, v), z


def brow(a):
    a = abs(a) * 180 / pi
    return lerp(-.44, .165, smoothstep(1, 13, a)) + .13 * smoothstep(13, 50, a) - .37 * smoothstep(54, 84, a)


def cheek(a):
    a = abs(a) * 180 / pi
    return lerp(-.42, -.36, smoothstep(0, 30, a)) + .26 * smoothstep(40, 80, a) + .05 * smoothstep(74, 90, a)


def helmet():
    m = Mesh()
    ring = lambda f: [f(a) for a in TURNS]
    # The bowl: a turned-in lip, a raised brow band, then the dome.
    rows = [ring(lambda a: helm(a, brow(a) + .01, -.016)), ring(lambda a: helm(a, brow(a), .010)), ring(lambda a: helm(a, brow(a) + .115, .013)), ring(lambda a: helm(a, brow(a) + .14, .001))]
    for t in (.28, .50, .69, .84, .95): rows.append(ring(lambda a: helm(a, lerp(brow(a) + .14, 1, t))))
    ids = m.grid(rows, True)
    top = m.point((0, 1.037, 0))
    for i in range(len(TURNS)): m.face((ids[-1][i], ids[-1][(i + 1) % len(TURNS)], top), 0, True)
    # The face guard, pointed like the bow of a boat.
    rows = [ring(lambda a: helm(a, -1, -.022)), ring(lambda a: helm(a, -1.03, .012)), ring(lambda a: helm(a, -.90, .014)), ring(lambda a: helm(a, -.86, .002)),
            ring(lambda a: helm(a, lerp(-.86, cheek(a), .5), .0)), ring(lambda a: helm(a, cheek(a) - .02, .0)), ring(lambda a: helm(a, cheek(a), -.018))]
    m.grid(rows, True)
    for k in (-1, 1):  # round bolts at the temples
        m.join(lathe([(.036, 0), (.036, .008), (.024, .017), (0, .019)], 10, crease=40), (k * .168, .872, -.012), (0, 0, -90 * k))
    return m


def face():
    """The dark inside. Slot 1: eyes."""
    m = Mesh()
    rows = [[(.158 * cos(e) * sin(a), .852 + .16 * sin(e), .176 * cos(e) * cos(a) + .010 * exp(-(a / .5) ** 2)) for a in (lerp(-1.75, 1.75, i / 8) for i in range(9))] for e in (-.75, -.25, .25, .75)]
    m.grid(rows, slot=0)
    for k in (-1, 1):  # tall soft almonds, a little lower toward the nose: determined, not angry
        c, n = (k * .069, .846, .164), unit((k * .42, 0, 1))
        u = unit(cross((0, 1, 0), n)); up = cross(n, u)
        rim = [m.point(add(c, add(mul(u, .0335 * cos(tau * i / 10)), mul(up, .0425 * sin(tau * i / 10) * (1 if sin(tau * i / 10) < 0 else .50 + .42 * k * cos(tau * i / 10)))))) for i in range(10)]
        mid = m.point(add(c, mul(n, .012)))
        for i in range(10): m.face((rim[i], rim[(i + 1) % 10], mid), 1, True)
    return m


def crest():
    """One leaf on a strong stem that lies on the helmet and runs on as the rib of the leaf."""
    way = curve((0, 1.052, .030), (.004, 1.120, .000), (.020, 1.212, -.058), (.046, 1.285, -.142), (.080, 1.318, -.245), (.116, 1.300, -.345))
    m = leaf(way, unit((.52, .30, .80)), .300, BROAD, .36, .016, True, (.10, .22))
    lying = [helm(0, v, .006) for v in (.42, .62, .80, .93)]
    m.join(tube([*lying, (0, 1.047, .052), way(.06), *(add(way(t), mul(unit((.52, .30, .80)), -.040 * w)) for t, w in ((.2, .75), (.4, 1), (.6, .8), (.8, .35)))], [.013, .021, .025, .026, .026, .023, .018, .014, .010, .005], 8))
    return m


def smaller(m):
    """The head was judged a little too big for the body."""
    m.points = [add((0, .690, 0), mul(sub(p, (0, .690, 0)), .94)) for p in m.points]
    return m


# ---- Body --------------------------------------------------------------------
def ovals(rows, sides=16, caps=(False, False)):
    """Rings (y, half width, half depth, z) joined to a skin."""
    m = Mesh()
    ids = m.grid([[(w * cos(-tau * i / sides), y, z + d * sin(-tau * i / sides)) for i in range(sides)] for y, w, d, z in rows], True)
    if caps[0]: m.face(ids[0][::-1], 0, True)
    if caps[1]: m.face(ids[-1], 0, True)
    return m


PLATE = [(.440, .148, .130, .004), (.436, .158, .138, .004), (.455, .163, .144, .005), (.510, .175, .160, .010), (.570, .181, .166, .012), (.625, .160, .130, .003), (.668, .122, .098, .002), (.704, .080, .078, .003)]


def chest_front(x, y):
    """How far forward the breastplate reaches at a place seen from the front."""
    for a, b in zip(PLATE[2:], PLATE[3:]):
        if y <= b[0]: break
    _, w, d, z = mix(a, b, clamp((y - a[0]) / (b[0] - a[0])))
    return z + d * sqrt(max(.04, 1 - (x / w) ** 2)) + emblem(x, y)


CHEST_LEAF = [(.452, .004), (.468, .030), (.490, .058), (.518, .082), (.550, .097), (.582, .099), (.612, .088), (.640, .066), (.664, .040)]


def emblem(x, y):
    """The breastplate carries one broad leaf, pointing down, with a sharp keel."""
    for a, b in zip(CHEST_LEAF, CHEST_LEAF[1:]):
        if a[0] <= y <= b[0]:
            w = lerp(a[1], b[1], (y - a[0]) / (b[0] - a[0]))
            return .009 + .024 * (1 - abs(x) / w) if abs(x) < w else 0.0
    return 0.0


def torso():
    m = ovals([(.315, .100, .085, 0), (.345, .135, .118, 0), (.405, .146, .128, .002), (.452, .150, .134, .004)], 16)
    m.join(ovals(PLATE, 18))
    rows = []
    for y, w in CHEST_LEAF:
        flat = lambda x: chest_front(x, y) - emblem(x, y)
        rows.append([(-w, y, flat(-w) - .006), *((x, y, flat(x) + up) for x, up in ((-w * .97, .009), (-w * .5, .019), (0, .033), (w * .5, .019), (w * .97, .009))), (w, y, flat(w) - .006)])
    m.grid(rows, flip=True)
    return m


def belt():
    m = ovals([(.388, .146, .128, .002), (.386, .162, .144, .002), (.394, .168, .150, .002), (.424, .168, .150, .002), (.432, .160, .142, .002)], 16)
    m.join(lathe([(.040, 0), (.040, .008), (.030, .016), (.026, .012), (0, .016)], 10, crease=40), (0, .409, .146), (90, 0, 0))
    return m


def strap():
    """A band from his left shoulder to the right hip, with a buckle, and a pouch on the belt."""
    m = Mesh()
    rows = []
    for t in (0, .1, .22, .36, .5, .64, .78, .9, 1):
        x, y = lerp(.088, -.140, t), lerp(.695, .440, t)
        z = chest_front(x, y)
        n = unit((chest_front(x - .01, y) - chest_front(x + .01, y), chest_front(x, y - .01) - chest_front(x, y + .01), .02)); u = unit(cross(n, (-.228, -.255, 0)))
        rows.append([add((x, y, z), add(mul(u, a), mul(n, b))) for a, b in ((-.021, -.010), (-.018, .007), (.018, .007), (.021, -.010))])
    m.grid(rows)
    p = box(.082, .088, .048, .014, 1); m.join(p, (-.128, .325, .098), (-4, -50, 0))
    m.join(box(.090, .040, .056, .012, 1), (-.129, .383, .099), (-4, -50, 0))
    return m


def skirt():
    """Broad leaves hanging from the belt; the front stays a little open for the steps."""
    m = Mesh()
    for a in (22, -22, 62, -62, 102, -102):
        q = a * pi / 180; s, c = sin(q), cos(q)
        out = lambda r, y: (r * 1.06 * s, y, r * c)
        big = 1 - .10 * (abs(a) > 90)
        m.join(leaf(curve(out(.140, .415), out(.172, .360), out(.190, .300), out(.196, .415 - .185 * big)), (s, .1, c), .150, PLAIN, -.16, .008))
    return m


def pauldron(k):
    """Two lapping shells, like the halves of a seed."""
    m = Mesh()
    for size, at, tilt in ((.104, (k * .196, .630, 0), 36), (.082, (k * .232, .580, .002), 44)):
        m.join(lathe([(size * .88, -.012), (size * 1.02, -.012), (size * 1.03, .006), (size * .93, .30 * size), (size * .62, .60 * size), (0, .76 * size)], 16, crease=60), at, (0, 0, -k * tilt), (1, 1, 1.02))
    return m


def limb(points, radii, sides=12): return tube(points, radii, sides, caps=False)


def between(a, b, t): return mix(BONES[a][1], BONES[b][1], t)


def arm(side):
    u, l, h = (f"{n} {side}" for n in ("Upper Arm", "Lower Arm", "Hand"))
    return limb([between(u, l, .1), between(u, l, .55), between(u, l, .86), between(l, h, .02), between(l, h, .16), between(l, h, .55)], [.054, .053, .051, .053, .053, .048])


def glove(side):
    """A wide cuff and a closed fist round a grip. The fist holds a bar along Z through grip()."""
    k = -1 if side == "R" else 1
    l, h = f"Lower Arm {side}", f"Hand {side}"
    d = unit(sub(BONES[h][1], BONES[l][1]))
    m = Mesh()
    path = [between(l, h, t) for t in (.36, .30, .34, .60, .90)]
    cuff = tube(path[1:], [.076, .079, .060, .046], 16, caps=False); m.join(cuff)
    inner = tube([between(l, h, .42), between(l, h, .30)], [.052, .076], 16, caps=False)
    m.join(inner.set())
    # the hand, in its own frame: Y toward the knuckles, X toward its back, Z along the bar
    def out(p): return hand_point(side, p)
    f = Mesh()
    f.join(ball([(-.034, .034, .034), (-.004, .038, .036), (.012, .048, .042), (.044, .046, .046), (.072, .035, .046), (.086, .020, .040)], .010, 10))
    for i, z in enumerate((-.037, 0, .037)):  # three thick fingers
        r, g = .0205 - .001 * abs(i - 1), FIST
        f.join(tube([(g[0] + .036 * cos(q), g[1] + .038 * sin(q), z * 1.0) for q in (.75, 1.55, 2.45, 3.45, 4.1)], [r, r * 1.06, r * 1.02, r * .94, r * .62], 7))
    f.join(tube([(.012, .022, .040), (-.022, .026, .052), (-.050, .046, .040), (-.055, .062, .018)], [.022, .023, .020, .012], 7))
    base = len(m.points)
    m.join(f, scale=1.16)
    m.points[base:] = [out(p) for p in m.points[base:]]
    if k < 0: m.faces = [q[::-1] if min(q) >= base else q for q in m.faces]
    return m


FIST = (-.012, .060, 0)
GRIP = mul(FIST, 1.16)


def ball(rows, bulge, sides):
    """A rounded lump: rows (y, half x, half z), closed at both ends."""
    m = Mesh()
    ids = m.grid([[(a * cos(-tau * i / sides) + bulge * .8, y, b * sin(-tau * i / sides)) for i in range(sides)] for y, a, b in rows], True)
    m.face(ids[0][::-1], 0, True); m.face(ids[-1], 0, True)
    return m


def hand_point(side, p):
    k = -1 if side == "R" else 1
    h = BONES[f"Hand {side}"][1]; d = unit(sub(h, BONES[f"Lower Arm {side}"][1]))
    z = unit(sub((0, 0, 1), mul(d, d[2]))); x = mul(cross(d, z), -k)  # x: the back of the hand, outward
    if x[0] * k < 0: x = mul(x, -1)
    return add(h, add(mul(x, p[0]), add(mul(d, p[1]), mul(z, p[2]))))


def leg(side):
    u, l, f = (f"{n} {side}" for n in ("Upper Leg", "Lower Leg", "Foot"))
    return limb([between(u, l, -.1), between(u, l, .45), between(u, l, .85), between(l, f, .05), between(l, f, .25), between(l, f, .5)], [.080, .077, .070, .069, .067, .062])


def boot(side):
    k = -1 if side == "R" else 1
    x = BONES[f"Foot {side}"][1][0]
    m = Mesh()
    m.join(ovals([(.168, .062, .062, .002), (.196, .083, .083, .002), (.190, .092, .092, .002), (.172, .090, .090, .002), (.160, .072, .073, .001), (.120, .064, .070, -.002), (.080, .062, .072, -.002), (.040, .064, .074, .0)][::-1], 16), (x, 0, 0))
    # the foot: sections from heel to toe (z, half width, top, how flat)
    rows = []
    for z, w, top in ((-.082, .036, .052), (-.066, .054, .078), (-.020, .062, .098), (.040, .067, .098), (.070, .073, .099), (.092, .078, .100), (.138, .071, .086), (.170, .042, .054)):
        rows.append([(x + k * .016 * smoothstep(-.02, .16, z) + w * cos(a) * (1 if sin(a) < .3 else .96), .018 + (top - .018) * max(0, sin(a)) ** .8, z) for a in (pi * i / 9 for i in range(10))])
    ids = m.grid(rows, flip=True)
    m.face(ids[0], 0, True); m.face(ids[-1][::-1], 0, True)
    edge = [(-.092, .034), (-.074, .058), (-.020, .068), (.040, .073), (.070, .080), (.094, .085), (.144, .077), (.178, .046)]
    loop = [(k * .016 * smoothstep(-.02, .16, z) + w, z) for z, w in edge] + [(k * .016 * smoothstep(-.02, .16, z) - w, z) for z, w in edge[::-1]]
    mid = k * .010
    ids = m.grid([[(x + mid + (a - mid) * q, y, .04 + (z - .04) * q) for a, z in loop] for y, q in ((0, .93), (.007, 1.02), (.024, 1.03), (.033, .95))], True, flip=True)
    m.face(ids[0], 0); m.face(ids[-1][::-1], 0, True)
    return m


# ---- Cloak -------------------------------------------------------------------
def drape(a, t):
    """The cloak's own shape: a in degrees from straight behind, t from the neck to the hem."""
    q = a * pi / 180
    y = lerp(.690, .165, t) - .035 * cos(q) * t
    r = lerp(.098, .200, smoothstep(0, .30, t)) + .105 * smoothstep(.25, 1.05, t) ** 1.3
    return (1.02 * r * sin(q), y, -r * cos(q) * (1.0 + .10 * t) + .002)


def cloak():
    m = Mesh()
    reach = lambda t: lerp(92, 62, smoothstep(.05, .5, t))
    rows = [[drape(lerp(-reach(t), reach(t), i / 10), t) for i in range(11)] for t in (.02, .16, .34, .56, .78, .92)]
    m.grid(rows, flip=True)
    m.grid([[add(p, mul(unit((p[0], 0, p[2])), -.008)) for p in row] for row in rows], flip=False)
    rng = random.Random(5)
    # three sizes: great leaves at the hem, middle ones above, small ones under the collar
    for row, (t, n, long, wide) in enumerate(((.67, 5, .42, .236), (.44, 6, .31, .168), (.27, 6, .24, .128), (.12, 6, .22, .112))):
        n += row == 1
        for i in range(n):
            u = (i + .5 + .25 * (row == 3)) / (n + .25 * (row == 3)) * 2 - 1
            a = u * (reach(t) + 5) + rng.uniform(-6, 6); far = long * rng.uniform(.84, 1.14); out = (.050 if row == 0 else .036) + .030 * rng.random()
            side = rng.uniform(-9, 9)
            away = lambda s, lift: (lambda p, o: add(p, mul(o, lift)))(drape(a * (1 + .05 * s) + side * s, t + far * s), unit((sin(a * pi / 180), .15, -cos(a * pi / 180))))
            m.join(leaf(curve(away(0, .006), away(.35, .022 + .005 * row), away(.72, .024 + .007 * row), away(1, out)), unit((sin(a * pi / 180), .25, -cos(a * pi / 180))), wide * rng.uniform(.88, 1.12), PLAIN, -.24, .007, row == 0, (rng.uniform(.10, .45), rng.uniform(.10, .45))))
    return m


def mantle():
    """A ring of leaves over the shoulders, open at the throat, held by an acorn clasp."""
    m = Mesh()
    for a in (-128, -90, -56, -19, 19, 56, 90, 128):
        q = a * pi / 180; s, c = sin(q), -cos(q)
        side = abs(s)
        long = lerp(.150 + .06 * (c < 0), .085, side ** 4)
        p = curve((.078 * s, .712, .074 * c), (.125 * s, .706, .112 * c), ((.125 + .60 * long) * s, lerp(.684, .712, side ** 3), (.112 + .45 * long) * c), ((.125 + 1.0 * long) * s, lerp(.640, .716, side ** 3), (.112 + .62 * long) * c))
        m.join(leaf(p, (s * .3, 1, c * .3), .128, PLAIN, -.20, .008))
    m.join(lathe([(0, -.022), (.014, -.016), (.021, 0), (.021, .006), (.026, .008), (.022, .020), (0, .026)], 8, crease=60), (0, .672, .112), (12, 0, 0))
    return m


# ---- Sword and shield, each at its grip --------------------------------------
def sword():
    """Grip at the origin, blade along +Z, flat sides to the left and right. The blade widens like a willow leaf."""
    m = Mesh()
    rows = []
    for z, w, t in ((.060, .045, .012), (.150, .042, .012), (.280, .056, .010), (.370, .052, .009), (.440, .029, .007)):
        rows.append([(0, w, z), (t * .75, w * .62, z), (t, 0, z), (t * .75, -w * .62, z), (0, -w, z), (-t * .75, -w * .62, z), (-t, 0, z), (-t * .75, w * .62, z)])
    ids = m.grid(rows, True, smooth=False)
    tip = m.point((0, 0, .500))
    for i in range(8): m.face((ids[-1][i], ids[-1][(i + 1) % 8], tip))
    m.join(tube([(0, -.092, .078), (0, -.066, .062), (0, 0, .054), (0, .066, .062), (0, .092, .078)], [.012, .016, .019, .016, .012], 8))
    m.join(tube([(0, 0, -.062), (0, 0, -.03), (0, 0, 0), (0, 0, .03), (0, 0, .055)], [.0135, .016, .0175, .016, .015], 8))
    m.join(sphere(.026, 10, 6), (0, 0, -.076))
    return m


def shield():
    """Round and wooden, bowed outward along +X; grip bar behind it at the origin, along Z."""
    m = Mesh()
    R = .200
    p = lathe([(R - .012, -.010), (R + .006, -.009), (R + .015, .002), (R + .012, .013), (R, .021), (R - .016, .019), (R - .022, .010), (R * .60, .026), (R * .30, .034), (0, .037)], 40, crease=38)
    m.join(p, (.040, 0, 0), (0, 0, -90))
    # the sign: a leaf sprouting from an acorn
    dome = lambda y, z: .040 + lerp(.037, .010, clamp(hypot(y, z) / (R - .022)) ** 1.7)
    way = lambda t: (lambda y, z: (dome(y, z) + .014 + .010 * sin(pi * t), y, z))(lerp(-.052, .150, t), .016 * sin(pi * t))
    m.join(leaf(way, (1, 0, 0), .172, BROAD, -.26, .024, True))
    m.join(tube([way(0), way(.25), way(.5), way(.75), way(.92)], [.012, .012, .011, .008, .004], 6), (.008, 0, 0))
    m.join(lathe([(.026, -.020), (.041, -.010), (.043, .004), (.034, .018), (.014, .026), (0, .027)], 12, crease=50), (dome(-.062, 0) + .010, -.062, 0), (0, 0, 0), (.75, 1, 1))
    m.join(lathe([(0, -.052), (.008, -.047), (.024, -.036), (.034, -.018), (.034, 0)], 12, crease=50), (dome(-.075, 0) + .008, -.068, 0), (0, 0, 0), (.75, 1, 1))
    back = lathe([(0, -.022), (R * .6, -.012), (R - .012, .010)], 40, crease=180)
    m.join(back, (.030, 0, 0), (0, 0, -90))
    m.join(tube([(.030, 0, -.085), (.004, 0, -.066), (0, 0, -.04), (0, 0, .04), (.004, 0, .066), (.030, 0, .085)], .013, 6))
    return m


# ---- All parts with their bones ----------------------------------------------
def parts():
    """name -> (mesh in the rest pose, function point -> {bone: weight})"""
    one = lambda b: lambda p: {b: 1.0}
    def body(p): return smooth_pair("Hips", "Spine", smoothstep(.38, .47, p[1])) if p[1] < .47 else smooth_pair("Spine", "Chest", smoothstep(.47, .56, p[1]))
    def bend(a, b, axis):
        A, B = BONES[a][1], BONES[b][1]
        d = unit(sub(B, A))
        return lambda p: smooth_pair(a, b, smoothstep(-axis, axis, dot(sub(p, B), d)))
    def cape(p):
        x = clamp(p[0] / .15, -1, 1); low = smoothstep(.47, .28, p[1]); hang = smoothstep(.62, .50, p[1])
        w = {}
        for n, q in (("C", 1 - abs(x)), ("L", max(0, x)), ("R", max(0, -x))):
            if q > 0: w[f"Cloak {n}"] = q * hang * (1 - low); w[f"Cloak Low {n}"] = q * hang * low
        w["Chest"] = 1 - hang
        w = dict(sorted(((k, v) for k, v in w.items() if v > 1e-4), key=lambda q: -q[1])[:4]); t = sum(w.values())
        return {k: v / t for k, v in w.items()}
    def hem(p):
        low = .55 * smoothstep(.40, .27, p[1]); s = "L" if p[0] > 0 else "R"
        return {"Hips": 1 - low, f"Upper Leg {s}": low} if low > 0 else {"Hips": 1.0}
    out = {"Helmet": (smaller(helmet()), one("Head")), "Face": (smaller(face()), one("Head")), "Leaf Crest": (smaller(crest()), lambda p: smooth_pair("Head", "Crest", smoothstep(1.03, 1.12, p[1]))),
           "Body": (torso(), body), "Belt": (belt(), one("Hips")), "Strap": (strap(), lambda p: body(p) if p[1] > .432 else {"Hips": 1.0}), "Leaf Skirt": (skirt(), hem), "Cloak": (cloak(), cape), "Mantle": (mantle(), one("Chest"))}
    for s, k in (("R", -1), ("L", 1)):
        out[f"Shoulder {s}"] = (pauldron(k), lambda p, s=s: {"Chest": .45, f"Upper Arm {s}": .55})
        out[f"Arm {s}"] = (arm(s), bend(f"Upper Arm {s}", f"Lower Arm {s}", .035))
        out[f"Glove {s}"] = (glove(s), lambda p, s=s: smooth_pair(f"Lower Arm {s}", f"Hand {s}", smoothstep(-.013, .004, dot(sub(p, BONES[f"Hand {s}"][1]), unit(sub(BONES[f"Hand {s}"][1], BONES[f"Lower Arm {s}"][1]))))))
        out[f"Leg {s}"] = (leg(s), bend(f"Upper Leg {s}", f"Lower Leg {s}", .04))
        out[f"Boot {s}"] = (boot(s), lambda p, s=s: smooth_pair(f"Foot {s}", f"Toes {s}", smoothstep(.080, .108, p[2])) if p[2] > .080 and p[1] < .125 else smooth_pair(f"Foot {s}", f"Lower Leg {s}", smoothstep(.07, .13, p[1])))
    for name, m, s in (("Sword", sword(), "R"), ("Shield", shield(), "L")):
        # held in the fist: the weapon's Z runs along the fist's Z, its X to the back of the hand
        base = hand_point(s, GRIP); x = sub(hand_point(s, add(GRIP, (1, 0, 0))), base); y = sub(hand_point(s, add(GRIP, (0, -1, 0))), base); z = sub(hand_point(s, add(GRIP, (0, 0, 1))), base)
        m.points = [add(base, add(mul(x, p[0]), add(mul(y, p[1]), mul(z, p[2])))) for p in m.points]
        if dot(cross(x, y), z) < 0: m.faces = [f[::-1] for f in m.faces]
        out[name] = (m, one(f"Hand {s}"))
    return out


# ---- Posing ------------------------------------------------------------------
def turn3(rx=0, ry=0, rz=0):
    c = [rotate(e, (rx, ry, rz)) for e in ((1, 0, 0), (0, 1, 0), (0, 0, 1))]
    return c  # columns


def apply(c, p): return add(mul(c[0], p[0]), add(mul(c[1], p[1]), mul(c[2], p[2])))
def join3(a, b): return [apply(a, q) for q in b]


def aim(a, b):
    """The shortest turn that takes direction a to direction b."""
    a, b = unit(a), unit(b); v, c = cross(a, b), dot(a, b); k = 1 / (1 + c) if c > -.9999 else 0
    return [add(add(mul(e, c), cross(v, e)), mul(v, dot(v, e) * k)) for e in ((1, 0, 0), (0, 1, 0), (0, 0, 1))]


def solve(root, a, b, target, pole):
    """Where the middle joint goes, with bone lengths a and b."""
    d = sub(target, root); l = min(length(d), (a + b) * .999); d = unit(d); target = add(root, mul(d, l))
    x = (a * a - b * b + l * l) / (2 * l); h = sqrt(max(0, a * a - x * x))
    n = unit(sub(pole, mul(d, dot(pole, d))))
    return add(root, add(mul(d, x), mul(n, h))), target


def pose(turns, hips=(0, 0, 0), feet=None, hands=None):
    """World place of each bone: (3x3 turn, moved joint). feet/hands: goals {side: (ankle or wrist place, turn, pole)}."""
    out = {}
    def go(b, r=None, at=None):
        parent, j = BONES[b]
        R, base = (out[parent][0], add(out[parent][1], apply(out[parent][0], sub(j, BONES[parent][1])))) if parent else (turn3(), add(j, hips))
        out[b] = (r if r is not None else join3(R, turn3(*turns.get(b, (0, 0, 0)))), at or base)
    for b in BONES:
        if b in out: continue
        kind, side = b.rsplit(" ", 1) if " " in b else (b, "")
        goal = (feet or {}).get(side) if kind == "Upper Leg" else (hands or {}).get(side) if kind == "Upper Arm" else None
        if goal is None: go(b); continue
        mid, end = (f"Lower Leg {side}", f"Foot {side}") if kind == "Upper Leg" else (f"Lower Arm {side}", f"Hand {side}")
        go(b)
        A, B, C = BONES[b][1], BONES[mid][1], BONES[end][1]
        place, turn, pole = goal
        knee, place = solve(out[b][1], length(sub(B, A)), length(sub(C, B)), place, pole)
        out[b] = (aim(sub(B, A), sub(knee, out[b][1])), out[b][1])
        out[mid] = (aim(sub(C, B), sub(place, knee)), knee)
        out[end] = (turn, place)
    return out


def posed(mesh, weights, bones):
    m = Mesh(); m.faces, m.slots, m.smooth = mesh.faces, mesh.slots, mesh.smooth
    for p in mesh.points:
        q = (0, 0, 0)
        for b, w in weights(p).items():
            R, t = bones[b]; q = add(q, mul(add(t, apply(R, sub(p, BONES[b][1]))), w))
        m.points.append(q)
    return m


# ---- Movement ------------------------------------------------------------------
FPS = 30


def planted(z, pitch, x=0, turn=0):
    """An ankle move with the ball of the foot (or, for a negative pitch, the heel) resting on the ground at its flat place z."""
    a = pitch * pi / 180; reach = .105 if a > 0 else -.092
    return (x, .080 * cos(a) + reach * sin(a) - .080, z + .080 * sin(a) + reach * (1 - cos(a)), pitch, turn)


def track(keys, u):
    """A smooth curve through (time, value or tuple) keys."""
    if u <= keys[0][0]: return keys[0][1]
    for k in range(len(keys) - 1):
        if u <= keys[k + 1][0]: break
    else: return keys[-1][1]
    a, b = keys[k], keys[k + 1]; before, after = keys[max(0, k - 1)], keys[min(len(keys) - 1, k + 2)]
    t, span = (u - a[0]) / (b[0] - a[0]), b[0] - a[0]
    def one(p, q, r, s):
        m = (r - p) / (b[0] - before[0]) * span if k else 0.0
        n = (s - q) / (after[0] - a[0]) * span if k + 2 < len(keys) else 0.0
        if (q - p) * (r - q) <= 0: m = 0.0
        if (r - q) * (s - r) <= 0: n = 0.0
        return (2 * t ** 3 - 3 * t * t + 1) * q + (t ** 3 - 2 * t * t + t) * m + (3 * t * t - 2 * t ** 3) * r + (t ** 3 - t * t) * n
    if isinstance(a[1], (int, float)): return one(before[1], a[1], b[1], after[1])
    return tuple(one(*q) for q in zip(before[1], a[1], b[1], after[1]))


def step(phase, front, travel, stance, strike, off, high, turn):
    """One foot through its cycle. It strikes at phase 0, stands until `stance` and moves `travel` meters back in a whole cycle."""
    phase %= 1
    def stand(p):
        q = p / stance
        pitch = strike * (1 - smoothstep(0, .16, q)) + off * smoothstep(.52, 1.0, q)
        return planted(front - travel * p, pitch, 0, turn), -max(0, pitch)
    if phase <= stance: return stand(phase)
    u = (phase - stance) / (1 - stance)
    a, b = stand(stance)[0], stand(0)[0]
    z = track([(0, a[2]), (.12, a[2] - .012 * (off > 40)), (.86, b[2] + .012), (1, b[2])], u)
    pitch = track([(0, off), (.22, off * 1.25), (.62, 8), (.88, strike), (1, strike)], u)
    toes = -off * (1 - smoothstep(0, .45, u))
    c, q = cos(pitch * pi / 180), sin(pitch * pi / 180); e = (pitch + toes) * pi / 180
    lowest = min(-.080 * c + .086 * q, -.080 * c - .105 * q, -.080 * c - .105 * q - .080 * sin(e))
    return (0, -.080 - lowest + high * sin(pi * u) ** 1.2, z, pitch, turn), toes


def hold(side, blade, edge):
    """The turn of a hand so that what it holds (its Z) points along `blade`, and its Y along `edge`."""
    base = hand_point(side, (0, 0, 0)); z = sub(hand_point(side, (0, 0, 1)), base); y = sub(hand_point(side, (0, 1, 0)), base); x = cross(y, z)
    Z = unit(blade); Y = unit(sub(edge, mul(Z, dot(edge, Z)))); X = cross(Y, Z)
    return [add(mul(X, dot(x, e)), add(mul(Y, dot(y, e)), mul(Z, dot(z, e)))) for e in ((1, 0, 0), (0, 1, 0), (0, 0, 1))]


GUARD_R = ((-.335, .500, .190), turn3(0, -14, 20), turn3(-72, 0, 0))


def guard():
    """Sword up at his right, shield before his left side."""
    return {"R": (GUARD_R[0], join3(GUARD_R[1], GUARD_R[2]), (-.7, -.6, -.5)), "L": ((.410, .490, .085), turn3(-26, -34, 6), (.8, -.5, -.4))}


STAND = (((.040, 0, .050, 0, 22), 0), ((-.045, 0, -.050, 0, -26), 0))


def legs(left, right):
    goal = lambda s, q: (add(BONES[f"Foot {s}"][1], q[:3]), turn3(q[3], q[4], 0), unit((sin(q[4] * pi / 180), 0, cos(q[4] * pi / 180))))
    return {"L": goal("L", left), "R": goal("R", right)}


def walk(p, gait="walk"):
    """The pose at phase p of the walk or run. The left foot strikes at 0."""
    run = gait == "run"
    front, travel, stance, strike, off, high = (.105, .800, .34, -12, 52, .100) if run else (.135, .540, .58, -20, 50, .042)
    l, tl = step(p, front, travel, stance, strike, off, high, 5); r, tr = step(p + .5, front, travel, stance, strike, off, high, -5)
    c, s2 = cos(tau * p), cos(2 * tau * p)
    if run: hips = (0, -.040 - .016 * cos(2 * tau * (p - .17)), 0)
    else: hips = (.010 * sin(tau * p), -.036 - .009 * cos(2 * tau * (p - .10)), 0)
    big = 1.5 if run else 1
    t = {"Hips": (9 if run else 3, -9 * c * big, 2 * sin(tau * p)), "Spine": (5 if run else 2, 7 * c * big, 0), "Chest": (6 if run else 3, 12 * c * big, -2 * sin(tau * p)),
         "Head": (-14 if run else -5, -9 * c * big, 0), "Crest": ((-10 if run else -3) + 5 * cos(2 * tau * (p - .22)), 0, 2 * sin(tau * p)), "Toes L": (tl, 0, 0), "Toes R": (tr, 0, 0)}
    lift = 30 if run else 11
    for n, x, late in (("R", -5, .06), ("C", 0, 0), ("L", 5, -.06)):
        t[f"Cloak {n}"] = (lift + 4 * cos(2 * tau * (p - .30)), 0, x + 3 * c); t[f"Cloak Low {n}"] = ((14 if run else 9) + 6 * cos(2 * tau * (p - .42 + late)), 0, x)
    y = hips[1] + .036
    if run: hands = {"R": ((-.300, .455 + y, .040 + .150 * c), turn3(-38 - 24 * c, -10, 6), (-.5, -.2, -1)), "L": ((.300, .475 + y, .120 - .085 * c), turn3(-34 + 12 * c, -34, 0), (.6, -.3, -1))}
    else: hands = {"R": ((-.295, .405 + y, .035 + .105 * c), turn3(-4 - 14 * c, -8, 4), (-.5, -.2, -1)), "L": ((.322, .440 + y, .075 - .090 * c), turn3(-22 + 13 * c, -26, 0), (.6, -.3, -1))}
    return pose(t, hips, legs(l, r), hands)


def idle(p):
    """Breathing, and a watchful look to his left and right."""
    b = sin(2 * tau * p); w = sin(tau * p)
    look = track([(0, 10), (.14, 10), (.24, 34), (.42, 34), (.56, -24), (.76, -24), (.90, 10), (1, 10)], p % 1)
    hands = guard()
    hands = {k: (add(v[0], (0, .006 * b, .003 * b)), join3(turn3(1.5 * b, 0, 1.2 * w), v[1]), v[2]) for k, v in hands.items()}
    t = {"Hips": (0, 0, .8 * w), "Spine": (.5 - .8 * b, 0, -.6 * w), "Chest": (2 - 1.6 * b, -8 + .10 * (look - 10), 0), "Head": (3 + 1.2 * b, look, 0), "Crest": (2.5 * sin(2 * tau * (p - .08)), 0, 1.5 * w)}
    for n, x, d in (("R", -3, .03), ("C", 0, 0), ("L", 3, .06)): t[f"Cloak {n}"] = (5 + 1.5 * sin(2 * tau * (p - .1 - d)), 0, x + 1.2 * w); t[f"Cloak Low {n}"] = (2 + 2.4 * sin(2 * tau * (p - .18 - d)), 0, x)
    return pose(t, (.003 * w, -.022 + .003 * b, 0), legs(STAND[0][0], STAND[1][0]), hands)


# time, right wrist, blade direction, edge direction, chest turn, lean, hips forward and down
BLOW = [(0, (-.335, .500, .190), None, None, -8, 2, (0, -.022, 0)),
        (.26, (-.300, .800, -.060), (-.30, .55, -.78), (.35, -.70, -.62), -34, -7, (-.012, -.030, -.030)),
        (.36, (-.290, .815, -.040), (-.25, .62, -.74), (.35, -.70, -.62), -36, -7, (-.012, -.032, -.028)),
        (.44, (-.180, .660, .270), (-.10, .45, .89), (.45, -.85, .30), 6, 9, (.012, -.050, .030)),
        (.50, (.020, .470, .290), (.62, -.30, .72), (.55, -.75, -.35), 30, 14, (.018, -.060, .042)),
        (.60, (.100, .410, .230), (.86, -.42, .26), (.40, -.60, -.68), 38, 14, (.016, -.058, .040)),
        (.70, (.095, .415, .225), (.84, -.40, .32), (.40, -.60, -.68), 36, 12, (.014, -.054, .036)),
        (1, (-.335, .500, .190), None, None, -8, 2, (0, -.022, 0))]


def swing(p):
    """One blow from above his right shoulder down to his left, and back on guard."""
    turn = join3(GUARD_R[1], GUARD_R[2]); base = hand_point("R", (0, 0, 0))
    up, side = apply(turn, sub(hand_point("R", (0, 0, 1)), base)), apply(turn, sub(hand_point("R", (0, 1, 0)), base))
    keys = [(k[0], (*k[1], *(k[2] or up), *(k[3] or side), k[4], k[5], *k[6])) for k in BLOW]
    q = track(keys, p)
    twist, lean, hips = q[9], q[10], q[11:14]
    late = track([(k[0] + .05, k[4]) for k in BLOW[:-1]] + [(1, -8)], p) if p > .05 else -8
    g = guard()["L"]; back = smoothstep(.05, .3, p) * smoothstep(1, .72, p)
    hands = {"R": (q[0:3], hold("R", q[3:6], q[6:9]), (-.8, -.2, -.5)), "L": (add(g[0], mul((.02, .03, -.10 * smoothstep(.40, .55, p) + .06), back)), join3(turn3(0, 14 * back * (p > 0), 0), g[1]), g[2])}
    t = {"Hips": (lean * .25, twist * .22 + 1.8, 0), "Spine": (lean * .3, twist * .30 + 2.4, 0), "Chest": (2 + (lean - 2) * .45, -8 + (twist + 8) * .48, 0), "Head": (3 - (lean - 2) * .8, 10 - (twist + 8) * .80, 0),
         "Crest": (-(late - twist) * .5, 0, 0)}
    for n, x in (("R", -3), ("C", 0), ("L", 3)): t[f"Cloak {n}"] = (5 + 14 * smoothstep(.38, .52, p) * smoothstep(1, .62, p), (late - twist) * .7, x); t[f"Cloak Low {n}"] = (2 + 10 * smoothstep(.42, .58, p) * smoothstep(1, .70, p), (late - twist) * .5, x)
    return pose(t, hips, legs(STAND[0][0], STAND[1][0]), hands)


CLIPS = {"Idle": (120, idle), "Walk": (28, walk), "Run": (16, lambda p: walk(p, "run")), "Sword Swing": (36, swing)}


# ---- The pose he is bound in ---------------------------------------------------
def bind():
    """Arms and legs apart and the cloak held away, so that no part touches another one it does not belong to."""
    t = {"Chest": (0, 0, 0)}
    for side, k in (("L", 1), ("R", -1)):
        t |= {f"Upper Arm {side}": (0, 0, k * 34), f"Upper Leg {side}": (0, 0, k * 9), f"Foot {side}": (0, 0, -k * 9)}
    for n, x in (("R", -4), ("C", 0), ("L", 4)): t |= {f"Cloak {n}": (27, 0, x), f"Cloak Low {n}": (4, 0, 0)}
    return pose(t)


def skinned(points, shares, bones):
    out = []
    for p, w in zip(points, shares):
        q = (0, 0, 0)
        for b, u in w.items(): q = add(q, mul(add(bones[b][1], apply(bones[b][0], sub(p, BONES[b][1]))), u))
        out.append(q)
    return out


def back(c): return [tuple(c[k][i] for k in range(3)) for i in range(3)]


def from_bind(bones, rest):
    """The same pose, measured from the bind pose: (turn, joint) for each bone."""
    return {b: (join3(R, back(rest[b][0])), t) for b, (R, t) in bones.items()}


def bound():
    """name -> (mesh in the bind pose, a bone share for each point), and the bind pose."""
    rest, out = bind(), {}
    for name, (m, w) in parts().items():
        m.clean(); shares = [w(p) for p in m.points]; m.points = skinned(m.points, shares, rest); out[name] = (m, shares)
    return out, rest


def move_bound(m, shares, bones, rest):
    q = Mesh(); q.faces, q.slots, q.smooth = m.faces, m.slots, m.smooth
    R = {b: (r, sub(t, apply(r, rest[b][1]))) for b, (r, t) in from_bind(bones, rest).items()}
    for p, w in zip(m.points, shares):
        o = (0, 0, 0)
        for b, u in w.items(): o = add(o, mul(add(R[b][1], apply(R[b][0], p)), u))
        q.points.append(o)
    return q


# ---- Into the app --------------------------------------------------------------
def bone_name(b):
    """Names as games like them: UpperArm.R"""
    head, _, side = b.rpartition(" ")
    return f"{head.replace(' ', '')}.{side}" if side in ("L", "R") and head else b.replace(" ", "")


def axis_angle(R):
    """Axis and angle of a turn."""
    axis = (R[1][2] - R[2][1], R[2][0] - R[0][2], R[0][1] - R[1][0])
    s, c = length(axis) / 2, (R[0][0] + R[1][1] + R[2][2] - 1) / 2
    return (unit(axis), atan2(s, c) * 180 / pi) if s > 1e-7 else (None, 0)


def euler(R):
    """Degrees about X, then Y, then Z, as object rotations are written."""
    y = asin(clamp(-R[0][2], -1, 1))
    return tuple(q * 180 / pi for q in (atan2(R[1][2], R[2][2]), y, atan2(R[0][1], R[0][0])))


def skeleton(s, name, rest):
    joints = []
    for b, (parent, _) in BONES.items():
        at = rest[b][1]; kids = [q for q, (p, _) in BONES.items() if p == b]
        joints.append({"name": bone_name(b), "translation": list(sub(at, rest[parent][1]) if parent else at), "boneLength": max(.03, length(sub(rest[kids[0]][1], at)) if kids else .08), **({"parentName": bone_name(parent)} if parent else {})})
    s.tool("rig_create_skeleton", name=name, preset="custom", joints=joints)


def weigh(s, mesh_name, rig, weights):
    """weights: one {bone: share} for each point, in the mesh's own order."""
    groups = {}
    for i, w in enumerate(weights): groups.setdefault(tuple(sorted((bone_name(b), round(v, 3)) for b, v in w.items() if v > .0005)), []).append(i + 1)
    s.tool("rig_set_weights", object=mesh_name, skeleton=rig, weights=[{"bones": dict(k), "vertexIDs": v} for k, v in groups.items()])


def animate(s, rig, clip, frames, move, rest):
    """Every frame is a key, so planted feet stay exactly where they are."""
    keys = []
    for f in range(frames):
        out, moves = from_bind(move(f / frames), rest), []
        for b, (parent, _) in BONES.items():
            # Moves apply in order and a turned bone takes its children along, so only what the parent has not done is left.
            if not parent: moves.append({"bone": bone_name(b), "offset": [round(q, 6) for q in sub(out[b][1], rest[b][1])]})
            axis, angle = axis_angle(join3(out[b][0], back(out[parent][0])) if parent else out[b][0])
            if axis and abs(angle) > .002: moves.append({"bone": bone_name(b), "axis": [round(q, 7) for q in axis], "degrees": round(angle, 5)})
        keys.append({"frame": f, "moves": moves})
    s.tool("rig_animate", skeleton=rig, clip=clip, fps=FPS, keys=keys, loopFrame=frames, smooth=False)


def held(side, rest):
    """Where a thing in this fist sits in the bind pose: its grip and its turn."""
    base = hand_point(side, GRIP); R, t = rest[f"Hand {side}"]
    axes = [sub(hand_point(side, add(GRIP, e)), base) for e in ((1, 0, 0), (0, -1, 0), (0, 0, 1))]
    if dot(cross(axes[0], axes[1]), axes[2]) < 0: axes[0 if side == 'R' else 2] = mul(axes[0 if side == 'R' else 2], -1)
    return add(t, apply(R, sub(base, BONES[f"Hand {side}"][1]))), join3(R, axes)
