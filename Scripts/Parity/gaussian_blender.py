"""Author a linear HDR light chart and evaluate it in Blender's CPU compositor."""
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
tree = bpy.data.node_groups.new("Gaussian", "CompositorNodeTree")
scene.compositor_effects.new("Gaussian").node_group = tree
tree.interface.new_socket(name="Image", in_out='OUTPUT', socket_type='NodeSocketColor')
src = tree.nodes.new("CompositorNodeImage")
node = tree.nodes.new("CompositorNodeBlur")
node.inputs["Type"].default_value = "Gaussian"
node.inputs["Extend Bounds"].default_value = False
node.inputs["Separable"].default_value = True
dst = tree.nodes.new("NodeGroupOutput")
tree.links.new(src.outputs[0], node.inputs[0])
tree.links.new(node.outputs[0], dst.inputs[0])

width, height = 576, 320
scene.render.resolution_x = width
scene.render.resolution_y = height
scene.render.resolution_percentage = 100
y, x = np.mgrid[:height, :width]
image = np.full((height, width, 4), [0.006, 0.009, 0.028, 1], np.float32)
rng = np.random.default_rng(28)
for i in range(125):
    cx, cy = rng.integers([0, 0], [width, height])
    radius = rng.uniform(0.8, 4.0)
    color = [0.2, 1.8, 2.4] if cx < width / 2 else [3.0, 0.7, 0.1]
    image[np.hypot(x - cx, y - cy) < radius, :3] += color
for cx, color in [(208, [0.06, 3.0, 2.1]), (368, [3.5, 0.8, 0.18])]:
    r = np.hypot(x - cx, y - height / 2)
    image[np.abs(r - 96) < 2, :3] += color
    image[r < 9, :3] += color
image[:, 0, 0] = 1.5
image.tofile(root / "input.rgba")
src.image = bpy.data.images.new("Light chart", width, height, float_buffer=True, alpha=True)
src.image.pixels.foreach_set(image.ravel())
for name, radii in [("round", (16, 16)), ("oval", (12.5, 3.25)), ("line", (9, 0))]:
    node.inputs["Size"].default_value = radii
    scene.render.filepath = str(root / (name + ".exr"))
    bpy.ops.render.render(write_still=True)
    output = bpy.data.images.load(scene.render.filepath, check_existing=False)
    assert tuple(output.size) == (width, height)
    data = np.empty_like(image)
    output.pixels.foreach_get(data.ravel())
    data.tofile(root / (name + ".rgba"))
