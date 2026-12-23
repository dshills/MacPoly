"""A steam express with brass fittings and crimson coaches crosses a five-arch stone viaduct over a lake at sunset."""
from kit import *
from scenes.parts_mountain import *

IRON, FRAME, BRASS, STEEL, RED, GLOW, LAMP = range(7)
TO_X, TO_Z = (0, 0, -90), (90, 0, 0)


def wheel(r, spokes, weight=False):
    """A spoked railway wheel, centred, with its axle along Z and its outer face toward +Z."""
    m = Mesh()
    m.join(lathe([(r * .86, -.06), (r * 1.06, -.06), (r * 1.06, -.035), (r, -.03), (r * .99, .06), (r * .87, .06), (r * .86, -.06)], 56), rot=TO_Z, slot=STEEL)
    m.join(lathe([(r * .78, -.035), (r * .865, -.035), (r * .865, .04), (r * .78, .04), (r * .78, -.035)], 56), rot=TO_Z, slot=RED)
    m.join(cylinder(r * .2, .16, 24, bevel=.015), (0, 0, -.08), TO_Z, slot=RED).join(cylinder(r * .1, .19, 20, bevel=.01), (0, 0, -.08), TO_Z, slot=STEEL)
    for i in range(spokes):
        a = 360 * i / spokes
        p = rotate((0, r * .16, 0), (0, 0, a))
        m.join(box(r * .075, r * .66, .045, .01, 1), p, (0, 0, a), slot=RED)
    if weight:
        n = 14
        outer = [(r * .8 * sin(t), -r * .8 * cos(t)) for t in (-.75 + 1.5 * i / n for i in range(n + 1))]
        m.join(prism(outer, .07), slot=RED)
    return m


def tapped(m, a, b, r, slot=STEEL, sides=8):
    return m.join(tube([a, b], r, sides), slot=slot)


def rod(m, a, b, z, h, d=.05):
    """A flat coupling rod between two pins, with round ends."""
    size = hypot(b[0] - a[0], b[1] - a[1])
    turn = atan2(b[1] - a[1], b[0] - a[0]) * 180 / pi
    m.join(box(size, h, d, .012, 1), ((a[0] + b[0]) / 2 + sin(turn * pi / 180) * h / 2, (a[1] + b[1]) / 2 - cos(turn * pi / 180) * h / 2, z), (0, 0, turn), slot=STEEL)
    for p in (a, b):
        m.join(cylinder(h * .85, d * 1.3, 14), (p[0], p[1], z - d * .65), TO_Z, slot=STEEL)
        m.join(cylinder(h * .4, d * 1.9, 10), (p[0], p[1], z - d * .6), TO_Z, slot=BRASS)


def locomotive():
    """A 4-6-0 facing +X with rail level at Y = 0. Slots as named above."""
    m = Mesh()
    cy, r = 2.3, .74
    def ring(x, radius, w, slot): m.join(lathe([(radius - .03, -w / 2), (radius, -w / 2), (radius + .012, 0), (radius, w / 2), (radius - .03, w / 2)], 40), (x, cy, 0), TO_X, slot=slot)
    m.join(lathe([(r + .02, 0), (r, 4.2)], 48), (-1.3, cy, 0), TO_X, slot=IRON)
    for x in (-1.2, -.2, .8, 1.8, 2.75): ring(x, r + .018, .06, BRASS)
    m.join(lathe([(r + .05, 0), (r + .05, 1.15), (r + .02, 1.2), (r - .1, 1.22), (0, 1.22)], 48), (2.9, cy, 0), TO_X, slot=FRAME)
    for i in range(14):
        a = tau * i / 14
        for x in (4.02,): m.join(sphere(.02, 5, 3), (x, cy + (r + .05) * cos(a), (r + .05) * sin(a)), slot=FRAME)
    m.join(lathe([(.6, 0), (.6, .03), (.5, .08), (.25, .13), (0, .145)], 36, crease=60), (4.12, cy, 0), TO_X, slot=FRAME)
    m.join(torus(.6, .02, 36, 5), (4.13, cy, 0), TO_X, slot=STEEL)
    m.join(cylinder(.05, .1, 14, bevel=.01), (4.24, cy, 0), TO_X, slot=BRASS)
    for a in (20, 100): m.join(box(.03, .36, .035, .008, 1), (4.32, cy, 0), (a, 0, 0), slot=STEEL)
    for y in (-.25, .25): m.join(box(.03, .05, .75, .008, 1), (4.2, cy + y, .25), slot=STEEL)
    # Chimney, dome, valves and whistle
    m.join(lathe([(.34, 0), (.24, .1), (.21, .22), (.2, .52), (.215, .58)], 28), (3.55, cy + r - .02, 0), slot=FRAME)
    m.join(lathe([(.215, 0), (.27, .03), (.285, .08), (.25, .15), (.19, .16), (.17, .1), (.17, 0)], 28), (3.55, cy + r + .56, 0), slot=BRASS)
    m.join(lathe([(.4, 0), (.31, .08), (.29, .2), (.28, .34), (.23, .46), (.12, .53), (0, .55)], 30, crease=80), (1.15, cy + r - .05, 0), slot=BRASS)
    m.join(lathe([(.24, 0), (.2, .06), (.19, .22), (.12, .3), (0, .32)], 22, crease=80), (2.4, cy + r - .03, 0), slot=IRON)
    for z in (-.12, .12): m.join(lathe([(.09, 0), (.07, .05), (.055, .26), (.08, .29), (.08, .33), (0, .34)], 12), (-.95, cy + r - .02, z), slot=BRASS)
    tapped(m, (-1.5, cy + r, .3), (-1.5, cy + r + .3, .3), .025, BRASS)
    # Firebox and cab
    fire = [(-.8, 1.35), (.8, 1.35), (.84, 2.5), *[(.84 * cos(a) ** .6, 2.5 + .62 * sin(a) ** .8) for a in (pi / 2 * i / 6 for i in range(1, 6))], (0, 3.12)]
    fire += [(-x, y) for x, y in reversed(fire[2:-1])]
    m.join(prism(fire, 1.35), (-1.9, 0, 0), (0, 90, 0), slot=IRON)
    for x in (-1.24, -1.9, -2.5):
        m.join(tube([(x, y, -z * 1.008) for z, y in fire[1:]], .022, 6), slot=BRASS)
    for sign in (-1, 1):
        for i in range(4):
            for j in range(3): m.join(sphere(.02, 5, 3), (-2.4 + .3 * i, 1.65 + .3 * j, sign * .83), slot=FRAME)
    side = 1.16
    for sign in (-1, 1):
        z = sign * side
        m.join(box(1.75, 1.0, .05, .012, 1), (-3.4, 1.35, z), slot=IRON)
        for x, w in ((-2.58, .1), (-3.4, .12), (-4.22, .1)): m.join(box(w, .82, .05, .01, 1), (x, 2.35, z), slot=IRON)
        m.join(box(1.75, .28, .05, .01, 1), (-3.4, 3.15, z), slot=IRON)
        for x in (-2.985, -3.8):
            for dx in (-.32, .32): m.join(box(.025, .8, .06), (x + dx, 2.36, z), slot=BRASS)
            for dy in (0, .78): m.join(box(.66, .025, .06), (x, 2.36 + dy, z), slot=BRASS)
        m.join(box(1.6, .02, .056), (-3.4, 1.48, z), slot=BRASS).join(box(1.6, .02, .056), (-3.4, 2.18, z), slot=BRASS)
        for x in (-4.14, -2.66): m.join(box(.02, .72, .056), (x, 1.48, z), slot=BRASS)
        m.join(box(.62, .24, .06, .02, 1), (-3.4, 1.7, z), slot=BRASS).join(box(.56, .18, .066, .01, 1), (-3.4, 1.73, z), slot=RED)
        tapped(m, (-4.32, 1.3, z), (-4.32, 2.9, z), .018, BRASS)
        for y in (.45, .8, 1.12): m.join(box(.4, .035, .28, .008, 1), (-4.0, y, sign * 1.05), slot=FRAME)
        for x in (-4.2, -3.8): m.join(box(.03, .8, .22), (x, .47, sign * 1.02), slot=FRAME)
    m.join(box(.05, 1.0, 2.3, .01, 1), (-2.55, 2.4, 0), slot=IRON)
    m.join(box(.04, .7, 2.1), (-2.62, 2.4, 0), slot=GLOW)
    m.join(box(1.6, .08, 2.3), (-3.4, 1.3, 0), slot=FRAME)
    roof = [(1.3 * sin(a), 2.35 + 1.28 * cos(a) + .0) for a in (-.98 + 1.96 * i / 14 for i in range(15))]
    m.join(prism([(-x, y + .32) for x, y in roof] + [(x, y + .28) for x, y in roof], 2.15), (-3.42, -.02, 0), (0, 90, 0), slot=FRAME)
    # Running plate, splashers, frames
    for sign in (-1, 1):
        z = sign * 1.0
        m.join(box(6.4, .06, .56, .01, 1), (.75, 1.33, z), slot=FRAME).join(box(6.4, .13, .03, .006, 1), (.75, 1.25, sign * 1.27), slot=RED)
        m.join(box(.9, .06, .56, .01, 1), (4.15, 1.05, z), (0, 0, -28), slot=FRAME)
        for x in (-1.9, -.15, 1.6):
            arc = [(x + .9 * cos(a), .84 + .9 * sin(a)) for a in (.62 + (pi - 1.24) * i / 12 for i in range(13))]
            m.join(prism(arc, .3), (0, 0, sign * .86), slot=IRON)
            m.join(tube([(p[0], p[1], sign * 1.02) for p in arc], .02, 4), slot=BRASS)
        m.join(box(8.4, .5, .06, .01, 1), (.1, .72, sign * .6), slot=FRAME)
        tapped(m, (-2.4, cy + .42, sign * .82), (4.0, cy + .42, sign * .82), .02, BRASS)
        for x in (-1.0, .2, 1.4, 2.6, 3.9): tapped(m, (x, cy + .4, sign * .68), (x, cy + .42, sign * .84), .02, BRASS, 8)
        tapped(m, (-1.5, 1.62, sign * .84), (2.9, 1.62, sign * .84), .035, FRAME)
        # Cylinder, crosshead and rods
        m.join(cylinder(.34, 1.0, 28), (2.85, .86, sign * 1.08), TO_X, slot=IRON)
        for x in (2.83, 3.83): m.join(cylinder(.36, .05, 28), (x, .86, sign * 1.08), TO_X, slot=BRASS)
        m.join(cylinder(.17, 1.05, 18), (2.82, 1.24, sign * 1.02), TO_X, slot=IRON)
        for y in (.72, 1.0): m.join(box(1.0, .045, .07, .008, 1), (2.32, y, sign * 1.14), slot=STEEL)
        tapped(m, (2.0, .86, sign * 1.14), (2.9, .86, sign * 1.14), .035)
        m.join(box(.22, .26, .14, .02, 1), (2.1, .75, sign * 1.16), slot=STEEL)
        crank = (-.15 + .3, .78 - .16)
        rod(m, (-1.9 + .3, .78 - .16), (1.6 + .3, .78 - .16), sign * 1.04, .1)
        rod(m, crank, (2.1, .87), sign * 1.15, .1)
        rod(m, (-.15 + .1, .78 + .05), (1.75, 1.2), sign * 1.24, .05, .03)
        for x in (4.62,):
            m.join(cylinder(.075, .34, 16), (x, 1.08, sign * .72), TO_X, slot=FRAME)
            m.join(lathe([(.05, 0), (.22, .02), (.225, .05), (.12, .085), (0, .09)], 20, crease=60), (x + .33, 1.08, sign * .72), TO_X, slot=STEEL)
    m.join(box(.09, .42, 2.4, .015, 1), (4.6, .87, 0), slot=RED)
    m.join(box(.9, .5, 1.0), (3.6, 1.1, 0), slot=FRAME)
    m.join(torus(.07, .022, 12, 5), (4.74, .98, 0), TO_Z, slot=STEEL)
    for i in range(3): m.join(torus(.06, .018, 10, 5), (4.76, .86 - .1 * i, 0), (90, 90 * (i % 2), 0), slot=STEEL)
    for sign in (-1, 1): m.join(tube([(4.55, .9, sign * .75), (4.8, .5, sign * .75), (4.85, .16, sign * .75)], .025, 8), slot=FRAME)
    # Headlamp
    m.join(cylinder(.17, .24, 24), (4.02, cy + r + .2, 0), TO_X, slot=BRASS).join(torus(.17, .022, 24, 6), (4.27, cy + r + .2, 0), TO_X, slot=BRASS)
    m.join(lathe([(.15, 0), (.1, .03), (0, .045)], 24, crease=60), (4.265, cy + r + .2, 0), TO_X, slot=LAMP)
    m.join(box(.2, .1, .2, .01, 1), (4.12, cy + r - .02, 0), slot=FRAME)
    return m


def tender():
    m = Mesh()
    for sign in (-1, 1):
        m.join(box(4.4, 1.35, .05, .012, 1), (0, 1.3, sign * 1.13), slot=IRON)
        m.join(box(4.4, .16, .05, .012, 1), (0, 2.63, sign * 1.17), (sign * 14, 0, 0), slot=IRON)
        for y in (1.45, 2.4): m.join(box(4.1, .022, .056), (0, y, sign * 1.135), slot=BRASS)
        for x in (-2.05, 2.05): m.join(box(.022, .95, .056), (x, 1.46, sign * 1.135), slot=BRASS)
        m.join(box(4.5, .4, .06, .01, 1), (0, .85, sign * .92), slot=FRAME)
        for x in (-1.5, 0, 1.5):
            m.join(box(.34, .3, .12, .02, 1), (x, .33, sign * .97), slot=IRON)
            for i in range(4): m.join(box(.8 - .16 * i, .03, .08), (x, .66 + .035 * i, sign * .98), slot=FRAME)
    for x in (-2.2, 2.2): m.join(box(.05, 1.35, 2.3, .012, 1), (x, 1.3, 0), slot=IRON)
    m.join(box(4.5, .1, 2.3, .01, 1), (0, 1.2, 0), slot=FRAME)
    m.join(heightfield(4.3, 2.2, lambda x, z: .42 * (1 - (z / 1.15) ** 2) * (1 - (x / 2.3) ** 4) + .16 * fbm(x * 5, z * 5, 0, 2, 3), 34, 18, smooth=False), (0, 2.5, 0), slot=FRAME)
    m.join(box(.09, .36, 2.3, .012, 1), (-2.28, .8, 0), slot=RED)
    return m


def coach(length=10.6, bays=7):
    """A first class coach along X. Slots: 0 crimson, 1 dark frame, 2 brass, 3 warm inside, 4 roof, 5 curtain, 6 glass."""
    m, w = Mesh(), 1.18
    L, pitch = length, (length - 1.7) / bays
    for sign in (-1, 1):
        z = sign * w
        m.join(box(L, .95, .06, .014, 1), (0, 1.15, z), slot=0)
        m.join(box(L, .3, .06, .014, 1), (0, 3.0, z), slot=0)
        xs = [-L / 2 + .85 + pitch * i for i in range(bays + 1)]
        for x in xs: m.join(box(.26, .92, .06, .014, 1), (x, 2.09, z), slot=0)
        for x in (-L / 2 + .06, L / 2 - .06): m.join(box(.12, .92, .06, .014, 1), (x, 2.09, z), slot=0)
        for i in range(bays + 2):
            c = xs[0] + pitch * (i - .5) if 0 < i <= bays else (-1 if i == 0 else 1) * (L / 2 - .42)
            ww = pitch - .26 if 0 < i <= bays else .5
            for dx in (-1, 1): m.join(box(.035, .92, .075), (c + dx * (ww / 2 - .017), 2.09, z), slot=2)
            for y in (2.09, 2.975): m.join(box(ww, .035, .075), (c, y, z), slot=2)
            m.join(box(ww, .025, .05), (c, 2.72, z), slot=2)
            m.join(box(ww, .92, .01), (c, 2.09, z - sign * .02), slot=6)
            if 0 < i <= bays:
                for dx in (-1, 1): m.join(banner(ww * .26, .84, i + dx, 2, 6, 1), (c + dx * ww * .36, 2.95, z - sign * .07), slot=5)
                m.join(lathe([(.03, 0), (.012, .16)], 5), (c, 2.09, sign * .85), slot=2).join(lathe([(.1, .16), (.045, .28)], 8), (c, 2.09, sign * .85), slot=3)
        for y in (1.28, 2.03, 3.05): m.join(box(L - .1, .022, .068), (0, y, z), slot=2)
        for x in xs + [-L / 2 + .06, L / 2 - .06]: m.join(box(.02, .72, .066), (x, 1.3, z), slot=2)
        for x in (-L / 2 + .72, L / 2 - .72): m.join(tube([(x, 1.85, z + sign * .05), (x, 2.35, z + sign * .05)], .014, 6), slot=2)
        for x in (-L / 2 + .42, L / 2 - .42): m.join(box(.55, .05, .25, .01, 1), (x, .62, sign * 1.18), slot=1)
        m.join(box(L, .16, .1, .012, 1), (0, 1.0, sign * 1.1), slot=1)
        m.join(tube([(-2.6, 1.0, sign * .95), (-1.2, .55, sign * .95), (1.2, .55, sign * .95), (2.6, 1.0, sign * .95)], .03, 6), slot=1)
        for bx in (-L / 2 + 1.9, L / 2 - 1.9):
            m.join(box(2.2, .22, .08, .02, 1), (bx, .42, sign * .92), slot=1)
            for dx in (-.75, .75): m.join(box(.3, .3, .12, .02, 1), (bx + dx, .28, sign * .95), slot=1)
            for i in range(4): m.join(box(.7 - .13 * i, .03, .1), (bx, .62 + .035 * i, sign * .92), slot=1)
    for x in (-L / 2, L / 2):
        m.join(box(.06, 2.15, 2.4, .014, 1), (x, 1.15, 0), slot=0)
        for i in range(5): m.join(box(.07, 2.0 - .04 * (i % 2), 1.0 - .04 * (i % 2), .01, 1), (x + (.08 + .07 * i) * (1 if x > 0 else -1), 1.1, 0), slot=1)
        for s in (-1, 1): m.join(lathe([(.06, 0), (.06, .3), (.2, .32), (.2, .36), (0, .4)], 20), (x, .95, s * .72), (0, 0, -90 if x > 0 else 90), slot=1)
    m.join(box(L - .2, .1, 2.3), (0, 1.05, 0), slot=1)
    m.join(box(L - .3, .95, .04), (0, 2.05, 0), slot=3)
    def arc(r, h, y, n=14): return [(r * sin(a), y + h * cos(a)) for a in (-pi / 2 + pi * i / n for i in range(n + 1))]
    top = arc(1.3, .3, 3.28)
    m.join(prism([(-x, y) for x, y in top], L + .3), rot=(0, 90, 0), slot=4)
    top = arc(.62, .2, 3.72, 10)
    m.join(prism([(.62, 3.45), *[(-x, y) for x, y in top], (-.62, 3.45)], L - .9), rot=(0, 90, 0), slot=4)
    for i in range(12):
        for s in (-1, 1): m.join(box(.42, .12, .03), (-L / 2 + 1 + (L - 2) * i / 11, 3.575, s * .62), slot=3)
    for i in range(5): m.join(lathe([(.09, 0), (.07, .1), (.11, .12), (.1, .17), (0, .19)], 14), (-L / 2 + 1.6 + (L - 3.2) * i / 4, 3.9, 0), slot=1)
    return m


def fence(length_x, height=.62):
    """A light iron railing along X."""
    m = Mesh()
    for y in (.28, height): m.join(tube([(-length_x / 2, y, 0), (length_x / 2, y, 0)], .022, 6, caps=False))
    n = 20
    for i in range(n): m.join(box(.05 if i % 5 == 0 else .024, height + (.06 if i % 5 == 0 else 0), .05 if i % 5 == 0 else .024), (-length_x / 2 + length_x * (i + .5) / n, 0, 0))
    return m


def puff(seed):
    m = sphere(1, 24, 12)
    def shape(x, y, z):
        n = 1 - abs(noise(x * 1.7, y * 1.7, z * 1.7, seed)) * .45 - abs(noise(x * 4, y * 4, z * 4, seed + 1)) * .16
        return x * n * 1.15, y * n, z * n * 1.05
    return m.bend(shape)


def build(s):
    puffs = [f"SteamPuff_{i}" for i in range(1, 6)]
    s.base(drop=["GlacialValleyLake", "WestValleyRidge", "EastValleyRidge", "DistantGlacierPeak_L", "DistantGlacierPeak_R", "GlenfinnanExpressViaduct",
                 "HighlandExpressEngine", "CrimsonPullmanCoach", "PullmanRoof", "PullmanWindows", "ValleySpruce_L", "ValleySpruce_R", *puffs,
                 "ViaductAshlarStone", "AlpineSpruceFoliage", "HeadlampBeamPoint", "configure_atmosphere", "configure_post_process", "object_add_camera", "AlpineSunsetKey", "environment_set"],
           change={"RippledGlacialLake": dict(patternScale=.9, baseColor=[.015, .05, .07, 1]),
                   "HeadlampBlazeGold": dict(emissive=[7, 4.8, 1.8]), "CoachWarmWindows": dict(emissive=[1.5, .8, .24]),
                   "HammeredExpressBrass": dict(surfacePattern="none", baseColor=[.85, .58, .2, 1], roughness=.2),
                   "LocoMidnightIron": dict(baseColor=[.018, .035, .03, 1], metallic=0, roughness=.38, clearcoat=.35, clearcoatRoughness=.2),
                   "ExpressCrimsonCoach": dict(baseColor=[.3, .016, .02, 1], metallic=0, roughness=.24),
                   "HighlandPeakRock": dict(surfacePattern="venetianPlaster", baseColor=[.2, .185, .18, 1])})
    stone = mats(s, "Viaduct", [(.42, .36, .29), (.35, .3, .25), (.48, .42, .34)], .84) + ["ViaductMortar"]
    s.material("ViaductMortar", (.2, .175, .15), .95)
    s.material("RodSteel", (.3, .3, .32), .42, metal=.8)
    s.material("LocoFrame", (.022, .022, .025), .5, metal=.3)
    s.material("LocoRed", (.42, .03, .025), .35, clearcoat=.4)
    s.material("CoachRoof", (.09, .09, .1), .6)
    s.material("Curtain", (.62, .42, .2), .85, doubleSided=True)
    s.material("CoachGlass", (.9, .92, .9), .03, transmission=.92)
    s.material("Sleeper", (.1, .07, .05), .9)
    s.material("Ballast", (.22, .2, .185), .95)
    s.material("PeakSnow", (.86, .88, .94), .6)
    s.material("Moor", (.085, .1, .035), .95)
    s.material("Needles", (.022, .055, .03), .75, doubleSided=True)
    s.material("NeedleTips", (.045, .09, .035), .75, doubleSided=True)
    s.material("GrassTuft", (.2, .2, .06), .8, doubleSided=True)
    loco = ["LocoMidnightIron", "LocoFrame", "HammeredExpressBrass", "RodSteel", "LocoRed", "CoachWarmWindows", "HeadlampBlazeGold"]
    s.tool("object_add_primitive", kind="plane", name="GlacialValleyLake", size=190.0, translation=[0, 0, -14], material="RippledGlacialLake")

    deck, z0, pitch, pier = 9.6, -8.0, 6.8, 1.7
    r = (pitch - pier) / 2
    bay = arched_wall(-pier / 2, pitch - pier / 2, deck, 3.5, [(pitch / 2, r, 5.2)], .36, .75, .42, seed=4, interlock=True, base=-.8)
    for i in range(7):
        spot = (-3.5 * pitch + pitch * i, 0, z0)
        s.mesh("GlenfinnanExpressViaduct", bay, stone, spot) if i == 0 else s.instance("GlenfinnanExpressViaduct", f"ViaductBay{i}", spot)
    foot = Mesh()
    for y, w, d, h in ((-.8, 2.5, 4.4, 1.5), (.7, 2.2, 4.1, .35)):
        foot.join(box(w - .06, h, d - .06), (0, y, 0), slot=3)
        for k, (o, t, l) in enumerate((((-w / 2, y, d / 2), 0, w), ((w / 2, y, -d / 2), 180, w), ((w / 2, y, d / 2), 90, d), ((-w / 2, y, -d / 2), -90, d))):
            stones(foot, flat(o, t), l, h, .38, .8, .05, seed=k + int(h * 10))
        foot.join(box(w + .02, .08, d + .02, .03, 1), (0, y + h - .02, 0), slot=1)
    for d in (1, -1):
        foot.join(box(1.95, .22, .3, .04, 1), (0, 5.0, d * 1.78), slot=1)
    for i in range(8):
        spot = (-3.5 * pitch + pitch * i, 0, z0)
        s.mesh("PierFoot", foot, stone, spot) if i == 0 else s.instance("PierFoot", f"PierFoot{i}", spot)
    top = Mesh()
    top.join(box(pitch, .2, 3.95, .04, 1), slot=0)
    for d in (1, -1):
        for i in range(12): top.join(box(.24, .26, .28), (-pitch / 2 + pitch * (i + .5) / 12, -.25, d * 1.85), slot=i % 3)
        for i in range(8): top.join(box(pitch / 8 - .012, .16, .34, .03, 1), (-pitch / 2 + pitch * (i + .5) / 8, .2, d * 1.78), slot=(i * 2) % 3)
        top.join(fence(pitch), (0, .36, d * 1.8), slot=4)
    for i in range(8): top.join(box(.24, .13, 2.5), (-pitch / 2 + pitch * (i + .5) / 8, .2, 0), slot=5)
    top.join(heightfield(pitch, 3.1, lambda x, z: .27 - .1 * smoothstep(1.1, 1.55, abs(z)) + .02 * noise(x * 9, z * 9), 26, 10, smooth=False), slot=6)
    rail = [(-.07, 0), (.07, 0), (.07, .02), (.015, .035), (.015, .1), (.036, .115), (.036, .15), (-.036, .15), (-.036, .115), (-.015, .1), (-.015, .035), (-.07, .02)]
    for d in (1, -1): top.join(prism(rail, pitch), (0, .33, d * .75), (0, 90, 0), slot=7)
    for i in range(9):
        spot = (-4 * pitch + pitch * i, deck, z0)
        s.mesh("Trackbed", top, [*stone, "LocoFrame", "Sleeper", "Ballast", "RailwaySteelTrack"], spot) if i == 0 else s.instance("Trackbed", f"Trackbed{i}", spot)

    y = deck + .48
    s.mesh("HighlandExpressEngine", locomotive(), loco, (3.9, y, z0))
    def wheels(name, x, radius, spokes, weight=False):
        for i, (cx, side) in enumerate((c, d) for c in x for d in (1, -1)):
            spot = ((cx, y + radius, z0 + side * .8), (0, 0 if side > 0 else 180, 40 * i))
            s.mesh(name, wheel(radius, spokes, weight), loco, *spot) if i == 0 else s.instance(name, f"{name}{i}", *spot)
    wheels("DrivingWheel", [3.9 + x for x in (-1.9, -.15, 1.6)], .78, 16, True)
    ends = [-6.2 - 11.35 * k + d for k in range(2) for d in (-3.4 - .75, -3.4 + .75, 3.4 - .75, 3.4 + .75)]
    wheels("SmallWheel", [3.9 + 2.5, 3.9 + 4.05, -3.4 + 1.5, -3.4, -3.4 - 1.5] + [x - 6 for x in ends], .42, 10)
    s.mesh("Tender", tender(), loco, (-3.1, y, z0))
    trim = ["ExpressCrimsonCoach", "LocoFrame", "HammeredExpressBrass", "CoachWarmWindows", "CoachRoof", "Curtain", "CoachGlass"]
    s.mesh("CrimsonPullmanCoach", coach(), trim, (-11.6, y, z0))
    s.instance("CrimsonPullmanCoach", "SecondCoach", (-22.95, y, z0))

    rng = random.Random(12)
    stack = (3.9 + 3.55, y + 3.75)
    for i, name in enumerate(puffs, 1):
        s.mesh(name, puff(i), "AlpineSteamPlume", (0, -60, 0))
        s.modifier(name, "subdivide", levels=1)
        s.modifier(name, "displace", strength=.12 + .015 * i, noiseScale=2.2, octaves=5)
    n = 0
    for i in range(46):
        t = i / 45
        x, up = stack[0] - .1 - 21 * t ** 1.25, stack[1] + .1 + 4.3 * (1 - exp(-3.2 * t))
        size = .2 + 1.35 * t ** .7
        for _ in range(1 if t < .1 else 2):
            n += 1
            spot = ((x + rng.uniform(-.4, .4) * size, up + rng.uniform(-.5, .5) * size, z0 + rng.uniform(-.6, .6) * size), (rng.uniform(0, 360), rng.uniform(0, 360), 0), size * rng.uniform(.6, 1.05))
            if n <= 5: s.place(puffs[n - 1], *spot)
            else: s.instance(puffs[n % 5], f"Steam{n}", *spot)

    ground = ["Moor", "HighlandPeakRock", "PeakSnow"]
    west = mountains(s, "WestValleyRidge", ground, (-38, -2.0, -12), 50, 56, 19, lambda x, z: max(hump(-6, -8, 22, 26, .8)(x, z), .62 * hump(9, 4, 15, 13, .55)(x, z)), seed=5, n=34, snow=2, meadow=.3, levels=2, broken=.9)
    east = mountains(s, "EastValleyRidge", ground, (39, -2.0, -14), 50, 56, 20, lambda x, z: max(hump(6, -10, 22, 24, .8)(x, z), .6 * hump(-9, 6, 15, 13, .55)(x, z)), seed=8, n=34, snow=2, meadow=.3, levels=2, broken=.9)
    mountains(s, "DistantGlacierPeak_L", ground, (-26, -2, -84), 100, 50, 36, lambda x, z: max(hump(0, 0, 30, 24, .9)(x, z), .6 * hump(-30, 0, 24, 20, .9)(x, z), .5 * hump(28, 3, 22, 20)(x, z)), seed=7, n=36, snow=.42, meadow=.1, levels=2)
    s.instance("DistantGlacierPeak_L", "DistantGlacierPeak_R", (46, -2, -92), (0, 170, 0), (1.2, .45, 1))
    s.mesh("ValleySpruce_L", spruce(7, 3, .2, 115, 8), ["PineBark", "Needles", "NeedleTips"], (0, -60, 0))
    s.mesh("ValleySpruce_R", spruce(7, 9, .23, 95, 7), ["PineBark", "Needles", "NeedleTips"], (0, -60, 0))
    n = 0
    for _ in range(3000):
        side = rng.choice((-1, 1))
        a, b = rng.uniform(-24, 24), rng.uniform(-26, 27)
        x, z = (-38 + a, -12 + b) if side < 0 else (39 + a, -14 + b)
        h = (west if side < 0 else east)(a, b) - 2.0
        if h < .6 or h > 13 or (abs(z - z0) < 3.6 and h > 5) or noise(x * .15, z * .15, 0, 4) < -.15: continue
        n += 1
        if n > 190: break
        spot = ((x, h - .7, z), (0, rng.uniform(0, 360), 0), rng.uniform(.45, .95))
        name = f"ValleySpruce_{'LR'[n % 2]}"
        s.place(name, *spot) if n < 3 else s.instance(name, f"Spruce{n}", *spot)

    s.tool("environment_set", preset="sunset", exposureStops=-.25, ambientIntensity=.3, hdriRotationDegrees=225, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="AlpineSunsetKey", kind="directional", position=[-16, 13, 24], target=[2, 8, -8], color=[1, .64, .34], intensity=5.2, castsShadows=True)
    s.tool("object_add_light", name="HeadlampBeamPoint", kind="point", position=[9.0, y + 3.2, z0], color=[1, .84, .44], intensity=4, range=6, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", anamorphicGlare=.12, vignetteIntensity=.18)
    s.tool("configure_atmosphere", fogDensity=.006, fogColor=[.5, .32, .28], fogHeightFalloff=.05, fogBaseHeight=0, fogStartDistance=30, fogMaxOpacity=.6)
    s.tool("object_add_camera", name="ViaductHeroCam", position=[17.5, 7.6, 12.5], target=[-1.6, 8.6, -8], focalLengthMM=27, setActive=True)
    s.camera, s.fstop = "ViaductHeroCam", 0
