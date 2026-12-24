"""Writes the FBX import fixtures, and measures files that MacPoly's tests write.

  Blender --background --factory-startup --python-exit-code 1 \
      --python Scripts/Parity/fbx_blender.py -- write Fixtures/Parity/fbx
  Blender --background --factory-startup --python-exit-code 1 \
      --python Scripts/Parity/fbx_blender.py -- measure FOLDER

  Blender --background --factory-startup --python-exit-code 1 \
      --python Scripts/Parity/fbx_blender.py -- optics Fixtures/Parity/fbx

"optics" writes cameras and lamps, and where they point at several frames. "write" builds a scene, exports it, and stores the world position of every vertex at
several frames. "measure" imports each .fbx in FOLDER and writes the positions beside it.
All positions are Y up and in metres, which is what MacPoly shows.
"""
import json
import math
import os
import signal
import sys

import bpy
from mathutils import Euler, Matrix, Vector

for number in (signal.SIGSEGV, signal.SIGABRT, signal.SIGBUS):
    signal.signal(number, signal.SIG_DFL)


def clear():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def y_up(p):
    return [round(p.x, 7), round(p.z, 7), round(-p.y, 7)]


def positions():
    graph = bpy.context.evaluated_depsgraph_get()
    result = {}
    for item in bpy.context.scene.objects:
        if item.type != "MESH":
            continue
        shape = item.evaluated_get(graph)
        mesh = shape.to_mesh()
        result[item.name] = [y_up(shape.matrix_world @ v.co) for v in mesh.vertices]
        shape.to_mesh_clear()
    return result


def mesh_object(name, vertices, faces, parent=None):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    item = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(item)
    item.parent = parent
    return item


def box(sx, sy, sz):
    v = [(x * sx, y * sy, z * sz) for x in (-0.5, 0.5) for y in (-0.5, 0.5) for z in (-0.5, 0.5)]
    return v, [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]


def tube(radius, height, sides, rings):
    v = [(radius * math.cos(2 * math.pi * s / sides), radius * math.sin(2 * math.pi * s / sides), height * r / rings)
         for r in range(rings + 1) for s in range(sides)]
    f = [(r * sides + s, r * sides + (s + 1) % sides, (r + 1) * sides + (s + 1) % sides, (r + 1) * sides + s)
         for r in range(rings) for s in range(sides)]
    return v, f


def export(path, **options):
    bpy.ops.export_scene.fbx(filepath=path, use_selection=False, add_leaf_bones=False, path_mode="STRIP", **options)


def save(folder, name, frames, **options):
    values = {}
    for frame in frames:
        bpy.context.scene.frame_set(frame)
        bpy.context.view_layer.update()
        values[str(frame)] = positions()
    bpy.context.scene.frame_set(frames[0])
    export(os.path.join(folder, name + ".fbx"), **options)
    return values


def paint(name, color, metallic, roughness):
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    shader = next(n for n in material.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Metallic"].default_value = metallic
    shader.inputs["Roughness"].default_value = roughness
    return material


def objects_scene(folder):
    """Parented, turned and unevenly scaled objects that move."""
    clear()
    scene = bpy.context.scene
    scene.render.fps = 25
    scene.frame_start, scene.frame_end = 1, 21
    base = mesh_object("Base", *box(2, 1, 0.5))
    base.location, base.rotation_euler, base.scale = (1, 2, 3), Euler((0.3, 0.5, 0.7)), (1, 2, 0.5)
    arm = mesh_object("Arm", *box(0.2, 0.2, 2), parent=base)
    arm.location, arm.rotation_euler = (0.5, 0.25, 1), Euler((0, 0, math.pi / 2))
    tip = mesh_object("Tip", *box(0.4, 0.3, 0.2), parent=arm)
    tip.location, tip.rotation_mode, tip.scale = (0, 0.1, 1.2), "ZXY", (-1, 1, 1.5)
    tip.rotation_euler = Euler((0.2, 0.4, 0.6), "ZXY")
    base.data.materials.append(paint("Red", (0.8, 0.1, 0.05), 0.0, 0.3))
    base.data.materials.append(paint("Steel", (0.4, 0.45, 0.5), 1.0, 0.6))
    for i, face in enumerate(base.data.polygons):
        face.material_index = i % 2
    colors = base.data.color_attributes.new("Tint", "FLOAT_COLOR", "CORNER")
    for i, item in enumerate(colors.data):
        item.color = (i / 24, 0.5, 1 - i / 24, 1)
    for name, offset in (("First", 0.0), ("Second", 0.25)):
        layer = base.data.uv_layers.new(name=name)
        for i, item in enumerate(layer.data):
            item.uv = (offset + (i % 4) / 8, (i // 4) / 8)
    for frame, turn, x in ((1, 0, 1), (11, 2.5, 2), (21, 5.5, 0)):
        base.rotation_euler = Euler((0.3, 0.5, 0.7 + turn))
        base.location.x = x
        base.keyframe_insert("rotation_euler", frame=frame)
        base.keyframe_insert("location", frame=frame)
    for frame, angle in ((1, 0.2), (21, 2.8)):
        tip.rotation_euler.x = angle
        tip.keyframe_insert("rotation_euler", frame=frame)
    return save(folder, "objects", (1, 6, 11, 16, 21), bake_anim_simplify_factor=0, bake_anim_use_all_actions=False, bake_anim_use_nla_strips=False)


def rig_scene(folder):
    """A turned armature with a skinned, shaped tube and two actions."""
    clear()
    scene = bpy.context.scene
    scene.render.fps = 30
    scene.frame_start, scene.frame_end = 1, 21
    data = bpy.data.armatures.new("Bones")
    rig = bpy.data.objects.new("Crane", data)
    bpy.context.collection.objects.link(rig)
    rig.location, rig.rotation_euler = (0.5, -0.3, 0.2), Euler((0.2, 0.1, 0.8))
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.mode_set(mode="EDIT")
    previous = None
    for i, name in enumerate(("Lower", "Middle", "Upper")):
        bone = data.edit_bones.new(name)
        bone.head, bone.tail, bone.roll = (0.05 * i, 0, 0.7 * i), (0.05 * (i + 1), 0, 0.7 * (i + 1)), 0.4 * i
        bone.parent = previous
        previous = bone
    bpy.ops.object.mode_set(mode="OBJECT")
    tube_item = mesh_object("Boom", *tube(0.15, 2.1, 10, 9), parent=rig)
    tube_item.location, tube_item.rotation_euler, tube_item.scale = (0.02, 0.01, 0), Euler((0, 0, 0.5)), (1, 1.3, 1)
    groups = [tube_item.vertex_groups.new(name=n) for n in ("Lower", "Middle", "Upper")]
    for v in tube_item.data.vertices:
        t = v.co.z / 0.7 - 0.5
        for i, group in enumerate(groups):
            weight = max(0.0, 1 - abs(t - i)) if 0 < t < 2 else float(i == (0 if t <= 0 else 2))
            if weight > 0:
                group.add([v.index], weight, "REPLACE")
    tube_item.modifiers.new("Armature", "ARMATURE").object = rig
    tube_item.shape_key_add(name="Basis")
    bulge = tube_item.shape_key_add(name="Bulge")
    for i, v in enumerate(tube_item.data.vertices):
        if 0.6 < v.co.z < 1.5:
            bulge.data[i].co = Vector((v.co.x * 1.8, v.co.y * 1.8, v.co.z))
    lean = tube_item.shape_key_add(name="Lean")
    for i, v in enumerate(tube_item.data.vertices):
        if v.co.z > 1.9:
            lean.data[i].co = v.co + Vector((0.3, 0, 0.1))
    lean.value = 0.25
    for frame, value in ((1, 0), (11, 1), (21, 0.5)):
        bulge.value = value
        bulge.keyframe_insert("value", frame=frame)
    rig.animation_data_create()
    for name, turns in (("Bend", ((1, 0), (11, 1.2), (21, -0.8))), ("Twist", ((1, 0.3), (21, 2.2)))):
        rig.animation_data.action = bpy.data.actions.new(name)
        rig.animation_data.action.use_fake_user = True
        for i, bone in enumerate(rig.pose.bones):
            bone.rotation_mode = "XYZ"
            for frame, angle in turns:
                bone.rotation_euler = (angle * 0.5, 0, angle * 0.2) if name == "Bend" else (0, angle, 0.1 * i)
                bone.keyframe_insert("rotation_euler", frame=frame)
    result = {}
    for name in ("Bend", "Twist"):
        action = bpy.data.actions[name]
        rig.animation_data.action = action
        if hasattr(rig.animation_data, "action_slot") and action.slots:
            rig.animation_data.action_slot = action.slots[0]
        result[name] = save(folder, "rig", (1, 6, 11, 16, 21), bake_anim_simplify_factor=0, bake_anim_use_nla_strips=False,
                            bake_anim_use_all_actions=True)
    return result


def optics_scene(folder):
    """Moving cameras and lamps, one of them inside another object."""
    clear()
    scene = bpy.context.scene
    scene.render.fps = 24
    scene.frame_start, scene.frame_end = 1, 21
    dolly = mesh_object("Dolly", *box(1, 1, 1))
    dolly.location, dolly.rotation_euler = (2, 1, 0.5), Euler((0.2, 0.3, 0.4))
    items = {}

    def add(name, data, parent=None):
        item = bpy.data.objects.new(name, data)
        scene.collection.objects.link(item)
        item.parent = parent
        items[name] = item
        return item

    lens = bpy.data.cameras.new("Zoom")
    lens.lens, lens.sensor_width, lens.clip_start, lens.clip_end = 35, 24, 0.2, 250
    zoom = add("Zoom", lens, dolly)
    zoom.location, zoom.rotation_euler = (0, -3, 1), Euler((1.2, 0.1, 0.2))
    plan = bpy.data.cameras.new("Plan")
    plan.type, plan.ortho_scale = "ORTHO", 7
    add("Plan", plan).location = (0, 0, 9)
    for name, kind in (("Bulb", "POINT"), ("Sun", "SUN"), ("Beam", "SPOT"), ("Panel", "AREA")):
        lamp = bpy.data.lights.new(name, kind)
        lamp.color, lamp.energy = (1, 0.5, 0.25), 2 if kind == "SUN" else 150
        if kind == "SPOT":
            lamp.spot_size, lamp.spot_blend = math.radians(50), 0.2
        item = add(name, lamp)
        item.location, item.rotation_euler = (1, len(items), 3), Euler((0.4, 0.2 * len(items), 0.6))
    for frame, x, focal in ((1, 0, 35), (11, 2, 70), (21, -1, 50)):
        zoom.location.x, zoom.rotation_euler.z, lens.lens = x, 0.2 + x, focal
        zoom.keyframe_insert("location", frame=frame)
        zoom.keyframe_insert("rotation_euler", frame=frame)
        lens.keyframe_insert("lens", frame=frame)
        items["Beam"].rotation_euler.y = 0.5 * x
        items["Beam"].keyframe_insert("rotation_euler", frame=frame)
    result = {}
    for frame in (1, 6, 11, 16, 21):
        scene.frame_set(frame)
        bpy.context.view_layer.update()
        result[str(frame)] = {}
        for name, item in items.items():
            place = item.matrix_world
            result[str(frame)][name] = {"position": y_up(place.translation), "forward": y_up(-place.col[2].to_3d()), "up": y_up(place.col[1].to_3d()),
                                        "lens": lens.lens * 36 / lens.sensor_width if name == "Zoom" else 0}
    scene.frame_set(1)
    export(os.path.join(folder, "optics.fbx"), bake_anim_simplify_factor=0, bake_anim_use_all_actions=False, bake_anim_use_nla_strips=False)
    with open(os.path.join(folder, "optics.json"), "w") as out:
        json.dump(result, out, separators=(",", ":"))


def measure(folder):
    for name in sorted(os.listdir(folder)):
        if not name.endswith(".fbx"):
            continue
        clear()
        bpy.ops.import_scene.fbx(filepath=os.path.join(folder, name), use_anim=True)
        bpy.context.view_layer.update()
        with open(os.path.join(folder, name[:-4] + ".json"), "w") as out:
            json.dump(positions(), out)
        print("measured", name)


def main():
    command, folder = sys.argv[sys.argv.index("--") + 1:]
    if command == "measure":
        return measure(folder)
    os.makedirs(folder, exist_ok=True)
    if command == "optics":
        return optics_scene(folder)
    expected = {"objects": objects_scene(folder), "rig": rig_scene(folder)}
    with open(os.path.join(folder, "expected.json"), "w") as out:
        json.dump(expected, out, separators=(",", ":"))
    print("wrote", folder)


main()
