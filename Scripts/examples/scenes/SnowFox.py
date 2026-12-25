"""A red fox in deep fresh snow at first light. Real fur: tufts grown on a smooth body by geometry nodes."""
import random
import tempfile
import math
from math import tan
from pathlib import Path
from kit import *
from scenes.parts_snowfox import *

HEADING, HEAD_TURN, HEAD_TILT = -39.0, -20.0, -5.0
HEAD = 1.2
SNOW = .021                      # how deep the paws press in
FOX = (.022, -SNOW, 0.0)         # where the fox stands
NECK = (.322, .412, .006)        # middle of the skull, in the fox's own space
TAIL = (-.262, .338, .0)         # root of the tail
ORANGE, DARK, WHITE, BLACK = (.64, .262, .088), (.36, .122, .038), (.95, .90, .82), (.014, .011, .010)


def rounded(path, n=4):
    """The same path with a smooth curve through its points."""
    out = []
    for i in range(len(path) - 1):
        a, b, c, d = (path[clamp(i + k, 0, len(path) - 1)] for k in (-1, 0, 1, 2))
        for j in range(n):
            t = j / n
            w = (-.5 * t + t * t - .5 * t ** 3, 1 - 2.5 * t * t + 1.5 * t ** 3, .5 * t + 2 * t * t - 1.5 * t ** 3, -.5 * t * t + .5 * t ** 3)
            out.append((tuple(sum(q * p[0][k] for q, p in zip(w, (a, b, c, d))) for k in range(3)), sum(q * p[1] for q, p in zip(w, (a, b, c, d)))))
    return out + [path[-1]]


def smooth_limb(path, n=8):
    """One slim, smooth limb along a curve. Blended cones would swell at every joint."""
    path = rounded(path, n)
    pieces = [cone(a, b, max(ra, .001), max(rb, .001)) for (a, ra), (b, rb) in zip(path, path[1:])]
    return lambda p: min(f(p) for f in pieces)


def curve(table, x):
    """Values between the rows of a table (x, values...), as one smooth curve."""
    k = 0
    while k < len(table) - 2 and x > table[k + 1][0]: k += 1
    a, b = table[k], table[k + 1]
    before, after = table[max(0, k - 1)], table[min(len(table) - 1, k + 2)]
    h = b[0] - a[0]
    t = clamp((x - a[0]) / h)
    out = []
    for i in range(1, len(a)):
        m0, m1 = (b[i] - before[i]) / (b[0] - before[0]) * h, (after[i] - a[i]) / (after[0] - a[0]) * h
        out.append((2 * t ** 3 - 3 * t * t + 1) * a[i] + (t ** 3 - 2 * t * t + t) * m0 + (3 * t * t - 2 * t ** 3) * b[i] + (t ** 3 - t * t) * m1)
    return out


# ---- The body --------------------------------------------------------------
# A walk, seen in the moment when the near foreleg swings forward. The feet come down in the order far hind, far fore,
# near hind, near fore. So the near hind paw has just landed under the belly, the far foreleg carries upright, and the
# far hind leg pushes off behind.
# Joints of each leg: shoulder, elbow, wrist, knuckles; hip, knee, hock, knuckles. The near side comes first.
def bent(a, c, upper, lower, way, z):
    """The joint between two bones of known length. `way` is 1 if it points forward, -1 if backward."""
    d = sub(c, a)
    l = min(hypot(d[0], d[1]), (upper + lower) * .999)
    along = (l * l + upper * upper - lower * lower) / (2 * l)
    off = sqrt(max(0, upper * upper - along * along)) * way
    x, y = d[0] / l, d[1] / l
    return (a[0] + x * along - y * off, a[1] + y * along + x * off, z)


def fore_leg(shoulder, wrist, paw, z): return shoulder, bent(shoulder, wrist, .084, .126, -1, z), wrist, paw
def hind_leg(hip, hock, paw, z): return hip, bent(hip, hock, .118, .140, 1, z), hock, paw


FORE = [((.198, .294, .034), (.158, .240, .040), (.266, .176, .043), (.252, .112, .042)),       # lifted, the wrist gently curled
        fore_leg((.180, .284, -.034), (.133, .082, -.034), (.138, .020, -.034), -.042)]
HIND = [hind_leg((-.196, .322, .034), (-.158, .130, .040), (-.112, .018, .040), .050),
        hind_leg((-.208, .322, -.034), (-.354, .142, -.036), (-.338, .024, -.036), -.046)]
TOES = [(FORE[0][3], (-.42, -.90)), (FORE[1][3], (1, -.05)), (HIND[0][3], (1, -.05)), (HIND[1][3], (1, -.25))]


def shorten(p):
    """The trunk was modeled a little long: everything behind the shoulders moves forward, the hind legs and the tail with it."""
    return p[0] + .034 * smoothstep(.12, -.14, p[0]), p[1], p[2]


def toe_places(paw, way):
    """The four toes of a paw: middles, and the direction in which they point."""
    d = unit((way[0], way[1], 0))
    up = (-d[1], d[0], 0)
    return [(add(paw, add(add(mul(d, reach), mul(up, -.0045)), (0, 0, z))), d) for z, reach in ((-.0138, .019), (-.0050, .0272), (.0050, .0272), (.0138, .019))]


def trunk_and_legs():
    # The trunk: a deep, narrow chest, a drawn-in waist, and a level back that slopes only over the croup.
    parts = [(egg((.108, .305, 0), (.102, .081, .049), 12), 0), (egg((.010, .315, 0), (.110, .064, .050), 9), .05),
             (egg((-.095, .324, 0), (.110, .052, .042), 4), .05), (egg((-.198, .319, 0), (.074, .054, .043), 22), .045),
             (cone((-.178, .343, 0), (.120, .361, 0), .024, .026), .035), (egg((.150, .302, 0), (.050, .062, .036), 28), .05),
             (cone((.110, .330, 0), (.200, .362, 0), .064, .054), .055), (cone((.200, .362, 0), (.292, .392, .003), .054, .044), .04),
             (cone((.170, .310, 0), (.268, .360, .002), .042, .036), .045)]                      # the throat runs into the chest in one line
    for shoulder, elbow, wrist, paw in FORE:
        s = 1 if shoulder[2] > 0 else -1
        blade, arm = (.128, .358, .026 * s), mix(shoulder, elbow, .4)
        parts += [(cone(blade, shoulder, .024, .023), .04), (egg((arm[0] - .012, arm[1] + .014, .034 * s), (.048, .040, .020), 40), .04),
                  (cone(shoulder, elbow, .023, .0165), .04),
                  (smooth_limb([(mix(shoulder, elbow, .75), .0175), (elbow, .0168), (mix(elbow, wrist, .33), .0152), (mix(elbow, wrist, .68), .0122),
                                (wrist, .0112), (mix(wrist, paw, .5), .0104), (paw, .0106)]), .022)]
    for hip, knee, hock, paw in HIND:
        s = 1 if hip[2] > 0 else -1
        thigh = mix(hip, knee, .5)
        lie = atan2(knee[1] - hip[1], knee[0] - hip[0]) * 180 / pi
        parts += [(egg((thigh[0] - .014, thigh[1] + .004, .035 * s), (.078, .047, .026), lie), .035),
                  (cone((-.236, .322, .026 * s), mix(knee, hock, .30), .022, .014), .035),           # the back of the thigh
                  (smooth_limb([(mix(hip, knee, .35), .040), (mix(hip, knee, .72), .0300), (add(mix(knee, hock, .08), (-.004, .002, 0)), .0225), (mix(knee, hock, .38), .0182),
                                (mix(knee, hock, .72), .0128), (hock, .0112), (mix(hock, paw, .5), .0106), (paw, .0106)]), .030),
                  (cone(mix(knee, hock, .66), add(hock, (-.008, .005, 0)), .0062, .0066), .010)]       # the tendon above the heel
    for paw, way in TOES:
        d = unit((way[0], way[1], 0))
        turn = atan2(d[1], d[0]) * 180 / pi
        parts.append((egg(add(paw, mul(d, .007)), (.0212, .0126, .0168), turn), .010))
        for p, _ in toe_places(paw, way): parts.append((egg(p, (.0132, .0094, .0067), turn), .0035))
    return joined(parts)


def into_head(p): return mul(rotate(rotate(sub(p, NECK), (0, -HEAD_TURN, 0)), (0, 0, -HEAD_TILT)), 1 / HEAD)
def out_of_head(p): return add(NECK, rotate(rotate(mul(p, HEAD), (0, 0, HEAD_TILT)), (0, HEAD_TURN, 0)))


def whole_fox():
    """Trunk and head as one skin, in the fox's space, so that the neck flows into the cheeks. The body and the head are
    cut from it separately."""
    trunk, head = trunk_and_legs(), whole_head()
    def f(p):
        a = trunk(p)
        if p[0] < .03: return a
        return blend(a, head(into_head(p)) * HEAD, .032)
    return f


def body_field(): return whole_fox()


def bone(p, a, b):
    d = sub(b, a)
    q = clamp(dot(sub(p, a), d) / dot(d, d))
    return length(sub(p, add(a, mul(d, q)))), unit(d)


def leg_place(p):
    """The nearest leg bone: distance, way down the leg (0 to 3), direction, foreleg?, and front (1) or back (-1) of it."""
    best = (1e9, 0, (0, -1, 0), True, 0)
    for group in (FORE, HIND):
        joints = group[0 if p[2] > 0 else 1]
        for k, (u, v) in enumerate(zip(joints, joints[1:])):
            gap, way = bone(p, u, v)
            t = clamp(dot(sub(p, u), way) / length(sub(v, u)))
            if gap < best[0]:
                off = sub(p, add(u, mul(way, t * length(sub(v, u)))))
                best = (gap, k + t, way, group is FORE, off)
    gap, down, way, fore, off = best
    front = unit((-way[1], way[0], 0))
    return gap, down, way, fore, dot(unit(off), front) if off else 0


def flick(p, k, seed):
    """An even random number for each place, for single hairs that differ from their neighbors."""
    v = sin(p[0] * 9137.1 * k + p[1] * 7411.7 * k + p[2] * 5231.3 * k + seed * 12.9898) * 43758.5453
    return v - floor(v)


HEAD_BEGINS = -.046              # in the head's own space: the coat of the body ends here, and the head's begins
BIB_POINT = .262                 # height of the point in which the white throat ends


def throat_white(p, n):
    """White from the chin down the throat, narrower and narrower, to a soft point on the chest. It lies on the skin like all fur."""
    x, y, z = p
    if x < .13: return 0
    wide = .040 * sqrt(clamp((y - BIB_POINT) / .085)) + .006 * noise(x * 55, y * 55, z * 55, 6)
    return smoothstep(.010, -.010, abs(z) - wide) * smoothstep(BIB_POINT - .004, BIB_POINT + .012, y) * smoothstep(-.10, .30, dot(n, (.72, -.69, 0)))


def body_look(p, n):
    if p[1] < .003 or (p[0] > .2 and p[1] > .26 and into_head(p)[0] > HEAD_BEGINS): return None
    x, y, z = p
    side = 1 if z > 0 else -1
    gap, down, way, fore, front_ = leg_place(p)
    n1, n2 = noise(x * 28, y * 28, z * 28 + 40, 3), noise(x * 60, y * 60, z * 60, 5)
    leg = smoothstep(.262, .222, y) * smoothstep(.95 if fore else 1.10, 1.35 if fore else 1.55, down) * smoothstep(.055, .035, gap)      # 1 on the slim part of a leg
    limb = max(leg, smoothstep(.29, .22, y) * smoothstep(.45, 1.0, down) * smoothstep(.075, .045, gap))
    thigh = 0 if fore else smoothstep(.37, .28, y) * smoothstep(-.05, -.13, x) * (1 - leg)
    arm = smoothstep(.34, .26, y) * smoothstep(.03, .08, x) * smoothstep(.20, .16, x) * (1 - leg) if fore else 0
    neck = smoothstep(.13, .23, x) * smoothstep(.27, .33, y)
    front = smoothstep(.15, .60, n[0]) * smoothstep(.12, .17, x) * smoothstep(.215, .245, y) * (1 - leg)
    belly = smoothstep(-.45, -.85, n[1]) * (1 - limb) * smoothstep(.17, .11, x) * smoothstep(-.18, -.12, x)
    # Which way the hair lies: back along the body, down over shoulder and thigh, along the bone on the legs.
    flow = (-1, -.16 - .42 * smoothstep(.33, .24, y), 0)
    flow = mix(flow, (-.86, -.50, side * .06), neck)
    flow = mix(flow, (-.62, -.80, side * .12), front)
    flow = mix(flow, (-.62, -.85, 0), max(thigh, arm) * .8)
    flow = mix(flow, (-1, -.05, 0), belly)
    flow = mix(flow, (way[0] - .06, way[1], way[2]), max(leg, limb * .7))
    # The height above the skin is planned in body_fur. A hair stands as high as its length times the sine of its lift.
    lift = lerp(15, 19, max(neck, front))
    size = body_fur(p, n) / (LONG[1] * sin(lift * pi / 180)) * .92
    behind = smoothstep(-.35, -.85, front_)
    fine = lerp(.44, .27, smoothstep(1.1, 2.2, down)) + (.16 * smoothstep(2.3, 1.2, down) + .04) * behind
    lift, size = lerp(lift, 11 + 5 * behind, leg), lerp(min(1.95, size), fine, leg)
    if leg < .5: size = max(size, .62)                                                     # long enough for the long tufts
    lift = lerp(lift, 12, smoothstep(.14, .22, x) * smoothstep(.25, .70, n[1]))
    size = lerp(size, min(size, .86), smoothstep(.14, .22, x) * smoothstep(.25, .70, n[1]))          # calm at the nape, where the head's short coat begins
    size *= 1 + .14 * n1
    # Colors: warm red, darker along the back, a pale belly, a few gray hairs at the hips.
    any_, more = flick(p, 1, 1), flick(p, 1, 2)
    white = throat_white(p, n)
    inner = smoothstep(.0, -.6, n[2] * side) * limb * smoothstep(1.7, 1.1, down) * .14
    white = max(white, .72 * belly * smoothstep(.060, .030, abs(z)), inner)
    back = smoothstep(.35, .92, n[1]) * smoothstep(.30, .35, y) * (1 - .35 * neck)
    gray = smoothstep(-.10, -.18, x) * smoothstep(.24, .31, y) * (1 - limb) * smoothstep(.62, .80, more)
    pale = .05 * more + .10 * smoothstep(.31, .24, y) * more * (1 - limb) + .26 * gray
    black = .05 * any_ + back * (.17 + .24 * smoothstep(.45, 1, any_)) + .12 * gray
    coat = 1 - white
    white, black = max(white, pale * coat), min(.50, black) * coat
    # Black stockings: they begin high at the front of the leg, and fade softly into the red.
    edge = down + .16 * front_ + .08 * n2 + .60 * (any_ - .5)
    socks = smoothstep(.80, 1.85, edge) if fore else smoothstep(1.12, 2.22, edge)
    socks *= smoothstep(.055, .035, gap) * smoothstep(.255, .185, y)
    black = max(black, .98 * socks)
    white *= 1 - socks
    kind = 0 if size > .60 else 1
    far = .55 if n[2] < -.2 and z < 0 and leg < .5 else 1             # less fur where the picture never looks
    dense = (1.05 + .45 * max(front, neck * .6) + .35 * max(belly, thigh, arm)) if kind == 0 else lerp(2.3, 3.2, leg)
    if n[2] * side < 0 and y < .32: dense *= 1.9                         # the inner sides of the far legs can be seen
    return lay(flow, n, lift), size, white, black, dense * far, kind


# ---- The tail --------------------------------------------------------------
# From a narrow root in a gentle S, low behind the fox. Each point has the thickness of the skin and the height of the fur.
TAIL_LINE = [((.030, .004, 0), (.019, .010)), ((-.037, -.006, .0), (.0175, .013)), ((-.100, -.040, .003), (.023, .018)), ((-.167, -.091, .008), (.032, .025)),
             ((-.229, -.132, .014), (.040, .031)), ((-.286, -.153, .021), (.041, .033)), ((-.336, -.159, .027), (.030, .032)), ((-.378, -.156, .033), (.017, .025)), ((-.414, -.150, .038), (.008, .014)), ((-.442, -.144, .041), (.003, .005))]
TAIL_PATH = rounded([(p, r) for p, (r, _) in TAIL_LINE], 5)
TAIL_FULL = rounded([(p, r + h) for p, (r, h) in TAIL_LINE], 7)


def tail_field():
    return joined([(cone(a, b, ra, rb), .012) for (a, ra), (b, rb) in zip(TAIL_PATH, TAIL_PATH[1:])])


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
    lift = lerp(17, 22, smoothstep(.1, .5, t)) * (1 - .45 * smoothstep(.80, 1, t))          # at the end the hair runs together into a soft point
    size = min(2.05, tail_fur(p, n) / (LONG[1] * sin(lift * pi / 180)) * .92)
    size = lerp(size, 1.20, smoothstep(.80, 1, t)) * (1 + .16 * noise(p[0] * 30, p[1] * 30, p[2] * 30, 8))
    white = smoothstep(.61, .73, t + .035 * noise(p[0] * 50, p[1] * 50, p[2] * 50, 4))
    any_, more = flick(p, 1, 3), flick(p, 1, 4)
    dark = smoothstep(.10, .45, t) * (1 - white) * (.55 + .45 * smoothstep(-.3, .7, n[1]))
    black = (.05 + .36 * smoothstep(.45, 1, any_)) * dark
    pale = .14 * more * smoothstep(-.10, .30, t) * (1 - white)
    return lay(d, n, lift), max(.62, size), max(white, pale), black, (1.15 if n[2] > -.3 else .7) * lerp(1, 1.5, smoothstep(.75, 1, t)), 0


# ---- The head. Its middle is the skull, the nose points along +X -----------
EYE_OUT = unit((.77, .16, .62))
NOSE = (.1210, -.0130, 0)


# The head as one wedge: (place from back to front, top, middle, bottom, half width at the middle).
WEDGE = [(-.092, -.0060, -.0150, -.0240, .0120), (-.068, .0125, -.0120, -.0340, .0290), (-.044, .0245, -.0110, -.0410, .0375), (-.018, .0305, -.0110, -.0420, .0410), (.004, .0298, -.0105, -.0400, .0385),
         (.022, .0260, -.0100, -.0378, .0325), (.037, .0195, -.0100, -.0358, .0258), (.052, .0092, -.0105, -.0340, .0202), (.068, .0036, -.0115, -.0320, .0166),
         (.086, .0008, -.0125, -.0298, .0140), (.103, -.0014, -.0135, -.0280, .0120), (.114, -.0040, -.0142, -.0265, .0096), (.1205, -.0085, -.0145, -.0230, .0056)]


def mouth_line(x): return lerp(-.0205, -.0250, smoothstep(.112, .050, x)) + .0035 * smoothstep(.056, .036, x)      # it ends in a small smile


def wedge(p):
    x, y, z = p
    top, mid, low, half = curve(WEDGE, x)
    if x > .036: half *= 1 - .16 * smoothstep(mouth_line(x) + .0012, mouth_line(x) - .0016, y) * smoothstep(.036, .050, x)      # the lower jaw is narrower
    up = (y - mid) / (top - mid if y > mid else mid - low)
    e = lerp(2.0, 2.4, smoothstep(.02, .07, x))
    return ((abs(z) / half) ** e + abs(up) ** e) ** (1 / e) - 1


def whole_head():
    cheeks = [cone((.008, -.012, s * .031), (-.036, -.036, s * .051), .013, .0070) for s in (1, -1)]      # the ruff begins here: back and down from the cheekbones
    brows = [egg((.027, .0160, s * .0165), (.018, .0055, .0095), -24) for s in (1, -1)]
    def f(p):
        q = (clamp(p[0], -.0915, .1204), p[1], p[2])
        v, h = wedge(q), .0008
        slope = [(wedge(add(q, d)) - v) / h for d in ((h if q[0] < .05 else -h, 0, 0), (0, h, 0), (0, 0, h))]
        d = v / max(20, length(slope))
        d = max(d, p[0] - .1215, -.0925 - p[0])
        for g in brows: d = blend(d, g(p), .018)
        for g in cheeks: d = blend(d, g(p), .028)
        return d
    return f


def head_angles():
    """The head's turn for MacPoly, which turns about X, then Y, then Z: first the tilt, then the turn to the side."""
    x, y, z = (rotate(rotate(v, (0, 0, HEAD_TILT)), (0, HEADING + HEAD_TURN, 0)) for v in ((1, 0, 0), (0, 1, 0), (0, 0, 1)))
    return tuple(v * 180 / pi for v in (atan2(y[2], z[2]), -math.asin(x[2]), atan2(x[1], x[0])))


def part_of(points, faces, own):
    """Only the faces whose middle belongs here, and only the points that they use."""
    faces = [f for f in faces if own(mul(add(add(points[f[0]], points[f[1]]), points[f[2]]), 1 / 3))]
    around = {}
    for k, f in enumerate(faces):
        for i in f: around.setdefault(i, []).append(k)
    kept, new = [], [list(f) for f in faces]
    for i in sorted(around):
        # Where the cut leaves faces that touch in one point only, each group gets a point of its own.
        left = around[i][:]
        while left:
            group, grown = [left.pop()], True
            while grown:
                more = [k for k in left if any(len(set(faces[k]) & set(faces[g])) > 1 for g in group)]
                group += more; left = [k for k in left if k not in more]; grown = bool(more)
            for k in group: new[k][faces[k].index(i)] = len(kept)
            kept.append(points[i])
    return kept, [tuple(f) for f in new]


def eye_middle():
    """The place on the skull where the eye comes out."""
    f, p = whole_head(), (.0380, .0050, .0230)
    for _ in range(12): p = sub(p, mul(EYE_OUT, f(p) * .8))
    return p


def head_field():
    """The skull and the neck behind it, with a shallow dish for each eye."""
    skull, fox_ = whole_head(), whole_fox()
    dishes = [egg(add((EYE[0], EYE[1], EYE[2] * s), mul((EYE_OUT[0], EYE_OUT[1], EYE_OUT[2] * s), .0085)), (.0116, .0106, .0116)) for s in (1, -1)]
    def f(p):
        d = skull(p) if p[0] > .055 else fox_(out_of_head(p)) / HEAD
        for dish in dishes: d = -blend(-d, dish(p), .004)
        return d
    return f


EYE = eye_middle()


def eye_place(p, side):
    """Where a point lies in the plane of an eye: toward the nose, and up. 1 is the edge of the lids."""
    out, right, up = eye_axes(side)
    d = sub(p, (EYE[0], EYE[1], EYE[2] * side))
    x, y = dot(d, right), dot(d, up)
    return x, y, hypot(x / .0112, y / (.0066 if y > 0 else .0058)), right, up


def white_line(x):
    """Below this height the face is white: the upper lip, and then in a wide sweep the cheek and its ruff."""
    return curve([(-.075, -.0230), (-.045, -.0150), (-.020, -.0080), (.004, -.0065), (.026, -.0105), (.050, -.0130), (.080, -.0120), (.105, -.0115), (.122, -.0120)], x)[0]


def head_look(p, n):
    x, y, z = p
    if x < HEAD_BEGINS: return None
    side = 1 if z > 0 else -1
    a = abs(z)
    ex, ey, edge, right, up_ = eye_place(p, side)
    if edge < 1.12 and x > .02: return (-1, 0, 0), .17, 0, 1, 0, 1
    nose = length((x - NOSE[0], (y - NOSE[1]) * 1.15, z * .92))
    n1, any_, more = noise(x * 60, y * 60, z * 60, 2), flick(p, 3, 5), flick(p, 3, 6)
    # Hair runs from the nose backward, over the crown, and on the cheeks back, down and a little outward.
    cheek = smoothstep(.024, -.014, x) * smoothstep(.012, -.012, y) * smoothstep(.1, .6, abs(n[2]) + max(0, -n[1]))
    flow = mix((-1, .04, side * .08), (-.88, -.36, side * .36), cheek)
    under = max(smoothstep(-.55, -.9, n[1]), smoothstep(-.036, -.050, y) * smoothstep(.02, -.01, x))      # the throat below the ruff
    flow = mix(flow, (-.88, -.42, 0), under)
    round_ = smoothstep(1.75, 1.10, edge) * smoothstep(.0, .02, x)              # and around the eyes, away from them
    flow = mix(flow, add(mul(right, ex / .0100 - .6), mul(up_, ey / .0060)), round_ * .8)
    lift = lerp(9, 15, smoothstep(.04, -.02, x))
    lift = lerp(lift, 24, cheek)
    size = lerp(.155, .23, smoothstep(.085, .02, x))
    size = lerp(size, .44, smoothstep(.022, -.015, x))
    size = lerp(size, 1.45, cheek)
    size = lerp(size, .86, under * smoothstep(.05, .0, x))
    lift = lerp(lift, 12, under)
    size = lerp(size, .95, smoothstep(-.026, -.044, x) * (1 - cheek))
    size = max(.150, lerp(size, .150, round_) * (1 + .13 * n1))
    line = white_line(x) + .0022 * n1
    white = smoothstep(line + .0030, line - .0030, y)
    white *= 1 - smoothstep(-.036, -.047, y + .003 * n1) * smoothstep(.024, .036, a) * smoothstep(.020, -.005, x)      # red again below the ruff; only the throat stays white
    over = hypot((x - .037) / .012, (y - .0205) / .0045)                              # pale brows
    white = max(white, .22 * smoothstep(1.5, .3, over) * smoothstep(.008, .014, a) * more)
    # A soft brown line from the inner corner of the eye to the whiskers.
    s, e = (.0530, -.0010, .0190), (.0900, -.0105, .0126)
    d = sub(e, s)
    t = clamp(dot(sub((x, y, a), s), d) / dot(d, d))
    far = length(sub((x, y, a), add(s, mul(d, t))))
    tear = smoothstep(.0075, .0015, far) * lerp(.72, .30, t) * (.6 + .6 * any_)
    ring = .85 * smoothstep(1.45, 1.12, edge) * smoothstep(.0, .02, x)
    black = max(tear, ring, .03 + .16 * smoothstep(.6, 1, any_) * (1 - white))
    black = max(black, .16 * smoothstep(.052, .085, x) * smoothstep(-.010, -.002, y) * (.6 + .8 * any_))
    pale = .02 + .09 * more
    white = max(white * (1 - 1.1 * min(.9, tear)), pale * (1 - ring))
    black *= 1 - .92 * white if white > .5 else 1
    kind = 0 if size > .60 else 1
    away = .55 if side < 0 and x < .02 else 1
    if nose < .0098: away, white, black = 0, 0, 1          # the nose itself is bare
    return lay(flow, n, lerp(lift, 11, round_)), size, white, black, (1.35 if kind == 0 else lerp(4.6, 2.6, smoothstep(.04, -.01, x))) * away, kind


# ---- Ears: cupped shells with a round edge ----------------------------------
EAR = .079


EAR_LEAN, EAR_TURN = 11, {1: 24, -1: 2}      # the ears lean outward; the near one opens a little more to the side


def ear_middle(a, t, side):
    w = .0335 * max(0, 1 - t ** 1.65) ** .74 * lerp(.72, 1, smoothstep(0, .26, t))
    cup = .0040 + .0180 * (1 - t) ** .8
    low = .016 * max(0, a * side) ** 2 * (1 - t) ** 3                   # the outer root reaches down the side of the skull
    q = (-(1 - a * a) * cup + .010 * t, t * EAR - low, a * w)           # opens toward +X, and nods forward
    q = rotate(q, (side * EAR_LEAN, 0, 0))
    q = rotate(q, (0, -side * EAR_TURN[side], 0))
    return add(q, (-.012, .0085, side * .0285))


def ear_point(phi, t, side):
    """phi goes round the shell: 0 to pi on the hollow side, pi to 2 pi on the back."""
    a = cos(phi)
    q = ear_middle(a, t, side)
    out = unit(rotate(rotate((1, 0, 0), (side * EAR_LEAN, 0, 0)), (0, -side * EAR_TURN[side], 0)))
    return add(q, mul(out, .0036 * lerp(1, .40, t) * sin(phi)))


def ear(side):
    """(points, faces) of the hollow side, and of the back."""
    n, rows = 20, 15
    ts = [(1 - (1 - j / rows) ** 1.5) * .9985 for j in range(rows + 1)]
    points = [ear_point(tau * i / n, t, side) for t in ts for i in range(n)]
    faces = [(j * n + i, j * n + (i + 1) % n, (j + 1) * n + (i + 1) % n, (j + 1) * n + i) for j in range(rows) for i in range(n)]
    faces.append(tuple(rows * n + i for i in range(n)))
    f = faces[n * 5 + 5]
    q = cross(sub(points[f[1]], points[f[0]]), sub(points[f[2]], points[f[0]]))
    if q[0] < 0: faces = [g[::-1] for g in faces]
    return points, faces


def ear_look(side):
    tip, root = ear_middle(0, .985, side), ear_middle(0, 0, side)
    up = unit(sub(tip, root))
    out = unit(rotate(rotate((1, 0, 0), (side * EAR_LEAN, 0, 0)), (0, -side * EAR_TURN[side], 0)))
    across = cross(up, out)
    def look(p, n):
        t = clamp(dot(sub(p, root), up) / EAR)
        ends = [ear_middle(a, t * .985, side) for a in (-1, 1)]
        gaps = [length(sub(p, q)) for q in ends]
        edge, near = min(zip(gaps, ends))
        tip_gap = length(sub(p, tip))
        edge = min(edge, tip_gap)
        away = unit(sub(near, ear_middle(0, t, side)))              # from the middle to the rim
        inside = dot(n, out) > .15
        any_ = flick(p, 3, 7)
        ahead = ear_middle(1 if dot(away, across) * dot(sub(ends[1], ends[0]), across) > 0 else -1, min(.985, t + .12), side)
        along = unit(sub(ahead, near)) if t < .85 else mix(up, mul(away, -1), .5)
        if edge < .0026:                # short soft fur that lies along the edge and closes it: one dark line
            return lay(add(along, mul(away, .06)), n, 5), .155 + .02 * any_, .5 * (inside and t > .8), .97 * smoothstep(.06, .30, t) * (.3 if inside and t > .8 else 1), lerp(9.0, 5.0, smoothstep(.75, .95, t)), 1
        if inside:
            inward = smoothstep(.004, .020, edge)
            if edge < .0065: return lay(along, n, 10), .17 + .03 * any_, .42 + .3 * any_, .12 * any_, 7.0, 1, .0012
            flow = add(mul(up, .75), mul(away, lerp(-.75, .10, inward)))
            size = lerp(.24, .33, inward) * lerp(1.10, .62, smoothstep(.25, .9, t))
            hollow = smoothstep(.012, .022, edge) * smoothstep(.05, .30, t)
            return lay(flow, n, lerp(20, 30, inward)), size, lerp(.93, .55, hollow) * (.8 + .3 * any_), .52 * hollow * (1 - any_ * .5), 6.0, 1, .0085 * size
        dark = smoothstep(.06, .24, t + .06 * noise(p[0] * 80, p[1] * 80, p[2] * 80, 7))
        size = lerp(.26, .17, smoothstep(0, .3, t))
        return lay(up, n, 8), size, 0, max(.97 * dark, .2 * any_), 6.5, 1, .0085 * size
    return look


# ---- How high the fur stands above the skin. The coat follows these heights, and so does the outline. ----
def body_fur(p, n):
    """In the fox's own space. On the head it runs over into the head's heights without a step."""
    q = into_head(p)
    here = smoothstep(-.080, -.012, q[0]) * smoothstep(.27, .32, p[1]) if p[0] > .16 else 0
    return lerp(trunk_fur(p, n), face_fur(q, rotate(rotate(n, (0, -HEAD_TURN, 0)), (0, 0, -HEAD_TILT))) * HEAD if here else 0, here)


def head_fur(p, n): return body_fur(out_of_head(p), rotate(rotate(n, (0, 0, HEAD_TILT)), (0, HEAD_TURN, 0))) / HEAD


def trunk_fur(p, n):
    x, y, z = p
    gap, down, way, fore, front = leg_place(p)
    limb = smoothstep(.27, .20, y) * smoothstep(.55, 1.2, down) * smoothstep(.075, .045, gap)
    ruff = smoothstep(.10, .22, x) * smoothstep(.27, .33, y)
    h = lerp(.0130, .024, ruff)
    h = lerp(h, .027, smoothstep(.2, .8, n[0]) * smoothstep(.12, .18, x))                       # the front of the chest
    h = lerp(h, .017, smoothstep(-.4, -.9, n[1]) * smoothstep(-.16, -.02, x))                   # under the chest
    h = lerp(h, .018, smoothstep(-.45, -.9, n[0]) * smoothstep(-.16, -.24, x) * smoothstep(.36, .32, y))                   # the back of the thighs
    h += .0062 * smoothstep(.3, .9, n[1]) * smoothstep(-.18, -.10, x) * smoothstep(.12, .03, x)      # winter fur fills the back between shoulder and hip,
    h += .0035 * smoothstep(-.4, -.9, n[1]) * smoothstep(-.17, -.10, x) * smoothstep(.10, .02, x)    # and the belly a little
    return lerp(h, lerp(.0050, .0032, smoothstep(1.2, 2.4, down)), limb)


def tail_fur(p, n):
    t = along_tail(p)[0] * (len(TAIL_LINE) - 1)
    i = min(int(t), len(TAIL_LINE) - 2)
    return lerp(TAIL_LINE[i][1][1], TAIL_LINE[i + 1][1][1], t - i)


def face_fur(p, n):
    x, y, z = p
    h = lerp(.0014, .0055, smoothstep(.055, .0, x))
    cheek = smoothstep(.026, -.022, x) * smoothstep(.026, -.022, y) * smoothstep(.1, .6, abs(n[2]) + max(0, -n[1]))
    h = lerp(h, .0200, cheek)                                                                    # the ruff that makes the face a triangle
    return h


# ---- Eyes, nose, whiskers ---------------------------------------------------
def eye_axes(side):
    out = (EYE_OUT[0], EYE_OUT[1], EYE_OUT[2] * side)
    right = unit(cross((0, 1, 0), out))
    if right[0] < 0: right = mul(right, -1)       # toward the nose
    up = unit(cross(out, right))
    if up[1] < 0: up = mul(up, -1)
    return out, unit(add(right, mul(up, -SLANT))), unit(add(up, mul(right, SLANT)))


SLANT = .22                      # the inner corner of the eye lies lower than the outer one
EYE_WIDE = .0115                 # half the width of the painted eye


def paint_eye(x, y):
    """The whole eye in one picture: lids, white, iris with a slit pupil. x points to the nose, y up, in meters."""
    lid_x, lid_y = x / .0100, y / (.0044 if y > 0 else .0036)
    lid = hypot(lid_x, lid_y * (1 + .30 * abs(lid_x) ** 3))
    r, a = hypot(x - .0004, y), atan2(y, x - .0004)
    streak = .5 + .5 * noise(cos(a) * 9, sin(a) * 9, r * 260, 12)
    iris = mix((.22, .080, .012), (.50, .215, .030), smoothstep(.0052, .0022, r) * .7 + .4 * streak)
    iris = mix(iris, (.045, .018, .006), smoothstep(.0047, .0060, r))                            # dark rim of the iris
    c = mix(iris, (.060, .028, .014), smoothstep(.0059, .0063, r))                               # the little white is brown here
    slit = hypot((x - .0004) / .00150, y / .0036)
    c = mix(c, (.002, .002, .002), smoothstep(1.12, .92, slit))
    c = mul(c, lerp(1, .30, smoothstep(.0015, .0058, y + .10 * x)))                               # shadow of the upper lid
    return mix(c, (.006, .005, .005), smoothstep(.90, 1.0, lid))


def eye(m, side, slot, light):
    """A smooth cap with the painted eye on it, and one small highlight."""
    out, right, up = eye_axes(side)
    r = .0125
    middle = sub((EYE[0], EYE[1], EYE[2] * side), mul(out, r - .0003))
    def at(x, y, lift=0): return add(middle, add(add(mul(right, x), mul(up, y)), mul(out, sqrt(max(0, r * r - x * x - y * y)) + lift)))
    n = 10
    grid = [(-1 + 2 * i / n, -1 + 2 * j / n) for j in range(n + 1) for i in range(n + 1)]
    grid = [(u * sqrt(1 - v * v / 2), v * sqrt(1 - u * u / 2)) for u, v in grid]                  # a round grid
    points = [at(u * EYE_WIDE, v * EYE_WIDE) for u, v in grid]
    faces = [(j * (n + 1) + i, j * (n + 1) + i + 1, (j + 1) * (n + 1) + i + 1, (j + 1) * (n + 1) + i) for j in range(n) for i in range(n)]
    f = faces[55]
    if dot(cross(sub(points[f[1]], points[f[0]]), sub(points[f[2]], points[f[0]])), out) < 0: faces = [g[::-1] for g in faces]
    m.add(points, faces, [[(.5 + grid[i][0] / 2, .5 - grid[i][1] / 2) for i in f] for f in faces], slot)
    turn = 1 if side > 0 else -1
    ring = [at(.0017 * turn + .00095 * cos(tau * k / 8), .0018 + .00095 * sin(tau * k / 8), .0002) for k in range(8)]
    if dot(cross(sub(ring[1], ring[0]), sub(ring[2], ring[0])), out) < 0: ring = ring[::-1]
    m.add(ring, [tuple(range(8))], [[(0, 0)] * 8], light, False)


def lids(side):
    """The skin around an eye: from the almond-shaped edge that lies on the ball, over a soft rim, down to the skull."""
    out, right, up = eye_axes(side)
    ball, r, n = sub((EYE[0], EYE[1], EYE[2] * side), mul(out, .0122)), .0125, 36
    skull, points = head_field(), []
    for size, lift, wide in ((.97, .0002, 0), (1.05, .0009, 0), (1.22, .0012, .15), (1.4, .0010, .60), (1.5, .0008, 1), (1.6, None, 1.25)):      # from the almond out to a circle that covers the ball's edge
        for k in range(n):
            a = tau * k / n
            c, q = cos(a), sin(a)
            x, y = .0100 * c * size ** .7, (.0044 if q > 0 else .0036) * abs(q) ** 1.25 * (1 if q > 0 else -1) * size ** 1.25
            x, y = lerp(x, .0138 * c, wide), lerp(y, .0138 * q, wide)
            p = add(ball, add(add(mul(right, x), mul(up, y)), mul(out, sqrt(max(0, r * r - x * x - y * y)) + (lift or 0))))
            if wide > .5:                               # onto the skull, but never under the ball
                s_ = add(p, mul(out, .006))
                for _ in range(12): s_ = sub(s_, mul(out, skull(s_) * .8))
                p = add(p, mul(out, max(-.0006 if lift is None else 0, dot(sub(s_, p), out) - (.0006 if lift is None else 0))))
            points.append(p)
    faces = [(j * n + k, j * n + (k + 1) % n, (j + 1) * n + (k + 1) % n, (j + 1) * n + k) for j in range(5) for k in range(n)]
    f = faces[9]
    if dot(cross(sub(points[f[1]], points[f[0]]), sub(points[f[2]], points[f[0]])), out) < 0: faces = [g[::-1] for g in faces]
    return points, faces


def face_parts():
    """Slots: 0 eye, 1 highlight, 2 nose, 3 nostril, 4 mouth and whiskers, 5 edge of the lids, 6 skin around them"""
    m = SkinMesh()
    for side in (1, -1):
        eye(m, side, 0, 1)
        points, faces = lids(side)
        for slot, some in ((5, faces[:72]), (6, faces[72:])): m.add(points, some, [[(0, 0)] * 4] * len(some), slot)
    base = joined([(egg((.1185, -.0118, 0), (.0080, .0064, .0092), -14), 0), (egg((.1170, -.0172, 0), (.0064, .0050, .0044)), .005)])
    dents = [egg((.1272, -.0132, s * .0046), (.0030, .0026, .0028)) for s in (1, -1)]
    groove = cone((.1280, -.0135, 0), (.1250, -.0230, 0), .0008, .0007)
    def nose(p):
        d = base(p)
        for h in dents: d = -blend(-d, h(p), .0025)
        return -blend(-d, groove(p), .0012)
    points, faces = polygonize(nose, (.107, -.026, -.0125), (.130, -.0020, .0125), .0021)
    m.add(points, faces, [[(points[i][2] / .012, -(points[i][1] + points[i][0] * .5) / .012) for i in f] for f in faces], 2)
    # Nostrils: a round opening that runs out into a slit toward the side.
    for s in (1, -1):
        outline = []
        for k in range(14):
            a = tau * k / 14
            z, y = .0043 + .0021 * cos(a), -.0130 + .0018 * sin(a)
            tail = smoothstep(.55, 1, cos(a))
            outline.append((y - .0014 * tail, s * (z + .0030 * tail)))
        def on_nose(y, z):
            x = .1300
            for _ in range(24): x -= nose((x, y, z)) * .7
            return (x + .00025, y, z)
        ring = [on_nose(y, z) for y, z in outline]
        centre = on_nose(sum(o[0] for o in outline) / 14, sum(o[1] for o in outline) / 14)
        fans = [(14, k, (k + 1) % 14) for k in range(14)]
        if cross(sub(ring[0], centre), sub(ring[1], centre))[0] < 0: fans = [f[::-1] for f in fans]
        m.add(ring + [centre], fans, [[(0, 0)] * 3] * 14, 3)
    field = head_field()
    for side in (1, -1):
        lip = []
        for i in range(12):
            t = i / 11
            x = lerp(.1190, .0400, t)
            p = (x, mouth_line(x), side * lerp(.0, .026, t ** .6))
            for _ in range(4):
                g = gradient(field, p); p = sub(p, mul(g, field(p) - .0004))
            lip.append(p)
        m.plain(tube(lip, [.0010 * (1 - .4 * i / 11) for i in range(12)], 4), 4)
        rng = random.Random(4)
        for i in range(8):
            row = i % 3
            p = (.094 - .0065 * (i // 3), -.0145 - .0034 * row, side * .02)
            for _ in range(5):
                g = gradient(field, p); p = sub(p, mul(g, field(p)))
            d = unit((-.45 + .20 * (2 - i // 3), .08 - .22 * row, side * 1.0))
            l = rng.uniform(.040, .062)
            m.plain(tube([add(p, add(mul(d, l * t), (-.35 * l * t * t, -.24 * l * t * t, 0))) for t in (0, .33, .67, 1)], [.00030, .00027, .00022, .00016], 3), 4)
    return m


# ---- Putting the fox together -----------------------------------------------
def coat_color(white, black, luck):
    return mix(mix(mix(ORANGE, DARK, luck), WHITE, white), BLACK, black)


def undercoat(white, black, luck):
    """The skin is painted like the wool under the hair: the same coat, paler and grayer."""
    return mix(coat_color(white, black, luck), (.36, .22, .12), .20 * (1 - black) * (1 - white))


# Tufts: (hairs, length, width, spread of the roots, pieces, bend, stray, gather, shortest)
LONG = (8, .034, .00122, .0090, 2, .12, .055, .70)
SHORT = (10, .045, .0025, .0190, 1, .10, .11, .90, .58)


def furred(s, temp, name, surfaces, count, seed, at, rot, each, scale=1, paint=(560, 26000), region=None, shape=lambda p: p):
    """surfaces: (points, faces, field, look, share of tiles)"""
    rng = random.Random(seed)
    m = SkinMesh()
    for points, faces, field, look, share in surfaces:
        grow(m, points, faces, field, look, int(count * share), rng)
    # Dark tiles grow their own tufts, which let no light through.
    m.slots = [2 if k == 1 and u[0][1] > .6 else k for k, u in zip(m.slots, m.uv)]
    sizes = [0.0, 0.0, 0.0]
    for f, slot in zip(m.faces, m.slots):
        a, b, c = (m.points[i] for i in f)
        sizes[slot] += length(cross(sub(b, a), sub(c, a))) * .5 / UNIT_AREA

    tiles = [m.slots.count(k) for k in (0, 1, 2)]
    m.points = [shape(p) for p in m.points]
    long_, short = tuft(rng, *LONG), tuft(rng, *SHORT)
    for kinds, hairs in (((0,), long_), ((1, 2), short)):
        areas = [length(cross(sub(m.points[f[1]], m.points[f[0]]), sub(m.points[f[2]], m.points[f[0]]))) * .5 / UNIT_AREA for f, k in zip(m.faces, m.slots) if k in kinds]
        if areas and smallest_hair(hairs, min(areas) * .92 * scale) < SMALLEST: raise ValueError(f"{name}: hairs too small for the path tracer")
    m.add(long_.points, long_.faces, long_.uv, 3)
    m.add(short.points, short.faces, short.uv, 4)
    if tiles[2]: m.add(short.points, short.faces, short.uv, 5)
    all_points, all_faces, infos = [], [], []
    for points, faces, field, look, share in surfaces:
        normals = [(0, 0, 0)] * len(points)
        if not field:
            for f in faces:
                q = cross(sub(points[f[1]], points[f[0]]), sub(points[f[2]], points[f[0]]))
                for i in f: normals[i] = add(normals[i], q)
        for p, q in zip(points, normals):
            info = look(p, gradient(field, p) if field else unit(q))
            infos.append(info[:4] if info else ((-1, 0, 0), .3, 0, .93))
        all_faces += [tuple(i + len(all_points) for i in f) for f in faces]
        all_points += points
    picture, material = f"{name} Coat", f"{name} Skin"
    file = temp / f"{name.replace(' ', '-')}.png"
    uvs = paint_coat(file, all_points, all_faces, infos, undercoat, *paint, region=region)
    s.tool("image_add", name=picture, path=str(file))
    s.material(material, (1, 1, 1), 1, ior=1.12)
    s.tool("build_steps", label="Painted coat", steps=[{"op": "material.texture", "materialID": material, "channel": "baseColor", "imageID": picture, "settings": {"wrap": "clampToEdge"}}])
    m.add([shape(p) for p in all_points], all_faces, uvs, 6)
    s.mesh(name, m, ["Fox Fur", "Fox Fur", "Fox Dark Fur", "Fox Fur", "Fox Fur", "Fox Dark Fur", material], at, rot, scale)
    # More tufts than needed, and those that would stand too close to another are left out, so the coat is even.
    layers = [(i, i + 3, each[min(i, 1)] * 1.5, sizes[i], .60 * usual_gap(m, i) / sqrt(each[min(i, 1)])) for i in (0, 1, 2) if tiles[i]]
    fur_graph(s, name, layers, ORANGE, DARK, WHITE, BLACK)
    long_ones, short_ones = tiles[0] * each[0], (tiles[1] + tiles[2]) * each[1]
    print(f"  {name}: {tiles} tiles, at most {1.5 * (long_ones * LONG[0] + short_ones * SHORT[0]):,.0f} hairs")


def fox(s, temp):
    s.tool("image_add", name="Hair Shade", path=write_png(temp / "hair.png", 8, 32, lambda x, y: srgb([
        (lerp(.55, 1, (y / 31) ** .8) * (.84 + .16 * ((x * 5) % 8) / 7)) * k for k in (lerp(.94, 1, y / 31), lerp(.96, 1, y / 31), 1)])))
    # No subsurface: a look into the open root of a hair would then turn deep red.
    s.material("Fox Fur", (1, 1, 1), .72, ior=1.22)
    s.material("Fox Dark Fur", (1, 1, 1), .70, ior=1.27)
    s.tool("build_steps", label="Fox colors", steps=[
        {"op": "material.texture", "materialID": "Fox Fur", "channel": "baseColor", "imageID": "Hair Shade", "settings": {"wrap": "clampToEdge"}}])
    size = 128
    s.tool("image_add", name="Fox Eye", path=write_png(temp / "eye.png", size, size, lambda x, y: srgb([clamp(v) for v in paint_eye(((x + .5) / size * 2 - 1) * EYE_WIDE, (1 - (y + .5) / size * 2) * EYE_WIDE)])))
    s.tool("image_add", name="Nose Leather", path=write_png(temp / "nose.png", 128, 128, leather(128)))
    s.material("Fox Eye", (1, 1, 1), .5, ior=1.1, clearcoat=.6, clearcoatRoughness=.03)
    s.material("Eye Light", (1, 1, 1), .5, emissive=[1.3, 1.25, 1.2])
    s.material("Nose", (.008, .007, .008), .40, ior=1.38, clearcoat=.25, clearcoatRoughness=.20)
    s.material("Nostril", (.002, .002, .002), .9, ior=1.1)
    s.material("Whiskers", (.014, .011, .010), .5)
    s.tool("build_steps", label="Eye and nose", steps=[
        {"op": "material.texture", "materialID": "Fox Eye", "channel": "baseColor", "imageID": "Fox Eye", "settings": {"wrap": "clampToEdge"}},
        {"op": "material.texture", "materialID": "Nose", "channel": "normal", "imageID": "Nose Leather"}])
    turn = (0, HEADING, 0)
    def place(p): return add(FOX, rotate(p, turn))
    f = body_field()
    points, faces = polygonize(f, (-.33, .190, -.12), (.33, .52, .12), .0130)
    points, faces = part_of(points, faces, lambda p: p[0] < .2 or p[1] < .26 or into_head(p)[0] < HEAD_BEGINS + .003)
    legs, leg_faces = polygonize(f, (-.41, -.012, -.09), (.32, .206, .09), .0074)
    furred(s, temp, "Fox Body", [(points, faces, f, body_look, .60), (legs, leg_faces, f, body_look, .40)], 4300, 6, FOX, turn, (3.4, 2.2),
           paint=(700, 52000), region=lambda k, p: (k >= len(faces), p[0] > .02, p[2] > 0, p[1] < .06) if p[1] < .235 else p[0] > .02, shape=shorten)
    f = tail_field()
    points, faces = polygonize(f, (-.48, -.25, -.07), (.06, .05, .11), .0130)
    furred(s, temp, "Fox Tail", [(points, faces, f, tail_look, 1)], 800, 2, place(shorten(TAIL)), (0, HEADING + 8, 0), (2.3, 1.5), paint=(480, 14000))
    f = head_field()
    points, faces = polygonize(f, (-.0631, -.1061, -.0761), (.128, .050, .075), .0066)      # on other steps two squares can meet in one point, which MacPoly refuses
    points, faces = part_of(points, faces, lambda p: p[0] > HEAD_BEGINS - .003)
    parts = [(points, faces, f, head_look, .61)] + [(*ear(side), None, ear_look(side), .195) for side in (1, -1)]
    at, rot = place(NECK), head_angles()
    furred(s, temp, "Fox Head", parts, 3600, 3, at, rot, (2.9, 2.0), HEAD, (1500, 40000), lambda k, p: (k >= len(faces), p[2] > 0))
    s.material("Eyelid", (.012, .009, .008), .45)
    s.material("Lid Skin", (.17, .068, .024), .85)
    s.mesh("Fox Eyes and Nose", face_parts(), ["Fox Eye", "Eye Light", "Nose", "Nostril", "Whiskers", "Eyelid", "Lid Skin"], at, rot, HEAD)
    s.material("Claws", (.035, .026, .020), .42)
    claws = SkinMesh()
    for paw, way in TOES:
        for p, d in toe_places(shorten(paw), way):
            down = (d[1], -d[0], 0)
            path = [add(p, add(mul(d, .009 + .010 * t), mul(down, -.001 + .0050 * t * t))) for t in (0, .5, 1)]
            claws.plain(tube(path, [.0016, .0013, .0008], 4), 0)
    s.mesh("Fox Claws", claws, "Claws", FOX, turn)


# ---- Snow, trees and air ----------------------------------------------------
SUN = -.24                       # angle of the sun left of the middle, seen from the camera
CAMERA, AIM = (.56, .300, 4.95), (.015, .285, 0)


def on_ground(p): return add(FOX, rotate(p, (0, HEADING, 0)))


GRASS = [(1.10, 1.6, 1.12, 1), (-1.5, 1.1, 1.0, 0), (1.9, .75, .8, 1), (.98, .25, .9, 0), (1.10, -.35, 1.1, 1), (-1.15, -.75, 1.0, 1), (-1.0, .55, .8, 0), (.66, -1.7, 1.1, 0), (-.35, -2.6, 1.1, 1), (1.5, -1.2, 1.2, 0), (-1.9, -1.8, 1.2, 0)]
PAWS = [on_ground(add(shorten(leg[3]), (.013, 0, 0))) for leg in (FORE + HIND)[1:]]
TRAIL = []
for step in range(18):           # footprints come in from the left. The near hind paw stands in the last print of the near forepaw, so a step is
    d = .555 + step * .238       # half a stride, and the print behind the far hind paw is again a near one.
    side = .036 if step % 2 == 0 else -.036
    p = on_ground((-d + .010 * sin(step * 2.3), 0, side + .006 * cos(step * 3.1) - .05 * d * d))
    TRAIL.append((p[0], p[2]))


def paw_far(x, z):
    """Distance from the middle of a print, which is longer than wide along the way the fox goes."""
    x, _, z = rotate((x, 0, z), (0, -HEADING, 0))
    return hypot(x / 1.22, z)


def snow_height(x, z):
    r = hypot(x, z * .8)
    far = smoothstep(1.3, 9, r)
    y = .050 * (fbm(x * .55 + 3, z * .75, 2, 3, 5) - .15) * (.35 + far) + .30 * far * (fbm(x * .11, z * .13 + 7, 4, 3, 8) - .25)
    y += .018 * noise(x * 2.1, z * 3.4, 9, 4) * smoothstep(.2, 1.4, r)
    for px, _, pz in PAWS:
        d = paw_far(x - px, z - pz)
        if d < .16: y = lerp(y + .010 * exp(-((d - .050) / .015) ** 2), -SNOW + .001, smoothstep(.049, .031, d))      # the floor of the print lies right under the paw
    for px, pz, *_ in GRASS:         # a little heap around every tuft of grass
        d = hypot(x - px, z - pz)
        if d < .4: y += .030 * exp(-(d / .11) ** 2)
    if x < .1 and z < .1:
        for px, pz in TRAIL:
            d = paw_far(x - px, z - pz)
            if d < .16: y += (.007 * exp(-((d - .052) / .016) ** 2) - .026 * smoothstep(.047, .024, d)) * smoothstep(-1.32, -1.15, z)     # none where the mesh is too wide for them
    # The field is small, because every meter makes the live shadows coarser. It rolls away at the edge, and the snow
    # painted in the sky goes on behind it.
    edge = ((abs(x) / 3.0) ** 4 + (abs(z) / (4.4 if z < 0 else 2.05)) ** 4) ** .25
    return y - .30 * smoothstep(.88, 1.06, edge)


def spaced(low, fine_low, fine_high, high, fine, outer):
    """Close lines in the middle and wider ones outside."""
    n = round((fine_high - fine_low) / fine)
    middle = [lerp(fine_low, fine_high, i / n) for i in range(n + 1)]
    before = [fine_low - (fine_low - low) * (i / outer) ** 1.7 for i in range(outer, 0, -1)]
    after = [fine_high + (high - fine_high) * (i / outer) ** 1.7 for i in range(1, outer + 1)]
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
        n = unit((-gx * .55, gy * .55, 1))
        return tuple(v * .5 + .5 for v in n)
    s.tool("image_add", name="Snow Grain", path=write_png(temp / "grain.png", size, size, normal))
    s.material("Snow", (.68, .71, .76), .55, subsurface=.10, subsurfaceColor=[.72, .82, 1])
    s.tool("build_steps", label="Snow grain", steps=[{"op": "material.texture", "materialID": "Snow", "channel": "normal", "imageID": "Snow Grain"}])
    xs = spaced(-3.0, -1.10, .50, 3.0, .048, 11)
    zs = spaced(-4.4, -1.35, .55, 2.05, .048, 11)
    # Squares near a print are cut in four. A square beside them takes the new point into its edge, so the snow stays closed.
    prints = [(p[0], p[2]) for p in PAWS] + [p for p in TRAIL if p[1] > -1.34]
    fine = {(i, j) for j in range(len(zs) - 1) for i in range(len(xs) - 1)
            if any(paw_far((xs[i] + xs[i + 1]) / 2 - px, (zs[j] + zs[j + 1]) / 2 - pz) < .092 for px, pz in prints)}
    m, points, known, faces = SkinMesh(), [], {}, []
    def corner(a, b):               # counted in half squares
        if (a, b) not in known:
            x, z = (xs[a // 2] + xs[(a + 1) // 2]) / 2, (zs[b // 2] + zs[(b + 1) // 2]) / 2
            known[a, b] = len(points); points.append((x, snow_height(x, z), z))
        return known[a, b]
    for j in range(len(zs) - 1):
        for i in range(len(xs) - 1):
            a, b = 2 * i, 2 * j
            if (i, j) in fine:
                faces += [tuple(corner(a + u + du, b + v + dv) for du, dv in ((0, 0), (0, 1), (1, 1), (1, 0))) for v in (0, 1) for u in (0, 1)]
                continue
            ring = [(a, b)] + [(a, b + 1)] * ((i - 1, j) in fine) + [(a, b + 2)] + [(a + 1, b + 2)] * ((i, j + 1) in fine)
            ring += [(a + 2, b + 2)] + [(a + 2, b + 1)] * ((i + 1, j) in fine) + [(a + 2, b)] + [(a + 1, b)] * ((i, j - 1) in fine)
            faces.append(tuple(corner(*q) for q in ring))
    m.add(points, faces, [[(points[i][0] / .32, points[i][2] / .32) for i in f] for f in faces], 0)
    s.mesh("Snow", m, "Snow")
    s.modifier("Snow", "subdivide", levels=2, viewportLevels=2)


def birch(seed, height=9.0):
    """A tree for the sky picture. UV runs around and up the trunk."""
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


def surroundings():
    """Forest, birches and far snow as one picture around the camera."""
    rng = random.Random(4)
    marks = [(rng.random() * 64, rng.random() * 256, rng.uniform(3, 16), rng.uniform(.7, 2.4)) for _ in range(75)]
    def bark(u, v):
        x, y, dark = u % 1 * 64, v % 1 * 256, 0
        for mx, my, w, h in marks:
            dy = min(abs(y - my), 256 - abs(y - my))
            if dy > h * 1.2: continue
            dx = min(abs(x - mx), 64 - abs(x - mx))
            dark = max(dark, smoothstep(1.15, .7, hypot(dx / w, dy / h)))
        return mix((.81, .75, .65), (.07, .06, .06), dark * .85)
    places = [(-2.80, -9.2, .80), (3.4, -7.6, .85), (.95, -9.9, .75), (.06, -12.2, .70), (4.3, -9.8, .85), (-4.4, -7.6, .9), (5.8, -6.4, .85), (-7.0, -2.8, .9), (7.6, -1.2, .95), (-6.4, 4.8, .95),
              (6.4, 6.2, .9), (-3.6, 9.6, .95), (3.2, 10.5, .95), (-8.6, -5.8, .95), (8.9, -4.6, .9), (-9.6, 1.6, .95), (9.8, 3.0, .9), (.6, 12.4, .95)]
    kinds = [birch(20 + k) for k in range(3)]
    trees = [(kinds[i % 3], (x, CAMERA[1] - .043 * hypot(x - CAMERA[0], z - CAMERA[2]), z), rng.uniform(0, 360), k) for i, (x, z, k) in enumerate(places)]
    # Their feet are so low that the edge of the real snow hides them.
    return panorama(CAMERA, paint_forest(-.27), trees, bark)


def grasses(s):
    """Dry stalks with frost, close to the camera and beside the fox."""
    s.material("Dry Grass", (.42, .27, .13), .7, subsurface=.35, subsurfaceColor=[1, .60, .28])
    s.material("Frost", (.88, .92, 1.0), .45, subsurface=.3, subsurfaceColor=[1, .85, .7])
    def clump(seed, count, height):
        rng = random.Random(seed)
        m = Mesh()
        for _ in range(count):
            a, lean = rng.uniform(0, tau), rng.uniform(.05, .38)
            root = (rng.gauss(0, .026), -.05, rng.gauss(0, .026))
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
    first = {}
    for i, (x, z, k, kind) in enumerate(GRASS):
        at, rot, name = (x, snow_height(x, z), z), (0, i * 77, 0), f"Frosted Grass {i + 1}"
        if kind not in first: first[kind] = s.mesh(name, clump(kind + 3, (9, 7)[kind], (.34, .26)[kind]), ["Dry Grass", "Frost"], at, rot, k)
        else: s.instance(first[kind], name, at, rot, k)


def flakes(s):
    """Snow in the air: one group of flakes, repeated at many places."""
    s.material("Snowflake", (1, 1, 1), .5, emissive=[.16, .15, .16], subsurface=.4, subsurfaceColor=[1, .85, .7])
    rng = random.Random(2)
    m, places = Mesh(), []
    for _ in range(9):
        p = (rng.uniform(-.55, .55), rng.uniform(.03, 1.12), rng.uniform(-.55, .55))
        r = rng.uniform(.0017, .0026) * rng.choice((1, 1, 1.4))
        places.append(p)
        ball = sphere(r, 5, 3)
        ball.points = [mul(q, rng.uniform(.85, 1.15)) for q in ball.points]
        m.join(ball, p)
    first = None
    way, right = unit(sub(AIM, CAMERA)), unit(cross(sub(AIM, CAMERA), (0, 1, 0)))
    def in_front(p):
        """Does this flake hide a part of the fox?"""
        d = sub(p, CAMERA)
        far = dot(d, way)
        if not 0 < far < 4.9: return False
        x, y = dot(d, right) / far, d[1] / far + .003
        return -.112 < x < .100 and -.07 < y < .052
    made = 0
    while made < 26:
        at, turn = (rng.uniform(-2.4, 2.4), 0, rng.uniform(-3.7, 1.35)), rng.uniform(0, 360)
        if any(in_front(add(rotate(p, (0, turn, 0)), at)) for p in places): continue
        made += 1
        if first: s.instance(first, f"Falling Snow {made}", at, (0, turn, 0))
        else: first = s.mesh("Falling Snow 1", m, "Snowflake", at, (0, turn, 0))


def build(s):
    temp = Path(tempfile.mkdtemp(prefix="macpoly-fox-"))
    open_with_sky(s, temp, "Fox in the Snow", surroundings())
    fox(s, temp)
    snow(s, temp)
    grasses(s)
    flakes(s)
    s.tool("environment_set", backgroundColor=list(SKY), exposureStops=0, ambientIntensity=1, hdriRotationDegrees=0, hdriBackgroundBlur=0, hdriVisibleInBackground=True)
    away = 30 * sin(SUN), 30 * tan(15 * pi / 180), -30 * cos(SUN)
    s.tool("object_add_light", name="Low Sun", kind="directional", position=[away[0], away[1] + .3, away[2]], target=[0, .3, 0], color=[1, .60, .32], intensity=5.2, castsShadows=True)
    s.tool("add_area_light", name="Rim Glow", position=[-.55, .98, -1.30], target=[-.02, .3, 0], width=2.4, height=.8, color=[1, .56, .24], intensity=13, castsShadows=False)
    s.tool("add_area_light", name="Open Sky", position=[0, 7, -2.5], target=[0, 0, -2.5], width=13, height=13, color=[.80, .87, 1], intensity=1.5, castsShadows=False)
    s.tool("add_area_light", name="Sky Glow", position=[2.6, 2.2, 3.6], target=[.1, .3, 0], width=3.2, height=2.4, color=[.86, .90, 1], intensity=1.3, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="fujiVelvia", bloomEnabled=True, bloomThreshold=1.1, bloomIntensity=.22, vignetteIntensity=.16, ssaoEnabled=True, ssaoRadius=.06, ssaoIntensity=.6)
    # No haze: the finished look was chosen without it, because saved scenes used to lose it.
    s.tool("object_add_camera", name="Long Lens", position=list(CAMERA), target=list(AIM), focalLengthMM=135, setActive=True)
    eye_at = add(on_ground(NECK), rotate(mul(EYE, HEAD), head_angles()))
    focus = length(sub(CAMERA, eye_at))
    s.tool("camera_edit", action="set", camera="Long Lens", blur=True, fStop=3.2, focusDistance=focus)
    s.camera, s.fstop, s.focus = "Long Lens", 3.2, focus
    s.usdz_animation = False
    s.spp = 256
