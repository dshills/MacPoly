"""A candlelit palace salon: a crystal chandelier with bead swags, a carved marble fireplace, walnut bookcases of real books,
gilt panelling, a concert grand, a gilded armchair and a marble floor."""
from scenes.parts_interior import *


def crystal(m, at, r, long, slot, sides=6):
    """One cut drop that hangs from a point."""
    m.join(lathe([(0, -long), (r * .75, -long * .72), (r, -long * .5), (r * .45, -long * .12), (0, 0)], sides, slot, smooth=False), at)


def swag(m, a, b, sag, count, r, slot):
    """A chain of faceted beads between two points."""
    for i in range(count + 1):
        t = i / count
        p = add(mix(a, b, t), (0, -4 * sag * t * (1 - t), 0))
        m.join(lathe([(0, -r), (r, 0), (0, r)], 5, slot, smooth=False), p, (0, 36 * (i % 2), 0))


def chandelier_arm():
    """One arm of the chandelier with its candle, drops and swags. It points along +Z. Slots: brass, crystal, wax, flame, wick."""
    m, step = Mesh(), tau / 12
    def branch(line, size, r):
        m.join(tube(smooth_line(line, 5), size, 8))
        x, y, z = line[-1]
        m.join(lathe([(0, 0), (.018, 0), (.022, .015), (.062, .032), (.075, .048), (.070, .050), (.03, .038), (.016, .05), (.020, .085), (0, .085)], 18), (x, y, z))
        m.join(candle(.13, .013), (x, y + .07, z))
        for p, _ in around(6, .068): crystal(m, (x + p[0], y + .040, z + p[2]), .010, .055, 1, 5)
        m.join(sphere(.016, 10, 6), (x, y - .012, z)); crystal(m, (x, y - .02, z), .017, .095, 1)
    branch([(0, -.10, .06), (0, -.24, .26), (0, -.26, .52), (0, -.10, .76), (0, .06, .84), (0, .12, .84)], .012, 0)
    m.join(tube(smooth_line([(0, -.10, .70), (0, -.02, .66), (0, -.03, .60), (0, -.07, .62)], 4), .007, 6))
    turn = lambda p, a: rotate(p, (0, a * 180 / pi, 0))
    branch([turn(p, step / 2) for p in ((0, .34, .05), (0, .26, .20), (0, .28, .38), (0, .42, .50), (0, .50, .50))], .009, 0)
    swag(m, (0, .165, .84), turn((0, .165, .84), step), .10, 13, .0095, 1)
    swag(m, (0, .165, .83), turn((0, .545, .50), step / 2), .06, 11, .008, 1)
    swag(m, turn((0, .545, .50), step / 2), (0, 1.02, .05), .10, 15, .008, 1)
    swag(m, turn((0, .54, .50), step / 2), turn((0, .54, .50), step * 1.5), .07, 9, .008, 1)
    swag(m, (0, -.24, .30), (0, -.62, .02), .05, 11, .009, 1)
    crystal(m, turn((0, -.24, .30), step / 2), .014, .08, 1)
    return m


def chandelier_stem():
    """Slots: brass, crystal."""
    m = Mesh().join(lathe(smooth_line([(.012, -.62), (.04, -.60), (.05, -.55), (.02, -.50), (.05, -.42), (.12, -.30), (.13, -.22), (.06, -.12), (.075, -.02), (.05, .06), (.03, .16), (.07, .26), (.08, .34), (.035, .44), (.03, .60), (.06, .70), (.05, .80), (.018, .90), (.055, 1.0), (.06, 1.03), (.02, 1.06), (.012, 1.12)], 2), 16, crease=180))
    crystal(m, (0, -.62, 0), .055, .17, 1, 10)
    m.join(torus(.30, .010, 40, 6), (0, -.24, 0)); m.join(torus(.05, .006, 24, 6), (0, 1.02, 0))
    for k in range(14): m.join(torus(.020, .0045, 8, 4), (0, 1.14 + .032 * k, 0), (90, 90 * (k % 2), 0), (1, 1, 1))
    m.join(lathe([(0, 1.58), (.10, 1.58), (.17, 1.64), (.19, 1.66), (0, 1.66)], 28))
    return m


def fireplace():
    """A bolection chimneypiece with scrolls and a carved shell, faces +Z. Slots: marble, iron, soot, gilt."""
    m = Mesh()
    for x in (-1.08, 1.08):
        m.join(box(.42, 1.34, .42, .008, 1), (x, 0, 0)); m.join(box(.48, .16, .48, .012, 2), (x, 0, 0)); m.join(picture_frame(.26, .86, .9), (x, .28, .21))
        m.join(blade(smooth_line([(x, .32, .22), (x, .55, .25), (x, .90, .25), (x, 1.10, .30), (x, 1.22, .32)], 3), [.05, .055, .06, .065, .07, .075, .08, .085, .09, .09, .085, .08, .075], .035, (0, 0, 1), 8))
        for s in (-1, 1): m.join(cylinder(.055, .19, 20), (x - .095, 1.22, .30), (0, 0, -90))
        for k in range(5): m.join(blade(smooth_line([(x, .60, .27), (x + (k - 2) * .035, .78, .295), (x + (k - 2) * .055, .92, .29)], 3), [.004, .010, .013, .013, .012, .008, .003], .010, (0, 0, 1), 6))
    m.join(box(1.74, .30, .36, .006, 1), (0, 1.04, .02))
    m.join(rail(2.64, [(0, 0), (.02, 0), (.03, .03), (.05, .05), (.10, .07), (.12, .11), (.17, .125), (.18, .17), (0, .17)]), (0, 1.32, .20)); m.join(box(2.66, .17, .42), (0, 1.32, -.01)); m.join(box(2.92, .055, .62, .018, 3), (0, 1.49, .08))
    m.join(sweep([(.87, 0), (.87, .78), (.80, .90), (.62, .97), (0, 1.0), (-.62, .97), (-.80, .90), (-.87, .78), (-.87, 0)], [(-.09, .10), (-.09, .14), (-.05, .18), (.0, .19), (.03, .17), (.05, .20), (.07, .20), (.09, .16)], crease=40), (0, .04, .02))
    for k in range(9):
        a = lerp(-75, 75, k / 8) * pi / 180
        m.join(blade(smooth_line([(0, 1.06, .205), (sin(a) * .11, 1.06 + cos(a) * .11, .245), (sin(a) * .19, 1.06 + cos(a) * .18, .215)], 3), [.005, .013, .020, .025, .026, .022, .010], .014, (0, 0, 1), 8))
    for s in (-1, 1):
        for q in range(2): m.join(tube(smooth_line([(s * (.12 + .28 * q), 1.09, .21), (s * (.24 + .28 * q), 1.17, .225), (s * (.36 + .28 * q), 1.14, .225), (s * (.37 + .28 * q), 1.07, .22), (s * (.30 + .28 * q), 1.07, .22)], 4), [.018 * (1 - .75 * i / 16) for i in range(17)], 8))
    # Firebox, hearth stone, grate and logs.
    m.join(box(1.74, 1.06, .03, slot=2), (0, 0, -.40)); m.join(box(1.74, .03, .7, slot=2), (0, 1.04, -.1))
    for x in (-.86, .86): m.join(box(.04, 1.06, .6, slot=2), (x, 0, -.12), (0, -14 if x > 0 else 14, 0))
    m.join(box(3.0, .05, 1.3, .015, 2), (0, 0, .30))
    for s in (-1, 1):
        m.join(tube(smooth_line([(s * .42, .06, .10), (s * .46, .10, .06), (s * .42, .16, .03), (s * .42, .42, .03)], 4), .014, 8, 1)); m.join(lathe([(0, 0), (.025, .0), (.012, .02), (.035, .055), (.03, .085), (.01, .10), (0, .13)], 18, 3), (s * .42, .42, .03)); m.join(tube([(s * .42, .15, .03), (s * .42, .15, -.32)], .012, 6, 1))
    for z in (-.02, -.12, -.22): m.join(tube([(-.44, .15, z), (.44, .15, z)], .010, 8, 1))
    return m


def bookcase():
    """A walnut bookcase with columns, cornice and cupboards. Faces +Z, 2.5 wide and 3.6 high. Slots: wood, gilt."""
    m, w, h = Mesh(), 2.5, 3.6
    m.join(box(w, h - .25, .04, 0), (0, 0, -.24)); m.join(box(w + .06, .78, .56, .006, 1), (0, .10, 0)); m.join(box(w + .12, .12, .62, .012, 2), (0, 0, 0)); m.join(box(w + .12, .04, .62, .012, 2), (0, .88, 0))
    for x in (-w / 2 + .05, 0, w / 2 - .05): m.join(box(.10, h - 1.25, .46, .006, 1), (x, .92, 0)); m.join(blade([(x, .98, .23), (x, h - .40, .23)], .032, .022, (0, 0, 1), 10))
    for x in (-w / 2 + .05, 0, w / 2 - .05): m.join(box(.12, .08, .52, .01, 1, 1), (x, h - .41, 0)); m.join(box(.12, .06, .52, .01, 1, 1), (x, .92, 0))
    for k in range(6): m.join(box(w - .1, .034, .42, .005, 1), (0, .92 + .452 * k - .034 * (k > 0), 0))
    m.join(box(w + .02, .20, .50, .004, 1), (0, h - .33, 0)); m.join(rail(w + .30, cornice(.20)), (0, h - .19, .25)); m.join(box(w + .30, .19, .50), (0, h - .19, 0)); m.join(rail(w, [(0, 0), (.012, .004), (.012, .02), (0, .024)], 1), (0, h - .30, .25))
    for x in (-.93, -.31, .31, .93): m.join(picture_frame(.52, .60, 1), (x, .19, .28)); m.join(picture_frame(.40, .48, .4, 1), (x, .25, .28)); m.join(sphere(.018, 12, 8, 1), (x + (.21 if x in (-.93, .31) else -.21), .50, .30))
    return m


def corinthian(height, r=.25):
    """A fluted pilaster-column with two rows of curled leaves. Slots: marble, gilt."""
    m, shaft = Mesh(), height - r * 2.6
    m.join(fluted(shaft, r))
    y = shaft
    m.join(lathe([(r * .84, y - .02), (r * .95, y), (r * .95, y + .03), (r * .82, y + .04), (r * .86, y + r * 1.2), (r * 1.18, y + r * 2.1), (0, y + r * 2.1)], 24, 1))
    for ring, (up, size, count) in enumerate(((.03, r * 1.05, 10), (r * .75, r * 1.15, 10))):
        for p, turn in around(count, r * .92, ring * pi / count):
            leaf = Mesh()
            curl = [(0, 0), (size * .45, .012), (size * .82, .05), (size, .11), (size * .90, .14)]
            leaf.grid([[(x * k * r / .25, q, z - abs(x) * .015) for x in (-1, 0, 1)] for (q, z), k in zip(curl, (.055, .07, .066, .045, .015))], slot=1)
            m.join(leaf, (p[0], y + up, p[2]), (0, turn, 0))
    for k in range(4):
        a = 45 + 90 * k
        m.join(torus(r * .22, .018, 20, 8, 1), rotate((0, y + r * 1.85, r * 1.32), (0, a, 0)), (0, a, 90))
    m.join(box(r * 2.9, r * .22, r * 2.9, .012, 2), (0, y + r * 2.1, 0)); m.join(box(r * 2.6, r * .28, r * 2.6, .01, 1), (0, y + r * 2.32, 0))
    return m


def weave(m, points, slot, y):
    for f in triangles(points): m.face([m.point((points[i][0], y, -points[i][1])) for i in f], slot)


def petals(x, y, r, lobes, depth, turn=0.0, sx=1.0, n=6):
    """A lobed outline."""
    k = lobes * n
    return [(x + sx * r * (1 - depth + depth * cos(lobes * a)) * cos(a + turn), y + r * (1 - depth + depth * cos(lobes * a)) * sin(a + turn)) for a in (tau * i / k for i in range(k))]


def rosette():
    """One woven flower with a radius of 1."""
    m = Mesh()
    for i, (r, slot, depth) in enumerate(((1, 2, .28), (.82, 3, .28), (.5, 0, .15), (.2, 2, 0))): weave(m, petals(0, 0, r, 8, depth, n=5), slot, .0006 * i)
    return m


def rug(w=4.6, d=3.1):
    """A palace carpet of flat woven shapes, and the places (x, z, size) of its rosettes. Slots: crimson, navy, gold, cream."""
    m = Mesh()
    def flat(points, slot, up): weave(m, points, slot, .012 + .0006 * up)
    def plain(e, slot, up): flat([(-w / 2 + e, -d / 2 + e), (w / 2 - e, -d / 2 + e), (w / 2 - e, d / 2 - e), (-w / 2 + e, d / 2 - e)], slot, up)
    def flower(x, y, r, lobes, slot, up, depth, turn=0.0, sx=1.0): flat(petals(x, y, r, lobes, depth, turn, sx), slot, up)
    for i, (e, slot) in enumerate(((0, 2), (.035, 1), (.09, 2), (.105, 1), (.42, 2), (.435, 3), (.455, 0))): plain(e, slot, i)
    places = []
    def rosette(x, y, r, up=0): places.append((x, -y, r))
    for n, long, fixed, across in ((13, w - .53, d / 2 - .2625, False), (8, d - .53, w / 2 - .2625, True)):
        for i in range(n + 1):
            for s in (-1, 1):
                q = -long / 2 + long * i / n
                if across and i in (0, n): continue
                rosette(s * fixed if across else q, q if across else s * fixed, .115 if i % 2 == 0 else .075)
    for sx, r, lobes, slot, depth in ((1.55, .98, 16, 2, .05), (1.55, .95, 16, 1, .05), (1.55, .70, 12, 2, .09), (1.55, .67, 12, 3, .09), (1.5, .46, 10, 0, .14), (1.4, .30, 8, 2, .2), (1.4, .27, 8, 1, .2), (1.3, .13, 8, 3, .25)): flower(0, 0, r, lobes, slot, 7 + lobes // 20 + int((1 - r) * 12), depth, sx=sx)
    for i in range(12):
        a = tau * (i + .5) / 12
        rosette(1.27 * cos(a), .82 * sin(a), .085, 20)
    for i in range(-3, 4):
        for j in (-1, 0, 1):
            x, y = i * .56, j * .84 if i % 2 else j * .42 * 2
            if hypot(x / 1.62, y / 1.05) > 1.03: rosette(x, y, .10)
    for sx in (-1, 1):
        for sy in (-1, 1):
            flower(sx * 1.52, sy * .86, .30, 5, 2, 7, .3, atan2(sy, sx)); flower(sx * 1.52, sy * .86, .27, 5, 1, 8, .3, atan2(sy, sx)); rosette(sx * 1.52, sy * .86, .12, 9)
    return m, places


def build(s):
    bare(s, ["ChandelierWarmGlow", "HearthFireLight", "MoonlitWindowRim", "SalonFillSoftbox"], {
        "BallroomCheckeredMarble": {"surfacePattern": "marble", "patternScale": 1.6, "baseColor": [.70, .66, .58, 1], "roughness": .12, "clearcoat": .5},
        "PalacePlasterWall": {"surfacePattern": "none", "baseColor": [.50, .47, .39, 1], "roughness": .6},
        "GildedVersaillesBrass": {"surfacePattern": "none", "baseColor": [.83, .56, .20, 1], "roughness": .28},
        "BohemianLeadCrystal": {"transmission": 1.0, "ior": 1.6, "dispersion": .3, "roughness": .02},
        "HearthFireFlames": {"emissive": [3.2, 1.05, .15]}, "ChandelierCandleGlow": {"emissive": [3.0, 1.7, .55]},
        "FrenchWalnutCase": {"baseColor": [.16, .07, .03, 1], "roughness": .3, "patternScale": 9},
        "MoroccanLeatherTomes": {"baseColor": [.26, .035, .03, 1]},
        "SteinwayEbonyLacquer": {"roughness": .08}, "ForgedHearthIron": {"roughness": .5},
        "AntiqueSalonMirror": {"baseColor": [.80, .78, .72, 1], "roughness": .04},
        "configure_post_process": {"anamorphicGlare": .10, "bloomIntensity": .3, "filmGrain": .04},
        "BallroomHeroCam": {"position": [.45, 1.85, 4.7], "target": [0, 2.22, -3.2], "focalLengthMM": 24.0}})
    s.fstop, s.focus = 6.3, 6.5
    s.material("DarkMarble", (.055, .05, .052), .10, clearcoat=.6, surfacePattern="marble", patternScale=1.8)
    s.material("Soot", (.035, .028, .024), .95); s.material("Log", (.10, .055, .03), .95, surfacePattern="woodGrain", patternScale=6); s.material("Ember", (.4, .08, .01), .8, emissive=[1.8, .32, .03])
    for n, c in (("TomeGreen", (.05, .10, .05)), ("TomeNavy", (.03, .05, .11)), ("TomeTan", (.33, .18, .08)), ("TomeOchre", (.36, .22, .06))): s.material(n, c, .5)
    s.material("Paper", (.72, .64, .48), .85); s.material("SpineGilt", (.85, .60, .24), .35, 1.0)
    s.material("RugCrimson", (.27, .018, .025), .95); s.material("RugNavy", (.025, .035, .085), .95); s.material("RugGold", (.50, .31, .09), .9); s.material("RugCream", (.62, .54, .40), .95)
    s.material("IvoryKeys", (.88, .85, .77), .18, clearcoat=.5); s.material("EbonyKeys", (.012, .011, .012), .28); s.material("Felt", (.35, .02, .03), .95); s.material("StringSteel", (.75, .76, .78), .22, 1.0); s.material("Spruce", (.55, .33, .13), .38, surfacePattern="woodGrain", patternScale=5); s.material("StringCopper", (.72, .33, .15), .28, 1.0)
    s.material("Wine", (.18, .004, .012), .05, transmission=.55, ior=1.34); s.material("Drape", (.035, .10, .075), .85, sheenColor=[.12, .34, .25], sheenRoughness=.4)
    s.material("NightSky", (.05, .08, .16), .9, emissive=[.05, .09, .20])

    patch, size = checker(.52)
    tile_floor(s, "BallroomFloor", patch, size, ["BallroomCheckeredMarble", "DarkMarble"], -6.24, 6.24, -5.46, 7.0)
    carpet, places = rug()
    wool = ["RugCrimson", "RugNavy", "RugGold", "RugCream"]
    s.mesh("HearthSalonRug", carpet, wool, (0, 0, -1.75))
    for k, (x, z, r) in enumerate(places):
        spot = ((x, .0245, z - 1.75), (0, 0, 0), (r, 1, r))
        if k: s.instance("RugRosette", f"RugRosette_{k}", *spot)
        else: s.mesh("RugRosette", rosette(), wool, *spot)

    # Room. The back wall has a chimney breast; the sides have tall windows and mirrors.
    s.material("SalonBlue", (.17, .25, .30), .6)
    wall_mats = ["SalonBlue", "GildedVersaillesBrass"]
    s.mesh("PalaceBackWall", panel_wall(12.6, 6.3, 7, 1.05, crown=.55, gap=lambda x: abs(x) < 1), wall_mats, (0, 0, -5.45))
    s.mesh("PalaceLeftWall", panel_wall(12.6, 6.3, 6, 1.05, crown=.55, gap=lambda x: int((x + 6.3) / 2.1) % 2 == 0), wall_mats, (-6.2, 0, .85), (0, 90, 0)); s.instance("PalaceLeftWall", "PalaceRightWall", (6.2, 0, .85), (0, -90, 0))
    s.mesh("PalaceFrontWall", box(12.6, 6.3, .1), "PalacePlasterWall", (0, 0, 7.1)); s.mesh("PalaceCeiling", box(12.8, .1, 12.8), "PalacePlasterWall", (0, 6.3, .8))
    ceil_trim = Mesh()
    w, h = 9.9, 9.7
    ceil_trim.join(picture_frame(w, h, 2.2))
    for r, k in ((1.35, 1.8), (.50, 1.2)): ceil_trim.join(sweep(circle(r, 40), [(o * k, z * k) for o, z in PICTURE], True), (0, h / 2, 0))
    for p, _ in around(16, .82): ceil_trim.join(blade([(p[0] * .66, h / 2 + p[2] * .66, .004), (p[0], h / 2 + p[2], .035), (p[0] * 1.28, h / 2 + p[2] * 1.28, .004)], [.01, .055, .008], .02, (0, 0, 1), 8))
    s.mesh("CeilingMouldings", ceil_trim, "GildedVersaillesBrass", (0, 6.298, -1.65 - h / 2), (90, 0, 0))
    dent = Mesh()
    for k in range(50): dent.join(box(.12, .10, .07), (-6.17 + .252 * k, 5.62, -5.38))
    s.mesh("GildedCrownMolding", dent, "GildedVersaillesBrass")
    s.mesh("BallroomColumn_L1", corinthian(5.72), ["CarraraHearthMarble", "GildedVersaillesBrass"], (-5.35, 0, -5.0))
    for n, x in (("R1", 5.35), ("L2", -1.80), ("R2", 1.80)): s.instance("BallroomColumn_L1", "BallroomColumn_" + n, (x, 0, -5.0))

    # Side windows with drapes, seen at an angle.
    arched = pointed(1.35, 2.9, .5, 12)
    win = Mesh().join(sweep(arched, [(.16, 0), (.16, .05), (.10, .09), (.04, .09), (0, .05), (-.02, 0)], crease=28)).join(prism([(x, y) for x, y in arched], .02, 1), (0, 0, .015))
    for x in (-.34, 0, .34): win.join(box(.035, 3.52, .04), (x, 0, .03))
    for y in (.02, .72, 1.44, 2.16, 2.88): win.join(box(1.35, .035, .04), (0, y, .03))
    s.mesh("SideWindow", win, ["GildedVersaillesBrass", "NightSky"], (-6.17, .62, -2.30), (0, 90, 0))
    s.mesh("SideMirror", win, ["GildedVersaillesBrass", "AntiqueSalonMirror"], (6.17, .62, -2.30), (0, -90, 0))
    s.instance("SideWindow", "SideWindow_2", (-6.17, .62, 1.90), (0, 90, 0)); s.instance("SideMirror", "SideMirror_2", (6.17, .62, 1.90), (0, -90, 0))
    s.mesh("WindowDrape", curtain(.95, 4.4, 5, .07, 2, 7, 14, .62, .34), "Drape", (-6.02, .02, -3.35), (0, 90, 0))
    for k, z in enumerate((-1.25, .85, 2.95)): s.instance("WindowDrape", f"WindowDrape_{k}", (-6.02, .02, z), (0, 90, 0))
    s.mesh("DrapePole", tube([(-6.02, 4.45, -4.0), (-6.02, 4.45, 3.6)], .03, 12), "GildedVersaillesBrass")

    # The fireplace, its fire, mirror and mantel things.
    s.mesh("VersaillesMarbleHearth", fireplace(), ["CarraraHearthMarble", "ForgedHearthIron", "Soot", "GildedVersaillesBrass"], (0, 0, -4.98))
    rng, logs, fire = random.Random(3), Mesh(), Mesh()
    for k, (x, y, z, a, r) in enumerate(((0, .21, -.05, 4, .055), (.02, .21, -.19, -5, .06), (-.03, .30, -.12, 9, .05), (.08, .37, -.13, -16, .038))):
        logs.join(tube([(-.36 + .06 * i, r * .16 * sin(i * 1.7 + k), r * .14 * cos(i * 2.1 + k)) for i in range(13)], [r * (1 + .07 * noise(i * .9, k)) for i in range(13)], 9), (x, y, z), (0, a, 0))
    for k in range(8): logs.join(rock(.03 * rng.uniform(.6, 1.3), k, 4), (rng.uniform(-.40, .40), .085, rng.uniform(-.28, .02)), slot=1)
    for k in range(17):
        x, z, h = rng.uniform(-.34, .34), rng.uniform(-.20, -.02), rng.uniform(.20, .50)
        h *= 1 - .8 * abs(x)
        line = [(x + .035 * sin(i * 1.1 + k * 2) * i / 5, .27 + h * i / 8, z + .02 * cos(i + k)) for i in range(9)]
        fire.join(tube(line, [h * .24 * sin(pi * (i / 8 * .82 + .12)) ** 1.1 * (1 - i / 9) + .001 for i in range(9)], 5))
    s.mesh("HearthLogs", logs, ["Log", "Ember"], (0, 0, -4.98)); s.mesh("HearthFlames", fire, "HearthFireFlames", (0, 0, -4.98))
    over = pointed(1.70, 1.45, .62, 12)
    glass = Mesh().join(prism(over, .02, 1), (0, 0, .02)).join(sweep(over, [(-.03, .02), (-.02, .05), (.03, .06), (.05, .09), (.10, .10), (.14, .07), (.16, .02)], True, 0, 40))
    for k in range(11):
        a = lerp(-80, 80, k / 10) * pi / 180
        glass.join(blade(smooth_line([(0, 2.44, .08), (sin(a) * .13, 2.44 + cos(a) * .16, .13), (sin(a) * .23, 2.44 + cos(a) * .28, .09)], 3), [.006, .014, .022, .027, .026, .020, .006], .013, (0, 0, 1), 6))
    s.mesh("OvermantelMirrorGlass", glass, ["GildedVersaillesBrass", "AntiqueSalonMirror"], (0, 1.62, -5.42))
    s.mesh("MantelCandle_L", Mesh().join(lathe([(0, 0), (.055, 0), (.058, .01), (.02, .03), (.014, .10), (.022, .12), (.012, .15), (.014, .19), (.034, .21), (.036, .22), (0, .22)], 16, 3)).join(candle(.20, .016), (0, .215, 0)), ["BeeswaxCandleSSS", "ChandelierCandleGlow", "ForgedHearthIron", "GildedVersaillesBrass"], (-1.12, 1.545, -4.86))
    for k, (x, z) in enumerate(((-.90, -4.90), (.90, -4.90), (1.12, -4.86))): s.instance("MantelCandle_L", "MantelCandle_R" if k == 2 else f"MantelCandle_{k}", (x, 1.545, z), (0, 0, 0), .85 if k < 2 else 1)
    clock = Mesh().join(box(.34, .05, .16, .012, 2)).join(blade(smooth_line([(0, .05, 0), (0, .14, 0), (0, .28, 0), (0, .40, 0), (0, .46, 0)], 2), [.13, .11, .12, .13, .125, .09, .05, .03, .02], .055, (0, 0, 1), 10)).join(cylinder(.075, .02, 28, slot=1), (0, .27, .055), (90, 0, 0)).join(torus(.078, .008, 28, 5), (0, .27, .068), (90, 0, 0)).join(box(.004, .05, .003, slot=2), (0, .27, .076)).join(box(.004, .035, .003, slot=2), (0, .27, .076), (0, 0, -110)).join(sphere(.03, 16, 10), (0, .53, 0))
    s.mesh("MantelClock", clock, ["GildedVersaillesBrass", "IvoryKeys", "EbonyKeys"], (0, 1.545, -4.86))

    # Bookcases.
    s.mesh("GrandBookshelf_Left", bookcase(), ["FrenchWalnutCase", "GildedVersaillesBrass"], (-3.55, 0, -5.12)); s.instance("GrandBookshelf_Left", "GrandBookshelf_Right", (3.55, 0, -5.12))
    tomes = ["MoroccanLeatherTomes", "TomeGreen", "TomeNavy", "TomeTan", "TomeOchre", "Paper", "SpineGilt"]
    for k in range(2): s.mesh(f"Books_{k}", book_row(1.13, .38, .24, 21 + k, 5, 1), tomes, (-4.15 + (k % 2) * 1.2, .92 + .452 * (k // 2), -5.10))
    n = 0
    for side in (-1, 1):
        for shelf in range(5):
            for half in (0, 1):
                k = n; n += 1
                if k < 2: continue
                s.instance(f"Books_{(k // 2 + k) % 2}", f"Books_{k}", (side * 3.55 - .60 + 1.2 * half, .92 + .452 * shelf, -5.10))
    ladder = Mesh()
    for x in (-.2, .2): ladder.join(tube([(x, 0, 0), (x, 3.30, 0)], .016, 7)); ladder.join(tube(smooth_line([(x, 3.30, 0), (x, 3.37, -.02), (x, 3.36, -.08)], 3), .012, 6, 1)); ladder.join(cylinder(.035, .02, 14, slot=1), (x - .01, .035, 0), (0, 0, -90))
    for k in range(10): ladder.join(box(.40, .025, .07, .005, 1), (0, .30 + .31 * k, 0))
    s.mesh("LibraryLadder", ladder, ["FrenchWalnutCase", "GildedVersaillesBrass"], (-2.95, 0, -4.32), (-9, 0, 0)); s.instance("LibraryLadder", "LibraryLadder_R", (4.05, 0, -4.32), (-9, 0, 0))
    s.mesh("LadderRail", tube([(-4.8, 3.25, -4.80), (-2.3, 3.25, -4.80)], .014, 10), "GildedVersaillesBrass"); s.instance("LadderRail", "LadderRail_R", (7.1, 0, 0))

    # Chandelier.
    at = (0, 3.55, -1.65)
    s.mesh("VersaillesGrandChandelier", chandelier_stem(), ["GildedVersaillesBrass", "BohemianLeadCrystal"], at)
    s.mesh("ChandelierChain", tube([(0, 0, 0), (0, 1.10, 0)], .012, 8), "GildedVersaillesBrass", (0, 5.2, -1.65))
    arm = chandelier_arm()
    for k in range(12):
        name = f"ChandelierArm_{k}"
        if not k: s.mesh(name, arm, ["GildedVersaillesBrass", "BohemianLeadCrystal", "BeeswaxCandleSSS", "ChandelierCandleGlow", "ForgedHearthIron"], at)
        else: s.instance("ChandelierArm_0", name, at, (0, 30 * k, 0))

    # Furniture.
    s.mesh("BallroomGrandPiano", grand_piano(36, False), ["SteinwayEbonyLacquer", "GildedVersaillesBrass", "IvoryKeys", "EbonyKeys", "Felt", "StringSteel", "Spruce", "StringCopper"], (-3.45, 0, -1.70), (0, -28, 0), .95)
    s.mesh("SalonVelvetChair", bergere(), ["GildedVersaillesBrass", "EmeraldVelvetSalon"], (2.30, .013, -1.55), (0, -38, 0), 1.05); s.instance("SalonVelvetChair", "SalonVelvetChair_2", (1.95, .016, -3.35), (0, -118, 0), 1.05)
    s.mesh("SideTableTop", Mesh().join(lathe([(0, .68), (.27, .68), (.285, .69), (.285, .705), (.275, .715), (0, .715)], 32)).join(lathe([(.262, .64), (.275, .645), (.275, .682), (.262, .684)], 32, 1)).join(lathe(smooth_line([(.02, .10), (.05, .16), (.03, .26), (.022, .40), (.04, .52), (.03, .60), (.09, .66)], 3), 16, 1, crease=180)), ["CarraraHearthMarble", "GildedVersaillesBrass"], (1.45, .016, -1.95))
    feet = Mesh()
    for p, turn in around(3, 1): feet.join(blade(smooth_line([(0, .16, 0), (p[0] * .10, .15, p[2] * .10), (p[0] * .20, .05, p[2] * .20), (p[0] * .25, .015, p[2] * .25)], 3), .014, .012, sides=8))
    s.mesh("SideTableBase", feet, "GildedVersaillesBrass", (1.45, .016, -1.95))
    s.mesh("SalonCrystalGoblet", wine_glass(.21, .042, .35, sides=14), ["BohemianLeadCrystal", "Wine"], (1.35, .731, -1.86)); s.instance("MantelCandle_L", "TableCandle", (1.55, .731, -2.02), (0, 0, 0), .8)

    s.tool("object_add_light", name="ChandelierWarmGlow", kind="point", position=[0, 5.0, -1.25], color=[1, .72, .40], intensity=22, range=14, castsShadows=True)
    for k in range(4):
        a = tau * (k + .5) / 4
        s.tool("object_add_light", name=f"ChandelierCandles_{k}", kind="point", position=[.70 * sin(a), 3.25, -1.65 + .70 * cos(a)], color=[1, .68, .36], intensity=8, range=12, castsShadows=True)
    s.tool("object_add_light", name="HearthFireLight", kind="point", position=[0, .50, -4.62], color=[1, .42, .12], intensity=13, range=9, castsShadows=True)
    s.tool("add_area_light", name="MoonlitWindowRim", position=[-5.7, 3.0, 1.0], target=[1.0, .8, -2.6], width=2.2, height=3.2, color=[.36, .56, 1], intensity=9, castsShadows=True)
    s.tool("add_area_light", name="SalonFillSoftbox", position=[3.8, 4.4, 5.6], target=[-.4, 1.4, -2.5], width=3, height=2.2, color=[1, .80, .56], intensity=4, castsShadows=True)
