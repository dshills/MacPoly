"""Sable, the Queen's cardsharp. A rigged figure with a violet bob and a striped velvet tail."""
from math import sin, cos, atan2, pi, tau, sqrt
from random import Random
from scenes import parts_fighter as F, parts_alice as A, parts_alicestage as garden, parts_dusk as dusk

NAME = "Sable"
CLIP = "A Royal Flush"
INK, PLUM, WINE, BERRY, ROSE, LILAC, GOLD, LACE = map(F.rgb, (
    "#1e1029", "#391736", "#651b50", "#a42270", "#ee77ac", "#d390e6", "#efad5a", "#fac9c9"))


def materials(s):
    colors = dict(F.BODY["colors"], hair="#773a82", top="#3c1638", bottom="#663753", shoes="#2d1529")
    for name, kind in (*A.KIND.items(), *((f"Anime Body {p}", k) for p, k in A.BODY_KIND.items())):
        color = F.rgb(colors[name.split()[-1]]) if name.startswith("Anime Body") else (1, 1, 1)
        look = A.CALM.get(kind, {}).copy()
        if kind == "hair":
            look.update(inkColor=[.10, .025, .14], shadowColor=[.59, .32, .65],
                        accentColor=[.96, .56, .98], shineStrength=.37, innerLine=.21)
        if kind == "cloth":
            look.update(shadowColor=[.65, .40, .65], inkColor=[.10, .02, .11], rim=.23)
        s.material(name, color, .8, 0)
        s.tool("material_anime", materials=[name], action="set", preset=kind, **look)
    A.illustrate(s)


def body(s):
    # The idle preset creates the hand IK goals before we position the elbows.
    s.tool("character_add", name=NAME, moves=["idle"], blinks=False, expressions=False, hands=A.HANDS, **F.BODY)
    # Fold away the standard head and fit the body beneath its tailored clothing, retaining the rig.
    for ranges, pivot, scale, radius in (
        (A.HEAD, (0, 1.366 + F.LEG - F.SHORT, -.014), [.22] * 3, .0001),
        (A.WAIST, (0, .995 + F.LEG, .002), [.80, 1, .84], .05),
        (A.CHEST, (0, 1.24 + F.LEG, -.01), [.93, 1, .82], .0001)):
        s.tool("mesh_proportional_transform", object=NAME, vertexIDs=[i for a, b in ranges for i in range(a, b + 1)],
               center=list(pivot), scale=scale, radius=radius)
    for slot, part in enumerate(F.PARTS):
        s.tool("material_assign", object=NAME, material=f"Anime Body {part}", slot=slot)
    s.tool("rig_animate", skeleton=f"{NAME} Rig", clip="At Rest",
           keys=[{"frame": 0, "moves": [{"bone": "Hips", "axis": [0, 1, 0], "degrees": .001}]}])


def dress(s, label, mesh, bone, fit=None):
    if fit:
        F.set_head(fit, mesh)
        F.fitted(fit, mesh)
        if not bone.startswith(("Foot", "Shin")):
            mesh.points = [(x, y + F.LEG, z) for x, y, z in mesh.points]
    obj = f"{NAME} {label}"
    F.piece(s, obj, mesh, sure=fit == "Head", bend=.9 if fit == "Sleeve" else .3)
    F.hold(s, NAME, bone, obj)


def face():
    m = F.head("playful")
    for i, (r, g, b) in enumerate(m.colors):
        if b > g * 1.20 and b > r * 1.15:
            m.colors[i] = (b * .84, g * .18, b * .77)
    # Lift the corners of the smile along with the adjacent cheeks.
    m.points = [(x, y + .004 * F.smoothstep(.004, .021, abs(x)) * F.smoothstep(.030, 0, abs(y - 1.428))
                 * F.smoothstep(.058, .094, z), z) for x, y, z in m.points]
    return m


def bob():
    m = F.hair(swept=False)
    # Sweep the fringe to one side, and roll each layer of the bob outward.
    m.points = [(x + .016 * F.smoothstep(.05, .105, z) * F.smoothstep(1.61, 1.51, y),
                 max(y, 1.388 + .007 * cos(x * 45)) if y < 1.41 else y, z) for x, y, z in m.points]
    for side in (-1, 1):
        for i in range(10):
            z = .09 - .018 * i
            y = 1.443 + .012 * sin(i * 2.4) - .009 * i
            F.lock(m, [(side * .035, 1.631, z * .34), (side * .083, 1.555, z),
                       (side * .113, 1.49, z), (side * .118, y, z + .017),
                       (side * (.134 + .013 * sin(i)), y - .008, z + .012),
                       (side * .141, y + .021, z - .008)], .042, .023,
                   lambda p: F.unit((p[0], .006, p[2])), 23, 12, 31 + i, root=.7)
    for i in range(6):
        u = i / 5
        F.lock(m, [(.022 + .003 * i, 1.645, .024), (-.014, 1.611 + .009 * u, .092),
                   (-.066 - .018 * u, 1.553 + .026 * u, .099),
                   (-.129 + .018 * u, 1.490 + .047 * u, .064),
                   (-.150, 1.511 + .021 * u, .020)], .012 + .014 * u, .010,
               lambda p: F.unit((p[0], .006, p[2])), 23, 10, 80 + i)
    m.colors = [F.mix(PLUM, LILAC, F.smoothstep(.115, .81, c[1])) for c in m.colors]
    return m


def ears():
    m = F.Paint()
    for side in (-1, 1):
        for tint, r, h, z in ((INK, .060, .172, -.014), (ROSE, .046, .139, .009), (LACE, .032, .095, .022)):
            m.now = tint
            m.join(F.lathe([(0, 0), (r, 0), (.85 * r, h * .38), (.45 * r, h * .72),
                            (.002, h), (0, h + .002)], 24), (.076 * side, 1.548, z),
                   (0, 0, -side * 20), (1, 1, .60), slot=F.HAIR)
        m.now = GOLD
        for j in range(2):
            m.join(F.torus(.012 - .003 * j, .002, 28, 8), (.127 * side, 1.592 + j * .017, .006),
                   (90, 0, 0), slot=F.GOLD)
    return m


def fabric(m, style):
    for i, (x, y, z) in enumerate(m.points):
        r, g, b = m.colors[i]
        if style in ("Blouse", "Sleeve"):
            a = atan2(y - 1.283, z) if style == "Sleeve" else atan2(x, z)
            band = 9 * a + 7 * (abs(x) if style == "Sleeve" else y)
            base = F.mix(PLUM, BERRY if style == "Sleeve" else WINE, F.smoothstep(-.3, .3, cos(band)))
            m.colors[i] = F.mix(INK, base, min(1, .23 + r))
        elif r > .50 and g > .23:
            m.colors[i] = F.mix(F.rgb("#ac6038"), GOLD, min(1, g))
        else:
            m.colors[i] = F.mix(INK, WINE if style == "Corset" else PLUM, min(1, r * 5))
    return m


def train():
    """Open-front tailcoat with alternating velvet panels and two rows of gold piping."""
    m = F.Paint()
    def at(t, u):
        a = F.lerp(.42 + .63 * t, tau - .42 - .63 * t, u)
        edge = abs(2 * u - 1)
        low = .22 + .27 * (1 - edge) + .12 * sin(3 * a + .3)
        wave = .038 * sin(11 * a - 3 * t) + .012 * sin(19 * a + t)
        r = .135 + .235 * F.smoothstep(0, .68, t) + t * wave
        return r * sin(a) - .105 * t, F.lerp(1.119, low, t), r * cos(a) - .15 * t
    rows = [[at(i / 45, j / 150) for j in range(151)] for i in range(46)]
    F.cloth_grid(m, rows, closed=False, lining=PLUM, thick=.004,
                 color=lambda t, u, p: F.mix(WINE, BERRY, F.smoothstep(-.4, .2, cos(16 * tau * u - 3 * t))))
    m.now = GOLD
    for edge in ([r[0] for r in rows], [r[-1] for r in rows], rows[-1]):
        m.join(F.tube(edge, .0032, 9), slot=F.GOLD)
    for side in (0, 1):
        edge = [at(t, side + (1 - 2 * side) * (.015 + .004 * sin(t * 70))) for t in (i / 160 for i in range(161))]
        m.join(F.tube(edge, .0025, 8), slot=F.GOLD)
    return m


def skirts():
    m = F.Paint()
    for i, (depth, radius, hue) in enumerate(((.269, .232, LACE), (.230, .258, ROSE), (.179, .266, BERRY))):
        def at(t, a):
            r = F.lerp(.124, radius, t ** .74) + .022 * t * sin(15 * a + i)
            return r * sin(a), 1.105 - t * (depth + .014 * cos(9 * a)), r * cos(a) * .96
        rows = [[at(j / 16, tau * k / 196) for k in range(196)] for j in range(17)]
        F.cloth_grid(m, rows, lining=PLUM, thick=.003, color=lambda t, u, p: F.mix(INK, hue, .68 + .32 * cos(tau * u * 15 + i)))
        m.now = GOLD if i == 2 else LACE
        m.join(F.tube(rows[-1], .0035, 8, closed=True), slot=F.GOLD if i == 2 else F.CLOTH)
    return m


def tail():
    path = F.curve([(0, 1.03, -.15), (.11, .83, -.35), (.33, .74, -.34), (.49, .84, -.24),
                    (.46, 1.055, -.16), (.326, 1.102, -.15), (.282, 1.031, -.12)], 126)
    radius = [.043 + .056 * F.smoothstep(0, .45, i / 126) - .094 * F.smoothstep(.81, 1, i / 126) for i in range(127)]
    m = F.Paint()
    m.join(F.tube(path, radius, 44), slot=F.HAIR)
    for i in range(len(m.points)):
        t = (i // 44 + .72 * sin(i % 44 * 2.71)) / 126
        m.colors[i] = F.mix(PLUM, ROSE, F.smoothstep(-.26, .26, cos(11 * pi * t)))
    return m


def leggings(side, upper):
    """Diamond-patterned silk, with a pair of brass-fastened leather straps."""
    m = F.Paint()
    profile = ([(.454, .064), (.524, .064), (.58, .067), (.72, .082), (.815, .090), (.886, .093), (.937, .093)]
               if upper else [(.238, .053), (.314, .064), (.387, .072), (.45, .066), (.502, .060), (.566, .063), (.60, .067)])
    pos = lambda a, y, r: (side * .075 + r * sin(a), y, .003 + r * 1.04 * cos(a))
    rows = [[pos(tau * j / 84, y, r) for j in range(84)] for y, r in F.curve(profile, 66)]
    def diamond(t, u, p):
        a, h = 7 * tau * u, 44 * p[1]
        ink = max(cos(a + h), cos(a - h))
        return F.mix(F.rgb("#8d5065"), PLUM, .22 + .4 * F.smoothstep(.74, 1, ink))
    F.cloth_grid(m, rows, axis=lambda p: (side * .075, p[1], .003), color=diamond, slot=F.CLOTH)
    if upper:
        m.now = INK
        for y, r in ((.750, .088), (.826, .094)):
            m.join(F.lathe([(r - .006, -.018), (r, -.018), (r, .018), (r - .006, .018), (r - .006, -.018)], 64),
                   (side * .075, y, .003), scale=(1, 1, 1.04), slot=F.LEATHER)
            F.buckle(m, (side * .075, y, r * 1.04 + .009), .033, .035, thick=.0024)
    return m


def chains():
    """Linked chain, brass lantern and crescent moon at the hip."""
    m = F.Paint(GOLD)
    for i in range(26):
        u = i / 25
        m.join(F.torus(.009, .0019, 16, 7),
               (-.056 - .163 * u, 1.095 - .177 * u - .023 * sin(pi * u), .136 + .028 * sin(pi * u)),
               (90, 48 * (-1) ** i, 0), (1, 1, 1.3), slot=F.GOLD)
    x, z = -.219, .136
    m.now = LILAC
    m.join(F.lathe([(0, -.05), (.023, -.05), (.036, .012), (.025, .050), (0, .05)], 8),
           (x, .856, z), slot=F.GLINT)
    m.now = GOLD
    for y, r in ((.905, .026), (.866, .036), (.806, .024)):
        m.join(F.torus(r, .004, 32, 8), (x, y, z), slot=F.GOLD)
    for j in range(6):
        m.join(F.tube([(x + r * cos(j * pi / 3), y, z + r * sin(j * pi / 3))
                       for y, r in ((.905, .026), (.866, .036), (.806, .024))], .0032, 8), slot=F.GOLD)
    m.join(F.tube([(x + .022 * sin(a), .775 - .022 * cos(a), z) for a in (F.lerp(-pi, 1.55, i / 25) for i in range(26))],
                  [.001 + .006 * sin(pi * i / 25) for i in range(26)], 10), slot=F.GOLD)
    return m


def figure(s):
    materials(s)
    body(s)
    dress(s, "Face", face(), "Head", "Head")
    dress(s, "Bob", bob(), "Head", "Hair")
    dress(s, "Ears", ears(), "Head", "Hair")
    dress(s, "Velvet tail", tail(), "Hips")
    dress(s, "Coattails", train(), "Hips")
    dress(s, "Petticoats", skirts(), "Hips")
    dress(s, "Lantern", chains(), "Hips")
    top = fabric(F.blouse(), "Blouse")
    top.now = INK
    top.join(F.lathe([(.048, 0), (.071, 0), (.069, .025), (.072, .059),
                       (.066, .064), (.056, .046), (.048, 0)], 68),
             (0, 1.314, -.009), scale=(1, 1, 1.09), slot=F.CLOTH)
    top.now = GOLD
    top.join(F.torus(.070, .0028, 72, 9), (0, 1.37, -.009), scale=(1, 1, 1.09), slot=F.GOLD)
    top.join(F.torus(.029, .004, 36, 10), (0, 1.29, .136), (90, 0, 0), (.78, 1, 1.18), slot=F.GOLD)
    top.now = LILAC
    top.join(F.sphere(1, 20, 12), (0, 1.29, .137), scale=(.020, .030, .012), slot=F.GLINT)
    dress(s, "Silk blouse", top, "Chest", "Blouse")
    dress(s, "Bodice", fabric(F.corset(), "Corset"), "Spine", "Corset")
    for side, q in ((-1, "R"), (1, "L")):
        dress(s, f"Bell sleeve {q}", fabric(F.sleeve(side), "Sleeve"), f"Upper Arm.{q}", "Sleeve")
        dress(s, f"Cuff {q}", fabric(F.bracer(side), "Cuff"), f"Forearm.{q}", "Bracer")
        dress(s, f"Garter {q}", leggings(side, True), f"Thigh.{q}")
        dress(s, f"Stocking {q}", leggings(side, False), f"Shin.{q}")
        shaft = fabric(F.boots(side, "shaft"), "Boot")
        shaft.points = [(x, y - .38 * max(0, y - .10), z) for x, y, z in shaft.points]
        dress(s, f"Boot {q}", shaft, f"Shin.{q}", "Boot")
        dress(s, f"Heel {q}", fabric(F.boots(side, "sole"), "Boot"), f"Foot.{q}", "Sole")
    s.tool("character_dress", character=NAME, pieces=["gloves"], sleeves=0, length=1, looseness=.5,
           color="#321831", trim="#181225")
    for part in ("Gloves", "Gloves Trim"):
        s.tool("material_anime", materials=[f"{NAME} {part}"], action="set", preset="leather", shineStrength=.35)


def cards(s):
    """A pair of independently editable, floating cards and a curl of light."""
    s.material("Midnight ink", INK, .5)
    s.material("Starfire", LILAC, .3, emissive=[3.4, .59, 3.85])
    s.material("Heartlight", ROSE, .35, emissive=[1.8, .28, 1.31])
    for side in (-1, 1):
        m = F.Mesh()
        m.join(F.box(.103, .157, .006, .0025), (0, -.0785, 0))
        m.join(F.tube([(-.047, -.074, .004), (.047, -.074, .004), (.047, .074, .004), (-.047, .074, .004)],
                      .002, 8, closed=True), slot=1)
        for j in (-1, 1):
            m.join(F.sphere(1, 16, 10), (j * .016, .011, .004), (0, 0, 23 * j), (.01, .004, .002), slot=1)
            m.join(F.box(.010, .010, .002), (j * .031, j * .057, .004), (0, 0, 45), slot=2)
        grin = [(t * .033, -.031 + .019 * t * t, .005) for t in (i / 12 - 1 for i in range(25))]
        m.join(F.tube(grin, [.0007 + .004 * sin(pi * i / 24) for i in range(25)], 8), slot=1)
        s.mesh("The Joker" if side == 1 else "The Knave", m, ["Midnight ink", "Starfire", "Heartlight"],
               (.289 + side * .051, 1.697 + side * .009, .202 + side * .011), (0, -10, -22 * side))
    m = F.Mesh()
    rng = Random(92)
    for i in range(3):
        line = [(.289 + (.048 + .012 * i) * sin(t * 8 + i * .32), 1.785 + .088 * t, .210 + .044 * cos(t * 8))
                for t in (j / 52 for j in range(53))]
        m.join(F.tube(line, [.0003 + .0007 * sin(i * pi / 52) for i in range(53)], 7))
    for _ in range(52):
        m.join(F.sphere(rng.uniform(.0005, .0027), 8, 6), (rng.uniform(.14, .449), rng.uniform(1.65, 1.855), rng.uniform(.156, .235)))
    s.mesh("Sleight of hand", m, "Starfire")
    s.tool("object_add_light", name="Card light", kind="point", position=[.253, 1.635, .268],
           intensity=.08, color=[.86, .16, 1], castsShadows=False)


def stand(s):
    # Rest one palm on the leather belt, the other points up to the cards.
    keys = []
    for frame in range(0, 96, 12):
        b = sin(tau * frame / 96)
        moves = [
            {"bone": "Hips", "offset": [-.032, -.015 + .003 * b, -.01]},
            *F.turns("Hips", 0, 13, 5), *F.turns("Spine", 0, 4, -5),
            *F.turns("Chest", -2 - b, -4, -6), *F.turns("Head", -9 + b, -7, 13),
            {"bone": "Foot.L", "offset": [-.138, 0, -.15]},
            {"bone": "Foot.L", "flat": True, "axis": [0, 1, 0], "degrees": 8},
            {"bone": "Foot.R", "offset": [.185, 0, .119]},
            {"bone": "Foot.R", "flat": True, "axis": [0, 1, 0], "degrees": 17},
        ]
        for q, side, goal, aim, palm in (
            ("R", -1, (-.186, 1.121, .094), (.76, -.24, .6), (.28, -.8, -.3)),
            ("L", 1, (.300, 1.457, .160), (-.04, .97, .19), (-1, .12, -.33))):
            axis, angle, _ = F.turn_of((side, 0, 0), (0, -1, 0), F.unit(aim), F.unit(palm))
            moves += [{"bone": "Hand." + q, "offset": list(F.sub(goal, (-side * F.WRIST[0], F.WRIST[1], 0)))},
                      {"bone": "Hand." + q, "flat": True, "axis": list(axis), "degrees": angle}]
        keys.append({"frame": frame, "moves": moves})
    F.elbows(s, NAME, (-.87, 1.33, -.14), (.54, .51, -.23))
    s.tool("rig_animate", skeleton=f"{NAME} Rig", clip=CLIP, keys=keys, loopFrame=96)
    for side, pose in (("right", "hip"), ("left", "point")):
        s.tool("character_hands", character=NAME, side=side, pose=pose, clip=CLIP, wrist=False)


def build(s, quick=False):
    s.tool("scene_new", template="empty")
    figure(s)
    stand(s)
    cards(s)
    garden.materials(s)
    dusk.stage(s, quick)
    dusk.light(s)
    s.camera = s.tool("object_add_camera", name="Cardsharp", position=[-.36, .80, 4.4],
                      target=[0, .92, 0], focalLengthMM=102, setActive=True)
    s.tool("object_add_camera", name="Smile", position=[-.13, 1.62, 1.30],
           target=[.112, 1.60, 0], focalLengthMM=54, setActive=False)
    s.tool("animation_clip", clip=CLIP, activate=True)
    s.width, s.height = 1600, 2400
