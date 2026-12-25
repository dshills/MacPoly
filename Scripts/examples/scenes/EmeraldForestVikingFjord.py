"""A dragon-prowed longship with a striped sail lies off a stave-built mead hall in a forested fjord."""
from kit import *
from scenes.parts_mountain import *

L, B = 9.4, 1.25


def hull(t, q):
    """Half of the ship's side: t from -1 at the stern to 1 at the bow, q from 0 at the keel to 1 at the rail."""
    a = abs(t)
    wide = B * max(0, 1 - a ** 2.5) ** .75
    keel, rail = -.42 + 1.55 * a ** 5, .78 + 1.05 * a ** 3.2
    return (t * L / 2, lerp(keel, rail, q ** 1.35), wide * sin(q * pi / 2) ** .62 + .05)


def curve(points, n=8):
    p = [points[0], *points, points[-1]]
    out = []
    for a, b, c, d in zip(p, p[1:], p[2:], p[3:]):
        for i in range(n):
            t = i / n
            out.append(tuple(.5 * (2 * b[k] + (c[k] - a[k]) * t + (2 * a[k] - 5 * b[k] + 4 * c[k] - d[k]) * t * t + (3 * b[k] - a[k] - 3 * c[k] + d[k]) * t ** 3) for k in range(3)))
    return out + [points[-1]]


def dragon(size=1.0):
    """A carved dragon's neck and head, rising from the origin and looking along +X. Slots: 0 wood, 1 gilding, 2 eye."""
    m = Mesh()
    neck = curve([(0, 0, 0), (.16, .5, 0), (.1, 1.0, 0), (-.02, 1.4, 0), (.1, 1.75, 0), (.36, 1.86, 0)], 7)
    rows = []
    for i, p in enumerate(neck):
        f = i / (len(neck) - 1)
        d = unit(sub(neck[min(i + 1, len(neck) - 1)], neck[max(i - 1, 0)]))
        n = (-d[1], d[0], 0)
        tall, wide = lerp(.2, .13, f), lerp(.1, .085, f)
        rows.append([add(p, add(mul(n, tall * cos(tau * k / 12)), (0, 0, wide * sin(tau * k / 12)))) for k in range(12)])
    m.grid(rows, True, flip=True)
    for i in range(3, len(neck) - 4, 3):
        d = unit(sub(neck[i + 1], neck[i - 1]))
        n = (-d[1], d[0], 0)
        p = add(neck[i], mul(n, .13))
        ids = [m.point(v) for v in (add(p, mul(d, -.07)), add(add(p, mul(n, .15)), mul(d, -.1)), add(p, mul(d, .07)))]
        tip, base = ids[1], [m.point(add(p, (0, 0, z))) for z in (-.035, .035)]
        for a, b in ((ids[0], base[1]), (base[1], ids[2]), (ids[2], base[0]), (base[0], ids[0])): m.face((a, b, tip), 1)
    def jaw(y0, y1, sections, slot=0):
        rows = [[(x, y + h * sin(tau * k / 12), w * cos(tau * k / 12)) for k in range(12)] for x, y, h, w in sections]
        ids = m.grid(rows, True, slot, flip=True)
        m.face(ids[0], slot, True)
        m.face(ids[-1][::-1], slot, True)
    jaw(0, 0, [(.2, 1.86, .1, .08), (.3, 1.9, .14, .12), (.45, 1.92, .13, .125), (.6, 1.91, .085, .1), (.78, 1.91, .06, .075), (.92, 1.95, .055, .06), (.98, 1.99, .03, .03)])
    jaw(0, 0, [(.32, 1.79, .05, .08), (.5, 1.74, .045, .08), (.7, 1.7, .035, .06), (.84, 1.7, .025, .04)])
    tongue = curve([(.55, 1.78, 0), (.8, 1.78, 0), (1.0, 1.74, 0), (1.08, 1.8, 0)], 5)
    m.join(tube(tongue, [.022 * (1 - .8 * i / len(tongue)) for i in range(len(tongue))], 6), slot=1)
    for s in (-1, 1):
        for i in range(5): m.join(cylinder(.013, .05, 6, 0), (.6 + .07 * i, 1.855 + .006 * i, s * (.07 - .008 * i)), (180, 0, 0), slot=1)
        m.join(sphere(.034, 12, 8), (.47, 1.97, s * .1), slot=2).join(torus(.042, .012, 16, 6), (.47, 1.97, s * .108), (90, 0, 0), slot=1)
        horn = curve([(.32, 2.0, s * .07), (.18, 2.1, s * .13), (.02, 2.12, s * .17), (-.1, 2.2, s * .18)], 5)
        m.join(tube(horn, [.034 * (1 - .9 * i / len(horn)) for i in range(len(horn))], 7), slot=1)
        m.join(tube(curve([(.92, 2.0, s * .03), (.95, 2.07, s * .05), (.89, 2.1, s * .07), (.86, 2.05, s * .06)], 4), .013, 6), slot=1)
    for i in (4, 12, 20): m.join(torus(1, .1, 20, 6), neck[i], (0, 0, -12 if i > 10 else 14), (lerp(.21, .14, i / 34), .22, lerp(.11, .09, i / 34)), slot=1)
    if size != 1: m.bend(lambda x, y, z: (x * size, y * size, z * size))
    return m


def longship():
    """The hull, deck, mast and yard. Slots: 0 and 1 tarred oak, 2 lighter deck, 3 gilding."""
    m, nx, strakes = Mesh(), 34, 8
    ts = [-1 + 2 * i / nx for i in range(nx + 1)]
    ts = [(1 if t > 0 else -1) * abs(t) ** .85 for t in ts]
    for side in (-1, 1):
        for k in range(strakes):
            low, high, under = [], [], []
            for t in ts:
                x, y, z = hull(t, k / strakes)
                x2, y2, z2 = hull(t, (k + 1.12) / strakes if k < strakes - 1 else 1)
                low.append((x, y - .01, side * (z + .035)))
                under.append((x, y - .01, side * (z - .005)))
                high.append((x2, y2, side * (z2 + .004)))
            m.grid([low, high], slot=k % 2, flip=side < 0)
            m.grid([under, low], slot=k % 2, flip=side < 0)
        m.grid([[(lambda p: (p[0], p[1], side * (p[2] - .03)))(hull(t, q)) for t in ts] for q in (.2, .5, .8, 1)], slot=1, flip=side > 0)
        rail = [hull(t, 1) for t in ts]
        m.join(tube([(x, y + .015, side * (z + .01)) for x, y, z in rail], .045, 6), slot=0)
        m.join(tube([(x, y - .13, side * (z + .035)) for x, y, z in rail[2:-2]], .02, 5), slot=3)
    keel = [hull(t, 0) for t in ts]
    m.join(tube([(x, y - .03, 0) for x, y, _ in keel], .085, 8), slot=0)
    def inside(x): return hull(x / (L / 2), .62)[2] - .06
    for i in range(24):
        x = -3.9 + 7.8 * (i + .5) / 24
        m.join(box(.315, .035, 2 * inside(x)), (x, .17, 0), slot=2)
    for i in range(7):
        x = -3.3 + 1.1 * i
        if abs(x) > .3: m.join(box(.24, .05, 2 * hull(x / (L / 2), .8)[2] - .06, .012, 1), (x, .48, 0), slot=1)
    m.join(box(1.2, .16, .34, .03, 1), (0, .18, 0), slot=0)
    m.join(tube([(0, .1, 0), (0, 5.9, 0)], [.095, .06], 14), slot=0).join(sphere(.1, 14, 8), (0, 5.95, 0), slot=3)
    stern = curve([(-L / 2 + .05, 1.6, 0), (-L / 2 - .25, 2.15, 0), (-L / 2 - .22, 2.75, 0), (-L / 2 + .1, 3.05, 0), (-L / 2 + .38, 2.88, 0), (-L / 2 + .36, 2.6, 0), (-L / 2 + .16, 2.58, 0), (-L / 2 + .15, 2.75, 0)], 6)
    m.join(tube(stern, [.13 * (1 - .75 * i / len(stern)) for i in range(len(stern))], 10), slot=0)
    m.join(box(.05, 1.5, .34, .015, 1), (-L / 2 + 1.25, -.25, hull(-.76, .7)[2] + .1), slot=1).join(tube([(-L / 2 + 1.25, 1.2, hull(-.76, .7)[2] + .1), (-L / 2 + 1.25, 1.75, hull(-.76, .7)[2] + .1), (-L / 2 + 1.7, 1.8, .3)], .035, 8), slot=1)
    return m


def sail(width=5.0, height=3.7, nx=30, ny=12):
    """A full square sail, hung from the origin, filled toward +X. Slots: 0 red, 1 cream, 2 rope."""
    m = Mesh()
    def at(u, v):
        belly = .85 * sin(pi * v) ** .8 * cos(u * pi / 2 * .92) + .12 * v
        return (belly + .02 * sin(u * 30) * (1 - v), -height * v + .16 * v * (1 - u * u) * 1.2, u * width / 2 * (1 - .06 * v))
    ids = m.grid([[at(2 * i / nx - 1, j / ny) for i in range(nx + 1)] for j in range(ny + 1)], flip=False)
    for k in range(len(m.faces)): m.slots[k] = (k % nx) // 3 % 2
    for u in (-1, 1): m.join(tube([add(at(u, j / 16), (0, 0, 0)) for j in range(17)], .022, 5), slot=2)
    for v in (0, 1): m.join(tube([at(2 * i / 20 - 1, v) for i in range(21)], .022, 5), slot=2)
    for v in (.27, .5):
        m.join(tube([add(at(2 * i / 20 - 1, v), (.012, 0, 0)) for i in range(21)], .012, 4), slot=2)
        for i in range(14):
            p = at(2 * (i + .5) / 14 - 1, v)
            m.join(tube([add(p, (.015, 0, 0)), add(p, (.04, -.1, .01)), add(p, (.03, -.24, -.01))], .008, 4), slot=2)
    return m


def shield():
    """A round shield facing +Z. Slots: 0 and 1 painted quarters, 2 metal."""
    m = lathe([(0, 0), (.4, 0), (.415, .012), (.4, .03), (.13, .07), (0, .075)], 24, crease=60)
    for i, f in enumerate(m.faces):
        c = mix(m.points[f[0]], m.points[f[2]], .5)
        m.slots[i] = int((atan2(c[2], c[0]) + pi) / (pi / 2)) % 2
    m.join(torus(.405, .018, 24, 6), (0, .015, 0), slot=2)
    m.join(lathe([(.14, .06), (.13, .075), (.1, .08), (.09, .12), (.05, .155), (0, .165)], 20, crease=60), slot=2)
    for i in range(8): m.join(sphere(.014, 6, 4), (.27 * cos(tau * i / 8), .055, .27 * sin(tau * i / 8)), slot=2)
    out = Mesh()
    return out.join(m, rot=(90, 0, 0))


def barrel():
    """Slots: 0 wood, 1 iron."""
    m = lathe([(0, 0), (.24, 0), (.29, .2), (.305, .38), (.29, .56), (.24, .76), (.22, .76), (.22, .72), (0, .72)], 22)
    for y, r in ((.08, .262), (.24, .3), (.52, .3), (.68, .262)): m.join(lathe([(r, 0), (r + .008, .005), (r + .008, .04), (r, .045)], 22), (0, y, 0), slot=1)
    return m


def shingles(width, run, taper0=0.0, taper1=0.0, seed=1):
    """A shingled slope up from the eave at the origin along +Y, facing +Z. Tapers cut the ends to a hip or a valley."""
    def span(v): return (-width / 2 + taper0 * v / run, width / 2 - taper1 * v / run)
    m = slates(Mesh(), lambda u, v, d: (u, v, d), width, run, .3, .27, .03, seed, span=span)
    a, b = m.point((-width / 2, 0, -.03)), m.point((width / 2, 0, -.03))
    c, d = m.point((width / 2 - taper1, run, -.03)), m.point((-width / 2 + taper0, run, -.03))
    m.face((a, b, c, d), 1)
    m.face((d, c, b, a), 1)
    return m


def staves(m, x0, width, y0, height, z, turn=0, seed=1):
    """Upright planks on a wall."""
    place = flat((x0, y0, z), turn)
    return stones(m, lambda u, v, d: place(width - v, u, d), height, width, .23, 99, .035, .006, seed, tones=2, edge=.018)


def hall(s, at, turn, wood, roof):
    g = Group(s, "ValhallaStaveHall", at, turn)
    W, D = 5.2, 8.0
    m = Mesh()
    for i, (o, t, l) in enumerate((((-W / 2 - .8, 0, D / 2 + .8), 0, W + 1.6), ((W / 2 + .8, 0, D / 2 + .8), 90, D + 1.6), ((W / 2 + .8, 0, -D / 2 - .8), 180, W + 1.6), ((-W / 2 - .8, 0, -D / 2 - .8), -90, D + 1.6))):
        stones(m, flat(o, t), l, .7, .35, .7, .09, .02, seed=i + 2, edge=.05)
    m.join(box(W + 1.55, .68, D + 1.55), slot=3)
    g.add("Base", m, ["FjordStone1", "FjordStone2", "FjordStone3", "FjordStone4"], (0, -.35, 0))
    g.add("Floor", box(W + 1.8, .1, D + 1.8, .03, 1), wood[1], (0, .32, 0))
    # Walls: ground floor, clerestory and tower
    def walls(name, w, d, y, h, door=False):
        def front():
            m = staves(Mesh(), -w / 2, w, 0, h, d / 2, seed=3)
            m.join(box(w - .02, h, .1), (0, 0, d / 2 - .06), slot=1)
            for x in (-w / 2, w / 2): m.join(tube([(x, 0, d / 2), (x, h, d / 2)], .14 if h > 1.5 else .1, 12), slot=0)
            for q in (0, h - .16): m.join(box(w, .16, .16, .02, 1), (0, q, d / 2 + .02), slot=1)
            return m
        def side():
            m = staves(Mesh(), -d / 2, d, 0, h, 0, seed=5)
            m.join(box(d - .02, h, .1), (0, 0, -.06), slot=1)
            for q in (0, h - .16): m.join(box(d, .16, .16, .02, 1), (0, q, .02), slot=1)
            return m
        for t in (0, 180): g.add(f"{name}Front", front, wood[:2], (0, y, 0), (0, t, 0))
        for x in (-1, 1): g.add(f"{name}Side", side, wood[:2], (x * w / 2, y, 0), (0, 90 * x, 0))
    walls("Lower", W, D, .4, 2.7)
    walls("Upper", 3.5, 6.0, 4.0, 1.5)
    walls("Tower", 1.7, 1.7, 7.0, 1.1)
    # Skirt roof on four sides
    out, rise, y = 1.75, 1.75, 2.75
    run, tilt = hypot(out, rise), -atan2(out, rise) * 180 / pi
    for t in (0, 180): g.add("SkirtFront", lambda: shingles(3.5 + 2 * out, run, out, out, 2), roof, rotate((0, y, 3.0 + out), (0, t, 0)), (tilt, t, 0))
    for t in (90, -90): g.add("SkirtSide", lambda: shingles(6.0 + 2 * out, run, out, out, 3), roof, rotate((0, y, 1.75 + out), (0, t, 0)), (tilt, t, 0))
    # Steep main roof with gables
    half, pitch, y = 2.25, 1.35, 5.25
    run, tilt = hypot(half, half * pitch), -atan2(1, pitch) * 180 / pi
    for t in (90, -90): g.add("MainRoof", lambda: shingles(7.0, run, seed=6), roof, rotate((0, y, half), (0, t, 0)), (tilt, t, 0))
    peak = y + half * pitch
    def gable():
        m = Mesh()
        m.join(prism([(-1.9, 0), (1.9, 0), (0, 1.9 * pitch)], .1), slot=1)
        for i in range(9):
            x = -1.7 + .425 * i
            m.join(box(.05, max(.05, (1.86 - abs(x)) * pitch), .04), (x, 0, .06), slot=0)
        for sign in (-1, 1):
            size = hypot(half + .1, (half + .1) * pitch)
            beam(m, (sign * (half + .1), -.45), (0, -.45 + (half + .1) * pitch + .1), .3, .09, 0, .52)
        m.join(torus(.33, .045, 24, 8), (0, .8, .08), (90, 0, 0), slot=2)
        for a in (0, 45, 90, 135): m.join(box(.66, .045, .05), (0, .8, .08), (0, 0, a), slot=2)
        return m
    for t in (0, 180): g.add("Gable", gable, [*wood[:2], "CelticGildedBronze"], rotate((0, y + .35, 3.0), (0, t, 0)), (0, t, 0))
    g.add("Ridge", lambda: box(.22, .16, 7.2, .03, 1), wood[1], (0, peak - .06, 0))
    for t in (0, 180): s.instance("DrakkarDragonShipProw", f"RoofDragon{t}", *g.spot(rotate((0, peak - .05, 3.4), (0, t, 0)), (0, t - 90, 0)), .62)
    # Tower roof
    half, rise, y = 1.25, 2.5, 8.05
    run, tilt = hypot(half, rise), -atan2(half, rise) * 180 / pi
    for t in (0, 90, 180, 270): g.add("Spire", lambda: shingles(2 * half, run, half - .02, half - .02, 4), roof, rotate((0, y, half), (0, t, 0)), (tilt, t, 0))
    g.add("SpirePole", lambda: lathe([(.09, 0), (.05, .15), (.1, .24), (.04, .34), (.02, .95), (0, 1.0)], 14), "CelticGildedBronze", (0, y + rise - .1, 0))
    # Portal
    z = D / 2 + .06
    m = Mesh()
    for sign in (-1, 1):
        m.join(box(.3, 2.2, .2, .03, 1), (sign * .82, 0, .06), slot=0)
        vine = [(sign * (.82 + .09 * sin(i * .7)), .12 + 2.0 * i / 40, .17) for i in range(41)]
        m.join(tube(vine, .024, 6), slot=3).join(tube([(2 * sign * .82 - x, y_, z_) for x, y_, z_ in vine], .024, 6), slot=3)
    m.join(arch(1.36, 2.35, .3, .22, 20), (0, 0, .04), slot=1)
    m.join(tube([(.84 * cos(pi * i / 20), 1.67 + .84 * sin(pi * i / 20), .17) for i in range(21)], .024, 6), slot=3)
    m.join(box(1.36, 2.3, .02), (0, 0, -.02), slot=2)
    g.add("Portal", m, [wood[1], wood[0], "HallGlow", "CelticGildedBronze"], (0, .42, z))
    g.add("PortalDoor", lambda: plank_door(1.34, 2.3, boards=6), [wood[2], wood[0], "FjordIron"], (0, .42, z))
    for i, (w, d) in enumerate(((2.6, 1.6), (2.2, 1.1), (1.8, .6))): g.add("Step", lambda: box(2.6, .16, 1.6, .03, 1), "FjordStone1", (0, -.12 + .16 * i, D / 2 + 1.25), (0, 0, 0), (w / 2.6, 1, d / 1.6))
    # Gallery posts and arches, windows and torches
    for sign in (-1, 1):
        for i in range(5): g.add("Post", lambda: lathe([(.1, 0), (.1, .1), (.07, .16), (.075, 1.1), (.07, 2.2), (.1, 2.28), (.1, 2.4)], 12), wood[0], (sign * (W / 2 + .72), .42, -D / 2 - .3 + (D + .6) * i / 4))
        for x in (1.35, 2.35): g.add("Post", None, [], (sign * (x + .9), .42, D / 2 + .72))
    def light():
        m = Mesh()
        m.join(box(.5, .8, .02), slot=1)
        m.join(arch(.46, .8, .08, .14, 12), slot=0)
        for i in (-1, 0, 1): m.join(box(.03, .8, .04), (i * .115, 0, .01), slot=0)
        for i in range(1, 5): m.join(box(.48, .03, .04), (0, .16 * i, .01), slot=0)
        return m
    for sign in (-1, 1):
        g.add("Light", light, [wood[1], "HallGlow"], (sign * 1.75, 1.35, D / 2 + .06))
        for z_ in (-2.2, 0, 2.2):
            g.add("Light", None, [], (sign * (W / 2 + .06), 1.35, z_), (0, 90 * sign, 0))
            g.add("Light", None, [], (sign * 1.82, 4.35, z_), (0, 90 * sign, 0), .85)
        g.add("Light", None, [], (sign * .75, 4.35, 3.07), (0, 0, 0), .85)
        g.add("Torch", lambda: torch(1.3), ["FjordIron", "TorchFlame"], (sign * 1.25, 1.95, D / 2 + .08))
    return g


def build(s):
    s.base(drop=["HeadlandRockyPeninsula", "FjordMossCliffs_L", "FjordMossCliffs_R", "DrakkarDragonShip", "ValhallaStaveHall", "FjordTimberDock", "RattanProvisionBasket_1",
                 "RattanProvisionBasket_2", "MotherOfPearlRunestone", "RunestoneCelticPlinth", "FjordPine_1", "FjordPine_2", "FjordPine_3", "NorseTarredOak", "StaveShingleRoof",
                 "FjordGoldenSunbeam", "MeadHallHearthSpill", "FjordFrontSkyFill", "configure_post_process", "configure_atmosphere", "object_add_camera", "environment_set"],
           change={"EmeraldFjordWater": dict(patternScale=1.2, baseColor=[.012, .075, .08, 1]), "MossyFjordStone": dict(baseColor=[.05, .092, .026, 1], surfacePattern="none"),
                   "CelticGildedBronze": dict(surfacePattern="none", baseColor=[.72, .46, .15, 1], roughness=.32),
                   "VikingCrimsonSail": dict(baseColor=[.42, .035, .025, 1], doubleSided=True, surfacePattern="none", subsurface=.2),
                   "HearthFireGlow": dict(emissive=[2.2, 1.0, .2]), "EmeraldPineNeedles": dict(baseColor=[.025, .085, .035, 1], doubleSided=True, subsurface=0),
                   "WovenCargoRattan": dict(patternScale=7, baseColor=[.42, .27, .12, 1])})
    grain = dict(surfacePattern="woodGrain", patternScale=15)
    wood = mats(s, "TarredOak", [(.17, .08, .035), (.115, .052, .024), (.27, .15, .07)], .62, **grain)
    roof = mats(s, "StaveShingle", [(.1, .075, .055), (.075, .06, .048), (.12, .1, .065)], .75)
    mats(s, "FjordStone", [(.26, .26, .24), (.2, .21, .19), (.31, .3, .27), (.09, .09, .08)], .9)
    s.material("CliffRock", (.17, .175, .16), .9, surfacePattern="venetianPlaster", patternScale=.4)
    s.material("SailCream", (.66, .56, .4), .85, doubleSided=True)
    s.material("HempRope", (.36, .27, .15), .9)
    s.material("ShieldYellow", (.62, .36, .05), .6)
    s.material("ShieldBlue", (.03, .1, .22), .6)
    s.material("ShieldRed", (.42, .03, .025), .6)
    s.material("FjordIron", (.05, .05, .055), .5, metal=.7)
    s.material("HallGlow", (.9, .5, .2), .6, emissive=[1.5, .6, .13])
    s.material("TorchFlame", (1, .6, .2), .5, emissive=[9, 3.6, .6])
    s.material("NeedleTips", (.05, .14, .045), .75, doubleSided=True)
    s.material("HazelLeaf", (.2, .34, .05), .6, doubleSided=True)
    s.material("HazelLeafDark", (.1, .22, .035), .65, doubleSided=True)
    s.material("Blade", (.16, .27, .05), .75, doubleSided=True)
    s.material("BladeDark", (.08, .17, .035), .75, doubleSided=True)
    s.material("PathEarth", (.2, .15, .09), .95)
    s.material("Apple", (.5, .05, .03), .35)

    # Headland
    def rim(x, z): return hypot((x + 6.6) / 9.0, (z + 12.0) / 9.2) + .13 * fbm(x * .3, z * .3, 0, 4, 5)
    def land(x, z):
        d = 1 - rim(x, z)
        return -1.0 + 1.75 * smoothstep(-.12, .1, d) + .35 * smoothstep(.05, .5, d) + .1 * fbm(x * .5, z * .5, 0, 3, 6) * smoothstep(0, .2, d)
    def track(x, z): return .75 - abs(x + 2.0 + (z + 5.5) * .3) - .25 * noise(x, z, 0, 4) if -10 < z < -2.8 else -1
    m = heightfield(24, 24, lambda x, z: land(x - 6.6, z - 12), 40, 40)
    paint(m, lambda p, n: track(p[0] - 6.6, p[2] - 12), 1)
    paint(m, lambda p, n: .62 - p[1] + .1 * noise(p[0], p[2], 0, 7) if p[1] < .62 or n[1] < .8 else .8 - n[1], 2)
    s.mesh("HeadlandRockyPeninsula", m, ["MossyFjordStone", "PathEarth", "CliffRock"], (-6.6, 0, -12))
    base = land(-6.4, -11.5)

    # Longship
    ship = Group(s, "DrakkarDragonShip", (3.7, .1, -2.2), -58)
    ship.add("", longship(), [*wood[:2], wood[2], "CelticGildedBronze"])
    ship.add("Prow", dragon(1.0), [wood[0], "CelticGildedBronze", "HearthFireGlow"], (L / 2 - .1, 1.35, 0), (0, 0, -6))
    ship.add("Sail", sail(), ["VikingCrimsonSail", "SailCream", "HempRope"], (.1, 5.45, 0))
    ship.add("Yard", tube([(0, 0, -2.75), (0, .03, 0), (0, 0, 2.75)], .055, 10), wood[0], (.02, 5.5, 0))
    m = Mesh()
    top = (0, 5.8, 0)
    ropes = [(top, (L / 2 - .1, 2.1, 0)), (top, (-L / 2 + .1, 1.9, 0))] + [(top, (x, hull(x / (L / 2), 1)[1], s_ * hull(x / (L / 2), 1)[2])) for x in (-1.6, -.9) for s_ in (-1, 1)]
    ropes += [((.22, 1.95, s_ * 2.3), (-2.2, .95, s_ * 1.2)) for s_ in (-1, 1)] + [((.02, 5.5, s_ * 2.7), top) for s_ in (-1, 1)]
    for a, b in ropes: m.join(tube([add(mix(a, b, i / 8), (0, -.1 * sin(pi * i / 8), 0)) for i in range(9)], .014, 5))
    ship.add("Rigging", m, "HempRope")
    for i in range(9):
        for side in (-1, 1):
            t = -.62 + 1.24 * i / 8
            x, y, z = hull(t, .93)
            slope = (hull(t + .02, 1)[2] - hull(t - .02, 1)[2]) / (.04 * L / 2)
            name, second = ("ShieldA", "ShieldYellow") if (i + (side > 0)) % 2 else ("ShieldB", "ShieldBlue")
            yaw = (0 if side > 0 else 180) - side * atan2(slope, 1) * 180 / pi
            ship.add(name, shield, ["ShieldRed" if name == "ShieldA" else "SailCream", second, "CelticGildedBronze"], (x, y - .04, side * (z + .075)), (0, yaw, 0))
    def oar():
        m = tube([(0, 0, -1.1), (0, 0, 2.7)], .026, 7)
        m.join(tube([(0, 0, 2.6), (0, 0, 2.75), (0, 0, 3.1), (0, 0, 3.35)], [.026, .08, .09, .06], 8).bend(lambda x, y, z: (x, y * .22, z)))
        return m
    for i in range(6):
        for side in (-1, 1): ship.add("Oar", oar, wood[2], (-2.45 + .96 * i, .72, side * 1.24), (17, 0 if side > 0 else 180, 0))
    for x, z in ((-3.1, .25), (-2.7, -.3), (2.9, .1)): ship.add("Barrel", barrel, [wood[2], "FjordIron"], (x, .2, z), (0, 0, 0), .8)

    hall(s, (-5.9, base + .3, -11.8), 27, wood, roof)

    # Dock
    dock = Group(s, "FjordTimberDock", (-1.9, .55, -2.9), 32)
    dock.add("", planks(1.7, 4.8, 21, .06, .02), wood[1:], rot=(0, 0, 0))
    for x in (-.7, .7):
        dock.add("Beam", lambda: box(.14, .16, 4.8, .02, 1), wood[1], (x, -.23, 0))
        for z in (-2.2, -.7, .8, 2.25): dock.add("Pile", lambda: lathe([(.1, 0), (.1, 1.9), (.085, 1.94), (0, 1.95)], 12), wood[0], (x * 1.27, -1.35, z))
    for z in (.8, 2.25): dock.add("Coil", lambda: tube([(.115 * cos(i * .5), .012 * i / 12.6, .115 * sin(i * .5)) for i in range(50)], .014, 5), "HempRope", (.889, .32, z))
    dock.add("Barrel", barrel, [wood[2], "FjordIron"], (-.5, 0, -1.4))
    dock.add("Barrel", None, [], (-.45, 0, -.72), (0, 40, 0), .9)
    for i, (name, x, z, k) in enumerate((("RattanProvisionBasket_1", -2.6, -4.6, 1), ("RattanProvisionBasket_2", -3.35, -4.35, .82))):
        y = land(x, z) - .02
        if i == 0:
            m = lathe([(0, 0), (.26, 0), (.3, .1), (.34, .4), (.35, .42), (.33, .42), (.29, .36), (0, .34)], 28)
            m.join(torus(.34, .025, 28, 8), (0, .42, 0))
            m.join(tube([(.33 * cos(pi * i / 14), .42 + .3 * sin(pi * i / 14), 0) for i in range(15)], .02, 7))
            rng = random.Random(2)
            for _ in range(16): m.join(sphere(.062, 8, 5), (rng.uniform(-.2, .2), .38 + rng.uniform(0, .05), rng.uniform(-.2, .2)), slot=1)
            s.mesh(name, m, ["WovenCargoRattan", "Apple"], (x, y, z), (0, 20, 0), k)
        else: s.instance("RattanProvisionBasket_1", name, (x, y, z), (0, 80, 0), k)

    # Runestone with mother-of-pearl inlay
    x, z = -4.6, -4.9
    y = land(x, z)
    edge = [(.5, 0), (.56, .7), (.5, 1.4), (.32, 1.82), (.02, 1.98), (-.3, 1.86), (-.5, 1.4), (-.55, .7), (-.48, 0)]
    m = prism([(p[0], p[1]) for p in curve([(a, b, 0) for a, b in edge], 4)], .2)
    m.join(prism([(p[0] * .97, p[1] * .985 + .005) for p in curve([(a, b, 0) for a, b in edge], 4)], .26))
    s.mesh("RunestoneSlab", m, "FjordStone1", (x, y - .05, z), (-4, 12, 2))
    m = Mesh()
    band = curve([(-.32, .25, .14), (-.38, .9, .14), (-.3, 1.45, .14), (0, 1.72, .14), (.3, 1.45, .14), (.38, .9, .14), (.3, .35, .14), (.05, .3, .14), (-.1, .55, .14), (.05, .75, .14)], 7)
    m.join(tube(band, .02, 6))
    m.join(tube([(p[0] * .72, .25 + (p[1] - .25) * .86, p[2]) for p in band[8:45]], .012, 6))
    runes = [((0, 0), (0, 1)), ((0, .9), (.5, .65)), ((0, .55), (.5, .3)), ((0, 1), (.5, .6)), ((.5, .6), (0, .3)), ((0, .5), (.45, .9)), ((0, .5), (.45, .1))]
    for i in range(7):
        a = i * 1.0
        for u, v in (runes[0], runes[1 + i % 6], runes[1 + (i * 3 + 1) % 6]):
            m.join(tube([(-.14 + .16 * (i % 3) + u_ * .11, .95 - .17 * (i // 3) + v_ * .13, .137) for u_, v_ in (u, v)], .0085, 5))
    s.mesh("MotherOfPearlRunestone", m, "NacreRunestonePearl", (x, y - .05, z), (-4, 12, 2))
    m = Mesh()
    rng = random.Random(3)
    for i in range(16):
        a = tau * i / 16
        m.join(rock(rng.uniform(.13, .22), i, 5), (.72 * cos(a), .06, .42 * sin(a)), (0, 40 * i, 0), slot=i % 3)
    s.mesh("RunestoneCelticPlinth", m, ["FjordStone1", "FjordStone2", "FjordStone3"], (x, y - .02, z), (0, 12, 0))

    # Woods, grass and shore
    pine = ["PineBark", "EmeraldPineNeedles", "NeedleTips"]
    s.mesh("FjordPine_1", spruce(8.4, 4, .2, 140, 9), pine, (-12.6, land(-12.6, -9.5) - .1, -9.5))
    s.instance("FjordPine_1", "FjordPine_2", (-1.2, land(-1.2, -14.5) - .1, -14.5), (0, 100, 0), .82)
    s.instance("FjordPine_1", "FjordPine_3", (-10.4, land(-10.4, -17) - .1, -17), (0, 200, 0), 1.12)
    s.mesh("Hazel", bush(1.0, 5, 950, .2), ["PineBark", "HazelLeaf", "HazelLeafDark"], (-11.2, land(-11.2, -6.4) - .1, -6.4))
    s.instance("Hazel", "Hazel2", (-.4, land(-.4, -10.6) - .1, -10.6), (0, 130, 0), 1.2)
    for i, (x, z, k) in enumerate([(-9.6, -5.2, .7), (-12.4, -7.6, 1.2), (-7.4, -4.2, .5), (.2, -8.6, .8), (-1.0, -12.4, 1.1)]): s.instance("Hazel", f"Hazel{i + 3}", (x, land(x, z) - .1, z), (0, 70 * i, 0), k)
    s.mesh("Turf", tufts(.6, 260, .2, 5), ["Blade", "BladeDark"], (-7, land(-7, -5) - .02, -5))
    s.mesh("Boulder", rock(1, 5, 13), "CliffRock", (.9, .2, -5.2), (0, 0, 0), .5)
    s.modifier("Boulder", "subdivide", levels=1)
    s.modifier("Boulder", "displace", strength=.16, noiseScale=2.2, octaves=5)
    n = 0
    for _ in range(4000):
        x, z = rng.uniform(-15, 2), rng.uniform(-16, -2.2)
        c = rotate((x + 5.9, 0, z + 11.8), (0, -27, 0))
        if rim(x, z) > .97 or track(x, z) > -.25 or (abs(c[0]) < 3.6 and abs(c[2]) < 5) or land(x, z) < .7: continue
        n += 1
        if n > 330: break
        s.instance("Turf", f"Turf{n}", (x, land(x, z) - .03, z), (0, 47 * n, 0), rng.uniform(.7, 1.35))
    for i in range(60):
        a = rng.uniform(-.7, 2.6)
        for k in range(40):
            r = 7 + k * .12
            x, z = -6.6 + r * sin(a), -12 + r * cos(a)
            if rim(x, z) > 1.03: break
        if hypot(x + 2.2, z + 3.6) < 1.2: continue
        s.instance("Boulder", f"ShoreRock{i}", (x, rng.uniform(-.1, .25), z), (30 * i, 70 * i, 0), rng.uniform(.18, .62))
    ground = ["MossyFjordStone", "CliffRock", "CliffRock"]
    left = mountains(s, "FjordMossCliffs_L", ground, (-30, -1.5, -46), 60, 44, 24, lambda x, z: max(hump(-4, -4, 26, 22, .7)(x, z), .7 * hump(14, 4, 15, 16, .6)(x, z)), seed=4, n=38, snow=3, meadow=.55, levels=2)
    s.instance("FjordMossCliffs_L", "FjordMossCliffs_R", (31, -1.5, -46), (0, 187, 0), (1.05, 1.1, 1))
    s.instance("FjordMossCliffs_L", "FjordHead", (4, -4, -92), (0, 95, 0), (1.4, 1.1, 1.6))
    n = 0
    for _ in range(3000):
        a, b = rng.uniform(-28, 28), rng.uniform(-10, 21)
        h = left(a, b) - 1.5
        if h < .5 or h > 14 or noise(a * .14, b * .14, 0, 6) < -.2: continue
        n += 1
        if n > 90: break
        size = rng.uniform(.35, .75)
        s.instance("FjordPine_1", f"CliffPineL{n}", (-30 + a, h - .6, -46 + b), (0, 53 * n, 0), size)
        q = rotate((a * 1.05, 0, -b), (0, 187, 0))
        h2 = (left(a, -b) if abs(b) < 21 else 0) * 1.1 - 1.5
        if h2 > .5: s.instance("FjordPine_1", f"CliffPineR{n}", (31 + q[0], h2 - .6, -46 + q[2]), (0, 61 * n, 0), size)

    s.tool("environment_set", preset="emeraldForest", exposureStops=-.1, ambientIntensity=.42, hdriRotationDegrees=-26, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="FjordGoldenSunbeam", kind="directional", position=[16, 13, 9], target=[0, 2, -4], color=[1, .84, .58], intensity=6.5, castsShadows=True)
    sky_glow(s, "MeadHallHearthSpill", (-3.6, 2.6, -6.4), 10, reach=9)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="fujiVelvia", vignetteIntensity=.18)
    s.tool("configure_atmosphere", fogDensity=.007, fogColor=[.4, .5, .48], fogHeightFalloff=.06, fogBaseHeight=0, fogStartDistance=22, fogMaxOpacity=.55)
    s.tool("object_add_camera", name="VikingFjordHeroCam", position=[1.0, 2.7, 12.2], target=[.5, 3.2, -5], focalLengthMM=25, setActive=True)
    s.camera, s.fstop = "VikingFjordHeroCam", 0
