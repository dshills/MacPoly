"""A mountain-top observatory at twilight: a ribbed copper dome with an open slit, a brass refractor on its pier,
and a marble terrace where an armillary orrery turns around a dispersive crystal."""
from .parts_space import *

DOME = (-1.35, -2.3)
ORB = (.62, 1.62, .95)
GEOMETRY = ["SummitMountains", "ObservatoryDeck", "DeckBrassRing", "ObservatoryDrum", "ObservatoryDome", "TelescopeTube", "TelescopeLensRim", "TerraceArch", "ColLeft", "ColRight",
            "OrreryPedestal", "ArmillaryOuter", "ArmillaryMid", "ArmillaryInner", "MoonSun", "MoonCyan"]


def deck_mesh(r=5.4):
    """Ring paving with a brass star. Slots: 0 and 1 dark stone, 2 brass, 3 marble."""
    rng, m = random.Random(3), Mesh()
    f = lambda u, v: (v * cos(tau * u), 0, -v * sin(tau * u))
    m.join(cylinder(r, .5, 96, bevel=.03), (0, -.56, 0), slot=3).join(cylinder(r - .1, .03, 96), (0, -.045, 0), slot=2)
    rings = [1.72, 2.4, 3.15, 3.95, 4.75, r - .06]
    for k, (a, b) in enumerate(zip(rings, rings[1:])):
        n = (16, 24, 24, 32, 32)[k]
        m.join(plates(f, [(i + .5 * (k % 2)) / n for i in range(n + 1)], [a, b], (0, -9, 0), .008, .022, 4, 1, slot=lambda i, j: 3 if k == 4 else rng.randrange(2)))
    for k in range(16):
        a, wide = tau * k / 16, k % 2 == 0
        tip, side = 1.66 if wide else 1.25, .30 if wide else .22
        for sign, slot in ((-1, 2 if wide else 3), (1, 0)):
            p = [(0, .006, 0), (side * cos(a + sign * .38) * 1.6, .006, side * sin(a + sign * .38) * 1.6), (tip * cos(a), .006, tip * sin(a))]
            ids = [m.point(q) for q in p]
            m.face(ids if sign > 0 else ids[::-1], slot)
    m.join(band(1.69, .05, .02, 0, 96, 2))
    return m


def drum_mesh(r=2.05, h=1.9):
    """Slots: 0 and 1 marble, 2 brass, 3 lit glass, 4 dark door wood."""
    rng, m = random.Random(9), Mesh()
    f = lambda u, v: (r * cos(tau * u), v, -r * sin(tau * u))
    m.join(cylinder(r - .02, h, 72), slot=1)
    courses = [.22 + (h - .52) * i / 6 for i in range(7)]
    openings = [(-90 - 18, 8, 0, 1.45), (-90 + 34, 6.5, .62, 1.38), (-90 - 66, 6.5, .62, 1.38), (-90 + 82, 6.5, .62, 1.38)]
    def blocked(u, y0, y1):
        a = u * 360 % 360
        return any(abs((a - c + 180) % 360 - 180) < w + 2.2 and y1 > lo + .03 and y0 < hi + .02 for c, w, lo, hi in openings)
    for j, (a, b) in enumerate(zip(courses, courses[1:])):
        n = 30
        us = [(i + .5 * (j % 2)) / n for i in range(n + 1)]
        m.join(plates(f, us, [a, b], (0, a, 0), .025, .014, 2, 1, slot=lambda i, k: rng.randrange(2), keep=lambda i, k: not blocked((us[i] + us[i + 1]) / 2, a, b)))
    m.join(lathe([(r, 0), (r + .14, 0), (r + .14, .10), (r + .10, .13), (r + .08, .19), (r + .03, .22), (r, .22)], 56, 0, crease=30))
    m.join(lathe([(r, h - .30), (r + .04, h - .30), (r + .05, h - .24), (r + .10, h - .20), (r + .12, h - .12), (r + .19, h - .08), (r + .20, h - .02), (r + .16, h), (r - .12, h)], 56, 0, crease=30))
    for p, a in around(60, r + .085): m.join(kit.box(.055, .06, .06), (p[0], h - .205, p[2]), (0, a, 0))
    m.join(torus(r + .06, .025, 72, 7), (0, h + .015, 0), slot=2)
    for c, w, lo, hi in openings:
        turned = c + 90
        q = rotate((0, 0, r - .06), (0, turned, 0))
        half = r * sin(w * pi / 180)
        a = Mesh().join(arch(half * 2, hi - lo, .10, .22, 14), (0, 0, .06))
        a.join(box(.16, .22, .28, .015), (0, hi - lo - .02, .06), slot=1)
        glass = [(half * cos(pi * i / 16), hi - lo - half + half * sin(pi * i / 16)) for i in range(17)]
        pane = prism([(half, 0)] + glass + [(-half, 0)], .02)
        a.join(pane, (0, 0, .05), slot=4 if lo == 0 else 3)
        if lo == 0:
            for x in (-.5, .5):
                for y, t in ((.12, .42), (.66, .42)): a.join(box(half * .72, t, .03, .01), (x * half, y, .07), slot=4)
            a.join(kit.box(.012, hi - .1, .035), (0, 0, .07), slot=2).join(torus(.05, .008, 20, 6), (.07, .62, .11), (90, 0, 0), slot=2)
            for y in (.2, .95):
                for x in (-1, 1): a.join(box(half * .6, .035, .015, .004), (x * half * .66, y, .092), slot=2)
            a.join(box(half * 2 + .5, .07, .42, .012), (0, 0, .22))
        else:
            for x in (-.33, .33): a.join(kit.box(.018, hi - lo - .08, .03), (x * half, 0, .07), slot=2)
            for y in (.2, .42, .6): a.join(kit.box(half * 1.95, .016, .03), (0, y, .07), slot=2)
            a.join(box(half * 2 + .34, .06, .26, .012), (0, -.06, .08))
        m.join(a, (q[0], lo, q[2]), (0, turned, 0))
    return m


def pedestal():
    """Slots: 0 marble, 1 brass."""
    m = lathe([(0, 0), (.62, 0), (.62, .07), (.56, .09), (.54, .13), (.44, .17), (.36, .24), (.32, .36), (.33, .47), (.40, .55), (.50, .59), (.55, .60), (.55, .66), (0, .66)], 56, 0, crease=28)
    for i in range(16):
        a = 360 * i / 16
        m.join(tube([rotate((0, y, z), (0, a, 0)) for y, z in ((.17, .45), (.24, .372), (.36, .332), (.47, .342), (.55, .41))], .018, 6), slot=0)
    m.join(torus(.565, .014, 56, 6), (0, .63, 0), slot=1).join(cylinder(.20, .05, 36, bevel=.012), (0, .66, 0), slot=1)
    m.join(lathe([(0, .7), (.06, .7), (.10, .72), (.05, .77), (.035, .82), (.055, .85), (.03, .88), (0, .88)], 24, 1, crease=60))
    return m


def build(s):
    s.spp = 560  # pale marble at night, grainy at the usual count
    s.base(drop=GEOMETRY, change={
        "ObsidianFloor": {"baseColor": [.045, .055, .085, 1], "roughness": .22, "clearcoat": .6}, "StarlightMarble": {"baseColor": [.62, .60, .57, 1], "roughness": .45},
        "AntiquedBrass": {"baseColor": [.80, .55, .22, 1], "roughness": .26}, "DomeCopper": {"baseColor": [.13, .34, .29, 1], "metallic": .45, "roughness": .5},
        "SunCoreGlow": {"emissive": [2.6, 1.4, .4]}, "NebulaCyan": {"emissive": [.3, 1.2, 1.9]},
        "SpectralOrreryCore": {"translation": list(ORB), "radius": .20, "crownHeight": .10, "pavilionDepth": .17},
        "OrreryWarmKey": {"position": [2.3, 2.9, 2.9], "intensity": 24}, "StarlightRim": {"position": [-8, 9, 5], "intensity": 2.2},
        "ObservatoryHeroCam": {"position": [2.7, 2.35, 7.6], "target": [-.25, 1.95, -1.0], "focalLengthMM": 32}})
    s.material("ObsidianLight", (.085, .10, .14), .3, .1, clearcoat=.5)
    s.material("MarbleWarm", (.50, .47, .43), .5)
    s.material("CopperDark", (.10, .22, .19), .5, .5)
    s.material("DomeInside", (.10, .07, .05), .8)
    s.material("LampGlow", (1, .74, .4), .3, emissive=[2.0, 1.1, .4])
    s.material("DoorOak", (.13, .06, .028), .5, surfacePattern="woodGrain", patternScale=5)
    s.material("TubeBlue", (.03, .05, .11), .3, .3, clearcoat=.6)
    s.material("Steel", (.5, .51, .54), .3, 1)
    s.material("LensGlass", (.10, .16, .26), .03, .5, clearcoat=1)
    s.material("Paper", (.66, .57, .42), .85)
    s.material("LeafLight", (.11, .23, .07), .6, doubleSided=True)
    s.material("LeafDark", (.04, .12, .05), .65, doubleSided=True)
    s.material("BookRed", (.26, .04, .035), .6)

    # Mountains below and behind the terrace
    def range_(x, z):
        far = smoothstep(-9, -34, z)
        return -7.5 + far * 21 * (.48 + .68 * ridged(x * .052 + 2.1, z * .052, 0, 7, 23)) * (.80 + .20 * smoothstep(4, 26, abs(x - 5))) + .8 * fbm(x * .4, z * .4, 0, 5, 4)
    def snow(p):
        x, y, z = p
        slope = hypot(range_(x + .5, z) - range_(x - .5, z), range_(x, z + .5) - range_(x, z - .5))
        return min((y + 2.2 * noise(x * .3, z * .3, 0, 6) + .8) * .4, 1.45 + .9 * noise(x * .5, z * .5, 0, 16) - slope)
    s.mesh("SummitMountains", split_bent(cut(fan(range_, -7, -80, 26, 88, 46, 32, 1.35), snow, 1), 1.1), ["AlpineCliff", "SnowCap"])
    s.modifier("SummitMountains", "subdivide", levels=2)
    s.modifier("SummitMountains", "displace", strength=.6, noiseScale=.45, octaves=8)

    s.mesh("ObservatoryDeck", deck_mesh(), ["ObsidianFloor", "ObsidianLight", "AntiquedBrass", "StarlightMarble"], (0, 0, 0))
    s.mesh("DeckBrassRing", torus(5.28, .028, 96, 6), "AntiquedBrass", (0, .02, 0))
    first = None
    for i in range(12):
        if i in (0, 1, 11): continue
        if first: s.instance(first, f"Balustrade{i + 1}", rot=(0, 30 * i, 0))
        else: first = s.mesh("Balustrade3", balustrade(5.12, 30, 5), "StarlightMarble", rot=(0, 30 * i, 0))

    x, z = DOME
    s.mesh("ObservatoryDrum", drum_mesh(), ["StarlightMarble", "MarbleWarm", "AntiquedBrass", "LampGlow", "DoorOak"], (x, 0, z))
    turned = (0, -24, 0)
    s.mesh("ObservatoryDome", slit_dome(2.03), ["DomeCopper", "CopperDark", "AntiquedBrass", "DomeInside"], (x, 1.93, z), turned)
    g = Group(s, (x, 2.55, z), turned)
    g.mesh("TelescopeTube", refractor(3.4, .20), ["AntiquedBrass", "TubeBlue", "LensGlass", "Steel"], rot=(0, 0, -46))
    g.mesh("TelescopeLensRim", torus(.246, .018, 44, 7), "AntiquedBrass", rotate((0, 2.176, 0), (0, 0, -46)), (0, 0, -46))
    pier = Mesh().join(cylinder(.26, 1.9, 24, .18), (0, -2.45, 0)).join(cylinder(.16, .5, 24, bevel=.02), (0, -.25, -.25), (90, 0, 0)).join(cylinder(.05, 1.0, 14), (0, 0, -.2), (-90, 0, 0)).join(cylinder(.17, .16, 24, bevel=.02), (0, 0, -.95), (-90, 0, 0))
    g.mesh("TelescopePier", pier, "Steel")
    s.tool("object_add_light", name="DomeLamp", kind="point", position=[x + .2, 2.2, z + .3], color=[1, .62, .3], intensity=9, range=5, castsShadows=True)

    # Terrace architecture
    m = Mesh()
    for q in (-1.12, 1.12):
        m.join(box(.42, .30, .56, .02), (q, 0, 0)).join(box(.32, 1.50, .46, .015), (q, .30, 0)).join(box(.40, .07, .54, .015), (q, 1.80, 0)).join(box(.46, .06, .60, .015), (q, 1.87, 0))
        m.join(box(.18, 1.1, .012, .004), (q, .5, .234))
    wedges = 15
    for i in range(wedges):
        a = pi * (i + .5) / wedges
        key = i == wedges // 2
        stone = box(.36 if not key else .46, 2 * 1.10 * sin(pi / 2 / wedges) - .012, .46 if not key else .56, .014)
        stone.bend(lambda px, py, pz: (px, (py - .115) * (1 + px * .72), pz))
        m.join(stone, (1.12 * cos(a), 1.93 + 1.12 * sin(a), 0), (0, 0, a * 180 / pi), slot=1 if i % 3 == 1 else 0)
    m.join(tube([(1.34 * cos(pi * i / 32), 1.93 + 1.34 * sin(pi * i / 32), .20) for i in range(33)], .035, 7))
    s.mesh("TerraceArch", m, ["StarlightMarble", "MarbleWarm"], (2.75, .008, -1.75), (0, -28, 0))
    col = slim_column(2.45, .17)
    col.join(lathe([(0, 2.45), (.10, 2.45), (.05, 2.50), (.04, 2.56), (.15, 2.62), (.16, 2.66), (0, 2.66)], 28, 1, crease=50)).join(sphere(.13, 24, 14), (0, 2.76, 0), slot=2)
    for i in range(4): col.join(tube([rotate((0, 2.76 + .145 * sin(b), .145 * cos(b)), (0, 90 * i, 0)) for b in (pi * (k / 10 - .4) * .9 for k in range(11))], .008, 5), slot=1)
    s.mesh("ColLeft", col, ["StarlightMarble", "AntiquedBrass", "LampGlow"], (-3.75, .008, .75))
    s.instance("ColLeft", "ColRight", (4.45, .008, -2.35), (0, 40, 0))

    # The orrery
    s.mesh("OrreryPedestal", pedestal(), ["StarlightMarble", "AntiquedBrass"], (ORB[0], .008, ORB[2]))
    m = band(.92, .10, .022, 72)
    for p, a in around(4, .90, .4):
        m.join(tube([(p[0], -.01, p[2]), (p[0] * 1.02, -.18, p[2] * 1.02), (p[0] * .80, -.42, p[2] * .80), (p[0] * .42, -.60, p[2] * .42), (p[0] * .30, -.74, p[2] * .30), (p[0] * .15, -.80, p[2] * .15)], [.016, .022, .024, .024, .022, .02], 9))
        m.join(sphere(.032, 14, 8), (p[0] * 1.02, -.18, p[2] * 1.02)).join(sphere(.024, 12, 8), (p[0], .02, p[2]))
    s.mesh("OrreryHorizon", m, ["AntiquedBrass", "TubeBlue"], ORB)
    s.mesh("ArmillaryOuter", band(.80, .060, .022, 60), ["AntiquedBrass", "TubeBlue"], ORB, (72, 15, 0))
    s.mesh("ArmillaryMid", band(.66, .050, .020, 48), ["AntiquedBrass", "TubeBlue"], ORB, (62, -32, 18))
    s.mesh("ArmillaryInner", band(.50, .042, .018, 36), ["AntiquedBrass", "TubeBlue"], ORB, (-42, 50, 28))
    sun, moon = (.34, .20, .30), (-.52, .30, .20)
    m = Mesh()
    axis = rotate((0, 1, 0), (18, 22, 10))
    for sign in (-1, 1):
        m.join(tube([mul(axis, sign * .22), mul(axis, sign * .80)], .010, 8)).join(sphere(.026, 14, 8), mul(axis, sign * .80)).join(cylinder(.03, .02, 14, .012), mul(axis, sign * .20), (18, 22, 10))
    for p in (sun, moon):
        flatten = (p[0] * .4, p[1] + .10, p[2] * .4)
        m.join(tube([mul(axis, .30), flatten, add(p, (0, .02, 0)), p], .007, 7))
    s.mesh("OrreryArms", m, "AntiquedBrass", ORB)
    s.mesh("MoonSun", sphere(.075, 24, 14), "SunCoreGlow", add(ORB, sun))
    s.mesh("MoonCyan", sphere(.055, 20, 12), "NebulaCyan", add(ORB, moon))

    # Reading table, books, chart and planters
    m = Mesh().join(cylinder(.36, .035, 48, bevel=.01), (0, .70, 0)).join(lathe([(0, 0), (.05, .0), (.035, .2), (.055, .36), (.03, .5), (.06, .70), (0, .7)], 20, crease=80))
    for i in range(3): m.join(tube([rotate(q, (0, 120 * i, 0)) for q in ((0, .22, .02), (0, .16, .16), (0, .03, .25), (0, .02, .31))], .02, 8))
    pages = Mesh()
    for side in (-1, 1): pages.grid([[(side * (.005 + .15 * t), .757 + .030 * sin(pi * min(1, t * 1.5)) * (1 - t * .5), z_) for t in (i / 8 for i in range(9))] for z_ in (-.11, .11)], slot=1, flip=side > 0)
    m.join(pages).join(box(.33, .014, .24, .004), (0, .735, 0), slot=2)
    for i, (w, slot) in enumerate(((.20, 2), (.18, 3), (.16, 2))): m.join(box(w, .034, .14, .006), (.05 + i * .01, .735 + i * .035, -.22), (0, 14 * i, 0), slot=slot).join(box(w * .95, .026, .142), (.055 + i * .01, .739 + i * .035, -.22), (0, 14 * i, 0), slot=1)
    for i in range(2): m.join(cylinder(.018, .34, 14), (-.24, .754 + .0 * i, -.12 + i * .04), (90, 0, 0), slot=1)
    s.mesh("ChartTable", m, ["DoorOak", "Paper", "BookRed", "TubeBlue"], (-1.75, .008, 1.55), (0, 24, 0))
    pot = lathe([(0, 0), (.15, 0), (.17, .03), (.15, .06), (.22, .30), (.25, .36), (.25, .40), (.21, .40), (.20, .35), (0, .35)], 36, crease=35)
    s.mesh("Planter1", pot, "StarlightMarble", (-2.95, .008, 1.5))
    s.mesh("Laurel1", bush(.30, 4, 700, .075, 1.0), ["DoorOak", "LeafLight", "LeafDark"], (-2.95, .33, 1.5))
    for i, (px, pz, k) in enumerate(((1.0, -1.55, .9), (3.75, -.65, 1.0))):
        s.instance("Planter1", f"Planter{i + 2}", (px, .008, pz), (0, 0, 0), k)
        s.instance("Laurel1", f"Laurel{i + 2}", (px, .33 * k, pz), (0, 100 * i + 60, 0), k)

    s.tool("animation_create_turntable", mode="spinObject", object="ArmillaryMid", frameCount=96, fps=24, clipName="CelestialOrbit")
    s.tool("environment_set", preset="imperialTwilight", ambientIntensity=.5, exposureStops=0.0, hdriBackgroundBlur=0.0, hdriVisibleInBackground=True)
    s.tool("configure_atmosphere", fogDensity=.012, fogColor=[.16, .17, .30], fogHeightFalloff=.12, fogBaseHeight=-4.0, fogStartDistance=9.0, fogMaxOpacity=.75)
    s.fstop, s.focus = 0.0, 6.5
