"""After the Storm. A row of stilt houses facing a westward sound."""
from math import cos, exp, hypot, pi, sin
from random import Random

from kit import Mesh, box, clamp, cylinder, fbm, heightfield, lathe, mix, mountain, planks
from kit import prism, rock, smoothstep, sphere, torus, tube, window
from scenes.parts_villagegameset import png
from scenes.parts_studio import camera


def squall(s):
    # A depth-independent storm front painted with turbulent noise. Its low,
    # bright opening reflects in the real rippled mesh in front of the houses.
    width, height = 640, 240
    def pixel(i, j):
        x = (i - 320) / 400
        y = (200 - j) / 400
        d = hypot(x - .258, y - .156)
        storm = fbm(5 * x, 13 * y, seed=26, octaves=7, gain=.61)
        cloud = smoothstep(-.12, .30, storm + 2.4 * (y - .17) + .58 * d)
        gold = exp(-d * 7)
        sky = mix((110, 143, 166), (255, 164, 79), min(1, gold * 2.4))
        water = mix((34, 58, 83), (89, 107, 127), clamp(.48 - storm))
        result = mix(sky, water, cloud * smoothstep(.012, .135, d + .077*storm))
        return bytes(int(clamp((v + 170 * gold ** 3) * (1 + storm * .28), 0, 255)) for v in result)

    path = s._temp / "Break in the weather.png"
    png(path, width, height, [b"".join(pixel(i, j) for i in range(width)) for j in range(height)])
    s.tool("image_add", name="Rain front", path=str(path))
    s.material("Storm light", (0, 0, 0), 1, 1, emissive=[2.7, 2.7, 2.7], ior=1)
    s.tool("build_steps", label="Cloud layer", steps=[
        {"op": "material.texture", "materialID": "Storm light", "channel": "emissive", "imageID": "Rain front"}])
    m = Mesh()
    m.grid([[(-160, -18, -174), (160, -18, -174)], [(-160, 102, -174), (160, 102, -174)]])
    m.corner_uvs = lambda: iter((0, 1, 1, 1, 1, 0, 0, 0))
    s.mesh("Squall moving north", m, "Storm light")
    s.mesh("Evening disc", sphere(2.1, 24, 12), "Fresnel lamp", (50.8, 32.77, -171))


def dinghy(s):
    # A lapstrake double-ender. Keep the near-facing planks narrow at the keel.
    hull = Mesh()
    def station(i, t, side, lip=0):
        f = i / 16 - 1
        half_beam = max(0, (1 - abs(f)**2)**.78)
        return (f * (1.8 + t*.33), -.22 + .63*t + .22*f**4,
                side * half_beam * (.19 + .58*t**.74 + lip))

    for side in (-1, 1):
        for plank in range(6):
            rows = [[station(i, (plank+j) / 6, side, .012 if j == 0 else 0) for i in range(33)] for j in (0, 1)]
            hull.grid(rows, slot=1 if plank == 5 else 0, flip=side < 0)
            hull.join(tube(rows[0], .012, 5), slot=1 if plank == 5 else 0)
        hull.join(tube([station(i, 1, side) for i in range(33)], .045, 8), slot=2)
        for i in range(4, 31, 2):
            hull.join(tube([station(i, t/5, side, -.086) for t in range(6)], .028, 6), slot=3)
    hull.join(box(2.52, .067, .49), (0, .01, 0), slot=3)
    for x in (-1.14, 0, 1.14):
        hull.join(box(.29, .054, 1.32-.38*abs(x), .013, 1), (x, .297, 0), slot=3)
    for sign in (-1, 1):
        hull.join(tube([(-1.56, .39, sign*.23), (.86, .39, sign*.13)], .026, 8), slot=1)
        hull.join(box(.54, .043, .14, .018, 1), (-1.29, .37, sign*.22), slot=3)
    s.mesh("Ingrid • clinker tender", hull, ["Fjord enamel", "Chalk", "Tar", "Wet boards"],
           (-2.85, 0, 15.41), (0, 16, 0))
    line = Mesh()
    line.join(tube([(-.805 + 1.663*t/20, .62 + .13*t/20 - .27*sin(pi*t/20), 14.823 - .53*t/20)
                    for t in range(21)], .021, 8))
    for j in range(4):
        line.join(torus(.148, .024, 24, 6), (.863, .72+j*.045, 14.294))
    for j in range(6):
        line.join(torus(.24 + .021*j, .022, 32, 6), (1.77, .572+.009*j, 15.14), (0, j*16, 0), (1.15, 1, .89))
    s.mesh("Painter and coil", line, "Hemp")
    ring = torus(.33, .085, 48, 10)
    ring.slots = [0 if i%12 < 3 else 1 for i in range(len(ring.faces))]
    ring.join(torus(.462, .017, 48, 6), slot=2)
    for index in range(4):
        a = (index+.25) * pi/2
        ring.join(tube([(.322*cos(a), 0, .322*sin(a)), (.47*cos(a), 0, .47*sin(a))], .029, 6))
    s.mesh("Lifebuoy", ring, ["Chalk", "Signal red", "Hemp"], (4.57, 1.0, 17.10), (77, 19, 0))


def details(index, house):
    # Salt-stripped boards, an iron latch, and a planter of pelargoniums.
    rng = Random(index+3)
    for _ in range(120):
        x = rng.randrange(-12, 13)*.16 + rng.uniform(-.061, .061)
        y = rng.random()**2 * .79
        house.join(box(rng.uniform(.003, .014), rng.uniform(.038, .19), .014), (x, y, 3.005), slot=5)
    house.join(sphere(.051, 10, 6), (.31, 1.04, 3.198), slot=6)
    if index in (1, 2, 4):
        for side in (-1, 1):
            house.join(box(1.04, .19, .31, .025, 1), (side*1.21, .76, 3.135), slot=5)
            for k in range(40):
                p = (side*1.21 + rng.uniform(-.49, .49), rng.uniform(.94, 1.06), rng.uniform(3.16, 3.24))
                house.join(sphere(.071, 6, 4), p, slot=7 if k%4 else 8)
    if index in (2, 3):
        house.join(tube([(0, 2.54, 3.01), (0, 2.72, 3.21), (0, 2.67, 3.41)], .034, 8), slot=1)
        house.join(cylinder(.21, .11, 16, top=.081), (0, 2.55, 3.41), slot=1)
        house.join(sphere(.104, 12, 6), (0, 2.51, 3.41), slot=3)


def house(s, i, x, z, tint, scale):
    m = Mesh()
    m.join(prism([(-2, 0), (2, 0), (2, 3.3), (0, 5.3), (-2, 3.3)], 6))
    for k in range(-12, 13):
        m.join(box(.038, 5.28 - abs(k * .16), .06), (k * .16, 0, 3.01))
    for side in (-1, 1):
        m.join(box(3.26, .13, 6.55), (1.13 * side, 4.16, 0), (0, 0, -45 * side), slot=1)
        for k in range(19):
            m.join(box(3.26, .17, .026), (1.13 * side, 4.17, -3.2 + k * .355), (0, 0, -45 * side), slot=1)
        m.join(box(3.3, .18, .11), (1.13 * side, 4.10, 3.28), (0, 0, -45 * side), slot=2)
        m.join(box(.14, 3.33, .14), (side * 1.98, 0, 3.01), slot=2)
        for k in (-2, 0, 2):
            side_light = window(.95, 1.32)
            side_light.slots = [2 if t == 0 else 4 for t in side_light.slots]
            m.join(side_light, (side * 2.04, 1, k), (0, 90 * side, 0))
    for k, (a, b) in enumerate([(-1.21, .98), (1.21, .98), (0, 3.3)]):
        w = window(.84, 1.14)
        w.slots = [2 if t == 0 else 3 + int((i * 7 + k**2 + i*k) % 5 < 3 and (i, k) != (3, 2)) for t in w.slots]
        m.join(w, (a, b, 3.10))
    m.join(box(1.03, 2.25, .1), (0, 0, 3.08), slot=2)
    m.join(box(.88, 2.16, .1), (0, 0, 3.13), slot=1)
    m.join(box(.52, 2, .61), (-.9, 4, -.7), slot=1)
    m.join(box(.63, .13, .7), (-.9, 5.98, -.7), slot=2)
    details(i, m)
    s.mesh(f"Rorbu {i+1}", m, [tint, "Tar", "Chalk", "Supper", "Glazing", "Saltwood", "Hemp", "Rosemary", "Signal red"], (x, 1, z), (0, 19, 0), scale)
    dock = Mesh().join(box(4.6, .23, 8.5), (0, -.23, .75))
    for a in (-1.9, 1.9):
        for b in (-2.5, 1, 4.7):
            dock.join(cylinder(.125, 2.25, 10), (a, -2.1, b))
    s.mesh(f"Pilings {i+1}", dock, "Tar", (x, 1, z), (0, 19, 0), (scale, 1, scale))


def beacon(s):
    m = lathe([(1.45, 0), (1.12, 5.2), (1.43, 5.45), (1.43, 5.7), (0, 5.7)], 24)
    m.join(cylinder(1, 1.4, 24), (0, 5.7, 0), slot=1)
    m.join(cylinder(.87, 1, 24), (0, 7.1, 0), slot=2)
    m.join(cylinder(1.3, .8, 24, top=.12), (0, 8.1, 0), slot=1)
    m.join(cylinder(.04, 1, 8), (0, 8.85, 0), slot=3)
    for i in range(12):
        a = pi * i / 6
        for r, y in ((.89, 7.1), (1.38, 5.7)):
            m.join(cylinder(.045, 1, 6), (r*cos(a), y, r*sin(a)), slot=3)
    m.join(torus(1.38, .038, 32, 6), (0, 6.68, 0), slot=3)
    s.mesh("Entrance light", m, ["Chalk", "Oxide", "Fresnel lamp", "Tar"], (18, 1.3, -17))


def compose(s):
    r = Random(73)
    s.material("Tar", (.028, .027, .033), .25)
    s.material("Chalk", (.84, .74, .61))
    s.material("Oxide", (.61, .043, .017))
    s.material("Ochre", (.77, .33, .049))
    s.material("Supper", (.47, .24, .07), .18, emissive=[4, 1.55, .28])
    s.material("Glazing", (.02, .044, .062), .08, .25)
    s.material("Fresnel lamp", (1, .95, .71), emissive=[14, 10, 4])
    s.material("Tide", (.014, .065, .092), .085, .58)
    s.material("Granite", (.065, .08, .103), .29)
    s.material("Distant blue", (.11, .16, .21), emissive=[.06, .085, .13])
    s.material("Wet boards", (.13, .064, .028), .24)
    s.material("Hemp", (.42, .27, .11), .71)
    s.material("Fjord enamel", (.012, .156, .19), .25, doubleSided=True)
    s.material("Signal red", (.91, .071, .012), .39)
    s.material("Rosemary", (.056, .16, .059))
    s.material("Saltwood", (.29, .16, .097))
    squall(s)
    for i, (x, h, z) in enumerate([(-51, 42, -91), (-12, 25, -101), (66, 30, -92), (40, 13, -75)]):
        s.mesh(f"Headland {i+1}", mountain(84, 44, h, 4+i, n=53, snow=.68),
               ["Distant blue", "Distant blue", "Chalk"], (x, -.3, z))
    water = heightfield(110, 123, lambda x, z: .036 * sin(z * 2 + sin(.9*x)) +
                        .013 * sin(6*z + 2*sin(1.1*x + z)) + .011 * cos(x*3 + z*8), 165, 280)
    water.bend(lambda x, y, z: (x, y, 61.5 - 123 * ((61.5 - z) / 123)**1.85))
    s.mesh("Sound", water, "Tide", (0, 0, -35.5))
    coast = Mesh()
    for i in range(75):
        a = r.uniform(-19, 3)
        x, z = (a, -5 - a * .58 + r.uniform(-6, 0)) if i < 45 else (r.uniform(13, 26), r.uniform(-20, -15))
        coast.join(rock(r.uniform(1, 3.6), i, 6), (x, .1, z))
    s.mesh("Black skerries", coast, "Granite")
    for i, tint in enumerate(["Oxide", "Oxide", "Ochre", "Oxide", "Chalk", "Oxide"]):
        house(s, i, -16 + i * 4.13, 8.4 - i * 2.58, tint, [1, 1.1, .91, .84, .74, .69][i])
    beacon(s)
    s.mesh("Stringers", box(3.29, .29, 12.99), "Tar", (3.7, .21, 20), (0, 13, 0))
    s.mesh("Landing", planks(3.4, 13, 53), ["Wet boards", "Tar"], (3.7, .54, 20), (0, 13, 0))
    posts = Mesh()
    for x in (-1.48, 1.48):
        for j in range(5):
            posts.join(cylinder(.134, 2.55, 14), (x, -2, -6.2 + j*3))
            posts.join(cylinder(.136, .12, 14), (x, .36, -6.2 + j*3), slot=1)
    s.mesh("Bollards", posts, ["Tar", "Chalk"], (3.7, .54, 20), (0, 13, 0))
    dinghy(s)
    gulls = Mesh()
    for j in range(9):
        gulls.join(tube([(-.62, .07, 0), (-.31, .17, 0), (0, 0, 0), (.31, .16, 0), (.67, .09, 0)],
                        [.005, .042, .036, .042, .005], 5), (r.uniform(-7, 9), r.uniform(7, 10), r.uniform(-19, -8)),
                   (0, r.uniform(-36, 36), r.uniform(-26, 26)))
    for j in (2, 3):
        x, z, scale = (-16+j*4.13, 8.4-j*2.58, .91 if j == 2 else .84)
        s.tool("object_add_light", name=f"Porch {j}", kind="point", position=[x+1.24*scale, 1+2.36*scale, z+3.38*scale],
               color=[1, .56, .24], intensity=1.05, range=2, castsShadows=False)
    s.mesh("Kittiwakes", gulls, "Tar")
    s.tool("environment_set", preset="daylight", ambientIntensity=.41, hdriVisibleInBackground=False, backgroundColor=[.38, .48, .67])
    s.tool("object_add_light", name="Raking sun", kind="directional", position=[22, 6, 5], target=[0, 0, 0],
           color=[1, .62, .29], intensity=7, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", bloomEnabled=True, bloomThreshold=1.9, bloomIntensity=.28)
    s.tool("configure_atmosphere", fogDensity=.008, fogColor=[.24, .33, .44], fogStartDistance=25, fogMaxOpacity=.45)
    camera(s, "From the ferry", (0, 2.05, 26), (0, 3.15, 0), 29)
