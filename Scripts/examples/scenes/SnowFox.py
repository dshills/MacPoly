"""A red fox in deep fresh snow at first light. Real fur: tufts grown on a smooth body by geometry nodes."""
import random
import tempfile
from math import tan
from pathlib import Path
from kit import *
from scenes.parts_snowfox import *

HEADING, HEAD_TURN = -27.0, -36.0
HEAD = 1.2
SNOW = .023                      # how deep the paws press in
FOX = (-.02, -SNOW, 0.0)         # where the fox stands
NECK = (.226, .420, .0)          # middle of the skull, in the fox's own space
TAIL = (-.212, .326, .0)         # root of the tail
ORANGE, DARK, WHITE, BLACK = (.61, .290, .118), (.34, .136, .050), (.95, .90, .82), (.014, .011, .010)


# ---- The body --------------------------------------------------------------
# Joints of each leg: shoulder, elbow, wrist, knuckles; hip, knee, hock, knuckles. The near side comes first.
FORE = [((.120, .290, .036), (.080, .212, .047), (.180, .158, .044), (.187, .084, .043)),       # lifted
        ((.118, .290, -.036), (.056, .206, -.044), (.074, .088, -.040), (.078, .022, -.038))]
HIND = [((-.158, .300, .036), (-.104, .206, .050), (-.226, .124, .048), (-.198, .022, .047)),
        ((-.158, .300, -.036), (-.080, .212, -.046), (-.152, .118, -.044), (-.108, .022, -.043))]
TOES = [(FORE[0][3], (.30, -.95)), (FORE[1][3], (1, -.05)), (HIND[0][3], (1, -.05)), (HIND[1][3], (1, -.05))]


def toe_places(paw, way):
    """The four toes of a paw: middles, and the direction in which they point."""
    d = unit((way[0], way[1], 0))
    up = (-d[1], d[0], 0)
    return [(add(paw, add(add(mul(d, reach), mul(up, -.0045)), (0, 0, z))), d) for z, reach in ((-.0125, .017), (-.0045, .0245), (.0045, .0245), (.0125, .017))]


def body_field():
    parts = [(egg((.092, .296, 0), (.100, .088, .056), 14), 0), (egg((.010, .306, 0), (.120, .083, .059), -3), .05),
             (egg((-.085, .315, 0), (.105, .071, .052), -4), .05), (egg((-.150, .310, 0), (.070, .068, .051), 28), .05),
             (cone((-.120, .345, 0), (.100, .349, 0), .034, .034), .04),
             (cone((.105, .322, 0), (.170, .372, 0), .068, .058), .06), (cone((.170, .372, 0), (.214, .408, 0), .058, .044), .04),
             (egg((.158, .300, 0), (.044, .066, .042), 24), .05)]
    for shoulder, elbow, wrist, paw in FORE:
        s = 1 if shoulder[2] > 0 else -1
        parts += [(egg((.104, .292, .036 * s), (.040, .062, .027), -24), .035), (cone(shoulder, elbow, .036, .0265), .035),
                  (cone(add(elbow, (-.008, .010, 0)), elbow, .017, .020), .02),
                  (cone(elbow, wrist, .0235, .0165), .016), (cone(wrist, paw, .0172, .0150), .010)]
    for hip, knee, hock, paw in HIND:
        s = 1 if hip[2] > 0 else -1
        middle = mix(hip, knee, .45)
        parts += [(egg((middle[0] - .010, middle[1], .034 * s), (.052, .078, .031), 27), .040), (cone(hip, knee, .050, .034), .04),
                  (cone(knee, mix(knee, hock, .45), .034, .0255), .028), (cone(mix(knee, hock, .45), hock, .0255, .0150), .018),
                  (cone(mix(knee, hock, .72), add(hock, (-.007, .006, 0)), .008, .0085), .012),       # the tendon above the heel
                  (cone(hock, paw, .0158, .0142), .012)]
    for paw, way in TOES:
        d = unit((way[0], way[1], 0))
        turn = atan2(d[1], d[0]) * 180 / pi
        parts.append((egg(add(paw, mul(d, .006)), (.0195, .0142, .0178), turn), .012))
        for p, _ in toe_places(paw, way): parts.append((egg(p, (.0125, .0098, .0066), turn), .0035))
    return joined(parts)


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


def body_look(p, n):
    if p[1] < .003: return None
    x, y, z = p
    side = 1 if z > 0 else -1
    gap, down, way, fore, front_ = leg_place(p)
    n1, n2 = noise(x * 28, y * 28, z * 28 + 40, 3), noise(x * 60, y * 60, z * 60, 5)
    low = smoothstep(.262, .215, y)
    leg = low * smoothstep(.78, 1.10, down) * smoothstep(.060, .040, gap)                 # 1 on the slim part of a leg
    limb = max(leg, smoothstep(.30, .22, y) * smoothstep(.25, .85, down) * smoothstep(.085, .055, gap))
    thigh = 0 if fore else smoothstep(.36, .27, y) * smoothstep(-.03, -.10, x) * (1 - leg)
    arm = smoothstep(.33, .25, y) * smoothstep(.02, .06, x) * smoothstep(.15, .12, x) * (1 - leg) if fore else 0
    up = clamp((x - .11) / .09) * smoothstep(.29, .35, y)                                  # 0 on the trunk, 1 on the neck
    front = smoothstep(.10, .55, n[0]) * smoothstep(.10, .15, x) * (1 - leg) * (1 - limb)
    belly = smoothstep(-.60, -.92, n[1]) * (1 - limb) * smoothstep(.16, .10, x) * smoothstep(.034, .018, abs(z)) * smoothstep(-.07, .05, x)
    croup = smoothstep(-.12, -.20, x) * (1 - leg)
    # Which way the hair lies.
    flow = (-1, -.22 - .60 * smoothstep(.32, .23, y), 0)
    flow = mix(flow, (-.78, -.62, side * .10), up)
    flow = mix(flow, (-.18, -1, 0), front)
    flow = mix(flow, (-.45, -1, 0), max(thigh, arm) * .75)
    flow = mix(flow, (way[0] - .10, way[1], way[2]), max(leg, limb * .6))
    # How long it is.
    size = lerp(1.02, 1.30, up)
    size = lerp(size, 1.50, front)
    size = lerp(size, .95, belly)
    size = lerp(size, .88, max(thigh, arm))
    size = lerp(size, 1.25, croup * smoothstep(.0, -.5, n[0]))                              # the back of the thighs
    size = lerp(size, .62, limb * (1 - leg))
    behind = smoothstep(-.35, -.85, front_)
    fine = lerp(.42, .27, smoothstep(1.1, 2.1, down)) + .22 * behind * smoothstep(2.2, 1.2, down) + .05 * behind
    size = lerp(size, fine, leg)
    size *= 1 + .20 * n1
    # White bib, belly and the inner sides of the legs.
    throat = smoothstep(.46, .78, dot(n, (.82, -.57, 0)) + .06 * n2 + .16 * smoothstep(.14, .20, x)) * smoothstep(.10, .15, x) * smoothstep(.20, .24, y) * (1 - leg)
    inner = smoothstep(.0, -.6, n[2] * side) * limb * smoothstep(1.7, 1.1, down) * (.40 if fore else .22)
    white = max(throat, .92 * belly, inner)
    # Colors of single hairs: pale undercoat, black-tipped guard hairs along the back, gray on the flanks and the rump.
    any_, more = flick(p, 1, 1), flick(p, 1, 2)
    back = smoothstep(.25, .90, n[1]) * (1 - .5 * up) * smoothstep(.27, .33, y)
    gray = smoothstep(.10, -.16, x) * smoothstep(.20, .28, y) * (1 - limb * .8) * smoothstep(-.6, .0, n[1]) * (.62 + .35 * n1)
    pale = (.05 + .16 * smoothstep(.33, .25, y)) * more + gray * (.14 + .27 * more)
    black = (.12 + .50 * back) * smoothstep(.40, 1.0, any_) + gray * (.12 + .42 * smoothstep(.5, 1.0, any_)) + .10 * back
    coat = 1 - white
    white, black = max(white, pale * coat), min(.55, black) * coat
    # Black stockings that begin at the front of the leg and reach the back farther down.
    edge = down + .22 * front_ + .16 * n2 + .42 * (any_ - .5)
    socks = smoothstep(1.02, 1.72, edge) if fore else smoothstep(1.55, 2.25, edge)
    if not fore: socks = max(socks, .75 * smoothstep(1.35, 1.8, down) * smoothstep(-.3, -.9, front_))
    socks *= leg
    black = max(black, .97 * socks)
    white *= 1 - socks
    lift = lerp(lerp(13, 20, max(up, front)), 17 + 9 * behind, leg)
    kind = 0 if size > .60 else 1
    far = .48 if n[2] < -.2 and z < 0 else 1             # less fur where the picture never looks
    dense = (1.0 + .5 * max(throat, front)) if kind == 0 else lerp(2.1, 3.2, leg)
    if n[2] * side < 0 and x < 0 and y < .24: dense *= 1.6               # the far thigh shows its inner side
    return lay(flow, n, lift), size, white, black, dense * far, kind


# ---- The tail --------------------------------------------------------------
TAIL_PATH = [((.022, .002, 0), .025), ((-.050, -.024, .0), .026), ((-.118, -.084, .004), .032), ((-.192, -.146, .010), .038),
             ((-.272, -.180, .018), .039), ((-.347, -.180, .028), .031), ((-.412, -.159, .038), .016)]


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
    size = lerp(1.10, 1.95, smoothstep(.05, .40, t)) * (1 + .22 * noise(p[0] * 30, p[1] * 30, p[2] * 30, 8))
    size = lerp(size, 1.6, smoothstep(.85, 1, t))
    white = smoothstep(.72, .80, t + .03 * noise(p[0] * 50, p[1] * 50, p[2] * 50, 4))
    any_, more = flick(p, 1, 3), flick(p, 1, 4)
    black = (.10 + .45 * smoothstep(.40, 1, any_)) * smoothstep(.0, .35, t) * (1 - white)
    pale = .22 * more * smoothstep(-.10, .30, t) * (1 - white)
    return lay(add(d, (0, -.12, 0)), n, lerp(22, 25, t)), size, max(white, pale), black, (1.0 if n[2] > -.3 else .6), 0


# ---- The head. Its middle is the skull, the nose points along +X -----------
EYE_OUT = unit((.84, .14, .54))
NOSE = (.1110, -.0110, 0)


def whole_head():
    parts = [(egg((-.008, .004, 0), (.046, .032, .039)), 0), (cone((.026, .002, 0), (.062, -.0060, 0), .0205, .0132), .022),
             (cone((.062, -.0060, 0), (.105, -.0135, 0), .0132, .0086), .014), (cone((.010, -.028, 0), (.093, -.0262, 0), .0135, .0058), .012)]
    for side in (1, -1):
        parts += [(egg((.004, -.012, side * .029), (.036, .025, .021)), .022), (egg((.033, .0190, side * .0190), (.017, .0062, .0110), -20), .012),
                  (egg((.086, -.0170, side * .0064), (.021, .0080, .0068), -4), .009), (egg((.030, -.0065, side * .0245), (.014, .0058, .0085), -10), .010)]
    parts.append((cone((-.026, -.010, 0), (-.046, -.046, 0), .038, .036), .04))
    return joined(parts)


def eye_middle():
    """The place on the skull where the eye comes out."""
    f, p = whole_head(), (.0400, .0085, .0262)
    for _ in range(12): p = sub(p, mul(EYE_OUT, f(p) * .8))
    return p


def head_field():
    """The skull with a shallow dish for each eye."""
    skull = whole_head()
    dishes = [egg(add((EYE[0], EYE[1], EYE[2] * s), mul((EYE_OUT[0], EYE_OUT[1], EYE_OUT[2] * s), .0085)), (.0116, .0106, .0116)) for s in (1, -1)]
    def f(p):
        d = skull(p)
        for dish in dishes: d = -blend(-d, dish(p), .004)
        return d
    return f


EYE = eye_middle()


def eye_place(p, side):
    """Where a point lies in the plane of an eye: toward the nose, and up. 1 is the edge of the lids."""
    out, right, up = eye_axes(side)
    d = sub(p, (EYE[0], EYE[1], EYE[2] * side))
    x, y = dot(d, right), dot(d, up)
    return x, y, hypot(x / .0080, (y + .10 * x) / (.0058 if y > -.10 * x else .0052)), right, up


def head_look(p, n):
    x, y, z = p
    side = 1 if z > 0 else -1
    a = abs(z)

    ex, ey, edge, right, up_ = eye_place(p, side)
    if edge < 1.22 and x > .02: return (-1, 0, 0), .17, 0, 1, 0, 1
    nose = length((x - NOSE[0], (y - NOSE[1]) * 1.15, z * .92))
    n1, any_, more = noise(x * 60, y * 60, z * 60, 2), flick(p, 3, 5), flick(p, 3, 6)
    back = smoothstep(.045, -.015, x)
    # Hair runs from the nose backward, over the crown and down the cheeks.
    flow = add((-1, .06, side * .10), mul((.25, -.50, side * .85), smoothstep(.045, .0, x) * smoothstep(.012, -.012, y)))
    flow = mix(flow, (-.60, -1, side * .1), smoothstep(-.35, -.8, n[1]))
    round_ = smoothstep(1.9, 1.15, edge) * smoothstep(.0, .02, x)               # and around the eyes, away from them
    flow = mix(flow, add(mul(right, ex / .008 - .5), mul(up_, ey / .006)), round_ * .85)
    size = lerp(.155, .24, smoothstep(.085, .02, x))
    size = lerp(size, .42, smoothstep(.022, -.015, x))
    cheek = smoothstep(.022, -.016, x) * smoothstep(.008, -.014, y)
    size = lerp(size, 1.12, cheek)
    size = lerp(size, .85, smoothstep(-.020, -.045, x))
    size = lerp(size, .30, smoothstep(.022, .034, y) * smoothstep(-.045, -.02, x) * (1 - cheek))
    size = max(.150, lerp(size, .150, round_) * (1 + .15 * n1))
    # White: the upper lip, the chin, the cheeks and the throat.
    line = lerp(-.0145, -.0130, smoothstep(.100, .060, x))
    line = lerp(line, -.0055, smoothstep(.040, .005, x)) + .003 * n1
    white = smoothstep(line + .0035, line - .0035, y)
    white = max(white * smoothstep(-.050, -.020, x), white * smoothstep(-.2, -.6, n[1]))
    white = max(white, .9 * smoothstep(.0165, .0125, nose) * smoothstep(-.004, -.010, y))
    over = hypot((x - .037) / .010, (y - .0265) / .0045)                              # pale brows
    white = max(white, .26 * smoothstep(1.5, .3, over) * smoothstep(.008, .014, a) * more)
    # A soft brown line from the inner corner of the eye to the whiskers.
    s, e = (.0520, .0015, .0190), (.0840, -.0105, .0118)
    d = sub(e, s)
    t = clamp(dot(sub((x, y, a), s), d) / dot(d, d))
    far = length(sub((x, y, a), add(s, mul(d, t))))
    tear = smoothstep(.0080, .0015, far) * lerp(.78, .42, t) * (.7 + .6 * any_)
    ring = .85 * smoothstep(1.55, 1.20, edge) * smoothstep(.0, .02, x)
    black = max(tear, ring, .10 + .30 * smoothstep(.6, 1, any_) * (1 - white))
    bridge = smoothstep(.052, .075, x) * smoothstep(-.012, -.004, y)
    black = max(black, .28 * bridge * (.6 + .8 * any_))
    pale = .03 + .18 * more * smoothstep(.045, .0, x) + .08 * more
    white = max(white * (1 - 1.1 * min(.9, tear)), pale * (1 - ring))
    black *= 1 - .9 * white if white > .5 else 1
    kind = 0 if size > .60 else 1
    away = .5 if side < 0 and x < .02 else 1
    if nose < .0098: away, white, black = 0, 0, 1          # the nose itself is bare
    return lay(flow, n, lerp(lerp(11, 20, back), 12, round_)), size, white, black, (1.0 if kind == 0 else lerp(4.6, 2.2, smoothstep(.04, -.01, x))) * away, kind


# ---- Ears: cupped shells with a round edge ----------------------------------
EAR = .070


def ear_middle(a, t, side):
    w = .0300 * max(0, 1 - t ** 1.9) ** .70
    cup = .0135 * (1 - t * .50)
    q = (-(1 - a * a) * cup - .006 * t * t, t * EAR, a * w)             # opens toward +X
    q = rotate(q, (side * 15, 0, 0))
    q = rotate(q, (0, -side * 26, 0))
    return add(q, (-.014 - .010 * t, .016, side * .0275))


def ear_point(phi, t, side):
    """phi goes round the shell: 0 to pi on the hollow side, pi to 2 pi on the back."""
    a = cos(phi)
    q = ear_middle(a, t, side)
    out = unit(rotate(rotate((1, 0, 0), (side * 15, 0, 0)), (0, -side * 26, 0)))
    return add(q, mul(out, .0026 * lerp(1, .7, t) * sin(phi)))


def ear(side):
    """(points, faces) of the hollow side, and of the back."""
    n, rows = 20, 15
    ts = [(j / rows) ** .92 * .985 for j in range(rows + 1)]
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
    out = unit(rotate(rotate((1, 0, 0), (side * 15, 0, 0)), (0, -side * 26, 0)))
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
            return lay(add(along, mul(away, .06)), n, 5), .17 + .02 * any_, 0, .97 * smoothstep(.06, .30, t), 9.0, 1
        if inside:
            inward = smoothstep(.004, .020, edge)
            if edge < .0065: return lay(along, n, 10), .18 + .03 * any_, .42 + .3 * any_, .12 * any_, 6.0, 1
            flow = add(mul(up, .75), mul(away, lerp(-.75, .10, inward)))
            size = lerp(.36, .50, inward) * lerp(1.15, .55, smoothstep(.25, .9, t))
            hollow = smoothstep(.012, .022, edge) * smoothstep(.05, .30, t)
            return lay(flow, n, lerp(20, 30, inward)), size, lerp(.93, .55, hollow) * (.8 + .3 * any_), .52 * hollow * (1 - any_ * .5), 3.2, 1
        dark = smoothstep(.06, .24, t + .06 * noise(p[0] * 80, p[1] * 80, p[2] * 80, 7))
        return lay(up, n, 10), lerp(.30, .20, smoothstep(0, .3, t)), 0, max(.97 * dark, .2 * any_), 2.6, 1
    return look


# ---- Eyes, nose, whiskers ---------------------------------------------------
def eye_axes(side):
    out = (EYE_OUT[0], EYE_OUT[1], EYE_OUT[2] * side)
    right = unit(cross((0, 1, 0), out))
    if right[0] < 0: right = mul(right, -1)       # toward the nose
    up = unit(cross(out, right))
    return out, right, up if up[1] > 0 else mul(up, -1)


EYE_WIDE = .0115                 # half the width of the painted eye


def paint_eye(x, y):
    """The whole eye in one picture: lids, white, iris with a slit pupil. x points to the nose, y up, in meters."""
    lid_x, lid_y = x / .0076, (y + .10 * x) / (.0053 if y > -.10 * x else .0047)
    lid = hypot(lid_x, lid_y * (1 + .22 * abs(lid_x) ** 3))
    r, a = hypot(x - .0004, y), atan2(y, x - .0004)
    streak = .5 + .5 * noise(cos(a) * 9, sin(a) * 9, r * 260, 12)
    iris = mix((.22, .080, .012), (.50, .215, .030), smoothstep(.0052, .0022, r) * .7 + .4 * streak)
    iris = mix(iris, (.045, .018, .006), smoothstep(.0047, .0060, r))                            # dark rim of the iris
    c = mix(iris, (.060, .028, .014), smoothstep(.0059, .0063, r))                               # the little white is brown here
    slit = hypot((x - .0004) / .00105, y / .0040)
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


def face_parts():
    """Slots: 0 eye, 1 highlight, 2 nose, 3 nostril, 4 mouth and whiskers, 5 claws"""
    m = SkinMesh()
    for side in (1, -1): eye(m, side, 0, 1)
    base = joined([(egg((.1085, -.0098, 0), (.0080, .0064, .0092), -14), 0), (egg((.1070, -.0155, 0), (.0064, .0050, .0044)), .005)])
    dents = [egg((.1172, -.0112, s * .0046), (.0030, .0026, .0028)) for s in (1, -1)]
    groove = cone((.1180, -.0115, 0), (.1150, -.0215, 0), .0008, .0007)
    def nose(p):
        d = base(p)
        for h in dents: d = -blend(-d, h(p), .0025)
        return -blend(-d, groove(p), .0012)
    points, faces = polygonize(nose, (.097, -.024, -.0125), (.119, .0000, .0125), .0021)
    m.add(points, faces, [[(points[i][2] / .012, -(points[i][1] + points[i][0] * .5) / .012) for i in f] for f in faces], 2)
    # Nostrils: a round opening that runs out into a slit toward the side.
    for s in (1, -1):
        outline = []
        for k in range(14):
            a = tau * k / 14
            z, y = .0043 + .0021 * cos(a), -.0110 + .0018 * sin(a)
            tail = smoothstep(.55, 1, cos(a))
            outline.append((y - .0014 * tail, s * (z + .0030 * tail)))
        def on_nose(y, z):
            x = .1200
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
        for i in range(6):
            t = i / 5
            p = (lerp(.1095, .062, t), lerp(-.0215, -.0240, sqrt(t)) + .0020 * t * t, side * lerp(.0, .022, t))
            for _ in range(4):
                g = gradient(field, p); p = sub(p, mul(g, field(p) - .0004))
            lip.append(p)
        m.plain(tube(lip, [.0009 * (1 - .3 * i / 5) for i in range(6)], 3), 4)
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


def furred(s, temp, name, surfaces, count, seed, at, rot, each, scale=1, paint=(560, 26000), region=None):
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
    m.add(all_points, all_faces, uvs, 6)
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
    points, faces = polygonize(f, (-.30, .178, -.12), (.29, .47, .12), .0135)
    legs, leg_faces = polygonize(f, (-.30, -.012, -.09), (.24, .196, .09), .0074)
    furred(s, temp, "Fox Body", [(points, faces, f, body_look, .56), (legs, leg_faces, f, body_look, .44)], 3500, 6, FOX, turn, (3.3, 2.1),
           paint=(640, 46000), region=lambda k, p: (k >= len(faces), p[0] > .02, p[2] > 0, p[1] < .06) if p[1] < .235 else p[0] > .02)
    f = tail_field()
    points, faces = polygonize(f, (-.45, -.24, -.06), (.06, .05, .09), .0145)
    furred(s, temp, "Fox Tail", [(points, faces, f, tail_look, 1)], 700, 2, place(TAIL), turn, (1.9, 1.5), paint=(480, 14000))
    f = head_field()
    points, faces = polygonize(f, (-.12, -.12, -.070), (.125, .055, .070), .0068)
    parts = [(points, faces, f, head_look, .74)] + [(*ear(side), None, ear_look(side), .13) for side in (1, -1)]
    at, rot = place(NECK), (0, HEADING + HEAD_TURN, 0)
    furred(s, temp, "Fox Head", parts, 2700, 3, at, rot, (2.6, 1.95), HEAD, (1500, 40000), lambda k, p: (k >= len(faces), p[2] > 0))
    s.mesh("Fox Eyes and Nose", face_parts(), ["Fox Eye", "Eye Light", "Nose", "Nostril", "Whiskers"], at, rot, HEAD)
    s.material("Claws", (.035, .026, .020), .42)
    claws = SkinMesh()
    for paw, way in TOES:
        for p, d in toe_places(paw, way):
            down = (d[1], -d[0], 0)
            path = [add(p, add(mul(d, .009 + .010 * t), mul(down, -.001 + .0050 * t * t))) for t in (0, .5, 1)]
            claws.plain(tube(path, [.0016, .0013, .0008], 4), 0)
    s.mesh("Fox Claws", claws, "Claws", FOX, turn)


# ---- Snow, trees and air ----------------------------------------------------
SUN = -.24                       # angle of the sun left of the middle, seen from the camera
CAMERA, AIM = (.56, .300, 4.95), (-.062, .285, 0)


def on_ground(p): return add(FOX, rotate(p, (0, HEADING, 0)))


PAWS = [on_ground(add(leg[3], (.012, 0, 0))) for leg in (FORE + HIND)[1:]]
TRAIL = []
for step in range(30):           # footprints come in from the left, behind the fox
    d = .30 + step * .145
    a = d * .10
    middle = on_ground((-d, 0, 0))
    side = .042 if step % 2 else -.042
    TRAIL.append((middle[0] - a * a * .9 + side * .5 + .012 * sin(step * 2.3), middle[2] - .55 * a * d * .9 - side * .87 + .01 * cos(step * 3.1) + .16 * smoothstep(1, 4, step)))      # a little nearer than the tail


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
            if d < .16: y += .013 * exp(-((d - .066) / .020) ** 2) - .070 * smoothstep(.054, .024, d)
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
        n = unit((-gx * .55, gy * .55, 1))
        return tuple(v * .5 + .5 for v in n)
    s.tool("image_add", name="Snow Grain", path=write_png(temp / "grain.png", size, size, normal))
    s.material("Snow", (.68, .71, .76), .55, subsurface=.10, subsurfaceColor=[.72, .82, 1])
    s.tool("build_steps", label="Snow grain", steps=[{"op": "material.texture", "materialID": "Snow", "channel": "normal", "imageID": "Snow Grain"}])
    xs = spaced(-14.5, -1.30, .50, 14.5, .040, 9)
    zs = spaced(-14, -.62, .55, 15.5, .040, 10)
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
        base = mix((.74, .68, .58), (.88, .82, .72), noise(x * .09, y * .03, 0, 3) * .5 + .5)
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
    forest(s, temp)
    s.tool("environment_set", preset="studio", backgroundColor=list(SKY), exposureStops=0, ambientIntensity=.22, hdriVisibleInBackground=False)
    away = 30 * sin(SUN), 30 * tan(15 * pi / 180), -30 * cos(SUN)
    s.tool("object_add_light", name="Low Sun", kind="directional", position=[away[0], away[1] + .3, away[2]], target=[0, .3, 0], color=[1, .60, .32], intensity=5.2, castsShadows=True)
    s.tool("add_area_light", name="Rim Glow", position=[-.55, .98, -1.30], target=[-.02, .3, 0], width=2.4, height=.8, color=[1, .56, .24], intensity=13, castsShadows=False)
    s.tool("add_area_light", name="Open Sky", position=[0, 7, -2.5], target=[0, 0, -2.5], width=13, height=13, color=[.80, .87, 1], intensity=1.5, castsShadows=False)
    s.tool("add_area_light", name="Sky Glow", position=[2.6, 2.2, 3.6], target=[.1, .3, 0], width=3.2, height=2.4, color=[.86, .90, 1], intensity=1.3, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="fujiVelvia", bloomEnabled=True, bloomThreshold=1.1, bloomIntensity=.22, vignetteIntensity=.16, ssaoEnabled=True, ssaoRadius=.06, ssaoIntensity=.6)
    # No haze: the finished look was chosen without it, because saved scenes used to lose it.
    s.tool("object_add_camera", name="Long Lens", position=list(CAMERA), target=list(AIM), focalLengthMM=135, setActive=True)
    eye_at = add(on_ground(NECK), rotate(mul(EYE, HEAD), (0, HEADING + HEAD_TURN, 0)))
    focus = length(sub(CAMERA, eye_at))
    s.tool("camera_edit", action="set", camera="Long Lens", blur=True, fStop=2.2, focusDistance=focus)
    s.camera, s.fstop, s.focus = "Long Lens", 2.2, focus
    s.usdz_animation = False
    s.spp = 256
