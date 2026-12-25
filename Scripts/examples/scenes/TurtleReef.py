"""A green sea turtle glides over a coral reef under a rippled, sunlit surface. Everything is made in parts_turtlereef.py."""
from scenes import parts_turtlereef
from scenes.parts_turtlereef import *

TURTLE = (-.12, 1.42, .78)
FRAMES = 192                    # eight seconds at 24 frames a second


# ---- The sea floor -------------------------------------------------------
HILLS = [(4.3, -4.0, 2.0, 2.4, 1.50), (-4.7, -3.8, 1.8, 2.2, 1.15), (1.62, .60, .85, .80, .46), (-1.75, .70, .75, .80, .42), (1.3, -7.0, 2.6, 1.5, 1.15), (-3.6, -8.4, 2.2, 1.6, 1.7),
         (1.9, -1.7, 1.1, 1.1, .46), (-2.2, -1.5, 1.1, 1.2, .46), (-6, 2, 2, 3, .9), (6, 2, 2, 3, .9), (0, 6.5, 5, 2, .9), (-.5, -4.2, 1.4, .8, .34), (.55, -.55, .5, .4, .10)]
def reefness(x, z):
    h = sum(size * exp(-((x - a) / w) ** 2 - ((z - b) / d) ** 2) for a, b, w, d, size in HILLS)
    return h, smoothstep(.09, .24, h + .06 * noise(x * 1.7, z * 1.7, 0, 61))


def ground(x, z):
    h, reef = reefness(x, z)
    waves = .012 * sin((z * .9 + x * .35 + .30 * noise(x * .9, z * .9, 0, 62)) * 34) * (1 - reef)
    rough = .24 * h * fbm(x * 1.4, z * 1.4, 0, 4, 63) + .13 * reef * fbm(x * 3.1, z * 3.1, 0, 4, 64) + .03 * reef * noise(x * 11, z * 11, 0, 65)
    return h * (.86 + .14 * reef) + waves + rough + .05 * noise(x * .6, z * .6, 0, 66)


def sea_floor():
    m = Shape(); rows, tones = [], []
    around, along = 54, 31
    turns = [(i / around + .5) % 1 for i in range(around)]
    def way(i):
        t = 2 * i / around - 1                         # closer together in front of the camera
        return pi * (.42 * t + .58 * t ** 3)
    for j in range(along + 1):
        r = .35 * (13.4 / .35) ** (j / along); row, tone = [], []
        for i in range(around):
            a = way(i); x, z = EYEPOINT[0] + r * sin(a), EYEPOINT[2] - r * cos(a)
            _, reef = reefness(x, z)
            row.append((x, ground(x, z), z))
            sand = mul((.44, .365, .25), .92 + .16 * noise(x * 3, z * 3, 0, 67) + .10 * noise(x * 30, z * 30, 0, 68))
            tone.append(mix(sand, mul(crust(x, 0, z), 1.0), reef))
        rows.append(row); tones.append(tone)
    m.grid(rows, tones, None, 0, True)
    return m


# ---- Colors and pictures -------------------------------------------------
def texture(s, material, channel, image):
    s.tool("build_steps", label=f"{image} on {material}", steps=[{"op": "material.texture", "materialID": material, "channel": channel, "imageID": image}])


def pictures(s):
    source = inspect.getsource(parts_turtlereef)
    a, b, c = source.index("# ---- Pictures ---"), source.index("# ---- Corals ---"), source.index("# ---- Water, light and dust")
    def folder(*parts):
        path = Path(tempfile.gettempdir()) / ("macpoly-turtlereef-" + hashlib.sha1("".join(parts).encode()).hexdigest()[:12]); path.mkdir(exist_ok=True); return path
    head = f"{SUN}{TILE} 2"; light = source[a:source.index("# ---- Turtle: pose")]
    net = folder(head, light); sunlight(net)
    shell = source[source.index("# ---- Turtle: pose"):source.index("# ---- Turtle: skin")]
    skin = source[source.index("# ---- Turtle: skin"):b]
    jobs = [("Sunlight Pattern", net, lambda p: paint(p, 896, 896, reef_light, quality=70)), ("Reef Relief", net, lambda p: paint(p, 640, 640, bumps(reef_relief, TILE, TILE), plain=True, quality=62))]
    here = folder(head, light, shell)
    jobs += [("Shell Colors", here, lambda p: paint(p, 1152, 1152, shell_color, quality=74)),
             ("Shell Relief", here, lambda p: paint(p, 1024, 1024, bumps(lambda u, v: shell_height((u - .5) / .495, (v - .5) / .495), 1.0, .80), plain=True, quality=76))]
    here = folder(head, light, shell, skin)
    skins = {}
    def get(kind): return skins.get(kind) or skins.setdefault(kind, head_skin() if kind == "head" else flipper_skin(kind))
    def height_picture(kind, across, down): return lambda p: paint(p, 768, 768, bumps(skin_height(get(kind)), across, down), plain=True, quality=76)
    jobs += [("Flipper Colors", here, lambda p: paint(p, 896, 1152, skin_color(get("front")), quality=80)), ("Flipper Relief", here, height_picture("front", .34, .80)),
             ("Hind Flipper Colors", here, lambda p: paint(p, 640, 768, skin_color(get("hind")))),
             ("Head Colors", here, lambda p: paint(p, 1152, 896, head_color(get("head")), quality=78)), ("Head Relief", here, height_picture("head", .42, .42))]
    folds = source[source.index("def brain_ridge"):source.index("def brain(")]
    here = folder(head, light, folds)
    jobs += [("Brain Coral Colors", here, lambda p: paint(p, 1024, 320, brain_color, quality=80)), ("Brain Coral Relief", here, lambda p: paint(p, 1024, 320, bumps(brain_height, 1.9, .64), plain=True, quality=80))]
    here = folder(head, light[:light.index("# ---- Sunlight")], source[c:])
    jobs += [(name, here, lambda p, name=name: paint(p, PANES[name][4], PANES[name][5], pane_color(name), quality=86)) for name in PANES]
    jobs += [("Sunbeam", here, lambda p: paint(p, 256, 384, beam_alpha, 4)), ("Surface Opening", here, lambda p: paint(p, 512, 128, opening, 4))]
    for name, where, make in jobs:
        path = where / (name.replace(" ", "") + (".png" if name in ("Sunbeam", "Surface Opening") else ".jpg"))
        if not path.exists(): make(path)
        s.tool("image_add", name=name, path=str(path))


def materials(s):
    white = (1, 1, 1)
    s.material("Turtle Shell", white, .34, clearcoat=.45, clearcoatRoughness=.22)
    s.material("Turtle Belly", white, .60, subsurface=.15, subsurfaceColor=[1, .7, .4])
    for name in ("Flipper Skin", "Hind Flipper Skin", "Head Skin"): s.material(name, white, .46, clearcoat=.20, clearcoatRoughness=.35)
    s.material("Turtle Eye", white, .05, clearcoat=1.0, clearcoatRoughness=.02)
    for material, image in (("Turtle Shell", "Shell"), ("Flipper Skin", "Flipper"), ("Hind Flipper Skin", "Hind Flipper"), ("Head Skin", "Head")):
        texture(s, material, "baseColor", image + " Colors")
        if image != "Hind Flipper": texture(s, material, "normal", image + " Relief")
    # The light pattern is half as bright as the light, so colors that carry it are doubled.
    for name, tint, more in (("Sea Floor", (2, 2, 2), {}), ("Reef Rock", (2, 2, 2), {}),
                             ("Pink Coral", (2.0, .40, .62), {}), ("Orange Coral", (2.0, .66, .16), {}), ("Violet Coral", (.80, .42, 1.75), {}), ("Golden Coral", (1.9, 1.15, .30), {}),
                             ("Coral", (2, 2, 2), {}), ("Sea Fan", (2, 2, 2), {}), ("Crimson Fan", (2.0, .6, .25), {}), ("Clam Shell", (2, 2, 2), {})):
        s.material(name, mul(tint, .5), .78, subsurface=0 if name in ("Sea Floor", "Reef Rock", "Coral", "Golden Coral") else .22, subsurfaceColor=[min(1, .3 + .35 * c) for c in tint], doubleSided=name in ("Coral", "Golden Coral"))
        texture(s, name, "baseColor", "Sunlight Pattern")
        texture(s, name, "normal", "Reef Relief"); s.tint[name] = (2, 2, 2)
    for name, tint in (("Brain Coral", white), ("Green Brain Coral", (.35, .95, .40))):
        s.material(name, tint, .62, subsurface=.1, subsurfaceColor=[.8, .8, .3]); texture(s, name, "baseColor", "Brain Coral Colors"); texture(s, name, "normal", "Brain Coral Relief"); s.tint[name] = white
    s.material("Clam Mantle", white, .62, doubleSided=True)
    s.material("Fish Scales", white, .32, metallic=0, clearcoat=.3) if False else s.material("Fish Scales", white, .32, .15, clearcoat=.3)
    for name in PANES:
        s.material(name, (0, 0, 0), 1.0, emissive=[GLOW] * 3); texture(s, name, "emissive", name)
    texture(s, "Sunlit Surface", "baseColor", "Surface Opening")
    s.material("Sunbeam", (0, 0, 0), 1.0, emissive=[.55, 1.05, 1.0]); texture(s, "Sunbeam", "baseColor", "Sunbeam")
    s.material("Drifting Dust", (.5, .6, .6), .9, emissive=[.35, .55, .55])
    s.material("Air", (.97, 1, 1), .02, transmission=1.0, ior=1.33)
    s.tool("build_steps", label="Soft edges", steps=[{"op": "material.set", "materialID": m, "settings": {"alphaMode": "blend"}} for m in ("Sunbeam", "Sunlit Surface")]
           + [{"op": "material.set", "materialID": "Sunlit Surface", "settings": {"baseColor": [0, 0, 0, CLEAR], "emissive": [GLOW / CLEAR] * 3}}])


# ---- Building ------------------------------------------------------------
def turtle(s):
    """The turtle stands at its place in the water, so its bones and its shapes share one space."""
    s.tool("object_add_empty", name="Green Turtle")
    def part(name, m, material, smooth=1):
        m.points = [add(p, TURTLE) for p in m.points]
        put(s, name, m, material, smooth=smooth)
        s.tool("object_reparent", object=name, parent="Green Turtle", preserveWorld=False)
    part("Shell", shell_mesh(), "Turtle Shell", 2); part("Belly", belly_mesh(), "Turtle Belly")
    head = head_skin(False); head.rows = [[head_place(p) for p in row] for row in head.rows]
    part("Head", head.mesh(Shape()), "Head Skin"); part("Eyes", eyes(), "Turtle Eye")
    for side, label in SIDES:
        part(f"{label} Front Flipper", flipper_skin("front", side, False).mesh(Shape()), "Flipper Skin", 2)
        part(f"{label} Hind Flipper", flipper_skin("hind", side, False).mesh(Shape()), "Hind Flipper Skin", 1)


def blade_spot(plan, k, side):
    """The middle of a flipper at a place along its spine, in the pose of the picture and as if on the right side."""
    rows = blade(**plan, side=side, steps=60, around=8)
    want = spline(plan["spine"], k)
    n = len(plan["spine"]) - 1; j = round(60 * (1 - (1 - k / n) ** (1 / 1.25)))
    p = tuple(sum(q[i] for q in rows[j]) / 8 for i in range(3)); return (p[0], p[1], p[2] * side)


SIDES = ((1, "Right"), (-1, "Left"))
def swim(s):
    """Slow strokes of the front flippers: the shoulder leads, the tip follows a little later. The stroke lifts the body
    and its nose, in the glide it sinks again, and the head eases against that a little later. Frame 0 is the resting pose."""
    def spot(p, side=1): return add(TURTLE, pose((p[0], p[1], p[2] * side)))
    bones = [("Body", None, spot((0, 0, 0))), ("Neck", "Body", spot((.44, -.03, 0))), ("Head", "Neck", spot(head_place((-.09, -.01, 0)))), ("Snout", "Head", spot(head_place((.12, -.01, 0))))]
    for side, label in SIDES:
        for part, plan, places in (("Front", FRONT, (0, 2, 3.6, 6)), ("Hind", HIND, (0, 2, 4))):
            above = "Body"
            for name, k in zip(("Shoulder", "Arm", "Hand", "Tip") if part == "Front" else ("Hip", "Foot", "Toes"), places):
                name = f"{label} {name}"; bones.append((name, above, spot(blade_spot(plan, k, side), side))); above = name
    at = {name: p for name, _, p in bones}
    s.tool("rig_create_skeleton", name="Turtle Bones", joints=[{"name": n, "translation": list(sub(p, at[up]) if up else p), "boneLength": .12, **({"parentName": up} if up else {})} for n, up, p in bones])
    for name in ["Head"] + [f"{label} {part} Flipper" for _, label in SIDES for part in ("Front", "Hind")]: s.tool("rig_shape_weights", object=name, skeleton="Turtle Bones")
    forward, up = pose((1, 0, 0)), pose((0, 1, 0))
    keys = []
    for f in range(0, FRAMES, 4):
        a = tau * f / 96; b = tau * f / FRAMES              # the flippers press down fastest at a = 0, two strokes in the clip
        def late(x, delay): return sin(x - delay) + sin(delay)
        moves = [{"bone": "Body", "offset": [.020 * sin(b), .046 * late(a, .6) - .006 * sin(b), .015 * sin(b)]}, {"bone": "Body", "axis": list(forward), "degrees": 3.2 * sin(b)},
                 {"bone": "Body", "axis": list(pose((0, 0, 1))), "degrees": 2.5 * late(a, -.52)}, {"bone": "Neck", "axis": list(up), "degrees": 3.0 * sin(b)}, {"bone": "Head", "axis": list(pose((0, 0, 1))), "degrees": -1.3 * late(a, .08)}]
        for side, label in SIDES:
            span = unit(sub(at[f"{label} Tip"], at[f"{label} Shoulder"]))
            moves += [{"bone": f"{label} Shoulder", "axis": list(forward), "degrees": side * 15 * sin(a)}, {"bone": f"{label} Shoulder", "axis": list(up), "degrees": -side * 7 * late(a, .8)},
                      {"bone": f"{label} Shoulder", "axis": list(span), "degrees": side * 8 * sin(a)},
                      {"bone": f"{label} Arm", "axis": list(forward), "degrees": side * 9 * late(a, .7)}, {"bone": f"{label} Hand", "axis": list(forward), "degrees": side * 11 * late(a, 1.2)},
                      {"bone": f"{label} Hip", "axis": list(forward), "degrees": side * 5 * late(a, 1.8)}, {"bone": f"{label} Foot", "axis": list(up), "degrees": side * 4 * sin(b)}]
        keys.append({"frame": f, "moves": [m for m in moves if "degrees" not in m or abs(m["degrees"]) > 1e-6]})
    s.tool("clip_create", name="Swim", startFrame=0, endFrame=FRAMES - 1, fps=24, terminalKeyFrame=FRAMES)
    s.tool("rig_animate", skeleton="Turtle Bones", clip="Swim", keys=keys, loopFrame=FRAMES, smooth=True)
    for name, bone in (("Shell", "Body"), ("Belly", "Body"), ("Eyes", "Head")): s.tool("object_attach_to_bone", action="attach", object=name, bone=bone, character="Turtle Bones", place="keep")
    # Fish hold their place in the current with small, slow moves.
    for name, way, turns in (("Blue School", (.16, .05, .10), 1), ("Pink School", (.07, .06, .04), 2), ("Yellow Tangs", (.10, .02, .05), 1), ("Clownfish Pair", (.030, .018, .016), 3), ("Drifting Dust", (.10, .06, .05), 1)):
        for f in range(0, FRAMES + 1, 12):
            a = tau * f / FRAMES * turns
            s.tool("keyframe_insert", clip="Swim", object=name, channel="translation", frame=f, value=[way[0] * sin(a), way[1] * sin(2 * a), way[2] * (1 - cos(a))], interpolation="cubicHermite")


def tinted(s, m, material):
    t = s.tint[material]
    m.colors = [tuple(a * b for a, b in zip(c, t)) for c in m.colors]
    return m


def reef(s):
    rng = random.Random(17)
    put(s, "Sea Floor", tinted(s, sea_floor(), "Sea Floor"), "Sea Floor", smooth=2)
    kinds = {
        "Reef Rock": (lambda k: boulder(k + 3), "Reef Rock", 1, .5, 2), "Brain Coral": (lambda k: brain(2), "Brain Coral", 1, .34, 2), "Green Brain Coral": ("Brain Coral", "Green Brain Coral", 1, .34, 2),
        "Pink Cauliflower Coral": (lambda k: cauliflower(1), "Pink Coral", 1, .24, 1), "Golden Cauliflower Coral": ("Pink Cauliflower Coral", "Golden Coral", 1, .24, 1),
        "Orange Staghorn Coral": (lambda k: staghorn(4), "Orange Coral", 1, .32, 1), "Violet Staghorn Coral": ("Orange Staghorn Coral", "Violet Coral", 1, .32, 1), "Table Coral": (lambda k: table(2), "Coral", 1, .62, 1),
        "Sea Fan": (lambda k: fan(2), "Sea Fan", 1, .25, 0), "Crimson Fan": ("Sea Fan", "Crimson Fan", 1, .25, 0), "Tube Sponge": (lambda k: sponge(1), "Coral", 1, .16, 1),
        "Lettuce Coral": (lambda k: lettuce(1), "Golden Coral", 1, .33, 1), "Soft Coral": (lambda k: soft(1), "Coral", 1, .16, 1), "Anemone": (lambda k: anemone(1), "Coral", 1, .2, 1),
        "Coral Undergrowth": (lambda k: carpet(1), "Coral", 1, .3, 1), "Coral Rubble": (lambda k: rubble(1), "Coral", 1, .3, 0)}
    count, made, placed = {}, {}, []
    s.tool("object_add_empty", name="Reef")
    def grow(kind, x, z, size=1.0, turn=None, tilt=0.0, sink=.02, y=None):
        shape, material, variants, wide, smooth = kinds[kind]
        n = count[kind] = count.get(kind, 0) + 1
        name = kind if n == 1 else f"{kind} {n}"
        at = (x, (ground(x, z) if y is None else y) - sink, z)
        rot = (rng.uniform(-tilt, tilt), rng.uniform(0, 360) if turn is None else turn, rng.uniform(-tilt, tilt))
        v = n % variants
        if (kind, v) not in made:
            if isinstance(shape, str):              # the same shape as another kind, in another color
                s.instance(made[shape, v], name, at, rot, size); s.tool("material_assign", object=name, material=material, slot=0)
            else: put(s, name, tinted(s, shape(v), material), material, at, rot, size, smooth)
            made[kind, v] = name
        else: s.instance(made[kind, v], name, at, rot, size)
        s.tool("object_reparent", object=name, parent="Reef", preserveWorld=False)
        placed.append((x, z, wide * size))
    def patch(kind, x, z, spread, n, big, small, tilt=10):
        """One kind of coral spreads from a middle: the largest in the middle, young ones around it."""
        for i in range(n):
            for _ in range(60):
                r, a = spread * sqrt(rng.random()) * (i > 0), rng.uniform(0, tau)
                px, pz = x + r * cos(a), z + r * sin(a) * .8
                size = lerp(big, small, r / spread) * rng.uniform(.8, 1.2)
                if all(hypot(px - q[0], pz - q[1]) > (kinds[kind][3] * size + q[2]) * .72 for q in placed):
                    grow(kind, px, pz, size, None, tilt); break
    # Close to the camera, right corner.
    grow("Reef Rock", 1.95, .55, .50, sink=.20); grow("Orange Staghorn Coral", 1.28, .66, 1.05); grow("Brain Coral", .78, .02, .85, sink=.05)
    grow("Sea Fan", 1.62, .02, 1.30, 14); grow("Pink Cauliflower Coral", .86, .86, .74, sink=-.03); grow("Tube Sponge", 1.18, -.12, .90); grow("Soft Coral", 1.52, 1.02, .8)
    # Left corner.
    grow("Reef Rock", -2.0, .55, .48, sink=.18); grow("Violet Staghorn Coral", -1.36, .80, .95); grow("Table Coral", -1.62, -.20, .78, 40, sink=-.05); grow("Soft Coral", -.82, .90, .95, sink=-.02)
    grow("Anemone", -.86, .10, 1.05, 0); grow("Lettuce Coral", -.55, -.55, .75)
    patch("Pink Cauliflower Coral", -1.2, -1.1, .9, 7, 1.1, .5); patch("Golden Cauliflower Coral", 1.5, -1.1, .9, 6, 1.1, .5); patch("Green Brain Coral", .95, -1.75, .7, 3, 1.0, .5)
    patch("Lettuce Coral", -2.3, -1.4, .8, 4, 1.3, .8); patch("Violet Staghorn Coral", 2.2, -2.0, .9, 5, 1.35, .8); patch("Orange Staghorn Coral", -2.7, -2.6, 1.0, 5, 1.35, .8)
    patch("Table Coral", 3.3, -3.0, 1.3, 3, 1.3, .8, 6); patch("Crimson Fan", 2.9, -2.1, .8, 3, 1.4, 1.0, 5); patch("Sea Fan", -3.3, -2.0, .8, 3, 1.5, 1.0, 5)
    patch("Tube Sponge", -1.7, -2.6, .7, 3, 1.4, .9); patch("Brain Coral", -.9, -2.5, .8, 3, 1.1, .5); patch("Soft Coral", 2.6, -1.2, .7, 4, 1.4, .9); patch("Pink Cauliflower Coral", 2.4, -3.3, 1.0, 5, 1.4, .8)
    # The middle of the reef and its far edge, larger and simpler.
    patch("Lettuce Coral", .6, -3.6, .9, 4, 1.3, .8); patch("Violet Staghorn Coral", -.5, -4.3, .9, 4, 1.5, 1.0); patch("Pink Cauliflower Coral", .2, -4.9, 1.0, 4, 1.5, .9)
    patch("Golden Cauliflower Coral", -3.9, -3.4, 1.1, 5, 1.5, .8); patch("Table Coral", -4.6, -4.3, 1.2, 3, 1.6, 1.1, 6); patch("Violet Staghorn Coral", 4.4, -4.9, 1.2, 4, 1.7, 1.1); patch("Orange Staghorn Coral", 4.8, -3.0, 1.1, 4, 1.6, 1.0)
    patch("Reef Rock", 1.6, -6.7, 1.7, 4, .8, .4); patch("Lettuce Coral", 1.4, -6.4, 1.3, 4, 2.0, 1.2); patch("Sea Fan", .4, -6.2, 1.2, 3, 1.8, 1.2); patch("Table Coral", 2.6, -6.9, 1.2, 3, 1.8, 1.2, 6)
    patch("Golden Cauliflower Coral", -3.4, -7.7, 1.3, 5, 2.3, 1.4, 6); patch("Orange Staghorn Coral", -2.8, -6.9, 1.4, 5, 2.0, 1.3)
    patch("Lettuce Coral", 5.6, 1.0, 1.6, 2, 1.6, 1.0); patch("Table Coral", -5.6, 1.2, 1.6, 2, 1.5, 1.0); patch("Golden Cauliflower Coral", 0, 6.0, 3.0, 4, 1.7, 1.0)
    # Undergrowth fills the rock between them and follows its slope; rubble lies on the sand.
    def lie(x, z, turn, e=.12):
        n = unit((ground(x - e, z) - ground(x + e, z), 2 * e, ground(x, z - e) - ground(x, z + e)))
        best = (9, 0, 0)
        for step in (12, 3, 1):
            _, a0, b0 = best
            best = min((length(sub(rotate((0, 1, 0), (a0 + i * step, turn, b0 + j * step)), n)), a0 + i * step, b0 + j * step) for i in range(-4, 5) for j in range(-4, 5))
        return (best[1], turn, best[2])
    spots = []
    for kind, many, on in (("Coral Undergrowth", 40, True), ("Coral Rubble", 9, False)):
        for _ in range(6000):
            if many == 0: break
            d = 1.5 + 6.0 * rng.random() ** 1.5; a = rng.uniform(-.72, .72); x, z = EYEPOINT[0] + d * sin(a), EYEPOINT[2] - d * cos(a)
            on_reef = reefness(x, z)[1]
            if (on_reef < .75 if on else on_reef > .12) or any(hypot(x - p, z - q) < .42 + .05 * d for p, q in spots): continue
            spots.append((x, z)); many -= 1; size = (.8 + .10 * d) * rng.uniform(.85, 1.2)
            n = count[kind] = count.get(kind, 0) + 1; name = kind if n == 1 else f"{kind} {n}"; rot = lie(x, z, rng.uniform(0, 360)); at = (x, ground(x, z), z)
            if n == 1: put(s, name, tinted(s, kinds[kind][0](1), "Coral"), "Coral", at, rot, size, kinds[kind][4])
            else: s.instance(kind, name, at, rot, size)
            s.tool("object_reparent", object=name, parent="Reef", preserveWorld=False)
    # The clam sits in the sand by the edge of the reef.
    cx, cz = .14, -.42
    m = clam(); t = s.tint["Clam Shell"]
    shell = {i for f, k in zip(m.faces, m.slots) if k == 0 for i in f}
    m.colors = [tuple(a * b for a, b in zip(c, t)) if i in shell else c for i, c in enumerate(m.colors)]
    put(s, "Giant Clam", m, ["Clam Shell", "Clam Mantle"], (cx, ground(cx, cz) - .07, cz), (30, 14, 4), .92, 1)
    s.tool("object_reparent", object="Giant Clam", parent="Reef", preserveWorld=False)
    s.anemone = (-.86, ground(-.86, .10) + .30, .10)


SLIM = ((0, .018, .018), (.1, .085, .075), (.3, .150, .140), (.5, .150, .150), (.75, .085, .085), (1, .034, .034))
TALL = ((0, .03, .03), (.1, .14, .12), (.3, .27, .25), (.55, .29, .28), (.8, .15, .15), (1, .045, .045))
def blue_fish(t, h, part):
    if part: return (.05, .24, .55)
    c = mix((.55, .75, .72), (.02, .20, .58), smoothstep(-.5, .35, h))
    return mix(c, (.95, .75, .10), .8 * bell(h - .45, .16) * smoothstep(.1, .3, t))
def pink_fish(t, h, part):
    if part: return (.95, .30, .22) if part != 2 else (.85, .22, .45)
    return mix((1.0, .62, .42), (.98, .26, .10), smoothstep(-.6, .5, h))
def tang(t, h, part):
    if part == 1: return (1.0, .62, .06)
    if part: return (.95, .46, .02)
    return mix((1.0, .52, .02), (1, .90, .6), .8 * bell(t - .22, .035) + .5 * smoothstep(-.7, -1, h))
def clownfish(t, h, part):
    edge = max(bell(t - .30 - .05 * (1 - h * h), .055), bell(t - .60 - .06 * (1 - h * h), .06), bell(t - .93, .04)) if not part else 0
    c = (1.0, .27, .02) if not part or t < 0 else (1.0, .30, .02)
    if part == 1: return mix((1.0, .30, .02), (.02, .01, .01), smoothstep(1.12, 1.2, t))
    return mix(c, (.95, .95, .92), smoothstep(.45, .6, edge)) if not .28 < edge < .45 else (.03, .015, .01)


def facing(d, roll=0):
    """Degrees that turn +X into direction d."""
    d = unit(d); return (roll, atan2(-d[2], d[0]) * 180 / pi, asin(d[1]) * 180 / pi)


def schools(s):
    rng = random.Random(8)
    kinds = {"Blue Fish": fish(SLIM, blue_fish, .15, .34, .26, .7, .10), "Pink Fish": fish(SLIM, pink_fish, .085, .42, .30, .65, .15),
             "Yellow Tang": fish(TALL, tang, .20, .24, .20, .15, .16), "Clownfish": fish(TALL[:1] + ((.1, .10, .10), (.3, .19, .18), (.55, .20, .20), (.8, .12, .12), (1, .05, .05)), clownfish, .085, .5, .20, .05, .11)}
    made, count = {}, {}
    def swim(kind, group, p, d, size, roll=0):
        n = count[kind] = count.get(kind, 0) + 1
        name = kind if n == 1 else f"{kind} {n}"
        if n == 1: put(s, name, kinds[kind], "Fish Scales", p, facing(d, roll), size, int(kind in ("Yellow Tang", "Clownfish")))
        else: s.instance(kind, name, p, facing(d, roll), size)
        s.tool("object_reparent", object=name, parent=group, preserveWorld=False)
    for g in ("Blue School", "Pink School", "Yellow Tangs", "Clownfish Pair"): s.tool("object_add_empty", name=g)
    # The blue school turns together along one arc.
    path = curve([(-6.4, 2.0, -7.6), (-4.6, 2.55, -6.4), (-2.9, 2.75, -5.0), (-1.75, 2.45, -3.9), (-1.9, 2.05, -2.9)], 100)
    spots = []
    for k in range(104):
        for _ in range(80):
            t = rng.random() ** .85
            i = int(t * 99); mid = path[i]; way = unit(sub(path[i + 1], path[i]))
            wide = .75 * sin(pi * clamp(t * .92 + .05)) ** .7 + .08
            o = (rng.gauss(0, .5), rng.gauss(0, .30), rng.gauss(0, .5))
            p = add(mid, mul(o, wide))
            if p[1] > ground(p[0], p[2]) + .25 and all(length(sub(p, q)) > .17 for q in spots): spots.append(p); break
        else: continue
        swim("Blue Fish", "Blue School", p, add(way, (rng.gauss(0, .07), rng.gauss(0, .06), rng.gauss(0, .07))), rng.uniform(.8, 1.2), rng.uniform(-10, 10))
    for k in range(64):
        a = k * 2.4; r = .75 * sqrt(rng.random())
        x, z = 2.55 + r * cos(a) * 1.35, -2.1 + r * sin(a)
        swim("Pink Fish", "Pink School", (x, ground(x, z) + .50 + rng.random() ** 1.6 * .75, z), (-.8 + rng.gauss(0, .3), rng.gauss(.1, .2), .5 + rng.gauss(0, .3)), rng.uniform(.75, 1.25))
    for p, d, size in (((1.12, .84, .35), (-1, .05, .30), .85), ((1.36, .98, -.05), (-1, .12, .1), .85), ((-1.95, 1.05, -.9), (1, -.08, .35), 1.05), ((-2.3, 1.2, -1.4), (1, 0, .2), .95), ((.55, .62, -2.0), (-1, -.1, .3), .9)): swim("Yellow Tang", "Yellow Tangs", p, d, size)
    x, y, z = s.anemone
    swim("Clownfish", "Clownfish Pair", (x + .03, y + .17, z + .10), (.9, .10, .45), 1.1); swim("Clownfish", "Clownfish Pair", (x - .13, y + .10, z + .12), (-.6, .25, .7), .8)


def water(s):
    for name in PANES: put(s, name, pane_mesh(name), name)
    put(s, "Sunbeams", beams([(1.9, 2.9, -3.2, 1.7, 7, .20), (.2, 2.9, -4.6, 2.2, 8, .26), (-1.9, 2.8, -5.6, 2.0, 8, .24), (3.9, 3.0, -6.2, 2.8, 9, .28), (-.5, 2.6, -1.5, .9, 6, .11), (-4.2, 3.0, -6.8, 2.2, 9, .20), (.9, 2.8, -1.1, .7, 6, .10)]), "Sunbeam")
    put(s, "Drifting Dust", motes(4, 140, ((-3, 3.4), (.4, 3.2), (-4, 2.2)), .0042), "Drifting Dust")
    s.tool("object_add_empty", name="Bubbles")
    rng = random.Random(2)
    for i in range(16):
        t = i / 15
        p = (.70 + .08 * sin(t * 9) + rng.uniform(-.05, .05) - .10 * t, 1.75 + 1.0 * t ** 1.2, .95 - .3 * t + rng.uniform(-.04, .04))
        name = "Bubble" if i == 0 else f"Bubble {i + 1}"
        size = rng.uniform(.006, .017) * (1 + .5 * t)
        if i == 0: put(s, name, bubble(), "Air", p, (0, 0, 0), size, 1)
        else: s.instance("Bubble", name, p, (rng.uniform(-20, 20), 0, rng.uniform(-20, 20)), size)
        s.tool("object_reparent", object=name, parent="Bubbles", preserveWorld=False)


def build(s):
    s.tint = {}
    s.tool("scene_new", template="empty", name="Turtle Reef")
    pictures(s); materials(s)
    water(s); reef(s); schools(s); turtle(s); swim(s)

    s.tool("environment_set", preset="tropicalLagoon", backgroundColor=[.10, .55, .62], exposureStops=0, ambientIntensity=.40, hdriRotationDegrees=0, hdriVisibleInBackground=False)
    s.tool("object_add_light", name="Sun", kind="directional", position=list(mul(SUN, 12)), target=[0, 0, 0], color=[1, .97, .84], intensity=3.5, castsShadows=True)
    s.tool("object_add_light", name="Camera Strobe", kind="area", position=[-1.3, 1.9, 3.4], target=[.1, 1.2, -.4], color=[1, .92, .82], intensity=6, width=1.4, height=1.0, castsShadows=False)
    s.tool("configure_atmosphere", fogColor=list(FOG), fogDensity=HAZE, fogHeightFalloff=0, fogBaseHeight=0, fogStartDistance=.5, fogMaxOpacity=.88)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", colorLook="neutral", filmGrain=0, anamorphicGlare=0, chromaticAberration=0, vignetteIntensity=.18, bloomIntensity=.22, bloomThreshold=1.1,
           ssaoRadius=.12, ssaoIntensity=.8)
    s.tool("object_add_camera", name="Diver's Camera", position=list(EYEPOINT), target=[.0, 1.36, 0], focalLengthMM=24, setActive=True)
    s.camera, s.frame, s.spp, s.bounces, s.denoise = "Diver's Camera", 0, 256, 6, True
    s.usdz_animation = False
