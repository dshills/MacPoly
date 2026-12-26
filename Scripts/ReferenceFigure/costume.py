"""Pattern for the fitted hammer costume. Coordinates are in the tailor's bind pose."""
from math import atan2, cos, exp, hypot, pi, sin, tau

from scenes import parts_fighter as F


def dress(x, y, z):
    """Narrow the bell and sweep the lace behind the left edge of the illustration."""
    drop = F.smoothstep(.90, .40, y)
    bias = F.smoothstep(.14, -.23, x)
    # A single continuous mapping keeps the motifs, gold thread and lace
    # registered to the same folds, even where the tiers overlap.
    across = .91 - .23 * drop + .06 * bias * drop
    # Leave enough cloth in front of her leading leg at full stride
    # and when she widens the stance for the challenge.
    front = F.smoothstep(1.14, .27, abs(atan2(x, z) - .49))
    room = front * F.smoothstep(.91, .57, y)
    return (x * across - .040 * drop,
            .955 + (y-.955) * .66 + .042 * drop * (1-bias) - .089 * room,
            z * (.91 - .10 * drop) - .021 * drop + .045 * room)


def fold(u, t):
    # Alternating broad folds and small creases, curving into the wind.
    return tau * (8*u + .14*sin(3*tau*u) + .22*t + .36*t*t*sin(2*tau*u+.7))


def panel(u, t):
    """The open waist is a partial ellipse. Below the hips the train
    streams to one side in two lobes, lifting away from the stride."""
    a = -.94 - (tau - 1.88) * u
    q = fold(u, t)
    full = F.smoothstep(.0, 1, t)
    fall = F.smoothstep(.0, .25, u) * F.smoothstep(.97, .58, u)
    length = .128 - .065*F.smoothstep(.70, 1, u) + .29*fall + .255*exp(-((u-.34)/.14)**2) + .035*exp(-((u-.58)/.10)**2)
    curl = .040*full*sin(q) + .012*full*sin(2*q + 1.1)
    d = length * t
    y = .964 - d + full*(.064*cos(q-.65) + .016*sin(tau*3*u))
    # Ease over the petticoat before opening out into flutes.
    r = .132 + .229*F.smoothstep(0, .30, d) + .043*full*F.pleat(q)
    x = r*sin(a) - .23*full*fall + curl*cos(a)
    z = (.86*r + .064*fall*t)*cos(a) - .103*full*fall - curl*sin(a)
    # Wrap around the stacked hems. Their rear edges hang lower than the
    # front, leaving more room for the outside of the stride.
    depth = max(0, .964-y)
    back = F.smoothstep(.0, -.24, z)
    reach = .126 + .350*(1-exp(-4.8*depth)) + .092*back*F.smoothstep(.04,.27,depth)
    padding = (.022+.034*F.pleat(q))*F.smoothstep(.0,.24,depth)
    scale = max(1, (reach+padding)/hypot(x,z))
    return x*scale, y, z*scale


def train(_loose=True):
    """Wine velvet with a lighter satin facing and a rolled, embroidered hem."""
    cloth = F.Paint(F.RED)
    n, steps = 320, 40
    rows = [[panel(j/n, i/steps) for j in range(n+1)] for i in range(steps+1)]
    ruby, mulberry, rose = map(F.rgb, ("#aa2139", "#41071d", "#e04b4a"))

    def pigment(t, u, inside):
        q = fold(u, t)
        value = .5 + .5*cos(q + (pi if inside else 0))
        ground = F.mix(mulberry, ruby, value**1.6 * (.86 if inside else 1))
        edge = F.smoothstep(.78, .99, value) * F.smoothstep(.08, .86, t)
        return F.mix(ground, rose, .5*edge)

    F.cloth_grid(cloth, rows, False, thick=.003,
                 lining=lambda t, u, p: pigment(t, u*(n+1)/n, True),
                 color=lambda t, u, p: pigment(t, u*(n+1)/n, False))
    for row, tint, radius in ((rows[-1], F.rgb("#d0874d"), .0035), (rows[-3], F.RED, .0035)):
        cloth.now = tint
        cloth.join(F.tube(row, radius, 6), slot=F.CLOTH)
    # Two rows of fine braid undulate along the rolled edge.
    for side in (-1, 1):
        cloth.now = F.rgb("#e6a561")
        seam = [panel(j/n, .940 + side*.012*sin(tau*30*j/n)) for j in range(n+1)]
        cloth.join(F.tube(seam, .0022, 5), slot=F.CLOTH)
    for j in (0, -1):
        cloth.now = F.GILT_
        cloth.join(F.tube([row[j] for row in rows], .0023, 6), slot=F.CLOTH)
    return cloth


def accessories():
    """Face the satchel toward the viewer and keep the watch above the gathers."""
    belt = F.belt(pouch=(-42, (-.166, .855, .155)), trinkets=(.004, -.040, .094))
    belt.now = F.GILT_
    for i in range(15):
        t = i/14
        p = (-.138+.069*t, .943-.065*t*t, .086+.142*t)
        belt.join(F.torus(.006, .0016, 10, 5), p, (90, 45*(i % 2), -16), slot=F.GOLD)
    return belt
