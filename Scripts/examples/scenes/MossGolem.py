"""A small golem of river stones has found a snail. One mesh on one skeleton with four clips, one shared set of pictures, and a sunny stream bank as its stage."""
import hashlib, pathlib, random, tempfile
from kit import *
from scenes import parts_mossgolem as G
from scenes.parts_mossgolem import Mesh, noise, fbm, turn, apply, png

RIG = "Moss Golem Rig"
YAW, RISE, AWAY, LENS, AIM = -30, 5.5, 2.36, 70, (.048, .262, .015)
_y, _e = YAW * pi / 180, RISE * pi / 180
EYE = add(AIM, mul((sin(_y) * cos(_e), sin(_e), cos(_y) * cos(_e)), AWAY))
AHEAD, RIGHT = (-sin(_y), 0, -cos(_y)), (cos(_y), 0, -sin(_y))            # along the ground, seen from the camera


def from_camera(away, degrees, y=0.0):
    """A place seen from the camera: meters along the ground, degrees to the right."""
    a = degrees * pi / 180; return (EYE[0] + away * (AHEAD[0] * cos(a) + RIGHT[0] * sin(a)), y, EYE[2] + away * (AHEAD[2] * cos(a) + RIGHT[2] * sin(a)))


def beside(right, back, y=0.0): return (RIGHT[0] * right + AHEAD[0] * back, y, RIGHT[2] * right + AHEAD[2] * back)


def code(c): return bytes(int(255 * (1.055 * clamp(v) ** (1 / 2.4) - .055 if v > .0031308 else 12.92 * max(0, v)) + .5) for v in c)


# ---- Pictures, kept in a temporary folder so that a second build is quick -----------------------
def pictures():
    """Paints only what changed since the last time."""
    here, there = pathlib.Path(__file__).read_text(), pathlib.Path(G.__file__).read_text(); out = {}
    folder = pathlib.Path(tempfile.gettempdir()) / "macpoly-mossgolem"; folder.mkdir(exist_ok=True)
    def mark(*text): return hashlib.sha256("".join(text).encode()).hexdigest()[:12]
    stones = mark(there[:there.index("def between(")], there[there.index("# ---- The picture:"):]); names = ("Color", "Relief", "Gloss", "Glow")
    if not all((folder / f"{stones} {n}.png").exists() for n in names):
        for n, rows in zip(names, G.paint()[0]): png(folder / f"{stones} {n}.png", rows)
    out.update({f"Golem {n}": folder / f"{stones} {n}.png" for n in names})
    stage = mark(here[here.index("SPAN, NEAR, FAR"):here.index("# ---- Stage ---")])
    for name, (w, h, ink) in STAGE_PICTURES.items():
        path = out[name] = folder / f"{stage} {name}.png"
        if not path.exists(): png(path, [b"".join(code(ink((x + .5) / w, (y + .5) / h)) for x in range(w)) for y in range(h)])
    return out


SPAN, NEAR, FAR = 64, 1.9, 13.0                  # the water and the far bank reach this many degrees to each side


def water_ink(u, v):
    """Seen from the camera: u from left to right, v from far to near. Light water, calm streaks, warm glitter behind the snail."""
    a, away = (u - .5) * 2 * SPAN, FAR * (NEAR / FAR) ** v
    streak = fbm(a * .16, away ** .5 * 26, 0, 3, 5); wide = fbm(a * .05, away ** .5 * 6, 0, 2, 8)
    c = mix((.16, .30, .10), (.42, .60, .42), smoothstep(.0, .16, v + .05 * wide)); c = mix(c, (.14, .44, .44), smoothstep(.12, .55, v)); c = mix(c, (.055, .245, .250), smoothstep(.50, 1.0, v) * .85)
    c = mix(c, (.62, .80, .74), clamp(.42 * smoothstep(.08, .36, streak + .3 * wide))); c = mix(c, (.10, .30, .25), clamp(.42 * smoothstep(.05, .35, -streak)))
    lane = exp(-((a - 9 - 2 * wide) / 6.5) ** 2) + .30 * exp(-((a + 22) / 16) ** 2) + .25 * exp(-((a - 42) / 14) ** 2)
    return mix(c, (1.0, .97, .82), clamp(lane * smoothstep(-.06, .30, streak + .25 * wide) * (.90 - .35 * v)))


GLITTER = [(random.Random(i * 7 + 1).gauss(9.5, 5) if i % 4 else random.Random(i * 7 + 1).uniform(-62, 62), random.Random(i * 7 + 2).uniform(.03, .80), random.Random(i * 7 + 3).uniform(.30, 1.0)) for i in range(330)]
_cells = {}
for _g in GLITTER:
    for _i in (-1, 0, 1): _cells.setdefault((int(_g[0] // 2) + _i), []).append(_g)


def glitter_ink(u, v):
    """The light in the water: soft discs of sun, small far away and larger near the bank."""
    a = (u - .5) * 2 * SPAN; c = mul(water_ink(u, v), .30); best = 0
    for x, y, k in _cells.get(int(a // 2), ()):
        r = (.16 + .30 * y) * (.6 + .6 * k); far = sqrt(((a - x) / r) ** 2 + ((v - y) / (r * .020)) ** 2)
        if far < 1.2: best = max(best, k * (1 - smoothstep(.70, 1.15, far)))
    return mix(c, (1, .96, .80), best)


def bank_ink(u, v):
    """The far bank in soft sunlight: meadow, bushes, tall trees and light between the leaves. v from top to bottom."""
    a = (u - .5) * 2 * 76; h = 1 - v; soft = fbm(a * .11, h * 5, 0, 3, 3); clump = noise(a * .28 + .3 * soft, h * 5.2, 0, 6); fine = noise(a * .62, h * 11 + soft, 0, 2)
    small = noise(a * 1.1, h * 17, 0, 12)
    leaves = mix((.055, .165, .050), (.26, .44, .085), smoothstep(-.28, .34, soft + .35 * clump)); leaves = mix(leaves, (.60, .72, .24), .55 * smoothstep(.12, .5, .7 * clump + .3 * soft + .6 * fine + .3 * small)); leaves = mul(leaves, 1 + .45 * fine + .30 * small)
    c = mix(leaves, (.80, .88, .60), clamp(1.1 * smoothstep(.30, .95, h + .45 * soft)))                    # the light comes from above
    trunk = max(0, 1 - abs(((a * .115 + .4 * noise(a * .03, 1, 0, 9)) % 1) - .5) / (.045 + .02 * noise(floor(a * .115), 3, 0, 1))) * smoothstep(.16, .22, h) * (1 - smoothstep(.55, .9, h)); c = mix(c, (.13, .13, .070), .55 * smoothstep(0, .6, trunk))
    meadow = .115 + .035 * noise(a * .09, 5, 0, 4); c = mix(mul(mix((.24, .40, .065), (.50, .60, .15), clamp(.5 + soft)), 1 + .35 * noise(a * .5, h * 34, 0, 21)), c, smoothstep(meadow - .02, meadow + .02, h))
    c = mix(c, (.10, .20, .06), .75 * (1 - smoothstep(.020, .055, h + .02 * clump)))                       # shade where the bank meets the water
    for i in BOKEH.get(int(a // 4), ()):
        x, y, r, k = i; far = sqrt((a - x) ** 2 + ((h - y) * 19) ** 2) / r
        if far < 1.1: c = mix(c, (.98, .95, .66), k * (1 - smoothstep(.84, 1.05, far)) * (.75 + .25 * smoothstep(.4, .9, far)))
    return c


BOKEH = {}
for _i in range(120):
    _q = random.Random(_i * 13 + 5); _b = (_q.uniform(-76, 76), _q.uniform(.22, .95), _q.uniform(.7, 2.1), _q.uniform(.10, .34))
    for _k in (-1, 0, 1): BOKEH.setdefault(int(_b[0] // 4) + _k, []).append(_b)


def loop(f, u, v, k, *more):
    """Noise that repeats, for a tile."""
    return f(cos(tau * u) * k, sin(tau * u) * k, cos(tau * v) * k + 3.1 * sin(tau * v) * k, *more)


SAND = [(random.Random(i + 40).random(), random.Random(i + 540).random(), random.Random(i + 940).uniform(.010, .030), random.Random(i + 1340).random()) for i in range(260)]
def sand_ink(u, v):
    """Damp sand with small grit, as a tile."""
    n = loop(fbm, u, v, .8, 3, 2); c = mix((.215, .175, .115), (.40, .335, .215), clamp(.5 + 1.1 * n))
    for x, y, r, k in SAND:
        dx, dy = abs(u - x), abs(v - y); dx, dy = min(dx, 1 - dx), min(dy, 1 - dy)
        if dx < r and dy < r:
            far = sqrt(dx * dx + dy * dy) / r
            if far < 1: c = mix(c, mul(mix((.20, .235, .27), (.48, .43, .34), k), 1.12 - .5 * (((v - y + .5) % 1 - .5) / r)), 1 - smoothstep(.70, .92, far))
            elif far < 1.35: c = mul(c, .8)
    return c


TINTS = [(.115, .155, .200), (.20, .255, .305), (.33, .385, .42), (.42, .40, .345), (.30, .235, .165), (.155, .175, .175), (.46, .475, .455), (.24, .215, .20)]
def colors_ink(u, v):
    """A small chart of gradients, light at the top. Eight pebbles, then fern, grass, moss, butterfly wing and body."""
    k = int(u * 16); x = u * 16 - k
    if k < 8: return mul(TINTS[k], (1.35 - .85 * v) * (1 + .22 * noise(x * 3, v * 5, k, 2)))
    if k < 10: return mul(mix((.36, .50, .070), (.045, .135, .020), smoothstep(0, 1, v)), (1.0, .82)[k - 8])        # fern: light tips, dark heart
    if k < 12: return mix((.42, .54, .105), (.050, .120, .018), smoothstep(0, .95, v))
    if k == 12: return mix((.16, .30, .035), (.030, .075, .012), v)
    if k < 15:                                                                                                   # wing: coral, dark rim, cream dots
        w = u * 16 / 2 - 6.5; c = mix((.90, .26, .035), (.98, .52, .10), smoothstep(1, .1, v)); c = mix(c, (.030, .016, .014), smoothstep(.74, .84, v))
        dot_ = abs((w * 7) % 1 - .5) * 2; return mix(c, (.95, .86, .66), (1 - smoothstep(.45, .6, dot_)) * smoothstep(.85, .88, v) * (1 - smoothstep(.93, .96, v)))
    return (.035, .022, .016)


def ripple_ink(u, v):
    return (.5, .5, 1)


STAGE_PICTURES = {"Stage Water": (1024, 512, water_ink), "Stage Glitter": (2048, 512, glitter_ink), "Stage Far Bank": (1536, 384, bank_ink), "Stage Sand": (512, 512, sand_ink), "Stage Colors": (256, 128, colors_ink)}


# ---- Stage ------------------------------------------------------------------------------------------
class Leafy(Mesh):
    """A mesh that knows the place in the picture for each corner."""
    def __init__(self): super().__init__(); self.uv = []
    def add(self, corners, spots, smooth=True): self.face(corners, 0, smooth); self.uv.append(spots)
    def corner_uvs(self): return (x for f in self.uv for p in f for x in p)
    def clean(self): return self
    def take(self, m, spots, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0): self.join(m, at, rot, scale); self.uv += spots


def swatch(k, v, x=.5): return ((k + clamp(x, .06, .94)) / 16, clamp(v, .02, .98))


def shore(degrees):
    """How far from the camera the water begins."""
    return 2.98 + .16 * sin(degrees * .11 + 1) + .09 * sin(degrees * .27 + .4) - .000085 * degrees * degrees * (1 if degrees > 0 else .55)


def height(p):
    """The bank: flat where the golem stands, gently down to the water."""
    d = sub(p, EYE); x, z = dot(d, RIGHT), dot(d, AHEAD); away, a = sqrt(x * x + z * z), atan2(x, z) * 180 / pi
    left = shore(a) - away; near = length((p[0], 0, p[2]))
    bump = .012 * fbm(p[0] * 2.2, p[2] * 2.2, 0, 3, 4) * smoothstep(.30, .75, near)
    return -.070 * (1 - smoothstep(-.12, .50, left)) + bump + .05 * smoothstep(.75, 1.7, dot(p, RIGHT) * -1)


def ground(p): return (p[0], height(p), p[2])


def bank(s):
    m = Leafy(); rows = []
    for i in range(27):
        away = .05 + 3.30 * (i / 26) ** .85; rows.append([ground(from_camera(away, -180 + 360 * k / 72)) for k in range(73)])
    m.grid([r for r in rows], flip=False); m.uv = [[(m.points[c][0] / .62, m.points[c][2] / .62) for c in f] for f in m.faces]
    if m.normal(m.faces[700])[1] < 0: m.faces = [f[::-1] for f in m.faces]; m.uv = [u[::-1] for u in m.uv]
    s.mesh("Stage Bank", m, "Stage Sand")


def water(s):
    m = Leafy(); n, k = 64, 26
    rows = [[from_camera(FAR * (NEAR / FAR) ** (j / k), (i / n - .5) * 2 * SPAN * 1.18, -.048) for i in range(n + 1)] for j in range(k + 1)]
    m.grid(rows); m.uv = []
    for j in range(k):
        for i in range(n): m.uv.append([(clamp((a / n - .5) * 1.18 + .5, .002, .998), clamp(b / k, .003, .997)) for a, b in ((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1))])
    if m.normal(m.faces[0])[1] < 0: m.faces = [f[::-1] for f in m.faces]; m.uv = [u[::-1] for u in m.uv]
    s.mesh("Stage Water", m, "Stage Water")
    b = Leafy(); n = 48; top = 4.3
    b.grid([[from_camera(FAR * .985, (i / n - .5) * 2 * 76, -.05 + top * j / 4) for i in range(n + 1)] for j in range(5)])
    b.uv = [[(clamp(x / n, .002, .998), clamp(1 - y / 4, .004, .996)) for x, y in ((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1))] for j in range(4) for i in range(n)]
    if dot(b.normal(b.faces[24]), AHEAD) > 0: b.faces = [f[::-1] for f in b.faces]; b.uv = [u[::-1] for u in b.uv]
    s.mesh("Stage Far Bank", b, "Stage Far Bank")


def pebble(seed, goal):
    q = random.Random(seed); planes = [(unit((q.gauss(0, 1), q.gauss(0, 1), q.gauss(0, 1))), q.uniform(.76, .86)) for _ in range(3)]
    return G.stone(G.Shape((1, q.uniform(.42, .62), q.uniform(.66, .92)), planes, seed), goal, n=7)


def pebbles(s):
    """Two loose groups of small stones, set around, and a few larger ones by hand."""
    kinds = [pebble(60 + i, 44) for i in range(6)]
    def lay(m, stone_, at, turn_, size, tint):
        base = [stone_.points[c][1] for f in stone_.faces for c in f]; lo, hi = min(base), max(base); spots = [[swatch(tint, 1 - (stone_.points[c][1] - lo) / (hi - lo), .5 + .4 * stone_.points[c][0]) for c in f] for f in stone_.faces]
        m.take(stone_, spots, at, turn_, size)
    for g in range(2):
        q = random.Random(90 + g); m, placed = Leafy(), []
        while len(placed) < 26:
            r = q.choice((.011, .014, .018, .024, .034)) * q.uniform(.85, 1.15); a, d = q.uniform(0, tau), .30 * sqrt(q.random()); x, z = d * cos(a), d * sin(a)
            if any(sqrt((x - u) ** 2 + (z - v) ** 2) < (r + w) * .93 for u, v, w in placed): continue
            placed.append((x, z, r)); lay(m, q.choice(kinds), (x, r * .22, z), (q.uniform(-9, 9), q.uniform(0, 360), q.uniform(-9, 9)), r, q.choice((0, 1, 1, 2, 3, 4, 5, 6, 7)))
        s.mesh(f"Stage Pebbles {g + 1}", m, "Stage Colors")
    where = [(-.72, -.30, 20), (.62, -.42, 140), (.20, .60, 250), (.80, .28, 80), (-.30, .66, 310), (-1.05, .30, 200), (1.30, -.10, 10), (.05, -.78, 170), (-1.35, -.30, 60), (.52, .62, 330), (1.75, .10, 120), (-.62, -.95, 270), (.75, -1.05, 45), (-1.75, .15, 95), (2.2, -.35, 215), (-.95, .66, 150)]
    for i, (x, b, a) in enumerate(where):
        name, at = f"Stage Pebbles {i % 2 + 1}", ground(beside(x, b)); spot = f"Stage Pebbles {i + 1}"
        if i < 2: s.place(name, at, (0, a, 0))
        else: s.instance(name, spot, at, (0, a, 0), 1 + .12 * sin(i * 5))
    m = Leafy()
    for i, (x, b, r, tint) in enumerate(((-.50, .52, .085, 1), (-.39, .60, .050, 3), (.63, .56, .095, 0), (.76, .47, .052, 2), (1.05, .72, .13, 1), (-1.15, .74, .14, 0), (-1.7, .55, .16, 5), (.10, .74, .040, 6), (1.75, .40, .15, 3), (.46, .70, .034, 4), (-.18, .72, .046, 5), (2.3, .1, .2, 0), (-2.2, .0, .2, 1))):
        p = ground(beside(x, b)); lay(m, pebble(80 + i, 110), add(p, (0, r * .16, 0)), (4 * sin(i * 3), i * 77, 4 * cos(i * 2)), r, tint)
    s.mesh("Stage Stones", m, "Stage Colors")


def frond(long, seed, pairs=23):
    """A fern frond that rises from the origin and bows along +Z."""
    q = random.Random(seed); m = Leafy(); path = [(0, long * (.86 * sin(1.75 * t) - .10 * t * t), long * (.18 * t + .62 * t * t)) for t in (i / 22 for i in range(23))]
    for i in range(0, 22, 2):
        w = .0042 * (1 - i / 24); a, b = path[i], path[i + 2]
        c = [m.point(p) for p in (add(a, (-w, 0, 0)), add(a, (w, 0, 0)), add(b, (w * .9, 0, 0)), add(b, (-w * .9, 0, 0)))]; m.add(c, [swatch(9, .8)] * 4)
    for i in range(pairs):
        t = .15 + .84 * (i / (pairs - 1)) ** .92; j = min(21, int(t * 22)); p = mix(path[j], path[j + 1], t * 22 - j); along = unit(sub(path[j + 1], path[j])); size = long * .34 * sin(pi * min(1, .14 + .86 * (1 - t) ** .78)) ** .9 * q.uniform(.92, 1.08) + .006
        for side in (-1, 1):
            out = unit(add((side * .92, 0, 0), mul(along, .42))); fall = cross(along, (1, 0, 0)); fall = mul(fall, -1 if fall[1] > 0 else 1); broad = min(size * .15, long * .021)
            tip = add(p, add(mul(out, size), mul(fall, size * .20))); half = add(p, add(mul(out, size * .45), mul(fall, size * .02)))
            a, b, c, d = m.point(p), m.point(add(half, mul(along, broad))), m.point(tip), m.point(sub(half, mul(along, broad)))
            k = 8 if side > 0 else 9; m.add((a, d, c, b) if side > 0 else (a, b, c, d), [swatch(k, .82 - .3 * t), swatch(k, .52 - .3 * t), swatch(k, .10), swatch(k, .52 - .3 * t)])
    return m


def green(s):
    """Ferns at the left, a little grass along the water."""
    for name, long, seed in (("Stage Fern 1", .50, 3), ("Stage Fern 2", .40, 8)): s.mesh(name, frond(long, seed), "Stage Green")
    count, used = {1: 0, 2: 0}, set()
    for x, b, size, first, fronds in ((-.74, .34, 1.0, 10, 9), (-1.28, .02, 1.2, 40, 8), (-.50, .66, .58, 5, 6), (1.55, .62, .85, 20, 7), (-2.0, .35, 1.3, 0, 7)):
        at = add(ground(beside(x, b)), (0, -.012, 0))
        for i in range(fronds):
            q = random.Random(first * 31 + i); kind = 1 + i % 2; count[kind] += 1; name = f"Stage Fern {kind}"; rot = (q.uniform(-4, 16), first + i * 360 / fronds + q.uniform(-14, 14), 0); k = size * q.uniform(.82, 1.08)
            if kind not in used: used.add(kind); s.place(name, at, rot, k)
            else: s.instance(name, f"Stage Fern {kind}.{count[kind]}", at, rot, k)
    m = Leafy(); q = random.Random(12)
    for i in range(15):
        a = q.uniform(0, tau); long = q.uniform(.07, .16); lean = q.uniform(.15, .55); w = q.uniform(.0035, .0055); r = .028 * sqrt(q.random()); base = (r * cos(a * 3), -.005, r * sin(a * 3)); out, across = (cos(a), 0, sin(a)), (-sin(a), 0, cos(a)); rows = []
        for t in (0, .4, .75, 1):
            c = add(base, add(mul(out, long * lean * t * t), (0, long * (t - .18 * lean * t * t), 0))); k = w * (1 - t) ** .6
            rows.append([m.point(add(c, mul(across, -k))), m.point(add(c, mul(across, k)))] if t < 1 else [m.point(c)])
        for (u, v), ta, tb in zip(zip(rows, rows[1:]), (0, .4, .75), (.4, .75, 1)):
            if len(v) == 2: m.add((u[0], u[1], v[1], v[0]), [swatch(10, 1 - ta), swatch(11, 1 - ta), swatch(11, 1 - tb), swatch(10, 1 - tb)])
            else: m.add((u[0], u[1], v[0]), [swatch(10, 1 - ta), swatch(11, 1 - ta), swatch(10, .02)])
    s.mesh("Stage Grass 1", m, "Stage Green")
    for i, (x, b, k) in enumerate(((.70, .60, 1.0), (.58, .66, .7), (-.42, .70, 1.0), (-.30, .76, .75), (1.12, .60, 1.25), (1.9, .30, 1.3), (-1.0, .70, 1.2), (2.4, .0, 1.4), (-1.6, .72, 1.3), (-.53, -.10, .55))):
        at = ground(beside(x, b))
        if i == 0: s.place("Stage Grass 1", at, (0, 0, 0), k)
        else: s.instance("Stage Grass 1", f"Stage Grass {i + 1}", at, (0, i * 67, 0), k)


BUTTERFLY = add(beside(.215, .02), (0, .505, 0))


def butterfly(s):
    """One butterfly beside the flower. Its wings beat in every clip."""
    s.tool("object_add_empty", name="Stage Butterfly"); s.place("Stage Butterfly", BUTTERFLY, (-24, 118, 10), .95)
    for side, label in ((1, "Left"), (-1, "Right")):
        m = Leafy(); k = 13 if side > 0 else 13
        fore = [(.002, .010), (.014, .030), (.031, .036), (.036, .027), (.029, .012), (.017, .002), (.002, .001)]; hind = [(.002, .002), (.017, .001), (.027, -.009), (.025, -.021), (.014, -.026), (.004, -.014)]
        for lobe, mid in ((fore, (.016, .015)), (hind, (.013, -.010))):
            far = max(sqrt((x - .001) ** 2 + z * z) for x, z in lobe); hub = m.point((side * .001, 0, .003 if lobe is fore else -.002)); ring = []
            for x, z in lobe: ring.append(m.point((side * x, .0015 * sin(x * 90), z)))
            def spot(i): x, z = lobe[i]; return ((13 + 2 * (.04 + .92 * i / (len(lobe) - 1))) / 16, .03 + .95 * sqrt((x - .001) ** 2 + z * z) / far if 0 < i < len(lobe) - 1 else .10)
            for i in range(len(lobe) - 1):
                f = (hub, ring[i], ring[i + 1]); u = [((13 + 1) / 16, .02), spot(i), spot(i + 1)]
                if m.normal(f)[1] < 0: f, u = f[::-1], u[::-1]
                m.add(f, u)
        s.mesh(f"Stage Butterfly {label} Wing", m, "Stage Green"); s.tool("object_reparent", object=f"Stage Butterfly {label} Wing", parent="Stage Butterfly", preserveWorld=False)
    m = Leafy(); body = tube([(0, 0, -.017), (0, .001, -.006), (0, .0015, .006), (0, .001, .013)], [.0008, .0019, .0025, .0014], 6)
    for x in (-1, 1): body.join(tube([(x * .0006, .002, .0125), (x * .006, .006, .024)], [.0005, .0007], 3))
    m.take(body, [[swatch(15, .5)] * len(f) for f in body.faces]); s.mesh("Stage Butterfly Body", m, "Stage Green"); s.tool("object_reparent", object="Stage Butterfly Body", parent="Stage Butterfly", preserveWorld=False)


# ---- The golem -------------------------------------------------------------------------------------
def golem(s):
    m, uv, owns, fields = G.whole(); m.clean = lambda: m; m.corner_uvs = lambda: (x / G.SIZE for f in uv for p in f for x in p)
    s.mesh("Moss Golem", m, "Golem")
    s.tool("rig_create_skeleton", name=RIG, preset="custom", joints=G.joints())
    s.tool("rig_set_weights", object="Moss Golem", skeleton=RIG, weights=[{"bones": {b: 1}, "vertexIDs": ids} for b, ids in owns.items()])
    q, shy = G.snail(), G.snail(1); spots = [G.place_in(fields, G.LOOKS[id(q), i]) for i in range(len(q.faces))]; q.clean = lambda: q; q.corner_uvs = lambda: (x / G.SIZE for f in spots for p in f for x in p)
    s.mesh("Snail", q, "Golem")
    s.tool("shape_key_add", object="Snail", name="Feelers In", weight=0, vertexDeltas=[{"vertexID": i + 1, "delta": [round(v, 6) for v in sub(b, a)]} for i, (a, b) in enumerate(zip(q.points, shy.points)) if length(sub(a, b)) > 1e-7])


def animate(s, key):
    rest = G.bones(**G.STAND)
    for clip, (frames, at) in G.CLIPS.items():
        keys = []
        for f in range(frames):
            where, open_, shy = at(f); keys.append({"frame": f, "moves": G.moves(where, rest, open_)})
        s.tool("rig_animate", skeleton=RIG, clip=clip, fps=24, loopFrame=frames, smooth=False, keys=keys)
        shut = [round(at(f % frames)[2], 3) for f in range(0, frames + 1, 2)]
        for i, v in enumerate(shut):
            if i in (0, len(shut) - 1) or v != shut[i - 1] or v != shut[i + 1]: s.tool("animation_edit", operation="insert", object="Snail", channel="shapeWeight", element=key, frame=2 * i, newValue=v, interpolation="linear", clip=clip)
        for f in range(0, frames + 1, 2):                                   # four beats a second, wings a little longer up than down
            a = tau * f / 24 * 4 if frames % 6 == 0 else tau * f / frames * round(frames / 6); up = 34 + 40 * sin(a)
            for side, label in ((1, "Left"), (-1, "Right")): s.tool("keyframe_insert", object=f"Stage Butterfly {label} Wing", channel="rotation", frame=f, value=[0, 0, round(side * up, 2)], interpolation="linear", clip=clip)
        home = add(BUTTERFLY, add(mul(RIGHT, .17), (0, .03, 0))) if clip == "Wave" else BUTTERFLY          # out of the way of the waving hand
        for f in range(0, frames + 1, 4 if frames < 40 else 8):
            a = tau * f / frames; s.tool("keyframe_insert", object="Stage Butterfly", channel="translation", frame=f, value=[round(v, 4) for v in add(home, (.012 * sin(a), .010 * sin(2 * a), .010 * cos(a) - .010))], interpolation="cubicHermite", clip=clip)
    s.tool("animation_clip", clip="Look at the Snail", activate=True)


def materials(s):
    for name, path in pictures().items(): s.tool("image_add", name=name, path=str(path))
    s.material("Golem", (1, 1, 1), 1, 0, emissive=[1.1, 1.1, 1.1], doubleSided=True)
    s.material("Stage Sand", (1, 1, 1), .92)
    s.material("Stage Colors", (1, 1, 1), .62)
    s.material("Stage Green", (1, 1, 1), .66, doubleSided=True)
    s.material("Stage Water", (.55, .55, .55), .30, emissive=[1.25, 1.25, 1.2])
    s.material("Stage Far Bank", (0, 0, 0), 1, 1, emissive=[.92, .92, .92], ior=1.0)          # black, so that no light falls on the painted distance
    def give(m, channel, image, **more): return {"op": "material.texture", "materialID": m, "channel": channel, "imageID": image, **more}
    edge = {"settings": {"wrap": "clampToEdge"}}
    s.tool("build_steps", label="Pictures", steps=[give("Golem", "baseColor", "Golem Color"), give("Golem", "normal", "Golem Relief"), give("Golem", "metallicRoughness", "Golem Gloss"), give("Golem", "emissive", "Golem Glow"),
        give("Stage Sand", "baseColor", "Stage Sand"), give("Stage Colors", "baseColor", "Stage Colors", **edge), give("Stage Green", "baseColor", "Stage Colors", **edge),
        give("Stage Water", "baseColor", "Stage Water", **edge), give("Stage Water", "emissive", "Stage Glitter", **edge), give("Stage Far Bank", "emissive", "Stage Far Bank", **edge)])


SUN = unit(add(add(mul(RIGHT, -.62), mul(AHEAD, -.80)), (0, .74, 0)))


def build(s):
    s.tool("scene_new", template="empty", name="Moss Golem")
    s.width, s.height, s.spp, s.bounces, s.denoise = 2560, 1600, 256, 6, True
    s.usdz_animation = False
    materials(s); golem(s)
    package = s._temp / "golem.macpoly"
    saved = s._run([*s.calls, ("scene_inspect", {}), ("scene_save", {"path": str(package)})], 900, "check")[-2]          # the feelers' key needs its ID
    keys = next(o for o in saved["objects"] if o["name"] == "Snail")["shapeKeys"]; keys = keys["keys"] if isinstance(keys, dict) else keys
    s.calls = []; s.tool("scene_open", path=str(package))
    s.tool("object_attach_to_bone", action="attach", object="Snail", bone="Perch", character=RIG, place="bone")
    bank(s); water(s); pebbles(s); green(s); butterfly(s)
    animate(s, next(k["id"] for k in keys if k["name"] == "Feelers In"))
    s.tool("game_asset_set", objects=["Moss Golem"], levels=[{"triangles": .5, "below": .30}, {"triangles": .25, "below": .12}], collision=[{"shape": "capsule", "radius": .19, "height": .46, "center": [0, .23, 0]}])
    s.tool("game_asset_set", objects=["Snail"], levels=[{"triangles": .62, "below": .04}, {"triangles": .40, "below": .015}], collision=[{"shape": "sphere"}])
    s.tool("environment_set", preset="daylight", backgroundColor=[.62, .72, .42], exposureStops=0, ambientIntensity=.62, hdriVisibleInBackground=False)
    s.tool("object_add_light", name="Stage Sun", kind="directional", position=list(mul(SUN, 6)), target=[0, 0, 0], intensity=4.6, color=[1, .87, .66], castsShadows=True)
    s.tool("object_add_light", name="Stage Cool Rim", kind="directional", position=list(mul(add(add(mul(RIGHT, .75), mul(AHEAD, .85)), (0, .55, 0)), 5)), target=[0, .2, 0], intensity=2.6, color=[.58, .82, 1], castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="neutral", bloomEnabled=True, bloomThreshold=1.15, bloomIntensity=.16, vignetteIntensity=.10, ssaoEnabled=True, ssaoRadius=.05, ssaoIntensity=.7)
    s.tool("object_add_camera", name="Golem Camera", position=list(EYE), target=list(AIM), focalLengthMM=LENS, setActive=True)
    s.camera = "Golem Camera"; s.focus = round(AWAY - .02, 3); s.fstop = 2.8
    s.tool("camera_edit", action="set", camera="Golem Camera", blur=True, fStop=2.8, focusDistance=s.focus)
