"""Two sword fighters meet on a windswept ridge in front of a huge rising moon."""
from kit import *
from scenes.parts_moonlitduel import *
from pathlib import Path
import json, hashlib, uuid
from math import asin

CROSS = (.058, 1.553, -.080)  # where the blades meet
EYE, AIM = (-.15, .80, 8.7), (.0, 1.42, 0)

RED_TONES = dict(man=1.0, flare=1.05, off=.034, head="Crimson Fighter Head", cap="Crimson Combed Hair", cross=1,
    wisps=[(1.18, 1.690, .10, .5, .0014), (-1.18, 1.690, .10, .5, .0014), (1.36, 1.648, .08, .9, .0014), (-1.36, 1.648, .08, .9, .0014), (2.3, 1.600, .10, .6, .0014), (-2.3, 1.600, .10, .6, .0014), (.5, 1.755, .09, -.4, .0014)],
    robe="Crimson Robe", hakama="Charcoal Hakama and Sandals", coat="Crimson Coat", streamer="Crimson Sash and Headband", mane="Crimson Windblown Tail", tie="Red Cord",
    cloth=["Crimson Cloth", "Old Gold Brocade", "Bone Silk", "Black Sash", "Black Sash"], trousers=["Charcoal Weave", "Charcoal Weave", "Charcoal Weave", "Bone Silk", "Straw"], coats=["Amber Lining", "Crimson Coat Cloth", "Old Gold Brocade"], ribbons=["Red Silk", "Black Sash"],
    trail=1.0, sleeve=.200, wide=.050, stream=.20,
    tails=[(pi * .40, pi * .80, 1.35, .10, .30, .4), (pi * .80, pi * 1.20, 1.62, .34, .16, 1.9), (pi * 1.20, pi * 1.60, 1.42, .16, .26, 3.3)],
    seed=5, hair=((.012, .008, .008), (.085, .045, .030)), strands=19, tail=1.12, phase=2.9, rise=.13, blow=1.0)
BLUE_TONES = dict(man=.12, head="Indigo Fighter Head", cap="Indigo Combed Hair", cross=-1,
    wisps=[(1.12, 1.700, .070, 1.1, .0014), (-1.12, 1.700, .070, 1.1, .0014), (1.20, 1.675, .055, 1.0, .0014), (-1.20, 1.675, .055, 1.0, .0014), (1.36, 1.650, .045, .9, .0014), (-1.36, 1.650, .045, .9, .0014), (2.3, 1.600, .12, .6, .0014), (-2.3, 1.600, .12, .6, .0014), (-.35, 1.755, .12, -.2, .0014)],
    robe="Indigo Robe", hakama="Slate Hakama and Sandals", coat="Indigo Coat", streamer="Pale Scarf and Sash", mane="Indigo Windblown Tail", tie="Silver Cord",
    cloth=["Indigo Cloth", "Silver Brocade", "Bone Silk", "Teal Sash", "Teal Sash"], trousers=["Slate Weave", "Slate Weave", "Slate Weave", "Bone Silk", "Straw"], coats=["Teal Lining", "Indigo Coat Cloth", "Silver Brocade"], ribbons=["Pale Silk", "Teal Sash"],
    trail=.9, sleeve=.215, wide=.062, stream=.24,
    tails=[(pi * .40, pi * .98, 1.22, .10, .26, 2.1), (pi * 1.02, pi * 1.60, 1.30, .28, .24, .7)],
    seed=9, hair=((.010, .012, .018), (.050, .062, .085)), strands=19, tail=1.12, phase=.2, rise=-.06, blow=1.0)


def cloth(s, name, color, rough=.8, sheen=None, dull=False, **more):
    """`dull` cloth hardly mirrors: the moon stands behind the fighters and would bleach every flat fold."""
    s.material(name, color, rough, doubleSided=True, **more)
    settings = {**({"sheenColor": list(sheen), "sheenRoughness": .45} if sheen else {}), **({"ior": 1.03, "roughness": .92} if dull else {})}
    if settings: s.tool("build_steps", label=name, steps=[{"op": "material.set", "materialID": name, "settings": settings}])


def figures(temp):
    """The project with both dressed fighters, their clip and the painted sky, ready to open."""
    package, replies = marker_project(temp)
    moves, bones = bone_moves(package, "Moonlit Duel", 0, temp), replies[0]["bones"]
    scene = json.loads((package / "scene.json").read_text())
    figs = {}
    for who, w in WHO.items():
        o = objects(scene)[w["name"]]
        rig = json.loads((package / f"skeletons/{o['skinBinding']['skeletonID']}.json").read_text())
        rest = [tuple(m_inv(flat(j["inverseBindMatrix"]))[12:15]) for j in rig["joints"]]
        figs[who] = Figure(who, package, bones, moves[who], rest)
        figs[who].ident = o["id"]
    def loose(scene, files):
        for w in WHO.values(): objects(scene)[w["name"]].pop("skinBinding")
    patch(package, loose)

    s = Scene("Duel Figures")
    s.tool("scene_open", path=str(package))
    for who in WHO: s.tool("object_delete", object=f"Marker {who}")
    cloth(s, "Crimson Cloth", (.30, .010, .012), .72, (.55, .10, .06), dull=True)
    cloth(s, "Crimson Coat Cloth", (.36, .010, .012), .70, (.55, .10, .06), dull=True)
    cloth(s, "Amber Lining", (.42, .125, .022), .6, (.5, .3, .1), dull=True)
    cloth(s, "Old Gold Brocade", (.60, .34, .09), .42, metal=.55)
    cloth(s, "Bone Silk", (.70, .63, .50), .6)
    cloth(s, "Black Sash", (.018, .014, .015), .6, (.12, .09, .08), dull=True)
    cloth(s, "Charcoal Weave", (.050, .030, .026), .85, (.18, .12, .10))
    cloth(s, "Red Silk", (.62, .016, .014), .55, (.5, .1, .06), emissive=[.05, .002, .001])
    cloth(s, "Indigo Cloth", (.022, .042, .17), .72, (.10, .18, .42), dull=True)
    cloth(s, "Indigo Coat Cloth", (.020, .046, .20), .70, (.10, .20, .45), dull=True)
    cloth(s, "Teal Lining", (.030, .30, .30), .6, (.1, .35, .35), dull=True)
    cloth(s, "Silver Brocade", (.52, .56, .58), .36, metal=.6)
    cloth(s, "Teal Sash", (.012, .13, .14), .6, (.08, .22, .22), dull=True)
    cloth(s, "Slate Weave", (.042, .055, .085), .85, (.12, .15, .20))
    cloth(s, "Pale Silk", (.62, .70, .66), .55, (.2, .3, .3), emissive=[.05, .058, .046])
    cloth_pictures(s)
    dress(s, "Crimson Coat Cloth", "Falling Leaves Pattern"); dress(s, "Indigo Coat Cloth", "Silver Waves Pattern")
    for name in ("Crimson Cloth", "Indigo Cloth", "Charcoal Weave", "Slate Weave", "Bone Silk", "Black Sash", "Teal Sash", "Old Gold Brocade", "Silver Brocade"): dress(s, name, tone={"Crimson Cloth": "Woven Diamonds", "Indigo Cloth": "Woven Diamonds", "Charcoal Weave": "Woven Stripes", "Slate Weave": "Woven Stripes"}.get(name), relief="Creased Cloth" if name in ("Crimson Cloth", "Indigo Cloth") else "Fine Weave", deep=1.0 if name in ("Crimson Cloth", "Indigo Cloth") else .35)
    s.material("Straw", (.36, .25, .11), .9, doubleSided=True)
    s.material("Hair Shine", (.055, .040, .036), .34, clearcoat=.3, clearcoatRoughness=.3, doubleSided=True)
    s.material("Hair", (.014, .011, .012), .38, clearcoat=.25, clearcoatRoughness=.35, doubleSided=True)
    s.material("Combed Hair", (.034, .027, .027), .40, clearcoat=.2, clearcoatRoughness=.35, doubleSided=True)
    s.tool("build_steps", label="Combed Hair", steps=[{"op": "material.texture", "materialID": "Combed Hair", "channel": "baseColor", "imageID": "Combed Strands"}])
    s.material("Red Cord", (.55, .02, .015), .6)
    s.material("Silver Cord", (.62, .66, .66), .5)
    s.material("Blade Steel", (.80, .85, .90), .34, .55, emissive=[.10, .135, .15])
    s.material("Tempered Edge", (.97, .97, .95), .30, .4, emissive=[.62, .60, .50])
    s.material("Dark Iron and Gold", (.50, .33, .11), .34, 1.0)
    s.material("Silver Fittings", (.55, .57, .58), .30, 1.0)
    s.material("Ray Skin", (.72, .68, .58), .6)
    s.material("Black Grip Wrap", (.022, .016, .016), .75, doubleSided=True)
    s.material("Indigo Grip Wrap", (.020, .040, .12), .75, doubleSided=True)
    hip = lambda a, out=.03: lambda f: f.waist(a, .0, out)
    head = lambda x, y, z: lambda f: m_at(f.m[f.n["Head"]], f.world(x, y * f.w["height"] / 1.8, z))
    neck = lambda x, y, z: lambda f: m_at(f.m[f.n["Chest"]], f.world(x, y * f.w["height"] / 1.8, z))
    RED_TONES["streams"] = [("Hips", hip(pi * 1.0), 1.15, .085, 1, .05, .10, 7.5, .3), ("Hips", hip(pi * 1.06), .92, .085, 1, .32, -.12, 8.5, 2.2), ("Head", head(0, 1.745, -.150), .66, .036, 0, .16, .14, 9, 1.1), ("Head", head(0, 1.74, -.150), .56, .036, 0, -.08, -.08, 9, 3.0)]
    BLUE_TONES["streams"] = [("Hips", hip(pi * 1.0), .95, .08, 1, -.05, .12, 7.5, 1.3), ("Chest", neck(.03, 1.50, -.085), 1.45, .13, 0, .34, .12, 7.0, .2), ("Chest", neck(-.03, 1.49, -.085), 1.10, .12, 0, .10, -.10, 8.0, 2.4)]

    def band(g, f):
        y = 1.735
        rows = []
        for h, o in ((-.017, .0), (-.015, .005), (0, .007), (.015, .005), (.017, .0)):
            rows.append([m_at(f.m[f.n["Head"]], f.world(sin(a) * (.1175 + o), (y + h + .012 * cos(a)) * f.w["height"] / 1.8, -.016 + cos(a) * (.1385 + o))) for a in (tau * k / 20 for k in range(20))])
        g.sheet(rows, lambda i, j: f.b(("Head", 1)), 0, True)
        ball(g, head(0, y, -.158)(f), (.022, .018, .016), f.b(("Head", 1)), 0)
    def wrap(g, f):
        for y, big, small, tilt, ph in ((1.475, .098, .040, 8, 0), (1.520, .086, .036, -7, 1.7)):
            rows = []
            for k in range(15):
                a = tau * k / 14
                row = []
                for j in range(7):
                    b = tau * j / 7
                    r = small * (1 + .16 * sin(3 * b + 2 * a + ph) + .08 * sin(5 * a + 2 * b + ph))
                    q = rotate((sin(a) * (big + r * cos(b)), r * .85 * sin(b), cos(a) * (big + r * cos(b))), (tilt, 0, tilt * .4))
                    row.append(m_at(f.m[f.n["Chest"]], f.world(q[0], (y + q[1]) * f.w["height"] / 1.8, q[2] + .004)))
                rows.append(row)
            g.sheet(rows, lambda i, j: f.b(("Chest", 1)), 0, True, flip=True)
    knot = lambda bone, at, size, slot: lambda g, f: ball(g, at(f), size, f.b((bone, 1)), slot)
    RED_TONES["knots"] = [("Head", band), ("Hips", knot("Hips", hip(pi, .035), (.055, .06, .055), 1))]
    BLUE_TONES["knots"] = [("Chest", wrap), ("Hips", knot("Hips", hip(pi, .035), (.05, .055, .05), 1))]
    RED_TONES["names"] = {"Hips": "Black Sash Ends", "Head": "Red Headband"}
    BLUE_TONES["names"] = {"Hips": "Teal Sash Ends", "Chest": "Pale Scarf"}
    for who, look in (("Red", RED_TONES), ("Blue", BLUE_TONES)):
        f = figs[who]
        body(s, f)
        skin, tone = f.w["name"] + " Skin", (.44, .255, .180) if who == "Red" else (.52, .335, .262)
        s.tool("build_steps", label=skin, steps=[{"op": "material.set", "materialID": skin, "settings": {"baseColor": [*tone, 1], "roughness": .52}}])
        face_picture(s, look["head"] + " Paint", look["man"], tone, look["seed"])
        s.material(look["head"] + " Skin", (1, 1, 1), .50)
        dress(s, look["head"] + " Skin", look["head"] + " Paint")
        s.material(look["head"] + " Neck", tone, .55, doubleSided=True)
        shape_head(s, f, look); hair_cap(s, f, look)
        robe(s, f, look); hakama(s, f, look); tails(s, f, look); streamers(s, f, look); hair(s, f, look)
        grip = next(r["grip"] for r in replies if r["skeleton"].startswith(f.w["name"]))
        hand = f.m[f.n["Hand.R"]]
        at, y = m_at(hand, grip["position"]), unit(m_dir(hand, grip["direction"]))
        x = m_dir(hand, mul(f.right, 1))
        x = unit(sub(x, mul(y, dot(x, y)))); z = cross(x, y)
        # Angles that kit.rotate and the scene both use: X, then Y, then Z.
        ay = -asin(clamp(x[2], -1, 1))
        ax, az = atan2(y[2], z[2]), atan2(x[1], x[0])
        wrist = {k: f.joint[f"Hand.{k}"] for k in "LR"}
        first = f.w["name"].split()[0]
        shape_hand(s, f, f"{first} Right Hand", "R", wrist["R"], at, y)
        if who == "Red": shape_hand(s, f, f"{first} Left Hand", "L", wrist["L"], add(at, mul(y, -.112)), y)
        else:
            reach = sub(f.joint["Fingers.L"], wrist["L"])
            e = unit(reach)
            thumb = sub(f.joint["Thumb.L"], wrist["L"])
            shape_hand(s, f, f"{first} Left Hand", "L", wrist["L"], f.joint["Fingers.L"], unit(sub(thumb, mul(e, dot(thumb, e)))), grip=False)
        name = "Crimson Fighter's Sword" if who == "Red" else "Indigo Fighter's Sword"
        kinds, turn = ["Blade Steel", "Tempered Edge", "Dark Iron and Gold" if who == "Red" else "Silver Fittings", "Black Grip Wrap" if who == "Red" else "Indigo Grip Wrap", "Ray Skin"], [k * 180 / pi for k in (ax, ay, az)]
        if who == "Red": put(s, name, sword(), kinds, at, turn, uv=lambda p: (p[0] * 20, p[1] * 20))
        else:
            s.instance("Crimson Fighter's Sword", name, at, turn)
            for slot, kind in enumerate(kinds): s.tool("material_assign", object=name, material=kind, slot=slot)
        s.tool("object_attach_to_bone", action="attach", object=name, bone="Hand.R", character=f.w["name"] + " Rig", clip="Moonlit Duel", frame=0)
    out = Path(temp) / "figures.macpoly"
    s._run(s.calls + [("scene_save", {"path": str(out)})], 900, "check")
    def finish(scene, files):
        for name, w in LATER.items(): weigh(scene, name, w)
        sky = hdr()
        digest = hashlib.sha256(sky).hexdigest()
        ident = str(uuid.uuid5(uuid.NAMESPACE_URL, "MoonlitDuel/sky"))
        files[f"images/{digest}.hdr"] = sky
        scene["resources"].setdefault("imageResources", []).append({"displayName": "Moonlit Sky", "extension": "hdr", "id": ident, "sha256": digest})
        scene["environment"].update(hdriImageID=ident, hdriVisibleInBackground=True, hdriBackgroundBlur=0, hdriRotationDegrees=0)
    patch(out, finish)
    return out


def build(s):
    s.usdz_animation = False
    s.camera, s.frame, s.fstop, s.focus, s.spp = "Duel Camera", 0, 0, 8.7, 300
    s.tool("scene_open", path=str(figures(s._temp)))
    heavens(s, EYE)

    s.material("Ridge Earth", (.010, .020, .017), .95)
    s.material("Grass Blades", (1, 1, 1), .6, doubleSided=True, emissive=[.003, .010, .010])
    s.material("Silver Plumes", (1, 1, 1), .75, doubleSided=True, emissive=[.06, .060, .046])
    s.material("Red Maple Leaf", (1, 1, 1), .5, doubleSided=True, emissive=[.12, .010, .003])
    s.material("Pine Bark", (1, 1, 1), .95)
    s.material("Pine Needles", (1, 1, 1), .6, doubleSided=True, emissive=[.004, .013, .009])
    # Outside the main view the hill's foot turns from dark turf into the color of the mist.
    picture(s, "Turf Fading", 4, 64, lambda i, j: mix((.012, .026, .022), (0, 0, 0), smoothstep(.45, .97, (j + .5) / 64)))
    picture(s, "Mist Rising", 4, 64, lambda i, j: mul(add(SOFT, (.045, .115, .122)), smoothstep(.30, .97, (j + .5) / 64)))
    glowing(s, "Turf into Mist", "Mist Rising")
    s.tool("build_steps", label="Turf into Mist", steps=[{"op": "material.texture", "materialID": "Turf into Mist", "channel": "baseColor", "imageID": "Turf Fading"}, {"op": "material.set", "materialID": "Turf into Mist", "settings": {"baseColor": [1, 1, 1, 1], "ior": 1.03}}])
    s.material("Moss", (.010, .024, .015), 1, ior=1.03)
    ridge(s, EYE, AIM)
    rng = random.Random(21)
    tall, low = [], []
    def bend(x, z): return -atan2(z * .35 + .10, x + .05) * 180 / pi if abs(x) > .02 else 0
    while len(tall) < 96:
        x, z = rng.uniform(-6.5, 6.5), rng.uniform(-3.4, 5.2)
        if hypot(x * .55, (z + .1)) < 1.35 and z > -1.0: continue
        if z > .8 and abs(x) < 1.0 + .30 * (z - .8): continue
        if z > 2 and abs(x) > (8.7 - z) * .40 + .6: continue
        if any(hypot(x - a, z - b) < .34 for a, b in tall): continue
        tall.append((x, z))
    while len(low) < 190:  # the emptiest of some random spots, so that no bare earth is left
        spots = []
        while len(spots) < 40:
            z = rng.uniform(-2.2, 5.4)
            spots.append(((8.7 - z) * .37 * rng.uniform(-1, 1) - .1, z))
        low.append(max(spots, key=lambda q: min((hypot(q[0] - a, q[1] - b) for a, b in low), default=1)))
    for i, (x, z) in enumerate(tall):
        k, at, rot = rng.uniform(.75, 1.15), (x, ground(x, z), z), (0, bend(x, z) + rng.uniform(-24, 24), 0)
        if i < 2: put(s, f"Silver Grass {i + 1}", silver_grass(i + 1, 6), ["Grass Blades", "Silver Plumes"], at, rot, (k, k, k))
        else: s.instance(f"Silver Grass {1 + i % 2}", f"Silver Grass {i + 1}", at, rot, k)
    for i, (x, z) in enumerate(low):
        k, at, rot = rng.uniform(.9, 1.35), (x, ground(x, z), z), (0, bend(x, z) + rng.uniform(-35, 35), 0)
        if i < 1: put(s, f"Short Grass {i + 1}", short_grass(i + 31), "Grass Blades", at, rot, (k, k, k))
        else: s.instance("Short Grass 1", f"Short Grass {i + 1}", at, rot, k)
    for c in range(3):
        spots = [(rng.uniform(-.8, .8), rng.uniform(-.55, .55), rng.uniform(-.7, .7), rng.uniform(.045, .085)) for _ in range(11)]
        put(s, f"Blowing Leaves {c + 1}", leaves(rng, spots), "Red Maple Leaf", (0, 0, 0), smooth=False)
    s.tool("object_add_empty", name="Whirling Wind", translation=[0, 0, 0])
    n = 0
    while n < 18:
        x, y, z = rng.uniform(-4, 4), rng.uniform(.5, 3.3), rng.uniform(-3, 3.6)
        if hypot(x, z) < 2.6: continue
        n += 1
        at, rot = (x, y, z), (rng.uniform(0, 360), rng.uniform(0, 360), 0)
        if n < 4: s.place(f"Blowing Leaves {n}", at, rot)
        else: s.instance(f"Blowing Leaves {1 + n % 3}", f"Blowing Leaves {n}", at, rot)
        s.tool("object_reparent", object=f"Blowing Leaves {n}", parent="Whirling Wind", preserveWorld=True)
    for f, a in ((0, 0), (LOOP // 3, -120), (2 * LOOP // 3, -240), (LOOP, -360)): s.tool("keyframe_insert", clip="Moonlit Duel", object="Whirling Wind", channel="rotation", frame=f, value=[0, a, 0], interpolation="linear")
    trunk, pads = old_pine()
    px, pz = 3.42, -1.7
    root = (px, ground(px, pz), pz)
    put(s, "Old Bent Pine", trunk, "Pine Bark", root, uv=lambda p: (p[0], p[1]))
    for i, (p, a, k) in enumerate(pads):
        at, rot = add(root, p), (rng.uniform(-9, 9), a + rng.uniform(-30, 30), rng.uniform(-9, 9))
        if i < 1: put(s, f"Pine Pad {i + 1}", pine_pad(i), ["Pine Bark", "Pine Needles"], at, rot, (k, k, k), smooth=False)
        else: s.instance("Pine Pad 1", f"Pine Pad {i + 1}", at, rot, k)

    s.tool("environment_set", ambientIntensity=1.0, exposureStops=0)
    s.tool("object_add_light", name="Moonlight", kind="directional", position=[-3.0, 9.0, -14], target=[0, 0, 0], color=[1, .80, .52], intensity=9, castsShadows=True)
    s.tool("add_area_light", name="Cool Night Fill", position=[-1.0, 4.6, 5.0], target=[0, 1.0, 0], width=4, height=3, intensity=3.6, color=[.60, .84, 1.0], castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", colorLook="neutral", filmGrain=0, vignetteIntensity=.25, bloomIntensity=.35, bloomThreshold=1.2, ssaoIntensity=.8, ssaoRadius=.25)
    s.tool("object_add_camera", name="Duel Camera", position=list(EYE), target=list(AIM), focalLengthMM=57, setActive=True)
    s.material("Hot Sparks", (1, .6, .2), .5, emissive=[4.5, 2.2, .65])
    put(s, "Sparks", sparks(), "Hot Sparks", CROSS, uv=lambda p: (p[0], p[1]), smooth=False)
    s.tool("object_add_light", name="Spark Glow", kind="point", position=[CROSS[0], CROSS[1], CROSS[2] + .10], color=[1, .55, .20], intensity=2.2, range=3.0, castsShadows=False)
    for f, k, glow in ((0, 1, 2.2), (4, 1.7, 1.2), (8, 2.0, .15), (9, .001, 0), (LOOP - 1, .001, 0), (LOOP, 1, 2.2)):
        s.tool("keyframe_insert", clip="Moonlit Duel", object="Sparks", channel="scale", frame=f, value=[k, k, k], interpolation="linear")
        s.tool("keyframe_insert", clip="Moonlit Duel", object="Spark Glow", channel="lightIntensity", frame=f, value=glow, interpolation="linear")
    s.tool("animation_clip", clip="Moonlit Duel", activate=True)
