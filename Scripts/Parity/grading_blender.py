"""Author a linear HDR light chart and evaluate it in Blender's CPU compositor."""
import os
import sys
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402
import numpy as np  # noqa: E402

root = Path(sys.argv[-1]).resolve()
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = 'CYCLES'
scene.cycles.samples = 1
scene.render.use_compositing = True
scene.render.compositor_device = 'CPU'
scene.render.image_settings.file_format = 'OPEN_EXR'
scene.render.image_settings.color_depth = '32'
bpy.ops.object.camera_add()
scene.camera = bpy.context.object
tree = bpy.data.node_groups.new("Grading", "CompositorNodeTree")
scene.compositor_effects.new("Grading").node_group = tree
tree.interface.new_socket(name="Image", in_out='OUTPUT', socket_type='NodeSocketColor')
src = tree.nodes.new("CompositorNodeImage")
node = tree.nodes.new('CompositorNodeColorBalance')
dst = tree.nodes.new("NodeGroupOutput")
tree.links.new(src.outputs[0], node.inputs[0])
tree.links.new(node.outputs[0], dst.inputs[0])

width, height = 576, 384
scene.render.resolution_x = width
scene.render.resolution_y = height
scene.render.resolution_percentage = 100
y, x = np.mgrid[:height, :width]
image = np.ones((height, width, 4), np.float32)
image[:, :, 0] = (x / (width - 1))**2 * 2.0
image[:, :, 1] = (y / (height - 1))**3
image[:, :, 2] = (y + x) / (width + height - 2) * 0.8
image[:44, :, 3] = 0.5
image[:44, :, :3] *= 0.5
image[44:52] = 0.0
image[52:68, :, 1] -= 0.25
image[68:80, :, :3] *= 3
# Optional 3:2 plate for visual comparison using the same transfer path.
if path := os.getenv('MACPOLY_GRADE_PLATE'):
    plate = bpy.data.images.load(str(Path(path).resolve()), check_existing=False)
    assert plate.size[0] * height == plate.size[1] * width
    plate.scale(width, height)
    plate.pixels.foreach_get(image.ravel())
image[::-1].tofile(root / 'input.rgba')
src.image = bpy.data.images.new('Light chart', width, height, float_buffer=True, alpha=True)
src.image.pixels.foreach_set(image.ravel())

for name, cdl, amount, values in [
    ('lift', False, 1, [[1.03,1.02,.96],[1.07,.98,1.1],[1.2,1.07,.85]]),
    ('gamma', False, .65, [[.94,1.04,1.01],[.85,1.1,.93],[.84,1.02,1.2]]),
    ('offset', True, 1, [[.022,-.012,.013],[1.14,.91,1.04],[.7,1.06,1.24]]),
    ('power', True, .65, [[-.04,.03,-.03],[.84,1.1,.83],[1.16,.88,.88]])]:
    node.inputs["Type"].default_value = "Offset/Power/Slope (ASC-CDL)" if cdl else "Lift/Gamma/Gain"
    node.inputs["Factor"].default_value = amount
    for key, value in zip(['Offset','Power','Slope'] if cdl else ['Lift','Gamma','Gain'], values):
        if key == "Offset":
            # Blender color sockets clip negative values, so separate the neutral base.
            base = min(value)
            next(s for s in node.inputs if s.identifier == "Base Offset").default_value = base
            value = [v - base for v in value]
        next(s for s in node.inputs if s.identifier == 'Color '+key).default_value = [*value,1.0]
    scene.render.filepath = str(root / (name + ".exr"))
    bpy.ops.render.render(write_still=True)
    output = bpy.data.images.load(scene.render.filepath, check_existing=False)
    assert tuple(output.size) == (width, height)
    data = np.empty_like(image)
    output.pixels.foreach_get(data.ravel())
    data[::-1].tofile(root / (name + ".rgba"))
