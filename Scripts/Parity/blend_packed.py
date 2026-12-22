"""Author matching scenes with local PNG, JPEG and external-only textures."""
from pathlib import Path
import sys
import bpy

folder = Path(sys.argv[-1])
cube = bpy.data.objects['Cube']
cube.data.materials.clear()
image = bpy.data.images.new('Cobalt', width=8, height=8, alpha=True)
image.pixels[:] = [.5, .2, .9, 1] * 64
for name, roughness in [('Glaze', .243), ('Matte', .861)]:
    material = bpy.data.materials.new(name)
    cube.data.materials.append(material)
    nodes = material.node_tree.nodes
    shader = nodes.get("Principled BSDF")
    shader.inputs["Roughness"].default_value = roughness
    shader.inputs["Metallic"].default_value = .72
    texture = nodes.new('ShaderNodeTexImage')
    texture.image = image
    material.node_tree.links.new(texture.outputs["Color"], shader.inputs["Base Color"])
cube.data.polygons[0].material_index = 1

for stem, suffix, fmt in [('Paint', 'png', 'PNG'), ('Photo', 'jpg', 'JPEG')]:
    image.filepath_raw = str(folder / f'Cobalt.{suffix}')
    image.file_format = fmt
    image.save()
    image.pack()
    bpy.ops.wm.save_as_mainfile(filepath=str(folder / f'{stem}.blend'), compress=False)
    image.unpack(method='USE_ORIGINAL')
bpy.ops.wm.save_as_mainfile(filepath=str(folder / "External.blend"), compress=False)
