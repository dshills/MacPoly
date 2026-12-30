"""Check whole and half frames on the reopened Mira project, in head space."""
import numpy as np


def read(name, posed=False):
    file = name + ('.poses' if posed else '.bin')
    return np.fromfile(file, '<f8').reshape((143, -1, 3) if posed else (-1, 3)) * 1000


def limit(vertices, parameter):
    # Cubic curve of the original rim from the host geometry in Grooms.swift.
    base = parameter.astype(int)
    t = parameter - base
    s = 1 - t
    return ((vertices[:, (base-1)%34] * s[None,:,None]**3
             + vertices[:, base%34] * (4 - 6*t*t + 3*t**3)[None,:,None]
             + vertices[:, (base+1)%34] * (4 - 6*s*s + 3*s**3)[None,:,None]
             + vertices[:, (base+2)%34] * t[None,:,None]**3) / 6)


def normals(p):
    a, b, c = p[tri].transpose(1, 0, 2)
    return np.cross(b-a, c-a)


v = read('Head')
samples = read('Mira', True)
assert samples.shape == (143, 7822, 3)
tri = np.fromfile('tri.bin', '<i4').reshape(-1,3)
initial = normals(v)
tri_area = (initial**2).sum(1)
ratios = np.array([((normals(pos)*initial).sum(1)/tri_area).min() for pos in samples])
print('Smallest projected area ratio', ratios.min(), 'at frame', ratios.argmin()/2)
assert ratios.min() > .12
rings = (samples - v)[:, -272:].reshape(143, 2, 4, 34, 3)[:,:,1]
for side, label in enumerate(['Right', 'Left']):
    for obj, u in [('Upper lashes',np.linspace(-5.25,8.13,61)),
                   ('Lower lashes',np.linspace(24,10,61)),
                   (label+' wet margin',np.linspace(9,27,69))]:
        expected = limit(rings[:,side], u % 34)
        actual = read(obj,True) - read(obj)
        if obj.endswith('lashes'):
            actual = actual.reshape(143,2,3,61,3)[:,side,0]
        else:
            actual = actual.reshape(143,69,8,3).mean(axis=2)
        deviation = np.linalg.norm(expected-actual, axis=-1).max()
        print(label, obj, 'max shift', np.linalg.norm(actual,axis=-1).max(),
              'max control curve error (mm)', deviation)
        assert deviation < 0.00003
        assert np.linalg.norm(actual, axis=-1).max() > 0.4
