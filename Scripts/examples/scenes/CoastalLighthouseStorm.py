"""Coastal Lighthouse Twilight: a striped tower and keeper's cottage on a basalt headland, with a rough sea at blue hour."""
from kit import *
from scenes.parts_coast import *

OLD = ["NorthAtlanticSea", "MainHeadlandCliff", "SeaStack_L", "SeaStack_R", "CapeStarlightTower", "KeepersCottage", "CottageRoof", "CottageWin1",
       "CottageWin2", "CliffPine_L", "CoveSkiff", "environment_set", "configure_post_process", "configure_atmosphere"]


def build(s):
    s.base(drop=OLD, change={
        "AtlanticOcean": dict(baseColor=[.010, .032, .045, 1], metallic=0.0, roughness=.06),
        "BasaltSeaCliff": dict(baseColor=[.19, .175, .165, 1], roughness=.88),
        "WhitewashMasonry": dict(baseColor=[.72, .70, .66, 1], roughness=.75),
        "SignalCrimson": dict(baseColor=[.46, .035, .03, 1], roughness=.45, clearcoat=.15),
        "FresnelBeaconGlow": dict(emissive=[9.0, 5.8, 2.0]),
        "WarmCottageWindow": dict(baseColor=[.9, .55, .22, 1], emissive=[2.4, 1.15, .32]),
        "SlateRoof": dict(baseColor=[.075, .085, .10, 1]),
        "CoastalPineNeedles": dict(baseColor=[.045, .12, .05, 1], doubleSided=True),
        "FresnelBeaconLight": dict(position=[-.55, 12.3, -2.0], intensity=90.0),
        "CottageLantern": dict(position=[2.2, 5.0, -.9], intensity=9.0),
        "TwilightSeaRim": dict(position=[-15, 12, 13], intensity=4.2, color=[.58, .72, 1.0])})
    s.material("BasaltTop", (.27, .26, .235), .85)
    s.material("SlateB", (.10, .105, .115), .62)
    s.material("SlateC", (.055, .065, .085), .5)
    s.material("RoofA", (.30, .11, .06), .85)
    s.material("WetRock", (.03, .032, .035), .22)
    s.material("CliffTurf", (.10, .135, .045), .95)
    s.material("GrassA", (.17, .21, .06), .7, doubleSided=True)
    s.material("GrassB", (.10, .15, .04), .75, doubleSided=True)
    s.material("TrimStone", (.34, .32, .29), .8)
    s.material("LampIron", (.03, .035, .04), .45, .7)
    s.material("LanternGlass", (.85, .93, .95), .03, transmission=.95)
    s.material("DarkPane", (.02, .03, .04), .06)
    s.material("DoorPaint", (.04, .13, .16), .5)
    s.material("SeaFoam", (.78, .82, .84), .85, doubleSided=True)
    s.material("SkiffPaint", (.05, .16, .20), .4)
    s.material("PostWood", (.13, .10, .075), .85, surfacePattern="woodGrain", patternScale=3)
    s.material("GullWhite", (.8, .8, .8), .7, doubleSided=True)
    s.material("GullGrey", (.28, .3, .33), .7, doubleSided=True)
    s.material("Rope", (.36, .27, .16), .9)

    water = sea(s, "NorthAtlanticSea", "AtlanticOcean", (6.4, 19.5), -17, spread=88, near=3.0, far=1800, rows=76, columns=48, wave=.62, size=3.0, along=.42, calm=70, chop=.07)
    top = 3.45
    rock_ = ["BasaltSeaCliff", "BasaltTop"]
    foot = basalt(s, "MainHeadland", rock_, (0, 0, -4), 8.2, top, .58, 5, r=.33, wild=.42)
    west = basalt(s, "SeaStackWest", rock_, (-10.6, 0, -8), 2.7, 2.9, .3, 9, 1.0, .31, .6, .3, 2)
    east = basalt(s, "SeaStackEast", rock_, (9.8, 0, -9.5), 3.0, 3.3, .3, 12, 1.0, .31, .6, .3, 2)
    skerry = basalt(s, "Skerry", rock_, (8.0, 0, -1.6), 1.7, .75, .2, 15, .8, .31, .8, .4, 2)
    turf = heightfield(11.4, 10.0, lambda x, z: top - .05 + .11 * fbm(x * .9, z * .9, 0, 4, 2) - 4.0 * smoothstep(.8, 1.04, hypot(x / 5.0, z / 4.3) + .16 * noise(x * .9, z * .9, 0, 5)), 32, 28)
    s.mesh("CliffTurf", turf, "CliffTurf", (0, 0, -4))
    s.modifier("CliffTurf", "subdivide", levels=1)
    s.modifier("CliffTurf", "displace", strength=.05, noiseScale=5.0, octaves=5, seed=2)

    rng = random.Random(8)
    spots = shore_froth(foot, 2, .85, 95, .45, 1) + sum((shore_froth(ring, 6, .55, 58, .3, i) for i, ring in enumerate((west, east, skerry))), [])
    s.mesh("SeaFroth", froth(spots, water, 3), "SeaFoam")

    s.mesh("CapeStarlightTower", lighthouse(9.8, 1.4, .84, 5), ["WhitewashMasonry", "SignalCrimson", "LampIron", "LanternGlass", "FresnelBeaconGlow", "DarkPane", "TrimStone", "DoorPaint"], (-.75, top + .02, -4.6))
    stock = Stock(s)
    cottage(s, stock, "KeepersCottage", (2.35, top + .03, -3.7), -12, ["WhitewashMasonry", "TrimStone", "SlateRoof", "SlateB", "SlateC", "DoorPaint", "WarmCottageWindow", "PostWood", "LampIron", "RoofA"], 2.9, 2.0, 1.55)

    s.mesh("CliffGrass", grass(2.4, 2.0, 420, .24, 2), ["GrassA", "GrassB"], (-.6, top + .06, -1.4))
    for i in range(22):
        a, r = rng.uniform(0, tau), rng.uniform(2.6, 3.9)
        s.instance("CliffGrass", f"CliffGrass{i}", (r * cos(a), top + .02, -4 + r * .82 * sin(a)), (0, rng.uniform(0, 360), 0), rng.uniform(.6, 1.0))
    s.mesh("CliffPine_L", windswept(2.7, 2.2, 3), ["CoastalPineBark", "CoastalPineNeedles"], (-3.0, top - .03, -3.0), (0, 170, 0))

    fence = Mesh()
    line = [(3.95 * cos(a), top - .05, -4 + 3.55 * sin(a)) for a in (lerp(.12, 1.75, i / 9) for i in range(10))]
    for i, p in enumerate(line): fence.join(box(.09, .78 + .05 * (i % 3), .09, .012, 1), p, (rng.uniform(-5, 5), rng.uniform(0, 90), rng.uniform(-5, 5)), slot=0)
    for a, b in zip(line, line[1:]):
        for h in (.42, .68): fence.join(tube([add(mix(a, b, t), (0, h - .16 * t * (1 - t), 0)) for t in (0, .25, .5, .75, 1)], .014, 5), slot=1)
    s.mesh("CliffFence", fence, ["PostWood", "Rope"])

    s.mesh("CoveSkiff", skiff(3.8), ["SkiffPaint", "CoveBoatWood", "TrimStone", "LampIron"], (-4.4, water(-4.4, 5.4) + .02, 5.4), (-5, 62, 5))
    s.mesh("Gull", gull(1.1), ["GullWhite", "GullGrey", "SignalCrimson"], (3.6, 9.4, -1.0), (8, 60, 18))
    for i, (x, y, z, yaw, roll) in enumerate(((5.2, 8.2, -3, 75, 25), (-4.8, 8.6, -2, 40, -15), (-6.4, 7.2, -5, 110, 10), (6.6, 10.6, -6, 200, -22))):
        s.instance("Gull", f"Gull{i}", (x, y, z), (6, yaw, roll))

    s.tool("environment_set", preset="sunset", backgroundColor=[.03, .05, .10], exposureStops=-.55, ambientIntensity=.42, hdriRotationDegrees=95.0,
           hdriBackgroundBlur=.05, hdriVisibleInBackground=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="moonlightTeal", vignetteIntensity=.28)
    s.tool("configure_atmosphere", fogDensity=.012, fogColor=[.16, .2, .3], fogHeightFalloff=.16, fogBaseHeight=.4, fogStartDistance=16.0, fogMaxOpacity=.75)
    s.camera = "LighthouseHeroCam"
