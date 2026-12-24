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
    walk(m)
def shin(hip,ank,a=.1789,b=.1773):
    """Angle of the shin in the side view, knee forward."""
    y,z=ank[0]-hip[0],ank[1]-hip[1]; d=min(math.hypot(y,z),(a+b)*.9995); base=math.atan2(z,-y)
    bend=math.acos(max(-1,min(1,(b*b+d*d-a*a)/(2*b*d)))); return base-bend
def ease(x): x=max(0,min(1,x)); return x*x*(3-2*x)
def walk(m,name='Walk',frames=24,stride=.125,lift=.05):
    """Heel strike, flat, push off with the toes, swing. Hips sink onto each step, sway over it and turn with it."""
    m.call('clip_create',name=name,startFrame=0,endFrame=frames-1,fps=24,terminalKeyFrame=frames)
    pi=math.pi; rest=shin((.4405,0),(.085,0))
    def foot(u):
        u%=1
        if u<.6:
            z=stride*(1-2*u/.6); up=20*(1-ease(u/.12))-34*ease((u-.38)/.22); y=0
        else:
            k=(u-.6)/.4; z=stride*(-1+2*ease(k)); up=-34+54*ease(k*1.15); y=lift*math.sin(pi*k)
        a=math.radians(abs(up)); return y+max(0,.085*(math.cos(a)-1)+.085*math.sin(a)),z,up
    for f in range(0,frames+1,2):
        c=(f%frames)/frames; t=2*pi*c; mv={}; turns=[]
        hy=-.030-.013*math.cos(2*(t-.55)); hx=.013*math.sin(t+.35)
        mv['Hips']=(hx,hy,0)
        turns+=[('Hips',[0,1,0],-7*math.cos(t)),('Hips',[0,0,1],2.5*math.sin(t)),('Chest',[0,1,0],14*math.cos(t)),('Chest',[1,0,0],5+1.5*math.cos(2*t-.8)),('Head',[0,1,0],-6*math.cos(t)),('Head',[1,0,0],-3-2*math.cos(2*t-1.4))]
        for s,k,ph in(('L',1,0),('R',-1,.5)):
            y,z,up=foot(c+ph); mv['Foot.'+s]=(0,y,z)
            now=shin((.4405+hy,0),(.085+y,z)); turns.append(('Foot.'+s,[1,0,0],math.degrees(now-rest)-up))
            w=-math.cos(t+2*pi*ph-.25)
            mv['Hand.'+s]=(-.150*k-.030*k*max(0,w),-.215+.055*max(0,w)+.012*max(0,-w),.015+(.15 if w>0 else .105)*w)
        pose(m,name,f,mv,turns)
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
