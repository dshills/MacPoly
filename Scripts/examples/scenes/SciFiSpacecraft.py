"""A parked interceptor with panel lines, mirrored cranked wings, ion engines, a framed canopy and landing gear.
Every part is a closed solid, so the STL of the ship can be printed."""
from .parts_space import *


def both(m):
    return Mesh().join(m).join(m, scale=(-1, 1, 1))


def wing_mesh():
    f = wing((.30, .66, 1.0, -1.32), (2.3, .58, -.78, -1.42), .085, (.36, -.05, -1.36))
    top, flap, mid = chord_u(.10), chord_u(.76), chord_u(.42)
    def seam(kind, i, t):
        if kind == "u": return t > .06 and (i not in (1, 2) or .1 < t < .9)
        q = (1 + cos(tau * t)) / 2
        return q > .1 and (i % 2 == 0 or q > .42)
    def slot(u, v):
        q = (1 + cos(tau * u)) / 2
        if q < .1: return 2
        if q > .76 and .1 < v < .86: return 1
        if .64 < v < .69 or .715 < v < .73: return 2
        return 1 if (.42 < q < .76 and v < .3) or (q < .42 and .3 < v < .5) else 0
    return seamed(f, 36, 28, [top, mid, flap, 1 - flap, 1 - mid, 1 - top], [.1, .3, .5, .7, .86], .007, .007, seam, slot, groove=3)


def fin_mesh():
    f = wing((0, 0, .34, -.42), (.62, 0, -.18, -.52), .05)
    m = seamed(f, 28, 14, [chord_u(.72), 1 - chord_u(.72)], [.3, .8], .006, .005, slot=lambda u, v: 1 if v > .8 else 0, groove=2)
    return m.bend(lambda x, y, z: (-y, x, z))


def nacelle():
    m = Mesh()
    out = [(0, -.66), (.19, -.66), (.215, -.65), (.225, -.60), (.225, -.3), (.215, -.29), (.215, -.27), (.225, -.26), (.24, .05), (.24, .2),
           (.23, .21), (.23, .23), (.24, .24), (.235, .42), (.215, .58), (.20, .62), (.185, .62), (.175, .56), (.165, .40), (0, .40)]
    m.join(lathe(tight(out), 40, 0, crease=180))
    for i in range(18):
        a = 360 * i / 18
        petal = box(.066, .22, .014, .005, 1).bend(lambda x, y, z: (x * (1 - y * 1.0), y, z - y * y * .9))
        m.join(petal, rotate((0, .46, .238), (0, a, 0)), (0, a, 0), slot=1)
    for y in (-.45, -.10, .34): m.join(torus(.232, .010, 40, 6), (0, y, 0), slot=2)
    for i in range(10):
        a = 360 * i / 10
        m.join(box(.05, .2, .02, .005, 1), rotate((0, -.24 + .16, .236), (0, a, 0)), (0, a, 0), slot=1)
    return solid(m.bend(lambda x, y, z: (x, z, -y)))


def ion_core():
    m = Mesh()
    m.join(cylinder(.168, .05, 48, bevel=.01))
    for r in (.045, .095, .145): m.join(torus(r, .009, 48, 8), (0, .062, 0), slot=1)
    for i in range(6):
        a = tau * i / 6
        m.join(bar((.02 * cos(a), .062, .02 * sin(a)), (.17 * cos(a), .062, .17 * sin(a)), .007, 6), slot=1)
    m.join(lathe([(0, .04), (.045, .05), (.032, .11), (0, .15)], 24), slot=1)
    return solid(m.bend(lambda x, y, z: (x, z, -y)))


def cannon():
    m = lathe(tight([(0, -.5), (.05, -.49), (.062, -.42), (.062, -.05), (.05, 0), (.036, .02), (.036, .36), (.046, .37), (.046, .46), (.036, .47), (.024, .47), (.022, .36), (0, .36)], .003), 24, 0, crease=180)
    for i in range(6):
        y = .07 + i * .042
        m.join(torus(.038, .007, 24, 6), (0, y, 0), slot=1)
    for i in range(8):
        a = 360 * i / 8
        m.join(box(.012, .26, .012, .003, 1), rotate((0, -.36, .062), (0, a, 0)), (0, a, 0), slot=1)
    return solid(m.bend(lambda x, y, z: (x, -z, y)))


def leg(height):
    """A landing leg with its foot at Y = 0. Slots: 0 dark metal, 1 bright piston, 2 white."""
    m = Mesh()
    m.join(lathe([(0, 0), (.12, 0), (.13, .012), (.125, .03), (.05, .045), (.035, .07), (0, .07)], 36, 0, crease=40))
    m.join(cylinder(.022, height * .55, 20), (0, .05, 0), slot=1)
    m.join(cylinder(.036, height * .62, 24, bevel=.006), (0, height * .42, 0), slot=0)
    m.join(torus(.038, .008, 24, 8), (0, height * .44, 0), slot=2)
    m.join(beam((0, .1, .03), (0, height * .3, .10), .022, .012, .003), slot=2).join(beam((0, height * .3, .10), (0, height * .5, .035), .022, .012, .003), slot=2)
    m.join(beam((0, height * .55, -.02), (0, height * 1.02, -.24), .024, .024, .004), slot=0)
    return solid(m)


def deck(s):
    """The landing pad and ground equipment. The StudioStage_ prefix keeps them out of the STL."""
    s.material("DeckPlate", (.085, .09, .10), .5, .6)
    s.material("DeckPlateWorn", (.12, .125, .135), .42, .6)
    s.material("DeckPaint", (.62, .45, .08), .6)
    s.material("PadLight", (1, .75, .4), .3, emissive=[2.6, 1.5, .5])
    s.material("WallLight", (.7, .9, 1), .3, emissive=[1.3, 2.0, 2.6])
    s.material("CrateGreen", (.13, .17, .13), .55, .2)
    rng, m = random.Random(4), Mesh()
    rings = [.0, .75, 1.5, 2.25, 3.0, 3.6]
    m.join(cylinder(3.74, .05, 96, bevel=.02), (0, -.09, 0), slot=2)
    for a, b in zip(rings, rings[1:]):
        n = 6 if a == 0 else 12 if a < 1.5 else 24
        f = lambda u, v: (v * cos(tau * u), -.045, -v * sin(tau * u))
        lines = [i / n + (.5 / n if a in (.75, 2.25) else 0) for i in range(n + 1)]
        if a == 0: continue
        m.join(plates(f, lines, [a, b], (0, -9, 0), .03, .022, 96 // n, 1, slot=lambda i, j: rng.randrange(2)))
    m.join(cylinder(.738, .03, 48, bevel=.004), (0, -.045, 0), slot=1)
    f = lambda u, v: (v * cos(tau * u), -.0145, -v * sin(tau * u))
    m.join(plates(f, [i / 48 for i in range(49)], [3.12, 3.24], (0, -9, 0), .002, .0, 2, 1, slot=lambda i, j: 3, keep=lambda i, j: i % 2 == 0))
    m.join(plates(f, [i / 24 for i in range(25)], [1.04, 1.1], (0, -9, 0), .002, .0, 4, 1, slot=lambda i, j: 3, keep=lambda i, j: i % 6 != 5))
    for p, a in around(24, 3.44, .13):
        m.join(cylinder(.045, .02, 12), (p[0], -.015, p[2]), slot=2).join(cylinder(.03, .006, 10), (p[0], .005, p[2]), slot=4)
    s.mesh("StudioStage_LandingPad", m, ["DeckPlate", "DeckPlateWorn", "GunMetal", "DeckPaint", "PadLight"])

    m = Mesh()
    m.join(box(.62, .34, .40, .03, 2), (0, .13, 0)).join(box(.56, .05, .34, .015, 1), (0, .47, 0), slot=1)
    for x in (-1, 1):
        for z in (-1, 1): m.join(cylinder(.085, .05, 28, bevel=.012), (x * .2, .085, z * .21 - .025), (90, 0, 0), slot=1).join(cylinder(.045, .06, 20, bevel=.006), (x * .2, .085, z * .21 - .03), (90, 0, 0), slot=2)
    m.join(box(.22, .16, .012, .004, 1), (-.13, .26, .20), slot=1).join(greebles(.5, .3, 9, .07, 3, 1), (0, .52, 0), slot=2)
    for i in range(3): m.join(cylinder(.02, .012, 14), (.1 + i * .06, .36, .20), (90, 0, 0), slot=3 if i else 2)
    m.join(bent([(-.3, .3, 0), (-.5, .32, 0), (-.5, .55, 0)], .012, .06, 5, 8), slot=2)
    s.mesh("StudioStage_PowerCart", m, ["DeckPaint", "CarbonPlate", "GunMetal", "PadLight"], (-1.62, 0, 1.02), (0, 28, 0))
    hose = curve([(0, .3), (.3, .02), (.8, .015), (1, .56)])
    s.mesh("StudioStage_PowerHose", tube([(lerp(-1.36, -.30, t) + .10 * sin(9 * t), hose(t), lerp(.85, .62, t) + .22 * sin(pi * t)) for t in (i / 60 for i in range(61))], .018, 8), "CarbonArmor")
    m = box(.5, .3, .34, .02, 1)
    for x in (-.17, .17): m.join(box(.035, .308, .348, .006, 1), (x, 0, 0), slot=1)
    m.join(box(.08, .05, .02, .004, 1), (0, .18, .172), slot=1).join(box(.46, .012, .345, .003, 1), (0, .225, 0), slot=1)
    s.mesh("StudioStage_Crate", m, ["CrateGreen", "GunMetal"], (-2.35, 0, .55), (0, 12, 0))
    s.instance("StudioStage_Crate", "StudioStage_Crate2", (-2.42, .31, .53), (0, -9, 0), .8)
    s.instance("StudioStage_Crate", "StudioStage_Crate3", (-2.5, 0, 1.05), (0, 71, 0), .9)

    # A curved hangar wall behind the pad
    m, r, half = Mesh(), 9.0, 15 * pi / 180
    f = lambda u, v: (r * sin((u - .5) * 2 * half), v, -r * cos((u - .5) * 2 * half))
    m.grid([[mul(f(i / 6, y), 1.006)[:1] + (y,) + mul(f(i / 6, y), 1.006)[2:] for i in range(7)] for y in (-.1, 6.6)], slot=1)
    m.join(plates(f, [0, .2, .5, .8, 1], [0, .5, 1.9, 2.5, 4.2, 6.4], (0, 3, 60), .05, .05, 2, 1, slot=lambda a, b: 0 if (a + b) % 3 else 2))
    m.join(armor(.34, 6.5, .42, .05, .8), rotate((0, -.09, -r + .1), (0, 15, 0)), (0, 15, 0), slot=2).join(box(.07, 4.2, .05, .01), rotate((0, .6, -r + .30), (0, 15, 0)), (0, 15, 0), slot=3)
    m.join(tube([f(i / 6, 2.2) for i in range(7)], .07, 8), slot=4).join(tube([add(f(i / 6, 2.38), (0, 0, .04)) for i in range(7)], .035, 6), slot=4)
    for k, turned in enumerate((20, 50, -10, -40, 80, -70)):
        if k: s.instance("StudioStage_HangarWall", f"StudioStage_HangarWall{k + 1}", (0, 0, 0), (0, turned, 0))
        else: s.mesh("StudioStage_HangarWall", m, ["DeckPlate", "PanelGap", "DeckPlateWorn", "WallLight", "GunMetal"], (0, 0, 0), (0, turned, 0))


def build(s):
    s.tool("scene_new", template="empty", name="SciFiSpacecraft")
    s.material("HullWhite", (.70, .73, .77), .34, .25, clearcoat=.5, clearcoatRoughness=.18)
    s.material("HullGrey", (.36, .39, .44), .42, .35)
    s.material("CarbonArmor", (.075, .085, .105), .36, .55)
    s.material("CarbonPlate", (.13, .145, .175), .48, .5)
    s.material("PanelGap", (.018, .02, .024), .8)
    s.material("SignalOrange", (.86, .22, .025), .3, .1, clearcoat=.7, clearcoatRoughness=.12)
    s.material("GunMetal", (.30, .31, .34), .3, .95)
    s.material("BurntNozzle", (.36, .27, .24), .34, .95)
    s.material("CanopyGlass", (.45, .70, .88), .015, 0, transmission=1.0, ior=1.25)
    s.material("CockpitBlack", (.03, .032, .036), .7)
    s.material("SeatLeather", (.24, .10, .05), .6)
    s.material("DisplayGlow", (.2, .8, 1), .3, emissive=[.3, 1.3, 1.8])
    s.material("IonGlow", (.25, .88, 1), .1, emissive=[.55, 2.6, 4.2])

    hull = body([(-1.75, .28, .19, .15, .70, 3.4), (-1.2, .35, .26, .19, .70, 3.2), (-.4, .37, .29, .21, .70, 3.0),
                 (.45, .33, .25, .20, .69, 2.8), (1.3, .24, .17, .155, .665, 2.5), (2.1, .15, .10, .10, .635, 2.1)])
    us, vs = [.06, .16, .34, .44, .56, .69, .81, .94], [.1, .25, .4, .56, .7, .86]
    def seam(kind, i, t):
        if kind == "v": return i in (1, 3, 5) or (t > .5) == (i % 4 == 0) or .16 < t < .34
        return {0: t < .7, 3: t < .7, 1: .1 < t < .56, 2: .1 < t < .56}.get(i, .25 < t < .86)
    def slot(u, v):
        if .15 < u < .35 and .49 < v < .80: return 4
        if .70 < v < .735 or .75 < v < .76: return 2
        if u > .5 and .25 < v < .86 and .56 < u < .94: return 1
        if (u < .06 or .44 < u < .5 or u > .94) and .4 < v < .56: return 1
        return 1 if .16 < u < .34 and .1 < v < .4 else 0
    s.mesh("FuselageCore", seamed(hull, 40, 36, us, vs, .008, .008, seam, slot, groove=3), ["HullWhite", "HullGrey", "SignalOrange", "PanelGap", "CockpitBlack"])

    nose = body([(2.09, .152, .102, .102, .635, 2.1), (2.35, .118, .082, .082, .628, 2), (2.75, .062, .046, .046, .615, 2), (2.96, .02, .018, .018, .61, 2), (3.0, .008, .008, .008, .61, 2)])
    m = seamed(nose, 40, 16, [.0, .5], [.12, .5], .006, .005, slot=lambda u, v: 1 if v > .82 else 0, groove=2)
    m.join(bar((0, .61, 2.98), (0, .61, 3.3), .006, 8), slot=1).join(bar((0, .61, 3.05), (0, .61, 3.14), .011, 10), slot=1)
    s.mesh("NoseCone", m, ["SignalOrange", "GunMetal", "PanelGap"])

    canopy = body([(.02, .05, .05, .04, .86, 2.2), (.2, .17, .19, .06, .865, 2.2), (.55, .205, .27, .08, .84, 2.2), (1.0, .175, .20, .08, .79, 2.2), (1.45, .09, .06, .05, .745, 2.1), (1.55, .03, .02, .02, .74, 2)])
    s.mesh("CockpitCanopy", seamed(canopy, 48, 32), "CanopyGlass")
    m = Mesh()
    for v in (.235, .47, .66):
        path = [mul(add(canopy(u, v), (0, .003, 0)), 1) for u in (i / 40 * .56 - .03 for i in range(41))]
        m.join(tube(path, .011, 8))
    for u in (-.012, .512): m.join(tube([canopy(u % 1, .06 + .88 * i / 24) for i in range(25)], .013, 8))
    m.join(box(.22, .16, .05, .02, 2), (0, .88, .42), (-14, 0, 0), slot=2).join(box(.13, .07, .045, .015, 2), (0, 1.02, .385), (-14, 0, 0), slot=2)
    m.join(box(.22, .06, .2, .02, 2), (0, .86, .56), slot=2)
    m.join(box(.24, .07, .10, .02, 2), (0, .85, .95), (22, 0, 0), slot=1)
    for x in (-.06, .06): m.join(box(.08, .004, .05, .001, 1), (x, .921, .938), (22, 0, 0), slot=3)
    s.mesh("CanopyFrame", m, ["GunMetal", "CockpitBlack", "SeatLeather", "DisplayGlow"])

    # Intakes that blend into the wing roots
    m = loops([(-1.3, .10, .10, .42, .69, 3), (-.9, .16, .15, .42, .69, 3.6), (0, .16, .165, .43, .69, 4), (.42, .145, .16, .43, .69, 4.5), (.47, .14, .155, .43, .69, 4.5),
               (.475, .125, .14, .43, .69, 4.5), (.42, .118, .133, .43, .69, 4.5), (.10, .09, .11, .42, .69, 4), (.08, .002, .002, .42, .69, 2)], 48, [0, 0, 0, 1, 1, 1, 2, 2])
    for y in (.63, .69, .75): m.join(box(.225, .006, .1, .002, 1), (.43, y, .36), slot=1)
    for i in range(6): m.join(box(.16, .012, .035, .003, 1), (.43, .842 - i * .002, -.12 - i * .07), (-18, 0, 0), slot=1)
    s.mesh("EngineIntakes", both(m), ["HullWhite", "GunMetal", "PanelGap"])

    s.mesh("DeltaWing_R", wing_mesh(), ["CarbonArmor", "CarbonPlate", "SignalOrange", "PanelGap"])
    s.instance("DeltaWing_R", "DeltaWing_L", scale=(-1, 1, 1))
    s.mesh("WingFin_R", fin_mesh(), ["SignalOrange", "HullWhite", "PanelGap"], (2.2, .57, -.98), (0, 0, -14))
    s.instance("WingFin_R", "WingFin_L", (-2.2, .57, -.98), (0, 0, 14), (-1, 1, 1))
    s.mesh("ThrusterNacelle_R", nacelle(), ["CarbonArmor", "GunMetal", "BurntNozzle"], (.5, .72, -1.38))
    s.instance("ThrusterNacelle_R", "ThrusterNacelle_L", (-.5, .72, -1.38))
    s.mesh("IonCore_R", ion_core(), ["IonGlow", "BurntNozzle"], (.5, .72, -1.77))
    s.instance("IonCore_R", "IonCore_L", (-.5, .72, -1.77))
    s.mesh("WingCannon_R", cannon(), ["CarbonPlate", "GunMetal"], (1.28, .60, .12))
    s.instance("WingCannon_R", "WingCannon_L", (-1.28, .60, .12))

    # Spine: machinery cover, vents and aerials
    m = Mesh().join(loops([(-1.72, .05, .04, 0, .87, 3), (-1.2, .09, .07, 0, .94, 3), (-.3, .10, .07, 0, .97, 3), (.12, .05, .04, 0, .95, 3)], 28))
    for i in range(7): m.join(box(.15, .02, .035, .004, 1), (0, 1.0 - .003 * i, -.35 - i * .075), (20, 0, 0), slot=1)
    for x in (-1, 1):
        m.join(bent([(x * .13, .90, .02), (x * .15, .965, -.15), (x * .15, .955, -1.0), (x * .12, .88, -1.25)], .014, .08, 4, 8), slot=1)
        for z in (-.5, -.8): m.join(box(.05, .03, .06, .006, 1), (x * .15, .93, z), slot=2)
    m.join(bar((0, 1.0, -1.05), (0, 1.26, -1.14), .006, 8), slot=1).join(sphere(.014, 12, 8), (0, 1.265, -1.142), slot=2)
    s.mesh("SpineMachinery", m, ["HullGrey", "GunMetal", "SignalOrange"])

    m = Mesh().join(leg(.6), (0, 0, 1.25)).join(leg(.66), (.62, 0, -.62)).join(leg(.66), (-.62, 0, -.62))
    for x in (-1, 1): m.join(box(.012, .2, .34, .005, 1), (x * .13, .37, 1.18), (0, 0, x * 14), slot=2).join(box(.012, .22, .34, .005, 1), (x * .76, .42, -.68), (0, 0, x * 14), slot=2)
    s.mesh("LandingGear", m, ["CarbonPlate", "GunMetal", "HullWhite"])

    s.tool("studio_stage_scene", style="darkDramatic", includeCyclorama=True)
    s.tool("object_transform", object="StudioStage_Cyclorama", translation=[0, -.09, 0], relative=True)
    deck(s)
    for x in (-.5, .5):
        s.tool("object_add_light", name="EngineGlow_R" if x > 0 else "EngineGlow_L", kind="point", position=[x, .66, -2.35], color=[.3, .8, 1], intensity=9, range=6, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", vignetteIntensity=.2)
    s.tool("object_add_light", name="HangarKey", kind="directional", position=[4.5, 7.5, 3.5], target=[0, .4, 0], color=[1, .94, .86], intensity=1.6, castsShadows=True)
    s.tool("environment_set", ambientIntensity=.4, exposureStops=.45)
    s.tool("object_add_camera", name="InterceptorCam", position=[5.0, 2.95, 6.3], target=[.12, .42, .22], focalLengthMM=46, setActive=True)
    s.camera = "InterceptorCam"
    s.stl = {"unitScale": 40.0, "ascii": False, "allowLoss": ["all"], "overwrite": True}
