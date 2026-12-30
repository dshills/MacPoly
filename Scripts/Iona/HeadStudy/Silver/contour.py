"""Width of central foreground on gray. Use matching 768 x 1024 portraits."""
import cv2
import numpy as np

rows = {"crown": (65, 180), "temples": (180, 330), "ears": (390, 515),
        "jaw":(545, 645), "collar":(750, 810)}
def extent(name, threshold):
    im=cv2.imread(name).astype(float)
    assert im.shape == (1024,768,3)
    def side(im):
        bg=np.median(im[:, :26],1)
        solid=np.linalg.norm(im-bg[:,None],axis=-1)>threshold
        mask=cv2.blur(solid.astype('f'),(13,5))>.66
        return 384-np.argmax(mask,axis=1)
    return side(im)+side(im[:,::-1])
for thresh in [18,24,30]:
    ref,a,b=[extent(n,thresh) for n in ['Reference/Kenji.png','Before/Front.png','After/Front.png']]
    print("Threshold",thresh,"region / mean width in pixels (target, before, revised) / mean absolute width error (before, revised)")
    for name,(lo,hi) in rows.items():
        x,y,z=[p[lo:hi] for p in [ref,a,b]]
        print(name, np.round([r.mean() for r in (x,y,z)],1),np.round([abs(x-r).mean() for r in (y,z)],1))
