"""A lakeside teahouse with glowing shoji, a red moon bridge, cherry trees in blossom and koi at dawn."""
from kit import *
from scenes.parts_japan import *

HOUSE, TURN = (-2.6, .95, -9.4), 12


def ground(x, z):
    island = 1 - hypot((x + 3.4) / 8.2, (z + 10.6) / 5.6)
    right = 1 - hypot((x - 11.5) / 6.4, (z + 4.4) / 8.5)
    left = 1 - hypot((x + 10.8) / 6.2, (z - 1.5) / 8.5)
    front = 1 - hypot((x - 1.0) / 11.0, (z - 9.6) / 3.6)
    h = max(-.8, 1.5 * min(.4, max(island, left, right, front * .7)))
    return h + .10 * fbm(x * .7, z * .7, 3) * smoothstep(-.3, .3, h)


def teahouse():
    """Slots: 0 dark wood, 1 deck, 2 plaster, 3 bright paper, 4 dim paper, 5 stone, 6 light wood."""
    m, w, d, h = Mesh(), 5.6, 3.8, 2.35
    out = 1.0
    m.join(planks(w + 2 * out, d + 2 * out, 24, .05, .01, 1, 0, 1), slot=1)
    for z in (-1, 1): m.join(box(w + 2 * out + .06, .16, .1, .01, 1, 0), (0, -.2, z * (d / 2 + out)))
    for x in (-1, 1): m.join(box(.1, .16, d + 2 * out, .01, 1, 0), (x * (w / 2 + out), -.2, 0))
    for i in range(6):
        for z in (-1, 0, 1):
            x = (w / 2 + out - .15) * (2 * i / 5 - 1)
            m.join(box(.13, .8, .13), (x, -.95, z * (d / 2 + out - .15)))
            m.join(cylinder(.17, .3, 12, .14, slot=5), (x, -1.1, z * (d / 2 + out - .15)))
    for x in (-1, -1 / 3, 1 / 3, 1):
        for z in (-1, 1): m.join(box(.15, h, .15, .012, 1, 0), (x * w / 2, 0, z * d / 2))
        m.join(box(.12, h - .1, .12, .012, 1, 0), (x * (w / 2 + out - .12), 0, d / 2 + out - .12))
    for y, t in ((0, .09), (1.86, .09), (h - .14, .16)):
        for z in (-1, 1): m.join(box(w, t, .13, .008, 1, 0), (0, y, z * d / 2))
        for x in (-1, 1): m.join(box(.13, t, d, .008, 1, 0), (x * w / 2, y, 0))
    m.join(box(w + 2 * out, .14, .12, .01, 1, 0), (0, h - .14, d / 2 + out - .12))
    bay = w / 3 - .15
    for k in range(3):
        for e in (-1, 1): m.join(shoji(bay / 2 + .02, 1.77, 3, 7, .34, .04, slots=(0, 3, 4), seed=k * 2 + e + 9), ((k - 1) * w / 3 + e * bay / 4, .09, d / 2 + .02 * e))
        m.join(box(bay, .26, .03, slot=2), ((k - 1) * w / 3, 1.95, d / 2))
        for i in range(11): m.join(box(.02, .26, .03, slot=6), ((k - 1) * w / 3 + bay * (i / 10 - .5), 1.95, d / 2 + .025))
    for x in (-1, 1):
        for e in (-1, 1): m.join(shoji(d / 2 - .1, 1.77, 4, 7, .34, .04, slots=(0, 3, 4), seed=20 + e), (x * w / 2, .09, e * d / 4), (0, 90 * x, 0))
        m.join(box(.03, .26, d, slot=2), (x * w / 2, 1.95, 0))
    m.join(box(w, h, .04, slot=2), (0, 0, -d / 2 - .02))
    for x in (-1, 1): m.join(box(1.0, .14, .4, .02, 1, 5), (x * .52, -.62, d / 2 + out + .35))
    m.join(box(1.6, .12, .38, .015, 1, 6), (0, -.36, d / 2 + out + .24))
    return m


def build(s):
    s.spp = 700
    s.base(drop=["KyotoMirrorPond", "GardenBankFG", "TeahouseIsland", "ArashiyamaMistyHills", "LakesideChashitsu", "CrimsonKoiMoonBridge", "object_add_sakura_tree",
                 "modifier_add", "scene_create_stepping_stone_path", "object_add_lantern_post", "KyotoSpringDawnSun", "TeahouseShojiSpill", "KyotoSakuraCam",
                 "environment_set", "configure_atmosphere", "configure_post_process"],
           change={"SakuraCanopyPink": dict(surfacePattern="none", baseColor=[.88, .40, .54, 1], doubleSided=True),
                   "SakuraBlushIvory": dict(surfacePattern="none", baseColor=[.95, .68, .76, 1], doubleSided=True),
                   "HinokiDarkCedar": dict(surfacePattern="woodGrain", patternScale=6, baseColor=[.12, .065, .038, 1]),
                   "KyotoSlateRoof": dict(surfacePattern="none", baseColor=[.085, .098, .12, 1], metallic=0, roughness=.5),
                   "VermilionBridgeRed": dict(baseColor=[.58, .045, .025, 1], roughness=.55, clearcoat=.1, metallic=0),
                   "MirrorKoiPond": dict(surfacePattern="none", baseColor=[.015, .05, .055, 1], metallic=0),
                   "ZenGardenMoss": dict(surfacePattern="none", baseColor=[.07, .125, .03, 1]),
                   "CherryTreeBark": dict(patternScale=9, baseColor=[.09, .055, .045, 1]),
                   "SteppingGranite": dict(patternScale=40, baseColor=[.36, .35, .33, 1]),
                   "KyotoShojiGlow": dict(surfacePattern="none", baseColor=[.8, .62, .4, 1], emissive=[1.15, .62, .2], roughness=.8),
                   "WarmLanternPaper": dict(baseColor=[.8, .6, .35, 1], emissive=[2.2, 1.1, .32], emissiveStrength=1)})
    s.material("SlateWorn", (.14, .15, .17), .6)
    s.material("PaperDim", (.7, .5, .33), .8, emissive=[.72, .35, .10])
    s.material("Plaster", (.62, .55, .44), .9)
    s.material("DeckCedar", (.36, .21, .12), .6, surfacePattern="woodGrain", patternScale=5)
    s.material("MossDeep", (.05, .095, .025), .95)
    s.material("Shore", (.10, .09, .065), .95)
    s.material("BladeA", (.10, .2, .035), .7, doubleSided=True)
    s.material("BladeB", (.2, .3, .07), .7, doubleSided=True)
    s.material("PadGreen", (.07, .19, .05), .4)
    s.material("PadLight", (.14, .27, .07), .4)
    s.material("KoiWhite", (.86, .82, .76), .25, clearcoat=.6)
    s.material("KoiOrange", (.85, .16, .02), .25, clearcoat=.6)
    s.material("HillGreen", (.10, .16, .12), .95)
    s.material("HillRock", (.13, .16, .17), .95)
    s.material("GraniteDark", (.22, .22, .21), .85, surfacePattern="terrazzo", patternScale=40)

    s.mesh("KyotoMirrorPond", pond(140, 13, -70, .010, 1.0, 30, 46), "MirrorKoiPond")
    s.modifier("KyotoMirrorPond", "subdivide", levels=1)
    def floor(x, y, z, steep): return 1 if y < .08 else 2 if fbm(x * 1.1, z * 1.1, 4, 4, 9) < 0 else 0
    s.mesh("TeahouseIsland", heightfield(38, 30, lambda x, z: ground(x, z - 2), 52, 42, floor), ["ZenGardenMoss", "Shore", "MossDeep"], (0, 0, -2))
    s.modifier("TeahouseIsland", "subdivide", levels=1)
    s.mesh("ArashiyamaMistyHills", mountain(80, 32, 12, 8, 28, .2, 9), ["HillGreen", "HillRock", "HillRock"], (-14, -1, -46))
    s.modifier("ArashiyamaMistyHills", "subdivide", levels=1)
    s.instance("ArashiyamaMistyHills", "ArashiyamaMistyHills_2", (26, -1.2, -54), (0, 165, 0), 1.1)

    # Teahouse with an irimoya roof.
    a = TURN * pi / 180
    s.mesh("LakesideChashitsu", teahouse(), ["HinokiDarkCedar", "DeckCedar", "Plaster", "KyotoShojiGlow", "PaperDim", "GraniteDark", "DeckCedar"], HOUSE, (0, TURN, 0))
    roof = Roof(9.4, 7.6, 2.35, .32, (2.9, .06), .45, .5)
    tiles = ["KyotoSlateRoof", "SlateWorn", "HinokiDarkCedar", "Plaster", "KyotoSlateRoof"]
    top = (HOUSE[0], HOUSE[1] + 2.35 - roof.y(.76) + .06, HOUSE[2])
    s.mesh("TeahouseRoof_Front", half(roof.side(True, .26, 13, .55, .24, .075)), tiles, top, (0, TURN, 0))
    mirrored(s, "TeahouseRoof_Front", "x")
    s.instance("TeahouseRoof_Front", "TeahouseRoof_Back", top, (0, TURN + 180, 0))
    s.mesh("TeahouseRoof_End", half(roof.side(False, .26, 7, .55, .24, .075, hip=False)), tiles, top, (0, TURN + 90, 0))
    mirrored(s, "TeahouseRoof_End", "x")
    s.instance("TeahouseRoof_End", "TeahouseRoof_End2", top, (0, TURN + 270, 0))
    s.mesh("TeahouseRidge", roof.ridge(.26).join(roof.gable_ends()), tiles, top, (0, TURN, 0))
    def by_house(x, y, z): return add(HOUSE, (x * cos(a) + z * sin(a), y, -x * sin(a) + z * cos(a)))
    s.mesh("EaveLantern", lamp_frame(.3, .46), ["HinokiDarkCedar", "WarmLanternPaper", "GoldGiboshiCap"], by_house(-2.6, 2.2, 2.82), (0, TURN, 0))
    s.instance("EaveLantern", "EaveLantern_2", by_house(2.6, 2.2, 2.82), (0, TURN, 0))

    bridge = half(half(arched_bridge(8.4, 1.75, 1.5, 8)), 2)
    s.mesh("CrimsonKoiMoonBridge", bridge, ["VermilionBridgeRed", "DeckCedar", "GoldGiboshiCap", "HinokiDarkCedar"], (5.0, .38, -7.3), (0, -14, 0))
    mirrored(s, "CrimsonKoiMoonBridge", "x", "z")

    # Cherry trees. The two in front keep a live subdivide modifier on their trunks.
    bloom = ["SakuraCanopyPink", "SakuraBlushIvory"]
    trunk, crown = split(tree(5.2, 11, 2150, .062, .56, .55, .2, .12, .8, 2, .25), (1, 2))
    for name, at, rot, k, tones in (("SakuraHeroLeft", (-7.4, .4, 1.2), 0, 1.12, None), ("SakuraHeroRight", (8.0, .4, .6), 150, 1.08, bloom[::-1]), ("SakuraIslandBack", (-8.2, .4, -11.6), 75, 1.15, None),
                                   ("SakuraIslandRight", (2.6, .35, -13.2), 200, 1.0, None), ("SakuraFar", (12.5, .4, -7.5), 20, 1.2, None), ("SakuraFarLeft", (-12.5, .3, -5.0), 260, 1.2, bloom[::-1])):
        if name == "SakuraHeroLeft":
            s.mesh(name, bark_only(trunk, .013), "CherryTreeBark", at, (0, rot, 0), (k, k, k))
            s.modifier(name, "subdivide", levels=1)
            s.mesh(name + "Blossom", crown, bloom, at, (0, rot, 0), (k, k, k))
            ring(s, name + "Blossom", 9)
        else:
            s.instance("SakuraHeroLeft", name, at, (0, rot, 0), k)
            s.instance("SakuraHeroLeftBlossom", name + "Blossom", at, (0, rot, 0), k)
            for slot, tone in enumerate(tones or ()): s.tool("material_assign", object=name + "Blossom", material=tone, slot=slot)

    # Stepping stones from the near bank to the house.
    for i in range(11):
        t = i / 10
        x, z = lerp(.6, -1.5, t) + .85 * sin(t * 5.2), lerp(6.4, -5.5, t)
        spot, rot = (x, max(.09, ground(x, z) + .04), z), (0, 67 * i, 0)
        if i == 0: s.mesh("KoiSteppingStone_01", step_stone(.5, .3, 2, 26), "SteppingGranite", spot, rot)
        else: s.instance("KoiSteppingStone_01", f"KoiSteppingStone_{i+1:02d}", spot, rot, (.85 + .25 * ((i * 7) % 5) / 5, 1, .85 + .2 * ((i * 3) % 4) / 4))

    stone = ["GraniteDark", "WarmLanternPaper", "ZenGardenMoss"]
    s.mesh("KyotoGardenLampL", stone_lantern(1.75), stone, (-5.3, ground(-5.3, .5) - .03, .5), (0, 15, 0))
    s.instance("KyotoGardenLampL", "KyotoGardenLampR", (6.3, ground(6.3, -1.6) - .03, -1.6), (0, 40, 0))
    s.instance("KyotoGardenLampL", "KyotoGardenLampFar", (1.6, ground(1.6, -8.2) - .02, -8.2), (0, 70, 0), .9)

    s.mesh("Koi", koi(.62, 1), ["KoiWhite", "KoiOrange"], (1.9, .045, 3.0), (0, 130, 0))
    for i, (x, z, r, k) in enumerate(((2.6, 2.3, 100, .9), (3.1, 3.2, 160, .75), (1.7, 1.7, 60, .8), (-1.2, 3.4, 220, .95), (-1.9, 2.6, 250, .8), (3.4, .6, 80, 1), (-2.4, .5, 300, .9))):
        s.instance("Koi", f"Koi_{i+2}", (x, .045, z), (0, r, 0), k)
    rng = random.Random(4)
    pads = [(cx + rng.gauss(0, .55), cz + rng.gauss(0, .45)) for cx, cz, n in ((-3.0, 1.9, 9), (4.2, 1.7, 9), (3.2, -2.6, 8), (-4.4, -3.4, 7)) for _ in range(n)]
    s.mesh("LilyPads", lily_pads(pads, .2, 3), ["PadGreen", "PadLight", "SakuraBlushIvory", "GoldGiboshiCap"])
    petals = []
    while len(petals) < 290:
        x, z = rng.uniform(-9, 9), 7.5 - 15 * rng.random() ** 1.3
        h = ground(x, z)
        if h < .04 and noise(x * .55, z * .55, 0, 8) < .0 - .2 * rng.random(): continue
        petals.append((x, max(.014, h + .03), z))
    s.mesh("FallenPetals", litter(petals, PETAL[::1], .075, 2, 3, 6), bloom)
    clumps = []
    while len(clumps) < 230:
        x, z = rng.uniform(-11, 11), rng.uniform(-12, 8.2)
        if ground(x, z) > .09 and hypot(x + 2.6, (z + 9.4) * 1.3) > 4.6: clumps.append((x, ground(x, z) - .02, z, rng.uniform(.7, 1.3)))
    tufts(s, "BankGrass", ["BladeA", "BladeB"], clumps, height=.14)
    s.mesh("Iris", reeds(44, .35, .85), ["BladeA", "BladeB"], (-3.6, 0, 3.2))
    for i, (x, z) in enumerate(((4.4, 2.6), (6.0, -1.4), (-5.4, -5.6), (.9, -6.2), (-6.0, -1.8), (3.0, 6.4), (-3.4, 6.6))): s.instance("Iris", f"Iris_{i+2}", (x, max(0, ground(x, z)) - .03, z), (0, 80 * i, 0), .8 + .1 * (i % 3))
    s.mesh("PondRock", rock(.5, 6, 15), "GraniteDark", (-5.2, .1, 2.6))
    for i, (x, z, k) in enumerate(((4.7, 2.2, .9), (-4.6, 3.3, .6), (5.6, -.3, 1.1), (-6.6, -1.0, 1.2), (1.6, -6.6, 1.1), (-6.6, -5.4, 1.4), (2.6, -7.4, .7), (5.8, 1.2, .6), (3.6, 5.9, .8), (-2.7, 6.2, .6))):
        s.instance("PondRock", f"PondRock_{i+2}", (x, max(.05, ground(x, z)), z), (0, 61 * i, 9 * (i % 3)), (k, k * .8, k))
    s.mesh("Azalea", bush(.55, 5, 260, .09), ["CherryTreeBark", "BladeA", "PadGreen"], (-5.6, ground(-5.6, 3.6) - .04, 3.6))
    ring(s, "Azalea", 4)
    for i, (x, z, k) in enumerate(((6.4, 2.6, 1.1), (6.6, .2, .9), (-6.2, -7.2, 1.3), (2.6, -9.4, 1.2), (-6.6, 2.2, .9), (3.9, -10.2, 1), (-7.4, -8.2, 1.1))): s.instance("Azalea", f"Azalea_{i+2}", (x, ground(x, z) - .04, z), (0, 77 * i, 0), k)

    s.tool("environment_set", preset="alpineDawn", backgroundColor=[.62, .38, .44], exposureStops=-.35, ambientIntensity=.5, hdriRotationDegrees=18, hdriBackgroundBlur=0, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="KyotoSpringDawnSun", kind="directional", position=[18, 12, 13], target=[-1, 1, -7], color=[1, .82, .66], intensity=4.6, castsShadows=True)
    s.tool("object_add_light", name="TeahouseShojiSpill", kind="point", position=list(by_house(0, 1.5, 3.0)), color=[1, .7, .32], intensity=8, range=8, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="goldenHour", filmGrain=.03, anamorphicGlare=.08, chromaticAberration=0, vignetteIntensity=.18, bloomIntensity=.25)
    s.tool("configure_atmosphere", fogDensity=.012, fogColor=[.8, .6, .64], fogHeightFalloff=.09, fogBaseHeight=1, fogStartDistance=18, fogMaxOpacity=.6)
    s.tool("object_add_camera", name="KyotoSakuraCam", position=[.4, 2.3, 10.4], target=[-.1, 2.15, -9], focalLengthMM=26, setActive=True)
