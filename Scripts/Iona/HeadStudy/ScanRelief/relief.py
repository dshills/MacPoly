"""Transfer intermediate spatial scales from donor surface. Coordinates in millimetres."""
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates, distance_transform_edt
from scipy.interpolate import PchipInterpolator
from anatomy import mesh

def fade(a,b,x):
    t=np.clip((x-a)/(b-a),0.,1.)
    return t*t*(3.-2.*t)

def field(v):
    # Resample the frontmost sheet. The scan has an oral cavity and two eyelids.
    z=np.full((401,321),-1e5)
    xy=np.round(v[:,:2]*2+[160,235]).astype(int)
    x,y=xy.T
    keep=(x>=0)&(x<321)&(y>=0)&(y<401)
    np.maximum.at(z,(y[keep],x[keep]),v[keep,2])
    surface=z[tuple(distance_transform_edt(z < -200,return_indices=True,return_distances=False))]
    return surface

def gauss(grid,mm):
    return gaussian_filter(grid,sigma=mm*2)

def smoothest(v):
    # Fill the sparse scan from triangle traces rather than isolated vertex samples.
    tri=v[:,:,:3]*1000
    m=(tri[:,:,2].max(1)>-15)&(np.abs(tri[:,:,0].mean(1))<95)&(np.abs(tri[:,:,1].mean(1)+18)<115)
    a,b,c=tri[m].transpose(1,0,2)
    return np.vstack([a+(b-a)*(i/12)+(c-a)*(j/12) for i in range(13) for j in range(13-i)])

_,tri=mesh('scan')
target,_=mesh('subject')
actor=target[:437*344,:3]
study=field(smoothest(tri))
s=field(actor[actor[:,2]>20])
sy,sx=np.indices(study.shape)
x=(sx-160)/2
y=(sy-235)/2
# Match horizontal sections at chin, mouth seam, nasal floor, tip, bridge, eye and brow.
v=PchipInterpolator([-118,-97,-77,-56,-39,-26,-3,9,23,63,83],
                    [-126,-109,-95,-72,-52,-36,-18,-7,11,53,76])(y)
u=x*(.98-.07*fade(30,60,np.abs(x))-.085*fade(-40,-96,y))
coords=np.array([v*2+235,u*2+160])
reg=map_coordinates(gauss(study,1.55),coords,order=1,mode='nearest')
# Remove broad donor likeness and preserve Kenji's own submillimeter relief.
difference=reg-gauss(s,1.55)
band=gauss(difference-gauss(difference,8),1.25)
r=np.abs(x)
eye=np.hypot((r-31)/19,(y-9)/9)
lips=np.hypot(x/29,(y+56)/13)
nose=np.hypot(x/20,(y+30)/20)
mask=fade(61,45,r)*fade(60,33,y)*fade(-98,-85,y)
mask*=fade(1.1,1.75,eye)*fade(1.0,1.65,lips)*fade(.8,1.65,nose)
mask*=fade(0,1.0,1-fade(5,12,y)*fade(41,32,y)*fade(3,12,r))
d=mask*np.tanh(band/2.0)*1.45
g=np.zeros_like(target[:,:3])
ix=actor[:,:2].T[::-1]*2+np.array([[235],[160]])
g[:len(actor),2]=map_coordinates(d,ix,order=1,mode='constant')*fade(25,51,actor[:,2])
print('Changed',np.count_nonzero(g),'range',g.min(),g.max())
(g*.001).tofile('depth.bin')
