"""Parts for the old street at golden hour. Metres, Y up. Walls stand in X and Y and face +Z.

A Tinted mesh carries a linear colour for each point, so many houses can share a few white materials."""
from kit import *
from core import BINARY, b64
import json
from math import acos, degrees, hypot, log2, radians
import hashlib
import shutil
import struct
import subprocess
import uuid
import zlib


# ---- Colour on points ----------------------------------------------------
class Tinted(Mesh):
    def __init__(self, ink=(1, 1, 1)):
        super().__init__()
        self.ink, self.tint = tuple(ink), []

    def point(self, p, ink=None):
        self.tint.append(ink or self.ink)
        return super().point(p)

    def join(self, other, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0, slot=None, ink=None):
        super().join(other, at, rot, scale, slot)
        self.tint += [ink] * len(other.points) if ink else other.tint if isinstance(other, Tinted) else [self.ink] * len(other.points)
        return self


def put(s, name, m, materials, at=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1), colour=False, uv=None):
    """Add a mesh, with its colours when `colour` is on. uv(point, normal) places pictures."""
    if not isinstance(m, Tinted): m = Tinted().join(m)
    if isinstance(materials, str): materials = [materials]
    root = list(range(len(m.points)))
    def find(i):
        while root[i] != i:
            root[i] = root[root[i]]
            i = root[i]
        return i
    for f in m.faces:
        for i, j in zip(f, f[1:] + f[:1]):
            if i != j and length(sub(m.points[i], m.points[j])) < 1e-5: root[find(i)] = find(j)
    faces, slots, smooth, seen = [], [], [], set()
    for f, k, g in zip(m.faces, m.slots, m.smooth):
        f = [find(i) for i in f]
        f = tuple(i for i, j in zip(f, f[-1:] + f[:-1]) if i != j)
        if len(f) < 3 or len(set(f)) < len(f): continue
        o, area = m.points[f[0]], (0, 0, 0)
        for a, b in zip(f[1:], f[2:]): area = add(area, cross(sub(m.points[a], o), sub(m.points[b], o)))
        key = tuple(sorted(f))
        if length(area) < 1e-9 or key in seen: continue
        seen.add(key)
        faces.append(f), slots.append(k), smooth.append(g)
    # A point where two fans only touch becomes two points.
    around_ = {}
    for n, f in enumerate(faces):
        for i in f: around_.setdefault(i, []).append(n)
    faces = [list(f) for f in faces]
    for i, near in around_.items():
        if len(near) < 2: continue
        links = {n: {faces[n][faces[n].index(i) - 1], faces[n][(faces[n].index(i) + 1) % len(faces[n])]} for n in near}
        left, first = set(near), True
        while left:
            fan = [left.pop()]
            for n in fan:
                for o in [o for o in left if links[n] & links[o]]: left.discard(o), fan.append(o)
            if not first:
                m.points.append(m.points[i]), m.tint.append(m.tint[i])
                for n in fan: faces[n][faces[n].index(i)] = len(m.points) - 1
            first = False
    faces = [tuple(f) for f in faces]
    used = {}
    for f in faces:
        for i in f: used.setdefault(i, len(used))
    points, tint = [m.points[i] for i in used], [m.tint[i] for i in used]
    m.points, m.tint, m.faces, m.slots, m.smooth = points, tint, [tuple(used[i] for i in f) for f in faces], slots, smooth
    if max(slots) >= len(materials): raise ValueError(f"{name}: {max(slots) + 1} slots, {len(materials)} materials")
    key = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}"))
    add_ = {"op": "mesh.add", "id": key, "meshID": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}/mesh")), "name": name,
            "positions": b64("d", (round(v, 5) for p in points for v in p)), "counts": b64("I", (len(f) for f in m.faces)),
            "indices": b64("I", (i for f in m.faces for i in f)), "uvs": b64("f", (v for f in m.faces for n in (m.normal(f),) for i in f for v in uv(m.points[i], n)) if uv else m.corner_uvs()), "materials": b64("I", slots)}
    if colour:
        add_["colors"] = b64("f", (v for f in m.faces for i in f for v in (*tint[i], 1.0)))
    commands = [add_]
    soft = [i for i, g in enumerate(smooth) if g]
    if soft: commands.append({"op": "mesh.edit", "id": key, "operation": "shadeSmooth", **({"target": "all"} if len(soft) == len(faces) else {"faces": soft})})
    s.tool("automation_run", request=json.dumps({"version": 1, "label": name, "commands": commands}, separators=(",", ":")))
    for slot, material in enumerate(materials): s.tool("material_assign", object=name, material=material, slot=slot)
    s.place(name, at, rot, scale)
    return name


# ---- Small helpers -------------------------------------------------------
def shade(c, k): return tuple(clamp(v * k, 0, 1) for v in c)


def facing(m, points, n, slot=0, smooth=False, ink=None):
    """A flat face through points that looks toward n."""
    ids = [m.point(p, ink) if ink else m.point(p) for p in points]
    seen = m.normal(ids)
    m.face(ids if dot(seen, n) > 0 else ids[::-1], slot, smooth)


def bar(a, b, w, h=None, slot=0, up=(0, 0, 1)):
    """A square bar from a to b. w is its size across `up`, h its size along it."""
    d = unit(sub(b, a))
    if abs(dot(d, up)) > .95: up = (1, 0, 0)
    u = unit(cross(up, d))
    v = cross(d, u)
    m, h = Mesh(), h or w
    c = [m.point(add(p, add(mul(u, x * w / 2), mul(v, y * h / 2)))) for p in (a, b) for x, y in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
    for f in ((3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)): m.face([c[i] for i in f], slot)
    return m


def curve(points, steps=5):
    """A smooth line through points."""
    p = [points[0], *points, points[-1]]
    out = []
    for i in range(1, len(p) - 2):
        a, b, c, d = p[i - 1:i + 3]
        for k in range(steps):
            t = k / steps
            out.append(tuple(.5 * (2 * b[j] + (c[j] - a[j]) * t + (2 * a[j] - 5 * b[j] + 4 * c[j] - d[j]) * t * t + (3 * b[j] - a[j] - 3 * c[j] + d[j]) * t ** 3) for j in range(3)))
    return out + [points[-1]]


def cloth(rows, slot=0):
    """One thin sheet. Its material is double-sided."""
    m = Tinted()
    m.grid(rows, slot=slot)
    return m


def _node(id_, kind, ramp=None, **settings):
    return {"id": id_, "kind": kind, **({"ramp": ramp} if ramp else {}), **({"settings": settings} if settings else {})}


# ---- Pictures made from nodes --------------------------------------------
def plaster_nodes(s, material, size=2048):
    """Ten metres of old lime plaster: blotches, rain streaks, cracks, damp at the foot, and flakes that fell off down to the bricks.
    Its colours stay near white, because each house brings its own."""
    n, l = [], []
    def node(id_, kind, **settings):
        n.append(_node(id_, kind, **settings))
        return id_
    def link(a, b): l.append({"from": a, "to": b})
    def math(id_, op, a, b=None, **more):
        values = {k: v for k, v in (("valueA", a), ("valueB", b)) if isinstance(v, (int, float))}
        node(id_, "math", operation=op, **values, **more)
        for v, socket in ((a, "ValueA"), (b, "ValueB")):
            if isinstance(v, str): link(v, f"{id_}.{socket}")
        return id_ + ".Value"
    def noise_(id_, scale, detail=4, rough=.55, stretch=None, distortion=0):
        node(id_, "noiseTexture", scale=scale if not stretch else 1, detail=detail, roughness=rough, distortion=distortion)
        if stretch:
            node(id_ + "Map", "mapping", scale=list(stretch))
            link("uv.UV", id_ + "Map.Vector"), link(id_ + "Map.Vector", id_ + ".Vector")
        else: link("uv.UV", id_ + ".Vector")
        return id_ + ".Fac"
    def step(id_, value, lo, hi, a=0, b=1):
        node(id_, "mapRange", interpolation="smooth", fromMin=lo, fromMax=hi, toMin=a, toMax=b)
        link(value, id_ + ".Value")
        return id_ + ".Value"
    def blend(id_, mode, fac, a, b):
        node(id_, "mixColor", mode=mode, **({"fac": fac} if isinstance(fac, (int, float)) else {}), **({"colorA": a} if isinstance(a, list) else {}), **({"colorB": b} if isinstance(b, list) else {}))
        for v, socket in ((fac, "Fac"), (a, "ColorA"), (b, "ColorB")):
            if isinstance(v, str): link(v, f"{id_}.{socket}")
        return id_ + ".Color"
    node("uv", "texCoord")
    node("place", "separateVector"), link("uv.UV", "place.Vector")
    blot = noise_("blot", 4.5, 6, .6)
    node("tone", "colorRamp", ramp=[{"position": .25, "color": [.52, .47, .41, 1]}, {"position": .45, "color": [.80, .76, .70, 1]}, {"position": .6, "color": [.95, .93, .89, 1]}, {"position": .8, "color": [1, 1, 1, 1]}])
    link(blot, "tone.Fac")
    fine = noise_("fine", 46, 5, .62)
    c = blend("grain", "multiply", .55, "tone.Color", "fineTone.Color")
    node("fineTone", "colorRamp", ramp=[{"position": .3, "color": [.55, .52, .48, 1]}, {"position": .62, "color": [1, 1, 1, 1]}])
    link(fine, "fineTone.Fac")
    # Rain.
    runs = step("runs", noise_("rain", 1, 4, .6, (34, 1.1, 1)), .52, .86)
    where = step("where", noise_("rainPlace", 3.2, 2), .42, .66)
    c = blend("streaked", "multiply", math("rainFac", "multiply", math("rainBoth", "multiply", runs, where), .62), c, [.36, .31, .25, 1])
    # Hair cracks.
    node("warp", "mapping", scale=[1, 1, 1]), link("uv.UV", "warp.Vector")
    node("cells", "voronoiTexture", feature="edge", scale=8.5, randomness=1)
    node("bend", "vectorMath", operation="add"), node("bendBy", "vectorMath", operation="scale", scale=.05)
    node("bendNoise", "noiseTexture", scale=14, detail=3), link("uv.UV", "bendNoise.Vector"), link("bendNoise.Color", "bendBy.VectorA")
    link("uv.UV", "bend.VectorA"), link("bendBy.Vector", "bend.VectorB"), link("bend.Vector", "cells.Vector")
    crack = math("crack", "multiply", step("hair", "cells.Distance", .0, .011, 1, 0), step("crackPlace", noise_("crackNoise", 3.7, 2), .5, .62))
    c = blend("cracked", "mix", math("crackFac", "multiply", crack, .6), c, [.13, .10, .08, 1])
    # Flakes: more of them near the ground.
    low = step("low", "place.Y", .0, .24, .17, 0)
    lost = math("lost", "add", math("lostNoise", "add", noise_("flake", 7.5, 7, .58), low), math("lostFine", "multiply", fine, .05))
    bare, rim = step("bare", lost, .728, .736), step("rim", lost, .708, .728)
    node("brick", "brickTexture", colorA=[.78, .42, .28, 1], colorB=[.55, .27, .17, 1], mortar=[.62, .55, .46, 1], scale=20, brickWidth=.5, rowHeight=.15, mortarSize=.05, mortarSmooth=.3)
    link("uv.UV", "brick.Vector")
    under = blend("underDirt", "multiply", .8, "brick.Color", "fineTone.Color")
    c = blend("rimmed", "mix", math("rimFac", "multiply", rim, .5), c, [1, .97, .9, 1])
    c = blend("flaked", "mix", bare, c, under)
    # Damp and moss at the foot.
    damp = step("damp", math("dampAt", "add", "place.Y", math("dampNoise", "multiply", noise_("dampClouds", 9, 5), -.16)), -.07, .05, .82, 0)
    c = blend("damped", "multiply", damp, c, [.27, .25, .19, 1])
    # Relief.
    h = math("h1", "add", math("hFine", "multiply", fine, .22), math("hSoft", "multiply", noise_("soft", 15, 4), .55))
    h = math("h2", "subtract", h, math("hBare", "multiply", bare, .42))
    h = math("h3", "subtract", h, math("hBrick", "multiply", math("hMortar", "multiply", bare, "brick.Fac"), .25))
    h = math("h4", "subtract", h, math("hCrack", "multiply", crack, .14))
    node("relief", "bump", strength=.26, distance=.02), link(h, "relief.Height")
    rough = math("rough", "subtract", .93, math("wet", "multiply", damp, .42))
    node("out", "principledOutput")
    link(c, "out.BaseColor"), link(rough, "out.Roughness"), link("relief.Normal", "out.Normal")
    s.tool("material_nodes_set", material=material, nodes=n, links=l, resolution=size)


def stone_nodes(s, material, size=512):
    """A metre of worn granite, near white, so that each stone brings its own colour."""
    n = [_node("uv", "texCoord"), _node("a", "noiseTexture", scale=9, detail=5, roughness=.6), _node("b", "noiseTexture", scale=70, detail=3),
         _node("ramp", "colorRamp", ramp=[{"position": .3, "color": [.42, .41, .40, 1]}, {"position": .5, "color": [.74, .73, .71, 1]}, {"position": .7, "color": [1, 1, 1, 1]}]),
         _node("sum", "math", operation="multiplyAdd", valueB=.35), _node("bump", "bump", strength=.6, distance=.012), _node("out", "principledOutput", roughness=.4)]
    l = [("uv.UV", "a.Vector"), ("uv.UV", "b.Vector"), ("b.Fac", "sum.ValueA"), ("a.Fac", "sum.ValueC"), ("sum.Value", "bump.Height"), ("b.Fac", "ramp.Fac"), ("ramp.Color", "out.BaseColor"), ("bump.Normal", "out.Normal")]
    s.tool("material_nodes_set", material=material, nodes=n, links=[{"from": a, "to": b} for a, b in l], resolution=size)


def pictures(s):
    """Bake both surfaces in a project of their own and bring them here as JPEG, an eighth of the size. Needs no graphics chip.
    Returns {name: {channel: image name}}."""
    side, out = s.__class__(s.name + "Pictures"), {}
    folder = s._temp / "pictures"
    folder.mkdir(exist_ok=True)
    for name, make in (("Plaster", plaster_nodes), ("Granite", stone_nodes)):
        side.material(name, (1, 1, 1)), make(side, name)
        side.tool("material_assign", object="Cube", material=name)
    package = folder / "bake.macpoly"
    ask = [("initialize", {"protocolVersion": "2025-03-26", "clientInfo": {"name": "MacPolyExamples", "version": "3.0"}})]
    ask += [("tools/call", {"name": n, "arguments": a}) for n, a in [*side.calls, ("scene_save", {"path": str(package)})]]
    lines = "\n".join(json.dumps({"jsonrpc": "2.0", "id": i, "method": m, "params": p}) for i, (m, p) in enumerate(ask, 1)) + "\n"
    done = subprocess.run([BINARY, "mcp"], input=lines, text=True, capture_output=True, timeout=600)
    if not package.exists(): raise RuntimeError("The pictures were not made: " + done.stdout[-600:])
    scene = json.loads((package / "scene.json").read_text())
    for image in scene["resources"]["imageResources"]:
        name, _, kind = image["displayName"].removesuffix(".png").partition(" ")
        if name not in ("Plaster", "Granite") or kind not in ("Color", "Bumps"): continue
        label, quality = f"{name} {kind}", 52 if kind == "Color" else 48
        subprocess.run(["/usr/bin/sips", "-s", "format", "jpeg", "-s", "formatOptions", str(quality), str(next(package.glob(f"images/{image['sha256']}*"))), "--out", str(folder / f"{label}.jpg")], check=True, capture_output=True)
        s.tool("image_add", name=label, path=str(folder / f"{label}.jpg"))
        out.setdefault(name, {})["baseColor" if kind == "Color" else "normal"] = label
    shutil.rmtree(package, ignore_errors=True)
    return out


def dress(s, material, images):
    """Put baked pictures on a material."""
    s.tool("build_steps", label=f"Surface of {material}", steps=[{"op": "material.texture", "materialID": material, "channel": c, "imageID": i} for c, i in images.items()])


# ---- Walls ---------------------------------------------------------------
def wall(w, h, openings, colour, seed=1, depth=7.0, reveal=.24, step=1.1, gable=True):
    """A house front with real openings [(x0, x1, y0, y1)], x from the middle and y from the foot, and the mass behind it.
    One picture of old plaster covers it all, so the mesh stays light and carries only the colour. Slots: 0 plaster, 1 trim."""
    m = Tinted()
    def lines(a, b, cuts):
        cuts, out = sorted({a, b, *(c for c in cuts if a < c < b)}), []
        for p, q in zip(cuts, cuts[1:]):
            n = max(1, round((q - p) / step))
            out += [p + (q - p) * i / n for i in range(n)]
        return out + [b]
    xs = lines(-w / 2, w / 2, [v for o in openings for v in o[:2]])
    ys = lines(0, h, [h - .8, *(v for o in openings for v in o[2:])])
    def look(x, y):
        c = mix(colour, (.62, .52, .38), clamp(.16 + .5 * noise(x * .45 + 7, y * .4, seed)))
        return shade(c, (1 + .22 * noise(x * .6, y * .5, seed + 9)) * (1 - .38 * smoothstep(h - .8, h, y)))
    ids = {}
    def at(i, j):
        if (i, j) not in ids: ids[i, j] = m.point((xs[i], ys[j], 0), look(xs[i], ys[j]))
        return ids[i, j]
    for j in range(len(ys) - 1):
        for i in range(len(xs) - 1):
            cx, cy = (xs[i] + xs[i + 1]) / 2, (ys[j] + ys[j + 1]) / 2
            if not any(o[0] < cx < o[1] and o[2] < cy < o[3] for o in openings): m.face((at(i, j), at(i + 1, j), at(i + 1, j + 1), at(i, j + 1)), 0)
    side, b = shade(colour, .8), -reveal
    for x0, x1, y0, y1 in openings:
        facing(m, [(x0, y1, 0), (x1, y1, 0), (x1, y1, b), (x0, y1, b)], (0, -1, 0), 0, ink=side)
        facing(m, [(x0, y0, 0), (x1, y0, 0), (x1, y0, b), (x0, y0, b)], (0, 1, 0), 0, ink=side)
        for x, n in ((x0, 1), (x1, -1)): facing(m, [(x, y0, 0), (x, y1, 0), (x, y1, b), (x, y0, b)], (n, 0, 0), 0, ink=side)
    body = Tinted(shade(colour, .8))
    body.join(box(w, h, depth - reveal), (0, 0, b - (depth - reveal) / 2))
    m.join(body)
    for e in (-1, 1):
        facing(m, [(e * w / 2, 0, 0), (e * w / 2, h, 0), (e * w / 2, h, b), (e * w / 2, 0, b)], (e, 0, 0), 0, ink=side)
        if gable: facing(m, [(e * w / 2, h, 0), (e * w / 2, h, -depth), (e * w / 2, h + depth * .16, -depth / 2)], (e, 0, 0), 0, ink=side)
    if gable:
        for y, k, d in ((h - .34, .13, .10), (h - .21, .10, .18), (h - .11, .11, .27)): m.join(box(w, k, d), (0, y, d / 2 - .02), slot=1, ink=shade(mix(colour, (.62, .54, .42), .55), 1.05))
    return m


def corner_stones(h, foot=0.0):
    """Long and short stones up the corner of a house. The corner is at X = 0, the house lies toward +X and its wall is at Z = 0."""
    m, y, k = Tinted(), foot, 0
    while y < h - .2:
        wide = .44 if k % 2 else .29
        m.join(box(wide, .385, .12, .014, 1), (wide / 2 - .03, y, .025), slot=0)
        y, k = y + .40, k + 1
    return m


def plaster_uv(w, seed):
    """Places the ten-metre plaster picture so that its damp foot meets the ground. Each house gets another part of it."""
    slide, turn = (10 - w) / 10 * ((seed * .37) % 1), seed % 2
    def at(p, n):
        along = p[2] + 7.2 if abs(n[0]) > .7 else p[0] + w / 2
        u = clamp(along / 10 + slide, 0, 1)
        return (1 - u if turn else u, clamp(p[1] / 10.6, .002, .998))
    return at


def shutter_leaf(m, hinge, h, w, angle, side, slot):
    """One louvred leaf. angle 0 closes the window and 175 lies on the wall. side -1 hinges at the left."""
    leaf, t = Mesh(), .034
    for x in (.03, w - .03): leaf.join(box(.06, h, t), (x, 0, 0))
    for y, k in ((0, .11), (h * .47, .07), (h - .07, .07)): leaf.join(box(w - .12, k, t * .9), (w / 2, y, 0))
    n = round((h - .25) / .05)
    for i in range(n):
        y = .125 + (h - .21) * i / n
        if abs(y - h * .47 - .035) < .055: continue
        leaf.face([leaf.point(p) for p in ((.06, y - .022, .015), (w - .06, y - .022, .015), (w - .06, y + .022, -.015), (.06, y + .022, -.015))])
    a, base = angle * pi / 180, len(m.points)
    for p in leaf.points: m.point((hinge[0] - side * (p[0] * cos(a) + p[2] * sin(a)), hinge[1] + p[1], hinge[2] + p[0] * sin(a) - p[2] * cos(a)))
    for f in leaf.faces:
        f = tuple(base + i for i in f)
        m.face(f[::-1] if side < 0 else f, slot)


def window(w=.95, h=1.5, open_=(172, 168), head=True, sill=True, seed=1):
    """A window with everything around it, its opening standing on Y = 0. Slots: 0 stone, 1 shutter paint, 2 wood, 3 glass, 4 lace."""
    m, f, z, t = Tinted(), .13, -.15, .05
    for x in (-1, 1): m.join(box(f, h, .07), (x * (w + f) / 2, 0, .012), slot=0)
    m.join(box(w + 2 * f, f, .08), (0, h, .014), slot=0)
    if head: m.join(box(w + 2 * f + .1, .055, .19, .014, 1), (0, h + f, .05), slot=0)
    if sill: m.join(box(w + 2 * f + .12, .075, .30, .018, 1), (0, -.075, .03), slot=0)
    for x in (-(w - t) / 2, 0, (w - t) / 2): m.join(box(t if x else .075, h, .05), (x, 0, z), slot=2)
    for y in (0, h - t): m.join(box(w, t, .05), (0, y, z), slot=2)
    panes = 3 if h > 1.3 else 2
    for k in range(1, panes): m.join(box(w - .1, .022, .03), (0, h * k / panes, z), slot=2)
    drape = .24 + .12 * (seed % 3) / 2
    for a, b in ((0, drape), (drape, 1 - drape), (1 - drape, 1)):
        facing(m, [(w * (a - .5), 0, z - .01), (w * (b - .5), 0, z - .01), (w * (b - .5), h, z - .01), (w * (a - .5), h, z - .01)], (0, 0, 1), 3 if a == drape else 4)
    for e, angle in zip((-1, 1), open_): shutter_leaf(m, (e * w / 2, .012, .075), h - .02, w / 2, angle, e, 1)
    return m


def door(w=1.15, h=2.6):
    """A panelled double door under a round stone head with a lit fanlight, standing on Y = 0.
    Slots: 0 stone, 1 paint, 2 iron, 3 lit glass."""
    m, r = Tinted(), w / 2
    spring, z = h - r, -.15
    n = 11
    for i in range(n):
        a, b = pi * i / n + .012, pi * (i + 1) / n - .012
        g = .52 if i == n // 2 else .44
        m.join(prism([((r + k) * cos(q), (r + k) * sin(q)) for k, q in ((-.012, a), (g, a), (g, b), (-.012, b))], .15 if i != n // 2 else .2), (0, spring, 0), slot=0)
    y, k = 0, 0
    while y < spring - .02:
        hh = .39 if spring - y > .6 else spring - y
        for e in (-1, 1):
            wide = .30 if k % 2 else .42
            m.join(box(wide, hh - .012, .14, .014, 1), (e * (r + wide / 2 - .012), y, 0), slot=0)
        y, k = y + hh, k + 1
    m.join(box(w, spring, .04), (0, 0, z), slot=1)
    for e in (-1, 1):
        for a, b in ((.08, .30), (.36, .66), (.71, .94)):
            m.join(box(r * .74, spring * (b - a), .03), (e * r / 2, spring * a, z + .022), slot=1)
            m.join(box(r * .50, spring * (b - a) - .13, .03, .014, 1), (e * r / 2, spring * a + .065, z + .042), slot=1)
        m.join(torus(.042, .008, 12, 5), (e * .09, spring * .5, z + .07), (90, 0, 0), slot=2)
    m.join(box(.05, spring, .05), (0, 0, z + .02), slot=1).join(box(w, .07, .07), (0, spring - .035, z + .01), slot=1)
    m.join(prism([(r * cos(pi * i / 14), r * sin(pi * i / 14)) for i in range(15)], .01), (0, spring, z), slot=3)
    for i in range(1, 6):
        a = pi * i / 6
        m.join(bar((0, spring, z + .02), (r * cos(a), spring + r * sin(a), z + .02), .024), slot=2)
    return m


def iron_balcony(w=2.0, d=.72, h=.98, seed=1):
    """A stone slab on brackets with a pot-bellied iron rail. The wall is at Z = 0 and the floor at Y = 0. Slots: 0 stone, 1 iron."""
    m = Tinted()
    m.join(box(w, .085, d, .025, 2), (0, -.085, d / 2), slot=0, ink=(.50, .45, .37)).join(box(w - .12, .05, d - .06, .012, 1), (0, -.135, (d - .06) / 2), slot=0, ink=(.42, .37, .30))
    bracket = [(0, -.42), (.07, -.40), (.12, -.30), (.2, -.2), (d * .55, -.13), (d * .8, -.09), (d * .82, 0), (0, 0)]
    for x in (-w * .36, w * .36): m.join(prism(bracket, .12, smooth=False), (x, -.135, 0), (0, -90, 0), slot=0, ink=(.44, .39, .31))
    e = d - .05
    def belly(t): return .13 * sin(pi * min(1, t * 1.35)) ** 1.3 if t < .74 else .0
    def post(x, z, out):
        path = [(x + out[0] * belly(t), .03 + (h - .03) * t, z + out[1] * belly(t)) for t in (0, .15, .3, .45, .6, .76, 1)]
        m.join(tube(path, .008, 3, caps=False), slot=1)
    n = round((w - .1) / .105)
    for i in range(n + 1): post(-w / 2 + .05 + (w - .1) * i / n, e, (0, 1))
    k = round((d - .1) / .105)
    for i in range(k):
        for x in (-1, 1): post(x * (w / 2 - .05), .03 + (d - .1) * i / k, (x, 0))
    for y, r in ((.035, .014), (h * .76, .009)):
        m.join(tube([(-w / 2 + .05, y, 0), (-w / 2 + .05, y, e), (w / 2 - .05, y, e), (w / 2 - .05, y, 0)], r, 5), slot=1)
    for a, b in (((-w / 2 + .05, h, 0), (-w / 2 + .05, h, e + .02)), ((-w / 2 + .03, h, e), (w / 2 - .03, h, e)), ((w / 2 - .05, h, e + .02), (w / 2 - .05, h, 0))):
        m.join(bar(a, b, .045, .016, up=(0, 1, 0)), slot=1)
    for i in range(0, n, 2):
        x = -w / 2 + .05 + (w - .1) * (i + 1) / n
        if x < w / 2 - .1: m.join(torus(.043, .0055, 10, 3), (x, h * .88, e), (90, 0, 0), slot=1)
    for x in (-1, 1): m.join(sphere(.032, 8, 5), (x * (w / 2 - .05), h + .045, e), slot=1)
    return m


# ---- Roofs ---------------------------------------------------------------
def roof_strip(width=2.0, slope=4.3, columns=8, courses=10, seed=3):
    """Clay tiles down toward +Z over rafters, starting at the ridge. Turn about X for the pitch. Slots: 0 clay, 1 wood."""
    rng, m = random.Random(seed), Tinted()
    w, l = width / columns, slope / courses
    for c in range(courses):
        for k in range(columns):
            x = -width / 2 + (k + .5) * w + rng.uniform(-.006, .006)
            z0, z1 = c * l, (c + 1.14) * l
            ink = shade(mix((.42, .155, .07), (.50, .30, .17), rng.random() ** 1.6), rng.uniform(.6, 1.1))
            if rng.random() < .12: ink = mix(ink, (.17, .16, .07), .6)
            m.ink = ink
            rows = [[(x + w * .54 * f * cos(pi - pi * i / 4), lift + w * .44 * f * sin(pi * i / 4), z) for i in range(5)] for z, lift, f in ((z0, 0, .84), (z1, .028, 1))]
            m.grid(rows, slot=0, flip=True)
            outer = [m.point(p) for p in rows[1]]
            m.face(outer[::-1], 0)
    m.join(box(width, .045, slope - .03), (0, -.045, slope / 2), slot=0, ink=(.20, .085, .045))
    for i in range(4): m.join(box(.085, .11, 1.2), (-width / 2 + (i + .5) * width / 4, -.155, slope - .68), slot=1, ink=(.11, .065, .038))
    return m


def gutter(length_x, drop, x=0.0):
    """A half-round copper gutter with a downpipe at x. Its rim is at Y = 0 and the wall at Z = -0.62."""
    m = Mesh()
    r = .075
    rows = [[(-length_x / 2 + length_x * t, -r * sin(pi * i / 8), r * cos(pi * i / 8)) for t in (0, .25, .5, .75, 1)] for i in range(9)]
    m.grid(rows)
    m.grid([[(p[0], p[1] * .9, p[2] * .9) for p in row] for row in rows], flip=True)
    path = [(x, -.06, 0), (x, -.15, -.02), (x, -.22, -.12), (x, -.40, -.42), (x, -.49, -.52), (x, -.62, -.55), (x, -drop, -.55)]
    m.join(tube(path, .042, 9))
    for i in range(1, int(drop / 1.7)): m.join(cylinder(.052, .035, 10), (x, -.9 - i * 1.7, -.55))
    return m


# ---- Flowers -------------------------------------------------------------
def geranium(m, p, seed, size=1.0, bloom=None, leaf=1, flower=2, leaves=24, heads=4, hang=0.0):
    """One bushy plant that starts at p."""
    rng = random.Random(seed)
    for _ in range(leaves):
        a, out = rng.uniform(0, tau), rng.uniform(.02, .17) * size
        y = rng.uniform(.02, .2) * size * (1.25 - out / size * 3) - hang * out * 1.6
        c = add(p, (out * cos(a), y, out * sin(a)))
        r = rng.uniform(.028, .048) * size
        n = unit((cos(a) * rng.uniform(.2, .9), rng.uniform(.4, 1), sin(a) * rng.uniform(.2, .9)))
        u, v = frame(n)
        ink = shade(mix((.045, .13, .022), (.13, .24, .045), rng.random()), rng.uniform(.8, 1.2))
        m.face([m.point(add(c, add(mul(u, r * cos(t)), add(mul(v, r * sin(t)), mul(n, r * .22 * cos(2 * t)))))) for t in (tau * k / 6 for k in range(6))], leaf, True)
    red = bloom or (.62, .018, .02)
    for _ in range(heads):
        a, out = rng.uniform(0, tau), rng.uniform(.03, .17) * size
        y = rng.uniform(.17, .29) * size - hang * out * 1.7
        c = add(p, (out * cos(a), y, out * sin(a)))
        m.join(tube([add(p, (out * .4 * cos(a), .06, out * .4 * sin(a))), c], .0028, 3, caps=False), slot=leaf, ink=(.10, .2, .05))
        r = rng.uniform(.026, .042) * size
        tone = shade(red, rng.uniform(.75, 1.25))
        for k in range(9):
            f = (k + .5) / 9
            th, ph = acos(1 - 1.55 * f), k * 2.4
            n = (sin(th) * cos(ph), cos(th), sin(th) * sin(ph))
            u, v = frame(n)
            q, t = add(c, mul(n, r)), rng.uniform(0, tau)
            s_ = r * .8
            ring = [m.point(add(q, add(mul(u, s_ * cos(t + j * tau / 4)), mul(v, s_ * sin(t + j * tau / 4))))) for j in range(4)]
            m.face(ring, flower, True)


def flower_box(w=1.0, seed=1, bloom=None):
    """A clay trough of geraniums that hangs over its front. The wall is at Z = 0. Slots: 0 clay, 1 leaves, 2 flowers."""
    m = Tinted()
    m.join(box(w, .17, .19, .018, 1), (0, 0, .11), slot=0, ink=(.42, .16, .08)).join(box(w + .03, .035, .22, .01, 1), (0, .145, .11), slot=0, ink=(.48, .20, .10))
    n = max(3, round(w / .16))
    for i in range(n): geranium(m, (-w / 2 + .09 + (w - .18) * i / (n - 1), .15, .13 + .03 * (i % 2)), seed * 31 + i, 1.12, bloom, hang=.5)
    return m


def flower_pot(h=.32, r=.17, seed=1, bloom=None, plants=4, size=1.5):
    """Slots: 0 clay, 1 leaves, 2 flowers."""
    m = Tinted()
    m.join(lathe([(0, 0), (r * .68, 0), (r * .72, .01), (r * .94, h * .78), (r * 1.08, h * .8), (r * 1.08, h * .98), (r * 1.0, h), (r * .92, h * .97), (r * .88, h * .9), (0, h * .9)], 28, crease=40), slot=0, ink=(.44, .17, .085))
    for i in range(plants):
        a = tau * i / plants + seed
        geranium(m, (r * .42 * cos(a), h * .9, r * .42 * sin(a)), seed * 17 + i, size, bloom, hang=.35)
    return m


def vine(path, seed=1):
    """The bare stems of a climber along a line."""
    m, line = Mesh(), curve(path, 4)
    for k in range(2): m.join(tube([add(p, (.05 * sin(i * .9 + k * 2), .05 * cos(i * .8 + k * 2), .02 * k)) for i, p in enumerate(line)], [lerp(.032, .010, i / len(line)) for i in range(len(line))], 5, caps=False))
    return m


def sprig(seed=1, size=.42, leaves=75, blooms=48):
    """A cushion of bougainvillea that hangs away from a wall at Z = 0. Slots: 0 leaves, 1 papery flowers."""
    rng, m = random.Random(seed), Mesh()
    def spot():
        a, r_ = rng.uniform(0, tau), size * rng.random() ** .6
        return (r_ * cos(a), r_ * sin(a) * .8, .04 + size * .75 * sqrt(max(0, 1 - (r_ / size) ** 2)) * rng.uniform(.5, 1))
    def blade(p, r_, wide, slot, d):
        u, v = frame(d)
        m.face([m.point(x) for x in (p, add(add(p, mul(d, r_)), mul(u, r_ * wide)), add(p, mul(d, r_ * 2)), add(add(p, mul(d, r_)), mul(u, -r_ * wide)))], slot, True)
    for _ in range(leaves): blade(spot(), rng.uniform(.03, .05), .62, 0, unit((rng.uniform(-1, 1), rng.uniform(-1, .3), rng.uniform(.1, 1))))
    for _ in range(blooms):
        p = add(spot(), (0, 0, .03))
        for k in range(3): blade(p, rng.uniform(.021, .033), .8, 1, unit((cos(tau * k / 3 + p[0] * 50), sin(tau * k / 3 + p[0] * 50), rng.uniform(.3, 1.1))))
    return m


# ---- Ground --------------------------------------------------------------
def camber(x): return .075 * smoothstep(0, 2.9, abs(x))


ARC = .17                          # How far the middle of a row of stones lies uphill of its ends.
DIPS = {0.0: .050, -6.0: .024, -13.5: .034, -27.0: .030}     # Where the street has sunk a little: Z and depth.


def dip(z):
    """The street sinks in straight lines of 1.5 m between stones that kept their height."""
    return max(max(0, 1 - abs(z - at) / 1.5) * deep for at, deep in DIPS.items())


def cobbles(width=5.2, length=1.5, seed=1, tones=5):
    """Worn setts between shared row lines, with staggered seams. Plain blocks with a low crown: a live bevel rounds their shoulders.
    The rows are flat arcs that are the same on both sides, so a tile also fits mirrored. The top is near camber(x) and it repeats along Z.
    Slots: a tone each, then sand and moss in the joints."""
    rng, m = random.Random(seed), Mesh()
    depths = [rng.uniform(.108, .138) for _ in range(12)]
    k = length / sum(depths)
    edges = [-length / 2]
    for d in depths: edges.append(edges[-1] + d * k)
    def line(r, x):
        """Row line r. The first and the last one are the same line of the next tile, so they do not wander."""
        wander = 0 if r in (0, len(depths)) else .010 * noise(x * 1.7, r * 5.1, 3, seed) + .006 * noise(x * 5, r * 3.3, 9, seed)
        return edges[r] + ARC * ((x * 2 / width) ** 2 - .5) + wander
    def swell(x, z): return .0055 * noise(x * 1.1, 3 * cos(tau * z / length) * .3, 3 * sin(tau * z / length) * .3 + 7, seed)
    for r in range(len(depths)):
        wide = [rng.uniform(.105, .168) for _ in range(38)]
        if r % 2: wide[0], wide[-1] = .085, .090
        cuts = [-width / 2]
        for w in wide: cuts.append(cuts[-1] + w * width / sum(wide))
        for a, b in zip(cuts, cuts[1:]):
            gap = lambda: rng.uniform(.0015, .0040)
            lean = [rng.gauss(0, .004) for _ in range(2)]
            corners = [(a + gap() + lean[0], r + 1), (b - gap() + lean[1], r + 1), (b - gap() - lean[1], r), (a + gap() - lean[0], r)]
            corners = [(x_, line(n, x_) + (gap() if n == r else -gap())) for x_, n in corners]
            cx, cz = sum(p[0] for p in corners) / 4, sum(p[1] for p in corners) / 4
            y, tx, tz = camber(cx) + swell(cx, cz) + rng.gauss(0, .003), rng.gauss(0, .020), rng.gauss(0, .020)
            top = [m.point((x_, y + (x_ - cx) * tx + (z_ - cz) * tz, z_)) for x_, z_ in corners]
            low = [m.point((x_, y - .050, z_)) for x_, z_ in corners]
            crown = m.point((cx + rng.uniform(-.007, .007), y + rng.uniform(.009, .015), cz + rng.uniform(-.006, .006)))
            slot = rng.choice((0, 0, 0, 1, 1, 1, 2, 2, 3, 3, 4)) % tones
            for i in range(4):
                j = (i + 1) % 4
                m.face((top[i], top[j], crown), slot, True)
                m.face((low[i], low[j], top[j], top[i]), slot, True)
    # What lies between them.
    nx, nz = 26, 8
    rows = [[(-width / 2 + width * i / nx, camber(-width / 2 + width * i / nx) - .015, -length / 2 + length * j / nz) for i in range(nx + 1)] for j in range(nz + 1)]
    bed = Mesh()
    bed.grid(rows[::-1])
    for f in bed.faces:
        c = bed.points[f[0]]
        m.face([m.point(bed.points[i]) for i in f], tones + (noise(c[0] * 2.3, c[2] * 2.3, 4, seed) + .25 * smoothstep(1.4, 2.6, abs(c[0])) > .22), True)
    return m


def kerb_slabs(width=.75, length=3.0, seed=1):
    """Worn paving slabs beside a house."""
    rng, m = random.Random(seed), Tinted()
    z = -length / 2
    while z < length / 2 - .01:
        d = rng.uniform(.42, .72)
        if length / 2 - z - d < .3: d = length / 2 - z
        c = shade(mix((.20, .175, .145), (.27, .245, .21), rng.random()), rng.uniform(.8, 1.1))
        m.join(box(width - .012, .1, d - .014, .014, 1), (0, -.1 + rng.uniform(-.005, .005), z + d / 2), (rng.uniform(-.5, .5), 0, rng.uniform(-.4, .4)), ink=c)
        z += d
    return m


def puddle(z, level, seed, lean=(0, 0)):
    """Still water around (0, z), flat along the street, `level` above it. It reaches a little farther than the place where the tops
    of the sunken stones come up to it, so the stones themselves draw the shore, and it thins out in the joints between them."""
    m, n = Mesh(), 64
    def depth(x, dz): return level - (camber(x) - dip(z + dz)) - .006 + lean[0] * x + lean[1] * dz
    reach = []
    for i in range(n):
        a = tau * i / n
        r = next((k * .02 for k in range(5, 120) if depth(k * .02 * cos(a), k * .02 * sin(a)) + .008 * noise(1.5 * cos(a), 1.5 * sin(a), seed) + .004 * noise(3.4 * cos(a), 3.4 * sin(a), seed + 4) < 0), 2.4)
        reach.append(r)
    for _ in range(6): reach = [(reach[i - 1] + 2 * reach[i] + reach[(i + 1) % n]) / 4 for i in range(n)]
    m.face([m.point((r * cos(tau * i / n), 0, r * sin(tau * i / n))) for i, r in enumerate(reach)][::-1], 0, False)
    return m


WATER = 3.6     # Metres across one picture of water shade.


def houses_shade(x, z):
    """How much sky the front water keeps: the houses beside the street would stand in its left, right and near sides."""
    return .98 - .36 * smoothstep(.1, 1.05, abs(x + .03)) - .32 * smoothstep(-.55, .95, z)


def clouds_shade(seed):
    """Soft uneven shade for water farther up the street, long toward the eye because the street is seen so flat."""
    return lambda x, z: .80 + .20 * noise(2.1 * x, .9 * z, seed) + .06 * noise(4.6 * x, 1.7 * z, seed + 3) - .14 * smoothstep(.3, 1.1, abs(x))


def shade_water(s, material, shade, size=64):
    """Dim the sky that lies in still water, by shade(x, z) from 0 to 1. Only the live view uses it: the picture holds occlusion in red, and
    leaves gloss (green) and metal (blue) as they are, so the realistic view keeps its true mirror."""
    rows = b"".join(b"\0" + b"".join(bytes((round(255 * clamp(shade(WATER * ((i + .5) / size - .5), WATER * ((j + .5) / size - .5)))), 255, 0)) for i in range(size)) for j in range(size))
    def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    folder = s._temp / "pictures"
    folder.mkdir(exist_ok=True)
    picture = folder / f"{material} Shade.png"
    picture.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))
    s.tool("image_add", name=f"{material} Shade", path=str(picture))
    dress(s, material, {"metallicRoughness": f"{material} Shade"})



def awning(w=4.6, reach=1.5, drop=.52, stripes=16):
    """A striped canvas awning with a scalloped edge. The wall is at Z = 0 and its top at Y = 0. Slots: 0 cream, 1 stripe, 2 iron."""
    m = Tinted()
    def y(t, x): return -drop * t - .045 * sin(pi * t) * (1 + .25 * sin(x * 5))
    for k in range(stripes):
        a, b = -w / 2 + w * k / stripes, -w / 2 + w * (k + 1) / stripes
        m.grid([[(lerp(a, b, u), y(t, lerp(a, b, u)), .03 + reach * t) for u in (0, .5, 1)] for t in (i / 8 for i in range(9))], slot=k % 2, flip=True)
        rows = []
        for t in (0, .4, .75, 1):
            rows.append([(lerp(a, b, u), y(1, lerp(a, b, u)) - t * (.13 + .075 * sin(pi * u) ** .6), .03 + reach + .012 * t * sin(k * 1.7 + u * 3)) for u in (0, .15, .35, .5, .65, .85, 1)])
        m.grid(rows, slot=k % 2, flip=True)
    for x in (-w / 2 + .03, w / 2 - .03):
        m.join(tube([(x, -drop - .02, .03), (x, -drop - .01, reach)], .014, 7), slot=2).join(tube([(x, 0, .03), (x, -drop, reach)], .012, 7), slot=2)
    m.join(tube([(-w / 2, -drop - .01, reach + .02), (w / 2, -drop - .01, reach + .02)], .016, 8), slot=2)
    m.join(tube([(-w / 2, 0, .04), (w / 2, 0, .04)], .035, 10), slot=2)
    return m


def shopfront(w=4.6, h=2.85):
    """A glazed wooden cafe front with a warm room behind, standing on Y = 0. Slots: 0 paint, 1 paler paint, 2 lit room."""
    m, z, n = Tinted(), -.10, 5
    facing(m, [(-w / 2, 0, z - .06), (w / 2, 0, z - .06), (w / 2, h, z - .06), (-w / 2, h, z - .06)], (0, 0, 1), 2)
    m.join(box(w, .55, .07), (0, 0, z), slot=0)
    for i in range(n + 1): m.join(box(.075, h, .11, .01, 1), (-w / 2 + .0375 + (w - .075) * i / n, 0, z + .02), slot=0)
    for y, k in ((.52, .08), (h - .62, .06), (h - .1, .1)): m.join(box(w, k, .10), (0, y, z + .02), slot=1)
    for i in range(n):
        a = -w / 2 + .0375 + (w - .075) * (i + .5) / n
        m.join(box(w / n - .19, .36, .03), (a, .1, z + .04), slot=1).join(box(.022, .5, .03), (a, h - .6, z), slot=0)
    # Shapes against the light: a shelf of bottles and three hanging lamps.
    rng = random.Random(5)
    m.join(box(w - .1, .03, .05), (0, 1.42, z - .03), slot=0)
    x = -w / 2 + .16
    while x < w / 2 - .15:
        tall, r_ = rng.uniform(.17, .34), rng.uniform(.026, .042)
        if rng.random() < .82: m.join(lathe([(r_, 0), (r_, tall * .58), (r_ * .36, tall * .76), (r_ * .36, tall)], 4), (x, 1.45, z - .03), slot=rng.randrange(2))
        x += rng.uniform(.085, .15)
    for k in (-1, 0, 1):
        m.join(lathe([(.17, 0), (.05, .11), (.02, .16), (0, .17)], 12), (k * w / 3.2, 1.98, z - .03), slot=0).join(box(.012, .62, .012), (k * w / 3.2, 2.14, z - .03), slot=0).join(sphere(.06, 10, 6), (k * w / 3.2, 1.965, z - .03), slot=3)
    return m.join(box(w + .5, .13, .2, .02, 1), (0, h + .3, .05), slot=0).join(box(w + .36, .32, .07), (0, h, .03), slot=1)


def bistro_table(h=.73, r=.32):
    """A marble top on a cast-iron foot. Slots: 0 marble, 1 iron, 2 brass."""
    m = Mesh()
    m.join(cylinder(r, .022, 26, bevel=.007), (0, h - .022, 0), slot=0).join(torus(r, .0075, 26, 4), (0, h - .012, 0), slot=2)
    m.join(lathe([(.03, .16), (.045, .18), (.03, .22), (.02, .30), (.024, .42), (.034, .46), (.02, .5), (.019, h - .08), (.05, h - .04), (.13, h - .022), (0, h - .022)], 14, crease=60), slot=1)
    for k in range(3):
        a = tau * k / 3 + .3
        path = ((.02, .25), (.07, .255), (.13, .21), (.18, .13), (.22, .06), (.265, .022), (.30, .013))
        m.join(tube([(p * cos(a), q, p * sin(a)) for p, q in path], [.02, .02, .018, .016, .015, .017, .02], 6), slot=1)
    return m


def bistro_chair():
    """A folding chair with slats. It faces +Z. Slots: 0 painted slats, 1 iron."""
    m = Mesh()
    w, seat = .40, .455
    for x in (-w / 2, w / 2):
        m.join(bar((x, 0, .24), (x, .86, -.27), .008, .026, up=(0, .5, .86)), slot=1)
        m.join(bar((x * .92, 0, -.25), (x * .92, seat - .01, .20), .008, .026, up=(0, .6, -.8)), slot=1)
        m.join(bar((x * .92, seat - .012, -.19), (x * .92, seat - .012, .21), .008, .024, up=(0, 1, 0)), slot=1)
    for y, z in ((.10, .18), (.12, -.13)): m.join(tube([(-w / 2, y, z), (w / 2, y, z)], .006, 6), slot=1)
    for i in range(6): m.join(box(w + .02, .015, .052, .005, 1), (0, seat, -.165 + i * .069), slot=0)
    for t in (.80, .94):
        c = (0, .86 * t, .24 - .51 * t)
        rows = []
        for y, z in ((-.032, .0), (.032, .0)):
            rows.append([(-w / 2 - .01 + (w + .02) * i / 8, c[1] + y, c[2] - y * .59 - .035 * sin(pi * i / 8) + .012) for i in range(9)])
        m.grid(rows, slot=0)
        m.grid([[add(p, (0, .004, -.014)) for p in row] for row in rows], slot=0, flip=True)
        m.grid([rows[1], [add(p, (0, .004, -.014)) for p in rows[1]]], slot=0)
        m.grid([[add(p, (0, .004, -.014)) for p in rows[0]], rows[0]], slot=0)
    return m


def cup(steam=False):
    """A small cup of coffee on a saucer with a spoon. Slots: 0 china, 1 coffee, 2 steel."""
    m = Mesh()
    m.join(lathe([(0, 0), (.042, 0), (.045, .003), (.072, .012), (.074, .0145), (.045, .007), (0, .006)], 16, crease=60), slot=0)
    m.join(lathe([(0, .007), (.02, .007), (.024, .012), (.034, .028), (.038, .052), (.039, .062), (.0365, .062), (.035, .05), (0, .05)], 16, crease=60), slot=0)
    m.join(lathe([(.0355, .0525), (0, .0525)], 24), slot=1)
    m.join(tube([(.036, .052, 0), (.054, .052, 0), (.058, .038, 0), (.048, .026, 0), (.034, .026, 0)], .0036, 7), slot=0)
    m.join(tube([(-.03, .016, .055), (.03, .017, .062)], .0022, 5), slot=2).join(sphere(1, 12, 6), (.04, .017, .063), scale=(.013, .003, .008), slot=2)
    return m


def tumbler():
    m = Mesh()
    m.join(lathe([(0, 0), (.026, 0), (.028, .003), (.033, .10), (.0315, .10), (.027, .008), (0, .008)], 24, crease=50), slot=0)
    return m


def little_vase(seed=3):
    """Slots: 0 glass, 1 leaves, 2 flowers."""
    m = Tinted()
    m.join(lathe([(0, 0), (.028, 0), (.038, .02), (.036, .05), (.018, .085), (.016, .11), (.021, .12), (.017, .12), (.012, .1), (0, .1)], 24, crease=60), slot=0, ink=(.10, .28, .27))
    geranium(m, (0, .10, 0), seed, .62, (.85, .30, .03), leaves=10, heads=5)
    return m


def chalkboard(seed=1):
    """A folding menu board that faces +Z. Slots: 0 wood, 1 slate, 2 chalk."""
    m, h, w = Tinted(), 1.02, .58
    face = Tinted()
    for x in (-1, 1): face.join(box(.045, h, .024, .005, 1), (x * (w / 2 - .022), 0, 0), slot=0, ink=(.24, .12, .055))
    for y in (.13, h - .045): face.join(box(w - .09, .045, .022, .005, 1), (0, y, 0), slot=0, ink=(.24, .12, .055))
    face.join(box(w - .08, h - .2, .010), (0, .16, -.002), slot=1, ink=(.022, .026, .025))
    slate = len(face.faces)
    def chalk(points, t=.0045, c=(.75, .73, .66)):
        for a, b in zip(points, points[1:]):
            d = unit((b[0] - a[0], b[1] - a[1], 0))
            n = (-d[1] * t / 2, d[0] * t / 2, 0)
            facing(face, [add((*a, .005), n), sub((*a, .005), n), sub((*b, .005), n), add((*b, .005), n)], (0, 0, 1), 2)
    rng = random.Random(seed)
    # A steaming cup, then handwriting too small to read, with prices.
    bowl = [(-.075 + .15 * i / 12, .72 - .085 * sin(pi * i / 12) ** .7) for i in range(13)]
    chalk(bowl), chalk([(-.08, .72), (.08, .72)]), chalk([(-.105, .625), (.105, .625)])
    chalk([(.072 + .045 * sin(pi * i / 8), .71 - .05 * i / 8) for i in range(9)])
    for k in (-.035, 0, .035): chalk([(k + .010 * sin(i * 1.2), .75 + i * .012) for i in range(8)], .0035)
    for r in range(6):
        y, x = .55 - r * .058, -.20
        for word in range(rng.choice((1, 2, 2))):
            n = rng.randint(5, 9)
            chalk([(x + i * .0085, y + (.011 if i % 2 else -.003) * rng.uniform(.5, 1.5) + (.014 if rng.random() < .15 else 0)) for i in range(n)], .003, (.72, .70, .62) if r % 3 else (.80, .55, .20))
            x += n * .0085 + .018
        chalk([(.14, y), (.15, y + .016), (.158, y), (.15, y - .004), (.141, y + .006)], .003), chalk([(.175, y + .014), (.19, y + .014), (.178, y - .004)], .003)
    back = Tinted().join(face)
    back.faces, back.slots, back.smooth = back.faces[:slate], back.slots[:slate], back.smooth[:slate]
    m.join(face, (0, 0, .19), (-10.5, 0, 0)).join(back, (0, 0, -.19), (0, 180, 0))
    # The rear board leans the other way.
    n = len(face.points)
    for i in range(len(m.points) - n, len(m.points)):
        x, y, z = m.points[i]
        m.points[i] = (x, y * cos(.183), z + y * sin(.183))
    return m


# ---- Street things -------------------------------------------------------
def wall_lamp(glass=1):
    """A lantern on a scrolled iron arm. The wall is at Z = 0. Slots: 0 iron, 1 lit glass."""
    m = Mesh()
    m.join(box(.09, .5, .02, .006, 1), (0, -.22, .01)).join(tube(curve([(0, .16, .01), (0, .2, .2), (0, .2, .45), (0, .17, .6)], 5), .013, 7))
    m.join(tube(curve([(0, -.16, .015), (0, -.10, .18), (0, .06, .31), (0, .16, .33), (0, .15, .23), (0, .08, .22), (0, .085, .27)], 5), .009, 6))
    y, z = -.36, .6
    k = 4
    def ring(r, h): return [(r * cos(tau * (i + .5) / k), h, r * sin(tau * (i + .5) / k)) for i in range(k)]
    low, high = ring(.10, .04), ring(.165, .33)
    for i in range(k):
        j = (i + 1) % k
        m.join(bar(low[i], high[i], .013), (0, y, z)).join(bar(high[i], high[j], .018), (0, y, z)).join(bar(low[i], low[j], .016), (0, y, z))
        c = tuple((a + b) / 4 for a, b in zip(add(low[i], low[j]), add(high[i], high[j])))
        facing(m, [add(p, (0, y, z)) for p in ([(q[0] * .96, q[1], q[2] * .96) for q in (low[j], low[i], high[i], high[j])])], (c[0], 0, c[2]), 1)
    m.join(lathe([(0, .33), (.185, .33), (.18, .35), (.09, .42), (.085, .45), (.095, .455), (.03, .5), (.012, .515), (.016, .54), (0, .56)], 4, smooth=False), (0, y, z), (0, 45, 0))
    m.join(cylinder(.085, .03, 12), (0, y + .015, z)).join(sphere(.02, 8, 6), (0, y, z))
    m.join(tube([(0, y + .54, z), (0, .175, z)], .007, 5))
    return m


def garment(kind, seed=1):
    """Washing that hangs from Y = 0 along X. One double-sided slot."""
    rng = random.Random(seed)
    f = rng.uniform(0, 9)
    if kind in ("sheet", "towel"):
        big = kind == "sheet"
        w, h, nx, ny = (1.65, 1.35, 44, 9) if big else (.52, .86, 18, 7)
        pegs = (.04, .5, .96) if big else (.12, .88)
        def at(u, v):
            # It sags between the pegs. Folds start there, spread and grow softer on the way down.
            near = min(abs(u - p) for p in pegs)
            sag = (.095 if big else .045) * smoothstep(0, .23 if big else .38, near) * (1 - .55 * v)
            pull = exp(-near * 16) * exp(-v * 3)
            fold = sin(u * (31 if big else 15) + f + 1.3 * sin(v * 1.9 + f)) + .55 * sin(u * (13 if big else 7) - f * 2 + v * 1.4)
            fold = fold * abs(fold) ** .35
            z = (.020 + .085 * smoothstep(0, .75, v)) * fold * (1 if big else .6) - .03 * pull + .13 * v * v + .05 * v * sin(u * 2.6 + f)
            x = w * (u - .5) * (1 - .055 * v) + .035 * v * sin(f) + .010 * fold * v
            return (x, -h * v - sag - .022 * sin(u * 3 + f) * v - .010 * fold * v, z)
        return cloth([[at(i / nx, 1 - j / ny) for i in range(nx + 1)] for j in range(ny + 1)])
    m = Tinted()
    if kind == "shirt":
        # Upside down from its hem: body, then two hanging sleeves.
        def body(v): return .255 + .02 * sin(v * 3) - .10 * smoothstep(.86, 1, v)
        m.join(cloth([[((u * 2 - 1) * body(v), -.70 * v, .05 * sin(u * 8 + f) * (.3 + v) + .05 * v * v + bulge) for u in (i / 12 for i in range(13))] for v, bulge in ((1 - j / 7, .0) for j in range(8))]))
        for e in (-1, 1):
            rows = []
            for j in range(6):
                t = 1 - j / 5
                y, x = -.60 - .46 * t, e * (.215 + .09 * sin(pi * min(1, t * 1.2)) * .5 + .05 * t)
                half = lerp(.095, .062, t)
                rows.append([(x + (u * 2 - 1) * half, y + (u - .5) * .1 * e * (1 - t), .03 + .035 * sin(u * 6 + t * 4 + f) + .05 * t) for u in (i / 4 for i in range(5))])
            m.join(cloth(rows))
    if kind == "sock":
        rows = []
        for j in range(12):
            t = 1 - j / 11
            y, x, half = -.30 * min(1, t * 1.25), .085 * max(0, t * 5 - 4) + .01 * sin(t * 5), .043 - .006 * sin(pi * t)
            rows.append([(x + (u * 2 - 1) * half, y + (.05 * (u - .3) * max(0, t * 5 - 4)), .012 * sin(u * 4 + f)) for u in (i / 4 for i in range(5))])
        m.join(cloth(rows))
    return m


def peg():
    m = Mesh()
    for z in (-1, 1): m.join(box(.012, .075, .006), (0, -.045, z * .006), (z * 4, 0, 0))
    return m


def bicycle(frame_ink=(.05, .19, .19)):
    """A town bicycle that rolls toward +X, with mudguards, a basket and a leather saddle.
    Slots: 0 paint, 1 rubber, 2 bright steel, 3 leather, 4 wicker, 5 paint of the chain guard."""
    m = Tinted()
    R, rear, front = .335, (-.53, .345, 0), (.54, .345, 0)
    crank, seat, head, low = (-.09, .285, 0), (-.235, .80, 0), (.335, .855, 0), (.385, .66, 0)
    def t(a, b, r, slot=0, sides=7, ink=None): m.join(tube([a, b], r, sides), slot=slot, ink=ink or frame_ink)
    for c in (rear, front):
        m.join(torus(R - .012, .0165, 36, 5), c, (90, 0, 0), slot=1, ink=(.02, .019, .018))
        m.join(torus(R - .034, .0095, 36, 3), c, (90, 0, 0), slot=2, ink=(.62, .60, .56))
        m.join(cylinder(.017, .075, 12), add(c, (0, 0, -.0375)), (90, 0, 0), slot=2, ink=(.6, .6, .58))
        for i in range(28):
            a, e = tau * i / 28, 1 if i % 2 else -1
            b = a + (.42 if i % 4 < 2 else -.42)
            m.join(tube([add(c, (.016 * cos(b), .016 * sin(b), e * .026)), add(c, ((R - .036) * cos(a), (R - .036) * sin(a), 0))], .0013, 3, caps=False), slot=2, ink=(.7, .68, .64))
        lo, hi = (-10, 178) if c == rear else (18, 176)
        rows = [[add(c, ((R + .022 - .012 * (u * u)) * cos(a), (R + .022 - .012 * u * u) * sin(a), .026 * u)) for a in (radians_(lo + (hi - lo) * i / 13) for i in range(14))] for u in (-1, 0, 1)]
        guard = Tinted(shade(frame_ink, 1.1))
        guard.grid(rows, slot=0)
        guard.grid([[add(c, mul(sub(p, c), .993)) for p in row] for row in rows], slot=0, flip=True)
        m.join(guard)
    # A step-through frame: two curved top tubes.
    m.join(tube(curve([low, (.22, .47, 0), (.02, .315, 0), crank], 4), .0165, 7), slot=0, ink=frame_ink)
    m.join(tube(curve([(.355, .775, 0), (.20, .60, 0), (.0, .50, 0), (-.165, .52, 0)], 3), .0145, 7), slot=0, ink=frame_ink)
    t(crank, seat, .0155), t(low, head, .0205)
    for z in (-1, 1):
        t(add(crank, (0, 0, z * .02)), add(rear, (0, 0, z * .052)), .009), t(add(seat, (.012, -.05, z * .012)), add(rear, (0, 0, z * .052)), .0075)
        m.join(tube(curve([(.392, .63, z * .02), (.43, .54, z * .045), (.50, .40, z * .05), (.54, .345, z * .05)], 3), .0095, 6), slot=0, ink=frame_ink)
    t((.39, .645, -.045), (.39, .645, .045), .016)
    t(seat, (-.262, .90, 0), .0125, 2, ink=(.6, .58, .55))
    # Handlebars that sweep back.
    t(head, (.318, .955, 0), .0125, 2, ink=(.6, .58, .55))
    for z in (-1, 1):
        m.join(tube(curve([(.318, .955, 0), (.375, .965, z * .10), (.36, .985, z * .22), (.25, .99, z * .275), (.15, .975, z * .285)], 3), .0105, 6), slot=2, ink=(.62, .6, .57))
        m.join(tube([(.245, .989, z * .277), (.125, .972, z * .286)],   .0155, 8), slot=3, ink=(.20, .085, .035))
        m.join(tube(curve([(.30, .975, z * .25), (.24, .955, z * .30), (.16, .945, z * .305)], 4), .0045, 6), slot=2, ink=(.6, .6, .58))
    # Saddle.
    rows = []
    for i in range(9):
        u = i / 8
        x, half = lerp(-.40, -.115, u), lerp(.098, .018, smoothstep(.1, .85, u)) * min(1, .45 + u * 4)
        top = .945 + .012 * cos(u * pi) + .010 * (1 - u) ** 3
        rows.append([(x, top - .035 * (1 - cos(a)) - .004, half * sin(a) * 1.05) for a in (lerp(-2.0, 2.0, k / 6) for k in range(7))])
    sad = Tinted((.22, .085, .03))
    sad.grid(rows, slot=3, flip=False)
    if sad.normal(sad.faces[len(sad.faces) // 2 + 2])[1] < 0: sad.faces = [f[::-1] for f in sad.faces]
    under = Tinted((.05, .03, .02))
    under.grid([[add(p, (0, -.006, 0)) for p in r] for r in rows], slot=3)
    if under.normal(under.faces[len(under.faces) // 2 + 2])[1] > 0: under.faces = [f[::-1] for f in under.faces]
    m.join(sad).join(under)
    for z in (-.05, .05): m.join(torus(.017, .0035, 8, 3), (-.35, .905, z), slot=2, ink=(.5, .5, .5)).join(tube([(-.35, .87, z), (-.35, .925, z)], .012, 7), slot=2, ink=(.4, .4, .4))
    # Crank, chain guard, pedals, stand.
    m.join(cylinder(.085, .006, 18), add(crank, (0, 0, .045)), (90, 0, 0), slot=2, ink=(.55, .54, .5))
    # The guard follows the chain: a long drop shape around both sprockets, with rounded shoulders and a pressed line.
    def drop(grow):
        a, b, ra, rb = (crank[0], crank[1]), (rear[0], rear[1]), .098 + grow, .046 + grow
        along = atan2(b[1] - a[1], b[0] - a[0])
        open_ = acos((ra - rb) / hypot(b[0] - a[0], b[1] - a[1]))
        return [(a[0] + ra * cos(along + q), a[1] + ra * sin(along + q)) for q in (open_ + (tau - 2 * open_) * i / 16 for i in range(17))] + \
               [(b[0] + rb * cos(along + q), b[1] + rb * sin(along + q)) for q in (-open_ + 2 * open_ * i / 10 for i in range(11))]
    guard = Tinted(shade(frame_ink, 1.1))
    guard.grid([[(x, y, z) for x, y in drop(g)] for g, z in ((0, .046), (0, .060), (-.004, .066), (-.012, .069), (-.022, .069), (-.026, .0665), (-.030, .069), (-.038, .070))], closed_u=True, slot=5)
    flat = [guard.point((x, y, .070)) for x, y in drop(-.038)]
    guard.face(flat, 5, True)
    m.join(guard)
    for e in (-1, 1):
        d = (.155 * e * .5, -.155 * e * .86, 0)
        t(add(crank, (0, 0, e * .07)), add(add(crank, d), (0, 0, e * .08)), .009, 2, 7, (.6, .6, .57))
        m.join(box(.085, .02, .065, .004, 1), add(add(crank, d), (0, -.01, e * .12)), slot=1, ink=(.03, .03, .03))
    t(add(crank, (-.02, .0, -.02)), (-.20, .02, -.17), .008, 2, 6, (.5, .5, .48))
    # Rack, lamps and basket.
    for z in (-.055, .055):
        t((-.28, .735, z), (-.74, .735, z), .005, 2, 6, (.5, .5, .48)), t((-.70, .735, z), add(rear, (0, 0, z)), .004, 2, 5, (.5, .5, .48))
    for i in range(5): t((-.36 - .09 * i, .735, -.055), (-.36 - .09 * i, .735, .055), .004, 2, 5, (.5, .5, .48))
    m.join(lathe([(0, 0), (.018, .004), (.034, .03), (.040, .06), (.043, .065), (.036, .066), (0, .055)], 12, crease=60), (.41, .79, 0), (0, 0, -90), slot=2, ink=(.75, .72, .62))
    basket = Tinted((.36, .22, .10))
    def side(v, a):
        p = .55
        co, si = cos(a), sin(a)
        return (.56 + lerp(.10, .135, v) * abs(co) ** p * (1 if co > 0 else -1), .81 + .235 * v, lerp(.135, .175, v) * abs(si) ** p * (1 if si > 0 else -1))
    for k in range(7):
        v = k / 6
        basket.join(tube([add(side(v, tau * i / 16), mul(unit((cos(tau * i / 16), 0, sin(tau * i / 16))), .004 * (1 if (i + k) % 2 else -1))) for i in range(16)], .013 if k < 6 else .016, 3, closed=True), slot=4, ink=shade((.36, .22, .10), .8 + .35 * (k % 3) / 2))
    for i in range(16): basket.join(tube([side(0, tau * i / 16), side(1, tau * i / 16)], .006, 3), slot=4, ink=(.28, .165, .075))
    basket.join(box(.2, .012, .27), (.56, .81, 0), slot=4, ink=(.25, .15, .07))
    m.join(basket)
    return m


def radians_(d): return d * pi / 180


def swallow(flap=.5, bank=0):
    """A swallow that flies toward +X. One slot."""
    m = Mesh()
    body = [(-.085, .0), (-.06, .009), (-.02, .017), (.025, .019), (.055, .014), (.075, .010), (.088, .002)]
    m.join(tube([(x, 0, 0) for x, _ in body], [max(.001, r) for _, r in body], 8))
    for e in (-1, 1):
        def wing(t, back): return (.03 - .02 * t - .15 * t ** 2.2 - back * (.052 * (1 - t) ** .6 + .004), .01 + .12 * flap * sin(t * 2.2), e * (.012 + .165 * t))
        rows = [[wing(i / 7, 0) for i in range(8)], [wing(i / 7, 1) for i in range(8)]]
        m.grid(rows)
        m.grid([[add(p, (0, -.002, 0)) for p in r] for r in rows], flip=True)
        tail = [(-.07, .001, e * .003), (-.10, .001, e * .014), (-.185, .001, e * .045), (-.105, .001, e * .002)]
        facing(m, tail, (0, 1, 0)), facing(m, [add(p, (0, -.002, 0)) for p in tail], (0, -1, 0))
    return m


# ---- The cat: one smooth skin around blended shapes ----------------------
def skin(shapes, low, high, cell):
    """Surface nets around a smooth union of capsules [(a, b, ra, rb, blend)]."""
    nx, ny, nz = (int(ceil((high[i] - low[i]) / cell)) for i in range(3))
    def capsule(p, a, b, ra, rb):
        ab, ap = sub(b, a), sub(p, a)
        t = clamp(dot(ap, ab) / max(1e-9, dot(ab, ab)))
        return length(sub(ap, mul(ab, t))) - lerp(ra, rb, t)
    def field(p):
        d = 9.0
        for a, b, ra, rb, k in shapes:
            e = capsule(p, a, b, ra, rb)
            h = max(k - abs(d - e), 0) / k
            d = min(d, e) - h * h * k * .25
        return d
    v = [[[field((low[0] + i * cell, low[1] + j * cell, low[2] + k * cell)) for k in range(nz + 1)] for j in range(ny + 1)] for i in range(nx + 1)]
    m, ids = Mesh(), {}
    corners = [(a, b, c) for a in (0, 1) for b in (0, 1) for c in (0, 1)]
    edges = [(p, q) for p in corners for q in corners if p < q and sum(abs(x - y) for x, y in zip(p, q)) == 1]
    for i in range(nx):
        for j in range(ny):
            for k in range(nz):
                w = {c: v[i + c[0]][j + c[1]][k + c[2]] for c in corners}
                if min(w.values()) >= 0 or max(w.values()) < 0: continue
                total, n = (0, 0, 0), 0
                for p, q in edges:
                    if (w[p] < 0) != (w[q] < 0):
                        t = clamp(w[p] / (w[p] - w[q]), .1, .9)
                        total, n = add(total, mix(p, q, t)), n + 1
                ids[i, j, k] = m.point(add(low, mul(add((i, j, k), mul(total, 1 / n)), cell)))
    for (i, j, k) in list(ids):
        for axis in range(3):
            d = [0, 0, 0]
            d[axis] = 1
            a, b = v[i][j][k], v[i + d[0]][j + d[1]][k + d[2]]
            if (a < 0) == (b < 0): continue
            o1, o2 = [(0, 1, 0), (0, 0, 1), (1, 0, 0)][axis], [(0, 0, 1), (1, 0, 0), (0, 1, 0)][axis]
            q = [ids.get((i - x * o1[0] - y * o2[0], j - x * o1[1] - y * o2[1], k - x * o1[2] - y * o2[2])) for x, y in ((0, 0), (1, 0), (1, 1), (0, 1))]
            if None in q: continue
            m.face(q if a < 0 else q[::-1], 0, True)
    # Where four faces meet on one edge, two of them get points of their own.
    users = {}
    for n, f in enumerate(m.faces):
        for a, b in zip(f, f[1:] + f[:1]): users.setdefault((min(a, b), max(a, b)), []).append(n)
    for n in {n for u in users.values() if len(u) > 2 for n in u[2:]}: m.faces[n] = tuple(m.point(m.points[i]) for i in m.faces[n])
    return m


def cat():
    """A ginger cat that sits and looks along +X, with its face turned toward +Z. Slots: 0 fur, 1 eye, 2 nose and ears, 3 black, 4 white hairs."""
    c = lambda a, b, ra, rb, k=.03: (a, b, ra, rb, k)
    head, turn_ = (.098, .318, .010), radians(36)
    f, r, up = (cos(turn_), 0, sin(turn_)), (-sin(turn_), 0, cos(turn_)), (0, 1, 0)
    def on(a, b, e): return add(head, add(add(mul(f, a), mul(up, b)), mul(r, e)))
    shapes = [c((-.075, .078, 0), (-.03, .11, 0), .080, .078, .05), c((-.03, .11, 0), (.050, .225, 0), .074, .052, .05), c((.050, .225, 0), (.085, .280, .006), .048, .038, .04),
              c((-.045, .055, .058), (.025, .045, .066), .047, .034), c((-.045, .055, -.058), (.025, .045, -.066), .047, .034),
              c((.0, .014, .068), (.060, .013, .068), .017, .015, .02), c((.0, .014, -.068), (.060, .013, -.068), .017, .015, .02),
              c((.070, .19, .026), (.088, .02, .025), .027, .0145, .02), c((.070, .19, -.026), (.088, .02, -.025), .027, .0145, .02),
              c((.088, .014, .025), (.112, .012, .027), .0165, .0145, .015), c((.088, .014, -.025), (.112, .012, -.027), .0165, .0145, .015)]
    tail = curve([(-.13, .045, 0), (-.165, .024, .05), (-.125, .02, .118), (-.02, .019, .140), (.075, .019, .118), (.115, .018, .088)], 3)
    for a, b in zip(tail, tail[1:]): shapes.append(c(a, b, .0195, .0185, .010))
    face = [c(on(-.012, .004, 0), on(.006, .002, 0), .050, .047, .02), c(on(.012, -.014, -.026), on(.012, -.014, .026), .029, .029, .02),
            c(on(.044, -.017, -.0095), on(.050, -.018, -.0100), .0145, .0125, .010), c(on(.044, -.017, .0095), on(.050, -.018, .0100), .0145, .0125, .010),
            c(on(.040, -.031, 0), on(.044, -.031, 0), .0125, .0110, .012), c(on(.030, .012, 0), on(.050, -.006, 0), .016, .0085, .016),
            c(on(-.02, -.03, 0), (.080, .262, .004), .040, .040, .03)]
    m = Tinted()
    ginger, stripe, cream = (.62, .25, .062), (.27, .080, .018), (.86, .76, .62)
    def fur(p):
        h = sub(p, head)
        a, b, e = dot(h, f), h[1], dot(h, r)
        wob = 1.4 * noise(p[0] * 22, p[1] * 22, p[2] * 22)
        if p[1] > .272:
            lines = smoothstep(.2, .7, cos(e * 330)) * smoothstep(.016, .034, b) + smoothstep(.35, .8, sin(b * 210 + abs(e) * 90 + wob)) * smoothstep(.026, .042, abs(e))
            pale = smoothstep(.030, .046, a) * smoothstep(-.002, -.014, b) + smoothstep(-.022, -.036, b)
            pale += smoothstep(.0085, .004, length(sub((0, b, abs(e)), (0, .021, .021)))) * smoothstep(.02, .035, a)
        else:
            lines = smoothstep(.05, .6, sin(p[1] * 80 + 30 * p[0] + wob * 1.5)) * smoothstep(.075, .045, p[0])
            pale = smoothstep(.034, .018, p[1]) * smoothstep(.02, .06, p[0]) + smoothstep(.055, .085, p[0]) * smoothstep(.12, .16, p[1]) * smoothstep(.050, .022, abs(p[2]))
        return mix(mix(ginger, stripe, clamp(lines) * .95), cream, clamp(pale))
    for part in (skin(shapes, (-.22, -.012, -.15), (.17, .345, .19), .0205), skin(face, (.0, .235, -.09), (.20, .400, .12), .0105)):
        base = len(m.points)
        for p in part.points: m.point(p, fur(p))
        for g in part.faces: m.face(tuple(i + base for i in g), 0, True)
    # Ears: cupped, with a pink inside.
    for e in (-1, 1):
        a, b, tip, back = on(-.004, .034, e * .046), on(.010, .044, e * .012), on(-.004, .096, e * .042), on(-.028, .030, e * .030)
        lip = lambda p, q, t, out: add(mix(p, q, t), mul(f, out))
        left, right = [a, lip(a, tip, .5, .003), tip], [b, lip(b, tip, .5, .004), tip]
        mid = [mix(a, b, .5), lip(mix(a, b, .5), tip, .45, -.012)]
        for slot, ink, d in ((2, (.62, .27, .20), 0),):
            for g in ((left[0], mid[0], mid[1], left[1]), (mid[0], right[0], right[1], mid[1]), (left[1], mid[1], tip), (mid[1], right[1], tip)): facing(m, list(g), f, slot, True, ink)
        for g in ((left[0], left[1], back), (left[1], tip, back), (right[0], right[1], back), (right[1], tip, back)):
            facing(m, list(g), add(mul(f, -.4), mul(sub(mix(*g[:2], .5), mix(a, b, .5)), 30)), 0, True, mix(ginger, stripe, .35))
    # Eyes with dark lids and a slit, then nose, mouth and whiskers.
    for e in (-1, 1):
        eye = on(.0385, .008, e * .0205)
        m.join(sphere(.0128, 12, 8), sub(eye, mul(f, .0022)), slot=3, ink=(.02, .012, .008)).join(sphere(.0112, 14, 10), eye, slot=1, ink=(.62, .60, .10))
        out = add(eye, add(mul(f, .0100), mul(r, -e * .0008)))
        m.join(sphere(1, 8, 6), out, (0, -degrees(turn_), 0), (.0022, .0072, .0030), slot=3, ink=(.01, .008, .006))
        m.join(sphere(.0016, 6, 4), add(out, add(mul(up, .0040), add(mul(f, .0012), mul(r, .0028)))), slot=4, ink=(1, 1, 1))
        for k in range(4):
            root = on(.052, -.016 - .003 * (k % 2), e * (.012 + .002 * k))
            end = add(root, add(mul(r, e * .062), add(mul(up, .014 - .010 * k), mul(f, .006 - .006 * k))))
            facing(m, [add(root, mul(up, .0009)), add(root, mul(up, -.0009)), end], f, 4, False, (.95, .92, .85))
    m.join(sphere(1, 10, 6), on(.0625, -.0085, 0), (0, -degrees(turn_), 0), (.0045, .0045, .0068), slot=2, ink=(.60, .20, .16))
    m.join(tube([on(.0625, -.012, 0), on(.0600, -.023, 0)], .0011, 4), slot=3, ink=(.12, .04, .03))
    for e in (-1, 1): m.join(tube([on(.0600, -.0230, 0), on(.0595, -.0268, e * .005), on(.0555, -.0255, e * .0105)], .0011, 4), slot=3, ink=(.12, .04, .03))
    # Short fur: small tufts that lie along the body and soften its outline.
    rng, skin_faces = random.Random(4), [n for n, k in enumerate(m.slots) if k == 0 and len(m.faces[n]) == 4]
    for n in rng.sample(skin_faces, min(620, len(skin_faces))):
        q = [m.points[i] for i in m.faces[n]]
        c0, n_ = mul(add(add(q[0], q[1]), add(q[2], q[3])), .25), m.normal(m.faces[n])
        on_head = c0[1] > .285
        if on_head and dot(sub(c0, head), f) > .022 or c0[1] < .055 or n_[1] < -.25 or .235 < c0[1] < .30 and c0[0] > .075: continue
        lay = unit(sub((-.35, -1, 0), mul(n_, dot((-.35, -1, 0), n_)))) if abs(n_[1]) < .97 else (-1, 0, 0)
        side = cross(n_, lay)
        w, l = (.0045, .013) if on_head else (.0070, .022)
        facing(m, [add(c0, mul(side, w / 2)), sub(c0, mul(side, w / 2)), add(c0, add(mul(lay, l), mul(n_, l * .34)))], n_, 0, True, shade(fur(c0), rng.uniform(.9, 1.2)))
    return m


def slim_cypress(h=9.0, r=.62, seed=2, tufts=620):
    """A dense, slim cypress: a dark body under upright sprays that feather its outline. Slots: 0 bark, 1 shade, 2 light."""
    rng, m = random.Random(seed), Mesh()
    def wide(t): return r * (.50 + .50 * smoothstep(0, .22, t)) * (1 - smoothstep(.30, 1.02, t) ** 1.25) + .015
    def swell(t, a): return wide(t) * (1 + .20 * noise(cos(a) * 1.7, t * 9, sin(a) * 1.7 + seed) + .10 * noise(cos(a) * 4, t * 24, sin(a) * 4 + seed))
    m.join(cylinder(.11, .8, 7), slot=0)
    rows = [[(swell(t, a) * .88 * cos(a), .45 + (h - .45) * t, swell(t, a) * .88 * sin(a)) for a in (tau * i / 12 for i in range(12))] for t in (j / 18 for j in range(19))]
    m.grid(rows, closed_u=True, slot=1, flip=True)
    for i in range(tufts):
        t = 1 - (1 - (i + rng.random()) / tufts) ** .62
        a = i * 2.39996 + rng.uniform(-.3, .3)
        q = swell(t, a)
        base = (q * .80 * cos(a), .45 + (h - .45) * t, q * .80 * sin(a))
        l, w, out = rng.uniform(.42, .72) * (1 - .45 * t), rng.uniform(.12, .20) * (1 - .5 * t), rng.uniform(.10, .24) * (1 - .6 * t)
        side = (-sin(a) * w, 0, cos(a) * w)
        tip = add(base, (cos(a) * (q * .16 + out), l, sin(a) * (q * .16 + out)))
        facing(m, [add(base, side), sub(base, side), tip], (cos(a), .35, sin(a)), rng.choice((1, 2, 2)), True)
    return m


# ---- Far away ------------------------------------------------------------
def bell_tower(h=22.0, w=4.2):
    """A country church tower with an open belfry and a tiled cap. Slots: 0 plaster, 1 stone, 2 clay, 3 bronze."""
    m = Tinted()
    y, shaft = 0, h * .60
    m.join(box(w, shaft, w), slot=0, ink=(.42, .33, .22))
    for t in (.33, .66, 1.0): m.join(box(w + .35, .28, w + .35), (0, shaft * t - .28, 0), slot=1, ink=(.48, .42, .33))
    for x in (-1, 1):
        for z in (-1, 1): m.join(box(.55, shaft, .55), (x * (w / 2 - .2), 0, z * (w / 2 - .2)), slot=1, ink=(.44, .38, .29))
    y, b = shaft, h * .17
    for x in (-1, 1):
        for z in (-1, 1): m.join(box(w * .27, b, w * .27), (x * w * .365, y, z * w * .365), slot=0, ink=(.42, .33, .22))
    for yaw in range(0, 360, 90):
        a = arch(w * .46, b * .98, w * .13, w * .27, 6)
        m.join(a, rotate((0, y, w * .365), (0, yaw, 0)), (0, yaw, 0), slot=1, ink=(.46, .39, .30))
    m.join(box(w, h * .035, w), (0, y + b, 0), slot=0, ink=(.42, .33, .22)).join(box(w + .6, .3, w + .6), (0, y + b + h * .035, 0), slot=1, ink=(.48, .42, .33))
    m.join(lathe([(0, 0), (.62, 0), (.55, .12), (.36, .55), (.26, .95), (.1, 1.1), (0, 1.12)], 18), (0, y + b * .32, 0), slot=3, ink=(.12, .09, .05))
    m.join(tube([(-w * .4, y + b * .74, 0), (w * .4, y + b * .74, 0)], .08, 6), slot=3, ink=(.07, .05, .04))
    y += b + h * .035 + .3
    m.join(box(w * .74, h * .05, w * .74), (0, y, 0), slot=0, ink=(.42, .33, .22))
    y += h * .05
    cap = lathe([(w * .60, 0), (w * .56, .05), (w * .40, h * .035), (w * .22, h * .085), (w * .07, h * .125), (0, h * .135)], 8, smooth=False)
    m.join(cap, (0, y, 0), (0, 22.5, 0), slot=2, ink=(.33, .13, .07))
    y += h * .135
    m.join(sphere(.17, 12, 8), (0, y + .1, 0), slot=3, ink=(.35, .25, .1)).join(bar((0, y, 0), (0, y + 1.5, 0), .06), slot=3, ink=(.07, .05, .04)).join(bar((-.4, y + 1.05, 0), (.4, y + 1.05, 0), .06), slot=3, ink=(.07, .05, .04))
    return m


# ---- The evening sky at the end of the street
SKY = (-40.0, 7.2, -3.0, 27.0)     # From and to: degrees to the right of the street, then degrees above the horizon.


def evening_sky(a, h):
    """The light of the sky in a direction: gold behind the tower, peach above, soft blue on top, with lit clouds."""
    ramp = ((-3, (3.6, 1.25, .16)), (2.5, (4.6, 1.75, .28)), (6, (3.5, 1.45, .48)), (9.5, (1.6, 1.08, .92)), (13, (.04, .78, 1.75)), (27, (.02, .5, 1.5)))
    c = ramp[-1][1]
    for (h0, c0), (h1, c1) in zip(ramp, ramp[1:]):
        if h <= h1:
            t = clamp((h - h0) / (h1 - h0), 0, 1)
            c = lerp3(c0, c1, t * t * (3 - 2 * t))
            break
    glow = exp(-((a + 1) ** 2 / 70 + (h - 4) ** 2 / 40))
    c = add(c, mul((1.5, .75, .16), glow))
    # Long banks of cloud, thicker higher up. Their undersides catch the sun.
    def bank(h_): return fbm(a * .16 + 3.1, h_ * .52 + 7.7, 2.0, 5, 9) + .22 * sin(h_ * .75 + a * .05)
    d = bank(h)
    body = smoothstep(-.03, .27, d) * smoothstep(2.5, 7, h) * .9
    lit = clamp(.5 + 2.2 * (d - bank(h - .9)), 0, 1)
    return lerp3(c, lerp3((1.35, .74, .72), (4.9, 2.35, .95), lit), body)


def lerp3(a, b, t): return tuple(x + (y - x) * t for x, y in zip(a, b))


def srgb(v): return 12.92 * v if v <= .0031308 else 1.055 * v ** (1 / 2.4) - .055


def open_air(d, turn):
    """The light of the wide sky around the painted part, which is also what lights the street. `turn` puts its bright side near the sun."""
    c, s_ = cos(turn), sin(turn)
    x, y, z = d[0] * c - d[2] * s_, d[1], d[0] * s_ + d[2] * c
    toward_sun = max(0, .54 * x + .22 * y - .81 * z) / sqrt(.54 ** 2 + .22 ** 2 + .81 ** 2)
    if y < 0: return lerp3((.92, .8, .72), (.18, .24, .3), smoothstep(0, .5, -y))
    a = atan2(z, x)
    c = lerp3(lerp3((1.38, 1.04, .78), (.24, .54, .94), smoothstep(0, .22, y)), (.06, .2, .56), smoothstep(.2, .8, y))
    c = lerp3(c, (1.45, 1.24, 1.02), (.5 + .5 * sin(a * 6 + y * 18 + sin(a * 11) * .9)) * (1 - smoothstep(.02, .16, y)) * .65)
    return add(c, mul((1.85, 1.22, .62), toward_sun ** 10 * 1.15))


def panorama(d, turn):
    """All that lies far away, in a direction: the painted evening, the wide sky and a line of blue hills."""
    a, h = degrees(atan2(d[0], -d[2])), degrees(atan2(d[1], hypot(d[0], d[2])))
    a0, a1, h0, h1 = SKY
    ridge = 2.9 + .8 * noise(a * .11 + 4.2, 2.5) * smoothstep(3, 12, abs(a - 2)) + .05 * noise(a * .5, 7.1)
    sky = smoothstep(ridge - .16, ridge + .16, h)          # A soft edge, so that no pixel steps show.
    hill = lerp3((.084, .118, .152), (.07, .085, .06), smoothstep(0, 9, ridge - h))
    if sky <= 0: return hill
    inside = (1 - smoothstep(0, 40, a0 - a)) * (1 - smoothstep(14, 60, a - a1)) * (1 - smoothstep(0, 30, h - h1))
    c = (.0, .0, .0) if inside >= 1 else open_air(d, turn)
    if inside > 0: c = lerp3(c, evening_sky(a, h), inside)
    return lerp3(hill, c, sky)


def _sky_row(job):
    y, width, turn = job
    v, row = pi * (y + .5) / (width / 2), []
    for x in range(width):
        p = (x + .5) / width * tau - pi
        r = panorama((sin(v) * cos(p), cos(v), sin(v) * sin(p)), turn)
        e = ceil(log2(max(r) + 1e-9) + 1e-9)
        row.append((*(min(255, int(c * 2.0 ** (8 - e))) for c in r), e + 128))
    return row


def sky_file(path, turn, width=2048):
    """The panorama in the Radiance format, packed in runs. Outside the painted part a value may stay as it was for one step."""
    from multiprocessing import get_context
    height = width // 2
    with get_context("fork").Pool(2) as pool: rows = pool.map(_sky_row, [(y, width, turn) for y in range(height)], 16)
    out = bytearray(f"#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y {height} +X {width}\n".encode())
    for y, row in enumerate(rows):
        h = 90 - 180 * (y + .5) / height
        loose = [not (SKY[2] < h < SKY[3] and SKY[0] < (360 * (x + .5) / width - 90 + 180) % 360 - 180 < SKY[1]) for x in range(width)]
        out += bytes((2, 2, width >> 8, width & 255))
        for channel in range(4):
            values = [c[channel] for c in row]
            if channel < 3:
                for x in range(1, width):
                    if loose[x] and row[x][3] == row[x - 1][3] and abs(values[x] - values[x - 1]) <= 1: values[x] = values[x - 1]
            values, i = bytes(values), 0
            while i < width:
                run = 1
                while i + run < width and run < 127 and values[i + run] == values[i]: run += 1
                if run > 3:
                    out += bytes((128 + run, values[i]))
                    i += run
                    continue
                start = i
                while i < width and i - start < 128 and not (i + 3 < width and values[i] == values[i + 1] == values[i + 2] == values[i + 3]): i += 1
                out += bytes((i - start,)) + values[start:i]
    path.write_bytes(out)
    return path


def open_with_sky(s, turn):
    """Begin with a project whose sky is our own panorama. The app imports such a sky from a file, and a tool cannot,
    so the panorama goes into a saved empty project, which is then opened."""
    folder = s._temp / "sky"
    folder.mkdir(exist_ok=True)
    package = folder / "sky.macpoly"
    shutil.rmtree(package, ignore_errors=True)
    calls = [("initialize", {"protocolVersion": "2025-03-26", "clientInfo": {"name": "MacPolyExamples", "version": "3.0"}})]
    calls += [("tools/call", {"name": n, "arguments": a}) for n, a in (("scene_new", {"template": "empty", "name": s.name}), ("scene_save", {"path": str(package)}))]
    lines = "\n".join(json.dumps({"jsonrpc": "2.0", "id": i, "method": m, "params": p}) for i, (m, p) in enumerate(calls, 1)) + "\n"
    done = subprocess.run([BINARY, "mcp"], input=lines, text=True, capture_output=True, timeout=600)
    if not package.exists(): raise RuntimeError("The empty project could not be saved: " + done.stdout[-600:])
    picture = sky_file(folder / "sky.hdr", turn).read_bytes()
    digest = hashlib.sha256(picture).hexdigest()
    (package / "images").mkdir(exist_ok=True)
    (package / f"images/{digest}.hdr").write_bytes(picture)
    scene = json.loads((package / "scene.json").read_text())
    key = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/sky"))
    scene["resources"].setdefault("imageResources", []).append({"displayName": "Evening Sky.hdr", "extension": "hdr", "id": key, "sha256": digest})
    scene["environment"].update(hdriImageID=key, hdriVisibleInBackground=True, hdriBackgroundBlur=0)
    data = json.dumps(scene, separators=(",", ":"), sort_keys=True).encode()
    (package / "scene.json").write_bytes(data)
    manifest = json.loads((package / "manifest.json").read_text())
    for entry in manifest["inventory"]:
        if entry["path"] == "scene.json": entry.update(bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
    manifest["inventory"].append({"bytes": len(picture), "path": f"images/{digest}.hdr", "sha256": digest})
    manifest["inventory"].sort(key=lambda e: e["path"])
    (package / "manifest.json").write_text(json.dumps(manifest, separators=(",", ":"), sort_keys=True))
    s.tool("scene_open", path=str(package))
