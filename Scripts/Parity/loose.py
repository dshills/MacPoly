"""Blender selection controls for Delete Loose Selected. Run with --factory-startup in background."""
import bpy
from pathlib import Path
import json
import sys

results = {}
for domain,selected in [("VERT",{0,1,9}),("FACE",{0,1}),("EDGE",{10})]:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    m = bpy.data.meshes.new("Fixture")
    points = [(0,0,0),(1,0,0),(0,1,0),(2,0,0),(3,0,0),(3,1,0),(2,1,0),(4,0,0),(4,1,0),
              (6,0,0),(7,0,0)]
    edges = []
    if domain == "EDGE":
        points += [(8,0,0),(9,0,0)]
        edges = [(9,10),(11,12)]
    m.from_pydata(points,edges,[(0,1,2),(3,4,5,6),(4,7,8,5)])
    obj = bpy.data.objects.new("Cleanup",m)
    bpy.context.scene.collection.objects.link(obj)
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type=domain)
    bpy.ops.mesh.select_all(action="DESELECT")
    bpy.ops.object.mode_set(mode="OBJECT")
    for component in {"VERT":m.vertices,"EDGE":m.edges,"FACE":m.polygons}[domain]:
        component.select = (set(component.vertices[:]) == {9,10}) if domain == "EDGE" else component.index in selected
    bpy.ops.object.mode_set(mode="EDIT")
    assert bpy.ops.mesh.delete_loose(use_verts=True,use_edges=True,use_faces=domain=="FACE") == {"FINISHED"}
    bpy.ops.object.mode_set(mode="OBJECT")
    results[domain] = [len(m.vertices),len(m.edges),len(m.polygons)]
print(results)
Path(sys.argv[-1]).write_text(json.dumps(results,sort_keys=True)+"\n")
