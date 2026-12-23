"""A mid-century lounge in window light: walnut and velvet armchairs, a brass-edged table with crystal glasses,
a brass pendant, a braided rug, an arched alcove of books and pottery, and a fiddle-leaf fig."""
from scenes.parts_interior import *

def rug_slice(radius=1.85, coils=38, part=15.0):
    """One slice of a braided rug. Slots: cream, oat, rust, green."""
    m, w = Mesh(), radius / coils
    line = []
    for i in range(coils):
        line += [(i * w + .003, .011), (i * w + w * .28, .018), (i * w + w * .5, .020), (i * w + w * .72, .018)]
    line += [(radius - .003, .010), (radius, .0)]
    ring = lathe(line[::-1], 6, sweep=part, crease=180)
    def tone(f):
        c = mul(add(ring.points[f[0]], ring.points[f[2]]), .5)
        k = int(hypot(c[0], c[2]) / w)
        if k in (35, 36, 22): return 2
        if k in (32, 20, 19): return 3
        return 1 if k % 7 in (2, 3) or k in (33, 34, 21) else 0
    ring.slots = [tone(f) for f in ring.faces]
    return ring


def pendant():
    """A spun dome lamp, with its rim on Y = 0. Slots: brass, enamel, bulb, cord."""
    m = Mesh()
    out = [(.36, 0), (.356, .05), (.335, .11), (.29, .17), (.22, .222), (.13, .252), (.05, .262)]
    m.join(lathe(smooth_line(out, 2), 60, 0, crease=180))
    m.join(lathe([(x - .004, y - .003) for x, y in smooth_line(out, 2)][::-1], 60, 1, crease=180))
    m.join(torus(.358, .0045, 72, 8), (0, 0, 0))
    m.join(lathe([(.05, .26), (.052, .275), (.034, .285), (.030, .33), (.022, .345), (.008, .355), (0, .355)], 32))
    m.join(cylinder(.024, .06, 20, slot=3), (0, .175, 0))
    m.join(sphere(.045, 20, 12, 2), (0, .135, 0))
    m.join(tube([(0, .35, 0), (0, 1.86, 0)], .004, 8, 3))
    m.join(lathe([(0, 1.82), (.06, 1.82), (.062, 1.835), (.05, 1.85), (0, 1.85)], 32))
    return m


def table():
    """Slots: marble, brass, walnut."""
    m = Mesh()
    m.join(lathe([(0, .425), (.575, .425), (.60, .432), (.615, .445), (.615, .458), (.606, .468), (.595, .470), (0, .470)], 96, 0, crease=50))
    m.join(lathe([(.588, .418), (.622, .418), (.626, .424), (.626, .438), (.614, .440)], 96, 1))
    m.join(cylinder(.20, .40, 48, slot=2), (0, .02, 0))
    for p, turn in around(30, .207): m.join(blade([(p[0], .03, p[2]), (p[0], .418, p[2])], .0185, .010, (p[0], 0, p[2]), 8, 2), (0, 0, 0))
    m.join(lathe([(0, 0), (.232, 0), (.236, .006), (.236, .024), (.228, .030), (0, .030)], 64, 1))
    return m


def vase(kind=0):
    """Thrown pottery."""
    shapes = ([(0, 0), (.05, 0), (.085, .05), (.10, .12), (.085, .19), (.045, .235), (.03, .27), (.036, .30), (.030, .30), (.022, .27)],
              [(0, 0), (.07, 0), (.12, .03), (.135, .07), (.115, .115), (.095, .12), (.11, .10), (.125, .068), (.06, .02), (0, .015)],
              [(0, 0), (.04, 0), (.055, .03), (.05, .16), (.06, .30), (.055, .36), (.03, .38), (.032, .41), (.026, .41), (.024, .38)],
              [(0, 0), (.06, 0), (.11, .08), (.115, .15), (.07, .22), (.05, .225), (.052, .24), (.044, .24), (.04, .22)])
    return lathe([(0, 0)] + smooth_line(shapes[kind][1:], 3), 32, crease=70)


def build(s):
    s.spp = 1280  # quick to render, and the shaded wall shows every speckle
    bare(s, ["WindowSunSoftbox", "PendantWarmLight", "configure_atmosphere", "WallArchNiche"], {
        "WalnutWood": {"baseColor": [.17, .075, .03, 1], "surfacePattern": "woodGrain", "patternScale": 11},
        "CreamPlaster": {"baseColor": [.72, .66, .56, 1], "roughness": .85},
        "AccentPlaster": {"baseColor": [.30, .33, .27, 1], "roughness": .85},
        "TerracottaVelvet": {"baseColor": [.46, .10, .035, 1], "sheenColor": [.7, .26, .14]},
        "SageVelvet": {"baseColor": [.10, .20, .13, 1], "sheenColor": [.26, .42, .30]},
        "TravertineTop": {"baseColor": [.13, .09, .07, 1], "surfacePattern": "marble", "patternScale": 3.2, "roughness": .14},
        "LeadCrystal": {"transmission": 1.0, "dispersion": 0.0, "clearcoat": 0.0},
        "EdisonGlow": {"emissive": [.9, .6, .3]},
        "FiddleLeaf": {"baseColor": [.055, .16, .045, 1], "roughness": .36, "doubleSided": True},
        "SpunBrass": {"baseColor": [.80, .55, .22, 1], "roughness": .24},
        "LoungeHeroCam": {"position": [.30, 1.42, 4.35], "target": [-.06, 1.00, -.45], "focalLengthMM": 34.0}})
    s.fstop, s.focus = 4.5, 4.4
    for name, tone, rough in (("FloorA", (.25, .125, .055), .36), ("FloorB", (.20, .095, .04), .42), ("FloorC", (.29, .155, .07), .38)):
        s.material(name, tone, rough, clearcoat=.25, clearcoatRoughness=.3, surfacePattern="woodGrain", patternScale=9)
    s.material("Wool", (.66, .59, .47), .95); s.material("WoolOat", (.47, .38, .27), .95)
    s.material("WoolRust", (.38, .10, .04), .95); s.material("WoolGreen", (.09, .16, .11), .95)
    s.material("FigLeafLight", (.10, .24, .06), .38, doubleSided=True)
    s.material("Enamel", (.88, .84, .76), .35, doubleSided=True)
    s.material("Cord", (.03, .03, .03), .6)
    s.material("Wine", (.18, .004, .012), .05, transmission=.55, ior=1.34)
    s.material("Paper", (.80, .75, .64), .85)
    s.material("GlazeWhite", (.74, .70, .62), .32); s.material("GlazeBlue", (.05, .13, .18), .25); s.material("ClayDark", (.10, .07, .055), .7); s.material("GlazeOchre", (.50, .25, .05), .35)
    cloth = [("ClothRust", (.42, .09, .03)), ("ClothInk", (.03, .06, .10)), ("ClothMustard", (.52, .30, .06)), ("ClothBone", (.62, .56, .45)), ("ClothMoss", (.10, .16, .07))]
    for name, tone in cloth: s.material(name, tone, .7)
    s.material("Pampas", (.66, .50, .30), .9, doubleSided=True)
    s.material("WhitePaint", (.70, .67, .60), .5)
    s.material("InkLine", (.05, .05, .05), .8)

    tile_floor(s, "StudioFloor", boards(4.4, 4.4, .125, 7, 3, 1.9), 4.4, ["FloorA", "FloorB", "FloorC"], -4.4, 4.4, -3.6, 5.2)
    for k in range(24):
        name = "AreaRug" if not k else f"AreaRug_{k}"
        (s.mesh("AreaRug", rug_slice(), ["Wool", "WoolOat", "WoolRust", "WoolGreen"]) if not k else s.instance("AreaRug", name, rot=(0, 15 * k, 0)))

    # The back wall with an arched alcove, shelves and trim.
    w, spring = 2.1, 1.55
    hole = pointed(w, spring, .5, 18)
    s.mesh("BackWall", prism([(-5, 0), (-w / 2, 0)] + hole[::-1][1:-1] + [(w / 2, 0), (5, 0), (5, 3.6), (-5, 3.6)], .30), "AccentPlaster", (0, 0, -2.55))
    s.mesh("WallArchNiche", sweep(hole, [(-.012, -.34), (.10, -.34), (.10, .0), (.085, .014), (.05, .014), (.04, .022), (.0, .022), (-.012, .012)], ring=True, crease=25), "WalnutWood", (0, 0, -2.40))
    s.mesh("AlcoveBack", box(2.6, 3.0, .04), "CreamPlaster", (0, 0, -2.86))
    shelf = Mesh()
    for y in (.02, .42, .84, 1.26, 1.68): shelf.join(box(w + .1, .035, .30, .006, 2), (0, y, 0))
    for x, y0 in ((-.36, .055), (.36, .055), (.18, .455), (-.30, .875), (.42, 1.295)): shelf.join(box(.026, .385, .27, .004, 1), (x, y0, 0))
    s.mesh("AlcoveShelves", shelf, "WalnutWood", (0, 0, -2.66))
    names = [n for n, _ in cloth] + ["Paper"]
    s.mesh("Books_A", book_row(.62, .27, .19, 11), names, (-.70, .455, -2.68)); s.mesh("Books_B", book_row(.52, .28, .19, 5), names, (.72, .875, -2.68))
    s.instance("Books_B", "Books_C", (-.68, 1.295, -2.68)); s.instance("Books_A", "Books_D", (.0, .055, -2.68)); s.instance("Books_B", "Books_E", (.70, .055, -2.68))
    s.mesh("PotTall", vase(2), "GlazeBlue", (.72, .455, -2.66), scale=.8); s.mesh("PotRound", vase(0), "GlazeWhite", (-.75, .875, -2.66), scale=1.05)
    s.mesh("PotBowl", vase(1), "GlazeOchre", (.05, .875, -2.66)); s.mesh("PotLow", vase(3), "ClayDark", (.05, 1.295, -2.66), scale=1.1)
    s.instance("PotRound", "PotRound_2", (.70, 1.295, -2.66), scale=.85); s.instance("PotLow", "PotLow_2", (.40, 1.715, -2.66), scale=.9); s.instance("PotTall", "PotTall_2", (-.18, 1.715, -2.66), scale=1.05); s.instance("PotBowl", "PotBowl_2", (-.72, .055, -2.66), scale=1.05)
    for name, x, wide in (("Skirting_L", -3.02, 3.8), ("Skirting_R", 3.02, 3.8)): s.mesh(name, rail(wide, SKIRTING), "WhitePaint", (x, 0, -2.40))

    # Side walls. Sun comes through the window on the right, out of the picture.
    s.mesh("LeftWall", box(.2, 3.6, 9, 0), "CreamPlaster", (-3.6, 0, 1.6))
    s.mesh("LeftSkirting", rail(9, SKIRTING), "WhitePaint", (-3.5, 0, 1.6), (0, 90, 0))
    side = Mesh()
    side.join(box(.2, .55, 9), (0, 0, 1.6)); side.join(box(.2, .75, 9), (0, 2.85, 1.6)); side.join(box(.2, 2.3, 1.6), (0, .55, -2.1)); side.join(box(.2, 2.3, 3.6), (0, .55, 4.3))
    s.mesh("RightWall", side, "CreamPlaster", (3.6, 0, 0))
    frame_only = Mesh()
    whole = window(3.8, 2.3, 5, 3, .07, .10, .035)
    frame_only.points = whole.points
    for f, k, sm in zip(whole.faces, whole.slots, whole.smooth):
        if k == 0: frame_only.face(f, 0, sm)
    s.mesh("RightWindow", frame_only, "WhitePaint", (3.6, .55, .6), (0, 90, 0))
    s.mesh("Ceiling", box(9, .2, 10), "WhitePaint", (0, 3.6, 2))

    s.mesh("ChairTerracotta", lounge_chair(), ["WalnutWood", "TerracottaVelvet", "SpunBrass"], (-1.28, .019, -.42), (0, 52, 0))
    s.instance("ChairTerracotta", "ChairSage", (1.28, .019, -.42), (0, -52, 0))
    s.tool("material_assign", object="ChairSage", material="SageVelvet", slot=1)
    s.mesh("TableTop", table(), ["TravertineTop", "SpunBrass", "WalnutWood"], (0, .019, .10))
    top = .489
    s.mesh("WineGlass_L", wine_glass(.23, .045, .30), ["LeadCrystal", "Wine"], (-.20, top, .26)); s.instance("WineGlass_L", "WineGlass_R", (.12, top, .36), (0, 40, 0))
    s.mesh("CoffeeTableBook", book(.24, .030, .31, 1, 0, 1), ["ClothRust", "Paper"], (.23, top, .0), (0, 68, 0)); s.mesh("CoffeeTableBook_2", book(.20, .022, .27, 1, 0, 1), ["ClothInk", "Paper"], (.22, top + .030, .0), (0, 82, 0))
    s.instance("PotBowl", "TableBowl", (.21, top + .052, .0), scale=.62)
    s.mesh("TableVase", vase(0), "GlazeWhite", (-.16, top, -.17), scale=.72)
    stems, rng = Mesh(), random.Random(5)
    for k in range(7):
        a = k * 2.4
        line = smooth_line([(0, -.12, 0), (cos(a) * .02, .12, sin(a) * .02), (cos(a) * .07, .30, sin(a) * .07), (cos(a) * .15, .43, sin(a) * .15)], 5)
        stems.join(tube(line, .0016, 4, caps=False))
        for i in range(8, 16):
            for j in range(5):
                b = rng.uniform(0, tau)
                d = unit(add((cos(b) * .7, .5, sin(b) * .7), sub(line[i], line[i - 1])))
                leaf_blade(stems, line[i], d, .045 * rng.uniform(.6, 1.2), .0035, .8, 0, steps=2)
    s.mesh("DriedGrass", stems, "Pampas", (-.16, top + .20, -.17))
    s.mesh("BrassDomePendant", pendant(), ["SpunBrass", "Enamel", "EdisonGlow", "Cord"], (0, 1.76, .10))

    # Fig in a glazed pot on a walnut stand.
    pot = Mesh().join(lathe(smooth_line([(.13, .20), (.19, .24), (.215, .36), (.22, .50), (.21, .52), (.195, .50), (.19, .44)], 4), 56, 0, crease=80)).join(cylinder(.195, .01, 40, slot=1), (0, .455, 0)).join(cylinder(.14, .01, 32, slot=0), (0, .20, 0))
    for p, turn in around(4, .20, pi / 4):
        pot.join(blade([(p[0] * 1.06, 0, p[2] * 1.06), (p[0] * 1.03, .34, p[2] * 1.03)], .014, .014, (p[0], 0, p[2]), 10, 2))
        pot.join(blade([(0, .185, 0), (p[0] * 1.03, .185, p[2] * 1.03)], .010, .016, sides=8, slot=2))
    s.mesh("PlanterPot", pot, ["GlazeWhite", "ClayDark", "WalnutWood"], (-2.35, 0, -1.55))
    s.mesh("IndoorTree", fiddle_fig(1.85), ["PlantBark", "FiddleLeaf", "FigLeafLight"], (-2.35, .45, -1.55))
    peb = Mesh()
    for k in range(45):
        a, r = k * 2.4, .18 * sqrt((k + .5) / 45)
        peb.join(sphere(.017 * rng.uniform(.7, 1.4), 7, 4), (r * cos(a), .468, r * sin(a)), (0, k * 40, 0), (1.3, .6, 1))
    s.mesh("PebbleSeed", peb, "RiverPebble", (-2.35, 0, -1.55))

    # Floor lamp and a framed print on the right.
    lamp = Mesh().join(lathe([(0, 0), (.15, 0), (.155, .008), (.15, .022), (.02, .03), (.012, .05), (0, .05)], 48)).join(tube([(0, .04, 0), (0, 1.42, 0)], .009, 12)).join(lathe([(.20, 1.30), (.135, 1.62)], 56, 1)).join(torus(.20, .004, 56, 6), (0, 1.30, 0)).join(torus(.135, .004, 56, 6), (0, 1.62, 0)).join(sphere(.035, 16, 10, 2), (0, 1.46, 0))
    s.material("LinenShade", (.80, .68, .48), .8, doubleSided=True, emissive=[.55, .34, .15])
    s.mesh("FloorLamp", lamp, ["SpunBrass", "LinenShade", "EdisonGlow"], (2.35, 0, -1.75))
    art = Mesh().join(picture_frame(.72, .98, .7), (0, 0, .02)).join(box(.66, .92, .012, slot=1), (0, .03, .006))
    for x, y, r, k in ((-.08, .60, .17, 2), (.12, .40, .13, 3), (-.10, .27, .08, 4)): art.join(prism(circle(r, 40), .002, k), (x, y, .0135 + k * .0008))
    art.join(tube([(.02, .12, .017), (.05, .80, .017)], .003, 4, 5))
    s.mesh("WallPrint", art, ["WalnutWood", "Paper", "ClothRust", "ClothMustard", "ClothInk", "InkLine"], (1.72, 1.35, -2.40))

    s.tool("object_add_light", name="WindowSun", kind="directional", position=[7.2, 4.4, 3.4], target=[0, .5, -.6], color=[1, .80, .56], intensity=11, castsShadows=True)
    s.tool("add_area_light", name="WindowSunSoftbox", position=[3.35, 1.7, .6], target=[0, .8, 0], width=3.4, height=2.0, color=[.86, .92, 1], intensity=5.5, castsShadows=True)
    s.tool("object_add_light", name="PendantWarmLight", kind="point", position=[0, 1.52, .10], color=[1, .70, .38], intensity=5, range=6, castsShadows=True)
    s.tool("object_add_light", name="FloorLampGlow", kind="point", position=[2.35, 1.80, -1.70], color=[1, .66, .34], intensity=3.2, range=4, castsShadows=False)
