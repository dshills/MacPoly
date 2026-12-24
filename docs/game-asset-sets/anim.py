from set1 import *
def rig(m):
    """Bones for the hero, then an idle and a walk. The rig lives where the hero stands."""
    X,Y,Z=PLACE['Hero']; w=lambda x,y,z:[X+x,Y+y,Z+z]
    r=m.call('rig_add_human',object='Hero',name='Hero Rig',markers=dict(hips=w(0,.46,0),spine=w(0,.55,0),neck=w(0,.80,0),shoulder=w(.13,.715,0),elbow=w(.275,.715,-.004),wrist=w(.41,.715,0),knee=w(.095,.262,.010),ankle=w(.095,.085,0)))
    print('RIG',json.dumps(r)[:700])
def pose(m,clip,frame,moves,turns):
    """Every key starts from rest, so nothing adds up between keys."""
    a=dict(skeleton='Hero Rig')
    m.call('rig_pose_edit',ok=False,action='reset',clip=clip,frame=frame,**a)
    for b,o in moves.items(): m.call('rig_pose_edit',action='move',bones=[b],offset=[c if any(abs(q)>1e-5 for q in o) else 2e-5 for c in o],clip=clip,frame=frame,**a)
    for b,ax,d in turns: m.call('rig_pose_edit',action='rotate',bones=[b],axis=ax,degrees=(d if abs(d)>.02 else .02),clip=clip,frame=frame,**a)
def clips(m):
    pi=math.pi
    m.call('clip_create',name='Idle',startFrame=0,endFrame=47,fps=24,terminalKeyFrame=48)
    for f in range(0,49,8):
        b=math.sin(2*pi*f/48); 
        pose(m,'Idle',f,{'Hips':(0,-.006+.006*b,0),'Hand.L':(-.145,-.232+.006*b,.035),'Hand.R':(.145,-.232+.006*b,.035)},[('Chest',[1,0,0],-1.5*b),('Head',[0,1,0],5*math.sin(2*pi*f/48+.8))])
    m.call('clip_create',name='Walk',startFrame=0,endFrame=23,fps=24,terminalKeyFrame=24)
    for f in range(0,25,3):
        t=2*pi*f/24; mv={}
        for s,ph in(('L',0),('R',pi)):
            u=t+ph; z=.125*math.cos(u); y=.075*max(0,-math.sin(u))
            mv['Foot.'+s]=(0,y,z); k=1 if s=='L' else -1
            mv['Hand.'+s]=(-.150*k,-.222+.02*abs(math.cos(u)),-.13*math.cos(u)+.02)
        mv['Hips']=(0,-.018-.012*math.cos(2*t),0)
        pose(m,'Walk',f,mv,[('Chest',[0,1,0],-6*math.cos(t)),('Chest',[1,0,0],4),('Head',[0,1,0],4*math.cos(t))])
if __name__=='__main__':
    m=MP(); build(m); rig(m); clips(m)
    m.call('object_add_primitive',kind='cylinder',name='Ground',radius=3.4,height=.2,segments=28,translation=[0,-.1,0],material='Moss')
    m.call('environment_set',preset='sunset',exposureStops=-.9,ambientIntensity=.55,hdriVisibleInBackground=True,hdriBackgroundBlur=.5)
    m.call('object_add_light',kind='directional',name='Sun',intensity=2.6,color=[1,.78,.52],position=[-4,4.5,5])
    m.call('scene_save',path=OUT+'/Set.macpoly')
    m.call('camera_frame_subject',objects=[*ASSETS],azimuthDegrees=8,elevationDegrees=12,distanceScale=3.1,name='Wide')
    m.call('render_frame',ok=False,clip='Idle',frame=8,width=1280,height=800,samples=4,png=OUT+'/set.png')
    m.call('camera_frame_subject',objects=['Hero'],azimuthDegrees=60,elevationDegrees=8,distanceScale=3.0,name='Side')
    for f in range(0,24,3): m.call('render_frame',ok=False,clip='Walk',frame=f,width=320,height=400,samples=4,png=f'{OUT}/walk{f:02}.png')
    m.call('render_frame',ok=False,clip='Idle',frame=0,width=640,height=800,samples=4,png=OUT+'/idle.png')
    print(json.dumps(m.call('scene_validate',ok=False))[:600]); print(sum(x[2] for x in m.log),'s in',len(m.log),'calls; refused',[x for x in m.log if x[1]])
