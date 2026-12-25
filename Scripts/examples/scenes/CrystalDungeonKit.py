"""A building kit for game dungeons: 27 pieces that snap on a grid of 2 meters, and a treasure hall built from copies of them."""
import json

from kit import *
from scenes import parts_crystaldungeonkit as parts

SLOTS = {"crystal": 1, "hoard": 1, "coin": 1, "flame": 2}  # everything else uses the first material
MATERIALS = ["Dungeon Kit", "Dungeon Crystal", "Dungeon Flame"]


def dusk(s, made, name):
    """Crystals far from the treasure are darker and more violet. They share the mesh and only wear another material."""
    s.tool("material_assign", object=made, material="Dungeon Crystal Dusk", slot=0 if name == "Crystal Small" else 1)


def add_mesh(s, name, m, at=(0, 0, 0), turn=0.0):
    parts.unwrap(m)
    used = sorted({SLOTS.get(k, 0) for k in m.slots})
    m.slots = [used.index(SLOTS.get(k, 0)) for k in m.slots]
    s.mesh(name, m, [MATERIALS[k] for k in used], at, (0, turn, 0))
    return m


def piece(s, name, at=(0, 0, 0), turn=0.0):
    """Puts a piece of the kit in the scene. The first of each kind brings the mesh, all others are copies of it."""
    s.seen[name] = s.seen.get(name, 0) + 1
    if s.seen[name] > 1: return s.instance(name, f"{name} {s.seen[name]}", at, (0, turn, 0))
    s.points[name] = add_mesh(s, name, dict(parts.KIT)[name]().clean(), at, turn).points
    if name == "Banner": cloth(s)
    return name


def in_the_dark(at): return at[1] < 0 and at[2] > 2.5


def hall(s):
    for name, at, turn in parts.hall():
        made = piece(s, name, at, turn)
        if name.startswith("Crystal") and in_the_dark(at): dusk(s, made, name)
        if name in parts.STEPS:
            moving, off, pose = parts.STEPS[name]
            at = add(rotate(off, (0, turn, 0)), at)
            s.place(piece(s, moving, at, turn), at, (pose[0], turn + pose[1], 0))


def cloth(s):
    """Two shapes, a quarter wave apart, let a wave run down each banner. The first banner gets them before it is copied."""
    for shape, wave in (("Sway", lambda v: -cos(3.6 * v)), ("Ripple", lambda v: sin(3.6 * v))):
        moved = {}
        for i, (x, y, z) in enumerate(s.points["Banner"]):
            v = clamp((-y - .15) / 2.2)
            if v > 0 and z < .5: moved[str(i + 1)] = [round(.016 * v * wave(v), 5), 0, round(.045 * v * wave(v), 5)]
        s.tool("shape_key_add", object="Banner", name=shape, vertexDeltas=moved, weight=0)
        s.tool("shape_key_edit", object="Banner", shapeKey=shape, action="range", minimum=-1, maximum=1)


def find_shapes(s):
    """The app gives every shape a number of its own. Keys need it, so the scene is saved once and goes on from there."""
    package = s._temp / "Shapes.macpoly"
    s._run([*s.calls, ("scene_save", {"path": str(package)})], 600, "check")
    for file in package.rglob("*.json"):
        for o in json.loads(file.read_text()).get("objects", ()):
            if o.get("name", "").startswith("Banner"):
                saved = o["shapeKeys"]
                s.keys[o["name"]] = {k["name"]: k["id"] for k in (saved["keys"] if isinstance(saved, dict) else saved)}
    s.calls = [("scene_open", {"path": str(package)})]


COLLISION = {"mesh": ("Inner Corner", "Outer Corner", "Stairs", "Ceiling Rib", "Broken Pillar"),
             "convex": ("Pillar", "Brazier", "Crystal Small", "Crystal Medium", "Crystal Large", "Rubble", "Chest Lid"), "none": ("Brazier Flame", "Banner")}


def game_ready(s):
    """Detail levels with about half and a quarter of the triangles, and collision shapes. Openings stay open."""
    hollow, hidden = parts.solids(), []
    for name, count in s.seen.items():
        names = [name] + [f"{name} {i}" for i in range(2, count + 1)]
        kind = next((k for k, group in COLLISION.items() if name in group), "box")
        shape = hollow.get(name) or ([] if kind == "none" else [{"shape": kind}])
        levels = [{"triangles": .5, "below": .25}, {"triangles": .25, "below": .10}]
        if name in parts.OWN_LEVELS:  # simpler versions of our own keep the outline and the sign. They stay in the scene, hidden
            for k in (1, 2):
                add_mesh(s, f"{name} Level {k}", parts.simpler(name, k))
                levels[k - 1] = {"object": f"{name} Level {k}", "below": (.25, .10)[k - 1]}
                hidden.append(f"{name} Level {k}")
        s.tool("game_asset_set", objects=names, levels=levels, collision=shape)
    s.tool("objects_edit", objects=hidden, visible=False, renderVisible=False)


def clips(s):
    LONG = 96
    for name, end in (("Treasure Hall", LONG), ("Door Opens", 48), ("Chest Opens", 48), ("Flame Loop", LONG), ("Crystal Glow", LONG), ("Banner Sway", LONG)):
        s.tool("clip_create", name=name, fps=24, startFrame=0, endFrame=end - 1, terminalKeyFrame=end)
    def turn(clip, name, frame, value): s.tool("keyframe_insert", clip=clip, object=name, channel="rotation", frame=frame, value=value)
    for f, a in ((0, 0), (6, -2), (30, -84), (38, -80), (47, -82)): turn("Door Opens", "Door Leaf", f, [0, a, 0])
    for f, a in ((0, 0), (5, 2), (24, -74), (32, -66), (40, -69), (47, -68)): turn("Chest Opens", "Chest Lid", f, [a, 0, 0])
    for clip in ("Treasure Hall", "Flame Loop"):
        for i, name in enumerate(("Brazier Flame", "Brazier Flame 2", "Brazier Flame 3")):
            for f in range(0, LONG + 1, 4):
                a = tau * f / LONG
                s.tool("keyframe_insert", clip=clip, object=name, channel="scale", frame=f, value=[round(v, 4) for v in (1 + .05 * sin(5 * a + i), 1 + .10 * sin(4 * a + 2 * i) + .07 * sin(9 * a + i), 1 + .05 * cos(5 * a + i))])
                s.tool("keyframe_insert", clip=clip, object=f"Brazier Light {i + 1}", channel="lightIntensity", frame=f, value=round(15 * (1 + .07 * sin(4 * a + 2 * i) + .05 * sin(9 * a + i)), 3))
    for clip in ("Treasure Hall", "Crystal Glow"):
        for f in range(0, LONG + 1, 12):
            k = 1 + .22 * sin(tau * f / LONG)
            for c, v in zip(("emissionRed", "emissionGreen", "emissionBlue"), GLOW): s.tool("animation_edit", operation="insert", clip=clip, object="Dungeon Crystal", channel=c, frame=f, newValue=round(v * k, 4), interpolation="cubicHermite")
            s.tool("keyframe_insert", clip=clip, object="Chasm Light Left", channel="lightIntensity", frame=f, value=round(26 * k, 3))
            s.tool("keyframe_insert", clip=clip, object="Chasm Light Right", channel="lightIntensity", frame=f, value=round(22 * k, 3))
    for clip in ("Treasure Hall", "Banner Sway"):
        for i, name in enumerate(["Banner", "Banner 2", "Banner 3", "Banner 4"]):
            for wave, shift in (("Sway", 0), ("Ripple", pi / 2)):
                for f in range(0, LONG + 1, 8): s.tool("animation_edit", operation="insert", clip=clip, object=name, channel="shapeWeight", element=s.keys[name][wave], frame=f, newValue=round(sin(tau * f / LONG + shift + i * 1.3), 4), interpolation="cubicHermite")
    s.tool("animation_clip", clip="Treasure Hall", activate=True)


GLOW = (2.7, 2.7, 2.7)
FLAME, CAVE = 1.35, .87  # the background color ignores the exposure, so the cave shines weaker by just that
DUSK, DUSK_GLOW = (.76, .33, .74), (2.3, .85, 1.8)  # crystals in the dark
FIRE, VIOLET, GOLD = (1, .46, .13), (.42, .30, 1), (1, .74, .24)


def surfaces(s):
    """All pieces share one set of pictures. Crystals and flames only differ in how strongly they shine."""
    folder = s._temp
    for name, path in parts.pictures(folder).items(): s.tool("image_add", name=name, path=path)
    for name in ("Stage Colors", "Stage Glow"): s.tool("image_add", name=name, path=parts.stage_picture(folder / f"{name}.png", name == "Stage Glow"))
    s.material("Dungeon Kit", (1, 1, 1), 1, 1)
    s.material("Dungeon Crystal", (1, 1, 1), 1, 1, emissive=list(GLOW))
    s.material("Dungeon Crystal Dusk", DUSK, .8, 0, emissive=list(DUSK_GLOW))  # rough, so the moon draws no white facets
    s.material("Dungeon Flame", (1, 1, 1), 1, 1, emissive=[FLAME] * 3)
    s.material("Stage Rock", (1, 1, 1), 1, 0, ior=1.0, emissive=[CAVE] * 3)
    maps = {"baseColor": "Dungeon Color", "metallicRoughness": "Dungeon Gloss"}
    s.tool("build_steps", label="Surfaces", steps=[
        *({"op": "material.texture", "materialID": m, "channel": c, "imageID": i} for m in MATERIALS for c, i in maps.items()),
        *({"op": "material.texture", "materialID": m, "channel": "emissive", "imageID": "Dungeon Glow"} for m in MATERIALS[1:]),
        *({"op": "material.texture", "materialID": "Dungeon Crystal Dusk", "channel": c, "imageID": i} for c, i in (("baseColor", "Dungeon Color"), ("emissive", "Dungeon Dusk Glow"))),
        {"op": "material.texture", "materialID": MATERIALS[0], "channel": "normal", "imageID": "Dungeon Relief"},
        *({"op": "material.texture", "materialID": "Stage Rock", "channel": c, "imageID": i} for c, i in (("baseColor", "Stage Colors"), ("emissive", "Stage Glow")))])


def stage(s):
    for i, (name, at, turn, size) in enumerate(parts.FAR): s.instance(name, f"Stage Crystal {i + 1}", at, (0, turn, 0), size)
    s.mesh("Stage Cave", parts.stage_uvs(parts.cave().clean()), "Stage Rock")
    s.mesh("Stage Rocks", parts.stage_uvs(parts.ground_rock().clean()), "Stage Rock")


def lamp(s, name, at, color, intensity, reach): s.tool("object_add_light", name=name, kind="point", position=list(at), intensity=intensity, range=reach, color=list(color), castsShadows=False)


def lights(s):
    s.tool("environment_set", preset="studio", backgroundColor=list(parts.BACK), exposureStops=.2, ambientIntensity=.24, hdriVisibleInBackground=False)
    s.tool("object_add_light", name="Moonlight", kind="directional", position=[-6.5, 15.5, 13], target=[0, 0, 0], intensity=3.0, color=[.70, .82, 1], castsShadows=True)
    for i, (x, y, z) in enumerate(((-1.72, 1, -5.25), (1.72, 1, -5.25), (-2.9, 0, 1.2))): lamp(s, f"Brazier Light {i + 1}", (x, y + 1.75, z + .25), FIRE, 15, 7)
    lamp(s, "Chasm Light Left", (-8.4, 1.6, 6.9), VIOLET, 26, 12)
    lamp(s, "Chasm Light Right", (8.6, 1.6, 6.6), VIOLET, 22, 12)
    lamp(s, "Treasure Light", (0, 2.8, -4.1), GOLD, 7, 6.5)
    s.tool("object_add_light", name="Path Light", kind="spot", position=[.9, 6.6, 1.6], target=[0, 1.3, -4.2], intensity=95, range=14, innerConeDegrees=5, outerConeDegrees=17, color=[1, .76, .44], castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="neutral")


def build(s):
    s.seen, s.points, s.keys = {}, {}, {}
    s.tool("scene_new", template="empty", name="Crystal Dungeon Kit")
    s.width, s.height, s.spp, s.bounces, s.denoise = 2560, 1600, 256, 6, True
    surfaces(s); hall(s); stage(s)
    lights(s)
    find_shapes(s); clips(s); game_ready(s)
    s.tool("object_add_camera", name="Hall View", position=[3.4, 5.6, 20.6], target=[.1, 1.75, -2], focalLengthMM=41, setActive=True)
    s.camera = "Hall View"
