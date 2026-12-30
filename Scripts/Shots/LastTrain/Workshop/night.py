"""Last Train. Run from a writable, empty studio directory."""
import os,sys,subprocess,json,random
from pathlib import Path
from array import array
from math import *
sys.path.insert(0,os.environ['MACPOLY_ROOT']+'/Scripts/examples')
from kit import *
from core import Scene
from math import *
os.environ.update(MACPOLY_ISOLATED_DEFAULTS='1',MACPOLY_RECOVERY_DIR=str(Path('Recovery').resolve()))
s=Scene('Last Train')
s.tool('scene_new',template='empty',name=s.name)
palette=[]
def paint(name,c,r=.28,m=.3,e=None):
    palette.append(s.material(name,c,r,m,**({'emissive':e} if e else {})))
    return len(palette)-1
def lamp(n,c,i=1):return paint(n,mul(c,.4),.24,.08,mul(c,i))
ink=paint('Carbon',(.008,.011,.014),.34,.46)
rubber=paint('Insulator',(.006,.007,.009),.67,.04)
iron=paint('Anodized',(.056,.072,.087),.278,.73)
zinc=paint('Zinc',(.28,.312,.32),.25,.77)
brass=paint('Oxide',(.22,.108,.047),.37,.57)
rust=paint('Rust',(.15,.036,.014),.69,.24)
ivory=paint('Enamel',(.599,.562,.455),.27,.23)
red=paint('Vermilion',(.507,.016,.004),.246,.28)
jade=paint('Petrol',(.005,.132,.127),.32,.285)
yellow=paint('Traffic',(.788,.386,.012),.271,.16)
indigo=paint('Indigo cloth',(.012,.027,.061),.84,.016)
ochre=paint('Waxed canvas',(.812,.295,.016),.408,.013)
glass=paint('Smoked glass',(.024,.068,.084),.101,.63)
blackglass=paint('Night glass',(.008,.019,.025),.146,.54)
wood=[paint('Cedar '+str(i),mul((.219,.079,.026),j),.448,.058) for i,j in enumerate([.28,.53,.71,.88,1.37])]
wall=[paint('Cement '+str(i),mul((.761,.792,.816),j),.68,.16) for i,j in enumerate([.089,.153,.266,.514,.94])]
dry=paint('Tarmac dry',(.403,.441,.448),.433,.18)
wet=paint('Tarmac film',(.19,.208,.228),.182,.265)
pool=paint('Tarmac pool',(.11,.134,.146),.088,.285)
mark=paint('Thermoplastic',(.467,.443,.374),.294,.187)
R=(1,.025,.005);W=(1,.47,.153);T=(.025,.748,1);P=(1,.037,.235);C=(.485,.803,1)
tubeRed=lamp('Neon scarlet',R,9)
amber=lamp('Tungsten',W,7)
white=lamp('Daylight',C,4.4)
aqua=lamp('Argon',T,4.6)
rose=lamp('Rose',P,4)
paper=lamp('Washoku',(1,.129,.026),2.45)
honey=lamp('Shaded bulb',(1,.284,.063),1.21)
sodium=lamp('Platform',(1,.611,.321),2.47)
blue=lamp('TV light',(.112,.437,.644),.67)
dim=lamp('Hallway',(.668,.387,.226),.43)
fluor=lamp('Cool lamp',(.324,.712,.693),1.21)
drizzle=lamp("Drizzle",(.276,.601,.786),.39)
silk=paint('Oil silk',(.662,.008,.009),.325,.072,(.414,.004,.001))
dusk=paint('Oil silk shadow',(.551,.007,.004),.318,.076,(.322,.002,.001))
coat=paint('Gabardine',(.066,.092,.103),.521,.08)
hide=paint('Luggage',(.133,.048,.019),.408,.098)
dye=paint('Taisho dye',(.018,.026,.055),.581,.012)
windowpane=paint('Shopfront',(.902,.967,.981),.035,0)
drop=paint('Rain bead',(.924,.96,.98),.025,.013)
chef=paint('Apron',(.587,.536,.421),.732,0)
face=paint('Skin',(.399,.194,.107),.561,0)
denim=paint('Denim',(.018,.037,.056),.721,.014)
tea=paint('Maccha',(.038,.079,.024),.486,.045)
leaves=paint('Ivy',(.082,.179,.059),.357,.06)
lumen=lamp('Bulb',(1,.459,.157),14)
wool=paint('Wool',(.127,.021,.029),.887,.049)
raincoat=paint('Twill',(.108,.164,.184),.701,.03)
cord=paint('Stitching',(.286,.195,.113),.763,.01)
hair=paint('Raven',(.014,.009,.008),.418,.067)
brown=paint('Sable',(.031,.016,.009),.536,.041)
belt=paint('Saddle',(.129,.051,.021),.542,.059)
steel=paint('Fasteners',(.504,.336,.159),.271,.73)
facing=paint('Facing',(.064,.103,.115),.55,.0)
cuff=paint('Sleeving',(.045,.064,.071),.64,0)
merino=paint('Merino',(.279,.038,.028),.83,0)
hem=paint('Hem',(.433,.108,.055),.82,0)
chestnut=paint('Chestnut',(.244,.09,.047),.511,0)
warmSkin=paint('Palm',(.482,.245,.157),.49,0)
blush=paint('Knuckles',(.488,.206,.126),.55,0)
nail=paint('Nail',(.643,.342,.266),.27,0)
nailTip=paint('Nail tip',(.682,.457,.367),.42,0)
crease=paint('Skin fold',(.396,.167,.083),.67,0)
irisKey=lamp('Lantern in cornea',(1,.813,.587),4.85)
irisFill=lamp('Station in cornea',(.386,.819,1),1.71)
meniscus=lamp('Lid moisture',(.812,.548,.325),.568)
prints=[lamp('Print '+str(i),(1,1,1),j) for i,j in enumerate([.013,.39,2.36,5.18,9.3])]
def camera(name,eye,look,focal):
    s.tool('object_add_camera',name=name,position=list(eye),target=list(look),focalLengthMM=focal,setActive=True)
def area(name,p,c,i,w,h,target=(0,0,0)):
    s.tool('object_add_light',name=name,kind='area',position=list(p),target=list(target),color=list(c),intensity=i,width=w,height=h,castsShadows=True)
def point(name,p,c,i):s.tool('object_add_light',name=name,kind='point',position=list(p),color=list(c),intensity=i,castsShadows=True)
s.tool('environment_set',preset='studio',ambientIntensity=.041,exposureStops=-1.065,hdriVisibleInBackground=False,backgroundColor=[.01,.03,.054])
s.tool('configure_atmosphere',fogDensity=.042,fogColor=[.036,.092,.113],fogHeightFalloff=.016,fogBaseHeight=0,fogStartDistance=6.2,fogMaxOpacity=.954)
s.tool('configure_post_process',preset='cinema',toneMapper='aces',bloomIntensity=.485,bloomSpread=.043,bloomThreshold=.373,vignetteIntensity=.269,anamorphicGlare=.14,chromaticAberration=0.0)
area('Shop',(-2.87,2.24,-.21),(1,.295,.081),6,2.85,.52,(0,0,-.54))
area('Icebox',(2.84,2.4,-.97),(.34,.686,.91),7.4,2.8,.49,(0,.04,-.1))
area('Station',(0,6.92,-14),(.04,.73,1),24,4.4,1.38,(0,0,-7.8))
area('Crossing',(-2,3.6,-10.8),P,4,1.5,2.24,(1,.15,-7))
area('Sky fill',(0,10.42,1),(.203,.44,.74),10,6,9,(0,0,-3))
point('Taisho',(-2.29,2.29,1.27),(1,.168,.032),1.38)
point('Exit',(1.87,2.62,-6.55),(.071,.858,1),3.25)
point('Records',(-2.05,3.7,-4.5),R,3.1)
area('Inside',(-3.51,2.73,1.04),(.99,.336,.117),6.1,1.41,1.07,(-3.45,.71,.33))
point('Wash',(2.41,2.15,1.69),(.17,.716,.888),.83)
area('Horizon',(.04,3.91,-20),(.365,.806,.899),21,4,.74,(0,1,-12))
area('Lantern side',(-2.358,1.698,-.65),(1,.254,.038),3,.549,1.36,(-3.59,1.14,0))
area('Rim',(1.84,2.788,-5.79),(.266,.701,1),12,.62,1.14,(-.22,.96,-3.12))
area('Awning',(-1.613,3.261,-3.467),(1,.072,.041),5.6,.824,1.16,(-.248,1.321,-3.329))
area('Sleeves',(-1.79,2.445,.424),(1,.309,.107),7.4,.57,1.084,(-.34,1.43,-3.74))
area('Curb',(2.29,2.163,-2.817),(.271,.684,1),3.4,.37,.763,(2.67,.62,-1.247))
point('Soup steam',(-3.465,1.588,.053),(1,.526,.192),2.6)
point('Street steam',(2.197,.669,-5.575),(.266,.824,.959),5)
area('Lantern bounce',(-2.601,2.07,.637),(1,.304,.061),3.2,1.05,.419,(-2.29,.5,1.162))
area('Deli',(-4.6,1.976,-.767),(1,.669,.354),10.6,1.256,.438,(-2.53,.812,1.175))
area('Bar door',(-2.913,1.897,-6.583),(1,.213,.042),6.9,1.652,1.344,(1,.02,-4.43))
area('Downstairs',(1.696,2.728,-13.122),(.142,.782,.789),6.1,1.43,1.293,(.35,.05,-8.089))
area('Steps',(-.711,3.688,-16.04),(.849,.545,.316),4.49,1.942,1.12,(.12,.03,-13.03))
point('Noren',(-2.393,1.664,1.625),(1,.295,.039),.698)
area('Rim on umbrella',(-1.286,2.251,-4.506),(.999,.431,.157),3.4,.63,1.42,(-.248,1.252,-2.697))
area('Coat folds',(.899,2.42,.831),(.483,.623,.729),5.45,1.551,2.73,(-.178,1.251,-2.697))
area('Noodle shop spill',(-1.16,1.825,-1.979),(1,.587,.369),5.68,.603,.399,(-.298,1.63,-2.68))
area('Platform blue',(.384,1.57,-2.991),(.14,.609,1),2.72,.174,.413,(-.341,1.648,-2.642))
area('Ticket window',(.046,1.675,-1.61),(.533,.802,1),2.67,.265,.125,(-.324,1.632,-2.645))
area('Rain bounce',(-.046,1.342,-1.804),(.478,.741,1),1.15,.382,.618,(-.362,1.54,-2.58))
area('Lantern reflection',(-.655,1.699,-2.27),(1,.716,.409),.235,.082,.113,(-.29,1.634,-2.643))
area('Bar till',(-3.489,1.82,1.212),(1,.536,.301),.97,.468,.28,(-3.26,1.48,.54))
area('Sign spill',(-2.592,1.77,.122),(.34,.717,1),.57,.294,.482,(-3.297,1.44,.53))
camera('Between trains',(-.08,1.601,-1.218),(-.30,1.594,-2.630),83)
camera('Umbrella',(.507,1.261,6.3),(-.156,1.094,-2.734),131)
camera('Supper',(.507,1.261,6.3),(-3.029,1.243,.075),78)
camera('Arcade',(.507,1.261,6.3),(-.31,1.758,-6.62),27.2)
camera('Midnight',(.507,1.261,6.3),(-.231,2.655,-6.5),25.1)
base=Path('Rig.macpoly').resolve()
project=Path('Last Train.macpoly').resolve()
def rig():
    exec(Path("mist.py").read_text(),globals())
    print(s._run(s.calls+[('scene_save',{'path':str(base)})],150)[-1].__class__)
def render():
    name,w,h,spp=sys.argv[2:6]
    s.camera='Midnight'
    s.denoise=os.getenv('CLEAN','1')=='1';s.bounces=3;s.fstop=6.3;s.focus=9.13
    calls=[('scene_open',{'path':str(project)})]
    if len(sys.argv)==9:
        s.camera=sys.argv[6];s.fstop=float(sys.argv[7]);s.focus=float(sys.argv[8])
    if len(sys.argv)>9:
        eye=tuple(map(float,sys.argv[6:9])); look=tuple(map(float,sys.argv[9:12]))
        s.camera='Portrait'
        camera(s.camera,eye,look,float(sys.argv[12]))
        calls+=s.calls[-1:]
        s.fstop=float(sys.argv[13]);s.focus=length(sub(eye,look))
    out=Path(name+'.png').resolve()
    print(s._run(calls+[s._render(out,int(w),int(h),int(spp))],2400)[-1].__class__,out)
if sys.argv[1]=='rig':rig();quit()
if sys.argv[1]=='shoot':render();quit()
rng=random.Random(5311)
rand=rng.random
parts=[]
cast=[]
out=open('parts.bin','wb')
def part(name,m):
    m.clean()
    used=sorted(set(m.slots))
    index={k:i for i,k in enumerate(used)}
    parts.append(dict(name=name,slots=[palette[i] for i in used],n=len(m.points),f=len(m.faces),c=sum(map(len,m.faces))))
    for code,data in [('f',(v for p in m.points for v in p)),('I',map(len,m.faces)),('I',(v for f in m.faces for v in f)),('I',(index[i] for i in m.slots)),('I',m.smooth)]:
        array(code,data).tofile(out)
def span(n):return [i/n for i in range(n+1)]
def polar(r,a,z=0):return (r*cos(a),r*sin(a),z)
from ctypes import CDLL,c_double
rough=CDLL('./rough.dylib')
fb=rough.fb;fb.argtypes=[c_double,c_double];fb.restype=c_double
pick=rng.choice
U=rng.uniform
atlas=json.load(open('type.json'))
m=Mesh(); lettering=Mesh();uv=[]
def finish(name):
    global m
    if m.faces:part(name,m)
    m=Mesh()
def letters():
    part('Street - lettering',lettering)
    assert len(uv)==sum(map(len,lettering.faces))*2
    array('f',uv).tofile(out)
def B(x,y,z,w,h,d,k,b=0,rot=(0,0,0)):
    m.join(box(w,h,d,b,2,k),add((x,y,z),rotate((0,-h/2,0),rot)),rot=rot)
def rod(p,q,r,k,n=8):
    if length(sub(p,q))>.0001: m.join(tube([p,q],r,n,k))
def path(ps,r,k,n=6):
    m.join(tube(ps,r,n,k,caps=False))
def ball(p,r,k,sc=1,n=12):m.join(sphere(r,n,n//2,k),p,scale=sc)
def cyl(x,y,z,r,h,k,n=16,b=0):m.join(cylinder(r,h,n,bevel=b,slot=k),(x,y,z))
def label(n,x,y,z,w,h,side=0,power=2):
    u,v,U,V=atlas[n]; face=[]
    for i,j in [(-1,-1),(1,-1),(1,1),(-1,1)]:
        face.append(lettering.point((x+(i*w/2 if not side else 0),y+j*h/2,z+side*i*w/2)))
        uv.extend([(u if i<0 else U)/2048,(V if j<0 else v)/2048])
    lettering.face(face,prints[power])
def billboard(n,x,y,z,w,h,side=0,power=2):
    B(x+side*.08,y,z,.16 if side else w+.064,h+.066,w+.064 if side else .16,iron,.018)
    label(n,x,y,z if side else z+.081,w,h,side,power)
    if not side:
        for yy in (y-h*.328,y+h*.328):
            rod((x,yy,z-.023),(copysign(3.64,x),yy,z-.023),.047,iron)
            B(x,yy,z-.09,w+.024,.073,.06,zinc)
def end():
    letters()
    out.close()
    Path('parts.json').write_text(json.dumps(parts))
    Path('cast.json').write_text(json.dumps(cast))
    subprocess.run(['./Model',str(base),str(project)],check=True)
def roadway():
    def place(x,z):
        h=.0031*fb(1.56*x,1.87*z)+.00148*fb(7.61*x,8.38*z)+.00047*fb(36*x,49*z)
        return (x, max(-.0008,h)+.00029*fb(49*x,48*z),z)
    m.grid([[place(2.59*(2*a-1),6.86-32*t**1.73) for a in span(337)] for t in span(580)])
    for i,f in enumerate(m.faces):
        x,y,z=m.points[f[0]]
        q=fb(x*.74-.115*z,.86*z)
        m.slots[i]=pool if y<-.000749 else wet
    B(0,-.126,-23,58,.2,88,wet)
    for d in [-1,1]:
        B(d*4.06,.013,-8,3.17,.089,33,wall[1])
        for i in range(58):
            z=6-i*.54
            B(2.48*d,.045,z,.201,.14,.535,pick(wall[1:4]),.009)
            for j in range(2):B((2.775+.411*j)*d,.066,z,.406,.088,.535,pick(wall[1:4]),.005)
            if i%5==0:
                B(d*2.219,.007,z,.245,.012,.5,ink)
                for k in range(13):B(d*2.22,.014,z+(k-6)*.038,.235,.012,.017,iron)
            if i%5!=4:B(d*1.994,.003,z,.078,.003,.542,mark)
    for x,z in [(-.74,3.23),(1.07,-3.05),(-.24,-10.7)]:
        cyl(x,.001,z,.412,.006,iron,80)
        for rr,k in [(.403,zinc),(.382,rubber),(.335,rubber),(.112,ink),(.097,zinc)]:
            m.join(torus(rr,.005,72,6,k),(x,.008,z))
        for j in range(6):
            r=.146+.031*j
            for k in range(37):
                a=(k+.5*(j%2))*tau/37
                B(x+r*sin(a),.008,z+r*cos(a),.015,.007,.018,ink,0,(0,degrees(a)+33,0))
    finish('Street - Rain')
def tower(side,z,w,h):
    x=side*3.65
    B(x+3.12*side,(h+3.09)/2,z,6.24,h-3.09,w-.038,pick(wall[:4]))
    for i in range(int((h-2.86)/3)):
        y=3.2+3*i
        B(x-.072*side,y,z,.238,.19,w,iron)
        for j in range(4):
            zz=z+(j-1.5)*w/4
            B(x-.077*side,y+1.19,zz,.149,1.815,w*.206,ink)
            k=pick([glass,blackglass,blackglass,blackglass,glass,glass,dim,blue])
            B(x-.16*side,y+1.19,zz,.026,1.715,w*.194,k)
            for yy in [y+.74,y+1.94]:B(x-.195*side,yy,zz,.052,.041,w*.2,iron)
            B(x-.18*side,y+1.17,zz,.042,1.757,.044,iron)
        if rand()<.49:
            B(x-.39*side,y,z,.88,.168,w,wall[1])
            B(x-.797*side,y+1,z,.068,.084,w,iron)
            for j in range(34):B(x-.79*side,y+.5,z+(j/34-.5)*w,.025,1,.027,iron)
    for sign in [-1,1]:
        zz=z+sign*(w/2-.21)
        rod((x-side*.208,.16,zz),(x-side*.208,h,zz),.081,iron,12)
        for j in range(int(h)):cyl(x-side*.208,j+.5,zz,.097,.056,zinc)
def rows():
    for d in [-1,1]:
        for i in range(5):
            z=.25-i*5.72+(d>0)*.935
            tower(d,z,5.71,U(9.6,18.2))
            if i==0:continue
            if i==1 and d>0:continue
            for j in range(7):
                zz=z+(j-3)*.737
                B(3.509*d,1.51,zz,.23,2.8,.749,iron)
                k=pick([glass,blackglass,blue,honey,fluor,dim])
                B(3.381*d,1.66,zz,.019,2.36,.654,k)
                for yy in [.65,1.234,2.35]:B(3.356*d,yy,zz,.075,.04,.693,iron)
                if rand()<.62:label('poster'+str(rng.randrange(8)),3.338*d,1.59,zz,.486,.83,d,1)
            billboard(pick(['city','market','cyber','live','sale','ramen']),d*3.21,2.84,z,4.05,.66,d)
            B(d*3.21,2.407,z,.92,.093,5.2,iron)
            B(d*2.786,2.36,z,.072,.049,4.25,pick([rose,tubeRed,white,amber,aqua]))
        finish(('Arcade' if d>0 else 'Noodle bar')+' - Upper floors')
    for n,x,y,z,w,h,k in [('noodle',-2.489,5.51,-.94,.873,3.43,2),('sound',2.449,6.18,-1.684,.876,4.69,3),('med',2.308,3.963,-5.04,.53,2.73,2),('hotel',-2.64,7.13,-6.16,.95,4.1,3),('food',-1.962,3.74,-3.16,.48,2.19,3),('bar',-2.383,3.45,-8.3,.645,2.46,2),('tech',2.45,7.82,-9.38,1.26,5,2),('eye',-2.21,11.17,-10.51,1.137,5.73,3),('music',2.381,3.82,-11.16,.611,2.87,3),('rail',2.94,3.39,-16.41,.82,3.1,3),('record',-2.956,3.27,-13.75,.72,3.26,3)]:
        billboard(n,x,y,z,w,h,0,k)
    finish('Street - Light boxes')
def skyline():
    for i in range(42):
        x=U(-25,25);z=-U(29,83);w=U(5,12);h=U(22,78)
        B(x,h/2,z-4,w,h,8,wall[0])
        for j in range(int(h/2.76)):
            for k in range(12):
                if rand()<.43:continue
                B(x+(k-5.5)*w/12,1.57+j*2.76,z,.059*w,U(.69,1.34),.12,pick([blue,dim,fluor,dim,blue,blackglass,glass]))
        for dx in [-.475,.475]:
            B(x+dx*w,h*.53,z,.063,h*.91,.135,pick([aqua,blue,rose,iron]))
            ball((x+dx*w,h+.26,z),.177,tubeRed)
    finish('Midnight - Skyline')
def loadset(name):
    exec(compile(Path(name+'.py').read_text(),name+'.py','exec'),globals())
roadway()
rows()
skyline()
for script in ['shop','terminal','grid','tailor','passenger','curbs','rain','people','detail','glance']:
    rng.seed(54+len(script)*13)
    loadset(script)
end()
