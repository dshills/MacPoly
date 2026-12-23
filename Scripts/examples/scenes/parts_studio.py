"""Rooms, plinths, lamps and small props shared by the studio scenes."""
from kit import *


def remove(s, *names):
    """Delete objects of the first version. A package keeps the mesh of a deleted object, so shrink it to one triangle first."""
    import json
    from core import b64
    scene = s._temp / f"Examples/{s.name}.macpoly/scene.json"
    objects = json.loads(scene.read_text())["objects"] if scene.exists() else []
    ids = {o["name"]: o["id"] for o in objects if o.get("meshID")}
    for name in names:
        if name in ids:
            tiny = {"op": "mesh.replace", "id": ids[name], "positions": b64("d", (0, 0, 0, 1, 0, 0, 0, 1, 0)), "counts": b64("I", (3,)), "indices": b64("I", (0, 1, 2))}
            s.tool("automation_run", request=json.dumps({"version": 1, "label": f"Shrink {name}", "commands": [tiny]}))
        s.tool("object_delete", object=name)


def smooth_edit(s, name, operation, **more):
    """Run a mesh.edit command on an object that s.mesh() made."""
    import json
    import uuid
    object_id = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}"))
    command = {"op": "mesh.edit", "id": object_id, "operation": operation, "target": "all", **more}
    s.tool("automation_run", request=json.dumps({"version": 1, "label": operation, "commands": [command]}))


def softbox(s, name, at, target, size, power, color=(1, 1, 1), track=None):
    s.tool("add_area_light", name=name, position=list(at), target=list(target), width=size[0], height=size[1],
           intensity=power, color=list(color), castsShadows=True)
    if track:
        s.tool("constraint_add", object=name, kind="trackTo", targetObject=track)


def camera(s, name, at, target, focal, fstop=0.0, focus=None):
    """Move the first version's hero camera, or add one."""
    s.tool("object_add_camera", name=name, position=list(at), target=list(target), focalLengthMM=focal, setActive=True)
    s.camera = name
    s.fstop, s.focus = fstop, focus or length(sub(at, target))


# ---- Plinths and floors --------------------------------------------------
def round_plinth(radius, height):
    """Slots: 0 stone, 1 metal ring."""
    r, h = radius, height
    m = lathe([(0, 0), (r * 1.06, 0), (r * 1.07, .012), (r * 1.07, .055), (r * 1.055, .07), (r * .985, .078), (r * .985, .1),
               (r, .108), (r, h - .1), (r * .985, h - .092), (r * .985, h - .072), (r * 1.03, h - .062), (r * 1.045, h - .05),
               (r * 1.045, h - .014), (r * 1.034, h), (0, h)], 112, crease=28)
    for y in (.089, h - .082):
        m.join(lathe([(r * .98, y - .008), (r * .999, y - .008), (r * .999, y + .008), (r * .98, y + .008)], 112), slot=1)
    return m


def square_plinth(width, height, reveal=.02):
    """A block that floats on a recessed foot. Slots: 0 stone, 1 metal foot."""
    m = box(width, height - .05, width, .008, 2)
    m = Mesh().join(m, (0, .05, 0))
    return m.join(box(width - reveal * 4, .055, width - reveal * 4), slot=1)


def slabs(width, depth, size, gap=.008, thick=.05, bevel=.006, tones=3, seed=1, keep=None):
    """Square floor slabs with their top at Y = 0. Slots: `tones` stone colours, then the joint."""
    rng = random.Random(seed)
    m = Mesh()
    nx, nz = round(width / size), round(depth / size)
    for i in range(nx):
        for j in range(nz):
            x, z = (i + .5 - nx / 2) * size, (j + .5 - nz / 2) * size
            if keep and not keep(x, z): continue
            m.join(box(size - gap, thick, size - gap, bevel, 1), (x, -thick, z), slot=rng.randrange(tones))
    return m.join(box(nx * size, .02, nz * size), (0, -.028, 0), slot=tones)


# ---- Walls ---------------------------------------------------------------
def concrete_wall(width, height, across, down, depth=.2, gap=.012, ties=True):
    """Cast panels with tie holes, on Y = 0 and facing +Z. Slots: 0 and 1 concrete, 2 joints and holes."""
    m = Mesh()
    w, h = width / across, height / down
    for i in range(across):
        for j in range(down):
            x, y = (i + .5) * w - width / 2, j * h
            m.join(box(w - gap, h - gap, depth, .008, 1), (x, y + gap / 2, 0), slot=(i * 3 + j * 5) % 2)
            if ties:
                for sx in (-1, 1):
                    for sy in (.2, .8):
                        m.join(cylinder(.022, .004, 20), (x + sx * w * .3, y + h * sy, depth / 2 - .002), (90, 0, 0), slot=2)
                        m.join(torus(.024, .004, 24, 8), (x + sx * w * .3, y + h * sy, depth / 2), (90, 0, 0), slot=0)
    return m.join(box(width, height, depth * .8), slot=2)


def niche_wall(bays, bay, height, opening, top, depth=.5, back=.9):
    """A wall of arched niches along X, on Y = 0 and facing +Z, with its face at Z = 0.
    Slots: 0 wall, 1 inside of the niches, 2 trim."""
    m = Mesh()
    r, spring = opening / 2, top - opening / 2
    curve = [(r * cos(pi * i / 48), spring + r * sin(pi * i / 48)) for i in range(49)]
    path = [(r, 0)] + curve + [(-r, 0)]
    for k in range(bays):
        x = (k - (bays - 1) / 2) * bay
        outline = [(bay / 2, 0), (bay / 2, height), (-bay / 2, height), (-bay / 2, 0)] + path[::-1]
        m.join(prism(outline, depth), (x, 0, -depth / 2), slot=0)
        rows = [[(px * f, spring + (py - spring) * f if py > spring else py, z) for px, py in path]
                for f, z in ((1, 0), (1, -back * .55), (.94, -back * .8), (.8, -back * .94), (.55, -back), (0.001, -back))]
        m.join(_grid(rows), (x, 0, 0), slot=1)
        m.join(tube([(px * 1.03, spring + (py - spring) * 1.03 if py > spring else py, .0) for px, py in path], .022, 10), (x, 0, 0), slot=2)
    return m


def _grid(rows):
    m = Mesh()
    m.grid(rows)
    return m


def moulding(width, profile, slot=0):
    """A straight trim along X. `profile` is a counterclockwise (z, y) outline."""
    m = Mesh()
    m.join(prism([(z, y) for z, y in profile], width, slot), rot=(0, 90, 0))
    return m


def beam(a, b, width, height, bevel=.01):
    """A box beam between two points at the same height or not, with its middle on the line."""
    d = sub(b, a)
    size = length(d)
    yaw, pitch = atan2(d[0], d[2]) * 180 / pi, -atan2(d[1], hypot(d[0], d[2])) * 180 / pi
    m = Mesh()
    part = box(width, height, size, bevel, 1)
    part.bend(lambda x, y, z: (x, y - height / 2, z))
    turned = Mesh().join(part, rot=(pitch, yaw, 0))
    return m.join(turned, mul(add(a, b), .5))


# ---- Lamps ---------------------------------------------------------------
def track_lamp(tilt=30):
    """A gallery spotlight that hangs from Y = 0. Slots: 0 body, 1 lens."""
    m = box(.09, .035, .05, .006, 1).bend(lambda x, y, z: (x, y - .035, z))
    m.join(cylinder(.011, .1, 14), (0, -.13, 0))
    head = lathe([(0, 0), (.05, 0), (.058, .006), (.06, .02), (.06, .2), (.054, .215), (0, .215)], 28)
    for k in range(4): head.join(torus(.0605, .0025, 28, 6), (0, .12 + k * .018, 0))
    head.join(cylinder(.05, .003, 28), (0, -.002, 0), slot=1)
    return m.join(head, (0, -.15 - .2 * cos(tilt * pi / 180), -.2 * sin(tilt * pi / 180)), (tilt, 0, 0))


def bench(width=1.8, depth=.5, height=.44, slats=7):
    """A slatted gallery bench. Slots: 0 and 1 wood, 2 metal."""
    m = Mesh()
    for i in range(slats):
        w = depth / slats
        m.join(box(width, .035, w - .012, .008, 2), (0, height - .035, (i + .5) * w - depth / 2), slot=i % 2)
    for x in (-width * .36, width * .36):
        for z in (-1, 1): m.join(box(.04, height - .06, .04, .005, 1), (x, 0, z * depth * .4), slot=2)
        m.join(box(.04, .03, depth * .9, .005, 1), (x, height - .066, 0), slot=2)
    return m


# ---- Workshop props ------------------------------------------------------
def pot(kind, size=.16, sides=26, steps=3):
    """One of several turned pots with a real wall."""
    shapes = [
        [(.0, 0), (.45, 0), (.5, .04), (.8, .5), (.86, .9), (.62, 1.35), (.4, 1.55), (.42, 1.75), (.52, 1.85)],
        [(.0, 0), (.4, 0), (.44, .05), (.9, .45), (1.05, .8), (1.08, 1.0)],
        [(.0, 0), (.5, 0), (.55, .05), (.6, .6), (.58, 1.4), (.6, 1.5)],
        [(.0, 0), (.3, 0), (.36, .05), (.7, .4), (.78, .8), (.5, 1.2), (.2, 1.5), (.16, 2.1), (.24, 2.25)],
    ]
    side = _curve(shapes[kind % len(shapes)][1:], steps)
    inner = [(max(0, r - .07), max(y, .08)) for r, y in side[::-1]]
    return lathe([(r * size, y * size) for r, y in [(0, 0)] + side + inner[::2] + [(0, .08)]], sides, crease=50)


def _curve(points, steps=6):
    out = []
    n = len(points)
    for i in range(n - 1):
        p0, p1, p2, p3 = points[max(0, i - 1)], points[i], points[i + 1], points[min(n - 1, i + 2)]
        for k in range(steps):
            t = k / steps
            out.append(tuple(.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t ** 3)
                             for a, b, c, d in zip(p0, p1, p2, p3)))
    return out + [points[-1]]


def curve3(points, steps=10, closed=False):
    """A smooth line through points."""
    if closed: return _curve([points[-1]] + list(points) + [points[0], points[1]], steps)[steps:-steps - 1]
    return _curve(list(points), steps)


def book(width=.16, height=.23, thick=.035):
    """A closed book lying flat. Slots: 0 cover, 1 pages."""
    m = Mesh()
    for y in (0, thick - .004): m.join(box(width, .004, height, .0015, 1), (0, y, 0), slot=0)
    m.join(tube([(-width / 2, thick / 2, -height / 2), (-width / 2, thick / 2, height / 2)], thick / 2, 12), slot=0)
    return m.join(box(width - .012, thick - .008, height - .012), (.001, .004, 0), slot=1)


def blade(path, widths, thick, across, sides=12, slot=0):
    """A lens-shaped blade along a path. `across` is the direction of its width."""
    m = Mesh()
    rings = []
    for i, p in enumerate(path):
        d = unit(sub(path[min(i + 1, len(path) - 1)], path[max(i - 1, 0)]))
        side = unit(sub(across, mul(d, dot(across, d))))
        up = cross(d, side)
        w = widths(i / (len(path) - 1)) if callable(widths) else widths
        rings.append([add(p, add(mul(side, w * cos(tau * k / sides)), mul(up, min(thick, w) * sin(tau * k / sides)))) for k in range(sides)])
    ids = m.grid(rings, True, slot, True)
    m.face(ids[0][::-1], slot)
    m.face(ids[-1], slot)
    return m


def gear(radius, teeth, thick, bore=.02, spokes=5, slot=0):
    """A spoked clock wheel lying flat with its middle at Y = 0."""
    depth = radius * tau / teeth * .42
    outline = []
    for i in range(teeth):
        for f, r in ((0, radius - depth), (.3, radius - depth), (.42, radius), (.8, radius)):
            a = tau * (i + f) / teeth
            outline.append((r * cos(a), r * sin(a)))
    inner = radius - depth * 2.6
    hole = [(inner * cos(tau * i / len(outline)), inner * sin(tau * i / len(outline))) for i in range(len(outline))]
    m = Mesh().join(prism(outline, thick, hole=hole), rot=(-90, 0, 0), slot=slot)
    hub = max(bore * 2, radius * .2)
    m.join(cylinder(hub, thick * 1.3, 28, bevel=thick * .15), (0, -thick * .65, 0), slot=slot)
    for k in range(spokes):
        a = 360 * k / spokes
        arm = beam((0, 0, hub * .8), (0, 0, inner + .004), radius * .09, thick * .7, thick * .1)
        m.join(arm, rot=(0, a, 0), slot=slot)
    return m


def disc(inner, outer, y=0.0, sides=160, slot=0):
    """A flat ring that faces up."""
    m = Mesh()
    m.grid([[(r * cos(tau * i / sides), y, r * sin(tau * i / sides)) for i in range(sides)] for r in (inner, outer)], True, slot, False)
    return m


def flat(outline, y=0.0, slot=0):
    """A flat (x, z) shape that faces up."""
    m = Mesh()
    area = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(outline, outline[1:] + outline[:1]))
    if area < 0: outline = outline[::-1]
    for t in triangles(outline): m.face([m.point((outline[i][0], y, outline[i][1])) for i in t[::-1]], slot)
    return m


def pendant(cord=1.6, radius=.26):
    """An enamel lamp that hangs from Y = 0. Slots: 0 shade, 1 bulb, 2 cord."""
    y = -cord
    m = lathe([(radius, y - .2), (radius * 1.02, y - .195), (radius * .98, y - .15), (radius * .6, y - .05), (radius * .22, y), (radius * .2, y + .06), (0, y + .065)], 56)
    m.join(lathe([(0, y - .03), (radius * .2, y - .03), (radius * .57, y - .065), (radius * .95, y - .16), (radius, y - .2)][::-1], 56), slot=3)
    m.join(sphere(.045, 24, 14), (0, y - .13, 0), slot=1).join(cylinder(.02, .1, 16), (0, y - .1, 0), slot=2)
    return m.join(cylinder(.004, cord, 8), (0, y + .05, 0), slot=2)


def icosphere(radius, levels):
    g = (1 + sqrt(5)) / 2
    p = [unit(v) for v in ((-1, g, 0), (1, g, 0), (-1, -g, 0), (1, -g, 0), (0, -1, g), (0, 1, g), (0, -1, -g), (0, 1, -g), (g, 0, -1), (g, 0, 1), (-g, 0, -1), (-g, 0, 1))]
    f = [(0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11), (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8),
         (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9), (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1)]
    for _ in range(levels):
        middle, out = {}, []
        def half(a, b):
            key = (min(a, b), max(a, b))
            if key not in middle:
                p.append(unit(add(p[a], p[b])))
                middle[key] = len(p) - 1
            return middle[key]
        for a, b, c in f:
            x, y, z = half(a, b), half(b, c), half(c, a)
            out += [(a, x, z), (b, y, x), (c, z, y), (x, y, z)]
        f = out
    m = Mesh()
    for q in p: m.point(mul(q, radius))
    for q in f: m.face(q)
    return m


def weld(m, digits=5):
    """Join points that lie in the same place."""
    seen, order, out = {}, [], Mesh()
    for p in m.points:
        key = tuple(round(v, digits) + 0.0 for v in p)
        if key not in seen: seen[key] = out.point(p)
        order.append(seen[key])
    for f, slot, smooth in zip(m.faces, m.slots, m.smooth): out.face([order[i] for i in f], slot, smooth)
    return out


def cube_grid(size, bevel, cells=10):
    """A cube with rounded edges, centred on the origin. Its faces are grids, so they stay flat when a Boolean cuts them."""
    h, b = size / 2, bevel
    ends = [h - b, h - b * .55, h - b * .2, h]
    inside = [lerp(b - h, h - b, i / cells) for i in range(1, cells)]
    stops = [-e for e in ends[::-1]] + inside + ends
    def rounded(p):
        c = tuple(clamp(q, b - h, h - b) for q in p)
        return add(c, mul(unit(sub(p, c)), b))
    m = Mesh()
    for turn in ((0, 0, 0), (90, 0, 0), (180, 0, 0), (270, 0, 0), (0, 0, 90), (0, 0, -90)):
        m.grid([[rounded(rotate((u, h, v), turn)) for u in stops] for v in stops], flip=True)
    m = weld(m)
    m.smooth = [max(abs(q) for q in m.normal(f)) < .9999 for f in m.faces]
    return m
