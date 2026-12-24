import sys
from mp import *; from shapes import *
OUT=S+'/try/out'; os.makedirs(OUT,exist_ok=True)
MAT=dict(Leaf=(.13,.34,.12),Moss=(.27,.46,.13),Bark=(.20,.10,.05),Wood=(.42,.21,.08),Stone=(.33,.34,.36),Skin=(.80,.47,.30),
 Scarf=(.80,.17,.05),Leather=(.15,.07,.035),Gold=(.85,.52,.10),Cream=(.80,.68,.46),Ink=(.02,.018,.02),Glow=(1,.62,.22))
def up(base,top,at=.55):
    def f(v,F):
        o=[]
        for q in F:
            a,b,c=[v[i] for i in q[:3]]; u=[b[i]-a[i] for i in range(3)]; w=[c[i]-a[i] for i in range(3)]
            n=[u[1]*w[2]-u[2]*w[1],u[2]*w[0]-u[0]*w[2],u[0]*w[1]-u[1]*w[0]]; l=math.sqrt(sum(k*k for k in n)) or 1
            o.append(top if n[1]/l>at else base)
        return o
    return f
def tree():
    m=Mesh(); m.loft([((0,0,0),.30,.30),((0,.16,0),.17,.17),((.02,.95,0),.12,.12)],7,'Bark',jit=.14,seed=4)
    for i,(y,r,h) in enumerate([(.70,.98,.95),(1.28,.78,.90),(1.84,.54,.95)]):
        m.loft([((0,y+.10,0),r*.45,r*.45),((0,y,0),r,r),((.02*i,y+h*.45,0),r*.55,r*.55),((.03*i,y+h,0),0,0)],9,'Leaf' if i<2 else 'Moss',turn=i*.35,jit=.09,seed=7+i)
    return m
def rock():
    m=Mesh(); m.ball((0,.26,0),.46,up('Stone','Moss',.72),sub=1,jit=.13,seed=11,squash=(1.15,.80,.95),floor=0)
    m.ball((.52,.12,.20),.21,up('Stone','Moss',.8),sub=0,jit=.12,seed=5,squash=(1,.85,1),floor=0); return m
def arch(x0,x1,r,y,mat,m,n=6,grow=0,depth=1.0):
    v=[];R=r+grow
    for x in(x0,x1): v+=[[x,y+math.sin(math.pi*k/n)*R*.8,-math.cos(math.pi*k/n)*R*depth] for k in range(n+1)]
    k=n+1; f=[[i,i+1,k+i+1,k+i] for i in range(n)]+[[n,0,k,k+n]]+[list(range(k))[::-1],list(range(k,2*k))]
    return m.part(v,f,mat)
def chest():
    m=Mesh(); m.box((0,.21,0),(.74,.36,.50),'Wood',taper=1.06)
    for x in(-.29,.29): m.box((x,.21,0),(.09,.38,.53),'Gold',taper=1.06)
    m.box((0,.035,0),(.80,.07,.56),'Leather'); m.box((0,.375,0),(.80,.05,.55),'Leather'); return m
def lid():
    m=Mesh(); arch(-.385,.385,.26,.40,'Wood',m)
    for x in(-.305,.305): arch(x-.05,x+.05,.26,.40,'Gold',m,grow=.018)
    m.box((0,.40,.275),(.13,.16,.05),'Gold'); m.box((0,.385,.304),(.035,.06,.015),'Ink'); return m
def lantern():
    m=Mesh(); m.loft([((0,0,0),.17,.17),((0,.09,0),.15,.15),((0,.13,0),.07,.07)],7,'Stone',jit=.06,seed=3)
    m.loft([((0,.10,0),.055,.055),((.01,.9,0),.045,.045),((0,1.62,0),.04,.04),((0,1.70,0),0,0)],6,'Bark',jit=.05,seed=2)
    m.loft([((-.10,1.48,0),.03,.03),((.40,1.56,0),.026,.026)],5,'Bark',axis='x'); m.loft([((.34,1.55,0),.010,.010),((.34,1.40,0),.010,.010)],4,'Leather')
    m.loft([((.34,1.30,0),.13,.13),((.34,1.42,0),0,0)],6,'Leather'); m.loft([((.34,1.08,0),.075,.075),((.34,1.30,0),.095,.095)],6,'Glow')
    m.loft([((.34,1.035,0),.10,.10),((.34,1.08,0),.10,.10)],6,'Leather')
    for k in range(3):
        t=2*math.pi*k/3; x,z=.34+.088*math.cos(t),.088*math.sin(t); m.loft([((x,1.07,z),.012,.012),((x,1.31,z),.012,.012)],4,'Leather')
    return m
def hero():
    m=Mesh()
    for s in(1,-1):
        x=.095*s
        m.loft([((x,.455,0),.066,.066),((x,.29,.006),.064,.066),((x,.235,.006),.064,.066),((x,.13,0),.060,.062)],6,'Leather')
        m.loft([((x,.20,0),.078,.080),((x,.07,.004),.080,.084)],6,'Bark'); m.box((x,.04,.035),(.150,.08,.235),'Bark',taper=.86,cut=.035)
        m.loft([((.13*s,.715,0),.070,.066),((.25*s,.715,0),.060,.056),((.30*s,.715,0),.057,.054),((.40*s,.715,0),.066,.064)],6,'Leaf',axis='x')
        m.loft([((.385*s,.715,0),.046,.044),((.42*s,.715,0),.056,.052),((.49*s,.715,.004),.046,.046),((.515*s,.715,.004),.025,.025)],6,'Skin',axis='x')
        m.box((.072*s,.985,.188),(.034,.060,.020),'Ink')
    m.loft([((0,.395,0),.236,.232),((0,.50,0),.176,.162),((0,.56,0),.150,.128),((0,.70,0),.160,.128),((0,.79,0),.095,.085)],8,'Leaf',turn=math.pi/8)
    m.loft([((0,.475,0),.182,.157),((0,.535,0),.166,.143)],8,'Leather',turn=math.pi/8); m.box((0,.505,.153),(.07,.07,.025),'Gold')
    m.loft([((0,.745,0),.150,.138),((0,.795,.004),.165,.155),((0,.835,0),.120,.115)],8,'Scarf',turn=math.pi/8); m.box((.10,.665,.142),(.075,.20,.028),'Scarf',taper=.85)
    m.ball((0,.985,.012),.195,'Skin',sub=1,squash=(1,.95,.95)); m.box((0,.945,.205),(.036,.034,.036),'Skin',taper=.7)
    # Hood: open at the face, with a tip that falls back.
    m.loft([((0,.83,-.055),.185,.165),((0,.97,-.062),.232,.190),((0,1.09,-.045),.222,.205),((0,1.20,-.055),.140,.150),((0,1.29,-.14),.060,.070),((0,1.30,-.25),0,0)],8,'Leaf',turn=math.pi/8)
    m.loft([((0,1.075,.10),.205,.115),((0,1.125,.085),.190,.115)],8,'Moss',turn=math.pi/8); return m
ASSETS={'Tree':tree,'Rock':rock,'Chest':chest,'Chest Lid':lid,'Lantern':lantern,'Hero':hero}
PLACE={'Tree':(-1.75,0,-.75),'Rock':(1.25,0,-.70),'Chest':(.85,0,.35),'Chest Lid':(.85,0,.35),'Lantern':(-.85,0,.05),'Hero':(0,0,.35)}
def build(m,place=True):
    m.call('scene_new',template='empty',name='Cozy Forest')
    slots={}; steps=[dict(op='material.add',materialID=k,name=k,settings=dict(baseColor=[*c,1],roughness=.45 if k=='Gold' else .85,metallic=.8 if k=='Gold' else 0,**({'emissive':[5,2.6,.8]} if k=='Glow' else {}))) for k,c in MAT.items()]
    for n,f in ASSETS.items():
        g=f(); steps.append(g.step(n,slots)); print(n,g.tris(),'triangles')
        if place: steps.append(dict(op='object.transform',id=n,translation=PLACE[n]))
    m.call('build_steps',steps=steps,label='Cozy forest set')
    m.call('build_steps',label='Shared colors',steps=[dict(op='material.assign',id=n,slot=i,materialID=k) for n,u in slots.items() for i,k in enumerate(u)])
