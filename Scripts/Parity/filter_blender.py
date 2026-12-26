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
tree = bpy.data.node_groups.new("Filter", "CompositorNodeTree")
scene.compositor_effects.new("Filter").node_group = tree
tree.interface.new_socket(name="Image", in_out='OUTPUT', socket_type='NodeSocketColor')
src = tree.nodes.new("CompositorNodeImage")
node = tree.nodes.new("CompositorNodeFilter")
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
# A celestial dial with alternating teeth, radial markers and engraved arcs.
dx, dy = x - width / 2, y - height / 2
r = np.hypot(dx, dy)
angle = np.arctan2(dy, dx)
ice, copper = [0.06, 2.8, 2.2], [3.5, 0.85, 0.16]
image[r < 124, :3] *= 0.03
for radius, tint in [(128, ice), (122, ice), (93, copper), (21, copper)]:
    image[np.abs(r - radius) < 0.8, :3] += tint
image[(r < 119) & (r > 106 - 8 * (np.cos(angle * 12) > .95)) & (np.cos(angle * 96) > .72), :3] += ice
for i in range(12):
    a = angle + i * np.pi / 6
    u, v = r * np.cos(a), r * np.sin(a)
    image[np.abs(np.hypot(u - 44, v) - 44) < .55, :3] += ice if i % 2 == 0 else copper
    image[np.hypot(u - 97, v) < 2.6, :3] += copper
image[r < 8, :3] += copper
image[:, 0, 0] = 1.5
image[20:40,20:50,:] = [0.1, 0.3, 0.5, 0.9]
image[30,30,:] = [0.2, 0.2, 0.5, 0.5]
image[45:70,20:50,:] = [-.04, .3,.6,1.0]
image[::-1].tofile(root / "input.rgba")
src.image = bpy.data.images.new("Light chart", width, height, float_buffer=True, alpha=True)
src.image.pixels.foreach_set(image.ravel())
for name in ["Sobel", "Laplace", "Prewitt", "Kirsch", "Shadow", "Soften", "Diamond Sharpen", "Box Sharpen"]:
    node.inputs["Type"].default_value = name
    node.inputs["Factor"].default_value = 0.75
    scene.render.filepath = str(root / (name + ".exr"))
    bpy.ops.render.render(write_still=True)
    output = bpy.data.images.load(scene.render.filepath, check_existing=False)
    assert tuple(output.size) == (width, height)
    data = np.empty_like(image)
    output.pixels.foreach_get(data.ravel())
    data[::-1].tofile(root / (name + ".rgba"))
