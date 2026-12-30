"""Move the gallery's lid margins and preserve pupil shape in the rest fit."""
import json
from pathlib import Path
import sys

import numpy as np
from scipy.ndimage import maximum_filter, gaussian_filter

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ExpressionFrame"))
from lids import parts, data, regions
from fit import smooth, EYES
from brows import STRANDS
from waterline import surf


def parse(folder):
    """Report outward and upward from each pupil, at a nominal 60 mm spacing."""
    result = {}
    for line in (Path(folder) / "marks").read_text().splitlines():
        image, raw = line.split(' ', 1)
        points = {k: np.array(v) for k, v in json.loads(raw).items()}
        pupils = sorted([points['lp'][0], points['rp'][0]], key=lambda v: -v[0])
        scale = 60 / np.linalg.norm(pupils[1] - pupils[0])
        if not np.isfinite(scale) or scale <= 0:
            raise ValueError(f"Invalid pupils in {image}")
        eyes = []
        for i in (0, 1):
            def relative(pair):
                region = sorted(pair, key=lambda v: -v[:, 0].mean())[i]
                return (region - pupils[i]) * [1 - 2 * i, -1] * scale

            eye = relative([points['left'], points['right']])
            brow = relative(np.split(points['brow'], 2))
            eyes.append((eye, brow))
        result[Path(image).stem] = eyes
    return result


def fit(n):
    q=data(n,'base')
    refs=parse('Inputs/References')[n]
    renders=parse('Inputs/Renders')[n]
    centers=[parts(q,i)[2][0].mean(0) for i in (0,1)]
    def warp(p):
        delta=np.zeros_like(p)
        for i,(r,s) in enumerate(zip(refs,renders)):
            k=EYES[i];side=1-2*i
            center=centers[i]
            # Measure aperture and left/right corners in the reference and the first render.
            er,br=r;es,bs=s
            def profile(a):
                out,inn=a[a[:,0].argmax()],a[a[:,0].argmin()]
                return [inn[1],np.min(a[:,1]),np.max(a[:,1]),out[1],out[0]-inn[0]]
            inn,lo,hi,outer,width=np.subtract(profile(er),profile(es))
            widen=np.clip(1.5+width*.7,.25,3.0)
            under=np.clip(.48-lo,.1,1.3)
            upper=np.clip(hi,-.45,.45)
            out=np.clip(outer,-1.1,.4)
            inner=np.clip(inn,-1,.25)
            direction=np.clip((br.mean(0)-bs.mean(0)),[-1.3,-1.25],[1.25,2.1])
            edge=np.clip((br[br[:,0].argmax(),1]-bs[bs[:,0].argmax(),1])-direction[1],-1.1,1.)
            ids=np.r_[np.arange(437*344).reshape(437,344)[10:230,:].ravel(),k:k+6015,regions(i)[1],199305+245*i:199550+245*i,STRANDS[i*280:i*280+280].ravel()]
            x,y,z=(p[ids]-center).T
            u=x*side
            zone=smooth(-28,-15,z)*smooth(-26,-18,u)*smooth(34,22,u)
            # Spatial warp moves both lids and their wet margins together.
            d=np.exp(-((u-.7)/7.65)**2)
            skirt=smooth(-18,-8,y)*smooth(10,4,y)*zone
            ox=smooth(3.3,13,u);ix=smooth(4,12,-u)
            delta[ids,0]+=side*widen*(ox*.78-ix*.22)*skirt
            delta[ids,1]+=skirt*(d*(upper*smooth(-1,2,y)-under*smooth(1,-4,y))+ix*inner+ox*out)
            # brow band
            band=smooth(-28,-14,z)*smooth(-27,-16,u)*smooth(37,25,u)*smooth(4,12,y)*smooth(34,25,y)
            delta[ids,0]+=side*direction[0]*band
            delta[ids,1]+=(direction[1]+edge*smooth(2,22,u))*band
            lash=np.arange(k+7597,k+8623).reshape(57,18)
            x,y,z=(p[lash[:,:3]].mean(1)-center).T;u=x*side
            d=np.exp(-((u-.7)/7.65)**2)
            skirt=smooth(-18,-8,y)*smooth(10,4,y)
            ox=smooth(3.3,13,u);ix=smooth(4,12,-u)
            delta[lash,0]=(side*widen*(ox*.78-ix*.22)*skirt)[:,None]
            delta[lash,1]=(skirt*(d*(upper*smooth(-1,2,y)-under*smooth(1,-4,y))+ix*inner+ox*out))[:,None]
        return delta
    shift=warp(q)
    original=shift.copy()
    keep=np.concatenate([np.arange(t.start,t.stop) for i in [0,1] for t in regions(i)])
    extra=np.zeros_like(q); extra[keep]=shift[keep];shift[keep]=0
    # Equidistant angular samples, anchored at the optical center. Protect the
    # peripheral transition into the white and the separate transmissive cap.
    for i in [0,1]:
        iris,cap=regions(i)
        h,w,b,_=parts(q+shift,i)
        eye=extra[iris].reshape(22,80,3)+b
        mid=eye[0].mean(0)
        axis=np.arange(80)*(-2*np.pi/80)
        unit=np.column_stack([np.cos(axis),np.sin(axis)])
        # Use the horizontal diameter to avoid inheriting vertical lid stretch.
        diam=np.ptp(eye[:,:,0],1)
        radius=diam/2*1.06
        target=mid[:2]+radius[:,None,None]*unit
        depth=np.linalg.lstsq(eye[:14,:,:2].reshape(-1,2)-mid[:2],eye[:14,:,2].ravel()-mid[2],rcond=None)[0]
        wt=smooth(20,10,np.arange(22))[:,None,None]
        d=(target-eye[:,:,:2])*wt
        de=extra[iris].reshape(22,80,3)
        de[:,:,:2]+=d
        de[:,:,2]+=d@depth
    (extra*.001).tofile(Path(n,"Eye • rest.trial"))
    for key in ('Blink','Gaze','Look leftward','Look down','Lid contact'):
        g=data(n,key+'.key')
        d=warp(q+g)-original
        d[np.linalg.norm(g,axis=-1)==0]=0
        revised=np.round((g+d)*1000)/1000
        d[np.any(d!=0,axis=-1)]=(revised-g)[np.any(d!=0,axis=-1)]
        (d*.001).tofile(Path(n,key+'.trial'))
    (shift*.001).tofile(Path(n,'rest.trial'))
    print(n,np.abs(shift).max(0))

def safe(n):
    """Apply a single static correction for clearance across all animated half frames."""
    base=data(n,'base')+data(n,'rest.trial')
    extra=data(n,'Eye • rest.trial')
    weights=json.loads(Path(n,'tracks.json').read_text())
    fields={}
    for key in weights:
        dz=data(n,key+'.key')
        if Path(n,key+'.trial').exists():dz+=data(n,key+'.trial')
        fields[key]=dz
    need=np.zeros((2,22,80))
    for index in range(len(weights['Blink'])):
        q=base+extra
        for key,w in weights.items():
            if w[index]:q+=fields[key]*w[index]
        for i in range(2):
            _,a,b,_=parts(q,i)
            x,y,z=b.reshape(-1,3).T
            need[i]=np.maximum(need[i],(.113+surf(a,x,y)[0]-z).reshape(22,80))
    for i in range(2):
        mode=('nearest','wrap')
        pad=gaussian_filter(maximum_filter(need[i],(3,7),mode=mode),(.75,1.5),mode=mode)
        extra[regions(i)[0],2]+=np.maximum(need[i],pad).ravel()
    (extra * .001).tofile(Path(n, 'Eye • rest.trial'))


if __name__ == '__main__':
    for name in sys.argv[1:]:
        fit(name)
        safe(name)
