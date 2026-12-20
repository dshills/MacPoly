"""Verify the editable .blend, using Blender's evaluated transforms and polygon BVHs."""
import bpy
import json
import math
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from pathlib import Path
import sys

scene = bpy.context.scene
assert (scene.frame_start,scene.frame_end,scene.render.fps) == (0,143,24)
sun = scene.objects["Sun · 24"]
ring = scene.objects["Ring · 60"]
planets = [scene.objects[f"Planet {i} · 18"] for i in range(3)]
assert all(item.parent == scene.objects["Carrier"] for item in planets)

def tree(obj):
    matrix = obj.matrix_world
    mesh = obj.data
    return BVHTree.FromPolygons([matrix @ v.co for v in mesh.vertices], [p.vertices[:] for p in mesh.polygons])

def point(r,a,z):
    return Vector((r*math.cos(a),-z,r*math.sin(a)))

basis = Vector((1,0,0))
error = 0
pairs = 0
outer = tree(ring)
for step in range(287):
    scene.frame_set(step//2,subframe=(step%2)/2)
    core = tree(sun)
    spin = math.tau*1.75*step/288
    orbit = spin*2/7
    rotation = math.pi/18 - 2*spin/3
    error = max(error, (sun.matrix_world.to_3x3() @ basis-point(1,spin,0)).length)
    for i,p in enumerate(planets):
        matrix = p.matrix_world
        error = max(error,(matrix.translation-point(2.1,orbit+i*math.tau/3,0.23)).length,
                    (matrix.to_3x3() @ basis-point(1,rotation,0)).length)
        other = tree(p)
        for geo,name in ((core,"sun"),(outer,"ring")):
            overlaps = other.overlap(geo)
            assert not overlaps, (step,p.name,name,len(overlaps))
            pairs += 1
assert error < 2e-5, error
result = dict(build=bpy.app.build_hash.decode(),fps=scene.render.fps,frameCount=144,checks=287,
              pairs=pairs,intersections=0,maxPoseResidual=error)
print(result)
Path(sys.argv[-1]).write_text(json.dumps(result,indent=2,sort_keys=True)+"\n")
