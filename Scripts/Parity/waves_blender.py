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
mat = bpy.data.materials.new("Wave")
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
wave = node('ShaderNodeTexWave')
wave.inputs["Scale"].default_value = 3.7
wave.inputs["Distortion"].default_value = 0
wave.inputs["Phase Offset"].default_value = -0.41
link(shift.outputs[0], wave.inputs["Vector"])
light = node('ShaderNodeEmission')
link(wave.outputs['Color'], light.inputs["Color"])
link(light.outputs[0], node('ShaderNodeOutputMaterial').inputs['Surface'])
for kind in ['bands', 'rings']:
    wave.wave_type = kind.upper()
    for direction in ['x', 'y', 'z', 'diagonal']:
        if kind == 'bands':
            wave.bands_direction = direction.upper()
        else:
            wave.rings_direction = 'SPHERICAL' if direction == 'diagonal' else direction.upper()
        for profile in ['sine', 'saw', 'triangle']:
            wave.wave_profile = {'sine': 'SIN', 'saw': 'SAW', 'triangle': 'TRI'}[profile]
            name = f'{kind}-{direction}-{profile}'
            s.render.filepath = str(out / (name + '.exr'))
            bpy.ops.render.render(write_still=True)
            image = bpy.data.images.load(s.render.filepath, check_existing=False)
            pixels = np.empty((size, size, 4), dtype=np.float32)
            image.pixels.foreach_get(pixels.ravel())
            pixels[:, :, 0].tofile(out / (name + '.f32'))
            bpy.data.images.remove(image)
