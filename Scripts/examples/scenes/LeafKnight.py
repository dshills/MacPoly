"""A small knight of the woods stands guard before a mossy gate at sunrise. The knight, his sword and his shield are ready for a game."""
import uuid
from kit import *
from scenes.parts_leafknight import *
from scenes.parts_lanternexplorer import Tint, put

RIG = "Leaf Knight Rig"
EYE, AIM, LENS = (1.58, .66, 4.75), (.02, .806, 0), 60
SUN = unit((-.50, 1.12, -.86))  # toward the sun, behind the gate
GATE = (-.94, -2.50, 19)  # middle of the gate and the way it faces


def dress(s, name, mesh, uv, at=(0, 0, 0), rot=(0, 0, 0)):
    """Add a mesh with its places on the shared pictures."""
    ident = lambda q: str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}{q}"))
    smooth = [i for i, q in enumerate(mesh.smooth) if q]
    commands = [{"op": "mesh.add", "id": ident(""), "meshID": ident("/mesh"), "name": name, "positions": b64("d", (v for p in mesh.points for v in p)), "counts": b64("I", map(len, mesh.faces)),
                 "indices": b64("I", (i for q in mesh.faces for i in q)), "uvs": b64("f", (v for q in uv for c in q for v in c)), "materials": b64("I", [0] * len(mesh.faces))},
                {"op": "mesh.edit", "id": ident(""), "operation": "shadeSmooth", **({"target": "all"} if len(smooth) == len(mesh.faces) else {"faces": smooth})}]
    s.tool("automation_run", request=json.dumps({"version": 1, "label": name, "commands": commands}, separators=(",", ":")))
    s.tool("material_assign", object=name, material="Leaf Knight", slot=0)
    s.place(name, at, rot)


def knight(s):
    pieces, uv, pixel, _ = wardrobe()
    s.material("Leaf Knight", (1, 1, 1), 1, 1, emissive=[4.6, 4.6, 4.6])
    for name, path in pictures(pixel, s._temp).items(): s.tool("image_add", name=f"Leaf Knight {name}", path=str(path))
    s.tool("build_steps", label="Pictures of the Leaf Knight", steps=[{"op": "material.texture", "materialID": "Leaf Knight", "channel": channel, "imageID": f"Leaf Knight {name}"}
                                                                      for channel, name in (("baseColor", "Color"), ("normal", "Relief"), ("metallicRoughness", "Gloss"), ("emissive", "Glow"))])
    bones, rest = {n: w for n, (_, w) in parts().items()}, bind()
    body, places, shares = Mesh(), [], []
    for name, m in pieces.items():
        if name in ("Sword", "Shield"): continue
        body.join(m); places += uv[name]; shares += [bones[name](p) for p in m.points]
    body.points = skinned(body.points, shares, rest)
    dress(s, "Leaf Knight", body, places)
    skeleton(s, RIG, rest)
    weigh(s, "Leaf Knight", RIG, shares)
    for name, side in (("Sword", "R"), ("Shield", "L")):
        at, turn = held(side, rest)
        dress(s, name, pieces[name], uv[name], at, euler(turn))
        s.tool("object_attach_to_bone", action="attach", object=name, bone=f"Hand.{side}", character="Leaf Knight")
    for clip, (frames, move) in CLIPS.items(): animate(s, RIG, clip, frames, move, rest)
    s.tool("animation_clip", clip="Idle", activate=True)


def game_ready(s):
    """Simpler versions for far away, and shapes for touching."""
    levels = [{"triangles": .5, "below": .35}, {"triangles": .25, "below": .15}]
    s.tool("game_asset_set", objects=["Leaf Knight"], levels=levels, collision=[{"shape": "capsule", "radius": .24, "height": 1.08, "center": [0, .54, 0]}])
    s.tool("game_asset_set", objects=["Sword"], levels=levels, collision=[{"shape": "box"}])
    s.tool("game_asset_set", objects=["Shield"], levels=levels, collision=[{"shape": "convex"}])


# ---- The stage -----------------------------------------------------------------
def gate_place(x, y, z=0.0):
    """From the gate's own directions (x across, z toward the camera) into the scene."""
    a = GATE[2] * pi / 180
    return (GATE[0] + x * cos(a) + z * sin(a), y, GATE[1] - x * sin(a) + z * cos(a))


def ground(x, z):
    return (.035 * noise(x * .9, z * .9, 0, 3) + .012 * noise(x * 3.1, z * 3.1, 0, 4)) * smoothstep(.45, 1.4, hypot(x, z)) + .07 * smoothstep(.8, 5, off_path(x, z))


def off_path(x, z): return abs(x - .356 * z - .10 * sin(z * 1.3) * smoothstep(.6, 2, abs(z)))


STONE_EDGE = (.42, .43, .34)
STONE, STONE_LIGHT, STONE_LOW, MOSS, MOSS_LIGHT = (.115, .130, .120), (.235, .240, .200), (.046, .060, .055), (.036, .068, .013), (.095, .150, .028)


def stone_color(p, n, seed=0):
    x, y, z = p
    c = mix(STONE, STONE_LIGHT, clamp(.35 + .35 * n[1] + .55 * noise(x * 4, y * 4, z * 4, 11 + seed)))
    c = mix(STONE_LOW, c, smoothstep(-.1, .9, y) * .6 + .4)
    moss = clamp(smoothstep(.25, .8, n[1] + .16 + .55 * noise(x * 3.2, y * 3.2, z * 3.2, 5)) + smoothstep(.35, .0, y) * (.5 + .7 * noise(x * 5, y * 5, z * 5, 6)))
    return mix(c, mix(MOSS, MOSS_LIGHT, clamp(.4 + .6 * noise(x * 9, y * 9, z * 9, 7))), moss * .92)


def paint_stone(m, seed=0):
    total = [(0, 0, 0)] * len(m.points)
    for f in m.faces:
        n = m.normal(f)
        for i in f: total[i] = add(total[i], n)
    m.colors = [stone_color(p, unit(n), seed) for p, n in zip(m.points, total)]
    return m


HALF, SPRING, RING, DEEP = .98, .86, .38, .62  # the opening of the gate: half its width, where the round begins, stone height, depth


def block(out, place, w, h, d, rng, fine=2, tight=.004):
    """One hewn stone: worn edges, two or three knocked corners, a little crooked. place() sets it into the wall."""
    b = box(w - tight, h - tight, d, rng.uniform(.026, .044), fine); seed = rng.randrange(99); skew = [rng.uniform(-.010, .010) for _ in range(3)]
    chips = [((rng.choice((-1, 1)) * w / 2, rng.choice((-1, 1)) * h / 2, d / 2 * rng.choice((1, 1, -1))), rng.uniform(.06, .13), rng.uniform(.25, .5)) for _ in range(3)]
    done, lot = [], (rng.random(), rng.random()); half = (w - tight) / 2, (h - tight) / 2, d / 2; flat = [[abs(abs(v) - e) < 1e-4 for v, e in zip((x, y - h / 2 + tight / 2, z), half)] for x, y, z in b.points]
    for q in b.faces:
        n = b.normal(q); k = max(range(3), key=lambda i: abs(n[i])); i, j = ((2, 1), (0, 2), (0, 1))[k]
        out.flow.append([(b.points[c][i] + lot[0], lot[1] - b.points[c][j]) for c in q])
    out.worn += [0 if any(v) and fine > 1 else 1 if fine > 1 else .3 for v in flat]
    for x, y, z in b.points:
        y -= h / 2
        for c, reach, deep in chips:
            k = deep * smoothstep(reach, 0, length(sub((x, y, z), c))); x, y, z = x - c[0] * k * min(1, .16 / w), y - c[1] * k * min(1, .16 / h), z - c[2] * k * .30
        done.append(place((x + .008 * noise(x * 6, y * 6, z * 6, seed) + skew[0] * y / h, y + .008 * noise(x * 7, z * 7, y * 5, seed + 1) + skew[1] * x / w, z + .022 * noise(x * 5, y * 5, z * 5, seed + 2) + skew[2])))
    b.points = done; out.join(b)


def courses():
    """The stones of the wall on one side, from the gate outward: [(from, to, [heights], how far back)]"""
    out = {}
    for side in (-1, 1):
        rng, x, rows = random.Random(40 + side), HALF + .53, []
        for c in range(9):
            w = rng.choice((.34, .46, .55, .62, .78)); top = max(.32, 1.98 - .17 * c - .20 * (c > 3) + rng.uniform(-.14, .14)); y, stack = -.08, []
            while y < top: h = rng.choice((.17, .22, .25, .30, .38)); stack.append((y, h)); y += h
            rows.append((x, x + w, stack, .02 + .02 * c)); x += w
        out[side] = rows
    return out


def gate():
    """An old round arch between two broken walls, with dark mortar behind the stones."""
    rng, m = random.Random(4), Tint(); n = 11; m.flow, m.worn = [], []
    shares = [1 + (.16 if i % 2 else -.10) * rng.random() for i in range(n)]; shares[n // 2] = 1.12; total = sum(shares); at = 0
    for i, share in enumerate(shares):
        key = i == n // 2; a = pi * (at + share / 2) / total; at += share; high = RING + (.09 if key else rng.uniform(-.05, .03)); r = HALF + high / 2 - (.035 if key else 0); width = pi * (HALF + RING / 2) * share / total
        def place(p, a=a, r=r, push=.045 * key):
            k = (r + p[1]) / (HALF + RING / 2)  # wedges
            return gate_place(-cos(a) * (r + p[1]) + sin(a) * p[0] * k, SPRING + sin(a) * (r + p[1]) + cos(a) * p[0] * k, p[2] + push)
        block(m, place, width, high, DEEP, rng, 2)
    for side in (-1, 1):
        y = -.06
        for k, h in enumerate((.30, .20, .27, .19)):
            block(m, lambda p: gate_place(side * (HALF + .25) + p[0], y + h / 2 + p[1], p[2]), .56 + .10 * (k == 0) + .05 * (k % 2), h, DEEP + .10 * (k == 0), rng, 2); y += h
        for k in range(5):  # stones that fill the corner between the arch and the wall
            low = .90 + .23 * k; inner = sqrt(max(0, 1.33 ** 2 - (low - SPRING) ** 2)); w = HALF + .55 - inner; parts = 1 if w < .5 else 2; cut = rng.uniform(.38, .62)
            for u, v in ((0, 1),) if parts == 1 else ((0, cut), (cut, 1)): block(m, lambda p: gate_place(side * (inner + w * (u + v) / 2) + p[0], low + .115 + p[1], p[2] - .05), w * (v - u), .23, .50, rng)
        for column, (x0, x1, stack, away) in enumerate(courses()[side]):
            for y, h in stack: block(m, lambda p: gate_place(side * (x0 + x1) / 2 + p[0], y + h / 2 + p[1], p[2] - away), x1 - x0, h, .46, rng, 1 if column > 2 else 2)
    paint_stone(m); m.colors = [mix(c, mul(STONE_EDGE, .7 + .6 * noise(p[0] * 5, p[1] * 5, p[2] * 5, 21)), .62 * w * clamp(.75 + noise(p[0] * 9, p[1] * 9, p[2] * 9, 22))) for c, w, p in zip(m.colors, m.worn, m.points)]
    for more in (carving(), mortar()): m.join(more); m.flow += [[(more.points[i][0], -more.points[i][1]) for i in q] for q in more.faces]
    return m


def carving():
    """A small leaf cut into the keystone: almost flat, its groove, blade and veins are painted."""
    base, front, m, rows = SPRING + HALF + .035, DEEP / 2 + .058, Tint(), []; stone, groove, blade = mul(STONE_LIGHT, .95), mul(STONE_LOW, .75), mix(STONE_LIGHT, STONE_EDGE, .58)
    across = (-1, -.88, -.74, -.66, -.44, -.22, -.055, 0, .055, .22, .44, .66, .74, .88, 1)
    for k in range(21):
        t = k / 20; half = .125 * max(.02, sin(pi * t ** .80)) ** .9; row = []
        for u in across:
            a = abs(u); inner = smoothstep(.02, .12, t) * smoothstep(1, .93, t); vein = max(smoothstep(.09, .02, a), .55 * smoothstep(.62, .95, abs(((t * 5.5 - a * 1.1) % 1) - .5) * 2) * smoothstep(.70, .5, a)) * inner
            c = mix(blade, mul(blade, .80), a / .7) if a < .70 else groove if a < .90 else mix(groove, stone, .75)
            if a < .70: c = mix(mix(groove, c, inner), groove, .75 * vein)
            m.now = c; row.append(m.point(gate_place(u * half + .008 * sin(pi * t), base + .30 * t, front + (.003 * (1 - a) * inner if a < .70 else -.002 if a < .9 else 0))))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for i in range(len(across) - 1): m.face((a[i], a[i + 1], b[i + 1], b[i]), 0, True)
    return m


def mortar():
    """One dark body inside the gate and the walls, so no light comes through the joints."""
    m = Tint((.011, .014, .010))
    def sheet(columns, z0, z1):
        """columns: (x, low, high) from left to right"""
        rows = [[m.point(gate_place(x, y, z)) for x, y, z in ((x, lo, z1), (x, hi, z1), (x, hi, z0), (x, lo, z0))] for x, lo, hi in columns]
        for a, b in zip(rows, rows[1:]):
            for i in range(4): j = (i + 1) % 4; m.face((a[i], b[i], b[j], a[j]), 0)
        m.face(rows[0], 0); m.face(rows[-1][::-1], 0)
    arch = []
    for i in range(-22, 23):
        x = i * 1.50 / 22; inside = HALF + .055; low = SPRING + sqrt(max(0, inside ** 2 - x * x)) if abs(x) < inside else -.1
        high = max(SPRING + sqrt(max(0, 1.29 ** 2 - x * x)), 2.0 if abs(x) > 1.0 else 0); arch.append((x, low, high))
    cut = HALF + .055
    for side in (-1, 1): arch += [(side * cut, SPRING, 2.0), (side * (cut + .001), -.1, 2.0)]
    sheet(sorted(arch), -.22, .10)
    for side, rows in courses().items():
        for x0, x1, stack, away in rows:
            a, b = sorted((side * (x0 - .03), side * (x1 + (.03 if x1 < rows[-1][1] else -.04)))); y, h = stack[-1]; sheet([(a, -.1, y + h - .05), (b, -.1, y + h - .05)], -away - .15, .16 - away)
    return m


def cushion(m, x0, x1, y, front, deep, hang, seed):
    """Moss that lies on a ledge and hangs over its edge in round lobes. The front of the stone is at z = front."""
    rng = random.Random(seed); lobes, x = [], x0 + .02
    while x < x1 - .03: w = rng.uniform(.05, .12); lobes.append((x + w * .45, w * .62, rng.choice((.35, .55, .8, 1.0)))); x += w * .9
    n, rows = max(8, int((x1 - x0) / .034)), []
    for i in range(n + 1):
        u = i / n; x = lerp(x0, x1, u); end = min(1, 3.2 * sqrt(max(0, u * (1 - u)))) ** .8
        lobe, share = max(((sqrt(max(0, 1 - ((x - c) / w) ** 2)), k) for c, w, k in lobes), key=lambda t: t[0] * t[1]); drop = end * (.018 + hang * lobe * share); bulge = end * (.016 + .030 * lobe)
        puff = end * (.030 + .016 * lobe + .012 * noise(x * 11, seed, 0, 5)); back = deep * (.5 + .5 * end); row = []
        for z, up, light in ((front - back, -.015, .15), (front - back * .75, puff * .7, .7), (front - back * .40, puff * 1.1, .95), (front - .03, puff, 1.0), (front + bulge * .7, puff * .45, .85), (front + bulge, -drop * .30, .58), (front + bulge * .85, -drop * .72, .34), (front + bulge * .3, -drop, .14), (front - .02, -drop, .04)):
            soft = noise(x * 34, z * 34, (y + up) * 34, 9); tip = clamp(light + .30 * soft - .22 * (1 - lobe) * (light < .9))
            m.now = mix((.016, .034, .007), (.150, .225, .030), tip ** 1.3); row.append(m.point(gate_place(x, y + up + .010 * soft * end, z + .010 * soft * end)))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for i in range(8): m.face((a[i + 1], b[i + 1], b[i]), 0, True); m.face((a[i], a[i + 1], b[i]), 0, True)


def moss():
    m = Tint(); foot = DEEP / 2 + .062
    for x0, x1, hang, seed in ((-1.53, -1.12, .13, 1), (1.00, 1.30, .08, 2), (1.36, 1.56, .11, 3)): cushion(m, x0, x1, .235, foot, .12, hang, seed)
    for x0, x1, hang, seed in ((-1.50, -.98, .15, 4), (1.06, 1.50, .19, 5)): cushion(m, x0, x1, 2.045, .215, .30, hang, seed)
    for side, rows in courses().items():
        for k, (x0, x1, stack, away) in enumerate(rows):
            if k in (0, 1, 3, 4, 6, 8):
                y, h = stack[-1]; a, b = sorted((side * (x0 + .02), side * (x1 - .02 - .10 * (k % 2)))); cushion(m, a, b, y + h - .008, .245 - away, .26, .10 + .05 * (k % 3), 10 + k + 20 * side)
    return m


def slab_places():
    rng, out = random.Random(8), []
    for i in range(12):
        z = 2.0 - .62 * i; mid = .356 * z + .10 * sin(z * 1.3) * smoothstep(.6, 2, abs(z))
        for side in (-.30, .27) if i % 2 else (-.52, .0, .53): out.append((mid + side + rng.uniform(-.04, .04), z + side * .2 + rng.uniform(-.04, .04), rng.uniform(.20, .27), rng.uniform(.22, .285)))
    return out


def slabs():
    """Old flat stones, sunk into the earth, on the way through the gate."""
    rng, m = random.Random(8), Tint(); count = 13
    for x, z, w, d in slab_places():
        wob = [1 + .15 * rng.uniform(-1, 1) for _ in range(count)]; tilt = (rng.uniform(-.02, .02), rng.uniform(-.02, .02)) if hypot(x, z) > .6 else (0, 0); y0 = ground(x, z); shade = rng.uniform(.75, 1.15); rows = []
        for k, y in ((1.03, -.04), (1.0, -.004), (.94, .003), (.60, .004)):
            row = []
            for j in range(count):
                a = -tau * j / count; px, pz = x + w * k * wob[j] * cos(a), z + d * k * wob[j] * sin(a)
                m.now = mul(mix(mix((.095, .100, .085), (.215, .215, .175), clamp(.5 + .6 * noise(px * 7, pz * 7, 0, 2) + .3 * noise(px * 22, pz * 22, 0, 3))), MOSS, clamp((.75 if k > .99 else .30 if k > .9 else 0) + .5 * noise(px * 6, pz * 6, 0, 12))), shade); row.append(m.point((px, y0 + y + (px - x) * tilt[0] + (pz - z) * tilt[1], pz)))
            rows.append(row)
        for a, b in zip(rows, rows[1:]):
            for j in range(count): k = (j + 1) % count; m.face((a[j], a[k], b[k], b[j]), 0, True)
        m.face(rows[-1], 0, True)
    m.flow = [[(m.points[i][0], m.points[i][2]) for i in q] for q in m.faces]
    return m


def earth():
    m = Tint(); rows = []; around = 60
    for i in range(33):
        r = 9.5 * (i / 32) ** 1.6; row = []
        for j in range(around):
            a = tau * j / around; x, z = -.2 + r * sin(a), r * cos(a)
            soft = .5 + .5 * noise(x * 1.7, z * 1.7, 0, 9); fine = noise(x * 8, z * 8, 0, 10)
            m.now = mix(mix((.014, .032, .009), (.036, .076, .016), clamp(soft + .3 * fine)), (.030, .024, .015), clamp(smoothstep(.85, .30, off_path(x, z)) - .30 * fine)); m.now = mix(m.now, (.006, .015, .012), .8 * smoothstep(2.2, 6.5, hypot(x, z)))
            row.append(m.point((x, ground(x, z) - .008 + .006 * fine * min(1, r), z)))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for j in range(around):
            k = (j + 1) % around; m.face((a[j], b[j], b[k], a[k]) if a is not rows[0] else (a[0], b[j], b[k]), 0, True)
    return m


def stone_picture(n=512):
    """Weathered stone that repeats without a seam, one meter wide: grain, cracks, chips and lichen, to be tinted by the stone's own color."""
    rng = random.Random(77); deep, pale = [0.0] * (n * n), [0.0] * (n * n)
    def dab(field, x, y, r, amount):
        for j in range(int(y - r), int(y + r) + 2):
            for i in range(int(x - r), int(x + r) + 2):
                k = (j % n) * n + i % n; v = amount * smoothstep(r, r * .35, hypot(i - x, j - y))
                if v > field[k]: field[k] = v
    def crack(x, y, a, steps, r):
        for i in range(steps):
            a += rng.gauss(0, .24); x, y = x + 1.6 * cos(a), y + 1.6 * sin(a); w = max(.8, r * (1 - i / steps)); dab(deep, x, y, w + .5, .95); dab(pale, x + 1.3, y + 1.9, w + .4, .55)
            if rng.random() < .018 and steps > 40: crack(x, y, a + rng.choice((-1, 1)) * rng.uniform(.6, 1.1), steps // 3, r * .7)
    for _ in range(11): crack(rng.random() * n, rng.random() * n, tau * rng.random(), rng.randrange(50, 120), rng.uniform(1.3, 2.4))
    for _ in range(46):  # chips: a dark dent with a light lower edge
        x, y, r = rng.random() * n, rng.random() * n, rng.uniform(2.5, 8); dab(pale, x + r * .25, y + r * .4, r, .5); dab(deep, x, y, r * .85, .55)
    spots = []
    for _ in range(13):  # lichen grows in groups of rosettes
        x, y = rng.random() * n, rng.random() * n
        for _ in range(rng.randrange(4, 9)): spots.append((x + rng.gauss(0, 26), y + rng.gauss(0, 20), rng.uniform(5, 17), rng.random()))
    grown = {}
    for x, y, r, tone in spots:
        for j in range(int(y - r * 1.4), int(y + r * 1.4) + 1):
            for i in range(int(x - r * 1.4), int(x + r * 1.4) + 1):
                d = hypot(i - x, j - y) / (r * (1 + .32 * noise(i * .11, j * .11, tone * 9, 4))); v = smoothstep(1, .82, d) * (.55 + .45 * smoothstep(.25, .8, d)); k = (j % n) * n + i % n
                if v > grown.get(k, (0, 0))[0]: grown[k] = v, tone
    def soft(i, j, f, seed):  # noise without a seam
        a, b = smoothstep(.75, 1, i / n), smoothstep(.75, 1, j / n); g = lambda x, y: noise(x * f, y * f, 0, seed); v = g(i, j)
        if a: v = lerp(v, g(i - n, j), a)
        if b: v = lerp(v, lerp(g(i, j - n), g(i - n, j - n), a) if a else g(i, j - n), b)
        return v
    rows = []
    for j in range(n):
        row = bytearray(1)
        for i in range(n):
            k = j * n + i; v = .60 + .16 * soft(i, j, .016, 1) + .12 * soft(i, j, .06, 2) + .10 * soft(i, j, .24, 3); v = (v + .20 * pale[k] * (1 - deep[k])) * (1 - .80 * deep[k]); c = (v, v, v)
            if k in grown: g, tone = grown[k]; c = mix(c, mul(mix((.86, 1.0, .72), (1.0, .88, .48), tone > .72), .75 + .5 * v - .2), .72 * g * (1 - .7 * deep[k]))
            row += bytes(int(255 * clamp(q) ** (1 / 2.2) + .5) for q in c)
        rows.append(bytes(row))
    return rows, n


def blades(m, x, z, count, high, rng, light, spread=.06):
    for _ in range(count):
        a, lean, h = tau * rng.random(), rng.uniform(.1, .7), high * rng.uniform(.6, 1.2); px, pz = x + rng.gauss(0, spread), z + rng.gauss(0, spread); w = .007 + .004 * rng.random()
        y = -.02; c = mix((.045, .085, .016), light, rng.random()); q = []
        for t, k in ((0, 1), (.55, .75)):
            m.now = mul(c, .45 + .55 * t); g = lean * h * t * t
            q.append([m.point((px + cos(a) * g + e * w * k * sin(a), y + h * t, pz + sin(a) * g - e * w * k * cos(a))) for e in (-1, 1)])
        m.now = c; tip = m.point((px + cos(a) * lean * h, y + h * .95, pz + sin(a) * lean * h))
        m.face((q[0][0], q[0][1], q[1][1], q[1][0]), 0, True); m.face((q[1][0], q[1][1], tip), 0, True)


def foliage(m, p, way, size, rng, colors, flat=.5):
    """One small bent leaf."""
    d = unit(way); side = unit(cross(d, (rng.uniform(-flat, flat), 1, rng.uniform(-flat, flat)))); up = cross(side, d); c = mix(colors[0], colors[1], rng.random())
    at = lambda t, k, lift: m.point(add(p, add(mul(d, size * t), add(mul(side, k * size), mul(up, size * lift)))))
    m.now = mul(c, .7); a = at(0, 0, 0); m.now = c; l, r = at(.30, -.33, .11), at(.30, .33, .11); l2, r2 = at(.68, -.21, .03), at(.68, .21, .03)
    m.now = mix(c, colors[1], .5); t = at(1, 0, -.14); m.face((a, r, r2, t), 0); m.face((a, t, l2, l), 0)


def tuft(seed, count=25, high=.13, spread=.13):
    rng, m = random.Random(seed), Tint()
    blades(m, 0, 0, count, high, rng, (.17, .28, .045), spread)
    return m


def fern(seed):
    rng, m = random.Random(seed), Tint()
    for i in range(8):
        a = tau * i / 8 + rng.uniform(-.2, .2); l = .46 * rng.uniform(.8, 1.15)
        for j in range(3, 14):
            t = j / 13; q = (cos(a) * l * t, l * (1.25 * t - .95 * t * t), sin(a) * l * t)
            for e in (-1, 1): foliage(m, q, (cos(a) * .5 - e * sin(a), .05, sin(a) * .5 + e * cos(a)), .16 * sin(pi * min(1, t * .85 + .12)) + .012, rng, ((.08, .17, .03), (.22, .38, .07)), .1)
    return m


def flowers(seed, color):
    """A handful of small starry flowers on thin stems."""
    rng, m = random.Random(seed), Tint()
    for _ in range(9):
        x, z, h = rng.gauss(0, .11), rng.gauss(0, .09), rng.uniform(.09, .17); lean = (rng.uniform(-.03, .03), rng.uniform(-.01, .05)); top = (x + lean[0], h, z + lean[1])
        m.now = (.05, .10, .02); a, b = m.point((x - .003, -.02, z)), m.point((x + .003, -.02, z)); c, d = m.point(add(top, (.002, 0, 0))), m.point(add(top, (-.002, 0, 0))); m.face((a, b, c, d), 0)
        up = unit((lean[0] * 5 + rng.uniform(-.3, .3), 1, .75)); u = unit(cross(up, (0, 0, 1))); v = cross(up, u); size = rng.uniform(.017, .024); spin = rng.random()
        for i in range(5):
            q = tau * (i + spin) / 5; way = add(mul(u, cos(q)), mul(v, sin(q))); side = add(mul(u, -sin(q)), mul(v, cos(q)))
            m.now = mul(color, .75); o = m.point(add(top, mul(up, .001))); m.now = color; l, r = (m.point(add(top, add(mul(way, size * .75), add(mul(side, e * size * .42), mul(up, .004))))) for e in (-1, 1)); t = m.point(add(top, mul(way, size * 1.15))); m.face((o, l, t, r), 0)
        m.now = (.75, .42, .05); ring = [m.point(add(top, add(mul(up, .006), mul(add(mul(u, cos(tau * i / 5)), mul(v, sin(tau * i / 5))), size * .27)))) for i in range(5)]; m.face(ring, 0)
    return m


def fallen():
    """Dry leaves blown onto the path and against the stones."""
    rng, m = random.Random(17), Tint(); n = 0
    while n < 85:
        x, z = rng.uniform(-2.6, 2.4), rng.uniform(-2.0, 2.3)
        if hypot(x, z) < .34 or rng.random() > (.9 if off_path(x, z) < .8 else .45): continue
        n += 1; a = tau * rng.random(); colors = rng.choice((((.16, .075, .018), (.34, .17, .035)), ((.20, .12, .025), (.38, .27, .06)), ((.09, .10, .020), (.20, .21, .04))))
        foliage(m, (x, ground(x, z) + .012 + .008 * rng.random(), z), (cos(a), rng.uniform(-.05, .12), sin(a)), rng.uniform(.055, .095), rng, colors, .25)
    return m


FERNS = ((-1.72, .62, 1), (1.78, .60, .95), (2.6, .75, 1.1), (-2.6, .8, 1.15), (-3.7, .9, 1.2), (3.6, .9, 1.2), (-4.6, 1.9, 1.2), (4.5, 2.2, 1.2))


def plants(s):
    """Grass that thins toward the path, tufts at the edges of its stones, ferns and flowers; a few shapes shared by many."""
    rng = random.Random(21); made = {}
    def stand(kind, make, x, z, k, turn):
        n = made[kind] = made.get(kind, 0) + 1; variants = 3 if kind == "Grass" else 2; at = (x, ground(x, z) - .004, z); name = f"Stage {kind} {n}"
        if n <= variants: put(s, name, make(n), "Stage Green", at, (0, 0, 0), (k,) * 3)
        else: s.instance(f"Stage {kind} {1 + n % variants}", name, at, (0, turn, 0), k)
    n = 0
    while n < 200:
        x, z = rng.uniform(-5.4, 4.8), rng.uniform(-3.0, 2.7); far = off_path(x, z)
        if rng.random() > smoothstep(.40, 1.10, far) * (1 if abs(x) < 3.4 else .55): continue
        n += 1; stand("Grass", lambda i: tuft(i), x, z, lerp(.55, 1.15, smoothstep(.45, 1.3, far)) * rng.uniform(.8, 1.2), 77 * n)
    for x, z, w, d in slab_places():
        if hypot(x, z) < .30: continue
        for a in (rng.uniform(0, tau), rng.uniform(0, tau)):
            if z > -2.2 and hypot(x + w * cos(a), z + d * sin(a)) > .42: stand("Edge Grass", lambda i: tuft(30 + i, 13, .06, .045), x + w * 1.02 * cos(a), z + d * 1.02 * sin(a), rng.uniform(.7, 1.3), 57 * len(made) + 360 * rng.random())
    for i, (x, z, k) in enumerate(FERNS): x, _, z = gate_place(x, 0, z); stand("Fern", lambda i: fern(i), x, z, k, 131 * i)
    for x, z in ((-1.18, .62), (-1.42, .42), (-1.02, .36)): stand("White Flowers", lambda i: flowers(i, (.72, .70, .56)), x, z, 1, 80 * x * 9)
    for x, z in ((1.30, -.30), (1.52, -.10), (1.62, 1.10), (1.80, .92)): stand("Blue Flowers", lambda i: flowers(5 + i, (.26, .30, .62)), x, z, 1, 60 * x * 9)
    put(s, "Stage Fallen Leaves", fallen(), "Stage Green")


def creepers():
    """Ivy on the gate."""
    rng, m = random.Random(21), Tint()
    ivy = ((.035, .075, .018), (.120, .215, .035))
    for x0, y0, long in ((-1.32, 1.72, 1.15), (-1.05, 1.98, .75), (1.22, 1.80, 1.05), (.74, 2.10, .50), (1.75, 1.60, 1.0), (-1.95, 1.55, .9), (-.35, 2.26, .34), (2.6, 1.3, .8), (-2.8, 1.35, .9)):
        x, y = x0, y0
        while y > y0 - long:
            y -= .022; x += rng.gauss(0, .016)
            foliage(m, gate_place(x + rng.gauss(0, .055), y, .36 + rng.uniform(0, .05)), (rng.uniform(-.7, .7), -1.0, .8), rng.uniform(.060, .105), rng, ivy)
    return m


def twig():
    rng, m = random.Random(30), Tint()
    for _ in range(80):
        foliage(m, (rng.gauss(0, .27), rng.gauss(0, .10), rng.gauss(0, .22)), (rng.uniform(-1, 1), -.9, rng.uniform(-1, 1)), rng.uniform(.10, .16), rng, ((.05, .11, .015), (.24, .40, .05)), .8)
    return m


def canopy(s):
    """Twigs that hang into the picture from above."""
    for i, (x, y, z, k) in enumerate(((-1.42, 1.98, -.6, .85), (-1.02, 2.16, -.9, .7), (1.62, 1.98, .1, .85), (1.36, 2.10, -.5, .7), (2.5, 2.1, -.6, 1.1), (-3.0, 2.2, -.9, 1.1), (3.4, 2.1, -.3, 1.2), (-3.9, 2.2, -.4, 1.2))):
        if i == 0: put(s, "Stage Twig 1", twig(), "Stage Green", (x, y, z), (0, 0, 0), (k,) * 3)
        else: s.instance("Stage Twig 1", f"Stage Twig {i + 1}", (x, y, z), (0, 97 * i, 0), k)


def morning(wide=1536, high=344):
    """The wood in the light behind the gate, painted softly in three depths of trunks, as the camera sees it: across by compass angle, up by slope."""
    rng = random.Random(3); layers = []
    for count, wide_, soft, pale, dark, amount in ((46, (.45, .9), .42, (.012, .030, .033), (.016, .038, .040), .75), (30, (.7, 1.5), .20, (.008, .020, .023), (.006, .015, .018), .88), (13, (1.5, 2.6), .12, (.003, .008, .010), (.002, .006, .008), .95)):
        layers.append([(-98 + 196 * (i + rng.random()) / count, rng.uniform(*wide_), mix(pale, dark, rng.random()), soft, amount, rng.uniform(-7, 7), rng.random() * 9) for i in range(count)])
    layers[2] = [t for t in layers[2] if not -4 < t[0] < 10]  # room for the patch of light beside his crest
    layers[1] += [(-2.9, .55, (.007, .018, .021), .16, .85, 3, 1), (7.0, .6, (.007, .018, .021), .16, .8, -4, 2)]; layers[2] += [(-6.3, 1.0, (.003, .009, .011), .10, .95, -3, 4), (10.4, 1.3, (.003, .009, .011), .10, .95, 4, 5)]
    spots = [(rng.uniform(-90, 90), rng.uniform(.02, .34), rng.uniform(.7, 2.4), rng.random()) for _ in range(60)]; rows = []
    turns = [lerp(-100, 100, i / (wide - 1)) for i in range(wide)]
    near = [[[t for t in layer if abs(turn - t[0]) < t[1] * 1.7 + 2.6] for layer in layers] for turn in turns]; lit = [[q for q in spots if abs(turn - q[0]) < q[2]] for turn in turns]
    fars = [exp(-((turn + 1) / 46) ** 2) for turn in turns]; glows = [exp(-((turn - 3.9) / 2.5) ** 2) for turn in turns]
    for j in range(high):
        slope = lerp(.36, -.12, j / (high - 1)); row = bytearray(1); mist = smoothstep(.10, -.05, slope); gy = exp(-((slope - .125) / .055) ** 2); lift = smoothstep(-.10, .15, slope); crown = smoothstep(.13, .33, slope)
        for i in range(wide):
            turn, far, g = turns[i], fars[i], glows[i] * gy
            c = mix((.006, .017, .021), (.022, .054, .055), clamp(.5 + .42 * noise(turn * .13, slope * 9, 0, 2)) * (.35 + .65 * far)); c = add(c, mul((1.0, .70, .24), .34 * g))
            for k, layer in enumerate(near[i]):
                for at, w, tone, soft, amount, lean, seed in layer:
                    w *= 1 + .55 * smoothstep(.0, -.08, slope); d = abs(turn - at - lean * (slope - .1) - .14 * w * sin(slope * 17 + seed)) - w * (1 - .8 * (slope + .1))
                    if d < soft: c = mix(c, add(tone, mul((.50, .34, .13), .30 * g)), amount * smoothstep(soft, -soft, d) * (1 - .55 * mist * (k < 2)))
                c = mix(c, (.036, .074, .072), (.40, .28, .12)[k] * mist)  # mist gathers between them
            if crown > 0:
                leafy = noise(turn * .42, slope * 26, 0, 5) + .5 * noise(turn * 1.1, slope * 66, 0, 6); c = mix(c, mix((.007, .020, .018), (.030, .072, .040), clamp(.5 + .6 * leafy) * far), crown * smoothstep(-.35, .30, leafy) * .8)
            c = add(c, mul((.020, .042, .036), far * lift))
            for at, up, w, tone in lit[i]:
                d = hypot(turn - at, (slope - up) * 57) / w
                if d < 1: c = add(c, mul((.20, .34, .16), (.05 + .14 * tone) * smoothstep(1, .60, d) * (.25 + .75 * far)))
            row += bytes(int(255 * clamp(v) ** (1 / 2.2) + .5) for v in c)
        rows.append(bytes(row))
    return rows, wide


def stage(s):
    for name, rough in (("Stage Stone", .86), ("Stage Earth", 1), ("Stage Green", .80)): s.material(name, (1, 1, 1), rough, doubleSided=name == "Stage Green", **({"emissive": [.010, .018, .003]} if name == "Stage Green" else {"ior": 1.05} if name == "Stage Earth" else {}))
    rows, wide = stone_picture(); path = s._temp / "Old Stone.png"; save_png(path, rows, wide); s.tool("image_add", name="Old Stone", path=str(path))
    s.tool("build_steps", label="Old Stone", steps=[{"op": "material.texture", "materialID": "Stage Stone", "channel": "baseColor", "imageID": "Old Stone"}])
    put(s, "Stage Ground", earth(), "Stage Earth"); put(s, "Stage Path", slabs(), "Stage Stone"); put(s, "Stage Gate", gate(), "Stage Stone"); put(s, "Stage Moss", moss(), "Stage Green")
    plants(s); put(s, "Stage Ivy", creepers(), "Stage Green"); canopy(s)
    rows, wide = morning(); path = s._temp / "Morning Wood.png"; save_png(path, rows, wide)
    s.tool("image_add", name="Morning Wood", path=str(path)); s.material("Stage Morning", (0, 0, 0), 1, emissive=[1.0] * 3, doubleSided=True)
    s.tool("build_steps", label="Morning Wood", steps=[{"op": "material.texture", "materialID": "Stage Morning", "channel": "emissive", "imageID": "Morning Wood"}])
    m, look = Tint(), atan2(AIM[0] - EYE[0], EYE[2] - AIM[2]); m.flow = []; far = 9.6
    ends = []
    for i in range(41):
        turn = -100 + 5 * i; a = look + turn * pi / 180
        ends.append([(m.point((EYE[0] + far * sin(a), EYE[1] + far * q, EYE[2] - far * cos(a))), (clamp((turn + 100) / 200, .001, .999), (.36 - q) / .48)) for q in (-.115, .355)])
    for a, b in zip(ends, ends[1:]): q = (a[0], b[0], b[1], a[1]); m.face([v[0] for v in q], 0, True); m.flow.append([v[1] for v in q])
    put(s, "Stage Backdrop", m, "Stage Morning")
    ident = str(uuid.uuid5(uuid.NAMESPACE_URL, s.name + "Stage Sunbeam"))
    s.tool("automation_run", request=json.dumps({"version": 1, "label": "Sunbeam", "commands": [{"op": "material.add", "materialID": ident, "name": "Stage Sunbeam", "settings": {"baseColor": [1, 1, 1, 1], "roughness": 1, "emissive": [1.10, .80, .34], "alphaMode": "blend", "doubleSided": True}}]}))
    put(s, "Stage Sunbeams", beams(), "Stage Sunbeam")


def in_opening(p):
    """1 where the camera sees a point inside the opening of the gate, 0 where stones are behind it: a sheet of light over stone turns to specks."""
    o = gate_place(0, 0, DEEP / 2); across, out = sub(gate_place(1, 0, 0), gate_place(0, 0, 0)), sub(gate_place(0, 0, 1), gate_place(0, 0, 0))
    a, b = dot(sub(EYE, o), out), dot(sub(p, o), out); q = add(EYE, mul(sub(p, EYE), a / (a - b))); x = dot(sub(q, o), across)
    return smoothstep(HALF - .04, HALF - .34, hypot(x, max(0, q[1] - SPRING)))


def beams():
    """Soft bands of light that fall through the gate; the strongest ends on his crest."""
    m = Tint((1, .8, .4, 0)); toward = unit(sub(EYE, (0, 1.2, 0))); side = unit(cross(SUN, toward)); out = sub(gate_place(0, 0, 1), gate_place(0, 0, 0))
    for at, long, wide, strong in (((.12, .97, .02), 1.7, .24, .17), ((-.62, .55, -.95), 2.3, .20, .09), ((.55, .75, -1.25), 2.0, .16, .08), ((-1.15, .85, -1.5), 1.9, .22, .07)):
        rows = []
        for t in (0, .08, .16, .24, .32, .40, .48, .56, .64, .76, .9):
            c = add(at, mul(SUN, long * t)); row = []
            for u in (-1, -.75, -.5, -.25, 0, .25, .5, .75, 1):
                p = add(c, mul(side, u * wide * (1 + .5 * t))); free = dot(sub(p, gate_place(0, 0, DEEP / 2 + .10)), out)  # how far it still is from the stones
                m.now = (1, .82, .42, .7 * strong * (.5 + .5 * cos(pi * u)) ** 1.5 * smoothstep(0, .3, t) * (1 - smoothstep(.35, .9, t)) * smoothstep(0, .55, free) * in_opening(p)); row.append(m.point(p))
            rows.append(row)
        for a, b in zip(rows, rows[1:]):
            for i in range(8): m.face((a[i], a[i + 1], b[i + 1], b[i]), 0, True)
    return m


def light(s):
    lamp = lambda **k: s.tool("object_add_light", **k)
    s.tool("environment_set", preset="emeraldForest", backgroundColor=[.10, .16, .11], exposureStops=0, ambientIntensity=.34, hdriVisibleInBackground=False)
    lamp(name="Morning Sun", kind="directional", position=[9 * v for v in SUN], target=[0, 0, 0], color=[1, .72, .38], intensity=7.5, castsShadows=True)
    lamp(name="Soft Key", kind="directional", position=[-3.0, 5.0, 6.2], target=[0, .6, 0], color=[1, .93, .82], intensity=1.5, castsShadows=False)
    lamp(name="Cool Rim", kind="directional", position=[6.5, 3.0, -5.0], target=[0, .7, 0], color=[.46, .74, 1], intensity=2.2, castsShadows=False)
    lamp(name="Light on the Knight", kind="spot", position=[-2.2, 3.1, 4.4], target=[0, .72, 0], color=[1, .92, .80], intensity=92, innerConeDegrees=7, outerConeDegrees=13, range=9, castsShadows=False)
    beam = add((0, 1.22, -.10), mul(SUN, 3.0))
    lamp(name="Ray on the Crest", kind="spot", position=list(beam), target=[.02, 1.20, -.12], color=[1, .80, .42], intensity=30, innerConeDegrees=3.5, outerConeDegrees=7, range=6, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", colorLook="neutral", filmGrain=0, vignetteIntensity=.26, bloomEnabled=True, bloomIntensity=.24, bloomThreshold=1.3, ssaoEnabled=True, ssaoIntensity=.9, ssaoRadius=.18)


def build(s):
    s.tool("scene_new", template="empty", name="Leaf Knight")
    s.usdz_animation = False
    s.camera, s.fstop, s.frame = "Knight Camera", 0, 0
    knight(s)
    game_ready(s)
    stage(s)
    light(s)
    s.tool("object_add_camera", name="Knight Camera", position=list(EYE), target=list(AIM), focalLengthMM=LENS, setActive=True)
