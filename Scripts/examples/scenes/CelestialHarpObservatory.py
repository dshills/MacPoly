"""A gilded concert harp on a marble terrace beside a lake, with a copper observatory under a nebula."""
from scenes.parts_landmark import *


def acanthus(height=.2, width=.12, curl=.09, slot=0):
    """A curling leaf that rises from the origin and bends toward +Z."""
    m, rows = Mesh(), []
    for j in range(6):
        t = j / 5
        w = width * (.55 + .5 * sin(pi * min(1, t * 1.15)) + .10 * (j % 2)) * (1 if t < .8 else 1.9 - t * 1.4) * .5
        y, z = height * (t - .28 * max(0, t - .7) ** 1.2 * 3.2), curl * t ** 2.4
        rows.append([(w * u, y - abs(u) * .015, z - .22 * w * u * u + (.012 if u == 0 else 0)) for u in (-1, -.5, 0, .5, 1)])
    m.grid(rows, slot=slot)
    return m


def harp():
    """A concert harp, 1.85 m high, in the XY plane with its column at x = 0 and its strings facing +Z.
    Slots: 0 gold, 1 dark wood, 2 spruce, 3 gut strings, 4 red strings, 5 black strings, 6 steel."""
    m = Mesh()
    # Base with paws and pedals.
    outline = [(-.13, -.12), (-.05, -.19), (.12, -.23), (.34, -.24), (.45, -.2), (.45, .2), (.34, .24), (.12, .23), (-.05, .19), (-.13, .12)]
    loop = curve(outline + outline[:1], 4)[:-1][::-1]
    def slab(y, grow): return [(.17 + (x - .17) * grow, y, z * grow) for x, z in loop]
    for rows, slot in ((((.05, .93), (.06, 1.0), (.085, 1.02), (.1, .99)), 0), (((.1, .95), (.2, .93)), 1), (((.2, .95), (.215, 1.0), (.235, 1.01), (.255, .95), (.265, .8)), 0)):
        m.grid([slab(y, g) for y, g in rows], True, slot)
    m.face([m.point(p) for p in slab(.265, .8)], 0)
    for x, z in ((-.06, .13), (-.06, -.13), (.38, .19), (.38, -.19)):
        m.join(sphere(.05, 12, 8), (x, .036, z), (0, 0, 0), (1.25, .72, 1.0))
        for k in (-1, 0, 1): m.join(sphere(.019, 8, 5), (x + (.055 if x > 0 else -.055), .018, z + .026 * k), scale=(1.4, .9, 1))
    for k in range(7):
        z = -.15 + .05 * k
        m.join(tube(curve([(.42, .13, z), (.5, .125, z * 1.05), (.56, .1, z * 1.1), (.61, .1, z * 1.1)], 3), .008, 6), slot=0)
        m.join(box(.055, .014, .032, .005, 1), (.6, .1, z * 1.1), slot=0)
    # Fluted column with a carved foot and a crowned capital.
    rows = []
    for j in range(8):
        t = (0, .03, .06, .35, .65, .94, .97, 1)[j]
        r, soft = .036 - .006 * t, smoothstep(0, .06, t) * smoothstep(1, .94, t)
        rows.append([(r * (1 - .17 * soft * abs(sin(6 * a))) * cos(a), lerp(.42, 1.52, t), r * (1 - .17 * soft * abs(sin(6 * a))) * sin(a)) for a in (tau * k / 60 for k in range(60))])
    m.grid(rows, True, 0, True, flip=True)
    m.join(lathe([(.078, .26), (.08, .275), (.062, .29), (.07, .31), (.052, .33), (.046, .38), (.056, .4), (.056, .415), (.036, .43)], 28))
    m.join(lathe([(.03, 1.51), (.044, 1.52), (.044, 1.535), (.034, 1.55), (.036, 1.62), (.052, 1.69), (.072, 1.735), (.076, 1.75), (.07, 1.76), (.06, 1.765), (.066, 1.79), (.05, 1.81), (.03, 1.825), (.022, 1.83), (.03, 1.845), (.02, 1.865), (0, 1.87)], 28))
    for ring, (y, r, n, h) in enumerate(((.275, .056, 8, .13), (1.545, .034, 8, .1), (1.6, .038, 8, .12))):
        for (x, _, z), turn in around(n, r, ring * .39): m.join(acanthus(h, .05, .035), (x, y, z), (0, turn, 0))
    for (x, _, z), turn in around(10, .066): m.join(sphere(.011, 6, 4), (x, 1.80, z))
    # Sound box, its board and carved scrolls.
    a, b = (.075, .27, 0), (.80, 1.36, 0)
    d = unit(sub(b, a))
    n = (-d[1], d[0], 0)
    def along(t): return mix(a, b, t)
    back = []
    for i in range(17):
        t = i / 16
        half, deep = lerp(.205, .05, t ** .9), lerp(.21, .075, t)
        back.append([add(along(t), add(mul(n, -deep * sin(pi * k / 14) ** .8), (0, 0, half * cos(pi * k / 14)))) for k in range(15)])
    m.grid(back, slot=1)
    m.face([m.point(p) for p in back[-1]], 1)
    m.face([m.point(p) for p in back[0][::-1]], 1)
    for t0, t1 in ((i / 8, (i + 1) / 8) for i in range(8)):
        h0, h1 = lerp(.205, .05, t0 ** .9), lerp(.205, .05, t1 ** .9)
        quad(m, [add(along(t0), (0, 0, h0)), add(along(t1), (0, 0, h1)), add(along(t1), (0, 0, -h1)), add(along(t0), (0, 0, -h0))], 2)
    for sz in (-1, 1):
        m.join(tube([add(along(i / 16), (0, 0, sz * lerp(.205, .05, (i / 16) ** .9))) for i in range(17)], .008, 6))
        m.join(tube([add(along(.03 + .94 * i / 16), add(mul(n, .002), (0, 0, sz * (lerp(.205, .05, (.03 + .94 * i / 16) ** .9) - .022)))) for i in range(17)], .002, 4))
        for k in range(7):
            t0 = .07 + .115 * k
            reach = lerp(.205, .05, t0 ** .9) * .6
            path = []
            for i in range(15):
                u = i / 14
                q = 1.5 * pi * u
                path.append(add(along(t0 + .055 * u + .018 * sin(2 * q) * u), add(mul(n, .003), (0, 0, sz * (.028 + reach * u * (1 - .35 * u) + .012 * cos(2 * q) * u)))))
            m.join(tube(path, [.0042 * (1 - .6 * i / 14) for i in range(15)], 3))
            bead(path[-1], .008, 0, m)
    rib = [add(along(t), mul(n, .004)) for t in (.03, .98)]
    strut(m, *rib, .022, 1, .012)
    for t in (.2, .4, .6, .78):
        deep, half = lerp(.21, .075, t), .3
        m.join(torus(.055 - .02 * t, .006, 18, 4), add(along(t), mul(n, -deep - .001)), (0, 0, atan2(d[1], d[0]) * 180 / pi), (1.6, 1, 1))
        m.join(cylinder(.055 - .02 * t, .004, 24), add(along(t), mul(n, -deep - .002)), (0, 0, atan2(d[1], d[0]) * 180 / pi), (1.6, 1, 1), slot=5)
    # Neck with its brass plate, pins and strings.
    neck = curve([(.86, 1.30, 0), (.84, 1.40, 0), (.76, 1.46, 0), (.65, 1.45, 0), (.53, 1.39, 0), (.41, 1.37, 0), (.29, 1.42, 0), (.18, 1.54, 0), (.09, 1.67, 0), (.0, 1.735, 0)], 5)
    sections = []
    for i, p in enumerate(neck):
        t = unit(sub(neck[min(i + 1, len(neck) - 1)], neck[max(0, i - 1)]))
        up, size = (t[1], -t[0], 0), .048 + .012 * abs(i / len(neck) - .5)
        sections.append([add(p, add(mul(up, size * (abs(cos(q)) ** .7) * (1 if cos(q) > 0 else -1)), (0, 0, .03 * (abs(sin(q)) ** .55) * (1 if sin(q) > 0 else -1)))) for q in (tau * k / 14 for k in range(14))])
    lofted(m, sections)
    for lift, w in ((.036, .004), (-.036, .004)):
        line = []
        for i, p in enumerate(neck[3:-2], 3):
            t = unit(sub(neck[i + 1], neck[i - 1]))
            line.append(add(p, (t[1] * lift, -t[0] * lift, .03)))
        m.join(tube(line, w, 5))
    m.join(sphere(.062, 24, 14), (.86, 1.33, 0), scale=(.9, 1.15, .7))
    for k in range(3): m.join(acanthus(.13, .075, .04), (.875, 1.27, 0), (0, 90, (k - 1) * 28 - 10))
    def under(x):
        for p, q in zip(neck, neck[1:]):
            if min(p[0], q[0]) <= x <= max(p[0], q[0]) and p[1] > 1.36: return lerp(p[1], q[1], (x - p[0]) / (q[0] - p[0] or 1))
        return 1.4
    strings = 45
    for k in range(strings):
        t = .045 + .90 * k / (strings - 1)
        foot = add(along(t), mul(n, .008))
        x = foot[0] - .012
        y = under(x)
        head = (x, y + .012, .043)
        r = lerp(.0019, .0009, k / strings)
        note = k % 7
        m.join(tube([foot, (x, y - .05, .036), head], r, 4, 4 if note == 0 else 5 if note == 3 else 3, caps=False))
        m.join(lathe([(.0055, 0), (.0055, .013), (0, .013)], 6, 6), (x, y + .012, .03), (90, 0, 0))
        m.join(lathe([(.007, 0), (.007, .005), (0, .005)], 6, 6), (x, y - .022, .03), (90, 0, 0))
        m.join(box(.004, .03, .012), (x, y + .012, -.05), slot=6)
    return m


def tiffany():
    """A leaded lamp, 0.8 m high. Slots: 0 bronze, 1 to 5 coloured glass, 6 bulb."""
    m, rng = Mesh(), random.Random(7)
    m.join(lathe([(0, 0), (.145, 0), (.15, .012), (.135, .025), (.09, .045), (.045, .075), (.03, .11), (.036, .16), (.027, .2), (.02, .3), (.024, .42), (.034, .46), (.018, .49), (.012, .62), (.012, .76), (.03, .765), (.036, .78), (.018, .8), (.022, .82), (.006, .85), (0, .86)], 24))
    for (x, _, z), turn in around(8, .07): m.join(acanthus(.12, .06, -.03), (x * 1.5, .03, z * 1.5), (-40, turn + 180, 0))
    def at(i, k, out=0.0):
        t = i / 8
        r = .055 + .30 * sin(t * 1.42) ** .85 + out
        y = .765 - .25 * (1 - cos(t * 1.42)) ** .92 + out
        return (r * cos(tau * k / 32), y + (.012 * abs(sin(pi * k / 4)) if i == 8 else 0) - (.016 if i == 8 else 0), r * sin(tau * k / 32))
    for i in range(8):
        for k in range(32):
            petal = (k % 8 in (3, 4) and i in (4, 5, 6)) or (k % 8 in (2, 5) and i == 5)
            heart = k % 8 in (3, 4) and i == 5
            leaf = i == 7 or (k % 8 in (0, 7) and i in (5, 6))
            slot = 5 if heart else 3 if petal else 4 if leaf else rng.choice((1, 1, 2))
            quad(m, [at(i, k), at(i, k + 1), at(i + 1, k + 1), at(i + 1, k)][::-1], slot, False)
            if i and (k + i) % 2 or i > 3: strut(m, at(i, k), at(i + 1, k), .0035)
    for i in range(1, 9): m.join(tube([at(i, k) for k in range(32)], .0026 if i < 8 else .006, 3, closed=True))
    for x in (-.07, .07):
        m.join(sphere(.03, 14, 8), (x, .66, 0), slot=6)
        m.join(tube([(x * .2, .64, .0), (x, .63, 0)], .008, 6))
        m.join(tube([(x * .6, .63, .05), (x * .6, .47, .05)], .0016, 4)).join(sphere(.007, 8, 5), (x * .6, .465, .05))
    return m


def drum_bay():
    """A twelfth of the observatory wall. Slots: 0 pale stone, 1 rubble, 2 lit glass, 3 bronze."""
    m = Mesh()
    a, r = pi / 12, 3.0
    m.join(lathe([(r + .22, -.6), (r + .22, .25), (r + .1, .36), (r + .02, .38)], 6, sweep=30, crease=20))
    m.join(lathe([(r, .38), (r, 3.0)], 6, 1, sweep=30))
    m.join(lathe([(r, 2.95), (r + .1, 3.0), (r + .1, 3.12), (r + .04, 3.16), (r + .04, 3.4), (r + .24, 3.5), (r + .28, 3.6), (r + .28, 3.68), (r - .3, 3.68)], 6, sweep=30, crease=20))
    m.join(lathe([(r - .02, 3.66), (r - .02, 3.95), (r + .03, 3.97), (r + .03, 4.04), (r - .2, 4.04)], 6, 3, sweep=30, crease=20))
    m.join(box(.42, 2.7, .2, .03, 1), ((r + .04), .32, 0), (0, 90, 0))
    m.join(box(.52, .16, .28, .03, 1), ((r + .05), 2.8, 0), (0, 90, 0))
    x, z = (r + .0) * cos(a), -(r + .0) * sin(a)
    turn = 90 + 15
    m.join(arch(.62, 1.5, .11, .2, 10), (x, .95, z), (0, turn, 0))
    m.join(box(.98, .1, .3, .02, 1), (x, .86, z), (0, turn, 0))
    m.join(box(.62, 1.2, .06), (x, .95, z), (0, turn, 0), slot=2)
    for u in (-.105, .105): m.join(box(.03, 1.42, .05), add((x, .95, z), rotate((u, 0, .045), (0, turn, 0))), (0, turn, 0), slot=3)
    for v in (.4, .8, 1.18): m.join(box(.6, .03, .05), add((x, .95 + v, z), rotate((0, 0, .045), (0, turn, 0))), (0, turn, 0), slot=3)
    for k in range(4):
        b = pi / 6 * (k + .5) / 4
        m.join(lathe([(.035, 3.68), (.05, 3.76), (.022, 3.88), (.03, 3.98)], 6), ((r + .2) * cos(b), 0, -(r + .2) * sin(b)))
    m.join(lathe([(r + .14, 3.98), (r + .26, 3.98), (r + .26, 4.05), (r + .14, 4.05)], 6, 0, sweep=30, crease=20))
    return m


def half_dome(radius=2.92, slit=.52):
    """The right half of a dome with an open slit that faces +Z and rises past the top. Slots: 0 copper, 1 bronze, 2 dark lining."""
    m, r = Mesh(), radius
    start = atan2(slit / r, sqrt(1 - (slit / r) ** 2))
    def at(q, b, size=1.0): return (r * size * sin(q), r * size * cos(q) * sin(b), r * size * cos(q) * cos(b))
    qs = [lerp(start, pi / 2 - .002, i / 12) for i in range(13)]
    bs = [pi * j / 36 for j in range(37)]
    m.grid([[at(q, b) for b in bs] for q in qs], slot=0, flip=True)
    m.grid([[at(q, b, .975) for b in bs[::3]] for q in qs[::2]], slot=2)
    for i in (0, 2, 4, 6, 8, 10): m.join(tube([at(qs[i], b, 1.005) for b in bs[::1 if i < 3 else 2]], .055 if i == 0 else .022, 6 if i == 0 else 4, 1 if i == 0 else 0))
    for j in (6, 12, 18, 24, 30): m.join(tube([at(q, bs[j], 1.004) for q in qs[:-1]], .016, 4, 0))
    shutter = [lerp(start + .03, start + .23, i / 3) for i in range(4)]
    m.grid([[at(q, b, 1.035) for b in bs[2:24]] for q in shutter], slot=0, flip=True)
    for q in (shutter[0], shutter[-1]): m.join(tube([at(q, b, 1.035) for b in bs[2:24]], .028, 5, 1))
    m.grid([[(x, r * sin(b), r * cos(b)) for b in (lerp(1.95, pi, j / 12) for j in range(13))] for x in (0, slit)], slot=0, flip=True)
    return m


def telescope():
    """A long refractor along +Z, balanced at the origin. Slots: 0 brass, 1 dark enamel, 2 lens."""
    m = Mesh()
    m.join(lathe([(0, -1.6), (.07, -1.6), (.07, -1.35), (.12, -1.33), (.12, -1.1), (.17, -1.05), (.19, -.95)], 24))
    m.join(lathe([(.19, -.95), (.2, -.3), (.25, 2.6)], 28, 1))
    for y, r in ((-.95, .2), (-.35, .225), (.35, .235), (1.5, .25), (2.6, .27)): m.join(lathe([(r - .03, y - .05), (r + .02, y - .05), (r + .03, y), (r + .02, y + .05), (r - .03, y + .05)], 28, crease=50))
    m.join(lathe([(.25, 2.6), (.3, 2.66), (.3, 3.3), (.32, 3.31), (.32, 3.38), (.27, 3.38), (.27, 3.2)], 28, crease=25))
    m.join(lathe([(.27, 3.2), (.15, 3.24), (0, 3.25)], 32, 2))
    m.join(lathe([(0, -.6), (.04, -.6), (.04, .7), (.055, .72), (.055, .95), (0, .95)], 18), (.31, 0, 0))
    return m.bend(lambda x, y, z: (x, -z, y))


def build(s):
    s.tool("scene_new", template="empty", name="CelestialHarpObservatory")
    s.material("TerraceCarraraMarble", (.52, .5, .5), .16, clearcoat=.6, clearcoatRoughness=.06, surfacePattern="marble", patternScale=1.2)
    s.material("TerraceDarkMarble", (.05, .065, .1), .14, clearcoat=.6, surfacePattern="marble", patternScale=1.4)
    s.material("CarvedMarble", (.56, .54, .52), .45)
    s.material("InlaidOakHerringbone", (.33, .17, .07), .26, clearcoat=.7, clearcoatRoughness=.08, surfacePattern="herringbone", patternScale=3.4)
    s.material("DarkWalnut", (.13, .055, .022), .24, clearcoat=.8, clearcoatRoughness=.05)
    s.material("GildedHarpGold", (.95, .66, .24), .23, 1.0)
    s.material("ConcertSpruceWood", (.62, .37, .16), .3, clearcoat=.6, surfacePattern="woodGrain", patternScale=6.0)
    s.material("HarpGutStrings", (.86, .76, .56), .35)
    s.material("HarpRedStrings", (.6, .03, .03), .35)
    s.material("HarpBlackStrings", (.015, .015, .02), .3)
    s.material("PinSteel", (.7, .72, .76), .2, 1.0)
    s.material("ObservatoryLimestone", (.5, .45, .37), .75)
    s.material("ObservatoryRubble", (.42, .37, .3), .82, surfacePattern="brick", patternScale=1.7)
    s.material("ScaledCopperDome", (.13, .36, .31), .42, .55, surfacePattern="patinaCopper", patternScale=.9)
    s.material("DomeLining", (.04, .035, .03), .8, doubleSided=True)
    s.material("BrassTelescopeTube", (.9, .64, .24), .2, 1.0)
    s.material("TelescopeEnamel", (.03, .05, .09), .2, clearcoat=.8)
    s.material("LensGlass", (.05, .1, .2), .03, clearcoat=1.0, iridescence=.6)
    s.material("AntiqueLampBronze", (.2, .125, .065), .38, .9)
    for name, c, e in (("TiffanyAmber", (.9, .55, .2), (.62, .3, .07)), ("TiffanyCream", (.95, .8, .55), (.7, .47, .2)), ("TiffanyRose", (.8, .12, .3), (.52, .05, .14)), ("TiffanyGreen", (.1, .45, .2), (.05, .28, .09)), ("TiffanyViolet", (.4, .15, .75), (.22, .06, .5))):
        s.material(name, c, .2, clearcoat=.8, emissive=list(e), doubleSided=True)
    s.material("WarmBulbFlame", (1, .86, .55), .3, emissive=[3.5, 2.1, .8])
    s.material("LitWindow", (1, .72, .4), .5, emissive=[1.7, .95, .36])
    s.material("StarlightMountainPool", (.008, .014, .03), .03, clearcoat=1.0, surfacePattern="waterRipples", patternScale=1.4)
    s.material("CragTurf", (.05, .07, .05), .9)
    s.material("CragRock", (.17, .15, .17), .85)
    s.material("PeakSnow", (.62, .66, .78), .6)
    s.material("Bark", (.1, .07, .05), .9)
    s.material("CypressDark", (.025, .055, .035), .7, doubleSided=True)
    s.material("CypressLight", (.05, .1, .05), .65, doubleSided=True)
    s.material("BenchVelvet", (.10, .02, .14), .8)
    s.material("SheetPaper", (.82, .78, .68), .8, doubleSided=True)
    s.material("StarWhite", (1, 1, 1), 1.0, emissive=[2.2, 2.2, 2.5])

    s.tool("object_add_primitive", kind="plane", name="MountainStarlightLake", size=260.0, translation=[0, -1.3, -70], material="StarlightMountainPool")
    s.mesh("FarPeaks", mountain(110, 34, 15, 8, 38, .7, .9), ["CragTurf", "CragRock", "PeakSnow"], (-44, -1.6, -88))
    s.instance("FarPeaks", "FarPeaks2", (50, -1.6, -98), (0, 180, 0), (1.15, .85, 1))

    # Terrace floor: octagons with dark insets.
    tile, c = Mesh(), .17
    tile.join(prism([(-.5 + c, -.495), (.5 - c, -.495), (.495, -.5 + c), (.495, .5 - c), (.5 - c, .495), (-.5 + c, .495), (-.495, .5 - c), (-.495, -.5 + c)], .3), (0, -.15, 0), (-90, 0, 0))
    tile.join(prism([(-c + .01, 0), (0, -c + .01), (c - .01, 0), (0, c - .01)], .3), (.5, -.15, .5), (-90, 0, 0), slot=1)
    patch = Mesh()
    for x in range(3):
        for z in range(3): patch.join(tile, (x - 1, 0, z - 1))
    s.mesh("MarbleTerraceDeck", patch, ["TerraceCarraraMarble", "TerraceDarkMarble"], (-6, 0, 3.6))
    for x in range(5):
        for z in range(3):
            if x or z: s.instance("MarbleTerraceDeck", f"MarbleTerraceDeck_{x}_{z}", (-6 + 3 * x, 0, 3.6 - 3 * z), (0, 0, 0))
    s.mesh("TerraceFront", box(14.96, 1.1, .5, .05, 1), "ObservatoryRubble", (0, -1.42, -3.7))
    s.mesh("TerraceBalustrade", balustrade(3.0, .92, 9, .24), "CarvedMarble", (-6, -.02, -3.55))
    for k in range(1, 5): s.instance("TerraceBalustrade", f"TerraceBalustrade{k + 1}", (-6 + 3 * k, -.02, -3.55))
    s.mesh("TerraceCol_L", slim_column(4.3, .23), "CarvedMarble", (-4.5, 0, -2.75))
    for name, x, z in (("TerraceCol_R", 4.7, -2.75), ("TerraceCol_L2", -4.5, .2), ("TerraceCol_R2", 4.7, .2)): s.instance("TerraceCol_L", name, (x, 0, z))
    beam = Mesh()
    for y, w, h in ((0, .5, .16), (.16, .56, .14), (.3, .5, .26), (.56, .7, .09), (.65, .82, .1)): beam.join(box(w, h, 3.9 + w, .02, 1), (0, y, 0))
    for k in range(14): beam.join(box(.62, .07, .1), (0, .49, -1.95 + .3 * k))
    s.mesh("TerraceBeam_L", beam, "CarvedMarble", (-4.5, 4.3, -1.27))
    s.instance("TerraceBeam_L", "TerraceBeam_R", (4.7, 4.3, -1.27))

    # The harp on its round stage.
    stage = (-.85, 0, 1.3)
    plinth = Mesh()
    for y, r in ((0, 1.42), (.1, 1.24)):
        plinth.join(lathe([(0, y), (r, y), (r, y + .065), (r + .025, y + .075), (r + .025, y + .092), (r + .01, y + .1), (r - .15, y + .1)], 56, 1))
        plinth.join(torus(r - .13, .006, 56, 3), (0, y + .1, 0), slot=2)
    plinth.join(lathe([(1.13, .2), (0, .2)], 56, 0))
    s.mesh("HarpOakStagePlinth", plinth, ["InlaidOakHerringbone", "DarkWalnut", "GildedHarpGold"], stage)
    s.mesh("CelestialConcertHarp", harp(), ["GildedHarpGold", "DarkWalnut", "ConcertSpruceWood", "HarpGutStrings", "HarpRedStrings", "HarpBlackStrings", "PinSteel"], add(stage, (-.42, .2, .1)), (0, 22, 0), 1.12)
    bench = Mesh()
    bench.join(box(.62, .09, .4, .04, 3), (0, .5, 0), slot=1)
    bench.join(box(.6, .07, .38, .012, 1), (0, .435, 0))
    leg = lathe([(.012, 0), (.02, .02), (.014, .06), (.026, .3), (.018, .34), (.03, .38), (.03, .44)], 14)
    for x in (-.25, .25):
        for z in (-.14, .14): bench.join(leg, (x, 0, z))
    for x in range(5): bench.join(sphere(.012, 8, 5), (-.2 + .1 * x, .594, 0), scale=(1, .5, 1), slot=2)
    s.mesh("HarpistBench", bench, ["DarkWalnut", "BenchVelvet", "GildedHarpGold"], (1.05, 0, 1.3), (0, 14, 0))
    stand = Mesh()
    stand.join(lathe([(.02, .06), (.016, .1), (.012, .7), (.02, .72), (.008, .74), (.007, 1.12)], 14))
    for k in range(3): stand.join(tube(curve([(0, .16, 0), (.12 * cos(k * 2.094), .12, .12 * sin(k * 2.094)), (.24 * cos(k * 2.094), .015, .24 * sin(k * 2.094))], 5), .01, 7))
    desk = Mesh()
    desk.join(box(.5, .012, .05), (0, 0, .02))
    for x in (-.24, 0, .24): strut(desk, (x, 0, 0), (x, .33, 0), .01)
    for y in (0, .16, .33): strut(desk, (-.24, y, 0), (.24, y, 0), .01)
    for sx in (-1, 1): desk.join(tube([(sx * (.24 - .075 * (1 - cos(q))), .33 + .05 * sin(q), 0) for q in (pi * i / 10 for i in range(11))], .006, 5))
    for sx in (-1, 1):
        desk.grid([[(sx * .215 * u, .02 + .29 * v, .012 + .012 * sin(pi * u)) for u in (0, .25, .5, .75, 1)] for v in (0, 1)], slot=1, flip=sx < 0)
        for line in range(5):
            for k in range(5): strut(desk, (sx * .03, .06 + .05 * line + .006 * k, .022), (sx * .19, .06 + .05 * line + .006 * k, .022), .0009, 2)
            for q in range(7): bead((sx * (.045 + .021 * q), .062 + .05 * line + .006 * ((q * 3 + line) % 4), .023), .0036, 2, desk)
    stand.join(desk, (0, 1.05, .03), (-22, 0, 0))
    s.mesh("MusicStand", stand, ["AntiqueLampBronze", "SheetPaper", "HarpBlackStrings"], (.05, 0, -.75), (0, -14, 0))

    drum = lathe([(0, 0), (.28, 0), (.28, .06), (.24, .09), (.25, .12), (.2, .16), (.18, .22), (.17, .68), (.2, .72), (.19, .75), (.26, .8), (.27, .86), (0, .86)], 40)
    for (x, _, z), turned in around(10, .172): drum.join(box(.05, .4, .02, .008, 1), (x, .25, z), (0, turned, 0))
    s.mesh("LampPedestal", drum, "CarvedMarble", (-2.4, 0, .2))
    s.mesh("TerraceTiffanyLamp", tiffany(), ["AntiqueLampBronze", "TiffanyAmber", "TiffanyCream", "TiffanyRose", "TiffanyGreen", "TiffanyViolet", "WarmBulbFlame"], (-2.4, .86, .2))
    urn = lathe([(0, 0), (.2, 0), (.2, .06), (.1, .1), (.08, .16), (.14, .22), (.3, .4), (.34, .55), (.31, .62), (.38, .68), (.38, .72), (.32, .72), (.3, .64), (0, .62)], 28)
    urn.join(leafy_cone(1.5, .3, 850, .09), (0, .55, 0), slot=None)
    n = len(urn.slots) - 850
    urn.slots = [0 if i < n and not urn.slots[i] else urn.slots[i] for i in range(len(urn.slots))]
    s.mesh("UrnCypress", urn, ["CarvedMarble", "CypressDark", "CypressLight"], (-5.4, 0, -2.2))
    s.instance("UrnCypress", "UrnCypress2", (5.6, 0, -2.0), (0, 80, 0))
    s.instance("UrnCypress", "UrnCypress3", (3.4, 0, -2.6), (0, 160, 0), .8)

    # The observatory on its own rock.
    home, turn = (4.6, .1, -14), -34
    s.mesh("ObservatoryCrag", kit.rock(1.0, 9, 20, .45, .5), "CragRock", (4.6, -1.4, -14.2), (0, 40, 0), (6.0, 3.0, 5.2))
    s.mesh("CelestialObservatory", drum_bay(), ["ObservatoryLimestone", "ObservatoryRubble", "LitWindow", "AntiqueLampBronze"], home)
    for k in range(1, 12): s.instance("CelestialObservatory", f"CelestialObservatory_{k + 1}", home, (0, 30 * k, 0))
    s.mesh("ObservatoryDome", half_dome(), ["ScaledCopperDome", "AntiqueLampBronze", "DomeLining"], add(home, (0, 4.0, 0)), (0, turn, 0))
    s.instance("ObservatoryDome", "ObservatoryDome_Left", add(home, (0, 4.0, 0)), (0, turn, 0), (-1, 1, 1))
    s.mesh("GreatTelescope", telescope(), ["BrassTelescopeTube", "TelescopeEnamel", "LensGlass"], add(home, (0, 4.5, 0)), (-42, turn, 0), 1.0)
    s.mesh("CragCypress", leafy_cone(3.6, .5, 1000, .18, 5), ["Bark", "CypressDark", "CypressLight"], (.4, -.5, -13.2))
    for k, (x, z, size) in enumerate(((-.4, -14.4, .8), (8.6, -12.2, 1.0), (9.4, -13.6, .85)), 2): s.instance("CragCypress", f"CragCypress{k}", (x, -.6, z), (0, 70 * k, 0), size)

    s.mesh("Stars", star_field(150, 170, .22, 8, .06), ["StarWhite"] * 3)
    sky_haze(s, (.72, .72, .9))
    s.tool("configure_atmosphere", fogDensity=.006, fogColor=[.2, .16, .34], fogHeightFalloff=.08, fogBaseHeight=0.0, fogStartDistance=20.0, fogMaxOpacity=.55)
    s.tool("environment_set", preset="cosmicNebula", backgroundColor=[.003, .004, .012], exposureStops=-.75, ambientIntensity=.16, hdriRotationDegrees=105.0, hdriBackgroundBlur=.9, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="WarmConcertKey", kind="area", position=[-3.6, 3.6, 4.6], target=[-.8, 1.0, 1.3], color=[1, .8, .54], intensity=34.0, areaWidth=1.6, areaHeight=1.6, castsShadows=True)
    s.tool("object_add_light", name="ObservatoryStarRim", kind="directional", position=[10, 11, 5], target=[1, 2, -7], color=[.5, .66, 1], intensity=3.6, castsShadows=True)
    s.tool("object_add_light", name="TiffanyWarmGlow", kind="point", position=[-2.4, 1.4, .2], color=[1, .68, .3], intensity=3.6, range=6.0, castsShadows=False)
    s.tool("object_add_light", name="ObservatoryWarmUpLight", kind="point", position=[.6, .6, -8.6], color=[1, .66, .34], intensity=60.0, range=16.0, castsShadows=True)
    s.tool("object_add_light", name="DomeInnerGlow", kind="point", position=[4.6, 4.9, -14.0], color=[1, .6, .28], intensity=16.0, range=7.0, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="kodak2383", filmGrain=.03, anamorphicGlare=.06, chromaticAberration=.03, vignetteIntensity=.22, bloomIntensity=.3)
    s.tool("object_add_camera", name="CelestialHeroCam", position=[.15, 1.5, 5.1], target=[.42, 1.72, -4.5], focalLengthMM=24.0, setActive=True)
    s.camera, s.fstop, s.focus = "CelestialHeroCam", 5.6, 4.0
