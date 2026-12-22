"""Independent Blender shading oracle. Used in --background mode by blend_shading.sh."""
import bpy
import json
from pathlib import Path
import sys

folder = Path(sys.argv[-1]).resolve()
author = not bpy.data.filepath
if author:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    for i,name in enumerate(("Flat","Smooth","Mixed")):
        bpy.ops.mesh.primitive_cube_add(location=(3*i,0,0))
        obj = bpy.context.object
        obj.name = name
        mesh = obj.data
        mesh.name = name
        if i > 0:
            bpy.ops.object.shade_smooth()
        if i == 2:
            for face in mesh.polygons:
                face.use_smooth = face.index % 2 == 0
            for edge in mesh.edges:
                edge.use_edge_sharp = edge.index in (0,3,6)
                edge.use_seam = edge.index in (1,3,7)
            mesh.attributes.new("crease_edge", "FLOAT", "EDGE")
            for j in (0,3,9):
                mesh.attributes["crease_edge"].data[j].value = 1.0
            for j,weight in ((2,0.375),(5,0.65),(8,0.93)):
                mesh.attributes["crease_edge"].data[j].value = weight
            mesh.uv_layers.new(name="Decal")
            for layer in mesh.uv_layers:
                layer.pin_ensure()
            mesh.attributes[".pn.UVMap"].data[1].value = True
            mesh.attributes[".pn.Decal"].data[4].value = True
            mesh.uv_layers.active_index = 1
            mesh.uv_layers[0].active_render = True
            mesh.update()
            copies = obj.modifiers.new("Repeat", "ARRAY")
            copies.use_relative_offset = False
            copies.use_constant_offset = True
            copies.constant_offset_displace = (3.25,0.125,-0.75)
            copies.count = 3
            mirror = obj.modifiers.new("Reflection", "MIRROR")
            mirror.use_axis = (False, False, True)
            mirror.use_mirror_merge = False
            mirror.merge_threshold = 0.01
            for enabled in (True,False):
                sub = obj.modifiers.new("Smooth" if enabled else "Reserve", "SUBSURF")
                sub.levels, sub.render_levels = (1,2) if enabled else (2,1)
                # Match MacPoly's finite subdivision surface.
                sub.use_limit_surface = False
                sub.show_viewport = sub.show_render = enabled
    bpy.ops.wm.save_as_mainfile(filepath=str(folder / "Shading.blend"),compress=True)

def modifier(m):
    info = dict(name=m.name, kind=m.type, viewport=m.show_viewport, render=m.show_render)
    if m.type == "SUBSURF":
        info.update(levels=m.levels, render_levels=m.render_levels,
                    creases=m.use_creases, limit_surface=m.use_limit_surface)
    elif m.type == "MIRROR":
        info.update(axes=list(m.use_axis), merge=m.use_mirror_merge, threshold=m.merge_threshold)
    elif m.type == "ARRAY":
        info.update(relative=m.use_relative_offset, constant=m.use_constant_offset,
                    offset=list(m.constant_offset_displace), count=m.count)
    return info

def record(obj):
    mesh = obj.data
    evaluated = obj.evaluated_get(bpy.context.evaluated_depsgraph_get()).data
    creases = mesh.attributes.get("crease_edge")
    pins = {}
    for layer in mesh.uv_layers:
        mask = mesh.attributes.get(".pn." + layer.name)
        if mask:
            pins[layer.name] = [i for i,x in enumerate(mask.data) if x.value]
    return dict(smooth=sorted(sorted(f.vertices[:]) for f in mesh.polygons if f.use_smooth),
                seam=sorted(sorted(e.vertices[:]) for e in mesh.edges if e.use_seam),
                creased=sorted([sorted(e.vertices[:]), creases.data[e.index].value]
                               for e in mesh.edges if creases and creases.data[e.index].value),
                modifiers=[modifier(m) for m in obj.modifiers],
                evaluated_vertices=sorted([round(x,5) for x in v.co] for v in evaluated.vertices),
                evaluated_faces=len(evaluated.polygons),
                pins=pins, active=mesh.uv_layers.active.name,
                render=[layer.name for layer in mesh.uv_layers if layer.active_render],
                sharp=sorted(sorted(e.vertices[:]) for e in mesh.edges if e.use_edge_sharp))

evidence = {obj.name:record(obj) for obj in bpy.context.scene.objects}
assert len(evidence) == 3
assert [len(evidence[key]["smooth"]) for key in ("Flat","Smooth","Mixed")] == [0,6,3]
assert len(evidence["Mixed"]["sharp"]) == 3
assert len(evidence["Mixed"]["seam"]) == 3
assert len(evidence["Mixed"]["creased"]) == 6
assert len(evidence["Mixed"]["modifiers"]) == 4
assert len(evidence["Mixed"]["evaluated_vertices"]) == 156 and evidence["Mixed"]["evaluated_faces"] == 144
assert evidence["Mixed"]["pins"] == {"UVMap": [1], "Decal": [4]}
assert evidence["Mixed"]["active"] == "Decal" and evidence["Mixed"]["render"] == ["UVMap"]
path = folder / "oracle.json"
if author:
    path.write_text(json.dumps(evidence,sort_keys=True,indent=2)+"\n")
else:
    assert evidence == json.loads(path.read_text())
    print("All 18 face and 36 edge flags, six crease weights, four modifiers, 156 evaluated vertices, UV pin sets and map selections agree")
