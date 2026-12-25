"""A desk sculpture of beech, walnut and brass. Glass marbles roll down a spiral, circle a funnel, zigzag past two bells,
turn a paddle wheel and gather in a round tray. Every marble, the bells and the wheel are solved by the physics of the scene."""
from kit import *
from math import degrees, asin, copysign
import json
import struct
import zlib

FPS, LAST = 30, 299
GRAVITY = 42.0          # the sculpture is modeled ten times life size, so things fall a little faster than 1 g
BALL = .11              # radius of a marble
GROOVE = .128           # radius of the routed groove
TOWER = (-1.75, -.1)    # x and z of the brass column
COIL, PITCH = .66, .41  # radius and drop per turn of the spiral
TURNS, QUEUE = 2.0, .85 # turns after the gate, and turns that hold waiting marbles
EXIT = 4.47             # height of the groove where the spiral ends
FUNNEL = (1.35, 3.94, 0.0)
RAMPS = (((1.68, 3.02), (-.26, 2.75)), ((-1.02, 2.38), (1.56, 2.02)), ((2.28, 1.65), (-.42, 1.28)))
WHEEL = (-.62, .78, 0.0)
TRAY = 1.05
STEP = .15              # extra drop under the gate, so that marbles leave it briskly
GATE_TIP = .165         # how low the gate pins reach above the groove
BEAT = 15               # frames from one marble to the next


# ---- Paths and sections --------------------------------------------------
def groove(half=.185, low=-.075, lip=.112, steps=9):
    """Edges of a track across the way it runs, as (sideways, up) from the bottom of the groove, each with its material slot.
    The routed cut is one smooth run. A dark layer runs along the lower part."""
    a, c, seam = acos((GROOVE - lip) / GROOVE), .014, low + .045
    cut = [(GROOVE * sin(a * (1 - 2 * i / steps)), GROOVE - GROOVE * cos(a * (1 - 2 * i / steps))) for i in range(steps + 1)]
    corners = [(-half + c, lip), (-half, lip - c), (-half, seam), (-half, low + c), (-half + c, low), (half - c, low), (half, low + c), (half, seam), (half, lip - c), (half - c, lip)]
    dark = {2, 3, 4, 5, 6}
    return [([cut[-1], corners[0]], 0), *(([a, b], 1 if i in dark else 0) for i, (a, b) in enumerate(zip(corners, corners[1:]))), ([corners[-1], cut[0]], 0), (cut, 0)]


def sweep(path, runs):
    """Pull the edges along a path and keep them upright."""
    m = Mesh()
    frames = []
    for i, p in enumerate(path):
        d = sub(path[min(i + 1, len(path) - 1)], path[max(i - 1, 0)])
        frames.append((p, unit((-d[2], 0, d[0]))))
    def at(f, q): return add(f[0], (f[1][0] * q[0], q[1], f[1][2] * q[0]))
    for run, slot in runs:
        m.grid([[at(f, q) for q in run] for f in frames], slot=slot, smooth=True)
    outline = [q for run, _ in runs for q in run[:-1]]
    for f, flip in ((frames[0], True), (frames[-1], False)):
        ids = [m.point(at(f, q)) for q in outline]
        for t in triangles(outline):
            m.face([ids[i] for i in (t[::-1] if flip else t)], runs[-1][1])
    return m


GRAIN = 2.6  # meters of wood on one picture


def wood(m, flow=None):
    """Lay the grain along X, or along flow(point) -> (along, across)."""
    def uvs():
        for f in m.faces:
            n = m.normal(f)
            axis = max(range(3), key=lambda k: abs(n[k]))
            for c in f:
                p = m.points[c]
                u, v = flow(p) if flow else ((p[2], p[1] + .37), (p[0], p[2] + .11), (p[0], p[1] + .71))[axis]
                yield u / GRAIN
                yield 2 * v / GRAIN
    m.corner_uvs = uvs
    return m


def along_spiral(p):
    """Grain that bends with the spiral and runs on along the straight track."""
    x, z = p[0] - TOWER[0], p[2] - TOWER[1]
    if x > 0 and p[1] < EXIT + .13 and z > COIL - .2: return -x, z - COIL + p[1] - EXIT + .085 * x
    share = ((atan2(z, x) - pi / 2) / tau) % 1
    t = min((share + k for k in range(-1, 5)), key=lambda t: abs(height(t) - p[1] + .02))
    return tau * COIL * t, hypot(x, z) - COIL + p[1] - height(t)


def volume(m):
    total = 0
    for f in m.faces:
        for b, c in zip(f[1:], f[2:]):
            total += dot(m.points[f[0]], cross(m.points[b], m.points[c])) / 6
    return total


def outward(m):
    if volume(m) < 0: m.faces = [f[::-1] for f in m.faces]
    return m


def height(t):
    return EXIT + PITCH * t + STEP * smoothstep(TURNS - .06, TURNS + .09, t)


def on_coil(t):
    a = pi / 2 + tau * t
    return TOWER[0] + COIL * cos(a), height(t), TOWER[1] + COIL * sin(a)


def coil(high, low, steps=42):
    """Points of the spiral, in turns counted upward from its end at the front."""
    n = max(2, round((high - low) * steps))
    return [on_coil(lerp(high, low, i / n)) for i in range(n + 1)]


def link():
    """From the end of the spiral to the edge of the funnel."""
    z, end, n = TOWER[1] + COIL, FUNNEL[0] - .28, 3
    return [(lerp(TOWER[0], end, i / n), EXIT - (end - TOWER[0]) * .085 * (i / n), z) for i in range(n + 1)]


# ---- Moving and fixed parts of the machine -------------------------------
def spiral(extra=0.0):
    return wood(outward(sweep(coil(TURNS + QUEUE + extra, 0)[:-1] + link(), groove())), along_spiral)


def funnel():
    """A spun bowl with a lip and a spout. Origin at the middle of the rim."""
    R, hole, deep = .80, .255, .50
    curve = [(hole + (R - hole) * t, -deep * (1 - t) ** 1.7) for t in (i / 11 for i in range(1, 12))]
    outside = [(hole + .022, -deep - .05), (hole + .022, -deep - .02)] + [(r + .02, y - .028) for r, y in curve] + [(R + .040, .18), (R + .028, .194)]
    inside = [(R + .014, .18), *curve[::-1], (hole, -deep - .02), (hole, -deep - .05)]
    loop = outside + inside
    return outward(lathe(loop + loop[:1], 50))


def ramp(a, b, lift=.15, reach=.85):
    """A track that swoops down from a stop, with brass rails where marbles land. Slots: 0 and 1 wood, 2 brass."""
    d, size = (1 if b[0] > a[0] else -1), abs(b[0] - a[0])
    def at(x):
        return (a[0] + d * x, lerp(a[1], b[1], x / size) + lift * max(0, 1 - x / reach) ** 2, FUNNEL[2])
    steps = [reach * i / 10 for i in range(11)] + [size]
    m = outward(sweep([at(x) for x in steps], groove()))
    m.join(box(.07, .40, .37, .016, 2, 1), (a[0] - d * .035, a[1] + lift - .075, FUNNEL[2]))
    for z in (-.166, .166):
        for up in (.195, .295):
            m.join(tube([add(at(x), (0, up, z)) for x in (0, .2, .4, .6, .78)], .0125, 8, 2))
        for x in (.4, .78):
            m.join(cylinder(.012, .21 if x < .5 else .215, 8, slot=2), add(at(x), (0, .095, z)))
            m.join(sphere(.02, 10, 6, 2), add(at(x), (0, .31, z)))
    return wood(m)


def wheel():
    """A paddle wheel about Z, centered on its axle. Slots: 0 brass, 1 wood."""
    m = Mesh()
    for z in (-.165, .165):
        m.join(outward(lathe([(.24, -.011), (.38, -.011), (.38, .011), (.24, .011), (.24, -.011)], 32)), (0, 0, z), (90, 0, 0))
        for k in range(8):
            a = tau * (k + .5) / 8
            m.join(box(.022, .21, .014), (-.05 * sin(a), .05 * cos(a), z), (0, 0, a * 180 / pi))
        m.join(cylinder(.062, .03, 20), (0, 0, z - .015), (90, 0, 0))
    for k in range(8):
        a = tau * k / 8
        m.join(box(.022, .275, .30, .006, 1), (-.09 * sin(a), .09 * cos(a), 0), (0, 0, a * 180 / pi), slot=1)
    return m.join(cylinder(.115, .3, 20, slot=1), (0, 0, -.15), (90, 0, 0)).join(cylinder(.03, .52, 14), (0, 0, -.26), (90, 0, 0))


def wheel_shapes():
    out = [dict(shape="box", size=[.2, .2, .3], center=[0, 0, 0], rotationDegrees=[0, 0, t]) for t in (0, 45)]
    for k in range(8):
        a = tau * k / 8
        out.append(dict(shape="box", size=[.022, .275, .30], center=[-.2275 * sin(a), .2275 * cos(a), 0], rotationDegrees=[0, 0, a * 180 / pi]))
        for z in (-.165, .165):
            out.append(dict(shape="box", size=[.29, .13, .02], center=[-.31 * sin(a), .31 * cos(a), z], rotationDegrees=[0, 0, a * 180 / pi]))
    return out


def plunger(long=.52):
    """A gate pin. Origin on the floor of the groove, tip .15 above it, so it holds a marble by its shoulder."""
    return cylinder(.0125, long, 20, bevel=.004).bend(lambda x, y, z: (x, y + GATE_TIP, z)).join(cylinder(.05, .035, 32, bevel=.01) if long > .5 else Mesh(), (0, .15 + long, 0))


def tray():
    """A round dish. Slots: 0 wood."""
    R = TRAY
    return outward(lathe([(0, 0), (R - .02, 0), (R, .02), (R, .20), (R - .012, .222), (R - .03, .23), (R - .048, .222), (R - .06, .20), (R - .075, .12),
                          (R - .12, .075), (R - .2, .055), (.45, .038), (.13, .06), (0, .06)], 72))


def bell():
    """A hand bell without its handle. Origin at the hinge, .30 above the rim."""
    m = lathe([(.118, -.30), (.122, -.292), (.105, -.262), (.085, -.21), (.078, -.15), (.066, -.115), (.04, -.095), (0, -.09)], 22)
    m.join(lathe([(0, -.095), (.055, -.12), (.068, -.155), (.075, -.21), (.095, -.262), (.112, -.296), (.118, -.30)][::-1], 22).bend(lambda x, y, z: (x, y, z)))
    return m.join(cylinder(.011, .11, 12), (0, -.1, 0)).join(torus(.02, .007, 20, 8), (0, .0, 0), (90, 0, 0))


BELLS = {"Bell 1": (-.66, 3.0, 0), "Bell 2": (1.96, 2.27, 0)}
PINS = {"Gate Pin Front": TURNS, "Gate Pin Back": TURNS + 2 * BALL / hypot(tau * COIL, PITCH + STEP / .15 * 1.4)}


def physics(s, objects, kind="rigid", **more):
    s.tool("object_physics", action="apply", objects=objects, kind=kind, **more)


def machine(s, extra=0.0, first=0, last=LAST, phase=0, turn=(22.5, 0)):
    """The parts that marbles touch, with their physics."""
    s.mesh("Spiral Track", spiral(extra), ["Beech", "Walnut"])
    s.mesh("Funnel", funnel(), "Brass", FUNNEL)
    for i, (a, b) in enumerate(RAMPS): s.mesh(f"Ramp {i + 1}", ramp(a, b, .15 if i else .08), ["Beech", "Walnut", "Brass"])
    s.mesh("Tray", wood(tray()), "Walnut", (TOWER[0], .14, TOWER[1]))
    s.mesh("Column", cylinder(.075, 5.87, 24), "Brass", (TOWER[0], .14, TOWER[1]))
    s.mesh("Base", wood(pill(FUNNEL[0] - TOWER[0] + .2, 1.22, .14, .022)), ["Walnut", "Walnut Edge"], ((FUNNEL[0] + TOWER[0] + .2) / 2, 0, -.05))
    for name, t in PINS.items(): s.mesh(name, plunger(.18 if extra else .52), "Brass", on_coil(t))
    s.mesh("Paddle Wheel", wheel(), ["Brass", "Beech"], WHEEL, (0, 0, turn[0]))
    for name, at in BELLS.items(): s.mesh(name, bell(), "Brass", at)
    physics(s, ["Spiral Track", "Funnel", "Ramp 1", "Ramp 2", "Ramp 3", "Tray", "Column", "Base", *PINS], "obstacle", friction=.35, bounce=.1)
    s.tool("clip_create", name="Gate", startFrame=first, endFrame=last, fps=FPS)
    for name, at in PINS.items():
        (x, y, z), front = on_coil(at), name.endswith("Front")
        beats = ((0, 0), (2, 1), (7, 1), (8, 0)) if front else ((0, 1), (1, 0), (9, 0), (10, 1))
        for k in range((first - phase) // BEAT, (last - phase) // BEAT + 1):
            for f, up in beats:
                f += phase + k * BEAT
                if first <= f <= last: s.tool("keyframe_insert", object=name, channel="translation", frame=f, value=[x, y + .11 * up, z], interpolation="linear")
    s.tool("game_asset_set", objects=["Paddle Wheel"], collision=wheel_shapes())
    physics(s, ["Paddle Wheel"], shape="gameAsset", mass=3, friction=.3, bounce=0, angularDamping=.5, angularVelocity=[0, 0, turn[1]])
    s.tool("physics_joint", action="add", kind="hinge", first="Paddle Wheel", position=list(WHEEL), axis=[0, 0, 1], motorSpeed=50, motorStrength=3, name="Wheel Axle")
    for name, at in BELLS.items():
        physics(s, [name], shape="hull", mass=.6, bounce=.3, friction=.2, angularDamping=.4)
        s.tool("physics_joint", action="add", kind="hinge", first=name, position=list(at), axis=[0, 0, 1], lowerLimit=-80 if at[0] < 0 else -4, upperLimit=4 if at[0] < 0 else 80, name=f"{name} Hinge")
    s.tool("physics_scene", action="set", gravity=[0, -GRAVITY, 0], startFrame=first, endFrame=last, floorHeight=0, substeps=8, iterations=12)


def ball_physics(s, names, **more):
    physics(s, names, shape="sphere", mass=1, friction=.35, bounce=.25, linearDamping=.38, angularDamping=.1, **more)


# ---- Marbles -------------------------------------------------------------
def marble(bands, twist, sides=24, rings=10):
    """A glass ball with ribbons of color that wind from pole to pole. bands lists (first, last, slot) in shares of the way round.
    Slot 0 is the body."""
    m = sphere(BALL, sides, rings)
    for i, f in enumerate(m.faces):
        x, y, z = (sum(m.points[c][k] for c in f) for k in range(3))
        share = (atan2(z, x) / tau) % 1
        for first, last, slot in bands:
            if first <= share < last: m.slots[i] = slot
    def turn(x, y, z):
        a = twist * y / BALL
        return x * cos(a) - z * sin(a), y, x * sin(a) + z * cos(a)
    return m.bend(turn)


# name, mesh settings, materials
KINDS = [
    ("Coral Swirl", ((0, .21, 1), (.21, .29, 2), (.5, .71, 1), (.71, .79, 2)), 2.2, ["Clear Glass", "Coral Enamel", "White Enamel"]),
    ("Cobalt", ((0, .06, 1), (.33, .39, 1), (.66, .72, 1)), 2.8, ["Cobalt Glass", "White Enamel"]),
    ("Honey", ((0, .10, 1), (.5, .60, 1)), 1.8, ["Amber Glass", "Cream Enamel"]),
    ("Steel", (), 0, ["Steel"]),
    ("Turquoise Swirl", ((0, .21, 1), (.25, .29, 2), (.5, .71, 1), (.75, .79, 2)), -2.4, ["Emerald Glass", "Turquoise Enamel", "Yellow Enamel"]),
    ("Ruby", ((.1, .16, 1), (.6, .66, 1)), -2.0, ["Ruby Glass", "Cream Enamel"]),
    ("Emerald", ((0, .06, 1), (.33, .39, 1), (.66, .72, 1)), 2.4, ["Emerald Glass", "White Enamel"]),
    ("Sunshine", ((0, .25, 1), (.5, .75, 1), (.25, .33, 2), (.75, .83, 2)), 2.6, ["Clear Glass", "Yellow Enamel", "Coral Enamel"]),
]
ORDER = [0, 1, 4, 7, 2, 3, 5, 0, 7, 1, 6, 4, 2, 0, 5, 7, 1, 3, 4, 0, 2, 7, 6, 1, 5, 0, 4, 2, 7, 3, 1, 0, 4, 5, 7, 2, 6, 1]


def marbles(s, places):
    """One ball for each place. The first of a kind owns the mesh and the others share it."""
    made = {}
    for i, place in enumerate(places):
        label, bands, twist, materials = KINDS[ORDER[i % len(ORDER)]]
        name = f"Marble {i + 1:02} {label}"
        place, speed, spin = place
        if label in made: s.instance(made[label], name, place, (i * 47 % 360, i * 83 % 360, i * 29 % 360))
        else:
            s.mesh(name, marble(bands, twist), materials, place, (i * 47 % 360, i * 83 % 360, i * 29 % 360))
            s.modifier(name, "subdivide", levels=1)
            made[label] = name
        ball_physics(s, [name], velocity=list(speed), angularVelocity=list(spin))


# ---- What holds the machine up -------------------------------------------
def pill(length_x, radius, height, bevel, sides=32, slot=0, edge=1):
    """A slab with round ends along X, centered on the middle of its base, with round edges."""
    ring = [(sx * length_x / 2, cos(a), sin(a)) for sx, start in ((1, -pi / 2), (-1, pi / 2)) for a in (start + pi * i / sides for i in range(sides + 1))]
    levels = [(bevel * (1 - cos(pi / 2 * i / 5)), radius - bevel * (1 - sin(pi / 2 * i / 5))) for i in range(6)]
    levels += [(height - y, r) for y, r in reversed(levels)]
    m = Mesh()
    ids = m.grid([[(x + r * c, y, r * v) for x, c, v in ring] for y, r in levels], True, edge, True)
    m.face(ids[0][::-1], slot)
    m.face([m.point(m.points[i]) for i in ids[-1]], slot)
    return outward(m)


def supports(s):
    X, Z = TOWER
    arm = tube([(.05, -.13, 0), (.30, -.10, 0), (.50, -.045, 0), (COIL, -.012, 0)], .017, 10)
    arm.join(cylinder(.07, .014, 20, bevel=.004), (COIL, -.013, 0)).join(cylinder(.102, .07, 28, bevel=.014), (0, -.165, 0))
    count = 9
    for k in range(count):
        t = lerp(.12, TURNS + QUEUE - .06, k / (count - 1))
        x, y, z = on_coil(t)
        place, yaw = (X, y - .075, Z), -atan2(z - Z, x - X) * 180 / pi
        if k: s.instance("Spiral Arm 1", f"Spiral Arm {k + 1}", place, (0, yaw, 0))
        else: s.mesh("Spiral Arm 1", arm, "Brass", place, (0, yaw, 0))
    m = lathe([(0, 0), (.20, 0), (.205, .012), (.19, .035), (.12, .055), (.095, .09), (.09, .13), (0, .13)], 28).bend(lambda x, y, z: (x + X, y + .195, z + Z))
    m.join(cylinder(.10, .05, 28, bevel=.012), (X, 6.01, Z))
    s.mesh("Column Fittings", m, "Brass")
    line = Mesh()  # a brass line let into the base
    size, points = FUNNEL[0] - TOWER[0] + .2, []
    for sx, start in ((1, -pi / 2), (-1, pi / 2)): points += [(sx * size / 2 + 1.12 * cos(start + pi * i / 20), 1.12 * sin(start + pi * i / 20)) for i in range(21)]
    inner = [(x - copysign(min(abs(x), size / 2), x), z, copysign(min(abs(x), size / 2), x)) for x, z in points]
    inner = [(c + x * .985, z * .985) for x, z, c in inner]
    a, b = [line.point((x, 0, z)) for x, z in points], [line.point((x, 0, z)) for x, z in inner]
    for i in range(len(a)): j = (i + 1) % len(a); line.face((b[i], b[j], a[j], a[i]))
    if line.normal(line.faces[0])[1] < 0: line.faces = [f[::-1] for f in line.faces]
    s.mesh("Base Inlay", line, "Brass", ((FUNNEL[0] + TOWER[0] + .2) / 2, .1412, -.05))
    s.mesh("Tray Ring", torus(TRAY - .03, .012, 60, 5), "Brass", (X, .368, Z))
    s.mesh("Finial", wood(sphere(.17, 24, 14)), "Walnut", (X, 6.20, Z))

    top = on_coil(TURNS + QUEUE)
    a = pi / 2 + tau * (TURNS + QUEUE)
    s.mesh("Start Block", wood(box(.37, .30, .07, .016, 3)), "Walnut", (top[0] - .035 * sin(a), top[1] - .075, top[2] + .035 * cos(a)), (0, -a * 180 / pi, 0))

    m = Mesh()  # the bridge that guides the two gate pins. Slots: 0 walnut, 1 brass
    (x, y, z), back = on_coil(PINS["Gate Pin Front"]), on_coil(PINS["Gate Pin Back"])
    mid, yaw = mul(add((x, y, z), back), .5), atan2(-(z - back[2]), x - back[0]) * 180 / pi
    bridge = box(.40, .05, .45, .014, 3).bend(lambda x, y, z: (x, y + .42, z))
    for side in (-1, 1): bridge.join(box(.10, .50, .028, .008, 2, 1), (0, -.06, side * .201))
    for px in (-.1, .1): bridge.join(lathe([(.017, 0), (.036, 0), (.036, .022), (.030, .028), (.017, .028)], 28, 1), (px, .47, 0))
    s.mesh("Gate Bridge", wood(m.join(bridge, mid, (0, yaw, 0))), ["Walnut", "Brass"])

    m = Mesh()  # two posts behind the ramps, a ring under the funnel, and bearings for the paddle wheel. Slots: 0 brass, 1 walnut
    def under(k, x):
        (ax, ay), (bx, by) = RAMPS[k]
        size, u = abs(bx - ax), abs(x - ax)
        return lerp(ay, by, u / size) + (.15 if k else .08) * max(0, 1 - u / .85) ** 2 - .075
    brackets = []
    for x, tall, ramps in ((1.35, 3.40, (0, 1, 2)), (.02, 3.05, (0, 1, 2))):
        m.join(cylinder(.034, tall - .14, 16), (x, .14, -.32))
        m.join(lathe([(0, 0), (.10, 0), (.10, .02), (.06, .04), (.045, .07), (0, .07)], 18), (x, .14, -.32))
        for k in ramps:
            y = under(k, x)
            brackets.append((x, y, 0))
        m.join(sphere(.05, 12, 8), (x, tall, -.32)) if x < 1 else None
    x, y, z = FUNNEL
    m.join(torus(.312, .02, 32, 6), (x, y - .455, z))
    m.join(tube([(x, 3.40, -.32), (x, y - .455, -.29)], .03, 16))
    x, y, z = WHEEL
    for side in (-.30, .30):
        m.join(cylinder(.024, y - .14, 20), (x, .14, side)).join(sphere(.05, 12, 8), (x, y, side))
        m.join(lathe([(0, 0), (.075, 0), (.075, .015), (.04, .03), (.03, .05), (0, .05)], 20), (x, .14, side))
    s.mesh("Ramp Posts", m, "Brass")
    arm = cylinder(.055, .08, 16).bend(lambda x, y, z: (x, y - .075, z - .32))
    arm.join(tube([(0, -.034, -.32), (0, -.034, -.18), (0, -.018, 0), (0, -.018, .12)], .017, 8)).join(cylinder(.05, .012, 16), (0, -.012, 0))
    for k, place in enumerate(brackets):
        if k: s.instance("Ramp Bracket 1", f"Ramp Bracket {k + 1}", place)
        else: s.mesh("Ramp Bracket 1", arm, "Brass", place)

    m = Mesh()  # goosenecks that hold the bells
    for (name, (x, y, z)), k in zip(BELLS.items(), (1, 2)):
        (ax, ay), d = RAMPS[k][0], -1 if x < 0 else 1
        foot = (ax + d * .035, ay + .15 + .325, 0)
        path = [foot, (foot[0], lerp(foot[1], y, .5), 0)] + [(foot[0] - d * w * (1 - cos(b)), y + .02 + .10 * sin(b), 0) for w in (abs(foot[0] - x) / 2,) for b in (pi * i / 10 for i in range(11))]
        m.join(tube(path, .014, 8)).join(cylinder(.04, .02, 16), foot).join(sphere(.026, 12, 8), (x, y + .015, 0))
    s.mesh("Bell Hangers", m, "Brass")
    x, y, z = FUNNEL
    end = link()[-1]
    s.mesh("Track Rest", box(.26, .02, .30, .006, 2).join(box(.05, .09, .05, .01, 2), (.02, -.07, .05)), "Brass", (end[0] - .16, end[1] - .097, end[2]))


# ---- Room, light and camera ----------------------------------------------
def loose_marbles(s):
    """A few on the floor. Three roll in from the left and come to rest, the others lie still."""
    still = (0, 0, 0)
    for i, (x, z, kind, speed) in enumerate(((2.95, 1.05, 7, still), (3.32, .72, 1, still), (3.72, .28, 5, still),
                                             (-4.5, .75, 0, (1.3, 0, .45)), (-3.9, 1.75, 4, (.9, 0, .12)), (-3.75, -.1, 1, (-.35, 0, .55))), 1):
        source = next(f"Marble {k + 1:02} {KINDS[n][0]}" for k, n in enumerate(ORDER) if n == kind)
        name = f"Floor Marble {i}"
        s.instance(source, name, (x, BALL * 1.003, z), (30 * i, 70 * i, 15))
        if speed == still: s.tool("object_physics", action="remove", objects=[name])
        else: ball_physics(s, [name], velocity=list(speed), angularVelocity=[degrees(speed[2] / BALL), 0, -degrees(speed[0] / BALL)])


def room(s):
    """A floor that sweeps up into the wall."""
    back, r, w = -4.4, 2.6, 26
    line = [(14, 0), (6, 0), (back + r + .01, 0)] + [(back + r - r * sin(pi / 2 * i / 24), r - r * cos(pi / 2 * i / 24)) for i in range(25)] + [(back, 9), (back, 20)]
    m = Mesh()
    m.grid([[(x, y, z) for x in (-w, -8, 8, w)] for z, y in line], smooth=True)
    if m.normal(m.faces[0])[1] < 0: m.faces = [f[::-1] for f in m.faces]
    s.mesh("Backdrop", m, "Backdrop Teal")


SUN = unit((-.66, .36, .62))  # toward the window


def window(s):
    """A wall with a tall window, outside the picture. Its bars and a branch draw the light on the backdrop."""
    m = Mesh()
    w, h = 8.0, 9.0
    def slab(x0, x1, y0, y1, d=.12, slot=0): m.join(box(x1 - x0, y1 - y0, d), ((x0 + x1) / 2, y0, 0), slot=slot)
    for x in (-w / 2, 0, w / 2): slab(x - .11, x + .11, -h / 2, h / 2)
    for y in (-h / 2, -h / 6, h / 6, h / 2): slab(-w / 2, w / 2, y - .11, y + .11)
    slab(-13, -w / 2, -9, 11); slab(w / 2, 13, -9, 11); slab(-w / 2, w / 2, h / 2, 11); slab(-w / 2, w / 2, -9, -h / 2)
    rng = random.Random(5)
    for start, end, sag in (((-1.0, 5.6), (2.6, 1.9), .9), ((4.6, 4.2), (1.2, .4), .7), ((4.6, 1.0), (2.4, -1.6), .4), ((.6, 5.4), (-1.6, 3.0), .5)):
        path = [(lerp(start[0], end[0], u), lerp(start[1], end[1], u) + sag * sin(pi * u) * .6, .5) for u in (i / 10 for i in range(11))]
        m.join(tube(path, [.045 * (1 - .07 * i) for i in range(11)], 5, 1))
        for i in range(2, 11):
            for side in (-1, 1):
                a, size = atan2(end[1] - start[1], end[0] - start[0]) + side * rng.uniform(.5, 1.0), rng.uniform(.7, 1.05)
                x, y, _ = path[i]
                leaf = [(0, 0), (.3, .13), (.62, .12), (1, 0), (.62, -.12), (.3, -.13)]
                ids = [m.point((x + size * (u * cos(a) - v * sin(a)), y + size * (u * sin(a) + v * cos(a)), .5)) for u, v in leaf]
                m.face(ids, 1)
    pitch, yaw = asin(SUN[1]) * 180 / pi, atan2(SUN[0], SUN[2]) * 180 / pi
    s.mesh("Studio Window", Mesh().join(m, rot=(-pitch, 0, 0)), ["Window White", "Leaf"], add((0, 4.9, 0), mul(SUN, 14)), (0, yaw, 0))


# ---- Pictures of wood ----------------------------------------------------
def png(path, width, rows, palette):
    def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    head = struct.pack(">IIBBBBB", width, len(rows), 8, 3, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head) + chunk(b"PLTE", bytes(palette)) + chunk(b"IDAT", zlib.compress(b"".join(b"\0" + bytes(r) for r in rows), 9)) + chunk(b"IEND", b""))


def wood_picture(path, dark, light, seed, streak, pores, width=1024, height=512):
    """Straight grain along the width that repeats at every edge. Colors are sRGB, 0 to 255."""
    rng = random.Random(seed)
    def loop(count):
        """Smooth random values around a ring."""
        v = [rng.random() for _ in range(count)]
        def at(t):
            t = (t % 1) * count
            i, f = int(t), t % 1
            return lerp(v[i % count], v[(i + 1) % count], f * f * (3 - 2 * f))
        return at
    wide, fine, thread = loop(9), loop(46), loop(230)
    waves = [(rng.randint(1, 3), rng.random() * tau, rng.uniform(.004, .014)) for _ in range(4)]
    image = []
    for j in range(height):
        row = []
        for i in range(width):
            u, v = i / width, j / height
            bend = sum(a * sin(tau * (k * u + (n % 2) * v) + p) for n, (k, p, a) in enumerate(waves))
            w = v + bend
            value = streak * (.55 * wide(w) + .45 * fine(w + bend * .3)) + (1 - streak) * .6 + .22 * (thread(w) - .5)
            row.append(value)
        image.append(row)
    for _ in range(pores):  # short dark flecks along the grain
        x, y, size, deep = rng.randrange(width), rng.randrange(height), rng.randint(6, 26), rng.uniform(.10, .30)
        for k in range(size):
            image[y][(x + k) % width] -= deep * sin(pi * (k + .5) / size)
    rows = [bytes(int(63 * clamp(v)) for v in row) for row in image]
    palette = [round(lerp(a, b, (k / 63) ** .9)) for k in range(64) for a, b in zip(dark, light)]
    png(path, width, rows, palette)


def wood_material(s, name, dark, light, seed, streak, pores, rough, coat):
    path = s._temp / f"{name}.png"
    wood_picture(path, dark, light, seed, streak, pores)
    s.material(name, (1, 1, 1), rough, clearcoat=coat, clearcoatRoughness=.32)
    s.tool("image_add", name=f"{name} Grain", path=str(path))
    s.tool("build_steps", label=f"{name} grain", steps=[
        {"op": "material.texture", "materialID": name, "channel": "baseColor", "imageID": f"{name} Grain"}])


START = [  # place, speed and spin (degrees per second) of every marble at the first frame
    ((-1.7503, 0.2962, -0.4348), (0.08, -0.01, -0.14), (-84, 48, -51)),
    ((-1.9472, 0.2892, -0.5326), (0.00, 0.00, 0.00), (0, 0, 0)),
    ((-1.3620, 0.2886, -0.3503), (0.17, 0.00, 0.09), (54, -73, -81)),
    ((-2.0490, 0.2980, -0.0284), (0.00, 0.00, 0.00), (0, 0, 0)),
    ((-1.5346, 0.2886, -0.4892), (0.18, -0.00, 0.04), (1, -132, -95)),
    ((-2.1438, 0.2971, -0.6311), (0.00, 0.00, 0.00), (0, 0, 0)),
    ((-2.0891, 0.2897, -0.3628), (0.02, -0.00, -0.04), (-25, 25, -13)),
    ((-2.2851, 0.2965, -0.4625), (0.00, 0.00, 0.00), (0, 0, 0)),
    ((-2.2094, 0.2888, -0.1786), (0.05, -0.00, -0.02), (-13, -17, -29)),
    ((-2.2589, 0.2914, 0.0372), (0.00, 0.00, 0.00), (0, 0, 0)),
    ((-2.0856, 0.2884, 0.2103), (0.02, -0.00, -0.13), (-96, 21, 8)),
    ((-2.5046, 0.3043, -0.4512), (0.00, -0.00, 0.09), (53, 48, -2)),
    ((-2.0597, 0.2999, 0.5576), (-0.53, 0.01, -0.11), (-68, -198, 284)),
    ((-1.7694, 0.2974, 0.5675), (0.32, 0.01, 0.15), (66, 42, -168)),
    ((-1.9387, 0.2907, 0.3741), (-0.40, 0.01, 0.00), (11, -37, 160)),
    ((-1.3853, 0.2943, -0.0003), (-1.71, -0.20, -0.01), (0, -13, 842)),
    ((-0.5511, 1.3561, 0.0003), (-3.87, -1.76, -0.01), (-6, 13, 2060)),
    ((1.7144, 1.7059, -0.0066), (-1.60, -0.45, 0.21), (241, -213, 924)),
    ((1.5018, 2.1404, 0.0016), (3.66, -0.57, 0.01), (-10, -90, -1948)),
    ((-0.7356, 2.5263, 0.0007), (0.35, -0.14, 0.01), (-44, -118, -290)),
    ((0.0765, 2.3394, 0.0012), (2.68, -0.38, -0.06), (-62, -206, -1435)),
    ((0.1577, 2.9205, 0.0013), (-3.03, -0.43, -0.12), (-35, -244, 1636)),
    ((0.9384, 3.1271, 0.0253), (-2.70, 0.17, 0.18), (1324, -584, 331)),
    ((1.1121, 3.6189, -0.0505), (-0.69, 0.13, 2.70), (2070, -372, 188)),
    ((1.3144, 3.6107, -0.2351), (-2.84, -0.70, 0.95), (986, -676, 1635)),
    ((1.7357, 3.9445, -0.3835), (-2.24, -0.22, -1.81), (-669, -750, 1149)),
    ((-0.0156, 4.4341, 0.5589), (4.15, -0.35, 0.02), (-10, -239, -2179)),
    ((-1.6576, 4.5753, 0.5675), (4.19, -0.43, -0.15), (-310, -1371, -2002)),
    ((-2.3843, 4.7102, -0.3179), (-1.23, -0.45, 3.94), (1652, -1324, 419)),
    ((-1.7372, 4.9933, 0.5694), (3.86, -0.38, -0.09), (-313, -1092, -1710)),
    ((-2.1494, 5.1585, -0.6372), (-2.88, -0.36, 2.17), (1241, -829, 1257)),
    ((-1.0868, 5.2957, -0.1478), (-0.19, -0.28, -2.89), (-1340, -738, 260)),
    ((-1.9592, 5.5525, 0.5298), (1.38, -0.51, 0.44), (263, -311, -623)),
    ((-2.1773, 5.5982, 0.4007), (0.57, -0.07, 0.35), (208, -24, -322)),
    ((-2.3199, 5.6211, 0.2241), (0.33, -0.06, 0.50), (314, 35, -134)),
    ((-2.4042, 5.6444, 0.0120), (0.18, -0.06, 0.51), (293, 47, -165)),
    ((-2.3974, 5.6673, -0.2268), (0.04, -0.05, 0.42), (253, -2, -18)),
    ((-2.3120, 5.6900, -0.4377), (-0.15, -0.03, 0.30), (146, 57, 134)),
]
WHEEL_START = (-261.9, 262)


def build(s):
    s.tool("scene_new", template="empty", name="MarbleRun")
    looks(s)
    machine(s, turn=WHEEL_START)
    marbles(s, START)
    loose_marbles(s)
    supports(s)
    room(s)
    window(s)
    s.tool("environment_set", preset="studio", ambientIntensity=.24, exposureStops=.15, hdriRotationDegrees=0, hdriVisibleInBackground=False, backgroundColor=[.02, .16, .17])
    s.tool("object_add_light", name="Sunlight", kind="directional", position=mul(SUN, 20), target=[0, 0, 0], intensity=6, color=[1, .87, .68], castsShadows=True)
    s.tool("add_area_light", name="Soft Fill", position=[-9, 8, 9], target=[0, 2.6, 0], width=6, height=6, intensity=7, color=[.80, .93, 1], castsShadows=True)
    s.tool("object_add_light", name="Floor Marble Light", kind="spot", position=[-7.5, 5.5, 4.5], target=[-4.0, 0, 1.2], intensity=105, color=[1, .90, .74], innerConeDegrees=4, outerConeDegrees=24, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", bloomIntensity=.12, vignetteIntensity=.12)
    s.tool("object_add_camera", name="Marble Run Camera", position=[2.35, 8.3, 14.8], target=[.12, 3.10, 0], focalLengthMM=50, setActive=True)
    s.camera = "Marble Run Camera"
    s.tool("physics_simulate", action="run")
    s.tool("camera_edit", action="set", camera=s.camera, fStop=.22, focusObject="Ramp 1", blur=True)
    s.fstop, s.focus, s.denoise = .22, length(sub((2.35, 8.3, 14.8), (.7, 2.9, .1))), False
    s.frame, s.spp = 0, 600


def looks(s):
    wood_material(s, "Beech", (176, 122, 74), (236, 196, 146), 3, .42, 5200, .5, .2)
    wood_material(s, "Walnut", (44, 26, 17), (128, 82, 52), 8, .8, 6500, .52, .15)
    s.material("Walnut Edge", (.060, .028, .014), .5, clearcoat=.15, clearcoatRoughness=.32)  # plain, so that the long edge reads as one straight line
    s.material("Brass", (.86, .60, .26), .31, 1.0)
    s.material("Backdrop Teal", (.008, .125, .135), .55)
    s.material("Window White", (.8, .8, .8), .8)
    s.material("Leaf", (.05, .12, .03), .7, doubleSided=True)
    s.material("Clear Glass", (.97, 1, 1), .02, transmission=1.0, ior=1.5, clearcoat=1.0, clearcoatRoughness=.02, emissive=[.015, .022, .022])
    s.material("Cobalt Glass", (.006, .03, .44), .03, transmission=.45, ior=1.5)
    s.material("Amber Glass", (.88, .22, .008), .03, transmission=.5, ior=1.5)
    s.material("Ruby Glass", (.56, .004, .014), .03, transmission=.45, ior=1.5)
    s.material("Emerald Glass", (.004, .27, .065), .03, transmission=.45, ior=1.5)
    s.material("Steel", (.80, .82, .85), .14, 1.0)
    for name, color in (("Coral", (.82, .045, .02)), ("White", (.80, .80, .77)), ("Cream", (.80, .62, .34)), ("Turquoise", (.006, .36, .44)), ("Yellow", (.92, .40, .012))):
        s.material(f"{name} Enamel", color, .06, clearcoat=1.0, clearcoatRoughness=.03)
