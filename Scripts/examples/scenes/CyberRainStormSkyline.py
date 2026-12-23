"""A maglev train crosses a flooded boulevard in the rain, under a neon skyline, with a hover bike and a ramen stall in front."""
from kit import *
from scenes.parts_japan import *
from scenes.parts_japan_city import *

LENGTH = 17.0


def train():
    """A quarter of the train: +X and +Z. Mirror it. Its underside is near Y = 0.
    Slots: 0 hull, 1 dark glass, 2 lit window, 3 neon, 4 dark."""
    m, l, sides = Mesh(), LENGTH / 2, 24
    def section(x):
        t = smoothstep(l - 3.6, l, x)
        nose = sqrt(max(0, 1 - ((x - (l - 3.6)) / 3.6) ** 2.6)) if x > l - 3.6 else 1
        h, w, y = 1.12 * lerp(.16, 1, nose), 1.18 * lerp(.10, 1, nose ** .8), lerp(1.25, .62, t ** 1.5)
        return [(x, y + h * abs(sin(a)) ** .62 * (1 if sin(a) >= 0 else -1), w * abs(cos(a)) ** .62) for a in (pi * (i / sides - .5) for i in range(sides + 1))]
    xs = [0]
    while xs[-1] < l - 3.6: xs += [xs[-1] + .12, xs[-1] + 1.28, xs[-1] + 1.40]
    last = xs[-1]
    xs += [last + (l - last) * (i / 14) ** .8 for i in range(1, 15)]
    rows = [section(min(x, l)) for x in xs]
    m.grid(rows, slot=0)
    for k, f in enumerate(m.faces):
        c = mul(add(m.points[f[0]], m.points[f[2]]), .5)
        band = k % sides
        if c[0] < last and 13 <= band <= 17 and k // sides % 3 == 1: m.slots[k] = 2
        elif c[0] > last + 1.0 and 14 <= band <= 18 and c[0] < l - .5: m.slots[k] = 1
        elif band in (5, 6): m.slots[k] = 4
    def along(i, out): return [add(r[i], (0, 0, out)) for r in rows]
    m.join(tube(along(11, .012), .022, 6, 3)).join(tube(along(20, .0), .016, 6, 3))
    for n, x in enumerate(xs[1:-14:3]):
        for i in range(4):
            if (i * 7 + n * 5) % 9 > 6: continue
            seat = [section(x + .10 + .29 * i + .055 * k)[13:16] for k in range(5)]
            m.grid([[add(p, (0, 0, .010)) for p in row[:2]] + [add(mix(row[1], row[2], .35 if k in (0, 4) else .75), (0, 0, .010))] for k, row in enumerate(seat)], slot=4)
        m.grid([[add(p, (0, .004, .008)) for p in section(q)[16:19]] for q in (x + .60, x + .635)], slot=4)
    for x in xs[2:-14:3]:
        m.join(tube([add(p, (0, 0, .004)) for p in section(x)[2:23]], .012, 5, 4))
    for i in range(4): m.join(box(1.6, .10, .9, .02, 1, 4), (1.1 + 2.0 * i, 2.34, 0))
    m.join(loft([(l - .95, .70, .03, .02), (l - .60, .62, .05, .10), (l - .30, .56, .02, .05)], 3, 12), (0, .0, .30))
    return m.join(box(l - 2.2, .34, .30, .03, 1, 4), ((l - 2.2) / 2, .0, .62))


def pylon(height=3.4):
    """Slots: 0 concrete, 1 metal, 2 neon."""
    m = Mesh().join(box(2.2, .35, 1.7, .06, 2)).join(box(1.7, .18, 1.3, .04, 2), (0, .35, 0))
    for z in (-1, 1): m.join(sweep([(0, .5, z * .30), (0, height * .55, z * .34), (0, height * .82, z * .60), (0, height, z * .95)], rect(.42, .74, .05, -.37), up=(1, 0, 0)))
    m.join(box(.9, .5, .7, .04, 2), (0, .5, 0)).join(box(.7, .24, 2.4, .04, 2), (0, height - .10, 0))
    for z in (-1, 1): m.join(tube([(.0, .7, z * .60), (0, height * .55, z * .58), (0, height * .80, z * .84)], .022, 6, 2))
    for y in (1.0, 1.7): m.join(box(.98, .07, .92, .01, 1, 1), (0, y, 0))
    return m


def truss_tower(height=12.0, w=1.7):
    """Slots: 0 steel, 1 neon."""
    m, n = Mesh(), 7
    step = height / n
    for x in (-1, 1):
        for z in (-1, 1): m.join(box(.16, height, .16), (x * w / 2, 0, z * w / 2)).join(box(.5, .4, .5, .03, 1), (x * w / 2, 0, z * w / 2))
    for q in range(4):
        side = Mesh()
        for i in range(n):
            side.join(box(w, .09, .09), (0, step * (i + 1) - .09, w / 2))
            for e in (-1, 1): side.join(tube([(-e * w / 2, step * i, w / 2), (e * w / 2, step * (i + 1), w / 2)], .035, 5))
        m.join(side, rot=(0, 90 * q, 0))
    m.join(box(w + 1.0, .06, w + 1.0), (0, height, 0)).join(box(w * .7, .8, w * .7, .03, 1), (0, height, 0)).join(cylinder(.05, 2.6, 10, .015), (0, height + .8, 0)).join(sphere(.09, 12, 8, 1), (0, height + 3.4, 0))
    for y in (.9, 1.6): m.join(torus(.35, .03, 20, 6), (0, height + y, 0))
    for y in (.45, .9):
        for q in range(4): m.join(tube([(-w / 2 - .5, height + y, w / 2 + .5), (w / 2 + .5, height + y, w / 2 + .5)], .02, 6), rot=(0, 90 * q, 0))
    return m


def screen(w=5.2, h=3.0):
    """A billboard facing +Z, centred. Slots: 0 frame, 1 screen, 2 neon."""
    m = Mesh().join(box(w, h, .35, .03, 1), (0, -h / 2, 0)).join(box(w - .3, h - .3, .02, slot=1), (0, -h / 2 + .15, .18))
    for y in (-1, 1): m.join(tube([(-w / 2 + .08, y * (h / 2 - .07), .20), (w / 2 - .08, y * (h / 2 - .07), .20)], .03, 6, 2))
    for x in (-1, 1): m.join(tube([(x * (w / 2 - .07), -h / 2 + .08, .20), (x * (w / 2 - .07), h / 2 - .08, .20)], .03, 6, 2))
    for i in range(4):
        x = -w / 2 + w * (i + .5) / 4
        m.join(tube([(x, -h / 2, .1), (x, -h / 2 - .25, .55)], .025, 6)).join(box(.30, .10, .16, .01, 1), (x, -h / 2 - .32, .55), (-40, 0, 0))
    return m


def street_lamp():
    """Leans over the road along +X. Slots: 0 steel, 1 light, 2 neon."""
    m = lathe([(0, 0), (.16, 0), (.16, .5), (.10, .6), (.07, 5.6), (0, 5.6)], 16)
    m.join(tube(curve([(0, 5.5, 0), (.25, 5.95, 0), (1.0, 6.15, 0), (1.7, 6.1, 0)], 5), .045, 8))
    return m.join(box(.95, .09, .26, .03, 2), (1.75, 6.04, 0)).join(box(.80, .012, .18, slot=1), (1.75, 6.03, 0)).join(tube([(.085, 1.0, 0), (.075, 4.6, 0)], .014, 6, 2))


def build(s):
    s.base(drop=["object_add_primitive", "object_add_cyber_monorail", "object_add_holo_billboard_tower", "scene_create_neon_skyline", "object_add_hover_bike", "object_add_cyber_kiosk",
                 "environment_set", "object_add_light", "configure_atmosphere", "configure_post_process", "CyberStormCam"],
           change={"CyberSkylineRainGlass": dict(patternScale=1.0),
                   "TitaniumHexArmor": dict(patternScale=5, baseColor=[.42, .47, .55, 1], roughness=.3),
                   "WetMirrorAsphalt": dict(baseColor=[.02, .023, .03, 1], surfacePattern="none", roughness=.4, clearcoat=.5, clearcoatRoughness=.16, metallic=0),
                   "DarkTrussSteel": dict(patternScale=9, baseColor=[.05, .06, .08, 1]),
                   "TintedCockpitGlass": dict(baseColor=[.015, .03, .05, 1]),
                   "NeonCyanMaglev": dict(emissive=[.25, 3.0, 3.8], emissiveStrength=1), "NeonMagentaBeacon": dict(emissive=[4.0, .3, 2.2], emissiveStrength=1),
                   "NeonAmberSign": dict(emissive=[3.6, 1.6, .28], emissiveStrength=1),
                   "HoloBillboardMatrix": dict(patternScale=1.6),
                   "PrismBikeShell": dict(patternScale=9, baseColor=[.30, .16, .62, 1], roughness=.2, metallic=.7)})
    s.material("Puddle", (.006, .008, .013), .02, clearcoat=1)
    s.material("Concrete", (.14, .15, .17), .8, surfacePattern="venetianPlaster", patternScale=1.5)
    s.material("TrimDark", (.045, .05, .06), .5, .4)
    s.material("CabinLight", (.8, .7, .5), .4, emissive=[1.0, .66, .32])
    s.material("Seat", (.03, .028, .03), .6)
    s.material("SmokedGlass", (.10, .16, .22), .03, transmission=.75, doubleSided=True)
    s.material("TailLight", (1, .1, .05), .4, emissive=[4, .15, .08])
    s.material("Chrome", (.8, .84, .88), .15, 1.0)
    s.material("StallWood", (.26, .12, .055), .5, surfacePattern="woodGrain", patternScale=7)
    s.material("WarmBulb", (1, .8, .5), .5, emissive=[3.2, 1.8, .65])
    s.material("MenuPaper", (.78, .66, .44), .85, emissive=[.10, .07, .035])
    s.material("NorenBlue", (.03, .07, .25), .85, doubleSided=True)
    s.material("OffWhite", (.8, .78, .72), .5)
    s.material("DarkGlass", (.03, .04, .055), .05)
    s.material("Broth", (.6, .3, .08), .15)
    s.material("LanternRed", (.7, .10, .05), .7, emissive=[1.5, .20, .07])
    s.material("SignFace", (.03, .03, .05), .25)
    s.material("TowerWall", (.03, .036, .055), .45, .3)
    s.material("TowerWarm", (.5, .3, .12), .4, emissive=[.80, .42, .13])
    s.material("TowerCool", (.05, .2, .28), .4, emissive=[.10, .55, .85])
    s.material("TowerPink", (.5, .12, .3), .4, emissive=[.85, .12, .5])
    s.material("LampWhite", (.9, .95, 1), .4, emissive=[4, 4.6, 5.2])
    s.material("PaintWhite", (.42, .43, .43), .6)
    s.material("PanelLight", (.8, .9, 1), .5, emissive=[1.0, 1.2, 1.35])
    s.material("CanRed", (.7, .05, .04), .3, .3)
    s.material("CanBlue", (.05, .2, .65), .3, .3)
    s.material("CanGreen", (.08, .45, .2), .3, .3)
    s.material("RainStreak", (.6, .75, .9), .2, emissive=[.13, .17, .24], doubleSided=True)

    # Boulevard with puddles, kerbs and markings.
    s.mesh("WetCyberPlaza", wet_ground(26, 34, 9, .022, 50, 56), "WetMirrorAsphalt", (0, 0, -5))
    s.modifier("WetCyberPlaza", "subdivide", levels=1)
    s.mesh("PlazaPuddles", box(26, .01, 34), "Puddle", (0, -.010, -5))
    s.mesh("FarGround", box(200, .02, 110), "WetMirrorAsphalt", (0, -.05, -70))
    rail = Mesh().join(box(.34, .16, 2.38, .04, 2))
    rail.join(tube([(0, .175, -1.17), (0, .175, 1.17)], .024, 8, 1))
    s.mesh("RoadNeonDividerL", rail, ["Concrete", "NeonCyanMaglev"], (-4.2, .02, 6.6))
    s.modifier("RoadNeonDividerL", "array", count=11, offset=[0, 0, -2.42])
    s.instance("RoadNeonDividerL", "RoadNeonDividerR", (4.2, .02, 6.6))
    s.tool("material_assign", object="RoadNeonDividerR", material="NeonMagentaBeacon", slot=1)
    dash = box(.14, .004, 1.7)
    s.mesh("LaneMarks", dash, "PaintWhite", (0, .028, 7.4))
    s.modifier("LaneMarks", "array", count=8, offset=[0, 0, -3.4])
    s.mesh("CrossingMarks", box(.42, .004, 2.2), "PaintWhite", (-3.5, .028, -2.6))
    s.modifier("CrossingMarks", "array", count=9, offset=[.875, 0, 0])

    # Maglev line.
    turn, a = -8, -8 * pi / 180
    def line(x, y, z=0): return (x * cos(a) + z * sin(a), y, -9.2 - x * sin(a) + z * cos(a))
    s.mesh("NeoExpressMonorail", train(), ["TitaniumHexArmor", "TintedCockpitGlass", "CabinLight", "NeonCyanMaglev", "TrimDark"], line(-1.2, 4.05), (0, turn, 0))
    mirrored(s, "NeoExpressMonorail", "x", "z")
    beam = Mesh().join(box(9.94, .62, .84, .05, 2)).join(box(9.94, .10, 1.24, .02, 1), (0, .56, 0))
    for z in (-1, 1):
        beam.join(tube([(-4.97, .30, z * .435), (4.97, .30, z * .435)], .022, 6, 1))
        for i in range(10): beam.join(box(.08, .5, .06, slot=2), (-4.5 + i, .06, z * .43))
    s.mesh("MaglevBeam", beam, ["Concrete", "NeonCyanMaglev", "TrimDark"], line(-20, 3.42), (0, turn, 0))
    for i in range(1, 6): s.instance("MaglevBeam", f"MaglevBeam_{i+1}", line(-20 + 10 * i, 3.42), (0, turn, 0))
    s.mesh("MaglevPylon", pylon(), ["Concrete", "TrimDark", "NeonMagentaBeacon"], line(-15, 0), (0, turn, 0))
    for i, x in enumerate((-5, 5, 15, 25)): s.instance("MaglevPylon", f"MaglevPylon_{i+2}", line(x, 0), (0, turn, 0))

    # Billboard towers.
    s.mesh("HoloTowerLeft", truss_tower(), ["DarkTrussSteel", "NeonMagentaBeacon"], (-9.6, 0, -15.5), (0, 24, 0))
    s.instance("HoloTowerLeft", "HoloTowerRight", (10.0, 0, -15.0), (0, -26, 0), (1, .95, 1))
    s.mesh("HoloScreenLeft", screen(), ["DarkTrussSteel", "HoloBillboardMatrix", "NeonMagentaBeacon"], (-9.1, 9.3, -14.4), (0, 24, 0))
    s.instance("HoloScreenLeft", "HoloScreenRight", (9.5, 8.9, -13.9), (0, -26, 0))
    s.tool("material_assign", object="HoloScreenRight", material="SignFace", slot=1)
    s.tool("material_assign", object="HoloScreenRight", material="NeonAmberSign", slot=2)
    s.mesh("ScreenLetters", lettering("トーキョー", .84, False, .05), "NeonAmberSign", (9.41, 8.9, -13.68), (0, -26, 0))

    # Skyline.
    side = ["TowerWall", "TowerWarm", "TowerCool", "TowerPink", "DarkGlass"]
    trim = ["TrimDark", "NeonMagentaBeacon"]
    rng = random.Random(73)
    for i in range(11):
        x = -31 + 6.2 * i + rng.uniform(-1, 1)
        z, w, h = -31 - 7 * (i % 3) + rng.uniform(-2, 2), rng.uniform(4.6, 6.4), rng.uniform(14, 25) + 5 * (i % 3)
        place_tower(s, f"NeoSkyline_{i+1:02d}", (x, 0, z), (w, h * .72, w), rng.uniform(-14, 14), side, trim)
        if i % 2: place_tower(s, f"NeoSkyline_{i+1:02d}_Top", (x, h * .72, z), (w * .62, h * .42, w * .62), rng.uniform(-10, 10), side, trim)
    for i, (x, y, z, w, h, r) in enumerate(((-15.8, 9, -28, 2.6, 9, 8), (3.4, 10.5, -28.5, 2.4, 8, -4), (19.5, 9, -28, 2.8, 10, -10))):
        s.mesh(f"RainGlassPanel_{i+1}", box(w, h, .3, .04, 1), "CyberSkylineRainGlass", (x, y - 3, z), (0, r, 0))
    s.mesh("SkylineSign", neon_sign("ネオン", 1.5, True, .4), ["TrimDark", "NeonCyanMaglev", "NeonMagentaBeacon", "SignFace"], (-3.6, 13.4, -27), (0, 6, 0))

    # In front: racer, stall, lamps and a drinks machine.
    s.mesh("RainRunnerBike", half(hover_bike(), 2), ["PrismBikeShell", "TitaniumHexArmor", "NeonCyanMaglev", "Seat", "SmokedGlass", "Chrome", "TailLight"], (-1.6, .24, 5.1), (0, -34, -2), (1.1,) * 3)
    mirrored(s, "RainRunnerBike", "z")
    b = -42 * pi / 180
    def stall(x, y, z): return (6.3 + x * cos(b) + z * sin(b), .03 + y, -1.2 - x * sin(b) + z * cos(b))
    s.mesh("StormRamenStall", ramen_stall(), ["DarkTrussSteel", "Chrome", "StallWood", "WarmBulb", "MenuPaper", "NorenBlue", "OffWhite", "DarkGlass", "NeonAmberSign", "Broth"], stall(0, 0, 0), (0, -42, 0))
    s.mesh("StallSign", neon_sign("ラーメン", .5, False), ["DarkTrussSteel", "NeonAmberSign", "NeonMagentaBeacon", "SignFace"], stall(0, 3.1, .72), (0, -42, 0))
    s.mesh("Stool", stool(), ["Chrome", "NorenBlue"], stall(-1.1, 0, 1.35))
    for i, x in enumerate((-.35, .4, 1.15)): s.instance("Stool", f"Stool_{i+2}", stall(x, 0, 1.35 + .06 * (i % 2)))
    s.mesh("PaperLantern", paper_lantern(), ["LanternRed", "Seat", "Seat"], stall(-1.75, 2.52, 1.25), (0, -42, 0))
    for i, x in enumerate((-1.25, 1.25, 1.75)): s.instance("PaperLantern", f"PaperLantern_{i+2}", stall(x, 2.52, 1.25), (0, -42, 0))
    s.mesh("VendingMachine", vending_machine(), ["CanBlue", "PanelLight", "TrimDark", "CanRed", "CanBlue", "CanGreen"], (-6.6, .03, 1.6), (0, 44, 0))
    s.mesh("StreetLamp", street_lamp(), ["TrimDark", "LampWhite", "NeonCyanMaglev"], (-5.6, 0, -.6))
    for i, (x, z, r) in enumerate(((-5.6, -14, 0), (5.6, -4.6, 180), (5.6, -14, 180), (-5.6, -22, 0), (5.6, -22, 180))): s.instance("StreetLamp", f"StreetLamp_{i+2}", (x, 0, z), (0, r, 0))
    s.mesh("RainStreaks", rain(16, 11, 10, 460, 2, long=.5), "RainStreak", (0, 0, 1))
    s.modifier("RainStreaks", "array", count=3, offset=[.57, .3, -8.0])

    s.tool("environment_set", preset="cyberRainStorm", backgroundColor=[.04, .04, .14], exposureStops=-.1, ambientIntensity=.24, hdriRotationDegrees=14, hdriBackgroundBlur=0, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="StormCyanRim", kind="directional", position=[-20, 14, -16], target=[0, 4, -8], color=[.3, .75, 1], intensity=1.6, castsShadows=True)
    s.tool("add_area_light", name="BikeCyanKey", position=[-4.2, 4.2, 9.5], target=[-1.6, .8, 5.1], color=[.55, .82, 1], intensity=9, width=2.2, height=1.4, castsShadows=True)
    s.tool("add_area_light", name="TrainKey", position=[-7, 9, 3], target=[-1, 5, -9], color=[.72, .5, 1], intensity=34, width=4, height=2.5, castsShadows=True)
    s.tool("object_add_light", name="KioskAmberFill", kind="point", position=list(stall(0, 1.9, .1)), color=[1, .62, .26], intensity=9, range=8, castsShadows=True)
    s.tool("object_add_light", name="StallSignGlow", kind="point", position=list(stall(0, 3.0, 1.7)), color=[1, .5, .2], intensity=9, range=9, castsShadows=False)
    s.tool("object_add_light", name="MonorailMagentaGlow", kind="point", position=[-3, 2.6, -6.6], color=[1, .2, .7], intensity=26, range=16, castsShadows=False)
    s.tool("object_add_light", name="VendingGlow", kind="point", position=[-5.6, 1.4, 2.6], color=[.8, .92, 1], intensity=3, range=5, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="cyberNoir", filmGrain=.03, anamorphicGlare=.10, chromaticAberration=0, vignetteIntensity=.26, bloomIntensity=.35)
    s.tool("configure_atmosphere", fogDensity=.016, fogColor=[.09, .09, .20], fogHeightFalloff=.05, fogBaseHeight=1, fogStartDistance=14, fogMaxOpacity=.62)
    s.tool("object_add_camera", name="CyberStormCam", position=[.15, 2.1, 11.6], target=[.25, 4.0, -14], focalLengthMM=25, setActive=True)
    s.fstop = 0
