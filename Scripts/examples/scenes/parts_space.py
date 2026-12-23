"""Shared parts for the space and expedition scenes: seamed hulls, plates, craters, wheels, sails, satellites and towers."""
from kit import *
import kit


# ---- Lighter solids ------------------------------------------------------
# These scenes hold hundreds of small machine parts, so edges get one chamfer instead of a round bevel.
def box(w, h, d, bevel=0.0, steps=1, slot=0):
    return kit.box(w, h, d, bevel if bevel > .0045 else 0, 1, slot)


def lathe(profile, sides=48, slot=0, smooth=True, sweep=360.0, crease=35.0):
    return kit.lathe(profile, min(sides, 10 + int(90 * max(r for r, _ in profile))), slot, smooth, sweep, crease)


def sphere(radius, sides=32, rings=18, slot=0):
    return kit.sphere(radius, min(sides, 8 + int(radius * 90)), min(rings, 5 + int(radius * 50)), slot)


def cylinder(radius, height, sides=32, top=None, bevel=0.0, slot=0):
    t = radius if top is None else top
    sides = min(sides, 12 + int(radius * 140))
    b = min(bevel, height / 2.1, radius / 2, (t or radius) / 2)
    if b <= 0 or t <= 0: return kit.cylinder(radius, height, sides, top, 0, slot)
    return lathe([(0, 0), (radius - b, 0), (radius, b), (t, height - b), (t - b, height), (0, height)], sides, slot, crease=30)


def tube(path, radius, sides=12, slot=0, closed=False, caps=True):
    thick = radius if isinstance(radius, (int, float)) else max(radius)
    return kit.tube(path, radius, min(sides, 5 if thick < .02 else 6 if thick < .035 else 8 if thick < .06 else 14), slot, closed, caps)


def torus(major, minor, sides=64, tube_sides=8, slot=0):
    return kit.torus(major, minor, min(sides, 40 if major < 1.2 else 72), min(tube_sides, 6), slot)


# ---- Placing groups ------------------------------------------------------
def _matrix(rot):
    return [rotate(axis, rot) for axis in ((1, 0, 0), (0, 1, 0), (0, 0, 1))]


def turn_point(p, rot):
    return rotate(p, rot)


def compose(outer, inner):
    """Euler degrees for turning by `inner` first and `outer` after it."""
    x, y, z = (rotate(rotate(axis, inner), outer) for axis in ((1, 0, 0), (0, 1, 0), (0, 0, 1)))
    b = -clamp(x[2], -1, 1)
    if abs(b) > 0.999999:
        return (atan2(-z[1], y[1]) * 180 / pi, (pi / 2 if b > 0 else -pi / 2) * 180 / pi, 0.0)
    return (atan2(y[2], z[2]) * 180 / pi, atan2(b, sqrt(max(0.0, 1 - b * b))) * 180 / pi, atan2(x[1], x[0]) * 180 / pi)


class Part:
    """A shape that is used many times."""
    def __init__(self, shape, materials):
        self.shape, self.materials, self.first = shape, materials, None


class Group:
    """Parts that are placed together. Positions are local to the group."""
    def __init__(self, s, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0):
        self.s, self.at, self.rot, self.scale = s, at, rot, scale

    def world(self, at, rot, scale):
        if isinstance(scale, (int, float)): scale = (scale,) * 3
        return add(self.at, rotate(mul(at, self.scale), self.rot)), compose(self.rot, rot), mul(scale, self.scale)

    def point(self, p):
        return add(self.at, rotate(mul(p, self.scale), self.rot))

    def mesh(self, name, mesh, materials, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0):
        return self.s.mesh(name, mesh, materials, *self.world(at, rot, scale))

    def stock(self, part, name, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0):
        """Place a Part. The first one holds the mesh and the others share it."""
        if part.first: return self.copy(part.first, name, at, rot, scale)
        part.first = self.mesh(name, part.shape, part.materials, at, rot, scale)
        return name

    def copy(self, source, name, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0):
        return self.s.instance(source, name, *self.world(at, rot, scale))


# ---- Curves and skins ----------------------------------------------------
def curve(points):
    """A smooth line through (x, y) points that never overshoots."""
    xs, ys = [p[0] for p in points], [p[1] for p in points]
    n = len(xs)
    d = [(ys[i + 1] - ys[i]) / (xs[i + 1] - xs[i]) for i in range(n - 1)]
    m = [d[0]] + [0 if d[i - 1] * d[i] <= 0 else 2 * d[i - 1] * d[i] / (d[i - 1] + d[i]) for i in range(1, n - 1)] + [d[-1]]
    def f(x):
        if x <= xs[0]: return ys[0]
        if x >= xs[-1]: return ys[-1]
        i = next(k for k in range(n - 1) if x <= xs[k + 1])
        h = xs[i + 1] - xs[i]
        t = (x - xs[i]) / h
        return ((1 + 2 * t) * (1 - t) ** 2 * ys[i] + t * (1 - t) ** 2 * h * m[i]
                + t * t * (3 - 2 * t) * ys[i + 1] + t * t * (t - 1) * h * m[i + 1])
    return f


def spow(x, p): return abs(x) ** p * (1 if x >= 0 else -1)


def body(stations):
    """A surface(u, v) through (z, half width, half height up, half height down, centre y, squareness) stations.
    u runs around from +X through +Y and v runs along Z. Squareness 2 is an ellipse, 4 a soft box."""
    lines = [curve([(s[0], s[k]) for s in stations]) for k in range(1, 6)]
    z0, z1 = stations[0][0], stations[-1][0]
    def f(u, v):
        z = lerp(z0, z1, v)
        w, up, down, y, n = (line(z) for line in lines)
        c, s = cos(tau * u), sin(tau * u)
        return (w * spow(c, 2 / n), y + (up if s > 0 else down) * spow(s, 2 / n), z)
    return f


def surface_normal(f, u, v, inside, eps=1e-4):
    p = f(u, v)
    a, b = sub(f(u + eps, v), f(u - eps, v)), sub(f(u, min(1, v + eps)), f(u, max(0, v - eps)))
    n = unit(cross(a, b))
    return mul(n, -1) if dot(n, sub(p, inside(v) if callable(inside) else inside)) < 0 else n


def seamed(f, nu, nv, u_seams=(), v_seams=(), width=0.008, depth=0.008, seam=None, slot=None, closed=True, caps=True, groove=None):
    """A closed skin with panel lines cut into it. f(u, v) goes around with u and along with v, both 0 to 1.
    seam(kind, index, t) says whether a line exists at t along it. slot(u, v) picks a material for a face.
    `groove` is the slot for the bottom of the lines."""
    m = Mesh()
    def middle(v):
        q = [f(i / 12, v) for i in range(12)]
        return mul((sum(p[0] for p in q), sum(p[1] for p in q), sum(p[2] for p in q)), 1 / 12)
    def lines(n, seams, open_end):
        spots = [(i / n, 0, -1) for i in range(n + (1 if open_end else 0)) if all(abs(i / n - s) > .28 / n for s in seams)]
        for k, s in enumerate(seams): spots += [(s, o, k if abs(o) < .5 else -1) for o in (-1, -.35, .35, 1)]
        return sorted(spots, key=lambda q: (q[0], q[1]))
    us, vs = lines(nu, u_seams, not closed), lines(nv, v_seams, True)
    along = sum(length(sub(f(.25, (i + 1) / 24), f(.25, i / 24))) for i in range(24))
    rows, marks = [], []
    for v0, ov, kv in vs:
        v = clamp(v0 + ov * width / along)
        around_ = max(1e-6, sum(length(sub(f((i + 1) / 24, v), f(i / 24, v))) for i in range(24)))
        c = middle(v)
        row, mark = [], []
        for u0, ou, ku in us:
            step = min(width / around_, .2 / nu)
            u = u0 + ou * step
            cut = (ku >= 0 and (seam is None or seam("u", ku, v))) or (kv >= 0 and (seam is None or seam("v", kv, u % 1)))
            p = f(u, v)
            if cut: p = sub(p, mul(surface_normal(f, u, v, c), min(depth, .3 * length(sub(p, c)))))
            row.append(p)
            mark.append(cut)
        rows.append(row)
        marks.append(mark)
    j = len(rows) // 2
    n = cross(sub(rows[j][1], rows[j][0]), sub(rows[j + 1][0], rows[j][0]))
    flip = dot(n, sub(rows[j][0], middle(vs[j][0]))) < 0
    ids = m.grid(rows, closed, 0, True, flip)
    if slot or groove is not None:
        k, count = 0, len(us) if closed else len(us) - 1
        for b in range(len(vs) - 1):
            for a in range(count):
                a2 = (a + 1) % len(us)
                u = (us[a][0] + (us[a2][0] if a2 else 1)) / 2
                if groove is not None and marks[b][a] and marks[b][a2] and marks[b + 1][a] and marks[b + 1][a2]:
                    m.slots[k] = groove
                elif slot:
                    m.slots[k] = slot(u, (vs[b][0] + vs[b + 1][0]) / 2)
                k += 1
    if caps and closed:
        m.face(ids[0] if flip else ids[0][::-1], 0)
        m.face(ids[-1][::-1] if flip else ids[-1], 0)
    return m


def plates(f, us, vs, inside=(0, 0, 0), lift=0.012, gap=0.01, sub_u=3, sub_v=3, slot=None, keep=None, bottom=False):
    """Separate raised plates on a surface, one for each cell between the us and vs lines."""
    m = Mesh()
    for a, (u0, u1) in enumerate(zip(us, us[1:])):
        for b, (v0, v1) in enumerate(zip(vs, vs[1:])):
            if keep and not keep(a, b): continue
            um, vm = (u0 + u1) / 2, (v0 + v1) / 2
            gu = min(.3, gap / 2 / max(1e-6, length(sub(f(u1, vm), f(u0, vm)))))
            gv = min(.3, gap / 2 / max(1e-6, length(sub(f(um, v1), f(um, v0)))))
            ua, ub, va, vb = lerp(u0, u1, gu), lerp(u1, u0, gu), lerp(v0, v1, gv), lerp(v1, v0, gv)
            top, low = [], []
            for j in range(sub_v + 1):
                rt, rl = [], []
                for i in range(sub_u + 1):
                    u, v = lerp(ua, ub, i / sub_u), lerp(va, vb, j / sub_v)
                    p, n = f(u, v), surface_normal(f, u, v, inside)
                    ei, ej = (1 if i == 0 else -1 if i == sub_u else 0), (1 if j == 0 else -1 if j == sub_v else 0)
                    q = f(u + ei * (ub - ua) * gu * .7, v + ej * (vb - va) * gv * .7)
                    rt.append(add(q, mul(n, lift)))
                    rl.append(p)
                top.append(rt)
                low.append(rl)
            n = cross(sub(top[0][1], top[0][0]), sub(top[1][0], top[0][0]))
            flip = dot(n, sub(top[0][0], inside(vm) if callable(inside) else inside)) < 0
            k = slot(a, b) if slot else 0
            m.grid(top, False, k, True, flip)
            def edge(r): return r[0] + [q[-1] for q in r[1:]] + r[-1][-2::-1] + [q[0] for q in r[-2:0:-1]]
            m.grid([edge(low), edge(top)], True, k, False, flip)
            if bottom: m.grid(low, False, k, True, not flip)
    return m


# ---- Hardware ------------------------------------------------------------
def rivet(radius, slot=0):
    return lathe([(radius, 0), (radius * .8, radius * .45), (0, radius * .65)], 7, slot, crease=80)


def bolt_ring(count, radius, size, slot=0):
    m = Mesh()
    bolt = Mesh()
    ring = [[bolt.point((size * cos(-tau * i / 6), y, size * sin(-tau * i / 6))) for i in range(6)] for y in (0, size * .8)]
    for i in range(6): bolt.face((ring[0][i], ring[0][(i + 1) % 6], ring[1][(i + 1) % 6], ring[1][i]))
    bolt.face(ring[1])
    for p, a in around(count, radius): m.join(bolt, p, (0, a, 0), slot=slot)
    return m


def rivets_on(f, spots, radius, inside=(0, 0, 0), slot=0):
    """Rivet heads standing on a surface at (u, v) spots."""
    m = Mesh()
    for u, v in spots:
        n, p = surface_normal(f, u, v, inside), f(u, v)
        a, b = frame(n)
        ids = [m.point(add(p, add(mul(a, radius * cos(tau * i / 6)), mul(b, radius * sin(tau * i / 6))))) for i in range(6)]
        t = m.point(add(p, mul(n, radius * .7)))
        for i in range(6): m.face((ids[i], ids[(i + 1) % 6], t), slot, True)
    return m


def bar(a, b, radius, sides=10, slot=0):
    return tube([a, b], radius, sides, slot)


def beam(a, b, w, h, bevel=0.0, slot=0):
    """A rectangular bar from a to b."""
    d = unit(sub(b, a))
    u, v = frame(d)
    m = box(w, length(sub(b, a)), h, bevel, 1, slot)
    return m.bend(lambda x, y, z: add(a, add(mul(d, y), add(mul(u, x), mul(v, -z)))))


def bent(points, radius, corner=0.3, steps=5, sides=8, slot=0, scale=None):
    """A pipe through points with rounded corners."""
    path = [points[0]]
    for a, b, c in zip(points, points[1:], points[2:]):
        r = min(corner, length(sub(a, b)) * .45, length(sub(c, b)) * .45)
        p, q = add(b, mul(unit(sub(a, b)), r)), add(b, mul(unit(sub(c, b)), r))
        for i in range(steps + 1):
            t = i / steps
            path.append(mix(mix(p, b, t), mix(b, q, t), t))
    path.append(points[-1])
    return tube(path, radius, sides, slot)


def greebles(width, depth, count, height=0.05, seed=1, slots=2):
    """Small boxes, cylinders and pipes on a flat plate at Y = 0."""
    rng = random.Random(seed)
    m = Mesh()
    for _ in range(count):
        w, d = width * rng.uniform(.06, .22), depth * rng.uniform(.06, .22)
        x, z = rng.uniform(-(width - w) / 2, (width - w) / 2), rng.uniform(-(depth - d) / 2, (depth - d) / 2)
        h, kind, slot = height * rng.uniform(.35, 1), rng.random(), rng.randrange(slots)
        if kind < .7: m.join(box(w, h, d, h * .15, 1), (x, 0, z), slot=slot)
        elif kind < .85: m.join(cylinder(min(w, d) * .5, h, 14, bevel=h * .15), (x, 0, z), slot=slot)
        else: m.join(bent([(x, 0, z), (x, h * .7, z), (x + w, h * .7, z), (x + w, 0, z)], h * .16, h * .4, 3, 6), slot=slot)
    return m


def dish(radius, depth=None, ribs=12, sides=48, feed=True):
    """A parabolic antenna that faces +Y with its back at Y = 0. Slots: 0 dish, 1 frame."""
    h = depth or radius * .32
    front = [(radius * i / 6, h * (i / 6) ** 2 + radius * .02) for i in range(7)]
    back = [(r, y - radius * .025) for r, y in front]
    m = lathe(back + front[::-1], sides, 0, crease=70)
    m.join(torus(radius, radius * .018, sides, 8), (0, h + radius * .01, 0), slot=1)
    for i in range(ribs):
        a = tau * i / ribs
        m.join(tube([(r * cos(a), y - radius * .035, r * sin(a)) for r, y in back[1::2]], radius * .015, 5), slot=1)
    if feed:
        tip = h + radius * .62
        for i in range(3):
            a = tau * i / 3 + .3
            m.join(bar((radius * .8 * cos(a), h * .66, radius * .8 * sin(a)), (0, tip, 0), radius * .012, 6), slot=1)
        m.join(cylinder(radius * .1, radius * .12, 20, radius * .05, radius * .01), (0, tip - radius * .06, 0), slot=1)
    m.join(cylinder(radius * .14, radius * .12, 20, bevel=radius * .015), (0, -radius * .1, 0), slot=1)
    return m


def wheel(radius, width, lugs=28, spokes=8, seed=1):
    """A wheel that rolls along Z with its axle on X, centred. Slots: 0 tyre, 1 tread, 2 rim and hub."""
    m, w, r = Mesh(), width / 2, radius
    side = [(r * .72, -w * .82), (r * .82, -w), (r * .93, -w * .93), (r * .975, -w * .6), (r * .985, 0)]
    m.join(lathe(side + [(a, -b) for a, b in reversed(side[:-1])], 44, 0, crease=60))
    for i in range(lugs):
        for sign in (-1, 1):
            lug = box(w * .95, r * .05, r * tau / lugs * .42).bend(lambda x, y, z: (x + sign * w * .47, y + r * .965, z + sign * x * .55))
            turned = Mesh().join(lug, rot=(360 * (i + (.5 if sign > 0 else 0)) / lugs, 0, 0))
            m.join(turned.bend(lambda x, y, z: (y, x, -z)), slot=1)
    m.join(lathe([(r * .73, -w * .86), (r * .75, -w * .8), (r * .75, w * .8), (r * .73, w * .86), (r * .7, w * .86), (r * .64, w * .6),
                  (r * .64, -w * .6), (r * .7, -w * .86), (r * .73, -w * .86)], 40, 2, crease=50))
    for i in range(spokes):
        a = tau * i / spokes
        m.join(beam((r * .14 * cos(a), w * .1, r * .14 * sin(a)), (r * .66 * cos(a), w * .45, r * .66 * sin(a)), r * .1, w * .28, r * .012), slot=2)
    m.join(cylinder(r * .2, w * 1.5, 24, bevel=r * .03), (0, -w * .75, 0), slot=2)
    m.join(bolt_ring(6, r * .13, r * .026), (0, w * .75, 0), slot=2)
    return m.bend(lambda x, y, z: (y, -x, z))


# ---- Ground --------------------------------------------------------------
def crater_field(craters):
    """Height function for (x, z, radius, depth) craters with raised rims."""
    def f(x, z):
        h = 0.0
        for cx, cz, r, d in craters:
            q = hypot(x - cx, z - cz) / r
            if q > 2.4: continue
            if q < 1: h += d * (q * q * 1.25 - 1) if q < .894 else d * lerp(0, .28, smoothstep(.894, 1, q))
            else: h += d * .28 * exp(-(q - 1) * 3.2)
        return h
    return f


def fan(function, near, far, half_near, half_far, nx=80, nz=90, power=2.2, slot=None):
    """Ground that is fine near the camera and coarse far away. z runs from `near` down to `far`."""
    m = Mesh()
    rows = []
    for j in range(nz + 1):
        t = (j / nz) ** power
        z, w = lerp(near, far, t), lerp(half_near, half_far, t)
        rows.append([(x, function(x, z), z) for x in (w * (2 * i / nx - 1) for i in range(nx + 1))])
    m.grid(rows)
    if slot:
        for k, f in enumerate(m.faces):
            c = mul(add(m.points[f[0]], m.points[f[2]]), .5)
            m.slots[k] = slot(c[0], c[1], c[2], 1 - abs(m.normal(f)[1]))
    return m


def stones(s, name, materials, spots, shapes=3, detail=10, seed=1, squash=.65, rough=.4, levels=2):
    """Boulders that share a few meshes. Spots are (x, y, z, size)."""
    rng = random.Random(seed)
    for i, (x, y, z, size) in enumerate(spots):
        rot = (rng.uniform(-15, 15), rng.uniform(0, 360), rng.uniform(-15, 15))
        at = (x, y + size * squash * .35, z)
        if i < shapes:
            s.mesh(f"{name}{i + 1}", rock(1, seed + i, detail, rough, squash), materials, at, rot, size)
            if levels:
                s.modifier(f"{name}{i + 1}", "subdivide", levels=levels)
                s.modifier(f"{name}{i + 1}", "displace", strength=.16, noiseScale=2.6, octaves=6, seed=seed + i)
        else:
            s.instance(f"{name}{i % shapes + 1}", f"{name}{i + 1}", at, rot, size)


# ---- Cloth ---------------------------------------------------------------
def sail(top, bottom, height, billow=0.6, nx=20, ny=14, seed=1, cloths=6):
    """A square sail that hangs from Y = 0 and swells toward +Z. Slots: 0 cloth, 1 bolt rope and reef points."""
    m = Mesh()
    def at(u, v):
        w = lerp(top, bottom, v) / 2
        swell = billow * (sin(pi * u) ** .75) * sin(pi * min(1, .16 + v * .74)) ** .9
        fold = .018 * height * (sin(u * 23 + 3 * v + seed) * (1 - v) ** 2 + .7 * sin(u * 9 + v * 11 + seed) * v * .4)
        pull = .06 * height * sin(pi * u) * v
        gather = .012 * height * abs(sin(pi * u * 6)) * (1 - v) ** 4
        return ((2 * u - 1) * w * (1 - .04 * sin(pi * v)), -height * v + pull * v - gather, swell + fold)
    rows = [[at(i / nx, j / ny) for i in range(nx + 1)] for j in range(ny + 1)]
    m.grid(rows, flip=True)
    edge = [at(i / nx, 1) for i in range(nx + 1)]
    r = height * .008
    m.join(tube(edge, r, 5), slot=1)
    for u in (0, 1): m.join(tube([at(u, j / ny) for j in range(ny + 1)], r, 5), slot=1)
    for c in range(1, cloths):
        m.join(tube([add(at(c / cloths, j / ny), (0, 0, r * .2)) for j in range(ny + 1)], r * .4, 3, caps=False), slot=0)
    for i in range(1, 2 * cloths):
        p = at(i / (2 * cloths), .3)
        m.join(tube([add(p, (0, 0, r)), add(p, (0, -height * .07, r * 2.5))], r * .45, 4), slot=1)
    return m


def ratlines(foot_a, foot_b, head, count=14, radius=0.012, ropes=4):
    """Rigging that climbs from a rail to a mast head, with rungs."""
    m = Mesh()
    lines = [(mix(foot_a, foot_b, i / (ropes - 1)), add(head, mul(sub(mix(foot_a, foot_b, i / (ropes - 1)), head), .03))) for i in range(ropes)]
    for a, b in lines: m.join(tube([a, b], radius, 5))
    for k in range(1, count):
        t = .96 * k / count
        m.join(tube([mix(a, b, t) for a, b in lines], radius * .6, 4))
    return m


# ---- Spacecraft ----------------------------------------------------------
def solar_wing(length_x, width, panels=3, cells=(4, 6)):
    """One wing that starts at X = 0 and lies in the XY plane. Slots: 0 cells, 1 frame, 2 silver grid."""
    m = Mesh()
    m.join(tube([(0, 0, 0), (length_x, 0, 0)], width * .018, 8), slot=1)
    root = length_x * .1
    p = (length_x - root) / panels
    for k in range(panels):
        x0, w = root + k * p, p * .94
        m.join(box(w, width, width * .02, width * .004, 1), (x0 + w / 2, -width / 2, 0), slot=1)
        cw, ch = (w - width * .05) / cells[0], (width * .95) / cells[1]
        for i in range(cells[0]):
            for j in range(cells[1]):
                c = box(cw * .93, ch * .93, width * .004)
                for side in (1, -1):
                    m.join(c, (x0 + width * .025 + (i + .5) * cw, -width * .475 + j * ch + ch * .035, side * width * .0115), slot=0)
        for j in (.33, .66):
            m.join(box(w * .96, width * .005, width * .003), (x0 + w / 2, -width / 2 + width * j, width * .0145), slot=2)
        if k: m.join(cylinder(width * .02, width * .09, 10), (x0 - p * .03, -width * .3, 0), slot=2).join(cylinder(width * .02, width * .09, 10), (x0 - p * .03, width * .21, 0), slot=2)
    return m


def foil_box(w, h, d, seed=1, n=10, crumple=0.02):
    """A box wrapped in crinkled foil, centred on the origin."""
    m = Mesh()
    rng = random.Random(seed)
    def side(origin, a, b):
        rows = []
        for j in range(n + 1):
            row = []
            for i in range(n + 1):
                edge = min(i, j, n - i, n - j) == 0
                p = add(origin, add(mul(a, i / n), mul(b, j / n)))
                out = unit(cross(a, b))
                row.append(add(p, mul(out, 0 if edge else rng.uniform(-.2, 1) * crumple)))
            rows.append(row)
        ids = [[m.point(p) for p in r] for r in rows]
        for r, q in zip(ids, ids[1:]):
            for i in range(n):
                if (i + rng.randrange(2)) % 2:
                    m.face((r[i], r[i+1], q[i+1])); m.face((r[i], q[i+1], q[i]))
                else:
                    m.face((r[i], r[i+1], q[i])); m.face((r[i+1], q[i+1], q[i]))
    x, y, z = w / 2, h / 2, d / 2
    side((-x, -y, z), (w, 0, 0), (0, h, 0)); side((x, -y, -z), (-w, 0, 0), (0, h, 0))
    side((x, -y, z), (0, 0, -d), (0, h, 0)); side((-x, -y, -z), (0, 0, d), (0, h, 0))
    side((-x, y, z), (w, 0, 0), (0, 0, -d)); side((-x, -y, -z), (w, 0, 0), (0, 0, d))
    return m


def satellite(s, name, at, rot, scale, foil, cells, metal, dark, white, antenna=None):
    """A relay satellite about 1.8 m tall with foil sides, solar wings, a dish and thrusters."""
    g = Group(s, at, rot, scale)
    m = foil_box(1.1, 1.5, 1.0, 5, 7, .04)
    for y in (-.75, .75): m.join(box(1.16, .06, 1.06, .012, 1), (0, y - .03, 0), slot=1)
    for x in (-1, 1):
        for z in (-1, 1): m.join(box(.05, 1.5, .05, .01, 1), (x * .555, -.75, z * .505), slot=1)
    m.join(box(.5, .4, .06, .012, 1), (0, -.55, .5), slot=1)
    for i in range(7): m.join(box(.44, .022, .05), (0, -.51 + i * .05, .53), slot=2)
    for x in (-.4, .4): m.join(sphere(.09, 16, 8), (x, .3, .52), slot=1)
    m.join(cylinder(.13, .3, 24, .1, .01), (.3, .75, -.2), slot=2).join(cylinder(.1, .02, 24), (.3, 1.04, -.2), slot=1)
    m.join(lathe([(.05, 0), (.07, -.08), (.13, -.2), (.19, -.36), (.175, -.36), (.11, -.18), (.04, -.06)][::-1], 32, 2), (0, -.78, 0))
    for x in (-1, 1):
        for z in (-1, 1): m.join(lathe([(.045, -.12), (.02, 0), (0, 0)], 12, 2), (x * .45, -.78, z * .4))
    m.join(bent([(-.3, .75, 0), (-.3, 1.0, 0), (-.3, 1.0, .5)], .03, .15, 5, 8), slot=1)
    m.join(bar((-.45, .75, -.35), (-.45, 1.75, -.35), .012, 6), slot=1).join(sphere(.035, 12, 8), (-.45, 1.75, -.35), slot=3)
    for y in (1.0, 1.25, 1.5): m.join(bar((-.62, y, -.35), (-.28, y, -.35), .008, 5), slot=1)
    g.mesh(name, m, [foil, metal, dark, white])
    if antenna: g.copy(antenna, name + "Dish", (-.3, 1.0, .56), (62, 0, 0), .77)
    else: g.mesh(name + "Dish", dish(.62, ribs=12, sides=40), [white, metal], (-.3, 1.0, .56), (62, 0, 0))
    g.mesh(name + "Wing", solar_wing(3.0, 1.15), [cells, metal, white], (.56, 0, 0))
    g.copy(name + "Wing", name + "Wing2", (-.56, 0, 0), (0, 0, 180))
    return g


def geodesic(radius, level=2, low=-0.02):
    """Corner points and edges of a half icosphere that stands on Y = 0."""
    t = (1 + sqrt(5)) / 2
    points = [unit(p) for p in ((-1,t,0),(1,t,0),(-1,-t,0),(1,-t,0),(0,-1,t),(0,1,t),(0,-1,-t),(0,1,-t),(t,0,-1),(t,0,1),(-t,0,-1),(-t,0,1))]
    faces = [(0,11,5),(0,5,1),(0,1,7),(0,7,10),(0,10,11),(1,5,9),(5,11,4),(11,10,2),(10,7,6),(7,1,8),(3,9,4),(3,4,2),(3,2,6),(3,6,8),(3,8,9),(4,9,5),(2,4,11),(6,2,10),(8,6,7),(9,8,1)]
    for _ in range(level):
        made, out = {}, []
        def half(a, b):
            k = (min(a, b), max(a, b))
            if k not in made:
                made[k] = len(points)
                points.append(unit(mix(points[a], points[b], .5)))
            return made[k]
        for a, b, c in faces:
            x, y, z = half(a, b), half(b, c), half(c, a)
            out += [(a, x, z), (b, y, x), (c, z, y), (x, y, z)]
        faces = out
    keep = [f for f in faces if sum(points[i][1] for i in f) / 3 > low]
    used = {i for f in keep for i in f}
    count = {}
    for f in keep:
        for a, b in zip(f, f[1:] + f[:1]): count[(min(a, b), max(a, b))] = count.get((min(a, b), max(a, b)), 0) + 1
    rim = {i for e, n in count.items() if n == 1 for i in e}
    def p(i):
        q = points[i]
        if i in rim:
            h = hypot(q[0], q[2])
            return (q[0] / h * radius, 0.0, q[2] / h * radius)
        return mul(q, radius)
    return {i: p(i) for i in used}, list(count), keep


# ---- Towers --------------------------------------------------------------
def deco_side(width, height, bays, floors, depth=0.25, seed=1, lit=0.45):
    """One side of a tower section, facing +Z with its wall at Z = 0. Slots: 0 stone, 1 lit window, 2 dark window, 3 metal."""
    rng = random.Random(seed)
    m = Mesh()
    bay, floor_ = width / bays, height / floors
    for i in range(bays + 1):
        wide = i in (0, bays) or i % 3 == 0
        w = bay * (.42 if wide else .24)
        d = depth * (1 if wide else .7)
        m.join(box(w, height, d, bay * .03, 1), (-width / 2 + i * bay, 0, 0))
    def quad(x, y, w, h, z, slot):
        m.face([m.point(p) for p in ((x, y, z), (x + w, y, z), (x + w, y + h, z), (x, y + h, z))], slot)
    for j in range(floors):
        y = j * floor_
        for i in range(bays):
            x = -width / 2 + i * bay
            quad(x, y, bay, floor_ * .34, depth * .28, 0 if j % 4 else 3)
            m.face([m.point(p) for p in ((x, y + floor_ * .34, depth * .28), (x + bay, y + floor_ * .34, depth * .28), (x + bay, y + floor_ * .34, 0), (x, y + floor_ * .34, 0))], 0)
            quad(x, y + floor_ * .34, bay, floor_ * .66, .012, 1 if rng.random() < lit else 2)
            quad(x + bay * .475, y + floor_ * .34, bay * .05, floor_ * .66, .05, 3)
            quad(x, y + floor_ * .7, bay, floor_ * .03, .045, 3)
    return m


def setback(width, height, depth=0.2):
    """A stepped parapet for the top of a square section, on Y = 0. Slots: 0 stone, 3 metal."""
    m = Mesh()
    m.join(box(width + depth * 2.6, height * .3, width + depth * 2.6, height * .04, 1))
    m.join(box(width + depth * 1.8, height * .3, width + depth * 1.8, height * .04, 1), (0, height * .3, 0), slot=3)
    m.join(box(width + depth * 2.2, height * .4, width + depth * 2.2, height * .04, 1), (0, height * .6, 0))
    n = 7
    for p, a in around(4, width / 2 + depth * 1.05):
        for i in range(n):
            t = i / (n - 1) * 2 - 1
            h = height * (1.4 - .9 * abs(t))
            q = rotate((t * width * .46, 0, 0), (0, a, 0))
            m.join(box(width * .07, h, depth * .5, height * .03, 1), (p[0] + q[0], height * .9, p[2] + q[2]), (0, a, 0))
    return m


def loops(rows, n=48, slot=None, smooth=True):
    """A closed solid through (z, half width, half height, centre x, centre y, squareness) rings, listed along its skin."""
    m = Mesh()
    pts = [[(cx + w * spow(cos(tau * i / n), 2 / q), cy + h * spow(sin(tau * i / n), 2 / q), z) for i in range(n)] for z, w, h, cx, cy, q in rows]
    ids = m.grid(pts, True, 0, smooth, False)
    if slot:
        for k in range(len(m.faces)): m.slots[k] = slot[k // n]
    m.face(ids[0][::-1], slot[0] if slot else 0)
    m.face(ids[-1], slot[-1] if slot else 0)
    return m


def wing(root, tip, thick=0.1, crank=None):
    """A wing surface(u, v). root and tip are (x, y, leading z, trailing z). u starts at the trailing edge and runs
    forward over the top. crank is a (v, leading z, trailing z) bend in the plan."""
    stations = [(0, root[2], root[3])] + ([crank] if crank else []) + [(1, tip[2], tip[3])]
    def plan(v):
        for a, b in zip(stations, stations[1:]):
            if v <= b[0]:
                t = clamp((v - a[0]) / (b[0] - a[0]))
                return lerp(a[1], b[1], t), lerp(a[2], b[2], t)
        return stations[-1][1:]
    def f(u, v):
        front, back = plan(v)
        c = tau * u
        q = (1 - cos(c)) / 2
        q = 1 - q
        t = thick * lerp(1, .35, v) * (.2969 * sqrt(max(q, 0)) - .126 * q - .3516 * q * q + .2843 * q ** 3 - .0955 * q ** 4) * 5 + .002
        return (lerp(root[0], tip[0], v), lerp(root[1], tip[1], v) + (t if sin(c) > 0 else -t * .8), lerp(front, back, q))
    return f


def chord_u(q):
    """The u on top of a wing() at a fraction of the chord, 0 at the leading edge."""
    return acos(clamp(2 * q - 1, -1, 1)) / tau


# ---- People and vehicles -------------------------------------------------
def astronaut(left_hand=(-.42, .95, .22), right_hand=(.40, .92, .28), stride=0.16):
    """A suited astronaut 1.95 m tall who faces +Z. Slots: 0 suit, 1 grey trim, 2 visor, 3 coloured band, 4 dark sole."""
    m = Mesh()
    def limb(points, radii, folds, slot=0):
        path, sizes = [], []
        for (a, ra), (b, rb) in zip(zip(points, radii), zip(points[1:], radii[1:])):
            for i in range(folds):
                t = i / folds
                path.append(mix(a, b, t))
                sizes.append(lerp(ra, rb, t) * (1.05 if i % 2 else .96))
        m.join(tube(path + [points[-1]], sizes + [radii[-1]], 12, slot))
    for x, z in ((-1, -stride), (1, stride)):
        hip, knee, foot = (x * .115, .98, 0), (x * .145, .55, z * .6 + .05), (x * .15, .16, z)
        limb([hip, knee, foot], [.135, .115, .105], 9)
        m.join(torus(.112, .016, 20, 6), foot, slot=1)
        boot = loops([(-.12, .062, .06, 0, .07, 3), (-.08, .078, .075, 0, .08, 3), (.02, .078, .072, 0, .075, 3), (.12, .075, .05, 0, .055, 3), (.17, .05, .034, 0, .04, 3)], 20)
        m.join(boot, (foot[0], 0.02, z), slot=1).join(box(.165, .028, .31, .008, 1), (foot[0], 0, z + .025), slot=4)
        m.join(box(.12, .13, .02, .02, 1), (knee[0], .5, knee[2] + .105), slot=1)
    torso = [(0, 0), (.15, 0), (.195, .05), (.205, .16), (.20, .28), (.215, .40), (.20, .50), (.13, .56), (0, .57)]
    m.join(lathe(torso, 32, 0, crease=70), (0, .93, 0), scale=(1.12, 1, .82))
    m.join(torus(.205, .018, 32, 8), (0, 1.02, 0), scale=(1.12, 1, .84), slot=1)
    for x, hand in ((-1, left_hand), (1, right_hand)):
        shoulder = (x * .225, 1.40, 0)
        half = mix(shoulder, hand, .5)
        elbow = (half[0] + x * .09, half[1] - .05, half[2] - .07)
        limb([shoulder, elbow, hand], [.10, .083, .068], 8)
        m.join(sphere(.105, 16, 10), shoulder)
        t = unit(sub(hand, elbow))
        m.join(tube([sub(hand, mul(t, .012)), add(hand, mul(t, .012))], .076, 18), slot=1)
        m.join(tube([mix(shoulder, elbow, .55), mix(shoulder, elbow, .72)], .103, 18), slot=3)
        m.join(sphere(.066, 14, 10), add(hand, mul(t, .07)), scale=(.85, 1, 1.05), slot=1)
        u, v = frame(t)
        for k in range(4):
            p = add(add(hand, mul(t, .11)), mul(u, (k - 1.5) * .03))
            m.join(tube([p, add(p, mul(t, .045)), add(p, add(mul(t, .06), (0, -.03, .02)))], .015, 6), slot=1)
    m.join(torus(.135, .022, 32, 8), (0, 1.50, .01), slot=1)
    m.join(sphere(.172, 24, 14), (0, 1.655, .01))
    visor = Mesh()
    f = lambda u, v: (.181 * sin((u - .5) * 2.5) * cos((v - .5) * 1.75), .181 * sin((v - .5) * 1.75), .181 * cos((u - .5) * 2.5) * cos((v - .5) * 1.75))
    visor.grid([[f(i / 14, j / 9) for i in range(15)] for j in range(10)])
    m.join(visor, (0, 1.65, .018), slot=2)
    m.join(tube([add(mul(f(u, v), 1.0), (0, 1.65, .018)) for u, v in [(i / 12, 0) for i in range(12)] + [(1, i / 8) for i in range(8)] + [(1 - i / 12, 1) for i in range(12)] + [(0, 1 - i / 8) for i in range(8)]], .012, 6, closed=True), slot=1)
    m.join(box(.42, .62, .20, .045, 2), (0, .98, -.27)).join(box(.36, .12, .16, .02, 1), (0, 1.60, -.25))
    m.join(box(.3, .03, .012, .003, 1), (0, 1.3, -.375), slot=3).join(box(.2, .2, .012, .004, 1), (0, 1.04, -.375), slot=1)
    m.join(box(.24, .15, .08, .015, 1), (0, 1.17, .185), slot=1)
    for i in range(4): m.join(cylinder(.013, .012, 10), (-.08 + i * .05, 1.27, .225), (90, 0, 0), slot=3 if i == 1 else 0)
    for x in (-1, 1): m.join(bent([(x * .07, 1.2, .22), (x * .16, 1.1, .27), (x * .24, 1.2, .1), (x * .19, 1.25, -.2)], .014, .1, 5, 8), slot=1)
    return m


def lunar_rover(s, name, at, rot, frame_, wheel_, tread, foil, white, orange, seat, light, dark, antenna):
    """A two-seat open rover, about 3.1 m long, that faces +Z. `antenna` is a dish of radius 0.62 to copy; the rest are materials."""
    g = Group(s, at, rot)
    m = Mesh()
    for x in (-.42, .42): m.join(beam((x, .56, -1.45), (x, .56, 1.45), .06, .07, .008), slot=0)
    for z in (-1.42, -.85, -.3, .3, .85, 1.42): m.join(beam((-.62, .56, z), (.62, .56, z), .05, .06, .008), slot=0)
    for x in (-.62, .62): m.join(beam((x, .56, -.85), (x, .56, .85), .045, .05, .006), slot=0)
    for i in range(9): m.join(box(1.18, .018, .165, .004, 1), (0, .595, -.72 + i * .18), slot=1)
    m.join(foil_box(1.12, .24, .5, 3, 8, .02), (0, .72, 1.16), slot=2)
    m.join(box(1.16, .02, .54, .006, 1), (0, .845, 1.16), slot=1)
    m.join(foil_box(1.14, .34, .5, 7, 8, .02), (0, .78, -1.17), slot=2)
    for x in (-1, 1):
        for z in (-1, 1):
            for y in (.44, .56): m.join(beam((x * .42, y, z * 1.14 - .12), (x * .78, y - .06, z * 1.14), .035, .03, .005), slot=0).join(beam((x * .42, y, z * 1.14 + .12), (x * .78, y - .06, z * 1.14), .035, .03, .005), slot=0)
            m.join(tube([(x * .50, .66, z * 1.14), (x * .74, .42, z * 1.14)], .03, 12), slot=4)
            m.join(cylinder(.085, .1, 20, bevel=.01), (x * .74, .41, z * 1.14), (0, 0, 90), slot=0)
            rows = [[(x * .93 + (i / 6 - .5) * .32, .41 + .50 * sin(a) - .05 * abs(i / 3 - 1) ** 3, z * 1.14 + .50 * cos(a)) for i in range(7)]
                    for a in (pi * (.12 + .72 * j / 14) for j in range(15))]
            m.grid(rows, slot=3)
            m.grid([[mix(p, (p[0], .41, z * 1.14), .035) for p in r] for r in rows], slot=3, flip=True)
            m.join(beam((x * .66, .60, z * 1.14), (x * .80, .87, z * 1.14), .025, .025), slot=0)
    for x in (-.33, .33):
        for dx in (-.21, .21):
            m.join(bent([(x + dx, .61, .06), (x + dx, .90, .06), (x + dx, .90, -.38), (x + dx * .92, 1.42, -.54)], .017, .07, 4, 8), slot=0)
            m.join(bent([(x + dx, .61, -.40), (x + dx, .88, -.38)], .015, .02, 2, 8), slot=0)
        m.join(box(.42, .045, .46, .02, 2), (x, .895, -.16), slot=5).join(box(.40, .5, .04, .018, 2), (x, .93, -.41), (-16, 0, 0), slot=5)
        for k in range(4): m.join(box(.425, .05, .008, .002, 1), (x, .98 + k * .11, -.392 - .031 * k), (-16, 0, 0), slot=4)
        m.join(box(.30, .02, .22, .006, 1), (x, .64, .62), (-22, 0, 0), slot=4)
    m.join(tube([(0, .6, .5), (0, 1.12, .56)], .03, 12), slot=0).join(box(.42, .30, .09, .02, 2), (0, 1.06, .57), (-14, 0, 0), slot=1)
    for i in range(3): m.join(cylinder(.045, .012, 20), (-.12 + i * .12, 1.27, .475), (-104, 0, 0), slot=4)
    for i in range(8): m.join(box(.022, .03, .01), (-.15 + i * .043, 1.12, .505), (-14, 0, 0), slot=3 if i % 3 == 0 else 4)
    m.join(tube([(0, .9, .08), (0, 1.04, .12)], .014, 8), slot=4).join(tube([(-.06, 1.04, .12), (.06, 1.04, .12)], .02, 10), slot=4)
    m.join(tube([(-.5, .84, 1.28), (-.5, 1.42, 1.28)], .018, 8), slot=0).join(foil_box(.17, .16, .28, 4, 4, .008), (-.5, 1.5, 1.28), slot=2)
    m.join(cylinder(.05, .10, 20, .055), (-.5, 1.5, 1.42), (90, 0, 0), slot=4)
    m.join(tube([(.48, .84, 1.28), (.48, 1.85, 1.28)], .02, 8), slot=0)
    m.join(tube([(.60, .6, .75), (.60, 1.5, .75)], .012, 6), slot=0).join(cylinder(.035, .16, 14, .02), (.60, 1.5, .75), slot=1)
    for x in (-.4, .4):
        m.join(box(.2, .08, .07, .015, 1), (x, .66, 1.46), slot=4).join(box(.17, .05, .02, .008, 1), (x, .675, 1.492), slot=6)
    for x in (-.55, .55): m.join(tube([(x, .95, -1.3), (x, 1.45, -1.3)], .016, 8), slot=0)
    for y in (1.12, 1.42): m.join(tube([(-.55, y, -1.3), (.55, y, -1.3)], .016, 8), slot=0)
    for i, (x, tall) in enumerate(((-.4, 1.62), (-.28, 1.55), (.38, 1.66))):
        m.join(tube([(x, .97, -1.35), (x, tall, -1.35)], .012, 6), slot=0)
        m.join(box(.13, .05, .04, .008, 1) if i % 2 else cylinder(.05, .09, 12, .035), (x, tall, -1.35), slot=0)
    for x in (-.05, .16): m.join(box(.18, .24, .14, .03, 2), (x, 1.0, -1.38), slot=1)
    m.join(bent([(.3, .84, 1.0), (.3, .9, .85), (.05, .62, .6)], .012, .1, 4, 6), slot=4)
    g.mesh(name, m, [frame_, white, foil, orange, dark, seat, light])
    g.copy(antenna, name + "Antenna", (.48, 1.88, 1.28), (38, 24, 0), .74)
    first = None
    for x in (-1, 1):
        for z in (-1, 1):
            n = f"{name}Wheel{1 + (x > 0) + 2 * (z < 0)}"
            place = ((x * .93, .41, z * 1.14), (0, 0 if x > 0 else 180, 0))
            if first: g.copy(first, n, *place)
            else: first = g.mesh(n, wheel(.41, .24, 22, 10), [wheel_, tread, frame_], *place)
    return g


def track(path, ground, width=0.24, step=0.045, lift=0.012):
    """A tread print with pushed-up edges that follows (x, z) points over the ground."""
    m, line = Mesh(), []
    for a, b in zip(path, path[1:]):
        n = max(1, round(hypot(b[0] - a[0], b[1] - a[1]) / step))
        line += [(lerp(a[0], b[0], i / n), lerp(a[1], b[1], i / n)) for i in range(n)]
    rows = []
    for i, (x, z) in enumerate(line):
        a, b = line[max(0, i - 1)], line[min(len(line) - 1, i + 1)]
        l = hypot(b[0] - a[0], b[1] - a[1]) or 1
        sx, sz = -(b[1] - a[1]) / l, (b[0] - a[0]) / l
        row = []
        for k, (t, h) in enumerate(((-.75, -.03), (-.58, .035), (-.46, .004), (-.22, 0), (0, .002), (.22, 0), (.46, .004), (.58, .035), (.75, -.03))):
            q = (x + sx * t * width * 1.1, z + sz * t * width * 1.1)
            chevron = .016 if (i + abs(k - 4)) % 4 < 2 and 1 < k < 7 else 0
            row.append((q[0], ground(*q) + lift + h + chevron, q[1]))
        rows.append(row)
    a, b, c = rows[0][0], rows[0][1], rows[1][0]
    up = (b[2] - a[2]) * (c[0] - a[0]) - (b[0] - a[0]) * (c[2] - a[2])
    m.grid(rows, flip=up < 0)
    return m


def boot_print():
    """A ribbed boot print, 0.32 m long."""
    m = Mesh()
    rows = [[(x * (.062 + .012 * sin(pi * t)), (.012 if j % 2 else 0) if abs(x) < .9 else .02, (t - .5) * .31) for x in (-1.25, -1, -.4, .4, 1, 1.25)] for j, t in enumerate(i / 14 for i in range(15))]
    return m.grid(rows, flip=True) and m


def aim(m, a, b, front=(0, 0, 1)):
    """Lay a mesh that was built along +Y from the origin on the line from a to b, with its +Z side toward `front`."""
    d = unit(sub(b, a))
    side = unit(cross(d, front))
    ahead = cross(side, d)
    return m.bend(lambda x, y, z: add(a, add(mul(side, x), add(mul(d, y), mul(ahead, z)))))


def armor(w, h, d, bevel=0.03, top=1.0, lean=0.0, slot=0, steps=1):
    """A bevelled plate block that narrows to `top` and leans toward +Z."""
    return kit.box(w, h, d, bevel, steps, slot).bend(lambda x, y, z: (x * lerp(1, top, y / h), y, z * lerp(1, top, y / h) + lean * y / h))


def joint(radius, width, slot=0, cap=1):
    """A turning joint with its axle on X, centred, with bolted end caps."""
    m = cylinder(radius, width, 24, bevel=radius * .1, slot=slot)
    for y, turn in ((width, 0), (0, 180)):
        m.join(cylinder(radius * .72, width * .07, 18, bevel=radius * .04), (0, y, 0), (turn, 0, 0), slot=cap)
        m.join(bolt_ring(6, radius * .55, radius * .08), (0, y + width * .07 * (1 if turn == 0 else -1), 0), (turn, 0, 0), slot=slot)
        m.join(cylinder(radius * .28, width * .13, 6, bevel=radius * .03), (0, y, 0), (turn, 0, 0), slot=slot)
    return m.bend(lambda x, y, z: (y - width / 2, -x, z))


def piston(a, b, radius, slot=0, bright=1):
    """A hydraulic cylinder from a to b."""
    middle = mix(a, b, .58)
    m = tube([a, middle], radius, 12, slot).join(tube([middle, b], radius * .55, 8), slot=bright)
    m.join(tube([mix(a, b, .54), mix(a, b, .60)], radius * 1.22, 12), slot=slot)
    for p in (a, b): m.join(sphere(radius * 1.15, 8, 5), p, slot=slot)
    return m


def mesa(seed=1, height=1.0, n=80, layers=22, stretch=1.6):
    """A layered butte about 2 across with rubble at its foot. Slots: 0 pale rock, 1 dark rock, 2 sand."""
    rng = random.Random(seed)
    m, rows, kinds = Mesh(), [], []
    def ring(y, size, rough):
        row = []
        for i in range(n):
            a = tau * i / n
            c, s_ = cos(a), sin(a)
            r = size * (1 + .34 * fbm(c * 1.3 + seed, s_ * 1.3, 0, 3, seed) + .16 * rough * fbm(c * 5, s_ * 5, y * .8, 4, seed + 7) + .06 * rough * abs(noise(c * 14, s_ * 14, y * 2, seed)))
            row.append((r * c * stretch, y + .018 * height * noise(c * 4, s_ * 4, 0, seed + 3) * (y > .02), r * s_))
        return row
    for t, r in ((-.05, 1.62), (.06, 1.36), (.16, 1.18), (.27, 1.05)):
        rows.append(ring(t * height, r, .5)); kinds.append(2)
    y, r = .27, .98
    for k in range(layers):
        step = rng.uniform(.4, 1.6) * .70 / layers
        out = rng.uniform(-.035, .035)
        rows.append(ring(y * height, r + out, 1)); kinds.append(rng.randrange(2))
        y += step
        rows.append(ring(y * height, r + out - .008, 1)); kinds.append(rng.randrange(2) if rng.random() < .4 else 2 if rng.random() < .15 else 0)
        r -= rng.choice((.004, .006, .01, .05))
    for t in (.7, .35): rows.append(ring(y * height + .01, r * t, .3)); kinds.append(2)
    m.grid(rows, True, flip=True)
    for k in range(len(m.faces)): m.slots[k] = kinds[k // n + 1]
    top = m.point((0, y * height + .012, 0))
    base = (len(rows) - 1) * n
    for i in range(n): m.face((base + (i + 1) % n, base + i, top), 2, True)
    return m


# ---- Observatory ---------------------------------------------------------
def band(radius, width, thick, ticks=0, sides=72, slot=0, mark=1):
    """A flat metal ring around Y, centred, with engraved marks on both faces and the outer edge."""
    w, t = width / 2, thick / 2
    m = lathe([(radius - w, t * .7), (radius - w, -t * .7), (radius - w * .8, -t), (radius + w * .8, -t), (radius + w, -t * .7), (radius + w, t * .7), (radius + w * .8, t), (radius - w * .8, t), (radius - w, t * .7)], sides, slot, crease=30)
    for i in range(ticks):
        a = 360 * i / ticks
        long = .8 if i % 6 == 0 else .4
        m.join(kit.box(width * .035, thick * 1.08, width * long), rotate((0, -t * 1.08, radius + w * (.9 - long)), (0, a, 0)), (0, a, 0), slot=mark)
    return m


def slit_dome(radius, sectors=24, half=0.42, courses=(0, .13, .30, .48, .66, .84, 1), lift=0.03):
    """A ribbed observatory dome on Y = 0 whose slit opens toward +X, from the wall to the top.
    Slots: 0 copper, 1 dark copper, 2 brass, 3 inside."""
    f = lambda u, v: (radius * cos(pi / 2 * v) * cos(tau * u), radius * sin(pi / 2 * v), radius * cos(pi / 2 * v) * sin(tau * u))
    us = [i / sectors for i in range(sectors + 1)]
    m = plates(f, us, courses, (0, 0, 0), lift, .02, 3, 2, slot=lambda a, b: 1 if (a * 5 + b * 3) % 7 == 0 else 0)
    inner = Mesh()
    inner.grid([[mul(f(i / 32, j / 9), .985) for i in range(32)] for j in range(10)], True, 3, True, False)
    shell = Mesh()
    shell.grid([[mul(f(i / 32, j / 9), .998) for i in range(32)] for j in range(10)], True, 1, True, True)
    m.join(inner).join(shell)
    for u in us[:-1]:
        if u in (0, 1): continue
        m.join(tube([mul(f(u, i / 8 * .97), 1 + lift / radius) for i in range(9)], radius * .012, 5), slot=2)
    def open_slit(x, y, z):
        if x < 0 or abs(z) >= half: return (x, y, z)
        r = length((x, y, z))
        side = half if z > 0 else -half
        k = sqrt(max(0, r * r - half * half)) / max(1e-9, hypot(x, y))
        return (x * k, y * k, side)
    keep = [i for i, face in enumerate(m.faces) if not all(m.points[p][0] > .02 and abs(m.points[p][2]) < half * .999 for p in face)]
    m.faces, m.slots, m.smooth = ([values[i] for i in keep] for values in (m.faces, m.slots, m.smooth))
    m.bend(open_slit)
    # Rails that carry the shutters, a cross bar and the shutters drawn to each side
    flat = sqrt(radius * radius - half * half)
    for z in (-half, half):
        rail = [((flat + .05) * cos(pi / 2 * i / 24), (flat + .05) * sin(pi / 2 * i / 24), z) for i in range(25)]
        m.grid([[(p[0] * k, p[1] * k, z + dz) for p in rail] for k, dz in ((.955, -.035), (1.03, -.035), (1.03, .035), (.955, .035), (.955, -.035))], slot=2, smooth=False, flip=True)
        side = 1 if z > 0 else -1
        shutter = [[((flat + .13 - .05 * t) * cos(pi / 2 * (.06 + .88 * i / 16)), (flat + .13 - .05 * t) * sin(pi / 2 * (.06 + .88 * i / 16)), z + side * (.05 + .34 * t)) for i in range(17)] for t in (0, .5, 1)]
        m.grid(shutter, slot=0, flip=side < 0)
        m.grid([[mul(p, .985) for p in r] for r in shutter], slot=1, flip=side > 0)
        m.join(tube(shutter[0], .018, 6), slot=2).join(tube(shutter[2], .018, 6), slot=2)
    m.join(tube([(0, radius + .06, -half), (0, radius + .06, half)], .04, 10), slot=2)
    m.join(cylinder(.2, .10, 28, bevel=.02), (-.12, radius + .0, 0), slot=2).join(sphere(.10, 20, 12), (-.12, radius + .17, 0), slot=2)
    return m


def refractor(length_, radius):
    """A brass telescope along +Y, with its turning point at the origin. Slots: 0 brass, 1 dark tube, 2 lens, 3 steel."""
    r, a, b = radius, -length_ * .36, length_ * .64
    m = lathe([(0, a), (r * .55, a), (r * .60, a + .02), (r * .60, a + .20), (r * .86, a + .30), (r * .92, a + .32), (r * .92, b - .5), (r, b - .48), (r, b - .42),
               (r * 1.16, b - .38), (r * 1.18, b - .02), (r * 1.22, b), (r * 1.10, b), (r * 1.08, b - .20), (0, b - .20)], 32, 0, crease=20)
    m.join(lathe([(r * .935, a + .5), (r * .935, b - .62)], 32, 1))
    m.join(lathe([(0, b - .19), (r * 1.05, b - .195), (0, b - .15)], 32, 2, crease=180))
    for y in (a + .36, a + .52, -.22, .22, b - .64, b - .5): m.join(torus(r * .95, r * .06, 32, 7), (0, y, 0))
    m.join(cylinder(r * .34, .22, 24, bevel=.01), (0, a - .20, 0), slot=3).join(cylinder(r * .24, .12, 20, bevel=.008), (0, a - .30, 0), slot=1)
    for x in (-1, 1): m.join(cylinder(r * .16, .03, 20, bevel=.006), (x * r * .66, a - .04, 0), (0, 0, 90))
    m.join(lathe([(0, a + .1), (r * .16, a + .1), (r * .16, .55), (r * .22, .57), (r * .22, .72), (0, .70)], 20, 0, crease=30), (0, 0, r * 1.32))
    for y in (a + .4, .3): m.join(box(r * .1, .05, r * .5, .006), (0, y, r * 1.1), slot=3)
    return m


def baluster(height=0.62, radius=0.062):
    line = curve([(0, .95), (.08, .95), (.12, .55), (.18, .62), (.36, 1.0), (.55, .62), (.78, .42), (.86, .5), (.90, .9), (1, .95)])
    return lathe([(0, 0)] + [(radius * line(i / 13), height * i / 13) for i in range(14)] + [(0, height)], 14, crease=75)


def balustrade(radius, degrees, count=5, height=0.95):
    """A curved length of balustrade, centred on +Z of a circle around the origin, with a pier at its left end."""
    m = Mesh()
    span = degrees * pi / 180
    def arc(profile, slot=0, n=10):
        rows = [[(r * sin(a), y, r * cos(a)) for a in (span * (i / n - .5) for i in range(n + 1))] for r, y in profile + profile[:1]]
        for a, b in zip(rows, rows[1:]): m.grid([a, b], slot=slot, smooth=True, flip=False)
    arc([(radius - .11, .0), (radius - .11, .14), (radius + .11, .14), (radius + .11, .0)][::-1])
    h = height
    arc([(radius - .11, h - .12), (radius - .13, h - .09), (radius - .13, h - .03), (radius - .10, h), (radius + .10, h), (radius + .13, h - .03), (radius + .13, h - .09), (radius + .11, h - .12)][::-1])
    b = baluster(h - .25)
    for i in range(count):
        a = span * ((i + 1) / (count + 1) - .5)
        m.join(b, (radius * sin(a), .13, radius * cos(a)))
    a = -span / 2
    p, t = (radius * sin(a), 0, radius * cos(a)), (0, a * 180 / pi, 0)
    m.join(box(.32, h + .02, .32, .015), p, t).join(box(.38, .07, .38, .012), add(p, (0, h + .02, 0)), t).join(box(.36, .16, .36, .012), p, t)
    m.join(box(.2, h * .5, .012, .004), add(p, rotate((0, h * .28, -.162), t)), t)
    return m


# ---- Crags and sea -------------------------------------------------------
def cut(m, field, slot):
    """Give a material slot to the part of a mesh where field(point) is above zero. Faces on the border are split
    along it, so the edge is a smooth curve."""
    value = [field(p) or 1e-9 for p in m.points]
    new, middle = Mesh(), {}
    new.points = list(m.points)
    def crossing(a, b):
        key = (min(a, b), max(a, b))
        if key not in middle:
            t = clamp(value[key[0]] / (value[key[0]] - value[key[1]]), .12, .88)
            middle[key] = new.point(mix(m.points[key[0]], m.points[key[1]], t))
        return middle[key]
    for f, old, smooth in zip(m.faces, m.slots, m.smooth):
        up = [value[i] > 0 for i in f]
        if all(up) or not any(up):
            new.face(f, slot if up[0] else old, smooth)
            continue
        changes = sum(a != b for a, b in zip(up, up[1:] + up[:1]))
        for part in [f] if changes == 2 else [(f[0], a, b) for a, b in zip(f[1:], f[2:])]:
            sides = {True: [], False: []}
            for a, b in zip(part, part[1:] + part[:1]):
                here, there = value[a] > 0, value[b] > 0
                sides[here].append(a)
                if here != there:
                    c = crossing(a, b)
                    sides[here].append(c)
                    sides[there].append(c)
            for above, corners in sides.items():
                while len(corners) > 4:
                    new.face(corners[:3], slot if above else old, smooth)
                    corners = corners[:1] + corners[2:]
                if len(corners) > 2: new.face(corners, slot if above else old, smooth)
    m.points, m.faces, m.slots, m.smooth = new.points, new.faces, new.slots, new.smooth
    return m


def split_bent(m, limit=.985):
    """Split quads that are not nearly flat along their shorter diagonal, so that they can be subdivided."""
    new = Mesh()
    for f, slot, smooth in zip(m.faces, m.slots, m.smooth):
        if len(f) == 4:
            p = [m.points[i] for i in f]
            if length(sub(p[0], p[2])) > length(sub(p[1], p[3])): f = tuple(f[1:]) + (f[0],)
            if dot(m.normal(f[:3]), m.normal((f[0], f[2], f[3]))) < limit:
                new.face(f[:3], slot, smooth)
                new.face((f[0], f[2], f[3]), slot, smooth)
                continue
        new.face(f, slot, smooth)
    m.faces, m.slots, m.smooth = new.faces, new.slots, new.smooth
    return m


def height_at(m, x, z, default=0.0):
    """The highest point of a mesh above (x, z)."""
    best = default
    for f in m.faces:
        for a, b in zip(f[1:], f[2:]):
            p, q, r = m.points[f[0]], m.points[a], m.points[b]
            d = (q[2] - r[2]) * (p[0] - r[0]) + (r[0] - q[0]) * (p[2] - r[2])
            if abs(d) < 1e-9: continue
            u = ((q[2] - r[2]) * (x - r[0]) + (r[0] - q[0]) * (z - r[2])) / d
            v = ((r[2] - p[2]) * (x - r[0]) + (p[0] - r[0]) * (z - r[2])) / d
            if u >= 0 and v >= 0 and u + v <= 1: best = max(best, u * p[1] + v * q[1] + (1 - u - v) * r[1])
    return best


def crag(profile, seed=1, n=72, rough=0.35, stretch=(1, 1), ledges=0.0, slot=None, jag=2.2):
    """A rocky island from (height, radius) rings, listed from the water up. The last ring closes to a flat top.
    slot lists (material, field(height share, steepness, noise)): the material is used where the field is above zero."""
    m, rows = Mesh(), []
    top = profile[-1][0]
    for y, r in profile:
        row = []
        for i in range(n):
            a = tau * i / n
            c, s_ = cos(a), sin(a)
            k = 1 + rough * (.75 * fbm(c * 1.2 + seed, s_ * 1.2, y / max(.1, top) * .5, 3, seed) + .55 * (ridged(c * jag, s_ * jag, y / max(.1, top) * .8, 4, seed + 5) - .45))
            k += ledges * noise(y * 3.1, c * 1.5, s_ * 1.5, seed + 9)
            row.append((c * r * k * stretch[0], y + .06 * top * noise(c * 3, s_ * 3, y, seed + 2) * (0 < y < top), s_ * r * k * stretch[1]))
        rows.append(row)
    for k in (.66, .33): rows.append([(p[0] * k, top + .03 * top * noise(p[0], p[2], 0, seed), p[2] * k) for p in rows[len(profile) - 1]])
    m.grid(rows, True, flip=True)
    c = m.point((0, top, 0))
    b = (len(rows) - 1) * n
    for i in range(n): m.face((b + (i + 1) % n, b + i, c), 0, True)
    for number, field in slot or ():
        lean = {}
        for f in m.faces:
            normal = m.normal(f)
            for i in f: lean[m.points[i]] = add(lean.get(m.points[i], (0, 0, 0)), normal)
        cut(m, lambda p: field(p[1] / top, 1 - abs(unit(lean[p])[1]), noise(p[0] * 1.7, p[1] * 1.7, p[2] * 1.7, seed)), number)
    return split_bent(m)


def swell(height=0.05, size=1.5, seed=1):
    """Wave height for fan(): long swell with small chop on it."""
    f = 1 / size
    return lambda x, z: height * (.6 * sin((z * 1.0 + x * .35) * f * 1.6 + 1.8 * noise(x * f * .4, z * f * .4, 0, seed)) + 1.1 * fbm(x * f, z * f * 1.7, 0, 4, seed))


def leaded(f, nu, nv, inside=(0, 0, 0), jitter=0.32, gap=0.018, lift=0.006, tones=6, seed=1, pattern=None):
    """Irregular pieces of coloured glass on a closed surface. pattern(column, row, random) picks the colour."""
    rng = random.Random(seed)
    m = Mesh()
    move = [[(rng.uniform(-jitter, jitter), rng.uniform(-jitter, jitter) if 0 < j < nv else 0) for i in range(nu)] for j in range(nv + 1)]
    def corner(i, j):
        a, b = move[j][i % nu]
        return (i + a) / nu, (j + b) / nv
    for j in range(nv):
        for i in range(nu):
            q = [corner(i, j), corner(i + 1, j), corner(i + 1, j + 1), corner(i, j + 1)]
            cu, cv = sum(p[0] for p in q) / 4, sum(p[1] for p in q) / 4
            pts = [f(u, v) for u, v in q]
            c = mul((sum(p[0] for p in pts), sum(p[1] for p in pts), sum(p[2] for p in pts)), .25)
            n = surface_normal(f, cu, cv, inside)
            pts = [add(mix(p, c, min(.4, gap / max(1e-6, length(sub(p, c))))), mul(n, lift)) for p in pts]
            if dot(cross(sub(pts[1], pts[0]), sub(pts[3], pts[0])), n) < 0: pts = pts[::-1]
            m.face([m.point(p) for p in pts], pattern(i, j, rng) if pattern else rng.randrange(tones))
    return m


def solid(m, tolerance=1e-5):
    """Join points that share a place, so that every edge has two faces and the part can be 3D printed."""
    seen, new = {}, []
    for p in m.points: new.append(seen.setdefault(tuple(round(c / tolerance) for c in p), len(seen)))
    points = [None] * len(seen)
    for p, i in zip(m.points, new): points[i] = p
    m.points, m.faces = points, [tuple(new[i] for i in f) for f in m.faces]
    return m


def tight(profile, edge=0.004, crease=30):
    """Add points next to the corners of a lathe profile, so that its corners stay sharp when it is one smooth solid."""
    out = [profile[0]]
    for i in range(1, len(profile) - 1):
        a, b, c = profile[i - 1:i + 2]
        turn = atan2(c[1] - b[1], c[0] - b[0]) - atan2(b[1] - a[1], b[0] - a[0])
        la, lc = hypot(a[0] - b[0], a[1] - b[1]), hypot(c[0] - b[0], c[1] - b[1])
        sharp = abs((turn + pi) % tau - pi) > crease * pi / 180
        if sharp and la > edge * 3: out.append((lerp(b[0], a[0], edge / la), lerp(b[1], a[1], edge / la)))
        out.append(b)
        if sharp and lc > edge * 3: out.append((lerp(b[0], c[0], edge / lc), lerp(b[1], c[1], edge / lc)))
    return out + [profile[-1]]


def slim_column(height, radius, flutes=16, slot=0):
    """A fluted column that uses few faces. For columns that the camera does not come close to."""
    m, r, n = Mesh(), radius, flutes * 4
    rows = []
    for t, cut in ((0, 0), (.02, .09), (.35, .09), (.7, .09), (.97, .09), (.985, 0)):
        size = r * (1 - .15 * t ** 1.6)
        ring = [size * (1 - cut * (0, .75, 1, .75)[i % 4]) for i in range(n)]
        rows.append([(q * cos(tau * i / n), lerp(r * .8, height - r * 1.1, t), q * sin(tau * i / n)) for i, q in enumerate(ring)])
    m.grid(rows, True, slot, True, flip=True)
    m.join(box(r * 2.7, r * .28, r * 2.7, r * .04), slot=slot)
    m.join(lathe([(r * 1.2, r * .28), (r * 1.3, r * .38), (r * 1.2, r * .5), (r * 1.08, r * .56), (r * 1.14, r * .66), (r * 1.06, r * .8), (0, r * .8)], 40, slot, crease=50))
    y = height - r * 1.15
    m.join(lathe([(r * .85, y), (r * .95, y + r * .06), (r * .87, y + r * .14), (r * .92, y + r * .4), (r * 1.2, y + r * .75), (r * 1.22, y + r * .85), (0, y + r * .85)], 40, slot, crease=50))
    return m.join(box(r * 2.7, r * .3, r * 2.7, r * .04), (0, y + r * .85, 0), slot=slot)
