# Start with an empty document. Distances are meters and Z points up.
import bpy
bpy.ops.mesh.primitive_cube_add(location=(0, 0, 0.095))
base = bpy.context.object
base.name = "Soundboard"
base.scale = (3.22, 0.98, 0.095)
bpy.ops.mesh.primitive_cube_add(location=(0, 0, 0.204))
trim = bpy.context.object
trim.name = "Waist"
trim.scale = (3.15, 0.91, 0.014)
bpy.ops.mesh.primitive_cube_add(location=(0, 0, 0.256))
top = bpy.context.object
top.name = "Felt"
top.scale = (3.1, 0.86, 0.038)
for i in range(2):
    y = i * 1.04 - 0.52
    bpy.ops.mesh.primitive_cube_add(location=(0, y, 3.04))
    rail = bpy.context.object
    rail.name = "Rail " + str(i)
    rail.scale = (3.02, 0.046, 0.05)
    bpy.ops.mesh.primitive_cylinder_add(location=(-2.88, y, 1.64))
    left = bpy.context.object
    left.name = "Column left " + str(i)
    left.scale = (0.061, 0.061, 1.35)
    bpy.ops.mesh.primitive_cylinder_add(location=(2.88, y, 1.64))
    right = bpy.context.object
    right.name = "Column right " + str(i)
    right.scale = (0.061, 0.061, 1.35)
for i in range(12):
    x = (i - 5.5) * 0.449
    t = 32 / (10 + 0.32 * i)
    length = 9.80665 * t * t / 39.47841760435743
    bpy.ops.mesh.primitive_uv_sphere_add(location=(x, 0, 3.04 - length))
    bob = bpy.context.object
    bob.name = "Bob " + str(i)
    bob.scale = (0.202, 0.202, 0.202)
print(len(bpy.data.objects))
