"""A small golem of river stones has found a snail. One mesh on one skeleton with four clips, one shared set of pictures, and a stream bank in the early morning sun as its stage."""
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
    stage = mark(here[here.index("\nEYE = "):here.index("\ndef pictures")], here[here.index("\nSPAN, NEAR, FAR"):here.index("\n# ---- Stage ---")])
    def keep(name, rows):
        path = out[name] = folder / f"{stage} {name}.png"
        if not path.exists(): png(path, [b"".join(map(code, r)) for r in rows()])
    seen = []
    def shore_picture(): seen.append(far_bank()); return seen[0].rows
    keep("Stage Far Bank", shore_picture)
    keep("Stage Water", lambda: water_rows(seen[0] if seen else far_bank()))
    for name, ink in STAGE_PICTURES.items():
        if callable(ink): keep(name, ink)
        else: w, h, f = ink; keep(name, lambda: ([f((x + .5) / w, (y + .5) / h) for x in range(w)] for y in range(h)))
    return out


SPAN, NEAR, FAR = 76, 1.9, 12.8                  # the painted world reaches this many degrees to each side. Meters to where the water starts and ends
SUN_AT, CLOSE = -18, 20                          # degrees to the right of the view. The middle, this many degrees to each side, gets half of every wide picture
TALL = 4.35


def across(a):
    """Place in a wide picture, 0 to 1, for an angle seen from the camera."""
    b = min(abs(a), SPAN); b = .25 * b / CLOSE if b < CLOSE else .25 + .25 * (b - CLOSE) / (SPAN - CLOSE); return .5 + (b if a > 0 else -b)


def angle(u):
    b = abs(u - .5) * 4; b = CLOSE * b if b < 1 else CLOSE + (SPAN - CLOSE) * (b - 1); return b if u > .5 else -b


def shore(degrees):
    """How far from the camera the water begins."""
    return 2.98 + .16 * sin(degrees * .11 + 1) + .09 * sin(degrees * .27 + .4) - .000085 * degrees * degrees * (1 if degrees > 0 else .55)


class Canvas:
    """A wide painting with soft round touches. x in degrees, y in the same size upward from the water."""
    def __init__(self, w, h):
        self.w, self.h = w, h; self.xs = [angle((i + .5) / w) for i in range(w)]; self.ys = [TALL * (1 - (j + .5) / h) ** 1.7 * 4.45 for j in range(h)]
        self.rows = [[(0, 0, 0)] * w for _ in range(h)]

    def column(self, x): return across(x) * self.w
    def line(self, y): return (1 - (clamp(y / 4.45 / TALL)) ** (1 / 1.7)) * self.h

    def blob(self, x, y, r, dark, light, soft=.30, strong=1.0, flat=1.0, rough=0.0, seed=0):
        """A round touch: light toward the sun, dark away from it."""
        side = clamp((SUN_AT - x) / 25, -1, 1) * .55; R = r * (1 + rough)
        for j in range(max(0, int(self.line(y + R * flat))), min(self.h, int(self.line(max(0, y - R * flat))) + 2)):
            dy = (self.ys[j] - y) / (r * flat); row = self.rows[j]
            if abs(dy) > 1 + rough: continue
            for i in range(max(0, int(self.column(x - R))), min(self.w, int(self.column(x + R)) + 2)):
                dx = (self.xs[i] - x) / r; far = sqrt(dx * dx + dy * dy)
                if rough and far > .3: far *= 1 - rough * noise(dx * 2.6 + x, dy * 2.6 + y, 0, seed)
                if far < 1: row[i] = mix(row[i], mix(dark, light, smoothstep(-.55, .95, dy * .75 + dx * side + .25 * far)), strong * (1 - smoothstep(1 - soft, 1, far)))

    def trunk(self, x, y0, y1, w, lean, dark, light):
        for j in range(max(0, int(self.line(y1))), min(self.h, int(self.line(y0)) + 1)):
            t = clamp((self.ys[j] - y0) / (y1 - y0)); c = x + lean * t * t; k = w * (1 - .45 * t); row = self.rows[j]
            for i in range(max(0, int(self.column(c - k))), min(self.w, int(self.column(c + k)) + 2)):
                d = (self.xs[i] - c) / k
                if abs(d) < 1: row[i] = mix(row[i], mix(dark, light, smoothstep(.1, .8, d * (1 if SUN_AT > x else -1))), 1 - smoothstep(.55, 1, abs(d)))

    def blur(self, r, times=2):
        for _ in range(times):
            for j, row in enumerate(self.rows): self.rows[j] = smear(row, r)
            turned = [smear(c, r) for c in zip(*self.rows)]; self.rows = [list(c) for c in zip(*turned)]

    def at(self, a, y):
        """The color at a place, between the pixels."""
        x = clamp(self.column(a) - .5, 0, self.w - 1.001); z = clamp(self.line(max(0, y)) - .5, 0, self.h - 1.001); i, j = int(x), int(z); f, g = x - i, z - j
        return mix(mix(self.rows[j][i], self.rows[j][i + 1], f), mix(self.rows[j + 1][i], self.rows[j + 1][i + 1], f), g)


def smear(row, r):
    n = len(row); k = 2 * r + 1; out = []; s = [sum(row[max(0, min(n - 1, i))][c] for i in range(-r, r + 1)) for c in range(3)]
    for i in range(n):
        out.append((s[0] / k, s[1] / k, s[2] / k)); a, b = row[max(0, i - r)], row[min(n - 1, i + r + 1)]
        for c in range(3): s[c] += b[c] - a[c]
    return out


def sunny(a, wide): return exp(-((a - SUN_AT) / wide) ** 2)


def tree(c, q, x, base, top, dark, light, bark, soft, rough):
    """A trunk with a few limbs under a round crown of overlapping tufts, the lower ones first."""
    tall = top - base; w = tall * q.uniform(.30, .40); lean = q.uniform(-.25, .25) * w; mid = base + tall * .66
    c.trunk(x, base, base + tall * .75, tall * .036 + .03, lean, bark, mix(bark, light, .55))
    for side in (-1, 1): c.trunk(x + lean * .3, base + tall * .36, base + tall * .66, tall * .017 + .02, side * w * .55, bark, mix(bark, light, .4))
    tufts = [(q.uniform(-1, 1), q.uniform(-1, 1)) for _ in range(26)]; tufts = sorted((t for t in tufts if t[0] ** 2 + t[1] ** 2 < .72), key=lambda t: t[1])
    for k, (dx, dy) in enumerate(tufts):
        up = .5 + .5 * dy; c.blob(x + lean + dx * w * .72, mid + dy * tall * .25, w * q.uniform(.34, .50), mix(mul(dark, .82), dark, up), mix(mix(dark, light, .35), light, up), soft, .95, .86, rough, k)


def far_bank():
    """Early morning on the other side: a bright sky, hazy trees, clear trees with gaps between them, bushes and the edge of the water."""
    c = Canvas(3072, 512); q = random.Random(21)
    for j, row in enumerate(c.rows):
        y = c.ys[j]
        for i in range(c.w):
            a = c.xs[i]; sky = mix((.80, .80, .60), (.50, .66, .66), smoothstep(1, 13, y)); row[i] = mix(sky, (1, .89, .58), .85 * sunny(a, 24) * (1 - .4 * smoothstep(5, 18, y)))
    def haze(col, a, k): return mix(col, mix((.62, .71, .58), (1, .86, .52), .80 * sunny(a, 22)), k)
    for i in range(150):                                                                                         # far away: only soft round shapes
        x = -78 + 156 * (i + q.random()) / 150; top = 3.3 + 1.0 * noise(x * .09, 2, 0, 3) + q.uniform(-.5, .7); r = q.uniform(.9, 1.6)
        for y in (top - r, top - 1.9 * r, top - 2.9 * r): c.blob(x + q.uniform(-.3, .3), y, r * q.uniform(.85, 1.1), haze((.17, .29, .19), x, .54), haze((.38, .48, .22), x, .50), .55, .85, .95, .10, i)
    c.blur(5)
    x = -77
    while x < 77:                                                                                                # the clear row, in groups of two to four with light between them
        for k in range(q.choice((2, 3, 3, 4))):
            top = q.uniform(3.2, 5.0); tree(c, q, x, .35, top, haze((.040, .100, .048), x, .16), haze((.40, .50, .10), x, .14), haze((.070, .060, .045), x, .14), .34, .16); x += q.uniform(1.0, 2.0)
        x += q.uniform(1.3, 3.0)
    for j in range(int(c.line(.62)), c.h): c.rows[j] = [mix(v, haze((.055, .115, .040), a, .08), 1 - smoothstep(.36, .60, c.ys[j])) for v, a in zip(c.rows[j], c.xs)]          # no light below the bushes
    for i in range(300):                                                                                         # bushes and high grass, dark where they meet the water
        x = -78 + 156 * (i + q.random()) / 300; big = clamp(.5 + 1.1 * noise(x * .16, 7, 0, 5)); r = q.uniform(.28, .50) + .45 * big
        c.blob(x, .30 + .35 * r, r, haze((.040, .095, .035), x, .08), haze((.30, .43, .080), x, .10), .34, .95, .74, .16, i)
    for i in range(330): x = -78 + 156 * (i + q.random()) / 330; c.blob(x, .02, q.uniform(.30, .55), (.028, .058, .030), (.075, .125, .045), .5, .9, .40)
    c.blur(2); return c


def sparkles():
    """Where the sun glitters: a path below it, narrow far away and wider near us."""
    q = random.Random(77); out = []
    while len(out) < 1100:
        t = q.random() ** .8; away = FAR * (2.95 / FAR) ** t; a = q.gauss(SUN_AT, 2.6 + 5.2 * t); out.append((a, away, (.013 + .0055 * away) / away * 57.3 * q.uniform(.4, 1.2), q.uniform(.45, 1) * (1 - .35 * t)))
    return out


_edge = {}
def waterline(a):
    """Where the ground really goes under the water, for an angle."""
    def find(k):
        if k not in _edge: _edge[k] = next((d / 100 for d in range(200, 345) if height(from_camera(d / 100, k / 2)) < -.048), 3.3)
        return _edge[k]
    k = floor(a * 2); return lerp(find(k), find(k + 1), a * 2 - k)


def under_water():
    q = random.Random(5); out = []
    for i in range(420):
        a = q.uniform(-74, 74); d = q.random() ** 1.5 * .62; out.append((a, waterline(a) + .02 + d, q.uniform(.018, .062), q.random()))
    return out


STONES = ((-.50, .52, .085, 1), (-.39, .60, .050, 3), (.63, .56, .095, 0), (.76, .47, .052, 2), (1.05, .72, .13, 1), (-1.15, .74, .14, 0), (-1.7, .55, .16, 5), (.10, .74, .040, 6), (1.75, .40, .15, 3), (.46, .70, .034, 4), (-.18, .72, .046, 5), (2.3, .1, .2, 0), (-2.2, .0, .2, 1))


def set_stone(i):
    """Mesh, place, turn and size of one of the larger stones by the water."""
    x, b, r, _ = STONES[i]; big = i == 11                     # the big one at the right is rounder and turned, so that its shadow side begins softly
    return pebble(80 + i, 110 if r < .12 else 330, 7 if big else 16), add(ground(beside(x, b)), (0, r * .16, 0)), (4 * sin(i * 3), i * 77 + 180 * big, 4 * cos(i * 2)), r


def outlines():
    """Where the larger stones stand in the water: the angle and distance of the middle, and how wide in 24 directions."""
    out = []
    for i in range(len(STONES)):
        m, at, rot, r = set_stone(i); P = [add(at, rotate(mul(p, r), rot)) for p in m.points]; cut = []
        for f in m.faces:
            for a, b in zip(f, f[1:] + f[:1]):
                (p, q) = P[a], P[b]
                if (p[1] + .048) * (q[1] + .048) < 0: c = mix(p, q, (-.048 - p[1]) / (q[1] - p[1])); d = sub(c, EYE); cut.append((atan2(dot(d, RIGHT), dot(d, AHEAD)) * 180 / pi, sqrt(dot(d, RIGHT) ** 2 + dot(d, AHEAD) ** 2)))
        if len(cut) < 6: continue
        a0, d0 = (sum(c[h] for c in cut) / len(cut) for h in (0, 1)); flat = [((a - a0) * d0 * .01745, d - d0) for a, d in cut]
        if d0 > shore(a0) - .20: out.append((a0, d0, [max(x * cos(tau * k / 24) + z * sin(tau * k / 24) for x, z in flat) for k in range(24)]))
    return out


def water_rows(bank):
    """Seen from the camera, far to near: the dark mirror of the trees, blue-green depth, a clear edge with stones below, sun on the ripples."""
    w, h = 2560, 512; eye = EYE[1] + .048; wall = FAR * 1.0; line = [waterline(angle((i + .5) / w)) for i in range(w)]; rows = []; cells = {}; glints = {}
    wet = {}
    for a, d, wide in outlines():
        for n in range(int(a // 2) - 6, int(a // 2) + 7): wet.setdefault(n, []).append((a, d, wide))
    for a, away, r, k in under_water():
        for n in range(-1, 2): cells.setdefault(int(a // 2) + n, []).append((a, away, r, k))
    for g in sparkles():
        for n in range(-1, 2): glints.setdefault(int(g[0] // 2) + n, []).append(g)
    for j in range(h):
        away = FAR * (NEAR / FAR) ** ((j + .5) / h); row = []; deep = eye / away; mirror = .05 + .90 * (1 - deep) ** 5; small = 1 - smoothstep(3, 11, away)
        for i in range(w):
            a = angle((i + .5) / w); x = a * away * .0175; long = fbm(x * 1.7, away * 5.0, 0, 3, 5); fine = noise(x * 5, away * 17, 0, 9) * small
            wave = .9 * long + .45 * fine; hr = max(0, (wall - away) * deep * (1 + .55 * wave * (.4 + .6 * small)) + .10 * wave); y = hr * 4.45
            back = mix(bank.at(a + 1.1 * long, y), (.27, .47, .50), smoothstep(3.6, 7.5, y)); back = mul(back, .62)
            d = away - line[i]; clear = exp(-max(0, d) / .26); body = mix((.012, .095, .105), (.030, .165, .155), clamp(.5 + 1.2 * long)); floor_ = mix((.205, .200, .115), (.120, .150, .090), clamp(.5 + 1.4 * noise(x * 3, away * 3, 0, 2)))
            if d < .8:
                for sa, sd, r, k in cells.get(int(a // 2), ()):
                    q = sqrt(((a - sa) * away * .0175 / r) ** 2 + ((away - sd) / (r * 1.25)) ** 2) * (1 + .2 * fine)
                    if q < 1.25: floor_ = mix(floor_, mul(mix((.085, .120, .130), (.26, .255, .200), k), 1.25 - .55 * smoothstep(-.8, .8, (sd - away) / r)) if q < 1 else mul(floor_, .55), 1 - smoothstep(.82, 1, q) if q < 1 else 1 - smoothstep(1, 1.25, q))
            c = mix(body, floor_, clamp(clear)); c = mix(c, back, clamp(mirror * (1 + .8 * wave)) * (1 - .55 * clear))
            c = mix(c, (1.0, .84, .50), clamp(.55 * exp(-((a - SUN_AT) / (3.5 + 16 / away)) ** 2) * smoothstep(-.10, .42, wave)))
            c = mix(c, (.55, .62, .52), .55 * (1 - smoothstep(.004, .016, abs(d - .012 - .012 * long))))                                             # the thin bright line where the water ends
            for sa, sd, wide in wet.get(int(a // 2), ()):                                         # around a stone: its dark mirror toward us, and a thin bright ring
                dx, dz = (a - sa) * sd * .01745, away - sd
                if abs(dx) > .4 or abs(dz) > .6: continue
                b = (atan2(dz, dx) / tau * 24) % 24; k = int(b); edge = lerp(wide[k], wide[(k + 1) % 24], b - k); q = sqrt(dx * dx + dz * dz) - edge
                if dz < .02: c = mix(c, (.018, .050, .055), .75 * (1 - smoothstep(0, .16, q + .05 * long)) * (1 - smoothstep(edge * .8, edge * 1.1, abs(dx))))
                c = mix(c, (.62, .70, .62), .75 * exp(-((q - .010 - .006 * fine) / .007) ** 2))
            for ga, gd, r, k in glints.get(int(a // 2), ()):
                q = ((a - ga) / r) ** 2 + ((away - gd) / (gd * gd * r * .0175 * .20 / eye)) ** 2
                if q < 1: c = mix(c, (1.3, 1.16, .80), k * (1 - smoothstep(.25, 1, q)))
            row.append(mul(c, 1 / 1.3))
        rows.append(row)
    return rows


def loop(f, u, v, k, *more):
    """Noise that repeats, for a tile."""
    return f(cos(tau * u) * k, sin(tau * u) * k, cos(tau * v) * k + 3.1 * sin(tau * v) * k, *more)


def sand_ink(u, v):
    """Dry sand as a tile, for the part behind the camera."""
    return mix((.140, .112, .078), (.225, .180, .116), clamp(.5 + 1.1 * loop(fbm, u, v, .8, 3, 2)))


MOSSY = [(-.36, .30, .13), (.42, .34, .10), (-.62, -.12, .11), (.60, -.02, .09), (-1.02, .40, .16), (1.15, .42, .14), (-1.62, -.30, .18), (1.75, -.05, .15), (.16, .50, .08), (-1.35, .10, .16)]      # cushions: right, back, size
GROUND_NEAR, GROUND_FAR = .35, 3.35


def ground_rows():
    """The bank from the camera, far to near: dry sand, a damp dark edge, a green breath of moss, a little grit."""
    w, h = 2048, 768; rows = []; q = random.Random(4); grit = {}
    for i in range(900):
        x, b, r, k = q.uniform(-2.6, 2.6), q.uniform(-1.7, .9), q.uniform(.004, .010), q.random(); grit.setdefault((int(x // .08), int(b // .08)), []).append((x, b, r, k))
    reach_ = [waterline(angle((i + .5) / w)) for i in range(w)]
    for j in range(h):
        away = GROUND_FAR * (GROUND_NEAR / GROUND_FAR) ** ((j + .5) / h); row = []
        for i in range(w):
            a = angle((i + .5) / w); p = from_camera(away, a); x, b = dot(p, RIGHT), dot(p, AHEAD); n = fbm(x * 2.6, b * 2.6, 0, 3, 2); f = noise(x * 17, b * 17, 0, 6)
            c = mix((.135, .108, .076), (.235, .188, .120), clamp(.5 + 1.2 * n + .22 * f)); low = height(p) + .007 * noise(x * 4.5, b * 4.5, 0, 8) + .002 * f
            for mx, mb, r in MOSSY:
                d = sqrt((x - mx) ** 2 + (b - mb) ** 2) / (r * 1.9)
                if d < 1.3: c = mix(c, mix((.060, .105, .022), (.13, .19, .040), clamp(.5 + f)), .80 * (1 - smoothstep(.35, 1.1, d + .45 * n + .18 * f)))
            for dx in (-1, 0, 1):
                for db in (-1, 0, 1):
                    for gx, gb, r, k in grit.get((int(x // .08) + dx, int(b // .08) + db), ()):
                        d = sqrt((x - gx) ** 2 + (b - gb) ** 2) / r
                        if d < 1: c = mix(c, mix((.17, .175, .17), (.44, .39, .29), k), .7 * (1 - smoothstep(.6, 1, d)))
            damp = 1 - smoothstep(.16, .54, reach_[i] - away + .10 * noise(x * 4.5, b * 4.5, 0, 8) + .02 * f); c = mix(c, mul((c[0] * .92, c[1], c[2] * 1.08), .30), .95 * damp); c = mix(c, (.050, .062, .040), .5 * (1 - smoothstep(-.062, -.048, low)))
            row.append(c)
        rows.append(row)
    return rows


TINTS = [(.115, .155, .200), (.20, .255, .305), (.33, .385, .42), (.42, .40, .345), (.30, .235, .165), (.155, .175, .175), (.46, .475, .455), (.24, .215, .20)]
def colors_ink(u, v):
    """A small chart of gradients, light at the top. Eight pebbles, fern, grass, moss, butterfly wing and body, then moss tips, clover, flower, bark, wood, reed."""
    k = int(u * 32); x = u * 32 - k
    if k < 8: return mul(TINTS[k], (1.35 - .85 * v) * (1 + .22 * noise(x * 3, v * 5, k, 2)))
    if k < 10: return mul(mix((.36, .50, .070), (.045, .135, .020), smoothstep(0, 1, v)), (1.0, .82)[k - 8])        # fern: light tips, dark heart
    if k < 12: return mix((.42, .54, .105), (.050, .120, .018), smoothstep(0, .95, v))
    if k == 12: return mix((.16, .30, .035), (.030, .075, .012), v)
    if k < 15:                                                                                                   # wing: coral, dark rim, cream dots
        w = u * 32 / 2 - 6.5; c = mix((.90, .26, .035), (.98, .52, .10), smoothstep(1, .1, v)); c = mix(c, (.030, .016, .014), smoothstep(.74, .84, v))
        dot_ = abs((w * 7) % 1 - .5) * 2; return mix(c, (.95, .86, .66), (1 - smoothstep(.45, .6, dot_)) * smoothstep(.85, .88, v) * (1 - smoothstep(.93, .96, v)))
    if k == 15: return (.035, .022, .016)
    if k == 16: return mul(mix((.20, .315, .040), (.032, .078, .012), smoothstep(0, .8, v)), 1 + .25 * noise(x * 4, v * 9, 0, 5))
    if k == 17: return mix(mix((.13, .33, .070), (.045, .165, .035), v), (.34, .50, .22), .7 * exp(-((v - .42) / .09) ** 2))        # clover with its pale band
    if k == 18: return mix((.86, .74, .78), (.72, .36, .50), smoothstep(.35, 1, v))
    if k == 19: return mix((.90, .62, .10), (.60, .30, .03), v)
    if k == 20: return mul(mix((.25, .175, .110), (.070, .048, .034), smoothstep(0, .9, v)), 1 + .5 * noise(x * 9, v * 3, 0, 8))
    if k == 21: return mix((.50, .36, .20), (.27, .17, .085), .5 + .5 * sin(v * 38))
    if k == 22: return mix((.46, .50, .155), (.105, .160, .040), smoothstep(0, .9, v))
    return mix((.23, .115, .045), (.085, .042, .020), v)


def log_moss(t, a):
    """Moss lies on top of the log. t along it, a around it."""
    return smoothstep(.12, .42, sin(a) + .60 * noise(t * 6, cos(a) * 1.4, sin(a) * 1.4, 4) + .16 * noise(t * 34, cos(a) * 6, sin(a) * 6, 8) - .08)


def log_ink(u, v):
    a = tau * v; x, y = cos(a), sin(a); g = log_moss(u, a); f = noise(u * 26, x * 7, y * 7, 3); ridge = noise(u * 4, x * 9 + .5 * f, y * 9, 6)
    bark = mul(mix((.085, .058, .040), (.27, .195, .125), smoothstep(-.30, .40, ridge)), (.62 + .40 * y) * (1 + .4 * f)); soft = mix((.034, .082, .012), (.20, .315, .040), clamp(.45 + .35 * y + .8 * noise(u * 13, x * 3, y * 3, 5) + .4 * f))
    return mix(mul(bark, 1 - .5 * g), soft, smoothstep(.3, .7, g))


STAGE_PICTURES = {"Stage Log": (512, 256, log_ink), "Stage Ground": ground_rows, "Stage Sand": (256, 256, sand_ink), "Stage Colors": (512, 128, colors_ink)}


# ---- Stage ------------------------------------------------------------------------------------------
class Leafy(Mesh):
    """A mesh that knows the place in the picture for each corner."""
    def __init__(self): super().__init__(); self.uv = []
    def add(self, corners, spots, smooth=True): self.face(corners, 0, smooth); self.uv.append(spots)
    def corner_uvs(self): return (x for f in self.uv for p in f for x in p)
    def clean(self): return self
    def take(self, m, spots, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0): self.join(m, at, rot, scale); self.uv += spots


def swatch(k, v, x=.5): return ((k + clamp(x, .06, .94)) / 32, clamp(v, .02, .98))


def height(p):
    """The bank: flat where the golem stands, gently down to the water."""
    d = sub(p, EYE); x, z = dot(d, RIGHT), dot(d, AHEAD); away, a = sqrt(x * x + z * z), atan2(x, z) * 180 / pi
    left = shore(a) - away; near = length((p[0], 0, p[2]))
    bump = .012 * fbm(p[0] * 2.2, p[2] * 2.2, 0, 3, 4) * smoothstep(.30, .75, near)
    return -.070 * (1 - smoothstep(-.12, .50, left)) + bump + .05 * smoothstep(.75, 1.7, dot(p, RIGHT) * -1)


def ground(p): return (p[0], height(p), p[2])


def sheet(points, spots, up):
    """A grid with a place in the picture for each point, facing `up`."""
    m = Leafy(); m.grid(points); m.uv = [(spots[j][i], spots[j][i + 1], spots[j + 1][i + 1], spots[j + 1][i]) for j in range(len(points) - 1) for i in range(len(points[0]) - 1)]
    if dot(m.normal(m.faces[len(m.faces) // 2]), up) < 0: m.faces = [f[::-1] for f in m.faces]; m.uv = [u[::-1] for u in m.uv]
    return m


def inside(x): return clamp(x, .0006, .9994)


def bank(s):
    n, k = 64, 30; far = lambda j: GROUND_FAR * (GROUND_NEAR / GROUND_FAR) ** (j / k)
    s.mesh("Stage Bank", sheet([[ground(from_camera(far(j), angle(i / n))) for i in range(n + 1)] for j in range(k + 1)], [[(inside(i / n), inside(j / k)) for i in range(n + 1)] for j in range(k + 1)], (0, 1, 0)), "Stage Ground")
    tile = lambda p: (p[0] / .62, p[2] / .62)
    low = lambda p: (p[0], p[1] - .002, p[2])                                                 # reaches a little under the front part, so that no gap shows
    back = [[low(ground(from_camera(max(.012, GROUND_FAR * (1 - j / 18) ** 1.8), SPAN - 1.5 + (363 - 2 * SPAN) * i / 36))) for i in range(37)] for j in range(19)]
    m = sheet(back, [[tile(p) for p in r] for r in back], (0, 1, 0)); front = [[low(ground(from_camera(d, angle(i / n)))) for i in range(n + 1)] for d in (GROUND_NEAR + .03, .2, .012)]
    f = sheet(front, [[tile(p) for p in r] for r in front], (0, 1, 0)); m.take(f, f.uv)
    spot = [add(ground(add(EYE, (x, 0, z))), (0, -.004, 0)) for x, z in ((-.03, -.03), (-.03, .03), (.03, .03), (.03, -.03))]; m.add(tuple(m.point(p) for p in spot), [tile(p) for p in spot])
    m.uv = [(u[0], u[i], u[i + 1]) for u in m.uv for i in range(1, len(u) - 1)]; m.faces = [(f[0], f[i], f[i + 1]) for f in m.faces for i in range(1, len(f) - 1)]; m.slots = [0] * len(m.faces); m.smooth = [True] * len(m.faces); s.mesh("Stage Bank Behind", m, "Stage Sand")


def water(s):
    n, k = 64, 26
    s.mesh("Stage Water", sheet([[from_camera(FAR * (NEAR / FAR) ** (j / k), angle(i / n), -.048) for i in range(n + 1)] for j in range(k + 1)], [[(inside(i / n), inside(j / k)) for i in range(n + 1)] for j in range(k + 1)], (0, 1, 0)), "Stage Water")
    k = 14; s.mesh("Stage Far Bank", sheet([[from_camera(FAR * .995, angle(i / n), -.05 + TALL * (1 - j / k) ** 1.7) for i in range(n + 1)] for j in range(k + 1)], [[(inside(i / n), inside(j / k)) for i in range(n + 1)] for j in range(k + 1)], mul(AHEAD, -1)), "Stage Far Bank")


def pebble(seed, goal, soft=16):
    q = random.Random(seed); planes = [(unit((q.gauss(0, 1), q.gauss(0, 1), q.gauss(0, 1))), q.uniform(.76, .86)) for _ in range(3)]
    return G.stone(G.Shape((1, q.uniform(.42, .62), q.uniform(.66, .92)), planes, seed, 2.15, soft), goal, n=7)


def pebbles(s):
    """Two loose groups of small stones, set around, and a few larger ones by hand."""
    kinds = [pebble(60 + i, 44) for i in range(6)]
    def lay(m, stone_, at, turn_, size, tint):
        base = [stone_.points[c][1] for f in stone_.faces for c in f]; lo, hi = min(base), max(base); spots = [[swatch(tint, 1 - (stone_.points[c][1] - lo) / (hi - lo), .5 + .4 * stone_.points[c][0]) for c in f] for f in stone_.faces]
        m.take(stone_, spots, at, turn_, size)
    for g in range(3):                                                                         # a big one, a few middle ones, many small ones that rolled against them
        q = random.Random(90 + g); m, placed = Leafy(), []; sizes = [.046, .036] + [.026] * 3 + [.018] * 6 + [.012] * 11
        for r in sizes:
            r *= q.uniform(.88, 1.12)
            for _ in range(200):
                a, d = q.uniform(0, tau), abs(q.gauss(0, .055 + .0016 / r)) * (1 + _ / 50); x, z = d * cos(a) * 1.25, d * sin(a) * .8
                if all(sqrt((x - u) ** 2 + (z - v) ** 2) > (r + w) * .90 for u, v, w in placed): break
            placed.append((x, z, r)); lay(m, q.choice(kinds), (x, r * .20, z), (q.uniform(-9, 9), q.uniform(0, 360), q.uniform(-9, 9)), r, q.choice((0, 1, 1, 2, 3, 4, 5, 6, 7)))
        s.mesh(f"Stage Pebbles {g + 1}", m, "Stage Colors")
    where = [(-.52, .40, 20), (.56, .30, 140), (.34, .50, 60), (-.44, -.20, 250), (.47, -.24, 80), (-.12, .58, 310), (-1.05, .30, 200), (1.18, .20, 10), (.92, .40, 170), (-1.35, -.10, 60), (.70, .52, 330), (1.55, .0, 120), (-.82, -.55, 270), (.95, -.60, 45), (-1.75, .15, 95), (1.95, -.35, 215), (-.78, .56, 150), (.16, -.62, 190), (.44, .56, 280), (-1.9, -.5, 30), (1.35, .38, 100)]
    for i, (x, b, a) in enumerate(where):
        name, at = f"Stage Pebbles {i % 3 + 1}", ground(beside(x, b)); spot = f"Stage Pebbles {i + 1}"
        if i < 3: s.place(name, at, (0, a, 0))
        else: s.instance(name, spot, at, (0, a, 0), .92 + .22 * sin(i * 5))
    m = Leafy()
    for i, stone_ in enumerate(STONES): shape, at, rot, r = set_stone(i); lay(m, shape, at, rot, r, stone_[3])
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


def cushion(m, at, r, seed):
    """A soft dome of moss with smaller domes on it."""
    knobs = [(unit((sin(i * 2.4 + seed) * .8, .55 + .4 * cos(i * 1.7 + seed), cos(i * 2.4 + seed) * .8)), .55 + .2 * sin(i * 3.1)) for i in range(6)]; rows, light = [], []
    for j in range(6):
        t = pi / 2 * j / 5 * 1.08; ring, spots = [], []
        for i in range(14):
            a = tau * i / 14 + .22 * (j % 2); d = (sin(t) * cos(a), cos(t), sin(t) * sin(a)); up = max(0, max(1 - length(sub(d, k)) / w for k, w in knobs)); k = r * (.84 + .34 * sqrt(up) + .10 * noise(d[0] * 2 + seed, d[1] * 2, d[2] * 2, 3))
            ring.append(m.point(add(at, (d[0] * k, d[1] * k * .55 - r * .03, d[2] * k)))); spots.append((.92 - .62 * d[1] - .45 * up, .5 + .4 * sin(i * 2 + j)))
            if j == 0: ring, spots = ring * 14, spots * 14; break
        rows.append(ring); light.append(spots)
    for j in range(5):
        for i in range(14):
            k = (i + 1) % 14; q = [(j, i), (j, k), (j + 1, k), (j + 1, i)] if j else [(0, 0), (1, k), (1, i)]
            m.add(tuple(rows[y][x] for y, x in q), [swatch(16, *light[y][x]) for y, x in q])
    return m


def upright(m):
    """Every face looks away from the middle of its own cushion: all of them were laid the same way round."""
    f = m.faces[0]
    if m.normal(f)[1] < 0: m.faces = [x[::-1] for x in m.faces]; m.uv = [u[::-1] for u in m.uv]
    return m


def stalk(m, a, b, w, k):
    """A thin three-sided stem."""
    r = [[m.point(add(p, (w * z * cos(i * tau / 3), 0, w * z * sin(i * tau / 3)))) for i in range(3)] for p, z in ((a, 1), (mix(a, b, .5), .9), (b, .7))]
    for j in range(2):
        for i in range(3): n = (i + 1) % 3; m.add((r[j][i], r[j + 1][i], r[j + 1][n], r[j][n]), [swatch(k, .95 - .45 * (j + e)) for e in (0, 1, 1, 0)])


def small_life(s):
    """Moss cushions, clover and little flowers near his feet."""
    for g in range(2):
        m = Leafy()
        for i, (x, z, r) in enumerate(((0, 0, 1), (.95, .35, .62), (-.70, .62, .55), (.30, -.85, .48))[:4 - g]): cushion(m, (x, 0, z), r, g * 5 + i * 1.7)
        s.mesh(f"Stage Moss {g + 1}", upright(m), "Stage Colors")
    for i, (x, b, r) in enumerate(MOSSY):
        name = f"Stage Moss {i % 2 + 1}"; at = add(ground(beside(x, b)), (0, -.004, 0))
        if i < 2: s.place(name, at, (0, i * 97, 0), r * .62)
        else: s.instance(name, f"Stage Moss {i + 1}", at, (0, i * 97, 0), r * .62)
    m = Leafy(); q = random.Random(31)
    for i in range(9):
        a, d = i * 2.4, .019 * sqrt(i); foot = (d * cos(a) * 1.3, -.004, d * sin(a)); top = add(foot, (.012 * cos(a), q.uniform(.018, .036), .012 * sin(a))); stalk(m, foot, top, .0013, 17); size = q.uniform(.017, .024)
        for k in range(3):
            b = a + k * tau / 3 + .3; o, c = (cos(b), .22, sin(b)), (-sin(b), 0, cos(b)); P = [m.point(add(top, add(mul(o, size * x), mul(c, size * y)))) for x, y in ((.04, 0), (.62, -.50), (1.0, -.30), (.86, 0), (1.0, .30), (.62, .50))]; V = [swatch(17, v, h) for v, h in ((.98, .5), (.45, .1), (.05, .3), (.18, .5), (.05, .7), (.45, .9))]
            for f in ((0, 1, 2, 3), (0, 3, 4, 5)): m.add(tuple(P[j] for j in f[::-1]), [V[j] for j in f[::-1]])
    s.mesh("Stage Clover 1", m, "Stage Green")
    m = Leafy()
    for i in range(4):
        a, d = i * 2.4 + 1, .026 * i ** .7; foot = (d * cos(a), -.004, d * sin(a)); top = add(foot, (.010 * cos(a), q.uniform(.036, .062), .010 * sin(a) + .006)); stalk(m, foot, top, .0014, 17); size = q.uniform(.015, .019); lean = unit((.35 * cos(a), 1, .35 * sin(a) + .45)); e1 = unit(cross(lean, (1, 0, 0))); e2 = cross(lean, e1)
        def out(b, r, up): return m.point(add(top, add(mul(add(mul(e1, cos(b)), mul(e2, sin(b))), size * r), mul(lean, size * up))))
        for k in range(5):
            b = k * tau / 5; m.add((out(b, .15, .02), out(b - .50, .78, .16), out(b, 1.05, .24), out(b + .50, .78, .16)), [swatch(18, .95), swatch(18, .4, .1), swatch(18, .05), swatch(18, .4, .9)])
        c = out(0, 0, .38); ring = [out(k * tau / 6, .30, .14) for k in range(6)]
        for k in range(6): m.add((c, ring[k], ring[(k + 1) % 6]), [swatch(19, .1), swatch(19, .8), swatch(19, .8)])
    s.mesh("Stage Flower 1", m, "Stage Green")
    for name, spots in (("Stage Clover", ((-.35, -.12, 1.1), (.37, -.10, 1.0), (-.47, .20, 1.2), (.16, -.33, .95), (.52, .16, 1.1), (-.70, -.02, 1.2), (.75, .25, 1.2), (-1.25, -.32, 1.4), (1.3, -.25, 1.3))), ("Stage Flower", ((-.41, -.07, 1.0), (.46, .02, 1.1), (.22, -.36, .9), (-.60, .25, 1.15), (.90, .22, 1.2), (-1.42, -.22, 1.3), (1.6, .05, 1.2)))):
        for i, (x, b, k) in enumerate(spots):
            at = ground(beside(x, b))
            if i == 0: s.place(name + " 1", at, (0, 40, 0), k)
            else: s.instance(name + " 1", f"{name} {i + 1}", at, (0, 40 + i * 71, 0), k)


def log(s):
    """An old mossy log to the left of the picture."""
    A, B = from_camera(2.62, -53), from_camera(2.16, -27); axis = unit(sub(B, A)); long = length(sub(A, B)); mid = ground(mix(A, B, .5)); m = Leafy(); n, k = 22, 20; rows = []
    for i in range(n + 1):
        t = i / n; x = (t - .5) * long; r = .092 * (1 + .16 * t + .10 * sin(t * 9)); c = (x, .070 + .018 * sin(t * 4.2), .035 * sin(t * 3.4)); ring = []
        for j in range(k):
            a = tau * j / k; ridge = .10 * noise(cos(a) * 3.2, sin(a) * 3.2, t * 2.2, 6) + .035 * (j % 2); g = log_moss(t, a)
            ring.append(m.point(add(c, (0, r * sin(a) * (1 + ridge * (1 - g) + g * (.20 + .12 * noise(t * 16, a * 3, 0, 9))), r * cos(a) * (1 + ridge * (1 - g) + g * .14)))))
        rows.append(ring)
    for i in range(n):
        for j in range(k): m.add((rows[i][j], rows[i + 1][j], rows[i + 1][(j + 1) % k], rows[i][(j + 1) % k]), [(inside(x / n), inside(y / k)) for x, y in ((i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1))])
    if m.normal(m.faces[k * 5 + 5])[1] < 0: m.faces = [f[::-1] for f in m.faces]; m.uv = [u[::-1] for u in m.uv]
    s.mesh("Stage Log", m, "Stage Log"); wood = m; m = Leafy()
    for i, way in ((0, -1), (n, 1)):
        ring = [m.point(wood.points[p]) for p in rows[i]]; c = m.point(add(mul(tuple(sum(m.points[p][h] for p in ring) for h in range(3)), 1 / k), (-.012 * way, 0, 0)))
        for j in range(k): f = (c, ring[j], ring[(j + 1) % k]); f = f if way * m.normal(f)[0] > 0 else f[::-1]; m.add(f, [swatch(21, .02 if p == c else .96) for p in f], False)
    stub = tube([(.16, .12, .03), (.20, .20, .07), (.21, .26, .11)], [.030, .023, .017], 8); m.take(stub, [[swatch(20, .8 - 2.4 * (stub.points[c][1] - .10)) for c in f] for f in stub.faces])
    s.mesh("Stage Log Ends", m, "Stage Colors")
    for name in ("Stage Log", "Stage Log Ends"): s.place(name, mid, (0, atan2(-axis[2], axis[0]) * 180 / pi, 0))
    for i, (x, z, r) in enumerate(((-.40, .13, .10), (.12, .16, .07), (.44, -.05, .09))):
        side = cross((0, 1, 0), axis); s.instance("Stage Moss 1", f"Stage Log Moss {i + 1}", add(ground(add(mid, add(mul(axis, x), mul(side, -z)))), (0, -.004, 0)), (0, i * 80, 0), r * .6)


def reeds(s):
    """High reeds with brown heads to the right of the picture."""
    m = Leafy(); q = random.Random(14)
    for i in range(26):
        a = q.uniform(0, tau); d = .19 * sqrt(q.random()); foot = (d * cos(a) * 1.5, -.05, d * sin(a)); tall = q.uniform(.42, .92); lean = (q.uniform(-.22, .26), 0, q.uniform(-.2, .2)); head = i % 4 == 0
        if head:
            tall += .14; top = add(foot, add((0, tall, 0), mul(lean, tall))); stalk(m, foot, top, .0042, 22); way = unit(sub(top, foot)); c = tube([sub(top, mul(way, .015)), add(top, mul(way, -.005)), add(top, mul(way, .075)), add(top, mul(way, .088))], [.004, .0115, .0115, .003], 7); m.take(c, [[swatch(23, .5 - .4 * sin(p * 2)) for p in f] for f in c.faces]); stalk(m, add(top, mul(way, .08)), add(top, mul(way, .125)), .0018, 22); continue
        face, out = (-sin(a), 0, cos(a)), (cos(a), 0, sin(a)); w = q.uniform(.0045, .0085); bend = q.uniform(.12, .75); rows = []; T = (0, .3, .55, .78, 1)
        for t in T: c = add(foot, add((0, tall * (t - .30 * bend * t ** 3), 0), mul(out, tall * bend * t ** 2.3))); z = w * (1 - t ** 2.2); rows.append([m.point(add(c, mul(face, -z))), m.point(add(c, mul(face, z)))] if t < 1 else [m.point(c)])
        for (u, v), ta, tb in zip(zip(rows, rows[1:]), T, T[1:]):
            if len(v) == 2: m.add((u[0], u[1], v[1], v[0]), [swatch(22, 1 - ta, .2), swatch(22, 1 - ta, .8), swatch(22, 1 - tb, .8), swatch(22, 1 - tb, .2)])
            else: m.add((u[0], u[1], v[0]), [swatch(22, 1 - ta, .2), swatch(22, 1 - ta, .8), swatch(22, .02)])
    s.mesh("Stage Reeds 1", m, "Stage Green")
    for i, (a, d, k) in enumerate(((31, -.02, 1.0), (39, .10, .86), (47, -.05, 1.12), (57, .08, .95), (66, .0, 1.1))):
        at = from_camera(shore(a) + d, a, -.05)
        if i == 0: s.place("Stage Reeds 1", at, (0, 0, 0), k)
        else: s.instance("Stage Reeds 1", f"Stage Reeds {i + 1}", at, (0, i * 73, 0), k)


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
            def spot(i): x, z = lobe[i]; return ((13 + 2 * (.04 + .92 * i / (len(lobe) - 1))) / 32, .03 + .95 * sqrt((x - .001) ** 2 + z * z) / far if 0 < i < len(lobe) - 1 else .10)
            for i in range(len(lobe) - 1):
                f = (hub, ring[i], ring[i + 1]); u = [((13 + 1) / 32, .02), spot(i), spot(i + 1)]
                if m.normal(f)[1] < 0: f, u = f[::-1], u[::-1]
                m.add(f, u)
        s.mesh(f"Stage Butterfly {label} Wing", m, "Stage Green"); s.tool("object_reparent", object=f"Stage Butterfly {label} Wing", parent="Stage Butterfly", preserveWorld=False)
    m = Leafy(); body = tube([(0, 0, -.017), (0, .001, -.006), (0, .0015, .006), (0, .001, .013)], [.0008, .0019, .0025, .0014], 6)
    for x in (-1, 1): body.join(tube([(x * .0006, .002, .0125), (x * .006, .006, .024)], [.0005, .0007], 3))
    m.take(body, [[swatch(15, .5)] * len(f) for f in body.faces]); s.mesh("Stage Butterfly Body", m, "Stage Green"); s.tool("object_reparent", object="Stage Butterfly Body", parent="Stage Butterfly", preserveWorld=False)


FEELERS = ("Feelers In", "Feeler Out")                    # the shape keys of the snail


# ---- The golem -------------------------------------------------------------------------------------
def golem(s):
    m, uv, owns, fields = G.whole(); m.clean = lambda: m; m.corner_uvs = lambda: (x / G.SIZE for f in uv for p in f for x in p)
    s.mesh("Moss Golem", m, "Golem")
    s.tool("rig_create_skeleton", name=RIG, preset="custom", joints=G.joints())
    s.tool("rig_set_weights", object="Moss Golem", skeleton=RIG, weights=[{"bones": {b: 1}, "vertexIDs": ids} for b, ids in owns.items()])
    q = G.snail(); spots = [G.place_in(fields, G.LOOKS[id(q), i]) for i in range(len(q.faces))]; q.clean = lambda: q; q.corner_uvs = lambda: (x / G.SIZE for f in spots for p in f for x in p)
    s.mesh("Snail", q, "Golem")
    for name, other in zip(FEELERS, (G.snail(1), G.snail(0, 1))): s.tool("shape_key_add", object="Snail", name=name, weight=0, vertexDeltas=[{"vertexID": i + 1, "delta": [round(v, 6) for v in sub(b, a)]} for i, (a, b) in enumerate(zip(q.points, other.points)) if length(sub(a, b)) > 1e-7])


def animate(s, ids):
    rest = G.bones(**G.STAND)
    for clip, (frames, at) in G.CLIPS.items():
        keys = []
        for f in range(frames):
            where = at(f)[0]; keys.append({"frame": f, "moves": G.moves(where, rest)})
        s.tool("rig_animate", skeleton=RIG, clip=clip, fps=24, loopFrame=frames, smooth=False, keys=keys)
        for k, key in enumerate(ids, 1):
            much = [round(at(f % frames)[k], 3) for f in range(0, frames + 1, 2)]
            for i, v in enumerate(much):
                if i in (0, len(much) - 1) or v != much[i - 1] or v != much[i + 1]: s.tool("animation_edit", operation="insert", object="Snail", channel="shapeWeight", element=key, frame=2 * i, newValue=v, interpolation="linear", clip=clip)
        for f in range(0, frames + 1, 2):                                   # four beats a second, wings a little longer up than down
            a = tau * f / 24 * 4 if frames % 6 == 0 else tau * f / frames * round(frames / 6); up = 34 + 40 * sin(a)
            for side, label in ((1, "Left"), (-1, "Right")): s.tool("keyframe_insert", object=f"Stage Butterfly {label} Wing", channel="rotation", frame=f, value=[0, 0, round(side * up, 2)], interpolation="linear", clip=clip)
        home = add(BUTTERFLY, add(mul(RIGHT, .25), (0, .045, 0))) if clip == "Wave" else BUTTERFLY          # out of the way of the waving hand
        for f in range(0, frames + 1, 4 if frames < 40 else 8):
            a = tau * f / frames; s.tool("keyframe_insert", object="Stage Butterfly", channel="translation", frame=f, value=[round(v, 4) for v in add(home, (.012 * sin(a), .010 * sin(2 * a), .010 * cos(a) - .010))], interpolation="cubicHermite", clip=clip)
    s.tool("animation_clip", clip="Look at the Snail", activate=True)


def materials(s):
    for name, path in pictures().items(): s.tool("image_add", name=name, path=str(path))
    s.material("Golem", (1, 1, 1), 1, 0, emissive=[1.1, 1.1, 1.1], doubleSided=True)
    s.material("Stage Sand", (1, 1, 1), .92); s.material("Stage Ground", (1, 1, 1), .90)
    s.material("Stage Colors", (1, 1, 1), .66); s.material("Stage Log", (1, 1, 1), .92)
    s.material("Stage Green", (1, 1, 1), .62, emissive=[.34, .34, .34], doubleSided=True)     # the morning sun shines through leaves
    s.material("Stage Water", (0, 0, 0), 1, 1, emissive=[1.3, 1.3, 1.3], ior=1.0)             # black, so that no light falls on the painted distance: it brings its own
    s.material("Stage Far Bank", (0, 0, 0), 1, 1, emissive=[1.05, 1.05, 1.05], ior=1.0)
    def give(m, channel, image, **more): return {"op": "material.texture", "materialID": m, "channel": channel, "imageID": image, **more}
    edge = {"settings": {"wrap": "clampToEdge"}}
    s.tool("build_steps", label="Pictures", steps=[give("Golem", "baseColor", "Golem Color"), give("Golem", "normal", "Golem Relief"), give("Golem", "metallicRoughness", "Golem Gloss"), give("Golem", "emissive", "Golem Glow"),
        give("Stage Ground", "baseColor", "Stage Ground", **edge), give("Stage Sand", "baseColor", "Stage Sand"), give("Stage Log", "baseColor", "Stage Log", **edge), give("Stage Colors", "baseColor", "Stage Colors", **edge), give("Stage Green", "baseColor", "Stage Colors", **edge), give("Stage Green", "emissive", "Stage Colors", **edge),
        give("Stage Water", "emissive", "Stage Water", **edge), give("Stage Far Bank", "emissive", "Stage Far Bank", **edge)])


_s = -38 * pi / 180                                        # a little more to the side than the painted sun, for a wider bright rim
SUN = unit(add(add(mul(RIGHT, sin(_s)), mul(AHEAD, cos(_s))), (0, .68, 0)))        # low, behind him at the left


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
    bank(s); water(s); pebbles(s); green(s); small_life(s); log(s); reeds(s); butterfly(s)
    animate(s, [next(k["id"] for k in keys if k["name"] == n) for n in FEELERS])
    s.tool("game_asset_set", objects=["Moss Golem"], levels=[{"triangles": .5, "below": .30}, {"triangles": .25, "below": .12}], collision=[{"shape": "capsule", "radius": .19, "height": .46, "center": [0, .23, 0]}])
    s.tool("game_asset_set", objects=["Snail"], levels=[{"triangles": .62, "below": .04}, {"triangles": .40, "below": .015}], collision=[{"shape": "sphere"}])
    s.tool("environment_set", preset="daylight", backgroundColor=[.62, .70, .62], exposureStops=0, ambientIntensity=.60, hdriVisibleInBackground=False)
    s.tool("object_add_light", name="Stage Sun", kind="directional", position=list(mul(SUN, 6)), target=[0, 0, 0], intensity=8, color=[1, .78, .48], castsShadows=True)
    s.tool("object_add_light", name="Stage Rim", kind="directional", position=list(mul(add(add(mul(RIGHT, -.45), mul(AHEAD, .60)), (0, .95, 0)), 5)), target=[0, .2, 0], intensity=2.2, color=[1, .86, .58], castsShadows=False)          # the glowing haze around the sun: a wide soft edge
    s.tool("object_add_light", name="Stage Morning Sky", kind="directional", position=list(mul(add(add(mul(RIGHT, .50), mul(AHEAD, -.85)), (0, .62, 0)), 5)), target=[0, .2, 0], intensity=1.9, color=[1, .97, .93], castsShadows=False)          # keeps his face readable
    s.tool("configure_post_process", preset="cinema", toneMapper="neutral", bloomEnabled=True, bloomThreshold=1.15, bloomIntensity=.16, vignetteIntensity=.10, ssaoEnabled=True, ssaoRadius=.05, ssaoIntensity=.7)
    s.tool("object_add_camera", name="Golem Camera", position=list(EYE), target=list(AIM), focalLengthMM=LENS, setActive=True)
    s.camera = "Golem Camera"; s.focus = round(AWAY - .02, 3); s.fstop = 2.8
    s.tool("camera_edit", action="set", camera="Golem Camera", blur=True, fStop=2.8, focusDistance=s.focus)
