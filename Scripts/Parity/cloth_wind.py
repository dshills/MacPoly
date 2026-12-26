"""Blender -b --factory-startup -P Scripts/Parity/cloth_wind.py
Free square under uniform normal wind. Compare planarity, not wind units.
"""
from time import perf_counter
from statistics import median
import bpy
n = 12
points = [(i/n-.5, .5-j/n, 0) for j in range(n+1) for i in range(n+1)]
faces = [(a, a+n+1, a+n+2, a+1) for j in range(n) for i in range(n) for a in [j*(n+1)+i]]
times = []
for trial in range(3):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 24
    scene.gravity = (0, 0, -9.81)
    mesh = bpy.data.meshes.new('Sheet')
    mesh.from_pydata(points, [], faces)
    obj = bpy.data.objects.new('Silk', mesh)
    scene.collection.objects.link(obj)
    mod = obj.modifiers.new('Fabric', 'CLOTH')
    mod.collision_settings.use_collision = False
    mod.settings.mass = .1/len(points)
    mod.settings.quality = 4
    bpy.ops.object.effector_add(type='WIND', location=(0, 0, -1))
    wind = bpy.context.object.field
    wind.strength = 6
    wind.flow = 0
    wind.falloff_power = 0
    scene.frame_set(1)
    start = perf_counter()
    for f in range(2, 14):
        scene.frame_set(f)
        evaluated = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
    times.append(perf_counter() - start)
    z = [v.co.z for v in evaluated.data.vertices]
print("CLOTH median", median(times), "spread", max(z)-min(z), "mean", sum(z)/len(z))
