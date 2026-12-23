"""A lunar base in raking sunlight: a rover on its own tracks, an astronaut, a glass habitat full of plants with an
airlock, a gold-foil relay satellite with circuit solar wings, and the Earth over the crater rim."""
from .parts_space import *

GEOMETRY = ["LunarMareFloor", "CraterRim_Left", "CraterRim_Right", "DistantMarePeak", "BlueMarbleEarth", "ArtemisLunarRover", "GatewayOrbitalRelay",
            "HabitatFoundation", "LunarBiodome", "HabitatCoreGlow", "HabitatAirlock", "LunarMareFloor"]
HOME = (3.4, -6.0)


def craters():
    rng = random.Random(12)
    big = [(-4.6, -5.6, 2.5, .62), (-9, -13, 4.5, 1.1), (1.6, 2.6, .55, .14), (9.5, -3.5, 1.9, .5), (-1.2, -11.5, 2.2, .45), (13, -19, 5.5, 1.2), (-3.9, 3.0, .7, .16), (3.9, 1.4, .95, .2)]
    out = list(big)
    while len(out) < 150:
        z = 5 - 60 * rng.random() ** 1.7
        x = rng.uniform(-1, 1) * (6 + (5 - z) * .75)
        r = .1 + .012 * (5 - z) + rng.paretovariate(2.6) * .12
        if hypot(x - HOME[0], z - HOME[1]) < 4.2 + r or hypot(x + 1.85, z - 1.2) < 1.6 + r or r > 2.4: continue
        out.append((x, z, r, r * .24))
    return out


PITS = crater_field(craters())


def ground(x, z):
    calm = smoothstep(3.6, 6.5, hypot(x - HOME[0], z - HOME[1])) * smoothstep(1.4, 3.0, hypot(x + 1.85, z - 1.2))
    y = PITS(x, z) + (.10 * fbm(x * .35, z * .35, 0, 4, 3) + .03 * fbm(x * 1.7, z * 1.7, 0, 3, 8)) * lerp(.15, 1, calm)
    rim = smoothstep(-17, -60, z - .25 * abs(x))
    shape = .55 + .45 * fbm(x * .045 + 4, z * .045, 0, 3, 21) + .30 * ridged(x * .05, z * .05, 2, 5, 9)
    valley = 1 - .55 * exp(-((x + 9) / 11) ** 2)
    return y + rim * 12.5 * shape * valley + rim * .7 * fbm(x * .25, z * .25, 0, 4, 5)


def earth(s):
    """Only the half that the camera sees. Slots: sea, land, dry land, cloud, ice."""
    rows = [[(sin((i / 40 - .5) * pi * .98) * cos((j / 40 - .5) * pi * .98), sin((j / 40 - .5) * pi * .98), cos((i / 40 - .5) * pi * .98) * cos((j / 40 - .5) * pi * .98)) for i in range(41)] for j in range(41)]
    m = Mesh()
    m.grid(rows)
    land = lambda p: fbm(p[0] * 1.7 + 3, p[1] * 1.7, p[2] * 1.7 + 1, 5, 47) - .07
    def cloud(p):
        x, y, z = p
        warp = .35 * fbm(x * 2, y * 2, z * 2, 3, 70)
        return fbm(x * 2.2 + warp * 2, y * 5.5 + warp, z * 2.2, 5, 33, .6) + .10 * sin(y * 11) - .15
    cut(m, land, 1)
    cut(m, lambda p: min(land(p) - .02, .45 - abs(p[1]), fbm(p[0] * 3, p[1] * 3, p[2] * 3, 3, 90) - .03), 2)
    cut(m, cloud, 3)
    cut(m, lambda p: abs(p[1] + .1 * land(p)) - .93, 4)
    s.material("EarthSea", (.012, .06, .22), .25, clearcoat=.5)
    s.material("EarthLand", (.05, .12, .04), .8)
    s.material("EarthDesert", (.32, .21, .10), .85)
    s.material("EarthCloud", (.82, .86, .92), .9)
    s.material("EarthIce", (.85, .92, 1), .6)
    s.mesh("BlueMarbleEarth", m, ["EarthSea", "EarthLand", "EarthDesert", "EarthCloud", "EarthIce"], (-13.8, 18.6, -52), (18, 14, -20), 4.7)


def habitat(s):
    g = Group(s, (HOME[0], 0, HOME[1]))
    r = 3.05
    points, edges, faces = geodesic(r, 2)
    m = Mesh()
    front = lambda p: p[2] > 1e-6 or abs(p[2]) <= 1e-6 and p[0] >= 0
    for a, b in edges:
        if front(mix(points[a], points[b], .5)): m.join(tube([points[a], points[b]], .026, 6, caps=False))
    for p in points.values():
        if front(p): m.join(sphere(.042, 6, 4), p)
    g.mesh("DomeFrame", m, "ArtemisWhiteTitanium", (0, .42, 0))
    g.copy("DomeFrame", "DomeFrame2", (0, .42, 0), (0, 180, 0))
    glass = Mesh()
    for f in faces: glass.face([glass.point(mul(points[i], .995)) for i in f])
    g.mesh("LunarBiodome", glass, "HabitatGlass", (0, .42, 0))

    base = lathe([(0, -.4), (3.42, -.4), (3.42, .10), (3.34, .14), (3.30, .30), (3.22, .34), (3.22, .42), (0, .42)], 16, 0, sweep=90, crease=20)
    f = lambda u, v: (3.42 * cos(tau * u), v, 3.42 * sin(tau * u))
    base.join(plates(f, [i / 24 for i in range(18, 25)], [-.32, .09], (0, 0, 0), .03, .04, 3, 1, slot=lambda a, b: 1 if a % 6 == 2 else 0))
    for p, a in list(around(24, 3.33))[6:12]: base.join(box(.05, .24, .10, .01, 1), (p[0], .1, p[2]), (0, a, 0), slot=2)
    for p, a in list(around(12, 3.45, .2))[3:6]: base.join(box(.10, .05, .03, .008, 1), (p[0], .15, p[2]), (0, a, 0), slot=3)
    g.mesh("HabitatFoundation", base, ["ArtemisWhiteTitanium", "PanelGrey", "RoverFrame", "PathLight"])
    for k in (1, 2, 3): g.copy("HabitatFoundation", f"HabitatFoundation{k + 1}", rot=(0, 90 * k, 0))

    # Inside: a laboratory core with a lit window band, planting beds and grow lamps
    core = lathe([(0, 0), (.92, 0), (.92, .5), (.88, .52), (.88, 1.06), (.92, 1.08), (.92, 1.5), (.80, 1.62), (0, 1.66)], 48, 0, crease=20)
    for p, a in around(12, .885): core.join(box(.05, .54, .05, .008, 1), (p[0], .52, p[2]), (0, a, 0), slot=2)
    f2 = lambda u, v: (.886 * cos(tau * u), v, .886 * sin(tau * u))
    core.join(plates(f2, [i / 12 for i in range(13)], [.54, 1.04], (0, .8, 0), .004, .05, 3, 1), slot=1)
    core.join(greebles(1.1, 1.1, 14, .22, 5, 1), (0, 1.62, 0), slot=2)
    g.mesh("HabitatCoreGlow", core, ["PanelGrey", "HabitatWarmInterior", "RoverFrame"], (0, .42, 0))
    beds = Mesh()
    for a in range(8):
        ang = a * 45 + 22
        beds.join(box(1.25, .30, .55, .03, 2), rotate((0, 0, 2.18), (0, ang, 0)), (0, ang, 0)).join(box(1.17, .02, .47), rotate((0, .295, 2.18), (0, ang, 0)), (0, ang, 0), slot=1)
        q = rotate((0, 0, 2.55), (0, ang, 0))
        beds.join(bent([q, add(q, (0, 1.05, 0)), add(mul(q, .84), (0, 1.12, 0))], .018, .15, 4, 6), slot=2)
        beds.join(box(1.0, .035, .12, .01, 1), rotate((0, 1.09, 2.14), (0, ang, 0)), (0, ang, 0), slot=3)
    g.mesh("PlantingBeds", beds, ["ArtemisWhiteTitanium", "Soil", "RoverFrame", "GrowLamp"], (0, .42, 0))
    first = None
    for a in range(8):
        for k in (-1, 1):
            ang = a * 45 + 22
            p = add(rotate((k * .3, 0, 2.18), (0, ang, 0)), (0, .72, 0))
            n = f"CropPlant{2 * a + (k > 0) + 1}"
            if first: g.copy(first, n, p, (0, a * 77 + k * 30, 0), .8 + .3 * ((a * 7 + k) % 3) / 2)
            else: first = g.mesh(n, bush(.30, 3, 420, .11, .9), ["Soil", "LeafLight", "LeafDark"], p)

    # Airlock tunnel toward the rover
    g = Group(s, (HOME[0], 0, HOME[1]), (0, -52, 0))
    m = Mesh()
    f = lambda u, v: (.98 * cos(tau * u), 1.28 + .98 * sin(tau * u), lerp(2.75, 4.7, v))
    m.join(seamed(f, 32, 4, [.08, .25, .42, .58, .92], [.33, .66], .016, .016, groove=2))
    for z in (2.95, 3.4, 4.05, 4.7): m.join(torus(1.0, .045, 64, 10), (0, 1.28, z), (90, 0, 0), slot=1)
    m.join(torus(.70, .05, 48, 10), (0, 1.22, 4.72), (90, 0, 0), slot=3)
    door = lathe([(0, 0), (.66, 0), (.66, .05), (.60, .07), (.30, .10), (0, .11)], 48, 1, crease=30)
    m.join(door, (0, 1.22, 4.70), (90, 0, 0)).join(torus(.17, .025, 32, 8), (0, 1.45, 4.80), (90, 0, 0), slot=2).join(cylinder(.16, .02, 32), (0, 1.45, 4.79), (90, 0, 0), slot=4)
    m.join(torus(.14, .014, 32, 8), (0, 1.02, 4.86), (90, 0, 0), slot=3).join(cylinder(.02, .08, 10), (0, 1.02, 4.78), (90, 0, 0), slot=2)
    for k in range(3): m.join(bar((0, 1.02, 4.86), (.14 * cos(tau * k / 3), 1.02 + .14 * sin(tau * k / 3), 4.86), .009, 6), slot=3)
    for i in range(3):
        m.join(box(1.3, .04, .30, .01, 1), (0, .44 - i * .17, 4.95 + i * .30), slot=2)
        for x in (-.63, .63): m.join(box(.03, .5 - i * .17, .28, .006, 1), (x, -.03, 4.95 + i * .30), slot=1)
    for x in (-.68, .68): m.join(bent([(x, .45, 4.85), (x, 1.35, 4.85), (x, .85, 5.6), (x, 0, 5.6)], .02, .12, 5, 8), slot=3)
    for z in (3.1, 4.4):
        for x in (-.72, .72): m.join(beam((x * .9, .6, z), (x * 1.15, -.1, z), .09, .09, .012), slot=1).join(box(.3, .06, .3, .015, 1), (x * 1.15, -.02, z), slot=1)
    m.join(box(.5, .08, .10, .02, 1), (0, 2.30, 4.75), slot=1).join(box(.42, .045, .02, .006, 1), (0, 2.318, 4.80), slot=5)
    g.mesh("HabitatAirlock", m, ["GoldKaptonMLI", "ArtemisWhiteTitanium", "RoverFrame", "SafetyOrange", "HabitatWarmInterior", "PathLight"])


def equipment(s):
    m = Mesh()
    m.join(bent([(0, 1.5, 0), (.62, 1.56, 0), (1.24, 1.5, 0), (1.24, 1.5, -.5), (1.24, .1, -.5)], .022, .06, 3, 6), slot=1)
    for x in (-.3, 1.54):
        for z in (-.3, .3): m.join(beam((x, 0, z), (x, .7, z), .04, .04, .006), slot=1)
    for z in (-.3, .3): m.join(beam((-.3, .25, z), (1.54, .25, z), .04, .05, .006), slot=1).join(beam((-.3, .7, z), (1.54, .7, z), .03, .03, .006), slot=1)
    rack = Group(s, (6.6, 0, -2.9), (0, -28, 0))
    rack.mesh("TankRack", m, ["ArtemisWhiteTitanium", "RoverFrame"])
    m = lathe([(0, 0), (.20, .03), (.27, .13), (.28, .25), (.28, .95), (.27, 1.07), (.20, 1.17), (0, 1.2)], 24, 0, crease=70)
    for y in (.23, .76): m.join(torus(.285, .018, 32, 8), (0, y, 0), slot=1)
    rack.mesh("OxygenTank1", m.join(cylinder(.04, .1, 12), (0, 1.19, 0), slot=1), ["ArtemisWhiteTitanium", "RoverFrame"], (0, .22, 0))
    for i in (1, 2): rack.copy("OxygenTank1", f"OxygenTank{i + 1}", (i * .62, .22, 0))
    # Ground solar array
    m = Mesh().join(tube([(0, 0, 0), (0, 1.5, 0)], .035, 12))
    for p, a in around(3, .6): m.join(beam((0, .8, 0), (p[0], 0, p[2]), .03, .03, .004)).join(cylinder(.08, .02, 16), (p[0], 0, p[2]))
    s.mesh("SolarStand", m, "RoverFrame", (-6.4, ground(-6.4, -9.2), -9.2))
    g = Group(s, (-6.4, ground(-6.4, -9.2) + 1.5, -9.2), (-28, 30, 0))
    g.copy("GatewayOrbitalRelayWing", "GroundSolarWing1", (0, 0, .05))
    g.copy("GatewayOrbitalRelayWing", "GroundSolarWing2", (0, 0, .05), (0, 0, 180))
    m = box(.62, .34, .42, .025, 2)
    for x in (-.2, .2): m.join(box(.04, .348, .428, .006, 1), (x, 0, 0), slot=1)
    m.join(box(.1, .06, .02, .005, 1), (0, .2, .21), slot=1).join(box(.2, .09, .006), (0, .06, .212), slot=2)
    spots = [(.95, -1.1, 24, 1), (1.55, -1.55, 60, .85), (6.4, -.9, -20, 1)]
    for i, (x, z, a, k) in enumerate(spots):
        at = (x, ground(x, z) - .01, z)
        if i == 0: s.mesh("SupplyCase1", m, ["PanelGrey", "RoverFrame", "SafetyOrange"], at, (0, a, 0), k)
        else: s.instance("SupplyCase1", f"SupplyCase{i + 1}", at, (0, a, 0), k)
    s.instance("SupplyCase1", "SupplyCase4", (.98, ground(.95, -1.1) + .33, -1.12), (0, 8, 0), .78)
    line = [(-4.6 + i * .16, ground(-4.6 + i * .16, -8.9 + 2.2 * smoothstep(0, 32, i)) + .035, -8.9 + 2.2 * smoothstep(0, 32, i) + .12 * sin(i * .5)) for i in range(33)]
    s.mesh("PowerCable", tube(line, .025, 6), "CableBlack")


def build(s):
    s.spp = 1280  # quick to render, and the dome glass is grainy at the usual count
    s.base(drop=GEOMETRY, change={
        "LunarRegolith": {"baseColor": [.20, .20, .205, 1], "roughness": .97, "surfacePattern": "none"},
        "GoldKaptonMLI": {"baseColor": [.95, .62, .17, 1], "roughness": .24, "surfacePattern": "none"},
        "SolarCircuitWings": {"patternScale": 6.0, "metallic": .4, "roughness": .22},
        "ArtemisWhiteTitanium": {"baseColor": [.70, .71, .73, 1], "metallic": .1, "roughness": .42, "surfacePattern": "none"},
        "LunarMeshWheel": {"patternScale": 30.0, "roughness": .5},
        "HabitatWarmInterior": {"emissive": [.9, .5, .2]}, "RoverFloodLED": {"emissive": [3, 3.6, 4.4]},
        "RakingLunarSun": {"position": [20, 8.5, 9], "intensity": 5.2}, "BlueEarthshineRim": {"intensity": .8},
        "HabitatWarmLight": {"position": [HOME[0], 2.75, HOME[1]], "intensity": 20},
        "RoverHeadlampSpot": {"position": [-.95, .72, 2.6], "target": [1.2, 0, 5.4], "intensity": 6}})
    s.material("CraterRock", (.15, .15, .155), .95)
    s.material("PanelGrey", (.30, .31, .33), .5, .3)
    s.material("RoverFrame", (.42, .43, .45), .36, .9)
    s.material("SafetyOrange", (.80, .20, .025), .5)
    s.material("SeatWebbing", (.32, .29, .23), .9)
    s.material("RubberBlack", (.03, .03, .033), .7)
    s.material("CableBlack", (.03, .03, .033), .6)
    s.material("PathLight", (1, .92, .75), .3, emissive=[1.2, 1.0, .7])
    s.material("GrowLamp", (1, .8, .95), .3, emissive=[1.4, 1.0, 1.25])
    s.material("HabitatGlass", (.90, .96, 1), .01, transmission=.97, ior=1.05, doubleSided=True)
    s.material("Soil", (.05, .03, .018), .95)
    s.material("LeafLight", (.15, .36, .05), .55, doubleSided=True)
    s.material("LeafDark", (.05, .19, .04), .6, doubleSided=True)
    s.material("SuitWhite", (.74, .75, .76), .75)
    s.material("SuitGrey", (.25, .26, .28), .6)
    s.material("GoldVisor", (.95, .62, .2), .06, 1)

    s.mesh("LunarMareFloor", fan(ground, 6, -80, 9, 74, 54, 60, 1.9), "LunarRegolith")
    s.modifier("LunarMareFloor", "subdivide", levels=2)
    s.modifier("LunarMareFloor", "displace", strength=.022, noiseScale=5.0, octaves=5)
    rng, spots = random.Random(5), []
    while len(spots) < 130:
        z = 4.6 - 34 * rng.random() ** 1.8
        x = rng.uniform(-1, 1) * (4 + (5 - z) * .7)
        size = min(.62, .035 * rng.paretovariate(1.3)) * (1 + (5 - z) * .03)
        if hypot(x - HOME[0], z - HOME[1]) < 3.9 + size or hypot(x + 1.85, z - 1.2) < 2 + size or (-.2 < x < 2.6 and -3.6 < z < 1.2): continue
        spots.append((x, ground(x, z), z, size))
    stones(s, "MoonRock", "CraterRock", spots, 4, 9, 31)

    satellite(s, "GatewayOrbitalRelay", (3.3, 6.9, -9.5), (14, -28, -9), 1.25, "GoldKaptonMLI", "SolarCircuitWings", "RoverFrame", "RubberBlack", "ArtemisWhiteTitanium")
    lunar_rover(s, "ArtemisLunarRover", (-1.85, .02, 1.2), (0, 34, 0), "RoverFrame", "LunarMeshWheel", "RoverFrame", "GoldKaptonMLI", "ArtemisWhiteTitanium",
                "SafetyOrange", "SeatWebbing", "RoverFloodLED", "RubberBlack", "GatewayOrbitalRelayDish")
    for k, side in enumerate((-.93, .93)):
        path = []
        for i in range(26):
            d = -.9 - i * .42
            bend = -.022 * (d + .9) ** 2
            p = rotate((side + bend, 0, d), (0, 34, 0))
            path.append((p[0] - 1.85, p[2] + 1.2))
        s.mesh(f"RoverTrack{k + 1}", track(path, ground, .24, .10, .026), "LunarRegolith")

    habitat(s)
    equipment(s)
    earth(s)
    s.mesh("Astronaut", astronaut((-.38, .98, .30), (.36, 1.22, .36)), ["SuitWhite", "SuitGrey", "GoldVisor", "SafetyOrange", "RubberBlack"], (1.15, ground(1.15, .6) + .01, .6), (0, -28, 0))
    first = None
    for i in range(16):
        x, z = 1.3 + .02 * i + (.12 if i % 2 else -.12), .25 - i * .33
        at = (x, ground(x, z) + .02, z)
        if first: s.instance(first, f"BootPrint{i + 1}", at, (0, 176, 0))
        else: first = s.mesh("BootPrint1", boot_print(), "LunarRegolith", at, (0, 176, 0))
    s.tool("configure_post_process", anamorphicGlare=.12, filmGrain=0, chromaticAberration=.03, vignetteIntensity=.2, exposureStops=.3)
    s.tool("environment_set", preset="sunset", ambientIntensity=.03)
    s.fstop = 0.0
