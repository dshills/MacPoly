from scenes.parts_product import *

MM = .0105
YAW = 18.0
CAMERA_AT = (-.24, 0, 0)
AXIS = (3.0, 35.0)


def stadium(width, depth, inset=0.0, steps=14):
    r = depth / 2 - inset
    x = width / 2 - depth / 2
    return [(x + r * cos(a), r * sin(a)) for a in (-pi / 2 + pi * i / steps for i in range(steps + 1))] + \
           [(-x + r * cos(a), r * sin(a)) for a in (pi / 2 + pi * i / steps for i in range(steps + 1))]


def upright(mesh, at, rot=(0, 0, 0)):
    """Stand a flat part up so that it faces +Z."""
    return Mesh().join(Mesh().join(mesh, rot=(90, 0, 0)), at, rot)


def window(width, height, bar=1.3):
    """Slots: 0 chrome, 3 glass, 2 black."""
    outer, inner = round_rect(width, height, 1.2, 4), round_rect(width - 2 * bar, height - 2 * bar, .6, 4)
    m = plate(outer, 1.0, .35, inner, 0, steps=2, bottom=False)
    m.join(plate(offset(inner, .1), .15, slot=2, bottom=False))
    return m.join(plate(offset(inner, -.05), .3, .1, slot=3, bottom=False), (0, .2, 0))


def body():
    """A rangefinder body, 139 by 80 by 33.5 mm. Slots: 0 satin metal, 1 covering, 2 black, 3 glass, 4 white paint, 5 polished steel."""
    m = Mesh()
    m.join(plate(stadium(139, 33.5), 7, .8, slot=0, steps=3))
    m.join(plate(stadium(139, 33.5, .8), 50, slot=2, bottom=False), (0, 6, 0))
    m.join(plate(stadium(139, 33.5, .15), 47, .5, slot=1, bottom=False), (0, 7.5, 0))
    m.join(plate(stadium(139, 33.5), 13.2, .9, slot=0, steps=3), (0, 55, 0))
    deck = [p for p in stadium(139, 33.5, .0) if p[0] < 0]
    right = [(44, -16.75), (44.8, -15), (45, -12), (45, 12), (44.8, 15), (44, 16.75)]
    m.join(plate(right + deck, 5.8, .8, slot=0, steps=3), (0, 67.6, 0))
    z = 16.75
    m.join(upright(window(17, 10.5), (55, 63.2, z)))
    m.join(upright(window(18, 9), (13, 65.2, z)))
    for i in range(15):
        m.join(box(.45, 5.8, .5), (13 - 7 + i, 62.3, z + .5), slot=4)
    m.join(upright(window(7.5, 6.5), (-13, 65.2, z)))
    # Lens mount, release button and self-timer.
    m.join(upright(lathe([(28.5, 0), (28.5, 1.6), (28.0, 2.2), (25.5, 2.2), (25.0, 1.7), (25, 0)], 72, 0), (*AXIS, z)))
    for k in range(6):
        a = tau * (k + .3) / 6
        m.join(upright(screw(1.1, .4, 5, k * 40), (AXIS[0] + 26.8 * cos(a), AXIS[1] + 26.8 * sin(a), z + 2.1)))
    m.join(upright(lathe([(3.6, 0), (3.6, 2.4), (3.1, 2.9), (0, 3.1)], 32, 5), (-30.5, 24, z)))
    for x, turn in ((-37, 6), (38, -4)):
        m.join(upright(lathe([(5.4, 0), (5.4, 2.2), (4.9, 2.7), (0, 2.8)], 32, 0), (x, 45, z)))
        lever = plate(arm([(0, 0), (0, -9), (0, -19), (0, -25)], [4.2, 3.0, 2.6, 3.4]), 1.7, .5, slot=0, steps=2)
        m.join(upright(lever, (x, 45, z + 2.0), (0, 0, turn)))
        m.join(upright(screw(2.2, .5, 5, 35), (x, 45, z + 3.7)))
    # Strap lugs with split rings.
    for side in (-1, 1):
        m.join(cylinder(3.4, 1.6, 24, bevel=.4, slot=5), (side * 69.0, 58, 0), (0, 0, -90 * side))
        m.join(Mesh().join(torus(2.4, .7, 18, 6, 5), rot=(90, 0, 0)), (side * 71.6, 58, 0))
        ring = Mesh().join(torus(5.2, .55, 30, 6, 5), rot=(90, 0, 0))
        m.join(ring, (side * 73.6, 53.9, 0), (0, 90 if side > 0 else -90, side * 14))
    # Top: speed dial, release, advance lever, counter, shoe and rewind knob.
    top = 73.4
    m.join(cylinder(9.6, 1.0, 48, slot=2), (-28, top, 0))
    m.join(knurl(9.2, 5.2, 40, .45, .5, per=3), (-28, top + .8, 0))
    speeds = "B 1 2 4 8 15 30 60 125 250 500 1000".split()
    m.join(lathe([(8.1, 6.0), (8.1, 6.15), (0, 6.15)], 40, 0), (-28, top, 0))
    for i, text in enumerate(speeds):
        m.join(round_text(text, 6.7, 1.45, i * 360 / len(speeds), weight=.17, depth=.12, slot=2), (-28, top + 6.15, 0))
    m.join(lathe(turned([(7.0, 0), (6.8, 1.4), (5.4, 2.0)], [(5.4, 2.0), (5.2, 3.8), (4.6, 4.2), (3.6, 3.6)], [(3.6, 3.6), (3.4, 4.6), (2.4, 5.2), (1.1, 5.1)], [(1.1, 5.1), (.9, 3.9), (0, 3.9)]), 48, 5), (-46, top, 0))
    m.join(cylinder(7.6, 2.0, 48, bevel=.4), (-46, top - .1, 0))
    m.join(plate(arm([(-46, 0), (-50, 9), (-42, 16.2), (-28, 17.4), (-18, 17.8)], [6.2, 4.6, 3.0, 2.7, 2.4]), 1.9, .5, steps=2), (0, top + 1.2, 0))
    m.join(cylinder(2.3, 5.2, 20, bevel=.8), (-18, top + 1.4, -18.2))
    m.join(lathe([(5.0, 0), (5.0, .8), (4.5, 1.1), (3.9, 1.1), (3.8, .5), (0, .5)], 40, 5), (-60, top - .1, 1))
    m.join(plate(circle(3.8, 32), .2, slot=3), (-60, top + .5, 1))
    for w, d, h, y, slot in ((20.5, 20, 1.1, 0, 5),):
        m.join(box(w, h, d, .25, 2, slot), (3, top + y, 0))
        for side in (-1, 1):
            m.join(box(1.3, 3.2, d, .25, 2, slot), (3 + side * 9.6, top, 0))
            m.join(box(3.4, 1.0, d, .25, 2, slot), (3 + side * 8.5, top + 2.9, 0))
        m.join(cylinder(1.7, .3, 24, slot=2), (3, top + 1.0, 0))
    low = 68.2
    m.join(cylinder(9.6, 1.5, 48, bevel=.3), (57.5, low, 0))
    m.join(knurl(8.7, 7.2, 40, .55, .6, per=3), (57.5, low + 1.6, 0))
    m.join(lathe([(7.4, 8.7), (7.4, 9.1), (6.6, 9.4), (0, 9.4)], 40, 5), (57.5, low, 0))
    m.join(plate(arm([(-2.6, 0), (2.6, 0)], [.7, .7], 2), .1, slot=2), (57.5, low + 9.4, 0), (0, 40, 0))
    m.join(lettering("MACPOLY", 3.5, .13, .12, .32, slot=2), (26.5, top, -4.5))
    m.join(lettering("NO. 1954 025", 1.9, .13, .12, slot=2), (26.5, top, 1.5))
    return m


def lens(length_mm, r, apertures, distances, name):
    """A prime lens that stands on its mount, in mm, and its engravings and iris blades as a second mesh. Slots: 0 black, 1 metal ring, 2 inner black, 3 white, 4 orange, 5 front glass, 6 inner glass, 7 blades."""
    m, marks, h, k = Mesh(), Mesh(), length_mm, r / 27
    m.join(lathe([(r * .82, -3), (r * .82, 0), (r * 1.0, 0), (r * 1.0, 1.1), (r * .985, 1.5)], 40, 1, crease=30))
    m.join(knurl(r * 1.0, 3.4, 60, .35, .3, 1, 2), (0, 1.5, 0))
    m.join(lathe([(r * .93, 4.8), (r * .965, 5.1), (r * .965, h * .285), (r * .94, h * .29)], 40, 0, crease=30))
    a, b = h * .29, h * .52
    rows, ribs, per = [], 12, 8
    for y, inset, deep in ((a, 1.0, 0), (a + .5, .3, .4), (a + 1.2, 0, 1), (b - 1.2, 0, 1), (b - .5, .3, .4), (b, 1.0, 0)):
        row = []
        for i in range(ribs * per):
            rr = r * 1.085 - inset - deep * 2.0 * k * (.5 + .5 * cos(tau * i / per)) ** 3
            ang = tau * i / (ribs * per)
            row.append((rr * cos(ang), y, rr * sin(ang)))
        rows.append(row)
    m.grid(rows, True, 0, True, flip=True)
    for y, up in ((a, False), (b, True)):
        m.join(lathe([(r * 1.085 - 1.0, y), (r * .9, y)] if up else [(r * .9, y), (r * 1.085 - 1.0, y)], 36, 0))
    m.join(lathe([(r * .95, b), (r * .955, b + .4), (r * .955, h * .60), (r * .95, h * .607)], 40, 1, crease=30))
    c = h * .61
    m.join(lathe([(r * .94, c), (r * .985, c + .4), (r * .985, c + h * .105), (r * .96, c + h * .11)], 40, 0, crease=30))
    m.join(knurl(r * 1.0, h * .06, 56, .5, .3, 0, 2), (0, c + h * .11, 0))
    d = c + h * .17
    m.join(lathe([(r * .95, d), (r * .95, d + h * .03), (r * .97, d + h * .035), (r * 1.0, h - 1), (r * .99, h - .2), (r * .965, h), (r * .94, h - .3)]
                 + [(r * (.93 if i % 2 else .915), h - .6 - i * .45) for i in range(9)] + [(r * .90, h - 5), (r * .89, h - 5.2), (r * .70, h - 6.4), (r * .69, h - 8.5)], 40, 0, crease=20))
    m.join(lathe([(r * .69, h - 8.4), (r * .66, h - 8.6), (r * .655, h - 14), (r * .56, h - 14.1), (r * .55, h - 17), (r * .50, h - 17.1), (r * .48, h - 21), (0, h - 21)], 36, 2, crease=20))
    m.join(lathe([(r * .69, h - 9.2)] + [(r * .69 * cos(pi / 2 * i / 10), h - 9.2 + r * .16 * sin(pi / 2 * i / 10)) for i in range(1, 11)][:-1] + [(0, h - 9.2 + r * .16)], 36, 5, crease=80))
    m.join(lathe([(r * .54, h - 16.6)] + [(r * .54 * cos(pi / 2 * i / 8), h - 16.6 + r * .13 * sin(pi / 2 * i / 8)) for i in range(1, 8)] + [(0, h - 16.6 + r * .13)], 32, 6, crease=80))
    for i in range(10):
        blade = [(r * .22 * cos(q) + 0, r * .22 * sin(q)) for q in (0, .35, .7)] + [(r * .55 * cos(q), r * .55 * sin(q)) for q in (1.1, .8, .5, .2)]
        marks.join(plate(blade, .12, slot=7), (0, h - 17.05 + i * .02, 0), (0, 36 * i, 0))
    # Engravings. The index marks sit on the metal ring.
    for i, text in enumerate(apertures):
        marks.join(wrap(lettering(text, h * .052, .15, .08), r * .985, (i - (len(apertures) - 1) / 2) * 17), (0, c + h * .057, 0), slot=3)
    for i, (metres, feet) in enumerate(distances):
        turn = (i - (len(distances) - 1) / 2) * 24
        marks.join(wrap(lettering(metres, h * .05, .15, .08), r * .965, turn), (0, h * .235, 0), slot=3)
        marks.join(wrap(lettering(feet, h * .05, .15, .08), r * .965, turn + 1.5), (0, h * .155, 0), slot=4)
    for i, mark in enumerate((-30, -20, -11, 0, 11, 20, 30)):
        marks.join(wrap(plate([(-.18, -h * .022), (.18, -h * .022), (.18, h * .022), (-.18, h * .022)], .08, bottom=False), r * .955, mark), (0, h * .565, 0), slot=4 if mark == 0 else 0)
    slope = round_text(name, r * .80, r * .082, 0, weight=.14, depth=.1, spacing=.34, slot=3)
    marks.join(slope.bend(lambda x, y, z: (x, y + h - 5.2 - 1.2 * (r * .89 - hypot(x, z)) / (r * .19), z)))
    return m, marks


def film(length_mm, coil):
    """A leader with sprocket holes that comes out of the cartridge along +X and curls up."""
    m = Mesh()
    pitch, n = 4.75, int(length_mm / 4.75)
    def at(d, y):
        if d < length_mm * .55: return (d, y, 0)
        a = (d - length_mm * .55) / coil
        return (length_mm * .55 + coil * sin(a), y, coil * (1 - cos(a)))
    ys = [0, 1.6, 4.4, 8, 17.5, 27, 30.6, 33.4, 35]
    for i in range(n):
        for u0, u1, hole in ((0, 1.4, False), (1.4, 3.4, True), (3.4, 4.75, False)):
            for j in range(8):
                if hole and j in (1, 6): continue
                a, b = i * pitch + u0, i * pitch + u1
                m.face([m.point(p) for p in (at(a, ys[j]), at(b, ys[j]), at(b, ys[j + 1]), at(a, ys[j + 1]))], 0)
    return m


def cartridge():
    """Slots: 0 label, 1 metal, 2 black, 3 print."""
    m = cylinder(12.4, 42, 48, slot=0)
    out = Mesh().join(m, (0, 3, 0))
    out.join(lathe([(0, 0), (6, 0), (6, 2), (12.7, 2), (13, 2.4), (13, 4.2), (12.5, 4.5)], 48, 1, crease=30))
    out.join(box(9, 41, 3.2, .5, 2, 0), (10.5, 3.5, 9.6), (0, 0, 0)).join(box(1.2, 37, 2.0, slot=2), (15, 5.5, 9.6))
    band = Mesh()
    band.join(wrap(lettering("MACPOLY", 5.4, .19, .06, .26), 12.4, 0), (0, 32, 0), slot=3)
    band.join(wrap(lettering("400", 9.5, .16, .06, .26), 12.4, 0), (0, 21.5, 0), slot=3)
    band.join(wrap(lettering("24X36 COLOR", 2.7, .16, .06), 12.4, 0), (0, 13, 0), slot=3)
    return out.join(band, rot=(0, -14, 0))


def bulb():
    """A hanging lamp. Slots: 0 brass, 1 glow, 2 cord."""
    m = lathe(turned([(0, -.085), (.045, -.07), (.066, -.02), (.055, .035), (.028, .075)]), 32, 1)
    m.join(lathe([(.028, .07), (.034, .075), (.034, .12), (.02, .135), (.006, .14)], 32, 0))
    return m.join(cylinder(.006, 3, 8, slot=2), (0, .13, 0))


def build(s):
    """A rangefinder with a fast prime, a spare telephoto and a roll of film on a walnut bench."""
    s.tool("scene_new", template="empty", name="LeicaOpticalAtelier")
    s.material("SatinTitaniumPlate", (.66, .66, .67), .27, 1.0, surfacePattern="brushedMetal", patternScale=26)
    s.material("PolishedSteel", (.80, .80, .82), .12, 1.0)
    s.material("TwillCarbonGrip", (.05, .052, .058), .34, .1, clearcoat=.55, clearcoatRoughness=.12, surfacePattern="carbonWeave", patternScale=34)
    s.material("AnodizedBlackBarrel", (.018, .018, .021), .3, .5)
    s.material("InnerBlack", (.006, .006, .007), .6)
    s.material("MachinedBrassCollar", (.92, .66, .28), .2, 1.0)
    s.material("CrimsonDotBadge", (.72, .012, .018), .15, clearcoat=1.0, clearcoatRoughness=.03)
    s.material("MultiCoatedLensGlass", (.97, .98, 1), .01, transmission=1.0, ior=1.6, iridescence=1.0, iridescenceThicknessNM=485)
    s.material("InnerLensGlass", (.10, .06, .16), .02, .55, clearcoat=1.0, clearcoatRoughness=.01, iridescence=1.0, iridescenceThicknessNM=360)
    s.material("IrisBlades", (.16, .16, .17), .35, .9)
    s.material("ViewfinderGlass", (.03, .06, .09), .02, .4, clearcoat=1.0, clearcoatRoughness=.01, iridescence=.8, iridescenceThicknessNM=420)
    s.material("WhitePaint", (.85, .85, .82), .5)
    s.material("OrangePaint", (.95, .36, .04), .5)
    s.material("ArtisanWalnutDesk", (.17, .078, .036), .4, clearcoat=.4, clearcoatRoughness=.16, surfacePattern="woodGrain", patternScale=7.5)
    s.material("DarkSlateBackdrop", (.045, .05, .058), .8, surfacePattern="venetianPlaster", patternScale=1.3)
    s.material("ShelfWood", (.10, .05, .028), .5, surfacePattern="woodGrain", patternScale=3)
    s.material("AmberFilmReel", (.93, .50, .03), .3, clearcoat=.6, clearcoatRoughness=.08)
    s.material("FilmBase", (.16, .07, .035), .16, .1, clearcoat=.8, clearcoatRoughness=.05, doubleSided=True)
    s.material("StrapLeather", (.17, .06, .024), .5)
    s.material("LinenThread", (.75, .64, .46), .75)
    s.material("WarmBokehAccent", (1, .75, .4), .5, emissive=[2.6, 1.35, .42])
    s.material("CoolBokehAccent", (.6, .8, 1), .5, emissive=[.6, 1.15, 2.1])

    # Bench and wall.
    bench = Mesh()
    for i in range(13):
        bench.join(box(9, .16, .397, .006, 1), (0, -.16, -2.55 + i * .4))
    s.mesh("WalnutWorkbench", bench, "ArtisanWalnutDesk")
    s.mesh("AtelierBackdrop", box(12, 6, .16), "DarkSlateBackdrop", (0, -1, -3.3))
    s.mesh("Shelf", box(9, .09, .6, .01, 2), "ShelfWood", (0, 1.42, -2.9))

    steel = ["SatinTitaniumPlate", "TwillCarbonGrip", "InnerBlack", "ViewfinderGlass", "WhitePaint", "PolishedSteel"]
    s.mesh("RangefinderHero", body(), steel, CAMERA_AT, (0, YAW, 0), (MM,) * 3)
    def on_body(x, y, z): return add(CAMERA_AT, rotate((x * MM, y * MM, z * MM), (0, YAW, 0)))
    glass = ["AnodizedBlackBarrel", "MachinedBrassCollar", "InnerBlack", "WhitePaint", "OrangePaint", "MultiCoatedLensGlass", "InnerLensGlass", "IrisBlades"]
    lens50, marks50 = lens(44, 25.5, "16 11 8 5.6 4 2.8 2 1.4".split(), (("5", "16"), ("3", "10"), ("2", "7"), ("1.5", "5"), ("1", "3.3"), ("0.7", "2.3")), "MACPOLY OPTIK 1:1.4/50")
    for name, part in (("Mounted50mmLens", lens50), ("Mounted50mmEngraving", marks50)):
        s.mesh(name, part, glass, on_body(AXIS[0], AXIS[1], 19), (90, YAW, 0), (MM,) * 3)
    s.modifier("Mounted50mmLens", "subdivide", levels=1, pinBoundaryCorners=True)
    badge = lathe([(4.4, 0), (4.4, .5), (4.0, .9), (0, 1.0)], 48).join(lettering("M", 3.6, .2, .1), (0, 1.0, 0), slot=1)
    s.mesh("SignatureRedDot", badge, ["CrimsonDotBadge", "WhitePaint"], on_body(-52, 47, 16.6), (90, YAW, 0), (MM,) * 3)
    lens90, marks90 = lens(72, 26, "22 16 11 8 5.6 4 2.8".split(), (("10", "33"), ("5", "16"), ("3", "10"), ("2", "7"), ("1.5", "5")), "MACPOLY OPTIK 1:2.8/90")
    for name, part in (("Telephoto90mmLens", lens90), ("Telephoto90mmEngraving", marks90)):
        s.mesh(name, part, ["AnodizedBlackBarrel", "SatinTitaniumPlate"] + glass[2:], (1.12, .032, .02), (0, 8, 0), (MM,) * 3)
    s.modifier("Telephoto90mmLens", "subdivide", levels=1, pinBoundaryCorners=True)
    cap = knurl(27, 7, 60, .5, .7, per=2).join(round_text("MACPOLY", 15, 5, 0, weight=.14, depth=.2, slot=1), (0, 7, 0)).join(lathe([(23, 7), (22.6, 7.25), (22.2, 7)], 48))
    s.mesh("LensCap", cap, ["AnodizedBlackBarrel", "WhitePaint"], (.74, 0, .84), (0, -20, 0), (MM,) * 3)

    # Film.
    s.mesh("FilmCanister35mm", cartridge(), ["AmberFilmReel", "SatinTitaniumPlate", "InnerBlack", "InnerBlack"], (-1.30, 0, .46), (0, 14, 0), (MM,) * 3)
    s.mesh("FilmCanisterCap", lathe([(12.5, 44.4), (13, 44.7), (13, 46.5), (12.7, 46.9), (6.4, 46.9), (6.2, 49.4), (5.6, 50), (3.6, 50), (3.4, 47), (0, 47)], 40), "MachinedBrassCollar", (-1.30, 0, .46), scale=(MM,) * 3)
    s.mesh("FilmLeader", film(78, 11), "FilmBase", add((-1.30, 0, .46), rotate((15 * MM, 5.5 * MM, 9.6 * MM), (0, 14, 0))), (0, 14, 0), (MM,) * 3)
    s.instance("FilmCanister35mm", "FilmCanisterLying", (-1.02, .137, -.42), (90, 0, 62), MM)
    s.instance("FilmCanisterCap", "FilmCanisterLyingCap", (-1.02, .137, -.42), (90, 0, 62), MM)

    # Neck strap.
    path = spline([(73.5, 46, 0), (77, 30, -2), (82, 8, -12), (90, 1.6, -36), (84, 1.6, -72), (50, 1.6, -98), (0, 1.6, -104), (-60, 1.6, -98), (-92, 1.6, -72), (-94, 1.6, -40), (-84, 8, -12), (-77, 30, -2), (-73.5, 46, 0)], 4)
    strap, rows = Mesh(), []
    for i, p in enumerate(path):
        d = unit(sub(path[min(i + 1, len(path) - 1)], path[max(0, i - 1)]))
        flat = smoothstep(26, 4, p[1])
        side = unit(sub(mix((0, 0, 1), cross((0, 1, 0), d), flat), mul(d, dot(mix((0, 0, 1), cross((0, 1, 0), d), flat), d))))
        if rows and dot(side, rows[-1][1]) < 0: side = mul(side, -1)
        up = cross(d, side)
        w = lerp(4.0, 6.5, smoothstep(0, 9, min(i, len(path) - 1 - i)))
        rows.append((p, side, up, w))
    ring = [(-1, -.7), (-1, .3), (-.86, .8), (.86, .8), (1, .3), (1, -.7)]
    strap.grid([[add(p, add(mul(side, w * a), mul(up, b))) for a, b in ring] for p, side, up, w in rows], True, flip=True)
    for i in range(3, len(rows) - 3):
        for a in (-.78, .78):
            q = [add(r[0], add(mul(r[1], r[3] * a), mul(r[2], .82 if dot(r[2], (0, 1, 0)) > -.5 else -.75))) for r in (rows[i], rows[i + 1])]
            strap.join(capsule(q[0], mix(q[0], q[1], .72), .34, 4), slot=1)
    s.mesh("NeckStrap", strap, ["StrapLeather", "LinenThread"], CAMERA_AT, (0, YAW, 0), (MM,) * 3)

    # Out of focus behind: lamps and the shelf.
    s.mesh("BokehBulb_L", bulb(), ["MachinedBrassCollar", "WarmBokehAccent", "InnerBlack"], (-1.75, 1.18, -2.3))
    for i, (name, x, y, z) in enumerate((("BokehBulb_CL", -.72, 1.02, -2.45), ("BokehBulb_C", .52, 1.24, -2.35), ("BokehBulb_R", 1.72, 1.0, -2.3), ("BokehBulb_RR", 2.6, 1.3, -2.5))):
        s.instance("BokehBulb_L", name, (x, y, z))
        if i == 0: recolor(s, name, "MachinedBrassCollar", "CoolBokehAccent", "InnerBlack")
    for i, (x, turn, k) in enumerate(((-2.0, 30, 1.0), (-1.45, 200, .85), (-.2, 90, 1.1), (.95, 10, .9), (2.1, 70, 1.05)), 1):
        s.instance("Telephoto90mmLens", f"ShelfLens{i}", (x, 1.54, -2.85), (0, turn, 0), MM * k * .8)

    s.tool("environment_set", preset="studio", backgroundColor=[.015, .018, .024], exposureStops=0.0, ambientIntensity=.16, hdriRotationDegrees=55.0, hdriVisibleInBackground=False)
    light(s, "OpticalKeySoftbox", (2.3, 2.5, 2.0), (0, .4, .1), (1.7, 1.2), (1, .94, .86), 12)
    light(s, "FrontLensGlintCard", (-1.5, 1.7, 3.2), (.1, .4, .3), (1.5, .6), (.85, .94, 1), 5)
    light(s, "CoolTitaniumRim", (-2.6, 1.9, -1.4), (0, .5, 0), (1.6, .9), (.58, .78, 1), 12)
    light(s, "WarmDeskAccent", (2.6, 1.2, -1.7), (.4, .4, 0), (1.2, .8), (1, .72, .42), 9)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx")
    camera(s, "OpticalMacroCam", (.42, 1.22, 3.55), (-.06, .41, .1), 41, 3.2, 3.25)
