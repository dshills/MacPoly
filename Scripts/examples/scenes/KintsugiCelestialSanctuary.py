"""A kintsugi porcelain courtyard under a nebula, with a brass armillary sphere, a carousel, rune stones and a gothic arch."""
from kit import *
from scenes.parts_japan import *
from scenes.parts_japan_city import loft
from scenes.parts_landmark import night_sky


def band_ring(radius, wide, thick, sides=96, slot=0):
    """A flat hoop around the Y axis with a shallow groove outside."""
    r, w, t = radius, wide / 2, thick
    return lathe([(r, -w), (r + t, -w), (r + t * .7, 0), (r + t, w), (r, w), (r, -w)], sides, slot, crease=20)


def astrolabe():
    """An armillary sphere on a pedestal, about 3.6 tall.
    Slots: 0 porcelain, 1 brass, 2 glow, 3 planet blue, 4 planet red, 5 dark stone."""
    m, c, R = Mesh(), 2.25, 1.25
    m.join(lathe([(0, 0), (1.02, 0), (1.04, .02), (1.04, .13), (1.0, .16), (0, .16)], 8, 5, False), rot=(0, 22.5, 0))
    m.join(lathe([(0, .16), (.90, .16), (.92, .19), (.88, .25), *curve([(.80, .30), (.70, .42), (.66, .60)], 5), (.70, .64), (.72, .68), (.70, .72), (0, .72)], 72, 0, crease=40))
    for y, r, t in ((.175, .915, .016), (.62, .672, .016), (.70, .712, .012)): m.join(torus(r, t, 64, 6, 1), (0, y, 0))
    m.join(lathe([(.34, .72), (.36, .75), (.30, .78), *curve([(.16, .82), (.10, .88), (.14, .95), (.09, 1.01)], 4), (0, 1.01)], 40, 1))
    m.join(band_ring(R, .035, .16, 96, 1), (0, c, 0))
    for i in range(72):
        a, big = tau * i / 72, i % 6 == 0
        r = R + .13 - (.01 if big else 0)
        m.join(box(.05 if big else .03, .006, .007, slot=5), (r * cos(a), c + .0175, r * sin(a)), (0, -a * 180 / pi, 0))
    m.join(band_ring(R * .955, .10, .03, 88, 1), (0, c, 0), (90, 0, 0)).join(band_ring(R * .955, .10, .03, 88, 1), (0, c, 0), (90, 70, 0))
    tilt = (0, 0, 23.5)
    m.join(band_ring(R * .90, .15, .025, 88, 1), (0, c, 0), (0, 0, 47)).join(band_ring(R * .90, .07, .022, 88, 1), (0, c, 0), tilt)
    for lat in (.40, -.40): m.join(band_ring(R * .88 * cos(lat), .045, .02, 72, 1), add((0, c, 0), rotate((0, R * .88 * sin(lat), 0), tilt)), tilt)
    for i in range(12):
        a = tau * i / 12
        m.join(sphere(.022, 10, 6, 1), add((0, c, 0), rotate((R * .93 * cos(a), 0, R * .93 * sin(a)), (0, 0, 47))))
    axis = unit(rotate((0, 1, 0), tilt))
    m.join(tube([add((0, c, 0), mul(axis, q)) for q in (-R * 1.16, R * 1.16)], .014, 10, 1))
    for e in (-1, 1): m.join(sphere(.045, 18, 10, 1), add((0, c, 0), mul(axis, e * R * 1.17)))
    m.join(lathe([(0, 0), (.07, 0), (.05, .05), (.08, .10), (.03, .16), (.02, .34), (0, .42)], 24, 1), (0, c + R * .985, 0))
    m.join(sphere(.22, 32, 18, 2), (0, c, 0))
    for i in range(16):
        reach = .20 if i % 2 else .13
        m.join(prism([(.235, -.028), (.235 + reach, 0), (.235, .028)], .012, 1), (0, c, 0), (0, 0, i * 22.5))
    for r, a, size, slot in ((.46, .6, .045, 1), (.60, 2.5, .070, 4), (.75, 4.4, .085, 3), (.92, 5.6, .060, 1)):
        spot = add((0, c, 0), rotate((r * cos(a), 0, r * sin(a)), (8, 0, 6)))
        m.join(torus(r, .006, 64, 5, 1), (0, c, 0), (8, 0, 6)).join(sphere(size, 22, 14, slot), spot)
        if slot == 3: m.join(torus(size * 1.6, .010, 40, 6, 1), spot, (20, 0, 14))
    return m


def astrolabe_leg():
    """One of four curved brass legs that carry the horizon ring, along +X."""
    path = curve([(.52, .72, 0), (.66, .95, 0), (.98, 1.25, 0), (1.20, 1.65, 0), (1.30, 2.05, 0), (1.31, 2.22, 0)], 6)
    n = len(path) - 1
    m = tube(path, [.045 - .018 * sin(pi * i / n) for i in range(n + 1)], 12)
    m.join(tube([(.60 + .17 * (1 - i / 22) * cos(i * .45 - .5), 1.05 + .17 * (1 - i / 22) * sin(i * .45 - .5), 0) for i in range(20)], [.022 - .0006 * i for i in range(20)], 8))
    return m.join(sphere(.065, 16, 10), (.55, .76, 0))


def horse():
    """A leaping carousel horse facing +X, about 1.3 long, centred on its pole.
    Slots: 0 coat, 1 gold, 2 saddle, 3 mane."""
    m = loft([(-.56, .06, .03, .03), (-.52, .05, .11, .10), (-.38, .04, .175, .155), (-.12, -.01, .165, .150), (.14, .0, .175, .150), (.34, .06, .185, .140), (.46, .12, .12, .09), (.51, .15, .03, .03)], 0, 18, 2.1)
    neck = curve([(.28, .10, 0), (.42, .28, 0), (.50, .47, 0), (.56, .62, 0)], 5)
    last = len(neck) - 1
    m.join(tube(neck, [lerp(.175, .078, i / last) for i in range(last + 1)], 14, 0), scale=(1, 1, .62))
    head = curve([(.50, .64, 0), (.59, .645, 0), (.70, .56, 0), (.81, .455, 0), (.855, .42, 0)], 4)
    thick = [.045, .070, .086, .092, .090, .088, .082, .074, .066, .060, .055, .052, .054, .055, .050, .036, .014]
    m.join(tube(head, [thick[min(16, round(16 * i / (len(head) - 1)))] for i in range(len(head))], 14, 0), scale=(1, 1, .68))
    for z in (-1, 1):
        m.join(lathe([(.022, 0), (.026, .03), (0, .095)], 10, 0), (.545, .690, z * .034), (0, 0, -12)).join(sphere(.011, 10, 6, 1), (.665, .598, z * .055))
        front = [(.34, -.02), (.52, -.16), (.60, -.27), (.52, -.40), (.44, -.47)] if z > 0 else [(.32, -.02), (.44, -.20), (.52, -.33), (.40, -.44), (.30, -.47)]
        hind = [(-.40, .02), (-.42, -.18), (-.56, -.31), (-.68, -.44), (-.78, -.52)] if z > 0 else [(-.38, .02), (-.34, -.20), (-.50, -.34), (-.58, -.50), (-.66, -.60)]
        for points, wide in ((front, .082), (hind, .105)):
            path = curve([(x, y, z * .085) for x, y in points], 4)
            n = len(path) - 1
            m.join(tube(path, [lerp(wide, .030, smoothstep(0, .6, i / n)) + .009 * exp(-((i / n - .52) / .07) ** 2) + .010 * smoothstep(.86, 1, i / n) for i in range(n + 1)], 12, 0))
            m.join(tube([path[-1], add(path[-1], mul(unit(sub(path[-1], path[-3])), .055))], [.036, .050], 12, 1))
        m.join(tube(curve([(.80, .47, z * .035), (.60, .50, z * .07), (.36, .30, z * .10), (.10, .22, z * .06)], 4), .007, 6, 1))
        m.join(tube(curve([(-.02, .15, z * .13), (-.03, 0, z * .165), (-.02, -.14, z * .16)], 3), .008, 6, 1)).join(torus(.032, .008, 14, 6, 1), (-.02, -.17, z * .16), (90, 0, 0))
    m.join(loft([(-.26, .14, .02, .10), (-.22, .165, .035, .135), (-.10, .155, .035, .140), (.04, .160, .045, .130), (.10, .205, .05, .07), (.13, .22, .02, .02)], 2, 20, 2.4))
    m.join(loft([(-.30, .02, .165, .150), (-.29, .02, .173, .164), (.12, .01, .182, .160), (.13, .01, .175, .150)], 2, 20, 2.1))
    for i in range(13):
        base = add(neck[min(last, 3 + i)] if i < 12 else (.57, .70, 0), (-.115 + .05 * i / 12, .03, 0))
        z = (-1) ** i
        lock = curve([base, add(base, (-.05, .015, z * .035)), add(base, (-.10, -.06, z * .06)), add(base, (-.08, -.13, z * .05))], 3)
        m.join(tube(lock, [.032 * (1 - i / len(lock)) ** .6 for i in range(len(lock))], 7, 3))
    for i in range(7):
        z = (i - 3) * .016
        lock = curve([(-.53, .12, z * .5), (-.66, .19 + .01 * (i % 3), z), (-.80, .06, z * 1.8), (-.80 - .03 * (i % 3), -.18, z * 2.2), (-.90, -.32 + .03 * (i % 2), z * 2)], 3)
        m.join(tube(lock, [.034 * (1 - i / len(lock)) ** .5 for i in range(len(lock))], 7, 3))
    return m


def carousel_sector():
    """A twelfth of the carousel's floor, drum and roof. Repeat it with ring().
    Slots: 0 red, 1 ivory, 2 gold, 3 bulbs, 4 wood, 5 mirror, 6 warm panel."""
    m, R = Mesh(), 3.1
    def spot(r, y, t):
        a = tau / 12 * (t - .5)
        return (r * sin(a), y, r * cos(a))
    def arc(r, y, k=8, a0=0.0, a1=1.0): return [spot(r, y, lerp(a0, a1, i / k)) for i in range(k + 1)]
    def skirt(points, slot, k=8):
        for (r0, y0), (r1, y1) in zip(points, points[1:]): m.grid([arc(r0, y0, k), arc(r1, y1, k)], slot=slot)
    skirt([(R + .55, 0), (R + .55, .16), (R + .28, .165)], 1)
    skirt([(R + .28, .165), (R + .28, .34), (R + .02, .345)], 1)
    skirt([(R + .02, .345), (R + .02, .52), (R + .06, .53), (R + .06, .575), (R + .02, .59)], 2)
    skirt([(R + .02, .59), (.9, .59)], 4)
    for i in range(1, 5): skirt([(R - .45 * i + .006, .593), (R - .45 * i - .006, .593)], 2, 4)
    for y, r in ((.165, .562), (.345, .292)): m.join(tube(arc(R + r - .01, y), .014, 6, 2, caps=False))
    for t in (.17, .5, .83): m.join(sphere(.05, 14, 8, 2), spot(R + .045, .45, t))
    # Middle drum with a mirror, a picture panel and columns.
    skirt([(.92, .59), (.92, .72), (.86, .74)], 2)
    skirt([(.84, .74), (.84, 3.5)], 1)
    skirt([(.86, 3.45), (.95, 3.5), (.95, 3.62), (1.1, 3.72)], 2)
    m.join(box(.32, 1.25, .03, .01, 2, 5), (0, 1.75, .845)).join(box(.30, .62, .03, .01, 2, 6), (0, .92, .845))
    for y, h in ((1.75, 1.25), (.92, .62)): m.join(tube([(sx * .175, y + sy * h, .87) for sx, sy in ((-1, 0), (1, 0), (1, 1), (-1, 1))], .015, 6, 2, closed=True))
    m.join(lathe([(.045, 0), (.06, .03), (.04, .08), (.034, 2.5), (.055, 2.58), (.06, 2.64)], 14, 2), spot(.88, .74, 0))
    m.join(prism([(.17 * cos(pi * i / 10), .17 * sin(pi * i / 10)) for i in range(11)], .04, 2), (0, 3.02, .85))
    # Ceiling, rounding boards and roof.
    skirt([(1.1, 3.60), (R + .16, 3.60)], 1)
    skirt([(R + .12, 3.60), (R + .16, 3.52), (R + .22, 3.52), (R + .24, 3.56), (R + .20, 3.60), (R + .20, 4.02), (R + .25, 4.06), (R + .25, 4.12), (R + .14, 4.14)], 2)
    def plate(w, h): return [(w * cos(tau * i / 24) * (1 + .12 * cos(2 * tau * i / 24)), h * sin(tau * i / 24)) for i in range(24)]
    m.join(prism(plate(.56, .19), .02, 2), (0, 3.81, R + .185)).join(prism(plate(.52, .165), .03, 1), (0, 3.81, R + .20))
    m.join(prism(plate(.26, .09), .03, 0), (0, 3.81, R + .222)).join(sphere(.04, 12, 8, 2), (0, 3.81, R + .24))
    m.join(sphere(.055, 14, 8, 3), spot(R + .30, 3.81, 0)).join(sphere(.055, 14, 8, 3), spot(R + .30, 4.03, .5))
    for t in (.17, .83): m.join(sphere(.042, 14, 8, 3), spot(R + .29, 3.98, t))
    for i in range(3):
        top = arc(R + .215, 3.54, 8, i / 3, (i + 1) / 3)
        low = [(p[0], 3.48 - .13 * sin(pi * j / 8), p[2]) for j, p in enumerate(top)]
        m.grid([low, top])
        m.grid([top, low])
        m.join(tube(low, .011, 6, 2, caps=False))
    for part in (0, 1):
        rows = []
        for j in range(11):
            v = j / 10
            row = arc(lerp(R + .16, .30, v), 4.12 + 1.35 * v ** 1.35 + .05 * v, 6, part / 2, (part + 1) / 2)
            rows.append([(p[0], p[1] - .05 * sin(pi * i / 6) * (1 - v), p[2]) for i, p in enumerate(row)])
        m.grid(rows, slot=part)
        m.join(tube([row[0] for row in rows], .018, 6, 2, caps=False))
    crest = [(-.16, 0), (.16, 0), (.13, .10), (.07, .13), (.05, .24), (0, .36), (-.05, .24), (-.07, .13), (-.13, .10)]
    for t in (0, .5): m.join(prism(crest, .03, 2), spot(R + .17, 4.12, t), (0, (t - .5) * 30, 0)).join(sphere(.028, 10, 6, 2), spot(R + .17, 4.50, t))
    for r in (1.35, 2.0, 2.65): m.join(sphere(.035, 12, 8, 3), spot(r, 3.57, 0))
    return m


def carousel_pole():
    """A twisted brass pole from floor to ceiling."""
    m = tube([(0, .59, 0), (0, 3.6, 0)], .022, 12)
    for k in range(2): m.join(tube([(.021 * cos(i * .33 + pi * k), .62 + 2.95 * i / 80, .021 * sin(i * .33 + pi * k)) for i in range(81)], .010, 5))
    return m.join(sphere(.045, 12, 8), (0, .62, 0)).join(sphere(.045, 12, 8), (0, 3.56, 0))


def rune_stone():
    """A tapered monolith on a stepped foot, 5 tall. Slots: 0 runes, 1 stone, 2 gold."""
    m = Mesh().join(box(1.9, .18, 1.9, .03, 2, 1)).join(box(1.55, .16, 1.55, .03, 2, 1), (0, .18, 0)).join(box(1.24, .10, 1.24, .02, 2, 2), (0, .34, 0))
    shaft = box(1.1, 4.0, 1.1, .05, 3, 1)
    for k in range(4):
        shaft.join(box(.46, 3.3, .02, .006, 1, 0), rotate((0, .35, .553), (0, 90 * k, 0)), (0, 90 * k, 0))
        for y in (.30, 3.68): shaft.join(box(.62, .035, .03, .006, 1, 2), rotate((0, y, .553), (0, 90 * k, 0)), (0, 90 * k, 0))
    m.join(shaft.bend(lambda x, y, z: (x * (1 - .06 * y), y, z * (1 - .06 * y))), (0, .44, 0)).join(box(.94, .09, .94, .02, 2, 2), (0, 4.42, 0))
    return m.join(lathe([(0, 0), (.60, 0), (0, .62)], 4, 1, False), (0, 4.51, 0), (0, 45, 0)).join(sphere(.06, 16, 10, 2), (0, 5.12, 0))


def gothic_gate():
    """A moulded pointed arch with buttresses, a gable and a rose. Slots: 0 stone, 1 gold."""
    m = Mesh()
    for w, t, d, h in ((4.3, .34, 1.1, 5.0), (4.0, .16, .8, 4.80), (3.78, .12, .5, 4.64)): m.join(arch(w, h, t, d, 28, .55))
    m.join(arch(4.98, 5.34, .07, 1.2, 28, .55, 1))
    for e in (-1, 1):
        for x, r in ((2.02, .11), (2.42, .13)):
            for z in (-.52, .52): m.join(lathe([(0, 0), (r * 1.7, 0), (r * 1.7, .12), (r * 1.3, .18), (r * 1.4, .24), (r, .30), (r, 2.62), (r * 1.2, 2.68), (r * 1.6, 2.92), (r * 1.7, 2.98), (0, 2.98)], 20), (e * x, 0, z))
        m.join(box(.85, 4.3, 1.3, .03, 2), (e * 3.05, 0, 0)).join(box(1.05, .35, 1.5, .04, 2), (e * 3.05, 0, 0)).join(box(1.0, .16, 1.45, .03, 2), (e * 3.05, 4.3, 0))
        m.join(lathe([(0, 0), (.55, 0), (.50, .12), (.10, 1.9), (.16, 1.95), (.05, 2.06), (0, 2.25)], 4, 0, False), (e * 3.05, 4.46, 0), (0, 45, 0))
        for j in range(3): m.join(arch(.40, 1.05, .06, .06, 10, .5), (e * 3.05, .55 + 1.22 * j, .66))
        m.join(sweep([(e * 2.66, 4.4, 0), (0, 8.1, 0)], rect(.55, .30, .03, -.1)))
        for k in range(1, 7): m.join(sphere(.12, 10, 6), (e * 2.66 * (1 - k / 7), lerp(4.4, 8.1, k / 7) + .30, 0), scale=(1, .8, 1))
    def circle(r): return [(r * cos(tau * i / 40), r * sin(tau * i / 40)) for i in range(40)]
    m.join(prism(circle(.52), .3, 0, True, circle(.40)), (0, 6.30, 0))
    for k in range(6): m.join(box(.05, .82, .16), add((0, 6.30, 0), rotate((0, -.41, 0), (0, 0, k * 30))), (0, 0, k * 30))
    return m.join(lathe([(0, 0), (.14, 0), (.05, .3), (.13, .42), (.03, .6), (0, .85)], 16, 1), (0, 8.25, 0))


def balustrade():
    """Three metres of stone railing with a ball on its end post."""
    m = Mesh().join(box(3.0, .16, .42, .03, 2)).join(box(3.0, .13, .40, .03, 2), (0, .82, 0))
    post = lathe([(.075, 0), (.075, .05), (.045, .09), *curve([(.05, .12), (.085, .24), (.05, .42), (.04, .52)], 3), (.065, .56), (.075, .61), (.075, .66)], 10)
    for i in range(9): m.join(post, (-1.33 + .333 * i, .16, 0))
    return m.join(box(.40, 1.08, .46, .03, 2), (1.5, 0, 0)).join(sphere(.17, 24, 14), (1.5, 1.24, 0)).join(torus(.10, .025, 20, 6), (1.5, 1.10, 0))


def build(s):
    s.spp = 1000  # quick to render, and the dim courtyard is grainy at the usual count
    s.base(drop=["GrandCelestialAstrolabe", "BelleEpoqueCarousel", "ArcaneRunePillar_L", "ArcaneRunePillar_BackL", "ArcaneRunePillar_R", "StarlightSanctuaryArch", "object_add_light",
                 "environment_set", "configure_atmosphere", "configure_post_process", "KintsugiHeroCam"],
           change={"KintsugiCobaltFloor": dict(patternScale=.85, baseColor=[.03, .07, .17, 1], roughness=.13, clearcoat=.8),
                   "KintsugiIvoryPlinth": dict(patternScale=3.2, baseColor=[.74, .71, .66, 1]),
                   "ArcaneRuneMonolith": dict(patternScale=1.5, baseColor=[.06, .07, .11, 1]),
                   "MirrorCelestialBrass": dict(patternScale=14, roughness=.22, baseColor=[.9, .64, .24, 1]),
                   "SolarCoreGoldGlow": dict(emissive=[3.4, 2.0, .6]),
                   "CarouselCrimsonVelvet": dict(surfacePattern="none", baseColor=[.42, .025, .045, 1], roughness=.45, clearcoat=.3),
                   "CarouselEdisonBulbs": dict(emissive=[4.2, 2.5, .8]),
                   "NightSandstoneArch": dict(baseColor=[.30, .28, .34, 1], surfacePattern="venetianPlaster", patternScale=2.5, roughness=.75)})
    s.material("Ivory", (.78, .72, .62), .35, clearcoat=.4)
    s.material("Mirror", (.85, .87, .92), .06, 1.0)
    s.material("WarmPanel", (.7, .5, .28), .6, emissive=[.55, .30, .10])
    s.material("CarouselWood", (.20, .09, .045), .35, clearcoat=.5, surfacePattern="woodGrain", patternScale=5)
    s.material("HorseWhite", (.80, .77, .72), .25, clearcoat=.7)
    s.material("HorseBay", (.24, .085, .04), .3, clearcoat=.7)
    s.material("HorseBlack", (.03, .028, .035), .25, clearcoat=.8)
    s.material("ManeGold", (.72, .50, .22), .4, .4)
    s.material("SaddleBlue", (.03, .10, .34), .4, clearcoat=.4)
    s.material("PlanetBlue", (.05, .2, .5), .25, clearcoat=.6)
    s.material("PlanetRed", (.5, .10, .05), .35, clearcoat=.4)
    s.material("FlagRed", (.42, .025, .045), .8, doubleSided=True)
    s.material("KintsugiVaseBlue", (.05, .13, .34), .12, .1, clearcoat=1, surfacePattern="porcelainKintsugi", patternScale=4)
    s.material("NightStone", (.12, .12, .17), .6, surfacePattern="terrazzo", patternScale=40)

    s.mesh("GrandCelestialAstrolabe", astrolabe(), ["KintsugiIvoryPlinth", "MirrorCelestialBrass", "SolarCoreGoldGlow", "PlanetBlue", "PlanetRed", "NightStone"], (-2.25, 0, .15), (0, 22, 0))
    s.mesh("AstrolabeLeg", astrolabe_leg(), "MirrorCelestialBrass", (-2.25, 0, .15), (0, 67, 0))
    ring(s, "AstrolabeLeg", 4)

    centre = (3.05, 0, -4.7)
    s.mesh("BelleEpoqueCarousel", carousel_sector(), ["CarouselCrimsonVelvet", "Ivory", "MirrorCelestialBrass", "CarouselEdisonBulbs", "CarouselWood", "Mirror", "WarmPanel"], centre)
    ring(s, "BelleEpoqueCarousel", 12)
    s.mesh("CarouselFinial", lathe([(0, 5.42), (.36, 5.42), (.38, 5.50), (.24, 5.56), *curve([(.20, 5.62), (.30, 5.78), (.22, 5.98), (.07, 6.08)], 4), (.10, 6.12), (.03, 6.2), (.012, 6.75), (0, 6.75)], 36), "MirrorCelestialBrass", centre)
    s.mesh("CarouselFlag", heightfield(.52, .26, lambda x, z: .035 * sin(x * 13), 14, 4), "FlagRed", add(centre, (.27, 6.6, 0)), (90, 0, 0))
    coats = ("HorseWhite", "HorseBay", "HorseWhite", "HorseBlack")
    k = 0
    for r, count, start in ((2.45, 9, .15), (1.6, 6, .45)):
        for i in range(count):
            k += 1
            a = start + tau * i / count
            x, z, up = centre[0] + r * sin(a), centre[2] + r * cos(a), 1.62 + .24 * sin(i * 2.1 + r)
            mats = [coats[k % 4], "MirrorCelestialBrass", ("CarouselCrimsonVelvet", "SaddleBlue")[k % 2], ("ManeGold", "HorseBlack", "Ivory")[k % 3]]
            size = 1.0 if r > 2 else .85
            if k == 1:
                s.mesh("CarouselHorse", horse(), mats, (x, up, z), (0, a * 180 / pi, 0), (size,) * 3)
                s.mesh("CarouselPole", carousel_pole(), "MirrorCelestialBrass", (x, 0, z))
                continue
            s.instance("CarouselHorse", f"CarouselHorse_{k}", (x, up, z), (0, a * 180 / pi, 0), size)
            s.instance("CarouselPole", f"CarouselPole_{k}", (x, 0, z))
            for slot, name in enumerate(mats): s.tool("material_assign", object=f"CarouselHorse_{k}", material=name, slot=slot)

    s.mesh("ArcaneRunePillar_L", rune_stone(), ["ArcaneRuneMonolith", "NightStone", "MirrorCelestialBrass"], (-6.0, 0, -3.8), (0, 24, 0))
    s.instance("ArcaneRunePillar_L", "ArcaneRunePillar_BackL", (-6.4, 0, -10.5), (0, 14, 0), 1.1)
    s.instance("ArcaneRunePillar_L", "ArcaneRunePillar_R", (8.3, 0, -4.6), (0, -22, 0))
    s.mesh("StarlightSanctuaryArch", half(gothic_gate()), ["NightSandstoneArch", "MirrorCelestialBrass"], (-2.3, .34, -11.2))
    mirrored(s, "StarlightSanctuaryArch", "x")
    for i in range(2): s.mesh(f"ArchStep_{i+1}", box(8.6 - .9 * i, .17, 3.4 - .8 * i, .03, 2), "NightStone", (-2.3, .17 * i, -11.2))

    # A balustrade closes the courtyard, with columns behind it.
    s.mesh("Balustrade", balustrade(), "NightSandstoneArch", (-12, 0, -13.6))
    spots = [x for x in range(-9, 19, 3) if abs(x + 2.3) >= 4]
    for i, x in enumerate(spots): s.instance("Balustrade", f"Balustrade_{i+2}", (x, 0, -13.6))
    s.mesh("StarColumn", half(half(column(5.2, .34, 16)), 2), "NightSandstoneArch", (-9.4, 0, -14.6))
    mirrored(s, "StarColumn", "x", "z")
    for i, x in enumerate((-12.6, 4.6, 7.8, 11.0, 14.2)): s.instance("StarColumn", f"StarColumn_{i+2}", (x, 0, -14.6))

    # Mended porcelain in front.
    s.mesh("KintsugiBowl", lathe([(0, .03), (.15, .03), (.16, 0), (.19, 0), (.19, .04), *curve([(.28, .09), (.42, .24), (.48, .42)], 5), (.485, .435), (.47, .435), *curve([(.40, .25), (.26, .12), (.10, .08)], 5), (0, .075)], 56, crease=70), "KintsugiIvoryPlinth", (.55, 0, 2.35))
    s.mesh("KintsugiBowlRim", torus(.478, .008, 64, 6), "MirrorCelestialBrass", (.55, .436, 2.35))
    s.mesh("KintsugiVase", lathe([(0, 0), (.17, 0), *curve([(.18, .02), (.34, .36), (.30, .66), (.12, .90), (.10, 1.06), (.17, 1.18)], 6), (.155, 1.18), (.085, 1.06), (.09, .92), (0, .88)], 48, crease=70), "KintsugiVaseBlue", (1.45, 0, 1.55))
    s.instance("KintsugiVase", "KintsugiVase_2", (-3.9, 0, 1.0), (0, 120, 0), 1.1)

    s.tool("environment_set", preset="cosmicNebula", backgroundColor=[.004, .006, .016], exposureStops=-1.25, ambientIntensity=.30, hdriRotationDegrees=115, hdriBackgroundBlur=0, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="AstrolabeSolarBounce", kind="point", position=[-2.25, 2.62, .55], color=[1, .76, .36], intensity=6, range=8, castsShadows=True)
    s.tool("object_add_light", name="CarouselCarnivalWarmth", kind="point", position=[3.05, 3.4, -3.0], color=[1, .72, .36], intensity=16, range=11, castsShadows=True)
    s.tool("object_add_light", name="CarouselInnerGlow", kind="point", position=[1.6, 3.35, -4.2], color=[1, .72, .36], intensity=7, range=8, castsShadows=False)
    s.tool("add_area_light", name="SanctuaryCoolRim", position=[-6, 6.5, 6], target=[0, 1.6, -2], color=[.62, .76, 1], intensity=36, width=3.5, height=2.5, castsShadows=True)
    s.tool("add_area_light", name="ArchBacklight", position=[-2.3, 3.0, -15], target=[-2.3, 3, -9], color=[.55, .5, 1], intensity=14, width=3, height=3, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="kodak2383", filmGrain=.03, anamorphicGlare=.10, chromaticAberration=0, vignetteIntensity=.26, bloomIntensity=.3)
    night_sky(s, 4, (.86, .86, .96))
    s.tool("configure_atmosphere", fogDensity=.012, fogColor=[.07, .07, .15], fogHeightFalloff=.09, fogBaseHeight=1, fogStartDistance=12, fogMaxOpacity=.5)
    s.tool("object_add_camera", name="KintsugiHeroCam", position=[-.25, 2.0, 7.4], target=[.35, 2.55, -3.2], focalLengthMM=25, setActive=True)
    s.fstop = 0
