"""A 1930s chrome rocket on its launch pad beside a boarding gantry, with a red carpet over polished marble and
stepped Art Deco towers with rows of lit windows under the aurora."""
from .parts_space import *
from scenes.parts_landmark import night_sky

GEOMETRY = ["StarportConcourse", "LaunchpadPlinth", "LaunchpadHaloRing", "MetropolisStarliner", "ChryslerHeroTower_L", "EmpireHeroTower_R", "DistantDecoSpire_C", "FarWestTower", "StarportPylon_L", "StarportPylon_R"]
HULL = curve([(1.25, .52), (1.7, .74), (2.4, .97), (3.2, 1.07), (4.0, 1.05), (4.9, .90), (5.7, .66), (6.4, .37), (6.9, .14), (7.05, .07)])
LOW, HIGH = 1.25, 7.05


def shell(u, v):
    y = lerp(LOW, HIGH, v)
    return (HULL(y) * cos(tau * u), y, HULL(y) * sin(tau * u))


def at_height(y): return (y - LOW) / (HIGH - LOW)


def rocket(s, at, rot):
    """The door faces +Z and the portholes face 80 degrees to its right."""
    g = Group(s, at, rot)
    m = lathe([(HULL(LOW + (HIGH - LOW) * i / 24) - .012, LOW + (HIGH - LOW) * i / 24) for i in range(25)], 48, 1, crease=80)
    rows = [at_height(y) for y in (1.25, 1.62, 2.35, 3.1, 3.85, 4.6, 5.2, 5.35, 6.0, 6.6, 7.05)]
    us = [(i + .5) / 16 for i in range(17)]
    middle = lambda v: (0, lerp(LOW, HIGH, v), 0)
    m.join(plates(shell, us, rows, middle, .010, .010, 3, 3, slot=lambda a, b: 1 if b in (0, 6) else 0 if b < 8 else 1))
    spots = [(u + d, at_height(y)) for u in us[:16] for d in (-.006, .006) for y in (1.9, 2.15, 2.6, 2.85, 3.35, 3.6, 4.1, 4.35, 4.85, 5.05)]
    m.join(rivets_on(shell, [q for q in spots if abs((q[0] * 360 - 10 + 180) % 360 - 180) < 100], .011, (0, 3.5, 0)), slot=2)
    for y, r in ((1.62, .035), (5.2, .024), (5.35, .024), (6.6, .02)): m.join(torus(HULL(y) + .012, r, 64, 6), (0, y, 0), slot=2)
    # Portholes and the boarding door
    for y in (4.95, 4.35):
        q = shell(.25, at_height(y))
        tilt = atan2(HULL(y - .05) - HULL(y + .05), .1) * 180 / pi
        p = Mesh().join(torus(.17, .035, 32, 7), slot=2).join(cylinder(.165, .03, 28), (0, -.012, 0), slot=3).join(bolt_ring(10, .19, .011), (0, .015, 0), slot=2)
        for a in (0, 90): p.join(kit.box(.32, .014, .012), (0, .022, 0), (0, a, 0), slot=2)
        m.join(Mesh().join(p, add(q, (0, 0, .012)), (90 - tilt, 0, 0)), rot=(0, 80, 0))
    f = lambda u, v: (lambda y, x: (x, y, sqrt(max(.01, HULL(y) ** 2 - x * x))))(lerp(2.72, 3.86, v), (u - .5) * .74)
    m.join(plates(f, [0, 1], [0, 1], (0, 3.2, 0), .045, 0, 8, 10, slot=lambda a, b: 1))
    m.join(plates(f, [.13, .87], [.09, .60], (0, 3.2, 0), .062, 0, 6, 6, slot=lambda a, b: 0)).join(torus(.13, .026, 28, 6), (0, 3.58, HULL(3.58) + .05), (90, 0, 0), slot=2).join(cylinder(.125, .02, 24), (0, 3.58, HULL(3.58) + .035), (90, 0, 0), slot=3)
    m.join(bent([(.24, 3.05, 1.10), (.24, 3.05, 1.17), (.24, 3.34, 1.17), (.24, 3.34, 1.10)], .014, .03, 3, 6), slot=2)
    # Spire, nozzle and the ring that holds the fins
    m.join(lathe([(.085, 7.02), (.13, 7.05), (.13, 7.10), (.06, 7.14), (.05, 7.35), (.085, 7.38), (.085, 7.42), (.035, 7.46), (.022, 7.9), (.045, 7.92), (.045, 7.96), (.012, 8.0), (0, 8.35)], 24, 2, crease=30))
    m.join(lathe([(.50, 1.30), (.40, 1.16), (.34, 1.06), (.40, .94), (.52, .74), (.60, .56), (.57, .56), (.49, .74), (.36, .94), (.29, 1.06), (0, 1.10)][::-1], 40, 4, crease=50))
    for y, r in ((1.06, .345), (.86, .455), (.66, .565)): m.join(torus(r, .018, 40, 6), (0, y, 0), slot=2)
    m.join(lathe([(0, 1.02), (.27, 1.0), (.30, 1.05), (0, 1.09)], 28, 5))
    for i in range(12):
        a = tau * i / 12
        m.join(tube([(.36 * cos(a), 1.10, .36 * sin(a)), (.44 * cos(a), 1.02, .44 * sin(a)), (.40 * cos(a), .92, .40 * sin(a))], .018, 5), slot=2)
    g.mesh("MetropolisStarliner", m, ["StarlinerMirrorChrome", "ArtDecoCrimsonTrim", "ArtDecoBrushedGold", "ArtDecoGoldWindows", "NozzleSteel", "PlasmaIonCore"])
    # One swept fin with a crimson edge and gold speed lines, copied four times
    m, spans, n = Mesh(), 14, 22
    top = curve([(0, 3.55), (.25, 2.95), (.55, 2.05), (.85, 1.0), (1, .30)])
    low = curve([(0, 1.45), (.25, 1.42), (.55, 1.05), (.85, .35), (1, .02)])
    def loop(s_, k=1.0):
        a, b, r = top(s_), low(s_), lerp(.62, 2.02, s_)
        return [((r if s_ > .001 else HULL(lerp(b, a, (1 + cos(tau * i / n)) / 2)) - .05), lerp(b, a, (1 + cos(tau * i / n)) / 2), k * (.085 - .035 * s_) * spow(sin(tau * i / n), .8)) for i in range(n)]
    ids = m.grid([loop(i / spans) for i in range(spans + 1)], True, 0, True, True)
    for k in range(len(m.faces)):
        i = k % n
        if i in (0, 1, n - 2, n - 1): m.slots[k] = 1
    m.face(ids[-1][::-1], 1)
    for t in (.36, .52, .68):
        for sign in (-1, 1):
            m.join(tube([(lerp(.62, 2.02, q) if q > .2 else .62 + 1.4 * q, lerp(low(q), top(q), t), sign * (.090 - .035 * q) * (4 * t * (1 - t)) ** .42) for q in (.16 + .74 * i / 12 for i in range(13))], .010, 5), slot=2)
    m.join(lathe([(0, 0), (.20, 0), (.20, .03), (.12, .07), (.07, .16), (0, .30)], 24, 2, crease=40), (1.98, 0, 0))
    for i in range(4):
        if i: g.copy("StarlinerFin1", f"StarlinerFin{i + 1}", rot=(0, 45 + 90 * i, 0))
        else: g.mesh("StarlinerFin1", m, ["StarlinerMirrorChrome", "ArtDecoCrimsonTrim", "ArtDecoBrushedGold"], rot=(0, 45, 0))


def gantry(s, at, rot):
    """A lattice tower with a boarding bridge that reaches along +X at 2.7 m."""
    g = Group(s, at, rot)
    m, w, top = Mesh(), .72, 6.4
    for x in (-w, w):
        for z in (-w, w): m.join(beam((x, 0, z), (x, top, z), .12, .12, .012))
    levels = [0, 1.35, 2.7, 4.05, 5.4]
    for i, y in enumerate(levels + [top]):
        for a in range(4):
            p, q = rotate((-w, y, w), (0, 90 * a, 0)), rotate((w, y, w), (0, 90 * a, 0))
            if y: m.join(beam(p, q, .09, .09, .01))
            if y < 5: m.join(beam(p, add(q, (0, 1.35, 0)), .045, .045)).join(beam(q, add(p, (0, 1.35, 0)), .045, .045))
    for y in (2.7, 5.4):
        m.join(box(1.75, .06, 1.75, .01), (0, y, 0), slot=1)
        for i in range(11): m.join(kit.box(.03, .015, 1.6), (-.75 + i * .15, y + .06, 0))
    m.join(box(1.9, .10, 1.9, .02), (0, top, 0), slot=2)
    for i, k in enumerate((1.5, 1.1, .7)): m.join(box(k, .16, k, .02), (0, top + .10 + i * .16, 0), slot=2 if i % 2 else 1)
    m.join(cylinder(.05, 1.0, 12, .012), (0, top + .58, 0), slot=2).join(sphere(.07, 14, 9), (0, top + 1.60, 0), slot=3)
    m.join(box(3.05, .10, .95, .015), (2.30, 2.62, 0), slot=1).join(box(2.0, .33, 2.0, .03), (0, -.33, 0), slot=1)
    for z in (-.44, .44):
        m.join(tube([(.75, 3.62, z), (3.72, 3.62, z)], .028, 7), slot=2).join(tube([(.75, 3.20, z), (3.72, 3.20, z)], .014, 5), slot=2)
        for i in range(11): m.join(tube([(.80 + i * .29, 2.70, z), (.80 + i * .29, 3.62, z)], .016, 6), slot=2)
        m.join(beam((.75, 1.7, z), (2.45, 2.62, z), .07, .07, .008))
    for y in (.5, 3.2):
        m.join(cylinder(.07, .16, 14, .05), (w + .08, y + 1.0, w + .02), slot=2).join(sphere(.075, 14, 9), (w + .08, y + .96, w + .02), slot=3)
    # Ladder
    for z in (-.2, .2): m.join(tube([(-w - .12, 0, z), (-w - .12, 5.5, z)], .02, 6), slot=2)
    for i in range(20): m.join(tube([(-w - .12, .25 + i * .265, -.2), (-w - .12, .25 + i * .265, .2)], .012, 5), slot=2)
    g.mesh("BoardingGantry", m, ["GantrySteel", "DarkSteel", "ArtDecoBrushedGold", "LampGlobe"])


def crown():
    """A stepped sunburst crown on a unit-wide square, with triangular windows. Slots: 0 chrome, 1 lit, 2 gold."""
    m = Mesh()
    for i in range(5):
        w, y = .98 - i * .15, i * .36
        arc = [(w / 2 * cos(pi * k / 14), .18 + w * .95 * sin(pi * k / 14)) for k in range(15)]
        body_ = prism([(w / 2, 0)] + arc + [(-w / 2, 0)], w * .98)
        for a in (0, 90): m.join(body_, (0, y, 0), (0, a, 0), slot=0)
        for a in range(4):
            for k in range(5):
                b = pi * (k + .5) / 5
                c, t, half = (cos(b), sin(b)), (-sin(b), cos(b)), w * .075
                p = [(w * .30 * c[0] + t[0] * half * .35, .18 + w * .58 * c[1]), (w * .43 * c[0] + t[0] * half, .18 + w * .82 * c[1]), (w * .43 * c[0] - t[0] * half, .18 + w * .82 * c[1])]
                q = [rotate((x, yy + y, w * .495), (0, 90 * a, 0)) for x, yy in p]
                ids = [m.point(v) for v in q]
                m.face(ids if dot(cross(sub(q[1], q[0]), sub(q[2], q[0])), rotate((0, 0, 1), (0, 90 * a, 0))) > 0 else ids[::-1], 1)
    m.join(lathe([(.16, 2.0), (.13, 2.3), (.09, 2.35), (.07, 2.8), (.045, 2.85), (.03, 3.6), (0, 4.4)], 16, 0, crease=30))
    return m


def tower(s, kit_, name, at, turned, tiers, peak):
    """Stacks sections of (width, height, slim side or not) and caps them."""
    g, y = Group(s, at, (0, turned, 0)), 0
    for k, (w, h, slim) in enumerate(tiers):
        src, sw, sh = ("slim", 2.8, 6.0) if slim else ("wide", 5.0, 8.0)
        for p, a in around(4, w / 2):
            n = name if k == 0 and a == 0 else f"{name}_{k + 1}_{round(a) // 90 + 1}"
            g.stock(kit_[src], n, (p[0], y, p[2]), (0, a, 0), (w / sw, h / sh, 1))
        y += h
        g.stock(kit_["ledge"], f"{name}_Ledge{k + 1}", (0, y, 0), scale=(w / 4, .8, w / 4))
    w = tiers[-1][0]
    g.stock(kit_["crown" if peak else "mast"], f"{name}_Crown", (0, y + .5, 0), scale=(w * .95, w * .95, w * .95))


def build(s):
    s.base(drop=GEOMETRY, change={
        "StarportObsidianMarble": {"baseColor": [.030, .034, .046, 1], "roughness": .13, "patternScale": .8, "clearcoat": .5},
        "StarlinerMirrorChrome": {"surfacePattern": "none", "baseColor": [.80, .81, .84, 1], "roughness": .17},
        "ArtDecoCrimsonTrim": {"baseColor": [.50, .018, .025, 1], "metallic": .1, "roughness": .25, "clearcoat": .7}, "ArtDecoBrushedGold": {"surfacePattern": "none", "baseColor": [.86, .60, .23, 1], "roughness": .28},
        "PlasmaIonCore": {"emissive": [1.6, 5.0, 6.5]}, "MetropolisLimestone": {"surfacePattern": "none", "baseColor": [.27, .24, .22, 1], "roughness": .8},
        "ArtDecoGoldWindows": {"emissive": [1.5, .92, .32], "roughness": .3}, "LaunchPadHaloCyan": {"emissive": [.5, 2.1, 2.9]},
        "StarportWarmKey": {"position": [7.5, 7.5, 8.0], "intensity": 60}, "StarportCyanRim": {"intensity": 30}, "PlasmaUnderGlow": {"position": [0, .55, 0], "intensity": 10},
        "StarportHeroCam": {"position": [4.0, 2.2, 12.6], "target": [-.15, 4.45, -2.0], "focalLengthMM": 27}})
    night_sky(s, 11)
    for name, c, rough, metal in (("DarkWindow", (.03, .04, .06), .12, .3), ("NozzleSteel", (.30, .27, .26), .35, 1), ("GantrySteel", (.10, .11, .13), .45, .7), ("DarkSteel", (.05, .055, .065), .5, .6),
                                  ("MarbleGrey", (.11, .115, .13), .2, 0), ("CarpetRed", (.30, .012, .02), .95, 0), ("VelvetRope", (.33, .012, .03), .85, 0), ("LuggageTan", (.32, .16, .07), .5, 0), ("LuggageDark", (.10, .045, .03), .45, 0)):
        s.material(name, c, rough, metal)
    s.material("LampGlobe", (1, .85, .6), .3, emissive=[2.8, 1.9, 1.0])

    # Polished concourse with gold joints
    s.tool("object_add_primitive", kind="plane", name="ConcourseJoints", size=110.0, translation=[0, -.012, -20], material="ArtDecoBrushedGold")
    m, rng = Mesh(), random.Random(2)
    def slab(x, z, w, d, slot):
        m.face([m.point(q) for q in ((x, 0, z + d), (x + w, 0, z + d), (x + w, 0, z), (x, 0, z))], slot)
    size = 1.5
    for i in range(-14, 14):
        for j in range(-13, 8): slab(i * size + .009, j * size + .009, size - .018, size - .018, 1 if (i + j) % 2 else 0)
    for i in range(-8, 8): slab(i * 6 + .02, -49.5, 5.96, 29.97, 0)
    for x in (-51, 21): slab(x, -19.48, 29.97, 32, 0)
    s.mesh("StarportConcourse", m, ["StarportObsidianMarble", "MarbleGrey"])

    # Launch pad
    m = lathe([(0, 0), (3.95, 0), (3.95, .10), (3.88, .12), (3.70, .12), (3.70, .22), (3.62, .24), (3.42, .24), (3.42, .32), (0, .32)], 96, 0, crease=20)
    f = lambda u, v: (v * cos(tau * u), .32, -v * sin(tau * u))
    m.join(plates(f, [i / 24 for i in range(25)], [1.1, 2.2, 3.36], (0, -9, 0), .012, .02, 4, 1, slot=lambda a, b: 1 if (a + b) % 2 else 3))
    m.join(plates(f, [i / 12 for i in range(13)], [.25, 1.08], (0, -9, 0), .012, .02, 4, 1, slot=lambda a, b: 2 if a % 2 else 3))
    for p, a in around(32, 3.70): m.join(box(.10, .09, .05, .008), (p[0], .12, p[2]), (0, a, 0), slot=2)
    s.mesh("LaunchpadPlinth", m, ["MetropolisLimestone", "MarbleGrey", "ArtDecoBrushedGold", "DarkSteel"])
    s.mesh("LaunchpadHaloRing", torus(3.52, .038, 72, 6), "LaunchPadHaloCyan", (0, .275, 0))
    rocket(s, (0, .33, 0), (0, -60, 0))
    away = -60 * pi / 180
    gantry(s, (4.95 * sin(away), .33, 4.95 * cos(away)), (0, 30, 0))

    # Carpet, ropes, luggage and pylons
    m = Mesh()
    m.grid([[(x, .012 + .004 * noise(x * 3, z * 3), z) for x in (-.8, -.72, .72, .8)] for z in (4.5 + i * .5 for i in range(19))], flip=True)
    for k in range(len(m.faces)): m.slots[k] = 0 if k % 3 == 1 else 1
    s.mesh("RedCarpet", m, ["CarpetRed", "ArtDecoBrushedGold"], (0, 0, 0), (0, 12, 0))
    g = Group(s, (0, 0, 0), (0, 12, 0))
    g.mesh("PadSteps", box(1.9, .21, .44, .015).join(box(1.9, .105, .36, .015), (0, 0, .38)), "MarbleGrey", (0, 0, 3.92))
    post = lathe([(0, 0), (.15, 0), (.15, .02), (.06, .05), (.022, .09), (.022, .86), (.045, .88), (.045, .92), (.02, .94), (.04, .98), (0, 1.02)], 24, crease=40)
    swag = tube([(0, .88 - .9 * t * (1 - t), 1.5 * t) for t in (i / 14 for i in range(15))], .026, 7)
    for i, (x, z) in enumerate((x, 4.75 + 1.5 * j) for x in (-1.05, 1.05) for j in range(4)):
        if i: g.copy("RopePost1", f"RopePost{i + 1}", (x, 0, z))
        else: g.mesh("RopePost1", post, "ArtDecoBrushedGold", (x, 0, z))
        if i % 4 < 3:
            if i: g.copy("RopeSwag1", f"RopeSwag{i + 1}", (x, 0, z))
            else: g.mesh("RopeSwag1", swag, "VelvetRope", (x, 0, z))
    m = Mesh()
    for k, (w, h, d, y, a, slot) in enumerate(((.9, .52, .42, 0, 0, 0), (.72, .24, .46, .52, 8, 1), (.56, .20, .38, .76, -14, 0))):
        m.join(box(w, h, d, .03), (0, y, 0), (0, a, 0), slot=slot)
        for x in (-.32, .32): m.join(box(.045, h + .008, d + .01, .005), rotate((x * w, y, 0), (0, a, 0)), (0, a, 0), slot=1 - slot)
        for x in (-1, 1):
            for z in (-1, 1): m.join(box(.07, .07, .07, .008), add((0, y + h - .066, 0), rotate((x * (w / 2 - .03), 0, z * (d / 2 - .03)), (0, a, 0))), (0, a, 0), slot=2)
        m.join(bent([rotate((-.08, y + h * .6, d / 2), (0, a, 0)), rotate((-.08, y + h * .6, d / 2 + .05), (0, a, 0)), rotate((.08, y + h * .6, d / 2 + .05), (0, a, 0)), rotate((.08, y + h * .6, d / 2), (0, a, 0))], .012, .03, 3, 5), slot=2)
    s.mesh("SteamerTrunks", m, ["LuggageTan", "LuggageDark", "ArtDecoBrushedGold"], (2.55, 0, 5.3), (0, -22, 0))

    m = Mesh()
    for i, (w, h, slot) in enumerate(((1.25, .28, 0), (1.05, .20, 2), (.92, 3.0, 0), (1.02, .10, 2), (.80, .55, 0), (.88, .08, 2))):
        y = (0, .28, .48, 3.48, 3.58, 4.13)[i]
        m.join(box(w, h, w, .02), (0, y, 0), slot=slot)
    for p, a in around(4, .46):
        for x, h in ((-.30, 2.5), (-.15, 2.75), (0, 3.0), (.15, 2.75), (.30, 2.5)):
            m.join(box(.07, h, .06, .01), add((p[0], .48, p[2]), rotate((x, 0, 0), (0, a, 0))), (0, a, 0), slot=2)
        for x in (-.2, 0, .2): m.join(box(.10, .40, .03, .006), add((p[0] * .87, 3.65, p[2] * .87), rotate((x, 0, 0), (0, a, 0))), (0, a, 0), slot=3)
    for i, (r, h) in enumerate(((.34, .16), (.26, .16), (.18, .20))): m.join(cylinder(r, h, 24, bevel=.02), (0, 4.21 + (0, .16, .32)[i], 0), slot=3 if i % 2 == 0 else 2)
    m.join(sphere(.13, 20, 12), (0, 4.83, 0), slot=2)
    s.mesh("StarportPylon_L", m, ["DarkSteel", "MarbleGrey", "ArtDecoBrushedGold", "LampGlobe"], (-6.2, 0, 2.4), (0, 8, 0))
    s.instance("StarportPylon_L", "StarportPylon_R", (5.9, 0, .2), (0, -8, 0))

    # The skyline
    parts = ["MetropolisLimestone", "ArtDecoGoldWindows", "DarkWindow", "ArtDecoBrushedGold"]
    mast = lathe([(.42, 0), (.42, .5), (.36, .55), (.36, 1.2), (.40, 1.22), (.40, 1.3), (.28, 1.4), (.28, 2.0), (.31, 2.02), (.31, 2.1), (.16, 2.3), (.05, 2.5), (.035, 3.6), (0, 4.2)], 24, 0, crease=25)
    for p, a in around(12, .37): mast.join(box(.06, .52, .03, .006), (p[0], .62, p[2]), (0, a, 0), slot=1)
    kit_ = {"wide": Part(deco_side(5.0, 8.0, 8, 13, .30, 5, .42), parts), "slim": Part(deco_side(2.8, 6.0, 5, 10, .24, 8, .5), parts), "ledge": Part(setback(4.0, .9, .2), parts),
            "crown": Part(crown(), ["StarlinerMirrorChrome", "ArtDecoGoldWindows", "ArtDecoBrushedGold"]), "mast": Part(mast, ["MetropolisLimestone", "ArtDecoGoldWindows"])}
    tower(s, kit_, "ChryslerHeroTower_L", (-11.8, 0, -23), 14, [(6.4, 7.5, 0), (5.2, 6.5, 0), (3.9, 5.0, 1), (3.0, 3.0, 1)], True)
    tower(s, kit_, "EmpireHeroTower_R", (12.2, 0, -21), -16, [(7.0, 6.5, 0), (5.6, 7.5, 0), (4.2, 5.5, 0), (3.0, 3.0, 1)], False)
    tower(s, kit_, "DistantDecoSpire_C", (3.6, 0, -40), 6, [(6.4, 9, 0), (5.0, 7.5, 0), (3.4, 5.5, 1)], True)
    tower(s, kit_, "FarWestTower", (-25, 0, -34), 24, [(7.2, 9, 0), (5.6, 7, 0), (3.6, 4, 1)], False)
    back = [(-4.6, -47, 6.5, 13, 0), (-15.5, -50, 8, 17, 9), (14, -52, 8, 21, -6), (25, -44, 7.5, 16, -12), (33, -55, 9, 24, -9), (-34, -56, 9, 21, 12), (-44, -44, 8, 14, 20), (22, -31, 6, 10, -20), (-20.5, -23.5, 5, 7.5, 20), (9.5, -66, 9, 27, 0), (-9, -70, 9, 25, 0), (-31, -29, 6.5, 11.5, 30), (-40, -31, 8, 15, 35), (-52, -36, 9, 12, 40), (-49, -56, 9, 20, 30), (44, -46, 9, 18, -25)]
    for i, (x, z, w, h, a) in enumerate(back):
        g = Group(s, (x, 0, z), (0, a, 0))
        for p, b in around(4, w / 2):
            if b == 180: continue
            g.stock(kit_["wide"], f"SkylineBlock{i + 1}_{round(b) // 90 + 1}", (p[0], 0, p[2]), (0, b, 0), (w / 5, h / 8, 1))
        g.stock(kit_["ledge"], f"SkylineBlock{i + 1}_Ledge", (0, h, 0), scale=(w / 4, 1, w / 4))
        g.stock(kit_["crown" if i % 3 == 1 else "mast"], f"SkylineBlock{i + 1}_Top", (0, h + .6, 0), scale=w * .42)
    line = curve([(-5, .1), (-4.3, .8), (-2, 1.45), (.6, 1.5), (3.2, 1.1), (4.7, .45), (5, .08)])
    f = lambda u, v: (line(10 * v - 5) * cos(tau * u), line(10 * v - 5) * sin(tau * u), 10 * v - 5)
    m = seamed(f, 24, 14, [i / 12 for i in range(12)], [], .05, .03).join(box(.7, .5, 2.6, .1), (0, -1.95, .6), slot=1)
    for x in (-1, 1):
        for i in range(6): m.join(kit.box(.03, .2, .26), (x * .355, -1.75, -.4 + i * .4), slot=2)
    for a in range(4): m.join(box(.10, 1.5, 1.4, .02).bend(lambda x, y, z: (x, y, z - .4 * y)), rotate((0, .5, -3.7), (0, 0, 90 * a)), (0, 0, 90 * a), slot=1)
    s.mesh("SkyLiner", m, ["StarlinerMirrorChrome", "ArtDecoCrimsonTrim", "ArtDecoGoldWindows"], (-5.4, 17.8, -31), (0, 68, 0), .75)
    s.tool("configure_post_process", anamorphicGlare=.12, filmGrain=0, chromaticAberration=.02, vignetteIntensity=.22)
    s.fstop = 0.0
