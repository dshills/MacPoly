"""Check a Rowan character GLB and its mouth animation at 30 fps."""
import bpy,sys,json,time,pathlib,math
from mathutils import Vector
out = pathlib.Path(sys.argv[-1])
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.context.scene.render.fps=30
start=time.perf_counter()
assert bpy.ops.import_scene.gltf(filepath=str(out/'Rowan.glb'))=={'FINISHED'}
scene=bpy.context.scene
scene.frame_set(0)
rigs=[o for o in scene.objects if o.type=='ARMATURE']
meshes=[o for o in scene.objects if o.type=='MESH' and o.name.startswith('Rowan')]
t=time.perf_counter()-start
assert len(rigs)>0 and meshes
results=dict(blender=bpy.app.version_string,importSeconds=t,meshes=len(meshes),bones=sum(len(o.data.bones) for o in rigs),actions=len(bpy.data.actions),shapes=sum(len(o.data.shape_keys.key_blocks)-1 for o in meshes if o.data.shape_keys))
assert results['bones']>40
frames={}
for frame in (0,6,12,18,24):
 scene.frame_set(frame)
 dg=bpy.context.evaluated_depsgraph_get()
 positions=[]
 for src in meshes:
  obj=src.evaluated_get(dg)
  positions.extend([obj.matrix_world @ v.co for v in obj.data.vertices])
 assert positions and all(math.isfinite(x) for v in positions for x in v)
 xyz=list(zip(*positions))
 lo=[min(x) for x in xyz];hi=[max(x) for x in xyz]
 parts={}
 for src in meshes:
  obj=src.evaluated_get(dg)
  pts=[obj.matrix_world @ v.co for v in obj.data.vertices]
  xyz1=list(zip(*pts));parts[src.name]=dict(width=max(xyz1[0])-min(xyz1[0]),bottom=min(xyz1[2]),height=max(xyz1[2])-min(xyz1[2]))
 frames[frame]=dict(parts=parts,min=lo,max=hi,height=hi[2]-lo[2],vertices=len(positions))
results['frames']=frames
face=next(o for o in meshes if o.data.shape_keys and "jawOpen" in o.data.shape_keys.key_blocks)
keys=face.data.shape_keys.key_blocks
channels=['jawOpen','mouthSmileLeft','mouthSmileRight','mouthPucker']
samples={}
for f in (0,3,7,12,16):
 scene.frame_set(f)
 bpy.context.view_layer.update()
 samples[f]={ch:keys[ch].value if ch in keys else 0 for ch in channels}
expected = {0:(0,0,0,0), 3:(.82,.1,.1,0), 7:(.17,.61,.61,0), 12:(.44,0,0,.9), 16:(0,0,0,0)}
if '--baseline' in sys.argv:
 expected={f:(0,0,0,0) for f in expected}
errors=[abs(samples[f][ch]-expected[f][i]) for f in expected for i,ch in enumerate(channels)]
results['peakWeightError']=max(errors)
assert results['actions'] >= 1 and len(meshes)==3
assert max(errors) < 1e-6, samples
print(samples)
results['speech']=samples
print(results)
(out/'blender.json').write_text(json.dumps(results,indent=2))
