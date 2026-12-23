"""A highland castle of cut stone on a loch island at dusk, with slate spires, battlements, torches and a causeway."""
from kit import *
from scenes.parts_mountain import *


def build(s):
    s.base(drop=["CastleCragIsland", "HighlandMunro_L", "HighlandMunro_R", "GrandCentralKeep", "WestWatchTurret", "EastWatchTurret",
                 "RearRampartTower", "CurtainWall_FL", "CurtainWall_FR", "GatehouseArch", "KeepWindow_Main", "KeepWindow_LowL",
                 "KeepWindow_LowR", "TurretWindow_W", "TurretWindow_E", "LochCausewayBridge", "GateTorch_L", "GateTorch_R",
                 "HighlandPine_L", "HighlandPine_R", "KeepSlateSpire", "CastleAshlarStone", "HighlandPineGreen", "KeepHallGlow",
                 "GateTorchWarmth", "configure_atmosphere", "object_add_camera", "HighlandSunsetKey"],
           change={"HighlandLochWater": dict(surfacePattern="waterRipples", patternScale=1.1, baseColor=[.012, .03, .045, 1], roughness=.03),
                   "CragBasaltRock": dict(baseColor=[.23, .21, .175, 1], surfacePattern="marble", patternScale=.35),
                   "TorchlitWindow": dict(emissive=[3.2, 1.35, .28])})
    stone = mats(s, "Ashlar", [(.4, .36, .3), (.33, .3, .26), (.46, .42, .35)], .82) + ["Mortar"]
    s.material("Mortar", (.17, .155, .135), .95)
    slate = mats(s, "Slate", [(.07, .085, .11), (.1, .115, .14), (.055, .06, .075)], .45)
    s.material("DarkCrag", (.12, .12, .125), .9)
    s.material("CragTurf", (.1, .13, .045), .95)
    s.material("Moor", (.12, .11, .05), .95)
    s.material("Oak", (.17, .09, .045), .7, surfacePattern="woodGrain", patternScale=2.5)
    s.material("DarkOak", (.11, .06, .03), .75, surfacePattern="woodGrain", patternScale=2.5)
    s.material("PineNeedles", (.028, .07, .035), .75, doubleSided=True)
    s.material("PineTips", (.05, .11, .045), .75, doubleSided=True)
    s.material("Heather", (.23, .08, .2), .8, doubleSided=True)
    s.material("MoorGrass", (.2, .22, .06), .8, doubleSided=True)
    s.material("Flame", (1, .6, .2), .5, emissive=[9, 3.6, .6])
    s.material("SaltireBlue", (.02, .09, .32), .8, doubleSided=True)
    s.material("Dark", (.02, .018, .015), .95)

    top = 2.9
    s.mesh("CastleCragIsland", crag(11.6, top + .4, 4, 84, 14, .8), ["CragBasaltRock", "CragTurf"], (0, -.4, -7.8))
    s.modifier("CastleCragIsland", "subdivide", levels=2)
    s.modifier("CastleCragIsland", "displace", strength=.5, noiseScale=.9, octaves=6)

    t = Towers(s, stone, slate, "IronBrazier", "TorchlitWindow", merlons=12)
    t.tower((0, top - .1, -9.6), 2.75, 9.6, windows=[(4, 6.6, 1.25), (-32, 3.9, 1), (40, 3.9, 1), (-60, 6.6, 1), (75, 6.6, 1)])
    t.tower((-4.9, top - .1, -5.6), 1.65, 5.8, windows=[(20, 3.9, .85), (-45, 2.2, .75), (75, 3.9, .75)])
    t.tower((4.9, top - .1, -5.6), 1.65, 5.8, windows=[(10, 3.9, .85), (55, 2.2, .75), (100, 3.9, .75)])
    t.tower((-3.9, top - .1, -12.4), 1.45, 8.0, roof=False, windows=[(-10, 6.4, .8), (-70, 5, .8)])
    t.tower((4.6, top - .1, -12.6), 1.45, 6.4, windows=[(60, 4.6, .8), (100, 3, .8)])

    gate, high = -5.5, 4.4
    m = arched_wall(-2.0, 2.0, 5.2, 2.0, [(0, 1.15, 1.9)], seed=5, ends=(True, True))
    s.mesh("GatehouseArch", m, stone, (0, top - .1, gate + .35))
    s.mesh("GateBattlement", battlement(4.3, 2.1, .62, .42), stone[:3], (0, top + 5.1, gate + .35))
    m = arched_wall(-.95, .95, high, .95, [], seed=9)
    s.mesh("CurtainWall_FL", m, stone, (-2.75, top - .1, gate - .1))
    s.instance("CurtainWall_FL", "CurtainWall_FR", (2.75, top - .1, gate - .1))
    m = battlement(1.9, 1.0, .5, .45)
    s.mesh("CurtainTop_FL", m, stone[:3], (-2.75, top - .1 + high, gate - .1))
    s.instance("CurtainTop_FL", "CurtainTop_FR", (2.75, top - .1 + high, gate - .1))
    m = arched_wall(-3, 3, high, .8, [], .36, .7, seed=19)
    s.mesh("SideWall_E", m, stone, (4.85, top - .1, -9.2), (0, 90, 0))
    s.instance("SideWall_E", "SideWall_W", (-4.6, top - .1, -9.2), (0, -90, 0))
    s.mesh("SideTop_E", battlement(6, .85, .6, .45), stone[:3], (4.85, top - .1 + high, -9.2), (0, 90, 0))
    s.instance("SideTop_E", "SideTop_W", (-4.6, top - .1 + high, -9.2), (0, -90, 0))

    s.mesh("GateDark", box(2.5, 3.2, .1), "Dark", (0, top - .1, gate - .6))
    door = plank_door(2.24, 3.0)
    s.mesh("GateDoor", door, ["Oak", "DarkOak", "IronBrazier"], (0, top - .08, gate - .45))
    m = Mesh()
    for i in range(9):
        x = -1.08 + .27 * i
        m.join(box(.055, 1.1, .055, .012, 1), (x, 2.05, 0)).join(cylinder(.045, .16, 8, 0), (x, 2.05, 0), (180, 0, 0))
    for y in (2.3, 2.62, 2.94): m.join(box(2.25, .05, .035, .01, 1), (0, y, .02))
    s.mesh("Portcullis", m, "IronBrazier", (0, top - .1, gate + .95))
    m = Mesh()
    cloth = crossed_banner(.95, 1.5)
    m.join(cloth).join(tube([(-.54, 0, 0), (.54, 0, 0)], .022, 8), slot=2)
    s.material("SaltireWhite", (.8, .8, .78), .8, doubleSided=True)
    s.mesh("GateBanner", m, ["SaltireBlue", "SaltireWhite", "IronBrazier"], (0, top + 4.95, gate + 1.46))
    s.mesh("GateTorch_L", torch(1.5), ["IronBrazier", "Flame"], (-1.62, top + 1.95, gate + 1.4))
    s.instance("GateTorch_L", "GateTorch_R", (1.62, top + 1.95, gate + 1.4))
    for i, x in enumerate((-2.75, 2.75)): s.instance("GateTorch_L", f"WallTorch{i}", (x, top + 2.4, gate + .42), (0, 0, 0), .8)

    span, pier = 3.4, 1.15
    pitch = span + pier
    bay = arched_wall(-pier / 2, pier / 2 + span, top + .05, 2.5, [(pier / 2 + span / 2, span / 2, .95)], course=.28, seed=21, interlock=True, base=-.6)
    z0 = 2.2
    for i in range(4):
        spot = ((0, -.05, z0 + pitch * i + pier / 2), (0, -90, 0))
        s.mesh("LochCausewayBridge", bay, stone, *spot) if i == 0 else s.instance("LochCausewayBridge", f"Causeway{i}", *spot)
    m = Mesh()
    stones(m, flat((0, 0, 0)), pitch, .5, .25, .5, .035, seed=3, interlock=True)
    stones(m, flat((pitch, 0, -.3), 180), pitch, .5, .25, .5, .035, seed=4, interlock=True)
    m.join(box(pitch, .5, .3), (pitch / 2, 0, -.15), slot=3)
    for i in range(6): m.join(box(pitch / 6 - .015, .13, .5, .03, 1), (pitch * (i + .5) / 6, .5, -.15), slot=i % 3)
    m.join(box(pitch, .14, .5, .03, 1), (pitch / 2, -.12, -.1), slot=1)
    for i in range(5):
        for k, x in enumerate((1.25, -.95)):
            name, spot = f"Parapet{i}{k}", ((x, top, z0 - pitch + pitch * (i + 1)), (0, 90, 0))
            s.mesh("Parapet", m, stone, *spot) if i + k == 0 else s.instance("Parapet", name, *spot)
    s.mesh("Causeway", paving(2.1, pitch, .42, .02, .1, 3), stone[:3], (0, top + .06, z0 + pitch / 2))
    for i in range(1, 4): s.instance("Causeway", f"CausewayDeck{i}", (0, top + .06, z0 + pitch * (i + .5)), (0, 180 * (i % 2), 0))
    s.mesh("GatePath", paving(2.6, 6.9, .5, .03, .1, 5), stone[:3], (0, top + .07, -1.2))

    def top_y(x, z): return top - .02
    for i in range(2): s.mesh(f"HighlandPine_{'LR'[i]}", spruce(5, 11 + i, .22, 150, 9), ["HighlandPineBark", "PineNeedles", "PineTips"], ((-8.3, 8.4)[i], top - .3, -6.4))
    rng = random.Random(6)
    for i, (x, z, h) in enumerate([(-8.6, -9.2, .8), (-7.7, -11.6, 1.05), (8.0, -9.4, .75), (7.6, -11.4, 1.1), (-7.0, -4.0, .55), (7.3, -3.8, .5), (9.2, -7.9, .6)]):
        s.instance(f"HighlandPine_{'LR'[i % 2]}", f"Pine{i}", (x, top - .35, z), (0, 77 * i, 0), h)
    s.mesh("HeatherTuft", tufts(.34, 150, .22, 3), ["MoorGrass", "Heather"], (2.4, top, -1))
    s.mesh("Boulder", rock(1, 5, 14), "CragBasaltRock", (-4.6, top + .1, -1.6), (0, 0, 0), .5)
    n = 0
    while n < 150:
        a, r = rng.uniform(0, tau), 9.2 * sqrt(rng.random())
        x, z = r * sin(a), -7.8 + r * cos(a)
        if abs(x) < 1.6 or (z < -4 and abs(x) < 6.4): continue
        n += 1
        if n % 9 == 0: s.instance("Boulder", f"Boulder{n}", (x, top + .02, z), (30 * n, 50 * n, 0), rng.uniform(.12, .4))
        else: s.instance("HeatherTuft", f"Heather{n}", (x, top_y(x, z) - .03, z), (0, 40 * n, 0), rng.uniform(.8, 1.5))
    for i in range(34):
        a = rng.uniform(-1.9, 1.9)
        r = rng.uniform(11.0, 12.6)
        if abs(r * sin(a)) < 1.7: continue
        s.instance("Boulder", f"ShoreRock{i}", (r * sin(a), rng.uniform(-.25, .05), -7.8 + r * cos(a)), (40 * i, 70 * i, 0), rng.uniform(.25, .95))

    mountains(s, "HighlandMunro_L", ["Moor", "CragBasaltRock", "DarkCrag"], (-30, -1.0, -52), 80, 50, 19, hump(0, 0, 40, 25, .9), seed=3, n=40, snow=2, meadow=.5, levels=2)
    s.instance("HighlandMunro_L", "HighlandMunro_R", (36, -1.2, -58), (0, 200, 0), 1.15)

    s.tool("environment_set", preset="sunset", exposureStops=-.2, ambientIntensity=.34, hdriRotationDegrees=210, hdriVisibleInBackground=True)
    s.tool("configure_atmosphere", fogDensity=.011, fogColor=[.34, .26, .3], fogHeightFalloff=.1, fogBaseHeight=0, fogStartDistance=22, fogMaxOpacity=.6)
    s.tool("object_add_light", name="HighlandSunsetKey", kind="directional", position=[-22, 11, 12], target=[0, 6, -8], color=[1, .66, .36], intensity=4.6, castsShadows=True)
    s.tool("object_add_light", name="GateTorchWarmth", kind="point", position=[0, 5.4, -2.6], color=[1, .55, .2], intensity=16, range=12, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", vignetteIntensity=.2)
    s.tool("object_add_camera", name="HighlandHeroCam", position=[11.6, 6.6, 19.5], target=[-.2, 7.35, -7.8], focalLengthMM=28, setActive=True)
    s.camera, s.fstop = "HighlandHeroCam", 0
