"""Japanese building and garden parts shared by several scenes. Same rules as kit.py."""
from kit import *


def sweep(path, profile, slot=0, crisp=True, caps=True, cap_slot=None, scale=None, up=(0, 1, 0)):
    """Carry a counterclockwise (side, up) outline along a path. Side is +Z when the path runs along +X.
    `scale` gives a size for each path point. `crisp` keeps the outline's corners sharp."""
    m, rows, n = Mesh(), [], len(path)
    for i, p in enumerate(path):
        d = unit(sub(path[min(i + 1, n - 1)], path[max(i - 1, 0)]))
        side = unit(cross(d, up))
        top, k = cross(side, d), scale[i] if scale else 1
        rows.append([add(p, add(mul(side, a * k), mul(top, b * k))) for a, b in profile])
    if crisp:
        for j in range(len(profile)):
            m.grid([[r[j], r[(j + 1) % len(profile)]] for r in rows], slot=slot, flip=True)
    else:
        m.grid(rows, True, slot, flip=True)
    if caps:
        c = slot if cap_slot is None else cap_slot
        m.face([m.point(p) for p in rows[0]], c)
        m.face([m.point(p) for p in rows[-1]][::-1], c)
    return m


def rect(w, h, bevel=0.0, y=0.0):
    """An outline for sweep(), centred on Z and standing on `y`."""
    a, b = w / 2, bevel
    if not b: return [(-a, y), (a, y), (a, y + h), (-a, y + h)]
    return [(-a + b, y), (a - b, y), (a, y + b), (a, y + h - b), (a - b, y + h), (-a + b, y + h), (-a, y + h - b), (-a, y + b)]


def disc(radius, thick, sides=16, slot=0):
    """A round plate that faces +Z, centred on the origin."""
    return prism([(radius * cos(tau * i / sides), radius * sin(tau * i / sides)) for i in range(sides)], thick, slot)


def half(mesh, axis=0):
    """Keep the positive side of a symmetric mesh. Follow with mirrored(), which clips faces that cross the middle."""
    m = Mesh()
    m.points = mesh.points
    for f, k, sm in zip(mesh.faces, mesh.slots, mesh.smooth):
        if max(mesh.points[i][axis] for i in f) > 1e-5: m.face(f, k, sm)
    return m


def mirrored(s, name, *axes):
    """Live mirror modifiers, so that only a part of a symmetric object is stored."""
    for axis in axes: s.modifier(name, "mirror", axis=axis)
    return name


def ring(s, name, count, degrees=None):
    """A live array that repeats an object around its own Y axis."""
    s.modifier(name, "array", count=count, offset=[0, 0, 0], rotationDegrees=[0, degrees or 360 / count, 0], scale=[1, 1, 1])
    return name


def bark_only(mesh, edge):
    """Drop twigs whose sides are narrower than `edge`, because leaves hide them."""
    m = Mesh()
    m.points = mesh.points
    for f, k, sm in zip(mesh.faces, mesh.slots, mesh.smooth):
        p = [mesh.points[i] for i in f]
        if min(length(sub(a, b)) for a, b in zip(p, p[1:] + p[:1])) > edge: m.face(f, k, sm)
    return m


def grove(s, name, bark, tones, at, height=5.0, seed=4, leaves=3000, leaf=0.1, turns=4, rot=0, **more):
    """A tree whose leaves are repeated around the trunk by a live array. Makes `name` (leaves) and `name`_Trunk."""
    trunk, crown = split(tree(height, seed, leaves, leaf, tones=2, **more), (1, 2))
    s.mesh(f"{name}_Trunk", bark_only(trunk, height * .0026), bark, at, (0, rot, 0))
    s.mesh(name, crown, tones, at, (0, rot, 0))
    ring(s, name, turns)


def grove_copy(s, source, name, at, rot=0, size=1.0, tones=None):
    s.instance(f"{source}_Trunk", f"{name}_Trunk", at, (0, rot, 0), size)
    s.instance(source, name, at, (0, rot, 0), size)
    for slot, tone in enumerate(tones or ()): s.tool("material_assign", object=name, material=tone, slot=slot)


# ---- Roofs ---------------------------------------------------------------
class Roof:
    """A curved tiled roof with lifted corners. Eaves are at Y = 0 in the middle of each side.
    top is the half size at the top. With gable above 0, the ends start that far down the slope (irimoya).
    Slots: 0 and 1 tiles, 2 wood, 3 rafter ends, 4 ridges."""

    def __init__(self, width, depth, rise, flare=0.4, top=(0.0, 0.0), gable=0.0, bend=0.55):
        self.w, self.d, self.rise, self.flare, self.top, self.gable, self.bend = width / 2, depth / 2, rise, flare, top, gable, bend

    def x(self, v):
        return self.top[0] if v <= self.gable else lerp(self.top[0], self.w, (v - self.gable) / (1 - self.gable))

    def z(self, v):
        return lerp(self.top[1], self.d, v)

    def y(self, v, u=0.0):
        return self.rise * ((1 - self.bend) * (1 - v) + self.bend * (1 - v) ** 2) + self.flare * min(1, abs(u)) ** 3.2 * v ** 3

    def side(self, long=True, tile=0.22, courses=12, wall=0.2, rafter=0.2, size=0.08, thick=0.035, hip=True, seed=1):
        """One slope, facing +Z. Turn the short one (long=False) by 90 degrees for the +X end."""
        rng, m = random.Random(seed), Mesh()
        a, b, v0 = (self.x, self.z, 0.0) if long else (self.z, self.x, self.gable)
        half = a(1)
        def start(x):
            if abs(x) <= a(v0) + 1e-9: return v0
            lo, hi = v0, 1.0
            for _ in range(24):
                mid = (lo + hi) / 2
                if a(mid) < abs(x): lo = mid
                else: hi = mid
            return hi
        def at(x, v, lift=0.0):
            return (x, self.y(v, x / max(a(v), 1e-6)) + lift, b(v))
        n = max(4, round(2 * half / tile))
        c = 2 * half / n
        shape = [(-.5, 0), (-.25, 0), (-.18, .17), (0, .25), (.18, .17), (.25, 0), (.5, 0)]
        for k in range(n):
            x = -half + (k + .5) * c
            xs = [x + p * c for p, _ in shape]
            first = [start(q) for q in xs]
            for j in range(courses):
                p, q = v0 + (1 - v0) * j / courses, v0 + (1 - v0) * (j + 1) / courses
                if q <= min(first): continue
                tone = rng.random() < .35
                low = [at(e, max(p, f), h * c) for e, f, (_, h) in zip(xs, first, shape)]
                high = [at(e, max(q, f), h * c * 1.08 + thick) for e, f, (_, h) in zip(xs, first, shape)]
                m.grid([low, high], slot=int(tone), flip=True)
                if j == courses - 1:
                    m.grid([high, [(e[0], e[1] - thick * 2.2, e[2] - .004) for e in high]], slot=int(tone), smooth=False, flip=True)
                    m.join(disc(c * .27, .05, 12, 0), (x, high[3][1] - c * .24, high[3][2] + .015))
                else:
                    m.grid([high, [(e[0], e[1] - thick, e[2]) for e in high]], slot=int(tone), smooth=False, flip=True)
        # Underside, eave board and rafters.
        rows = [[at(a(v) * i / 12, v, -.02) for i in range(-12, 13)] for v in (lerp(max(wall * .7, v0), 1, i / 5) for i in range(6))]
        m.grid(rows, slot=2)
        eave = [at(half * .995 * i / 14, .985, -.09) for i in range(-14, 15)]
        m.join(sweep(eave, rect(.07, .1), 2))
        count = round(2 * half / rafter)
        for k in range(count):
            x = -half + (k + .5) * 2 * half / count
            for v1, drop, s in ((.965, .03, 1.0), (lerp(wall, 1, .62), .03 + size, 1.15)):
                f = max(start(abs(x) + size * .3), max(wall * .7, v0))
                if v1 - f < .04: continue
                path = [at(x, lerp(f, v1, t), -drop - size * s) for t in (0, .5, 1)]
                m.join(sweep(path, rect(size * .8 * s, size * s), 2, cap_slot=3))
        if hip:
            path = [(a(v), self.y(v, 1) + .03, b(v)) for v in (lerp(v0, 1.0, i / 14) for i in range(15))]
            out = unit((path[-1][0] - path[-2][0], 0, path[-1][2] - path[-2][2]))
            path.append(add(path[-1], add(mul(out, .10), (0, .05, 0))))
            s = tile / .22
            m.join(sweep(path, [(p * s, q * s) for p, q in rect(.2, .1)], 4))
            m.join(sweep([add(p, (0, .1 * s, 0)) for p in path[:-1]], [(.085 * s * cos(pi * i / 6), .1 * s * sin(pi * i / 6)) for i in range(7)], 4, crisp=False))
            end = path[-1]
            m.join(disc(.13 * s, .07, 16, 4), add(end, (0, .1 * s, 0)), (0, atan2(out[0], out[2]) * 180 / pi, 0))
            under = [add(p, (0, -.03 - size * 1.4, 0)) for p in path[3:-1]]
            m.join(sweep(under, rect(size * 1.5, size * 1.5), 2, cap_slot=3))
        return m

    def ridge(self, tile=0.22, horn=True):
        """The ridge along X on top, with end tiles. For roofs with a long top."""
        m, s, l = Mesh(), tile / .22, self.top[0] + .06
        path = [(l * i / 7, self.rise + .10 * s * abs(i / 7) ** 4 - .03, 0) for i in range(-7, 8)]
        for w, h, y in ((.34, .07, 0), (.28, .07, .07), (.24, .07, .14), (.2, .07, .21)):
            m.join(sweep(path, rect(w * s, (h - .012) * s, .008, y * s), 4))
        m.join(sweep([add(p, (0, .27 * s, 0)) for p in path], [(.12 * s * cos(pi * i / 8), .12 * s * sin(pi * i / 8)) for i in range(9)], 4, crisp=False))
        for e in (-1, 1) if horn else ():
            face = prism([(-.24, -.12), (.24, -.12), (.27, .1), (.19, .34), (.08, .44), (0, .58), (-.08, .44), (-.19, .34), (-.27, .1)], .09, 4)
            face.join(disc(.13, .06, 16, 4), (0, .14, .06)).join(sphere(.07, 10, 6, 4), (0, .14, .08))
            m.join(face, (e * (l + .03), path[-1][1], 0), (0, e * 90, 0), s)
        return m

    def gable_ends(self, inset=0.16):
        """The triangle walls and barge boards of an irimoya roof, for both ends."""
        m, g = Mesh(), self.top[0]
        vs = [self.gable * i / 8 for i in range(9)]
        line = [(self.z(v), self.y(v)) for v in vs]
        for e in (-1, 1):
            out = [(line[-1][0], line[-1][1] - .05)] + [(p, q - .03) for p, q in line[::-1]][1:] + [(-p, q - .03) for p, q in line[1:]]
            out[-1] = (-line[-1][0], line[-1][1] - .05)
            wall = prism([(p, q) for p, q in out], .04, 2)
            m.join(wall, (e * (g - inset), 0, 0), (0, e * 90, 0))
            n = 9
            for k in range(-n, n + 1):
                z = line[-1][0] * .92 * k / n
                v = abs(z) / max(line[-1][0], 1e-6) * self.gable
                h = self.y(v) - line[-1][1] - .06
                if h > .06: m.join(box(.03, h, .035), (e * (g - inset + .035), line[-1][1], z), slot=3)
            for sign in (-1, 1):
                board = [(e * (g + .02), self.y(v) - .17, sign * self.z(v)) for v in vs]
                m.join(sweep(board, rect(.06, .17), 2))
            m.join(prism([(-.13, .1), (-.09, -.12), (0, -.24), (.09, -.12), (.13, .1)], .05, 3), (e * (g + .06), self.y(0) - .2, 0), (0, e * 90, 0))
        return m


# ---- Walls and screens ---------------------------------------------------
def shoji(width, height, across=4, down=6, board=0.0, frame_width=0.05, depth=0.045, bar=0.014, slots=(0, 1, 2), seed=1):
    """A sliding paper screen on Y = 0 that faces +Z. `board` is the height of its wooden foot.
    Slots: wood, bright paper, dimmer paper."""
    rng, m, f = random.Random(seed), Mesh(), frame_width
    wood, light, dim = slots
    for x in (-1, 1): m.join(box(f, height, depth, f * .1, 1, wood), (x * (width - f) / 2, 0, 0))
    for y in {0.0, height - f, *((board,) if board else ())}: m.join(box(width - 2 * f, f, depth * .96, f * .1, 1, wood), (0, y, 0))
    if board: m.join(box(width - 2 * f, board - f, depth * .4, slot=wood), (0, f, 0))
    low, w = board + f, width - 2 * f
    h = height - f - low
    for i in range(across):
        for j in range(down):
            x, y = -w / 2 + w * i / across, low + h * j / down
            edge = (j == 0) + (i in (0, across - 1)) * .5
            m.face([m.point(p) for p in ((x, y, 0), (x + w / across, y, 0), (x + w / across, y + h / down, 0), (x, y + h / down, 0))],
                   dim if rng.random() < .18 + edge * .45 else light)
    for i in range(1, across): m.join(box(bar, h, depth * .6, slot=wood), (-w / 2 + w * i / across, low, .004))
    for j in range(1, down): m.join(box(w, bar, depth * .5, slot=wood), (0, low + h * j / down - bar / 2, .004))
    m.face([m.point(p) for p in ((w / 2, low, -.012), (-w / 2, low, -.012), (-w / 2, low + h, -.012), (w / 2, low + h, -.012))], dim)
    return m


def bracket(s=1.0, slot=0, tip=0):
    """Stacked roof brackets (tokyo) on Y = 0 that reach out along +Z, about 0.46 tall."""
    m = Mesh()
    def block(x, y, z, w, h):
        m.join(lathe([(0, 0), (w * .52, 0), (w * .707, h * .45), (w * .707, h), (0, h)], 4, slot, False), (x, y, z), (0, 45, 0))
    arm = [(-.34, .12), (-.33, .05), (-.24, 0), (.24, 0), (.33, .05), (.34, .12)]
    block(0, 0, 0, .24, .13)
    m.join(prism(arm, .09, slot), (0, .13, 0))
    m.join(prism([(-.1, .12), (-.1, 0), (.38, 0), (.47, .05), (.48, .12)], .09, slot), (0, .13, 0), (0, -90, 0))
    for x, z in ((-.28, 0), (0, 0), (.28, 0), (0, .38)): block(x, .25, z, .13, .09)
    m.join(prism(arm, .08, slot), (0, .34, .38), scale=(.9, .9, 1))
    m.join(prism([(-.1, .12), (-.1, 0), (.72, -.04), (.76, .06), (.7, .12)], .08, tip), (0, .34, 0), (0, -90, 0))
    out = Mesh()
    return out.join(m, scale=s)


def temple_face(w=4.2, h=2.3, column=0.13):
    """One side of a temple storey, facing +Z, with its corner column at +X. Turn copies by 90 degrees for the rest.
    Slots: 0 lacquer, 1 dark wood, 2 plaster, 3 bright paper, 4 dim paper, 5 gold."""
    m, z = Mesh(), w / 2
    bays = (-w / 2, -w / 6 - .08, w / 6 + .08, w / 2)
    m.join(box(w, h, .05, slot=1), (0, 0, z - .1))
    for x in bays[1:]:
        m.join(cylinder(column, h, 24, bevel=.01), (x, 0, z))
        m.join(lathe([(0, 0), (column * 1.35, 0), (column * 1.4, .05), (column * 1.1, .1), (0, .1)], 24, 5), (x, 0, z))
        m.join(lathe([(column * 1.02, 0), (column * 1.06, .01), (column * 1.06, .06), (column * 1.02, .07)], 24, 5), (x, h - .34, z))
    for y, t, d in ((.06, .15, .2), (h * .8, .1, .18), (h - .15, .15, .22)):
        m.join(box(w + column * 1.6, t, d, .012, 1, 0), (0, y, z))
        for x in bays[1:]: m.join(disc(.035, .02, 10, 5), (x, y + t / 2, z + column + .012))
    top = h * .8
    m.join(shoji((bays[2] - bays[1]) / 2 - column * .9, top - .21, 3, 6, .42, slots=(1, 3, 4), seed=4), (-(bays[2] - bays[1]) / 4 + column * .45, .21, z - .03))
    m.join(shoji((bays[2] - bays[1]) / 2 - column * .9, top - .21, 3, 6, .42, slots=(1, 3, 4), seed=5), ((bays[2] - bays[1]) / 4 - column * .45, .21, z - .005))
    for a, b in ((bays[0], bays[1]), (bays[2], bays[3])):
        c, g = (a + b) / 2, b - a - column * 2
        m.join(box(g, .62, .04, .01, 1, 2), (c, .21, z - .045))
        m.join(box(g, .07, .12, .01, 1, 0), (c, .83, z - .02))
        m.join(shoji(g, top - .9, 5, 4, 0, .045, slots=(1, 3, 4), seed=int(c * 10)), (c, .9, z - .03))
    for i in range(3):
        a, b = bays[i], bays[i + 1]
        m.join(box(b - a - column * 1.8, h * .2 - .25, .03, slot=2), ((a + b) / 2, h * .8 + .1, z - .04))
    m.join(box(w, .5, .04, slot=2), (0, h, z - .06))
    for x in (*bays[1:3], 0):
        m.join(bracket(1, 0, 5), (x, h, z))
    m.join(bracket(1, 0, 5), (w / 2, h, z), (0, 45, 0), (1, 1, 1.3))
    m.join(box(w + .9, .09, .1, .01, 1, 0), (0, h + .45, z + .4))
    return m


def balcony(w, out=0.55, height=0.42, slot=0, cap=1, floor=2):
    """One side of a storey's railing and floor, facing +Z. w is the storey's width."""
    m, z = Mesh(), w / 2 + out
    m.join(box(2 * z, .07, out + .1, .01, 1, floor), (0, 0, w / 2 + out / 2))
    m.join(box(2 * z + .06, .09, .08, .01, 1, slot), (0, -.04, z))
    z -= .07
    for y, r in ((.16, .018), (.28, .018), (height, .03)): m.join(tube([(-z - .16, y + .05, z), (-z, y, z), (z, y, z), (z + .16, y + .05, z)], r, 8, slot))
    n = max(3, round(2 * z / .5))
    for i in range(1, n + 1):
        x = -z + 2 * z * i / n
        last = i == n
        m.join(box(.07 if last else .045, height + (.1 if last else 0), .07 if last else .045, .006, 1, slot), (x, .05, z))
        if last: m.join(giboshi(.05, cap), (x, height + .15, z))
    return m


def giboshi(radius=0.06, slot=0, sides=20):
    """The onion-shaped cap of a bridge or railing post, standing on Y = 0."""
    r = radius
    return lathe([(0, 0), (r, 0), (r, r * .5), (r * .75, r * .6), (r * .7, r * .9), (r * .95, r * 1.1), (r * 1.08, r * 1.5), (r * 1.0, r * 1.95),
                  (r * .7, r * 2.35), (r * .3, r * 2.65), (r * .1, r * 2.95), (0, r * 3.1)], sides, slot, crease=50)


def spire(height=2.4, slot=0):
    """The gold finial of a pagoda (sorin) with nine rings."""
    h, m = height, Mesh()
    m.join(box(.34, .16, .34, .02, 1, slot)).join(box(.42, .05, .42, .015, 1, slot), (0, .16, 0))
    m.join(lathe([(0, .21), (.17, .21), (.19, .27), (.17, .35), (.1, .41), (.05, .43), (.12, .46), (.2, .55), (.19, .56), (.04, .5), (.034, .6), (.026, h * .8), (0, h * .8)], 20, slot))
    for i in range(9):
        y, r = lerp(.68, h * .74, i / 8), lerp(.19, .11, i / 8)
        m.join(torus(r, .017, 16, 5, slot), (0, y, 0)).join(cylinder(.045, .035, 10, slot=slot), (0, y - .017, 0))
        m.join(box(r * 2, .012, .014, slot=slot), (0, y, 0)).join(box(.014, .012, r * 2, slot=slot), (0, y, 0))
    for k in range(4):
        flame = prism([(.03, 0), (.12, .06), (.17, .16), (.12, .15), (.14, .25), (.08, .22), (.05, .34), (.03, .3)], .012, slot)
        m.join(flame, (0, h * .77, 0), (0, k * 90, 0))
    return m.join(sphere(.06, 14, 8, slot), (0, h * .9, 0)).join(giboshi(.045, slot), (0, h * .94, 0))


def place_pagoda(s, name, materials, at=(0, 0, 0), turn=0, size=1.0, tiers=(1.0, .82, .67), spire_height=2.4):
    """Build a pagoda from shared parts. `materials` maps the keys lacquer, wood, plaster, paper, dim, gold, tile, tile2, ridge."""
    k = materials
    face = [k[n] for n in ("lacquer", "wood", "plaster", "paper", "dim", "gold")]
    tiles = [k["tile"], k["tile2"], k["wood"], k["gold"], k["ridge"]]
    w, h = 4.2, 2.3
    roof = Roof(7.4, 7.4, 2.05, .42, (.12, .12), bend=.5)
    first = {}
    def put(key, make, mats, label, y, deg, scale, mirror=False):
        spot = (at[0], at[1] + y * size, at[2])
        if key in first: return s.instance(first[key], label, spot, (0, turn + deg, 0), scale * size)
        mesh = make()
        first[key] = s.mesh(label, half(mesh) if mirror else mesh, mats, spot, (0, turn + deg, 0), (scale * size,) * 3)
        if mirror: mirrored(s, label, "x")
    def at_radius(r): return roof.y((r - roof.top[0]) / (roof.d - roof.top[0]))
    wall = (w / 2 - roof.top[0]) / (roof.d - roof.top[0])
    y = 0.0
    for t, f in enumerate(tiers):
        eave = y + (h + .54 - at_radius(w / 2) + .13) * f
        for q in range(4):
            put("face", lambda: temple_face(w, h), face, f"{name}Wall_T{t+1}_{q+1}", y, q * 90, f)
            put("roof", lambda: roof.side(tile=.247, courses=14, wall=wall), tiles, f"{name}Roof_T{t+1}_{q+1}", eave, q * 90, f, True)
            if t: put("rail", lambda: balcony(w, .5), [k["lacquer"], k["gold"], k["wood"]], f"{name}Rail_T{t+1}_{q+1}", y, q * 90, f)
        y = eave + (at_radius(w / 2 * tiers[t + 1] / f) + .06 if t + 1 < len(tiers) else roof.rise + .02) * f
    s.mesh(f"{name}Spire", spire(spire_height), k["gold"], (at[0], at[1] + (y - .1) * size, at[2]), (0, turn, 0), (size,) * 3)
    return y * size


# ---- Torii, lanterns, bridge ---------------------------------------------
def torii(span=3.6, height=4.5, radius=0.19):
    """A gate (myojin torii) standing on Y = 0 along X. span is between the pillars' feet.
    Returns the frame, which is symmetric, and its plaque with a straw rope.
    Slots: 0 lacquer, 1 black, 2 stone, 3 gold, and 0 black, 1 gold, 2 rope, 3 paper for the second."""
    m, a, h, r = Mesh(), span / 2, height, radius
    lean = h * .035
    top = h - r * 3.2
    for e in (-1, 1):
        path = [(e * (a - lean * t), top * t, 0) for t in (i / 5 for i in range(6))]
        m.join(tube(path, [r * (1.06 - .16 * i / 5) for i in range(6)], 36, 0))
        m.join(lathe([(0, 0), (r * 1.95, 0), (r * 2, r * .1), (r * 1.95, r * .6), (r * 1.6, r * .85), (0, r * .85)], 32, 2), (e * a, -r * .3, 0))
        m.join(lathe([(r * 1.1, 0), (r * 1.24, 0), (r * 1.26, .02), (r * 1.22, r * 2.6), (r * 1.18, r * 2.68), (r * 1.0, r * 2.7)], 32, 1), (e * a, r * .4, 0))
        m.join(lathe([(r * .85, 0), (r * 1.3, 0), (r * 1.34, r * .06), (r * 1.34, r * .3), (r * 1.28, r * .36), (r * .85, r * .36)], 32, 1), (e * (a - lean * .985), top - r * .36, 0))
        y = h * .73
        for s2 in (-1, 1):
            m.join(prism([(-r * .1, -r * .35), (r * .75, -r * .42), (r * .75, r * .3), (-r * .1, r * .24)], r * .5, 1), (e * (a - lean * .74) + s2 * r * .85, y + r * .95, 0), (0, 0 if s2 > 0 else 180, 0))
    y, w = h * .73, a + r * 3.6
    m.join(sweep([(-w, y, 0), (w, y, 0)], rect(r * .85, r * 1.35, r * .06), 0))
    for e in (-1, 1): m.join(box(r * .06, r * 1.42, r * .93, slot=3), (e * w, y - r * .035, 0))
    def curve(x, l): return r * 1.7 * abs(x / l) ** 3
    l = a + r * 6
    def beam(l, z, lift): return [(l * i / 16, top + lift + curve(l * i / 16, a + r * 6), 0) for i in range(-16, 17)]
    m.join(sweep(beam(l * .955, 0, 0), rect(r * 1.35, r * 1.15, r * .05), 0))
    m.join(sweep(beam(l * .985, 0, r * 1.15), rect(r * 1.75, r * .95, r * .05), 0))
    m.join(sweep(beam(l, 0, r * 2.1), [(-r * 1.15, 0), (r * 1.15, 0), (r * 1.18, r * .3), (r * .1, r * .72), (-r * .1, r * .72), (-r * 1.18, r * .3)], 1))
    g = top - y - r * 1.35
    m.join(box(r * 1.5, g, r * .7, r * .05, 1, 0), (0, y + r * 1.35, 0))
    plaque = Mesh().join(box(r * 2.3, g * 1.05, r * .3, r * .06, 2, 0)).join(box(r * 1.75, g * .8, r * .1, r * .02, 1, 1), (0, g * .125, r * .13)).join(box(r * 1.5, g * .7, r * .1, slot=0), (0, g * .175, r * .15))
    for i, (x, t, ww, hh) in enumerate(((0, .72, .9, .07), (0, .6, .09, .24), (-.25, .52, .4, .07), (.25, .45, .4, .07), (0, .33, 1, .07), (0, .16, .09, .3), (-.3, .2, .09, .2), (.3, .2, .09, .2), (0, .17, .7, .06))):
        m_s = box(r * ww, g * .7 * hh * 1.2, r * .05, slot=1)
        plaque.join(m_s, (r * x, g * (.175 + .7 * t), r * .2))
    extra = Mesh().join(plaque, (0, y + r * 1.25, r * .5), (6, 0, 0))
    x0 = a - lean * .66 - r
    start, end = (-x0, h * .66, r * .2), (x0, h * .66, r * .2)
    extra.join(rope(start, end, .22 * h / 4.5, r * .3, 14, 3, 6, 2))
    for i in range(1, 5):
        t = i / 5
        p = add(mix(start, end, t), (0, -.88 * h / 4.5 * t * (1 - t) - r * .2, 0))
        z = r * .34
        for j in range(4):
            e = r * .34 * (1 if j % 2 else -1)
            y0 = -r * .85 * j
            extra.face([extra.point(add(p, q)) for q in ((e - r * .32, y0 - r * 1.05, z + .012 * j), (e + r * .32, y0 - r * .85, z + .012 * j), (e + r * .32, y0, z), (e - r * .32, y0 - r * .2, z))], 3)
    return m, extra


def hexagon(radius, turn=0.0): return [(radius * cos(tau * i / 6 + turn), radius * sin(tau * i / 6 + turn)) for i in range(6)]


def stone_lantern(height=1.9, sides=6):
    """A garden lantern (kasuga toro) on Y = 0. Slots: 0 stone, 1 glowing paper, 2 moss or darker stone."""
    m = Mesh()
    def six(profile, slot=0): return lathe(profile, sides, slot, False)
    m.join(six([(0, 0), (.4, 0), (.41, .02), (.41, .11), (.385, .14), (0, .14)]))
    m.join(lathe([(0, .14), (.33, .14), (.345, .18), (.31, .235), (.22, .27), (.175, .3), (.165, .34), (0, .34)], 28, 0))
    for i in range(12):
        a = tau * i / 12
        m.join(sphere(.085, 8, 5), (.27 * cos(a), .195, .27 * sin(a)), (0, -a * 180 / pi, 0), (.95, .55, .8))
    def bead(y, r, t): return [(r + t * sin(pi * i / 4), y + t * 1.6 * i / 4) for i in range(5)]
    m.join(lathe([(.15, .3), (.142, .42), *bead(.6, .14, .025), (.138, .7), *bead(.72, .138, .03), (.138, .84), (.142, 1.0), (.17, 1.05), (0, 1.05)], 28, 0))
    m.join(lathe([(0, 1.02), (.15, 1.03), (.24, 1.07), (.33, 1.13), (0, 1.13)], 28, 0))
    m.join(six([(0, 1.12), (.375, 1.12), (.395, 1.14), (.395, 1.2), (.37, 1.225), (0, 1.225)]))
    m.join(six([(0, 1.225), (.275, 1.225), (.275, 1.265), (0, 1.265)]))
    for i in range(6):
        a = tau * i / 6
        c, d = (.245 * cos(a), .245 * sin(a)), (.245 * cos(a + tau / 6), .245 * sin(a + tau / 6))
        m.join(box(.07, .3, .07, .012, 1), (c[0], 1.265, c[1]), (0, -a * 180 / pi, 0))
        mid, turn = ((c[0] + d[0]) / 2, (c[1] + d[1]) / 2), 90 - (a + tau / 12) * 180 / pi
        for x in (-1, 1): m.join(box(.03, .3, .035), (mid[0] - x * .075 * sin(a + tau / 12), 1.265, mid[1] + x * .075 * cos(a + tau / 12)), (0, turn, 0))
        m.join(box(.16, .05, .035), (mid[0], 1.265, mid[1]), (0, turn, 0)).join(box(.16, .05, .035), (mid[0], 1.515, mid[1]), (0, turn, 0))
        m.join(box(.012, .2, .015), (mid[0], 1.315, mid[1]), (0, turn, 0)).join(box(.14, .012, .015), (mid[0], 1.41, mid[1]), (0, turn, 0))
    m.join(six([(0, 1.27), (.2, 1.27), (.2, 1.56), (0, 1.56)], 1))
    m.join(six([(0, 1.56), (.27, 1.56), (.3, 1.6), (0, 1.6)]))
    def roof(t, f):
        """t runs from the middle to the edge and f from one corner to the next."""
        a = f * tau / 6
        c = abs(2 * f - 1)
        r = .52 * t * (cos(pi / 6) / cos(a - pi / 6))
        return r, .3 * (1 - t) ** 1.7 + .075 * c ** 4 * t ** 3
    for i in range(6):
        for lift, flip in ((.07, True), (0, False)):
            rows = []
            for t in (j / 6 for j in range(7)):
                row = []
                for k in range(7):
                    r, y = roof(t, k / 6)
                    a = tau * (i + k / 6) / 6
                    row.append((r * cos(a), 1.6 + (y if flip else y * .25) + lift, r * sin(a)))
                rows.append(row)
            m.grid(rows, slot=0, flip=not flip)
            if flip: edge = rows[-1]
            else: m.grid([rows[-1], edge], slot=0, flip=True)
        a = tau * i / 6
        curl = [(.5, 1.75), (.56, 1.77), (.605, 1.815), (.6, 1.865), (.56, 1.88), (.535, 1.855), (.55, 1.83)]
        m.join(tube([(r * cos(a), y, r * sin(a)) for r, y in curl], [.04, .038, .034, .03, .026, .02, .012], 8))
    m.join(lathe([(0, 1.93), (.1, 1.93), (.14, 1.98), (.15, 2.02), (.07, 2.03), (.06, 2.06), (.1, 2.1), (.115, 2.16), (.1, 2.22), (.055, 2.27), (.015, 2.32), (0, 2.33)], 24, 0))
    return Mesh().join(m, scale=height / 2.33)


def arched_bridge(span=6.0, width=1.7, rise=0.95, posts=6, rail=0.72, plank=0.17):
    """A moon bridge along X. Its deck ends at Y = 0. Slots: 0 lacquer, 1 deck, 2 gold, 3 dark ends."""
    m, l, w = Mesh(), span / 2, width / 2
    def y(x): return rise * (1 - (x / l) ** 2)
    def slope(x): return -2 * rise * x / l ** 2
    def line(lift, z, over=0.0, n=28): return [(x, y(x) + lift, z) for x in ((l + over) * (2 * i / n - 1) for i in range(n + 1))]
    x, i = -l, 0
    rng = random.Random(3)
    while x < l - .02:
        a = slope(x)
        step = plank / sqrt(1 + a * a)
        c = x + step / 2
        m.join(box(plank - .012, .06, width + .16 + rng.uniform(-.015, .015), .008, 1, 1), (c, y(c) - .06, 0), (0, 0, atan2(slope(c), 1) * 180 / pi))
        x += step
    for z in (-w, w):
        m.join(sweep(line(-.36, z), rect(.13, .3, .015), 0, cap_slot=3))
        m.join(sweep(line(0, z), rect(.15, .07, .01), 0))
        m.join(sweep(line(rail, z, .12), rect(.1, .075, .02), 0, cap_slot=2))
        m.join(sweep(line(rail * .55, z), rect(.05, .06, .01), 0))
        for i in range(posts + 1):
            x = l * (2 * i / posts - 1) * .985
            main = i in (0, posts) or i % 2 == 0
            size = .13 if main else .085
            low, high = y(x) - (.42 if main else .02), y(x) + rail + (.14 if main else 0)
            m.join(box(size, high - low, size, .012, 1, 0), (x, low, z))
            if main:
                m.join(box(size * 1.12, .05, size * 1.12, .006, 1, 2), (x, high - .07, z))
                m.join(giboshi(size * .52, 2), (x, high, z))
        n = posts * 4
        for i in range(n):
            x = l * .985 * (2 * (i + .5) / n - 1)
            m.join(box(.03, rail * .52, .03, slot=0), (x, y(x) + .05, z))
    for x in (-l * .45, l * .45):
        for z in (-w * .8, w * .8): m.join(cylinder(.1, y(x) + 1.0, 20, slot=0), (x, -1.3, z))
        m.join(box(.14, .16, width + .3, .015, 1, 0), (x, y(x) - .52, 0)).join(box(.09, .13, width + .2, .012, 1, 0), (x, y(x) * .35 - .1, 0))
    for x in (-l * .75, 0, l * .75): m.join(box(.12, .16, width + .34, .012, 1, 0), (x, y(x) - .28, 0))
    return m


def lamp_frame(w=0.3, h=0.42):
    """A hanging wooden lantern, hung from Y = 0 downward. Slots: 0 wood, 1 paper, 2 metal."""
    m = Mesh()
    m.join(tube([(0, 0, 0), (0, -.12, 0)], .008, 8, 2)).join(torus(.03, .007, 16, 8, 2), (0, -.13, 0), (90, 0, 0))
    y = -.17 - h
    m.join(lathe([(0, 0), (w * .95, 0), (w * .98, .02), (w * .3, .11), (w * .12, .13), (0, .13)], 4, 0, False), (0, y + h - .1, 0), (0, 45, 0))
    m.join(box(w * .8, .03, w * .8, .005, 1, 0), (0, y, 0)).join(box(w * .8, .025, w * .8, .005, 1, 0), (0, y + h - .12, 0))
    m.join(box(w * .66, h - .14, w * .66, slot=1), (0, y + .02, 0))
    for a in range(4):
        n = Mesh()
        for x in (-.34, 0, .34): n.join(box(.022 if x else .01, h - .12, .022 if x else .01, slot=0), (w * x, y + .01, w * .345))
        for t in (.33, .66): n.join(box(w * .7, .01, .01, slot=0), (0, y + h * t * .9, w * .345))
        m.join(n, rot=(0, a * 90, 0))
    return m


# ---- Garden --------------------------------------------------------------
def step_stone(radius=0.45, height=0.16, seed=1, sides=28):
    """A flat worn stone with its top at Y = 0."""
    m = lathe([(0, -height), (radius * .8, -height), (radius * .98, -height * .6), (radius, -height * .3), (radius * .95, -height * .08), (radius * .85, 0), (radius * .45, .005), (0, .006)], sides, 0, crease=90)
    return m.bend(lambda x, y, z: (x * (1 + .16 * noise(x / radius * 1.3 + seed, z / radius * 1.3)), y + .018 * noise(x * 4 + seed, z * 4), z * (.86 + .2 * noise(x / radius * 1.1, z / radius * 1.1 + seed))))


MAPLE = [(.05, -.12), (.42, -.3), (.24, 0), (.6, .2), (.18, .22), (0, .68), (-.18, .22), (-.6, .2), (-.24, 0), (-.42, -.3)]
PETAL = [(0, -.5), (.3, -.1), (.32, .25), (.1, .5), (0, .4), (-.1, .5), (-.32, .25), (-.3, -.1)]


def litter(spots, shape=MAPLE, size=0.09, tones=2, seed=1, tilt=12):
    """Fallen leaves or petals. `spots` lists (x, y, z)."""
    rng, m = random.Random(seed), Mesh()
    tris = triangles(shape)
    for p in spots:
        k, turn = size * rng.uniform(.7, 1.25), (rng.uniform(-tilt, tilt), rng.uniform(0, 360), rng.uniform(-tilt, tilt))
        ids = [m.point(add(p, rotate((a * k, .004, -b * k), turn))) for a, b in shape]
        slot = rng.randrange(tones)
        if tilt > 30:
            for t in tris: m.face([ids[i] for i in t], slot, True)
        else: m.face(ids, slot, True)
    return m


def lily_pads(spots, size=0.2, seed=1, flowers=0.25):
    """Pads on Y = 0. Slots: 0 and 1 leaves, 2 petals, 3 flower middle."""
    rng, m = random.Random(seed), Mesh()
    for x, z in spots:
        r, a0, n = size * rng.uniform(.6, 1.3), rng.uniform(0, tau), 18
        mid, tone = m.point((x, .012, z)), rng.randrange(2)
        rim = [m.point((x + r * cos(a), .014 + .012 * rng.random(), z + r * sin(a))) for a in (a0 + .16 + (tau - .32) * i / n for i in range(n + 1))]
        for i in range(n): m.face((mid, rim[i + 1], rim[i]), tone, True)
        if rng.random() < flowers:
            for ring, (count, lift, long) in enumerate(((9, .25, .5), (8, .7, .42), (6, 1.15, .32))):
                for k in range(count):
                    a = tau * k / count + ring * .4
                    o, sd = (cos(a) * cos(lift), sin(lift), sin(a) * cos(lift)), (-sin(a), 0, cos(a))
                    c, l = (x, .03, z), r * long
                    m.face([m.point(q) for q in (c, add(c, add(mul(o, l * .55), mul(sd, -l * .22))), add(c, add(mul(o, l), (0, l * .1, 0))), add(c, add(mul(o, l * .55), mul(sd, l * .22))))], 2, True)
            m.join(sphere(r * .09, 10, 6, 3), (x, .05 + r * .06, z))
    return m


def koi(length_z=0.6, seed=1, sway=0.12):
    """A fish swimming toward +Z with its back near Y = 0.03. Slots: 0 white, 1 orange, 2 dark."""
    m, l, n = Mesh(), length_z, 26
    size = [(0, .02), (.05, .055), (.14, .092), (.3, .115), (.5, .1), (.7, .062), (.86, .03), (.92, .028)]
    def radius(t):
        for (a, r), (b, q) in zip(size, size[1:]):
            if t <= b: return l * lerp(r, q, smoothstep(a, b, t))
        return l * .028
    def bend(t): return sway * l * sin(t * 4 + seed) * t
    rows = []
    for i in range(n + 1):
        t = .92 * i / n
        rows.append([(radius(t) * .72 * cos(tau * k / 14) + bend(t), radius(t) * sin(tau * k / 14) - l * .085, l * (.5 - t)) for k in range(14)])
    m.grid(rows, True, 0)
    for k, f in enumerate(m.faces):
        c = m.points[f[0]]
        if c[1] > -l * .09 and noise(c[0] * 9 / l + seed * 5, c[2] * 4.5 / l, 0, seed) > -.05: m.slots[k] = 1
    m.face([m.point(p) for p in rows[0]][::-1], 0)
    m.turned()
    def fin(points, slot=0): m.face([m.point(p) for p in points], slot); m.face([m.point(p) for p in points][::-1], slot)
    b, e = bend(.92), bend(1.12)
    z = l * (.5 - .92)
    fin([(b, -l * .1, z), (b, -l * .06, z), (e, l * .02, z - l * .2), (e * .95, -l * .06, z - l * .13), (e, -l * .17, z - l * .2)], 0)
    for x in (-1, 1): fin([(x * l * .06, -l * .1, l * .25), (x * l * .2, -l * .1, l * .16), (x * l * .19, -l * .1, l * .08), (x * l * .07, -l * .1, l * .17)])
    fin([(bend(.3), l * .02, l * .2), (bend(.4), l * .075, l * .1), (bend(.6), l * .03, -l * .1), (bend(.6), -l * .01, -l * .1)])
    return m


def pond(width, near, far, wave=0.012, scale=1.1, nx=44, nz=64, seed=1, grow=2.2):
    """Water from z = near to z = far (far is smaller), with finer cells near the viewer. Add a subdivide modifier."""
    m, f, rows = Mesh(), 1 / scale, []
    for j in range(nz + 1):
        t = j / nz
        z = near + (far - near) * t ** grow
        calm = 1 / (1 + (near - z) * .05)
        rows.append([(x, wave * calm * (fbm(x * f, z * f * 1.6, 0, 3, seed) + .3 * sin(z * f * 5 + x * f + 2 * noise(x * f, z * f, 0, seed))), z)
                     for x in (width * (i / nx - .5) * lerp(.35, 1, t) for i in range(nx + 1))])
    m.grid(rows)
    return m


def split(mesh, slots):
    """Take the faces with these slots out of a mesh. Returns (rest, taken); taken's slots start at 0."""
    slots, rest, taken = list(slots), Mesh(), Mesh()
    rest.points, taken.points = mesh.points, list(mesh.points)
    for f, k, sm in zip(mesh.faces, mesh.slots, mesh.smooth):
        if k in slots: taken.face(f, slots.index(k), sm)
        else: rest.face(f, k, sm)
    return rest, taken


def tufts(s, name, mats, spots, radius=0.55, blades=55, height=0.15, seed=1):
    """Clumps of grass that share one mesh. `spots` lists (x, y, z, size)."""
    rng, m = random.Random(seed), grass(radius * 2, radius * 2, blades, height, seed, lambda x, z: hypot(x, z) < radius)
    for i, (x, y, z, k) in enumerate(spots):
        at, rot = (x, y, z), (0, rng.uniform(0, 360), 0)
        if i: s.instance(name, f"{name}_{i+1}", at, rot, k)
        else: s.mesh(name, m, mats, at, rot, (k, k, k))


def reeds(count=60, spread=0.5, height=0.9, seed=1):
    """A clump of water iris leaves. Slots: 0 and 1 leaves."""
    rng, m = random.Random(seed), Mesh()
    for _ in range(count):
        a, r = rng.uniform(0, tau), spread * sqrt(rng.random())
        x, z, h, w = r * cos(a), r * sin(a), height * rng.uniform(.5, 1.1), .011
        b = rng.uniform(0, tau)
        lean, c, s = h * rng.uniform(.08, .45), cos(b), sin(b)
        rows = []
        for i in range(5):
            t = i / 5
            k = lean * t * t
            rows.append([(x - s * w * (1 - t * .6) + c * k, h * (t - .15 * t * t * lean / h), z + c * w * (1 - t * .6) + s * k),
                         (x + s * w * (1 - t * .6) + c * k, h * (t - .15 * t * t * lean / h), z - c * w * (1 - t * .6) + s * k)])
        tone = rng.randrange(2)
        ids = m.grid(rows, slot=tone)
        m.face((ids[-1][0], ids[-1][1], m.point((x + c * lean, h * .93, z + s * lean))), tone, True)
    return m


# ---- Things on a table ---------------------------------------------------
def candle(radius=0.1, height=0.4, seed=1, sides=48, dish=True):
    """A pillar candle with a melted top and drips. Slots: 0 wax, 1 wick, 2 flame, 3 dish."""
    m, r, h = Mesh(), radius, height
    drips = [(tau * k / 5 + .7 * noise(k * 3.1, seed), .25 + .5 * abs(noise(k * 1.7, seed + 9))) for k in range(5)]
    def wall(x, y, z):
        a, d = atan2(z, x), hypot(x, z)
        if d < 1e-6: return (x, y, z)
        k = 1 + .02 * noise(3 * cos(a) + seed, y * 9 / h, 3 * sin(a))
        for where, long in drips:
            turn = abs((a - where + pi) % tau - pi)
            t = (h - y) / h
            if turn < .22 and d > r * .9 and t < long: k += .075 * cos(turn / .22 * pi / 2) * (1 + .5 * smoothstep(long * .6, long * .92, t)) * smoothstep(long, long * .9, t)
        lift = .05 * r * 4 * noise(2 * cos(a) + seed, 2 * sin(a)) * smoothstep(h * .9, h, y) * smoothstep(r * .5, r * .95, d)
        return (x * k, y + lift, z * k)
    side = [(r, h * i / 14) for i in range(14)]
    m.join(lathe([(0, 0), (r * .98, 0), *side[1:], (r * 1.0, h * .97), (r * .95, h), (r * .86, h * .985), (r * .74, h * .955), (r * .4, h * .945), (0, h * .943)], sides, 0, crease=95).bend(wall))
    m.join(tube([(0, h * .94, 0), (0, h * .94 + r * .3, 0), (r * .07, h * .94 + r * .5, 0)], r * .035, 8, 1))
    flame = [(0, 0), (.09, .06), (.15, .16), (.165, .28), (.14, .45), (.09, .66), (.04, .86), (0, 1.0)]
    m.join(lathe([(p * r * 1.25, q * r * 1.25) for p, q in flame], 20, 2, crease=180), (r * .05, h * .94 + r * .36, 0))
    if dish: m.join(lathe([(0, -.012), (r * 1.2, -.012), (r * 1.5, -.002), (r * 1.62, .014), (r * 1.6, .02), (r * 1.45, .006), (r * 1.1, .001), (0, .001)], 48, 3, crease=60))
    return m


def curve(points, steps=6):
    """A smooth path through points (Catmull-Rom)."""
    out = []
    for i in range(len(points) - 1):
        a, b, c, d = points[max(0, i - 1)], points[i], points[i + 1], points[min(len(points) - 1, i + 2)]
        for k in range(steps):
            t = k / steps
            out.append(tuple(.5 * (2 * q + (r - p) * t + (2 * p - 5 * q + 4 * r - s) * t * t + (3 * q - p - 3 * r + s) * t ** 3) for p, q, r, s in zip(a, b, c, d)))
    return out + [tuple(points[-1])]


def petals(count, low, high, depth, turn=0.0):
    """For Mesh.bend: carve a ring of upright lotus petals between two heights."""
    def f(x, y, z):
        d = hypot(x, z)
        if d < 1e-6 or not low < y < high: return (x, y, z)
        t = (y - low) / (high - low)
        a = ((atan2(z, x) + turn) / tau * count) % 1 * 2 - 1
        edge = sqrt(max(0, 1 - t ** 2.4)) * .97
        k = depth * (smoothstep(edge + .02, edge - .55, abs(a)) + .25 * smoothstep(.12, .0, abs(a)) * smoothstep(edge, edge - .3, abs(a)))
        return (x * (1 + k / d), y, z * (1 + k / d))
    return f


def teapot(radius=0.36, sides=112, carved=True):
    """A round teapot on Y = 0 with its spout toward +X. Slots: 0 body, 1 lid, 2 knob."""
    m, r = Mesh(), radius
    outline = curve([(.50, .07), (.70, .13), (.92, .32), (1.0, .58), (.95, .82), (.78, 1.02), (.54, 1.13)], 6)
    body = lathe([(0, .02), (.44, .02), (.47, 0), (.54, 0), (.55, .035), *outline, (.52, 1.165), (.47, 1.165), (.45, 1.13), (0, 1.12)], sides, 0, crease=60)
    if carved: body.bend(petals(14, .1, .62, .028)).bend(petals(14, .8, 1.12, .014, tau / 28))
    m.join(body)
    m.join(torus(.545, .02, sides, 8, 0), (0, 1.135, 0))
    lid = lathe([(.46, 1.165), (.49, 1.17), (.5, 1.19), *curve([(.47, 1.215), (.36, 1.27), (.2, 1.325), (.1, 1.34)], 4), (.085, 1.355), (0, 1.36)], sides, 1, crease=60)
    if carved: lid.bend(petals(14, 1.2, 1.33, .001))
    m.join(lid)
    m.join(lathe([(.07, 1.35), (.06, 1.375), *curve([(.075, 1.39), (.115, 1.43), (.12, 1.475), (.085, 1.53), (.03, 1.57)], 4), (0, 1.59)], 40, 2, crease=70))
    around = max(14, sides // 4)
    path = curve([(.82, .40, 0), (1.08, .47, 0), (1.27, .68, 0), (1.40, .95, 0), (1.56, 1.13, 0)], 7)
    n = len(path) - 1
    size = [lerp(.225, .085, smoothstep(0, .75, i / n)) + .02 * smoothstep(.88, 1, i / n) for i in range(n + 1)]
    m.join(tube(path, size, around, 0, caps=False))
    m.join(tube(path[-1:-5:-1], [k * .72 for k in size[-1:-5:-1]], around, 0, caps=False))
    d = unit(sub(path[-1], path[-2]))
    m.join(ring_lip(path[-1], d, size[-1], size[-1] * .72, around, 0))
    loop = curve([(-.86, .92, 0), (-1.12, 1.02, 0), (-1.42, .94, 0), (-1.52, .70, 0), (-1.38, .45, 0), (-1.12, .33, 0), (-.93, .32, 0)], 6)
    k = len(loop) - 1
    m.join(tube(loop, [.075 + .03 * abs(2 * i / k - 1) ** 3 for i in range(k + 1)], max(12, sides // 6), 0))
    m.join(sphere(.05, 16, 10, 0), (-1.36, 1.02, 0), scale=(1.5, 1, 1))
    return Mesh().join(m, scale=r)


def ring_lip(centre, direction, outer, inner, sides, slot):
    """A flat ring that closes the end of a hollow tube."""
    m, (u, v) = Mesh(), frame(direction)
    def loop(r): return [m.point(add(centre, add(mul(u, r * cos(tau * i / sides)), mul(v, r * sin(tau * i / sides))))) for i in range(sides)]
    a, b = loop(outer), loop(inner)
    for i in range(sides): m.face((a[i], a[(i + 1) % sides], b[(i + 1) % sides], b[i]), slot, True)
    return m


def teacup(radius=0.13, height=0.1, sides=72, carved=True):
    """A footed cup on Y = 0 with tea in it. Slots: 0 cup, 1 tea."""
    r, h = radius, height
    outer = curve([(.42, .12), (.62, .2), (.84, .46), (.95, .78), (1.0, .985)], 5)
    inner = curve([(.955, .985), (.905, .78), (.79, .48), (.55, .26), (.2, .2)], 4)
    m = lathe([(p * r, q * h) for p, q in [(0, .05), (.36, .05), (.37, 0), (.42, 0), *outer, (.98, 1.0), *inner, (0, .19)]], sides, 0, crease=75)
    if carved: m.bend(petals(12, h * .15, h * .8, r * .022))
    tea = Mesh().join(lathe([(r * .885, h * .735), (r * .87, h * .725), (0, h * .725)], sides, 1, crease=80))
    return m.join(tea)


def whisk(height=0.11, slot=0):
    """A bamboo tea whisk (chasen) on Y = 0, tines up. Slots: bamboo, dark thread."""
    m, h = Mesh(), height
    m.join(lathe([(0, 0), (.115 * h, 0), (.12 * h, .01 * h), (.12 * h, .42 * h), (.105 * h, .43 * h), (0, .43 * h)], 32, slot))
    m.join(lathe([(.12 * h, .43 * h), (.135 * h, .445 * h), (.135 * h, .475 * h), (.12 * h, .49 * h)], 32, slot + 1))
    for i in range(56):
        a, inner = tau * i / 56, i % 2
        top = .13 if inner else .27
        path = [(r * h * cos(a), y * h, r * h * sin(a)) for r, y in ((.105, .42), (.15 - inner * .05, .6), (top + .02, .82), (top, .95), (top - .06, 1.0 - .03 * inner))]
        m.join(tube(path, [.007 * h, .0065 * h, .006 * h, .005 * h, .003 * h], 4, slot, caps=False))
    return m


def tatami(width, depth, border=0.035, thick=0.03):
    """One mat with its top at Y = 0 and its cloth edges along X. Slots: 0 straw, 1 cloth."""
    m = Mesh().join(box(width - .004, thick, depth - 2 * border, .003, 1, 0), (0, -thick, 0))
    for z in (-1, 1): m.join(box(width - .004, thick + .001, border - .002, .003, 1, 1), (0, -thick, z * (depth - border) / 2))
    return m
