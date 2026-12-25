"""The dragon of EmberDragon: a body blended from muscles, a sculpted head, rows of scales, wings, claws and spines.

The dragon looks along +X with Y up. Its spine runs from the tip of the tail to the back of the skull.
Bodies are distance fields turned into quads. Scales are laid in rows around the spine and the legs.
"""
import json
import uuid
from core import b64
from kit import *
from scenes.parts_snowfox import blend, polygonize, gradient, srgb

TOWER = 3.8                       # radius of the tower that the tail winds around


# ---- Meshes with colors and picture places on their points --------------------
class Skin(Mesh):
    def __init__(self):
        super().__init__()
        self.colors, self.uv, self.now, self.at = [], [], (1, 1, 1), (0.0, 0.0)

    def point(self, p, color=None, uv=None):
        self.colors.append(color or self.now)
        self.uv.append(uv or self.at)
        return super().point(p)

    def join(self, other, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0, slot=None):
        super().join(other, at, rot, scale, slot)
        self.colors += getattr(other, "colors", None) or [self.now] * len(other.points)
        self.uv += getattr(other, "uv", None) or [self.at] * len(other.points)
        return self

    def tint(self, function):
        self.colors = [function(p, c) for p, c in zip(self.points, self.colors)]
        return self


def pieces(points, f):
    """A quad, or two triangles when it is bent. Slivers without area are left out."""
    def turn(a, b, c): return cross(sub(points[b], points[a]), sub(points[c], points[a]))
    if len(f) == 3: return [f] if length(turn(*f)) > 1e-9 else []
    if len(f) > 4: return [f]
    a, b, c, d = f
    first, second = (turn(a, b, c), turn(a, c, d)), (turn(b, c, d), turn(b, d, a))
    def score(pair): return dot(unit(pair[0]), unit(pair[1])) if min(map(length, pair)) > 1e-9 else -1
    one, two = score(first), score(second)
    if min(one, two) > .75: return [f]
    return [t for t in (((a, b, c), (a, c, d)) if one >= two else ((b, c, d), (b, d, a))) if length(turn(*t)) > 1e-9]


def relax(m, rounds=400, limit=.35):
    """Smooths only the places where four-sided faces fold, so they can be divided."""
    near = {}
    for f in m.faces:
        for a, b in zip(f, f[1:] + f[:1]): near.setdefault(a, set()).add(b); near.setdefault(b, set()).add(a)
    for _ in range(rounds):
        bad = set()
        for f in m.faces:
            if len(f) != 4: continue
            p = [m.points[i] for i in f]
            corner = [cross(sub(p[(i + 1) % 4], p[i]), sub(p[i - 1], p[i])) for i in range(4)]
            whole = unit(cross(sub(p[2], p[0]), sub(p[3], p[1])))
            if any(dot(unit(c), whole) < limit for c in corner if length(c) > 1e-12): bad.update(f)
        if not bad: break
        if _ % 4 == 3: bad |= {j for i in bad for j in near[i]}
        moved = {i: mul(tuple(map(sum, zip(*(m.points[j] for j in near[i])))), 1 / len(near[i])) for i in bad}
        for i, p in moved.items(): m.points[i] = mix(m.points[i], p, .5)
    return m


def put(s, name, m, materials, at=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1), box_uv=0.0):
    """Like Scene.mesh, but keeps colors and picture places. box_uv lays pictures straight on, that many to a meter."""
    if isinstance(materials, str): materials = [materials]
    root, own = list(range(len(m.points))), bool(getattr(m, "places", None))
    def find(i):
        while root[i] != i: root[i] = i = root[root[i]]
        return i
    for f in m.faces:
        for a, b in zip(f, f[1:] + f[:1]):
            if not own and a != b and length(sub(m.points[a], m.points[b])) < 2e-5: root[find(a)] = find(b)
    keep = []
    for f, slot, smooth in zip(m.faces, m.slots, m.smooth):
        f = tuple(find(i) for i in f)
        g = tuple(a for a, b in zip(f, f[-1:] + f[:-1]) if a != b)
        if len(g) < 3 or len(set(g)) < len(g): continue
        keep += [(h, slot, smooth) for h in ([g] if own else pieces(m.points, g))]
    order = {}
    for f, _, _ in keep:
        for i in f: order.setdefault(i, len(order))
    old = list(order)
    m.points, m.uv, m.colors = [m.points[i] for i in old], [m.uv[i] for i in old], [m.colors[i] for i in old]
    m.faces, m.slots, m.smooth = [tuple(order[i] for i in k[0]) for k in keep], [k[1] for k in keep], [k[2] for k in keep]
    uvs = (x for f in m.places for q in f for x in q) if getattr(m, "places", None) else (x * box_uv for x in m.corner_uvs()) if box_uv else (x for f in m.faces for i in f for x in m.uv[i])
    ident = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}"))
    commands = [{"op": "mesh.add", "id": ident, "meshID": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}/mesh")), "name": name,
                 "positions": b64("d", (v for p in m.points for v in p)), "counts": b64("I", map(len, m.faces)),
                 "indices": b64("I", (i for f in m.faces for i in f)), "uvs": b64("f", uvs), "materials": b64("I", m.slots),
                 "colors": b64("f", (x for f in m.faces for i in f for x in (*m.colors[i], 1.0)[:4]))}]
    smooth = [i for i, q in enumerate(m.smooth) if q]
    if smooth: commands.append({"op": "mesh.edit", "id": ident, "operation": "shadeSmooth", **({"target": "all"} if len(smooth) == len(m.faces) else {"faces": smooth})})
    s.tool("automation_run", request=json.dumps({"version": 1, "label": name, "commands": commands}, separators=(",", ":")))
    for slot, material in enumerate(materials): s.tool("material_assign", object=name, material=material, slot=slot)
    s.place(name, at, rot, scale)
    return name


# ---- Curves ----------------------------------------------------------------
def spline(points, t):
    n = len(points) - 1
    t = clamp(t, 0, n); i = min(int(t), n - 1); f = t - i
    a, b, c, d = points[max(i - 1, 0)], points[i], points[i + 1], points[min(i + 2, n)]
    return tuple(.5 * (2 * q + (r - p) * f + (2 * p - 5 * q + 4 * r - w) * f * f + (3 * q - p - 3 * r + w) * f ** 3) for p, q, r, w in zip(a, b, c, d))


def curve(points, steps): return [spline(points, (len(points) - 1) * i / steps) for i in range(steps + 1)]


class Rail:
    """A smooth curve measured in meters, with a direction, a back and a side everywhere."""
    def __init__(self, points, back, steps=600, lean=None):
        rows = curve(points, steps)
        self.at = [r[:3] for r in rows]
        self.radius = [max(r[3], .004) for r in rows]
        self.s = [0.0]
        for a, b in zip(self.at, self.at[1:]): self.s.append(self.s[-1] + length(sub(b, a)))
        self.long = self.s[-1]
        w = 18 if steps < 300 else 1            # rings turn slowly through a knee
        self.d = [unit(sub(self.at[min(i + w, steps)], self.at[max(i - w, 0)])) for i in range(steps + 1)]
        # The back is carried along from the middle of the body, so it does not spin.
        start = min(range(steps + 1), key=lambda i: length(sub(self.at[i], back[0])))
        up = [None] * (steps + 1)
        up[start] = back[1]
        for way in (1, -1):
            u, i = back[1], start
            while 0 <= i <= steps:
                u = unit(sub(u, mul(self.d[i], dot(u, self.d[i]))))
                if lean:
                    want, share = lean(self.at[i], i / steps)
                    if share: u = unit(add(mul(u, 1 - share), mul(want, share))); u = unit(sub(u, mul(self.d[i], dot(u, self.d[i]))))
                up[i] = u
                i += way
        self.up = up
        self.side = [cross(d, u) for d, u in zip(self.d, up)]           # right hand side when looking along the path

    def index(self, s):
        lo, hi = 0, len(self.s) - 1
        while hi - lo > 1:
            k = (lo + hi) // 2
            if self.s[k] <= s: lo = k
            else: hi = k
        return lo, clamp((s - self.s[lo]) / max(1e-9, self.s[hi] - self.s[lo]))

    def frame(self, s):
        i, f = self.index(s)
        j = min(i + 1, len(self.s) - 1)
        return (mix(self.at[i], self.at[j], f), unit(mix(self.d[i], self.d[j], f)), unit(mix(self.up[i], self.up[j], f)),
                unit(mix(self.side[i], self.side[j], f)), lerp(self.radius[i], self.radius[j], f))


# ---- Distance fields that skip far parts ------------------------------------------
class Field:
    """Parts blended in order. Each has a tag, so scales know if they lie on a leg."""
    CELL = .45
    def __init__(self): self.parts, self.near, self.extra = [], {}, None

    def cone(self, a, b, ra, rb, k=.12, tag="body"):
        d = sub(b, a); l2 = max(1e-9, dot(d, d)); dr = rb - ra
        ax, ay, az = a; dx, dy, dz = d
        def f(x, y, z):
            x -= ax; y -= ay; z -= az
            t = (x * dx + y * dy + z * dz) / l2
            t = 0.0 if t < 0 else 1.0 if t > 1 else t
            x -= dx * t; y -= dy * t; z -= dz * t
            return sqrt(x * x + y * y + z * z) - ra - dr * t
        self.parts.append((f, k, mix(a, b, .5), sqrt(l2) / 2 + max(ra, rb), tag))
        return self

    def egg(self, c, r, x=(1, 0, 0), y=(0, 1, 0), k=.15, tag="body", cut=False):
        """An egg with its own axes: x is its first radius, y roughly the second."""
        x = unit(x); y = unit(sub(y, mul(x, dot(x, y)))); w = cross(x, y)
        ra, rb, rc = r; low = min(r); cx, cy, cz = c
        def f(px, py, pz):
            px -= cx; py -= cy; pz -= cz
            a = (px * x[0] + py * x[1] + pz * x[2]) / ra; b = (px * y[0] + py * y[1] + pz * y[2]) / rb; e = (px * w[0] + py * w[1] + pz * w[2]) / rc
            q = sqrt(a * a + b * b + e * e)
            g = sqrt((a / ra) ** 2 + (b / rb) ** 2 + (e / rc) ** 2)
            return q * (q - 1) / g if g > 1e-9 else -low
        self.parts.append((f, -k if cut else k, c, max(r), tag))
        return self

    def chain(self, points, k=.12, tag="body", steps=None):
        """A soft tube through (x, y, z, r) points."""
        rows = curve(points, steps or (len(points) - 1) * 3)
        for a, b in zip(rows, rows[1:]): self.cone(a[:3], b[:3], a[3], b[3], k, tag)
        return self

    def close(self, x, y, z):
        key = (floor(x / self.CELL), floor(y / self.CELL), floor(z / self.CELL))
        found = self.near.get(key)
        if found is None:
            c = tuple((q + .5) * self.CELL for q in key)
            found = self.near[key] = [p for p in self.parts if length(sub(c, p[2])) - p[3] < .5 + self.CELL * .87]
        return found

    def __call__(self, p):
        x, y, z = p
        d = 1.0
        for f, k, _, _, _ in self.close(x, y, z):
            g = f(x, y, z)
            if k > 0:
                h = k - abs(d - g)
                d = (g if g < d else d) - (h * h / k * .25 if h > 0 else 0)
            else:
                g, k = -g, -k
                h = k - abs(d - g)
                d = (g if g > d else d) + (h * h / k * .25 if h > 0 else 0)
        return d + self.extra(x, y, z) if self.extra and d < .4 else d

    def tag(self, p):
        best = min(((q[0](*p), q[4]) for q in self.close(*p) if q[1] > 0), default=(9, ""))
        return best[1]

    def cast(self, c, e, far):
        """From outside toward the middle c along -e. None when nothing is met."""
        t = far
        for _ in range(60):
            d = self((c[0] + e[0] * t, c[1] + e[1] * t, c[2] + e[2] * t))
            if d < .004: return add(c, mul(e, t))
            t -= min(d * .85, .3)
            if t <= 0: return None
        return None


class Grown(Field):
    """A limb whose skin flows into the body in a soft fillet and dives below it, so that no edge of the limb shows."""
    def __init__(self, limb, body, k=.3, sink=.035): self.limb, self.body, self.k, self.sink = limb, body, k, sink

    def __call__(self, p):
        a, b = self.limb(p), self.body(p) + self.sink
        h = max(0, 1 - abs(a - b) / self.k)
        return min(a, b) - h * h * h * self.k / 6


# ---- Pose ----------------------------------------------------------------
def around(angle, y, out):
    a = angle * pi / 180
    return ((TOWER + out) * cos(a), y, (TOWER + out) * sin(a))


TAIL = [(*around(33, .12, .62), .02), (*around(38, -.36, .34), .020), (*around(48, -1.02, .24), .040), (*around(63, -1.62, .30), .120), (*around(83, -1.98, .36), .225), (*around(104, -1.95, .42), .275),
        (*around(124, -1.52, .47), .32), (*around(142, -.80, .50), .36), (*around(157, .06, .22), .41), (-3.05, .62, .95, .47), (-2.35, 1.22, .42, .58)]
TRUNK = [(-1.45, 1.95, .05, .74), (-.35, 2.42, 0, .84), (.75, 2.85, 0, .90), (1.62, 3.38, 0, .84)]
NECK = [(2.32, 4.08, .02, .66), (2.74, 4.86, .06, .545), (2.74, 5.68, .12, .475), (2.52, 6.42, .20, .425), (2.70, 7.12, .30, .385), (3.32, 7.50, .42, .345), (4.00, 7.36, .55, .31)]
HEAD_AT, HEAD_X = (4.20, 7.36, .62), unit((.93, -.04, .35))
# shoulder, elbow, wrist, paw; hip, knee, hock, paw (near side first)
FORE = [((1.45, 3.02, .72), (1.02, 1.98, 1.22), (2.42, 1.62, 1.34), (2.86, 1.12, 1.36)), ((1.55, 3.05, -.72), (1.42, 2.02, -1.18), (2.72, 1.72, -1.12), (3.16, 1.12, -1.15))]
HIND = [((-1.25, 1.98, .62), (-.02, 1.62, 1.34), (-1.12, .92, 1.52), (-.62, .425, 1.62)), ((-1.25, 1.98, -.62), (.12, 1.55, -1.30), (-.95, .92, -1.50), (-.40, .505, -1.55))]
SPINE = Rail(TAIL + TRUNK + NECK, ((.2, 2.6, 0), (0, 1, 0)), lean=lambda p, t: ((unit((p[0], 2.2, p[2])) if t < .5 else (0, 1, 0)), .02 if t < .42 else 0))


def nearest(p):
    """Place of a point along the spine, in meters."""
    i = min(range(0, len(SPINE.at), 6), key=lambda i: dot(sub(SPINE.at[i], p), sub(SPINE.at[i], p)))
    return SPINE.s[i]


TAIL_END = 1.35          # here the skin of the tail ends and the spade grows out of it
PELVIS, CHEST, NAPE = nearest((-1.45, 1.95, .05)), nearest((1.62, 3.38, 0)), nearest((2.32, 4.08, .02))


def body_field(legs=False):
    """The trunk from tail to skull. With legs, their roots swell into it, for places on the finished skin."""
    f = Field()
    f.chain(TAIL + TRUNK + NECK, .10, steps=66)
    # Rib cage, keel of the chest, loins and the root of the neck.
    f.egg((.98, 2.62, 0), (1.25, 1.02, .88), (.90, .43, 0), (-.43, .9, 0), .35).egg((1.85, 2.74, 0), (.62, .72, .50), (.5, .86, 0), (-.86, .5, 0), .35)
    f.egg((-1.35, 2.02, 0), (.95, .72, .80), (.92, .38, 0), (0, 1, 0), .3)
    for side, (shoulder, elbow, wrist, paw) in zip((1, -1), FORE):
        f.egg((shoulder[0] + .42, shoulder[1] - .22, side * .46), (.58, .36, .30), (.45, .85, side * .2), (1, 0, 0), .22)      # breast
        # Flight muscle, from the back to the root of the wing.
        f.egg((.72, 3.62, side * .62), (.74, .34, .34), (-.5, .72, side * .48), (1, 0, 0), .26).egg((.05, 3.12, side * .52), (.85, .36, .30), (.85, .5, 0), (0, 1, 0), .28)
        f.egg(add(shoulder, (0, .10, -side * .10)), (.62, .46, .30), sub(shoulder, elbow), (1, 0, 0), .30)
        # Shoulder blade under the skin, with its ridge, and the muscle that ties it to the back.
        f.egg((.55, 3.30, side * .70), (.66, .34, .15), (.36, .90, 0), (1, 0, 0), .14).cone((.98, 2.98, side * .86), (.40, 3.72, side * .60), .10, .08, .14)
        f.cone((.30, 3.45, side * .52), (-.75, 2.92, side * .42), .24, .16, .24)
    for side, (hip, knee, hock, paw) in zip((1, -1), HIND):
        f.egg(add(mix(hip, knee, .16), (-.05, .05, -side * .08)), (.80, .66, .36), sub(knee, hip), (0, 1, 0), .32)
    def folds(x, y, z):
        # Ribs under the skin of the flank and slack folds behind the shoulder.
        rib = sin((x * .92 + y * .30) * 11.5) * .020 * smoothstep(.45, .75, abs(z)) * smoothstep(-.9, -.3, x) * smoothstep(1.35, .8, x) * smoothstep(1.7, 2.1, y) * smoothstep(3.3, 2.9, y)
        return rib + .010 * noise(x * 4.1, y * 4.1, z * 4.1, 3)
    f.extra = folds
    return f


def leg_field(pair, near):
    """One leg: pair 0 fore, 1 hind; near 0 toward the camera."""
    f, side = Field(), 1 - 2 * near
    if pair: return thigh(near)
    else:
        shoulder, elbow, wrist, paw = FORE[near]
        f.egg(add(shoulder, (.02, .05, side * .10)), (.72, .50, .34), sub(shoulder, elbow), (1, 0, 0), .22)
        f.cone(shoulder, elbow, .36, .215, .18).egg(add(mix(shoulder, elbow, .60), (-.12, 0, side * .06)), (.40, .21, .20), sub(elbow, shoulder), (1, 0, 0), .14)
        f.egg(add(elbow, (-.08, -.02, 0)), (.20, .18, .17), k=.08)
        f.cone(elbow, wrist, .225, .13, .12).egg(add(mix(elbow, wrist, .30), (0, .06, side * .05)), (.44, .20, .19), sub(wrist, elbow), k=.12)
        f.cone(wrist, paw, .145, .15, .08).egg(add(paw, (.05, .02, 0)), (.24, .14, .20), k=.10)
        line = [(*add(shoulder, (.38, .92, -side * .34)), .34), (*add(shoulder, (.18, .46, -side * .08)), .40), (*shoulder, .42), (*elbow, .23), (*mix(elbow, wrist, .4), .23), (*wrist, .14), (*paw, .15), (*add(paw, (.10, -.05, 0)), .12)]
    return f, Rail(line, ((line[1] if pair else line[2])[:3], (0, 0, side)), 200)


def axes(a, b, c):
    """For a limb that bends at b: its direction, the side where it folds, and the way across."""
    d = unit(sub(b, a))
    fold = sub(c, b); fold = unit(sub(fold, mul(d, dot(fold, d))))
    return d, fold, cross(d, fold)


def thigh(near):
    """The upper hind leg from the hip to a round knee."""
    hip, knee, hock, _ = HIND[near]
    side, f = 1 - 2 * near, Field()
    d, fold, w = axes(hip, knee, hock)
    if w[2] * side < 0: w = mul(w, -1)
    def at(t, a=0, b=0): return add(mix(hip, knee, t), add(mul(fold, a), mul(w, b)))
    f.cone(at(-.1), at(1), .46, .235, .2)
    f.egg(at(.30, -.10, .05), (.86, .52, .36), d, fold, .20)                       # the great muscle of the hip
    f.egg(at(.52, -.24, .10), (.60, .20, .22), d, fold, .10).egg(at(.60, -.04, .22), (.52, .17, .15), d, fold, .08)      # front of the thigh
    f.egg(at(.44, .27, .07), (.66, .21, .23), d, fold, .10)                        # back of the thigh
    f.egg(at(1.0, -.04, .02), (.24, .22, .21), d, fold, .10).egg(at(1.03, -.17, .03), (.13, .09, .12), d, fold, .06)      # knee and its cap
    return f, Rail([(*at(-.42), .50), (*at(.0), .62), (*at(.45), .55), (*at(.82, -.03), .32), (*at(1.0, .02), .24), (*at(1.03, .17), .17), (*at(1.0, .32), .02)], (hip, w), 200)


def shank(near):
    """From inside the knee down to the paw: calf, bony hock with its heel, sinews."""
    hip, knee, hock, paw = HIND[near]
    side, f = 1 - 2 * near, Field()
    d, fold, w = axes(knee, hock, paw)
    def at(t, a=0, b=0): return add(mix(knee, hock, t), add(mul(fold, a), mul(w, b)))
    f.cone(knee, at(.62), .19, .135, .1).cone(at(.55), hock, .135, .095, .08)
    f.egg(at(.36, -.12, side * .03), (.42, .17, .18), d, fold, .10).egg(at(.30, .07, side * .06), (.36, .12, .13), d, fold, .08)
    f.egg(hock, (.13, .12, .12), k=.06).egg(add(at(1.02, -.13), (0, .03, 0)), (.13, .075, .07), (-.6, .8, 0), k=.05)      # hock and heel
    f.cone(at(.62, -.13), at(1.0, -.12), .045, .04, .05)
    f.cone(hock, paw, .105, .135, .07).cone(add(hock, (.05, .03, side * .05)), add(paw, (.10, .07, side * .06)), .04, .045, .04)
    f.egg(add(paw, (.07, -.03, .02)), (.25, .13, .21), k=.09)
    line = [(*at(-.02), .16), (*at(.14), .20), (*at(.38), .22), (*at(.70), .15), (*hock, .13), (*paw, .15), (*add(paw, (.16, -.07, .04)), .10), (*add(paw, (.24, -.09, .06)), .02)]
    return f, Rail(line, (at(.35), w), 200)


# ---- Scales ----------------------------------------------------------------
def scale(m, p, n, d, long, wide, high, dark, light, slot=0):
    """One keeled scale: its root lies under the skin, its tip stands off it."""
    side = cross(n, d)
    def q(a, b, c): return add(p, add(mul(d, a), add(mul(side, b), mul(n, c))))
    mid = mix(dark, light, .45)
    root = m.point(q(-.50 * long, 0, -.04 * long), dark)
    a, b = m.point(q(.05 * long, .52 * wide, -.02 * long), mix(dark, light, .25)), m.point(q(.05 * long, -.52 * wide, -.02 * long), mix(dark, light, .25))
    keel, tip = m.point(q(.05 * long, 0, high), mid), m.point(q(.62 * long, 0, high * .62), light)
    for f in ((root, keel, a), (root, b, keel), (keel, tip, a), (keel, b, tip)): m.face(f, slot, False)


BLACK, EMERALD, SHEEN, COPPER, BRONZE = (.0035, .0095, .0085), (.010, .052, .040), (.036, .150, .105), (.46, .165, .052), (.17, .085, .030)


def tone(rng, belly=0.0, p=(0, 0, 0)):
    """Dark root and lighter tip of one scale. belly 0 on the back, 1 next to the plates."""
    patch = clamp(.5 + .75 * fbm(p[0] * .9, p[1] * .9, p[2] * .9, 3, 8))
    light = mul(mix(EMERALD, SHEEN, patch * patch), rng.uniform(.65, 1.35))
    light = mix(light, BRONZE, clamp(belly) ** 1.6 * .85)
    if rng.random() < .05: light = mix(light, BRONZE, .55)
    return mix(BLACK, light, .12), light


def size_at(s):
    """Length of a scale along the spine: big on the trunk, small toward the tip of the tail and the head."""
    if s < PELVIS: return lerp(.085, .225, clamp(s / PELVIS) ** .75)
    if s < CHEST: return .225
    return lerp(.225, .135, clamp((s - CHEST) / (SPINE.long - CHEST)))


def belly_from(s):
    """Degrees from the back where the plates begin."""
    return lerp(138, 128, smoothstep(PELVIS - 2, PELVIS + 1, s)) if s < CHEST else lerp(128, 122, smoothstep(CHEST, SPINE.long, s))


ROWS = .62              # distance between two rows, measured in widths of a scale
TILE_COLUMNS, TILE_ROWS = 6, 8      # scales in the picture that repeats


def unfold(rows, around_):
    """In a sharp bend the rings of a tube cross on its inner side. Eases the points of such faces apart."""
    last = len(rows) - 1
    for turn in range(400):
        moved, faces = set(), {}
        for i in range(last):
            for k in range(around_):
                at = ((i, k), (i, k + 1), (i + 1, k + 1), (i + 1, k))
                q = [rows[a][b] for a, b in at]
                n = cross(sub(q[2], q[0]), sub(q[3], q[1]))
                if min(dot(cross(sub(q[(j + 1) % 4], q[j]), sub(q[(j + 2) % 4], q[(j + 1) % 4])), n) for j in range(4)) <= .06 * dot(n, n):
                    moved.update((a, b % around_) for a, b in at)
                faces[i, k] = unit(n) if dot(n, n) > 1e-16 else (0, 0, 0)
        for (i, k), n in faces.items():
            for i1, k1 in ((i + 1, k), (i, (k + 1) % around_)):
                if (i1, k1) in faces and dot(n, faces[i1, k1]) < .1: moved.update((a, b % around_) for i2, k2 in ((i, k), (i1, k1)) for a in (i2, i2 + 1) for b in (k2, k2 + 1))
        if not moved: break
        for _ in range(turn // 25):       # a stubborn fold needs a wider circle
            moved |= {(clamp(i + a, 0, last), (k + b) % around_) for i, k in moved for a, b in ((1, 0), (-1, 0), (0, 1), (0, -1))}
        new = {}
        for i, k in moved:
            near = [rows[i][(k + 1) % around_], rows[i][(k - 1) % around_]] + ([rows[i - 1][k], rows[i + 1][k]] if 0 < i < last else [rows[1 if i == 0 else i][k]])
            new[i, k] = mix(rows[i][k], mul(tuple(map(sum, zip(*near))), 1 / len(near)), .5)
        for (i, k), p in new.items():
            rows[i][k] = p
            if k == 0: rows[i][around_] = p
    return rows


def sweep(m, field, rail, stations, around_, columns, first=0.0, last=None, belly=False, far=lambda s, r: r * 1.5 + .28, grow=1.02, tiles=None, dense=None, wider=0.0, begin=-1.0):
    """Skin over a field, as rings around a rail. Pictures repeat so that `columns` scales go once around.
    The seam lies on the belly. columns and wider may be functions of the place, then rows of scales spread apart evenly from the outer side.
    Tips of scales point to the start of the rail when belly is True, else to its end."""
    last, tiles = rail.long if last is None else last, tiles or (TILE_COLUMNS, TILE_ROWS)
    count = columns if callable(columns) else lambda s: columns
    widen = wider if callable(wider) else lambda s: wider
    rows, v, before, reach = [], 0.0, None, []
    for i in range(stations + 1):
        s = lerp(first, last, i / stations)
        c, d, up, side, r = rail.frame(s)
        line = []
        for k in range(around_ + 1):
            a = pi * (2 * k / around_ - 1)
            e = add(mul(up, cos(a)), mul(side, sin(a)))
            p = field.cast(c, e, far(s, r))
            line.append(length(sub(p, c)) if p else r)
        reach.append(line)
    reach = [[(2 * reach[i][k] + reach[max(i - 1, 0)][k] + reach[min(i + 1, stations)][k]) / 4 for k in range(around_ + 1)] for i in range(stations + 1)]
    places = []
    for i in range(stations + 1):
        c, d, up, side, r = rail.frame(lerp(first, last, i / stations))
        places.append([add(c, mul(add(mul(up, cos(a)), mul(side, sin(a))), reach[i][k] * grow)) for k in range(around_ + 1) for a in (pi * (2 * k / around_ - 1),)])
    if not belly: unfold(places, around_)
    for i in range(stations + 1):
        s = lerp(first, last, i / stations)
        row, girth = [], 0.0
        for k in range(around_ + 1):
            a = pi * (2 * k / around_ - 1)
            row.append((places[i][k], a))
        girth = sum(length(sub(p[0], q[0])) for p, q in zip(row, row[1:]))
        if before: v += (s - before[0]) / ((girth + before[1]) / 2 / count(s) * ROWS) / tiles[1] * (dense(s) if dense else 1)
        before = (s, girth)
        rows.append([(p, a, v, count(s), widen(s)) for p, a in row])
    ids = []
    for row in rows:
        line = []
        for p, a, v, across, outside in row:
            low = smoothstep(.55, .86, abs(a) / pi) if belly else 0
            patch = clamp(.5 + .75 * fbm(p[0] * .8, p[1] * .8, p[2] * .8, 3, 8))
            color = mix(mix(EMERALD, SHEEN, patch * .8), BRONZE, low * .8)
            line.append(m.point(p, color, ((a / tau + (0 if callable(columns) else .5) - outside * sin(a) / tau) * across / tiles[0], (-v if belly else v))))
        ids.append(line)
    for i, (a, b) in enumerate(zip(ids, ids[1:])):
        if lerp(first, last, i / stations) < begin: continue
        for k in range(around_): m.face((a[k], a[k + 1], b[k + 1], b[k]), 0, True)
    return m


def outward(m, start=0):
    """Turn the faces from `start` on if the sheet looks inward. Tubes only."""
    middle = mul(tuple(map(sum, zip(*(m.points[i] for f in m.faces[start:start + 40] for i in f)))), 1 / sum(len(f) for f in m.faces[start:start + 40]))
    votes = sum(1 if dot(m.normal(f), sub(m.points[f[0]], middle)) > 0 else -1 for f in m.faces[start:start + 40])
    if votes < 0: m.faces[start:] = [f[::-1] for f in m.faces[start:]]


def hide():
    """The skin of the trunk, from the tail to the skull."""
    m, f = Skin(), body_field()
    n = len(m.faces)
    sweep(m, f, SPINE, 66, 18, 30, .02, None, True, lambda s, r: r * 1.9 + .25 if s < PELVIS - .6 or s > NAPE else 1.75, begin=TAIL_END)
    outward(m, n)
    return m


def limbs():
    """The skin of legs and wing arms. Their scales are laid like roof tiles, larger outside and smaller at the joints."""
    m, f = Skin(), body_field()
    def limb(g, rail, stations, around_, columns, joints, **more):
        n = len(m.faces)
        places = [rail.s[min(range(len(rail.at)), key=lambda i: length(sub(rail.at[i], q)))] for q in joints]
        # columns: at the root, at the first joint, at the last. The root matches the scales of the flank.
        a, b = places[0], places[-1] if len(places) > 1 else rail.long
        near_root = lambda s: smoothstep(a * .22, a * 1.02, s)
        across = lambda s: lerp(lerp(columns[0], columns[1], near_root(s)), columns[2], smoothstep(a, b, s))
        sweep(m, g, rail, stations, around_, across, tiles=(LIMB_COLUMNS, LIMB_ROWS), dense=lambda s: 1 + .55 * max(exp(-((s - q) / .20) ** 2) for q in places), wider=lambda s: .28 * near_root(s), **more)
        votes = sum(1 if dot(m.normal(q), sub(m.points[q[0]], rail.frame(rail.long * (.35 + .6 * i / (len(m.faces) - n)))[0])) > 0 else -1 for i, q in enumerate(m.faces[n:]) if i > (len(m.faces) - n) // 3)
        if votes < 0: m.faces[n:] = [q[::-1] for q in m.faces[n:]]
    for near in (0, 1):
        g, rail = leg_field(0, near)
        limb(Grown(g, f, .30, .05), rail, 18, 12, (30, 17, 12), FORE[near][1:3])
        g, rail = thigh(near)
        limb(Grown(g, f, .30, .05), rail, 15, 14, (36, 20, 18), HIND[near][1:2])
        g, rail = shank(near)
        limb(Grown(g, thigh(near)[0], .13), rail, 14, 10, (16, 15, 12), HIND[near][1:3])
    for side in (1, -1):
        limb(Grown(wing_field(side), f, .60, .05), wing_rail(side), 26, 14, (36, 17, 12), WINGS[side][1:3], far=lambda s, r: r * 1.7 + .36)
    return m


def scutes(seed=4):
    """Large raised plates over the neck and the shoulders."""
    m, rng, f = Skin(), random.Random(seed), body_field()
    s, row = CHEST - .9, 0
    while s < SPINE.long - .12:
        c, d, up, side, r = SPINE.frame(s)
        size = lerp(.30, .155, smoothstep(CHEST - .5, SPINE.long, s))
        for w in (-1, 1):
            for a in ((22, 58) if row % 2 else (40, 76)):
                a = (a + rng.uniform(-3, 3)) * w * pi / 180
                e = add(mul(up, cos(a)), mul(side, sin(a)))
                p = f.cast(c, e, r * 1.9 + .25 if s > NAPE else 1.75)
                if not p: continue
                n = gradient(f, p, .02)
                along = mul(d, -1); along = unit(sub(along, mul(n, dot(along, n))))
                k = size * rng.uniform(.85, 1.15) * (1.1 if abs(a) < .9 else .85)
                light = mul(mix(SHEEN, BRONZE, rng.uniform(.0, .5)), rng.uniform(.7, 1.2))
                scale(m, add(p, mul(n, .012)), n, along, k * 1.35, k * .86, k * .19, mul(EMERALD, .4), light)
        s += size * .62; row += 1
    return m


def scale_height(x, y):
    """Height 0 to 1 of overlapping keeled scales, and which one is on top. x in columns, y in rows toward the tips."""
    best, which = 0.0, (0, 0)
    base = floor(y)
    for r in range(base - 3, base + 2):
        shift = .5 * (r % 2)
        c = floor(x - shift + .5) + shift
        for cx in (c, c - 1, c + 1):
            dy = (y - r) / 1.75 - .30                 # about -.6 at the root, 1 at the tip
            if dy < -.62 or dy > 1: continue
            w = .60 * (1 - max(0, dy) ** 2.1) ** .72
            dx = abs(x - cx)
            if dx >= w: continue
            side = dx / w
            edge = min(1, (1 - side) * 5) * min(1, (1 - dy) * 7)
            h = .16 + .44 * (dy + .62) / 1.62 + .24 * (1 - side) ** 1.6 * (1 - .3 * dy) + .16 * edge * (1 - side * .5)
            if h > best: best, which = h, (r % TILE_ROWS, int(2 * cx) % (2 * TILE_COLUMNS))
    return min(1, best), which


def scale_pictures(size=384):
    """Rows for three pictures that repeat: height, color and bumps."""
    sample = [[scale_height((i + .5) / size * TILE_COLUMNS, (j + .5) / size * TILE_ROWS) for i in range(size)] for j in range(size)]
    height, color, bumps = [], [], []
    code = lambda x: int(255 * clamp(srgb((clamp(x),))[0]) + .5)
    for j in range(size):
        a, b, c = bytearray(), bytearray(), bytearray()
        for i in range(size):
            h, (r, k) = sample[j][i]
            q = int(255 * h + .5)
            a += bytes((q, q, q))
            luck = random.Random(r * 31 + k * 7).random()
            fine = noise(i * 32 / size, j * 32 / size, 0, 3) * .5
            tone_ = lerp(.05, 1.0, smoothstep(.22, .98, h)) * lerp(.62, 1.0, luck) * (1 + .22 * fine)
            b += bytes((code(tone_ * lerp(.9, 1.15, luck)), code(tone_), code(tone_ * .92)))
            dx = (sample[j][(i + 1) % size][0] - sample[j][i - 1][0]) * 3.4
            dy = (sample[(j + 1) % size][i][0] - sample[j - 1][i][0]) * 3.4
            n = unit((-dx, -dy, 1))  # green points down the picture
            c += bytes(int(round(127.5 + 127.5 * v)) for v in n)
        height.append(bytes(a)); color.append(bytes(b)); bumps.append(bytes(c))
    return height, color, bumps


LIMB_COLUMNS, LIMB_ROWS = 3, 10


def limb_pictures(wide=240, tall=496):
    """Height, color and bumps of flat scales in staggered rows, like the tiles of an old roof. Each has its own size and place, and none a keel."""
    luck = [[random.Random(r * 17 + c * 5 + 3).random() for c in range(4 * LIMB_COLUMNS)] for r in range(LIMB_ROWS)]
    def at(x, y):
        best, which, base = 0.0, 0.0, floor(y)
        for r in range(base - 2, base + 2):
            shift = .5 * (r % 2)
            c0 = floor(x - shift + .5)
            for c in (c0 - 1, c0, c0 + 1):
                q = luck[r % LIMB_ROWS]; n = 4 * (c % LIMB_COLUMNS)
                dy = (y - r - .16 * (q[n] - .5)) / 1.62 - .30
                if not -.62 <= dy <= 1: continue
                w = .58 * (.90 + .22 * q[n + 1]) * (1 - max(0, dy) ** 2.6) ** .60
                dx = abs(x - c - shift - .14 * (q[n + 2] - .5))
                if dx >= w: continue
                side = dx / w
                h = .10 + .56 * (dy + .62) / 1.62 + .10 * (1 - side * side) + .10 * q[n + 3] + .10 * min(1, (1 - side) * 4) * min(1, (1 - dy) * 7)
                if h > best: best, which = h, q[n + 3]
        return min(1, best), which
    sample = [[at((i + .5) / wide * LIMB_COLUMNS, (j + .5) / tall * LIMB_ROWS) for i in range(wide)] for j in range(tall)]
    height, color, bumps = [], [], []
    code = lambda x: int(255 * clamp(srgb((clamp(x),))[0]) + .5)
    for j in range(tall):
        a, b, c = bytearray(), bytearray(), bytearray()
        for i in range(wide):
            h, q = sample[j][i]
            a += bytes((int(255 * h + .5),) * 3)
            tone_ = lerp(.05, 1.0, smoothstep(.25, .86, h)) * lerp(.62, 1.0, q)
            b += bytes((code(tone_ * lerp(.9, 1.15, q)), code(tone_), code(tone_ * .92)))
            dx = (sample[j][(i + 1) % wide][0] - sample[j][i - 1][0]) * 2.9
            dy = (sample[(j + 1) % tall][i][0] - sample[j - 1][i][0]) * 2.9
            n = unit((-dx, -dy, 1))  # green points down the picture
            c += bytes(int(round(127.5 + 127.5 * v)) for v in n)
        height.append(bytes(a)); color.append(bytes(b)); bumps.append(bytes(c))
    return height, color, bumps


def belly_plates(f):
    """Broad overlapping plates from the throat to the tail."""
    m, rng = Skin(), random.Random(6)
    s, n = .55, 5
    while s < SPINE.long - .10:
        c, d, up, side, r = SPINE.frame(s)
        size = size_at(s)
        step = size * lerp(1.15, 1.5, smoothstep(PELVIS - 1, CHEST, s))
        limit = belly_from(s) - 5
        rows = [[] for _ in range(3)]
        k = rng.uniform(.82, 1.12)
        if s < TAIL_END + .45:
            s += step; continue
        for i in range(n + 1):
            v = 2 * i / n - 1
            a = pi + v * (180 - limit) * pi / 180
            e = add(mul(up, cos(a)), mul(side, sin(a)))
            thin = sqrt(max(0, 1 - v * v * .92))
            for j, (back, high) in enumerate(((.55, .02), (-.62, .30), (-.60, -.02))):
                # The free edge of each plate points to the tail and bows in its middle.
                at = s + step * (back * (1 if back > 0 else .55 + .45 * thin))
                cc, _, uu, ss, rr = SPINE.frame(clamp(at, 0, SPINE.long))
                ee = add(mul(uu, cos(a)), mul(ss, sin(a)))
                p = f.cast(cc, ee, rr * 1.9 + .25 if s < PELVIS - .6 or s > NAPE else 1.8) or add(cc, mul(ee, rr))
                p = add(p, mul(ee, step * high * (.60 + .40 * thin) + .022 + .075 * exp(-((s - CHEST - .1) / .9) ** 2) + .02 * step * noise(v * 3, s * 5, 0, 2)))
                tint = mix(mul(BRONZE, .55), mul(COPPER, k), thin * (.45, 1.1, .14)[j])
                rows[j].append((p, mul(tint, .82 + .30 * noise(v * 7, s * 9, j, 5))))
        ids = [[m.point(p, t) for p, t in row] for row in rows]
        for a, b in zip(ids, ids[1:]):
            for i in range(n): m.face((b[i], b[i + 1], a[i + 1], a[i]), 0, True)
        s += step
    return m


# ---- Swept horn, claws and spines ----------------------------------------------
def horn(m, points, radii, base, tip, sides=12, steps=22, rings=0.0, count=16, flat=1.0, side=None, power=1.0, slot=0):
    """A tapering horn along points with growth rings. flat squeezes it along `side`."""
    path = curve(points, steps)
    u, rows = None, []
    for i, p in enumerate(path):
        t = i / steps
        d = unit(sub(path[min(i + 1, steps)], path[max(i - 1, 0)]))
        want = side or (u if u else frame(d)[0])
        u = unit(sub(want, mul(d, dot(want, d))))
        v = cross(d, u)
        r = spline([(q,) for q in radii], t * (len(radii) - 1))[0]
        r = max(r, .0015) * (1 + rings * (abs(sin(pi * count * t ** .85)) - .5) * (1 - t))
        color = mix(base, tip, t ** power)
        color = mul(color, 1 - .35 * rings * 6 * (1 - abs(sin(pi * count * t ** .85))) * (1 - t) if rings else 1)
        rows.append([m.point(add(p, add(mul(u, r * flat * cos(tau * k / sides)), mul(v, r * sin(tau * k / sides)))), color) for k in range(sides)])
        m.uv[-sides:] = [(abs(2 * k / sides - 1), t ** .85 * count / 8) for k in range(sides)]
    for a, b in zip(rows, rows[1:]):
        for k in range(sides): m.face((a[k], a[(k + 1) % sides], b[(k + 1) % sides], b[k]), slot, True)
    m.face(rows[-1], slot, True)


BONE_DARK, BONE, IVORY = (.022, .017, .014), (.20, .135, .078), (.62, .50, .34)


def spines(f):
    """The ridge from the nape to the tail: curved blades of changing size."""
    m, rng = Skin(), random.Random(12)
    s, i = .75, 0
    while s < SPINE.long - .02:
        c, d, up, side, r = SPINE.frame(s)
        base = lerp(.13, .52, smoothstep(0, PELVIS, s)) if s < PELVIS else .52 if s < CHEST else lerp(.60, .40, smoothstep(NAPE, SPINE.long, s))
        if CHEST - 1.1 < s < CHEST + .2: base *= .72
        high = base * (1.0 if i % 2 else .74) * rng.uniform(.88, 1.12)
        p = f.cast(c, up, r * 1.9 + .3 if s < PELVIS - .6 or s > NAPE else 1.7) or add(c, mul(up, r))
        p = sub(p, mul(up, .05))
        lean = mul(d, -1)
        bent = rng.uniform(-.05, .05)
        if s < TAIL_END + .35:                     # the slim end before the spade is bare
            s += base * .50 + .03; i += 1; continue
        # The last blades are small and sit close on the skin.
        high *= lerp(.42, 1, smoothstep(TAIL_END + .3, TAIL_END + 2.6, s))
        if s < TAIL_END + 2: p = add(p, mul(up, .05 - min(.05, r * .28)))
        path = [p, add(p, add(mul(up, high * .55), mul(lean, high * .16))), add(p, add(mul(up, high * .92), add(mul(lean, high * .62), mul(side, bent * high))))]
        horn(m, path, (high * .235, high * .165, .004), mul(BONE_DARK, .8), mix(BONE, IVORY, .25), 4, 3, flat=.34, side=side, power=1.5)
        s += base * .50 + .03
        i += 1
    return m


# How far along, half width, half thickness, how far the edge sweeps back, 0 stalk to 1 leaf
SPADE = [(-.32, .052, .052, 0, 0), (-.08, .066, .066, 0, 0), (.06, .064, .064, 0, 0), (.20, .052, .052, 0, 0), (.32, .054, .054, 0, .1), (.40, .105, .070, .02, .5), (.49, .220, .084, .12, .9), (.58, .345, .088, .28, 1),
         (.69, .355, .080, .24, 1), (.81, .292, .070, .16, 1), (.95, .204, .056, .09, 1), (1.07, .112, .040, .04, 1), (1.165, .044, .022, .012, .8), (1.21, .015, .012, 0, .5)]


def tail_spade(eye, right, above):
    """The end of the tail: a slim stalk out of the skin that opens into an arrow-shaped leaf of horn and skin.
    It bends out of the way of the tail and turns its cupped face to the viewer. right and above are the directions of the picture."""
    m = Skin()
    c, d, _, _, _ = SPINE.frame(TAIL_END + .30)
    near = unit(sub(eye, c))
    start, tail_way = SPINE.frame(TAIL_END)[0], mul(SPINE.frame(TAIL_END)[1], -1)
    leaf_way = unit(add(mul(right, .87), add(mul(above, .46), mul(near, .10))))
    spine_ = curve([sub(start, mul(tail_way, .32)), start, add(start, add(mul(tail_way, .17), mul(leaf_way, .06))), add(start, add(mul(tail_way, .20), mul(leaf_way, .32))),
                    add(start, add(mul(tail_way, .21), mul(leaf_way, .66))), add(start, add(mul(tail_way, .24), mul(leaf_way, 1.02)))], 60)
    def at(t):          # t in meters from the end of the skin
        run, last = 0.0, spine_[12]
        if t <= 0: return add(start, mul(tail_way, t)), tail_way
        for p, q in zip(spine_[12:], spine_[13:]):
            step = length(sub(q, p))
            if run + step >= t: return mix(p, q, (t - run) / step), unit(sub(q, p))
            run += step
        return add(spine_[-1], mul(unit(sub(spine_[-1], spine_[-2])), t - run)), unit(sub(spine_[-1], spine_[-2]))
    face_ = unit(add(near, add(mul(above, .34), mul(right, .12))))          # a little up, so the light of the fire runs over it
    # Places across: the front with a close row at the ridge, then the back.
    places = [(x, 1) for x in (.93, .74, .42, .13, 0, -.13, -.42, -.74, -.93)] + [(-1, 0), (-.72, -1), (-.25, -1), (.25, -1), (.72, -1), (1, 0)]
    n, rings = len(places), []
    skin, gold, dark = mix(EMERALD, SHEEN, .45), (.66, .39, .075), mul(EMERALD, .75)
    for t, w, h, back, leaf in SPADE:
        p, way = at(t)
        across = unit(cross(way, face_)); out = cross(across, way)
        row = []
        for j in range(n):
            x, front = places[j]
            y = front * sqrt(1 - x * x)
            q = abs(x)
            # A sharp ridge in the middle, thin toward the edge, and the edges cupped to the viewer.
            thick = lerp(y, (1 if y > 0 else -1) * (.35 * max(0, 1 - q / .30) + .35 * (1 - q) ** 1.5 + .30 * (1 - q * q)) if abs(y) > 1e-6 else 0, leaf)
            place = add(p, add(mul(across, x * w), add(mul(out, thick * h + leaf * .16 * w * q * q), mul(way, -back * q ** 1.6))))
            edge = smoothstep(.70, .95, q)
            color = mix(skin, mix(mix(dark, skin, q * .8), gold, max(edge, .75 * smoothstep(.13, 0, q) * (y > 0))), leaf)
            if t > 1.0: color = mix(color, gold, smoothstep(1.01, 1.17, t))
            row.append(m.point(place, color))
        rings.append(row)
    for a, b in zip(rings, rings[1:]):
        for j in range(n): m.face((a[j], a[(j + 1) % n], b[(j + 1) % n], b[j]), 0, True)
    m.face(rings[-1], 0, True)
    middle = SPINE.frame(TAIL_END)[0]
    f = m.faces[0]; c0 = mul(tuple(map(sum, zip(*(m.points[i] for i in rings[0])))), 1 / n)
    if dot(m.normal(f), sub(m.points[f[0]], c0)) < 0: m.faces = [q[::-1] for q in m.faces]
    return m


# Two flat blocks under the hind feet: x from and to, z from and to, height.
PERCHES = [(-1.10, -.02, 1.12, 2.04, .26), (-.92, .22, -2.02, -1.04, .34)]


def perch(k):
    """The height of the block under hind foot k. Beyond its edge the toes bend down over it."""
    x0, x1, z0, z1, top = PERCHES[k]
    def height(x, z):
        out = hypot(max(x0 - x, 0, x - x1), max(z0 - z, 0, z - z1))
        return top - .006 - min(.24, .9 * out * smoothstep(0, .12, out))
    return height


def foot(m, claws, paw, toward, reach=.40, ground=None, spread=(-34, -8, 18, 44), size=1.0, seed=1, hook=0.0):
    """Toes with knuckles that press on the stone, each with a hooked claw. ground(x, z) is the height of the stone."""
    rng = random.Random(seed)
    toes = [(a, 1.0 if abs(a) < 20 else .88) for a in spread] + [(172, .55)]
    base = atan2(toward[2], toward[0])
    for a, k in toes:
        h = base + a * pi / 180
        d = (cos(h), 0, sin(h))
        l = reach * size * k * rng.uniform(.95, 1.08)
        side = (-d[2], 0, d[0])
        def at(t, lift):
            p = add(paw, add(mul(d, .10 + l * t), (0, 0, 0)))
            return (p[0], ground(p[0], p[2]) + lift * size, p[2])
        r = .088 * size * (k * .4 + .6)
        rows = [(*add(paw, (0, .02, 0)), r * 1.15), (*at(.30, .165 - .025 * hook), r * 1.22), (*at(.55, .115 - .050 * hook), r * .92), (*at(.80, .112 - .040 * hook), r * 1.10), (*at(1.06, .070 - .010 * hook), r * .74)]
        path = curve(rows, 7)
        dark, light = mul(EMERALD, .5), mul(SHEEN, .55)
        rings, n = [], 6
        for i, q in enumerate(path):
            dd = unit(sub(path[min(i + 1, 7)][:3], path[max(i - 1, 0)][:3]))
            v = unit(cross(side, dd)); v = v if v[1] > 0 else mul(v, -1)
            rib = 1.06
            rings.append([m.point(add(q[:3], add(mul(side, q[3] * rib * cos(tau * j / n)), mul(v, q[3] * rib * .94 * sin(tau * j / n)))), mix(dark, light, clamp(sin(tau * j / n)) * (.55 + .45 * (i % 2)))) for j in range(n)])
        flip = dot(cross(side, (0, 1, 0)), d) < 0
        for a_, b_ in zip(rings, rings[1:]):
            for j in range(n):
                g = (a_[j], a_[(j + 1) % n], b_[(j + 1) % n], b_[j])
                m.face(g[::-1] if flip else g, 0, True)
        g = rings[-1]
        m.face(g[::-1] if flip else g, 0, True)
        c = .30 * size * k
        s0 = at(1.0, .080)
        horn(claws, [s0, add(s0, add(mul(d, c * .42), (0, c * .16, 0))), add(s0, add(mul(d, c * .82), (0, -c * (.06 + .28 * hook), 0))), add(s0, add(mul(d, c * (.98 - .08 * hook)), (0, -c * (.36 + .42 * hook), 0)))],
             (r * .74, r * .66, r * .40, .003), (.012, .010, .009), (.13, .095, .062), 6, 5, flat=.72, side=side, power=1.3)


# ---- Head: +X is the snout, Z the sides ------------------------------------------
JAW_AT, JAW_OPEN = (-.10, -.10), 33.0


def jaw(p):
    """From the closed place of the lower jaw to the open one."""
    a = -JAW_OPEN * pi / 180
    x, y = p[0] - JAW_AT[0], p[1] - JAW_AT[1]
    return (JAW_AT[0] + x * cos(a) - y * sin(a), JAW_AT[1] + x * sin(a) + y * cos(a), p[2])


def jaw_turn(d):
    a = -JAW_OPEN * pi / 180
    return (d[0] * cos(a) - d[1] * sin(a), d[0] * sin(a) + d[1] * cos(a), d[2])


def head_field():
    """Built for z >= 0 and mirrored."""
    f = Field(); f.CELL = .16
    f.egg((-.20, .10, 0), (.42, .27, .27), k=.1)                                        # skull
    f.cone((-.66, -.02, 0), (-.25, .02, 0), .30, .29, .18)                              # neck joins here
    f.chain([(.02, .10, .06, .215), (.35, .085, .045, .175), (.66, .055, .035, .135), (.90, .035, .030, .112)], .10)    # muzzle
    f.egg((.97, .045, .0), (.12, .105, .115), k=.08)                                    # nose
    f.egg((.935, .115, .085), (.105, .060, .052), (.9, .25, .1), k=.05)                 # rim of the nostril
    f.cone((.30, .245, .0), (.82, .150, 0), .040, .028, .09)                            # ridge of the nose
    f.chain([(.42, .200, .105, .034), (.24, .275, .185, .052), (.02, .335, .245, .062), (-.22, .355, .285, .070), (-.40, .36, .30, .075)], .06)     # brow
    f.chain([(.56, .045, .135, .030), (.30, .040, .205, .042), (.04, .045, .265, .060), (-.22, .02, .295, .075), (-.40, -.02, .29, .07)], .07)      # cheekbone
    f.egg((-.24, -.10, .205), (.24, .20, .115), k=.10)                                  # jaw muscle
    f.chain([(1.02, -.035, .025, .036), (.90, -.045, .095, .034), (.62, -.055, .135, .034), (.30, -.050, .185, .036), (.05, -.060, .230, .040)], .045)      # upper lip
    f.egg((.155, .175, .258), (.115, .070, .085), (.96, .22, -.30), k=.05, cut=True)    # eye socket
    f.egg((.985, .125, .118), (.052, .024, .040), (.8, .4, .5), k=.025, cut=True)       # nostril
    f.egg((.46, .155, .205), (.17, .045, .060), (.95, .05, -.3), k=.05, cut=True)       # hollow before the eye
    f.egg((.42, -.155, 0), (.60, .105, .118), k=.05, cut=True)                          # roof of the mouth
    # The lower jaw, turned open.
    def low(points, k, steps=None): f.chain([(*jaw(p[:3]), p[3]) for p in points], k, steps=steps)
    low([(-.24, -.16, .235, .085), (.02, -.185, .220, .070), (.32, -.170, .165, .056), (.62, -.150, .110, .046), (.86, -.135, .055, .046), (.93, -.130, .0, .046)], .05)
    low([(-.20, -.235, .10, .10), (.10, -.235, .085, .075), (.45, -.205, .050, .050), (.80, -.180, .010, .046)], .09)
    f.egg(jaw((.885, -.185, 0)), (.085, .060, .060), k=.05)                             # chin
    f.chain([(-.16, -.02, .235, .050), (-.02, -.105, .245, .034), (*jaw((.02, -.150, .235)), .040)], .07)                  # corner of the mouth
    f.chain([(-.62, -.15, .08, .20), (-.38, -.24, .08, .16), (*jaw((-.02, -.23, .06)), .09)], .14)                        # throat
    def skin(x, y, z): return .0055 * noise(x * 15, y * 15, z * 15, 4) + .003 * noise(x * 34, y * 34, z * 34, 6)
    f.extra = skin
    inner = f.__call__
    return lambda p: inner((p[0], p[1], abs(p[2])))


EYE = (.150, .182, .212)


def lips(upper, t):
    """Where the teeth stand, t from 0 at the front to 1 at the corner of the mouth."""
    if upper: return spline([(.995, -.055, .035), (.90, -.066, .092), (.62, -.076, .130), (.34, -.072, .176), (.14, -.076, .212)], t * 4)
    return jaw(spline([(.925, -.100, .030), (.84, -.104, .062), (.60, -.112, .108), (.34, -.124, .158), (.14, -.136, .200)], t * 4))


def mouth():
    """Teeth, tongue and gums. Slots: 0 ivory, 1 wet flesh."""
    m, rng = Skin(), random.Random(3)
    for upper in (True, False):
        n = 15
        for i in range(n):
            t = (i + .35) / n
            for side in (1,):
                p = lips(upper, t)
                l = (.115 if i in (1, 2) else .085 if i in (5, 6) else .052) * lerp(1.1, .75, t) * rng.uniform(.85, 1.15) * (1 if upper else .92)
                down = (-.12, -1, .10) if upper else jaw_turn((-.18, 1, .16))
                down = unit(down)
                back = (-1, 0, 0) if upper else jaw_turn((-1, 0, 0))
                p, down, back = [(q[0], q[1], q[2] * side) for q in (p, down, back)]
                horn(m, [sub(p, mul(down, .022)), add(p, mul(down, l * .5)), add(p, add(mul(down, l), mul(back, l * .30)))], (.0165 + l * .085, .0125 + l * .05, .0012), (.36, .24, .13), (.80, .70, .54), 5, 3, flat=.85, power=.6)
    # Tongue.
    path = [jaw(p) for p in ((-.05, -.175, 0), (.15, -.125, 0), (.38, -.085, 0), (.60, -.082, 0), (.76, -.045, .0), (.90, .035, 0))]
    rows = []
    for i, p in enumerate(curve(path, 9)):
        t = i / 9
        w, h = .088 * (1 - t ** 3.2 * .92) * smoothstep(-.15, .15, t), .030 * (1 - .75 * t)
        row = []
        for k in range(8):
            a = tau * k / 8
            q = (0, h * sin(a) - (.016 * (1 - t) * exp(-(cos(a) * 3.2) ** 2) if sin(a) > 0 else 0), w * cos(a))
            row.append(m.point(add(p, jaw_turn(q)), mix((.20, .022, .020), (.42, .060, .045), t)))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for k in range(8): m.face((a[k], b[k], b[(k + 1) % 8], a[(k + 1) % 8]), 1, True)
    m.face(rows[-1][::-1], 1, True)
    return m


def horns():
    m, rng = Skin(), random.Random(8)
    for side in (1,):
        def w(*q): return [(a, b, c * side) for a, b, c in q]
        horn(m, w((-.26, .30, .235), (-.55, .47, .315), (-.98, .62, .44), (-1.40, .60, .50), (-1.72, .74, .44)), (.105, .098, .076, .046, .004), BONE_DARK, IVORY, 9, 15, count=34, power=1.7)
        horn(m, w((-.36, .14, .30), (-.62, .19, .42), (-.90, .16, .52), (-1.10, .22, .53)), (.062, .054, .034, .003), BONE_DARK, IVORY, 7, 9, count=20, power=1.7)
        horn(m, w((-.36, -.04, .32), (-.56, -.06, .42), (-.76, -.11, .47)), (.046, .036, .003), BONE_DARK, IVORY, 6, 6, count=12, power=1.6)
        for k in range(4):              # along the lower jaw
            t = k / 3
            p = jaw(mix((-.16, -.22, .25), (.44, -.20, .165), t))
            l = lerp(.23, .10, t)
            d = jaw_turn(unit((-.80, -.36, .45)))
            horn(m, [(p[0], p[1], p[2] * side), add((p[0], p[1], p[2] * side), (d[0] * l * .55, d[1] * l * .55, d[2] * l * .55 * side)), add((p[0], p[1], p[2] * side), (d[0] * l - .03, d[1] * l + .02, d[2] * l * .8 * side))], (.034 * (1.1 - .4 * t), .025, .002), BONE_DARK, BONE, 5, 3, power=1.4)
        for k in range(5):              # over the eye
            p = spline([(.40, .222, .115), (.22, .318, .200), (.02, .385, .255), (-.18, .415, .285)], k * .75)
            l = (.05, .085, .12, .14, .16)[k]
            horn(m, [(p[0], p[1], p[2] * side), (p[0] - l * .35, p[1] + l * .55, (p[2] + l * .12) * side), (p[0] - l * 1.0, p[1] + l * .75, (p[2] + l * .2) * side)], (.030 + .06 * l, .02 + .05 * l, .002), BONE_DARK, BONE, 5, 3, power=1.4)
    for side in (1,):                # on the chin
        p = jaw((.84, -.225, .025 * side))
        d = jaw_turn((-.45, -1, .12 * side))
        horn(m, [p, add(p, mul(d, .07)), add(p, add(mul(d, .13), (-.05, 0, 0)))], (.022, .015, .002), BONE_DARK, BONE, 5, 3, power=1.4)
    return m


def nose_horns():
    m = Skin()
    for k in range(5):
        x = lerp(.84, .30, k / 4)
        y = lerp(.165, .275, k / 4)
        l = (.045, .06, .075, .085, .09)[k]
        horn(m, [(x, y, 0), (x - l * .3, y + l * .6, 0), (x - l, y + l * .9, 0)], (.026, .018, .002), BONE_DARK, BONE, 6, 3, flat=.7, side=(0, 0, 1), power=1.4)
    return m


def head_scales(points, faces, f, seed=9):
    """Plates of changing size, none on the lips, the eye or inside the mouth."""
    m, rng = Skin(), random.Random(seed)
    total = [(0.0, 0.0, 0.0)] * len(points)
    order = [i for i in range(len(points)) if points[i][2] >= .02]
    rng.shuffle(order)
    grid, cell = {}, .05
    eye = EYE
    for i in order:
        p = points[i]
        q = (p[0], p[1], abs(p[2]))
        if p[0] < -.70: continue
        n = gradient(f, p, .008)
        lower = below_jaw(q)
        if mouth_side(q, n): continue
        away = length(sub(q, eye))
        if away < .105: continue
        r = lerp(.030, .078, smoothstep(.95, -.35, p[0]))
        if q[1] > .24 and p[0] > -.45: r *= 1.12
        if away < .17: r *= .62
        if lower: r *= .85
        if p[2] < r * .85: continue
        key = tuple(floor(c / cell) for c in p)
        close = False
        for a in range(-2, 3):
            for b in range(-2, 3):
                for c in range(-2, 3):
                    for o, ro in grid.get((key[0] + a, key[1] + b, key[2] + c), ()):
                        if length(sub(o, p)) < (r + ro) * .5 * 1.16: close = True; break
                    if close: break
                if close: break
            if close: break
        if close: continue
        grid.setdefault(key, []).append((p, r))
        for side in (1,):
            pp, nn = (p[0], p[1], p[2] * side), (n[0], n[1], n[2] * side)
            flow = jaw_turn((-1, 0, 0)) if lower else (-1, .10, .12 * side)
            d = unit(sub(flow, mul(nn, dot(flow, nn))))
            under = smoothstep(.30, -.55, n[1]) if lower else 0            # below the jaw the scales lie flat and turn to bronze little by little
            belly = lerp(.15, .85, under)
            dark, light = tone(rng, belly, (p[0] * 3, p[1] * 3, p[2] * 3))
            scale(m, sub(pp, mul(nn, .002)), nn, d, r * 1.62, r * 1.30, r * .27 * rng.uniform(.8, 1.4) * (1 - .72 * under), dark, light)
    return m


def below_jaw(q):
    """Whether a point of the head belongs to the lower jaw."""
    a = -JAW_OPEN * .5 * pi / 180
    x, y = q[0] - JAW_AT[0], q[1] - JAW_AT[1]
    return x > -.05 and (-x * sin(a) + y * cos(a)) < -.01


def mouth_side(q, n):
    """Whether a point is a lip or faces into the open mouth."""
    if q[0] < .0: return False
    if below_jaw(q):
        up = jaw_turn((0, 1, 0))
        return dot(n, up) > .25
    return n[1] < -.22


def eyes():
    """Slots: 0 iris, 1 slit pupil, 2 lid."""
    m = Skin()
    for side in (1,):
        c = (EYE[0], EYE[1], EYE[2] * side)
        look = unit((.42, .02, side * 1.0))
        u, v = unit(cross((0, 1, 0), look)), None
        v = cross(look, u)
        r, rows = .066, []
        for i in range(8):
            a = pi * .56 * i / 7
            rows.append([m.point(add(c, mul(add(mul(look, cos(a)), add(mul(u, sin(a) * cos(tau * k / 14)), mul(v, sin(a) * sin(tau * k / 14)))), r)),
                                 mix((1.0, .62, .10), (.55, .10, .01), smoothstep(.15, .75, a) * (.75 + .25 * abs(sin(k * 2.7))))) for k in range(14)] if i else [m.point(add(c, mul(look, r)), (1.0, .7, .15))] * 14)
        for a, b in zip(rows, rows[1:]):
            for k in range(14):
                g = tuple(dict.fromkeys((a[k], b[k], b[(k + 1) % 14], a[(k + 1) % 14])))
                m.face(g, 0, True)
        # The slit lies just over the ball.
        slit = [m.point(add(c, mul(unit(add(look, add(mul(u, w * .13 * (1 - (h / 4) ** 2)), mul(v, h * .15)))), r * 1.012)), (.0, .0, .0)) for w, h in [(1, h) for h in range(-4, 5)] + [(-1, h) for h in range(4, -5, -1)]]
        m.face(slit, 1, True)
        for lid, way in ((.92, 1), (.72, -1)):
            path = []
            for i in range(8):
                a = pi * (i / 7)
                path.append(add(c, mul(unit(add(mul(look, .80), add(mul(u, cos(a) * 1.02), mul(v, way * sin(a) * lid * .62 + .12)))), r * 1.10)))
            horn_ = tube(path, [.010 + .016 * sin(pi * i / 7) for i in range(8)], 5)
            m.now = mul(EMERALD, .45)
            m.join(horn_, slot=2)
    return m


def to_world(origin, x, up=(0, 1, 0)):
    """Moves points of the head to its place in the scene."""
    z = unit(cross(x, up)); y = cross(z, x)
    def move(p): return add(origin, add(mul(x, p[0]), add(mul(y, p[1]), mul(z, p[2]))))
    return move


# ---- Wings -----------------------------------------------------------------
# shoulder, elbow, wrist, the four finger tips, and where the skin meets the flank
WINGS = {1: ((.72, 3.72, .66), (-.80, 5.00, 1.75), (.30, 7.25, 2.85), [(-2.3, 9.9, 4.1), (-5.2, 8.9, 4.2), (-6.4, 6.6, 3.6), (-5.4, 4.2, 2.7)], (-2.0, 2.62, .62)),
         -1: ((.86, 3.72, -.66), (-.05, 5.20, -1.85), (1.75, 7.55, -3.1), [(.75, 13.2, -5.2), (-1.55, 12.5, -5.9), (-2.85, 10.1, -5.5), (-3.4, 7.0, -4.2)], (-2.0, 2.62, -.62))}


def finger(side, k, t):
    """A point on finger k, t from the wrist to the tip. The bones bow like a drawn umbrella."""
    _, elbow, wrist, tips, _ = WINGS[side]
    tip = tips[k]
    d = sub(tip, wrist)
    out = unit(cross(sub(tips[0], wrist), sub(tips[3], wrist)))
    fore = unit(sub(sub(tips[0], wrist), mul(unit(d), dot(sub(tips[0], wrist), unit(d))))) if k else unit(sub(sub(wrist, elbow), mul(unit(d), dot(sub(wrist, elbow), unit(d)))))
    bow = sin(pi * t ** .8) * length(d)
    return add(add(wrist, mul(d, t)), add(mul(fore, bow * (.10 if k else .07 if side > 0 else .15)), mul(out, bow * .07 * side)))


def wing_field(side):
    """A flying arm: round shoulder, biceps and triceps, bony elbow, a lean forearm with sinews, a knuckled wrist."""
    shoulder, elbow, wrist, tips, _ = WINGS[side]
    f = Field()
    d, fold, w = axes(shoulder, elbow, wrist)
    if w[2] * side < 0: w = mul(w, -1)
    def up(t, a=0, b=0): return add(mix(shoulder, elbow, t), add(mul(fold, a), mul(w, b)))
    e, back, v = axes(elbow, wrist, shoulder)
    if v[2] * side < 0: v = mul(v, -1)
    def low(t, a=0, b=0): return add(mix(elbow, wrist, t), add(mul(back, a), mul(v, b)))
    f.chain([(*add(shoulder, (.05, -.45, -.12 * side)), .42), (*up(0), .35), (*up(.5), .185), (*elbow, .125)], .14)
    # A web of muscle and skin runs from the arm into the neck, the crest of the back, the flank and the breast.
    for t0, r0, end, r1 in ((.34, .15, (1.86, 3.86, .26 * side), .17), (.42, .14, (1.05, 3.92, .16 * side), .16), (.46, .14, (.10, 3.40, .22 * side), .17), (.44, .13, (-.70, 2.98, .40 * side), .15), (.34, .15, (.10, 2.70, .74 * side), .18), (.26, .17, (1.25, 2.80, .74 * side), .18)):
        f.cone(up(t0), end, r0, r1, .26)
    f.egg(up(.13, .06, .10), (.56, .36, .30), d, fold, .16)                       # shoulder
    f.egg(up(.10, .26, .0), (.60, .24, .26), d, fold, .16).egg(up(.12, -.30, .02), (.66, .24, .26), d, fold, .16)      # chest and back pull on the arm
    f.egg(up(.52, .20, .07), (.44, .20, .19), d, fold, .04)                     # biceps
    f.egg(up(.47, -.20, .07), (.50, .20, .20), d, fold, .04).egg(up(.70, -.13, .03), (.32, .12, .13), d, fold, .04)      # triceps
    f.egg(elbow, (.155, .14, .14), d, fold, .05).egg(add(up(1.05, -.19), mul(e, -.12)), (.25, .095, .10), sub(up(1, -.3), up(.8)), k=.045)      # elbow with its spur
    f.cone(elbow, low(.55), .125, .078, .08).cone(low(.55), wrist, .078, .078, .04)
    f.egg(low(.24, .11, .07), (.50, .145, .14), e, back, .045).egg(low(.28, -.125, .03), (.58, .14, .14), e, back, .045)      # forearm
    for a, b, r in ((.075, .045, .034), (-.070, .050, .032), (.0, .085, .028)): f.cone(low(.42, a * 1.3, b * 1.2), low(.97, a, b), r * 1.25, r, .028)      # sinews
    f.egg(wrist, (.15, .185, .165), e, back, .04).egg(low(.965, .10, .05), (.075, .075, .075), k=.04).egg(low(.975, -.11, .05), (.08, .08, .08), k=.04)
    for k in range(4): f.cone(wrist, finger(side, k, .08), .105, .078, .06)
    f.extra = lambda x, y, z: .006 * noise(x * 7, y * 7, z * 7, 2)
    return f


def wing_rail(side):
    shoulder, elbow, wrist, _, _ = WINGS[side]
    # It starts deep in the chest and runs straight out through the shoulder, so the skin spreads evenly around the root.
    d = unit(sub(elbow, shoulder))
    return Rail([(*sub(shoulder, mul(d, .55)), .52), (*shoulder, .48), (*mix(shoulder, elbow, .5), .34), (*elbow, .2), (*mix(elbow, wrist, .3), .22), (*mix(elbow, wrist, .7), .15), (*wrist, .16), (*finger(side, 1, .05), .08)], (mix(shoulder, elbow, .6), (.45, 0, side)), 240)


def fingers(m, claws, side):
    """Long bones with knuckles, a claw at each tip and a hooked thumb."""
    _, elbow, wrist, tips, _ = WINGS[side]
    steps, n = 11, 6
    for k in range(4):
        rows = []
        for i in range(steps + 1):
            t = i / steps
            p = finger(side, k, t)
            d = unit(sub(finger(side, k, min(1, t + .02)), finger(side, k, max(0, t - .02))))
            u, v = frame(d)
            r = lerp(.088, .020, t ** .8) * (1.35 if side < 0 and k == 0 else 1.15 if side < 0 else 1) * (1 + .55 * exp(-((t - .40) / .030) ** 2) + .55 * exp(-((t - .73) / .024) ** 2))
            c = mix(mul(EMERALD, .7), mul(BRONZE, .45), t)
            c = mul(c, 1 + .5 * (exp(-((t - .40) / .03) ** 2) + exp(-((t - .73) / .024) ** 2)))
            rows.append([m.point(add(p, add(mul(u, r * cos(tau * j / n)), mul(v, r * sin(tau * j / n)))), c) for j in range(n)])
        for a, b in zip(rows, rows[1:]):
            for j in range(n): m.face((a[j], a[(j + 1) % n], b[(j + 1) % n], b[j]), 0, True)
        tip = finger(side, k, 1)
        d = unit(sub(tip, finger(side, k, .95)))
        z = 2.0 if side < 0 and k == 0 else 1.3 if side < 0 else 1
        horn(claws, [sub(tip, mul(d, .05)), add(tip, mul(d, .12 * z)), add(tip, add(mul(d, .24 * z), (-.04 * z, -.05 * z, 0)))], (.030 * z, .022 * z, .002), (.012, .010, .009), (.13, .095, .062), 5, 3)
    d = unit(sub(wrist, elbow))
    for w, l in ((.06, .54), (-.10, .32)):
        a = add(wrist, mul(d, .06))
        horn(claws, [a, add(a, add(mul(d, l * .55), (l * .30, 0, w))), add(a, add(mul(d, l * .80), (l * .78, -l * .1, w * 1.5)))], (l * .17, l * .13, .003), (.012, .010, .009), (.13, .095, .062), 6, 5, flat=.75, side=(0, 0, 1))


def membrane(side, seed=1):
    """The skin of a wing as one sheet for each gap. Picture places run from the wrist (u 0) to the free edge (u 1)."""
    m, rng = Skin(), random.Random(seed)
    shoulder, elbow, wrist, tips, flank = WINGS[side]
    across, along = 24, 8
    def arm(t):       # from the wrist back to the elbow and down to the flank
        return spline([wrist, mix(wrist, elbow, .55), elbow, mix(elbow, flank, .55), flank], t * 4)
    edges = [(lambda t, k=k: finger(side, k, t)) for k in range(4)] + [arm]
    for k in range(4):
        a, b = edges[k], edges[k + 1]
        tears = [(rng.uniform(.08, .92), rng.uniform(.012, .035), rng.uniform(.03, .15)) for _ in range(7)]
        def end(v):
            sag = (.23 if k > 2 else .17 if side > 0 else .25) * (4 * v * (1 - v)) ** .72
            rip = sum(depth * max(0, 1 - abs(v - at) / wide) ** 1.3 for at, wide, depth in tears)
            return 1 - sag - rip - .012 * abs(noise(v * 26, k * 7.1, seed)) * sin(pi * v)
        nrm = unit(cross(sub(a(1), wrist), sub(b(.98), wrist)))
        rows = []
        for i in range(along + 1):
            row = []
            for j in range(across + 1):
                v = j / across
                t = lerp(.035, 1, (i / along) ** .9) * end(v)
                p = mix(a(t), b(t), v)
                full = sin(pi * v) * t
                # The skin fills with air and hangs in soft folds between the bones.
                p = add(p, mul(nrm, side * (.44 * full + .035 * sin(v * pi * 5 + k) * t * sin(pi * v) + .05 * noise(v * 3.2, t * 5, k + seed * 9) * sin(pi * v))))
                thin = clamp(.30 + .70 * sin(pi * v) ** .8) * lerp(.55, 1.15, smoothstep(0, .7, t)) * (1 - .55 * smoothstep(.86, 1, i / along))
                row.append(m.point(p, mul((1, 1, 1), thin), (lerp(.01, .99, (v + k) % 4 / 4 if False else v), lerp(.01, .99, i / along))))
            rows.append(row)
        for r0, r1 in zip(rows, rows[1:]):
            for j in range(across): m.face((r0[j], r0[j + 1], r1[j + 1], r1[j]), 0, True)
    # The small sail before the arm.
    rows = []
    for i in range(9):
        t = .95 * i / 8
        back = mix(shoulder, elbow, t * 2) if t < .5 else mix(elbow, wrist, t * 2 - 1)
        front = mix(add(shoulder, (.15, .1, 0)), wrist, t)
        rows.append([m.point(mix(back, front, j / 4 * (.82 - .25 * sin(pi * t))), (.8, .8, .8), (.1 + .8 * t, .2 + .6 * j / 4)) for j in range(5)])
    for r0, r1 in zip(rows, rows[1:]):
        for j in range(4): m.face((r0[j], r0[j + 1], r1[j + 1], r1[j]), 0, True)
    return m


def vein_picture(size=512, seed=4):
    """Thin skin with branching veins. Rows of linear colors, white is the plain skin."""
    rng = random.Random(seed)
    ink = [[0.0] * size for _ in range(size)]
    def line(x, y, a, wide, long):
        """x across, y toward the free edge."""
        steps = int(long * size)
        for i in range(steps):
            a += rng.uniform(-.055, .055) - a * .012
            x += sin(a) / size; y += cos(a) / size
            if not (0 <= x < 1 and 0 <= y < 1): return
            w = wide * (1 - .75 * i / steps)
            px, py = x * size, y * size
            reach = int(w * 1.6 + 1.5)
            for yy in range(int(py) - reach, int(py) + reach + 1):
                for xx in range(int(px) - reach, int(px) + reach + 1):
                    if 0 <= xx < size and 0 <= yy < size:
                        q = clamp(1.25 - hypot(xx - px, yy - py) / max(.7, w)) * clamp(w * 1.1, .25, 1)
                        if q > ink[yy][xx]: ink[yy][xx] = q
            if wide > 1.15 and rng.random() < (.022 if wide > 3 else .016):
                line(x, y, a + rng.choice((-1, 1)) * rng.uniform(.5, 1.0), wide * .60, long * (1 - i / steps) * .75)
    for k in range(6): line((k + .5) / 6 + rng.uniform(-.03, .03), .0, rng.uniform(-.10, .10), 4.6, 1.1)
    def color(x, y):
        v = ink[y][x]
        u, w = x / size, y / size
        blotch = .80 + .32 * fbm(u * 6, w * 6, 0, 4, 3) + .10 * noise(u * 50, w * 50, 0, 5)
        crease = .92 + .10 * sin(w * 60 + 6 * noise(u * 4, w * 3, 0, 9)) * noise(u * 9, w * 6, 0, 2)
        skin = mul(mix((.17, .026, .019), (.45, .098, .034), smoothstep(.05, .75, w) * (.6 + .4 * sin(pi * u))), blotch * crease)
        return mix(skin, (.040, .006, .007), v * .88)
    def rough(x, y): return clamp(.76 + .14 * fbm(x * 9 / size, y * 9 / size, 0, 4, 8) - .12 * ink[y][x])
    def glow(x, y):
        # Firelight through the skin: strong near the arm, dark along the bones and at the torn tips.
        u, w = x / size, y / size
        k = smoothstep(1.0, .12, w) ** 1.25 * (.45 + .55 * sin(pi * u) ** .7) * (.85 + .3 * fbm(u * 5, w * 5, 0, 3, 12)) * (1 - .72 * ink[y][x])
        return mul((1, .19, .035), clamp(k))
    return color, rough, glow


# ---- The broken tower ------------------------------------------------------------
STONES = [(.27, .25, .22), (.35, .315, .26), (.175, .175, .178), (.30, .245, .185), (.20, .172, .145)]
CELL_W, CELL_H, ACROSS, DOWN = 224, 112, 4, 8         # the painted stone faces, four in a row
KINDS = {"plain": range(0, 10), "cracked": range(10, 14), "streaked": range(14, 18), "mossy": range(18, 24), "scorched": range(24, 28), "scratched": range(28, 32)}


def stone_paint(k):
    """One rough-hewn stone face: rows of height, of linear color and of roughness. Row 0 is its upper edge."""
    kind = next(n for n, r in KINDS.items() if k in r)
    rng = random.Random(900 + k)
    u = rng.uniform
    chips = [(rng.choice((u(0, 2), 0, 2)), rng.choice((0, 1, u(0, 1))), u(.05, .17)) for _ in range(6)]
    chips = [(x, y, r) for x, y, r in chips if min(x, 2 - x, y, 1 - y) < .1]
    lichen = [(u(.1, 1.9), u(.08, .92), u(.03, .12), rng.random() < .35) for _ in range(rng.choice((1, 2, 3)) + (5 if kind == "mossy" else 0))]
    crack = [(u(.4, 1.6), 0, u(-.5, .5))] + ([(u(.2, 1.8), 1, u(-.6, .6))] if rng.random() < .5 else [])
    claws = [(u(.3, .8) + .20 * i, u(-.10, .04), u(.75, 1.05), u(.018, .030)) for i in range(4)]
    slant, warm = u(.25, .75), u(-1, 1)
    # Pits: ragged round holes, many small and a few large, often in groups.
    holes = [[0.0] * CELL_W for _ in range(CELL_H)]
    groups = [(u(0, 2), u(0, 1)) for _ in range(5)]
    for _ in range(95):
        g = rng.choice(groups)
        px, py = (g[0] + rng.gauss(0, .16), g[1] + rng.gauss(0, .12)) if rng.random() < .6 else (u(0, 2), u(0, 1))
        r, flat, lean, q = .008 + .034 * rng.random() ** 3.2, u(.5, 1), u(0, pi), u(0, 99)
        ca, sa = cos(lean), sin(lean)
        for j in range(max(0, int((py - 2 * r) * CELL_H)), min(CELL_H, int((py + 2 * r) * CELL_H) + 2)):
            for i in range(max(0, int((px - 2 * r) * CELL_H)), min(CELL_W, int((px + 2 * r) * CELL_H) + 2)):
                dx, dy = (i + .5) / CELL_H - px, (j + .5) / CELL_H - py
                d = hypot(dx * ca + dy * sa, (dy * ca - dx * sa) / flat) / r
                d += .38 * noise(q + dx / r * 1.3, dy / r * 1.3, 0, 7)
                holes[j][i] = max(holes[j][i], smoothstep(1.15, .55, d) * min(1, .45 + r * 18))
    heights, colors, roughs = [], [], []
    for j in range(CELL_H):
        hs, cs, rs = [], [], []
        y = (j + .5) / CELL_H
        for i in range(CELL_W):
            x = (i + .5) / CELL_H
            big = fbm(x * 1.7, y * 1.7, k * 3.1, 3, 200)
            mid = fbm(x * 6.5, y * 6.5, k * 3.1, 3, 210)
            gx, gy = x * .82 - y * .57, x * .57 + y * .82        # turned, so that the grid of the noise never shows
            grain = noise(gx * 27 + mid, gy * 27, k, 220) * .6 + noise(gy * 51, gx * 51 + mid, k, 221) * .4
            # The mason's blows leave flat facets with ridges between them.
            a = x * 3.1 + y * 1.6 + .5 * big; b = y * 4.2 - x * .9 + .5 * mid
            facet = noise(floor(a + .6 * noise(b * 1.3, k, 0, 5)) * 7.3, floor(b) * 3.7, k, 230)
            edge = min(x, 2 - x, y, 1 - y) + .040 * mid + .030 * big
            rim = smoothstep(-.01, .13, edge)
            pit = holes[j][i]
            h = .50 * rim + .20 * big + .11 * facet + .15 * mid + .045 * grain - .17 * pit
            hollow = .75 * pit
            for cx, cy, r in chips:
                q = smoothstep(r * 1.15, r * .75, hypot(x - cx, y - cy) + .05 * mid)
                h -= .22 * q; hollow = max(hollow, .15 * q)
            if kind == "cracked" or k % 5 == 2:
                for cx, end, lean in crack[:2 if kind == "cracked" else 1]:
                    down = y if end == 0 else 1 - y
                    q = clamp(1.4 - abs(x - cx - lean * down - .16 * fbm(down * 3.2, k, 0, 3, 250)) / (.017 * (1.15 - down * .8))) * smoothstep(1.0, .8, down)
                    h -= .30 * q; hollow = max(hollow, q)
            c = mix((.40, .395, .385), (.53, .49, .42), clamp(.5 + .5 * big + .25 * warm))
            c = mul(c, 1 + .32 * facet * .5 + .24 * mid + .20 * grain)
            rust = smoothstep(.12, .55, fbm(x * 2.3 + 9, y * 1.4, k * 2.7, 3, 260))
            c = mix(c, (.40, .25, .135), .42 * rust)
            rough = .84 + .06 * grain
            run = smoothstep(.02, .5, noise(x * 11, y * .55, k, 270) + .35 * noise(x * 29, y * .8, k, 271))      # rain
            run *= (.75 if kind == "streaked" else .26) * smoothstep(1.15, .1, y + .3 * mid)
            c = mix(c, mul(c, .30), run); rough -= .20 * run
            c = mul(c, lerp(.34, 1, smoothstep(0, .16, edge)) * (1 - .72 * clamp(hollow)))
            c = mix(c, (.62, .58, .50), .30 * smoothstep(.10, .15, edge) * smoothstep(.27, .18, edge) * clamp(.4 + mid))    # worn edges
            for lx, ly, r, gold in lichen:
                q = hypot(x - lx, (y - ly)) + .055 * mid + .02 * grain
                if q < r * 1.1:
                    q = smoothstep(r, r * .82, q) * (.55 + .45 * smoothstep(.2 * r, .8 * r, q)) * clamp(.75 + grain)
                    c = mix(c, (.52, .36, .085) if gold else (.47, .52, .40), .78 * q); h += .035 * q; rough = lerp(rough, .95, q)
            if kind == "mossy":
                q = smoothstep(.02, .32, .45 * mid + .75 * big + .38 * smoothstep(.5, 0, y) + .28 * smoothstep(.25, .0, edge) + .15 * hollow + .16 * grain - .17 + .06 * warm)
                tuft = .5 + .32 * noise(gx * 33 + 2 * mid, gy * 33, k, 280) + .22 * noise(gy * 61, gx * 61, k, 281)
                c = mix(c, mix((.006, .045, .024), (.028, .165, .078), tuft * clamp(.65 + .6 * mid)), .97 * q); h += q * (.09 + .08 * tuft); rough = lerp(rough, .97, q)
            if kind in ("scorched", "scratched"):
                q = smoothstep(-.25, .30, fbm(x * 1.5, y * 1.9, k * 5.3, 4, 290) + (.10 if kind == "scorched" else -.22))
                c = mix(c, mul((.030, .026, .024), 1 + .5 * grain), .90 * q); rough = lerp(rough, .72, q)
            if kind == "scratched":
                for x0, y0, long, wide in claws:
                    s = (y - y0) / long
                    if 0 < s < 1:
                        d = abs(x - x0 - slant * (y - y0) - .05 * sin(s * 3)) / (wide * sin(pi * s) ** .5 + .002)
                        if d < 1.9:
                            q = clamp(1.25 - d)
                            h += .10 * clamp(1 - abs(d - 1.35) * 2.2) - .36 * q
                            c = mix(c, (.60, .56, .49), .80 * q * (.7 + .3 * grain))
            hs.append(h); cs.append(tuple(clamp(v, .008, .85) for v in c)); rs.append(clamp(rough, .45, 1))
        heights.append(hs); colors.append(cs); roughs.append(rs)
    return heights, colors, roughs


def mortar_paint(size=256):
    """Crumbling mortar with the small stones that fill a wall, for places where the face has fallen away."""
    rng = random.Random(77)
    seeds = [(rng.random() * 9, rng.random() * 9, rng.random(), rng.uniform(.75, 1.25)) for _ in range(74)]
    heights, colors, roughs = [], [], []
    for j in range(size):
        hs, cs, rs = [], [], []
        for i in range(size):
            x, y = 9 * i / size, 9 * j / size
            wx, wy = x + .22 * noise(x * 2, y * 2, 0, 5), y + .22 * noise(x * 2, y * 2, 0, 6)
            near = sorted((hypot(wx - a, (wy - b) * 1.25) / e, k) for a, b, k, e in seeds)[:2]
            gap = near[1][0] - near[0][0]
            q = smoothstep(.10, .34, gap) * (1 if near[0][1] > .25 else 0)
            mid, grain = fbm(x * 1.6, y * 1.6, 0, 4, 20), noise((x - .6 * y) * 9, (y + .6 * x) * 9, 0, 21)
            pebble = smoothstep(.30, .55, noise(x * 5, y * 5, 0, 22)) * (1 - q)
            hs.append(.55 * q * (1 - .35 * near[0][0]) + .22 * mid + .05 * grain + .12 * pebble)
            c = mix(mul((.215, .195, .165), 1 + .45 * mid + .25 * grain), mul((.20, .185, .165), .55 + .8 * near[0][1]), q)
            c = mix(c, (.045, .070, .022), .7 * smoothstep(.12, .45, fbm(x * .7, y * .7, 0, 4, 23)))
            cs.append(mul(c, lerp(.42, 1, smoothstep(0, .16, abs(gap - .16) + (.1 if q < .01 else 0)))))
            rs.append(.95)
        heights.append(hs); colors.append(cs); roughs.append(rs)
    return heights, colors, roughs


def stone_rows(painted, across, strength):
    """Joins painted cells to rows of bytes for three pictures: color, bumps (green points down the picture) and roughness."""
    code = lambda x: int(255 * srgb((clamp(x),))[0] + .5)
    color, bumps, shine = [], [], []
    for first in range(0, len(painted), across):
        line = painted[first:first + across]
        high = len(line[0][0])
        for j in range(high):
            a, b, c = bytearray(), bytearray(), bytearray()
            for h, tint, rough in line:
                wide = len(h[0])
                for i in range(wide):
                    a += bytes(map(code, tint[j][i]))
                    dx = h[j][min(i + 1, wide - 1)] - h[j][max(i - 1, 0)]; dy = h[min(j + 1, high - 1)][i] - h[max(j - 1, 0)][i]
                    b += bytes(int(round(127.5 + 127.5 * v)) for v in unit((-dx * strength, -dy * strength, 1)))
                    c += bytes((255, int(255 * rough[j][i]), 0))
            color.append(bytes(a)); bumps.append(bytes(b)); shine.append(bytes(c))
    return color, bumps, shine


class Stones(Skin):
    """Stones with six faces. Each face has its own painted picture, and its corners their own colors."""
    def __init__(self):
        super().__init__()
        self.places = []

    def stone(self, c, rng, tint=None, back=True):
        """c: the lower four and the upper four corners."""
        tint = tint or mul(STONES[rng.randrange(5)], rng.uniform(.66, 1.25))
        ids = [self.point(p, tuple(clamp(a * b, 0, 1) for a, b in zip(tint, weather(p)))) for p in c]
        middle = mul(tuple(map(sum, zip(*c))), 1 / 8)
        for f in ((3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
            if not back and f == (0, 1, 5, 4): continue
            q = [c[i] for i in f]
            wide, high = length(sub(q[1], q[0])), length(sub(q[3], q[0]))
            k = pick(middle, rng, f == (4, 5, 6, 7))
            if tuple(f) in ((2, 3, 7, 6), (4, 5, 6, 7)) and middle[0] < -.7 and int(abs(sin(middle[0] * 91.7 + middle[1] * 47.3 + middle[2] * 13.1)) * 1000) % 100 < 46:
                k = KINDS["mossy"][int(abs(middle[0] * 37 + middle[1] * 61)) % 6]
                for i in f: self.colors[ids[i]] = tuple(a * b for a, b in zip((.25, .29, .25), weather(c[i])))
            part = clamp(wide / max(high, .01) / 2, .3, 1)
            u0 = rng.choice((0, 1 - part)); m = .012
            left, top = k % ACROSS, k // ACROSS
            l, r, a, b = (left + lerp(m, 1 - m, u0)) / ACROSS, (left + lerp(m, 1 - m, u0 + part)) / ACROSS, (top + 2 * m) / DOWN, (top + 1 - 2 * m) / DOWN
            self.face([ids[i] for i in f], 1 if middle[0] > .1 else 0)
            self.places.append(((l, b), (r, b), (r, a), (l, a)))


PAWS = [p[3] for p in FORE + HIND]


def weather(p):
    """What years, rain and a dragon do to the color of the wall at a place."""
    x, y, z = p
    wash = 1 + .26 * fbm(x * .8, y * .8, z * .8, 3, 61)
    soot = max(exp(-((x - q[0]) ** 2 + (z - q[2]) ** 2 + .8 * (y - q[1]) ** 2) / .62) for q in PAWS) * clamp(.95 + .5 * noise(x * 3, y * 3, z * 3, 62))
    damp = smoothstep(.4, -3.2, x) * clamp(.55 + .6 * fbm(x * .9, y * .9, z * .9, 3, 63)) + .45 * smoothstep(-1.0, -4.0, y)
    c = mix((1, 1, 1), (.52, .66, .46), clamp(damp))
    return mul(c, wash * (1 - .74 * clamp(soot)))


def pick(p, rng, upper):
    """The kind of painted face for a stone at p."""
    near = min(length(sub(p, q)) for q in PAWS)
    if near < 1.05 and rng.random() < .85: return rng.choice(KINDS["scratched" if rng.random() < .55 else "scorched"])
    shade = smoothstep(1.2, -2.8, p[0])
    if rng.random() < .08 + .62 * shade + (.12 if upper else 0): return rng.choice(KINDS["mossy"])
    luck = rng.random()
    return rng.choice(KINDS["scorched" if luck < .07 else "cracked" if luck < .27 else "streaked" if luck < .50 else "plain"])


def wall_top(a):
    """Height of the parapet at an angle in degrees, 0 toward the valley (+X), 90 toward the camera."""
    a = (a + 180) % 360 - 180
    if -40 < a < 42: return 1.0
    if 42 <= a < 52: return .67
    if 52 <= a < 62: return .34
    if 62 <= a < 172: return 0.0
    if a >= 172 or a < -160: return .67
    if -160 <= a < -135: return 1.34
    return 2.0 if int((a + 135) // 16) % 2 == 0 else 1.0


def ground(x, z):
    r, a = hypot(x, z), atan2(z, x) * 180 / pi
    return 1.015 if r > 2.98 and -40 < a < 42 else .015


def block(m, a0, a1, y0, y1, r0, r1, rng, shake=.030):
    """One stone in a round wall: eight corners, each a little off, some standing out and some worn back."""
    gap, out = rng.uniform(.012, .024) / r1, rng.uniform(-.045, .035)
    c = []
    for y in (y0 + rng.uniform(.008, .020), y1 - rng.uniform(.008, .020)):
        for a, r in ((a0 + gap, r0), (a1 - gap, r0), (a1 - gap, r1 + out), (a0 + gap, r1 + out)):
            a += rng.uniform(-shake, shake) * .30 / r1; q = r + rng.uniform(-shake, shake) * .7
            c.append((q * cos(a), y + rng.uniform(-shake, shake) * .30, q * sin(a)))
    m.stone(c, rng, back=y1 > .01)


def wall_ring(m, rng, y, course, n, keep=lambda deg: True, r0=TOWER - .5, r1=TOWER, first=0.0, last=tau, before=()):
    """One course of stones of very different lengths. Returns its joints, so that the next course does not repeat them."""
    best, room = None, -1
    for _ in range(14):
        wide = [rng.choice((rng.uniform(.5, .8), rng.uniform(.9, 1.2), rng.uniform(1.3, 1.75))) for _ in range(n)]
        at, cuts = first + (rng.uniform(0, .2) if last - first > 6 else 0), []
        for w in wide: cuts.append(at); at += w * (last - first) / sum(wide)
        cuts.append(at)
        inner = cuts[1:-1]
        space = min((abs(a - b) for a in inner for b in before), default=1)
        if space > room: best, room = cuts, space
    for a0, a1 in zip(best, best[1:]):
        if not keep(((a0 + a1) / 2 * 180 / pi) % 360): continue
        if course > .42 and rng.random() < .22:       # two flat stones instead of a tall one
            h = y + course * rng.uniform(.38, .62)
            block(m, a0, a1, y, h, r0, r1, rng); block(m, a0, a1, h, y + course, r0, r1, rng)
        else: block(m, a0, a1, y, y + course, r0, r1, rng)
    return best[1:-1]


def tower():
    m, rng, inner = Stones(), random.Random(31), random.Random(77)
    y, joints = 0, ()
    for row, course in enumerate((.36, .48, .34, .50, .32)):      # the top of the wall, with stones that have fallen out
        lost = (.62, .34, .14, .05, 0)[row]
        y -= course
        if row < 3: wall_ring(m, inner, y, course, 19, lambda deg: 58 < deg < 136, TOWER - .72, TOWER - (.20, .16, .14)[row])
        joints = wall_ring(m, rng, y, course, (27, 24, 28, 23, 27)[row], lambda deg: not (66 < deg < 128 and rng.random() < lost) and not (row == 0 and 60 < deg < 172 and rng.random() < .25), before=joints)
    for r0, r1 in ((TOWER - .80, TOWER - .41), (TOWER - .40, TOWER + .03)):      # the parapet
        joints = ()
        for row in range(3): joints = wall_ring(m, rng, row * .334, .334, 17 if r1 < TOWER else (28, 24, 30)[row], lambda deg: row * .334 + .1 <= wall_top(deg), r0, r1, before=joints)
    # Its teeth, each laid to its own width. Some have lost a stone at the top.
    teeth = [(-160 + 180 / pi * .02, -135, 1)] + [(-135 + 32 * k, -119 + 32 * k, 3) for k in range(3)]
    for a0, a1, high in teeth:
        a0, a1 = a0 * pi / 180, a1 * pi / 180
        for row in range(3, 3 + high):
            for r0, r1 in ((TOWER - .80, TOWER - .41), (TOWER - .40, TOWER + .03)):
                cut = lerp(a0, a1, rng.choice((.36, .5, .64)))
                parts_ = [(a0, cut), (cut, a1)] if high == 3 and rng.random() < .75 else [(a0, a1)] if high == 3 else [(a0, cut), (cut, a1)]
                for k, (b0, b1) in enumerate(parts_):
                    if row == 5 and len(parts_) == 2 and k == int(a0 * 10) % 2 and rng.random() < .7: continue
                    block(m, b0, b1, row * .334, row * .334 + .334, r0, r1, rng)
    x = -3.6                                       # flagstones
    while x < 3.5:
        w, z = rng.uniform(.6, .95), -3.7 + rng.uniform(0, .4)
        while z < 3.7:
            d = rng.uniform(.75, 1.35)
            if hypot(x + w / 2, z + d / 2) < TOWER - .42 and not (z > 2.3 and rng.random() < .3):
                lift = [rng.uniform(-.016, .012) for _ in range(4)]
                flat = ((x + .014, z + .014), (x + .014, z + d - .014), (x + w - .014, z + d - .014), (x + w - .014, z + .014))
                flat = [(a * k, b * k) for a, b in flat for k in (min(1, (TOWER - .30) / hypot(a, b)),)]
                m.stone([(a, -.13, b) for a, b in flat] + [(a, .006 + e, b) for (a, b), e in zip(flat, lift)], rng)
            z += d
        x += w
    return m


def wall_piece(seed):
    """An eighth of the wall, three courses high, for the rest of the tower."""
    m, rng = Stones(), random.Random(seed)
    y, joints = 0, ()
    for course in (.34, .50, .36): joints = wall_ring(m, rng, y, course, 3, first=0, last=tau / 8, before=joints); y += course
    return m


def tower_heart():
    """The filling of the wall: rubble and mortar, set back behind the stones."""
    m = Skin(); m.now = (.8, .8, .8)
    profile = [(TOWER - .06, -8.5), (TOWER - .06, -2.0), (TOWER - .10, -1.30), (TOWER - .32, -.95), (TOWER - .46, -.12), (0, -.12)]
    n, rows, far = 24, [], 0
    for k, (r, y) in enumerate(profile):
        if k: far += hypot(r - profile[k - 1][0], y - profile[k - 1][1])
        rows.append([m.point((r * cos(tau * i / n), y, -r * sin(tau * i / n)), None, (i * 18 / n, -far * .72)) for i in range(n + 1)])
    for a, b in zip(rows, rows[1:]):
        for i in range(n):
            q = (a[i], a[i + 1], b[i + 1], b[i])
            m.face(q if b is not rows[-1] else q[:3], 0, True)
    for k in range(40):                             # inside the parapet
        a0, a1 = k * tau / 40, (k + 1) * tau / 40
        top = min(wall_top(a0 * 180 / pi + 1), wall_top(a1 * 180 / pi - 1)) - .07
        if top > 1.5: top = 1.76
        if top < .1: continue
        r0, r1 = TOWER - .74, TOWER - .05
        c = [m.point((r * cos(a), y, r * sin(a)), None, (a * 2.6 + (.5 if r == r0 else 0), -y * .72 + (.4 if r == r0 else 0))) for y in (-.10, top) for a, r in ((a0, r0), (a1, r0), (a1, r1), (a0, r1))]
        for f in ((3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)): m.face([c[i] for i in f], 0)
    return m


def rubble(where, seed=5):
    """Fallen stones. where lists (x, y, z, size)."""
    m, rng = Stones(), random.Random(seed)
    for x, y, z, k in where:
        w, h, d = k * rng.uniform(.9, 1.5), k * rng.uniform(.55, .9), k * rng.uniform(.8, 1.1)
        turn = (rng.uniform(-14, 14), rng.uniform(0, 360), rng.uniform(-14, 14))
        c = []
        for b in (0, h):
            for sx, sz in ((-1, -1), (-1, 1), (1, 1), (1, -1)):
                p = tuple(v + k * rng.uniform(-.13, .13) for v in (sx * w / 2, b, sz * d / 2))
                c.append(add(rotate(p, turn), (x, y, z)))
        m.stone(c, rng)
    return m


def banner_cloth(wide=1.25, long=2.7, seed=2):
    """Hangs from y = 0 along x, torn at its foot."""
    m, rng = Skin(), random.Random(seed)
    nx, ny = 26, 15
    rips = [(rng.uniform(-.5, .5), rng.uniform(.03, .08), rng.uniform(.25, .95)) for _ in range(8)]
    def foot_(u): return long * (1 - .10 * abs(noise(u * 9, 3, seed)) - .06 * (1 + noise(u * 22, 1, seed))) - sum(h * max(0, 1 - abs(u - at) / w) for at, w, h in rips)
    rows = []
    for j in range(ny + 1):
        row = []
        for i in range(nx + 1):
            u = i / nx - .5
            y = max(.5, foot_(u)) * j / ny
            t = y / long
            row.append(m.point((u * wide * (1 - .10 * t), -y, .16 * t * sin(u * 9 + t * 3.5) + .55 * t * t + .05 * sin(u * 21 + t * 6) * t), (1, 1, 1), (u + .5, clamp(t, .004, .996))))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for i in range(nx): m.face((a[i], a[i + 1], b[i + 1], b[i]), 0, True)
    return m


def banner_color(u, v, wide=1.25, long=2.7):
    """A pale tower with a ring over it on dark red."""
    u, y = u - .5, v * long
    c = (.34, .018, .014)
    tx, ty = u * wide, y - 1.05
    keep = abs(tx) < .20 and -.12 < ty < .55 or (abs(tx) < .27 and -.32 < ty <= -.12 and (abs(tx) < .06 or .13 < abs(tx)))
    ring = .115 < hypot(tx, ty + .58) < .165
    if (keep and not (abs(tx) < .07 and ty > .28)) or ring or .44 < abs(u) < .475: c = (.56, .34, .10)
    dirt = .66 + .42 * fbm(u * 5, y * 3, 0, 4, 7) + .25 * (1 - v) + .10 * noise(u * 90, y * 40, 0, 2)
    return mul(c, clamp(dirt, .22, 1.1))


# ---- Valley, town, mountains and sky ------------------------------------------------
def land(x, z):
    """Height of the valley floor below the tower. The river winds across it."""
    r = hypot(x, z)
    river = -170 - .22 * x + 38 * sin(x * .011 + .6)
    bank = smoothstep(9, 34, abs(z - river) / (1 + .0012 * r))
    y = -62 + 5 * fbm(x * .012, z * .012, 0, 4, 3) + 26 * smoothstep(120, 460, abs(z - river)) * (.55 + .45 * noise(x * .006, z * .006, 0, 7))
    y = lerp(-66, y, bank)
    return y + 55 * smoothstep(50, 5, r) + 5 * fbm(x * .06, z * .06, 0, 3, 9) * smoothstep(90, 10, r)


MIDDLE = -110.0         # the way the camera looks, in degrees like atan2(z, x)


def spread(k):
    """-1 to 1 becomes -180 to 180 degrees, with most steps in front of the camera."""
    return 180 * (.34 * k + .66 * k ** 5)


def valley():
    """A wedge of land in front of the camera. Slot 0 land, 1 water."""
    m = Skin()
    na, nr = 50, 22
    rows = []
    for j in range(nr + 1):
        r = 5 + 895 * (j / nr) ** 2.1
        row = []
        for i in range(na + 1):
            a = (MIDDLE + spread(2 * i / na - 1)) * pi / 180
            x, z = r * cos(a), r * sin(a)
            y = land(x, z)
            field = noise(floor(x / 26 + .4 * noise(x * .01, z * .01)), floor(z / 19), 0, 5)
            green = mix((.030, .046, .026), (.075, .066, .030), clamp(.5 + .8 * field))
            wood = smoothstep(.02, .22, fbm(x * .016, z * .016, 0, 4, 21))
            c = mix(green, (.010, .022, .018), wood)
            y += wood * 3.2 * (1 + noise(x * .35, z * .35, 0, 4)) * smoothstep(30, 70, r)
            far = 1 - exp(-r / 520)
            row.append(m.point((x, y, z), mul(c, .30 * (1 - far * .6)), (i / na, j / nr)))
        rows.append(row)
    ids = rows
    for a, b in zip(ids, ids[1:]):
        for i in range(na): m.face((a[i], a[i + 1], b[i + 1], b[i]), 0, True)
    return m


VALLEY_W, VALLEY_H, VALLEY_TOP = 2048, 512, .25      # the painted valley: around, outward, and the brightness of a white point


def valley_color(a, r, sun, town_at):
    """The dusky floor of the valley at an angle in degrees and a distance: fields, hedges, woods, a road and a river. town_at is (degrees, distance)."""
    x, z = r * cos(a * pi / 180), r * sin(a * pi / 180)
    da = (a - sun + 180) % 360 - 180
    c = (.013, .021, .021)
    wood = smoothstep(.06, .18, fbm(x * .016, z * .016, 0, 4, 21))
    if r > 60:
        # Fields lie in crooked rows. Every row has its own width.
        px, pz = x + 14 * noise(x * .008, z * .008, 0, 31), z + 14 * noise(x * .008, z * .008, 0, 32)
        p, q = px * .94 + pz * .34, -px * .34 + pz * .94
        row = floor(q / 74); fq = q / 74 - row
        luck = random.Random(row * 7 + 1); wide, slide = luck.uniform(46, 96), luck.uniform(0, 90)
        col = floor((p + slide) / wide); fp = (p + slide) / wide - col
        own = random.Random(row * 131 + col * 17); kind = own.random()
        c = (.012, .022, .018) if kind < .34 else (.021, .025, .015) if kind < .56 else (.030, .025, .016) if kind < .74 else (.017, .016, .016) if kind < .88 else (.010, .017, .018)
        c = mul(c, own.uniform(.8, 1.2) * (1 + .10 * noise(x * .05, z * .05, 0, 6)))
        if kind > .5: c = mul(c, 1 + .12 * sin((p if own.random() < .5 else q) * 1.1))
        edge = min(min(fq, 1 - fq) * 74, min(fp, 1 - fp) * wide)
        bush = 2.6 + 1.6 * noise(x * .13, z * .13, 0, 41)
        c = mix(c, (.0045, .0085, .0085), smoothstep(bush + 1.6, bush, edge) * (.9 if own.random() < .8 else .3))
    c = mix(c, mul((.0055, .0105, .0105), 1 + .35 * noise(x * .12, z * .12, 0, 5)), wood)
    # The road comes from the near end of the valley, passes the village and goes on to the hills.
    turn, far_ = town_at
    way = turn + spline([(-20.0,), (-15.0,), (-2.2,), (-1.0,), (-7.0,), (-3.0,), (-8.0,)], clamp((r - 200) / 700) * 6)[0] + .25 * sin(r * .045)
    off = abs((a - way + 180) % 360 - 180) * pi / 180 * r
    c = mix(c, (.050, .043, .038), smoothstep(5.2, 3.2, off) * .75 * smoothstep(120, 200, r) * (1 - .5 * wood))
    c = mul(c, 2.0)      # the last light of the sky, so that fields and hedges can be seen
    # A far river, and the near one below the tower. Both hold the last light of the sky.
    b = (a - MIDDLE + 180) % 360 - 180
    bed = 655 + 48 * sin(b * .115 + .9) + 20 * sin(b * .29 + 2)
    water = smoothstep(11, 8.5, abs(r - bed) - 3 * noise(b * .5, 0, 0, 8)) * smoothstep(75, 45, abs(b))
    water = max(water, smoothstep(15, 11, abs(z - (-170 - .22 * x + 38 * sin(x * .011 + .6)))))
    shine = exp(-(da / 34) ** 2)
    c = mix(c, mix((.016, .027, .034), (.170, .078, .036), shine * (.75 + .25 * noise(x * .06, z * .02, 0, 9))), water * .85)
    glow = exp(-(hypot(x - far_ * cos(turn * pi / 180), z - far_ * sin(turn * pi / 180)) / 58) ** 2)
    c = add(c, mul((.040, .0140, .0026), glow))
    return mix(c, (.017, .027, .034), .72 * smoothstep(430, 900, r) * (1 - .55 * water))


def valley_rows(first, last, sun, town_at):
    tone_ = lambda v: int(clamp(srgb((clamp(v / VALLEY_TOP),))[0]) * 255 + .5)
    out = []
    for y in range(first, last):
        r = 5 + 895 * ((y + .5) / VALLEY_H) ** 2.1
        out.append(bytes(tone_(v) for x in range(VALLEY_W) for v in valley_color(MIDDLE + spread(2 * (x + .5) / VALLEY_W - 1), r, sun, town_at)))
    return out


# Three chains of mountains, painted. Each: radius, height of the highest peak, floor, first and last degree of its picture, seed,
# peaks as (degrees to the right, width, strength), haze color, haze on the crest and at the foot, trees up to this part of the height, how deep water cuts.
CHAINS = [(2100, 545, -80, .5, 13.0, 23, [(5, 7.5, 1.0), (11, 4, .74), (-10, 7, .60), (19, 7, .60), (28, 5, .52), (-24, 6, .48), (34, 4, .42)], (.158, .108, .100), .55, .84, 0, .30),
          (1500, 300, -75, -4.5, 8.5, 11, [(-19, 8, 1.0), (14, 8, .80), (0, 6, .60), (25, 6, .60), (-31, 5, .66), (31, 4, .52)], (.058, .062, .074), .30, .70, .34, .26),
          (900, 100, -70, -6.0, 3.6, 5, [(-26, 6, 1.0), (22, 7, .80), (8, 5, .62), (-9, 5, .62), (33, 4, .72)], (.018, .029, .037), .20, .60, .92, .12)]
TILE, RANGE_W, RANGE_GRID, RANGE_DEEP = 72, 2048, 480, 200      # degrees of one picture, its width, and the cells of the land behind it
RANGE_TOP = .5          # brightness of a white point of the picture
CHAIN_ROWS = [round((c[4] - c[3]) * RANGE_W / TILE / 8) * 8 for c in CHAINS]


def eroded(k, nx=RANGE_GRID, ny=RANGE_DEEP, turns=70):
    """Heights of one chain. The land rises, and running water cuts valleys, side ridges and gullies into it.
    Goes around in x. y runs away from the viewer. Row 0 and the last row stay low."""
    radius, high, _, _, _, seed, peaks, *_, cut = CHAINS[k]
    cell = radius * TILE * pi / 180 / nx
    lift, z = [], []
    for y in range(ny):
        for x in range(nx):
            a = (x / nx - .5) * TILE
            strong = .30 + .70 * max(w * exp(-(((a - at + 36) % TILE - 36) / wide) ** 2) for at, wide, w in peaks)
            c, s_ = cos(tau * x / nx) * 5, sin(tau * x / nx) * 5
            middle = .56 + .13 * noise(c, s_, 0, seed)
            off = (y / (ny - 1) - middle) / (middle if y / (ny - 1) < middle else 1 - middle)
            strong *= max(0, 1 - off * off) ** .8 * (1 + .35 * noise(c * 2.2, s_ * 2.2, y * .05, seed + 1))
            lift.append(max(0, strong))
            z.append(strong * 2 + .8 * noise(c * 9, s_ * 9, y * .11, seed + 2) + .8 * noise(x * .9, y * .9, 0, seed + 3) + 2)
    n = nx * ny
    for i in list(range(nx)) + list(range(n - nx, n)): z[i] = 0.0
    root = 2 ** .5
    unit_ = high / 20                                # the land rises this much in one turn, before the water cuts
    steep = cell * .95
    around_ = [(((x - 1) % nx) - x, ((x + 1) % nx) - x) for x in range(nx)]
    for turn in range(turns):
        to, far = [-1] * n, [1.0] * n
        for y in range(1, ny - 1):
            for x in range(nx):
                i = y * nx + x; l, r = around_[x]; h = z[i]
                best, where, long = 0.0, -1, 1.0
                for q in (i + l, i + r, i - nx, i + nx):
                    d = h - z[q]
                    if d > best: best, where = d, q
                b2 = best * root
                for q in (i + l - nx, i + r - nx, i + l + nx, i + r + nx):
                    d = h - z[q]
                    if d > b2: b2, where, long = d, q, root
                to[i], far[i] = where, long
        order = sorted(range(nx, n - nx), key=z.__getitem__)
        water = [1.0] * n
        for i in reversed(order):
            if to[i] >= 0: water[to[i]] += water[i]
        for i in order:
            q = to[i]
            h = z[i] + lift[i] * unit_
            if q >= 0:
                f = cut * sqrt(water[i]) / far[i]
                h = (h + f * z[q]) / (1 + f)
                top = z[q] + steep * far[i]
                if h > top: h = top
            z[i] = h
    most = max(z)
    return [v * high / most for v in z], cell


def finer(z, nx, ny, by):
    """A smooth enlargement, around in x."""
    parts_ = []
    for f in range(by):
        t = f / by
        parts_.append((-.5 * t + t * t - .5 * t ** 3, 1 - 2.5 * t * t + 1.5 * t ** 3, .5 * t + 2 * t * t - 1.5 * t ** 3, -.5 * t * t + .5 * t ** 3))
    wide = []
    for y in range(ny):
        row = z[y * nx:(y + 1) * nx]; line = []
        for x in range(nx):
            p, q, r, w = row[x - 1], row[x], row[(x + 1) % nx], row[(x + 2) % nx]
            line += [a * p + b * q + c * r + d * w for a, b, c, d in parts_]
        wide.append(line)
    out = []
    for y in range(ny - 1):
        p, q, r, w = wide[max(y - 1, 0)], wide[y], wide[y + 1], wide[min(y + 2, ny - 1)]
        for a, b, c, d in parts_: out.append([a * e + b * f + c * g + d * h for e, f, g, h in zip(p, q, r, w)])
    return out


def paint_range(k):
    """One chain as rows of its picture (top first), and the height of its skyline in every column, in degrees.
    Evening light, cool shadow, snow, scree, trees and haze are all painted in, so every view shows them alike."""
    radius, high, floor_, low_, top_, seed, _, haze, haze_top, haze_foot, trees, _ = CHAINS[k]
    z, cell = eroded(k)
    nx, ny, by = RANGE_GRID, RANGE_DEEP, 3
    sun = unit((-.80, -.42, .36))                    # right, away from the viewer, up
    # Long evening shadows, looked up on the coarse land.
    flat = hypot(sun[0], sun[1]); sx, sy, rise = sun[0] / flat, sun[1] / flat, sun[2] / flat * cell
    shade = []
    for y in range(ny):
        for x in range(nx):
            h, light = z[y * nx + x], 1.0
            for step in range(1, 46):
                yy = int(y + sy * step + .5)
                if yy < 0 or yy >= ny: break
                over = z[yy * nx + int(x + sx * step + .5) % nx] - h - rise * step
                if over > 0: light = min(light, 1 - over / (.06 * step * cell + .4 * cell))
                if light <= 0: light = 0.0; break
            shade.append(light)
    # How far a place lies below or above its surroundings: gullies are dark and keep snow.
    def blur(v, r):
        for _ in range(2):
            out = []
            for y in range(ny):
                row = v[y * nx:(y + 1) * nx]; total = sum(row[i % nx] for i in range(-r, r + 1))
                for x in range(nx):
                    out.append(total / (2 * r + 1)); total += row[(x + r + 1) % nx] - row[x - r]
            v = out; out = [0.0] * len(v)
            for x in range(nx):
                col = [v[min(max(y, 0), ny - 1) * nx + x] for y in range(-r, ny + r + 1)]; total = sum(col[:2 * r + 1])
                for y in range(ny): out[y * nx + x] = total / (2 * r + 1); total += col[y + 2 * r + 1] - col[y]
            v = out
        return v
    dip = [(a - b) / cell for a, b in zip(z, blur(z, 4))]
    big, lit, deep = finer(z, nx, ny, by), finer(shade, nx, ny, by), finer(dip, nx, ny, by)
    fx, fy, step = nx * by, len(big), cell / by
    # Rock ribs and ledges finer than the water could cut.
    for y in range(fy):
        row = big[y]
        for x in range(fx):
            h = row[x] / high
            if h < .02: continue
            c = x / fx * 256
            edge = min(1, min(x, fx - x) / 24)         # fades where the picture joins itself
            rib = ridged(c * .62 + .3 * noise(x * .05, y * .05, 0, seed), y * .085, 0, 4, seed + 7, .6) - .45
            row[x] += rib * cell * (1.25 if h > .35 else .75) * edge * min(1, h * 6)
    tone_ = lambda v: int(clamp(srgb((clamp(v / RANGE_TOP),))[0]) * 255 + .5)
    known = {}
    def hue_at(y, x):
            if (y, x) in known: return known[y, x]
            a, b, row = big[max(y - 1, 0)], big[min(y + 1, fy - 1)], big[y]
            h = clamp(row[x] / high)
            nx_, ny_ = (row[x - 1] - row[(x + 1) % fx]) / (2 * step), (a[x] - b[x]) / (2 * step)
            m = 1 / sqrt(nx_ * nx_ + ny_ * ny_ + 1)
            light = max(0, (nx_ * sun[0] + ny_ * sun[1] + sun[2]) * m) * clamp(lit[y][x])
            hollow = deep[y][x]
            grain = noise(x * .31, y * .31, 0, seed + 9)
            band = .5 + .5 * noise(x * .02, row[x] / cell * .9 + x * .012, 0, seed + 4)
            c = mix((.20, .175, .165), (.36, .31, .275), band * .55 + .25 + .25 * grain)
            scree = smoothstep(.56, .72, m) * smoothstep(.50, .25, h) * smoothstep(.4, -.4, hollow)
            c = mix(c, (.37, .33, .30), scree * .8)
            if trees: c = mix(c, mul((.030, .046, .034), 1 + .5 * grain), smoothstep(trees + .10, trees - .06, h + .10 * grain - .03 * hollow) * smoothstep(*((.50, .62) if k == 1 else (.30, .46)), m + .05 * grain))
            line_ = .52 - .035 * hollow * (1 if hollow < 0 else .4) * -1 + .10 * noise(x * .02, y * .03, 0, seed + 5)
            snow = smoothstep(line_, line_ + .10, h - .02 * hollow) * smoothstep(.40, .56, m + .08 * grain - .03 * hollow)
            if k == 2: snow = 0
            c = mix(c, (.86, .88, .93), snow * .94)
            sky = (.55 + .45 * m) * clamp(1 + .11 * hollow, .35, 1.25)
            c = tuple(q * (e * light + g * sky) for q, e, g in zip(c, (.88, .30, .095), (.046, .082, .128)))
            f = lerp(haze_foot, haze_top, smoothstep(0, .75, h))
            known[y, x] = c = tuple(q * (1 - f) + e * f for q, e in zip(c, haze))
            return c
    # From the viewer outward, column by column. Nearer land hides what lies behind it.
    rows_, scale_ = CHAIN_ROWS[k], RANGE_W / TILE
    picture, skyline = [bytearray(RANGE_W * 3) for _ in range(rows_)], []
    for px in range(RANGE_W):
        x = (px + .5) / RANGE_W * fx - .5
        x0 = floor(x); t = x - x0; x1 = (x0 + 1) % fx; x0 %= fx
        done, best, last = rows_, -90.0, None          # rows are filled from the bottom up
        for y in range(fy):
            r = radius + (y - fy * .5) * step
            h = floor_ + big[y][x0] * (1 - t) + big[y][x1] * t
            e = atan2(h - .95, r) * 180 / pi
            if e <= best: last = None if e < best - .05 else last; continue
            hue = mix(hue_at(y, x0), hue_at(y, x1), t)
            up_to = (top_ - e) * scale_
            first = max(0, int(up_to + .5))
            from_ = (top_ - best) * scale_
            for row in range(first, done):
                q = clamp((from_ - row - .5) / max(1e-6, from_ - up_to)) if last else 1
                c = mix(last, hue, q) if last else hue
                picture[row][px * 3:px * 3 + 3] = bytes(tone_(v) for v in c)
            done, best, last = min(done, first), e, hue
        for row in range(done): picture[row][px * 3:px * 3 + 3] = picture[min(done, rows_ - 1)][px * 3:px * 3 + 3]
        skyline.append(best)
    return [bytes(r) for r in picture], skyline


def range_card(k, skyline):
    """A bent wall that carries the picture. Its upper edge follows the skyline."""
    radius, low_, top_ = CHAINS[k][0], CHAINS[k][3], CHAINS[k][4]
    scale_, n = RANGE_W / TILE, len(skyline)
    skyline = skyline + [skyline[0]]
    skyline[0] = skyline[-1] = (skyline[0] + skyline[-2]) / 2
    keep = {i * n // 24 for i in range(25)}
    def split(a, b):
        # Keeps every corner that stands off a straight line by about a dot.
        at, off = None, (.9, .9, 1.5)[k] / scale_
        for i in range(a + 1, b):
            d = abs(skyline[i] - lerp(skyline[a], skyline[b], (i - a) / (b - a)))
            if d > off: at, off = i, d
        if at: keep.add(at); split(a, at); split(at, b)
    marks = sorted(keep)
    for a, b in zip(marks, marks[1:]): split(a, b)
    m, before = Skin(), None
    high_, begin = sum(CHAIN_ROWS), sum(CHAIN_ROWS[:k])
    for i in sorted(keep):
        a = (MIDDLE + (i / n - .5) * TILE) * pi / 180
        pair = []
        for e in (low_, skyline[i]):
            pair.append(m.point((radius * cos(a), .95 + radius * tan_(e), radius * sin(a)), None, (clamp(i / n, .0003, .9997), (begin + clamp((top_ - e) * scale_, .6, CHAIN_ROWS[k] - .6)) / high_)))
        if before: m.face((before[0], pair[0], pair[1], before[1]), 0, True)
        before = pair
    return m


def town(cx, cz, seed=3, count=84):
    """Small gabled houses along the river. Slots: 0 walls, 1 roofs, 2 lit windows, 3 embers and burning roofs. Also returns places of fires."""
    m, rng, used, fires = Skin(), random.Random(seed), [], []
    tries = 0
    while len(used) < count and tries < 9000:
        tries += 1
        r = abs(rng.gauss(0, 1)) * 26 + 2
        a = rng.uniform(0, tau)
        x, z = cx + r * cos(a) * 1.5, cz + r * sin(a) * .8
        w, d, h = rng.uniform(3, 4.6), rng.uniform(4.2, 7), rng.uniform(2.6, 4.8)
        if any(hypot(x - u, z - v) < (w + d + e) * .42 for u, v, e in used) or land(x, z) < -64.5: continue
        used.append((x, z, w + d))
        y, turn = land(x, z) - .6, rng.choice((0, 90)) + rng.uniform(-14, 14) + 20
        house = Skin()
        house.now = mul((.16, .12, .085), rng.uniform(.6, 1.2))
        house.join(box(w, h + .6, d), slot=0)
        house.now = mul((.070, .034, .024), rng.uniform(.6, 1.4))
        top = h + .6
        p = [house.point(q) for q in ((-w * .58, top - .3, -d * .54), (w * .58, top - .3, -d * .54), (w * .58, top - .3, d * .54), (-w * .58, top - .3, d * .54), (0, top + w * .62, -d * .54), (0, top + w * .62, d * .54))]
        burning = rng.random() < (.42 if hypot(x - cx + 14, z - cz) < 17 else .06) and len(fires) < 14
        for f in ((3, 5, 4, 0), (1, 4, 5, 2)): house.face([p[i] for i in f], 3 if burning else 1)
        for f in ((0, 4, 1), (2, 5, 3)): house.face([p[i] for i in f], 0)
        for side in (-1, 1):
            for k in range(2):
                if rng.random() < .75:
                    zz, yy = (k - .5) * d * .5, 1.4 + (h - 2.4) * rng.random()
                    q = [house.point((side * (w / 2 + .03), yy + b, zz + a_)) for a_, b in ((-.42, 0), (.42, 0), (.42, 1.0), (-.42, 1.0))]
                    house.face(q[::-1] if side > 0 else q, 2)
            if rng.random() < .85:
                q = [house.point((a_, 1.6 + b, side * (d / 2 + .03))) for a_, b in ((-.42, 0), (.42, 0), (.42, 1.0), (-.42, 1.0))]
                house.face(q if side > 0 else q[::-1], 2)
        m.join(house, (x, y, z), (0, turn, 0))
        if burning: fires.append((x, y + top + 1, z))
    # A church in the middle.
    y = land(cx, cz) - .5
    church = Skin(); church.now = (.17, .15, .125)
    church.join(box(6, 9, 14), (0, 0, 0)).join(box(5, 17, 5), (0, 0, 9))
    church.now = (.05, .034, .03)
    church.join(lathe([(3.9, 0), (0, 12)], 4, smooth=False), (0, 17, 9), (0, 45, 0), slot=1)
    r = [church.point(q) for q in ((-3.4, 9, -7.2), (3.4, 9, -7.2), (3.4, 9, 7), (-3.4, 9, 7), (0, 14, -7.2), (0, 14, 7))]
    for f in ((3, 5, 4, 0), (1, 4, 5, 2)): church.face([r[i] for i in f], 1)
    m.join(church, (cx, y, cz), (0, 25, 0))
    return m, fires


def flame_tongues(seed=2):
    """A ragged fire for one burning roof: a wide low bed, a few bent tongues and loose licks. All lean with the wind.
    Its picture runs from the bed (0) to the tips (1)."""
    m, rng = Skin(), random.Random(seed)
    for k in range(9):
        h = rng.uniform(1.0, 2.4) if k < 5 else rng.uniform(2.4, 5.2)
        w = rng.uniform(1.3, 2.3) if k < 5 else rng.uniform(.6, 1.2)
        px, pz, wind, bend = rng.uniform(-3, 3), rng.uniform(-2.6, 2.6), rng.uniform(.25, .75) * h, rng.uniform(-.5, .5)
        horn(m, [(px, -1, pz), (px + bend, h * .3, pz), (px - bend + wind * .4, h * .65, pz + bend), (px + wind, h, pz)],
             (w * .7, w * .75, w * .35, .03), (1, .46, .10), (.75, .10, .012), 5, 4, count=8)
    return m


def roof_fire(size=64):
    """Rows of linear color for the fires on the roofs: pale gold in the bed, orange, then deep red at the tips, in uneven licks."""
    rows = []
    for y in range(size):
        line = []
        for x in range(size):
            u, v = x / size, (y + .5) / size
            heat = 1.12 - v * 1.05 + .30 * noise(u * 5, v * 3.2, 0, 3) + .16 * noise(u * 11, v * 7, 0, 4) - .22 * abs(2 * u - 1)
            c = mix((.10, .010, .002), (.62, .115, .012), smoothstep(.02, .40, heat))
            c = mix(c, (.90, .34, .050), smoothstep(.38, .72, heat))
            line.append(mix(c, (1.0, .66, .20), smoothstep(.92, 1.30, heat)))
        rows.append(line)
    return rows


# ---- Fire breath --------------------------------------------------------------------
FLAME_W, FLAME_H, STRIPS = 512, 768, 6      # one strip of the picture for each kind: core, two of flame, outer, smoke, halo
JET = 11.6                                  # length of the jet


def fire_ramp(x):
    """Color of a flame from its cool edge (0) to its core (1)."""
    stops = [(0, (.16, .005, .001)), (.30, (.60, .034, .002)), (.56, (1, .150, .008)), (.80, (1, .37, .036)), (1, (1, .78, .30))]
    for (a, c), (b, d) in zip(stops, stops[1:]):
        if x <= b: return mix(c, d, clamp((x - a) / (b - a)))
    return stops[-1][1]


def flame_strip(k):
    """Rows of RGBA for one strip. The root of the tongue is on the left, its torn tip on the right."""
    high, rows = FLAME_H // STRIPS, []
    code = lambda x: int(255 * clamp(srgb((clamp(x),))[0]) + .5)
    for j in range(high):
        line = bytearray()
        for i in range(FLAME_W):
            u, v = (i + .5) / FLAME_W, 2 * (j + .5) / high - 1
            rim = smoothstep(1, .90, abs(v)) * smoothstep(0, .03, u) * smoothstep(1, .97, u)
            if k == 5:
                a = exp(-(v / .42) ** 2) * smoothstep(0, .25, u) * smoothstep(1, .45, u) * rim
                line += bytes((code(1), code(.24), code(.025), int(255 * a * .30)))
                continue
            # The noise is drawn out along the stream and folded, which makes hooks and fingers.
            fx, fy = u * 4.2, v * 1.7
            wx, wy = fbm(fx * .8, fy * .9, 0, 3, 50 + k), fbm(fx * .8, fy * .9, 0, 3, 70 + k)
            n = fbm(fx + 1.1 * wx, fy + .9 * wy, 0, 5, 90 + k, .55) * 1.7
            wide = .95 * (u + .015) ** .42 * (1 - u) ** .5 * 1.25
            middle = .22 * sin(u * 5 + k * 2) * u
            d = 1 - abs(v - middle) / max(wide, .02)
            wisp = fbm(fx * 2.6 + 1.5 * wx, fy * 5.2 + 1.3 * wy, 0, 3, 150 + k)
            f = d + n * (.18 + .75 * u) + wisp * (.10 + .42 * u) - .10 - .42 * smoothstep(.55, 1, u)
            if k == 4:
                a = smoothstep(0, 1.0, f) * rim * .62
                lit = .5 + .5 * n
                line += bytes((code(.030 + .05 * lit), code(.018 + .02 * lit), code(.014 + .010 * lit), int(255 * a)))
                continue
            strands = 1 - abs(fbm(fx * 1.5 + 1.6 * wx, fy * 3.4 + 1.2 * wy, 0, 4, 120 + k)) * 2.4
            heat = (.10 + .62 * smoothstep(.05, 1.0, f) + .19 * strands * smoothstep(.02, .35, f) + .16 * wisp) * (1.30, .97, .88, .58)[k] * (1 - .42 * u) + (.55, .20, .16, 0)[k] * (1 - u) ** 4 * smoothstep(.1, .8, d)
            holes = smoothstep(-.35, .15, strands + .8 * d)
            a = smoothstep(-.02, (.42, .50, .54, .66)[k], f) * lerp(1, holes, .85 if k else .2) * rim * (1, .94, .92, .84)[k]
            line += bytes([code(c) & 252 for c in fire_ramp(clamp(heat))] + [int(255 * a)]) if a > .004 else bytes((120, 8, 0, 0))
        rows.append(bytes(line))
    return rows


def jet_axis(t):
    """Middle of the jet in the space of the mouth: +X ahead, +Y up, +Z to the camera."""
    return (JET * t, 1.35 * t ** 2.4 + .16 * sin(t * 9) * t, .30 * sin(t * 6 + 1) * t)


def jet_wide(t): return .07 + 1.95 * max(t, 0) ** 1.05


def outlines(picture, steps=28):
    """For each strip and place along it, how far the paint reaches to both sides (-1 to 1)."""
    high, out = FLAME_H // STRIPS, []
    for k in range(STRIPS):
        rows, reach = picture[k * high:(k + 1) * high], []
        for i in range(steps):
            inked = [j for j in range(high) if max(rows[j][int(i * FLAME_W / steps) * 4 + 3:int((i + 1) * FLAME_W / steps) * 4:4]) > 9]
            reach.append((2 * inked[0] / high - 1 - .02, 2 * (inked[-1] + 1) / high - 1 + .02) if inked else (-.02, .02))
        out.append(reach)
    return out


def tongue(m, shape, rng, kind, t0, reach, q, angle, spin, peel=0.0, fat=1.0, steps=14, fade=1.0):
    """One ribbon of flame that is swept along the jet at a share q of its radius, winds around it and may peel off."""
    rows, tilt, twist = [], rng.uniform(-.55, .55), rng.uniform(-.8, .8)
    line = []
    for i in range(steps + 1):
        k = i / steps
        t = t0 + reach * k
        c, r = jet_axis(t), jet_wide(t) * q
        a = angle + spin * k
        away = peel * k ** 2.0
        line.append(add(c, (0, r * sin(a) + away + .10 * r * sin(k * 7 + angle), r * cos(a) * .8)))
    for i, p in enumerate(line):
        k = i / steps
        d = unit(sub(line[min(i + 1, steps)], line[max(i - 1, 0)]))
        face = unit((0, sin(tilt + twist * k), cos(tilt + twist * k)))      # mostly toward the camera
        across = unit(cross(face, d))
        half = fat * (.10 + .78 * jet_wide(t0 + reach * k * .75))
        near = [shape[kind][int(clamp(k * len(shape[kind]) + o, 0, len(shape[kind]) - 1))] for o in (-2, -1, 0, 1)]
        low, top = max(-1, min(q[0] for q in near)), min(1, max(q[1] for q in near))
        rows.append([m.point(add(p, add(mul(across, -v * half), mul(face, -.22 * half * v * v))), (1, 1, 1, fade), (.004 + .992 * k, (kind + .5 + v * .485) / STRIPS)) for v in (low, (low + top) / 2, top)])
    for a, b in zip(rows, rows[1:]):
        for j in range(2): m.face((a[j], a[j + 1], b[j + 1], b[j]), 0, True)


def fire_layers(picture, project, seed=2, most=7, cell=.004):
    """The jet as sheets of painted flame, from the back to the front. `project` takes a point of the jet to the picture of the
    camera. A realistic picture follows a line of sight through no more than eight sheets, so a tongue joins only where
    fewer than `most` lie on every line through it."""
    rng, shape, deep = random.Random(seed), outlines(picture), {}
    names = {n: Skin() for n in ("Fire Halo", "Fire Smoke", "Fire Back", "Fire Middle", "Fire Core", "Fire Front")}
    u = rng.uniform
    def add_(name, *args, room=0, **more):
        one = Skin(); tongue(one, shape, rng, *args, **more)
        flat, cells = [project(p) for p in one.points], set()
        for f in one.faces:
            q = [flat[i] for i in f]
            for x in range(floor(min(a[0] for a in q) / cell), floor(max(a[0] for a in q) / cell) + 2):
                for y in range(floor(min(a[1] for a in q) / cell), floor(max(a[1] for a in q) / cell) + 2):
                    s = [(b[0] - a[0]) * (y * cell - a[1]) - (b[1] - a[1]) * (x * cell - a[0]) for a, b in zip(q, q[1:] + q[:1])]
                    if all(v >= 0 for v in s) or all(v <= 0 for v in s): cells.add((x, y))
        if any(deep.get(c, 0) >= most - room for c in cells): return False
        for c in cells: deep[c] = deep.get(c, 0) + 1
        names[name].join(one); return True
    add_("Fire Halo", 5, .0, 1.0, .0, 0, 0, fat=1.5)
    for k in range(6): add_("Fire Core", 0, .055 * k, u(.30, .42), u(.05, .26), 2.4 * k, u(-1.2, 1.2), 0, u(.42, .62) + (.35 if k == 0 else 0), room=2)
    for k in range(60): add_("Fire Middle", 1 + k % 2, u(.02, .66), u(.34, .52), u(.2, .7), 2.4 * k, u(-1.6, 1.6), u(-.1, .3), u(.48, .78), room=2)
    for k in range(60):                             # along the rims, so that the core stays in sight
        up = k % 3 != 2
        add_("Fire Front", 1 + k % 3 if up else 3, u(.24, .70), u(.18, .34), u(.72, 1.0), (pi / 2 if up else -pi / 2) + u(-.6, .6), u(-.7, .7), u(.2, .9) if up else u(-.3, .1), u(.26, .46), room=1, steps=10)
    n = 0
    for k in range(40):
        if n < 10: n += add_("Fire Front", 1 + k % 3, .27 + .067 * (k % 10), u(.13, .24), u(.8, 1.1), pi / 2 + u(-.6, .6), u(-.5, .5), u(.7, 1.7), u(.20, .36), steps=8)
    for k in range(80): add_("Fire Back", 3 if k % 4 else 2, u(.05, .62), u(.32, .55), u(.65, 1.0), 2.4 * k, u(-1.3, 1.3), u(-.1, .6), u(.55, .85))
    n = 0
    for k in range(40):
        if n < 6: n += add_("Fire Smoke", 4, u(.46, .68), u(.36, .5), u(1.0, 1.45), u(.7, 2.3), u(-.5, .5), u(.7, 2.1), u(.45, .75), steps=8, fade=.95)
    return names


def sparks(seed=6, count=300):
    """Glowing bits that fly along with the jet and drift up from it."""
    m, rng = Skin(), random.Random(seed)
    for _ in range(count):
        t = rng.random() ** .7 * 1.05
        a, q = rng.uniform(0, tau), abs(rng.gauss(0, .75)) + .2
        c, r = jet_axis(t), jet_wide(t) * q
        p = add(c, (0, r * sin(a) + .9 * rng.random() ** 2 * t, r * cos(a) + .3))
        d = unit((1, .55 * sin(a) + rng.uniform(-.2, .7), 0))
        long, wide = rng.uniform(.03, .11) * (1.6 if rng.random() < .15 else 1), rng.uniform(.009, .018)
        n = mul((-d[1], d[0], 0), wide)
        m.face([m.point(x) for x in (sub(p, mul(d, long)), sub(p, n), add(p, mul(d, long * .5)), add(p, n))], 0)
    return m


SUN_WAY = 0.0           # set by the scene: direction of the sunset, in degrees like atan2(z, x)
SKY_TOP = .9           # brightness of a white point of the sky picture


def sky_place(u, v, middle):
    """Picture place to angle and height above the horizon. More detail lies in front of the camera."""
    k = 2 * u - 1
    a = middle + 180 * (.36 * k + .64 * k ** 3)
    e = -9 + 99 * (.42 * v + .58 * v ** 2.2)
    return a, e


def sky_color(a, e, sun):
    """Linear color of the dusk sky."""
    da = abs((a - sun + 180) % 360 - 180)
    near = exp(-(da / 46) ** 2)
    h = max(e, 0)
    low = mix((.30, .165, .135), (1.42, .50, .105), near)
    mid = mix((.135, .150, .165), (.70, .270, .110), near)
    high = mix((.018, .092, .125), (.060, .130, .145), near)
    top = (.006, .040, .062)
    c = mix(low, mid, smoothstep(0, 9, h))
    c = mix(c, high, smoothstep(5, 24, h))
    c = mix(c, top, smoothstep(20, 62, h))
    glow = exp(-((da / 17) ** 2 + ((e - 1.5) / 7) ** 2))
    c = add(c, mul((.95, .44, .10), glow))
    if e > .4:
        # Long clouds on a flat layer, lit from below by the sun that has just gone.
        def cloud(aa, ee):
            d = 1 / tan_(max(ee, .4) + 2.6)
            x, z = d * cos(aa * pi / 180), d * sin(aa * pi / 180)
            s, c_ = sin(sun * pi / 180), cos(sun * pi / 180)
            p, q = x * c_ + z * s, -x * s + z * c_
            q += .25 * noise(p * 1.3, q * 1.3, 0, 77)
            return .5 + .5 * fbm(p * .95 + 3.1, q * 2.1 + 1.7, 0, 6, 41, .56) * 1.75
        n = cloud(a, e)
        thick = smoothstep(.50, .80, n) * smoothstep(.4, 4, e) * (1 - .55 * smoothstep(38, 70, e))
        if thick > 0:
            under = clamp((n - cloud(a, e + 1.6)) * 3.2 + .42)
            fire = mix((.34, .14, .105), (1.30, .42, .115), near)
            shade = mix((.030, .055, .070), (.17, .085, .070), near)
            lit = mix(shade, fire, under * (1 - smoothstep(14, 50, h) * .72))
            c = mix(c, lit, thick * .86)
    return tuple(k * w for k, w in zip(c, (.50, .47, .56)))


def tan_(degrees): return sin(degrees * pi / 180) / cos(degrees * pi / 180)


def sky_dome(radius, middle):
    m = Skin()
    nu, nv = 36, 12
    rows = []
    for j in range(nv + 1):
        row = []
        for i in range(nu + 1):
            a, e = sky_place(i / nu, j / nv, middle)
            a, e = a * pi / 180, min(e, 89.8) * pi / 180
            row.append(m.point((radius * cos(e) * cos(a), radius * sin(e), radius * cos(e) * sin(a)), None, (i / nu, 1 - j / nv)))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for i in range(nu): m.face((a[i], a[i + 1], b[i + 1], b[i]), 0, True)
    return m
