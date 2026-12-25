"""A moonlit garden with a tiered fountain under a gold arch swept along splines.

Water drops and fireflies come from particle emitters, the meadow and the fox-coloured topiary from live hair, the arch and
its glowing vine from spline tubes, and the camera follows a path while it tracks the arch."""
from kit import *
from scenes.parts_studio import *

ARCH = (0, 0, -.9)


def build(s):
    s.base()
    s.usdz_animation = False
    remove(s, "CourtyardGround", "BasinRim", "BasinWater", "FountainPedestal", "FountainJetEmitter", "FireflySwarmEmitter", "GoldSplineArch", "BiolumSplineVine",
           "MeadowMound_Left", "MeadowMound_Right", "TopiaryPlinth_Left", "TopiaryPlinth_Right", "FurTopiary_Left", "FurTopiary_Right", "MoonKey", "WarmFountainUplight",
           "Key Light", "Camera")
    s.tool("scene_purge_unused_materials")
    materials(s)
    ground(s)
    fountain(s)
    arch_and_vine(s)
    meadow(s)
    topiary(s)
    planting(s)
    light(s)
    s.tool("scene_purge_unused_materials")


def materials(s):
    s.material("FountainMarble", (.58, .57, .54), .3, surfacePattern="marble", patternScale=1.5)
    s.material("Basin Water", (.015, .085, .095), .03, clearcoat=1.0, clearcoatRoughness=.02)
    s.material("CrystalWaterDroplets", (.72, .88, .96), .03, 0, transmission=.85, ior=1.33, emissive=[.05, .10, .12])
    s.material("GoldenEmberFireflies", (1, .8, .3), .3, emissive=[2.6, 1.7, .4])
    s.material("ArtNouveauGoldSpline", (.90, .62, .24), .22, 1.0)
    s.material("BiolumVineSpline", (.10, .65, .60), .3, emissive=[.08, .55, .55])
    s.material("LushMeadowGrass", (.050, .150, .030), .5, doubleSided=True)
    s.material("GoldenFurTopiary", (.42, .16, .035), .5, doubleSided=True)
    s.material("Stone Pale", (.28, .275, .27), .5)
    s.material("Stone Mid", (.20, .20, .205), .55)
    s.material("Stone Dark", (.13, .135, .15), .5)
    s.material("Earth", (.045, .035, .025), .95)
    s.material("Hedge Dark", (.018, .070, .026), .55, doubleSided=True)
    s.material("Hedge Light", (.045, .135, .040), .5, doubleSided=True)
    s.material("Bark", (.075, .052, .038), .9)
    s.material("Leaf Blue", (.020, .085, .062), .5, doubleSided=True)
    s.material("Leaf Green", (.050, .150, .060), .5, doubleSided=True)
    s.material("Vine Leaf", (.06, .22, .09), .45, doubleSided=True)
    s.material("Rose White", (.74, .70, .68), .5, doubleSided=True)
    s.material("Rose Pink", (.66, .22, .32), .5, doubleSided=True)
    s.material("Lantern Iron", (.04, .036, .03), .4, .8)
    s.material("Lantern Glow", (1, .72, .4), .4, emissive=[2.0, 1.1, .42])


def ground(s):
    """Rings of cut stone round the fountain, then a path of slabs between lawns."""
    rng = random.Random(4)
    m = Mesh()
    r = 2.12
    for ring_no, (depth, size) in enumerate(((.24, .66), (.46, .82), (.46, .86), (.46, .9), (.24, .66))):
        count = round(tau * (r + depth / 2) / size)
        for i in range(count):
            a0, a1 = tau * (i + ring_no * .5) / count, tau * (i + 1 + ring_no * .5) / count
            m.join(sector(r + .006, r + depth - .006, a0 + .006 / r, a1 - .006 / r, .06), (0, rng.uniform(-.003, .003), 0), slot=(2 if ring_no in (0, 4) else rng.randrange(2)))
        r += depth
    s.mesh("CourtyardGround", m, ["Stone Pale", "Stone Mid", "Stone Dark"])
    s.mesh("CourtyardPath", paving(2.6, 9.5, .82, .014, .06, 5), ["Stone Pale", "Stone Mid", "Stone Dark"], (0, 0, 8.7))
    s.mesh("GardenEarth", box(44, .1, 44), "Earth", (0, -.165, -4))
    def lawn(x, z): return hypot(x, z) > 4.02 and not (abs(x) < 1.34 and z > 0)
    s.mesh("LawnSoil", box(44, .02, 44), "Hedge Dark", (0, -.09, -4))
    n, step = 0, .125
    for i in range(-5, 5):
        for j in range(-2, 5):
            x0, z0 = 2.0 * i, 2.0 * j - 1.0
            cells, area = Mesh(), 0
            fine = not all(lawn(x0 + a, z0 + b) for a in (0, 1, 2) for b in (0, 1, 2))
            size = step * 2 if fine else 1.0
            k = round(2 / size)
            for a in range(k):
                for b in range(k):
                    x, z = x0 + a * size, z0 + b * size
                    if all(lawn(x + u, z + v) for u in (0, size) for v in (0, size)):
                        cells.join(flat([(x - x0, z - z0), (x - x0 + size, z - z0), (x - x0 + size, z - z0 + size), (x - x0, z - z0 + size)]))
                        area += size * size
            if not area: continue
            n += 1
            s.mesh(f"Lawn_{n}", cells, "LushMeadowGrass", (x0, -.075, z0))
            count = max(60, round((950 if z0 > 0 else 500) * area / 4))  # the USDZ export holds every blade
            s.tool("object_add_hair_fur", object=f"Lawn_{n}", count=count, length=.10, rootRadius=.012 if z0 > 0 else .016, segments=2, gravity=.3, curl=.12, seed=n, keepBase=True)


def sector(r0, r1, a0, a1, thick, steps=2):
    """A paving stone cut to a ring, with its top at Y = 0."""
    e = .008
    outer = [(r1, a0 + (a1 - a0) * i / steps) for i in range(steps + 1)]
    inner = [(r0, a1 + (a0 - a1) * i / steps) for i in range(steps + 1)]
    line = outer + inner
    mid_r, mid_a = (r0 + r1) / 2, (a0 + a1) / 2
    def shrink(r, a): return (r + (e if r < mid_r else -e), a + (e / r if a < mid_a else -e / r) * (abs(a - mid_a) > (a1 - a0) * .45))
    m = Mesh()
    def ring_of(points, y): return [m.point((r * sin(a), y, r * cos(a))) for r, a in points]
    top, edge, foot = ring_of([shrink(*p) for p in line], 0), ring_of(line, -e), ring_of(line, -thick)
    n = len(line)
    m.face(top)
    for i in range(n):
        j = (i + 1) % n
        m.face((edge[i], edge[j], top[j], top[i]))
        m.face((foot[i], foot[j], edge[j], edge[i]))
    return m


def fountain(s):
    rim = lathe([(1.72, .04), (1.72, .40), (1.70, .44), (1.70, .47), (1.74, .50), (1.98, .50), (2.03, .475), (2.03, .445), (1.98, .42), (1.94, .40), (1.92, .36), (1.93, .16), (1.97, .12), (2.05, .10), (2.07, .07), (2.07, 0), (1.72, 0)][::-1], 60)
    for i in range(24):
        a = tau * i / 24
        m = box(.30, .19, .02)
        rim.join(m, (1.925 * sin(a), .165, 1.925 * cos(a)), (0, a * 360 / tau, 0))
    s.mesh("BasinRim", rim, "FountainMarble")
    def wave(r, a): return .345 + .006 * sin(r * 14) * max(0, 1 - abs(r - 1.05) / .75) + .004 * noise(r * cos(a) * 6, r * sin(a) * 6)
    rows = [[(r * cos(tau * i / 60), wave(r, tau * i / 60), r * sin(tau * i / 60)) for i in range(60)] for r in (.2 + 1.54 * k / 14 for k in range(15))]
    water = Mesh()
    water.grid(rows, True)
    s.mesh("BasinWater", water, "Basin Water")
    stem = lathe([(0, 0), (.44, 0), (.44, .30), (.40, .34), (.32, .38), (.24, .46), (.17, .60), (.155, .72), (.19, .80), (.24, .84), (.20, .88), (.16, .92), (.20, 1.0), (.34, 1.05), (.62, 1.12), (.88, 1.24), (.96, 1.33),
                  (.985, 1.335), (.985, 1.365), (.95, 1.37), (.90, 1.34), (.80, 1.27), (.5, 1.19), (.14, 1.17), (.11, 1.25), (.09, 1.40), (.12, 1.48), (.14, 1.51), (.10, 1.55), (.12, 1.62), (.24, 1.67), (.42, 1.76), (.47, 1.83),
                  (.485, 1.835), (.485, 1.86), (.46, 1.862), (.42, 1.83), (.3, 1.77), (.08, 1.75), (.06, 1.80), (.05, 1.92), (.075, 1.96), (.05, 2.02), (.03, 2.05), (0, 2.05)], 44)
    def flute(x, y, z):
        r, a = hypot(x, z), atan2(z, x)
        k = 1 + .045 * cos(a * 11) * (smoothstep(.95, 1.05, y) * smoothstep(1.34, 1.2, y) + smoothstep(1.6, 1.66, y) * smoothstep(1.83, 1.76, y)) * smoothstep(.1, .3, r)
        return (x * k, y, z * k)
    s.mesh("FountainPedestal", stem.bend(flute), "FountainMarble")
    s.modifier("FountainPedestal", "subdivide", levels=1)
    for name, r, y in (("UpperBowlWater", .93, 1.345), ("TopBowlWater", .45, 1.842)):
        rows = [[(q * r * cos(tau * i / 56), y + .003 * sin(q * 30), q * r * sin(tau * i / 56)) for i in range(56)] for q in (k / 5 for k in range(1, 6))]
        m = Mesh()
        ids = m.grid(rows, True)
        m.face(ids[0][::-1], 0, True)
        s.mesh(name, m, "Basin Water")
    jets = Mesh()
    rng = random.Random(8)
    def stream(a, r0, y0, out, up, floor, size):
        points, t = [], 0.0
        while True:
            r, y = r0 + out * t, y0 + up * t - 4.9 * t * t
            points.append((r * cos(a), y, r * sin(a)))
            if y < floor: break
            t += .055
        n = len(points)
        jets.join(tube(points, [size * (1 - .35 * i / n) * (1 + .22 * sin(i * 1.9 + a * 5)) for i in range(n)], 4))
    for i in range(16): stream(tau * i / 16, .488, 1.858, .45, .25, 1.35, .0075)
    for i in range(18): stream(tau * (i + .5) / 18, .988, 1.362, .42, .2, .35, .009)
    for i in range(12): stream(tau * i / 12, .02, 2.05, .40, 2.7 + .15 * rng.random(), 1.85, .0085)
    jets.join(tube([(0, 2.04 + .045 * i, 0) for i in range(12)], [.016 * (1 - .05 * i) * (1 + .16 * sin(i * 2)) for i in range(12)], 10))
    s.mesh("FountainStreams", jets, "CrystalWaterDroplets")
    s.modifier("FountainStreams", "subdivide", levels=1)
    s.mesh("FountainJetEmitter", sphere(.05, 24, 12), "CrystalWaterDroplets", (0, 2.02, 0))
    s.tool("object_add_particle_emitter", object="FountainJetEmitter", preset="fountain", count=520, speed=4.0, spreadDegrees=20, gravity=-9.2, particleSize=.011, lifetime=1.15, seed=77, keepBase=False)
    s.modifier("FountainJetEmitter", "subdivide", levels=1)


def arch_and_vine(s):
    """Twin gold hoops with lacing and scrolls. A glowing vine winds up them with leaves and small roses."""
    def hoop(t, r=2.75, rise=2.25): a = pi * t; return (-r * cos(a), rise * 1.0 + (r * .92) * sin(a), 0)
    def frame_line(z, r=2.75):
        return [(-r, 2.25 * i / 6, z) for i in range(6)] + [add(hoop(i / 32, r), (0, 0, z)) for i in range(17)]
    gold = Mesh()
    for z, r in ((-.2, 2.75), (.2, 2.75), (.2, 2.55), (-.2, 2.55)): gold.join(tube(frame_line(z, r), .026 if r > 2.6 else .014, 7))
    line_a, line_b = frame_line(-.2), frame_line(.2)
    for i in range(1, len(line_a) - 1, 2): gold.join(tube([line_a[i], line_b[i + 1]], .009, 4)).join(tube([line_b[i], line_a[i + 1]], .009, 4))
    for y in (.55, 1.25, 1.95):
        for z in (-.2, .2):
            spiral = [(-2.25 - .30 * (1 - t * .78) * cos(t * 9.5), y + .30 * (1 - t * .78) * sin(t * 9.5), z) for t in (i / 20 for i in range(21))]
            gold.join(tube(spiral, [.013 * (1 - .45 * i / 20) for i in range(21)], 5)).join(sphere(.026, 9, 6), spiral[-1])
    for z in (-.2, .2): gold.join(lathe([(0, 0), (.075, 0), (.08, .02), (.05, .06), (.036, .14), (0, .14)], 18), (-2.75, 0, z))
    half(s, "GoldSplineArch", gold, "ArtNouveauGoldSpline")
    crown = [(-.55 * cos(pi * i / 24) * (1 - .25 * sin(pi * i / 24)), 4.78 + .42 * sin(pi * i / 24) ** 1.6, 0) for i in range(25)]
    top = tube(crown, .018, 8).join(sphere(.085, 24, 14), (0, 5.3, 0)).join(lathe([(0, 0), (.05, .01), (.02, .06), (0, .2)], 16), (0, 5.37, 0))
    s.mesh("ArchCrown", top, "ArtNouveauGoldSpline", ARCH)
    rng = random.Random(21)
    vine, leaves = Mesh(), Mesh()
    for phase, turns, size in ((0, 5.5, .024), (pi, 4.5, .017)):
        points = []
        n = 90
        base = frame_line(0)
        for i in range(n):
            t = i / (n - 1) * (len(base) - 1)
            k = min(len(base) - 2, int(t))
            p, q = base[k], base[k + 1]
            d = unit(sub(q, p))
            c = mix(p, q, t - k)
            out = unit(cross(d, (0, 0, 1)))
            a = phase + tau * turns * i / n
            points.append(add(c, add(mul(out, .10 * cos(a)), (0, 0, .29 * sin(a)))))
        vine.join(tube(points, size, 5))
        for i in range(0, n, 2):
            p = points[i]
            for _ in range(9):
                d = unit((rng.gauss(0, 1), rng.gauss(.1, 1), rng.gauss(.35, 1)))
                leaf(leaves, add(p, mul(d, .02)), d, rng.uniform(.12, .22), rng, rng.random() < .3)
            if i % 6 == 0: leaves.join(rose(rng), add(p, (0, 0, .07)), (rng.uniform(40, 100), rng.uniform(-40, 40), 0), rng.uniform(.05, .085), None)
    half(s, "BiolumSplineVine", vine, "BiolumVineSpline")
    half(s, "VineLeaves", leaves, ["Vine Leaf", "Leaf Green", "Rose White", "Rose Pink"])


def half(s, name, m, materials):
    """The left half of the arch, and the same half turned round for the right."""
    s.mesh(name, m, materials, ARCH)
    s.instance(name, name + "_Right", ARCH, (0, 180, 0))


def leaf(m, p, d, size, rng, slot):
    """One pointed leaf that folds along its middle."""
    side = unit(cross(d, (rng.uniform(-1, 1), 1, rng.uniform(-1, 1))))
    up = cross(side, d)
    a, b = m.point(p), m.point(add(p, add(mul(d, size), mul(up, -size * .2))))
    middle = add(p, mul(d, size * .42))
    left, right = (m.point(add(middle, add(mul(side, k * size * .3), mul(up, size * .1)))) for k in (-1, 1))
    m.face((a, right, b), int(slot), True)
    m.face((a, b, left), int(slot), True)


def rose(rng):
    """A small open rose of unit radius that faces up. Slots 2 and 3."""
    m, slot = Mesh(), 2 + (rng.random() < .45)
    for count, r, tilt in ((5, 1.0, .25), (4, .6, .9)):
        for k in range(count):
            a = tau * (k + r) / count
            w = pi / count * 1.15
            ids = [[m.point((q * r * cos(a + v * w), .35 * (1 - r) + q * r * tilt + .1 * (1 - v * v) * q, q * r * sin(a + v * w))) for v in (-1, 0, 1)] for q in (.12, .65, 1)]
            for i in range(2):
                for j in range(2): m.face((ids[i][j], ids[i][j + 1], ids[i + 1][j + 1], ids[i + 1][j]), slot, True)
    return m


def meadow(s):
    for side, name, seed in ((-1, "MeadowMound_Left", 42), (1, "MeadowMound_Right", 99)):
        m = lathe([(1.15 * cos(pi / 2 * i / 8), .42 * sin(pi / 2 * i / 8) ** 1.2) for i in range(9)], 28).bend(lambda x, y, z: (x * (1 + .12 * noise(x * 2, z * 2, seed)), y * (1 + .3 * noise(x * 2, z * 2, seed + 5)), z))
        s.mesh(name, m, "LushMeadowGrass", (side * 5.1, -.05, 2.5))
        s.tool("object_add_hair_fur", object=name, count=2500, length=.46, rootRadius=.011, segments=4, gravity=.38, curl=.14, seed=seed, keepBase=True)
        if side > 0:
            s.instance("MeadowFlowers_Left", "MeadowFlowers_Right", (5.1, -.05, 2.5), (0, 140, 0))
            continue
        rng, flowers = random.Random(seed), Mesh()
        for _ in range(22):
            r, a = 1.0 * sqrt(rng.random()), rng.uniform(0, tau)
            x, z, y0 = r * cos(a), r * sin(a), .4 * max(0, 1 - r * r) ** .6
            h = rng.uniform(.38, .62)
            top = (x + rng.uniform(-.08, .08), y0 + h, z + rng.uniform(-.08, .08))
            flowers.join(tube([(x, y0, z), mix((x, y0 + .1, z), top, .5), top], .005, 4), slot=0)
            flowers.join(rose(rng), top, (rng.uniform(5, 60), rng.uniform(-60, 60), 0), rng.uniform(.045, .075))
        s.mesh(name.replace("Mound", "Flowers"), flowers, ["Vine Leaf", "Leaf Green", "Rose White", "Rose Pink"], (side * 5.1, -.05, 2.5))


def topiary(s):
    """Two clipped spirals of fur on stone urn plinths."""
    plinth = box(.86, .12, .86, .012, 2).join(box(.70, .62, .70, .01, 2), (0, .12, 0)).join(box(.80, .08, .80, .014, 2), (0, .74, 0))
    for k in range(4): plinth.join(box(.46, .40, .02, .008, 1), rotate((0, .23, .352), (0, 90 * k, 0)), (0, 90 * k, 0))
    urn = lathe([(0, .82), (.2, .82), (.2, .85), (.1, .89), (.1, .93), (.24, .99), (.33, 1.12), (.35, 1.24), (.39, 1.26), (.39, 1.29), (.33, 1.29), (.31, 1.24), (0, 1.22)], 40)
    for i, (side, name) in enumerate(((-1, "Left"), (1, "Right"))):
        at = (side * 4.0, -.05, -.9)
        if i == 0: s.mesh("TopiaryPlinth_Left", Mesh().join(plinth).join(urn), "FountainMarble", at)
        else: s.instance("TopiaryPlinth_Left", "TopiaryPlinth_Right", at)
        m = Mesh()
        for y, r in ((.34, .36), (.86, .27), (1.26, .18)): m.join(sphere(r, 14, 7), (0, y, 0))
        m.join(cylinder(.03, 1.2, 12))
        s.mesh(f"FurTopiary_{name}", m, "GoldenFurTopiary", add(at, (0, 1.22, 0)))
        s.tool("object_add_hair_fur", object=f"FurTopiary_{name}", count=2500, length=.10, rootRadius=.0075, segments=4, gravity=.2, curl=.3, seed=201 + i, keepBase=True)


def planting(s):
    """A clipped hedge, trees behind it and lanterns along the path."""
    rng = random.Random(15)
    m = Mesh()
    for _ in range(1200):
        u, v = rng.uniform(-1.5, 1.5), rng.uniform(0, 1)
        p, n = ((u, v * 1.45, .40), (0, .15, 1)) if rng.random() < .7 else ((u, 1.45, rng.uniform(-.42, .42)), (0, 1, .15))
        leaf(m, add(p, (0, rng.uniform(-.03, .03), rng.uniform(-.04, .03))), unit(add(n, (rng.uniform(-.9, .9), rng.uniform(-.7, .7), rng.uniform(-.5, .5)))), rng.uniform(.07, .11), rng, rng.random() < .4)
    for i in range(5):
        at = (-6 + 3 * i, -.05, -5.2)
        core = f"HedgeCore_{i + 1}"
        s.mesh(core, box(3, 1.42, .74), "Hedge Dark", at)
        s.tool("object_add_hair_fur", object=core, count=1000, length=.09, rootRadius=.015, segments=2, gravity=.1, curl=.5, seed=i, keepBase=True)
        if i == 0: s.mesh("Hedge_1", m, ["Hedge Dark", "Hedge Light"], at)
        else: s.instance("Hedge_1", f"Hedge_{i + 1}", at)
    s.mesh("GardenTree_1", garden_tree(rng), ["Bark", "Leaf Blue", "Leaf Green"], (-5.6, -.05, -7.8))
    for i, (x, z, k) in enumerate(((5.4, -7.6, 1.05), (-9.4, -5.4, 1.1), (9.4, -5.6, 1.0), (-1.9, -11, 1.15), (2.6, -11.6, 1.05), (-11, -10.5, 1.4), (10.6, -11, 1.35)), 2):
        s.instance("GardenTree_1", f"GardenTree_{i}", (x, -.05, z), (0, 67 * i, 0), k)
    # Turned copies in the same place make each crown fuller.
    for i, (x, z, k) in enumerate(((-5.6, -7.8, 1), (5.4, -7.6, 1.05), (-9.4, -5.4, 1.1), (9.4, -5.6, 1.0), (-1.9, -11, 1.15), (2.6, -11.6, 1.05), (-11, -10.5, 1.4), (10.6, -11, 1.35)), 1):
        for turn in (100, 215): s.instance("GardenTree_1", f"GardenCrown_{i}_{turn}", (x, -.05, z), (0, 67 * i + turn, 0), k)
    lamp = lathe([(0, 0), (.13, 0), (.135, .03), (.06, .06), (.035, .12), (.03, .72), (.055, .75), (.03, .78), (.11, .82), (.13, .84), (0, .84)], 28)
    for k in range(6):
        a = tau * k / 6
        lamp.join(tube([(.105 * cos(a), .84, .105 * sin(a)), (.12 * cos(a), 1.08, .12 * sin(a))], .007, 6))
    lamp.join(lathe([(.15, 1.08), (.15, 1.095), (.09, 1.15), (.03, 1.2), (.02, 1.25), (0, 1.26)], 28)).join(lathe([(0, 1.08), (.15, 1.08)][::-1], 28))
    lamp.join(sphere(.06, 20, 12).bend(lambda x, y, z: (x, y * 1.25 + .94, z)), slot=1)
    for i, (x, z) in enumerate(((-1.6, 4.9), (1.6, 4.9), (-3.1, -3.1), (3.1, -3.1)), 1):
        at = (x, -.05, z)
        if i == 1: s.mesh("GardenLantern_1", lamp, ["Lantern Iron", "Lantern Glow"], at)
        else: s.instance("GardenLantern_1", f"GardenLantern_{i}", at)
        s.tool("object_add_light", name=f"LanternLight_{i}", kind="point", position=[x, 1.36, z], color=[1, .68, .36], intensity=5, castsShadows=True)


def garden_tree(rng):
    """A round-headed tree of leaf clumps on real branches. Slots: 0 bark, 1 and 2 leaves."""
    m = Mesh().join(tube([(0, 0, 0), (.05, .8, .02), (-.04, 1.7, .05), (.03, 2.8, 0), (0, 4.4, 0)], [.2, .14, .12, .09, .03], 9))
    clumps = [(0, 5.3, 0)]
    for k in range(15):
        a, h = k * 2.4, 2.9 + 2.0 * (k % 5) / 4
        r = 1.75 * sqrt(max(.15, 1 - ((h - 3.7) / 1.9) ** 2))
        clumps.append((r * cos(a), h, r * sin(a)))
        m.join(tube([(0, h * .55 + .3, 0), (r * .5 * cos(a), h - .45, r * .5 * sin(a)), clumps[-1]], [.055, .035, .012], 5))
    for _ in range(1750):
        c = rng.choice(clumps)
        d = unit((rng.gauss(0, 1), rng.gauss(.35, 1), rng.gauss(0, 1)))
        p = add(c, mul((d[0], d[1] * .75, d[2]), .92 * rng.random() ** .4))
        leaf(m, p, unit(add(d, (rng.uniform(-.7, .7), rng.uniform(-.8, .4), rng.uniform(-.7, .7)))), rng.uniform(.15, .25), rng, 1 + (rng.random() < .3 + .3 * d[1]))
    return m


def light(s):
    s.mesh("FireflySwarmEmitter", flat([(-5.4, -3), (5.4, -3), (5.4, 3), (-5.4, 3)]), "GoldenEmberFireflies", (0, .5, -1.5))
    s.tool("object_add_particle_emitter", object="FireflySwarmEmitter", preset="fireflies", count=110, speed=1.2, spreadDegrees=45, gravity=0, particleSize=.028, lifetime=4, seed=313, keepBase=False)
    s.modifier("FireflySwarmEmitter", "subdivide", levels=1)
    s.tool("environment_set", preset="auroraNight", softAurora=False, ambientIntensity=.42, exposureStops=0, hdriVisibleInBackground=True)
    softbox(s, "MoonKey", (-7, 9, 5.5), (0, 1, 0), (3, 3), 62, (.62, .78, 1), "FountainPedestal")
    softbox(s, "MoonRim", (6.5, 6.5, -4), (0, 1.5, 0), (2.4, 2.4), 60, (.60, .80, 1))
    s.tool("object_add_light", name="WarmFountainUplight", kind="point", position=[0, .62, 1.35], color=[1, .74, .42], intensity=5, castsShadows=True)
    s.tool("object_add_light", name="WarmFountainUplight_2", kind="point", position=[0, 1.65, .75], color=[1, .78, .5], intensity=3, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", bloomIntensity=.14, vignetteIntensity=.2, exposureStops=.1)
    s.camera = "GardenSplineCam"
