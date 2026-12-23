from scenes.parts_product import *

FLOOR = -.62


def olive_branch(points, seed, leaf=.15, slots=(0, 1, 2)):
    """A bending twig with paired, folded leaves. Slots: bark, leaf, pale underside."""
    rng = random.Random(seed)
    m, line = Mesh(), spline(points, 9)
    def add_leaf(p, d, size):
        u, v = frame(d)
        a = rng.uniform(-.5, .5)
        side = add(mul(u, cos(a)), mul(v, sin(a)))
        up = cross(side, d)
        rows = []
        for i in range(6):
            t = i / 5
            w = size * .125 * sin(pi * t ** .8) ** .8 + .0012
            c = add(add(p, mul(d, size * t)), mul(up, -size * .18 * t * t))
            rows.append([add(add(c, mul(side, w * k)), mul(up, w * .35 * abs(k))) for k in (-1, 0, 1)])
        m.grid(rows, slot=slots[1 + (rng.random() < .35)])
    def twig(line, r0, first):
        n = len(line)
        m.join(tube(line, [r0 * (1 - .72 * i / (n - 1)) for i in range(n)], 7, slots[0]))
        for i in range(first, n):
            d = unit(sub(line[min(n - 1, i + 1)], line[i - 1]))
            u, v = frame(d)
            for k in (0, 1):
                a = i * 1.45 + k * pi + rng.uniform(-.3, .3)
                out = add(mul(u, cos(a)), mul(v, sin(a)))
                go = unit(add(mul(d, .75), add(mul(out, .85), (0, .12, 0))))
                add_leaf(add(line[i], mul(out, r0 * .4)), go, leaf * rng.uniform(.75, 1.15) * (1 - .3 * i / n))
        add_leaf(line[-1], unit(sub(line[-1], line[-2])), leaf * .8)
    n = len(line)
    twig(line, .011, round(n * .58))
    for at, turn in ((.62, 1), (.76, -1)):
        i = round(n * at)
        d = unit(sub(line[i + 1], line[i - 1]))
        u, v = frame(d)
        out = unit(add(mul(u, turn), mul(v, rng.uniform(-.7, .7))))
        p = line[i]
        ends = [p, add(p, add(mul(d, .12), mul(out, .09))), add(p, add(mul(d, .27), mul(out, .17))), add(p, add(mul(d, .42), mul(out, .19)))]
        twig(spline(ends, 3), .006, 3)
    return m


def chisel(length_y, wide):
    """A stone chisel lying along +X. Slots: 0 steel, 1 wood, 2 brass."""
    m = lathe(turned([(0, 0), (.016, 0)], [(.016, 0), (.02, .006), (.023, .06), (.019, .13), (.024, .19), (.021, .235)], [(.021, .235), (0, .24)], steps=4), 28, 1)
    m.join(lathe([(.0215, .222), (.0225, .224), (.0225, .25), (.018, .255), (0, .255)], 28, 2))
    blade = [[(.008 * cos(a), .008 * sin(a)) for a in (tau * i / 16 for i in range(16))], [(.008 * cos(a), .008 * sin(a)) for a in (tau * i / 16 for i in range(16))]]
    rows = []
    for t, w, h in ((.25, .009, .009), (.36, .009, .008), (.42, wide, .005), (length_y - .02, wide * 1.05, .004), (length_y, wide * 1.05, .0006)):
        rows.append([(copy_sign(abs(cos(a)) ** .5, cos(a)) * w, t, copy_sign(abs(sin(a)) ** .5, sin(a)) * h) for a in (tau * i / 24 for i in range(24))])
    ids = m.grid(rows, True, 0, True, flip=True)
    m.face([m.point(m.points[i]) for i in ids[-1]][::-1], 0)
    return Mesh().join(m, rot=(0, 0, -90))


def copy_sign(value, sign):
    return value if sign >= 0 else -value


def build(s):
    """A marble vase with olive branches on a walnut plinth, in a sculptor's daylit gallery."""
    s.tool("scene_new", template="empty", name="SculptedVaseStudio")
    s.material("BurnishedBronze", (.72, .42, .17), .24, 1.0)
    s.material("WalnutPlinth", (.075, .034, .018), .36, clearcoat=.5, clearcoatRoughness=.14, surfacePattern="brushedMetal", patternScale=3.2)
    s.material("CarraraMarble", (.86, .85, .83), .22, clearcoat=.35, clearcoatRoughness=.12, surfacePattern="marble", patternScale=1.7)
    s.material("GalleryPlaster", (.235, .27, .215), .85, surfacePattern="venetianPlaster", patternScale=1.1)
    s.material("PaintedPanel", (.27, .305, .25), .5)
    s.material("LimestoneA", (.52, .47, .40), .5)
    s.material("LimestoneB", (.47, .425, .36), .55)
    s.material("LimestoneC", (.56, .51, .44), .48)
    s.material("OliveBark", (.17, .12, .075), .85)
    s.material("OliveLeaf", (.12, .19, .055), .42, doubleSided=True)
    s.material("OliveUnder", (.33, .40, .25), .6, doubleSided=True)
    s.material("OliveFruit", (.07, .035, .06), .28)
    s.material("ToolSteel", (.6, .61, .63), .28, 1.0, surfacePattern="brushedMetal", patternScale=20)
    s.material("BeechWood", (.52, .32, .16), .45, surfacePattern="brushedMetal", patternScale=9)
    s.material("MarbleChips", (.84, .83, .81), .6)

    # The room.
    s.mesh("GalleryFloor", paving(12, 8, .95, .008, .05, 5, .005, 3), ["LimestoneA", "LimestoneB", "LimestoneC"], (0, FLOOR, 0))
    s.mesh("GalleryWall", box(14, 6, .2), "GalleryPlaster", (0, FLOOR, -2.7))
    wall = Mesh()
    wall.join(moulded(14, .16, [(0, 0), (0, .2), (.012, .215), (.02, .235), (.045, .25), (.05, .27), (.07, .275)]), (0, 0, 0))
    wall.join(moulded(14, .14, [(.05, 0), (.03, .012), (.02, .03), (0, .04), (0, .07), (.02, .08), (.05, .085)]), (0, 1.12, 0))
    for i in range(-3, 4):
        frame_out, frame_in = [(-.72, -.33), (.72, -.33), (.72, .33), (-.72, .33)], [(-.655, -.265), (.655, -.265), (.655, .265), (-.655, .265)]
        wall.join(Mesh().join(plate(frame_out, .03, .01, frame_in, steps=3), rot=(90, 0, 0)), (i * 1.72, .69, 0))
        wall.join(Mesh().join(plate([(x * .87, y * .74) for x, y in frame_out], .012, .008, steps=2), rot=(90, 0, 0)), (i * 1.72, .69, 0))
    s.mesh("Wainscot", wall, "PaintedPanel", (0, FLOOR, -2.6))

    # Plinth and lettering.
    profile = [(.06, 0), (.0, 0), (0, .10), (.012, .112), (.03, .118), (.05, .135), (.055, .16), (.075, .17), (.075, .72), (.055, .73), (.052, .75), (.032, .775), (.012, .785), (0, .797), (0, .888), (.004, .896), (.012, .9)]
    s.mesh("GalleryPlinth", moulded(2.3, 1.62, profile), "WalnutPlinth", (0, FLOOR, 0))
    for name, at, turn, wide in (("PlinthPanel", (0, -.175, .7355), 0, 1.72), ("PlinthPanelSide", (1.0755, -.175, 0), 90, 1.04)):
        edge = [(-wide / 2, -.2), (wide / 2, -.2), (wide / 2, .2), (-wide / 2, .2)]
        s.mesh(name, Mesh().join(plate(edge, .016, .007, offset(edge, -.035), steps=2), rot=(90, 0, 0)), "WalnutPlinth", at, (0, turn, 0))
    s.mesh("LetterRail", moulded(1.42, .15, [(0, 0), (0, .016), (.008, .024), (.016, .026)]), "BurnishedBronze", (-.28, .28, .52))
    s.tool("object_add_3d_text", name="StudioPlaque", text="MACPOLY", heightMeters=.2, depth=.055, bevelSize=.007, fontName="Georgia-Bold",
           translation=[-.28, .305, .52], rotationDegrees=[0, 0, 0], material="BurnishedBronze")

    # The vase keeps its lathe, marble shader nodes and live modifiers.
    outside = [(.0, .0), (.27, .0), (.285, .012), (.285, .035), (.262, .05), (.235, .07), (.235, .09), (.30, .16), (.45, .34), (.545, .56), (.55, .74), (.48, .93), (.35, 1.09), (.245, 1.2),
               (.205, 1.31), (.215, 1.4), (.275, 1.475), (.315, 1.5), (.318, 1.516), (.30, 1.524), (.25, 1.478), (.19, 1.4), (.18, 1.31), (.22, 1.2), (.325, 1.075), (.45, .92), (.52, .74), (.515, .57), (.42, .36), (.2, .14), (0, .12)]
    line = [list(p) for p in resample(spline(outside[1:], 6), 92)]
    s.tool("object_add_lathe", name="ArtisanVase", profile=[[0, 0]] + [[max(0, r), y] for r, y in line], radialSegments=72, capEnds=True, translation=[.12, .28, -.2])
    s.tool("uv_smart_unwrap", object="ArtisanVase", angleThresholdDegrees=55.0, textureSize=1024)
    s.tool("shader_nodes_create_preset", preset="marble", material="CarraraMarble", resolution=1024, object="ArtisanVase")
    s.modifier("ArtisanVase", "subdivide", levels=1)
    s.modifier("ArtisanVase", "displace", strength=.004, noiseScale=5.5, octaves=3, seed=77)
    s.mesh("BronzeCollar", torus(.212, .011, 72, 12).join(torus(.209, .006, 72, 8), (0, .02, 0)).join(torus(.209, .006, 72, 8), (0, -.02, 0)), "BurnishedBronze", (.12, 1.595, -.2))

    stems = [[(-.03, .5, 0), (.06, 1.28, .02), (.17, 1.53, .05), (.42, 1.86, .10), (.80, 2.06, .10)], [(.04, .5, .02), (-.05, 1.28, .02), (-.13, 1.53, .04), (-.34, 1.93, .08), (-.52, 2.32, .05)],
             [(.0, .5, .03), (.02, 1.28, -.05), (.04, 1.55, -.10), (.10, 2.0, -.15), (.24, 2.40, -.17)], [(.05, .5, -.02), (-.08, 1.30, .07), (-.19, 1.53, .13), (-.52, 1.72, .26), (-.86, 1.73, .30)]]
    branch, fruit = Mesh(), Mesh()
    for i, points in enumerate(stems):
        branch.join(olive_branch(points, 11 + i))
        for k, at in enumerate((.70, .80, .90)):
            p = spline(points, 9)[round(36 * at)]
            a = i * 2 + k * 2.4
            q = add(p, (.05 * cos(a), -.045, .05 * sin(a)))
            fruit.join(sphere(.021, 14, 8), q, scale=(1, 1.35, 1)).join(tube([p, mix(p, q, .5), add(q, (0, .026, 0))], .0025, 5), slot=1)
    s.mesh("OliveBranches", branch, ["OliveBark", "OliveLeaf", "OliveUnder"], (.12, .28, -.2))
    s.mesh("Olives", fruit, ["OliveFruit", "OliveBark"], (.12, .28, -.2))

    # Sculptor's tools.
    s.mesh("Chisel", chisel(.56, .02), ["ToolSteel", "BeechWood", "BurnishedBronze"], (.56, .3045, .44), (0, 24, 0))
    s.mesh("FlatChisel", chisel(.5, .034), ["ToolSteel", "BeechWood", "BurnishedBronze"], (.50, .3045, .60), (0, 9, 0))
    mallet = lathe(turned([(0, 0), (.058, 0)], [(.058, 0), (.067, .012), (.076, .09), (.078, .15), (.07, .165)], [(.07, .165), (0, .17)], steps=4), 40)
    mallet.join(lathe(turned([(.016, -.24), (.02, -.225), (.021, -.16), (.0155, -.08), (.017, 0)], steps=4), 24)).join(sphere(.016, 20, 10), (0, -.238, 0))
    s.mesh("Mallet", mallet, "BeechWood", (.94, .357, .2), (90, 35, 0))
    rng, chips = random.Random(8), Mesh()
    for i in range(46):
        r = rng.uniform(.004, .017)
        x, z = rng.gauss(.66, .17), rng.gauss(.32, .13)
        if hypot(x - .12, z + .2) > .34 and abs(x) < 1.1 and abs(z) < .76:
            chips.join(rock(r, i, 5, .3, .55), (x, .28 + r * .4, z), (0, rng.uniform(0, 360), 0))
    s.mesh("MarbleChips", chips.set(smooth=False), "MarbleChips")

    # Window light from the left. The bars put a soft pattern on the wall.
    bars = Mesh()
    for i in range(4): bars.join(box(.07, 3.4, .05), (-1.2 + i * .8, 0, 0))
    for j in range(5): bars.join(box(2.47, .07, .05), (0, j * .83, 0))
    s.mesh("WindowBars", bars, "PaintedPanel", (-3.7, 1.3, 2.1), (0, -58, 0))
    wall = Mesh()
    for x, y, w, h in ((-3.23, -2, 4, 9), (3.23, -2, 4, 9), (0, 3.38, 2.5, 3), (0, -2, 2.5, 2)): wall.join(box(w, h, .12), (x, y, 0))
    s.mesh("WindowWall", wall, "PaintedPanel", (-3.7, 1.3, 2.1), (0, -58, 0))
    s.tool("environment_set", preset="studio", backgroundColor=[.5, .47, .42], exposureStops=0.0, ambientIntensity=.09, hdriVisibleInBackground=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces")
    light(s, "WindowSun", (-8.2, 5.6, 5.4), (.1, .7, -.6), (.26, .26), (1, .84, .62), 6500)
    light(s, "SkyFill", (3.6, 2.6, 3.6), (0, .8, 0), (2.6, 2.2), (.72, .85, 1), 2.0)
    camera(s, "GalleryCam", (1.5, 1.95, 5.7), (.02, 1.2, -.1), 42, 7.0, 5.85)
