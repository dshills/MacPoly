"""Drop one sheet onto another. See ribbons.swift for the equivalent native scene."""
import bpy
import time

scene = bpy.context.scene
scene.frame_start = 1
scene.frame_end = 19
scene.render.fps = 24
scene.gravity = (0, 0, -9.81)

def layer(base):
    width, depth, nx, ny = (2.4, 0.28, 1, 1) if base else (0.48, 1.8, 1, 1)
    vertices = [((x / nx - 0.5) * width, (y / ny - 0.5) * depth, 0)
                for y in range(ny + 1) for x in range(nx + 1)]
    faces = [(i, i + 1, i + nx + 2, i + nx + 1)
             for y in range(ny) for i in range(y * (nx + 1), y * (nx + 1) + nx)]
    mesh = bpy.data.meshes.new("Grid")
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    ob = bpy.data.objects.new("Canvas" if base else "Silk", mesh)
    scene.collection.objects.link(ob)
    ob.location.z = 0 if base else 0.34
    cloth = ob.modifiers.new("Cloth", 'CLOTH')
    cloth.settings.quality = 8
    cloth.settings.mass = (1 if base else 0.27) / len(vertices)
    cloth.settings.air_damping = 0
    cloth.collision_settings.use_self_collision = False
    cloth.collision_settings.distance_min = 0.01
    if base:
        pins = ob.vertex_groups.new(name="Ends")
        pins.add([i for i, v in enumerate(vertices) if abs(v[0]) > 0.99], 1, 'REPLACE')
        cloth.settings.vertex_group_mass = pins.name
        ob.modifiers.new("Support", 'COLLISION')
        ob.collision.thickness_outer = 0.01
    return ob

print("Blender", bpy.app.version_string)
print("trial ms bottom top centerGap")
for trial in range(11):
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.delete()
    scene.frame_set(1)
    base, silk = layer(True), layer(False)
    bpy.context.view_layer.update()
    start = time.perf_counter()
    for frame in range(1, 20):
        scene.frame_set(frame)
    ms = (time.perf_counter() - start) * 1000
    graph = bpy.context.evaluated_depsgraph_get()
    def coords(obj):
        eval_ob = obj.evaluated_get(graph)
        return [eval_ob.matrix_world @ p.co for p in eval_ob.data.vertices]
    canvas, points = coords(base), coords(silk)

    assert len(canvas) == len(points) == 4
    gap = (sum(p.z for p in points) - sum(p.z for p in canvas)) / 4
    print(trial, ms, min(p.z for p in points), max(p.z for p in points), gap)
