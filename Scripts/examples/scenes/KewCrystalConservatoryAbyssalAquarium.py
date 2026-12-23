"""A Victorian palm house at dusk, lit from inside and full of plants, with glowing moon jellyfish drifting over a lily pool."""
from scenes.parts_interior import *

BAY, WALL, DEPTH, RIDGE = 1.5, 3.3, 3.0, 6.3


def eave_curve(n=10):
    """The curved roof from the wall head to the ridge, as (distance from the ridge, height)."""
    return [(DEPTH * cos(pi / 2 * i / n), WALL + (RIDGE - WALL) * sin(pi / 2 * i / n)) for i in range(n + 1)]


def wing_bay():
    """One bay of a wing, front side: iron post, arched glazing and the curved roof. Slots: iron, glass."""
    m, b = Mesh(), BAY
    m.join(lathe([(.10, 0), (.10, .12), (.075, .16), (.055, .22), (.05, WALL - .5), (.075, WALL - .44), (.055, WALL - .40), (.11, WALL - .26), (.13, WALL - .22), (.13, WALL - .14)], 12, crease=30), (-b / 2, 0, DEPTH))
    head = pointed(b - .16, 2.15, .5, 7)
    m.join(sweep(head, [(0, -.03), (.045, -.03), (.045, .03), (0, .03)], ring=True), (0, 0, DEPTH))
    for k in (1, 2, 3): m.join(box(.022, 2.15 + (.67 if k == 2 else .57), .03), (-(b - .16) / 2 + (b - .16) * k / 4, 0, DEPTH))
    for y in (.0, .72, 1.44, 2.13): m.join(box(b - .12, .026, .03), (0, y, DEPTH))
    for s in (-1, 1): m.join(torus(.085, .012, 16, 5), (s * .58, 2.80, DEPTH), (90, 0, 0))
    m.join(rail(b, [(0, 0), (.05, .02), (.09, .06), (.09, .11), (.13, .14), (.13, .18), (0, .18)]), (0, WALL - .16, DEPTH - .02))
    for k in range(5): m.join(lathe([(.012, 0), (.03, .05), (.008, .10), (0, .17)], 5), (-.6 + .3 * k, WALL + .02, DEPTH + .09))
    curve = eave_curve()
    m.join(tube([(-b / 2, y, z) for z, y in curve], .040, 6, caps=False))
    for k in range(1, 5): m.join(tube([(-b / 2 + b * k / 5, y, z) for z, y in curve], .011, 3, caps=False))
    for i in (3, 6): m.join(tube([(-b / 2, curve[i][1], curve[i][0]), (b / 2, curve[i][1], curve[i][0])], .020, 5, caps=False))
    for k in range(4): m.join(tube([(-b / 2 + b * k / 4, RIDGE, 0), (-b / 2 + b * (k + .5) / 4, RIDGE + .24, 0), (-b / 2 + b * (k + 1) / 4, RIDGE, 0)], .012, 4, caps=False)); m.join(sphere(.030, 6, 4), (-b / 2 + b * (k + .5) / 4, RIDGE + .27, 0))
    m.join(prism(pointed(b - .16, 2.15, .5, 7), .006, 1), (0, 0, DEPTH))
    m.grid([[(x, y - .01, z - .01) for x in (-b / 2, b / 2)] for z, y in curve], slot=1)
    return m


def drum_bay(r, sides=16, wall=5.2):
    """One side of the central rotunda. Slots: iron, glass."""
    m, b = Mesh(), 2 * r * sin(pi / sides)
    m.join(lathe([(.15, 0), (.15, .20), (.11, .26), (.08, .34), (.07, wall - .7), (.10, wall - .62), (.08, wall - .56), (.15, wall - .36), (.18, wall - .30), (.18, wall - .2)], 14, crease=30), (-b / 2, 0, 0))
    head = pointed(b - .24, 3.55, .5, 8)
    m.join(sweep(head, [(0, -.04), (.06, -.04), (.06, .04), (0, .04)], ring=True))
    for k in range(1, 5): m.join(box(.024, 3.55 + (.55 if k in (1, 4) else .72), .035), (-(b - .24) / 2 + (b - .24) * k / 5, 0, 0))
    for y in (0, .88, 1.77, 2.66, 3.53): m.join(box(b - .2, .03, .035), (0, y, 0))
    for s in (-1, 1): m.join(torus(.11, .014, 18, 5), (s * (b / 2 - .28), 4.52, 0), (90, 0, 0))
    m.join(rail(b * 1.04, [(0, 0), (.07, .03), (.12, .09), (.12, .16), (.20, .21), (.20, .28), (0, .28)]), (0, wall - .22, -.04))
    m.join(tube([(-b / 2, wall + .10, .10), (b / 2, wall + .10, .10)], .018, 5)); m.join(tube([(-b / 2, wall + .42, .10), (b / 2, wall + .42, .10)], .022, 5))
    for k in range(8): m.join(tube([(-b / 2 + b * k / 8, wall + .05, .10), (-b / 2 + b * k / 8, wall + .42, .10)], .010, 4, caps=False))
    return m.join(prism(pointed(b - .24, 3.55, .5, 8), .006, 1))


def dome_gore(r, high, sides=16, n=14):
    """One gore of the dome, turned to +Z, with ribs, glazing bars and glass. Slots: iron, glass."""
    m, half = Mesh(), pi / sides
    def at(a, t): q = pi / 2 * t * .93; return (r * cos(q) * sin(a), high * sin(q), r * cos(q) * cos(a))
    m.join(tube([at(-half, i / n) for i in range(n + 1)], .055, 7, caps=False))
    for k in range(1, 5): m.join(tube([at(lerp(-half, half, k / 5), i / n) for i in range(n - (2 if k in (1, 4) else 1))], .013, 3, caps=False))
    for i in (2, 4, 6, 8, 10, 12): m.join(tube([at(lerp(-half, half, k / 2), i / n) for k in range(3)], .016, 4, caps=False))
    m.grid([[mul(at(lerp(-half, half, k / 2), i / n), .995) for k in range(3)] for i in range(n + 1)], slot=1)
    return m


def jellyfish():
    """A moon jelly with its bell on Y = 0 to 0.75. Slots: bell, rose glow, cyan glow, veil."""
    rng, m, sides = random.Random(4), Mesh(), 80
    def shell(size, slot, flip, drop=0.0):
        rows = []
        for i in range(15):
            t = i / 14
            a = pi / 2 * t
            r = size * (cos(a) ** .82 if t < 1 else 0.0) * (1 - .10 * smoothstep(.22, 0, t))
            y = .74 * size * sin(a) ** .92 - drop
            rows.append([(r * (1 + .022 * cos(16 * q) * (1 - t) ** .5) * cos(q), y + .040 * size * cos(16 * q) * (1 - t) ** 5, r * (1 + .022 * cos(16 * q) * (1 - t) ** .5) * sin(q)) for q in (tau * k / sides for k in range(sides))])
        rows[-1] = [(0, rows[-1][0][1], 0)] * sides
        m.grid(rows, True, slot, flip=flip)
    shell(1.0, 0, True); shell(.94, 3, False, .015)
    m.join(tube([(.905 * (1 + .022 * cos(16 * q)) * cos(q), .042 * cos(16 * q), .905 * (1 + .022 * cos(16 * q)) * sin(q)) for q in (tau * k / 96 for k in range(96))], .011, 5, 1, True))
    for k in range(4):
        c = tau * k / 4 + .4
        line = [(.33 * cos(c) + .17 * cos(c + a), .44 - .12 * cos(a) * .3, .33 * sin(c) + .17 * sin(c + a)) for a in (lerp(-2.4, 2.4, i / 14) for i in range(15))]
        m.join(tube(line, [.028 * sin(pi * (i + 1) / 16) ** .5 for i in range(15)], 7, 1))
    for k in range(6):
        c, n = tau * k / 6, 30
        size = rng.uniform(1.35, 1.95)
        left, right, mid = [], [], []
        for i in range(n + 1):
            t = i / n
            p = (cos(c) * (.10 + .16 * t) + .10 * sin(t * 4 + k * 1.7) * t, .34 - size * t, sin(c) * (.10 + .16 * t) + .10 * cos(t * 3.4 + k * 2.3) * t)
            w = .125 * sin(pi * min(1, t * .9 + .1)) ** .8 * (1 - .45 * t)
            a = c + 1.1 * sin(t * 5 + k)
            ruffle = .038 * (1 - .5 * t)
            mid.append(p)
            left.append(add(p, (w * cos(a) + ruffle * sin(i * 2.1), .02 * cos(i * 2.1), w * sin(a) + ruffle * cos(i * 2.1))))
            right.append(add(p, (-w * cos(a) + ruffle * cos(i * 1.9), .02 * sin(i * 1.9), -w * sin(a) + ruffle * sin(i * 1.9))))
        m.grid([left, mid, right], slot=1 if k % 2 else 3)
    for k in range(44):
        a, size = tau * (k + rng.uniform(-.2, .2)) / 44, rng.uniform(1.3, 2.7)
        phase, wave = rng.uniform(0, 6), rng.uniform(.04, .10)
        line = [(cos(a) * (.90 - .12 * t) + wave * t * sin(t * 6 + phase), -.01 - size * t, sin(a) * (.90 - .12 * t) + wave * t * cos(t * 5 + phase)) for t in (i / 13 for i in range(14))]
        m.join(tube(line, [.0075 * (1 - .75 * i / 13) for i in range(14)], 3, 2, caps=False))
    return m


def lily(size=.36):
    """A lily pad with a turned-up rim."""
    m, n = Mesh(), 26
    def ring(q, y): return [m.point((q * cos(lerp(.12, tau - .12, i / n)), y + .004 * sin(5 * i), q * sin(lerp(.12, tau - .12, i / n)))) for i in range(n + 1)]
    c, a, b, d = m.point((0, .012, 0)), ring(size * .55, .010), ring(size * .95, .008), ring(size, .038)
    for i in range(n): m.face((c, a[i + 1], a[i]), 0, True); m.face((a[i], a[i + 1], b[i + 1], b[i]), 0, True); m.face((b[i], b[i + 1], d[i + 1], d[i]), 0, True)
    return m


def lotus(r=.15):
    """Slots: petal, eye."""
    m = Mesh()
    for ring, (count, rise, size) in enumerate(((9, .35, 1), (8, .85, .85), (6, 1.7, .66))):
        for k in range(count):
            a = tau * (k + .5 * ring) / count
            leaf_blade(m, (.02 * cos(a), .03 + .012 * ring, .02 * sin(a)), (cos(a), rise, sin(a)), r * size, r * .24, -.8, .5, 0, 4)
    return m.join(sphere(.026, 10, 6, 1), (0, .07, 0))


def basket_post(height=3.3):
    """An iron crook post for two hanging baskets. Slots: iron, moss."""
    m, h = Mesh(), height
    m.join(lathe([(0, 0), (.16, 0), (.16, .07), (.11, .12), (.10, .24), (.065, .32), (.04, .42), (.03, .9), (.05, .94), (.03, .98), (.028, h - .2), (.05, h - .15), (.03, h - .10), (.03, h), (.06, h + .05), (.02, h + .12), (0, h + .24)], 16, crease=45))
    for s in (-1, 1):
        m.join(tube(smooth_line([(0, h - .65, 0), (s * .18, h - .30, 0), (s * .45, h - .08, 0), (s * .70, h - .12, 0), (s * .74, h - .28, 0), (s * .64, h - .32, 0), (s * .60, h - .22, 0)], 4), .015, 7)); m.join(tube(smooth_line([(0, h - .32, 0), (s * .14, h - .22, 0), (s * .22, h - .32, 0), (s * .13, h - .40, 0), (s * .10, h - .32, 0)], 3), .009, 5))
        for p, _ in around(3, .25): m.join(tube([(s * .70 + p[0], h - 1.05, p[2]), (s * .70, h - .13, 0)], .005, 4))
        m.join(lathe([(0, h - 1.30), (.10, h - 1.27), (.19, h - 1.18), (.25, h - 1.05), (.22, h - 1.04), (0, h - 1.02)], 18, 1), (s * .70, 0, 0)); m.join(torus(.255, .010, 24, 5), (s * .70, h - 1.05, 0))
    return m


def topiary():
    """A clipped cone of small leaves in a square planter. Slots: twig, two leaves, planter, iron."""
    rng, m = random.Random(9), Mesh()
    m.join(lathe([(.46, .62), (.44, .9), (.30, 1.5), (.14, 2.05), (0, 2.25)], 14, 1))
    for k in range(850):
        t = sqrt(rng.random())
        y, a = 2.28 - 1.72 * t, k * 2.4
        r = .47 * t + .02
        m.face([m.point(add((r * cos(a), y, r * sin(a)), rotate(q, (rng.uniform(-40, 40), -a * 180 / pi, rng.uniform(-30, 60))))) for q in ((0, 0, 0), (.045, .004, -.024), (.09, .01, 0), (.045, .004, .024))], 1 + k % 2, True)
    m.join(box(.72, .52, .72, .02, 1, 3), (0, .05, 0)); m.join(box(.80, .06, .80, .015, 1, 3), (0, .55, 0))
    for q in range(4): m.join(picture_frame(.52, .32, .8, 3), rotate((0, .15, .36), (0, 90 * q, 0)), (0, 90 * q, 0))
    for x in (-1, 1):
        for z in (-1, 1): m.join(sphere(.045, 8, 5, 4), (x * .32, .03, z * .32))
    return m


def build(s):
    name = "ConservatoryHeroCamera"
    s.tool("scene_new", template="empty", name="KewCrystalConservatoryAbyssalAquarium")
    s.height, s.fstop, s.focus = 1440, 0.0, 15.0
    s.material("MoonJellyBell", (.05, .30, .48), .16, clearcoat=.5, iridescence=.6, iridescenceThicknessNM=420, transmission=.55, ior=1.08, emissive=[.02, .13, .22], surfacePattern="bioluminescentJellyfish", patternScale=1.25, doubleSided=True)
    s.material("MoonJellyVeil", (.30, .20, .60), .25, transmission=.45, ior=1.05, emissive=[.12, .07, .30], doubleSided=True)
    s.material("MoonJellyMarginGlow", (.95, .25, .75), .3, emissive=[1.15, .22, .85], doubleSided=True); s.material("MoonJellyTentacleCyan", (.12, .80, .95), .3, emissive=[.18, .95, 1.2])
    s.material("KewPortlandStone", (.46, .42, .35), .75); s.material("StoneB", (.38, .345, .28), .82); s.material("Mortar", (.20, .18, .15), .95)
    s.material("BotanicalGardenFlagstone", (.24, .24, .245), .38, surfacePattern="cobblestone", patternScale=2.4, clearcoat=.25, clearcoatRoughness=.25)
    s.material("SlabA", (.36, .35, .33), .45, clearcoat=.3, clearcoatRoughness=.25); s.material("SlabB", (.28, .28, .28), .40, clearcoat=.3, clearcoatRoughness=.25); s.material("SlabC", (.42, .385, .33), .5, clearcoat=.2)
    s.material("VictorianWroughtIron", (.62, .66, .60), .45); s.material("DarkIron", (.025, .04, .035), .42, .6)
    s.material("CrystalConservatoryGlass", (.93, .97, .96), .03, transmission=1.0, ior=1.03, doubleSided=True)
    s.material("WarmBotanicalInterior", (.85, .62, .36), .9, emissive=[.62, .32, .10], doubleSided=True); s.material("GlobeLamp", (1, .85, .6), .4, emissive=[2.2, 1.3, .5])
    s.material("AquariumReflectingPool", (.006, .030, .045), .03, clearcoat=1.0)
    for n, c in (("LushMossFoliage", (.045, .16, .035)), ("LeafLight", (.13, .29, .05)), ("LeafDark", (.02, .075, .025)), ("PalmGreen", (.07, .20, .04))): s.material(n, c, .5, doubleSided=True)
    s.material("Bark", (.13, .085, .055), .9); s.material("Lawn", (.035, .085, .022), .95); s.material("Moss", (.10, .10, .04), .95, surfacePattern="emeraldMoss", patternScale=6)
    s.material("LotusPetal", (.80, .42, .55), .5, doubleSided=True); s.material("LotusEye", (.80, .50, .06), .6); s.material("PadGreen", (.05, .17, .055), .32, doubleSided=True)
    s.material("PetalWhite", (.75, .72, .68), .6, doubleSided=True); s.material("PetalViolet", (.33, .13, .60), .6, doubleSided=True)

    # Ground: cobbles, lawns with kerbs, and a slab ring round the pool.
    s.mesh("BotanicalPromenade", box(70, .2, 60), "BotanicalGardenFlagstone", (0, -.2, -14))
    pz, pr = -2.6, 4.3
    ring = Mesh()
    rng = random.Random(3)
    for q, (r0, r1, n) in enumerate(((4.92, 5.60, 4), (5.61, 6.30, 5))):
        for i in range(n):
            a0, a1 = (pi / 8 * (i + e + (.35 if q else 0)) / n for e in (0, 1))
            slab(ring, [(r1 * cos(a0) , r1 * sin(a0) + .006), (r0 * cos(a0), r0 * sin(a0) + .006), (r0 * cos(a1), r0 * sin(a1) - .006), (r1 * cos(a1), r1 * sin(a1) - .006)], .03, .005, .03, rng.randrange(3))
    for k in range(16):
        if k: s.instance("PoolPaving", f"PoolPaving_{k}", (0, 0, pz), (0, 22.5 * k, 0))
        else: s.mesh("PoolPaving", ring, ["SlabA", "SlabB", "SlabC"], (0, 0, pz))
    s.mesh("PathPaving", paving(3.4, 4.2, .62, .02, .06, 5), ["SlabA", "SlabB", "SlabC"], (0, .032, -10.9))
    rim = Mesh()
    for k in range(4):
        a0, a1 = pi / 8 * k / 4 + .0012, pi / 8 * (k + 1) / 4 - .0012
        rim.join(sweep([(pr * cos(lerp(a0, a1, i / 3)), pr * sin(lerp(a0, a1, i / 3))) for i in range(4)], [(-.02, -.2), (.42, -.2), (.42, .10), (.50, .14), (.50, .20), (.46, .24), (.52, .30), (.58, .36), (.56, .43), (.50, .46), (.02, .46), (-.05, .43), (-.05, .36), (-.02, .33)], ring=True, caps=True, slot=k % 2), rot=(-90, 0, 0))
    for k in range(16):
        if k: s.instance("AquariumBasinRim", f"AquariumBasinRim_{k}", (0, 0, pz), (0, 22.5 * k, 0))
        else: s.mesh("AquariumBasinRim", rim, ["KewPortlandStone", "StoneB"], (0, 0, pz))
    pool = Mesh()
    def ripple(x, z): return .32 + .006 * fbm(x * 1.4, z * 2.2, 0, 3) + sum(.010 * exp(-hypot(x - a, z - b) * 1.1) * sin(hypot(x - a, z - b) * 15) for a, b in ((0, .7), (-2.3, -.9), (2.4, -.6)))
    pool.grid([[(q * cos(a), ripple(q * cos(a), q * sin(a)), q * sin(a)) for a in (tau * i / 72 for i in range(72))] for q in (pr * (1 - (j / 24)) + .01 for j in range(25))], True, flip=True)
    s.mesh("AquariumBasinWater", pool, "AquariumReflectingPool", (0, 0, pz))
    pads = [(-2.9, 1.9, 1.1), (-3.3, 1.1, .9), (-2.3, 2.6, .85), (-2.5, 1.4, .7), (3.0, 1.7, 1.15), (2.4, 2.4, .9), (3.45, .9, .8), (2.7, 1.0, .65), (-3.4, -1.5, 1), (3.3, -1.7, 1), (-2.7, -2.4, .8), (2.6, -2.6, .9), (-1.6, 3.1, .7), (1.5, 3.2, .75), (-3.75, .3, .7), (3.8, 0, .6)]
    for k, (x, z, q) in enumerate(pads):
        spot = ((x, .325, pz + z), (0, 67 * k, 0), q)
        if k: s.instance("LilyPad", f"LilyPad_{k}", *spot)
        else: s.mesh("LilyPad", lily(), "PadGreen", *spot)
    for k, (x, z, q) in enumerate(((-2.65, 2.0, 1.2), (2.75, 1.95, 1.25), (-3.1, .75, .9), (3.15, -1.2, 1), (1.85, 2.9, .8))):
        spot = ((x, .33, pz + z), (0, 40 * k, 0), q)
        if k: s.instance("Lotus", f"Lotus_{k}", *spot)
        else: s.mesh("Lotus", lotus(), ["LotusPetal", "LotusEye"], *spot)

    # The palm house: a stone plinth, two wings and a domed rotunda.
    cz, base = -18.0, .95
    plinth = Mesh().join(stone_wall(21.6, .75, 6.9, .375, .8, .012, .02, 4)).join(box(21.9, .14, 7.2, .03, 2), (0, .80, 0)).join(box(21.8, .16, 7.1, .02, 1), (0, 0, 0))
    s.mesh("PalmHousePlinth", plinth, ["KewPortlandStone", "StoneB", "Mortar"], (0, 0, cz))
    r, sides = 4.7, 16
    s.mesh("RotundaPlinth", Mesh().join(cylinder(r + .30, .80, 64)).join(lathe([(0, .80), (r + .36, .80), (r + .42, .84), (r + .42, .91), (r + .38, .95), (0, .95)], 64)).join(lathe([(r + .30, 0), (r + .46, 0), (r + .46, .14), (r + .40, .18), (r + .30, .20)], 64)), "KewPortlandStone", (0, 0, cz))
    stairs = Mesh()
    for k in range(6): stairs.join(box(3.4, .158 * (k + 1), .36, .012, 1), (0, 0, r + 2.15 - .34 * k + cz))
    for x in (-1.95, 1.95): stairs.join(box(.42, 1.05, 2.5, .02, 1), (x, 0, cz + r + 1.15)); stairs.join(box(.52, .10, 2.6, .02, 2), (x, 1.05, cz + r + 1.15))
    s.mesh("RotundaStairs", stairs, "KewPortlandStone")
    iron = ["VictorianWroughtIron", "CrystalConservatoryGlass"]
    k = 0
    for side in (-1, 1):
        for i in range(4):
            x = side * (4.95 + BAY * (i + .5))
            for turn in (0, 180):
                spot = ((x, base, cz), (0, turn, 0))
                if k: s.instance("KewCrystalConservatory", f"KewWingBay_{k}", *spot)
                else: s.mesh("KewCrystalConservatory", wing_bay(), iron, *spot)
                k += 1
    end = Mesh()
    curve = eave_curve()
    outline = [(-z, y) for z, y in curve] + [(z, y) for z, y in curve[::-1][1:]]
    end.join(sweep([(DEPTH, 0)] + [(-x, y) for x, y in outline] + [(-DEPTH, 0)], [(-.05, -.05), (.05, -.05), (.05, .05), (-.05, .05)], ring=True))
    for i in range(1, 12):
        x = -DEPTH + .5 * i
        end.join(box(.03, WALL + (RIDGE - WALL) * sqrt(max(0, 1 - (x / DEPTH) ** 2)), .03), (x, 0, 0))
    for y in (1.1, 2.2, WALL): end.join(box(2 * DEPTH, .04, .04), (0, y, 0))
    s.mesh("WingEnd_L", end, "VictorianWroughtIron", (-10.95, base, cz), (0, -90, 0)); s.instance("WingEnd_L", "WingEnd_R", (10.95, base, cz), (0, 90, 0))
    q = r * cos(pi / sides)
    for i in range(sides):
        a = tau * i / sides
        spot = ((q * sin(a), base, cz + q * cos(a)), (0, a * 180 / pi, 0))
        top = ((0, base + 5.25, cz), (0, a * 180 / pi, 0))
        if i: s.instance("RotundaBay", f"RotundaBay_{i}", *spot); s.instance("KewDomeGore", f"KewDomeGore_{i}", *top)
        else: s.mesh("RotundaBay", drum_bay(r), iron, *spot); s.mesh("KewDomeGore", dome_gore(r - .05, 4.1), iron, *top)
    cap = Mesh().join(lathe([(.50, -.1), (.66, -.1), (.66, .04), (.60, .08), (.58, .12), (.58, .16), (.0, .16)], 24, crease=30)).join(lathe([(0, 1.02), (.72, 1.02), (.76, 1.08), (.66, 1.14), (.55, 1.40), (.30, 1.72), (.10, 1.86), (.06, 1.95), (.10, 2.02), (.04, 2.10), (.03, 2.5), (.075, 2.56), (.02, 2.64), (0, 3.0)], 24, crease=30))
    for p, turn in around(8, .56): cap.join(tube([(p[0], .14, p[2]), (p[0], 1.04, p[2])], .03, 6))
    cap.join(lathe([(.52, .16), (.52, 1.02)], 8, 1))
    s.mesh("RotundaLantern", cap, ["VictorianWroughtIron", "WarmBotanicalInterior"], (0, base + 5.25 + 4.1 * sin(pi / 2 * .93), cz))

    # Inside: warm back screens, globe lamps and tall planting.
    screen = Mesh().join(box(5.9, 2.7, .02), (0, 0, 0))
    s.mesh("InteriorScreen_L", screen, "WarmBotanicalInterior", (-7.95, base + .02, cz - DEPTH + .18)); s.instance("InteriorScreen_L", "InteriorScreen_R", (7.95, base + .02, cz - DEPTH + .18))
    s.mesh("InteriorScreen_C", lathe([(4.35, 0), (4.35, 4.6)][::-1], 24, sweep=150, crease=180), "WarmBotanicalInterior", (0, base + .02, cz), (0, 15, 0))
    s.mesh("HousePalm", palm(4.6, 3, 13, 2.0, .05), ["Bark", "PalmGreen"], (0, base, cz - .3), scale=1.15)
    s.mesh("HouseBanana", banana(3.0, 4, 10), ["LeafLight", "LeafLight", "LushMossFoliage"], (-2.4, base, cz + 1.8)); s.mesh("HouseFern", fern(.85, 2, 15, 11), ["LeafLight", "LushMossFoliage"], (-1.0, base + .1, cz + 3.4)); s.mesh("HouseMonstera", monstera(.8, 3, 16, .5), ["Bark", "LushMossFoliage", "LeafLight"], (2.2, base, cz + 2.9))
    for kind, places in (("HousePalm", ((-2.6, -1.4, .80), (2.7, -1.2, .85), (-8.6, -.2, .62), (7.4, .0, .62), (-6.2, -.8, .55), (9.8, -.4, .58))), ("HouseBanana", ((2.4, 1.2, 1.1), (-5.9, 1.2, .9), (-7.6, 1.4, .8), (5.8, 1.0, .85), (8.8, 1.2, .9), (-9.9, .8, .9))),
                         ("HouseFern", ((1.0, 3.5, 1), (-6.7, 2.2, 1), (-8.4, 2.2, 1.1), (-10.1, 2.2, 1), (-5.4, 2.3, .9), (5.5, 2.3, 1), (6.6, 2.2, 1.1), (8.0, 2.3, 1), (9.4, 2.2, 1), (10.3, 2.2, .9), (0, 3.7, .8), (-3.3, 2.7, 1))), ("HouseMonstera", ((-2.9, 2.6, .9), (-9.2, 1.7, .9), (-6.4, 1.8, .8), (7.4, 1.8, .9), (10.0, 1.6, .8)))):
        for k, (x, z, size) in enumerate(places): s.instance(kind, f"{kind}_{k}", (x, base + (.1 if kind == "HouseFern" else 0), cz + z), (0, 71 * k + 30, 0), size)
    globe = Mesh().join(sphere(.13, 16, 10)).join(tube([(0, .12, 0), (0, 1.4, 0)], .010, 5, 1)).join(lathe([(.05, .11), (.07, .12), (.03, .17), (0, .18)], 12, 1))
    for k, (x, y, z) in enumerate(((-9.9, 2.9, 1.2), (-8.0, 2.9, 1.2), (-6.1, 2.9, 1.2), (6.1, 2.9, 1.2), (8.0, 2.9, 1.2), (9.9, 2.9, 1.2), (-1.5, 4.0, 2.4), (1.5, 4.0, 2.4))):
        spot = (x, base + y, cz + z)
        if k: s.instance("GlobeLamp", f"GlobeLamp_{k}", spot)
        else: s.mesh("GlobeLamp", globe, ["GlobeLamp", "VictorianWroughtIron"], spot)

    # Jellyfish.
    jelly = jellyfish()
    look = ["MoonJellyBell", "MoonJellyMarginGlow", "MoonJellyTentacleCyan", "MoonJellyVeil"]
    s.mesh("HeroMoonJellyfish", jelly, look, (.0, 3.35, -1.9), (9, 14, -7), 1.12)
    for n, at, turn, size in (("West", (-3.5, 4.35, -3.4), (-12, 40, 14), .82), ("East", (3.6, 3.95, -3.2), (8, -35, -13), .78), ("Far_1", (-6.6, 6.3, -9.0), (12, 80, 16), .62), ("Far_2", (6.4, 6.6, -9.4), (-10, 120, -14), .58), ("Far_3", (1.9, 6.3, -6.5), (14, 10, -18), .42), ("Far_4", (-1.9, 5.9, -5.6), (-10, 60, 12), .34)):
        s.instance("HeroMoonJellyfish", n + "MoonJellyfish", at, turn, size)

    # Garden: basket posts, topiary, lamps, flower beds, hedges and a dark tree line.
    basket = trailing(.36, .80, 13, 3, leaf=.13)
    k = 0
    for x, z in ((-5.0, -9.2), (5.0, -9.2), (-7.4, -5.4), (7.4, -5.4)):
        if k: s.instance("ConservatoryPlanter_Post", f"ConservatoryPlanter_Post_{k}", (x, 0, z))
        else: s.mesh("ConservatoryPlanter_Post", basket_post(), ["DarkIron", "Moss"], (x, 0, z))
        for side in (-1, 1):
            spot = ((x + side * .70, 2.26, z), (0, 50 * k, 0))
            if k: s.instance("ConservatoryPlanter_Canopy_1", f"ConservatoryPlanter_Canopy_{k + 1}", *spot)
            else: s.mesh("ConservatoryPlanter_Canopy_1", basket, ["LushMossFoliage", "LeafLight"], *spot)
            k += 1
    s.mesh("Topiary", topiary(), ["Bark", "LushMossFoliage", "LeafLight", "KewPortlandStone", "DarkIron"], (-3.0, 0, -11.2))
    for k, (x, z, size) in enumerate(((3.0, -11.2, 1), (-7.0, -13.2, 1.05), (7.0, -13.2, 1.05), (-10.2, -13.2, 1.05), (10.2, -13.2, 1.05))): s.instance("Topiary", f"Topiary_{k}", (x, 0, z), (0, 90 * k, 0), size)
    s.mesh("GardenLamp", lamp_post(2.9), ["DarkIron", "GlobeLamp", "CrystalConservatoryGlass"], (-2.35, 0, -8.9))
    for k, (x, z) in enumerate(((2.35, -8.9), (-6.6, -1.4), (6.6, -1.4))): s.instance("GardenLamp", f"GardenLamp_{k}", (x, 0, z), (0, 30, 0))
    bed = Mesh().join(box(5.2, .16, 1.9, .04, 2, 1)).join(box(5.0, .02, 1.7), (0, .155, 0))
    s.mesh("FlowerBed", bed, ["Lawn", "KewPortlandStone"], (-8.2, 0, -10.9)); s.instance("FlowerBed", "FlowerBed_R", (8.2, 0, -10.9))
    flower = bush(.36, 6, 260, .10, .7); rng = random.Random(12)
    for j in range(34):
        d = (rng.gauss(0, .15), .30 + rng.uniform(-.04, .08), rng.gauss(0, .15))
        for i in range(5):
            a = tau * i / 5 + j
            flower.face([flower.point(add(d, q)) for q in ((0, 0, 0), (.022 * cos(a + .5), .008, .022 * sin(a + .5)), (.042 * cos(a), .004, .042 * sin(a)), (.022 * cos(a - .5), .008, .022 * sin(a - .5)))], 3, True)
    s.mesh("BedFlowers", flower, ["Bark", "LushMossFoliage", "LeafLight", "PetalWhite"], (-10.3, .16, -10.5))
    k = 0
    for side in (-1, 1):
        for i in range(8):
            for j in range(3):
                x, z = side * (5.95 + .64 * i), -10.35 - .55 * j
                if (side, i, j) == (-1, 0, 0): s.place("BedFlowers", (x, .16, z)); continue
                s.instance("BedFlowers", f"BedFlowers_{k}", (x + .08 * (j % 2), .16, z), (0, 47 * k, 0), .9 + .06 * (k % 4))
                if (i + j) % 2: s.tool("material_assign", object=f"BedFlowers_{k}", material="PetalViolet", slot=3)
                k += 1
    far = prune(tree(7.5, 12, 3000, .23, .42, .6), .035)
    s.mesh("ParkTree", far, ["Bark", "LeafDark", "LushMossFoliage"], (-15.0, -.2, -19))
    for k, (x, z, size) in enumerate(((15.4, -19.5, 1.05), (-20, -14, .95), (20.5, -13.5, 1), (-12.5, -28, 1.35), (12.8, -29, 1.3), (-5, -32, 1.3), (5.5, -33, 1.35), (-20, -27, 1.3), (20.5, -27, 1.35), (-26, -21, 1.2), (27, -21, 1.2), (-14.5, -8, .72), (14.8, -7.5, .75), (0, -36, 1.4), (-30, -32, 1.5), (31, -33, 1.5))): s.instance("ParkTree", f"ParkTree_{k}", (x, -.2, z), (0, 83 * k, 0), size)

    for k in range(26):
        x = -31 + 2.5 * k
        s.instance("BedFlowers", f"ParkHedge_{k}", (x, -.1, -23.5 - 1.2 * (k % 3) if abs(x) < 13 else -18.5 + 2.2 * (k % 2)), (0, 61 * k, 0), 6.5 + .7 * (k % 3))
        s.tool("material_assign", object=f"ParkHedge_{k}", material="LushMossFoliage", slot=3)
    for side in (-1, 1): s.mesh("ParkLawn_" + ("L" if side < 0 else "R"), box(24, .10, 40, .04, 2), "Lawn", (side * 24.5, 0, -16))

    s.tool("environment_set", preset="imperialTwilight", backgroundColor=[.12, .125, .135], exposureStops=-.5, ambientIntensity=.34, hdriRotationDegrees=35, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="TwilightMoonKey", kind="directional", position=[14, 17, 16], target=[0, 0, -6], color=[.66, .78, 1], intensity=1.5, castsShadows=True)
    s.tool("object_add_light", name="DuskRim", kind="directional", position=[-22, 7, -8], target=[0, 1, -6], color=[1, .48, .28], intensity=1.6, castsShadows=True)
    s.tool("object_add_light", name="JellyfishBiolumAura", kind="point", position=[0, 1.5, -1.5], color=[.30, .80, 1], intensity=5, range=11, castsShadows=True)
    for n, x in (("W", -3.5), ("E", 3.6)): s.tool("object_add_light", name="JellyfishAura_" + n, kind="point", position=[x, 2.2, -3.1], color=[.80, .45, 1], intensity=2, range=8, castsShadows=False)
    s.tool("object_add_light", name="ConservatoryWarmGlowLight", kind="point", position=[0, 5.4, cz + 1.2], color=[1, .70, .36], intensity=60, range=20, castsShadows=True)
    for k, x in enumerate((-8.4, -6.0, 6.0, 8.4)): s.tool("object_add_light", name=f"WingGlow_{k}", kind="point", position=[x, 4.4, cz + .8], color=[1, .68, .34], intensity=26, range=12, castsShadows=True)
    for k, (x, z) in enumerate(((-2.35, -8.9), (2.35, -8.9), (-6.6, -1.4), (6.6, -1.4))): s.tool("object_add_light", name=f"LampGlow_{k}", kind="point", position=[x, 2.55, z + .02], color=[1, .72, .38], intensity=5, range=8, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="kodak2383", bloomEnabled=True, bloomIntensity=.32, bloomThreshold=1.1, vignetteIntensity=.2)
    s.tool("object_add_camera", name=name, position=[0, 3.5, 13.4], target=[0, 4.35, -10], focalLengthMM=30.0, setActive=True)
    s.camera = name
