"""A Nasrid courtyard at golden hour: star-tiled terraces round a pool, a domed pavilion with cusped arches,
a red moon bridge, orange trees and an arcade under a tower."""
from scenes.parts_ancient import *


R, Y0, COL = 2.35, .42, 2.15
SIDE = 2 * R * sin(pi / 8)


def pavilion_floor():
    m = Mesh()
    for q, y in ((1.36, 0), (1.22, .14), (1.08, .28)): m.join(lathe([(0, y), (R * q, y), (R * q, y + .11), (R * q - .02, y + .135), (0, y + .135)], 8, 0, smooth=False), rot=(0, 22.5, 0))
    return m


def pavilion_bay():
    """One of eight sides, facing +Z. Slots: 0 marble, 1 gilded bronze, 2 plaster, 3 dark backing."""
    m, side = Mesh(), SIDE
    for off in (-.10, .10): m.join(slim_column(COL, .052, 0, 1, 12), (off * cos(pi / 8) - side / 2, Y0, -off * sin(pi / 8)), (0, 22.5, 0))
    m.join(lobed_panel(side * .80, 1.15, side + .02, 1.25, .16, 7, 2), (0, Y0 + COL, 0))
    m.join(moulding(lobed_line(side * .80, 1.15, 7)[::-1], [(0, .08), (0, .11), (-.05, .11), (-.05, .08)], 1), (0, Y0 + COL, 0))
    m.join(lattice(side - .1, .42, .14, .022, .02, 2), (0, Y0 + COL + 1.32, .07)).join(slab(side, .5, 3), (0, Y0 + COL + 1.26, .03))
    m.join(box(side + .10, .08, .24, .02, 1, 0), (0, Y0 + COL + 1.23, 0)).join(box(side + .16, .12, .34, .03, 1, 1), (0, Y0 + COL + 1.76, 0))
    for i in range(5): m.join(prism([(0, 0), (.42, .13), (.42, .20), (0, .20)], .07, 0), (-side / 2 + (i + .5) * side / 5, Y0 + COL + 1.74, .1), (0, -90, 0))
    return m


def balustrade():
    return lattice(SIDE - .42, .42, .14, .025, .03, 1).join(box(SIDE - .3, .06, .12, .02, 1, 0), (0, .42, 0)).join(box(SIDE - .3, .06, .1, .02, 1, 0), (0, -.06, 0))


def pavilion_roof(r=2.35):
    """Slots: 0 scaled tile, 1 gilded bronze."""
    m = lathe(spline([(r * 1.26, -.10), (r * 1.10, .10), (r * .94, .42), (r * .86, .52)], 3), 48, 0)
    m.join(lathe([(r * 1.18, -.16), (r * 1.28, -.14), (r * 1.28, -.08), (r * 1.24, -.06)], 48, 1)).join(lathe([(0, .5), (r * .90, .5), (r * .92, .56), (r * .90, .64), (r * .80, .66)], 48, 1))
    m.join(onion(r * .72, .72, ribs=16), (0, .64, 0))
    return m.join(finial(1.05, 1), (0, .60 + 1.88 * r * .72 * .72, 0))


def bridge(span=5.8, width=1.7, rise=1.25):
    """An arched footbridge along X. Slots: 0 and 1 boards, 2 lacquer, 3 gold."""
    rng, m = random.Random(4), Mesh()
    def y(x): return rise * (1 - (2 * x / span) ** 2)
    def tilt(x): return atan2(-8 * rise * x / span ** 2, 1) * 180 / pi
    n = 30
    for i in range(n):
        x = -span / 2 + (i + .5) * span / n
        m.join(box(span / n * 1.07 / cos(tilt(x) * pi / 180) - .008, .05, width + rng.uniform(-.01, .01), .008, 1, rng.randrange(2)), (x, y(x) + .02, 0), (0, 0, tilt(x)))
    line = [-span / 2 + span * i / 24 for i in range(25)]
    beam = [(x, y(x) - .30 - .05 * (1 - abs(2 * x / span))) for x in line] + [(x, y(x) + .015) for x in reversed(line)]
    for z in (-1, 1):
        m.join(prism(beam, .11, 2), (0, 0, z * (width / 2 - .10)))
        for lift, h, d in ((.86, .07, .085), (.48, .05, .05), (.20, .05, .05)):
            m.join(prism([(x, y(x) + lift - h / 2) for x in line] + [(x, y(x) + lift + h / 2) for x in reversed(line)], d, 2), (0, 0, z * (width / 2 - .02)))
        for i in range(9):
            x = -span / 2 + .12 + i * (span - .24) / 8
            m.join(cylinder(.052, 1.02, 14, slot=2), (x, y(x) - .04, z * (width / 2 - .02)))
            m.join(lathe([(0, 0), (.066, 0), (.066, .06), (.05, .08), (.05, .10), (.072, .15), (.066, .20), (.03, .25), (0, .28)], 14, 3, crease=40), (x, y(x) + .96, z * (width / 2 - .02)))
            if i < 8:
                for k in range(1, 4):
                    q = x + k * (span - .24) / 32
                    m.join(box(.024, .62, .024, slot=2), (q, y(q) + .22, z * (width / 2 - .02)))
    for s in (-1, 1): m.join(box(.5, .16, width + .3, .03, 1, 3), (s * (span / 2 + .12), -.12, 0), slot=4)
    return m


def arcade_bay(w=2.4):
    """Slots: 0 marble, 1 gold, 2 plaster, 3 tile, 4 dark behind, 5 wood."""
    m = Mesh()
    for x in (-w / 2,):
        for z in (-.09, .09): m.join(slim_column(2.2, .06, 0, 1, 12), (x, 0, z))
    m.join(lobed_panel(w * .82, 1.35, w, 1.5, .24, 9, 2), (0, 2.2, 0)).join(moulding(lobed_line(w * .82, 1.35, 9)[::-1], [(0, .12), (0, .15), (-.06, .15), (-.06, .12)], 1), (0, 2.2, 0))
    m.join(slab(w, .92, 4, .07), (0, 3.7, 0)).join(lattice(w - .14, .74, .185, .03, .03, 2), (0, 3.78, .10)).join(box(w, .09, .30, .02, 1, 0), (0, 3.67, 0)).join(box(w, .9, .1, slot=2), (0, 3.7, -.05))
    m.join(box(w, .10, .32, .02, 1, 0), (0, 4.58, 0)).join(box(w, .2, .22, slot=3), (0, 4.68, 0)).join(box(w, .10, .4, .02, 1, 5), (0, 4.88, 0))
    for i in range(6): m.join(prism([(0, 0), (.62, .10), (.62, .19), (0, .19)], .09, 5), (-w / 2 + (i + .5) * w / 6, 4.96, .1), (0, -90, 0))
    return m


def build(s):
    s.base(drop=["ReflectingPoolWater", "ZelligeTerrace_FG", "ZelligeTerrace_L", "ZelligeTerrace_R", "ZelligePavilionIsland", "CourtyardGardenWall", "AlhambraRoyalGazebo", "GazeboStarburstOrb",
                 "ImperialMoonBridge", "AlhambraArch_Back", "AlhambraArch_Right", "CourtyardLantern_L", "CourtyardLantern_R", "CourtyardCypress_L", "CourtyardCypress_R"],
           change={"AlhambraZelligeTile": dict(baseColor=[.03, .26, .36, 1], surfacePattern="venetianPlaster", patternScale=5.0, iridescence=0.0, roughness=.18),
                   "CourtyardTurquoisePool": dict(baseColor=[.015, .11, .12, 1], surfacePattern="none"),
                   "AlhambraSandstone": dict(baseColor=[.52, .29, .17, 1], surfacePattern="venetianPlaster", patternScale=1.2, roughness=.85),
                   "PavilionCarraraStone": dict(baseColor=[.76, .71, .63, 1], patternScale=1.6, roughness=.3, clearcoat=.3),
                   "PavilionGildedBronze": dict(patternScale=8.0, roughness=.26),
                   "VerdigrisCupolaRoof": dict(baseColor=[.05, .30, .27, 1], metallic=.1, patternScale=3.2, iridescence=0.0),
                   "BridgeWarmTeak": dict(baseColor=[.30, .15, .065, 1], patternScale=2.6),
                   "ImperialVermilionLacquer": dict(baseColor=[.50, .035, .025, 1], roughness=.22, clearcoat=.6),
                   "GiboshiPureGold": dict(roughness=.2),
                   "StarburstLanternCore": dict(emissive=[4.2, 2.1, .55]),
                   "GardenFoliage": dict(baseColor=[.06, .16, .04, 1], doubleSided=True),
                   "AlhambraGoldenSun": dict(position=[-15, 11, 7], target=[1, 1, -4], intensity=5.5, color=[1, .70, .42]),
                   "GazeboLanternPoint": dict(position=[2.2, 2.75, -4.6], intensity=26.0),
                   "LanternPool_L": dict(position=[-4.75, 2.45, -3.0], intensity=9.0), "LanternPool_R": dict(position=[4.95, 2.45, .9], intensity=9.0),
                   "AlhambraHeroCam": dict(position=[.2, 2.3, 8.6], target=[.25, 2.15, -3.6], focalLengthMM=23.0)})
    s.tool("environment_set", ambientIntensity=.30, exposureStops=-.25)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="goldenHour", filmGrain=.03, anamorphicGlare=.12, chromaticAberration=.04, vignetteIntensity=.22)
    s.material("ZelligeGreen", (.04, .27, .15), .18, clearcoat=1.0, surfacePattern="venetianPlaster", patternScale=5.0)
    s.material("ZelligeOchre", (.62, .33, .07), .2, clearcoat=1.0, surfacePattern="venetianPlaster", patternScale=5.0)
    s.material("ZelligeCream", (.70, .64, .52), .22, clearcoat=.8, surfacePattern="venetianPlaster", patternScale=4.0)
    s.material("Grout", (.30, .26, .21), .95)
    s.material("CarvedStucco", (.72, .58, .42), .85, surfacePattern="venetianPlaster", patternScale=2.0)
    s.material("StuccoShade", (.15, .07, .05), .95)
    s.material("RoofClay", (.50, .20, .10), .8); s.material("RoofClayDark", (.36, .13, .07), .85)
    s.material("LeafBright", (.15, .30, .06), .5, doubleSided=True)
    s.material("OrangeFruit", (.90, .33, .03), .45)
    s.material("Terracotta", (.46, .19, .10), .75); s.material("Soil", (.06, .04, .025), .95)
    s.material("Petal", (.72, .08, .16), .55, doubleSided=True)
    s.material("BarkBrown", (.20, .13, .08), .9)
    tiles = ["AlhambraZelligeTile", "ZelligeGreen", "ZelligeOchre", "ZelligeCream"]
    marble, bronze = "PavilionCarraraStone", "PavilionGildedBronze"
    top = .14

    s.mesh("ReflectingPoolWater", water(26, 18, .004, .9, 34), "CourtyardTurquoisePool", (0, -.10, -3))
    s.mesh("ZelligeTerrace_FG", star_tiles(), tiles, (0, -9, 0))
    n = 0
    def terrace(name, x0, x1, z0, z1, kerbs):
        nonlocal n
        s.mesh(f"{name}_Bed", box(x1 - x0, .8, z1 - z0), "Grout", ((x0 + x1) / 2, top - .806, (z0 + z1) / 2))
        for i in range(round((x1 - x0) / 1.8)):
            for j in range(round((z1 - z0) / 1.8)):
                n += 1
                at = (x0 + .9 + i * 1.8, top, z0 + .9 + j * 1.8)
                if n == 1: s.place("ZelligeTerrace_FG", at)
                else: s.instance("ZelligeTerrace_FG", f"ZelligePatch_{n}", at, (0, 90 * (n * 7 % 4), 0))
        edge = Mesh()
        for ax, az, bx, bz in kerbs:
            size = hypot(bx - ax, bz - az)
            count = max(1, round(size / 1.2))
            for i in range(count):
                t = (i + .5) / count
                edge.join(box(size / count - .012, .30, .34, .03, 2), (lerp(ax, bx, t), top - .25, lerp(az, bz, t)), (0, 90 if ax == bx else 0, 0))
        s.mesh(f"{name}_Kerb", edge, marble)
    terrace("ZelligeTerrace_L", -9.4, -4.0, -8.6, 4.0, [(-3.88, -8.7, -3.88, 3.9)])
    terrace("ZelligeTerrace_R", 5.6, 9.2, -8.6, 4.0, [(5.48, -8.7, 5.48, 3.9)])
    terrace("ZelligeTerrace_Front", -9.0, 9.0, 4.0, 7.6, [(-9.0, 3.88, 9.0, 3.88)])
    terrace("ZelligePavilionIsland", -.95, 4.45, -7.8, -.6, [(-1.07, -7.95, -1.07, -.45), (4.57, -7.95, 4.57, -.45), (-1.2, -.48, 4.7, -.48)])
    terrace("ZelligeTerrace_Back", -10.8, 10.8, -12.2, -8.6, [(-3.7, -8.48, 5.3, -8.48)])

    s.mesh("AlhambraRoyalGazebo", pavilion_floor(), marble, (1.75, top, -4.4))
    for i, (p, a) in enumerate(around(8, R * cos(pi / 8))):
        at = (1.75 + p[0], top, -4.4 + p[2])
        s.mesh("GazeboBay_0", pavilion_bay(), [marble, bronze, "CarvedStucco", "StuccoShade"], at, (0, a, 0)) if i == 0 else s.instance("GazeboBay_0", f"GazeboBay_{i}", at, (0, a, 0))
        at = (at[0], top + Y0 + .1, at[2])
        if i == 1: s.mesh("GazeboRail_1", balustrade(), [marble, bronze], at, (0, a, 0))
        elif i not in (0, 7): s.instance("GazeboRail_1", f"GazeboRail_{i}", at, (0, a, 0))
    s.mesh("AlhambraRoyalGazebo_Roof", pavilion_roof(), ["VerdigrisCupolaRoof", bronze], (1.75, top + 4.62, -4.4))
    s.place("GazeboLanternPoint", (1.75, 2.75, -4.4))
    s.mesh("GazeboStarburstOrb", moorish_lantern(.85), ["WroughtIronLantern", "StarburstLanternCore"], (1.75, 3.35, -4.4))
    s.mesh("GazeboLanternChain", tube([(0, 0, 0), (0, 1.6, 0)], .012, 6), "WroughtIronLantern", (1.75, 3.33, -4.4))
    s.mesh("ImperialMoonBridge", bridge(4.6, 1.6, 1.0), ["BridgeWarmTeak", "RoofClayDark", "ImperialVermilionLacquer", "GiboshiPureGold", marble], (-2.45, top + .06, -1.6), (0, 6, 0))

    parts = [marble, bronze, "CarvedStucco", tiles[0], "StuccoShade", "BridgeWarmTeak"]
    s.mesh("AlhambraArch_Back", arcade_bay(), parts, (-8.4, top, -9.6))
    roof = tiled_roof(2.4, 1.9, 6, 12)
    s.mesh("ArcadeRoof_1", roof, ["RoofClay", "RoofClayDark"], (-8.4, top + 5.95, -10.75), (24, 0, 0))
    for i in range(1, 8):
        s.instance("AlhambraArch_Back", f"AlhambraArch_{i}", (-8.4 + 2.4 * i, top, -9.6)); s.instance("ArcadeRoof_1", f"ArcadeRoof_{i + 1}", (-8.4 + 2.4 * i, top + 5.95, -10.75), (24, 0, 0))
    for sx, name in ((1, "AlhambraArch_Right"), (-1, "AlhambraArch_Left")):
        for i in range(5):
            at = (sx * 9.5, top, -8.3 + 2.4 * i)
            s.instance("AlhambraArch_Back", name if not i else f"{name}_{i}", at, (0, -90 * sx, 0))
    wall = Mesh().join(box(22, 4.95, .3, slot=0), (0, 0, 0)).join(box(22, 1.25, .04, slot=1), (0, 0, .17)).join(box(22, .10, .1, .02, 1, 2), (0, 1.25, .17))
    s.mesh("CourtyardGardenWall", wall, ["AlhambraSandstone", tiles[0], marble], (0, top, -12.2))
    s.mesh("WallTiles_1", star_tiles(3, .36, 5), tiles, (-8.4, top + .62, -11.98), (90, 0, 0), (1, 1, 1))
    for i in range(1, 16): s.instance("WallTiles_1", f"WallTiles_{i + 1}", (-8.4 + i * 1.12, top + .62, -11.98), (90, 0, 0))
    for sx, side in ((1, "R"), (-1, "L")):
        s.instance("CourtyardGardenWall", f"CourtyardGardenWall_{side}", (sx * 12.1, top, -1.2), (0, -90 * sx, 0))
        for i in range(12): s.instance("WallTiles_1", f"SideTiles_{side}{i + 1}", (sx * 11.88, top + .62, -9.2 + i * 1.12), (90, 0, 90 * sx))
    door = Mesh().join(lobed_panel(1.15, 2.5, 1.9, 3.1, .12, 7, 0)).join(moulding(lobed_line(1.15, 2.5, 7)[::-1], [(0, .06), (0, .10), (-.07, .10), (-.07, .06)], 1)).join(slab(1.3, 2.6, 2, -.04)).join(frame_trim(1.9, 3.1, .08, .06, 1), (0, 0, .06))
    for i in range(6): door.join(box(.17, 2.5, .03, .008, 1, 3), (-.475 + i * .19, 0, -.02))
    s.mesh("ArcadeDoor_1", door, ["CarvedStucco", bronze, "StuccoShade", "BridgeWarmTeak"], (-3.6, top, -11.95))
    for i, x in enumerate((-8.4, 1.2, 6.0)): s.instance("ArcadeDoor_1", f"ArcadeDoor_{i + 2}", (x, top, -11.95))
    s.instance("GazeboStarburstOrb", "ArcadeLantern_1", (-3.6, 3.6, -10.8), scale=.8); s.instance("GazeboStarburstOrb", "ArcadeLantern_2", (6.0, 3.6, -10.8), scale=.8); s.instance("GazeboStarburstOrb", "ArcadeLantern_3", (-8.4, 3.6, -10.8), scale=.8)
    for i, x in enumerate((-3.6, 6.0, -8.4)):
        s.instance("GazeboLanternChain", f"ArcadeChain_{i}", (x, 3.58, -10.8))
        s.tool("object_add_light", name=f"ArcadeGlow_{i}", kind="point", position=[x, 2.9, -10.4], color=[1, .66, .30], intensity=8.0, range=7.0, castsShadows=False)

    tower = Mesh().join(block_wall(6.4, 6.0, .5, .5, 1.0, seed=3), (0, 3.5, 2.7))
    tower.join(block_wall(6.4, 6.0, .5, .5, 1.0, seed=6), (2.7, 3.5, 0), (0, 90, 0)).join(box(6.2, 9.5, 5.9, slot=0))
    for sx in (-1, 1):
        for i in range(5):
            tower.join(box(.72, .85, .5, .05, 1, i % 3), (-2.84 + i * 1.42, 9.5, 2.95)).join(prism([(-.36, 0), (.36, 0), (0, .4)], .5, i % 3), (-2.84 + i * 1.42, 10.35, 2.95)) if sx > 0 else None
            tower.join(box(.5, .85, .72, .05, 1, i % 3), (sx * 2.95, 9.5, -2.84 + i * 1.42))
    for x in (-1.5, 0, 1.5): tower.join(lobed_panel(.7, 1.5, 1.1, 1.9, .16, 5, 3), (x, 6.2, 3.24)).join(slab(.8, 1.6, 4), (x, 6.2, 3.22)).join(slim_column(.8, .04, 3, sides=8), (x, 6.2, 3.27))
    s.mesh("ComaresTower", tower, ["AlhambraSandstone", "CarvedStucco", "Terracotta", marble, "StuccoShade"], (-7.0, 0, -18))

    lamp = lathe(spline([(.2, 0), (.19, .06), (.09, .14), (.05, .3), (.035, .8), (.035, 2.1)], 3) + [(.06, 2.13), (.06, 2.2), (0, 2.22)], 16, 0, crease=60)
    lamp.join(tube([(0, 2.15, 0), (0, 2.75, 0), (.06, 2.95, 0), (.2, 3.02, 0), (.33, 2.95, 0), (.35, 2.86, 0)], .02, 8)).join(tube([(0, 2.45, 0), (.12, 2.55, 0), (.2, 2.72, 0), (.13, 2.85, 0), (.06, 2.76, 0)], .012, 6)).join(moorish_lantern(.62, 0, 1), (.35, 2.86, 0))
    s.mesh("CourtyardLantern_L", lamp, ["WroughtIronLantern", "StarburstLanternCore"], (-5.1, top, -3.0)); s.instance("CourtyardLantern_L", "CourtyardLantern_R", (6.0, top, 1.1), (0, 180, 0))

    s.mesh("CourtyardCypress_R", citrus(3.1), ["BarkBrown", "LeafBright", "GardenFoliage", "OrangeFruit"], (7.2, top, -1.2))
    for i, (name, x, z, k) in enumerate((("CourtyardCypress_L", -6.9, -4.6, 1.05), ("OrangeTree_3", -7.3, .2, .95), ("OrangeTree_4", 7.4, -5.4, 1.05))): s.instance("CourtyardCypress_R", name, (x, top, z), (0, 100 * i + 40, 0), k)
    basin = Mesh().join(torus(.62, .09, 40, 10, 0), (0, .06, 0), scale=(1, .9, 1)).join(lathe([(.58, .05), (0, .06)], 32, 1))
    s.mesh("TreeRing_1", basin, [marble, "Soil"], (7.2, top, -1.2))
    for i, (x, z) in enumerate(((-6.9, -4.6), (-7.3, .2), (7.4, -5.4))): s.instance("TreeRing_1", f"TreeRing_{i + 2}", (x, top, z))
    s.mesh("GardenCypress_1", cypress(7.5, .8, 5, 2100, .5), ["BarkBrown", "LeafBright", "GardenFoliage"], (4.6, 0, -15.5))
    for i, (x, z, k) in enumerate(((6.6, -16.5, 1.15), (9.2, -15.2, .95), (.6, -16.8, 1.05), (-2.2, -15.8, .9), (-12.4, -15, 1.1), (12, -17, 1.2))): s.instance("GardenCypress_1", f"GardenCypress_{i + 2}", (x, 0, z), (0, 70 * i, 0), k)
    s.mesh("FlowerPot_1", pot(.5), ["Terracotta", "Soil"], (-4.45, top, 4.5)); s.mesh("PotFlowers_1", bush(.32, 7, 460, .085, .8, 2), ["BarkBrown", "GardenFoliage", "Petal"], (-4.45, top + .44, 4.5))
    for i, (x, z, k) in enumerate(((-4.95, 4.95, .8), (5.1, 4.6, 1), (5.6, 4.9, .75), (-4.4, -7.9, 1), (5.95, -7.9, 1), (-.55, -1.0, .8), (4.05, -1.0, .8))): s.instance("FlowerPot_1", f"FlowerPot_{i + 2}", (x, top, z), (0, 50 * i, 0), k); s.instance("PotFlowers_1", f"PotFlowers_{i + 2}", (x, top + .44 * k, z), (0, 50 * i, 0), k)
    rng, petals = random.Random(9), Mesh()
    for _ in range(150):
        x, z = rng.choice(((rng.uniform(-3.4, 5.2), rng.uniform(.2, 3.5)), (rng.uniform(-3.6, -1.4), rng.uniform(-6, 0))))
        a, q = rng.uniform(0, tau), rng.uniform(.018, .034)
        petals.face([petals.point((x + q * k * cos(a + b), -.085 + .006 * (b % 2), z - q * k * sin(a + b))) for b, k in ((0, 1.3), (1.57, .8), (3.14, 1), (4.71, .8))], 0, True)
    s.mesh("FloatingPetals", petals, "Petal")
