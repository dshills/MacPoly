"""Rebuild the atlas and both animated menisci on the matched Phase XXI heads.
The skin patch and optical surface layout is specific to this mesh family.
Lengths inside fitting routines are millimeters. Stored arrays use meters.
"""
from pathlib import Path
import sys
import numpy as np
def surf(A,x,y):
 x,y=x.ravel(),y.ravel()
 if A[0,0,0]>A[0,-1,0]:A=A[:,::-1]
 lo=np.zeros(len(x),int); hi=lo+len(A)-1
 def row(ii):
    u=A[ii]
    j=np.clip((u[:,:,0]<x[:,None]).sum(axis=1)-1,0,u.shape[1]-2)
    a,b=u[np.arange(len(x)),j],u[np.arange(len(x)),j+1]
    return a+(b-a)*((x-a[:,0])/(b[:,0]-a[:,0]))[:,None]
 for _ in range((len(A)-2).bit_length()):
    mid=(lo+hi)//2
    above=(row(mid)[:,1]>y)&(mid>lo)
    lo=np.where(above,mid,lo);hi=np.where(above|(mid==lo)&(hi==lo+1),hi,mid)
 a,b=row(lo),row(hi)
 return a[:,2]+(b[:,2]-a[:,2])*(y-a[:,1])/(b[:,1]-a[:,1]),(a[:,1]>=y)&(y>=b[:,1])

def parts(p,i):
 h=p[:437*344].reshape(437,344,3)
 h=h[72:165,179:269] if i==0 else h[72:165,74:162]
 o=[174421,183044][i]
 return h,p[o:o+4255].reshape(37,115,3),p[o+4255:o+6015].reshape(22,80,3),p[-722:].reshape(2,361,3)[i]

def edges(A,h):
 d=(A[:,:,2]-surf(h,A[:,:,0],A[:,:,1])[0].reshape(37,115))
 def cross(f):
    vis=f>0
    a=np.maximum(1,vis.argmax(axis=0))
    cols=np.arange(115);lo=f[a-1,cols];hi=f[a,cols]
    return np.where(vis.any(axis=0),a-1+np.clip(-lo/np.maximum(1e-9,hi-lo),0,1),18)
 return cross(d),36-cross(d[::-1])
def arc(A,L):
 j=np.arange(len(L));a=L.astype(int).clip(0,35)
 return A[a,j]+(L-a)[:,None]*(A[a+1,j]-A[a,j])

def S(a,b,x):
 f=np.clip((x-a)/(b-a),0,1)
 return f*f*(3-2*f)
def disk(B,C,x,y):
    # Polar interpolation of the anterior cap where it covers the white.
    center=B[0].mean(0)
    r=np.hypot(x-center[0],y-center[1]);j=(np.arctan2(center[1]-y,x-center[0])*20/np.pi)%40
    strip=C[1:].reshape(9,40,3)
    k=np.arange(len(x))
    profiles=strip[:,j.astype(int)%40,:]*(1-j%1)[None,:,None]+strip[:,(j.astype(int)+1)%40,:]*(j%1)[None,:,None]
    p=np.concatenate([np.broadcast_to(C[0],(1,len(x),3)),profiles])
    radii=np.linalg.norm(p[:,:,:2]-center[:2],axis=2)
    i=np.maximum(0,(radii<r).sum(0)-1).clip(0,8)
    f=(r-radii[i,k])/(radii[i+1,k]-radii[i,k])
    return p[i,k,2]*(1-f)+p[i+1,k,2]*f-np.maximum(0,r-radii[-1])*3
def line(q,side):
    H,A,B,C=parts(q,side)
    jj=np.arange(9,106,2)
    U,L=edges(A,H)
    lo=arc(A,L)[jj];hi=arc(A,U)[jj]
    x,y,z=lo.T
    def gap(y):
        a,_=surf(A,x,y);b,_=surf(H,x,y)
        return np.maximum(a,disk(B,C,x,y))-b
    left=y-1.75;right=y
    for _ in range(12):
        mid=(left+right)/2
        pos=gap(mid)>0
        left=np.where(pos,left,mid);right=np.where(pos,mid,right)
    v=(left+right)*.5
    def smooth(t):
        return np.convolve(np.pad(t,(2,2),mode='edge'),[.06,.22,.44,.22,.06],'valid')
    v=smooth(v)
    return x,v,surf(H,x,v)[0],np.maximum(0,hi[:,1]-lo[:,1]),v-y

def attachment(H,x,y,i):
 g=H.copy()
 def lookup(vals):
    g[:,:,2]=vals
    return surf(g,x,y)[0]
 row=lookup(np.arange(len(g))[:,None]);col=lookup(np.arange(g.shape[1])[None,:])
 r=row.astype(int); c=col.astype(int)
 assert min(c)>=0 and min(r)>=0 and max(c)<len(H[0])-1 and max(r)<len(H)-1
 idx=(72+r)*344+[179,74][i]+c
 u=col-c;v=row-r
 return (idx[:,None]+[0,1,344,345]),np.stack([(1-u)*(1-v),u*(1-v),(1-u)*v,u*v],1)
def ribbon(p,i):
 H,A,B,C=parts(p,i)
 x,y,z,a,r=line(p,i)
 u=np.arange(len(x))/(len(x)-1)
 fade=S(.0,.14,u)*S(1,.82,u)*S(.6,2.6,a)
 radius=(.265+.04*np.cos(8*u)+.032*np.sin(22*u))*(.6+.4*fade)
 def smooth(k):
    return np.convolve(np.pad(k,(2,2),mode='edge'),[.06,.22,.44,.22,.06],'valid')
 # Wrap the margin into the lower lid. The top and bottom rings
 # are deliberately inside their respective host surfaces.
 rows=[]; nodes=[]; bary=[]
 for j,k in enumerate([-.98,-.51,-.03,.46,1.0]):
    yy=y+k*radius
    lid=surf(H,x,yy)[0]
    wet=np.maximum(surf(A,x,yy)[0],disk(B,C,x,yy))
    zz=np.maximum(lid,wet)
    blend=.74*zz+.26*smooth(zz)
    zz=blend+np.array([-.13,.059,.211,.073,-.13])[j]*fade-.33*(1-fade)
    rows.append(np.array([x,yy,zz]).T)
    nd,frac=attachment(H,x,yy,i)
    nodes.append(nd);bary.append(frac)
 return np.vstack(rows),np.vstack(nodes),np.vstack(bary)

def G(x):return np.exp(-x*x)
def rgb(a):return a[...,None]
def fibers(palette,rng):
    # Each 512 px tile spans half the atlas. In tile space the mesh rim
    # sits .48 from center. Normalize by radius, sampling at texel centers.
    Y,X=((np.indices((512,512))+.5)/512-.5)/.48
    R=np.hypot(X,Y);theta=np.arctan2(Y,X)
    # Use a calibrated iris sample and radial fibers without copying corneal highlights.
    energy=palette.mean()
    light=S(.21,.32,energy)
    base=palette*np.array([1.22,1.18,1.26])+[.165,.128,.103]-light*np.array([.069,.08,.068])
    inner=base*[1.13,1,.73]
    outer=base*(np.array([.91,1.,1.07])+light*np.array([-.07,.063,.095]))
    # Restore the diffuse response of lighter, less saturated eyes. Warm
    # pigment is concentrated around the collarette rather than the rim.
    neutral=light*(1-S(.13,.24,np.ptp(palette)))
    body=palette/max(.01,energy)
    outer=outer*(1-neutral)+(.51+(body-1)*.20+[.008,.035,-.012])*neutral
    inner=inner*(1-neutral)+(.5+(body-1)*.36+[.057,-.015,-.055])*neutral
    t0=.544+.024*np.sin(theta*14)+.017*np.cos(theta*21)
    swirl=theta+.038*np.sin(17*R+theta*9)+.018*np.cos(21*theta)
    fibres=sum(np.cos(k*swirl+rng.uniform(0,6.28)+.75*np.sin(theta*12+R*k*.066)) for k in [21,36,57,81,115,137,173])
    waves=.047*np.sin(theta*19+.7*np.sin(15*R))+.059*np.sin(theta*10+R*1.6)
    crypt=G((R-t0-.066)/.093)*np.maximum(0,np.cos(23*swirl+np.sin(5*theta)))**4
    value=(.976-.22*crypt+.051*np.sin(46*swirl+4*R)+.069*fibres+waves+.158*G((R-t0)/.052))*(.52+.48*S(.28,.48,R))
    color=inner+rgb(S(.43,.78-.135*neutral,R))*(outer-inner)
    color*=rgb(value*(1-(.70-.12*neutral)*S(.755+.038*neutral,.989,R)))
    color+=rgb(S(.84,.96,R))*[.029,.043,.058]
    color+=rgb(S(.946,1.018,R))*[.003,.006,.011]

    rgba=np.full((512,512,4),255,'u1')
    # The full radial pattern exposes more light fibers. Limit their gain
    # most on highly pigmented dark eyes, preserving the photo's hue.
    chroma=min(1.,np.ptp(palette)/max(energy,.01))
    gain=1.14-(1-light)*(.04+.25*chroma)
    rgba[:,:,:3]=np.rint(np.clip(color*rgb(gain*(.94+.06*S(.41,.58,R))),0,1)*255)
    return rgba

def build(src,color):
    rng=np.random.default_rng(np.frombuffer(color.astype('<f4').tobytes(),'<u4'))
    np.hstack([fibers(color,rng) for _ in range(2)]).tofile(src/'iris.rgba')
    p=np.fromfile(src/'positions','<f8').reshape(-1,3)*1000
    points,inds,frac=[np.vstack(k) for k in zip(ribbon(p,0),ribbon(p,1))]
    keys=(src/'list').read_text().split('|')
    motion=np.fromfile(src/'motion','<f8').reshape(-1,4)
    end=np.flatnonzero(motion[:,0]<0)
    assert len(keys)==len(end)==57 and len(points)==490
    raw=points.copy()
    changes=[]
    start=0
    for key,stop in zip(keys,end):
        pairs=motion[start:stop]
        tmp=np.zeros_like(p)
        tmp[pairs[:,0].astype(int)]=pairs[:,1:]*1000
        d=np.sum(tmp[inds]*frac[:,:,None],axis=1)
        # Sink below the closed lids so the film cannot glint through a blink.
        if key=='Blink': d[:,2]-=1.55
        d=np.round(d,3)
        raw-=d*motion[stop,1]
        changes.append(d)
        start=stop+1
    assert np.all(np.isfinite(raw))
    (raw*.001).tofile(src/'film')
    (np.stack(changes)*.001).tofile(src/'keys')

if __name__=='__main__':
    # Same per-photo RGB statistics as the original calibration, retained
    # exactly because they are also the seed for the individual pigment.
    for row in Path(__file__).with_name('palettes.txt').read_text().splitlines():
        name,*channels=row.split()
        if name in sys.argv[2:]:
            build(Path(sys.argv[1])/name,np.array([float.fromhex(c) for c in channels]))
