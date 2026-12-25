"""A snow-covered timber chalet under the northern lights, with a chrome cafe racer parked on the cleared cobbles."""
from kit import *
from scenes.parts_mountain import *
from scenes.parts_landmark import night_sky

PAINT, SEAT, CHROME, RUBBER, ALLOY, LAMP, FRAME, TAIL = range(8)
TO_X, TO_Z = (0, 0, -90), (90, 0, 0)


def bike_wheel():
    """Wheel centred on the origin, axle along Z."""
    m = Mesh()
    m.join(lathe([(.275, -.034), (.285, -.052), (.31, -.055), (.327, -.04), (.336, -.018), (.338, 0), (.336, .018), (.327, .04), (.31, .055), (.285, .052), (.275, .034), (.275, -.034)], 60, crease=80), rot=TO_Z, slot=RUBBER)
    for i in range(30):
        for s in (-1, 1): m.join(box(.012, .008, .03), rotate((0, .332, s * .02), (0, 0, 12 * i + s * 1.9)), (0, 0, 12 * i + s * 1.9), slot=RUBBER)
    m.join(lathe([(.262, -.03), (.284, -.045), (.286, -.034), (.27, -.018), (.27, .018), (.286, .034), (.284, .045), (.262, .03), (.262, -.03)], 56), rot=TO_Z, slot=CHROME)
    m.join(lathe([(0, -.062), (.03, -.062), (.05, -.05), (.05, -.036), (.028, -.03), (.028, .02), (.088, .026), (.092, .032), (.092, .055), (.08, .064), (.03, .07), (0, .07)], 28), rot=TO_Z, slot=ALLOY)
    for i in range(36):
        a, side = 10 * i, 1 if i % 2 else -1
        lean = 34 if i % 4 < 2 else -34
        p = rotate((0, .086 if side > 0 else .048, 0), (0, 0, a + lean * 1.4))
        q = rotate((0, .266, 0), (0, 0, a))
        m.join(tube([(p[0], p[1], side * .043), (q[0], q[1], side * .006)], .0021, 5, caps=False), slot=CHROME)
    return m


def loft(sections, n=26, power=2.6, slot=0, taper=.0):
    """A rounded body through (x, y middle, half height, half width) sections along X."""
    m, rows = Mesh(), []
    for x, y, h, w in sections:
        row = []
        for i in range(n):
            a = tau * i / n
            c, q = cos(a), sin(a)
            r = (abs(c) ** power + abs(q) ** power) ** (-1 / power)
            row.append((x, y + r * q * h, r * c * w * (1 - taper * max(0, -q))))
        rows.append(row)
    ids = m.grid(rows, True, slot, True)
    m.face(ids[0][::-1], slot, True)
    m.face(ids[-1], slot, True)
    return m.turned()


def smooth_path(points, n=8):
    """Catmull-Rom curve through points."""
    p = [points[0], *points, points[-1]]
    out = []
    for a, b, c, d in zip(p, p[1:], p[2:], p[3:]):
        for i in range(n):
            t = i / n
            out.append(tuple(.5 * (2 * b[k] + (c[k] - a[k]) * t + (2 * a[k] - 5 * b[k] + 4 * c[k] - d[k]) * t * t + (3 * b[k] - a[k] - 3 * c[k] + d[k]) * t ** 3) for k in range(3)))
    return out + [points[-1]]


def cafe_racer():
    """A 1950s cafe racer without its wheels, facing +X, standing on Y = 0."""
    m = Mesh()
    def pipe(points, r, slot, sides=6, n=3): m.join(tube(smooth_path(points, n), r, sides), slot=slot)
    # Frame
    pipe([(.46, .84, 0), (.2, .82, 0), (-.18, .74, 0)], .019, FRAME)
    for z in (-1, 1):
        pipe([(.45, .78, z * .02), (.37, .45, z * .1), (.3, .2, z * .12), (.1, .16, z * .12), (-.22, .17, z * .12), (-.3, .32, z * .12), (-.24, .6, z * .1), (-.18, .74, z * .06)], .015, FRAME)
        pipe([(-.18, .74, z * .06), (-.45, .755, z * .1), (-.8, .79, z * .1)], .014, FRAME)
        pipe([(-.28, .36, z * .11), (-.7, .33, z * .1)], .018, CHROME)
        pipe([(-.28, .3, z * .11), (-.56, .74, z * .1)], .011, FRAME)
        # Rear shock with its spring
        a, b = (-.69, .37, z * .125), (-.6, .75, z * .125)
        m.join(tube([a, b], .012, 10), slot=CHROME).join(tube([mix(a, b, .0), mix(a, b, .3)], .021, 14), slot=FRAME)
        coil = [add(mix(a, b, .25 + .65 * i / 60), (.026 * cos(i * .84), 0, .026 * sin(i * .84))) for i in range(61)]
        m.join(tube(coil, .0044, 4), slot=CHROME)
        # Fork
        top, axle = (.475, .95, z * .095), (.72, .33, z * .095)
        m.join(tube([top, mix(top, axle, .55)], .017, 12), slot=CHROME).join(tube([mix(top, axle, .5), axle], .025, 14), slot=ALLOY)
        m.join(tube([mix(top, axle, .47), mix(top, axle, .5)], .029, 14), slot=RUBBER)
        m.join(cylinder(.02, .03, 12, bevel=.004), (.72, .33, z * .125 - .015), TO_Z, slot=CHROME)
        # Bars, grips, levers, mirrors
        pipe([(.475, .955, z * .1), (.46, .965, z * .17), (.4, .95, z * .26), (.345, .93, z * .36)], .0115, CHROME)
        m.join(tube([(.385, .945, z * .285), (.33, .925, z * .385)], .0165, 14), slot=RUBBER)
        pipe([(.41, .955, z * .245), (.44, .945, z * .3), (.4, .93, z * .385)], .005, CHROME, 6)
        pipe([(.33, .925, z * .385), (.33, .97, z * .41), (.35, 1.01, z * .42)], .005, CHROME, 6)
        m.join(cylinder(.045, .012, 28, bevel=.005), (.345, 1.045, z * .42), (0, 0, 80), slot=CHROME)
        m.join(cylinder(.006, .14, 8), (-.16, .27, z * .19 - (.14 if z < 0 else 0)), TO_Z, slot=RUBBER)
    for t in (.06, .3):
        c = mix((.475, .95, 0), (.72, .33, 0), t)
        m.join(box(.09, .03, .25, .01, 2), (c[0] - .02, c[1] - .015, 0), (0, 0, 21), slot=ALLOY)
    m.join(tube([(.425, .93, 0), (.49, .76, 0)], .03, 18), slot=FRAME)
    m.join(tube([(.72, .33, -.13), (.72, .33, .13)], .011, 10), slot=CHROME).join(tube([(-.7, .33, -.14), (-.7, .33, .14)], .011, 10), slot=CHROME)
    # Headlamp, clocks
    m.join(lathe([(0, 0), (.04, .008), (.075, .035), (.092, .08), (.095, .125), (.1, .13), (.1, .142), (.088, .146)], 40, crease=60), (.52, .82, 0), TO_X, slot=CHROME)
    m.join(lathe([(.088, 0), (.05, .014), (0, .02)], 36, crease=80), (.664, .82, 0), TO_X, slot=LAMP)
    for z in (-1, 1):
        m.join(tube([(.56, .82, z * .09), (.56, .82, z * .105)], .012, 10), slot=CHROME)
        m.join(cylinder(.036, .045, 28, bevel=.006), (.5, .975, z * .042), (0, 0, 28), slot=CHROME)
        m.join(cylinder(.031, .002, 24), (.479, 1.0148, z * .042), (0, 0, 28), slot=RUBBER)
    # Tank, seat, tail
    tank = [(-.17, .8, .012, .03), (-.165, .805, .04, .07), (-.14, .815, .062, .09), (-.06, .835, .085, .108), (.04, .855, .1, .13), (.16, .868, .104, .142), (.27, .87, .1, .138), (.35, .865, .085, .118), (.4, .855, .06, .085), (.42, .85, .02, .035)]
    m.join(loft(tank, 32, 2.4, PAINT))
    m.join(cylinder(.032, .022, 28, bevel=.006), (.2, .966, 0), slot=CHROME)
    for z in (-1, 1):
        m.join(loft([(-.1, .835, .03, .004), (-.08, .835, .045, .008), (.06, .845, .055, .008), (.09, .845, .04, .004)], 20, 3, RUBBER), (0, 0, z * .124))
        m.join(loft([(.14, .885, .012, .003), (.17, .885, .024, .005), (.3, .885, .024, .005), (.33, .885, .012, .003)], 16, 2, CHROME), (0, 0, z * .139))
    m.join(loft([(-.8, .845, .02, .05), (-.72, .855, .06, .098), (-.6, .832, .045, .108), (-.45, .818, .035, .11), (-.3, .815, .034, .102), (-.18, .82, .032, .085), (-.15, .82, .015, .06)], 36, 3, SEAT))
    m.join(loft([(-.9, .84, .015, .03), (-.885, .845, .04, .06), (-.84, .86, .065, .088), (-.76, .87, .075, .1), (-.68, .86, .06, .105), (-.66, .855, .04, .1)], 36, 2.6, PAINT))
    m.join(lathe([(.035, 0), (.036, .02), (.028, .032), (0, .036)], 14, crease=60), (-.885, .815, 0), (0, 0, 90), slot=TAIL)
    m.join(box(.012, .13, .18, .004, 1), (-.905, .63, 0), (0, 0, -8), slot=ALLOY)
    # Mudguards
    for x, a0, a1 in ((.72, 40, 165), (-.7, 20, 150)):
        rows = []
        for i in range(23):
            a = (a0 + (a1 - a0) * i / 22) * pi / 180
            rows.append([(x + (.362 + .022 * cos(b)) * cos(a), .33 + (.362 + .022 * cos(b)) * sin(a), .066 * sin(b)) for b in (-1.45 + 2.9 * k / 8 for k in range(9))])
        m.grid(rows, slot=CHROME, flip=True)
        m.grid([[(p[0] * .994 + x * .006, p[1] * .994 + .33 * .006, p[2] * .96) for p in row] for row in rows], slot=CHROME)
    for z in (-1, 1): m.join(tube([(.72, .33, z * .08), (.88, .625, z * .064)], .005, 6), slot=CHROME)
    # Engine
    m.join(box(.42, .2, .2, .05, 4), (-.02, .2, 0), slot=ALLOY)
    for z, r, x in ((.1, .105, .08), (-.1, .105, .08), (.1, .085, -.14), (-.1, .08, -.14)):
        m.join(lathe([(0, 0), (r, 0), (r, .012), (r * .94, .028), (r * .55, .034), (r * .5, .028), (0, .03)], 28), (x, .3, z), (90 if z > 0 else -90, 0, 0), slot=CHROME)
        for i in range(6): m.join(sphere(.006, 5, 3), (x + r * .84 * cos(i * tau / 6), .3 + r * .84 * sin(i * tau / 6), z + (.03 if z > 0 else -.03)), slot=RUBBER)
    for i in range(10): m.join(box(.19 - .004 * abs(i - 5), .009, .235), (.09, .4 + .0195 * i, 0), slot=ALLOY)
    m.join(box(.13, .2, .17, .02, 2), (.09, .39, 0), slot=ALLOY)
    for i in range(4): m.join(box(.2, .009, .245), (.09, .605 + .017 * i, 0), slot=ALLOY)
    m.join(box(.16, .1, .2, .03, 3), (.09, .6, 0), slot=CHROME)
    for z in (-1, 1):
        m.join(cylinder(.024, .1, 18, bevel=.004), (.0, .63, z * .06), (0, 0, 90), slot=ALLOY)
        m.join(lathe([(.02, 0), (.022, .03), (.036, .06), (.038, .062), (.03, .05), (.017, .02)], 24), (-.1, .63, z * .06), (0, 0, 90), slot=CHROME)
        pipe([(.17, .63, z * .065), (.27, .61, z * .1), (.335, .5, z * .145), (.32, .33, z * .165), (.2, .215, z * .175), (.0, .19, z * .18), (-.25, .2, z * .185)], .0175, CHROME, 12, 5)
        m.join(torus(.022, .006, 20, 8), (.18, .63, z * .067), (0, 0, 90), slot=ALLOY)
        m.join(lathe([(.018, 0), (.022, .05), (.043, .42), (.043, .5), (.03, .58), (.025, .58), (.022, .5)], 22), (-.24, .2, z * .185), (0, 0, 86), slot=CHROME)
        m.join(box(.1, .025, .02, .005, 1), (-.4, .24, z * .16), (0, 0, 70), slot=ALLOY)
    m.join(box(.16, .15, .15, .02, 2), (-.2, .53, 0), slot=PAINT)
    pipe([(-.12, .3, -.13), (-.2, .42, -.17), (-.24, .5, -.2)], .009, CHROME, 8)
    pipe([(-.22, .18, .13), (-.28, .08, .22), (-.33, .0, .27)], .011, FRAME, 8)
    m.join(box(.07, .012, .04, .004, 1), (-.335, 0, .275), slot=FRAME)
    for y in (-.056, .056): m.join(box(.56, .012, .01), (-.42, .33 + y - .006, -.075), slot=FRAME)
    m.join(cylinder(.075, .008, 40), (-.7, .33, -.079), TO_Z, slot=ALLOY)
    return m


def build(s):
    s.base(drop=["ChaletSnowForecourt", "MatterhornBackdrop_L", "MatterhornBackdrop_R", "ZermattTimberChalet", "AlpineCafeRacer", "ChaletDriveLantern",
                 "AlpineSpruce_L", "AlpineSpruce_R", "AlpineSnowRoofMantle", "SnowyAlpineCobbles", "SwissOakChaletTimber", "EvergreenSpruce",
                 "ChaletHearthSpill", "MotoChromeRim", "AlpineMoonKey", "configure_atmosphere", "configure_post_process", "object_add_camera", "environment_set"],
           change={"ChaletHearthGoldGlow": dict(emissive=[1.5, .66, .16]), "VintageHeadlampTungsten": dict(emissive=[5, 3.7, 1.7]),
                   "MotoQuiltedCognac": dict(patternScale=9, baseColor=[.3, .1, .035, 1], metallic=0), "GraniteAlpineCliff": dict(surfacePattern="venetianPlaster", patternScale=.4, baseColor=[.17, .18, .21, 1]),
                   "MirrorMotoChrome": dict(roughness=.08, baseColor=[.8, .82, .85, 1])})
    s.material("Powder", (.84, .88, .95), .65)
    cobble = mats(s, "Cobble", [(.16, .165, .18), (.2, .2, .21), (.12, .125, .14)], .5, clearcoat=.3)
    stone = mats(s, "ChaletStone", [(.36, .33, .3), (.28, .265, .25), (.44, .41, .37)], .85) + ["ChaletMortar"]
    s.material("ChaletMortar", (.2, .185, .17), .95)
    wood = mats(s, "SwissOakTimber", [(.27, .125, .05), (.2, .088, .036), (.34, .165, .07)], .62, surfacePattern="woodGrain", patternScale=11)
    s.material("WindowFrame", (.62, .55, .42), .6)
    s.material("LitCurtain", (.75, .5, .28), .9, doubleSided=True, emissive=[.55, .2, .05])
    s.material("ShutterGreen", (.05, .16, .09), .6)
    s.material("Fir", (.04, .11, .045), .75, doubleSided=True)
    s.material("FirDark", (.02, .065, .035), .75, doubleSided=True)
    s.material("Ice", (.75, .88, .95), .08, transmission=.6)
    s.material("WroughtIron", (.03, .03, .035), .45, metal=.7)
    s.material("LanternGlass", (.95, .9, .8), .05, transmission=.92)
    s.material("LanternFlame", (1, .7, .3), .4, emissive=[14, 7, 2])
    s.material("TankGreen", (.012, .085, .05), .16, clearcoat=1.0, clearcoatRoughness=.03)
    s.material("BlackRubber", (.02, .02, .022), .75)
    s.material("PolishedAlloy", (.55, .56, .58), .3, metal=.95)
    s.material("FrameBlack", (.012, .012, .014), .2, clearcoat=.8)
    s.material("TailRed", (.5, .01, .01), .15, emissive=[.5, .01, .01])
    s.material("Berry", (.6, .02, .02), .4)

    look = dict(stone=stone, wood=wood, frame="WindowFrame", glow="ChaletHearthGoldGlow", shutter="ShutterGreen", snow="Powder", leaf="Fir", ice="Ice", iron="WroughtIron", plaster="WindowFrame", curtain="LitCurtain")
    chalet(s, "ZermattTimberChalet", (-3.0, 0, -6.6), 32, look)

    def court(x, z):
        """0 on the cleared cobbles, rising to 1 in deep snow."""
        a = hypot((x - 1.6) / 6.0, (z - 3.6) / 5.6)
        b = max(abs((x + 1.2 + (z + 2) * .35) / 1.5), abs((z + 1) / 4))
        return smoothstep(.82, 1.12, min(a, b) + .13 * fbm(x * .5, z * .5, 0, 3, 8))
    def snow(x, z):
        far = hypot(x, z + 2)
        return lerp(-.045 + .06 * fbm(x * 1.6, z * 1.6, 0, 3, 3), .24 + .22 * fbm(x * .2, z * .2, 0, 3, 4) + .02 * max(0, far - 11), court(x, z))
    s.mesh("ChaletSnowForecourt", heightfield(26, 24, lambda x, z: snow(x, z), 32, 29), "Powder")
    s.modifier("ChaletSnowForecourt", "subdivide", levels=1)
    s.modifier("ChaletSnowForecourt", "displace", strength=.03, noiseScale=2.5, octaves=4)
    s.mesh("SnowField", heightfield(150, 90, lambda x, z: -.35 + 1.3 * smoothstep(12, 34, hypot(x, z - 20)) * (1 + fbm(x * .06, z * .06, 0, 3, 5)), 28, 18), "Powder", (0, 0, -22))
    n = 0
    for i in range(-3, 4):
        for j in range(-2, 4):
            x, z = i * 2.4 + 1.2, j * 2.4 + 1.2
            if min(court(x + a, z + b) for a in (-1.2, 0, 1.2) for b in (-1.2, 0, 1.2)) > .9: continue
            n += 1
            if n == 1: s.mesh("SnowyAlpineCobbles", cobbles(2.4, .17), cobble, (x, .015, z))
            else: s.instance("SnowyAlpineCobbles", f"Cobbles{n}", (x, .015, z), (0, 0, 0))

    bike = ["TankGreen", "MotoQuiltedCognac", "MirrorMotoChrome", "BlackRubber", "PolishedAlloy", "VintageHeadlampTungsten", "FrameBlack", "TailRed"]
    at, turn, size, lean = (2.1, .03, 5.0), -152, 1.28, 7
    s.mesh("AlpineCafeRacer", cafe_racer(), bike, at, (lean, turn, 0), size)
    for i, x in enumerate((.72, -.7)):
        p = add(rotate(mul((x, .335, 0), size), (lean, turn, 0)), at)
        if i == 0: s.mesh("BikeWheel", bike_wheel(), bike, p, (lean, turn, 0), size)
        else: s.instance("BikeWheel", "BikeWheel2", p, (lean, turn, 0), size)

    s.mesh("ChaletDriveLantern", lantern_post(3.5), ["WroughtIron", "LanternFlame", "LanternGlass", "Powder"], (5.4, snow(5.4, -.8) - .05, -.8))
    s.mesh("AlpineSpruce_L", spruce(8.4, 2, .21, 108, 8, snow=.8), ["PineTrunkBark", "FirDark", "Fir", "Powder"], (-10.0, .1, -5.2))
    s.instance("AlpineSpruce_L", "AlpineSpruce_R", (8.4, .1, -6.6), (0, 130, 0), .95)
    rng = random.Random(3)
    for i, (x, z, h) in enumerate([(11.6, -10, 1.15), (6.6, -12.5, .95), (14.8, -7.5, .85), (-12.8, -9.5, 1.1), (-14.5, -4.5, .8), (9.6, -16, 1.2), (4.2, -17, 1.05), (17, -14, 1.2), (-10.8, -15, 1.2), (12.6, -20, 1.1), (-17, -13, 1.2), (20, -20, 1.2), (2, -22, 1.1), (7.4, -23, 1.25), (-20, -20, 1.2), (10.6, -3.2, .42), (-8.6, 1.2, .3)]):
        s.instance(f"AlpineSpruce_{'LR'[i % 2]}", f"Spruce{i}", (x, .05, z), (0, 61 * i, 0), h)

    m = Mesh()
    for sgn in (-1, 1):
        m.join(tube(smooth_path([(-.55, .06, sgn * .2), (.3, .06, sgn * .2), (.58, .14, sgn * .2), (.66, .32, sgn * .2), (.56, .4, sgn * .2)], 4), .02, 6), slot=0)
        for x in (-.4, 0, .35): m.join(box(.035, .2, .035, .006, 1), (x, .06, sgn * .2), slot=1)
    for i in range(5): m.join(box(1.0, .022, .085, .006, 1), (-.05, .26, -.2 + .1 * i), slot=i % 3)
    s.mesh("Sled", m, wood, (3.0, .12, -3.0), (0, 40, 0))
    m = Mesh()
    for i in range(2):
        path = [(.13 * i, 0, 0), (.13 * i, 1.55, -.18), (.13 * i, 1.75, -.18), (.13 * i, 1.86, -.12)]
        pts = smooth_path(path, 6)
        m.grid([[(p[0] - .042, p[1], p[2]), (p[0] + .042, p[1], p[2])] for p in pts], slot=0)
        m.grid([[(p[0] + .042, p[1], p[2] - .015), (p[0] - .042, p[1], p[2] - .015)] for p in pts], slot=0)
    s.mesh("Skis", m, wood[2], (1.72, .12, -3.42), (0, 20, 0))

    mountains(s, "MatterhornBackdrop_L", ["Powder", "GraniteAlpineCliff", "Powder"], (-26, -1.5, -66), 96, 56, 33, lambda x, z: max(hump(-4, 0, 26, 24, .85)(x, z), .55 * hump(24, 4, 24, 22, .9)(x, z), .5 * hump(-32, 4, 20, 20)(x, z)), seed=6, n=36, snow=.3, levels=2)
    s.instance("MatterhornBackdrop_L", "MatterhornBackdrop_R", (34, -1.5, -72), (0, 196, 0), (1, .95, 1))

    s.tool("environment_set", preset="auroraNight", softAurora=False, exposureStops=-.1, ambientIntensity=.3, hdriRotationDegrees=210, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="AlpineMoonKey", kind="directional", position=[-12, 15, 14], target=[0, 2, -4], color=[.55, .72, 1], intensity=2.0, castsShadows=True)
    sky_glow(s, "ChaletHearthSpill", (-.9, 1.9, -.6), 15, reach=12)
    sky_glow(s, "LanternLight", (5.4, 3.35, -.3), 16, reach=12)
    s.tool("add_area_light", name="MotoChromeRim", position=[5.0, 3.2, 7.6], target=[2.1, .8, 4.8], color=[1, .82, .6], intensity=9, width=2.4, height=1.8, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="kodak2383", anamorphicGlare=.1, vignetteIntensity=.22)
    night_sky(s, 9, (.92, .92, .98))
    s.tool("configure_atmosphere", fogDensity=.004, fogColor=[.06, .12, .22], fogHeightFalloff=.07, fogBaseHeight=0, fogStartDistance=18, fogMaxOpacity=.4)
    s.tool("object_add_camera", name="ChaletMotoHeroCam", position=[1.9, 1.75, 10.6], target=[-.3, 2.5, -5], focalLengthMM=26, setActive=True)
    s.camera, s.fstop = "ChaletMotoHeroCam", 0
