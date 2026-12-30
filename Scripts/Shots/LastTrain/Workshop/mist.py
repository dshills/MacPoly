# Steam rising across the window and the roadside exhaust. Bake through the current scene host.
def vapour(name,source,centre,size,scale,frames,rate,density,lift,seed):
    n=name+' outlet'
    s.mesh(n,sphere(1,12,7),'Carbon',source,scale=scale)
    s.tool('objects_edit',objects=[n],visible=False,renderVisible=False)
    s.tool('scene_volume',action='add',kind='smoke',name=name,position=list(centre),size=list(size),cells=44,
           startFrame=-frames,endFrame=0,openSides=['left','right','bottom','top','back','front'],
           emitters=[dict(object=n,smoke=rate,heat=3.6,speed=.21)],obstacles=[],weight=.15,
           buoyancy=lift,turbulence=3.5,swirl=1.4,fade=1.58,cooling=1.27,density=density,
           anisotropy=.30,color=[.892,.925,.945],seed=seed)
    s.tool('volume_bake',action='run',object=name)
vapour('Broth',(-3.43,1.283,.39),(-3.29,1.966,.33),(1.8,1.92,1.32),(.19,.126,.143),39,17,2.65,2.3,12)
vapour('Exhaust',(2.137,.132,-4.8),(1.877,1.014,-4.776),(2.35,2.5,2.59),(.167,.183,.314),43,13,1.81,2.3,76)
