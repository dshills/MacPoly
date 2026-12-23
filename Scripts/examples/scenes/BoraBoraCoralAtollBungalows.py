"""Bora Bora Coral Atoll Resort: thatched bungalows on stilts along a teak pier, over a clear lagoon below a basalt peak."""
from kit import *
from scenes.parts_coast import *

OLD = ["BoraBoraLagoonSea", "scene_create_lagoon_resort_pier", "PierLanternLeft", "PierLanternRight", "PierLanternMidL", "PierLanternMidR", "MountOtemanuVolcano",
       "MountPahiaFlank", "AtollMotuIsletLeft", "AtollMotuIsletRight", "LagoonCatamaranYacht", "environment_set", "configure_post_process", "configure_atmosphere"]
DECK = 1.32


def bungalow():
    """A bungalow on stilts, 5 m square with its deck at `DECK`. The door faces +Z.
    Slots: 0 and 1 boards, 2 posts, 3 wet posts, 4 glass, 5 woven panel, 6 cloth, 7 gold."""
    rng, m = random.Random(5), Mesh()
    w, d = 5.0, 5.4
    for i in range(30):
        m.join(box(w + .8, .05, d / 30 + .036), (rng.uniform(-.02, .02), DECK - .05, -d / 2 + (i + .5) * (d + 1.5) / 30), slot=rng.randrange(2))
    for x in (-2.3, 0, 2.3):
        m.join(box(.14, .2, d + 1.3), (x, DECK - .27, .75), slot=2)
        for z in (-2.4, 0, 2.4, 3.9):
            m.join(cylinder(.11, 1.4, 12), (x, -.3, z), slot=2).join(cylinder(.125, 2.0, 12), (x, -1.75, z), slot=3)
    hw, hd, tall = 2.05, 2.1, 2.35
    for x in (-hw, 0, hw):
        for z in (-hd, hd):
            if x or z < 0: m.join(cylinder(.1, tall, 14), (x, DECK, z), slot=2)
    for y in (0, tall - .14):
        for z in (-hd, hd): m.join(box(2 * hw, .14, .12), (0, DECK + y, z), slot=2)
        for x in (-hw, hw): m.join(box(.12, .14, 2 * hd), (x, DECK + y, 0), slot=2)
    # Side and back walls: boards below, woven panels and a glazed window above.
    for yaw, half, deep in ((90, hd, hw), (-90, hd, hw), (180, hw, hd)):
        at = lambda p: turned(p, yaw, (0, DECK, 0))
        n = round(2 * half / .19)
        for i in range(n): m.join(box(2 * half / n - .012, .86, .05), at((-half + (i + .5) * 2 * half / n, .12, deep)), (0, yaw, 0), slot=rng.randrange(2))
        m.join(box(2 * half, .06, .12), at((0, .98, deep)), (0, yaw, 0), slot=2)
        for e in (-1, 1):
            m.join(box(half * .5, 1.18, .03), at((e * half * .72, 1.04, deep)), (0, yaw, 0), slot=5)
            m.join(box(.07, 1.18, .09), at((e * half * .46, 1.04, deep)), (0, yaw, 0), slot=2)
        m.join(box(half * .92, 1.18, .015), at((0, 1.04, deep)), (0, yaw, 0), slot=4)
        for x in (-.3, 0, .3): m.join(box(.035, 1.18, .05), at((x * half, 1.04, deep)), (0, yaw, 0), slot=2)
        for y in (.4, .8): m.join(box(half * .92, .03, .05), at((0, 1.04 + y, deep)), (0, yaw, 0), slot=2)
    # Sliding glass front, one door open, with curtains.
    for x, z in ((-1.45, hd), (-.55, hd - .06), (1.45, hd)):
        m.join(box(.86, 2.1, .015), (x, DECK + .12, z), slot=4)
        for e in (-.43, .43): m.join(box(.05, 2.1, .05), (x + e, DECK + .12, z), slot=2)
        for y in (.12, 1.1, 2.17): m.join(box(.86, .05, .05), (x, DECK + y, z), slot=2)
    for x0, x1 in ((-.05, .22), (.72, .98)):
        m.join(sheet([[(lerp(x0, x1, i / 12), DECK + y, hd - .16 + .04 * sin(i * 1.7)) for i in range(13)] for y in (.08, 2.2)], 6))
    # Deck rail, ladder and two loungers.
    for x in (-w / 2 - .3, w / 2 + .3):
        for z in (2.5, 3.3, 4.1): m.join(cylinder(.045, .95, 8), (x, DECK, z), slot=2)
        for y in (.5, .92): m.join(tube([(x, DECK + y, 2.5), (x, DECK + y, 4.1)], .025, 6), slot=2)
    for x in (-.25, .25): m.join(tube([(w / 2 + .42, DECK + .7, -1 + x), (w / 2 + .5, DECK + .5, -1 + x), (w / 2 + .75, -1.2, -1 + x)], .035, 7), slot=2)
    for i in range(6): m.join(box(.06, .035, .5), (w / 2 + .53 + i * .045, DECK - .1 - i * .3, -1), slot=0)
    for x in (-1.7, 1.75):
        for z in (2.75, 3.75): m.join(box(.6, .24, .06), (x, DECK, z), slot=2)
        for i in range(7): m.join(box(.6, .03, .1), (x, DECK + .25, 2.95 + i * .14), slot=0)
        m.join(box(.54, .08, 1.0), (x, DECK + .28, 3.4), slot=6).join(box(.54, .08, .7), (x, DECK + .3, 2.95), (52, 0, 0), slot=6)
    m.join(tube([(0, DECK + 2.6, 2.5), (0, DECK + 2.25, 2.5)], .008, 5), slot=7)
    return m


def straw_roof():
    """The roof of a bungalow, with rolled ridge. Slots: 3 straw tones, 1 rafters."""
    m = thatch(rounded(6.1, 6.3, 260, 7), rounded(1.5, .3, 260, 4), 2.05, 5.0, 17, .11, 4, 3, .95, .28, False)
    m.join(tube([(-.95 + 1.9 * i / 8, 5.02 + .06 * abs(i / 4 - 1) ** 2, 0) for i in range(9)], .19, 12), slot=1)
    for i in range(8): m.join(torus(.2, .018, 12, 4), (-.77 + i * .22, 5.03, 0), (0, 0, 90), slot=2)
    under = thatch(rounded(5.9, 6.1, 24, 7), rounded(1.0, .2, 24, 4), 2.0, 4.85, 1, .01, 1, 1, 0, .28)
    return m.join(under, slot=2)


def peak(x, z):
    """Mount Otemanu: a broad ridge with one great square-topped tower."""
    d = hypot(x / 46, z / 26)
    ridge = 16 * smoothstep(1.0, .05, d) ** 1.3 * (.55 + .75 * ridged(x * .035 + 3, z * .05, 0, 5, 4))
    tower = 17 * smoothstep(1.0, .62, hypot((x - 5) / 10.5, z / 7) + .22 * noise(x * .28, z * .28, 0, 9))
    horn = 9 * smoothstep(1.0, .35, hypot((x + 17) / 9, (z - 2) / 8) + .2 * noise(x * .3, z * .3, 0, 5))
    return ridge + tower * (.92 + .1 * noise(x * .5, z * .5, 0, 2)) + horn + 1.1 * fbm(x * .22, z * .22, 0, 5, 7) - .9


def build(s):
    s.base(drop=OLD, change={
        "OtemanuHexBasalt": dict(baseColor=[.20, .185, .15, 1], roughness=.92, surfacePattern="venetianPlaster", patternScale=.25),
        "FlorentineGoldLeaf": dict(patternScale=5.0, roughness=.24),
        "TurquoiseLagoonCaustics": dict(baseColor=[.16, .50, .47, 1], metallic=0.0, roughness=.8, clearcoat=0.0, patternScale=1.5),
        "SunBleachedTeak": dict(baseColor=[.40, .27, .17, 1], roughness=.8, surfacePattern="woodGrain", patternScale=9),
        "WovenPalmThatch": dict(baseColor=[.50, .36, .18, 1], roughness=.85, patternScale=9.0),
        "VillaWarmGlass": dict(baseColor=[.95, .72, .42, 1], metallic=0.0, roughness=.2, clearcoat=0.0, surfacePattern="none", emissive=[1.5, .85, .35]),
        "YachtCanvasSail": dict(baseColor=[.84, .83, .80, 1], subsurface=0.0, transmission=0.0, doubleSided=True),
        "TropicalCoralSand": dict(baseColor=[.78, .69, .52, 1], patternScale=2.0),
        "LushAtollMoss": dict(baseColor=[.032, .095, .024, 1], roughness=.95, patternScale=.8),
        "PolynesianEquatorialSun": dict(position=[20, 26, 16], intensity=6.0)})
    s.material("LagoonWater", (.40, .82, .82), .02, transmission=.85, ior=1.33)
    s.material("TeakDark", (.29, .19, .12), .82, surfacePattern="woodGrain", patternScale=9)
    s.material("PostTeak", (.25, .155, .09), .75, surfacePattern="woodGrain", patternScale=8)
    s.material("WetPost", (.08, .075, .05), .4)
    s.material("RoomGlass", (.10, .16, .17), .04)
    s.material("LinenWhite", (.80, .77, .70), .85, doubleSided=True)
    for name, color in (("StrawA", (.46, .35, .20)), ("StrawB", (.37, .27, .15)), ("StrawC", (.54, .42, .25))): s.material(name, color, .95, doubleSided=True)
    s.material("RopeHemp", (.50, .39, .24), .9)
    s.material("CabinGlass", (.02, .03, .04), .05)
    s.material("SailTape", (.4, .42, .45), .8)
    s.material("StripeBlue", (.02, .22, .32), .3)
    s.material("PalmTrunk", (.27, .20, .13), .9)
    s.material("PalmLeaf", (.09, .23, .04), .5, doubleSided=True)
    s.material("BushDark", (.04, .13, .03), .7, doubleSided=True)
    s.material("CoralPink", (.52, .24, .20), .9)
    s.material("CoralBrown", (.22, .15, .08), .9)
    teak, gold = "SunBleachedTeak", "FlorentineGoldLeaf"
    stock = Stock(s)

    # A sandy lagoon floor under clear water. It drops away beyond the reef.
    def bed(x, z):
        far = hypot(x, z - 11)
        return -1.35 - .9 * smoothstep(12, 60, far) + .22 * fbm(x * .16, z * .22, 0, 3, 5) + .035 * sin(z * 5 + 3 * noise(x * .5, z * .5))
    floor_ = Mesh()
    floor_.grid([[(d * sin(a), bed(d * sin(a), 14 - d * cos(a)), 14 - d * cos(a)) for a in ((i / 40 - .5) * 1.75 for i in range(41))] for d in (1.0 * 900 ** (j / 46) for j in range(47))])
    s.mesh("LagoonFloor", floor_, "TurquoiseLagoonCaustics")
    s.modifier("LagoonFloor", "subdivide", levels=1)
    sea(s, "BoraBoraLagoonSea", "LagoonWater", (0, 13.4), 0, spread=100, near=1.2, far=1000, rows=60, columns=44, wave=.05, size=1.9, along=.6, calm=60, chop=.022)
    rng = random.Random(6)
    stock.add("CoralHead", lambda: rock(.6, 8, 14, .8, .55), "CoralBrown")
    stock.variant("CoralHeadPink", "CoralHead", "CoralPink")
    for i in range(46):
        side, z = rng.choice((-1, 1)), rng.uniform(-26, 8)
        x = side * rng.uniform(1.9, 5.5 if z > -8 else 16)
        stock.put("CoralHead" if i % 3 else "CoralHeadPink", (x, bed(x, z) + .05, z), rng.uniform(0, 360), rng.uniform(.35, 1.1))

    # The main pier: one shared 4.4 m length, with side walks to each pair of bungalows.
    stock.add("PierLength", lambda: pier(4.4, 2.3, DECK, 1, 3, rail=False), [teak, "TeakDark", "PostTeak", "WetPost", "PostTeak", "RopeHemp"], .007)
    for i in range(8): stock.put("PierLength", (0, 0, 8.6 - i * 4.4), 180 * (i % 2))
    stock.add("SideWalk", lambda: pier(3.2, 1.3, DECK, 1, 9, rail=False), [teak, "TeakDark", "PostTeak", "WetPost", "PostTeak", "RopeHemp"], .007)
    walls = [teak, "TeakDark", "PostTeak", "WetPost", "RoomGlass", "WovenPalmThatch", "LinenWhite", gold]
    stock.add("Bungalow", bungalow, walls)
    stock.add("ThatchRoof", straw_roof, ["StrawA", "StrawB", "StrawC"])
    stock.add("PorchLantern", lambda: lantern(.42), [gold, "VillaWarmGlass"])
    for z in (3.4, -6.2, -15.8):
        for e in (-1, 1):
            at, yaw = (e * 8.3, 0, z), -90 * e
            stock.put("Bungalow", at, yaw)
            stock.put("ThatchRoof", add(at, (0, DECK, 0)), yaw)
            stock.put("SideWalk", (e * 2.7, 0, z), 90)
            stock.put("PorchLantern", turned((0, DECK + 1.72, 2.5), yaw, at), yaw)

    stock.add("PierLantern", lambda: lamp(2.5, 1, .5), [gold, "VillaWarmGlass"])
    for i, z in enumerate((.4, -9.8, -19.4)):
        stock.put("PierLantern", (-1.0, DECK, z), 0, .95)
        stock.put("PierLantern", (1.0, DECK, z), 180, .95)

    s.mesh("MountOtemanuVolcano", heightfield(100, 58, peak, 62, 40, lambda x, y, z, steep: 1 if steep > .47 + .12 * noise(x * .3, z * .3, 0, 3) or y > 24 else 0), ["LushAtollMoss", "OtemanuHexBasalt"], (10, 0, -92))
    s.modifier("MountOtemanuVolcano", "subdivide", levels=1)
    s.modifier("MountOtemanuVolcano", "displace", strength=1.2, noiseScale=.45, octaves=6, seed=5)
    islet = heightfield(26, 12, lambda x, z: 1.3 * smoothstep(1.0, .25, hypot(x / 12.5, z / 5.6) + .12 * noise(x * .3, z * .3, 0, 3)) - .32, 40, 24, lambda x, y, z, steep: 1 if y > .62 + .16 * noise(x, z) else 0)
    s.mesh("AtollMotuIsletLeft", islet, ["TropicalCoralSand", "LushAtollMoss"], (-21, 0, -46))
    s.instance("AtollMotuIsletLeft", "AtollMotuIsletRight", (24, 0, -49), (0, 180, 0), (1.1, 1, 1))
    stock.add("MotuPalm", lambda: palm(6.6, 4, 15, 2.7, .2), ["PalmTrunk", "PalmLeaf"])
    stock.add("MotuBush", lambda: bush(1.0, 5, 420, .22, .7), ["PalmTrunk", "PalmLeaf", "BushDark"])
    for cx, cz in ((-21, -46), (24, -49)):
        for i in range(11):
            x, z = rng.uniform(-9.5, 9.5), rng.uniform(-2.8, 2.8)
            stock.put("MotuPalm", (cx + x, .5, cz + z), rng.uniform(0, 360), rng.uniform(.75, 1.2))
        for i in range(16): stock.put("MotuBush", (cx + rng.uniform(-8.5, 8.5), .5, cz + rng.uniform(-2.2, 2.2)), rng.uniform(0, 360), rng.uniform(.6, 1.2))

    s.mesh("LagoonCatamaranYacht", heeled(yacht(8.4, 9.8, 1), -3), ["StripeBlue", teak, "YachtGlossWhite", "CabinGlass", "YachtGlossWhite", "YachtCanvasSail", "SailTape", "YachtGlossWhite"], (-4.6, 0, -40), (0, -80, 0))

    s.tool("environment_set", preset="sunlitCoralAtoll", backgroundColor=[.22, .68, 1.0], exposureStops=-.55, ambientIntensity=.5, hdriRotationDegrees=15.0,
           hdriBackgroundBlur=0.0, hdriVisibleInBackground=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="fujiVelvia", filmGrain=.02, vignetteIntensity=.14)
    s.tool("configure_atmosphere", fogDensity=.0022, fogColor=[.58, .8, .92], fogHeightFalloff=.04, fogBaseHeight=2.0, fogStartDistance=40.0, fogMaxOpacity=.3)
    s.camera = "BoraBoraResortCam"
