"""Art-direct two identity shapes for Kenji's animated head, in millimeters."""
from pathlib import Path
import sys

import numpy as np
from cut import ramp

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Cartilage"))
from relief import constrain


def write(name, delta):
    if delta.shape != p.shape or not np.isfinite(delta).all() or np.linalg.norm(delta, axis=1).max() >= 7:
        raise ValueError(f"Unexpected displacement in {name}")
    # Ease tiny contributions to zero so distant vertices stay unmodified.
    delta = delta * ramp(.012, .044, np.linalg.norm(delta, axis=1))[:, None]
    print(name, np.linalg.norm(delta, axis=1).max())
    (np.round(delta, 4) * .001).astype('<f8').tofile(name + '.delta')


def bell(a):
    return np.exp(-a*a)


def zone(a, b, c, d, x):
    return ramp(a, b, x)*ramp(d, c, x)


p = np.fromfile('base', '<f8').reshape(199795, 3)*1000
x, y, z = p.T
u = abs(x - .35)
surface = ramp(40, 60, z)

# Bring the face above and below the mouth forward together, including inner anatomy.
d = np.zeros_like(p)
d[:, 2] = surface*bell(u/29)*(4.3*bell((y+50)/17) + 1.15*bell((y+69)/12))
d[:, 1] = -1.2*bell(u/36)*bell((y+51)/17)*surface
# Round the mandibular angle and taper the edge into the chin.
d[:, 0] = np.sign(x)*(-.54*bell((y+72)/18)*ramp(17, 50, u)*ramp(-33, 25, z)
                       + 1.12*bell((y+23)/16)*ramp(16, 43, u)*ramp(79, 55, u)*surface)
d[:, 2] += 2.5*bell((u-43)/17)*bell((y+14)/15)*surface
d[:, 2] -= 1.75*surface*bell((y+87)/13)*bell(u/33)
write('mouth', d)

# Shape the alar fold in local coordinates over the original cartilage.
d = np.zeros_like(p)
f = zone(60, 73, 98, 104, z)*ramp(29, 19, u)*zone(-48, -40, -15, 3, y)
a = (u-10.45)/4.55
b = (y+31.57+.17*(u-10.45))/2.17
core = bell(a)*bell(b)
d[:, 2] = f*(1.52*bell((u-15.2)/4.8)*bell((y+29.4)/4.5) - 4.65*core)
d[:, 1] = f*(.78*b*core+1.32*bell((u-10.5)/5.8)*bell((y+31.5)/4.7))
d[:, 0] = f*np.sign(x)*(1.14*a*core+.9*bell((u-14)/6)*bell((y+31.5)/6))
# Reserve additional compression for the performance, particularly frame 30.
write('ala', .75*constrain(p, d))
