"""A golden-spired stupa under a canopy of prayer flags on a glacier shelf, with a red cable car passing and the Matterhorn behind."""
from kit import *
from scenes.parts_mountain import *
from scenes.parts_landmark import sky_haze

STUPA = (0, 0, -13.5)
FLAGS = 22


def ring_square(half, y, height, depth=.12):
    """A square band around the axis: a moulding of the given height."""
    m = Mesh()
    for turn in (0, 90, 180, 270): m.join(box(2 * half + depth, height, depth, min(height, depth) * .25, 1), rotate((0, y, half), (0, turn, 0)), (0, turn, 0))
    return m


def stupa():
    """Three stepped terraces, the white dome and its garland. Slots: 0 whitewash, 1 crimson, 2 gold, 3 saffron, 4 snow, 5 dark niche."""
    m = Mesh()
    for i, (half, y, h) in enumerate(((5.6, 0, 1.0), (4.8, 1.0, .85), (4.0, 1.85, .7))):
        m.join(box(2 * half, h, 2 * half, .05, 1), (0, y, 0))
        # Corner projections give the terraces their mandala plan
        m.join(box(2 * half - 2.2, h - .02, 2 * half + .7, .05, 1), (0, y, 0)).join(box(2 * half + .7, h - .02, 2 * half - 2.2, .05, 1), (0, y, 0))
        for w, d in ((2 * half + .12, 2 * half + .12), (2 * half - 2.08, 2 * half + .82), (2 * half + .82, 2 * half - 2.08)):
            m.join(box(w, .1, d, .025, 1), (0, y + h - .1, 0), slot=1)
            m.join(box(w + .1, .06, d + .1, .02, 1), (0, y + h - .01, 0), slot=2)
            m.join(box(w - .02, .055, d - .02, .027, 1), (0, y + h + .045, 0), slot=4)
    # Dome on a lotus base
    m.join(lathe([(3.75, 2.5), (3.75, 2.68), (3.62, 2.76), (3.5, 2.78), (3.5, 2.92), (3.4, 2.96)], 64, crease=40), slot=0)
    for i in range(36):
        a = 360 * i / 36
        petal = prism([(-.27, 0), (.27, 0), (.29, .12), (.17, .25), (0, .31), (-.17, .25), (-.29, .12)], .07)
        m.join(petal, rotate((0, 2.62, 3.66), (0, a, 0)), (-12, a, 0), slot=2 if i % 2 else 1)
    dome = [(3.36 * cos(t) ** .82, 2.94 + 3.05 * sin(t) ** .94) for t in (pi / 2 * .93 * i / 18 for i in range(19))]
    m.join(lathe(dome, 64, crease=180), slot=0)
    def on(a, t, out=.02):
        r, y = 3.36 * cos(t) ** .82 + out, 2.94 + 3.05 * sin(t) ** .94 + out * .4
        return (r * sin(a), y, r * cos(a))
    # Saffron washed on in a lotus of arcs, and gold garlands under it
    n = 16
    for k in range(n):
        a0, a1 = tau * k / n, tau * (k + 1) / n
        m.grid([[on(lerp(a0, a1, i / 12), lerp(.62 + .2 * (2 * abs(i / 12 - .5)) ** 2, .98, j / 4), .012) for i in range(13)] for j in range(5)], slot=3)
        swag = [on(lerp(a0, a1, i / 10), .6 + .2 * (2 * abs(i / 10 - .5)) ** 2, .03) for i in range(11)]
        m.join(tube(swag, .03, 5), slot=2)
        m.join(sphere(.075, 9, 6), on(a0, .8, .05), slot=2)
        m.join(tube([on(a0, .8 - .24 * j / 5, .04) for j in range(6)], [.035, .03, .03, .04, .06, .01], 7), slot=1)
    # Harmika
    m.join(box(2.1, .16, 2.1, .03, 1), (0, 5.86, 0), slot=2).join(box(1.7, 1.25, 1.7, .03, 1), (0, 6.0, 0), slot=2)
    for i, half in enumerate((.98, 1.1, 1.22)):
        m.join(box(2 * half, .1, 2 * half, .02, 1), (0, 7.24 + .11 * i, 0), slot=(1, 2, 2)[i])
    for turn in (0, 90, 180, 270):
        for i in range(12): m.join(box(.08, .09, .08), rotate((-1.02 + 2.04 * i / 11, 7.15, .92), (0, turn, 0)), (0, turn, 0), slot=1)
    m.join(box(2.4, .05, 2.4, .025, 2), (0, 7.57, 0), slot=4)
    # Thirteen steps to enlightenment
    for i in range(13):
        half = lerp(.86, .27, i / 12)
        m.join(box(2 * half, .17, 2 * half, .018, 1), (0, 7.6 + .185 * i, 0), slot=2)
        m.join(box(2 * half - .1, .02, 2 * half - .1), (0, 7.768 + .185 * i, 0), slot=1)
    # Parasol, bell and jewel
    y = 10.0
    m.join(lathe([(.2, y), (.2, y + .16), (.78, y + .18), (.82, y + .22), (.8, y + .3), (.55, y + .42), (.3, y + .5), (.16, y + .52)], 56, crease=45), slot=2)
    for i in range(28):
        a = tau * i / 28
        m.join(prism([(-.075, 0), (.075, 0), (.06, -.2), (0, -.3), (-.06, -.2)][::-1], .012), (.79 * sin(a), y + .2, .79 * cos(a)), (0, a * 180 / pi, 0), slot=(1, 3)[i % 2])
    m.join(lathe([(.16, y + .5), (.26, y + .56), (.27, y + .64), (.14, y + .74), (.1, y + .8), (.19, y + .9), (.2, y + 1.0), (.1, y + 1.14), (.05, y + 1.28), (.07, y + 1.33), (.02, y + 1.42), (0, y + 1.75)], 32), slot=2)
    return m


def buddha_eyes():
    """The painted face of the harmika on the plane Z = 0, centred on the origin. Slots: 0 white, 1 blue, 2 black, 3 crimson."""
    m = Mesh()
    for s in (-1, 1):
        top = [(s * lerp(.1, .68, i / 14), .13 * sin(pi * i / 14) ** .8 + .05 * i / 14) for i in range(15)]
        low = [(s * lerp(.1, .68, i / 14), -.075 * sin(pi * i / 14) + .05 * i / 14) for i in range(15)]
        rows = [[(x, y, .012) for x, y in low], [(x, y, .012) for x, y in top]]
        m.grid(rows, slot=0, flip=s < 0)
        m.join(cylinder(.092, .012, 28, 0), (s * .37, .035, .008), (90, 0, 0), slot=1).join(cylinder(.045, .012, 20, 0), (s * .37, .035, .014), (90, 0, 0), slot=2)
        m.join(tube([(x, y, .02) for x, y in top], [.012 + .022 * sin(pi * i / 14) for i in range(15)], 6), slot=2)
        m.join(tube([(x, y, .018) for x, y in low], .011, 5), slot=1)
        m.join(tube([(s * lerp(.07, .74, i / 14), .26 + .1 * sin(pi * i / 14) ** .7 - .03 * i / 14, .016) for i in range(15)], [.01 + .022 * sin(pi * i / 14) for i in range(15)], 6), slot=1)
    m.join(torus(.05, .013, 22, 6), (0, .3, .014), (90, 0, 0), slot=3).join(sphere(.022, 10, 6), (0, .3, .014), slot=3)
    nose = [(.0, .12, .016), (.012, .0, .016), (-.045, -.12, .016), (-.07, -.23, .016), (.0, -.31, .016), (.07, -.25, .016), (.035, -.17, .016), (-.01, -.21, .016)]
    m.join(tube(nose, .02, 6), slot=1)
    return m


def niche():
    """A framed niche with a prayer wheel, on the plane Z = 0. Slots: 0 crimson, 1 dark, 2 gold."""
    m = Mesh()
    m.join(box(.5, .56, .02), slot=1)
    for x in (-.27, .27): m.join(box(.06, .6, .12, .012, 1), (x, 0, .02))
    m.join(box(.66, .07, .15, .015, 1), (0, .58, .03)).join(box(.62, .05, .15, .012, 1), (0, -.04, .03))
    m.join(lathe([(.02, .03), (.05, .05), (.14, .08), (.15, .1), (.14, .13), (.14, .39), (.15, .42), (.14, .44), (.05, .47), (.02, .54)], 24, crease=40), (0, 0, .1), slot=2)
    for y in (.2, .26, .32): m.join(torus(.142, .007, 24, 4), (0, y, .1), slot=0)
    return m


def butter_lamp():
    """Slots: 0 gold, 1 flame."""
    m = lathe([(0, 0), (.07, 0), (.06, .02), (.02, .04), (.025, .08), (.075, .12), (.08, .15), (.07, .15), (0, .13)], 18)
    return m.join(lathe([(0, 0), (.014, .02), (.018, .045), (0, .11)], 9, crease=180), (0, .135, 0), slot=1)


def flag(width=.5, height=.52):
    """One printed prayer flag hanging from its rope. Slots: 0 cloth, 1 ink."""
    m = Mesh()
    def at(u, v, out=0): return (width * (u - .5), -height * v, .055 * v * sin(u * 5.5 + v * 2.2) + .05 * v * v + out)
    m.grid([[at(i / 8, 1 - j / 6) for i in range(9)] for j in range(7)])
    for side in (-1, 1):
        for k in range(7):
            v, wide = .12 + .115 * k, .8 if k in (0, 1, 5, 6) else .3
            for a, b in (((.5 - wide / 2, .5 + wide / 2),) if wide > .5 else ((.1, .3), (.7, .9))):
                rows = [[at(lerp(a, b, i / 5), q, side * .003) for i in range(6)] for q in (v + .035, v)]
                m.grid(rows, slot=1, flip=side < 0)
        horse = [(.38, .62), (.42, .62), (.44, .52), (.56, .52), (.58, .62), (.62, .62), (.62, .44), (.66, .36), (.6, .34), (.56, .42), (.4, .42)]
        ids = [m.point(at(u, v, side * .003)) for u, v in horse]
        for f in ((0, 1, 2, 10), (2, 3, 9, 10), (3, 4, 5, 6), (3, 6, 9), (6, 7, 8, 9)): m.face([ids[i] for i in f][::side], 1)
    return m


def outline(a, b, n=48, power=5):
    """A rounded rectangle about the Y axis."""
    out = []
    for i in range(n):
        t = -tau * i / n
        c, q = cos(t), sin(t)
        out.append((a * (abs(c) ** (2 / power)) * (1 if c >= 0 else -1), b * (abs(q) ** (2 / power)) * (1 if q >= 0 else -1)))
    return out


def cable_car(hang=3.4):
    """A panoramic cabin whose floor is at Y = 0, hung from the cable at Y = 2.5 + hang, travelling along X.
    Slots: 0 crimson, 1 glass, 2 steel, 3 dark, 4 white, 5 light, 6 seat."""
    m = Mesh()
    A, B = 1.75, 1.1
    n = 40
    def level(y): return 1 - .16 * max(0, (.75 - y) / .75) ** 2.2 - .13 * max(0, (y - .9) / 1.45) ** 1.7
    def loop(y, k=1.0): return [(x * level(y) * k, y, z * level(y) * k) for x, z in outline(A, B, n)]
    m.grid([loop(.02 + .84 * j / 9) for j in range(10)], True, 0)
    m.face(loop_ids(m, loop(.02))[::-1], 3)
    m.grid([loop(.86 + 1.14 * j / 8, .985) for j in range(9)], True, 1)
    m.grid([loop(2.0), loop(2.1), loop(2.2, .985), loop(2.32, .93), loop(2.4, .8), loop(2.43, .5), loop(2.44, .05)], True, 0)
    for y, r in ((.05, .035), (.87, .032), (2.0, .032), (2.12, .018)): m.join(tube([*loop(y), loop(y)[0]], r, 6), slot=3 if y > .5 else 2)
    for i in (0, 4, 7, 13, 16, 20, 24, 27, 33, 36): m.join(tube([loop(.86 + 1.16 * j / 8)[i] for j in range(9)], .026, 6), slot=3)
    for s in (-1, 1):
        z = s * (B * level(.5) + .005)
        for x in (-.46, 0, .46): m.join(box(.022, .84, .02), (x, .06, z), slot=3)
        m.join(box(.05, .2, .05, .01, 1), (.09, .62, z + s * .02), slot=2).join(box(.05, .2, .05, .01, 1), (-.09, .62, z + s * .02), slot=2)
        m.join(box(.34, .1, .03, .006, 1), (-1.02, .42, z), slot=4).join(box(.1, .34, .03, .006, 1), (-1.02, .3, z), slot=4)
        m.join(box(1.05, .05, .02), (1.0, .56, z), slot=4).join(box(1.05, .025, .02), (1.0, .48, z), slot=4)
        m.join(box(2.4, .05, .12, .015, 1), (0, -.05, s * .75), slot=2)
        m.join(box(1.1, .12, .3, .03, 2), (-.9, .42, s * .72), slot=6).join(box(1.1, .12, .3, .03, 2), (.9, .42, s * .72), slot=6)
        for x in (.62, .74, 1.05, 1.17): m.join(box(.05, 1.35, .014, .004, 1), (x, .5, s * (B + .11)), (0, 0, 3), slot=(4, 0)[x > 1])
        m.join(box(.75, .12, .16, .02, 1), (.9, .42, s * (B + .08)), slot=2)
    m.join(box(2.9, .05, 1.7), (0, .04, 0), slot=3)
    m.join(box(1.6, .03, .1, .01, 1), (0, 2.02, 0), slot=5)
    m.join(tube([(-1.1, 1.75, 0), (1.1, 1.75, 0)], .018, 8), slot=2)
    # Hanger, carriage and grips
    top = 2.5 + hang
    m.join(box(1.3, .1, .6, .03, 1), (0, 2.42, 0), slot=2)
    for s in (-1, 1): m.join(tube([(s * .5, 2.48, 0), (s * .3, 2.8, 0), (s * .1, 3.15, 0), (0, 3.3, 0)], .05, 10), slot=2)
    arm = [(0, 3.2, 0), (0, 3.5, .05), (0, top - 1.3, .24), (0, top - .7, .34), (0, top - .3, .33), (0, top - .16, .2), (0, top - .14, .08)]
    m.join(tube(arm, [.1, .09, .08, .08, .085, .085, .075], 14), slot=2)
    for i in range(int((hang - 1.2) / .3)): m.join(tube([(-.13, 3.6 + .3 * i, .1 + .03 * i), (.13, 3.6 + .3 * i, .1 + .03 * i)], .016, 6), slot=2)
    m.join(box(1.9, .16, .1, .03, 1), (0, top - .22, .1), slot=3)
    for x in (-.8, -.45, .45, .8):
        m.join(torus(.12, .035, 28, 8), (x, top + .115, 0), (90, 0, 0), slot=3).join(cylinder(.1, .06, 24, .008), (x, top + .115, -.03), (90, 0, 0), slot=2)
        m.join(box(.06, .4, .04, .01, 1), (x, top - .2, .1), slot=2).join(cylinder(.03, .16, 12, 0), (x, top + .115, -.03), (90, 0, 0), slot=2)
    return m


def loop_ids(m, points): return [m.point(p) for p in points]


def pylon(height=9.0):
    """A lattice mast. Slots: 0 steel, 1 snow."""
    m = Mesh()
    def leg(sx, sz, f): return (sx * lerp(1.1, .35, f), height * f, sz * lerp(1.1, .35, f))
    corners = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
    for sx, sz in corners: m.join(tube([leg(sx, sz, 0), leg(sx, sz, 1)], .07, 8))
    for k in range(8):
        for a, b in zip(corners, corners[1:] + corners[:1]):
            m.join(tube([leg(*a, k / 8), leg(*b, (k + 1) / 8)], .03, 5)).join(tube([leg(*b, k / 8), leg(*a, (k + 1) / 8)], .03, 5)).join(tube([leg(*a, (k + 1) / 8), leg(*b, (k + 1) / 8)], .035, 5))
    return m.join(box(3.4, .22, .5, .03, 1), (0, height, 0)).join(box(3.3, .1, .46, .05, 2), (0, height + .2, 0), slot=1)


def build(s):
    s.tool("scene_new", template="empty", name="HimalayanMatterhornStupaGondola")
    sky_haze(s, (1, 1, 1), rough=.3, tilt=20)  # the built-in sky has blocky hills
    s.height = 1440
    snow = "SummitSnow"
    s.material(snow, (.84, .88, .94), .6)
    s.material("GlacierBlue", (.34, .62, .75), .14, clearcoat=.6, subsurface=.5, subsurfaceColor=[.1, .5, .75])
    s.material("CrevasseBlue", (.04, .24, .42), .3, subsurface=.4, subsurfaceColor=[.05, .4, .7])
    s.material("SummitRock", (.17, .165, .17), .9, surfacePattern="venetianPlaster", patternScale=.35)
    s.material("StupaWhite", (.8, .78, .73), .75)
    s.material("MonasteryCrimson", (.33, .025, .03), .6)
    s.material("StupaGold", (.92, .6, .19), .26, metal=1)
    s.material("SaffronWash", (.75, .42, .07), .7)
    s.material("NicheDark", (.035, .02, .018), .8)
    s.material("EyeWhite", (.85, .84, .8), .5)
    s.material("EyeBlue", (.02, .1, .4), .45)
    s.material("EyeBlack", (.012, .012, .015), .4)
    s.material("LampFlame", (1, .65, .25), .5, emissive=[8, 3.6, .8])
    s.material("CabinCrimson", (.52, .015, .025), .22, clearcoat=1)
    s.material("CabinGlass", (.78, .88, .92), .03, transmission=.92)
    s.material("CabinSteel", (.55, .57, .6), .3, metal=1)
    s.material("CabinDark", (.03, .032, .036), .45)
    s.material("CabinWhite", (.85, .85, .85), .35)
    s.material("CabinLight", (1, .85, .6), .5, emissive=[3, 2.2, 1.2])
    s.material("CabinSeat", (.14, .07, .035), .6)
    s.material("FlagRope", (.45, .36, .24), .9)
    s.material("FlagInk", (.06, .05, .07), .85, doubleSided=True)
    colors = [("Blue", (.03, .14, .5)), ("White", (.78, .77, .74)), ("Red", (.55, .03, .035)), ("Green", (.03, .3, .11)), ("Yellow", (.75, .48, .04))]
    for name, color in colors: s.material(f"PrayerFlag{name}", color, .8, doubleSided=True)
    s.material("Fir", (.035, .1, .045), .75, doubleSided=True)
    s.material("FirDark", (.016, .055, .032), .75, doubleSided=True)
    s.material("FirBark", (.09, .06, .045), .9)
    s.material("PathStone", (.33, .32, .31), .85)
    s.material("PathStoneDark", (.24, .235, .23), .85)
    x0, _, z0 = STUPA

    # Ground: a snowy shelf in front broken by blue crevasses
    def flat_here(x, z): return smoothstep(10.5, 7.5, max(abs(x - x0), abs(z - z0)))
    def path(x, z): return smoothstep(2.2, 1.1, abs(x - .6 * sin(z * .3) * smoothstep(-6, 0, z))) * smoothstep(-8.4, -7.4, z)
    def crack(x, z):
        bend = x * .3 + 1.6 * noise(x * .13, z * .2, 0, 4)
        lines = min(abs(z - 1.0 - bend), abs(z - 5.2 - .8 * bend), abs(z + 3.2 - 1.2 * bend))
        wide = (.18 + .5 * smoothstep(2.4, 7, abs(x))) * smoothstep(1.7, 3.2, abs(x)) * (.7 + .5 * noise(x * .6, z * .6, 0, 9))
        return lines - wide
    def ground(x, z):
        soft = .22 * fbm(x * .22, z * .22, 0, 4, 6) + .5 * smoothstep(9, 18, abs(x)) - .02 * max(0, z)
        h = lerp(soft, 0, max(flat_here(x, z), .8 * path(x, z)))
        return h - 1.7 * smoothstep(.12, -.22, crack(x, z))
    m = heightfield(36, 22, lambda x, z: ground(x, z + 1), 68, 43)
    paint(m, lambda p, n: .06 - crack(p[0], p[2] + 1), 1)
    s.mesh("GlacierIceTerrace", m, [snow, "CrevasseBlue"], (0, 0, 1))
    def far(x, z): return -.1 - 1.2 * smoothstep(-9.6, -7, z) + .3 * fbm(x * .1, z * .1, 0, 4, 6) * (1 - flat_here(x, z)) + 1.2 * smoothstep(12, 24, abs(x)) - 7 * smoothstep(-26, -46, z)
    s.mesh("SnowSummitPlateau", heightfield(86, 46, lambda x, z: far(x, z - 29), 42, 25), snow, (0, 0, -29))
    s.modifier("SnowSummitPlateau", "subdivide", levels=1)

    # Seracs of blue ice
    m = Mesh()
    rng = random.Random(4)
    for i, (x, z, r, h, lean) in enumerate(((0, 0, 1.25, 4.6, 6), (1.7, .5, .95, 3.2, -9), (-1.6, .4, 1.05, 3.5, 11), (.7, 1.5, .8, 2.1, -4), (-.8, 1.7, .7, 1.6, 8), (-2.7, 1.2, .7, 1.9, 14), (2.8, 1.4, .65, 1.7, -14))):
        sides, rows = 9, []
        turns = [tau * (k + rng.uniform(-.3, .3)) / sides for k in range(sides)]
        ribs = [rng.uniform(.84, 1.08) for _ in range(sides)]
        for j in range(9):
            f = j / 8
            slim = lerp(1.1, .3, f ** 1.5) * (1 if j % 3 else .94)
            rows.append([(r * slim * w * rng.uniform(.95, 1.05) * cos(-a), h * f + (.75 * cos(a + i) * r * f ** 4), r * slim * w * rng.uniform(.95, 1.05) * sin(-a)) for a, w in zip(turns, ribs)])
        spire = Mesh()
        ids = spire.grid(rows, True, smooth=False)
        cap = spire.point((0, h + .1, 0))
        for k in range(sides): spire.face((ids[-1][k], ids[-1][(k + 1) % sides], cap), 1)
        m.join(spire, (x, -.3, z), (0, 0, lean))
    s.mesh("GlacierIceSpireLeft", m, ["GlacierBlue", snow], (-10.2, -.3, -4.4), (0, 10, 0), .9)
    s.instance("GlacierIceSpireLeft", "GlacierIceSpireRight", (10.4, -.1, -3.6), (0, 195, 0), (.85, .72, .85))
    for i, (x, z, k) in enumerate(((-6.2, .9, .3), (6.6, .4, .34), (-7.6, 4.0, .36), (7.8, 4.6, .3), (-13, -7.5, .8), (14.5, -8, .85), (4.9, 2.6, .16), (-4.2, 3.4, .15))):
        s.instance("GlacierIceSpireLeft", f"Serac{i}", (x, ground(x, z) - .1 * k if z > -7 else -.3, z), (0, 70 * i + 30, 0), k)

    # Stupa
    materials = ["StupaWhite", "MonasteryCrimson", "StupaGold", "SaffronWash", snow, "NicheDark"]
    s.mesh("BoudhanathSummitStupa", stupa(), materials, STUPA)
    made = set()
    def add_(kind, mesh, mats_, at, rot=(0, 0, 0), scale=1):
        at = add(at, STUPA)
        if kind in made: s.instance(kind, f"{kind}{len(s.calls)}", at, rot, scale)
        else: s.mesh(kind, mesh(), mats_, at, rot, scale)
        made.add(kind)
    for turn in (0, 90, 180, 270):
        add_("BuddhaEyes", buddha_eyes, ["EyeWhite", "EyeBlue", "EyeBlack", "MonasteryCrimson"], rotate((0, 6.62, .86), (0, turn, 0)), (0, turn, 0), 1.12)
        for half, y, many in ((5.6, .2, 11), (4.8, 1.14, 9)):
            for i in range(many):
                x = (i - (many - 1) / 2) * .82
                if turn == 0 and y < 1 and abs(x) < 1.2: continue
                edge = half + .35 if abs(x) < half - 1.3 else half
                add_("PrayerWheelNiche", niche, ["MonasteryCrimson", "NicheDark", "StupaGold"], rotate((x, y, edge + .01), (0, turn, 0)), (0, turn, 0), .92)
        for i in range(-8, 9):
            if turn != 180: add_("ButterLamp", butter_lamp, ["StupaGold", "LampFlame"], rotate((i * .4, 1.09, 5.72), (0, turn, 0)), (0, 0, 0), 1.15)
    def chorten():
        m = Mesh()
        for i in range(3): m.join(box(.95 - .16 * i, .14, .95 - .16 * i, .02, 1), (0, .14 * i, 0))
        m.join(lathe([(.3, .42), (.34, .5), (.33, .7), (.2, .86), (.12, .9)], 28)).join(box(.24, .16, .24, .015, 1), (0, .88, 0), slot=2)
        m.join(lathe([(.13, 1.04), (.05, 1.5), (.12, 1.52), (.11, 1.56), (.03, 1.6), (0, 1.78)], 20, crease=40), slot=2)
        return m.join(torus(.33, .03, 28, 6), (0, .5, 0), slot=1)
    for x in (-1, 1):
        for z in (-1, 1): add_("CornerChorten", chorten, ["StupaWhite", "MonasteryCrimson", "StupaGold"], (x * 5.05, 1.05, z * 5.05))
    m = Mesh()
    for i in range(6): m.join(box(2.2, .18, .38, .025, 1), (0, .175 * i, -.32 * i), slot=i % 2)
    for x in (-1.28, 1.28):
        m.join(prism([(-.35, 0), (2.1, 0), (2.1, 1.2), (1.6, 1.2), (-.35, .3)], .3), (x, 0, 0), (0, 90, 0), slot=2)
        m.join(lathe([(.16, 0), (.16, .06), (.09, .12), (.14, .24), (.05, .4), (0, .5)], 20), (x, .3, .2), slot=3)
    s.mesh("StupaSteps", m, ["PathStone", "PathStoneDark", "StupaWhite", "StupaGold"], add(STUPA, (0, 0, 7.65)))
    m = Mesh()
    for i in range(46):
        z = -5.4 + i * .33
        x = .6 * sin(z * .3) * smoothstep(-6, 0, z) + (.42 if i % 2 else -.4) + rng.uniform(-.09, .09)
        slab = rock(.36, i, 4).bend(lambda a, b, c: (a * 1.1, clamp(b, -.12, .06), c * .85))
        m.join(slab, (x, ground(x, z) - .005, z), (0, rng.uniform(0, 360), 0), slot=i % 2)
    s.mesh("PilgrimPath", m, ["PathStone", "PathStoneDark"])

    # Prayer flags on sagging ropes
    names = [name for name, _ in colors]
    ropes = Mesh()
    summit = add(STUPA, (0, 10.62, 0))
    for i, turn in enumerate((-32, 34, -62, 63, -97, 98, -145, 146)):
        reach = 12.6 if abs(turn) < 40 else 11.8
        end = add(STUPA, rotate((0, 0, reach), (0, turn, 0)))
        base = ground(end[0], end[2]) if end[2] > -9 else far(end[0], end[2])
        end = (end[0], base + 2.5, end[2])
        def at(t): return add(mix(summit, end, t), (0, -5.2 * t * (1 - t), 0))
        ropes.join(tube([at(k / 26) for k in range(27)], .014, 4))
        spot = ((end[0], base - .3, end[2]), (0, 40 * i, 0))
        if i == 0: s.mesh("FlagPole", lathe([(.07, 0), (.045, 2.85), (.075, 2.88), (.07, 2.96), (0, 3.02)], 14), "CabinSeat", *spot)
        else: s.instance("FlagPole", f"FlagPole{i}", *spot)
        for j in range(1, FLAGS + 1):
            t = .07 + .9 * (j - .5) / FLAGS
            a, b = at(t - .01), at(t + .01)
            d = sub(b, a)
            yaw = atan2(-d[2], d[0]) * 180 / pi
            lean = atan2(d[1], hypot(d[0], d[2])) * 180 / pi
            c = (j + i) % 5
            name = f"SummitPrayerFlags_S{i + 1}_F{j}"
            spot = (at(t), (0, yaw, 0), (1, 1, 1))
            spot = (spot[0], Group(s, "", (0, 0, 0), yaw).spot((0, 0, 0), (rng.uniform(-24, 24), 0, lean))[1], .92)
            if c not in made: s.mesh(name, flag(), [f"PrayerFlag{names[c]}", "FlagInk"], *spot); made.add(c); made.add((c, name))
            else: s.instance(next(k[1] for k in made if isinstance(k, tuple) and k[0] == c), name, *spot)
    s.mesh("PrayerFlagRopes", ropes, "FlagRope")

    # Cable car: the cabin hangs under the cable, level, facing along it
    near, cabin, tower = (10.8, 10.3, 18), (8.6, 11.7, -7.2), (5.9, 15.4, -44)
    def cable(points, z=0):
        out = []
        for a, b in zip(points, points[1:]): out += [add(mix(a, b, k / 20), (z, -.5 * (k / 20) * (1 - k / 20), 0)) for k in range(20)]
        return tube([*out, add(points[-1], (z, 0, 0))], .035, 8)
    m = cable([near, cabin, tower]).join(cable([(near[0], near[1] - .02, near[2]), (cabin[0], cabin[1] + .1, cabin[2]), tower], 3.0))
    s.mesh("AlpineHaulCable", m, "CabinSteel")
    turn = atan2(-(tower[2] - near[2]), tower[0] - near[0]) * 180 / pi
    hang = 1.5
    s.mesh("MatterhornExpressGondola", cable_car(hang), ["CabinCrimson", "CabinGlass", "CabinSteel", "CabinDark", "CabinWhite", "CabinLight", "CabinSeat"], (cabin[0], cabin[1] - 2.5 - hang, cabin[2]), (0, turn, 0))
    s.mesh("CablePylon", pylon(10), ["CabinDark", snow], (7.4, 5.1, -44), (0, turn + 90, 0))

    # Trees
    s.mesh("FlankSnowyPine_1", spruce(6.4, 3, .21, 94, 7, snow=.85), ["FirBark", "FirDark", "Fir", snow], (-11.8, far(-11.8, -11.2) - .1, -11.2))
    for i, (x, z, k) in enumerate(((-14.6, -14.8, 1.15), (-9.6, -19.4, .95), (13.2, -14.2, 1.0), (15.4, -17.6, 1.2), (-17.4, -11, .9), (-17, -19, 1.25), (18, -13, .95), (11.2, -21, .9), (-13, -23, 1.1), (19, -22, 1.2), (-20.5, -16, 1.2), (12.0, -10.2, .5), (-13.6, -8.4, .45), (22, -17, 1.1))):
        s.instance("FlankSnowyPine_1", f"FlankSnowyPine_{i + 2}", (x, far(x, z) - .1, z), (0, 67 * i + 30, 0), k)

    # The Matterhorn, its lower neighbours and a ridge
    def horn(x, z):
        y = max(0, 1 - max(abs(x * .8 + z * .6) / 19, abs(z * .8 - x * .6) / 15) * .62 - (abs(x) / 24 + abs(z) / 20) * .38)
        return y ** 1.18
    peaks_ = lambda x, z: max(horn(x - 2, z), .42 * hump(-21, 2, 17, 17, .9)(x, z), .46 * hump(23, -2, 19, 17, .9)(x, z))
    mountains(s, "HimalayanBackRidge", [snow, "SummitRock", snow], (-23, -9, -84), 84, 48, 38, peaks_, seed=11, n=38, snow=.2, levels=2)
    s.instance("HimalayanBackRidge", "HimalayanBackRidge2", (40, -13, -92), (0, 158, 0), (1.05, .8, 1))
    for i, (x, y, z, turn, k) in enumerate(((-92, -8, -112, 60, 1.3), (-58, -10, -132, 215, 1.35), (16, -14, -140, 300, 1.3), (54, -8, -128, 120, 1.35), (90, -8, -114, 20, 1.3), (-76, -4, -136, 150, 1.5), (76, -4, -138, 250, 1.5), (36, -5, -142, 80, 1.4))):
        s.instance("HimalayanBackRidge", f"HimalayanFarPeak{i + 1}", (x, y, z), (0, turn, 0), (k * 1.25, k * .9, k))

    s.tool("environment_set", preset="snowyMountainPeak", exposureStops=-.6, ambientIntensity=.42, hdriRotationDegrees=15, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="HimalayanBluebirdSun", kind="directional", position=[-20, 20, 16], target=[0, 3, -12], color=[1, .92, .8], intensity=5.6, castsShadows=True)
    s.tool("object_add_light", name="GlacierBlueBounce", kind="point", position=[-6, 3.2, 2], color=[.45, .75, 1], intensity=8, range=20, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="fujiVelvia", vignetteIntensity=.16)
    s.tool("configure_atmosphere", fogDensity=.0035, fogColor=[.6, .7, .82], fogHeightFalloff=.04, fogBaseHeight=0, fogStartDistance=36, fogMaxOpacity=.5)
    s.tool("object_add_camera", name="HimalayanHeroCamera", position=[-1.4, 3.7, 14.6], target=[.7, 5.4, -13.5], focalLengthMM=29, setActive=True)
    s.camera, s.fstop = "HimalayanHeroCamera", 0
