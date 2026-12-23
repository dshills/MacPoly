"""Paris at dusk: a lattice Eiffel Tower over a long pool, a gilded portal with a spiral of light, and an iron pavilion."""
from scenes.parts_landmark import *


def facade(seed=1, bays=5, floors=4):
    """A Haussmann house front, 5 wide and about 6.6 high, facing +Z.
    Slots: 0 stone, 1 dark glass, 2 lit glass, 3 iron, 4 zinc."""
    rng = random.Random(seed)
    m, w, high = Mesh(), 5.0, 1.12
    m.join(box(w, .5 + floors * high, 2.6), (0, 0, -1.3))
    step = w / bays
    for f in range(floors):
        y = .3 + f * high
        m.join(box(w + .08, .06, .14, .015, 1), (0, y + high - .1, .04))
        for b in range(bays):
            x = -w / 2 + (b + .5) * step
            wide, tall = .42, .84 if f else .8
            for sx in (-1, 1): m.join(box(.07, tall, .1), (x + sx * (wide / 2 + .035), y, .03))
            m.join(box(wide + .24, .07, .16, .015, 1), (x, y + tall, .04))
            quad(m, [(x - wide / 2, y, .012), (x + wide / 2, y, .012), (x + wide / 2, y + tall, .012), (x - wide / 2, y + tall, .012)], 2 if rng.random() < .42 else 1)
            m.join(box(.028, tall, .04), (x, y, .015))
            for t in (.36, .7): m.join(box(wide, .02, .035), (x, y + tall * t, .015))
        if f in (1, 3):
            m.join(box(w, .05, .3, .01, 1), (0, y - .05, .12))
            for dy in (.05, .3): m.join(box(w, .018, .018), (0, y + dy, .25), slot=3)
            for k in range(bays * 7): m.join(box(.012, .3, .012), (-w / 2 + w * (k + .5) / (bays * 7), y, .25), slot=3)
    top = .5 + floors * high
    m.join(box(w + .16, .16, .4, .03, 1), (0, top - .1, .02))
    rows = [[(x, top + .06 + yy, zz) for x in (-w / 2, w / 2)] for yy, zz in ((0, .02), (.45, -.12), (.95, -.42), (1.1, -.9))]
    m.grid(rows, slot=4, smooth=False)
    for b in range(bays):
        x = -w / 2 + (b + .5) * step
        m.join(box(.44, .62, .5, .02, 1), (x, top + .1, -.18))
        m.join(cylinder(.25, .5, 16), (x, top + .7, -.45), (90, 0, 0), slot=4)
        quad(m, [(x - .13, top + .18, .078), (x + .13, top + .18, .078), (x + .13, top + .62, .078), (x - .13, top + .62, .078)], 2 if rng.random() < .5 else 1)
        m.join(box(.02, .44, .02), (x, top + .18, .08))
    for x in (-w / 2 + .2, w / 2 - .2):
        m.join(box(.3, 1.5, .8, .02, 1), (x, top, -1.1))
        for k in range(3): m.join(cylinder(.05, .22, 8), (x, top + 1.5, -1.35 + .25 * k), slot=3)
    return m


def portal_ninth(radius=2.45):
    """A ninth of the gate, 40 degrees from the X axis in the XY plane. Slots: 0 enamel, 1 gold, 2 gem."""
    m, r = Mesh(), radius
    m.join(lathe([(r, -.24), (r + .06, -.3), (r + .46, -.3), (r + .54, -.22), (r + .54, .22), (r + .46, .3), (r + .4, .3), (r + .38, .25), (r + .12, .25), (r + .1, .3), (r + .06, .3), (r, .24), (r, -.24)], 14, sweep=40), rot=(-90, 0, 0))
    for edge, thick in ((r + .08, .035), (r + .42, .035), (r - .01, .03)):
        m.join(arc(edge, thick, 0, 40, 14, .29, 8, 1))
    m.join(arc(r + .54, .03, 0, 40, 14, .2, 6, 1))
    for sign in (-1, 1):
        m.join(tube([((r + .25 + sign * .085 * sin(18 * a)) * cos(a), (r + .25 + sign * .085 * sin(18 * a)) * sin(a), .262) for a in (tau * k / 9 / 32 for k in range(33))], .016, 5, 1, caps=False))
    for k in range(4):
        a = tau * (k + .5) / 36
        for side in (-1, 1):
            leaf = Mesh()
            ids = [leaf.point(p) for p in ((0, 0, 0), (.05, .035, .01), (.13, 0, .0), (.05, -.035, .01), (.055, 0, .035))]
            for i in range(4): leaf.face((ids[i], ids[(i + 1) % 4], ids[4])[::-1], 1, True)
            m.join(leaf, ((r + .25) * cos(a), (r + .25) * sin(a), .255), (0, 0, a * 180 / pi + side * 62 + (180 if k % 2 else 0)))
    a, c = pi / 9, Mesh()
    c.join(prism([(-.3, -.12), (.3, -.12), (.36, .2), (.2, .42), (-.2, .42), (-.36, .2)], .74), slot=1)
    c.join(prism([(-.25, -.07), (.25, -.07), (.3, .2), (.17, .37), (-.17, .37), (-.3, .2)], .8), slot=0)
    c.join(prism([(-.2, -.02), (.2, -.02), (.25, .2), (.13, .33), (-.13, .33), (-.25, .2)], .84), slot=1)
    c.join(sphere(.135, 24, 12), (0, .15, .42), scale=(1, 1.15, .6), slot=2)
    c.join(torus(.155, .025, 28, 8), (0, .15, .435), (90, 0, 0), (1, 1, 1.15), slot=1)
    for sx in (-1, 1):
        curl = [(sx * (.3 + .13 * t * cos(5 * t)), -.05 - .16 * t * sin(5 * t), .34) for t in (i / 14 for i in range(15))]
        c.join(tube(curl, [.03 * (1 - .5 * i / 14) for i in range(15)], 6), slot=1)
    return m.join(c, ((r + .1) * cos(a), (r + .1) * sin(a), 0), (0, 0, a * 180 / pi - 90))


def vortex(radius=2.44):
    """A funnel with strands of light that wind into its middle. Slots: 0 plasma, 1 deep space, 2 sparks, 3 dim glow."""
    m, rng = Mesh(), random.Random(11)
    def at(t, a, lift=0.0):
        a += 4.6 * (1 - t) ** 1.25
        return (radius * t * cos(a), radius * t * sin(a), -1.1 * (1 - t) ** 1.8 + lift)
    m.grid([[at(max(.01, 1 - j / 16), tau * k / 60) for k in range(60)] for j in range(17)], True, 1)
    def strand(a, t0, t1, width, slot, lift):
        rows, n = [], 21
        for i in range(n + 1):
            u = i / n
            t = lerp(t0, t1, u)
            w = width * sin(pi * u) ** .7 * (.35 + .9 * t) / max(.12, t) * .5
            wave = .05 * sin(9 * t + a * 5)
            rows.append([at(t, a + wave - w, lift), at(t, a + wave, lift + .02), at(t, a + wave + w, lift)])
        m.grid(rows, slot=slot)
    for arm in range(5):
        base = tau * arm / 5
        strand(base, 1, .03, .30, 3, .025)
        for k in range(8):
            off = rng.gauss(0, .13)
            t0 = rng.uniform(.62, 1)
            strand(base + off, t0, t0 * rng.uniform(.04, .4), rng.uniform(.016, .062), 0, .05 + .004 * k)
    for _ in range(60):
        bead(at(rng.uniform(.1, .98), rng.uniform(0, tau), rng.uniform(.06, .3)), .007 + .014 * rng.random() ** 2, 2, m)
    m.join(sphere(.1, 20, 12), (0, 0, -1.02), slot=2)
    return m


def pavilion_bay(radius=2.2):
    """An eighth of an iron pavilion: base, column, arch and roof. Slots: 0 stone, 1 enamel iron, 2 gold, 3 roof."""
    m, r = Mesh(), radius
    for k, out in enumerate((.62, .36, .12)):
        y = .16 * k
        m.join(lathe([(0, y), (r + out, y), (r + out, y + .13), (r + out + .03, y + .14), (r + out + .03, y + .165), (0, y + .165)], 1, smooth=False, sweep=45), rot=(0, -67.5, 0))
    c, d = ((r * cos(a), 0, r * sin(a)) for a in (pi / 8, 3 * pi / 8))
    top = 3.05
    m.join(lathe([(.13, .48), (.13, .56), (.09, .62), (.1, .85), (.065, .92), (.05, 1.4), (.062, 1.44), (.047, 1.48), (.042, 2.5), (.07, 2.54), (.05, 2.6), (.1, 2.76), (.12, 2.8)], 16, 1), (c[0], 0, c[2]))
    m.join(torus(.066, .014, 16, 5), (c[0], 2.55, c[2]), slot=2)
    side = sub(d, c)
    def at(t, y): return add(c, (side[0] * t, y, side[2] * t))
    m.join(tube([at(i / 20, 2.05 + .68 * sin(pi * i / 20) ** .6) for i in range(21)], .03, 6, 1))
    m.join(tube([at(i / 20, 2.17 + .68 * sin(pi * i / 20) ** .6) for i in range(1, 20)], .014, 5, 2))
    for i in range(1, 12):
        strut(m, at(i / 12, 2.05 + .68 * sin(pi * i / 12) ** .6), at(i / 12, 2.9), .016, 1)
    for sx in (0, 1):
        centre = .16 if not sx else .84
        m.join(tube([at(centre + (1 - 2 * sx) * .07 * (1 - u) * cos(9 * u), 2.62 + .16 * (1 - u) * sin(9 * u)) for u in (q / 20 for q in range(20))], .012, 5, 2))
    strut(m, at(-.02, 2.9), at(1.02, 2.9), .1, 1)
    strut(m, at(-.03, 2.98), at(1.03, 2.98), .05, 2)
    def roof(t): return (r * 1.16 * (1 - t) ** .75 * (1 - .12 * sin(pi * t)) + .1, top + 1.25 * t + .22 * sin(pi * t * .9))
    curve_up = [roof(i / 14) for i in range(15)]
    m.join(lathe([(0, top - .02), (r * 1.2 + .1, top - .02), *curve_up], 10, 3, crease=40, sweep=45), rot=(0, -67.5, 0))
    for k in range(2):
        a = pi / 8 + pi / 8 * k
        m.join(tube([(x * cos(a), y + .012, x * sin(a)) for x, y in curve_up], .024, 5, 2))
    for k in range(6):
        a = pi / 8 + tau * k / 48
        m.join(sphere(.045, 8, 5), ((r * 1.22 + .1) * cos(a), top - .05, (r * 1.22 + .1) * sin(a)), slot=2)
    return m


def pavilion_rail(radius=2.2):
    """The balustrade of one bay. Slots as pavilion_bay."""
    m = Mesh()
    c, d = ((radius * cos(a), 0, radius * sin(a)) for a in (pi / 8, 3 * pi / 8))
    side = sub(d, c)
    def at(t, y): return add(c, (side[0] * t, y, side[2] * t))
    for y, w in ((.62, .03), (1.32, .05)): strut(m, at(.03, y), at(.97, y), w, 1)
    for i in range(1, 10):
        strut(m, at(i / 10, .62), at(i / 10, 1.32), .016, 1)
        if i % 2: m.join(torus(.062, .009, 16, 4), at(i / 10, .97), (90, -atan2(side[2], side[0]) * 180 / pi, 0), slot=2)
    return m


def pavilion_lamp():
    """The finial on the roof and the globe below it. Slots: 0 gold, 1 lamp."""
    m, y = Mesh(), 4.3
    m.join(lathe([(.16, y - .1), (.17, y), (.1, y + .06), (.14, y + .14), (.2, y + .24), (.12, y + .36), (.04, y + .44), (.05, y + .5), (.012, y + .8), (0, y + .82)], 24))
    m.join(tube([(0, 3.05, 0), (0, 2.5, 0)], .014, 6))
    m.join(sphere(.17, 18, 10), (0, 2.34, 0), slot=1)
    for turn in (0, 60, 120): m.join(torus(.172, .008, 20, 4), (0, 2.34, 0), (90, turn, 0), slot=0)
    return m


def build(s):
    s.tool("scene_new", template="empty", name="ParisianAstralPortalEiffel")
    s.bounces, s.fstop = 8, 0.0
    s.material("MuchaArtNouveauPortal", (.03, .17, .21), .24, .55, clearcoat=.8, surfacePattern="gildedArtNouveau", patternScale=2.6)
    s.material("PavilionEnamel", (.025, .12, .13), .35, .5, clearcoat=.5)
    s.material("QuantumAuroraVortex", (.04, .5, .5), .1, doubleSided=True, surfacePattern="auroraPlasmaCore", patternScale=.55)
    s.material("PortalDeepSpace", (.006, .014, .05), .5, emissive=[.006, .03, .075], doubleSided=True)
    s.material("PortalStone", (.56, .52, .46), .38, surfacePattern="marble", patternScale=1.1)
    s.material("PortalSpark", (.4, .9, .95), .3, emissive=[.5, 1.5, 1.6], doubleSided=True)
    s.material("PortalGlow", (.02, .16, .24), .3, emissive=[.03, .34, .46], doubleSided=True)
    s.material("PortalGem", (.03, .5, .55), .06, emissive=[.03, .45, .5], clearcoat=1.0)
    s.material("EiffelBronzeIron", (.25, .165, .105), .46, .6)
    s.material("Parisian24kGold", (.93, .66, .24), .24, 1.0)
    s.material("EiffelChampagneBeacon", (1, .8, .45), .3, emissive=[3.0, 1.75, .62])
    s.material("LampGlass", (1, .85, .6), .4, emissive=[2.4, 1.45, .6])
    s.material("PavilionRoof", (.1, .2, .19), .38, .7, surfacePattern="scales", patternScale=2.6)
    for i, c in enumerate(((.115, .112, .12), (.15, .142, .142), (.09, .09, .1))): s.material(f"WetSett{i}", c, (.2, .28, .15)[i], clearcoat=.7, clearcoatRoughness=.08)
    s.material("ParisianWetCobbles", (.13, .128, .135), .24, clearcoat=.6, surfacePattern="cobblestone", patternScale=2.4)
    s.material("EsplanadeMirrorPool", (.012, .03, .06), .03, clearcoat=1.0, clearcoatRoughness=.01, surfacePattern="waterRipples", patternScale=2.2)
    s.material("HaussmannLimestone", (.62, .56, .46), .7, surfacePattern="venetianPlaster", patternScale=1.4)
    s.material("PoolStone", (.6, .57, .51), .42)
    s.material("DarkGlass", (.03, .045, .07), .06, clearcoat=1.0)
    s.material("LitRoom", (1, .75, .42), .5, emissive=[1.15, .64, .24])
    s.material("ZincRoof", (.16, .2, .26), .4, .5)
    s.material("ParisIronLamp", (.035, .05, .048), .42, .7)
    s.material("PlaneBark", (.2, .16, .11), .9)
    s.material("PlaneLeafLight", (.17, .27, .06), .6, doubleSided=True)
    s.material("PlaneLeafDark", (.07, .13, .035), .65, doubleSided=True)
    s.material("PlanterLead", (.13, .14, .15), .5, .6)

    s.tool("object_add_primitive", kind="plane", name="ChampDeMarsPlaza", size=170.0, translation=[0, -.05, -40], material="ParisianWetCobbles")
    s.mesh("Setts", setts(3, 3), [f"WetSett{i}" for i in range(3)], (-10.5, 0, 9))
    for x in range(8):
        for z in range(9):
            if x or z: s.instance("Setts", f"Setts_{x}_{z}", (-10.5 + 3 * x, 0, 9 - 3 * z), (0, 180 * ((x + z) % 2), 0))

    add_tower(s, "ParisEiffelTower", 25.0, (0, 0, -32), 14, "EiffelBronzeIron", "Parisian24kGold", "EiffelChampagneBeacon", "HaussmannLimestone")

    s.mesh("PoolKerb", box(1.985, .24, .42, .035, 2), "PoolStone", (-2.35, 0, -4.2), (0, 90, 0))
    spots = [(x, -4.2 - 2 * k, 90, 1) for k in range(9) for x in (-2.35, 2.35)][1:]
    spots += [(-1.72 + 1.72 * k, z, 0, .87) for k in range(3) for z in (-3.0, -21.4)]
    for k, (x, z, turn, long) in enumerate(spots): s.instance("PoolKerb", f"PoolKerb{k + 2}", (x, 0, z), (0, turn, 0), (long, 1, 1))
    s.tool("object_add_primitive", kind="plane", name="MirrorPool", width=4.4, depth=18.2, translation=[0, .15, -12.2], material="EsplanadeMirrorPool")

    cypress = leafy_cone(1.9, .42, 1100, .1)
    cypress.join(box(.72, .5, .72, .03, 1), (0, -.42, 0), slot=3).join(box(.8, .07, .8, .02, 1), (0, .06, 0), slot=3)
    s.mesh("PoolCypress", cypress, ["PlaneBark", "PlaneLeafDark", "PlaneLeafLight", "PlanterLead"], (-3.5, .42, -6.2))
    for k in range(1, 10): s.instance("PoolCypress", f"PoolCypress{k}", ((-3.5, 3.5)[k % 2], .42, -6.2 - 3.6 * (k // 2)), (0, 47 * k, 0))

    # The portal on its round steps.
    at, turn = (-3.75, 0, 1.3), 24
    step = lathe([(0, 0), (3.1, 0), (3.1, .11), (3.13, .12), (3.13, .155), (3.115, .17), (0, .17)], 80)
    step.join(torus(3.105, .014, 80, 5), (0, .1, 0), slot=1)
    s.mesh("PortalStep", step, ["PortalStone", "Parisian24kGold"], at)
    for k in (1, 2): s.instance("PortalStep", f"PortalStep{k + 1}", (at[0], .17 * k, at[2]), (0, 40 * k, 0), (1 - .115 * k, 1, 1 - .115 * k))
    block = box(.7, .5, 1.1, .05, 2).join(box(.78, .08, 1.18, .025, 1), (0, .5, 0), slot=1)
    block.join(box(.5, .3, .02, .008, 1), (0, .1, .545), slot=1).join(box(.44, .24, .03, .008, 1), (0, .13, .547))
    for k, x in enumerate((-1.75, 1.75)):
        spot = add(at, rotate((x, .5, 0), (0, turn, 0)))
        if k: s.instance("PortalBlock", "PortalBlock2", spot, (0, turn, 0))
        else: s.mesh("PortalBlock", block, ["PortalStone", "Parisian24kGold"], spot, (0, turn, 0))
    s.mesh("GrandAstralPortal", portal_ninth(), ["MuchaArtNouveauPortal", "Parisian24kGold", "PortalGem"])
    ring = [("GrandAstralPortal", 70)] + [(f"GrandAstralPortal_{k + 1}", 70 + 40 * k) for k in range(1, 9)]
    for k, (name, roll) in enumerate(ring):
        if k: s.instance("GrandAstralPortal", name)
        s.place(name, (0, 0, 0), (0, 0, roll))
    s.mesh("GrandAstralPortal_Vortex", vortex(), ["QuantumAuroraVortex", "PortalDeepSpace", "PortalSpark", "PortalGlow"])
    s.tool("object_add_empty", name="PortalFrame")
    for name in [n for n, _ in ring] + ["GrandAstralPortal_Vortex"]: s.tool("object_reparent", object=name, parent="PortalFrame")
    s.place("PortalFrame", (at[0], 3.35, at[2]), (0, turn, 0))

    at, slots = (5.6, 0, -2.4), ["PoolStone", "PavilionEnamel", "Parisian24kGold", "PavilionRoof"]
    s.mesh("ChampDeMarsPavilion", pavilion_bay(), slots, at, (0, 30, 0))
    s.mesh("PavilionRail", pavilion_rail(), slots[:3], at, (0, 30, 0))
    for k in range(1, 8):
        s.instance("ChampDeMarsPavilion", f"ChampDeMarsPavilion_{k + 1}", at, (0, 30 + 45 * k, 0))
        if k != 1: s.instance("PavilionRail", f"PavilionRail{k + 1}", at, (0, 30 + 45 * k, 0))
    s.mesh("PavilionLantern", pavilion_lamp(), ["Parisian24kGold", "LampGlass"], at)

    lamps = [(x, z) for z in (2.5, -5.5, -13.5, -21.5) for x in (-8.3, 8.6)]
    for k, (x, z) in enumerate(lamps):
        if k: s.instance("ParisStreetLamp", f"ParisStreetLamp{k + 1}", (x, 0, z))
        else: s.mesh("ParisStreetLamp", street_lamp(), ["ParisIronLamp", "LampGlass", "Parisian24kGold"], (x, 0, z))
    s.mesh("PlaneTree", far_tree(5.6, 3, 2300, .235, .36, .6), ["PlaneBark", "PlaneLeafLight", "PlaneLeafDark"], (-11.5, 0, -4))
    for k in range(1, 14):
        s.instance("PlaneTree", f"PlaneTree{k + 1}", ((-11.5, 12)[k % 2], 0, -4 - 5.2 * (k // 2)), (0, 71 * k, 0), .92 + .05 * (k % 4))
    s.mesh("HouseFront", facade(1), ["HaussmannLimestone", "DarkGlass", "LitRoom", "ParisIronLamp", "ZincRoof"], (-17, 0, -8), (0, 90, 0), 1.25)
    s.instance("HouseFront", "HouseFrontB", (17.5, 0, -8), (0, -90, 0), 1.25)
    for k in range(1, 7):
        s.instance(("HouseFront", "HouseFrontB")[k % 2], f"House_L{k}", (-17, 0, -8 - 6.25 * k), (0, 90, 0), (1.25, 1.25 + .06 * (k % 3), 1.25))
        s.instance(("HouseFrontB", "HouseFront")[k % 2], f"House_R{k}", (17.5, 0, -8 - 6.25 * k), (0, -90, 0), (1.25, 1.25 + .05 * (k % 4), 1.25))
    for k in range(9):
        s.instance(("HouseFront", "HouseFrontB")[k % 2], f"House_Far{k}", (-26 + 6.5 * k, 0, -58), (0, 0, 0), (1.3, 1.15 + .1 * (k * 5 % 3), 1.3))

    sky_haze(s, (.86, .86, .95))
    s.tool("environment_set", preset="imperialTwilight", backgroundColor=[.04, .06, .16], exposureStops=-.25, ambientIntensity=.3,
           hdriRotationDegrees=40.0, hdriBackgroundBlur=.9, hdriVisibleInBackground=True)
    s.mesh("EveningStars", star_field(170, 150, .16, 3, .12), ["LampGlass"] * 3, (0, 0, 0))
    s.tool("object_add_light", name="ParisDuskRim", kind="directional", position=[22, 9, -10], target=[0, 3, -14], color=[1, .6, .34], intensity=3.4, castsShadows=True)
    s.tool("object_add_light", name="EiffelTowerUplight", kind="point", position=[0, 2.6, -32], color=[1, .66, .28], intensity=150.0, castsShadows=False)
    s.tool("object_add_light", name="EiffelTowerUplight_High", kind="point", position=[0, 11, -32], color=[1, .66, .28], intensity=60.0, castsShadows=False)
    s.tool("object_add_light", name="PortalAuroraSpill", kind="point", position=[-3.0, 2.6, 3.2], color=[.2, .85, .9], intensity=16.0, castsShadows=True)
    s.tool("object_add_light", name="PavilionLamp", kind="point", position=[5.6, 2.3, -2.4], color=[1, .7, .36], intensity=16.0, castsShadows=False)
    s.tool("object_add_light", name="PortalRingKey", kind="area", position=[2.5, 6.0, 10], target=[-3.6, 2.8, 1.3], color=[1, .84, .66], intensity=11.0, areaWidth=3.0, areaHeight=2.4, castsShadows=True)
    for k, (x, z) in enumerate(lamps[:4]):
        s.tool("object_add_light", name=f"StreetLampGlow{k + 1}", kind="point", position=[x, 3.05, z], color=[1, .7, .34], intensity=9.0, range=11.0, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="kodak2383", filmGrain=.04, anamorphicGlare=.12, chromaticAberration=.03, vignetteIntensity=.2, bloomIntensity=.35)
    s.tool("configure_atmosphere", fogDensity=.006, fogColor=[.16, .13, .25], fogHeightFalloff=.08, fogBaseHeight=1.0, fogStartDistance=16.0, fogMaxOpacity=.4)
    s.tool("object_add_camera", name="ParisMilestoneCam", position=[.5, 2.2, 12.8], target=[0, 6.0, -14], focalLengthMM=24.0, setActive=True)
    s.camera = "ParisMilestoneCam"
