"""One project per asset at the origin, then detail levels, collision and a Godot GLB from the command line."""
from anim import *; import shutil
ALL=dict(ASSETS); PLACE.update({k:(0,0,0) for k in PLACE}); G=OUT+'/export'; shutil.rmtree(G,ignore_errors=True); os.makedirs(G+'/glb')
def cli(*a,ok=True):
    t=time.time(); r=subprocess.run([CLI,*a],capture_output=True,text=True,env=ENV); print(' ',' '.join(x.split('/')[-1] for x in a[:3]),'exit',r.returncode,round(time.time()-t,2),'s',(r.stderr or r.stdout).strip()[:700] if r.returncode else ''); return r
for name,parts in {'Hero':['Hero'],'Tree':['Tree'],'Rock':['Rock'],'Chest':['Chest','Chest Lid'],'Lantern':['Lantern']}.items():
    print('##',name); ASSETS.clear(); ASSETS.update({p:ALL[p] for p in parts}); m=MP(); build(m)
    if name=='Hero': rig(m); clips(m)
    src=f'{G}/{name}.macpoly'; m.call('scene_save',path=src); m.p.stdin.close(); m.p.wait(); cur=src
    for i,p in enumerate(parts):
        nxt=f'{G}/{name}-{i}.macpoly'
        r=cli('exchange','game-asset',cur,'--object',p,'--output',nxt,'--lods','0.5','--screen','0.15',*([] if name=='Hero' else ['--collision','convex']))
        if r.returncode==0: cur=nxt
    r=cli('exchange','preflight',cur,'--format','glb','--engine','godot'); print('   ',r.stdout.strip()[:900])
    cli('exchange','export',cur,'--format','glb','--engine','godot','--output',f'{G}/glb/{name}.glb','--allow-loss','lighting,animation,materials')
