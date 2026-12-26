# Compare a rest marker under Blender armature deformation with the native bend.
import bpy, json, sys, pathlib, math
from mathutils import Vector, Matrix
folder=pathlib.Path(sys.argv[-1])
data=json.loads((folder/'knee.json').read_text())
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=str(folder/'Rowan.glb'))
arm=next(o for o in bpy.context.scene.objects if o.type=='ARMATURE')
body=next(o for o in bpy.context.scene.objects if o.type=='MESH' and o.data.shape_keys and 'Knee bend.L' in o.data.shape_keys.key_blocks)
for ob in [arm,body,body.data.shape_keys]:
 ob.animation_data_clear()
for b in arm.pose.bones: b.matrix_basis=Matrix.Identity(4)
for k in list(body.data.shape_keys.key_blocks)[1:]:k.value=0
bpy.context.view_layer.update()
target=Vector(data['target']); center=Vector(data['center'])
idx=min(range(len(body.data.vertices)), key=lambda i:(body.matrix_world @ body.data.vertices[i].co-target).length)
def measure():
 bpy.context.view_layer.update()
 obj=body.evaluated_get(bpy.context.evaluated_depsgraph_get())
 p=obj.matrix_world @ obj.data.vertices[idx].co
 return math.hypot(p.y-center.y,p.z-center.z)
rest=measure()
joint=arm.pose.bones['Shin.L']
world=arm.matrix_world
joint.matrix=world.inverted() @ Matrix.Translation(center) @ Matrix.Rotation(math.pi/2,4,'X') @ Matrix.Translation(-center) @ world @ joint.matrix
bare=measure()
body.data.shape_keys.key_blocks['Knee bend.L'].value=1
corrected=measure()
data['blender']=[rest,bare,corrected]
print(data)
(folder/'blender-bend.json').write_text(json.dumps(data,indent=2))
assert abs(rest-data['radii'][0]) < 0.001
assert abs(corrected-rest) < abs(bare-rest)

assert max(abs(a-b) for a,b in zip(data["radii"],data["blender"])) < 1e-6
