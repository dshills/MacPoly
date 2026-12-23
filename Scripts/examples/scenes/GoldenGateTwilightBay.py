"""Golden Gate Twilight Bay: an art-deco suspension bridge at dusk, seen from a promenade with a bronze gate and a lit fountain."""
from kit import *
from scenes.parts_coast import *

OLD = ["TwilightBayOcean", "HarborPromenadeDeck", "PromenadeSeawallCap", "HeadlandLeft", "HeadlandRight", "GoldenGateBridge", "VerdigrisHarborGate",
       "HarborCrystalFountain", "TwilightBayYacht", "BayBeaconLighthouse", "QuayBollardBase", "HarborPost", "QuayLanternOrb", "HarborGlow",
       "BridgeTowerGlowLeft", "BridgeTowerGlowRight", "environment_set", "configure_post_process", "configure_atmosphere"]
SPAN, DECK, TOP, BRIDGE_Z = 76.0, 7.0, 27.0, -72.0


def tower():
    """One bridge tower across the deck, which runs along X. Slots: 0 steel, 1 concrete, 2 red lamp."""
    m, gap = Mesh(), 3.3
    levels = [(-1, 9.5, 1.0), (9.5, 15.5, .88), (15.5, 21, .76), (21, TOP, .64)]
    for z in (-gap, gap):
        for y0, y1, k in levels:
            m.join(box(2.1 * k, y1 - y0, 1.5 * k), (0, y0, z), slot=0)
            for x in (-.62, 0, .62):
                for e in (-1, 1): m.join(box(.34 * k, y1 - y0 - .5, .12), (x * k, y0 + .15, z + e * .75 * k), slot=0)
            for zz in (-.38, .38):
                for e in (-1, 1): m.join(box(.12, y1 - y0 - .5, .34 * k), (e * 1.05 * k, y0 + .15, z + zz * k), slot=0)
            m.join(box(2.25 * k, .22, 1.65 * k), (0, y1 - .24, z), slot=0)
        m.join(box(1.5, .5, 1.1), (0, TOP, z), slot=0).join(lathe([(.3, 0), (.3, .3), (.16, .5), (0, .55)], 12), (0, TOP + .5, z), slot=2)
    for y, h, k in ((TOP - 2.4, 2.1, .64), (19.4, 1.8, .76), (14.0, 1.7, .88), (9.0, 1.3, .95)):
        m.join(box(1.0 * k, h, 2 * gap - .9), (0, y, 0), slot=0)
        for i in range(9): m.join(box(1.16 * k, h - .3, .16), (0, y + .15, (i - 4) * .56), slot=0)
        for e in (-1, 1):
            q = [(0, 0), (.9, 0), (.62, -.35), (.3, -.62), (.12, -1.0), (0, -1.4)]
            m.join(out(prism([(e * (gap - .55 * k - x) * -1, yy) for x, yy in q], .8 * k)), (0, y, 0), (0, 90, 0), slot=0)
    for y0, y1 in ((.8, 3.6), (3.6, 6.2)):
        for e in (-1, 1): m.join(bar((0, y0, -e * gap), (0, y1, e * gap), .42), slot=0)
        m.join(box(.7, .4, 2 * gap), (0, y1 - .2, 0), slot=0)
    m.join(lathe([(0, -3), (1, -3), (1, .5), (.94, .7), (0, .7)], 40), scale=(3.4, 1, 6.0), slot=1).join(lathe([(0, 0), (1, 0), (1, .5), (0, .5)], 40), (0, .65, 0), scale=(2.4, 1, 5.2), slot=1)
    return m


def panel(long):
    """One length of the road deck and its trusses, along X. Slots: 0 steel, 1 road, 2 walkway."""
    m, z = Mesh(), 2.75
    m.join(box(long, .16, 2 * z), (0, 0, 0), slot=1)
    for e in (-1, 1):
        m.join(box(long, .24, .24), (0, -.1, e * z), slot=0).join(box(long, .22, .22), (0, -1.45, e * z), slot=0)
        m.join(box(.15, 1.3, .15), (-long / 2 + .08, -1.35, e * z), slot=0)
        m.join(bar((-long / 2, -1.35, e * z), (0, -.05, e * z), .13), slot=0).join(bar((0, -.05, e * z), (long / 2, -1.35, e * z), .13), slot=0)
        m.join(box(long, .07, .07), (0, .55, e * z), slot=0)
        for i in range(6): m.join(box(.05, .5, .05), (-long / 2 + (i + .5) * long / 6, .1, e * z), slot=0)
    m.join(box(.2, .2, 2 * z), (-long / 2 + .1, -1.4, 0), slot=0)
    return m


def cable_height(x):
    if abs(x) <= SPAN / 2: return DECK + 1.3 + (TOP - DECK - .8) * (2 * x / SPAN) ** 2
    t = (abs(x) - SPAN / 2) / 42
    return lerp(TOP + .5, DECK - 1, t) - 5.0 * t * (1 - t)


def gate():
    """A three-bay ceremonial gate, facing +Z. Slots: 0 bronze, 1 wave brocade, 2 stone, 3 tile, 4 brass."""
    m = Mesh()
    posts = [(-2.35, 2.75), (-1.15, 3.55), (1.15, 3.55), (2.35, 2.75)]
    for x, h in posts:
        m.join(box(.62, .16, .8), (x, 0, 0), slot=2).join(box(.5, .3, .66), (x, .16, 0), slot=2)
        m.join(lathe([(.21, .46), (.23, .52), (.23, .6), (.18, .66), (.155, .7), (.15, h - .1), (.17, h - .05), (.17, h)], 28), (x, 0, 0), slot=0)
        for e in (-1, 1): m.join(prism([(0, .46), (.42, .46), (.36, .74), (.2, .86), (.14, 1.15), (0, 1.25)], .12), (x, 0, 0), (0, 90 * e, 0), slot=0)
    def beam(x0, x1, y, h, d, slot=0):
        m.join(box(x1 - x0, h, d), ((x0 + x1) / 2, y, 0), slot=slot)
    def roof(x0, x1, y, deep):
        w, mid = x1 - x0, (x0 + x1) / 2
        n = round(w / .28)
        for i in range(n):
            x = x0 + (i + .5) * w / n
            m.join(box(.12, .1, .3), (x, y - .24, 0), slot=4).join(box(.16, .07, .5), (x, y - .15, 0), slot=0).join(box(.2, .07, .72), (x, y - .07, 0), slot=0)
        lift = lambda x: .34 * (abs(x) / (w / 2 + .3)) ** 3.2
        columns = round((w + .6) / .25)
        for e in (-1, 1):
            t = tiled_roof(w + .6, deep, 4, columns, 0, .014, .2, 3, 1)
            t.bend(lambda x, yy, z: (x, yy + lift(x), z))
            m.join(t, (mid, y + .52, 0), (34, 0, 0) if e > 0 else (34, 180, 0), slot=3)
            m.join(tube([(mid + x, y + .52 - deep * sin(.593) + lift(x) + .1, e * (deep * cos(.593) + .06)) for x in (lerp(-w / 2 - .3, w / 2 + .3, i / 14) for i in range(15))], .035, 8), slot=0)
        ridge = [(mid + x, y + .6 + lift(x) * 1.15, 0) for x in (lerp(-w / 2 - .3, w / 2 + .3, i / 14) for i in range(15))]
        m.join(tube(ridge, .075, 10), slot=0).join(tube([add(p, (0, .1, 0)) for p in ridge], .04, 8), slot=4)
        for e, p in ((-1, ridge[0]), (1, ridge[-1])):
            m.join(tube([p, add(p, (e * .12, .12, 0)), add(p, (e * .14, .28, 0)), add(p, (e * .02, .38, 0)), add(p, (-e * .08, .3, 0))], [.075, .07, .055, .035, .015], 8), slot=4)
        m.join(prism([(-deep * .83, 0), (deep * .83, 0), (0, deep * .56)], w), (mid, y, 0), (0, 90, 0), slot=0)
    beam(-1.15, 1.15, 2.62, .24, .22)
    beam(-1.0, 1.0, 2.88, .42, .12, 1)
    beam(-1.45, 1.45, 3.32, .26, .26)
    for e in (-1, 1):
        a, b = sorted((e * 1.15, e * 2.65))
        beam(a, b, 2.02, .2, .2)
        beam(a + .15, b - .4, 2.24, .3, .1, 1)
        beam(a, b, 2.56, .22, .24)
    for y in (2.9, 3.27): m.join(box(1.98, .025, .15), (0, y, 0), slot=4)
    roof(-1.55, 1.55, 3.86, .95)
    roof(-3.0, -1.32, 3.04, .72)
    roof(1.32, 3.0, 3.04, .72)
    return m


def silk_lantern(r=.26):
    """Slots: 0 lit silk, 1 brass, 2 tassel."""
    m, n = Mesh(), 24
    rows = [[((r * sin(pi * (.16 + .68 * j / 12)) * (1 - .035 * (i % 2))) * cos(-tau * i / n), -r * .82 * cos(pi * (.16 + .68 * j / 12)), r * sin(pi * (.16 + .68 * j / 12)) * (1 - .035 * (i % 2)) * sin(-tau * i / n)) for i in range(n)] for j in range(13)]
    m.grid(rows, True)
    if dot(m.normal(m.faces[150]), m.points[m.faces[150][0]]) < 0: m.faces = [f[::-1] for f in m.faces]
    for e in (-1, 1): m.join(cylinder(r * .5, .045, 20, bevel=.01), (0, e * r * .74 - .022, 0), slot=1)
    m.join(tube([(0, r * .74, 0), (0, r * .74 + .22, 0)], .008, 5), slot=1).join(cylinder(.03, .2, 8, .045), (0, -r * .74 - .22, 0), slot=2)
    return m


def fountain():
    """A three-tier fountain. Slots: 0 bronze, 1 brass, 2 water surface, 3 falling water, 4 stone."""
    m = Mesh()
    m.join(lathe([(0, 0), (2.15, 0), (2.15, .1), (2.05, .14), (2.0, .16), (1.98, .2), (1.86, .24), (1.84, .44), (1.94, .5), (2.0, .56), (2.0, .62), (1.92, .66), (1.72, .66), (1.68, .6), (1.68, .3), (0, .3)], 56, crease=35), slot=4)
    for p, yaw in around(16, 1.86): m.join(box(.12, .22, .06, .01, 1), add(p, (0, .23, 0)), (0, yaw, 0), slot=1)
    m.join(lathe([(1.68, .53), (0, .53)], 48), slot=2)
    m.join(lathe([(.0, .3), (.5, .3), (.5, .62), (.42, .68), (.26, .76), (.2, .9), (.24, 1.05), (.3, 1.12), (.2, 1.2), (.24, 1.27), (.5, 1.33), (.86, 1.45), (1.02, 1.6), (1.05, 1.66), (1.0, 1.67), (.94, 1.6), (0, 1.5)], 40), slot=0)
    m.join(torus(1.03, .025, 40, 5), (0, 1.665, 0), slot=1).join(lathe([(.97, 1.63), (0, 1.63)], 40), slot=2)
    m.join(lathe([(.2, 1.5), (.14, 1.72), (.11, 1.95), (.16, 2.05), (.11, 2.1), (.14, 2.16), (.34, 2.22), (.52, 2.32), (.56, 2.4), (.53, 2.41), (.48, 2.35), (0, 2.3)], 32), slot=0)
    m.join(torus(.545, .018, 32, 5), (0, 2.405, 0), slot=1).join(lathe([(.51, 2.375), (0, 2.375)], 32), slot=2)
    m.join(lathe([(.1, 2.3), (.06, 2.5), (.1, 2.6), (.05, 2.68), (.09, 2.78), (0, 2.95)], 20, crease=180), slot=1)
    rng = random.Random(2)
    def fall(start, out_, drop, a, n=9, r=.014):
        path = [((start + out_ * t) * cos(a), drop[0] + .1 * sin(pi * min(1, t * 1.6)) * out_ - (drop[0] - drop[1]) * t * t, (start + out_ * t) * sin(a)) for t in (i / n for i in range(n + 1))]
        m.join(tube(path, [r * (1.25 - .7 * i / n + .25 * rng.random()) for i in range(n + 1)], 5, caps=False), slot=3)
    for i in range(16): fall(.54, .2, (2.42, 1.63), tau * i / 16, 6, .011)
    for i in range(20): fall(1.03, .26, (1.68, .53), tau * (i + .5) / 20, 6, .012)
    for i in range(8):
        a = tau * i / 8
        path = [((1.55 - .75 * t) * cos(a), .55 + 1.5 * 4 * t * (1 - t) * .42, (1.55 - .75 * t) * sin(a)) for t in (k / 12 for k in range(13))]
        m.join(tube(path, [.018 * (1.2 - .5 * k / 12) for k in range(13)], 6, caps=False), slot=3)
        m.join(cylinder(.035, .1, 10, .022), (1.55 * cos(a), .5, 1.55 * sin(a)), slot=1)
    for i in range(6):
        a = tau * i / 6 + .3
        path = [((.03 + .2 * t) * cos(a), 2.92 + .8 * t - 1.35 * t * t, (.03 + .2 * t) * sin(a)) for t in (k / 8 for k in range(9))]
        m.join(tube(path, .009, 5, caps=False), slot=3)
    return m


def build(s):
    s.base(drop=OLD, change={
        "TwilightBayWater": dict(baseColor=[.012, .032, .06, 1], metallic=0.0, roughness=.05, surfacePattern="none"),
        "GoldenGateVermilion": dict(baseColor=[.56, .085, .035, 1], metallic=0.0, roughness=.5, clearcoat=0.0, surfacePattern="none"),
        "BridgeDeckAsphalt": dict(baseColor=[.05, .05, .055, 1], roughness=.85),
        "VerdigrisBronze": dict(patternScale=3.2, roughness=.42),
        "EdoSeigaihaGold": dict(patternScale=6.5),
        "HarborCobblestone": dict(baseColor=[.24, .235, .23, 1], roughness=.55, clearcoat=0.0, surfacePattern="none"),
        "CarvedGranite": dict(baseColor=[.42, .40, .37, 1], roughness=.65, surfacePattern="none"),
        "AquaticCrystalGlow": dict(baseColor=[.6, .92, .98, 1], transmission=.6, emissive=[.10, .32, .40], emissiveStrength=.45),
        "WarmHarborLantern": dict(baseColor=[.95, .7, .4, 1], emissiveStrength=2.8),
        "YachtSailCream": dict(baseColor=[.82, .76, .64, 1], roughness=.7, doubleSided=True),
        "TwilightCopperHorizon": dict(position=[-30, 9, -10], target=[0, 5, -40], intensity=5.5),
        "FountainAquaFill": dict(position=[3.6, 1.35, 5.7], intensity=3.0, color=[.4, .85, 1.0]),
        "GateWarmKey": dict(position=[-.6, 3.8, 9.5], target=[-4.0, 2.2, 3.5], intensity=26.0)})
    s.material("PavingDark", (.15, .15, .155), .5)
    s.material("PavingWarm", (.30, .27, .24), .6)
    s.material("DampStone", (.08, .085, .08), .4)
    s.material("NightRoof", (.035, .055, .085), .35, clearcoat=.4)
    s.material("FountainPool", (.05, .32, .40), .05, emissive=[.01, .07, .09])
    s.material("TasselRed", (.45, .03, .03), .8)
    s.material("DeckTeak", (.34, .19, .10), .6)
    s.material("CabinGlass", (.02, .03, .04), .05)
    s.material("RigSteel", (.55, .55, .58), .3, 1.0)
    s.material("SailTape", (.30, .24, .18), .8)
    s.material("StripeBlue", (.03, .07, .22), .3)
    s.material("HillGrass", (.10, .085, .045), .95)
    s.material("HillRock", (.10, .08, .07), .95)
    s.material("LanternClear", (.9, .93, .95), .03, transmission=.95)
    s.material("BlackIron", (.03, .032, .036), .45, .7)
    s.material("ShrubDark", (.04, .10, .045), .7, doubleSided=True)
    s.material("ShrubLight", (.08, .16, .06), .7, doubleSided=True)
    s.material("BeaconRed", (1.0, .2, .1), .3, emissive=[5, .5, .2])
    steel, granite, glow, brass = "GoldenGateVermilion", "CarvedGranite", "WarmHarborLantern", "PolishedBrass"
    stock = Stock(s)

    water = sea(s, "TwilightBayOcean", "TwilightBayWater", (-.3, 14.5), 0, spread=88, near=12.6, far=2400, rows=50, columns=44, wave=.16, size=2.6, along=.4, calm=90, chop=.035)

    yaw, at = -13, (6, 0, BRIDGE_Z)
    def on_bridge(x, y, z): return turned((x, y, z), yaw, at)
    s.mesh("GoldenGateBridge", tower(), [steel, granite, "BeaconRed"], on_bridge(-SPAN / 2, 0, 0), (0, yaw, 0))
    s.instance("GoldenGateBridge", "GoldenGateTowerRight", on_bridge(SPAN / 2, 0, 0), (0, yaw, 0))
    long = 3.8
    stock.add("BridgePanel", lambda: panel(long), [steel, "BridgeDeckAsphalt", granite])
    stock.add("BridgeLamp", lambda: Mesh().join(tube([(0, 0, 0), (0, 1.5, 0), (.12, 1.72, 0), (.4, 1.75, 0)], .045, 6), slot=0).join(sphere(.17, 12, 8), (.42, 1.62, 0), slot=1), [steel, glow])
    for i in range(-20, 21):
        stock.put("BridgePanel", on_bridge(i * long, DECK, 0), yaw)
        if i % 2 == 0:
            for e in (-1, 1): stock.put("BridgeLamp", on_bridge(i * long + 1.9, DECK, e * 2.6), yaw + 90 * e)
    cables = Mesh()
    for e in (-1, 1):
        xs = [lerp(-SPAN / 2 - 42, SPAN / 2 + 42, i / 90) for i in range(91)]
        xs = sorted(set([x for x in xs if min(abs(x - SPAN / 2), abs(x + SPAN / 2)) > .7] + [-SPAN / 2, SPAN / 2]))
        cables.join(tube([(x, cable_height(x), e * 2.95) for x in xs], .2, 8), slot=0)
        for i in range(-41, 42):
            x = i * long / 2
            if abs(abs(x) - SPAN / 2) < 1.4 or cable_height(x) < DECK + 1: continue
            cables.join(tube([(x, DECK - .1, e * 2.95), (x, cable_height(x), e * 2.95)], .035, 4, caps=False), slot=0)
    s.mesh("BridgeCables", cables, steel, at, (0, yaw, 0))
    pylons = Mesh()
    for x in (-SPAN / 2 - 40, SPAN / 2 + 40):
        pylons.join(box(5, 13, 7.5), (x, -3, 0)).join(box(4.4, 1.2, 6.9), (x, 10, 0))
        for z in (-2.4, -.8, .8, 2.4): pylons.join(box(5.3, 9, .7), (x, 0, z))
    s.mesh("BridgePylons", pylons, granite, at, (0, yaw, 0))
    for i, e in enumerate((-1, 1)):
        for k, z in enumerate((-4.6, 4.6)):
            p, t = on_bridge(e * SPAN / 2 - e * 2.5, .9, z), on_bridge(e * SPAN / 2, 20, z * .7)
            s.tool("object_add_light", name="BridgeTowerGlow" + ("Left" if e < 0 else "Right") + ("" if k else "Back"), kind="spot", position=list(p), target=list(t), color=[1, .6, .28], intensity=1700.0, innerConeDegrees=16, outerConeDegrees=34, castsShadows=False)

    s.mesh("HeadlandLeft", mountain(120, 78, 24, 3, 32, .5, 9), ["HillGrass", "HillRock", "HillRock"], (-92, -1.5, -66), (0, 15, 0))
    s.modifier("HeadlandLeft", "subdivide", levels=1)
    s.modifier("HeadlandLeft", "displace", strength=.5, noiseScale=.35, octaves=6, seed=9)
    s.instance("HeadlandLeft", "HeadlandRight", (108, -1.5, -110), (0, 165, 0), (1.05, .9, 1))
    s.instance("HeadlandLeft", "HeadlandFar", (-10, -3, -420), (0, 100, 0), (2.4, 1.3, 3.2))

    s.mesh("BayBeaconLighthouse", lighthouse(8.5, 1.25, .8, 5, doorway=False, far=True), [granite, steel, "BlackIron", "LanternClear", glow, "CabinGlass", granite, "DeckTeak"], (31.5, 1.7, -60))
    s.mesh("BeaconRock", crag(4.5, 1.8, 5, .6, 40, 12, 3, .4, 1.0), ["HillRock", "HillGrass", "DampStone"], (31.5, 0, -60))
    s.modifier("BeaconRock", "displace", strength=.2, noiseScale=1.4, octaves=5, seed=3)

    s.mesh("TwilightBayYacht", heeled(yacht(8.6, 10.2, -1), 4), ["YachtHullWhite", "DeckTeak", "YachtHullWhite", "CabinGlass", "RigSteel", "YachtSailCream", "SailTape", "StripeBlue"], (-1.4, 0, -20), (0, -72, 0))

    top = .1
    stock.add("PromenadePaving", lambda: slabs(5.2, 4.0, .5, .014, .1, 5), ["HarborCobblestone", "PavingDark", "PavingWarm"], .008)
    for i in range(5):
        for j in range(3): stock.put("PromenadePaving", (-10.4 + i * 5.2, top, 4.6 + j * 4.0), 180 * ((i + j) % 2))
    wall = Mesh()
    rng, x = random.Random(4), -13.0
    while x < 12.9:
        w = min(rng.uniform(1.1, 1.7), 13 - x)
        wall.join(box(w - .014, .24, .62), (x + w / 2, top - .02, 2.3), slot=0)
        for r in range(3): wall.join(box(w - .02, .3, .3), (x + w / 2 + (r % 2) * .3, top - .33 - r * .32, 2.2), slot=1)
        x += w
    s.mesh("PromenadeSeawallCap", wall, [granite, "DampStone"])
    round_edges(s, "PromenadeSeawallCap", .02)
    s.mesh("PromenadeBed", box(26, .5, 13), "DampStone", (0, top - .62, 8.6))

    def bollard():
        m = lathe([(0, 0), (.15, 0), (.15, .05), (.11, .1), (.085, .18), (.07, .24), (.062, .72), (.09, .77), (.09, .82), (.06, .86), (0, .86)], 24)
        return m.join(lantern(.42), (0, .85, 0))
    stock.add("QuayBollard", bollard, ["VerdigrisBronze", glow])
    places = [-9.6, -6.4, -3.2, 0, 3.2, 6.4, 9.6]
    for x in places: stock.put("QuayBollard", (x, top + .22, 2.3))
    chain = Mesh()
    for i in range(24):
        t = (i + .5) / 24
        x, y = lerp(-1.53, 1.53, t), .74 - .28 * 4 * t * (1 - t)
        slope = -.28 * 4 * (1 - 2 * t) / 3.06
        chain.join(torus(.052, .011, 8, 4), (x, y, 0), (90 if i % 2 else 0, 0, atan2(slope, 1) * 180 / pi), (1.45, 1, .8))
    stock.add("QuayChain", lambda: chain, "BlackIron")
    for a, b in zip(places, places[1:]): stock.put("QuayChain", ((a + b) / 2, top + .22, 2.3))

    spot, turn_ = (-4.7, top, 3.9), 24
    rounded_blocks(s, "VerdigrisHarborGate", gate(), ["VerdigrisBronze", "EdoSeigaihaGold", granite, "NightRoof", brass], spot, (0, turn_, 0), .012, 1)
    stock.add("GateLantern", silk_lantern, [glow, brass, "TasselRed"])
    for x, y, k in ((0, 2.2, 1.0), (-1.75, 1.62, .8), (1.75, 1.62, .8)): stock.put("GateLantern", turned((x, y, 0), turn_, spot), turn_, k)
    s.mesh("HarborCrystalFountain", fountain(), ["VerdigrisBronze", brass, "FountainPool", "AquaticCrystalGlow", granite], (3.9, top, 4.9))
    stock.add("QuayShrub", lambda: bush(.42, 4, 520, .1, .8), ["DeckTeak", "ShrubDark", "ShrubLight"])
    stock.add("QuayPot", pot, ["VerdigrisBronze", "DampStone"])
    for x, z in ((-1.55, 3.05), (1.0, 3.05), (6.9, 3.2)):
        stock.put("QuayPot", (x, top, z), 0, .7)
        stock.put("QuayShrub", (x, top + .5, z), x * 50, .95)

    s.tool("environment_set", preset="imperialTwilight", backgroundColor=[.06, .08, .18], exposureStops=-.1, ambientIntensity=.5, hdriRotationDegrees=18.0,
           hdriBackgroundBlur=0.0, hdriVisibleInBackground=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="kodak2383", filmGrain=.03, anamorphicGlare=.12, vignetteIntensity=.2)
    s.tool("configure_atmosphere", fogDensity=.0035, fogColor=[.24, .18, .28], fogHeightFalloff=.06, fogBaseHeight=1.0, fogStartDistance=30.0, fogMaxOpacity=.55)
    s.camera = "TwilightBayCam"
