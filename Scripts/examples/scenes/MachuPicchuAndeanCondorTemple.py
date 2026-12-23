"""An Inca sun temple above curved farming terraces, with a rope bridge over a cloud-filled gorge and a condor overhead."""
from kit import *
from scenes.parts_mountain import *
from scenes.AlpineExpressViaduct import puff
from scenes.EmeraldForestVikingFjord import curve

BACK, R0, DEEP, HIGH, TIERS = -50.0, 43.0, 2.4, .95, 5


def inca(place, w, h, course=.42, seed=1, interlock=False, keep=None, lift=.07, m=None):
    """Large close-fitting stones of uneven size. Slots: three granite tones."""
    return stones(m or Mesh(), place, w, h, course, course * 1.35, lift, .006, seed, interlock=interlock, keep=keep, edge=.05)


def opening(w0, w1, h):
    """A sloping Inca doorway or window on the plane Z = 0. w0 at the sill, w1 at the lintel. Slots: 0 to 2 granite, 3 dark."""
    m = Mesh()
    m.join(prism([(-w0 / 2, 0), (w0 / 2, 0), (w1 / 2, h), (-w1 / 2, h)], .02), (0, 0, .06), slot=3)
    n = max(2, round(h / .4))
    for s in (-1, 1):
        for i in range(n):
            a, b = i / n, (i + 1) / n
            x0, x1, t = lerp(w0, w1, a) / 2, lerp(w0, w1, b) / 2, .26 + .1 * (i % 2)
            q = [(s * x0, h * a + .004), (s * (x0 + t), h * a + .004), (s * (x1 + t), h * b - .004), (s * x1, h * b - .004)]
            m.join(prism(q if s > 0 else q[::-1], .3), slot=i % 3)
    m.join(box(w1 + .85, .34, .34, .035, 2), (0, h, 0), slot=1).join(box(w0 + .7, .16, .36, .03, 1), (0, -.16, 0), slot=2)
    return m


def sun_disc(r=1.0):
    """The golden sun with a face and rays, facing +Z."""
    m = Mesh()
    m.join(lathe([(0, -.03), (.6 * r, -.03), (.62 * r, .02), (.6 * r, .06), (.54 * r, .07), (.52 * r, .04), (.42 * r, .055), (.2 * r, .1), (0, .115)], 40, crease=50), rot=(90, 0, 0))
    for i in range(24):
        a, long = 15 * i, i % 2 == 0
        if long: outline = [(-.055, 0), (.055, 0), (.075, .2), (0, .42), (-.075, .2)]
        else: outline = [(-.035, 0), (.035, 0), (.03, .22), (-.03, .22)]
        p = rotate((0, .58 * r, 0), (0, 0, a))
        m.join(prism([(x * r, y * r) for x, y in outline], .035), p, (0, 0, a))
        if not long: m.join(sphere(.05 * r, 12, 6), rotate((0, .82 * r, 0), (0, 0, a)))
    for i in range(32): m.join(sphere(.026 * r, 6, 4), rotate((0, .57 * r, .065), (0, 0, 11.25 * i)))
    for s in (-1, 1):
        m.join(torus(.075 * r, .018 * r, 20, 6), (s * .16 * r, .09 * r, .1), (90, 0, 0)).join(sphere(.035 * r, 10, 6), (s * .16 * r, .09 * r, .1))
        m.join(tube(curve([(s * .27 * r, .19 * r, .075), (s * .16 * r, .23 * r, .095), (s * .05 * r, .17 * r, .11)], 5), .018 * r, 6))
    m.join(tube([(0, .17 * r, .1), (0, -.03 * r, .15)], [.02 * r, .045 * r], 8))
    m.join(torus(1, .22, 24, 6), (0, -.18 * r, .09), (90, 0, 0), (.13 * r, .05, .05 * r))
    return m


def condor(span=3.2):
    """A condor gliding toward +X with its wings along Z. Slots: 0 black, 1 white, 2 skin."""
    m, h = Mesh(), span / 2
    rows = []
    for x, y, r in ((-.42, .02, .03), (-.3, .02, .09), (-.1, .01, .14), (.12, 0, .15), (.28, .01, .11), (.38, .03, .07)):
        rows.append([(x, y + r * .85 * sin(tau * k / 14), r * cos(tau * k / 14)) for k in range(14)])
    ids = m.grid(rows, True)
    m.face(ids[0][::-1], 0, True)
    m.join(torus(.07, .035, 18, 8), (.38, .03, 0), (0, 0, 90), slot=1)
    m.join(tube([(.38, .03, 0), (.48, .04, 0), (.56, .02, 0)], [.045, .042, .05], 10), slot=2).join(tube([(.58, .02, 0), (.65, .01, 0), (.67, -.03, 0)], [.03, .02, .004], 8), slot=1)
    for i in range(9):
        a = (-24 + 6 * i) * pi / 180
        tip = (-.35 - .42 * cos(a), .0, .42 * sin(a))
        s = (.03 * sin(a), .004 * i, .03 * cos(a))
        m.face([m.point(p) for p in ((-.3, .02, 0), add(tip, s), add(tip, (-.03, .004 * i, 0)), sub(tip, s))], 0)
    for side in (-1, 1):
        def lift(z): return .05 + .3 * (z / h) ** 2
        spar = [(.1 + .1 * sin(pi * i / 10) - .12 * (i / 10) ** 3, lift(h * .72 * i / 10), side * h * .72 * i / 10) for i in range(11)]
        m.join(tube(spar, [.05 - .035 * i / 10 for i in range(11)], 8))
        for row, (reach, count, slot, up) in enumerate(((.5, 26, 0, 0), (.3, 26, 1, .012), (.15, 26, 0, .02))):
            for i in range(count):
                f = i / count
                p = spar[min(10, int(f * 10))]
                p = mix(p, spar[min(10, int(f * 10) + 1)], f * 10 % 1)
                p = (p[0], p[1] + up, p[2])
                size = reach * (.75 + .4 * sin(pi * min(1, f * 1.1)))
                m.face([m.point(q) for q in (add(p, (0, 0, -.028)), add(p, (-size * .85, -.01, -.028)), add(p, (-size, -.012, 0)), add(p, (-size * .85, -.01, .028)), add(p, (0, 0, .028)))], slot)
        for i in range(8):
            a = (8 + 11 * i) * pi / 180
            p, size = spar[-1], h * (.42 - .012 * abs(i - 2) ** 1.6)
            d = (-sin(a) * size, .1 * size * (1.6 - i * .16), side * cos(a) * size)
            n = unit(cross(d, (0, 1, 0)))
            m.face([m.point(q) for q in (p, add(add(p, mul(d, .55)), mul(n, .042)), add(p, d), sub(add(p, mul(d, .55)), mul(n, .042)))], 0)
    return m


def cloth(width, height, top=.0, seed=1):
    """Woven cloth with bands and a fringe, hanging from the origin at the front of a table. top is the depth that lies flat behind it.
    Slots: 0 woven pattern, 1 red band, 2 gold band, 3 dark band."""
    m, nx, ny = Mesh(), 40, 16
    def at(u, v):
        fold = .022 * sin(u * 26 + seed) * clamp(-v, 0, 1) ** .6 + .012 * noise(u * 6, v * 5, 0, seed)
        return (u * width, v if v < 0 else .012 + .003 * sin(u * 30), fold + .02 if v < 0 else .02 - v)
    vs = [-height * (1 - j / ny) for j in range(ny + 1)] + ([top * j / 6 for j in range(1, 7)] if top else [])
    m.grid([[at(i / nx - .5, v) for i in range(nx + 1)] for v in vs])
    for k in range(len(m.faces)):
        i, j = k % nx, k // nx
        e = min(i, nx - 1 - i)
        m.slots[k] = 1 if e < 1 or j < 1 else 2 if e == 1 or j == 1 else 3 if e == 2 or j == 2 else 0
    for i in range(nx * 2):
        x, y, z = at((i + .5) / (nx * 2) - .5, -height)
        m.join(box(width / nx * .3, .1, .008), (x, y - .1, z), slot=(1, 2, 3)[i % 3])
    return m


def brazier():
    """A golden bowl on three feet with a small fire. Slots: 0 gold, 1 fire, 2 charcoal."""
    m = lathe([(0, .1), (.1, .1), (.22, .15), (.3, .26), (.32, .36), (.345, .38), (.345, .4), (.3, .4), (.27, .3), (0, .28)], 40)
    for i in range(3): m.join(lathe([(0, 0), (.05, 0), (.045, .03), (.025, .07), (.045, .15), (0, .16)], 12), (.2 * cos(tau * i / 3), 0, .2 * sin(tau * i / 3)))
    for i in range(18): m.join(sphere(.018, 7, 4), (.318 * cos(tau * i / 18), .31, .318 * sin(tau * i / 18)))
    for i in range(12): m.join(rock(.075, i, 4), (.16 * cos(i * 2.4), .33, .16 * sin(i * 2.4)), slot=2)
    for i, (x, z, h) in enumerate(((0, 0, .5), (.1, .04, .36), (-.09, .05, .4), (.02, -.1, .33), (-.04, .11, .26))):
        flame = lathe([(0, 0), (.05, .04), (.075, .12), (.055, .22), (.022, .36), (0, .46)], 14, crease=180)
        m.join(flame.bend(lambda a, b, c: (a + .03 * sin(b * 9 + i), b, c + .02 * sin(b * 11 + i * 2))), (x, .34, z), (0, 0, 0), h / .46, slot=1)
    return m


def thatch(width, run, seed=1):
    """A thick ichu-grass slope up from the eave at the origin along +Y, facing +Z. Slots: 0 and 1 straw."""
    rng = random.Random(seed)
    m = Mesh()
    m.join(box(width, run, .14), (0, 0, -.1))
    for r in range(9):
        y = run * r / 9 - .1
        for i in range(round(width / .075)):
            x = -width / 2 + (i + rng.random()) * .075
            w, long, out = rng.uniform(.03, .055), rng.uniform(.32, .5), rng.uniform(.03, .075)
            m.face([m.point(q) for q in ((x - w, y + rng.uniform(-.05, .02), out), (x + w, y + rng.uniform(-.05, .02), out), (x + w * .6, y + long, -.0), (x - w * .6, y + long, -.0))], rng.randrange(2))
    return m


def build(s):
    s.base(drop=["ForegroundCeremonialPlaza", "ForegroundPlazaGrassL", "ForegroundPlazaGrassR", "MachuTerrace", "HuaynaPicchuPeakL", "HuaynaPicchuPeakR", "MachuPicchuSunTemple",
                 "AndeanChasmBridge", "CeremonialAltarStone", "AlpacaTapestryRunner", "TapestryFrontDrape", "IncaBrazierBowlL", "IncaBrazierFlameL", "TapestrySteleRight",
                 "TapestryHangingRight", "IncaBrazierBowlR", "IncaBrazierFlameR", "AndeanSunriseKey", "TapestryFillArea", "configure_post_process", "configure_atmosphere",
                 "object_add_camera", "environment_set"],
           change={"MachuPicchuGranite": dict(surfacePattern="none", baseColor=[.46, .42, .35, 1], roughness=.85), "TerraceAshlarStone": dict(surfacePattern="none", baseColor=[.37, .34, .28, 1], roughness=.88),
                   "AndeanPlazaCobble": dict(surfacePattern="none", baseColor=[.52, .47, .39, 1], roughness=.84),
                   "CuscoAlpacaTapestry": dict(patternScale=5, baseColor=[.6, .07, .09, 1], doubleSided=True), "IncaIntiSunGold": dict(surfacePattern="none", baseColor=[.95, .66, .2, 1], roughness=.24),
                   "AndeanCloudGrass": dict(surfacePattern="none", baseColor=[.12, .2, .045, 1]), "HuaynaPicchuCliff": dict(surfacePattern="venetianPlaster", patternScale=.4, baseColor=[.2, .2, .16, 1]),
                   "CeremonialFireGlow": dict(emissive=[7, 2.8, .5]), "BridgeCedarPlank": dict(surfacePattern="woodGrain", patternScale=8, baseColor=[.27, .16, .08, 1]),
                   "BraidedIchuRope": dict(surfacePattern="none", baseColor=[.5, .38, .19, 1])})
    granite = ["MachuPicchuGranite", "TerraceAshlarStone", "AndeanPlazaCobble"]
    field = mats(s, "FieldStone", [(.21, .19, .155), (.155, .145, .12), (.265, .24, .195)], .9)
    s.material("StoneGap", (.05, .08, .065), .95)
    s.material("ForestGreen", (.055, .12, .03), .95)
    s.material("StrawLight", (.46, .35, .17), .9, doubleSided=True)
    s.material("StrawDark", (.33, .24, .11), .9, doubleSided=True)
    s.material("Blade", (.2, .3, .06), .75, doubleSided=True)
    s.material("BladeDark", (.1, .19, .04), .75, doubleSided=True)
    s.material("Maize", (.2, .33, .07), .65, doubleSided=True)
    s.material("BandRed", (.5, .03, .03), .8, doubleSided=True)
    s.material("BandGold", (.75, .42, .06), .8, doubleSided=True)
    s.material("BandDark", (.05, .035, .12), .8, doubleSided=True)
    s.material("Charcoal", (.03, .027, .025), .9)
    s.material("CondorBlack", (.025, .025, .03), .6, doubleSided=True)
    s.material("CondorWhite", (.75, .74, .7), .7, doubleSided=True)
    s.material("CondorSkin", (.45, .16, .1), .6)
    s.material("CloudWhite", (.94, .92, .9), .95, subsurface=.8, subsurfaceColor=[1, .85, .7])
    s.material("Clay", (.42, .16, .07), .55)
    weave = ["CuscoAlpacaTapestry", "BandRed", "BandGold", "BandDark"]
    rng = random.Random(5)

    # Plaza with a broken edge toward the gorge
    def edge(x): return 2.6 + .5 * noise(x * .5, 0, 0, 3) - .012 * x * x
    def rock_floor(x, z): return -.09 + .05 * fbm(x * .7, z * .7, 0, 3, 4) + .3 * smoothstep(5.2, 8, abs(x)) - 9 * smoothstep(.1, -1.6, z - edge(x))
    m = heightfield(26, 15, lambda x, z: rock_floor(x, z + 7), 48, 30)
    paint(m, lambda p, n: .75 - n[1], 1)
    s.mesh("ForegroundCeremonialPlaza", m, ["AndeanCloudGrass", "HuaynaPicchuCliff"], (0, 0, 7))
    m = Mesh()
    inca(lambda u, v, d: (u - 1.6, d - .06, 1.6 - v), 3.2, 3.2, .64, 7, True, m=m, lift=.06)
    for i in range(-2, 3):
        for j in range(3):
            spot = ((i * 3.2, -.0, 11.6 - j * 3.2), (0, 0, 0))
            s.mesh("PlazaPaving", m, field, *spot) if (i, j) == (-2, 0) else s.instance("PlazaPaving", f"PlazaPaving{i}_{j}", *spot)
    s.mesh("Turf", tufts(.5, 150, .2, 5), ["Blade", "BladeDark"], (-7, .1, 4))
    n = 0
    for _ in range(900):
        x, z = rng.uniform(-10, 10), rng.uniform(1.2, 9)
        if abs(x) < 5.6 and z > edge(x) + .5 or z < edge(x) - .1 or n > 120: continue
        n += 1
        s.instance("Turf", f"Turf{n}", (x, rock_floor(x, z) - .02, z), (0, 50 * n, 0), rng.uniform(.7, 1.3))
    m = Mesh()
    inca(flat((-1.5, 0, .28)), 3, .62, .31, 4, m=m)
    inca(flat((1.5, 0, -.28), 180), 3, .62, .31, 5, m=m)
    m.join(box(2.99, .61, .55), slot=3)
    for i in range(6): m.join(box(.49, .16, .74, .04, 1), (-1.25 + .5 * i, .6, 0), slot=i % 3)
    for i, x in enumerate((-8.4, 1.6, 4.8, 8.0)):
        spot = ((x, -.02 + .2 * (abs(x) > 6), edge(x) + .45), (0, (8, -2, -6, -9)[i], 0))
        s.mesh("EdgeWall", m, [*field, "StoneGap"], *spot) if i == 0 else s.instance("EdgeWall", f"EdgeWall{i}", *spot)

    # Curved terraces, one arc shared by every tier
    arc, parts = 5 * pi / 180, 8
    m = Mesh()
    inca(lambda u, v, d: ((R0 + d) * sin(u / R0), v, (R0 + d) * cos(u / R0)), R0 * arc, HIGH, .3, 3, True, m=m)
    def ring_(r, a, y): return (r * sin(a), y, r * cos(a))
    rows = [[ring_(R0 - .02, arc * i / 6, y) for i in range(7)] for y in (-.1, HIGH)]
    m.grid(rows, slot=3)
    for i in range(5):
        a = arc * (i + .5) / 5
        m.join(box(R0 * arc / 5 - .01, .1, .42, .03, 1), ring_(R0 - .1, a, HIGH), (0, a * 180 / pi, 0), slot=i % 3)
    lawn = Mesh()
    lawn.grid([[(lambda r, a: ring_(r, a, .05 * noise(r * 2, a * 60, 0, 2)))(R0 - .1 - (DEEP + .15) * j / 5, arc * parts * (i / 66 - .5)) for i in range(67)] for j in range(6)])
    s.mesh("Maize_Row", maize(), "Maize", (0, -30, 0))
    for t in range(TIERS):
        k = (R0 - DEEP * t) / R0
        y = -.3 + HIGH * t
        for i in range(parts):
            a = 5 * (i - parts / 2)
            spot = ((0, y, BACK), (0, a, 0), (k, 1, k))
            s.mesh("MachuTerraceWall", m, [*field, "StoneGap"], *spot) if t + i == 0 else s.instance("MachuTerraceWall", f"MachuTerrace{t}_{i}", *spot)
        spot = ((0, y + HIGH + .02, BACK), (0, 0, 0), (k, 1, k))
        s.mesh("MachuTerraceGrass", lawn, "AndeanCloudGrass", *spot) if t == 0 else s.instance("MachuTerraceGrass", f"MachuTerraceGrass{t}", *spot)
        for i in range(34):
            a = rng.uniform(-.33, .33)
            r = R0 * k - rng.uniform(.4, 1.9)
            if abs(r * sin(a)) < 1.5: continue
            at = add(ring_(r, a, y + HIGH), (0, 0, BACK))
            s.instance("Turf", f"TerraceTurf{t}_{i}", at, (0, 60 * i, 0), rng.uniform(.6, 1.1))
        for i in range(-10, 11):
            a = i * .031
            if abs(a) < .05 or (i * 7 + t * 5) % 9 < 3: continue
            for q in (.8, 1.35): s.instance("Maize_Row", f"Maize{t}_{i}_{q}", add(ring_(R0 * k - q, a, y + HIGH), (0, 0, BACK)), (0, 80 * i + 100 * q, 0), rng.uniform(.75, 1.1))
    front = BACK + R0
    steps = TIERS * 5
    for i in range(steps):
        spot = (0, -.3 + HIGH * (i + 1) / 5 - .26, front + .55 - DEEP * i / 5)
        s.mesh("GrandStep", box(1.9, .26, .62, .035, 1), granite[2], spot) if i == 0 else s.instance("GrandStep", f"GrandStep{i}", spot, (0, 180 * (i % 2), 0))
    m = Mesh()
    inca(flat((0, 0, .15)), .34, .8, .4, 2, m=m)
    m.join(box(.34, .8, .46, .04, 1), slot=1)
    for t in range(TIERS):
        for x in (-1.14, 1.14):
            spot = (x, -.3 + HIGH * t + .0, front - DEEP * t + .2)
            s.mesh("StairPost", box(.36, HIGH + .32, .5, .05, 2), granite[1], spot) if t == 0 and x < 0 else s.instance("StairPost", f"StairPost{t}{x > 0}", spot)

    # Cliff below the terraces
    m = Mesh()
    rows = []
    for j in range(15):
        row = []
        for i in range(61):
            a = 1.08 * (i / 60 - .5) + pi * 0
            y = -13 + 12.75 * j / 14
            r = R0 + .25 + 1.6 * (1 - j / 14) + 1.5 * (ridged(a * 9, y * .16, 0, 5, 3) - .35) * smoothstep(1, .8, j / 14)
            row.append((r * sin(a), y, r * cos(a)))
        rows.append(row)
    m.grid(rows)
    paint(m, lambda p, n: n[1] - .12 + .4 * noise(p[0] * .5, p[1] * .7, 0, 6), 1)
    m.smooth = [k != 0 for k in m.slots]
    s.mesh("ChasmCliff", m, ["HuaynaPicchuCliff", "ForestGreen"], (0, 0, BACK))
    s.modifier("ChasmCliff", "subdivide", levels=2)
    s.modifier("ChasmCliff", "displace", strength=.5, noiseScale=.9, octaves=6)

    # Overgrown rock at both ends of the terraces
    s.mesh("TerraceCrag", crag(6.4, 5.2, 6, 60, 11, .7, 4, .24), ["HuaynaPicchuCliff", "AndeanCloudGrass"], (-20.5, -1.4, -15.5))
    s.modifier("TerraceCrag", "subdivide", levels=2)
    s.modifier("TerraceCrag", "displace", strength=.5, noiseScale=.9, octaves=6)
    s.instance("TerraceCrag", "TerraceCrag2", (20.5, -1.2, -15.5), (0, 140, 0))
    s.instance("TerraceCrag", "TerraceCrag3", (-24, .6, -24), (0, 250, 0), 1.2)
    s.instance("TerraceCrag", "TerraceCrag4", (24, .4, -24), (0, 30, 0), 1.2)
    s.material("Leaf", (.09, .19, .04), .65, doubleSided=True)
    s.material("LeafDark", (.045, .11, .025), .7, doubleSided=True)
    s.mesh("Shrub", bush(1.0, 3, 700, .2), ["BridgeCedarPlank", "Leaf", "LeafDark"], (-16.0, 1.3, -10.4), (0, 0, 0), 1.3)
    for i in range(46):
        a, low = rng.uniform(-.36, .36), i % 2
        r = R0 + rng.uniform(.5, 1.5)
        if low: spot = (r * sin(a), rng.uniform(-3.2, -.5), BACK + r * cos(a))
        else:
            side_, b = rng.choice((-1, 1)), rng.uniform(0, tau)
            q = rng.uniform(1, 5.6)
            spot = (side_ * 20.5 + q * cos(b), 3.75, -15.5 + q * sin(b))
        s.instance("Shrub", f"Shrub{i}", spot, (0, 70 * i, 0), rng.uniform(.5, 1.15))

    # Temple of the Sun
    ty, tz = -.3 + HIGH * TIERS, front - DEEP * TIERS + 1.0
    g = Group(s, "MachuPicchuSunTemple", (0, ty, tz - 3.8))
    g.add("", lambda: box(15, .3, 9, .05, 1), granite[1], (0, -.18, -.6))
    R, H = 2.75, 2.7
    wall = Mesh()
    inca(lambda u, v, d: ((R - .1 * v + d) * sin(u / R - pi / 2), v, (R - .1 * v + d) * cos(u / R - pi / 2)), pi * R, H, .4, 8, m=wall)
    n = 40
    wall.grid([[((R - .1 * y) * sin(a), y, (R - .1 * y) * cos(a)) for a in (-pi / 2 + pi * i / n for i in range(n + 1))] for y in (0, H)], slot=3)
    for i in range(12):
        a = -pi / 2 + pi * (i + .5) / 12
        wall.join(box(pi * R / 12 - .03, .22, .6, .04, 1), ((R - .42) * sin(a), H, (R - .42) * cos(a)), (0, a * 180 / pi, 0), slot=i % 3)
    g.add("Apse", wall, [*granite, "StoneGap"], (0, .1, .6))
    for a in (-52, 0, 52):
        p = rotate((0, 0, R - .1), (0, a, 0))
        g.add("Window", lambda: opening(.72, .56, .95), [*granite, "StoneGap"], (p[0], 1.0, p[2] + .6), (-2, a, 0))
    # Sun gate behind and above the round wall
    gate = Mesh()
    for sx in (-1, 1):
        x = sx * 1.95
        inca(flat((x - .65, 0, .6)), 1.3, 5.0, .55, 10 + sx, m=gate)
        inca(flat((x + .65, 0, -.6), 180), 1.3, 5.0, .55, 13 + sx, m=gate)
        inca(flat((x + .65, 0, .6), 90), 1.2, 5.0, .55, 16 + sx, m=gate)
        inca(flat((x - .65, 0, -.6), -90), 1.2, 5.0, .55, 19 + sx, m=gate)
        gate.join(box(1.29, 5, 1.19), (x, 0, 0), slot=3)
    gate.join(box(5.7, .75, 1.5, .08, 2), (0, 5, 0), slot=0).join(box(6.1, .26, 1.7, .06, 2), (0, 5.75, 0), slot=2)
    for i in range(9): gate.join(box(.34, .34, .06, .02, 1), (-2.4 + .6 * i, 5.2, .75), slot=(i + 1) % 3)
    g.add("SunGate", gate, [*granite, "StoneGap"], (0, .1, -2.6))
    m = Mesh()
    for i in range(3): m.join(box(2.9 - .5 * i, .3, 1.2 - .2 * i, .04, 1), (0, .3 * i, 0), slot=i)
    g.add("SunAltar", m, granite, (0, 2.5, -2.6))
    g.add("SunAltarBase", lambda: box(2.58, 2.5, 1.0), granite[1], (0, .1, -2.6))
    g.add("IntiSun", lambda: sun_disc(1.28), "IncaIntiSunGold", (0, 4.25, -2.25))
    # Houses with thatched roofs
    for x in (-1, 1):
        def house():
            m = Mesh()
            for o, t, l in (((-1.6, 0, 1.9), 0, 3.2), ((1.6, 0, 1.9), 90, 3.8), ((1.6, 0, -1.9), 180, 3.2), ((-1.6, 0, -1.9), -90, 3.8)): inca(flat(o, t), l, 2.0, .4, 21 + int(l * 5) + t, m=m)
            m.join(box(3.18, 2, 3.78), slot=3)
            for z, t in ((1.9, 0), (-1.9, 180)):
                for r in range(5):
                    w = 3.2 * (1 - (r + .55) / 5.4)
                    inca(flat((-w / 2 if t == 0 else w / 2, 2 + .4 * r, z), t), w, .4, .4, 40 + r + t, m=m)
                m.join(prism([(-1.6, 0), (1.6, 0), (0, 2.15)], .3), (0, 2, z - (.16 if t == 0 else -.16)), slot=3)
            return m
        turn = 90 - x * 14
        g.add("House", house, [*granite, "StoneGap"], (x * 5.4, .1, -.4), (0, turn, 0))
        local = Group(s, f"House{'LR'[x > 0]}", *(lambda p: (p[0], turn))(g.spot((x * 5.4, .1, -.4))))
        run, tilt = hypot(1.95, 2.62), -atan2(1.95, 2.62) * 180 / pi
        for t in (90, -90):
            spot = local.spot(rotate((0, 1.62, 1.95), (0, t, 0)), (tilt, t, 0))
            if x < 0 and t == 90: s.mesh("ThatchRoof", thatch(4.3, run), ["StrawLight", "StrawDark"], *spot)
            else: s.instance("ThatchRoof", f"ThatchRoof{x}{t}", *spot)
        s.mesh("ThatchRidge", tube([(0, 0, -2.2), (0, 0, 2.2)], .13, 10), "StrawDark", *local.spot((0, 4.22, 0))) if x < 0 else s.instance("ThatchRidge", "ThatchRidge2", *local.spot((0, 4.22, 0)))
        s.mesh("HouseDoor", opening(.95, .75, 1.45), [*granite, "StoneGap"], *local.spot((-1.64, .16, 0), (0, -90, 0))) if x < 0 else s.instance("HouseDoor", "HouseDoor2", *local.spot((-1.64, .16, 0), (0, -90, 0)))
        g.add("Window", None, [], *(lambda p, r: (rotate(sub(p, g.at), (0, -g.turn, 0)), r))(*local.spot((-1.65, 1.0, 1.25), (0, -90, 0))), .5)

    # Rope bridge from the plaza to the first terrace
    a0, a1 = (-3.6, .12, edge(-3.6) + .1), (4.6, -.12, front + .9 - .25)
    sag, width = 1.25, 1.15
    d = unit((a1[0] - a0[0], 0, a1[2] - a0[2]))
    side = (d[2], 0, -d[0])
    turn = atan2(-d[2], d[0]) * 180 / pi
    def deck(t): return add(mix(a0, a1, t), (0, -4 * sag * t * (1 - t), 0))
    m = Mesh()
    for q in (-1, 1):
        for low, off, r in ((0, .5, .042), (0, .42, .03), (.98, .62, .04), (.52, .57, .02)):
            line = [add(deck(i / 44), add(mul(side, q * width * off), (0, low - .03 + .1 * (low > 0) * (2 * i / 44 - 1) ** 2, 0))) for i in range(45)]
            if r > .035:
                for k in range(3):
                    m.join(tube([add(p, add(mul(side, r * .5 * cos(i * 1.9 + k * tau / 3)), (0, r * .5 * sin(i * 1.9 + k * tau / 3), 0))) for i, p in enumerate(line)], r * .56, 4))
            else: m.join(tube(line, r, 5))
        for i in range(1, 40):
            t = i / 40
            base, top = add(deck(t), mul(side, q * width * .5)), add(deck(t + (.012 if i % 2 else -.012)), add(mul(side, q * width * .62), (0, .97 + .1 * (2 * t - 1) ** 2, 0)))
            m.join(tube([base, top], .012, 4)).join(tube([mix(base, top, .97), add(deck(min(1, t + .02)), add(mul(side, q * width * .57), (0, .5, 0)))], .008, 4))
    s.mesh("AndeanChasmBridge", m, "BraidedIchuRope")
    for i in range(46):
        t = (i + .5) / 46
        p, q = deck(t - .005), deck(t + .005)
        lean = atan2(q[1] - p[1], hypot(q[0] - p[0], q[2] - p[2])) * 180 / pi
        spot = Group(s, "", deck(t), turn).spot((0, 0, 0), (0, rng.uniform(-3, 3), lean + rng.uniform(-3, 3)))
        s.mesh("BridgePlank", box(.21, .045, 1.24, .01, 1), "BridgeCedarPlank", *spot) if i == 0 else s.instance("BridgePlank", f"BridgePlank{i}", *spot)
    post = Mesh()
    for o, t, l in (((-.32, 0, .32), 0, .64), ((.32, 0, .32), 90, .64), ((.32, 0, -.32), 180, .64), ((-.32, 0, -.32), -90, .64)): inca(flat(o, t), l, 1.45, .36, 30 + t, m=post)
    post.join(box(.63, 1.45, .63), slot=3).join(box(.86, .2, .86, .05, 2), (0, 1.45, 0), slot=2)
    for k in (1.0, 1.1): post.join(torus(.42, .04, 24, 6), (0, k, 0), slot=4)
    for i, (end, out) in enumerate(((a0, -.35), (a1, .35))):
        for q in (-1, 1):
            spot = (add(add(end, mul(d, out)), add(mul(side, q * .85), (0, -.15, 0))), (0, turn, 0))
            s.mesh("BridgePost", post, [*granite, "StoneGap", "BraidedIchuRope"], *spot) if i == 0 and q < 0 else s.instance("BridgePost", f"BridgePost{i}{q}", *spot)

    # Altar, stele and offerings
    m = Mesh()
    for o, t, l in (((-1.3, 0, .72), 0, 2.6), ((1.3, 0, .72), 90, 1.44), ((1.3, 0, -.72), 180, 2.6), ((-1.3, 0, -.72), -90, 1.44)): inca(flat(o, t), l, .74, .37, 50 + t, m=m)
    m.join(box(2.58, .73, 1.42), slot=3).join(box(2.95, .15, 1.75, .045, 2), (0, .73, 0), slot=2)
    altar = Group(s, "CeremonialAltarStone", (-3.7, 0, 4.9), 14)
    altar.add("", m, [*granite, "StoneGap"])
    s.mesh("AlpacaTapestryRunner", cloth(1.5, .58, 1.7), weave, *altar.spot((-.1, .885, .88)))
    s.mesh("IncaBrazierBowlL", brazier(), ["IncaIntiSunGold", "CeremonialFireGlow", "Charcoal"], *altar.spot((-.1, .9, .02)))
    jar = lathe([(0, 0), (.06, 0), (.15, .12), (.18, .25), (.14, .38), (.07, .46), (.06, .56), (.1, .62), (.09, .625), (.05, .57), (0, .55)], 32)
    for sx in (-1, 1): jar.join(tube(curve([(sx * .17, .22, 0), (sx * .25, .29, 0), (sx * .22, .37, 0), (sx * .145, .37, 0)], 4), .018, 7))
    for y, r in ((.2, .176), (.3, .173)): jar.join(torus(r, .008, 32, 5), (0, y, 0), slot=1)
    s.mesh("ChichaJar", jar, ["Clay", "BandGold"], *altar.spot((1.08, .88, .1)), .85)
    s.instance("ChichaJar", "ChichaJar2", (-1.75, .0, 5.2), (0, 70, 0), 1.15)
    s.instance("ChichaJar", "ChichaJar3", (3.3, .0, 5.0), (0, 20, 0), .95)
    cob = Mesh()
    for r in range(11):
        for i in range(9): cob.join(sphere(.016, 5, 3), (-.13 + .026 * r, .036 * sin(pi * (r + 1.5) / 13) ** .5 * sin(tau * i / 9 + r * .35), .036 * sin(pi * (r + 1.5) / 13) ** .5 * cos(tau * i / 9 + r * .35)))
    for i in range(3): s.mesh("MaizeCob", cob, "BandGold", *altar.spot((-1.0, .93, .1))) if i == 0 else s.instance("MaizeCob", f"MaizeCob{i}", *altar.spot((-1.05 + .06 * i, .925 + .055 * (i == 2), .02 + .1 * i), (0, 20 * i, 0)))
    stele = Group(s, "TapestrySteleRight", (5.2, 0, 4.0), -22)
    m = Mesh()
    m.join(prism([(-.85, 0), (.85, 0), (.72, 2.5), (.5, 2.72), (-.5, 2.72), (-.72, 2.5)], .4), slot=0)
    m.join(box(2.1, .2, .8, .05, 2), slot=1)
    m.join(tube([(-.78, 2.28, .27), (.78, 2.28, .27)], .03, 10), slot=2)
    for sx in (-1, 1): m.join(sphere(.055, 14, 8), (sx * .8, 2.28, .27), slot=2)
    stele.add("", m, [granite[0], granite[1], "IncaIntiSunGold"])
    s.mesh("TapestryHangingRight", cloth(1.2, 1.75, 0, 4), weave, *stele.spot((0, 2.27, .29)))
    s.mesh("IncaBrazierPlinth", lathe([(0, 0), (.3, 0), (.3, .1), (.22, .16), (.19, .6), (.24, .68), (.3, .72), (.3, .8), (0, .8)], 36), granite[1], (3.0, 0, 4.2))
    s.instance("IncaBrazierBowlL", "IncaBrazierBowlR", (3.0, .8, 4.2), (0, 40, 0), .85)

    s.mesh("AndeanCondor", condor(), ["CondorBlack", "CondorWhite", "CondorSkin"], (-5.6, 8.0, -7), (24, 28, 8), 1.45)

    # Peaks and the sea of cloud
    ground = ["ForestGreen", "HuaynaPicchuCliff", "HuaynaPicchuCliff"]
    peak = lambda x, z: max(1.0 * hump(2, 0, 15, 17, .6)(x, z), .5 * hump(-13, 2, 13, 14, .6)(x, z), .38 * hump(18, 4, 12, 12, .6)(x, z))
    mountains(s, "HuaynaPicchuPeakL", ground, (17, -7, -70), 60, 44, 40, peak, seed=9, n=38, snow=3, meadow=.75, steep=.75, levels=2, broken=.6)
    s.instance("HuaynaPicchuPeakL", "HuaynaPicchuPeakR", (-30, -12, -88), (0, 160, 0), (1.25, .8, 1.1))
    s.instance("HuaynaPicchuPeakL", "FarRange1", (-74, -14, -120), (0, 60, 0), (1.4, .8, 1.4))
    s.instance("HuaynaPicchuPeakL", "FarRange2", (76, -14, -125), (0, 250, 0), (1.5, .75, 1.5))
    for i in range(3):
        s.mesh(f"Cloud{i}", puff(i + 20), "CloudWhite", (0, -60, 0))
        s.modifier(f"Cloud{i}", "subdivide", levels=1)
        s.modifier(f"Cloud{i}", "displace", strength=.12, noiseScale=2, octaves=5)
    for i in range(110):
        if i < 26: x, y, z, size = rng.uniform(-13, 13), rng.uniform(-6.0, -3.9), rng.uniform(-5, .5), rng.uniform(1.2, 2.2)
        else:
            sx = rng.choice((-1, 1))
            x, y, z = sx * rng.uniform(24, 70), rng.uniform(-6, .5), rng.uniform(-90, -32)
            size = rng.uniform(4, 9)
        s.instance(f"Cloud{i % 3}", f"CloudSea{i}", (x, y, z), (0, 50 * i, 0), (size * 1.5, size * .6, size))

    s.tool("environment_set", preset="andeanCloudSea", exposureStops=-.15, ambientIntensity=.34, hdriRotationDegrees=-12, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="AndeanSunriseKey", kind="directional", position=[24, 12, 9], target=[0, 4, -10], color=[1, .8, .52], intensity=6.5, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="goldenHour", vignetteIntensity=.16)
    s.tool("configure_atmosphere", fogDensity=.0045, fogColor=[.62, .62, .64], fogHeightFalloff=.04, fogBaseHeight=0, fogStartDistance=26, fogMaxOpacity=.6)
    s.tool("object_add_camera", name="AndeanSummitCam", position=[.4, 5.0, 13.4], target=[.4, 2.75, -11], focalLengthMM=28, setActive=True)
    s.camera, s.fstop = "AndeanSummitCam", 0


def maize():
    """One maize plant."""
    m = Mesh()
    m.join(tube([(0, 0, 0), (.01, .5, 0), (0, 1.0, .01)], [.014, .011, .005], 5))
    for i in range(8):
        a, y = i * 2.6, .15 + .095 * i
        c, q = cos(a), sin(a)
        reach = .36 - .02 * i
        path = [(c * reach * t, y + .22 * t - .3 * t * t, q * reach * t) for t in (0, .35, .7, 1)]
        w = (.01, .045, .034, .001)
        m.grid([[add(p, (-q * k, 0, c * k)) for p, k in zip(path, w)], [add(p, (q * k, 0, -c * k)) for p, k in zip(path, w)]])
    return m
