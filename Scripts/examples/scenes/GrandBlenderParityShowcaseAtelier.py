"""Procedural sculptures in a glass orangery under the northern lights.

The helix, spiked ring and meadow come from geometry node graphs, the rose gold block has a live Boolean, the jade disc is
sculpted with radial strokes, and a particle emitter makes the embers. Lights and camera use Track To."""
from kit import *
from scenes.parts_studio import *
from scenes.parts_landmark import night_sky

PLACES = (-4.3, -2.25, 2.25, 4.3)
TOP = .74


def build(s):
    s.spp = 1280  # quick to render, and the glossy floor shows every speckle
    s.base()
    s.usdz_animation = False
    remove(s, "GrandFloor", "GrandPlinth_1", "GrandPlinth_2", "GrandPlinth_3", "GrandPlinth_4", "BooleanRoseCube", "BooleanCutterSphere", "GalleryEmbers",
           "KeySoftbox", "CoolRim", "Key Light", "Camera", "GrandParityCam")
    materials(s)
    room(s)
    outside(s)
    helix(s)
    ring(s)
    block(s)
    meadow(s)
    mandala(s)
    embers(s)
    light(s)
    s.tool("scene_purge_unused_materials")


def materials(s):
    s.material("Helix Gold", (.90, .62, .22), .17, 1.0)
    s.material("Helix Rose", (.80, .36, .25), .2, 1.0)
    s.material("Spiked Cyan", (.08, .42, .62), .2, .9, iridescence=.8, iridescenceThicknessNM=430)
    s.material("Rose Gold", (.86, .46, .36), .18, 1.0)
    s.material("Pearl", (.80, .77, .72), .2, clearcoat=.9, iridescence=.3)
    s.material("Jade Disc", (.010, .150, .085), .17, clearcoat=.7, subsurface=.12, subsurfaceColor=[.3, .9, .5])
    s.material("Meadow Dark", (.045, .20, .035), .5, doubleSided=True)
    s.material("Meadow Light", (.13, .34, .06), .5, doubleSided=True)
    s.material("Soil", (.06, .04, .028), .95)
    s.material("Petal", (.80, .74, .62), .5, doubleSided=True)
    s.material("Petal Heart", (.85, .50, .05), .6)
    s.material("Ember", (1, .6, .2), .4, emissive=[3.2, 1.35, .3])
    s.material("White Marble", (.66, .64, .61), .26, surfacePattern="marble", patternScale=1.2)
    s.material("Warm Brass", (.80, .54, .25), .26, 1.0)
    s.material("Floor Dark", (.028, .034, .042), .12, clearcoat=.5)
    s.material("Floor Deep", (.036, .044, .055), .16, clearcoat=.4)
    s.material("Floor Pale", (.20, .205, .20), .2, surfacePattern="marble", patternScale=1.4)
    s.material("Frame Iron", (.030, .038, .038), .42, .6)
    s.material("Snow", (.62, .70, .82), .75, surfacePattern="frostedSnowSparkle", patternScale=3)
    s.material("Mountain Rock", (.07, .08, .10), .9)
    s.material("Pine Bark", (.05, .035, .025), .9)
    s.material("Pine Needle", (.018, .05, .035), .7, doubleSided=True)
    s.material("Lantern Glow", (1, .75, .45), .4, emissive=[1.4, .8, .35])


def room(s):
    s.mesh("GrandFloor", tiles(16, 4), ["Floor Dark", "Floor Deep", "Floor Pale", "Warm Brass"], (0, 0, -1.4))
    for i in (1, 2, 3): s.instance("GrandFloor", f"GrandFloor_{i + 1}", (0, 0, -1.4 + 4 * i))
    s.mesh("GrandPlinth_1", round_plinth(.88, TOP), ["White Marble", "Warm Brass"], (PLACES[0], 0, 0))
    for i in (1, 2, 3): s.instance("GrandPlinth_1", f"GrandPlinth_{i + 1}", (PLACES[i], 0, 0), (0, 65 * i, 0))
    s.mesh("GlazedBay_1", glazed_bay(2.6, 4.7), "Frame Iron", (-6.5, 0, -3.3))
    for i in range(1, 6): s.instance("GlazedBay_1", f"GlazedBay_{i + 1}", (-6.5 + 2.6 * i, 0, -3.3))
    post = Mesh().join(box(.2, .5, .2, .012, 1)).join(cylinder(.06, 4.3, 24), (0, .5, 0))
    for y in (.52, .62, 4.62, 4.74): post.join(torus(.066, .018, 24, 8), (0, y, 0))
    post.join(lathe([(0, 4.75), (.07, 4.75), (.09, 4.85), (.15, 4.98), (.16, 5.02), (0, 5.02)], 24))
    lamp = lathe([(0, 0), (.045, .01), (.05, .03), (.03, .05), (0, .05)], 20).join(sphere(.075, 24, 14), (0, .12, 0), slot=1)
    post.join(tube([(0, 2.55, .05), (0, 2.5, .16), (0, 2.56, .22)], .011, 8)).join(lamp, (0, 2.56, .22))
    for i in range(7):
        if i == 0: s.mesh("IronPost_1", post, ["Frame Iron", "Lantern Glow"], (-7.8, 0, -3.25))
        else: s.instance("IronPost_1", f"IronPost_{i + 1}", (-7.8 + 2.6 * i, 0, -3.25))
    s.mesh("IronGirder", box(16, .16, .14, .01, 1), "Frame Iron", (0, 5.0, -3.25))


def tiles(width, depth):
    """Octagon-like square slabs with small brass-edged insets at their corners. Slots: 0 and 1 dark, 2 pale inset, 3 brass."""
    m = Mesh()
    size, cut = 1.0, .13
    for i in range(round(width)):
        for j in range(round(depth)):
            x, z = i + .5 - width / 2, j + .5 - depth / 2
            h = size / 2 - .003
            c = [(h - cut, h), (h, h - cut), (h, cut - h), (h - cut, -h), (cut - h, -h), (-h, cut - h), (-h, h - cut), (cut - h, h)]
            m.join(flat([(x + a, z + b) for a, b in c], 0, (i + j) % 2))
            k = cut - .012
            m.join(flat([(x + .5 + a, z + .5 + b) for a, b in ((k, 0), (0, k), (-k, 0), (0, -k))], .0005, 2))
    return m.join(box(width, .02, depth), (0, -.0225, 0), slot=3)


def glazed_bay(width, height):
    """A tall iron window with an arched head and slender bars."""
    m = Mesh()
    f = .05
    for x in (-1, 1): m.join(box(f, height, .09, .008, 1), (x * (width - f) / 2, 0, 0))
    m.join(box(width, .1, .1, .008, 1)).join(box(width, .42, .035, .006, 1), (0, .1, 0)).join(box(width, .05, .09, .008, 1), (0, .52, 0))
    r = width / 2 - f
    spring = height - r
    m.join(tube([(r * cos(pi * i / 40), spring + r * sin(pi * i / 40), 0) for i in range(41)], .028, 8))
    m.join(tube([(r * .5 * cos(pi * i / 28), spring + r * .5 * sin(pi * i / 28), 0) for i in range(29)], .014, 6))
    m.join(box(width, .045, .06, .006, 1), (0, spring - .02, 0))
    for k in (-1, 0, 1): m.join(box(.022, spring - .55, .04), (k * width / 4, .55, 0))
    for y in (1.35, 2.15): m.join(box(width - .06, .02, .036), (0, y, 0))
    for d in (45, 90, 135):
        a = d * pi / 180
        m.join(tube([(r * .5 * cos(a), spring + r * .5 * sin(a), 0), (r * cos(a), spring + r * sin(a), 0)], .012, 6))
    for x in (-1, 1):
        m.join(tube([(x * (r - .02), height - .02, 0), (x * (r - .22), height - .22, 0)], .012, 6)).join(torus(.11, .01, 24, 6), (x * (r - .10), height - .13, 0), (90, 0, 0))
    return m


def outside(s):
    def ground(x, z): return -.25 + .5 * fbm(x * .12, z * .12, 0, 4, 5) + .02 * max(0, -z - 6)
    s.mesh("SnowField", heightfield(70, 34, lambda x, z: ground(x, z - 20.6), 44, 26), "Snow", (0, 0, -20.6))
    s.mesh("FarRange", mountain(110, 34, 17, 4, 50, snow=.34), ["Snow", "Mountain Rock", "Snow"], (4, -1.2, -58))
    s.mesh("SnowPine_1", pine(6, 2, 17, .2, 3, True), ["Pine Bark", "Pine Needle", "Snow"], (-9.2, ground(-9.2, -9), -9))
    rng = random.Random(12)
    n = 1
    for x, z, size in ((-5.9, -12, 1.0), (-3.4, -16, 1.15), (3.9, -14, 1.1), (6.6, -10, .95), (9.6, -12.5, 1.2), (-11.5, -14, 1.2), (12.5, -17, 1.2), (-7.5, -19, 1.2), (7.9, -20, 1.3), (1.7, -23, 1.1), (-1.2, -26, 1.2), (-14.5, -22, 1.3), (15, -25, 1.3)):
        n += 1
        s.instance("SnowPine_1", f"SnowPine_{n}", (x, ground(x, z) - .1, z), (0, rng.uniform(0, 360), 0), size)


def helix(s):
    """Two node-graph helices, turned half a turn from each other."""
    s.modifier("GeoNodeHelixSculpture", "subdivide", levels=2)
    s.place("GeoNodeHelixSculpture", (PLACES[0], TOP + .10, 0), (0, 20, 0), .72)
    s.tool("material_assign", object="GeoNodeHelixSculpture", material="Helix Gold", slot=0)
    s.instance("GeoNodeHelixSculpture", "GeoNodeHelixSculpture_2", (PLACES[0], TOP + .10, 0), (0, 200, 0), .72)
    s.tool("material_assign", object="GeoNodeHelixSculpture_2", material="Helix Rose", slot=0)
    s.mesh("HelixFoot", lathe([(0, 0), (.70, 0), (.715, .01), (.70, .035), (.12, .05), (.03, .08), (.016, .16), (.016, 1.86), (0, 1.86)], 72), "Frame Iron", (PLACES[0], TOP, 0))
    s.mesh("HelixPearl", sphere(.15, 48, 24), "Pearl", (PLACES[0], TOP + 1.95, 0))


def ring(s):
    """The torus and Extrude Spike graph."""
    s.place("GeoNodeSpikedTorus", (PLACES[1], TOP + 1.10, 0), (90, 0, 0), .92)
    s.tool("material_assign", object="GeoNodeSpikedTorus", material="Spiked Cyan", slot=0)
    s.mesh("RingRest", lathe([(0, 0), (.3, 0), (.31, .01), (.3, .03), (.09, .05), (.06, .08), (.09, .16), (0, .16)], 64), "Frame Iron", (PLACES[1], TOP, 0))


def block(s):
    y = TOP + .56
    s.mesh("BooleanRoseCube", cube_grid(1.1, .035), "Rose Gold", (PLACES[2], y, 0), (0, -30, 0))
    corner = rotate((.36, .36, .42), (0, -30, 0))
    s.mesh("BooleanCutterSphere", sphere(.60, 56, 28), "Rose Gold", add((PLACES[2], y, 0), corner))
    s.modifier("BooleanRoseCube", "boolean", booleanOp="difference", targetObject="BooleanCutterSphere")
    s.tool("scene_batch_set_visibility", objects=["BooleanCutterSphere"], visible=False)
    s.mesh("BooleanPearl", sphere(.27, 48, 24), "Pearl", add((PLACES[2], y, 0), mul(corner, .84)))


def meadow(s):
    """The grid and grass graph in a bronze tray, thickened with live hair and a few daisies."""
    x, y, half = PLACES[3], TOP + .12, .62
    tray = Mesh()
    for a in range(4): tray.join(box(half * 2 + .08, .17, .04, .008, 2), rotate((0, 0, half + .02), (0, 90 * a, 0)), (0, 90 * a, 0))
    s.mesh("MeadowTray", tray.join(box(half * 2, .02, half * 2)), "Warm Brass", (x, TOP, 0), (0, 24, 0))
    soil = heightfield(half * 2, half * 2, lambda u, v: .10 * (1 - max(abs(u), abs(v)) / half) ** .7 + .015 * noise(u * 9, v * 9), 22, 22)
    s.place(GRASS, (x, y + .02, 0), (0, 24, 0), .46)
    s.tool("material_assign", object=GRASS, material="Meadow Light", slot=0)
    s.mesh("MeadowTurf", soil, "Meadow Dark", (x, y, 0), (0, 24, 0))
    s.tool("object_add_hair_fur", object="MeadowTurf", count=2500, length=.42, rootRadius=.0065, segments=5, gravity=.3, curl=.12, seed=7, keepBase=True)
    rng = random.Random(6)
    flowers = Mesh()
    for _ in range(20):
        u, v, h = rng.uniform(-.55, .55), rng.uniform(-.55, .55), rng.uniform(.34, .56)
        lean = (rng.uniform(-.06, .06), 0, rng.uniform(-.06, .06))
        top = (u + lean[0], h, v + lean[2])
        flowers.join(tube([(u, .02, v), (u + lean[0] * .4, h * .6, v + lean[2] * .4), top], .003, 4), slot=2)
        size, tilt = rng.uniform(.042, .062), (rng.uniform(-28, 40), 0, rng.uniform(-28, 28))
        head = Mesh()
        for k in range(11):
            a, w = tau * k / 11, .16
            head.face([head.point((r * size * cos(a + t), up * size, r * size * sin(a + t))) for r, t, up in ((.2, 0, 0), (.75, -w, .1), (1, 0, .02), (.75, w, .1))][::-1], 0, True)
        flowers.join(head.join(sphere(size * .28, 10, 6), (0, size * .05, 0), slot=1), top, tilt)
    s.mesh("MeadowDaisies", flowers, ["Petal", "Petal Heart", "Meadow Light"], (x, y, 0), (0, 24, 0))


GRASS = "GeoNodeGrassyPatch"


def mandala(s):
    """A jade disc worked by twelve-fold radial strokes, upright on an iron stand."""
    name, r, rows = "SculptedJadeMandala", .98, []
    profile = [(.02 + (r - .02) * i / 34, .10 + .02 * cos(3 * pi * i / 34)) for i in range(35)] + [(r + .03, .07), (r + .035, .03), (r + .02, 0)]
    for q, y in profile: rows.append([(q * cos(tau * i / 120), y, q * sin(tau * i / 120)) for i in range(120)])
    m = Mesh()
    ids = m.grid(rows, True)
    m.face(ids[0][::-1], 0, True)
    m.face(ids[-1], 0, True)
    s.mesh(name, m, "Jade Disc")
    def on(q, turn): return [q * sin(turn), .11, q * cos(turn)]
    def stroke(brush, points, radius, strength, count=12, times=1, **more):
        for _ in range(times): s.tool("sculpt_radial_mandala", object=name, brush=brush, points=points, radius=radius, strength=strength, radialCount=count, radialAxis="y", **more)
    step = tau / 12
    stroke("draw", [on(q, 0) for q in (.33, .41, .49, .57)], .13, .8, times=5)
    stroke("draw", [on(q, step / 2) for q in (.66, .73, .80)], .13, .8, times=5)
    stroke("draw", [on(q, 0) for q in (.12, .17, .22)], .08, .8, 8, 4)
    stroke("inflate", [on(.68, 0)], .06, .8, times=4)
    stroke("inflate", [on(.88, 0)], .06, .8, times=4)
    stroke("draw", [on(.0, 0), on(.01, 0)], .07, .8, 4, 2)
    stroke("crease", [on(q, step / 2) for q in (.32, .42, .52)], .06, .5)
    stroke("crease", [on(q, 0) for q in (.36, .46, .55)], .05, .4)
    s.tool("mesh_sculpt_filter", object=name, filter="relax", strength=.5, iterations=2)
    s.modifier(name, "subdivide", levels=1)
    s.place(name, (0, 1.95, -1.35), (90, 0, 0))
    stand = Mesh().join(cylinder(.45, .05, 72, bevel=.014)).join(cylinder(.03, .78, 24), (0, .05, 0))
    stand.join(tube([(1.06 * cos(a), 1.95 + 1.06 * sin(a), 0) for a in (pi * (1.12 + .76 * i / 32) for i in range(33))], .026, 12))
    for a in (pi * 1.12, pi * 1.88): stand.join(sphere(.045, 20, 12), (1.06 * cos(a), 1.95 + 1.06 * sin(a), 0))
    s.mesh("MandalaStand", stand, "Warm Brass", (0, 0, -1.33))


def embers(s):
    s.mesh("GalleryEmbers", flat([(-5.5, -.9), (5.5, -.9), (5.5, .9), (-5.5, .9)]), "Ember", (0, .1, -1.6))
    s.tool("object_add_particle_emitter", object="GalleryEmbers", preset="embers", count=150, speed=1.5, spreadDegrees=30, gravity=0, particleSize=.013, lifetime=3.4, seed=505, keepBase=False)
    s.modifier("GalleryEmbers", "subdivide", levels=1)


def light(s):
    night_sky(s, 17, (.85, .88, .95), 50, rough=.5)
    s.tool("environment_set", preset="auroraNight", softAurora=False, ambientIntensity=.42, exposureStops=0, hdriVisibleInBackground=True)
    s.tool("object_transform", object="ShowcaseFocus", translation=[0, 1.78, 0])
    softbox(s, "KeySoftbox", (-5.2, 5.6, 5.4), (0, 1.2, 0), (2.4, 1.8), 95, (1, .84, .66), "GrandPlinth_2")
    softbox(s, "CoolRim", (5.8, 4.4, -2.2), (0, 1.2, 0), (1.6, 2), 45, (.55, .85, 1), "GrandPlinth_3")
    softbox(s, "SculptureFill", (3.4, 4.8, 6.2), (0, 1.3, 0), (2.6, 1.8), 42, (1, .90, .78))
    softbox(s, "MandalaRake", (-1.7, 3.5, -.55), (0, 1.95, -1.25), (.5, .5), 14, (1, .86, .66))
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", bloomIntensity=.12, vignetteIntensity=.18, exposureStops=-.1)
    camera(s, "GrandParityCam", (0, 2.25, 10.6), (0, 1.78, 0), 36)
    s.tool("constraint_add", object="GrandParityCam", kind="trackTo", targetObject="ShowcaseFocus")
