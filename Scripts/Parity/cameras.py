import bpy, sys, json, math
from mathutils import Vector, Euler
from bpy_extras.object_utils import world_to_camera_view as see
mode, *paths = sys.argv[sys.argv.index('--')+1:]
P=[Vector(p) for p in ((0,0,0),(1,0,0.5),(-1,0.5,1),(0.4,-0.7,1.5))]
def setup():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s=bpy.context.scene; s.render.resolution_x,s.render.resolution_y=2390,1000; s.render.fps=24; s.frame_start,s.frame_end=1,25; return s
def measure(s):
    r={}
    for f in (1,13,25):
        s.frame_set(f)
        for o in s.objects:
            if o.type!='CAMERA': continue
            c=o.data; v=[list(see(s,o,p)) for p in P]
            r.setdefault(o.name,{})[f]=dict(view=v,sensor=[c.sensor_width,c.sensor_height],fit=c.sensor_fit,lens=c.lens,shift=[c.shift_x,c.shift_y],dof=c.dof.use_dof,focus=c.dof.focus_distance,fstop=c.dof.aperture_fstop,clip=[c.clip_start,c.clip_end],ortho=c.ortho_scale if c.type=='ORTHO' else None)
    return r
s=setup()
if mode=='make':
    for i,(n,kw) in enumerate([('Wide',dict(sensor_width=21.95,sensor_height=9.2,lens=32,shift_x=0.05,shift_y=-0.08)),('Tall',dict(sensor_fit='VERTICAL',sensor_width=24,sensor_height=18,lens=28,shift_y=0.1)),('Plain',dict(lens=50)),('Flat',dict(type='ORTHO',ortho_scale=6)),('Pull',dict(lens=35))]):
        c=bpy.data.cameras.new(n)
        for k,v in kw.items(): setattr(c,k,v)
        o=bpy.data.objects.new(n,c); s.collection.objects.link(o)
        a=0.7*i; o.location=(7*math.sin(a),-7*math.cos(a),3)
        o.rotation_euler=(Vector((0,0,0.5))-o.location).to_track_quat('-Z','Y').to_euler()
        if n in('Wide','Pull'): c.dof.use_dof=True; c.dof.focus_distance=5; c.dof.aperture_fstop=2
        if n=='Pull':
            c.keyframe_insert('lens',frame=1); c.dof.keyframe_insert('focus_distance',frame=1); o.keyframe_insert('location',frame=1)
            c.lens=70; c.dof.focus_distance=2; o.location.x+=1
            c.keyframe_insert('lens',frame=25); c.dof.keyframe_insert('focus_distance',frame=25); o.keyframe_insert('location',frame=25)
    json.dump(measure(s),open(paths[0]+'.json','w'))
    bpy.ops.export_scene.fbx(filepath=paths[0]+'.fbx',use_selection=False,bake_anim=True,bake_anim_use_all_actions=False,bake_anim_use_nla_strips=False,bake_anim_simplify_factor=0)
    bpy.ops.wm.alembic_export(filepath=paths[0]+'.abc',start=1,end=25)
else:
    want=json.load(open(paths[0]))
    for p in paths[1:]:
        s=setup()
        if p.endswith('.fbx'): bpy.ops.import_scene.fbx(filepath=p)
        else: bpy.ops.wm.alembic_import(filepath=p)
        s.render.resolution_x,s.render.resolution_y=2390,1000
        s.render.fps=24
        off=0
        acts=[a.frame_range for a in bpy.data.actions]
        print('FILE',p.split('/')[-1],'frames',{tuple(a) for a in acts}, s.frame_start, s.frame_end)
        got=measure(s)
        for n,frames in want.items():
            g=next((v for k,v in got.items() if k.startswith(n)),None)
            if g is None: print(' ',n,'MISSING',list(got)); continue
            for f,w in frames.items():
                h=g[int(f)]; d=max(abs(a-b) for x,y in zip(w['view'],h['view']) for a,b in zip(x[:2],y[:2]))
                print('  %-6s f%-3s off %.5f'%(n,f,d), {k:(w[k],h[k]) for k in ('sensor','fit','lens','shift','dof','focus','fstop','clip','ortho') if json.dumps(w[k])!=json.dumps(h[k]) and not (isinstance(w[k],float) and abs(w[k]-h[k])<1e-4)})
