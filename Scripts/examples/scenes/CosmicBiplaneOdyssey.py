"""A crimson aerobatic biplane with a nine-cylinder engine, ribbed fabric wings and full rigging banks over a mirror sea,
past a leaded-glass Tiffany beacon on a rocky island, beneath a nebula sky."""
from .parts_space import *
from scenes.parts_landmark import night_sky

GEOMETRY = ["StarlightSea", "AstralPromontory", "BeaconPlinth", "TiffanySkyBeacon", "HorizonSpire_L", "HorizonSpire_R", "CrimsonNebulaBiplane"]


def half_wing():
    """The right half of a wing from X = 0 to 3.75. Slots: 0 red, 1 cream."""
    plain = wing((0, 0, .60, -.60), (3.75, .10, .60, -.60), .13)
    def f(u, v):
        x, y, z = plain(u, v)
        k = sqrt(max(0, 1 - (max(0, v - .85) / .1501) ** 2)) if v > .85 else 1
        return (x, .10 * v + (y - .10 * v) * max(.12, k) * (1 / .35 * .35 + 1.1 * v * .5), z * max(.05, k))
    ribs = [i / 15 for i in range(1, 15)]
    flap = chord_u(.74)
    def slot(u, v): return 1 if .66 < v < .74 or .76 < v < .785 else 0
    return seamed(f, 32, 15, [], ribs, .024, -.011, slot=slot).join(tube([mix(f(flap, v), f(flap, v), 0) for v in (i / 14 * .38 + .5 for i in range(15))], .007, 5), slot=1)


def fuselage():
    """Slots: 0 red, 1 cream, 2 dark, 3 leather."""
    f = body([(-3.05, .035, .10, .08, .16, 2.6), (-2.2, .13, .17, .20, .10, 3), (-1.0, .29, .27, .34, .04, 3.4), (.0, .37, .34, .42, .02, 3.6), (.9, .40, .36, .44, .0, 3.2), (1.55, .43, .41, .43, .0, 2.3)])
    def slot(u, v): return 1 if (abs((u + .25) % .5 - .25) < .028 and v < .93) or .945 < v < .965 else 0
    m = seamed(f, 32, 20, [.09, .17, .33, .41, .6, .75, .9], [.22, .42, .72, .88], .012, -.006, slot=slot)
    for z, r in ((-.62, .235), (.10, .235)):
        rim = [(r * .98 * cos(a), .335 + .03 * cos(2 * a) * 0 + (.012 if z > 0 else -.02), z + r * 1.15 * sin(a)) for a in (tau * i / 28 for i in range(28))]
        m.join(tube(rim, .030, 8, closed=True), slot=3)
        m.join(cylinder(r * .97, .012, 28), (0, .345 if z > 0 else .305, z), scale=(1, 1, 1.13), slot=2)
        shield = Mesh()
        rows = [[(sin(t) * .24, .36 + h * (1 - .25 * abs(t)), z + .27 + .06 * (cos(t) - 1) * 2 - h * .5) for t in (i / 10 * 2.4 - 1.2 for i in range(11))] for h in (0, .20)]
        shield.grid(rows)
        m.join(shield, slot=4).join(tube(rows[1], .009, 6), slot=2).join(tube(rows[0], .009, 6), slot=2)
    return m


def pilot():
    """Head and shoulders. Slots: 0 leather, 1 skin, 2 goggles, 3 scarf."""
    m = Mesh().join(sphere(.115, 24, 16), scale=(.9, 1.08, 1)).join(sphere(.092, 20, 12), (0, -.022, .034), scale=(.86, .95, .95), slot=1)
    m.join(sphere(.022, 10, 6), (0, -.03, .128), slot=1)
    for x in (-.04, .04): m.join(cylinder(.032, .022, 18, bevel=.005), (x, .022, .102), (90, 0, 0), slot=2)
    m.join(torus(.112, .010, 28, 6), (0, .022, .004), slot=0)
    m.join(torus(.075, .035, 24, 8), (0, -.13, 0), slot=3).join(loops([(-.11, .2, .10, 0, -.24, 2.6), (.10, .2, .10, 0, -.24, 2.6)], 24), slot=0)
    rows = [[(.05 + .05 * sin(t * 9 + k * .5) * t + .02 * k, -.12 + .06 * sin(t * 7) * t - .10 * t + k * .05, -.08 - .85 * t) for t in (i / 18 for i in range(19))] for k in (-1, 0, 1)]
    return m.grid(rows, slot=3) and m


def engine():
    """A nine-cylinder radial engine that faces +Z. Slots: 0 aluminium, 1 dark steel, 2 exhaust, 3 red cowl."""
    m = Mesh()
    face = lambda part, at=(0, 0, 0), slot=None: m.join(Mesh().join(part, at).bend(lambda x, y, z: (x, -z, y)), slot=slot)
    face(lathe([(0, 0), (.17, 0), (.19, .03), (.19, .15), (.15, .20), (.10, .26), (.07, .34), (0, .34)], 36, crease=25))
    one = cylinder(.058, .20, 12)
    for i in range(7): one.join(cylinder(.086 - .002 * i, .010, 14), (0, .02 + i * .024, 0))
    one.join(box(.13, .05, .13, .015), (0, .195, 0)).join(cylinder(.022, .035, 8), (-.03, .24, .02), slot=1).join(cylinder(.022, .035, 8), (.03, .24, .02), slot=1)
    for x in (-.03, .03): one.join(tube([(x, .24, .05), (x * .8, -.03, .085)], .007, 5), slot=1)
    for i in range(9): m.join(one, rotate((0, .175, .09), (0, 0, 40 * i)), (0, 0, 40 * i))
    m.join(bolt_ring(9, .15, .011).bend(lambda x, y, z: (x, -z, y)), (0, 0, .175), slot=1)
    cowl = lathe([(.47, -.16), (.475, .0), (.47, .14), (.44, .22), (.415, .235), (.405, .21), (.43, .12), (.445, 0), (.45, -.16), (.47, -.16)], 56, 3, crease=80)
    face(cowl)
    m.join(torus(.44, .022, 56, 7).bend(lambda x, y, z: (x, -z, y)), (0, 0, -.13), slot=2)
    for x in (-1, 1): m.join(bent([(x * .30, -.32, -.13), (x * .34, -.42, -.25), (x * .33, -.44, -.95)], .035, .08, 5, 10), slot=2)
    return m


def propeller():
    """Slots: 0 wood, 1 brass, 2 steel."""
    m = Mesh()
    for side in (0, 180):
        rows = []
        for i in range(17):
            t = i / 16
            r, w = .05 + .98 * t, (.055 + .055 * sin(pi * min(1, t * 1.15 + .05))) * (1 if t < .93 else sqrt(max(.04, 1 - ((t - .93) / .075) ** 2)))
            twist, thick = (58 - 40 * t) * pi / 180, .030 * (1 - .72 * t)
            ring = []
            for k in range(12):
                a = tau * k / 12
                p, q = w * cos(a), thick * sin(a) * (1 + .35 * cos(a))
                ring.append((p * cos(twist) - q * sin(twist), r, p * sin(twist) + q * cos(twist)))
            rows.append(ring)
        b = Mesh()
        ids = b.grid(rows, True, 0, True, True)
        for k in range(12 * 16):
            if k >= 12 * 14: b.slots[k] = 1
        b.face(ids[-1][::-1], 1)
        m.join(b, rot=(0, 0, side))
    m.join(cylinder(.085, .10, 28, bevel=.015), (0, 0, -.05), (90, 0, 0), slot=2)
    return m.join(lathe([(.10, 0), (.10, .03), (.075, .12), (.03, .18), (0, .19)], 28, 2, crease=60), (0, 0, .02), (90, 0, 0)).join(cylinder(.07, .16, 20), (0, 0, -.2), (90, 0, 0), slot=2)


def biplane(s, at, rot):
    g = Group(s, at, rot)
    g.mesh("CrimsonNebulaBiplane", fuselage(), ["CrimsonEnamelWing", "CreamPaint", "CockpitDark", "PilotLeather", "WindscreenGlass"])
    g.mesh("RadialEngine", engine(), ["PolishedRadialAlum", "DarkSteel", "ExhaustSteel", "CrimsonEnamelWing"], (0, 0, 1.68))
    g.mesh("Propeller", propeller(), ["PropellerWood", "BrassTip", "PolishedRadialAlum"], (0, 0, 2.08), (0, 0, 32))
    g.mesh("Pilot", pilot(), ["PilotLeather", "Skin", "GoggleGlass", "SilkScarf"], (0, .60, -.62), (0, 0, 0), 1.12)
    upper, lower = (0, 1.12, .62), (0, -.36, .28)
    g.mesh("UpperWing_R", half_wing(), ["CrimsonEnamelWing", "CreamPaint"], upper)
    g.copy("UpperWing_R", "UpperWing_L", upper, scale=(-1, 1, 1))
    g.copy("UpperWing_R", "LowerWing_R", lower)
    g.copy("UpperWing_R", "LowerWing_L", lower, scale=(-1, 1, 1))
    m = Mesh()
    def strut(a, b, w=.062): m.join(aim(cylinder(.5, length(sub(b, a)), 12).bend(lambda x, y, z: (x * w * .42, y, z * w * (1 + .35 * sin(pi * y / max(.01, length(sub(b, a))))))), a, b))
    def wire(a, b): m.join(tube([a, b], .0055, 4), slot=1)
    for x in (-1, 1):
        for q in (2.35,):
            top, low = [(x * q, 1.15, .62 + d) for d in (.34, -.32)], [(x * q, -.26, .28 + d) for d in (.34, -.32)]
            strut(low[0], top[0]); strut(low[1], top[1]); strut(low[1], top[0], .045)
            root_top, root_low = [(x * .42, 1.10, .62 + d) for d in (.34, -.32)], [(x * .38, -.30, .28 + d) for d in (.34, -.32)]
            for k in (0, 1):
                wire(root_low[k], top[k]); wire(root_top[k], low[k]); wire(add(root_low[k], (0, 0, -.05)), add(top[k], (0, 0, -.05)))
            wire(low[0], top[1])
        for a, b in (((x * .36, .30, .95), (x * .42, 1.08, .96)), ((x * .34, .32, .28), (x * .42, 1.08, .30)), ((x * .36, .30, .95), (x * .42, 1.08, .30))): strut(a, b, .05)
        axle = (x * .78, -1.08, 1.02)
        strut((x * .32, -.38, 1.28), axle, .06); strut((x * .32, -.40, .55), axle, .06)
        wire((x * .32, -.40, .9), (-x * .74, -1.05, 1.02))
        wire((x * .04, .55, -2.72), (x * .95, .20, -2.62)); wire((x * .10, -.02, -2.55), (x * .95, .16, -2.62))
        wire((x * .24, .30, -.9), (x * .03, .56, -2.86)); wire((x * .30, .1, -.8), (x * .12, .20, -2.86))
        for q in ((x * 3.70, 1.22, .75), (x * 3.70, -.26, .41)): m.join(sphere(.035, 12, 8), q, slot=2)
    strut((-.80, -1.08, 1.02), (.80, -1.08, 1.02), .05)
    strut((0, -.02, -2.55), (0, -.26, -2.86), .035)
    g.mesh("StrutsAndWires", m, ["SprucePaint", "PolishedRadialAlum", "NavBeaconAmber"])
    f = wing((0, 0, .42, -.40), (1.12, 0, .05, -.36), .055)
    g.mesh("Tailplane_R", seamed(f, 26, 9, [], [i / 6 for i in range(1, 6)], .018, -.006, slot=lambda u, v: 1 if v > .86 else 0), ["CrimsonEnamelWing", "CreamPaint"], (.02, .18, -2.62))
    g.copy("Tailplane_R", "Tailplane_L", (-.02, .18, -2.62), scale=(-1, 1, 1))
    f = wing((0, 0, .50, -.46), (.86, 0, -.02, -.44), .06)
    g.mesh("RudderFin", seamed(f, 26, 9, [], [.25, .5, .75], .018, -.006, slot=lambda u, v: 1 if .42 < v < .62 else 0).bend(lambda x, y, z: (-y, x, z)), ["CrimsonEnamelWing", "CreamPaint"], (0, .20, -2.66))
    disc = lathe([(0, -.045), (.20, -.03), (.21, 0), (.20, .03), (0, .045)], 32, 1, crease=40)
    tyre = Mesh().join(torus(.255, .058, 40, 10)).join(disc).join(cylinder(.035, .14, 14, bevel=.006), (0, -.07, 0), slot=2)
    g.mesh("LandingWheel_R", tyre.bend(lambda x, y, z: (y, -x, z)), ["TyreRubber", "CrimsonEnamelWing", "PolishedRadialAlum"], (.84, -1.08, 1.02))
    g.copy("LandingWheel_R", "LandingWheel_L", (-.84, -1.08, 1.02))


def beacon(s, at):
    g = Group(s, at)
    m = Mesh()
    for i, (r, h) in enumerate(((2.05, .16), (1.78, .16), (1.50, .16))):
        f = lambda u, v, r=r, y=.16 * i: (r * cos(tau * u), y + h * v, r * sin(tau * u))
        m.join(cylinder(r - .02, h, 48, bevel=.01), (0, .16 * i, 0), slot=1).join(plates(f, [k / 18 for k in range(19)], [0, 1], (0, .1, 0), .02, .014, 3, 1))
    m.join(cylinder(1.46, .02, 48), (0, .48, 0))
    g.mesh("BeaconPlinth", m, ["SanctuaryMarble", "MarbleShadow"])
    # Bronze tree: a fluted trunk that flares into roots and carries the shade on a ring
    m = Mesh()
    line = curve([(0, .62), (.05, .55), (.12, .30), (.25, .17), (.5, .125), (.8, .13), (.92, .17), (1, .10)])
    rows = [[(line(j / 26) * (1 + .13 * cos(6 * a + 1.2 * j / 26) * (1.3 - j / 26)) * cos(a), 2.15 * j / 26, line(j / 26) * (1 + .13 * cos(6 * a + 1.2 * j / 26) * (1.3 - j / 26)) * sin(a)) for a in (tau * i / 36 for i in range(36))] for j in range(27)]
    m.grid(rows, True, flip=True)
    m.join(cylinder(.72, .06, 48, bevel=.02), (0, -.02, 0)).join(torus(.30, .03, 40, 8), (0, 2.10, 0))
    for i in range(6):
        a = 60 * i
        m.join(tube([rotate(p, (0, a, 0)) for p in ((0, 1.7, .10), (0, 1.95, .22), (0, 2.08, .50), (0, 2.16, .82), (0, 2.12, 1.18))], [.04, .035, .03, .024, .018], 7))
        m.join(sphere(.10, 18, 12), rotate((0, 2.02, .58), (0, a + 30, 0)), slot=1).join(cylinder(.05, .10, 14, .03), rotate((0, 2.10, .58), (0, a + 30, 0)))
        m.join(tube([rotate((0, 1.95 - .0 * i, .0), (0, a, 0)), rotate((0, 2.18, .58), (0, a + 30, 0))], .014, 6))
    g.mesh("LanternBronze", m, ["AntiqueBronzeBase", "BulbGlow"], (0, .50, 0))
    shape = curve([(0, 1.46), (.10, 1.47), (.30, 1.38), (.55, 1.10), (.80, .66), (1, .22)])
    rise = curve([(0, 0), (.10, .10), (.30, .40), (.55, .74), (.80, .98), (1, 1.10)])
    f = lambda u, v: (shape(v) * cos(tau * u), rise(v), shape(v) * sin(tau * u))
    def colour(i, j, rng):
        if j == 0: return 5
        if j <= 3:
            k = (i + (j % 2) * 2) % 8
            return 0 if k in (2, 3, 4) and j == 2 else 1 if k in (1, 5) or (k == 3 and j != 2) else rng.choice((2, 2, 3))
        return rng.choice((4, 4, 5)) if j <= 5 else rng.choice((3, 4, 5))
    m = leaded(f, 40, 9, (0, .3, 0), .30, .020, .012, 6, 4, colour)
    g.mesh("TiffanySkyBeacon", m, ["GlassRose", "GlassCrimson", "GlassLeaf", "GlassTeal", "GlassHoney", "GlassAmber"], (0, 2.52, 0))
    m = lathe([(shape(i / 14) - .004, rise(i / 14)) for i in range(15)] + [(shape(1 - i / 14) - .03, rise(1 - i / 14) - .01) for i in range(15)], 48, 0, crease=60)
    m.join(torus(1.47, .03, 72, 8)).join(lathe([(.25, 1.08), (.26, 1.13), (.16, 1.18), (.05, 1.24), (.075, 1.30), (.03, 1.38), (0, 1.44)], 28, 0, crease=60))
    for p, a in around(36, 1.47): m.join(sphere(.028, 6, 4), (p[0], -.055, p[2]))
    g.mesh("ShadeLeading", m, "AntiqueBronzeBase", (0, 2.52, 0))


def build(s):
    s.base(drop=GEOMETRY, change={
        "StarlightMirrorSea": {"surfacePattern": "none", "roughness": .05}, "CrimsonEnamelWing": {"baseColor": [.52, .018, .035, 1], "metallic": .05, "roughness": .30, "clearcoat": .7, "clearcoatRoughness": .08},
        "PolishedRadialAlum": {"surfacePattern": "none", "roughness": .24}, "AntiqueBronzeBase": {"surfacePattern": "none", "baseColor": [.27, .16, .08, 1], "roughness": .38},
        "NavBeaconAmber": {"emissive": [2, 1.2, .4]}, "ObsidianSkyIsland": {"surfacePattern": "none", "baseColor": [.095, .085, .105, 1], "roughness": .9},
        "SanctuaryMarble": {"patternScale": 2.5, "roughness": .35, "clearcoat": .2},
        "TiffanyBeaconCoreLight": {"position": [5.4, 5.35, -6.8], "intensity": 26}, "TiffanyShadeFill": {"intensity": 4},
        "CosmicOdysseyCam": {"position": [1.4, 3.2, 8.9], "target": [.75, 4.35, -4.5]}})
    night_sky(s, 5)
    for name, c, rough, metal in (("CreamPaint", (.72, .62, .44), .4, 0), ("CockpitDark", (.03, .022, .018), .8, 0), ("PilotLeather", (.17, .075, .032), .6, 0), ("DarkSteel", (.12, .125, .14), .4, .9),
                                  ("ExhaustSteel", (.30, .20, .15), .42, .9), ("PropellerWood", (.30, .12, .045), .28, 0), ("BrassTip", (.85, .60, .24), .25, 1), ("Skin", (.55, .32, .22), .6, 0),
                                  ("GoggleGlass", (.35, .24, .10), .1, .7), ("SprucePaint", (.46, .27, .12), .4, 0), ("TyreRubber", (.025, .025, .028), .75, 0), ("MarbleShadow", (.20, .19, .22), .8, 0),
                                  ("WetRock", (.03, .03, .04), .5, 0), ("DrySlope", (.075, .105, .05), .95, 0)):
        s.material(name, c, rough, metal)
    s.material("SilkScarf", (.80, .74, .62), .6, doubleSided=True)
    s.material("WindscreenGlass", (.8, .9, .95), .02, transmission=.95, ior=1.1, doubleSided=True)
    s.material("BulbGlow", (1, .85, .55), .3, emissive=[3.2, 2.1, .9])
    for name, c in (("GlassRose", (.90, .28, .42)), ("GlassCrimson", (.72, .05, .09)), ("GlassLeaf", (.16, .50, .14)), ("GlassTeal", (.06, .42, .48)), ("GlassHoney", (1, .66, .22)), ("GlassAmber", (.95, .42, .07))):
        s.material(name, c, .16, clearcoat=.8, emissive=[v * .85 for v in c])
    s.material("GrassBlade", (.12, .19, .08), .7, doubleSided=True)
    s.material("GrassBladeDark", (.06, .11, .07), .7, doubleSided=True)
    s.material("PineBark", (.10, .06, .04), .9)
    s.material("PineNeedle", (.045, .11, .08), .7, doubleSided=True)

    s.mesh("StarlightSea", fan(swell(.075, 1.7, 4), 7, -170, 14, 150, 44, 52, 2.4), "StarlightMirrorSea")
    s.modifier("StarlightSea", "subdivide", levels=2)
    rocky = [(2, lambda h, steep, k: min(.36 + .22 * k - steep, h - .30 - .1 * k)), (1, lambda h, steep, k: .05 + .03 * k - h)]
    steps = [(-.6, 6.6), (0, 6.2), (.25, 6.0), (.55, 5.5), (.9, 5.2), (1.3, 4.95), (1.6, 4.6), (2.0, 4.4), (2.35, 4.2), (2.65, 3.95), (2.95, 3.75), (3.15, 3.5), (3.30, 3.2), (3.36, 2.7)]
    island = crag(steps, 11, 66, .30, (1.05, 1), .05, rocky, 2.6)
    s.mesh("AstralPromontory", island, ["ObsidianSkyIsland", "WetRock", "DrySlope"], (5.6, 0, -7.2))
    ground = lambda x, z: height_at(island, x - 5.6, z + 7.2)
    s.modifier("AstralPromontory", "subdivide", levels=2)
    s.modifier("AstralPromontory", "displace", strength=.16, noiseScale=1.5, octaves=6)
    spire = [(-.5, 5.2), (0, 4.9), (.6, 4.4), (1.4, 3.9), (2.2, 3.4), (3.0, 3.0), (3.9, 2.6), (4.8, 2.1), (5.7, 1.75), (6.6, 1.25), (7.4, .8), (8.0, .35)]
    for k, (name, at, seed, size) in enumerate((("HorizonSpire_L", (-15, 0, -27), 23, 1.0), ("HorizonSpire_R", (18.5, 0, -34), 41, 1.25))):
        s.mesh(name, crag(spire, seed, 48, .55, (1.15, .9), .10, rocky, 2.2), ["ObsidianSkyIsland", "WetRock", "DrySlope"], at, (0, 40 * k, 0), size)
        s.modifier(name, "subdivide", levels=2)
        s.modifier(name, "displace", strength=.35, noiseScale=.9, octaves=6)
    for k, (x, z, size, a) in enumerate(((-22, -58, .8, 60), (-6.5, -62, .55, 200), (6, -90, .9, 130), (-9.8, -20, .22, 10), (32, -60, 1.3, 90))):
        s.instance("HorizonSpire_L" if k % 2 else "HorizonSpire_R", f"SeaStack{k + 1}", (x, 0, z), (0, a, 0), size)

    beacon(s, (5.4, 3.30, -6.8))
    biplane(s, (-1.45, 4.10, -1.0), (-9, 52, -18))
    # A winding path from a small jetty up to the lamp
    line = [(4.35, -4.75), (4.0, -3.9), (3.1, -3.3), (2.6, -2.6), (2.9, -1.9), (2.6, -1.1)]
    path = [mix((*p, 0), (*q, 0), i / 6) for p, q in zip(line, line[1:]) for i in range(6)]
    first, low = None, 9
    for i, (p, q) in enumerate(zip(path, path[1:])):
        low = min(low, ground(p[0], p[1]) + .02)
        if low < .15: break
        at, turned = (p[0], low - .22, p[1]), (0, atan2(q[0] - p[0], q[1] - p[1]) * 180 / pi, 0)
        if first: s.instance(first, f"PathStep{i + 1}", at, turned, (1, 1, 1))
        else: first = s.mesh("PathStep1", box(.85, .30, .30, .025), "MarbleShadow", at, turned)
        shore = p
    m = Mesh()
    for i in range(11): m.join(box(.80, .045, .15, .008), (0, .20, i * .17), (0, (i * 37 % 5 - 2) * .6, 0))
    for x in (-.34, .34):
        m.join(box(.08, .09, 1.9, .01), (x, .11, .85))
        for z in (.35, 1.0, 1.65): m.join(cylinder(.05, 1.3, 10, bevel=.01), (x * 1.12, -.75, z), slot=1)
    m.join(cylinder(.012, .5, 8), (.38, .5, 1.65), slot=2).join(box(.11, .16, .11, .015), (.38, .98, 1.65), slot=3).join(cylinder(.09, .05, 8, .02), (.38, 1.14, 1.65), slot=2)
    s.mesh("IslandJetty", m, ["SprucePaint", "PineBark", "AntiqueBronzeBase", "BulbGlow"], (shore[0], 0, shore[1] - .1), (0, -10, 0))
    m = pine(1.9, 5, 15, .24, 4)
    pines = [(7.9, -7.8, 1.0), (8.35, -6.7, .75), (7.3, -9.0, 1.15), (3.05, -8.3, .85), (1.9, -5.4, .7), (8.9, -4.3, .8), (7.0, -2.9, .62), (9.6, -5.2, 1.0), (1.2, -7.2, .9)]
    for i, (x, z, k) in enumerate(pines):
        if i: s.instance("IslandPine1", f"IslandPine{i + 1}", (x, ground(x, z) - .08, z), (0, 80 * i, 0), k)
        else: s.mesh("IslandPine1", m, ["PineBark", "PineNeedle"], (x, ground(x, z) - .08, z))
    rng, count = random.Random(8), 0
    tuft = grass(.62, .62, 105, .19, 3)
    for _ in range(420):
        x, z = 5.6 + rng.uniform(-5.6, 5.4), -7.2 + rng.uniform(-3.5, 5.9)
        y = ground(x, z)
        slope = max(abs(ground(x + a, z + b) - y) / 1.6 for a, b in ((.4, 0), (-.4, 0), (0, .4), (0, -.4)))
        if y < .9 or slope > .30 or (x - 5.4) ** 2 + (z + 6.8) ** 2 < 4.6 or min((x - p[0]) ** 2 + (z - p[1]) ** 2 for p in path) < .25: continue
        count += 1
        if count == 1: s.mesh("IslandGrass1", tuft, ["GrassBlade", "GrassBladeDark"], (x, y - .05, z))
        else: s.instance("IslandGrass1", f"IslandGrass{count}", (x, y - .05, z), (0, rng.uniform(0, 360), 0), rng.uniform(.8, 1.35))
        if count == 110: break
    spots = []
    while len(spots) < 46:
        x, z = 5.6 + rng.uniform(-6.2, 6), -7.2 + rng.uniform(-2, 6.6)
        y = ground(x, z)
        if y > .1 and (x - 5.4) ** 2 + (z + 6.8) ** 2 > 5 and min((x - p[0]) ** 2 + (z - p[1]) ** 2 for p in path) > .3: spots.append((x, y, z, min(.5, .07 * rng.paretovariate(1.2))))
    stones(s, "IslandRock", "ObsidianSkyIsland", spots, 3, 9, 31)
    s.tool("configure_post_process", anamorphicGlare=.08, filmGrain=0, chromaticAberration=.02, vignetteIntensity=.18)
    s.fstop = 0.0
