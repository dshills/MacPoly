"""Comb Kenji’s four native groom layers in head space. Distances in millimeters."""
import sys
from pathlib import Path
import numpy as np
from scipy.ndimage import gaussian_filter1d
from scipy.spatial import cKDTree

def unit(v):
    return v/np.maximum(1.e-9, np.linalg.norm(v,axis=-1,keepdims=True))

def ramp(a,b,x):
    t=np.clip((x-a)/(b-a),0,1)
    return t*t*(3-2*t)

def style(path):
    rng=np.random.default_rng(6811)
    path.mkdir()
    counts=[int(n) for n in Path("counts").read_text().split()]
    assert counts==[3181,1981,834,169]
    head=np.fromfile('base','<f8').reshape(199795,3)[:437*344]*1000
    strands=np.concatenate([np.fromfile(f'input-{i}.bin','<f8').reshape(n,13,3) for i,n in enumerate(counts)])*1000
    layer=np.repeat(np.arange(4),counts)
    origin=np.array([0.,25.,-21.])
    root=strands[:,0]
    x,y,z=root.T
    p=unit(root-origin)
    t=np.linspace(0,1,13)[None,:,None]
    skull=head-origin
    R=np.linalg.norm(skull,axis=1)
    tree=cKDTree(unit(skull))
    def radius(di):
        d,j=tree.query(di,k=8)
        s=1/np.maximum(1e-6,d*d)
        return np.sum(R[j]*s,axis=-1)/s.sum(axis=-1)
    l=np.linalg.norm(np.diff(strands,axis=1),axis=2).sum(1)
    fg=ramp(-65,12,z)*ramp(3,60,y)
    temples=ramp(27,65,abs(x))*ramp(112,65,y)
    roll=ramp(-2,40,z)*ramp(42,87,y)
    side=np.tanh((x-4+.07*(z-35))/9)
    # Use a common flow at neighboring roots. A few wisps are left to cross it.
    r=rng.standard_normal((5,len(x))).clip(-2.5,2.5)
    wave=np.sin(.26*x+.06*y-.11*z)
    part=side*(.41+.23*roll)+.105+.065*r[0]+.04*wave
    tangent=np.stack([part,.05+.57*roll+.14*temples+.05*r[1],-1.12+.12*wave],axis=-1)
    tangent=unit(tangent-p*np.sum(p*tangent,axis=1,keepdims=True))
    length=(.73*l+.27*(57+29*roll+8*wave))*(1+.07*r[2])
    arc=(length/np.maximum(72,np.linalg.norm(root-origin,axis=1)))[:,None,None]*t
    dirn=p[:,None]*np.cos(arc)+tangent[:,None]*np.sin(arc)
    direction=unit(strands-origin)
    weight=(ramp(-39,15,z)*ramp(8,43,y)+.52*ramp(15,73,y)*ramp(-77,-28,z)).clip(0,.94)
    dirn=unit(direction*(1-weight[:,None,None])+dirn*weight[:,None,None])
    flutter=np.sin(6*t+.21*x[:,None,None]+.06*y[:,None,None])
    # Give the front a diagonal part, then roll the crest back.
    pull=roll[:,None,None]*np.sin(np.pi*t*.95)**.82
    dirn[:,:,0]+=pull[:,:,0]*(.195*side[:,None]+.070)
    dirn[:,:,2]+=pull[:,:,0]*(.17+.07*temples[:,None])
    dirn[:,:,1]+=np.sin(np.pi*t[:,:,0])*.10*temples[:,None]*fg[:,None]
    dirn=unit(dirn+.012*flutter*np.cross(tangent,p)[:,None]*np.sin(np.pi*t))
    # A fuller contour at the temples. Ease over the crown, then lay the tips back.
    lift=np.array([-.95,.15,2.10,4.2])[layer]*(.3+.7*fg)
    width=1+np.tanh(.54*r[3])*.105
    bulk=(4.6+6.5*temples+6.7*roll+lift+.82*wave)*width
    crest=bulk[:,None,None]*np.sin(np.pi*(.035+.89*t))**.78
    crest+=roll[:,None,None]*1.0*np.sin(2*np.pi*t)
    radii=radius(dirn)[...,None]
    current=np.linalg.norm(strands-origin,axis=-1,keepdims=True)
    comb=ramp(-65,-14,z)*ramp(0,26,y)
    altitude=(current-radius(direction)[...,None])*(1-comb[:,None,None])+crest*comb[:,None,None]
    altitude=gaussian_filter1d(altitude,.73,axis=1)
    altitude+=.58*flutter*r[4,:,None,None]*ramp(0,.55,t)
    altitude=np.maximum(altitude,1.2)
    out=origin+dirn*(radii+altitude)
    # Keep the two temple ridges curving back over the skull.
    X,Y,Z=out.transpose(2,0,1)
    X+=np.sign(X)*ramp(46,74,abs(X))*ramp(-57,26,Z)*ramp(20,65,Y)*ramp(133,91,Y)*3.5*ramp(0,.31,t[0,:,0])
    # Round off the parietal shelf, separate the sweep into finer tufts.
    q=abs(X)
    limit=77.5+2.7*np.sin(.22*Y+.015*Z)*.28+.36*r[2,:,None]-0.0053*np.maximum(Y-64,0)**2
    X-=np.sign(X)*np.logaddexp(0,(q-limit)/2)*1.9*ramp(-66,5,Z)*ramp(19,68,Y)*ramp(0,.3,t[0,:,0])
    rollside=temples*ramp(-10,18,z)
    Y-=np.sin(np.pi*t[:,:,0])*(4.4+2.8*wave[:,None])*rollside[:,None]
    X+=np.sign(X)*np.sin(np.pi*t[:,:,0])*rollside[:,None]*ramp(60,28,y[:,None])*4.
    # Thin the collar of fibers that would otherwise span the pinna.
    fade=ramp(-23,7,Y)*ramp(69,35,Y)*ramp(-59,-31,Z)
    sideburn=74.8+3.9*ramp(8,53,Y)+.45*r[0,:,None]+(layer[:,None]-1)*.38
    X-=np.sign(X)*np.logaddexp(0,(abs(X)-sideburn)/1.3)*1.27*fade
    # Set the temple sweep downward in front of the ear, rising posteriorly.
    edge=temples*ramp(1,22,z)*ramp(5,23,y)*ramp(90,42,y)
    Y-=edge[:,None]*np.sin(t[0,:,0]*np.pi)*(7+2*wave[:,None])
    Y+=ramp(-5,-24,Z)*ramp(16,7,Y)*ramp(-30,-4,Y)*ramp(63,73,abs(X))*ramp(0,.68,t[0,:,0])*8
    out[:,0]=root
    out[:,1:]=gaussian_filter1d(out,.61,axis=1)[:,1:]
    # Preserve the short edge at the nape.
    out=strands+(out-strands)*ramp(-35,27,y)[:,None,None]
    # Turn the short sideburns down instead of combing them across the ear.
    burn=ramp(55,69,abs(x))*ramp(29,9,y)*ramp(-16,-3,z)
    run=t[0,:,0]
    out[:,:,2] += (z[:,None]-out[:,:,2]+1.8*run)*burn[:,None]
    out[:,:,1] += (y[:,None]-(12+4*r[1,:,None])*run-out[:,:,1])*burn[:,None]
    out[:,:,0] += (x[:,None]+np.sign(x[:,None])*(1.75*np.sin(np.pi*run)-2*run)-out[:,:,0])*burn[:,None]
    # Preserve the mass over the temples as the fibers turn toward the ears.
    X,Y,Z=out.transpose(2,0,1)
    fullness=ramp(-6,29,Y)*ramp(94,54,Y)*ramp(-86,-35,Z)
    band=ramp(42,72,abs(X))*ramp(0,.33,run)
    X+=np.sign(X)*fullness*band*(8.5+.45*r[4,:,None])
    # Direct the silver outer layers up and back over the ear.
    swept=ramp(54,69,abs(x))*ramp(71,34,y)*ramp(-4,21,y)*ramp(-42,-5,z)
    out[:,:,1]+=swept[:,None]*run*11
    out[:,:,0]+=np.sign(x[:,None])*swept[:,None]*(layer[:,None]-1)*1.8*np.sin(np.pi*run)
    out[:,0]=root
    delta=np.linalg.norm(out-strands,axis=2)
    print('guide distances',np.round(np.percentile(delta,[50,90,99,100]),2))
    for i,points in enumerate(np.split(out,np.cumsum(counts)[:-1])):
        (points*.001).astype('<f8').tofile(path/f'cut-{i}.bin')
    np.savetxt(path/'recipe.txt', [
      [2,.36,.021,.39,.004,.0032,.003],
      [2,.38,.024,.34,.019,.016,.014],
      [4,.22,.024,.32,.208,.220,.241],
      [3,.16,.029,.31,.7,.73,.78]
    ])

if __name__=='__main__':style(Path(sys.argv[1]))
