"""A gold-capped pyramid of cut blocks at sunset, seen down a temple pool between obelisks,
painted lotus columns, burning braziers and date palms."""
from scenes.parts_ancient import *


def build(s):
    s.base(drop=["SaharaDesertFloor", "NileReflectingPool", "PoolCurb_L", "PoolCurb_R", "GreatGoldenPyramid", "CompanionPyramid_L", "WestTempleObelisk",
                 "EastTempleObelisk", "TempleCol_FL", "TempleCol_FR", "OasisTorch_L", "OasisTorch_R", "OasisTree_L", "OasisTree_R"],
           change={"NileOasisWater": dict(baseColor=[.012, .05, .06, 1], surfacePattern="none"),
                   "SaharaGoldSand": dict(baseColor=[.56, .36, .17, 1], surfacePattern="desertSandRipples", patternScale=1.1),
                   "GizaLimestone": dict(baseColor=[.62, .46, .27, 1], roughness=.85, surfacePattern="venetianPlaster", patternScale=1.3),
                   "AswanRoseGranite": dict(baseColor=[.34, .17, .12, 1], surfacePattern="terrazzo", patternScale=14.0, roughness=.36),
                   "Hammered24kElectrum": dict(baseColor=[1.0, .70, .26, 1], patternScale=5.0, roughness=.42),
                   "OasisPalmBark": dict(surfacePattern="none"),
                   "OasisDatePalmGreen": dict(baseColor=[.10, .20, .05, 1], doubleSided=True),
                   "TempleBrazierFire": dict(emissive=[7.0, 2.6, .45]),
                   "SaharaSunsetKey": dict(position=[-24, 12, 6], intensity=5.5, color=[1, .62, .28]),
                   "TorchWarmGlow_L": dict(position=[-4.55, 2.6, 2.6], intensity=16.0),
                   "TorchWarmGlow_R": dict(position=[4.55, 2.6, 2.6], intensity=16.0),
                   "OasisHeroCam": dict(position=[1.5, 2.2, 13.8], target=[-.1, 5.0, -16])})
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", anamorphicGlare=.22, chromaticAberration=.06, vignetteIntensity=.22)
    s.tool("configure_atmosphere", fogDensity=.007, fogColor=[.58, .34, .22], fogHeightFalloff=.08, fogBaseHeight=1.0, fogStartDistance=18.0, fogMaxOpacity=.55)
    s.material("LimestonePale", (.70, .55, .35), .82, surfacePattern="venetianPlaster", patternScale=1.1)
    s.material("LimestoneDark", (.48, .34, .20), .9, surfacePattern="venetianPlaster", patternScale=1.6)
    s.material("PaintBlue", (.05, .17, .32), .65)
    s.material("PaintRed", (.42, .09, .05), .65)
    s.material("Coal", (.03, .025, .022), .95)
    s.material("PalmLight", (.20, .29, .07), .5, doubleSided=True)
    s.material("Terracotta", (.45, .19, .10), .75)
    s.material("LotusPink", (.86, .42, .52), .5, doubleSided=True)
    s.material("DoorGlow", (1, .6, .25), .5, emissive=[2.2, .8, .18])
    stone = ["GizaLimestone", "LimestonePale", "LimestoneDark"]
    gold = "Hammered24kElectrum"

    def dunes(x, z):
        far = smoothstep(9, 40, hypot(x, (z + 6) * .55))
        rise = 3.4 * (ridged(x * .018 + 3, z * .03, 0, 4, 5) - .25) * far
        flat = smoothstep(7.2, 11, abs(x)) if z > -15 else smoothstep(12, 18, abs(x))
        return -.06 + rise + flat * (.35 * noise(x * .22, z * .2, 0, 3) + .18) * .8 - .10 * (1 - flat)
    s.mesh("SaharaDesertFloor", heightfield(190, 150, dunes, 64, 56), "SaharaGoldSand", (0, 0, -40))
    s.modifier("SaharaDesertFloor", "subdivide", levels=1)

    side = pyramid_side(22, 14.6, 23, .95, 3, 4)
    s.mesh("GreatGoldenPyramid", side, stone, (0, -.05, -26))
    for i in (1, 2, 3): s.instance("GreatGoldenPyramid", f"GreatPyramidSide_{i}", (0, -.05, -26), (0, 90 * i, 0))
    cap = lathe([(1.75, 0), (1.75, .06), (0, 2.45)], 4, 0, smooth=False)
    s.mesh("GreatPyramidCapstone", cap, gold, (0, 13.0, -26), (0, 45, 0))
    for n, (name, x, z, k) in enumerate((("CompanionPyramid_L", -25, -42, .72), ("CompanionPyramid_R", 27, -50, .62))):
        for i in range(4): s.instance("GreatGoldenPyramid", name if not i else f"{name}_{i}", (x, -.1, z), (0, 90 * i, 0), k)
        s.instance("GreatPyramidCapstone", f"{name}_Capstone", (x, 13.05 * k - .1, z), (0, 45, 0), k)

    paint = ["PaintBlue", "PaintRed"]
    s.mesh("TemplePylon_L", pylon(3.0, 3.9, 1.7, 9, .8, 3), stone + paint, (-2.65, 0, -13.2))
    s.instance("TemplePylon_L", "TemplePylon_R", (2.65, 0, -13.2), (0, 180, 0))
    gate = Mesh()
    for x in (-1, 1):
        gate.join(box(.5, 2.7, 1.0, .03, 1), (x * .95, 0, 0)).join(glyph_column(2.5, .26, 8 + x, 3), (x * .95, .12, .5))
    gate.join(box(2.5, .5, 1.05, .03, 1), (0, 2.7, 0)).join(cavetto(2.5, .55, 1.0, 0, (1, 2)), (0, 3.2, 0))
    wing = Mesh()
    for x in (-1, 1): wing.join(prism([(0, 0), (.95, .12), (1.0, .26), (.6, .24), (0, .16)] if x > 0 else [(0, .16), (-.6, .24), (-1.0, .26), (-.95, .12), (0, 0)], .03, 3))
    gate.join(wing, (0, 2.84, .54)).join(sphere(.13, 16, 8, 3), (0, 2.95, .55)).join(slab(1.6, 2.7, 4), (0, 0, -.45))
    for x in (-1, 1):
        gate.join(box(.62, 2.62, .08, .015, 1, 2), (x * .345, .02, -.34))
        for y in (.18, .95, 1.72, 2.4): gate.join(box(.62, .09, .05, slot=3), (x * .345, y, -.28))
        for y in (.32, 1.09, 1.84): gate.join(box(.40, .52, .04, .01, 1, 1), (x * .345, y, -.29)).join(sphere(.05, 12, 6, 3), (x * .345, y + .26, -.26))
    s.mesh("TempleGate", gate, [stone[1], *paint, gold, "DoorGlow"], (0, 0, -13.1))
    relief = Mesh()
    for r in range(3):
        for c in range(6): relief.join(glyph(r * 5 + c * 7 + 1, .34, .02), (-.95 + c * .38, .55 + r * .62, .03 - r * .035), (-3, 0, 0))
    s.mesh("PylonSigns_L", relief, stone[2], (-2.65, .1, -12.38)); s.instance("PylonSigns_L", "PylonSigns_R", (2.65, .1, -12.38))
    s.mesh("GateSteps", stairs(2.6, 3, .13, .3, 1), stone, (0, -.1, -11.1))

    s.mesh("WestTempleObelisk", obelisk(8.2, 1.0, 0, 1, 4), ["AswanRoseGranite", gold], (-5.0, -.05, -7.2))
    s.instance("WestTempleObelisk", "EastTempleObelisk", (5.0, -.05, -7.2), (0, 90, 0))
    s.mesh("TempleCol_FL", lotus_column(4.7, .43), [stone[1], "PaintBlue", "PaintRed", gold], (-6.5, 0, 3.4))
    for i, (x, z) in enumerate(((6.5, 3.4), (-6.5, .3), (6.5, .3), (-6.5, -2.8), (6.5, -2.8))):
        s.instance("TempleCol_FL", "TempleCol_FR" if i == 0 else f"TempleCol_{i}", (x, 0, z), (0, 45 * i, 0))
    beam = Mesh().join(box(.95, .55, 7.7, .03, 1))
    beam.join(cavetto(7.7, .5, .9, 0, (1, 2)), (0, .55, 0), (0, 90, 0))
    for i in range(16): beam.join(glyph(i * 5 + 2, .33, .014, 3), (.476, .11, 3.5 - i * .46), (0, 90, 0))
    s.mesh("Architrave_L", beam, [stone[0], *paint, gold], (-6.5, 4.7, .3)); s.instance("Architrave_L", "Architrave_R", (6.5, 4.7, .3), (0, 180, 0))
    s.mesh("ColonnadeFloor_L", paved(3.4, 12.8, .85, 2), stone, (-6.45, .02, 1.8)); s.instance("ColonnadeFloor_L", "ColonnadeFloor_R", (6.45, .02, 1.8), (0, 180, 0))
    s.mesh("Forecourt", paved(13, 2.9, .85, 6), stone, (0, .01, -10.5))

    curb, rng, z = Mesh(), random.Random(3), -8.7
    while z < 11.5:
        w = rng.uniform(.8, 1.3)
        curb.join(box(.62, .34, w - .02, .035, 2, rng.randrange(3)), (rng.uniform(-.012, .012), -.06, z + w / 2), (0, rng.uniform(-.5, .5), 0))
        curb.join(box(.05, .7, w), (.27, -.66, z + w / 2))
        z += w
    s.mesh("PoolCurb_L", curb, stone, (-4.35, 0, 0)); s.instance("PoolCurb_L", "PoolCurb_R", (4.35, 0, 1.7), (0, 180, 0), (1, 1, 1))
    s.mesh("PoolCurb_End", stone_wall(8.6, .34, .6, .34, 1.0, seed=4), stone + ["Coal"], (0, -.06, -8.75))
    s.mesh("NileReflectingPool", water(8.6, 24, .006, 1.5, 34), "NileOasisWater", (0, .05, 3))

    s.mesh("OasisTorch_L", brazier(1.7, .34), ["DarkBronzeBrazier", "Coal", "TempleBrazierFire"], (-4.62, .27, 2.6))
    s.instance("OasisTorch_L", "OasisTorch_R", (4.62, .27, 2.6), (0, 140, 0))
    s.instance("OasisTorch_L", "GateTorch_L", (-1.75, 0, -11.6), (0, 60, 0), .8); s.instance("OasisTorch_L", "GateTorch_R", (1.75, 0, -11.6), (0, 200, 0), .8)

    s.mesh("OasisTree_L", palm(6.4, 3, 20, 2.5, .10), ["OasisPalmBark", "OasisDatePalmGreen"], (-9.3, 0, -3.5))
    s.mesh("PalmYoung", palm(4.6, 8, 17, 2.2, .16), ["OasisPalmBark", "PalmLight"], (10.4, 0, 2.2), (0, 200, 0))
    for i, (name, src, x, z, turn, k) in enumerate((("OasisTree_R", 0, 9.6, -4.4, 170, .95), ("Palm_1", 1, -10.6, 1.6, 20, 1), ("Palm_2", 0, -12.2, -7.5, 220, 1.1), ("Palm_3", 0, 12.8, -8.5, 80, 1.15),
                                                   ("Palm_4", 1, 8.6, -9.0, 300, .9), ("Palm_5", 1, -8.8, -9.4, 120, 1), ("Palm_6", 0, -17, -17, 60, 1), ("Palm_7", 0, 18.5, -18, 10, 1.1), ("Palm_8", 1, 16, -14, 10, 1.1), ("Palm_9", 1, -14.5, -13, 200, 1.1))):
        s.instance("PalmYoung" if src else "OasisTree_L", name, (x, 0, z), (0, turn, 0), k)
    s.mesh("Papyrus_1", reeds(.42, 1.5, 34, 2), ["OasisDatePalmGreen", "PalmLight"], (-3.75, .0, 6.0))
    for i, (x, z, k) in enumerate(((-3.8, 4.6, .8), (3.8, 5.6, .95), (3.85, .2, .9), (-3.8, -1.2, 1), (3.8, -5.8, 1.1), (-3.8, -6.2, 1.1), (-3.8, 1.0, .7))): s.instance("Papyrus_1", f"Papyrus_{i + 2}", (x, 0, z), (0, 50 * i, 0), k)
    s.mesh("Lilies_1", lily_pad(.28), ["OasisDatePalmGreen", "LotusPink", gold], (-2.5, .055, 7.2))
    for i, (x, z, k) in enumerate(((2.7, 6.9, 1), (-2.9, 3.4, 1.1), (3.0, 2.6, .9), (-2.5, -.2, 1), (2.9, -2.6, 1.2), (-1.7, 8.9, .8), (1.6, 8.3, .7), (-2.7, -4.2, 1.2))): s.instance("Lilies_1", f"Lilies_{i + 2}", (x, .055, z), (0, 70 * i, 0), k)
    s.mesh("Jar_1", jar(.85, 0, 1), ["Terracotta", "PaintBlue"], (5.35, .02, 4.6))
    for i, (x, z, k) in enumerate(((5.75, 4.2, .75), (5.3, 3.95, .6), (-5.4, 4.7, .9), (-5.8, 4.3, .7), (-5.3, -1.2, .8))): s.instance("Jar_1", f"Jar_{i + 2}", (x, .02, z), (0, 65 * i, 0), k)
    s.mesh("SandRock_1", rock(.4, 5, 14), stone[2], (-7.9, .1, 6.4))
    for i, (x, z, k) in enumerate(((8.1, 6.3, .8), (-8.6, 5.6, .5), (8.8, 5.2, .45), (9.5, -1.0, .9), (-8.4, -1.2, .7), (-11, -5, 1.4), (12, -4.5, 1.2))): s.instance("SandRock_1", f"SandRock_{i + 2}", (x, .1, z), (0, 80 * i, 0), k)
    bird = Mesh()
    bird.join(sphere(1, 10, 6), scale=(.05, .05, .24))
    for x in (-1, 1): bird.grid([[(x * .55 * u, .16 * sin(u * 2.4) , .09 - .10 * u * u - v * (.17 - .10 * u)) for u in (0, .25, .5, .75, 1)] for v in (0, 1)], flip=x > 0)
    s.material("Ibis", (.10, .08, .07), .8, doubleSided=True)
    s.mesh("Ibis_1", bird, "Ibis", (-7.0, 13.0, -20), (0, 70, 8))
    for i, (x, y, z) in enumerate(((-8.0, 13.5, -20.5), (-8.2, 12.7, -19.4), (-9.2, 14.0, -21), (-9.4, 12.5, -18.8), (-10.5, 14.4, -21.6), (-10.7, 12.2, -18.2))): s.instance("Ibis_1", f"Ibis_{i + 2}", (x, y, z), (0, 70 + 5 * (i % 3), -10 + 7 * (i % 4)))
