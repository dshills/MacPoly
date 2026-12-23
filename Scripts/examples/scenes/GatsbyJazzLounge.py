"""A 1920s speakeasy: a bubble-tube jukebox, a brass-horn gramophone and a chrome lever espresso machine on a marble bar,
with stools, a back bar of bottles, art-deco fan walls and a herringbone floor."""
from scenes.parts_interior import *


def dome_line(w, spring, inset=0.0, n=20):
    """The outline of the jukebox front, from its right foot over the top."""
    r = w / 2 - inset
    return [(r, 0)] + [(r * cos(pi * i / n), spring + r * sin(pi * i / n)) for i in range(n + 1)] + [(-r, 0)]


def jukebox():
    """Faces +Z. Slots: wood, chrome, amber tube, rose tube, glass, cloth, cards, record, warm back light."""
    m, w, spring = Mesh(), .84, 1.08
    m.join(prism(dome_line(w, spring, .02)[::1], .50), (0, .10, -.02))
    m.join(box(.90, .10, .60, .02, 2), (0, 0, 0))
    m.join(box(.87, .03, .57, .008, 2, 1), (0, .10, 0))
    m.join(sweep(dome_line(w, spring, .02, 28), [(0, .22), (.006, .225), (.012, .235), (.006, .25), (0, .255)], slot=1), (0, .13, 0))
    # Bubble tubes: a wide amber band and a slim rose band, held by chrome clips.
    for inset, size, slot, spr in ((.075, .040, 2, spring), (.150, .017, 3, spring)):
        m.join(tube([(x, y, .245) for x, y in dome_line(w, spr, inset, 32)], size, 16, slot), (0, .13, 0))
    for inset in (.022, .125, .178):
        m.join(sweep(dome_line(w, spring, inset, 32), [(.005, .22), (.005, .262), (0, .268), (-.005, .262), (-.005, .22)], slot=1), (0, .13, 0))
    for y in (.16, .52, .86, 1.17):
        for s in (-1, 1): m.join(lathe([(.044, -.022), (.047, -.016), (.047, .016), (.044, .022)], 20, 1), (s * (w / 2 - .075), y, .245))
    for a in (45, 90, 135):
        r, q = w / 2 - .075, a * pi / 180
        m.join(lathe([(.044, -.024), (.047, -.018), (.047, .018), (.044, .024)], 20, 1), (r * cos(q), spring + .13 + r * sin(q), .245), (0, 0, a))
    # The record window with its changer.
    r = .225
    m.join(prism([(x, y) for x, y in dome_line(.45, .10, 0, 16)], .02, 8), (0, spring - .02, .235))
    for k in range(9):
        m.join(cylinder(.088, .0025, 32, slot=7), (-.07, spring + .10 + .008 * k, .33 - .05), (0, 0, 0))
    m.join(cylinder(.10, .012, 32, slot=1), (.10, spring + .045, .285)); m.join(cylinder(.088, .003, 32, slot=7), (.10, spring + .057, .285)); m.join(cylinder(.03, .001, 20, slot=3), (.10, spring + .0605, .285))
    m.join(tube(smooth_line([(.17, spring + .04, .30), (.17, spring + .10, .30), (.12, spring + .105, .29), (.10, spring + .07, .285)], 4), .005, 8, 1))
    m.join(cylinder(.006, .20, 10, slot=1), (-.07, spring + .02, .28))
    m.join(sweep(dome_line(.45, .10, 0, 20), [(0, .235), (.022, .25), (.022, .268), (.006, .272), (0, .262)], slot=1), (0, spring - .02, 0))
    m.join(box(.49, .02, .05, .006, 2, 1), (0, spring - .035, .255))
    # Title cards and buttons.
    m.join(box(.50, .115, .04, .008, 2, 1), (0, .895, .245), (-14, 0, 0))
    for i in range(10):
        for j in range(3): m.join(box(.043, .026, .004, slot=6), (-.212 + .047 * i, .912 + .030 * j, .268 - .0075 * j), (-14, 0, 0))
    for i in range(20): m.join(box(.017, .020, .02, .003, 1, 2 if i % 10 < 5 else 6), (-.224 + .0236 * i, .872, .262))
    # Grille: cloth behind chrome bars that fan out over a medallion.
    m.join(prism([(-.235, .17), (.235, .17), (.235, .84), (-.235, .84)], .01, 5), (0, 0, .235))
    m.join(picture_frame(.50, .70, .7, 1), (0, .155, .235))
    for x in (-.16, -.08, 0, .08, .16): m.join(blade([(x, .17, .25), (x * 1.0, .5, .262), (x * 1.15, .84, .25)], .008, .008, (0, 0, 1), 8, 1))
    for y in (.30, .44): m.join(tube([(-.235, y, .255), (.235, y, .255)], .005, 8, 1))
    m.join(lathe([(0, 0), (.09, 0), (.092, .008), (.075, .018), (.07, .014), (.045, .014), (.04, .026), (0, .034)], 40, 1), (0, .62, .252), (90, 0, 0))
    for k in range(12): m.join(blade([(.10 * cos(tau * k / 12), .62 + .10 * sin(tau * k / 12), .258), (.135 * cos(tau * k / 12), .62 + .135 * sin(tau * k / 12), .256)], [.010, .002], .004, (0, 0, 1), 8, 1))
    return m


def gramophone():
    """Faces +Z. Slots: wood, brass, record, label."""
    m = Mesh()
    m.join(box(.44, .035, .44, .010, 2)); m.join(box(.39, .16, .39, .006, 1), (0, .035, 0)); m.join(box(.43, .022, .43, .008, 2), (0, .195, 0)); m.join(box(.40, .018, .40, .006, 1), (0, .217, 0))
    for q in range(4): m.join(picture_frame(.32, .115, .4), rotate((0, .057, .195), (0, 90 * q, 0)), (0, 90 * q, 0))
    for x in (-1, 1):
        for z in (-1, 1): m.join(tube([(x * .19, .035, z * .19), (x * .19, .195, z * .19)], .012, 10)); m.join(sphere(.018, 12, 8, 1), (x * .185, .0, z * .185), scale=(1, .6, 1))
    m.join(cylinder(.155, .012, 56, slot=1), (0, .238, .015))
    m.join(lathe([(0, 0), (.150, 0), (.151, .0015), (.150, .003)] + [(.146 - .011 * i + (0 if i % 2 else .0008), .0030 + (.0007 if i % 2 else 0)) for i in range(8)] + [(.052, .003), (0, .003)], 48, 2, crease=60), (0, .250, .015))
    m.join(cylinder(.045, .0008, 32, slot=3), (0, .2532, .015)); m.join(cylinder(.004, .014, 10, slot=1), (0, .253, .015))
    # Crank.
    m.join(tube(smooth_line([(.195, .12, 0), (.25, .12, 0), (.262, .12, .01), (.262, .07, .055), (.27, .065, .06), (.31, .065, .06)], 3), .006, 8, 1)); m.join(blade([(.285, .065, .06), (.35, .065, .06)], .013, .013, sides=12))
    # Bracket, elbow and tone arm.
    m.join(blade(smooth_line([(0, .06, -.20), (0, .16, -.235), (0, .30, -.25), (0, .40, -.235)], 4), .020, .010, (0, 0, 1), 10, 1))
    elbow = smooth_line([(0, .285, -.05), (0, .33, -.075), (0, .37, -.14), (0, .42, -.215), (0, .50, -.235), (0, .585, -.195), (0, .635, -.125)], 5)
    m.join(tube(elbow, [lerp(.013, .030, (i / 30) ** 1.3) for i in range(31)], 18, 1))
    m.join(torus(.030, .005, 24, 8, 1), (0, .44, -.225))
    m.join(cylinder(.032, .018, 28, bevel=.004, slot=1), (.01, .278, -.045), (0, 0, 90)); m.join(tube([(0, .28, -.04), (0, .256, -.02)], .0018, 6, 1))
    # A horn with nine rolled petals.
    petals, rows, sides = 9, 14, 72
    horn = Mesh()
    for inner in (0, 1):
        grid = []
        for i in range(rows + 1):
            t = i / rows
            r = .026 + .225 * t ** 2.6 + .035 * t
            y = .46 * t - .07 * smoothstep(.72, 1, t) * t
            line = []
            for k in range(sides):
                a = tau * k / sides
                lobe = abs(cos(petals * a / 2))
                q = r * (1 - .035 * t ** 2 * (1 - lobe) ** 2 * 2) + .028 * t ** 6 * lobe ** .7
                line.append(((q - .002 * inner) * cos(a), y - .02 * t ** 7 * lobe + .0015 * inner, (q - .002 * inner) * sin(a)))
            grid.append(line)
        horn.grid(grid, True, 1, flip=not inner)
    m.join(horn, elbow[-1], (38, 0, 0))
    return m


def espresso():
    """A two-group lever machine that faces +Z. Slots: chrome, brass, crimson enamel, black, dial."""
    m, w = Mesh(), .74
    body = smooth_line([(-.20, .10), (.14, .10), (.17, .13), (.15, .25), (.19, .36), (.20, .42), (.16, .46), (-.18, .46), (-.21, .42)], 3)
    m.join(prism(body + [(-.21, .12)], w - .05, 0, True), (0, 0, 0), (0, -90, 0), (1, 1, 1))
    for s in (-1, 1): m.join(prism([(x * 1.03, .28 + (y - .28) * 1.03) for x, y in body + [(-.21, .12)]], .024, 2, True), (s * (w / 2 - .012), 0, 0), (0, -90, 0))
    m.join(box(w - .06, .07, .015, .004, 1, 2), (0, .375, .193), (-6, 0, 0))
    for k in range(7): m.join(box(w - .06, .004, .006, .001, 1, 1), (0, .145 + .014 * k, .172 - .003 * k))
    m.join(box(w, .05, .46, .012, 2), (0, .04, .06)); m.join(box(w - .08, .006, .22, .002, 1, 3), (0, .088, .17))
    for i in range(24): m.join(box(.012, .005, .20, .001, 1), (-.31 + .027 * i, .094, .17))
    for x in (-.32, .32):
        for z in (-.12, .24): m.join(cylinder(.022, .04, 16, .017, slot=3), (x, 0, z))
    for x in (-.18, .16):
        m.join(tube([(x, .33, .14), (x, .33, .235)], .036, 24)); m.join(cylinder(.050, .10, 32, bevel=.010), (x, .245, .25)); m.join(cylinder(.036, .13, 28, .030, bevel=.006), (x, .345, .25)); m.join(torus(.050, .005, 32, 8, 1), (x, .30, .25))
        m.join(lathe([(0, 0), (.036, .0), (.046, .012), (.047, .035), (0, .035)], 28), (x, .208, .25)); m.join(blade(smooth_line([(x, .225, .29), (x, .222, .36), (x, .212, .45)], 3), [.008, .010, .012, .014, .016, .015, .010], .011, sides=12, slot=3))
        for s in (-1, 1): m.join(tube([(x, .215, .25), (x + s * .015, .195, .255), (x + s * .016, .175, .255)], .006, 8))
        lever = smooth_line([(x, .44, .25), (x, .49, .27), (x, .57, .32), (x, .64, .38)], 4)
        m.join(tube(lever, .007, 10)); m.join(blade([lever[-2], add(lever[-1], (0, .03, .015)), add(lever[-1], (0, .055, .028))], [.010, .016, .010], [.010, .016, .010], (0, 0, 1), 12, 3)); m.join(sphere(.018, 16, 10, 1), (x, .47, .255))
    m.join(lathe([(0, 0), (.040, 0), (.042, .006), (.036, .012), (.034, .008), (0, .008)], 32, 1), (-.01, .385, .200), (84, 0, 0)); m.join(cylinder(.033, .002, 28, slot=4), (-.01, .385, .207), (84, 0, 0)); m.join(box(.002, .026, .002, slot=3), (-.01, .385, .211), (0, 0, 40))
    for s in (-1, 1):
        m.join(tube(smooth_line([(s * .33, .34, .19), (s * .345, .32, .26), (s * .35, .22, .28), (s * .335, .13, .285)], 4), .006, 8)); m.join(sphere(.020, 14, 8, 3), (s * .33, .365, .215))
    for z in (-.17, .15): m.join(tube(smooth_line([(-.33, .46, z), (-.33, .52, z), (-.31, .53, z), (.31, .53, z), (.33, .52, z), (.33, .46, z)], 4), .005, 8, 1))
    return m


def stool():
    """Slots: brass, velvet, wood."""
    m = Mesh().join(lathe([(0, 0), (.20, 0), (.205, .008), (.19, .022), (.09, .035), (.04, .06), (.026, .10), (.024, .52), (.036, .54), (.036, .57), (.024, .59), (.024, .66), (.09, .70), (.17, .70), (.17, .715), (0, .715)], 48))
    m.join(torus(.155, .010, 48, 10), (0, .28, 0))
    for p, _ in around(4, .155): m.join(tube([(0, .28, 0), (p[0], .28, p[2])], .007, 8))
    m.join(lathe([(0, .71), (.175, .71), (.19, .725), (.195, .75), (.185, .775), (.15, .79), (0, .80)], 48, 1, crease=80)); m.join(torus(.190, .005, 48, 6), (0, .725, 0))
    return m


def tub_chair():
    """A channel-tufted tub chair that faces +Z. Slots: velvet, wood, brass."""
    m, n = Mesh(), 15
    for i in range(n):
        a = lerp(-118, 118, i / (n - 1)) * pi / 180
        out = (sin(a), 0, -cos(a))
        top = lerp(.80, .60, (abs(i - (n - 1) / 2) / ((n - 1) / 2)) ** 2.2)
        spot = lambda r, y: (out[0] * r, y, out[2] * r)
        path = smooth_line([spot(.315, .16), spot(.325, .40), spot(.35, top - .06), spot(.375, top), spot(.41, top - .015), spot(.425, top - .10), spot(.41, .40), spot(.39, .14)], 2)
        m.join(blade(path, .080, .034, out, 10, 0, 2.2))
    m.join(lathe([(0, .10), (.36, .10), (.365, .12), (.365, .22), (0, .22)], 48, 0)); m.join(lathe([(0, .04), (.385, .04), (.39, .05), (.39, .105), (.38, .115), (0, .115)], 56, 1)); m.join(lathe([(.392, .06), (.396, .066), (.396, .088), (.392, .094)], 56, 2))
    m.join(lathe([(0, .22), (.29, .22), (.315, .24), (.325, .29), (.31, .345), (.26, .375), (.12, .39), (0, .392)], 48, 0, crease=90), (0, 0, .03)); m.join(torus(.318, .006, 48, 6), (0, .325, .03))
    for p, _ in around(4, .30, pi / 4): m.join(cylinder(.022, .045, 14, .028, slot=2), p)
    return m


def bottle(kind):
    """Slots: glass, label, stopper."""
    h = (.30, .26, .33, .22)[kind]
    line = ([(0, 0), (.038, 0), (.041, .006), (.041, .17), (.030, .205), (.014, .225), (.013, .285), (.016, .288), (.016, h)],
            [(0, 0), (.050, 0), (.054, .008), (.054, .12), (.045, .15), (.016, .175), (.015, .235), (.019, .238), (.019, h)],
            [(0, 0), (.032, 0), (.035, .006), (.035, .15), (.031, .19), (.015, .25), (.013, .30), (.016, .305), (.016, h)],
            [(0, 0), (.045, 0), (.060, .03), (.062, .07), (.045, .11), (.017, .14), (.016, .19), (.022, .195), (.022, h)])[kind]
    m = lathe(line + [(0, h)], 20, 0, crease=45)
    r = line[3][0]
    m.join(lathe([(r + .0008, line[3][1] * .3), (r + .0008, line[3][1] * .82)], 20, 1))
    m.join(cylinder(.013, .03, 12, .015, .003, 2), (0, h - .002, 0))
    return m


def build(s):
    bare(s, ["SpeakeasyWarmKey", "JukeboxNeonBounce", "PendantBarGlow", "CoolCyanRim"], {
        "GatsbyEmeraldWalls": {"patternScale": 1.9, "baseColor": [.018, .13, .10, 1], "roughness": .30, "clearcoat": .4},
        "LoungeOakParquet": {"surfacePattern": "woodGrain", "patternScale": 11, "baseColor": [.27, .125, .05, 1], "roughness": .30, "clearcoat": .5, "clearcoatRoughness": .15},
        "SpeakeasyMahogany": {"baseColor": [.17, .045, .018, 1], "roughness": .26, "patternScale": 9},
        "NeroMarquinaBarTop": {"patternScale": 2.6},
        "WurlitzerAmberNeon": {"emissive": [2.3, .82, .14]},
        "ArtDecoPolishedBrass": {"surfacePattern": "none", "baseColor": [.83, .57, .22, 1], "roughness": .2},
        "MirrorBarChrome": {"roughness": .09},
        "LeadCrystalCoupe": {"transmission": 1.0, "dispersion": 0.0},
        "VelvetLoungeCrimson": {"surfacePattern": "none", "baseColor": [.30, .015, .035, 1], "sheenColor": [.65, .18, .22]},
        "configure_post_process": {"anamorphicGlare": .12, "bloomIntensity": .3, "filmGrain": .05},
        "GatsbyHeroCam": {"position": [-.35, 1.42, 2.75], "target": [.10, 1.06, -1.5], "focalLengthMM": 26.0}})
    s.fstop, s.focus = 5.0, 4.0
    s.material("ParquetB", (.21, .09, .035), .34, clearcoat=.45, clearcoatRoughness=.2, surfacePattern="woodGrain", patternScale=11)
    s.material("ParquetC", (.33, .165, .07), .30, clearcoat=.45, clearcoatRoughness=.2, surfacePattern="woodGrain", patternScale=11)
    s.material("RoseTube", (1, .25, .30), .1, emissive=[1.7, .22, .30])
    s.material("GrilleCloth", (.20, .10, .04), .9, surfacePattern="knittedFabric", patternScale=9)
    s.material("TitleCard", (.85, .78, .60), .6, emissive=[.35, .28, .16])
    s.material("BackLight", (.42, .17, .05), .6, emissive=[.20, .07, .02])
    s.material("RecordLabel", (.55, .06, .05), .5)
    s.material("BlackBakelite", (.02, .018, .018), .22, clearcoat=.6)
    s.material("China", (.82, .80, .74), .18, clearcoat=.6)
    s.material("BarMirror", (.70, .68, .62), .05, 1.0)
    s.material("BottleGreen", (.012, .07, .025), .06, clearcoat=.8); s.material("BottleAmber", (.16, .045, .008), .06, clearcoat=.8); s.material("BottleClear", (.30, .36, .34), .05, clearcoat=.9); s.material("BottleRuby", (.10, .006, .012), .06, clearcoat=.8)
    s.material("LabelCream", (.78, .70, .52), .7); s.material("Whisky", (.55, .20, .03), .05, transmission=.7, ior=1.35)
    s.material("OpalShade", (.95, .84, .64), .4, emissive=[1.25, .82, .40], doubleSided=True)

    patch, size = herringbone(2, .075, 6, 3)
    tile_floor(s, "JazzParquetFloor", patch, size, ["LoungeOakParquet", "ParquetB", "ParquetC"], -4.4, 4.4, -2.6, 4.0)

    def wall(name, width, at, turn):
        s.mesh(name, box(width, 3.9, .1), "GatsbyEmeraldWalls", at, (0, turn, 0))
        trim = Mesh().join(box(width, 1.0, .04), (0, 0, .07)).join(rail(width, SKIRTING), (0, 0, .09)).join(rail(width, CHAIR_RAIL, 1), (0, .98, .09)).join(rail(width, cornice(.30)), (0, 3.45, .05)).join(rail(width, [(0, 0), (.012, 0), (.012, .02), (0, .02)], 1), (0, 3.36, .05))
        n = round(width / .72)
        for i in range(n):
            x = -width / 2 + (i + .5) * width / n
            trim.join(picture_frame(width / n - .12, .62, .8), (x, .25, .09)); trim.join(picture_frame(width / n - .24, .50, .28, 1), (x, .31, .09))
        s.mesh(name + "_Trim", trim, ["SpeakeasyMahogany", "ArtDecoPolishedBrass"], at, (0, turn, 0))
    wall("GatsbyBackWall", 8.4, (0, 0, -2.5), 0); wall("GatsbyLeftWall", 7.2, (-4.2, 0, 1.0), 90); s.instance("GatsbyLeftWall", "GatsbyRightWall", (4.2, 0, 1.0), (0, -90, 0)); s.instance("GatsbyLeftWall_Trim", "GatsbyRightWall_Trim", (4.2, 0, 1.0), (0, -90, 0))
    s.instance("GatsbyBackWall", "GatsbyFrontWall", (0, 0, 4.65), (0, 180, 0)); s.instance("GatsbyBackWall_Trim", "GatsbyFrontWall_Trim", (0, 0, 4.65), (0, 180, 0))
    s.mesh("JazzCeiling", box(8.6, .1, 7.4), "SpeakeasyMahogany", (0, 3.78, 1.0))
    pil = Mesh().join(box(.34, 3.42, .07, .004, 1), (0, 0, 0))
    for k in range(5): pil.join(box(.030, 2.1, .02, .006, 2, 1), (-.10 + .05 * k, 1.10, .035))
    for k in range(3): pil.join(box(.34 - .08 * k, .05, .08 + .03 * k, .006, 1, 1), (0, 3.22 + .05 * k, .0))
    pil.join(box(.38, .2, .10, .006, 1))
    s.mesh("DecoPilaster", pil, ["SpeakeasyMahogany", "ArtDecoPolishedBrass"], (-.62, 0, -2.39))
    for k, x in enumerate((-2.55, 2.42)): s.instance("DecoPilaster", f"DecoPilaster_{k}", (x, 0, -2.39))
    fan = Mesh()
    for k in range(7):
        a = lerp(-60, 60, k / 6) * pi / 180
        fan.join(blade([(0, 0, .05), (sin(a) * .13, cos(a) * .15, .10), (sin(a) * .22, cos(a) * .26, .085)], [.012, .034, .040], .004, (0, 0, 1), 8, 1), (0, 0, 0))
    fan.join(lathe([(0, 0), (.05, 0), (.055, .02), (.03, .05), (0, .06)], 24), (0, 0, .02), (60, 0, 0)); fan.join(box(.05, .22, .03, .006, 2), (0, -.2, .01))
    s.mesh("FanSconce", fan, ["ArtDecoPolishedBrass", "OpalShade"], (-2.55, 1.95, -2.33))
    s.instance("FanSconce", "FanSconce_R", (2.42, 1.95, -2.33))

    # The bar.
    c = .92
    bar = Mesh().join(box(3.0, .84, .62, .01, 1), (0, .06, 0)).join(box(2.92, .06, .58)).join(box(3.04, .035, .66, .010, 2, 1), (0, .87, 0)).join(box(3.04, .05, .645, .008, 1, 1), (0, .06, 0))
    for i in range(5):
        x = -1.2 + .6 * i
        bar.join(picture_frame(.52, .66, .8), (x, .16, .31)); bar.join(picture_frame(.42, .56, .3, 1), (x, .21, .31))
        for k in range(9): bar.join(blade([(x - .152 + .038 * k, .25, .312), (x - .152 + .038 * k, .73, .312)], .018, .012, (0, 0, 1), 6))
    for x in (-1.3, -.45, .45, 1.3): bar.join(tube(smooth_line([(x, .20, .31), (x, .20, .40), (x, .17, .44)], 3), .010, 8, 1))
    bar.join(tube([(-1.45, .17, .45), (1.45, .17, .45)], .019, 16, 1))
    for x in (-1.45, 1.45): bar.join(sphere(.030, 16, 10, 1), (x, .17, .45))
    s.mesh("SpeakeasyBarBody", bar, ["SpeakeasyMahogany", "ArtDecoPolishedBrass"], (c, 0, -1.45))
    s.mesh("SpeakeasyMarbleSlab", box(3.16, .045, .76, .018, 3), "NeroMarquinaBarTop", (c, .905, -1.45))
    top = .95
    # Back bar: a stepped mirror with bottles on glass shelves.
    back = Mesh().join(box(2.3, 1.62, .03, slot=2), (0, 0, 0))
    for k, (w, h) in enumerate(((2.42, 1.70), (1.7, 1.92), (.9, 2.12))): back.join(picture_frame(w, h, 1.1, 1 if k == 1 else 0), (0, -.04, -.03 + .012 * k)); back.join(box(w, h, .02), (0, -.04, -.04 + .002 * k))
    for y in (.16, .62, 1.08): back.join(box(2.2, .022, .17, .004, 1, 0), (0, y, .09)); back.join(box(2.2, .008, .012, .002, 1, 1), (0, y + .022, .172))
    s.mesh("BackBar", back, ["SpeakeasyMahogany", "ArtDecoPolishedBrass", "BarMirror"], (.92, 1.02, -2.36))
    for k in range(4): s.mesh(f"Bottle_{k}", bottle(k), [("BottleGreen", "BottleAmber", "BottleClear", "BottleRuby")[k], "LabelCream", "ArtDecoPolishedBrass"], (-.05 + .10 * k, 1.204, -2.27))
    rng = random.Random(8)
    for row, y in enumerate((1.204, 1.664, 2.124)):
        x = .38 if row == 0 else -.08
        k = 0
        while x < 1.95:
            name = f"Bottle_{row}_{k}"
            s.instance(f"Bottle_{rng.randrange(4)}", name, (x, y, -2.27 + rng.uniform(-.015, .015)), (0, rng.uniform(-30, 30), 0), rng.uniform(.88, 1.06))
            if rng.random() < .5: s.tool("material_assign", object=name, material=rng.choice(["BottleGreen", "BottleAmber", "BottleClear", "BottleRuby"]), slot=0)
            x += rng.uniform(.105, .15); k += 1

    s.mesh("Wurlitzer1015Jukebox", jukebox(), ["SpeakeasyMahogany", "MirrorBarChrome", "WurlitzerAmberNeon", "RoseTube", "LeadCrystalCoupe", "GrilleCloth", "TitleCard", "ShellacVinylBlack", "BackLight"], (-1.58, 0, -1.72), (0, 16, 0))
    s.mesh("VictorBrassGramophone", gramophone(), ["SpeakeasyMahogany", "ArtDecoPolishedBrass", "ShellacVinylBlack", "RecordLabel"], (.02, top, -1.43), (0, 14, 0), .92)
    s.mesh("FaemaChromeEspresso", espresso(), ["MirrorBarChrome", "ArtDecoPolishedBrass", "BakeliteCrimson", "BlackBakelite", "LabelCream"], (1.62, top, -1.52), (0, -10, 0))
    cup = lathe([(0, 0), (.022, 0), (.024, .004), (.034, .02), (.040, .05), (.037, .05), (.031, .02), (0, .006)], 24, crease=60)
    for i in range(7):
        for j in range(3):
            if (i * 3 + j) % 5 == 0: continue
            at = add((1.62, top + .461, -1.52), rotate((-.27 + .09 * i, 0, -.11 + .10 * j), (0, -10, 0)))
            if (i, j) == (0, 1): s.mesh("Cup", cup, "China", at)
            else: s.instance("Cup", f"Cup_{i}_{j}", at, (0, i * 40, 0))
    s.mesh("BarGlass_1", wine_glass(.20, .045, .35), ["LeadCrystalCoupe", "Whisky"], (.72, top, -1.25)); s.instance("BarGlass_1", "BarGlass_2", (.86, top, -1.33), (0, 60, 0))
    s.instance("Bottle_1", "BarBottle", (.98, top, -1.50), (0, 12, 0)); s.tool("material_assign", object="BarBottle", material="BottleAmber", slot=0)
    s.mesh("BarStool", stool(), ["ArtDecoPolishedBrass", "VelvetLoungeCrimson"], (.36, 0, -.62)); s.instance("BarStool", "BarStool_2", (1.10, 0, -.60)); 
    s.mesh("SpeakeasyLoungeChair", tub_chair(), ["VelvetLoungeCrimson", "SpeakeasyMahogany", "ArtDecoPolishedBrass"], (2.02, 0, -.10), (0, -58, 0), 1.05)
    lamp = Mesh().join(tube([(0, 0, 0), (0, 1.02, 0)], .009, 10)).join(lathe([(0, 1.02), (.06, 1.02), (.05, 1.04), (0, 1.045)], 24))
    for k, (r, y) in enumerate(((.07, -.02), (.13, .04), (.20, .10))): lamp.join(cylinder(r, .045, 40, bevel=.010, slot=1), (0, y, 0)); lamp.join(torus(r + .002, .006, 40, 6), (0, y + .046, 0))
    lamp.join(cylinder(.21, .018, 48, .10), (0, .15, 0))
    s.mesh("JazzBarPendant", lamp, ["ArtDecoPolishedBrass", "OpalShade"], (-.62, 2.40, -1.10)); s.instance("JazzBarPendant", "JazzBarPendant_2", (.92, 2.40, -1.10)); s.instance("JazzBarPendant", "JazzBarPendant_3", (2.45, 2.40, -1.10))

    s.tool("add_area_light", name="SpeakeasyWarmKey", position=[1.6, 3.3, 1.6], target=[.4, .8, -1.5], width=1.6, height=1.2, color=[1, .82, .58], intensity=15, castsShadows=True)
    s.tool("object_add_light", name="JukeboxNeonBounce", kind="point", position=[-1.30, 1.0, -.95], color=[1, .50, .18], intensity=3.0, range=4, castsShadows=True)
    for k, x in enumerate((-.62, .92, 2.45)): s.tool("object_add_light", name="PendantBarGlow" + (f"_{k}" if k else ""), kind="point", position=[x, 2.30, -1.10], color=[1, .74, .42], intensity=4.0, range=5, castsShadows=True)
    s.tool("add_area_light", name="CoolCyanRim", position=[-3.6, 2.6, 1.0], target=[.2, .9, -1.4], width=1.2, height=1.4, color=[.50, .74, 1], intensity=6, castsShadows=True)
