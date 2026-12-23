"""Mediterranean Sailing Sunset: a navy sloop with backlit sails off a timber jetty, and a lighthouse on a limestone cape."""
from kit import *
from scenes.parts_coast import *

OLD = ["AegeanSea", "HarborTimberPier", "PierBeaconLantern", "AegeanStarYacht", "HorizonSloop", "CapeLimestoneHeadland", "CapeHarborLighthouse",
       "environment_set", "configure_post_process", "configure_atmosphere"]


def build(s):
    s.base(drop=OLD, change={
        "AegeanSunsetWater": dict(baseColor=[.012, .045, .065, 1], metallic=0.0, roughness=.05),
        "NavyYachtHull": dict(baseColor=[.012, .03, .10, 1], metallic=0.0, roughness=.12),
        "BacklitCanvasSail": dict(baseColor=[.90, .80, .64, 1], roughness=.7, subsurface=0.0, emissive=[.20, .105, .045], doubleSided=True),
        "WeatheredPierTimber": dict(baseColor=[.22, .15, .095, 1], roughness=.82, patternScale=3.5),
        "CoastalLimestone": dict(baseColor=[.40, .32, .235, 1], roughness=.9, surfacePattern="none"),
        "WhitewashLighthouse": dict(baseColor=[.74, .70, .63, 1], roughness=.7),
        "TerracottaRoof": dict(baseColor=[.45, .13, .07, 1], roughness=.7),
        "HarborLanternGlass": dict(emissive=[7.0, 4.0, 1.2]),
        "PierLanternWarmth": dict(position=[-3.0, 3.35, 3.35], intensity=11.0),
        "MediterraneanSunsetKey": dict(position=[-1.35, 6.1, -34], target=[1.5, 2.5, -4.0], intensity=5.5)})
    s.material("PierTimberB", (.16, .105, .07), .86, surfacePattern="woodGrain", patternScale=3.5)
    s.material("WetTimber", (.045, .04, .03), .3)
    s.material("RopeHemp", (.42, .31, .18), .9)
    s.material("DeckTeak", (.36, .20, .10), .6)
    s.material("CabinWhite", (.76, .75, .72), .3, clearcoat=.6)
    s.material("CabinGlass", (.02, .03, .04), .05)
    s.material("RigSteel", (.5, .5, .52), .3, 1.0)
    s.material("SailTape", (.30, .22, .15), .8)
    s.material("StripeRed", (.55, .05, .04), .3)
    s.material("BarrelOak", (.27, .15, .075), .7, surfacePattern="woodGrain", patternScale=4)
    s.material("WetRock", (.09, .07, .055), .3)
    s.material("Scrub", (.14, .16, .06), .95)
    s.material("CypressA", (.045, .095, .035), .8, doubleSided=True)
    s.material("CypressB", (.075, .13, .045), .8, doubleSided=True)
    s.material("LanternClear", (.9, .93, .95), .03, transmission=.95)
    s.material("VillageGlow", (.95, .6, .28), .3, emissive=[1.6, .8, .25])
    s.material("FarHills", (.17, .12, .11), .95)
    s.material("GullWhite", (.8, .8, .8), .7, doubleSided=True)
    s.material("GullGrey", (.28, .3, .33), .7, doubleSided=True)
    iron, white, roof = "CastIronBollard", "WhitewashLighthouse", "TerracottaRoof"

    water = sea(s, "AegeanSea", "AegeanSunsetWater", (-1.2, 13.8), 8, spread=86, near=1.4, far=2200, rows=78, columns=48, wave=.13, size=1.9, along=.4, calm=60, chop=.035)
    timber = ["WeatheredPierTimber", "PierTimberB", "PierTimberB", "WetTimber", iron, "RopeHemp"]
    at, yaw = (-4.3, 0, 4.4), 22
    s.mesh("HarborTimberPier", pier(9.6, 2.9, .72, 4, 3), timber, at, (0, yaw, 0))
    round_edges(s, "HarborTimberPier", .007, 1)
    def on_pier(x, z, y=.72): return turned((x, y, z), yaw, at)
    s.mesh("PierBeaconLantern", lamp(2.9, 1), [iron, "HarborLanternGlass"], on_pier(1.05, -2.9), (0, -55, 0))
    stock = Stock(s)
    stock.add("PierBarrel", barrel, ["BarrelOak", iron])
    stock.add("PierCrate", crate, "BarrelOak")
    stock.put("PierBarrel", on_pier(-.95, -3.9), 20)
    stock.put("PierBarrel", on_pier(-.98, -3.15), 75, .9)
    stock.put("PierCrate", on_pier(-.9, -2.2), yaw + 6)
    stock.put("PierCrate", on_pier(-.92, -2.2, 1.17), yaw - 14, .82)
    s.mesh("RopeCoil", coil(.27, 4, .021), "RopeHemp", on_pier(.55, -3.9))
    s.mesh("Bollard", lathe([(0, 0), (.17, 0), (.17, .03), (.09, .07), (.075, .22), (.13, .29), (.14, .34), (.1, .38), (0, .39)], 28, crease=50), iron, on_pier(.95, -4.45))
    s.instance("Bollard", "BollardNear", on_pier(1.1, -.6))

    slots = ["NavyYachtHull", "DeckTeak", "CabinWhite", "CabinGlass", "RigSteel", "BacklitCanvasSail", "SailTape", "StripeRed"]
    s.mesh("AegeanStarYacht", heeled(yacht(8.0, 9.4, 1), -6), slots, (2.3, -.02, -5.6), (0, 66, 0))
    s.instance("AegeanStarYacht", "HorizonSloop", (-13.5, -.03, -34), (0, 118, 0), .95)
    s.tool("material_assign", object="HorizonSloop", material=white, slot=0)

    cape = crag(15.5, 6.2, 14, flat=.5, sides=104, rings=30, strata=5, rough=.36, sink=1.0, squash=.72)
    s.mesh("CapeLimestoneHeadland", cape, ["CoastalLimestone", "Scrub", "WetRock"], (22, 0, -33))
    s.modifier("CapeLimestoneHeadland", "subdivide", levels=1)
    s.modifier("CapeLimestoneHeadland", "displace", strength=.32, noiseScale=.8, octaves=6, seed=6)
    s.mesh("CapeHarborLighthouse", lighthouse(8.2, 1.25, .78, 5, far=True), [white, white, iron, "LanternClear", "HarborLanternGlass", "CabinGlass", "CoastalLimestone", "NavyYachtHull"], (17.6, 6.1, -31))
    cottage(s, stock, "KeeperHouse", (21.8, 6.1, -31), -10, [white, "CoastalLimestone", roof, "BarrelOak", roof, "NavyYachtHull", "VillageGlow", "PierTimberB", iron, roof], 3.4, 2.4, 1.9, 28)
    s.mesh("CapeCypress", cypress(4.2, 2, 1300), ["PierTimberB", "CypressA", "CypressB"], (24.6, 6.0, -31.6))
    for i, (x, z, k) in enumerate(((25.7, -32.4, .8), (26.6, -31.2, 1.05), (15.2, -32.6, .7), (19.7, -33.6, 1.1), (28.0, -33, .75))): s.instance("CapeCypress", f"CapeCypress{i}", (x, 5.95, z), (0, i * 50, 0), k)
    s.mesh("CapeScrub", bush(.8, 3, 420, .15, .6), ["PierTimberB", "CypressA", "CypressB"], (16.0, 6.0, -28.6))
    rng = random.Random(3)
    for i in range(18):
        a, r = rng.uniform(0, tau), rng.uniform(3.5, 7.0)
        s.instance("CapeScrub", f"CapeScrub{i}", (22 + r * cos(a), 6.0, -33 + r * .7 * sin(a)), (0, rng.uniform(0, 360), 0), rng.uniform(.5, 1.1))
    s.mesh("FarCoast", mountain(230, 60, 17, 4, 40), ["FarHills"] * 3, (70, -1.5, -210))
    s.instance("FarCoast", "FarCoastWest", (-150, -2.5, -260), (0, 175, 0), (1.1, .7, 1))

    # The sky picture's own sun is too coarse to show, so it stays out of frame and this smooth one takes its place.
    s.material("SettingSun", (1, .7, .35), 1.0, emissive=[24, 13, 4.5])
    s.mesh("SettingSun", sphere(38, 64, 32), "SettingSun", (-88, 74, -910))

    s.mesh("Gull", gull(1.0), ["GullWhite", "GullGrey", "HarborLanternGlass"], (-2.2, 6.4, -3), (8, 70, 20))
    for i, (x, y, z, yaw_, roll) in enumerate(((-1.0, 7.3, -5, 95, -18), (6.6, 6.6, -8, 60, 14), (-4.2, 7.9, -8, 120, 24))): s.instance("Gull", f"Gull{i}", (x, y, z), (6, yaw_, roll))

    s.tool("environment_set", preset="sunset", backgroundColor=[.18, .10, .08], exposureStops=-.6, ambientIntensity=.42, hdriRotationDegrees=190.0,
           hdriBackgroundBlur=0.0, hdriVisibleInBackground=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="goldenHour", anamorphicGlare=.08, chromaticAberration=.03, vignetteIntensity=.2, bloomIntensity=.6)
    s.tool("configure_atmosphere", fogDensity=.004, fogColor=[.52, .34, .28], fogHeightFalloff=.1, fogBaseHeight=.5, fogStartDistance=24.0, fogMaxOpacity=.6)
    s.camera = "HarborSunsetCam"
