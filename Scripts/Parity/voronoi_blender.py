"""Reference textures from a flat, unlit Cycles sheet, with samples snapped to texel centers."""
from pathlib import Path
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402
import numpy as np  # noqa: E402

out = Path(sys.argv[-1]).resolve()
bpy.ops.wm.read_factory_settings(use_empty=True)
s = bpy.context.scene
s.render.engine = 'CYCLES'
s.cycles.samples = 1
s.cycles.use_denoising = False
s.cycles.max_bounces = 1
s.cycles.pixel_filter_type = 'BOX'
size = 128
s.render.resolution_x = s.render.resolution_y = size
s.render.resolution_percentage = 100
s.render.image_settings.file_format = 'OPEN_EXR'
s.render.image_settings.color_depth = '32'
bpy.ops.object.camera_add(location=(0, 0, 2))
s.camera = bpy.context.object
s.camera.data.type = 'ORTHO'
s.camera.data.ortho_scale = 2
bpy.ops.mesh.primitive_plane_add(size=2)
mat = bpy.data.materials.new("Voronoi")
mat.use_nodes = True
bpy.context.object.data.materials.append(mat)
tree = mat.node_tree
tree.nodes.clear()
node, link = tree.nodes.new, tree.links.new
snap = node('ShaderNodeVectorMath')
snap.operation = 'SNAP'
snap.inputs[1].default_value = (1/size, 1/size, 1)
link(node('ShaderNodeTexCoord').outputs['UV'], snap.inputs[0])
shift = node('ShaderNodeVectorMath')
shift.operation = 'ADD'
shift.inputs[1].default_value = (-0.5 + 0.5/size, -0.5 + 0.5/size, 0.17)
link(snap.outputs[0], shift.inputs[0])
cells = node("ShaderNodeTexVoronoi")
cells.voronoi_dimensions = '3D'
cells.inputs['Scale'].default_value = 3.7
cells.inputs['Detail'].default_value = 0
link(shift.outputs[0], cells.inputs["Vector"])
light = node('ShaderNodeEmission')
link(light.outputs[0], node('ShaderNodeOutputMaterial').inputs['Surface'])
for feature in ['f1', 'f2', 'edge', 'smooth']:
    cells.feature = {'smooth': 'SMOOTH_F1', 'edge': 'DISTANCE_TO_EDGE'}.get(feature, feature.upper())
    if feature == "smooth":
        cells.inputs["Smoothness"].default_value = 0.5
    for metric in (['euclidean'] if feature == 'edge' else ['euclidean', 'manhattan', 'chebychev']):
        cells.distance = metric.upper()
        for amount in [100, 65]:
            cells.inputs["Randomness"].default_value = amount / 100
            for socket in (['Distance', 'Color'] if metric == 'euclidean' and feature != 'edge' else ['Distance']):
                link(cells.outputs[socket], light.inputs["Color"])
                name = f'{feature}-{metric}-{amount}-{socket}'
                s.render.filepath = str(out / (name + '.exr'))
                bpy.ops.render.render(write_still=True)
                image = bpy.data.images.load(s.render.filepath, check_existing=False)
                pixels = np.empty((size, size, 4), dtype=np.float32)
                image.pixels.foreach_get(pixels.ravel())
                pixels[:, :, :3].tofile(out / (name + '.f32'))
                bpy.data.images.remove(image)
