"""A three-storey pagoda on a stone island in a pond, with a torii, a red bridge and autumn maples at sunset."""
from kit import *
from scenes.parts_japan import *


def ground(x, z):
    """The island and the banks, in world coordinates."""
    island = 1 - hypot((x + .5) / 7.6, (z + 6.2) / 6.6)
    left = 1 - hypot((x + 9.5) / 5.2, (z - 2.5) / 6.5)
    right = 1 - hypot((x - 10.5) / 5.0, (z + 5.5) / 5.5)
    h = max(-.9, 1.5 * min(.42, max(island, left, right)))
    return h + .10 * fbm(x * .7, z * .7) * smoothstep(-.3, .3, h)


def build(s):
    s.spp = 700
    s.base(drop=["object_add_primitive", "object_add_rounded_box", "object_add_pagoda_roof", "object_add_torii_gate", "object_add_arched_bridge",
                 "object_add_procedural_tree", "object_add_lantern_post", "object_add_cliff_island", "ShojiSanctuaryWarmth", "ToriiRimGlow", "KyotoSunsetSun",
                 "configure_atmosphere", "environment_set"],
           change={"KyotoSlateTile": dict(surfacePattern="none", baseColor=[.075, .085, .1, 1], roughness=.42, clearcoat=.2),
                   "TempleCedarWood": dict(patternScale=5, baseColor=[.13, .065, .032, 1]),
                   "VermilionLacquer": dict(baseColor=[.6, .045, .016, 1], roughness=.6, clearcoat=0.0, metallic=0.0),
                   "TempleGranite": dict(surfacePattern="terrazzo", patternScale=45, baseColor=[.36, .34, .31, 1]),
                   "WarmShojiGlow": dict(emissive=[1.25, .62, .17], baseColor=[.8, .6, .35, 1], roughness=.7),
                   "MapleBark": dict(patternScale=9), "CrimsonMaple": dict(doubleSided=True, baseColor=[.62, .045, .02, 1]),
                   "AmberMaple": dict(doubleSided=True, baseColor=[.85, .3, .03, 1]),
                   "MirrorPondWater": dict(baseColor=[.012, .03, .035, 1])})
    s.material("SlateTileWorn", (.13, .135, .14), .55)
    s.material("PaperDim", (.7, .5, .3), .7, emissive=[.8, .36, .09])
    s.material("Plaster", (.72, .66, .56), .85)
    s.material("Granite2", (.27, .26, .25), .8, surfacePattern="terrazzo", patternScale=40)
    s.material("Joint", (.12, .12, .1), .95)
    s.material("Moss", (.085, .115, .028), .95)
    s.material("MossDark", (.075, .095, .026), .95)
    s.material("Shore", (.1, .085, .06), .95)
    s.material("GrassA", (.12, .17, .035), .7, doubleSided=True)
    s.material("GrassB", (.2, .2, .05), .7, doubleSided=True)
    s.material("PineNeedle", (.045, .09, .04), .7, doubleSided=True)
    s.material("DeckWood", (.33, .17, .09), .6, surfacePattern="woodGrain", patternScale=6)
    s.material("Straw", (.6, .45, .22), .9)
    s.material("Paper", (.85, .82, .76), .8, doubleSided=True)
    s.material("CrimsonDeep", (.36, .02, .015), .6, doubleSided=True)
    s.material("AmberGold", (.9, .48, .05), .55, doubleSided=True)

    # Water, banks and hills.
    s.mesh("TempleMirrorPond", pond(130, 14, -70, nx=30, nz=44), "MirrorPondWater")
    s.modifier("TempleMirrorPond", "subdivide", levels=1)
    def floor(x, y, z, steep):
        if y < .10: return 1
        n = fbm(x * 1.1, z * 1.1, 4, 4, 9)
        return 2 if n < -.02 else 0
    land = heightfield(34, 26, lambda x, z: ground(x, z - 3), 50, 38, floor)
    s.mesh("TempleIsland", land, ["Moss", "Shore", "MossDark"], (0, 0, -3))
    s.modifier("TempleIsland", "subdivide", levels=1)
    hills = mountain(90, 34, 13, 5, 32, .3, 9)
    s.mesh("ArashiyamaPeak_L", hills, ["MistyMountainRock"] * 3, (-22, -1.2, -52))
    s.modifier("ArashiyamaPeak_L", "subdivide", levels=1)
    s.instance("ArashiyamaPeak_L", "ArashiyamaPeak_R", (30, -1.5, -58), (0, 160, 0), (1, .9, 1))

    # Stone terrace with steps.
    base = .62
    wall = stone_wall(9.0, .72, .5, .24, .62, .012, .02, 2)
    s.mesh("TempleGraniteBase", wall, ["TempleGranite", "Granite2", "Joint"], (-.5, base - .3, -1.55))
    for i, (x, z, r) in enumerate(((3.75, -5.8, 90), (-.5, -10.05, 180), (-4.75, -5.8, 270))):
        s.instance("TempleGraniteBase", f"TempleGraniteBase_{i+2}", (x, base - .3, z), (0, r, 0))
    s.mesh("TempleTerrace", paving(9.1, 9.1, .95, .02, .1, 3, 0), ["TempleGranite", "Granite2", "TempleGranite"], (-.5, base + .5, -5.8))
    s.modifier("TempleTerrace", "bevel", width=.014, segments=2)
    s.mesh("TempleStep", box(2.4, .2, .42, .025, 2), "TempleGranite", (-.5, base + .2, -1.1))
    for i in range(1, 4): s.instance("TempleStep", f"TempleStep_{i+1}", (-.5, base + .2 - .2 * i, -1.1 + .36 * i))
    s.mesh("TempleVerandaDeck", planks(6.0, 6.0, 26, .3, .01), ["DeckWood", "TempleCedarWood"], (-.5, base + .78, -5.8))

    mats = dict(lacquer="VermilionLacquer", wood="TempleCedarWood", plaster="Plaster", paper="WarmShojiGlow", dim="PaperDim",
                gold="GildedFinialGold", tile="KyotoSlateTile", tile2="SlateTileWorn", ridge="KyotoSlateTile")
    place_pagoda(s, "Pagoda", mats, (-.5, base + .78, -5.8))

    gate, plaque = torii(3.5, 4.5)
    s.mesh("LakeShintoTorii", half(gate), ["VermilionLacquer", "ObsidianCap", "TempleGranite", "GildedFinialGold"], (4.6, .0, 1.2), (0, -24, 0))
    mirrored(s, "LakeShintoTorii", "x")
    s.mesh("ToriiPlaqueAndRope", plaque, ["ObsidianCap", "GildedFinialGold", "Straw", "Paper"], (4.6, .0, 1.2), (0, -24, 0))
    s.mesh("TemplePondBridge", half(half(arched_bridge(6.4, 1.6, .95)), 2), ["VermilionLacquer", "DeckWood", "GildedFinialGold", "ObsidianCap"], (-4.0, .42, .6), (0, 50, 0))
    mirrored(s, "TemplePondBridge", "x", "z")

    # Lanterns, trees, stones and fallen leaves.
    s.mesh("ShrineLamp_L", stone_lantern(1.9), ["Granite2", "WarmShojiGlow", "Moss"], (-2.6, .56, -.75), (0, 12, 0))
    s.instance("ShrineLamp_L", "ShrineLamp_R", (1.6, .56, -.75), (0, 40, 0))
    grove(s, "AutumnMaple_L", "MapleBark", ["CrimsonMaple", "CrimsonDeep"], (-6.4, .45, -4.6), 5.0, 4, 2500, .105, 5, spread=.46)
    amber = ["AmberMaple", "AmberGold"]
    for name, x, y, z, r, k, tones in (("AutumnMaple_R", 5.4, .4, -7.4, 80, 1.0, amber), ("AutumnMaple_FG", -8.4, .4, 2.4, 200, 1.0, amber), ("AutumnMaple_Back", -5.8, .4, -10.4, 300, 1.25, None),
                                    ("AutumnMaple_Far", 9.4, .4, -6.4, 30, 1.15, None), ("AutumnMaple_Far2", 12.4, .4, -4, 140, 1.0, amber), ("AutumnMaple_Far3", -11.6, .3, -9, 100, 1.2, amber)):
        grove_copy(s, "AutumnMaple_L", name, (x, y, z), r, k, tones)
    s.mesh("Pine", pine(7, 2, 20, .2, 2), ["MapleBark", "PineNeedle"], (3.6, .3, -11.5))
    ring(s, "Pine", 4, 31)
    for i, (x, z, k) in enumerate(((-9.5, -12, 1.1), (8.0, -11.5, 1.1), (-13.5, -3, 1.2), (13.5, -9, 1.2))): s.instance("Pine", f"Pine_{i+2}", (x, .2, z), (0, 70 * i, 0), k)
    s.mesh("ShoreRock", rock(.55, 3, 16), "Granite2", (3.4, .2, -.6))
    rocks = [(-3.4, -.4, .8), (4.9, -1.9, 1.3), (-6.9, .4, 1.1), (6.2, -3.6, .9), (-6.4, 3.8, 1.4), (-7.3, 5.6, .8), (2.7, -.2, .5), (-5.2, -.9, .6), (7.4, -4.6, 1.5), (5.7, -2.8, .6)]
    for i, (x, z, k) in enumerate(rocks): s.instance("ShoreRock", f"ShoreRock_{i+2}", (x, .1, z), (0, 53 * i, 8 * (i % 3)), (k, k * .8, k))
    rng, clumps = random.Random(5), []
    while len(clumps) < 170:
        x, z = rng.uniform(-10, 10), rng.uniform(-9, 6)
        if ground(x, z) > .1 and (abs(x + .5) > 5 or z > .1): clumps.append((x, ground(x, z) - .02, z, rng.uniform(.7, 1.3)))
    tufts(s, "IslandGrass", ["GrassA", "GrassB"], clumps)
    s.mesh("Bush", bush(.55, 2, 260, .1), ["MapleBark", "PineNeedle", "GrassA"], (-5.6, .45, -2.2))
    ring(s, "Bush", 4)
    for i, (x, z, k) in enumerate(((4.6, -3.6, 1.1), (5.3, -4.8, .8), (-6.0, -3.2, .8), (-7.7, 1.4, 1.1), (4.5, -8, 1.2))): s.instance("Bush", f"Bush_{i+2}", (x, ground(x, z), z), (0, 77 * i, 0), k)
    rng, fallen = random.Random(7), []
    while len(fallen) < 230:
        x, z = rng.uniform(-8, 7), rng.uniform(-6, 7)
        if abs(x + .5) < 4.4 and z < -1.4: y = base + .52
        elif z < -.0 and abs(x + .5) < 1.4: continue
        else: y = max(.012, ground(x, z) + .02)
        if y < .05 and noise(x * .5, z * .5, 0, 3) < .1: continue
        fallen.append((x, y, z))
    s.mesh("FallenLeaves", litter(fallen, MAPLE, .1, 3, 2, 8), ["CrimsonMaple", "AmberMaple", "AmberGold"])
    s.mesh("Iris", reeds(40, .35, .8), ["GrassA", "GrassB"], (3.2, 0, .1))
    for i, (x, z) in enumerate(((-3.0, .2), (-6.3, 5.2), (5.6, -1.2), (6.4, -2.4), (-6.1, 4.3))): s.instance("Iris", f"Iris_{i+2}", (x, 0, z), (0, 80 * i, 0), .8 + .1 * (i % 3))

    s.tool("environment_set", preset="sunset", backgroundColor=[.16, .1, .14], exposureStops=-.35, ambientIntensity=.42, hdriRotationDegrees=235.0, hdriBackgroundBlur=.1, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="KyotoSunsetSun", kind="directional", position=[-19, 9, 9], target=[0, 3, -5], color=[1, .72, .42], intensity=4.6, castsShadows=True)
    s.tool("object_add_light", name="ShojiSanctuaryWarmth", kind="point", position=[-.5, 2.6, -2.2], color=[1, .66, .28], intensity=9, range=9, castsShadows=False)
    s.tool("configure_atmosphere", fogDensity=.016, fogColor=[.5, .3, .25], fogHeightFalloff=.12, fogBaseHeight=.4, fogStartDistance=16, fogMaxOpacity=.7)
    s.tool("object_delete", object="KyotoHeroCam")
    s.tool("object_add_camera", name="KyotoHeroCam", position=[2.6, 2.5, 14.6], target=[.2, 4.35, -4.6], focalLengthMM=28.0, setActive=True)
