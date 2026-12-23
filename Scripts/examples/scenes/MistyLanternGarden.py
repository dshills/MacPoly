"""Twilight over a garden pond: a glowing stone lantern, stepping stones and torii gates that fade into the mist."""
from kit import *
from scenes.parts_japan import *


def ground(x, z):
    near = 1 - hypot((x + 3.1) / 2.9, (z - 1.6) / 2.7)
    left = 1 - hypot((x + 5.6) / 3.9, (z + 5.4) / 3.6)
    right = 1 - hypot((x - 5.6) / 3.8, (z + 4.6) / 4.2)
    corner = 1 - hypot((x - 4.2) / 2.3, (z - 3.4) / 2.2)
    h = max(-.6, 1.1 * min(.34, max(near, left, right, corner * .8)))
    return h + .07 * fbm(x * 1.1, z * 1.1, 0, 3) * smoothstep(-.25, .25, h)


def build(s):
    s.spp = 700
    s.base(drop=["object_add_primitive", "object_add_rounded_box", "object_add_procedural_tree", "object_add_terrain", "environment_set", "configure_atmosphere",
                 "LanternWarmGlow", "MoonRimKey", "GardenHeroCam", "configure_post_process"],
           change={"TwilightWater": dict(baseColor=[.012, .03, .05, 1]),
                   "VermilionLacquer": dict(baseColor=[.55, .05, .025, 1], roughness=.5, clearcoat=.1),
                   "MossyGranite": dict(baseColor=[.27, .28, .26, 1], roughness=.85, surfacePattern="terrazzo", patternScale=110),
                   "GardenMoss": dict(baseColor=[.05, .095, .035, 1], roughness=.95),
                   "LanternFlame": dict(baseColor=[.8, .55, .28, 1], emissive=[4.2, 1.9, .5], roughness=.8),
                   "MapleBark": dict(baseColor=[.07, .05, .04, 1], surfacePattern="woodGrain", patternScale=9),
                   "AutumnMaple": dict(baseColor=[.55, .06, .03, 1], doubleSided=True)})
    s.material("MapleDeep", (.33, .025, .02), .6, doubleSided=True)
    s.material("MossDeep", (.045, .085, .033), .95)
    s.material("Shore", (.06, .065, .06), .95)
    s.material("BladeA", (.07, .14, .04), .7, doubleSided=True)
    s.material("BladeB", (.13, .2, .06), .7, doubleSided=True)
    s.material("Gold", (.9, .66, .25), .35, 1.0)
    s.material("Straw", (.55, .42, .22), .9)
    s.material("Paper", (.8, .8, .8), .8, doubleSided=True)
    s.material("PineNeedle", (.03, .065, .045), .8, doubleSided=True)
    s.material("PadGreen", (.05, .14, .06), .4)
    s.material("PadLight", (.09, .2, .07), .4)
    s.material("LotusPink", (.8, .5, .6), .5, doubleSided=True)

    s.mesh("KoiPond", pond(110, 9, -60, .006, .8, 30, 44), "TwilightWater")
    s.modifier("KoiPond", "subdivide", levels=1)
    def floor(x, y, z, steep): return 1 if y < .06 else 2 if fbm(x * 1.3, z * 1.3, 4, 4, 9) < 0 else 0
    s.mesh("LanternIsland", heightfield(22, 18, lambda x, z: ground(x, z - 2), 56, 46, floor), ["GardenMoss", "Shore", "MossDeep"], (0, 0, -2))
    s.modifier("LanternIsland", "subdivide", levels=1)
    s.mesh("DistantRidge", mountain(64, 24, 8, 12, 34, .3, 9), ["DarkSlate"] * 3, (-4, -.6, -40))
    s.modifier("DistantRidge", "subdivide", levels=1)
    s.instance("DistantRidge", "DistantRidge_2", (22, -.6, -30), (0, 150, 0), .7)

    y = ground(-1.75, 1.35)
    s.mesh("StoneLantern", stone_lantern(1.85), ["MossyGranite", "LanternFlame", "GardenMoss"], (-1.75, y - .03, 1.35), (0, 10, 0))
    s.instance("StoneLantern", "StoneLantern_Far", (4.0, ground(4.0, -3.4) - .03, -3.4), (0, 40, 0), .9)

    gate, plaque = torii(2.7, 3.75, .165)
    mats = ["VermilionLacquer", "DarkSlate", "MossyGranite", "Gold"]
    s.mesh("ToriiGate", half(gate), mats, (.25, 0, -2.6))
    mirrored(s, "ToriiGate", "x")
    s.mesh("ToriiPlaque", plaque, ["DarkSlate", "Gold", "Straw", "Paper"], (.25, 0, -2.6))
    for i, (x, z) in enumerate(((.1, -8.5), (-.1, -14.5), (-.3, -21))):
        s.instance("ToriiGate", f"DistantTorii_{i+1}", (x, 0, z), (0, 0, 0), 1.0)

    for i in range(9):
        z = 3.6 - i * 1.02
        spot = (.35 + .42 * sin(i * 1.15), .075, z)
        if i == 0: s.mesh("StepStone1", step_stone(.42, .3, 5, 28), "MossyGranite", spot)
        else: s.instance("StepStone1", f"StepStone{i+1}", spot, (0, 71 * i, 0), (.85 + .3 * ((i * 7) % 5) / 5, 1, .85 + .2 * ((i * 3) % 4) / 4))

    tones = ["AutumnMaple", "MapleDeep"]
    grove(s, "MapleTree_L", "MapleBark", tones, (-4.6, ground(-4.6, -4.8) - .05, -4.8), 4.2, 9, 2600, .085, 5, 30, spread=.48, lean=.15)
    for name, x, z, rot, k in (("MapleTree_R", 5.0, -3.9, 200, 1.05), ("MapleTree_Back", -7.0, -6.6, 120, 1.2), ("MapleTree_Side", 7.4, -5.6, 300, 1.15)):
        grove_copy(s, "MapleTree_L", name, (x, ground(x, z) - .05, z), rot, k)
    # One branch hangs into the picture from a tree beside the camera.
    grove_copy(s, "MapleTree_L", "MapleTree_Near", (5.1, .15, 3.3), 75, .95)
    s.mesh("Pine", pine(6, 2, 20, .2, 2), ["MapleBark", "PineNeedle"], (-9.5, .1, -11))
    ring(s, "Pine", 4, 31)
    for i, (x, z, k) in enumerate(((-6, -13, .9), (8.5, -11, 1.1), (6, -14, .9), (11.5, -9, 1.2), (-12.5, -8.5, 1.2))): s.instance("Pine", f"Pine_{i+2}", (x, -.05, z), (0, 70 * i, 0), k)

    s.mesh("PondRock", rock(.4, 6, 18), "MossyGranite", (-.65, .08, 1.15))
    for i, (x, z, k) in enumerate(((-.9, 2.4, .7), (-2.6, .1, .9), (-3.6, -.4, .6), (2.6, -3.1, 1.1), (3.0, -4.4, 1.5), (-2.4, -4.4, 1.3), (-3.0, -3.3, .8), (2.9, 2.6, .9), (-.45, 1.75, .4), (3.3, -2.2, .6))):
        s.instance("PondRock", f"PondRock_{i+2}", (x, max(.05, ground(x, z)), z), (0, 61 * i, 9 * (i % 3)), (k, k * .75, k))
    rng, clumps = random.Random(5), []
    while len(clumps) < 200:
        x, z = rng.uniform(-9, 9), rng.uniform(-9, 5)
        if ground(x, z) > .07 and hypot(x + 1.75, z - 1.35) > .5: clumps.append((x, ground(x, z) - .02, z, rng.uniform(.5, 1.1)))
    while len(clumps) < 330:
        x, z = rng.uniform(-5.5, -.4), rng.uniform(-.6, 4.4)
        if ground(x, z) > .06 and hypot(x + 1.75, z - 1.35) > .5: clumps.append((x, ground(x, z) - .02, z, rng.uniform(.45, .8)))
    tufts(s, "BankGrass", ["BladeA", "BladeB"], clumps, blades=90, height=.12)
    s.mesh("Iris", reeds(44, .3, .8), ["BladeA", "BladeB"], (-3.1, .05, -.1))
    for i, (x, z) in enumerate(((-.75, 2.9), (2.5, -2.6), (-2.2, -3.8), (3.1, 2.3), (3.4, -1.5), (-2.3, 3.6))): s.instance("Iris", f"Iris_{i+2}", (x, max(0, ground(x, z)) - .03, z), (0, 80 * i, 0), .7 + .1 * (i % 3))
    s.mesh("Fern", bush(.42, 5, 420, .06, .7), ["MapleBark", "BladeA", "GardenMoss"], (-2.55, ground(-2.55, .9) - .04, .9))
    ring(s, "Fern", 6)
    for i, (x, z, k) in enumerate(((-3.3, 2.2, 1.2), (-3.9, -4.2, 1.3), (4.2, -2.6, 1.1), (-5.8, -4.0, 1.4), (5.6, -2.6, 1.5), (-4.0, .6, 1.3))): s.instance("Fern", f"Fern_{i+2}", (x, ground(x, z) - .04, z), (0, 77 * i, 0), k)
    pads = [(cx + rng.gauss(0, .5), cz + rng.gauss(0, .35)) for cx, cz, n in ((1.9, 1.0, 11), (-1.7, -1.5, 9), (2.2, -1.2, 6)) for _ in range(n)]
    s.mesh("LilyPads", lily_pads(pads, .17, 3, .3), ["PadGreen", "PadLight", "LotusPink", "Gold"])
    fallen = []
    while len(fallen) < 260:
        x, z = rng.uniform(-6, 6), rng.uniform(-6, 5)
        h = ground(x, z)
        if h < .04 and noise(x * .7, z * .7, 0, 3) < .15: continue
        fallen.append((x, max(.01, h + .02), z))
    s.mesh("FallenLeaves", litter(fallen, MAPLE, .075, 2, 2, 8), tones)

    s.tool("environment_set", preset="sunset", backgroundColor=[.04, .06, .12], exposureStops=-.35, ambientIntensity=.30, hdriRotationDegrees=148, hdriBackgroundBlur=.1, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="LanternWarmGlow", kind="point", position=[-1.35, y + 1.1, 1.95], color=[1, .56, .18], intensity=5, range=7, castsShadows=True)
    s.tool("object_add_light", name="MoonRimKey", kind="directional", position=[9, 8, 7], target=[0, 1, -3], color=[.6, .74, 1], intensity=2.2, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", vignetteIntensity=.25, bloomIntensity=.3)
    s.tool("configure_atmosphere", fogDensity=.055, fogColor=[.20, .22, .32], fogHeightFalloff=.38, fogBaseHeight=.1, fogStartDistance=5, fogMaxOpacity=.85)
    s.tool("object_add_camera", name="GardenHeroCam", position=[.9, 1.65, 6.6], target=[-.1, 1.62, -2.4], focalLengthMM=32, setActive=True)
