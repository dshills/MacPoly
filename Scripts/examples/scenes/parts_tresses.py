"""Alice's side part, swept fringe and loose tendrils in the rest pose of the head."""
from math import cos, sin, exp, tau
from scenes.parts_wonder import HAIR, add, clamp, cross, curve, dot, mix, mul, smoothstep, sub, unit


def _brush(m, path, width, depth, outward, seed, shade=0):
    """Sweep a tapered lock with a painted core, amber edges and broken bands of light.

    The existing hair palette maps each vertex from honey through blond to pearl.
    Keep this tonal scale even on very fine ends, so all hair colors retain the gleam.
    """
    from scenes.parts_fighter import HONEY, BLOND, PALE
    fine = width < .008
    sides = 8 if fine else 20
    n = max(16, (len(path) - 1) * 7)
    line = curve(path, n)
    last = None
    phase = seed * 2.4
    for i, p in enumerate(line):
        t = i / n
        tangent = unit(sub(line[min(n, i+1)], line[max(0, i-1)]))
        side = unit(cross(tangent, outward(p)))
        if last is not None:
            # Keep a flowing section at a curl that turns directly away from the head.
            transported = unit(sub(last, mul(tangent, dot(tangent, last))))
            if dot(side, transported) < 0:
                side = mul(side, -1)
            side = unit(mix(transported, side, .4))
        last = side
        front = cross(side, tangent)
        k = (.27 + .73 * smoothstep(0, .29, t)) * (1 - .976 * t ** 2.35)
        ring = []
        for j in range(sides):
            a = tau * j / sides
            x, y = cos(a), sin(a)
            fluting = cos(6 * a + phase + .75 * t)
            # The darkest amber runs along the thin edges, not across the whole lock.
            shade_edge = smoothstep(.56, .99, abs(x)) * .78
            groove = .39 * (.5 + .5 * fluting) ** 3
            root = .60 * (1 - smoothstep(.01, .25, t))
            ink = shade + root + groove + shade_edge + .35 * max(0, -y)
            if fine:
                ink = shade + .29 * (1 - y)
            light = .21 + .15 * sin(phase + 2 * a) + .11 * t
            # Anchor the highlight to the crown, so neighboring locks catch one
            # broken arc of light even though their lengths differ.
            arc = p[1] - 1.595 + .006 * fluting + .004 * sin(phase) + .37 * abs(p[0]) ** 1.5
            band = exp(-(arc / .008) ** 2)
            pearl = (light + 1.00 * band + .35 * t ** 3) * smoothstep(0, .76, y)
            tone = clamp(ink - pearl)
            m.now = mix(mix(BLOND, HONEY, tone), PALE, clamp(pearl - ink))
            taper = k * (1 - .035 * fluting)
            q = add(mul(side, .5 * width * x * taper), mul(front, .5 * depth * y * taper))
            ring.append(m.point(add(p, q)))
        if i == 0:
            m.face(ring, HAIR, True)
        else:
            for j in range(sides):
                m.face((prev[j-1], ring[j-1], ring[j], prev[j]), HAIR, True)
        prev = ring
    m.face(ring[::-1], HAIR, True)


def swept_locks(m, out):
    """A broad swept fringe with asymmetrical layered tips and a few loose curls."""
    from scenes.parts_fighter import lock, scalp
    for side in (-1, 1):
        for j in range(10):
            a = 1.33 + j * .192
            x, z = .105 * sin(a), .115 * cos(a) - .010
            lock(m, [(.015, 1.618, -.015), scalp(side * a, 1.604, .009),
                     scalp(side * a, 1.538, .015), (side * x, 1.457, z),
                     (side * x * .94, 1.405, z - .014), (side * x * .74, 1.382, -.049)],
                 .054, .024, out, steps=18, sides=12, seed=70 + j, root=.27, tone=.10)
        # Rolled layers around the ears and wisps over the cheek.
        for j in range(4):
            x, z, y = .107 + j * .005, .041 - j * .021, 1.401 + .015 * j
            _brush(m, [(.035 * side, 1.618, .008), (.085 * side, 1.561, z - .031),
                       (x * side, 1.489, z), ((x + .007) * side, y + .029, z - .006),
                       ((x + .002) * side, y, z + .002), ((x - .024) * side, y - .028, z + .029)],
                   .035, .016, out, 51 + j, .15)
        tendrils(m, side, out)

    # Layering starts above the ear and ends at the part. Outer locks flick up,
    # while the innermost two turn down near the bridge of the nose.
    for j, (w, points) in enumerate(_FRINGE):
        _brush(m, [(x/1000, 1.5 + y/1000, z/1000) for x, y, z in points],
               w/1000, min(w * .62, 19)/1000, out, j + 2, -.08 if j % 3 != 1 else .06)
    for j, path in enumerate(_SILKS):
        _brush(m, [(x/1000, 1.5 + y/1000, z/1000) for x, y, z in path], .0025, .0016, out, j + 90, -.12)
    return m


_SILKS = (
    [(19,126,65),(-9,129,108),(-34,103,127),(-62,70,130),(-79,42,132),(-106,21,119),(-145,21,89),(-167,33,65)],
    [(19,129,65),(26,100,110),(17,68,137),(-4,38,138),(-28,13,134),(-61,-3,125)],
    [(29,127,55),(54,113,93),(72,81,108),(80,46,112),(103,18,103),(140,24,87)],
    [(17,126,32),(-23,132,62),(-62,118,84),(-85,91,88),(-101,62,101),(-130,41,85),(-162,51,63)],
)


def tendrils(m, side, out):
    """Downward curls follow the cheek, upward curls fan away above the braid."""
    paths = [
        (25, [(60,92,57),(79,41,83),(88,-1,86),(78,-44,84),(87,-78,86),(104,-91,83)]),
        (13, [(74,78,42),(89,39,61),(89,6,65),(87,-38,71),(93,-66,73),(104,-73,75)]),
        (3, [(67,89,62),(85,48,86),(90,12,94),(82,-40,94),(94,-87,98),(119,-87,77)]),
        (8, [(82,55,69),(95,9,80),(83,-36,88),(76,-65,83),(86,-82,88)]),
        (4, [(88,49,37),(118,-4,35),(149,-37,27),(166,-42,19),(184,-38,13),(193,-30,9)]),
        (4, [(89,12,61),(105,-36,56),(127,-72,54),(148,-80,52),(160,-77,53)]),
        (9, [(85,15,42),(109,-23,59),(121,-75,58),(115,-101,67),(87,-121,79)]),
    ]
    for j, (w, path) in enumerate(paths):
        _brush(m, [(side*x/1000, 1.5 + y/1000 + side*.013*(i/len(path))**2, z/1000) for i,(x,y,z) in enumerate(path)],
               w/1000, w/1800, out, 17 + j, .17 if j % 2 else -.11)


# A compact drawing grid in mm relative to eye level plus 22 mm.
# Each entry gives the full width and the centerline from roots to tip.
_FRINGE = (
    (17, [(24,128,3),(-25,141,14),(-77,124,25),(-112,84,34),(-138,30,30),(-152,15,45)]),
    (31, [(21,132,5),(-41,134,12),(-84,106,25),(-110,68,31),(-118,25,19),(-131,-18,26)]),
    (53, [(15,127,2),(-44,126,39),(-87,92,49),(-103,38,48),(-106,-4,49),(-128,-26,35)]),
    (47, [(20,126,2),(-26,128,41),(-67,90,70),(-94,42,74),(-124,18,54),(-145,26,41)]),
    (46, [(22,130,7),(-15,128,52),(-54,85,94),(-86,38,96),(-119,11,74),(-145,8,57)]),
    (52, [(24,130,7),(-1,130,63),(-30,87,117),(-59,40,110),(-83,14,106),(-116,-3,83)]),
    (43, [(20,129,6),(21,124,65),(10,85,108),(-13,43,126),(-39,17,117),(-76,10,101)]),
    (48, [(21,125,5),(56,114,37),(84,76,53),(91,31,60),(103,-8,57),(136,-23,39)]),
    (48, [(20,127,7),(50,121,56),(66,87,93),(68,40,96),(87,10,85),(111,2,66)]),
    (42, [(22,129,9),(43,128,64),(45,83,106),(48,46,110),(61,18,109),(90,1,87)]),
    (32, [(21,130,4),(29,126,72),(26,81,119),(14,39,127),(-2,10,117),(-20,1,109)]),
    (22, [(20,133,9),(36,132,73),(35,91,119),(28,50,123),(29,30,120),(35,15,114)]),
    (23, [(22,130,11),(-4,134,67),(-37,97,117),(-69,62,126),(-98,32,111),(-135,15,88),(-154,21,60)]),
    (15, [(19,128,8),(-25,137,52),(-59,108,105),(-92,60,114),(-124,29,92),(-144,39,79)]),
    (12, [(22,133,16),(12,131,85),(-6,84,128),(-34,39,142),(-44,17,132),(-57,2,117)]),
    (7, [(8,98,101),(-23,73,129),(-64,31,140),(-101,2,121),(-134,-1,94),(-163,12,80)]),
    (6, [(19,129,28),(-9,136,71),(-49,105,118),(-85,57,119),(-113,41,105),(-137,42,80)]),
    (5, [(18,128,24),(55,133,81),(75,111,108),(95,76,125),(121,47,121),(145,39,116),(164,42,107),(181,55,101)]),
    (5, [(32,108,99),(53,74,132),(61,36,125),(81,8,114),(119,2,98)]),
    (4, [(24,132,20),(34,135,73),(38,106,120),(35,75,135),(38,49,130),(52,28,120)]),
    (3, [(22,130,14),(7,138,63),(-11,123,109),(-34,87,139),(-74,49,147),(-124,39,108)]),
)
