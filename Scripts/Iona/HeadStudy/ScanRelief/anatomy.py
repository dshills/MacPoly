import numpy as np
def mesh(f):
    t=np.fromfile(f+'.bin','<f8').reshape(-1,6)
    p=np.zeros((int(t[:,5].max())+1,5));p[t[:,5].astype(int)]=t[:,:5]
    p[:,:3]*=1000
    return p,t.reshape(-1,3,6)
