"""A museum hall with three iridescent sculptures: a spinning twisted monolith, soap bubbles and a pearl coil with a gear."""
from scenes.parts_landmark import *


def monolith(height=1.65, size=.21):
    """A straight bar with four rounded fins and hollow sides. The live twist modifier gives it its shape."""
    m, rows = Mesh(), []
    for j in range(29):
        t = j / 28
        ends = min(1, sqrt(max(0, 1 - (1 - min(t, 1 - t) / .02) ** 2))) if min(t, 1 - t) < .02 else 1
        swell = (.86 + .24 * sin(pi * t)) * (.9 + .1 * ends)
        rows.append([(r * cos(a), height * (t - .5), r * sin(a)) for r, a in ((size * swell * (1.12 - .42 * abs(sin(2 * q)) ** .75), q) for q in (tau * k / 48 for k in range(48)))])
    m.grid(rows, True, 0, True, flip=True)
    m.face([m.point(p) for p in rows[0]], 0)
    m.face([m.point(p) for p in rows[-1][::-1]], 0)
    return m


def plinth(width, height):
    """A honed plinth with a shadow gap and a brass label. Slots: 0 stone, 1 brass, 2 dark gap, 3 engraving."""
    m = box(width, height - .09, width, .018, 3)
    m.points = [(x, y + .06, z) for x, y, z in m.points]
    m.join(box(width - .08, .06, width - .08), slot=2)
    m.join(box(width - .05, .012, width - .05), (0, height - .03, 0), slot=1)
    m.join(box(width, .02, width, .006, 2), (0, height - .02, 0))
    m.join(box(.26, .09, .008, .003, 1), (0, height * .62, width / 2 + .002), slot=1)
    for k, w in enumerate((.18, .13, .15)): m.join(box(w, .006, .002), (-(.18 - w) / 2, height * .62 + .066 - .02 * k, width / 2 + .0095), slot=3)
    return m


def gear(teeth=20, outer=.44, root=.35, bore=.24, thick=.07):
    """A gear in the XY plane with rounded tooth tips. Its mesh is closed, which the live bevel needs."""
    outline, hole = [], []
    for k in range(teeth):
        for i, (part, r) in enumerate(((-.31, root), (-.2, outer * .97), (-.12, outer), (.12, outer), (.2, outer * .97), (.31, root))):
            a = tau * (k + part) / teeth
            outline.append((r * cos(a), r * sin(a)))
            a = tau * (k + (i - 2.5) / 6) / teeth
            hole.append((bore * cos(a), bore * sin(a)))
    m = prism(outline, thick, hole=hole)
    shared, points = {}, []
    for p in m.points:
        key = tuple(round(v, 6) for v in p)
        if key not in shared:
            shared[key] = len(points)
            points.append(p)
    old, m.points = m.points, points
    m.faces = [tuple(shared[tuple(round(v, 6) for v in old[i])] for i in f) for f in m.faces]
    return m


def grand_arch(span=3.5, height=3.75):
    """A stepped arch with a keystone and imposts. Slots: 0 stone, 1 brass."""
    m = Mesh()
    for grow, thick, depth, z in ((0, .16, .62, 0), (.16, .12, .7, .02), (.28, .10, .62, 0)): m.join(arch(span + 2 * grow, height + grow, thick, depth, 40), (0, 0, z))
    m.join(arch(span + .54, height + .27, .012, .012, 40), (0, 0, .375), slot=1)
    top = height + .06
    m.join(prism([(-.13, -.12), (.13, -.12), (.2, .42), (-.2, .42)], .86), (0, top - .02, 0))
    for sx in (-1, 1):
        x = sx * (span / 2 + .19)
        for y, w, h in ((0, .52, .2), (.2, .47, .05), (height - span / 2 - .16, .5, .07), (height - span / 2 - .09, .56, .08)): m.join(box(w, h, .82, .014, 2), (x, y, 0))
    return m


def picture(width=1.0, height=1.5, seed=1):
    """A framed metal relief of folded waves, facing +Z. Slots: 0 frame, 1 relief, 2 mount."""
    m = Mesh()
    for sx in (-1, 1): m.join(box(.05, height, .08, .008, 2), (sx * (width / 2 - .025), 0, .04))
    for y in (0, height - .05): m.join(box(width - .1, .05, .08, .008, 2), (0, y, .04))
    m.join(box(width - .1, height - .1, .02), (0, .05, .02), slot=2)
    w, h, rows = width - .3, height - .3, []
    for j in range(45):
        v = j / 44
        rows.append([(w * (i / 32 - .5), .15 + h * v, .045 + .03 * sin(15 * v + 4 * sin(i / 32 * 3 + seed) + 2 * noise(i / 9, v * 4, 0, seed))) for i in range(33)])
    m.grid(rows, slot=1)
    return m


def track_light():
    """A gallery spotlight on a short stem, pointing along -Y. Slots: 0 black, 1 lens."""
    m = Mesh()
    m.join(cylinder(.011, .16, 10), (0, 0, 0)).join(box(.1, .03, .05, .006, 1), (0, .15, 0))
    m.join(lathe([(0, .02), (.05, .015), (.055, 0), (.055, -.16), (.062, -.165), (.062, -.19), (.05, -.19), (.05, -.165)], 28))
    m.join(lathe([(.05, -.166), (0, -.166)], 28), slot=1)
    for k in range(5): m.join(torus(.056, .003, 24, 4), (0, -.03 - .016 * k, 0))
    return m


def build(s):
    s.spp = 560  # clear glass, grainy at the usual count
    s.tool("scene_new", template="empty", name="IridescentArtGallery")
    s.material("GalleryBasalt", (.035, .037, .043), .22, clearcoat=.7, clearcoatRoughness=.08, surfacePattern="venetianPlaster", patternScale=3.0)
    s.material("ShadowGap", (.008, .008, .01), .9)
    s.material("GalleryStone", (.6, .56, .49), .6, surfacePattern="venetianPlaster", patternScale=2.2)
    s.material("GalleryPlaster", (.17, .175, .2), .85, surfacePattern="venetianPlaster", patternScale=1.1)
    s.material("ApsePlaster", (.42, .37, .33), .85, surfacePattern="venetianPlaster", patternScale=1.4, doubleSided=True)
    s.material("FloorSlab", (.05, .052, .06), .15, clearcoat=.8, clearcoatRoughness=.05, surfacePattern="venetianPlaster", patternScale=1.1)
    s.material("FloorSlabDark", (.033, .034, .04), .12, clearcoat=.8, clearcoatRoughness=.05, surfacePattern="venetianPlaster", patternScale=1.3)
    s.material("AnodizedRibbon", (.84, .86, .9), .13, .98, iridescence=1.0, iridescenceThicknessNM=430.0)
    s.material("OilSlickTitanium", (.78, .8, .85), .14, .98, iridescence=1.0, iridescenceThicknessNM=590.0)
    s.material("SoapBubbleCrystal", (.98, .99, 1), .02, transmission=.95, ior=1.04, iridescence=1.0, iridescenceThicknessNM=520.0, clearcoat=1.0)
    s.material("IridescentPearl", (.9, .87, .92), .12, .15, clearcoat=1.0, clearcoatRoughness=.03, iridescence=.96, iridescenceThicknessNM=470.0)
    s.material("GalleryBrass", (.92, .68, .3), .22, 1.0)
    s.material("LabelInk", (.05, .035, .015), .6)
    s.material("ReliefFoil", (.7, .72, .8), .2, .95, iridescence=1.0, iridescenceThicknessNM=340.0)
    s.material("TrackBlack", (.018, .018, .02), .45, .4)
    s.material("SpotLens", (1, .92, .8), .3, emissive=[2.2, 1.8, 1.3])
    s.material("BenchLeather", (.12, .05, .025), .5, clearcoat=.25)
    s.material("BenchOak", (.2, .11, .05), .4, surfacePattern="woodGrain", patternScale=6.0)

    slab = box(1.192, .06, 1.192, .004, 1)
    s.mesh("FloorSlab", slab, "FloorSlab", (-4.8, -.06, -3.6))
    s.mesh("FloorSlabDark", box(1.192, .06, 1.192, .004, 1), "FloorSlabDark", (-3.6, -.06, -3.6))
    for x in range(9):
        for z in range(10):
            if z or x > 1: s.instance(("FloorSlab", "FloorSlabDark")[(x + z) % 2], f"Floor_{x}_{z}", (-4.8 + 1.2 * x, -.06, -3.6 + 1.2 * z), (0, 90 * ((x * 3 + z) % 4), 0))
    s.tool("object_add_primitive", kind="plane", name="FloorInlay", width=11.0, depth=12.4, translation=[0, -.006, 1.8], material="GalleryBrass")

    wall = Mesh()
    wall.join(box(3.2, 5.6, .3), (-4.0, 0, 0)).join(box(3.2, 5.6, .3), (4.0, 0, 0)).join(box(4.8, 1.2, .3), (0, 4.4, 0))
    for sx in (-1, 1):
        wall.join(box(3.2, .16, .06, .008, 1), (sx * 4.0, 0, .17), slot=1)
        wall.join(box(3.2, .012, .066), (sx * 4.0, .16, .17), slot=2)
    angles = [pi * k / 48 for k in range(49)]
    inner = [(1.9 * cos(a), 1.9 + 1.9 * sin(a), .1) for a in angles]
    outer = [(cos(a) * r, 1.9 + sin(a) * r, .1) for a in angles for r in (min(2.45 / max(1e-9, abs(cos(a))), 2.55 / max(1e-9, sin(a))),)]
    wall.grid([inner, outer], flip=True, smooth=False)
    for sx in (-1, 1): quad(wall, [(sx * 2.45, 0, .1), (sx * 2.45, 1.9, .1), (sx * 1.9, 1.9, .1), (sx * 1.9, 0, .1)][::sx])
    s.mesh("BackWall", wall, ["GalleryPlaster", "GalleryBasalt", "GalleryBrass"], (0, 0, -3.0))
    side = box(.3, 5.6, 11).join(box(.06, .16, 11, .008, 1), (.17, 0, 0), slot=1)
    s.mesh("SideWall_L", side, ["GalleryPlaster", "GalleryBasalt"], (-5.4, 0, 2.2))
    s.instance("SideWall_L", "SideWall_R", (5.4, 0, 2.2), (0, 180, 0))
    # A ribbed half-round niche seen through the arch.
    niche, rows = Mesh(), []
    for y in [.0, 1.9]: rows.append([(1.9 * cos(pi * k / 48), y, -1.9 * sin(pi * k / 48)) for k in range(49)])
    for j in range(1, 13): rows.append([(1.9 * cos(pi / 2 * j / 12) * cos(pi * k / 48), 1.9 + 1.9 * sin(pi / 2 * j / 12), -1.9 * cos(pi / 2 * j / 12) * sin(pi * k / 48)) for k in range(49)])
    niche.grid(rows, flip=False)
    for k in range(1, 12):
        a = pi * k / 12
        niche.join(tube([(1.88 * cos(a), 0, -1.88 * sin(a)), (1.88 * cos(a), 1.9, -1.88 * sin(a)), *[(1.88 * cos(b) * cos(a), 1.9 + 1.88 * sin(b), -1.88 * cos(b) * sin(a)) for b in (pi / 2 * j / 10 for j in range(1, 10))]], .035, 6, 1, caps=False))
    for y in (.1, 1.86): niche.join(tube([(1.87 * cos(pi * k / 48), y, -1.87 * sin(pi * k / 48)) for k in range(49)], .035, 6, 1, caps=False))
    s.mesh("GalleryNiche", niche, ["ApsePlaster", "GalleryStone"], (0, 0, -2.95))
    s.mesh("GalleryArch", grand_arch(), ["GalleryStone", "GalleryBrass"], (0, 0, -2.62))
    s.mesh("GalleryCol_L", slim_column(3.7, .21), "GalleryStone", (-2.85, 0, -2.3))
    s.instance("GalleryCol_L", "GalleryCol_R", (2.85, 0, -2.3))
    s.mesh("GalleryCorniceL", box(.8, .3, .8, .02, 2).join(box(.92, .1, .92, .02, 2), (0, .3, 0)), "GalleryStone", (-2.85, 3.7, -2.4))
    s.instance("GalleryCorniceL", "GalleryCorniceR", (2.85, 3.7, -2.4))

    slots = ["GalleryBasalt", "GalleryBrass", "ShadowGap", "LabelInk"]
    s.mesh("CenterPedestal", plinth(1.1, .72), slots)
    s.mesh("LeftPedestal", plinth(.86, .54), slots, (-1.85, 0, .25))
    s.instance("LeftPedestal", "RightPedestal", (1.85, 0, .25))

    s.mesh("TwistedMonolith", monolith(), "AnodizedRibbon", (0, 1.585, 0))
    s.modifier("TwistedMonolith", "subdivide", levels=1)
    s.modifier("TwistedMonolith", "simpleDeform", deformMode="twist", axis="y", factor=2.4)
    s.mesh("MonolithCollar", lathe([(0, 0), (.3, 0), (.3, .012), (.27, .03), (.24, .045), (.0, .045)], 64), "GalleryBrass", (0, .72, 0))
    s.mesh("CenterHaloRing", torus(.78, .04, 48, 12), "OilSlickTitanium", (0, 1.62, 0), (68, 22, 0))
    s.modifier("CenterHaloRing", "subdivide", levels=2)
    stays = Mesh()
    for sx in (-1, 1):
        p = rotate((sx * .765, 0, 0), (68, 22, 0))
        stays.join(tube([mul(p, .16), p], .009, 8)).join(sphere(.018, 12, 8), mul(p, .985))
    s.mesh("HaloStays", stays, "GalleryBrass", (0, 1.62, 0))

    s.mesh("BubbleCradle", torus(.26, .024, 64, 14).join(torus(.31, .016, 64, 10), (0, -.02, 0)), "GalleryBrass", (-1.85, .575, .25))
    s.mesh("IridescentBubbleSphere", sphere(.42, 40, 20), "SoapBubbleCrystal", (-1.85, .925, .25))
    s.modifier("IridescentBubbleSphere", "subdivide", levels=2)
    stems = Mesh()
    for k, (x, y, z, r) in enumerate(((-.29, 1.53, -.1, .15), (.2, 1.42, .16, .095), (.06, 1.68, -.02, .065)), 2):
        s.instance("IridescentBubbleSphere", f"IridescentBubbleSphere{k}", (-1.85 + x, y, .25 + z), (0, 40 * k, 0), r / .42)
        foot = unit((x, .2, z - .3 if z < 0 else z))
        path = [(foot[0] * .3, .55, -.32), (foot[0] * .34, 1.0, -.44), (x, y - r - .02, z)]
        stems.join(tube(curve(path, 10), .006, 8)).join(torus(r * .4, .005, 28, 6), (x, y - r * .915, z))
    s.mesh("BubbleStems", stems, "GalleryBrass", (-1.85, 0, .25))

    coil, turns, n = [], 3.5, 84
    for i in range(n + 1):
        t = i / n
        r = .30 * (1 - .38 * t)
        coil.append((r * cos(tau * turns * t), .065 + .82 * t, r * sin(tau * turns * t)))
    helix = tube(coil, [.064 * (1 - .4 * i / n) for i in range(n + 1)], 10, caps=False)
    for p, r in ((coil[0], .066), (coil[-1], .06)): helix.join(sphere(r, 16, 10), p)
    s.mesh("IridescentHelixSculpture", helix, "IridescentPearl", (1.85, .56, .25))
    s.modifier("IridescentHelixSculpture", "subdivide", levels=1)
    rod = Mesh()
    rod.join(cylinder(.013, 1.02, 14)).join(lathe([(0, 0), (.1, 0), (.1, .012), (.03, .02), (0, .02)], 32)).join(sphere(.055, 24, 14), (0, 1.06, 0))
    rod.join(tube([(0, 0, -.36), (0, .52, -.36)], .013, 10)).join(lathe([(0, 0), (.08, 0), (.08, .012), (0, .012)], 28), (0, 0, -.36))
    s.mesh("HelixStand", rod, "GalleryBrass", (1.85, .54, .25))
    s.mesh("AnodizedGearHalo", gear(), "OilSlickTitanium", (1.85, 1.45, -.11), (0, 0, 4))
    s.modifier("AnodizedGearHalo", "bevel", width=.006, segments=3, filter="angle", angleDegrees=25)

    s.mesh("WallRelief_L", picture(1.05, 1.7), ["TrackBlack", "ReliefFoil", "ShadowGap"], (-4.35, 1.2, -2.84))
    s.instance("WallRelief_L", "WallRelief_R", (4.35, 1.2, -2.84), (0, 0, 0), (-1, 1, 1))
    bench = Mesh()
    for k in range(3): bench.join(box(.62, .1, .48, .035, 3), (-.64 + .64 * k, .36, 0))
    bench.join(box(1.95, .04, .5, .008, 1), (0, .32, 0), slot=1)
    for x in (-.8, .8): bench.join(box(.05, .32, .44, .006, 1), (x, 0, 0), slot=2)
    s.mesh("GalleryBench", bench, ["BenchLeather", "BenchOak", "GalleryBrass"], (-4.3, 0, .2), (0, 90, 0))
    s.instance("GalleryBench", "GalleryBench2", (4.3, 0, .2), (0, 90, 0))

    s.tool("object_add_primitive", kind="cube", name="CeilingTrack", size=1.0, translation=[0, 4.42, 1.6], scale=[7.0, .035, .045], material="TrackBlack")
    aims = ((-2.6, (-1.85, .9, .25)), (-.75, (0, 1.6, 0)), (.75, (0, 1.6, 0)), (2.6, (1.85, 1.0, .25)))
    for k, (x, aim) in enumerate(aims):
        d = unit(sub(aim, (x, 4.25, 1.6)))
        rot = (atan2(-d[2], -d[1]) * 180 / pi, 0, atan2(d[0], hypot(d[1], d[2])) * 180 / pi)
        if k: s.instance("TrackLight", f"TrackLight{k + 1}", (x, 4.25, 1.6), rot)
        else: s.mesh("TrackLight", track_light(), ["TrackBlack", "SpotLens"], (x, 4.25, 1.6), rot)
        s.tool("object_add_light", name=f"GallerySpot{k + 1}", kind="spot", position=list(add((x, 4.25, 1.6), mul(d, .25))), target=list(aim), color=[1, .9, .76], intensity=75.0, innerConeDegrees=10.0, outerConeDegrees=21.0, castsShadows=True)
    s.tool("environment_set", preset="cosmicNebula", backgroundColor=[.012, .015, .022], ambientIntensity=.14, hdriVisibleInBackground=False)
    s.tool("object_add_light", name="GallerySkylight", kind="area", position=[0, 5.0, 3.2], target=[0, 1.0, -.6], color=[.86, .92, 1], intensity=6.5, areaWidth=6.0, areaHeight=1.2, castsShadows=True)
    s.tool("object_add_light", name="SideSoftbox_L", kind="area", position=[-4.7, 2.4, 3.4], target=[-.4, 1.4, 0], color=[.5, .7, 1], intensity=6.0, areaWidth=.7, areaHeight=3.0, castsShadows=True)
    s.tool("object_add_light", name="SideSoftbox_R", kind="area", position=[4.7, 2.4, 3.4], target=[.4, 1.4, 0], color=[1, .74, .5], intensity=6.0, areaWidth=.7, areaHeight=3.0, castsShadows=True)
    for k, x in enumerate((-1.3, 1.3)): s.tool("object_add_light", name=f"NicheUplight{k + 1}", kind="point", position=[x, .25, -3.5], color=[1, .68, .4], intensity=5.5, castsShadows=False)
    for k, x in enumerate((-4.35, 4.35)): s.tool("object_add_light", name=f"PictureLight{k + 1}", kind="spot", position=[x, 4.2, -1.2], target=[x, 2.0, -2.9], color=[1, .88, .72], intensity=30.0, innerConeDegrees=12.0, outerConeDegrees=26.0, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", filmGrain=.02, vignetteIntensity=.2, bloomIntensity=.2)
    s.tool("object_add_camera", name="GalleryHeroCam", position=[0, 1.6, 6.15], target=[0, 1.5, 0], focalLengthMM=34.0, setActive=True)
    s.tool("animation_create_turntable", mode="spinObject", object="TwistedMonolith", frameCount=96, fps=24, clipName="MonolithSpin")
    s.camera, s.fstop, s.focus = "GalleryHeroCam", 5.6, 6.0
