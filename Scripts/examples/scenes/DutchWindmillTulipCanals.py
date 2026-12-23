"""Dutch Windmill & Tulip Canals: a thatched smock mill among rows of tulips on a canal, with an old stone aqueduct behind."""
from kit import *
from scenes.parts_coast import *

OLD = ["TulipCanalWater", "LeftCanalMeadow", "RightCanalMeadow", "LeftCanalQuay", "RightCanalQuay", "PastoralHillLeft", "PastoralHillCenter", "PastoralHillRight",
       "KinderdijkWindmill", "DistantMeadowWindmill", "ValleyRomanAqueduct", "CanalStoneBridge", "CrimsonTulipSource", "CrimsonTulips", "GoldTulipSource",
       "GoldTulips", "VioletTulipSource", "VioletTulips", "environment_set", "configure_post_process", "configure_atmosphere"]
BANK = .42


def octagon(r, per=1):
    corners = [(r * cos(tau * (i + .5) / 8), r * sin(tau * (i + .5) / 8)) for i in range(8)]
    return [(lerp(a[0], b[0], k / per), lerp(a[1], b[1], k / per)) for a, b in zip(corners, corners[1:] + corners[:1]) for k in range(per)]


def mill():
    """The brick foot, gallery and cap of a smock mill, facing +Z. Slots: 0 brick, 1 white trim, 2 dark timber, 3 plank, 4 green paint, 5 glass, 6 iron."""
    rng, m = random.Random(2), Mesh()
    rows = [[(x, y, z) for x, z in octagon(r)] for r, y in ((2.12, 0), (2.12, .3), (2.02, .3), (1.86, 2.55))]
    brick = Mesh()
    brick.grid(rows, True, 0, False)
    m.join(out(brick))
    m.join(out(_ring(2.16, .28, .09)), slot=1).join(out(_ring(1.95, 2.45, .12)), slot=1)
    side = 2.02 * cos(pi / 8)
    m.join(water_door(.85, 1.75), (0, .12, side - .05), (-3.5, 0, 0))
    n = len(water_door(.85, 1.75).faces)
    m.slots[-n:] = [(1, 4, 6)[k] for k in m.slots[-n:]]
    m.join(box(1.4, .12, .5, .02, 1), (0, 0, side + .28), slot=1)
    for yaw in (45, -45, 90, -90):
        w = square_window(.5, .75)
        w.slots = [(1, 5, 1)[k] for k in w.slots]
        m.join(w, turned((0, .95, side - .1), yaw, (0, 0, 0)), (-4, yaw, 0))
    # Gallery: radial boards, joists, braces and a rail
    inner, reach, y = 1.6, 2.95, 2.62
    for i in range(72):
        a = tau * i / 72
        far = reach / max(cos((a + pi / 8 + pi / 8) % (pi / 4) - pi / 8), .9)
        m.join(box(.232, .045, far - inner), turned((0, y, (inner + far) / 2), a * 180 / pi, (0, 0, 0)), (0, a * 180 / pi, 0), slot=rng.choice((2, 3, 3)))
    for i in range(16):
        yaw = i * 22.5
        m.join(box(.1, .15, reach - inner), turned((0, y - .15, (inner + reach) / 2), yaw, (0, 0, 0)), (0, yaw, 0), slot=2)
        m.join(bar(turned((0, y - 1.05, 1.88), yaw, (0, 0, 0)), turned((0, y - .12, 2.75), yaw, (0, 0, 0)), .09), slot=2)
        m.join(box(.075, .95, .075), turned((0, y, reach - .1), yaw, (0, 0, 0)), (0, yaw, 0), slot=1)
        for h in (.45, .92): m.join(bar(turned((0, y + h, reach - .1), yaw, (0, 0, 0)), turned((0, y + h, reach - .1), yaw + 22.5, (0, 0, 0)), .055), slot=1)
    # Windows in the thatch
    for yaw, h in ((0, 3.5), (90, 4.6), (-90, 3.6), (45, 5.0), (-45, 4.7)):
        r = lerp(1.72, 1.06, (h - 2.7) / 4.0) * cos(pi / 8)
        w = square_window(.4, .55)
        w.slots = [(1, 5, 1)[k] for k in w.slots]
        m.join(w, turned((0, h, r + .02), yaw, (0, 0, 0)), (-8, yaw, 0))
        m.join(box(.78, .05, .5), turned((0, h + .74, r + .08), yaw, (0, 0, 0)), (14, yaw, 0), slot=2)
    m.join(lathe([(0, 6.62), (1.2, 6.62), (1.24, 6.68), (1.24, 6.84), (1.12, 6.88), (0, 6.88)], 48), slot=1)
    # Cap: boarded sides below a thatched boat shape, a windshaft in front and a tail pole behind
    m.join(prism([(-.72, 0), (.72, 0), (.62, .6), (.34, .95), (0, 1.06), (-.34, .95), (-.62, .6)], .07), (0, 6.86, 1.16), slot=4)
    for x in (-.45, -.15, .15, .45): m.join(box(.03, .85 - abs(x) * .5, .02), (x, 6.9, 1.205), slot=1)
    m.join(prism([(-.6, 0), (.6, 0), (.45, .5), (0, .75), (-.45, .5)], .07), (0, 6.86, -1.12), slot=4)
    m.join(lathe([(0, 0), (.17, 0), (.16, .75), (.21, .78), (.21, 1.12), (.12, 1.17), (.1, 1.3), (0, 1.33)], 24), (0, 7.42, 1.0), (82, 0, 0), slot=2)
    m.join(torus(.18, .022, 24, 6), (0, 7.36, 1.5), (82, 0, 0), slot=6)
    for e in (-1, 1): m.join(bar((e * .75, 7.0, -1.2), (e * .18, 2.75, -2.95), .11), slot=2).join(bar((e * 1.05, 6.9, .2), (e * .3, 3.7, -2.55), .08), slot=2)
    m.join(bar((0, 7.1, -1.2), (0, 2.75, -3.05), .17), slot=2)
    m.join(torus(.32, .03, 28, 6), (0, 3.3, -3.0), (0, 0, 90), slot=6)
    return m


def _ring(r, y, h):
    m = Mesh()
    m.grid([[(x, yy, z) for x, z in octagon(rr)] for rr, yy in ((r - .15, y), (r, y), (r, y + h), (r - .15, y + h))], True, 0, False)
    return m


def smock():
    """The thatched body and cap. Slots: 3 straw tones."""
    m = thatch(octagon(1.82, 28), octagon(1.06, 28), 2.66, 6.66, 12, .11, 7, 3, .95, 0, False)
    def cap_line(w, back, front, n=130): return [(p[0], p[1] + (front - back) / 2) for p in rounded(2 * w, front + back, n, 3.2)]
    return m.join(thatch(cap_line(1.2, 1.36, 1.30), cap_line(.10, 1.05, 1.22), 6.84, 8.42, 8, .1, 9, 3, .95, -.55, False))


def sails(long=3.75, wide=.86):
    """Four lattice sails in the XY plane, turning about Z. Slots: 0 stock, 1 lattice, 2 canvas, 3 red trim."""
    m = Mesh()
    for k in range(4):
        one = Mesh()
        one.join(bar((0, -.1, 0), (0, long, .02), .13, .16), slot=0)
        n = 17
        for i in range(n):
            y = .75 + (long - .82) * i / (n - 1)
            one.join(bar((-.2, y, .06 + .02 * i / n), (wide, y, -.10 + .06 * i / n), .028), slot=1)
        for x, z in ((wide, -.08), (wide * .66, -.03), (wide * .33, .02), (-.2, .07)):
            one.join(bar((x, .75, z - .02), (x, long - .06, z + .04), .03), slot=1)
        rows = [[(lerp(.07, wide * .97, i / 8), y, .10 - .13 * i / 8 + .035 * sin(pi * i / 8) + .012 * sin(y * 9 + i)) for i in range(9)] for y in (lerp(.95, long - .12, j / 14) for j in range(15))]
        one.join(sheet(rows, 2))
        one.join(bar((-.05, long - .02, .03), (wide, long - .02, .0), .06), slot=3)
        for y in (1.3, 2.3, 3.2): one.join(tube([(.0, y, .11), (.25, y - .12, .1)], .008, 4), slot=3)
        m.join(one, (0, 0, .1 * (k % 2)), (0, 0, 90 * k))
    return m.join(cylinder(.17, .16, 20, bevel=.03), (0, 0, .12), (90, 0, 0), slot=3).join(sphere(.09, 16, 8), (0, 0, .29), slot=3)


def aqueduct_bay(w=5.6, low=4.6, high=3.2, deep=1.5):
    """One bay of a two-tier aqueduct, with a pier at each end's half. Slots: 0 stone, 1 pale trim, 2 dark joints."""
    rng, m = random.Random(9), Mesh()
    def tier(y0, tall, span, d, count, seed):
        bay = w / count
        for b in range(count):
            cx = -w / 2 + (b + .5) * bay
            r = span / 2
            spring = tall - r - .55
            for e in (-1, 1):
                side = (bay - span) / 2
                x = cx + e * (span / 2 + side / 2)
                rows = max(2, round(spring / .42))
                for i in range(rows):
                    m.join(box(side + rng.uniform(-.03, .02), spring / rows - .018, d + rng.uniform(-.05, .02)), (x, y0 + i * spring / rows, 0), slot=0)
                m.join(box(side + .16, .14, d + .16), (x, y0 + spring - .02, 0), slot=1)
            n = 13
            for i in range(n):
                a, c = pi * i / n + .012, pi * (i + 1) / n - .012
                q = [(cx + rr * cos(t), y0 + spring + .12 + rr * sin(t)) for rr, t in ((r, a), (r + .42, a), (r + .42, c), (r, c))]
                m.join(out(prism(q, d + .05)), slot=1)
            # Spandrels behind the arch stones
            steps = 14
            for z, s_ in ((d / 2 - .05, 1), (-d / 2 + .05, -1)):
                xs = [cx - bay / 2 + bay * i / steps for i in range(steps + 1)]
                low_ = [(x, y0 + spring + .12 + (sqrt(max(0, (r + .2) ** 2 - (x - cx) ** 2))), z) for x in xs]
                top_ = [(x, y0 + tall, z) for x in xs]
                m.join(sheet([low_, top_] if s_ > 0 else [low_[::-1], top_[::-1]], 0, False))
        m.join(box(w, .16, d + .34), (0, y0 + tall - .02, 0), slot=1).join(box(w, .1, d + .18), (0, y0 + tall - .12, 0), slot=1)
    tier(0, low, 4.0, deep, 1, 1)
    tier(low + .14, high, 1.75, deep * .72, 2, 2)
    m.join(box(w, .55, .22), (0, low + high + .28, deep * .3), slot=0).join(box(w, .55, .22), (0, low + high + .28, -deep * .3), slot=0)
    return m.join(box(w, .09, .32), (0, low + high + .83, deep * .3), slot=1).join(box(w, .09, .32), (0, low + high + .83, -deep * .3), slot=1)


def reeds(count=60, seed=4):
    """A clump of reeds. Slots: 0 leaves, 1 heads."""
    rng, m = random.Random(seed), Mesh()
    for i in range(count):
        a, r, h = rng.uniform(0, tau), .32 * sqrt(rng.random()), rng.uniform(.55, 1.15)
        x, z, lean, b = r * cos(a) * 1.6, r * sin(a), rng.uniform(.05, .3), rng.uniform(0, tau)
        w = .013
        q = [(x - w, 0, z), (x + w, 0, z), (x + w * .8 + lean * .4 * cos(b), h * .6, z + lean * .4 * sin(b)), (x + lean * cos(b), h, z + lean * sin(b)), (x - w * .8 + lean * .4 * cos(b), h * .6, z + lean * .4 * sin(b))]
        m.face([m.point(p) for p in q], 0, True)
        if i % 6 == 0:
            m.join(tube([(x, 0, z), (x + .04, h * 1.15, z)], .006, 4, caps=False), slot=0).join(tube([(x + .04, h * 1.12, z), (x + .05, h * 1.12 + .15, z)], .019, 6), slot=1)
    return m


def build(s):
    s.base(drop=OLD, change={
        "CausticCanalWater": dict(baseColor=[.045, .11, .085, 1], metallic=0.0, roughness=.9, clearcoat=0.0, patternScale=2.2),
        "AqueductSandstone": dict(baseColor=[.50, .37, .25, 1], roughness=.92, patternScale=1.0),
        "AqueductKeystone": dict(baseColor=[.56, .46, .34, 1], roughness=.85, surfacePattern="none"),
        "WindmillThatchBody": dict(baseColor=[.34, .245, .15, 1], roughness=.95, surfacePattern="none", doubleSided=True),
        "WindmillOakTimber": dict(baseColor=[.10, .06, .035, 1], roughness=.75, surfacePattern="woodGrain", patternScale=3),
        "WindmillLinenSail": dict(baseColor=[.72, .66, .54, 1], roughness=.85, surfacePattern="none", doubleSided=True),
        "DutchMeadowGrass": dict(baseColor=[.085, .175, .035, 1], roughness=.95, patternScale=1.2),
        "CanalStoneWall": dict(baseColor=[.30, .28, .25, 1], roughness=.85, surfacePattern="none"),
        "GardenSoil": dict(baseColor=[.085, .055, .035, 1]),
        "TulipFoliage": dict(baseColor=[.10, .27, .075, 1], subsurface=0.0, doubleSided=True),
        "TulipCrimson": dict(baseColor=[.70, .018, .035, 1], roughness=.45, clearcoat=0.0, doubleSided=True),
        "TulipSunGold": dict(baseColor=[.90, .52, .02, 1], roughness=.45, clearcoat=0.0, doubleSided=True),
        "TulipRoyalViolet": dict(baseColor=[.28, .045, .42, 1], roughness=.45, clearcoat=0.0, doubleSided=True),
        "DutchMorningSun": dict(position=[17, 14, 13], intensity=5.8)})
    s.material("CrimsonDeep", (.48, .010, .03), .5, doubleSided=True)
    s.material("GoldDeep", (.85, .34, .015), .5, doubleSided=True)
    s.material("VioletDeep", (.17, .02, .30), .5, doubleSided=True)
    s.material("StrawB", (.26, .185, .11), .95, doubleSided=True)
    s.material("StrawC", (.40, .30, .185), .95, doubleSided=True)
    s.material("MillBrick", (.36, .13, .08), .9, surfacePattern="brick", patternScale=4.5)
    s.material("MillWhite", (.74, .73, .69), .6)
    s.material("MillPlank", (.20, .13, .08), .8, surfacePattern="woodGrain", patternScale=3)
    s.material("MillGreen", (.02, .11, .06), .5)
    s.material("MillRed", (.45, .035, .025), .5)
    s.material("DarkGlass", (.03, .045, .05), .06)
    s.material("BlackIron", (.03, .03, .035), .5, .7)
    s.material("CanalSurface", (.05, .11, .09), .03, transmission=.24, ior=1.33)
    s.material("DampStone", (.10, .11, .075), .45)
    s.material("StoneB", (.24, .225, .20), .85)
    s.material("PathGravel", (.36, .30, .22), .95)
    s.material("GrassA", (.13, .25, .045), .65, doubleSided=True)
    s.material("GrassB", (.08, .17, .03), .7, doubleSided=True)
    s.material("ReedHead", (.13, .065, .03), .95)
    s.material("PoplarA", (.09, .20, .04), .65, doubleSided=True)
    s.material("PoplarB", (.05, .13, .03), .7, doubleSided=True)
    s.material("BarkBrown", (.15, .105, .07), .9)
    s.material("BoatGreen", (.03, .15, .10), .4)
    s.material("BoatWood", (.30, .17, .08), .6)
    s.material("JointShadow", (.2, .15, .1), .95)
    rng = random.Random(4)
    stock = Stock(s)

    # Canal: clear water over a pale bed, between stone edges
    s.mesh("CanalBed", heightfield(8, 72, lambda x, z: -.75 + .06 * fbm(x, z, 0, 3), 8, 40), "CausticCanalWater", (0, 0, -20))
    sea(s, "TulipCanalWater", "CanalSurface", (.45, 15.6), 0, spread=60, near=1.6, far=75, rows=44, columns=26, wave=.05, size=1.0, along=.6, calm=30, chop=.022)
    land = lambda x, z: BANK - .02 + .035 * fbm(x * .9, z * .9, 5, 4)
    s.mesh("LeftCanalMeadow", heightfield(40, 70, land, 24, 36), "DutchMeadowGrass", (-23.3, 0, -20))
    s.modifier("LeftCanalMeadow", "subdivide", levels=1)
    s.instance("LeftCanalMeadow", "RightCanalMeadow", (23.3, 0, -20), (0, 180, 0))
    edge, z = Mesh(), -46.0
    while z < 14:
        d = rng.uniform(.7, 1.25)
        edge.join(box(.44, .15, d - .015), (-3.12, BANK - .09 + rng.uniform(-.008, .008), z + d / 2), slot=0)
        for r in range(3): edge.join(box(.3, .24, d - .02), (-3.13 - rng.uniform(0, .025), BANK - .34 - r * .25, z + d / 2 + (r % 2) * .3), slot=2 if r else 1)
        z += d
    s.mesh("LeftCanalQuay", edge, ["CanalStoneWall", "StoneB", "DampStone"])
    round_edges(s, "LeftCanalQuay", .018, 1)
    s.instance("LeftCanalQuay", "RightCanalQuay", (0, 0, -32), (0, 180, 0))

    # Windmills
    parts = (("", mill, ["MillBrick", "MillWhite", "WindmillOakTimber", "MillPlank", "MillGreen", "DarkGlass", "BlackIron"]),
             ("Thatch", smock, ["WindmillThatchBody", "StrawB", "StrawC"]),
             ("Sails", sails, ["WindmillOakTimber", "WindmillOakTimber", "WindmillLinenSail", "MillRed"]))
    for name, at, yaw, k, spin in (("KinderdijkWindmill", (-8.0, BANK - .05, -8.6), 30, 1.0, 24), ("DistantMeadowWindmill", (13.5, BANK - .05, -25), -28, 1.0, 58), ("FarMeadowWindmill", (-25, BANK - .05, -36), 20, 1.0, 10)):
        for part, make, materials in parts:
            local, rot = ((0, 7.33, 1.98), (-8, yaw, 0)) if part == "Sails" else ((0, 0, 0), (0, yaw, 0))
            if name == "KinderdijkWindmill":
                m = make()
                if part == "Sails": m.bend(lambda x, y, z: rotate((x, y, z), (0, 0, spin)))
                s.mesh(name + part, m, materials, turned(local, yaw, at), rot)
            else: s.instance("KinderdijkWindmill" + part, name + part, turned(mul(local, k), yaw, at), rot, k)

    # Aqueduct and bridge
    stock.add("ValleyRomanAqueduct", aqueduct_bay, ["AqueductSandstone", "AqueductKeystone", "JointShadow"])
    for i in range(9):
        p = turned(((i - 4) * 5.6, 0, 0), -6, (2.0, -.1, -33))
        stock.put("ValleyRomanAqueduct", p, -6)
    s.mesh("AqueductWater", box(50.4, .05, .7), "CanalSurface", (2.0, 8.3, -33), (0, -6, 0))
    footbridge(s, "CanalStoneBridge", ["MillBrick", "AqueductKeystone", "CanalStoneWall"], (0, 0, -10.5), span=5.7, width=2.0, rise=1.45, thick=BANK + .05, landing=1.5, parapet=.7, sides=24)

    # Tulip fields: strips of one colour, with soil between them
    colours = {"Crimson": ["TulipFoliage", "TulipCrimson", "CrimsonDeep"], "Gold": ["TulipFoliage", "TulipSunGold", "GoldDeep"], "Violet": ["TulipFoliage", "TulipRoyalViolet", "VioletDeep"]}
    stock.add("CrimsonTulips", lambda: tulips(2.0, .95, 4, .182, 3, .42), colours["Crimson"])
    stock.variant("GoldTulips", "CrimsonTulips", colours["Gold"])
    stock.variant("VioletTulips", "CrimsonTulips", colours["Violet"])
    soil = lambda x, z: .06 * fbm(x * 3, z * 3, 0, 4) + .10 * smoothstep(1.0, .8, abs(x) / .62)
    stock.add("SoilBed", lambda: heightfield(1.35, 2.06, soil, 18, 24), "GardenSoil")
    order = ("Crimson", "Gold", "Violet", "Crimson", "Gold", "Violet")
    for side in (-1, 1):
        for c, colour in enumerate(order):
            x = side * (4.75 + c * 1.45)
            for i in range(13):
                z = 9.4 - i * 2.0
                if side < 0 and abs(x + 8.0) < 3.5 and -12.2 < z < -4.8: continue
                if side > 0 and z < -14 and abs(x - 13.5) < 3.6: continue
                if abs(z + 10.5) < 1.7 and abs(x) < 5.4: continue
                stock.put("SoilBed", (x, BANK - .04, z), 180 * (i % 2))
                stock.put(colour + "Tulips", (x, BANK + .03, z), 90 + 180 * ((i + c) % 2))

    # Grass, reeds, poplars, a moored boat
    stock.add("BankGrass", lambda: grass(1.5, .7, 330, .17, 3), ["GrassA", "GrassB"])
    for side in (-1, 1):
        for i in range(34):
            z = 11.0 - i * 1.25
            if abs(z + 10.5) < 1.4: continue
            stock.put("BankGrass", (side * (3.68 + rng.uniform(-.06, .1)), BANK - .02, z), 90 + rng.uniform(-12, 12), rng.uniform(.8, 1.2))
    for i in range(16):
        a = tau * i / 16
        stock.put("BankGrass", (-8.0 + 2.5 * sin(a), BANK - .02, -8.6 + 2.5 * cos(a)), a * 180 / pi, rng.uniform(.9, 1.4))
    stock.add("CanalReeds", reeds, ["GrassB", "ReedHead"])
    for x, z in ((-2.75, 1.2), (-2.7, .2), (2.7, -3.4), (2.75, -4.6), (-2.7, -5.4), (2.75, 5.2), (-2.75, -16), (2.7, -17), (2.75, -19)): stock.put("CanalReeds", (x, -.25, z), rng.uniform(0, 360), rng.uniform(.8, 1.15))
    stock.add("Poplar", lambda: cypress(8.5, 5, 1500), ["BarkBrown", "PoplarA", "PoplarB"])
    for i in range(22):
        x = -44 + i * 4.3
        if abs(x) < 4: continue
        stock.put("Poplar", (x + rng.uniform(-.6, .6), .3, -44 + rng.uniform(-2, 2)), rng.uniform(0, 360), (rng.uniform(1.2, 1.7), rng.uniform(.8, 1.25), rng.uniform(1.2, 1.7)))
    stock.add("FieldTree", lambda: trim(tree(5.4, 8, 1500, .26, .46, .55), .028), ["BarkBrown", "PoplarA", "PoplarB"])
    for x, z, k in ((18.5, -13, .8), (-15.5, -17, .95), (21, -29, 1.2), (-19, -27, 1.1), (7.6, -28.5, .8), (28, -20, 1.1)): stock.put("FieldTree", (x, BANK - .05, z), x * 40, k)
    s.mesh("CanalPunt", skiff(3.6), ["BoatGreen", "BoatWood", "MillWhite", "BlackIron"], (2.05, 0, .2), (0, 172, 0))
    s.mesh("PuntPost", cylinder(.06, 1.5, 14, .05, .015), "MillPlank", (2.72, -.5, 2.2))
    s.mesh("PuntRope", tube([(2.72, .75, 2.2), (2.5, .5, 2.12), (2.2, .52, 1.95)], .013, 6), "ReedHead")

    s.mesh("PastoralHills", heightfield(230, 60, lambda x, z: 9 * smoothstep(1.0, .1, abs(z) / 30) * (.55 + .5 * noise(x * .025, z * .03, 0, 4)) - .6, 44, 14), "DutchMeadowGrass", (0, 0, -82))

    s.tool("environment_set", preset="tropicalLagoon", backgroundColor=[.28, .66, .98], exposureStops=-.45, ambientIntensity=.45, hdriRotationDegrees=95.0,
           hdriBackgroundBlur=0.0, hdriVisibleInBackground=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="fujiVelvia", filmGrain=.01, vignetteIntensity=.16)
    s.tool("configure_atmosphere", fogDensity=.0035, fogColor=[.66, .78, .86], fogHeightFalloff=.06, fogBaseHeight=2.8, fogStartDistance=26.0, fogMaxOpacity=.36)
    s.camera = "DutchCanalCam"
