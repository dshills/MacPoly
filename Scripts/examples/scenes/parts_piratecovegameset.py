"""Chunky low-poly parts for the pirate cove game set.

Every asset takes its colors from one small picture of color ramps, so the whole set shares one material.
While an asset is built, the slot of a face is a pair (ramp name, tone from 0 shade to 1 sunlight).
"""
from kit import *
from scenes.parts_studio import icosphere

RAMPS = {  # from shade to sunlight, sRGB
    "sand": ("#b9764a", "#e8ae62", "#fbd68a", "#fff2c4"), "wet": ("#9a6a4c", "#c9935f", "#e3b679", "#f7dba2"),
    "stone": ("#4b4258", "#92796c", "#cfb08a", "#f4e4c0"), "farstone": ("#5f7892", "#9d9f9e", "#cdc3a6", "#eee8cb"), "fargrass": ("#3f8c86", "#68b078", "#a6d07a", "#e2ea9a"), "grass": ("#1f6b52", "#46a04a", "#97cc46", "#eef07a"),
    "palm": ("#0f5550", "#1f8f56", "#6cc24a", "#e2ee6c"), "trunk": ("#5d3d44", "#96684f", "#cb9c6b", "#f4d49a"),
    "bleached": ("#6f5560", "#a88c7c", "#d9c09c", "#fff0cf"), "wood": ("#4b2636", "#8a4a36", "#c67c46", "#f3b970"),
    "hull": ("#331b33", "#64303a", "#a0533c", "#dd9152"), "thatch": ("#86512f", "#c98f3c", "#efc65c", "#fff0a0"),
    "red": ("#7c1236", "#cc2434", "#f8503a", "#ffa468"), "cream": ("#b79a94", "#e6cfb4", "#fdeccb", "#fffaea"),
    "gold": ("#a85a1c", "#eba020", "#ffd23c", "#fff6a4"), "iron": ("#1c1c34", "#33375a", "#59638a", "#a4b4cc"),
    "teal": ("#0c3d57", "#14707e", "#2cab9e", "#96e6c0"), "navy": ("#15153a", "#262c62", "#3f5494", "#83a4d2"),
    "rope": ("#7c5a48", "#b48d60", "#dfbf86", "#faeabc"), "white": ("#b4c8dc", "#eaf4f6", "#ffffff", "#ffffff"),
    "pink": ("#8c2560", "#dc4a80", "#ff8aa2", "#ffd4c8"), "green": ("#0c5a3c", "#149a58", "#3fd87c", "#c0ffc0"),
    "blue": ("#142a80", "#1f5fd0", "#44a8f4", "#b4ecff"), "glow": ("#f58a28", "#ffb040", "#ffd870", "#fff4c0"),
    "sea": ("#c4fff0b8", "#ffffffff", "#ffffffff", "#ffffffff"), "far": ("#118fb4", "#2fb2c6", "#74d2d8", "#c2eee6"),
    "sky": ("#7ddde0", "#e6f8e6", "#8fdcec", "#36a5e0"), "foam": ("#dcfaf6", "#f4fffb", "#ffffff", "#ffffff"), "cloud": ("#a8dcf0", "#d8f2f6", "#ffffff", "#fffdf2"), "isle": ("#5fa8b8", "#7fc0c4", "#a4d6d0", "#d2ecdc"),
}
# From the shore to the deep, then the haze in front of the horizon.
SEA = ((0, "#d8fff2", .08), (.08, "#a4f7e6", .28), (.22, "#54e2d2", .54), (.38, "#20c3c8", .78), (.56, "#109cba", .95), (.72, "#0f7cae", 1.0), (1, "#86e2e2", 1.0))
ROWS, TONES = list(RAMPS), 48
MATERIALS = ("Cove Palette", "Lantern Glow", "Lagoon Water", "Bright Sky")


def _rgb(c): return tuple(int(c[i:i + 2], 16) for i in (1, 3, 5))


def palette():
    """The picture: one row for each ramp."""
    def color(ramp, t):
        if ramp == "sea":
            for (a, c, p), (b, d, q) in zip(SEA, SEA[1:]):
                if t <= b:
                    k = (t - a) / (b - a)
                    return "#" + "".join(f"{round(v):02x}" for v in (*mix(_rgb(c), _rgb(d), k), 255 * lerp(p, q, k)))
        stops = [_rgb(c) for c in RAMPS[ramp]]
        i = min(2, int(t * 3))
        return "#" + "".join(f"{round(v):02x}" for v in mix(stops[i], stops[i + 1], t * 3 - i)) + "ff"
    return [[color(r, k / (TONES - 1)) for k in range(TONES)] for r in ROWS]


def uv(ramp, t): return (.5 + clamp(t) * (TONES - 1)) / TONES, (ROWS.index(ramp) + .5) / len(ROWS)


def pair(m, flat=.985):
    """Join two triangles that lie flat and have the same color to one face with four corners. It takes less room in the project."""
    edge = {}
    for n, f in enumerate(m.faces):
        if len(f) == 3:
            for k in range(3): edge.setdefault((min(f[k], f[k - 1]), max(f[k], f[k - 1])), []).append(n)
    gone, normal = set(), {}
    best = []
    for (a, b), n in edge.items():
        if len(n) != 2 or m.slots[n[0]][0] != m.slots[n[1]][0] or abs(m.slots[n[0]][1] - m.slots[n[1]][1]) > .05: continue
        for k in n:
            if k not in normal: normal[k] = m.normal(m.faces[k])
        d = dot(normal[n[0]], normal[n[1]])
        if d > flat: best.append((-length(sub(m.points[a], m.points[b])), n[0], n[1], a, b))
    for _, n, k, a, b in sorted(best):
        if n in gone or k in gone: continue
        f, c = m.faces[n], next(i for i in m.faces[k] if i not in (a, b))
        i = next(i for i in range(3) if f[i] not in (a, b))
        quad = (f[i], f[(i + 1) % 3], c, f[(i + 2) % 3])
        p = [m.points[q] for q in quad]
        if any(dot(cross(sub(p[(j + 1) % 4], p[j]), sub(p[(j + 2) % 4], p[(j + 1) % 4])), normal[n]) < 1e-7 for j in range(4)): continue
        m.faces[n] = quad; gone |= {n, k}; m.faces[k] = None
    keep = [n for n, f in enumerate(m.faces) if f]
    m.faces, m.slots, m.smooth = ([x[n] for n in keep] for x in (m.faces, m.slots, m.smooth))
    return m


def asset(s, name, m, at=(0, 0, 0), turn=0.0, scale=1.0, up=.13, rise=.16, vary=.045, tilt=(0, 0), tone=None, flat=.985):
    """Add a finished asset. Faces that look up are lighter and everything grows lighter towards its top.
    tone(x, y, z) -> tone gives an exact gradient from point to point instead."""
    from core import b64
    m.clean()
    if flat < 1: pair(m, flat)
    low, high = min(p[1] for p in m.points), max(p[1] for p in m.points)
    rng, uvs, slots = random.Random(name.rstrip(" 0123456789")), [], []
    for f, (ramp, t) in zip(m.faces, m.slots):
        jitter = rng.uniform(-vary, vary)
        t += up * m.normal(f)[1] + jitter
        for i in f:
            p = m.points[i]
            uvs += uv(ramp, tone(*p) + jitter if tone else t + (rise * ((p[1] - low) / max(.01, high - low) - .5) if ramp != "glow" else 0))
        slots.append({"glow": 1, "sea": 2, "sky": 3, "cloud": 3, "foam": 3}.get(ramp, 0))
    used = sorted(set(slots))
    s.tool("build_steps", label=name, steps=[
        {"op": "mesh.add", "id": name, "meshID": name + " Mesh", "name": name, "positions": b64("d", (v for p in m.points for v in p)),
         "counts": b64("I", (len(f) for f in m.faces)), "indices": b64("I", (i for f in m.faces for i in f)), "uvs": b64("f", uvs),
         "materials": b64("I", [used.index(k) for k in slots])},
        *({"op": "material.assign", "id": name, "slot": i, "materialID": MATERIALS[k]} for i, k in enumerate(used))])
    s.place(name, at, (tilt[0], turn, tilt[1]), scale)
    s.triangles[name] = sum(len(f) - 2 for f in m.faces)
    return name


# ---- Solids --------------------------------------------------------------
def seal(m):
    """Turn a closed part so that it faces outward."""
    v = 0.0
    for f in m.faces:
        for b, c in zip(f[1:], f[2:]): v += dot(m.points[f[0]], cross(m.points[b], m.points[c]))
    if v < 0: m.faces = [f[::-1] for f in m.faces]
    return m


def chunk(w, h, d, ramp, t=.5, bevel=.04, taper=1.0):
    """A box on Y = 0 whose edges are cut wide. taper narrows the top."""
    m, x, z = Mesh(), w / 2, d / 2
    c = min(bevel, w / 3, d / 3, h / 3)
    if c < .012 or min(w, h, d) < .135: m = box(w, h, d).set((ramp, t), False)
    else:
        def ring(y, i): return [(x - i, y, z - c), (x - c, y, z - i), (c - x, y, z - i), (i - x, y, z - c), (i - x, y, c - z), (c - x, y, i - z), (x - c, y, i - z), (x - i, y, c - z)]
        rows = [ring(0, 0), ring(h - c, 0), ring(h, c)]
        ids = m.grid(rows, True, (ramp, t), False, flip=True)
        m.face(ids[0], (ramp, t)); m.face(ids[-1][::-1], (ramp, t))
        seal(m)
    return m.bend(lambda a, y, b: (a * lerp(1, taper, y / h), y, b * lerp(1, taper, y / h))) if taper != 1 else m


def hexa(m, low, high, slot, drop=()):
    """A solid between two quads. `drop` leaves out hidden sides: 0 is low, 1 is high, 2 to 5 lie along the edges of the quads."""
    part = Mesh()
    a, b = [part.point(p) for p in low], [part.point(p) for p in high]
    part.face(a[::-1], slot); part.face(b, slot)
    for k in range(4): part.face((a[k], a[(k + 1) % 4], b[(k + 1) % 4], b[k]), slot)
    seal(part)
    if drop: part.faces = [f for k, f in enumerate(part.faces) if k not in drop]; part.slots = part.slots[:len(part.faces)]; part.smooth = part.smooth[:len(part.faces)]
    return m.join(part)


def bar(m, a, b, w, d=None, ramp="wood", t=.45, out=(0, 0, 1), end=1.0, bow=0.0, steps=1, bevel=.3):
    """A bevelled beam from a to b. `end` is its size at b, `bow` bends it along `out`."""
    d = d or w
    y = unit(sub(b, a))
    if abs(dot(y, unit(out))) > .98: out = (1, 0, 0)
    z = unit(sub(out, mul(y, dot(out, y))))
    x, c, rows = cross(y, z), min(w, d) * bevel, []
    if min(w, d) < .185: bevel = c = 0  # too thin for anyone to see its bevel
    for k in range(steps + 1):
        q = k / steps
        e, p, r = add(mix(a, b, q), mul(z, bow * sin(pi * q))), w / 2 * lerp(1, end, q), d / 2 * lerp(1, end, q)
        cc = c * lerp(1, end, q)
        rows.append([add(e, add(mul(x, u), mul(z, v))) for u, v in (((p, r - cc), (p - cc, r), (cc - p, r), (-p, r - cc), (-p, cc - r), (cc - p, -r), (p - cc, -r), (p, cc - r)) if bevel else ((p, r), (-p, r), (-p, -r), (p, -r)))])
    part = Mesh()
    ids = part.grid(rows, True, (ramp, t), False)
    part.face(ids[0][::-1], (ramp, t)); part.face(ids[-1], (ramp, t))
    return m.join(seal(part))


def turned(profile, sides, ramp, t=.5, turn=0.0):
    caps = []
    for end, near, up in ((0, 1, -1), (-1, -2, 1)):
        if profile[end][0] < 1e-7 and abs(profile[end][1] - profile[near][1]) < 1e-7: caps.append((profile[near], up))
    line = profile[1 if any(u < 0 for _, u in caps) else 0:-1 if any(u > 0 for _, u in caps) else None]
    m = lathe(line, sides, 0, False)
    for (r, y), up in caps:  # flat ends are one face each
        f = [m.point((r * cos(tau * i / sides), y, r * sin(tau * i / sides))) for i in range(sides)]
        m.face(f if up < 0 else f[::-1])
    m.set((ramp, t), False)
    return m.bend(lambda x, y, z: rotate((x, y, z), (0, turn, 0))) if turn else m


def cord(m, path, radius, ramp="rope", t=.5, sides=3, alternate=.0):
    part = tube(path, radius, sides).set((ramp, t), False)
    if alternate: part.slots = [(ramp, t + (alternate if (i // sides) % 2 else -alternate)) for i in range(len(part.faces))]
    return m.join(part)


def hang(a, b, sag, steps=6): return [add(mix(a, b, k / steps), (0, -4 * sag * (k / steps) * (1 - k / steps), 0)) for k in range(steps + 1)]


def wrap(m, at, radius, turns=3, size=.045, ramp="rope", t=.55, axis=(0, 1, 0), sides=5):
    """Rope wound around a post."""
    y, s = unit(axis), size * 1.9
    line = [(radius - size * .3, -s * .5)]
    for k in range(turns): line += [(radius + size, s * k), (radius - size * .1, s * (k + .5))]
    part = turned(line, sides, ramp, t, 15)
    part.slots = [(ramp, t + (.07 if (n // sides) % 2 else -.07)) for n in range(len(part.faces))]
    u, v = frame(y)
    part.bend(lambda a, b, c: add(at, add(mul(y, b), add(mul(u, a), mul(v, c)))))
    n = part.normal(part.faces[len(part.faces) // 2]); q = part.points[part.faces[len(part.faces) // 2][0]]
    if dot(n, sub(sub(q, at), mul(y, dot(sub(q, at), y)))) < 0: part.faces = [f[::-1] for f in part.faces]
    m.join(part)
    return m


def blob(radius, ramp, t=.5, seed=1, detail=1, rough=.12, squash=(1, 1, 1), light=.10):
    rng, m = random.Random(seed), icosphere(radius, detail if radius > .07 else 0)
    m.points = [mul(p, rng.uniform(1 - rough, 1 + rough)) for p in m.points]
    m.bend(lambda x, y, z: (x * squash[0], y * squash[1], z * squash[2])).set(None, False)
    m.slots = [(ramp, t + light * m.normal(f)[1]) for f in m.faces]
    return m


def boulder(radius, seed, ramp="stone", t=.5, detail=2, tall=.85, cap=""):
    """A stone with large flat faces, sunk a little into the ground."""
    rng, m = random.Random(seed), icosphere(radius, detail)
    cuts = [(unit((rng.gauss(0, 1), rng.gauss(.2, .8), rng.gauss(0, 1))), rng.uniform(.60, .86) * radius) for _ in range(12)]
    def cut(x, y, z):
        p = (x, y, z)
        for n, far in cuts:
            over = dot(p, n) - far
            if over > 0: p = sub(p, mul(n, over))
        return p[0] * 1.15, max(-.35 * radius, p[1] * tall) + .25 * radius, p[2]
    m.bend(cut).set((ramp, t), False)
    m.clean()
    m.slots = [(cap, .55) if cap and m.normal(f)[1] > .82 else (ramp, t + .14 * m.normal(f)[1]) for f in m.faces]
    return m


def sheet(S, nu, nv, thick, slot, back=None):
    """A thick cloth or leaf from S(u, v) -> point. slot is a pair or slot(i, j)."""
    m, e = Mesh(), 1e-3
    def n(u, v):
        a, b = min(u, 1 - e), min(v, 1 - e)
        p = S(a, b)
        return unit(cross(sub(S(a + e, b), p), sub(S(a, b + e), p)))
    pick = slot if callable(slot) else lambda i, j: slot
    sides = []
    for k in (.5, -.5):
        sides.append([[m.point(add(S(i / nu, j / nv), mul(n(i / nu, j / nv), k * thick))) for i in range(nu + 1)] for j in range(nv + 1)])
    A, B = sides
    for j in range(nv):
        for i in range(nu):
            q = pick(i, j)
            m.face((A[j][i], A[j][i + 1], A[j + 1][i + 1], A[j + 1][i]), q)
            m.face((B[j][i], B[j + 1][i], B[j + 1][i + 1], B[j][i + 1]), back or q)
    for i in range(nu):
        m.face((A[0][i], B[0][i], B[0][i + 1], A[0][i + 1]), pick(i, 0)); m.face((A[nv][i], A[nv][i + 1], B[nv][i + 1], B[nv][i]), pick(i, nv - 1))
    for j in range(nv):
        m.face((A[j][0], A[j + 1][0], B[j + 1][0], B[j][0]), pick(0, j)); m.face((A[j][nu], B[j][nu], B[j + 1][nu], A[j + 1][nu]), pick(nu - 1, j))
    return seal(m)


# ---- Painted pictures ------------------------------------------------------
def ellipse(cx, cy, rx, ry, n=10, turn=0.0):
    a = turn * pi / 180
    return [(cx + rx * cos(tau * k / n) * cos(a) - ry * sin(tau * k / n) * sin(a), cy + rx * cos(tau * k / n) * sin(a) + ry * sin(tau * k / n) * cos(a)) for k in range(n)]


def stroke_(points, w0, w1=None):
    """A flat brush stroke along points."""
    w1, left, right, n = w0 if w1 is None else w1, [], [], len(points)
    for i, p in enumerate(points):
        a, b = points[max(0, i - 1)], points[min(n - 1, i + 1)]
        d = hypot(b[0] - a[0], b[1] - a[1])
        nx, ny, w = -(b[1] - a[1]) / d, (b[0] - a[0]) / d, lerp(w0, w1, i / (n - 1)) / 2
        left.append((p[0] + nx * w, p[1] + ny * w)); right.append((p[0] - nx * w, p[1] - ny * w))
    return right + left[::-1]


def crab_emblem(ink="cream", paper="red"):
    """The mark of this crew: a crab in front of two crossed sabres. Fits in -1..1. Each part is (layer, outline, slot)."""
    out = []
    for side in (-1, 1):
        blade = [(side * x, y) for x, y in ((-.62, -.70), (-.20, -.30), (.24, .22), (.52, .66), (.60, .96))]
        out.append((0, stroke_(blade, .13, .05), ("cream", .80)))
        out.append((1, stroke_([(side * -.74, -.50), (side * -.50, -.76)], .10), ("gold", .6)))
        out.append((1, stroke_([(side * -.62, -.70), (side * -.78, -.88)], .13), ("gold", .45)))
        for k, (x, y, dx, dy) in enumerate(((.40, .02, .84, .10), (.42, -.12, .86, -.14), (.36, -.24, .72, -.40))):
            out.append((1, stroke_([(side * x, y), (side * (x + dx) / 2 * 1.02, (y + dy) / 2 + .10), (side * dx, dy)], .10, .05), (ink, .84)))
        out.append((1, stroke_([(side * .36, .16), (side * .60, .30), (side * .62, .46)], .12), (ink, .84)))
        claw = [(.62, .40), (.78, .50), (.84, .70), (.74, .90), (.72, .68), (.64, .62), (.56, .72), (.50, .88), (.42, .70), (.48, .50)]
        out.append((2, [(side * x, y) for x, y in claw][::side], (ink, .84)))
        out.append((1, stroke_([(side * .13, .18), (side * .15, .36)], .06), (ink, .84)))
        out.append((2, ellipse(side * .15, .40, .075, .085, 7), (ink, .92)))
        out.append((3, ellipse(side * .15, .41, .032, .042, 5), (paper, .1)))
    out.append((2, [(.50, .06), (.40, .22), (.18, .28), (-.18, .28), (-.40, .22), (-.50, .06), (-.42, -.16), (-.22, -.30), (.22, -.30), (.42, -.16)], (ink, .92)))
    out.append((3, stroke_([(-.2, -.10), (0, -.17), (.2, -.10)], .045), (paper, .1)))
    return out


def mug_picture():
    out = [(0, ellipse(0, 0, .98, .98, 12), ("teal", .30)), (1, stroke_([(.30, .22), (.62, .24), (.66, -.22), (.30, -.36)], .13), ("wood", .55)),
           (2, [(-.44, .32), (-.38, -.56), (.38, -.56), (.44, .32)], ("wood", .7))]
    for y in (.06, -.38): out.append((3, [(-.43, y), (-.42, y - .12), (.42, y - .12), (.43, y)], ("gold", .7)))
    for x, y, r in ((-.32, .40, .2), (0, .50, .25), (.32, .40, .2)): out.append((3, ellipse(x, y, r, r, 8), ("cream", .85)))
    return out


def picture(S, parts, lift=.02, step=.4, layer=.008):
    """Lay flat outlines on a surface S(x, y) -> (point, normal)."""
    m = Mesh()
    for depth, line, slot in parts:
        known = {}
        area = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(line, line[1:] + line[:1]))
        if area < 0: line = line[::-1]
        todo = [[line[k] for k in t] for t in triangles(line)]
        while todo:
            t = todo.pop()
            sides = [hypot(t[k][0] - t[(k + 1) % 3][0], t[k][1] - t[(k + 1) % 3][1]) for k in range(3)]
            k = sides.index(max(sides))
            if sides[k] > step:
                a, b, c = t[k], t[(k + 1) % 3], t[(k + 2) % 3]
                h = ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
                todo += [[a, h, c], [h, b, c]]
                continue
            ids = []
            for x, y in t:
                key = (round(x, 5), round(y, 5))
                if key not in known: p, n = S(x, y); known[key] = m.point(add(p, mul(n, lift + layer * depth)))
                ids.append(known[key])
            want = S(*t[0])[1]
            m.face(ids if dot(m.normal(ids), want) > 0 else ids[::-1], slot)
    return m


# ---- Rock from a field of distances --------------------------------------------
def nets(field, low, high, cell, seed=1, jitter=.12):
    """A closed faceted surface where field(x, y, z) changes from inside (below 0) to outside."""
    rng, m = random.Random(seed), Mesh()
    n = [max(2, ceil((b - a) / cell)) for a, b in zip(low, high)]
    at = lambda i, j, k: (low[0] + i * cell, low[1] + j * cell, low[2] + k * cell)
    v = {(i, j, k): field(*at(i, j, k)) for i in range(n[0] + 1) for j in range(n[1] + 1) for k in range(n[2] + 1)}
    corner = [(a, b, c) for a in (0, 1) for b in (0, 1) for c in (0, 1)]
    edges = [(p, q) for p in corner for q in corner if p < q and sum(abs(x - y) for x, y in zip(p, q)) == 1]
    ids = {}
    for i in range(n[0]):
        for j in range(n[1]):
            for k in range(n[2]):
                hits = []
                for p, q in edges:
                    a, b = v[i + p[0], j + p[1], k + p[2]], v[i + q[0], j + q[1], k + q[2]]
                    if (a < 0) != (b < 0): hits.append(mix(p, q, a / (a - b)))
                if hits:
                    c = [sum(h[x] for h in hits) / len(hits) + rng.uniform(-jitter, jitter) for x in range(3)]
                    ids[i, j, k] = m.point((low[0] + (i + c[0]) * cell, low[1] + (j + c[1]) * cell, low[2] + (k + c[2]) * cell))
    for (i, j, k), a in v.items():
        for axis, (di, dj, dk), ring in ((0, (1, 0, 0), ((0, 0, 0), (0, -1, 0), (0, -1, -1), (0, 0, -1))), (1, (0, 1, 0), ((0, 0, 0), (0, 0, -1), (-1, 0, -1), (-1, 0, 0))),
                                         (2, (0, 0, 1), ((0, 0, 0), (-1, 0, 0), (-1, -1, 0), (0, -1, 0)))):
            b = v.get((i + di, j + dj, k + dk))
            if b is None or (a < 0) == (b < 0): continue
            q = [ids.get((i + x, j + y, k + z)) for x, y, z in ring]
            if None in q: continue
            if a >= 0: q = q[::-1]
            p = [m.points[x] for x in q]
            if length(sub(p[0], p[2])) <= length(sub(p[1], p[3])): m.face((q[0], q[1], q[2])); m.face((q[0], q[2], q[3]))
            else: m.face((q[1], q[2], q[3])); m.face((q[1], q[3], q[0]))
    return seal(part_corners(m))


def part_corners(m):
    """Give sheets that only touch in an edge or a corner points of their own."""
    use, at = {}, {}
    for n, f in enumerate(m.faces):
        for a, b in zip(f, f[1:] + f[:1]): use.setdefault((min(a, b), max(a, b)), []).append(n)
        for a in f: at.setdefault(a, []).append(n)
    faces = [list(f) for f in m.faces]
    for v, near in at.items():
        left, groups = set(near), []
        while left:
            todo, group = [left.pop()], []
            while todo:
                n = todo.pop(); group.append(n)
                for e in ((min(v, w), max(v, w)) for w in m.faces[n] if w != v):
                    if len(use.get(e, ())) == 2:
                        for k in use[e]:
                            if k in left: left.discard(k); todo.append(k)
            groups.append(group)
        for group in groups[1:]:
            new = m.point(m.points[v])
            for n in group: faces[n] = [new if i == v else i for i in faces[n]]
    m.faces = [tuple(f) for f in faces]
    return m


def ball(p, c, r):
    """About the distance to an ellipsoid."""
    q = [(a - b) / k for a, b, k in zip(p, c, r)]
    n = sqrt(q[0] ** 2 + q[1] ** 2 + q[2] ** 2)
    return (n - 1) * min(r)


def soft(a, b, k):
    h = clamp(.5 + .5 * (b - a) / k)
    return lerp(b, a, h) - k * h * (1 - h)


# ---- Thatch ------------------------------------------------------------------
def shag(m, P, nu, tiers, rng, ramp="thatch", t=.5, thick=.13, over=.55, closed=True, ragged=.10):
    """Overlapping bundles of straw on P(u 0..1 around, v 0..1 down, lift) -> point."""
    for r in range(tiers):
        for i in range(nu):
            u0, u1 = (i + .5 * (r % 2)) / nu, (i + 1 + .5 * (r % 2)) / nu
            if not closed: u0, u1 = clamp(u0 - .5 / nu * (r % 2)), clamp(u1 - .5 / nu * (r % 2))
            if u1 - u0 < 1e-4: continue
            v0, v1 = max(0, (r - .12) / tiers), (r + 1 + over * .45) / tiers + rng.uniform(-ragged, ragged) / tiers
            g, lift = (u1 - u0) * .05, thick * rng.uniform(.8, 1.25)
            um, vm = (u0 + u1) / 2, v1 + rng.uniform(.05, .16) / tiers
            slot = (ramp, t + rng.choice((-.13, -.05, 0, .04, .11)) + .10 * (1 - r / tiers))
            open_ = () if r == tiers - 1 else (0,)
            hexa(m, [P(u0 + g, v0, 0), P(u1 - g, v0, 0), P(u1 - g * 2.5, v1, lift * .4), P(u0 + g * 2.5, v1, lift * .4)],
                 [P(u0 + g, v0, thick * .35), P(u1 - g, v0, thick * .35), P(u1 - g * 2.5, v1, lift * 1.5), P(u0 + g * 2.5, v1, lift * 1.5)], slot, (*open_, 2, 4))
            tip = Mesh()  # a pointed end
            a, b, c, d, e = (tip.point(P(u, v, l)) for u, v, l in ((u0 + g * 2.5, v1, lift * .4), (u1 - g * 2.5, v1, lift * .4), (u1 - g * 2.5, v1, lift * 1.5), (u0 + g * 2.5, v1, lift * 1.5), (um, vm, lift * .7)))
            for f in ((a, b, e), (b, c, e), (c, d, e), (d, a, e), (d, c, b, a)): tip.face(f, slot)
            seal(tip); tip.faces, tip.slots, tip.smooth = tip.faces[:-1], tip.slots[:-1], tip.smooth[:-1]
            m.join(tip)
    return m


def wall_planks(m, a, b, h, count, rng, ramp="bleached", t=.5, thick=.09, out=(0, 0, 1), y=0.0, uneven=.06, skip=None, top=None):
    """Upright boards from a to b on the ground plan. skip(u) leaves an opening as (low, high) or None. top(u) gives another height."""
    for i in range(count):
        u0, u1 = i / count, (i + 1) / count
        g, um, lean = .10 / count, (u0 + u1) / 2, rng.uniform(-.012, .012)
        hh = (top(um) if top else h) + rng.uniform(-uneven, uneven)
        gaps, spans = skip(um) if skip else None, [(0, hh)]
        if gaps: spans = [s for s in ((0, gaps[0]), (gaps[1], hh)) if s[1] - s[0] > .06]
        tone, push = t + rng.uniform(-.13, .13), rng.uniform(-.015, .02)
        for lo, hi in spans:
            low = [add(mix(a, b, u), add((0, y + lo, 0), mul(out, d + push))) for u, d in ((u0 + g, 0), (u1 - g, 0), (u1 - g, thick), (u0 + g, thick))]
            high = [add(mix(a, b, u + lean), add((0, y + hi, 0), mul(out, d + push))) for u, d in ((u0 + g * 1.6, 0), (u1 - g * 1.6, 0), (u1 - g * 1.6, thick), (u0 + g * 1.6, thick))]
            hexa(m, low, high, (ramp, tone), (0, 2))
    return m


def floor_planks(m, x0, x1, z0, z1, y, count, rng, along="x", ramp="bleached", t=.55, thick=.09, over=.06):
    """Boards laid side by side with their top near y."""
    for i in range(count):
        a, b, g = i / count, (i + 1) / count, .045 / count
        e0, e1, lift, tone, skew = rng.uniform(-over, over), rng.uniform(-over, over), rng.uniform(-.018, .012), t + rng.uniform(-.13, .13), rng.uniform(-.02, .02)
        if along == "x": c = [(x0 + e0, lerp(z0, z1, a + g) + skew), (x1 + e1, lerp(z0, z1, a + g) - skew), (x1 + e1, lerp(z0, z1, b - g) - skew), (x0 + e0, lerp(z0, z1, b - g) + skew)]
        else: c = [(lerp(x0, x1, a + g) + skew, z0 + e0), (lerp(x0, x1, b - g) + skew, z0 + e0), (lerp(x0, x1, b - g) - skew, z1 + e1), (lerp(x0, x1, a + g) - skew, z1 + e1)]
        k = .016
        mx, mz = sum(p[0] for p in c) / 4, sum(p[1] for p in c) / 4
        hexa(m, [(x, y - thick + lift, z) for x, z in c], [(x + (k if x < mx else -k), y + lift, z + (k if z < mz else -k)) for x, z in c], (ramp, tone))
    return m


# ---- The ship ------------------------------------------------------------------
LONG = 10.4


def hull_rail(t):
    return 1.62 + .55 * (2 * t - 1) ** 2 + (1.05 if t < .30 else 0) + (.50 if t > .78 else 0)


def hull_at(t, v, side, step=None):
    """A point of the hull: t from stern to bow, v from the keel to the rail."""
    top = hull_rail(t if step is None else step)
    w = (1.30 + .52 * sin(pi * clamp((t + .06) / .92)) ** .9) * (1 - smoothstep(.66, 1.0, t) ** 1.7 * .97)
    k = v * (top + .95) - .95
    q = clamp((k + .95) / 2.2)
    shape = .30 + .74 * sin(pi / 2 * q) ** .8 - .13 * smoothstep(1.2, 3.0, k)
    z = LONG * (t - .5) + 1.15 * smoothstep(.70, 1.0, t) * clamp((k + .95) / 3) ** 1.1 - .42 * smoothstep(.25, 0, t) * clamp((k + .5) / 3)
    return side * w * shape, k, z


def sail(w0, w1, h, belly, seed, emblem=False, cols=7, rows=4):
    """A square sail that hangs from its yard at y = 0 and fills along +Z."""
    rng = random.Random(seed)
    def S(u, v):
        w = lerp(w0, w1, v) / 2
        x = (2 * u - 1) * w * (1 - .05 * sin(pi * v))
        return x, -h * v + .22 * sin(pi * u) * v ** 3, belly * sin(pi * min(1, v * .93 + .03)) ** .8 * (.25 + .75 * sin(pi * (.06 + .88 * u)) ** .8)
    tones = [rng.uniform(-.09, .09) for _ in range(cols)]
    m = sheet(S, cols, rows, .06, lambda i, j: ("red", .60 + tones[i] + .10 * (1 - j / rows)), None)
    def on(x, y, cx=.5, cy=.5, size=1.0):
        u, v, e = cx + x * size / lerp(w0, w1, cy), cy - y * size / h, .01
        p = S(clamp(u), clamp(v))
        n = unit(cross(sub(S(u + e, v), S(u - e, v)), sub(S(u, v - e), S(u, v + e))))
        return p, n if n[2] > 0 else mul(n, -1)
    if emblem: m.join(picture(lambda x, y: on(x, y, .5, .50, h * .40), crab_emblem(), .085, .42))
    spots = ((.17, .24, .34, "cream"), (.84, .72, .40, "pink"), (.80, .20, .26, "gold")) if emblem else [(rng.uniform(.18, .82), y, rng.uniform(.24, .40), c) for y, c in zip((.22, .52, .78), rng.sample(("cream", "teal", "gold", "red", "cream"), 3))]
    for k, (cx, cy, size, ramp) in enumerate(spots):  # patches with stitches, on both sides
        a = rng.uniform(-.25, .25)
        turn = lambda x, y: (x * cos(a) - y * sin(a), x * sin(a) + y * cos(a))
        square = [turn(x, y) for x, y in ((-1, -.8), (.92, -.9), (1, .82), (-.9, .9))]
        parts = [(0, square, (ramp, .52))]
        for i in range(4):
            p, q = square[i], square[(i + 1) % 4]
            for g in (.25, .5, .75):
                c = (lerp(p[0], q[0], g), lerp(p[1], q[1], g))
                if g == .5 or i % 2 == 0: parts.append((1, stroke_([(c[0] * .82, c[1] * .82), (c[0] * 1.16, c[1] * 1.16)], .10), ("cream", .9) if ramp != "cream" else ("red", .25)))
        m.join(picture(lambda x, y: on(x, y, cx, cy, size), parts, .07, .8))
    return m


def rolled_yard(m, at, w, r=.10):
    """A yard with rope loops that hold the sail."""
    a, b = add(at, (-w / 2, 0, 0)), add(at, (w / 2, 0, 0))
    bar(m, at, a, r * 2, ramp="wood", t=.62, end=.55); bar(m, at, b, r * 2, ramp="wood", t=.62, end=.55)
    for k in range(6):
        x = (k / 5 - .5) * w * .86
        m.join(box(.055, 2 * r + .10, 2 * r + .07).set(("cream", .55), False), add(at, (x, -r - .08, 0)))


def pirate_flag(w, h, wave, seed=1, cols=6):
    """A flag that flies along +X from its pole, with the crab of the crew on both sides."""
    def S(u, v): return u * w, -v * h * (1 - .10 * u) - .10 * h * sin(u * 3.0), wave * sin(u * 6.4 + .5 + v * .7) * u ** .7
    m = sheet(S, cols, 3, .035, lambda i, j: ("navy", .30 + (.10 if (i + seed) % 3 == 0 else 0) + .04 * j))
    def on(x, y, flip=1):
        u, v, e = clamp(.48 + x * .40 * h / w), clamp(.5 - y * .42), .01
        n = unit(cross(sub(S(u + e, v), S(u - e, v)), sub(S(u, v - e), S(u, v + e))))
        return S(u, v), mul(n if n[2] > 0 else mul(n, -1), flip)
    mark = crab_emblem("pink", "navy")
    m.join(picture(on, mark, .055, .60, .010)).join(picture(lambda x, y: on(x, y, -1), mark, .055, .60, .010))
    return m


def cannon_barrel(m, at, turn, scale=1.0, elevate=0.0, sides=9):
    """A muzzle that points along +Z before the turn."""
    p = [(0, -.10), (.07, -.09), (.09, -.03), (.05, .02), (.19, .05), (.21, .12), (.19, .18), (.17, .50), (.19, .52), (.19, .58), (.155, .60), (.13, 1.02), (.18, 1.08), (.18, 1.18), (.12, 1.20), (.10, 1.18), (.085, .98), (0, .98)]
    part = turned(p, sides, "iron", .46)
    part.slots = [("iron", .08) if sum(part.points[i][1] for i in f) / len(f) > .97 and hypot(*[sum(part.points[i][k] for i in f) / len(f) for k in (0, 2)]) < .11 else q for f, q in zip(part.faces, part.slots)]
    part.bend(lambda x, y, z: rotate((x, y, z), (90 - elevate, 0, 0)))
    return m.join(part, at, (0, turn, 0), scale)


def ship():
    """The bow looks along +Z. Y = 0 is the waterline and the pivot."""
    rng, m = random.Random(4), Mesh()
    stations = [(0, None), (.10, None), (.20, None), (.2999, None), (.30, .31), (.42, None), (.54, None), (.66, None), (.78, .77), (.7801, None), (.86, None), (.94, None), (1.0, None)]
    rows = 9
    band = lambda j, k: ("cream", .52) if j == 6 else ("teal", .40) if j == 7 else ("hull", (.22, .34, .46, .40, .52, .46, .5, .5, .58)[j] + ((k * 7 + j * 5) % 4 - 1.5) * .035)
    for side in (-1, 1):
        for k, ((a, sa), (b, sb)) in enumerate(zip(stations, stations[1:])):
            if b - a < .001: continue
            for j in range(rows):
                v0, v1 = j / rows, (j + 1) / rows
                def edge(t, st, v, outward):
                    x, y, z = hull_at(t, v, side, st)
                    return x + side * outward, y, z
                lip, narrow = .055, 0
                p = [edge(a, sa, v0, lip), edge(b, sb, v0, lip), edge(b, sb, v1, narrow), edge(a, sa, v1, narrow)]
                q = [edge(a, sa, v0, -.13), edge(b, sb, v0, -.13), edge(b, sb, v1, -.13), edge(a, sa, v1, -.13)]
                hexa(m, q, p, band(j, k), (3, 4, 5) if j > 5 else (0, 3, 4, 5))
    # The stern, with a row of warm windows.
    for j in range(rows):
        l0, r0, r1, l1 = hull_at(0, j / rows, -1), hull_at(0, j / rows, 1), hull_at(0, (j + 1) / rows, 1), hull_at(0, (j + 1) / rows, -1)
        hexa(m, [add(p, (0, 0, .12)) for p in (l0, r0, r1, l1)], [add(p, (0, 0, -.04 - .03 * (j % 2))) for p in (l0, r0, r1, l1)], band(j, 1))
    z_back = hull_at(0, .72, 1)[2] - .10
    for x in (-.72, 0, .72):
        m.join(chunk(.56, .74, .10, "gold", .62, .03), (x, 1.62, z_back)); m.join(chunk(.40, .56, .06, "glow", .6, 0), (x, 1.71, z_back - .06))
        m.join(chunk(.05, .56, .05, "gold", .5, 0), (x, 1.71, z_back - .09))
    m.join(chunk(2.6, .12, .30, "gold", .6, .04), (0, 1.46, z_back - .02)); m.join(chunk(2.5, .14, .34, "gold", .66, .04), (0, 2.46, z_back - .04))
    bar(m, (0, -.9, z_back + .1), (0, 1.35, z_back - .10), .16, .55, "wood", .35, (0, 0, 1))  # the rudder
    # Rails, in chunky lengths with a gentle curve.
    for side in (-1, 1):
        for (a, sa), (b, sb) in zip(stations, stations[1:]):
            if b - a < .001:
                p, q = hull_at(a, 1, side, sa), hull_at(b, 1, side, sb)
                bar(m, add(p, (-side * .04, .04, 0)), add(q, (-side * .04, .04, 0)), .20, .20, "gold", .52, bevel=0); continue
            p, q = hull_at(a, 1, side, sa), hull_at(b, 1, side, sb)
            bar(m, add(p, (-side * .04, .06, -.01)), add(q, (-side * .04, .06, .01)), .27, .15, "gold", .60, (0, 1, 0), bevel=0)
    # Decks.
    def deck(t0, t1, y, n, count):
        for k in range(n):
            a, b = lerp(t0, t1, k / n), lerp(t0, t1, (k + 1) / n)
            v = lambda t: (y + .95) / (hull_rail(t) + .95)
            (xa, _, za), (xb, _, zb) = hull_at(a, v(a), 1), hull_at(b, v(b), 1)
            xa, xb = max(.02, xa - .10), max(.02, xb - .10)
            for i in range(count):
                u0, u1 = 2 * i / count - 1, 2 * (i + 1) / count - 1
                c = [(u0 * xa, za), (u1 * xa, za), (u1 * xb, zb), (u0 * xb, zb)]
                hexa(m, [(x, y - .08, z) for x, z in c], [(x * .996, y, z) for x, z in c], ("bleached", .48 + ((i * 3 + k * 5) % 5 - 2) * .05), (0, 2, 3, 4, 5))
    deck(.02, .30, 2.05, 3, 7); deck(.30, .78, 1.05, 4, 7); deck(.78, .97, 1.62, 3, 5)
    for t, y0, y1, side in ((.30, 1.0, 2.05, 1), (.78, 1.0, 1.62, -1)):  # bulkheads
        x, _, z = hull_at(t, .75, 1, .31 if t < .5 else .77)
        wall_planks(m, (-x + .1, y0, z), (x - .1, y0, z), y1 - y0, 9, rng, "wood", .48, .07, (0, 0, side), uneven=0)
        m.join(chunk(2 * x - .1, .12, .20, "gold", .56, .03), (0, y1 - .04, z + side * .03))
    z = hull_at(.30, .5, 1)[2]
    m.join(chunk(.72, .94, .09, "teal", .46, .03), (0, 1.05, z + .10)); m.join(blob(.05, "gold", .7, 1, 0), (.22, 1.5, z + .17))
    for x in (-1.0, 1.0):  # stairs and rail posts of the quarterdeck
        for k in range(4): m.join(chunk(.44, .10, .26, "bleached", .6, .02), (x, 1.22 + .24 * k, z + .80 - .20 * k))
    for i in range(6):
        x = lerp(-1.35, 1.35, i / 5)
        bar(m, (x, 2.05, z - .04), (x, 2.47, z - .04), .09, ramp="gold", t=.5)
    bar(m, (-1.45, 2.51, z - .04), (1.45, 2.51, z - .04), .13, .10, "gold", .62, (0, 1, 0))
    # The wheel.
    wz = z - .75
    m.join(chunk(.24, .72, .20, "wood", .5, .04, .8), (0, 2.05, wz - .12))
    ring = [(.36 * cos(tau * i / 10), 2.74 + .36 * sin(tau * i / 10), wz + .04) for i in range(10)]
    m.join(tube(ring, .045, 5, closed=True).set(("wood", .72), False)); m.join(blob(.09, "gold", .6, 2, 0), (0, 2.74, wz + .05))
    for i in range(4):
        a = pi * i / 4 + .2
        bar(m, (-.50 * cos(a), 2.74 - .50 * sin(a), wz + .04), (.50 * cos(a), 2.74 + .50 * sin(a), wz + .04), .05, ramp="wood", t=.6)
    # Ports with their lids up.
    for side in (-1, 1):
        for t in (.36, .46, .56, .66):
            x, y, zz = hull_at(t, .68, side)
            xf, _, zf = hull_at(t + .03, .68, side)
            turn = atan2(-(zf - zz) * 0 + side, 0) * 180 / pi + atan2(-(xf - x), zf - zz) * 180 / pi
            face = Mesh()
            face.join(chunk(.62, .60, .10, "gold", .56, .04), (0, -.30, .02)); face.join(chunk(.44, .42, .06, "hull", .02, 0), (0, -.21, .06))
            face.join(chunk(.56, .46, .07, "red", .50, .03), (0, .27, .10), (62, 0, 0)); face.join(turned([(.12, 0), (.11, .34), (.16, .38), (.16, .49), (.08, .49), (0, .40)], 6, "iron", .5), (0, .0, .0), (90, 0, 0))
            m.join(face, (x + side * .02, y, zz), (0, turn, 0))
        for k, t in enumerate((.09, .17, .25)):  # cabin windows
            x, y, zz = hull_at(t, .77, side)
            m.join(chunk(.14, .58, .48, "wood", .62, 0), (x + side * .05, y - .24, zz)); m.join(chunk(.06, .44, .34, "glow", .35, 0), (x + side * .11, y - .17, zz)); m.join(chunk(.06, .44, .05, "wood", .5, 0), (x + side * .13, y - .17, zz)); m.join(chunk(.06, .05, .34, "wood", .5, 0), (x + side * .13, y + .03, zz))
    # The bow: stem, bowsprit and a golden sea horse.
    stem = [hull_at(1, v, 1) for v in (0, .25, .5, .75, 1.0)]
    for p, q in zip(stem, stem[1:]): bar(m, (0, p[1], p[2] + .02), (0, q[1] + .02, q[2] + .02), .22, .30, "wood", .42, (0, 0, 1))
    tip = stem[-1]
    bar(m, (0, tip[1] - .30, tip[2] - 1.5), (0, tip[1] + .95, tip[2] + 2.15), .25, ramp="wood", t=.60, end=.5)
    neck = [(0, tip[1] - .75, tip[2] + .10), (0, tip[1] - .50, tip[2] + .42), (0, tip[1] - .12, tip[2] + .52), (0, tip[1] + .16, tip[2] + .62)]
    m.join(tube(neck, [.20, .19, .15, .15], 6).set(("gold", .55), False)); bar(m, neck[-1], add(neck[-1], (0, -.13, .42)), .20, ramp="gold", t=.66, end=.5)
    for k in range(4): m.join(chunk(.05, .20, .17, "gold", .75, .02, .4), (0, neck[0][1] + .30 * k + .10, neck[0][2] + .02 + .11 * k), (-30, 0, 0))
    # Masts and sails.
    for z, h, r, foot, sails in ((-.55, 10.6, .22, 1.0, ((8.9, 3.7, 2.4, 2.9, .62), (5.95, 5.2, 4.5, 3.25, .98))), (2.75, 9.0, .19, 1.0, ((7.7, 3.1, 2.1, 2.3, .5), (5.45, 4.3, 3.8, 2.75, .80)))):
        m.join(turned([(r * 1.35, 0), (r * 1.35, .25), (r, .3), (r * .55, h - foot), (0, h - foot)], 7, "wood", .56), (0, foot, z))
        for y in (2.6, 3.0, 7.0): wrap(m, (0, y, z), r * lerp(1, .55, y / h) + .02, 2, .04, "iron", .35)
        for n, (y, w1, _, long, belly) in enumerate(sails):
            rolled_yard(m, (0, y, z + r + .10), w1 + .6)
            low = sails[n + 1][1] * .94 if n + 1 < len(sails) else w1 * 1.02
            m.join(sail(w1, low if n else sails[n + 1][1] * .80, long - .28, belly, int(z * 10) + n, n == 1 and z < 0), (0, y - .10, z + r + .10))
        m.join(blob(.14, "gold", .65, 3, 0, .02), (0, h + .06, z))
        # Shrouds with rope steps.
        for side in (-1, 1):
            top = (side * .10, h * .66, z - .05)
            t = (z - .6) / LONG + .5
            x, y, _ = hull_at(t, 1, side)
            m.join(chunk(.30, .10, 1.35, "wood", .5, .03), (x + side * .08, y - .28, z - .62))
            feet = [(x + side * .14, y - .18, z - .62 + d) for d in (-.55, 0, .55)]
            for f in feet: cord(m, [f, top], .030, "rope", .35, 3)
            for k in range(1, 7):
                q = k / 8.5
                cord(m, [mix(feet[0], top, q), mix(feet[2], top, q)], .022, "rope", .5, 3)
    m.join(turned([(0, 0), (.36, 0), (.50, .10), (.56, .50), (.60, .52), (.60, .60), (.50, .60), (.44, .14), (0, .14)], 9, "wood", .58), (0, 8.98, -.55))  # the lookout
    jib = lambda u, v: add(mix(mix((0, 7.6, 3.05), (0, tip[1] + .85, tip[2] + 1.95), v), mix((0, 7.6, 3.05), (0, 3.0, 4.25), v), u), (.42 * sin(pi * u * .9) * sin(pi * v * .92), 0, 0))
    m.join(sheet(lambda u, v: jib(u, .02 + .98 * v), 4, 6, .05, lambda i, j: (("cream", .62) if j % 2 else ("red", .62)) if j < 5 else ("cream", .5)))
    cord(m, [(0, 9.0, 2.75), (0, tip[1] + .95, tip[2] + 2.15)], .03, "rope", .4, 4); cord(m, [(0, 10.4, -.55), (0, 8.8, 2.75)], .025, "rope", .4, 3); cord(m, [(0, 10.3, -.55), (0, 2.9, -5.3)], .025, "rope", .4, 3)
    # A small mast at the stern with a slanted sail.
    bar(m, (0, 2.0, -3.9), (0, 7.1, -4.1), .26, ramp="wood", t=.56, end=.5); bar(m, (0, 4.1, -2.75), (0, 7.5, -5.0), .14, ramp="wood", t=.6, end=.6)
    lateen = lambda u, v: add(mix((0, 4.1, -2.75), (0, 7.4, -4.95), u), add(mul((0, lerp(-.75, -4.0, u), lerp(-.35, -.30, u)), v), (.40 * sin(pi * u) * sin(pi * v * .8), 0, 0)))
    m.join(sheet(lateen, 6, 5, .05, lambda i, j: ("red", .54 + (.10 if i % 2 else 0))))
    bar(m, (0, 10.4, -.55), (0, 12.05, -.55), .09, ramp="wood", t=.6, end=.7)
    bar(m, (0, 2.6, -5.35), (0, 3.66, -5.55), .10, ramp="iron", t=.4)
    return m


# ---- Props ---------------------------------------------------------------------
def barrel(filled=""):
    m, sides, h = Mesh(), 10, .92
    r = lambda y: .29 + .095 * sin(pi * y / h)
    for i in range(sides):
        a0, a1 = tau * (i + .04) / sides, tau * (i + .96) / sides
        for k in range(3):
            y0, y1 = h * k / 3, h * (k + 1) / 3
            c = lambda a, y, d: ((r(y) - d) * cos(a), y, (r(y) - d) * sin(a))
            hexa(m, [c(a0, y0, 0), c(a1, y0, 0), c(a1, y1, 0), c(a0, y1, 0)], [c(a0, y0, .05), c(a1, y0, .05), c(a1, y1, .05), c(a0, y1, .05)], ("wood", .56 + (-.10, .05, -.02, .09, 0)[i % 5]), (1, 2, 4))
    for y, w in ((.10, .08), (.27, .07), (.62, .07), (.78, .08)): m.join(turned([(r(y) + .001, y), (r(y) + .028, y), (r(y + w) + .028, y + w), (r(y + w) + .001, y + w)], sides, "iron", .5, 9))
    m.join(turned([(0, .80), (.27, .80), (.27, .84), (0, .84)], sides, filled or "bleached", .55))
    if filled:
        rng = random.Random(3)
        for i in range(12): m.join(blob(.085, filled, .65, i, 0), (.17 * cos(i * 2.4) * (i % 4) / 2.2, .90 + .04 * (3 - i % 4), .17 * sin(i * 2.4) * (i % 4) / 2.2))
    return m


def crate(seed=1):
    rng, m, s = random.Random(seed), Mesh(), .78
    m.join(chunk(s - .10, s - .08, s - .10, "wood", .30, 0), (0, .04, 0))
    for turn in (0, 90, 180, 270):
        side = Mesh()
        for k in range(4): side.join(chunk(s * .84, s * .20, .06, "bleached", .54 + rng.uniform(-.13, .13), .015), (0, .06 + k * s * .225, s / 2 - .05))
        bar(side, (-s * .34, .12, s / 2 + .005), (s * .34, s - .12, s / 2 + .005), .10, .05, "wood", .60)
        m.join(side, (0, 0, 0), (0, turn, 0))
    for x in (-1, 1):
        for z in (-1, 1): m.join(chunk(.13, s, .13, "wood", .52, .03), (x * (s / 2 - .035), 0, z * (s / 2 - .035)))
    for x in (-1, 1): bar(m, (x * (s / 2 - .03), s - .02, -s / 2), (x * (s / 2 - .03), s - .02, s / 2), .13, .11, "wood", .60, (0, 1, 0)); bar(m, (-s / 2, s - .03, x * (s / 2 - .03)), (s / 2, s - .03, x * (s / 2 - .03)), .11, .09, "wood", .56, (0, 1, 0))
    floor_planks(m, -s / 2 + .06, s / 2 - .06, -s / 2 + .06, s / 2 - .06, s, 4, rng, over=0, thick=.05)
    return m


def rope_coil():
    m, path = Mesh(), []
    for k in range(4 * 8 + 1):
        a, turn = tau * k / 8, k / 8
        path.append(((.32 - .015 * turn) * cos(a), .07 + .115 * turn, (.32 - .015 * turn) * sin(a)))
    path += [(.33, .42, .25), (.42, .16, .42), (.58, .06, .50), (.78, .06, .40), (.95, .06, .55)]
    return cord(m, path, .066, "rope", .52, 5, .07)


def anchor():
    """Leans on nothing: it stands with its arms in the sand."""
    m = Mesh()
    bar(m, (0, .12, 0), (0, 1.55, 0), .15, ramp="iron", t=.5, end=.75)
    for s in (-1, 1):
        arm = [(0, .14, 0), (s * .28, .16, 0), (s * .52, .34, 0), (s * .64, .62, 0)]
        for p, q, w in zip(arm, arm[1:], (.17, .15, .12)): bar(m, p, q, w, ramp="iron", t=.5, end=.85)
        fluke = Mesh()
        ids = [fluke.point(p) for p in ((s * .74, .92, 0), (s * .44, .60, .02), (s * .82, .52, .02), (s * .62, .62, .10), (s * .62, .62, -.10))]
        for f in ((0, 1, 3), (0, 3, 2), (0, 4, 1), (0, 2, 4), (1, 4, 3), (2, 3, 4)): fluke.face([ids[i] for i in f], ("iron", .58))
        m.join(seal(fluke))
    bar(m, (-.44, 1.28, 0), (.44, 1.28, 0), .13, ramp="wood", t=.55); wrap(m, (0, 1.17, 0), .10, 3, .035)
    ring = [(.15 * cos(tau * i / 8), 1.70 + .15 * sin(tau * i / 8), 0) for i in range(8)]
    m.join(tube(ring, .035, 5, closed=True).set(("iron", .62), False))
    cord(m, [(.10, 1.60, 0), (.26, 1.30, .14), (.30, .70, .22), (.42, .20, .34), (.75, .05, .52), (1.1, .05, .45), (1.35, .05, .7)], .045, "rope", .5, 5, .07)
    return m


def lantern_head():
    """Hangs from its ring or stands on its foot."""
    m = turned([(0, 0), (.17, 0), (.17, .05), (.12, .08), (0, .08)], 6, "iron", .42)
    m.join(turned([(0, .08), (.105, .08), (.125, .20), (.105, .33), (0, .33)], 6, "glow", .55))
    for i in range(6):
        a = tau * i / 6
        bar(m, (.135 * cos(a), .06, .135 * sin(a)), (.135 * cos(a), .35, .135 * sin(a)), .028, ramp="iron", t=.5)
    m.join(turned([(0, .33), (.19, .33), (.17, .38), (.06, .47), (.045, .52), (0, .52)], 6, "iron", .52))
    ring = [(.06 * cos(tau * i / 6), .56 + .06 * sin(tau * i / 6), 0) for i in range(6)]
    return m.join(tube(ring, .014, 3, closed=True).set(("iron", .6), False))


def lantern_post():
    m = Mesh()
    bar(m, (0, -.15, 0), (.05, 2.15, 0), .17, ramp="bleached", t=.45, end=.75, bow=.03, steps=3); bar(m, (.02, 1.95, 0), (.62, 2.18, 0), .10, ramp="bleached", t=.5, end=.8)
    bar(m, (.04, 1.62, 0), (.36, 2.06, 0), .07, ramp="bleached", t=.4); wrap(m, (.04, 1.88, 0), .10, 4, .035)
    cord(m, [(.54, 2.14, 0), (.54, 1.98, 0)], .02)
    return m


def cannon():
    m = Mesh()
    for s in (-1, 1):  # a stepped carriage
        for k, (z0, z1, h) in enumerate(((-.62, -.30, .30), (-.30, .02, .40), (.02, .56, .50))): m.join(chunk(.12, h, z1 - z0 + .01, "wood", .50 + .05 * k, .03), (s * .23, .16, (z0 + z1) / 2))
        for z in (-.42, .36):
            wheel = turned([(0, 0), (.17, 0), (.19, .03), (.19, .09), (.17, .12), (0, .12)], 9, "wood", .62)
            m.join(wheel, (s * .30, .19, z), (0, 0, -90 * s)); m.join(turned([(0, 0), (.06, 0), (.05, .05), (0, .05)], 6, "iron", .5), (s * .42, .19, z), (0, 0, -90 * s))
    for z in (-.42, .36): bar(m, (-.30, .19, z), (.30, .19, z), .11, ramp="wood", t=.4)
    m.join(chunk(.40, .10, .95, "wood", .42, .02), (0, .22, -.02)); m.join(chunk(.24, .16, .20, "wood", .6, .03, .8), (0, .32, -.44))
    bar(m, (-.32, .68, .14), (.32, .68, .14), .11, ramp="iron", t=.5)
    cannon_barrel(m, (0, .62, -.52), 0, 1.12, 5, 10)
    cord(m, [(-.30, .45, -.4), (-.52, .10, -.7), (-.35, .04, -1.1), (.1, .04, -1.15)], .035, "rope", .5, 4, .07)
    return m


def cannonballs():
    m, r = Mesh(), .135
    m.join(chunk(.92, .06, .92, "bleached", .5, .02))
    for layer, n in enumerate((3, 2, 1)):
        for i in range(n):
            for k in range(n): m.join(turned([(0, -r), (r * .75, -r * .66), (r, 0), (r * .75, r * .66), (0, r)], 7, "iron", .44 + .05 * ((i + k) % 2)), ((i - (n - 1) / 2) * r * 2.02, .06 + r + layer * r * 1.42, (k - (n - 1) / 2) * r * 2.02))
    return m


def coin(m, at, rng, r=.064, tilt=None):
    part = turned([(r, 0), (r, .018), (0, .018)], 6, "gold", .70 + rng.uniform(-.14, .22))
    a = tilt if tilt is not None else rng.uniform(-28, 28)
    return m.join(part, at, (a, rng.uniform(0, 360), rng.uniform(-20, 20) if tilt is None else 0))


def gem(m, at, r, ramp, rng, rot=None):
    n, part = 6, Mesh()
    top, mid = [part.point((r * .6 * cos(tau * i / n), r * .42, r * .6 * sin(tau * i / n))) for i in range(n)], [part.point((r * cos(tau * (i + .5) / n), .08 * r, r * sin(tau * (i + .5) / n))) for i in range(n)]
    low = part.point((0, -r * .9, 0))
    part.face(top, (ramp, .85))
    for i in range(n):
        j = (i + 1) % n
        part.face((top[i], mid[i], top[j]), (ramp, .30 + .45 * (i % 3) / 2)); part.face((mid[i], mid[j], top[j]), (ramp, .72 - .4 * (i % 2))); part.face((low, mid[j], mid[i]), (ramp, .3 + .12 * (i % 3)))
    return m.join(seal(part), at, rot or (rng.uniform(-35, 35), rng.uniform(0, 360), rng.uniform(-35, 35)))


def treasure_chest():
    """Open, full and spilling over its front, which looks along +Z."""
    rng, m = random.Random(8), Mesh()
    w, d, h = 1.18, .74, .58
    for z, o in ((d / 2, 1), (-d / 2, -1)):
        for k in range(3): m.join(chunk(w, h / 3 - .008, .08, "wood", .50 + rng.uniform(-.08, .1), .02), (0, h * k / 3, z))
    for x in (-w / 2, w / 2):
        for k in range(3): m.join(chunk(.08, h / 3 - .008, d, "wood", .46 + rng.uniform(-.08, .1), .02), (x, h * k / 3, 0))
    m.join(chunk(w, .06, d, "wood", .3, 0))
    for x in (-w / 2, -.24, .24, w / 2):  # bands
        m.join(chunk(.11, h + .02, .05, "gold", .58, .02), (x, 0, d / 2 + .045)); m.join(chunk(.11, h + .02, .05, "gold", .5, .02), (x, 0, -d / 2 - .045))
        for y in (.12, .46): m.join(blob(.03, "gold", .8, 1, 0), (x, y, d / 2 + .075))
    for x in (-1, 1):
        for z in (-1, 1): m.join(chunk(.06, h + .02, .11, "gold", .55, .02), (x * (w / 2 + .03), 0, z * d / 2))
    m.join(chunk(w + .10, .07, .10, "gold", .62, .02), (0, h - .03, d / 2 + .01)); m.join(chunk(.24, .26, .07, "gold", .72, .04), (0, h - .22, d / 2 + .08)); m.join(chunk(.05, .10, .03, "hull", .05, 0), (0, h - .14, d / 2 + .115))
    lid, n = Mesh(), 6  # a round lid, hinged at the back
    for i in range(n):
        a0, a1 = pi * i / n, pi * (i + 1) / n
        c = lambda a, r: (-cos(a) * (d / 2 + .04) * r + d / 2, sin(a) * .36 * r)
        for x0, x1, slot, r1 in ((-w / 2, w / 2, ("wood", .52 + rng.uniform(-.08, .1)), 1.0), *((x - .055, x + .055, ("gold", .58), 1.10) for x in (-w / 2 + .03, -.24, .24, w / 2 - .03))):
            low_r = .84 if slot[0] == "wood" else 1.01
            quad = [(c(a, r)[1], c(a, r)[0]) for a, r in ((a0, low_r), (a1, low_r), (a1, r1), (a0, r1))]
            hexa(lid, [(x0, y, z) for y, z in quad], [(x1, y, z) for y, z in quad], slot)
    for x in (-w / 2 + .03, w / 2 - .03):
        fan = Mesh(); pts = [(-cos(pi * i / n) * (d / 2) + d / 2, sin(pi * i / n) * .33) for i in range(n + 1)]
        a, b = [fan.point((x - .02, y, z)) for z, y in pts], [fan.point((x + .02, y, z)) for z, y in pts]
        fan.face(a, ("wood", .4)); fan.face(b[::-1], ("wood", .4))
        for i in range(n + 1): fan.face((a[i], b[i], b[(i + 1) % (n + 1)], a[(i + 1) % (n + 1)]), ("wood", .4))
        lid.join(seal(fan))
    m.join(lid, (0, h + .03, -d / 2), (-68, 0, 0))
    heap = blob(.5, "gold", .66, 5, 1, .06, (1.02, .42, .62)); m.join(heap, (0, h - .06, 0))
    for i in range(26):
        a, q = rng.uniform(0, tau), sqrt(rng.random())
        x, z = .48 * q * cos(a), .29 * q * sin(a)
        coin(m, (x, h - .06 + .225 * sqrt(max(0, 1 - (x / .54) ** 2 - (z / .33) ** 2)), z), rng)
    for i in range(18):  # spilled in front
        x, z = rng.gauss(.10, .32), d / 2 + .16 + abs(rng.gauss(0, .24))
        coin(m, (x, .015 + rng.choice((0, 0, .02)), z), rng, .066, rng.uniform(-9, 9))
    for i, (x, y, z, r, ramp) in enumerate(((-.26, h + .15, .10, .115, "red"), (.20, h + .17, .12, .10, "green"), (.40, h + .06, -.02, .08, "blue"), (-.04, h + .20, -.08, .09, "blue"), (-.44, h + .05, .12, .07, "green"),
                                             (.42, .07, d / 2 + .34, .105, "blue"), (-.36, .06, d / 2 + .28, .09, "red"), (.12, .06, d / 2 + .56, .075, "green"), (-.10, .05, d / 2 + .42, .06, "pink"))): gem(m, (x, y, z), r, ramp, rng)
    crown = turned([(.125, 0), (.14, 0), (.15, .10), (.135, .10)], 8, "gold", .75)
    for i in range(8): crown.join(chunk(.055, .11, .02, "gold", .8, 0, .15), (.142 * cos(tau * i / 8), .09, .142 * sin(tau * i / 8)), (0, 90 - 45 * i, 0))
    m.join(crown, (.10, h + .17, -.02), (18, 0, -14))
    cord(m, [(-.50, h + .08, .20), (-.52, h + .03, d / 2 + .08), (-.50, .36, d / 2 + .11), (-.42, .16, d / 2 + .12), (-.52, .04, d / 2 + .26)], .001, "white", .7, 3)
    for k in range(13):  # a string of pearls over the edge
        line = [(-.50, h + .08, .20), (-.51, h + .055, d / 2 + .06), (-.50, .36, d / 2 + .13), (-.46, .10, d / 2 + .15), (-.58, .035, d / 2 + .30)]
        q = k / 12 * 4; i = min(3, int(q)); m.join(blob(.032, "white", .62, k, 0, 0), mix(line[i], line[i + 1], q - i))
    return m


def flag_pole():
    m = Mesh()
    bar(m, (0, -.2, 0), (.04, 4.1, 0), .15, ramp="bleached", t=.5, end=.65, bow=.05, steps=4); wrap(m, (.03, 3.80, 0), .07, 2, .03); wrap(m, (.03, 2.72, 0), .075, 2, .03)
    m.join(blob(.11, "gold", .65, 2, 1, .02), (.04, 4.16, 0))
    for k in range(3):
        a = tau * k / 3
        m.join(boulder(.22 + .03 * (k % 3), k + 3, "stone", .45, 1), (.24 * cos(a), -.04, .24 * sin(a)))
    return m


def rowboat():
    """The bow looks along +Z. Y = 0 is the waterline."""
    m, n, rows = Mesh(), 8, 4
    def at(t, v, side, r=1.0):
        w = .66 * (sin(pi * clamp(.16 + .84 * t)) ** .62 if t < 1 else 0) * (1 if t < 1 else 0)
        y = -.22 + v * (.66 + .30 * abs(2 * t - 1) ** 2.2)
        return side * (w * (.42 + .62 * v ** .55) * r + .02), y, 2.7 * (t - .5) + .22 * v * smoothstep(.6, 1, t)
    for side in (-1, 1):
        for k in range(n):
            a, b = k / n, (k + 1) / n
            for j in range(rows):
                p = [at(a, j / rows, side), at(b, j / rows, side), at(b, (j + 1) / rows, side), at(a, (j + 1) / rows, side)]
                outer = [(x + side * (.045 if i < 2 else .01), y, z) for i, (x, y, z) in enumerate(p)]
                hexa(m, [(x - side * .045, y, z) for x, y, z in p], outer, ("teal", .50) if j == 3 else ("cream", .5) if j == 2 else ("wood", .48 + .06 * ((k + j) % 2)))
            bar(m, add(at(a, 1, side), (0, .03, 0)), add(at(b, 1, side), (0, .03, 0)), .12, .08, "wood", .66, (0, 1, 0))
    for k in range(n - 1):
        a, b = k / n + .02, (k + 1) / n + .02
        hexa(m, [(-at(a, .12, 1)[0], -.16, at(a, 0, 1)[2]), (at(a, .12, 1)[0], -.16, at(a, 0, 1)[2]), (at(b, .12, 1)[0], -.16, at(b, 0, 1)[2]), (-at(b, .12, 1)[0], -.16, at(b, 0, 1)[2])],
             [(-at(a, .3, 1)[0], -.09, at(a, 0, 1)[2]), (at(a, .3, 1)[0], -.09, at(a, 0, 1)[2]), (at(b, .3, 1)[0], -.09, at(b, 0, 1)[2]), (-at(b, .3, 1)[0], -.09, at(b, 0, 1)[2])], ("wood", .42 + .05 * (k % 2)))
    w = at(0, 1, 1)[0]
    hexa(m, [(-w * .5, -.2, -1.36), (w * .5, -.2, -1.36), (w, .74, -1.36), (-w, .74, -1.36)], [(-w * .5, -.2, -1.28), (w * .5, -.2, -1.28), (w, .74, -1.28), (-w, .74, -1.28)], ("wood", .52))
    p = [at(1, v, 1) for v in (0, .5, 1)]
    for a, b in zip(p, p[1:]): bar(m, (0, a[1], a[2]), (0, b[1] + .05, b[2] + .02), .10, .12, "wood", .6)
    for t in (.20, .50, .76): m.join(chunk(2 * at(t, .72, 1)[0] - .04, .06, .24, "bleached", .62, .015), (0, .27, at(t, 0, 1)[2]))
    for side, a in ((-1, 9), (1, -5)):  # the oars rest inside
        oar = Mesh()
        bar(oar, (0, 0, -1.15), (0, 0, .75), .055, ramp="bleached", t=.6); bar(oar, (0, 0, .70), (0, 0, 1.30), .17, .04, "red", .55, (0, 1, 0), 1.2)
        m.join(oar, (side * .20, .36 + (.04 if side > 0 else 0), .05), (4, a, 0))
    return m


def shell(kind):
    m = Mesh()
    if kind == "scallop":
        for i in range(7):
            a0, a1 = pi * (.12 + .76 * i / 7), pi * (.12 + .76 * (i + 1) / 7)
            am, r = (a0 + a1) / 2, .20 + .02 * sin(pi * (i + .5) / 7)
            part = Mesh()
            ids = [part.point(p) for p in ((0, .02, 0), (r * cos(a0), .03, r * sin(a0)), (r * 1.06 * cos(am), .055, r * 1.06 * sin(am)), (r * cos(a1), .03, r * sin(a1)), (r * .55 * cos(am), .125, r * .55 * sin(am)), (r * .5 * cos(am), .0, r * .5 * sin(am)))]
            for f in ((0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4), (1, 0, 5), (2, 1, 5), (3, 2, 5), (0, 3, 5)): part.face([ids[k] for k in f], ("pink", .62 + .12 * (i % 2)))
            m.join(seal(part))
        m.join(chunk(.10, .05, .06, "pink", .5, .015), (0, 0, -.01))
    else:
        path = [((.15 - .034 * k * .55) * cos(k * .9) * (1 - k / 15), .10 + .0 * k, 0) for k in range(1)]
        spine = [(.02 * k - .16, .10 - .003 * k, .0) for k in range(9)]
        for k in range(6):
            r = .115 * (1 - k / 7.0) ** 1.1
            m.join(turned([(0, 0), (r * .75, 0), (r * 1.12, .025), (r * .8, .06), (0, .06)], 8, "cream" if k % 2 else "pink", .60), (.02 - .052 * k, .105 - .009 * k, 0), (0, 12 * k, 90))
        m.join(blob(.13, "cream", .60, 2, 1, .04, (1.15, .78, .85)), (.09, .10, .01)); m.join(blob(.075, "pink", .62, 2, 1, .0, (1.2, .7, .6)), (.12, .09, .072))
    return m


def starfish():
    m = Mesh()
    c, u = m.point((0, .07, 0)), m.point((0, 0, 0))
    ring = [m.point(((.20 if i % 2 == 0 else .075) * cos(tau * i / 10), .018 if i % 2 == 0 else .03, (.20 if i % 2 == 0 else .075) * sin(tau * i / 10))) for i in range(10)]
    for i in range(10): m.face((c, ring[(i + 1) % 10], ring[i]), ("red", .62 + .14 * (i % 2))); m.face((u, ring[i], ring[(i + 1) % 10]), ("red", .4))
    return seal(m)


def crab():
    """Looks along +Z, with one claw raised."""
    m = blob(.17, "red", .60, 6, 1, .05, (1.32, .62, .92)); m.bend(lambda x, y, z: (x, y + .155, z))
    for s in (-1, 1):
        for k, z in enumerate((-.10, -.02, .06)):
            a, b, c = (s * .17, .15, z), (s * (.33 + .02 * k), .20 - .01 * k, z * 1.9 - .02), (s * (.41 + .01 * k), .0, z * 2.7 - .02)
            bar(m, a, b, .042, ramp="red", t=.52); bar(m, b, c, .036, ramp="red", t=.62, end=.3)
        up = .13 if s > 0 else 0
        elbow, hand = (s * .30, .19 + up * .5, .16), (s * .27, .24 + up, .29)
        bar(m, (s * .15, .16, .10), elbow, .055, ramp="red", t=.55); bar(m, elbow, hand, .06, ramp="red", t=.6)
        m.join(blob(.082, "red", .68, 4, 1, .05, (.85, .75, 1.1)), add(hand, (0, .015, .06)))
        for j, dy in ((-1, .0), (1, .0)): bar(m, add(hand, (j * .035, .03, .11)), add(hand, (j * .012 + s * .005, .075 + (.02 if j > 0 else 0), .245)), .052, ramp="cream", t=.6, end=.2)
        bar(m, (s * .055, .23, .11), (s * .07, .31, .14), .024, ramp="red", t=.6); m.join(blob(.036, "white", .66, 1, 1, 0), (s * .07, .325, .145)); m.join(blob(.018, "iron", .05, 1, 0, 0), (s * .07, .33, .178))
    return m


def parrot_post():
    m = Mesh()
    bar(m, (0, -.15, 0), (.03, 1.22, 0), .20, ramp="bleached", t=.46, end=.85, bow=.03, steps=3); wrap(m, (.02, .92, 0), .115, 4, .035); bar(m, (-.30, 1.24, 0), (.34, 1.27, 0), .10, ramp="bleached", t=.55, end=.9)
    b = Mesh()  # looks along +Z
    b.join(turned([(0, 0), (.055, .02), (.105, .12), (.115, .22), (.085, .33), (0, .36)], 8, "red", .58), (0, .03, -.02), (14, 0, 0))
    b.join(blob(.095, "red", .64, 3, 1, .02, (.95, 1.0, 1.0)), (0, .42, .075)); b.join(blob(.055, "white", .66, 3, 0, 0, (1.75, .95, .6)), (0, .42, .135))
    for s in (-1, 1): b.join(blob(.017, "iron", .0, 1, 0, 0), (s * .055, .445, .16))
    bar(b, (0, .435, .15), (0, .39, .245), .065, .07, "gold", .72, (0, 1, 0), .55); bar(b, (0, .395, .24), (0, .33, .235), .042, ramp="iron", t=.25, end=.3)
    for s in (-1, 1):
        for k, (ramp, t) in enumerate((("gold", .66), ("green", .5), ("blue", .52))):
            hexa(b, [(s * (.098 + .004 * k), .31 - .07 * k, .06 - .012 * k), (s * (.098 + .004 * k), .30 - .07 * k, -.07 - .01 * k), (s * .085, .16 - .085 * k, -.12 - .04 * k), (s * .09, .15 - .085 * k, .01 - .05 * k)],
                 [(s * (.128 + .004 * k), .31 - .07 * k, .055 - .012 * k), (s * (.128 + .004 * k), .30 - .07 * k, -.075 - .01 * k), (s * .105, .16 - .085 * k, -.13 - .04 * k), (s * .11, .15 - .085 * k, .0 - .05 * k)], (ramp, t))
        bar(b, (s * .045, .06, 0), (s * .045, -.01, .03), .035, ramp="iron", t=.4)
    for k, (x, ramp) in enumerate(((-.035, "blue"), (0, "red"), (.035, "blue"))): bar(b, (x, .06, -.07), (x * 1.8, -.34 - (.08 if x == 0 else 0), -.17), .05, .02, ramp, .55, (0, 0, 1), .5)
    return m.join(b, (.02, 1.31, 0), (0, 0, 0), 1.25)


# ---- Palms -----------------------------------------------------------------------
def frond(length_, rise, droop, seed, leaflets=8, wide=.44, twist=0.0):
    """A feathered leaf that grows along +Z from the origin."""
    rng, m = random.Random(seed), Mesh()
    spine = lambda q: (twist * q * q * length_, length_ * (rise * q - droop * q ** 2.1), length_ * q * (1 - .16 * q * droop))
    for k in range(2): bar(m, spine(k / 2), spine((k + 1) / 2), .055 * (1 - .4 * k), .05 * (1 - .4 * k), "grass", .62, (0, 1, 0), .7)
    for i in range(leaflets):
        q = .10 + .88 * i / leaflets
        p, p2 = spine(q), spine(min(1, q + .92 / leaflets))
        along = unit(sub(p2, p))
        reach = wide * length_ * (sin(pi * (.17 + .74 * q)) ** .8) * rng.uniform(.88, 1.1)
        for s in (-1, 1):
            tip = add(p, add(mul(along, reach * (.55 + .5 * q)), (s * reach * (.92 - .25 * q), -reach * rng.uniform(.30, .46), 0)))
            mid = add(mix(mix(p, p2, .5), tip, .45), (0, reach * .10, 0))
            half = mul(along, .055 * length_ * .5)
            t = .34 + .36 * q + rng.uniform(-.05, .05)
            top = [p, sub(mid, half), tip, add(mid, half), p2]
            for lift, flip in ((.008, False), (-.008, True)):
                ids = [m.point(add(v, (0, lift, 0))) for v in top]
                for f, dt in ((((0, 1, 2, 3, 4), .05),) if flip else (((0, 1, 3, 4), 0), ((1, 2, 3), .16))):
                    f = [ids[j] for j in f]
                    up = m.normal(f)[1] > 0
                    m.face(f if up != flip else f[::-1], ("palm", t + dt - (.16 if flip else 0)))
    return m


def palm_tree(path, r0, r1, fronds, size, seed, leaflets=8, coconuts=4, ring=.40):
    """path is a list of trunk points."""
    rng, m = random.Random(seed), Mesh()
    total = sum(length(sub(b, a)) for a, b in zip(path, path[1:]))
    n = max(5, round(total / ring))
    def at(q):  # a smooth line through the points
        x = q * (len(path) - 1); i = min(len(path) - 2, int(x)); t = x - i
        a, b, c, d = path[max(0, i - 1)], path[i], path[i + 1], path[min(len(path) - 1, i + 2)]
        return tuple(.5 * (2 * b[k] + (c[k] - a[k]) * t + (2 * a[k] - 5 * b[k] + 4 * c[k] - d[k]) * t * t + (3 * b[k] - a[k] - 3 * c[k] + d[k]) * t ** 3) for k in range(3))
    for k in range(n):  # each ring of the trunk flares a little over the next
        a, b = at(k / n), at((k + 1) / n)
        w = lerp(r0, r1, (k / n) ** .7) * (1.35 if k == 0 else 1)
        part = Mesh(); u, v = frame(sub(b, a)); twist = rng.uniform(0, 1)
        rows = [[add(c, add(mul(u, f * w * cos(tau * i / 6 + twist)), mul(v, f * w * sin(tau * i / 6 + twist)))) for i in range(6)] for c, f in ((a, .84), (mix(a, b, 1.05), 1.14))]
        ids = part.grid(rows, True, ("trunk", .50 + .10 * (k % 2) + rng.uniform(-.04, .04)), False)
        part.face(ids[0][::-1], ("trunk", .3)); part.face(ids[-1], ("trunk", .62))
        m.join(seal(part))
    top = at(1)
    for k in range(fronds):
        low = k >= fronds * .6
        turn = k * 137.5 + rng.uniform(-14, 14)
        leaf = frond(size * rng.uniform(.88, 1.08) * (1 if low else .92), rng.uniform(.10, .30) if low else rng.uniform(.62, .95), rng.uniform(.62, .80) if low else rng.uniform(.62, .85), seed * 10 + k, leaflets, twist=rng.uniform(-.12, .12))
        m.join(leaf, add(top, (0, .02, 0)), (0, turn, 0))
    for k in range(coconuts):
        a = tau * k / max(1, coconuts) + .5
        m.join(blob(.17, "wood", .42, k, 0, .04), add(top, (.20 * cos(a), -.17, .20 * sin(a))))
    m.join(blob(r1 * 1.7, "grass", .5, 2, 1, .1), top)
    return m


def fan_palm(seed=5):
    """A low, wide palm whose leaves are fans."""
    rng, m = random.Random(seed), Mesh()
    for k in range(5): m.join(turned([(0, 0), (.20 - .012 * k, 0), (.27 - .014 * k, .20), (.20, .26), (0, .26)], 7, "trunk", .48 + .08 * (k % 2), k * 25), (0, .22 * k, 0), (rng.uniform(-4, 4), 0, rng.uniform(-4, 4)))
    for k in range(10):
        a, high = k * 137.5, .30 + .65 * (k % 3) / 2
        leaf, reach = Mesh(), 1.0
        bar(leaf, (0, 0, 0), (0, high * reach, reach * .75), .06, ramp="grass", t=.6, end=.7)
        c, n = (0, high * reach, reach * .75), 7
        for i in range(n):
            b0, b1 = (i / n - .5) * 3.7, ((i + 1) / n - .5) * 3.7
            bm, r = (b0 + b1) / 2, .92 * (1 - .16 * abs(i - 3) / 3)
            P = lambda b, q, y: add(c, (sin(b) * q, y - .30 * q * q + cos(b) * q * .35 * high, cos(b) * q))
            pts = (P(bm, .0, 0), P(b0, r * .62, -.03), P(bm, r * .62, .05), P(b1, r * .62, -.03), P(bm, r, -.06))
            for lift, flip in ((.006, False), (-.006, True)):
                ids = [leaf.point(add(p, (0, lift, 0))) for p in pts]
                for f, t in (((0, 1, 2), .38), ((0, 2, 3), .48), ((1, 4, 2), .62), ((2, 4, 3), .70)):
                    f = [ids[j] for j in f]
                    up = leaf.normal(f)[1] > 0
                    leaf.face(f if up != flip else f[::-1], ("palm", t - (.14 if flip else 0)))
        m.join(leaf, (0, 1.05, 0), (0, a, 0), rng.uniform(.88, 1.1))
    return m


def fern(seed=1, flowers=True):
    """A bush of broad leaves with hibiscus flowers."""
    rng, m = random.Random(seed), Mesh()
    for k in range(11):
        a, r, h = k * 2.4, rng.uniform(.55, .85), rng.uniform(.45, .85)
        out, side = (cos(a), 0, sin(a)), (-sin(a), 0, cos(a))
        P = lambda q, w: add(add(mul(out, r * q), mul(side, w)), (0, h * (1.9 * q - 1.25 * q * q), 0))
        pts = (P(0, 0), P(.45, -.15), add(P(.5, 0), (0, -.05, 0)), P(.45, .15), P(1, 0))
        for lift, flip in ((.006, False), (-.006, True)):
            ids = [m.point(add(p, (0, lift, 0))) for p in pts]
            for f, t in (((0, 1, 2), .34), ((0, 2, 3), .44), ((1, 4, 2), .56), ((2, 4, 3), .66)):
                f = [ids[j] for j in f]
                up = m.normal(f)[1] > 0
                m.face(f if up != flip else f[::-1], ("grass", t - (.14 if flip else 0)))
    if flowers:
        for k in range(4):
            a = k * 1.7 + seed
            c = (.36 * cos(a), .52 + .08 * (k % 2), .36 * sin(a))
            for i in range(5): m.join(blob(.062, "pink", .62, i, 0, .1, (1, .4, 1)), add(c, (.075 * cos(tau * i / 5), 0, .075 * sin(tau * i / 5))))
            m.join(blob(.035, "gold", .75, 1, 0), add(c, (0, .04, 0)))
    return m


def grass_tuft(seed=1):
    rng, m = random.Random(seed), Mesh()
    for k in range(7):
        a, h = rng.uniform(0, tau), rng.uniform(.22, .42)
        c = (.07 * cos(a), 0, .07 * sin(a))
        ring = [m.point((c[0] + .035 * cos(a + tau * j / 3), -.03, c[2] + .035 * sin(a + tau * j / 3))) for j in range(3)]
        tip = m.point((c[0] + .20 * cos(a), h, c[2] + .20 * sin(a)))
        for j in range(3): m.face((ring[(j + 1) % 3], ring[j], tip), ("grass", .55 + rng.uniform(-.1, .2)))
    return m


# ---- The jetty: every piece begins at the origin and runs along +Z -----------------
WIDE, HIGH = 1.7, .78


def post(m, x, z, top, rng, r=.13, low=-2.4):
    lean = rng.uniform(-.05, .05)
    m.join(turned([(0, low), (r * 1.1, low), (r, 0), (r * .92, top - .05), (r * .72, top), (0, top)], 7, "bleached", .42, rng.uniform(0, 50)).bend(lambda a, y, b: (a + x + lean * y, y, b + z)))
    m.join(turned([(r * 1.0, -.30), (r * 1.25, -.28), (r * 1.2, .16), (r * 1.0, .22)], 7, "teal", .28).bend(lambda a, y, b: (a + x + lean * y, y, b + z)))  # weed at the waterline


def jetty_straight(seed=1, long=3.0):
    rng, m = random.Random(seed), Mesh()
    for x in (-.55, .55): bar(m, (x, HIGH - .17, 0), (x, HIGH - .17, long), .14, .16, "wood", .4)
    floor_planks(m, -WIDE / 2, WIDE / 2, 0, long, HIGH, 9, rng, "x", over=.09)
    for x in (-.78, .78):
        post(m, x, .55, HIGH + (.42 if x < 0 else .10), rng); wrap(m, (x, HIGH + .12 if x < 0 else HIGH - .24, .55), .145, 3, .035)
        post(m, x, long - .55, HIGH + (.12 if x < 0 else .46), rng)
    bar(m, (-.95, HIGH - .33, .55), (.95, HIGH - .33, .55), .13, ramp="wood", t=.45); bar(m, (-.95, HIGH - .33, long - .55), (.95, HIGH - .33, long - .55), .13, ramp="wood", t=.45)
    return m


BEND, TURN = 3.6, 28.0


def jetty_bend(seed=2):
    """Turns toward +X by TURN degrees."""
    rng, m, n = random.Random(seed), Mesh(), 6
    P = lambda a, x, y: (BEND - (BEND - x) * cos(a), y, (BEND - x) * sin(a))
    full = TURN * pi / 180
    for k in range(n):
        a0, a1 = full * (k + .05) / n, full * (k + .95) / n
        e, t, lift = rng.uniform(-.07, .09), .55 + rng.uniform(-.13, .13), rng.uniform(-.015, .012)
        c = [(a0, -WIDE / 2 - e), (a0, WIDE / 2 + e), (a1, WIDE / 2 + e), (a1, -WIDE / 2 - e)]
        hexa(m, [P(a, x, HIGH - .09 + lift) for a, x in c], [P(a, x, HIGH + lift) for a, x in c], ("bleached", t))
    for x in (-.55, .55): bar(m, P(0, x, HIGH - .17), P(full, x, HIGH - .17), .14, .16, "wood", .4)
    for x in (-.80, .80):
        q = P(full / 2, x, 0); post(m, q[0], q[2], HIGH + (.50 if x < 0 else .12), rng)
    return m


def jetty_end(seed=3):
    """A wide landing with a ladder down to the water."""
    rng, m, w, d = random.Random(seed), Mesh(), 3.0, 2.8
    for x in (-1.2, 0, 1.2): bar(m, (x, HIGH - .17, 0), (x, HIGH - .17, d), .15, .16, "wood", .4)
    floor_planks(m, -w / 2, w / 2, 0, d, HIGH, 9, rng, "x", over=.09)
    for x, z, h in ((-1.38, .25, .95), (1.38, .25, .95), (-1.38, d - .22, 1.0), (1.38, d - .22, .55)): post(m, x, z, HIGH + h, rng, .15); wrap(m, (x, HIGH + h - .30, z), .155, 3, .036)
    for a, b in (((-1.38, .25), (-1.38, d - .22)),):
        for y in (.68,): cord(m, hang((a[0], HIGH + y, a[1]), (b[0], HIGH + y, b[1]), .16), .04, "rope", .52, 5, .07)
    for x in (-.26, .26): bar(m, (x + .4, -.9, d + .12), (x + .4, HIGH + .42, d + .10), .09, ramp="bleached", t=.5)
    for k in range(5): bar(m, (.10, -.55 + .33 * k, d + .11), (.70, -.55 + .33 * k, d + .11), .07, ramp="bleached", t=.6)
    return m


def gangplank():
    """From the origin, on the jetty, up along +Z."""
    rng, m = random.Random(4), Mesh()
    for k in range(3): bar(m, (-.24 + .24 * k, 0, -.15 + rng.uniform(-.08, .08)), (-.24 + .24 * k, .95, 1.75 + rng.uniform(-.08, .08)), .22, .07, "bleached", .50 + .07 * (k % 2), (0, 1, 0))
    for k in range(5): q = .12 + .19 * k; bar(m, (-.33, .95 * q + .055, 1.9 * q - .15), (.33, .95 * q + .055, 1.9 * q - .15), .06, .05, "wood", .55, (0, 1, 0))
    return m


# ---- Buildings -----------------------------------------------------------------------
def shutter_window(w=.62, h=.66, ramp="teal", full=False):
    """Looks along +Z, with the middle of its sill at the origin."""
    m = chunk(w, h, .06, "glow", .50, 0)
    for x in (-w / 2, w / 2): bar(m, (x, -.05, .05), (x, h + .06, .05), .10, .12, "wood", .5)
    bar(m, (-w / 2 - .12, h + .03, .06), (w / 2 + .12, h + .06, .06), .11, .15, "wood", .55); bar(m, (-w / 2 - .14, -.05, .09), (w / 2 + .14, -.03, .09), .10, .22, "wood", .6)
    bar(m, (0, 0, .05), (0, h, .05), .05, ramp="wood", t=.42); bar(m, (-w / 2, h / 2, .05), (w / 2, h / 2, .05), .05, ramp="wood", t=.42)
    if ramp:
        for s in (-1, 1):
            leaf = Mesh()
            for k in range(2): leaf.join(chunk(w * .26, h * (1 + .04 * (k % 2)), .05, ramp, .46 + .09 * (k % 2), .012), ((k - .5) * w * .27, 0, 0))
            for y in (.12, .78): leaf.join(chunk(w * .54, .07, .04, ramp, .30, 0), (0, h * y, .04))
            m.join(leaf, (s * (w * .80 + .07), 0, .10), (0, s * -14, s * 2))
    return m


def plank_door(w=.86, h=1.55, ramp="teal"):
    m = Mesh()
    for k in range(4): m.join(chunk(w / 4 - .012, h - .02 * (k % 3), .07, ramp, .44 + (.0, .10, -.05, .06)[k], .015), ((k - 1.5) * w / 4, 0, 0))
    for y in (.28, 1.12): m.join(chunk(w * .86, .10, .05, "wood", .5, .015), (0, y, .05))
    for x in (-1, 1): bar(m, (x * (w / 2 + .08), -.02, .03), (x * (w / 2 + .06), h + .08, .03), .15, .17, "wood", .52)
    bar(m, (-w / 2 - .22, h + .08, .04), (w / 2 + .22, h + .12, .04), .17, .20, "wood", .58); m.join(blob(.05, "gold", .7, 2, 0), (w * .32, .74, .08))
    return m


def round_hut():
    """A round hut of driftwood under a shaggy cone. Its door looks along +Z."""
    rng, m, R, H = random.Random(12), Mesh(), 1.55, 1.85
    m.join(turned([(0, -.4), (R + .30, -.4), (R + .32, .10), (R + .22, .18), (0, .18)], 12, "bleached", .40))
    n = 22
    for i in range(n):
        a = tau * i / n
        if abs((a + pi) % tau - pi) < .27: continue
        c = chunk(tau * R / n * .94, H + rng.uniform(-.05, .08), .11, "bleached", .52 + rng.uniform(-.14, .14), .025)
        m.join(c, (R * sin(a), .15, R * cos(a)), (0, a * 180 / pi, rng.uniform(-1.5, 1.5)))
    m.join(turned([(0, .15), (R - .08, .15), (R - .08, H), (0, H)], 12, "hull", .10))
    m.join(plank_door(.80, 1.5, "red"), (0, .18, R + .01))
    for a in (62, -66): m.join(shutter_window(.48, .52, "teal"), rotate((0, .85, R + .06), (0, a, 0)), (0, a, 0))
    for y in (.62, 1.72):
        for s in (-1, 1): cord(m, [(s * (R + .13) * sin(a), y, (R + .13) * cos(a)) for a in (.34 + .28 * k for k in range(11))], .042, "rope", .5, 5, .07)
    P = lambda u, v, lift: (((.10 + 2.32 * v ** .92) + lift * .5) * sin(-tau * u), 3.75 - 2.25 * v ** 1.12 - .12 * v * v + lift, ((.10 + 2.32 * v ** .92) + lift * .5) * cos(-tau * u))
    shag(m, P, 12, 4, rng, thick=.15); m.join(turned([(0, 1.6), (2.1, 1.6), (.1, 3.62), (0, 3.62)], 12, "thatch", .12))
    wrap(m, (0, 3.70, 0), .17, 4, .05); m.join(blob(.17, "thatch", .6, 3, 1, .1, (1, 1.5, 1)), (0, 4.05, 0))
    m.join(chunk(1.2, .16, .55, "bleached", .55, .04), (0, -.02, R + .55))
    return m.bend(lambda x, y, z: (x + .018 * y * y, y, z))


def fisher_hut():
    """A square hut on stilts. Its door looks along +Z."""
    rng, m, w, d, y0, h = random.Random(21), Mesh(), 2.5, 2.3, 1.05, 1.65
    for x in (-1, 1):
        for z in (-1, 1): bar(m, (x * (w / 2 + .18), -.7, z * (d / 2 + .16)), (x * (w / 2 - .02), y0 + h + .05, z * (d / 2 - .02)), .21, ramp="bleached", t=.38, end=.8)
    for x in (-1, 1): bar(m, (x * (w / 2 + .14), .1, -d / 2 - .1), (x * (w / 2 + .04), y0 - .1, d / 2 + .05), .10, ramp="bleached", t=.45)
    bar(m, (-w / 2 - .1, .1, d / 2 + .14), (w / 2, y0 - .1, d / 2 + .1), .10, ramp="bleached", t=.48)
    floor_planks(m, -w / 2 - .25, w / 2 + .25, -d / 2 - .15, d / 2 + .95, y0, 11, rng, "x", over=.09, thick=.11)
    for x in (-1.2, 1.2): bar(m, (x, y0 - .15, -d / 2), (x, y0 - .15, d / 2 + .9), .15, ramp="wood", t=.4); bar(m, (x, -.6, d / 2 + .85), (x, y0 + .82, d / 2 + .85), .15, ramp="bleached", t=.42, end=.8)
    ridge = 1.35
    gable_top = lambda u: h + ridge * (1 - abs(2 * u - 1)) * .92
    door = lambda u: (0, 1.5) if .33 < u < .67 else None
    hole = lambda u: (.62, 1.18) if .36 < u < .64 else None
    wall_planks(m, (-w / 2, y0, d / 2), (w / 2, y0, d / 2), h, 11, rng, top=gable_top, skip=door); wall_planks(m, (-w / 2, y0, -d / 2), (w / 2, y0, -d / 2), h, 11, rng, top=gable_top, out=(0, 0, -1))
    wall_planks(m, (w / 2, y0, d / 2), (w / 2, y0, -d / 2), h, 10, rng, out=(1, 0, 0), skip=hole); wall_planks(m, (-w / 2, y0, d / 2), (-w / 2, y0, -d / 2), h, 10, rng, out=(-1, 0, 0), skip=hole)
    m.join(chunk(w - .1, h, d - .1, "hull", .10, 0), (0, y0, 0))
    m.join(plank_door(.76, 1.42, "teal"), (0, y0, d / 2 + .06))
    for s in (-1, 1): m.join(shutter_window(.62, .52, "red"), (s * (w / 2 + .04), y0 + .64, 0), (0, 90 * s, 0))
    for s in (-1, 1):
        def P(u, v, lift):
            z = lerp(-d / 2 - .45, d / 2 + .55, u)
            x = .05 + (w / 2 + .50) * v
            return s * (x + lift * .55), y0 + h + ridge + .16 - (ridge + .55) * v ** 1.08 + .20 * (2 * u - 1) ** 2 + lift * .85, z
        shag(m, P, 6, 4, rng, thick=.14, closed=False)
        hexa(m, [P(0.02, 0, -.06), P(.98, 0, -.06), P(.98, 1, -.06), P(.02, 1, -.06)], [P(0.02, 0, .01), P(.98, 0, .01), P(.98, 1, .01), P(.02, 1, .01)], ("thatch", .15))
    for k in range(6): m.join(chunk(.44, .22, .58, "thatch", .60 + .08 * (k % 2), .07), (0, y0 + h + ridge + .06 + .20 * (2 * (k + .5) / 6 - 1) ** 2, lerp(-d / 2 - .45, d / 2 + .55, (k + .5) / 6)), (rng.uniform(-3, 3), rng.uniform(-4, 4), 0))
    for x in (-.30, .30): bar(m, (x, -.35, d / 2 + 1.55), (x, y0 + .02, d / 2 + .98), .10, ramp="bleached", t=.5)
    for k in range(4): q = (k + .7) / 4.6; bar(m, (-.36, lerp(-.3, y0, q), d / 2 + lerp(1.55, .98, q)), (.36, lerp(-.3, y0, q), d / 2 + lerp(1.55, .98, q)), .10, .13, "bleached", .6, (0, 1, 0))
    cord(m, hang((-1.2, y0 + .72, d / 2 + .85), (-.42, y0 + .72, d / 2 + .85), .10, 4), .035); cord(m, hang((.42, y0 + .72, d / 2 + .85), (1.2, y0 + .72, d / 2 + .85), .10, 4), .035)
    for x in (-.42, .42): bar(m, (x, y0, d / 2 + .85), (x, y0 + .80, d / 2 + .85), .11, ramp="bleached", t=.45)
    for k, (y, ramp) in enumerate(((1.95, "red"), (1.72, "cream"), (1.50, "teal"))): m.join(blob(.13, ramp, .55, k, 1, .03, (1, 1.2, 1)), (-1.0, y, d / 2 + .22))  # floats
    return m.bend(lambda x, y, z: (x - .014 * y * y, y, z + .01 * y))


def tavern():
    """A tavern whose roof is an old ship's hull turned upside down. Its porch looks along +Z."""
    rng, m, w, d, h = random.Random(31), Mesh(), 5.0, 3.3, 2.35
    m.join(chunk(w + .7, .62, d + .6, "stone", .40, .10), (0, -.45, 0))
    floor_planks(m, -w / 2 - .30, w / 2 + .30, d / 2 - .1, d / 2 + 1.55, .20, 6, rng, "x", thick=.14)
    for x in (-2.4, -.9, .9, 2.4): bar(m, (x, -.7, d / 2 + 1.40), (x, .10, d / 2 + 1.40), .20, ramp="wood", t=.38)
    is_door = lambda u: (0, 1.62) if .40 < u < .60 else (.74, 1.42) if .13 < u < .28 or .72 < u < .87 else None
    side = lambda u: (.74, 1.42) if .38 < u < .62 else None
    wall_planks(m, (-w / 2, .15, d / 2), (w / 2, .15, d / 2), h, 20, rng, "cream", .44, .10, skip=is_door); wall_planks(m, (-w / 2, .15, -d / 2), (w / 2, .15, -d / 2), h, 20, rng, "cream", .44, .10, (0, 0, -1))
    for s in (-1, 1): wall_planks(m, (s * w / 2, .15, d / 2), (s * w / 2, .15, -d / 2), h, 13, rng, "cream", .44, .10, (s, 0, 0), skip=side)
    m.join(chunk(w - .08, h, d - .08, "hull", .10, 0), (0, .15, 0))
    for x in (-w / 2, -.80, .80, w / 2):
        for z in (-d / 2 - .05, d / 2 + .05): bar(m, (x * 1.01, .0, z * 1.02), (x, h + .22, z), .24, ramp="wood", t=.46, end=.88)
    for z in (-d / 2 - .05, d / 2 + .05): bar(m, (-w / 2 - .15, h + .18, z), (w / 2 + .15, h + .18, z), .22, ramp="wood", t=.5, bow=.03, steps=3)
    for s in (-1, 1): bar(m, (s * w / 2, h + .18, -d / 2), (s * w / 2, h + .18, d / 2), .22, ramp="wood", t=.5); m.join(shutter_window(.62, .64, "teal"), (s * (w / 2 + .07), .92, 0), (0, 90 * s, 0))
    m.join(plank_door(.92, 1.55, "teal"), (0, .18, d / 2 + .08))
    for x in (-1.48, 1.48): m.join(shutter_window(.70, .64, "teal"), (x, .92, d / 2 + .08))
    # The upturned hull. Its bow looks along +X.
    L, n, rows = 6.9, 11, 8
    def H(t, v, s, lift=0.0):
        half = (d / 2 + .72) * (1 - smoothstep(.52, 1.0, t) ** 1.9 * .96) * (1 - .22 * smoothstep(.28, 0, t))
        tall = 2.30 + .55 * smoothstep(.55, 1, t) + .30 * smoothstep(.3, 0, t)
        a = v * pi / 2
        x = L * (t - .47) + .55 * smoothstep(.6, 1, t) * sin(a) * -1 + .1
        return x, h + .06 + tall * sin(a) ** 1.12 + .28 * (2 * t - 1) ** 2 * (1 - v) + lift * sin(a), s * ((half + lift) * cos(a) ** .82 + .02)
    for s in (-1, 1):
        for k in range(n):
            for j in range(rows):
                if s > 0 and k in (4, 5) and j in (2, 3, 4): continue  # the place of the attic window
                a, b, v0, v1 = k / n, (k + 1) / n, j / rows, (j + 1) / rows
                slot = ("red", .46) if j == 0 else ("cream", .48) if j == 1 else ("hull", .52 + ((k * 5 + j * 3) % 5 - 2) * .05)
                hexa(m, [H(a, v0, s, -.05), H(b, v0, s, -.05), H(b, v1, s, -.05), H(a, v1, s, -.05)], [H(a, v0, s, .10), H(b, v0, s, .10), H(b, v1, s, .03), H(a, v1, s, .03)], slot, (0, 3, 4, 5))
    keel = [H(k / 8, 1, 1, .08) for k in range(9)]
    for p, q in zip(keel, keel[1:]): bar(m, (p[0], p[1], 0), (q[0], q[1], 0), .24, .26, "wood", .60, (0, 1, 0))
    bow = [H(1, v, 1, .02) for v in (0, .3, .6, .85, 1)]
    for p, q in zip(bow, bow[1:]): bar(m, (p[0] + .06, p[1], 0), (q[0] + .06, q[1], 0), .24, .26, "wood", .56, (1, 0, 0))
    for j in range(rows):  # the flat stern closes the left end
        p = [H(0, j / rows, -1), H(0, j / rows, 1), H(0, (j + 1) / rows, 1), H(0, (j + 1) / rows, -1)]
        hexa(m, [add(q, (.10, 0, 0)) for q in p], [add(q, (-.03, 0, 0)) for q in p], ("hull", .44 + .06 * (j % 2)))
    m.join(shutter_window(.8, .62, ""), (H(0, .3, 1)[0] - .05, h + .75, 0), (0, -90, 0))
    # The attic window, a dormer of old planks.
    cx, cz = H(5 / n, .4, 1)[0], d / 2 + .05
    m.join(chunk(1.10, 1.05, 1.5, "wood", .45, .04), (cx, h + .62, cz - .55)); m.join(shutter_window(.56, .54, ""), (cx, h + .84, cz + .20))
    for s in (-1, 1): bar(m, (cx, h + 2.06, cz - .45), (cx + s * .84, h + 1.52, cz - .45), .12, 1.75, "red", .55, (0, 0, 1))
    # An awning of patched sail on the porch.
    aw = lambda u, v: (lerp(-w / 2 - .15, w / 2 + .15, u), h + .02 - .62 * v - .12 * sin(pi * u * 4) ** 2 * v - .10 * sin(pi * v), d / 2 + .12 + 1.52 * v)
    m.join(sheet(aw, 12, 3, .05, lambda i, j: ("red", .60) if (i // 1) % 2 else ("cream", .56)))
    for x in (-w / 2, w / 2): bar(m, (x, .12, d / 2 + 1.42), (x, h - .50, d / 2 + 1.50), .15, ramp="bleached", t=.46, end=.85)
    # The hanging sign, a painted board with a mug.
    sx, sz = w / 2 + .1, d / 2 + .2
    bar(m, (sx - .1, h - .15, sz), (sx + 1.25, h + .10, sz), .13, ramp="wood", t=.5, end=.8); bar(m, (sx - .1, h - .85, sz), (sx + .62, h - .06, sz), .09, ramp="wood", t=.45)
    c = (sx + .74, h - .82, sz)
    for x in (-.30, .30): cord(m, [(c[0] + x, h + .02, sz), (c[0] + x * .9, c[1] + .44, sz)], .022, "iron", .5, 3)
    m.join(turned([(0, -.05), (.52, -.05), (.56, 0), (.52, .05), (0, .05)], 12, "wood", .62), c, (90, 0, 0))
    for turn in (0, 180): m.join(picture(lambda x, y: ((x * .46, y * .46, .055), (0, 0, 1)), mug_picture(), .008, 9, .010), c, (0, turn, 0))
    cord(m, [(-1.02, h - .42, d / 2 + .52), (-1.02, h - .10, d / 2 + .35)], .02)
    for k, (x, z) in enumerate(((-1.98, .88), (-1.78, 1.02), (1.95, .95))):
        m.join(turned([(0, 0), (.075, 0), (.065, .16), (0, .16)], 7, "wood", .7), (x, .95 if k < 2 else .94, d / 2 + z)); m.join(blob(.07, "white", .7, k, 0, .05, (1, .5, 1)), (x, 1.12 if k < 2 else 1.11, d / 2 + z))
    # A stove pipe made from an old gun.
    m.join(turned([(0, 0), (.26, 0), (.22, .30), (.17, 1.05), (.23, 1.12), (.23, 1.28), (.13, 1.30), (0, 1.22)], 9, "iron", .42), (-1.55, h + 1.75, -.55), (0, 0, 5))
    m.join(chunk(1.6, .16, .48, "bleached", .56, .04), (0, -.04, d / 2 + 1.90)); m.join(chunk(1.9, .16, .50, "bleached", .5, .04), (0, -.24, d / 2 + 2.25))
    return m.bend(lambda x, y, z: (x + .008 * y * y, y, z))


def watchtower():
    """Planks and rope around four leaning poles, with a bell and a cloth roof."""
    rng, m, top = random.Random(41), Mesh(), 4.9
    foot, head = 1.35, .85
    leg = lambda x, z, y: (x * lerp(foot, head, y / top), y, z * lerp(foot, head, y / top))
    for x in (-1, 1):
        for z in (-1, 1): bar(m, leg(x, z, -.5), leg(x, z, top + .05), .25, ramp="bleached", t=.42, end=.78, out=(x, 0, z), bow=.05, steps=3)
    for level, (y0, y1) in enumerate(((.35, 2.15), (2.45, 4.35))):
        for k, (p, q) in enumerate((((-1, 1), (1, 1)), ((1, 1), (1, -1)), ((1, -1), (-1, -1)), ((-1, -1), (-1, 1)))):
            bar(m, leg(*p, y0), leg(*q, y1), .12, ramp="bleached", t=.52); bar(m, leg(*q, y0), leg(*p, y1), .12, ramp="wood", t=.52)
            bar(m, leg(*p, y1 + .12), leg(*q, y1 + .12), .15, ramp="bleached", t=.46); wrap(m, add(leg(*p, y1 + .02), (0, 0, 0)), .19, 3, .055)
            c = mul(add(leg(*p, (y0 + y1) / 2), leg(*q, (y0 + y1) / 2)), .5); wrap(m, add(c, (0, -.05, 0)), .13, 2, .045)
    s = 1.42
    for z in (-.95, 0, .95): bar(m, (-s, top - .02, z), (s, top - .02, z), .17, ramp="wood", t=.42)
    floor_planks(m, -s, s, -s, s, top + .16, 10, rng, "z", over=.10)
    y = top + .16
    for x in (-1, 0, 1):
        for z in (-1, 0, 1):
            if x == z == 0: continue
            tall = 2.05 if x and z else .92
            bar(m, (x * 1.26, y - .1, z * 1.26), (x * 1.18 if tall > 1 else x * 1.26, y + tall, z * 1.18 if tall > 1 else z * 1.26), .14, ramp="bleached", t=.46, end=.85)
    for k in range(4):
        side = Mesh()
        if k != 2: cord(side, hang((-1.24, y + .86, 1.26), (0, y + .84, 1.26), .10, 4) + hang((0, y + .84, 1.26), (1.24, y + .86, 1.26), .10, 4)[1:], .042, "rope", .5, 5, .07)
        for i in range(8):
            if k == 2 and 2 < i < 5: continue
            side.join(chunk(.27, .52 + rng.uniform(-.10, .10), .06, "bleached", .52 + rng.uniform(-.14, .14), .02), ((i - 3.5) * .33, y + .02, 1.26), (0, 0, rng.uniform(-4, 4)))
        m.join(side, (0, 0, 0), (0, 90 * k, 0))
    # A roof of red cloth in eight panels.
    apex = (.0, y + 3.25, 0)
    for k in range(8):
        a0, a1 = tau * (k + .5) / 8, tau * (k + 1.5) / 8
        p, q = (1.95 * sin(a0), y + 1.92, 1.95 * cos(a0)), (1.95 * sin(a1), y + 1.92, 1.95 * cos(a1))
        m.join(sheet(lambda u, v: add(mix(mix(apex, p, .04 + .96 * v), mix(apex, q, .04 + .96 * v), u), (0, -.16 * sin(pi * v), 0)), 1, 3, .06, ("red", .56) if k % 2 else ("cream", .52)))
        drop = lambda u, v: add(mix(p, q, u), (0, -.10 * sin(pi * u) - (.10 + .20 * sin(pi * u)) * v, 0))
        m.join(sheet(drop, 1, 1, .05, ("red", .46) if k % 2 else ("cream", .44)))
    bar(m, (0, y + 3.05, 0), (0, y + 4.35, 0), .09, ramp="wood", t=.6, end=.7)
    m.join(turned([(0, 0), (.17, 0), (.15, .06), (.10, .20), (.05, .26), (0, .26)], 8, "gold", .62), (0, y + 1.62, 0)); cord(m, [(0, y + 1.88, 0), (0, y + 2.9, 0)], .025)
    # The ladder at the front.
    a, b = (0, -.3, 1.98), (0, y + .55, 1.42)
    for x in (-.27, .27): bar(m, add(a, (x, 0, 0)), add(b, (x * .9, 0, 0)), .10, ramp="wood", t=.52)
    for k in range(13): c = mix(a, b, (k + 1) / 15); bar(m, add(c, (-.33, 0, 0)), add(c, (.33, 0, 0)), .065, .075, "bleached", .62)
    # A brass spyglass on the rail.
    for k, r in enumerate((.075, .06, .045)): m.join(turned([(0, 0), (r, 0), (r, .28), (0, .28)], 7, "gold", .55 + .1 * k), (.62, y + 1.02 - .05 * (2 - k), 1.18 - .26 * k + .1), (80, 0, 0))
    return m


# ---- People -----------------------------------------------------------------------------
def tricorn(s=1.0):
    """The hat of the captain. Its foot sits on the brow, the front looks along +Z."""
    m = turned([(0, 0), (.205, 0), (.20, .10), (.15, .20), (0, .225)], 9, "navy", .30)
    n = 12
    def brim(u, v):
        a = tau * u
        fold = .5 + .5 * cos(3 * a)  # three corners
        r = .20 + v * (.10 + .15 * fold)
        return r * sin(a), .015 + v * (.17 * (1 - fold) + .02), r * cos(a)
    part = Mesh()
    rows = [[brim(i / n, v) for i in range(n)] for v in (0, .55, 1)]
    top = part.grid([[add(p, (0, .018, 0)) for p in r] for r in rows], True, ("navy", .36), False); low = part.grid([[add(p, (0, -.018, 0)) for p in r] for r in rows], True, ("navy", .22), False, True)
    for i in range(n):
        j = (i + 1) % n
        part.face((top[2][i], top[2][j], low[2][j], low[2][i]), ("gold", .66)); part.face((top[0][j], top[0][i], low[0][i], low[0][j]), ("navy", .2))
    m.join(seal(part))
    edge = [add(brim(i / n, 1), (0, .01, 0)) for i in range(n)]
    m.join(tube(edge, .017, 4, closed=True).set(("gold", .66), False))
    feather = lambda u, v: (-.17 - .20 * v - .03 * sin(pi * v), .12 + .36 * sin(pi * .62 * v), -.06 - .16 * v + (u - .5) * .15 * sin(pi * (.12 + .84 * v)))
    m.join(sheet(feather, 2, 5, .02, lambda i, j: ("red", .60 + .06 * j)))
    return m.join(picture(lambda x, y: ((x * .085, .125 + y * .085, .205), (0, .1, 1)), crab_emblem("pink", "navy"), .012, 9, .003)) if s else m


def bandana():
    m = blob(.215, "red", .56, 2, 1, .02, (1.02, .74, 1.06), .1)
    m.join(turned([(.205, -.015), (.226, -.015), (.226, .05), (.205, .05)], 10, "red", .40))
    m.join(blob(.055, "red", .5, 1, 0), (.10, .02, -.215))
    for a in (-20, 14): bar(m, (.10, .02, -.23), (.12 + .1 * sin(a * pi / 180), -.20, -.30), .075, .02, "red", .62, (0, 0, 1), 1.3)
    for k in range(5): m.join(blob(.022, "cream", .8, k, 0, 0), (.20 * sin(k * 2.4) * .8, .10 + .03 * (k % 2), .21 * cos(k * 2.4) * .8))
    return m


def eye_patch():
    m = chunk(.10, .095, .025, "iron", .05, .02); m.bend(lambda x, y, z: (x, y - .048, z))
    return m


def sash(r=.19, ramp="red", squash=.78):
    m = Mesh()
    for k, y in enumerate((0, .055)): m.join(turned([(r - .03, y - .04), (r + .012, y - .035), (r + .018, y + .02), (r - .03, y + .03)], 10, ramp, .50 + .08 * k).bend(lambda a, b, c: (a, b + .10 * a, c * squash)))
    m.join(blob(.055, ramp, .55, 2, 0), (r * .72, .02, r * .52))
    for a, l in ((8, .30), (-9, .24)): bar(m, (r * .74, 0, r * .56), (r * .74 + l * sin(a * pi / 180), -l, r * .60), .085, .02, ramp, .60, (0, 0, 1), 1.25)
    m.join(chunk(.09, .10, .035, "gold", .7, .02), (0, -.03, r * squash + .012))
    return m


def beard():
    m = Mesh()
    for k, (x, y, r) in enumerate(((-.10, .03, .065), (-.055, -.03, .075), (0, -.065, .085), (.055, -.03, .075), (.10, .03, .065))): m.join(blob(r, "hull", .28, k, 0, .1, (1, 1.2, .6)), (x, y, 0))
    return m


def sabre():
    """The middle of the handle is the origin and the blade runs along +Z."""
    m = Mesh()
    bar(m, (0, 0, -.08), (0, 0, .08), .042, ramp="wood", t=.4); m.join(blob(.036, "gold", .7, 1, 0), (0, 0, -.10))
    curve = lambda q: (0, .12 * q * q, .09 + .80 * q)
    for k in range(5):
        a, b = curve(k / 5), curve((k + 1) / 5)
        w0, w1 = (.040 + .012 * sin(pi * k / 5), .040 + .012 * sin(pi * (k + 1) / 5)) if k < 4 else (.047, .004)
        hexa(m, [(-.010, a[1] - w0, a[2]), (.010, a[1] - w0, a[2]), (.004, a[1] + w0, a[2]), (-.004, a[1] + w0, a[2])], [(-.010, b[1] - w1, b[2]), (.010, b[1] - w1, b[2]), (.004, b[1] + w1, b[2]), (-.004, b[1] + w1, b[2])], ("white", .60 + .05 * k))
    m.join(chunk(.10, .16, .035, "gold", .68, .02), (0, -.08, .075))
    guard = [(0, -.07, .08), (0, -.11, .03), (0, -.11, -.05), (0, -.04, -.10)]
    m.join(tube(guard, .014, 4).set(("gold", .7), False))
    return m


def gull():
    """Looks along +Z."""
    m = Mesh()
    bar(m, (0, 0, -.42), (0, .02, .06), .16, .13, "white", .58, (0, 1, 0), 1.2); bar(m, (0, .02, .05), (0, .06, .34), .19, .15, "white", .62, (0, 1, 0), .6); bar(m, (0, .055, .33), (0, .03, .46), .06, ramp="gold", t=.6, end=.4)
    for s in (-1, 1):
        w = [(.06, .05, .16, -.14), (.55, .26, .20, -.10), (1.05, .18, .06, -.16), (1.32, .06, -.12, -.20)]
        for k, (a, b) in enumerate(zip(w, w[1:])):
            hexa(m, [(s * a[0], a[1], a[2]), (s * b[0], b[1], b[2]), (s * b[0], b[1], b[3]), (s * a[0], a[1], a[3])], [(s * a[0], a[1] + .035, a[2]), (s * b[0], b[1] + .03, b[2]), (s * b[0], b[1] + .03, b[3]), (s * a[0], a[1] + .035, a[3])], ("white", .60) if k < 2 else ("iron", .45))
    return m


def cloud(seed, puffs=8):
    """Chunky fair-weather cloud with a flat foot."""
    rng, m = random.Random(seed), Mesh()
    for k in range(puffs):
        q = k / (puffs - 1) * 2 - 1
        r = (1.25 + rng.uniform(-.2, .3)) * (1 - .55 * abs(q) ** 1.6)
        part = blob(r, "cloud", .55, seed * 20 + k, 1, .06, (1.15, .95, .9), .30)
        m.join(part, (q * 3.4 + rng.uniform(-.2, .2), r * .55 + (1 - abs(q)) * rng.uniform(.1, 1.1), rng.uniform(-.5, .5)))
    return m.bend(lambda x, y, z: (x, max(y, -.02 * abs(x)) if y > -.25 else -.02 * abs(x) - .1, z))


def shovel():
    """Stands with its blade in the sand."""
    m = Mesh()
    bar(m, (0, .05, 0), (0, 1.12, 0), .06, ramp="bleached", t=.6); bar(m, (-.13, 1.13, 0), (.13, 1.13, 0), .06, ramp="wood", t=.6)
    hexa(m, [(-.12, .10, -.012), (.12, .10, -.012), (.12, .10, .012), (-.12, .10, .012)], [(-.13, .30, -.012), (.13, .30, -.012), (.13, .30, .012), (-.13, .30, .012)], ("iron", .6))
    hexa(m, [(-.02, -.10, -.008), (.02, -.10, -.008), (.02, -.10, .008), (-.02, -.10, .008)], [(-.12, .10, -.012), (.12, .10, -.012), (.12, .10, .012), (-.12, .10, .012)], ("iron", .5))
    return m


def sand_heap(seed=1):
    m = blob(.62, "sand", .52, seed, 2, .06, (1.25, .55, .85), .12)
    return m.bend(lambda x, y, z: (x * (1 + .5 * max(0, .1 - y)), max(y, -.10), z * (1 + .5 * max(0, .1 - y))))
