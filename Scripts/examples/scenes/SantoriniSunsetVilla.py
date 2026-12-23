"""Santorini Sunset Villa: a whitewashed villa with a cobalt dome, a terracotta-domed pavilion and a gilded coach above the caldera."""
from kit import *
from scenes.parts_coast import *

OLD = ["AegeanSeaPlane", "CliffsideTerraceDeck", "CoastalParapetWall", "SantoriniCobaltVilla", "AmalfiTerracottaPavilion", "RoyalBaroqueCoach", "TerracottaUrn_L",
       "TerracottaUrn_R", "AegeanOliveTree_L", "AegeanOliveTree_R"]


def flagstones(cells=9, size=3.0, seed=3, tones=3):
    """Rounded, irregular flagstones that repeat without a seam every `size` metres. Tops near Y = 0."""
    m, w = Mesh(), size / cells
    def corner(i, j):
        a, b = i % cells, j % cells
        return ((i + .33 * noise(a * 3.7, b * 5.1, 0, seed)) * w - size / 2, (j + .33 * noise(a * 4.3 + 9, b * 2.9, 0, seed + 1)) * w - size / 2)
    rng = random.Random(seed)
    for i in range(cells):
        for j in range(cells):
            q = [corner(i, j), corner(i, j + 1), corner(i + 1, j + 1), corner(i + 1, j)]
            cx, cz = sum(p[0] for p in q) / 4, sum(p[1] for p in q) / 4
            ring = []
            for k in range(4):
                p, a, b = q[k], q[k - 1], q[(k + 1) % 4]
                for o, f in ((a, .27), (None, .1), (b, .27)):
                    x, z = (lerp(p[0], o[0], f), lerp(p[1], o[1], f)) if o else (lerp(p[0], cx, f), lerp(p[1], cz, f))
                    ring.append((lerp(x, cx, .085), lerp(z, cz, .085)))
            y, tone = rng.uniform(-.003, .004), rng.randrange(tones)
            top = [m.point((lerp(x, cx, .035), y, lerp(z, cz, .035))) for x, z in ring]
            low = [m.point((x, -.02, z)) for x, z in ring]
            m.face(top, tone)
            for k in range(len(ring)): m.face((low[k], low[(k + 1) % 12], top[(k + 1) % 12], top[k]), tone, True)
    return m


def wheel(r=.62, spokes=12):
    """A gilded coach wheel in the XY plane. Slots: 0 gold, 1 red, 2 iron."""
    m = Mesh()
    ring = lambda a, b, d: lathe([(a, -d / 2), (b, -d / 2), (b, d / 2), (a, d / 2), (a, -d / 2)], 48, crease=20)
    m.join(ring(r * .87, r * .97, .055), (0, 0, 0), (90, 0, 0), slot=0).join(ring(r * .97, r, .062), (0, 0, 0), (90, 0, 0), slot=2)
    spoke = lathe([(.018, r * .12), (.026, r * .2), (.017, r * .3), (.021, r * .5), (.014, r * .7), (.022, r * .8), (.02, r * .88)], 6, crease=180)
    for i in range(spokes): m.join(spoke, (0, 0, 0), (0, 0, 360 * i / spokes), slot=1 if i % 2 else 0)
    m.join(lathe([(0, -.11), (.05, -.11), (.055, -.07), (.1, -.05), (.1, .05), (.06, .07), (.055, .13), (.03, .16), (0, .165)], 24, crease=60), (0, 0, 0), (90, 0, 0), slot=0)
    return m


def coach():
    """A baroque state coach without wheels, front at +Z. Slots: 0 filigree roof, 1 gold, 2 velvet, 3 glass, 4 lantern glow, 5 lacquer body."""
    m = Mesh()
    def width(y): return .52 + .10 * smoothstep(.75, 1.9, y) - .10 * smoothstep(1.0, .62, y)
    def reach(y): return .78 + .16 * smoothstep(.9, 2.0, y) - .30 * smoothstep(1.02, .6, y) ** 1.4
    # The body is a rounded tub: a panel below, windows between posts, and a cove above.
    def ring(y, grow=0.0, n=48, power=7):
        return [(p[0], y, p[1]) for p in rounded(2 * (width(y) + grow), 2 * (reach(y) + grow), n, power)]
    ys = [.60, .66, .76, .90, 1.06, 1.20]
    m.join(_closed([ring(y) for y in ys], 5))
    m.join(_closed([ring(1.18, -.02), ring(1.92, -.02)], 3))
    m.join(_closed([ring(1.88), ring(1.98)], 0))
    m.join(out(prism([(p[0], p[2]) for p in ring(.62)], .03)), (0, .61, 0), (90, 0, 0), slot=1)
    for y, r in ((.62, .028), (1.2, .03), (1.90, .022), (1.99, .042)):
        loop = ring(y, .01, 64)
        m.join(tube(loop, r, 7, closed=True), slot=1)
    for e in (-1, 1):
        for z in (-.8, -.36, .36, .8):
            path = [(e * (width(y) + .012), y, z * reach(y) / .86) for y in (1.2, 1.4, 1.6, 1.75, 1.9)]
            m.join(tube(path, .033, 8), slot=1)
        for z0, z1 in ((-.8, -.36), (-.36, .36), (.36, .8)):
            for u in (0, 1):
                corner_, inward = (z0, 1) if u == 0 else (z1, -1)
                arc = [(e * (width(1.86) + .008), 1.9 - .16 * (1 - cos(t)), (corner_ + inward * .16 * (1 - sin(t))) * 1.05) for t in (pi / 2 * k / 5 for k in range(6))]
                m.join(tube(arc, .013, 5), slot=1)
        # Door panel, handle, scrolls
        for z in (-.36, .36): m.join(tube([(e * (width(y) + .008), y, z * reach(y) / .86) for y in (.7, .85, 1.0, 1.2)], .013, 5), slot=1)
        m.join(sphere(.028, 12, 8), (e * (width(1.1) + .035), 1.1, .27), slot=1)
        shield = [(.13 * cos(a) * (1 + .12 * cos(3 * a)), .15 * sin(a)) for a in (tau * k / 24 for k in range(24))]
        m.join(out(prism(shield, .02)), (e * (width(.95) + .01), .94, 0), (0, 90, 0), slot=1)
        for z, k in ((-.58, 1), (.58, -1)):
            for s_ in (1, -1):
                scroll = [(e * (width(.95) + .012), .95 + s_ * (.015 + .1 * t) * sin(t * 7), z + k * (.02 + .11 * t) * cos(t * 7)) for t in (i / 18 for i in range(19))]
                m.join(tube(scroll, [.013 - .006 * i / 18 for i in range(19)], 5), slot=1)
        for a, b in ((.5, .74), (-.74, -.5)):
            m.join(sheet([[(e * (width(1.6) - .008 + .008 * sin(i * 2)), y, lerp(a, b, i / 7)) for i in range(8)] for y in (1.24, 1.88)], 2))
    for e in (-1, 1):
        lamp_ = lantern(.44)
        lamp_.slots = [1 if k == 0 else 4 for k in lamp_.slots]
        m.join(lamp_, (e * .76, 1.32, .92)).join(tube([(e * .62, 1.26, .8), (e * .72, 1.22, .9), (e * .76, 1.32, .92)], .014, 6), slot=1)
    # Domed roof with ribs, corner plumes and a crown
    def dome_ring(t): return [(x * cos(t * pi / 2) ** .55, 2.0 + .34 * sin(t * pi / 2) ** 1.2, z * cos(t * pi / 2) ** .55) for x, _, z in ring(1.98, .02)]
    m.join(_closed([dome_ring(i / 10 * .97) for i in range(11)], 0))
    for k in range(0, 48, 6): m.join(tube([dome_ring(i / 10 * .97)[k] for i in range(11)], .017, 6), slot=1)
    crown = lathe([(0, 0), (.17, 0), (.18, .03), (.15, .05), (.155, .12), (0, .12)], 24, crease=50)
    m.join(crown, (0, 2.33, 0), slot=1)
    for i in range(8):
        a = tau * i / 8
        m.join(tube([(.15 * cos(a), 2.44, .15 * sin(a)), (.19 * cos(a), 2.54, .19 * sin(a)), (.11 * cos(a), 2.64, .11 * sin(a)), (0, 2.66, 0)], .012, 5), slot=1)
    m.join(sphere(.045, 12, 8), (0, 2.7, 0), slot=1)
    for x, z in ((1, 1), (-1, 1), (1, -1), (-1, -1)):
        m.join(lathe([(0, 0), (.05, 0), (.025, .04), (.055, .1), (.05, .15), (.02, .2), (.03, .24), (0, .3)], 14, crease=180), (x * .55, 2.0, z * .86), slot=1)
    # Undercarriage: curved perch, springs, straps, axles, footboard and driver's seat
    for e in (-1, 1):
        m.join(tube([(e * .3, .62, -1.42), (e * .32, .47, -.9), (e * .32, .42, 0), (e * .32, .5, .9), (e * .3, .74, 1.45)], .038, 9), slot=1)
        for z, k in ((-1.4, -1), (1.36, 1)):
            curl = [(e * .5, .62, z), (e * .5, .95, z + k * .16), (e * .5, 1.22, z + k * .06), (e * .5, 1.27, z - k * .12), (e * .5, 1.16, z - k * .2), (e * .5, 1.1, z - k * .12)]
            m.join(tube(curl, [.045, .042, .036, .03, .024, .016], 8), slot=1)
            m.join(tube([(e * .5, 1.24, z - k * .02), (e * .46, .78, z - k * .55), (e * .42, .64, z - k * .82)], .016, 6), slot=2)
    m.join(tube([(-.78, .62, -1.38), (.78, .62, -1.38)], .04, 10), slot=1).join(tube([(-.78, .5, 1.42), (.78, .5, 1.42)], .036, 10), slot=1)
    m.join(tube([(-.5, .62, 1.38), (.5, .62, 1.38)], .05, 8), slot=1).join(tube([(0, .5, 1.42), (0, .74, 1.42)], .06, 10), slot=1)
    m.join(box(.96, .1, .5, .03, 2), (0, 1.2, 1.3), slot=0).join(box(.92, .14, .46, .05, 3), (0, 1.3, 1.29), slot=2)
    m.join(tube([(-.49, 1.2, 1.56), (.49, 1.2, 1.56)], .025, 7), slot=1).join(box(.9, .035, .42, .012, 1), (0, .84, 1.72), (-24, 0, 0), slot=1)
    drape_ = [[(lerp(-.5, .5, i / 20), y, 1.56 + .025 * sin(i * 1.9) * (1 - f)) for i in range(21)] for y, f in ((.92, 0), (1.22, 1))]
    m.join(sheet(drape_, 2))
    for e in (-1, 1): m.join(tube([(e * .4, 1.22, 1.5), (e * .42, 1.0, 1.72), (e * .42, .84, 1.86)], .018, 6), slot=1)
    m.join(tube([(0, .52, 1.45), (0, .5, 2.3), (0, .58, 3.1)], [.045, .038, .026], 9), slot=1).join(bar((-.5, .52, 2.25), (.5, .52, 2.25), .045), slot=1)
    for e in (-1, 1): m.join(box(.3, .03, .2, .01, 1), (e * .72, .46, 0), slot=1).join(tube([(e * .72, .47, 0), (e * .52, .66, 0)], .014, 6), slot=1)
    return m


def _closed(rows, slot):
    m = Mesh()
    m.grid(rows, True, slot, True)
    return out(m)


def soft_box(w, h, d, round_=.09):
    """A hand-plastered block with thick soft edges."""
    return box(w, h, d, round_, 3)


def arched(w, h, n=14):
    r = w / 2
    return [(r, 0)] + [(r * cos(pi * i / n), h - r + r * sin(pi * i / n)) for i in range(n + 1)] + [(-r, 0)]


def arch_window(w=.8, h=1.35, depth=.12):
    """Slots: 0 plaster, 1 blue frame, 2 glass."""
    m = Mesh()
    grow = lambda g: [(x * (w / 2 + g) / (w / 2), y * (h + g) / h) for x, y in arched(w, h)]
    m.join(prism(grow(.11), depth, hole=arched(w, h)), (0, 0, depth / 2), slot=0)
    m.join(prism(arched(w, h), .07, hole=[(x * .84, .06 + y * .9) for x, y in arched(w, h)]), (0, 0, .05), slot=1)
    m.join(prism(arched(w * .9, h * .96), .01), (0, 0.02, .02), slot=2)
    for y in (.28, .56): m.join(box(w * .86, .03, .04), (0, h * y, .04), slot=1)
    m.join(box(.035, h * .94, .04), (0, .03, .04), slot=1).join(box(w + .36, .07, .2, .02, 1), (0, -.07, .1), slot=0)
    return m


def blue_door(w=1.15, h=2.35):
    """A double door of boards under an arch. Slots: 0 plaster, 1 blue, 2 lit fanlight, 3 iron."""
    m, spring = Mesh(), h - w / 2
    grow = lambda g: [(x * (w / 2 + g) / (w / 2), y * (h + g) / h) for x, y in arched(w, h)]
    m.join(prism(grow(.16), .16, hole=arched(w, h)), (0, 0, .08), slot=0).join(prism(arched(w, h), .01), (0, 0, .025), slot=2)
    for e in (-1, 1):
        for i in range(4): m.join(box(w / 8 - .012, spring - .05, .045), (e * (i + .5) * w / 8, .02, .055), slot=1)
        for y in (.12, spring * .5, spring - .22): m.join(box(w / 2 - .04, .11, .03), (e * w / 4, y, .09), slot=1)
        m.join(torus(.05, .011, 14, 6), (e * .07, 1.08, .115), (90, 0, 0), slot=3)
        for y in (.17, spring - .17): m.join(box(w * .36, .035, .012), (e * w * .29, y, .108), slot=3)
    m.join(box(w, .07, .06), (0, spring - .03, .05), slot=1)
    for i in range(1, 6): m.join(bar((0, spring, .05), (w / 2 * cos(pi * i / 6), spring + w / 2 * sin(pi * i / 6), .05), .025), slot=1)
    return m


def bell_arch():
    """Slots: 0 plaster, 1 bronze, 2 blue."""
    m = Mesh()
    m.join(soft_box(1.7, .5, .55, .07)).join(arch(.62, 1.25, .34, .42, 20), (0, .45, 0)).join(soft_box(1.5, .14, .56, .05), (0, 2.0, 0)).join(arch(.36, .5, .16, .36, 16), (0, 2.1, 0)).join(box(.05, .5, .05), (0, 2.75, 0), slot=2).join(box(.3, .05, .05), (0, 3.02, 0), slot=2)
    bell = lathe([(0, .3), (.05, .3), (.09, .25), (.11, .12), (.17, .0), (.15, 0), (.09, .11), (0, .2)][::-1], 24, crease=180)
    m.join(bell, (0, 1.05, 0), slot=1).join(tube([(-.33, 1.4, 0), (.33, 1.4, 0)], .025, 8), slot=2).join(bell, (0, 2.22, 0), scale=.6, slot=1)
    return m


def cupola(r=1.7, tiles=False):
    """A drum and dome. Slots: 0 plaster, 1 dome, 2 gold."""
    m = Mesh()
    m.join(lathe([(r * 1.06, 0), (r * 1.06, .12), (r, .16), (r, .74), (r * 1.09, .8), (r * 1.09, .92), (r * 1.0, .95), (0, .95)], 56, crease=30), slot=0)
    m.join(dome(r * .99, r * .93, 64, 16), (0, .93, 0), slot=1)
    if tiles:
        for k in range(24):
            a = tau * k / 24
            m.join(tube([((r * 1.0) * cos(t) * cos(a), .94 + r * .94 * sin(t), r * 1.0 * cos(t) * sin(a)) for t in (pi / 2 * i / 8 * .94 for i in range(9))], [.05 * cos(pi / 2 * i / 8 * .92) + .012 for i in range(9)], 5), slot=1)
    top = .93 + r * .93
    m.join(lathe([(0, 0), (.2, 0), (.2, .07), (.12, .12), (.1, .28), (.15, .32), (.13, .4), (0, .52)], 24, crease=50), (0, top - .04, 0), slot=0)
    return m.join(box(.045, .52, .045), (0, top + .44, 0), slot=2).join(box(.3, .045, .045), (0, top + .74, 0), slot=2)


def blossom(radius=.9, seed=2, count=900):
    """A mound of bougainvillea. Slots: 0 twigs, 1 leaves, 2 and 3 flowers."""
    return bush(radius, seed, count, .1, .75, 3)


def build(s):
    s.base(drop=OLD, change={
        "AegeanSunsetSea": dict(baseColor=[.012, .13, .30, 1], metallic=0.0, roughness=.3, clearcoat=0.0, ior=1.2, surfacePattern="none"),
        "SantoriniCobbleTerrace": dict(baseColor=[.40, .34, .29, 1], roughness=.62, surfacePattern="none"),
        "CycladicWhiteStucco": dict(baseColor=[.80, .78, .74, 1], roughness=.88),
        "AegeanCobaltDome": dict(baseColor=[.015, .085, .36, 1], roughness=.28, clearcoat=.5),
        "TuscanTerracottaTiles": dict(baseColor=[.50, .17, .075, 1], roughness=.75, patternScale=3.0),
        "VillaWarmWindowGlow": dict(baseColor=[.95, .62, .28, 1], roughness=.2, emissive=[1.5, .78, .25]),
        "RoyalCrimsonCoach": dict(baseColor=[.36, .012, .03, 1], metallic=0.0, patternScale=4.5),
        "Versailles24kGold": dict(baseColor=[.92, .64, .22, 1], roughness=.24, surfacePattern="none"),
        "OliveTrunk": dict(baseColor=[.20, .15, .10, 1]),
        "MediterraneanCypress": dict(baseColor=[.13, .19, .08, 1], roughness=.6, subsurface=0.0, doubleSided=True),
        "AegeanGoldenSun": dict(position=[20, 11, 6], target=[-2, 1.5, -2], intensity=6.0),
        "CoachLanternWarmth": dict(position=[2.0, 2.0, 3.4], intensity=4.0),
        "AegeanSkyFill": dict(intensity=7.0)})
    s.material("StoneWarm", (.46, .38, .30), .66)
    s.material("StoneDark", (.32, .28, .25), .6)
    s.material("OliveSilver", (.27, .33, .22), .55, doubleSided=True)
    s.material("ShutterBlue", (.02, .12, .40), .5)
    s.material("IronBlack", (.03, .03, .035), .45, .8)
    s.material("BellBronze", (.45, .28, .12), .35, .9)
    s.material("LeafGreen", (.07, .19, .04), .6, doubleSided=True)
    s.material("BougainPink", (.68, .035, .22), .6, doubleSided=True)
    s.material("BougainMagenta", (.50, .02, .24), .6, doubleSided=True)
    s.material("GeraniumRed", (.66, .03, .03), .6, doubleSided=True)
    s.material("PottingSoil", (.07, .045, .03), .95)
    s.material("CoachLacquer", (.30, .008, .022), .14, clearcoat=1.0, clearcoatRoughness=.04)
    s.material("PotClay", (.44, .17, .085), .85)
    s.material("CoachVelvet", (.30, .012, .03), .9, doubleSided=True)
    s.material("CoachGlass", (.04, .035, .04), .05)
    s.material("CalderaRock", (.20, .085, .055), .95)
    s.material("CalderaScrub", (.17, .11, .06), .95)
    s.material("WetRock", (.07, .05, .04), .4)
    s.material("FarIsles", (.20, .14, .16), .95)
    white, cobalt, clay, glow, gold = "CycladicWhiteStucco", "AegeanCobaltDome", "TuscanTerracottaTiles", "VillaWarmWindowGlow", "Versailles24kGold"
    stock = Stock(s)
    stock.add("ArchWindow", arch_window, [white, "ShutterBlue", glow])
    stock.add("BlueDoor", blue_door, [white, "ShutterBlue", glow, "IronBlack"])
    stock.add("BlueShutters", lambda: shutters(.95, 1.25, 11), "ShutterBlue")

    # Terrace
    s.mesh("CliffsideTerraceDeck", box(24, 2.4, 17), white, (0, -2.42, .5))
    stock.add("Flagstones", flagstones, ["SantoriniCobbleTerrace", "StoneWarm", "StoneDark"])
    for i in range(8):
        for j in range(6): stock.put("Flagstones", (-10.5 + i * 3, 0, 7.5 - j * 3))
    for x, z, w, yaw in ((4.4, -7.75, 6.4, 0), (10.4, -7.75, 5.6, 0), (11.8, -.5, 15, 90)):
        s.mesh(f"CoastalParapetWall{round(x)}", soft_box(w, .86, .42, .12), white, (x, -.03, z), (0, yaw, 0))

    # The cobalt villa: soft white blocks, dome, bell arch, outside stair
    at, yaw = (-4.5, 0, -4.4), 16
    def villa(x, y, z): return turned((x, y, z), yaw, at)
    body = Mesh()
    body.join(soft_box(7.4, 3.35, 5.2)).join(soft_box(7.7, .5, 5.5, .16), (0, 3.15, 0)).join(soft_box(4.3, 1.0, 4.1), (-.75, 3.4, -.3))
    body.join(soft_box(2.6, 2.5, 4.0), (4.7, 0, -.4)).join(soft_box(2.8, .36, 4.2, .13), (4.7, 2.36, -.4))
    for i in range(9): body.join(box(1.0, .29 * (i + 1), .36, .03, 2), (4.72, 0, 3.9 - i * .34))
    body.join(soft_box(.26, .55, 1.0), (5.3, 2.5, 1.2))
    for x in (-3.75, -1.25, 1.25, 3.75): body.join(soft_box(.42, 2.85, .5, .1), (x, 0, 4.0))
    for x in (-2.5, 0, 2.5): body.join(arch(2.02, 2.42, .42, .42, 24), (x, .02, 4.0))
    body.join(soft_box(8.2, .34, 1.9, .1), (0, 2.75, 3.35))
    body.join(box(9.2, .14, 2.6, .04, 2), (0, 0, 3.7)).join(box(3.4, .14, .5, .04, 2), (0, 0, 5.2))
    body.join(soft_box(.55, .8, .55, .08), (-3.0, 3.6, -1.6)).join(soft_box(.7, .1, .7, .04), (-3.0, 4.4, -1.6))
    s.mesh("SantoriniCobaltVilla", body, white, at, (0, yaw, 0))
    s.modifier("SantoriniCobaltVilla", "displace", strength=.012, noiseScale=1.6, octaves=3, seed=3)
    s.mesh("VillaDome", cupola(1.75), [white, cobalt, gold], villa(-.75, 4.36, -.3), (0, yaw, 0))
    for p, a in around(10, 1.72): stock.put("ArchWindow", villa(*add(p, (-.75, 4.57, -.3))), yaw + a, (.4, .33, .5))
    s.mesh("VillaBellArch", bell_arch(), [white, "BellBronze", "ShutterBlue"], villa(2.75, 3.55, 1.6), (0, yaw, 0))
    stock.put("BlueDoor", villa(0, .14, 2.6), yaw)
    for x in (-2.45, 2.45):
        stock.put("ArchWindow", villa(x, .95, 2.6), yaw)
    stock.put("BlueDoor", villa(4.0, .0, 1.6), yaw, .85)
    s.mesh("RoofRail", railing(2.3, .75, .25, 2.3, .012, .02), "ShutterBlue", villa(4.7, 2.72, 1.5), (0, yaw, 0))

    # The terracotta pavilion
    at2, yaw2 = (9.6, 0, -5.6), -34
    pavilion = Mesh().join(soft_box(4.4, 2.75, 3.6)).join(soft_box(4.7, .4, 3.9, .14), (0, 2.6, 0)).join(box(2.0, .16, .8, .04, 2), (0, 0, 2.0))
    s.mesh("AmalfiTerracottaPavilion", pavilion, white, at2, (0, yaw2, 0))
    s.modifier("AmalfiTerracottaPavilion", "displace", strength=.012, noiseScale=1.6, octaves=3, seed=5)
    s.mesh("PavilionDome", cupola(1.45, True), [white, clay, gold], turned((0, 2.95, 0), yaw2, at2), (0, yaw2, 0))
    for p, a in around(10, 1.42): stock.put("ArchWindow", turned(add(p, (0, 3.16, 0)), yaw2, at2), yaw2 + a, (.36, .33, .5))
    stock.put("BlueDoor", turned((0, .16, 1.8), yaw2, at2), yaw2, .88)
    for x in (-1.45, 1.45): stock.put("ArchWindow", turned((x, .95, 1.8), yaw2, at2), yaw2, .9)
    stock.put("ArchWindow", turned((-2.2, .95, 0), yaw2, at2), yaw2 - 90, .9)

    # The coach
    here, turn_ = (3.0, .0, 1.7), -58
    s.mesh("RoyalBaroqueCoach", coach(), ["RoyalCrimsonCoach", gold, "CoachVelvet", "CoachGlass", glow, "CoachLacquer"], here, (0, turn_, 0))
    stock.add("CoachWheel", wheel, [gold, "RoyalCrimsonCoach", "IronBlack"])
    for e in (-1, 1):
        stock.put("CoachWheel", turned((e * .8, .63, -1.38), turn_, here), turn_ + 90 * e, 1.0)
        stock.put("CoachWheel", turned((e * .78, .5, 1.42), turn_, here), turn_ + 90 * e, .79)

    # Pots, blossom and olive trees
    stock.add("TerracottaUrn", lambda: pot(.75, .36), ["PotClay", "PottingSoil"])
    stock.add("UrnFlowers", lambda: bush(.42, 3, 560, .085, .75, 3), ["OliveTrunk", "LeafGreen", "LeafGreen", "GeraniumRed"])
    for x, z, k in ((-4.9, 2.6, 1.25), (-1.95, 1.75, .95), (.9, 1.2, .8), (3.4, -6.9, 1.0), (7.4, -2.2, 1.15), (-6.6, 3.2, .8)):
        stock.put("TerracottaUrn", (x, 0, z), 0, k)
        stock.put("UrnFlowers", (x, .62 * k, z), x * 77, k)
    stock.add("Bougainvillea", lambda: blossom(.95, 2, 1100), ["OliveTrunk", "LeafGreen", "BougainPink", "BougainMagenta"])
    for p, k, turn2 in ((villa(-3.95, 2.35, 4.1), 1.0, 0), (villa(-3.6, 2.85, 3.7), .85, 90), (villa(-4.1, 1.5, 4.15), .7, 200), (villa(-2.7, 2.95, 3.9), .65, 40), (villa(6.1, 1.95, 1.2), .75, 130), (villa(6.15, 1.1, 1.3), .6, 20)):
        stock.put("Bougainvillea", p, turn2, k)
    s.mesh("BougainvilleaStem", tube([villa(-4.15, 0, 4.4), villa(-4.2, .7, 4.38), villa(-4.05, 1.5, 4.36), villa(-3.95, 2.5, 4.2)], [.05, .04, .035, .02], 8), "OliveTrunk")
    stock.add("AegeanOliveTree", lambda: trim(tree(4.0, 21, 2300, .15, .46, .55, .16, 0, .8), .016), ["OliveTrunk", "MediterraneanCypress", "OliveSilver"])
    stock.put("AegeanOliveTree", (-9.4, 0, .8), 30, .95)
    stock.put("AegeanOliveTree", (5.5, 0, -6.6), 200, .52)

    # Caldera: sea, cliffs and a white village on the rim
    sea(s, "AegeanSeaPlane", "AegeanSunsetSea", (.85, 12), 20, spread=80, near=14, far=2400, rows=40, columns=28, wave=.7, size=6.0, calm=900, chop=.1, level=-26)
    rim = lambda x, z: 27 * smoothstep(1.0, .55, abs(z) / 24 + .16 * noise(x * .06, z * .08, 0, 3)) * smoothstep(1.0, .8, abs(x) / 70) * (.86 + .22 * ridged(x * .05, z * .07, 0, 4, 3)) - 1
    s.mesh("CalderaCliffs", heightfield(140, 50, rim, 72, 30, lambda x, y, z, steep: 1 if steep < .35 else 0), ["CalderaRock", "CalderaScrub"], (150, -26, -830), (0, -14, 0), (5, 1.9, 3))
    s.modifier("CalderaCliffs", "subdivide", levels=1)
    s.modifier("CalderaCliffs", "displace", strength=.8, noiseScale=.3, octaves=6, seed=4)
    stock.add("VillageCube", lambda: Mesh().join(box(3, 2.6, 3, .18, 2)).join(box(.8, 1.5, .06), (.5, 0, 1.5), slot=1).join(box(.6, .7, .06), (-.8, 1.1, 1.5), slot=2), [white, "ShutterBlue", glow])
    stock.add("VillageDome", lambda: Mesh().join(box(3.4, 2.4, 3.4, .18, 2), slot=0).join(lathe([(1.5, 2.3), (1.5, 3.0), (0, 3.0)], 24), slot=0).join(dome(1.5, 1.4, 28, 8), (0, 3.0, 0), slot=1), [white, cobalt])
    rng = random.Random(12)
    for i in range(150):
        x, z = rng.uniform(-60, 60), rng.uniform(-3, 13)
        y = rim(x, z)
        if y < 14: continue
        stock.put("VillageDome" if i % 9 == 0 else "VillageCube", turned((x * 5, y * 1.9 - 1.5, z * 3), -14, (150, -26, -830)), -14 + rng.choice((-90, 0, 0, 12)), rng.uniform(2.6, 4.2))
    s.mesh("FarIsles", mountain(260, 60, 26, 6, 22), ["FarIsles"] * 3, (-340, -27, -1300))

    s.tool("environment_set", preset="sunset", exposureStops=-.2, ambientIntensity=.45, hdriRotationDegrees=-40.0, hdriBackgroundBlur=0.0, hdriVisibleInBackground=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="goldenHour", anamorphicGlare=.06, vignetteIntensity=.16, bloomIntensity=.25)
    s.tool("configure_atmosphere", fogDensity=.00035, fogColor=[.62, .46, .46], fogHeightFalloff=.01, fogBaseHeight=0.0, fogStartDistance=200.0, fogMaxOpacity=.3)
    s.camera = "SantoriniHeroCam"
