"""A small explorer with a lantern walks an old forest path at golden hour."""
from kit import *
from scenes.parts_lanternexplorer import *
from scenes.parts_lanternforest import *

SUN = unit((-.10, .47, -.88))  # toward the sun


def build(s):
    s.tool("scene_new", template="empty", name="Lantern Explorer")
    s.usdz_animation = False
    s.camera, s.fstop, s.frame = "Explorer Camera", 0, 0
    s.spp, s.denoise = 300, False
    explorer(s)
    s.tool("animation_clip", clip="Explorer Walk", activate=True)

    s.material("Forest Floor", (1, 1, 1), .95)
    s.material("Mossy Bark", (1, 1, 1), .9)
    s.material("Root Moss", (1, 1, 1), .92)
    s.material("Fern Green", (1, 1, 1), .85, doubleSided=True, emissive=[.030, .056, .012])
    s.material("Leaf", (1, 1, 1), .8, doubleSided=True, emissive=[.050, .085, .016])
    s.material("Petal", (1, 1, 1), .7, doubleSided=True, emissive=[.06, .06, .055])
    s.material("Dry Leaf", (1, 1, 1), .9, doubleSided=True, emissive=[.035, .018, .004])
    s.material("Grass", (1, 1, 1), .85, doubleSided=True, emissive=[.044, .082, .015])
    s.material("Mushroom Stem", (1, 1, 1), .7, subsurface=.4, subsurfaceColor=[1, .7, .4])
    s.material("Mushroom Cap", (1, 1, 1), .4, subsurface=.3, subsurfaceColor=[1, .5, .2])
    s.material("Path Stone", (1, 1, 1), .8)
    s.material("Ruin Stone", (1, 1, 1), .88)
    for name, glow in (("Sunbeam", [1.15, .82, .38]),):
        ident = str(uuid.uuid5(uuid.NAMESPACE_URL, s.name + name))
        s.tool("automation_run", request=json.dumps({"version": 1, "label": name, "commands": [
            {"op": "material.add", "materialID": ident, "name": name, "settings": {"baseColor": [1, 1, 1, 1], "roughness": 1, "emissive": glow, "alphaMode": "blend", "doubleSided": True}}]}))
    s.material("Light Mote", (1, .8, .4), .5, emissive=[7, 4.2, 1.3])

    relief(s, "Bark", "bark", 256, 1.5, .28)
    cover(s, "Mossy Bark", "Bark", 1.0)
    cover(s, "Root Moss", "Moss", .9)
    cover(s, "Forest Floor", "Moss", .55)
    cover(s, "Path Stone", "Moss", .5)
    cover(s, "Ruin Stone", "Moss", .6)

    put(s, "Forest Floor", earth(), "Forest Floor", tile=2.1)
    s.modifier("Forest Floor", "subdivide", levels=1)
    s.modifier("Forest Floor", "displace", strength=.03, noiseScale=5, octaves=3)

    def stand(source, name, x, z, turn, k=1.0, sink=0.0, tilt=(0, 0)):
        s.instance(source, name, (x, ground(x, z) - sink, z), (tilt[0], turn, tilt[1]), k)

    # Giants. The first two carry the shapes, the others share them.
    put(s, "Old Oak", giant(3, H=10), ["Mossy Bark", "Root Moss"], (2.35, ground(2.35, -2.6) - .12, -2.6), (0, 20, 0), (1.15,) * 3, 1.5)
    put(s, "Leaning Oak", giant(8, .55, 10, 6, -.45, .10, 34, 20, 4), ["Mossy Bark", "Root Moss"], (-2.5, ground(-2.5, -3.6) - .12, -3.6), (0, 200, 0), (1.1,) * 3, 1.5)
    for name in ("Old Oak", "Leaning Oak"): s.modifier(name, "subdivide", levels=1); s.modifier(name, "displace", strength=.035, noiseScale=6, octaves=4)
    far = [("Old Oak", -4.9, -6.8, 130, 1.25), ("Leaning Oak", 1.9, -7.2, 80, 1.15), ("Old Oak", 5.0, -6.0, 250, 1.3), ("Leaning Oak", -6.0, -11.5, 20, 1.5), ("Old Oak", 1.2, -12.5, 310, 1.05),
           ("Leaning Oak", 4.6, -11.6, 160, 1.5), ("Old Oak", -8.2, -16.5, 60, 1.5), ("Leaning Oak", 2.2, -18.0, 300, 1.4), ("Old Oak", 7.4, -16.8, 200, 1.5), ("Leaning Oak", -7.4, -22.0, 110, 1.5), ("Old Oak", -7.9, -2.0, 190, 1.3), ("Leaning Oak", -7.3, -7.0, 260, 1.25), ("Old Oak", -10.6, -11.6, 10, 1.5), ("Leaning Oak", -7.0, -15.6, 210, 1.35)]
    for i, (kind, x, z, turn, k) in enumerate(far): stand(kind, f"Forest Tree {i + 1}", x, z, turn, k, .15)

    # Roots: compass angle, length, radius, bend, hump. One old root of the Leaning Oak still bridges a hollow.
    put(s, "Leaning Oak Roots", root_system((-2.5, -3.6), .60, [(8, 1.5, .13, .5, 0), (38, 2.3, .17, -.45, 0), (66, 2.9, .19, .40, 0), (92, 2.6, .17, -.35, .24), (118, 3.1, .19, .35, 0), (150, 2.4, .16, .4, 0)], 1), "Mossy Bark")
    put(s, "Old Oak Roots", root_system((2.35, -2.6), .86, [(62, 2.0, .19, .4, 0), (92, 2.9, .22, .30, 0), (116, 3.0, .21, -.30, 0), (140, 2.4, .20, .38, 0), (168, 1.6, .17, -.4, 0), (205, 1.7, .17, .4, 0)], 2), "Mossy Bark")
    for name in ("Leaning Oak Roots", "Old Oak Roots"): s.modifier(name, "subdivide", levels=1); s.modifier(name, "displace", strength=.012, noiseScale=11, octaves=3)

    rng = random.Random(12)
    def clear(x, z, near): return abs(x - path_x(z)) > near and not (z > 1.2 and abs(x - .35) < .9)
    ferns = []
    while len(ferns) < 42:
        z = 2.4 - 15 * rng.random() ** 1.4
        x = path_x(z) + rng.choice((-1, 1)) * (.62 + 3.2 * rng.random() ** 1.5)
        if clear(x, z, .6) and all(hypot(x - a, z - b) > .42 for a, b in ferns): ferns.append((x, z))
    for i, (x, z) in enumerate(ferns):
        name, k = f"Fern {i + 1}", rng.uniform(.7, 1.35)
        if i < 2: put(s, name, fern(i + 1, 9 - i, .46 - .06 * i), "Fern Green", (x, ground(x, z) - .02, z), (0, 47 * i, 0), (k,) * 3)
        else: stand(f"Fern {1 + i % 2}", name, x, z, 97 * i, k, .02, (rng.uniform(-8, 8), rng.uniform(-8, 8)))
    n = 0
    while n < 54:
        z = 2.8 - 9 * rng.random() ** 1.3
        x = path_x(z) + rng.choice((-1, 1)) * (.36 + 1.7 * rng.random() ** 1.6)
        if not clear(x, z, .34): continue
        n += 1
        if n < 3: put(s, f"Grass {n}", tuft(n, 26 + 6 * n, .10 + .03 * n), "Grass", (x, ground(x, z), z))
        else: stand(f"Grass {1 + n % 2}", f"Grass {n}", x, z, 77 * n, rng.uniform(.6, 1.2))
    n = 0
    while n < 40:
        z = 2.9 - 6.5 * rng.random() ** 1.2
        x = path_x(z) + rng.choice((-1, 1)) * (.42 + 1.5 * rng.random() ** 1.3)
        if not clear(x, z, .30): continue
        n += 1
        if n == 1: put(s, "Clover 1", clover(), "Fern Green", (x, ground(x, z), z))
        else: stand("Clover 1", f"Clover {n}", x, z, 71 * n, rng.uniform(.7, 1.3), 0)
    put(s, "Meadow Leaves", meadow(lambda x, z: hypot(x, z) > .30), "Fern Green")
    for i in range(12):
        z = 2.5 - .33 * i
        x = path_x(z) + (-1) ** i * (.50 + .75 * rng.random())
        if i == 0: put(s, "Flowers 1", flowers(), ["Fern Green", "Petal"], (x, ground(x, z), z))
        else: stand("Flowers 1", f"Flowers {i + 1}", x, z, 67 * i, rng.uniform(.8, 1.3))
    for i in range(16):
        z = 2.7 - .42 * i
        x = path_x(z) + (-1) ** i * (.42 + 1.1 * rng.random())
        if i == 0: put(s, "Moss Cushion 1", cushion(), "Root Moss", (x, ground(x, z), z), tile=3); s.modifier("Moss Cushion 1", "subdivide", levels=1)
        else: stand("Moss Cushion 1", f"Moss Cushion {i + 1}", x, z, 101 * i, rng.uniform(.6, 1.5))
    spots = [(-.62, .62, 1.0), (.72, .35, .9), (.60, -.62, 1.15), (-.95, -.9, 1.3), (1.15, .95, 1.1), (-.70, -2.3, 1.2), (1.35, -2.0, 1.5), (-1.25, .75, 1.35), (.95, -1.35, 1.2), (-1.6, -2.0, 1.4)]
    for i, (x, z, k) in enumerate(spots):
        if i == 0: put(s, "Mushrooms 1", mushrooms(), ["Mushroom Stem", "Mushroom Cap"], (x, ground(x, z), z), (0, 20, 0), (k,) * 3)
        else: stand("Mushrooms 1", f"Mushrooms {i + 1}", x, z, 83 * i, k)

    z, i = 2.3, 0
    while z > -14.4:
        x = path_x(z) + .10 * sin(i * 2.4)
        i += 1
        name, k = f"Stepping Stone {i}", .9 + .25 * ((i * 7) % 5) / 5
        at = (x, ground(x, z) - .012 + (.016 if abs(z) > .6 else 0), z)
        if i < 3: put(s, name, stone(i), "Path Stone", at, (0, 50 * i, 0), (k, 1, k), 3); s.modifier(name, "subdivide", levels=1)
        else: s.instance(f"Stepping Stone {1 + i % 2}", name, at, (0, 71 * i, 0), (k, 1, k * .95))
        z -= .50 + .10 * (i % 3)

    fallen = []
    while len(fallen) < 105:
        z = 2.9 - 8.5 * rng.random() ** 1.2
        x = path_x(z) + rng.gauss(0, .75)
        if hypot(x, z) > .28: fallen.append((x, ground(x, z) + .012, z))
    put(s, "Fallen Leaves", fallen_leaves(fallen), "Dry Leaf")

    ruin(s)

    # Leaves overhead and close to the lens.
    def sunny(x, y, z, room):
        """Keep the way open between the sun and the explorer."""
        t = max(0, dot(SUN, (x, y - .75, z)))
        return length(sub((x, y - .75, z), mul(SUN, t))) > room
    sprays = []
    while len(sprays) < 44:
        a = rng.random()
        z = 1.2 - 13 * a
        x = path_x(z) + rng.choice((-1, 1)) * rng.uniform(.5, 4.2)
        y, k = 2.55 + .9 * rng.random() + .11 * max(0, -z), rng.uniform(.8, 1.5)
        if sunny(x, y, z, 1.5 * k): sprays.append((x, y, z, k))
    sprays += [(-1.75, 1.62, 1.55, .62), (1.95, 1.72, 1.2, .7), (2.15, 1.45, .6, .8)]
    for i, (x, y, z, k) in enumerate(sprays):
        turn = (90 + 90 * (1 if x > path_x(z) else -1)) + rng.uniform(-50, 50)
        if i < 2: put(s, f"Leafy Branch {i + 1}", spray(i + 1), ["Mossy Bark", "Leaf"], (x, y, z), (0, turn, 0), (k,) * 3)
        else: s.instance(f"Leafy Branch {1 + i % 2}", f"Leafy Branch {i + 1}", (x, y, z), (rng.uniform(-25, 25), turn, rng.uniform(-12, 12)), k)

    def lit_front(x, y, z, a, k):
        """Does the shadow of a crown fall on the open ground between the camera and the explorer?"""
        for i in range(7):
            r = .33 * i * k
            p = (x + r * cos(a * pi / 180), y, z - r * sin(a * pi / 180))
            t = p[1] / SUN[1]
            sx, sz = p[0] - SUN[0] * t, p[2] - SUN[2] * t
            if -2.6 < sx < 1.6 and -1.0 < sz < 3.2: return True
        return False
    # Crowns high above, seen when the view turns up.
    crowns = [(2.35, -2.6, 1.15), (-2.5, -3.6, 1.1)] + [(x, z, k) for _, x, z, _, k in far]
    for i, (x, z, k) in enumerate(crowns):
        if z < -17: continue  # lost in the mist
        for j in range(2):
            a = 180 * j + 47 * i
            if not sunny(x + 2 * cos(a * pi / 180), ground(x, z) + 6 * k, z - 2 * sin(a * pi / 180), 2.6): continue
            if z < -12 and lit_front(x, ground(x, z) + (6.6 + .8 * j) * k, z, a, 3.0 * k): continue  # one huge far leaf would draw a hard triangle on the ground in front
            s.instance(f"Leafy Branch {1 + (i + j) % 2}", f"Crown {i + 1}.{j + 1}", (x, ground(x, z) + (6.6 + .8 * j) * k, z), (20 * j - 10, a, 14), 3.0 * k)

    # Light: sheets of sun between the trunks, a glow behind the ruin, and dust that drifts in it.
    for i, (x, y, z, w, l) in enumerate(((-1.6, 1.8, -2.6, 1.5, 7), (-.5, 2.1, -5.0, 2.0, 9), (1.0, 2.0, -5.6, 1.2, 8))):
        put(s, f"Sunbeam {i + 1}", shaft(SUN, l, w, .12, i), "Sunbeam", (x, y, z))
    eye = (.95, .50, 3.75)
    misty_distance(s, "Misty Distance", eye, ground)  # painted for this eye point
    dust = [(rng.uniform(-2.3, 1.6), rng.uniform(.15, 2.1), rng.uniform(-4.5, 1.3), rng.uniform(.0018, .0042)) for _ in range(75)]
    put(s, "Floating Motes", motes([d for d in dust if hypot(d[0], d[2]) > .35]), "Light Mote")

    s.tool("environment_set", preset="emeraldForest", backgroundColor=[.30, .42, .36], exposureStops=-.12, ambientIntensity=.36, hdriVisibleInBackground=False)
    s.tool("object_add_light", name="Low Sun", kind="directional", position=[9 * v for v in SUN], target=[0, 0, 0], color=[1, .70, .34], intensity=8.5, castsShadows=True)
    hx, hy, hz = HAND
    s.tool("object_add_light", name="Lantern Light", kind="point", position=[hx, hy - .25, hz + .20], color=[1, .33, .05], intensity=3.0, range=5.0, castsShadows=False)
    s.tool("object_add_light", name="Lantern Pool", kind="point", position=[hx, hy - .40, hz + .36], color=[1, .33, .05], intensity=1.75, range=3.0, castsShadows=False)
    # The lantern lights her from below. A little warm light from above keeps her nose from turning gray.
    s.tool("object_add_light", name="Face Glow", kind="point", position=[.12, 1.32, .52], color=[1, .60, .28], intensity=1.3, range=1.2, castsShadows=False)
    for name in ("Lantern Light", "Lantern Pool"): s.tool("object_reparent", object=name, parent="Lantern", preserveWorld=True)
    # Trees and the far wall keep most of the sky out of final pictures, while the live view lights every nook with it.
    # So half of the sky comes from soft lights without shadows, which reach both views alike.
    for name, way, color, strength in (("Sky from the Left", (-.70, .55, .46), [.56, .88, .78], .90), ("Sky from the Right", (.60, .50, .62), [.62, .87, .86], .32)):
        s.tool("object_add_light", name=name, kind="directional", position=[9 * v for v in way], target=[0, 0, 0], color=color, intensity=strength, castsShadows=False)
    x, z = path_x(-15.2), -15.2
    s.tool("add_area_light", name="Ruin Fill", position=[x + .2, 3.2, z + 4.4], target=[x + .2, 1.9, z], width=3, height=2, intensity=2.6, color=[.60, .95, .84], range=6.5, castsShadows=False)
    s.tool("add_area_light", name="Forest Bounce", position=[-3.6, 2.6, 2.6], target=[-2.4, 1.2, -3.0], width=4, height=3, intensity=2.6, color=[.52, .86, .78], castsShadows=False)
    s.tool("add_area_light", name="Warm Rim", position=[-.9, 2.1, -1.7], target=[0, .85, 0], width=1.2, height=.8, intensity=9, color=[1, .66, .30], castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", colorLook="neutral", filmGrain=0, vignetteIntensity=.34, bloomIntensity=.28, bloomThreshold=1.2, ssaoIntensity=1.0, ssaoRadius=.35)
    s.tool("object_add_camera", name="Explorer Camera", position=[.95, .50, 3.75], target=[-.38, .72, 0], focalLengthMM=46, setActive=True)
    s.tool("camera_edit", action="set", camera="Explorer Camera", blur=True, fStop=1.6, focusObject="Explorer Head")


def ruin(s):
    """A broken arch at the end of the path, built from shared worn blocks."""
    X, Z = path_x(-15.2), -15.2
    Y = ground(X, Z) - .1
    n = 0
    def lay(x, y, z, turn=(0, 0, 0), k=(1, 1, 1)):
        nonlocal n
        n += 1
        at = (X + x, Y + y, Z + z)
        if n < 3: put(s, f"Ruin Block {n}", block(n), "Ruin Stone", at, turn, k, 1.4)
        else: s.instance(f"Ruin Block {1 + n % 2}", f"Ruin Block {n}", at, turn, k)
    rng = random.Random(4)
    w = 1.45
    for side in (-1, 1):
        for c in range(8):
            lay(side * w, .33 * c * 1.22, 0, (rng.uniform(-1, 1), 180 * (c % 2) + rng.uniform(-3, 3), rng.uniform(-1, 1)), (1.45, 1.22, 1.6))
    top = .33 * 8 * 1.22
    for i in range(13):  # the round arch, one stone fallen
        a = pi * (i + .5) / 13
        if i == 10: continue
        lay(cos(a) * w * 1.02, top + sin(a) * w * 1.02 - .1, 0, (0, 0, a * 180 / pi - 90), (.78, 1.35, 1.5))
    for side, courses in ((-1, 6), (1, 4)):  # walls that crumble away to both sides
        for c in range(courses):
            for i in range(max(0, 4 - c // 2 - (side > 0))):
                lay(side * (w + .72 + .70 * i + .30 * (c % 2)), .33 * c * 1.22, 0, (0, 180 * (i % 2) + rng.uniform(-3, 3), 0), (1.35, 1.2, 1.35))
    for x, z, r, k in ((.7, 1.3, 30, 1.1), (-1.9, 1.5, 70, 1.3), (2.5, 1.2, 110, 1.2), (1.6, 2.2, 15, .9)): lay(x, .02, z, (8, r, 14), (k, k, k))
    for i in range(3): lay(-.9 + .0 * i, -.12 + .10 * i, .85 - .32 * i, (0, 2, 0), (1.3, .7, 1)); lay(0, -.12 + .10 * i, .85 - .32 * i, (0, -1, 0), (1.9, .7, 1)); lay(.9, -.12 + .10 * i, .85 - .32 * i, (0, 183, 0), (1.3, .7, 1))
    put(s, "Ivy 1", ivy([(-1.2, 4.1, .42), (-1.25, 3.4, .48), (-1.05, 2.7, .46), (-1.15, 2.1, .44)], 2, .20, 42), ["Mossy Bark", "Leaf"], (X, Y, Z))
    s.instance("Ivy 1", "Ivy 2", (X + 2.5, Y - .6, Z), (0, 12, 0))
    s.instance("Ivy 1", "Ivy 3", (X - .7, Y - .9, Z), (0, -10, 0), 1.0)
