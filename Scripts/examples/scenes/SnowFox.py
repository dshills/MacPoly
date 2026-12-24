"""A red fox in deep fresh snow at first light. Real fur: tufts grown on a smooth body by geometry nodes."""
import random
import tempfile
from math import tan
from pathlib import Path
from kit import *
from scenes.parts_snowfox import *

HEADING, HEAD_TURN = -30.0, -34.0
HEAD = 1.10
LEGS = .040                      # longer legs than the first sketch of the body
SNOW = .045                      # the snow stands this high on the legs
FOX = (-.10, -SNOW, 0.0)         # where the fox stands, paws below the snow
NECK = (.283, .492 + LEGS, .0)          # middle of the skull, in the fox's own space
TAIL = (-.235, .335 + LEGS, .0)         # root of the tail
ORANGE, DARK, WHITE, BLACK = (.78, .178, .012), (.44, .075, .006), (.97, .96, .95), (.020, .016, .016)

# ---- The body --------------------------------------------------------------
# foot, knee and hip places for each leg: (shoulder, elbow, wrist, paw)
FORE = [((.120, .325, .040), (.090, .205, .050), (.072, .095, .044), (.060, .022, .044)),
        ((.125, .325, -.040), (.105, .205, -.052), (.150, .095, -.044), (.160, .022, -.044))]
HIND = [((-.180, .300, .038), (-.145, .198, .058), (-.270, .125, .050), (-.255, .022, .050)),
        ((-.175, .300, -.038), (-.115, .200, -.058), (-.205, .120, -.050), (-.178, .022, -.050))]


def body_field():
    parts = [(egg((.085, .290, 0), (.130, .096, .070), 8), 0), (egg((-.045, .305, 0), (.125, .076, .057)), .05),
             (egg((-.175, .312, 0), (.090, .080, .060), -10), .05), (cone((.125, .345, 0), (.222, .415, 0), .076, .057), .06),
             (cone((.222, .415, 0), (.276, .484, 0), .057, .046), .04), (egg((.02, .318, 0), (.12, .060, .050)), .05), (egg((.165, .275, 0), (.060, .080, .052), 20), .05)]
    for hip, elbow, wrist, paw in FORE:
        parts += [(cone(hip, elbow, .040, .025), .04), (cone(elbow, wrist, .0185, .0105), .02), (cone(wrist, paw, .0105, .0098), .010),
                  (egg((paw[0] + .012, .015, paw[2]), (.027, .015, .018)), .014)]
    for hip, knee, hock, paw in HIND:
        parts += [(cone(hip, knee, .058, .034), .05), (cone(knee, hock, .030, .0125), .025), (cone(hock, paw, .0125, .0100), .010),
                  (egg((paw[0] + .014, .015, paw[2]), (.029, .015, .018)), .014)]
    trunk = joined(parts)
    return lambda p: trunk((p[0], shorter(p[1]), p[2]))


def shorter(y): return y - LEGS * smoothstep(.02, .24, y)


def body_look(p, n):
    if p[1] < SNOW - .025: return None
    x, y, z = p = (p[0], shorter(p[1]), p[2])
    up = clamp((x - .15) / .12) * smoothstep(.30, .36, y)           # 0 on the trunk, 1 on the neck
    leg = smoothstep(.235, .185, y)
    side = 1 if z > 0 else -1
    trunk = (-1, -.28 - .5 * smoothstep(.33, .24, y), .0)
    neck = (-.62, -.78, side * .10)
    chest = (-.12, -1, 0)
    flow = mix(trunk, neck, up)
    front = smoothstep(.15, .55, n[0]) * smoothstep(.12, .17, x)
    flow = mix(flow, chest, front)
    flow = mix(flow, (-.18, -1, 0), leg)
    belly = smoothstep(-.45, -.85, n[1]) * (1 - leg)
    size = lerp(1.0, 1.55, up)
    size = lerp(size, 1.65, front)
    size = lerp(size, 1.25, belly)
    size = lerp(size, .27, smoothstep(.235, .140, y))
    size = lerp(size, 1.25, smoothstep(-.19, -.25, x) * (1 - leg))
    size *= 1 + .25 * noise(x * 28, y * 28, z * 28 + 40, 3)
    throat = smoothstep(.30, .62, dot(n, (.80, -.60, 0))) * smoothstep(.10, .16, x) * smoothstep(.19, .23, y)
    white = max(throat, .85 * belly)
    white = max(white, .5 * smoothstep(-.5, -.9, n[1]) * leg)
    socks = smoothstep(.215, .155, y + .012 * noise(x * 60, y * 60, z * 60, 5)) if x > 0 else smoothstep(.150, .105, y + .010 * noise(x * 60, y * 60, z * 60, 5))
    black = max(.97 * socks, .16 * smoothstep(.55, .95, n[1]) * (1 - up))
    lift = lerp(24, 34, max(up, front)) - 13 * leg
    kind = 0 if size > .62 else 1
    return lay(flow, n, lift), size, white, black, (lerp(1.7, 1.0, smoothstep(.65, 1.05, size)) if kind == 0 else 2.8), kind


# ---- The tail --------------------------------------------------------------
TAIL_PATH = [((.020, .0, 0), .024), ((-.055, -.022, .0), .024), ((-.125, -.080, .004), .031), ((-.200, -.142, .010), .038),
             ((-.280, -.176, .018), .039), ((-.355, -.176, .028), .031), ((-.420, -.155, .038), .016)]


def tail_field():
    return joined([(cone(a, b, ra, rb), .02) for (a, ra), (b, rb) in zip(TAIL_PATH, TAIL_PATH[1:])])


def along_tail(p):
    best = (1e9, 0, (1, 0, 0))
    for i, ((a, _), (b, _)) in enumerate(zip(TAIL_PATH, TAIL_PATH[1:])):
        d = sub(b, a)
        t = clamp(dot(sub(p, a), d) / dot(d, d))
        gap = length(sub(p, add(a, mul(d, t))))
        if gap < best[0]: best = (gap, (i + t) / (len(TAIL_PATH) - 1), unit(d))
    return best[1], best[2]


def tail_look(p, n):
    t, d = along_tail(p)
    size = lerp(1.05, 1.95, smoothstep(.05, .40, t)) * (1 + .22 * noise(p[0] * 30, p[1] * 30, p[2] * 30, 8))
    size = lerp(size, 1.6, smoothstep(.85, 1, t))
    white = smoothstep(.72, .80, t + .03 * noise(p[0] * 50, p[1] * 50, p[2] * 50, 4))
    black = .30 * smoothstep(.35, .62, t) * (1 - white) * (.6 + .8 * noise(p[0] * 35, p[1] * 35, p[2] * 35, 9))
    return lay(add(d, (0, -.12, 0)), n, lerp(38, 30, t)), size, white, black, 1.0, 0


# ---- The head. Its middle is the skull, the nose points along +X -----------
EYE = (.0475, .0125, .0275)
EYE_OUT = unit((.80, .17, .62))


def head_field():
    parts = [(egg((-.004, .004, 0), (.054, .044, .046)), 0), (cone((.030, -.005, 0), (.070, -.012, 0), .028, .0178), .026),
             (cone((.070, -.012, 0), (.130, -.0185, 0), .0172, .0100), .016), (cone((.030, -.030, 0), (.112, -.0300, 0), .014, .0058), .012)]
    for side in (1, -1):
        parts += [(egg((.004, -.018, side * .034), (.036, .029, .023)), .026), (egg((.040, .0225, side * .022), (.018, .0085, .013), -14), .014),
                  (egg((.100, -.0195, side * .0080), (.022, .0088, .0080)), .010)]
    parts.append((cone((-.030, -.010, 0), (-.070, -.060, 0), .044, .046), .04))
    return joined(parts)


def head_look(p, n):
    x, y, z = p
    side = 1 if z > 0 else -1
    a = abs(z)
    if x < -.075 or length(sub((x, y, a), EYE)) < .0126: return None
    if x > .126 and length(sub(p, (.137, -.0145, 0))) < .0125: return None
    back = smoothstep(.055, -.02, x)
    flow = add((-1, .10, 0), mul((.20, -.55, side * .75), smoothstep(.055, .0, x) * smoothstep(.010, -.02, y)))
    flow = mix(flow, (-.55, -1, 0), smoothstep(-.35, -.8, n[1]))
    size = lerp(.13, .24, smoothstep(.085, .03, x))
    size = lerp(size, .42, smoothstep(.030, -.005, x))
    cheek = smoothstep(.026, -.020, x) * smoothstep(.012, -.016, y)
    size = lerp(size, 1.12, cheek)
    size = lerp(size, .95, smoothstep(-.015, -.05, x))
    size *= 1 + .2 * noise(x * 60, y * 60, z * 60, 2)
    # White: the upper lip, the chin, the cheeks and the throat.
    line = lerp(-.0175, -.0095, smoothstep(.124, .070, x))
    line = lerp(line, -.0150, smoothstep(.040, .0, x)) + .003 * noise(x * 90, y * 90, z * 90, 6)
    white = smoothstep(line + .0035, line - .0035, y)
    white = max(white * smoothstep(-.050, -.020, x), white * smoothstep(-.2, -.6, n[1]))
    white = max(white, .55 * smoothstep(.0075, .0035, abs(length(sub((x, y, a), add(EYE, (.002, .013, .002)))) - .003)) * smoothstep(.020, .024, y) * .6)
    # The dark line from the eye down to the lip.
    s, e = (.062, .0045, .0205), (.104, -.0140, .0118)
    d = sub(e, s)
    t = clamp(dot(sub((x, y, a), s), d) / dot(d, d))
    tear = smoothstep(.0065, .0025, length(sub((x, y, a), add(s, mul(d, t))))) * .72
    ring = smoothstep(.0160, .0128, length(sub((x, y, a), EYE)))
    black = max(tear, .92 * ring)
    white *= 1 - tear
    kind = 0 if size > .66 else 1
    return lay(flow, n, lerp(16, 30, back)), size, white, black, (1.0 if kind == 0 else lerp(5.0, 2.4, back)), kind


# ---- Ears: cupped leaves ----------------------------------------------------
def ear_point(a, t, side, out=0.0):
    w = .0285 * (1 - t ** 2.1) ** .80 * (1 + .30 * t * (1 - t) * 4 * .5)
    cup = .013 * (1 - t * .55)
    q = (-(1 - a * a) * cup + out, t * .096, a * w)             # opens toward +X
    q = rotate(q, (side * 13, 0, 0))
    q = rotate(q, (0, -side * 24, 0))
    return add(q, (-.016 - .012 * t, .030, side * .0315))


def ear(side):
    n, m = 14, 18
    front = [[ear_point(2 * i / n - 1, j / m * .985, side) for i in range(n + 1)] for j in range(m + 1)]
    behind = [[ear_point((2 * i / n - 1), j / m * .985, side, -.0032 * (1 - (2 * i / n - 1) ** 2)) for i in range(n + 1)] for j in range(m + 1)]
    points = [p for r in front for p in r]
    inner = [(j * (n + 1) + i, j * (n + 1) + i + 1, (j + 1) * (n + 1) + i + 1, (j + 1) * (n + 1) + i) for j in range(m) for i in range(n)]
    back = [p for r in behind for p in r]
    def good(ps, fs, want):
        f = fs[len(fs) // 2]
        q = cross(sub(ps[f[1]], ps[f[0]]), sub(ps[f[2]], ps[f[0]]))
        return fs if q[0] * want > 0 else [g[::-1] for g in fs]
    return (points, good(points, inner, 1)), (back, good(back, inner, -1))


def ear_look(side, inside):
    tip, root = ear_point(0, .985, side), ear_point(0, 0, side)
    up = unit(sub(tip, root))
    def look(p, n):
        t = clamp(dot(sub(p, root), up) / .096)
        rim = [ear_point(a, t * .985, side) for a in (-1, 1)]
        edge = min(length(sub(p, q)) for q in rim)
        if inside:
            near = min(rim, key=lambda q: length(sub(p, q)))
            flow = add(mul(up, .9), mul(unit(sub(ear_point(0, t, side), near)), .55))
            size = lerp(.95, .30, smoothstep(.15, .85, t)) * lerp(1.0, .55, smoothstep(.003, .014, edge))
            return lay(flow, n, 38), size, lerp(.92, .55, t), .10 + .32 * smoothstep(.006, .016, edge), (.8 if size > .62 else 1.9), (0 if size > .62 else 1)
        dark = smoothstep(.12, .42, t + .05 * noise(p[0] * 80, p[1] * 80, p[2] * 80, 7))
        return lay(up, n, 7), lerp(.44, .30, t) * lerp(.7, 1, smoothstep(.001, .008, edge)), 0, .97 * dark, 3.4, 1
    return look


# ---- Eyes, nose, whiskers ---------------------------------------------------
def almond(a):
    """The opening of the eye, in the plane across the look. The inner corner is lower and longer."""
    x, y = cos(a), sin(a)
    return x * .0106 + (.0016 if x > .85 else 0), y * (.0062 if y > 0 else .0052) * (1 - .25 * abs(x) ** 3) - .0014 * x


def eye(m, side, slots):
    """slots: lid, white of the eye, iris rim, iris, pupil"""
    out = (EYE_OUT[0], EYE_OUT[1], EYE_OUT[2] * side)
    right = unit(cross((0, 1, 0), out))
    if right[0] < 0: right = mul(right, -1)       # toward the nose
    up = unit(cross(out, right))
    if up[1] < 0: up = mul(up, -1)
    r = .0118
    middle = sub((EYE[0], EYE[1], EYE[2] * side), mul(out, .0040))
    look = (unit((1, 0, side * .55)))             # where it looks
    look = unit(mix(out, look, .5))
    points, faces, uvs, kinds = [], [], [], []
    rows, n = 17, 36
    lu, lv = frame(look)
    for j in range(rows + 1):
        b = j / rows * 1.45
        for i in range(n):
            a = tau * i / n
            points.append(add(middle, mul(add(mul(look, cos(b)), mul(add(mul(lu, cos(a)), mul(lv, sin(a))), sin(b))), r)))
    for j in range(rows):
        for i in range(n):
            k = (i + 1) % n
            f = (j * n + i, j * n + k, (j + 1) * n + k, (j + 1) * n + i)
            c = mul(add(add(points[f[0]], points[f[1]]), add(points[f[2]], points[f[3]])), .25)
            d = sub(c, middle)
            if dot(d, out) < 0: continue
            q = cross(sub(points[f[2]], points[f[0]]), sub(points[f[3]], points[f[1]]))
            f = f if dot(q, d) > 0 else f[::-1]
            x, y = dot(d, right), dot(d, up)
            ax, ay = x / .0110, (y + .0014 * x / .0106) / (.0064 if y > 0 else .0054)
            b, a = (j + .5) / rows * 1.45, tau * (i + .5) / n
            wx, wy = dot(d, right) - dot(mul(look, r), right), dot(d, up) - dot(mul(look, r), up)
            if ax * ax + ay * ay > 1: kind = 0
            elif (wx / .0017) ** 2 + (wy / .0031) ** 2 < 1: kind = 4
            elif b < .43 + .03 * sin(a * 23): kind = 3
            elif b < .60: kind = 2
            else: kind = 1
            m.add([points[z] for z in f], [(0, 1, 2, 3)], [[(0, 0)] * 4], slots[kind])
    path = []
    for i in range(40):
        x, y = almond(tau * i / 40)
        q = sqrt(max(1e-9, (r + .0003) ** 2 - x * x - y * y))
        path.append(add(middle, add(add(mul(right, x), mul(up, y)), mul(out, q))))
    m.plain(tube(path, .00115, 5, closed=True), slots[0])


def merge(m):
    """Join points in the same place, so that smooth faces shade as one surface."""
    seen, index = {}, []
    points = []
    for p in m.points:
        k = tuple(round(v * 2e6) for v in p)
        if k not in seen: seen[k] = len(points); points.append(p)
        index.append(seen[k])
    kept = []
    for f, slot, smooth in zip(m.faces, m.slots, m.smooth):
        f = [index[i] for i in f]
        f = tuple(i for i, before in zip(f, f[-1:] + f[:-1]) if i != before)
        kept += [(g, slot, smooth) for g in (halves(points, f) if len(f) == 4 else [f] if len(f) > 2 else [])]
    m.points, m.faces = points, [k[0] for k in kept]
    m.slots, m.smooth = [k[1] for k in kept], [k[2] for k in kept]
    m.uv = [[(0, 0)] * len(f) for f in m.faces]
    return m


def face_parts():
    """Slots: 0 lid, 1 eye white, 2 iris rim, 3 iris, 4 pupil, 5 nose, 6 mouth and whiskers"""
    m = SkinMesh()
    for side in (1, -1): eye(m, side, (0, 1, 2, 3, 4))
    shift = (.0142, -.0020, 0)
    base = joined([(egg((.1215, -.0105, 0), (.0085, .0068, .0098), -12), 0), (egg((.1195, -.0170, 0), (.0070, .0060, .0050)), .006)])
    holes = [cone((.1300, -.0118, s * .0046), (.1235, -.0112, s * .0078), .0019, .0014) for s in (1, -1)]
    groove = cone((.1305, -.013, 0), (.1285, -.023, 0), .0008, .0007)
    def nose(p):
        p = sub(p, shift)
        d = base(p)
        for h in holes + [groove]: d = -blend(-d, h(p), .0014)
        return d
    points, faces = polygonize(nose, (.122, -.028, -.0135), (.149, -.003, .0135), .0016)
    m.add(points, faces, [[(0, 0)] * len(f) for f in faces], 5)
    field = head_field()
    for side in (1, -1):
        lip = []
        for i in range(14):
            t = i / 13
            p = (lerp(.1345, .052, t), lerp(-.0255, -.0245, t) - .0025 * sin(t * pi) + .004 * t * t, side * lerp(.0008, .030, t))
            for _ in range(4):
                g = gradient(field, p); p = sub(p, mul(g, field(p) - .0004))
            lip.append(p)
        m.plain(tube(lip, [.0010 * (1 - .6 * i / 13) for i in range(14)], 6), 6)
        rng = random.Random(4)
        for i in range(9):
            row = i % 3
            p = (.112 - .007 * (i // 3), -.0170 - .0035 * row, side * .02)
            for _ in range(5):
                g = gradient(field, p); p = sub(p, mul(g, field(p)))
            d = unit((-.35 + .22 * (2 - i // 3) , .10 - .22 * row, side * 1.0))
            l = rng.uniform(.045, .068)
            m.plain(tube([add(p, add(mul(d, l * t), (-.35 * l * t * t, -.22 * l * t * t, 0))) for t in (0, .25, .5, .75, 1)], [.00033, .0003, .00024, .00016, .00005], 4), 6)
    return merge(m)


# ---- Putting the fox together -----------------------------------------------
def furred(s, name, surfaces, count, seed, at, rot, each=(2, 2), scale=1):
    """surfaces: (points, faces, field, look, share of tiles, skin?)"""
    rng = random.Random(seed)
    m = SkinMesh()
    total = 0
    for points, faces, field, look, share, skin in surfaces:
        grow(m, points, faces, field, look, int(count * share), rng)
    # Dark tiles grow their own tufts, which let no light through.
    m.slots = [2 if u[0][1] > .6 else k for k, u in zip(m.slots, m.uv)]
    sizes = [0.0, 0.0, 0.0]
    for f, slot in zip(m.faces, m.slots):
        a, b, c = (m.points[i] for i in f)
        sizes[slot] += length(cross(sub(b, a), sub(c, a))) * .5 / UNIT_AREA
    tiles = [m.slots.count(k) for k in (0, 1, 2)]
    long_, short = tuft(rng, 11, .034, .00105, .0042, 2, .30, .13), tuft(rng, 12, .030, .0026, .0085, 1, .22, .10, .9)
    m.add(long_.points, long_.faces, long_.uv, 3)
    m.add(short.points, short.faces, short.uv, 4)
    if tiles[2]: m.add(short.points, short.faces, short.uv, 5)
    for points, faces, field, look, share, skin in surfaces:
        colors = []
        for p in points:
            n = gradient(field, p) if field else (0, 1, 0)
            info = look(p, n)
            colors.append((clamp(info[2]), clamp(info[3])) if info else (0, .93))
        lift = (lambda p: p)
        m.add(points, faces, [[(lerp(.03, .97, colors[i][0]), lerp(.97, .03, colors[i][1])) for i in f] for f in faces], 6)
    s.mesh(name, m, ["Fox Fur", "Fox Fur", "Fox Dark Fur", "Fox Fur", "Fox Fur", "Fox Dark Fur", "Fox Skin"], at, rot, scale)
    layers = [(i, i + 3, each[min(i, 1)], sizes[i]) for i in (0, 1, 2) if tiles[i]]
    fur_graph(s, name, layers, ORANGE, DARK, WHITE, BLACK)
    short_ = tiles[1] + tiles[2]
    hairs = tiles[0] * each[0] * 11 + short_ * each[1] * 12
    print(f"  {name}: {tiles} tiles, about {hairs:,} hairs, {tiles[0] * each[0] * 99 + short_ * each[1] * 36:,} triangles of fur")


def fox(s, temp):
    s.tool("image_add", name="Hair Shade", path=write_png(temp / "hair.png", 8, 32, lambda x, y: srgb([
        (lerp(.40, 1, (y / 31) ** .7) * (.80 + .20 * ((x * 5) % 8) / 7)) * k for k in (1, lerp(.90, 1, y / 31), lerp(.82, 1, y / 31))])))
    def skin(x, y):
        c = mix(mix(ORANGE, DARK, .25), WHITE, x / 15)
        return srgb(mul(mix(BLACK, c, y / 15), 1))
    s.tool("image_add", name="Fox Colors", path=write_png(temp / "skin.png", 16, 16, lambda x, y: skin(x, y)))
    s.material("Fox Fur", (1, 1, 1), .80, ior=1.28, subsurface=.20, subsurfaceColor=[1, .46, .14])
    s.material("Fox Dark Fur", (1, 1, 1), .78, ior=1.28)
    s.material("Fox Skin", (1, 1, 1), 1, ior=1.2, subsurface=.20, subsurfaceColor=[1, .46, .14])
    s.tool("build_steps", label="Fox colors", steps=[
        {"op": "material.texture", "materialID": "Fox Fur", "channel": "baseColor", "imageID": "Hair Shade", "settings": {"wrap": "clampToEdge"}},
        {"op": "material.texture", "materialID": "Fox Skin", "channel": "baseColor", "imageID": "Fox Colors", "settings": {"wrap": "clampToEdge"}}])
    s.material("Eye Lid", (.012, .009, .008), .45)
    s.material("Eye White", (.10, .045, .015), .12, clearcoat=1, clearcoatRoughness=.02)
    s.material("Iris Rim", (.30, .105, .010), .15, clearcoat=1, clearcoatRoughness=.02)
    s.material("Iris", (.88, .33, .015), .15, clearcoat=1, clearcoatRoughness=.02, emissive=[.06, .025, .002])
    s.material("Pupil", (.003, .003, .003), .10, clearcoat=1, clearcoatRoughness=.02)
    s.material("Nose", (.010, .009, .010), .34, clearcoat=.8, clearcoatRoughness=.18)
    s.material("Whiskers", (.012, .010, .010), .5)
    turn = (0, HEADING, 0)
    def place(p): return add(FOX, rotate(p, turn))
    f = body_field()
    points, faces = polygonize(f, (-.32, -.01, -.13), (.36, .60, .13), .0150)
    furred(s, "Fox Body", [(points, faces, f, body_look, 1, True)], 4300, 1, FOX, turn, (2.5, 2.7))
    f = tail_field()
    points, faces = polygonize(f, (-.46, -.24, -.06), (.06, .05, .09), .0145)
    furred(s, "Fox Tail", [(points, faces, f, tail_look, 1, True)], 1700, 2, place(TAIL), turn, (2.9, 2))
    f = head_field()
    points, faces = polygonize(f, (-.13, -.12, -.075), (.150, .065, .075), .0076)
    parts = [(points, faces, f, head_look, .74, True)]
    for side in (1, -1):
        (a, b), (c, d) = ear(side)
        parts += [(a, b, None, ear_look(side, True), .07, True), (c, d, None, ear_look(side, False), .06, True)]
    at, rot = place(NECK), (0, HEADING + HEAD_TURN, 0)
    furred(s, "Fox Head", parts, 3800, 3, at, rot, (2.45, 2.45), HEAD)
    s.mesh("Fox Eyes and Nose", face_parts(), ["Eye Lid", "Eye White", "Iris Rim", "Iris", "Pupil", "Nose", "Whiskers"], at, rot, HEAD)


# ---- Snow, trees and air ----------------------------------------------------
SUN = -.24                       # angle of the sun left of the middle, seen from the camera
CAMERA, AIM = (.62, .335, 5.75), (.040, .300, 0)


def on_ground(p): return add(FOX, rotate(p, (0, HEADING, 0)))


PAWS = [on_ground(leg[3]) for leg in FORE + HIND]
TRAIL = []
for step in range(30):           # footprints come in from the left, behind the fox
    d = .30 + step * .145
    a = d * .10
    middle = on_ground((-d, 0, 0))
    side = .042 if step % 2 else -.042
    TRAIL.append((middle[0] - a * a * .9 + side * .5 + .012 * sin(step * 2.3), middle[2] - .55 * a * d * .9 - side * .87 + .01 * cos(step * 3.1)))


def snow_height(x, z):
    r = hypot(x, z * .8)
    far = smoothstep(1.3, 9, r)
    y = .050 * (fbm(x * .55 + 3, z * .75, 2, 3, 5) - .15) * (.35 + far) + .30 * far * (fbm(x * .11, z * .13 + 7, 4, 3, 8) - .25)
    y += .018 * noise(x * 2.1, z * 3.4, 9, 4) * smoothstep(.2, 1.4, r)
    for px, _, pz in PAWS:
        d = hypot(x - px, z - pz)
        if d < .16: y += .016 * exp(-((d - .052) / .022) ** 2) - .012 * smoothstep(.045, .015, d)
    if x < 0 and z < .4:
        for px, pz in TRAIL:
            d = hypot(x - px, z - pz)
            if d < .16: y += .013 * exp(-((d - .062) / .022) ** 2) - .060 * smoothstep(.052, .018, d)
    return y


def spaced(low, fine_low, fine_high, high, fine, outer):
    """Close lines in the middle and wider ones outside."""
    n = round((fine_high - fine_low) / fine)
    middle = [lerp(fine_low, fine_high, i / n) for i in range(n + 1)]
    before = [fine_low - (fine_low - low) * (i / outer) ** 2.6 for i in range(outer, 0, -1)]
    after = [fine_high + (high - fine_high) * (i / outer) ** 2.6 for i in range(1, outer + 1)]
    return before + middle + after


def snow(s, temp):
    rng = random.Random(9)
    size = 256
    grain = [[0.0] * size for _ in range(size)]
    for _ in range(5200):
        x0, y0, r, a = rng.random() * size, rng.random() * size, rng.uniform(.8, 2.6), rng.uniform(-.8, 1)
        for y in range(int(y0 - r), int(y0 + r) + 2):
            for x in range(int(x0 - r), int(x0 + r) + 2):
                d = hypot(x - x0, y - y0) / r
                if d < 1: grain[y % size][x % size] += a * (1 - d * d)
    def normal(x, y):
        gx = grain[y][(x + 1) % size] - grain[y][x - 1]
        gy = grain[(y + 1) % size][x] - grain[y - 1][x]
        n = unit((-gx * .32, gy * .32, 1))
        return tuple(v * .5 + .5 for v in n)
    s.tool("image_add", name="Snow Grain", path=write_png(temp / "grain.png", size, size, normal))
    s.material("Snow", (.84, .88, .95), .55, subsurface=.12, subsurfaceColor=[.45, .62, 1])
    s.tool("build_steps", label="Snow grain", steps=[{"op": "material.texture", "materialID": "Snow", "channel": "normal", "imageID": "Snow Grain"}])
    xs = spaced(-14.5, -1.45, .95, 14.5, .048, 9)
    zs = spaced(-14, -1.30, .55, 15.5, .048, 9)
    m = SkinMesh()
    points = [(x, snow_height(x, z), z) for z in zs for x in xs]
    n = len(xs)
    faces = [(j * n + i, (j + 1) * n + i, (j + 1) * n + i + 1, j * n + i + 1) for j in range(len(zs) - 1) for i in range(n - 1)]
    m.add(points, faces, [[(points[i][0] / .32, points[i][2] / .32) for i in f] for f in faces], 0)
    s.mesh("Snow", m, "Snow")
    s.modifier("Snow", "subdivide", levels=2, viewportLevels=2)


def birch(seed, height=9.0):
    """Slots: 0 bark. UV runs around and up the trunk."""
    rng = random.Random(seed)
    m = SkinMesh()
    def limb(path, radii, sides):
        t = tube(path, radii, sides, caps=False)
        rows = len(path)
        uvs = [[(k / sides * 2, j / 3), ((k + 1) / sides * 2, j / 3), ((k + 1) / sides * 2, (j + 1) / 3), (k / sides * 2, (j + 1) / 3)] for j in range(rows - 1) for k in range(sides)]
        m.add(t.points, t.faces, uvs, 0)
    p, d, path = (0, -.4, 0), (rng.uniform(-.05, .05), 1, rng.uniform(-.05, .05)), []
    for i in range(12):
        path.append(p)
        d = unit(add(d, (rng.uniform(-.035, .035), .04, rng.uniform(-.035, .035))))
        p = add(p, mul(d, height / 11))
    limb(path, [.115 * (1 - .75 * i / 11) * (1.25 if i == 0 else 1) for i in range(12)], 14)
    for i in range(11):
        k = rng.randrange(3, 11)
        a = rng.uniform(0, tau)
        q, d, twig = path[k], unit((cos(a), .9, sin(a))), []
        for j in range(5):
            twig.append(q)
            q = add(q, mul(d, rng.uniform(.28, .42)))
            d = unit(add(d, (rng.uniform(-.15, .15), -.10, rng.uniform(-.15, .15))))
        limb(twig, [.026, .019, .013, .008, .003], 6)
    return m


def trees(s, temp):
    rng = random.Random(4)
    marks = [(rng.random() * 64, rng.random() * 256, rng.uniform(3, 16), rng.uniform(.7, 2.4)) for _ in range(75)]
    def bark(x, y):
        v = 0
        for mx, my, w, h in marks:
            dx = min(abs(x - mx), 64 - abs(x - mx)); dy = min(abs(y - my), 256 - abs(y - my))
            v = max(v, smoothstep(1.15, .7, hypot(dx / w, dy / h)))
        base = mix((.66, .62, .60), (.80, .76, .72), noise(x * .09, y * .03, 0, 3) * .5 + .5)
        return srgb(mix(base, (.07, .06, .06), v * .85))
    s.tool("image_add", name="Birch Bark", path=write_png(temp / "bark.png", 64, 256, bark))
    s.material("Birch Bark", (1, 1, 1), .8)
    s.tool("build_steps", label="Birch bark", steps=[{"op": "material.texture", "materialID": "Birch Bark", "channel": "baseColor", "imageID": "Birch Bark"}])
    places = [(-2.80, -9.2, .80), (3.4, -7.6, .85), (.95, -9.9, .75), (.06, -12.2, .70), (4.3, -9.8, .85), (-4.4, -7.6, .9), (5.8, -6.4, .85), (-7.0, -2.8, .9), (7.6, -1.2, .95), (-6.4, 4.8, .95),
              (6.4, 6.2, .9), (-3.6, 9.6, .95), (3.2, 10.5, .95), (-8.6, -5.8, .95), (8.9, -4.6, .9), (-9.6, 1.6, .95), (9.8, 3.0, .9), (.6, 12.4, .95)]
    first = {}
    for i, (x, z, k) in enumerate(places):
        kind = i % 3
        at, rot = (x, snow_height(x, z) - .05, z), (0, rng.uniform(0, 360), 0)
        name = f"Birch {i + 1}"
        if kind not in first: first[kind] = s.mesh(name, birch(20 + kind), "Birch Bark", at, rot, k)
        else: s.instance(first[kind], name, at, rot, k)


def grasses(s):
    """Dry stalks with frost, close to the camera and beside the fox."""
    s.material("Dry Grass", (.42, .27, .13), .7, subsurface=.35, subsurfaceColor=[1, .60, .28])
    s.material("Frost", (.88, .92, 1.0), .45, subsurface=.3, subsurfaceColor=[1, .85, .7])
    def clump(seed, count, height):
        rng = random.Random(seed)
        m = Mesh()
        for _ in range(count):
            a, lean = rng.uniform(0, tau), rng.uniform(.05, .38)
            root = (rng.gauss(0, .018), -.03, rng.gauss(0, .018))
            h = height * rng.uniform(.55, 1.1)
            path = [add(root, (cos(a) * lean * h * t * t, h * t * (1 - .25 * lean * t), sin(a) * lean * h * t * t)) for t in [i / 7 for i in range(8)]]
            m.join(tube(path, [.0014 * (1 - .75 * i / 7) for i in range(8)], 3))
            for i in range(4):                     # seeds in a loose ear, white with frost
                t = .72 + .28 * i / 4
                k = int(t * 7)
                p = mix(path[k], path[min(7, k + 1)], t * 7 - k)
                for side in (-1, 1):
                    d = unit((cos(a) * .5 + rng.uniform(-.5, .5), .9, sin(a) * .5 + rng.uniform(-.5, .5)))
                    m.join(tube([p, add(p, mul(d, .010)), add(p, mul(d, .021))], [.0006, .0022, .0003], 3), slot=1 if rng.random() < .6 else 0)
            for i in range(2, 7):
                if rng.random() < .7: m.join(sphere(rng.uniform(.0016, .0030), 5, 3), add(path[i], (0, .001, 0)), slot=1)
        return m
    spots = [(-.60, 1.9, 1.0, 0), (-.42, 2.35, .8, 1), (1.02, 2.1, .95, 1), (.98, .25, .9, 0), (1.10, -.35, 1.1, 1), (-1.15, -.75, 1.0, 1), (-1.0, .55, .8, 0), (.66, -1.7, 1.1, 0), (-.35, -2.6, 1.1, 1), (1.5, -1.2, 1.2, 0), (-1.9, -1.8, 1.2, 0)]
    first = {}
    for i, (x, z, k, kind) in enumerate(spots):
        at, rot, name = (x, snow_height(x, z), z), (0, i * 77, 0), f"Frosted Grass {i + 1}"
        if kind not in first: first[kind] = s.mesh(name, clump(kind + 3, (9, 7)[kind], (.34, .26)[kind]), ["Dry Grass", "Frost"], at, rot, k)
        else: s.instance(first[kind], name, at, rot, k)


def flakes(s):
    """Snow in the air. A few upright panes carry the places, and each place grows one flake."""
    s.material("Snowflake", (1, 1, 1), .5, emissive=[.16, .15, .16], subsurface=.4, subsurfaceColor=[1, .85, .7])
    m = SkinMesh()
    total = 0
    for i, z in enumerate((4.3, 3.4, 2.4, 1.5, .8, .3, -.5, -1.4, -2.6, -4.2, -6.5, -9.5)):
        w = (6.4 - z) * .30 + .5
        x = lerp(CAMERA[0], AIM[0], (CAMERA[2] - z) / CAMERA[2])
        a, b, tilt = -.1, 1.0 + (6.4 - z) * .14, .35
        m.add([(x - w, a, z - tilt), (x + w, a, z + tilt), (x + w, b, z + tilt), (x - w, b, z - tilt)], [(0, 1, 2, 3)], [[(0, 0)] * 4], 0, False)
    ball = sphere(1.0, 7, 5)
    rng = random.Random(2)
    ball.points = [mul(p, rng.uniform(.75, 1.2)) for p in ball.points]
    m.plain(ball, 1, move=lambda p: mul(p, .0021))
    s.mesh("Falling Snow", m, ["Snowflake", "Snowflake"])
    steps = [{"do": "add", "kind": "separateGeometry", "name": "Panes", "settings": {"domain": "face"}},
             {"do": "add", "kind": "distributePointsOnFaces", "name": "Places", "settings": {"count": 620, "seed": 8, "minScale": .45, "maxScale": 1.5}},
             {"do": "add", "kind": "instanceOnPoints", "name": "Flakes", "settings": {"alignNormal": True}},
             {"do": "connect", "from": "Group Input", "fromSocket": "Geometry", "to": "Panes", "toSocket": "Geometry"},
             {"do": "connect", "from": "Panes", "fromSocket": "Selected", "to": "Places", "toSocket": "Geometry"},
             {"do": "connect", "from": "Places", "fromSocket": "Points", "to": "Flakes", "toSocket": "Points"},
             {"do": "connect", "from": "Panes", "fromSocket": "Rest", "to": "Flakes", "toSocket": "Instance"},
             {"do": "connect", "from": "Flakes", "fromSocket": "Geometry", "to": "Group Output", "toSocket": "Geometry"}]
    s.tool("geo_nodes_edit_graph", object="Falling Snow", steps=steps)
    s.tool("geo_nodes_edit_fields", object="Falling Snow", node="Panes", programJSON=pick_slot(0))


def breath(s):
    """A little warm air in front of the muzzle, lit from behind."""
    a = (HEADING + HEAD_TURN, )[0]
    ahead = rotate((1, 0, 0), (0, a, 0))
    nose = add(on_ground(NECK), mul(ahead, .15 * HEAD))
    middle = add(nose, add(mul(ahead, .04), (.125, .004, -.02)))
    s.tool("scene_volume", action="add", kind="fog", name="Breath", position=list(middle), size=[.24, .13, .17], density=3.2, color=[1, .97, .94],
           anisotropy=.55, falloff="uniform", edge=.9, noise=.85, noiseSize=.045, seed=4)


def forest(s, temp):
    path, top = paint_forest(temp / "forest.png", -.27)
    s.tool("image_add", name="Distant Forest", path=path)
    s.material("Distant Forest", (0, 0, 0), 1, emissive=[top * .72] * 3, doubleSided=True)
    s.tool("build_steps", label="Distant forest", steps=[{"op": "material.texture", "materialID": "Distant Forest", "channel": "emissive", "imageID": "Distant Forest", "settings": {"wrap": "clampToEdge"}}])
    s.mesh("Distant Forest", forest_wall(14, (.3, 1.0), .30), "Distant Forest")


def build(s):
    s.tool("scene_new", template="empty", name="Fox in the Snow")
    temp = Path(tempfile.mkdtemp(prefix="macpoly-fox-"))
    fox(s, temp)
    snow(s, temp)
    trees(s, temp)
    grasses(s)
    flakes(s)
    breath(s)
    forest(s, temp)
    s.tool("environment_set", preset="snowyMountainPeak", backgroundColor=list(SKY), exposureStops=0, ambientIntensity=.50, hdriVisibleInBackground=False)
    away = 30 * sin(SUN), 30 * tan(15 * pi / 180), -30 * cos(SUN)
    s.tool("object_add_light", name="Low Sun", kind="directional", position=[away[0], away[1] + .3, away[2]], target=[0, .3, 0], color=[1, .60, .32], intensity=11, castsShadows=True)
    s.tool("add_area_light", name="Sky Glow", position=[2.6, 2.2, 3.6], target=[.1, .3, 0], width=3.2, height=2.4, color=[.86, .90, 1], intensity=2.2, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", bloomEnabled=True, bloomThreshold=1.1, bloomIntensity=.22, vignetteIntensity=.16, ssaoEnabled=True, ssaoRadius=.06, ssaoIntensity=.6)
    s.tool("configure_atmosphere", fogDensity=.010, fogColor=[.42, .40, .46], fogHeightFalloff=.12, fogBaseHeight=0, fogStartDistance=9, fogMaxOpacity=.6)
    s.tool("object_add_camera", name="Long Lens", position=list(CAMERA), target=list(AIM), focalLengthMM=135, setActive=True)
    focus = length(sub(CAMERA, on_ground(add(NECK, (.05, 0, 0)))))
    s.tool("camera_edit", action="set", camera="Long Lens", blur=True, fStop=2.2, focusDistance=focus)
    s.camera, s.fstop, s.focus = "Long Lens", 2.2, focus
    s.usdz_animation = False
    s.spp = 256
