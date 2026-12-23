"""A carved jade teapot and celadon cups on a walnut tray, lit from behind and by beeswax candles."""
from kit import *
from scenes.parts_japan import *


def tray(w=2.25, d=1.38):
    """Slots: 0 walnut, 1 brass."""
    m = Mesh().join(planks(w - .08, d - .08, 5, .03, .002, 2, .002, 1), (0, .05, 0))
    rim = [(-.02, 0), (.022, 0), (.03, .02), (.03, .085), (.022, .097), (.0, .097), (-.012, .085), (-.02, .05)]
    corner, path = .10, []
    for k, (sx, sz) in enumerate(((1, 1), (-1, 1), (-1, -1), (1, -1))):
        for i in range(9):
            a = pi / 2 * (k + i / 8)
            path.append((sx * (w / 2 - corner) + corner * cos(a), 0, sz * (d / 2 - corner) + corner * sin(a)))
    n, rows = len(path), []
    for i, p in enumerate(path):
        t = unit(sub(path[(i + 1) % n], path[i - 1]))
        out = (t[2], 0, -t[0])
        rows.append([add(p, add(mul(out, a), (0, b, 0))) for a, b in rim])
    rows.append(rows[0])
    for j in range(len(rim)): m.grid([[r[j], r[(j + 1) % len(rim)]] for r in rows], slot=1 if j == 4 else 0, flip=False)
    for x in (-1, 1):
        for z in (-1, 1): m.join(cylinder(.05, .03, 24, .04, .006, 1), (x * w * .42, -.022, z * d * .4))
    return m


def screen(w=2.2, h=2.5, nx=9, ny=11):
    """One panel of a lattice screen with a hexagon pattern. Slots: 0 wood, 1 paper."""
    m = Mesh()
    for x in (-1, 1): m.join(box(.07, h, .06, .006, 1, 0), (x * (w - .07) / 2, 0, 0))
    for y in (0, .55, h - .07): m.join(box(w - .14, .07, .055, .006, 1, 0), (0, y, 0))
    m.join(box(w - .14, .5, .02, slot=0), (0, .06, 0))
    a, b = w - .14, h - .69
    for i in range(1, nx): m.join(box(.012, b, .022), (-a / 2 + a * i / nx, .62, 0))
    for j in range(1, ny): m.join(box(a, .012, .02), (0, .62 + b * j / ny, 0))
    m.join(box(a, b, .004, slot=1), (0, .62, -.02))
    return m


def build(s):
    s.spp = 560  # dim room, grainy at the usual count
    s.base(drop=["MarbleCeremonyTable", "WalnutTeaTray", "TrayBrassInlay", "ImperialJadeTeapot", "object_add_planter", "object_add_pillar_candle", "AlabasterZenStone",
                 "BackdropScreen", "environment_set", "add_area_light", "object_add_light", "TeaMacroCam", "configure_post_process"],
           change={"ImperialJade": dict(baseColor=[.012, .115, .05, 1], roughness=.2, clearcoat=.7, patternScale=9),
                   "WarmBeeswax": dict(baseColor=[.72, .46, .17, 1], roughness=.42),
                   "CandleFlameGlow": dict(emissive=[7, 4, 1.1]),
                   "CeremonyWalnut": dict(baseColor=[.13, .06, .028, 1], roughness=.38, clearcoat=.3, patternScale=9),
                   "DarkEmperadorTable": dict(patternScale=2.2, roughness=.2, baseColor=[.028, .028, .032, 1]),
                   "MatchaTeaSurface": dict(baseColor=[.16, .33, .05, 1], roughness=.12, clearcoat=.6),
                   "BrushedBrassTrim": dict(patternScale=12, roughness=.28)})
    s.material("Bamboo", (.62, .43, .2), .5, surfacePattern="woodGrain", patternScale=14)
    s.material("Thread", (.06, .03, .03), .8)
    s.material("Lacquer", (.02, .015, .015), .12, clearcoat=.9)
    s.material("ScreenWood", (.05, .026, .014), .5)
    s.material("ScreenPaper", (.5, .36, .22), .9, emissive=[.12, .06, .02])
    s.material("Sweet", (.85, .42, .5), .7, subsurface=.4, subsurfaceColor=[1, .4, .4])
    s.material("SweetLeaf", (.2, .36, .1), .6, doubleSided=True)
    s.material("Blossom", (.92, .62, .7), .6, doubleSided=True)
    s.material("Twig", (.07, .045, .03), .8)

    s.mesh("MarbleCeremonyTable", box(8, .2, 5, .02, 3), "DarkEmperadorTable", (0, -.2, .1))
    s.mesh("WalnutTeaTray", tray(), ["CeremonyWalnut", "BrushedBrassTrim"], (0, .03, 0))
    top = .081
    s.mesh("ImperialJadeTeapot", teapot(.33), ["ImperialJade", "ImperialJade", "ImperialJade"], (-.16, top, -.08), (0, -20, 0))
    s.mesh("CeladonCup_1", teacup(.135, .115), ["CeladonPorcelain", "MatchaTeaSurface"], (.60, top, .27))
    s.instance("CeladonCup_1", "CeladonCup_2", (.24, top, .42), (0, 40, 0))
    wax = ["WarmBeeswax", "CandleWick", "CandleFlameGlow", "BrushedBrassTrim"]
    s.mesh("BeeswaxCandle_Tall", candle(.095, .46, 2), wax, (-.92, top + .012, -.30))
    s.mesh("BeeswaxCandle_Mid", candle(.085, .27, 5), wax, (-.70, top + .012, -.47))
    s.instance("BeeswaxCandle_Tall", "BeeswaxCandle_Right", (.92, top + .012, -.34), (0, 130, 0), (.95, .78, .95))
    s.mesh("AlabasterZenStone", sphere(.12, 72, 36), "AlabasterOrb", (.80, top + .132, -.02))
    s.mesh("ZenStoneStand", lathe([(0, 0), (.075, 0), (.08, .01), (.06, .022), (.07, .034), (.055, .03), (0, .026)], 48), "Lacquer", (.80, top, -.02))

    # Tools of the ceremony.
    s.mesh("BambooWhisk", whisk(.17), ["Bamboo", "Thread"], (-.52, top, .44))
    scoop = curve([(-.16, .004, 0), (0, .007, .004), (.10, .008, 0), (.135, .016, 0), (.15, .04, 0)], 6)
    s.mesh("BambooScoop", sweep(scoop, rect(.016, .005, .0015), 0), "Bamboo", (-.20, top + .004, .52), (0, 14, 0))
    s.mesh("TeaCaddy", lathe([(0, 0), (.06, 0), *curve([(.068, .006), (.088, .05), (.088, .1)], 4), (.086, .102), (.0885, .104), *curve([(.0885, .106), (.085, .14), (.055, .158), (0, .162)], 5)], 72, 0, crease=50), "Lacquer", (-.80, top, .22))
    s.mesh("CaddyGoldBand", torus(.0885, .0022, 72, 8), "BrushedBrassTrim", (-.80, top + .103, .22))
    s.mesh("SweetPlate", lathe([(0, .008), (.07, .008), (.075, 0), (.085, 0), (.09, .01), *curve([(.13, .02), (.165, .036)], 3), (.166, .041), *curve([(.13, .027), (.08, .018)], 3), (0, .017)], 72, crease=60), "Lacquer", (.93, top, .40), (0, 0, 0), (.72, .72, .72))
    s.mesh("Sweet_1", sphere(.036, 32, 16).bend(lambda x, y, z: (x * (1 + .10 * abs(cos(2.5 * atan2(z, x)))), y * .75, z * (1 + .10 * abs(cos(2.5 * atan2(z, x)))))), "Sweet", (.908, top + .033, .385), (0, 0, 0), (.8, .8, .8))
    s.instance("Sweet_1", "Sweet_2", (.966, top + .033, .405), (0, 30, 0), .8)
    s.instance("Sweet_1", "Sweet_3", (.922, top + .033, .445), (0, 60, 0), .8)

    # A slim vase with a cherry twig behind the tray.
    s.mesh("BudVase", lathe([(0, 0), (.06, 0), *curve([(.065, .005), (.12, .09), (.11, .18), (.045, .30), (.032, .40), (.042, .46)], 6), (.036, .462), (.026, .40), (0, .39)], 64, crease=70), "CeladonPorcelain", (.50, 0, -.98))
    twig, rng = Mesh(), random.Random(3)
    ends = []
    main = curve([(0, .38, 0), (-.04, .62, .02), (-.16, .84, .03), (-.22, 1.02, 0), (-.40, 1.16, .03)], 6)
    twig.join(tube(main, [.011 * (1 - .75 * i / 24) for i in range(25)], 10, 0))
    for i, (dx, dy) in ((9, (.2, .16)), (13, (-.2, .05)), (17, (.16, .18)), (20, (-.12, .16))):
        p = main[i]
        branch = curve([p, add(p, (dx * .5, dy * .45, .02)), add(p, (dx, dy, .03))], 6)
        twig.join(tube(branch, [.006 * (1 - .7 * k / 12) for k in range(13)], 8, 0))
        ends += branch[4:]
    ends += main[14:]
    for _ in range(30):
        c = add(rng.choice(ends), (rng.uniform(-.018, .018), rng.uniform(-.01, .02), rng.uniform(-.018, .018)))
        n = unit((rng.uniform(-1, 1), rng.uniform(-.2, 1), rng.uniform(.0, 1)))
        u, v = frame(n)
        for k in range(5):
            a = tau * k / 5
            o, side = add(mul(u, cos(a)), mul(v, sin(a))), add(mul(u, -sin(a)), mul(v, cos(a)))
            q = [add(c, add(add(mul(o, .026 * p), mul(side, .026 * w)), mul(n, .012 * p * p))) for p, w in ((.08, 0), (.55, -.42), (1.0, -.22), (.9, 0), (1.0, .22), (.55, .42))]
            twig.face([twig.point(e) for e in q], 1, True)
        twig.join(sphere(.004, 8, 5, 2), add(c, mul(n, .005)))
    s.mesh("CherryTwig", twig, ["Twig", "Blossom", "BrushedBrassTrim"], (.50, 0, -.98))

    s.mesh("BackdropScreen", screen(), ["ScreenWood", "ScreenPaper"], (0, -.2, -2.5))
    for i, x in enumerate((-2.2, 2.2, -4.4, 4.4)): s.instance("BackdropScreen", f"BackdropScreen_{i+2}", (x, -.2, -2.5 + (.0 if abs(x) < 3 else .0)))

    s.tool("environment_set", preset="keyFillRim", backgroundColor=[.015, .018, .022], exposureStops=-.2, ambientIntensity=.16, hdriRotationDegrees=140, hdriBackgroundBlur=.35, hdriVisibleInBackground=False)
    s.tool("add_area_light", name="SubsurfaceBacklight", position=[-.75, 1.25, -1.6], target=[-.1, .3, 0], width=1.1, height=.8, color=[1, .84, .56], intensity=12, castsShadows=True)
    s.tool("add_area_light", name="SoftKeyTopRight", position=[1.9, 1.7, 1.5], target=[-.05, .25, 0], width=1.0, height=.9, color=[1, .95, .88], intensity=3.8, castsShadows=True)
    s.tool("add_area_light", name="ScreenGlow", position=[0, 2.2, -1.5], target=[0, 1.0, -2.5], width=2.6, height=.3, color=[1, .62, .3], intensity=1.6, castsShadows=False)
    s.tool("object_add_light", name="CandleFlameLight_L", kind="point", position=[-.90, .66, -.24], color=[1, .6, .2], intensity=.9, range=3, castsShadows=False)
    s.tool("object_add_light", name="CandleFlameLight_R", kind="point", position=[.92, .54, -.28], color=[1, .6, .2], intensity=.7, range=3, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", bloomIntensity=.25, vignetteIntensity=.25)
    s.tool("object_add_camera", name="TeaMacroCam", position=[.28, .98, 3.0], target=[.0, .30, -.04], focalLengthMM=48, setActive=True)
    s.fstop, s.focus = 2.8, 3.0
