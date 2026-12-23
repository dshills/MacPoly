"""A stepped Mayan pyramid of worn blocks on an island in a lava field, with serpent balustrades,
carved monoliths, altar fires and a glowing volcano behind."""
from scenes.parts_ancient import *
from scenes.parts_landmark import night_sky

TIERS, RISE, HALF, STEP = 9, .66, 5.7, .46


def cartouche(size, seed=1, slot=0, depth=.035):
    """A square Maya glyph: a rounded frame round a small face or sign."""
    rng, m, s = random.Random(seed), Mesh(), size
    ring = [(.44 * s * (abs(cos(a)) ** .45) * (1 if cos(a) >= 0 else -1), .44 * s * (abs(sin(a)) ** .45) * (1 if sin(a) >= 0 else -1)) for a in (tau * (i + .5) / 16 for i in range(16))]
    m.join(stroke(ring, s * .08, depth, slot, True))
    def line(points, w=.07): m.join(stroke([(x * s, y * s) for x, y in points], w * s, depth * .85, slot))
    def dot_(x, y, r): m.join(prism([(x * s + r * s * cos(tau * i / 8), y * s + r * s * sin(tau * i / 8)) for i in range(8)], depth * 1.6, slot))
    kind = seed % 4
    if kind == 0:
        dot_(-.14, .1, .07); dot_(.14, .1, .07); line([(-.2, -.17), (-.1, -.22), (.1, -.22), (.2, -.17)]); line([(0, .12), (.03, -.05), (-.03, -.08)], .05); line([(-.24, .24), (.24, .24)])
    elif kind == 1:
        line([(-.24 + .06 * i * .7, .2 * cos(i * .9) * (1 - i / 12)) for i in range(11)]); dot_(.2, .16, .08); line([(-.22, -.24), (.24, -.24)])
    elif kind == 2:
        for x in (-.18, 0, .18): dot_(x, .2, .06)
        line([(-.26, .03), (.26, .03)]); line([(-.26, -.12), (.26, -.12)]); line([(-.26, -.25), (.26, -.25)])
    else:
        line([(-.25, -.24), (-.25, .2), (.22, .2), (.22, -.08), (-.06, -.08), (-.06, .05), (.08, .05)]); dot_(.18, -.24, .05); dot_(0, -.24, .05)
    return m


def side(seed=2):
    """One pyramid face with its stair. Slots: 0 to 2 stone, 3 carving, 4 dark joints."""
    rng, m = random.Random(seed), Mesh()
    for t in range(TIERS):
        half, y = HALF - t * STEP, t * RISE
        m.join(box(half * 2 - .1, RISE - .02, .3, slot=4), (0, y, half - .4))
        for row, tall in ((0, .40), (1, .24)):
            x = -half
            while x < half - .01:
                w = rng.uniform(.65, 1.1) * (1.3 if row else 1)
                if half - x - w < .4: w = half - x
                c = x + w / 2
                if abs(c) > 1.45 and rng.random() > (.03 if abs(c) < half - .5 else 0):
                    out = (.05 if row else 0) + rng.uniform(-.03, .012)
                    m.join(shell_block(w - .02, tall - .015, .62 + out, .035), (c, y + (.41 if row else 0), half - .62), slot=rng.randrange(3))
                x += w
        n = max(1, round((half - 1.75) / 1.25))
        for s in (-1, 1):
            for i in range(n):
                x = s * (1.75 + (half - 1.95) * (i + .5) / n)
                m.join(cartouche(.30, rng.randrange(40), 3), (x, y + .20, half))
    steps = 38
    run = (TIERS * STEP) / steps
    for i in range(steps):
        z, y, x = HALF + .55 - i * run, i * TIERS * RISE / steps, -1.12
        while x < 1.11:
            w = min(rng.uniform(.8, 1.3), 1.12 - x)
            if 1.12 - x - w < .3: w = 1.12 - x
            m.join(shell_block(w - .012, TIERS * RISE / steps + .01, run * 2.4 + rng.uniform(-.02, .01), .02), (x + w / 2, y, z - run * 2.4), slot=rng.randrange(3))
            x += w
    top, slope = TIERS * RISE, (TIERS * RISE) / (TIERS * STEP)
    for s in (-1, 1):
        for i in range(12):
            a, b = i / 12, (i + .985) / 12
            z0, z1 = HALF + .62 - a * TIERS * STEP, HALF + .62 - b * TIERS * STEP
            y0, y1 = a * top, b * top
            wedge = prism([(z1, y1 - .5), (z1, y1 + .22), (z0, y0 + .22), (z0, y0 - .5)][::-1], .32)
            m.join(wedge, (s * 1.29, 0, 0), (0, -90, 0), slot=rng.randrange(3))
    return m


def serpent():
    """A stylised feathered-serpent head that looks along +Z. Slots: 0 stone, 1 carving, 2 eye."""
    m = Mesh()
    def plate(points, w, slot=0, x=0): m.join(prism([(-z, y) for z, y in points][::-1], w, slot), (x, 0, 0), (0, 90, 0))
    plate([(0, 0), (.95, 0), (1.08, .10), (1.05, .2), (.55, .22), (.42, .30), (0, .30)], .50)
    plate([(0, .30), (.42, .32), (.55, .46), (.95, .50), (1.18, .46), (1.22, .60), (1.12, .74), (.9, .72), (.7, .84), (.4, .98), (0, .95)], .50)
    plate([(.85, .72), (1.1, .74), (1.16, .92), (1.02, 1.0), (.9, .88)], .30, 1)
    plate([(.3, .22), (1.25, .26), (1.42, .18), (1.44, .22), (1.28, .33), (.3, .32)], .14, 1)
    for s in (-1, 1):
        m.join(sphere(.10, 14, 8, 2), (s * .25, .72, .62), scale=(.6, 1, 1)).join(torus(.13, .028, 18, 6, 1), (s * .26, .72, .62), (0, 0, 90))
        for z in (.72, .88, 1.04): m.join(lathe([(0, -.13), (.035, 0), (0, .01)], 6, 1, False), (s * .19, .50, z))
        for k in range(4):
            a = .3 + k * .42
            m.join(tube([(s * .24, .62, .22), (s * (.30 + .04 * k), .62 + .34 * sin(a), .22 - .36 * cos(a) * .7), (s * (.34 + .04 * k), .62 + .58 * sin(a), .16 - .5 * cos(a))], [.055, .06, .012], 6, 1))
        m.join(stroke([(-.9, .1), (-.2, .1)], .05, .03, 1), (s * .25, 0, 0), (0, 90 * s, 0)) if s < 0 else m.join(stroke([(-.9, .1), (-.2, .1)][::-1], .05, .03, 1).bend(lambda x, y, z: (-x, y, z)), (.25, 0, 0), (0, 90, 0))
    return m


def temple():
    """The summit house. Slots: 0 to 2 stone, 3 carving, 4 dark inside."""
    m, w, d = Mesh(), 3.1, 2.9
    m.join(box(w + .5, .16, d + .5, .03, 1))
    gap = lambda x, y: abs(x) < .55 and y < 1.1
    for turn, width, open_ in ((0, w, gap), (180, w, None), (90, d - .02, gap), (270, d - .02, gap)):
        wall = block_wall(width, 1.3, .3, .26, .5, seed=5 + turn, opening=open_)
        for x in (-1, 1): wall.join(box(width / 2 - .55, 1.3, .2, slot=4), (x * (width / 4 + .275), 0, .12))
        m.join(wall, rotate((0, .16, (d if turn % 180 == 0 else w) / 2 - .3), (0, turn, 0)), (0, turn, 0))
    for turn, width, deep in ((0, w, d), (90, d, w), (180, w, d), (270, d, w)):
        part = Mesh().join(box(width + .16, .12, .3, .02, 1, 1), (0, 1.46, deep / 2 - .06)).join(box(width, .5, .3, slot=0), (0, 1.56, deep / 2 - .14)).join(box(width + .24, .14, .4, .03, 1, 2), (0, 2.04, deep / 2 - .08))
        for i in range(5): part.join(cartouche(.40, i * 3 + turn, 3, .05), (-width / 2 + (i + .5) * width / 5, 1.81, deep / 2 + .01))
        for i in range(7): part.join(prism([(-.13, 0), (.13, 0), (.13, .14), (.06, .14), (.06, .26), (-.06, .26), (-.06, .14), (-.13, .14)], .12, i % 3), (-width / 2 + (i + .5) * width / 7, 2.18, deep / 2 - .02))
        m.join(part, rot=(0, turn, 0))
    m.join(box(1.35, .16, .4, .02, 1, 1), (0, 1.2, d / 2 - .1))
    return m.join(box(w - .1, .1, d - .1, slot=0), (0, 2.02, 0)).join(box(w - .5, .02, d - .5, slot=4), (0, .16, 0))


def monolith():
    """A carved stela: a lord in a tall headdress between columns of glyphs. Slots: 0 stone, 1 carving."""
    m, w, h = Mesh(), .95, 3.0
    m.join(box(1.5, .22, 1.1, .05, 1)).join(box(w, h, .5, .07, 3).bend(lambda x, y, z: (x * (1 - .06 * y / h) + .015 * noise(x * 2, y * 2, z), y + .10 * cos(x * 2.2) * (y > h * .8), z)), (0, .2, 0))
    face = Mesh()
    for s in (-1, 1):
        for i in range(8): face.join(cartouche(.21, i * 5 + s + 2, 1, .03), (s * .34, .3 + i * .29, 0))
    face.join(prism([(-.12, 1.28), (.12, 1.28), (.14, 1.5), (.09, 1.62), (-.09, 1.62), (-.14, 1.5)], .12, 1)).join(prism([(-.17, .72), (.17, .72), (.2, 1.24), (-.2, 1.24)], .09, 1))
    face.join(prism([(-.24, 1.66), (.24, 1.66), (.27, 1.8), (.15, 1.86), (.2, 2.12), (0, 2.38), (-.2, 2.12), (-.15, 1.86), (-.27, 1.8)], .10, 1))
    for s in (-1, 1):
        face.join(prism([(s * .06 - .05, .3), (s * .06 + .05, .3), (s * .07 + .06, .72), (s * .07 - .06, .72)], .08, 1)).join(prism([(s * .05 - .025, 1.48), (s * .05 + .025, 1.48), (s * .05, 1.52)], .15, 0))
        face.join(stroke([(s * .19, 1.18), (s * .26, .95), (s * .12, .9)][::s], .07, .06, 1)).join(stroke([(s * .10, 1.9), (s * .22, 2.2), (s * .3, 2.45)][::s], .05, .05, 1))
    face.join(stroke([(-.05, 1.36), (.05, 1.36)], .02, .08, 0)).join(cartouche(.3, 8, 1, .06), (0, 1.0, .03))
    return m.join(face, (0, .2, .245))


def build(s):
    s.base(drop=["VolcanicMagmaCaldera", "SanctuaryBasaltPlinth", "CeremonialCauseway", "ElCastilloSanctuary", "VolcanicCrag_L", "VolcanicCrag_R",
                 "CausewayMonolith_L", "CausewayMonolith_R", "CalderaTree_L", "CalderaTree_R"],
           change={"VolcanicMagmaFlow": dict(patternScale=.75),
                   "MayanCarvedLimestone": dict(baseColor=[.46, .41, .33, 1], surfacePattern="venetianPlaster", patternScale=1.6, roughness=.9),
                   "AztecJadeGoldTrim": dict(baseColor=[.58, .47, .30, 1], metallic=0.0, roughness=.75, surfacePattern="venetianPlaster", patternScale=2.5),
                   "SacredAltarFlame": dict(emissive=[10.0, 3.6, .6]),
                   "ObsidianBasaltRock": dict(baseColor=[.075, .068, .072, 1], metallic=0.0, roughness=.7, surfacePattern="venetianPlaster", patternScale=1.2),
                   "CausewayCobbles": dict(baseColor=[.27, .25, .22, 1], surfacePattern="venetianPlaster", patternScale=2.0, roughness=.8),
                   "JungleCanopy": dict(baseColor=[.06, .17, .05, 1], doubleSided=True),
                   "JungleBark": dict(surfacePattern="none"),
                   "ArcticMoonRim": dict(position=[12, 15, 14], intensity=5.0),
                   "SummitAltarFireLight": dict(position=[.45, 7.9, -3.0], intensity=40.0, range=14.0),
                   "MagmaUpBounce_L": dict(position=[-7.2, .9, 2.4], intensity=30.0), "MagmaUpBounce_R": dict(position=[7.2, .9, 2.4], intensity=30.0),
                   "MayanCalderaCam": dict(position=[-1.6, 2.9, 11.4], target=[.1, 4.1, -5.2], focalLengthMM=24.0)})
    night_sky(s, 7, count=30)
    s.tool("environment_set", ambientIntensity=.12, exposureStops=-.55)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="kodak2383", filmGrain=.04, anamorphicGlare=.15, chromaticAberration=.05, vignetteIntensity=.26)
    s.material("LimestoneWorn", (.36, .33, .28), .92, surfacePattern="venetianPlaster", patternScale=2.2)
    s.material("LimestoneMossy", (.15, .19, .09), .97, surfacePattern="venetianPlaster", patternScale=2.4)
    s.material("DarkJoint", (.05, .045, .04), .95)
    s.material("LavaStream", (.9, .2, .03), .5, emissive=[6.0, 1.3, .10])
    s.material("LeafBright", (.13, .30, .07), .55, doubleSided=True)
    s.material("Obsidian", (.02, .02, .025), .08)
    s.material("Bronze", (.32, .20, .09), .4, .9)
    stone = ["MayanCarvedLimestone", "LimestoneWorn", "LimestoneMossy", "AztecJadeGoldTrim", "DarkJoint"]
    floor_, turn, at = .62, 14, (0, .62, -6.2)

    s.mesh("ElCastilloSanctuary", side(), stone, at, (0, turn, 0))
    for i in (1, 2, 3): s.instance("ElCastilloSanctuary", f"ElCastilloSide_{i}", at, (0, turn + 90 * i, 0))
    place = lambda x, y, z, a=0: tuple(p + q for p, q in zip(rotate((x, y, z), (0, turn + a, 0)), at))
    top = TIERS * RISE
    s.mesh("SummitFloor", paved(3.9, 3.9, .55, 3).join(box(3.0, .1, 3.0, slot=0), (0, -.14, 0)), stone[:3], place(0, top + .0, 0), (0, turn, 0))
    s.mesh("SummitTemple", temple(), stone, place(0, top, -.15), (0, turn, 0))
    s.mesh("SerpentHead_1", serpent(), [stone[0], stone[3], "Obsidian"], place(-1.29, .12, 6.15), (0, turn, 0), .62)
    s.instance("SerpentHead_1", "SerpentHead_2", place(1.29, .12, 6.15), (0, turn, 0), .62)
    for i, (x, z, a) in enumerate(((1.29, 6.15, 90), (-1.29, 6.15, 90), (1.29, 6.15, 270), (-1.29, 6.15, 270))): s.instance("SerpentHead_1", f"SerpentHead_{i + 3}", place(x, .12, z, a), (0, turn + a, 0), .62)
    s.mesh("SummitBrazier_1", brazier(.75, .24), ["Bronze", "DarkJoint", "SacredAltarFlame"], place(-.85, top + .02, 1.72)); s.instance("SummitBrazier_1", "SummitBrazier_2", place(.85, top + .02, 1.72), (0, 90, 0))
    s.instance("SummitBrazier_1", "InnerAltarFire", place(0, top + .12, -.1), (0, 40, 0), 1.1)
    s.instance("SummitBrazier_1", "CausewayFire_L", (-2.15, floor_, 1.15), (0, 40, 0), 1.7); s.instance("SummitBrazier_1", "CausewayFire_R", (2.15, floor_, 1.15), (0, 160, 0), 1.7)
    s.tool("object_add_light", name="CausewayFireLight_L", kind="point", position=[-2.15, 2.3, 1.2], color=[1, .5, .15], intensity=9.0, range=8.0, castsShadows=True)
    s.tool("object_add_light", name="CausewayFireLight_R", kind="point", position=[2.15, 2.3, 1.2], color=[1, .5, .15], intensity=9.0, range=8.0, castsShadows=True)

    wall = Mesh()
    rng = random.Random(8)
    for a, w in ((0, 16.4), (90, 16.4), (180, 16.4), (270, 16.4)):
        part, rows = Mesh(), ((0, .42), (.42, .30))
        for y, h in rows:
            x = -w / 2
            while x < w / 2 - .01:
                b = rng.uniform(.6, 1.2)
                if w / 2 - x - b < .5: b = w / 2 - x
                part.join(shell_block(b - .02, h - .015, .8 + rng.uniform(-.04, .02) + (.05 if y else 0), .04), (x + b / 2, y - .10, w / 2 - .8), slot=rng.randrange(3)); x += b
        wall.join(part, rot=(0, a, 0))
    s.mesh("SanctuaryBasaltPlinth", wall, stone[:3], (0, 0, -6.2))
    s.mesh("SanctuaryFloor", paved(15.6, 15.6, 1.0, 12, 3, .035, .025, lambda x, z: max(abs(x), abs(z)) > 4.6).join(box(15.6, .4, 15.6), (0, -.48, 0)), ["CausewayCobbles", stone[1], stone[2]], (0, floor_, -6.2))
    path = paved(3.1, 10.4, .72, 4, 3, .03, .025)
    for x in (-1, 1):
        z = -5.2
        while z < 5.15:
            b = rng.uniform(.55, 1.0)
            path.join(shell_block(b - .02, .95, .42 + rng.uniform(-.03, .02), .04), (x * 1.42, -.70, z + b / 2), (0, 90 * x, 0), slot=rng.randrange(3)); z += b
    s.mesh("CeremonialCauseway", path, ["CausewayCobbles", stone[1], stone[2]], (0, floor_ - .02, 7.1))
    s.mesh("CausewayMonolith_L", monolith(), [stone[1], stone[3]], (-3.3, floor_, .95), (0, 10, 0)); s.instance("CausewayMonolith_L", "CausewayMonolith_R", (3.3, floor_, .95), (0, -10, 0))

    def basalt(x, z):
        flow = abs(noise(x * .13 + 2, z * .13, 0, 3) + .35 * noise(x * .37, z * .37, 0, 5))
        near = smoothstep(1.6, 3.4, abs(x)) if z > 1.5 else 1
        shelf = smoothstep(9.6, 12.5, max(abs(x), abs(z + 6.2)))
        h = -.50 + 1.05 * smoothstep(.05, .20, flow) * (.35 + .65 * shelf) * near + .30 * fbm(x * .5, z * .5, 0, 4, 9)
        return h + .8 * shelf * smoothstep(.2, .6, flow) + smoothstep(16, 45, hypot(x, z + 6)) * 1.6 * ridged(x * .06, z * .06, 0, 4, 2)
    s.mesh("VolcanicMagmaCaldera", heightfield(170, 120, lambda x, z: .10 * noise(x * .3, z * .3), 20, 14), "VolcanicMagmaFlow", (0, -.06, -30))
    s.mesh("CalderaGround", heightfield(80, 60, lambda x, z: basalt(x, z - 16), 56, 44), "ObsidianBasaltRock", (0, 0, -16))
    s.modifier("CalderaGround", "subdivide", levels=1); s.modifier("CalderaGround", "displace", strength=.16, noiseScale=1.5, octaves=5, seed=4)
    def cone(x, z):
        r = hypot(x, z) / 24
        gully = ridged(atan2(z, x) * 1.9, r * 2.2, 0, 5, 6)
        h = 17 * max(0, 1 - r) ** 1.55 * (1 + .16 * (gully - .5) * smoothstep(.05, .3, r)) + 1.2 * fbm(x * .2, z * .2, 0, 4, 3) * (1 - r)
        return min(h, 13.4 + .5 * noise(x, z)) - 2.4 * smoothstep(3.0, 1.4, hypot(x, z)) - .4
    def stream(x, y, z, steep):
        r, a = hypot(x, z), atan2(z, x)
        if r < 2.3: return 1
        for start, wide in ((1.25, .9), (2.05, .6), (.55, .5)):
            if abs((a - start - .28 * noise(r * .30, start * 5) - .10 * noise(r * .9, start * 3)) * r) < wide * .42 * (1 - r / 26) and r < 20: return 1
        return 0
    s.mesh("VolcanicCrag_L", heightfield(48, 48, cone, 46, 46, stream), ["ObsidianBasaltRock", "LavaStream"], (-33, -1.5, -70), (0, 0, 0), (2.0, 2.0, 2.0)); s.modifier("VolcanicCrag_L", "subdivide", levels=1)
    s.mesh("VolcanicCrag_R", mountain(44, 26, 11, 7, 30, 1.2, 2.0), ["ObsidianBasaltRock"] * 3, (24, -1.0, -36)); s.modifier("VolcanicCrag_R", "subdivide", levels=1)
    s.tool("object_add_light", name="CraterGlow", kind="point", position=[-33, 29.5, -70], color=[1, .35, .08], intensity=500.0, range=50.0, castsShadows=False)

    leaf = ["JungleBark", "LeafBright", "JungleCanopy"]
    s.mesh("CalderaTree_L", light_tree(height=5.4, seed=6, leaves=1900, leaf=.25, spread=.42, trunk=.17), leaf, (-7.0, floor_ - .05, .2))
    for i, (name, x, z, k) in enumerate((("CalderaTree_R", 7.1, .3, .95), ("CalderaTree_3", -7.4, -5.5, 1.1), ("CalderaTree_4", 7.5, -6.0, 1.15), ("CalderaTree_5", -7.2, -11.5, 1.2), ("CalderaTree_6", 7.4, -12.2, 1.1))): s.instance("CalderaTree_L", name, (x, floor_ - .05, z), (0, 80 * i + 40, 0), k)
    for i, (x, z, k) in enumerate(((-7.0, .2, .97), (7.1, .3, .92), (-7.4, -5.5, 1.07), (7.5, -6.0, 1.12), (-7.2, -11.5, 1.16), (7.4, -12.2, 1.07))): s.instance("CalderaTree_L", f"CalderaCanopy_{i + 1}", (x, floor_ - .05, z), (0, 80 * i + 150, 0), k)
    s.mesh("Fern_1", palm(.12, 4, 7, .66), ["JungleBark", "LeafBright"], (-6.0, floor_, 1.2))
    s.mesh("JungleBush_1", bush(.42, 4, 420, .11), leaf, (-5.3, floor_ - .03, .9))
    spots = [(rng.choice((-1, 1)) * rng.uniform(5.7, 7.6), rng.uniform(-9, 1.4)) for _ in range(26)] + [(x, rng.uniform(.9, 1.5)) for x in (-6.8, -4.6, 4.7, 5.6, 6.6)]
    for i, (x, z) in enumerate(spots): s.instance(("Fern_1", "JungleBush_1")[i % 2], f"Undergrowth_{i}", (x, floor_ - .03, z), (0, 73 * i, 0), rng.uniform(.6, 1.25))
    for i in range(16):
        t, x = rng.randrange(1, TIERS), rng.choice((-1, 1)) * rng.uniform(1.8, 4.6)
        half = HALF - t * STEP
        if abs(x) < half - .2: s.instance("Fern_1", f"TierFern_{i}", place(x, t * RISE - .02, half + .22, 90 * rng.choice((0, 0, 0, 3, 1))), (0, 50 * i, 0), rng.uniform(.4, .75))
    s.mesh("LavaRock_1", rock(.5, 9, 14, .5), "ObsidianBasaltRock", (-3.2, .1, 6.6))
    for i in range(38):
        x, z = rng.choice((-1, 1)) * rng.uniform(2.6, 11), rng.uniform(2.6, 9.5)
        s.instance("LavaRock_1", f"LavaRock_{i + 2}", (x, basalt(x, z) + .02, z), (rng.uniform(0, 40), rng.uniform(0, 360), 0), rng.uniform(.25, 1.3))
