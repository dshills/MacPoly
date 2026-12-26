"""Shapes, motion and hand-painted pictures for the canyon buggy.

Metres, Y up, the nose toward +Z, its left side toward +X, the ground at Y = 0. Every moving part stands at its own turning axis with
no turn and no scale at rest (only the shock absorbers and the steering column lean), so that a game can drive it.
"""
import hashlib, json, random, shutil, struct, subprocess, uuid, zlib
from array import array
from math import ceil, floor, log2
from core import BINARY, b64
from kit import *

BASE = 1.10                                          # Half the wheelbase.
MIDDLE = .50                                         # Height of the body's own origin, about which it tips.
FRONT, REAR = dict(r=.43, w=.34, x=.84), dict(r=.49, w=.43, x=.88)          # Tyre radius and width, and where the middle of the wheel stands.
ARM_F = ((.25, .47), (.64, .40))                     # Lower front arm: inner and outer joint in X and Y.
ARM_R = ((.43, .50, -.34), (.62, .49, -BASE))        # Trailing arm: front joint and hub.
SHOCK_F = ((.525, .46, BASE), (.39, 1.00, BASE))                # Lower mount on the arm at rest, upper mount on the body.
SHOCK_R = ((.525, .56, -.84), (.425, 1.27, -.67))
LIMIT_F, LIMIT_R = (-.17, .15), (-.23, .19)          # Wheel travel out and in.
SPARE, SPARE_TILT = (0, 1.23, -1.46), 24

CREAM, TEAL, RUBBER, STEEL, ALU, ORANGE, LEATHER, GLASS, BLACK, PLATE, FLAG = range(11)


# ---- A mesh whose copied faces remember their original, so that all copies share one place in the picture ------
class Part(Mesh):
    made = 0

    def __init__(self):
        super().__init__()
        self.source = []                             # For each face: (number of its original, turned over).

    def face(self, corners, slot=0, smooth=True):
        before = len(self.faces)
        super().face(corners, slot, smooth)
        if len(self.faces) > before:
            Part.made += 1
            self.source.append((Part.made, False))

    def join(self, other, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0, slot=None):
        if not hasattr(other, "source"):
            other.source = []
            for _ in other.faces:
                Part.made += 1
                other.source.append((Part.made, False))
        s = (scale,) * 3 if isinstance(scale, (int, float)) else scale
        flip, before = s[0] * s[1] * s[2] < 0, len(self.source)
        super().join(other, at, rot, scale, slot)
        self.source[before:] = [(n, turned != flip) for n, turned in other.source]
        return self


def mirrored(part): return Part().join(part, scale=(-1, 1, 1))


def twins(m, part, at=(0, 0, 0), rot=(0, 0, 0)):
    """Add a part and its mirror image on the other side."""
    one = Part().join(part, at, rot)
    return m.join(one).join(one, scale=(-1, 1, 1))


def ring_loft(m, rings, slot=0, cap=(False, False)):
    """Skin between closed rings of equal length."""
    ids = [[m.point(p) for p in r] for r in rings]
    n = len(rings[0])
    for a, b in zip(ids, ids[1:]):
        for i in range(n): m.face((a[i], a[(i + 1) % n], b[(i + 1) % n], b[i]), slot)
    if cap[0]: m.face(ids[0][::-1], slot)
    if cap[1]: m.face(ids[-1], slot)
    return m


def line(a, b, r, sides=6): return tube([a, b], r, sides)


def bends(points, steps=3, r=.10):
    """A path of straight runs with a round bend at each inner point."""
    out = [points[0]]
    for a, b, c in zip(points, points[1:], points[2:]):
        p, q = add(b, mul(unit(sub(a, b)), min(r, length(sub(a, b)) * .45))), add(b, mul(unit(sub(c, b)), min(r, length(sub(c, b)) * .45)))
        out += [add(add(mul(p, (1 - t) ** 2), mul(b, 2 * t * (1 - t))), mul(q, t * t)) for t in (i / steps for i in range(steps + 1))]
    return out + [points[-1]]


def chamfer(w, h, d, b=.012, slot=0): return box(w, h, d, b, 1, slot)


# ---- Wheels --------------------------------------------------------------
def wheel(r, w, lugs=10, spokes=5):
    """A wheel that turns about X, its outer face toward +X."""
    m, h, lift = Part(), w / 2, .058
    c, rim, pitch = r - lift, r * .56, tau / lugs
    step = Part()                                    # One step of the tread, joined all the way round.
    profile = [(rim, -h * .74), (rim + .05, -h * .98), (c - .05, -h * 1.0), (c, -h * .66), (c, h * .66), (c - .05, h * 1.0), (rim + .05, h * .98), (rim, h * .74)]
    rows = [[(q * cos(a), y, q * sin(a)) for a in (pitch * k / 2 for k in (2, 1, 0))] for q, y in profile]
    step.grid(rows, slot=RUBBER)
    for e in (-1, 1):                                # Two chunky blocks a little apart, that lean like an arrow and wrap the shoulder.
        mid, cuts = pitch * (.5 + .09 * e), []
        for y, top, foot, wide, lean in ((.012, r, c - .01, .22, .14), (h * .62, r, c - .01, .265, -.02), (h * 1.07, r - .085, c - .10, .265, -.06)):
            a, k = mid + pitch * lean, pitch * wide
            cuts.append([(q * cos(b), e * y, q * sin(b)) for q, b in ((foot, a - k), (top, a - k * .74), (top, a + k * .74), (foot, a + k))])
        ids = [[step.point(p) for p in row] for row in cuts]
        for p, q in zip(ids, ids[1:]):
            for n in range(3):
                f = (p[n], p[n + 1], q[n + 1], q[n])
                step.face(f if e < 0 else f[::-1], RUBBER)
        for f, turn in ((ids[0], e > 0), (ids[-1], e < 0)): step.face(f if turn else f[::-1], RUBBER)
    for i in range(lugs): m.join(step, rot=(0, 360 * i / lugs, 0))
    m.join(lathe([(rim - .055, h * .30), (rim - .03, h * .84), (rim + .012, h * .90), (rim + .012, h * .70)][::-1], 20, CREAM, crease=30))
    m.join(lathe([(0, h * .16), (rim, h * .16)][::-1], 10, STEEL)).join(lathe([(0, -h * .5), (rim + .01, -h * .5)], 10, STEEL))
    s = Part().join(prism([(.05, -.052), (rim - .035, -.032), (rim - .035, .032), (.05, .052)], .05), rot=(90, 0, 0), slot=CREAM)
    s.bend(lambda x, y, z: (x, y + h * (.50 if x < .1 else .36), z))
    for i in range(spokes): m.join(s, rot=(0, 360 * i / spokes, 0))
    m.join(cylinder(.078, .10, 10, .055), (0, h * .32, 0), slot=ORANGE)
    return Part().join(m, rot=(0, 0, -90))


# ---- Body ----------------------------------------------------------------
def hull():
    """The painted tub: a blunt nose with a ridge, a raised dash, an open cockpit and a high tail."""
    m = Part()
    # Z, bottom, half widths at the bottom, the belly and the shoulder, heights of the belly and the shoulder, then edge and middle of the top.
    rows = [(1.50, .52, .20, .27, .25, .54, .66, .20, .70, .725), (1.46, .46, .24, .31, .28, .54, .72, .22, .755, .795), (1.24, .38, .27, .35, .30, .55, .80, .20, .855, .905),
            (.92, .34, .29, .37, .31, .56, .88, .20, .94, .99), (.60, .345, .33, .46, .40, .58, .94, .24, 1.01, 1.06), (.34, .36, .37, .56, .48, .60, .97, .27, 1.07, 1.12),
            (.27, .365, .38, .575, .49, .60, .97, .31, .93, .91), (.24, .37, .38, .575, .495, .60, .96, .40, .44, .42), (-.10, .40, .38, .58, .51, .62, .92, .42, .44, .42),
            (-.40, .44, .37, .55, .50, .66, 1.00, .42, .46, .44), (-.44, .445, .37, .54, .49, .66, 1.01, .36, 1.02, 1.02), (-.54, .50, .34, .46, .40, .68, 1.00, .30, 1.02, 1.02)]
    rings = []
    for z, yb, wb, wm, ws, ym, ys, we, ye, yt in rows:
        half = [(wb, yb), (wm - .015, ym - .07), (wm, ym + .02), (ws + .02, ys - .05), (ws - .02, ys), (we, ye)]
        rings.append([(0, yt, z)] + [(x, y, z) for x, y in half[::-1]] + [(0, yb, z)])
    side = Part()                                    # The left half. The right one is its mirror image and shares its place in the picture.
    ids = [[side.point(p) for p in r] for r in rings]
    for k, (a, b) in enumerate(zip(ids, ids[1:])):
        for i in range(7): side.face((a[i], a[i + 1], b[i + 1], b[i]), BLACK if 6 <= k <= 8 and i < 2 else CREAM)
    side.face(ids[0][::-1], CREAM), side.face(ids[-1], BLACK)
    twins(m, side)
    blade = [(1.00, .96), (.50, 1.04), (.36, 1.09), (.40, 1.19), (.62, 1.145), (.90, 1.055)]                              # A low blade on the ridge.
    m.join(prism([(-z, y) for z, y in blade], .055), rot=(0, 90, 0), slot=TEAL)
    twins(m, Part().join(prism([(-.46, .50), (.20, .47), (.32, .58), (.14, .66), (-.32, .68), (-.46, .62)], .16), slot=TEAL), (.61, 0, 0), (0, -90, 0))      # Side ledges.
    def mouth(z, x0, x1, y0, y1, lean=0.0): return [(x1, y0 + .02, z - lean), (x1, y1 - .02, z + lean), (x0, y1, z + lean), (x0, y0, z - lean)]
    scoop = Part()                                                                                                       # Air scoops in front of the rear wheels.
    ring_loft(scoop, [mouth(-.62, .40, .43, .84, .96), mouth(-.44, .44, .635, .77, 1.01), mouth(-.22, .44, .655, .755, 1.015, .035), mouth(-.225, .46, .635, .78, .99, .035)], TEAL, (True, False))
    ring_loft(scoop, [mouth(-.225, .46, .635, .78, .99, .035), mouth(-.36, .48, .60, .81, .96)], BLACK, (False, True))
    twins(m, scoop)
    return m


def cage():
    """The roll cage. Two long rails sweep from the nose over the roof to the tail."""
    m, r = Part(), .030
    rail = bends([(.27, .84, 1.12), (.43, 1.01, .40), (.37, 1.62, .02), (.37, 1.71, -.40), (.36, 1.22, -1.14), (.30, .80, -1.27)], 2, .12)
    twins(m, tube(rail, r, 6, CREAM))
    twins(m, tube(bends([(.50, .62, -.50), (.52, 1.05, -.52), (.375, 1.69, -.43)], 1, .1), r, 6, CREAM))                     # Main hoop.
    twins(m, tube([(.435, 1.40, -.475), (.425, 1.34, -.67), (.36, 1.21, -1.13)], r * .85, 5, CREAM))                                 # Rear stay, which holds the rear springs.
    twins(m, tube([(.445, 1.04, .34), (.505, 1.12, -.10), (.51, 1.16, -.50)], r * .85, 5, CREAM))                             # Shoulder bar.
    for x, y, z in ((.37, 1.62, .02), (.37, 1.705, -.39), (.36, 1.20, -1.13), (.30, .82, -1.265)): m.join(line((-x, y, z), (x, y, z), r, 6), slot=CREAM)
    m.join(line((-.46, 1.06, -.51), (.375, 1.66, -.43), r * .8, 5), slot=CREAM)
    twins(m, Part().join(tube(bends([(.29, .42, 1.20), (.34, .44, 1.60), (.31, .69, 1.70), (.25, .77, 1.36)], 2, .08), r, 6), slot=STEEL))      # Bumper hoops.
    for y, z in ((.45, 1.60), (.66, 1.685)): m.join(line((-.33, y, z), (.33, y, z), r * 1.1, 6), slot=STEEL)
    # Front spring towers. The eye of each rod turns between two cheeks, inside a cap.
    twins(m, Part().join(tube([(.25, .84, BASE), (.27, 1.04, BASE), (.39, 1.06, BASE)], .032, 5), slot=CREAM)), m.join(line((-.27, 1.04, BASE), (.27, 1.04, BASE), .028, 5), slot=CREAM)
    for low, high in (SHOCK_F, SHOCK_R):
        cup = Part()
        for e in (-1, 1): cup.join(box(.13, .115, .016), (0, -.055, e * .038), slot=STEEL)
        cup.join(chamfer(.14, .022, .10, .008), (0, .052, 0), slot=STEEL)
        twins(m, cup, high, aim(low, high))
    m.join(chamfer(.80, .035, .34, .012), (0, 1.685, -.20), (-12, 0, 0), slot=TEAL)
    twins(m, Part().join(line((.0, 1.02, -1.20), (.0, 1.26, -1.40), .026, 5), slot=STEEL), (.10, 0, 0))                      # Carrier of the spare wheel.
    m.join(cylinder(.075, .10, 8), add(SPARE, (0, -.045, .115)), (90 + SPARE_TILT, 0, 0), slot=STEEL)
    return m


def seat():
    m = Part().join(chamfer(.42, .12, .44, .04), (0, .44, -.06), (-8, 0, 0), slot=LEATHER)
    back = Part().join(chamfer(.40, .64, .11, .04), slot=LEATHER).join(chamfer(.27, .20, .13, .045), (0, .67, .02), slot=LEATHER)
    twins(back, Part().join(chamfer(.07, .44, .20, .03), slot=LEATHER), (.20, .06, .06))
    return m.join(back, (0, .50, -.26), (-12, 0, 0))


def engine():
    """A small V engine with four intake horns and two pipes. Origin at its foot."""
    m = Part().join(chamfer(.34, .34, .56, .05), slot=STEEL).join(chamfer(.22, .10, .50, .02), (0, .33, 0), slot=ALU)
    head = Part()
    for k in range(4): head.join(box(.23 - .012 * k, .030, .50), (0, .055 * k, 0), slot=ALU)
    head.join(box(.17, .20, .44), slot=STEEL).join(chamfer(.20, .075, .46, .025), (0, .20, 0), slot=ORANGE)
    twins(m, head, (.105, .24, 0), (0, 0, -34))
    pipe = bends([(.26, .30, -.02), (.43, .20, -.12), (.53, .20, -.40), (.545, .50, -.74)], 2, .10)
    twins(m, Part().join(tube(pipe, [.046] * (len(pipe) - 1) + [.078], 7), slot=ALU))
    horn = Part().join(lathe([(.034, 0), (.038, .20), (.072, .27), (.034, .23)], 8), slot=ALU)
    for z in (-.12, .12): twins(m, horn, (.075, .42, z), (0, 0, -9))
    return m.join(cylinder(.12, .05, 12), (0, .17, -.28), (-90, 0, 0), slot=ALU).join(cylinder(.055, .06, 8), (.10, .33, -.28), (-90, 0, 0), slot=ORANGE)


def lamp(r=.095, sides=14):
    """A round lamp that shines toward +Z, on a short foot."""
    m = Part().join(lathe([(0, -.085), (r * .45, -.085), (r * .92, -.04), (r, .035), (r * .86, .035), (r * .84, .022)], sides, STEEL, crease=40), rot=(90, 0, 0))
    m.join(lathe([(r * .85, .022), (r * .5, .042), (0, .05)], sides, GLASS), rot=(90, 0, 0))
    return m.join(box(.035, r + .02, .035), (0, -r - .035, -.02), slot=STEEL)


def jerry_can():
    m = Part().join(chamfer(.12, .30, .25, .03), slot=TEAL)
    m.join(prism([(-.07, -.08), (.07, -.08), (.07, .08), (-.07, .08)], .132), (0, .155, 0), (0, 90, 0), slot=TEAL)
    for x in (-.03, .03): m.join(box(.018, .026, .12), (x, .33, -.025), slot=STEEL)
    for z in (-.08, .03): m.join(box(.078, .05, .02), (0, .29, z), slot=STEEL)
    return m.join(cylinder(.028, .045, 8), (0, .288, .085), (25, 0, 0), slot=ORANGE)


def bottle():
    """A small pressure bottle that lies along Z."""
    return Part().join(lathe([(0, 0), (.06, .0), (.078, .03), (.078, .30), (.05, .36), (.025, .37), (.025, .41), (0, .41)], 10), (0, 0, -.2), (90, 0, 0), slot=ORANGE)


def body():
    """Everything that is fixed to the body, as one mesh about its own origin."""
    _hull[0] = Part.made
    m = Part().join(hull())
    _hull[1] = Part.made
    m.join(cage()).join(seat()).join(engine(), (0, .60, -.88))
    small, big = lamp(), lamp(.105)
    for i in range(5): m.join(small, ((i - 2) * .172, 1.80 - .012 * (i - 2) ** 2, .02 - .012 * (i - 2) ** 2))
    twins(m, big, (.235, .915, 1.36))
    m.join(jerry_can(), (.615, .665, -.03)), m.join(bottle(), (-.615, .74, -.06))
    m.join(chamfer(.34, .21, .022, .007), (0, .475, 1.725), (-16, 0, 0), slot=PLATE)                                          # The number plate.
    return Part().join(m, (0, -MIDDLE, 0))


# ---- Moving parts --------------------------------------------------------
def steering_wheel(r=.165):
    """Turns about its own Y axis."""
    m = Part().join(torus(r, .018, 14, 5), slot=LEATHER)
    for a in (90, 210, 330): m.join(Part().join(box(.035, .012, r), (0, -.006, r / 2), slot=ALU), rot=(0, a, 0))
    return m.join(cylinder(.045, .03, 8), (0, -.012, 0), slot=ORANGE)


WHIP, WIND = .94, .38
def antenna(): return Part().join(tube([(0, WHIP * t, -WIND * t * t) for t in (0, .2, .4, .6, .8, 1)], [.022, .014, .012, .011, .010, .008], 4), slot=STEEL)


FLAGS, FLAG_LONG, FLAG_HIGH = 4, .13, .29
def flag(k):
    """One of the hinged pieces of the pennant. It hangs on the line X = Z = 0 and reaches toward -Z, where the next piece follows."""
    m, t = Part(), .004
    a, b, z = FLAG_HIGH / 2 * (1 - .09 * k), FLAG_HIGH / 2 * (1 - .09 * (k + 1)), -FLAG_LONG
    for e in (-1, 1):
        rim = [(e * t, a, 0), (e * t, b, z), (e * t, 0, z * (.45 if k == FLAGS - 1 else 1)), (e * t, -b, z), (e * t, -a, 0), (e * t, 0, 0)]
        ids = [m.point(p) for p in rim]
        for f in ((0, 1, 2, 5), (5, 2, 3, 4)): m.face([ids[i] for i in (f if e < 0 else f[::-1])], FLAG)
    return m


def coil(size, radius, wire, turns):
    """A coil spring from Y = 0 to Y = size. It is squeezed by its Y scale. Every turn shares one strip of the picture."""
    n, sides, m = turns * 7, 4, Part()
    spring = tube([(radius * cos(tau * turns * i / n), wire + (size - 2 * wire) * i / n, radius * sin(tau * turns * i / n)) for i in range(n + 1)], wire, sides, ORANGE)
    m.join(spring)
    m.source = [m.source[i % sides] if i < n * sides else s for i, s in enumerate(m.source)]
    return m


def damper(size, r=.036):
    """Lower half of a shock absorber, from Y = 0 up."""
    return Part().join(lathe([(0, -.03), (r * .9, -.03), (r * .9, .05), (r * 2.0, .055), (r * 2.0, .085), (r, .09), (r, size), (0, size)], 7, crease=30), slot=STEEL)


def rod(size, r=.018):
    """Upper half: it hangs from Y = 0 down."""
    return Part().join(lathe([(0, -size), (r, -size), (r, -.075), (r * 4.0, -.07), (r * 4.0, -.04), (r * 1.6, -.03), (r * 1.6, .03), (0, .03)], 7, crease=30), slot=ALU)


def front_arm(upper=False):
    """A wishbone toward +X. The spring passes between the legs of the upper one. Its inner joint, about which it turns, is the origin."""
    (xi, yi), (xo, yo) = ARM_F
    l, d, m = xo - xi, yo - yi, Part()
    if upper: l, d = l * .93, d * .93
    for e in (-1, 1): m.join(line((0, 0, e * (.19 if upper else .15)), (l, d, e * (.085 if upper else .02)), .024, 5), slot=TEAL)
    t, w = (1, .085) if upper else (.705, .07)
    return m.join(line((l * t, d * t, -w), (l * t, d * t, w), .022, 4), slot=TEAL)


def upright():
    """Carries the front wheel and turns about Y to steer. Origin at the middle of the wheel."""
    m, x = Part(), ARM_F[1][0] - FRONT["x"]
    m.join(chamfer(.07, .30, .10, .02), (x, -.09, 0), slot=STEEL).join(cylinder(.05, .19, 7), (x, 0, 0), (0, 0, -90), slot=ALU)
    return m.join(box(.03, .03, .16), (x - .01, .02, -.10), slot=STEEL)


def trailing_arm():
    """The deep rear arm from its front joint (the origin) back to the hub, with the small mudguard that rides along with the wheel."""
    a, m = sub(ARM_R[1], ARM_R[0]), Part()
    for y, r in ((0, .036), (.10, .024)): m.join(tube([(0, 0, 0), (a[0] * .45, a[1] * .45 + y, a[2] * .5), (a[0], a[1] + y * .5, a[2])], r, 6), slot=TEAL)
    m.join(cylinder(.075, .10, 8), (a[0] - .06, a[1], a[2]), (0, 0, -90), slot=STEEL).join(cylinder(.042, .12, 6), (-.06, 0, 0), (0, 0, -90), slot=STEEL)
    m.join(line((a[0] - .10, a[1] + .03, SHOCK_R[0][2] - ARM_R[0][2]), (a[0] - .02, a[1] + .02, SHOCK_R[0][2] - ARM_R[0][2]), .03, 5), slot=STEEL)      # Foot of the spring.
    hub, r, x0, x1 = (0, REAR["r"] - ARM_R[0][1], ARM_R[1][2] - ARM_R[0][2]), REAR["r"] + .055, .625 - ARM_R[0][0], 1.085 - ARM_R[0][0]
    rows = []
    for i in range(7):                               # Over the top of the wheel and down behind it.
        t = i / 6
        b, e = lerp(72, 158, t) * pi / 180, .03 * (1 - 2 * abs(t - .5)) + .045
        def at(x, q): return (x, hub[1] + q * sin(b), hub[2] + q * cos(b))
        rows.append([at(x0, r - .02), at(x0 + .02, r + .014), at((x0 + x1) / 2, r + .03), at(x1 - .05, r + .014), at(x1, r - e), at(x1 - .015, r - e), at(x1 - .06, r), at((x0 + x1) / 2, r + .012), at(x0 + .025, r)])
    ring_loft(m, rows, TEAL, (True, True))
    for b in (88, 128):                              # Its struts, inside the wheel.
        q = r + .004
        m.join(line((a[0] - .005, a[1], a[2]), (x0 + .012, hub[1] + q * sin(b * pi / 180), hub[2] + q * cos(b * pi / 180)), .014, 4), slot=STEEL)
    return m


# ---- The parts and how they hang together --------------------------------
def shift(p): return (p[0], p[1] - MIDDLE, p[2])
def long(shock): return length(sub(shock[1], shock[0]))


FOOT = .075                                          # The spring stands this far above the lower mount and ends this far below the upper one.
COIL = {"f": long(SHOCK_F) - FOOT * 2 + .005, "r": long(SHOCK_R) - FOOT * 2 + .005}
SHAPES = {
    "body": body, "wheel f": lambda: wheel(FRONT["r"], FRONT["w"]), "wheel r": lambda: wheel(REAR["r"], REAR["w"]), "arm": front_arm, "arm up": lambda: front_arm(True), "upright": upright, "trailing": trailing_arm,
    "damper f": lambda: damper(.30), "damper r": lambda: damper(.42), "rod f": lambda: rod(.33), "rod r": lambda: rod(.44), "coil f": lambda: coil(COIL["f"], .075, .016, 5), "coil r": lambda: coil(COIL["r"], .088, .019, 6),
    "steering": steering_wheel, "antenna": antenna, **{f"flag {k + 1}": (lambda k=k: flag(k)) for k in range(FLAGS)}}
_made = {}


def shape(name):
    if name not in _made: _made[name] = mirrored(shape(name[1:])) if name[0] == "-" else SHAPES[name]()
    return _made[name]


def aim(a, b):
    """Turn about X, then Z, that points +Y from a to b."""
    d = unit(sub(b, a))
    return (atan2(d[2], sqrt(1 - d[2] ** 2)) * 180 / pi, 0, -atan2(d[0], d[1]) * 180 / pi)


def parts():
    """[(name, shape, parent, place in the parent, turn)] at rest. "-" before a shape means its mirror image."""
    out = [("Body", "body", "Canyon Buggy", (0, MIDDLE, 0), (0, 0, 0)), ("Spare Wheel", "wheel f", "Body", shift(SPARE), (0, 90, SPARE_TILT)),
           ("Steering Wheel", "steering", "Body", shift((0, 1.08, .13)), (-62, 0, 0)), ("Antenna", "antenna", "Body", shift((-.375, 1.70, -.42)), (0, 0, 0))]
    t = .90
    out += [(f"Flag {k + 1}", f"flag {k + 1}", f"Flag {k}" if k else "Antenna", (0, 0, -FLAG_LONG) if k else (0, WHIP * t, -WIND * t * t), (0, 0, 0)) for k in range(FLAGS)]
    for e, side, m in ((1, "L", ""), (-1, "R", "-")):
        (xi, yi), _ = ARM_F
        def flip(p): return (e * p[0], *p[1:])
        out += [(f"Upright F{side}", m + "upright", "Body", shift((e * FRONT["x"], FRONT["r"], BASE)), (0, 0, 0)), (f"Wheel F{side}", m + "wheel f", f"Upright F{side}", (0, 0, 0), (0, 0, 0)),
                (f"Lower Arm F{side}", m + "arm", "Body", shift((e * xi, yi, BASE)), (0, 0, 0)), (f"Upper Arm F{side}", m + "arm up", "Body", shift((e * xi, yi + .15, BASE)), (0, 0, 0)),
                (f"Trailing Arm R{side}", m + "trailing", "Body", shift(flip(ARM_R[0])), (0, 0, 0)),
                (f"Wheel R{side}", m + "wheel r", f"Trailing Arm R{side}", (e * (REAR["x"] - ARM_R[0][0]), REAR["r"] - ARM_R[0][1], ARM_R[1][2] - ARM_R[0][2]), (0, 0, 0))]
        for end, shock, k in (("F", SHOCK_F, "f"), ("R", SHOCK_R, "r")):
            low, high = flip(shock[0]), flip(shock[1])
            turn = aim(low, high)
            out += [(f"Damper {end}{side}", "damper " + k, "Body", shift(low), turn), (f"Rod {end}{side}", "rod " + k, "Body", shift(high), turn), (f"Spring {end}{side}", "coil " + k, f"Damper {end}{side}", (0, FOOT, 0), (0, 0, 0))]
    return out


def asin_(v): return atan2(v, sqrt(max(0, 1 - v * v)))


def pose(y=0.0, pitch=0.0, roll=0.0, ground=(0, 0, 0, 0), steer=0.0, spin=(0.0, 0.0), flutter=None, sway=0.0):
    """What differs from rest: {name: {"translation" | "rotation" | "scale": value}}.
    y lifts the body, pitch raises the nose, roll leans to its left side (degrees). ground: height below the wheels FL, FR, RL, RR.
    Each wheel follows the ground as far as its springs allow. spin: degrees that the front and rear wheels have rolled."""
    out = {"Body": {"translation": (0, MIDDLE + y, 0), "rotation": (-pitch, 0, -roll)}}
    def world(p): return rotate(p, (-pitch, 0, -roll))
    lift = world((0, 1, 0))[1]
    for i, (e, side) in enumerate(((1, "L"), (-1, "R"))):
        def travel(g, w, z, limit):
            now = MIDDLE + y + world((e * w["x"], w["r"] - MIDDLE, z))[1]
            return clamp((w["r"] + g - now) / lift, *limit)
        up = travel(ground[i], FRONT, BASE, LIMIT_F)                    # Front: the arms turn about Z, the upright stays upright.
        (xi, yi), (xo, yo) = ARM_F
        l = hypot(xo - xi, yo - yi)
        a0 = asin_((yo - yi) / l)
        a = asin_(clamp((yo - yi + up) / l, -1, 1))
        out[f"Upright F{side}"] = {"translation": shift((e * (FRONT["x"] + l * (cos(a) - cos(a0))), FRONT["r"] + up, BASE)), "rotation": (0, steer, 0)}
        out[f"Wheel F{side}"] = {"rotation": (spin[0], 0, 0)}
        turn = (a - a0) * 180 / pi
        for name in ("Lower", "Upper"): out[f"{name} Arm F{side}"] = {"rotation": (0, 0, e * turn)}
        foot = add(rotate(sub(SHOCK_F[0], (xi, yi, 0)), (0, 0, turn)), (xi, yi, 0))
        shock(out, f"F{side}", e, foot, SHOCK_F[1], "f")
        up = travel(ground[2 + i], REAR, -BASE, LIMIT_R)                # Rear: the arm turns about X.
        d = (0, REAR["r"] - ARM_R[0][1], ARM_R[1][2] - ARM_R[0][2])
        l = hypot(d[1], d[2])
        turn = (asin_(clamp((d[1] + up) / l, -1, 1)) - asin_(d[1] / l)) * 180 / pi
        out[f"Trailing Arm R{side}"] = {"rotation": (turn, 0, 0)}
        out[f"Wheel R{side}"] = {"rotation": (spin[1] - turn, 0, 0)}
        shock(out, f"R{side}", e, add(rotate(sub(SHOCK_R[0], ARM_R[0]), (turn, 0, 0)), ARM_R[0]), SHOCK_R[1], "r")
    out["Steering Wheel"] = {"rotation": (-62, 0, 0), "spin": -steer * 4}
    out["Antenna"] = {"rotation": (sway, 0, 0)}
    if flutter:
        for k in range(FLAGS): out[f"Flag {k + 1}"] = {"rotation": (0, flutter[k], 0)}
    return out


def shock(out, name, e, low, high, kind):
    low, high = (e * low[0], *low[1:]), (e * high[0], *high[1:])
    turn = aim(low, high)
    out[f"Damper {name}"] = {"translation": shift(low), "rotation": turn}
    out[f"Rod {name}"] = {"rotation": turn}
    out[f"Spring {name}"] = {"scale": (1, (length(sub(high, low)) - FOOT * 2 + .005) / COIL[kind], 1)}


# ---- Motion --------------------------------------------------------------
FPS = 30
ROLL = (3.2, 2.8)                                    # Turns of the front and rear wheels over the same way, 8.6 m: no slip. A wheel looks the same after each fifth of a turn, so both end where they began.
# At most 11.5 degrees from picture to picture, below a third of the 36 between two blocks of the tread. Faster wheels seem to stand still or creep backward.


def flow(keys, t):
    """A smooth line through (time, value) pairs, level at both ends."""
    if t <= keys[0][0]: return keys[0][1]
    if t >= keys[-1][0]: return keys[-1][1]
    i = max(k for k in range(len(keys) - 1) if keys[k][0] <= t)
    def slope(k): return 0.0 if k in (0, len(keys) - 1) else (keys[k + 1][1] - keys[k - 1][1]) / (keys[k + 1][0] - keys[k - 1][0])
    (a, p), (b, q) = keys[i], keys[i + 1]
    h, u = b - a, (t - a) / (b - a)
    return p * (1 + 2 * u) * (1 - u) ** 2 + slope(i) * h * u * (1 - u) ** 2 + q * u * u * (3 - 2 * u) + slope(i + 1) * h * u * u * (u - 1)


def waves(t, turns, size):
    """The pennant: a wave that runs out along its four pieces. t from 0 to 1 is one loop."""
    return [size * (.35 + .22 * k) * sin(tau * turns * t - 1.25 * k) for k in range(FLAGS)]


def idle(f, n):
    t = f / n                                        # The engine shakes fast and small, over one slow breath.
    return dict(y=.0035 * sin(tau * 15 * t) + .004 * sin(tau * t), roll=.32 * sin(tau * 15 * t + 1) + .15 * sin(tau * 2 * t), pitch=.10 * sin(tau * 10 * t),
                flutter=waves(t, 2, 22), sway=1.6 * sin(tau * 2 * t))


def bump(way, side):
    """Height of the ground, never below zero, that repeats after one loop."""
    return .042 * max(0, sin(tau * 2 * way + side * .9)) ** 2 + .034 * max(0, sin(tau * 3 * way + 2 - side * 1.4)) ** 2 + .020 * max(0, sin(tau * 5 * way + side)) ** 2


def drive(f, n):
    t, lag = f / n, 2 * BASE / (ROLL[0] * tau * FRONT["r"])
    ground = [bump(t, 0), bump(t, 1), bump(t - lag, 0), bump(t - lag, 1)]
    late = [bump(t - .012 - d, k) for d, k in ((0, 0), (0, 1), (lag, 0), (lag, 1))]
    return dict(y=.55 * sum(late) / 4, pitch=.62 * ((late[0] + late[1]) - (late[2] + late[3])) / 2 / (2 * BASE) * 180 / pi, roll=-.6 * ((late[0] + late[2]) - (late[1] + late[3])) / 2 / 1.7 * 180 / pi,
                ground=ground, spin=(360 * ROLL[0] * t, 360 * ROLL[1] * t), flutter=waves(t, 8, 30), sway=-5 + 2.2 * sin(tau * 5 * t), steer=1.2 * sin(tau * 2 * t))


AIR = dict(y=.27, pitch=2.0)                         # The pose in the air, in which "Jump" ends and "Landing" begins. A game adds the flight itself.


def jump(f, n):
    return dict(y=flow([(0, 0), (6, -.13), (12, .16), (17, AIR["y"]), (n, AIR["y"])], f), pitch=flow([(0, 0), (6, -1.2), (12, 4.5), (18, 2.6), (n, AIR["pitch"])], f),
                spin=(360 * .6 * f / n,) * 2, flutter=waves(f / n, 3, 34), sway=flow([(0, 0), (6, 5), (13, -9), (n, 0)], f))


def landing(f, n):
    return dict(y=flow([(0, AIR["y"]), (4, -.13), (8, -.14), (14, .055), (20, -.035), (26, .012), (n, 0)], f), pitch=flow([(0, AIR["pitch"]), (4, 1.0), (9, -1.6), (15, .9), (21, -.4), (n, 0)], f),
                spin=(360 * .8 * f / n,) * 2, flutter=waves(f / n, 3, 30), sway=flow([(0, 0), (6, 13), (13, -8), (20, 4), (n, 0)], f))


def dune(f, n):
    """The show clip: over the crest of a dune, a moment in the air, the springs take the landing and swing out."""
    t = f / n
    y = flow([(0, 0), (8, -.055), (15, -.125), (22, .09), (30, .37), (35, .42), (40, .36), (47, .06), (51, -.135), (55, -.145), (63, .085), (72, -.055), (81, .03), (89, -.012), (n, 0)], f)
    pitch = flow([(0, 0), (8, 1.0), (15, 4.2), (22, 9.5), (30, 8), (38, 2.5), (47, -1.8), (52, .4), (57, -2.2), (65, 1.7), (74, -.9), (83, .4), (n, 0)], f)
    roll = flow([(0, 0), (20, -1.2), (34, 3.2), (47, 1.8), (55, -1.6), (65, 1.1), (75, -.5), (n, 0)], f)
    steer = flow([(0, 18), (16, 14), (32, 3), (46, 10), (60, 23), (76, 16), (n, 18)], f)
    return dict(y=y, pitch=pitch, roll=roll, steer=steer, spin=(360 * ROLL[0] * t, 360 * ROLL[1] * t), flutter=waves(t, 9, 32), sway=flow([(0, -4), (16, 4), (26, -13), (40, 2), (52, 15), (60, -12), (70, 6), (80, -7), (n, -4)], f))


CLIPS = {"Idle": (idle, 60, 1), "Drive": (drive, 100, 2), "Jump": (jump, 24, 1), "Landing": (landing, 32, 1), "Dune Bounce": (dune, 100, 2)}          # Motion, frames, step between keys.


def quaternion(degrees):
    q = (0.0, 0.0, 0.0, 1.0)
    for axis, a in enumerate(degrees):               # About X first, then Y, then Z.
        r = [0.0, 0.0, 0.0, cos(a * pi / 360)]
        r[axis] = sin(a * pi / 360)
        q = product(r, q)
    return q


def product(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx, aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz)


def curves(clip):
    """{(object, channel): [(frame, value)]}. What stands still in a clip gets one key at each end, so that no clip leaves a trace in the next."""
    motion, n, step = CLIPS[clip]
    out = {}
    for f in range(0, n + 1, step):
        for name, change in pose(**motion(f, n)).items():
            for channel in ("translation", "rotation", "scale"):
                if channel not in change: continue
                v = change[channel]
                if channel == "rotation":
                    v = quaternion(v)
                    if "spin" in change: v = product(v, quaternion((0, change["spin"], 0)))
                    before = out.get((name, channel))
                    if before and sum(a * b for a, b in zip(before[-1][1], v)) < 0: v = tuple(-c for c in v)
                out.setdefault((name, channel), []).append((f, tuple(round(c, 5) for c in v)))
    return {k: thinned(v) for k, v in out.items()}


def thinned(keys, off=.0009):
    """Leave out keys that a straight line between their neighbours meets anyway. A turn stays below 100 degrees from key to key."""
    kept, start = [keys[0]], 0
    for i in range(2, len(keys)):
        (f0, a), (f1, b) = keys[start], keys[i]
        def misses(k):
            u = (keys[k][0] - f0) / (f1 - f0)
            return max(abs(p + (q - p) * u - r) for p, q, r in zip(a, b, keys[k][1])) > off
        if (len(a) == 4 and sum(p * q for p, q in zip(a, b)) < .65) or any(misses(k) for k in range(start + 1, i)):
            start = i - 1
            kept.append(keys[start])
    return kept + [keys[-1]]


# ---- Into the app --------------------------------------------------------
def finish(part, layout=None, hard=32):
    """Weld a part, split what is strongly bent, and find its hard edges, where smooth shading stops. The surface stays whole, so that
    lower detail levels do not tear. layout: {number of a face: [corner places in the picture]}. Returns points, faces, places and hard edges."""
    where, ids, faces, uvs, slots = {}, [], [], [], []
    for p in part.points: ids.append(where.setdefault(tuple(round(c, 4) for c in p), len(where)))
    points = list(where)
    for f, slot, (n, turned) in zip(part.faces, part.slots, part.source):
        place = layout[n] if layout else [(p[0] * .1 % 1, p[2] * .1 % 1) for p in (points[ids[i]] for i in f)]
        if layout and turned: place = place[::-1]
        ring = [(ids[i], w) for i, w in zip(f, place)]
        ring = [c for c, before in zip(ring, ring[-1:] + ring[:-1]) if c[0] != before[0]]
        if len({c[0] for c in ring}) < 3: continue
        pieces = [ring]
        if len(ring) == 4:
            p = [points[c[0]] for c in ring]
            if dot(flat(p[:3]), flat([p[0], p[2], p[3]])) < .995:
                pieces = [ring[:3], [ring[0], ring[2], ring[3]]] if length(sub(p[0], p[2])) <= length(sub(p[1], p[3])) else [ring[1:], [ring[3], ring[0], ring[1]]]
        for piece in pieces:
            if length(area(p := [points[c[0]] for c in piece])) < 1e-9: continue
            faces.append([c[0] for c in piece]), uvs.append([c[1] for c in piece]), slots.append(slot)
    normals, edges, around = [flat([points[i] for i in f]) for f in faces], {}, {}
    for n, f in enumerate(faces):
        for i, j in zip(f, f[1:] + f[:1]): edges.setdefault((min(i, j), max(i, j)), []).append((n, i))
        for i in f: around.setdefault(i, []).append(n)
    soft, sharp, limit = {}, set(), cos(hard * pi / 180)
    for pair, both in edges.items():
        if len(both) == 2 and both[0][1] != both[1][1]:
            if dot(normals[both[0][0]], normals[both[1][0]]) < limit or slots[both[0][0]] != slots[both[1][0]]: sharp.add((both[0][0], pair))
            for i in pair: soft.setdefault((i, both[0][0]), []).append(both[1][0]), soft.setdefault((i, both[1][0]), []).append(both[0][0])
    out, new = [], [[0] * len(f) for f in faces]
    for i, near in around.items():
        left = set(near)
        while left:
            fan = [left.pop()]
            for n in fan:
                for o in soft.get((i, n), ()):
                    if o in left: left.discard(o), fan.append(o)
            for n in fan: new[n][faces[n].index(i)] = len(out)
            out.append(points[i])
    order, marks = {}, []                            # The app counts edges in the order in which the faces first show them.
    for n, (f, old) in enumerate(zip(new, faces)):
        for i, j, a, b in zip(f, f[1:] + f[:1], old, old[1:] + old[:1]):
            k = order.setdefault((min(i, j), max(i, j)), len(order))
            if (n, (min(a, b), max(a, b))) in sharp: marks.append(k)
    return out, new, uvs, marks


def area(p):
    n = (0, 0, 0)
    for a, b in zip(p[1:], p[2:]): n = add(n, cross(sub(a, p[0]), sub(b, p[0])))
    return n


def flat(p): return unit(area(p)) if length(area(p)) > 1e-12 else (0, 1, 0)


def assemble(s, material, layout=None):
    """Put the buggy together under one empty that stands on the ground."""
    s.tool("object_add_empty", name="Canyon Buggy", translation=[0, 0, 0])
    first, done = {}, {}
    for name, kind, parent, at, turn in parts():
        if kind in first: s.tool("object_duplicate", object=first[kind], linked=True, newName=name)
        else:
            points, faces, uvs, marks = done.setdefault(kind, finish(shape(kind), layout))
            key = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}"))
            s.tool("automation_run", request=json.dumps({"version": 1, "label": name, "commands": [
                {"op": "mesh.add", "id": key, "meshID": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}/mesh")), "name": name, "positions": b64("d", (v for p in points for v in p)),
                 "counts": b64("I", (len(f) for f in faces)), "indices": b64("I", (i for f in faces for i in f)), "uvs": b64("f", (v for f in uvs for w in f for v in w)), "materials": b64("I", [0] * len(faces))},
                {"op": "mesh.edit", "id": key, "operation": "shadeSmooth", "target": "all"}, *([{"op": "mesh.edit", "id": key, "operation": "markSharp", "edges": marks}] if marks else [])]}, separators=(",", ":")))
            s.tool("material_assign", object=name, material=material, slot=0)
            first[kind] = name
        s.tool("object_reparent", object=name, parent=parent, preserveWorld=False)
        s.place(name, at, turn)


def animate(s, show="Dune Bounce"):
    for clip, (_, n, _) in CLIPS.items():
        s.tool("clip_create", name=clip, fps=FPS, startFrame=0, endFrame=n - 1, terminalKeyFrame=n)
        for (name, channel), keys in curves(clip).items():
            for f, v in keys: s.tool("keyframe_insert", clip=clip, object=name, channel=channel, frame=f, value=list(v))
    s.tool("animation_clip", clip=show, activate=True)


def game_ready(s):
    """Detail levels and collision shapes."""
    names = {n: k.lstrip("-") for n, k, *_ in parts()}
    for name, kind in names.items():
        levels = [{"triangles": .5, "below": .35}, {"triangles": .25, "below": .15}] if kind not in ("antenna", "arm", "arm up", "upright") and kind[:4] != "flag" else []
        shape = [{"shape": "sphere", "radius": REAR["r"] if kind == "wheel r" else FRONT["r"]}] if kind[:5] == "wheel" and name != "Spare Wheel" else [{"shape": "convex"}] if name in ("Body", "Spare Wheel") else []
        if levels or shape: s.tool("game_asset_set", objects=[name], levels=levels, collision=shape)


# ---- Hand-painted pictures -----------------------------------------------
# One set for the whole buggy: color, relief, and gloss (red: occlusion, green: roughness, blue: metal), with a small one for the lamps' glow.
# Every face lies unfolded in it at its true proportions. Soft light from above, hollows and dust are worked out on a net of points over
# each face. Livery, worn edges and brush strokes follow for each dot of the picture.
SIZE = 2048
SAND = (206, 142, 92)
#            base             in the shade    in the light     gloss metal  wear   chips through to
PAINT = {
    CREAM:   ((236, 212, 168), (176, 124, 98), (255, 240, 208), .50, 0.0, .85, (96, 74, 66)),
    TEAL:    ((20, 116, 120), (14, 56, 82), (74, 178, 164), .46, 0.0, .85, (52, 58, 66)),
    RUBBER:  ((47, 46, 53), (25, 24, 33), (86, 82, 84), .88, 0.0, .55, None),
    STEEL:   ((84, 88, 98), (42, 42, 56), (140, 146, 152), .46, .55, .70, None),
    ALU:     ((176, 176, 178), (92, 88, 102), (226, 224, 216), .36, .75, .60, None),
    ORANGE:  ((240, 104, 26), (168, 48, 26), (255, 164, 74), .42, 0.0, .70, (110, 48, 34)),
    LEATHER: ((116, 68, 44), (58, 32, 32), (172, 112, 74), .66, 0.0, .50, None),
    GLASS:   ((255, 188, 84), (226, 120, 40), (255, 232, 160), .18, 0.0, 0.0, None),
    BLACK:   ((50, 48, 55), (26, 24, 32), (84, 82, 88), .75, 0.0, .40, None),
    PLATE:   ((222, 198, 154), (176, 144, 112), (234, 214, 176), .78, 0.0, .60, (96, 74, 66)),
    FLAG:    ((244, 104, 24), (186, 56, 24), (255, 150, 60), .85, 0.0, 0.0, None)}
STANDS = {"body": MIDDLE, "arm": .47, "arm up": .62, "upright": .43, "trailing": .50, "damper f": .46, "damper r": .56, "rod f": 1.0, "rod r": 1.27}
FINER = {"wheel f": 1.35, "wheel r": 1.35, "antenna": .7, "steering": .8}
_hull = [0, 0]                                       # First and last number of the faces of the tub, for its livery.


def spot(p): return tuple(round(c, 4) for c in p)


def originals():
    """{number: (kind, points, slot)} for each face that needs a place, and {kind: {edge: [(normal, middle, slot)]}} over all faces."""
    faces, edges = {}, {}
    for kind in SHAPES:
        m, net = shape(kind), {}
        for f, slot, (n, turned) in zip(m.faces, m.slots, m.source):
            p = [m.points[i] for i in f]
            if length(area(p)) > 1e-10:
                note = (flat(p), tuple(sum(q[k] for q in p) / len(p) for k in range(3)), slot, n)
                keys = [spot(q) for q in p]
                for a, b in zip(keys, keys[1:] + keys[:1]):
                    if a != b: net.setdefault((min(a, b), max(a, b)), []).append(note)
            if n not in faces or (faces[n][3] and not turned): faces[n] = (kind, p[::-1] if turned else p, slot, turned)
        edges[kind] = net
    return {n: f[:3] for n, f in faces.items()}, edges


def level(p):
    """A polygon laid flat, in metres."""
    n = flat(p)
    u = unit(max((sub(b, a) for a, b in zip(p, p[1:] + p[:1])), key=length))
    v = cross(n, u)
    return [(dot(sub(q, p[0]), u), dot(sub(q, p[0]), v)) for q in p]


def overlap(p, q, slack=2e-4):
    """Whether two flat convex shapes cover each other."""
    for ring in (p, q):
        for (ax, ay), (bx, by) in zip(ring, ring[1:] + ring[:1]):
            l = hypot(bx - ax, by - ay)
            if l < 1e-7: continue
            nx, ny = (by - ay) / l, (ax - bx) / l
            i = [x * nx + y * ny for x, y in p]
            j = [x * nx + y * ny for x, y in q]
            if max(i) <= min(j) + slack or max(j) <= min(i) + slack: return False
    return True


def unfold(faces, roomy, fold=66, reach=.8, fill=.42):
    """Cut the faces into charts and lay each out flat, edge to edge. Returns [{number: [(x, y)]}]."""
    beside, sizes = {}, {n: length(area(p)) / 2 for n, (_, p, _) in faces.items()}
    for n, (kind, p, slot) in faces.items():
        keys = [spot(q) for q in p]
        for i, (a, b) in enumerate(zip(keys, keys[1:] + keys[:1])):
            if a != b: beside.setdefault((kind, slot, min(a, b), max(a, b)), []).append((n, i))
    normals, limit, left, charts = {n: flat(f[1]) for n, f in faces.items()}, cos(fold * pi / 180), set(faces), []
    for seed in sorted(faces, key=lambda n: (-sizes[n], n)):
        if seed not in left: continue
        left.discard(seed)
        chart, total, queue = {seed: level(faces[seed][1])}, sizes[seed], [seed]
        box_ = [f(c[k] for c in chart[seed]) for f in (min, max) for k in (0, 1)]
        for n in queue:
            kind, p, slot = faces[n]
            for i in range(len(p)):
                j = (i + 1) % len(p)
                a, b = spot(p[i]), spot(p[j])
                for o, k in beside.get((kind, slot, min(a, b), max(a, b)), ()):
                    if o not in left or dot(normals[n], normals[o]) < limit: continue
                    q = level(faces[o][1])
                    l, (qa, qb) = (k + 1) % len(q), (q[k], q[(k + 1) % len(q)])
                    if spot(faces[o][1][k]) != b: continue          # Neighbours run along a shared edge in opposite directions.
                    (ax, ay), (bx, by) = chart[n][j], chart[n][i]
                    turn = atan2(by - ay, bx - ax) - atan2(qb[1] - qa[1], qb[0] - qa[0])
                    c, s = cos(turn), sin(turn)
                    laid = [(ax + (x - qa[0]) * c - (y - qa[1]) * s, ay + (x - qa[0]) * s + (y - qa[1]) * c) for x, y in q]
                    new = [min(box_[0], *(x for x, _ in laid)), min(box_[1], *(y for _, y in laid)), max(box_[2], *(x for x, _ in laid)), max(box_[3], *(y for _, y in laid))]
                    w, h = new[2] - new[0], new[3] - new[1]
                    if max(w, h) > reach or total + sizes[o] < fill * w * h or any(overlap(laid, other) for other in chart.values()): continue
                    left.discard(o), queue.append(o)
                    chart[o], total, box_ = laid, total + sizes[o], new
        # Turn the chart so that its frame is as small as possible, and lie it down.
        best = None
        for a in {round(atan2(q[1][1] - q[0][1], q[1][0] - q[0][0]) % (pi / 2), 3) for q in chart.values()}:
            c, s = cos(a), sin(a)
            x, y = [p[0] * c + p[1] * s for q in chart.values() for p in q], [p[1] * c - p[0] * s for q in chart.values() for p in q]
            w, h = max(x) - min(x), max(y) - min(y)
            if best is None or w * h < best[0] - 1e-9: best = (w * h, c, s, min(x), min(y), w, h)
        _, c, s, x0, y0, w, h = best
        chart = {n: [(x * c + y * s - x0, y * c - x * s - y0) for x, y in q] for n, q in chart.items()}
        if h > w: chart, w, h = {n: [(h - y, x) for x, y in q] for n, q in chart.items()}, h, w
        k = FINER.get(faces[seed][0], 1) * {PLATE: 1.9, GLASS: 1.3, FLAG: 1.2, BLACK: .7}.get(faces[seed][2], 1)
        k *= roomy(chart)
        charts.append(({n: [(x * k, y * k) for x, y in q] for n, q in chart.items()}, w * k, h * k))
    return charts


def pack(charts, gap=6):
    """The largest scale at which all charts fit into the picture, and where each one lies."""
    order = sorted(range(len(charts)), key=lambda i: (-charts[i][2], -charts[i][1]))
    def fits(scale):
        line, places = [(gap // 2, gap // 2, SIZE - gap)], {}            # The skyline: (x, y, width).
        for i in order:
            w, h = int(charts[i][1] * scale) + 2 + gap, int(charts[i][2] * scale) + 2 + gap
            best = None
            for a in range(len(line)):
                x, y, room, b = line[a][0], 0, 0, a
                if x + w > SIZE - gap // 2: break
                while room < w and b < len(line):
                    y, room, b = max(y, line[b][1]), room + line[b][2], b + 1
                if room >= w and y + h <= SIZE - gap // 2 and (best is None or y + h < best[0]): best = (y + h, x, y)
            if best is None: return None
            top, x, y = best
            places[i] = (x + gap // 2, y + gap // 2)
            fresh = []
            for lx, ly, lw in line:
                if lx + lw <= x or lx >= x + w: fresh.append((lx, ly, lw)); continue
                if lx < x: fresh.append((lx, ly, x - lx))
                if lx + lw > x + w: fresh.append((x + w, ly, lx + lw - x - w))
            fresh.append((x, top, w))
            line = []
            for c in sorted(fresh):
                if line and line[-1][1] == c[1]: line[-1] = (line[-1][0], c[1], line[-1][2] + c[2])
                else: line.append(c)
        return places
    low, high, found = 50.0, 3000.0, None
    for _ in range(16):
        mid = (low + high) / 2
        places = fits(mid)
        if places: low, found = mid, (mid, places)
        else: high = mid
    return found


class Shade:
    """How much of the open sky each spot of a part sees, from a coarse block model of it."""
    def __init__(self, mesh, cell):
        self.cell, self.full = cell, set()
        for f in mesh.faces:
            p = [mesh.points[i] for i in f]
            for b, c in zip(p[1:], p[2:]):
                a, k = p[0], max(1, int(max(length(sub(b, p[0])), length(sub(c, p[0])), length(sub(c, b))) / cell * 1.3))
                for i in range(k + 1):
                    for j in range(k + 1 - i): self.full.add(tuple(int((a[q] + (b[q] - a[q]) * i / k + (c[q] - a[q]) * j / k) // cell) for q in range(3)))
        self.rays = [(cos(2.39996 * i) * sqrt(1 - y * y), y, sin(2.39996 * i) * sqrt(1 - y * y)) for i in range(26) for y in (1 - (i + .5) / 13,)]

    def at(self, p, n):
        c, full, dark, count = self.cell, self.full, 0.0, 0.0
        x, y, z = (p[k] + n[k] * c * 1.6 for k in range(3))
        for dx, dy, dz in self.rays:
            k = dx * n[0] + dy * n[1] + dz * n[2]
            if k < 0: dx, dy, dz, k = -dx, -dy, -dz, -k
            count += k
            for far in (1.4, 2.8, 4.8, 8, 13):
                d = far * c
                if (int((x + dx * d) // c), int((y + dy * d) // c), int((z + dz * d) // c)) in full:
                    dark += k * (1 - far / 17)
                    break
        return 1 - dark / count


def rad(degrees): return degrees * pi / 180
def blend(a, b, t): return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t)


# Where paint comes off: (place on the body, reach). Hands and boots at the side, stones at the front and before the rear wheels, tools at the engine.
KNOCKS = (((.50, 1.12, .10), .24), ((.44, 1.04, .38), .16), ((.52, 1.14, -.44), .15), ((.72, .64, .22), .22), ((.74, .60, -.18), .15), ((.20, .56, 1.48), .22), ((.30, .84, 1.10), .13), ((.37, 1.60, .02), .13),
          ((.66, .92, -.24), .15), ((.36, 1.24, -1.08), .18), ((.62, .94, -.02), .12), ((.10, .60, 1.72), .10), ((.40, 1.70, -.40), .10), ((0, 1.82, .0), .08))


def knocks(kind, p):
    """From 0, where nothing ever touches the paint, to 1."""
    patchy = .5 + .7 * noise(p[0] * 7 + 5, p[1] * 7, p[2] * 7)
    if kind == "body": return clamp(max(1.25 * (1 - length(sub((abs(p[0]), p[1] + MIDDLE, p[2]), at)) / reach) for at, reach in KNOCKS)) * clamp(patchy + .35)
    if kind == "trailing": return clamp(smoothstep(-.30, -.55, p[2]) * smoothstep(-.95, -.62, p[2]) * patchy)
    if kind[:5] == "wheel": return .55 * clamp(2.2 * noise(p[1] * 6 + 9, p[2] * 6, p[0] * 6) - .5)
    return .7 * clamp(1.8 * noise(p[0] * 8, p[1] * 8 + 3, p[2] * 8) - .3)


def wash(kind, slot, p, n, open_, mid):
    """Soft colour at one spot: (red, green, blue, dust, open, how often something hits here)."""
    base, dim, lit = PAINT[slot][:3]
    drift = fbm(p[0] * 3.1 + mid, p[1] * 3.1, p[2] * 3.1)
    if kind in STANDS:
        up, high = .5 + .5 * n[1], clamp((p[1] + STANDS[kind] - .30) / 1.3, 0, 1)
        dust = smoothstep(.95, .38, p[1] + STANDS[kind] + .16 * drift) * .62 + .20 * max(0, n[1]) * (1 - high) + .10 * max(0, drift)
    elif kind[:5] == "wheel":
        r, full = hypot(p[1], p[2]), (FRONT if kind[-1] == "f" else REAR)["r"]
        up, high = .55 + .2 * n[0], .5
        if slot == RUBBER:                           # Sand sits between the blocks. Their tops are rubbed clean.
            up, dust = .30 + .55 * smoothstep(full - .05, full, r), .30 * smoothstep(full - .012, full - .052, r) * smoothstep(full * .60, full * .80, r) + .16 * smoothstep(full * .75, full * .55, r) + .10 * drift
        else: dust = .24 + .30 * smoothstep(.9, .4, open_) + .15 * drift
    else: up, high, dust = .5 + .35 * n[1], .6, .08
    light = clamp(.10 + .52 * up + .42 * high + .16 * drift, 0, 1) * (.35 + .65 * smoothstep(.30, .95, open_))
    c = blend(dim, base, clamp(light / .52, 0, 1)) if light < .52 else blend(base, lit, clamp((light - .52) / .55, 0, 1) * .8)
    if slot in (GLASS, FLAG, PLATE): dust *= .2
    dust = clamp(dust, 0, .8)
    return (*blend(c, tuple(v * (.55 + .5 * light) for v in SAND), dust), dust, open_, knocks(kind, p))


# ---- Livery: what is drawn on the parts, crisp ---------------------------
def stroke(x, y, a, b, wide):
    """Signed distance to a thick line, below zero inside."""
    px, py, bx, by = x - a[0], y - a[1], b[0] - a[0], b[1] - a[1]
    t = clamp((px * bx + py * by) / (bx * bx + by * by), 0, 1)
    return hypot(px - bx * t, py - by * t) - wide


def sign(x, y):
    """Our own sign: a sun that sets behind two flat-topped rocks. x and y from -1 to 1. Returns "sun", "rock" or None."""
    foot = .16 * smoothstep(-.25, -.8, y)                 # Each rock widens toward its foot.
    if -.86 < y and (y < -.62 and abs(x) < .98 or y < -.10 and abs(x + .52) < .30 + foot or y < .20 and abs(x - .38) < .36 + foot): return "rock"
    d = hypot(x, y + .06)
    return "sun" if d < .56 and y > -.62 or (.70 < d < .95 and y > .02 and (atan2(y + .06, x) * 18 / tau) % 1 < .5) else None


NUMBER_INK, PLATE_INK, TEAL_INK, ORANGE_INK, CREAM_INK = (6, 14, 22), (8, 40, 52), (18, 98, 106), (236, 98, 26), (250, 232, 198)


LAMPS = [((i - 2) * .172, 1.80 - .012 * (i - 2) ** 2, .095) for i in range(5)] + [(-.235, .915, .105), (.235, .915, .105)]


def livery(kind, slot, n, tub):
    """What is drawn on this face, if anything: a function of the spot that returns (ink or None, strength, relief, gloss or None)."""
    if slot == PLATE and n[2] > .5:
        def draw(x, y, z):
            u, v = x / .17, ((y - (.475 - MIDDLE)) * cos(rad(16)) - (z - 1.725) * sin(rad(16)) - .105) / .105
            rim = max(abs(x) - .158, abs(v) * .105 - .093)
            if -.0055 < rim < 0: return PLATE_INK, .95, 0, None
            if hypot(abs(u) - .86, abs(v) - .78) * .105 < .0065: return (70, 66, 74), .9, .5, .4
            d = min(stroke(u * 1.62, v, (.26, .52), (1.04, .52), .17), stroke(u * 1.62, v, (1.04, .52), (.56, -.60), .17))
            if d < 0: return NUMBER_INK, 1, .25, .92
            mark = sign((u + .42) / .40, v / .66)
            return ({"sun": ORANGE_INK, "rock": PLATE_INK}[mark], .95, .15, None) if mark else None
        return draw
    if slot == GLASS:
        def draw(x, y, z):                           # A bright bulb in a golden reflector with fine ribs, and a dark ring. The last number is how strongly it shines.
            q, a = min((hypot(x - cx, y + MIDDLE - cy) / r / .85, atan2(y + MIDDLE - cy, x - cx)) for cx, cy, r in LAMPS)
            if q < .30: return blend((255, 250, 226), (255, 230, 160), q / .30), 1, 0, 1.0
            if q < .37: return (170, 86, 28), 1, -.4, .10
            if q < .80: return blend((255, 204, 100), (220, 116, 34), (q - .37) / .43), 1, .25 * sin(16 * a), lerp(.72, .26, (q - .37) / .43) * (.86 + .14 * sin(16 * a))
            return blend((112, 54, 26), (58, 30, 24), (q - .80) / .20), 1, 0, .02
        return draw
    if kind[:4] == "flag":
        k = int(kind[-1]) - 1
        def draw(x, y, z):
            along = k * FLAG_LONG - z
            if along < .035: return CREAM_INK, .92, 0, None
            mark = sign((along - .205) / .115 * (1 if n[0] < 0 else -1), y / .115)
            if mark: return ({"sun": CREAM_INK, "rock": TEAL_INK}[mark], .92, 0, None)
            edge = FLAG_HIGH / 2 * (1 - .09 * along / FLAG_LONG) - abs(y)
            return ((190, 62, 22), .55, -.2, None) if edge < .007 else None
        return draw
    if tub and slot == CREAM:
        def draw(x, y, z):
            y, side = y + MIDDLE, abs(x)
            relief, ink, strength, gloss = 0, None, 0, None
            line_ = .575 + .025 * z + .235 * smoothstep(.95, -.05, z)                        # The turquoise flank sweeps up toward the scoop.
            above = y - line_
            hood = n[1] > .55 and z > .32
            if not hood and z < 1.44:
                if above < 0: ink, strength = blend(TEAL_INK, (30, 134, 132), clamp(1 + above * 5, 0, 1)), .93
                elif .012 < above < .030: ink, strength = ORANGE_INK, .92
            if hood or z >= 1.44:                                                          # A stripe along the middle, over the pressed ridge of the nose.
                w = .050 + .030 * smoothstep(1.4, .4, z)
                if side < w: ink, strength = TEAL_INK, .93
                elif w + .010 < side < w + .022: ink, strength = ORANGE_INK, .92
                relief += .9 * smoothstep(w + .006, w - .004, side)
            if hood and .125 < side < .215 and .70 < z < 1.10:                             # Two vents of four slots.
                t = (z + .25 * side) / .088 % 1
                d = max(abs(t - .5) - .24, (abs(side - .170) - .040) / .088)
                if d < 0: ink, strength, relief, gloss = (38, 32, 40), .95, -2.6, .8
                elif d < .10: relief += 1.0
            seams = [abs(z - .585)] if n[1] > .3 or y > .60 else []
            if abs(n[0]) > .4:                                                             # A pressed panel in the side.
                q = (abs(z + .06) - .29 + .05, abs(y - .735) - .115 + .05)
                d = hypot(max(q[0], 0), max(q[1], 0)) + min(max(q), 0) - .05
                if d < -.004: relief -= .7
                seams.append(abs(d))
                if abs(d + .020) < .006 and hypot((z * 6 % 1 - .5) / 6, d + .020) < .0062: relief, ink, strength = relief + 1.4, blend(SAND, (90, 84, 90), .6), .5
            if seams and min(seams) < .0040: ink, strength, relief = (92, 56, 48), .72, relief - 1.8
            return ink, strength, relief, gloss
        return draw
    if slot == LEATHER and kind == "body" and n[2] > .3:
        def draw(x, y, z):                                                                 # Stitched channels of the seat.
            d = abs((x / .075 + .5) % 1 - .5) * .075
            return (54, 28, 26), .55 * smoothstep(.007, .002, d), -1.8 * smoothstep(.014, .0, d), None
        return draw
    return None


# ---- Painting ------------------------------------------------------------
def strokes(n=256):
    """A tile of soft brush strokes, from -1 to 1."""
    rng = random.Random(5)
    rows = [[0.0] * n for _ in range(n)]
    for _ in range(1500):
        y, x, long, k, wide = rng.randrange(n), rng.randrange(n), rng.randrange(26, 96), rng.uniform(-.55, .55), rng.choice((1, 2, 2, 3))
        for j in range(wide):
            row = rows[(y + j) % n]
            for i in range(long): row[(x + i) % n] += k * (1 - (2 * i / long - 1) ** 2)
    top = max(abs(v) for r in rows for v in r)
    return [[clamp(1.9 * v / top + rng.uniform(-.06, .06), -1, 1) for v in r] for r in rows]


def blotches(n=256):
    """A tile of round, irregular spots, from -1 to 1."""
    rng, total = random.Random(9), [[0.0] * n for _ in range(n)]
    for cells, k in ((24, 1.0), (56, .8), (128, .35)):
        dots, step = [[rng.uniform(-1, 1) for _ in range(cells)] for _ in range(cells)], cells / n
        for y in range(n):
            j, fy = int(y * step), y * step % 1
            fy, a, b, row = fy * fy * (3 - 2 * fy), dots[j], dots[(j + 1) % cells], total[y]
            for x in range(n):
                i, fx = int(x * step), x * step % 1
                fx, o = fx * fx * (3 - 2 * fx), (i + 1) % cells
                row[x] += k * ((a[i] * (1 - fx) + a[o] * fx) * (1 - fy) + (b[i] * (1 - fx) + b[o] * fx) * fy)
    return [[clamp(v * .85, -1, 1) for v in r] for r in total]


def paint(folder):
    """Paint the pictures. Returns ({number: [corner places]}, {channel: path})."""
    faces, edges = originals()
    shades = {k: Shade(shape(k), .022 if k == "body" else .011) for k in SHAPES}
    def roomy(chart):                                # What nobody sees well needs less room: insides, and the belly.
        seen = max(shades[faces[n][0]].at(spot_middle(faces[n][1]), flat(faces[n][1])) * (.55 if flat(faces[n][1])[1] < -.8 and faces[n][0] == "body" else 1) for n in chart)
        return .45 + .55 * smoothstep(.15, .6, seen)
    charts = unfold(faces, roomy)
    scale, places = pack(charts)
    N, layout = SIZE, {}
    red, green, blue, rough, metal, sky, glow = (bytearray(N * N) for _ in range(7))
    relief, owner, tile = array("f", bytes(4 * N * N)), array("H", bytes(2 * N * N)), strokes()
    spots = blotches()
    for number, (chart, _, _) in enumerate(charts, 1):
        ox, oy = places[number - 1]
        for n, ring in chart.items():
            kind, p, slot = faces[n]
            ring = [(ox + 1 + x * scale, oy + 1 + y * scale) for x, y in ring]
            layout[n] = [(x / N, y / N) for x, y in ring]
            normal, net, shade_ = flat(p), edges[kind], shades[kind]
            if length(area(p)) < 1e-10: continue
            _, _, _, gloss, metallic, wear, chip = PAINT[slot]
            draw = livery(kind, slot, normal, kind == "body" and _hull[0] < n <= _hull[1])
            # Hard edges of this face, as lines in the picture with the inside above zero.
            rims, middle = [], tuple(sum(q[k] for q in p) / len(p) for k in range(3))
            for i, (a, b) in enumerate(zip(p, p[1:] + p[:1])):
                ka, kb = spot(a), spot(b)
                if ka == kb: continue
                others = [o for o in net.get((min(ka, kb), max(ka, kb)), ()) if o[1] != spot_middle(p)]
                if others:
                    o = min(others, key=lambda o: dot(o[0], normal))
                    if dot(o[0], normal) > .86: continue
                    bulge = dot(normal, sub(o[1], middle)) < 0
                else: bulge = True
                (x0, y0), (x1, y1) = ring[i], ring[(i + 1) % len(ring)]
                l = hypot(x1 - x0, y1 - y0)
                if l < .3: continue
                rims.append((-(y1 - y0) / l, (x1 - x0) / l, ((y1 - y0) * x0 - (x1 - x0) * y0) / l, bulge))
            turned = sum(x0 * y1 - x1 * y0 for (x0, y0), (x1, y1) in zip(ring, ring[1:] + ring[:1])) < 0
            if turned: rims = [(-a, -b, -c, k) for a, b, c, k in rims]
            seed = n * 7919 & 255
            round_ = sum(hypot(b[0] - a[0], b[1] - a[1]) for a, b in zip(ring, ring[1:] + ring[:1]))
            slim = min(1, 2 * length(area(p)) * faces_k(chart, n, p, scale) / max(round_, 1) / 13)            # Narrow faces, like those of a pipe, get narrow worn edges.
            for k in range(1, len(p) - 1):
                A, B, C = p[0], p[k], p[k + 1]
                (ax, ay), (bx, by), (cx, cy) = ring[0], ring[k], ring[k + 1]
                whole = (bx - ax) * (cy - ay) - (cx - ax) * (by - ay)
                if abs(whole) < 1e-6: continue
                cuts = max(1, min(48, ceil(max(length(sub(B, A)), length(sub(C, A)), length(sub(C, B))) / .022)))
                soft = [[wash(kind, slot, q, normal, shade_.at(q, normal), slot) for j in range(cuts + 1 - i) for q in (tuple(A[z] + (B[z] - A[z]) * i / cuts + (C[z] - A[z]) * j / cuts for z in range(3)),)] for i in range(cuts + 1)]
                for y in range(max(0, int(min(ay, by, cy) - .5)), min(N, int(max(ay, by, cy) + 1.5))):
                    v = y + .5
                    # Where this row crosses the triangle, a little widened.
                    at_u = ((cy - ay) * -ax - (cx - ax) * (v - ay)) / whole
                    du = (cy - ay) / whole
                    at_w = ((bx - ax) * (v - ay) + (by - ay) * ax) / whole
                    dw = -(by - ay) / whole
                    lo, hi, eps = 0.0, float(N), 1e-4
                    for o, d in ((at_u + eps, du), (at_w + eps, dw), (1 + eps - at_u - at_w, -du - dw)):
                        if d > 1e-12: lo = max(lo, -o / d)
                        elif d < -1e-12: hi = min(hi, -o / d)
                        elif o < 0: hi = -1
                    first, last = ceil(lo - .5), int(hi - .5) if hi >= .5 else -1
                    row, rubs = tile[(y + seed) & 255], spots[(y + 91 + seed) & 255]
                    for x in range(first, min(last, N - 1) + 1):
                        c = x + .5
                        u, w = at_u + du * c, at_w + dw * c
                        if u < 0: u = 0.0
                        if w < 0: w = 0.0
                        gu, gw = u * cuts, w * cuts
                        i, j = int(gu), int(gw)
                        if i + j >= cuts:
                            i = min(i, cuts - 1)
                            j = cuts - 1 - i
                        fu, fw = gu - i, gw - j
                        s0, s1, s2 = soft[i][j], soft[i + 1][j], soft[i][j + 1]
                        if fu + fw > 1 and i + j + 2 <= cuts: s0, s1, s2, fu, fw = soft[i + 1][j + 1], s2, s1, 1 - fu, 1 - fw
                        f0 = 1 - fu - fw
                        r, g, b = s0[0] * f0 + s1[0] * fu + s2[0] * fw, s0[1] * f0 + s1[1] * fu + s2[1] * fw, s0[2] * f0 + s1[2] * fu + s2[2] * fw
                        dust, open_ = s0[3] * f0 + s1[3] * fu + s2[3] * fw, s0[4] * f0 + s1[4] * fu + s2[4] * fw
                        hit = s0[5] * f0 + s1[5] * fu + s2[5] * fw
                        brush, rub, h, gl, me = row[(x + seed) & 255], rubs[(x + seed) & 255], 0.0, gloss, metallic
                        shine = 0.0
                        if draw:
                            q = draw(A[0] + (B[0] - A[0]) * u + (C[0] - A[0]) * w, A[1] + (B[1] - A[1]) * u + (C[1] - A[1]) * w, A[2] + (B[2] - A[2]) * u + (C[2] - A[2]) * w)
                            if q:
                                ink, strength, h, own = q
                                if ink:
                                    t, k_ = strength * (1 - .75 * dust), .55 + .45 * open_
                                    r, g, b = r + (ink[0] * k_ - r) * t, g + (ink[1] * k_ - g) * t, b + (ink[2] * k_ - b) * t
                                if own and slot == GLASS: shine = own
                                elif own: gl = own
                        k_ = 1 + (.034 if slot in (CREAM, TEAL, PLATE) else .055) * brush
                        r, g, b = r * k_, g * k_, b * k_
                        out = 99.0
                        deep = 99.0
                        for ea, eb, ec, bulge in rims:
                            d = ea * c + eb * v + ec
                            if bulge:
                                if d < out: out = d
                            elif d < deep: deep = d
                        if out < 9:
                            if out < 0: out = 0.0
                            h -= .30 * max(0.0, 1 - out / (3.6 * slim)) ** 2 * 3.6 * slim
                            t = wear * (.35 + .65 * slim) * (.72 + .28 * min(1, 2 * hit)) * max(0.0, 1 - out / ((4.4 + 3.0 * rub) * slim)) * (.80 + .20 * brush)
                            if t > 0:
                                r, g, b = r + (min(255, r * 1.18 + 46) - r) * t, g + (min(255, g * 1.18 + 44) - g) * t, b + (min(255, b * 1.18 + 38) - b) * t
                            if chip and hit > .04 and out < 13 * hit * (.62 * spots[(y + seed) // 2 & 255][(x + seed) // 2 & 255] + .38 * rub - .52 + .62 * hit) * (.4 + .6 * slim):
                                r, g, b, me, gl, h = chip[0], chip[1], chip[2], .35, .55, h - .7
                        if deep < 7:
                            t = .42 * (1 - max(deep, 0) / 7) ** 2
                            r, g, b = r * (1 - t), g * (1 - t), b * (1 - t * .85)
                        if slot == RUBBER or slot == LEATHER: h += .10 * rub
                        i = y * N + x
                        red[i], green[i], blue[i] = (0 if q_ < 0 else 255 if q_ > 254 else int(q_ * .25 + .5) * 4 - (q_ > 253.9) for q_ in (r, g, b))
                        gl += (.92 - gl) * dust * .8 + .07 * brush
                        rough[i], metal[i] = int(255 * (gl if .05 < gl < 1 else .05 if gl <= .05 else 1)) & 240, int(255 * me * (1 - dust)) & 240
                        sky[i] = int(255 * clamp(.25 + .80 * open_, 0, 1)) | 7
                        relief[i], owner[i] = h, number
                        glow[i] = int(255 * shine)
    # Relief to slopes. A hollow or a rim shows by how steeply it leaves the plain face. Green points down the picture.
    slope_x, slope_y, bend = bytearray(b"\x80") * (N * N), bytearray(b"\x80") * (N * N), .42
    for i in range(N, N * N - N):
        o = owner[i]
        if not o: continue
        h = relief[i]
        l, r, t, b = (relief[k] if owner[k] == o else None for k in (i - 1, i + 1, i - N, i + N))
        dx = (r - l) / 2 if l is not None and r is not None else r - h if r is not None else h - l if l is not None else 0
        dy = (b - t) / 2 if t is not None and b is not None else b - h if b is not None else h - t if t is not None else 0
        if dx or dy:
            x, y = clamp(-dx * bend, -1.2, 1.2), clamp(-dy * bend, -1.2, 1.2)
            k = 127 / sqrt(1 + x * x + y * y)
            slope_x[i], slope_y[i] = int(128.5 + x * k), int(128.5 + y * k)
    # Let every chart run out over its border, so that no seam shows when the picture is drawn small.
    maps = (red, green, blue, rough, metal, sky, slope_x, slope_y, glow)
    rim = [i for i in range(N, N * N - N) if owner[i] and not (owner[i - 1] and owner[i + 1] and owner[i - N] and owner[i + N])]
    for _ in range(5):
        fresh = []
        for i in rim:
            for k in (i - 1, i + 1, i - N, i + N):
                if 0 <= k < N * N and not owner[k]:
                    owner[k] = owner[i]
                    fresh.append(k)
                    for m in maps: m[k] = m[i]
        rim = fresh
    for i in range(N * N):
        if not owner[i]: red[i], green[i], blue[i], rough[i], sky[i] = 120, 98, 82, 160, 255
    folder.mkdir(parents=True, exist_ok=True)
    slope_z = bytes(int(127.5 + 127 * sqrt(max(0, 1 - ((x - 128) / 127) ** 2 - ((y - 128) / 127) ** 2))) for x, y in zip(slope_x, slope_y))
    half = N // 4
    small = bytearray(half * half * 3)
    for y in range(half):
        for x in range(half):
            v = sum(glow[(y * 4 + j) * N + x * 4 + i] for j in (0, 2) for i in (0, 2)) / 1020
            if v: small[(y * half + x) * 3:(y * half + x) * 3 + 3] = bytes(int(c * v ** .5) for c in blend((255, 128, 30), (255, 214, 140), v))
    names = {}
    for channel, name, size, data in (("baseColor", "Buggy Color", N, (red, green, blue)), ("normal", "Buggy Relief", N, (slope_x, slope_y, slope_z)), ("metallicRoughness", "Buggy Gloss", N, (sky, rough, metal)), ("emissive", "Buggy Glow", half, None)):
        both = bytearray(size * size * 3)
        if data:
            for k in range(3): both[k::3] = data[k]
        else: both = small
        names[channel] = picture(folder / f"{name}.png", size, both)
    return layout, names, scale


def faces_k(chart, n, p, scale):
    """Dots of the picture on one square metre of this face, over two."""
    ring = [(x * scale, y * scale) for x, y in chart[n]]
    return abs(sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(ring, ring[1:] + ring[:1]))) / length(area(p)) / 2 / 1.0


def spot_middle(p): return tuple(sum(q[k] for q in p) / len(p) for k in range(3))


def picture(path, size, data):
    """Save a color picture. Each row is stored as its change from the row above or from the dot before, whichever packs better."""
    rows, before = [], bytes(size * 3)
    for y in range(size):
        row = bytes(data[y * size * 3:(y + 1) * size * 3])
        ways = [bytes([kind]) + bytes((a - b) & 255 for a, b in zip(row, other)) for kind, other in ((1, bytes(3) + row[:-3]), (2, before))]
        rows.append(min(ways, key=lambda w: len(zlib.compress(w, 1))))
        before = row
    def chunk(kind, body_): return struct.pack(">I", len(body_)) + kind + body_ + struct.pack(">I", zlib.crc32(kind + body_))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b""))
    return path


# ---- The stage: a bend in a red canyon -----------------------------------
EYE, AIM_AT = (4.35, 1.02, 5.2), (.05, 1.29, -.12)
SUN = unit((-.905, .285, .33))


def tone(r, g, b): return tuple((v / 255 / 12.92 if v <= 10 else ((v / 255 + .055) / 1.055) ** 2.4) for v in (r, g, b))


class Tinted(Mesh):
    """A mesh with a colour, and how solid it is, at each point."""
    def __init__(self):
        super().__init__()
        self.tint = []

    def point(self, p, ink=(1, 1, 1, 1)):
        self.tint.append(ink if len(ink) == 4 else (*ink, 1.0))
        return super().point(p)

    def join(self, other, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0, slot=None, ink=None):
        super().join(other, at, rot, scale, slot)
        self.tint += [(*ink, 1.0) if ink else t for t in (getattr(other, "tint", None) or [(1, 1, 1, 1)] * len(other.points))]
        return self


def show(s, name, m, material, tile=1.6, hard=None):
    """Add a stage mesh. The brush strokes lie on it from the side it faces most. With `hard`, shading stops at edges sharper than that."""
    points, tint, faces, uvs = m.points, m.tint, [], []
    for f in m.faces:                                # Bent quads become two triangles.
        p = [points[i] for i in f]
        bent = len(f) == 4 and (dot(flat(p[:3]), flat([p[0], p[2], p[3]])) < .97 or dot(flat(p[1:]), flat([p[3], p[0], p[1]])) < .97)
        faces += [g for g in ((f[:3], (f[0], f[2], f[3])) if bent else (f,)) if length(area([points[i] for i in g])) > 1e-9]
    normals = [flat([points[i] for i in f]) for f in faces]
    if hard:
        at, limit, edges, fans = {}, cos(rad(hard)), {}, {}
        for n, f in enumerate(faces):
            for i in f: at.setdefault(i, []).append(n)
        new_points, new_tint, new_faces = [], [], [list(f) for f in faces]
        for i, near in at.items():
            left = set(near)
            while left:
                fan = [left.pop()]
                for n in fan:
                    a = {faces[n][faces[n].index(i) - 1], faces[n][(faces[n].index(i) + 1) % len(faces[n])]}
                    for o in [o for o in left if dot(normals[n], normals[o]) > limit and a & set(faces[o])]: left.discard(o), fan.append(o)
                for n in fan: new_faces[n][faces[n].index(i)] = len(new_points)
                new_points.append(points[i]), new_tint.append(tint[i])
        points, tint, faces = new_points, new_tint, new_faces
    for f, n in zip(faces, normals):
        k = max(range(3), key=lambda a: abs(n[a]))
        for i in f:
            p = points[i]
            uvs += (p[0] / tile, p[2] / tile) if k == 1 else ((p[2] if k == 0 else p[0]) / tile, -p[1] / tile)
    key = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}"))
    s.tool("automation_run", request=json.dumps({"version": 1, "label": name, "commands": [
        {"op": "mesh.add", "id": key, "meshID": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}/mesh")), "name": name, "positions": b64("d", (round(v, 4) for p in points for v in p)),
         "counts": b64("I", (len(f) for f in faces)), "indices": b64("I", (i for f in faces for i in f)), "uvs": b64("f", uvs), "materials": b64("I", [0] * len(faces)), "colors": b64("f", (v for f in faces for i in f for v in tint[i]))},
        {"op": "mesh.edit", "id": key, "operation": "shadeSmooth", "target": "all"}]}, separators=(",", ":")))
    s.tool("material_assign", object=name, material=material, slot=0)


def track(z):
    """Middle of the track: straight under the buggy, with a bend behind it and a gentle one in front."""
    return -.055 * max(0, -z - 1.3) ** 1.85 + .035 * max(0, z - 1.3) ** 1.9


def ground(x, z):
    """Height of the canyon floor. The wheels stand at zero in the two ruts, which are fainter ahead of the buggy."""
    side = abs(x - track(z))
    rut = smoothstep(.40, .24, abs(side - .86)) * (1 - .6 * smoothstep(1.25, 2.4, z))
    near = smoothstep(1.2, 4.2, side)
    swell = .34 * fbm(x * .16 + 3, z * .16, octaves=3) + .10 * fbm(x * .55, z * .55 + 7, octaves=3)
    crest = .022 * smoothstep(1.00, 1.45, side) * smoothstep(2.4, 1.5, side)                      # Sand pushed out of the ruts.
    drift = max(h * smoothstep(3.9, .5, away(line, x, z)) for line, h in ((WALL_RIGHT, 1.15), (WALL_LEFT, .75)))                       # Sand that slid down from the rocks.
    return (1 - rut) * (.045 + near * (.16 + swell) + crest + .012 * noise(x * 2.4, z * 2.4)) + drift * (1 + .3 * noise(x * .7, z * .7))


def away(line, x, z):
    """Distance from a line of ground points."""
    best = 1e9
    for (ax, az), (bx, bz) in zip(line, line[1:]):
        dx, dz = bx - ax, bz - az
        t = clamp(((x - ax) * dx + (z - az) * dz) / (dx * dx + dz * dz))
        best = min(best, hypot(x - ax - dx * t, z - az - dz * t))
    return best


def sand(x, z):
    """Colour of the canyon floor."""
    side = abs(x - track(z))
    c = mix(tone(206, 122, 70), tone(232, 160, 100), clamp(.5 + .8 * fbm(x * .35, z * .35, 5, octaves=3)))
    c = mix(c, tone(160, 84, 54), .5 * smoothstep(.42, .22, abs(side - .86)) * (1 - .6 * smoothstep(1.25, 2.4, z)))
    c = mix(c, tone(240, 178, 118), .5 * smoothstep(1.05, 1.35, side) * smoothstep(1.9, 1.4, side))
    return mul(c, 1 - .42 * smoothstep(1.25, .2, abs(x)) * smoothstep(1.9, 1.0, abs(z)))           # Soft dark under the car, for the live view.


_floor = {}


def floor_mesh(reach=17.5, n=36):
    """The wide floor. Where the track runs it lies a little lower, under the finer mesh of the track."""
    def spread(i): t = 2 * i / n - 1; return reach * (.20 * t + .80 * t ** 3)
    m, rows = Tinted(), []
    xs, zs = [spread(i) - 1.5 for i in range(n + 1)], [spread(j) - 2.5 for j in range(n + 1)]
    for z in zs:
        rows.append([m.point((x, ground(x, z) - .11 * smoothstep(1.9, 1.1, abs(x - track(z))) * (-12 < z < 5.4), z), sand(x, z)) for x in xs])
    for a, b in zip(rows, rows[1:]):
        for i in range(n): m.face((a[i], b[i], b[i + 1], a[i + 1]))
    _floor.update(xs=xs, zs=zs, y=[[m.points[i][1] for i in r] for r in rows])
    return m


def floor_at(x, z):
    """Height of the wide floor as it is really drawn, between its points."""
    xs, zs, y = _floor["xs"], _floor["zs"], _floor["y"]
    i, j = (max(0, min(len(v) - 2, sum(q <= p for q in v) - 1)) for v, p in ((xs, x), (zs, z)))
    u, w = clamp((x - xs[i]) / (xs[i + 1] - xs[i])), clamp((z - zs[j]) / (zs[j + 1] - zs[j]))
    return lerp(lerp(y[j][i], y[j][i + 1], u), lerp(y[j + 1][i], y[j + 1][i + 1], u), w)


def track_mesh():
    """The track itself: two ruts with the print of the tyres, from far behind up to where the wheels stand."""
    across = (.20, .55, .66, .86, 1.06, 1.17, 1.38, 1.85, 2.5)
    across = [-s for s in across[::-1]] + list(across)
    step, zs, z = pi * REAR["r"] / 10, [], 6.2       # Two rows for each step of the tread.
    while z > -12.6:
        zs.append(z)
        z -= .55 if z > 1.6 else step if z > -7.8 else step * 2 if z > -10 else .6
    m, rows = Tinted(), []
    for k, z in enumerate(zs):
        row, fresh = [], smoothstep(1.3, .85, z) * smoothstep(-10.5, -6, z)
        for s in across:
            inside = abs(abs(s) - .86) < .21
            lean = .5 * step * (1 - abs(abs(s) - .86) / .20) if inside else 0          # The blocks press an arrow into the sand.
            q = z - lean * fresh
            x = track(q) + s
            deep = fresh * inside * lerp(.35, 1, smoothstep(-1.2, -2.2, z))                       # Fainter under the car, where they would cut its shadow into teeth.
            print_ = deep * (.012 if k % 2 else -.020)
            y = ground(x, q) + print_ if abs(s) < 2.4 else floor_at(x, q) - .05
            row.append(m.point((x, y, q), mul(sand(x, q), 1 + deep * (.14 if k % 2 else -.30))))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for i in range(len(across) - 1): m.face((a[i], a[i + 1], b[i + 1], b[i]))
    return m


def top_of(*meshes):
    """A function that tells how high the sand of these meshes really lies at a spot."""
    cells = {}
    for m in meshes:
        for f in m.faces:
            for g in ((f[0], f[1], f[2]), (f[0], *f[-2:])):
                p = [m.points[i] for i in g]
                for i in range(floor(min(q[0] for q in p)), floor(max(q[0] for q in p)) + 1):
                    for j in range(floor(min(q[2] for q in p)), floor(max(q[2] for q in p)) + 1): cells.setdefault((i, j), []).append(p)
    def top(x, z):
        best = -9
        for a, b, c in cells.get((floor(x), floor(z)), ()):
            d = (b[2] - c[2]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[2] - c[2])
            if abs(d) < 1e-12: continue
            u, w = ((b[2] - c[2]) * (x - c[0]) + (c[0] - b[0]) * (z - c[2])) / d, ((c[2] - a[2]) * (x - c[0]) + (a[0] - c[0]) * (z - c[2])) / d
            if min(u, w, 1 - u - w) > -1e-6: best = max(best, a[1] * u + b[1] * w + c[1] * (1 - u - w))
        return best if best > -9 else ground(x, z)
    return top


def nests(top):
    """Sand that the standing wheels have pressed down and pushed up into a low rim."""
    m, n = Tinted(), 14
    turn = CLIPS["Dune Bounce"][0](0, 1)["steer"]
    for e in (1, -1):
        for w, z0, a in ((FRONT, BASE, turn), (REAR, -BASE, 0)):
            rows = []
            for q, up, light_ in ((0, .021, .86), (.55, .021, .86), (.84, .024, .92), (1.06, .036, 1.04), (1.45, .017, 1.01), (2.0, .003, 1), (2.4, -.012, 1)):
                row = []
                for i in range(n if q else 1):
                    b = tau * i / n
                    k = q * (1 + .10 * noise(3 * cos(b) + 7 * e, 3 * sin(b), z0) * (q > .9))
                    x, z = rotate(((w["w"] / 2 + .055) * k * cos(b), 0, .20 * k * sin(b)), (0, a, 0))[::2]
                    x, z = e * w["x"] + x, z0 + z
                    lift = up * (1 + .45 * noise(4 * cos(b) + 3 * e, 4 * sin(b) + z0, 5)) if up > 0 else up
                    row.append(m.point((x, top(x, z) + lift, z), mul(sand(x, z), light_)))
                rows.append(row)
            for i in range(n):
                m.face((rows[0][0], rows[1][(i + 1) % n], rows[1][i]))
                for a_, b_ in zip(rows[1:], rows[2:]): m.face((a_[i], a_[(i + 1) % n], b_[(i + 1) % n], b_[i]))
    return m


def ripples(spots_, top):
    """Patches of wind ripples: a slow rise and a steep fall, running out softly into the sand around them."""
    m = Tinted()
    for cx, cz, turn, long, wide, seed in spots_:
        c, s_, wave, rows, seen_ = cos(rad(turn)), sin(rad(turn)), .24, [], set()
        for k in range(int(long / wave) * 3 + 1):
            u, crest = (k // 3 + (0, .62, .86)[k % 3]) * wave, (0, 1, .15)[k % 3]
            row = []
            for i in range(11):
                w = (i / 10 - .5) * wide
                uu = u - long / 2 + .20 * noise(w * 1.1, u * .5, seed) + .05 * sin(w * 3 + seed)
                x, z = cx + uu * c - w * s_, cz + uu * s_ + w * c
                rim = smoothstep(1, .30, hypot(2 * uu / long, 2 * w / wide)) * min(smoothstep(.40, .95, hypot(x - q, z - e * BASE)) for e in (1, -1) for q in (-.86, .86))      # None where a wheel stands.
                if rim > 0: seen_.add(len(m.points))
                row.append(m.point((x, top(x, z) - .012 + .020 * smoothstep(0, .35, rim) + rim * .046 * crest, z), mul(sand(x, z), 1 + rim * (.13 * crest - .11 * (k % 3 == 2)))))
            rows.append(row)
        for a, b in zip(rows, rows[1:]):
            for i in range(10):
                if seen_ & {a[i], a[i + 1], b[i + 1], b[i]}: m.face((a[i], a[i + 1], b[i + 1], b[i]))
    for i, f in enumerate(m.faces):
        if m.normal(f)[1] < 0: m.faces[i] = f[::-1]
    return m


CREAM_ROCK, ORANGE_ROCK, RED_ROCK, DEEP_ROCK, VIOLET = (tone(*c) for c in ((230, 170, 118), (214, 104, 44), (184, 62, 30), (146, 44, 28), (92, 54, 92)))


def facets(m, seed, haze=None):
    """Give every face its own points and one tone: warm toward the sun, violet away from it and under a ledge."""
    rng, out = random.Random(seed), Tinted()
    for f in m.faces:
        p = [m.points[i] for i in f]
        pieces = [f]
        if len(f) == 4 and min(dot(flat(p[:3]), flat([p[0], p[2], p[3]])), dot(flat(p[1:]), flat([p[3], p[0], p[1]]))) < .985:
            pieces = [(f[0], f[1], f[2]), (f[0], f[2], f[3])] if rng.random() < .5 else [(f[1], f[2], f[3]), (f[1], f[3], f[0])]
        for g in pieces:
            q = [m.points[i] for i in g]
            if length(area(q)) < 1e-5: continue
            n = flat(q)
            sun = clamp(.5 + .62 * dot(n, SUN)) * (.55 if n[1] < -.25 else 1)
            shade_ = rng.uniform(.93, 1.07)
            ids = []
            for i, v in zip(g, q):
                c = mul(mix(mix(m.tint[i][:3], VIOLET, .62 * max(0, .62 - sun)), CREAM_ROCK, .22 * max(0, n[1]) ** 2), (.70 + .36 * sun) * shade_)
                ids.append(out.point(v, mix(c, haze[0], haze[1]) if haze else c))
            out.face(ids)
    return out


def strata(height, seed):
    """Layers of uneven thickness: soft ones that weather back, and hard ones that stay as ledges. (from, to, hard, colour)"""
    rng, out, y, k = random.Random(seed), [], -.6, 0
    broad = [DEEP_ROCK, RED_ROCK, RED_ROCK, ORANGE_ROCK, CREAM_ROCK, ORANGE_ROCK, RED_ROCK, ORANGE_ROCK, CREAM_ROCK, CREAM_ROCK]
    while y < height:
        hard = k % 2 == 1
        thick = height * (rng.choice((.035, .05, .10)) if hard else rng.choice((.10, .17, .27)))
        ink = broad[min(9, int(10 * clamp((y + thick / 2) / height)))]
        out.append((y, y + thick, hard, mix(ink, CREAM_ROCK, .22) if hard else ink))
        y, k = y + thick, k + 1
    return out


def cliff(line, height, seed, depth=1.2, wide=3.2, low=None):
    """A wall of weathered sandstone along a line of ground points. Its face looks to the right of the way the line runs.
    Slanting buttresses stand between deep clefts. The layers run through all of them at one height, some broken away.
    low(share of the way) makes the wall lower in places."""
    rng, m = random.Random(seed), Tinted()
    spans = [hypot(b[0] - a[0], b[1] - a[1]) for a, b in zip(line, line[1:])]
    total, layers = sum(spans), strata(height, seed)
    def place(d):
        k = 0
        while k < len(spans) - 1 and d > spans[k]: d, k = d - spans[k], k + 1
        return mix(line[k], line[k + 1], d / spans[k])
    # Columns of points: (way, how far out, number of the buttress, top, leaning back, crack from, crack to).
    cells, d, k = [], 0, 0
    while d < total - .3:
        w = min(total - d, wide * rng.choice((.45, .7, 1, 1.25, 1.6)))
        top = height * rng.choice((.62, .8, .92, 1.0, 1.0)) * (low((d + w / 2) / total) if low else 1)
        lean, bold = rng.uniform(.10, .26), rng.uniform(.55, 1.25)
        cells.append((d, -rng.uniform(.3, .9), k, top * .82, lean, 0, 0))
        front = [(.16, .45), (.34, 1.0), (.58, 1.12), (.80, .62)] if rng.random() < .5 else [(.14, .7), (.38, 1.15), (.66, .85), (.88, .3)]
        if w < wide * .6: front = front[::2]
        for at, far in front: cells.append((d + w * (at + rng.uniform(-.04, .04)), bold * far + rng.uniform(-.12, .12), k, top, lean, 0, 0))
        if w > wide * .9:                            # A crack that runs through part of the front.
            c, lo = d + w * rng.uniform(.44, .52), top * rng.uniform(-.2, .3)
            hi = lo + top * rng.uniform(.45, .8)
            cells += [(c - .17, bold * 1.06, k, top, lean, 0, 0), (c, bold * 1.06, k, top, lean, lo, hi), (c + .17, bold * 1.08, k, top, lean, 0, 0)]
        d, k = d + w, k + 1
    cells.append((total, -.5, k, height * .5 * (low(1) if low else 1), .2, 0, 0))
    cells.sort()
    turns = []
    for c in cells:
        a, b = place(max(0, c[0] - 1.6)), place(min(total, c[0] + 1.6))
        l = hypot(b[0] - a[0], b[1] - a[1]) or 1
        turns.append((-(b[1] - a[1]) / l, (b[0] - a[0]) / l))
    levels = []                                      # (height, how far out, colour, number of the layer)
    for k, (lo, hi, hard, ink) in enumerate(layers):
        if hard: levels += [(lo, .24, ink, k), (hi, .15, ink, k)]
        else: levels += [(lo, .06, ink, k), *((lerp(lo, hi, t), v, mix(ink, tone_, .16), k) for t, v, tone_ in (((.30, .12, DEEP_ROCK), (.38, -.10, ORANGE_ROCK), (.72, -.04, CREAM_ROCK)) if hi - lo > 1.1 else ((.55, -.02, ink),))), (hi, -.26, mix(ink, VIOLET, .35), k)]
    broken = {(k, b): rng.random() < .34 for k in range(len(layers)) for b in range(len(cells))}
    rows, past = [], [0] * len(cells)
    for r, (y, lay, ink, k) in enumerate(levels):
        row = []
        for i, (d, far, b, top, lean, crack, end) in enumerate(cells):
            if layers[k][2] and broken[k, b]: lay_ = -.04
            else: lay_ = lay * (1 + .8 * noise(d * .9, r * 3.3, seed)) * (.45 if y > .8 * height else 1)
            y_ = y + .10 * noise(d * .45, k * 1.7, seed + 3) + .035 * (d - total / 2) * height / 20
            c, out_ = ink, far * depth + lay_ * depth * .9 - lean * max(0, y_) + .24 * noise(d * 2.3, r * 1.9, seed + 5)
            if crack < y_ < end and end: c, out_ = mix(ink, VIOLET, .9), out_ - .55 * min(1, 3 * (end - y_) / (end - crack))
            if far < 0: c = mix(c, VIOLET, .55)
            if y_ > top:                             # Past its top a buttress runs back as a broken, sandy step.
                past[i] += 1
                y_, out_, c = top + .05 * past[i] + .10 * noise(d * 1.7, seed), far * depth - lean * top - .30 * past[i] ** 1.25, mix(ink, CREAM_ROCK, .4)
            x, z = place(d + (.34 * noise(d * 1.3, k * 2.9, seed + 8) if 0 < i < len(cells) - 1 else 0))
            row.append(m.point((x + turns[i][0] * out_, y_, z + turns[i][1] * out_), c))
        rows.append(row)
    rows.append([m.point((p[0] - turns[i][0] * 2.6, p[1] - .15, p[2] - turns[i][1] * 2.6), ORANGE_ROCK) for i, p in enumerate(m.points[j] for j in rows[-1])])
    for a, b in zip(rows, rows[1:]):
        for i in range(len(cells) - 1): m.face((a[i], a[i + 1], b[i + 1], b[i]))
    return facets(m, seed)


def mesa(width, height, seed, haze):
    """A distant table of rock, as simple as can be: a foot of rubble, a steep wall with one ledge, a flat top."""
    rng, m, n = random.Random(seed), Tinted(), 13
    around_, rows = [(tau * (i + rng.uniform(-.28, .28)) / n, rng.uniform(.80, 1.12)) for i in range(n)], []
    for y, r, ink in ((0, 1.95, ORANGE_ROCK), (.40, 1.12, RED_ROCK), (.66, 1.0, RED_ROCK), (.70, 1.06, CREAM_ROCK), (.80, 1.02, CREAM_ROCK), (.82, .92, ORANGE_ROCK), (1.0, .84, ORANGE_ROCK)):
        rows.append([m.point((width / 2 * r * k * cos(a), height * y * (1 + .05 * (k - 1)), width / 2 * .75 * r * k * sin(a)), ink) for a, k in around_])
    for a, b in zip(rows, rows[1:]):
        for i in range(n): m.face((a[i], b[i], b[(i + 1) % n], a[(i + 1) % n]))
    m.face(rows[-1][::-1])
    return facets(m, seed, haze)


def block(r, seed):
    """A piece that broke off the wall: a crooked block with a slanting top."""
    rng, m, n = random.Random(seed), Tinted(), 5 + seed % 2
    turn, long, ink = [tau * (i + rng.uniform(-.25, .25)) / n for i in range(n)], rng.uniform(1.0, 1.5), rng.choice((RED_ROCK, ORANGE_ROCK, RED_ROCK, CREAM_ROCK))
    tilt, high, rows = (rng.uniform(-.3, .3), rng.uniform(-.3, .3)), rng.uniform(.65, 1.15), []
    for y, k in ((-.3, 1.0), (high * .55, 1.04), (high, .74)):
        rows.append([m.point((x, r * y + (x * tilt[0] + z * tilt[1]) * max(0, y), z), mix(ink, DEEP_ROCK, .4 * (y < 0))) for a in turn for q in (r * k * rng.uniform(.88, 1.1),) for x, z in ((q * long * cos(a), q * sin(a)),)])
    for a, b in zip(rows, rows[1:]):
        for i in range(n): m.face((a[i], b[i], b[(i + 1) % n], a[(i + 1) % n]))
    m.face(rows[-1][::-1])
    return m


def agave(size, seed):
    """A small desert plant: a rosette of thick, pointed leaves."""
    rng, m = random.Random(seed), Tinted()
    for i in range(13):
        a, rise, long, w = i * 2.4, lerp(18, 78, i / 12), size * lerp(1, .72, i / 12) * rng.uniform(.9, 1.1), size * .13
        rows = []
        for t, wide in ((0, .7), (.35, 1), (.7, .72), (1, .04)):
            e = rad(rise + 16 * t)
            d, y = long * t * cos(e), long * t * sin(e) + .02
            ink = mix(tone(52, 92, 82), tone(150, 178, 130), t) if t < 1 else tone(196, 120, 70)
            rows.append([m.point((d * cos(a) - q * wide * w * sin(a), y + h * wide * w, d * sin(a) + q * wide * w * cos(a)), mul(ink, k_)) for q, h, k_ in ((-1, .45, 1.1), (0, .1, 1), (1, .45, 1.1), (0, -.35, .6))])
        for p, q in zip(rows, rows[1:]):
            for k in range(4): m.face((p[k], p[(k + 1) % 4], q[(k + 1) % 4], q[k]))
    return m


PUFFS = 10                                           # Clouds of dust on each side, one behind the other.
DRIFT = 100                                          # Pictures that a cloud takes from the wheel to where it has gone.


def cloud(t):
    """Where a cloud is on its way: (Z, size of its discs, how solid). It starts small at the wheel, grows and thins out."""
    return -1.55 - 5.2 * t ** 1.25, .18 + .68 * t ** .7, 1.12 * (.42 - .22 * t) * smoothstep(0, .06, t) * smoothstep(1, .72, t)


def puff(k, e):
    """One cloud beside the track, seen from its own foot: soft discs that face the camera, bright on the side of the sun."""
    rng, m, t0 = random.Random(21 + 2 * k + (e > 0)), Tinted(), (k + .5) / PUFFS
    z0, size, _ = cloud(t0)
    foot, discs = (track(z0) + e * .95, 0, z0), []
    for i in range(3):
        r, t = size * rng.uniform(.75, 1.25), t0 + (i - 1) / 3 / PUFFS
        discs.append(((foot[0] + rng.gauss(0, .10 + .26 * t0), .10 + r * .55 + rng.uniform(0, .75) * t0 ** .8, cloud(t)[0] + rng.gauss(0, .12)), r))
    for c, r in sorted(discs, key=lambda d: -length(sub(d[0], EYE))):
        f = unit(sub(c, EYE))
        right = unit(cross(f, (0, 1, 0)))
        up, spin = cross(right, f), rng.uniform(0, tau)
        lit = (dot(right, SUN), dot(up, SUN))
        def dot_(q, a):
            wob = 1 + .14 * sin(3 * a + spin) + .08 * sin(5 * a - spin)
            x, y = q * wob * cos(a), q * wob * sin(a)
            glow = clamp(.5 + .55 * (x * lit[0] + y * (lit[1] + .35)))
            p = add(c, add(mul(right, x * r), mul(up, y * r)))
            return m.point(sub((p[0], max(p[1], ground(p[0], p[2]) + .01), p[2]), foot), (*mix(tone(186, 112, 78), tone(255, 214, 158), glow), (1 - q * q) ** 1.5))
        middle, rings = dot_(0, 0), [[dot_(q, tau * i / 8) for i in range(8)] for q in (.38, .72, 1)]
        for i in range(8):
            j = (i + 1) % 8
            m.face((middle, rings[0][i], rings[0][j]))
            for a, b in zip(rings, rings[1:]): m.face((a[i], b[i], b[j], a[j]))
    return m


def drift(clip, k, f):
    """A cloud in one picture of a clip: (share of its way, how solid). The engine idles without dust, and in the air less is thrown up."""
    way = (k + .5) / PUFFS + f / DRIFT
    t, solid = way % 1 if way != 1 else 1, 0
    if clip != "Idle":
        born = (f - t * DRIFT) % CLIPS[clip][1]
        solid = cloud(t)[2] * (lerp(.45, 1, smoothstep(.10, .40, t)) if clip == "Dune Bounce" and 22 < born < 47 else 1)
    return t, solid


# Stones that the rear wheels throw up: (side, speed back, up and outward, size).
FLYING = ((1, 2.6, 2.7, .25, .034), (-1, 3.1, 2.2, -.3, .026), (1, 3.4, 1.9, .55, .022), (-1, 2.2, 3.0, .1, .030), (1, 2.9, 2.4, -.15, .020), (-1, 3.6, 2.6, -.5, .024))
THROWS = {"Drive": (6, 21, 36, 52, 67, 80), "Dune Bounce": (12, 15, 18, 51, 53, 56), "Landing": (4, 5, 7, 6, 8, 9)}


def flight(i, f, start):
    """Where a stone is. Before and after its flight it lies hidden below the sand."""
    e, back, up, out, r = FLYING[i]
    t = clamp((f - start) / FPS, 0, 2 * up / 9.8 + .07)
    z = -BASE - .30 - back * t
    return track(z) + e * (.86 + out * t), -.10 + up * t - 4.9 * t * t, z


def stage_motion(s):
    """Dust that stays behind and stones that fly, in every clip. Only the scenery moves here."""
    def key(clip, name, channel, keys):
        for f, v in keys: s.tool("keyframe_insert", clip=clip, object=name, channel=channel, frame=f, value=[round(c, 4) for c in v])
    for clip, (_, n, _) in CLIPS.items():
        for k in range(PUFFS):
            wrap = round(DRIFT * (1 - (k + .5) / PUFFS))
            marks = sorted({*range(0, n, 12), n, *(w for w in (wrap, wrap + 1, wrap + 5) if 0 <= w <= n)}) if clip != "Idle" else [0, n]
            for f in marks: s.tool("animation_edit", operation="insert", clip=clip, object=f"Stage Dust {k + 1}", channel="opacity", frame=f, newValue=round(drift(clip, k, f)[1], 4), interpolation="linear")
            for e, side in ((1, "L"), (-1, "R")):
                way = [(f, cloud(drift(clip, k, f)[0])) for f in marks] if clip != "Idle" else [(f, cloud((k + .5) / PUFFS)) for f in marks]
                z0, size, _ = cloud((k + .5) / PUFFS)
                key(clip, f"Stage Cloud {side}{k + 1}", "translation", [(f, (track(z) + e * .95, 0, z)) for f, (z, _, _) in way])
                key(clip, f"Stage Cloud {side}{k + 1}", "scale", [(f, (r / size,) * 3) for f, (_, r, _) in way])
        for i in range(len(FLYING)):
            start = THROWS.get(clip, (0,) * 9)[i]
            land = start + ceil(FPS * (2 * FLYING[i][2] / 9.8 + .07)) if clip in THROWS else 0
            marks = sorted({0, n, *(f for f in range(start, land + 1, 2) if f < n), *([land] if land < n else [])}) if clip in THROWS else [0, n]
            home = flight(i, start, start)
            key(clip, f"Stage Flying Stone {i + 1}", "translation", [(f, flight(i, f, start) if start <= f <= land and clip in THROWS else home if f < start or clip not in THROWS or f == n and land < n else flight(i, f, start)) for f in marks])


def evening(d):
    """The sky toward d: gold low on the sun's side, a clear blue-green above, thin rose clouds."""
    x, y, z = d
    flat_ = hypot(x, z) or 1e-6
    near = clamp(.5 + .5 * (x * SUN[0] + z * SUN[2]) / flat_ / hypot(SUN[0], SUN[2]))
    low = mix((1.02, .62, .44), (2.3, 1.36, .62), near ** 2)
    if y < 0: return mix(low, mix((.62, .33, .18), (.34, .17, .10), smoothstep(.1, .5, -y)), smoothstep(0, .09, -y))
    c = mix(mix(low, (.34, .66, .80), smoothstep(0, .26, y)), (.06, .26, .56), smoothstep(.12, .75, y))
    k = fbm(x / (y + .16) * .8 + 4, z / (y + .16) * .8, 2.5, octaves=4)
    c = mix(c, mix((1.05, .62, .52), (2.1, 1.25, .72), near), .55 * smoothstep(.08, .55, k) * smoothstep(.02, .12, y) * smoothstep(.75, .3, y))
    sun = dot(d, SUN)
    return add(c, mul((2.6, 1.5, .6), clamp(sun, 0, 1) ** 24))


def sky_file(path, width=1024):
    """The panorama in the Radiance format, packed in runs."""
    height, rows = width // 2, []
    out = bytearray(f"#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y {height} +X {width}\n".encode())
    for y in range(height):
        v, row = pi * (y + .5) / height, []
        for x in range(width):
            p = (x + .5) / width * tau - pi
            r = evening((sin(v) * cos(p), cos(v), sin(v) * sin(p)))
            e = ceil(log2(max(r) + 1e-9) + 1e-9)
            row.append((*(min(255, int(c * 2.0 ** (8 - e))) for c in r), e + 128))
        out += bytes((2, 2, width >> 8, width & 255))
        for channel in range(4):
            values, i = bytes(c[channel] for c in row), 0
            while i < width:
                run = 1
                while i + run < width and run < 127 and values[i + run] == values[i]: run += 1
                if run > 3:
                    out += bytes((128 + run, values[i]))
                    i += run
                    continue
                start = i
                while i < width and i - start < 128 and not (i + 3 < width and values[i] == values[i + 1] == values[i + 2] == values[i + 3]): i += 1
                out += bytes((i - start,)) + values[start:i]
    path.write_bytes(out)
    return path


def open_with_sky(s):
    """Begin with a project whose sky is our own panorama. The app imports such a sky from a file, and a tool cannot,
    so the panorama goes into a saved empty project, which is then opened."""
    folder = s._temp / "sky"
    folder.mkdir(exist_ok=True)
    package = folder / "sky.macpoly"
    shutil.rmtree(package, ignore_errors=True)
    calls = [("initialize", {"protocolVersion": "2025-03-26", "clientInfo": {"name": "MacPolyExamples", "version": "3.0"}})]
    calls += [("tools/call", {"name": n, "arguments": a}) for n, a in (("scene_new", {"template": "empty", "name": s.name}), ("scene_save", {"path": str(package)}))]
    lines = "\n".join(json.dumps({"jsonrpc": "2.0", "id": i, "method": m, "params": p}) for i, (m, p) in enumerate(calls, 1)) + "\n"
    done = subprocess.run([BINARY, "mcp"], input=lines, text=True, capture_output=True, timeout=600)
    if not package.exists(): raise RuntimeError("The empty project could not be saved: " + done.stdout[-600:])
    data = sky_file(folder / "sky.hdr").read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    (package / "images").mkdir(exist_ok=True)
    (package / f"images/{digest}.hdr").write_bytes(data)
    scene = json.loads((package / "scene.json").read_text())
    key = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/sky"))
    scene["resources"].setdefault("imageResources", []).append({"displayName": "Stage Sky.hdr", "extension": "hdr", "id": key, "sha256": digest})
    scene["environment"].update(hdriImageID=key, hdriVisibleInBackground=True, hdriBackgroundBlur=0)
    text = json.dumps(scene, separators=(",", ":"), sort_keys=True).encode()
    (package / "scene.json").write_bytes(text)
    manifest = json.loads((package / "manifest.json").read_text())
    for entry in manifest["inventory"]:
        if entry["path"] == "scene.json": entry.update(bytes=len(text), sha256=hashlib.sha256(text).hexdigest())
    manifest["inventory"].append({"bytes": len(data), "path": f"images/{digest}.hdr", "sha256": digest})
    manifest["inventory"].sort(key=lambda e: e["path"])
    (package / "manifest.json").write_text(json.dumps(manifest, separators=(",", ":"), sort_keys=True))
    s.tool("scene_open", path=str(package))


def seen(turn, far, y=0.0):
    """A ground point as the camera sees it: degrees to the right of the middle, and metres away."""
    a = atan2(AIM_AT[0] - EYE[0], AIM_AT[2] - EYE[2]) - rad(turn)
    return (EYE[0] + far * sin(a), y, EYE[2] + far * cos(a))


WALL_RIGHT = [(p[0], p[2]) for p in (seen(a, d) for a, d in ((9, 19.5), (17, 16), (27, 14), (42, 12.4), (62, 11), (92, 10.2)))]
WALL_LEFT = [(p[0], p[2]) for p in (seen(a, d) for a, d in ((-94, 11), (-64, 12.6), (-44, 14), (-28, 15.5), (-14.5, 18.0)))]


def canyon(s, clip="Dune Bounce", at=0):
    """Everything around the buggy."""
    folder = s._temp / "stage"
    folder.mkdir(exist_ok=True)
    n, spots = 256, blotches(256)
    data = bytearray()
    for y in range(n):
        for x in range(n):
            v = int(232 + 13 * spots[y][x])
            data += bytes((min(255, v + 2), v, v - 3))
    s.tool("image_add", name="Stage Mottling", path=str(picture(folder / "mottling.png", n, data)))
    for name in ("Stage Sand", "Stage Rock"): s.material(name, (1, 1, 1), .95)
    s.material("Stage Plant", (1, 1, 1), .7)
    s.material("Stage Far Rock", (1, 1, 1), 1, emissive=[.13, .075, .07])
    s.tool("build_steps", label="Stage mottling", steps=[{"op": "material.texture", "materialID": "Stage Sand", "channel": "baseColor", "imageID": "Stage Mottling"}])
    s.tool("automation_run", request=json.dumps({"version": 1, "label": "Dust", "commands": [{"op": "material.add", "materialID": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}Stage Dust {k + 1}")), "name": f"Stage Dust {k + 1}", "settings": {
        "baseColor": [1, 1, 1, round(drift(clip, k, at)[1], 4)], "roughness": 1, "emissive": [.30, .17, .09], "alphaMode": "blend", "doubleSided": True}} for k in range(PUFFS)]}))
    wide = floor_mesh()
    ruts = track_mesh()
    show(s, "Stage Ground", wide, "Stage Sand", 2.3)
    show(s, "Stage Track", ruts, "Stage Sand", 2.3)
    waves_ = ripples([(*seen(-15, 6.6)[::2], 25, 3.6, 3.0, 1), (*seen(13, 9.6)[::2], 40, 3.4, 2.8, 2), (*seen(-40, 7.0)[::2], 25, 3.8, 3.0, 3)], top_of(wide, ruts))
    show(s, "Stage Ripples", Tinted().join(waves_).join(nests(top_of(wide, ruts, waves_))), "Stage Sand", 2.3)
    show(s, "Stage Cliff Right", cliff(WALL_RIGHT, 8.4, 3), "Stage Rock")
    # The left wall is broken down where the sun comes through, so that its light reaches the buggy.
    def low(t): return 1 - .72 * smoothstep(.10, .26, t) * smoothstep(.70, .54, t)
    show(s, "Stage Cliff Left", cliff(WALL_LEFT, 3.9, 6, 1.0, 2.6, low), "Stage Rock")
    haze = tone(238, 170, 130)
    for i, (turn, far, w, h, k) in enumerate(((-9.5, 20.3, 2.9, 2.7, .50), (-1.5, 21.5, 1.6, 2.0, .60), (5.0, 20.8, 2.7, 2.3, .55), (-16, 21.5, 2.4, 1.8, .62))):
        show(s, f"Stage Mesa {i + 1}", Tinted().join(mesa(w, h, i + 2, (haze, k)), seen(turn, far, -.25)), "Stage Far Rock")
    rng, stones = random.Random(4), Tinted()
    fallen = [(-27, 11.6, .46), (-25, 11.1, .30), (-29.5, 10.9, .22), (-23.5, 12.3, .42), (20, 12.6, .75), (22.5, 11.7, .42), (18.4, 12.9, .30), (24.5, 11.6, .26), (-13, 14.5, .5), (-11.6, 14.1, .25),
              (31, 10.4, .62), (34, 9.8, .33), (36.5, 10.3, .45), (47, 9.2, .55), (50, 8.9, .28), (-44, 11.8, .8), (-47.5, 11.4, .5), (-41, 11.5, .38), (-50.5, 11.9, .62), (-38, 11.8, .3), (-60, 10.0, .45), (-33, 6.4, .16)]
    for i, (turn, far, r) in enumerate(fallen):
        p = seen(turn, far)
        stones.join(block(r, i + 1 if i else 9), (p[0], ground(p[0], p[2]) - r * .06, p[2]), (rng.uniform(-14, 14), 70 * i, rng.uniform(-14, 14)))
    for i in range(110):                             # Small stones: most of them near the fallen blocks, a few on the open sand.
        if i % 3: turn, far, _ = rng.choice(fallen); p = seen(turn + rng.gauss(0, 2.6), far - abs(rng.gauss(0, 1.1))); x, z = p[0], p[2]
        else: x, z = rng.uniform(-9, 6), rng.uniform(-10, 5.5)
        if abs(abs(x - track(z)) - .86) < .50 or hypot(x - EYE[0], z - EYE[2]) < 1.2: continue
        r = .020 + .08 * rng.random() ** 3
        stones.join(pebble(r, i), (x, ground(x, z) - r * .15, z), (0, rng.uniform(0, 360), 0))
    show(s, "Stage Rocks", facets(stones, 5), "Stage Rock")
    plants = Tinted()
    for i, (turn, far, k) in enumerate(((-25, 8.3, .42), (-29.5, 10.0, .34), (21, 10.2, .50), (26.5, 9.6, .30), (15, 13.5, .5))):
        p = seen(turn, far)
        plants.join(agave(k, i), (p[0], ground(p[0], p[2]) - .02, p[2]))
    show(s, "Stage Agaves", plants, "Stage Plant", 1, 50)
    for k in reversed(range(PUFFS)):
        z, r, _ = cloud(drift(clip, k, at)[0])
        grown = r / cloud((k + .5) / PUFFS)[1]
        for e, side in ((1, "L"), (-1, "R")):
            show(s, f"Stage Cloud {side}{k + 1}", puff(k, e), f"Stage Dust {k + 1}")
            s.tool("object_transform", object=f"Stage Cloud {side}{k + 1}", translation=[round(v, 4) for v in (track(z) + e * .95, 0, z)], scale=[round(grown, 4)] * 3)
    for i in range(len(FLYING)):
        start = THROWS.get(clip, (99,) * 9)[i]
        show(s, f"Stage Flying Stone {i + 1}", facets(pebble(FLYING[i][4], 200 + i), i), "Stage Rock")
        s.tool("object_transform", object=f"Stage Flying Stone {i + 1}", translation=[round(v, 4) for v in flight(i, at, start)])


def pebble(r, seed):
    rng, m = random.Random(seed), Tinted()
    top, foot = m.point((0, r * 1.1, 0), CREAM_ROCK), [m.point((r * rng.uniform(.8, 1.3) * cos(a), 0, r * rng.uniform(.8, 1.3) * sin(a)), mul(RED_ROCK, .8)) for a in (tau * i / 5 for i in range(5))]
    belt = [m.point((p[0] * .85, r * rng.uniform(.5, .8), p[2] * .85), ORANGE_ROCK) for p in (m.points[i] for i in foot)]
    for i in range(5):
        j = (i + 1) % 5
        m.face((foot[j], foot[i], belt[i], belt[j])), m.face((belt[j], belt[i], top))
    return m


def light(s):
    s.tool("environment_set", hdriRotationDegrees=0, ambientIntensity=1, exposureStops=0, hdriVisibleInBackground=True, hdriBackgroundBlur=0)
    s.tool("object_add_light", name="Low Sun", kind="directional", position=list(mul(SUN, 30)), target=[0, 0, 0], color=[1, .60, .25], intensity=30, castsShadows=True)
    s.tool("light_edit", action="set", light="Low Sun", sunAngle=4)                               # A little haze, for soft edges of the shadows.
    s.tool("object_add_light", name="Sky Fill", kind="directional", position=[14, 6, 13], target=[0, 0, 0], color=[.74, .77, 1], intensity=3.4, castsShadows=False)
    s.tool("object_add_light", name="Warm Rim", kind="point", position=[-2.6, 1.9, -2.6], color=[1, .58, .24], intensity=26, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="goldenHour", filmGrain=.0, bloomIntensity=.11, bloomThreshold=1.6, vignetteIntensity=.2, ssaoIntensity=.7, ssaoRadius=.35)
    s.tool("object_add_camera", name="Canyon View", position=list(EYE), target=list(AIM_AT), focalLengthMM=42, setActive=True)
    s.camera, s.fstop, s.focus = "Canyon View", 0.0, length(EYE)
