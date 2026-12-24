from anim import *
for k in list(ASSETS):
    if k!='Hero': del ASSETS[k]
PLACE['Hero']=(0,0,0)
m=MP(); build(m); rig(m); clips(m)
m.call('object_add_primitive',kind='cylinder',name='Ground',radius=1.2,height=.1,segments=24,translation=[0,-.05,0],material='Moss')
m.call('environment_set',preset='daylight',exposureStops=-.7,ambientIntensity=.7,backgroundColor=[.35,.5,.55]); m.call('object_add_light',kind='directional',name='Sun',intensity=2.6,color=[1,.86,.66],position=[4,5,5])
m.call('camera_frame_subject',objects=['Hero'],azimuthDegrees=62,elevationDegrees=8,distanceScale=2.7,name='Side')
for f in range(0,24,2): m.call('render_frame',ok=False,clip='Walk',frame=f,width=320,height=400,samples=4,png=f'{OUT}/walk{f:02}.png')
m.call('camera_frame_subject',objects=['Hero'],azimuthDegrees=20,elevationDegrees=8,distanceScale=2.7,name='Front')
for f in range(0,48,12): m.call('render_frame',ok=False,clip='Idle',frame=f,width=320,height=400,samples=4,png=f'{OUT}/idle{f:02}.png')
r=m.call('motion_trails',skeleton='Hero Rig',bones=['Foot.L','Toes.L','Hips'],clip='Walk'); print(json.dumps(r)[:1500])
print([x for x in m.log if x[1]][:5])
