"""The Treasury of Petra cut into a rose sandstone cliff, seen from the canyon mouth,
with a silk-road tent, a laden camel and carved stones in the sand."""
from scenes.parts_ancient import *

W = 5.7


def facade():
    """Slots: 0 stone, 1 trim, 2 shade, 3 glow. The lower wall face is Z = 0 and the columns stand in front of it."""
    m = Mesh()
    m.join(box(12.2, .28, 3.0, .04, 1), (0, 0, .75)).join(box(11.8, .28, 2.7, .04, 1), (0, .28, .7))
    y0, y1 = .56, 5.9
    m.join(arch_panel(1.9, 3.9, 3.0, y1 - y0, .8, .0, 6, 0, .12), (0, y0, -.4)).join(slab(2, 4, 2, -.02), (0, y0, -.75))
    m.join(arch_panel(1.2, 3.0, 2.4, 4.4, .2, .0, 4, 0, .05), (0, y0, -.7)).join(slab(1.2, 3.0, 3), (0, y0, -.74))
    m.join(frame_trim(2.3, 4.15, .18, .12, 1), (0, y0, 0)).join(pediment(2.7, .5, .3, 1), (0, y0 + 4.25, .08))
    for x in (-1, 1):
        m.join(box(W - 1.5, y1 - y0, 1), (x * (W + 1.5) / 2, y0, -.5))
        for k, w in ((2.1, 1.0), (3.83, 1.2)):
            m.join(frame_trim(w, 3.2, .12, .1, 1), (x * k, y0 + .7, 0)).join(box(w + .15, .12, .16, .02, 1, 1), (x * k, y0 + .58, .05))
        m.join(rider(), (x * 3.83, y0 + .78, .0), (0, 0, 0), (x * 1.05, 1.05, 1.0))
        for k in range(4): m.join(box(.6 - k * .12, .2, .1, .03, 1, 1), (x * 2.1, y0 + 1.0 + k * .55, .02))
    m.join(entablature(11.4, 1.0, .95, 1, .17), (0, y1, 1.0)).join(box(11.4, 1.0, 1.3), (0, y1, .1))
    m.join(box(11.2, .75, 1.6, .03, 1), (0, y1 + 1.0, .55)).join(pediment(7.0, 1.05, .9, 1), (0, y1 + 1.02, 1.05))
    y2 = y1 + 1.75
    m.join(box(11.2, .25, 1.7, .04, 1, 1), (0, y2, .6)).join(box(11.4, 5.4, .6), (0, y2, -.6))
    y2 += .25
    m.join(lathe([(0, 0), (1.5, 0), (1.5, .25), (1.28, .3), (1.22, 2.9), (0, 2.9)], 40, 0, crease=30), (0, y2, .35))
    m.join(lathe([(1.2, 2.86), (1.55, 2.86), (1.55, 3.05), (1.5, 3.08), (1.5, 3.3), (1.72, 3.38), (1.78, 3.52), (0, 3.52)], 40, 1, crease=25), (0, y2, .35))
    m.join(lathe(spline([(1.7, 3.52), (1.2, 3.72), (.75, 4.05), (.42, 4.5), (.3, 4.8)], 3) + [(.45, 4.84), (.5, 4.98), (.32, 5.02), (0, 5.02)], 40, 0, crease=60), (0, y2, .35)).join(urn(1.35, 1), (0, y2 + 5.0, .35))
    for a in (-55, 0, 55): m.join(arch_trim(.62, 1.9, .08, .06, .0, 5, 1), rotate((0, y2 + .45, 1.25), (0, a, 0))[:2] + (rotate((0, 0, 1.25), (0, a, 0))[2] + .35,), (0, a, 0))
    for x in (-1, 1):
        m.join(box(2.7, 2.9, 1.1), (x * 4.05, y2, .0)).join(frame_trim(1.3, 2.0, .1, .08, 1), (x * 4.05, y2 + .35, .55))
        m.join(entablature(3.1, .62, 1.3, 1, .13), (x * 4.05, y2 + 2.9, .25))
        m.join(pediment(3.0, 1.25, 1.3, 1, -x), (x * 5.55, y2 + 3.52, .25))
        m.join(urn(.8, 1), (x * 5.35, y2 + 3.6, .3))
    return m


def rosette(r, petals=8):
    m = Mesh()
    for i in range(petals):
        a = 360 * i / petals
        m.join(sphere(r * .3, 8, 4, 1), rotate((0, r * .62, 0), (0, 0, a)), (0, 0, a), (.75, 1.25, .35))
    return m.join(sphere(r * .28, 10, 5, 1), scale=(1, 1, .6))


def figure(h):
    """A weathered robed statue in relief."""
    body = spline([(.17, 0), (.15, .12), (.11, .35), (.10, .5), (.135, .66), (.14, .76), (.05, .83), (.045, .85), (.068, .9), (.062, .96), (0, 1.0)], 2)
    m = lathe([(0, 0)] + [(r * h, y * h) for r, y in body], 16, 1, crease=180).bend(lambda x, y, z: (x * (1 + .06 * sin(9 * atan2(z, x)) * (y < h * .6)), y, z * .6))
    m.join(tube([(.13 * h, .74 * h, 0), (.2 * h, .56 * h, .04 * h), (.08 * h, .48 * h, .1 * h)], .032 * h, 7, 1)).join(tube([(-.13 * h, .74 * h, 0), (-.23 * h, .62 * h, .05 * h), (-.24 * h, .82 * h, .07 * h)], .032 * h, 7, 1))
    return m.join(box(.42 * h, .06 * h, .3 * h, .02, 1, 1), (0, -.05 * h, 0))


def rider():
    """A worn relief of a horse and its groom."""
    m = Mesh()
    def limb(points): m.join(tube([(x, y, .02) for x, y, _ in points], [r for *_, r in points], 8, 1), scale=(1, 1, .6))
    limb([(-.38, 1.12, .1), (-.2, 1.15, .2), (.08, 1.12, .19), (.26, 1.2, .2), (.34, 1.35, .12)]); limb([(.26, 1.25, .16), (.38, 1.55, .11), (.42, 1.72, .09), (.52, 1.66, .07), (.62, 1.55, .05)])
    for x, k in ((-.34, -.05), (-.22, .1), (.2, .02), (.32, .16)): limb([(x, 1.05, .09), (x + k, .6, .05), (x + k * .5, .1, .04), (x + k * .5 + .05, .03, .05)])
    limb([(-.42, 1.18, .04), (-.54, .95, .06), (-.52, .6, .03)])
    return m.join(figure(1.65), (.02, .05, .08), scale=(.8, 1, .6))


def stele():
    m = prism([(-.62, 0), (.62, 0), (.62, 1.55), *[(.62 * cos(pi * i / 12), 1.55 + .36 * sin(pi * i / 12)) for i in range(1, 12)], (-.62, 1.55)], .26, 0)
    m.join(stroke([(-.54, .08), (-.54, 1.53), *[(-.54 * cos(pi * i / 10), 1.53 + .3 * sin(pi * i / 10)) for i in range(1, 10)], (.54, 1.53), (.54, .08)], .035, .016), (0, 0, .13))
    for r in range(4):
        m.join(stroke([(-.52, .34 + r * .33), (.52, .34 + r * .33)], .018, .012), (0, 0, .13))
        for c in range(4): m.join(glyph(r * 5 + c * 3 + (r * c) % 4, .24, .014), (-.375 + c * .25, .385 + r * .33 if r < 3 else 1.375, .13), scale=(.85, 1 if r < 3 else .75, 1))
    m.join(sphere(.1, 14, 7), (0, 1.70, .13), scale=(1, 1, .4))
    for x in (-1, 1): m.join(prism([(0, -.05), (.34, .0), (.36, .06), (0, .06)] if x > 0 else [(0, .06), (-.36, .06), (-.34, 0), (0, -.05)], .03), (x * .1, 1.70, .13))
    return m


def build(s):
    s.base(drop=["PetraSandFloor", "SiqCanyonMesaL", "SiqCanyonMesaR", "PetraAlKhazneh", "SilkRoadOasisTent", "HieroglyphDesertObelisk", "HieroglyphSteleFG", "PetraTorchL", "PetraTorchR"],
           change={"HieroglyphLimestone": dict(baseColor=[.52, .34, .20, 1], surfacePattern="venetianPlaster", patternScale=2.2),
                   "SaharaErgRipples": dict(baseColor=[.60, .34, .19, 1], patternScale=1.5, roughness=.8),
                   "PetraRoseSandstone": dict(baseColor=[.50, .19, .115, 1], patternScale=.9, surfacePattern="venetianPlaster", roughness=.85),
                   "PetraCarvedFrieze": dict(baseColor=[.60, .26, .16, 1], surfacePattern="venetianPlaster", patternScale=1.1, roughness=.75),
                   "SiqCanyonWallRock": dict(baseColor=[.40, .13, .075, 1], surfacePattern="venetianPlaster", patternScale=.7, roughness=.92),
                   "CaravanSilkTapestry": dict(patternScale=1.6),
                   "SanctuaryTorchGlow": dict(emissive=[1.0, .42, .10], emissiveStrength=.45),
                   "OasisLanternWarm": dict(emissiveStrength=3.0),
                   "SiqRakingDesertSun": dict(position=[13, 22, 18], target=[0, 5, -15], intensity=7.5, color=[1, .78, .5]),
                   "TentLanternLight": dict(position=[-4.5, 1.7, 2.4], intensity=12.0),
                   "SteleWarmFill": dict(intensity=6.0),
                   "PetraSiqCam": dict(position=[.35, 1.9, 11.6], target=[0, 5.6, -14.5], focalLengthMM=25.0)})
    s.tool("configure_atmosphere", fogDensity=.003, fogColor=[.80, .48, .30], fogHeightFalloff=.08, fogBaseHeight=2.0, fogStartDistance=16.0, fogMaxOpacity=.35)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="kodak2383", filmGrain=.04, anamorphicGlare=.15, chromaticAberration=.04, vignetteIntensity=.25)
    s.tool("environment_set", ambientIntensity=.45, exposureStops=-.35)
    s.material("RockPale", (.50, .21, .13), .92, surfacePattern="venetianPlaster", patternScale=.8)
    s.material("RockDark", (.30, .085, .055), .92, surfacePattern="venetianPlaster", patternScale=.8)
    s.material("RockOchre", (.45, .185, .09), .92, surfacePattern="venetianPlaster", patternScale=.8)
    s.material("DoorGlow", (.012, .004, .002), 1.0, emissive=[.012, .003, .001])
    s.material("DeepShade", (.10, .04, .03), .95)
    s.material("TentStripe", (.10, .13, .30), .8, doubleSided=True)
    s.material("TentLining", (.52, .20, .10), .85, doubleSided=True, surfacePattern="knittedFabric", patternScale=3.0)
    s.material("TentCloth", (.55, .06, .08), .8, doubleSided=True, surfacePattern="knittedFabric", patternScale=3.0)
    s.material("Cord", (.45, .33, .18), .9)
    s.material("CamelCoat", (.33, .18, .085), .95)
    s.material("DarkEye", (.02, .015, .01), .1)
    s.material("Terracotta", (.42, .17, .09), .75)
    s.material("DryLeaf", (.24, .26, .09), .7, doubleSided=True)
    s.material("Coal", (.03, .025, .022), .95)
    s.material("Fire", (1, .6, .2), .5, emissive=[7, 2.5, .4])
    rock_, rose, trim = "SiqCanyonWallRock", "PetraRoseSandstone", "PetraCarvedFrieze"
    cz = -17.0

    s.mesh("PetraAlKhazneh", facade(), [rose, trim, "DeepShade", "DoorGlow"], (0, 0, cz))
    s.mesh("TreasuryColumn_1", leaf_column(5.34, .40), trim, (1.45, .56, cz + 1.25))
    s.mesh("FriezeRosette_1", rosette(.17), [rose, trim], (-5.11, 6.45, cz + 1.49))
    for i in range(1, 15): s.instance("FriezeRosette_1", f"FriezeRosette_{i + 1}", (-5.11 + i * .73, 6.45, cz + 1.49))
    s.instance("FriezeRosette_1", "GableRosette", (0, 7.32, cz + 1.52), scale=1.9)
    s.mesh("Statue_1", figure(1.5), [rose, trim], (0, 8.6, cz + 1.68))
    for i, x in enumerate((-4.05, 4.05)): s.instance("Statue_1", f"Statue_{i + 2}", (x, 8.6, cz + .66), (0, 12 * (1 if x > 0 else -1), 0), 1.1)
    for i, x in enumerate((-1.45, 3.1, -3.1, 5.1, -5.1)): s.instance("TreasuryColumn_1", f"TreasuryColumn_{i + 2}", (x, .56, cz + 1.25))
    for i, x in enumerate((2.95, 5.15, -2.95, -5.15)): s.instance("TreasuryColumn_1", f"UpperColumn_{i + 1}", (x, 7.9, cz + .72), (0, 0, 0), (.62, .543, .62))
    for i, a in enumerate((-78, -28, 28, 78)):
        s.instance("TreasuryColumn_1", f"TholosColumn_{i + 1}", (1.3 * sin(a * pi / 180), 8.15, cz + .35 + 1.3 * cos(a * pi / 180)), (0, a, 0), (.52, .508, .52))

    def beds(m, across, seed):
        """Colour the rock in the thin wavy layers of the Siq."""
        for k, f in enumerate(m.faces):
            m.slots[k] = (0, 0, 1, 0, 2, 0, 0, 3, 0, 1, 0, 0, 2, 0, 3, 0)[(k // across + seed) % 16]
        return m
    strata = [rock_, "RockPale", "RockDark", "RockOchre"]
    back = beds(cliff(46, 25, 4, 84, 44, .12, 2.2), 84, 3)
    keep = []
    for f in back.faces:
        c = [sum(back.points[i][k] for i in f) / len(f) for k in (0, 1)]
        keep.append(not (abs(c[0]) < W + .5 and c[1] < 14.5))
    back.faces, back.slots, back.smooth = ([v for v, k in zip(values, keep) if k] for values in (back.faces, back.slots, back.smooth))
    s.mesh("CliffBehindTreasury", back, strata, (0, -.4, cz + .4))
    line = [(W + .2, -.5 + 14.8 * i / 26) for i in range(26)] + [((W + .2) * (1 - i / 10), 14.3) for i in range(21)] + [(-W - .2, 14.3 - 14.8 * i / 26) for i in range(1, 27)]
    reveal = moulding(line, [(0, -.9), (0, -.2), (0, .5), (0, 1.2), (0, 1.9), (0, 2.6), (-.05, 3.1), (-.3, 3.2), (-.6, 2.85), (-.9, 2.3), (-1.3, 1.6), (-1.7, .9), (-2.2, .0), (-2.8, -.9)], 0, smooth=True)
    reveal.bend(lambda x, y, z: (x + .18 * fbm(y * .6, z * .6, 1) * (1 if z > 0 else 0), y + .18 * fbm(x * .6, z * .6, 2) * (1 if z > 0 else 0), z))
    s.mesh("CliffReveal", reveal, rose, (0, 0, cz)); s.modifier("CliffReveal", "displace", strength=.42, noiseScale=.8, octaves=5, seed=9)
    s.modifier("CliffBehindTreasury", "subdivide", levels=1); s.modifier("CliffBehindTreasury", "displace", strength=.35, noiseScale=.9, octaves=6, seed=5)
    s.mesh("SiqCanyonMesaL", beds(cliff(36, 21, 9, 78, 40, .16, 3.0), 78, 8), strata, (-9.4, -.5, -2.0), (0, 82, 0))
    s.modifier("SiqCanyonMesaL", "subdivide", levels=1); s.modifier("SiqCanyonMesaL", "displace", strength=.32, noiseScale=.9, octaves=6, seed=21)
    s.instance("SiqCanyonMesaL", "SiqCanyonMesaR", (10.2, -.5, -5.0), (0, -80, 0), (1, .94, 1))

    def sand(x, z):
        side = smoothstep(4.5, 11, abs(x))
        return .9 * side + .22 * fbm(x * .22, z * .22, 0, 4, 6) * (.25 + side)
    s.mesh("PetraSandFloor", heightfield(40, 46, sand, 44, 48), "SaharaErgRipples", (0, -.02, -4)); s.modifier("PetraSandFloor", "subdivide", levels=1)
    way = paved(3.6, 17, .85, 4, 3, .05, .03, lambda x, z: noise(x * .7, z * .5, 3) > -.32)
    s.mesh("ProcessionalWay", way.bend(lambda x, y, z: (x + .35 * sin(z * .3), y + .03 + .05 * noise(x * .6, z * .6, 8), z)), [trim, rose, "HieroglyphLimestone"], (.2, .0, -5.2))
    s.mesh("Scree_1", rock(.45, 3, 14, .4), rock_, (-6.6, .5, -8.5))
    rng = random.Random(4)
    for i in range(46):
        side = rng.choice((-1, 1))
        near = rng.random() < .35
        x, z = side * (rng.uniform(4.6, 7.6) if not near else rng.uniform(2.6, 6.5)), rng.uniform(-14.5, 7.5)
        k = rng.uniform(.15, .3) if near else rng.uniform(.3, 1.7)
        if x < 0 and -1 < z < 6: continue
        s.instance("Scree_1", f"Scree_{i + 2}", (x, sand(x, z + 4) + .08 * k, z), (rng.uniform(-20, 20), rng.uniform(0, 360), rng.uniform(-20, 20)), k)

    s.mesh("SilkRoadOasisTent", tent(), ["TentCloth", "CaravanSilkTapestry", "CarvedBrassPole", "Cord", "TentLining"], (-4.75, .1, 1.7), (0, 34, 0))
    s.mesh("TentRug", rug(3.3, 2.3), ["CaravanSilkTapestry", "Cord"], (-4.55, .1, 1.95), (0, 34, 0))
    pillow = sphere(.3, 20, 10).bend(lambda x, y, z: (x * 1.25, y * .55, z * .9))
    s.mesh("TentPillow_1", pillow, "TentStripe", (-5.7, .29, 2.0), (0, 20, 12))
    for i, (x, z, a) in enumerate(((-5.1, .75, 70), (-4.4, .65, 30), (-5.6, 1.3, 100))): s.instance("TentPillow_1", f"TentPillow_{i + 2}", (x, .29, z), (0, a, 8))
    lamp = cylinder(.09, .22, 12, slot=1)
    for p, turn in around(6, .11): lamp.join(box(.014, .24, .014), (p[0], -.01, p[2]), (0, turn, 0))
    lamp.join(lathe([(0, -.04), (.13, -.04), (.13, -.01), (0, -.01)], 6, 0, False)).join(lathe([(0, .23), (.14, .23), (.09, .32), (.02, .42), (0, .42)], 6, 0, False)).join(tube([(0, .4, 0), (0, 1.0, 0)], .006, 4))
    s.mesh("TentLantern", lamp, ["CarvedBrassPole", "OasisLanternWarm"], (-4.35, 1.5, 2.3))
    table = lathe([(0, .3), (.34, .3), (.36, .33), (.34, .33), (.32, .315), (0, .315)], 32, 0)
    for p, turn in around(6, .2): table.join(tube([(p[0], 0, p[2]), (-p[0] * .5, .3, -p[2] * .5)], .014, 6))
    pot = lathe(spline([(.05, 0), (.10, .05), (.105, .11), (.05, .18), (.035, .21), (.05, .23)], 3) + [(.02, .26), (.012, .3), (0, .31)], 20)
    pot.join(tube([(.09, .07, 0), (.15, .1, 0), (.17, .2, 0)], [.018, .013, .009], 6)).join(tube([(-.05, .2, 0), (-.14, .2, 0), (-.15, .1, 0), (-.09, .06, 0)], .008, 6))
    table.join(pot, (0, .32, 0))
    for p, _ in around(4, .23): table.join(lathe([(0, 0), (.022, 0), (.03, .05), (.026, .05), (0, .01)], 10), (p[0], .32, p[2]))
    s.mesh("TeaTable", table, "CarvedBrassPole", (-3.75, .12, 2.75))
    s.mesh("Jar_1", jar(.8, 0, 1), ["Terracotta", "HieroglyphLimestone"], (-2.35, .06, 1.1))
    for i, (x, z, k) in enumerate(((-2.0, .7, .7), (-2.65, .65, .55), (4.6, 3.6, .8), (4.95, 3.2, .6))): s.instance("Jar_1", f"Jar_{i + 2}", (x, .06, z), (0, 70 * i, 0), k)
    s.mesh("CaravanCamel_1", camel(), ["CamelCoat", "CaravanSilkTapestry", "Cord", "DarkEye"], (3.0, .03, -3.6), (0, -58, 0))
    s.instance("CaravanCamel_1", "CaravanCamel_2", (4.9, .1, -5.6), (0, -40, 0), .96)

    s.mesh("HieroglyphDesertObelisk", obelisk(5.4, .72, 0, 0, 9), "HieroglyphLimestone", (5.9, .15, -.6), (0, -20, 0))
    s.mesh("HieroglyphSteleFG", stele(), "HieroglyphLimestone", (4.0, -.08, 4.6), (-4, -26, 1.5))
    s.mesh("PetraTorchL", brazier(1.8, .36), ["CarvedBrassPole", "Coal", "Fire"], (-3.2, .02, -11.8)); s.instance("PetraTorchL", "PetraTorchR", (3.2, .02, -11.8), (0, 120, 0))
    s.mesh("DesertBush_1", bush(.42, 5, 420, .10, .9, 1), ["Cord", "DryLeaf"], (-6.8, .55, -4.4))
    for i, (x, z, k) in enumerate(((6.9, -8.0, 1.2), (-6.4, -11.5, 1), (5.0, 1.9, .6), (-2.6, 5.4, .55), (7.2, 2.4, 1.1), (-6.2, -1.6, .8), (2.7, 6.4, .5))): s.instance("DesertBush_1", f"DesertBush_{i + 2}", (x, sand(x, z + 4) - .02, z), (0, 60 * i, 0), k)
