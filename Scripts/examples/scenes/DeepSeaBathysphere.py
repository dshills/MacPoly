"""A yellow research submersible with a glazed cabin, thrusters and arms lights up a living reef
and the rose window of a sunken sanctuary."""
from .parts_space import *

GEOMETRY = ["AbyssalSeabed", "TrenchWall_Left", "TrenchWall_Right", "AlvinBathysphere", "CoralReef_FG_Left", "CoralReef_FG_Right", "CoralReef_Mid_Center", "CoralReef_Back_Right",
            "SunkenSanctuaryArch", "StainedGlassRoseDisc", "SunkenColumn_L", "FallenColumn_FG"]


def floor_(x, z):
    ripple = .045 * sin((z * .8 + x * .35) * 8 + 3.2 * noise(x * .6, z * .6, 0, 4)) * smoothstep(-9, -1, z)
    walls = 5.5 * smoothstep(6, 19, abs(x - .5) + .16 * (z + 6)) * smoothstep(5, -4, z)
    return ripple + .30 * fbm(x * .28, z * .28, 0, 4, 3) + walls * (.6 + .5 * fbm(x * .2, z * .2, 0, 4, 9)) - .02


# ---- Sea life ------------------------------------------------------------
def staghorn(seed=1, height=1.0):
    """A branching coral. Slots: 0 stem, 1 pale tips."""
    rng, m = random.Random(seed), Mesh()
    def grow(p, d, size, r, level):
        path, radii = [p], [r]
        for i in range(3):
            d = unit(add(d, (rng.uniform(-.22, .22), rng.uniform(.0, .22), rng.uniform(-.22, .22))))
            p = add(p, mul(d, size / 3))
            path.append(p)
            radii.append(r * (1 - .13 * (i + 1)))
        m.join(tube(path, radii, 7 if level < 2 else 5, caps=False))
        if level == 3 or level == 2 and rng.random() < .25:
            m.join(tube([p, add(p, mul(d, r * 1.0)), add(p, mul(d, r * 1.7))], [radii[-1], radii[-1] * .85, radii[-1] * .25], 5, 1))
            return
        for k in range(3 if level < 1 else 2):
            a = tau * k / 3 + rng.uniform(-.6, .6) + level
            u, v = frame(d)
            grow(p, unit(add(mul(d, .85), add(mul(u, .62 * cos(a)), mul(v, .62 * sin(a))))), size * rng.uniform(.68, .92), radii[-1] * .88, level + 1)
    for k in range(3):
        a = tau * k / 3 + rng.random()
        grow((.10 * height * cos(a), -.05, .10 * height * sin(a)), unit((.45 * cos(a), 1, .45 * sin(a))), height * .33, height * .052, 0)
    return m


def sea_fan(seed=1, height=1.0):
    """A flat fan of fine branches in the XY plane."""
    rng, m = random.Random(seed), Mesh()
    def grow(p, a, size, r, level):
        q = (p[0] + size * sin(a), p[1] + size * cos(a), p[2] + rng.uniform(-.02, .02) * height)
        m.join(tube([p, mix(p, q, .5), q], [r, r * .88, r * .76], 4 if level < 2 else 3, caps=False))
        if level >= 5: return
        for turn in (-.42, .36): grow(q, clamp(a + turn * rng.uniform(.6, 1.3), -1.5, 1.5), size * rng.uniform(.72, .95), r * .74, level + 1)
    grow((0, -.05, 0), 0, height * .22, height * .030, 0)
    return m


def anemone(seed=1, size=.3):
    """Slots: 0 foot, 1 glowing arms."""
    rng = random.Random(seed)
    m = lathe([(size * .42, -.03), (size * .34, size * .10), (size * .30, size * .35), (size * .42, size * .50), (size * .30, size * .54), (0, size * .48)], 18, 0, crease=80)
    for k in range(30):
        a, ring = k * 2.4, .16 + .26 * sqrt(k / 30)
        out, bend_ = (cos(a), 0, sin(a)), rng.uniform(.25, .7)
        path = [(out[0] * size * (ring + bend_ * t ** 1.6 * (ring * 2.4)), size * (.50 + (.95 - ring * .8) * t - .18 * t * t), out[2] * size * (ring + bend_ * t ** 1.6 * (ring * 2.4))) for t in (0, .33, .66, 1)]
        m.join(tube(path, [size * .040, size * .036, size * .030, size * .034], 5, 1))
    return m


def sponges(seed=1):
    """A cluster of hollow tube sponges."""
    rng, m = random.Random(seed), Mesh()
    for k in range(6):
        h, r, a = rng.uniform(.35, .85), rng.uniform(.06, .10), k * 2.4
        p = lathe([(r * .55, -.04), (r * .8, h * .25), (r * .92, h * .6), (r * 1.06, h * .93), (r * 1.02, h), (r * .82, h), (r * .72, h * .9), (r * .6, h * .65), (0, h * .6)], 14, 0, crease=80)
        p.bend(lambda x, y, z, k=k: (x * (1 + .09 * sin(y * 40 + k)), y, z * (1 + .09 * sin(y * 40 + k))))
        m.join(p, (.15 * cos(a), 0, .15 * sin(a)), (rng.uniform(-10, 10) + 14 * sin(a), 0, -14 * cos(a)))
    return m


def table_coral(seed=1):
    m, n = Mesh(), 30
    def ring(r, y, wave): return [(r * (1 + .12 * noise(cos(tau * i / n) * 2, sin(tau * i / n) * 2, seed)) * cos(tau * i / n), y + wave * noise(cos(tau * i / n) * 3, sin(tau * i / n) * 3, r * 2, seed), r * (1 + .12 * noise(cos(tau * i / n) * 2, sin(tau * i / n) * 2, seed)) * sin(tau * i / n)) for i in range(n)]
    m.grid([ring(.10, -.05, 0), ring(.07, .16, 0), ring(.14, .28, .02), ring(.42, .36, .06), ring(.58, .41, .08), ring(.60, .435, .08), ring(.56, .44, .08), ring(.30, .40, .05), ring(.04, .37, 0)], True, flip=True)
    return m


def kelp(seed=1, height=3.4):
    """A tall stalk with wavy blades. The material is double sided."""
    rng, m = random.Random(seed), Mesh()
    at = lambda t: (.28 * sin(t * 4 + seed) * t, height * t, .22 * sin(t * 3 + 1) * t)
    m.join(tube([at(i / 12) for i in range(13)], [.018 * (1 - .6 * i / 12) for i in range(13)], 5))
    for k in range(16):
        p, a, size = at(.08 + .057 * k), k * 2.4, rng.uniform(.65, 1.0)
        out, side_ = (.62 * cos(a), 1.0, .62 * sin(a)), unit((-sin(a), .35, cos(a)))
        rows = []
        for i in range(8):
            t = i / 7
            c = add(p, add(mul(out, size * t), (0, -size * .75 * t * t, 0)))
            w = .085 * sin(pi * (.08 + .92 * t)) + .004
            rows.append([add(c, mul(side_, -w)), add(c, (0, .012 + .03 * sin(t * 9 + k), 0)), add(c, mul(side_, w))])
        m.grid(rows, slot=1)
        m.grid([[add(p, (0, -.004, 0)) for p in row] for row in rows], slot=1, flip=True)
    return m


def fish():
    """A small fish 0.3 m long that swims toward +Z. Slots: 0 silver, 1 stripe, 2 dark."""
    f = body([(-.11, .008, .014, .014, 0, 2), (-.05, .020, .035, .032, 0, 2), (.03, .032, .055, .050, 0, 2), (.10, .026, .038, .034, .0, 2), (.145, .006, .010, .008, -.004, 2)])
    m = seamed(f, 12, 8, slot=lambda u, v: 1 if .42 < v < .58 or .05 > abs(u - .25) else 0)
    for tip in ((0, .065, -.20), (0, -.060, -.20)):
        ids = [m.point(p) for p in ((0, 0, -.10), tip, (0, 0, -.15))]
        m.face(ids, 1); m.face(ids[::-1], 1)
    for a, b, c in (((0, .05, .05), (0, .085, -.04), (0, .035, -.05)), ((0, -.045, .02), (0, -.075, -.04), (0, -.03, -.05))):
        ids = [m.point(p) for p in (a, b, c)]
        m.face(ids, 1); m.face(ids[::-1], 1)
    for x in (-1, 1): m.join(sphere(.008, 6, 4), (x * .020, .010, .108), slot=2)
    return m


def jellyfish():
    """Slots: 0 bell, 1 arms."""
    m, n = Mesh(), 32
    def ring(r, y): return [(r * (1 + .05 * cos(8 * tau * i / n)) * cos(tau * i / n), y - .02 * cos(8 * tau * i / n) * (r > .2), r * (1 + .05 * cos(8 * tau * i / n)) * sin(tau * i / n)) for i in range(n)]
    m.grid([ring(r, y) for r, y in ((.30, -.02), (.33, .03), (.32, .12), (.26, .22), (.16, .29), (.05, .32), (.005, .325))], True, flip=True)
    m.grid([ring(r, y) for r, y in ((.30, -.02), (.28, .05), (.22, .15), (.10, .21), (.005, .22))], True)
    for k in range(12):
        a = tau * k / 12
        m.join(tube([(r * cos(a + .25 * sin(t * 5 + k)), -t * (1.1 + .3 * (k % 3)), r * sin(a + .25 * sin(t * 5 + k))) for t, r in ((i / 9, .29 * (1 - .45 * i / 9)) for i in range(10))], .006, 3, 1))
    for k in range(4):
        a = tau * k / 4 + .4
        m.grid([[((.05 + e * .035 + .03 * sin(i * 1.4 + k)) * cos(a), .16 - i * .075, (.05 + e * .035 + .03 * sin(i * 1.4 + k)) * sin(a)) for e in (-1, 0, 1)] for i in range(12)], slot=1)
    return m


def starfish():
    m, n = Mesh(), 40
    def ring(k, y): return [((lambda a: (k * (.045 + .10 * (.5 + .5 * cos(5 * a)) ** 1.7) * cos(a), y * (1 - .3 * (.5 + .5 * cos(5 * a))), k * (.045 + .10 * (.5 + .5 * cos(5 * a)) ** 1.7) * sin(a)))(tau * i / n)) for i in range(n)]
    return m.grid([ring(1, 0), ring(.96, .012), ring(.65, .028), ring(.25, .036), ring(.01, .036)], True, flip=True) and m


def reef(s, stockroom, name, at, radius, plan, seed):
    """A rocky mound with corals. plan lists (part, distance share, angle, size)."""
    x, z = at
    y = floor_(x, z)
    mound = lambda d: .42 * radius * max(0, 1 - d * d) ** .8
    s.mesh(name, crag([(-.25, radius * 1.02), (0, radius * .98), (.16 * radius, radius * .86), (.30 * radius, radius * .62), (.38 * radius, radius * .40)], seed, 40, .38, (1.15, .9), .05), "ReefRock", (x, y, z))
    s.modifier(name, "subdivide", levels=2)
    s.modifier(name, "displace", strength=.13, noiseScale=3.6, octaves=7)
    g = Group(s, (x, y, z))
    for i, (part, d, a, size) in enumerate(plan):
        a = a * pi / 180
        g.stock(stockroom[part], f"{name}_{part}{i + 1}", (d * radius * 1.1 * cos(a), mound(d) - .03, d * radius * .88 * sin(a)), (0, (i * 77 + seed) % 360 if part != "Fan" else 20 - 40 * cos(a), 0), size)


# ---- The submersible -----------------------------------------------------
def submersible(s, at, rot):
    g = Group(s, at, rot)
    names = ["ExpeditionYellowHull", "HullWhiteBand", "DarkFitting", "BrightSteel", "HalogenSearchlight", "RubberBlack", "SignalRed"]
    f = body([(-2.35, .14, .16, .14, .10, 2.2), (-1.8, .46, .48, .42, .05, 2.4), (-1.0, .82, .84, .78, .0, 2.5), (-.1, .98, .98, .96, .0, 2.5), (.5, .98, .98, .97, .0, 2.3), (.80, .92, .92, .92, .0, 2.0)])
    def slot(u, v): return 1 if .60 < v < .655 or .20 < v < .235 else 2 if .235 < v < .25 or .585 < v < .60 else 0
    m = seamed(f, 32, 16, [.02, .13, .37, .48, .62, .88], [.33, .52, .78], .013, .012, lambda k, i, t: k == "v" or t > .33, slot, groove=2)
    m.join(rivets_on(f, [(i / 36, v) for i in range(36) for v in (.315, .345, .765, .795)], .013, (0, 0, -.2)), slot=3)
    turn_z = lambda part, z: part.bend(lambda x, y, q: (x, -q, y + z))
    m.join(turn_z(lathe([(.93, .74), (.96, .78), (.96, .95), (1.0, .98), (1.0, 1.10), (.95, 1.13), (.86, 1.13), (.84, 1.08), (.84, .82)], 56, 0, crease=30), 0))
    m.join(turn_z(torus(.90, .035, 56, 7), 1.135), slot=3).join(turn_z(bolt_ring(24, .945, .020), 1.115), slot=3)
    # Tower with hatch, windows and mast
    m.join(lathe([(.50, .82), (.44, .98), (.42, 1.42), (.47, 1.46), (.47, 1.54), (.42, 1.56), (0, 1.56)], 36, 0, crease=30), (0, 0, -.35)).join(torus(.45, .022, 36, 6), (0, 1.03, -.35), slot=1)
    m.join(lathe([(.36, 1.55), (.36, 1.60), (.30, 1.66), (.12, 1.71), (0, 1.72)], 32, 1, crease=30), (0, 0, -.35)).join(torus(.13, .018, 24, 6), (0, 1.77, -.35), slot=6)
    for k in range(3): m.join(tube([(0, 1.77, -.35), (.13 * cos(tau * k / 3), 1.77, -.35 + .13 * sin(tau * k / 3))], .010, 5), slot=6)
    for a in (0, 60, -60): m.join(Mesh().join(torus(.115, .024, 24, 6), (0, .425, 0)).join(cylinder(.11, .02, 22), (0, .415, 0), slot=5).bend(lambda x, y, z: (x, z, y)).turned(), (0, 1.22, -.35), (0, a, 0), slot=3)
    m.join(tube([(0, 1.5, -.9), (0, 2.25, -.95)], .022, 8), slot=2).join(sphere(.05, 12, 8), (0, 2.28, -.95), slot=6).join(tube([(-.2, 2.0, -.93), (.2, 2.0, -.93)], .012, 5), slot=2).join(tube([(0, .75, -.9), (0, 1.52, -.9)], .04, 8), slot=2)
    # Light bar
    bar_ = [(-.78, .60, .93), (-.62, 1.14, .78), (.62, 1.14, .78), (.78, .60, .93)]
    m.join(bent(bar_, .032, .18, 6, 8), slot=2)
    for x in (-.52, -.18, .18, .52):
        m.join(turn_z(lathe([(0, -.10), (.07, -.09), (.10, .02), (.105, .10), (.09, .10), (.085, .05), (0, .05)], 24, 2, crease=40), 0), (x, 1.24, .84)).join(turn_z(cylinder(.084, .012, 20), 0), (x, 1.24, .895), slot=4).join(tube([(x, 1.14, .80), (x, 1.18, .82)], .02, 6), slot=2)
    for x in (-1, 1):
        # Side windows, ballast tanks, thrusters
        w = Mesh().join(torus(.20, .036, 32, 7), slot=3).join(cylinder(.19, .02, 28), slot=5).join(bolt_ring(10, .20, .014), (0, .025, 0), slot=2)
        m.join(w, (x * .965, .16, .36), (0, 0, -90 * x))
        tank = lathe([(0, -1.05), (.10, -1.02), (.20, -.88), (.23, -.70), (.23, .75), (.20, .95), (.10, 1.08), (0, 1.12)], 26, 0, crease=80)
        for y in (-.55, .0, .55): tank.join(torus(.236, .022, 24, 4), (0, y, 0), slot=2)
        tank.join(torus(.232, .05, 26, 5), (0, .28, 0), slot=1)
        m.join(turn_z(tank, 0), (x * 1.02, -.62, -.30))
        for z in (-.75, .20): m.join(beam((x * .78, -.42, z), (x * .98, -.55, z), .09, .09, .012), slot=2)
        duct = lathe([(.27, -.14), (.30, -.10), (.30, .08), (.27, .14), (.245, .10), (.24, -.10), (.27, -.14)], 32, 2, crease=50)
        for k in range(4): duct.join(box(.10, .014, .22, .004).bend(lambda a, b, c: (a * cos(.6) - b * sin(.6), a * sin(.6) + b, c + .13)), rot=(0, 90 * k, 0), slot=3)
        duct.join(lathe([(0, -.12), (.05, -.10), (.055, .08), (0, .15)], 16, 3, crease=80))
        for k in range(3): duct.join(tube([(0, -.06, 0), (.26 * cos(tau * k / 3), -.06, .26 * sin(tau * k / 3))], .012, 5), slot=2)
        m.join(turn_z(Mesh().join(duct), 0), (x * 1.02, .16, -1.55)).join(beam((x * .55, .12, -1.5), (x * .80, .16, -1.55), .08, .16, .012), slot=0)
        # Skids
        m.join(bent([(x * .72, -1.28, 1.35), (x * .72, -1.36, 1.05), (x * .72, -1.36, -1.3), (x * .72, -1.22, -1.6)], .055, .12, 5, 10), slot=2)
        for z in (.70, -.95): m.join(tube([(x * .72, -1.34, z), (x * .62, -.72, z * .9)], .045, 8), slot=2)
        m.join(bent([(x * .55, .84, .15), (x * .55, 1.04, .10), (x * .55, 1.04, -.95), (x * .50, .78, -1.0)], .020, .06, 4, 6), slot=2)
        # Arm: shoulder, elbow, wrist and a claw
        a, b, c, d = (x * .58, -.72, .85), (x * .82, -.70, 1.42), (x * .52, -.98, 1.95), (x * .34, -.86, 2.28)
        m.join(tube([a, b], .058, 10), slot=0).join(tube([b, c], .048, 10), slot=0).join(tube([c, d], .040, 8), slot=2)
        for p, r in ((a, .10), (b, .085), (c, .070)): m.join(sphere(r, 12, 7), p, slot=2)
        m.join(piston(add(mix(a, b, .15), (0, .10, 0)), add(mix(b, c, .3), (0, .08, 0)), .024, 2, 3)).join(bent([add(a, (0, -.07, 0)), add(b, (0, -.10, 0)), add(c, (0, -.07, 0))], .014, .12, 5, 5), slot=5)
        ahead = unit(sub(d, c))
        u, v = frame(ahead)
        for sign in (-1, 1):
            p, q = add(d, mul(u, sign * .03)), add(add(d, mul(ahead, .10)), mul(u, sign * .085))
            m.join(beam(p, q, .03, .045, .006), slot=3).join(beam(q, add(add(d, mul(ahead, .23)), mul(u, sign * .018)), .025, .04, .006), slot=3)
        # Tail fins
        m.join(box(.62, .05, .46, .02).bend(lambda p, q, r: (p, q, r - .25 * abs(p))), (x * .52, .06, -2.02), slot=0)
    m.join(box(.05, .72, .50, .02).bend(lambda p, q, r: (p, q, r - .35 * q)), (0, .18, -1.92), slot=0).join(box(.055, .14, .42, .01), (0, .72, -2.13), slot=1)
    # Sample basket
    for y in (-1.12, -.92):
        m.join(tube([(-.42, y, 1.10), (.42, y, 1.10), (.42, y, 1.62), (-.42, y, 1.62)], .014, 5, closed=True), slot=3)
    for i in range(9): m.join(tube([(-.42 + i * .105, -.92, 1.62), (-.42 + i * .105, -1.12, 1.62), (-.42 + i * .105, -1.12, 1.10)], .007, 4), slot=3)
    for i in range(3): m.join(cylinder(.045, .20, 14, bevel=.006), (-.25 + i * .16, -1.10, 1.45), slot=(1, 6, 0)[i])
    g.mesh("AlvinBathysphere", m, names)
    # Cabin: glass dome, pilot, seat and lit instruments
    glass = lathe([(.855 * cos(pi / 2 * i / 14), .72 * sin(pi / 2 * i / 14)) for i in range(15)], 48, 0, crease=180)
    g.mesh("ViewportDome", turn_z(glass, 1.12), "PressureAcrylicDome")
    m = turn_z(lathe([(.84, 1.10), (.80, .95), (.62, .86), (0, .84)][::-1], 40, 0, crease=80), 0)
    m.join(box(1.0, .10, .34, .03), (0, -.42, 1.12), (18, 0, 0), slot=1)
    for i in range(3): m.join(box(.22, .13, .02, .005), (-.27 + i * .27, -.33, 1.02), (-24, 0, 0), slot=2)
    for i in range(10): m.join(cylinder(.012, .012, 8), (-.36 + i * .08, -.30, 1.22), (20, 0, 0), slot=3 if i % 3 else 4)
    for x in (-.56, .56): m.join(box(.12, .42, .06, .01), (x, -.1, 1.0), slot=1).join(box(.08, .10, .02, .004), (x, .16, 1.035), slot=2)
    m.join(loops([(-.10, .22, .17, 0, -.20, 2.6), (.10, .22, .17, 0, -.20, 2.6)], 24), (0, 0, 1.12), slot=5)
    m.join(sphere(.115, 22, 14), (0, .10, 1.16), scale=(.9, 1.1, 1), slot=6).join(kit.dome(.125, .13, 22, 8), (0, .12, 1.15), slot=5)
    m.join(tube([(.115 * cos(a), .13 + .115 * sin(a), 1.16) for a in (pi * i / 12 for i in range(13))], .012, 6), slot=1)
    for x in (-1, 1): m.join(cylinder(.035, .03, 14, bevel=.005), (x * .125, .10, 1.16), (0, 0, 90 * x), slot=1).join(bent([(x * .20, -.12, 1.12), (x * .30, -.28, 1.22), (x * .16, -.30, 1.42)], .045, .06, 4, 8), slot=5)
    g.mesh("SubmersibleCabin", m, ["CabinDark", "DarkFitting", "InstrumentGlow", "HalogenSearchlight", "SignalRed", "PilotOverall", "Skin"])
    lamp = g.point((0, .35, 1.42))
    s.tool("object_add_light", name="CabinLamp", kind="point", position=list(lamp), color=[1, .80, .55], intensity=2.2, range=3, castsShadows=False)


# ---- The ruins -----------------------------------------------------------
def sanctuary(s, at, rot):
    g = Group(s, at, rot)
    rng, m = random.Random(6), Mesh()
    half, spring = 1.78, 2.35
    # Two pointed-arch courses of cut stone on jambs
    for layer, (inner, thick, depth) in enumerate(((half, .34, .95), (half + .36, .30, .70))):
        for x in (-1, 1):
            y = 0
            while y < spring - .05:
                h = min(rng.uniform(.30, .44), spring - y)
                m.join(box(thick - .015, h - .015, depth + rng.uniform(-.03, .03), .022), (x * (inner + thick / 2), y, rng.uniform(-.012, .012)), slot=rng.randrange(2))
                y += h
            radius, cx = 2 * half * .92 + (inner - half), -x * (2 * half * .92 - half)
            last = acos(clamp(-cx * x / (radius + thick / 2), -1, 1))
            n = 9
            for i in range(n):
                if layer == 1 and x > 0 and i > 5: continue
                a = last * (i + .5) / n
                w = last / n * (radius + thick / 2)
                b = box(thick - .012, w - .014, depth + rng.uniform(-.03, .03), .020)
                p = (cx + x * (radius + thick / 2) * cos(a), spring + (radius + thick / 2) * sin(a), 0)
                m.join(b.bend(lambda q, y_, z, w=w: (q, y_ - w / 2, z)), p, (0, 0, x * a * 180 / pi), slot=rng.randrange(2))
    m.join(prism([(-.17, 0), (.17, 0), (.25, .78), (-.25, .78)], 1.02), (0, spring + sqrt((2 * half * .92) ** 2 - (2 * half * .92 - half) ** 2) - .06, 0), slot=0)
    # String courses and bases
    for x in (-1, 1):
        m.join(box(.95, .16, 1.15, .03), (x * (half + .33), spring - .12, 0), slot=0).join(box(1.0, .30, 1.2, .04), (x * (half + .33), -.05, 0), slot=1)
    # Broken walls beside the arch
    left = stone_wall(1.7, 2.8, .6, .34, .62, .014, .025, 5, lambda x0, x1, y0, y1: y1 > 2.8 - 1.5 * (.5 - (x0 + x1) / 3.4) ** 1.2 + .3 * noise(x0 * 3, y0 * 2, 0, 5))
    m.join(left, (-half - 1.52, 0, 0))
    right = stone_wall(1.7, 2.6, .6, .34, .62, .014, .025, 8, lambda x0, x1, y0, y1: y1 > 2.5 - 1.7 * (.5 + (x0 + x1) / 3.4) ** 1.1 + .3 * noise(x0 * 3, y0 * 2, 0, 8))
    m.join(right, (half + 1.52, 0, 0))
    g.mesh("SunkenSanctuaryArch", m, ["SunkenAtlantisStone", "SunkenStoneDark", "MortarSilt"])
    # Stone tracery that holds the rose
    rose, ry = 1.24, 2.86
    m = Mesh().join(torus(rose + .10, .11, 64, 8), (0, ry, 0), (90, 0, 0), (1, 1, 1)).join(torus(.30, .06, 32, 7), (0, ry, 0), (90, 0, 0))
    for k in range(12):
        a = tau * k / 12
        m.join(tube([(.32 * cos(a), ry + .32 * sin(a), 0), (.86 * cos(a), ry + .86 * sin(a), 0)], .034, 7))
        mid, half_a = a + pi / 12, pi / 12
        m.join(tube([(q * cos(b), ry + q * sin(b), 0) for q, b in ((.86, a), (1.0, a + half_a * .22), (1.10, a + half_a * .6), (1.13, mid), (1.10, mid + half_a * .4), (1.0, mid + half_a * .78), (.86, mid + half_a))], .030, 6))
    for x in (-1, 0, 1):
        top = ry - rose * (1 if x == 0 else .62) - (.10 if x == 0 else .05)
        m.join(box(.13, top, .20, .02), (x * .88, 0, 0)).join(box(.22, .14, .28, .02), (x * .88, 0, 0))
    for x in (-1.32, -.44, .44, 1.32):
        m.join(tube([(x + q, 1.0 + h, 0) for q, h in ((-.40, 0), (-.33, .26), (-.18, .44), (0, .56), (.18, .44), (.33, .26), (.40, 0))], .042, 7))
    for x in (-1, 1): m.join(tube([(x * (rose + .16), ry, 0), (x * half, ry - .1, 0)], .06, 7)).join(tube([(x * .82, ry + 1.05, 0), (x * 1.0, ry + 1.35, 0)], .055, 7))
    m.join(tube([(0, ry + rose + .18, 0), (0, 5.05, 0)], .06, 7))
    g.mesh("RoseTracery", m, "SunkenAtlantisStone")
    f = lambda u, v: (lerp(.06, rose + .02, v) * cos(tau * u), ry + lerp(.06, rose + .02, v) * sin(tau * u), .0)
    def colour(i, j, rng):
        if j == 0: return 4
        return (0, 1, 0, 2)[i % 4] if j < 3 else (3, 0, 1, 3)[i % 4] if j < 5 else rng.choice((2, 4, 5))
    m = leaded(f, 48, 7, (0, ry, -5), .24, .013, .012, 6, 3, colour)
    m.join(leaded(f, 48, 7, (0, ry, 5), .24, .013, .012, 6, 3, colour))
    g.mesh("StainedGlassRoseDisc", m, ["GlassCobalt", "GlassRuby", "GlassViolet", "GlassTeal", "GlassGold", "GlassGreen"])
    g.mesh("RoseLeading", lathe([(0, -.005), (rose + .04, -.005), (rose + .04, .005), (0, .005)], 56), "LeadGrey", (0, ry, 0), (90, 0, 0))


def build(s):
    s.base(drop=GEOMETRY, change={
        "AbyssalSeabedSand": {"surfacePattern": "none", "baseColor": [.33, .30, .22, 1], "roughness": .92}, "TrenchBasaltRock": {"surfacePattern": "none", "baseColor": [.055, .075, .085, 1], "roughness": .92},
        "ExpeditionYellowHull": {"surfacePattern": "none", "baseColor": [.86, .43, .018, 1], "metallic": 0, "roughness": .34, "clearcoat": .5, "clearcoatRoughness": .15},
        "PressureAcrylicDome": {"baseColor": [.85, .95, 1, 1], "metallic": 0, "roughness": .01, "transmission": 1.0, "ior": 1.12, "iridescence": 0, "clearcoat": .3, "doubleSided": True},
        "HalogenSearchlight": {"emissive": [5, 4.2, 2.8]}, "StaghornCoralBranch": {"baseColor": [.62, .13, .09, 1], "subsurface": .25},
        "BioCyanAnemone": {"emissive": [.02, .75, 1.0]}, "BioMagentaAnemone": {"emissive": [.95, .08, .55]},
        "SunkenAtlantisStone": {"surfacePattern": "none", "baseColor": [.22, .27, .235, 1], "roughness": .92},
        "SurfaceOceanShaft": {"intensity": 3.4, "position": [-6, 18, 7], "color": [.38, .82, 1]}, "SubmersibleFloodBeam": {"position": [.62, 2.62, .72], "intensity": 190}, "SubmersibleHeroFill": {"intensity": 17},
        "BioCyanGlow": {"intensity": 5}, "BioMagentaGlow": {"intensity": 5}})
    for name, c, rough, metal in (("HullWhiteBand", (.72, .73, .70), .4, 0), ("DarkFitting", (.045, .05, .055), .5, .4), ("BrightSteel", (.58, .60, .62), .28, 1), ("RubberBlack", (.02, .022, .025), .25, 0), ("SignalRed", (.60, .03, .025), .4, 0),
                                  ("CabinDark", (.05, .055, .06), .7, 0), ("PilotOverall", (.05, .12, .26), .8, 0), ("Skin", (.55, .33, .23), .6, 0), ("ReefRock", (.12, .12, .11), .95, 0), ("SunkenStoneDark", (.17, .215, .20), .92, 0),
                                  ("MortarSilt", (.10, .12, .115), .95, 0), ("LeadGrey", (.05, .055, .06), .6, .5), ("CoralTip", (.85, .55, .42), .7, 0), ("FanViolet", (.40, .07, .36), .8, 0), ("SpongeOchre", (.72, .33, .04), .85, 0),
                                  ("TableTeal", (.10, .34, .30), .85, 0), ("BrainOlive", (.36, .30, .09), .9, 0), ("AnemoneFoot", (.28, .12, .16), .7, 0), ("FishSilver", (.55, .60, .62), .3, .5), ("FishStripe", (.85, .45, .05), .45, 0), ("StarfishRed", (.66, .14, .05), .85, 0)):
        s.material(name, c, rough, metal)
    s.material("KelpBlade", (.24, .33, .05), .55, doubleSided=True)
    s.material("KelpStalk", (.10, .11, .03), .7)
    s.material("InstrumentGlow", (.3, .9, .8), .3, emissive=[.3, 1.5, 1.2])
    s.material("JellyBell", (.55, .75, .95), .2, transmission=.35, doubleSided=True, emissive=[.03, .10, .16])
    s.material("JellyArms", (.8, .55, .85), .4, doubleSided=True, emissive=[.12, .05, .16])
    s.material("BubbleGlass", (.9, .98, 1), .01, transmission=1.0, ior=1.2)
    for name, c in (("GlassCobalt", (.03, .13, .62)), ("GlassRuby", (.62, .03, .05)), ("GlassViolet", (.35, .07, .50)), ("GlassTeal", (.02, .42, .42)), ("GlassGold", (.90, .55, .10)), ("GlassGreen", (.08, .42, .12))):
        s.material(name, c, .12, clearcoat=.8, emissive=[v * .9 for v in c])

    s.mesh("AbyssalSeabed", fan(floor_, 6.2, -46, 8, 48, 46, 50, 1.6), "AbyssalSeabedSand")
    s.modifier("AbyssalSeabed", "subdivide", levels=2)
    cliff = [(-.8, 1.0), (.2, .97), (1.0, .92), (1.8, .85), (2.6, .80), (3.5, .72), (4.4, .66), (5.3, .58), (6.2, .52), (7.2, .42), (8.0, .34), (8.8, .22)]
    for name, seed, at, r, turned in (("TrenchWall_Left", 81, (-13.2, 0, -10.5), 8.6, 0), ("TrenchWall_Right", 47, (14.2, 0, -12), 9.2, 40)):
        s.mesh(name, crag([(y, k * r) for y, k in cliff], seed, 50, .42, (1, 1.1), .09, None, 2.6), "TrenchBasaltRock", at, (0, turned, 0))
        s.modifier(name, "subdivide", levels=2)
        s.modifier(name, "displace", strength=.55, noiseScale=.8, octaves=7)

    submersible(s, (-1.55, 1.95, -.35), (5, 52, -4))
    sanctuary(s, (2.55, floor_(2.55, -4.8) - .05, -4.8), (0, -20, 0))
    red = ["StaghornCoralBranch", "CoralTip"]
    room = {"Staghorn": Part(staghorn(4), red), "Bough": Part(staghorn(9, 1.15), ["FanViolet", "CoralTip"]), "Fan": Part(sea_fan(2), "FanViolet"), "Tubes": Part(sponges(3), "SpongeOchre"), "Table": Part(table_coral(2), "TableTeal"),
            "Cyan": Part(anemone(1), ["AnemoneFoot", "BioCyanAnemone"]), "Magenta": Part(anemone(2), ["AnemoneFoot", "BioMagentaAnemone"]), "Star": Part(starfish(), "StarfishRed"),
            "Brain": Part(sphere(.24, 24, 14).bend(lambda x, y, z: (x * (1 + .05 * sin(30 * x + 14 * noise(x * 9, y * 9, z * 9))), y * .8, z)), "BrainOlive")}
    reef(s, room, "CoralReef_FG_Left", (-3.9, 1.5), 1.5, [("Staghorn", .15, 60, 1.25), ("Bough", .55, 200, .9), ("Cyan", .62, 95, 1.1), ("Cyan", .72, 60, .8), ("Table", .62, 20, .9), ("Tubes", .55, 330, .9), ("Brain", .80, 110, 1.0), ("Fan", .35, 270, 1.1), ("Cyan", .92, 80, .6), ("Brain", .9, 40, .7)], 7)
    reef(s, room, "CoralReef_FG_Right", (3.5, 1.3), 1.45, [("Staghorn", .20, 160, 1.15), ("Magenta", .60, 110, 1.15), ("Magenta", .74, 75, .85), ("Fan", .45, 250, 1.35), ("Tubes", .50, 20, 1.05), ("Brain", .78, 140, 1.15), ("Bough", .55, 330, .95), ("Magenta", .88, 125, .6), ("Table", .72, 175, .8), ("Star", .95, 100, 1.0)], 22)
    reef(s, room, "CoralReef_Mid_Center", (.35, -2.7), 1.3, [("Bough", .2, 90, .85), ("Cyan", .65, 90, 1.0), ("Table", .60, 30, 1.0), ("Tubes", .5, 200, .8), ("Cyan", .8, 140, .8), ("Staghorn", .55, 320, .75), ("Brain", .8, 60, .9)], 35)
    reef(s, room, "CoralReef_Back_Right", (6.3, -3.0), 1.8, [("Staghorn", .2, 120, 1.6), ("Fan", .5, 90, 1.7), ("Magenta", .7, 110, 1.2), ("Tubes", .6, 160, 1.4), ("Bough", .5, 30, 1.5), ("Brain", .8, 130, 1.4), ("Magenta", .8, 70, 1.0)], 50)
    g = Group(s)
    weed = Part(kelp(2), ["KelpStalk", "KelpBlade"])
    for i, (x, z, k) in enumerate(((-6.3, -1.8, 1.25), (-5.6, -3.1, 1.5), (-6.9, -3.9, 1.35), (-5.2, -5.2, 1.1), (7.6, -1.0, 1.2), (8.2, -2.4, 1.5), (7.4, -4.8, 1.3), (-2.9, -8.2, 1.3), (-3.8, -9.2, 1.6), (6.2, -8.0, 1.5))):
        g.stock(weed, f"Kelp{i + 1}", (x, floor_(x, z) - .05, z), (0, i * 67, 0), k)
    swimmer, rng = Part(fish(), ["FishSilver", "FishStripe", "RubberBlack"]), random.Random(12)
    for i in range(34):
        t = rng.random()
        p = (lerp(-.6, 6.2, t) + rng.gauss(0, .35), 3.7 + .75 * sin(t * 4) + rng.gauss(0, .28), -2.6 + 1.2 * cos(t * 3) + rng.gauss(0, .45))
        g.stock(swimmer, f"ReefFish{i + 1}", p, (rng.uniform(-10, 10), -78 + 40 * (t - .5) + rng.uniform(-12, 12), 0), rng.uniform(.75, 1.25))
    for i, (p, k) in enumerate((((-4.7, 3.9, -2.2), 1.0), ((-3.7, 4.9, -4.6), .85), ((5.3, 4.5, -.6), .8))): g.stock(room.setdefault("Jelly", Part(jellyfish(), ["JellyBell", "JellyArms"])), f"Jellyfish{i + 1}", p, (8, i * 40, -10), k)
    bubble = Part(sphere(.035, 12, 8), "BubbleGlass")
    for i in range(20): g.stock(bubble, f"Bubble{i + 1}", (-2.9 + .20 * sin(i * 1.7) + .02 * i, 2.4 + i * .16, -1.6 + .15 * cos(i * 2.3)), scale=.5 + .9 * rng.random())

    column_ = slim_column(3.2, .28)
    s.mesh("SunkenColumn_L", column_, "SunkenAtlantisStone", (-4.4, floor_(-4.4, -4.6) - .15, -4.6), (4, 12, -9))
    s.instance("SunkenColumn_L", "SunkenColumn_R", (-2.2, floor_(-2.2, -7.2) - .2, -7.2), (-3, 40, 3))
    drum = kit.lathe([(0, 0), *[(.27, .02), (.28, .05), (.28, .72), (.26, .75)], (0, .75)], 80, crease=40)
    drum.bend(lambda x, y, z: (x * (.94 + .06 * abs(sin(8 * atan2(z, x)))), y + .05 * noise(x * 7, z * 7, 3) * (y > .4), z * (.94 + .06 * abs(sin(8 * atan2(z, x))))))
    for i, (x, z, a, b) in enumerate(((.55, 1.9, 62, 0), (1.42, 1.15, 74, 4), (-.55, 2.75, 20, 90))):
        at = (x, floor_(x, z) + (.20 if b != 90 else .0), z)
        rot = compose((0, a, 0), (0, 0, 90 if b != 90 else 0))
        if i: s.instance("FallenColumn_FG", f"FallenDrum{i + 1}", at, rot, 1 if b != 90 else .8)
        else: s.mesh("FallenColumn_FG", drum, "SunkenAtlantisStone", at, rot)
    spots = []
    while len(spots) < 60:
        z = 4.6 - 16 * rng.random() ** 1.5
        x = rng.uniform(-1, 1) * (3.6 + (5 - z) * .6)
        spots.append((x, floor_(x, z), z, min(.45, .035 * rng.paretovariate(1.3))))
    stones(s, "SeaStone", "TrenchBasaltRock", spots, 3, 9, 71)
    for i, (x, z) in enumerate(((-.3, 4.0), (1.7, 3.6), (-2.1, 3.5))): g.stock(room["Star"], f"Starfish{i + 1}", (x, floor_(x, z) + .005, z), (0, 40 * i, 0), 1.1 - .15 * i)
    tiny = [("Brain", .45), ("Cyan", .42), ("Magenta", .42), ("Tubes", .38), ("Staghorn", .32), ("Bough", .34), ("Table", .4)]
    for i in range(38):
        z = 3.6 - 11 * rng.random()
        x = rng.uniform(-1, 1) * (3.4 + (5 - z) * .55)
        part, k = tiny[rng.randrange(7)]
        g.stock(room[part], f"SeabedLife{i + 1}", (x, floor_(x, z) - .01, z), (0, rng.uniform(0, 360), 0), k * rng.uniform(.6, 1.25))
    s.tool("configure_atmosphere", fogDensity=.036, fogColor=[.012, .115, .17], fogHeightFalloff=.03, fogStartDistance=5.0, fogMaxOpacity=.88)
    s.tool("configure_post_process", anamorphicGlare=.10, filmGrain=0, chromaticAberration=.02, vignetteIntensity=.22)
    s.fstop = 0.0
