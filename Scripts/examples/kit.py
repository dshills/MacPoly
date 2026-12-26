"""Detailed geometry for the examples. Every shape is a Mesh, in metres, Y up, base at Y = 0 unless noted.

Slots: a Mesh stores a material slot for each face. Scene.mesh() takes one material name for each slot.
Smooth faces share normals only where they share points, so separate pieces keep crisp edges between them.
"""
from __future__ import annotations
from math import acos, atan2, ceil, cos, cosh, exp, floor, hypot, pi, sin, sqrt, tau
import random


# ---- Vectors and noise ---------------------------------------------------
def add(a, b): return (a[0] + b[0], a[1] + b[1], a[2] + b[2])
def sub(a, b): return (a[0] - b[0], a[1] - b[1], a[2] - b[2])
def mul(a, s): return (a[0] * s, a[1] * s, a[2] * s)
def dot(a, b): return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
def cross(a, b): return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])
def length(a): return sqrt(dot(a, a))
def lerp(a, b, t): return a + (b - a) * t
def mix(a, b, t): return tuple(x + (y - x) * t for x, y in zip(a, b))
def clamp(x, lo=0.0, hi=1.0): return max(lo, min(hi, x))
def smoothstep(lo, hi, x): t = clamp((x - lo) / (hi - lo)); return t * t * (3 - 2 * t)


def unit(a):
    n = length(a)
    return mul(a, 1 / n) if n > 1e-12 else (0.0, 1.0, 0.0)


def frame(direction):
    """Two unit vectors perpendicular to a direction and to each other."""
    d = unit(direction)
    u = unit(cross((0, 1, 0) if abs(d[1]) < 0.95 else (1, 0, 0), d))
    return u, cross(d, u)


def rotate(p, degrees):
    """Euler XYZ in degrees: about X first, then Y, then Z."""
    x, y, z = p
    a, b, c = (d * pi / 180 for d in degrees)
    y, z = y * cos(a) - z * sin(a), y * sin(a) + z * cos(a)
    x, z = x * cos(b) + z * sin(b), -x * sin(b) + z * cos(b)
    return (x * cos(c) - y * sin(c), x * sin(c) + y * cos(c), z)


def _hash(x, y, z, seed):
    h = (x * 374761393 + y * 668265263 + z * 2147483647 + seed * 1274126177) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((h ^ (h >> 16)) & 0xFFFF) / 32767.5 - 1


def noise(x, y, z=0.0, seed=0):
    """Smooth value noise, -1 to 1."""
    xi, yi, zi = floor(x), floor(y), floor(z)
    fx, fy, fz = x - xi, y - yi, z - zi
    fx, fy, fz = (f * f * f * (f * (f * 6 - 15) + 10) for f in (fx, fy, fz))
    def edge(j, k): return lerp(_hash(xi, yi + j, zi + k, seed), _hash(xi + 1, yi + j, zi + k, seed), fx)
    return lerp(lerp(edge(0, 0), edge(1, 0), fy), lerp(edge(0, 1), edge(1, 1), fy), fz)


def fbm(x, y, z=0.0, octaves=5, seed=0, gain=0.5):
    total, size, norm = 0.0, 1.0, 0.0
    for i in range(octaves):
        total += noise(x, y, z, seed + i) * size
        norm += size
        x, y, z, size = x * 2.03 + 17.1, y * 2.03 + 9.2, z * 2.03 + 5.7, size * gain
    return total / norm


def ridged(x, y, z=0.0, octaves=6, seed=0, gain=0.5):
    """Sharp mountain crests, 0 to 1."""
    total, size, norm, weight = 0.0, 1.0, 0.0, 1.0
    for i in range(octaves):
        r = (1 - abs(noise(x, y, z, seed + i))) ** 2 * weight
        weight = clamp(r * 1.8)
        total += r * size
        norm += size
        x, y, z, size = x * 2.07 + 13.7, y * 2.07 + 3.1, z * 2.07 + 8.3, size * gain
    return total / norm


# ---- Mesh ----------------------------------------------------------------
class Mesh:
    def __init__(self):
        self.points, self.faces, self.slots, self.smooth = [], [], [], []

    def point(self, p):
        self.points.append((float(p[0]), float(p[1]), float(p[2])))
        return len(self.points) - 1

    def face(self, corners, slot=0, smooth=False):
        """Corners run counterclockwise seen from outside."""
        self.faces.append(tuple(corners))
        self.slots.append(slot)
        self.smooth.append(smooth)

    def join(self, other, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0, slot=None):
        """Copy another mesh in. `slot` puts all of it in one material slot."""
        s = (scale,) * 3 if isinstance(scale, (int, float)) else scale
        base, turn = len(self.points), any(rot)
        for p in other.points:
            p = (p[0] * s[0], p[1] * s[1], p[2] * s[2])
            self.points.append(add(rotate(p, rot) if turn else p, at))
        flip = s[0] * s[1] * s[2] < 0
        for f, k, m in zip(other.faces, other.slots, other.smooth):
            f = tuple(base + i for i in f)
            self.face(f[::-1] if flip else f, k if slot is None else slot, m)
        return self

    def bend(self, function):
        """Move every point with function(x, y, z) -> (x, y, z)."""
        self.points = [tuple(map(float, function(*p))) for p in self.points]
        return self

    def turned(self):
        """Turn every face to its other side, for shapes whose faces came out facing inward."""
        self.faces = [tuple(f[::-1]) for f in self.faces]
        return self

    def set(self, slot=None, smooth=None):
        if slot is not None: self.slots = [slot] * len(self.faces)
        if smooth is not None: self.smooth = [smooth] * len(self.faces)
        return self

    def normal(self, f):
        n = (0.0, 0.0, 0.0)
        o = self.points[f[0]]
        for a, b in zip(f[1:], f[2:]):
            n = add(n, cross(sub(self.points[a], o), sub(self.points[b], o)))
        return unit(n)

    def clean(self, tolerance=1e-6):
        """Merge the ends of zero-length edges, drop empty faces and unused points,
        and split strongly bent quads."""
        root = list(range(len(self.points)))
        def find(i):
            while root[i] != i:
                root[i] = root[root[i]]
                i = root[i]
            return i
        for f in self.faces:
            for a, b in zip(f, f[1:] + f[:1]):
                if a != b and length(sub(self.points[a], self.points[b])) < tolerance:
                    root[find(a)] = find(b)
        kept, seen = [], set()
        for f, slot, smooth in zip(self.faces, self.slots, self.smooth):
            f = [find(i) for i in f]
            f = tuple(i for i, before in zip(f, f[-1:] + f[:-1]) if i != before)
            if len(f) < 3 or len(set(f)) < len(f): continue
            key = tuple(sorted(f))
            if key in seen: continue
            o, area = self.points[f[0]], (0.0, 0.0, 0.0)
            for a, b in zip(f[1:], f[2:]):
                area = add(area, cross(sub(self.points[a], o), sub(self.points[b], o)))
            if length(area) < 1e-11: continue
            seen.add(key)
            if len(f) == 4 and dot(self.normal(f[:3]), self.normal((f[0],) + f[2:])) < 0.8:
                p = [self.points[i] for i in f]
                halves = (f[:3], (f[0],) + f[2:]) if length(sub(p[0], p[2])) <= length(sub(p[1], p[3])) else (f[1:], (f[3],) + f[:2])
                kept += [(h, slot, smooth) for h in halves
                         if length(cross(sub(self.points[h[1]], self.points[h[0]]), sub(self.points[h[2]], self.points[h[0]]))) > 1e-11]
                continue
            kept.append((f, slot, smooth))
        order = {}
        points = []
        for f, _, _ in kept:
            for i in f:
                if i not in order:
                    order[i] = len(points)
                    points.append(self.points[i])
        self.points = points
        self.faces = [tuple(order[i] for i in f) for f, _, _ in kept]
        self.slots, self.smooth = [k[1] for k in kept], [k[2] for k in kept]
        return self

    def corner_uvs(self):
        for f in self.faces:
            n = self.normal(f)
            i, j = {0: (2, 1), 1: (0, 2), 2: (0, 1)}[max(range(3), key=lambda k: abs(n[k]))]
            for c in f:
                yield self.points[c][i]
                yield self.points[c][j]

    def grid(self, rows, closed_u=False, slot=0, smooth=True, flip=False):
        """Quads between equal rows of points. Rows run along v and points along u.
        Outside is the side where u x v points."""
        ids = [[self.point(p) for p in row] for row in rows]
        n = len(rows[0])
        for a, b in zip(ids, ids[1:]):
            for i in range(n if closed_u else n - 1):
                j = (i + 1) % n
                q = (a[i], a[j], b[j], b[i])
                self.face(q[::-1] if flip else q, slot, smooth)
        return ids


# ---- Solids --------------------------------------------------------------
def box(w, h, d, bevel=0.0, steps=2, slot=0):
    """A box on Y = 0, centred in X and Z. With a bevel, its edges are round and catch light."""
    m = Mesh()
    b = min(bevel, w / 2.001, h / 2.001, d / 2.001)
    if b <= 0:
        c = [m.point((x, y, z)) for y in (0, h) for x, z in ((-w/2, -d/2), (w/2, -d/2), (w/2, d/2), (-w/2, d/2))]
        for f in ((0, 1, 2, 3), (7, 6, 5, 4), (1, 0, 4, 5), (2, 1, 5, 6), (3, 2, 6, 7), (0, 3, 7, 4)):
            m.face([c[i] for i in f], slot)
        return m
    ring = []
    for k, (sx, sz) in enumerate(((1, 1), (-1, 1), (-1, -1), (1, -1))):
        for i in range(steps + 1):
            a = pi / 2 * (k + i / steps)
            ring.append((sx * (w / 2 - b), sz * (d / 2 - b), cos(a), sin(a)))
    levels = [(b - b * cos(pi / 2 * i / steps), b * sin(pi / 2 * i / steps)) for i in range(steps + 1)]
    levels += [(h - y, r) for y, r in reversed(levels)]
    rows = [[(x + r * ca, y, z + r * sa) for x, z, ca, sa in ring] for y, r in levels]
    ids = m.grid(rows, True, slot, True, flip=True)
    m.face(ids[0], slot, True)
    m.face(ids[-1][::-1], slot, True)
    return m


def lathe(profile, sides=64, slot=0, smooth=True, sweep=360.0, crease=35.0):
    """Turn (radius, height) points about Y, listed from bottom to top on the outside.
    Corners sharper than `crease` degrees stay crisp."""
    m = Mesh()
    closed = sweep >= 359.99
    n = sides if closed else sides + 1
    angles = [-(sweep * pi / 180) * i / sides for i in range(n)]
    runs, run = [], [profile[0]]
    for i in range(1, len(profile)):
        run.append(profile[i])
        if i < len(profile) - 1:
            a = atan2(profile[i][1] - profile[i-1][1], profile[i][0] - profile[i-1][0])
            b = atan2(profile[i+1][1] - profile[i][1], profile[i+1][0] - profile[i][0])
            if abs((b - a + pi) % tau - pi) > crease * pi / 180:
                runs.append(run)
                run = [profile[i]]
    runs.append(run)
    for run in runs:
        ids = []
        for r, y in run:
            if r < 1e-7:
                ids.append([m.point((0, y, 0))] * n)
            else:
                ids.append([m.point((r * cos(a), y, r * sin(a))) for a in angles])
        for a, b in zip(ids, ids[1:]):
            for i in range(sides):
                j = (i + 1) % n
                q = []
                for c in (a[i], a[j], b[j], b[i]):
                    if c not in q: q.append(c)
                if len(q) > 2: m.face(q, slot, smooth)
    return m


def cylinder(radius, height, sides=48, top=None, bevel=0.0, slot=0):
    """A capped cylinder or cone on Y = 0."""
    t = radius if top is None else top
    b = min(bevel, height / 2.1, radius / 1.01, (t or radius) / 1.01)
    if b > 0:
        curve = [(1 - cos(pi / 2 * i / 3), sin(pi / 2 * i / 3)) for i in range(4)]
        low = [(radius - b + b * s, b * c) for c, s in curve]
        high = [(t - b + b * s, height - b * c) for c, s in reversed(curve)] if t > 0 else [(0, height)]
        return lathe([(0, 0), *low, *high, (0, height)] if t > 0 else [(0, 0), *low, *high], sides, slot, crease=60)
    return lathe([(0, 0), (radius, 0), (t, height), (0, height)] if t > 0 else [(0, 0), (radius, 0), (0, height)], sides, slot)


def sphere(radius, sides=48, rings=24, slot=0):
    """Centred on the origin."""
    return lathe([(radius * sin(pi * i / rings), -radius * cos(pi * i / rings)) for i in range(rings + 1)], sides, slot, crease=180)


def torus(major, minor, sides=96, tube_sides=20, slot=0):
    """Flat ring centred on the origin."""
    m = Mesh()
    rows = [[((major + minor * cos(tau * j / tube_sides)) * cos(tau * i / sides), minor * sin(tau * j / tube_sides),
              (major + minor * cos(tau * j / tube_sides)) * sin(tau * i / sides)) for i in range(sides)] for j in range(tube_sides)]
    rows.append(rows[0])
    ids = [[m.point(p) for p in row] for row in rows[:-1]]
    for j in range(tube_sides):
        a, b = ids[j], ids[(j + 1) % tube_sides]
        for i in range(sides):
            k = (i + 1) % sides
            m.face((a[i], b[i], b[k], a[k]), slot, True)
    return m


def tube(path, radius, sides=12, slot=0, closed=False, caps=True):
    """A round tube along points. `radius` is a number, or one for each point."""
    m = Mesh()
    n = len(path)
    radii = [radius] * n if isinstance(radius, (int, float)) else list(radius)
    rings, u = [], None
    for i, p in enumerate(path):
        before = path[(i - 1) % n] if closed or i else p
        after = path[(i + 1) % n] if closed or i < n - 1 else p
        d = unit(sub(after, before))
        if u is None:
            u = frame(d)[0]
        else:
            u = unit(sub(u, mul(d, dot(u, d))))
        v = cross(d, u)
        rings.append([m.point(add(p, add(mul(u, radii[i] * cos(tau * k / sides)), mul(v, radii[i] * sin(tau * k / sides)))))
                      for k in range(sides)])
    for i in range(n if closed else n - 1):
        a, b = rings[i], rings[(i + 1) % n]
        for k in range(sides):
            j = (k + 1) % sides
            m.face((a[k], a[j], b[j], b[k]), slot, True)
    if caps and not closed:
        m.face(rings[0][::-1], slot)
        m.face(rings[-1], slot)
    return m


def prism(outline, height, slot=0, smooth=False, hole=None):
    """Raise a counterclockwise (x, y) outline along Z, centred on Z = 0. The outline may be concave.
    `hole` is a second outline with the same number of points and the same start."""
    m = Mesh()
    n, z = len(outline), height / 2
    def side(points, inward):
        a = [m.point((x, y, -z)) for x, y in points]
        b = [m.point((x, y, z)) for x, y in points]
        for i in range(n):
            j = (i + 1) % n
            f = (a[i], a[j], b[j], b[i])
            m.face(f[::-1] if inward else f, slot, smooth)
    side(outline, False)
    front = [m.point((x, y, z)) for x, y in outline]
    back = [m.point((x, y, -z)) for x, y in outline]
    if hole:
        side(hole, True)
        front2 = [m.point((x, y, z)) for x, y in hole]
        back2 = [m.point((x, y, -z)) for x, y in hole]
        for i in range(n):
            j = (i + 1) % n
            m.face((front[i], front[j], front2[j], front2[i]), slot)
            m.face((back[j], back[i], back2[i], back2[j]), slot)
    else:
        for a, b, c in triangles(outline):
            m.face((front[a], front[b], front[c]), slot)
            m.face((back[c], back[b], back[a]), slot)
    return m


def triangles(outline):
    """Ear clipping for a counterclockwise outline."""
    left, out = list(range(len(outline))), []
    def turn(a, b, c): return (b[0]-a[0]) * (c[1]-a[1]) - (b[1]-a[1]) * (c[0]-a[0])
    while len(left) > 3:
        for i in range(len(left)):
            ia, ib, ic = left[i - 1], left[i], left[(i + 1) % len(left)]
            a, b, c = outline[ia], outline[ib], outline[ic]
            if turn(a, b, c) <= 1e-14: continue
            if any(turn(a, b, p) >= 0 and turn(b, c, p) >= 0 and turn(c, a, p) >= 0
                   for k in left if k not in (ia, ib, ic) for p in (outline[k],)): continue
            out.append((ia, ib, ic))
            left.pop(i)
            break
        else:
            left.pop()
    out.append(tuple(left))
    return out


def arch(width, height, thickness, depth, sides=32, pointed=0.0, slot=0):
    """An arch standing on Y = 0: straight legs, then a round head, or a gothic one with pointed about 0.5."""
    def outline(r, top):
        leg = max(0.0, height - top)
        side = [(r, 0.0)]
        for i in range(sides + 1):
            a = pi / 2 * i / sides
            side.append((r * cos(a) ** (1 - pointed * 0.35), leg + top * sin(a) ** (1 + pointed * 0.2)))
        return side + [(-x, y) for x, y in reversed(side[:-1])]
    rise = width / 2 * (1 + pointed)
    inner, outer = outline(width / 2, rise), outline(width / 2 + thickness, rise)
    outer = [(x, y + (thickness if i not in (0, len(outer) - 1) else 0)) for i, (x, y) in enumerate(outer)]
    m, z = Mesh(), depth / 2
    n = len(inner)
    def strip(a, b, za, zb, smooth):
        ids = [(m.point((*p, za)), m.point((*q, zb))) for p, q in zip(a, b)]
        for i in range(n - 1):
            m.face((ids[i][0], ids[i+1][0], ids[i+1][1], ids[i][1]), slot, smooth)
    strip(inner, outer, z, z, False)
    strip(outer, inner, -z, -z, False)
    strip(outer, outer, z, -z, True)
    strip(inner, inner, -z, z, True)
    m.faces = [f[::-1] for f in m.faces]
    return m


# ---- Ground, rock and water ----------------------------------------------
def heightfield(width, depth, function, nx=160, nz=160, slot=None, base=None, smooth=True):
    """Ground from function(x, z) -> y. slot(x, y, z, steepness 0 to 1) picks a material.
    `base` closes the sides down to that height."""
    m = Mesh()
    rows = [[(width * (i / nx - 0.5), 0, depth * (j / nz - 0.5)) for i in range(nx + 1)] for j in range(nz + 1)]
    rows = [[(x, function(x, z), z) for x, _, z in row] for row in rows]
    ids = m.grid(rows, slot=0, smooth=smooth, flip=True)
    if slot:
        for k, f in enumerate(m.faces):
            c = mul(add(add(m.points[f[0]], m.points[f[1]]), add(m.points[f[2]], m.points[f[3]])), 0.25)
            m.slots[k] = slot(c[0], c[1], c[2], 1 - abs(m.normal(f)[1]))
    if base is not None:
        edge = ids[0] + [r[-1] for r in ids[1:]] + ids[-1][-2::-1] + [r[0] for r in ids[-2:0:-1]]
        top = [m.point(m.points[i]) for i in edge]
        low = [m.point((m.points[i][0], base, m.points[i][2])) for i in edge]
        for i in range(len(edge)):
            j = (i + 1) % len(edge)
            m.face((top[i], top[j], low[j], low[i]), 0)
    return m


def rock(radius=1.0, seed=1, detail=40, rough=0.35, squash=0.7, slot=0):
    """A weathered boulder with flat broken sides, centred on the origin."""
    rng = random.Random(seed)
    cuts = [(unit((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1))), rng.uniform(0.62, 0.9)) for _ in range(14)]
    m = sphere(1.0, detail * 2, detail, slot)
    def shape(x, y, z):
        n = unit((x, y, z))
        r = 1.0
        for direction, distance in cuts:
            facing = dot(n, direction)
            if facing > 0.05: r = min(r, distance / facing)
        r *= 1 + rough * 0.45 * fbm(n[0] * 2 + seed, n[1] * 2, n[2] * 2, 5, seed)
        return (n[0] * r * radius, n[1] * r * radius * squash, n[2] * r * radius)
    return m.bend(shape)


def mountain(width, depth, height, seed=1, n=110, sharp=1.0, snow=0.62, base=None):
    """Eroded peaks that fall to zero at the edges. Slots: 0 low ground, 1 rock, 2 snow."""
    f = 3.2 / max(width, depth)
    def y(x, z):
        edge = smoothstep(1.0, 0.25, hypot(2 * x / width, 2 * z / depth))
        warp = fbm(x * f * 1.3, z * f * 1.3, seed, 3, seed + 50) * 0.35
        r = ridged(x * f + warp + seed, z * f - warp, seed, 7, seed)
        return height * edge * (0.12 + 0.88 * r ** (0.9 + 0.5 * sharp)) + height * 0.09 * edge * fbm(x * f * 7, z * f * 7, 0, 5, seed, .6)
    def slot(x, h, z, steep):
        line = h / height + 0.08 * noise(x * f * 7, z * f * 7, 0, seed)
        if line > snow and steep < 0.55: return 2
        return 0 if line < 0.2 and steep < 0.4 else 1
    return heightfield(width, depth, y, n, n, slot, base)


def water(width, depth, wave=0.02, length_scale=1.2, n=200, seed=1, slot=0):
    """Rippled water. Give it a glassy material: dark blue, roughness 0.03."""
    f = 1 / length_scale
    return heightfield(width, depth, lambda x, z: wave * (fbm(x * f, z * f * 1.8, 0, 4, seed) + 0.35 * sin((z + 0.3 * x) * f * 4 + 2 * noise(x * f, z * f, 0, seed))), n, n).set(slot)


# ---- Plants --------------------------------------------------------------
def _leaf(m, p, out, size, rng, slot, long=1.0):
    """One pointed leaf, folded a little along its middle."""
    d = unit(add(out, (rng.uniform(-.8, .8), rng.uniform(-.7, .5), rng.uniform(-.8, .8))))
    u, v = frame(d)
    a = rng.uniform(0, tau)
    side = add(mul(u, cos(a)), mul(v, sin(a)))
    up = cross(d, side)
    s, w = size * rng.uniform(0.7, 1.25), 0.36 / long
    ids = [m.point(q) for q in (p, add(add(p, mul(d, s * .45)), add(mul(side, s * w), mul(up, s * .1))), add(p, mul(d, s)),
                                add(add(p, mul(d, s * .45)), add(mul(side, -s * w), mul(up, s * .1))))]
    m.face(ids, slot, True)


def tree(height=5.0, seed=1, leaves=6500, leaf=0.13, spread=0.42, crown=0.62, trunk=None, droop=0.0, flat=1.0, tones=2, lean=0.0):
    """A broadleaf tree with real leaves. Slots: 0 bark, then `tones` leaf slots (use a lighter and a darker colour).
    Leaves are single faces, so give their materials doubleSided=True.
    spread is crown radius / height, crown is where branches start to fill, flat below 1 flattens the crown (acacia, pine).
    Maple: leaf 0.14, spread 0.5. Cherry blossom: leaf 0.10, leaves 9000, droop 0.2, pink tones."""
    rng = random.Random(seed)
    m = Mesh()
    r0 = trunk or height * 0.032
    middle, tips = height * (1 - spread * flat), []
    radius = height * spread
    def inside(p):
        return hypot((p[0] - lean * height * .5) / radius, (p[1] - middle) / (radius * flat), p[2] / radius)
    def grow(start, direction, size, r, level):
        steps = 7 if level == 0 else 5
        path, radii, p, d = [start], [r], start, direction
        for i in range(steps):
            wander = 0.10 + 0.10 * level
            d = unit(add(d, (rng.uniform(-wander, wander) + (lean * .12 if level == 0 else 0), 0.05 - droop * 0.12 * level, rng.uniform(-wander, wander))))
            p = add(p, mul(d, size / steps))
            path.append(p)
            radii.append(r * (1 - (0.42 if level < 3 else 0.7) * (i + 1) / steps))
        if level == 0: radii[0] *= 1.5; radii[1] *= 1.08
        m.join(tube(path, radii, (14, 9, 6, 4)[level], 0, caps=False))
        if level == 3:
            tips.extend(path[1:])
            return
        for k in range((6, 5, 5)[level]):
            t = (0.5 + 0.5 * k / 5) if level == 0 else 0.3 + 0.7 * (k + rng.random() * .5) / 5
            at = path[min(steps, max(1, round(t * steps)))]
            a = k * 2.4 + rng.uniform(-.4, .4)
            u, v = frame(d)
            out = add(mul(u, cos(a)), mul(v, sin(a)))
            tilt = 1.05 if level == 0 else 0.85
            child = unit(add(mul(d, cos(tilt)), mul(out, sin(tilt))))
            grow(at, child, radius * (0.82, 0.48, 0.27)[level] * rng.uniform(.8, 1.15), radii[-1] * (0.72, 0.62, 0.6)[level], level + 1)
        if level: tips.append(path[-1])
    grow((0, 0, 0), (0, 1, 0), height * crown * (1 - spread * flat) / max(.25, crown) + height * .08, r0, 0)
    for _ in range(leaves):
        p = rng.choice(tips)
        p = add(p, mul((rng.gauss(0, 1), rng.gauss(0, .8), rng.gauss(0, 1)), height * 0.045))
        shade = 1 + (rng.random() * tones * 0.65 + (0.35 * tones if p[1] < middle else 0)) if tones > 1 else 1
        _leaf(m, p, unit(add(sub(p, (0, middle, 0)), (0, -droop * height * .3, 0))), leaf, rng, min(tones, int(shade)))
    return m


def pine(height=7.0, seed=1, tiers=24, spread=0.22, needles=5, snow=False):
    """A conifer with drooping branches and needle fans. Slots: 0 bark, 1 needles, 2 snow when asked for."""
    rng = random.Random(seed)
    m = Mesh()
    m.join(cylinder(height * .022, height * .98, 10, height * .003))
    for t in range(tiers):
        f = t / (tiers - 1)
        y = height * (0.12 + 0.85 * f)
        reach = height * spread * (1 - f) ** 0.85 + height * .015
        count = max(5, round(13 - 7 * f))
        for b in range(count):
            a = tau * (b + rng.random() * .6) / count + t * 1.3
            r = reach * rng.uniform(.82, 1.1)
            out, side = (cos(a), 0, sin(a)), (-sin(a), 0, cos(a))
            def at(s): return add((0, y + r * (0.10 * s - 0.55 * s * s), 0), mul(out, r * s))
            n = max(4, round(needles * (0.6 + (1 - f)) * 1.6))
            for i in range(n):
                s = 0.12 + 0.88 * i / n
                p, w = at(s), r * 0.34 * (1 - s * .75) + height * .004
                for sign in (-1, 1):
                    tip = add(add(p, mul(side, sign * w)), add(mul(out, w * .75), (0, -w * rng.uniform(.18, .42), 0)))
                    c = add(p, mul(out, r / n * 1.7))
                    q = [m.point(x) for x in (p, tip, c)]
                    m.face(q if sign < 0 else q[::-1], 1, False)
                    if snow and rng.random() < .6:
                        lift = (0, height * .004, 0)
                        q = [m.point(add(x, lift)) for x in (p, mix(p, tip, .8), mix(p, c, .95))]
                        m.face(q if sign < 0 else q[::-1], 2, False)
    return m


def palm(height=6.0, seed=1, fronds=16, frond=2.6, lean=0.12):
    """Slots: 0 trunk, 1 leaves."""
    rng = random.Random(seed)
    m, steps = Mesh(), 36
    path = [(lean * height * (i / steps) ** 2, height * i / steps, 0) for i in range(steps + 1)]
    m.join(tube(path, [height * .03 * (1 - .45 * i / steps) * (1.13 if i % 2 else .95) for i in range(steps + 1)], 14))
    top = path[-1]
    for k in range(fronds):
        a, rise = k * 2.4, rng.uniform(-.1, .85)
        out, side = (cos(a), 0, sin(a)), (-sin(a), 0, cos(a))
        spine = [add(top, add(mul(out, frond * s), (0, frond * (rise * s - (.45 + .6 * rise) * s * s), 0))) for s in (i / 22 for i in range(23))]
        m.join(tube(spine, [.022 * (1 - .8 * i / 22) for i in range(23)], 4), slot=1)
        for i in range(2, 22):
            s = i / 22
            w = frond * .27 * sin(pi * min(1, s * .85 + .12)) ** .7
            for sign in (-1, 1):
                p = spine[i]
                tip = add(add(p, mul(side, sign * w)), add(mul(out, w * .55), (0, -w * rng.uniform(.3, .55), 0)))
                q = [m.point(x) for x in (p, add(mix(p, tip, .45), (0, w * .06, 0)), tip, add(mix(p, tip, .45), mul(out, frond * .028)))]
                m.face(q, 1, True)
    return m


def bush(radius=0.6, seed=1, leaves=1500, leaf=0.09, squash=0.8, tones=2):
    """Slots: 0 twigs, then `tones` leaf slots."""
    rng = random.Random(seed)
    m = Mesh()
    for k in range(9):
        a = k * 2.4
        m.join(tube([(0, 0, 0), (cos(a) * radius * .4, radius * .55, sin(a) * radius * .4), (cos(a) * radius * .75, radius * squash, sin(a) * radius * .75)], [.02 * radius / .6, .013 * radius / .6, .004], 5, caps=False))
    for _ in range(leaves):
        n = unit((rng.gauss(0, 1), abs(rng.gauss(0, 1)) * .9, rng.gauss(0, 1)))
        r = radius * (0.72 + 0.28 * rng.random()) * (1 + .22 * noise(n[0] * 2.5, n[1] * 2.5, n[2] * 2.5, seed))
        _leaf(m, (n[0] * r, n[1] * r * 2 * squash * .62, n[2] * r), n, leaf, rng, 1 + (rng.randrange(tones) if tones > 1 else 0))
    return m


def grass(width, depth, blades=4000, height=0.12, seed=1, where=None, ground=None, tones=2):
    """Curved blades. where(x, z) says if a blade may grow and ground(x, z) gives its height. One slot for each tone."""
    rng = random.Random(seed)
    m = Mesh()
    for _ in range(blades):
        x, z = rng.uniform(-width / 2, width / 2), rng.uniform(-depth / 2, depth / 2)
        if where and not where(x, z): continue
        y = ground(x, z) if ground else 0.0
        h, a = height * rng.uniform(.55, 1.35), rng.uniform(0, tau)
        w, lean = h * .055, h * rng.uniform(.1, .5)
        c, s = cos(a), sin(a)
        q = [m.point(p) for p in ((x - c * w, y, z - s * w), (x + c * w, y, z + s * w),
             (x + c * w * .7 - s * lean * .35, y + h * .6, z + s * w * .7 + c * lean * .35), (x - s * lean, y + h, z + c * lean),
             (x - c * w * .7 - s * lean * .35, y + h * .6, z - s * w * .7 + c * lean * .35))]
        m.face(q, rng.randrange(tones), True)
    return m


# ---- Building parts ------------------------------------------------------
def stone_wall(width, height, depth, course=0.3, block=0.6, gap=0.012, bevel=0.02, seed=1, opening=None, tones=2):
    """A wall of separate cut stones, centred in X and Z. opening(x0, x1, y0, y1) is True where stones are left out.
    Slots: `tones` stone colours, then mortar."""
    rng = random.Random(seed)
    m = Mesh()
    rows = max(1, round(height / course))
    ch = height / rows
    for r in range(rows):
        x = -width / 2
        first = True
        while x < width / 2 - 1e-6:
            w = block * rng.uniform(.75, 1.3) * (.5 if first and r % 2 else 1)
            first = False
            x1 = x + w
            if width / 2 - x1 < block * .4: x1 = width / 2
            if not (opening and opening(x, x1, r * ch, (r + 1) * ch)):
                m.join(box(x1 - x - gap, ch - gap, depth + rng.uniform(-.25, .25) * bevel * 2, bevel, 1),
                       ((x + x1) / 2, r * ch + gap / 2, 0), slot=rng.randrange(tones))
                m.join(box(x1 - x, ch, depth - bevel * 3), ((x + x1) / 2, r * ch, 0), slot=tones)
            x = x1
    return m


def paving(width, depth, stone=0.6, gap=0.02, thick=0.08, seed=1, bevel=0.012, tones=3, keep=None):
    """Loose rectangular paving with its top near Y = 0. Slots: `tones` stone colours."""
    rng = random.Random(seed)
    m = Mesh()
    rows = max(1, round(depth / stone))
    d = depth / rows
    for r in range(rows):
        x = -width / 2 - rng.random() * stone * .5
        z = -depth / 2 + (r + .5) * d
        while x < width / 2:
            w = stone * rng.uniform(.7, 1.5)
            a, b = max(x, -width / 2), min(x + w, width / 2)
            if b - a > stone * .15 and (not keep or keep((a + b) / 2, z)):
                m.join(box(b - a - gap, thick, d - gap, bevel, 1), ((a + b) / 2, -thick + rng.uniform(-.004, .004), z),
                       (rng.uniform(-.25, .25), 0, rng.uniform(-.25, .25)), slot=rng.randrange(tones))
            x += w
    return m


def planks(length_x, width_z, count, thick=0.04, gap=0.008, seed=1, bevel=0.006, tones=2):
    """Boards that run along X, laid side by side in Z, with their top near Y = 0."""
    rng = random.Random(seed)
    m, w = Mesh(), width_z / count
    for i in range(count):
        m.join(box(length_x * rng.uniform(.985, 1), thick, w - gap, bevel, 1), (rng.uniform(-.01, .01), -thick + rng.uniform(-.003, .002), -width_z / 2 + (i + .5) * w), slot=rng.randrange(tones))
    return m


def tiled_roof(width, slope, courses=14, columns=24, tile=0.0, thick=0.02, curve=0.0, seed=1, tones=2):
    """Overlapping half-round tiles on a slope: down from the origin toward +Z, centred in X. Turn it about X for the pitch.
    curve bends the slope upward at the eave. Slots: `tones` tile colours."""
    rng = random.Random(seed)
    m = Mesh()
    w, l = width / columns, slope / courses
    r = tile or w * .54
    for c in range(courses):
        for k in range(columns):
            x, tone = -width / 2 + (k + .5) * w, rng.randrange(tones)
            z0, z1 = c * l, (c + 1.22) * l
            def y(z): return curve * (z / slope) ** 2
            rows = []
            for z, lift, size in ((z0, 0, .9), (z1, thick * 1.3, 1.0)):
                rows.append([(x + r * size * cos(pi - pi * i / 6), y(z) + lift + r * .72 * size * sin(pi * i / 6), z) for i in range(7)])
            m.grid(rows, slot=tone, flip=True)
            a = [m.point(p) for p in rows[1]]
            b = [m.point((x + (p[0] - x) * .86, p[1] - thick, p[2])) for p in rows[1]]
            for i in range(6): m.face((a[i], b[i], b[i+1], a[i+1]), tone)
    return m


def dome(radius, height=None, sides=96, rings=32, onion=0.0, slot=0):
    """A dome on Y = 0. onion 0.2 to 0.35 swells the sides and draws the top to a point."""
    h = height or radius
    profile = []
    for i in range(rings + 1):
        t = i / rings
        a = pi / 2 * t
        r = radius * cos(a) * (1 + onion * 1.6 * sin(pi * min(1, t * 1.25)) ) if onion else radius * cos(a)
        y = h * (sin(a) if not onion else lerp(sin(a), t ** 1.5, .55 * t) + onion * .35 * t ** 6)
        profile.append((max(0, r) if i < rings else 0, y))
    return lathe(profile, sides, slot, crease=80)


def column(height, radius, flutes=24, capital=True, slot=0):
    """A tapered, fluted column with a turned base and capital."""
    m, r, sides = Mesh(), radius, flutes * 6
    low, high = r * .75, height - (r * 1.1 if capital else 0)
    rows = []
    for j in range(17):
        t = j / 16
        size = r * (1 - .16 * t ** 1.6)
        soft = smoothstep(0, .03, t) * smoothstep(1, .97, t)
        rows.append([(size * (1 - .085 * soft * abs(sin(flutes * a / 2)) ** .8) * cos(a), lerp(low, high, t), size * (1 - .085 * soft * abs(sin(flutes * a / 2)) ** .8) * sin(a))
                     for a in (tau * i / sides for i in range(sides))])
    m.grid(rows, True, slot, True, flip=True)
    m.join(box(r * 2.7, r * .28, r * 2.7, r * .04, slot=slot))
    def bead(y, out, h): return [(out + h * .5 * sin(pi * i / 8), y + h * i / 8) for i in range(9)]
    m.join(lathe([(0, r * .28), *bead(r * .28, r * 1.12, r * .24), (r * 1.06, r * .54), *bead(r * .56, r * 1.03, r * .16), (r, r * .76), (0, r * .76)], 64, slot))
    if capital:
        y = high
        m.join(lathe([(0, y), *bead(y, r * .85, r * .1), (r * .86, y + r * .14), (r * .9, y + r * .4), (r * 1.02, y + r * .6), (r * 1.22, y + r * .76), (r * 1.25, y + r * .8), (0, y + r * .8)], 64, slot))
        m.join(box(r * 2.7, r * .3, r * 2.7, r * .04, slot=slot), (0, y + r * .8, 0))
    return m


def rope(start, end, sag=0.0, radius=0.02, steps=40, strands=3, sides=6, slot=0):
    """A twisted rope that hangs between two points. Use tube() for a plain cable."""
    m = Mesh()
    line = [add(mix(start, end, t), (0, -4 * sag * t * (1 - t), 0)) for t in (i / (steps * 4) for i in range(steps * 4 + 1))]
    total = length(sub(end, start)) + abs(sag)
    u, v = frame(sub(end, start))
    for s in range(strands):
        path = []
        for i, p in enumerate(line):
            a = tau * s / strands + tau * i / len(line) * total / (radius * 14)
            path.append(add(p, add(mul(u, radius * .5 * cos(a)), mul(v, radius * .5 * sin(a)))))
        m.join(tube(path, radius * .56, sides, slot))
    return m


def window(width, height, across=2, down=3, frame_width=0.06, depth=0.08, bar=0.025):
    """A framed window on Y = 0, facing +Z. Slots: 0 frame, 1 glass."""
    m = Mesh()
    f = frame_width
    for x in (-1, 1): m.join(box(f, height, depth, f * .12, 1), (x * (width - f) / 2, 0, 0))
    for y in (0, height - f): m.join(box(width - 2 * f, f, depth, f * .12, 1), (0, y, 0))
    w, h = width - 2 * f, height - 2 * f
    for i in range(1, across): m.join(box(bar, h, depth * .55), (-w / 2 + w * i / across, f, 0))
    for j in range(1, down): m.join(box(w, bar, depth * .5), (0, f + h * j / down - bar / 2, 0))
    m.join(box(w, h, .012), (0, f, -depth * .1), slot=1)
    return m


def railing(length_x, height=0.9, spacing=0.14, post=1.6, bar=0.012, rail=0.03):
    """A metal railing along X, centred."""
    m = Mesh()
    for y in (.1, height): m.join(tube([(-length_x / 2, y, 0), (length_x / 2, y, 0)], rail * (.6 if y < .5 else 1), 10))
    n = max(1, round(length_x / spacing))
    for i in range(n + 1): m.join(cylinder(bar, height - .1, 8), (-length_x / 2 + length_x * i / n, .1, 0))
    n = max(1, round(length_x / post))
    for i in range(n + 1): m.join(cylinder(rail * 1.1, height + .06, 14, bevel=.008), (-length_x / 2 + length_x * i / n, 0, 0)).join(sphere(rail * 1.6, 16, 10), (-length_x / 2 + length_x * i / n, height + .09, 0))
    return m


def around(count, radius, start=0.0):
    """Places on a circle as (position, turn about Y in degrees so that +Z faces outward)."""
    for i in range(count):
        a = start + tau * i / count
        yield (radius * sin(a), 0, radius * cos(a)), a * 180 / pi
