"""A mid-engined hypercar built from smooth B-spline surfaces. +Z is forward, wheels stand on Y = 0, metres."""
from scenes.parts_product import *

FRONT, REAR = (1.32, .355, .405), (-1.32, .368, .422)
SILL = .165

# Each row is one station: control points from the centre line out to the sill.
BODY = [
    [(0, .16, 2.30), (.28, .16, 2.29), (.55, .16, 2.24), (.74, .16, 2.15), (.86, .17, 2.02), (.92, .17, 1.90), (.94, .17, 1.82), (.945, .165, 1.76), (.945, .15, 1.72)],
    [(0, .33, 2.38), (.28, .33, 2.37), (.56, .33, 2.31), (.77, .34, 2.21), (.90, .35, 2.07), (.955, .33, 1.94), (.97, .28, 1.84), (.965, .22, 1.77), (.955, .15, 1.72)],
    [(0, .49, 2.33), (.28, .49, 2.32), (.56, .50, 2.25), (.77, .53, 2.13), (.90, .54, 2.00), (.965, .47, 1.88), (.985, .37, 1.80), (.975, .26, 1.74), (.96, .15, 1.70)],
    [(0, .575, 2.02), (.28, .57, 2.01), (.54, .59, 1.97), (.74, .69, 1.89), (.90, .70, 1.81), (.985, .59, 1.75), (1.0, .43, 1.71), (.985, .28, 1.68), (.965, .15, 1.66)],
    [(0, .63, 1.66), (.28, .62, 1.66), (.52, .64, 1.63), (.72, .81, 1.58), (.89, .83, 1.55), (.99, .70, 1.52), (1.005, .48, 1.50), (.99, .30, 1.50), (.965, .15, 1.50)],
    [(0, .685, 1.32), (.28, .67, 1.32), (.51, .68, 1.31), (.70, .86, 1.30), (.88, .885, 1.29), (.985, .75, 1.28), (1.0, .50, 1.28), (.985, .31, 1.28), (.96, .15, 1.28)],
    [(0, .73, .97), (.28, .72, .97), (.52, .705, .97), (.70, .81, .97), (.87, .84, .97), (.965, .72, .97), (.975, .50, .97), (.95, .31, .97), (.945, .15, .97)],
    [(0, .75, .62), (.28, .75, .62), (.53, .73, .62), (.71, .755, .62), (.85, .775, .62), (.925, .67, .62), (.915, .48, .62), (.90, .31, .62), (.945, .15, .62)],
    [(0, .77, .22), (.28, .77, .22), (.54, .755, .22), (.72, .75, .22), (.85, .75, .22), (.905, .65, .22), (.865, .47, .22), (.885, .31, .22), (.95, .15, .22)],
    [(0, .78, -.18), (.28, .78, -.18), (.54, .77, -.18), (.72, .77, -.18), (.86, .77, -.18), (.915, .66, -.18), (.86, .48, -.18), (.885, .32, -.18), (.95, .15, -.18)],
    [(0, .80, -.58), (.28, .80, -.58), (.54, .79, -.58), (.73, .83, -.58), (.89, .84, -.58), (.965, .71, -.58), (.94, .50, -.58), (.94, .33, -.58), (.955, .15, -.58)],
    [(0, .83, -.95), (.28, .83, -.95), (.54, .82, -.95), (.74, .91, -.95), (.92, .925, -.95), (1.005, .77, -.95), (1.01, .53, -.95), (.995, .34, -.95), (.97, .15, -.95)],
    [(0, .86, -1.3), (.28, .86, -1.3), (.54, .845, -1.3), (.75, .945, -1.3), (.935, .96, -1.3), (1.02, .80, -1.3), (1.03, .55, -1.3), (1.01, .35, -1.3), (.98, .15, -1.3)],
    [(0, .875, -1.65), (.28, .875, -1.65), (.54, .86, -1.65), (.75, .93, -1.65), (.93, .93, -1.64), (1.01, .78, -1.62), (1.02, .56, -1.62), (1.0, .37, -1.62), (.97, .17, -1.62)],
    [(0, .885, -1.96), (.28, .885, -1.96), (.54, .875, -1.95), (.74, .90, -1.93), (.90, .885, -1.90), (.975, .76, -1.87), (.985, .57, -1.86), (.97, .40, -1.85), (.95, .24, -1.84)],
    [(0, .915, -2.21), (.28, .915, -2.21), (.54, .905, -2.19), (.73, .89, -2.15), (.87, .855, -2.09), (.94, .74, -2.03), (.95, .58, -2.00), (.94, .42, -1.98), (.93, .30, -1.97)],
    [(0, .79, -2.24), (.28, .79, -2.24), (.54, .78, -2.21), (.72, .765, -2.17), (.85, .73, -2.11), (.91, .66, -2.06), (.925, .55, -2.03), (.92, .43, -2.01), (.915, .33, -2.00)],
    [(0, .46, -2.12), (.28, .46, -2.12), (.54, .46, -2.10), (.70, .45, -2.07), (.82, .44, -2.04), (.88, .43, -2.02), (.90, .41, -2.00), (.90, .38, -1.99), (.90, .35, -1.98)]]

CABIN = [
    [(0, .70, 1.06), (.25, .70, 1.03), (.45, .69, .95), (.60, .69, .83), (.68, .69, .71), (.71, .68, .62)],
    [(0, .86, .80), (.25, .855, .78), (.45, .84, .70), (.585, .80, .60), (.67, .75, .50), (.72, .68, .45)],
    [(0, 1.02, .42), (.24, 1.015, .40), (.42, .99, .34), (.55, .925, .26), (.67, .80, .20), (.735, .68, .16)],
    [(0, 1.115, .0), (.23, 1.11, .0), (.40, 1.08, -.02), (.53, 1.0, -.05), (.68, .83, -.08), (.75, .69, -.10)],
    [(0, 1.135, -.4), (.23, 1.13, -.4), (.385, 1.10, -.4), (.51, 1.01, -.41), (.67, .84, -.42), (.745, .70, -.42)],
    [(0, 1.10, -.8), (.2, 1.095, -.8), (.34, 1.065, -.8), (.45, .99, -.79), (.60, .86, -.78), (.69, .74, -.76)],
    [(0, 1.03, -1.2), (.15, 1.025, -1.2), (.26, 1.0, -1.19), (.34, .95, -1.17), (.45, .87, -1.14), (.52, .78, -1.12)],
    [(0, .965, -1.6), (.09, .96, -1.6), (.16, .94, -1.59), (.21, .91, -1.57), (.27, .87, -1.54), (.32, .82, -1.52)],
    [(0, .89, -1.95), (.05, .89, -1.95), (.09, .885, -1.94), (.12, .875, -1.93), (.15, .86, -1.92), (.17, .84, -1.90)]]


class Surface:
    """A cubic B-spline surface over t (0 at the centre line, 1 at the edge) and v (0 at the front, 1 at the back)."""
    def __init__(self, net):
        self.net, self.rows, self.cols = net, len(net), len(net[0])
        self.table = None

    @staticmethod
    def _weights(x, n, mirror):
        x = clamp(x) * (n - 1)
        i = min(n - 2, int(x))
        f = x - i
        w = ((1 - f) ** 3 / 6, (3 * f ** 3 - 6 * f * f + 4) / 6, (-3 * f ** 3 + 3 * f * f + 3 * f + 1) / 6, f ** 3 / 6)
        return [(i - 1 + k, w[k]) for k in range(4)]

    def at(self, t, v):
        x = y = z = 0.0
        columns = self._weights(t, self.cols, True)
        for j, wj in self._weights(v, self.rows, False):
            for i, wi in columns:
                p = self._point(j, i)
                w = wi * wj
                x, y, z = x + p[0] * w, y + p[1] * w, z + p[2] * w
        return (x, y, z)

    def _point(self, j, i):
        if j < 0: return tuple(2 * a - b for a, b in zip(self._point(0, i), self._point(1, i)))
        if j >= self.rows: return tuple(2 * a - b for a, b in zip(self._point(self.rows - 1, i), self._point(self.rows - 2, i)))
        row = self.net[j]
        if i < 0: return (-row[1][0], row[1][1], row[1][2])
        if i >= self.cols: return tuple(2 * a - b for a, b in zip(row[-1], row[-2]))
        return row[i]

    def normal(self, t, v):
        e = 1e-3
        a = sub(self.at(min(1, t + e), v), self.at(max(0, t - e), v))
        b = sub(self.at(t, min(1, v + e)), self.at(t, max(0, v - e)))
        return unit(cross(a, b))

    def find(self, target, axes, t_range=(0, 1), v_range=(0, 1)):
        """The surface parameters whose two coordinates `axes` match the target."""
        if self.table is None:
            self.table = [(i / 40, j / 120, self.at(i / 40, j / 120)) for i in range(41) for j in range(121)]
        a, b = axes
        def miss(p): return hypot(p[a] - target[0], p[b] - target[1])
        t, v, _ = min((q for q in self.table if t_range[0] <= q[0] <= t_range[1] and v_range[0] <= q[1] <= v_range[1]), key=lambda q: miss(q[2]))
        step = .012
        best = miss(self.at(t, v))
        while step > 1e-5:
            for dt, dv in ((step, 0), (-step, 0), (0, step * .5), (0, -step * .5), (step, step * .5), (-step, -step * .5), (step, -step * .5), (-step, step * .5)):
                q = (clamp(t + dt), clamp(v + dv))
                d = miss(self.at(*q))
                if d < best:
                    t, v, best = *q, d
                    break
            else:
                step *= .5
        return t, v


SHELL, CANOPY = Surface(BODY), Surface(CABIN)


def cut_at(v, n=60):
    """How far the shell reaches down at one station: to the sill or to a wheel arch."""
    def out(t):
        x, y, z = SHELL.at(t, v)
        if y < SILL: return True
        return x > .62 and any((z - c) ** 2 + (y - h) ** 2 < r * r for c, h, r in (FRONT, REAR))
    last = 0.0
    for i in range(1, n + 1):
        t = i / n
        if t > .35 and out(t):
            a, b = last, t
            for _ in range(24):
                c = (a + b) / 2
                a, b = (a, c) if out(c) else (c, b)
            return a
        last = t
    return 1.0


def shell(rows=128, across=21):
    """The painted body, both sides in one surface, and the edges of its wheel arches."""
    vs = [i / rows for i in range(rows + 1)]
    cuts = [cut_at(v) for v in vs]
    extra = []
    for a, b, ca, cb in zip(vs, vs[1:], cuts, cuts[1:]):
        if abs(ca - cb) > .06:
            lo, hi = a, b
            for _ in range(22):
                c = (lo + hi) / 2
                if abs(cut_at(c) - ca) < abs(cut_at(c) - cb): lo = c
                else: hi = c
            extra += [lo - 6e-4, hi + 6e-4]
    vs = sorted([v for v in vs if all(abs(v - e) > 1.5e-3 for e in extra)] + extra)
    m, lines, edges = Mesh(), [], []
    for v in vs:
        end = cut_at(v)
        half = [SHELL.at(end * (1 - (1 - i / across) ** 1.15), v) for i in range(across + 1)]
        half[0] = (0.0, *half[0][1:])
        lines.append([(-x, y, z) for x, y, z in reversed(half[1:])] + half)
        edges.append((v, half[-1]))
    m.grid(lines)
    arches = []
    for c, h, r in (FRONT, REAR):
        arches.append([p for _, p in edges if abs(hypot(p[2] - c, p[1] - h) - r) < 2e-3])
    return m, arches


def on(surface, points, axes, lift=.0015, **ranges):
    """World points on a surface with their normals, from a smooth line in a side, top or front view."""
    out = []
    for p in points:
        t, v = surface.find(p, axes, **ranges)
        n = surface.normal(t, v)
        out.append((add(surface.at(t, v), mul(n, lift)), n))
    return out


def strip(line, width, slot=0):
    """A narrow band that lies on the surface."""
    m, rows = Mesh(), []
    for i, (p, n) in enumerate(line):
        d = unit(sub(line[min(i + 1, len(line) - 1)][0], line[max(0, i - 1)][0]))
        side = mul(unit(cross(n, d)), (width[i] if isinstance(width, list) else width) / 2)
        rows.append([sub(p, side), add(p, side)])
    m.grid(rows, slot=slot, flip=False)
    a = m.faces[0]
    if dot(m.normal(a), line[0][1]) < 0: m.faces = [f[::-1] for f in m.faces]
    return m


def patch(surface, low, high, axes, lift, rows=5, slot=0, **ranges):
    """A cover between two lines that are drawn in one view."""
    m, grid = Mesh(), []
    ends = [on(surface, [mix(a, b, j / rows) for a, b in zip(low, high)], axes, lift, **ranges) for j in range(rows + 1)]
    m.grid([[p for p, _ in row] for row in ends], slot=slot)
    if dot(m.normal(m.faces[len(m.faces) // 2]), ends[rows // 2][len(low) // 2][1]) < 0: m.faces = [f[::-1] for f in m.faces]
    return m


def both(mesh):
    """Add the mirror image across the centre line."""
    return Mesh().join(mesh).join(mesh, scale=(-1, 1, 1))


SIDE, TOP_VIEW, FACE = (2, 1), (0, 2), (0, 1)


def seams():
    """Panel gaps."""
    m = Mesh()
    flank = dict(t_range=(.42, 1), v_range=(.25, .75))
    door = spline([(.70, .72), (.735, .62), (.72, .44), (.60, .28), (.2, .235), (-.18, .245), (-.40, .30), (-.52, .46), (-.53, .62), (-.44, .74)], 8)
    m.join(strip(on(SHELL, door, SIDE, .0022, **flank), .0065))
    hood = spline([(.60, .98), (.615, 1.25), (.60, 1.6), (.54, 1.92), (.40, 2.09), (.2, 2.15), (.0, 2.165)], 8)
    m.join(strip(on(SHELL, hood, TOP_VIEW, .0022, t_range=(0, .7), v_range=(.08, .45)), .0065))
    deck = spline([(.60, -.92), (.64, -1.2), (.64, -1.6), (.58, -1.95), (.40, -2.06), (.2, -2.08), (0, -2.08)], 7)
    m.join(strip(on(SHELL, deck, TOP_VIEW, .0022, t_range=(0, .7), v_range=(.55, .9)), .0065))
    cap = [(-.93 + .062 * cos(a), .80 + .05 * sin(a)) for a in (tau * i / 32 for i in range(33))]
    m.join(strip(on(SHELL, cap, SIDE, .0022, t_range=(.3, .7), v_range=(.5, .75)), .006))
    return both(m)


def lamps():
    """Slots: 0 dark glass, 1 light."""
    m = Mesh()
    zone = dict(t_range=(.2, .8), v_range=(.05, .4))
    inner = spline([(.43, 2.135), (.56, 2.07), (.70, 1.955), (.80, 1.80), (.845, 1.64)], 6)
    outer = spline([(.44, 2.15), (.60, 2.115), (.77, 2.02), (.875, 1.86), (.875, 1.66)], 6)
    m.join(patch(SHELL, inner, outer, TOP_VIEW, .003, 5, 0, **zone))
    blade = [mix(a, b, .80) for a, b in zip(inner, outer)][2:-1]
    m.join(strip(on(SHELL, blade, TOP_VIEW, .0055, **zone), .012, 1))
    for i in (8, 12, 16):
        p, q = mix(inner[i], outer[i], .25), mix(inner[i], outer[i], .55)
        m.join(strip(on(SHELL, [mix(p, q, k / 3) for k in range(4)], TOP_VIEW, .0055, **zone), .05, 1))
    return both(m)


def intakes():
    """Slots: 0 black mesh, 1 carbon."""
    m, half = Mesh(), Mesh()
    nose = dict(t_range=(0, .75), v_range=(0, .16))
    xs = [i / 12 for i in range(13)]
    half.join(patch(SHELL, [(.0 + .34 * x, .185) for x in xs], [(.0 + .28 * x, .33) for x in xs], FACE, .004, 6, 0, **nose))
    half.join(patch(SHELL, [(.42 + .36 * x, .185) for x in xs], [(.47 + .33 * x, .345 + .05 * x) for x in xs], FACE, .004, 6, 0, **nose))
    for y in (.225, .265, .305):
        half.join(strip(on(SHELL, [(.31 * x, y) for x in xs], FACE, .012, **nose), .009, 1))
    for y in (.24, .30):
        half.join(strip(on(SHELL, [(.44 + .335 * x, y + .02 * x) for x in xs], FACE, .012, **nose), .011, 1))
    for line in ([(.34 - .06 * x, .185 + .145 * x) for x in xs], [(.28 * (1 - x), .33) for x in xs], [(.42 + .05 * x, .185 + .16 * x) for x in xs], [(.47 + .33 * x, .345 + .05 * x) for x in xs]):
        half.join(strip(on(SHELL, line, FACE, .008, **nose), .012, 1))
    low, high = spline([(-.50, .36), (-.62, .35), (-.76, .37), (-.88, .43)], 5), spline([(-.58, .69), (-.68, .69), (-.78, .68), (-.89, .64)], 5)
    flank = dict(t_range=(.45, 1), v_range=(.5, .75))
    half.join(patch(SHELL, low, high, SIDE, .004, 7, 0, **flank))
    for k in (.25, .5, .75):
        half.join(strip(on(SHELL, [mix(a, b, k) for a, b in zip(low, high)], SIDE, .016, **flank), .014, 1))
    ends = [mix(low[0], high[0], i / 10) for i in range(11)]
    half.join(strip(on(SHELL, ends, SIDE, .012, **flank), .02, 1))
    return both(half)


def canopy():
    """Slots: 0 paint, 1 glass, 2 black trim."""
    m = Mesh()
    ts = sorted({0, .1, .2, .3, .4, .47, .53, .60, .68, .76, .84, .92, 1.0})
    vs = sorted({i / 56 for i in range(57)} | {.425, .62})
    lines = []
    for v in vs:
        half = [CANOPY.at(t, v) for t in ts]
        half[0] = (0.0, *half[0][1:])
        lines.append([(-x, y, z) for x, y, z in reversed(half[1:])] + half)
    ids = m.grid(lines)
    n, k = len(ts) - 1, 0
    for j in range(len(vs) - 1):
        v = (vs[j] + vs[j + 1]) / 2
        for i in range(2 * n):
            col = i - n if i >= n else n - 1 - i
            t = (ts[col] + ts[col + 1]) / 2
            slot = 0
            if v < .425 and t < .47: slot = 1
            elif t > .60 and .20 < v < .62: slot = 1
            elif t > .47 and v < .20: slot = 1
            elif .425 < v < .455 and t < .47: slot = 2
            elif v > .64 and t < .47: slot = 2
            m.slots[k] = slot
            k += 1
    return m


def canopy_trim():
    """Slots: 0 black, 1 carbon, 2 light."""
    half, m = Mesh(), Mesh()
    def line(points, lift=.002): return [(add(CANOPY.at(t, v), mul(CANOPY.normal(t, v), lift)), CANOPY.normal(t, v)) for t, v in points]
    for points in ([(.47, .02 + .405 * i / 24) for i in range(25)], [(.47 * i / 10, .425) for i in range(11)], [(.60, .20 + .42 * i / 24) for i in range(25)], [(.60 + .4 * i / 8, .62) for i in range(9)], [(.47 + .13 * i / 6, .20) for i in range(7)]):
        half.join(strip(line(points), .010))
    half.join(strip(line([(.60 + .4 * i / 8, .43 + .035 * i / 8) for i in range(9)]), .028))
    m.join(both(half))
    for i in range(9):
        v = .665 + .028 * i
        rows = [line([(t, v + dv) for t in (.44, .33, .22, .11, 0)], up) for dv, up in ((0, .004), (.012, .022), (.018, .020))]
        for a, b in zip(rows, rows[1:]):
            m.join(both(Mesh_from([[p for p, _ in a], [p for p, _ in b]])), slot=1)
    for side in (-1, 1):
        wiper = [(side * x, y, z) for (x, y, z) in (add(CANOPY.at(t, v), mul(CANOPY.normal(t, v), .008)) for t, v in ((.02, .035), (.12, .06), (.26, .10), (.38, .17)))] if side > 0 else []
        if wiper: m.join(tube(spline(wiper, 4), .005, 6))
    return m


def Mesh_from(rows):
    m = Mesh()
    m.grid(rows)
    if dot(m.normal(m.faces[0]), (0, 1, 0)) < 0: m.faces = [f[::-1] for f in m.faces]
    return m


def underside():
    """Carbon parts: splitter, skirts, floor, diffuser and arch liners. Slots: 0 carbon, 1 black."""
    m = Mesh()
    nose = [(.0, 2.42), (.30, 2.41), (.58, 2.35), (.80, 2.24), (.94, 2.08), (1.0, 1.90), (1.0, 1.76), (.93, 1.72), (.60, 1.70)]
    edge = spline(nose[:-2], 4) + nose[-2:]
    outline = [(-x, -z) for x, z in edge[::-1]] + [(x, -z) for x, z in edge[1:]]
    m.join(plate(ccw(outline), .018, .005), (0, .105, 0))
    for side in (-1, 1):
        for a, b in ((.90, -.87),):
            shape = [(.80, -a), (.985, -a), (1.012, -(a - .12)), (1.02, -(b + .3)), (1.03, -(b + .02)), (1.02, -b), (.80, -b)]
            m.join(plate(ccw([(side * x, y) for x, y in shape]), .022, .005), (0, .105, 0))
        m.join(stand([(1.80, .118), (1.98, .118), (1.90, .20), (1.80, .235)], .008, side * .985))
    m.join(box(1.6, .02, 3.6, slot=1), (0, .125, 0))
    m.join(box(1.5, .3, 1.5, slot=1), (0, .14, 0))
    for c, h, r in (FRONT, REAR):
        for side in (-1, 1):
            rows = [[(side * x, h + (r + .012) * sin(a), c + (r + .012) * cos(a)) for a in (pi * (-.12 + 1.24 * i / 28) for i in range(29))] for x in (.52, .95)]
            m.grid(rows, slot=1)
            disc = [m.point((side * .52, h + (r + .012) * sin(a), c + (r + .012) * cos(a))) for a in (tau * i / 28 for i in range(28))]
            m.face(disc, 1)
    # Diffuser and rear fascia.
    rows = [[(x, .13 + .26 * clamp((-1.72 - z) / .42) ** 1.3, z) for x in (-.82, -.4, 0, .4, .82)] for z in (-1.7, -1.8, -1.9, -2.0, -2.1, -2.16)]
    m.grid(rows)
    for x in (-.6, -.36, -.12, .12, .36, .6):
        m.join(stand([(-1.72, .13), (-2.17, .13), (-2.17, .38), (-2.0, .27)], .012, x))
    return m


def ccw(outline):
    area = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(outline, outline[1:] + outline[:1]))
    return outline if area > 0 else outline[::-1]


def wing():
    """Slots: 0 carbon, 1 paint."""
    m = Mesh()
    top = [(0, 0), (.02, .017), (.07, .026), (.14, .022), (.22, .008), (.28, -.012)]
    low = [(.28, -.016), (.2, -.012), (.12, -.012), (.04, -.012), (.008, -.008)]
    section = spline(top, 3) + spline(low, 3)
    rows = []
    for i in range(33):
        x = -.90 + 1.80 * i / 32
        rise = .045 * (1 - (x / .9) ** 2)
        rows.append([(x, 1.145 + rise + y, -1.93 - z) for z, y in section])
    ids = m.grid(rows, True, 0, True)
    if dot(m.normal(m.faces[2]), (0, 1, 0)) < 0: m.faces = [f[::-1] for f in m.faces]
    for side in (-1, 1):
        plate_shape = ccw(spline([(-1.90, 1.17), (-1.90, 1.07), (-2.02, 1.02), (-2.2, 1.04), (-2.235, 1.14), (-2.2, 1.18), (-2.05, 1.19)], 5, True))
        m.join(stand(plate_shape, .014, side * .907), slot=1)
        neck = ccw(spline([(-1.80, .86), (-1.83, 1.05), (-1.90, 1.20), (-2.0, 1.225), (-2.06, 1.185), (-2.0, 1.185), (-1.93, 1.15), (-1.90, 1.02), (-1.93, .86)], 4, True))
        m.join(stand(neck, .016, side * .42))
    return m


def stand(outline, thick, x):
    """A plate in the YZ plane, centred on x. The outline lists (z, y)."""
    p = plate(ccw([(-z, y) for z, y in outline]), thick, .003, steps=2)
    out = Mesh()
    for q in p.points: out.points.append((x + q[1] - thick / 2, -q[2], -q[0]))
    out.faces, out.slots, out.smooth = p.faces, p.slots, p.smooth
    big = max(range(len(out.faces)), key=lambda i: len(out.faces[i]) if len(out.faces[i]) > 4 else 0)
    middle = sum(out.points[i][0] for i in out.faces[big]) / len(out.faces[big])
    if out.normal(out.faces[big])[0] * (middle - x) < 0: out.faces = [f[::-1] for f in out.faces]
    return out


def mirror():
    """The mirror on the left side. Slots: 0 carbon, 1 glass."""
    m = Mesh()
    cup = sphere(1, 28, 16).bend(lambda x, y, z: (.985 + .105 * x * (1 - .15 * z), .905 + .052 * y * (1 - .2 * x), .56 + (.085 * z if z > 0 else .02 * z)))
    m.join(cup)
    m.join(tube(spline([(.83, .775, .56), (.87, .84, .575), (.93, .88, .58)], 5), [.016, .015, .013, .012, .011, .010, .010, .010, .010, .011, .012], 10))
    return m


def tail():
    """Slots: 0 dark glass, 1 red light, 2 steel."""
    m, half = Mesh(), Mesh()
    zone = dict(t_range=(0, .75), v_range=(.86, 1))
    xs = [i / 16 for i in range(17)]
    half.join(patch(SHELL, [(.84 * x, .70 - .03 * x) for x in xs], [(.84 * x, .80 - .05 * x) for x in xs], FACE, .004, 4, 0, **zone))
    half.join(strip(on(SHELL, [(.80 * x, .755 - .04 * x) for x in xs], FACE, .008, **zone), .014, 1))
    m.join(both(half))
    for x in (-.11, .11):
        m.join(lathe([(.045, 0), (.062, 0), (.066, .01), (.066, .16), (.055, .165), (.052, .15), (.052, .02)], 40, 2), (x, .50, -2.05), (-90, 0, 0))
    return m


def wheel_parts(radius, width, side_text=True):
    """A wheel that turns about Y with its outside facing +Y. Slots: 0 tyre, 1 rim, 2 dark metal, 3 centre lock, 4 lettering."""
    m, w, r = Mesh(), width / 2, radius
    rim = r * .77
    outer = [(rim * .97, w * .72), (rim * 1.0, w * .86), (rim * 1.035, w * .93), (r * .87, w * 1.0), (r * .93, w * .97), (r * .975, w * .86), (r * .992, w * .74)]
    outer = spline(outer, 3)
    tread = []
    for y in (.62, .22, -.22, -.62):
        tread += [(r * 1.0 - .002 * abs(y), w * (y + .045)), (r * .978, w * (y + .035)), (r * .978, w * (y - .035)), (r * 1.0 - .002 * abs(y), w * (y - .045))]
    profile = outer + tread + [(a, -b) for a, b in reversed(outer)]
    m.join(lathe(profile[::-1], 72, 0, crease=32))
    dish = [(rim * .97, w * .70), (rim * 1.012, w * .84), (rim * 1.012, w * .90), (rim * .985, w * .92), (rim * .955, w * .88), (rim * .93, w * .70), (rim * .91, w * .2), (rim * .90, -w * .8), (rim * .97, -w * .86)]
    m.join(lathe(dish, 72, 1, crease=40).set(smooth=True))
    flip = lathe(dish[::-1], 72, 1, crease=40)
    m.join(flip)
    m.join(lathe([(0, -w * .62), (rim * .905, -w * .62)], 48, 2)).join(Mesh().join(lathe([(rim * .905, -w * .60), (0, -w * .60)][::-1], 48, 2), scale=(1, 1, 1)))
    # Ten blades in five pairs, dished toward the hub.
    for k in range(5):
        for twin in (-1, 1):
            rows = []
            for i in range(9):
                t = i / 8
                rho = lerp(.052, rim * .945, t)
                a = tau * k / 5 + twin * lerp(.30, .20, t) * (1 - .25 * t) + twin * .03
                y = w * (.50 + .34 * t ** 1.8)
                wide = lerp(.017, .0125, t) + (.010 * max(0, t - .85) / .15)
                deep = lerp(.030, .020, t)
                ca, sa = cos(a), sin(a)
                section = [(-1, -1), (1, -1), (1, -.25), (.62, 0), (-.62, 0), (-1, -.25)]
                rows.append([(rho * ca - q * wide * sa, y + d * deep, rho * sa + q * wide * ca) for q, d in section])
            blade = Mesh()
            blade.grid(rows, True, 1, False)
            if dot(blade.normal(blade.faces[3]), (0, 1, 0)) < 0: blade.faces = [f[::-1] for f in blade.faces]
            m.join(blade)
    m.join(lathe(turned([(.0, w * .2), (.072, w * .2)], [(.072, w * .2), (.072, w * .50), (.066, w * .56), (.05, w * .58)], [(.05, w * .58), (.0, w * .58)]), 40, 1))
    m.join(plate([(.032 * cos(tau * i / 6), .032 * sin(tau * i / 6)) for i in range(6)], .028, .004, slot=3), (0, w * .58, 0)).join(cylinder(.019, .034, 24, bevel=.004, slot=2), (0, w * .58, 0))
    if side_text:
        for angle, text in ((0, "MACPOLY"), (180, "SPORT R 20")):
            m.join(round_text(text, r * .885, r * .062, angle, weight=.17, depth=.0012, spacing=.4, slot=4), (0, w * 1.0, 0))
    return m


def brake(radius):
    """Disc and caliper on the same axis as the wheel. Slots: 0 steel, 1 caliper, 2 black, 3 white."""
    r = radius * .56
    m = lathe([(r * .55, 0), (r, 0), (r, .012), (r * .55, .012), (r * .55, 0)], 72, 0)
    m.join(lathe([(r * .56, .002), (r * .5, .03), (0, .03)], 48, 2))
    holes = plate(circle(.0035, 8), .0006, slot=2, bottom=False)
    for k in range(20):
        for j in range(3):
            a = tau * k / 20 + j * .11
            rho = r * (.68 + .12 * j)
            m.join(holes, (rho * cos(a), .012, rho * sin(a)))
    a0, a1 = -.62, .62
    outline = [(r * 1.10 * cos(a), r * 1.10 * sin(a)) for a in (lerp(a0, a1, i / 14) for i in range(15))] + [(r * .70 * cos(a), r * .70 * sin(a)) for a in (lerp(a1 * .92, a0 * .92, i / 14) for i in range(15))]
    m.join(plate(outline, .05, .008, slot=1, steps=3), (0, .004, 0))
    m.join(round_text("MACPOLY", r * .90, r * .13, 90, weight=.16, depth=.001, slot=3), (0, .054, 0))
    return m
