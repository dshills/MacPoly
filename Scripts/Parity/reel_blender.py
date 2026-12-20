"""Construct an original mechanical film projector in a clean Blender session."""
import math
from pathlib import Path
import sys

import bpy

bpy.ops.wm.read_factory_settings(use_empty=True)
folder = Path(sys.argv[sys.argv.index("--")+1]).resolve()
folder.mkdir()
scene = bpy.context.scene
scene.name = "Matinee"
scene.render.fps = 24


def finish(name, color, metal=0, roughness=0.34):
    paint = bpy.data.materials.new(name)
    paint.diffuse_color = (*color, 1)
    paint.metallic = metal
    paint.roughness = roughness
    # Blender renders the Principled sockets, independent of the viewport swatch.
    if not paint.node_tree:
        paint.use_nodes = True
    surface = next(n for n in paint.node_tree.nodes if n.type == 'BSDF_PRINCIPLED')
    surface.inputs['Base Color'].default_value = (*color, 1)
    surface.inputs['Metallic'].default_value = metal
    surface.inputs['Roughness'].default_value = roughness
    return paint


red = finish("Vermilion", (0.77, 0.055, 0.022), 0.14)
cream = finish("Ivory", (0.946, 0.825, 0.577), 0.13)
green = finish("Enamel", (0.016, 0.285, 0.236), 0.25)
coal = finish("Black", (0.009, 0.015, 0.025), 0.07)
steel = finish("Steel", (0.372, 0.415, 0.45), 0.85, 0.22)
gold = finish("Brass", (0.882, 0.466, 0.137), 0.75, 0.22)
glass = finish("Violet", (0.051, 0.035, 0.179), 0.53, 0.08)
film = finish("Celluloid", (0.060, 0.021, 0.009), 0.14, 0.48)


def xyz(x, y, z):
    return x, -z, y


def paint(name, material, bevel=0):
    obj = bpy.context.object
    obj.name = name
    obj.data.materials.append(material)
    if bevel:
        modifier = obj.modifiers.new("Trim", 'BEVEL')
        modifier.width = bevel
        modifier.segments = 3
        bpy.ops.object.modifier_apply(modifier=modifier.name)
    return obj


def box(name, size, center, mat, bevel=0, roll=0):
    bpy.ops.mesh.primitive_cube_add(size=1, location=xyz(*center))
    obj = bpy.context.object
    obj.dimensions = size[0], size[2], size[1]
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    obj.rotation_euler.y = -roll
    return paint(name, mat, bevel)


def disc(name, radius, depth, center, mat, axis="front", bevel=0):
    rot = {"front": (math.pi/2, 0, 0), "side": (0, math.pi/2, 0), "up": (0, 0, 0)}
    bpy.ops.mesh.primitive_cylinder_add(vertices=64, radius=radius, depth=depth,
                                       location=xyz(*center), rotation=rot[axis])
    return paint(name, mat, bevel)


def ring(name, x, y, z, radius, width, depth, mat):
    points = []
    faces = []
    n = 80
    for i in range(n):
        a = i*math.tau/n
        for r, h in [(radius, -depth/2), (radius, depth/2),
                     (radius-width, depth/2), (radius-width, -depth/2)]:
            points.append(xyz(r*math.cos(a), r*math.sin(a), h))
        for j in range(4):
            k = 4*i
            m = 4*((i+1) % n)
            faces.append((k+j, m+j, m+(j+1)%4, k+(j+1)%4))
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(points, [], faces)
    mesh.materials.append(mat)
    obj = bpy.data.objects.new(name, mesh)
    obj.location = xyz(x,y,z)
    scene.collection.objects.link(obj)


box("Motor", (2.20,1.48,1.02), (0,1.01,0), green,0.117)
box("Trim", (2.225,0.167,1.055), (0,0.384,0), cream,0.062)
box("Grille", (1.84,0.92,0.075), (0,1.063,0.51), cream,0.036)
for i in range(12):
    box("Vent", (0.038,0.514,0.024), (-0.803+0.067*i,1.073,0.553), coal,0.011)
for x in [-0.81,0.81]:
    for z in [-0.333,0.333]:
        disc("Foot",0.135,0.27,(x,0.135,z),coal,"up",0.019)
        disc("Ferrule",0.143,0.054,(x,0.22,z),gold,"up",0.012)
for r,z,m in [(0.326,0.557,steel),(0.298,0.584,coal),(0.247,0.611,red),(0.203,0.635,red)]:
    disc("Control",r,0.048,(0.452,1.08,z),m,bevel=0.011)
box("Pointer",(0.028,0.129,0.018),(0.462,1.226,0.662),cream,0.005)
for i in range(15):
    a = -0.68+i*0.319
    box("Index",(0.036,0.013,0.008),(0.452+0.372*math.cos(a),1.08+0.372*math.sin(a),0.553),coal,0,a)
for r,x,depth,mat in [(0.401,1.10,0.138,coal),(0.351,1.26,0.324,steel),(0.324,1.516,0.332,coal),
                      (0.345,1.605,0.145,gold),(0.348,1.713,0.097,coal),(0.293,1.764,0.018,glass)]:
    disc("Lens",r,depth,(x,1.149,0.045),mat,"side",0.006)
for i in range(10):
    disc("Knurl",0.356,0.012,(1.174+i*0.025,1.149,0.045),coal,"side")
for i,x in enumerate([-0.753,0.753]):
    tag = "Supply" if not i else "Return"
    box("Bracket",(0.211,1.17,0.10),(x*0.80,1.903,-0.071),steel,0.03,-0.53 if i else 0.53)
    y = 2.348
    disc(tag+"Film",0.518 if not i else 0.355,0.14,(x,y,0.143),film)
    for z in [0.049,0.236]:
        ring(tag+"Rim",x,y,z,0.689,0.080,0.046,cream)
        ring(tag+"Edge",x,y,z+0.025,0.671,0.015,0.015,gold)
        disc(tag+"Hub",0.235,0.054,(x,y,z),cream,bevel=0.014)
        for j in range(6):
            a = j*math.pi/3 + i*0.36
            box(tag+"Spoke",(0.46,0.132,0.040),(x+0.422*math.cos(a),y+0.422*math.sin(a),z),cream,0.017,a)
    disc(tag+"Axle",0.166,0.543,(x,y,0.087),coal,bevel=0.018)
    disc(tag+"Cap",0.094,0.045,(x,y,0.371),gold,bevel=0.008)
box("Power",(0.12,0.072,0.09),(-0.74,1.772,0.37),red,0.02)
bpy.ops.wm.save_as_mainfile(filepath=str(folder/"Projector.blend"), compress=False)
