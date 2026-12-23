"""Rigid-body and cloth physics on a desk: a line of dominoes topples, two dice drop and silk hangs over a chrome ball.

The RigidDropBake clip holds the solver's motion for every domino and both dice. The silk is the solver's draped mesh."""
from kit import *
from scenes.parts_studio import *

FRAME = 32
BALL = (.15, .48, -.75)
COUNT = 30


def build(s):
    s.spp = 1200  # quick to render, and the dark wall shows every speckle
    s.base(drop=["studio_stage_scene", "DropBlockA", "DropBlockB", "ObstaclePedestal", "SilkDrape", "physics_simulate_cloth", "physics_simulate_rigid_bodies",
                 "CobaltCeramic", "AmberGloss", "ChromeSphere", "EmeraldSilk"])
    materials(s)
    silk(s)
    bodies(s)
    desk(s)
    wall(s)
    props(s)
    light(s)
    show_frame(s, FRAME)


def show_frame(s, frame):
    """Take the pictures at a frame of the clip where things move."""
    first = s._render
    def render(*args):
        tool, settings = first(*args)
        return tool, {**settings, "frame": frame}
    s._render = render


def materials(s):
    s.material("CobaltCeramic", (.015, .075, .38), .13, .05, clearcoat=1.0, clearcoatRoughness=.05)
    s.material("AmberGloss", (.72, .20, .012), .15, .05, clearcoat=1.0, clearcoatRoughness=.05)
    s.material("ChromeSphere", (.86, .87, .9), .05, 1.0)
    s.material("EmeraldSilk", (.012, .20, .12), .34, .15, doubleSided=True)
    s.material("Ivory", (.78, .73, .62), .22, clearcoat=.7, clearcoatRoughness=.1)
    s.material("Ebony", (.018, .016, .015), .25, clearcoat=.6)
    s.material("Pip White", (.86, .84, .78), .3)
    s.material("Brass", (.78, .52, .22), .25, 1.0)
    s.material("Desk Walnut", (.20, .095, .042), .34, clearcoat=.35, clearcoatRoughness=.25, surfacePattern="woodGrain", patternScale=5)
    s.material("Desk Walnut 2", (.16, .075, .034), .38, clearcoat=.3, clearcoatRoughness=.25, surfacePattern="woodGrain", patternScale=6)
    s.material("Wall Green", (.035, .075, .062), .6)
    s.material("Wall Paper", (.05, .10, .085), .8, surfacePattern="damaskRoyalSilk", patternScale=1.6)
    s.material("Book Red", (.27, .03, .025), .6)
    s.material("Book Blue", (.03, .06, .14), .6)
    s.material("Book Tan", (.36, .20, .08), .55)
    s.material("Paper", (.68, .60, .46), .9)
    s.material("Shade", (.02, .10, .06), .2, clearcoat=.9)
    s.material("Shade Inside", (.75, .70, .58), .5)
    s.material("Bulb", (1, .85, .6), .4, emissive=[2.2, 1.6, .95])


def silk(s):
    """Drape the cloth first. The solver sees an obstacle as a ball of 1.455 times its mesh radius, so it gets a smaller one.
    A slight peak marks the points that stay pinned on top."""
    s.mesh("DrapeCollider", sphere(.496 / 1.455, 32, 16), "Ivory", BALL)
    n, size = 36, 1.04
    cloth = Mesh()
    rows = [[(size * (i / n - .5), size * (j / n - .5)) for i in range(n + 1)] for j in range(n + 1)]
    cloth.grid([[(x, .012 * max(0, 1 - hypot(x - .06, z + .05) / .12), z) for x, z in row] for row in rows], flip=True)
    s.mesh("SilkDrape", cloth, "EmeraldSilk", (BALL[0] - .06, .972, BALL[2] + .05), (0, 28, 0))
    s.tool("physics_simulate_cloth", object="SilkDrape", wind=[0, 0, 0], steps=80, stiffness=1, groundY=.006, pinTopFraction=.008)
    s.modifier("SilkDrape", "smooth", factor=.5, iterations=10)
    s.modifier("SilkDrape", "subdivide", levels=1)
    s.modifier("SilkDrape", "solidify", thickness=.006, solidifyOffset=1)
    s.tool("object_delete", object="DrapeCollider")


def pips(value, size, radius):
    """Places of the dots for 0 to 6 on a square."""
    a = size * .28
    spots = {0: [], 1: [(0, 0)], 2: [(-a, a), (a, -a)], 3: [(-a, a), (0, 0), (a, -a)], 4: [(-a, a), (a, a), (-a, -a), (a, -a)],
             5: [(-a, a), (a, a), (-a, -a), (a, -a), (0, 0)], 6: [(-a, a), (a, a), (-a, -a), (a, -a), (-a, 0), (a, 0)]}
    return spots[value]


def domino(top, low, w=.22, h=.44, d=.07):
    """Slots: 0 ivory, 1 black back and dots, 2 brass pin."""
    m = box(w, h, d * .62, .012, 3)
    m = Mesh().join(m, (0, 0, d * .19)).join(box(w * .985, h * .992, d * .42, .009, 2), (0, h * .004, -d * .27), slot=1)
    face = d * .19 + d * .31
    for value, y in ((top, h * .75), (low, h * .25)):
        for x, v in pips(value, w, .02):
            m.join(lathe([(.021, 0), (.019, .0016), (.012, .0022), (0, .0022)], 20), (x, y + v, face - .0003), (90, 0, 0), slot=1)
    return m.join(box(w * .8, .006, .003), (0, h / 2 - .003, face), slot=1).join(lathe([(.016, 0), (.014, .004), (0, .005)], 24), (0, h / 2, face), (90, 0, 0), slot=2)


def die(size):
    """A die with raised-in enamel dots. Slots: 0 body, 1 dots. Centred on the origin."""
    m = box(size, size, size, size * .13, 6).bend(lambda x, y, z: (x, y - size / 2, z))
    dot = lathe([(size * .083, -.004), (size * .079, .0016), (size * .05, .003), (0, .0034)], 28)
    for value, turn in ((1, (0, 0, 0)), (6, (180, 0, 0)), (2, (90, 0, 0)), (5, (-90, 0, 0)), (3, (0, 0, 90)), (4, (0, 0, -90))):
        for x, z in pips(value, size, 0): m.join(dot, rotate((x, size / 2, z), turn), turn, slot=1)
    return m


def path(count):
    """Places and headings along a sweeping S, one for each domino."""
    line = curve3([(-2.15, 0, -1.0), (-1.9, 0, -.1), (-1.2, 0, .62), (-.3, 0, .72), (.5, 0, .45), (1.3, 0, .28), (1.95, 0, .72), (1.95, 0, 1.45), (1.2, 0, 1.75), (.3, 0, 1.6)], 40)
    marks, total = [0], 0
    line.reverse()
    for a, b in zip(line, line[1:]):
        total += length(sub(b, a))
        marks.append(total)
    out, k = [], 0
    for i in range(count):
        want = total * i / (count - 1)
        while k < len(line) - 2 and marks[k + 1] < want: k += 1
        d = unit(sub(line[k + 1], line[k]))
        out.append((mix(line[k], line[k + 1], (want - marks[k]) / (marks[k + 1] - marks[k])), atan2(-d[0], -d[2]) * 180 / pi))
    return out


def bodies(s):
    s.mesh("ObstaclePedestal", sphere(.48, 96, 48), "ChromeSphere", BALL)
    s.mesh("DropBlockA", die(.5), ["CobaltCeramic", "Pip White"], (-.95, 9.55, -.25), (24, 30, -16))
    s.instance("DropBlockA", "DropBlockB", (1.25, 10.0, -.55), (-18, 40, 24))
    s.tool("material_assign", object="DropBlockB", material="AmberGloss", slot=0)
    faces = ((6, 4), (5, 2), (3, 3), (1, 6), (4, 0), (2, 5))
    names = []
    for i, (at, turn) in enumerate(path(COUNT)):
        name = f"Domino_{i + 1:02}"
        tilt = -27 if i == 0 else 0
        at = add(at, (0, .035 * sin(abs(tilt) * pi / 180) + .0005, 0))
        if i < len(faces): s.mesh(name, domino(*faces[i]), ["Ivory", "Ebony", "Brass"], at, (tilt, turn, 0))
        else: s.instance(names[i % len(faces)], name, at, (0, turn, 0))
        names.append(name)
    s.tool("physics_simulate_rigid_bodies", objects=["DropBlockA", "DropBlockB", *names], staticObjects=["ObstaclePedestal"], groundY=0.0, frameCount=120, fps=24,
           restitution=.3, friction=.45, clipName="RigidDropBake")


def desk(s):
    top = planks(6.4, 4.2, 7, .1, .003, bevel=.004)
    s.mesh("DeskTop", top, ["Desk Walnut", "Desk Walnut 2"], (0, -.001, 0))
    edge = Mesh()
    for z in (-1, 1): edge.join(box(6.56, .13, .1, .03, 4), (0, -.128, z * 2.15))
    for x in (-1, 1): edge.join(box(.1, .13, 4.4, .03, 4), (x * 3.25, -.128, 0))
    s.mesh("DeskEdge", edge, "Desk Walnut 2")


def wall(s):
    m = Mesh()
    m.join(box(16, 6, .1), (0, -2, -3.2), slot=1).join(box(16, 3.1, .12), (0, -2, -3.12), slot=0)
    for i in range(-5, 6):
        for y0, y1 in ((-1.7, .85),):
            x, w, h = i * 1.4, 1.1, y1 - y0
            for px, py, pw, ph in ((0, y0, w, .07), (0, y1 - .07, w, .07), (-w / 2 + .035, y0, .07, h), (w / 2 - .035, y0, .07, h)):
                m.join(box(pw, ph, .06, .018, 3), (x + px, py, -3.05), slot=0)
    m.join(box(16, .09, .16, .03, 3), (0, 1.07, -3.06), slot=0)
    s.mesh("StudyWall", m, ["Wall Green", "Wall Paper"])


def props(s):
    lamp = lathe([(0, 0), (.3, 0), (.31, .012), (.3, .035), (.1, .06), (.05, .1), (.035, .16), (.035, .4), (.055, .43), (.055, .47), (.03, .5), (.026, 1.3), (.04, 1.33), (.04, 1.37), (0, 1.38)], 64)
    lamp.join(tube(curve3([(0, 1.3, 0), (.0, 1.55, 0), (.22, 1.66, 0), (.42, 1.58, 0), (.45, 1.46, 0)], 10), .018, 14))
    shade = lathe([(.36, 1.10), (.365, 1.105), (.35, 1.17), (.27, 1.31), (.14, 1.39), (.06, 1.42), (.05, 1.47), (0, 1.47)], 72)
    inside = lathe([(0, 1.375), (.13, 1.37), (.26, 1.295), (.34, 1.165), (.36, 1.10)][::-1], 72)
    lamp.join(shade, (.45, 0, 0), slot=1).join(inside, (.45, 0, 0), slot=2).join(sphere(.075, 28, 16), (.45, 1.21, 0), slot=3)
    s.mesh("DeskLamp", lamp, ["Brass", "Shade", "Shade Inside", "Bulb"], (-2.55, 0, -1.45), (0, -14, 0))
    def tome(w, h, t, bands=4):
        m = book(w, h, t)
        for k in range(bands):  # a half ring around the round spine
            half = [(-w / 2 - (t / 2 + .001) * cos(pi * i / 14 - pi / 2), t / 2 + (t / 2 + .001) * sin(pi * i / 14 - pi / 2), h * ((k + .5) / bands - .5)) for i in range(15)]
            m.join(tube(half, .005, 8), slot=2)
        return m
    y = 0
    for i, (w, h, t, cover, turn) in enumerate(((.72, 1.0, .16, "Book Blue", 8), (.66, .95, .13, "Book Red", -5), (.6, .86, .17, "Book Tan", 14), (.5, .72, .1, "Book Blue", -12)), 1):
        s.mesh(f"DeskBook_{i}", tome(w, h, t), [cover, "Paper", "Brass"], (2.05, y, -1.35), (0, turn + 90, 0))
        y += t + .001
    s.instance("Domino_03", "SpareDomino_1", (2.0, y + .035, -1.3), (-90, 0, 35))
    s.instance("Domino_05", "SpareDomino_2", (-2.55, .035, .75), (-90, 0, 62))
    s.instance("Domino_02", "SpareDomino_3", (-2.3, .035, 1.25), (-90, 0, 15))
    s.instance("Domino_04", "SpareDomino_4", (2.75, .035, -.25), (-90, 0, -40))


def light(s):
    s.tool("environment_set", preset="keyFillRim", ambientIntensity=.12, exposureStops=0, hdriVisibleInBackground=False, backgroundColor=[.01, .012, .014])
    softbox(s, "StudioStage_KeySoftbox", (3.6, 4.6, 3.4), (0, .3, 0), (2.0, 1.6), 24, (1, .90, .78))
    softbox(s, "StudioStage_FillSoftbox", (-4.6, 3.0, 3.2), (0, .3, 0), (2.6, 2.2), 6, (.60, .76, 1))
    softbox(s, "StudioStage_RimSoftbox", (-1.6, 4.2, -2.7), (0, .4, .3), (3.0, 1.0), 13, (.9, .95, 1))
    s.tool("object_add_light", name="LampGlow", kind="point", position=[-2.11, 1.12, -1.34], color=[1, .72, .40], intensity=3.2, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", bloomIntensity=.12, vignetteIntensity=.2)
    camera(s, "StudioStage_HeroCamera", (1.1, 2.15, 5.3), (0, .52, -.05), 38, 0, None)
