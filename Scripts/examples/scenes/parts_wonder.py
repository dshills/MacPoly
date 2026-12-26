"""The people of our own Wonderland, designed freshly from Lewis Carroll's book (public domain).

Every figure is fitted to the rest pose of a rig from character_add, so all ready moves work on it.
Skin is smooth, while cloth, fur and hair are cut in clear facets. Colors live in the points, so a whole figure
needs only a few plain materials in a game."""
from scenes.parts_lanternexplorer import Tint, put, strap, curve, fix
from kit import *
import json
import uuid


def rgb(code):
    """A screen color as the linear color MacPoly works with."""
    v = [int(code[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    return tuple(c / 12.92 if c <= .04045 else ((c + .055) / 1.055) ** 2.4 for c in v)


MATERIALS = {  # name: roughness, metallic, more settings
    "Wonder Skin": (.55, 0, dict(subsurface=.2, subsurfaceColor=[1, .4, .25])),
    "Wonder Cloth": (.88, 0, {}), "Wonder Hair": (.5, 0, {}), "Wonder Eye": (.42, 0, dict(clearcoat=.25)),
    "Wonder Glint": (.3, 0, dict(emissive=[1.5, 1.5, 1.4])), "Wonder Gold": (.26, 1, {}), "Wonder Leather": (.4, 0, {}),
    "Wonder Porcelain": (.2, 0, dict(clearcoat=.5)), "Wonder Tea": (.1, 0, {}), "Wonder Glow": (.5, 0, dict(emissive=[2.2, 1.25, .5])),
}
SKIN_, CLOTH, HAIR, EYE, GLINT, GOLD, LEATHER, PORCELAIN, TEA, GLOW = range(10)


def wonder_materials(s):
    for name, (rough, metal, more) in MATERIALS.items(): s.material(name, (1, 1, 1), rough, metal, **more)


def figure(s, name, m, at=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
    """Add a mesh that uses the materials above, with only those it needs."""
    if not getattr(m, "cut", False): simple(orient(m))
    used = sorted(set(m.slots))
    names = list(MATERIALS)
    m.slots = [used.index(k) for k in m.slots]
    put(s, name, m, [names[k] for k in used], at, rot, scale)
    if not hasattr(s, "shapes"): s.shapes = {}
    s.shapes[name] = [add(rotate(p, rot) if any(rot) else p, at) for p in m.points], at, rot
    return name


class Paint(Tint):
    """A colored mesh that remembers which faces already look the right way (`keep`), such as linings and patches."""
    def __init__(self, now=(1, 1, 1)):
        super().__init__(now)
        self.keep = set()

    def join(self, other, *args, **more):
        base = len(self.faces)
        super().join(other, *args, **more)
        self.keep |= {base + i for i in getattr(other, "keep", ())}
        return self

    def sure(self, start):
        """The faces added since `start` keep their side."""
        self.keep |= set(range(start, len(self.faces)))
        return self


def orient(m):
    """Give neighboring faces the same winding, and turn each closed or open part so that it faces away from its own middle."""
    edges = {}
    for i, f in enumerate(m.faces):
        for a, b in zip(f, f[1:] + f[:1]): edges.setdefault((min(a, b), max(a, b)), []).append(i)
    seen, keep, given = [False] * len(m.faces), getattr(m, "keep", ()), list(m.faces)
    for start in range(len(m.faces)):
        if seen[start]: continue
        seen[start], part, todo = True, [], [start]
        while todo:
            i = todo.pop()
            part.append(i)
            f = m.faces[i]
            for a, b in zip(f, f[1:] + f[:1]):
                for j in edges[(min(a, b), max(a, b))]:
                    if seen[j]: continue
                    g = m.faces[j]
                    if (a, b) in zip(g, g[1:] + g[:1]): m.faces[j] = g[::-1]
                    seen[j] = True
                    todo.append(j)
        sure = next((i for i in part if i in keep), None)
        if sure is not None:
            if m.faces[sure] != given[sure]:
                for i in part: m.faces[i] = m.faces[i][::-1]
            continue
        middle = mul(tuple(map(sum, zip(*(m.points[k] for i in part for k in m.faces[i])))), 1 / sum(len(m.faces[i]) for i in part))
        if getattr(m, "around", None): middle = m.around(middle)
        if sum(dot(cross(sub(m.points[f[1]], m.points[f[0]]), sub(m.points[f[2]], m.points[f[0]])), sub(m.points[f[0]], middle)) for f in (m.faces[i] for i in part)) < 0:
            for i in part: m.faces[i] = m.faces[i][::-1]
    return m


def simple(m):
    """Split bent and many-sided faces into triangles, and drop faces without area."""
    faces, slots, smooth = [], [], []
    for f, slot, soft in zip(m.faces, m.slots, m.smooth):
        p = [m.points[i] for i in f]
        if len(f) == 3: parts = [f]
        elif len(f) == 4:
            a, b = (f[:3], (f[0],) + tuple(f[2:])), (tuple(f[1:]), (f[3],) + tuple(f[:2]))
            parts = a if length(sub(p[0], p[2])) <= length(sub(p[1], p[3])) else b
            if all(length(cross(sub(m.points[h[1]], m.points[h[0]]), sub(m.points[h[2]], m.points[h[0]]))) > 1e-9 for h in (*a, *b)) and \
               dot(m.normal(parts[0]), m.normal(parts[1])) > .995 and dot(m.normal(a[0]), m.normal(a[1])) > .9 and dot(m.normal(b[0]), m.normal(b[1])) > .9: parts = [f]
        else:
            now = getattr(m, "now", None)
            if now is not None: m.now = m.colors[f[0]]
            c = m.point(mul(tuple(map(sum, zip(*p))), 1 / len(f)))
            if now is not None: m.now = now
            parts = [(f[k], f[(k + 1) % len(f)], c) for k in range(len(f))]
        for h in parts:
            if len(h) == 3 and length(cross(sub(m.points[h[1]], m.points[h[0]]), sub(m.points[h[2]], m.points[h[0]]))) < 1e-10: continue
            faces.append(tuple(h)); slots.append(slot); smooth.append(soft)
    m.faces, m.slots, m.smooth = faces, slots, smooth
    return m


def unpinch(m):
    """Give each fan of faces round a point its own copy, where fans touch only at that point."""
    round_ = {}
    for i, f in enumerate(m.faces):
        for k, v in enumerate(f): round_.setdefault(v, []).append((i, f[k - 1], f[(k + 1) % len(f)]))
    for v, left in round_.items():
        first = True
        while left:
            fan = [left.pop()]
            reach, grew = set(fan[0][1:]), True
            while grew:
                grew = False
                for e in left[:]:
                    if reach & set(e[1:]):
                        reach |= set(e[1:]); fan.append(e); left.remove(e); grew = True
            if not first:
                m.now = m.colors[v]
                new = m.point(m.points[v])
                for i, _, _ in fan: m.faces[i] = tuple(new if q == v else q for q in m.faces[i])
            first = False
    return m


def facet(m, vary=.10, up=.16, seed=1, slots=None):
    """Cut a mesh into flat faces, each with its own shade; what looks up is lighter."""
    simple(orient(m))
    rng, out, shared = random.Random(seed), Paint(), {}
    for f, slot, smooth in zip(m.faces, m.slots, m.smooth):
        if slots is not None and slot not in slots:
            ids = []
            for i in f:
                out.now = m.colors[i]
                if i not in shared: shared[i] = out.point(m.points[i])
                ids.append(shared[i])
            out.face(ids, slot, smooth)
            continue
        k = 1 + up * m.normal(f)[1] + rng.uniform(-vary, vary)
        c = mul(tuple(map(sum, zip(*(m.colors[i] for i in f)))), k / len(f))
        out.now = tuple(clamp(x) for x in c)
        out.face([out.point(m.points[i]) for i in f], slot, False)
    out.cut = True
    return unpinch(out)


# ---- Faces -----------------------------------------------------------------
class Head:
    """A head as a surface around a middle. bumps: (direction, width, height), each pushes the skin out or in."""
    def __init__(self, middle, radii, bumps=(), jaw=.0):
        self.c, self.r, self.bumps, self.jaw = middle, radii, [(unit(d), w, h) for d, w, h in bumps], jaw

    def at(self, n, lift=0.0):
        n = unit(n)
        low = smoothstep(.1, -1, n[1])
        p = (n[0] * self.r[0] * (1 - self.jaw * low), n[1] * self.r[1], n[2] * self.r[2] * (1 - .4 * self.jaw * low))
        out = lift + sum(h * exp(-(acos(clamp(dot(n, d), -1, 1)) / w) ** 2) for d, w, h in self.bumps)
        return add(self.c, add(p, mul(n, out)))

    def skin(self, m, color, sides=28, rings=18, slot=SKIN_, blush=None):
        before = len(m.points)
        rows = [[self.at((sin(pi * i / rings) * sin(tau * k / sides), -cos(pi * i / rings), sin(pi * i / rings) * cos(tau * k / sides))) for k in range(sides)] for i in range(1, rings)]
        m.now = color
        ids = m.grid(rows, True, slot, True)
        for n, row, t in (((0, -1, 0), ids[0], -1), ((0, 1, 0), ids[-1], 1)):
            c = m.point(self.at(n))
            for k in range(sides): m.face((c, row[k], row[(k + 1) % sides])[::t], slot, True)
        if blush:
            for i in range(before, len(m.points)):
                n = unit(sub(m.points[i], self.c))
                k = sum(a * exp(-(acos(clamp(dot(n, unit(d)), -1, 1)) / w) ** 2) for d, w, a in blush[1])
                m.colors[i] = mix(color, blush[0], clamp(k))

    def patch(self, m, x, y, w, h, color, slot=EYE, lift=.002, rings=3, sides=18, shape=None, dome=0.0):
        """An oval on the skin. x, y: where a ray from the middle through (x, y, 1) meets it; w, h: its half size in the same measure."""
        m.now = color
        rows = []
        for i in range(1, rings + 1):
            t = i / rings
            row = []
            for k in range(sides):
                a = tau * k / sides
                u, v = cos(a) * t, sin(a) * t
                if shape: u, v = shape(u, v)
                row.append(self.at((x + u * w, y + v * h, 1), lift + dome * (1 - t * t)))
            rows.append(row)
        ids = m.grid(rows, True, slot, True)
        c = m.point(self.at((x, y, 1), lift + dome))
        for k in range(sides): m.face((c, ids[0][k], ids[0][(k + 1) % sides]), slot, True)
        for row in ids[1:]: pass
        return rows[-1]

    def line(self, m, points, radius, color, slot=EYE, lift=.001, steps=12):
        m.now = color
        path = curve([self.at((x, y, 1), lift) for x, y in points], steps)
        r = [radius * (.35 + .65 * sin(pi * min(1, max(0, i / steps)))) for i in range(steps + 1)]
        m.join(tube(path, r, 6), slot=slot)


def wear(s, name, *objects):
    for o in objects: s.tool("rig_shape_weights", object=o, skeleton=f"{name} Rig")


def swing(s, name, thing, waist, hem, follow=.42, wide=.25):
    """Weights for a skirt or coat tail: the hips carry it, and each leg takes its own side along a little, more toward the hem."""
    points, at, rot = s.shapes[thing]
    back = lambda p: rotate(p, rot) if any(rot) else p
    low = [i + 1 for i, p in enumerate(points) if p[1] - at[1] < waist]  # MacPoly counts points from one
    grad = lambda bone, a, b, ids: s.calls.append(("rig_weight_tool", dict(object=thing, tool="gradient", bone=bone, start=list(add(back(a), at)), end=list(add(back(b), at)), vertexIDs=ids)))
    grad("Hips", (0, 90, 0), (0, -900, 0), low)
    side = unit((1, -.6, 0))
    for sign, leg in ((1, "L"), (-1, "R")):
        ids = [i for i in low if (rotate(sub(points[i - 1], at), (0, -rot[1], 0))[0] if any(rot) else points[i - 1][0] - at[0]) * sign > .004]
        grad(f"Thigh.{leg}", (sign * wide / follow, hem, 0), (0, lerp(hem, waist, .55), 0), ids)


def hold(s, name, bone, *objects, **more):
    for o in objects: s.tool("object_attach_to_bone", action="attach", object=o, bone=bone, character=f"{name} Rig", clip="At Rest", frame=0, **more)


def heart_shape(size, thick=.0015, slot=CLOTH):
    """A flat heart in the XY plane."""
    pts = [(16 * sin(a) ** 3, 13 * cos(a) - 5 * cos(2 * a) - 2 * cos(3 * a) - cos(4 * a)) for a in (tau * k / 48 for k in range(48))]
    m = Paint()
    front = [m.point((x * size / 32, y * size / 32, thick)) for x, y in pts]
    c = m.point((0, 0, thick))
    for k in range(48): m.face((c, front[(k + 1) % 48], front[k]), slot)
    m.sure(0)
    m.colors = []  # takes the color of the mesh it joins
    return m


def watch(size=.058):
    """A pocket watch that always says six. It hangs from the origin."""
    m = Paint(rgb("#ffc65c"))
    r = size
    m.join(lathe([(0, -.011), (r * .9, -.011), (r, -.006), (r, .008), (r * .90, .012), (r * .86, .009)], 24, crease=60), (0, -r * 1.35, 0), (90, 0, 0), slot=GOLD)
    m.now = rgb("#fff8e6")
    m.join(lathe([(0, .0085), (r * .87, .0085), (r * .87, .004)], 24, crease=30), (0, -r * 1.35, 0), (90, 0, 0), slot=EYE)
    m.now = rgb("#2a2140")
    for k in range(12):
        a, l = tau * k / 12, (.70 if k % 3 else .62)
        m.join(tube([(sin(a) * r * l, -r * 1.35 + cos(a) * r * l, .0095), (sin(a) * r * .78, -r * 1.35 + cos(a) * r * .78, .0095)], .0016 if k % 3 else .0028, 4), slot=CLOTH)
    m.join(tube([(0, -r * 1.35 - r * .42, .011), (0, -r * 1.35, .011)], .0026, 5), slot=CLOTH)
    m.join(tube([(0, -r * 1.35, .012), (0, -r * 1.35 + r * .66, .012)], .0020, 5), slot=CLOTH)
    m.now = rgb("#ffc65c")
    m.join(torus(r * .20, r * .055, 12, 6), (0, -r * .16, 0), (90, 0, 0), slot=GOLD)
    return m


# ---- The Cheshire Cat -----------------------------------------------------------------------
CAT = [(-.44, .070, -.10), (-.37, .10, -.04), (-.30, .15, 0), (-.14, .165, .01), (.03, .160, .01), (.17, .180, .02)]  # rump to neck, lying down


def cat_head():
    night, stripe = rgb("#22426b"), rgb("#58c7bd")
    h = Head((0, 0, 0), (.185, .150, .150), [((.7, -.35, .6), .42, .030), ((-.7, -.35, .6), .42, .030), ((0, -.18, 1), .20, .016)])
    rng, m = random.Random(4), Paint(night)
    m.around = lambda p: h.c
    h.skin(m, night, 28, 18, HAIR)
    m.paint(lambda p, c: mix(c, stripe, .9 * (sin(26 * atan2(p[0], .10 + p[1] + .06)) > .55) * (p[1] > .02) * (p[2] < .115)) if m else c)
    for s in (-1, 1):
        ear = Paint(night)
        ear.join(lathe([(.062, 0), (.046, .045), (.018, .105), (0, .120)], 7, crease=0), slot=HAIR)
        ear.bend(lambda x, y, z: (x, y, z * .55))
        m.join(ear, (s * .108, .100, -.01), (0, 0, -24 * s))
        m.now = stripe
        m.join(fix(sphere(1, 6, 4).bend(lambda x, y, z: (.026 * x * (1 - .5 * y), .040 * y, .010 * z))), (s * .124, .142, .018), (0, 0, -24 * s), slot=HAIR)
    for s in (-1, 1):  # eyes like two moons
        h.patch(m, s * .40, .22, .20, .185, rgb("#ffe07a"), EYE, .003, 3, 20, dome=.006)
        h.patch(m, s * .40, .215, .055, .160, rgb("#141020"), EYE, .011, 2, 14)
        h.patch(m, s * .40 + .07, .30, .035, .035, (1, 1, 1), GLINT, .013, 1, 8)
        h.line(m, [(s * .18, .30), (s * .34, .42), (s * .62, .34)], .006, rgb("#101c34"), lift=.007)
    h.patch(m, 0, .02, .070, .045, rgb("#f08a6a"), EYE, .004, 2, 10, lambda u, v: (u * (1 + .5 * v), v), .008)
    # The grin: the moon lying on its back, with far too many teeth.
    def grin(u, lift=.004):
        x = u * .98
        up, down = -.10 + .30 * u * u, -.52 + .74 * u * u
        return [h.at((x, lerp(up, down, t), 1), lift + .004 * sin(pi * t)) for t in (0, .5, 1)]
    n = 22
    for k in range(n):
        a, b = grin(lerp(-1, 1, (k + .06) / n)), grin(lerp(-1, 1, (k + .94) / n))
        m.now = rgb("#fff9e4")
        for i in range(2): m.face([m.point(p) for p in (a[i + 1], b[i + 1], b[i], a[i])], EYE)
    m.now = rgb("#101c34")
    back = [grin(lerp(-1.04, 1.04, k / n), .0015) for k in range(n + 1)]
    m.grid([[row[i] for row in back] for i in (2, 1, 0)], False, EYE, True)
    mid = [grin(lerp(-1, 1, k / n), .0095)[1] for k in range(n + 1)]
    m.join(tube(mid, .0022, 4), slot=EYE)
    for s in (-1, 1):
        for y, l in ((-.02, .15), (-.10, .165), (-.18, .14)):
            m.now = stripe
            a = h.at((s * .55, y, 1), 0)
            m.join(tube([a, add(a, (s * l * .55, .014 + (y + .1) * .1, 0)), add(a, (s * l, (y + .10) * .7, -.030))], [.0024, .0018, .0006], 4), slot=HAIR)
    return m


def cat_ring(i, path, radii):
    """One stripe of the torso."""
    m = Paint((rgb("#22426b"), rgb("#58c7bd"))[i % 2])
    p = path[i * 4:i * 4 + 5]
    r = [radii[i * 4 + j] for j in range(5)]
    m.join(tube(p, [r[0], r[1], r[2] * 1.01, r[3], r[4]], 28), slot=HAIR)
    return m


def cat(s, name="Cheshire Cat", at=(0, 0, 0), turn=0, scale=1.0):
    """A cat stretched on a velvet cushion."""
    n = 11
    path = curve(CAT, n * 4)
    radii = [lerp(.075, .125, sin(pi * min(1, .10 + .80 * i / (n * 4))) ** .7) for i in range(n * 4 + 1)]
    names = []
    def lay(label, m, p=(0, 0, 0), r=(0, 0, 0)):
        q = add(at, mul(rotate(p, (0, turn, 0)), scale))
        s.shapes_at = {**getattr(s, "shapes_at", {}), f"{name} {label}": q}
        names.append(figure(s, f"{name} {label}", m, q, (r[0], r[1] + turn, r[2]), (scale,) * 3))
    lay("Head", cat_head(), (.266, .260, .10), (4, 14, -7))
    for i in range(1, n):
        lay(f"Stripe {i}", cat_ring(i, path, radii))
    paws = Paint(rgb("#22426b"))
    for z, x in ((.10, .32), (-.04, .36)):
        paws.join(tube(curve([(.15, .10, z * .6), (.24, .055, z + .02), (x, .045, z + .05), (x + .06, .040, z + .07)], 6), [.050, .044, .040, .040, .042, .040, .020], 9), slot=HAIR)
        paws.now = rgb("#58c7bd")
        paws.join(sphere(1, 22, 12), (x + .049, .026, z + .060), scale=(.066, .046, .051), slot=HAIR)
        for j in range(3):
            paws.join(sphere(1, 16, 9), (x + .093, .019 + .006 * (j == 1), z + .036 + j * .027), scale=(.032, .028, .019), slot=HAIR)
        paws.now = rgb("#22426b")
    lay("Paws", paws)
    neck = Paint(rgb("#22426b"))
    neck.join(sphere(1, 26, 20), (.163, .149, .038), scale=(.118, .13, .123), slot=HAIR)
    neck.now = rgb("#dd6f48")
    neck.join(torus(.104, .016, 48, 10), (.183, .177, .047), (0, 0, -29), slot=CLOTH)
    neck.now = rgb("#e8a452")
    neck.join(sphere(.024, 20, 14), (.178, .148, .163), slot=GOLD)
    lay("Collar", neck)
    rear = Paint(rgb("#22426b"))
    for side in (-1, 1):
        rear.join(sphere(1, 26, 18), (-.32, .107, side * .062), scale=(.146, .12, .116), slot=HAIR)
        rear.now = rgb("#58c7bd")
        rear.join(sphere(1, 19, 14), (-.229, .031, side * .125), scale=(.09, .046, .06), slot=HAIR)
        for j in range(3):
            rear.join(sphere(1, 12, 9), (-.167, .028, side * (.10 + .026 * j)), scale=(.037, .027, .019), slot=HAIR)
        rear.now = rgb("#22426b")
    lay("Haunches", rear)
    return names
