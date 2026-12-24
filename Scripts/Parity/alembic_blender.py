"""Writes Alembic fixtures and the world positions of their points at several frames.

Blender --background --factory-startup --python-exit-code 1 --python Scripts/Parity/alembic_blender.py -- motion Fixtures/Parity/alembic
Blender --background --factory-startup --python-exit-code 1 --python Scripts/Parity/alembic_blender.py -- measure file.abc result.json 0 7 24
"""
import json
import math
import os
import sys

import bpy
from mathutils import Matrix

UP = Matrix(((1, 0, 0), (0, 0, 1), (0, -1, 0)))


def place(vector):
    return [round(v, 7) for v in UP @ vector]


def measured(frames):
    """Points, cameras and curves in metres with Y up."""
    scene, result = bpy.context.scene, {}
    for frame in frames:
        scene.frame_set(int(frame), subframe=frame % 1)
        graph, found = bpy.context.evaluated_depsgraph_get(), []
        for item in sorted(scene.objects, key=lambda o: o.name):
            shown = item.evaluated_get(graph)
            entry = {"name": item.name, "type": item.type}
            if item.type == "MESH":
                mesh = shown.to_mesh()
                entry["points"] = [c for v in mesh.vertices for c in place(shown.matrix_world @ v.co)]
                entry["faces"] = [len(p.vertices) for p in mesh.polygons]
                # The way the first face looks tells whether the winding is right.
                entry["normal"] = place((shown.matrix_world.to_3x3().inverted().transposed() @ mesh.polygons[0].normal).normalized()) if mesh.polygons else []
                shown.to_mesh_clear()
            elif item.type == "CAMERA":
                entry["points"] = place(shown.matrix_world.translation)
                entry["looks"] = place(shown.matrix_world.to_3x3().normalized() @ __import__("mathutils").Vector((0, 0, -1)))
                entry["lens"], entry["sensor"] = shown.data.lens, shown.data.sensor_width
            else:
                entry["points"] = place(shown.matrix_world.translation)
            found.append(entry)
        result[str(frame)] = found
    return result


def motion(folder):
    """A parent that moves, a mesh whose points move, a mesh that gains points, a zooming camera, curves and a subdivided mesh."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.frame_start, scene.frame_end, scene.render.fps = 1, 25, 24

    def add(name, data, parent=None):
        item = bpy.data.objects.new(name, data)
        item.parent = parent
        scene.collection.objects.link(item)
        return item

    def keys(item, path, values):
        for frame, value in values.items():
            setattr(item, path, value)
            item.keyframe_insert(path, frame=frame)

    def mesh(name, points, faces):
        data = bpy.data.meshes.new(name)
        data.from_pydata(points, [], faces)
        layer = data.uv_layers.new(name="UVMap")
        for loop in data.loops:
            co = data.vertices[loop.vertex_index].co
            layer.data[loop.index].uv = (co.x * 0.5 + 0.5, co.y * 0.5 + 0.5)
        return data

    cube = [(x, y, z) for x in (-0.5, 0.5) for y in (-0.5, 0.5) for z in (-0.5, 0.5)]
    sides = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
    cart = add("Cart", None)
    keys(cart, "location", {1: (0, 0, 0), 13: (3, 1, 0), 25: (4, 0, 2)})
    keys(cart, "rotation_euler", {1: (0, 0, 0), 25: (0.4, 0.2, 2.5)})
    box = add("Box", mesh("Box", cube, sides), cart)
    box.location = (0, 0, 1)
    keys(box, "scale", {1: (1, 1, 1), 25: (2, 1, 0.5)})

    grid = [(x / 4 - 1, y / 4 - 1, 0) for y in range(9) for x in range(9)]
    flag = add("Flag", mesh("Flag", grid, [(y * 9 + x, y * 9 + x + 1, y * 9 + x + 10, y * 9 + x + 9) for y in range(8) for x in range(8)]))
    flag.location = (0, 5, 0)
    flag.shape_key_add(name="Basis")
    for number in (1, 2):
        key = flag.shape_key_add(name="Wave%d" % number)
        for i, (x, y, _) in enumerate(grid):
            key.data[i].co.z = math.sin(x * 3 * number + y) * 0.4
        for frame, value in ((1, 0), (13 if number == 1 else 19, 1), (25, 0.2)):
            key.value = value
            key.keyframe_insert("value", frame=frame)

    # Its number of points changes on the way.
    grow = add("Grow", mesh("Grow", cube, sides))
    grow.location = (5, 0, 0)
    array = grow.modifiers.new("Array", "ARRAY")
    for frame, count in ((1, 1), (25, 4)):
        array.count = count
        array.keyframe_insert("count", frame=frame)

    ball = add("Ball", mesh("Ball", cube, sides))
    ball.location = (-4, 0, 0)
    ball.modifiers.new("Smooth", "SUBSURF")

    lens = add("Lens", bpy.data.cameras.new("Lens"), cart)
    lens.location, lens.rotation_euler = (0, -4, 1), (1.4, 0, 0.1)
    keys(lens.data, "lens", {1: 24, 25: 60})

    path = bpy.data.curves.new("Path", "CURVE")
    path.dimensions = "3D"
    line = path.splines.new("POLY")
    line.points.add(4)
    for i, point in enumerate(line.points):
        point.co = (i * 0.5, math.sin(i), i * 0.2, 1)
    add("Path", path).location = (0, -5, 0)

    file = os.path.join(folder, "motion.abc")
    bpy.ops.wm.alembic_export(filepath=file, start=1, end=25, as_background_job=False, subdiv_schema=True, export_hair=False, export_particles=False)
    with open(os.path.join(folder, "motion.json"), "w") as out:
        json.dump(measured((1, 7, 13, 20, 25)), out, separators=(",", ":"))


def measure(file, target, *frames):
    """What another program sees in a file."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = 24
    bpy.ops.wm.alembic_import(filepath=file, as_background_job=False)
    with open(target, "w") as out:
        json.dump(measured([float(f) for f in frames]), out, separators=(",", ":"))


arguments = sys.argv[sys.argv.index("--") + 1:]
{"motion": motion, "measure": measure}[arguments[0]](*[os.path.abspath(a) if os.sep in a or "." in a and not a.replace(".", "").isdigit() else a for a in arguments[1:]])
