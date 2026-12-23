"""A sunlit glasshouse: a geodesic glass dome on marble columns, a tiered fountain with falling water, urns of citrus trees,
beds of ferns, bananas and flowers, garden chairs, iron lamps and a terrazzo floor."""
from scenes.parts_interior import *
from scenes.parts_landmark import sky_haze


def geodesic(radius, frequency=4, cut=-.02):
    """The struts and joints of an icosahedral dome, and its panes. Returns (frame, glass)."""
    g = (1 + sqrt(5)) / 2
    raw = [(-1, g, 0), (1, g, 0), (-1, -g, 0), (1, -g, 0), (0, -1, g), (0, 1, g), (0, -1, -g), (0, 1, -g), (g, 0, -1), (g, 0, 1), (-g, 0, -1), (-g, 0, 1)]
    points = [rotate(unit(p), (0, 0, 31.7175)) for p in raw]
    sides = [(0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11), (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8), (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9), (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1)]
    spots, faces, edges = {}, [], set()
    def spot(p):
        p = unit(p)
        key = tuple(round(c, 4) + 0.0 for c in p)
        return spots.setdefault(key, (len(spots), p))[0]
    n = frequency
    for a, b, c in sides:
        A, B, C = points[a], points[b], points[c]
        at = lambda i, j: spot(add(A, add(mul(sub(B, A), i / n), mul(sub(C, A), j / n))))
        for i in range(n):
            for j in range(n - i):
                faces.append((at(i, j), at(i + 1, j), at(i, j + 1)))
                if i + j < n - 1: faces.append((at(i + 1, j), at(i + 1, j + 1), at(i, j + 1)))
    place = {i: p for i, p in spots.values()}
    frame_, glass = Mesh(), Mesh()
    kept = [f for f in faces if min(place[i][1] for i in f) > cut]
    for f in kept:
        for a, b in zip(f, f[1:] + f[:1]): edges.add((min(a, b), max(a, b)))
        o = mul(add(add(place[f[0]], place[f[1]]), place[f[2]]), radius / 3)
        glass.face([glass.point(add(o, mul(sub(mul(place[i], radius), o), .985))) for i in f])
    for a, b in edges: frame_.join(tube([mul(place[a], radius), mul(place[b], radius)], .036, 4, caps=False))
    for i in {i for e in edges for i in e}: frame_.join(lathe([(0, -.075), (.075, 0), (0, .075)], 6, crease=180), mul(place[i], radius))
    return frame_, glass


def bowl(r, h, lip, n=16, sides=52):
    """A scalloped fountain bowl. Its rim is at Y = 0 and it hangs down by h."""
    m, outer, inner = Mesh(), [(.10, -h), (r * .30, -h * .96), (r * .62, -h * .72), (r * .88, -h * .34), (r * .98, -.05), (r * 1.02, -.02), (r * 1.03, .0), (r * 1.0, .015)], [(r * .96, .005), (r * .92, -.04), (r * .70, -lip), (.05, -lip)]
    rows = []
    for k, (q, y) in enumerate(smooth_line(outer, 2) + inner):
        flute = .035 * smoothstep(.15, .9, q / r) * (1 if k < 15 else .5)
        rows.append([(q * (1 - flute + flute * abs(cos(n * a / 2)) * 1.6) * cos(a), y, q * (1 - flute + flute * abs(cos(n * a / 2)) * 1.6) * sin(a)) for a in (tau * i / sides for i in range(sides))])
    m.grid(rows, True, flip=True)
    return m


def fountain():
    """The stone of a two-bowl fountain, 2.55 high."""
    m = Mesh()
    m.join(lathe([(1.36, .10), (1.36, .40), (1.40, .44), (1.42, .46), (1.42, .50), (1.47, .53), (1.62, .53), (1.68, .50), (1.69, .46), (1.64, .43), (1.58, .41), (1.55, .36), (1.55, .20), (1.60, .15), (1.68, .13), (1.72, .10), (1.72, .0)][::-1], 72, crease=32))
    m.join(lathe([(0, .10), (1.37, .10)][::-1], 64))
    m.join(lathe(smooth_line([(.42, .10), (.42, .22), (.34, .26), (.36, .32), (.24, .40), (.17, .56), (.15, .80), (.19, .95), (.27, 1.02), (.22, 1.06)], 2), 32, crease=180)); m.join(bowl(.94, .24, .10), (0, 1.27, 0))
    m.join(lathe(smooth_line([(.24, 1.16), (.20, 1.24), (.11, 1.32), (.09, 1.50), (.12, 1.60), (.16, 1.66), (.12, 1.70)], 2), 24, crease=180)); m.join(bowl(.50, .16, .07, 12, 48), (0, 1.85, 0))
    m.join(lathe(smooth_line([(.13, 1.78), (.10, 1.86), (.05, 1.92), (.05, 2.02), (.10, 2.08), (.12, 2.14), (.08, 2.20), (.03, 2.23), (.035, 2.27), (0, 2.29)], 2), 20, crease=180))
    for p, turn in around(8, .16): m.join(blade(smooth_line([(p[0], .42, p[2]), (p[0] * 1.5, .60, p[2] * 1.5), (p[0] * 1.15, .84, p[2] * 1.15)], 2), [.01, .045, .055, .04, .008], .02, (p[0], 0, p[2]), 6))
    return m


def falling_water():
    """Pools in the three basins, thin streams between them and a low jet."""
    m = Mesh()
    ring = lambda r, y, amp, n=14, sides=44: m.grid([[(r * (1 - i / n) * cos(a), y + amp * sin(r * (1 - i / n) * 34) * (1 - .6 * i / n) + amp * .7 * noise(3 * cos(a) + i * .4, 3 * sin(a)), r * (1 - i / n) * sin(a)) for a in (tau * k / sides for k in range(sides))] for i in range(n)], True, flip=True)
    ring(1.37, .43, .005); ring(.86, 1.243, .002, 4, 40); ring(.455, 1.83, .002, 3, 32)
    rng = random.Random(2)
    def stream(r, y, fall, count, spread, size):
        for k in range(count):
            a = tau * k / count
            c, s_ = cos(a), sin(a)
            line = [((r + spread * sqrt(t)) * c, y - (y - fall) * t * t, (r + spread * sqrt(t)) * s_) for t in (i / 9 for i in range(10))]
            m.join(tube(line, [size * (1.25 - .55 * i / 9) * rng.uniform(.8, 1.2) for i in range(10)], 4, caps=False))
    stream(.955, 1.275, .43, 16, .14, .010); stream(.515, 1.855, 1.245, 12, .10, .008)
    for k in range(14):
        a = tau * k / 14
        line = [((.02 + .27 * t) * cos(a), 2.27 + 1.25 * t - 1.72 * t * t, (.02 + .27 * t) * sin(a)) for t in (i / 10 for i in range(11))]
        m.join(tube(line, [.007 * (1 - .45 * i / 10) for i in range(11)], 5, caps=False))
    return m


def garden_chair():
    """An iron garden armchair with a cushion, faces +Z. Slots: iron, cushion."""
    m = Mesh()
    for s in (-1, 1):
        m.join(tube(smooth_line([(s * .27, 0, .27), (s * .245, .22, .23), (s * .25, .43, .23), (s * .28, .56, .24), (s * .29, .645, .20), (s * .285, .66, 0), (s * .25, .67, -.22)], 3), .012, 6))
        m.join(tube(smooth_line([(s * .25, 0, -.30), (s * .22, .22, -.24), (s * .22, .43, -.22), (s * .23, .70, -.26), (s * .18, .92, -.30), (0, 1.0, -.31)], 3), .012, 6))
        m.join(tube(smooth_line([(s * .26, .43, .23), (s * .27, .50, .08), (s * .26, .60, .02), (s * .26, .60, .10), (s * .26, .53, .10)], 4), .007, 5))
        for k, (x, y) in enumerate(((.07, .80), (.12, .68), (.06, .56))): m.join(torus(.05 - .006 * k, .0065, 20, 6), (s * x, y, -.27 - .1 * (y - .7)), (90, 0, 0))
    m.join(tube(circle_3d(.25, .43), .012, 8, closed=True))
    for k in range(5): m.join(tube([(-.16 + .08 * k, .45, -.225), (-.16 + .08 * k, .94 - .012 * (k - 2) ** 2 * 2, -.30)], .006, 5))
    m.join(tube([(-.2, .16, -.0), (.2, .16, 0)], .007, 5)); m.join(tube([(0, .16, -.22), (0, .16, .2)], .007, 5))
    m.join(cushion(.46, .05, .45, .025, 10, 10, [(0, 0)], 1), (0, .44, .0))
    return m


def circle_3d(r, y, n=36): return [(r * cos(tau * i / n), y, r * sin(tau * i / n)) for i in range(n)]


def flowers(radius=.32, blooms=28, seed=1):
    """A low mound of leaves with five-petalled flowers. Slots: leaf, petal, eye."""
    rng, m = random.Random(seed), Mesh()
    for k in range(90):
        a, r = k * 2.4, radius * sqrt(k / 90)
        leaf_blade(m, (r * cos(a), .05 + .10 * (1 - (r / radius) ** 2), r * sin(a)), (cos(a), rng.uniform(.2, 1), sin(a)), .13, .028, 1.0, .2, 0, 2)
    for k in range(blooms):
        a, r = k * 2.4 + 1, radius * sqrt((k + .5) / blooms)
        p = (r * cos(a), .20 + .10 * (1 - (r / radius) ** 2) + rng.uniform(-.02, .03), r * sin(a))
        up = unit((cos(a) * r / radius * .7, 1, sin(a) * r / radius * .7))
        u, v = frame(up)
        m.join(tube([(p[0] * .9, .06, p[2] * .9), p], .002, 3, 0, caps=False))
        for j in range(5):
            b = tau * j / 5 + k
            d, e = add(mul(u, cos(b)), mul(v, sin(b))), add(mul(u, -sin(b)), mul(v, cos(b)))
            q = [m.point(c) for c in (p, add(p, add(mul(d, .020), add(mul(e, -.013), mul(up, .005)))), add(p, add(mul(d, .034), mul(up, .003))), add(p, add(mul(d, .020), add(mul(e, .013), mul(up, .005)))))]
            m.face(q[::-1], 1, True)
        m.join(sphere(.006, 6, 4, 2), add(p, mul(up, .004)))
    return m


def build(s):
    s.spp = 1000  # quick to render, and the shaded fountain is grainy at the usual count
    bare(s, ["ZenithGlassFill", "GoldenAfternoonSun", "configure_atmosphere"], {
        "ConservatoryTerrazzo": {"patternScale": 7, "baseColor": [.42, .37, .30, 1], "roughness": .3, "clearcoat": .3},
        "PromenadeChecker": {"surfacePattern": "marble", "patternScale": 1.6, "baseColor": [.46, .42, .35, 1], "roughness": .16, "clearcoat": .4},
        "FountainMarble": {"patternScale": 1.8, "baseColor": [.48, .45, .39, 1], "roughness": .36, "clearcoat": .1},
        "GardenStoneWall": {"surfacePattern": "none", "baseColor": [.42, .38, .31, 1], "roughness": .85},
        "AquaFountainWater": {"baseColor": [.62, .86, .86, 1], "clearcoat": 0.0, "transmission": 1.0},
        "ConservatoryGlass": {"baseColor": [.90, .97, .95, 1], "clearcoat": 0.0, "transmission": 1.0, "ior": 1.02, "roughness": .02, "doubleSided": True},
        "VerdigrisIron": {"surfacePattern": "none", "baseColor": [.055, .15, .115, 1], "metallic": .3, "roughness": .5},
        "TuscanTerracotta": {"baseColor": [.42, .145, .065, 1], "roughness": .8},
        "BotanicalBark": {"baseColor": [.15, .095, .055, 1], "patternScale": 8, "roughness": .9},
        "EmeraldCanopy": {"baseColor": [.030, .115, .025, 1], "roughness": .42, "doubleSided": True},
        "SpringFoliage": {"baseColor": [.10, .22, .035, 1], "roughness": .45, "doubleSided": True},
        "SageVelvet": {"baseColor": [.62, .56, .43, 1], "roughness": .95},
        "WarmLanternBulb": {"emissive": [1.4, .85, .3]},
        "environment_set": {"ambientIntensity": .5, "exposureStops": -.25, "hdriBackgroundBlur": .1},
        "ConservatoryHeroCam": {"position": [.95, 1.72, 6.3], "target": [-.05, 2.05, -1.4], "focalLengthMM": 23.0}})
    s.fstop, s.focus = 6.3, 6.6
    sky_haze(s, (1, 1, 1), rough=.5, tilt=20)  # the built-in sky has large hard-edged shapes
    s.material("InlayDark", (.045, .07, .06), .18, clearcoat=.4, surfacePattern="marble", patternScale=2.2)
    s.material("StoneB", (.36, .325, .26), .88); s.material("StoneC", (.47, .43, .36), .82); s.material("Mortar", (.25, .22, .18), .95)
    s.material("BananaGreen", (.075, .20, .03), .38, doubleSided=True); s.material("BananaStem", (.16, .20, .07), .7)
    s.material("FernLight", (.12, .27, .045), .55, doubleSided=True); s.material("FernDark", (.045, .15, .03), .55, doubleSided=True)
    s.material("Orange", (.75, .22, .015), .42); s.material("Lemon", (.80, .56, .04), .42)
    for n, c in (("PetalPink", (.68, .13, .25)), ("PetalWhite", (.80, .76, .68)), ("PetalViolet", (.26, .10, .48)), ("FlowerEye", (.75, .48, .05))): s.material(n, c, .6, doubleSided=True)
    s.material("LampGlass", (.95, .97, .95), .04, transmission=1.0, ior=1.02); s.material("Lawn", (.06, .13, .025), .95); s.material("HedgeLeaf", (.035, .095, .02), .6, doubleSided=True)

    # Floor: a terrazzo field, a marble walk with dark inlay and a ring round the fountain.
    s.mesh("RotundaFloor", box(15, .2, 14, 0), "ConservatoryTerrazzo", (0, -.206, 0))
    walk = Mesh()
    for j in range(16):
        for i in range(4):
            x, z, h = -1.2 + .8 * i, 1.35 + .8 * j, .398
            if z > 7: continue
            slab(walk, [(x - h, z + h), (x + h, z + h), (x + h, z - h), (x - h, z - h)], .004, .003, .012, (i + j) % 2)
    for s_ in (-1, 1): walk.join(box(.10, .012, 6.4, .003, 1, 1), (s_ * 1.67, -.007, 4.15))
    s.mesh("PromenadeWalkway", walk, ["PromenadeChecker", "InlayDark"])
    apron = Mesh()
    for k in range(32):
        a0, a1 = tau * k / 32 + .004, tau * (k + 1) / 32 - .004
        slab(apron, [(2.32 * cos(a0), 2.32 * sin(a0)), (1.76 * cos(a0), 1.76 * sin(a0)), (1.76 * cos(a1), 1.76 * sin(a1)), (2.32 * cos(a1), 2.32 * sin(a1))], .010, .003, .016, k % 2)
    s.mesh("FountainApron", apron, ["PromenadeChecker", "InlayDark"], (0, 0, -.85))

    s.mesh("GrandCourtyardFountain", fountain(), "FountainMarble", (0, 0, -.85)); s.mesh("FountainWater", falling_water(), "AquaFountainWater", (0, 0, -.85))
    s.mesh("FountainBasinTiles", cylinder(1.36, .02, 64), "InlayDark", (0, .10, -.85))

    # Dome, ring beam and colonnade.
    r, top, cz = 6.4, 4.35, -1.2
    struts, glass = geodesic(r)
    s.mesh("GlassConservatoryDome", struts, "VerdigrisIron", (0, top, cz)); s.mesh("DomeGlass", glass, "ConservatoryGlass", (0, top, cz))
    s.mesh("DomeCorniceRing", sweep(circle(r, 64), [(-.16, -.30), (.16, -.30), (.16, -.12), (.20, -.09), (.20, -.03), (.26, .02), (.26, .08), (-.16, .08)], True, ring=True), "VerdigrisIron", (0, top, cz), (-90, 0, 0))
    count = 16
    bays = [(i, p, turn) for i, (p, turn) in enumerate(around(count, r - .02, pi / count))]
    s.mesh("RotundaCol_L1", doric(top - .30, .20, 18), "FountainMarble"); s.calls.pop()
    first = True
    chord = 2 * r * sin(pi / count)
    pane = Mesh()
    head = pointed(chord - .50, 2.55, .5, 9)
    pane.join(sweep(head, [(.0, -.03), (.05, -.03), (.05, .03), (0, .03)], ring=True))
    for k in range(1, 4): pane.join(box(.028, 2.55 + (.92 if k == 2 else .74), .03), (-(chord - .5) / 2 + (chord - .5) * k / 4, 0, 0))
    for y in (.55, 1.22, 1.89, 2.55): pane.join(box(chord - .5, .028, .03), (0, y, 0))
    for k in range(12): pane.join(tube([(-chord / 2 + .1 + (chord - .2) * k / 11, 3.62, 0), (-chord / 2 + .1 + (chord - .2) * k / 11, 4.02, 0)], .009, 5))
    for y in (3.60, 4.03): pane.join(box(chord, .03, .04), (0, y, 0))
    pane.join(prism(head, .008, 1))
    panes = 0
    for i, p, turn in bays:
        at = (p[0], 0, cz + p[2])
        if p[2] > 3.8: continue
        if first: s.place("RotundaCol_L1", at)
        else: s.instance("RotundaCol_L1", f"RotundaCol_{i}", at)
        first = False
    for i in range(count):
        a = tau * i / count
        p, turn = ((r - .06) * cos(pi / count) * sin(a), 0, (r - .06) * cos(pi / count) * cos(a)), a * 180 / pi
        if p[2] > 3.2 or i == count // 2: continue
        at = (p[0], .48, cz + p[2])
        if panes: s.instance("GlazedBay", f"GlazedBay_{i}", at, (0, turn, 0))
        else: s.mesh("GlazedBay", pane, ["VerdigrisIron", "ConservatoryGlass"], at, (0, turn, 0))
        s.instance("GardenParapet_L", "GardenParapet_R" if panes == 1 else f"GardenParapet_{i}", (at[0], 0, at[2]), (0, turn, 0)) if panes else s.mesh("GardenParapet_L", stone_wall(chord - .36, .46, .30, .23, .46, .008, .012, 3), ["GardenStoneWall", "StoneB", "Mortar"], (at[0], 0, at[2]), (0, turn, 0))
        panes += 1
    s.mesh("ConservatoryArch_Back", moulded_arch(1.70, 2.75, .5, .26, .62, 9), "FountainMarble", (0, 0, cz - r + .15))

    # Trees in urns, with fruit.
    leaf = ["BotanicalBark", "EmeraldCanopy", "SpringFoliage"]
    crown = prune(tree(2.15, 9, 2100, .125, .36, .55, .034), .003)
    s.mesh("UrnPlanter_FL", urn(.80, .50), ["TuscanTerracotta", "RichPottingSoil"], (-3.15, .10, 1.45)); s.mesh("ConservatoryTree_FL", crown, leaf, (-3.15, .82, 1.45))
    spots = (("FR", 3.25, 1.45, "Orange"), ("BL", -3.55, -3.7, "Lemon"), ("BR", 3.55, -3.7, "Orange"))
    rng, fruit = random.Random(6), Mesh()
    for k in range(20):
        d = unit((rng.gauss(0, 1), rng.gauss(0, .8), rng.gauss(0, 1)))
        fruit.join(sphere(.042, 9, 6), (d[0] * .66, 1.34 + d[1] * .58, d[2] * .66))
    s.mesh("Fruit_FL", fruit, "Lemon", (-3.15, .82, 1.45))
    for q, (n, x, z, f) in enumerate(spots):
        s.instance("UrnPlanter_FL", "UrnPlanter_" + n, (x, .10, z), scale=1.05 if z < 0 else 1); s.instance("ConservatoryTree_FL", "ConservatoryTree_" + n, (x, .84, z), (0, 97 * (q + 1), 0), 1.08 + .08 * q); s.instance("Fruit_FL", "Fruit_" + n, (x, .84, z), (0, 97 * (q + 1), 0), 1.08 + .08 * q)
        s.tool("material_assign", object="Fruit_" + n, material=f, slot=0)
        if z < 0: s.tool("material_assign", object="UrnPlanter_" + n, material="FountainMarble", slot=0)

    # Planted beds along the glass.
    s.mesh("Banana", banana(2.9, 3, 10), ["BananaStem", "BananaGreen", "EmeraldCanopy"], (-4.9, .1, -2.4)); s.mesh("Monstera", monstera(.62, 2, 13, .36), ["BananaStem", "EmeraldCanopy", "FernDark"], (-4.75, .1, -1.2)); s.mesh("Fern", fern(.60, 3, 15, 12), ["FernLight", "FernDark"], (-4.6, .15, -.35)); s.mesh("Palm", palm(3.0, 5, 11, 1.45, .06), ["BotanicalBark", "EmeraldCanopy"], (-4.4, .0, -4.5))
    s.mesh("Flowers", flowers(), ["FernDark", "PetalPink", "FlowerEye"], (-4.2, .08, -.9))
    plan = (("Banana", ((4.95, -2.2, 140, 1.0), (-5.1, .9, 60, .9), (5.1, 1.2, 250, .95), (2.4, -6.2, 30, .8))), ("Monstera", ((4.75, -1.0, 80, 1), (-2.5, -5.6, 120, 1.1), (4.5, 2.6, 200, 1), (-4.5, 2.3, 300, 1), (2.75, -5.3, 10, 1))),
            ("Fern", ((-4.35, -1.75, 20, 1), (4.45, -.3, 60, 1), (4.35, -1.7, 160, 1.1), (-4.3, .5, 200, 1.1), (4.35, .7, 100, 1), (-1.9, -5.55, 45, .9), (1.8, -5.6, 90, .9), (-3.6, -4.9, 10, 1), (3.5, -4.9, 70, 1), (-4.1, 3.0, 110, 1), (4.1, 3.2, 10, 1), (-3.0, 2.75, 60, 1), (3.0, 2.85, 200, 1), (-4.9, 3.6, 10, 1.1), (4.9, 3.7, 90, 1.1))),
            ("Palm", ((4.5, -4.4, 100, 1.05), (-5.3, 3.4, 40, .9))),
            ("Flowers", ((-4.05, -.1, 50, 1), (4.1, -.95, 90, 1), (4.0, .1, 180, 1), (-4.0, 1.0, 10, 1), (4.0, 2.0, 70, 1), (-3.95, 1.9, 20, 1), (-2.9, -5.0, 80, 1), (2.9, -4.9, 120, 1), (4.15, -2.2, 0, 1), (-4.0, -2.4, 220, 1), (-2.75, 2.35, 40, 1), (2.75, 2.4, 160, 1), (-3.5, 2.6, 0, 1), (3.55, 2.65, 30, 1), (-3.7, 3.3, 90, 1), (3.7, 3.35, 60, 1))))
    colours = ("PetalWhite", "PetalViolet", "PetalPink")
    for kind, places in plan:
        for k, (x, z, turn, size) in enumerate(places):
            s.instance(kind, f"{kind}_{k}", (x, .1, z), (0, turn, 0), size)
            if kind == "Flowers": s.tool("material_assign", object=f"{kind}_{k}", material=colours[k % 3], slot=1)
    curb = Mesh()
    for side in (-1, 1):
        steps = 26
        for i in range(steps):
            a0, a1 = (lerp(25, 152, (i + e) / steps) * pi / 180 for e in (0, 1))
            mid = (a0 + a1) / 2
            long = 3.75 * (a1 - a0) * 1.0
            curb.join(box(long - .01, .17, .13, .018, 1, i % 2), (side * 3.85 * sin(mid), 0, cz - 3.85 * cos(mid)), (0, side * (180 - mid * 180 / pi), 0))
            soil = [(side * q * sin(b), cz - q * cos(b)) for q, b in ((3.88, a0), (6.1, a0), (6.1, a1), (3.88, a1))]
            curb.face([curb.point((x, .11, z)) for x, z in soil][::-side], 2)
    s.mesh("BedCurb", curb, ["GardenStoneWall", "StoneC", "RichPottingSoil"])

    s.mesh("GardenChair_L", garden_chair(), ["VerdigrisIron", "SageVelvet"], (-2.72, 0, -.25), (0, 62, 0), 1.0); s.instance("GardenChair_L", "GardenChair_R", (2.72, 0, -.25), (0, -62, 0))
    s.mesh("ConservatoryLamp_L", lamp_post(2.75), ["VerdigrisIron", "WarmLanternBulb", "LampGlass"], (-1.75, 0, -4.6)); s.instance("ConservatoryLamp_L", "ConservatoryLamp_R", (1.75, 0, -4.6))

    # Garden outside.
    s.mesh("OuterLawn", heightfield(90, 60, lambda x, z: -.25 + .5 * smoothstep(12, 40, hypot(x, z)) * (1 + fbm(x * .06, z * .06)), 16, 12), "Lawn", (0, 0, -20))
    s.instance("ConservatoryTree_FL", "OuterGardenTree_L", (-7.5, -.2, -13), (0, 40, 0), 3.2)
    for k, (n, x, z, q) in enumerate((("R", 8.0, -12.5, 1.05), ("C", 1.5, -20, 1.25), ("4", -14, -9, 1.1), ("5", 13.5, -7, 1.15), ("6", -5, -24, 1.4), ("7", 9, -24, 1.4), ("8", -17, -20, 1.4), ("9", 18, -18, 1.4), ("10", -11, 1, 1.0), ("11", 11, 2, 1.0))): s.instance("ConservatoryTree_FL", "OuterGardenTree_" + n, (x, -.2, z), (0, 67 * k, 0), 3.2 * q)
    for k in range(17):
        a = lerp(-120, 120, k / 16) * pi / 180
        out = 11 + 1.2 * (k % 2)
        s.instance("ConservatoryTree_FL", f"GardenHedge_{k}", (out * sin(a), -3.1, cz - out * cos(a)), (0, 53 * k, 0), 2.3 + .25 * (k % 3))

    s.tool("object_add_light", name="GoldenAfternoonSun", kind="directional", position=[9.0, 11.5, 2.5], target=[0, 1, -1.2], color=[1, .86, .64], intensity=5.2, castsShadows=True)
    s.tool("add_area_light", name="ZenithGlassFill", position=[-2.5, 6.4, 4.0], target=[0, .8, -1.4], width=3.5, height=2.5, color=[.80, .90, 1], intensity=3.0, castsShadows=False)
