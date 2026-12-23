"""A violin and its bow in millimetres, along +X, with the belly facing +Z. The body starts at X = 0 and the wood grain runs along X."""
from math import copysign
from scenes.parts_product import *

# Half of the outline, from the end button to the neck. Three curves meet at two corners.
LOWER = [(0, 0), (.6, 16), (3, 34), (9, 55), (21, 77), (42, 95), (72, 103.5), (98, 101), (116, 94.5), (126, 91.5), (132, 92.5)]
WAIST = [(137.5, 89), (138.6, 80), (144, 68.5), (157, 59), (176, 55.5), (195, 57), (209, 62.5), (217, 70), (220, 78.5)]
UPPER = [(225, 80.5), (230, 77.5), (241, 77.5), (262, 82), (285, 84), (310, 79), (332, 65), (346, 46), (353, 27), (355.4, 12), (355.6, 0)]
LENGTH, ARCH, EDGE, RIB = 355.6, 15.0, 4.0, 31.0


def centre_of(points):
    return mul(tuple(map(sum, zip(*points))), 1 / len(points))


def ccw(shape):
    area = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(shape, shape[1:] + shape[:1]))
    return shape if area > 0 else shape[::-1]


def outline(steps=4):
    line = spline(LOWER, steps) + spline(WAIST, steps) + spline(UPPER, steps)
    out = [line[0]]
    for p in line[1:]:
        if p[0] > out[-1][0] + 1e-3: out.append((p[0], max(0, p[1])))
    return out


HALF = outline(8)


def half_width(x):
    for a, b in zip(HALF, HALF[1:]):
        if a[0] <= x <= b[0]: return lerp(a[1], b[1], (x - a[0]) / (b[0] - a[0]))
    return 0.0


def belly(x, y):
    """Height of the arched top above the ribs."""
    u = min(1.0, abs(y) / max(1e-6, half_width(x)))
    along = max(0.0, 1 - abs(2 * clamp(x / LENGTH) - 1) ** 3) ** .95
    across = (.5 + .5 * cos(pi * min(1, u / .93))) ** .88
    return EDGE + ARCH * along * across - 1.1 * along * exp(-((u - .90) / .06) ** 2)


def body():
    """Slots: 0 belly, 1 back and ribs, 2 dark inlay."""
    m, line = Mesh(), outline(3)
    for sign, slot in ((1, 0), (-1, 1)):
        rows = []
        for x, w in line:
            row = []
            for i in range(17):
                u = i / 8 - 1
                u = copysign(abs(u) ** .85, u)
                z = belly(x, u * w)
                row.append((x, u * w, z if sign > 0 else -RIB - z))
            rows.append(row)
        plate_ = Mesh()
        plate_.grid(rows[1:-1], slot=slot)
        if dot(plate_.normal(plate_.faces[len(plate_.faces) // 2]), (0, 0, sign)) < 0: plate_.faces = [f[::-1] for f in plate_.faces]
        m.join(plate_)
    loop = [(x, w) for x, w in line] + [(x, -w) for x, w in reversed(line[1:-1])]
    for z, slot in ((EDGE - 1.9, 0), (-RIB - EDGE + 1.9, 1)):
        m.join(tube([(x, y, z) for x, y in loop], 2.05, 6, slot, closed=True))
    ribs = offset(ccw(loop), -2.6)
    m.join(loft([[(x, y, z) for x, y in ribs] for z in (-RIB - 1, 1)], 1, caps=False))
    inlay = Mesh()
    inlay.grid([[(x, y, belly(x, y) + .22) for x, y in offset(ccw(loop), d)] for d in (-4.4, -5.7)], True, 2, True)
    if inlay.normal(inlay.faces[5])[2] < 0: inlay.faces = [f[::-1] for f in inlay.faces]
    return m.join(inlay)


def sound_holes():
    """The two f-holes, laid on the belly."""
    m = Mesh()
    path = [(200.5, 22.5, 1.3), (205.6, 24.6, 1.4), (206.6, 28.6, 1.7), (200, 32.2, 2.4), (182, 33.4, 3.0), (163, 33.8, 3.2), (145, 33.4, 2.9), (133, 33.4, 2.1), (126.6, 36.2, 1.5), (127.6, 41, 1.3)]
    line = spline(path, 6)
    def lay(shape):
        for side in (1, -1):
            m.face([m.point((x, side * y, belly(x, y) + .3)) for x, y in shape], 0, True)
    rows = []
    for i, (x, y, w) in enumerate(line):
        a, b = line[max(0, i - 1)], line[min(len(line) - 1, i + 1)]
        d = hypot(b[0] - a[0], b[1] - a[1])
        n = (-(b[1] - a[1]) / d, (b[0] - a[0]) / d)
        rows.append([(x + n[0] * w * k, y + n[1] * w * k) for k in (-1, 0, 1)])
    for r, q in zip(rows, rows[1:]):
        for i in range(2): lay([r[i], r[i + 1], q[i + 1], q[i]])
    for x, y, r in ((199.6, 21.4, 3.3), (132.6, 42.0, 4.3)):
        ring = circle(r, 24, (x, y))
        for i in range(24): lay([(x, y), ring[i], ring[(i + 1) % 24]])
    for k in (-1, 1):
        lay([(164.6, 33.8 + k * 3), (161.4, 33.8 + k * 3), (163, 33.8 + k * 5)])
    m.faces = [f if m.normal(f)[2] > 0 else f[::-1] for f in m.faces]
    return m


def loft(rows, slot=0, smooth=True, caps=True):
    """A solid through closed sections, with its faces turned outward."""
    m = Mesh()
    m.grid(rows, True, slot, smooth)
    volume = 0.0
    for f in m.faces:
        a = m.points[f[0]]
        for i, j in zip(f[1:], f[2:]): volume += dot(sub(a, rows[0][0]), cross(sub(m.points[i], rows[0][0]), sub(m.points[j], rows[0][0])))
    if volume < 0: m.faces = [f[::-1] for f in m.faces]
    if caps:
        for row, near in ((rows[0], rows[1]), (rows[-1], rows[-2])):
            m.face([m.point(p) for p in row], slot)
            if dot(m.normal(m.faces[-1]), sub(centre_of(row), centre_of(near))) < 0: m.faces[-1] = m.faces[-1][::-1]
    return m


def board_top(x):
    return lerp(40.5, 21.0, (x - 218) / 270)


def neck():
    """Neck, pegbox and scroll."""
    m, rows = Mesh(), []
    for x, w, low in ((490, 11.6, 4), (470, 11.8, 2.4), (430, 12.8, 1.2), (395, 14.2, .5), (378, 15.2, -2), (368, 16.4, -8), (361, 17.6, -18), (356.5, 18, -28), (353.5, 18, -33)):
        top = board_top(x) - 4.6
        rows.append([(x, w * cos(a), top if sin(a) > -.02 else top + (top - low) * sin(a)) for a in (tau * i / 28 for i in range(28))])
    m.join(loft(rows))
    # The pegbox is two cheeks and a floor.
    for side in (-1, 1):
        rows = []
        for x, half, top, low in ((487, 12.4, 17.5, 3.5), (497, 13.4, 16.2, -2.5), (512, 12.6, 13.2, -7.5), (528, 11.2, 9.6, -12), (543, 9.8, 5.6, -16.4), (556, 8.8, .5, -20)):
            a, b = side * (half - 4.0), side * half
            rows.append([(x, a, low), (x, b, low + 1.2), (x, b, top - 1), (x, (a + b) / 2, top), (x, a, top - 1)])
        m.join(loft(rows, smooth=False))
    m.join(loft([[(x, y * h, z) for y, z in ((-1, low), (1, low), (1, low + 5), (-1, low + 5))] for x, h, low in ((487, 12, 3.2), (497, 13, -3), (512, 12.2, -8), (528, 10.8, -12.6), (543, 9.4, -17), (556, 8.4, -20.6))], smooth=False))
    # The scroll is a band that winds inward and grows wider, so every turn stands proud of the last.
    cx, cz, rows, n = 571, -.5, [], 92
    for i in range(n + 1):
        t = i / n
        a = -pi / 2 - .62 + tau * 2.05 * t
        r = 21.5 * (1 - t) ** .82 + 2.6
        thick, wide = lerp(7.6, 3.0, t ** .7), lerp(8.6, 19.8, t ** .9)
        section = [(0, -1), (0, 1), (-.18, 1.06), (-.82, 1.06), (-1, 1), (-1, -1), (-.82, -1.06), (-.18, -1.06)]
        rows.append([(cx + (r + thick * q) * cos(a), wide * k, cz + (r + thick * q) * sin(a)) for q, k in section])
    m.join(loft(rows))
    for side in (-1, 1):
        m.join(cylinder(3.9, 3, 24, 3.0, .8), (cx, side * 18.6, cz), (90 * side, 0, 0))
    return m


def fittings():
    """Fingerboard, nut, pegs, tailpiece, chinrest and button. Slots: 0 ebony, 1 metal."""
    m, rows = Mesh(), []
    for x in (218, 219.5, 260, 320, 400, 487, 488):
        half, top = lerp(21, 11.8, (x - 218) / 270), board_top(x)
        k = .96 if x in (218, 488) else 1
        arc = [(half * k * u, top - (half * half * u * u) / 84 - (1 - k) * 12) for u in (i / 8 - 1 for i in range(17))]
        low = top - half * half / 84 - 4.6
        rows.append([(x, y, z) for y, z in arc] + [(x, half * k * .96, low), (x, -half * k * .96, low)])
    m.join(loft(rows))
    m.join(loft([[(x, y * 11.9, board_top(488) + z) for y, z in ((-1, -5), (1, -5), (1, .2), (.5, 1.5), (0, 1.9), (-.5, 1.5), (-1, .2))] for x in (488.2, 493)], smooth=False))
    for k, x in enumerate((503, 516.5, 530, 543)):
        peg = lathe(turned([(0, -27), (2.6, -27)], [(2.6, -27), (3.7, 9), (4.0, 12)], [(4.0, 12), (5.9, 13), (5.9, 15), (4.4, 16)], [(4.4, 16), (3.4, 18), (3.6, 21)], steps=1), 14)
        peg.join(sphere(1, 14, 8).bend(lambda x, y, z: (9.6 * x * (1 + .12 * y), 30.5 + 10.2 * y, 4.1 * z * (1 - .35 * x * x)))).join(sphere(1.7, 10, 6), (0, 41.3, 0))
        m.join(peg, (x, 0, lerp(9, -5, (x - 503) / 40)), turns((0, (0, 38, -24, 62)[k], 0), (0, 0, 180 * (k % 2))))
    rows = []
    for x, half, z in ((14, 10.2, 20), (16, 11, 21), (50, 13, 25.5), (90, 17, 31.5), (118, 21, 36), (126, 21.4, 37), (128, 20.6, 36.6)):
        low = z - half * half / 70 - 5
        rows.append([(x, half * u, z - half * half * u * u / 70) for u in (i / 7 - 1 for i in range(15))] + [(x, half * .9, low), (x, -half * .9, low)])
    m.join(loft(rows))
    m.join(loft([[(x, y * 17, z) for y, z in ((-1, 0), (1, 0), (1, 6), (.6, 8.6), (-.6, 8.6), (-1, 6))] for x in (-2.4, 6)], smooth=False))
    m.join(lathe(turned([(0, -2), (6.4, -2)], [(6.4, -2), (6.9, 1), (5.4, 4), (4.6, 7)], [(4.6, 7), (6.6, 10), (6.4, 13), (3, 15), (0, 15.3)]), 18), (-.5, 0, -RIB / 2), (0, 0, 90))
    for y in (-3.5, 3.5):
        m.join(tube(spline([(17, y, 17), (4, y, 9.4), (-5, y * 1.2, 3), (-8, y * 1.4, -RIB / 2)], 5), 1.0, 8))
    # Chinrest: a shallow cup beside the tailpiece, with its clamp.
    def cup(r, down): return [(38 + 30 * r * cos(a) * (1 - .12 * cos(a)), -56 + 37 * r * sin(a), 21.5 + 7.5 * r ** 2.4 - down) for a in (tau * i / 28 for i in range(28))]
    shells = [cup(j / 8, 0) for j in range(1, 9)] + [cup(j / 8, 3.4 * (1 - .75 * (j / 8) ** 4)) for j in range(8, 0, -1)]
    m.join(loft(shells))
    for y in (-46, -62):
        x = (y + 46) * -.35
        m.join(tube([(4 + x, y, 22), (-3 + x, y, 14), (-3 + x, y, -RIB - 6), (6 + x, y, -RIB - 9)], 1.5, 8), slot=1)
        m.join(cylinder(3, 13, 16, bevel=.6, slot=1), (-3 + x, y, -RIB / 2 - 6), (90, 0, 0))
    for y in (-15, -5, 5, 15):
        m.join(cylinder(2.6, 4, 16, bevel=.6, slot=1), (112, y * .95, 35 - y * y / 70), (90, 0, 0))
    return m


def bridge():
    """The maple bridge. Slots: 0 maple, 1 dark cut-outs."""
    top = [(-19, 25.5), (-10, 29.6), (0, 31), (10, 29.6), (19, 25.5)]
    right = [(20.8, 23.5), (20.4, 20), (16.5, 17.5), (15.2, 14), (17.4, 10.4), (19.2, 6), (21, 1.6), (21, 0), (10.5, 0), (9, 2.2), (4.5, 4.4), (0, 5.2)]
    m = plate(ccw(spline(top, 4) + right + [(-x, y) for x, y in reversed(right[:-1])]), 3.2, .35)
    heart = [(4.2 * sin(a) ** 3, 16.4 + .30 * (13 * cos(a) - 5 * cos(2 * a) - 2 * cos(3 * a) - cos(4 * a))) for a in (tau * i / 28 for i in range(28))]
    for shape in (heart[:-1], circle(2.5, 18, (12.3, 21)), circle(2.5, 18, (-12.3, 21))):
        m.join(plate(ccw(shape), .12, bottom=False), (0, 3.2, 0), slot=1)
    base = belly(160, 15) - 1.4
    m.points = [(161.6 - y, -x, base - z) for x, y, z in m.points]
    return m


def strings():
    """Slots: 0 wound silver, 1 coloured silk."""
    m, base = Mesh(), belly(160, 15) - 1.4
    for k, (y, r) in enumerate(((16.6, .62), (5.6, .68), (-5.6, .78), (-16.6, .9))):
        start = (121, y * .95, 36.5 - y * y / 70)
        crown = (160, y, base + 31 - y * y / 50 + r * .6)
        peg_x, peg_z = ((543, -5), (516.5, 4.3), (503, 9), (530, -.4))[k]
        m.join(tube([start, crown, (489, y * .49, board_top(488) + 1.8 - abs(y) * .03), (peg_x, y * .30, peg_z + 3.8)], r, 8))
        m.join(tube([start, mix(start, crown, .45)], r * 1.45, 8, 1))
    return m


def bow():
    """A bow along +X with its stick above the hair. Slots: 0 stick, 1 hair, 2 ebony, 3 silver, 4 pearl."""
    m = Mesh()
    def height(x): return 21 - 13.5 * sin(pi * clamp(x / 690)) ** 1.1 + x / 350
    def upright(shape, thick, bevel, slot): m.join(Mesh().join(plate(ccw(shape), thick, bevel, steps=2, slot=slot), (0, -thick / 2, 0)), rot=(180, 0, 0))
    m.join(tube([(x, 0, height(x)) for x in (700 * i / 40 for i in range(41))], [4.3 - 1.7 * i / 40 for i in range(41)], 12))
    upright([(694, 26), (706, 27), (717, 24), (728, 8), (731, -2.5), (722, -2.5), (712, 1), (704, 10), (694, 18.6)], 8.4, 1.6, 0)
    upright([(711, -4.2), (731.5, -4.2), (731.5, -2.6), (711, -2.6)], 8.6, .2, 4)
    m.join(loft([[(x, -5, -1.4), (x, 5, -1.4), (x, 5, -.7), (x, -5, -.7)] for x in (56, 300, 712)], 1, False))
    upright(spline([(20, 16.6), (66, 16.6), (66, 13), (60, 5), (64, -1.5), (40, -2.6), (20, -2.4)], 3, True), 11.5, 1.2, 2)
    for side in (-1, 1):
        m.join(cylinder(3.3, .5, 24, slot=4).join(plate(circle(4.6, 24), .4, 0, circle(3.8, 24), 3)), (42, side * 5.7, 7), (90 * side, 0, 0))
    m.join(cylinder(5.0, 14, 24, bevel=.8, slot=3), (0, 0, height(0)), (0, 0, 90))
    m.join(tube([(70, 0, height(70)), (140, 0, height(140))], 4.75, 12, 3)).join(tube([(48, 0, height(48)), (82, 0, height(82))], 5.2, 14, 2))
    return m
