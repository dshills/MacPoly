"""A humpback whale glides through a sea of clouds at sunrise, with a village and gardens on its back."""
from pathlib import Path
from scenes.parts_skywhale import *

CAMERA, AIM, LENS = (0, 3.2, 44), (.3, 2.4, 0), 42
PLACE, TURN = (0, 2.0, 0), (9, -30, 14)
FLIGHT = "Whale in Flight"
CLOUDS = True
LEVEL = (-TURN[0] * .6, 0, -TURN[2] * .62)      # turns houses and trees most of the way back to upright


# ---- Clouds -----------------------------------------------------------------
def smoke(s, name, shapes, position, size, scale, cells, **look):
    s.tool("objects_edit", objects=shapes, visible=False, renderVisible=False)
    s.tool("scene_volume", action="add", kind="smoke", name=name, position=position, size=size, cells=cells, startFrame=-1, endFrame=0,
           **{**dict(density=.55, color=[.97, .95, .965], anisotropy=.35), **look}, buoyancy=0, weight=0, swirl=0, turbulence=420, fade=0,
           openSides=["left", "right", "bottom", "top", "back", "front"], emitters=[{"object": shape, "smoke": 24, "heat": 0, "speed": 0} for shape in shapes])
    s.tool("object_transform", object=name, scale=[scale] * 3)
    s.tool("volume_bake", action="run", object=name)


def cloud_sea(s):
    def top(x, z):
        y = 1.5 * fbm(x * .022 + 3, z * .026, 1, 3, 4) * 2
        wx, wz = x + 3 * noise(x * .07, z * .07, 5, 9), z + 3 * noise(x * .07, z * .07, 9, 2)
        big = heaps(wx, wz, 23, 3)
        mid = heaps(wx, wz, 9.5, 8)
        return -3.5 + y + 9.0 * big + 5.0 * mid * (.4 + .6 * big)
    def seen(x, z):                              # what the camera sees, and a margin, wider on the side of the sun
        wide = .43 * (CAMERA[2] + 34 - z)
        return -wide - 10 < x < wide + 20
    s.mesh("Cloud Sea Shape", sheet(150, 150, top, 44, 44, seen), "Cloud", (0, -21, -34))
    s.modifier("Cloud Sea Shape", "subdivide", levels=2, viewportLevels=2)
    s.modifier("Cloud Sea Shape", "displace", strength=1.5, noiseScale=.35, octaves=4, seed=4)
    s.modifier("Cloud Sea Shape", "solidify", thickness=5, solidifyOffset=-1)
    smoke(s, "Cloud Sea", ["Cloud Sea Shape"], [0, -19, -34], [100, 17.4, 100], 1.5, 166)


def cube_puffs(spots):
    """Each ball is a cube that the subdivide modifier makes round."""
    m = Mesh()
    for i, (p, r) in enumerate(spots): m.join(box(1.45, 1.45, 1.45), add(p, (0, -.72 * r, 0)), (0, 41 * i % 90, 0), r)
    return m


def towers(s):
    """One heap of puffs, turned and scaled into a whole range of towering clouds."""
    s.mesh("Cloud Tower 1", cube_puffs(cauliflower(random.Random(5))), "Cloud")
    s.modifier("Cloud Tower 1", "subdivide", levels=2, viewportLevels=2)
    s.modifier("Cloud Tower 1", "displace", strength=.075, noiseScale=5.5, octaves=5, seed=9)
    names = []
    for i, (x, z, wide, tall, turn) in enumerate(((-88, -14, 36, 41, 0), (-52, -34, 27, 27, 130), (-122, 2, 27, 30, 215), (-20, -42, 24, 15, 300), (28, -44, 27, 17, 75),
                                                  (70, -20, 27, 25, 160), (104, -30, 36, 36, 250), (134, 4, 24, 22, 20), (-104, -44, 30, 26, 95), (-71, -4, 31, 18, 40))):
        names.append(f"Cloud Tower {i + 1}")
        at, rot, size = (x, -33, z - 190), (0, turn, 0), (wide, tall, wide)
        if i: s.instance("Cloud Tower 1", names[-1], at, rot, size)
        else: s.place(names[0], at, rot, size)
    smoke(s, "Cloud Towers", names, [0, 8, -190], [100, 20.7, 44], 3, 240)      # their feet stand behind the sea


# ---- The whale ------------------------------------------------------------------
def ride(s, name):
    """Let an object fly along with the whale. Its place is measured from the whale."""
    s.tool("object_reparent", object=name, parent=FLIGHT, preserveWorld=False)
    return name


def whale_body(s, folder):
    color, bump, wet = skin_pictures(folder)
    for name, path in (("Whale Skin", color), ("Whale Skin Bumps", bump), ("Whale Skin Wetness", wet)): s.tool("image_add", name=name, path=path)
    s.material("Whale Skin", (1, 1, 1), 1.0, clearcoat=.55, clearcoatRoughness=.22)
    s.tool("build_steps", label="Whale skin", steps=[{"op": "material.texture", "materialID": "Whale Skin", "channel": c, "imageID": i}
           for c, i in (("baseColor", "Whale Skin"), ("normal", "Whale Skin Bumps"), ("metallicRoughness", "Whale Skin Wetness"))])
    s.material("Eye", (.030, .024, .022), .08, clearcoat=1, clearcoatRoughness=.02)
    s.material("Iris", (.190, .095, .036), .12, clearcoat=1, clearcoatRoughness=.02)
    s.material("Pupil", (.006, .005, .005), .05, clearcoat=1, clearcoatRoughness=.02)
    s.material("Eye Light", (1, .97, .92), .2, emissive=[1.5, 1.35, 1.15])
    s.material("Barnacle", (.34, .32, .29), .8)
    s.material("Barnacle Inside", (.07, .055, .05), .9)
    s.tool("object_add_empty", name=FLIGHT)
    s.tool("object_transform", object=FLIGHT, translation=list(PLACE), rotationDegrees=list(TURN))
    body = whale()
    ride(s, s.mesh("Whale", body, "Whale Skin"))
    for wave, name in enumerate(("Tail Up", "Tail Follows", "Fins Up")):
        s.tool("shape_key_add", object="Whale", name=name, vertexDeltas=swim(body, wave), weight=0)
        s.tool("shape_key_edit", object="Whale", shapeKey=name, action="range", minimum=-1, maximum=1)
    s.modifier("Whale", "subdivide", levels=2, viewportLevels=2)
    ride(s, s.mesh("Knobs on the Head", bumps(), "Whale Skin"))
    s.modifier("Knobs on the Head", "subdivide", levels=1, viewportLevels=1)
    for side, name in ((1, "Left"), (-1, "Right")):
        ride(s, s.mesh(f"{name} Eye", eye(side), ["Whale Skin", "Eye", "Iris", "Pupil", "Eye Light"]))
    spots = [(.030, LOW - 6, 1, 1.0), (.045, LOW - 9.5, 1, .8), (.10, LOW - 2.0, 1, .8), (.075, LOW + 7, 1, .7), (.03, LOW - 6, -1, 1), (.16, LOW + 4.6, 1, .75), (.40, LOW - 1, 1, .9), (.80, LOW + 5, 1, .7), (.60, LOW + 3, -1, .9)]
    for i, (t, row, side, k) in enumerate(spots):
        p, n = on_skin(t, row, side)
        # Euler angles that bring +Y onto the normal.
        z = math.degrees(math.asin(clamp(-n[0], -1, 1)))
        x = math.degrees(math.atan2(n[2], n[1]))
        if i < 1: first = s.mesh("Barnacles 1", barnacles(), ["Barnacle", "Barnacle Inside"])
        else: s.instance(first, f"Barnacles {i + 1}")
        q = _euler(n, i * 50)
        s.place(f"Barnacles {i + 1}", add(p, mul(n, -.035)), q, k)
        ride(s, f"Barnacles {i + 1}")
    # Some knobs carry barnacles of their own.
    count = 0
    for t, row, size, where, crowned in KNOBS:
        if not crowned or not where & 1: continue
        count += 1
        name = f"Small Barnacles {count}"
        if count == 1: s.mesh(name, barnacles(4, 3, .10), ["Barnacle", "Barnacle Inside"])
        else: s.instance("Small Barnacles 1", name)
        p, n = on_skin(t, row, 1)
        s.place(name, add(p, mul(n, size * .52)), _euler(n, count * 70), size / .15)
        ride(s, name)


def _euler(n, spin=0.0):
    """Angles (X first, then Y, then Z) that turn +Y toward n."""
    # Tip about X by the angle from up, then about Y toward the heading of n.
    return (math.degrees(math.acos(clamp(n[1], -1, 1))), math.degrees(math.atan2(n[0], n[2])), 0)


# ---- The village -------------------------------------------------------------------
def village(s, folder):
    s.tool("image_add", name="Village Land", path=land_picture(folder))
    s.material("Village Land", (1, 1, 1), .92)
    s.tool("build_steps", label="Village land", steps=[{"op": "material.texture", "materialID": "Village Land", "channel": "baseColor", "imageID": "Village Land"}])
    for name, color, rough in (("Plaster", (.86, .76, .62), .85), ("Rose Plaster", (.84, .55, .42), .85), ("Blue Plaster", (.46, .62, .74), .85),
                               ("Terracotta", (.62, .19, .085), .75), ("Slate Blue Roof", (.10, .19, .29), .65), ("Ochre Roof", (.66, .36, .10), .75),
                               ("Timber", (.18, .095, .05), .8), ("Stone", (.40, .35, .31), .9), ("Teal Door", (.05, .26, .29), .6), ("White Paint", (.88, .84, .78), .55),
                               ("Coral Paint", (.78, .17, .10), .55), ("Dark Metal", (.05, .055, .065), .4), ("Rope", (.46, .33, .19), .9), ("Planks", (.40, .24, .13), .8), ("Bark", (.15, .09, .055), .9)):
        s.material(name, color, rough)
    s.material("Mossy Root", (.085, .072, .036), .9)
    s.material("Warm Window", (1, .72, .34), .4, emissive=[2.6, 1.25, .38])
    s.material("Lighthouse Lamp", (1, .85, .5), .3, emissive=[9, 5.6, 2.2])
    s.material("Leaf Shade", (.030, .070, .020), .9)
    s.material("Leaves", (1, 1, 1), .6, emissive=[.018, .024, .005], doubleSided=True)
    s.material("Blossom Shade", (.40, .16, .15), .9)
    s.material("Blossoms", (1, 1, 1), .6, emissive=[.06, .032, .026], doubleSided=True)
    ride(s, s.mesh("Village Land", land(), "Village Land"))
    s.modifier("Village Land", "subdivide", levels=1, viewportLevels=1)
    walls, roofs = ("Plaster", "Rose Plaster", "Blue Plaster"), ("Terracotta", "Slate Blue Roof", "Ochre Roof")
    first = {}
    for i, (x, z, turn, k, kind, roof) in enumerate(HOMES):
        name, at, rot = f"House {i + 1}", (x, ground(x, z) + .03, z), add(LEVEL, (0, turn + 14, 0))
        kinds = [walls[(i * 2) % 3], roofs[roof], "Timber", "Warm Window", "Stone", "Teal Door"]
        if kind not in first: first[kind] = s.mesh(name, home(kind), kinds, at, rot, k)
        else:
            s.instance(first[kind], name, at, rot, k)
            for slot in (0, 1): s.tool("material_assign", object=name, material=kinds[slot], slot=slot)
        ride(s, name)
    x, z = 6.0, -.1
    ride(s, s.mesh("Lighthouse", lighthouse(), ["White Paint", "Coral Paint", "Dark Metal", "Lighthouse Lamp", "Stone"], (x, ground(x, z) + .02, z), LEVEL, 1.12))
    bridge = ground(GORGE + .70, .86), ground(GORGE - .70, .86)
    ride(s, s.mesh("Rope Bridge", rope_bridge(1.3), ["Planks", "Rope", "Timber"], (stream(.86), sum(bridge) / 2 + .05, .86), (0, 0, math.degrees(math.atan2(bridge[0] - bridge[1], 1.4))), 1.15))
    ride(s, s.mesh("Roots", roots(), "Mossy Root"))
    trees(s)
    water_(s, folder)


def trees(s):
    green, warm, rose = ((.075, .19, .035), (.26, .38, .06)), ((.42, .20, .03), (.78, .46, .08)), ((.86, .42, .38), (.95, .72, .62))
    kinds = {"Oak": lambda n, *p: leafy(s, n, round_tree(3), 620, 3, *p, size=.075, tones=green),
             "Golden Tree": lambda n, *p: leafy(s, n, round_tree(8, .85), 480, 5, *p, size=.07, tones=warm),
             "Blossom Tree": lambda n, *p: leafy(s, n, round_tree(6, .8), 520, 7, *p, size=.062, leaf="Blossoms", shade="Blossom Shade", tones=rose),
             "Cypress": lambda n, *p: leafy(s, n, cypress_tree(), 420, 9, *p, size=.07, tones=((.03, .10, .035), (.09, .20, .05))),
             "Bush": lambda n, *p: leafy(s, n, (cylinder(.02, .06, 5), [((0, .07, 0), (.13, .10, .12)), ((.10, .05, .04), (.09, .07, .09))]), 170, 4, *p, size=.05, tones=green)}
    places = [("Oak", -1.75, -.35, 1.45), ("Oak", -2.35, .62, .95), ("Golden Tree", -1.15, -.55, 1.0), ("Blossom Tree", -.95, 1.35, .75), ("Cypress", -2.75, -.35, 1.0), ("Golden Tree", -2.9, .9, .7),
              ("Blossom Tree", 1.95, 1.32, .8), ("Cypress", 1.0, .10, 1.05), ("Cypress", 4.15, -.25, 1.15), ("Cypress", 4.42, -.5, .9), ("Oak", .55, -1.0, 1.05), ("Oak", 1.7, -1.35, 1.1),
              ("Blossom Tree", 4.95, .25, .85), ("Golden Tree", 5.3, -.85, .85), ("Oak", 3.35, -1.5, 1.0), ("Blossom Tree", 3.05, .28, .62), ("Cypress", 2.95, 1.55, .7), ("Golden Tree", .55, .72, .75),
              ("Cypress", 6.75, .35, .8), ("Oak", 6.55, -.75, .7), ("Golden Tree", 4.45, 1.55, .6), ("Cypress", -.98, .28, .9), ("Oak", 4.6, -1.2, .8), ("Blossom Tree", -3.2, .1, .6)]
    rng = random.Random(3)
    for i in range(46):
        a = rng.uniform(0, tau)
        k = rng.uniform(.80, .95)
        x, z = LAND[0] + cos(a) * LAND[1] * k * .98, sin(a) * LAND[2] * k
        if shore(x, z) < 1.0 and gorge(x, z) < .2: places.append(("Bush", x, z, rng.uniform(.6, 1.5)))
    for i in range(22):                          # low growth where the land runs out
        x = LAND[0] + LAND[1] * lerp(-.95, .98, (i + rng.random()) / 22)
        z = next((k / 50 for k in range(150, 20, -1) if back_height(x, k / 50) is not None and shore(x, k / 50) < rng.uniform(.90, 1.0)), None)
        if z and gorge(x, z) < .2 and abs(x - stream(2)) > .5: places.append(("Bush", x, z, rng.uniform(.35, .75)))
    count, first = {}, {}
    for kind, x, z, k in places:
        n = count[kind] = count.get(kind, 0) + 1
        name, at, rot = f"{kind} {n}", (x, ground(x, z) - .02, z), add(LEVEL, (0, rng.uniform(0, 360), 0))
        if n == 1: first[kind] = kinds[kind](name, at, (LEVEL[0], 0, LEVEL[2]), k)
        else: s.instance(first[kind], name, at, rot, k)
        ride(s, name)


def upright(points):
    """World directions as seen from the whale."""
    a, b, c = (rotate(e, TURN) for e in ((1, 0, 0), (0, 1, 0), (0, 0, 1)))
    return [(dot(p, a), dot(p, b), dot(p, c)) for p in points]


def water_(s, folder):
    s.tool("image_add", name="Falling Water", path=veil_picture(folder))
    s.material("Falling Water", (1, 1, 1), .6, emissive=[.10, .09, .09], doubleSided=True)
    s.tool("build_steps", label="Falling water", steps=[{"op": "material.set", "materialID": "Falling Water", "settings": {"alphaMode": "blend"}},
           {"op": "material.texture", "materialID": "Falling Water", "channel": "baseColor", "imageID": "Falling Water", "settings": {"wrap": "clampToEdge"}}])
    s.material("Stream", (.10, .24, .30), .06, clearcoat=1, clearcoatRoughness=.03)
    m = Mesh()
    rows = []
    for j in range(26):
        z = lerp(-1.1, FALL, j / 25)
        w = lerp(.42, .30, smoothstep(-1.0, 0, z))
        y = (back_height(stream(z), z) or 0) + .235 - .10 * smoothstep(1.5, 2.05, z)
        rows.append([(stream(z) + w * q, y - .02 * abs(q), z) for q in (-1, -.5, 0, .5, 1)])
    m.grid(rows, flip=True)
    ride(s, s.mesh("Stream", m, "Stream"))
    fall = waterfall()
    fall.points = upright(fall.points)
    z = FALL - .05
    ride(s, s.mesh("Waterfall", fall, "Falling Water", (stream(z), (back_height(stream(z), z) or 0) + .16, z)))


def mist(s):
    """The foot of the waterfall, where it turns to a soft drift. It stays in place while the whale rises and sinks a little."""
    rng, spots = random.Random(6), []
    z = FALL - .05
    foot = add(PLACE, rotate((stream(z), (back_height(stream(z), z) or 0) + .16, z), TURN))
    for i in range(60):
        t = .44 + .62 * (i / 59)
        r = lerp(.13, .70, (i / 59) ** 1.1) * rng.uniform(.6, 1.25)
        wide = lerp(.30, 1.0, i / 59)
        spots.append((add(foot, add(fall_path(0, t, 0), (rng.gauss(-.1, .55) * wide, rng.uniform(-.2, .2), rng.gauss(0, .45) * wide))), r))
    low, high = ([f(p[k] + side * (r + .55) for p, r in spots) for k in range(3)] for f, side in ((min, -1), (max, 1)))
    s.mesh("Waterfall Mist Shape", cube_puffs(spots), "Cloud")
    s.modifier("Waterfall Mist Shape", "subdivide", levels=2, viewportLevels=2)
    s.modifier("Waterfall Mist Shape", "displace", strength=.16, noiseScale=2.2, octaves=4, seed=3)
    smoke(s, "Waterfall Mist", ["Waterfall Mist Shape"], mul(add(low, high), .5), list(sub(high, low)), 1, 72, density=1.7)


def visitors(s):
    s.drifting = [("Balloon", (-10.5, 8.0, 4), .35, 1.0)]
    for name, color, em in (("Coral Silk", (.86, .24, .15), (.07, .016, .008)), ("Cream Silk", (.93, .83, .66), (.07, .055, .036)), ("Gold Silk", (.92, .56, .14), (.07, .038, .008))):
        s.material(name, color, .55, emissive=list(em), doubleSided=True)
    s.material("Wicker", (.36, .20, .09), .85)
    s.material("Balloon Flame", (1, .7, .3), .5, emissive=[14, 6.5, 1.8])
    s.material("Feathers", (.94, .93, .92), .6, emissive=[.05, .042, .035], doubleSided=True)
    s.material("Gray Feathers", (.20, .23, .27), .6, doubleSided=True)
    s.mesh("Balloon", balloon(), ["Coral Silk", "Cream Silk", "Gold Silk", "Wicker", "Rope", "Balloon Flame", "Timber"], (-10.5, 8.0, 4), (0, 10, 3), 1.05)
    for i, (x, y, z, turn, bank, k, kind) in enumerate(((13.5, 10.5, 6, -14, 10, .42, 0), (14.9, 11.4, 5, -10, -6, .36, 1), (12.3, 11.7, 4, -20, 4, .34, 0), (16.2, 10.6, 3, -8, 8, .32, 1), (11.0, 10.4, 7, -16, -8, .30, 0),
                                                       (9.5, -4.6, 8, -18, 14, .46, 1), (11.2, -5.4, 9, -12, -4, .40, 0))):
        base = ("Bird 1", "Bird 2")[kind]
        name = f"Bird {i + 1}"
        if i < 2: s.mesh(name, bird((.40, -.12)[i]), ["Feathers", "Gray Feathers"], (x, y, z), (bank, turn, 6), k)
        else: s.instance(base, name, (x, y, z), (bank, turn, 6), k)
        s.drifting.append((name, (x, y, z), .55, i * 1.1))


LOOP = 192                                   # eight seconds for one stroke of the tail


def swimming(s, saved):
    s.tool("clip_create", name="Gliding", startFrame=0, endFrame=LOOP - 1, fps=24, terminalKeyFrame=LOOP)
    whale_ = next(o for o in saved["objects"] if o["name"] == "Whale")
    keys = {k["name"]: k["id"] for k in (whale_["shapeKeys"]["keys"] if isinstance(whale_["shapeKeys"], dict) else whale_["shapeKeys"])}
    def move(name, channel, value, step=16):
        for f in range(0, LOOP + 1, step):
            s.tool("keyframe_insert", object=name, channel=channel, frame=f, value=[round(v, 4) for v in value(tau * f / LOOP)], interpolation="linear" if channel == "rotation" else "cubicHermite", clip="Gliding")
    for name, value in (("Tail Up", lambda a: cos(a + 2.5)), ("Tail Follows", lambda a: sin(a + 2.5)), ("Fins Up", lambda a: .55 * sin(a - .9))):
        for f in range(0, LOOP + 1, 16):
            s.tool("animation_edit", operation="insert", object="Whale", channel="shapeWeight", element=keys[name], frame=f, newValue=round(value(tau * f / LOOP), 4), interpolation="cubicHermite", clip="Gliding")
    move(FLIGHT, "translation", lambda a: add(PLACE, (0, .38 * sin(a + .6), 0)))
    move(FLIGHT, "rotation", lambda a: add(TURN, (.9 * sin(a + 2), 0, 1.1 * sin(a - .6))), 4)
    for name, at, size, late in s.drifting:
        move(name, "translation", lambda a: add(at, (size * .8 * sin(a + late), size * .5 * sin(2 * a + late), 0)), 24)


def build(s):
    folder = Path(s._temp)
    s.material("Cloud", (.95, .95, .97), .9)
    whale_body(s, folder)
    saved = open_with_sky(s, folder, "SkyWhale")
    if CLOUDS:
        cloud_sea(s)
        towers(s)
        mist(s)
    village(s, folder)
    visitors(s)
    d = toward(96, 14)
    s.tool("object_add_light", kind="directional", name="Morning Sun", position=list(mul(d, 60)), target=[0, 0, 0], intensity=7.5, color=[1, .50, .18], castsShadows=True)
    s.tool("environment_set", ambientIntensity=.72, exposureStops=-.4, hdriVisibleInBackground=True)
    s.tool("configure_post_process", ssaoEnabled=True, ssaoIntensity=.8, ssaoRadius=.6, bloomEnabled=True, bloomIntensity=.35, bloomThreshold=1.1, fxaaEnabled=True, vignetteIntensity=.12, toneMapper="aces")
    s.tool("object_add_camera", name="Whale Camera", position=list(CAMERA), target=list(AIM), focalLengthMM=LENS, setActive=True)
    swimming(s, saved)
    s.camera = "Whale Camera"
    s.usdz_animation = False
    s.spp, s.bounces, s.denoise = 256, 12, True
