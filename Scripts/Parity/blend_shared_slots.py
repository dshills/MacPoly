#!/usr/bin/env python3
"""Q32. Change one shared mesh material after a Blender → MacPoly → Blender trip."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


def check(ok, detail):
    if not ok:
        raise RuntimeError(str(detail))


NLA_DELTAS = {
    "HoldDelta": ("HOLD", None), "NothingDelta": ("NOTHING", None),
    "MutedHoldCurves": ("HOLD", "curve"), "MutedNothingCurves": ("NOTHING", "curve"),
    "MutedNothingStrip": ("NOTHING", "strip"), "MutedNothingTrack": ("NOTHING", "track"),
}
DISABLED_STRIPS = {"MutedNothingStrip", "MutedNothingTrack"}
DELTA_ACTIONS = ("KeyedDelta", *NLA_DELTAS)
STRETCH = {"HalfSpeed": 200, "InexactSpeed": 300}
JOINS = ("JoinReplace", "JoinAdd", "JoinFade")
# fps, last action frame, first display frame, display frames per cycle, count, reverse
REPEATS = {
    "Repeat29": (29, 5, 1, 4, 2, False), "Repeat29Reverse": (29, 5, 1, 4, 2, True),
    "Repeat24": (24, 5, 1, 4, 2, False), "Scale29": (29, 6, 1, 4, 2, False),
    "Quarter29Reverse": (29, 6, 1.25, 3.75, 2, True),
    "Repeat32": (32, 5, 1.5, 2.75, 3, False), "Repeat64": (64, 5, 1, 3.5, 3, False),
    "Repeat96Reverse": (96, 5, 1.75, 2.25, 7, True),
}
REST_FRAMES = {"RestInside": 4.25, "RestOutside": 1.25, "RestAdd": 4.25, "RestPartial": 4.25,
               **dict.fromkeys(JOINS, 11), **{mode: row[2] + row[3] for mode, row in REPEATS.items()}}
GEOMETRY_IDS = {"LinkedObject": "OBRemotePanel", "LinkedParent": "OBRemotePanel",
                "LinkedMesh": "MERemoteShape", "LinkedCollection": "GRRemoteSet",
                "DeltaRotation": "OBRemotePanel", **{name: "OBRemotePanel" for name in (*DELTA_ACTIONS, *STRETCH, *REST_FRAMES)}}
BLOCKED_GEOMETRY = {"RestPartial", "InexactSpeed", "LinkedMesh", "LinkedParent", "DeltaRotation", *DELTA_ACTIONS}


def blocked_code(mode):
    return 4 if mode in ("InexactSpeed", "RestPartial") or (mode in DELTA_ACTIONS and mode not in DISABLED_STRIPS) else 3


def blender(mode, root):
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import blender_guard  # noqa: F401
    import bpy

    def save(name):
        path = root / (name + ".blend")
        check(bpy.ops.wm.save_as_mainfile(filepath=str(path), compress=False) == {"FINISHED"}, path)

    def load(name):
        path = root / (name + ".blend")
        check(bpy.ops.wm.open_mainfile(filepath=str(path), load_ui=False, use_scripts=False) == {"FINISHED"}, path)
        return bpy.context.scene

    def material(name, color):
        mat = bpy.data.materials.new(name)
        mat.use_nodes = True
        mat.node_tree.nodes.get("Principled BSDF").inputs["Base Color"].default_value = (*color, 1)
        return mat

    def sample(name):
        scene = load(name)
        a, b, rail = (scene.objects[k] for k in ("Left", "Right", "Rail"))
        check(a.data == b.data and a.parent == b.parent == rail, "lost shared mesh or parent")
        check(len(scene.objects) == 3 and rail.animation_data.action, "missing editable motion")
        check([(m.type, m.name) for m in a.modifiers] == [("ARRAY", "Pair"), ("SUBSURF", "Polish")]
              and not b.modifiers, "wrong modifier stack")
        check(a.modifiers[0].count == 2 and a.modifiers[1].levels == 1, "wrong stack settings")
        slots = {obj.name: [(s.link, s.material.name) for s in obj.material_slots] for obj in (a, b)}
        colors = {}
        for obj in (a, b):
            for s in obj.material_slots:
                shader, = [n for n in s.material.node_tree.nodes if n.type == "BSDF_PRINCIPLED"]
                colors[s.material.name] = list(shader.inputs["Base Color"].default_value)
        check((scene.frame_start, scene.frame_end, scene.render.fps) == (1, 13, 24), "wrong timeline")
        samples = []
        for i in range(25):
            scene.frame_set(1+i//2, subframe=(i % 2)/2)
            graph = bpy.context.evaluated_depsgraph_get()
            if i == 12:
                check(math.isclose(rail.location.x, 1.25, abs_tol=1e-6), "missing middle key displacement")
            for obj, count in ((a, 52), (b, 8)):
                evaluated = obj.evaluated_get(graph)
                check(len(evaluated.data.vertices) == count, (name, obj.name, "wrong evaluated vertex count"))
                samples.extend(sorted(list(evaluated.matrix_world @ v.co) for v in evaluated.data.vertices))
        return dict(slots=slots, colors=colors, vertices=samples,
                    faceSlots=[p.material_index for p in a.data.polygons])

    check(bpy.app.version[:2] == (5, 3), bpy.app.version_string)
    if mode in GEOMETRY_IDS:
        # The scene file only stores the link. Inspect the actual Blender
        # source separately to establish what the unresolved ID represents.
        bpy.ops.wm.read_factory_settings(use_empty=True)
        mesh = bpy.data.meshes.new("RemoteShape")
        mesh.from_pydata([(0, 0, 0), (1, 0, 0), (0, 1, 0)], [], [(0, 1, 2)])
        mesh.polygons[0].use_smooth = True
        mesh.normals_split_custom_set([(0, .6, .8)] * 3)
        remote = bpy.data.objects.new("RemotePanel", mesh)
        offset = (1.25, -.75, 2)
        remote.location = offset
        palette = root / "Palette.blend"
        instance = mode == "LinkedCollection"
        if instance:
            group = bpy.data.collections.new("RemoteSet")
            group.objects.link(remote)
        bpy.data.libraries.write(str(palette), {group if instance else remote}, fake_user=True)
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.mesh.primitive_cube_add(size=1)
        anchor = bpy.context.object
        anchor.name, anchor.data.name = "Anchor", "LocalShape"
        whole = GEOMETRY_IDS[mode] == "OBRemotePanel"
        with bpy.data.libraries.load(str(palette), link=True) as (_, imported):
            if whole:
                imported.objects = ["RemotePanel"]
            elif instance:
                imported.collections = ["RemoteSet"]
            else:
                imported.meshes = ["RemoteShape"]
        if instance:
            obj = bpy.data.objects.new("LocalStand", None)
            obj.instance_type = "COLLECTION"
            obj.instance_collection = imported.collections[0]
        else:
            obj = imported.objects[0] if whole else bpy.data.objects.new("LocalPanel", imported.meshes[0])
        bpy.context.scene.collection.objects.link(obj)
        if mode == "LinkedParent":
            anchor.parent = obj
        if mode in ("LinkedObject", "DeltaRotation"):
            anchor.rotation_mode = "QUATERNION" if mode == "DeltaRotation" else "XYZ"
            anchor.delta_rotation_quaternion = (0, 0, 0, 1)
        if mode in REST_FRAMES:
            anchor.scale = (1.5, 2, 3)
            anchor.rotation_euler.z = math.pi / 2
            fps, last, start, span, count, reverse = REPEATS.get(mode, (24, 9, 3, 8 if mode in JOINS else 12, 1, False))
            for frame in (1, last):
                anchor.location = (frame, 2 * frame, -frame)
                anchor.keyframe_insert(data_path="location", frame=frame, index=0 if mode == "RestPartial" else -1)
            animation = anchor.animation_data
            action = animation.action
            for curve in action.layers[0].strips[0].channelbags[0].fcurves:
                for key in curve.keyframe_points:
                    key.interpolation = "LINEAR"
            animation.action = None
            anchor.location = (7.25, 9, -4)
            track = animation.nla_tracks.new()
            strip = track.strips.new("Travel", int(start), action)
            strip.scale = span / (last - 1)
            if mode in REPEATS:
                bpy.context.scene.render.fps = fps
                strip.repeat = count
                strip.use_reverse = reverse
                if start != int(start):
                    strip.frame_start_raw = start
                    strip.frame_end_raw = start + count * span
            strip.extrapolation = "NOTHING"
            strip.blend_type = "ADD" if mode == "RestAdd" else "REPLACE"
            if mode in JOINS:
                incoming = track.strips.new("Return", 11, action)
                incoming.extrapolation = "NOTHING"
                incoming.blend_type = "ADD" if mode == "JoinAdd" else "REPLACE"
                incoming.blend_in = 1 if mode == "JoinFade" else 0
            bpy.context.scene.frame_set(int(REST_FRAMES[mode]), subframe=REST_FRAMES[mode] % 1)
        if mode in STRETCH:
            scene = bpy.context.scene
            scene.name = "Parade"
            scene.frame_start, scene.frame_end, scene.render.fps = 4, 16, 25
            scene.render.frame_map_old, scene.render.frame_map_new = 100, STRETCH[mode]
            for frame in (0.5, 32.5):
                anchor.location.x = frame
                anchor.keyframe_insert(data_path="location", frame=frame, index=0)
            curve = anchor.animation_data.action.layers[0].strips[0].channelbags[0].fcurves[0]
            for key in curve.keyframe_points:
                key.interpolation = "LINEAR"
            scene.frame_set(4, subframe=.25)
        if mode in DELTA_ACTIONS:
            anchor.rotation_mode = "QUATERNION"
            for frame, value in [(1, (1, 0, 0, 0)), (9, (0, 0, 0, 1))]:
                anchor.delta_rotation_quaternion = value
                anchor.keyframe_insert(data_path="delta_rotation_quaternion", frame=frame)
            bag = anchor.animation_data.action.layers[0].strips[0].channelbags[0]
            for curve in bag.fcurves:
                for point in curve.keyframe_points:
                    point.interpolation = "LINEAR"
            # A second slot in the very same action must not warn for Anchor.
            animation = anchor.animation_data
            assigned = animation.action_slot
            animation.action_slot = animation.action.slots.new("OBJECT", "Unused")
            anchor.keyframe_insert(data_path="delta_scale", index=0, frame=1)
            animation.action_slot = assigned
            if mode in NLA_DELTAS:
                extension, muted = NLA_DELTAS[mode]
                action = animation.action
                animation.action = None
                anchor.delta_rotation_quaternion = (1, 0, 0, 0)
                track = animation.nla_tracks.new()
                strip = track.strips.new("Turn", 3, action)
                strip.action_slot = assigned
                strip.extrapolation = extension
                strip.mute = muted == "strip"
                track.mute = muted == "track"
                for curve in bag.fcurves:
                    curve.mute = muted == "curve"
            bpy.context.scene.frame_set(1)
        save(mode)
        scene = load(mode)
        name = "LocalStand" if instance else ("RemotePanel" if whole else "LocalPanel")
        check(sorted(scene.objects.keys()) == ["Anchor", name], "wrong source objects")
        obj = scene.objects[name]
        expected_parent = obj if mode == "LinkedParent" else None
        check(scene.objects["Anchor"].parent == expected_parent, "unexpected local parent link")
        # Anchor's local origin stays at zero. The translated parent alone
        # changes its world origin, without a compensating parent inverse.
        anchor = scene.objects["Anchor"]
        if mode in ("LinkedObject", "DeltaRotation"):
            # A half turn about Z maps +X to -X, but only in quaternion mode.
            direction = tuple(anchor.matrix_world.col[0][:3])
            check(tuple(anchor.delta_rotation_quaternion) == (0, 0, 0, 1) and
                  direction == ((-1, 0, 0) if mode == "DeltaRotation" else (1, 0, 0)),
                  ("unexpected direction for local X", direction))
        if mode in DELTA_ACTIONS:
            binding = anchor.animation_data
            extension, muted = NLA_DELTAS.get(mode, ("HOLD", None))
            start = 1
            if mode in NLA_DELTAS:
                track = binding.nla_tracks[0]
                binding = track.strips[0]
                start = 3
                check(binding.extrapolation == extension and binding.blend_type == "REPLACE" and
                      (binding.frame_start, binding.frame_end) == (start, start + 8) and
                      binding.mute == (muted == "strip") and track.mute == (muted == "track"), mode)
            bags = binding.action.layers[0].strips[0].channelbags
            check(len(bags) == 2 and bags[0].slot == binding.action_slot and
                  len(bags[0].fcurves) == 4 and all(c.mute == (muted == "curve") for c in bags[0].fcurves) and
                  bags[1].slot != binding.action_slot and
                  bags[1].fcurves[0].data_path == "delta_scale", "missing unused delta scale control")
            check(scene.frame_current == 1 and tuple(anchor.delta_rotation_quaternion) == (1, 0, 0, 0),
                  "saved frame must be neutral")
            # Normalizing the linearly interpolated (w, 0, 0, z) gives a
            # Z rotation by twice atan2(z, w). Measure its effect on +X.
            for frame in range(1, 14):
                scene.frame_set(frame)
                elapsed = min(8, max(0, frame - start))
                if muted or (extension == "NOTHING" and frame > start + 8):
                    elapsed = 0
                angle = 2 * math.atan2(elapsed, 8 - elapsed)
                direction = tuple(anchor.matrix_world.col[0][:3])
                check(math.dist(direction, (math.cos(angle), math.sin(angle), 0)) < 1e-6, (frame, direction))
            scene.frame_set(1)
        if mode in STRETCH:
            check(scene.frame_subframe == .25 and (scene.frame_start, scene.frame_end, scene.render.fps) == (4, 16, 25),
                  "changed display clock")
            for quarter in range(16, 65):
                scene.frame_set(quarter // 4, subframe=(quarter % 4) / 4)
                expected = quarter / 4 * 100 / STRETCH[mode]
                check(abs(anchor.matrix_world.translation.x - expected) < 1e-6, (mode, quarter, expected))
        if mode in REST_FRAMES:
            check(scene.frame_current_final == REST_FRAMES[mode], "wrong saved frame")
            # Include the saved pose and both ends of the strip. Blender
            # defaults only keyed location axes to zero outside the strip.
            for frame in [REST_FRAMES[mode], *(q / 4 for q in range(4, 81))]:
                scene.frame_set(int(frame), subframe=frame % 1)
                x = 1 + (frame - 3) / 1.5 if 3 <= frame <= 15 else 0
                if mode in JOINS:
                    # The ending strip owns frame 11, even if the incoming
                    # strip would contribute zero at the start of a fade.
                    x = frame - 2 if 3 <= frame <= 11 else frame - 10 if 11 < frame <= 19 else 0
                    if mode == "JoinFade" and 11 < frame < 12:
                        x *= frame - 11
                if mode in REPEATS:
                    # Compute the exact phase from authored display bounds,
                    # independently of the saved float scale or native ticks.
                    end = start + count * span
                    phase = (frame - start) % span / span if frame < end else 1
                    x = 1 + (last - 1) * (1 - phase if reverse else phase)
                    if not start <= frame <= end:
                        x = 0
                expected = (x, 9, -4) if mode == "RestPartial" else (x, 2 * x, -x)
                check(math.dist(anchor.matrix_world.translation, expected) < 2e-6, (mode, frame, expected))
                check(math.dist(anchor.matrix_world.col[0][:3], (0, 1.5, 0)) < 1e-6, "lost static rotation")
        origin = tuple(anchor.matrix_world.translation) if mode in STRETCH or mode in REST_FRAMES else (0, 0, 0)
        check(tuple(anchor.location) == origin and
              tuple(anchor.matrix_world.translation) == (offset if mode == "LinkedParent" else origin),
              "wrong world position for local child")
        if instance:
            check(obj.type == "EMPTY" and not obj.library and obj.instance_type == "COLLECTION" and
                  obj.instance_collection.name == "RemoteSet" and obj.instance_collection.library.name == "Palette.blend",
                  "wrong collection instance")
            visible = [(i.parent.name, i.object.name) for i in bpy.context.evaluated_depsgraph_get().object_instances
                       if i.is_instance]
            check(visible == [("LocalStand", "RemotePanel")], visible)
            obj = obj.instance_collection.objects["RemotePanel"]
        check(bool(obj.library) == (whole or instance) and obj.data.library and obj.data.name == "RemoteShape",
              "wrong link type")
        check(obj.data.has_custom_normals and len(obj.data.corner_normals) == 3 and
              all(math.dist(n.vector, (0, .6, .8)) < 5e-5 for n in obj.data.corner_normals), "wrong library normals")
        check(not scene.objects["Anchor"].data.library, "unexpected library for local mesh")
        (root / (mode + ".json")).write_text(json.dumps(dict(object=name, mesh=obj.data.name, linkedObject=whole)))
        return
    if mode == "Collision":
        # The same ID name in two archives and locally denotes three materials.
        bpy.ops.wm.read_factory_settings(use_empty=True)
        other = root / "Other.blend"
        bpy.data.libraries.write(str(other), {material("Green", (.875, .125, .25))}, fake_user=True)
        bpy.ops.wm.read_factory_settings(use_empty=True)
        green = material("Green", (.125, .5, .25))
        tree = green.node_tree
        tree.links.new(tree.nodes.new("ShaderNodeTexNoise").outputs["Color"],
                       tree.nodes.get("Principled BSDF").inputs["Base Color"])
        bpy.data.libraries.write(str(root / "Procedural.blend"),
                                 {green, material("Border", (.5, .125, .75))}, fake_user=True)
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.mesh.primitive_cube_add(size=1)
        mesh = bpy.context.object.data
        mesh.materials.append(material("Green", (.125, .25, .875)))
        for path in (root / "Palette.blend", other):
            with bpy.data.libraries.load(str(path), link=True) as (_, imported):
                imported.materials = ["Green"]
            mesh.materials.append(imported.materials[0])
        save(mode)
        scene = load(mode)
        slots = scene.objects[0].material_slots
        check([s.material.name for s in slots] == ["Green"] * 3, "expected three namesakes")
        check([s.material.library is None for s in slots] == [True, False, False], "wrong local material")
        colors = [list(s.material.node_tree.nodes.get("Principled BSDF").inputs["Base Color"].default_value)
                  for s in slots]
        (root / "Collision.json").write_text(json.dumps(colors))
        return
    if mode in ("Hidden", "HiddenAuthorized", "HiddenUngranted", "HiddenOffline"):
        if mode == "Hidden":
            bpy.ops.wm.read_factory_settings(use_empty=True)
            bpy.data.libraries.write(str(root / "Missing.blend"), {material("Other", (.5, .5, .5))}, fake_user=True)
            bpy.ops.wm.read_factory_settings(use_empty=True)
            with bpy.data.libraries.load(str(root / "Palette.blend"), link=True) as (_, imported):
                imported.materials = ["Green"]
            # The visible local namesake must never fill a missing mesh default.
            local = material("Green", (.125, .25, .875))
            bpy.ops.mesh.primitive_cube_add(size=1)
            left = bpy.context.object
            left.name, left.data.name = "Left", "Mask"
            left.data.materials.append(imported.materials[0])
            right = bpy.data.objects.new("Right", left.data)
            bpy.context.scene.collection.objects.link(right)
            for obj, value in ((left, local), (right, None)):
                obj.material_slots[0].link = "OBJECT"
                obj.material_slots[0].material = value
            save(mode)

        def hidden_sample(name):
            scene = load(name)
            left, right = (scene.objects[k] for k in ("Left", "Right"))
            check(left.data == right.data and len(left.data.materials) == 1, "lost hidden slot")

            def color(mat):
                if mat:
                    return list(mat.node_tree.nodes.get("Principled BSDF").inputs["Base Color"].default_value)

            result = dict(default=color(left.data.materials[0]))
            for obj in (left, right):
                slot = obj.material_slots[0]
                result[obj.name] = [slot.link, color(slot.material)]
            return result

        before = hidden_sample(mode)
        bpy.context.scene.objects["Left"].material_slots[0].link = "DATA"
        save(mode + "Edit")
        after = hidden_sample(mode + "Edit")
        (root / (mode + ".json")).write_text(json.dumps(dict(before=before, after=after)))
        return
    if mode in ("Library", "LibraryReturned", "LibraryAuthorized", "Panel", "PanelReturned"):
        panel = mode.startswith("Panel")
        if mode in ("Library", "Panel"):
            path = str(root / "Palette.blend")
            if not panel:
                bpy.ops.wm.read_factory_settings(use_empty=True)
                bpy.data.libraries.write(path, {material("Green", (.125, .5, .25)),
                                                material("Border", (.5, .125, .75))}, fake_user=True)
            bpy.ops.wm.read_factory_settings(use_empty=True)
            scene = bpy.context.scene
            if panel:
                mesh = bpy.data.meshes.new("Tile")
                mesh.from_pydata([(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)], [], [(0, 1, 2), (0, 2, 3)])
                left = bpy.data.objects.new("Left", mesh)
                scene.collection.objects.link(left)
                for face in mesh.polygons:
                    face.use_smooth = True
                save("Smooth")
                mesh.normals_split_custom_set([(0, .6, .8)] * 3 + [(.6, 0, .8)] * 3)
                save("Split")
                scene.frame_start, scene.frame_end, scene.render.fps = 1, 13, 24
                for frame, x in ((1, 0), (7, 1.5), (13, -.5)):
                    left.location.x = x
                    left.keyframe_insert(data_path="location", index=0, frame=frame)
                curve, = left.animation_data.action.layers[0].strips[0].channelbags[0].fcurves
                for key in curve.keyframe_points:
                    key.interpolation = "LINEAR"
                scene.frame_set(1)
            else:
                bpy.ops.mesh.primitive_cube_add(size=1)
                left = bpy.context.object
                left.name, left.data.name = "Left", "Tile"
            with bpy.data.libraries.load(path, link=True, relative=panel) as (_, imported):
                imported.materials = ["Green", "Border"]
            green, border = imported.materials
            local = material("Local", (.5, .25, .125))
            for value in (green, local, None, None, local, None):
                left.data.materials.append(value)
            for i, face in enumerate(left.data.polygons):
                face.material_index = i
            right = bpy.data.objects.new("Right", left.data)
            bpy.context.scene.collection.objects.link(right)
            for slot, value in zip(right.material_slots, (None, border, None, green, None, local)):
                slot.link, slot.material = "OBJECT", value
            save(mode)

        def library_sample(name):
            scene = load(name)
            a, b = (scene.objects[k] for k in ("Left", "Right"))
            check(a.data == b.data and a.data.name == "Tile", "lost tile mesh")
            for obj in (a, b):
                for slot in obj.material_slots:
                    if slot.material:
                        linked = mode in ("Library", "Panel") and slot.material.name in ("Green", "Border")
                        check(bool(slot.material.library) == linked, (name, "wrong source", slot.material.name))
            indices = [0, 1] if panel else list(range(6))
            check([face.material_index for face in a.data.polygons] == indices, "wrong tile face indices")
            if panel:
                check(a.animation_data and a.animation_data.action, "missing panel action")
                check(all(face.use_smooth for face in a.data.polygons), "lost smooth shading")
                check(a.data.has_custom_normals == (mode == "Panel"), "unexpected split normal state")
                normals = [list(item.vector) for item in a.data.corner_normals]
                intended = [(0, .6, .8)] * 3 + [(.6, 0, .8)] * 3
                expected = intended if mode == "Panel" else [(0, 0, 1)] * 6
                check(len(normals) == 6 and max(map(math.dist, normals, expected)) < 5e-5, normals)
                errors = []
                for i in range(25):
                    scene.frame_set(1 + i // 2, subframe=(i % 2) / 2)
                    x = i / 8 if i <= 12 else 1.5 - (i - 12) / 6
                    errors.append(math.dist(a.matrix_world.translation, (x, 0, 0)))
                check(max(errors) < 1e-5, errors)
                scene.frame_set(1)
                samples[name] = dict(normals=normals, maxMotionError=max(errors),
                                     maxNormalChange=max(map(math.dist, normals, intended)))
            return {obj.name: [(s.link, s.material.name if s.material else None) for s in obj.material_slots]
                    for obj in (a, b)}

        samples = {}
        before = library_sample(mode)
        mesh = bpy.context.scene.objects["Left"].data
        paint = material("Paint", (.125, .5, .75))
        for index in range(6):
            mesh.materials[index] = paint
        save(mode + "Edit")
        after = library_sample(mode + "Edit")
        result = dict(before=before, after=after)
        if panel:
            result["samples"] = samples
        (root / (mode + ".json")).write_text(json.dumps(result))
        return
    if mode in ("Links", "LinksReturned"):
        if mode == "Links":
            bpy.ops.wm.read_factory_settings(use_empty=True)
            bpy.ops.mesh.primitive_cube_add(size=1)
            left = bpy.context.object
            left.name, left.data.name = "Left", "Panel"
            left.data.materials.append(material("Enamel", (.25, .5, .75)))
            left.data.materials.append(material("Trim", (.875, .25, .125)))
            left.data.polygons[1].material_index = 1
            right = bpy.data.objects.new("Right", left.data)
            bpy.context.scene.collection.objects.link(right)
            # The first user's override differs from the underlying mesh default.
            left.material_slots[0].link = "OBJECT"
            left.material_slots[0].material = material("Accent", (.5, .875, .25))
            # The second override is indistinguishable from DATA by value.
            right.material_slots[1].link = "OBJECT"
            right.material_slots[1].material = left.data.materials[1]
            save(mode)

        def link_sample(name):
            scene = load(name)
            a, b = (scene.objects[k] for k in ("Left", "Right"))
            check(a.data == b.data and a.data.name == "Panel", "lost shared mesh")
            check([p.material_index for p in a.data.polygons] == [0, 1, 0, 0, 0, 0], "wrong face indices")
            return {obj.name: [(s.link, s.material.name) for s in obj.material_slots] for obj in (a, b)}

        before = link_sample(mode)
        mesh = bpy.context.scene.objects["Left"].data
        mesh.materials[0] = material("Repaint", (.5, .25, .125))
        mesh.materials[1] = material("Border", (.125, .25, .5))
        save(mode + "Edit")
        after = link_sample(mode + "Edit")
        (root / (mode + ".json")).write_text(json.dumps(dict(before=before, after=after)))
        return
    if mode == "Source":
        bpy.ops.wm.read_factory_settings(use_empty=True)
        scene = bpy.context.scene
        scene.frame_start, scene.frame_end, scene.render.fps = 1, 13, 24
        rail = bpy.data.objects.new("Rail", None)
        scene.collection.objects.link(rail)
        for frame, x in ((1, 0), (7, 1.25), (13, -.5)):
            rail.location.x = x
            rail.keyframe_insert(data_path="location", index=0, frame=frame)
        curve, = rail.animation_data.action.layers[0].strips[0].channelbags[0].fcurves
        for key in curve.keyframe_points:
            key.interpolation = "LINEAR"
        scene.frame_set(1)
        bpy.ops.mesh.primitive_cube_add(size=1)
        left = bpy.context.object
        left.name, left.parent = "Left", rail
        left.data.materials.append(material("Enamel", (.25, .5, .75)))
        left.data.materials.append(material("Trim", (.875, .25, .125)))
        left.data.polygons[1].material_index = 1
        right = bpy.data.objects.new("Right", left.data)
        scene.collection.objects.link(right)
        right.parent, right.location.y = rail, 2
        right.material_slots[1].link = "OBJECT"
        right.material_slots[1].material = material("Accent", (.5, .875, .25))
        pair = left.modifiers.new("Pair", "ARRAY")
        pair.count, pair.use_relative_offset, pair.use_constant_offset = 2, False, True
        pair.constant_offset_displace = (2, 0, 0)
        polish = left.modifiers.new("Polish", "SUBSURF")
        polish.levels, polish.render_levels, polish.use_limit_surface = 1, 2, False
        save(mode)

    before = sample(mode)
    # Replace the mesh binding, not the material's color. An accidental
    # object-level override can display identical colors until this edit.
    scene = bpy.context.scene
    scene.frame_set(1)
    scene.objects["Left"].data.materials[0] = material("Repaint", (.5, .25, .125))
    save(mode + "Edit")
    after = sample(mode + "Edit")
    result = dict(build=bpy.app.build_hash.decode(), version=bpy.app.version_string, before=before, after=after)
    (root / (mode + ".json")).write_text(json.dumps(result, allow_nan=False))


def check_library_values(source, returned):
    # Expected assignments are independent of Blender's saved results.
    def data(*names):
        return [["DATA", name] for name in names]

    right = [["OBJECT", name] for name in (None, "Border", None, "Green", None, "Local")]
    check(source["before"] == dict(Left=data("Green", "Local", None, None, "Local", None), Right=right), source)
    check(source["after"] == dict(Left=data(*["Paint"] * 6), Right=right), source)
    for stage, shared in (("before", None), ("after", "Paint")):
        mesh = data(shared, shared or "Local", shared, shared, shared or "Local", shared)
        user = [["OBJECT", name] for name in (None, None, None, None, None, "Local")]
        check(returned[stage] == dict(Left=mesh, Right=user), returned)


def check_authorized(reference, native, root, inventory):
    source, library = root / "Library.blend", root / "Palette.blend"
    package, returned = root / "Authorized.macpoly", root / "LibraryAuthorized.blend"
    flags = ("--accept-losses", "--library-root", root)

    def refused(path, code=3, options=flags):
        native("convert", path, package, *options, code=code)
        check(not package.exists(), "refused library conversion published a package")

    refused(source, 4, ("--library-root", root))
    for path in (b"//../evil.blend", b"/absolute.blend"):
        data = source.read_bytes()
        token = b"//Palette.blend"
        check(data.count(token) == 1 and len(path) == len(token), "unexpected library path layout")
        bad = root / "Invalid.blend"
        bad.write_bytes(data.replace(token, path))
        refused(bad)
    colors = [[.125, .25, .875, 1], [.125, .5, .25, 1], [.875, .125, .25, 1]]
    check(reference("Collision") == colors, "Blender did not author three distinct colors")
    collision = root / "Collision.macpoly"
    native("convert", root / "Collision.blend", collision, *flags)
    items = [json.loads(f.read_text()) for f in (collision / "materials").glob("*.json")]
    by_id = {m["id"]: m for m in items}
    slots = json.loads((collision / "scene.json").read_text())["objects"][0]["materialSlots"]
    check(len(items) == len(set(m["name"] for m in items)) == 3 and by_id[slots[0]]["name"] == "Green", items)
    check([by_id[slot]["baseColorFactor"] for slot in slots] == colors, "mixed up namesakes")
    offline = library.rename(root / "Palette.tmp")
    refused(source)
    library.symlink_to(offline)
    refused(source)
    library.unlink()
    for substitute, code in (("Other.blend", 3), ("Procedural.blend", 4)):
        library.write_bytes((root / substitute).read_bytes())
        refused(source, code)
    offline.replace(library)

    check(json.loads(native("convert", source, package, *flags)) == inventory, "source inventory changed")
    objects = json.loads((package / "scene.json").read_text())["objects"]
    check([o["name"] for o in objects] == ["Left", "Right"] and objects[0]["meshID"] == objects[1]["meshID"],
          "lost mesh sharing")
    values = [json.loads(f.read_text()) for f in (package / "materials").glob("*.json")]
    expected = {"Green": [.125, .5, .25, 1], "Border": [.5, .125, .75, 1], "Local": [.5, .25, .125, 1]}
    check(len(values) == 3 and {v["name"]: v["baseColorFactor"] for v in values} == expected, values)
    ids = {v["name"]: v["id"] for v in values}
    check(objects[0]["materialSlots"] == [ids["Green"], ids["Local"], None, None, ids["Local"], None], objects)
    check(objects[1]["materialSlots"] == [None, ids["Border"], None, ids["Green"], None, ids["Local"]], objects)
    native("save", package, returned, "--accept-losses")
    observed = reference("LibraryAuthorized")
    for stage, paint in (("before", None), ("after", "Paint")):
        defaults = ["Green", "Local", None, None, "Local", None] if not paint else [paint] * 6
        right = [["OBJECT", None], ["OBJECT", "Border"], ["OBJECT", None],
                 ["OBJECT", "Green"], ["OBJECT", None], ["OBJECT", "Local"]]
        check(observed[stage] == dict(Left=[["DATA", n] for n in defaults], Right=right), observed)
    return dict(colors=expected, namesakes=colors, returned=observed, refusals=7)


def check_panel(reference, native, root):
    # Isolate the normal warning from the animation and library disclosures.
    baseline = reference("Panel")
    smooth, split = root / "Smooth.blend", root / "Split.blend"
    check(not json.loads(native("inspect", smooth))["conversionLosses"], "false smooth warning")
    native("convert", smooth, root / "Smooth.macpoly")
    warning, = json.loads(native("inspect", split))["conversionLosses"]
    check(warning.startswith("Mesh Tile has custom split normals."), warning)
    declined = root / "Split.macpoly"
    native("convert", split, declined, code=4)
    check(not declined.exists(), "published custom normal loss without approval")
    source, package = root / "Panel.blend", root / "Panel.macpoly"
    original = source.read_bytes()
    inventory = json.loads(native("inspect", source))
    check(inventory["conversionLosses"].count(warning) == 1, inventory["conversionLosses"])
    native("convert", source, package, "--library-root", root, code=4)
    check(not package.exists(), "published unapproved panel")
    approved = json.loads(native("convert", source, package, "--accept-losses", "--library-root", root))
    check(approved == inventory, "panel inventory changed")
    native("save", package, root / "PanelReturned.blend", "--accept-losses")
    observed = reference("PanelReturned")
    for stage, defaults in (("before", ["Green", "Local", None, None, "Local", None]), ("after", ["Paint"] * 6)):
        expected = dict(Left=[["DATA", n] for n in defaults],
                        Right=[["OBJECT", n] for n in (None, "Border", None, "Green", None, "Local")])
        check(baseline[stage] == observed[stage] == expected, (baseline, observed))
    check(original == source.read_bytes(), "changed panel source")
    return dict(source=baseline, returned=observed, warning=warning, refusedWithoutApproval=True)


def check_hidden(reference, native, root):
    # Assert the intended bindings independently of Blender, then expose DATA,
    # save a separate copy and verify the reopened bindings in each case.
    local, linked = [.125, .25, .875, 1], [.125, .5, .25, 1]

    def expected(default):
        return dict(before=dict(default=default, Left=["OBJECT", local], Right=["OBJECT", None]),
                    after=dict(default=default, Left=["DATA", default], Right=["OBJECT", None]))

    baseline = reference("Hidden")
    check(baseline == expected(linked), baseline)
    source, library = root / "Hidden.blend", root / "Palette.blend"
    original = source.read_bytes()
    inventory = json.loads(native("inspect", source))
    losses = inventory["conversionLosses"]
    warnings = [line for line in losses if line.startswith("Mesh Mask ") and 'slot 1 (DATA) “Green”' in line]
    check(len(warnings) == 1 and "hidden" in warnings[0] and not any(line.startswith("Object ") for line in losses), losses)
    flags = ("--library-root", root)

    def refused(path, code, *options):
        target = root / "Declined.macpoly"
        native("convert", path, target, *options, *flags, code=code)
        check(not target.exists(), "published refused hidden default")

    refused(source, 4)
    for substitute, code in (("Missing", 3), ("Procedural", 4)):
        folder = root / substitute
        folder.mkdir()
        (folder / source.name).write_bytes(original)
        (folder / library.name).write_bytes((root / (substitute + ".blend")).read_bytes())
        refused(folder / source.name, code, "--accept-losses")
    results = dict(losses=losses, refusals=4)
    for mode, options, default in (("HiddenAuthorized", flags, linked),
                                   ("HiddenUngranted", (), None), ("HiddenOffline", (), None)):
        if mode == "HiddenOffline":
            offline = library.rename(root / "Hidden.offline")
            refused(source, 3, "--accept-losses")
            check(json.loads(native("inspect", source)) == inventory, "inspection needed hidden library")
        package = root / (mode + ".macpoly")
        check(json.loads(native("convert", source, package, "--accept-losses", *options)) == inventory, mode)
        scene = json.loads((package / "scene.json").read_text())
        items = [json.loads(p.read_text()) for p in (package / "materials").glob("*.json")]
        colors = {m["id"]: m["baseColorFactor"] for m in items}
        check(len(items) == len(set(m["name"] for m in items)) == (2 if options else 1), items)
        left, right = scene["objects"]
        check(colors[left["materialSlots"][0]] == local and right["materialSlots"] == [None], scene["objects"])
        entry, = scene["blendSlotLinksV1"]
        material, = entry["defaults"]
        check((colors[material] if material else None) == default, entry)
        check(entry["users"] == [dict(id=o["id"], flags="1") for o in (left, right)], entry)
        native("save", package, root / (mode + ".blend"), "--accept-losses")
        observed = reference(mode)
        check(observed == expected(default), observed)
        results[mode] = observed
    check(not library.exists() and source.read_bytes() == original, "changed hidden default sources")
    offline.rename(library)
    return results


def check_library(reference, native, root):
    baseline = reference("Library")
    source, library = root / "Library.blend", root / "Palette.blend"
    package, returned = root / "Library.macpoly", root / "LibraryReturned.blend"
    original, palette = source.read_bytes(), library.read_bytes()
    inventory = json.loads(native("inspect", source))
    authorized = check_authorized(reference, native, root, inventory)
    hidden = check_hidden(reference, native, root)
    panel = check_panel(reference, native, root)
    offline = library.rename(root / "Palette.offline")
    check(json.loads(native("inspect", source)) == inventory, "inspection depends on external library")
    losses = inventory["conversionLosses"]
    missing = [item for item in losses if "unavailable materials" in item]
    check(len(missing) == 2, losses)
    for name, details in (("Left", 'slot 1 (DATA) “Green”'),
                          ("Right", 'slot 2 (OBJECT) “Border”, slot 4 (OBJECT) “Green”')):
        messages = [item for item in missing if item.startswith(f"Object {name}, mesh Tile")]
        check(len(messages) == 1, (name, missing))
        message = messages[0]
        check(message.endswith(details + ".") and message.count("slot ") == details.count("slot "), message)
    changes = [item for item in losses if "Blender export changes" in item]
    check(not changes, changes)
    native("convert", source, package, code=4)
    check(not package.exists(), "published unavailable material assignments without approval")
    check(json.loads(native("convert", source, package, "--accept-losses")) == inventory, "inventory changed")
    # Read the native package before going back through the writer or Blender.
    objects = json.loads((package / "scene.json").read_text())["objects"]
    check([(obj["name"], obj["childOrder"]) for obj in objects] == [("Left", 0), ("Right", 1)], objects)
    check(objects[0]["meshID"] == objects[1]["meshID"], objects)
    materials = [json.loads(path.read_text()) for path in (package / "materials").glob("*.json")]
    check(len(materials) == 1, materials)
    local = materials[0]
    check(local["name"] == "Local" and local["baseColorFactor"] == [.5, .25, .125, 1], local)
    check(objects[0]["materialSlots"] == [None, local["id"], None, None, local["id"], None], objects[0])
    check(objects[1]["materialSlots"] == [None, None, None, None, None, local["id"]], objects[1])
    write = json.loads(native("save", package, returned, "--accept-losses"))
    check((write["objects"], write["meshes"], write["materials"], write["polygons"]) == (2, 1, 1, 6), write)
    observed = reference("LibraryReturned")
    check_library_values(baseline, observed)
    check(source.read_bytes() == original and offline.read_bytes() == palette and not library.exists(),
          "mutated input or recreated missing library")
    return dict(source=baseline, returned=observed, losses=losses, refusedWithoutApproval=True,
                offlineInventoryMatched=True, nativeAssignmentsMatched=True, authorized=authorized, hidden=hidden, panel=panel)


def geometry_refusal(mode):
    if mode == "RestPartial":
        return "Key all three location axes together for editable NLA."
    if mode == "MutedNothingStrip":
        return "Use enabled action strips with Nothing extrapolation"
    if mode == "MutedNothingTrack":
        return "Use enabled, nonempty tracks for editable NLA."
    return geometry_warning(mode)


def geometry_warning(mode):
    if mode == "HalfSpeed":
        return ("Scene “Parade” uses Time Stretching (Old 100, New 200). Conversion retimes motion to display frames "
                "and stops if the timing falls outside the native range or between ticks.")
    if mode == "InexactSpeed":
        return ("Scene “Parade” uses Time Stretching (Old 100, New 300). Conversion cannot preserve this timing. "
                "The saved rate must match Old divided by New exactly. Bake the motion in Blender with equal Old and New values before conversion.")
    if mode in ("MutedHoldCurves", "MutedNothingCurves"):
        return ("Object “Anchor” has muted curves for delta quaternion rotation (delta_rotation_quaternion). "
                "Remove those curves in a Blender copy to keep them disabled.")
    if mode in DELTA_ACTIONS:
        return ("Object “Anchor” has keyed delta quaternion rotation (delta_rotation_quaternion). "
                "Bake delta transforms in Blender before conversion.")
    if mode == "DeltaRotation":
        return "Object “Anchor” uses delta quaternion rotation. Bake delta transforms in Blender before conversion."
    if mode == "LinkedParent":
        return ("Object “Anchor” has linked parent “RemotePanel” from “Palette.blend”. "
                "Conversion cannot import linked parents, even with library access. Make the parent local in Blender first.")
    if mode == "LinkedCollection":
        return ("Object “LocalStand” uses linked collection “RemoteSet” from “Palette.blend”. "
                "Instanced geometry and any custom normals stay in Blender.")
    if mode == "LinkedObject":
        return ("Linked object “RemotePanel” from “Palette.blend” stays in Blender, including any geometry "
                "and custom normals. If it is an armature, library access can copy its rest data.")
    return ("Object “LocalPanel” uses linked mesh “RemoteShape” from “Palette.blend”. "
            "Conversion cannot import linked meshes, even with library access. Make the mesh local in Blender first.")


def check_geometry_losses(mode, losses):
    expected = [] if mode in DISABLED_STRIPS or mode in REST_FRAMES else [geometry_warning(mode)]
    if GEOMETRY_IDS[mode] == "OBRemotePanel" and mode != "LinkedObject":
        expected.append(geometry_warning("LinkedObject"))
    if mode in DELTA_ACTIONS or mode in STRETCH or mode in REST_FRAMES:
        expected.append(next(line for line in losses if line.startswith("Object transform actions ")))
    check(len(losses) == len(expected) + 1 and all(line in losses for line in expected)
          and any(line.startswith("Links remain external.") for line in losses), losses)


def geometry_objects(package, mode):
    objects = json.loads((package / "scene.json").read_text())["objects"]
    expected = {"Anchor": "mesh"}
    if mode == "LinkedCollection":
        expected["LocalStand"] = "empty"
    check(len(objects) == len(expected) and {o["name"]: o["kind"] for o in objects} == expected and
          all(bool(o.get("meshID")) == (o["name"] == "Anchor") for o in objects), objects)
    if mode in REST_FRAMES:
        transform = objects[0]["transform"]
        half = math.sqrt(.5)
        check(transform["translation"] == [0, 0, 0] and math.dist(transform["scale"], (1.5, 3, 2)) < 1e-14 and
              math.dist(transform["rotation"], (0, half, 0, half)) < 1e-6, (mode, transform))
        clips = [json.loads(file.read_text()) for file in (package / "clips").glob("*.json")]
        check(len(clips) == 2, "missing editable strip source")
        active, = [clip for clip in clips if "action" in clip]
        layer, = active["action"]["layers"]
        strip, *others = layer["strips"]
        source, = [clip for clip in clips if clip["id"].lower() == strip["clipID"].lower()]
        fps, last, start, span, count, reverse = REPEATS.get(mode, (24, 9, 3, 8 if mode in JOINS else 12, 1, False))
        check(active["fps"] == source["fps"] == fps, mode)
        def at(frame):
            return round(frame * active["ticksPerSecond"] / fps)
        bounds = (start, start + count * span)
        check([strip[field] for field in ("start", "end", "sourceStart", "sourceEnd")] ==
              [at(f) for f in (*bounds, 1, last)] and
              strip["mix"] == ("add" if mode == "RestAdd" else "replace"), strip)
        check(strip.get("repeatFrameRate") == (fps if fps in (29, 32, 64, 96) else None), strip)
        if mode in REPEATS:
            check(strip["repeats"] == count and strip["reversed"] == reverse, strip)
        if mode in JOINS:
            incoming, = others
            check(layer["preferEndingStrip"] is True and incoming["clipID"] == strip["clipID"] and
                  incoming["start"] == strip["end"] and incoming["end"] == at(19) and
                  incoming["mix"] == ("add" if mode == "JoinAdd" else "replace") and
                  incoming["blendIn"] == (at(1) if mode == "JoinFade" else 0), layer)
        else:
            check(not others and "preferEndingStrip" not in layer, layer)
        channel, = source["channels"]
        check(channel["property"] == "translation" and channel["targetObjectID"].lower() == objects[0]["id"].lower()
              and [(int(key["tick"]), key["value"]) for key in channel["keys"]] ==
              [(at(1), [1, -1, -2]), (at(last), [last, -last, -2 * last])], channel)
    if mode == "HalfSpeed":
        scene = json.loads((package / "scene.json").read_text())
        clip = json.loads(next((package / "clips").glob("*.json")).read_text())
        check((clip["startFrame"], clip["endFrame"], clip["fps"]) == (4, 16, 25), clip)
        curve, = scene["propertyAnimation"]["curves"]
        check(curve["target"]["channel"] == "locationX" and
              curve["target"]["owner"].lower() == objects[0]["id"].lower(), curve)
        ticks = clip["ticksPerSecond"] // 25
        check([(k["tick"], k["value"]["scalar"]["_0"], k["interpolation"]) for k in curve["keys"]]
              == [(ticks, .5, "linear"), (65 * ticks, 32.5, "linear")], curve)
    if mode == "LinkedObject":
        anchor = next(o for o in objects if o["name"] == "Anchor")
        check(anchor["transform"]["rotation"] == [0, 0, 0, 1], "applied an inactive delta rotation")
    return sorted(expected)


def check_geometry(reference, native, root):
    results = {}
    for mode, linked_id in GEOMETRY_IDS.items():
        folder = root / mode
        folder.mkdir()
        expected = reference(mode, folder)
        source, library = folder / (mode + ".blend"), folder / "Palette.blend"
        source_bytes, library_bytes = source.read_bytes(), library.read_bytes()
        inventory = json.loads(native("inspect", source))
        losses = inventory["conversionLosses"]
        check_geometry_losses(mode, losses)
        linked = [r["id"] for r in inventory["resources"] if r["linked"]]
        check(linked == [linked_id], linked)
        converted = None
        package = folder / "Declined.macpoly"
        native("convert", source, package, code=4)
        check(not package.exists(), "published an unapproved linked scene")
        for grant in (True, False):
            if not grant:
                offline = library.rename(folder / "Palette.offline")
                check(json.loads(native("inspect", source)) == inventory, "inspection relied on a library")
            package = folder / ("Authorized.macpoly" if grant else "Offline.macpoly")
            options = ("--library-root", folder) if grant else ()
            if mode not in BLOCKED_GEOMETRY:
                read = json.loads(native("convert", source, package, "--accept-losses", *options))
                check(read == inventory, "inventory changed after conversion")
                converted = geometry_objects(package, mode)
            else:
                native("convert", source, package, "--accept-losses", *options, code=blocked_code(mode))
                check(not package.exists(), f"published a broken {mode} project")
        check(source.read_bytes() == source_bytes and offline.read_bytes() == library_bytes and not library.exists(),
              "linked inputs changed")
        results[mode] = dict(source=expected, losses=losses, offlineInventoryMatched=True,
                             convertedObjects=converted)
    return results


def main():
    script = Path(__file__).resolve()
    parser = argparse.ArgumentParser()
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--cli", type=Path, default=script.parents[2] / ".build/DerivedData/Build/Products/Debug/macpoly")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="shared-slots-", dir=args.output.parent) as temp:
        root = Path(temp).resolve()
        profile = dict(HOME=str(root), TMPDIR=str(root))

        def run(*command, env, code=0):
            result = subprocess.run(command, env=env, text=True, capture_output=True, timeout=120)
            if result.returncode != code:
                raise RuntimeError(f"{command} returned {result.returncode}\n{result.stdout[-1200:]}\n{result.stderr[-1000:]}")
            return result.stdout

        def reference(mode, folder=root):
            run(args.blender, "-b", "--factory-startup", "--disable-autoexec", "--offline-mode", "-t", "1",
                "--python-exit-code", "1", "--python", script, "--", mode, folder,
                env=dict(os.environ, **profile, BLENDER_USER_RESOURCES=str(root / "resources"), OMP_NUM_THREADS="1"))
            return json.loads((folder / (mode + ".json")).read_text())

        def native(*arguments, code=0):
            return run(args.cli.resolve(), "blend", *arguments, env=dict(profile, PATH="/nonexistent"), code=code)

        baseline = reference("Source")
        source, native_doc, returned = root / "Source.blend", root / "Shared.macpoly", root / "Returned.blend"
        original = source.read_bytes()
        read = json.loads(native("convert", source, native_doc, "--accept-losses"))
        native("save", native_doc, returned, code=4)
        check(not returned.exists(), "published without loss approval")
        write = json.loads(native("save", native_doc, returned, "--accept-losses"))
        check((write["objects"], write["meshes"], write["materials"]) == (3, 1, 3), write)
        observed = reference("Returned")
        check(original == source.read_bytes(), "modified source")
        results = {}
        for stage, shared in (("before", "Enamel"), ("after", "Repaint")):
            a, b = baseline[stage], observed[stage]
            expected = dict(Left=[["DATA", shared], ["DATA", "Trim"]], Right=[["DATA", shared], ["OBJECT", "Accent"]])
            check(a["slots"] == expected == b["slots"],
                  (stage, "expected", expected, "returned", b["slots"], "after edit", observed["after"]["slots"]))
            check(a["colors"] == b["colors"] and a["faceSlots"] == b["faceSlots"] == [0, 1, 0, 0, 0, 0],
                  (stage, "material mismatch", a["colors"], b["colors"], b["faceSlots"]))
            check(len(a["vertices"]) == len(b["vertices"]) == 25 * (52 + 8), "missing position samples")
            error = max(math.dist(x, y) for x, y in zip(a["vertices"], b["vertices"]))
            check(error < 1e-5, error)
            results[stage] = dict(slots=b["slots"], positions=len(b["vertices"]), maxErrorMeters=error)
        # No animation, modifiers or unrelated conversion losses in this control.
        links = reference("Links")
        source, native_doc, returned = root / "Links.blend", root / "Links.macpoly", root / "LinksReturned.blend"
        original = source.read_bytes()
        losses = json.loads(native("inspect", source))["conversionLosses"]
        check(not losses, losses)
        converted = json.loads(native("convert", source, native_doc))
        check(converted["conversionLosses"] == losses, "inspection and conversion disagree")
        scene = json.loads((native_doc / "scene.json").read_text())
        left, right = scene["objects"]
        check([left["name"], right["name"]] == ["Left", "Right"], scene["objects"])
        check(scene["blendSlotLinksV1"] == [
            dict(mesh=left["meshID"], defaults=[right["materialSlots"][0], left["materialSlots"][1]],
                 users=[dict(id=left["id"], flags="10"), dict(id=right["id"], flags="01")])
        ], scene["blendSlotLinksV1"])
        native("save", native_doc, returned, "--accept-losses")
        copy = reference("LinksReturned")
        check(original == source.read_bytes(), "mutated material link fixture")
        for stage, paint, trim in (("before", None, None), ("after", "Repaint", "Border")):
            check(links[stage] == dict(Left=[["OBJECT", "Accent"], ["DATA", trim or "Trim"]],
                                       Right=[["DATA", paint or "Enamel"], ["OBJECT", "Trim"]]), links)
            check(copy[stage] == links[stage], copy)
        report = dict(version=baseline["version"], build=baseline["build"], results=results,
                      library=check_library(reference, native, root), geometry=check_geometry(reference, native, root),
                      linkChanges=dict(source=links, returned=copy, losses=losses, refusedWithoutApproval=False),
                      cliSHA256=hashlib.sha256(args.cli.read_bytes()).hexdigest(),
                      refusedWithoutApproval=True, conversionLosses=read["conversionLosses"], saveLosses=write["losses"])
        with args.output.open("x") as output:
            json.dump(report, output, indent=2, allow_nan=False)
            output.write("\n")
        print("Blender", report["version"], results)


if __name__ == "__main__":
    if "--" in sys.argv:
        blender(sys.argv[-2], Path(sys.argv[-1]))
    else:
        main()
