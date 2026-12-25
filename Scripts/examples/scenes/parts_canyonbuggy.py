"""Shapes, motion and hand-painted pictures for the canyon buggy.

Metres, Y up, the nose toward +Z, its left side toward +X, the ground at Y = 0. Every moving part stands at its own turning axis with
no turn and no scale at rest (only the shock absorbers and the steering column lean), so that a game can drive it.
"""
from kit import *

BASE = 1.10                                          # Half the wheelbase.
MIDDLE = .50                                         # Height of the body's own origin, about which it tips.
FRONT, REAR = dict(r=.43, w=.34, x=.84), dict(r=.49, w=.43, x=.88)          # Tyre radius and width, and where the middle of the wheel stands.
ARM_F = ((.25, .47), (.64, .40))                     # Lower front arm: inner and outer joint in X and Y.
ARM_R = ((.43, .50, -.34), (.62, .49, -BASE))        # Trailing arm: front joint and hub.
SHOCK_F = ((.525, .46, BASE - .02), (.27, 1.00, BASE - .06))                # Lower mount on the arm at rest, upper mount on the body.
SHOCK_R = ((.520, .56, -.84), (.395, 1.33, -.56))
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
        for f, turn in ((ids[0], e < 0), (ids[-1], e > 0)): step.face(f if turn else f[::-1], RUBBER)
    for i in range(lugs): m.join(step, rot=(0, 360 * i / lugs, 0))
    m.join(lathe([(rim - .055, h * .30), (rim - .03, h * .84), (rim + .012, h * .90), (rim + .012, h * .70)][::-1], 20, CREAM, crease=30))
    m.join(lathe([(0, h * .16), (rim, h * .16)][::-1], 10, STEEL)).join(lathe([(0, -h * .5), (rim + .01, -h * .5)], 10, STEEL))
    s = Part().join(prism([(.05, -.052), (rim - .035, -.032), (rim - .035, .032), (.05, .052)], .05), rot=(90, 0, 0), slot=CREAM)
    s.bend(lambda x, y, z: (x, y + h * (.50 if x < .1 else .36), z))
    for i in range(spokes): m.join(s, rot=(0, 360 * i / spokes, 0))
    m.join(cylinder(.078, .10, 8, .055), (0, h * .32, 0), slot=ORANGE)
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
        rings.append([(0, yt, z)] + [(x, y, z) for x, y in half[::-1]] + [(-x, y, z) for x, y in half])
    ids = [[m.point(p) for p in r] for r in rings]
    for k, (a, b) in enumerate(zip(ids, ids[1:])):
        for i in range(13):
            j = (i + 1) % 13
            m.face((a[i], a[j], b[j], b[i]), BLACK if 6 <= k <= 8 and i in (0, 12, 1, 11) else CREAM)
    m.face(ids[0], CREAM), m.face(ids[-1][::-1], BLACK)
    blade = [(1.00, .96), (.50, 1.04), (.36, 1.09), (.40, 1.19), (.62, 1.145), (.90, 1.055)]                              # A low blade on the ridge.
    m.join(prism([(-z, y) for z, y in blade], .055), rot=(0, 90, 0), slot=TEAL)
    twins(m, Part().join(prism([(-.46, .50), (.20, .47), (.32, .58), (.14, .66), (-.32, .68), (-.46, .62)], .16), slot=TEAL), (.61, 0, 0), (0, -90, 0))      # Side ledges.
    def mouth(z, x0, x1, y0, y1, lean=0.0): return [(x0, y0, z - lean), (x0, y1, z + lean), (x1, y1 - .02, z + lean), (x1, y0 + .02, z - lean)]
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
    twins(m, tube([(.50, .94, -.50), (.37, 1.20, -1.08)], r * .85, 5, CREAM))                                                 # Rear stay.
    twins(m, tube([(.445, 1.04, .34), (.505, 1.12, -.10), (.51, 1.16, -.50)], r * .85, 5, CREAM))                             # Shoulder bar.
    for x, y, z in ((.37, 1.62, .02), (.37, 1.705, -.39), (.36, 1.20, -1.13), (.30, .82, -1.265)): m.join(line((-x, y, z), (x, y, z), r, 6), slot=CREAM)
    m.join(line((-.46, 1.06, -.51), (.375, 1.66, -.43), r * .8, 5), slot=CREAM)
    twins(m, Part().join(tube(bends([(.29, .42, 1.20), (.34, .44, 1.60), (.31, .69, 1.70), (.25, .77, 1.36)], 2, .08), r, 6), slot=STEEL))      # Bumper hoops.
    for y, z in ((.45, 1.60), (.66, 1.685)): m.join(line((-.33, y, z), (.33, y, z), r * 1.1, 6), slot=STEEL)
    # Front spring towers. The eye of each rod turns between two cheeks, inside a cap.
    twins(m, Part().join(line((.30, .80, 1.10), (.245, 1.02, BASE - .06), .034, 5), slot=CREAM)), m.join(line((-.25, 1.0, BASE - .06), (.25, 1.0, BASE - .06), .028, 6), slot=CREAM)
    for x, y, z, tilt in ((*SHOCK_F[1], 25), (*SHOCK_R[1], 9)):
        cup = Part()
        for e in (-1, 1): cup.join(box(.13, .115, .016), (0, -.055, e * .038), slot=STEEL)
        cup.join(chamfer(.14, .022, .10, .008), (0, .052, 0), slot=STEEL)
        twins(m, cup, (x, y, z), (0, 0, tilt))
    m.join(chamfer(.80, .035, .40, .012), (0, 1.68, -.155), (-12, 0, 0), slot=TEAL)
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
    twins(m, head, (.13, .24, 0), (0, 0, -42))
    pipe = bends([(.26, .30, -.02), (.42, .20, -.10), (.40, .16, -.42), (.45, .60, -.78)], 2, .10)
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
    m = Part().join(hull()).join(cage()).join(seat()).join(engine(), (0, .60, -.88))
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


WHIP, WIND = 1.05, .42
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


def front_arm():
    """A wishbone toward +X. Its inner joint, about which it turns, is the origin."""
    (xi, yi), (xo, yo) = ARM_F
    l, d, m = xo - xi, yo - yi, Part()
    for e in (-1, 1): m.join(line((0, 0, e * .15), (l, d, e * .02), .024, 5), slot=TEAL)
    return m.join(line((l * .62, d * .62 + .012, -.075), (l * .62, d * .62 + .012, .075), .018, 4), slot=TEAL)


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
    hub, r, x0, x1 = (0, REAR["r"] - ARM_R[0][1], ARM_R[1][2] - ARM_R[0][2]), REAR["r"] + .055, .655 - ARM_R[0][0], 1.085 - ARM_R[0][0]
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
    "body": body, "wheel f": lambda: wheel(FRONT["r"], FRONT["w"]), "wheel r": lambda: wheel(REAR["r"], REAR["w"]), "arm": front_arm, "upright": upright, "trailing": trailing_arm,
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
                (f"Lower Arm F{side}", m + "arm", "Body", shift((e * xi, yi, BASE)), (0, 0, 0)), (f"Upper Arm F{side}", m + "arm", "Body", shift((e * xi, yi + .15, BASE)), (0, 0, 0)),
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
