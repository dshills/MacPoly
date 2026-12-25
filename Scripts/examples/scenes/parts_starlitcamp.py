"""Shapes and painted pictures for StarlitCamp: the Milky Way, the ridge, the tent and everything around the fire.

The lake is a sheet you can see through, and the world below it is a mirror image of the world above.
So the reflection is the same in the live view and in a realistic picture.
"""
import hashlib, inspect, json, multiprocessing, os, struct, subprocess, sys, tempfile, uuid, zlib
from pathlib import Path
from kit import *
from kit import _hash
from core import b64
from scenes.parts_mountain import eroded, sampler, spruce, normals


# Painting is slow, so it stays in the background: two workers that let everything else go first.
def crew(): return multiprocessing.get_context("fork").Pool(2, os.nice, (15,))


# ---- Images --------------------------------------------------------------
def srgb(x): return 12.92 * x if x <= .0031308 else 1.055 * x ** (1 / 2.4) - .055


def png(path, width, height, rows):
    """rows are bytes, three for each pixel, from top to bottom."""
    raw = b"".join(b"\0" + bytes(r) for r in rows)
    def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    Path(path).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
                           + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b""))


def picture(path, width, height, pixel, quality=88):
    """pixel(x, y) gives linear light from 0 to 1."""
    jpeg(path, width, height, [[int(srgb(clamp(c)) * 255 + .5) for x in range(width) for c in pixel(x, y)] for y in range(height)], quality)


def jpeg(path, width, height, rows, quality=86):
    flat = Path(str(path) + ".png")
    png(flat, width, height, rows)
    subprocess.run(["/usr/bin/sips", "-s", "format", "jpeg", "-s", "formatOptions", str(quality), str(flat), "--out", str(path)], check=True, capture_output=True)
    flat.unlink()


def painted(path, width, height, line, quality=86, top=1.0):
    """line(y) gives a row of linear values. Rows are painted side by side on several cores."""
    rng = random.Random(1)
    with crew() as pool:
        rows = [[min(255, int(srgb(clamp(v / top)) * 255 + rng.random())) for v in row] for row in pool.imap(line, range(height), 4)]
    jpeg(path, width, height, rows, quality)


# ---- The sky -------------------------------------------------------------
# Angles: azimuth 0 looks along -Z and grows to the right. Pixels are finer in front of the camera and near the horizon.
SKY_W, SKY_H, SKY_TOP = 4096, 1280, .62
KNOTS_U, KNOTS_V = 64, 16
def _knots(n, f): return [f(i / n) for i in range(n + 1)]
AZ = _knots(KNOTS_U, lambda u: pi * (.45 * (2 * u - 1) + .55 * (2 * u - 1) ** 3))
ALT = _knots(KNOTS_V, lambda v: pi / 2 * (.7 * v + .3 * v * v))
def between(table, q):
    n = len(table) - 1
    i = min(n - 1, max(0, int(q * n)))
    return lerp(table[i], table[i + 1], q * n - i)
def azimuth(u): return between(AZ, u)
def altitude(v): return between(ALT, v)              # v is 0 at the horizon and 1 overhead
def toward(az, alt): return (sin(az) * cos(alt), sin(alt), -cos(az) * cos(alt))


def solve(f, y):
    lo, hi = 0.0, 1.0
    for _ in range(40):
        m = (lo + hi) / 2
        if f(m) < y: lo = m
        else: hi = m
    return (lo + hi) / 2


RAD = pi / 180
CORE = toward(-19 * RAD, 7 * RAD)
POLE = unit(cross(CORE, toward(9 * RAD, 52 * RAD)))
ALONG = cross(POLE, CORE)
CLOUDS = [(-6, 2.0, .55, (1, .20, .30)), (4, -2.6, .42, (1, .24, .34)), (13, 2.8, .6, (1, .18, .30)), (21, -1.6, .45, (.9, .22, .4)),
          (29, 3.4, .7, (1, .2, .32)), (9, 5.8, .3, (.35, .6, 1))]


def galaxy(d):
    """Latitude and longitude in degrees from the middle of the Milky Way."""
    return asin_(dot(d, POLE)) / RAD, atan2(dot(d, ALONG), dot(d, CORE)) / RAD


def asin_(x): return pi / 2 - acos(clamp(x, -1, 1))


def band(b, l):
    wide = 6.0 + 5.5 * exp(-(l / 24) ** 2)
    return exp(-(b / wide) ** 2), exp(-(l / 30) ** 2)


def sky(d):
    """Light from one direction, linear."""
    x, y, z = d
    b, l = galaxy(d)
    up = max(y, 0)
    low = exp(-up / .16)
    base = mix((.0032, .0072, .024), (.013, .044, .066), low)
    base = add(base, mul((.005, .013, .009), exp(-((up - .13) / .09) ** 2) * (.6 + .6 * noise(x * 4, y * 14, z * 4, 77))))   # airglow
    halo = exp(-(b / 21) ** 2)
    if halo < .012: return base
    wx, wy = fbm(x * 4, y * 4, z * 4, 3, 11), fbm(x * 4 + 9, y * 4, z * 4 - 5, 3, 23)
    p = (x + .10 * wx, y + .10 * wy, z + .08 * (wx - wy))
    bb = b + 3.4 * wx
    body, heart = band(bb, l)
    puff = .5 + .9 * fbm(p[0] * 10, p[1] * 10, p[2] * 10, 6, 31, .56)
    light = body * (.26 + 1.05 * clamp(puff, 0, 1.4) ** 1.6) * (.42 + 1.0 * heart) + .040 * halo
    # The dark rift with threads of dust that leave it at an angle.
    rift = 1.0 + 2.0 * sin(l * .085 + .6) + 1.5 * wy
    field = fbm(p[0] * 8.5, p[1] * 8.5, p[2] * 8.5, 7, 41, .58)
    thread = ridged(p[0] * 7 + .4 * wy, p[1] * 7, p[2] * 7, 5, 59, .55)
    fine = fbm(p[0] * 31, p[1] * 31, p[2] * 31, 4, 67, .6)
    dust = .92 * exp(-((bb - rift) / 2.9) ** 2) + 1.75 * field + 1.0 * (thread - .50) + .45 * fine - .16
    dust = smoothstep(-.05, 1.35, dust) * exp(-(b / 13) ** 2) * (1.05 + .5 * fine)
    warm = heart * exp(-(b / 10.5) ** 2)
    tint = mix((.36, .57, 1.0), (1.0, .62, .31), clamp(warm * 1.2))
    tint = mix(tint, (1.0, .80, .58), .28 * body)
    out = tuple(.36 * light * t * exp(-q * dust) for t, q in zip(tint, (2.5, 3.0, 3.5)))
    out = add(out, mul((.020, .010, .008), dust * body * (.25 + heart)))
    for cl, cb, size, color in CLOUDS:
        r = ((l - cl) ** 2 + (b - cb) ** 2) / (size * size)
        if r < 14: out = add(out, mul(mix(color, (.8, .5, .5), .35), .075 * exp(-r * .6) * clamp(.75 + 1.1 * field, .1, 1.6)))
    fade = smoothstep(-.01, .16, up)                      # air dims what stands low
    return add(base, mul(out, .40 + .60 * fade))


def _sky_row(y):
    alt = altitude(1 - (y + .5) / SKY_H)
    row = []
    for x in range(SKY_W): row += sky(toward(azimuth((x + .5) / SKY_W), alt))
    return array_("f", row).tobytes()


def array_(code, values):
    from array import array
    return array(code, values)


STAR_TINTS = ((.62, .76, 1.0), (.86, .92, 1.0), (1.0, .93, .80), (1.0, .74, .46))


def star_place(rng, share):
    """A random direction above the horizon. `share` of the stars crowd into the Milky Way."""
    while True:
        d = unit((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1)))
        if d[1] < .004: continue
        b, l = galaxy(d)
        body, heart = band(b, l)
        if rng.random() < (1 - share) + share * body * (.45 + .55 * heart): return d, body


def paint_sky(path):
    with crew() as pool:
        rows = [array_("f", []) for _ in range(SKY_H)]
        for y, data in enumerate(pool.imap(_sky_row, range(SKY_H), 8)): rows[y].frombytes(data)
    rng = random.Random(3)
    for i in range(30000):
        d, body = star_place(rng, .93)
        alt, az = asin_(d[1]), atan2(d[0], -d[2])
        cx, cy = solve(azimuth, az) * SKY_W - .5, (1 - solve(altitude, alt)) * SKY_H - .5
        power = min(.55, .035 / max(.02, rng.random()) ** .62) * (.35 + .65 * smoothstep(0, .2, d[1]))
        color, wide = rng.choice(STAR_TINTS), .72 / max(.2, cos(alt))
        for y in range(max(0, int(cy - 2)), min(SKY_H, int(cy + 3))):
            for x in range(int(cx - 3 * wide), int(cx + 3 * wide) + 2):
                q = power * exp(-.5 * (((x - cx) / wide) ** 2 + ((y - cy) / .72) ** 2))
                k = (x % SKY_W) * 3
                for c in range(3): rows[y][k + c] += q * color[c]
    table = [srgb(i / 8191) * 255 for i in range(8192)]
    def line(row): return [int(table[min(8191, int(max(0, v) / SKY_TOP * 8191))] + rng.random()) if v < SKY_TOP else 255 for v in row]
    jpeg(path, SKY_W, SKY_H, (line(r) for r in rows), 80)


def dome(radius):
    m = Mesh()
    m.grid([[mul(toward(a, h), radius) for a in AZ] for h in ALT])
    return m


def dome_uv(p, n, c, slot):
    r = length(p)
    alt = asin_(abs(p[1]) / r)
    az = atan2(p[0], -p[2]) if hypot(p[0], p[2]) > r * 1e-5 else atan2(c[0], -c[2])
    middle = atan2(c[0], -c[2])
    if az - middle > pi: az -= tau
    if az - middle < -pi: az += tau
    return lerp(.5 / SKY_W, 1 - .5 / SKY_W, solve(azimuth, az)), 1 - .5 / SKY_H - solve(altitude, alt) * (1 - 1 / SKY_H)


def star_field(radius):
    """Places for stars around the sky. The first number of a place in the picture says how crowded it is there."""
    m = Mesh()
    m.grid([[mul(toward(tau * i / 60, pi / 2 * (.01 + .99 * j / 14)), radius) for i in range(61)] for j in range(15)])
    return m


def star_uv(p, n, c, slot):
    if slot != 8: return .5, .5
    body, heart = band(*galaxy(unit(c)))
    return .16 + body * (.55 + .5 * heart), 0


def star_disc(degrees, radius, sides, soft=False):
    """A flat disc across Y. A soft one has a ring and a point inside, which carry its light."""
    r, m = radius * RAD * degrees, Mesh()
    rings = [[m.point((r * q * cos(tau * k / sides), 0, -r * q * sin(tau * k / sides))) for k in range(sides)] for q in ((1, .5, .2) if soft else (1,))]
    if soft:
        c = m.point((0, 0, 0))
        for out, inn in zip(rings, rings[1:]):
            for k in range(sides): m.face((out[k], out[(k + 1) % sides], inn[(k + 1) % sides], inn[k]), 0, True)
        for k in range(sides): m.face((c, rings[-1][k], rings[-1][(k + 1) % sides]), 0, True)
    else: m.face(rings[0], 0)
    return m


def star_light(p, n):
    """How strong a point of a star shines, by its distance from the middle."""
    r = length(p) / (412 * RAD * STAR_SOFT)
    if r > 1.5 or r < .15 and r > .01: return 1, 1, 1, 1
    return 1, 1, 1, .95 if r < .1 else .34 if r < .3 else .07 if r < .7 else 0


STAR_SOFT = .42


# ---- Meshes with colors and picture places ---------------------------------
def unpinch(m):
    """Give every fan of faces its own point where two of them only touch in one."""
    at = {}
    for i, f in enumerate(m.faces):
        for k, c in enumerate(f): at.setdefault(c, []).append((i, f[k - 1], f[(k + 1) % len(f)]))
    change = {}
    for c, around_ in at.items():
        if len(around_) < 2: continue
        root = list(range(len(around_)))
        def find(i):
            while root[i] != i: i = root[i]
            return i
        seen = {}
        for i, (_, a, b) in enumerate(around_):
            for e in (a, b):
                if e in seen: root[find(i)] = find(seen[e])
                else: seen[e] = i
        fans = sorted({find(i) for i in range(len(around_))})
        for fan in fans[1:]:
            new = m.point(m.points[c])
            for i, (face, _, _) in enumerate(around_):
                if find(i) == fan: change[face, c] = new
    if change: m.faces = [tuple(change.get((i, c), c) for c in f) for i, f in enumerate(m.faces)]
    return m


def put(s, name, m, materials, at=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1), color=None, uv=None):
    """Like Scene.mesh. color(point, normal) gives linear red, green, blue and opacity for each point,
    and uv(point, face normal, face middle, slot) a place in a picture."""
    if isinstance(materials, str): materials = [materials]
    unpinch(m.clean(5e-5))
    ident = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}"))
    if uv:
        places = []
        for f, k in zip(m.faces, m.slots):
            n, c = m.normal(f), mul([sum(m.points[i][a] for i in f) for a in range(3)], 1 / len(f))
            for i in f: places += uv(m.points[i], n, c, k)
    else: places = m.corner_uvs()
    add_ = {"op": "mesh.add", "id": ident, "meshID": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}/mesh")), "name": name,
            "positions": b64("d", (round(v, 5) for p in m.points for v in p)), "counts": b64("I", map(len, m.faces)),
            "indices": b64("I", (i for f in m.faces for i in f)), "uvs": b64("f", places), "materials": b64("I", m.slots)}
    if color:
        tones = [(*color(p, n), 1.0)[:4] for p, n in zip(m.points, normals(m))]
        add_["colors"] = b64("f", (x for f in m.faces for i in f for x in tones[i]))
    commands = [add_]
    if len(m.faces) > 900: print(f"  {name}: {len(m.faces):,} faces")
    smooth = [i for i, q in enumerate(m.smooth) if q]
    if smooth: commands.append({"op": "mesh.edit", "id": ident, "operation": "shadeSmooth", **({"target": "all"} if len(smooth) == len(m.faces) else {"faces": smooth})})
    s.tool("automation_run", request=json.dumps({"version": 1, "label": name, "commands": commands}, separators=(",", ":")))
    for slot, material in enumerate(materials): s.tool("material_assign", object=name, material=material, slot=slot)
    s.place(name, at, rot, scale)
    return name


def value(v):
    if isinstance(v, bool): return {"bool": {"_0": v}}
    if isinstance(v, int): return {"int": {"_0": v}}
    if isinstance(v, float): return {"float": {"_0": v}}
    return {"vec3": {"_0": list(map(float, v))}}


def program(nodes, **outputs):
    """nodes: name -> (operation, {input: name}, constant)."""
    items = []
    for name, spec in nodes.items():
        op, inputs, constant = spec + ({}, None)[len(spec) - 1:]
        item = {"id": name, "op": op, "inputs": inputs or {}, "muted": False}
        if constant is not None: item["value"] = value(constant)
        items.append(item)
    return json.dumps({"version": 1, "sockets": [], "groups": [], "nodes": items, "outputs": outputs})


def slots_between(a, b):
    return program({"slot": ("materialIndex",), "a": ("constant", {}, a - 1), "b": ("constant", {}, b + 1), "low": ("greaterThan", {"a": "slot", "b": "a"}),
                    "high": ("lessThan", {"a": "slot", "b": "b"}), "in": ("and", {"a": "low", "b": "high"})}, selection="in")


def wire(s, name, steps, fields):
    s.tool("geo_nodes_edit_graph", object=name, steps=steps)
    for node, text in fields: s.tool("geo_nodes_edit_fields", object=name, node=node, programJSON=text)


def scatter(s, name, kinds, carrier, rough=5.0, keep=None):
    """Grow copies on a mesh made by put(). kinds: (first slot, last slot, how many, smallest, largest, follow the surface).
    The faces in slot `carrier` carry the copies and are not shown. uv x says how thick they stand.
    Most copies are small: `rough` is how rare the large ones are. `keep` is the last slot of what stays as it is."""
    link = lambda a, x, b, y: {"do": "connect", "from": a, "fromSocket": x, "to": b, "toSocket": y}
    steps, fields, last = [{"do": "add", "kind": "separateGeometry", "name": "Ground", "settings": {"domain": "face"}}, link("Group Input", "Geometry", "Ground", "Geometry")], [("Ground", slots_between(carrier, carrier))], None
    for k, (a, b, count, small, large, follow) in enumerate(kinds, 1):
        shape, spots, copies = f"Shape {k}", f"Places {k}", f"Copies {k}"
        steps += [{"do": "add", "kind": "separateGeometry", "name": shape, "settings": {"domain": "face"}}, link("Ground", "Rest", shape, "Geometry"),
                  {"do": "add", "kind": "distributePointsOnFaces", "name": spots, "settings": {"count": count, "seed": 7 * k + 3, "minScale": 1.0, "maxScale": 1.0}}, link("Ground", "Selected", spots, "Geometry"),
                  {"do": "add", "kind": "instanceOnPoints", "name": copies, "settings": {"alignNormal": follow}}, link(spots, "Points", copies, "Points"), link(shape, "Selected", copies, "Instance")]
        fields += [(shape, slots_between(a, b)), (spots, program({"uv": ("uv",), "thick": ("x", {"vector": "uv"})}, density="thick")),
                   (copies, program({"seed": ("constant", {}, 30 + k), "luck": ("random", {"seed": "seed"}), "power": ("constant", {}, float(rough)), "rare": ("power", {"a": "luck", "b": "power"}),
                                     "span": ("constant", {}, float(large - small)), "small": ("constant", {}, float(small)), "more": ("multiply", {"a": "rare", "b": "span"}), "size": ("add", {"a": "more", "b": "small"})}, scale="size"))]
        if last is None: last = copies
        else:
            steps += [{"do": "add", "kind": "joinGeometry", "name": f"All {k}"}, link(last, "Geometry", f"All {k}", "GeometryA"), link(copies, "Geometry", f"All {k}", "GeometryB")]
            last = f"All {k}"
    if keep is not None:
        steps += [{"do": "add", "kind": "separateGeometry", "name": "Kept", "settings": {"domain": "face"}}, link("Ground", "Rest", "Kept", "Geometry"),
                  {"do": "add", "kind": "joinGeometry", "name": "Everything"}, link("Kept", "Selected", "Everything", "GeometryA"), link(last, "Geometry", "Everything", "GeometryB")]
        fields.append(("Kept", slots_between(0, keep)))
        last = "Everything"
    if any(a != b for a, b, *_ in kinds):                  # a USD file takes copies with one material only
        steps += [{"do": "add", "kind": "realizeInstances", "name": "Plain Mesh"}, link(last, "Geometry", "Plain Mesh", "Geometry")]
        last = "Plain Mesh"
    wire(s, name, steps + [link(last, "Geometry", "Group Output", "Geometry")], fields)


def flipped(m):
    m.faces = [f[::-1] for f in m.faces]
    return m


def clip_low(m, y0=0.0):
    """Cut away what is below y0, exactly along the waterline."""
    faces, slots, smooth, cuts = m.faces, m.slots, m.smooth, {}
    m.faces, m.slots, m.smooth = [], [], []
    def cut(a, b):
        key = (min(a, b), max(a, b))
        if key not in cuts:
            p, q = m.points[key[0]], m.points[key[1]]
            r = mix(p, q, (y0 - p[1]) / (q[1] - p[1]))
            cuts[key] = m.point((r[0], y0, r[2]))
        return cuts[key]
    for f, k, s in zip(faces, slots, smooth):
        part = []
        for a, b in zip(f, f[1:] + f[:1]):
            ia, ib = m.points[a][1] > y0, m.points[b][1] > y0
            if ia: part.append(a)
            if ia != ib: part.append(cut(a, b))
        if len(part) > 2: m.face(part, k, s)
    return m


# ---- Land ----------------------------------------------------------------
def camp_shore(x, z):
    q = abs((x - 6.6) / 9.9) ** 2.6 + abs((z + 9.4) / 4.9) ** 2.6
    return (1 - q ** .55) * 4.2


def near_shore(x, z): return z + 1.55 + 2.2 * smoothstep(1.5, 4.6, x) + .5 * smoothstep(-1.0, -3.2, x)


def shore(x, z):
    """Meters inland, about. Below 0 is water."""
    a, b = camp_shore(x, z), near_shore(x, z)
    c = x - 8.6 + .12 * (z + 6)
    return max(a, b, c) + .55 * fbm(x * .55, z * .55, 0, 3, 5) + .16 * fbm(x * 2.3, z * 2.3, 0, 2, 9)


def path_at(x, z):
    """0 to 1 on the footpath: from the canoe past the fire and the tent into the trees."""
    line = [(-1.5, -6.7), (-.3, -7.25), (1.3, -7.35), (2.0, -8.7), (4.2, -10.2), (7.5, -10.4), (12, -8)]
    best = 9.0
    for (ax, az), (bx, bz) in zip(line, line[1:]):
        t = clamp(((x - ax) * (bx - ax) + (z - az) * (bz - az)) / ((bx - ax) ** 2 + (bz - az) ** 2))
        best = min(best, hypot(x - lerp(ax, bx, t), z - lerp(az, bz, t)))
    return smoothstep(.42, .14, best + .10 * noise(x * 2.5, z * 2.5, 0, 14))


def ground(x, z):
    d = shore(x, z)
    if d < 0: return max(-.4, d * .35)
    y = .30 * smoothstep(-.15, 2.0, d) + .03 * smoothstep(0, .12, d)
    y += .10 * smoothstep(.6, 3, d) * fbm(x * .5, z * .5, 0, 3, 2) + .018 * fbm(x * 3, z * 3, 0, 3, 6) * smoothstep(0, .5, d)
    y -= .035 * path_at(x, z)
    far = max(0, z - 4, x - 13)
    return y + (.05 * far + .8 * max(0, fbm(x * .07, z * .07, 0, 3, 12)) * smoothstep(3, 14, far))


def land():
    """The ground, fine around the camp and coarse far behind."""
    def spread(t, middle, near, far): s = 2 * t - 1; return middle + near * s + far * s ** 5
    nx, nz = 64, 58
    m = Mesh()
    xs, zs = [spread(i / nx, 1.6, 9.5, 56) for i in range(nx + 1)], [spread(j / nz, -6.4, 7.5, 50) for j in range(nz + 1)]
    m.grid([[(x, ground(x, z), z) for x in xs] for z in zs if z > -16], flip=True)
    return clip_low(m)


# The painted ground covers the camp. Beyond it the color at its edge goes on.
X0, X1, Z0, Z1, EARTH = -5.2, 9.2, -13.8, .6, 1400
def earth_uv(p, n, c, slot): return clamp((p[0] - X0) / (X1 - X0), .001, .999), clamp((p[2] - Z0) / (Z1 - Z0), .001, .999)
def earth_at(x, y): return lerp(X0, X1, (x + .5) / EARTH), lerp(Z0, Z1, (y + .5) / EARTH)


DARK = [(.92, -6.0, .62, .50), (3.3, -8.0, 1.75, .38), (2.42, -6.05, .55, .40), (1.9, -5.85, .45, .3), (-1.55, -6.45, .85, .35), (4.45, -6.55, .55, .45)]
def earth_color(x, z):
    d = shore(x, z)
    c = mix((.085, .060, .037), (.044, .058, .024), smoothstep(-.15, .35, fbm(x * .9, z * .9, 0, 3, 33)))
    c = mix(c, (.118, .106, .094), smoothstep(1.35, .5, d + .3 * noise(x * 2, z * 2, 0, 3)))
    c = mix(c, (.20, .150, .102), path_at(x, z) * .85)
    c = mul(c, .80 + .30 * fbm(x * 6, z * 6, 0, 3, 8) + .42 * fbm(x * 26, z * 26, 0, 3, 4))
    speck = noise(x * 48, z * 48, 0, 61)                                # needles and grit
    c = mix(c, (.20, .13, .075), .5 * smoothstep(.45, .8, speck)) if speck > 0 else mix(c, (.018, .015, .012), .6 * smoothstep(.45, .8, -speck))
    c = mix(c, (.016, .020, .023), smoothstep(.75, .10, d) * .74)
    c = mix(c, (.022, .020, .019), smoothstep(1.05, .32, hypot(x - FIRE[0], z - FIRE[1])) * .85)
    for a, b, r, k in DARK: c = mul(c, 1 - k * smoothstep(r * 1.25, r * .5, hypot(x - a, z - b)))
    edge = min(x - X0, X1 - x, z - Z0, Z1 - z)
    return mix((.050, .046, .030), c, smoothstep(0, 1.6, edge))


def _earth_row(y):
    row = []
    for x in range(EARTH): row += earth_color(*earth_at(x, y))
    return row


def grit(x, z): return .5 * abs(fbm(x * 9, z * 9, 0, 3, 71)) + .32 * fbm(x * 30, z * 30, 0, 2, 73) + .20 * noise(x * 60, z * 60, 0, 75)


def _bump_row(y):
    row = []
    h = [grit(*earth_at(x, y)) for x in range(EARTH + 1)]
    low = [grit(*earth_at(x, y + 1)) for x in range(EARTH)]
    for x in range(EARTH):
        n = unit(((h[x] - h[x + 1]) * 1.5, (h[x] - low[x]) * 1.5, 1))
        row += [int((v * .5 + .5) * 255 + .5) for v in n]
    return row


def paint_earth(path): painted(path, EARTH, EARTH, _earth_row, 68)


def paint_bumps(path):
    with crew() as pool: rows = pool.map(_bump_row, range(EARTH), 8)
    jpeg(path, EARTH, EARTH, rows, 34)


FIRE = (.92, -6.0)


def shore_places(low, high, x0, x1, z0, z1, cell=.34, dry=0.0):
    """Ground between two distances from the water, as faces that carry copies, in slot 4. uv x is how thick they stand."""
    m = Mesh()
    nx, nz = round((x1 - x0) / cell), round((z1 - z0) / cell)
    for i in range(nx):
        for j in range(nz):
            x, z = x0 + (i + .5) * cell, z0 + (j + .5) * cell
            d = shore(x, z)
            if not low < d < high: continue
            c = [(x + a * cell / 2, z + b * cell / 2) for a, b in ((-1, 1), (1, 1), (1, -1), (-1, -1))]
            m.face([m.point((a, max(ground(a, b), .004), b)) for a, b in c], 4)
    return m


def thick_uv(p, n, c, slot):
    if slot != 4: return p[0], p[2]
    return smoothstep(-.10, .12, d := shore(c[0], c[2])) * smoothstep(1.7, .25, d) * (.55 + .6 * abs(noise(c[0] * 1.3, c[2] * 1.3, 0, 19))) + .02, 0


def meadow_uv(p, n, c, slot):
    if slot != 4: return p[0], p[2]
    x, z = c[0], c[2]
    clear = 1 - path_at(x, z)
    for a, b, r in ((FIRE[0], FIRE[1], 1.5), (3.3, -8.0, 1.8), (2.4, -6.0, .9), (1.6, -6.0, .8), (4.45, -6.55, .6), (-1.5, -6.4, 1.0)): clear *= smoothstep(r * .85, r * 1.2, hypot(x - a, z - b))
    return max(.0, clear * smoothstep(-.25, .4, noise(x * .8, z * .8, 0, 27))) + .001, 0


def pebble(seed):
    r = random.Random(seed)
    o = r.uniform(0, 9)
    m = sphere(1, 9, 5).bend(lambda x, y, z: (x * (1 + .25 * noise(x + o, y, z, 3)), y * .52 + .10, z * .76 * (1 + .3 * noise(x, y + o, z, 5))))
    return m.set(slot=seed)


def boulder(seed, r=.4):
    m = rock(r, seed, 9, .5, .62)
    m.smooth = [True] * len(m.faces)
    return m


# ---- The far side: ridge, forest and mist --------------------------------
def light_picture(path):
    """Color of the far forest, from dark on the left to misty and moonlit on the right."""
    picture(path, 64, 16, lambda x, y: mul(mix((.0008, .0030, .0052), (.016, .050, .068), (x / 63) ** 1.5), 1 / FAR_TOP), 95)


MOON = unit((-.80, .42, .30))
FAR_TOP = .62
RIDGE_W, RIDGE_H, RIDGE_AZ, RIDGE_ALT = 4096, 620, 72 * RAD, 23 * RAD
SNOW = .36          # how flat the ground must be to hold snow
_ridge = {}


def ridge_height(x, z):
    """Height of the peaks behind the lake, for a viewer at the origin."""
    if not _ridge:
        W, D = 760, 230
        def lift(a, b):
            def h(x0, z0, rx, rz, k): return k * max(0, 1 - hypot((a - x0) / rx, (b - z0) / rz)) ** .85
            return max(h(78, 6, 130, 100, 1.0), h(-22, -30, 80, 80, .50), h(-150, 0, 105, 95, .66), h(190, 0, 120, 100, .74), h(-275, 20, 100, 90, .70), h(290, 25, 90, 90, .62), h(0, 10, 420, 80, .2))
        _ridge["y"], _ridge["size"] = sampler(eroded(W, D, 122, lift, 21, 128, 60, 2.6), W, D), (W, D)
    W, D = _ridge["size"]
    z += 300
    if abs(x) > W / 2 or abs(z) > D / 2: return 0.0
    h = _ridge["y"](x, z)
    k = smoothstep(2, 34, h)
    if k == 0: return h
    return h + k * (15 * (ridged(x / 31, z / 31, 0, 6, 4, .56) - .5) + 4.5 * (ridged(x / 8, z / 8, 0, 4, 14, .6) - .5) + 1.0 * fbm(x * .5, z * .5, 0, 3, 8, .6))


def crag(x, z):
    """Broken rock on the faces of the peaks. Only the painter sees it, so the skyline stays as it is."""
    bend = 2.2 * noise(x * .11, z * .11, 0, 27)
    return 3.4 * (ridged(x / 7.5 + .2 * bend, z / 7.5, 0, 5, 24, .62) - .5) + .9 * (ridged(x / 1.9, z / 1.9, 0, 3, 25, .6) - .5)


def _ridge_column(i):
    """One upright line of the picture, from the foot up, and the height of the skyline."""
    az = RIDGE_AZ * (2 * (i + .5) / RIDGE_W - 1)
    sx, sz = sin(az), -cos(az)
    line, top, t, last = [], 0.0, 175.0, (0.0, 175.0)
    step = RIDGE_ALT / RIDGE_H
    e = .7
    while t < 420:
        h = ridge_height(sx * t, sz * t)
        a = atan2(h, t)
        if a > top:
            while top < a and len(line) < RIDGE_H:
                q = clamp((top - last[0]) / max(1e-9, a - last[0]))
                r = lerp(last[1], t, q)
                x, z = sx * r, sz * r
                y = ridge_height(x, z)
                side = [ridge_height(x + a_, z + b_) for a_, b_ in ((-e, 0), (e, 0), (0, -e), (0, e))]
                rough = [crag(x + a_, z + b_) for a_, b_ in ((-e, 0), (e, 0), (0, -e), (0, e))]
                wide = unit((side[0] - side[1], 2 * e, side[2] - side[3]))
                n = unit((side[0] - side[1] + rough[0] - rough[1], 2 * e, side[2] - side[3] + rough[2] - rough[3]))
                dark = 0.0
                for j in range(1, 13):
                    g = 2.4 * j ** 1.36
                    dark = max(dark, (ridge_height(x + MOON[0] * g, z + MOON[2] * g) - y - MOON[1] * g - .3) / (.8 + g * .10))
                lit = max(0, .25 * dot(wide, MOON) + .75 * dot(n, MOON)) * (1 - clamp(dark))
                # Snow lies where the ground is flat enough to hold it and in the gullies, more of it high up. Steep faces are bare, with thin white ledges along the layers.
                patch, grain = fbm(x * .07, z * .07, 0, 4, 17), noise(x * 1.3, y * 1.3, z * 1.3, 18)
                layer = y * .16 + .055 * x + 2.6 * fbm(x * .045, y * .045, z * .045, 4, 19)
                ledge = smoothstep(.20, .02, abs(layer % 1 - .5)) * smoothstep(.02, .40, noise(x * .16, y * .16, z * .16, 20) + .9 * (n[1] - .30))
                hold = .55 * wide[1] + .45 * n[1] - .055 * sum(rough) / 4 + .20 * patch + .16 * (y / 122 - .35) + .05 * grain
                white = max(smoothstep(SNOW - .035, SNOW + .035, hold), .45 * ledge * smoothstep(SNOW - .22, SNOW - .04, hold))
                snow = add(mul((.265, .41, .62), lit ** .85), mul((.018, .038, .076), .55 + .6 * n[1]))
                tone = 1 + .45 * noise(0, layer * 5.3, 0, 21) + .30 * grain
                stone = mul(add(mul((.040, .062, .098), lit), mul((.0042, .0098, .0200), .5 + .7 * n[1])), tone)
                c = mix(stone, mul(snow, 1 + .07 * grain), white)
                c = mix(c, (.018, .050, .068), .72 * smoothstep(52, 4, y) + .10)          # cold air low down
                line.append(c)
                top += step
        last = (max(top, a) if a > last[0] else last[0], t)
        t += .85
    height = len(line)
    c = line[-1] if line else (.018, .050, .068)
    return height, array_("f", [v for p in line + [c] * (RIDGE_H - height) for v in p]).tobytes()


def paint_ridge(path):
    ridge_height(0, -300)
    with crew() as pool: done = pool.map(_ridge_column, range(RIDGE_W), 16)
    columns = []
    for _, data in done:
        a = array_("f", []); a.frombytes(data); columns.append(a)
    rng = random.Random(2)
    rows = [[min(255, int(srgb(clamp(columns[x][3 * (RIDGE_H - 1 - y) + k] / FAR_TOP)) * 255 + rng.random())) for x in range(RIDGE_W) for k in range(3)] for y in range(RIDGE_H)]
    jpeg(path, RIDGE_W, RIDGE_H, rows, 70)
    Path(str(path) + ".json").write_text(json.dumps([h for h, _ in done]))


def ridge(path, radius=330.0, cols=720):
    """A curtain cut along the skyline."""
    tops = json.loads(Path(str(path) + ".json").read_text())
    m = Mesh()
    low, high = [], []
    for i in range(cols + 1):
        u = i / cols
        az, at = RIDGE_AZ * (2 * u - 1), clamp(u * RIDGE_W, 0, RIDGE_W - 1)
        alt = max(1.0, tops[int(at)] - 1.2) / RIDGE_H * RIDGE_ALT
        low.append(m.point((sin(az) * radius, 0, -cos(az) * radius)))
        high.append(m.point((sin(az) * radius, tan_(alt) * radius, -cos(az) * radius)))
    for i in range(cols): m.face((low[i], low[i + 1], high[i + 1], high[i]), 0, True)
    def uv(p, n, c, slot):
        az, alt = atan2(p[0], -p[2]), atan2(p[1], radius)
        return (az / RIDGE_AZ + 1) / 2, 1 - alt / RIDGE_ALT
    return m, uv


def tan_(a): return sin(a) / cos(a)


def bank(a): return 112 + 20 * noise(a * 1.7, 0, 0, 5) + 8 * noise(a * 6, 1, 0, 6)


def far_forest():
    """Low banks around the lake and three firs that are copied onto them. Slots: 0 bank, 1 to 3 firs, 4 places."""
    m = Mesh()
    cols = 100
    at = lambda a, out, h: (sin(a) * (bank(a) + out), h, -cos(a) * (bank(a) + out))
    m.grid([[at(tau * i / cols, out, h * (1 + .7 * noise(tau * i / cols * 5, k, 0, 9))) for i in range(cols)] for k, (out, h) in enumerate(((0, 0), (4, 1.3), (30, 3.0), (60, 4.0)))], True, 0, True)
    places = Mesh()
    places.grid([[at(tau * i / 72, out, h) for i in range(72)] for out, h in ((1.0, .1), (9, .9), (34, 2.0))], True, 4, True)
    m.join(places)
    rng = random.Random(12)
    for k in range(3):
        tiers, sides, wide = 12, 5, (.19, .23, .165)[k]
        for t in range(tiers):
            q = t / tiers
            y, w = .05 + .95 * q, wide * (1 - q) ** .85 * rng.uniform(.75, 1.15) + .004
            turn = rng.random() * tau
            top = m.point((0, y + .10, 0))
            ring = [m.point((cos(turn + tau * j / (sides * 2)) * w * (1 if j % 2 else .42) * rng.uniform(.8, 1.2), y - .085 * (1.25 - q) * (1 if j % 2 else .3), sin(turn + tau * j / (sides * 2)) * w * (1 if j % 2 else .42))) for j in range(sides * 2)]
            for j in range(sides * 2): m.face((top, ring[(j + 1) % (sides * 2)], ring[j]), k + 1)
    return m


def far_rocks():
    """Rocks that stand in the shallows of the far shore. All in slot 5, for forest_uv."""
    rng, m = random.Random(8), Mesh()
    for _ in range(16):                                                  # rocks that stand in the shallows
        a, s = rng.uniform(-1.05, 1.05), rng.choice((.35, .45, .6, .8, 1.1))
        out = bank(a) + rng.uniform(-1.6, 1.0)
        x, z = sin(a) * out, -cos(a) * out
        ring = [m.point((x + s * 1.5 * cos(e) * rng.uniform(.7, 1.2), -.1, z + s * sin(e) * rng.uniform(.7, 1.2))) for e in (tau * j / 6 for j in range(6))]
        high = [m.point((x + s * .9 * cos(e) * rng.uniform(.6, 1.1), s * rng.uniform(.35, .85), z + s * .6 * sin(e))) for e in (tau * j / 6 for j in range(6))]
        top = m.point((x + s * rng.uniform(-.2, .2), s * rng.uniform(.8, 1.05), z))
        for j in range(6):
            i = (j + 1) % 6
            m.face((ring[i], ring[j], high[j]), 5); m.face((ring[i], high[j], high[i]), 5); m.face((high[i], high[j], top), 5)
    return m


def forest_uv(p, n, c, slot):
    if slot == 4: return (.3 + .7 * clamp(1 - 2.2 * (hypot(c[0], c[2]) - bank(atan2(c[0], -c[2]))) / 60)) * (1 if c[2] < -25 else .35) * (.35 + 1.3 * clamp(.5 + noise(atan2(c[0], -c[2]) * 4.5, 2, 0, 3))), 0
    lit = max(0, dot(n, MOON))
    if slot == 5: return clamp(.20 + .30 * lit, .02, .98), .5                 # rocks that stand in the mist
    if slot: return clamp(.10 + .30 * lit + .45 * smoothstep(.75, .0, p[1]), .02, .98), .5
    return .55, .5


def fir(seed, height=10.0, tiers=26, boughs=7, wide=.19, lift=.0, low=False):
    """A trunk and one ring of boughs, which fir_graph copies up the trunk. Slots: 0 trunk, 1 the full middle of a bough, 2 its cut-out edge, 3 branches.
    A bough is a solid branch that carries one large frond and a smaller one below it.
    With `low` there is a second ring for the lowest tiers, in slots 4 to 6: short, uneven boughs that hang, with small twigs at their sides. Returns the mesh, its picture places and its tones."""
    rng, m, spots, tones = random.Random(seed), Mesh(), {}, {}
    n, k = 13, 10
    rows = []
    for i in range(n + 1):
        q = i / n
        rad = height * .0165 * (1 - .93 * q) * (1 + .5 * exp(-q * 26))
        cx, cz = .06 * noise(q * 3.6, seed, 0, 2), .06 * noise(q * 3.6, seed, 5, 2)
        rows.append([(cx + rad * cos(tau * j / k), height * q - .1, cz + rad * sin(tau * j / k)) for j in range(k)])
    m.grid(rows, True, 0, True)
    if dot(m.normal(m.faces[0]), (rows[0][0][0], 0, rows[0][0][2])) < 0: flipped(m)
    reach = height * wide
    def frond(at, side, long, sag, kind, tone, cuts=(0, .10, .24, .42, .62, .82, 1), slot=1, slim=1.06, rough=.012):
        grid_, first = [], len(m.faces)
        for u in cuts:
            p, row = at(u), []
            edge, full = frond_edge(u), frond_full(u)
            for y in (-edge, -full, 0, full, edge):
                far_ = abs(y) / .56
                q = add(p, add(mul(side, y * long / FROND_L * slim), (0, -sag * long * .30 * far_ ** 1.35 + rng.uniform(-rough, rough) * long * (y != 0), 0)))
                spots[q] = u, (kind + .5 + y / FROND_W) / 2
                tones[q] = min(1.0, tone * (.50 + .60 * u + .12 * far_ if slot == 1 else .30 + .55 * u + .75 * far_))
                row.append(q)
            grid_.append(row)
        m.grid(grid_, slot=slot, smooth=True, flip=True)
        for i in range(first, len(m.faces)):
            if (i - first) % 4 in (0, 3): m.slots[i] = slot + 1
    for b in range(boughs):
        a = tau * (b + rng.uniform(-.26, .26)) / boughs
        long, tilt = reach * rng.uniform(.72, 1.12), rng.uniform(-.06, .16) + lift
        up0, sway = rng.uniform(-.16, .16), rng.uniform(-.12, .12)
        def path(a, long, up0, tilt, droop):
            out, side = (cos(a), 0, sin(a)), (-sin(a), 0, cos(a))
            return (lambda q: add(add((0, up0 + long * (tilt * q - droop * q * q + .24 * q ** 4), 0), mul(out, long * (.03 + .97 * q))), mul(side, long * sway * q * q))), side
        at, side = path(a, long, up0, tilt, .58)
        frond(at, side, long, rng.uniform(.45, 1.0), b % 2, rng.uniform(.70, 1.30))
        m.join(tube([add(at(q), (0, -.012, 0)) for q in (0, .25, .55)], [.021, .014, .006], 3, 3, caps=False))
        less = long * rng.uniform(.56, .72)
        at, side = path(a + rng.choice((-1, 1)) * rng.uniform(.28, .50), less, up0 - .10 * long, tilt - .10, .66)
        frond(at, side, less, rng.uniform(.7, 1.3), 1 - b % 2, rng.uniform(.50, .85), (0, .14, .30, .62, 1))
    for b, size in enumerate((1.12, .66, .92, .55, 1.0, .74, .86) if low else ()):
        a = tau * (b + rng.uniform(-.24, .24)) / 7
        long, up0, sway, tilt = reach * size * rng.uniform(.94, 1.06), rng.uniform(-.24, .24), rng.uniform(-.22, .22), rng.uniform(-.04, .16)
        out, side = (cos(a), 0, sin(a)), (-sin(a), 0, cos(a))
        def at(q): return add(add((0, up0 + long * (tilt * q - .92 * q * q + .40 * q ** 4), 0), mul(out, long * (.03 + .97 * q))), mul(side, long * sway * q * q))
        frond(at, side, long, rng.uniform(.8, 1.3), b % 2, rng.uniform(.75, 1.25), (0, .18, .42, .70, 1), 4, .66, .034)
        m.join(tube([add(at(q), (0, -.012, 0)) for q in (0, .45)], [.021, .008], 3, 6, caps=False))
        q, turn = rng.uniform(.16, .46), (1 if b % 2 else -1) * rng.uniform(.60, 1.0)
        go, less = add(mul(out, cos(turn)), mul(side, sin(turn))), long * rng.uniform(.50, .72) * (1.10 - .5 * q)
        root, across = add(at(q), (0, -.03 * long, 0)), (-go[2], 0, go[0])
        def twig(h): return add(add(root, mul(go, less * h)), (0, less * (-.10 * h - .66 * h * h + .22 * h ** 4), 0))
        frond(twig, across, less, rng.uniform(1.0, 1.7), 1 - b % 2, rng.uniform(.60, 1.25), (0, .22, .58, 1), 4, .86, .034)
    def uv(p, n_, c, slot):
        if slot in (1, 2, 4, 5): return spots.get(p, (.5, .25))
        if slot in (3, 6): return p[0] * 2, p[2] * 2
        u, mid = atan2(p[2], p[0]) / tau, atan2(c[2], c[0]) / tau
        return (u + (1 if mid - u > .5 else -1 if u - mid > .5 else 0)) * 2, p[1] / .75
    def color(p, n_):
        c = tones.get(p, 1.0)
        return c, c, c
    return m, uv, color


def fir_graph(s, name, height=10.0, tiers=24, bare=.07, crown=8, hanging=0.0):
    """Copy the ring of boughs up the trunk: `tiers` along all of it, and `crown` small ones between them near the top.
    `hanging` is the share of the tiers that take the second ring, from the ground up."""
    link = lambda a, x, b, y: {"do": "connect", "from": a, "fromSocket": x, "to": b, "toSocket": y}
    number = lambda v: ("constant", {}, v)
    steps = [{"do": "add", "kind": "separateGeometry", "name": "Bough Ring", "settings": {"domain": "face"}}, link("Group Input", "Geometry", "Bough Ring", "Geometry")]
    fields, last = [("Bough Ring", slots_between(1, 3))], ("Bough Ring", "Rest")
    if hanging:
        steps += [{"do": "add", "kind": "separateGeometry", "name": "Low Ring", "settings": {"domain": "face"}}, link("Bough Ring", "Rest", "Low Ring", "Geometry")]
        fields, last = fields + [("Low Ring", slots_between(4, 6))], ("Low Ring", "Rest")
    for k, (part, count, low, high) in enumerate((("", tiers, bare, .985), (" at the Top", crown, .735, .965))):
        line, spots, copies, turn, whole = (f"{n}{part}" for n in ("Trunk Line", "Tiers", "Boughs", "Turn", "Whole Fir"))
        steps += [{"do": "add", "kind": "curveLine", "name": line, "settings": {"start": [0, height * low, 0], "end": [0, height * high, 0]}},
                  {"do": "add", "kind": "curveToPoints", "name": spots, "settings": {"count": count}}, link(line, "Curve", spots, "Curve"),
                  {"do": "add", "kind": "instanceOnPoints", "name": copies, "settings": {"alignNormal": False}}, link(spots, "Points", copies, "Points"), link("Bough Ring", "Selected", copies, "Instance"),
                  {"do": "add", "kind": "rotateInstances", "name": turn, "settings": {"local": True}}, link(copies, "Geometry", turn, "Geometry"),
                  {"do": "add", "kind": "joinGeometry", "name": whole}, link(*last, whole, "GeometryA"), link(turn, "Geometry", whole, "GeometryB")]
        last = whole, "Geometry"
        # Boughs get shorter toward the top, each ring a little different.
        fields += [(copies, program({"t": ("curveParameter",), "all": number(1.0 if not k else (1 - low) / (1 - bare)), "drop": number(1.0 if not k else (high - low) / (1 - bare)), "down": ("multiply", {"a": "t", "b": "drop"}),
                                     "left": ("subtract", {"a": "all", "b": "down"}), "bend": number(.82), "size": ("power", {"a": "left", "b": "bend"}),
                                     "seed": number(5 + k), "luck": ("random", {"seed": "seed"}), "k": number(.30), "some": ("multiply", {"a": "luck", "b": "k"}), "base": number(.84), "vary": ("add", {"a": "some", "b": "base"}),
                                     "wild": ("multiply", {"a": "size", "b": "vary"}), "tip": number(.055), "sum": ("add", {"a": "wild", "b": "tip"}),
                                     **({"cut": number(hanging), "high": ("greaterThan", {"a": "t", "b": "cut"})} if hanging and not k else {})}, scale="sum", **({"selection": "high"} if hanging and not k else {}))),
                   (turn, program({"seed": number(9 + k), "luck": ("random", {"seed": "seed"}), "full": number(360.0), "turn": ("multiply", {"a": "luck", "b": "full"}), "zero": number(0.0),
                                   "way": ("combine", {"x": "zero", "y": "turn", "z": "zero"})}, rotation="way"))]
    if hanging:
        steps += [{"do": "add", "kind": "instanceOnPoints", "name": "Low Boughs", "settings": {"alignNormal": False}}, link("Tiers", "Points", "Low Boughs", "Points"), link("Low Ring", "Selected", "Low Boughs", "Instance"),
                  {"do": "add", "kind": "rotateInstances", "name": "Turn Low Boughs", "settings": {"local": True}}, link("Low Boughs", "Geometry", "Turn Low Boughs", "Geometry"),
                  {"do": "add", "kind": "joinGeometry", "name": "Fir with Low Boughs"}, link(*last, "Fir with Low Boughs", "GeometryA"), link("Turn Low Boughs", "Geometry", "Fir with Low Boughs", "GeometryB")]
        last = "Fir with Low Boughs", "Geometry"
        fields += [("Low Boughs", program({"t": ("curveParameter",), "cut": number(hanging), "high": ("greaterThan", {"a": "t", "b": "cut"}), "in": ("not", {"value": "high"}), "slope": number(-.27), "less": ("multiply", {"a": "t", "b": "slope"}), "most": number(.68), "size": ("add", {"a": "less", "b": "most"}),
                                           "seed": number(15), "luck": ("random", {"seed": "seed"}), "k": number(.26), "vary": ("multiply", {"a": "luck", "b": "k"}), "sum": ("add", {"a": "size", "b": "vary"})}, scale="sum", selection="in")),
                   ("Turn Low Boughs", program({"seed": number(19), "luck": ("random", {"seed": "seed"}), "full": number(360.0), "turn": ("multiply", {"a": "luck", "b": "full"}), "zero": number(0.0), "way": ("combine", {"x": "zero", "y": "turn", "z": "zero"})}, rotation="way"))]
    steps += [{"do": "add", "kind": "realizeInstances", "name": "Plain Fir"}, link(*last, "Plain Fir", "Geometry"), link("Plain Fir", "Geometry", "Group Output", "Geometry")]
    wire(s, name, steps, fields)


def mist(radius, height, strength, seed):
    m = Mesh()
    cols = 40
    m.grid([[(sin(a) * radius, height * q, -cos(a) * radius) for a in (tau * i / cols for i in range(cols))] for q in (0, .12, .3, .55, 1)], True, 0, True)
    def color(p, n):
        a, q = atan2(p[0], -p[2]), p[1] / height
        ragged = clamp(.55 + .9 * fbm(sin(a) * 5, cos(a) * 5, seed + q, 4, seed))
        return 1, 1, 1, strength * ragged * (1 - q) ** 1.6 * (1 if q else .85)
    return m, color


def lake():
    m = Mesh()
    rings, cols = 17, 34
    radii = [0] + [1.2 * 1.33 ** i for i in range(rings)]
    radii = [r for r in radii if r < 150] + [175]
    m.grid([[(sin(tau * i / cols) * r, 0, -cos(tau * i / cols) * r) for i in range(cols)] for r in radii], True, 0, True)
    if m.normal(m.faces[-1])[1] < 0: flipped(m)
    return m


def lake_color(p, n):
    r = hypot(p[0], p[2])
    a = lerp(.50, .17, smoothstep(2.2, 26, r))
    breeze = smoothstep(.12, .55, fbm(p[0] * .02, p[2] * .11, 0, 3, 44)) * smoothstep(14, 40, r)
    return 1, 1, 1, clamp(a + .20 * breeze)


# ---- Tent ------------------------------------------------------------------
TW, TH, TL = 1.22, 1.72, 2.55       # half width, height, length; the door looks along +Z


def tent():
    """An old canvas tent on crossed poles. Slots: 0 canvas sides, 1 canvas ends, 2 wood, 3 rope, 4 floor, 5 quilt, 6 pillow, 7 lantern glass, 8 lantern metal."""
    m = Mesh()
    nu, nv = 11, 24
    def side(s, t, v):
        z = TL * (.5 - v)
        x, y = TW * t, TH * (1 - t)
        inward = .112 * sin(pi * t) ** .9 * (.50 + .50 * sin(pi * v))
        nx, ny = TH / hypot(TW, TH), TW / hypot(TW, TH)
        x, y = x - nx * inward, y - ny * inward
        y -= .080 * sin(pi * v) * (1 - t)
        pull = abs(sin(4 * pi * v))                                    # the hem lifts between the pegs
        y += .05 * pull * t ** 6
        x -= .045 * pull * t ** 4
        fold = .012 * sin(v * 8 * pi * (1 + .15 * t) + 2.2 * sin(7 * t)) * t ** 2 + .006 * noise(v * 14, t * 5, s, 3)
        return (s * (x + fold * nx), max(.004, y + fold * ny), z)
    for s in (-1, 1):
        m.grid([[side(s, i / nu, j / nv) for i in range(nu + 1)] for j in range(nv + 1)], slot=0, flip=s > 0)
    def end(z, x0, x1, bulge):
        """A curtain between two places on the ground that hangs from the peak."""
        rows, n = [], 10
        for j in range(n + 1):
            t = j / n
            row = []
            for i in range(15):
                q = lerp(x0, x1, i / 14)
                folds = .022 * sin(q * 24 + 3 * t) * t ** .8 * bulge
                row.append((q * TW * t * .995, max(.006, TH * (1 - t) - .03 * (1 - t)), z + folds + .03 * bulge * sin(pi * t) * (1 - abs(q))))
            rows.append(row)
        m.grid(rows, slot=1)
    end(-TL / 2 + .01, 1, -1, -.6)
    end(TL / 2 - .012, -1, .08, 1)
    # The other half of the door is rolled aside and tied.
    path = [(lerp(.055, TW - .06, t) , TH * (1 - t) - .10 + .02 * sin(9 * t), TL / 2 + .035) for t in (.05 + .93 * i / 18 for i in range(19))]
    roll = tube(path, [.018 + .040 * sin(pi * min(1, .12 + .9 * i / 18)) ** .6 * (.86 + .14 * cos(i * 2.0)) for i in range(19)], 8)
    m.join(roll, slot=1)
    for i in (6, 12): m.join(torus(.062, .007, 10, 4), path[i], (0, 0, 50), slot=3)
    for z in (TL / 2 + .02, -TL / 2 - .02):
        for s in (-1, 1):
            a, b = (s * (TW + .05), -.05, z + s * .028), (-s * .20, TH * 1.17, z + s * .028)
            m.join(tube([mix(a, b, t) if 0 < t < 1 else (a, b)[int(t)] for t in (0, .25, .5, .75, 1)], [.031, .029, .028, .026, .023], 7, 2))
        m.join(tube([(.045 * cos(i * .8) * (1 + .1 * sin(i)), TH - .02 + .004 * i, z + .055 * sin(i * .8)) for i in range(24)], .008, 6, 3))
    m.join(tube([(0, TH + .01, TL / 2 + .28), (.0, TH - .035, 0), (0, TH + .01, -TL / 2 - .28)], .026, 7, 2))
    for s in (-1, 1):                                                 # pegs and guy lines
        for k in range(5):
            z = TL * (.5 - k / 4)
            x = s * (TW + .10)
            m.join(tube([(x + s * .05, -.06, z), (x - s * .02, .11, z)], [.012, .016], 7, 2))
            m.join(tube([(s * (TW - .01), .02, z), (x, .06, z)], .005, 5, 3))
        for e in (-1, 1):
            m.join(tube([(0, TH - .02, e * (TL / 2 + .02)), (s * .55, TH * .42, e * (TL / 2 + .62)), (s * .98, .05, e * (TL / 2 + 1.1))], .0055, 6, 3))
            m.join(tube([(s * 1.03, -.05, e * (TL / 2 + 1.16)), (s * .97, .12, e * (TL / 2 + 1.08))], [.012, .017], 7, 2))
    m.join(box(TW * 1.86, .012, TL * .98, .004, 1, 4), (0, .012, 0))
    # A made bed and a lantern that hangs from the ridge.
    bed = Mesh()
    bed.grid([[(lerp(-.36, .36, i / 8), .02 + .15 * (1 - abs(2 * i / 8 - 1) ** 5) * (1 - abs(2 * j / 12 - 1) ** 9) * (1 + .12 * noise(i * .5, j * .4, 0, 4)) , lerp(1.0, -1.0, j / 12)) for i in range(9)] for j in range(13)], slot=5)
    m.join(bed, (.48, .01, -.12))
    m.join(sphere(1, 12, 7, 6), (.48, .22, -1.0), (0, 0, 0), (.27, .085, .17))
    m.join(lathe([(.0, 0), (.055, 0), (.058, .03), (.045, .04)], 20), (0, 1.02, -.10), slot=8)
    m.join(lathe([(.042, .04), (.052, .08), (.050, .13), (.040, .16)], 20), (0, 1.02, -.10), slot=7)
    m.join(lathe([(.045, .16), (.05, .17), (.03, .21), (.012, .22), (0, .22)], 20), (0, 1.02, -.10), slot=8)
    m.join(tube([(0, 1.24, -.10), (0, TH - .07, -.10)], .004, 5, 8))
    return m


def tent_uv(p, n, c, slot):
    if slot == 0: return clamp(.5 - p[2] / TL) * .496 + .002, clamp(abs(p[0]) / TW) * .99 + .005
    if slot == 1: return .504 + .492 * clamp(p[0] / TW * .5 + .5), clamp(1 - p[1] / TH) * .99 + .005
    return p[0] * 4, p[2] * 4 + p[1] * 4


def canvas_picture(path, glow):
    """The canvas: its own color, or the lantern light that comes through it. Left half sides, right half ends."""
    W, H = 1024, 512
    def pixel(x, y):
        left, t = x < W / 2, (y + .5) / H
        q = (x + .5) / (W / 2) if left else (x + .5) / (W / 2) - 1
        weave = 1 + .05 * sin(x * 2.1) * sin(y * 2.1) + .10 * fbm(x * .02, y * .02, 0, 4, 4)
        fibre = 1 + .15 * noise(x * .9, y * .045, 0, 6) + .15 * noise(x * .045, y * .9, 0, 7)
        slack = noise(q * 7 + .8 * t, t * 2.2 + 2 * abs(q - .5), left, 11)               # soft creases that fall from the ridge
        fibre *= 1 + .10 * slack + .10 * smoothstep(.10, .0, abs(slack)) * smoothstep(.2, .6, t)
        seam = 0
        if left:
            for k in (.25, .5, .75): seam = max(seam, exp(-((q - k) / .0042) ** 2), .8 * exp(-((q - k - .022) / .003) ** 2))
            seam = max(seam, smoothstep(.022, .012, min(q, 1 - q)))
        seam = max(seam, smoothstep(.965, .985, t), .8 * exp(-((t - .955) / .004) ** 2))
        stitch = .5 + .5 * sin((y if left else x) * 1.9)
        if left:
            for k in (.25, .5, .75): seam = max(seam, .9 * stitch * exp(-((q - k - .011) / .0022) ** 2))
        if not glow:
            stain = smoothstep(.80, 1.0, t + .10 * fbm(x * .02, y * .02, 0, 3, 9))
            return mul(mix((.30, .215, .115), (.12, .085, .045), clamp(.55 * stain + .35 * smoothstep(.15, .6, fbm(q * 5, t * 4, left, 4, 12)))), weave * fibre * (1 - .48 * seam))
        if left: hot = exp(-(((q - .54) / .30) ** 2 + ((t - .38) / .36) ** 2))
        else: hot = .85 * exp(-(((q - .5) / .34) ** 2 + ((t - .46) / .34) ** 2))
        shade = 1.0
        if left:                                                      # shapes of the bed and a pack against the light
            shade -= .52 * smoothstep(.0, .05, t - (.845 + .02 * sin(q * 9))) * smoothstep(.10, .16, q) * smoothstep(.93, .88, q)
            shade -= .45 * smoothstep(1.06, .92, hypot((q - .80) / .085, (t - .86) / .17))
        power = (.10 + .90 * hot ** 1.25) * weave * fibre * shade * (1 - .60 * seam) * lerp(1, .55, smoothstep(.75, 1, t))
        return mul(mix((1.0, .235, .032), (1.0, .46, .125), clamp(hot * 1.05)), clamp(power))
    picture(path, W, H, pixel)


def plaid_picture(path):
    """A wool blanket in teal and ember."""
    def stripe(q):
        q %= 1
        if q < .34: return (.018, .085, .095)
        if q < .38: return (.62, .50, .30)
        if q < .70: return (.52, .085, .020)
        if q < .74: return (.62, .50, .30)
        return (.012, .030, .040) if q > .84 else (.018, .085, .095)
    def pixel(x, y):
        a, b = stripe(x / 128), stripe(y / 128)
        twill = .62 if (x + y) % 4 < 2 else .38
        return mul(mix(a, b, twill), .92 + .16 * noise(x * .8, y * .8, 0, 2))
    picture(path, 256, 256, pixel)


# ---- Around the fire -----------------------------------------------------
def fire_ring(seed=4):
    """Slots: 0 stone, 1 darker stone."""
    rng, m = random.Random(seed), Mesh()
    n = 13
    for i in range(n):
        a = tau * (i + rng.uniform(-.12, .12)) / n
        r = rng.uniform(.115, .165)
        one = rock(r, seed + i, 5, .4, .72).set(smooth=True)
        m.join(one, (cos(a) * .50, r * .42, sin(a) * .50), (rng.uniform(-14, 14), rng.uniform(0, 360), rng.uniform(-14, 14)), (1, 1, .85), slot=i % 2)
    return m


def fire_logs():
    """Burning wood. Slots: 0 charred bark, 1 cut wood, 2 embers, 3 deep red embers."""
    rng, m = random.Random(5), Mesh()
    for i in range(6):
        a = tau * i / 6 + rng.uniform(-.2, .2)
        low, high = (cos(a) * .40, .055, sin(a) * .40), (cos(a + .3) * -.03, .30 + .05 * (i % 2), sin(a + .3) * -.03)
        path = [mix(low, high, t / 7) for t in range(8)]
        r = rng.uniform(.034, .048)
        w = tube(path, [r * (1 + .10 * noise(i, t, 0, 3)) for t in range(8)], 11, 0)
        m.join(w)
        d = unit(sub(high, low))
        for t in (.45, .6, .75, .88):                               # glowing cracks near the top
            c = mix(low, high, t)
            u, v = frame(d)
            for k in range(3):
                e = rng.random() * tau
                o = add(mul(u, cos(e)), mul(v, sin(e)))
                q = add(c, mul(o, r * 1.03))
                w_ = cross(d, o)
                m.face([m.point(add(q, add(mul(d, x * .05), mul(w_, y * .010)))) for x, y in ((-1, 0), (0, -1), (1, 0), (0, 1))], 2)
                m.face([m.point(add(q, add(mul(d, x * .05), mul(w_, y * .010)))) for x, y in ((0, 1), (1, 0), (0, -1), (-1, 0))], 2)
    # Coals: three shapes that are copied over the bed. Slot 4 carries them.
    for k, slot in ((1, 0), (4, 2), (6, 3)): m.join(rock(1, k, 3, .6, .8), slot=slot + 5)
    bed = Mesh()
    rows = [[(cos(tau * i / 12) * r, .015 + .085 * (1 - (r / .38) ** 2), sin(tau * i / 12) * r) for i in range(12)] for r in (.03, .14, .26, .38)]
    bed.grid(rows, True, 4, True)
    if bed.normal(bed.faces[5])[1] < 0: flipped(bed)
    m.join(bed)
    return m


FLAME_W, FLAME_H, FLAME_TOP = .98, 1.30, 1.5


def flame(x, y):
    """Heat of the fire as the water shows it, 0 to 1. x runs from -1 to 1 and y from the logs up to 1."""
    x += (.010 + .035 * y) * sin(y * 46 + 3 * noise(x * 2, y * 5, 0, 3)) + .20 * y * noise(y * 3.1, 1, 0, 8)      # ripples
    lick = fbm(x * 2.6, y * 2.3, 0, 4, 12, .55)
    reach = .80 * (1 - y) ** .62 * smoothstep(-.10, .10, y) + .10 * lick
    body = smoothstep(0, .34, reach - abs(x)) * smoothstep(1.0, .55, y + .25 * abs(x) - .35 * lick)
    tongues = ridged(x * 2.3 + .6 * lick, y * 1.5, 0, 4, 21, .55)
    return clamp(body * (.42 + .95 * tongues - .38 * y))


def flame_picture(path):
    def pixel(i, j):
        h = flame(2 * (i + .5) / 192 - 1, 1 - (j + .5) / 256)
        return mul((1.0, .03 + .33 * h ** 1.5, .003 + .055 * h ** 3), h ** 1.15)
    picture(path, 192, 256, pixel, 90)


def flame_sheets():
    """Two crossed sheets that hang down, so the flame has a body from every side. Their edges are clear."""
    m, cols, rows = Mesh(), 14, 18
    for across in (0, 1):
        m.grid([[((2 * i / cols - 1) * FLAME_W / 2 * (1 - across), -FLAME_H * j / rows, (2 * i / cols - 1) * FLAME_W / 2 * across) for i in range(cols + 1)] for j in range(rows + 1)])
    def uv(p, n, c, slot): return .5 + (p[0] + p[2]) / FLAME_W, 1 + p[1] / FLAME_H
    def color(p, n):
        x, y = 2 * (p[0] + p[2]) / FLAME_W, -p[1] / FLAME_H
        return 1, 1, 1, 0 if abs(x) > .99 or y > .99 else clamp(1.25 * flame(x, y) ** .8)
    return m, uv, color


def tripod():
    """Slots: 0 wood, 1 rope, 2 iron."""
    m = Mesh()
    top = (0, 1.42, 0)
    for i, a in enumerate((.4, .4 + tau / 3, .4 + 2 * tau / 3)):
        foot = (cos(a) * .72, -.03, sin(a) * .72)
        far = add(top, mul(sub(top, foot), .13))
        u, v = frame(sub(far, foot))
        off = mul(u, .018)
        m.join(tube([add(add(mix(foot, far, t / 9), off), mul(v, .012 * noise(t * .8, i, 0, 2))) for t in range(10)], [lerp(.024, .017, t / 9) for t in range(10)], 7))
    m.join(tube([(.042 * cos(i * .75), 1.375 + .0036 * i, .042 * sin(i * .75)) for i in range(28)], .007, 6, 1))
    for i in range(4):                                                  # a short chain, so the kettle hangs above the flames
        ring = [(.0105 * cos(e), .019 * sin(e), 0) for e in (tau * k / 12 for k in range(8))]
        m.join(tube(ring, .0032, 4, 2, True), (0, 1.365 - .031 * i, 0), (0, 90 * (i % 2), 0))
    return m


def kettle():
    """Slots: 0 enamel, 1 worn edge, 2 soot. Hangs from the top of its handle at about y = .33."""
    m = Mesh()
    m.join(lathe([(0, 0), (.098, 0), (.112, .010), (.118, .035), (.114, .080), (.098, .118), (.074, .138), (.070, .142)], 20), slot=0)
    m.join(lathe([(.0, -.001), (.100, -.001), (.1145, .010), (.1192, .028)], 20), slot=2)
    m.join(lathe([(.073, .139), (.075, .145), (.069, .149), (.045, .160), (.012, .166), (.0, .166)], 20), slot=0)
    m.join(torus(.0735, .003, 20, 4), (0, .143, 0), slot=1)
    m.join(lathe([(0, .164), (.007, .166), (.006, .174), (.012, .182), (.009, .190), (0, .192)], 16), slot=1)
    m.join(tube([(.095, .045, 0), (.135, .070, 0), (.158, .108, 0), (.178, .140, 0), (.192, .148, 0)], [.024, .020, .015, .012, .012], 14, caps=False), slot=0)
    m.join(tube([(-.088, .118, 0), *[(.112 * cos(e), .135 + .185 * sin(e), 0) for e in (pi * (1 - k / 16) for k in range(17))], (.088, .118, 0)], .0048, 8, 1))
    return m


def log_seat(long=1.75, r=.185):
    """A felled trunk along X. Slots: 0 bark, 1 cut wood."""
    m = Mesh()
    n, k = 18, 26
    rows = []
    for j in range(n + 1):
        t = j / n
        row = []
        for i in range(k):
            a = tau * i / k
            groove = abs(noise(a * 6.5 + 1.2 * noise(t * 9, a, 0, 4), t * 5, 0, 7))
            q = r * (1 + .07 * noise(cos(a) * 1.3, t * 2.5, sin(a) * 1.3, 3)) - .030 * (1 - groove) ** 3 + .006
            row.append((long * (t - .5), q * cos(a), q * sin(a)))
        rows.append(row)
    m.grid(rows, True, 0, True)
    if dot(m.normal(m.faces[k * 3]), (0, m.points[m.faces[k * 3][0]][1], m.points[m.faces[k * 3][0]][2])) < 0: flipped(m)
    for s, row in ((-1, rows[0]), (1, rows[-1])):
        rings = [[(p[0] + s * .012 * (1 - q) , p[1] * q, p[2] * q) for p in row] for q in (.965, .8, .6, .4, .2, .03)]
        cap = Mesh()
        cap.grid([[(p[0], p[1], p[2]) for p in row]] + rings, True, 1, True)
        if cap.normal(cap.faces[0])[0] * s < 0: flipped(cap)
        m.join(cap)
    for x, a in ((-.35, 1.9), (.55, 2.6)):                              # stubs of branches
        d = (0, sin(a), cos(a))
        m.join(tube([mul(d, r * .8), add((.02, 0, 0), mul(d, r * 1.35))], [.036, .027], 10, 0))
    return m


def log_uv(p, n, c, slot):
    if slot: return .5 + .47 * p[2] / .2, .5 + .47 * p[1] / .2
    u, mid = atan2(p[2], p[1]) / tau, atan2(c[2], c[1]) / tau
    return (u + (1 if mid - u > .5 else -1 if u - mid > .5 else 0)) * 2, p[0] / .62


def blanket(r=.205, wide=.58):
    """Lies over a trunk that runs along X. Texture places come from blanket_uv."""
    m, n, k = Mesh(), 13, 30
    rows = []
    for j in range(k + 1):
        t = lerp(-.62, .50, j / k)                                      # meters across, 0 on top
        row = []
        for i in range(n + 1):
            x = wide * (i / n - .5)
            fold = .016 * sin(x * 21 + 3 * t) + .010 * sin(x * 47 + 1.3)
            a = t / r
            low, high = -1.75, 1.75
            if a > high: y, z = r * cos(high) - (t - high * r), r * sin(high) + .02 * (a - high)
            elif a < low: y, z = r * cos(low) - (low * r - t), r * sin(low) + .04 * (a - low)
            else: y, z = r * cos(a), r * sin(a)
            hang = smoothstep(.8, 2.2, abs(a))
            o = unit((0, cos(clamp(a, low, high)), sin(clamp(a, low, high))))
            p = add((x * (1 + .05 * hang * (.5 if t > 0 else -.3)) + .03 * hang * sin(t * 9), y, z), mul(o, .008 + fold * (.25 + hang)))
            row.append((p[0], max(p[1], -.165 + .012 * noise(x * 9, t * 9, 0, 3)), p[2]))
        rows.append(row)
    m.grid(rows)
    return flipped(m)


def fringe(rows):
    m, rng = Mesh(), random.Random(3)
    for p in rows: m.join(tube([p, (p[0] + rng.uniform(-.008, .008), p[1] - .022, p[2] + rng.uniform(.0, .01)), (p[0] + rng.uniform(-.012, .012), p[1] - .045, p[2] + rng.uniform(.0, .02))], .0032, 4))
    return m


def guitar():
    """Stands on Y = 0, strings toward +Z. Slots: 0 spruce top, 1 sides and back, 2 dark wood, 3 ivory, 4 steel, 5 hole, 6 neck."""
    m, side = Mesh(), []
    def half(y):                                                        # half width along the body
        lower = .192 * sqrt(max(0, 1 - ((y - .178) / .178) ** 2))
        upper = .142 * sqrt(max(0, 1 - ((y - .372) / .118) ** 2))
        waist = .116
        k = .035
        a, b = lower, upper
        h = clamp(.5 + .5 * (b - a) / k)
        w = lerp(a, b, h) + k * h * (1 - h)
        if .23 < y < .36: w = max(w, waist * smoothstep(.36, .33, y) * smoothstep(.23, .26, y))
        return w
    ys = [.49 * (1 - cos(pi * i / 26)) / 2 for i in range(27)]
    right = [(half(y), y) for y in ys]
    outline = right + [(-x, y) for x, y in reversed(right[1:-1])]
    deep = .098
    def band_(z0, q0, z1, q1, slot):
        def ring(z, q): return [m.point((x * q, .245 + (y - .245) * q, z)) for x, y in outline]
        a, b, n = ring(z0, q0), ring(z1, q1), len(outline)
        for i in range(n): m.face((a[i], a[(i + 1) % n], b[(i + 1) % n], b[i]), slot, True)
    band_(-deep / 2, .985, -deep / 2 + .004, 1, 3); band_(-deep / 2 + .004, 1, deep / 2 - .004, 1, 1); band_(deep / 2 - .004, 1, deep / 2, .985, 3)
    n = len(outline)
    for z, slot, flip in ((deep / 2, 0, False), (-deep / 2, 1, True)):
        rings = [[(x * q, .245 + (y - .245) * q, z + (.003 if not flip else -.008) * (1 - q * q)) for x, y in outline] for q in (.985, .7, .35, .02)]
        m.grid(rings, True, slot, True, flip=flip)
    front = deep / 2 + .0035
    m.join(cylinder(.049, .0012, 40), (0, .318, front), (90, 0, 0), slot=5)
    for r, w, k in ((.053, .0016, 3), (.058, .0024, 2), (.0625, .0012, 3)): m.join(torus(r, w, 26, 4), (0, .318, front), (90, 0, 0), (1, .5, 1), slot=k)
    m.join(box(.150, .026, .010, .004), (0, .122, front + .004), slot=2)
    m.join(box(.074, .004, .006, .001, 1), (0, .136, front + .011), slot=3)
    neck = Mesh()
    neck.join(box(.052, .36, .016, .006), (0, .485, front - .006))
    m.join(neck, slot=6)
    m.join(box(.054, .455, .007, .002, 1), (0, .385, front + .003), slot=2)
    for i in range(19):
        y = .84 - .655 * (1 - 2 ** (-(i + 1) / 12))
        if y > .39: m.join(box(.053, .0018, .002), (0, y, front + .0073), slot=4)
    for y in (.735, .672, .616, .565): m.join(cylinder(.0035, .0008, 10), (0, y, front + .0072), (90, 0, 0), slot=3)
    m.join(prism([(-.026, 0), (.026, 0), (.036, .035), (.034, .150), (.018, .160), (0, .154), (-.018, .160), (-.034, .150), (-.036, .035)], .014), (0, .842, front - .010), (-11, 0, 0), slot=1)
    m.join(box(.052, .005, .007), (0, .838, front + .004), slot=3)
    for s in (-1, 1):
        for i in range(3):
            y = .885 + .036 * i
            m.join(tube([(s * .030, y, front - .020 - .19 * (y - .842)), (s * .052, y, front - .020 - .19 * (y - .842))], .0032, 7, 4))
            m.join(sphere(1, 6, 4), (s * .060, y, front - .020 - .19 * (y - .842)), (0, 0, 0), (.010, .007, .0045), slot=3)
    for i in range(6):
        x = -.0185 + .0074 * i
        m.join(tube([(x * 1.35, .136, front + .0135), (x, .842, front + .0095), (x * 1.3, .885 + .012 * i, front - .008)], .00075 + .00018 * (5 - i), 4, 4))
    return m


STONE_TOP = .042


def flat_stone():
    """A low stone with a level top, for the mug."""
    m = rock(.135, 12, 7, .3, .55).set(smooth=True)
    m.points = [(x, min(y, STONE_TOP - .004) + .004 * smoothstep(STONE_TOP, .07, y), z) for x, y, z in m.points]
    return m


def mug():
    """Slots: 0 enamel, 1 dark rim, 2 coffee."""
    m = Mesh()
    m.join(lathe([(0, 0), (.036, 0), (.040, .004), (.042, .012), (.042, .080)], 22), slot=0)
    m.join(torus(.0418, .0022, 22, 5), (0, .081, 0), slot=1)
    m.join(lathe([(.0395, .080), (.0390, .012)], 22), slot=0)
    m.join(cylinder(.0392, .001, 22), (0, .066, 0), slot=2)
    m.join(tube([(.040, .066, 0), (.060, .067, 0), (.070, .052, 0), (.067, .032, 0), (.054, .020, 0), (.040, .019, 0)], .0044, 8, 0))
    return m


def boot():
    """A worn leather boot with its toe along +Z. Slots: 0 leather, 1 sole, 2 lace, 3 lining and cuff."""
    m, k = Mesh(), 22
    # Level cuts from the sole to the cuff: height, back of the heel, front, half of the width.
    cuts = [(.022, -.078, .184, .047), (.036, -.084, .192, .051), (.054, -.085, .190, .051), (.070, -.083, .178, .048), (.083, -.081, .154, .045), (.096, -.079, .124, .043), (.112, -.077, .096, .041),
            (.132, -.074, .075, .040), (.158, -.072, .058, .040), (.190, -.073, .048, .043), (.225, -.077, .044, .047), (.262, -.081, .044, .050)]
    def ring(y, back, front, w, grow=0.0):
        row, low = [], smoothstep(.10, .05, y)
        for i in range(k):
            e = tau * i / k
            z = (back + front) / 2 + (front - back) / 2 * cos(e)
            waist = 1 - low * (.20 * exp(-((z - .012) / .036) ** 2) + .14 * smoothstep(.0, -.05, z))
            crease = 1 + .05 * noise(y * 60, cos(e) * 2, sin(e) * 2, 3) * smoothstep(.07, .11, y)
            x = w * waist * crease * (abs(sin(e)) ** .82) * (1 if sin(e) > 0 else -1)
            row.append((x * (1 + grow), y, z + grow * .06 * cos(e)))
        return row
    def outward(part):
        f = max(part.faces, key=lambda q: abs(part.points[q[0]][0]))
        return part if part.normal(f)[0] * part.points[f[0]][0] > 0 else flipped(part)
    rows = [ring(*c) for c in cuts]
    leather = Mesh(); leather.grid(rows, True, 0, True); m.join(outward(leather))
    m.join(tube(rows[-1], .0075, 7, 3, True))                            # a padded cuff
    inner = Mesh(); inner.grid([[(x * .92, y, z * .92 - .0015) for x, y, z in rows[-1]], [(x * .80, y - .13, z * .80 - .004) for x, y, z in rows[-1]]], True, 3, True)
    m.join(flipped(outward(inner)))
    for low_, high_, grow in ((.008, .024, .10), (.0, .009, .06)):       # the welt and the tread
        rows = [ring(low_, *cuts[0][1:], grow), ring(high_, *cuts[0][1:], grow)]
        edge = Mesh(); edge.grid(rows, True, 1, False); m.join(outward(edge))
        for row, up in ((rows[1], 1), (rows[0], -1)):
            lid = Mesh(); ids = [lid.point(p) for p in row]; lid.face(ids, 1)
            if lid.normal(lid.faces[0])[1] * up < 0: flipped(lid)
            m.join(lid)
    def front(y):
        for a, b in zip(cuts, cuts[1:]):
            if y <= b[0]: return lerp(a[2], b[2], (y - a[0]) / (b[0] - a[0]))
        return cuts[-1][2]
    marks = [(y, front(y) + .004) for y in (.098, .120, .145, .172, .200, .228)]
    for i, (y, z) in enumerate(marks):
        m.join(tube([(-.024, y, z - .014), (0, y + .002, z + .001), (.024, y, z - .014)], .0034, 5, 2))
        if i: m.join(tube([(-.022, marks[i - 1][0], marks[i - 1][1] - .012), (0, (y + marks[i - 1][0]) / 2, (z + marks[i - 1][1]) / 2 + .003), (.022, y, z - .012)], .0030, 5, 2))
    m.join(tube([(-.010, .250, -.084), (-.008, .285, -.092), (.008, .285, -.092), (.010, .250, -.084)], .0036, 5, 0))      # the loop to pull it on
    return m


def canoe(length_=4.5):
    """A cedar canoe along Z, bow at +Z, and what is in it.
    Slots of the hull: 0 and 3 strips outside, 1 and 4 strips inside, 2 rails. Of the rest: 0 ash, 1 ribs, 2 painted blade."""
    from scenes.parts_coast import hull
    def ends(t): return abs(2 * t - 1)
    def beam(t): return .435 * max(0, 1 - ends(t) ** 2.35) ** .74
    def keel(t): return .018 * ends(t) ** 2 + .26 * smoothstep(.93, 1.0, ends(t)) ** 1.5
    def sheer(t): return .345 + .235 * ends(t) ** 3.4
    m = hull(length_, beam, keel, sheer, .014, 26, 12, fine=.62, full=1.5, floor=.004)
    def uv(p, n, c, slot):
        if slot not in (0, 3): return p[2], p[0] + p[1]
        t = clamp(p[2] / length_ + .5)
        a = acos(clamp(1 - clamp((p[1] - keel(t)) / (sheer(t) - keel(t))) , 0, 1) ** (1 / 1.5)) / (pi / 2)
        return t, .5 + .5 * a * (1 if c[0] > 0 else -1)
    shell = 26 * 12
    for i in range(shell * 2): m.slots[i] = (0 if i < shell else 1) if (i % 12) % 2 else (3 if i < shell else 4)
    fit = Mesh()
    def inside(t, q):
        b = max(0, beam(t) - .018)
        a = q * pi / 2
        return (b * (1 if a > 0 else -1) * abs(sin(a)) ** .62, max(keel(t) + .02 + (sheer(t) - keel(t)) * (1 - cos(a) ** 1.5), keel(t) + .021), length_ * (t - .5))
    for i in range(17):
        t = lerp(.09, .91, i / 16)
        fit.join(tube([inside(t, q) for q in (lerp(-.97, .97, k / 8) for k in range(9))], .009, 4, 1))
    for t, wide in ((.27, .20), (.73, .17), (.5, .06)):
        b, y = beam(t) - .012, sheer(t) - .055
        fit.join(box(b * 2, .018, wide, .007), (0, y, length_ * (t - .5)), slot=0)
    for e in (.028, .972):                                              # small decks at both ends
        t1 = .115 if e < .5 else .885
        t0 = .006 if e < .5 else .994
        rows = [[(beam(t) * q, sheer(t) + .010 + .012 * (1 - q * q), length_ * (t - .5)) for q in (-1, -.5, 0, .5, 1)] for t in (lerp(t0, t1, k / 5) for k in range(6))]
        d = Mesh(); d.grid(rows, slot=0)
        if d.normal(d.faces[8])[1] < 0: flipped(d)
        fit.join(d)
    fit.join(paddle(), (.12, .315, -.95), (90, 0, 0), 1.0)
    return m, fit, uv


def paddle(long=1.5):
    """Along Y. Slots: 0 wood, 2 painted blade."""
    m = Mesh()
    m.join(tube([(0, .42, 0), (0, long - .06, 0)], [.016, .0145], 12))
    m.join(tube([(-.05, long - .045, 0), (0, long - .035, 0), (.05, long - .045, 0)], [.013, .017, .013], 10))
    rows = []
    for j in range(9):
        t = j / 8
        w = .078 * sin(pi * min(1, .20 + .62 * (1 - t))) ** .8 * (1 if t < .9 else 1) + .004
        th = lerp(.005, .013, t)
        if j == 0: w *= .55
        rows.append([(w * cos(e), t * .50, th * sin(e)) for e in (tau * i / 12 for i in range(12))])
    b = Mesh(); b.grid(rows, True, 0, True, flip=True); b.face([b.point(p) for p in rows[0]], 0)
    for i, f in enumerate(b.faces): b.slots[i] = 2 if sum(b.points[c][1] for c in f) / len(f) < .24 else 0
    return m.join(b)


def firewood(seed=2):
    """A stack of split wood along Z, thick and thin, whole and quartered. Slots: 0 bark, 1 sawn end, 2 split face.
    Returns the mesh and its picture places."""
    rng, m, spots, stack, tones = random.Random(seed), Mesh(), {}, [], {}
    sizes = [(rng.uniform(.082, .104) if i < 5 else rng.uniform(.044, .092)) for i in range(23)]
    for i, r in enumerate(sizes):
        best = None                                                      # each piece rolls into the lowest free place
        for _ in range(140):
            x = rng.uniform(-.47, .47) * (1 - i * .016)
            y = r * .94
            for x2, y2, r2 in stack:
                near = (r + r2) * .88
                if abs(x - x2) < near: y = max(y, y2 + sqrt(near * near - (x - x2) ** 2))
            if best is None or y + .25 * abs(x) < best[0]: best = (y + .25 * abs(x), x, y)
        x, y = best[1:]
        stack.append((x, y, r))
        kind = rng.choice(("half", "quarter", "quarter", "round", "half")) if r > .055 else rng.choice(("round", "quarter"))
        turn, long, tone, gray = rng.uniform(0, tau), rng.uniform(.36, .50), rng.uniform(.38, 1.0), rng.uniform(0, .5)
        shade = mul(mix((1, 1, 1), (.70, .82, 1.0), gray), tone)
        a0, a1, n = {"round": (0, tau, 14), "half": (0, pi * 1.02, 9), "quarter": (0, pi * .62, 7)}[kind]
        if kind == "round": shape = [(r * cos(a) * (1 + .05 * noise(cos(a), sin(a), i, 3)), r * sin(a) * (1 + .05 * noise(cos(a), sin(a), i, 4)), 1) for a in (tau * j / n for j in range(n))]
        else:
            k = 1.18 if kind == "half" else 1.36
            middle = (0, -.42 * r) if kind == "half" else (-.42 * r, -.50 * r)
            shape = [(k * r * cos(a) + middle[0], k * r * sin(a) + middle[1], 1) for a in (lerp(a0, a1, j / n) for j in range(n + 1))]
            if kind == "quarter": shape.append((*middle, 0))
        c, s, yaw, slide = cos(turn), sin(turn), rng.uniform(-.05, .05), rng.uniform(-.05, .05)
        def place(q, z): 
            px, py = q[0] * c - q[1] * s, q[0] * s + q[1] * c
            return (x + px + z * yaw, y + py, z + slide)
        core = (0, 0) if kind == "round" else (0, middle[1]) if kind == "half" else middle
        count, stations = len(shape), (-1, -.33, .33, 1)
        rings = [[place((q[0] * (1 + .03 * noise(j * 2.1, h, i, 6)), q[1] * (1 + .03 * noise(j * 1.7, h, i, 7))), h * long / 2) for j, q in enumerate(shape)] for h in stations]
        for j in range(count):
            j2 = (j + 1) % count
            round_ = shape[j][2] and shape[j2][2] and (kind == "round" or j < n)
            slot, shift = (0 if round_ else 2), rng.random()
            wide = hypot(shape[j][0] - shape[j2][0], shape[j][1] - shape[j2][1])
            for h in range(3):
                ids = []
                for ring, jj, hh in ((h, j, 0), (h, j2, 1), (h + 1, j2, 1), (h + 1, j, 0)):
                    p = tuple(v + 1e-7 * (1 + slot) * (j + 1) * (1 if hh else -1) for v in rings[ring][jj]) if not round_ else rings[ring][jj]
                    z = stations[ring] * long / 2
                    spots[p, slot] = ((jj if not (jj == 0 and j == count - 1) else count) * .045 + i * .37, z / .62 + i * .21) if round_ else (z / .55 + i * .31, i * .23 + j * .4 + hh * wide / .26)
                    tones[p] = shade
                    ids.append(m.point(p))
                m.face(ids, slot, bool(round_))
        for ring, order, z in ((0, -1, -1), (3, 1, 1)):
            mid = place(core if kind == "round" else (sum(q[0] for q in shape) / count, sum(q[1] for q in shape) / count), z * long / 2)
            def disc(q): return .5 + .47 * (q[0] - core[0]) / (r * (1 if kind == "round" else k)), .5 + .47 * (q[1] - core[1]) / (r * (1 if kind == "round" else k))
            ends = [m.point(p) for p in rings[ring]]
            for p, q in zip(rings[ring], shape): spots[p, 1] = disc(q)
            spots[mid, 1] = disc(core if kind == "round" else (sum(q[0] for q in shape) / count, sum(q[1] for q in shape) / count))
            hub, tones[mid] = m.point(mid), shade
            for p in rings[ring]: tones[p] = shade
            for j in range(count): m.face((hub, ends[j], ends[(j + 1) % count])[::order], 1)
    return m, lambda p, n, c, slot: spots.get((p, slot), (.5, .5)), lambda p, n: tones.get(p, (1, 1, 1))


def reeds(seed, count=46, tall=.85, spread=.34):
    """Slots: 0 blade, 1 dry blade, 2 seed head."""
    rng, m = random.Random(seed), Mesh()
    for i in range(count):
        a, r = rng.random() * tau, spread * sqrt(rng.random())
        x, z, h = cos(a) * r, sin(a) * r, tall * rng.uniform(.45, 1.1)
        bend, e, w = h * rng.uniform(.10, .55), a + rng.uniform(-.8, .8), rng.uniform(.0030, .0062)
        sx, sz = -sin(e) * w, cos(e) * w
        row = []
        for j in range(6):
            t = j / 5
            q = (1 - t ** 2.2) + .04
            c = (x + cos(e) * bend * t ** 2.2, h * t * (1 - .22 * t * bend / h), z + sin(e) * bend * t ** 2.2)
            row.append(((c[0] - sx * q, c[1], c[2] - sz * q), (c[0] + sx * q, c[1], c[2] + sz * q)))
        m.grid(row, slot=0 if rng.random() < .65 else 1)
        if rng.random() < .16: m.join(lathe([(0, 0), (.007, .01), (.0085, .05), (.006, .09), (0, .10)], 6), row[-1][1], (0, 0, 0), 1, 2)
    return m


def tuft(seed, count=34, tall=1.0, spread=.8):
    rng, m = random.Random(seed), Mesh()
    for i in range(count):
        a, r = rng.random() * tau, spread * sqrt(rng.random())
        x, z, h = cos(a) * r, sin(a) * r, tall * rng.uniform(.4, 1.15)
        bend, e, w = h * rng.uniform(.2, .8), a + rng.uniform(-.9, .9), rng.uniform(.016, .030)
        sx, sz = -sin(e) * w, cos(e) * w
        pts = [((x + cos(e) * bend * t * t), h * t * (1 - .25 * t), z + sin(e) * bend * t * t) for t in (0, .4, .75, 1)]
        ids = [(m.point((p[0] - sx * q, p[1] - (.10 if not k else 0), p[2] - sz * q)), m.point((p[0] + sx * q, p[1] - (.10 if not k else 0), p[2] + sz * q))) for k, (p, q) in enumerate(zip(pts, (1, .85, .5, .08)))]
        for p, q in zip(ids, ids[1:]): m.face((p[0], p[1], q[1], q[0]), 0 if rng.random() < .6 else 1, True)
    return m


def sparks(count=70, seed=6):
    """Embers that rise from the fire, as small bright slivers. Slots: 0 hot, 1 red."""
    rng, m = random.Random(seed), Mesh()
    for i in range(count):
        t = rng.random() ** 1.5
        a = rng.random() * tau
        r = .05 + .55 * t * rng.random()
        c = (cos(a) * r + .35 * t * t, .35 + 2.3 * t, sin(a) * r)
        d = unit((rng.uniform(-.7, .7) + .2, rng.uniform(.3, 1), rng.uniform(-.7, .7)))
        l, w = rng.uniform(.006, .022) * (1.2 - .5 * t), rng.uniform(.0022, .0042)
        u, v = frame(d)
        ends = m.point(add(c, mul(d, l))), m.point(sub(c, mul(d, l)))
        ring = [m.point(add(c, add(mul(u, w * cos(e)), mul(v, w * sin(e))))) for e in (0, tau / 3, 2 * tau / 3)]
        for k in range(3):
            n = (k + 1) % 3
            m.face((ring[k], ring[n], ends[0]), int(t > .45)); m.face((ring[n], ring[k], ends[1]), int(t > .45))
    return m


# ---- Needles, bark and wood ------------------------------------------------
FROND_L, FROND_W = 2.0, 1.2          # meters that one bough covers in the picture


def frond_reach(u):
    """How far the twigs reach to the side, from the trunk (0) to the tip (1)."""
    return .56 * smoothstep(-.12, .24, u) * (1 - clamp(u)) ** .78


def frond_edge(u): return frond_reach(u) + .024           # where the bough is cut
def frond_full(u): return .46 * frond_reach(u) + .002     # nothing is see-through inside this line


def cut_out(path, width, height, rows):
    """A picture with clear parts. rows hold four bytes for each pixel."""
    raw = b"".join(b"\0" + bytes(r) for r in rows)
    def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    Path(path).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def frond_picture(path):
    """Two fir boughs seen from above, one below the other. Every needle is a stroke. The middle is closed with dark green, so only the edge needs to be clear."""
    W, H, half = 1024, 1024, 512
    sx, sy = W / FROND_L, half / FROND_W
    tone, cover = [(.0055, .0150, .0105)] * (W * H), [0.0] * (W * H)
    def stroke(a, b, wide, c0, c1, top, solid=1.0):
        """A thin line from a to b in pixels, from color c0 to c1. With no colors it only darkens what is there."""
        dx, dy = b[0] - a[0], b[1] - a[1]
        far_ = dx * dx + dy * dy + 1e-9
        r = wide / 2 + 1
        for j in range(max(top, int(min(a[1], b[1]) - r)), min(top + half, int(max(a[1], b[1]) + r) + 1)):
            for i in range(max(0, int(min(a[0], b[0]) - r)), min(W, int(max(a[0], b[0]) + r) + 1)):
                q = clamp(((i + .5 - a[0]) * dx + (j + .5 - a[1]) * dy) / far_)
                d = hypot(i + .5 - a[0] - q * dx, j + .5 - a[1] - q * dy)
                k, at = clamp(wide / 2 + .5 - d) * solid, j * W + i
                if k <= 0: continue
                if c0 is None: tone[at] = mul(tone[at], 1 - k)
                else:
                    tone[at] = mix(tone[at], mix(c0, c1, q), k)
                    cover[at] = max(cover[at], k)
    for kind in (0, 1):
        rng, top, twigs = random.Random(61 + kind), kind * half, []
        px = lambda x, y: (x * sx, top + half / 2 + y * sy)
        def grow(x, y, angle, long, turn, wood, limit, fresh):
            """A twig that bends as it goes and stops at the outline."""
            line, step = [(x, y)], .02
            for i in range(int(long / step)):
                angle += turn * step
                x, y = x + cos(angle) * step, y + sin(angle) * step
                if x > FROND_L * .985 or abs(y) > frond_reach(x / FROND_L) * limit: break
                line.append((x, y))
            if len(line) > 1: twigs.append((line, wood, fresh))
            return line
        for sgn in (-1, 1):
            x = .05 + .03 * (sgn > 0)
            while x < 1.90:
                lean, fresh = rng.uniform(48, 62) * RAD, rng.uniform(-.34, .30)
                main = grow(x, 0, sgn * lean, 1.2, -sgn * rng.uniform(.25, .75), .0050, rng.choice((.62, .78, .90, 1.0)) * rng.uniform(.94, 1.0), fresh)
                for i in range(3, len(main) - 1, 3):
                    left = (len(main) - i) * .02
                    for s_ in (-1, 1):
                        (x0, y0), (x1, y1) = main[i], main[i + 1]
                        grow(x0, y0, atan2(y1 - y0, x1 - x0) + s_ * rng.uniform(38, 52) * RAD, min(.17, .06 + .40 * left) * rng.uniform(.7, 1.15), -s_ * 1.6, .0026, 1.0, fresh + rng.uniform(-.10, .10))
                x += rng.uniform(.095, .135) * (1 - .25 * x / FROND_L)
        twigs.sort(key=lambda w: (w[1], rng.random()))
        spine = [(i * .02, .010 * sin(i * .11 + kind)) for i in range(98)]
        twigs.append((spine, .012, 0))
        for line, wood, fresh in twigs:
            for a, b in zip(line, line[1:]): stroke(px(a[0], a[1] + .004), px(b[0], b[1] + .004), 17, None, None, top, .21)       # its shade on what lies below
            for i, (a, b) in enumerate(zip(line, line[1:])):
                along, angle = i / len(line), atan2(b[1] - a[1], b[0] - a[0])
                stroke(px(*a), px(*b), max(1.1, wood * (1 - .7 * along) * sx), (.050, .034, .021), (.050, .034, .021), top)
                if wood > .01 and a[0] < .25: continue
                for k in range(4):
                    for s_ in (-1, 1):
                        root = mix(a, b, (k + rng.random()) / 4)
                        way = angle + s_ * rng.uniform(42, 66) * RAD * (1 - .45 * smoothstep(.75, 1, along))
                        long = .027 * rng.uniform(.75, 1.1) * (1 - .25 * along)
                        light = clamp(.42 + fresh + .38 * along + rng.uniform(-.22, .22))
                        c = mix((.013, .037, .024), (.056, .112, .060), light)
                        stroke(px(*root), px(root[0] + cos(way) * long, root[1] + sin(way) * long), 1.25, mul(c, .55), c, top)
    rows = []
    for j in range(H):
        row, kind = [], j // half
        y = ((j - kind * half + .5) / half - .5) * FROND_W
        for i in range(W):
            u, at = (i + .5) / W, j * W + i
            closed = u < .95 and abs(y) < frond_full(u) + .006
            a = 1.0 if closed else cover[at]
            row += [*(int(srgb(clamp(v)) * 255 + .5) & 0xF0 for v in (tone[at] if a > .05 else (.016, .040, .026))), int(a * 3 + .5) * 85]
        rows.append(row)
    cut_out(path, W, H, rows)


def bark(u, v):
    """Height of old bark, 0 in the cracks and 1 on the plates. It repeats after 1 both ways."""
    def one(v):
        x, z = cos(u * tau), sin(u * tau)
        fine = fbm(x * 13, v * 24, z * 13, 4, 16, .6)
        bend = .5 * fbm(x * 1.6, v * 5, z * 1.6, 3, 5) + .16 * fine
        crack = min(abs(noise(x * 3.6 + bend, v * 2.4, z * 3.6, 11)), abs(noise(x * 6.3 + bend, v * 3.6 + 9, z * 6.3, 12)) * 1.1) + .10 * fine
        steps = smoothstep(.0, .30, abs(noise(x * 3 + bend, v * 11 + .8 * bend, z * 3, 13)) + .12 * fine)
        return clamp(smoothstep(-.01, .24, crack) * (.62 + .38 * steps) * (.80 + .45 * fine))
    w = smoothstep(0, .16, v)
    return one(v) if w >= 1 else lerp(one(v + 1), one(v), w)


def _bark_row(j):
    N, row = 512, []
    v = (j + .5) / N
    for i in range(N):
        u = (i + .5) / N
        h, tone = bark(u, v), fbm(cos(u * tau) * 2, 4 * abs(v - .5), sin(u * tau) * 2, 4, 15)
        c = mix((.012, .008, .006), mix((.105, .070, .047), (.135, .115, .098), clamp(.35 + 1.1 * tone)), h ** 1.2)
        row += c
    return row


def _bark_bump_row(j):
    N, row = 512, []
    v = (j + .5) / N
    top, low = [bark((i + .5) / N, v) for i in range(N + 1)], [bark((i + .5) / N, (v + 1 / N) % 1) for i in range(N)]
    for i in range(N): row += [int((q * .5 + .5) * 255 + .5) for q in unit(((top[i] - top[i + 1]) * 2.4, (top[i] - low[i]) * 2.4, 1))]
    return row


def bark_picture(path): painted(path, 512, 512, _bark_row, 82)


def bark_bumps(path):
    with crew() as pool: rows = pool.map(_bark_bump_row, range(512), 8)
    jpeg(path, 512, 512, rows, 72)


def end_grain(x, y):
    """The sawn end of a log. The middle is at 0 and the bark at 1."""
    a, r = atan2(y, x), hypot(x, y)
    r2 = r * (1 + .05 * noise(cos(a) * 1.5, sin(a) * 1.5, 0, 3)) + .012 * noise(cos(a) * 5, sin(a) * 5, r * 3, 4)
    ring = .5 + .5 * cos(tau * (r2 * 11 + 1.2 * noise(r2 * 7, 0, 0, 6)))
    c = mix((.30, .185, .092), (.47, .32, .175), 1 - ring ** 3)
    c = mix(c, (.27, .135, .062), .55 * smoothstep(.55, .12, r))                 # darker heartwood
    c = mul(c, 1 + .16 * noise(a * 34, r * 3, 0, 7) + .10 * noise(x * 40, y * 40, 0, 8))
    for k in range(7):                                                   # drying cracks run out from the middle
        at = tau * k / 7 + .5 * _hash(k, 0, 0, 21) + .09 * noise(r * 6, k, 0, 22)
        off = abs((a - at + pi) % tau - pi) * r
        far = .45 + .45 * abs(_hash(k, 1, 0, 23))
        c = mul(c, 1 - .85 * smoothstep(.022 * (1 - r / far) + .004, .002, off) * (r < far) * (k % 2 == 0 or r > .3))
    return mix(c, (.030, .020, .013), smoothstep(.93, .955, r2))


def end_picture(path): picture(path, 256, 256, lambda i, j: end_grain((i + .5) / 128 - 1, (j + .5) / 128 - 1), 86)


def split_picture(path):
    """A split face: long fibres, with torn and shaded places."""
    def pixel(i, j):
        x, y = (i + .5) / 512, (j + .5) / 256
        wave = y + .025 * fbm(x * 3, y * 2, 0, 3, 2)
        fibre = fbm(x * 3, wave * 46, 0, 4, 3, .62)
        torn = smoothstep(.12, .0, abs(noise(x * 2.2, wave * 13, 0, 4))) * smoothstep(-.1, .4, noise(x * 5, y * 6, 0, 5))
        knot = exp(-(((x - .68) / .035) ** 2 + ((y - .38) / .06) ** 2))
        c = mix((.27, .160, .078), (.50, .335, .185), clamp(.5 + .75 * fibre))
        return mul(mix(c, (.10, .050, .022), .8 * knot), 1 - .55 * torn)
    picture(path, 512, 256, pixel, 82)


PLANKS = 15


def _plank_row(j):
    """The outside of the canoe. Along: the stern is at 0. Across: 0 is one rail, .5 the keel and 1 the other rail."""
    W, H, row = 1536, 256, []
    v = (j + .5) / H
    girth = abs(2 * v - 1)
    for i in range(W):
        u = (i + .5) / W
        plank = int(girth * PLANKS)
        side = plank + (40 if v > .5 else 0)
        edge = abs(girth * PLANKS - plank - .5)
        tone = 1 + .20 * _hash(side, 0, 0, 3) + .13 * noise(u * 5, side * 7, 0, 4)
        grain = fbm(u * 26, girth * PLANKS * 6, side, 3, 5)
        c = mul(mix((.150, .040, .014), (.215, .072, .025), clamp(.5 + .7 * grain)), tone)
        c = mul(c, 1 - .62 * smoothstep(.455, .492, edge))                     # the seam between two planks
        joint = (.5 + .5 * _hash(side, 1, 0, 6)) * .5 + .25
        c = mul(c, 1 - .5 * smoothstep(.0014, .0006, abs(u - joint)))
        rub = smoothstep(.30, .62, noise(u * 7, girth * 5, v > .5, 8) + .35 * smoothstep(.75, .2, girth))
        lines = smoothstep(.055, .0, abs(noise(u * 9 + girth * 1.4, girth * 46 + u * 5, v > .5, 9)))
        c = mix(c, (.30, .185, .110), .50 * rub * lines)                       # scuffs
        c = mix(c, (.20, .105, .055), .22 * rub)
        # Where the boat meets the lake: soaked wood, and a pale line that the water left above it.
        t, a = u, girth * pi / 2
        keel, sheer = .018 * abs(2 * t - 1) ** 2, .345 + .235 * abs(2 * t - 1) ** 3.4
        up = .075 + keel + (sheer - keel) * (1 - cos(a) ** 1.5) + (u - .5) * 4.5 * .0419
        wet = up + .014 * fbm(u * 30, v > .5, 0, 3, 12)
        c = mul(c, 1 - .60 * smoothstep(.105, .045, wet))
        c = mix(c, (.22, .17, .12), .26 * exp(-((wet - .118) / .010) ** 2))
        row += c
    return row


def plank_picture(path): painted(path, 1536, 256, _plank_row, 80)


# ---- Finished pictures wait in the temporary folder until their code changes ----
def pictures(s):
    """Add every painted picture. Returns the path of the ridge."""
    source = Path(__file__).read_text()
    cut_ = lambda a, b: source[source.index(a):source.index(b)]
    land_ = cut_("# ---- Land", "def land(") + cut_("# The painted ground", "def shore_places(")
    code_ = lambda *f: "".join(map(inspect.getsource, f))
    parts = {"Milky Way": (cut_("# ---- Images", "def dome("), paint_sky), "Ridge": (cut_("MOON = ", "def ridge("), paint_ridge),
             "Far Light": (inspect.getsource(light_picture), light_picture), "Camp Ground": (land_, paint_earth), "Ground Bumps": (code_(grit, _bump_row, paint_bumps), paint_bumps),
             "Canvas": (inspect.getsource(canvas_picture), lambda p: canvas_picture(p, False)), "Canvas Glow": (inspect.getsource(canvas_picture), lambda p: canvas_picture(p, True)),
             "Plaid": (inspect.getsource(plaid_picture), plaid_picture), "Bark": (code_(bark, _bark_row, bark_picture), bark_picture), "Bark Bumps": (code_(bark, _bark_bump_row, bark_bumps), bark_bumps),
             "End Grain": (code_(end_grain, end_picture), end_picture), "Split Wood": (code_(split_picture), split_picture),
             "Canoe Planks": (code_(_plank_row, plank_picture), plank_picture), "Fir Bough": (code_(frond_reach, frond_edge, frond_full, frond_picture), frond_picture), "Flame": (inspect.getsource(flame) + inspect.getsource(flame_picture), flame_picture)}
    folder = Path(tempfile.gettempdir()) / "macpoly-starlitcamp"
    folder.mkdir(exist_ok=True)
    places = {}
    for name, (code, make) in parts.items():
        path = places[name] = folder / f"{name.replace(' ', '')}-{hashlib.sha1(code.encode()).hexdigest()[:10]}.{'png' if name == 'Fir Bough' else 'jpg'}"
        if not path.exists(): make(path)
        s.tool("image_add", name=name, path=str(path))
    return places["Ridge"]
