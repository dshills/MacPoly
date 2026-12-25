from scenes.parts_violin import *
from scenes.SculptedVaseStudio import chisel
from scenes.parts_landmark import night_sky

MM = .0031


def gothic(half, spring, n=30):
    """A pointed opening, from its right foot to its left foot."""
    r = half * 1.72
    top = acos((r - half) / r)
    side = [(half, spring * i / 6) for i in range(6)] + [(half - r + r * cos(top * i / n), spring + r * sin(top * i / n)) for i in range(n + 1)]
    return side + [(-x, y) for x, y in reversed(side[:-1])]


def inside(x, y, half, spring):
    r = half * 1.72
    return abs(x) < half and (y < spring or hypot(abs(x) + r - half, y - spring) < r)


def arch_stones(half, spring, wide, depth, count=25):
    """Cut stones round the opening, in two stone tones."""
    rng, m = random.Random(6), Mesh()
    a, b = resample(gothic(half, spring), count * 4 + 1), resample(gothic(half + wide, spring), count * 4 + 1)
    for i in range(count):
        shape = ccw(b[i * 4:i * 4 + 5] + a[i * 4:i * 4 + 5][::-1])
        stone = plate(offset(shape, -.007), depth + rng.uniform(-.008, .012), .014, steps=2, crease=40)
        m.join(Mesh().join(stone, rot=(90, 0, 0)), (0, 0, -depth / 2), slot=rng.randrange(2))
    return m


def candle():
    """A pillar with a melted rim and runs of wax on a brass dish. Slots: 0 wax, 1 wick, 2 flame, 3 brass."""
    m = lathe(turned([(0, 0), (.20, 0)], [(.20, 0), (.215, .012), (.225, .032), (.215, .036)], [(.215, .036), (.19, .018), (.15, .016)], [(.15, .016), (0, .016)]), 40, 3)
    def melt(x, y, z):
        a = atan2(z, x)
        k, w = smoothstep(.36, .46, y) * (.016 * sin(3 * a + 1) + .01 * sin(5 * a)), 1 + .012 * sin(4 * a + y * 9)
        return (x * w, y + k, z * w)
    m.join(lathe(turned([(.132, .016), (.13, .2), (.127, .43)], [(.127, .43), (.122, .447), (.112, .447)], [(.112, .447), (.09, .418), (.03, .405), (0, .405)], steps=2), 36, 0).bend(melt))
    rng = random.Random(3)
    for k in range(7):
        a, l = k * .9 + rng.uniform(-.2, .2), rng.uniform(.10, .33)
        m.join(tube([((.126 + .004 * j / 6) * cos(a + .03 * j), .45 - l * j / 6, (.126 + .004 * j / 6) * sin(a + .03 * j)) for j in range(7)], [.008, .010, .009, .008, .009, .013, .006], 7))
    m.join(tube([(0, .40, 0), (.002, .43, 0), (.008, .455, 0)], .005, 8, 1))
    return m.join(lathe(turned([(0, .445), (.018, .465), (.026, .495), (.018, .54), (.007, .585), (0, .61)], steps=4), 24, 2, crease=90))


def shaving(turns_, radius, wide):
    """A curl of planed wood."""
    m, rows, n = Mesh(), [], int(turns_ * 14)
    for i in range(n + 1):
        a, r = tau * turns_ * i / n - pi / 2, radius * lerp(1, .55, i / n)
        rows.append([(wide * k + .05 * i / n, radius + r * sin(a), r * cos(a)) for k in (-.5, 0, .5)])
    m.grid(rows)
    return m


def lamp():
    """Slots: 0 brass, 1 bulb, 2 cord."""
    m = lathe(turned([(.30, 0), (.298, .02), (.26, .11), (.17, .19), (.085, .225)], [(.085, .225), (.07, .24), (.065, .30), (.05, .32), (.012, .33)], steps=3), 28)
    m.join(lathe([(.08, .215), (.165, .182), (.253, .105), (.29, .018), (.30, 0)], 28)).join(torus(.30, .008, 28, 6))
    m.join(sphere(.062, 16, 10, 1), (0, .10, 0)).join(cylinder(.03, .08, 20), (0, .145, 0))
    return m.join(cylinder(.008, 2, 10, slot=2), (0, .32, 0))


def music():
    """Two pages of a score. Slots: 0 paper, 1 ink."""
    rng = random.Random(12)
    def page(x, z): return .004 + .010 * smoothstep(.25, .46, abs(x)) + .003 * sin(x * 9 + z * 5)
    m = heightfield(.92, .62, page, 24, 10)
    for block in range(2):
        for row in range(5):
            top = -.25 + row * .118
            for line in range(5):
                z, x0 = top + line * .0125, -.43 + block * .46
                m.grid([[(x0 + .08 * i, page(x0 + .08 * i, z + d) + .0014, z + d) for i in range(6)] for d in (.0016, 0)], slot=1)
            for n in range(12):
                x, z = -.41 + block * .46 + n * .032, top + .00625 * rng.randrange(0, 9)
                y = page(x, z) + .002
                m.face([m.point((x + .007 * cos(a), y, z - .005 * sin(a))) for a in (tau * i / 8 for i in range(8))], 1)
                m.face([m.point((x + .0055 + u, y, z + v)) for u, v in ((0, 0), (.0014, 0), (.0014, -.036), (0, -.036))], 1)
    return m


def build(s):
    """A varnished violin on its stand in a luthier's stone workshop, with the northern lights outside."""
    s.tool("scene_new", template="empty", name="StradivariusLuthierAtelier")
    s.material("CremonaAmberMaple", (.31, .058, .008), .2, clearcoat=1.0, clearcoatRoughness=.05, surfacePattern="woodGrain", patternScale=26)
    s.material("FlamedMaple", (.25, .042, .007), .2, clearcoat=1.0, clearcoatRoughness=.05, surfacePattern="brushedMetal", patternScale=6)
    s.material("InlayBlack", (.012, .008, .006), .5)
    s.material("SoundHoleDark", (.006, .004, .003), .9, doubleSided=True)
    s.material("AfricanEbony", (.014, .013, .014), .24, clearcoat=.45, clearcoatRoughness=.12)
    s.material("BridgeMaple", (.62, .40, .20), .5)
    s.material("ViolinGoldStrings", (.85, .78, .66), .22, 1.0)
    s.material("StringSilk", (.45, .03, .05), .7)
    s.material("PernambucoWood", (.26, .055, .02), .24, clearcoat=.85, clearcoatRoughness=.08, surfacePattern="brushedMetal", patternScale=9)
    s.material("IvoryHorsehair", (.86, .82, .70), .5)
    s.material("PearlInlay", (.85, .84, .80), .15, clearcoat=1.0, iridescence=.7, iridescenceThicknessNM=430)
    s.material("PolishedSilver", (.86, .85, .82), .15, 1.0)
    s.material("LuthierWalnutBench", (.17, .08, .037), .42, clearcoat=.3, clearcoatRoughness=.2, surfacePattern="woodGrain", patternScale=7)
    s.material("AtelierStoneArch", (.24, .225, .21), .82, surfacePattern="venetianPlaster", patternScale=3)
    s.material("AtelierStoneDark", (.19, .18, .175), .85, surfacePattern="venetianPlaster", patternScale=3.4)
    s.material("StoneMortar", (.13, .125, .12), .95)
    s.material("CrimsonVelvetStand", (.22, .008, .02), .9, sheenColor=[.7, .12, .18], sheenRoughness=.35)
    s.material("HoneyBeeswaxSSS", (.88, .58, .20), .38, subsurface=.85, subsurfaceColor=[1, .5, .12])
    s.material("CharredWick", (.02, .016, .013), .9)
    s.material("CandleFlameGlow", (1, .75, .35), .5, emissive=[9, 4.7, 1.3])
    s.material("LeadCrystalGlass", (.99, 1, 1), .0, transmission=1.0, ior=1.52)
    s.material("RedWine", (.30, .006, .02), .0, transmission=.97, ior=1.34)
    s.material("VarnishAmber", (.85, .32, .05), .0, transmission=.97, ior=1.45)
    s.material("SpunBrassLamp", (.88, .62, .26), .24, 1.0)
    s.material("EdisonBulbGlow", (1, .8, .5), .5, emissive=[4, 2.4, 1.0])
    s.material("IronBars", (.02, .021, .024), .5, .7)
    s.material("ToolSteel", (.6, .61, .63), .28, 1.0)
    s.material("BeechWood", (.50, .29, .13), .5, surfacePattern="brushedMetal", patternScale=9)
    s.material("SpruceShaving", (.78, .58, .34), .6, doubleSided=True)
    s.material("SheetPaper", (.72, .65, .50), .8, doubleSided=True)
    s.material("FjordForest", (.018, .03, .035), .95)
    s.material("FjordPeakRock", (.06, .07, .09), .9)
    s.material("FjordSnow", (.62, .70, .80), .7)
    s.material("FjordWater", (.01, .02, .03), .08)

    bench = Mesh()
    for i in range(10):
        bench.join(box(8, .13, .337, .006, 2), (.02 * (i % 3), -.13, -1.18 + i * .34))
    s.mesh("WalnutWorkbench", bench, "LuthierWalnutBench")

    # The window wall and the night outside.
    half, spring, base = 1.62, 1.35, -.05
    r = half * 1.72
    def hole(x0, x1, y0, y1): return any(inside(x, y, half + .02, spring) for x in (x0, x1, (x0 + x1) / 2) for y in (y0, y1))
    s.mesh("AtelierWall", stone_wall(8.4, 4.6, .40, .42, .9, .012, .014, 9, hole), ["AtelierStoneArch", "AtelierStoneDark", "StoneMortar"], (0, base, -1.75))
    backing = Mesh()
    for side in (-1, 1): backing.join(box(2.4, 4.6, .26), (side * (half + 1.45), 0, 0))
    s.mesh("WallBacking", backing, "StoneMortar", (0, base, -1.78))
    s.mesh("AtelierWindowArch", arch_stones(half, spring, .62, .50), ["AtelierStoneArch", "AtelierStoneDark"], (0, base, -1.75))
    s.mesh("WindowSill", box(3.6, .10, .66, .015, 2), "AtelierStoneArch", (0, base - .02, -1.72))
    bars = Mesh()
    for i in range(1, 6):
        x = -half + 2 * half * i / 6
        bars.join(box(.045 if i == 3 else .022, spring + sqrt(max(0, r * r - (abs(x) + r - half) ** 2)), .03, .004, 1), (x, 0, 0))
    for y in (.45, .9, 1.35, 1.95, 2.55):
        w = half if y <= spring else sqrt(max(0, r * r - (y - spring) ** 2)) - r + half
        bars.join(box(2 * w, .022, .026, .004, 1), (0, y, 0))
    s.mesh("WindowBars", bars, "IronBars", (0, base + .05, -1.80))
    s.mesh("ArcticFjordPeak_L", mountain(26, 18, 8.5, 4, 42, 1.0, .40), ["FjordForest", "FjordPeakRock", "FjordSnow"], (-9.5, -3.2, -23))
    s.modifier("ArcticFjordPeak_L", "subdivide", levels=2)
    s.modifier("ArcticFjordPeak_L", "displace", strength=.35, noiseScale=.9, octaves=6)
    s.instance("ArcticFjordPeak_L", "ArcticFjordPeak_R", (10.5, -3.2, -25), (0, 160, 0), (1, 1.12, 1))
    s.instance("ArcticFjordPeak_L", "ArcticFjordPeak_Far", (1.5, -3.2, -40), (0, 70, 0), (1.4, .8, 1.4))
    s.mesh("Fjord", water(90, 60, .015, 2.0, 22), "FjordWater", (0, -3.0, -32))

    # The violin leans back on a brass stand.
    pose, foot, size = turns((0, 0, 90), (-9, 0, 0), (0, 13, 0)), (-.06, .195, .32), (MM,) * 3
    s.mesh("Stradivarius1715", body(), ["CremonaAmberMaple", "FlamedMaple", "InlayBlack"], foot, pose, size)
    s.mesh("SoundHoles", sound_holes(), "SoundHoleDark", foot, pose, size)
    s.mesh("NeckAndScroll", neck(), "FlamedMaple", foot, pose, size)
    s.mesh("EbonyFittings", fittings(), ["AfricanEbony", "SpunBrassLamp"], foot, pose, size)
    s.mesh("ViolinBridge", bridge(), ["BridgeMaple", "InlayBlack"], foot, pose, size)
    s.mesh("ViolinStrings", strings(), ["ViolinGoldStrings", "StringSilk"], foot, pose, size)
    rod = tube(spline([(-44, 0, -62), (0, 0, -58), (200, 0, -56), (380, 0, -40), (408, 0, -24)], 6), 4.2, 10)
    rod.join(tube(spline([(400, -26, 14), (404, -24, -8), (408, 0, -24), (404, 24, -8), (400, 26, 14)], 6), 4.4, 9, 1))
    for y in (-46, 46):
        rod.join(tube(spline([(-6, 0, -58), (-9, y * .6, -56), (-8, y, -40), (-7, y * 1.05, -8), (2, y * 1.05, 12), (12, y * 1.03, 15)], 5), 4.4, 9, 1))
    s.mesh("ViolinStand", rod, ["SpunBrassLamp", "CrimsonVelvetStand"], foot, pose, size)
    s.mesh("StandBase", lathe(turned([(0, 0), (.30, 0)], [(.30, 0), (.305, .012), (.30, .026), (.275, .036)], [(.275, .036), (.262, .042), (.255, .055)], [(.255, .055), (0, .055)]), 64), "AfricanEbony", (-.06, 0, .17), scale=(1.15, 1, .9))
    s.mesh("VelvetViolinCradle", lathe(turned([(.25, .05), (.245, .066), (.2, .074), (0, .076)], steps=4), 64), "CrimsonVelvetStand", (-.06, 0, .17), scale=(1.12, 1, .88))
    s.mesh("TourtePernambucoBow", bow(), ["PernambucoWood", "IvoryHorsehair", "AfricanEbony", "PolishedSilver", "PearlInlay"], (-.98, .046, .84), turns((88, 0, 0), (0, 3, 0)), size)

    s.mesh("LuthierBeeswaxCandle", candle(), ["HoneyBeeswaxSSS", "CharredWick", "CandleFlameGlow", "SpunBrassLamp"], (-1.32, 0, .02))
    s.mesh("CrystalWineGlass", goblet(.54, .115, .10, .40, 18), ["LeadCrystalGlass", "RedWine"], (1.12, 0, .16))
    s.modifier("CrystalWineGlass", "subdivide", levels=1)
    s.mesh("LuthierBrassLamp", lamp(), ["SpunBrassLamp", "EdisonBulbGlow", "IronBars"], (1.35, 1.72, -.1))
    s.modifier("LuthierBrassLamp", "subdivide", levels=1, pinBoundaryCorners=True)

    # Bench work: varnish, gouges, shavings and a score.
    jar = lathe(turned([(0, 0), (.085, 0)], [(.085, 0), (.094, .01), (.094, .15), (.08, .185), (.045, .205), (.04, .24)], [(.04, .24), (.046, .246), (.046, .258), (.036, .258)], [(.036, .258), (.034, .21), (.072, .18), (.086, .148), (.086, .014), (0, .012)], steps=2), 28)
    jar.join(lathe([(0, .016), (.083, .017), (.083, .125), (0, .125)], 28, 1)).join(cylinder(.033, .05, 28, .036, .004, 2), (0, .235, 0))
    s.mesh("VarnishJar", jar, ["LeadCrystalGlass", "VarnishAmber", "BeechWood"], (.74, 0, -.30))
    s.instance("VarnishJar", "VarnishJar2", (.50, 0, -.52), (0, 40, 0), .82)
    for i, (x, z, turn, wide) in enumerate(((.66, .42, 28, .016), (.74, .56, 20, .026), (.62, .28, 37, .011)), 1):
        s.mesh(f"Gouge{i}", chisel(.50, wide), ["ToolSteel", "BeechWood", "SpunBrassLamp"], (x, .0245, z), (0, turn, 0))
    rng = random.Random(12)
    s.mesh("Shaving", shaving(1.7, .032, .045), "SpruceShaving", (.38, 0, .78), (0, 30, 0))
    for i in range(16):
        k = rng.uniform(.45, .95)
        s.instance("Shaving", f"Shaving{i + 2}", (rng.uniform(-.2, 1.45), 0, rng.uniform(.4, .76)), (0, rng.uniform(0, 360), 0), (rng.uniform(.6, 1.4), k, k))
    s.mesh("SheetMusic", music(), ["SheetPaper", "InlayBlack"], (-.98, 0, .62), (0, 14, 0))

    night_sky(s, 13, (.8, .85, .95), 50, rough=.5)
    s.tool("environment_set", preset="auroraNight", softAurora=False, backgroundColor=[.005, .012, .028], exposureStops=0.0, ambientIntensity=.2, hdriRotationDegrees=22.0, hdriBackgroundBlur=0.0, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="CandleWarmLight", kind="point", position=[-1.29, .74, .16], color=[1, .60, .24], intensity=5, range=6, castsShadows=True)
    light(s, "LuthierKeyLamp", (1.5, 2.1, 1.9), (-.05, .75, .2), (.7, .7), (1, .82, .58), 27)
    light(s, "AuroraWindowBounce", (-1.2, 2.0, -1.4), (0, .7, .3), (1.4, 1.2), (.22, .95, .70), 6)
    light(s, "FillCard", (-2.2, 1.4, 2.6), (0, .8, .2), (1.4, 1.4), (.55, .70, 1), 1.6)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx")
    camera(s, "LuthierHeroCam", (.26, 1.62, 4.05), (.0, .93, .15), 35, 3.2, 3.85)
