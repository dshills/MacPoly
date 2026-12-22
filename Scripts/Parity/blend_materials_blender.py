"""Bake every Principled input of a MacPoly .blend and compare shading values."""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402

root = Path(sys.argv[sys.argv.index("--") + 1])
expected = json.loads((root / "expected.json").read_text())["expected"]
bpy.ops.wm.open_mainfile(filepath=str(root / "Materials.blend"), load_ui=False, use_scripts=False)
scene = bpy.context.scene
report = dict(maximumError={}, images={}, nodes={}, settings={})
for image in bpy.data.images:
    if image.packed_files:
        report["images"][image.name[:12] + image.name[64:]] = dict(
            space=image.colorspace_settings.name, source=image.source, size=list(image.size), data=image.has_data,
            tiles=[t.number for t in image.tiles])
        assert 0 not in image.size, f"{image.name} did not load."
for material in bpy.data.materials:
    tree = material.node_tree
    report["nodes"][material.name] = sorted(n.bl_idname for n in tree.nodes)
    report["settings"][material.name] = dict(cull=material.use_backface_culling, method=material.surface_render_method,
                                             color=list(material.diffuse_color))
bpy.ops.wm.save_as_mainfile(filepath=str(root / "Resaved.blend"), compress=True)

# Cycles 5.3 needs some scene camera before it bakes.
scene.camera = bpy.data.objects.new("BakeCamera", bpy.data.cameras.new("BakeCamera"))
scene.collection.objects.link(scene.camera)
scene.render.engine = "CYCLES"
scene.cycles.device = "CPU"
scene.cycles.samples = 1
scene.render.bake.margin = 0
scene.view_settings.view_transform = "Raw"
for name, channels in expected.items():
    obj = bpy.data.objects[name]
    for other in bpy.data.objects:
        other.select_set(other == obj)
    bpy.context.view_layer.objects.active = obj
    # Bake into a plain 0-1 map. The material keeps reading its own maps.
    target = obj.data.uv_layers.new(name="Target")
    for loop, uv in zip(target.data, [(0, 0), (1, 0), (1, 1), (0, 1)], strict=True):
        loop.uv = uv
    render_map = next(layer.name for layer in obj.data.uv_layers if layer.active_render)
    material = obj.active_material
    tree = material.node_tree
    principled = next(n for n in tree.nodes if n.type == "BSDF_PRINCIPLED")
    output = next(n for n in tree.nodes if n.type == "OUTPUT_MATERIAL")
    emission = tree.nodes.new("ShaderNodeEmission")
    tree.links.new(emission.outputs[0], output.inputs["Surface"])
    image = bpy.data.images.new("Bake", 4, 4, float_buffer=True, is_data=True)
    texture = tree.nodes.new("ShaderNodeTexImage")
    texture.image = image
    tree.nodes.active = texture
    for channel, values in channels.items():
        socket = principled.inputs["Emission Color" if channel == "Emission" else channel]
        for link in list(emission.inputs["Color"].links):
            tree.links.remove(link)
        source = socket.links[0].from_socket if socket.links else None
        scale = principled.inputs["Emission Strength"].default_value if channel == "Emission" else 1
        offset = 0
        if source is None:
            value = socket.default_value
            emission.inputs["Color"].default_value = tuple(value) if socket.type == "RGBA" else (value, value, value, 1)
        elif channel == "Normal":
            pack = tree.nodes.new("ShaderNodeVectorMath")
            pack.operation = "MULTIPLY_ADD"
            pack.inputs[1].default_value = pack.inputs[2].default_value = (0.5, 0.5, 0.5)
            tree.links.new(source, pack.inputs[0])
            tree.links.new(pack.outputs[0], emission.inputs["Color"])
            scale, offset = 2, -1
        else:
            tree.links.new(source, emission.inputs["Color"])
        obj.data.uv_layers.active = target
        bpy.ops.object.bake(type="EMIT", uv_layer="Target", use_clear=True)
        assert next(layer.name for layer in obj.data.uv_layers if layer.active_render) == render_map
        pixels = list(image.pixels)
        worst = 0
        for i, wanted in enumerate(values):
            x, y = i % 4, 3 - i // 4
            actual = [pixels[(y * 4 + x) * 4 + k] * scale + offset for k in range(len(wanted))]
            worst = max(worst, *(abs(a - b) for a, b in zip(actual, wanted, strict=True)))
        report["maximumError"][f"{name}/{channel}"] = worst
(root / "measured.json").write_text(json.dumps(report, indent=1, sort_keys=True))

# A material wired by a Blender artist: separate maps and OpenGL normals.
bpy.ops.wm.read_factory_settings(use_empty=True)
texels = {name: [((seed * 37 + i * (23 + k * 14)) % 200 + 30) for i in range(16) for k in range(3)]
          for name, seed in [("Rough", 1), ("Metal", 2), ("Bumps", 3)]}
mesh = bpy.data.meshes.new("Sheet")
mesh.from_pydata([(-1, -1, 0), (1, -1, 0), (1, 1, 0), (-1, 1, 0)], [], [(0, 1, 2, 3)])
mesh.uv_layers.new(name="UVMap")
sheet = bpy.data.objects.new("Sheet", mesh)
bpy.context.scene.collection.objects.link(sheet)
material = bpy.data.materials.new("Artist")
material.use_nodes = True
mesh.materials.append(material)
tree = material.node_tree
principled = next(n for n in tree.nodes if n.type == "BSDF_PRINCIPLED")
normal = tree.nodes.new("ShaderNodeNormalMap")
tree.links.new(normal.outputs[0], principled.inputs["Normal"])
for name, socket in [("Rough", principled.inputs["Roughness"]), ("Metal", principled.inputs["Metallic"]),
                     ("Bumps", normal.inputs["Color"])]:
    image = bpy.data.images.new(name, 4, 4, is_data=True)
    # Blender rows start at the bottom. Texels are listed from the top.
    for y in range(4):
        for x in range(4):
            i = ((3 - y) * 4 + x) * 3
            image.pixels[(y * 4 + x) * 4:(y * 4 + x) * 4 + 4] = [v / 255 for v in texels[name][i:i + 3]] + [1]
    image.filepath_raw = str(root / f"{name}.png")
    image.file_format = "PNG"
    image.save()
    image.pack()
    node = tree.nodes.new("ShaderNodeTexImage")
    node.image = image
    tree.links.new(node.outputs["Color"], socket)
(root / "artist.json").write_text(json.dumps(texels))
bpy.ops.wm.save_as_mainfile(filepath=str(root / "Artist.blend"))
print("CHECK OK", flush=True)
