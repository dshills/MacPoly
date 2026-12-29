"""Build and reopen NLA and grouped action fixtures in a disposable Blender process."""
from fractions import Fraction
import json
from pathlib import Path
import sys

import bpy


# The carriage rises, crosses the bed, then drops at the far station.
KEYS = [(1, (1, -2, 0.5)), (3, (3, -2, 1.5)), (7, (7, 2, 1.5)), (9, (9, 2, 0.5))]
ROOT = Path(sys.argv[-1])


def generate(name, old, new, start, scale, reverse=False, refusal=None):
    folder = ROOT / name
    folder.mkdir()
    info = dict(name=name, old=old, new=new, start=start, scale=scale, reverse=reverse, refusal=refusal)
    for state, count in (("original", 3), ("trimmed", 2)):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        scene = bpy.context.scene
        scene.name = "Transfer"
        scene.frame_start, scene.frame_end, scene.render.fps = 1, 84, 25
        scene.render.frame_map_old, scene.render.frame_map_new = old, new
        bpy.ops.mesh.primitive_cube_add(size=1)
        item = bpy.context.object
        item.name = "Carriage"
        item.scale = (1.5, 2, 0.75)
        if name == "Parent":
            parent = bpy.data.objects.new("Support", None)
            scene.collection.objects.link(parent)
            parent.scale = (4, 4, 4)
            item.parent = parent
        group = "Translation" if name in ("MutedGroup", "EnabledGroup") else ""
        for frame, point in KEYS:
            if name in ("Steep", "NearLimit"):
                point = (1 if frame == 1 else (257 if name == "Steep" else 41), 0, 0)
            if name == "HalfTick" and frame == 3:
                frame += 1 / 64
            item.location = point
            item.keyframe_insert(data_path="location", frame=frame, group=group, index=0 if name == "Partial" else -1)
        binding = item.animation_data
        action = binding.action
        action.name = "Traverse"
        for curve in action.layers[0].strips[0].channelbags[0].fcurves:
            for key in curve.keyframe_points:
                key.interpolation = "BEZIER" if name == "Bezier" else "LINEAR"
        if group:
            action.layers[0].strips[0].channelbags[0].groups[group].mute = name == "MutedGroup"
        binding.action = None
        item.location = (9, 9, 9)
        track = binding.nla_tracks.new()
        strip = track.strips.new("Transfer", int(start), action)
        strip.extrapolation = "NOTHING"
        strip.scale = scale
        strip.repeat = count
        strip.use_reverse = reverse
        strip.frame_start_raw = start
        strip.frame_end_raw = start + 8 * scale * count
        if name == "Fade":
            strip.blend_in = 2
        if name == "Layered":
            other = binding.nla_tracks.new().strips.new("Overlay", 7, action)
            other.extrapolation = "NOTHING"
        scene.frame_set(1 if name == "FastReverse" else 12, subframe=0.25)
        file = str(folder / (state + ".blend"))
        bpy.ops.wm.save_as_mainfile(filepath=file, compress=False)
        bpy.ops.wm.open_mainfile(filepath=file, load_ui=False, use_scripts=False)
        scene = bpy.context.scene
        item = scene.objects["Carriage"]
        strip = item.animation_data.nla_tracks[0].strips[0]
        if name == "Steep":
            scene.frame_set(7, subframe=0.25)
            if item.evaluated_get(bpy.context.evaluated_depsgraph_get()).matrix_world.translation.x != 1.5:
                raise ValueError("Expected X=1.5 at source time 1 + 1/256")
        if name == "MutedGroup":
            if tuple(item.location) != (9, 9, 9):
                raise ValueError("Blender applied muted location curves")
        if refusal:
            break
        if (strip.frame_start, strip.frame_end, strip.repeat, strip.use_reverse) != (
                start, start + 8 * scale * count, count, reverse):
            raise ValueError("Blender changed the strip on reopen")
        values = []
        for quarter in range(4, 84 * 4 + 1):
            scene.frame_set(quarter // 4, subframe=float(Fraction(quarter % 4, 4)))
            world = item.evaluated_get(bpy.context.evaluated_depsgraph_get()).matrix_world
            values.append(list(world.translation))
        info[state] = values
    (folder / "motion.json").write_text(json.dumps(info, allow_nan=False))


def grouped_motion(mode, state, overlay=None, shared=False):
    """Use the same three enabled curves on direct, single-strip and layered timelines."""
    name = mode + state if not overlay else "Layer" + overlay.title() + ("Shared" if shared else "")
    folder = ROOT / name
    folder.mkdir()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.frame_start, scene.frame_end, scene.render.fps = 1, 13, 25
    bpy.ops.mesh.primitive_cube_add(size=1)
    actor = bpy.context.object
    actor.name = "Carriage"
    actor.scale = (1.5, 2, 0.75)
    for frame in (1, 9):
        actor.location = (frame, 2 * frame, -frame)
        actor.keyframe_insert(data_path="location", frame=frame, group="Motion")
    binding = actor.animation_data
    action = binding.action
    action.name = "Traverse"
    bags = action.layers[0].strips[0].channelbags
    for curve in bags[0].fcurves:
        for key in curve.keyframe_points:
            key.interpolation = "LINEAR"
    bags[0].groups["Motion"].mute = state == "Muted"
    if state == "Unused":
        other = bags.new(action.slots.new(id_type="OBJECT", name="Ignored"))
        unused = other.fcurves.new(data_path="location", index=0, group_name="Spare")
        unused.keyframe_points.insert(1, 90)
        unused.keyframe_points.insert(9, 900)
        other.groups["Spare"].mute = True
    if mode != "Direct":
        binding.action = None
        strip = binding.nla_tracks.new().strips.new("Travel", 3, action)
        strip.extrapolation = mode.upper()
    if overlay:
        if not shared:
            for frame in (1, 5, 9):
                actor.location = (2, 3, 4) if frame <= 5 else (-2, -5, -4)
                actor.keyframe_insert(data_path="location", frame=frame)
            action = binding.action
            binding.action = None
            for curve in action.layers[0].strips[0].channelbags[0].fcurves:
                for key in curve.keyframe_points:
                    key.interpolation = "LINEAR"
        strip = binding.nla_tracks.new().strips.new("Offset", 3, action)
        strip.extrapolation = "NOTHING"
        strip.blend_type = overlay
        strip.blend_in = strip.blend_out = 2
    actor.location = (2, -3, 4)
    scene.frame_set(5, subframe=0.25)
    path = str(folder / "original.blend")
    bpy.ops.wm.save_as_mainfile(filepath=path, compress=False)
    bpy.ops.wm.open_mainfile(filepath=path, load_ui=False, use_scripts=False)
    scene = bpy.context.scene
    actor = scene.objects["Carriage"]
    bags = bpy.data.actions["Traverse"].layers[0].strips[0].channelbags
    if (bags[0].groups["Motion"].mute != (state == "Muted") or any(c.mute for c in bags[0].fcurves)
            or (state == "Unused" and not bags[1].groups["Spare"].mute)):
        raise ValueError("Blender changed the curve or group mute settings")
    samples = []
    for quarter in range(4, 53):
        scene.frame_set(quarter // 4, subframe=(quarter % 4) / 4)
        world = actor.evaluated_get(bpy.context.evaluated_depsgraph_get()).matrix_world
        samples.append(list(world.translation))
    refusal = "muted groups" if state == "Muted" and mode != "Direct" else None
    if shared and overlay == "MULTIPLY":
        refusal = "separate Blender actions"
    info = dict(binding=mode, state=state, old=100, new=100, original=samples, refusal=refusal,
                overlay=overlay, shared=shared)
    (folder / "motion.json").write_text(json.dumps(info, allow_nan=False))


for mode in ("Direct", "Hold", "Nothing"):
    for state in ("Enabled", "Muted", "Unused"):
        grouped_motion(mode, state)
for overlay in ("REPLACE", "ADD", "SUBTRACT", "MULTIPLY"):
    grouped_motion("Nothing", "Enabled", overlay)
for overlay in ("ADD", "MULTIPLY"):
    grouped_motion("Nothing", "Enabled", overlay, shared=True)


generate("Half", 100, 200, 3.5, 1.5)
generate("FastReverse", 200, 100, 5, 1, True)
generate("Scaled", 150, 100, 6, 1.5)
generate("Control", 100, 100, 3, 1)
generate("InexactRate", 100, 300, 3, 1, refusal="saved rate")
generate("OffGrid", 131, 128, 3, 1, refusal="timing")
generate("Partial", 100, 200, 3, 1, refusal="three location axes")
generate("Fade", 100, 200, 3, 1, refusal="Nothing")
generate("Layered", 100, 200, 3, 1, refusal="Nothing")
generate("Bezier", 100, 200, 3, 1, refusal="linear")
generate("HalfTick", 200, 100, 3, 1, refusal="exact native ticks")
generate("Steep", 100, 200, 3.5, 32, refusal="steep")
generate("NearLimit", 100, 200, 3.5, 32)
generate("Parent", 100, 200, 3, 1, refusal="parent")
generate("MutedGroup", 100, 200, 3, 1, refusal="muted group")
generate("EnabledGroup", 100, 200, 3, 1)
