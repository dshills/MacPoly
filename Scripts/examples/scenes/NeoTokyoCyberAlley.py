"""A wet neon alley at night: a ramen stall, a hovering racer, shop signs, cables and a lit torii below the towers."""
from kit import *
from scenes.parts_japan import *
from scenes.parts_japan_city import *


def build(s):
    s.spp = 900
    s.base(drop=["object_add_primitive", "object_add_art_deco_skyscraper", "object_add_torii_gate", "object_add_hover_bike", "object_add_cyber_kiosk", "environment_set",
                 "object_add_light", "configure_atmosphere", "configure_post_process", "CyberAlleyHeroCam"],
           change={"WetNeonAlleyStreet": dict(baseColor=[.018, .02, .025, 1], roughness=.42, clearcoat=.5, clearcoatRoughness=.18, surfacePattern="none", metallic=0),
                   "CyberNeonMatrixTower": dict(patternScale=.6),
                   "HoloPrismBikeShell": dict(baseColor=[.62, .05, .16, 1], patternScale=9, roughness=.18, metallic=.7, iridescence=.5),
                   "CarbonTitaniumFrame": dict(patternScale=30, roughness=.35),
                   "ElectricCyanPlasma": dict(emissive=[.25, 3.0, 4.0]),
                   "HotMagentaNeonSign": dict(emissive=[4.2, .25, 1.9]),
                   "TowerCyanBeacon": dict(baseColor=[.05, .2, .28, 1], emissive=[.08, .5, .75], metallic=0, roughness=.4),
                   "TowerAmberWindow": dict(baseColor=[.5, .3, .12, 1], emissive=[.62, .32, .10], metallic=0, roughness=.4),
                   "DarkKioskSteel": dict(patternScale=10, baseColor=[.05, .055, .065, 1]),
                   "CrimsonCyberTorii": dict(baseColor=[.42, .03, .035, 1], roughness=.35, clearcoat=.4, metallic=0)})
    s.material("Puddle", (.006, .008, .012), .02, clearcoat=1)
    s.material("Concrete", (.13, .13, .14), .85, surfacePattern="venetianPlaster", patternScale=1.5)
    s.material("ConcreteWarm", (.17, .13, .11), .85, surfacePattern="venetianPlaster", patternScale=1.5)
    s.material("TrimDark", (.045, .05, .06), .55, .4)
    s.material("DarkGlass", (.02, .03, .045), .06, .2)
    s.material("Shutter", (.16, .19, .22), .45, .5)
    s.material("StallWood", (.26, .12, .055), .5, surfacePattern="woodGrain", patternScale=7)
    s.material("WarmBulb", (1, .8, .5), .5, emissive=[3.4, 1.9, .7])
    s.material("MenuPaper", (.78, .66, .44), .85, emissive=[.10, .07, .035])
    s.material("NorenRed", (.48, .035, .025), .85, doubleSided=True)
    s.material("OffWhite", (.8, .78, .72), .5)
    s.material("ClearGlass", (.05, .065, .075), .05)
    s.material("Broth", (.6, .3, .08), .15)
    s.material("LanternRed", (.7, .10, .05), .7, emissive=[1.5, .20, .07])
    s.material("Seat", (.03, .028, .03), .6)
    s.material("SmokedGlass", (.10, .16, .22), .03, transmission=.75, doubleSided=True)
    s.material("TailLight", (1, .1, .05), .4, emissive=[4, .15, .08])
    s.material("SignFace", (.03, .03, .05), .25)
    s.material("AmberNeon", (1, .6, .2), .4, emissive=[3.6, 1.5, .25])
    s.material("GreenNeon", (.3, 1, .5), .4, emissive=[.35, 3.2, 1.0])
    s.material("TowerWall", (.035, .04, .055), .5, .3)
    s.material("TowerPink", (.5, .12, .3), .4, emissive=[.85, .12, .45])
    s.material("PanelLight", (.8, .9, 1), .5, emissive=[1.0, 1.2, 1.35])
    s.material("CanRed", (.7, .05, .04), .3, .3)
    s.material("CanBlue", (.05, .2, .65), .3, .3)
    s.material("CanGreen", (.08, .45, .2), .3, .3)
    s.material("Rubber", (.02, .02, .022), .8)
    s.material("Crate", (.10, .24, .42), .6)
    s.material("BagBlack", (.018, .018, .022), .28)
    s.material("RainStreak", (.6, .75, .9), .2, emissive=[.10, .14, .19], doubleSided=True)
    s.material("PaintWhite", (.45, .45, .43), .6)

    # Street: rough asphalt with puddles in its low places.
    s.mesh("RainSlickedStreet", wet_ground(9, 24, 4, .02, 44, 54), "WetNeonAlleyStreet", (0, 0, -5))
    s.modifier("RainSlickedStreet", "subdivide", levels=1)
    s.mesh("StreetPuddles", box(9, .01, 24), "Puddle", (0, -.010, -5))
    s.mesh("FarGround", box(90, .02, 70), "WetNeonAlleyStreet", (0, -.06, -45))
    kerb = Mesh()
    for i in range(18): kerb.join(box(.16, .15, 1.0, .02, 1), (0, 0, 5.2 - 1.012 * i))
    kerb.join(box(1.4, .13, 18.2, slot=1), (-.78, 0, -3.4))
    for i in range(31): kerb.join(box(1.38, .012, .57, slot=1), (-.78, .13, 5.4 - .588 * i))
    s.mesh("Pavement_L", kerb, ["Concrete", "TrimDark"], (-2.75, 0, 0))
    s.instance("Pavement_L", "Pavement_R", (3.45, 0, -3.4 * 2), (0, 180, 0))
    line = Mesh()
    for i in range(7): line.join(box(.38, .004, 1.9), (-1.9 + .62 * i, .032, -5.2))
    s.mesh("Crossing", line, "PaintWhite")
    lid = lathe([(0, 0), (.33, 0), (.33, .012), (.31, .014), (.30, .008), (0, .008)], 48)
    for k in range(1, 5, 2):
        for a in range(4 + 5 * k): lid.join(box(.03, .006, .03), ((.045 + .055 * k) * cos(tau * a / (4 + 5 * k)), .008, (.045 + .055 * k) * sin(tau * a / (4 + 5 * k))), (0, -360 * a / (4 + 5 * k), 0))
    s.mesh("Manhole", lid, "TrimDark", (.75, .012, 1.9))

    # Buildings on both sides.
    walls = ["Concrete", "TrimDark", "TowerAmberWindow", "TowerCyanBeacon", "DarkGlass", "HotMagentaNeonSign", "Shutter", "TrimDark"]
    s.mesh("LeftCyberWall", facade(7, 10.5, 4, 3), walls, (-4.15, 0, 1.4), (0, 90, 0))
    s.mesh("LeftCyberWall_2", facade(7, 11.5, 4, 8), ["ConcreteWarm", *walls[1:5], "ElectricCyanPlasma", "Shutter", "TrimDark"], (-4.25, 0, -5.7), (0, 90, 0))
    s.instance("LeftCyberWall_2", "RightCyberWall", (4.85, 0, .2), (0, -90, 0))
    s.instance("LeftCyberWall", "RightCyberWall_2", (4.85, 0, -6.9), (0, -90, 0), (1, 1.1, 1))
    s.instance("LeftCyberWall", "LeftCyberWall_3", (-4.4, 0, -12.8), (0, 90, 0), (1, 1.25, 1))

    # Towers behind.
    side = ["TowerWall", "TowerAmberWindow", "TowerCyanBeacon", "TowerPink", "DarkGlass"]
    trim = ["TrimDark", "HotMagentaNeonSign"]
    for name, x, z, w, h, turn in (("CyberTower_Back", -1.6, -34, 7.5, 34, 8), ("CyberTower_L", -10.5, -25, 7, 27, -6), ("CyberTower_R", 8.2, -27, 7, 30, 12), ("CyberTower_FarR", 17, -36, 9, 38, 0), ("CyberTower_FarL", -19, -40, 9, 40, 0), ("CyberTower_Mid", 5.2, -46, 8, 44, 0)):
        place_tower(s, name, (x, 0, z), (w, h, w), turn, side, trim)
    s.mesh("HoloPanel", box(4.6, 7.5, .2, .03, 1), "CyberNeonMatrixTower", (-1.1, 13.5, -29.9), (0, 8, 0))

    # Lit torii across the street.
    gate, plaque = torii(4.6, 4.7, .20)
    s.mesh("NeoTokyoCyberTorii", half(gate), ["CrimsonCyberTorii", "CarbonTitaniumFrame", "Concrete", "BrushedAlleyChrome"], (.2, 0, -8.4))
    mirrored(s, "NeoTokyoCyberTorii", "x")
    s.mesh("ToriiPlaque", split(plaque, (2, 3))[0], ["CarbonTitaniumFrame", "AmberNeon"], (.2, 0, -8.4))
    glow = Mesh().join(tube([(x, 4.15 + 1.7 * .2 * abs(x / 3.5) ** 3, .16) for x in (-3.25 + 6.5 * i / 24 for i in range(25))], .018, 6))
    for e in (-1, 1): glow.join(tube([(e * 2.19, .75, .20), (e * 2.09, 3.98, .175)], .016, 6))
    s.mesh("ToriiNeon", glow, "HotMagentaNeonSign", (.2, 0, -8.4))

    # Heroes.
    s.mesh("KanedaHoloHoverBike", half(hover_bike(), 2), ["HoloPrismBikeShell", "CarbonTitaniumFrame", "ElectricCyanPlasma", "Seat", "SmokedGlass", "BrushedAlleyChrome", "TailLight"], (-1.35, .20, 1.15), (0, -38, -3))
    mirrored(s, "KanedaHoloHoverBike", "z")
    s.mesh("NeoTokyoRamenKiosk", ramen_stall(), ["DarkKioskSteel", "BrushedAlleyChrome", "StallWood", "WarmBulb", "MenuPaper", "NorenRed", "OffWhite", "ClearGlass", "HotMagentaNeonSign", "Broth"], (2.75, .02, -2.1), (0, -34, 0))
    a = -34 * pi / 180
    def stall(x, y, z): return (2.75 + x * cos(a) + z * sin(a), .02 + y, -2.1 - x * sin(a) + z * cos(a))
    s.mesh("RamenSign", neon_sign("ラーメン", .52, False), ["DarkKioskSteel", "HotMagentaNeonSign", "ElectricCyanPlasma", "SignFace"], stall(0, 3.12, .72), (0, -34, 0))
    s.mesh("Stool", stool(), ["BrushedAlleyChrome", "NorenRed"], stall(-1.1, 0, 1.35))
    for i, x in enumerate((-.35, .4, 1.15)): s.instance("Stool", f"Stool_{i+2}", stall(x, 0, 1.35 + .06 * (i % 2)))
    s.mesh("PaperLantern", paper_lantern(), ["LanternRed", "Seat", "Seat"], stall(-1.75, 2.52, 1.25), (0, -34, 0))
    for i, x in enumerate((-1.25, 1.25, 1.75)): s.instance("PaperLantern", f"PaperLantern_{i+2}", stall(x, 2.52, 1.25), (0, -34, 0))

    # Signs. The upright ones stick out from the walls.
    def sign(name, word, size, down, x, y, z, turn, letters, border, both=True):
        s.mesh(name, neon_sign(word, size, down, .14, both), ["TrimDark", letters, border, "SignFace"], (x, y, z), (0, turn, 0))
        if down:
            w = size * .73 + .25
            n = len(word) * size * .45
            for k, e in enumerate((-1, 1)): s.tool("object_add_primitive", kind="cylinder", name=f"{name}_Arm{k+1}", radius=.02, height=.5, segments=12, translation=[x + (-w if x < 0 else w), y + e * n, z], rotationDegrees=[0, 0, 90], material="TrimDark")
    sign("Sign_Hotel", "ホテル", .55, True, -3.3, 4.85, -2.9, 0, "ElectricCyanPlasma", "HotMagentaNeonSign")
    sign("Sign_Karaoke", "カラオケ", .52, True, -3.35, 5.85, -5.4, 0, "HotMagentaNeonSign", "AmberNeon")
    sign("Sign_Sake", "酒", .52, True, -3.4, 3.62, -.9, 0, "AmberNeon", "AmberNeon")
    sign("Sign_Tokyo", "東京", .75, True, 3.95, 5.7, -4.7, 0, "ElectricCyanPlasma", "GreenNeon")
    sign("Sign_Neon", "ネオン", .55, True, 3.95, 7.2, -8.2, 0, "GreenNeon", "HotMagentaNeonSign")
    sign("Sign_Tokyo2", "トーキョー", .5, False, -4.05, 3.35, -5.9, 90, "HotMagentaNeonSign", "ElectricCyanPlasma", False)
    s.instance("PaperLantern", "WallLantern_1", (-3.6, 2.9, -2.6), (0, 40, 0), 1.2)
    for i in range(4): s.instance("PaperLantern", f"WallLantern_{i+2}", (-3.6, 2.9, -3.4 - .8 * i), (0, 40, 0), 1.2)

    # Street clutter.
    s.mesh("VendingMachine", vending_machine(), ["CanRed", "PanelLight", "TrimDark", "CanRed", "CanBlue", "CanGreen"], (-3.65, .14, -.2), (0, 84, 0))
    s.instance("VendingMachine", "VendingMachine_2", (-3.65, .14, -1.25), (0, 90, 0))
    s.tool("material_assign", object="VendingMachine_2", material="OffWhite", slot=0)
    s.mesh("AirUnit", air_unit(), ["Shutter", "TrimDark"], (-4.05, 3.4, 2.6), (0, 90, 0))
    for i, (x, y, z, r) in enumerate(((-4.05, 5.3, .6, 90), (-4.05, 5.2, 2.7, 90), (-4.15, 4.1, -3.6, 90), (-4.15, 7.2, -5.2, 90), (4.75, 4.0, -2.6, -90), (4.75, 6.2, -5.4, -90), (4.75, 5.9, -.8, -90), (-4.05, 7.3, .8, 90))): s.instance("AirUnit", f"AirUnit_{i+2}", (x, y, z), (0, r, 0))
    crate = Mesh()
    for y in range(4):
        for r in range(4): crate.join(box(.40 if r % 2 == 0 else .30, .055, .012, .003, 1), (0, .012 + .075 * y, .15 if r % 2 == 0 else .20), (0, 0, 0)) if r == 0 else crate.join(box(.40 if r % 2 == 0 else .30, .055, .012), rotate((0, .012 + .075 * y, .15 if r % 2 == 0 else .20), (0, 90 * r, 0)), (0, 90 * r, 0))
    for x in (-1, 1):
        for z in (-1, 1): crate.join(box(.025, .30, .025), (x * .19, 0, z * .14))
    crate.join(box(.39, .012, .29))
    s.mesh("BeerCrate", crate, "Crate", (4.15, .13, .55), (0, 20, 0))
    for i, (x, y, z, r) in enumerate(((4.17, .44, .53, 28), (4.1, .13, 1.05, -8), (-3.3, .14, 1.5, 70), (-3.3, .45, 1.52, 82), (-3.35, .14, 2.05, 95))): s.instance("BeerCrate", f"BeerCrate_{i+2}", (x, y, z), (0, r, 0))
    bag = sphere(.27, 28, 18).bend(lambda x, y, z: (x * (1 + .16 * fbm(x * 9, y * 5, z * 9)) * (1 - .55 * smoothstep(.12, .27, y)), max(-.19, y * 1.1) + .19, z * (1 + .16 * fbm(z * 9, y * 5, x * 9)) * (1 - .55 * smoothstep(.12, .27, y))))
    s.mesh("RubbishBag", bag, "BagBlack", (-3.4, .14, 2.75))
    for i, (x, z, k) in enumerate(((-3.6, 3.2, 1.1), (4.3, 1.75, 1), (4.0, 2.05, .8))): s.instance("RubbishBag", f"RubbishBag_{i+2}", (x, .13, z), (0, 95 * i, 0), k)
    cone = Mesh().join(box(.34, .03, .34, .01, 1, 0)).join(lathe([(.135, .03), (.10, .22)], 28, 1)).join(lathe([(.10, .22), (.075, .36)], 28, 2)).join(lathe([(.075, .36), (.03, .60), (.022, .61), (0, .61)], 28, 1))
    s.material("AmberCone", (.8, .2, .03), .5)
    s.mesh("TrafficCone", cone, ["Rubber", "AmberCone", "OffWhite"], (-2.35, .02, -1.9))
    s.instance("TrafficCone", "TrafficCone_2", (-2.3, .02, -2.7), (0, 30, 0))
    spans = [((-4.1, 6.4 + .3 * i, -1.2 - 1.5 * i), (4.8, 6.0 + .45 * (i % 3), -2.2 - 1.3 * i), .35 + .15 * (i % 3)) for i in range(6)]
    spans += [((-4.1, 6.3, 1.5 + .05 * i), (-4.1, 6.1, -9 + .1 * i), .2 + .08 * i) for i in range(3)] + [(stall(-1.6, 2.6, -.8), (4.8, 4.2, -4.2), .2), ((-3.6, 2.95, -2.2), (-3.6, 2.95, -7), .05)]
    s.mesh("OverheadCables", cables(spans), "Rubber")
    s.mesh("RainStreaks", rain(9, 7, 9, 370, 2), "RainStreak", (0, 0, -1.8))
    s.modifier("RainStreaks", "array", count=2, offset=[.37, .2, -6.0])

    s.tool("environment_set", preset="cosmicNebula", backgroundColor=[.002, .004, .012], exposureStops=-.1, ambientIntensity=.10, hdriRotationDegrees=140, hdriBackgroundBlur=.3, hdriVisibleInBackground=True)
    def lamp(name, spot, color, power, reach, shadow=True): s.tool("object_add_light", name=name, kind="point", position=list(spot), color=color, intensity=power, range=reach, castsShadows=shadow)
    lamp("BikeRepulsorGlow", (-1.35, .12, 1.15), [.14, .85, 1], .7, 4, False)
    lamp("KioskMagentaGlow", stall(0, 3.1, 1.6), [1, .2, .6], 9, 10)
    lamp("WarmRamenCounterGlow", stall(0, 1.9, .1), [1, .62, .26], 9, 7)
    lamp("ToriiAmberAccent", (.2, 2.6, -6.6), [1, .45, .2], 14, 11, False)
    lamp("HotelSignGlow", (-2.5, 4.4, -2.2), [.2, .8, 1], 12, 9)
    lamp("KaraokeGlow", (-2.6, 5, -4), [1, .2, .55], 12, 9, False)
    lamp("VendingGlow", (-2.9, 1.3, -.6), [.8, .92, 1], 3.5, 5, False)
    s.tool("add_area_light", name="AlleyCyanKey", position=[-2.4, 4.6, 5.0], target=[-1.0, .6, .8], color=[.45, .75, 1], intensity=9, width=2.2, height=1.4, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="cyberNoir", filmGrain=.03, anamorphicGlare=.10, chromaticAberration=0, vignetteIntensity=.28, bloomIntensity=.35)
    s.tool("configure_atmosphere", fogDensity=.022, fogColor=[.07, .07, .15], fogHeightFalloff=.06, fogBaseHeight=1, fogStartDistance=7, fogMaxOpacity=.7)
    s.tool("object_add_camera", name="CyberAlleyHeroCam", position=[-.2, 1.45, 5.7], target=[.25, 1.95, -3.5], focalLengthMM=23, setActive=True)
    s.fstop, s.focus = 0, 5
