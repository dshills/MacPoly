"""A crystal citadel on a floating island, with smaller islands around it, above a lagoon under a ringed planet."""
from scenes.parts_landmark import *

CRYSTAL = ["CrystalViolet", "CrystalCyan", "CrystalTip"]


def spire(height=3.4, radius=.42):
    """A slender marble tower with a gold cap that holds a crystal. Slots: 0 marble, 1 gold, 2 window light, 3 to 5 crystal."""
    m, h, r = Mesh(), height, radius
    m.join(lathe([(0, 0), (r * 1.35, 0), (r * 1.35, .1), (r * 1.12, .18), (r, .34), (r * .86, h * .6), (r * .84, h * .74), (r * 1.2, h * .8), (r * 1.24, h * .83), (r * 1.24, h * .86), (r * .95, h * .86), (0, h * .86)], 28))
    for y, w in ((.12, 1.3), (h * .5, .9), (h * .77, 1.04), (h * .845, 1.26)): m.join(torus(r * w, .022, 28, 5), (0, y, 0), slot=1)
    for (x, _, z), turn in around(5, r * .86):
        a = arch(.13, .52, .035, .06, 6, .5)
        for y in (h * .24, h * .56):
            m.join(a, (x, y, z), (0, turn, 0), slot=1)
            m.join(box(.12, .44, .03), (x, y, z), (0, turn, 0), slot=2)
    for (x, _, z), turn in around(8, r * 1.12):
        m.join(box(.1, .13, .06), (x, h * .86, z), (0, turn, 0))
    m.join(lathe([(r * .9, h * .86), (r * .86, h * .93), (r * .5, h * 1.0), (r * .28, h * 1.1), (r * .34, h * 1.12), (.0, h * 1.12)], 28, 1))
    c = Mesh()
    crystal(c, h * .42, r * .36, seed=5)
    c.slots = [k + 3 for k in c.slots]
    return m.join(c, (0, h * 1.08, 0))


def hall_bay():
    """A twelfth of the round hall: steps, column, arch, frieze and dome. Slots: 0 marble, 1 gold, 2 window light."""
    m = Mesh()
    for k in range(4):
        r, y = 3.35 - .2 * k, .13 * k
        m.join(lathe([(r - .24, y), (r, y), (r, y + .11), (r - .02, y + .13), (r - .24, y + .13)] if k < 3 else [(0, y), (r, y), (r, y + .11), (r - .02, y + .13), (0, y + .13)], 5, sweep=30))
    a = pi / 12
    x, z = 2.2 * cos(a), -2.2 * sin(a)
    m.join(lathe([(.21, .52), (.21, .6), (.17, .66), (.13, .72), (.115, 2.3), (.15, 2.36), (.2, 2.48), (.21, 2.55)], 14), (x, 0, z))
    for y, w in ((.68, .165), (2.33, .15)): m.join(torus(w, .02, 14, 5), (x, y, z), slot=1)
    turn = 90 + 15
    m.join(arch(.86, 1.95, .1, .16, 10, .35), (2.18 * cos(a * 2), .55, -2.18 * sin(a * 2)), (0, turn + 15, 0), slot=0)
    m.join(lathe([(1.95, 2.55), (2.42, 2.55), (2.42, 2.66), (2.36, 2.7), (2.36, 2.9), (2.52, 2.98), (2.52, 3.05), (1.8, 3.05)], 5, sweep=30, crease=20))
    m.join(lathe([(2.375, 2.75), (2.4, 2.78), (2.4, 2.84), (2.375, 2.87)], 5, 1, sweep=30))
    m.join(lathe([(1.75, 3.05), (1.75, 3.12), (1.62, 3.16), (1.62, 3.85), (1.78, 3.93), (1.78, 4.0), (1.6, 4.0)], 5, sweep=30, crease=20))
    w = (1.64 * cos(a), 3.2, -1.64 * sin(a))
    m.join(arch(.34, .58, .05, .08, 8, .4), w, (0, turn, 0), slot=1)
    m.join(box(.32, .5, .03), w, (0, turn, 0), slot=2)
    def curve_up(t): return (1.62 * cos(pi / 2 * t) ** .85 * (1 - .3 * t) + .36 * t, 4.0 + 1.25 * sin(pi / 2 * t))
    m.join(lathe([curve_up(i / 10) for i in range(11)], 5, 0, sweep=30))
    for q in (0, 1):
        b = pi / 12 * (1 + 2 * q) - pi / 12
        m.join(tube([(p[0] * cos(b), p[1] + .01, -p[0] * sin(b)) for p in (curve_up(i / 10) for i in range(11))], .022 if q else .034, 5, 1))
    for k in range(3):
        b = pi / 6 * (k + .5) / 3
        m.join(lathe([(.03, 3.05), (.05, 3.1), (.02, 3.2), (.035, 3.24), (.0, 3.3)], 6, 1), (2.42 * cos(b), 0, -2.42 * sin(b)))
    return m


def hoop():
    """One gold hoop of the armillary rings, 1 m in radius. Slots: 0 gold, 1 light."""
    m = torus(1, .03, 72, 6)
    m.join(torus(.945, .009, 60, 4))
    for (x, _, z), _ in around(8, 1): bead((x, 0, z), .05, 1, m)
    return m


def banner(width=1.2, height=2.7):
    """Silk that hangs from its top edge at the origin, with a pointed end and a gold hem. Slots: 0 silk, 1 gold."""
    m, n, rows = Mesh(), 20, []
    def end(u): return height * (.8 + .2 * (1 - abs(2 * u - 1)))
    def at(u, v): return (width * (u - .5) * (1 - .05 * sin(pi * v)), -end(u) * v, (.012 + .075 * v) * sin(u * 15 + 1.6 * v) + .07 * sin(v * 3.0) * v)
    for j in range(25): rows.append([at(i / n, j / 24) for i in range(n + 1)])
    m.grid(rows, slot=0, flip=True)
    for u in (0, 1): m.join(tube([at(u, j / 24) for j in range(25)], .014, 5, 1))
    m.join(tube([at(i / n, 1) for i in range(n + 1)], .018, 5, 1))
    for i in range(1, 2 * n):
        p = at(i / n / 2, 1)
        strut(m, p, add(p, (0, -.09, 0)), .012, 1)
    p = at(.5, 1)
    m.join(lathe([(0, -.36), (.055, -.34), (.04, -.14), (.028, -.1), (.045, -.05), (0, 0)], 14, 1), p)
    return m


def pole():
    """A gold mast with a crossbar. Slots: 0 gold, 1 marble."""
    m = Mesh()
    m.join(lathe([(0, 0), (.24, 0), (.24, .1), (.2, .14), (.17, .3), (.1, .36), (0, .36)], 28, 1))
    m.join(lathe([(.07, .34), (.045, .44), (.038, 2.0), (.055, 2.03), (.038, 2.06), (.034, 3.75), (.06, 3.8), (.04, 3.86), (.09, 3.96), (.1, 4.03), (.05, 4.12), (.02, 4.2), (.035, 4.24), (0, 4.42)], 20))
    m.join(tube([(-.72, 3.62, .07), (.72, 3.62, .07)], .026, 10))
    for x in (-.72, .72): m.join(sphere(.055, 14, 8), (x, 3.62, .07))
    for x in (-.45, 0, .45): m.join(torus(.036, .012, 12, 5), (x, 3.62, .07), (0, 0, 90))
    for x in (-.4, .4): m.join(tube(curve([(x, 3.62, .07), (x * .6, 3.78, .05), (0, 3.86, 0)], 5), .008, 5))
    return m


def pedestal():
    """A round runic altar. Slots: 0 marble, 1 runes, 2 gold."""
    m = Mesh()
    for k, r in enumerate((1.5, 1.28)):
        m.join(lathe([(0, .13 * k), (r, .13 * k), (r, .13 * k + .1), (r - .02, .13 * k + .13), (0, .13 * k + .13)], 56))
    m.join(lathe([(0, .26), (.98, .26), (.98, .34), (.9, .4), (.9, .74), (1.0, .82), (1.02, .9), (.8, .92), (.78, .88), (0, .88)], 56, crease=25))
    m.join(lathe([(.905, .44), (.915, .45), (.915, .69), (.905, .7)], 56, 1))
    for r, y in ((.925, .42), (.93, .715), (.79, .915), (1.27, .265)): m.join(torus(r, .014, 56, 4), (0, y, 0), slot=2)
    return m


def glow_plant(seed=3):
    """Curling stems with lit buds. Slots: 0 stem, 1 buds, 2 bright tips."""
    rng, m = random.Random(seed), Mesh()
    for k in range(17):
        a, h = k * 2.4, rng.uniform(.5, 1.5)
        lean = rng.uniform(.15, .6)
        path = [(cos(a) * (.1 + lean * t * t), h * t - .35 * lean * t ** 4, sin(a) * (.1 + lean * t * t)) for t in (i / 9 for i in range(10))]
        m.join(tube(path, [.03 * (1 - .6 * i / 9) for i in range(10)], 6))
        if k % 3: m.join(lathe([(.015, -.01), (.10, -.06), (.15, -.045), (.14, .01), (.08, .06), (0, .08)], 14, 1), path[-1], (rng.uniform(-20, 20), 0, rng.uniform(-20, 20)), h * .9)
        else: m.join(sphere(.06, 12, 8), path[-1], slot=2)
        for t in (4, 6): bead(add(path[t], (.03, 0, .02)), .017, 2, m)
    return m


def fall(height, width, seed):
    """Falling water: a broad sheet that frays into finer strands. The lip is at the origin."""
    rng, m = random.Random(seed), Mesh()
    for k in range(24):
        x, w = width * (-.42 + .84 * (k * .618 % 1)), rng.uniform(.03, .12) * width * (2.2 if k < 5 else 1)
        drop, out, rows = height * rng.uniform(.45, .95) if k > 7 else height, rng.uniform(.15, .5), []
        for i in range(15):
            t = i / 14
            spread = 1 + .35 * t
            y, z = -drop * t ** 1.6 + .03, out * sqrt(t) + .012 * k * t
            wob = .025 * sin(7 * t + 2.4 * k)
            rows.append([((x + s * w * (1 - .75 * t ** 3)) * spread + wob, y, z + (.03 if not s else 0)) for s in (-1, 0, 1)])
        m.grid(rows, slot=0, flip=True)
    return m


def build(s):
    s.tool("scene_new", template="empty", name="PandoraFloatingCrystalCitadel")
    s.material("GalaxyNebulaCore", (.2, .4, .9), .1, clearcoat=.9, iridescence=.45, surfacePattern="galaxyNebulaCrystal", patternScale=1.6)
    s.material("CrystalViolet", (.12, .035, .42), .07, clearcoat=1.0, iridescence=.35, emissive=[.09, .02, .30])
    s.material("CrystalCyan", (.02, .2, .5), .07, clearcoat=1.0, iridescence=.3, emissive=[.015, .17, .40])
    s.material("CrystalTip", (.25, .5, .9), .06, clearcoat=1.0, iridescence=.3, emissive=[.16, .42, .95])
    s.material("RoyalDamaskBanner", (.5, .045, .13), .5, doubleSided=True, surfacePattern="damaskRoyalSilk", patternScale=3.4)
    s.material("IslandTurf", (.035, .13, .115), .9)
    s.material("CragPale", (.27, .26, .33), .85)
    s.material("CragDark", (.13, .125, .19), .8)
    s.material("Roots", (.16, .1, .08), .9)
    s.material("CitadelPearlMarble", (.74, .76, .84), .32, clearcoat=.3)
    s.material("PierMarble", (.55, .58, .68), .2, clearcoat=.5, surfacePattern="marble", patternScale=1.3)
    s.material("PierMarbleDark", (.12, .14, .22), .2, clearcoat=.5, surfacePattern="marble", patternScale=1.3)
    s.material("AstralCrownGold", (.95, .68, .26), .2, 1.0)
    s.material("PandoraLagoonWater", (.008, .04, .075), .03, clearcoat=.96, surfacePattern="waterRipples", patternScale=1.5)
    s.material("WindowLight", (1, .8, .55), .4, emissive=[1.7, 1.0, .5])
    s.material("BudGlow", (.05, .6, .66), .4, emissive=[.05, .75, .85], doubleSided=True)
    s.material("TipGlow", (.7, .95, 1), .3, emissive=[.9, 2.0, 2.1])
    s.material("PlantStem", (.05, .1, .16), .5)
    s.material("RunicObsidianStone", (.05, .06, .1), .4, surfacePattern="bioluminescentRunes", patternScale=3.2)
    s.material("FallingWater", (.42, .62, .8), .3, transmission=.8, ior=1.05, emissive=[.02, .05, .08], doubleSided=True)
    s.material("WillowLeaf", (.16, .07, .36), .55, emissive=[.02, .008, .05], doubleSided=True)
    s.material("WillowLeafBright", (.06, .34, .42), .5, emissive=[.01, .07, .09], doubleSided=True)
    s.material("PlanetSurface", (.34, .42, .7), .9, emissive=[.012, .02, .05], surfacePattern="marble", patternScale=.05)
    s.material("PlanetRing", (.7, .66, .85), .9, emissive=[.1, .1, .17], doubleSided=True)
    s.material("PlanetRingDim", (.36, .33, .5), .9, emissive=[.045, .045, .09], doubleSided=True)
    s.material("FarPeaks", (.1, .13, .24), .95)

    s.tool("object_add_primitive", kind="plane", name="PandoraMirrorLagoon", size=260.0, translation=[0, 0, -60], material="PandoraLagoonWater")
    s.mesh("FarPeaks", mountain(120, 26, 11, 5, 38, .8), ["FarPeaks"] * 3, (-52, -.4, -112))
    s.instance("FarPeaks", "FarPeaks2", (58, -.4, -116), (0, 180, 0), (1.1, .8, 1))

    rock = ["IslandTurf", "CragPale", "CragDark", "Roots"]
    hero, home = island(5.0, 6.2, 5, 22, 88, 34, .05), (0, 7.0, -13.2)
    s.mesh("PandoraCrystalCitadel", hero, rock, home)
    s.modifier("PandoraCrystalCitadel", "displace", strength=.10, noiseScale=1.7, octaves=5, seed=9)
    floor = add(home, (0, .1, 0))
    s.mesh("CitadelHall", hall_bay(), ["CitadelPearlMarble", "AstralCrownGold", "WindowLight"], floor)
    for k in range(1, 12): s.instance("CitadelHall", f"CitadelHall_{k + 1}", floor, (0, 30 * k, 0))
    heart = Mesh()
    crystal(heart, 1.9, .5, seed=8)
    s.mesh("CitadelHeart", heart, ["GalaxyNebulaCore"] * 3, add(floor, (0, .5, 0)))
    crown = Mesh()
    crystal(crown, 3.7, .5, seed=3)
    for k in range(6): crystal(crown, 1.5 - .2 * (k % 2), .2, (.42 * cos(k * 1.047), 0, .42 * sin(k * 1.047)), (24 * sin(k * 1.047), 0, -24 * cos(k * 1.047)), k + 20)
    s.mesh("CitadelCrown", crown, CRYSTAL, add(floor, (0, 5.0, 0)))
    s.mesh("CitadelRings", hoop(), ["AstralCrownGold", "TipGlow"], add(floor, (0, 6.8, 0)), (12, 0, 8), 1.05)
    s.instance("CitadelRings", "CitadelRings2", add(floor, (0, 7.5, 0)), (-18, 0, 14), .8)
    s.instance("CitadelRings", "CitadelRings3", add(floor, (0, 7.1, 0)), (76, 20, 0), 1.25)
    s.mesh("CitadelSpire", spire(), ["CitadelPearlMarble", "AstralCrownGold", "WindowLight", *CRYSTAL], add(floor, (3.4, -.1, .7)))
    for k, (x, z, size) in enumerate(((-3.4, .7, 1.0), (2.75, -2.1, 1.32), (-2.75, -2.1, 1.32), (0, -3.4, 1.55), (3.9, -1.0, .72), (-3.9, -1.0, .72)), 2):
        s.instance("CitadelSpire", f"CitadelSpire{k}", add(floor, (x, -.1, z)), (0, 50 * k, 0), size)
    s.mesh("CrystalCluster", cluster(12, 1.5, .75, 4), CRYSTAL, add(home, (-3.9, -.05, 2.0)), (0, 20, 0), .8)
    s.instance("CrystalCluster", "CrystalCluster2", add(home, (3.9, -.05, 2.1)), (0, 200, 0), .72)
    below = [(0, -5.7, .3, 1.1), (1.5, -3.6, 1.6, .7), (-1.7, -3.3, 1.4, .8)]
    for k, (x, y, z, size) in enumerate(below, 3): s.instance("CrystalCluster", f"CrystalCluster{k}", add(home, (x, y, z)), (180, 70 * k, 0), size)
    s.mesh("Waterfall", fall(7.2, .9, 2), "FallingWater", add(home, (-2.1, -.05, 4.25)), (0, -24, 0))
    s.instance("Waterfall", "Waterfall2", add(home, (2.7, -.1, 3.95)), (0, 32, 0), (.7, 1, 1))
    s.mesh("GlowWillow", far_tree(1.7, 6, 1500, .11, .5, .55, droop=.5, twig=.006), ["Roots", "WillowLeaf", "WillowLeafBright"], add(home, (-3.2, 0, 2.9)))
    s.instance("GlowWillow", "GlowWillow2", add(home, (3.35, 0, 2.75)), (0, 140, 0), .85)

    s.mesh("SkyIsland", island(2.3, 3.6, 12, 12, 56, 24, .1), rock, (-11.5, 9.6, -20))
    spots = [(-11.5, 9.6, -20, 1.0, 0), (-7.7, 12.9, -29, .8, 130), (11.6, 8.2, -18.5, 1.05, 200), (9.3, 13.2, -31, .85, 70), (17.5, 12.0, -33, 1.3, 310),
             (-18.5, 13.4, -36, 1.4, 250), (6.6, 4.6, -26, .55, 20), (-6.8, 4.4, -25, .5, 160), (-21, 6.6, -30, .8, 40)]
    for k, (x, y, z, size, turn) in enumerate(spots):
        if k: s.instance("SkyIsland", f"SkyIsland{k + 1}", (x, y, z), (0, turn, 0), size)
        s.instance("CrystalCluster", f"SkyCrystals{k + 1}", (x + .2 * size, y + .02, z), (0, turn * 1.7, 0), size * (1.25 if k % 2 else 1.0))
        if k < 7: s.instance("GlowWillow", f"SkyWillow{k + 1}", (x - 1.15 * size, y + .05, z + .8 * size), (0, turn, 0), size)
    s.instance("Waterfall", "SkyWaterfall", (-11.1, 9.5, -17.85), (0, 5, 0), (.5, .75, .6))
    s.instance("Waterfall", "SkyWaterfall2", (11.1, 8.1, -16.4), (0, -10, 0), (.5, .7, .6))

    # The marble landing in front.
    s.mesh("SanctuaryPierDeck", paving(3.6, 3.6, .9, .012, .16, 2, .014, 2), ["PierMarble", "PierMarbleDark"], (-5.4, .46, 4.4))
    for k in range(1, 4): s.instance("SanctuaryPierDeck", f"SanctuaryPierDeck{k + 1}", (-5.4 + 3.6 * k, .46, 4.4), (0, 180 * (k % 2), 0))
    s.mesh("PierEdge", box(3.58, .5, .5, .05, 2).join(box(3.58, .16, .36, .03, 1), (0, 0, -.4)), "CitadelPearlMarble", (-5.4, 0, 2.5))
    for k in range(1, 4): s.instance("PierEdge", f"PierEdge{k + 1}", (-5.4 + 3.6 * k, 0, 2.5))
    s.mesh("RunicAltar", pedestal(), ["PierMarble", "RunicObsidianStone", "AstralCrownGold"], (0, .46, 4.3), (0, 0, 0), .86)
    s.mesh("ForegroundAstralCrystal", cluster(9, 1.25, .4, 11), ["GalaxyNebulaCore", "CrystalViolet", "CrystalTip"], (0, 1.2, 4.3))
    slots = ["AstralCrownGold", "PierMarble"]
    s.mesh("BannerPoleLeft", pole(), slots, (-4.1, .46, 3.7), (0, 14, 0))
    s.instance("BannerPoleLeft", "BannerPoleRight", (4.1, .46, 3.7), (0, -14, 0))
    s.mesh("RoyalDamaskBannerLeft", banner(), ["RoyalDamaskBanner", "AstralCrownGold"], add((-4.1, 4.05, 3.7), rotate((0, 0, .07), (0, 14, 0))), (0, 14, 0))
    s.instance("RoyalDamaskBannerLeft", "RoyalDamaskBannerRight", add((4.1, 4.05, 3.7), rotate((0, 0, .07), (0, -14, 0))), (0, -14, 0), (-1, 1, 1))

    s.mesh("LagoonRock", kit.rock(1.0, 4, 18, .5, .5), "CragDark", (-7.4, .1, -1.8), (0, 0, 0), (1.7, 1.2, 1.3))
    s.mesh("LagoonCoral", glow_plant(), ["PlantStem", "BudGlow", "TipGlow"], (-7.3, .55, -1.6))
    for k, (x, z, size) in enumerate(((7.6, -1.6, 1.0), (-5.4, -5.2, .7), (5.6, -6.0, .65), (-10.8, -7.5, 1.2), (11.4, -8, 1.3), (-3.0, -8.4, .45), (2.9, -9.2, .4)), 2):
        s.instance("LagoonRock", f"LagoonRock{k}", (x, .06, z), (0, 63 * k, 0), (1.7 * size, 1.1 * size, 1.4 * size))
        s.instance("LagoonCoral", f"LagoonCoral{k}", (x, .5 * size, z + .1), (0, 47 * k, 0), size)

    # The sky.
    s.mesh("RingedPlanet", sphere(27, 48, 24), "PlanetSurface", (-62, 58, -112))
    s.modifier("RingedPlanet", "subdivide", levels=2)
    disc = Mesh()
    for r0, r1, slot in ((34, 38, 1), (38.6, 44, 0), (44.8, 46, 1), (47, 51, 1)):
        disc.grid([[(r * cos(tau * k / 120), 0, r * sin(tau * k / 120)) for k in range(120)] for r in (r0, r1)], True, slot)
    s.mesh("PlanetRings", disc, ["PlanetRing", "PlanetRingDim"], (-62, 58, -112), (20, 0, -24))
    s.instance("RingedPlanet", "Moonlet", (46, 60, -118), (0, 90, 0), .12)
    s.mesh("Stars", star_field(170, 210, .3, 6, .1), ["StarWhite", "CrystalTip", "StarWhite"])
    s.calls.insert(1, ("material_create", dict(name="StarWhite", baseColor=[1, 1, 1, 1], roughness=1.0, metallic=0.0, emissive=[2.2, 2.2, 2.4])))
    sky_haze(s, (.62, .68, .92))
    s.tool("environment_set", preset="bioluminescentTwilight", backgroundColor=[.02, .05, .14], exposureStops=-.55, ambientIntensity=.26,
           hdriRotationDegrees=130.0, hdriBackgroundBlur=.9, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="GasMoonRimKey", kind="directional", position=[-18, 15, 8], target=[0, 6, -13.2], color=[.72, .86, 1], intensity=8.0, castsShadows=True)
    s.tool("object_add_light", name="CitadelNebulaBounce", kind="point", position=[0, 8.6, -13.2], color=[.7, .4, 1], intensity=30.0, castsShadows=False)
    s.tool("object_add_light", name="CitadelUnderglow", kind="point", position=[0, 1.6, -9.5], color=[.25, .6, 1], intensity=40.0, castsShadows=False)
    s.tool("object_add_light", name="PierWarmAccent", kind="area", position=[3.5, 5.2, 10], target=[0, 1.6, 3.6], color=[1, .8, .58], intensity=8.0, areaWidth=2.4, areaHeight=1.8, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="kodak2383", filmGrain=.03, anamorphicGlare=.08, chromaticAberration=.03, vignetteIntensity=.2, bloomIntensity=.35)
    s.tool("configure_atmosphere", fogDensity=.0055, fogColor=[.09, .17, .32], fogHeightFalloff=.05, fogBaseHeight=1.0, fogStartDistance=16.0, fogMaxOpacity=.45)
    s.tool("object_add_camera", name="PandoraCitadelCam", position=[0, 2.7, 12.0], target=[0, 7.0, -13.2], focalLengthMM=25.5, setActive=True)
    s.camera = "PandoraCitadelCam"
