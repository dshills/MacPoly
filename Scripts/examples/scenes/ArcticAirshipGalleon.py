"""A planked treasure galleon under full sail and a filigree airship cross an icy passage below the aurora."""
from .parts_space import *
from scenes.parts_landmark import night_sky

GEOMETRY = ["ArcticFjordSea", "GlacierBerg_L", "GlacierBerg_R", "GlacierFloe_FG", "RoyalAetherAirship", "PolarTreasureGalleon"]
BREADTH = curve([(0, .92), (.15, 1.18), (.45, 1.45), (.72, 1.24), (.90, .66), (1, .06)])
SHEER = curve([(0, 3.25), (.14, 2.95), (.28, 2.30), (.45, 1.75), (.65, 1.72), (.82, 2.15), (1, 2.45)])
SIDE = curve([(0, .04), (.15, .48), (.38, .92), (.58, 1.0), (.8, .90), (1, .84)])


def side(h, v):
    """The right side of the galleon: h climbs from keel to rail and v runs from stern to stem."""
    y = lerp(-.95, SHEER(v), h)
    z = lerp(-4.0, 3.75, v) + smoothstep(.7, 1, v) * (.85 * h ** 1.3 - .2)
    sharp = lerp(1, 2.0, smoothstep(.55, 1, v))
    return (BREADTH(v) * SIDE(h) ** sharp + .02, y, z)


def share(y, v): return clamp((y + .95) / (SHEER(v) + .95))


def hull_side():
    """Slots: 0 and 1 oak, 2 dark wale, 3 crimson, 4 gold, 5 black, 6 lit glass."""
    rng, m = random.Random(7), Mesh()
    m.grid([[side(i / 10, j / 20) for i in range(11)] for j in range(21)], slot=5, flip=True)
    n = 17
    inside = lambda v: (0, .8, lerp(-4, 3.75, v))
    for k in range(4, n):
        wale, paint = k in (9, 12), k in (13, 14)
        cuts = sorted({0, 1, *(clamp((i + rng.uniform(.2, .8)) / 7) for i in range(7))})
        m.join(plates(side, [k / n, (k + 1) / n], cuts, inside, .045 if wale else .022, .012, 1, 3, slot=lambda a, b: 2 if wale else 3 if paint else rng.randrange(2)))
    for h, r in ((9 / n, .022), (13 / n, .03), (15 / n, .03), (1.0, .05)):
        m.join(tube([add(side(h, i / 30), (.05, 0, 0)) for i in range(31)], r, 6), slot=2 if h == 1 or r < .03 else 4)
    for i in range(7):
        v = .20 + i * .098
        p, q = side(share(.98, v), v), side(share(.98, v + .02), v + .02)
        a = -atan2(q[0] - p[0], q[2] - p[2]) * -180 / pi - 90 + 180
        port = box(.36, .34, .05, .008)
        g = Mesh().join(port, (0, -.17, .035), slot=4).join(box(.28, .26, .05), (0, -.13, .045), slot=5).join(box(.35, .03, .32, .006), (0, .18, .19), (18, 0, 0), slot=3)
        gun = lathe([(0, 0), (.075, 0), (.07, .25), (.062, .42), (.08, .46), (.08, .52), (.045, .52), (.04, .40), (0, .40)], 14, 5, crease=40)
        m.join(g.join(gun, (0, -.02, -.1), (90, 0, 0)), p, (0, a, 0))
    # Quarter gallery with lit windows
    p = side(share(2.0, .07), .07)
    g = Mesh().join(box(.42, .10, 1.25, .02), (0, -.42, 0), slot=4).join(box(.34, .72, 1.15, .02), (0, -.32, 0), slot=3).join(box(.44, .08, 1.28, .02), (0, .40, 0), slot=4)
    g.join(lathe([(.02, -.95), (.10, -.80), (.20, -.55), (.24, -.42), (0, -.42)], 16, 4, crease=60), scale=(1, 1, 2.3)).join(kit.dome(.24, .3, 16, 6), (0, .48, 0), (0, 0, 0), (1, 1, 2.4), slot=2)
    for i in range(4):
        z = -.42 + i * .28
        g.join(box(.03, .46, .20, .004), (.165, -.18, z), slot=6)
        for dz in (-.115, 0, .115): g.join(kit.box(.03, .5, .022), (.185, -.2, z + dz), slot=4)
        for y in (-.06, .12): g.join(kit.box(.03, .016, .22), (.184, y, z), slot=4)
    m.join(g, (p[0] + .02, 2.02, p[2]))
    for i in range(22):
        v = .02 + .93 * i / 21
        q = side(1, v)
        m.join(kit.box(.05, .30, .05), (q[0], q[1], q[2]), slot=i % 2)
    m.join(tube([add(side(1, .02 + .93 * i / 20), (0, .32, 0)) for i in range(21)], .038, 6), slot=2)
    return m


def deck_parts():
    """Decks, cabins, bowsprit, stern and fittings. Slots as in hull_side."""
    m, rng = Mesh(), random.Random(3)
    def deck(v0, v1, y, boards=15):
        n = 7
        rows = [[lerp(v0, v1, j / n) for j in range(n + 1)]] * 1
        for i in range(boards):
            strip = []
            for t in (i / boards + .006, (i + 1) / boards - .006):
                strip.append([(lambda w, z: (w * (2 * t - 1) * .96, y, z))(side(share(y, v), v)[0], side(share(y, v), v)[2]) for v in rows[0]])
            m.grid(strip, slot=rng.randrange(2), smooth=False, flip=False)
    deck(.30, .80, 1.22); deck(.78, .985, 1.78); deck(.13, .32, 1.98); deck(.0, .15, 2.72)
    def wall(v, y0, y1, door):
        w, z = side(share(y0 + .2, v), v)[0] * .97, side(share(y0, v), v)[2]
        for i in range(12): m.join(box(w * 2 / 12 - .01, y1 - y0, .05, .006), (-w + (i + .5) * w / 6, y0, z), slot=i % 2)
        m.join(box(w * 2.04, .08, .16, .015), (0, y1 - .04, z), slot=4)
        for x in (-w * .62, w * .62) if door else ():
            m.join(box(.32, .36, .10, .01), (x, y0 + .24, z), slot=4).join(box(.25, .29, .11), (x, y0 + .275, z), slot=6).join(kit.box(.02, .3, .13), (x, y0 + .27, z), slot=4).join(kit.box(.26, .02, .13), (x, y0 + .41, z), slot=4)
        m.join(box(.36, y1 - y0 - .12, .10, .01), (0, y0, z), slot=2)
    wall(.32, 1.22, 1.98, True); wall(.15, 1.98, 2.72, True); wall(.79, 1.22, 1.78, False)
    # Transom
    w = side(1, 0)[0]
    for i in range(9):
        y = .55 + i * .30
        m.join(box(2 * side(share(y, 0), 0)[0], .29, .08, .01), (0, y, -4.02), slot=3 if i in (3, 7) else i % 2)
    m.join(box(1.7, .7, .1, .02), (0, 1.75, -4.08), slot=4)
    for i in range(6): m.join(box(.2, .5, .1, .01), (-.65 + i * .26, 1.85, -4.11), slot=6)
    for x in (-.7, 0, .7):
        top = 3.75 + (.25 if x == 0 else 0)
        m.join(tube([(x, 3.0, -4.0), (x, top - .2, -4.2)], .02, 6), slot=4).join(cylinder(.09, .05, 8, .13), (x, top - .2, -4.2), slot=4).join(cylinder(.115, .22, 8, .10), (x, top - .15, -4.2), slot=6).join(cylinder(.14, .10, 8, .02), (x, top + .07, -4.2), slot=4)
        for k in range(8): m.join(tube([(x + .125 * cos(tau * k / 8), top - .15, -4.2 + .125 * sin(tau * k / 8)), (x + .11 * cos(tau * k / 8), top + .07, -4.2 + .11 * sin(tau * k / 8))], .008, 4), slot=4)
    # Stem, beakhead and gilded figure
    m.join(tube([side(h, 1) for h in (i / 12 for i in range(13))], .10, 8), slot=2)
    for x in (-1, 1): m.join(bent([(x * .32, 1.75, 4.05), (x * .16, 1.55, 4.7), (0, 1.72, 5.15)], .045, .3, 6, 7), slot=4).join(bent([(x * .28, 1.30, 3.95), (x * .13, 1.18, 4.5), (0, 1.50, 5.0)], .04, .3, 6, 7), slot=2)
    m.join(lathe([(0, 0), (.07, .02), (.12, .18), (.10, .34), (.13, .50), (.08, .62), (0, .64)], 16, 4, crease=80), (0, 1.52, 5.10), (28, 0, 0)).join(sphere(.085, 14, 9), (0, 2.12, 5.44), slot=4)
    for x in (-1, 1): m.join(bent([(x * .08, 1.98, 5.33), (x * .24, 2.12, 5.12), (x * .30, 2.34, 4.80)], [.045, .045, .04, .035, .03, .025, .02, .018, .012][0], .15, 5, 6), slot=4)
    m.join(tube([(0, 1.95, 3.2), (0, 3.55, 6.65)], .10, 12), slot=2)
    for t in (.35, .55, .75): m.join(tube([mix((0, 1.95, 3.2), (0, 3.55, 6.65), t), mix((0, 1.95, 3.2), (0, 3.55, 6.65), t + .02)], .118, 12), slot=4)
    # Deck fittings
    for i, (x, z) in enumerate(((.55, .9), (-.5, .75), (.62, .45))):
        m.join(lathe([(0, 0), (.13, 0), (.165, .16), (.165, .24), (.13, .40), (0, .40)], 14, i % 2, crease=50), (x, 1.22, z)).join(torus(.158, .012, 16, 5), (x, 1.34, z), slot=5).join(torus(.158, .012, 16, 5), (x, 1.50, z), slot=5)
    m.join(box(.9, .10, .8, .015), (0, 1.22, .45), slot=2)
    for i in range(6): m.join(kit.box(.02, .02, .78), (-.375 + i * .15, 1.32, .45), slot=0).join(kit.box(.88, .02, .02), (0, 1.32, .08 + i * .148), slot=0)
    m.join(torus(.32, .025, 28, 6), (0, 2.42, -2.1), (90, 0, 0), slot=2).join(box(.12, .45, .12, .01), (0, 1.98, -2.0), slot=2)
    for k in range(4): m.join(tube([(.42 * cos(pi * k / 4), 2.42 + .42 * sin(pi * k / 4), -2.1), (-.42 * cos(pi * k / 4), 2.42 - .42 * sin(pi * k / 4), -2.1)], .012, 5), slot=2)
    return m


def staysail(a, b, c, belly=.25, n=9):
    """A three-cornered sail with corners a, b and c, that swells to its left."""
    m = Mesh()
    out = unit(cross(sub(b, a), sub(c, a)))
    ids = []
    for j in range(n + 1):
        row = []
        for i in range(n - j + 1):
            u, v = i / n, j / n
            w = 1 - u - v
            p = add(add(mul(a, w), mul(b, u)), mul(c, v))
            row.append(m.point(add(p, mul(out, belly * 27 * u * v * w * .6 + belly * 1.2 * sqrt(max(0, u * w)) * .5))))
        ids.append(row)
    for j in range(n):
        for i in range(n - j):
            m.face((ids[j][i], ids[j][i + 1], ids[j + 1][i]), 0, True)
            if i < n - j - 1: m.face((ids[j][i + 1], ids[j + 1][i + 1], ids[j + 1][i]), 0, True)
    for j in range(1, n, 2):
        m.join(tube([add(m.points[i], mul(out, .004)) for i in ids[j]], .007, 4), slot=1)
    for q, r in ((a, b), (b, c), (c, a)): m.join(tube([q, r], .014, 5), slot=1)
    return m


def galleon(s, at, rot):
    g = Group(s, at, rot)
    wood = ["GalleonDarkOak", "OakLight", "WaleBlack", "CrimsonPaint", "GalleonGiltGold", "IronBlack", "LanternPane"]
    g.mesh("PolarTreasureGalleon", hull_side(), wood)
    g.copy("PolarTreasureGalleon", "GalleonPortSide", scale=(-1, 1, 1))
    g.mesh("GalleonDecks", deck_parts(), wood)
    cloth = ["BacklitCanvasSails", "RopeHemp"]
    g.mesh("Sail1", sail(1, 1.12, .8, .20, 18, 12, 2, 6), cloth, (0, -20, 0))
    count = 1
    m, lines = Mesh(), Mesh()
    masts = ((2.05, 1.6, 7.7, 1.0), (-.35, 1.1, 8.7, 1.12), (-2.55, 1.9, 6.7, .74))
    for k, (z, foot, top, size) in enumerate(masts):
        rise = top - foot
        m.join(tube([(0, foot - .5, z), (0, foot + rise * .55, z - .04)], [.15 * size + .02, .10 * size + .02], 12)).join(tube([(0, foot + rise * .48, z + .13), (0, top, z + .05)], [.085 * size, .03], 10))
        for y in (.12, .2, .3): m.join(torus(.142 * size + .012, .014, 18, 5), (0, foot + rise * y, z - .01), slot=1)
        y = foot + rise * .50
        m.join(cylinder(.20, .10, 20, .40), (0, y - .10, z + .04)).join(cylinder(.42, .04, 24, bevel=.01), (0, y, z + .04))
        for i in range(12):
            a = tau * i / 12
            m.join(tube([(.38 * cos(a), y, z + .04 + .38 * sin(a)), (.42 * cos(a), y + .30, z + .04 + .42 * sin(a))], .014, 4))
        m.join(torus(.425, .02, 24, 5), (0, y + .30, z + .04)).join(sphere(.055, 10, 7), (0, top + .03, z + .05), slot=2)
        yards = [(.47, 3.5, 1.55), (.76, 2.65, 1.45), (.95, 1.75, .95)] if k < 2 else [(.76, 2.3, 1.15), (.95, 1.5, .85)]
        turned = (0, 9, 0)
        for t, wide, drop in yards:
            wide, drop = wide * size, drop * size if k else drop
            if t == .47: drop = rise * .47 - .75
            elif t == .76: drop = rise * .235
            else: drop = rise * .165
            yy, zz = foot + rise * t, z + .22
            m.join(tube([rotate((x * wide * .56, 0, 0), turned)[:1] + (yy,) + (zz + rotate((x * wide * .56, 0, 0), turned)[2],) for x in (-1, -.5, 0, .5, 1)], [.022, .045, .058, .045, .022], 8))
            count += 1
            p, dims = (0, yy - .03, zz + .03), (wide, drop / .8, wide * .62)
            if count == 2: g.s.place("Sail1", *g.world(p, turned, dims))
            else: g.copy("Sail1", f"Sail{count - 1}", p, turned, dims)
            for x in (-1, 1):
                q = rotate((x * wide * .55, 0, 0), turned)
                lines.join(tube([(q[0], yy, zz + q[2]), (0, min(top, yy + rise * .14), z + .06)], .007, 4))
                foot_ = rotate((x * wide * .56, 0, .1), turned)
                lines.join(tube([(foot_[0], yy - drop, zz + foot_[2]), (x * .9, foot + .4, z - .7 if t < .5 else z + .1)], .007, 4))
        v = (z + 4) / 7.75
        rail = side(1, clamp(v))
        shroud = ratlines((rail[0] + .08, rail[1] + .1, z + .32), (rail[0] + .08, rail[1] + .1, z - .85), (.12, y - .06, z), 15, .011, 5)
        lines.join(shroud).join(shroud, scale=(-1, 1, 1))
        upper = ratlines((.36, y + .02, z + .20), (.36, y + .02, z - .14), (.04, foot + rise * .93, z + .05), 10, .008, 3)
        lines.join(upper).join(upper, scale=(-1, 1, 1))
        for x in (-1, 1): lines.join(tube([(x * (rail[0] + .05), rail[1], z - 1.2), (0, top - .2, z + .05)], .009, 4))
    for a, b in (((0, 3.5, 6.5), (0, 7.5, 2.1)), ((0, 2.95, 5.4), (0, 4.6, 2.05)), ((0, 2.1, 2.2), (0, 5.0, -.3)), ((0, 4.7, 2.1), (0, 8.5, -.3)), ((0, 5.0, -.3), (0, 6.5, -2.5)), ((0, 3.3, -4.0), (0, 6.5, -2.55))):
        lines.join(tube([a, b], .013, 4))
    g.mesh("GalleonMasts", m, ["MastPine", "RopeHemp", "GalleonGiltGold"])
    g.mesh("GalleonRigging", lines, "RopeHemp")
    g.mesh("JibOuter", staysail((0, 3.45, 6.35), (.10, 3.5, 3.3), (0, 6.9, 2.45)), cloth)
    g.mesh("JibInner", staysail((0, 2.95, 5.35), (.12, 2.6, 2.75), (0, 5.4, 2.35)), cloth)
    g.mesh("Spanker", staysail((0, 3.35, -2.75), (.15, 3.45, -4.6), (0, 5.6, -2.75), .2), cloth)
    flag = Mesh()
    flag.grid([[(.07 * sin(6 * t) * t, .16 * (1 - t * .85) * e, -1.15 * t) for t in (i / 16 for i in range(17))] for e in (-1, 1)])
    for i, (z, top) in enumerate(((2.1, 7.62), (-.3, 8.62), (-2.5, 6.62))):
        if i: g.copy("Pennant1", f"Pennant{i + 1}", (0, top, z), (0, 188, 0), 1.0)
        else: g.mesh("Pennant1", flag, "PennantRed", (0, top, z), (0, 188, 0))


def airship(s, at, rot):
    g = Group(s, at, rot)
    line = curve([(-5.4, .05), (-5.0, .42), (-4.0, 1.05), (-2.4, 1.72), (-.4, 2.05), (1.6, 2.02), (3.4, 1.62), (4.6, .98), (5.2, .46), (5.4, .06)])
    f = lambda u, v: (lambda z: (line(z) * cos(tau * u), line(z) * sin(tau * u), z))(-5.4 + 10.8 * (.5 - .5 * cos(pi * v)))
    m = seamed(f, 32, 22, [i / 16 for i in range(16)], [], .05, -.03, groove=1, slot=lambda u, v: 0)
    for z in (-3.6, -1.8, 0, 1.8, 3.6): m.join(torus(line(z) + .02, .045, 56, 4).bend(lambda x, y, zz: (x, -zz, y)), (0, 0, z), slot=1)
    m.join(lathe([(.62, 4.98), (.44, 5.24), (.14, 5.42), (.10, 5.62), (0, 5.66)], 24, 1, crease=80).bend(lambda x, y, z: (x, -z, y)))
    g.mesh("RoyalAetherAirship", m, ["CrimsonGoldFiligree", "BurnishedAirshipBrass"])
    fin = seamed(wing((.65, 0, .95, -.95), (2.15, 0, -.35, -1.25), .10), 24, 8, [chord_u(.62)], [.25, .5, .75], .02, -.012, slot=lambda u, v: 1 if v > .9 else 0, groove=1)
    for i in range(4):
        if i: g.copy("AirshipFin1", f"AirshipFin{i + 1}", (0, 0, -3.95), (0, 0, 90 * i))
        else: g.mesh("AirshipFin1", fin, ["CrimsonGoldFiligree", "BurnishedAirshipBrass"], (0, 0, -3.95))
    # Gondola
    hull = body([(-2.3, .16, .10, .22, -2.86, 2.6), (-1.7, .46, .12, .46, -2.86, 2.8), (0, .60, .12, .58, -2.86, 3), (1.5, .50, .12, .50, -2.86, 2.8), (2.3, .10, .10, .30, -2.80, 2.2)])
    m = seamed(hull, 28, 16, [.56, .62, .68, .82, .88, .94], [], .012, .012, slot=lambda u, v: 0)
    cabin = Mesh().join(box(.94, .62, 2.6, .05), (0, -2.76, -.05), slot=1).join(box(1.10, .08, 2.8, .03), (0, -2.14, -.05), slot=2)
    for x in (-1, 1):
        for i in range(6):
            z = -1.10 + i * .42
            cabin.join(box(.03, .34, .28, .01), (x * .475, -2.62, z), slot=3)
            for dz in (-.15, 0, .15): cabin.join(kit.box(.035, .38, .022), (x * .488, -2.64, z + dz), slot=2)
            cabin.join(kit.box(.035, .02, .30), (x * .488, -2.46, z), slot=2).join(arch(.30, .20, .025, .04, 6).bend(lambda a, b, c: (c, b, -a)), (x * .485, -2.42, z), slot=2)
        rail = [add(hull(u_, v), (0, .10, 0)) for u_, v in (((0 if x > 0 else .5), .04 + .92 * i / 18) for i in range(19))]
        cabin.join(tube([add(p, (0, .24, 0)) for p in rail], .018, 5), slot=2)
        for p in rail[::1]: cabin.join(tube([add(p, (0, -.12, 0)), add(p, (0, .24, 0))], .010, 4), slot=2)
        # Engines on outriggers
        for z in (-1.15,):
            cabin.join(beam((x * .5, -2.95, z), (x * 1.42, -2.72, z), .06, .10, .01), slot=2).join(tube([(x * .5, -2.45, z), (x * 1.42, -2.62, z)], .018, 6), slot=2)
            cabin.join(lathe([(0, -.55), (.10, -.52), (.20, -.35), (.23, -.05), (.23, .20), (.18, .36), (.08, .44), (0, .46)], 24, 2, crease=70).bend(lambda a, b, c: (a, -c, b)), (x * 1.5, -2.66, z))
            for k in range(3): cabin.join(torus(.232, .014, 24, 5).bend(lambda a, b, c: (a, -c, b)), (x * 1.5, -2.66, z - .05 + k * .1), slot=1)
            for k in range(3):
                blade = box(.13, .66, .018, .006).bend(lambda a, b, c: (a * (1 - .3 * b) * cos(.5) - c * sin(.5), b, a * sin(.5) + c))
                cabin.join(blade, (x * 1.5, -2.66, z - .60), (0, 0, 120 * k + 20), slot=1)
            cabin.join(sphere(.07, 12, 8), (x * 1.5, -2.66, z - .61), slot=2)
    for z in (-1.9, -.9, .1, 1.1, 1.9):
        for x in (-1, 1): cabin.join(tube([(x * .52 * (1 - abs(z) * .14), -2.66, z), (x * line(z) * .72, -line(z) * .70, z * 1.25)], .012, 4), slot=2)
    cabin.join(tube([(0, -2.72, 2.2), (0, -2.40, 2.55)], .02, 6), slot=2).join(sphere(.10, 14, 9), (0, -2.36, 2.62), slot=3).join(torus(.10, .012, 20, 5), (0, -2.36, 2.62), slot=2)
    cabin.join(cylinder(.07, .5, 14), (.2, -2.06, -.9), slot=1).join(torus(.075, .016, 16, 5), (.2, -1.58, -.9), slot=2)
    g.mesh("AirshipGondola", m.join(cabin), ["GalleonDarkOak", "WaleBlack", "BurnishedAirshipBrass", "LanternPane"])


def build(s):
    s.base(drop=GEOMETRY, change={
        "ArcticRippledSea": {"surfacePattern": "none", "roughness": .06, "baseColor": [.006, .022, .034, 1]},
        "GlacialCrackedIce": {"baseColor": [.52, .76, .86, 1], "roughness": .30, "patternScale": .34, "iridescence": 0, "clearcoat": .4, "subsurface": .3},
        "CrimsonGoldFiligree": {"patternScale": 1.0, "roughness": .36, "metallic": .25, "clearcoat": .3, "baseColor": [.34, .02, .035, 1]},
        "BurnishedAirshipBrass": {"surfacePattern": "none", "baseColor": [.83, .55, .20, 1], "roughness": .28},
        "GalleonDarkOak": {"patternScale": 4.0, "baseColor": [.15, .07, .032, 1], "roughness": .5, "clearcoat": .1},
        "BacklitCanvasSails": {"doubleSided": True, "baseColor": [.82, .72, .54, 1], "subsurface": .2},
        "GalleonGiltGold": {"emissive": [0, 0, 0], "roughness": .3, "baseColor": [.90, .60, .20, 1]},
        "WarmMoonFrontFill": {"position": [12, 13, 14], "intensity": 3.8}, "AuroraEmeraldKey": {"intensity": 2.6},
        "AirshipCabinGlowLight": {"intensity": 12}, "GalleonLanternGlow": {"position": [6.4, 4.2, -5.2], "intensity": 12}, "GlacierSubsurfaceGlow": {"intensity": 9}})
    night_sky(s, 3)
    for name, c, rough, metal in (("OakLight", (.26, .135, .06), .55, 0), ("WaleBlack", (.045, .03, .022), .5, 0), ("CrimsonPaint", (.30, .022, .025), .45, 0), ("IronBlack", (.02, .02, .022), .5, .6),
                                  ("MastPine", (.33, .19, .09), .55, 0), ("RopeHemp", (.24, .17, .095), .9, 0), ("SnowDrift", (.78, .84, .90), .7, 0), ("BlueIceDeep", (.13, .40, .52), .18, 0), ("CoastRock", (.07, .08, .10), .9, 0)):
        s.material(name, c, rough, metal)
    s.material("PennantRed", (.55, .03, .03), .7, doubleSided=True)
    s.material("LanternPane", (1, .72, .34), .3, emissive=[2.4, 1.35, .45])

    s.mesh("ArcticFjordSea", fan(swell(.10, 1.9, 6), 9, -190, 16, 175, 44, 56, 2.4), "ArcticRippledSea")
    s.modifier("ArcticFjordSea", "subdivide", levels=2)
    ice = [(1, lambda h, steep, k: min(.40 + .2 * k - steep, h - .16)), (2, lambda h, steep, k: .07 + .02 * k - h)]
    tall = [(-1.2, 1.06), (0, 1.0), (.25, .94), (.35, 1.0), (1.0, .96), (1.7, .92), (2.0, .78), (2.6, .74), (3.4, .69), (3.65, .50), (4.3, .46), (5.0, .41), (5.5, .30), (5.9, .16)]
    slab = [(-.7, 1.05), (0, 1.0), (.10, .93), (.18, 1.0), (.45, .97), (.72, .93), (.80, .86)]
    names = ["GlacialCrackedIce", "SnowDrift", "BlueIceDeep"]
    s.mesh("GlacierBerg_L", crag([(y, r * 4.6) for y, r in tall], 17, 60, .85, (1.1, .9), .22, ice, 2.0), names, (-10.2, 0, -8.6), (0, 30, 0), (1, 1.05, 1))
    s.mesh("GlacierBerg_R", crag([(y, r * 5.0) for y, r in tall], 29, 60, .85, (1.2, .9), .20, ice, 1.8), names, (13.2, 0, -14.5), (0, 0, 0), (1, 1.2, 1))
    s.mesh("GlacierFloe_FG", crag([(y, r * 1.9) for y, r in slab], 5, 56, .32, (1.3, 1), .04, ice, 2.4), names, (-5.6, -.12, 2.3), (0, 20, 0))
    for name, power in (("GlacierBerg_L", .30), ("GlacierBerg_R", .32), ("GlacierFloe_FG", .05)):
        s.modifier(name, "subdivide", levels=2 if name != "GlacierFloe_FG" else 1)
        s.modifier(name, "displace", strength=power, noiseScale=1.1, octaves=6)
    rng = random.Random(14)
    spots = [(-3.0, 4.0, .30), (-7.6, .2, .55), (-2.5, 1.2, .22), (2.4, 4.6, .28), (5.6, 2.6, .42), (-3.9, -1.2, .26), (-6.6, -4.4, .5), (8.0, -2.4, .7), (-1.2, 5.6, .16), (4.0, 5.0, .14), (-4.4, 5.0, .2)]
    spots += [(rng.uniform(-1, 1) * (8 + d), -d * 1.2, rng.uniform(.5, 1.5)) for d in (rng.uniform(10, 45) for _ in range(20))]
    for i, (x, z, k) in enumerate(spots): s.instance("GlacierFloe_FG", f"IceFloe{i + 1}", (x, -.10 * k, z), (0, rng.uniform(0, 360), 0), (k, max(.45, k), k * rng.uniform(.7, 1.1)))
    for i, (x, z, k, a) in enumerate(((-34, -52, 1.6, 80), (30, -70, 1.9, 200), (4, -80, 1.1, 130))): s.instance("GlacierBerg_R" if i % 2 else "GlacierBerg_L", f"FarBerg{i + 1}", (x, 0, z), (0, a, 0), k)
    s.mesh("FjordCoast", mountain(150, 46, 24, 9, 40, 1.1, .3), ["CoastRock", "CoastRock", "SnowDrift"], (-10, -2.5, -135))
    s.modifier("FjordCoast", "subdivide", levels=2)
    s.modifier("FjordCoast", "displace", strength=1.2, noiseScale=.16, octaves=6)

    galleon(s, (2.75, -.02, -3.4), (0, -58, 2.0))
    airship(s, (-6.6, 8.1, -8.6), (-4, 62, -4))
    s.tool("configure_post_process", anamorphicGlare=.08, filmGrain=0, chromaticAberration=.02, vignetteIntensity=.2)
    s.fstop = 0.0
