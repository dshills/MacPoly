"""Build pose fields on the fitted Mira cage in mm. Emit real editable morph deltas."""
from pathlib import Path
import numpy as np
from scipy.spatial import cKDTree

def curve(a,b,x):
    s=np.clip((x-a)/(b-a),0,1)
    return s*s*(3-2*s)

def bell(x):
    return np.exp(-x*x)

def read(name):
    return np.fromfile(name+'.bin').reshape(-1,3)*1000

records=[]
def write(n,label,d,initial=0,moving=True):
    assert d.shape==read(n).shape and np.isfinite(d).all()
    stem='field'+str(len(records))
    a=np.round(d*1e-3,8)
    if np.any(a):
        a.tofile(stem)
        records.append([n,label,stem,str(initial),'take' if moving else 'fixed'])

p=read("Head")
assert len(p)==7822
sx,y,z=p.T
x=np.abs(sx)
side=np.sign(sx)
front=curve(-13,15,z)
def spot(a,b,w,h):
    return bell((x-a)/w)*bell((y-b)/h)*front

def sculpt(label,dx=0,dy=0,dz=0):
    d=np.column_stack([sx*0+side*dx,y*0+dy,z*0+dz])
    # Keep the lash supports and the orbit free of unrelated shape offsets.
    w=curve(1,1.62,np.hypot((x-31.45)/16,(y+6.7)/11))
    w[-272:]=0
    write("Head","Portrait • "+label,d*w[:,None],moving=False)

sculpt("Jaw width",4.3*spot(54,-89,24,37)*curve(-120,-40,z),0,-0.6*spot(53,-88,20,30))
sculpt("Chin projection",dz=4*spot(0,-107,31,19))
sculpt("Chin breadth",3.2*spot(20,-105,15,18)*curve(0,15,x))
sculpt("Malar volume",0.9*spot(45,-36,21,19),0.8*spot(39,-37,22,20),3*spot(38,-37,25,22))
sculpt("Nose projection",dz=3.2*spot(0,-38,18,16))
sculpt("Alar width",2.5*spot(15,-42,11,10)*curve(0,10,x))
sculpt("Mouth width",3.0*spot(24,-65,18,14)*curve(0,17,x))
sculpt("Lip fullness",0,0.75*np.tanh((y+64)/3)*spot(0,-65,22,8),1.9*spot(0,-65,24,8))

# A small closed-lip smile, stronger on the left side of the performer.
corner=spot(26,-64,19,14)*curve(0,20,x)*(1+side*.14)
cheek=spot(39,-42,22,17)
mouth=spot(0,-65,26,11)
fold=spot(23,-44,6,13)
lift=curve(-16,-29,y)
smile=np.column_stack([side*(3.9*corner+.92*cheek+.075*x*mouth),4.35*corner+3.3*cheek-.52*mouth,3.05*cheek-2.45*corner-.86*fold-.8*mouth])*lift[:,None]
smile[-272:]=0

write('Head','Breathe',np.column_stack([sx*.003,1.75+sx*0,1.0+sx*0])*curve(-110,-189,y)[:,None])
for n in ['Head','Brow guides']:
    v=read(n)
    xx,yy,zz=v.T
    strength=curve(-1,8,zz)*curve(1,10,yy)*bell((abs(xx)-29)/22)*bell((yy-12)/15)*(1-.18*np.sign(xx))
    write(n,'Lift',np.column_stack([-.012*xx*strength,2.35*strength,-.48*strength]))

# Four support strips on each eyelid. Match the front of the spherical
# cornea, the sclera outside it and a low, curved line of contact.
base=p[-272:].reshape(2,4,34,3)
ids=np.arange(34)
upper=(ids<=9)|(ids>=27)
def lids(kind):
    d=np.zeros_like(p)
    for k,sign in enumerate([-1,1]):
        mid=np.array([sign*31.45, -6.95 if k==0 else -6.5, 2.0 if k==0 else 2.65])
        a=base[k,1]-mid
        u=a[:,0]*sign/13.05
        edge=np.maximum(0,1-u*u)**.74
        center=-.82+.47*u-(.85+.95*curve(-1,-.4,u))*edge
        rest=np.where(upper,-.48+.38*u,.1)*edge
        close=(center-a[:,1]+np.where(upper,-.15,.15)*edge)*curve(1.08,.84,abs(u))
        yy={'Rest':rest,'Blink':close-rest,'Clearance':np.zeros_like(rest)}[kind]
        def cap(h):
            r=np.hypot(a[:,0],h)
            return np.maximum(np.sqrt(np.maximum(0,14.4**2-r*r)),7.07+np.sqrt(np.maximum(0,8.5**2-r*r)))
        start=a[:,1]
        final=start+close
        openY=start+rest
        def shift(h):
            return (cap(h)-cap(start)+.49*edge)
        zz={'Rest':shift(openY),'Blink':shift(final)-shift(openY)+.24*edge,
            'Clearance':np.maximum(0,cap((openY+final)/2)-(cap(final)+cap(openY))/2)*.95}[kind]
        diff=np.column_stack([u*0,yy,zz])
        band=d[-272:].reshape(base.shape)[k]
        for j in range(4):
            band[j]=diff
        # Ease displacement into the original brow and upper cheek.
        near=p[:-272]
        dist,index=cKDTree(base[k,0]).query(near,k=34)
        weights=np.exp(-dist**2/44)
        weights/=np.maximum(weights.sum(1,keepdims=True),1e-15)
        w=curve(14,0,dist[:,0])
        d[:-272]+=w[:,None]*(weights[:,:,None]*diff[index]).sum(1)
    return d

def limit(delta,param):
    j=np.floor(param).astype(int)
    t=param-j
    weights=[(1-t)**3,4-6*t*t+3*t**3,1+3*t+3*t*t-3*t**3,t**3]
    return sum(w[:,None]*delta[(j+i-1)%34] for i,w in enumerate(weights))/6

for kind in ['Rest','Blink','Clearance','Recognition']:
    if kind=='Recognition':
        # Cheek lift pushes the outer third of the lower lid up and in.
        d=smile.copy()
        for k,sign in enumerate([-1,1]):
            a=base[k,1]
            u=(a[:,0]*sign-31.45)/13.05
            arc=np.maximum(0,1-u*u)**.64
            rise=np.where(upper,.08-.27*arc,1.02*arc+.08)*curve(-1,.34,u)*(1+sign*.14)
            offset=np.stack([-.22*sign*rise,rise,.31*rise],axis=1)
            d[-272:].reshape(base.shape)[k]=offset
            dist,index=cKDTree(base[k,0]).query(p[:-272],k=34)
            weight=np.exp(-dist**2/44)
            weight/=np.maximum(1e-15,weight.sum(1,keepdims=True))
            d[:-272]+=curve(12,1,dist[:,0])[:,None]*(weight[:,:,None]*offset[index]).sum(1)
    else:
        d=lids(kind)
    def add(n,v):
        write(n,kind,v,initial=int(kind=='Rest'),moving=kind!='Rest')
    add('Head',d)
    rings=d[-272:].reshape(base.shape)[:,1]
    for i,label in enumerate(['Right','Left']):
        add(label+' wet margin',np.repeat(limit(rings[i],np.linspace(9,27,69)),8,axis=0))
    for n,t in [('Upper lashes',np.linspace(-5.25,8.13,61)),('Lower lashes',np.linspace(24,10,61))]:
        roots=np.vstack([np.tile(limit(r,t),(3,1)) for r in rings])
        if kind=='Blink' and n=='Upper lashes':
            # Roll the emitter about its first row so the lash tips follow the blink.
            tilt=np.deg2rad(44)
            w=np.tile(np.repeat([0,.5,1],61),2)
            roots[:,1]+=w*(.32*np.cos(tilt)+.24*np.sin(tilt)-.32)
            roots[:,2]+=w*(-.32*np.sin(tilt)+.24*np.cos(tilt)-.24)
        add(n,roots)
Path("keys.tsv").write_text("".join("\t".join(row)+"\n" for row in records))
