"""Author identical packed and external-only scenes using an isolated factory startup."""
from pathlib import Path
import sys
import bpy

folder = Path(sys.argv[-1])
cube = bpy.data.objects['Cube']
material = bpy.data.materials.new("Glaze")
cube.data.materials.clear()
cube.data.materials.append(material)
nodes = material.node_tree.nodes
shader = nodes.get("Principled BSDF")
shader.inputs["Roughness"].default_value = .243
shader.inputs["Metallic"].default_value = .72
texture = nodes.new('ShaderNodeTexImage')
image = bpy.data.images.new('Cobalt', width=8, height=8, alpha=True)
image.pixels[:] = [.5, .2, .9, 1] * 64
image.filepath_raw = str(folder / 'Cobalt.png')
image.file_format = 'PNG'
image.save()
image.pack()
texture.image = image
material.node_tree.links.new(texture.outputs["Color"], shader.inputs["Base Color"])
bpy.ops.wm.save_as_mainfile(filepath=str(folder / "Paint.blend"), compress=False)
image.unpack(method='USE_ORIGINAL')
bpy.ops.wm.save_as_mainfile(filepath=str(folder / "External.blend"), compress=False)
