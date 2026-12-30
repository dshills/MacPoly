"""Rebalance lower lid curvature using the reference corners, in millimeters."""
from pathlib import Path
import sys
import json
import numpy as np
from scipy import ndimage
from scipy.interpolate import LinearNDInterpolator, NearestNDInterpolator

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "LidContact"))
from fit import EYES, data, smooth, parts, regions
from waterline import edges, arc


def relief(h, center, side, lo):
    """Subdue the pinched infraorbital fold beyond the wet margin. Keep each edge fixed."""
    x, y, z = h.transpose(2, 0, 1)
    u = (x - center[0])*side
    seam = ndimage.gaussian_filter1d(lo[:,1], 7.5)
    row = np.interp(x*side, lo[:,0]*side, seam) - y
    # Work in face space, since successive mesh rows are irregularly spaced.
    margin = smooth(1.7, 3.6, row) * smooth(16.0, 9, row)
    zone = smooth(-14, -8, u)*smooth(25, 16, u)
    near = (u > -24) & (u < 31) & (row > -9) & (row < 24)
    active = margin * zone
    pts = np.column_stack((u[near], (y-center[1])[near]))
    xx, yy = np.mgrid[-22:31:.24, -27:8:.24]
    field = LinearNDInterpolator(pts, z[near])(xx, yy)
    missing = ~np.isfinite(field)
    field[missing] = NearestNDInterpolator(pts, z[near])(xx[missing], yy[missing])
    # Continue the slope at the margin to avoid blurring the eyeball cavity into the cheek.
    base = np.interp(xx[:,0], (lo[:,0]-center[0])*side, seam-center[1])-1.6
    axis = np.arange(xx.shape[0])
    idx = np.rint((base+27)/.24).astype(int)
    extension = ndimage.gaussian_filter1d((field[axis,idx]-field[axis,idx-9])/9,6)
    offset = np.arange(xx.shape[1])[None,:]-idx[:,None]
    field = np.where(offset>0, field[axis,idx,None]+offset*extension[:,None],field)
    broad = ndimage.gaussian_filter(field, [2.4/.24, 2.2/.24])
    uv = [(u+22)/.24, (y-center[1]+27)/.24]
    dz = ndimage.map_coordinates(broad, uv, order=3)-z
    detail = .96 * active * ndimage.gaussian_filter(.90*np.tanh(dz/.90),[1.8,2.0])
    # Bridge the lid to the malar plane. Suppress backwards slopes, leaving
    # the wet line and the lower cheek fixed. Limit correction in the trough.
    start = np.interp(xx[:,0], (lo[:,0]-center[0])*side, seam-center[1])
    def contour(depth):
        line = ndimage.map_coordinates(field, [axis, (start-depth+27)/.24], mode='nearest')
        return np.interp(u, xx[:,0], ndimage.gaussian_filter1d(line, 5))
    top = contour(1.75)
    bottom = contour(13.75)
    rise = bottom-top
    t = np.clip((row-1.75)/12, 0, 1)
    ramp = np.clip((bottom-contour(11.75))*6, 0, 1.6*np.maximum(.1,rise))
    target = top + rise*t*t*(3-2*t) + t*(1-t)*(1-t)*.7*rise - t*t*(1-t)*ramp
    blend = smooth(1.4,3.35,row)*smooth(14,11,row)*smooth(-13,-6,u)*smooth(20,12,u)
    return detail + blend*.93*ndimage.gaussian_filter(1.6*np.tanh((target-z-detail)/1.6),[.9,1.2])


def patch(p, side):
    columns = slice(172,315) if side == 1 else slice(30,172)
    return p[:437*344].reshape(437,344,3)[55:192, columns]


def solve(name):
    p = data(name, "base")
    m = {k: np.array(v) for k,v in json.loads(Path(name,'reference.json').read_text()).items()}
    spacing = np.linalg.norm(parts(p,0)[2][0].mean(0)-parts(p,1)[2][0].mean(0))
    mm = spacing/np.linalg.norm(m['lp']-m['rp'])
    shift, creases = np.zeros_like(p), np.zeros_like(p)
    for i, k in enumerate(EYES):
        h, w, b, _ = parts(p,i)
        side = 1 if i==0 else -1
        center = b[0].mean(0)
        top, bottom = edges(w,h)
        hi,lo = arc(w,top),arc(w,bottom)
        valid = np.flatnonzero(bottom-top>1.0)
        points = max([m['left'],m['right']],key=lambda t:side*t[:,0].mean())
        pupil = max([m['lp'][0],m['rp'][0]],key=lambda t:side*t[0])
        target = (points-pupil)*[side*mm,-mm]
        lateral, medial = target[np.argmax(target[:,0])],target[np.argmin(target[:,0])]
        corners = (.5*(hi+lo)-center)[valid[[0,-1]]]
        a,b = np.abs(corners[:,0])
        inner, outer = np.clip([medial[1]-corners[0,1],lateral[1]-corners[1,1]],-.45,1.5)
        # Avoid stretching the optical center. Carry the rim and skin as a unit.
        def change(pts):
            x,y,z = (pts-center).T
            u = side*x
            bell = np.exp(-((u-1)/5.9)**2)
            fall = .54 + .21 * np.clip(8.0-np.ptp(target[:,1]),-1,1)
            dy = -fall * bell * smooth(3.2,-4.0,y)
            dy += (.62 + .54*outer)*smooth(3.4,b+1.8,u)
            dy += (.46 + .40*inner)*smooth(3.7,a+1.8,-u)
            return dy*smooth(8,2,y)*smooth(-16,-6,y)*smooth(24,15,u)*smooth(-19,-13,u)
        def modify(pts, dest):
            dest[...,1] = change(pts.reshape(-1,3)).reshape(pts.shape[:-1])
        h = patch(p,side)
        modify(h,patch(shift,side))
        for span in [slice(k,k+6015),regions(i)[1],slice(199305+i*245,199550+i*245)]:
            modify(p[span],shift[span])
        lash = np.arange(k+7597,k+8623).reshape(57,18)
        shift[lash,1] = change(p[lash[:,:3]].mean(1))[:,None]
        patch(creases,side)[:,:,2] = relief(h,center,side,lo)
        print(name,i, np.round([a,b,inner,outer],2))
    for label,q in [('curve',shift),('relief',creases)]:
        assert np.isfinite(q).all()
        q[np.abs(q)<.0005]=0
        (q*.001).tofile(Path(name,label))
        print(label,np.max(abs(q)),np.count_nonzero(q))


if __name__ == "__main__":
    for n in sys.argv[1:]:
        solve(n)
