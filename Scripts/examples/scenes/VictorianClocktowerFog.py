"""A foggy London evening: a gothic clock tower, a lit tram on wet setts, gas lamps and the river wall."""
from scenes.parts_landmark import *

NUMERALS = ("I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII")


def lancet(m, x, y, z, width, height, pointed=.5, frame_slot=0, pane=None, sides=5, deep=.09, bar_w=.05):
    """A pointed frame, with a pane when a slot is given."""
    m.join(arch(width, height, bar_w, deep, sides, pointed), (x, y, z), slot=frame_slot)
    if pane is not None:
        rise = width / 2 * (1 + pointed)
        w, h = width / 2, height - rise
        quad(m, [(x - w, y, z - deep * .3), (x + w, y, z - deep * .3), (x + w, y + h, z - deep * .3), (x - w, y + h, z - deep * .3)], pane)
        quad(m, [(x - w, y + h, z - deep * .3), (x + w, y + h, z - deep * .3), (x + w * .5, y + h + rise * .8, z - deep * .3), (x, y + height, z - deep * .3), (x - w * .5, y + h + rise * .8, z - deep * .3)], pane)


def tower_face():
    """One face of the clock tower, looking along +Z, 30 m high. Four make the tower.
    Slots: 0 pale stone, 1 dark stone, 2 window light, 3 gilt, 4 iron roof, 5 opal dial, 6 black iron."""
    m = Mesh()
    def wall(half, y0, y1, slot=1, half1=None):
        a, b = half, half if half1 is None else half1
        quad(m, [(-a, y0, a), (a, y0, a), (b, y1, b), (-b, y1, b)], slot)
    def course(half, y, h, out, slot=0):
        e = half + out
        rows = [[(-half, y, half), (half, y, half)], [(-e, y + h * .3, e), (e, y + h * .3, e)], [(-e, y + h * .75, e), (e, y + h * .75, e)], [(-half, y + h, half), (half, y + h, half)]]
        m.grid(rows, slot=slot, smooth=False)
    h = 1.8
    wall(h + .16, 0, 1.5, 0); wall(h + .16, 1.5, 1.8, 0, h - .1)
    course(h + .16, .1, .3, .1); course(h + .14, 1.36, .22, .08)
    lancet(m, 0, 0, h + .2, .8, 1.35, .5, 1, 6, 6, .14, .1)
    wall(h - .1, 1.8, 15.0)
    for x in (-1.2, -.6, 0, .6, 1.2):
        wide = .2 if abs(x) == .6 else .13
        m.join(box(wide, 13.2, .2), (x, 1.8, h - .06))
    m.join(lathe([(.3, 1.6), (.3, 15.1)], 8, smooth=False), (-h + .04, 0, h - .04), (0, 22.5, 0))
    for k in range(6):
        y = 1.8 + 2.2 * k
        course(h, y + 2.02, .18, .07)
        for x in (-1.5, -.9, -.3, .3, .9, 1.5):
            lit = k % 2 == 1 and abs(x) == .3 and k != 1
            lancet(m, x, y + .12, h - .055, .27 if abs(x) < 1.4 else .2, 1.72, .5, 0, 2 if lit else 6 if abs(x) < 1 else None, 4, .1, .045)
            if abs(x) < 1: m.join(box(.27, .05, .07), (x, y + 1.0, h - .06))
    # The clock stage.
    c = 2.06
    wall(h, 15.0, 15.5, 0, c)
    for k in range(9): lancet(m, -1.6 + .4 * k, 15.0, h + .18, .26, .42, .5, 0, None, 3, .3, .06)
    course(c, 15.45, .22, .08); course(c, 15.7, .08, .04, 3)
    wall(c, 15.6, 19.3, 1)
    for x in (-1.86, 1.86):
        m.join(box(.3, 3.3, .16, .03, 1), (x, 15.75, c))
        for k in range(5): m.join(sphere(.065, 8, 5), (x, 16.05 + .66 * k, c + .1), slot=3)
    y = 17.42
    for size, w, d, slot in ((1.62, .07, .14, 3), (1.52, .06, .2, 0)):
        for a in range(4):
            p, q = (rotate((sx * size, size, 0), (0, 0, 90 * a)) for sx in (-1, 1))
            strut(m, add(p, (0, y, c + d / 2)), add(q, (0, y, c + d / 2)), w, slot, d)
    m.join(cylinder(1.45, .06, 64), (0, y, c + .02), (90, 0, 0), slot=5)
    for r, w, slot in ((1.47, .06, 3), (1.36, .016, 6), (1.05, .018, 6), (.52, .014, 6), (1.2, .008, 3)): m.join(torus(r, w, 64, 6), (0, y, c + .085), (90, 0, 0), slot=slot)
    for k in range(60):
        a = tau * k / 60
        bar(m, (1.38 * sin(a), y + 1.38 * cos(a), c + .08), (1.44 * sin(a), y + 1.44 * cos(a), c + .08), .035 if k % 5 == 0 else .014, .02, 6)
    for k in range(12):
        a = tau * (k + .5) / 12
        bar(m, (.53 * sin(a), y + .53 * cos(a), c + .08), (1.05 * sin(a), y + 1.05 * cos(a), c + .08), .012, .014, 6)
        a = tau * k / 12
        bar(m, (.1 * sin(a), y + .1 * cos(a), c + .08), (.52 * sin(a), y + .52 * cos(a), c + .08), .01, .014, 6)
    dial = Mesh()
    ring_text(dial, NUMERALS, 1.205, .25, .025, 0, 6, .17)
    m.join(dial, (0, y, c + .085))
    for angle, reach, w in ((305, .82, .11), (60, 1.3, .085)):
        a = angle * pi / 180
        d = (sin(a), cos(a), 0)
        o = (0, y, c + .13)
        bar(m, sub(o, mul(d, .28)), add(o, mul(d, reach * .74)), w, .03, 6, .7)
        bar(m, add(o, mul(d, reach * .7)), add(o, mul(d, reach)), w * 1.35, .03, 6, .1)
    m.join(sphere(.085, 16, 10), (0, y, c + .15), slot=3)
    for x in (-1, 1):
        for v in (-1, 1):
            m.join(torus(.13, .028, 16, 5), (x * 1.24, y + v * 1.24, c + .07), (90, 0, 0), slot=3)
            m.join(sphere(.06, 8, 5), (x * 1.24, y + v * 1.24, c + .07), slot=3)
    course(c, 19.15, .3, .16); course(c, 19.42, .08, .1, 3)
    # Belfry.
    b = 1.92
    wall(b - .3, 19.4, 21.2, 6)
    for k in range(7):
        lancet(m, -1.56 + .52 * k, 19.5, b - .02, .36, 1.4, .5, 0, None, 5, .22, .085)
        for v in range(4): m.join(box(.38, .03, .16), (-1.56 + .52 * k, 19.72 + .24 * v, b - .22), (28, 0, 0), slot=2 if v == 0 else 1)
    course(b, 20.95, .32, .2)
    for k in range(12): m.join(box(.17, .2, .1), (-1.87 + .34 * k, 21.24, b + .12))
    # Two roofs with a lantern between them.
    def roof(y0, y1, a, z, rows, sag):
        grid = []
        for i in range(rows + 1):
            t = i / rows
            half = lerp(a, z, t) - sag * sin(pi * t)
            for lift in (0, .035): grid.append([(-half - lift, lerp(y0, y1, t), half + lift), (half + lift, lerp(y0, y1, t), half + lift)])
        m.grid(grid[1:-1], slot=4, smooth=False)
        return lambda t: (lerp(a, z, t) - sag * sin(pi * t), lerp(y0, y1, t))
    low = roof(21.25, 24.4, 1.92, .98, 14, .1)
    for t, count in ((.14, 4), (.42, 3), (.68, 2)):
        half, yy = low(t)
        for k in range(count):
            x = (k - (count - 1) / 2) * .8
            m.join(prism([(-.15, 0), (.15, 0), (.15, .28), (0, .52), (-.15, .28)], .42), (x, yy, half - .1), slot=3)
            quad(m, [(x - .09, yy + .04, half + .115), (x + .09, yy + .04, half + .115), (x + .09, yy + .26, half + .115), (x - .09, yy + .26, half + .115)], 2)
    e = .98
    course(e, 24.35, .2, .12, 3)
    wall(e - .22, 24.5, 25.7, 2)
    for k in range(5): lancet(m, -.76 + .38 * k, 24.52, e - .04, .25, 1.05, .5, 3, None, 4, .12, .065)
    course(e, 25.6, .2, .12, 3)
    high = roof(25.8, 29.3, .98, .1, 12, .12)
    m.join(prism([(-.24, 0), (.24, 0), (0, .8)], .3), (0, 25.85, .82), slot=3)
    for f in (low, high):
        for k in range(1, 13):
            half, yy = f(k / 13)
            m.join(box(.07, .12, .07), (-half - .03, yy, half + .03), slot=3)
    return m


def pinnacle(height=2.6, radius=.24):
    """Slots: 0 stone, 1 gilt."""
    m, h, r = Mesh(), height, radius
    m.join(lathe([(0, 0), (r * 1.2, 0), (r * 1.2, .1), (r, .16), (r, h * .42), (r * 1.3, h * .46), (r * 1.3, h * .5), (r * .85, h * .52), (.02, h * .95), (0, h * .95)], 8, smooth=False), rot=(0, 22.5, 0))
    for (x, _, z), turn in around(4, r * .93):
        m.join(prism([(-r * .55, 0), (r * .55, 0), (0, r * 1.3)], .06), (x, h * .5, z), (0, turn, 0))
        for k in range(4): m.join(box(.05, .06, .05), (x * (.72 - .16 * k), h * (.6 + .085 * k), z * (.72 - .16 * k)))
    m.join(lathe([(0, h * .93), (.05, h * .95), (.02, h * .97), (.06, h * .99), (0, h * 1.03)], 10, 1))
    return m


def wing():
    """Four metres of gothic river front, 8 high, facing +Z. Slots: 0 pale stone, 1 dark stone, 2 lit glass, 3 dark glass, 4 slate."""
    m = Mesh()
    quad(m, [(-2, 0, 0), (2, 0, 0), (2, 7.2, 0), (-2, 7.2, 0)], 1)
    for y, d in ((.0, .3), (.55, .16), (3.35, .14), (3.75, .14), (6.75, .24)): m.join(box(4, .16, d, .03, 1), (0, y, .04))
    for k in range(2):
        x = -1 + 2 * k
        for y, tall, lit in ((.8, 2.4, k == 0), (4.05, 2.45, k == 1)):
            lancet(m, x, y, .07, 1.05, tall, .45, 0, 2 if lit else 3, 7, .2, .1)
            for sx in (-.175, .175): m.join(box(.055, tall * .82, .07), (x + sx, y, .05))
            for v in (.4, .72): m.join(box(1.05, .05, .07), (x, y + tall * v, .05))
            for sx in (-.35, 0, .35): lancet(m, x + sx, y + tall * .44, .06, .2, tall * .27, .5, 0, None, 3, .05, .03)
        for q in range(4): lancet(m, x - .42 + .28 * q, 3.42, .05, .18, .3, .5, 0, None, 3, .06, .03)
        m.join(box(.34, 6.9, .42, .03, 1), (x - 1, 0, .16))
        m.join(box(.5, 1.2, .6, .04, 1), (x - 1, 0, .2))
        m.join(pinnacle(2.2, .2), (x - 1, 6.7, .2), slot=0)
    for k in range(10): m.join(box(.22, .3, .12), (-1.8 + .4 * k, 6.9, .1))
    quad(m, [(-2, 7.0, -.1), (2, 7.0, -.1), (2, 9.4, -1.9), (-2, 9.4, -1.9)], 4)
    for k in range(9): m.join(box(4, .03, .05), (0, 7.05 + .26 * k, -.1 - .195 * k), slot=4)
    return m


def tram_half():
    """Half of a double-ended tram, front toward +Z, rails at Y = 0. The other half is the same, turned round.
    Slots: 0 crimson, 1 cream, 2 teak, 3 brass, 4 warm bulb, 5 iron, 6 grey roof."""
    m, w, z0, nose = Mesh(), 1.08, 2.55, 1.12
    path = [(w, z0 * k / 6) for k in range(6)] + [(w * cos(pi * k / 26), z0 + nose * sin(pi * k / 26)) for k in range(27)] + [(-w, z0 * k / 6) for k in range(5, -1, -1)]
    def ring(y, out=0.0, pts=path):
        row = []
        for i, (x, z) in enumerate(pts):
            n = unit((x, 0, max(0, z - z0) * (w / nose) ** 2)) if z > z0 else (1 if x > 0 else -1, 0, 0)
            row.append((x + n[0] * out, y, z + n[2] * out))
        return row
    def band(rows, slot, smooth=True, inside=False): m.grid([ring(y, out) for y, out in rows], slot=slot, smooth=smooth, flip=not inside)
    band(((.52, -.03), (.52, .0), (.76, .0), (.78, .03), (.82, .03)), 1, False)
    band([(.82, .015 - .0 * k) if k == 0 else (lerp(.82, 1.5, k / 6), .015 + .045 * sin(pi * k / 6)) for k in range(7)], 0)
    band(((1.5, .015), (1.5, .05), (1.57, .05), (1.6, .02), (1.6, -.05)), 2, False)
    band(((2.5, -.05), (2.5, .02), (2.78, .03)), 1, False)
    band(((.75, -.045), (1.6, -.05)), 2, True, True)
    band(((2.5, -.05), (2.8, -.05)), 1, True, True)
    band(((2.78, .03), (2.78, .10), (2.83, .11), (2.86, .06)), 3, False)
    def shrink(s, y): return [(x * s, y, z if z <= z0 * .9 else z0 * .9 + (z - z0 * .9) * (1 - (1 - s) * .5)) for x, _, z in ring(0, .07)]
    m.grid([shrink(1, 2.86), shrink(.93, 2.95), shrink(.78, 3.03), shrink(.56, 3.08)], slot=6, flip=True)
    m.grid([shrink(.56, 3.08), shrink(.56, 3.12)], slot=1, smooth=False, flip=True)
    m.grid([shrink(.55, 3.12), shrink(.55, 3.3)], slot=4, smooth=False, flip=True)
    m.grid([shrink(.55, 3.3), shrink(.62, 3.3), shrink(.62, 3.34), shrink(.5, 3.41), shrink(.25, 3.45), shrink(.0, 3.46)], slot=6, flip=True)
    for k in range(4):
        for x in (-1, 1): strut(m, (x * .61, 3.1, .02 + .62 * k), (x * .61, 3.32, .02 + .62 * k), .05, 2)
    ceiling = [(x, 2.74, z) for x, _, z in ring(0, -.05)]
    for a, b in zip(ceiling, ceiling[1:]): quad(m, [(0, 2.74, b[2]), b, a, (0, 2.74, a[2])][::-1], 1)
    for a, b in zip(path, path[1:]): quad(m, [(0, .75, a[1]), (a[0], .75, a[1]), (b[0], .75, b[1]), (0, .75, b[1])][::-1], 2)
    # Pillars, window rails and gold lines.
    posts = [(sx * w, z) for z in (0, .85, 1.7, 2.55) for sx in (-1, 1)] + [(w * cos(a), z0 + nose * sin(a)) for a in (pi * .2, pi * .37, pi * .63, pi * .8)]
    for x, z in posts:
        if (x < 0 and z == 0): continue
        strut(m, (x * .985, 1.58, z), (x * .985, 2.52, z), .075, 2)
    for y, slot, t in ((2.2, 2, .022), (1.63, 3, .012), (2.47, 3, .010)): m.join(tube(ring(y, -.005), t, 5, slot))
    for y in (.9, 1.42): m.join(tube(ring(y, .047 if y > 1 else .042), .007, 4, 3))
    for sx in (-1, 1):
        for z in (.05, .8, .9, 1.65, 1.75, 2.5): m.join(tube([(sx * (w + .021 + .045 * sin(pi * (y - .82) / .68)), y, z) for y in (.9, .99, 1.08, 1.16, 1.25, 1.33, 1.42)], .007, 5, 3))
        for z in (2.62, 3.12):
            x = w if z < 2.6 else w * sqrt(1 - ((z - z0) / nose) ** 2)
            m.join(tube([(sx * (x + .03), 1.0, z), (sx * (x + .09), 1.05, z), (sx * (x + .09), 2.35, z), (sx * (x + .03), 2.4, z)], .016, 7, 3))
        m.join(box(.32, .05, .62, .015, 1), (sx * (w + .1), .36, 2.88), slot=2)
        for z in (2.62, 3.14): strut(m, (sx * (w + .1), .38, z), (sx * (w - .08), .62, z), .035, 5)
        for z in (.42, 1.27, 2.1):
            m.join(box(.5, .06, .42, .015, 1), (sx * .66, 1.12, z), slot=2)
            m.join(box(.5, .5, .05, .015, 1), (sx * .66, 1.2, z - .2), (-8, 0, 0), slot=2)
            strut(m, (sx * .5, .75, z), (sx * .5, 1.12, z), .04, 5)
        for z in (.42, 1.27, 2.1): m.join(tube([(sx * .42, 2.73, z), (sx * .42, 1.6, z)], .01, 5, 3))
    for x in (-.62, .62): m.join(box(.86, 1.95, .05), (x, .78, z0 - .06), slot=2)
    for z in (.5, 1.5, 2.95):
        m.join(lathe([(0, -.12), (.055, -.09), (.06, -.04), (.03, 0), (.0, .0)], 12, 4), (0, 2.68, z))
        m.join(cylinder(.05, .06, 12), (0, 2.68, z), slot=3)
    # Controls, lamp, bell and bumper.
    m.join(cylinder(.13, .62, 16, bevel=.02), (-.35, .75, 3.3), slot=5)
    m.join(tube([(-.35, 1.4, 3.3), (-.35, 1.45, 3.3), (-.2, 1.47, 3.38)], .02, 6, 3))
    z = z0 + nose
    m.join(lathe([(0, 0), (.15, 0), (.17, .05), (.2, .12), (.2, .15), (.165, .15), (0, .15)], 32, 3), (0, 1.14, z + .02), (90, 0, 0))
    m.join(lathe([(0, 0), (.165, 0), (.12, .035), (0, .055)], 32, 4), (0, 1.14, z + .165), (90, 0, 0))
    m.join(tube([(x * 1.0, .56, zz + .03) for x, _, zz in ring(0, .05)][6:-6], .045, 8, 5))
    for k in range(7): m.join(box(.05, .03, .75), (-.72 + .24 * k, .14, z - .42), (6, 0, 0), slot=5)
    m.join(box(1.7, .08, .06, .01, 1), (0, .1, z - .04), slot=5)
    for x in (-.6, .6): strut(m, (x, .14, z - .3), (x, .56, z - .45), .04, 5)
    m.join(box(1.0, .27, .16, .03, 1), (0, 2.98, z - .16), slot=2)
    for x in (-.38, .38): strut(m, (x, 2.86, z - .16), (x, 3.0, z - .16), .04, 5)
    m.join(box(.9, .19, .02), (0, 3.02, z - .075), slot=1)
    return m


def tram_truck():
    """One axle with its wheels, springs and side frames. Slots: 0 iron, 1 steel."""
    m = Mesh()
    for sx in (-1, 1):
        m.join(lathe([(.09, -.05), (.27, -.04), (.31, -.06), (.39, -.06), (.39, -.035), (.355, -.03), (.35, .05), (.31, .055), (.27, .04), (.09, .06), (0, .06)], 40, 1, crease=25), (sx * .8, .352, 0), (0, 0, -90 * sx))
        for k in range(6): m.join(box(.05, .27, .05), add((sx * .84, .352, 0), rotate((0, .05, 0), (60 * k, 0, 0))), (60 * k, 0, 0))
        m.join(box(.12, .24, .24, .03, 1), (sx * .95, .23, 0))
        m.join(cylinder(.07, .05, 14, bevel=.01), (sx * 1.0, .35, 0), (0, 0, -90 * sx))
        m.join(box(.05, .12, 1.7, .01, 1), (sx * .95, .5, 0))
        for k in range(4): m.join(box(.07, .022, .9 - .18 * k), (sx * .95, .475 - .024 * k, 0))
        for z in (-.62, .62): m.join(lathe([(.05 if i % 2 else .065, .3 + .02 * i) for i in range(10)], 12), (sx * .95, 0, z))
        m.join(box(.05, .03, 1.7), (sx * .95, .28, 0))
    m.join(tube([(-.8, .352, 0), (.8, .352, 0)], .05, 10, 1))
    m.join(box(1.1, .34, .5, .06, 1), (0, .3, -.35))
    return m


def river_wall():
    """Three metres of parapet with a pier, along Z. Slots: 0 pale stone, 1 dark stone."""
    m = Mesh()
    for k in range(3): m.join(box(.42, .6, .985, .025, 1), (0, .12, -1 + k), slot=k % 2)
    m.join(box(.5, .14, 3, .02, 1), (0, 0, 0))
    m.join(box(.58, .15, 2.99, .05, 2), (0, .72, 0))
    m.join(box(.7, 1.05, .7, .03, 1), (0, 0, 1.5))
    m.join(box(.84, .13, .84, .04, 2), (0, 1.05, 1.5))
    m.join(box(.05, .5, .42, .015, 1), (-.36, .28, 1.5), slot=1)
    return m


def build(s):
    s.tool("scene_new", template="empty", name="VictorianClocktowerFog")
    for i, (c, r) in enumerate((((.085, .08, .08), .18), ((.12, .108, .1), .26), ((.06, .06, .066), .14))): s.material(f"WetSett{i}", c, r, clearcoat=.8, clearcoatRoughness=.07)
    for i, c in enumerate(((.17, .16, .15), (.13, .125, .12), (.21, .195, .175))): s.material(f"Flagstone{i}", c, .3, clearcoat=.5, clearcoatRoughness=.12)
    s.material("ThamesTwilightWater", (.012, .025, .04), .04, clearcoat=1.0, surfacePattern="waterRipples", patternScale=1.1)
    s.material("WestminsterLimestone", (.46, .37, .26), .75, surfacePattern="venetianPlaster", patternScale=1.8)
    s.material("SootyLimestone", (.24, .19, .14), .82, surfacePattern="brick", patternScale=1.5)
    s.material("ScaledSlateTurret", (.075, .095, .12), .42, .2)
    s.material("VictorianGilt", (.85, .58, .2), .3, 1.0)
    s.material("IlluminatedClockDial", (1, .93, .76), .4, emissive=[1.15, .86, .47])
    s.material("LitWindow", (1, .72, .4), .5, emissive=[1.25, .68, .24])
    s.material("DimWindow", (.05, .055, .07), .12, clearcoat=.8)
    s.material("BlackIron", (.02, .022, .026), .45, .5)
    s.material("TramCrimsonEnamel", (.40, .018, .025), .16, clearcoat=1.0, clearcoatRoughness=.03)
    s.material("TramCream", (.72, .62, .42), .3, clearcoat=.7)
    s.material("TramPolishedTeak", (.26, .115, .04), .3, clearcoat=.6, surfacePattern="woodGrain", patternScale=14.0)
    s.material("TramBrass", (.9, .66, .27), .22, 1.0)
    s.material("TramEdisonGlow", (1, .85, .55), .3, emissive=[3.0, 1.9, .8])
    s.material("TramRoofGrey", (.2, .2, .2), .55)
    s.material("SteelTramRail", (.55, .57, .6), .22, 1.0)
    s.material("GasLampFlameGlow", (1, .86, .58), .4, emissive=[3.0, 1.8, .72])
    s.material("AutumnLeaf", (.32, .14, .03), .6, doubleSided=True)

    s.tool("object_add_primitive", kind="plane", name="ThamesRiver", size=220.0, translation=[0, -1.6, -60], material="ThamesTwilightWater")
    s.tool("object_add_primitive", kind="cube", name="EmbankmentBase", size=1.0, translation=[-9.0, -1.06, -14], scale=[30, 2.0, 60], material="SootyLimestone")
    s.mesh("WetVictorianCobbles", setts(3.0, 3.0, .25, .15, .016, 2), [f"WetSett{i}" for i in range(3)], (-6.4, -.012, 9))
    for x in range(4):
        for z in range(14):
            if x or z: s.instance("WetVictorianCobbles", f"Cobbles_{x}_{z}", (-6.4 + 3 * x, -.012, 9 - 3 * z), (0, 180 * ((x + z) % 2), 0))
    s.mesh("Flagstones", paving(1.9, 3, .62, .014, .12, 4, .01), [f"Flagstone{i}" for i in range(3)], (5.25, .13, 9))
    s.mesh("Kerb", box(.3, .3, 1.49, .035, 2), "Flagstone2", (4.2, -.16, 9.75))
    for z in range(14):
        if z: s.instance("Flagstones", f"Flagstones_R{z}", (5.25, .13, 9 - 3 * z), (0, 180 * (z % 2), 0))
        s.instance("Flagstones", f"Flagstones_L{z}", (-9.2, .13, 9 - 3 * z), (0, 180 * (z % 2), 0))
    for k in range(28):
        if k: s.instance("Kerb", f"Kerb_R{k}", (4.2, -.16, 9.75 - 1.5 * k))
        s.instance("Kerb", f"Kerb_L{k}", (-8.1, -.16, 9.75 - 1.5 * k))
    rail = Mesh()
    rail.join(box(.075, .04, 48, .012, 1)).join(box(.03, .03, 48), (.07, 0, 0))
    s.mesh("TramRail_L", rail, "SteelTramRail", (-2.70, -.012, -11), (0, 0, 0), (-1, 1, 1))
    s.instance("TramRail_L", "TramRail_R", (-1.10, -.012, -11))
    s.mesh("EmbankmentParapet", river_wall(), ["WestminsterLimestone", "SootyLimestone"], (6.45, .1, 8))
    for k in range(1, 14): s.instance("EmbankmentParapet", f"EmbankmentParapet{k + 1}", (6.45, .1, 8 - 3 * k))

    tower, turn, size = (4.0, 0, -27), -24, .9
    names = ["WestminsterLimestone", "SootyLimestone", "LitWindow", "VictorianGilt", "ScaledSlateTurret", "IlluminatedClockDial", "BlackIron"]
    s.mesh("WestminsterClockTower", tower_face(), names, tower, (0, turn, 0), size)
    for k in range(1, 4): s.instance("WestminsterClockTower", f"WestminsterClockTower_Side{k + 1}", tower, (0, turn + 90 * k, 0), size)
    finial = lathe([(0, 29.2), (.16, 29.25), (.1, 29.5), (.2, 29.7), (.22, 29.85), (.08, 30.05), (.05, 30.7), (.1, 30.78), (.03, 30.9), (.02, 31.6), (0, 31.65)], 16)
    finial.join(box(.5, .05, .05), (0, 31.2, 0))
    s.mesh("ClockTowerFinial", finial, "VictorianGilt", tower, (0, turn, 0), size)
    s.mesh("ClockTowerPinnacle", pinnacle(), ["WestminsterLimestone", "VictorianGilt"])
    for k in range(4):
        spot = add(tower, mul(rotate((2.05, 21.1, 2.05), (0, turn + 90 * k, 0)), size))
        if k: s.instance("ClockTowerPinnacle", f"ClockTowerPinnacle{k + 1}", spot, (0, turn, 0), size)
        else: s.place("ClockTowerPinnacle", spot, (0, turn, 0), size)
    s.mesh("ParliamentWing", wing(), ["WestminsterLimestone", "SootyLimestone", "LitWindow", "DimWindow", "ScaledSlateTurret"], (-10.4, .1, 6), (0, 90, 0))
    spots = [(-10.4, 6 - 4 * k, 90, 1) for k in range(1, 9)] + [(-8.6 + 4 * k, -28.5, 0, 1) for k in range(3)] + [(12 + 4.6 * k, -62, 0, 1.152) for k in range(9)]
    for k, (x, z, t, size2) in enumerate(spots, 2): s.instance("ParliamentWing", f"ParliamentWing{k}", (x, .1 if z > -40 else -1.6, z), (0, t, 0), size2)
    for name, (x, z, size2) in {"ParliamentTurret_L": (-10.3, -28.4, 4.6), "ParliamentTurret_R": (24, -63, 5.2), "ParliamentTurret_M": (-1.0, -29.6, 4.2)}.items():
        s.instance("ClockTowerPinnacle", name, (x, 0, z), (0, 0, 0), (size2, size2 * 1.05, size2))

    tram, body = (-1.90, .03, 2.0), ["TramCrimsonEnamel", "TramCream", "TramPolishedTeak", "TramBrass", "TramEdisonGlow", "BlackIron", "TramRoofGrey"]
    s.mesh("WestminsterTram28", tram_half(), body, tram)
    s.instance("WestminsterTram28", "WestminsterTram28_Rear", tram, (0, 180, 0))
    s.mesh("TramTruck", tram_truck(), ["BlackIron", "SteelTramRail"], add(tram, (0, 0, 1.0)))
    s.instance("TramTruck", "TramTruck2", add(tram, (0, 0, -1.0)), (0, 180, 0))
    s.tool("object_add_3d_text", name="TramNumber", text="28", heightMeters=.27, depth=.02, bevelSize=.003, material="TramBrass", translation=[-1.34, 1.06, 5.61], rotationDegrees=[0, 28, 0], editable=False)
    s.tool("object_add_3d_text", name="TramDestination", text="WESTMINSTER", heightMeters=.084, depth=.012, bevelSize=.001, material="BlackIron", translation=[-1.9, 3.1, 5.612], editable=False)
    pole = Mesh()
    pole.join(cylinder(.2, .08, 20, bevel=.02)).join(cylinder(.07, .3, 12), (0, .05, 0))
    pole.join(tube([(0, .3, 0), (0, 2.02, -3.4)], [.035, .02], 8)).join(tube([(0, .3, 0), (0, .16, .5)], .03, 8))
    pole.join(torus(.05, .02, 16, 6), (0, 2.05, -3.45), (0, 0, 90))
    s.mesh("TrolleyPole", pole, "BlackIron", add(tram, (0, 3.45, -.3)))
    wire = Mesh()
    wire.join(tube([(0, 5.6, 12), (0, 5.58, -30)], .012, 5))
    for z in (-3.0, -13.0, -23.0): wire.join(tube([(-5.7, 5.85, z), (0, 5.66, z), (6.2, 6.0, z)], .008, 4))
    s.mesh("OverheadWire", wire, "BlackIron", (-1.9, 0, 0))
    mast = lathe([(0, 0), (.17, 0), (.17, .5), (.12, .56), (.11, 1.4), (.13, 1.44), (.085, 1.5), (.065, 6.2), (.1, 6.24), (.03, 6.4), (0, 6.5)], 16)
    s.mesh("WireMast", mast, "BlackIron", (-7.6, .1, -3.0))
    for k, (x, z) in enumerate(((4.5, -3), (-7.6, -13), (4.5, -13), (-7.6, -23), (4.5, -23)), 2): s.instance("WireMast", f"WireMast{k}", (x, .1, z))

    lamps = [("GasLamp_FG_R", 4.75, 3.2), ("GasLamp_Mid_R", 4.75, -4.6), ("GasLamp_FG_L", -8.6, -2.2), ("GasLamp_Far_R", 4.75, -12.4), ("GasLamp_Far_L", -8.6, -11), ("GasLamp_End_R", 4.75, -20.2)]
    for k, (name, x, z) in enumerate(lamps):
        if k: s.instance(lamps[0][0], name, (x, .1, z))
        else: s.mesh(name, street_lamp(3.8), ["BlackIron", "GasLampFlameGlow", "VictorianGilt"], (x, .1, z))
        s.tool("object_add_light", name=name.replace("GasLamp", "GasLampGlow"), kind="point", position=[x, 3.35, z], color=[1, .66, .3], intensity=22.0, range=13.0, castsShadows=False)
    rng, leaves = random.Random(5), Mesh()
    for _ in range(260):
        x, z = rng.choice((rng.uniform(-7.9, -6.6), rng.uniform(2.4, 4.1), rng.uniform(4.4, 6.1))), rng.uniform(-12, 10)
        kit._leaf(leaves, (x, .15 if x > 4.1 else .012, z), (rng.uniform(-1, 1), .1, rng.uniform(-1, 1)), .09, rng, 0, .8)
    s.mesh("FallenLeaves", leaves, "AutumnLeaf")

    s.tool("environment_set", preset="sunset", backgroundColor=[.05, .08, .14], exposureStops=-.25, ambientIntensity=.24, hdriRotationDegrees=215.0, hdriBackgroundBlur=.12, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="LondonDuskKey", kind="directional", position=[14, 15, 10], target=[0, 6, -14], color=[.5, .62, 1], intensity=1.5, castsShadows=True)
    s.tool("object_add_light", name="TramHeadlampSpot", kind="spot", position=[-1.9, 1.2, 5.95], target=[-1.9, 0, 11.5], color=[1, .82, .5], intensity=55.0, range=16.0, innerConeDegrees=14.0, outerConeDegrees=38.0, castsShadows=True)
    for k, z in enumerate((.5, 2.0, 3.5, 5.0)): s.tool("object_add_light", name=f"TramSaloonLight{k + 1}", kind="point", position=[-1.9, 2.42, z], color=[1, .72, .38], intensity=5.0, range=6.0, castsShadows=True)
    s.tool("object_add_light", name="ClockDialGlow", kind="point", position=[2.6, 15.7, -23.6], color=[1, .8, .45], intensity=16.0, range=9.0, castsShadows=False)
    s.tool("object_add_light", name="TowerUplight", kind="spot", position=[-.5, 1.0, -17.5], target=[3.4, 13, -26], color=[1, .66, .34], intensity=560.0, range=40.0, innerConeDegrees=18.0, outerConeDegrees=42.0, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="kodak2383", filmGrain=.04, anamorphicGlare=.08, chromaticAberration=.03, vignetteIntensity=.24, bloomIntensity=.4)
    s.tool("configure_atmosphere", fogDensity=.016, fogColor=[.17, .17, .235], fogHeightFalloff=.1, fogBaseHeight=1.5, fogStartDistance=9.0, fogMaxOpacity=.62)
    s.tool("object_add_camera", name="LondonHeroCam", position=[1.9, 2.0, 12.4], target=[-.2, 7.4, -13], focalLengthMM=23.0, setActive=True)
    s.camera = "LondonHeroCam"
