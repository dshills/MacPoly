"""Check exported game assets with Blender's own importers.

1. MACPOLY_ASSET_DIR=<dir> xcrun xctest PolyExchangeTests.xctest   (writes the fixtures)
2. Blender --background --factory-startup --python-exit-code 1 --python game_assets_blender.py -- <dir>

Expected values are derived from the fixtures' authored numbers, not from MacPoly's readers.

A crash inside Blender ends the process with the signal number as its exit code and
no system dialog. Treat 4, 6, 8, 10 or 11 as a failed check of the exported file.
"""
import ctypes

libc = ctypes.CDLL(None)
libc.signal.argtypes = [ctypes.c_int, ctypes.c_void_p]
libc.signal.restype = ctypes.c_void_p
for number in (4, 6, 8, 10, 11):
    libc.signal(number, ctypes.cast(libc._exit, ctypes.c_void_p))

import json
import math
import sys
from pathlib import Path

import bpy
from mathutils.kdtree import KDTree

folder = Path(sys.argv[sys.argv.index("--") + 1])
checks = 0


def close(actual, expected, what, tolerance=1e-3):
    global checks
    checks += 1
    limit = tolerance * max(1.0, abs(expected))
    assert abs(actual - expected) <= limit, f"{what}: {actual} is not {expected}"


def vector(actual, expected, what, tolerance=1e-3):
    for axis, a, b in zip("xyz", actual, expected):
        close(a, b, f"{what}.{axis}", tolerance)


def fresh():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def lights():
    fresh()
    bpy.ops.import_scene.gltf(filepath=str(folder / "lights.glb"))
    sun, bulb, lamp = (bpy.data.objects[n] for n in ("Sun", "Bulb", "Lamp"))
    assert [o.data.type for o in (sun, bulb, lamp)] == ["SUN", "POINT", "SPOT"]
    # Blender is Z up: (x, y, z) arrives as (x, -z, y).
    vector(bulb.matrix_world.translation, (1, -3, 2), "bulb position")
    vector(-sun.matrix_world.col[2].xyz, (0, 0, -1), "sun direction")
    close(sun.data.energy, 1366 / 683, "sun W/m2")
    close(bulb.data.energy, 100 * 4 * math.pi / 683, "bulb W")
    vector(bulb.data.color, (1, 0.5, 0.25), "bulb color")
    close(lamp.data.energy, 50 * 4 * math.pi / 683, "lamp W")
    close(lamp.data.spot_size, math.pi / 2, "lamp full cone")
    close(lamp.data.spot_blend, 1 - 20 / 45, "lamp blend")

    fresh()
    bpy.ops.import_scene.gltf(filepath=str(folder / "lights_calibrated.glb"))
    # Watts must come back as the same watts.
    close(bpy.data.objects["Sun"].data.energy, 100, "calibrated sun W/m2")
    close(bpy.data.objects["Bulb"].data.energy, 100, "calibrated bulb W")



def world_bounds(obj):
    points = [obj.matrix_world @ v.co for v in obj.data.vertices]
    return [min(p[i] for p in points) for i in range(3)], [max(p[i] for p in points) for i in range(3)]


def prop_glb():
    """Blender ignores MSFT_lod and OMI physics. It loads nodes outside the scene too, so
    every level appears, and all of them must line up."""
    fresh()
    bpy.ops.import_scene.gltf(filepath=str(folder / "prop-gltf.glb"))
    scene = {o.name for o in bpy.context.scene.objects if o.type == "MESH"}
    assert scene == {"Crate_LOD0", "Crate_LOD1", "Crate_LOD2"}, scene
    low, high = world_bounds(bpy.data.objects["Crate_LOD0"])
    vector(low, (0, -4, 1), "LOD0 low")
    vector(high, (2, -2, 3), "LOD0 high")
    # Lower levels are relative to the asset node, which is their parent or sibling in an engine.
    low, high = world_bounds(bpy.data.objects["Crate_LOD1"])
    vector(low, (-1, -1, -1), "LOD1 low", 0.05)
    vector(high, (1, 1, 1), "LOD1 high", 0.05)

    fresh()
    bpy.ops.import_scene.gltf(filepath=str(folder / "prop-unreal.glb"))
    low, high = world_bounds(bpy.data.objects["UBX_Crate_LOD0_00"])
    # 1 x 2 x 3 m, rolled a quarter turn about Z and yawed about Y: 3 x 1 x 2 in MacPoly axes.
    vector(low, (1 - 1.5, -3 - 1, 2.5 - 0.5), "box low")
    vector(high, (1 + 1.5, -3 + 1, 2.5 + 0.5), "box high")



IMPORTERS = {
    "native": lambda path: bpy.ops.wm.fbx_import(filepath=path),
    "add-on": lambda path: bpy.ops.import_scene.fbx(filepath=path),
}


def load_fbx(importer, name):
    fresh()
    if importer == "add-on":
        bpy.ops.preferences.addon_enable(module="io_scene_fbx")
    IMPORTERS[importer](str(folder / name))
    bpy.context.view_layer.update()


def prop_fbx(importer):
    load_fbx(importer, "prop-unreal.fbx")
    names = {o.name for o in bpy.data.objects}
    assert names == {"Crate", "Crate_LOD0", "Crate_LOD1", "Crate_LOD2", "UBX_Crate_LOD0_00", "USP_Crate_LOD0_01",
                     "UCP_Crate_LOD0_02", "UCX_Crate_LOD0_03", "UCX_Crate_LOD0_04"}, names
    for name in ("Crate_LOD0", "Crate_LOD1", "Crate_LOD2"):
        obj = bpy.data.objects[name]
        assert obj.parent.name == "Crate", (name, obj.parent)
        low, high = world_bounds(obj)
        vector(low, (0, -4, 1), f"{importer} {name} low", 0.1 if name[-1] != "0" else 1e-3)
        vector(high, (2, -2, 3), f"{importer} {name} high", 0.1 if name[-1] != "0" else 1e-3)
    counts = [len(bpy.data.objects[f"Crate_LOD{i}"].data.polygons) for i in range(3)]
    assert 0.45 < counts[1] / counts[0] < 0.55 and 0.15 < counts[2] / counts[0] < 0.25, counts
    low, high = world_bounds(bpy.data.objects["UBX_Crate_LOD0_00"])
    vector(low, (-0.5, -4, 2), f"{importer} box low")
    vector(high, (2.5, -2, 3), f"{importer} box high")
    assert bpy.data.objects["UBX_Crate_LOD0_00"].parent is None


def arm_fbx(importer):
    load_fbx(importer, "arm-unreal.fbx")
    rig, = [o for o in bpy.data.objects if o.type == "ARMATURE"]
    bones = rig.data.bones
    assert bones["Lower"].parent.name == "Upper" and bones["End"].parent.name == "Lower"
    heads = {b.name: rig.matrix_world @ b.head_local for b in bones}
    vector(heads["Upper"], (0, 0, 0), f"{importer} upper head")
    vector(heads["Lower"], (0, 0, 1), f"{importer} lower head")
    vector(heads["End"], (0, 0, 2), f"{importer} end head")

    for name in ("Arm_LOD0", "Arm_LOD1"):
        arm = bpy.data.objects[name]
        assert [m.type for m in arm.modifiers] == ["ARMATURE"], (name, list(arm.modifiers))
        groups = {g.index: g.name for g in arm.vertex_groups}
        for v in arm.data.vertices:
            height = (arm.matrix_world @ v.co).z
            weights = {groups[g.group]: g.weight for g in v.groups}
            lower = min(1, max(0, height - 0.5))
            close(weights.get("Lower", 0), lower, f"{importer} {name} weight at {height}", 1e-3 if name[-1] == "0" else 0.12)
            close(sum(weights.values()), 1, f"{importer} {name} weight sum")
        key = arm.data.shape_keys.key_blocks["Flex"]
        basis = arm.data.shape_keys.key_blocks[0]
        top = max(range(len(basis.data)), key=lambda i: (arm.matrix_world @ basis.data[i].co).z)
        offset = arm.matrix_world.to_3x3() @ (key.data[top].co - basis.data[top].co)
        # +Z in MacPoly is -Y in Blender.
        vector(offset, (0, -0.5, 0), f"{importer} {name} flex offset")

    action = rig.animation_data.action
    first, last = action.frame_range
    close(last - first, 12, f"{importer} frames")
    assert bpy.context.scene.render.fps == 24, bpy.context.scene.render.fps
    for step in (0, 6, 12):
        bpy.context.scene.frame_set(int(round(first)) + step)
        bpy.context.view_layer.update()
        angle = math.radians(90 * step / 12)
        tip = rig.matrix_world @ rig.pose.bones["End"].head
        vector(tip, (-math.sin(angle), 0, 1 + math.cos(angle)), f"{importer} tip at {step}")
        key = bpy.data.objects["Arm_LOD0"].data.shape_keys.key_blocks["Flex"]
        close(key.value, step / 12, f"{importer} flex at {step}")
    # Last frame: the deformed mesh itself follows bone and shape. The cap's rim moves 0.5 toward -Y.
    evaluated = bpy.data.objects["Arm_LOD0"].evaluated_get(bpy.context.evaluated_depsgraph_get())
    points = [evaluated.matrix_world @ v.co for v in evaluated.data.vertices]
    close(min(p.x for p in points), -1, f"{importer} deformed reach")
    cap = [p for p in points if p.x < -0.999]
    close(sum(p.y for p in cap) / len(cap), -0.5, f"{importer} deformed flex")


def paint_fbx(importer):
    load_fbx(importer, "paint.fbx")
    obj, = [o for o in bpy.data.objects if o.type == "MESH"]
    mesh = obj.data
    assert [m.name for m in mesh.materials] == ["Orange", "Checks"], list(mesh.materials)
    # Slot 0 faces Blender's -Y. Slot 1 faces +X.
    for face in mesh.polygons:
        normal = obj.matrix_world.to_3x3() @ face.normal
        vector(normal.normalized(), (0, -1, 0) if face.material_index == 0 else (1, 0, 0), f"{importer} slot {face.material_index}")
        for loop in face.loop_indices:
            corner = (obj.matrix_world.to_3x3().inverted().transposed() @ mesh.corner_normals[loop].vector).normalized()
            vector(corner, normal.normalized(), f"{importer} corner normal")
            place = obj.matrix_world @ mesh.vertices[mesh.loops[loop].vertex_index].co
            u, v = mesh.uv_layers[0].data[loop].uv
            # The authored map covers the top half of the image, which is V 0.5 to 1 in Blender.
            close(u, place.x if face.material_index == 0 else place.y, f"{importer} u")
            close(v, 0.5 + place.z / 2, f"{importer} v")
    shader = next(n for n in mesh.materials[0].node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    vector(shader.inputs["Base Color"].default_value[:3], (0.8, 0.4, 0.1), f"{importer} color")
    if importer == "add-on":
        # Phong has no metallic value. Only the add-on reads it from the reflection factor.
        close(shader.inputs["Metallic"].default_value, 0.25, "metallic")
    close(shader.inputs["Roughness"].default_value, 0.4, f"{importer} roughness", 0.01)
    image = next(n.image for n in mesh.materials[1].node_tree.nodes if n.type == "TEX_IMAGE")
    assert tuple(image.size) == (2, 2), "embedded texture"
    # Bottom left pixel of the picture is blue.
    vector(image.pixels[:3], (0, 0, 1), f"{importer} texel")



def motion_fbx(importer):
    """Every vertex must land where MacPoly draws it, through both the skin and the object hierarchy."""
    load_fbx(importer, "motion.fbx")
    assert len(bpy.data.actions) >= 2, list(bpy.data.actions)
    drive = {o: a for o in bpy.data.objects for a in bpy.data.actions
             if "Drive" in a.name and o.animation_data and (o.name in a.name or len(bpy.data.actions) == 2)}
    for obj, action in drive.items():
        obj.animation_data.action = action
        if action.slots and not obj.animation_data.action_slot:
            obj.animation_data.action_slot = action.slots[0]
    start = min(int(round(a.frame_range[0])) for a in bpy.data.actions)
    worst = 0
    for frame, objects in json.loads((folder / "motion.json").read_text()).items():
        bpy.context.scene.frame_set(start + int(frame))
        graph = bpy.context.evaluated_depsgraph_get()
        for name, expected in objects.items():
            obj = bpy.data.objects[name].evaluated_get(graph)
            tree = KDTree(len(obj.data.vertices))
            for i, v in enumerate(obj.data.vertices):
                tree.insert(obj.matrix_world @ v.co, i)
            tree.balance()
            authored = KDTree(len(expected))
            for i, (x, y, z) in enumerate(expected):
                authored.insert((x, -z, y), i)
                worst = max(worst, tree.find((x, -z, y))[2])
            authored.balance()
            for v in obj.data.vertices:
                worst = max(worst, authored.find(obj.matrix_world @ v.co)[2])
        close(worst, 0, f"{importer} {name} motion at frame {frame}", 2e-3)
    print(f"{importer} motion error {worst * 1000:.4f} mm")


lights()
prop_glb()
for importer in IMPORTERS:
    prop_fbx(importer)
    arm_fbx(importer)
    paint_fbx(importer)
    motion_fbx(importer)
print(f"GAME ASSETS OK {checks} checks in Blender {bpy.app.version_string}")
