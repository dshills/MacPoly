"""Precision parts for the close-up scenes: gears, plates, screws, knurls and engraved lettering.

Flat parts use (x, y) outlines that lie on Y = 0 and rise along Y, with the outline's y pointing to -Z.
So they read correctly from above. Turn them by rot=(90, 0, 0) to make them face +Z.
"""
import os
from kit import *


# ---- Curves --------------------------------------------------------------
def spline(points, steps=8, closed=False):
    """A smooth curve through points of any dimension."""
    n = len(points)
    out = []
    for i in range(n if closed else n - 1):
        if closed:
            a, b, c, d = (points[(i + k) % n] for k in (-1, 0, 1, 2))
        else:
            a, b, c, d = points[max(0, i - 1)], points[i], points[i + 1], points[min(n - 1, i + 2)]
        for k in range(steps):
            t = k / steps
            out.append(tuple(.5 * (2 * q + (r - p) * t + (2 * p - 5 * q + 4 * r - w) * t * t + (3 * q - p - 3 * r + w) * t ** 3)
                             for p, q, r, w in zip(a, b, c, d)))
    if not closed:
        out.append(tuple(points[-1]))
    return out


def resample(points, count, closed=False):
    """Points at equal distances along a line."""
    line = list(points) + ([points[0]] if closed else [])
    ends = [0.0]
    for a, b in zip(line, line[1:]):
        ends.append(ends[-1] + sqrt(sum((q - p) ** 2 for p, q in zip(a, b))))
    out, k = [], 0
    for i in range(count):
        d = ends[-1] * i / (count if closed else count - 1)
        while k < len(line) - 2 and ends[k + 1] < d:
            k += 1
        t = (d - ends[k]) / ((ends[k + 1] - ends[k]) or 1)
        out.append(tuple(p + (q - p) * t for p, q in zip(line[k], line[k + 1])))
    return out


def circle(radius, sides=64, at=(0, 0), start=0.0):
    return [(at[0] + radius * cos(start + tau * i / sides), at[1] + radius * sin(start + tau * i / sides)) for i in range(sides)]


def round_rect(width, height, radius, steps=8):
    out = []
    for k, (sx, sy) in enumerate(((1, 1), (-1, 1), (-1, -1), (1, -1))):
        for i in range(steps + 1):
            a = pi / 2 * (k + i / steps)
            out.append((sx * (width / 2 - radius) + radius * cos(a), sy * (height / 2 - radius) + radius * sin(a)))
    return out


def offset(outline, distance):
    """Move a counterclockwise outline outward, or inward when negative."""
    out, n = [], len(outline)
    for i, p in enumerate(outline):
        a, b = outline[i - 1], outline[(i + 1) % n]
        u, v = (p[0] - a[0], p[1] - a[1]), (b[0] - p[0], b[1] - p[1])
        lu, lv = hypot(*u) or 1, hypot(*v) or 1
        n1, n2 = (u[1] / lu, -u[0] / lu), (v[1] / lv, -v[0] / lv)
        c = 1 + n1[0] * n2[0] + n1[1] * n2[1]
        k = distance / max(c, .5)
        out.append((p[0] + (n1[0] + n2[0]) * k, p[1] + (n1[1] + n2[1]) * k))
    return out


# ---- Flat parts ----------------------------------------------------------
def _strip(m, low, high, y0, y1, slot, crease, inward=False):
    """A wall between two loops. Corners sharper than `crease` degrees stay crisp."""
    n = len(low)
    first, last = [0] * n, [0] * n
    for i, p in enumerate(low):
        a, b = low[i - 1], low[(i + 1) % n]
        turn = atan2(b[1] - p[1], b[0] - p[0]) - atan2(p[1] - a[1], p[0] - a[0])
        first[i] = (m.point((p[0], y0, -p[1])), m.point((high[i][0], y1, -high[i][1])))
        sharp = abs((turn + pi) % tau - pi) > crease * pi / 180
        last[i] = (m.point((p[0], y0, -p[1])), m.point((high[i][0], y1, -high[i][1]))) if sharp else first[i]
    for i in range(n):
        a, b = first[i], last[(i + 1) % n]
        f = (a[0], b[0], b[1], a[1])
        m.face(f[::-1] if inward else f, slot, True)


def _convex(outline):
    n = len(outline)
    return all((outline[i][0] - outline[i-1][0]) * (outline[(i+1) % n][1] - outline[i][1])
               - (outline[i][1] - outline[i-1][1]) * (outline[(i+1) % n][0] - outline[i][0]) > -1e-12 for i in range(n))


def plate(outline, height, bevel=0.0, hole=None, slot=0, crease=32, steps=1, top=None, bottom=True):
    """A flat part cut from sheet. `hole` needs as many points as the outline and the same start.
    `top` is another slot for the upper face. More bevel steps make a rounder edge."""
    m = Mesh()
    top = slot if top is None else top
    curve = [(bevel * (1 - cos(pi / 2 * i / steps)), bevel * sin(pi / 2 * i / steps)) for i in range(steps + 1)] if bevel else [(0, 0)]
    levels = [(bevel - b, a) for a, b in curve] if steps > 1 else ([(bevel, 0), (0, bevel)] if bevel else [(0, 0)])
    levels = levels + [(d, height - y) for d, y in reversed(levels)]
    if not bottom:
        levels = [(0, 0)] + levels[len(levels) // 2:]
    loops = [(offset(outline, -d) if d else outline, y) for d, y in levels]
    inner = [(offset(hole, d) if d else hole, y) for d, y in levels] if hole else None
    for (a, y0), (b, y1) in zip(loops, loops[1:]):
        _strip(m, a, b, y0, y1, slot, crease)
    if hole:
        for (a, y0), (b, y1) in zip(inner, inner[1:]):
            _strip(m, a, b, y0, y1, slot, crease, True)
    n = len(outline)
    for (loop, y), up in ((loops[-1], True), (loops[0], False)):
        if not up and not bottom:
            continue
        ids = [m.point((p[0], y, -p[1])) for p in loop]
        if hole:
            other = [m.point((p[0], y, -p[1])) for p in (inner[-1] if up else inner[0])[0]]
            for i in range(n):
                j = (i + 1) % n
                f = (ids[i], ids[j], other[j], other[i])
                m.face(f if up else f[::-1], top if up else slot)
        elif _convex(loop):
            m.face(ids if up else ids[::-1], top if up else slot)
        else:
            for a, b, c in triangles(loop):
                m.face((ids[a], ids[b], ids[c]) if up else (ids[c], ids[b], ids[a]), top if up else slot)
    return m


def gear_outline(teeth, module, flank=3):
    """Involute teeth, with one tooth centred on +X. Pitch radius is module * teeth / 2."""
    r = module * teeth / 2
    base, outer, root = r * cos(20 * pi / 180), r + module, r - 1.25 * module
    def half(rho):
        phi = acos(min(1, base / rho))
        return pi / (2 * teeth) + tan_(20 * pi / 180) - 20 * pi / 180 - (tan_(phi) - phi)
    low = max(base, root + module * .3)
    side = [(low + (outer - low) * i / flank) for i in range(flank + 1)]
    out = []
    for k in range(teeth):
        a = tau * k / teeth
        gap = pi / teeth
        out.append((root, a - gap * .82 if half(low) < gap * .8 else a - half(low) * 1.05))
        out += [(rho, a - half(rho)) for rho in side]
        out += [(rho, a + half(rho)) for rho in reversed(side)]
        out.append((root, a + gap * .82 if half(low) < gap * .8 else a + half(low) * 1.05))
    return [(rho * cos(a), rho * sin(a)) for rho, a in out]


def tan_(a):
    return sin(a) / cos(a)


def ring_like(outline, radius):
    """A circle whose points share the angles of an outline, for a hole in it."""
    return [(radius * p[0] / hypot(*p), radius * p[1] / hypot(*p)) for p in outline]


def wheel(teeth, module, thick, bore, spokes=5, rim=2.6, hub=None, bevel=None, curve=0.0, slot=0, hub_height=1.35, flank=3, bottom=True):
    """A spoked clock wheel. rim is counted in modules below the root. curve bends the spokes (degrees)."""
    r = module * teeth / 2
    outline = gear_outline(teeth, module, flank)
    inside = r - (1.25 + rim) * module
    hub = hub or bore * 2
    bevel = module * .12 if bevel is None else bevel
    m = plate(outline, thick, bevel, ring_like(outline, inside), slot, bottom=bottom)
    m.join(plate(circle(hub, 28), thick * hub_height, bevel, circle(bore, 28), slot, bottom=bottom), (0, -thick * (hub_height - 1) / 2, 0))
    for k in range(spokes):
        side = []
        for i in range(9):
            t = i / 8
            rho = lerp(hub * .9, inside * 1.01, t)
            w = (r * .055 + r * .06 * (2 * t - 1) ** 2 + (r * .09 * max(0, t - .8) / .2 if t > .8 else 0)) * (1 if spokes < 7 else .7)
            side.append((rho, w, curve * pi / 180 * sin(pi * t / 2)))
        def at(rho, w, a, s):
            a += tau * k / spokes
            return (rho * cos(a) - s * w * sin(a), rho * sin(a) + s * w * cos(a))
        shape = [at(*p, -1) for p in side] + [at(*p, 1) for p in reversed(side)]
        m.join(plate(shape, thick * .8, bevel, slot=slot, bottom=bottom), (0, thick * .1, 0))
    return m


def meshing(teeth, turned, other, direction):
    """How far to turn a wheel so that it meshes with another one. Angles in degrees; direction points from the first to it."""
    phase = ((direction - turned) * teeth / 360) % 1
    return direction + 180 - (.5 - phase) * 360 / other


def knurl(radius, height, ridges, depth, bevel, slot=0, per=6, sharp=1.0):
    """A grip with straight ridges and rounded ends, on Y = 0."""
    m, sides = Mesh(), ridges * per
    levels = [(0, bevel), (bevel * .3, bevel * .4), (bevel, 0), (height - bevel, 0), (height - bevel * .3, bevel * .4), (height, bevel)]
    rows = []
    for y, inset in levels:
        row = []
        for i in range(sides):
            wave = (.5 + .5 * cos(tau * i / per)) ** sharp
            r = radius - inset - depth * (1 - wave) * (1 if inset < bevel else .2)
            row.append((r * cos(tau * i / sides), y, r * sin(tau * i / sides)))
        rows.append(row)
    ids = m.grid(rows, True, slot, True, flip=True)
    m.face([m.point(m.points[i]) for i in ids[0]], slot)
    m.face([m.point(m.points[i]) for i in ids[-1]][::-1], slot)
    return m


def screw(radius, height, slot=0, turn=0.0, dark=None):
    """A slotted screw head on Y = 0."""
    m = plate(circle(radius, 32), height * .55, slot=slot if dark is None else dark, bottom=False)
    gap = radius * .11
    a0, a1 = -acos(gap / radius), acos(gap / radius)
    side = [(radius * cos(a0 + (a1 - a0) * i / 24), radius * sin(a0 + (a1 - a0) * i / 24)) for i in range(25)]
    half = plate(side, height, radius * .09, slot=slot, bottom=False)
    m.join(half).join(half, rot=(0, 180, 0))
    out = Mesh()
    return out.join(m, rot=(0, turn, 0))


def cap_screw(radius, height, slot=0, dark=1, turn=0.0):
    """A knurled cap screw with a hexagon socket. Slot `dark` is the bottom of the socket."""
    m, n = Mesh(), 48
    outer = circle(radius, n)
    hexagon = [(radius * .56 * cos(pi / 6) / cos((a + pi / 6) % (pi / 3) - pi / 6) * cos(a), radius * .56 * cos(pi / 6) / cos((a + pi / 6) % (pi / 3) - pi / 6) * sin(a))
               for a in (tau * i / n for i in range(n))]
    m.join(plate(outer, height, radius * .1, hexagon, slot, bottom=False))
    m.join(plate(circle(radius * .6, 16), height * .35, slot=dark, bottom=False))
    return Mesh().join(m, rot=(0, turn, 0))


# ---- Lettering -----------------------------------------------------------
def _arc(cx, cy, rx, ry, a0, a1, n=14):
    n = round(n * .62)
    return [(cx + rx * cos(pi / 180 * lerp(a0, a1, i / n)), cy + ry * sin(pi / 180 * lerp(a0, a1, i / n))) for i in range(n + 1)]


# Width, then strokes, on a capital height of 1.
STROKES = {
    "0": (.56, [_arc(.28, .5, .28, .5, 0, 360, 28)]), "1": (.3, [[(.02, .8), (.22, 1), (.22, 0)]]),
    "2": (.54, [_arc(.27, .72, .26, .28, 165, -25) + [(.0, 0), (.54, 0)]]),
    "3": (.54, [_arc(.26, .75, .23, .25, 150, -90), _arc(.26, .26, .27, .26, 90, -150)]),
    "4": (.6, [[(.44, 0), (.44, 1), (0, .3), (.6, .3)]]),
    "5": (.54, [[(.48, 1), (.08, 1), (.04, .56)] + _arc(.25, .32, .28, .32, 125, -150)]),
    "6": (.56, [_arc(.28, .3, .27, .3, 0, 360, 24), [(.44, 1), (.2, .72), (.03, .4), (.01, .3)]]),
    "7": (.52, [[(0, 1), (.52, 1), (.16, 0)]]),
    "8": (.54, [_arc(.27, .76, .22, .24, 0, 360, 20), _arc(.27, .27, .27, .27, 0, 360, 22)]),
    "9": (.56, [_arc(.28, .7, .27, .3, 0, 360, 24), [(.12, 0), (.36, .28), (.53, .6), (.55, .7)]]),
    "A": (.66, [[(0, 0), (.33, 1), (.66, 0)], [(.12, .34), (.54, .34)]]),
    "B": (.56, [[(0, 0), (0, 1), (.28, 1)] + _arc(.28, .76, .24, .24, 90, -90) + [(0, .52)], [(.28, .52)] + _arc(.28, .26, .28, .26, 90, -90) + [(0, 0)]]),
    "C": (.64, [_arc(.36, .5, .36, .5, 45, 315, 22)]),
    "D": (.62, [[(0, 0), (0, 1), (.2, 1)] + _arc(.2, .5, .42, .5, 90, -90) + [(0, 0)]]),
    "E": (.5, [[(.5, 1), (0, 1), (0, 0), (.5, 0)], [(0, .52), (.42, .52)]]), "F": (.48, [[(.48, 1), (0, 1), (0, 0)], [(0, .52), (.4, .52)]]),
    "G": (.68, [_arc(.36, .5, .36, .5, 45, 325, 22) + [(.67, .46), (.4, .46)]]),
    "H": (.6, [[(0, 0), (0, 1)], [(.6, 0), (.6, 1)], [(0, .52), (.6, .52)]]), "I": (.02, [[(0, 0), (0, 1)]]),
    "J": (.4, [[(.4, 1), (.4, .22)] + _arc(.2, .22, .2, .22, 0, -170)]), "K": (.58, [[(0, 0), (0, 1)], [(.54, 1), (0, .4)], [(.18, .6), (.58, 0)]]),
    "L": (.46, [[(0, 1), (0, 0), (.46, 0)]]), "M": (.74, [[(0, 0), (0, 1), (.37, .3), (.74, 1), (.74, 0)]]),
    "N": (.62, [[(0, 0), (0, 1), (.62, 0), (.62, 1)]]), "O": (.74, [_arc(.37, .5, .37, .5, 0, 360, 30)]),
    "P": (.54, [[(0, 0), (0, 1), (.28, 1)] + _arc(.28, .74, .26, .26, 90, -90) + [(0, .48)]]),
    "Q": (.74, [_arc(.37, .5, .37, .5, 0, 360, 30), [(.44, .26), (.72, -.04)]]),
    "R": (.56, [[(0, 0), (0, 1), (.28, 1)] + _arc(.28, .74, .26, .26, 90, -90) + [(0, .48)], [(.28, .48), (.56, 0)]]),
    "S": (.54, [_arc(.27, .75, .24, .25, 40, 270) + _arc(.27, .26, .27, .24, 90, -140)]),
    "T": (.6, [[(0, 1), (.6, 1)], [(.3, 1), (.3, 0)]]), "U": (.6, [[(0, 1), (0, .3)] + _arc(.3, .3, .3, .3, 180, 360) + [(.6, 1)]]),
    "V": (.64, [[(0, 1), (.32, 0), (.64, 1)]]), "W": (.9, [[(0, 1), (.22, 0), (.45, .8), (.68, 0), (.9, 1)]]),
    "X": (.6, [[(0, 0), (.6, 1)], [(.6, 0), (0, 1)]]), "Y": (.6, [[(0, 1), (.3, .5), (.6, 1)], [(.3, .5), (.3, 0)]]),
    "Z": (.56, [[(0, 1), (.56, 1), (0, 0), (.56, 0)]]), " ": (.3, []), ".": (.04, [[(0, 0), (.04, 0)]]), "-": (.32, [[(0, .45), (.32, .45)]]),
    "/": (.4, [[(0, -.05), (.4, 1.05)]]), ":": (.04, [[(0, .2), (.04, .2)], [(0, .7), (.04, .7)]]), "|": (.02, [[(0, -.1), (0, 1.1)]]),
    "*": (.8, [[(.4 + .4 * cos(a), .45 + .26 * sin(2 * a)) for a in (tau * i / 32 for i in range(33))]]),
    "+": (.5, [[(0, .45), (.5, .45)], [(.25, .2), (.25, .7)]]), "'": (.04, [[(.04, 1), (0, .75)]]),
}


def _ribbon(m, path, width, depth, slot):
    closed = hypot(path[0][0] - path[-1][0], path[0][1] - path[-1][1]) < 1e-9
    if closed:
        path = path[:-1]
    n, rows = len(path), []
    for i, p in enumerate(path):
        a = path[i - 1] if closed or i else None
        b = path[(i + 1) % n] if closed or i < n - 1 else None
        u = (p[0] - a[0], p[1] - a[1]) if a else (b[0] - p[0], b[1] - p[1])
        v = (b[0] - p[0], b[1] - p[1]) if b else u
        lu, lv = hypot(*u) or 1, hypot(*v) or 1
        n1, n2 = (-u[1] / lu, u[0] / lu), (-v[1] / lv, v[0] / lv)
        k = width / 2 / max(.35, 1 + n1[0] * n2[0] + n1[1] * n2[1])
        d = ((n1[0] + n2[0]) * k, (n1[1] + n2[1]) * k)
        ends = ((p[0] + d[0], p[1] + d[1]), (p[0] - d[0], p[1] - d[1]))
        rows.append([m.point((x, h, -y)) for h in (depth, 0) for x, y in ends])
    for i in range(n if closed else n - 1):
        a, b = rows[i], rows[(i + 1) % n]
        m.face((a[1], b[1], b[0], a[0]), slot)
        m.face((a[3], b[3], b[1], a[1]), slot)
        m.face((a[0], b[0], b[2], a[2]), slot)
    if not closed:
        a, b = rows[0], rows[-1]
        m.face((a[0], a[2], a[3], a[1]), slot)
        m.face((b[1], b[3], b[2], b[0]), slot)


def text_width(text, height, spacing=.24):
    return height * (sum(STROKES[c][0] + spacing for c in text) - spacing)


def lettering(text, height, weight=.12, depth=None, spacing=.24, align="center", slot=0):
    """Engraver's lettering that lies on Y = 0 and reads from above. weight is the stroke width / height."""
    m = Mesh()
    x = {"center": -text_width(text, height, spacing) / 2, "left": 0, "right": -text_width(text, height, spacing)}[align]
    for c in text:
        width, strokes = STROKES[c]
        for path in strokes:
            _ribbon(m, [(x + px * height, (py - .5) * height) for px, py in path], weight * height, depth or height * .04, slot)
        x += (width + spacing) * height
    return m


def round_text(text, radius, height, angle=0.0, inward=False, **options):
    """Lettering along a circle on Y = 0. angle is in degrees from the top, clockwise. inward turns the feet outward."""
    m, spacing = Mesh(), options.pop("spacing", .24)
    options.pop("align", None)
    x = -text_width(text, height, spacing) / 2
    for c in text:
        w = STROKES[c][0] * height
        a = angle * pi / 180 + (x + w / 2) / radius * (-1 if inward else 1)
        if c != " ":
            m.join(lettering(c, height, **options), (radius * sin(a), 0, -radius * cos(a)), (0, -a * 180 / pi + (180 if inward else 0), 0))
        x += w + spacing * height
    return m


def wrap(mesh, radius, angle=0.0):
    """Bend a flat part round a cylinder that stands on Y. Its middle faces +Z, or `angle` degrees further round."""
    def move(x, y, z):
        a = x / radius + angle * pi / 180
        return ((radius + y) * sin(a), -z, (radius + y) * cos(a))
    return mesh.bend(move)


# ---- Studio --------------------------------------------------------------
def backdrop(width, depth, height, radius, slot=0):
    """Floor that curves up into a wall behind. The floor is at Y = 0 and the wall at -depth / 2."""
    line = [(depth / 2, 0), (0, 0)]
    line += [(-depth / 2 + radius - radius * sin(pi / 2 * i / 24), radius - radius * cos(pi / 2 * i / 24)) for i in range(25)]
    line.append((-depth / 2, height))
    m = Mesh()
    m.grid([[(width * (i / 8 - .5), y, z) for i in range(9)] for z, y in line], slot=slot)
    return m


def light(s, name, position, target, size, color, intensity, shadows=True):
    s.tool("add_area_light", name=name, position=list(position), target=list(target), width=size[0], height=size[1],
           color=list(color), intensity=intensity, castsShadows=shadows)


def camera(s, name, position, target, focal, fstop=0.0, focus=None):
    s.tool("object_add_camera", name=name, position=list(position), target=list(target), focalLengthMM=focal, setActive=True)
    s.camera, s.fstop = name, 0.0 if os.environ.get("SHARP") else fstop
    s.focus = focus or length(sub(position, target))


def arm(points, widths, steps=8, ends=10):
    """An outline that follows a smooth line, with a round end at each side. widths has one half-width for each point."""
    line = spline([(*p, w) for p, w in zip(points, widths)], steps)
    left, right = [], []
    for i, (x, y, w) in enumerate(line):
        a, b = line[max(0, i - 1)], line[min(len(line) - 1, i + 1)]
        d = hypot(b[0] - a[0], b[1] - a[1])
        n = (-(b[1] - a[1]) / d, (b[0] - a[0]) / d)
        left.append((x + n[0] * w, y + n[1] * w))
        right.append((x - n[0] * w, y - n[1] * w))
    def cap(tip, before):
        a = atan2(tip[1] - before[1], tip[0] - before[0])
        return [(tip[0] + tip[2] * cos(a - pi / 2 + pi * i / ends), tip[1] + tip[2] * sin(a - pi / 2 + pi * i / ends)) for i in range(1, ends)]
    return right + cap(line[-1], line[-2]) + left[::-1] + cap(line[0], line[1])


def capsule(start, end, radius, sides=8, slot=0):
    """A short thread or stitch with round ends."""
    d = sub(end, start)
    path = [add(start, mul(d, t)) for t in (0, .12, .5, .88, 1)]
    return tube(path, [radius * k for k in (.4, .95, 1.05, .95, .4)], sides, slot)


def turned(*runs, steps=2):
    """A lathe profile made of smooth runs. Each run is a list of (radius, height); one run ends where the next starts."""
    out = []
    for run in runs:
        line = spline(run, steps) if len(run) > 2 else list(run)
        out += [(max(0.0, r), y) for r, y in line if not out or hypot(r - out[-1][0], y - out[-1][1]) > 1e-9]
    return out


def goblet(height, bowl, foot, fill=0.0, sides=96, wall=None):
    """A stemmed glass with a real wall. Slots: 0 glass, 1 wine."""
    w = wall or bowl * .03
    h, b, low = height, bowl, height * .45
    stem = bowl * .085
    outer = [(foot * .97, 0), (foot, h * .004), (foot * .97, h * .009), (foot * .5, h * .022), (stem * 1.5, h * .06), (stem, h * .13), (stem * .95, h * .28), (stem * 1.25, h * .4),
             (b * .3, low), (b * .72, low + h * .06), (b * .97, low + h * .16), (b, low + h * .25), (b * .93, low + h * .4), (b * .8, h * .995)]
    outer = spline(outer, 4)
    inside = spline([(b * .8 - w * .8, h * .996), (b * .93 - w, low + h * .4), (b - w, low + h * .25), (b * .97 - w, low + h * .16), (b * .72 - w, low + h * .065), (b * .3, low + h * .02), (0, low + h * .012)], 5)
    m = lathe([(0, 0)] + outer + [(b * .8 - w * .3, h)] + inside, sides, 0, crease=70)
    if fill:
        level = low + h * .55 * fill
        wall_line = [(r - w * .25, y + w * .3) for r, y in reversed(inside) if y < level]
        wall_line[0] = (0, wall_line[0][1])
        top = wall_line[-1][0]
        m.join(lathe(wall_line + [(top, level), (0, level)], sides, 1, crease=50))
    return m


def recolor(s, name, *materials):
    """Give a copy its own materials."""
    for slot, material in enumerate(materials):
        s.tool("material_assign", object=name, material=material, slot=slot)
    return name


def moulded(width, depth, profile, slot=0, crease=30):
    """A rectangular block with a moulded edge. profile lists (inset, height) from bottom to top."""
    m = Mesh()
    runs, run = [], [profile[0]]
    for i in range(1, len(profile)):
        run.append(profile[i])
        if i < len(profile) - 1:
            a = atan2(profile[i][1] - profile[i-1][1], profile[i-1][0] - profile[i][0])
            b = atan2(profile[i+1][1] - profile[i][1], profile[i][0] - profile[i+1][0])
            if abs((b - a + pi) % tau - pi) > crease * pi / 180:
                runs.append(run)
                run = [profile[i]]
    runs.append(run)
    def corners(inset): return [(sx * (width / 2 - inset), sz * (depth / 2 - inset)) for sx, sz in ((-1, 1), (1, 1), (1, -1), (-1, -1))]
    for run in runs:
        for k in range(4):
            rows = []
            for inset, y in run:
                c = corners(inset)
                rows.append([(x, y, z) for x, z in (c[k], c[(k + 1) % 4])])
            m.grid(rows, slot=slot)
    for (inset, y), up in ((profile[0], False), (profile[-1], True)):
        ids = [m.point((x, y, z)) for x, z in corners(inset)]
        m.face(ids if up else ids[::-1], slot)
    return m


def turns(*rotations):
    """One Euler rotation that equals several, applied in the order given."""
    def go(p):
        for r in rotations:
            p = rotate(p, r)
        return p
    ax, ay, az = go((1, 0, 0)), go((0, 1, 0)), go((0, 0, 1))
    return (atan2(ay[2], az[2]) * 180 / pi, atan2(-ax[2], hypot(ax[0], ax[1])) * 180 / pi, atan2(ax[1], ax[0]) * 180 / pi)
