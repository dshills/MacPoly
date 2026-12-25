"""A Bavarian fairytale palace on a snowy crag under the northern lights, with a half-timbered lodge and a stone bridge over a tarn."""
from kit import *
from scenes.parts_mountain import *
from scenes.parts_landmark import night_sky


def lancets(w=.95, h=1.35):
    """A pair of round-headed windows in a stone surround on the plane Z = 0. Slots: 0 stone, 1 darker stone, 2 glow."""
    m, r = Mesh(), w * .2
    for sign in (-1, 1):
        x, spring = sign * w * .235, h - r
        inner = [(x + r, 0), *[(x + r * cos(pi * i / 10), spring + r * sin(pi * i / 10)) for i in range(11)], (x - r, 0)]
        m.join(prism(inner, .02), (0, 0, -.02), slot=2)
        m.join(arch(2 * r, h, .055, .16, 10), (x, 0, .02))
        m.join(box(.02, h - .02, .04), (x, 0, 0), slot=1)
        for i in (1, 2, 3): m.join(box(2 * r, .02, .035), (x, spring * i / 3, 0), slot=1)
    m.join(box(w + .16, .1, .24, .02, 1), (0, -.1, .04))
    m.join(arch(w * .98, h + .32, .09, .14, 14), (0, 0, .03), slot=1)
    return m


def slate_slope(width, run, seed=1):
    """A slope of slates: up from the eave at the origin along +Y, facing +Z. Slots: three slate colours."""
    m = slates(Mesh(), lambda u, v, d: (u - width / 2, v, d), width, run, .36, .36, seed=seed)
    m.join(box(width, run, .06), (0, 0, -.045), slot=1)
    return m


def cone_snow(radius, height, seed=1, share=.75):
    """Ragged snow lying on a cone roof."""
    n, m, rows = 32, Mesh(), []
    low = [clamp(.1 + (1 - share) * .5 + .34 * noise(cos(tau * i / n) * 2.4, sin(tau * i / n) * 2.4, 0, seed), .03, .8) for i in range(n)]
    for j in range(9):
        t = j / 8
        row = []
        for i in range(n):
            a = -tau * i / n
            k = lerp(low[i], .97, t)
            r = radius * (1 - k) + (.05 + .035 * sin(pi * min(1, t * 3))) * (0 if j == 0 else 1) + .02
            row.append((r * cos(a), height * k, r * sin(a)))
        rows.append(row)
    m.grid(rows, True)
    return m


def build(s):
    s.base(drop=["LeftSnowbank", "RightSnowbank", "CastleRockyCrag", "AlpineBackdropLeft", "AlpineBackdropRight", "NeuschwansteinPalace", "BavarianTudorGatehouse",
                 "MarienAlpineBridge", "BridgeLanternLeft", "BridgeLanternRight", "HeroPineRightFront", "HeroPineRightMid", "HeroPineLeftFar", "scene_create_pine_forest",
                 "BavarianLimestone", "RoyalCobaltSlate", "SpruceEvergreen", "environment_set", "AlpineMoonKey", "CastleWarmUplight", "TudorLodgeGlow",
                 "configure_post_process", "configure_atmosphere", "object_add_camera"],
           change={"AlpinePowderSnow": dict(baseColor=[.82, .87, .95, 1], surfacePattern="none", roughness=.6, clearcoat=0),
                   "BavarianTudorPlaster": dict(surfacePattern="venetianPlaster", patternScale=1, baseColor=[.7, .62, .5, 1]),
                   "BanquetWindowGlow": dict(emissive=[1.7, .82, .22], emissiveIntensity=1),
                   "AlpineGraniteCrag": dict(surfacePattern="venetianPlaster", patternScale=.5, baseColor=[.16, .17, .2, 1])})
    snow = "AlpinePowderSnow"
    stone = mats(s, "Limestone", [(.6, .56, .49), (.52, .49, .43), (.67, .63, .56)], .8) + ["LimeMortar"]
    s.material("LimeMortar", (.36, .34, .31), .95)
    rough = mats(s, "Rubble", [(.3, .285, .27), (.24, .23, .22), (.36, .345, .32)], .88) + ["RubbleMortar"]
    s.material("RubbleMortar", (.15, .145, .14), .95)
    slate = mats(s, "CobaltSlate", [(.045, .085, .18), (.065, .11, .22), (.03, .06, .13)], .38, clearcoat=.3)
    wood = mats(s, "LodgeOak", [(.13, .065, .032), (.1, .048, .024), (.16, .08, .04)], .7, surfacePattern="woodGrain", patternScale=11)
    s.material("LodgeFrame", (.62, .56, .45), .6)
    s.material("ShutterRed", (.28, .03, .025), .6)
    s.material("LitCurtain", (.75, .5, .28), .9, doubleSided=True, emissive=[.55, .2, .05])
    s.material("Fir", (.035, .1, .045), .75, doubleSided=True)
    s.material("FirDark", (.016, .055, .032), .75, doubleSided=True)
    s.material("Ice", (.75, .88, .95), .08, transmission=.6)
    s.material("LanternGlass", (.95, .9, .8), .05, transmission=.92)
    s.material("LanternFlame", (1, .7, .3), .4, emissive=[14, 7, 2])
    s.material("BannerBlue", (.03, .14, .42), .8, doubleSided=True)
    s.material("BannerWhite", (.75, .76, .78), .8, doubleSided=True)

    # The crag
    cx, cz, top = .6, -17.5, 4.6
    s.mesh("CastleRockyCrag", crag(10.4, top + .4, 9, 52, 10, .74, 5, .2), ["AlpineGraniteCrag", snow], (cx, -.4, cz))
    s.modifier("CastleRockyCrag", "subdivide", levels=2)
    s.modifier("CastleRockyCrag", "displace", strength=.55, noiseScale=.8, octaves=6)

    # The palace: a tall hall with a steep roof, dormers and towers
    y0, hall_w, hall_h, hall_d = top - .25, 7.4, 6.6, 4.2
    g = Group(s, "NeuschwansteinPalace", (cx, y0, cz - .6), -8)
    g.add("", arched_wall(-hall_w / 2, hall_w / 2, hall_h, hall_d, [], .5, .95, seed=3), stone)
    for x in (-1, 1): g.add("End", lambda: arched_wall(-hall_d / 2, hall_d / 2, hall_h, .3, [], .5, .95, seed=5), stone, (x * (hall_w / 2 - .12), 0, 0), (0, 90 * x, 0))
    for y in (2.15, hall_h - .1): g.add("Course", lambda: box(hall_w + .36, .16, hall_d + .36, .04, 1), stone[2], (0, y, 0))
    for i in range(22): g.add("Dentil", lambda: box(.16, .2, .2), stone[1], (-hall_w / 2 + .15 + (hall_w - .3) * i / 21, hall_h - .3, hall_d / 2 + .06))
    for y in (.65, 2.75, 4.65):
        for i in range(4):
            if y > 1 or i in (0, 3): g.add("Window", lancets, [stone[2], stone[1], "BanquetWindowGlow"], (-2.6 + 1.733 * i, y, hall_d / 2 + .06))
        for x in (-1, 1):
            for z in (-1.05, 1.05): g.add("Window", None, [], (x * (hall_w / 2 + .1), y, z), (0, 90 * x, 0))
    g.add("Porch", lambda: arched_wall(-1.1, 1.1, 2.5, 1.0, [(0, .62, 1.1)], .42, .7, .26, seed=9, ends=(True, True)), stone, (0, 0, hall_d / 2 + .5))
    g.add("GateDoor", lambda: plank_door(1.5, 2.0, boards=4), [wood[0], wood[1], "WroughtLanternIron"], (0, 0, hall_d / 2 + .3), (0, 0, 0), (.82, .86, 1))
    m = Mesh()
    m.join(box(2.7, .14, 1.4, .03, 1), slot=0).join(box(2.6, .1, .12, .02, 1), (0, .72, .58), slot=1)
    for sign in (-1, 1): m.join(box(.12, .1, 1.2, .02, 1), (sign * 1.24, .72, 0), slot=1)
    for i in range(11): m.join(lathe([(.05, 0), (.03, .1), (.055, .28), (.03, .46), (.05, .6)], 8), (-1.24 + 2.48 * i / 10, .13, .58), slot=2)
    g.add("Balcony", m, stone[:3], (0, 2.5, hall_d / 2 + .55))
    pitch, run = 1.35, hypot(hall_d / 2 + .3, (hall_d / 2 + .3) * 1.35)
    tilt = 90 - atan2(pitch, 1) * 180 / pi
    ridge = hall_h + (hall_d / 2 + .3) * pitch
    for z, face in ((1, 0), (-1, 180)): g.add("Roof", lambda: slate_slope(hall_w - .1, run), slate, (0, hall_h, z * (hall_d / 2 + .3)), (-tilt, face, 0))
    for x in (-1, 1):
        def gable():
            m, steps = Mesh(), 7
            for i in range(steps):
                w = hall_d + .5 - (hall_d - .2) * i / (steps - 1)
                m.join(box(w, ridge / steps * .0 + (ridge - hall_h + .35) / steps, .34, .025, 1), (0, (ridge - hall_h + .35) / steps * i, 0), slot=i % 3)
                m.join(box(w + .08, .06, .44, .02, 1), (0, (ridge - hall_h + .35) / steps * (i + 1) - .03, 0), slot=3)
            return m
        g.add("Gable", gable, [*stone[:3], snow], (x * hall_w / 2, hall_h, 0), (0, 90, 0))
    g.add("RidgeSnow", lambda: snow_roof(.75, hall_w - .5, pitch, .13, 4, 20, 20, .55), snow, (0, ridge + .06, 0), (0, 90, 0))
    for x in (-1.75, 1.75):
        def dormer():
            m = Mesh()
            m.join(box(1.05, 1.15, 1.4), slot=1)
            stones(m, flat((-.525, 0, .7)), 1.05, 1.15, .23, .4, .03, seed=2)
            for sign in (-1, 1): m.join(box(1.05, .07, 1.75, .015, 1), (sign * .33, 1.42, .05), (0, 0, -sign * 52), slot=3)
            m.join(prism([(-.52, 0), (.52, 0), (0, .68)], 1.38), (0, 1.13, 0), slot=2)
            return m
        g.add("Dormer", dormer, [*stone[:3], slate[1]], (x, hall_h + .15, hall_d / 2 - .55))
        g.add("Window", None, [], (x, hall_h + .35, hall_d / 2 + .2), (0, 0, 0), .72)
        g.add("DormerSnow", lambda: snow_roof(.62, 1.7, 1.28, .09, 7, 16, 10), snow, (x, hall_h + 2.0, hall_d / 2 - .5))
        g.add("Finial", lambda: lathe([(.05, 0), (.03, .1), (.06, .16), (.02, .24), (.012, .5), (0, .55)], 12), "PalaceFinialGold", (x, hall_h + 2.04, hall_d / 2 + .3))

    t = Towers(s, stone, slate, "PalaceFinialGold", "BanquetWindowGlow", merlons=11, pitch=2.7, course=.32, block=.6)
    def tower(x, z, r, h, crown=True, windows=(), pitch_=1.0, foot=False, y=y0):
        p, _ = g.spot((x, y - y0, z))
        up = t.tower(p, r, h, crown=crown, windows=windows, pitch=pitch_, foot=foot)
        k = r / t.R * (.98 if crown else 1.16)
        s_name = f"ConeSnow{len(cones)}"
        spot = ((p[0], up, p[2]), (0, 70 * len(cones), 0), (k, k * pitch_, k))
        if not cones: s.mesh("ConeSnow", cone_snow(t.R * .97, t.R * .97 * t.pitch, 3), snow, *spot)
        else: s.instance("ConeSnow", s_name, *spot)
        cones.append(s_name)
        return up
    cones = []
    tower(4.3, 1.0, 1.25, 11.4, windows=[(0, 9.3, .85), (-10, 6.4, .85), (5, 3.2, .85), (70, 8, .85), (60, 4.5, .85)], foot=True)
    tower(-4.0, 1.4, .95, 7.7, windows=[(5, 5.9, .75), (-5, 3.3, .75), (-70, 5, .75)], foot=True)
    tower(-2.6, -2.4, 1.0, 10.6, windows=[(0, 9.2, .8)])
    tower(1.4, -2.7, .72, 9.6, crown=False, windows=[(0, 8.7, .6)])
    # Gatehouse at the head of the steps
    gz = 5.1
    g.add("Gatehouse", lambda: arched_wall(-1.5, 1.5, 3.0, 1.5, [(0, .78, 1.25)], .42, .75, .3, seed=12, ends=(True, True)), stone, (0, -.5, gz))
    g.add("GateTop", lambda: battlement(3.2, 1.6, .42, .3, .42), stone[:3], (0, 2.5, gz))
    g.add("GateDoor", None, [], (0, -.5, gz - .3))
    for x in (-1.95, 1.95): tower(x, gz + .1, .62, 3.6, crown=False, windows=[(0, 2.2, .5)], y=y0 - .7)
    for x in (-1, 1):
        g.add("Curtain", lambda: arched_wall(-1.5, 1.5, 2.6, .5, [], .38, .66, seed=14), stone, (x * 3.6, -.7, gz - 1.0), (0, x * 32, 0))
        g.add("CurtainTop", lambda: battlement(3.0, .5, .42, .32, .38), stone[:3], (x * 3.6, 1.9, gz - 1.0), (0, x * 32, 0))
        g.add("CurtainSnow", lambda: box(2.9, .07, .3, .035, 2), snow, (x * 3.6, 2.02, gz - 1.12), (0, x * 32, 0))
    g.add("Banner", lambda: lozenge_banner(.6, 1.2, 3, 5), ["BannerBlue", "BannerWhite"], (-1.12, 2.3, gz + .84))
    g.add("Banner", None, [], (1.12, 2.3, gz + .84))

    # Bridge over the tarn, then steps up the crag
    bz, bw = -6.6, 2.1
    def deck(x): return 1.25 + 1.0 * (1 - (x / 4.6) ** 2)
    m = arched_wall(-4.4, 4.4, 2.9, bw, [(0, 2.35, .05)], .48, .85, .42, seed=21, base=-.9)
    m.bend(lambda x, y, z: (x, y if y < 1.0 else y - (y - 1.0) / 1.9 * (2.9 - deck(x)), z))
    s.mesh("MarienAlpineBridge", m, rough, (.2, 0, bz), (0, 72, 0))
    span = Group(s, "BridgeParapet", (.2, 0, bz), 72)
    def parapet():
        m = Mesh()
        m.join(box(.29, .48, .24, .025, 1), (-.145, 0, 0)).join(box(.28, .48, .24, .025, 1), (.145, 0, 0), slot=1)
        return m.join(box(.6, .1, .34, .03, 1), (0, .47, 0), slot=2).join(box(.62, .09, .29, .04, 2), (0, .565, 0), slot=3)
    for sign in (-1, 1):
        for i in range(16):
            x = -4.4 + 8.8 * (i + .5) / 16
            lean = atan2(deck(x + .1) - deck(x - .1), .2) * 180 / pi
            span.add("", parapet, [*rough[:3], snow], (x, deck(x) - .05, sign * (bw / 2 - .1)), (0, 0, lean))
    m = Mesh()
    m.grid([[(-4.4 + 8.8 * i / 30, deck(-4.4 + 8.8 * i / 30) + .06 + .025 * noise(i * .9, k * 1.7), (k / 6 - .5) * (bw - .4)) for i in range(31)] for k in range(7)], flip=True)
    s.mesh("BridgeDeck", m, snow, (.2, 0, bz), (0, 72, 0))
    for i in range(13):
        f = i / 12
        at = (lerp(1.55, 1.25, f), lerp(1.15, top - .75, f), lerp(-10.6, -13.2, f))
        s.mesh("CragStep", box(2.0, .32, .5, .04, 1), rough[0], at, (0, 8, 0)) if i == 0 else s.instance("CragStep", f"CragStep{i}", at, (0, 8, 0))

    # Snowy banks with the tarn between them
    def bank(x, z):
        shore = abs(x - .6 - .9 * sin(z * .28)) - 4.1 - .1 * max(0, z) + .8 * fbm(x * .3, z * .3, 0, 3, 5)
        if z < -9: shore = min(shore, 9)
        near = smoothstep(-2.2, -8.5, z) * 1.6
        h = -.7 + 1.55 * smoothstep(-.5, 1.7, shore + near) + .7 * smoothstep(1, 9, shore) + .14 * fbm(x * .35, z * .5, 0, 4, 9)
        t = clamp((x + 7) / 5.6, 0, 1)
        gap = min(hypot(x + 7 - 5.6 * t, z + .4 + 1.5 * t), hypot(x - 1.6, z + 11.4))
        return lerp(h, 1.3, 1 - smoothstep(1.2, 2.7, gap))
    s.mesh("LeftSnowbank", heightfield(44, 34, lambda x, z: bank(x, z - 4), 26, 20), snow, (0, 0, -4))
    s.modifier("LeftSnowbank", "subdivide", levels=1)
    s.modifier("LeftSnowbank", "displace", strength=.05, noiseScale=1.4, octaves=4)
    s.mesh("Boulder", rock(1, 5, 12), ["AlpineGraniteCrag"], (3.4, 0, .6), (10, 20, 0), .55)
    s.mesh("BoulderSnow", rock(1, 5, 9).bend(lambda x, y, z: (x * 1.02, max(y, .25) + .05, z * 1.02)), snow, (3.4, 0, .6), (0, 20, 0), .55)
    rng = random.Random(8)
    for i in range(26):
        z = rng.uniform(-9, 6.5)
        side = rng.choice((-1, 1))
        x = .6 + .9 * sin(z * .28) + side * (4.3 + .1 * max(0, z) + rng.uniform(-.7, .5))
        r = rng.uniform(.18, .6)
        s.instance("Boulder", f"Boulder{i}", (x, bank(x, z) - .5 * r, z), (0, 50 * i, 0), r)
        s.instance("BoulderSnow", f"BoulderSnow{i}", (x, bank(x, z) - .5 * r + .01, z), (0, 50 * i, 0), r)

    look = dict(stone=rough, wood=wood, frame="LodgeFrame", glow="BanquetWindowGlow", shutter="ShutterRed", snow=snow, leaf="Fir", ice="Ice", iron="WroughtLanternIron", plaster="BavarianTudorPlaster", curtain="LitCurtain")
    chalet(s, "BavarianTudorGatehouse", (-8.8, .75, -3.4), 38, look, W=5.2, D=5.0, stone_h=2.3, wood_h=2.3, pitch=.85, eave=.7, framed=True)
    s.tool("object_delete", object="BavarianTudorGatehouseStoneBack")

    for name, x, z in (("BridgeLanternLeft", -2.9, -.2), ("BridgeLanternRight", 3.9, -9.4)):
        y = max(bank(x, z), .1) - .05
        x += -1.6 if x < 0 else .3
        spot = (x, bank(x, z) - .05, z)
        if x < 0: s.mesh(name, lantern_post(2.9), ["WroughtLanternIron", "LanternFlame", "LanternGlass", snow], spot)
        else: s.instance("BridgeLanternLeft", name, spot)
        sky_glow(s, f"{name}Light", (spot[0], spot[1] + 2.65, spot[2] + .3), 9, reach=9)

    firs = ["SpruceCedarBark", "FirDark", "Fir", snow]
    s.mesh("HeroPineRightFront", spruce(7.6, 2, .22, 88, 7, snow=.8), firs, (8.2, bank(8.2, -2.4) - .1, -2.4))
    for i, (name, x, z, h) in enumerate([("HeroPineRightMid", 9.8, -7.0, .85), ("HeroPineLeftFar", -11.6, -9.6, .95), *[(f"ForestPine{k}", *p) for k, p in enumerate(
            [(6.8, -5.8, .5), (12.4, -4.4, .8), (12.6, -10, 1.05), (-13.4, -5.4, 1.0), (-6.6, -10.5, .75), (-8.6, -13.5, .95), (10.4, -14, .95), (13.6, -17, 1.1), (-11, -18, 1.1), (15.6, -8, 1.0), (-15.4, -13, 1.1), (7.6, .9, .34), (-3.9, 1.3, .17), (-5.0, .6, .24), (17, -13, 1.1), (-18, -9, 1.0), (-4.9, -11.8, .5), (8.2, -11.4, .6)])]]):
        s.instance("HeroPineRightFront", name, (x, max(bank(x, max(z, -20)), .2) - .15, z), (0, 73 * i + 20, 0), h)
    for i in range(16):
        a = rng.uniform(-2.0, 2.0) + (pi if i % 5 == 0 else 0)
        s.instance("HeroPineRightFront", f"CragPine{i}", (cx + 8.1 * sin(a) * rng.uniform(.88, 1), top - .35, cz + 7.7 * cos(a) * rng.uniform(.88, 1)), (0, 91 * i, 0), rng.uniform(.25, .48)) if abs(sin(a)) > .5 else None

    mountains(s, "AlpineBackdropLeft", [snow, "AlpineGraniteCrag", snow], (-22, -1.5, -62), 84, 50, 27, lambda x, z: max(hump(-6, 0, 24, 22, .9)(x, z), .6 * hump(20, 3, 22, 20, .9)(x, z)), seed=6, n=24, snow=.3, levels=2)
    s.instance("AlpineBackdropLeft", "AlpineBackdropRight", (32, -1.5, -66), (0, 200, 0), (1, 1.1, 1))

    s.tool("environment_set", preset="auroraNight", softAurora=False, exposureStops=0, ambientIntensity=.32, hdriRotationDegrees=22, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="AlpineMoonKey", kind="directional", position=[-20, 17, 12], target=[.5, 4.5, -14], color=[.62, .78, 1], intensity=2.6, castsShadows=True)
    sky_glow(s, "CastleWarmUplight", (.9, top + .6, -10.2), 26, reach=16)
    sky_glow(s, "TudorLodgeGlow", (-5.4, 2.3, .6), 12, reach=9)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="kodak2383", anamorphicGlare=.08, vignetteIntensity=.22)
    night_sky(s, 6, (.92, .92, .98))
    s.tool("configure_atmosphere", fogDensity=.005, fogColor=[.1, .18, .32], fogHeightFalloff=.085, fogBaseHeight=0, fogStartDistance=20, fogMaxOpacity=.4)
    s.tool("object_add_camera", name="FairytaleCastleCam", position=[.6, 2.7, 9.6], target=[.1, 7.0, -16], focalLengthMM=25, setActive=True)
    s.camera, s.fstop = "FairytaleCastleCam", 0
