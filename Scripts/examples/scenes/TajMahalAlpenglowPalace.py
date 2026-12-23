"""The Taj Mahal at dawn: marble facades with recessed arches and pierced screens, four minarets,
a long pool between cypresses, and the crown on its enamel pedestal in front."""
from scenes.parts_ancient import *

STONE, GOLD, GLOW, INK, SHADE = range(5)


def inlay(m, a, b, step, size, z):
    """A line of small inlaid diamonds with a dot between each pair."""
    n = max(1, round(hypot(b[0] - a[0], b[1] - a[1]) / step))
    for i in range(n):
        for t, s in ((i + .5, size), (i + 1, size * .35)):
            x, y = lerp(a[0], b[0], t / n), lerp(a[1], b[1], t / n)
            m.face([m.point(p) for p in ((x, y - s, z), (x + s, y, z), (x, y + s, z), (x - s, y, z))], INK)


def scroll(m, x, y, size, side, z):
    """An inlaid vine that curls into the corner above an arch."""
    for k, turn in ((1, 0), (.6, 1.9)):
        path = [(x + side * size * k * (1 - t * .85) * cos(turn + t * 7), y + size * k * (1 - t * .85) * sin(turn + t * 7), z) for t in (i / 18 for i in range(19))]
        m.join(tube(path, size * .045, 4, INK, caps=False))


def niche(w, h, outer_w, outer_h, deep, bands=1, door=False):
    """One bay of the facade: a pointed recess with a pierced screen at its back. The wall face is Z = 0."""
    m = Mesh()
    m.join(arch_panel(w, h, outer_w, outer_h, deep, .34, 9, STONE), (0, 0, -deep / 2))
    m.join(arch_trim(w, h, w * .055, .05, .34, 9, STONE))
    for k in range(bands):
        m.join(frame_trim(outer_w - .1 - k * .42, outer_h - .08 - k * .21, .05, .05, STONE))
    f = outer_w - .32
    if bands > 1:
        for a, b in (((-f / 2, .2), (-f / 2, outer_h - .2)), ((f / 2, .2), (f / 2, outer_h - .2)), ((-f / 2, outer_h - .19), (f / 2, outer_h - .19))):
            inlay(m, a, b, .17, .05, .006)
    for s in (-1, 1): scroll(m, s * w * .36, h * .985, w * .1, -s, .004)
    m.join(slab(w * 1.02, h * 1.02, SHADE, -deep))
    levels = ((.0, .52), (.60, .34)) if door else ((.12, .62),)
    for y, tall in levels:
        iw, ih = w * (.5 if door else .62), h * tall
        m.join(arch_panel(iw, ih, w * .9, ih * 1.1, .1, .34, 8, STONE), (0, h * y, -deep + .06))
        m.join(arch_trim(iw, ih, .04, .03, .34, 8, STONE), (0, h * y, -deep + .11))
        m.join(slab(iw, ih, GLOW, -deep + .015), (0, h * y, 0))
        m.join(lattice(iw, ih, iw / 5, .035, .03, STONE), (0, h * y, -deep + .05))
    return m


def face():
    """One of the four equal sides, without the cut corners. The body is 11.2 wide and the origin is its centre."""
    m = Mesh()
    m.join(niche(2.7, 5.0, 4.3, 6.7, 1.5, 3, True), (0, 0, 6.0))
    m.join(box(4.3, .22, .5, .03, 1), (0, 6.7, 5.8))
    for i in range(13): m.join(box(.2, .26, .1, .04, 1), (-1.98 + i * .33, 6.92, 5.95))
    for x in (-1, 1):
        m.join(box(2.0, .16, .3, .03, 1), (x * 3.13, 5.18, 5.55))
        m.join(guldasta(7.5), (x * 2.17, 0, 6.02)).join(guldasta(6.1), (x * 4.13, 0, 5.62))
        m.join(slab(.45, 6.7), (x * 2.15, 0, 5.75), (0, x * 90, 0))
    return m


def bay():
    """A lower or upper recess of the wings."""
    m = niche(1.3, 2.05, 2.02, 2.56, .85)
    return m.join(box(2.02, .06, .1), (0, 2.56, -.02))


def merlons():
    m = Mesh()
    for i in range(6): m.join(box(.18, .22, .1, .04, 1), (-.82 + i * .33, 0, 0))
    return m


def guldasta(h):
    """A thin corner shaft that ends in a flower bud."""
    m = lathe([(0, 0), (.14, 0), (.14, .22), (.09, .28), (.085, h - .5), (.13, h - .46), (.13, h - .4), (.08, h - .36), (.08, h - .2), (.15, h - .1), (.13, h + .08), (0, h + .22)], 10, STONE)
    return m.join(finial(.4, GOLD, sides=6), (0, h + .18, 0))


def crown():
    """Slots: 0 gold, 1 velvet, 2 jewel, 3 pearl."""
    m, r = Mesh(), .40
    m.join(lathe([(r * .93, .0), (r * 1.05, 0), (r * 1.06, .02), (r * 1.0, .035), (r * 1.0, .115), (r * 1.06, .13), (r * 1.05, .15), (r * .93, .15), (r * .93, 0)], 32, 0))
    m.join(lathe(spline([(r * .94, .1), (r * .92, .22), (r * .84, .36), (r * .5, .46), (0, .44)], 3), 24, 1, crease=180).bend(lambda x, y, z: (x * (1 + .03 * sin(8 * atan2(z, x))), y, z * (1 + .03 * sin(8 * atan2(z, x))))))
    for i, (p, turn) in enumerate(around(16, r * 1.02)):
        m.join(sphere(.027 if i % 2 else .036, 7, 4, 2 if i % 2 else 3).bend(lambda x, y, z: (x, y, z * .7)), (p[0], .075, p[2]), (0, turn, 0))
    for i, (p, turn) in enumerate(around(8, r * 1.0)):
        leaf = [(-.03, 0), (.03, 0), (.028, .05), (.085, .075), (.095, .125), (.05, .125), (.035, .14), (.03, .2), (0, .24), (-.03, .2), (-.035, .14), (-.05, .125), (-.095, .125), (-.085, .075), (-.028, .05)]
        m.join(prism(leaf, .03, 0), (p[0], .14, p[2]), (0, turn, 0))
        m.join(sphere(.026, 10, 6, 2), (p[0] * 1.05, .25, p[2] * 1.05))
    for i in range(4):
        a = pi / 4 * (2 * i + 1) - pi / 4
        path = [(rr * cos(a), y, rr * sin(a)) for rr, y in spline([(r * 1.02, .15), (r * 1.12, .32), (r * .95, .5), (r * .5, .585), (0, .56)], 4)]
        m.join(tube(path, .021, 6, 0))
        for q in path[1:-1:2]: m.join(sphere(.021, 7, 4, 3), (q[0] * 1.03, q[1] + .024, q[2] * 1.03))
    m.join(sphere(.065, 16, 9, 0), (0, .62, 0)).join(torus(.066, .009, 16, 5, 3), (0, .62, 0))
    return m.join(box(.03, .16, .025, .006, 1), (0, .68, 0)).join(box(.12, .03, .025, .006, 1), (0, .745, 0)).join(sphere(.02, 10, 6, 2), (0, .76, .014))


def cushion():
    """A square velvet cushion with cord and tassels. Slots: 0 velvet, 1 gold."""
    m = Mesh()
    def y(u, v): return ((1 - abs(u) ** 3) * (1 - abs(v) ** 3)) ** .45 * .12
    def at(u, v, s):
        k = .47 * (1 + .10 * u * u * v * v - .03 * (1 - u * u * v * v))
        return (u * k, .12 + s * y(u, v), -v * k)
    line = [sin(pi / 2 * (i / 6 - 1)) for i in range(13)]
    m.grid([[at(u, v, 1) for u in line] for v in line])
    m.grid([[at(u, v, -.9) for u in line] for v in line], flip=True)
    edge = [at(u, -1, 0) for u in line[:-1]] + [at(1, v, 0) for v in line[:-1]] + [at(-u, 1, 0) for u in line[:-1]] + [at(-1, -v, 0) for v in line[:-1]]
    m.join(tube(edge, .014, 6, 1, closed=True))
    for u in (-1, 1):
        for v in (-1, 1):
            c = at(u, v, 0)
            m.join(sphere(.026, 10, 6, 1), c)
            m.join(lathe([(0, -.15), (.03, -.15), (.022, -.05), (.012, -.02), (0, 0)], 10, 1), (c[0] + u * .012, c[1] - .01, c[2] - v * .012))
    return m


def lamp():
    """A bronze garden lantern on a post. Slots: 0 metal, 1 glass."""
    m = lathe(spline([(.22, 0), (.2, .06), (.1, .14), (.07, .3), (.045, .5), (.04, 1.6), (.06, 1.7), (.05, 1.78), (.14, 1.9)], 3) + [(0, 1.9)], 20, 0, crease=60)
    for p, turn in around(6, .15): m.join(box(.02, .42, .02), (p[0], 1.9, p[2]), (0, turn, 0))
    for p, turn in around(6, .13): m.join(box(.012, .42, .008), (p[0], 1.9, p[2]), (0, turn + 30, 0))
    m.join(cylinder(.115, .38, 18, slot=1), (0, 1.92, 0))
    m.join(lathe([(0, 2.30), (.21, 2.30), (.21, 2.33), (.15, 2.40), (.08, 2.52), (0, 2.54)], 6, 0, smooth=False))
    return m.join(finial(.2, 0, sides=8), (0, 2.52, 0))


def build(s):
    s.base(drop=["GrandTajMahal", "scene_create_reflection_pool", "CharbaghCourtyardFloor", "CloisonneCrownPedestal", "SovereignCoronationCrown",
                 "PoolLantern_L", "PoolLantern_R", "CharbaghCypress_L1", "CharbaghCypress_R1", "CharbaghCypress_L2", "CharbaghCypress_R2"],
           change={"PalaceRedSandstoneCourtyard": dict(baseColor=[.44, .19, .12, 1], roughness=.7, surfacePattern="venetianPlaster", patternScale=1.4),
                   "MakranaWhiteMarble": dict(baseColor=[.86, .82, .77, 1], roughness=.38, clearcoat=.2, surfacePattern="venetianPlaster", patternScale=.8),
                   "SanctuaryDawnIwanGlow": dict(emissive=[1.5, .72, .22]),
                   "MingCloisonnePlinth": dict(patternScale=3.4),
                   "CelestialLapisCushion": dict(baseColor=[.05, .06, .32, 1], roughness=.55, clearcoat=0.0, surfacePattern="none"),
                   "CrownRubyDiamondFire": dict(emissive=[.25, .01, .03], transmission=.5),
                   "CharbaghPoolWater": dict(baseColor=[.02, .08, .10, 1], surfacePattern="none"),
                   "GardenCypressFoliage": dict(baseColor=[.05, .16, .05, 1], doubleSided=True),
                   "AlpenglowDawnSun": dict(position=[20, 13, 16], target=[0, 4, -14], color=[1, .74, .5], intensity=6.5),
                   "DawnRoseSkyFill": dict(intensity=8.0),
                   "TajAlpenglowCam": dict(position=[-.5, 2.1, 8.6], target=[-.15, 4.75, -13.5])})
    s.tool("environment_set", ambientIntensity=.27, exposureStops=-.5)
    s.material("InkInlay", (.05, .06, .05), .25)
    s.material("MarbleShade", (.42, .36, .32), .6)
    s.material("SandstoneDark", (.34, .14, .09), .75, surfacePattern="venetianPlaster", patternScale=2.0)
    s.material("SandstonePale", (.52, .27, .17), .72, surfacePattern="venetianPlaster", patternScale=1.7)
    s.material("LawnGreen", (.10, .17, .045), .9)
    s.material("BladeLight", (.17, .30, .06), .6, doubleSided=True)
    s.material("Pearl", (.9, .87, .82), .15, clearcoat=1.0)
    s.material("Rose", (.62, .10, .16), .6, doubleSided=True)
    taj = ["MakranaWhiteMarble", "Mughal24kGoldFinial", "SanctuaryDawnIwanGlow", "InkInlay", "MarbleShade"]
    red = ["PalaceRedSandstoneCourtyard", "SandstonePale", "SandstoneDark"]
    cz, top = -16.5, 1.15

    s.mesh("GrandTajMahal", face(), taj, (0, top, cz))
    for i in (1, 2, 3): s.instance("GrandTajMahal", f"TajFace_{i}", (0, top, cz), (0, 90 * i, 0))
    n = 0
    for i in range(8):
        a = 45 * i
        c, d = cos(a * pi / 180), sin(a * pi / 180)
        for x, out in ((0, 6.86),) if i % 2 else ((-3.13, 5.6), (3.13, 5.6)):
            at = lambda y: (x * c + out * d, top + y, cz - x * d + out * c)
            for y in (0, 2.62):
                n += 1
                s.mesh("TajBay_1", bay(), taj, at(y), (0, a, 0)) if n == 1 else s.instance("TajBay_1", f"TajBay_{n}", at(y), (0, a, 0))
            s.mesh("TajMerlons_1", merlons(), taj[0], at(5.34), (0, a, 0)) if n == 2 else s.instance("TajMerlons_1", f"TajMerlons_{n // 2}", at(5.34), (0, a, 0))
            if i % 2: s.mesh("TajCornice_1", box(2.1, .16, .3, .03, 1), taj[0], at(5.18), (0, a, 0)) if i == 1 else s.instance("TajCornice_1", f"TajCornice_{i}", at(5.18), (0, a, 0))
    crownwork = Mesh()
    crownwork.join(prism([(5.5, -4), (5.5, 4), (4, 5.5), (-4, 5.5), (-5.5, 4), (-5.5, -4), (-4, -5.5), (4, -5.5)], .1), (0, 5.2, 0), (-90, 0, 0))
    drum = [(2.9, 5.2), (2.9, 6.2), (2.65, 6.35), (2.4, 6.4), (2.37, 7.8), (2.5, 7.88), (2.53, 8.0), (2.45, 8.08), (2.37, 8.1), (2.37, 8.35), (2.55, 8.42), (2.55, 8.52), (0, 8.52)]
    crownwork.join(lathe(drum, 40, 0, crease=25))
    for p, turn in around(24, 2.38):
        crownwork.join(arch_trim(.42, 1.0, .04, .03, .34, 4), (p[0], 6.6, p[2]), (0, turn, 0))
        crownwork.join(prism([(0, -.07), (.05, 0), (0, .07), (-.05, 0)], .02, INK), (p[0], 8.22, p[2]), (0, turn, 0))
    crownwork.join(lotus(2.4, .36, 24), (0, 8.52, 0)).join(lotus(.62, .3, 16), (0, 12.72, 0), scale=(1, -1, 1)).join(finial(1.9, GOLD, True), (0, 13.0, 0))
    s.mesh("TajCrownwork", crownwork, taj, (0, top, cz))
    s.mesh("TajGreatDome", onion(2.38, 1.03, 32, 2), taj[0], (0, top + 8.52, cz))
    s.modifier("TajGreatDome", "subdivide", levels=1)
    for i in range(4):
        at = (3.55 * (1 if i % 2 else -1), top + 5.2, cz + 3.55 * (1 if i < 2 else -1))
        s.mesh("TajKiosk_0", chhatri(1.0, 3.7, 8), taj, at) if i == 0 else s.instance("TajKiosk_0", f"TajKiosk_{i}", at)
    for i in range(4):
        at = (8.9 * (1 if i % 2 else -1), top, cz + 8.3 * (1 if i < 2 else -1))
        s.mesh("TajMinaret_0", minaret(9.2, .5, 2, sides=20, course=.42, kiosk=False), taj, at) if i == 0 else s.instance("TajMinaret_0", f"TajMinaret_{i}", at)
        s.instance("TajKiosk_0", f"TajMinaretTop_{i}", (at[0], top + 9.2 * .78, at[2]), scale=(.38, .6, .38))

    terrace = Mesh()
    terrace.join(box(20.4, .16, 19.2, .03, 1), (0, top - .16, 0)).join(box(20.0, top - .16, 18.8), (0, 0, 0)).join(box(20.5, .14, 19.3, .03, 1))
    for i in range(20):
        x = -9.5 + i
        if abs(x) > 1.6: terrace.join(arch_trim(.62, .66, .05, .04, .34, 6), (x, .15, 9.4)).join(frame_trim(.9, .8, .04, .04), (x, .14, 9.4))
    terrace.join(stairs(2.8, 6, top / 6, .3, 0, .02, .28), (0, 0, 11.2))
    s.mesh("TajTerrace", terrace, taj[0], (0, 0, cz))
    s.mesh("TajTerraceFloor", paved(20.2, 3.6, .8, 5, 2), [taj[0], taj[4]], (0, top + .012, cz + 7.6))

    s.mesh("CharbaghCourtyardFloor", heightfield(160, 120, lambda x, z: -.09, 4, 4), "LawnGreen", (0, 0, -30))
    s.mesh("GardenWalk", paved(2.0, 14.2, .62, 3), red, (2.95, 0, .9)); s.instance("GardenWalk", "GardenWalk_L", (-2.95, 0, .9), (0, 180, 0))
    s.mesh("GardenForecourt", paved(30, 1.7, .7, 8), red, (0, 0, -5.75))
    s.mesh("GardenFront", paved(16, 2.4, .7, 9), red, (0, 0, 7.6))
    pool = Mesh()
    for x in (-1, 1): pool.join(box(.34, .3, 11.2, .05, 2), (x * 1.78, -.14, 0)).join(box(.03, .5, 11), (x * 1.6, -.5, 0))
    for z in (-1, 1): pool.join(box(3.9, .3, .34, .05, 2), (0, -.14, z * 5.6)).join(box(3.3, .5, .03), (0, -.5, z * 5.43))
    s.mesh("GrandTajMahal_ReflectionPoolRim", pool, taj[0], (0, 0, .75))
    s.mesh("GrandTajMahal_ReflectionPool", water(3.4, 11.2, .003, 1.1, 24), "CharbaghPoolWater", (0, .06, .75))

    s.mesh("LawnPatch", grass(2.6, 2.6, 850, .12, 4), ["GardenCypressFoliage", "BladeLight"], (5.3, -.09, 4))
    n = 0
    for x in (-1, 1):
        for i in range(6):
            for k in range(3):
                n += 1
                if n > 1: s.instance("LawnPatch", f"LawnPatch_{n}", (x * (5.3 + k * 2.55), -.09, 6.0 - i * 2.2), (0, 90 * (n % 4), 0))
    kerb = Mesh().join(box(.12, .16, 14, .03, 1))
    s.mesh("LawnKerb_R", kerb, "SandstonePale", (4.02, -.08, .8)); s.instance("LawnKerb_R", "LawnKerb_L", (-4.02, -.08, .8))
    s.mesh("CharbaghCypress_R1", cypress(3.3, .42, 3, 2800, .25), ["CypressBark", "BladeLight", "GardenCypressFoliage"], (4.75, -.05, -4.2))
    names = {("L", 0): "CharbaghCypress_L1", ("R", 1): "CharbaghCypress_R2", ("L", 1): "CharbaghCypress_L2"}
    for side, sx in (("R", 1), ("L", -1)):
        for i in range(5):
            if (side, i) != ("R", 0):
                s.instance("CharbaghCypress_R1", names.get((side, i), f"CharbaghCypress_{side}{i + 1}"), (sx * 4.75, -.05, -4.2 + i * 2.1), (0, i * 77 + 30 * sx, 0), (1, 1 + .06 * (i % 3), 1))
    s.mesh("GardenTree", light_tree(height=6, seed=5, leaves=1200, leaf=.31, spread=.46), ["CypressBark", "BladeLight", "GardenCypressFoliage"], (14.5, -.1, -12))
    for i, (x, z, k) in enumerate(((17, -7, .9), (-15, -11, 1), (-18.5, -6.5, .85), (19, -17, 1.2), (-20, -17, 1.15), (23, -11, 1.1), (-24, -12, 1.2), (15, -26, 1.2), (-15.5, -27, 1.1), (22, -27, 1.3), (-23, -28, 1.3))):
        s.instance("GardenTree", f"GardenTree_{i}", (x, -.1, z), (0, i * 67, 0), k); s.instance("GardenTree", f"GardenCanopy_{i}", (x, -.1, z), (0, i * 67 + 100, 0), k * .97); s.instance("GardenTree", f"GardenCrown_{i}", (x, -.1, z), (0, i * 67 + 215, 0), k * .94)
    s.mesh("RoseBush", bush(.34, 2, 420, .08, .8, 2), ["CypressBark", "GardenCypressFoliage", "Rose"], (4.75, -.08, -3.1))
    for i in range(1, 10): s.instance("RoseBush", f"RoseBush_{i}", (4.75 * (1 if i % 2 else -1), -.08, -3.1 + (i // 2) * 2.1), (0, i * 50, 0), .9 + .05 * (i % 3))

    s.mesh("PoolLantern_R", lamp(), [taj[1], taj[2]], (3.55, 0, -1.3)); s.instance("PoolLantern_R", "PoolLantern_L", (-3.55, 0, -1.3))
    s.instance("PoolLantern_R", "PoolLantern_R2", (3.55, 0, -5.2)); s.instance("PoolLantern_R", "PoolLantern_L2", (-3.55, 0, -5.2))
    r = .62
    plinth = lathe([(0, 0), (r * 1.15, 0), (r * 1.15, .08)] + spline([(r * 1.1, .1), (r * 1.08, .15), (r * .92, .19), (r * .9, .23)], 3), 40, 1)
    plinth.join(lathe([(r * .9, .23), (r * .9, .70)], 40, 0))
    plinth.join(lathe(spline([(r * .9, .70), (r * .94, .74), (r * 1.05, .77), (r * 1.1, .81)], 3) + [(r * 1.1, .86), (0, .86)], 40, 1))
    s.mesh("CloisonneCrownPedestal", plinth, ["MingCloisonnePlinth", taj[1]], (-2.75, 0, 2.6))
    s.mesh("CrownCushion", cushion(), ["CelestialLapisCushion", taj[1]], (-2.75, .85, 2.6), (0, 22, 0))
    s.mesh("SovereignCoronationCrown", crown(), [taj[1], "CelestialLapisCushion", "CrownRubyDiamondFire", "Pearl"], (-2.75, 1.06, 2.6), (0, 26, 0))
