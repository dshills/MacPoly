"""Five sculptures in a sunlit concrete gallery, each made by modifiers that stay live.

Boolean cuts the rose gold block, Wireframe makes the cage, Screw turns one plate into a tower, Subdivide with Displace and Smooth
makes the jade stone, and Remesh with Decimate facets the cobalt knot."""
from kit import *
from scenes.parts_studio import *

PLACES = ((-4.5, .92), (-2.25, .66), (0, .50), (2.25, .66), (4.5, .92))


def build(s):
    s.base()
    remove(s, "AtelierFloor", *(f"Pedestal_{i}" for i in range(1, 6)), "LiveBooleanSculpture", "BooleanCutterSphere", "LiveWireframeCage", "LiveScrewSpire",
           "LiveSmoothOrganic", "LiveRemeshDecimate", "GalleryKeyLight", "WarmRimLight", "CoolFillLight", "Key Light", "Camera", "AtelierHeroCamera")
    materials(s)
    room(s)
    garden(s)
    sculptures(s)
    light(s)
    s.tool("scene_purge_unused_materials")


def materials(s):
    s.material("Rose Gold", (.86, .46, .34), .2, 1.0)
    s.material("Cage Titanium", (.10, .42, .52), .26, 1.0)
    s.material("Cage Core", (.85, .60, .28), .12, 1.0)
    s.material("Spire Gold", (.90, .62, .22), .22, 1.0)
    s.material("Jade Stone", (.05, .30, .19), .2, clearcoat=.7, subsurface=.3, subsurfaceColor=[.3, .9, .5], surfacePattern="marble", patternScale=1.6)
    s.material("Cobalt Facets", (.015, .06, .40), .16, .35, clearcoat=1.0, clearcoatRoughness=.04)
    s.material("Concrete A", (.40, .385, .36), .82, surfacePattern="venetianPlaster", patternScale=1.4)
    s.material("Concrete B", (.36, .347, .325), .85, surfacePattern="venetianPlaster", patternScale=1.7)
    s.material("Joint", (.10, .097, .09), .9)
    s.material("Floor A", (.30, .285, .265), .26, clearcoat=.3)
    s.material("Floor B", (.275, .262, .243), .3, clearcoat=.3)
    s.material("Floor C", (.32, .305, .283), .24, clearcoat=.3)
    s.material("Plinth White", (.70, .68, .64), .5)
    s.material("Dark Bronze", (.09, .065, .045), .4, .9)
    s.material("Louvre Oak", (.36, .21, .11), .55, surfacePattern="woodGrain", patternScale=5)
    s.material("Pebble Light", (.50, .47, .43), .7)
    s.material("Pebble Dark", (.13, .13, .14), .55)
    s.material("Reed Green", (.17, .27, .07), .6, doubleSided=True)
    s.material("Reed Gold", (.40, .32, .12), .65, doubleSided=True)


def room(s):
    s.mesh("AtelierFloor", slabs(16, 4, 2, .009), ["Floor A", "Floor B", "Floor C", "Joint"], (0, 0, .1))
    for i in (1, 2): s.instance("AtelierFloor", f"AtelierFloor_{i + 1}", (0, 0, .1 + 4 * i), (0, 180 * (i % 2), 0))
    s.mesh("ConcreteWall_1", concrete_wall(5.4, 5.4, 3, 3, .3), ["Concrete A", "Concrete B", "Joint"], (-5.4, 0, -2.75))
    for i in (1, 2): s.instance("ConcreteWall_1", f"ConcreteWall_{i + 1}", (-5.4 + 5.4 * i, 0, -2.75))
    s.mesh("Louvre_1", box(.09, .52, 8.4, .008, 1), "Louvre Oak", (-9, 5.15, 1.4))
    for i in range(1, 25): s.instance("Louvre_1", f"Louvre_{i + 1}", (-9 + .75 * i, 5.15, 1.4))
    s.mesh("GalleryBench", bench(2.0), ["Louvre Oak", "Louvre Oak", "Dark Bronze"], (2.5, 0, 3.4), (0, -6, 0))
    s.mesh("LouvreBeam", box(18.4, .3, .16, .01, 1), "Dark Bronze", (0, 5.67, -1.6))
    s.instance("LouvreBeam", "LouvreBeam_2", (0, 5.67, 3.6))
    for i, (x, h) in enumerate(PLACES, 1): s.mesh(f"Pedestal_{i}", square_plinth(1.15, h), ["Plinth White", "Dark Bronze"], (x, 0, 0))


def garden(s):
    """A strip of pebbles and reeds along the foot of the wall."""
    s.mesh("PebbleBed", box(16, .04, .72), "Pebble Dark", (0, -.05, -2.24))
    s.mesh("BedEdge", box(16, .09, .03, .006, 1), "Dark Bronze", (0, -.055, -1.89))
    rng = random.Random(3)
    m = Mesh()
    for _ in range(120):
        r = rng.uniform(.03, .065)
        m.join(sphere(r, 9, 6).bend(lambda x, y, z: (x * 1.25, y * .6, z)), (rng.uniform(-1.33, 1.33), rng.uniform(0, .03), rng.uniform(-.31, .31)), (0, rng.uniform(0, 180), rng.uniform(-9, 9)), slot=rng.random() < .3)
    for i in range(6):
        x = -6.65 + 2.66 * i
        if i == 0: s.mesh("Pebbles_1", m, ["Pebble Light", "Pebble Dark"], (x, 0, -2.24))
        else: s.instance("Pebbles_1", f"Pebbles_{i + 1}", (x, 0, -2.24), (0, 180 * (i % 2), 0))
    tuft = Mesh()
    for k in range(150):
        a, h, lean = rng.uniform(0, tau), rng.uniform(.6, 1.25), rng.uniform(.08, .5)
        d, side = (cos(a), 0, sin(a)), (-sin(a) * .008, 0, cos(a) * .008)
        root = mul(d, rng.uniform(0, .07))
        line = [add(root, add(mul(d, lean * h * t * t), (0, h * t * (1 - .25 * lean * t), 0))) for t in (0, .3, .55, .8, 1)]
        rows = [[sub(p, mul(side, f)), add(p, mul(side, f))] for p, f in zip(line, (.8, 1, .8, .5, .1))]
        tuft.grid(rows, slot=int(rng.random() < .3))
    spots = (-7.2, -6.0, -3.45, -3.2, -1.1, 1.05, 1.25, 3.3, 5.75, 6.0, 7.3)
    for i, x in enumerate(spots, 1):
        at, turn, size = (x, 0, -2.25 + rng.uniform(-.1, .1)), (0, rng.uniform(0, 360), 0), rng.uniform(.75, 1.2)
        if i == 1: s.mesh("Reeds_1", tuft, ["Reed Green", "Reed Gold"], at, turn, (size,) * 3)
        else: s.instance("Reeds_1", f"Reeds_{i}", at, turn, size)


def knot(radius, thick, steps=120, sides=12):
    points = []
    for i in range(steps):
        t = tau * i / steps
        r = radius * (2 + cos(3 * t)) / 3
        points.append((r * cos(2 * t), r * sin(2 * t), radius * .42 * sin(3 * t)))
    return tube(points, thick, sides, closed=True)


def sculptures(s):
    (x1, h1), (x2, h2), (x3, h3), (x4, h4), (x5, h5) = PLACES
    y = h1 + .56
    s.mesh("LiveBooleanSculpture", cube_grid(1.08, .035), "Rose Gold", (x1, y, 0), (0, 32, 0))
    corner = rotate((.36, .36, .40), (0, 32, 0))
    s.mesh("BooleanCutterSphere", sphere(.60, 72, 36), "Rose Gold", add((x1, y, 0), corner))
    s.modifier("LiveBooleanSculpture", "boolean", booleanOp="difference", targetObject="BooleanCutterSphere")
    s.tool("scene_batch_set_visibility", objects=["BooleanCutterSphere"], visible=False)
    s.mesh("BooleanPearl", sphere(.27, 72, 36), "Plinth White", add((x1, y, 0), mul(corner, .82)))
    s.mesh("LiveWireframeCage", icosphere(.80, 2), "Cage Titanium", (x2, h2 + .815, 0), (10, 20, 0))
    s.modifier("LiveWireframeCage", "wireframe", thickness=.028)
    s.mesh("CageCore", icosphere(.40, 1), "Cage Core", (x2, h2 + .815, 0), (0, 14, 20))
    s.mesh("CageRod", cylinder(.012, 1.6, 20), "Dark Bronze", (x2, h2, 0))
    plate = []
    for i in range(72):
        a = tau * i / 72
        c, d = cos(a), sin(a)
        plate.append((.44 * abs(c) ** .55 * (1 if c > 0 else -1), .30 * abs(d) ** .55 * (1 if d > 0 else -1)))
    s.mesh("LiveScrewSpire", Mesh().join(prism(plate, .034), rot=(-90, 0, 0)), "Spire Gold", (x3, h3 + .018, 0))
    s.modifier("LiveScrewSpire", "screw", angleDegrees=300, steps=48, screwOffset=2.25, axis="y")
    s.mesh("SpireCore", cylinder(.2, 2.27, 48), "Dark Bronze", (x3, h3, 0))
    s.mesh("LiveSmoothOrganic", icosphere(.62, 2).set(smooth=True), "Jade Stone", (x4, h4 + .80, 0), (0, 20, 0), (.92, 1.22, .92))
    s.modifier("LiveSmoothOrganic", "subdivide", levels=3)
    s.modifier("LiveSmoothOrganic", "displace", strength=.42, noiseScale=1.75, octaves=2, seed=90)
    s.modifier("LiveSmoothOrganic", "smooth", factor=.55, iterations=8)
    s.mesh("StoneRest", lathe([(0, 0), (.24, 0), (.25, .01), (.24, .03), (.12, .05), (.14, .16), (0, .16)], 64), "Dark Bronze", (x4, h4, 0))
    s.mesh("LiveRemeshDecimate", knot(.78, .155), "Cobalt Facets", (x5, h5 + .80, 0), (0, 24, 12))
    s.modifier("LiveRemeshDecimate", "remesh", voxelSize=.045, maxResolution=96)
    s.modifier("LiveRemeshDecimate", "decimate", ratio=.09)


def light(s):
    s.tool("environment_set", preset="studio", ambientIntensity=.55, exposureStops=0, hdriVisibleInBackground=False, backgroundColor=[.55, .66, .82])
    s.tool("object_add_light", name="GalleryKeyLight", kind="directional", position=[-7, 12, 6.5], target=[0, 0, 0], color=[1, .88, .72], intensity=6.5, castsShadows=True)
    softbox(s, "CoolFillLight", (6.5, 4.4, 6), (0, 1.2, 0), (3, 2.4), 10, (.72, .85, 1))
    softbox(s, "WarmRimLight", (-7, 3.8, 1.5), (0, 1.4, 0), (1.8, 2), 9, (1, .84, .64))
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", bloomIntensity=.08, vignetteIntensity=.14, exposureStops=-.1)
    camera(s, "AtelierHeroCamera", (0, 2.0, 11.4), (0, 1.75, 0), 34.5)
