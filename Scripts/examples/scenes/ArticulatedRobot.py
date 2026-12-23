"""A walking robot in its lab, waving with a solved arm.

Every shell is skinned to the MacPolyBot_Rig skeleton. The arm follows the RightHandWaveIK target and the MacPolyBot_Idle clip nods
the head."""
from kit import *
from scenes.parts_studio import *

RIG = "MacPolyBot_Rig"
JOINTS = {"Pelvis": (0, .95, 0), "Chest": (0, 1.37, 0), "Head": (0, 1.66, 0)}
for _side, _k in (("L", -1), ("R", 1)):
    JOINTS |= {f"Shoulder_{_side}": (.27 * _k, 1.38, 0), f"Elbow_{_side}": (.48 * _k, 1.15, 0), f"Hand_{_side}": (.64 * _k, .92, .05),
               f"Hip_{_side}": (.13 * _k, .92, 0), f"Knee_{_side}": (.14 * _k, .50, .02), f"Foot_{_side}": (.14 * _k, .10, 0)}
SHELL, DARK, COBALT, GLOW, METAL, ACCENT = range(6)
PARTS = ["Shell White", "Graphite", "CobaltJoints", "VisorGlow", "Titanium", "Signal Orange"]
FLOOR = -.14


def build(s):
    s.base(drop=["studio_stage_scene", "StagePedestal", "PedestalObsidian"])
    s.usdz_animation = False
    remove(s, "MacPolyBot")
    materials(s)
    robot(s)
    stage(s)
    lab(s)
    light(s)
    s.tool("scene_purge_unused_materials")


def materials(s):
    s.material("Shell White", (.66, .66, .64), .22, clearcoat=.8, clearcoatRoughness=.08)
    s.material("Graphite", (.035, .037, .042), .38, .4)
    s.material("CobaltJoints", (.02, .10, .42), .24, .6, clearcoat=.6)
    s.material("VisorGlow", (.3, .85, 1), .3, emissive=[.5, 1.9, 2.3])
    s.material("Titanium", (.52, .53, .55), .24, 1.0)
    s.material("Signal Orange", (.78, .20, .02), .3, clearcoat=.5)
    s.material("Platform", (.10, .105, .115), .34, .5)
    s.material("Lab Wall", (.30, .32, .34), .5)
    s.material("Lab Wall Dark", (.085, .095, .11), .45)
    s.material("Lab Floor", (.13, .14, .15), .2, clearcoat=.5)
    s.material("Lab Floor 2", (.115, .125, .135), .24, clearcoat=.4)
    s.material("Joint Line", (.03, .032, .035), .7)
    s.material("Hazard Yellow", (.72, .43, .02), .5)
    s.material("Rubber", (.02, .02, .022), .7)
    s.material("Bench Oak", (.38, .23, .12), .45, surfacePattern="woodGrain", patternScale=5)
    s.material("Screen", (.01, .03, .05), .15, emissive=[.012, .07, .11])
    s.material("Screen Line", (.3, .8, 1), .4, emissive=[.25, 1.0, 1.3])
    s.material("Light Bar", (1, 1, 1), .4, emissive=[2.4, 2.55, 2.7])


# ---- Shells ---------------------------------------------------------------
def shell(sections):
    """A smooth body from (height, half width, half depth, depth offset) sections. Gives a point for an angle and a place from 0 to 1.
    The angle is 0 at the front and grows toward +X."""
    n = len(sections) - 1
    def value(t, k):
        i = min(n - 1, int(t * n))
        f = t * n - i
        a, b, c, d = (sections[max(0, min(n, i + o))][k] for o in (-1, 0, 1, 2))
        return .5 * (2 * b + (c - a) * f + (2 * a - 5 * b + 4 * c - d) * f * f + (3 * b - a - 3 * c + d) * f ** 3)
    def at(a, t):
        y, w, d, z = (value(t, k) for k in range(4))
        c, q = cos(a), sin(a)
        return (w * abs(q) ** .78 * (1 if q > 0 else -1), y, z + d * abs(c) ** .78 * (1 if c > 0 else -1))
    return at


def core(at, sides=24, rows=7, shrink=.93, slot=DARK):
    """The closed body under the plates."""
    m, lines = Mesh(), []
    for j in range(rows + 1):
        ring = [at(tau * i / sides, j / rows) for i in range(sides)]
        c = mul((sum(p[0] for p in ring), sum(p[1] for p in ring), sum(p[2] for p in ring)), 1 / sides)
        lines.append([add(c, mul(sub(p, c), shrink)) for p in ring])
    ids = m.grid(lines, True, slot)
    m.face(ids[0][::-1], slot)
    m.face(ids[-1], slot)
    return m


def panel(at, a0, a1, t0, t1, slot=SHELL, across=8, up=5, lift=.007):
    """A raised plate with rounded edges between two angles in degrees and two heights."""
    a0, a1 = a0 * pi / 180, a1 * pi / 180
    def place(u, v, h):
        a, t, e = lerp(a0, a1, u), lerp(t0, t1, v), .01
        n = unit(cross(sub(at(a + e, t), at(a - e, t)), sub(at(a, min(1, t + e)), at(a, max(0, t - e)))))
        return add(at(a, t), mul(n, h))
    middle = (t0 + t1) / 2
    eu = min(.2, .006 / (length(sub(at(a1, middle), at(a0, middle))) + 1e-6))
    ev = min(.2, .006 / (length(sub(at(a0, t1), at(a0, t0))) + 1e-6))
    def stops(e, n): return [0, 0, e] + [lerp(e, 1 - e, i / n) for i in range(1, n)] + [1 - e, 1, 1]
    us, vs = stops(eu, across), stops(ev, up)
    drop = {0: -.012, 1: lift * .6}
    def height(i, count): return drop.get(min(i, count - 1 - i), lift)
    m = Mesh()
    m.grid([[place(u, v, min(height(i, len(us)), height(j, len(vs)))) for i, u in enumerate(us)] for j, v in enumerate(vs)], slot=slot)
    return m


def aim(m, a, b, roll=0):
    """Move a mesh that is built along +Y from the origin so that it runs from a toward b."""
    d = unit(sub(b, a))
    u = unit(cross(d, (0, 0, 1)))
    v = cross(u, d)
    c, q = cos(roll * pi / 180), sin(roll * pi / 180)
    u, v = add(mul(u, c), mul(v, q)), sub(mul(v, c), mul(u, q))
    return Mesh().join(m).bend(lambda x, y, z: add(a, add(mul(u, x), add(mul(d, y), mul(v, z)))))


def ball(radius, slot=COBALT):
    """A joint: a ball with a machined belt."""
    r = radius
    return sphere(r, 22, 12, slot).join(lathe([(r * .9, -r * .16), (r * 1.05, -r * .13), (r * 1.05, r * .13), (r * .9, r * .16)], 24), slot=METAL)


def hub(radius, width):
    """A round motor with covers, along X through a joint."""
    r = radius
    m = cylinder(r, width, 24, bevel=r * .12, slot=DARK)
    cap = lathe([(r * .84, 0), (r * .82, .006), (r * .5, .009), (r * .46, .005), (r * .2, .005), (r * .17, .010), (0, .011)], 20)
    m.join(cap, (0, width, 0), slot=COBALT).join(cap, rot=(180, 0, 0), slot=COBALT)
    return Mesh().join(m, (width / 2, 0, 0), (0, 0, 90))


def bolts(points, radius=.0055, slot=METAL):
    m = Mesh()
    for p, turn in points: m.join(lathe([(radius, 0), (radius * .9, .003), (0, .0035)], 8), p, turn, slot=slot)
    return m


def chest():
    at = shell([(1.13, .105, .080, 0), (1.17, .135, .100, 0), (1.25, .178, .128, .004), (1.35, .205, .145, .008), (1.42, .200, .132, .002), (1.465, .150, .102, -.004), (1.49, .085, .070, -.006)])
    m = core(at, rows=9)
    for k in (-1, 1):
        a0, a1 = sorted((k * 4, k * 62))
        m.join(panel(at, a0, a1, .50, .86)).join(panel(at, a0, a1, .22, .475, across=8, up=4))
        a0, a1 = sorted((k * 118, k * 176))
        m.join(panel(at, a0, a1, .22, .86))
        a0, a1 = sorted((k * 72, k * 108))
        m.join(panel(at, a0, a1, .12, .44, METAL, 5, 5))
        m.join(tube([(k * .05, 1.47, .035), (k * .062, 1.52, .040), (k * .040, 1.585, .030)], .007, 8), slot=METAL)
    m.join(panel(at, -34, 34, .07, .20, ACCENT, 8, 2))
    ring = lathe([(.034, -.01), (.052, -.01), (.052, .008), (.046, .014), (.038, .014), (.034, .008)], 36, METAL)
    ring.join(lathe([(.034, .004), (.02, .009), (0, .010)], 32), slot=GLOW)
    m.join(ring, add(at(0, .62), (0, 0, .004)), (82, 0, 0))
    for i in range(5): m.join(torus(.052 - .002 * i, .010, 20, 5), (0, 1.488 + .019 * i, -.004), slot=DARK)
    pack = shell([(1.18, .10, .045, -.150), (1.22, .125, .055, -.155), (1.36, .125, .055, -.155), (1.42, .10, .045, -.148)])
    return m.join(core(pack, 24, 6, 1)).join(panel(pack, 125, 235, .2, .8, COBALT, 8, 4))


def pelvis():
    at = shell([(.835, .060, .070, 0), (.86, .110, .100, 0), (.93, .150, .112, 0), (1.0, .150, .108, 0), (1.05, .115, .090, 0)])
    m = core(at)
    for a0, a1 in ((-46, 46), (134, 226)): m.join(panel(at, a0, a1, .24, .92))
    for a0, a1 in ((56, 80), (100, 124), (-80, -56), (-124, -100)): m.join(panel(at, a0, a1, .5, .92, METAL, 3, 3))
    for i in range(6): m.join(torus(.098 - .003 * (i % 2), .011, 22, 5), (0, 1.05 + .0185 * i, 0), slot=DARK)
    return m.join(lathe([(.02, 0), (.018, .006), (0, .007)], 20), (0, .955, .121), (90, 0, 0), slot=GLOW)


def head():
    at = shell([(1.565, .045, .055, .0), (1.585, .072, .085, .008), (1.64, .098, .115, .012), (1.72, .110, .126, .006), (1.79, .098, .112, -.004), (1.84, .060, .070, -.010), (1.853, .018, .022, -.012)])
    m = core(at, 26, 9, .95)
    m.join(panel(at, -64, 64, .34, .68, DARK, 11, 6, .010))
    m.join(panel(at, -176, -76, .16, .70, across=8)).join(panel(at, 76, 176, .16, .70, across=8))
    m.join(panel(at, -172, 172, .72, .93, across=24, up=5)).join(panel(at, -58, 58, .10, .31, across=12, up=4))
    for k in (-1, 1):
        spot = at(k * .42, .50)
        m.join(lathe([(.0185, -.004), (.0185, .003), (.012, .006), (0, .007)], 24), add(spot, (0, 0, .0125)), (88, k * 23, 0), slot=GLOW)
        m.join(lathe([(.0195, -.006), (.027, -.006), (.027, .005), (.021, .007)], 28), add(spot, (0, 0, .0105)), (88, k * 23, 0), slot=METAL)
        m.join(lathe([(0, 0), (.040, 0), (.040, .016), (.034, .022), (.018, .022), (.015, .017), (0, .017)], 28), (k * .106, 1.70, 0), (0, 0, -90 * k), slot=COBALT)
    m.join(tube([(.118, 1.71, -.012), (.121, 1.80, -.030), (.121, 1.92, -.040)], [.006, .004, .0025], 8), slot=METAL)
    return m.join(sphere(.008, 12, 8), (.121, 1.925, -.040), slot=ACCENT)


def upper_arm(a, b, k):
    n = length(sub(b, a))
    at = shell([(.035, .034, .036, 0), (.075, .046, .049, 0), (.15, .046, .048, 0), (n - .06, .036, .038, 0), (n - .035, .026, .028, 0)])
    arm = core(at, 14, 5)
    for a0, a1 in ((-80, 80), (100, 260)): arm.join(panel(at, a0, a1, .12, .80, across=7, up=4))
    arm.join(panel(at, -60, 60, .84, .97, ACCENT, 6, 1, .004))
    guard = shell([(-.050, .066, .070, 0), (-.01, .078, .080, 0), (.035, .068, .070, 0), (.066, .036, .038, 0), (.074, .008, .008, 0)])
    return aim(arm, a, b).join(ball(.062), a).join(aim(core(guard, 24, 8, 1, SHELL), a, add(a, (.72 * k, .70, 0))))


def fore_arm(a, b):
    n = length(sub(b, a))
    at = shell([(.030, .026, .028, 0), (.060, .042, .043, 0), (.12, .044, .044, 0), (n - .07, .033, .034, 0), (n - .035, .028, .028, 0)])
    arm = core(at, 14, 5)
    for a0, a1 in ((-80, 80), (100, 260)): arm.join(panel(at, a0, a1, .12, .82, across=7, up=4))
    arm.join(cylinder(.024, .05, 20), (0, n - .05, 0), slot=METAL)
    for i in range(3): arm.join(torus(.026, .0045, 14, 4), (0, n - .034 + .012 * i, 0), slot=DARK)
    return aim(arm.join(hub(.040, .074)), a, b)


def hand(a, elbow, roll, spread, curl):
    """A palm with four jointed fingers and a thumb."""
    m = ball(.022)
    palm = shell([(.012, .020, .016, 0), (.03, .034, .017, 0), (.075, .042, .017, 0), (.092, .038, .013, 0)])
    m.join(core(palm, 20, 6, .92)).join(panel(palm, 105, 255, .15, .9, SHELL, 6, 4, .005)).join(panel(palm, -60, 60, .25, .85, DARK, 5, 3, .003))
    def finger(root, lean, sizes, radius, bend):
        p, angle, out, lean = root, bend * .4, Mesh(), lean * pi / 180
        for j, size in enumerate(sizes):
            c = cos(angle * pi / 180)
            q = add(p, mul((sin(lean) * c, cos(lean) * c, sin(angle * pi / 180)), size))
            r = radius * (1 - .1 * j)
            out.join(sphere(r * 1.02, 7, 4), p, slot=COBALT if j == 0 else DARK)
            out.join(aim(lathe([(0, size * .10), (r * .8, size * .12), (r, size * .25), (r * .92, size * .8), (r * .7, size * .92), (0, size * .94)], 8), p, q), slot=SHELL if j < len(sizes) - 1 else DARK)
            p, angle = q, angle + bend
        return out
    for i, sizes in enumerate(((.036, .028, .022), (.042, .031, .024), (.040, .030, .023), (.032, .024, .020))):
        m.join(finger((-.030 + .020 * i, .092 - .004 * abs(i - 1.4), 0), (i - 1.5) * spread, sizes, .0086, curl))
    m.join(finger((-.040, .040, .004), -48, (.034, .030, .022), .0098, curl * .7))
    return aim(m, a, add(a, sub(a, elbow)), roll)


def thigh(a, b):
    n = length(sub(b, a))
    at = shell([(.02, .046, .050, 0), (.08, .070, .076, 0), (.17, .070, .076, .002), (.30, .054, .058, .004), (n - .035, .040, .044, .002)])
    leg = core(at, 16, 6)
    for a0, a1 in ((-78, 78), (102, 258)): leg.join(panel(at, a0, a1, .16, .88, across=8, up=6))
    for a0, a1 in ((83, 97), (263, 277)): leg.join(panel(at, a0, a1, .22, .80, ACCENT, 2, 5, .003))
    return aim(leg, a, b).join(ball(.064), a)


def shin(a, b):
    n = length(sub(b, a))
    at = shell([(.03, .036, .040, 0), (.08, .050, .056, -.006), (.15, .052, .062, -.010), (.27, .038, .044, -.004), (n - .045, .030, .032, 0)])
    leg = core(at, 16, 6)
    for a0, a1 in ((-74, 74), (106, 254)): leg.join(panel(at, a0, a1, .14, .86, across=8, up=6))
    cap = shell([(-.050, .030, .012, .044), (-.02, .042, .016, .050), (.03, .042, .016, .050), (.055, .028, .012, .044)])
    leg.join(core(cap, 20, 6, 1, SHELL)).join(hub(.052, .098))
    for k in (-1, 1): leg.join(tube([(k * .034, .06, -.040), (k * .030, n - .02, -.034)], .007, 8), slot=METAL)
    return aim(leg, a, b)


def foot(a):
    x, _, z = a
    sole = shell([(.0, .052, .130, .035), (.008, .060, .142, .035), (.022, .060, .142, .035), (.028, .056, .136, .035)])
    top = shell([(.028, .054, .132, .035), (.050, .052, .120, .026), (.075, .042, .078, .004), (.094, .032, .044, -.004)])
    m = Mesh().join(ball(.036), a).join(core(sole, 32, 4, 1), (x, 0, z)).join(core(top, 32, 6, .97), (x, 0, z))
    for a0, a1 in ((-70, 70), (110, 250)): m.join(panel(top, a0, a1, .06, .80, across=12, up=5, lift=.005), (x, 0, z))
    return m


def robot(s):
    j = JOINTS
    made = [("MacPolyBot", "Chest", chest()), ("MacPolyBot_Pelvis", "Pelvis", pelvis()), ("MacPolyBot_Head", "Head", head())]
    for side, k in (("L", -1), ("R", 1)):
        a, e, h, hip, knee, ankle = (j[f"{n}_{side}"] for n in ("Shoulder", "Elbow", "Hand", "Hip", "Knee", "Foot"))
        wave = hand(h, e, 0, 7, 7) if k > 0 else hand(h, e, 90, 2, 20)
        made += [(f"MacPolyBot_UpperArm_{side}", f"Shoulder_{side}", upper_arm(a, e, k)), (f"MacPolyBot_ForeArm_{side}", f"Elbow_{side}", fore_arm(e, h)),
                 (f"MacPolyBot_Hand_{side}", f"Hand_{side}", wave), (f"MacPolyBot_Thigh_{side}", f"Hip_{side}", thigh(hip, knee)),
                 (f"MacPolyBot_Shin_{side}", f"Knee_{side}", shin(knee, ankle)), (f"MacPolyBot_Foot_{side}", f"Foot_{side}", foot(ankle))]
    for name, joint, m in made:
        s.mesh(name, m, PARTS)
        s.tool("rig_bind_automatic_weights", object=name, skeleton=RIG, useDualQuaternion=True)
        s.tool("rig_paint_weights", object=name, joint=joint, mode="set", strength=1, radius=1000, center=list(j[joint]))


# ---- The lab --------------------------------------------------------------
def stage(s):
    m = lathe([(0, FLOOR), (.98, FLOOR), (.98, -.10), (.96, -.085), (.88, -.08), (.86, -.075), (.86, -.022), (.84, -.004), (.815, 0), (.80, -.004), (0, -.004)], 72)
    for i in range(1, 32, 2):
        a = tau * i / 32
        m.join(box(.10, .003, .045), (.925 * sin(a), -.0835, .925 * cos(a)), (0, i * 11.25, 0), slot=1)
    m.join(bolts([((.76 * sin(a), -.004, .76 * cos(a)), (0, 0, 0)) for a in (tau * (i + .5) / 6 for i in range(6))], .014, 2))
    m.join(torus(.862, .006, 72, 4), (0, -.048, 0), slot=3)
    m.join(disc(.60, .615, -.0035, 96), slot=2).join(disc(.30, .306, -.0035, 72), slot=2)
    s.mesh("StagePedestal", m, ["Platform", "Hazard Yellow", "Titanium", "VisorGlow"])


def lab(s):
    s.mesh("LabFloor", slabs(9.6, 8, 1.6, .006, .04, .003, 2), ["Lab Floor", "Lab Floor 2", "Joint Line"], (0, FLOOR, .6))
    wall = Mesh().join(box(7.4, 3.3, .04), (0, 0, -.03), slot=2)
    for i in range(6):
        x = -3 + 1.2 * i
        for k, (y, h) in enumerate(((0, .55), (.56, .95), (1.52, .95), (2.48, .75))):
            wall.join(box(1.18, h - .012, .05, .010, 1), (x, y, 0), slot=int(k == 0 or (i, k) in ((1, 2), (4, 1))))
        wall.join(bolts([((x + dx, y, .025), (90, 0, 0)) for y in (.62, 1.44, 1.58, 2.40) for dx in (-.53, .53)], .010, 3))
    s.mesh("LabWall", wall, ["Lab Wall", "Lab Wall Dark", "Joint Line", "Titanium"], (0, FLOOR, -2.4))
    s.instance("LabWall", "LabWall_Side", (-3.6, FLOOR, .9), (0, 90, 0))
    bar = box(2.2, .05, .09, .008, 1).join(box(2.1, .012, .06, .004, 1), (0, -.010, 0), slot=1)
    s.mesh("LightBar_1", bar, ["Graphite", "Light Bar"], (-1.9, 2.55, -2.27), (68, 0, 0))
    s.instance("LightBar_1", "LightBar_2", (.9, 2.55, -2.27), (68, 0, 0))
    bench_and_tools(s)
    screen(s)
    cables(s)


def bench_and_tools(s):
    m = Mesh().join(planks(2.5, .72, 5, .05, .002, bevel=.004, tones=1), (0, .92, 0), slot=0)
    for x in (-1, 1):
        for z in (-1, 1): m.join(box(.06, .87, .06, .006, 1), (x * 1.16, 0, z * .29), slot=1)
        m.join(box(.05, .05, .56, .005, 1), (x * 1.16, .18, 0), slot=1)
    m.join(box(2.4, .025, .6, .004, 1), (0, .22, 0), slot=1).join(box(.6, .56, .56, .008, 1), (.78, .3, 0), slot=1)
    for i in range(3):
        y = .315 + .182 * i
        m.join(box(.56, .17, .02, .006, 2), (.78, y, .285), slot=2)
        m.join(tube([(.66, y + .085, .297), (.66, y + .085, .325), (.90, y + .085, .325), (.90, y + .085, .297)], .006, 8), slot=3)
    s.mesh("LabBench", m, ["Bench Oak", "Graphite", "CobaltJoints", "Titanium"], (-1.95, FLOOR, -1.92))
    top = FLOOR + .92
    stand = lathe([(0, 0), (.075, 0), (.078, .008), (.07, .014), (.014, .02), (.012, .09), (.03, .10), (0, .10)], 36)
    spare = head().bend(lambda x, y, z: (x, y - 1.555, z))
    s.mesh("SpareHead", Mesh().join(spare, (0, .09, 0)).join(stand, slot=METAL), PARTS, (-2.02, top, -1.86), (0, 30, 0))
    case = box(.42, .16, .22, .012, 2).join(box(.43, .02, .23, .008, 1), (0, .14, 0), slot=1)
    case.join(tube([(-.08, .16, 0), (-.08, .205, 0), (.08, .205, 0), (.08, .16, 0)], .009, 10), slot=1)
    for x in (-.13, .13): case.join(box(.035, .05, .012, .003, 1), (x, .115, .115), slot=2)
    s.mesh("ToolCase", case, ["Signal Orange", "Graphite", "Titanium"], (-2.62, top, -1.92), (0, 12, 0))
    driver = lathe([(0, 0), (.012, .002), (.014, .02), (.010, .07), (.013, .085), (.006, .09), (.003, .1), (.003, .19), (0, .192)], 12)
    tools = Mesh()
    for i, (x, z, turn) in enumerate(((0, 0, 24), (.06, .03, 31), (.13, .02, 17))): tools.join(driver, (x, .014, z), (90, turn, 0), slot=i % 2)
    s.mesh("Screwdrivers", tools, ["Signal Orange", "CobaltJoints"], (-1.62, top, -1.72))


def screen(s):
    """A wall display with a line drawing of the robot."""
    m = box(1.5, .92, .05, .012, 2).join(box(1.44, .86, .004), (0, .03, .024), slot=1)
    def line(points, r=.0028): m.join(tube([(x, y, .030) for x, y in points], r, 4), slot=2)
    def spot(p): return (-.32 + p[0] * .40, .06 + p[1] * .40)
    bones = [("Head", "Chest"), ("Chest", "Pelvis"), ("Shoulder_L", "Shoulder_R"), ("Hip_L", "Hip_R")]
    bones += [(f"{a}_{q}", f"{b}_{q}") for q in "LR" for a, b in (("Shoulder", "Elbow"), ("Elbow", "Hand"), ("Hip", "Knee"), ("Knee", "Foot"))]
    for a, b in bones: line([spot(JOINTS[a]), spot(JOINTS[b])])
    for p in JOINTS.values(): m.join(torus(.013, .003, 10, 3), (*spot(p), .030), (90, 0, 0), slot=2)
    line([spot((.10 * cos(a), 1.74 + .12 * sin(a))) for a in (tau * i / 20 for i in range(21))])
    for row, seed in ((.66, 1), (.42, 2), (.18, 3)):
        line([(.05 + .60 * i / 28, row + .07 * noise(i * .3, seed) * (1 + .6 * sin(i * .8))) for i in range(29)])
        line([(.05, row - .09), (.65, row - .09)], .0012)
    s.mesh("LabScreen", m, ["Graphite", "Screen", "Screen Line"], (.98, 1.10, -2.33))


def cables(s):
    m = Mesh()
    for i, x in enumerate((-.10, 0, .10)):
        run = [(x * .5, FLOOR + .05, -.95), (x, FLOOR + .018, -1.2), (x * 2.2 + .15, FLOOR + .018, -1.75), (x + .4, FLOOR + .018, -2.15), (x + .4, FLOOR + .3, -2.34)]
        m.join(tube(curve3(run, 8), .016, 8), slot=i % 2)
    m.join(box(.4, .10, .12, .012, 2), (0, FLOOR, -.98), slot=2).join(box(.46, .26, .10, .012, 2), (.4, FLOOR + .24, -2.34), slot=2)
    s.mesh("PowerCables", m, ["Rubber", "Signal Orange", "Graphite"])


def light(s):
    s.tool("environment_set", preset="studio", ambientIntensity=.28, exposureStops=0, hdriVisibleInBackground=False, backgroundColor=[.02, .024, .03])
    softbox(s, "StudioStage_KeySoftbox", (2.6, 3.6, 3.2), (0, 1.0, 0), (1.5, 1.5), 26, (1, .94, .86))
    softbox(s, "StudioStage_FillSoftbox", (-3.0, 2.2, 3.4), (0, 1.0, 0), (2, 2), 9, (.62, .80, 1))
    softbox(s, "StudioStage_RimSoftbox", (-1.7, 3.0, -1.6), (0, 1.3, 0), (1.1, .9), 22, (.72, .88, 1))
    s.tool("object_add_light", name="BenchLight", kind="point", position=[-1.8, 2.15, -1.6], color=[1, .82, .6], intensity=4, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", bloomIntensity=.10, vignetteIntensity=.18)
    camera(s, "StudioStage_HeroCamera", (1.65, 1.42, 4.35), (.02, .90, 0), 46)
