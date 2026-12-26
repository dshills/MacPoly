"""Alice as a fighter with a big mallet: a detailed, smooth game character made mostly of four-sided faces.

She is our own design: a big soft bow, a barrel mallet speckled like a bird's egg, and a layered
skirt with the suits of a deck of cards. All clothes are fitted to the measured body of a rig from character_add, and
every piece follows one bone or carries its own weights."""
from math import asin, copysign
from scenes.parts_wonder import *

CREAM, SHADE, LACE, RED, WINE, BROWN, DARK = (rgb(c) for c in ("#f5e8d6", "#b98f7a", "#fffaf0", "#850d20", "#3d0612", "#5a3424", "#2c1a16"))
LINING = rgb("#d9c2ab")  # the inside of her sleeves
BLOND, HONEY, PALE, FAIR = rgb("#ecc163"), rgb("#8a5a24"), rgb("#fff0c8"), rgb("#ffe2d2")
LEG = .190  # the legs are this much longer than those the clothes were measured on
SHORT, ARM = .040, -.032  # the torso is this much shorter, so the shoulders come down
TALL = 1.70 + .055 - SHORT
LONG = .061  # and with longer legs the body gets arms that are this much longer
HEAD = .90  # the size of the finished head, around the neck
BODY = dict(build="hero", detail="high", height=TALL, head=.100, legs=(.5627 * 1.70 + .055) / TALL, width=.655 * 1.70 / TALL,
            colors=dict(skin="#ffe1d1", top="#f7ead6", bottom="#ffe1d1", shoes="#5a3424", hair="#e0ad4c", belt="#5a3424"))


# Anime surfaces: a film thickness of 101 to 108 without a film marks the kind of surface for the drawing code.
SURFACES = {"Anime Skin": 101, "Anime Cloth": 102, "Anime Hair": 103, "Anime Eye": 106, "Anime Glint": 106, "Anime Metal": 105, "Anime Leather": 104, "Anime Face": 107, "Anime Stone": 108, "Anime Glow": 106}
FACE_ = PORCELAIN  # the slot for the skin of the face


def anime_materials(s):
    for name, mark in SURFACES.items(): s.material(name, (1, 1, 1), .8, 0, iridescenceThicknessNM=mark)
    for part in ("skin", "top", "bottom", "shoes", "hair", "belt"): s.material(f"Anime Body {part}", BODY["colors"][part] if not isinstance(BODY["colors"][part], str) else rgb(BODY["colors"][part]), .8, 0, iridescenceThicknessNM=dict(skin=101, bottom=101, shoes=104, belt=104, hair=103).get(part, 102))


def paint(s, name, m, at, rot):
    used = sorted(set(m.slots))
    names = list(SURFACES)
    m.slots = [used.index(k) for k in m.slots]
    put(s, name, m, [names[k] for k in used], at, rot)
    if not hasattr(s, "shapes"): s.shapes = {}
    s.shapes[name] = [add(rotate(p, rot) if any(rot) else p, at) for p in m.points], at, rot
    return name


def piece(s, name, m, at=(0, 0, 0), rot=(0, 0, 0), sure=False, bend=.3):
    """Keep the four-sided faces as they are."""
    if not sure: orient(m)
    faces, slots, smooth = [], [], []
    for f, a, b in zip(m.faces, m.slots, m.smooth):  # only a badly bent face becomes two triangles
        parts = [f]
        if len(f) == 4 and min(dot(m.normal((f[0], f[1], f[2])), m.normal((f[0], f[2], f[3]))), dot(m.normal((f[1], f[2], f[3])), m.normal((f[1], f[3], f[0])))) < bend: parts = [(f[0], f[1], f[2]), (f[0], f[2], f[3])]
        for q in parts: faces.append(tuple(q)); slots.append(a); smooth.append(b)
    m.faces, m.slots, m.smooth, m.cut = faces, slots, smooth, True
    return paint(s, name, m, at, rot)


def table(rows, t):
    """Smooth values between rows of (t, a, b, ...)."""
    i = max(1, next((k for k, r in enumerate(rows) if r[0] >= t), len(rows) - 1))
    p0, p1, p2, p3 = rows[max(0, i - 2)], rows[i - 1], rows[i], rows[min(len(rows) - 1, i + 1)]
    q = clamp((t - p1[0]) / (p2[0] - p1[0]))
    out = []
    for a, b, c, d in zip(p0[1:], p1[1:], p2[1:], p3[1:]):
        out.append(b + .5 * q * (c - a + q * (2 * a - 5 * b + 4 * c - d + q * (3 * (b - c) + d - a))) if p0 is not p1 and p3 is not p2 else lerp(b, c, q))
    return out


# ---- Face -------------------------------------------------------------------------------------------
CHIN, CROWN = 1.396, 1.634
FACE = ((0, .0021, .0820, .077), (.012, .0096, .0855, .063), (.036, .0190, .0885, .049), (.07, .0292, .0900, .031), (.14, .0452, .0910, .005), (.205, .0576, .0920, -.026), (.275, .0665, .0930, -.050), (.35, .0718, .0930, -.070),
        (.48, .0800, .0965, -.094), (.61, .0862, .0985, -.105), (.74, .0862, .0932, -.104), (.85, .0730, .0760, -.090), (.93, .0520, .0500, -.062), (.98, .0260, .0190, -.034), (1, .0060, -.004, -.012))
EYE_X, EYE_Y, EYE_W, EYE_H = .0342, 1.4774, .0226, .0274


POINTED = ((0, 1.6), (.07, 1.55), (.14, 1.19), (.23, .94), (.35, .80), (1, .80))  # how pointed the face is in front, from the chin up
BESIDE = ((0, 0), (.03, -.006), (.10, -.0085), (.20, -.005), (.30, 0), (1, 0))     # how far its sides lie back there


def face_raw(a, y):
    """The skin at an angle from the front (0) and a height.

    The front view depends only on x and y, the view from the side only on z. From three quarters, the far cheek dips
    at the eye, comes out at the cheekbone and runs in to a small chin."""
    t = (y - CHIN) / (CROWN - CHIN)
    w, front, back = table(FACE, t)
    c = (front + back) / 2 + table(BESIDE, t)[0]
    sx, cz = sin(a), cos(a)
    x = w * (abs(sx) ** .92) * (1 if sx > 0 else -1)
    z = c + (front - c) * abs(cz) ** table(POINTED, t)[0] if cz > 0 else c - (c - back) * abs(cz) ** .95
    if cz > 0:
        g = lambda x0, y0, wx, wy: exp(-((x - x0) / wx) ** 2 - ((y - y0) / wy) ** 2)
        both = lambda x0, y0, wx, wy: g(x0, y0, wx, wy) + g(-x0, y0, wx, wy)
        z += .0067 * g(0, 1.4490, .0068, .0066) + .0035 * g(0, 1.4590, .0062, .0125) + .0022 * g(0, 1.4760, .0085, .0180)     # nose
        z += .0047 * both(.047, 1.4560, .019, .013) - .0006 * both(.046, 1.4300, .015, .012) - .0040 * both(.036, 1.4800, .022, .016) + .0016 * both(.040, 1.5080, .024, .008)  # cheekbones, sockets, brow
        z += .0017 * g(0, 1.4312, .0110, .0030) + .0021 * g(0, 1.4246, .0088, .0034) - .0022 * g(0, 1.4175, .011, .0034) + .0026 * g(0, 1.4050, .010, .0060)  # lips and chin
        z -= .0012 * both(.0135, 1.4280, .0040, .0040)
        z -= .0046 * both(.024, 1.4770, .015, .015)  # the eyes lie deep beside the nose, so the far one looks as wide as it should
        z += (.0016 * both(.056, 1.4570, .014, .011) - .0048 * both(.060, 1.4830, .017, .0125)) * min(1, 3 * cz)  # cheekbone, and the dip beside the eye
    return x, y, z


def face_at(x, y, lift=0.0):
    """The skin in front of (x, y), seen from the front."""
    # Invert face_raw's signed power directly. Every painted feature samples
    # this surface, so iterative searches here used to dominate head creation.
    width = table(FACE, (y - CHIN) / (CROWN - CHIN))[0]
    lo = copysign(asin(min(sin(1.5), (abs(x) / width) ** (1 / .92))), x)
    p = face_raw(lo, y)
    if lift:
        e = .003
        n = unit(cross(sub(face_raw(lo + .03, y), face_raw(lo - .03, y)), sub(face_raw(lo, y + e), face_raw(lo, y - e))))
        if n[2] < 0: n = mul(n, -1)
        p = add(p, mul(n, lift))
    return p


def patch(m, middle, outline, color, at, lift, rings=3, slot=EYE):
    """A flat shape on a surface, as a grid of rings. color may be a function of (u, v) from the middle."""
    c = color if callable(color) else lambda u, v: color
    rows = []
    for k in range(1, rings + 1):
        row = []
        for u, v in outline:
            u, v = u * k / rings, v * k / rings
            m.now = c(u, v)
            row.append(m.point(at(middle[0] + u, middle[1] + v, lift)))
        rows.append(row)
    m.now = c(0, 0)
    mid, n = m.point(at(*middle, lift)), len(outline)
    start = len(m.faces)
    for i in range(n):
        j = (i + 1) % n
        m.face((mid, rows[0][i], rows[0][j]), slot, True)
        for p, q in zip(rows, rows[1:]): m.face((p[i], q[i], q[j], p[j]), slot, True)
    if at in (face_at,) or slot in (EYE, GLINT): wrong = sum(m.normal(f)[2] for f in m.faces[start:]) < 0
    else: wrong = sum(outline[i][0] * outline[(i + 1) % n][1] - outline[(i + 1) % n][0] * outline[i][1] for i in range(n)) < 0
    if wrong:
        for i in range(start, len(m.faces)): m.faces[i] = m.faces[i][::-1]


def band(m, low, high, color, at, lift, slot=EYE):
    """A strip between two lines of points on a surface. lift may be a function of 0 to 1 along it."""
    n, f = len(low), lift if callable(lift) else lambda t: lift
    c = color if callable(color) else lambda t, q: color
    rows = []
    for q, line in ((0, low), (.5, [mix(a, b, .5) for a, b in zip(low, high)]), (1, high)):
        row = []
        for i, p in enumerate(line):
            m.now = c(i / (n - 1), q)
            row.append(m.point(at(*p, f(i / (n - 1)) * (1 if q == .5 else .45))))
        rows.append(row)
    start = len(m.faces)
    for a, b in zip(rows, rows[1:]):
        for i in range(n - 1): m.face((a[i], a[i + 1], b[i + 1], b[i]), slot, True)
    if sum(m.normal(f)[2] for f in m.faces[start:]) < 0:
        for i in range(start, len(m.faces)): m.faces[i] = m.faces[i][::-1]


FRINGE = ((-.082, 1.470, .064, .046), (-.060, 1.492, .088, .044), (-.036, 1.500, .104, .042), (-.012, 1.488, .111, .036), (.008, 1.508, .112, .030), (.034, 1.510, .106, .036), (.056, 1.496, .090, .042), (.080, 1.468, .062, .044))
WARM = rgb("#e79a86")  # the painted shadow on skin
CHEEK = ((1.395, .004), (1.404, .013), (1.414, .027), (1.424, .037), (1.434, .043), (1.445, .053), (1.456, .064), (1.466, .070), (1.480, .074))
NOSE = ((1.439, .0002), (1.4415, .0030), (1.4445, .0056), (1.449, .0052), (1.456, .0036), (1.468, .0034), (1.480, .0056), (1.492, .0088), (1.500, .0040), (1.505, .0002))


# Painted in linear RGB. The same wash continues from the cheeks down the neck.
PEACH, SIENNA = rgb("#ffcaaf"), rgb("#ce775d")


def head(expression="calm", *, alice=False, determined=False):
    """A smooth face whose finer shadows are painted, as in a drawing: under the fringe, beside the nose, under the lip."""
    base, shadow = (PEACH, SIENNA) if alice else (rgb("#ffdbc7"), WARM)
    blush, amount = (rgb("#ff896d"), .23) if alice else (rgb("#fd8884"), .34)
    m = Paint(base)
    n, count = 168, 120
    ys = [CHIN + (CROWN - CHIN) * (.5 - .5 * cos(pi * (.02 + .98 * i / count))) for i in range(count + 1)]
    ys = [CHIN] + [y for y in ys if CHIN + .0004 < y < CROWN - .0002] + [CROWN]
    turn = [tau * i / n - pi for i in range(n)]
    turn = [a - .52 * sin(a) for a in turn]  # columns lie closer together in front
    rows = [[face_raw(a, y) for a in turn] for y in ys]
    ids = m.grid(rows, True, FACE_, True)
    for row, t in ((ids[0], -1), (ids[-1], 1)):
        c = m.point(mul(tuple(map(sum, zip(*(m.points[i] for i in row)))), 1 / n))
        for k in range(n): m.face((c, row[k], row[(k + 1) % n])[::t], FACE_, True)
    def tint(p, c):
        x, y, z = p
        if z < .0: return c
        g = lambda x0, y0, wx, wy: exp(-((x - x0) / wx) ** 2 - ((y - y0) / wy) ** 2)
        both = lambda x0, y0, wx, wy: g(x0, y0, wx, wy) + g(-x0, y0, wx, wy)
        c = mix(c, blush, clamp(amount * both(.0460, 1.4540, .0210, .0110) + .26 * g(0, 1.4492, .0070, .0050) + .10 * g(0, 1.404, .012, .006)))
        # The actual locks cast shadows. Keep only a soft wash at the hairline.
        shade = smoothstep(1.492, 1.518, y + .011 * smoothstep(.030, .070, abs(x)))
        side = smoothstep(.059, .075, abs(x) + .10 * abs(y - 1.462)) * smoothstep(1.40, 1.425, y)  # strands beside the cheeks
        under = .36 * g(.0008, 1.4180, .0068, .0014)                        # below the lower lip
        lid = .32 * both(EYE_X + .003, 1.4925, .0230, .0042)                     # the fold over the eye
        socket = .26 * both(.0135, 1.4860, .0055, .0110)                  # beside the bridge of the nose
        jaw = .24 * smoothstep(1.4040, 1.3985, y)
        # The side away from the light: under the cheekbone, in to the corner of the mouth, and down to the chin.
        edge = table(CHEEK, y)[0]
        cheek = .31 * smoothstep(edge - .0140, edge + .0100, x) * smoothstep(1.4790, 1.4700, y)
        # The nose turns away from the light in one long shape, from the brow to the wing.
        wide = table(NOSE, y)[0]
        nose = .46 * smoothstep(.0001, .0036, x) * smoothstep(wide + .0020, wide - .0007, x) * (wide > .0008)
        return mix(c, shadow, clamp(max(cheek, nose, .62 * shade, .52 * side, under * .75, lid, socket, jaw)))
    m.paint(tint)
    orient(m)
    m.sure(0)
    # Keep construction ranges so a tailored head can animate its painted
    # features separately even where their surfaces overlap.
    m.features = {side: eye(m, side, "focused" if determined else expression) for side in (-1, 1)}
    first = len(m.points)
    mouth(m, expression, red=alice, full=determined)
    m.lips = range(first, len(m.points))
    # Fine strokes of blush bend across the cheekbone below each eye.
    for side in (-1, 1):
        for j in range(5):
            x = side * (.039 + j * .0035)
            y = 1.455 - .00045 * (j - 2) ** 2 + .00055 * j
            d = .0016 + (.0007 if j in (1, 3) else 0)
            stroke(m, [(x + q * .0012, y + d * q) for q in (-1, -.5, 0, .5, 1)],
                   lambda q: .00041 * sin(pi * q), rgb("#fba18c"), face_at, .00065, FACE_)
    # The nose is one small shadow on the side away from the light, and one touch of light on its tip.
    patch(m, (.0022, 1.4440), [(-.0030, .0006), (-.0008, -.0010), (.0018, -.0008), (.0032, .0012), (.0026, .0036), (.0014, .0016)], rgb("#dc8a78"), face_at, .0003, 3, FACE_)
    patch(m, (-.0008, 1.4512), [(.00072 * cos(a), .00116 * sin(a)) for a in (tau * i / 16 for i in range(16))], rgb("#ffe6d3"), face_at, .0004, 2)
    for s in (-1, 1): m.join(ear(s))
    neck, start = [], len(m.faces)
    for y, q, z in ((1.300, .052, -.012), (1.325, .042, -.014), (1.345, .0345, -.015), (1.360, .0325, -.015), (1.372, .0320, -.0145), (1.385, .0325, -.014), (1.400, .036, -.013), (1.420, .0385, -.012), (1.445, .040, -.012)):
        # A soft chin shadow fades out toward the collar. Keep the same
        # painted material on both sides of the jaw to avoid a second shadow.
        if alice:
            m.now = mix(base, shadow, .12 + .49 * smoothstep(1.370, 1.417, y))
        else:
            m.now = mix(FAIR, WARM, .68 * smoothstep(1.352, 1.373, y))
        neck.append([m.point((q * sin(a), y - .010 * cos(a) * (y < 1.33), z + q * .96 * cos(a))) for a in (tau * k / 48 for k in range(48))])
    for a, b in zip(neck, neck[1:]):
        for k in range(48): m.face((a[k], a[(k + 1) % 48], b[(k + 1) % 48], b[k]), FACE_ if alice else SKIN_, True)
    f = m.faces[start]
    if dot(m.normal(f), (0, 0, 1)) < 0: m.faces[start:] = [f[::-1] for f in m.faces[start:]]
    m.keep = set(range(len(m.faces)))
    m.sure(0)
    return m


def stroke(m, line, thick, color, at, lift, slot=EYE):
    """A drawn line that swells and tapers. thick is a function of 0 to 1 along it."""
    n = len(line)
    low, high = [], []
    for i, p in enumerate(line):
        a, b = line[max(0, i - 1)], line[min(n - 1, i + 1)]
        dx, dy = b[0] - a[0], b[1] - a[1]
        d = sqrt(dx * dx + dy * dy) or 1
        w = max(thick(i / (n - 1)), .00006) / 2
        low.append((p[0] + dy / d * w, p[1] - dx / d * w)); high.append((p[0] - dy / d * w, p[1] + dx / d * w))
    band(m, low, high, color, at, lift, slot)


def mouth(m, expression, *, red=False, full=False):
    """Keep the line light, with a hint of reflected light on the lower lip."""
    W, Y = (.0140 if expression == "focused" else .0165 if expression == "playful" else .0145), 1.4296
    if full: W *= 1.20
    us = [i / 18 - 1 for i in range(37)]
    corners = {"calm": .0037, "defiant": .0012, "focused": -.0016, "playful": .0054}[expression]
    # A single lifted corner in guard, lips pressed level for the strike.
    skew = -.0026 if expression == "defiant" else .0002 if expression == "focused" else .0008
    line = [(u * W, Y + corners * abs(u) ** 2 + skew * u - .00028 * exp(-(u / .22) ** 2)) for u in us]
    # The darker upper lip follows the expression and curves around
    # the cupid's bow, with a small reflection on the fuller lower lip.
    height, depth = (.0029, .0045) if red else (.0019, .0034)
    if full: height, depth = .0039, .0056
    upper = [(x, y + height * (1 - abs(u) ** 1.7) * (1 - .30 * exp(-(u / .17) ** 2))) for (x, y), u in zip(line, us)]
    lower = [(x * .80, y - depth * (1 - abs(u) ** 2.2) ** .8) for (x, y), u in zip(line, us)]
    palette = ("#93132a", "#d72339", "#ed3542", "#b81227", "#ffa49a") if red else (
        "#bc6361", "#ef9f90", "#f5b4a3", "#e4877e", "#ffe9e2")
    dark, top, bottom, inner, glint = map(rgb, palette)
    band(m, line, upper, lambda t, q: mix(dark, top, q), face_at, .0003, FACE_)
    band(m, lower, line if red else [(x * .80, y) for x, y in line], lambda t, q: mix(bottom, inner, q), face_at, .0003, FACE_)
    patch(m, (-.0016, Y - (.0025 if red else .0019)), [(.0030 * cos(a), .00062 * sin(a)) for a in (tau * i / 20 for i in range(20))], glint, face_at, .0010, 2)
    stroke(m, line, lambda t: .0011 * (sin(pi * t) ** .5) * (1 + .5 * exp(-((t - .5) / .12) ** 2)) + .0003, rgb("#74242e"), face_at, .0012)


def eye(m, s, expression):
    """A large, clear eye. u runs from the inner corner (-1) to the outer one (1)."""
    X, Y, W, H = EYE_X, EYE_Y, EYE_W, EYE_H
    here = lambda x, y, lift=0.0: face_at(s * x, y, lift)
    part = Paint()
    focus = expression == "focused"
    guard = expression == "defiant"
    slope = .192 if focus else .137 if guard else .090 if expression == "playful" else .087
    lid = .252 if focus else .324 if guard else .459
    lower_lid = .324 if focus else .347 if guard else .384
    # A single continuous almond with closed corners. The iris is clipped to
    # this aperture, so the line of sight stays consistent in three-quarter view.
    up = lambda u: H * (lid * max(0, 1 - u*u) ** .63 + slope * u + .018)
    low = lambda u: H * (-lower_lid * max(0, 1 - u*u) ** .71 + slope * u + .018)
    us = [i / 24 - 1 for i in range(49)]
    # The white, with the shadow of the lid across its upper part.
    rows = []
    for k in range(17):
        q, row = k / 16, []
        for u in us:
            if k and abs(u) == 1:
                row.append(rows[0][0 if u < 0 else -1])
                continue
            shade = smoothstep(.62 - .06 * u, .93 - .06 * u, q)
            part.now = mix(mix(rgb("#fffdfb"), rgb("#efe6ee"), .7 * smoothstep(.55, 1, abs(u))), rgb("#a9a0c6"), .85 * shade)
            row.append(part.point(here(X + u * W, Y + lerp(low(u), up(u), q), .0004)))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        # The eyelids meet at a point. Close each end with a fan rather
        # than introducing zero-area quads along the edge.
        part.face((a[0], a[1], b[1]), EYE, True)
        for i in range(1, 47):
            part.face((a[i], a[i + 1], b[i + 1], b[i]), EYE, True)
        part.face((a[47], a[48], b[47]), EYE, True)
    # The iris: deep blue above, bright below, darker at its rim, cut off by the lids.
    if focus or guard:
        # Keep both irises under the lowered lids as her chin tucks down.
        cx, cy, rx, ry = -.0009 + s * (.0031 if focus else -.0034), .0006, .0112, .0124
    else:
        cx, cy, rx, ry = -.0011 - s * .0036, .0012, .0124, .0137
    night, deep, blue, sky_, ice = (rgb(c) for c in ("#1c1933", "#252958", "#39529d", "#729fd9", "#d7f4ff"))
    def iris(x, y):
        d, h = sqrt(x * x + y * y), y
        c = mix(sky_, blue, smoothstep(-.75, -.10, h)); c = mix(c, deep, smoothstep(-.05, .55, h))
        c = mix(c, ice, .78 * smoothstep(.42, .57, d) * smoothstep(.89, .76, d) * smoothstep(-.22, -.42, h))
        a = atan2(y, x)
        c = mix(c, deep, .28 * smoothstep(.2, .9, sin(a * 21)) * smoothstep(.40, .55, d) * smoothstep(.95, .8, d))
        c = mix(c, night, smoothstep(.84, .93, d) * (.62 + .38 * smoothstep(-.6, .3, h)))
        return mix(c, night, max(smoothstep(.47, .35, sqrt((x * 1.19) ** 2 + (y * .88) ** 2)), .55 * smoothstep(.45, .62, h)))
    # Sample the visible iris by chord instead of clamping concentric
    # rings at the lid. That avoids coplanar dark slivers at small sizes.
    prev = None
    for i in range(49):
        x = .999 * sin(pi * (i / 48 - .5))
        px = cx + x * rx
        u = px / W
        half = ry * sqrt(1 - x*x)
        bottom, top = max(cy - half, low(u) + .0002), min(cy + half, up(u))
        row = []
        for k in range(33):
            py = lerp(bottom, top, k / 32)
            part.now = iris(s * x, (py - cy) / ry)
            row.append(part.point(here(X + px, Y + py, .0012)))
        if prev is not None:
            for k in range(32):
                part.face((prev[k], row[k], row[k+1], prev[k+1]), EYE, True)
        prev = row
    if s < 0: part.faces = [f[::-1] for f in part.faces]
    # Lights in the eye fall on the same side in both.
    for dx, dy, w, h in ((-.0055, .0033, .0025, .0026), (.0052, -.0068, .0016, .0011), (.0074, .0019, .0009, .0009)):
        if focus or guard:
            dx, dy, w, h = .9 * dx, .72 * dy, .8 * w, .8 * h
        patch(part, (X + cx + s * dx, Y + cy + dy), [(w * cos(a), h * sin(a)) for a in (tau * i / 28 for i in range(28))], (1, 1, 1), here, .0024, 3)
    lashes = len(part.points)
    # Lashes: a heavy line above that runs out in a wing, with a few long tapered lashes.
    ink, soft = rgb("#291523"), rgb("#673231")
    reach = [lerp(-1.01, 1.22, i / 60) for i in range(61)]
    above = lambda u: up(min(u, .93)) + max(0, u - .93) * W * .16
    lash = lambda u: lerp(.0006, .0040, smoothstep(-1.05, .55, u)) * smoothstep(1.22, .89, u) + .0001
    band(part, [(X + u * W, Y + above(u) - .0006) for u in reach], [(X + u * W, Y + above(u) + lash(u)) for u in reach], lambda t, q: mix(ink, soft, .8 * smoothstep(.30, .0, t) + .35 * (q == 1)), here, .0034)
    for u, dx, dy, w in ((.46, .0038, .0044, .0015), (.68, .0062, .0050, .0021), (.86, .0085, .0059, .0028), (.98, .0083, .0033, .0025)):
        a = (X + u * W, Y + above(u) + lash(u) * .5)
        stroke(part, [(a[0] + dx * q, a[1] + dy * q ** 1.35) for q in (i / 10 for i in range(11))], lambda q, w=w: w * (1 - q) ** .8, ink, here, .0036)
    lower_start = len(part.points)
    # Below: a thin line that fades towards the nose, and two short lashes.
    lower = [lerp(-.45, 1.0, i / 30) for i in range(31)]
    stroke(part, [(X + u * W, Y + low(u) - .0003) for u in lower], lambda q: .00105 * smoothstep(0, .75, q), mix(ink, soft, .55), here, .0016)
    for u, dx, dy in ((.62, .0022, -.0034), (.84, .0036, -.0030)):
        stroke(part, [(X + u * W + dx * q, Y + low(u) + dy * q) for q in (i / 6 for i in range(7))], lambda q: .0013 * (1 - q), mix(ink, soft, .4), here, .0018)
    crease = len(part.points)
    fold = [lerp(-.80, 1.10, i / 30) for i in range(31)]  # the fold of the lid
    stroke(part, [(X + u * W, Y + up(min(u, .93)) + lash(u) + .0024 + .0010 * u) for u in fold], lambda q: .00093 * sin(pi * q) ** .6, rgb("#b8604f"), here, .0007)
    arch = len(part.points)
    # Draw the brow down toward the bridge. Let one brow lift slightly
    # while the hammer rests on the shoulder, then level both for the swing.
    tilt = .021 if focus else .015 if guard else .0008
    base = 1.4920 if focus else 1.4950 if guard else 1.4992
    lift = 0 if focus else -.0016 * s if guard else .0008 * s
    weight = .0043 if focus else .0038 if guard else .0029
    brow = [(lerp(.0125, .0615, q), base + .0042 * sin(pi * q) + tilt * (q - .52)
             - .003 * q ** 3 + lift) for q in (i / 32 for i in range(33))]
    root = rgb("#512732" if focus or guard else "#76432f")
    stroke(part, brow, lambda q: weight * smoothstep(-.15, .16, q) * (1 - q) ** .6 + .0002,
           lambda t, q: mix(root, rgb("#a2643b"), t), here, .0012)
    start = len(m.points)
    m.join(part)
    edges = [0, lashes, lower_start, crease, arch, len(part.points)]
    return {name: range(start + a, start + b)
            for name, a, b in zip(("eye", "upper", "lower", "fold", "brow"), edges, edges[1:])}


def ear(s):
    m = Paint(FAIR)
    rows = []
    for k in range(9):
        t = k / 8
        r = sin(pi * (.06 + .88 * t)) ** .7
        rows.append([(.0058 * r * cos(a) * (1.2 - .4 * t) + .004 * sin(pi * t), (t - .5) * .044, .0130 * r * sin(a) - .006 * t) for a in (tau * i / 12 for i in range(12))])
    ids = m.grid(rows, True, SKIN_, True)
    for row in (ids[0], ids[-1]):
        c = m.point(mul(tuple(map(sum, zip(*(m.points[i] for i in row)))), 1 / 12))
        for i in range(12): m.face((c, row[i], row[(i + 1) % 12]), SKIN_, True)
    m.bend(lambda x, y, z: add(rotate((x * s, y, z), (0, -22 * s, 0)), (s * .069, 1.476, .007)))
    return orient(m)


# ---- Hair ---------------------------------------------------------------------------------------------
def lock(m, path, width, thick, outward, steps=14, sides=12, seed=0, tip=.0, root=.55, tone=0.0):
    """One smooth strand: broad in the middle, running out to a point, with fine grooves along it."""
    path, rows = curve(path, steps), []
    rng = random.Random(seed)
    p0 = rng.uniform(0, tau)
    first = len(m.points)
    n = len(path)
    for i, p in enumerate(path):
        t = i / (n - 1)
        d = unit(sub(path[min(n - 1, i + 1)], path[max(0, i - 1)]))
        o = outward(p) if callable(outward) else outward
        o = unit(sub(o, mul(d, dot(o, d))))
        side = cross(d, o)
        k = lerp(root, 1, smoothstep(0, .35, t)) * max(tip, .03, (1 - t ** 2.6))
        row = []
        for j in range(sides):
            a = tau * j / sides
            groove = 1 - .10 * (.5 + .5 * cos(5 * a + p0))
            row.append(add(p, add(mul(side, cos(a) * width / 2 * k * groove), mul(o, (sin(a) * .9 + .25 * (1 - cos(a) ** 2)) * thick / 2 * k * groove))))
            zig = .025 * cos(5 * a + p0) + .02 * cos(2 * a)
            shine = smoothstep(.20, .26, t + zig) * smoothstep(.44, .36, t - zig)
            c = mix(BLOND, HONEY, clamp(.40 * (.5 + .5 * cos(5 * a + p0)) + .35 * max(0, -sin(a)) + tone + .75 * (1 - smoothstep(0, .30, t))))
            m.now = mix(c, PALE, clamp(.80 * shine * smoothstep(.1, .3, sin(a)) + .62 * smoothstep(.45, 1, t)))
            row[-1] = (row[-1], m.now)
        rows.append(row)
    ids = []
    for row in rows:
        r = []
        for q, c in row:
            m.now = c
            r.append(m.point(q))
        ids.append(r)
    for a, b in zip(ids, ids[1:]):
        for j in range(sides): m.face((a[j], a[(j + 1) % sides], b[(j + 1) % sides], b[j]), HAIR, True)
    m.face(ids[0][::-1], HAIR, True); m.face(ids[-1], HAIR, True)


def scalp(a, y, lift):
    p = face_raw(a, y)
    c = (0, 1.505, -.01)
    return add(p, mul(unit(sub(p, c)), lift))


def hair(swept=True):
    """The cap of hair, the fringe and the long locks beside the face. The braids are pieces of their own."""
    m = Paint(BLOND)
    n, rows = 64, []
    line = lambda a: lerp(1.560, 1.462, smoothstep(1.34, 1.80, abs(a))) - .012 * smoothstep(1.8, 3.1, abs(a))
    for i in range(16):
        row = []
        for k in range(n):
            a = tau * k / n - pi
            y = lerp(line(a), CROWN - .0005, (i / 15) ** .8)
            row.append((scalp(a, y, .0075 + .0055 * smoothstep(0, .3, i / 15) + .0016 * cos(a * 22) * (1 - i / 15)), a))
        rows.append(row)
    ids = []
    for i, row in enumerate(rows):
        r = []
        for p, a in row:
            band_ = exp(-((i / 15 - .62) / .12) ** 2)
            m.now = mix(mix(BLOND, HONEY, clamp(.30 * (.5 + .5 * cos(a * 22)) + .35 * (1 - smoothstep(0, .35, i / 15)) + .75 * smoothstep(.72, 1, i / 15))), PALE, .22 * band_)
            r.append(m.point(p))
        ids.append(r)
    for a, b in zip(ids, ids[1:]):
        for k in range(n): m.face((a[k], a[(k + 1) % n], b[(k + 1) % n], b[k]), HAIR, True)
    c = m.point(add(mul(tuple(map(sum, zip(*(m.points[i] for i in ids[-1])))), 1 / n), (0, .010, 0)))
    for k in range(n): m.face((ids[-1][k], ids[-1][(k + 1) % n], c), HAIR, True)
    out = lambda p: unit(sub(p, (0, 1.49, -.01)))
    if swept:
        from scenes.parts_tresses import swept_locks
        return swept_locks(m, out)
    # The fringe falls from a parting a little to her left, and leaves the eyes free.
    part = (.016, 1.6385, .018)
    fringe = FRINGE
    for i, (x, y, z, w) in enumerate(fringe):
        top = (part[0] + (x - part[0]) * .16, part[1] - .001 * abs(i - 4), part[2] - .010 * (i % 2))
        bow_ = (lerp(top[0], x, .62), 1.601 - .010 * abs(x) / .07, lerp(top[2], z, .70) + .010)
        low = (lerp(top[0], x, .95), 1.553, z + .006)
        end = (x + (.010 if x > .01 else -.010), y, z + .006)
        for q, (dx, dy, wide, deep) in enumerate(((0, 0, 1.05, .006 * (i % 2)), (-.34 if i % 2 else .34, .013, .55, .006 * (i % 2) - .005))):  # one wide lock and a smaller one behind it, every second lock in front of its neighbors
            over = lambda p, k: (p[0] + dx * w * k, p[1] + dy * (k > .9), p[2] + deep)
            lock(m, [over(top, .3), over(bow_, .8), over(low, 1), over(end, .8)], w * wide, .012, out, 16, 10, 5 * i + q, root=.5, tone=.07 * ((i + q) % 3))
    rng = random.Random(4)
    for i in range(3):  # a few strands well in front break up the fringe
        x = (-.050, .020, .066)[i]
        z = sqrt(max(0, 1 - (x / .100) ** 2)) * .118 + .010
        y = 1.512 + .014 * rng.random() - .012 * (abs(x) > .05)
        top = (part[0] + (x - part[0]) * .20, part[1] + .001, part[2] - .006 * (i % 3))
        lock(m, [top, (lerp(top[0], x, .62), 1.606 - .010 * abs(x) / .07, lerp(top[2], z, .70) + .012), (lerp(top[0], x, .96), 1.556, z + .010), (x + rng.uniform(-.012, .012), y, z + .004)], .019, .009, out, 14, 8, 60 + i, root=.4, tone=-.12 + .14 * (i % 3))
    for i in range(14):  # and the crown
        a = lerp(1.80, tau - 1.80, i / 13); back = .05 if a < pi else -.05
        lock(m, [(.014 + .012 * sin(a), 1.6415, .004 + .010 * cos(a)), scalp(a, 1.612, .0165), scalp(a, 1.560, .0175), scalp(a + back, 1.480, .0165), (.074 * sin(a), 1.424, -.040 + .046 * cos(a))], .046, .012, out, 18, 10, 90 + i, tip=.03, root=.3, tone=.08 * (i % 3))
    # Long locks frame the face.
    for s in (-1, 1):
        for j, (x, z, y, w) in enumerate(((.092, .050, 1.350, .036), (.101, .020, 1.385, .040), (.101, -.010, 1.418, .036), (.088, .034, 1.392, .062))):
            lock(m, [(s * .030, 1.634, .012 - .014 * j), (s * .078, 1.590, .046 - .022 * j), (s * (x + .004), 1.520, z + .006), (s * x, 1.450, z + .004), (s * (x - .006 + .004 * j), y, z + .012)], w, .014, out, 18, 12, 20 + j + 5 * s, root=.4, tone=.05 * j)
        for j, (x, z, y, w) in enumerate(((.0800, .080, 1.408, .030), (.0900, .066, 1.372, .030))):  # soft locks lie over the edge of the cheeks
            lock(m, [(.012 + s * .010, 1.640, .022 - .006 * j), (s * .060, 1.602, .078 - .010 * j), (s * (x + .008), 1.535, z + .012), (s * (x + .006), 1.478, z + .008), (s * (x - .010), y, z + .006)], w, .012, out, 22, 12, 220 + j + 5 * s, root=.35, tone=-.05 + .07 * j)
        for j in range(0):  # loose hair flicks out at the sides
            y = (1.330, 1.300, 1.365, 1.395, 1.350, 1.420)[j]
            x, z = (.118, .108, .128, .122, .100, .112)[j], (.030, .058, .004, -.024, .072, .050)[j]
            lock(m, [(s * .035, 1.638, .010 - .008 * j), (s * .086, 1.585, z * .8), (s * .104, 1.500, z), (s * (x - .016), 1.430, z + .004), (s * (x + .012), y, z + .014 * (1 if j % 2 else -.6))], .010 + .003 * (j % 3), .008, out, 18, 8, 120 + j + 9 * s, root=.4, tone=-.1 + .1 * (j % 3))
        for j in range(5):  # hair swept back into the braid
            b = 1.78 + .28 * j
            lock(m, [(s * .02 * (1 + .2 * j), 1.640 - .002 * j, -.012 - .010 * j), scalp(s * b, 1.585, .017), scalp(s * (b + .14), 1.50, .018), (s * (.088 - .006 * j), 1.445, -.022 - .008 * j), (s * (.070 - .006 * j), 1.400, -.032 - .008 * j)], .040, .015, out, 16, 12, 40 + j + 7 * s, tip=.03, root=.4, tone=.04 * (j % 2))
    return m


BRAID = [(.068, 1.415, -.040), (.090, 1.385, -.004), (.103, 1.345, .062), (.100, 1.285, .116), (.093, 1.205, .137), (.092, 1.120, .134), (.097, 1.035, .128), (.100, .965, .134)]

BEHIND = [(.068, 1.415, -.040), (.092, 1.392, -.070), (.104, 1.350, -.108), (.100, 1.285, -.128), (.092, 1.205, -.128), (.086, 1.120, -.118), (.084, 1.035, -.116), (.084, .965, -.124)]  # over the shoulder and down her back

FLYING = [(.068, 1.415, -.040), (.098, 1.384, -.036), (.146, 1.342, -.052), (.206, 1.306, -.080), (.272, 1.288, -.108), (.336, 1.296, -.126), (.396, 1.324, -.136), (.450, 1.346, -.150)]

FALLING = [(.068, 1.415, -.040), (.100, 1.375, -.030), (.140, 1.315, -.020), (.172, 1.240, -.010), (.206, 1.165, .006), (.254, 1.100, .020), (.312, 1.062, .030), (.368, 1.050, .036)]


def braid(s, line=BRAID, *, relaxed=False):
    """Three strands laid over each other, a red ribbon, and a loose end."""
    m, n, sides = Paint(BLOND), 204 if relaxed else 300, 14
    path = curve([(s * x, y, z) for x, y, z in line], n)
    outward = lambda p: unit((s * .30 + p[0] * 2, .15, 1))
    frames = []

    def phase(t):
        if not relaxed:
            return t * 6
        # Start loosely at the ear. Shorter crossings near the ribbon
        # tighten the weave, with a slightly different pitch on each side.
        return 4.36*t + .38*t*(t-1) + .041*sin(3*tau*t + s) + .11*s

    for i, p in enumerate(path):
        d = unit(sub(path[min(len(path) - 1, i + 1)], path[max(0, i - 1)]))
        o = outward(p); o = unit(sub(o, mul(d, dot(o, d))))
        frames.append((cross(d, o), o))
    for k in range(3):
        # Each strand swings from side to side, and passes over the middle in front once and behind once.
        def size(t):
            taper = lerp(1.0, .74, t) * lerp(.75, 1, smoothstep(0, .06, t))
            if relaxed:
                taper *= (1.06-.12*t) * (1 + .07*sin(tau*2*t + 2*k + s))
            return taper
        mid = []
        for i, p in enumerate(path):
            t = i / (len(path) - 1); q = tau * (phase(t) + k / 3)
            mid.append(add(p, add(mul(frames[i][0], .0172 * size(t) * sin(q)), mul(frames[i][1], .0092 * size(t) * sin(2 * q)))))
        rows = []
        for i, c in enumerate(mid):
            t = i / (len(path) - 1); q = tau * (phase(t) + k / 3)
            d = unit(sub(mid[min(len(mid) - 1, i + 1)], mid[max(0, i - 1)]))
            v = unit(sub(frames[i][1], mul(d, dot(frames[i][1], d)))); u = cross(d, v)
            row = []
            front = smoothstep(-.2, .8, sin(2 * q))
            # Each crossing has its own crest of light. Keep a common
            # cross section through a row so that the tip stays round.
            radius = size(t)
            gleam = .58 + .25*sin(q*.51 + k + s) if relaxed else .85
            for j in range(sides):
                a = tau * j / sides
                groove = .5 + .5 * cos(5 * a + .8 * sin(q))
                g = 1 - .10 * groove
                c_ = mix(BLOND, HONEY, clamp(.45 * groove ** 2 + .75 * smoothstep(.72, 1, abs(cos(a))) + .55 * (1 - front) + .25 * (1 - smoothstep(0, .25, t))))
                m.now = mix(c_, PALE, gleam * front * smoothstep(.55, .85, sin(a)) * (1 - .6 * groove))
                row.append(m.point(add(c, add(mul(u, .0142 * radius * g * cos(a)), mul(v, .0098 * radius * g * sin(a))))))
            rows.append(row)
        for a, b in zip(rows, rows[1:]):
            for j in range(sides): m.face((a[j], a[(j + 1) % sides], b[(j + 1) % sides], b[j]), HAIR, True)
        m.face(rows[0][::-1], HAIR, True); m.face(rows[-1], HAIR, True)
    x, y, z = path[-1]
    down = unit(add(unit(sub(path[-1], path[-12])), (0, -.18, 0)))
    if relaxed:
        down = unit((-.11, -1, .065))
    for i in range(7):  # the loose end
        a = tau * i / 7
        at = lambda far, w, drop=0: add(add((x, y, z), mul(down, far)), (w * cos(a), w * .8 * sin(a) - drop, w * .8 * sin(a)))
        lock(m, [at(-.010, .006), at(.045, .017), at(.100, .015, .004), at(.150 + .012 * (i % 3), .005, .014)], .021, .014, lambda p, a=a: (cos(a) + .01, 0, sin(a) + .3), 12, 10, 70 + i, root=.7, tone=.06 * (i % 3))
    if relaxed:
        # Loose individual hairs spring out of a few turns of the plait.
        for k in range(6):
            i = int(n*(.15 + .125*k))
            edge = (1 if k % 2 else -1) * s
            strand = [add(path[i+di], (edge*dx, 0, .012)) for di, dx in
                      ((-10, .004), (-5, .027), (1, .035), (9, .026), (20, .008))]
            lock(m, strand, .0025, .0018, (0, 0, 1), 13, 6, 108+k)
        for k in range(5):
            spread = (k-2)*.012
            end = .145 + .022*(k%3)
            strand = [(x, y, z), (x+spread, y-.062, z+.018),
                      (x+spread*1.46-.017, y-.119, z+.023),
                      (x+spread-.019, y-end, z+.014), (x+spread-.006, y-end-.03, z+.004)]
            lock(m, strand, .0048, .0026, (0, 0, 1), 15, 7, 116+k)
    bow(m, (x, y + .004, z + .012), .040, RED, 9)
    m.now = RED
    m.join(torus(.0150, .0042, 20, 8), (x, y + .003, z), slot=CLOTH)
    return m


def ribbon(m, path, width, normal, color=RED, thick=.0022, fold=0.0, slot=CLOTH, both=True):
    """A flat band of cloth with a face on each side."""
    n, w = len(path), width if callable(width) else lambda t: width
    fronts, backs = [], []
    for i, p in enumerate(path):
        t = i / (n - 1)
        d = unit(sub(path[min(n - 1, i + 1)], path[max(0, i - 1)]))
        o = normal(t, p) if callable(normal) else normal
        o = unit(sub(o, mul(d, dot(o, d))))
        side = cross(d, o)
        row, row2 = [], []
        for u in (-1, -.55, 0, .55, 1):
            q = add(p, add(mul(side, u * w(t) / 2), mul(o, fold * (1 - u * u))))
            m.now = mix(color, mul(color, .55), .55 * (1 - abs(u)) if fold else .25 * abs(u))
            row.append(m.point(add(q, mul(o, thick / 2)))); row2.append(m.point(add(q, mul(o, -thick / 2))))
        fronts.append(row); backs.append(row2)
    for a, b, c, d in zip(fronts, fronts[1:], backs, backs[1:]):
        for j in range(4): m.face((a[j], a[j + 1], b[j + 1], b[j]), slot, True); m.face((c[j + 1], c[j], d[j], d[j + 1]), slot, True)
        m.face((a[0], b[0], d[0], c[0]), slot, True); m.face((b[4], a[4], c[4], d[4]), slot, True)
    m.face((fronts[0][4], fronts[0][3], fronts[0][2], fronts[0][1], fronts[0][0], backs[0][0], backs[0][1], backs[0][2], backs[0][3], backs[0][4]), slot, True)
    m.face((fronts[-1][0], fronts[-1][1], fronts[-1][2], fronts[-1][3], fronts[-1][4], backs[-1][4], backs[-1][3], backs[-1][2], backs[-1][1], backs[-1][0]), slot, True)


def bow(m, at, size, color, seed=1, tails=1.0):
    """A small bow that faces +Z."""
    k = size
    for s in (-1, 1):
        loop = curve([(0, 0, .002), (s * .40 * k, .09 * k, .20 * k), (s * .88 * k, .15 * k, .16 * k), (s * .99 * k, .10 * k, .02 * k), (s * .80 * k, .04 * k, -.05 * k), (s * .40 * k, 0, -.03 * k), (0, 0, -.004)], 22)
        ribbon(m, [add(at, p) for p in loop], lambda t: k * (.18 + .50 * sin(pi * t) ** .9), lambda t, p: (s * smoothstep(.36, .5, t) * smoothstep(.72, .56, t) * 1.5, .10, 1 if t < .5 else -1), color, .0020, .0)
        end = curve([(0, 0, 0), (s * .22 * k, -.45 * k, .20 * k), (s * .30 * k, -.95 * k * tails, .30 * k), (s * .48 * k, -1.35 * k * tails, .42 * k)], 10)
        ribbon(m, [add(at, p) for p in end], lambda t: k * (.13 + .12 * t), (0, 0, 1), color, .0020)
    m.now = mul(color, .8)
    m.join(fix(sphere(1, 12, 8).bend(lambda x, y, z: (x * .14 * k, y * .16 * k, z * .12 * k))), add(at, (0, 0, .06 * k)), slot=CLOTH)


def big_bow():
    """A headband with a big soft bow: two full loops gathered at the knot, and two broad tails that fall behind."""
    m = Paint(RED)
    over = [add(scalp(a, y, .0170), (0, 0, 0)) for a, y in ((-1.62, 1.500), (-1.60, 1.545), (-1.56, 1.585), (-1.50, 1.615))] + [(0, 1.6510, -.004)] + [scalp(a, y, .0170) for a, y in ((1.50, 1.615), (1.56, 1.585), (1.60, 1.545), (1.62, 1.500))]
    ribbon(m, curve(over, 30), .021, lambda t, p: unit(sub(p, (0, 1.49, -.01))), RED, .003)
    knot, ink = (-.026, 1.6560, -.004), rgb("#3a0610")
    for s, long, high, tilt in ((-1, .112, .056, 24), (1, .104, .052, 15)):
        part, rows, n = Paint(RED), [], 72
        for i in range(27):
            u, row = i / 26, []
            h = lerp(.011, high, smoothstep(0, .80, u)) * (1 - .16 * smoothstep(.82, 1, u))
            d = .003 + .026 * sin(pi * min(1, .04 + .94 * u)) ** .75
            for q in range(n):
                v = tau * q / n
                crease = (1 - u) ** .8 * .0050 * pleat(7 * v + 1.2 * sin(2 * v)) * smoothstep(0, .12, u)
                side = .010 * sin(v) * sin(2.4 * u) * (1 if sin(v) > 0 else .4)
                row.append((s * (long * u + .012 * cos(v) ** 2 * u ** 3 - .010 * cos(2 * v) * u ** 4), (h + crease) * cos(v) - .010 * u ** 2, (d + crease) * sin(v) + side))
            rows.append(row)
        def color(t, u, p):
            v = tau * u
            line = valley(7 * v + 1.2 * sin(2 * v), .10) * smoothstep(.62, .10, t)
            return mix(RED, ink, clamp(.85 * line + .35 * smoothstep(.12, 0, t)))
        cloth_grid(part, rows, color=color, axis=lambda p: (p[0], -.010 * (p[0] / long) ** 2, 0))
        m.join(part, knot, (0, -s * 14, s * tilt))
    for s, end in ((-1, [(0, 0, -.006), (-.040, -.014, -.030), (-.086, -.052, -.052), (-.118, -.112, -.062)]), (1, [(0, 0, -.006), (.026, .000, -.034), (.052, -.036, -.066), (.064, -.090, -.086)])):
        ribbon(m, [add(knot, p) for p in curve(end, 18)], lambda t: lerp(.016, .058, smoothstep(0, .8, t)), lambda t, p: (s * .25, .55, .8 if s < 0 else -.4), RED, .003, .006)
    part = Paint(mul(RED, .86))
    part.join(fix(sphere(1, 28, 16).bend(lambda x, y, z: (.0150 * x * (1 + .08 * cos(9 * y)), .0180 * y, .0150 * z))), slot=CLOTH)
    m.join(part, add(knot, (0, 0, .008)))
    return m


GILT_ = rgb("#e0a848")

# ---- Clothes ---------------------------------------------------------------------------------------------
TORSO = ((.86, .134, .088, -.100), (.90, .112, .094, -.094), (.95, .100, .090, -.086), (1.00, .0960, .087, -.082), (1.05, .101, .090, -.086), (1.10, .110, .100, -.092), (1.15, .118, .116, -.098), (1.20, .127, .124, -.102), (1.24, .132, .116, -.104), (1.28, .130, .100, -.100), (1.32, .108, .078, -.088), (1.345, .072, .066, -.070), (1.36, .058, .062, -.054))


def torso(a, y, lift=0.0):
    w, front, back = table(TORSO, y)
    c, d = (front + back) / 2, (front - back) / 2
    p = 1.0
    x, z = (w + lift) * abs(sin(a)) ** .92 * (1 if sin(a) > 0 else -1), c + (d + lift) * cos(a)
    if cos(a) > 0: z -= .007 * exp(-(x / .020) ** 2) * exp(-((y - 1.195) / .035) ** 2)
    return x, y, z


def cloth_grid(m, rows, closed=True, slot=CLOTH, color=None, lining=None, thick=.0, axis=None):
    """A smooth grid whose right side looks away from an axis. With a lining it also gets an inner side."""
    ids, n, total = [], len(rows[0]), 0
    axis = axis or (lambda p: (0, p[1], 0))
    for a, b in zip(rows, rows[1:]):
        for j in range(0, n - 1, 5): total += dot(cross(sub(a[j + 1], a[j]), sub(b[j], a[j])), sub(a[j], axis(a[j])))
    way = 1 if total >= 0 else -1
    first = len(m.faces)
    for i, row in enumerate(rows):
        r = []
        for j, p in enumerate(row):
            if color: m.now = color(i / (len(rows) - 1), j / len(row), p)
            r.append(m.point(p))
        ids.append(r)
    for a, b in zip(ids, ids[1:]):
        for j in range(n if closed else n - 1): m.face((a[j], a[(j + 1) % n], b[(j + 1) % n], b[j]), slot, True)
    if lining is not None:
        back = []
        for i, row in enumerate(rows):
            r = []
            for j, p in enumerate(row):
                u, v = rows[i][(j + 1) % n] if closed or j < n - 1 else p, rows[i][j - 1] if closed or j else p
                f, g = rows[min(len(rows) - 1, i + 1)][j], rows[max(0, i - 1)][j]
                q = unit(cross(sub(u, v), sub(f, g)))
                m.now = lining(i / (len(rows) - 1), j / len(row), p) if callable(lining) else lining
                r.append(m.point(add(p, mul(q, -thick * way))))
            back.append(r)
        for a, b in zip(back, back[1:]):
            for j in range(n if closed else n - 1): m.face((a[(j + 1) % n], a[j], b[j], b[(j + 1) % n]), slot, True)
        for a, b, t in ((ids[0], back[0], 1), (ids[-1], back[-1], -1)):
            for j in range(n if closed else n - 1): m.face((a[(j + 1) % n], a[j], b[j], b[(j + 1) % n])[::t], slot, True)
        if not closed:
            for a, b, c, d in zip(ids, ids[1:], back, back[1:]):
                m.face((a[0], b[0], d[0], c[0]), slot, True); m.face((b[-1], a[-1], c[-1], d[-1]), slot, True)
    if way < 0:
        for i in range(first, len(m.faces)): m.faces[i] = m.faces[i][::-1]
    m.sure(first)
    return ids


def pleat(q):
    """A cloth fold from -1 to 1: broad rounded backs and narrow valleys."""
    return 2 * (.5 + .5 * cos(q)) ** .42 - 1


def valley(q, wide=.035):
    """How much a point lies in the dark line at the bottom of a fold."""
    return smoothstep(wide, wide * .25, .5 + .5 * cos(q))


CREASE = rgb("#7c5140")  # the drawn line in the folds of cream cloth


def stitches(m, path, gap=.0085, long=.6, size=.0010, color=None):
    """A row of small thread stitches along points."""
    m.now = color or rgb("#d9b07a")
    total, out = 0, []
    for a, b in zip(path, path[1:]):
        d = length(sub(b, a))
        steps = max(1, int(d / .001))
        for k in range(steps): out.append((total + d * k / steps, mix(a, b, k / steps)))
        total += d
    i = 0
    while i < len(out):
        s0 = out[i][0]
        j = i
        while j < len(out) - 1 and out[j][0] < s0 + gap * long: j += 1
        if j > i: m.join(tube([out[i][1], out[j][1]], size, 4), slot=CLOTH)
        while i < len(out) and out[i][0] < s0 + gap: i += 1


def blouse():
    m, n = Paint(CREAM), 288
    ys = [1.09 + .0070 * i for i in range(39)]
    def q_(a, y): return a * 34 + .8 * sin(a * 3 + y * 9)
    def strong(a, y):  # gathers run down from the collar and up from the corset
        return max(smoothstep(1.262, 1.33, y), .85 * smoothstep(1.215, 1.15, y), .55 * smoothstep(.50, .30, abs(a)) * smoothstep(1.33, 1.31, y))
    def at(a, y):
        plain = smoothstep(.075, .105, abs(a))  # the button band lies flat
        full = .012 * smoothstep(1.145, 1.18, y) * smoothstep(1.27, 1.20, y)
        sag = .0045 * sin(a * 7 + y * 55 + 2 * sin(a * 2)) * smoothstep(1.20, 1.23, y) * smoothstep(1.31, 1.28, y) * smoothstep(.4, .7, abs(a))
        edge = 1.158 + .014 * exp(-((abs(a) - .50) / .30) ** 2) - .010 * exp(-(a / .16) ** 2)
        tuck = smoothstep(edge + .010, edge - .002, y)
        return torso(a, y, lerp(.008 + full + .0054 * strong(a, y) * pleat(q_(a, y)) * plain + sag + .0030 * (1 - plain), .001, tuck))
    turn = [tau * k / n - pi for k in range(n)]
    def color(t, u, p):
        a, y = u * tau - pi, p[1]
        plain = smoothstep(.075, .105, abs(a))
        c = mix(CREAM, SHADE, .45 * strong(a, y) * (.5 - .5 * pleat(q_(a, y))) * plain)
        c = mix(c, CREASE, .85 * valley(q_(a, y), .05) * strong(a, y) * plain)
        return mix(c, CREASE, .8 * exp(-((abs(a) - .088) / .010) ** 2))
    cloth_grid(m, [[at(a, y) for a in turn] for y in ys], color=color)
    for s in (-1, 1):  # a narrow frill along the button band
        rows = []
        for v in range(4):
            row = []
            for i in range(90):
                y = 1.335 - .158 * i / 89
                x, _, z = torso(s * .105, y, .0145 + .012 * smoothstep(1.145, 1.18, y) * smoothstep(1.27, 1.20, y))
                w = .013 * v / 3
                row.append((x + s * w * .9, y, z + .003 + .55 * w + .0035 * v / 3 * sin(i * .95)))
            rows.append(row)
        cloth_grid(m, rows, False, color=lambda t, u, p: mix(mix(CREAM, CREASE, .5 * (1 - smoothstep(0, .3, t))), LACE, smoothstep(.6, 1, t)), lining=SHADE, thick=.0012, axis=lambda p: (p[0], p[1], 0))
    # The high collar: a band of small pleats with a frill that stands up around the chin.
    def ring(y, r, amp, k=30):
        out = []
        for i in range(300):
            a = tau * i / 300
            w = pleat(a * k + .5 * sin(5 * a))
            out.append(((r + amp * w) * sin(a), y + .9 * amp * cos(a * k * .5) - .006 * cos(a), .004 + (r * 1.04 + amp * w) * cos(a)))
        return out
    cloth_grid(m, [ring(*r) for r in ((1.326, .070, .0004), (1.334, .0625, .0010), (1.342, .0580, .0012), (1.350, .0560, .0010), (1.358, .0555, .0010), (1.364, .0570, .0020), (1.370, .0610, .0040), (1.375, .0665, .0060), (1.379, .0715, .0075))],
               color=lambda t, u, p: mix(mix(mix(CREAM, LACE, t), CREASE, .75 * valley(u * tau * 30 + .5 * sin(5 * u * tau), .08) * (1 - .6 * t)), CREASE, .5 * (.97 < t)), lining=SHADE, thick=.0016)
    m.now = RED
    m.join(torus(.0590, .0040, 72, 8).bend(lambda x, y, z: (x, y * 1.9 - .006 * z / .059, z * 1.04 + .004)), (0, 1.352, 0), slot=CLOTH)
    bow(m, (0, 1.341, .073), .056, RED, 3, 1.5)
    for i in range(4):
        p = torso(0, 1.300 - .034 * i, .0125 + .012 * smoothstep(1.27, 1.20, 1.300 - .034 * i))
        m.now = GILT_
        m.join(fix(sphere(1, 14, 8).bend(lambda x, y, z: (.0060 * x, .0060 * y, .0032 * z))), p, slot=GOLD)
    return m


def sleeve(s):
    """A great puff and a smaller one, gathered into narrow bands, with a wide frill at the elbow."""
    m, n, Y = Paint(CREAM), 288, 1.283
    prof = ((.080, .046, 0), (.094, .060, .002), (.108, .080, .005), (.130, .100, .008), (.160, .116, .011), (.195, .122, .013), (.228, .117, .014), (.256, .102, .013), (.276, .080, .010), (.290, .060, .006), (.297, .0515, .003), (.303, .0515, .002), (.310, .058, .005), (.324, .074, .009), (.345, .087, .011), (.368, .086, .012), (.386, .070, .009), (.398, .055, .005), (.404, .0500, .002), (.410, .0500, .002), (.417, .056, .006), (.430, .070, .012), (.448, .084, .018), (.468, .096, .023), (.486, .104, .026))
    prof = [(x, .0515 + (r - .0515) * .80 if r > .0515 else r, w * .92) for x, r, w in curve(prof, 50)]
    N = 11
    wave = lambda a, x: N * a + 1.7 * sin(2 * a + 1) + 1.0 * sin(3 * a) + 17 * (x - .2) * sin(a + .6) + 9 * (x - .2)
    near = lambda x: max(exp(-abs(x - g) / w) for g, w in ((.080, .045), (.300, .040), (.407, .036)))
    rows = []
    for x, r, amp in prof:
        row = []
        for k in range(n):
            a = tau * k / n
            q = wave(a, x)
            fold = amp * (pleat(q) * (.50 + .50 * near(x)) + .60 * sin(3 * a + x * 21 + 1))
            sag = -.012 * exp(-((x - .22) / .07) ** 2) - .022 * smoothstep(.41, .486, x)
            row.append((s * (x + .006 * sin(q) * smoothstep(.43, .486, x) + .006 * sin(6 * a) * smoothstep(.12, .2, x) * smoothstep(.29, .24, x)), Y + sag + (r + fold) * cos(a) * (1.08 if cos(a) > 0 else .97), (r + fold) * sin(a)))
        rows.append(row)
    def color(t, u, p):
        a, x = tau * u, abs(p[0])
        q = wave(a, x)
        # Gather shadows widen as they meet each narrow cuff.
        c = mix(CREAM, SHADE, .40 * (.50 - .50 * pleat(q)) * (.55 + .45 * near(x)))
        c = mix(c, CREASE, .42 * valley(q, .04) * smoothstep(.35, .75, near(x)))
        return mix(c, CREASE, .7 * (t > .985))
    cloth_grid(m, rows, color=color, lining=LINING, thick=.0018, axis=lambda p: (p[0], Y, 0))
    lace(m, rows[-1], lambda p: (s, 0, 0), .017, lambda p: (p[0], Y, 0))
    for x in (.300, .407):  # the bands, tied with red ribbon
        m.now = RED
        strap(m, [(s * x, Y + .0535 * cos(a), .0535 * sin(a)) for a in (tau * k / 40 for k in range(41))], lambda i, p: (0, p[1] - Y, p[2]), .010, .004, CLOTH, 8, .5, caps=False)
    part = Paint(); bow(part, (0, 0, 0), .030, RED, 2, 1.1)
    m.join(part, (s * .407, Y + .036, .052), (-38, 0, 0))
    return m


def lace(m, edge, down, deep, axis, scallops=None):
    """A lace border below a closed line of points: scallops with small eyelets."""
    n = len(edge)
    total = sum(length(sub(edge[i], edge[(i + 1) % n])) for i in range(n))
    count = scallops or max(8, round(total / .021))
    steps, run, dist, i0 = count * 10, 0, [], 0
    ends = [0]
    for i in range(n): ends.append(ends[-1] + length(sub(edge[i], edge[(i + 1) % n])))
    line = []
    for k in range(steps):
        want = total * k / steps
        while ends[i0 + 1] < want: i0 += 1
        line.append(mix(edge[i0], edge[(i0 + 1) % n], (want - ends[i0]) / max(ends[i0 + 1] - ends[i0], 1e-9)))
    rows = []
    for v in range(7):
        row = []
        for k, p in enumerate(line):
            u = (k % 10) / 10
            drop = deep * (.50 + .50 * sin(pi * u) ** .7) * v / 6
            row.append(add(p, mul(unit(down(p)), drop)))
        rows.append(row)
    hole = rgb("#a97b5c")
    def color(t, u, p):
        k = round(u * steps) % 10
        v = round(t * 6)
        if v == 0: return CREASE
        if (k, v) in ((5, 3), (4, 3), (5, 4), (2, 2), (8, 2)): return hole
        return mix(LACE, hole, .55) if v == 6 else LACE
    cloth_grid(m, rows, color=color, lining=LINING, thick=.0013, axis=axis)


def buckle(m, at, wide, high, rot=(0, 0, 0), thick=.0034):
    """A brass frame with its pin, facing +Z."""
    part = Paint(GILT_)
    x, y, c = wide / 2, high / 2, min(wide, high) * .22
    loop = [(sx * (x - c) + c * sin(q), sy * (y - c) + c * cos(q)) for sx, sy, k in ((1, 1, 0), (1, -1, 1), (-1, -1, 2), (-1, 1, 3)) for q in ((k + j / 4) * pi / 2 for j in range(5))][::-1]
    part.join(tube([(u, v, 0) for u, v in loop], thick, 8, closed=True), slot=GOLD)
    part.join(tube([(-x, 0, .001), (0, 0, thick * 1.1), (x * 1.02, 0, thick * .9)], thick * .7, 7), slot=GOLD)
    m.join(part, at, rot)


def corset():
    m, n = Paint(RED), 256
    turn = [tau * k / n - pi for k in range(n)]
    top = lambda a: 1.158 + .014 * exp(-((abs(a) - .50) / .30) ** 2) - .010 * exp(-(a / .16) ** 2)
    low = lambda a: .925 - .030 * exp(-(a / .30) ** 2) - .014 * exp(-((abs(a) - 1.5) / .35) ** 2)
    seams = [0, .30, .72, 1.18, 1.75, 2.35, pi]
    def near(a): return min(abs(abs(a) - q) for q in seams)
    rows = []
    for i in range(27):
        t = i / 26
        rows.append([torso(a, lerp(low(a), top(a), t), .0125 + .0042 * smoothstep(.0, .045, near(a)) - .001 + .0010 * sin(t * 40 + 6 * sin(3 * a)) * smoothstep(.05, .1, near(a))) for a in turn])
    def color(t, u, p):
        a = u * tau - pi
        c = mix(RED, rgb("#22040b"), .95 * (1 - smoothstep(.010, .030, near(a))))
        return mix(c, WINE, .55 * smoothstep(.55, .95, sin(t * 40 + 6 * sin(3 * a))) * smoothstep(.06, .12, near(a)))
    cloth_grid(m, rows, color=color, lining=WINE, thick=.003)
    for f, c in ((top, WINE), (low, WINE)):
        m.now = c
        m.join(tube([torso(a, f(a), .0125) for a in turn[::2]], .0050, 8, closed=True), slot=LEATHER)
        stitches(m, [torso(a, f(a) + (.012 if c is WINE and f is low else -.012), .0168) for a in turn[::4]], .0095)
    for q in (.30, .72, 1.18):
        for s in (-1, 1):
            for e in (-.040, .040): stitches(m, [torso(s * q + e, lerp(low(s * q), top(s * q), v), .0163) for v in (.06 + .88 * i / 14 for i in range(15))], .0085)
    for y in (1.118, 1.060, 1.002):  # three belts across the front
        line = [torso(a, y, .0185) for a in (-.62 + 1.24 * i / 18 for i in range(19))]
        m.now = BROWN
        strap(m, line, lambda i, p: (p[0], 0, p[2]), .026, .0075, LEATHER, 10, .35)
        for e in (-.0092, .0092): stitches(m, [torso(a, y + e, .0232) for a in (-.60 + 1.2 * i / 18 for i in range(19))], .008)
        x, _, z = torso(0, y, .0262)
        buckle(m, (x, y, z), .044, .040, thick=.0040)
        for a in (-.55, -.42, .42, .55):
            m.now = GILT_
            m.join(fix(sphere(.0030, 8, 6)), torso(a, y, .0235), slot=GOLD)
    return m


def shoulder_straps():
    m = Paint(BROWN)
    for s in (-1, 1):
        path = [torso(s * .92, 1.145, .017), torso(s * .90, 1.172, .024), torso(s * .88, 1.205, .029), torso(s * .84, 1.25, .027), torso(s * .80, 1.295, .024), (s * .078, 1.352, .046), (s * .080, 1.380, -.008), (s * .080, 1.362, -.070), torso(s * 2.45, 1.312, .026), torso(s * 2.62, 1.265, .023), torso(s * 2.74, 1.20, .021), torso(s * 2.80, 1.145, .021)]
        path = curve(path, 40)
        m.now = BROWN
        strap(m, path, lambda i, p: unit(sub(p, (p[0] * .55, 1.25, 0))), .020, .005, LEATHER, 10, .45)
        p = path[7]
        buckle(m, add(p, (s * .005, 0, .005)), .030, .028, (-8, s * 46, 0), .003)
    return m


SUITS = {}
heart_line = [(sin(tau * i / 32) ** 3, (13 * cos(tau * i / 32) - 5 * cos(2 * tau * i / 32) - 2 * cos(3 * tau * i / 32) - cos(4 * tau * i / 32) + 2) / 16) for i in range(32)][::-1]
diamond_line = [(q * .74 * cos(a), q * 1.05 * sin(a)) for a, q in ((tau * i / 24, (abs(cos(tau * i / 24)) + abs(sin(tau * i / 24))) ** -1.25) for i in range(24))]
round_line = [(cos(tau * i / 18), sin(tau * i / 18)) for i in range(18)]
stem_line = [(0, .5), (-.12, .0), (-.38, -.52), (.38, -.52), (.12, .0)]


def suit(m, kind, a, t, size, at, lift=.0016):
    """One suit on a skirt. at(a, t, lift) is its surface, and size is in meters."""
    def lay(line, du=0, dv=0, k=1.0, color=rgb("#a3162b")):
        e = .012
        p, pa, pt = at(a, t, 0), sub(at(a + e, t, 0), at(a - e, t, 0)), sub(at(a, t + e, 0), at(a, t - e, 0))
        pa, pt = mul(pa, 1 / (2 * e)), mul(pt, 1 / (2 * e))
        flat = unit((pa[0], 0, pa[2]))
        n = unit(cross(pa, pt)); up = unit(cross(n, flat)); up = up if up[1] > 0 else mul(up, -1)
        aa, bb, ab = dot(pa, pa), dot(pt, pt), dot(pa, pt)
        def place(u, v, l):
            d = add(mul(flat, u), mul(up, v))
            x, y = dot(d, pa), dot(d, pt)
            k = aa * bb - ab * ab
            return at(a + (x * bb - y * ab) / k, t + (y * aa - x * ab) / k, l)
        part = Paint()
        patch(part, (du * size, dv * size), [(u * k * size, v * k * size) for u, v in line], color, place, lift, 3, CLOTH)
        axis = part.points[-1]
        if sum(dot(part.normal(f), (axis[0], 0, axis[2])) for f in part.faces) < 0: part.faces = [f[::-1] for f in part.faces]
        m.join(part)
    ink = rgb("#2a1c22")
    if kind == "heart": lay(heart_line)
    elif kind == "diamond": lay(diamond_line)
    elif kind == "spade": lay([(u, -v) for u, v in heart_line][::-1], 0, .12, .88, ink); lay(stem_line, 0, -.62, .85, ink)
    else:
        for u, v in ((0, .55), (-.50, -.08), (.50, -.08)): lay(round_line, u, v, .46, ink)
        lay(stem_line, 0, -.55, .85, ink)


def hull(y): return .112 + .50 * (.955 - y)


def tier(y0, y1, folds, wave, phase, rise, flare):
    """The surface of one layer of the skirt, as a function of the angle and of 0 at its top to 1 at its hem."""
    turn = lambda a: folds * a + phase + 1.2 * sin(3 * a + phase) + .7 * sin(5 * a)
    def at(a, t, lift=0.0):
        front = exp(-(((a - .62 + pi) % tau - pi) / .62) ** 2)          # gathered up over her left leg
        uneven = .014 * sin(2 * a + 2 * phase) + .010 * sin(5 * a + phase)
        y = lerp(y0, y1 + rise * front + uneven - .070 * (1 - cos(a)) / 2 * smoothstep(0, 1, t), t)
        q = turn(a)
        # Diagonal gathers ease into broad folds; the weave curls again at the hem.
        w = pleat(q) + .18 * pleat(2 * q + 3 * t) + .30 * sin(2 * q + 2 * phase) * sin(a / 2) ** 2
        full = smoothstep(.03, 1, t) ** 1.2
        big = 1 + .30 * sin(2 * a + phase) + .22 * sin(5 * a + phase)  # repeat smoothly over the back seam
        r = hull(y) - .012 * (1 - smoothstep(0, .3, t)) + flare * t ** 1.6 + wave * full * big * w + .003 * pleat(3 * q) * smoothstep(.25, .0, t) + lift
        # Towards the hem the cloth swings back under itself, so that every fold is a loop whose inner side shows.
        y += .50 * wave * full ** 3 * sin(q) + .34 * wave * full ** 4 * big * cos(q + .7)
        a += (.42 * wave * full * sin(q) + .55 * wave * full ** 3 * big * sin(2 * q)) / max(r, .1)
        return r * sin(a), y, r * cos(a) * lerp(.86, 1, smoothstep(.95, .75, y)) - .006
    at.turn = turn
    return at


TIERS = (tier(.70, .372, 11, .044, .4, .300, .062), tier(.80, .500, 10, .042, 1.7, .240, .080), tier(.89, .628, 9, .037, 2.6, .165, .080), tier(.955, .762, 8, .028, .9, .090, .066))


def skirt(layer):
    """One of the four layers, 0 at the bottom."""
    m, n = Paint(CREAM), 480
    for k, at in ((layer, TIERS[layer]),):
        rows = [[at(tau * j / n - pi, t) for j in range(n)] for t in (i / 22 for i in range(23))]
        def color(t, u, p, at=at, k=k):
            q = at.turn(u * tau - pi)
            line = valley(q, .030) * smoothstep(.02, .10, t) * (1 - .55 * smoothstep(.35, .9, t))
            small = valley(3 * q, .06) * smoothstep(.34, .10, t)                       # short gathers under the seam
            # Occlusion under the next tier tapers across each outer fold.
            pocket = (.5 - .5 * pleat(q)) * (.22 + .42 * smoothstep(.24, .95, t))
            under = (.32 if k == 3 else .60) * smoothstep(.71, .08, t)
            ground = mix(CREAM, SHADE, clamp(pocket + under))
            return mix(ground, CREASE, clamp(max(.80 * line, .67 * small)))
        cloth_grid(m, rows, color=color, lining=rgb("#c4aab0"), thick=.0022)
        edge = [at(tau * j / 900 - pi, 1) for j in range(900)]
        lace(m, edge, lambda p: (p[0] * .35, -.3, p[2] * .35), .022, lambda p: (0, p[1], 0))
        gold = rgb("#b98343")
        for sign in (-1, 1):  # two embroidered lines wind round each other above the hem
            m.now = gold
            m.join(tube([at(a, .885 + sign * .016 * sin(a * 46), .0014) for a in (tau * j / 700 - pi for j in range(700))], .0011, 4, closed=True), slot=CLOTH)
        m.join(tube([at(tau * j / 420 - pi, .945, .0014) for j in range(420)], .0010, 4, closed=True), slot=CLOTH)
    for k, t, size in (q for q in ((3, .56, .030), (2, .70, .030), (1, .72, .030), (0, .74, .029)) if q[0] == layer):
        steps = [tau * q / 720 - pi for q in range(720)]
        f = lambda a: cos(TIERS[k].turn(a))
        crests = [a for a in steps if f(a) > .9 and f(a) >= f(a - .009) and f(a) > f(a + .009)]
        last, i = -9, 0
        for a in crests:
            if a - last < .24: continue
            suit(m, "heart" if k == 3 or i % 2 == 0 else ("spade", "diamond", "club")[(i // 2 + k) % 3], a, t, size, TIERS[k], .003)
            last, i = a, i + 1
    return m


def over_layers(turns=360, step=.005, low=.10, high=.98):
    """How far out the layers of the skirt reach, as a function of angle and height. Below a hem the cloth on top hangs on nearly straight."""
    rows = int((high - low) / step) + 1
    reach = [[0.0] * turns for _ in range(rows)]
    for at in TIERS:
        for i in range(121):
            for j in range(1440):
                x, y, z = at(tau * j / 1440 - pi, i / 120)
                k, c = int((y - low) / step), int((atan2(x, z) % tau) / tau * turns) % turns
                if 0 <= k < rows: reach[k][c] = max(reach[k][c], sqrt(x * x + z * z))
    reach = [[max(row[(c + d) % turns] for d in range(-4, 5)) for c in range(turns)] for row in reach]
    for k in range(rows - 2, -1, -1): reach[k] = [max(a, b - .0002) for a, b in zip(reach[k], reach[k + 1])]
    for _ in range(3): reach = [[max(row[c], sum(row[(c + d) % turns] for d in range(-6, 7)) / 13) for c in range(turns)] for row in reach]
    for _ in range(4): reach = [[max(reach[k][c], sum(reach[clamp(k + d, 0, rows - 1)][c] for d in range(-9, 10)) / 19) for c in range(turns)] for k in range(rows)]
    def out(a, y):
        u, v = (a % tau) / tau * turns, clamp((y - low) / step, 0, rows - 1.001)
        c, k = int(u) % turns, int(v)
        return lerp(lerp(reach[k][c], reach[k][(c + 1) % turns], u % 1), lerp(reach[k + 1][c], reach[k + 1][(c + 1) % turns], u % 1), v - k)
    return out


def overskirt(loose=False):
    """The deep red upper skirt: open in front, gathered at the hips, and split behind into two long pointed tails. Loose, it lies over the layers below instead of running through them."""
    out = over_layers() if loose else None
    m, n = Paint(RED), 360
    turn = lambda a: 15 * a + 1.3 * sin(4 * a) + .6 * sin(7 * a)
    rows = []
    for i in range(31):
        t, row = i / 30, []
        for j in range(n + 1):
            a = lerp(.60, tau - .60, j / n)
            side = abs(a - pi)                                         # 0 behind, about 2.5 in front
            tail = exp(-((side - .62) / .36) ** 2)
            long = .17 + .30 * smoothstep(2.4, 1.1, side) + .30 * tail - .14 * exp(-(side / .16) ** 2)
            q = turn(a)
            full = smoothstep(.02, 1, t)
            y = .960 - long * t
            r = hull(max(y, .56)) + .10 * smoothstep(0, .22, .960 - y) + .020 * tail * t ** 2 + .030 * full * pleat(q) + .003 * pleat(3 * q) * smoothstep(.2, 0, t)
            y += .014 * full ** 3 * sin(q)
            open_ = 1 - smoothstep(.0, .30, min(j, n - j) / n)
            a2 = a + .20 * open_ * t * (1 if a < pi else -1) + .40 * .030 * full / r * sin(q)
            x, z = r * sin(a2), r * cos(a2) * lerp(.86, 1, smoothstep(.95, .75, y)) - .006
            if loose:
                now, need = sqrt(x * x + z * z), out(atan2(x, z), y) + .010 * smoothstep(0, .06, t) + .030 * full * (1 + pleat(q)) / 2
                if now < need: x, z = x * need / now, z * need / now
            row.append((x, y, z))
        rows.append(row)
    ink = rgb("#26040c")
    def color(t, u, p):
        q = turn(lerp(.60, tau - .60, u * (n + 1) / n))
        c = mix(mix(RED, WINE, .42 * (.5 - .5 * pleat(q))), ink, clamp(max(.9 * valley(q, .035) * smoothstep(.0, .08, t) * (1 - .5 * t), .7 * valley(3 * q, .06) * smoothstep(.3, .08, t))))
        return c
    cloth_grid(m, rows, False, color=color, lining=WINE, thick=.003)
    for v, size in ((-1, .0040), (-2, .0014)):
        m.now = WINE if v == -1 else GILT_
        m.join(tube([add(p, mul(unit((p[0], 0, p[2])), .002)) for p in rows[v][::2]], size, 6), slot=CLOTH)
    for j in (1, -2):
        m.now = GILT_
        m.join(tube([add(row[j], mul(unit((row[j][0], 0, row[j][2])), .0022)) for row in rows], .0014, 5), slot=CLOTH)
    return m


def ring_at(y, r, tilt=0.0, high=0.0): return [(r * sin(a), y + high * sin(a) + tilt * cos(a), r * cos(a) * (.90 if cos(a) > 0 else .79) - .004) for a in (tau * i / 72 for i in range(73))]


def belt(*, pouch=(-84, (-.182, .862, .028)), trinkets=(0, 0, 0)):
    """A broad belt that hangs lower on her right, with everything a traveler in Wonderland needs."""
    m = Paint(BROWN)
    line = ring_at(.945, .139, -.012, .022)
    strap(m, line, lambda i, p: (p[0], .25, p[2]), .040, .0095, LEATHER, 10, .35, caps=False)
    for e in (-.0145, .0145):  # the belt leans with her hips, and so do its seams
        seam = []
        for x, y, z in line:
            r = sqrt(x * x + z * z); k = sqrt(r * r + .0625); out, up = r / k, .25 / k
            q = (r - up * e + out * .0060) / r
            seam.append((x * q, y + out * e + up * .0060, z * q))
        stitches(m, seam, .010)
    a = .10
    buckle(m, (.139 * sin(a) + .002, .933, .139 * cos(a) * .9 + .009), .068, .060, (-10, 6, 0), .0056)
    for i in range(20):
        a = .5 + (tau - 1.0) * i / 19
        m.now = GILT_
        m.join(fix(sphere(.0034, 8, 6)), (.1450 * sin(a), .945 + .022 * sin(a) - .012 * cos(a), .1450 * cos(a) * (.9 if cos(a) > 0 else .80) - .004), slot=GOLD)
    # The pouch.
    def box_(w, h, d, color, at, rot, bulge=.12):
        rows = []
        for i in range(9):
            q = i / 8 * 2 - 1
            f = (1 - abs(q) ** 5) ** .35 if abs(q) < 1 else .55
            f = max(f, .72)
            rows.append([(w / 2 * f * (abs(cos(b)) ** .35) * (1 if cos(b) > 0 else -1), q * h / 2, d / 2 * f * (1 + bulge * (1 - q * q)) * (abs(sin(b)) ** .45) * (1 if sin(b) > 0 else -1)) for b in (tau * (k + .5) / 28 for k in range(28))])
        part = Paint(color)
        ids = part.grid(rows, True, LEATHER, True)
        for row in (ids[0], ids[-1]):
            c = part.point(mul(tuple(map(sum, zip(*(part.points[v] for v in row)))), 1 / 28))
            for k in range(28): part.face((c, row[k], row[(k + 1) % 28]), LEATHER, True)
        m.join(orient(part), at, rot)
    turn, anchor = pouch
    side = lambda x, y, z: add(rotate((x, y, z), (0, turn, 0)), anchor)
    box_(.112, .096, .046, rgb("#6b3f2a"), side(0, 0, .030), (0, turn, 0))
    box_(.118, .054, .052, rgb("#4c2a1d"), side(0, .026, .031), (0, turn, 0), .05)
    m.now = rgb("#3a2018")
    strap(m, [side(0, y, z) for y, z in ((.050, .050), (.030, .064), (.0, .066), (-.030, .060))], rotate((0, 0, 1), (0, turn, 0)), .018, .004, LEATHER, 8, .5)
    buckle(m, side(0, -.006, .069), .026, .024, (0, turn, 0), .0026)
    # The watch that says six, a key, and a small bottle to drink from.
    w = watch(.029)
    a = -.52
    p = (.170 * sin(a), .912, .170 * cos(a) * .9 + .016)
    m.join(w, add(add(p, (0, -.012, .012)), trinkets), (-14, -20, 0))
    a = -.27
    p = (.170 * sin(a), .912, .170 * cos(a) * .9 + .020)
    key = Paint(GILT_)
    for x, y in ((0, .0), (-.0085, -.013), (.0085, -.013)): key.join(torus(.0070, .0022, 16, 6), (x, y, 0), (90, 0, 0), slot=GOLD)
    key.join(tube([(0, -.018, 0), (0, -.075, 0)], .0026, 8), slot=GOLD)
    for y in (-.060, -.072): key.join(tube([(0, y, 0), (.012, y, 0)], .0024, 6), slot=GOLD)
    m.join(key, add(add(p, (0, -.018, .010)), trinkets), (-14, -6, 8))
    return m


def boots(s, part, *, ankle=False):
    """Soles, straps, laces and folded tops over the boots of the body."""
    m, X = Paint(BROWN), .073
    top = [(0, .318, .064, .068), (0, .345, .069, .072), (0, .372, .073, .075), (0, .392, .076, .078), (0, .398, .073, .075), (0, .380, .068, .070)]
    if ankle:
        # Turn the leather inward to meet the narrower shin below the cuff.
        top.extend([(0, .376, .050, .053), (0, .367, .024, .026)])
    leg = lambda a, y, r0, r1: (s * X + s * .002 + r0 * sin(a), y + .010 * cos(a) * smoothstep(.33, .39, y), -.006 + r1 * cos(a))
    inkb, warm = rgb("#1c0d09"), rgb("#74452e")
    shaft = ((.085, .053, .055, -.002), (.10, .054, .056, -.004), (.15, .052, .054, -.003), (.20, .056, .058, -.003), (.25, .064, .067, -.007), (.30, .068, .072, -.008), (.35, .069, .072, -.006))
    def crease(a, y): return .0042 * sin(y * 210 + 1.6 * sin(2 * a) + 1.2 * cos(a)) * smoothstep(.205, .150, y) + .0018 * sin(y * 120 + 3 * a) * smoothstep(.15, .22, y)
    def round_(y, lift):
        a_, b_, z_ = table(shaft, y)
        return lambda a: (s * X + (a_ + lift) * sin(a), y, z_ + (b_ + lift) * cos(a))
    n, ys = 96, [.085 + .265 * i / 40 for i in range(41)]
    flap = lambda a, y: .0030 * smoothstep(.36, .40, abs(a))                       # the sides overlap the tongue
    turn = [tau * k / n - pi for k in range(n)]
    def color(t, u, p):
        a, y = u * tau - pi, p[1]
        w = sin(y * 210 + 1.6 * sin(2 * a) + 1.2 * cos(a))
        c = mix(BROWN, inkb, .85 * smoothstep(-.80, -.97, w) * smoothstep(.20, .155, y))
        c = mix(c, warm, .55 * smoothstep(.80, .97, w) * smoothstep(.20, .155, y))
        c = mix(c, inkb, .9 * exp(-((abs(a) - .385) / .035) ** 2))
        return mix(c, DARK, .5 * smoothstep(.36, .33, abs(a)))
    cloth_grid(m, [[round_(y, .001 + crease(a, y) + flap(a, y))(a) for a in turn] for y in ys], slot=LEATHER, color=color, axis=lambda p: (s * X, p[1], 0))
    cloth_grid(m, [[leg(tau * k / 64, y, a + .003, b + .003) for k in range(64)] for _, y, a, b in top], slot=LEATHER, color=lambda t, u, p: mix(BROWN, warm, .7 * smoothstep(.45, .7, t)), axis=lambda p: (s * X, p[1], 0))
    for y in (.330, .384): stitches(m, [leg(tau * k / 48, y, .0745 if y > .35 else .0700, .0765 if y > .35 else .0745) for k in range(49)], .0095)
    for q in (-1, 1):
        for e in (.44, .52): stitches(m, [round_(y, .0052 + crease(q * e, y))(q * e) for y in (.155 + .15 * i / 14 for i in range(15))], .0085)
    for y, w in ((.305, .030), (.128, .028)):
        f = round_(y, .0085)
        m.now = DARK
        strap(m, [add(f(tau * i / 36), (0, .006 * sin(tau * i / 36), 0)) for i in range(37)], lambda i, p: (p[0] - s * X, 0, p[2]), w, .0085, LEATHER, 10, .35, caps=False)
        for e in (-.0105, .0105):
            g = round_(y + e, .0135)
            stitches(m, [add(g(tau * i / 36), (0, .006 * sin(tau * i / 36), 0)) for i in range(37)], .009)
        q = f(s * .55)
        buckle(m, (q[0] + s * .004, q[1] + .003, q[2] + .008), .044, .042, (0, s * 31, 0), .0040)
    for i in range(6):  # laces cross over the shin
        y0, y1 = .160 + .021 * i, .181 + .021 * i
        for q in (-1, 1):
            m.now = rgb("#d2ab77")
            m.join(tube([round_(lerp(y0, y1, t), .0078 + .004 * sin(pi * t))(q * lerp(-.44, .44, t)) for t in (0, .25, .5, .75, 1)], .0026, 6), slot=CLOTH)
            m.now = GILT_
            m.join(torus(.0046, .0018, 12, 6), round_(y0, .0055)(q * .47), (90, q * 27, 0), slot=GOLD)
    part_ = Paint(); bow(part_, (0, 0, 0), .034, rgb("#d2ab77"), 5, 1.1)
    if part == "shaft": m.join(part_, add(round_(.288, .016)(0), (0, 0, 0)))
    if part == "shaft":
        if ankle:
            # Keep the welt against the foot. Shorten only above the instep
            # and taper the buckles, stitching and laces with the shaft.
            def lower(x, y, z):
                u = smoothstep(.100, .335, y)
                return (s * X + (x - s * X) * (1 - .15 * u),
                        y - .46 * max(0, y - .095), z * (1 - .19 * u))
            m.points = [lower(*p) for p in m.points]
        return m
    m = Paint(BROWN)
    def out(a, grow):
        """The outline of the sole at an angle: 0 is the toe."""
        c, q = sin(a), cos(a)
        wide = (.052 + .007 * q + grow) * (1 - .13 * exp(-((q + .15) / .35) ** 2))
        return s * (X + .004) + wide * (abs(c) ** .82) * (1 if c > 0 else -1), .055 + (.136 + grow) * (abs(q) ** .85) * (1 if q > 0 else -1)
    turn = [tau * k / 56 for k in range(56)]
    lift = lambda z: .010 * smoothstep(.13, .20, z)
    rows = []  # the upper: from the sole over the foot to the ankle
    for t, grow in ((0, .000), (.10, .003), (.25, .002), (.42, -.004), (.60, -.013), (.78, -.026), (.92, -.036), (1, -.040)):
        row = []
        for a in turn:
            x, z = out(a, grow)
            high = lerp(.158, .078, smoothstep(.040, .160, z))         # the toe is low, the ankle high
            y = .036 + lift(z) + (high - .036) * t ** .8
            back = smoothstep(.02, .9, t)
            crease = .0045 * sin(t * 26) * exp(-((z - .075) / .040) ** 2) * smoothstep(.3, .6, t)
            y += crease
            row.append((lerp(x, s * (X + .002) + (x - s * (X + .004)) * .94, back), y, lerp(z, -.004 + (z - .055) * lerp(.40, .62, smoothstep(.1, .19, z)) + .010, back * smoothstep(.12, 1, t))))
        rows.append(row)
    ids = cloth_grid(m, rows, slot=LEATHER, color=lambda t, u, p: mix(mix(BROWN, DARK, .55 * (1 - smoothstep(0, .25, t))), rgb("#3f241a"), .8 * smoothstep(.128, .136, p[2])), axis=lambda p: (s * X, .03, .055))
    m.now = BROWN
    c = m.point(mul(tuple(map(sum, zip(*(m.points[i] for i in ids[-1])))), 1 / 56))
    start = len(m.faces)
    for k in range(56): m.face((ids[-1][k], ids[-1][(k + 1) % 56], c), LEATHER, True)
    if m.normal(m.faces[start])[1] < 0:
        for i in range(start, len(m.faces)): m.faces[i] = m.faces[i][::-1]
    m.sure(start)
    m.now = GILT_
    for a in (-.75, -.45, -.15, .15, .45, .75):  # brass studs along the toe cap
        x, z = out(a, .001)
        m.join(fix(sphere(.0034, 8, 6)), (x, .056 + lift(z), z - .012), slot=GOLD)
    start, rows = len(m.faces), []
    for y, g in ((0, .002), (.002, .007), (.034, .011), (.042, .007), (.043, -.006)):
        row = []
        for a in turn:
            x, z = out(a, g)
            tread = .0035 * (int(a / tau * 56) % 2) if y < .025 else 0
            hollow = .022 * smoothstep(-.005, .012, z) * smoothstep(.062, .040, z) if y < .025 else 0  # the arch behind the ball of the foot
            row.append((x + (x - s * X) / .05 * tread, y + lift(z) + hollow, z))
        rows.append(row)
    ids = cloth_grid(m, rows, slot=LEATHER, color=lambda t, u, p: mix(DARK, rgb("#7a573f"), .5 * (t > .75)), axis=lambda p: (s * X, .015, .055))
    m.now = DARK
    c, start = m.point((s * X, .006, .055)), len(m.faces)
    for k in range(56): m.face((ids[0][k], ids[0][(k + 1) % 56], c), LEATHER, True)
    if m.normal(m.faces[start])[1] > 0:
        for i in range(start, len(m.faces)): m.faces[i] = m.faces[i][::-1]
    m.sure(start)
    return m


def palm(s):
    """The leather of a fingerless glove."""
    m, Y = Paint(BROWN), 1.283
    prof = ((.664, .027, .034), (.676, .026, .038), (.690, .0245, .0445), (.706, .023, .0465), (.722, .0215, .0465), (.727, .0195, .0445))
    rows = [[(s * (x + .004 * cos(a) ** 2), Y - .001 + y * abs(cos(a)) ** .75 * (1 if cos(a) > 0 else -1), z * abs(sin(a)) ** .85 * (1 if sin(a) > 0 else -1) + .001) for a in (tau * k / 48 for k in range(48))] for x, y, z in prof]
    cloth_grid(m, rows, slot=LEATHER, color=lambda t, u, p: mix(BROWN, rgb("#1c0d09"), .6 * (t > .9)), lining=DARK, thick=.0015, axis=lambda p: (p[0], Y, 0))
    return m


def thigh_pouch(s=1):
    """Two straps round the thigh and a case for playing cards."""
    m, X = Paint(DARK), .073
    for y, a_, b_ in ((.655, .083, .090), (.590, .079, .086)):
        loop = [(s * X + a_ * sin(a), y, .004 + b_ * cos(a)) for a in (tau * i / 44 for i in range(45))]
        m.now = BROWN
        strap(m, loop, lambda i, p: (p[0] - s * X, 0, p[2]), .024, .007, LEATHER, 10, .4, caps=False)
        for e in (-.008, .008): stitches(m, [(s * X + (x - s * X) * 1.055, y + e, z * 1.055) for x, y, z in loop], .009)
        buckle(m, (s * X - s * .012, y, .004 + b_ + .007), .036, .034, (0, 0, 0), .0034)
    case = Paint(rgb("#6b3f2a"))
    case.join(box(.030, .098, .066, .005, 3), slot=LEATHER)
    case.now = rgb("#4c2a1d")
    case.join(box(.034, .040, .070, .005, 3), (0, .033, 0), slot=LEATHER)
    for e in (-.026, .026): stitches(case, [(.0180, -.042, e), (.0180, .012, e)], .008)
    h = Paint(RED); h.join(heart_shape(.022, .002), slot=LEATHER)
    case.join(h, (.0175, .030, 0), (0, 90, 0))
    m.join(case, (s * (X + .100), .620, .010), (0, 0 if s > 0 else 180, 0))
    return m


GRIP = (-.715, -.036)  # where the handle passes under the right palm, from the wrist's height


def fist():
    """The right hand closed round the handle: four fingers with knuckles and nails, and the thumb laid over them."""
    m, Y = Paint(FAIR), 1.283
    cx, cy, R = GRIP[0], Y + GRIP[1], .0262
    for z, r, long in ((.030, .0098, 1.0), (.0105, .0102, 1.05), (-.0090, .0099, 1.0), (-.0275, .0088, .90)):
        path, radii = [], []
        for i in range(29):
            t = i / 28
            a = lerp(118, -138 * long, t) * pi / 180                   # over the top, outward, and back under
            bump = max(exp(-((t - k) / .050) ** 2) for k in (.17, .46, .74))
            square = 1 + .10 * bump                                    # the joints stand out from the curve
            rr = (R + r * .92) * square
            path.append((cx - rr * cos(a), cy + rr * sin(a), z + .004 * (1 - t) * (z / .03) + .0015 * sin(5 * t)))
            radii.append(r * lerp(1.12, .84, t) * (1 + .09 * bump) * (1 if t < .95 else .72))
        m.now = FAIR
        m.join(tube(path, radii, 14), slot=SKIN_)
        tip = path[-1]; m.join(fix(sphere(radii[-1], 14, 8)), tip, slot=SKIN_)
    # The thumb crosses in front of the first two fingers.
    thumb = curve([(-.664, Y - .012, .026), (-.680, Y - .034, .046), (-.700, Y - .062, .050), (-.722, Y - .080, .040), (-.744, Y - .076, .026)], 24)
    m.join(tube(thumb, [.0118 * (1.10 if i in (9, 10, 11) else 1) * lerp(1.12, .84, i / 24) * (1 if i < 23 else .75) for i in range(25)], 14), slot=SKIN_)
    m.join(fix(sphere(.0088, 14, 8)), thumb[-1], slot=SKIN_)
    # Knuckles and the back of the hand, under the leather of the glove.
    m.now = BROWN
    back = []
    for x, h, w in ((-.668, .0165, .034), (-.684, .0180, .040), (-.700, .0185, .043), (-.712, .0175, .044), (-.720, .0130, .043)):
        back.append([(x, Y - .004 + h * sin(a) ** .8 + .0022 * cos(a * 7) * (x < -.705) if 0 < a < pi else Y - .004, .001 + w * cos(a)) for a in (pi * k / 24 for k in range(25))])
    cloth_grid(m, back, False, slot=LEATHER, color=lambda t, u, p: mix(BROWN, rgb("#1c0d09"), .6 * (t > .9)), lining=DARK, thick=.0015, axis=lambda p: (p[0], Y - .02, 0))
    return m


def mirrored(m):
    m.points = [(-x, y, z) for x, y, z in m.points]
    m.faces = [f[::-1] for f in m.faces]
    return m


def bracer(s):
    m, Y = Paint(BROWN), 1.283
    prof = ((.560, .036, .040), (.572, .040, .044), (.585, .039, .043), (.625, .034, .037), (.655, .032, .034), (.668, .0335, .036), (.672, .031, .033))
    rows = [[(s * x, Y + (r + .002 * cos(2 * a)) * cos(a), z * sin(a)) for a in (tau * k / 36 for k in range(36))] for x, r, z in prof]
    cloth_grid(m, rows, slot=LEATHER, color=lambda t, u, p: mix(BROWN, DARK, .5 * (t > .93 or t < .1)), lining=DARK, thick=.002, axis=lambda p: (p[0], Y, 0))
    for x, r, z in ((.598, .0395, .0430), (.640, .0350, .0375)):
        m.now = DARK
        strap(m, [(s * x, Y + r * cos(a), z * sin(a)) for a in (tau * k / 28 for k in range(29))], lambda i, p: (0, p[1] - Y, p[2]), .014, .004, LEATHER, 8, .5, caps=False)
        part = Paint(); buckle(part, (0, 0, 0), .022, .020, (0, 0, 0), .0022)
        m.join(part, (s * x, Y + r + .003, .004), (-90, 90, 0))
    return m


# ---- The mallet ------------------------------------------------------------------------------------------
def mallet(*, splashed=False):
    """Its handle runs up along Y with the origin where the hand holds it. The barrel is pale tan and speckled like an egg, with painted hearts."""
    m = Paint(rgb("#8a5a38"))
    grip = [(0, -.20), (.0165, -.20), (.0165, .98), (0, .98)]
    m.join(lathe([(.0165, -.20), (.0160, .2), (.0165, .98)], 48, crease=60), slot=LEATHER)
    m.now = GILT_
    m.join(lathe([(0, -.268), (.010, -.267), (.018, -.263), (.0235, -.255), (.0255, -.243), (.0255, -.222), (.0290, -.219), (.0290, -.209), (.0235, -.206), (.0165, -.200)], 56, crease=40), slot=GOLD)
    for y0, y1 in ((-.13, .13), (.52, .66)):  # leather wound round the handle
        turns = 13 if y0 < 0 else 7
        m.now = rgb("#7d1a28")
        m.join(tube([(.0175 * sin(tau * turns * t), lerp(y0, y1, t), .0175 * cos(tau * turns * t)) for t in (i / (turns * 14) for i in range(turns * 14 + 1))], .0078, 8), slot=LEATHER)
        m.now = GILT_
        for y in (y0 - .012, y1 + .012): m.join(torus(.0205, .0055, 48, 10), (0, y, 0), slot=GOLD)
    # The barrel lies along X, at the end of the handle.
    H, L, tan = 1.00, .262, rgb("#e9d3a9")
    bulge = lambda x: .172 + .028 * (1 - (x / L) ** 2) if abs(x) < L else .172
    n, rows = 80, []
    xs = [-L, -L + .004] + [lerp(-L + .012, L - .012, i / 22) for i in range(23)] + [L - .004, L]
    for x in xs: rows.append([(x, H + (bulge(x) - (.010 if abs(x) >= L else .002 if abs(x) > L - .006 else 0)) * cos(a), (bulge(x) - (.010 if abs(x) >= L else .002 if abs(x) > L - .006 else 0)) * sin(a)) for a in (tau * k / n for k in range(n))])
    rng, start = random.Random(9), len(m.faces)
    grain = lambda t, u, p: mix(tan, rgb("#cfae7d"), clamp(.5 + 1.1 * noise(p[0] * 3, u * 60 * 1.0, 2, 5)) * .55)
    ids = cloth_grid(m, rows, slot=HAIR, color=grain, axis=lambda p: (p[0], H, 0))
    for s, row in ((-1, ids[0]), (1, ids[-1])):  # both faces, with rings like a tree
        start, prev = len(m.faces), row
        for q in (.86, .70, .52, .34, .17):
            r2 = []
            for k in range(n):
                a = tau * k / n
                m.now = mix(tan, rgb("#c79a63"), .75 if int(q * 100) % 2 == 0 else .25)
                r2.append(m.point((s * (L + .005 * (1 - q)), H + .162 * q * cos(a), .162 * q * sin(a))))
            for k in range(n): m.face((prev[k], prev[(k + 1) % n], r2[(k + 1) % n], r2[k]), HAIR, True)
            prev = r2
        c = m.point((s * (L + .006), H, 0))
        for k in range(n): m.face((prev[k], prev[(k + 1) % n], c), HAIR, True)
        if m.normal(m.faces[start])[0] * s < 0:
            for i in range(start, len(m.faces)): m.faces[i] = m.faces[i][::-1]
        m.sure(start)
        h = Paint(RED); h.join(heart_shape(.150, .006), slot=LEATHER)
        m.join(h, (s * (L + .009), H - .004, 0), (0, 90 * s, 0))
    skin = lambda a, x, lift: (x, H + (bulge(x) + lift) * cos(a), (bulge(x) + lift) * sin(a))
    for i in range(0 if splashed else 16):  # hearts painted round the barrel, in two rows
        x, a, r = (-.082, .082)[i % 2], tau * (i + .5) / 16, .030
        way = [tau * k / 40 for k in range(40)]
        part = Paint(); patch(part, (a, x), [(r * sin(w) ** 3 / bulge(x), r * (13 * cos(w) - 5 * cos(2 * w) - 2 * cos(3 * w) - cos(4 * w)) / 16) for w in way], RED, skin, .0014, 2, HAIR)
        p = part.points[-1]
        if dot(part.normal(part.faces[0]), (0, p[1] - H, p[2])) < 0: part.faces = [f[::-1] for f in part.faces]
        m.join(part)
    for i in range(34 if splashed else 0):  # splashes of the paint for the roses, each with drops around it
        x, a, r = rng.uniform(-L + .07, L - .07), rng.uniform(0, tau), rng.uniform(.007, .021)
        c = (rgb("#a51c2c"), rgb("#8c1626"), rgb("#b52a33"))[i % 3]
        spots = [(x, a, r, 1)] + [(x + r * q * cos(b), a + r * q * sin(b) / bulge(x), r * rng.uniform(.10, .26), 0) for q, b in ((rng.uniform(1.5, 2.8), rng.uniform(0, tau)) for _ in range(6))]
        for x1, a1, r1, big in spots:
            if abs(x1) > L - .055: continue
            part, k_ = Paint(), 30 if big else 12
            arms = [1 + (.16 * sin(tau * k / k_ * 2 + i) + .13 * sin(tau * k / k_ * 3 + 2.3 * i) + .75 * max(0, sin(tau * k / k_ + 1.7 * i)) ** 14 + .5 * max(0, sin(tau * k / k_ + 3.1 * i + 2)) ** 18 if big else 0) for k in range(k_)]
            patch(part, (a1, x1), [(r1 * arms[k] * cos(tau * k / k_) / bulge(x1), r1 * arms[k] * sin(tau * k / k_)) for k in range(k_)], c, skin, .0012, 2 if big else 1, HAIR)
            p = part.points[-1]
            if dot(part.normal(part.faces[0]), (0, p[1] - H, p[2])) < 0: part.faces = [f[::-1] for f in part.faces]
            m.join(part)
    for i in range(110):  # speckles, small and large
        x, a, r = rng.uniform(-L + .05, L - .05), rng.uniform(0, tau), .0016 + .0092 * rng.random() ** 4
        part = Paint()
        wob = [r * (1 + .16 * sin(tau * k / 14 * 2 + i) + .10 * sin(tau * k / 14 * 3 + 2 * i)) for k in range(14)]
        c = (rgb("#a03a34"), rgb("#b0714a"), rgb("#8c2430"))[i % 3] if splashed else (rgb("#c08a5c"), rgb("#a8744c"), rgb("#cf9f70"))[i % 3]
        patch(part, (a, x), [(wob[k] * cos(tau * k / 14) / bulge(x), wob[k] * sin(tau * k / 14)) for k in range(14)], c, skin, .0009, 1, HAIR)
        p = part.points[-1]
        if dot(part.normal(part.faces[0]), (0, p[1] - H, p[2])) < 0: part.faces = [f[::-1] for f in part.faces]
        m.join(part)
    for x in (-.212, .212):  # red bands with brass studs
        start = len(m.faces)
        rows = [[(x + dx, H + (bulge(x) + l) * cos(a), (bulge(x) + l) * sin(a)) for a in (tau * k / n for k in range(n))] for dx, l in ((-.026, .000), (-.024, .006), (-.014, .008), (.014, .008), (.024, .006), (.026, .000))]
        cloth_grid(m, rows, slot=LEATHER, color=lambda t, u, p: mix(rgb("#8c1a2a"), WINE, .6 * (t < .2 or t > .8)), axis=lambda p: (p[0], H, 0))
        for k in range(22):
            a = tau * k / 22
            m.now = GILT_
            m.join(fix(sphere(.0060, 10, 6)), (x, H + (bulge(x) + .008) * cos(a), (bulge(x) + .008) * sin(a)), slot=GOLD)
    m.now = GILT_
    m.join(lathe([(.0165, .745), (.030, .750), (.034, .765), (.030, .785), (.040, .800), (.058, .812), (.060, .824), (.050, .830)], 32, crease=50), slot=GOLD)
    m.join(lathe([(.050, 1.150), (.056, 1.158), (.040, 1.170), (.022, 1.180), (.014, 1.192), (0, 1.196)], 28, crease=50), slot=GOLD)
    return m


# ---- The whole figure --------------------------------------------------------------------------------------
def turn_of(u, v, u2, v2):
    """The axis and angle that bring two directions u, v to u2, v2."""
    def base(a, b):
        a = unit(a); b = unit(sub(b, mul(a, dot(a, b)))); return a, b, cross(a, b)
    A, B = base(u, v), base(u2, v2)
    R = [[sum(B[k][i] * A[k][j] for k in range(3)) for j in range(3)] for i in range(3)]
    c = clamp((R[0][0] + R[1][1] + R[2][2] - 1) / 2, -1, 1)
    angle = acos(c)
    axis = (R[2][1] - R[1][2], R[0][2] - R[2][0], R[1][0] - R[0][1])
    return unit(axis) if length(axis) > 1e-6 else (0, 1, 0), angle * 180 / pi, R


def set_head(part, m):
    """The hair a little fuller, and head, hair and ribbon at their final size and height."""
    if part in ("Hair", "Ribbon"): m.points = [(x * lerp(1.09, 1.03, smoothstep(1.62, 1.48, y)), y + .13 * max(0, y - 1.53), z * 1.03) for x, y, z in m.points]
    if part in ("Hair", "Ribbon"):  # a round crown
        w = 1.035 if part == "Ribbon" else 1
        m.points = [(x * (w if y < 1.68 else 1), y + .011 * max(0, 1 - (x * x + z * z) / .0095) * smoothstep(1.56, 1.63, y) + .020 * (part == "Ribbon") * smoothstep(1.66, 1.70, y) * smoothstep(.0, .0095, x * x + z * z), z) for x, y, z in m.points]
    if part == "Head": m.points = [(x, 1.470 - (1.470 - y) * 1.02 if 1.394 < y < 1.470 else y, z) for x, y, z in m.points]
    if part in ("Head", "Hair", "Ribbon"): m.points = [(x * HEAD, 1.396 + (y - 1.396) * HEAD + .004, (z + .008) * HEAD - .008) if y > 1.392 or part != "Head" else (x, y, z) for x, y, z in m.points]


PARTS = ("skin", "hair", "top", "bottom", "shoes")


# Point numbers in the body from character_add with build hero and detail high. They do not depend on its proportions.
BODY_HEAD = ((223, 231), (235, 250), (253, 265), (267, 550), (1196, 1264), (2103, 2110), (2118, 2127), (2132, 2145), (2147, 2432), (3085, 3158),
    (4231, 4245), (4247, 4247), (4249, 4249), (4260, 4281), (4283, 4283), (4288, 4288), (4290, 4315), (4317, 4889), (6186, 6326), (8401, 8401), (8405,
    8406), (8408, 8427), (8429, 8430), (8433, 8434), (8438, 8438), (8461, 8502), (8505, 8506), (8517, 8518), (8520, 8571), (8573, 8574), (8577, 9722),
    (12331, 12626), (16857, 16857), (16859, 16859), (16864, 16868), (16870, 16908), (16910, 16910), (16912, 16916), (16918, 16918), (16921, 16924),
    (16932, 16932), (16969, 16969), (16975, 17060), (17062, 17062), (17065, 17066), (17068, 17068), (17076, 17076), (17088, 17198), (17200, 17204),
    (17208, 19496), (24697, 25274), (30467, 30926))
BODY_WAIST = ((65, 156), (162, 164), (170, 170), (551, 556), (562, 562), (1265, 1270), (1276, 1276), (1971, 2050), (2433, 2438), (2443, 2450), (2455,
    2456), (3159, 3164), (3169, 3176), (3181, 3182), (3924, 3924), (3927, 3927), (3929, 3929), (3931, 3931), (3933, 3933), (3935, 3935), (3937, 3937),
    (3939, 3939), (3941, 3941), (3943, 3943), (3945, 3945), (3947, 3947), (3949, 3949), (3951, 3951), (3953, 4104), (4106, 4106), (4108, 4113), (4115,
    4115), (4117, 4118), (4890, 4901), (4911, 4913), (4915, 4916), (4918, 4918), (4920, 4920), (4922, 4922), (4924, 4924), (4936, 4936), (6327, 6337),
    (6339, 6339), (6348, 6351), (6353, 6354), (6356, 6356), (6358, 6358), (6360, 6360), (6372, 6372), (7875, 8194), (9723, 9743), (9745, 9746), (9764,
    9791), (9794, 9794), (9812, 9813), (9815, 9818), (12627, 12648), (12650, 12650), (12667, 12669), (12671, 12695), (12698, 12698), (12716, 12717),
    (12719, 12722), (15656, 15656), (15660, 15660), (15665, 15665), (15668, 15668), (15673, 15673), (15676, 15676), (15681, 15681), (15684, 15684),
    (15689, 15689), (15692, 15692), (15697, 15697), (15700, 15700), (15705, 15705), (15708, 15708), (15713, 15713), (15716, 15716), (15721, 15721),
    (15724, 15724), (15729, 15729), (15732, 15732), (15737, 15737), (15740, 15740), (15745, 15745), (15748, 15748), (15753, 15753), (15756, 15756),
    (15761, 15761), (15764, 15764), (15769, 15769), (15772, 15772), (15776, 15776), (15778, 16372), (16374, 16374), (16377, 16381), (16383, 16385),
    (16387, 16406), (16408, 16409), (16411, 16415), (16417, 16418), (16421, 16426), (19497, 19541), (19543, 19543), (19545, 19545), (19580, 19592),
    (19594, 19598), (19600, 19602), (19604, 19607), (19609, 19610), (19612, 19615), (19617, 19618), (19620, 19623), (19625, 19626), (19628, 19631),
    (19633, 19634), (19636, 19637), (19641, 19641), (19676, 19676), (19678, 19679), (19681, 19682), (19684, 19686), (19688, 19688), (25275, 25318),
    (25320, 25320), (25322, 25322), (25324, 25324), (25357, 25363), (25365, 25375), (25377, 25379), (25381, 25384), (25386, 25387), (25389, 25392),
    (25394, 25395), (25397, 25400), (25402, 25403), (25405, 25408), (25410, 25411), (25413, 25414), (25418, 25418), (25453, 25453), (25455, 25456),
    (25458, 25459), (25461, 25463), (25465, 25465))
BODY_HAND = ((1499, 1504), (1506, 1507), (1510, 1510), (1514, 1651), (3394, 3395), (3397, 3398), (3405, 3436), (3438, 3439), (3443, 3474), (3476,
    3512), (3519, 3550), (6795, 6795), (6798, 6806), (6821, 6881), (6883, 6883), (6886, 6888), (6890, 6890), (6892, 6956), (6958, 6959), (6961, 6962),
    (6964, 7031), (7033, 7033), (7036, 7036), (7038, 7038), (7040, 7104), (13561, 13561), (13565, 13566), (13568, 13570), (13573, 13574), (13577,
    13586), (13613, 13614), (13617, 13619), (13621, 13622), (13625, 13626), (13629, 13630), (13633, 13738), (13741, 13742), (13744, 13747), (13749,
    13750), (13753, 13754), (13757, 13758), (13761, 13890), (13893, 13894), (13897, 13899), (13901, 13902), (13905, 13906), (13908, 13911), (13913,
    14042), (14046, 14046), (14053, 14053), (14057, 14058), (14060, 14062), (14065, 14194), (27142, 27142), (27146, 27146), (27151, 27151), (27153,
    27154), (27158, 27162), (27164, 27164), (27166, 27170), (27172, 27172), (27174, 27178), (27182, 27194), (27248, 27248), (27251, 27256), (27258,
    27264), (27266, 27266), (27268, 27272), (27274, 27274), (27276, 27280), (27282, 27282), (27284, 27288), (27290, 27496), (27502, 27506), (27510,
    27519), (27521, 27521), (27523, 27526), (27531, 27534), (27537, 27542), (27546, 27798), (27804, 27808), (27811, 27813), (27815, 27819), (27821,
    27821), (27823, 27823), (27825, 27828), (27830, 27830), (27832, 28100), (28106, 28106), (28109, 28110), (28115, 28115), (28118, 28118), (28123,
    28123), (28125, 28126), (28131, 28134), (28137, 28142), (28146, 28398))
BODY_HAND_L = ((785, 790), (792, 793), (796, 796), (800, 937), (2668, 2669), (2671, 2672), (2679, 2710), (2712, 2713), (2717, 2748), (2750, 2786),
    (2793, 2824), (5357, 5357), (5360, 5360), (5362, 5369), (5384, 5445), (5448, 5449), (5451, 5451), (5453, 5454), (5456, 5520), (5522, 5524), (5526,
    5527), (5529, 5595), (5598, 5598), (5600, 5600), (5602, 5602), (5604, 5667), (10656, 10656), (10659, 10660), (10663, 10665), (10667, 10668),
    (10671, 10672), (10675, 10682), (10707, 10708), (10711, 10712), (10715, 10716), (10718, 10720), (10723, 10724), (10727, 10728), (10731, 10836),
    (10839, 10841), (10843, 10844), (10846, 10848), (10851, 10852), (10855, 10856), (10859, 10988), (10991, 10992), (10995, 10996), (10998, 11000),
    (11003, 11005), (11007, 11008), (11010, 11139), (11148, 11148), (11151, 11152), (11155, 11157), (11159, 11160), (11163, 11290), (21359, 21359),
    (21365, 21365), (21369, 21369), (21372, 21372), (21374, 21374), (21377, 21378), (21380, 21382), (21385, 21390), (21393, 21398), (21401, 21402),
    (21405, 21405), (21407, 21416), (21469, 21475), (21479, 21484), (21486, 21492), (21495, 21500), (21503, 21508), (21511, 21515), (21517, 21720),
    (21722, 21723), (21725, 21725), (21729, 21730), (21732, 21735), (21737, 21737), (21739, 21744), (21746, 21746), (21748, 21750), (21752, 21752),
    (21754, 21754), (21757, 21758), (21760, 21762), (21764, 21766), (21769, 21769), (21771, 22022), (22024, 22025), (22027, 22027), (22031, 22036),
    (22039, 22039), (22041, 22046), (22050, 22056), (22059, 22323), (22326, 22326), (22329, 22329), (22333, 22333), (22338, 22338), (22341, 22341),
    (22344, 22344), (22346, 22346), (22349, 22350), (22352, 22352), (22354, 22354), (22357, 22358), (22360, 22362), (22364, 22366), (22369, 22369),
    (22371, 22620))


def thrown(m):
    """A skirt that flies out sideways over spread legs and trails behind her."""
    out = []
    for x, y, z in m.points:
        t = clamp((.955 - y) / .55)
        r = sqrt(x * x + z * z) or 1
        side = abs(x) / r
        wave = sin(5 * atan2(x, z) + 4 * t)
        knee = exp(-((atan2(x, z) + .62) / .50) ** 2) * t             # over the bent right leg
        out.append((x * (1 + .50 * t * side) + .04 * t * t, y + (.17 * side ** 2 + .05) * t ** 1.5 + .030 * t * t * wave + .07 * knee, z * (1 + .16 * t) - .05 * t * t + .02 * t * t * wave + .13 * knee))
    m.points = out


def fitted(part, m, bent=False):
    """Clothes and hair on her own figure: a shorter torso, a slim waist, and shoulders that are not too broad."""
    low = lambda y: .8216 + (y - .8216) * .93 if y > .8216 else y
    out = lambda x: x + (LONG if x > 0 else -LONG) * clamp((abs(x) - .1165) / .5495)
    # A grown woman: a waist that is clearly narrower than ribs and hips, and a natural chest under the blouse.
    slim = lambda y: lerp(.86, .97, smoothstep(1.02, 1.20, y)) + .06 * smoothstep(.98, .91, y)
    def front(x, y, z):
        if z < 0: return z * .96
        return z * .96 + .016 * smoothstep(1.120, 1.185, y) * smoothstep(1.285, 1.205, y) * smoothstep(.125, .055, abs(x)) * smoothstep(.0, .06, z) - .006 * smoothstep(1.10, 1.05, y) * smoothstep(.97, 1.02, y)
    if part.startswith(("Head", "Hair", "Ribbon", "Braid")): f = lambda x, y, z: (x, y - SHORT - .004, z)
    elif part in ("Blouse", "Corset", "Straps"): f = lambda x, y, z: (x * slim(y), low(y), front(x, y, z))
    elif part.startswith(("Skirt", "Overskirt", "Belt")): f = lambda x, y, z: (x * lerp(1.0, .92, smoothstep(.85, .95, y)), low(y), z * .96)
    elif part.startswith("Sleeve"):
        def f(x, y, z):  # with a bent arm the frill lies closer to it
            t = smoothstep(.405, .455, abs(x)) if bent else 0
            k = .84 * lerp(1, .60, t)
            return out(x) - (.030 * t if x > 0 else -.030 * t), 1.283 + (y - 1.283) * k + ARM, z * k
    elif part.startswith(("Bracer", "Glove", "Fist")): f = lambda x, y, z: (x + (LONG if x > 0 else -LONG) * (.88 if part.startswith("Bracer") else 1), y + ARM, z)
    elif part.startswith("Boot"):
        def f(x, y, z):
            c = .073 if x > 0 else -.073
            return c + (x - c) * lerp(.92, .82, smoothstep(.05, .14, y)), y * lerp(1, 1.12, smoothstep(.08, .20, y)), z * lerp(1, .90, smoothstep(.05, .14, y))
    elif part == "Thigh Pouch": f = lambda x, y, z: (x, y - .050, z)
    else: return
    m.points = [f(*p) for p in m.points]


def tint_hair(m, colors, start=0):
    """Remap the modeled highlights without dyeing the bows or their ties."""
    light, dark, gleam = colors
    touched = {i for face, slot in zip(m.faces, m.slots) if slot == HAIR for i in face if i >= start}
    for i in touched:
        green = m.colors[i][1]
        m.colors[i] = (mix(dark, light, smoothstep(HONEY[1], BLOND[1], green)) if green <= BLOND[1]
                       else mix(light, gleam, smoothstep(BLOND[1], PALE[1], green)))


def fighter(s, name="Hammer Alice", moves=("idle",), swinging=False, two_hands=False, body=None, places=None,
            braid_path=lambda line: line, fit_skirt=lambda m, tier: m, hair_colors=(BLOND, HONEY, PALE),
            tailor=None, determined=False, bind_piece=None, make_train=overskirt, make_belt=belt, relaxed_braids=False):
    """Add her, facing +Z with her feet on the ground at the origin. A body with hands of its own comes with the points of its head, waist and chest."""
    s.tool("character_add", name=name, moves=list(moves), blinks=False, expressions=False, **BODY, **(body or {}))
    head_points, waist_points, chest_points = places or (BODY_HEAD, BODY_WAIST, ())
    # Her own head and closed hand replace those of the body, which fold away inside them. Every point stays, and so do the weights.
    for ranges, pivot in ((head_points, (0, 1.366 + LEG - SHORT, -.014)), *(((BODY_HAND, (-.668 - LONG, 1.283 + LEG + ARM, 0)),) if not places else ()), *(((BODY_HAND_L, (.668 + LONG, 1.283 + LEG + ARM, 0)),) if two_hands and not places else ())):
        s.tool("mesh_proportional_transform", object=name, vertexIDs=[i for a, b in ranges for i in range(a, b + 1)], center=list(pivot), scale=[.22, .22, .22], radius=.0001)
    # The body under the corset is slimmer too, so that it never comes through.
    s.tool("mesh_proportional_transform", object=name, vertexIDs=[i for a, b in waist_points for i in range(a, b + 1)], center=[0, .995 + LEG, .002], scale=[.80, 1, .84], radius=.05)
    if chest_points: s.tool("mesh_proportional_transform", object=name, vertexIDs=[i for a, b in chest_points for i in range(a, b + 1)], center=[0, 1.24 + LEG, -.01], scale=[.93, 1, .82], radius=.0001)
    # The layered dress is a separate mesh. The underlying legs use the same
    # skin as the arms all the way from the hem to the boot shafts.
    for slot, part in enumerate(PARTS):
        if part == "bottom": part = "skin"
        s.tool("material_assign", object=name, material=f"Anime Body {part}", slot=slot)
    s.tool("rig_animate", skeleton=f"{name} Rig", clip="At Rest", keys=[{"frame": 0, "moves": [{"bone": "Hips", "axis": [0, 1, 0], "degrees": .001}]}])
    n = lambda part: f"{name} {part}"
    for part, m, bone in (("Head", head("focused" if two_hands else "defiant", alice=True, determined=determined), "Head"), ("Hair", hair(), "Head"), ("Ribbon", big_bow(), "Head"), ("Blouse", blouse(), "Chest"), ("Corset", corset(), "Spine"), ("Straps", shoulder_straps(), "Chest"),
                          *((f"Skirt {k + 1}", fit_skirt(skirt(k), k), "Hips") for k in range(4)), ("Overskirt", make_train(bool(places)), "Hips"), ("Belt", make_belt(), "Hips"), *((f"Braid {q}", braid(k, braid_path(FLYING if two_hands else BEHIND) if k > 0 else FALLING if two_hands else BRAID, relaxed=relaxed_braids), "Head" if two_hands else "Chest") for k, q in ((1, "L"), (-1, "R"))),
                          ("Sleeve L", sleeve(1), "Upper Arm.L"), ("Sleeve R", sleeve(-1), "Upper Arm.R"), ("Bracer L", bracer(1), "Forearm.L"), ("Bracer R", bracer(-1), "Forearm.R"), *((("Glove L", palm(1), "Hand.L"), ("Glove R", palm(-1), "Hand.R"), ("Fist", fist(), "Hand.R")) if not places else ()), *((("Fist L", mirrored(fist()), "Hand.L"),) if two_hands and not places else ()), ("Thigh Pouch", thigh_pouch(), "Thigh.L"), ("Boot L", boots(1, "shaft", ankle=True), "Shin.L"), ("Boot R", boots(-1, "shaft", ankle=True), "Shin.R"), ("Sole L", boots(1, "sole"), "Foot.L"), ("Sole R", boots(-1, "sole"), "Foot.R")):
        if places and part == "Blouse": m.points = [(x, y, z - .030 * smoothstep(1.322, 1.346, y) * smoothstep(.020, -.040, z)) for x, y, z in m.points]  # the collar goes round the back of her neck
        if part == "Hair" or part.startswith("Braid"):
            tint_hair(m, hair_colors)
        if tailor: tailor(part, m)
        set_head(part, m)
        if two_hands and part.startswith(("Skirt", "Overskirt")): thrown(m)
        fitted(part, m, bent=two_hands)
        if not bone.startswith(("Shin", "Foot")): m.points = [(x, y + LEG, z) for x, y, z in m.points]
        piece(s, n(part), m, sure=part == "Head", bend=.9 if part.startswith(("Sleeve", "Braid")) else .3)
        if bind_piece and bind_piece(s, name, part): continue
        if swinging and part.startswith(("Skirt", "Overskirt")):
            wear(s, name, n(part))
            swing(s, name, n(part), .90, .44, follow=.62, wide=.30)
        elif two_hands and part == "Sleeve L":  # its seam stays at the chest, the rest goes with the arm that crosses it
            wear(s, name, n(part))
            points, y = s.shapes[n(part)][0], 1.283 + LEG + ARM
            s.calls.append(("rig_weight_tool", dict(object=n(part), tool="gradient", bone="Upper Arm.L", start=[.175, y, 0], end=[.075, y, 0], vertexIDs=list(range(1, len(points) + 1)))))
        else: hold(s, name, bone, n(part))
    return name


KNUCKLES, WRIST = (GRIP[0] - LONG, 1.283 + LEG + ARM + GRIP[1], .004), (-.666 - LONG, 1.283 + LEG + ARM, 0)


def grab(at, along, reach, side=-1):
    """Moves for a closed hand on the handle: at is the middle of the hand, along runs up the handle, reach is where the fist points."""
    flip = lambda p: (p[0] * -side, p[1], p[2])
    axis, angle, R = turn_of((0, 0, 1), (side, 0, 0), along, reach)
    local = sub(flip(KNUCKLES), flip(WRIST))
    goal = sub(at, tuple(sum(R[i][j] * local[j] for j in range(3)) for i in range(3)))
    bone = "Hand.R" if side < 0 else "Hand.L"
    return [{"bone": bone, "offset": list(sub(goal, flip(WRIST)))}, {"bone": bone, "flat": True, "axis": list(axis), "degrees": angle}]


def turns(bone, x=0, y=0, z=0):
    return [{"bone": bone, "axis": a, "degrees": d} for a, d in (([0, 1, 0], y), ([0, 0, 1], z), ([1, 0, 0], x)) if d]


def elbows(s, name, right, left):
    """Points that the elbows turn to."""
    for q, at in (("R", right), ("L", left)):
        s.tool("rig_add_ik", skeleton=f"{name} Rig", endEffectorJoint=f"Hand.{q}", targetObject=f"Hand IK.{q} Goal", polePosition=list(at))


def take_mallet(s, name, *, splashed=False, mesh=None):
    piece(s, f"{name} Mallet", mesh if mesh is not None else mallet(splashed=splashed), KNUCKLES, (90, 0, 0))
    hold(s, name, "Hand.R", f"{name} Mallet")


def stand(s, name="Hammer Alice", clip="Hammer Stand", long=96, across=None):
    """The straight handle lies across her shoulders behind the neck, the right hand holds it, the left rests on the belt, and she breathes."""
    take_mallet(s, name)
    grip, nape = across or ((-.315, 1.418 + LEG, .045), (.02, 1.452 + LEG, -.100))
    d = unit(sub(nape, grip))
    laxis, lang, L = turn_of((1, 0, 0), (0, -1, 0), unit((-.50, -.42, .76)), unit((-.84, .02, -.54)))
    keys = []
    for k in range(0, long, 12):
        b = sin(tau * k / long)
        # Her weight is on the right leg: that hip is up, the shoulders tilt against it, and the left leg stands free.
        moves = [{"bone": "Hips", "offset": [-.050, -.026 + .003 * b, .010]}, *turns("Hips", 0, 16, -9), *turns("Spine", 0, -8, 9), *turns("Chest", -4 - b, -10, 6), *turns("Head", 5 + .8 * b, 4, -11),
                 {"bone": "Foot.L", "offset": [.150, 0, .120]}, *[{"bone": "Foot.L", "flat": True, "axis": [0, 1, 0], "degrees": 30}],
                 {"bone": "Foot.R", "offset": [-.070, 0, -.040]}, {"bone": "Foot.R", "flat": True, "axis": [0, 1, 0], "degrees": -16},
                 *grab(add(grip, (0, .003 * b, 0)), d, (.10, .80, .50)),
                 {"bone": "Hand.L", "offset": list(sub((.128, .930 + LEG + ARM, .050), (-WRIST[0], WRIST[1], 0)))}, {"bone": "Hand.L", "flat": True, "axis": list(laxis), "degrees": lang}]
        for bone, deg in (("Fingers.L", -40), ("Fingertips.L", -48)): moves.append({"bone": bone, "axis": [sum(L[i][j] * (0, 0, 1)[j] for j in range(3)) for i in range(3)], "degrees": deg})
        keys.append({"frame": k, "moves": moves})
    elbows(s, name, (-.36, .35, -.10), (.80, .60, -.55))
    s.tool("rig_animate", skeleton=f"{name} Rig", clip=clip, keys=keys, loopFrame=long)


def wind_up(s, name="Hammer Alice", clip="Hammer Wind Up", *, splashed=False):
    """Low and wide, turned away from the blow to come, with both hands on the raised mallet. Needs two_hands."""
    take_mallet(s, name, splashed=splashed)
    d = unit((.36, .76, -.54))                                  # from the lower hand up to the barrel
    right = (-.175, 1.405 + LEG + ARM - .16, .250)
    left = sub(right, mul(d, .125))
    moves = [{"bone": "Hips", "offset": [.020, -.235, 0]}, *turns("Hips", 6, -22, 4), *turns("Spine", 8, -16, -8), *turns("Chest", 6, -22, -8), *turns("Head", 9, 50, 9),
             {"bone": "Foot.L", "offset": [.400, 0, .150]}, {"bone": "Foot.L", "flat": True, "axis": [0, 1, 0], "degrees": 38},
             {"bone": "Foot.R", "offset": [-.430, 0, -.060]}, {"bone": "Foot.R", "flat": True, "axis": [0, 1, 0], "degrees": -48},
             *grab(right, d, (-.70, .30, .40)), *grab(left, d, (-.85, .10, .30), 1)]
    elbows(s, name, (-1.0, .95, -.30), (.05, .70, 1.0))
    s.tool("rig_animate", skeleton=f"{name} Rig", clip=clip, keys=[{"frame": 0, "moves": moves}])
