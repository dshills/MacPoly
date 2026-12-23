"""A sculptor's workshop with four pieces made by MacPoly's sculpt brushes.

The jade vessel uses eight-fold radial strokes, the bronze is twisted, the porcelain is scraped and creased
and the marble is worked with cloth folds. Each piece keeps its sculpted mesh and a live Subdivide."""
from kit import *
from scenes.parts_studio import *

PLACES = (-3.0, -1.0, 1.0, 3.0)
TABLE = .9
TURN = .13
BASE = TABLE + TURN


def build(s):
    s.base()
    remove(s, "AtelierFloor", "SculptStand_1", "SculptStand_2", "SculptStand_3", "SculptStand_4", "JadeMandalaVessel", "TwistBronzeRelic",
           "KintsugiChiseledOrb", "ClothFoldMarble", "SculptKey", "SculptRim", "Key Light", "Camera", "AtelierHeroCam")
    materials(s)
    table(s)
    jade(s)
    bronze(s)
    porcelain(s)
    marble(s)
    room(s)
    tools(s, shelves(s))
    light(s)
    s.tool("scene_purge_unused_materials")


def materials(s):
    s.material("Imperial Jade", (.012, .20, .115), .13, clearcoat=.8, subsurface=.25, subsurfaceColor=[.2, .9, .5])
    s.material("Vortex Bronze Cast", (.50, .27, .11), .3, 1.0)
    s.material("Kintsugi Glaze", (.88, .86, .81), .14, clearcoat=.9, surfacePattern="porcelainKintsugi", patternScale=1.5)
    s.material("Carrara", (.86, .84, .80), .32, surfacePattern="marble", patternScale=1.3)
    s.material("Bench Wood", (.33, .19, .095), .5, surfacePattern="woodGrain", patternScale=6)
    s.material("Bench Wood 2", (.27, .15, .075), .55, surfacePattern="woodGrain", patternScale=7)
    s.material("Floor Board", (.20, .12, .07), .55, surfacePattern="woodGrain", patternScale=5.5)
    s.material("Floor Board 2", (.16, .095, .055), .6, surfacePattern="woodGrain", patternScale=6.5)
    s.material("Lime Wall", (.52, .45, .37), .92, surfacePattern="venetianPlaster", patternScale=.9)
    s.material("Window Frame", (.10, .12, .11), .5)
    s.material("Window Glow", (.9, .93, 1), .5, emissive=[.62, .60, .54])
    s.material("Lamp Bulb", (1, .85, .6), .4, emissive=[1.3, .95, .55])
    s.material("Iron", (.05, .05, .055), .4, .85)
    s.material("Steel", (.6, .6, .62), .25, 1.0)
    s.material("Terracotta", (.50, .20, .10), .8)
    s.material("Raw Clay", (.42, .33, .26), .9)
    s.material("White Slip", (.75, .72, .66), .6)
    s.material("Celadon", (.30, .44, .36), .2, clearcoat=.7)
    s.material("Ink Glaze", (.03, .055, .13), .16, clearcoat=.8)
    s.material("Sponge Yellow", (.62, .42, .14), .95)
    s.material("Linen", (.55, .49, .39), .95, surfacePattern="knittedFabric", patternScale=14, doubleSided=True)


def turntable():
    """A banding wheel. Slots: 0 iron, 1 steel edge."""
    m = lathe([(0, 0), (.27, 0), (.28, .008), (.28, .02), (.26, .032), (.09, .045), (.06, .06), (.055, .085), (.09, .092), (0, .092)], 44)
    m.join(lathe([(0, .092), (.50, .092), (.51, .098), (.51, .124), (.503, TURN), (0, TURN)], 64))
    for r in (.14, .28, .42): m.join(torus(r, .0022, 56, 3), (0, TURN, 0), slot=1)
    return m.join(torus(.511, .006, 64, 4), (0, .111, 0), slot=1)


def table(s):
    m = Mesh()
    for i in range(5):
        m.join(box(8.6, .07, .285, .008, 2), (0, TABLE - .07, -.58 + i * .29), slot=i % 2)
    for z in (-.62, .62): m.join(box(8.2, .14, .05, .006, 1), (0, TABLE - .21, z), slot=1)
    for x in (-3.9, 0, 3.9):
        for z in (-.55, .55): m.join(box(.11, TABLE - .07, .11, .01, 1), (x, 0, z), slot=0)
        m.join(box(.07, .1, 1.0, .008, 1), (x, .2, 0), slot=1)
    m.join(box(7.8, .035, .8, .006, 1), (0, .3, 0), slot=1)
    s.mesh("SculptBench", m, ["Bench Wood", "Bench Wood 2"])
    s.mesh("SculptStand_1", turntable(), ["Iron", "Steel"], (PLACES[0], TABLE, 0))
    for i in (1, 2, 3): s.instance("SculptStand_1", f"SculptStand_{i + 1}", (PLACES[i], TABLE, 0), (0, 40 * i, 0))


def turned(points, sides=58, steps=3):
    """A vessel of revolution with even quads, ready to sculpt."""
    line = curve3(points, steps)
    rows = [[(max(r, .012) * cos(tau * i / sides), y, -max(r, .012) * sin(tau * i / sides)) for i in range(sides)] for r, y in line]
    m = Mesh()
    ids = m.grid(rows, True)
    m.face(ids[0][::-1], 0, True)
    m.face(ids[-1], 0, True)
    return m


def mandala(s, name, brush, points, radius, strength, count=8, **more):
    s.tool("sculpt_radial_mandala", object=name, brush=brush, points=[list(p) for p in points], radius=radius, strength=strength, radialCount=count, radialAxis="y", **more)


def jade(s):
    """Lotus vessel: raised petals, creased veins and a scalloped lip, eight times round."""
    x, name = PLACES[0], "JadeMandalaVessel"
    s.mesh(name, turned([(.0, 0), (.22, 0), (.25, .03), (.24, .07), (.34, .16), (.50, .34), (.57, .54), (.54, .74), (.44, .90), (.38, .99), (.40, 1.07), (.44, 1.12),
                         (.42, 1.13), (.36, 1.06), (.33, .98), (.36, .86), (.30, .5), (0, .40)]), "Imperial Jade", (0, 0, 0))
    def on(r, y, turn): return (r * sin(turn), y, r * cos(turn))
    step = tau / 8
    petal = [on(.36, .2, 0), on(.48, .32, 0), on(.555, .46, 0), on(.57, .6, 0), on(.52, .74, 0)]
    for size in (.17, .13): mandala(s, name, "draw", petal, size, .9)
    mandala(s, name, "draw", [on(.55, .62, step / 2), on(.52, .76, step / 2), on(.45, .88, step / 2)], .11, .9)
    for side in (-1, 1):
        edge = [on(r, y, step / 2 + side * f * step / 2) for r, y, f in ((.36, .17, .0), (.5, .28, .12), (.58, .42, .25), (.61, .56, .42), (.59, .7, .66), (.53, .82, 1))]
        for size in (.075, .055): mandala(s, name, "crease", edge, size, .95)
    mandala(s, name, "crease", [on(.45, .24, 0), on(.58, .4, 0), on(.63, .56, 0), on(.58, .7, 0)], .04, .5)
    mandala(s, name, "snakeHook", [on(.43, 1.10, 0), on(.50, 1.14, 0), on(.58, 1.18, 0)], .13, .75)
    s.modifier(name, "smooth", factor=.35, iterations=1)
    s.modifier(name, "subdivide", levels=1)
    s.place(name, (x, BASE, 0))


def bronze(s):
    """A tall totem of fins, turned by twist strokes."""
    x, name = PLACES[1], "TwistBronzeRelic"
    s.mesh(name, turned([(0, 0), (.24, 0), (.28, .03), (.26, .09), (.17, .17), (.2, .28), (.34, .48), (.40, .7), (.34, .92), (.2, 1.1), (.13, 1.22), (.15, 1.32), (.2, 1.4), (.15, 1.5), (.05, 1.56), (0, 1.57)]),
           "Vortex Bronze Cast", (0, 0, 0))
    def on(r, y, turn): return (r * sin(turn), y, r * cos(turn))
    path = [on(r, y, (y - .3) * 1.7) for r, y in ((.21, .3), (.3, .42), (.38, .56), (.4, .7), (.37, .84), (.27, 1.0), (.18, 1.12))]
    mandala(s, name, "draw", path, .075, .75, 6)
    mandala(s, name, "draw", path, .05, .55, 6)
    offset = [on(r, y, (y - .3) * 1.7 + pi / 6) for r, y in ((.21, .3), (.3, .42), (.38, .56), (.4, .7), (.37, .84), (.27, 1.0), (.18, 1.12))]
    mandala(s, name, "crease", offset, .06, .85, 6)
    s.tool("mesh_sculpt_stroke", object=name, brush="twist", points=[[0, .7, .38], [0, .72, .38]], radius=.5, strength=.35)
    s.modifier(name, "smooth", factor=.35, iterations=1)
    s.modifier(name, "subdivide", levels=1)
    s.place(name, (x, BASE, 0))


def porcelain(s):
    """A moon jar with scraped planes and gold-filled cracks."""
    x, name = PLACES[2], "KintsugiChiseledOrb"
    s.mesh(name, turned([(0, 0), (.24, 0), (.26, .025), (.27, .07), (.42, .18), (.55, .38), (.58, .57), (.53, .78), (.38, .96), (.26, 1.02), (.25, 1.08), (.27, 1.12),
                         (.25, 1.125), (.22, 1.08), (.22, 1.0), (.3, .9), (.2, .6), (0, .5)]), "Kintsugi Glaze", (0, 0, 0))
    rng = random.Random(4)
    for k in range(12):
        a, y = k * 2.4, .28 + .55 * rng.random()
        r = .58 * sqrt(max(.1, 1 - ((y - .57) / .72) ** 2))
        d = (sin(a), 0, cos(a))
        side = (cos(a), 0, -sin(a))
        s.tool("mesh_sculpt_stroke", object=name, brush="flatten", radius=.17, strength=.75,
               points=[list(add((r * d[0], y + t * .10, r * d[2]), mul(side, t * .12))) for t in (-1, -.3, .3, 1)])
    s.tool("mesh_sculpt_filter", object=name, filter="relax", strength=.3, iterations=2)
    s.modifier(name, "subdivide", levels=1)
    s.place(name, (x, BASE, 0))


def marble(s):
    """A draped form: folds pulled down the sides and gathered at the top."""
    x, name = PLACES[3], "ClothFoldMarble"
    shape = ((.44, .06), (.40, .3), (.36, .56), (.325, .78), (.305, .96), (.31, 1.1), (.325, 1.24))
    s.mesh(name, turned([(0, 0), (.44, 0), (.48, .02), *shape, (.29, 1.42), (.17, 1.54), (.06, 1.58), (0, 1.585)]), "Carrara", (0, 0, 0))
    def on(r, y, turn): return (r * sin(turn), y, r * cos(turn))
    for turn, lean, size in ((0, .25, .085), (.36, -.12, .06)):
        path = [on(r + .02, y, turn + lean * (1.1 - y)) for r, y in shape[::-1]]
        valley = [on(r, y, turn + .18 + lean * (1.1 - y)) for r, y in shape[::-1]]
        crown = [on(r, y, turn + lean * (1.1 - y)) for r, y in ((.2, 1.52), (.29, 1.42), (.325, 1.3), (.32, 1.2))]
        mandala(s, name, "draw", crown, size * .8, .45, 9)
        mandala(s, name, "clothFold", path, size * 1.6, .7, 9)
        for _ in range(2): mandala(s, name, "draw", path, size, .8, 9)
        mandala(s, name, "crease", [on(r, y, turn + .18 + lean * (1.1 - y)) for r, y in ((.24, 1.49), (.31, 1.38))] + valley, .06, .9, 9)
    s.tool("mesh_sculpt_filter", object=name, filter="smooth", strength=.25, iterations=1)
    s.modifier(name, "subdivide", levels=1)
    s.place(name, (x, BASE, 0))


def room(s):
    s.mesh("AtelierFloor", planks(14, 7, 24, .04, .006), ["Floor Board", "Floor Board 2"], (0, 0, 1.6))
    s.mesh("AtelierWall", wall_with_window(), ["Lime Wall", "Window Frame"], (0, 0, -2.2))
    s.mesh("AtelierWindow", steel_window(3.0, 2.5, 6, 5), ["Window Frame", "Window Glow"], (-3.4, 1.35, -2.34))
    s.mesh("Skirting", moulding(14, [(0, 0), (.03, 0), (.03, .15), (.018, .17), (0, .18)]), "Window Frame", (0, 0, -2.2))
    beams = Mesh()
    for x in (-5, -2.5, 0, 2.5, 5): beams.join(box(.2, .26, 7, .012, 1), (x, 4.35, 1.0))
    s.mesh("CeilingBeams", beams, "Bench Wood 2")
    s.mesh("BenchLamp_1", pendant(1.05, .27), ["Ink Glaze", "Lamp Bulb", "Iron", "White Slip"], (-2.0, 4.35, .1))
    for i, x in enumerate((0, 2.0), 2): s.instance("BenchLamp_1", f"BenchLamp_{i}", (x, 4.35, .1))
    sketches(s)


def sketches(s):
    """Working drawings of the pieces, pinned to the wall."""
    m = Mesh()
    drawings = ([(.25, 0), (.5, .34), (.57, .54), (.44, .9), (.38, .99), (.44, 1.12)], [(.28, 0), (.17, .17), (.40, .7), (.13, 1.22), (.2, 1.4), (.05, 1.56)],
                [(.27, 0), (.55, .38), (.58, .57), (.38, .96), (.25, 1.05), (.27, 1.12)], [(.47, 0), (.36, .6), (.33, .95), (.1, 1.17), (.155, 1.38), (.02, 1.56)])
    rng = random.Random(2)
    for k, line in enumerate(drawings):
        part = heightfield(.36, .48, lambda x, z: .004 + .03 * max(0, z - .1) ** 1.5 + .05 * max(0, abs(x) - .12) ** 2, 10, 12)
        for side in (-1, 1):
            part.join(tube([(side * r * .24, .008, .17 - y * .23) for r, y in curve3(line, 4)], .0016, 3), slot=1)
        for y in (0, .3, .6, .9): part.join(tube([(-.15, .008, .17 - y * .23), (.15, .008, .17 - y * .23)], .0007, 3), slot=1)
        part.join(tube([(0, .008, .19), (0, .008, -.12)], .0007, 3), slot=1).join(sphere(.007, 12, 8), (0, .01, -.225), slot=2)
        m.join(part, (-.4 + (k % 2) * .46 + .05, 2.75 - (k // 2) * .6 + rng.uniform(-.02, .02), 0), (90, 0, rng.uniform(-3, 3)))
    s.mesh("WallSketches", m, ["White Slip", "Iron", "Terracotta"], (-.55, .05, -2.195))


def wall_with_window():
    """Plaster wall with an opening for the window and a sill."""
    m = Mesh()
    for x0, x1, y0, y1 in ((-7, -4.9, 0, 4.6), (-1.9, 7, 0, 4.6), (-4.9, -1.9, 0, 1.35), (-4.9, -1.9, 3.85, 4.6)):
        m.join(box(x1 - x0, y1 - y0, .3), ((x0 + x1) / 2, y0, -.15))
    return m.join(box(3.16, .05, .42, .01, 2), (-3.4, 1.31, -.06), slot=1)


def steel_window(width, height, across, down):
    m = Mesh()
    f = .045
    for x in (-1, 1): m.join(box(f, height, .07, .006, 1), (x * (width - f) / 2, 0, 0))
    for y in (0, height - f): m.join(box(width, f, .07, .006, 1), (0, y, 0))
    for i in range(1, across): m.join(box(.022, height, .045, .004, 1), (width * (i / across - .5), 0, 0))
    for j in range(1, down): m.join(box(width, .022, .04, .004, 1), (0, height * j / down - .011, 0))
    m.join(box(width - .02, height - .02, .01), (0, .01, -.03), slot=1)
    return m


def shelves(s):
    m = Mesh()
    for y in (1.55, 2.2, 2.85):
        m.join(box(5.6, .045, .34, .006, 2), (3.0, y, -2.02), slot=0)
        for x in (.6, 3.0, 5.4):
            m.join(box(.03, .26, .03, .003, 1), (x, y - .26, -2.17), slot=1).join(beam((x, y - .24, -2.16), (x, y - .01, -1.9), .022, .022, .003), slot=1)
    s.mesh("PotShelves", m, ["Bench Wood", "Iron"])
    glazes = ("Terracotta", "White Slip", "Celadon", "Ink Glaze", "Raw Clay")
    rng = random.Random(8)
    made = {}
    n = 0
    for y in (1.595, 2.245, 2.895):
        x = .45
        while x < 5.6:
            kind, glaze, size = rng.randrange(4), rng.choice(glazes), rng.uniform(.8, 1.25)
            half = (.13, .165, .092, .118)[kind] * size
            if x + 2 * half > 5.7: break
            at, turn = (x + half, y, -2.02 + rng.uniform(-.02, .02)), (0, rng.uniform(0, 360), 0)
            n += 1
            name = f"ShelfPot_{n}"
            if kind in made:
                s.instance(made[kind], name, at, turn, size)
                s.tool("material_assign", object=name, material=glaze, slot=0)
            else: made[kind] = s.mesh(name, pot(kind, .15), glaze, at, turn, (size,) * 3)
            x += 2 * half + rng.uniform(.04, .16)
    return made


def tools(s, made):
    """Small things on the bench: a tool jar, a clay block with a wire, a sponge, a cloth and loose tools."""
    def tool(kind):
        m = lathe([(0, 0), (.007, .004), (.009, .06), (.006, .12), (.007, .14), (0, .142)], 14)
        if kind == 0: m.join(tube([(cos(tau * i / 20) * .016, .165 + .026 * sin(tau * i / 20), 0) for i in range(20)], .0016, 6, closed=True), slot=1)
        elif kind == 1: m.join(blade([(0, .138, 0), (0, .17, .002), (0, .2, .008)], lambda f: .002 + .011 * sin(pi * (.15 + .8 * f)), .0014, (1, 0, 0), 10), slot=1)
        else: m.join(cylinder(.0022, .07, 8, .0004), (0, .138, 0), slot=1)
        return m
    jar = pot(2, .085)
    s.mesh("ToolJar", jar, "Ink Glaze", (-2.0, TABLE, .3))
    m = Mesh()
    rng = random.Random(3)
    for k in range(9):
        a = k * 2.4
        m.join(tool(k % 3), (.018 * cos(a), .014, .018 * sin(a)), (sin(a) * 9, 0, -cos(a) * 9))
    s.mesh("JarTools", m, ["Bench Wood 2", "Steel"], (-2.0, TABLE, .3))
    flat = Mesh()
    for k in range(4): flat.join(tool(k % 3), (.05 * k, .009, .1), (-90, rng.uniform(-7, 7), 0))
    s.mesh("LooseTools", flat, ["Bench Wood", "Steel"], (1.9, TABLE, .42), (0, 24, 0))
    s.mesh("ClayBlock", box(.3, .2, .24, .03, 4), "Raw Clay", (-.02, TABLE, -.38), (0, 18, 0))
    s.modifier("ClayBlock", "subdivide", levels=2)
    s.modifier("ClayBlock", "displace", strength=.012, noiseScale=9, octaves=4, seed=6)
    cloth = heightfield(.6, .42, lambda x, z: .02 + .018 * (1 + sin(9 * x + 5 * fbm(x * 4, z * 4, 0, 3, 2))) * (.6 + .5 * noise(x * 7, z * 7, 0, 9)), 24, 16)
    s.mesh("BenchCloth", cloth.bend(lambda x, y, z: (x + .03 * sin(z * 12), max(.004, y - .01), z + .03 * sin(x * 9))), "Linen", (0.0, TABLE, .42), (0, -12, 0))
    s.modifier("BenchCloth", "solidify", thickness=.004)
    sponge = sphere(.07, 28, 14).bend(lambda x, y, z: (x * 1.2, y * .62 + .043, z))
    s.mesh("Sponge", sponge, "Sponge Yellow", (2.0, TABLE, -.05))
    s.modifier("Sponge", "displace", strength=.012, noiseScale=26, octaves=3, seed=4)
    for i, (kind, glaze, x, z, size) in enumerate(((1, "Celadon", -2.35, .42, .9), (1, "Raw Clay", .28, .3, 1.0), (3, "Raw Clay", -.3, -.35, 1.3), (2, "Terracotta", 1.72, .25, .7), (0, "White Slip", 2.18, -.42, 1.2)), 1):
        s.instance(made[kind], f"BenchPot_{i}", (x, TABLE, z), (0, 50 * i, 0), size)
        s.tool("material_assign", object=f"BenchPot_{i}", material=glaze, slot=0)
    bucket = lathe([(0, 0), (.15, 0), (.155, .01), (.19, .36), (.2, .365), (.2, .38), (.185, .38), (.145, .02), (0, .02)], 56)
    bucket.join(tube([(.195 * cos(pi * i / 24), .34 + .22 * sin(pi * i / 24), .02) for i in range(25)], .004, 8))
    s.mesh("Bucket", bucket, "Steel", (-2.2, .335, .1))
    s.instance("ClayBlock", "ClayBlock_2", (1.6, .335, 0), (0, -12, 0), 1.35)
    s.instance("ClayBlock", "ClayBlock_3", (2.1, .335, .08), (0, 30, 0), 1.25)
    stool = Mesh().join(cylinder(.17, .045, 56, bevel=.012), (0, .58, 0))
    for k in range(4):
        a = tau * (k + .5) / 4
        stool.join(tube([(.21 * cos(a), 0, .21 * sin(a)), (.11 * cos(a), .59, .11 * sin(a))], [.014, .018], 14))
        b = a + tau / 4
        stool.join(tube([(.175 * cos(a), .2, .175 * sin(a)), (.175 * cos(b), .2, .175 * sin(b))], .009, 10))
    s.mesh("Stool", stool, "Bench Wood", (4.75, 0, 1.0), (0, 20, 0))


def light(s):
    s.tool("environment_set", preset="studio", ambientIntensity=.2, exposureStops=0, hdriVisibleInBackground=False, backgroundColor=[.04, .035, .03])
    softbox(s, "SculptKey", (-6.0, 4.0, 3.6), (0, 1.4, 0), (2.4, 2.2), 26, (1, .87, .70), "SculptStand_2")
    softbox(s, "SculptRim", (5.6, 3.8, -1.2), (1, 1.4, 0), (1.6, 1.6), 12, (.66, .82, 1), "SculptStand_3")
    softbox(s, "WindowLight", (-3.4, 2.6, -2.2), (-1.2, .9, 0), (2.8, 2.3), 13, (1, .92, .8))
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", bloomIntensity=.12, vignetteIntensity=.18)
    s.tool("object_transform", object="GalleryFocus", translation=[0, 1.86, 0])
    camera(s, "AtelierHeroCam", (0, 2.1, 7.1), (0, 1.86, 0), 34)
    s.tool("constraint_add", object="AtelierHeroCam", kind="trackTo", targetObject="GalleryFocus")
