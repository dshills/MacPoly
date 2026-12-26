"""Cycles unlit albedo reference for live_uv.swift. Run in background with -- output.png."""
import bpy
import sys
import time

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = 'CYCLES'
scene.cycles.samples = 4
scene.cycles.use_denoising = False
scene.cycles.max_bounces = 1
scene.render.resolution_x = scene.render.resolution_y = 512 if "--fine" in sys.argv else 256
scene.render.resolution_percentage = 100
scene.view_settings.view_transform = 'Standard'
scene.render.dither_intensity = 0
scene.render.filepath = sys.argv[-1]
bpy.ops.object.camera_add(location=(0, 0, 2))
scene.camera = bpy.context.object
scene.camera.data.type = 'ORTHO'
scene.camera.data.ortho_scale = 2
bpy.ops.mesh.primitive_plane_add(size=2)
mat = bpy.data.materials.new("Mosaic")
mat.use_nodes = True
bpy.context.object.data.materials.append(mat)
tree = mat.node_tree
tree.nodes.clear()
node, connect = tree.nodes.new, tree.links.new
uv = node('ShaderNodeTexCoord').outputs['UV']
u = node('ShaderNodeSeparateXYZ')
connect(uv, u.inputs[0])
ramp = node('ShaderNodeMixRGB')
ramp.inputs[1].default_value = (.01, .6, .53, 1)
ramp.inputs[2].default_value = (1, .32, .04, 1)
connect(u.outputs[0], ramp.inputs[0])
checker = node('ShaderNodeTexChecker')
checker.inputs['Scale'].default_value = 96 if "--fine" in sys.argv else 8
checker.inputs['Color2'].default_value = (.009, .025, .07, 1)
connect(ramp.outputs[0], checker.inputs['Color1'])
connect(uv, checker.inputs['Vector'])
emission = node('ShaderNodeEmission')
connect(checker.outputs[0], emission.inputs['Color'])
connect(emission.outputs[0], node('ShaderNodeOutputMaterial').inputs['Surface'])
for _ in range(6):
    start = time.perf_counter()
    bpy.ops.render.render()
    print("ms", (time.perf_counter()-start)*1000)
bpy.data.images['Render Result'].save_render(scene.render.filepath)
