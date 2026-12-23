"""A garden pavilion at dusk: fluted travertine columns, a brass spiral stair to the roof, a pool and a courtyard tree."""
from scenes.parts_landmark import *

STAIR = (-1.1, 0, -.35)
RISE = 3.64


def roof_slab(width, depth, height, hole_at, hole):
    """A slab on Y = 0 with a round opening."""
    x0, z0 = hole_at
    angles = sorted({tau * k / 64 for k in range(64)} | {atan2(-(sz * depth / 2 - z0), sx * width / 2 - x0) % tau for sx in (-1, 1) for sz in (-1, 1)})
    outer, inner = [], []
    for a in angles:
        c, d = cos(a), -sin(a)
        reach = min(((width / 2 if c > 0 else -width / 2) - x0) / c if abs(c) > 1e-9 else 1e9, ((depth / 2 if d > 0 else -depth / 2) - z0) / d if abs(d) > 1e-9 else 1e9)
        outer.append((x0 + c * reach, -(z0 + d * reach)))
        inner.append((x0 + c * hole, -(z0 + d * hole)))
    m = Mesh()
    return m.join(prism(outer, height, hole=inner), (0, height / 2, 0), (-90, 0, 0))


def tread(steps=16, turns=1.12, inner=.09, outer=1.12):
    """One step of the stair with its baluster, from the X axis. Slots: 0 brass, 1 walnut."""
    m, sweep = Mesh(), 360 * turns / steps * 1.16
    m.join(lathe([(inner, -.045), (outer, -.045), (outer, 0), (outer - .02, .004), (inner, .004)], 5, sweep=sweep, smooth=True, crease=20))
    for a in (0, -sweep * pi / 180):
        quad(m, [(inner * cos(a), -.045, inner * sin(a)), (outer * cos(a), -.045, outer * sin(a)), (outer * cos(a), .004, outer * sin(a)), (inner * cos(a), .004, inner * sin(a))][:: 1 if a else -1])
    pad = lathe([(inner + .1, .004), (inner + .1, .016), (outer - .06, .016), (outer - .06, .004)][::-1], 5, sweep=sweep - 5, crease=20, slot=1)
    m.join(pad, rot=(0, 2.5, 0))
    for part in (.25, .75):
        a = -sweep / 1.16 * part * pi / 180
        x, z, lift = (outer - .035) * cos(a), (outer - .035) * sin(a), RISE / steps * part
        m.join(cylinder(.011, .92 + lift - .02, 10), (x, 0, z))
        for y in (.3, .62): m.join(sphere(.02, 10, 6), (x, y + lift * .5, z), scale=(1, 1.6, 1))
    return m


def stair_core(steps=16, turns=1.12, outer=1.12):
    """The post, the handrail and the string of the stair."""
    m = Mesh()
    m.join(lathe([(0, 0), (.24, 0), (.24, .02), (.16, .035), (.12, .07), (.09, .1), (.09, RISE + .95), (.12, RISE + .97), (.12, RISE + 1.0), (.07, RISE + 1.03), (.09, RISE + 1.09), (.0, RISE + 1.17)], 40))
    n = 90
    def helix(r, lift, extra=0.0): return [(r * cos(a), RISE * i / n + lift, -r * sin(a)) for i, a in ((i, tau * turns * i / n) for i in range(n + 1))]
    rail = helix(outer - .035, .94 + RISE / steps * .9)
    m.join(tube(rail, .024, 10))
    m.join(sphere(.045, 18, 12), rail[0]).join(sphere(.04, 18, 12), rail[-1])
    m.join(tube(helix(outer + .005, .1), .018, 6))
    return m


def lounge_chair():
    """A low armchair with a bent frame and loose cushions. Slots: 0 teak, 1 linen, 2 brass."""
    m = Mesh()
    m.join(box(.66, .15, .66, .055, 3), (0, .27, .02), (-5, 0, 0), slot=1)
    m.join(box(.66, .62, .15, .055, 3), (0, .36, -.34), (-17, 0, 0), slot=1)
    m.join(box(.46, .26, .12, .05, 3), (0, .44, -.2), (-24, 0, 0), slot=1)
    for sx in (-1, 1):
        x = sx * .38
        m.join(tube(curve([(x, 0, .34), (x, .3, .33), (x, .5, .28), (x, .52, .0), (x, .5, -.3), (x, .28, -.42), (x, 0, -.5)], 5), .021, 8))
        m.join(box(.075, .025, .52, .01, 2), (x, .52, .0))
    for z, y in ((.3, .24), (-.36, .24), (-.44, .62)): m.join(tube([(-.38, y, z), (.38, y, z)], .017, 8))
    return m


def hedge(long=2.0, height=1.1, deep=.6, leaves=2300, seed=1):
    """A clipped hedge. Slots: 0 dark core, 1 and 2 leaves."""
    rng, m = random.Random(seed), Mesh()
    m.join(box(long, height * .95, deep * .86, .05, 1))
    for _ in range(leaves):
        side = rng.random()
        x = rng.uniform(-long / 2, long / 2)
        if side < .36: p, n = (x, height * rng.uniform(.96, 1.02), rng.uniform(-deep / 2, deep / 2)), (0, 1, 0)
        else:
            s = 1 if side < .68 else -1
            p, n = (x, height * rng.random(), s * deep * rng.uniform(.44, .5)), (0, .5, s)
        kit._leaf(m, p, n, .085, rng, rng.choice((1, 1, 2)))
    return m


def build(s):
    s.tool("scene_new", template="empty", name="ModernPavilion")
    s.material("TravertineStone", (.62, .52, .4), .55, surfacePattern="venetianPlaster", patternScale=2.6)
    s.material("TravertinePale", (.68, .6, .49), .48, surfacePattern="marble", patternScale=1.0)
    s.material("BrushedBrass", (.88, .62, .25), .25, 1.0)
    s.material("DarkSlate", (.10, .105, .12), .35, clearcoat=.35, clearcoatRoughness=.15, surfacePattern="venetianPlaster", patternScale=2.0)
    s.material("DarkSlate2", (.135, .137, .145), .42, clearcoat=.3, clearcoatRoughness=.2, surfacePattern="venetianPlaster", patternScale=2.0)
    s.material("OliveBark", (.2, .145, .1), .9)
    s.material("OliveLeaf", (.2, .27, .11), .55, doubleSided=True)
    s.material("OliveLeafDark", (.09, .14, .06), .6, doubleSided=True)
    s.material("CypressFoliage", (.045, .1, .035), .7, doubleSided=True)
    s.material("CypressFoliageLight", (.09, .17, .05), .65, doubleSided=True)
    s.material("ReflectiveWater", (.015, .07, .09), .03, clearcoat=1.0, surfacePattern="waterRipples", patternScale=2.6)
    s.material("PoolTile", (.03, .2, .25), .2, clearcoat=.6)
    s.material("WalnutSlat", (.24, .12, .055), .42, surfacePattern="woodGrain", patternScale=5.0)
    s.material("Linen", (.66, .6, .5), .9)
    s.material("Rug", (.35, .13, .07), .95, surfacePattern="persianCarpetWeave", patternScale=1.6)
    s.material("LampGlow", (1, .85, .6), .4, emissive=[2.6, 1.6, .75])
    s.material("LawnGrass", (.055, .11, .025), .9)
    s.material("BladeLight", (.13, .24, .05), .7, doubleSided=True)
    s.material("BladeDark", (.07, .15, .03), .75, doubleSided=True)
    s.material("Soil", (.06, .04, .028), .95)
    s.material("PotGlaze", (.05, .09, .12), .3, clearcoat=.6)
    s.material("HillRock", (.12, .12, .14), .95)

    top = .36
    pool = (3.35, .55, 1.15, 1.95)
    s.mesh("TerraceDeck", box(.592, .07, .592, .007, 1), "DarkSlate", (-4.5, top - .07, -3.3))
    s.mesh("TerraceDeck_B", box(.592, .07, .592, .007, 1), "DarkSlate2", (-3.9, top - .07, -3.3))
    for i in range(16):
        for j in range(12):
            x, z = -4.5 + .6 * i, -3.3 + .6 * j
            if (abs(x - pool[0]) < pool[2] + .1 and abs(z - pool[1]) < pool[3] + .1) or (x > 2.6 and z < -2.0) or (j == 0 and i < 2): continue
            s.instance(("TerraceDeck", "TerraceDeck_B")[(i * 7 + j * 5 + i * j) % 3 % 2], f"Deck_{i}_{j}", (x, top - .07, z), (0, 90 * ((i + j) % 4), 0))
    base = Mesh()
    base.join(box(9.5, .27, 7.1), (0, .0, 0)).join(box(9.72, .06, 7.32, .02, 2), (0, .225, 0), slot=1)
    base.join(box(10.1, .14, 7.7, .02, 2), (0, 0, 0), slot=1)
    s.mesh("TerraceBase", base, ["TravertineStone", "TravertinePale"])
    x, z, w, d = pool
    rim = Mesh()
    for k in range(6):
        for sx in (-1, 1): rim.join(box(.3, .06, d / 3 - .008, .014, 2), (x + sx * w, top, z - d + d / 3 * (k + .5)))
    for k in range(4):
        for sz in (-1, 1): rim.join(box((2 * w + .3) / 4 - .008, .06, .3, .014, 2), (x - w - .15 + (2 * w + .3) / 4 * (k + .5), top, z + sz * (d + .15)))
    s.mesh("PoolCoping", rim, "TravertinePale")
    tiles = Mesh()
    for k in range(18):
        for sx in (-1, 1): tiles.join(box(.02, .09, d / 9 - .006, .003, 1), (x + sx * (w - .14), top - .05, z - d + d / 9 * (k + .5)))
    s.mesh("PoolTiles", tiles, "PoolTile")
    s.tool("object_add_primitive", kind="plane", name="ReflectingPool", width=2 * w - .26, depth=2 * d, translation=[x, top - .005, z], material="ReflectiveWater")

    spots = [(cx, cz) for cx in (-3.9, -.95, 2.0) for cz in (1.75, -2.45)]
    for k, (cx, cz) in enumerate(spots):
        name = ("ColumnFL", "ColumnBL", "ColumnFM", "ColumnBM", "ColumnFR", "ColumnBR")[k]
        if k: s.instance("ColumnFL", name, (cx, top, cz))
        else: s.mesh(name, slim_column(3.2, .2), "TravertineStone", (cx, top, cz))
    middle, width, depth = (-.95, -.35), 7.1, 5.3
    hole = (STAIR[0] - middle[0], STAIR[2] - middle[1])
    s.mesh("RoofCanopy", roof_slab(width, depth, .30, hole, 1.3), "TravertineStone", (middle[0], top + 3.34, middle[1]))
    trim = roof_slab(width + .16, depth + .16, .07, hole, 1.33)
    s.mesh("RoofCornice", trim, "TravertinePale", (middle[0], top + 3.57, middle[1]))
    s.mesh("RoofBeam", box(width - .3, .16, .34, .015, 1), "TravertinePale", (middle[0], top + 3.2, 1.75))
    s.instance("RoofBeam", "RoofBeam2", (middle[0], top + 3.2, -2.45))
    slats, cut = Mesh(), 1.36
    for k in range(38):
        x = -width / 2 + .25 + (width - .5) * k / 37
        gap = abs(x - hole[0])
        reach = sqrt(cut * cut - gap * gap) if gap < cut else 0
        parts = [(-1.92, 1.92)] if not reach else [(-1.92, hole[1] - reach), (hole[1] + reach, 1.92)]
        for a, b in parts: slats.join(box(.06, .07, b - a), (x, 0, (a + b) / 2))
    s.mesh("CeilingSlats", slats, "WalnutSlat", (middle[0], top + 3.27, middle[1]))

    steps, turns = 16, 1.12
    foot = (STAIR[0], top, STAIR[2])
    for k in range(steps):
        spot, turn = add(foot, (0, RISE * (k + 1) / steps, 0)), 360 * turns * k / steps + 95
        if k: s.instance("PavilionStaircase_Step", f"PavilionStaircase_Step{k + 1}", spot, (0, turn, 0))
        else: s.mesh("PavilionStaircase_Step", tread(), ["BrushedBrass", "WalnutSlat"], spot, (0, turn, 0))
    s.mesh("PavilionStaircase", stair_core(), "BrushedBrass", foot, (0, 95, 0))
    s.mesh("RoofRailing", railing(1.735, .95, .115, 1.735, .009, .022), "BrushedBrass", (-3.6, top + 3.64, 2.2))
    for k in range(1, 4): s.instance("RoofRailing", f"RoofRailing{k + 1}", (-3.6 + 1.735 * k, top + 3.64, 2.2))
    for k in range(4): s.instance("RoofRailing", f"RoofRailing_B{k + 1}", (-3.6 + 1.735 * k, top + 3.64, -2.9))
    for k in range(3):
        for sx in (-1, 1): s.instance("RoofRailing", f"RoofRailing_{'LR'[sx > 0]}{k + 1}", (middle[0] + sx * 3.45, top + 3.64, -2.05 + 1.7 * k), (0, 90, 0), (.98, 1, 1))

    s.mesh("CourtyardTree", far_tree(3.9, 21, 3300, .15, .42, .5, twig=.009), ["OliveBark", "OliveLeaf", "OliveLeafDark"], (3.9, top + .1, -2.9), (0, 200, 0))
    bed = Mesh()
    for a, b, turn in ((0, .82, 0), (0, -.82, 0), (.82, 0, 90), (-.82, 0, 90)): bed.join(box(1.84 if not turn else 1.44, .34, .2, .02, 2), (a, 0, b), (0, turn, 0))
    bed.join(heightfield(1.5, 1.5, lambda x, z: .27 + .04 * fbm(x * 2, z * 2), 10, 10), slot=1)
    s.mesh("TreePlanter", bed, ["TravertinePale", "Soil"], (3.9, top - .12, -2.9))

    # Furniture under the roof.
    s.tool("object_add_primitive", kind="cube", name="LoungeRug", size=1.0, translation=[.62, top + .008, .35], scale=[2.0, .016, 2.7], material="Rug")
    s.mesh("LoungeChair", lounge_chair(), ["WalnutSlat", "Linen", "BrushedBrass"], (.62, top + .016, -.55))
    s.instance("LoungeChair", "LoungeChair2", (.62, top + .016, 1.2), (0, 180, 0))
    table = lathe([(0, .34), (.36, .34), (.37, .35), (.37, .37), (.36, .38), (0, .38)], 48)
    for (tx, _, tz), turn in around(3, .22): table.join(tube([(tx * .3, .34, tz * .3), (tx * 1.2, 0, tz * 1.2)], .014, 8), slot=1)
    table.join(lathe([(0, .38), (.05, .38), (.085, .45), (.08, .5), (.05, .56), (.03, .57), (.035, .61), (.028, .61), (.025, .57)], 28), (.1, 0, .06), slot=2)
    for k in range(2): table.join(box(.2, .025, .14, .004, 1), (-.12, .38 + .026 * k, -.05), (0, 18 + 20 * k, 0), slot=3 - k)
    s.mesh("LoungeTable", table, ["TravertinePale", "BrushedBrass", "PotGlaze", "Linen"], (.55, top + .016, .33))
    pot = lathe([(0, 0), (.17, 0), (.19, .02), (.27, .3), (.28, .46), (.26, .5), (.28, .53), (.28, .56), (.245, .56), (.24, .5), (0, .49)], 36, 3)
    pot.join(bush(.42, 5, 620, .15, .9), (0, .48, 0))
    s.mesh("PottedShrub", pot, ["OliveBark", "CypressFoliageLight", "CypressFoliage", "PotGlaze"], (-4.2, top, 2.6))
    for k, (px, pz, size) in enumerate(((-4.2, .2, .85), (1.55, -2.7, .9), (2.0, 2.75, .8), (-2.4, -2.8, 1.0)), 2): s.instance("PottedShrub", f"PottedShrub{k}", (px, top, pz), (0, 65 * k, 0), size)
    lantern = Mesh()
    lantern.join(box(.26, .02, .26, .004, 1)).join(box(.26, .02, .26, .004, 1), (0, .4, 0)).join(cylinder(.035, .16, 16), (0, .02, 0), slot=1)
    for sx in (-1, 1):
        for sz in (-1, 1): strut(lantern, (sx * .115, .02, sz * .115), (sx * .115, .4, sz * .115), .016)
    lantern.join(torus(.06, .006, 20, 6), (0, .47, 0), (90, 0, 0))
    lights = [(-2.9, 2.75), (.4, 2.85), (2.05, -1.2), (-3.2, -1.7)]
    for k, (lx, lz) in enumerate(lights):
        if k: s.instance("FloorLantern", f"FloorLantern{k + 1}", (lx, top, lz), (0, 20 * k, 0))
        else: s.mesh("FloorLantern", lantern, ["BrushedBrass", "LampGlow"], (lx, top, lz))
        s.tool("object_add_light", name=f"LanternGlow{k + 1}", kind="point", position=[lx, top + .3, lz], color=[1, .62, .28], intensity=1.6, range=5.0, castsShadows=False)
    down = lathe([(0, 0), (.055, 0), (.055, .012), (0, .012)], 20)
    down.join(torus(.062, .009, 24, 6), (0, .006, 0), slot=1)
    for k, (dx, dz) in enumerate(((-3.0, .95), (-3.0, -1.65), (1.05, .95), (1.05, -1.65))):
        if k: s.instance("CeilingLight", f"CeilingLight{k + 1}", (dx, top + 3.245, dz))
        else: s.mesh("CeilingLight", down, ["LampGlow", "BrushedBrass"], (dx, top + 3.245, dz))
        s.tool("object_add_light", name=f"CeilingGlow{k + 1}", kind="point", position=[dx, top + 2.95, dz], color=[1, .7, .4], intensity=11.0, range=9.0, castsShadows=True)

    s.tool("animation_create_turntable", mode="orbitCamera", frameCount=72, fps=24, elevationDegrees=16.0, clipName="PavilionOrbit360")

    # The garden, added after the orbit so that the orbit frames the pavilion.
    s.tool("object_add_primitive", kind="plane", name="Lawn", size=150.0, translation=[0, 0, 0], material="LawnGrass")
    s.mesh("LawnGrassPatch", grass(3, 3, 1400, .13, 3), ["BladeLight", "BladeDark"], (4.6, 0, 5.6))
    n = 1
    for i in range(-3, 5):
        for j in range(-2, 5):
            gx, gz = 1.6 + 3 * i, -.4 + 3 * j
            if abs(gx) < 3.6 and abs(gz) < 2.4 or (gx, gz) == (4.6, 5.6): continue
            n += 1
            s.instance("LawnGrassPatch", f"LawnGrassPatch{n}", (gx, 0, gz), (0, 90 * ((i * 3 + j) % 4), 0))
    for i in range(8):
        for j in range(3):
            gx, gz = -7 + 2.1 * i, 5.9 + 1.5 * j
            s.instance("LawnGrassPatch", f"LawnGrassNear_{i}_{j}", (gx, 0, gz), (0, 35 + 57 * (i + 3 * j), 0), (.98, .85, .98))
    s.mesh("SteppingStone", box(1.5, .125, .62, .02, 2), "TravertinePale", (-.6, 0, 4.4))
    for k in range(1, 6): s.instance("SteppingStone", f"SteppingStone{k + 1}", (-.6 + .1 * k * k, 0, 4.4 + .95 * k), (0, -5 * k, 0))
    s.mesh("GardenHedge", hedge(), ["CypressFoliage", "CypressFoliage", "CypressFoliageLight"], (-9, 0, -7.6))
    for k in range(1, 11): s.instance("GardenHedge", f"GardenHedge{k + 1}", (-9 + 1.96 * k, 0, -7.6), (0, 180 * (k % 2), 0))
    for k in range(7): s.instance("GardenHedge", f"GardenHedge_L{k + 1}", (-9.9, 0, -6.4 + 1.96 * k), (0, 90, 0))
    s.mesh("Cypress", leafy_cone(5.4, .62, 1900, .2, 4), ["OliveBark", "CypressFoliage", "CypressFoliageLight"], (-8.6, 0, -9.4))
    for k, (cx, cz, size) in enumerate(((-6.0, -9.8, .9), (-3.2, -9.5, 1.08), (-.4, -9.9, .94), (2.6, -9.6, 1.12), (5.4, -9.9, .9), (8.2, -9.5, 1.04), (11.4, -9.8, .95), (-12, -6, 1.1), (-12.2, -2, .95), (-12, 2.5, 1.05)), 2):
        s.instance("Cypress", f"Cypress{k}", (cx, 0, cz), (0, 50 * k, 0), size)
    s.mesh("FarHills", mountain(120, 40, 11, 4, 40, .4, 2.0), ["CypressFoliage", "HillRock"], (-26, -.5, -58), (0, 0, 0), (1, 1.5, 1))
    s.instance("FarHills", "FarHills2", (40, -.5, -66), (0, 180, 0), (1.1, 1.2, 1))

    s.tool("environment_set", preset="sunset", exposureStops=-.1, ambientIntensity=.34, hdriRotationDegrees=120.0, hdriBackgroundBlur=.12, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="EveningSun", kind="directional", position=[-12, 7, 12], target=[0, 1, 0], color=[1, .68, .42], intensity=3.6, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", filmGrain=.02, vignetteIntensity=.18, bloomIntensity=.25)
    s.tool("object_add_camera", name="StudioStage_HeroCamera", position=[7.4, 3.1, 10.8], target=[.35, 2.1, -.4], focalLengthMM=34.0, setActive=True)
    s.tool("configure_atmosphere", fogDensity=.007, fogColor=[.5, .33, .33], fogHeightFalloff=.06, fogBaseHeight=0.0, fogStartDistance=22.0, fogMaxOpacity=.6)
    s.camera, s.height, s.fstop = "StudioStage_HeroCamera", 1600, 0.0
