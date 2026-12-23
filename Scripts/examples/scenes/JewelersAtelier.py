from scenes.parts_product import *

TOP = .30


def solid(m, corners, inside, slot=0):
    """Add a flat face and turn it so that it looks away from a point inside."""
    ids = [m.point(p) for p in corners]
    m.face(ids, slot)
    middle = mul(tuple(map(sum, zip(*corners))), 1 / len(corners))
    if dot(m.normal(m.faces[-1]), sub(middle, inside)) < 0:
        m.faces[-1] = m.faces[-1][::-1]


def brilliant(radius, table=.56, crown=.31, pavilion=.86, girdle=.03):
    """A round brilliant with all 57 facets. The girdle is at Y = 0."""
    m = Mesh()
    def at(r, k, y): return (radius * r * cos(tau * k / 16), radius * y, radius * r * sin(tau * k / 16))
    g = girdle / 2
    half = cos(tau / 16)
    star, low = .795, .24
    def up(k): return at(star, k, g + crown * (1 - star * half) / (1 - table))
    def down(k): return at(low, k, -g - pavilion * (1 - low * half))
    solid(m, [at(table, 2 * k, g + crown) for k in range(8)], (0, 0, 0))
    for k in range(0, 16, 2):
        t, nxt = at(table, k, g + crown), at(table, k + 2, g + crown)
        solid(m, [t, nxt, up(k + 1)], (0, 0, 0))
        solid(m, [t, up(k - 1), at(1, k, g), up(k + 1)], (0, 0, 0))
        solid(m, [up(k + 1), at(1, k, g), at(1, k + 1, g)], (0, 0, 0))
        solid(m, [up(k + 1), at(1, k + 1, g), at(1, k + 2, g)], (0, 0, 0))
        solid(m, [(0, -radius * (g + pavilion), 0), down(k - 1), at(1, k, -g), down(k + 1)], (0, 0, 0))
        solid(m, [down(k + 1), at(1, k, -g), at(1, k + 1, -g)], (0, 0, 0))
        solid(m, [down(k + 1), at(1, k + 1, -g), at(1, k + 2, -g)], (0, 0, 0))
    for k in range(16):
        solid(m, [at(1, k, -g), at(1, k + 1, -g), at(1, k + 1, g), at(1, k, g)], (0, 0, 0))
    return m


def step_cut(width, depth, corner=.24):
    """An emerald cut with three steps above and below the girdle, which is at Y = 0."""
    m, w, d = Mesh(), width / 2, depth / 2
    def ring(inset, y):
        a, b = w - inset, d - inset
        c = min(b * .8, corner * d * 2 * (1 - inset / d * .55))
        return [(a, y, -b + c), (a, y, b - c), (a - c, y, b), (-a + c, y, b), (-a, y, b - c), (-a, y, -b + c), (-a + c, y, -b), (a - c, y, -b)]
    levels = [(d * .94, -d * 1.12), (d * .66, -d * .92), (d * .32, -d * .55), (0, -d * .04), (0, d * .04), (d * .12, d * .17), (d * .26, d * .29), (d * .42, d * .37)]
    rings = [ring(*q) for q in levels]
    for a, b in zip(rings, rings[1:]):
        for i in range(8):
            j = (i + 1) % 8
            solid(m, [a[i], a[j], b[j], b[i]], (0, 0, 0))
    solid(m, rings[0], (0, 0, 0))
    solid(m, rings[-1], (0, 0, 0))
    return m


def shank(radius):
    """A ring that stands in the XY plane, with shoulders that narrow toward the stone."""
    rows = []
    n = 96
    for i in range(n):
        a = tau * i / n
        near = max(0.0, sin(a)) ** 3
        w, t = lerp(.062, .040, near), lerp(.030, .034, near)
        row = []
        for k in range(16):
            q = tau * k / 16
            r = radius + t * (cos(q) if cos(q) > 0 else cos(q) * .6)
            row.append((r * cos(a), r * sin(a), w * sin(q)))
        rows.append(row)
    rows.append(rows[0])
    m = Mesh()
    m.grid(rows, True)
    return m


def head(stone, height):
    """Six claws and two rails. The stone's girdle is at Y = height."""
    m = Mesh()
    for k in range(6):
        a = tau * (k + .5) / 6
        def at(r, y): return (r * cos(a), y, r * sin(a))
        path = spline([at(.045, 0), at(stone * .52, height * .42), at(stone * .96, height * .92), at(stone * 1.035, height + stone * .06), at(stone * .97, height + stone * .20), at(stone * .86, height + stone * .245)], 4)
        m.join(tube(path, [.019 - .004 * abs(i / (len(path) - 1) - .3) for i in range(len(path) - 2)] + [.017, .010], 10))
    m.join(torus(stone * .55, .012, 48, 10), (0, height * .45, 0)).join(torus(stone * .84, .012, 48, 10), (0, height * .78, 0))
    return m.join(cylinder(.06, .03, 24, bevel=.008), (0, -.015, 0))


def geodesic(radius, levels=1):
    """Triangles of a half sphere made from an icosahedron, with their shared edges."""
    g = (1 + sqrt(5)) / 2
    p = [unit(q) for q in ((-1, g, 0), (1, g, 0), (-1, -g, 0), (1, -g, 0), (0, -1, g), (0, 1, g), (0, -1, -g), (0, 1, -g), (g, 0, -1), (g, 0, 1), (-g, 0, -1), (-g, 0, 1))]
    tilt = atan2(p[0][0], p[0][1]) * 180 / pi
    p = [rotate(q, (0, 0, tilt)) for q in p]
    faces = [(0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11), (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8),
             (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9), (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1)]
    tri = [tuple(p[i] for i in f) for f in faces]
    for _ in range(levels):
        tri = [t for a, b, c in tri for ab, bc, ca in [(unit(mix(a, b, .5)), unit(mix(b, c, .5)), unit(mix(c, a, .5)))]
               for t in ((a, ab, ca), (ab, b, bc), (ca, bc, c), (ab, bc, ca))]
    tri = [t for t in tri if sum(q[1] for q in t) > .02]
    flat = lambda q: unit((q[0], 0, q[2])) if q[1] < .16 else q
    return [tuple(mul(flat(q), radius) for q in t) for t in tri]


def cloche(radius):
    """Slots: 0 glass, 1 gold."""
    m, edges = Mesh(), {}
    for t in geodesic(radius):
        solid(m, t, (0, 0, 0))
        solid(m, [mul(q, .975) for q in t], (0, 0, 0))
        m.faces[-1] = m.faces[-1][::-1]
        for a, b in ((t[0], t[1]), (t[1], t[2]), (t[2], t[0])):
            edges[tuple(sorted((tuple(round(x, 4) for x in a), tuple(round(x, 4) for x in b))))] = (a, b)
    joints = {}
    for a, b in edges.values():
        m.join(tube([mul(a, 1.0), mul(b, 1.0)], .0075, 8, 1, caps=False))
        for q in (a, b): joints[tuple(round(x, 3) for x in q)] = q
    for q in joints.values():
        m.join(sphere(.0135, 12, 8, 1), q)
    m.join(lathe(turned([(.0, 0), (.045, 0)], [(.045, 0), (.046, .008), (.03, .016), (.014, .03), (.018, .045), (.036, .062), (.038, .082), (.02, .1), (0, .104)]), 32, 1), (0, radius * .985, 0))
    return m.join(lathe([(radius * .95, 0), (radius * 1.05, 0), (radius * 1.055, .012), (radius * 1.03, .026), (radius * .97, .028), (radius * .95, .02)], 72, 1))


def pointed(half, spring, rise, n=26):
    """One gothic outline from the right foot over the point to the left foot."""
    r = (half ** 2 + rise ** 2) / (2 * half)
    side = [(half, 0), (half, spring * .5), (half, spring)]
    top = acos((r - half) / r)
    side += [(half - r + r * cos(top * i / n), spring + r * sin(top * i / n)) for i in range(1, n + 1)]
    return side + [(-x, y) for x, y in reversed(side[:-1])]


def gothic_arch():
    """A moulded marble arch in three receding orders, on slender columns."""
    m = Mesh()
    for half, thick, z, deep, bead in ((1.05, .20, 0, .34, .035), (.96, .10, -.03, .24, .026), (.89, .08, -.06, .16, .02)):
        inner, outer = pointed(half, 1.1, half * 1.32), pointed(half + thick, 1.1, (half + thick) * 1.32)
        def wall(a, b, za, zb):
            m.grid([[(*p, za) for p in a], [(*p, zb) for p in b]], flip=True)
        front, back = z + deep / 2, z - deep / 2
        c = .014
        mid_in, mid_out = pointed(half + c, 1.1, (half + c) * 1.32), pointed(half + thick - c, 1.1, (half + thick - c) * 1.32)
        wall(mid_out, mid_in, front, front)
        wall(outer, mid_out, front - c, front)
        wall(mid_in, inner, front, front - c)
        wall(outer, outer, back, front - c)
        wall(inner, inner, front - c, back)
        m.join(tube([(*p, front) for p in pointed(half + thick * .5, 1.1, (half + thick * .5) * 1.32)], bead * .62, 10))
    for x in (-1, 1):
        m.join(lathe(turned([(.0, 0), (.13, 0)], [(.13, 0), (.13, .05)], [(.12, .05), (.125, .075), (.10, .10), (.085, .12)], [(.085, .12), (.062, .15), (.058, .55), (.055, .94)],
                            [(.055, .94), (.075, .955), (.06, .97)], [(.06, .97), (.07, 1.03), (.115, 1.09)], [(.115, 1.09), (.12, 1.09), (.12, 1.13)], [(.12, 1.13), (0, 1.13)]), 40), (x * .985, 0, .2))
        m.join(box(.52, .09, .52, .015, 2), (x * 1.12, -.0, .03))
    return m


def build(s):
    """A diamond solitaire on a velvet plinth, with a sapphire, a ruby and an emerald under a geodesic glass cloche."""
    s.tool("scene_new", template="empty", name="JewelersAtelier")
    s.material("RoyalVelvet", (.018, .035, .11), .92, sheenColor=[.07, .12, .30], sheenRoughness=.38)
    s.material("RoseGold18k", (.94, .57, .38), .13, 1.0)
    s.material("YellowGold", (.96, .70, .32), .16, 1.0)
    s.material("Platinum950", (.85, .86, .89), .09, 1.0)
    s.material("BrilliantDiamond", (1, 1, 1), .0, transmission=1.0, ior=2.417, dispersion=.3)
    s.material("RoyalSapphire", (.012, .06, .80), .0, transmission=1.0, ior=1.5)
    s.material("PigeonBloodRuby", (.58, .0, .008), .0, transmission=.955, ior=1.6)
    s.material("EmeraldCutGreen", (.004, .46, .12), .0, transmission=.95, ior=1.58)
    s.material("CrystalClocheGlass", (.98, .99, 1), .0, transmission=1.0, ior=1.2)
    s.material("IvoryMarble", (.70, .66, .59), .3, clearcoat=.3, clearcoatRoughness=.1, surfacePattern="marble", patternScale=2.6)
    s.material("EbonyBase", (.02, .017, .016), .2, clearcoat=1.0, clearcoatRoughness=.05)
    s.material("BenchLeather", (.045, .032, .03), .5)
    s.material("NightCurtain", (.035, .045, .10), .85, sheenColor=[.12, .16, .34], sheenRoughness=.5)
    s.material("WarmSparkle", (1, .8, .5), .5, emissive=[7, 4.2, 1.5])

    s.mesh("Bench", backdrop(16, 12, 6, 1.5), "BenchLeather", (0, -.22, 0))
    folds = Mesh()
    folds.grid([[(x, y, .16 * sin(x * 7.5 + .8 * sin(x * 1.7)) * (1 - .25 * y / 4) + .05 * sin(x * 19 + y)) for x in (-4 + 8 * i / 200 for i in range(201))] for y in (0, .7, 1.5, 2.5, 4)])
    s.mesh("AtelierCurtain", folds, "NightCurtain", (0, -.22, -3.3))

    # Plinth.
    s.mesh("VelvetPlinth", lathe([(1.30, .22), (1.355, .245), (1.36, .27), (1.33, .295), (1.28, TOP), (.6, TOP), (0, TOP)], 96), "RoyalVelvet")
    s.mesh("PlinthBase", lathe(turned([(0, -.22), (1.5, -.22)], [(1.5, -.22), (1.52, -.2), (1.52, -.12), (1.49, -.09)], [(1.49, -.09), (1.43, -.05), (1.39, .03), (1.38, .12)], [(1.38, .12), (1.40, .135), (1.40, .2), (1.38, .22)], [(1.38, .22), (1.2, .22)]), 128), "EbonyBase")
    s.mesh("PlinthGoldTrim", torus(1.395, .017, 128, 12).join(torus(1.395, .011, 128, 8), (0, -.075, 0)).join(torus(1.485, .012, 128, 8), (0, -.255, 0)), "RoseGold18k", (0, .212, 0))
    beads = Mesh()
    for i in range(12):
        a = tau * (i + .5) / 144
        beads.join(sphere(.0215, 12, 8), (1.402 * cos(a), .1745, 1.402 * sin(a)))
    s.mesh("TrimBeads", beads, "RoseGold18k")
    for i in range(1, 12):
        s.instance("TrimBeads", f"TrimBeads{i + 1}", rot=(0, 30 * i, 0))

    # The solitaire, held in a split cushion.
    pillow = Mesh()
    for z in (-1, 1):
        pillow.join(box(.86, .21, .36, .10, 8), (0, TOP - .01, z * .185))
    s.mesh("RingCushion", pillow, "RoyalVelvet", (0, 0, .05), (0, 12, 0))
    centre, stone = TOP + .21 + .23, .265
    s.mesh("GoldRingBand", shank(.33), "RoseGold18k", (0, centre, .05), (0, 12, 0))
    lift = .31
    s.mesh("RingHead", head(stone, lift), "Platinum950", (0, centre + .345, .05), (0, 12, 0))
    s.mesh("HeroBrilliantDiamond", brilliant(stone), "BrilliantDiamond", (0, centre + .345 + lift, .05), (0, 21, 0))
    s.mesh("PaveDiamond", brilliant(.0235), "BrilliantDiamond", (0, 0, 0))
    grains = Mesh()
    n = 0
    for side in (-1, 1):
        for k in range(9):
            a = pi / 2 + side * (.27 + k * .138)
            r = .33 + .034
            p = add((0, centre, .05), rotate((r * cos(a), r * sin(a), 0), (0, 12, 0)))
            turn = turns((0, 0, a * 180 / pi - 90), (0, 12, 0))
            if n == 0: s.place("PaveDiamond", p, turn)
            else: s.instance("PaveDiamond", f"PaveDiamond{n + 1}", p, turn)
            n += 1
            for q in (-.069, .069):
                for z in (-.021, .021):
                    b = a + side * q
                    grains.join(sphere(.0068, 8, 5), ((r + .001) * cos(b), (r + .001) * sin(b), z))
    s.mesh("PaveGrains", grains, "RoseGold18k", (0, centre, .05), (0, 12, 0))

    # Companion stones. Each rests on its pavilion.
    s.mesh("RoyalSapphireGem", brilliant(.2, .6, .30, .78), "RoyalSapphire", (-.70, TOP + .158, .60), (39, 24, 0), (1.25, 1, 1))
    s.mesh("CrimsonRubyGem", brilliant(.2, .58, .32, .80), "PigeonBloodRuby", (.72, TOP + .160, .56), (40, -28, 0))
    s.mesh("EmeraldStepGem", step_cut(.36, .26), "EmeraldCutGreen", (-.80, TOP + .235, -.34), (30, 28, 0))
    stand = lathe(turned([(0, 0), (.13, 0)], [(.13, 0), (.135, .012), (.09, .026), (.03, .04), (.022, .07)], [(.022, .07), (0, .07)]), 40)
    for k in range(4):
        a = tau * (k + .5) / 4
        stand.join(tube(spline([(0, .06, 0), (.06 * cos(a), .08, .05 * sin(a)), (.125 * cos(a), .16, .10 * sin(a)), (.15 * cos(a), .225, .115 * sin(a))], 4), [.009] * 12 + [.005], 8))
    s.mesh("EmeraldStand", stand, "YellowGold", (-.80, TOP, -.34), (0, 28, 0))
    s.mesh("CrystalCloche", cloche(.40), ["CrystalClocheGlass", "YellowGold"], (-.80, TOP, -.34), (0, 9, 0))
    s.mesh("LooseDiamond", brilliant(.05), "BrilliantDiamond", (.30, TOP + .04, .86), (41, 10, 0))
    rng = random.Random(5)
    for i, (x, z, k) in enumerate(((.42, .93, .8), (.21, .97, .65), (.37, 1.03, .55), (-.18, .92, .7), (-.28, 1.0, .5), (1.02, .16, .8), (.93, .06, .6), (.52, .82, .5)), 2):
        s.instance("LooseDiamond", f"LooseDiamond{i}", (x, TOP + .04 * k, z), (41, rng.uniform(0, 360), 0), k)

    # A folding loupe and tweezers.
    loupe = Mesh().join(lathe([(.125, 0), (.15, 0), (.155, .012), (.155, .078), (.15, .09), (.125, .09), (.121, .08), (.121, .01), (.125, 0)], 64))
    loupe.join(lathe([(0, .012), (.121, .012), (.121, .05), (.09, .062), (.05, .07), (0, .073)], 48, 1, crease=50))
    loupe.join(cylinder(.022, .1, 24, bevel=.004), (.17, -.004, 0))
    cover = plate(arm([(.17, 0), (.30, 0), (.42, 0), (.52, 0)], [.03, .135, .135, .04], 8), .007, .002)
    loupe.join(cover, (0, -.004, 0)).join(cover, (0, .087, 0))
    loupe.join(lettering("10X", .075, .13, .003), (.34, .094, 0), slot=2)
    s.mesh("JewelersLoupe", loupe, ["YellowGold", "CrystalClocheGlass", "EbonyBase"], (.62, TOP + .006, -.44), (0, -24, 0))

    s.mesh("AtelierGothicArch", gothic_arch(), "IvoryMarble", (0, -.13, -1.95))
    for i, (x, y, z) in enumerate(((-.62, 1.30, -2.75), (.60, 1.62, -2.8), (.12, 1.98, -2.85), (.78, .95, -2.8), (-.28, .86, -2.85), (-.95, 1.75, -2.85), (.33, 1.20, -2.8)), 1):
        if i == 1: s.mesh("BokehGold1", sphere(.034, 20, 10), "WarmSparkle", (x, y, z))
        else: s.instance("BokehGold1", f"BokehGold{i}", (x, y, z), scale=.7 + .1 * (i % 4))
    wires = Mesh()
    for x, y, z in ((-.62, 1.30, -2.75), (.60, 1.62, -2.8), (.12, 1.98, -2.85), (.78, .95, -2.8), (-.28, .86, -2.85), (-.95, 1.75, -2.85), (.33, 1.20, -2.8)):
        wires.join(cylinder(.003, 4 - y, 6), (x, y, z))
    s.mesh("LampWires", wires, "YellowGold")

    s.tool("environment_set", preset="studio", backgroundColor=[.012, .014, .025], exposureStops=0.0, ambientIntensity=.22, hdriVisibleInBackground=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx")
    light(s, "KeySoftbox", (2.4, 3.6, 2.4), (0, .6, 0), (1.1, 1.1), (1, .93, .84), 24)
    light(s, "SparkleStripA", (-1.6, 3.4, 1.6), (0, .8, 0), (.25, 1.6), (.8, .9, 1), 34)
    light(s, "SparkleStripB", (.6, 3.8, -1.2), (0, .8, 0), (1.6, .3), (1, 1, 1), 34)
    light(s, "GemSpot", (-2.2, 2.4, 1.2), (-.7, .5, .1), (.5, .5), (1, .96, .9), 16)
    light(s, "RimCool", (-3.2, 1.8, -1.4), (0, .7, 0), (1.0, 1.6), (.55, .74, 1), 10)
    light(s, "ArchGlow", (0, 1.4, -2.6), (0, 1.2, -4), (1.6, 1.6), (1, .74, .5), 2.2)
    camera(s, "AtelierMacroCam", (.70, 2.10, 4.15), (0, .66, -.05), 48, 5.0, 4.2)
