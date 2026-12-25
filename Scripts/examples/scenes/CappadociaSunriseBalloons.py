"""Five silk balloons at sunrise over a valley of banded tuff, fairy chimneys with cave houses,
and a river lined with poplars."""
from scenes.parts_ancient import *


def bed(z): return 1.2 * sin(z * .11 + .6) + .8 * sin(z * .047) - .25


def land(x, z):
    d = abs(x - bed(z))
    side = smoothstep(3.0, 22, d)
    gully = ridged(x * .075 + 4, z * .075, 0, 5, 11)
    fold = .5 + .5 * sin(z * .55 + 2.2 * noise(x * .1, z * .1, 0, 4) + x * .12)
    h = 8.6 * side * (.45 + .75 * gully) - 1.4 * side * fold + .5 * fbm(x * .2, z * .2, 0, 4, 2) * min(1, d * .15)
    table = 7.4 + .8 * noise(x * .05, z * .05, 0, 8)
    if h > table: h = table + (h - table) * .22
    return h - .75 * smoothstep(3.4, 1.6, d) + .22


def build(s):
    s.base(drop=["CappadociaRiver", "MesaLeft_FG", "MesaRight_FG", "FairyChimney_C", "DistantPlateau_L", "DistantPlateau_R",
                 "HeroCrimsonBalloon", "SapphireMidBalloon", "AmberSunriseBalloon", "EmeraldValleyBalloon", "HorizonCrimsonBalloon"],
           change={"CanyonSunriseRiver": dict(baseColor=[.02, .06, .07, 1], surfacePattern="none"),
                   "AnatoliaSandstone": dict(baseColor=[.58, .34, .22, 1], surfacePattern="venetianPlaster", patternScale=.8, roughness=.92),
                   "SilkCrimsonSSS": dict(surfacePattern="none", baseColor=[.72, .05, .06, 1], roughness=.5, doubleSided=True),
                   "SilkSapphireSSS": dict(surfacePattern="none", baseColor=[.05, .20, .62, 1], roughness=.5, doubleSided=True),
                   "SilkAmberGoldSSS": dict(surfacePattern="none", baseColor=[.90, .46, .05, 1], roughness=.5, doubleSided=True),
                   "SilkEmeraldSSS": dict(baseColor=[.04, .40, .26, 1], roughness=.5, doubleSided=True),
                   "WickerAndGoldTrim": dict(baseColor=[.50, .30, .13, 1], metallic=0.0, roughness=.75, surfacePattern="wovenRattan", patternScale=6.0),
                   "PropaneBurnerFlame": dict(emissive=[9.0, 4.0, .8]),
                   "CappadociaDawnKey": dict(position=[-20, 12, -48], target=[0, 5, -14], intensity=6.5, color=[1, .62, .34]),
                   "HeroBurnerGlow": dict(position=[-2.6, 8.2, -9.5], intensity=40.0, range=9.0),
                   "SapphireBurnerGlow": dict(position=[6.6, 11.6, -15.5], intensity=30.0, range=8.0),
                   "CappadociaHeroCam": dict(position=[1.2, 3.4, 11.4], target=[.3, 7.7, -14])})
    # The sun in the sky stands near the left edge of the picture, and the key light comes from the same place.
    s.tool("environment_set", hdriRotationDegrees=float(__import__("os").environ.get("ROT", 112)), ambientIntensity=.5)
    s.tool("object_add_light", name="Sky Fill", kind="directional", position=[8, 14, 20], target=[0, 6, -14], color=[1, .80, .74], intensity=1.3, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", anamorphicGlare=.15, chromaticAberration=.05, vignetteIntensity=.2)
    s.tool("configure_atmosphere", fogDensity=.010, fogColor=[.72, .46, .36], fogHeightFalloff=.09, fogBaseHeight=1.5, fogStartDistance=18.0, fogMaxOpacity=.75)
    s.material("TuffCream", (.64, .45, .32), .92, surfacePattern="venetianPlaster", patternScale=.9)
    s.material("TuffRose", (.50, .26, .18), .92, surfacePattern="venetianPlaster", patternScale=.7)
    s.material("CapRock", (.22, .14, .11), .9, surfacePattern="venetianPlaster", patternScale=2.0)
    s.material("SilkCream", (.86, .74, .54), .5, subsurface=.8, subsurfaceColor=[1, .8, .5], doubleSided=True)
    s.material("SilkPlum", (.26, .04, .12), .5, subsurface=.8, subsurfaceColor=[.9, .2, .3], doubleSided=True)
    s.material("Leather", (.13, .06, .03), .55)
    s.material("Steel", (.6, .6, .62), .3, 1.0)
    s.material("Rope", (.30, .22, .13), .9)
    s.material("Skin", (.48, .27, .18), .6)
    s.material("CoatBlue", (.05, .10, .20), .85)
    s.material("CoatSand", (.50, .36, .20), .85)
    s.material("DarkInside", (.035, .02, .015), .95)
    s.material("OldWood", (.20, .11, .06), .85)
    s.material("PoplarBark", (.25, .20, .15), .9)
    s.material("PoplarLight", (.30, .33, .06), .55, doubleSided=True)
    s.material("PoplarDark", (.13, .19, .04), .6, doubleSided=True)
    s.material("DryGrass", (.42, .33, .12), .75, doubleSided=True)
    tuff = ["AnatoliaSandstone", "TuffCream", "TuffRose"]

    s.mesh("MesaLeft_FG", heightfield(74, 74, lambda x, z: land(x, z - 24), 88, 88), tuff[0], (0, 0, -24))
    s.modifier("MesaLeft_FG", "subdivide", levels=1); s.modifier("MesaLeft_FG", "displace", strength=.42, noiseScale=1.1, octaves=6, seed=12)
    s.mesh("CappadociaRiver", water(26, 74, .012, 1.6, 40), "CanyonSunriseRiver", (0, -.02, -24))

    s.mesh("FairyChimney_C", chimney(6.0, 1.7, 3), [tuff[1], "CapRock", tuff[2], tuff[0]], (4.9, land(4.9, -13) - .6, -13))
    s.modifier("FairyChimney_C", "subdivide", levels=1); s.modifier("FairyChimney_C", "displace", strength=.24, noiseScale=2.4, octaves=5, seed=3)
    s.mesh("FairyChimney_Slim", chimney(5.2, 1.05, 8), [tuff[0], "CapRock", tuff[2], tuff[1]], (7.2, land(7.2, -12) - .4, -12))
    s.modifier("FairyChimney_Slim", "subdivide", levels=1); s.modifier("FairyChimney_Slim", "displace", strength=.24, noiseScale=2.4, octaves=5, seed=6)
    s.mesh("FairyChimney_Bare", chimney(4.6, 1.8, 14, False), [tuff[0], "CapRock", tuff[2], tuff[1]], (-6.0, land(-6.0, -8) - .5, -8))
    s.modifier("FairyChimney_Bare", "subdivide", levels=1); s.modifier("FairyChimney_Bare", "displace", strength=.24, noiseScale=2.4, octaves=5, seed=7)
    kinds = ("FairyChimney_C", "FairyChimney_Slim", "FairyChimney_Bare")
    for i, (kind, x, z, k, turn) in enumerate(((2, 9.6, -13.5, 1.25, 40), (0, 11.8, -17, 1.2, 100), (1, 6.6, -16.5, 1.2, 200), (1, -8.3, -9.4, 1.05, 60), (0, -9.8, -12.6, 1.0, 160), (1, -7.0, -13.5, .9, 90), (2, -11.6, -7.0, 1.2, 210),
                                              (0, -5.6, -21, .95, 20), (1, -7.3, -23, 1.0, 300), (2, 5.8, -26, 1.0, 10), (0, 8.2, -28, 1.1, 250), (1, 4.6, -33, 1.0, 130), (0, -7.0, -34, 1.2, 10), (1, -4.9, -30, .8, 10), (2, 13.6, -11, 1.3, 170))):
        s.instance(kinds[kind], f"FairyChimney_{i + 1}", (x, land(x, z) - .9 * k, z), (0, turn, 0), k)
    s.mesh("CaveWindow_1", cave_window(.42, .62), [tuff[1], "DarkInside", "OldWood"], (0, -50, 0))
    s.mesh("CaveDoor_1", cave_window(.6, 1.15, True), [tuff[1], "DarkInside", "OldWood"], (0, -50, 0))
    s.place("CaveDoor_1", (4.55, land(4.9, -13) - .15, -11.25), (-12, -12, 0)); s.place("CaveWindow_1", (4.15, land(4.9, -13) + 1.9, -11.75), (-14, -28, 0))
    for i, (x, y, z, a, t) in enumerate(((5.35, 2.2, -11.72, 18, -14), (4.75, 3.35, -12.0, -5, -12))): s.instance("CaveWindow_1", f"CaveWindow_{i + 2}", (x, land(4.9, -13) + y, z), (t, a, 0), .9 - .15 * i)
    base = land(-6, -8)
    s.instance("CaveDoor_1", "CaveDoor_2", (-5.35, base - .1, -6.35), (-14, 22, 0), 1.05)
    for i, (x, y, z, a, k) in enumerate(((-6.3, 1.25, -6.45, -10, 1), (-5.45, 2.1, -6.75, 20, .9), (-6.15, 2.55, -6.85, -5, .75))): s.instance("CaveWindow_1", f"CaveWindow_{i + 4}", (x, base + y, z), (-16, a, 0), k)

    s.mesh("DistantPlateau_L", cliff(70, 17, 6, 74, 26, .5, 5.0), tuff[2], (-26, -2, -66), (0, 16, 0)); s.modifier("DistantPlateau_L", "subdivide", levels=1); s.modifier("DistantPlateau_L", "displace", strength=1.3, noiseScale=.45, octaves=6, seed=2)
    s.instance("DistantPlateau_L", "DistantPlateau_R", (34, -3, -72), (0, -14, 0), (1, 1.05, 1))

    s.mesh("Poplar_1", cypress(4.6, .48, 7, 2200, .26), ["PoplarBark", "PoplarLight", "PoplarDark"], (-3.9, land(-3.9, -6), -6))
    rng = random.Random(6)
    for i in range(34):
        z = rng.uniform(-40, -4)
        x = bed(z) + rng.choice((-1, 1)) * rng.uniform(3.1, 5.4)
        s.instance("Poplar_1", f"Poplar_{i + 2}", (x, land(x, z) - .1, z), (0, rng.uniform(0, 360), 0), (.9 * rng.uniform(.7, 1.1), rng.uniform(.5, 1.0), .9))
    s.mesh("RiverBush_1", bush(.55, 3, 520, .11, .8), ["PoplarBark", "PoplarLight", "PoplarDark"], (-4.4, land(-4.4, 2), 2))
    s.mesh("GrassTuft_1", grass(1.1, 1.1, 170, .3, 5), ["DryGrass", "PoplarLight"], (-3.6, land(-3.6, 5) - .03, 5))
    s.mesh("Boulder_1", rock(.45, 4, 14), tuff[1], (3.6, land(3.6, 4.5), 4.5))
    for i in range(170):
        z = rng.uniform(-22, 8)
        x = bed(z) + rng.choice((-1, 1)) * (2.7 + rng.random() ** 1.2 * 11)
        kind = ("RiverBush_1", "GrassTuft_1", "GrassTuft_1", "Boulder_1")[i % 4]
        s.instance(kind, f"{kind[:-2]}_{i + 2}", (x, land(x, z) - .04, z), (0, rng.uniform(0, 360), 0), rng.uniform(.5, 1.2) * (rng.choice((.25, .5, .9)) if kind == "Boulder_1" else 1))

    def zigzag(g, t):
        if t < .10 or t > .93: return 1
        wave = abs(g % 6 - 3) / 3
        band = (t * 5.0 - wave * .55) % 1.0
        return 2 if band < .22 else 1 if band < .42 else 0
    def panels(g, t):
        if t < .12 or .60 < t < .68: return 1
        if t > .9: return 2
        return (0, 0, 1, 2)[(g + int(t * 11)) % 4] if t > .68 or t < .3 else (0, 2)[g // 2 % 2]
    s.mesh("HeroCrimsonBalloon", envelope(2.9, 24, 26, zigzag), ["SilkCrimsonSSS", "SilkCream", "SilkAmberGoldSSS", "Leather"], (-2.6, 7.2, -9.5))
    s.mesh("SapphireMidBalloon", envelope(2.9, 24, 22, panels), ["SilkSapphireSSS", "SilkCream", "SilkAmberGoldSSS", "Leather"], (6.6, 10.4, -15.5), (0, 20, 0), .86)
    parts = ["WickerAndGoldTrim", "Leather", "Steel", "PropaneBurnerFlame", "Rope", "SilkPlum", "Skin", "CoatBlue", "CoatSand"]
    s.mesh("HeroCrimsonBalloon_Basket", gondola(2.9), parts, (-2.6, 7.2, -9.5), (0, 14, 0))
    s.instance("HeroCrimsonBalloon_Basket", "SapphireMidBalloon_Basket", (6.6, 10.4, -15.5), (0, -30, 0), .86)
    for i, (name, src, at, k, silks) in enumerate((("AmberSunriseBalloon", 1, (-11.5, 12.6, -24), .86, ("SilkAmberGoldSSS", "SilkCrimsonSSS", "SilkCream")), ("EmeraldValleyBalloon", 0, (2.4, 12.4, -34), .84, ("SilkEmeraldSSS", "SilkCream", "SilkAmberGoldSSS")),
                                                   ("HorizonCrimsonBalloon", 1, (17, 11.6, -38), .8, ("SilkCrimsonSSS", "SilkPlum", "SilkCream")), ("FarBalloon", 0, (-9, 9.4, -52), .85, ("SilkPlum", "SilkAmberGoldSSS", "SilkCream")))):
        s.instance(("HeroCrimsonBalloon", "SapphireMidBalloon")[src], name, at, (0, 35 * i, 0), k)
        for slot, silk in enumerate(silks): s.tool("material_assign", object=name, material=silk, slot=slot)
        s.instance("HeroCrimsonBalloon_Basket", f"{name}_Basket", at, (0, 60 * i, 0), k)
