"""Neon street parts for the two cyberpunk scenes. Same rules as kit.py."""
from kit import *
from scenes.parts_japan import curve, disc, mirrored, rect, ring, sweep, torii, half

STROKES = {
    "ラ": [[(.2, .88), (.8, .88)], [(.12, .62), (.86, .62), (.76, .3), (.4, .02)]],
    "|": [[(.5, .95), (.5, .05)]],
    "ー": [[(.08, .5), (.92, .5)]],
    "メ": [[(.76, .95), (.55, .5), (.14, .06)], [(.25, .66), (.82, .2)]],
    "ン": [[(.14, .84), (.42, .66)], [(.12, .08), (.52, .2), (.9, .72)]],
    "ネ": [[(.5, 1), (.5, .84)], [(.15, .76), (.8, .76), (.5, .46), (.08, .22)], [(.5, .46), (.5, 0)], [(.6, .42), (.9, .22)]],
    "オ": [[(.08, .7), (.92, .7)], [(.62, .97), (.62, .03), (.46, .1)], [(.6, .68), (.36, .36), (.08, .14)]],
    "ト": [[(.36, .97), (.36, .02)], [(.36, .62), (.82, .4)]],
    "キ": [[(.15, .72), (.85, .8)], [(.08, .42), (.92, .5)], [(.42, .98), (.6, .02)]],
    "ョ": [[(.3, .6), (.78, .6), (.78, .06), (.28, .06)], [(.32, .33), (.78, .33)]],
    "カ": [[(.1, .7), (.86, .7), (.78, .1), (.6, .16)], [(.5, .98), (.42, .5), (.1, .04)]],
    "ケ": [[(.32, .97), (.08, .55)], [(.24, .73), (.94, .73)], [(.64, .73), (.56, .35), (.3, .02)]],
    "ホ": [[(.1, .7), (.9, .7)], [(.5, .98), (.5, .03), (.38, .1)], [(.3, .48), (.1, .14)], [(.7, .48), (.9, .14)]],
    "テ": [[(.24, .9), (.76, .9)], [(.08, .6), (.92, .6)], [(.54, .6), (.46, .25), (.2, .02)]],
    "ル": [[(.3, .86), (.28, .4), (.06, .06)], [(.6, .93), (.6, .08), (.94, .42)]],
    "サ": [[(.05, .66), (.95, .66)], [(.3, .95), (.3, .34)], [(.7, .95), (.68, .4), (.4, .02)]],
    "京": [[(.5, 1), (.5, .86)], [(.08, .84), (.92, .84)], [(.28, .68), (.72, .68), (.72, .44), (.28, .44), (.28, .68)], [(.5, .44), (.5, .02), (.38, .08)], [(.3, .3), (.12, .1)], [(.7, .3), (.88, .1)]],
    "東": [[(.08, .88), (.92, .88)], [(.22, .72), (.78, .72), (.78, .4), (.22, .4), (.22, .72)], [(.22, .56), (.78, .56)], [(.5, 1), (.5, 0)], [(.46, .38), (.08, .06)], [(.54, .38), (.92, .06)]],
    "酒": [[(.08, .9), (.2, .8)], [(.02, .62), (.15, .54)], [(.04, .08), (.2, .36)], [(.3, .92), (.98, .92)], [(.36, .7), (.92, .7), (.92, .04), (.36, .04), (.36, .7)], [(.54, .92), (.54, .42)], [(.74, .92), (.74, .42)], [(.36, .24), (.92, .24)]],
}


def lettering(word, size=0.4, down=True, tube_size=0.032, slot=0, sides=6):
    """Neon characters in the XY plane, centred. `down` writes them from top to bottom."""
    m, n, step = Mesh(), len(word), size * 1.16
    for i, c in enumerate(word):
        if down and c == "ー": c = "|"
        x = -size / 2 if down else (i - n / 2) * step + (step - size) / 2
        y = (n / 2 - i - 1) * step + (step - size) / 2 if down else -size / 2
        for line in STROKES[c]:
            m.join(tube([(x + a * size, y + b * size, 0) for a, b in line], size * tube_size, sides, slot))
    return m


def neon_sign(word, size=0.4, down=True, depth=0.12, both=False):
    """A shop sign, centred, facing +Z. Slots: 0 case, 1 letters, 2 border tube, 3 face."""
    n, step = len(word), size * 1.16
    w, h = (size * 1.45, n * step + size * .3) if down else (n * step + size * .35, size * 1.45)
    m = Mesh().join(box(w, h, depth, .015, 1), (0, -h / 2, 0))
    for side in (1, -1) if both else (1,):
        f = Mesh()
        f.join(box(w - .05, h - .05, .012, slot=3), (0, -h / 2 + .025, depth / 2))
        f.join(lettering(word, size, down, slot=1), (0, 0, depth / 2 + .045))
        a, b, r = w / 2 - .045, h / 2 - .045, .05
        loop = [(sx * (a - r) + r * cos(pi / 2 * (k + i / 3)), sy * (b - r) + r * sin(pi / 2 * (k + i / 3)), depth / 2 + .03)
                for k, (sx, sy) in enumerate(((1, 1), (-1, 1), (-1, -1), (1, -1))) for i in range(4)]
        f.join(tube(loop, .011, 6, 2, closed=True))
        m.join(f, rot=(0, 0 if side > 0 else 180, 0))
    return m


def loft(sections, slot=0, sides=36, power=2.6, caps=True):
    """A smooth body through (x, middle y, half height, half width[, power]) sections, along X."""
    keys = [tuple(k) + ((power,) if len(k) == 4 else ()) for k in sections]
    rows = []
    for x, y, h, w, p in curve(keys, 5):
        h, w = max(h, .002), max(w, .002)
        rows.append([(x, y + h * abs(sin(a)) ** (2 / p) * (1 if sin(a) >= 0 else -1), w * abs(cos(a)) ** (2 / p) * (1 if cos(a) >= 0 else -1)) for a in (tau * i / sides for i in range(sides))])
    m = Mesh()
    ids = m.grid(rows, True, slot, flip=True)
    if caps:
        m.face(ids[0], slot)
        m.face(ids[-1][::-1], slot)
    return m


def hover_bike():
    """A hovering racer along +X, about 2.9 long, with its lift rings near Y = 0.
    Slots: 0 shell, 1 frame, 2 glow, 3 seat, 4 glass, 5 chrome, 6 tail light."""
    m = Mesh()
    # Spine, fairing and tail.
    m.join(loft([(-1.12, .60, .045, .05), (-.95, .60, .10, .11), (-.5, .52, .15, .15), (0, .45, .18, .17), (.45, .50, .17, .15), (.8, .58, .10, .09), (.98, .60, .05, .05)], 1, 24))
    m.join(loft([(.02, .74, .05, .09), (.18, .79, .13, .19), (.45, .80, .19, .235), (.78, .74, .175, .22), (1.12, .62, .125, .165), (1.42, .50, .065, .09), (1.60, .445, .018, .03)], 0, 40, 2.4))
    m.join(loft([(-1.52, .93, .012, .05), (-1.30, .885, .05, .115), (-1.0, .82, .085, .16), (-.68, .75, .085, .165), (-.40, .70, .05, .12)], 0, 32, 2.6))
    m.join(loft([(-1.02, .905, .022, .10), (-.85, .895, .045, .135), (-.55, .80, .055, .145), (-.25, .755, .055, .145), (.02, .80, .06, .12), (.14, .85, .04, .08)], 3, 28, 2.8))
    for i in range(7): m.join(tube([(-.80 + .11 * i, .945 - .02 * i + .004 * (i - 2) ** 2 - .006, z) for z in (-.09, 0, .09)], .006, 6, 1))
    screen = []
    for j in range(7):
        t = j / 6
        screen.append([(.62 - .50 * t + .10 * cos(a), .90 + .24 * t ** .8 - .02 * abs(sin(a)), (.17 - .03 * t) * sin(a)) for a in (lerp(-1.35, 1.35, i / 16) for i in range(17))])
    m.grid(screen, slot=4, flip=True)
    m.join(tube(screen[-1], .006, 6, 1))
    # Lift rings, front and back.
    for x, r, tilt in ((1.05, .40, 8), (-1.02, .42, -6)):
        duct = lathe([(r * .80, -.075), (r * .97, -.095), (r * 1.06, -.04), (r * 1.07, .03), (r * .98, .085), (r * .84, .07), (r * .80, .03), (r * .80, -.075)], 56, 1, crease=70)
        duct.join(torus(r * 1.075, .011, 56, 6, 2), (0, -.008, 0)).join(torus(r * .79, .014, 48, 6, 2), (0, -.055, 0))
        duct.join(lathe([(0, -.05), (.06, -.045), (.085, 0), (.06, .05), (0, .07)], 28, 5))
        for k in range(9):
            a = tau * k / 9
            blade = Mesh()
            blade.grid([[(q, .03 * (1 - 2 * v) * (1 - .4 * q / r), (v - .5) * (.07 + .10 * q)) for v in (0, 1)] for q in (.07, r * .45, r * .79)], slot=5)
            blade.grid([[(q, .03 * (1 - 2 * v) * (1 - .4 * q / r) - .003, (v - .5) * (.07 + .10 * q)) for v in (1, 0)] for q in (.07, r * .45, r * .79)], slot=5)
            duct.join(blade, rot=(0, a * 180 / pi, 0))
        m.join(duct, (x, .20, 0), (0, 0, tilt))
        for z in (-1, 1):
            m.join(tube(curve([(x * .55, .50, z * .12), (x * .72, .44, z * .30), (x * .95, .29, z * r * 1.06)], 5), .032, 12, 5))
            m.join(sphere(.05, 16, 10, 1), (x * .95, .28, z * r * 1.06))
    # Details.
    for z in (-1, 1):
        m.join(tube(curve([(.30, .93, 0), (.27, 1.00, z * .10), (.16, 1.02, z * .26), (.06, 1.00, z * .33)], 4), .016, 10, 5))
        m.join(tube([(.10, 1.01, z * .30), (-.03, .985, z * .37)], .024, 12, 3))
        m.join(tube([(.13, 1.02, z * .28), (.20, .99, z * .38)], .006, 6, 5))
        m.join(tube([(-.18, .37, z * .16), (-.20, .33, z * .32)], .018, 10, 5))
        m.join(tube(curve([(1.40, .53, z * .085), (1.10, .67, z * .166), (.78, .795, z * .222), (.45, .85, z * .232), (.20, .83, z * .17)], 5), .0085, 6, 2))
        m.join(tube(curve([(-.45, .72, z * .135), (-.70, .765, z * .172), (-1.0, .835, z * .165), (-1.32, .89, z * .118)], 4), .0085, 6, 2))
        m.join(loft([(1.16, .645, .014, .02), (1.27, .605, .018, .03), (1.36, .565, .010, .012)], 2, 12), (0, 0, z * .085))
        for i in range(5): m.join(box(.012, .09, .02, .002, 1, 1), (.42 + .05 * i, .70, z * .238), (0, 0, -24))
        m.join(tube([(-.35, .44, z * .15), (-.95, .52, z * .17), (-1.22, .56, z * .17)], [.045, .05, .058], 18, 5)).join(tube([(-1.215, .5595, z * .17), (-1.225, .5605, z * .17)], .046, 18, 2))
        for i in range(4): m.join(tube([(-.30 + .16 * i, .37, z * .165), (-.24 + .16 * i, .56, z * .155)], .012, 8, 5))
        m.join(box(.42, .10, .02, .008, 1, 0), (.10, .52, z * .178), (z * -6, 0, 5))
        m.join(tube([(-.06, .585, z * .19), (.28, .615, z * .19)], .006, 6, 2))
    m.join(box(.03, .022, .17, .008, 1, 6), (-1.50, .915, 0)).join(box(.10, .05, .13, .01, 1, 1), (.33, .955, 0), (0, 0, 30)).join(box(.012, .04, .10, slot=2), (.275, .985, 0), (0, 0, 30))
    return m


def stool(height=0.62):
    """Slots: 0 metal, 1 seat."""
    m = lathe([(0, 0), (.17, 0), (.175, .008), (.165, .02), (.05, .035), (.026, .06), (.024, height - .09), (.05, height - .07), (0, height - .07)], 28, 0, crease=50)
    m.join(torus(.12, .009, 28, 6), (0, .20, 0))
    for k in range(3): m.join(tube([(0, .20, 0), (.12 * cos(tau * k / 3), .20, .12 * sin(tau * k / 3))], .007, 6))
    m.join(lathe([(0, height - .07), (.165, height - .07), (.18, height - .055), (.185, height - .025), (.17, height - .004), (0, height)], 32, 1, crease=70))
    return m.join(lathe([(.181, height - .062), (.189, height - .05), (.181, height - .036)], 32, 0))


def paper_lantern(radius=0.17, height=0.42):
    """A ribbed red lantern, hung from Y = 0. Slots: 0 glowing paper, 1 black rims, 2 writing."""
    n, side = 9, []
    for i in range(n * 2 + 1):
        t = i / (2 * n)
        side.append((radius * (.55 + .45 * sin(pi * t) ** .55) * (1 if i % 2 else .965), -.07 - height * (1 - t)))
    m = lathe(side, 24, 0, crease=180)
    for y in (-.07 - height, -.07): m.join(lathe([(0, 0), (radius * .56, 0), (radius * .58, .01), (radius * .56, .03), (0, .03)], 20, 1), (0, y - .015, 0))
    m.join(tube([(0, -.05, 0), (0, 0, 0)], .005, 6, 1))
    for a in (0, 180):
        mark = Mesh().join(lettering("酒", radius * .95, True, .05, 2, 5))
        mark.bend(lambda x, y, z: (radius * 1.02 * sin(x / radius), y, radius * 1.02 * cos(x / radius) + z * .3))
        m.join(mark, (0, -.07 - height / 2, 0), (0, a, 0))
    return m


def bottle(slot=0, cap=1):
    return lathe([(0, 0), (.034, 0), (.037, .006), (.037, .15), (.030, .185), (.014, .215), (.013, .26)], 9, slot, crease=60).join(cylinder(.0155, .02, 7, slot=cap), (0, .255, 0))


def bowl(radius=0.095, slot=0, food=1):
    r = radius
    m = lathe([(0, 0), (r * .42, 0), (r * .44, r * .12), (r * .75, r * .32), (r * .96, r * .7), (r, r * .85), (r * .95, r * .85), (r * .88, r * .66), (0, r * .64)], 18, slot, crease=60)
    return m.join(cylinder(r * .87, .004, 18, slot=food), (0, r * .66, 0))


def ramen_stall(w=3.5, d=1.7, h=2.55):
    """A street kitchen that faces +Z. Slots: 0 dark steel, 1 chrome, 2 wood, 3 warm light, 4 menu paper, 5 red cloth, 6 white,
    7 glass, 8 neon trim, 9 food."""
    m, front = Mesh(), d / 2
    for x in (-1, 1):
        for z in (-1, 1): m.join(box(.10, h, .10, .012, 1, 0), (x * (w / 2 - .05), 0, z * (d / 2 - .05)))
        m.join(box(.05, 1.0, d - .2, slot=2), (x * (w / 2 - .05), .05, 0))
        for i in range(5): m.join(box(.055, .012, d - .2, slot=0), (x * (w / 2 - .05), .2 + .18 * i, 0))
    m.join(box(w, .06, d, .01, 1, 0), (0, 0, 0)).join(box(w - .1, h - .1, .05, slot=0), (0, .05, -d / 2 + .05))
    # Counter.
    for i in range(17): m.join(box((w - .22) / 17 - .008, .86, .04, slot=2), (-(w - .22) / 2 + (w - .22) / 17 * (i + .5), .07, front - .10))
    m.join(box(w - .1, .055, .50, .014, 2, 2), (0, .955, front - .18)).join(box(w - .1, .03, .012, slot=1), (0, .967, front + .073))
    m.join(tube([(-w / 2 + .15, .22, front + .06), (w / 2 - .15, .22, front + .06)], .02, 12, 1))
    for x in (-1.2, 0, 1.2): m.join(tube([(x, .22, front + .06), (x, .22, front - .1)], .012, 8, 1))
    m.join(tube([(-w / 2 + .12, .915, front - .06), (w / 2 - .12, .915, front - .06)], .010, 6, 8))
    m.join(box(w - .3, .16, .02, slot=7), (0, 1.01, front - .40)).join(box(w - .3, .02, .16, .004, 1, 1), (0, 1.17, front - .44))
    # Things on the counter.
    for x in (-1.15, -.35, .75): m.join(bowl(.10, 6, 9), (x, 1.01, front - .13)).join(box(.24, .006, .008, slot=2), (x + .02, 1.075, front - .10), (0, 20, 0)).join(box(.24, .006, .008, slot=2), (x + .02, 1.075, front - .115), (0, 24, 0))
    for x in (-.78, .2, 1.25):
        m.join(cylinder(.032, .10, 14, .034, slot=0), (x, 1.01, front - .28))
        for k in range(6): m.join(box(.005, .16, .005, slot=2), (x + .015 * cos(k), 1.03, front - .28 + .015 * sin(k)), (6 * sin(k), 0, -6 * cos(k)))
        m.join(bottle(5, 6), (x + .09, 1.01, front - .28), scale=(.7, .62, .7))
    # Kitchen at the back.
    back = -d / 2 + .1
    m.join(box(w - .4, .85, .45, .01, 1, 1), (0, .06, back + .25))
    for x, r, t in ((-1.05, .19, .32), (-.55, .19, .26), (.0, .16, .30)):
        m.join(lathe([(0, 0), (r, 0), (r * 1.02, .01), (r * 1.02, t), (r * 1.08, t + .01), (r * 1.08, t + .025), (r * .8, t + .05), (0, t + .07)], 22, 1, crease=50), (x, .91, back + .26)).join(sphere(.022, 10, 6, 0), (x, .99 + t, back + .26))
        for e in (-1, 1): m.join(torus(.04, .008, 14, 5, 1), (x + e * r * 1.04, .91 + t * .75, back + .26), (90, 0, 0))
    for j, y in enumerate((1.48, 1.84)):
        m.join(box(w - .5, .03, .22, .004, 1, 2), (0, y, back + .13)).join(box(w - .5, .014, .014, slot=3), (0, y - .016, back + .22))
        for i in range(17):
            x = -(w - .8) / 2 + (w - .8) * i / 16
            if (i * 7 + j * 3) % 11 == 0: continue
            if (i + j) % 6 == 5: m.join(bowl(.075, 6, 6), (x, y + .03, back + .13)).join(bowl(.075, 5, 6), (x, y + .055, back + .13))
            else: m.join(bottle((5, 0, 7, 2)[(i * 3 + j) % 4], 6 if i % 2 else 1), (x, y + .03, back + .13), scale=(1, .8 + .08 * (i % 4), 1))
    # Menu strips, light box and lamps.
    for i in range(12):
        x = -(w - .5) / 2 + (w - .5) * (i + .5) / 12
        m.join(box(.15, .30, .008, slot=4), (x, 2.14, front - .06), (0, 0, 1.5 * sin(i * 5)))
        for k in range(4): m.join(box(.05 + .03 * ((i + k) % 3), .012, .003, slot=0 if k else 5), (x, 2.39 - .055 * k, front - .054))
    # Curtain.
    for i in range(6):
        a, b = -(w - .5) / 2 + (w - .5) * i / 6 + .012, -(w - .5) / 2 + (w - .5) * (i + 1) / 6 - .012
        cloth = [[(lerp(a, b, u / 8), 2.10 - .38 * v / 4, front + .06 + .02 * sin(u * 1.7 + i) * (v / 4) + .04 * (v / 4) ** 2) for u in range(9)] for v in range(5)]
        m.grid(cloth, slot=5, flip=True)
        m.grid([[(p[0], p[1], p[2] - .004) for p in row] for row in cloth], slot=5)
        mark = ("ラ", "ー", "メ", "ン", "東", "京")[i]
        m.join(lettering(mark, .24, False, .055, 6, 4), ((a + b) / 2, 1.91, front + .105), (-6, 0, 0), (1, 1, .25))
    m.join(tube([(-w / 2 + .12, 2.105, front + .06), (w / 2 - .12, 2.105, front + .06)], .014, 8, 2))
    # Roof with corrugated sheet.
    n = 84
    for lift, flip in ((.03, False), (0, True)):
        m.grid([[(-(w + .5) / 2 + (w + .5) * i / n, h + .02 + lift + (.012 if i % 4 in (1, 2) else 0) + t * .30, front + .55 - t * (d + .75)) for i in range(n + 1)] for t in (0, 1)], slot=0, flip=flip)
    m.join(box(w + .52, .09, .03, .006, 1, 1), (0, h - .03, front + .56)).join(tube([(-w / 2 - .2, h - .045, front + .555), (w / 2 + .2, h - .045, front + .555)], .012, 6, 8))
    for x in (-1, 0, 1): m.join(tube([(x * (w / 2 - .06), h - .32, front), (x * (w / 2 - .06), h + .03, front + .5)], .015, 8, 1))
    for x in (-1.1, 0, 1.1): m.join(lathe([(.015, .10), (.09, .0), (.105, 0), (.10, .02), (.02, .12)], 20, 0, crease=40), (x, 2.02, front - .5)).join(sphere(.035, 12, 8, 3), (x, 2.03, front - .5)).join(tube([(x, 2.13, front - .5), (x, h, front - .5)], .004, 6, 0))
    return m


def vending_machine():
    """Faces +Z. Slots: 0 body, 1 light panel, 2 dark, 3 to 5 drinks."""
    m = Mesh().join(box(.95, 1.85, .68, .025, 2)).join(box(.82, .95, .02, slot=1), (0, .80, .335))
    m.join(box(.82, .10, .02, slot=1), (0, 1.77 - .02, .34)).join(box(.60, .22, .03, .01, 1, 2), (-.08, .22, .335)).join(box(.14, .34, .02, .006, 1, 2), (.32, .42, .338))
    for j in range(3):
        m.join(box(.80, .015, .09, slot=2), (0, .84 + .30 * j, .37))
        for i in range(8): m.join(cylinder(.030, .15, 9, slot=3 + (i * 5 + j * 2) % 3), (-.35 + .10 * i, .855 + .30 * j, .375)).join(box(.05, .018, .008, slot=0), (-.35 + .10 * i, .815 + .30 * j, .415))
    for x in (-1, 1): m.join(box(.02, .97, .10, slot=0), (x * .42, .79, .37))
    return m.join(box(.86, .02, .10, slot=0), (0, 1.755, .37)).join(box(.86, .02, .10, slot=0), (0, .785, .37))


def air_unit():
    """An outdoor cooler, back at Z = 0, facing +Z. Slots: 0 case, 1 dark."""
    m = Mesh().join(box(.78, .56, .28, .02, 1), (0, 0, .18)).join(disc(.215, .01, 28, 1), (-.13, .28, .325))
    for r in (.06, .12, .18, .22): m.join(torus(r, .005, 24, 4, 0), (-.13, .28, .335), (90, 0, 0))
    for k in range(4): m.join(box(.43, .008, .008, slot=0), (-.13, .276, .335), (0, 0, k * 45))
    for i in range(6): m.join(box(.20, .012, .012, slot=1), (.25, .12 + .06 * i, .322))
    for x in (-.28, .28): m.join(box(.03, .03, .34, slot=1), (x, -.03, .17)).join(tube([(x, -.02, .30), (x, -.22, 0)], .012, 6, 1))
    return m


def facade(w=7.0, h=10.0, floors=3, seed=1, base=3.0):
    """A shabby city wall that faces +Z on Z = 0, with an open strip of `base` height for shops.
    Slots: 0 wall, 1 metal, 2 warm window, 3 cool window, 4 dark glass, 5 neon, 6 shutter, 7 dark trim."""
    rng, m = random.Random(seed), Mesh()
    m.join(box(w, h, .30), (0, 0, -.32))
    bays = max(2, round(w / 1.75))
    bw, fh = w / bays, (h - base) / floors
    for i in range(bays + 1): m.join(box(.16, h, .14, slot=0), (-w / 2 + bw * i, 0, -.10))
    for f in range(floors):
        y = base + f * fh
        m.join(box(w + .04, .14, .24, .015, 1, 7), (0, y - .10, -.05)).join(box(w, .03, .10, slot=1), (0, y + .04, .02))
        for b in range(bays):
            x, pick = -w / 2 + bw * (b + .5), rng.random()
            ww, wh, y0 = bw * .66, fh * .54, y + fh * .24
            glass = 2 if pick < .38 else 3 if pick < .58 else 4
            m.join(box(ww + .12, wh + .12, .07, slot=7), (x, y0 - .06, -.15)).join(box(ww, wh, .02, slot=glass), (x, y0, -.115))
            for i in range(1, 3): m.join(box(.03, wh, .04, slot=1), (x - ww / 2 + ww * i / 3, y0, -.10))
            m.join(box(ww, .03, .04, slot=1), (x, y0 + wh * .68, -.10)).join(box(ww + .2, .05, .16, slot=1), (x, y0 - .10, -.06))
            if glass != 4 and rng.random() < .6:
                for i in range(5): m.join(box(ww * .96, .012, .012, slot=7), (x, y0 + wh * (.95 - .055 * i), -.10))
            if pick > .5 and rng.random() < .7:
                for i in range(int(ww / .11)): m.join(box(.014, .62, .014, slot=1), (x - ww / 2 + .11 * (i + .5), y0 - .06, .14))
                for t in (0, .62): m.join(box(ww + .1, .025, .025, slot=1), (x, y0 - .06 + t, .14))
                for e in (-1, 1): m.join(box(.025, .025, .22, slot=1), (x + e * ww / 2, y0 + .56, .04))
    # Street level.
    for b in range(bays):
        x = -w / 2 + bw * (b + .5)
        if (b + seed) % 2:
            for i in range(20): m.join(box(bw * .84, .105, .03, slot=6), (x, .12 + .115 * i, -.12), (-7, 0, 0))
            m.join(box(bw * .9, .20, .22, slot=1), (x, 2.42, -.06))
        else:
            m.join(box(bw * .84, 2.3, .04, slot=4), (x, .12, -.14)).join(box(bw * .84, .42, .05, slot=2), (x, 2.0, -.12))
            for i in range(4): m.join(box(.05, 2.3, .07, slot=1), (x - bw * .42 + bw * .28 * i, .12, -.11))
            for t in (.12, 1.05, 1.96): m.join(box(bw * .84, .05, .07, slot=1), (x, t, -.11))
    m.join(box(w, .12, .34, slot=7), (0, 0, -.12))
    # Pipes and a neon line.
    for x, r in ((-w / 2 + .30, .045), (-w / 2 + .42, .03), (w / 2 - .34, .05)):
        m.join(tube([(x, 0, .06), (x, h, .06)], r, 10, 1))
        for k in range(int(h / 1.4)): m.join(cylinder(r * 1.35, .06, 10, slot=7), (x, .7 + 1.4 * k, .06))
    m.join(tube([(-w / 2, base - .16, .10), (w / 2, base - .16, .10)], .016, 6, 5))
    return m


def tower_side(floors=34, bays=9, seed=1, lit=.42):
    """One face of a tall block, 1 wide, 1 high and facing +Z, for scaling. Slots: 0 wall, 1 warm, 2 cool, 3 pink, 4 dark glass."""
    rng, m = random.Random(seed), Mesh()
    xs = [-.5] + [v for b in range(bays) for v in ((-.5 + (b + .14) / bays), (-.5 + (b + .86) / bays))] + [.5]
    ys = [0] + [v for f in range(floors) for v in ((f + .22) / floors, (f + .84) / floors)] + [1]
    ids = [[m.point((x, y, 0)) for x in xs] for y in ys]
    for j in range(len(ys) - 1):
        row = rng.random()
        for i in range(len(xs) - 1):
            slot = 0
            if i % 2 and j % 2:
                n = rng.random()
                slot = 4 if n > lit * (.4 + 1.2 * row) else rng.choice((1, 1, 1, 2, 2, 3))
            m.face((ids[j][i], ids[j][i + 1], ids[j + 1][i + 1], ids[j + 1][i]), slot)
    return m


def tower_trim(floors=34, bays=9):
    """Fins and ledges for tower_side(). Slots: 0 metal, 1 neon."""
    m = Mesh()
    for b in range(0, bays + 1, 3): m.join(box(.022, 1.0, .05), (-.5 + b / bays, 0, .01))
    for f in range(0, floors, 6): m.join(box(1.03, .006, .06), (0, f / floors, .01))
    return m.join(box(1.04, .008, .07, slot=1), (0, .992, .015))


def place_tower(s, name, at, size, turn, mats, trim, seed=None):
    """A block of four instanced sides. size is (width, height, depth). Uses the shared meshes TowerSide and TowerTrim."""
    w, h, d = size
    a = turn * pi / 180
    for k, (ox, oz, wide) in enumerate(((0, d / 2, w), (w / 2, 0, d), (0, -d / 2, w), (-w / 2, 0, d))):
        spot = (at[0] + ox * cos(a) + oz * sin(a), at[1], at[2] - ox * sin(a) + oz * cos(a))
        rot = (0, turn + 90 * k, 0)
        for part, make, material in (("TowerSide", tower_side, mats), ("TowerTrim", tower_trim, trim)):
            label = f"{name}{part[5:]}_{k + 1}"
            source = s.__dict__.setdefault("_towers", {}).get(part)
            if source: s.instance(source, label, spot, rot, (wide, h, wide))
            else: s._towers[part] = s.mesh(label, make(), material, spot, rot, (wide, h, wide))
    s_roof = f"{name}Roof"
    if "Roof" in s._towers: s.instance(s._towers["Roof"], s_roof, (at[0], at[1] + h, at[2]), (0, turn, 0), (w, w * .8, d))
    else:
        m = Mesh().join(box(1.04, .03, 1.04)).join(box(.7, .16, .6), (-.05, .03, 0)).join(box(.2, .10, .25), (.3, .03, .25)).join(cylinder(.012, .75, 8), (.1, .15, 0)).join(cylinder(.008, .5, 8), (.2, .15, .1)).join(sphere(.022, 10, 6, 1), (.1, .91, 0))
        for k in range(5): m.join(box(.10, .05, .30), (-.3 + .13 * k, .19, 0))
        s._towers["Roof"] = s.mesh(s_roof, m, trim, (at[0], at[1] + h, at[2]), (0, turn, 0), (w, w * .8, d))


def wet_ground(width, depth, seed=1, dip=0.016, nx=54, nz=60):
    """Uneven asphalt whose low places go under a puddle plane at Y = 0. Add a subdivide modifier."""
    def y(x, z): return dip * (1.9 * fbm(x * .42, z * .42, 0, 3, seed) + .35 + .25 * fbm(x * 2.1, z * 2.1, 3, 2, seed))
    return heightfield(width, depth, y, nx, nz)


def cables(spans, radius=0.012, slot=0):
    """`spans` lists (start, end, sag)."""
    m = Mesh()
    for a, b, sag in spans:
        m.join(tube([add(mix(a, b, i / 10), (0, -4 * sag * (i / 10) * (1 - i / 10), 0)) for i in range(11)], radius, 4, slot, caps=False))
    return m


def rain(width, height, depth, drops=700, seed=1, slant=0.10, long=0.35):
    """Thin streaks that fill a box standing on Y = 0."""
    rng, m = random.Random(seed), Mesh()
    for _ in range(drops):
        x, y, z = rng.uniform(-width / 2, width / 2), rng.uniform(0, height), rng.uniform(-depth / 2, depth / 2)
        l, w = long * rng.uniform(.5, 1.4), .0016
        m.face([m.point(p) for p in ((x - w, y, z), (x + w, y, z), (x + w + l * slant, y + l, z), (x - w + l * slant, y + l, z))])
    return m
