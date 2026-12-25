"""Staunton chessmen in millimetres, on Y = 0. Knights look along +Z.

The meshes are light on purpose: give each piece a subdivide modifier.
"""
from scenes.parts_product import *

SIDES = 26


def foot(r, k=1.0):
    """The weighted base that every piece shares, up to the start of its stem."""
    return [[(0, 0), (r * .96, 0)], [(r * .96, 0), (r, r * .05), (r, r * .22), (r * .95, r * .29)], [(r * .95, r * .29), (r * .91, r * .31)], [(r * .91, r * .31), (r * .91, r * .36)],
            [(r * .91, r * .36), (r * .88, r * .47), (r * .76, r * .61), (r * .70, r * .67)], [(r * .70, r * .67), (r * .72, r * .71), (r * .69, r * .77), (r * .62, r * .80)]]


def collar(y, r, stem):
    """A pair of thin discs below the head."""
    return [[(stem, y), (r * .75, y + 1.2)], [(r * .75, y + 1.2), (r * .97, y + 1.8), (r, y + 2.5), (r * .93, y + 3.2)], [(r * .93, y + 3.2), (r * .66, y + 4.0)],
            [(r * .66, y + 4.0), (r * .78, y + 4.7), (r * .78, y + 5.6), (r * .6, y + 6.4)]]


def pawn():
    return lathe(turned(*foot(15.5), [(9.6, 12.4), (7.4, 17), (5.6, 23), (4.8, 29.5)], [(4.8, 29.5), (7.4, 30.4), (8.6, 31.4), (8.2, 32.4), (5.2, 33.3)],
                        [(4.9, 33.4)] + [(8.2 * sin(a), 40.2 - 8.2 * cos(a)) for a in (pi * (.21 + .79 * i / 6) for i in range(7))]), SIDES, crease=30)


def rook():
    m = lathe(turned(*foot(18.5), [(11.5, 14.8), (9.8, 21), (8.9, 30), (8.6, 38)], [(8.6, 38), (10.8, 39.2), (11.4, 40.2), (10.6, 41.2)], [(10.6, 41.2), (9.3, 42.2), (10.4, 46), (12.6, 48.6)],
                     [(12.6, 48.6), (12.6, 52)], [(12.6, 52), (0, 52)]), SIDES, crease=30)
    for k in range(6):
        a = [pi / 180 * (60 * k - 21 + 42 * i / 8) for i in range(9)]
        shape = [(12.6 * cos(t), 12.6 * sin(t)) for t in a] + [(9.4 * cos(t), 9.4 * sin(t)) for t in reversed(a)]
        m.join(plate(shape, 6, .4), (0, 51.6, 0))
    return m


def bishop():
    m = lathe(turned(*foot(17.5), [(10.8, 14), (8.2, 21), (6.4, 31), (5.6, 42)], *collar(42, 10.2, 5.6)), SIDES, crease=30)
    head = lathe(spline([(5.6, 48.2), (8.0, 51.5), (9.3, 55.5), (8.6, 60), (6.0, 65.5), (3.0, 69.4), (1.5, 70.6)], 5), 60, crease=80)
    slope = unit((0, .62, .78))
    def cut(x, y, z):
        d = dot((x, y - 62.5, z - 3.2), slope)
        k = smoothstep(.95, .55, abs(d)) * smoothstep(-1.5, .5, z + (y - 60) * .35)
        return (x * (1 - .33 * k), y, z * (1 - .55 * k))
    m.join(head.bend(cut))
    return m.join(sphere(2.5, 14, 8), (0, 72.4, 0))


def crown_cup(r0, y0, r1, y1, points, dip, sides=72):
    """A flaring coronet with rounded notches in its rim."""
    m, rows = Mesh(), []
    angles = [tau * i / sides for i in range(sides)]
    def rim(a): return y1 - dip * (.5 - .5 * cos(points * a)) ** 2.2
    for j in range(6):
        t = j / 5
        r = lerp(r0, r1, t ** 1.5)
        rows.append([(r * cos(a), lerp(y0, rim(a), t), r * sin(a)) for a in angles])
    for back, low in ((.9, 0), (1.9, .02), (2.3, .6)):
        rows.append([((r1 - back) * cos(a), lerp(rim(a), y1 - dip * 1.15, low), (r1 - back) * sin(a)) for a in angles])
    m.grid(rows, True, smooth=True, flip=True)
    return m


def queen():
    m = lathe(turned(*foot(20), [(12.4, 16), (9.6, 24), (7.6, 37), (6.8, 54)], *collar(54, 12.2, 6.8), [(7.2, 60.4), (7.0, 62)]), SIDES, crease=30)
    m.join(crown_cup(7.0, 61.5, 11.4, 80.5, 9, 3.2))
    m.join(lathe(turned([(9.6, 77.0), (8.4, 79.2), (5.2, 81.4), (2.4, 82.2)]), SIDES))
    return m.join(sphere(3.1, 14, 8), (0, 84.6, 0))


def king():
    m = lathe(turned(*foot(21.5), [(13.3, 17.2), (10.2, 26), (8.0, 41), (7.2, 60)], *collar(60, 13, 7.2), [(7.8, 66.4), (7.6, 68)], [(7.6, 68), (9.2, 76), (11.4, 84.5)],
                     [(11.4, 84.5), (12.0, 85.4), (11.7, 86.4), (10.8, 86.9)], [(10.8, 86.9), (9.0, 89.6), (5.4, 91.8), (2.6, 92.6)], [(2.6, 92.6), (2.9, 93.6), (2.2, 94.6), (0, 94.8)]), SIDES, crease=30)
    cross_shape = [(-1.0, 0), (1.0, 0), (.75, 3.4), (3.4, 2.7), (3.4, 6.1), (.75, 5.4), (1.5, 8.9), (-1.5, 8.9), (-.75, 5.4), (-3.4, 6.1), (-3.4, 2.7), (-.75, 3.4)]
    return m.join(plate(cross_shape, 2.4, .35), (0, 94.2, -1.2), (90, 0, 0))


# Side view of the horse: throat side, mane side and half thickness, from the base to the lips.
HORSE = [((13.2, 15.5), (-13.2, 15.5), 10.5), ((14.6, 21), (-15.2, 23), 9.8), ((13.4, 28), (-17.2, 35), 8.9), ((9.6, 34), (-16.6, 47), 8.2), ((5.6, 38.2), (-12.4, 57.5), 7.8),
         ((5.0, 40.8), (-6.4, 64), 7.8), ((9.0, 41.4), (.6, 66.4), 7.6), ((14.0, 40.4), (7.2, 63), 6.6), ((18.0, 38), (13.2, 57), 5.6), ((20.6, 35.6), (18.0, 51.2), 5.1),
         ((22.8, 33.6), (21.8, 46.4), 5.2), ((25.2, 33.0), (25.2, 42.4), 4.9), ((26.8, 34.8), (27.2, 39.6), 3.4)]


def knight(rows=62, across=15):
    m = lathe(turned(*foot(18.5), [(11.5, 14.8), (12.6, 15.6), (12.4, 16.6)], [(12.4, 16.6), (0, 16.8)]), SIDES, crease=30)
    flat = [(*f, *b, t) for f, b, t in HORSE]
    line = resample(spline(flat, 10), rows)
    def bump(x, y, cx, cy, r, h): return h * exp(-((x - cx) ** 2 + (y - cy) ** 2) / (r * r))
    def relief(x, y):
        z = bump(x, y, 4.6, 50.0, 5.4, 1.5) - bump(x, y, 11.6, 48.6, 3.8, 1.0)
        z += bump(x, y, 8.4, 58.6, 2.8, 1.2) - bump(x, y, 11.6, 55.0, 2.2, .7)
        z += bump(x, y, 23.0, 41.2, 2.6, .9) - bump(x, y, 24.0, 41.4, 1.1, 2.0)
        lips = 36.2 + .42 * (27 - x)
        if x > 15.5:
            z -= 1.6 * exp(-((y - lips) / .6) ** 2) * smoothstep(15.5, 18.5, x)
        z += .8 * exp(-((y - (30 + .9 * (x + 14))) / 3.4) ** 2) * smoothstep(-13, -4, x) * smoothstep(12, 5, x)
        return z
    loops = []
    for fx, fy, bx, by, t in line:
        loop = []
        for side in (1, -1):
            for i in range(across):
                q = i / across
                q = q if side > 0 else 1 - q
                e = .5 - .5 * cos(pi * q)
                x, y = lerp(fx, bx, e), lerp(fy, by, e)
                z = t * max(0.0, 1 - abs(2 * e - 1) ** 2.5) ** .5
                z += relief(x, y) * smoothstep(0, .6, z / t)
                loop.append((x, y, side * z))
        loops.append(loop)
    head = Mesh()
    ids = head.grid(loops, True)
    head.face(ids[-1], 0, True)
    head.turned()
    # Mane: locks that fall from the crest to both sides.
    crest = [(p[2], p[3], p[4]) for p in line]
    for side in (-1, 1):
        for k in range(17):
            i = round(lerp(rows * .50, rows * .09, k / 16))
            x, y, t = crest[i]
            d = unit((crest[i - 3][0] - x, crest[i - 3][1] - y, 0))
            inward = (-d[1], d[0]) if -d[1] > 0 else (d[1], -d[0])
            path = []
            for j in range(7):
                u = j / 6
                go, drop = 8.2 * u ** .8 + .7 * sin(u * 5), 9.5 * u ** 1.5
                path.append((x + inward[0] * go + d[0] * drop, y + inward[1] * go + d[1] * drop, side * (.4 + (t * .95 - .2) * sin(pi / 2 * min(1, u * 1.45)) ** .75)))
            head.join(tube(path, [1.2, 1.6, 1.65, 1.5, 1.2, .8, .2], 6))
    head.join(tube([(x + .4, y - .2, 0) for x, y, _ in crest[round(rows * .1):round(rows * .5)]], 1.7, 7))
    for k in range(4):
        z = (k - 1.5) * 1.3
        head.join(tube(spline([(.4, 66.4, z * .7), (5.0, 65.6, z), (9.0, 62.4, z * 1.15), (11.4 - abs(z) * .5, 59.2, z * .9)], 4), [1.0, 1.2, 1.3, 1.35, 1.35, 1.3, 1.2, 1.1, 1.0, .8, .6, .4, .2], 6))
    for side in (-1, 1):
        head.join(tube(spline([(1.6, 62.5, side * 3.9), (1.2, 66.5, side * 4.6), (1.8, 69.6, side * 4.8), (3.0, 72.2, side * 4.2)], 4), [1.9, 2.15, 2.3, 2.35, 2.3, 2.15, 1.95, 1.7, 1.4, 1.1, .75, .4, .1], 7))
        head.join(sphere(1.25, 12, 8), (9.0, 57.6, side * 6.5))
    # Turn the side view so that the horse looks along +Z.
    m.join(head, rot=(0, -90, 0))
    return m


PIECES = {"K": king, "Q": queen, "R": rook, "B": bishop, "N": knight, "P": pawn}
NAMES = {"K": "King", "Q": "Queen", "R": "Rook", "B": "Bishop", "N": "Knight", "P": "Pawn"}
