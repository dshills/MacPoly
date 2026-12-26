"""Check the exact MacPoly retopology in Blender. Run in background with -- FOLDER [--picture]."""
import json
from math import radians
from pathlib import Path
from statistics import median
import sys
import time
import bpy
from mathutils import Vector

root = Path(sys.argv[sys.argv.index("--") + 1]).resolve()
manual, auto = [json.loads((root / (name + ".json")).read_text()) for name in ("manual", "auto")]
for key in ("source", "sourceFaces", "weights", "faces", "cage"):
    assert manual[key] == auto[key], key

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


def mesh(name, vertices, faces):
    data = bpy.data.meshes.new(name)
    data.from_pydata(vertices, [], faces)
    data.update()
    obj = bpy.data.objects.new(name, data)
    scene.collection.objects.link(obj)
    return obj


src = mesh("Source sleeve", auto["source"], auto["sourceFaces"])
dst = mesh("New sleeve", auto["cage"], auto["faces"])
for bone in ("Upper", "Lower"):
    group = src.vertex_groups.new(name=bone)
    for i, w in enumerate(auto["weights"]):
        group.add([i], w if bone == "Lower" else 1 - w, "REPLACE")
bpy.context.view_layer.objects.active = src
src.select_set(True)
dst.select_set(True)
times = []
for iteration in range(10):
    dst.vertex_groups.clear()
    bpy.context.view_layer.update()
    start = time.perf_counter()
    result = bpy.ops.object.data_transfer(
        use_reverse_transfer=False, use_create=True, data_type="VGROUP_WEIGHTS",
        vert_mapping="POLYINTERP_NEAREST", layers_select_src="ALL",
        layers_select_dst="NAME", mix_mode="REPLACE")
    bpy.context.view_layer.update()
    elapsed = (time.perf_counter() - start) * 1e3
    assert "FINISHED" in result and len(dst.vertex_groups) == 2
    if iteration:
        times.append(elapsed)
bpy.ops.object.select_all(action="DESELECT")
armature = bpy.data.armatures.new("Two bone arm")
arm = bpy.data.objects.new("Two bone arm", armature)
scene.collection.objects.link(arm)
bpy.context.view_layer.objects.active = arm
arm.select_set(True)
bpy.ops.object.mode_set(mode="EDIT")
parent = None
for y, name in enumerate(("Upper", "Lower")):
    b = armature.edit_bones.new(name)
    b.head, b.tail = (0, y, 0), (0, y + 1, 0)
    if parent:
        b.parent = parent
        b.use_connect = True
    parent = b
bpy.ops.object.mode_set(mode="OBJECT")
modifier = dst.modifiers.new("Dual quaternion", "ARMATURE")
modifier.object = arm
modifier.use_deform_preserve_volume = True
turn = arm.pose.bones["Lower"]
turn.rotation_mode = "XYZ"
summary = {
    "blender": bpy.app.version_string,
    "vertices": len(auto["cage"]),
    "faces": len(auto["faces"]),
    "nativeManualMedianMS": manual["medianMS"],
    "nativeAutomaticMedianMS": auto["medianMS"],
    "nativeGapMM": auto["referenceGapMM"],
    "blenderTransferMS": times,
    "blenderMedianMS": median(times),
    "maxGapsMM": {},
}


def maximum(lhs, rhs):
    return max((Vector(l) - Vector(r)).length * 1e3 for l, r in zip(lhs, rhs, strict=True))


for angle in (30, 60, 90):
    turn.rotation_euler.z = radians(angle)
    bpy.context.view_layer.update()
    target = dst.evaluated_get(bpy.context.evaluated_depsgraph_get())
    verts = [v.co[:] for v in target.data.vertices]
    before, after = manual["samples"][str(angle)], auto["samples"][str(angle)]
    summary["maxGapsMM"][angle] = {
        "manualToAuto": maximum(before, after),
        "blenderToAuto": maximum(verts, after),
        "blenderToManual": maximum(verts, before),
    }
    assert summary["maxGapsMM"][angle]["manualToAuto"] < 0.001
    assert summary["maxGapsMM"][angle]["blenderToAuto"] < 0.01, summary
(root / "Comparison.json").write_text(json.dumps(summary, indent=2) + "\n")
print(summary)
if "--picture" not in sys.argv:
    sys.exit(0)

# Render directly from the captured positions. The same studio lighting and
# camera are applied to all meshes. Wire lines use the real polygon edges.
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = "CYCLES"
scene.cycles.device = "CPU"
scene.cycles.samples = 12
scene.cycles.max_bounces = 3
scene.cycles.use_denoising = True
scene.render.resolution_x, scene.render.resolution_y = 1800, 1080
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = "PNG"
scene.render.filepath = str(root / "Retopo.png")
scene.view_settings.view_transform = "AgX"
bpy.ops.object.camera_add(location=(0, 0, 8))
scene.camera = bpy.context.object
scene.camera.data.type = "ORTHO"
scene.camera.data.ortho_scale = 6.0
world = bpy.data.worlds.new("Studio")
scene.world = world
world.color = (0.095, 0.11, 0.15)


def material(name, color, metal=0, rough=.5, emissive=False):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    shader = m.node_tree.nodes.get("Principled BSDF")
    if emissive:
        shader.inputs["Base Color"].default_value = (0, 0, 0, 1)
        shader.inputs["Emission Color"].default_value = (*color, 1)
        shader.inputs["Emission Strength"].default_value = 1.8
    else:
        shader.inputs["Base Color"].default_value = (*color, 1)
        shader.inputs["Metallic"].default_value = metal
        shader.inputs["Roughness"].default_value = rough
    return m


teal = material("Turquoise ceramic", (.03, .53, .58), .45, .27)
gold = material("Bend region", (.96, .33, .075), .49, .31)
ink = material("Edges", (.001, .006, .013), .07, .4)
bg = material("Backdrop", (.012, .018, .035))
white = material("Type", (.83, .92, 1), emissive=True)
muted = material("Detail", (.32, .46, .65), emissive=True)
mint = material("Highlight", (.10, .86, .73), emissive=True)
bpy.ops.mesh.primitive_plane_add(size=20, location=(0, 0, -.25))
bpy.context.object.data.materials.append(bg)
for p, color, power, size in [((-3, 4, 5), (1, .95, .84), 280, 3.5),
                               ((2, -.8, 4), (.52, .68, 1), 170, 3),
                               ((3, 3, .9), (.2, .86, 1), 95, 1.5)]:
    bpy.ops.object.light_add(type="AREA", location=p)
    lamp = bpy.context.object
    lamp.rotation_euler = (-Vector(p)).to_track_quat("-Z", "Y").to_euler()
    lamp.data.color, lamp.data.energy, lamp.data.size = color, power, size


def sleeve(name, points, x, straight=False):
    obj = mesh(name, points, auto["faces"])
    obj.location = (x, -.12, 0)
    obj.rotation_euler = (radians(12), radians(-12), 0)
    mid = Vector((0, 1, 0) if straight else (-.44, .57, 0))
    scale = .985 if straight else 1.38
    for v in obj.data.vertices:
        v.co = (v.co - mid) * scale
    obj.data.materials.append(teal)
    obj.data.materials.append(gold)
    for polygon in obj.data.polygons:
        y = sum(auto["cage"][i][1] for i in polygon.vertices) / len(polygon.vertices)
        polygon.material_index = int(abs(y - 1) < .218)
        polygon.use_smooth = True
    grid = obj.copy()
    grid.data = obj.data.copy()
    grid.data.materials.clear()
    grid.data.materials.append(ink)
    for f in grid.data.polygons:
        f.material_index = 0
    scene.collection.objects.link(grid)
    wire = grid.modifiers.new("Cage edges", "WIREFRAME")
    wire.thickness = .0046
    wire.use_even_offset = False
    wire.use_boundary = True
    wire.offset = 1
    solid = obj.modifiers.new("Lining", "SOLIDIFY")
    solid.thickness = .018


def label(text, x, y, size, mat=white, bold=False, align="CENTER"):
    bpy.ops.object.text_add(location=(x, y, .45))
    o = bpy.context.object
    o.data.body = text
    o.data.size = size
    o.data.align_x, o.data.align_y = align, "CENTER"
    path = Path("/System/Library/Fonts/Supplemental") / ("Arial Bold.ttf" if bold else "Arial.ttf")
    if path.exists():
        o.data.font = bpy.data.fonts.load(str(path))
    o.data.materials.append(mat)
    o.visible_shadow = False
    o.visible_diffuse = False
    o.visible_glossy = False


sleeve("Rest cage", auto["cage"], -1.89, True)
sleeve("MacPoly", auto["samples"]["90"], 0)
sleeve("Blender", verts, 1.89)
label("Guided retopology", -2.69, 1.49, .236, bold=True, align="LEFT")
label("SKIN WEIGHTS    /    90° BEND", 2.69, 1.48, .112, mint, True, "RIGHT")
for x, name, subtitle in [(-1.89, "Rest cage", f"{len(auto['faces']):,} quads"),
                          (0, "MacPoly", "Automatic transfer"),
                          (1.89, f"Blender {bpy.app.version[0]}.{bpy.app.version[1]}", "Nearest face interpolation")]:
    label(name, x, -1.315, .174, bold=True)
    label(subtitle, x, -1.545, .121, muted)
for x in (-.945, .945):
    bpy.ops.mesh.primitive_plane_add(size=1, location=(x, -.13, -.2))
    divider = bpy.context.object
    divider.dimensions = (.003, 2.15, 0)
    divider.data.materials.append(material("Divider", (.038, .062, .108), emissive=True))
bpy.ops.render.render(write_still=True)
