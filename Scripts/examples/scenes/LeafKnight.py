"""A small knight of the woods stands guard before a mossy gate at sunrise. The knight, his sword and his shield are ready for a game."""
import uuid
from kit import *
from scenes.parts_leafknight import *
from scenes.parts_lanternexplorer import Tint, put

RIG = "Leaf Knight Rig"
EYE, AIM, LENS = (1.55, .92, 4.75), (-.03, .735, 0), 56
SUN = unit((-.50, 1.12, -.86))  # toward the sun, behind the gate
GATE = (-.86, -2.50, 19)  # middle of the gate and the way it faces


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
    d = hypot(x, z)
    return (.035 * noise(x * .9, z * .9, 0, 3) + .012 * noise(x * 3.1, z * 3.1, 0, 4)) * smoothstep(.45, 1.4, d) + .05 * smoothstep(2.0, 6, abs(x + .35 * z))


STONE, STONE_LIGHT, STONE_LOW, MOSS, MOSS_LIGHT = (.066, .074, .068), (.145, .150, .125), (.024, .032, .029), (.036, .068, .013), (.095, .150, .028)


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


def block(out, place, w, h, d, rng):
    """One hewn stone: round edges, a little crooked. place() sets it into the wall."""
    b = box(w - .014, h - .014, d, .035, 1); seed = rng.randrange(99); skew = [rng.uniform(-.012, .012) for _ in range(4)]
    b.points = [place((x + .012 * noise(x * 6, y * 6, z * 6, seed) + skew[0] * y / h, y - h / 2 + .012 * noise(x * 7, z * 7, y * 5, seed + 1) + skew[1] * x / w, z + .018 * noise(x * 5, y * 5, z * 5, seed + 2) + skew[2])) for x, y, z in b.points]
    out.join(b)


def gate():
    """An old round arch between two broken walls."""
    rng, m = random.Random(4), Tint()
    half, spring, ring, deep = .98, .86, .38, .62
    n = 11
    for i in range(n):
        a = pi * (i + .5) / n; r = half + ring / 2 + (.05 if i == n // 2 else 0)
        width = pi * (half + ring / 2) / n
        def place(p, a=a, r=r):
            k = (r + p[1]) / (half + ring / 2)  # wedges
            return gate_place(-cos(a) * (r + p[1]) + sin(a) * p[0] * k, spring + sin(a) * (r + p[1]) + cos(a) * p[0] * k, p[2])
        block(m, place, width, ring + (.10 if i == n // 2 else 0), deep, rng)
    for side in (-1, 1):
        y = -.06
        for k, h in enumerate((.30, .24, .22, .20)):
            block(m, lambda p: gate_place(side * (half + .25) + p[0], y + h / 2 + p[1], p[2]), .56 + .10 * (k == 0) + rng.uniform(-.03, .03), h, deep + .10 * (k == 0), rng); y += h
        for k in range(5):  # stones that fill the corner between the arch and the wall
            low = .92 + .23 * k; inner = sqrt(max(0, 1.38 ** 2 - (low - spring) ** 2)); w = half + .56 - inner
            for j in range(1 if w < .5 else 2):
                part = w / (1 if w < .5 else 2); block(m, lambda p: gate_place(side * (inner + part * (j + .5)) + p[0], low + .115 + p[1], p[2] - .05), part, .23, .50, rng)
        # the wall beside it, falling lower stone by stone
        x = half + .53
        for c in range(12):
            w = rng.uniform(.42, .66); top = max(.32, 1.95 - .13 * c - .22 * (c > 3) + rng.uniform(-.16, .16)); y = -.08 + .06 * (c % 2)
            while y < top:
                h = rng.uniform(.22, .31); block(m, lambda p: gate_place(side * (x + w / 2) + p[0], y + h / 2 + p[1], p[2] - .02 - .02 * c), w, h, .46, rng); y += h
            x += w
    paint_stone(m)
    for x, y, z, k in ((-1.42, .29, .30, .17), (1.05, .29, .32, .13), (1.50, .30, .28, .18), (-1.0, .29, .33, .10), (-1.30, 2.05, .12, .22), (1.42, 2.06, .10, .24), (-1.95, 1.98, .10, .20), (2.05, 1.86, .10, .22), (-2.7, 1.62, .06, .22), (2.8, 1.50, .06, .20), (-.62, 2.02, .24, .14), (.80, 1.92, .26, .13), (3.6, 1.2, .0, .22), (-3.6, 1.3, .0, .22)):
        b = sphere(1, 14, 7); seed = int(x * 50); part = Tint()
        b.points = [gate_place(x + k * .82 * p[0] * (1 + .25 * noise(p[0] * 2, p[2] * 2, 0, seed)), y + k * (.46 if p[1] > 0 else .22) * p[1] * (1 + .3 * noise(p[0] * 3, p[2] * 3, 1, seed)), z - .05 + k * .55 * p[2]) for p in b.points]
        part.join(b); part.colors = [mix(mul(MOSS, .7), mul(MOSS_LIGHT, 1.25), clamp(.35 + (p[1] - y) / k * 1.4 + .4 * noise(p[0] * 22, p[1] * 22, p[2] * 22, 4))) for p in part.points]; m.join(part)
    return m


def slabs():
    """Old flat stones on the way through the gate."""
    rng, m = random.Random(8), Tint()
    for i in range(11):
        t = i / 10; cx, cz = lerp(.62, -1.75, t) + rng.uniform(-.05, .05), lerp(1.75, -4.9, t)
        for side in (-.5, .5) if i % 2 else (-.86, .0, .86):
            x, z = cx + side * .62 + rng.uniform(-.04, .04), cz + side * .22; w, d = rng.uniform(.205, .240), rng.uniform(.235, .275)
            count, rows = 14, []
            wob = [1 + .13 * rng.uniform(-1, 1) for _ in range(count)]
            for k, y in ((1.0, -.03), (1.0, .000), (.93, .011), (.55, .013)): rows.append([(x + w * k * wob[j] * cos(-tau * j / count), ground(x, z) * .5 + y - .012, z + d * k * wob[j] * sin(-tau * j / count)) for j in range(count)])
            part = Mesh(); ids = part.grid(rows, True); part.face(ids[-1], 0, True); m.join(part)
    m.colors = [mix(mix(STONE, mul(STONE_LIGHT, 1.25), clamp(.5 + .7 * noise(x * 5, z * 5, 0, 2) + .3 * noise(x * 19, z * 19, 0, 3))), MOSS, .85 * smoothstep(.25, .7, noise(x * 2.6, z * 2.6, 0, 12) + (.45 if y < ground(x, z) * .5 - .005 else 0))) for x, y, z in m.points]
    return m


def earth():
    m = Tint(); rows = []
    for i in range(46):
        r = 9.5 * (i / 45) ** 1.7; row = []
        for j in range(72):
            a = tau * j / 72; x, z = -.6 + r * sin(a), -.6 + r * cos(a)
            soft = .5 + .5 * noise(x * 1.7, z * 1.7, 0, 9); fine = noise(x * 8, z * 8, 0, 10)
            m.now = mix(mix((.014, .024, .008), (.040, .068, .014), clamp(soft + .3 * fine)), (.034, .026, .015), clamp(.75 * smoothstep(1.3, .2, abs(x + .36 * z)) - .3 * fine))
            row.append(m.point((x, ground(x, z) - .014 + .010 * fine * min(1, r), z)))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for j in range(72):
            k = (j + 1) % 72; m.face((a[j], b[j], b[k], a[k]) if a is not rows[0] else (a[0], b[j], b[k]), 0, True)
    return m


def blades(m, x, z, count, high, rng, light):
    for _ in range(count):
        a, lean, h = tau * rng.random(), rng.uniform(.1, .7), high * rng.uniform(.6, 1.2); px, pz = x + rng.gauss(0, .06), z + rng.gauss(0, .06); w = .007 + .004 * rng.random()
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


def tuft(seed):
    rng, m = random.Random(seed), Tint()
    blades(m, 0, 0, 16, .15, rng, (.17, .29, .045))
    return m


def fern(seed):
    rng, m = random.Random(seed), Tint()
    for i in range(9):
        a = tau * i / 9 + rng.uniform(-.2, .2); l = .46 * rng.uniform(.8, 1.15)
        for j in range(3, 17):
            t = j / 16; q = (cos(a) * l * t, l * (1.25 * t - .95 * t * t), sin(a) * l * t)
            for e in (-1, 1): foliage(m, q, (cos(a) * .5 - e * sin(a), .05, sin(a) * .5 + e * cos(a)), .15 * sin(pi * min(1, t * .85 + .12)) + .012, rng, ((.05, .11, .02), (.16, .29, .05)), .1)
    return m


def plants(s):
    """Grass and ferns; a few shapes shared by many."""
    rng, n = random.Random(21), 0
    while n < 190:
        x, z = rng.uniform(-6, 5), rng.uniform(-3.6, 2.4)
        if abs(x + .36 * z) < .78 or hypot(x, z) < .62: continue
        n += 1; k = rng.uniform(.55, 1.3) if z < 1.2 else .6; at = (x, ground(x, z), z); name = f"Stage Grass {n}"
        if n < 5: put(s, name, tuft(n), "Stage Green", at, (0, 0, 0), (k,) * 3)
        else: s.instance(f"Stage Grass {1 + n % 4}", name, at, (0, 77 * n, 0), k)
    for i, (x, z, k) in enumerate(FERNS):
        x, _, z = gate_place(x, 0, z); at = (x, ground(x, z), z)
        if i < 2: put(s, f"Stage Fern {i + 1}", fern(i + 1), "Stage Green", at, (0, 0, 0), (k,) * 3)
        else: s.instance(f"Stage Fern {1 + i % 2}", f"Stage Fern {i + 1}", at, (0, 131 * i, 0), k)


FERNS = ((-1.62, .62, 1), (1.68, .60, .95), (2.5, .75, 1.1), (-2.6, .8, 1.15), (-3.7, .9, 1.2), (3.6, .9, 1.2), (-4.6, 1.9, 1.3), (4.5, 2.2, 1.3), (-3.1, 1.25, .8), (3.0, 1.2, .8))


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


def canopy():
    """Twigs that hang into the picture from above."""
    rng, m = random.Random(30), Tint()
    for x, y, z, k in ((-2.05, 2.05, -1.0, 1), (-1.55, 2.28, -1.3, .8), (1.70, 2.02, .1, 1), (1.25, 2.22, -.5, .8), (2.5, 2.1, -.6, 1.2), (-3.0, 2.2, -.9, 1.2), (3.4, 2.1, -.3, 1.3), (-3.9, 2.2, -.4, 1.3)):
        for _ in range(int(95 * k)):
            p = (x + rng.gauss(0, .27 * k), y + rng.gauss(0, .11), z + rng.gauss(0, .22 * k))
            foliage(m, p, (rng.uniform(-1, 1), -.9, rng.uniform(-1, 1)), rng.uniform(.10, .16), rng, ((.05, .11, .015), (.24, .40, .05)), .8)
    return m


def morning(wide=768, high=224):
    """The wood in the light behind the gate, painted as the camera sees it: across by compass angle, up by slope."""
    rng = random.Random(3); trunks = [(rng.uniform(-95, 95), rng.uniform(.7, 2.0), rng.random()) for _ in range(46)]; spots = [(rng.uniform(-80, 80), rng.uniform(.02, .34), rng.uniform(.6, 2.2), rng.random()) for _ in range(120)]
    rows = []
    for j in range(high):
        slope = lerp(.36, -.12, j / (high - 1)); row = bytearray(1)
        for i in range(wide):
            turn = lerp(-100, 100, i / (wide - 1)); g = exp(-((turn + 1.0) / 13) ** 2 - ((slope - .10) / .17) ** 2); far = exp(-((turn + 1) / 46) ** 2)
            leafy = noise(turn * .16, slope * 16, 0, 2) + .5 * noise(turn * .45, slope * 42, 0, 5)
            c = mix((.020, .046, .034), (.080, .150, .060), clamp(.45 + .5 * leafy) * (.35 + .65 * far)); c = mix(c, (.115, .170, .115), .55 * smoothstep(.09, -.05, slope))
            for at, w, tone in trunks:
                d = abs(turn - at - 5 * (slope - .1) * (tone - .5)) / w
                if d < 1.4: c = mix(c, mix((.016, .030, .026), (.070, .105, .070), tone), .72 * smoothstep(1.4, .7, d))
            c = add(c, mul((1.0, .66, .22), .34 * g)); c = add(c, mul((.26, .26, .08), .36 * far * smoothstep(-.10, .15, slope)))
            for at, up, w, tone in spots:
                d = hypot(turn - at, (slope - up) * 57) / w
                if d < 1: c = add(c, mul((.50, .52, .14), (.10 + .20 * tone) * smoothstep(1, .72, d) * (.25 + .75 * far)))
            row += bytes(int(255 * clamp(v) ** (1 / 2.2) + .5) for v in c)
        rows.append(bytes(row))
    return rows, wide


def stage(s):
    for name, rough in (("Stage Stone", .86), ("Stage Earth", .95), ("Stage Green", .80)): s.material(name, (1, 1, 1), rough, doubleSided=name == "Stage Green", **({"emissive": [.010, .018, .003]} if name == "Stage Green" else {}))
    put(s, "Stage Ground", earth(), "Stage Earth"); put(s, "Stage Path", slabs(), "Stage Stone"); put(s, "Stage Gate", gate(), "Stage Stone")
    plants(s); put(s, "Stage Ivy", creepers(), "Stage Green"); put(s, "Stage Twigs", canopy(), "Stage Green")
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


def beams():
    """Soft bands of light that fall through the gate; the strongest ends on his crest."""
    m = Tint((1, .8, .4, 0)); toward = unit(sub(EYE, (0, 1.2, 0))); side = unit(cross(SUN, toward))
    for at, long, wide, strong in (((.02, 1.20, -.16), 2.3, .26, .20), ((-.62, .55, -.95), 2.3, .20, .09), ((.55, .75, -1.25), 2.0, .16, .08), ((-1.15, .85, -1.5), 1.9, .22, .07)):
        rows = []
        for t in (0, .12, .35, .65, 1):
            c = add(at, mul(SUN, long * t)); row = []
            for u in (-1, -.55, 0, .55, 1): m.now = (1, .82, .42, .7 * strong * (1 - abs(u)) ** 1.3 * smoothstep(0, .12, t) * (1 - smoothstep(.35, 1, t))); row.append(m.point(add(c, mul(side, u * wide * (1 + .5 * t)))))
            rows.append(row)
        for a, b in zip(rows, rows[1:]):
            for i in range(4): m.face((a[i], a[i + 1], b[i + 1], b[i]), 0, True)
    return m


def light(s):
    lamp = lambda **k: s.tool("object_add_light", **k)
    s.tool("environment_set", preset="emeraldForest", backgroundColor=[.10, .16, .11], exposureStops=0, ambientIntensity=.34, hdriVisibleInBackground=False)
    lamp(name="Morning Sun", kind="directional", position=[9 * v for v in SUN], target=[0, 0, 0], color=[1, .72, .38], intensity=7.5, castsShadows=True)
    lamp(name="Soft Key", kind="directional", position=[-3.0, 5.0, 6.2], target=[0, .6, 0], color=[1, .93, .82], intensity=1.5, castsShadows=False)
    lamp(name="Cool Rim", kind="directional", position=[6.5, 3.0, -5.0], target=[0, .7, 0], color=[.46, .74, 1], intensity=2.2, castsShadows=False)
    lamp(name="Light on the Knight", kind="spot", position=[-2.2, 3.1, 4.4], target=[0, .72, 0], color=[1, .92, .80], intensity=92, innerConeDegrees=7, outerConeDegrees=13, range=9, castsShadows=False)
    beam = add((0, 1.22, -.10), mul(SUN, 3.0))
    lamp(name="Ray on the Crest", kind="spot", position=list(beam), target=[.02, 1.20, -.12], color=[1, .80, .42], intensity=42, innerConeDegrees=3.5, outerConeDegrees=7, range=6, castsShadows=False)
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
