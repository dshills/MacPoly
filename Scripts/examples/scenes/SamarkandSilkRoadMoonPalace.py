"""A Timurid palace under a full moon: a tiled portal with a stalactite vault, a ribbed turquoise dome,
two patterned minarets, lantern garlands, silk carpets by the pool and a grove of glowing mushrooms."""
from kit import _hash
from scenes.parts_ancient import *
from scenes.parts_landmark import sky_haze

BRICK, TURQ, LAPIS, WHITE, GOLD, GLOW, DARK = range(7)


def chevron(i, j): return (BRICK, TURQ, LAPIS, TURQ, BRICK, WHITE)[(abs(i % 12 - 6) + j) % 6]
def diamond(i, j):
    d = abs(i % 10 - 5) + abs(j % 10 - 5)
    return LAPIS if d == 5 else TURQ if d in (2, 3) else WHITE if d == 0 else GOLD if d == 6 else LAPIS if d > 6 else TURQ
def script(i, j):
    if j in (0, 7): return TURQ
    if j in (1, 6): return LAPIS
    return WHITE if (i % 3 == 0 and _hash(i, 3, 0, 5) > -.6) or (j == 2 and _hash(i // 3, 4, 0, 5) > 0) or (j == 5 and i % 9 in (1, 4)) else LAPIS




def portal():
    """The great arched front, with the wall face at Z = 0."""
    m, w, h, aw, ah, deep = Mesh(), 7.4, 9.6, 4.2, 7.4, 2.2
    line = arch_line(aw, ah, .32, 12)
    m.join(prism([(-w / 2, 0), *line[::-1], (w / 2, 0), (w / 2, h), (-w / 2, h)], deep, BRICK), (0, 0, -deep / 2))
    m.join(slab(aw + .4, ah + .2, BRICK, -deep))
    spring = ah - aw / 2 * (1 + .32 * .6)
    m.join(tile_panel(aw, spring * .42, .15, diamond, -deep + .02), (0, spring * .60, 0))
    for x in (-1, 1): m.join(tile_panel(deep - .1, spring - .1, .15, chevron), (x * (aw / 2 - .012), .05, -deep / 2), (0, -90 * x, 0))
    m.join(muqarnas(aw - .12, deep - .15, ah - spring - .15, 5, TURQ, WHITE), (0, spring, -.08))
    dw, dh = 1.7, 2.7
    m.join(arch_panel(dw, dh, 2.7, 3.35, .3, .3, 8, WHITE), (0, 0, -deep + .15)).join(arch_trim(dw, dh, .1, .07, .3, 8, GOLD), (0, 0, -deep + .30)).join(frame_trim(2.7, 3.35, .12, .07, TURQ), (0, 0, -deep + .3))
    m.join(slab(dw, dh, GLOW, -deep + .05)).join(lattice(dw, dh, .34, .05, .04, DARK), (0, 0, -deep + .10))
    for x in (-1, 1):
        m.join(tile_panel(.72, h - .5, .144, chevron, .012), (x * (w / 2 - .52), .2, 0))
        m.join(tube([(x * w / 2, 0, -.02), (x * w / 2, h, -.02)], .16, 10, TURQ))
        m.join(tube([(x * (w / 2 + .16 * cos(t * 26)), h * t, -.02 + .16 * sin(t * 26)) for t in (i / 70 for i in range(71))], .035, 4, WHITE, caps=False))
        m.join(finial(1.0, GOLD, sides=10), (x * w / 2, h, -.02))
    m.join(tile_panel(w - 1.9, 1.2, .15, script, .014), (0, h - 1.55, 0))
    field = 5.2
    def corner(i, j):
        x, y = (i + .5) * .144, spring - .3 + (j + .5) * .144
        for (x0, y0), (x1, y1) in zip(line, line[1:]):
            if y0 <= y <= y1 and abs(x) < lerp(x0, x1, (y - y0) / max(1e-6, y1 - y0)) + .16: return None
        return diamond(i, j)
    m.join(tile_panel(field, h - 1.75 - spring + .3, .144, corner, .013), (0, spring - .3, 0))
    m.join(arch_trim(aw, ah, .24, .14, .32, 12, TURQ))
    for k in range(3): m.join(frame_trim(w - .16 - k * 1.06 * (k < 2) - (1.06 if k == 2 else 0) * 1.0 - (.02 if k else 0), h - .10 - (1.42 if k == 2 else .24 * k), .07, .08, (WHITE, TURQ, GOLD)[k]))
    m.join(box(w + .3, .3, .7, .05, 2, BRICK), (0, h, -.3))
    for i in range(17): m.join(prism([(-.16, 0), (.16, 0), (.16, .22), (0, .42), (-.16, .22)], .16, TURQ), (-w / 2 + .2 + i * (w - .4) / 16, h + .3, -.1))
    return m


def wing_bay(w=2.3, h=6.3):
    """One bay of the side wings: two storeys of tiled recesses with lit screens."""
    m = Mesh()
    for y, tall in ((.35, 2.75), (3.35, 2.35)):
        m.join(arch_panel(1.45, tall - .45, w, tall, .8, .32, 8, BRICK), (0, y, -.4)).join(slab(1.5, tall, WHITE, -.8), (0, y, 0))
        m.join(arch_trim(1.45, tall - .45, .10, .07, .32, 8, TURQ), (0, y, 0)).join(frame_trim(w - .16, tall - .06, .07, .05, LAPIS), (0, y, 0))
        ww, wh = .95, tall * .62
        m.join(arch_panel(ww, wh, 1.4, wh + .2, .1, .3, 6, WHITE), (0, y + .12, -.74)).join(slab(ww, wh, GLOW, -.77), (0, y + .12, 0)).join(lattice(ww, wh, .24, .045, .04, DARK), (0, y + .12, -.73))
    m.join(box(w, .35, .9, .02, 1, BRICK), (0, 0, -.4)).join(tile_panel(w, .25, .125, lambda i, j: (TURQ, LAPIS)[(i + j) % 2], .012), (0, 3.1, 0)).join(slab(w, .25, BRICK), (0, 3.1, 0))
    m.join(tile_panel(w, .6, .115, lambda i, j: script(i, j + 1), .012), (0, 5.7, 0)).join(box(w, .6, .9, slot=BRICK), (0, 5.7, -.45)).join(box(w, .16, 1.1, .03, 1, GOLD), (0, h, -.4))
    for i in range(5): m.join(prism([(-.15, 0), (.15, 0), (.15, .2), (0, .38), (-.15, .2)], .14, TURQ), (-w / 2 + (i + .5) * w / 5, h + .16, -.1))
    return m


def tiled_tower(height=11.4, radius=.82):
    """A tapering minaret with spiral brick patterns, a stalactite balcony and a ribbed cupola."""
    m, n, rows, shaft = Mesh(), 32, 48, height * .74
    def r(y): return radius * (1 - .30 * y / shaft)
    m.join(lathe([(0, 0), (radius * 1.45, 0), (radius * 1.45, .7), (radius * 1.25, .85), (0, .85)], 8, BRICK, smooth=False)).join(lathe([(0, .85), (radius * 1.12, .85), (radius * 1.12, .97), (0, .97)], 40, GOLD))
    grid = Mesh()
    ys = [.9 + (shaft - .9) * j / rows for j in range(rows + 1)]
    grid.grid([[(r(y) * cos(tau * i / n), y, r(y) * sin(tau * i / n)) for i in range(n)] for y in ys], True, flip=True)
    def tone(i, j):
        if j % 19 in (0, 18): return GOLD if j % 19 else WHITE
        if j % 19 in (1, 17): return LAPIS
        return (BRICK, BRICK, TURQ, LAPIS, TURQ)[(i + j) % 5] if (j // 19) % 2 == 0 else (LAPIS, TURQ, BRICK, BRICK, WHITE, BRICK, BRICK, TURQ)[(abs(i % 8 - 4) + j) % 8]
    grid.slots = [tone(k % n, k // n) for k in range(len(grid.faces))]
    m.join(grid)
    q = r(shaft)
    for k, (out, y) in enumerate(((1.08, 0), (1.32, .28), (1.58, .56))):
        for i, (p, a) in enumerate(around(12, q * out)): m.join(arch_panel(q * .36, .24, q * out * .52, .30, .16, .4, 2, (TURQ, WHITE, LAPIS)[(k + i % 2) % 3]), (p[0], shaft + y, p[2]), (0, a, 0))
        m.join(lathe([(0, shaft + y), (q * out * 1.0, shaft + y), (q * out * 1.0, shaft + y + .28), (0, shaft + y + .28)], 28, DARK))
    y = shaft + .86
    m.join(lathe([(0, y), (q * 1.85, y), (q * 1.85, y + .10), (0, y + .10)], 40, GOLD)).join(lathe([(q * 1.72, y + .1), (q * 1.76, y + .1), (q * 1.76, y + .5), (q * 1.80, y + .5), (q * 1.80, y + .56), (q * 1.70, y + .56), (q * 1.72, y + .1)], 40, TURQ))
    m.join(lathe([(0, y + .1), (q * .62, y + .1), (q * .62, y + 1.25), (0, y + 1.25)], 20, GLOW))
    for p, a in around(6, q * .92): m.join(slim_column(1.15, .055, WHITE, GOLD, 6), (p[0], y + .1, p[2]))
    m.join(lathe([(0, y + 1.25), (q * 1.06, y + 1.25), (q * 1.22, y + 1.32), (q * 1.22, y + 1.42), (q * 1.0, y + 1.5), (0, y + 1.5)], 32, GOLD, crease=30))
    return m.join(onion(q * .94, 1.05, sides=56, steps=2, ribs=14, slot=TURQ), (0, y + 1.5, 0)).join(finial(1.0, GOLD, True, 10), (0, y + 1.42 + q * 1.86, 0))


def build(s):
    s.spp = 1000  # quick to render, and the softened sky is grainy at the usual count
    s.tool("scene_new", template="empty", name="SamarkandSilkRoadMoonPalace")
    s.height = 1440
    s.tool("object_add_camera", name="HeroCourtyardCamera", position=[.0, 3.1, 19.4], target=[0, 5.7, -8], focalLengthMM=27.0, setActive=True)
    s.camera, s.bounces = "HeroCourtyardCamera", 8
    sky_haze(s, (.95, .97, 1), rough=.3, tilt=20)  # the built-in sky has large smudges
    s.tool("environment_set", preset="enchantedBiolumForest", hdriRotationDegrees=24, hdriVisibleInBackground=True, ambientIntensity=.42, exposureStops=-.1, hdriBackgroundBlur=.85)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="kodak2383", anamorphicGlare=.08, vignetteIntensity=.26)
    s.tool("configure_atmosphere", fogDensity=.007, fogColor=[.03, .12, .16], fogHeightFalloff=.12, fogBaseHeight=1.0, fogStartDistance=22.0, fogMaxOpacity=.6)
    s.material("SandBrick", (.52, .37, .23), .85, surfacePattern="venetianPlaster", patternScale=2.4)
    s.material("GlazedTurquoise", (.015, .34, .38), .16, clearcoat=1.0, surfacePattern="venetianPlaster", patternScale=4.0)
    s.material("GlazedLapis", (.015, .04, .24), .16, clearcoat=1.0, surfacePattern="venetianPlaster", patternScale=4.0)
    s.material("GlazedWhite", (.72, .70, .62), .22, clearcoat=.8)
    s.material("PalaceGold", (.86, .58, .20), .28, 1.0, surfacePattern="hammeredMetal", patternScale=6.0)
    s.material("AmberWindow", (1, .7, .32), .5, emissive=[1.9, .88, .24])
    s.material("CarvedWood", (.06, .03, .018), .6)
    s.material("PavingPale", (.30, .29, .28), .62, surfacePattern="venetianPlaster", patternScale=1.2)
    s.material("PavingDark", (.17, .18, .20), .58, surfacePattern="venetianPlaster", patternScale=1.4)
    s.material("PoolWater", (.01, .06, .08), .03, clearcoat=1.0)
    s.material("SilkCarpet", (.58, .08, .12), .8, surfacePattern="knittedFabric", patternScale=1.0)
    s.material("CarpetNavy", (.03, .05, .16), .85); s.material("CarpetGold", (.62, .40, .12), .8); s.material("CarpetIvory", (.62, .54, .40), .85); s.material("CarpetRed", (.38, .03, .045), .85)
    s.material("StalkFlesh", (.42, .46, .48), .7, subsurface=.5, subsurfaceColor=[.4, .8, .8], surfacePattern="venetianPlaster", patternScale=2.0)
    s.material("CapViolet", (.10, .045, .20), .32, clearcoat=.6, surfacePattern="bioluminescentMycelium", patternScale=.9)
    s.material("GillGlow", (.2, .9, .85), .4, emissive=[.35, 1.7, 1.55], doubleSided=True)
    s.material("LanternGlass", (1, .75, .38), .4, emissive=[4.0, 1.9, .5])
    s.material("Cable", (.03, .025, .02), .6)
    s.material("MoonRock", (.85, .84, .78), .95, emissive=[.30, .31, .28], surfacePattern="venetianPlaster", patternScale=.28)
    s.material("StarLight", (1, 1, 1), .5, emissive=[3.0, 3.3, 3.8])
    s.material("NightLeaf", (.04, .13, .07), .6, doubleSided=True); s.material("NightLeafDark", (.02, .07, .045), .65, doubleSided=True); s.material("NightBark", (.07, .05, .04), .9)
    s.material("Clay", (.30, .13, .08), .7)
    s.material("LawnNight", (.03, .07, .045), .95)
    tiles = ["SandBrick", "GlazedTurquoise", "GlazedLapis", "GlazedWhite", "PalaceGold", "AmberWindow", "CarvedWood"]
    base, front = .72, -11.6

    s.mesh("SamarkandRegistanPalace", portal(), tiles, (0, base, front))
    s.mesh("PalaceWing_1", wing_bay(), tiles, (-4.85, base, front - .6))
    for i, x in enumerate((-7.15, 4.85, 7.15)): s.instance("PalaceWing_1", f"PalaceWing_{i + 2}", (x, base, front - .6))
    s.mesh("PalaceBody", Mesh().join(box(17.0, 6.3, 7), (0, 0, 0)).join(box(7.4, 9.4, 5), (0, 0, -.4)), tiles[0], (0, base, front - 6.0))
    drum = Mesh()
    R = 2.9
    n, rows = 72, 14
    grid = Mesh(); grid.grid([[(R * cos(tau * i / n), 2.6 * j / rows, R * sin(tau * i / n)) for i in range(n)] for j in range(rows + 1)], True, flip=True)
    grid.slots = [(script(k % n, k // n - 3) if 3 <= k // n <= 10 else GOLD if k // n in (2, 11) else diamond(k % n, k // n)) for k in range(len(grid.faces))]
    drum.join(grid).join(lathe([(R * .98, 2.6), (R * 1.10, 2.72), (R * 1.10, 2.86), (0, 2.9)], 56, GOLD, crease=30)).join(lathe([(0, -.2), (R * 1.15, -.2), (R * 1.15, 0), (0, 0)], 8, BRICK, smooth=False))
    s.mesh("PalaceDrum", drum, tiles, (0, base + 9.3, front - 4.4))
    s.mesh("PalaceDome", onion(R * .98, .86, steps=1, ribs=28), tiles[1], (0, base + 12.18, front - 4.4)); s.modifier("PalaceDome", "subdivide", levels=1)
    s.mesh("PalaceFinial", finial(2.0, 0, True), tiles[4], (0, base + 12.1 + R * .98 * 1.88 * .86, front - 4.4))
    s.mesh("Minaret_West", tiled_tower(), tiles, (-9.7, base, front + .1)); s.instance("Minaret_West", "Minaret_East", (9.7, base, front + .1), (0, 180, 0))
    steps = Mesh()
    for k, (w, d) in enumerate(((23.6, 5.0), (23.0, 4.6), (22.4, 4.2))): steps.join(box(w, .235, d, .03, 1, k % 2), (0, k * .24, -d / 2 + 1.1))
    steps.join(paved(22.2, 2.6, 1.2, 3, 2), (0, .735, -.35))
    s.mesh("PalaceTerrace", steps, ["PavingPale", "PavingDark"], (0, 0, front + 1.3))

    s.mesh("CourtyardPlaza", paved(24, 19.5, 1.45, 7, 2, .025, .018, lambda x, z: abs(x) > 3.0 or abs(z + 1.4) > 6.0), ["PavingPale", "PavingDark"], (0, .0, -1.0))
    s.mesh("PlazaBed", heightfield(120, 90, lambda x, z: -.06, 2, 2), "LawnNight", (0, 0, -20))
    pool = Mesh()
    for x in (-1, 1): pool.join(box(.42, .34, 10.9, .05, 2), (x * 2.75, 0, 0)).join(box(.16, .03, 10.4, slot=TURQ), (x * 2.75, .335, 0))
    for z in (-1, 1): pool.join(box(5.9, .34, .42, .05, 2), (0, 0, z * 5.3)).join(box(5.4, .03, .16, slot=TURQ), (0, .335, z * 5.3))
    s.mesh("PoolRimBase", pool, ["PavingPale", tiles[1]], (0, 0, -2.4)); s.mesh("MirrorPoolSurface", water(5.2, 10.4, .003, 1.1, 24), "PoolWater", (0, .24, -2.4))

    def weave(i, j, w, h):
        e = min(i, j, w - 1 - i, h - 1 - j)
        if e in (0, 3): return 1
        if e in (1, 2): return 3 if (i + j) % 3 else 2
        x, y = abs(i - (w - 1) / 2), abs((j - h / 2 + .5) % 16 - 8)
        d = x + y
        return 2 if 7 <= d < 8 else 1 if 4 <= d < 7 else 3 if 2.5 <= d < 4 else 0 if d >= 8 and (i * 3 + j * 5) % 11 else 2 if d < 2.5 else 3
    def carpet(w, d, nx, nz):
        m = rug(w, d, 0, 4, 3)
        fringe = Mesh(); fringe.points = m.points
        pick = [k for k, slot in enumerate(m.slots) if slot == 4]
        fringe.faces, fringe.slots, fringe.smooth = [m.faces[k] for k in pick], [3] * len(pick), [False] * len(pick)
        body = Mesh()
        body.grid([[(w * (i / nx - .5), .022 + .008 * noise(w * i / nx * 1.7, d * j / nz * 1.7, 0, 4), d * (.5 - j / nz)) for i in range(nx + 1)] for j in range(nz + 1)])
        body.slots = [weave(k % nx, k // nx, nx, nz) for k in range(len(body.faces))]
        return body.join(fringe)
    woven = ["CarpetRed", "CarpetNavy", "CarpetGold", "CarpetIvory"]
    s.mesh("WestWalkwayCarpet", carpet(2.0, 5.2, 25, 65), woven, (-4.6, .0, -1.8)); s.instance("WestWalkwayCarpet", "EastWalkwayCarpet", (4.6, 0, -1.8))
    s.instance("WestWalkwayCarpet", "ForegroundPersianCarpet", (0, .0, 5.1), (0, 90, 0), (1.05, 1, 1.0))

    s.mesh("WestBiolumMushroom", mushroom(5.2, 2.3, 3), ["StalkFlesh", "CapViolet", "GillGlow"], (-9.0, 0, -4.6), (0, 30, 3))
    for name, at, turn, k in (("EastBiolumMushroom", (9.2, 0, -5.0), 160, 1.04), ("ForegroundAccentMushroomL", (-7.3, 0, 3.4), 80, .60), ("ForegroundAccentMushroomR", (7.4, 0, 3.2), 250, .56)): s.instance("WestBiolumMushroom", name, at, (2, turn, -2), k)
    rng = random.Random(12)
    for i, (x, z, k) in enumerate(((-6.4, -4.7, .24), (-10.6, -1.6, .42), (-8.4, 1.6, .20), (-5.8, 5.6, .17), (-6.5, 6.2, .24), (-8.9, 5.2, .3), (6.7, -4.4, .22), (10.8, -1.8, .4), (8.6, 1.0, .18), (6.1, 5.4, .18), (6.7, 6.3, .23), (8.8, 5.6, .34), (-11.8, -7.0, .7), (12.2, -7.6, .74), (-13, -2.4, .55), (13.2, -3, .5))):
        s.instance("WestBiolumMushroom", f"GroveMushroom_{i}", (x, 0, z), (rng.uniform(-5, 5), 70 * i, rng.uniform(-5, 5)), (k, k * rng.uniform(.8, 1.2), k))
    for name, at, power in (("WestCapGlow", (-9.0, 3.3, -3.0), 16), ("EastCapGlow", (9.2, 3.4, -3.4), 16), ("FrontCapGlowL", (-6.6, 1.7, 4.3), 5), ("FrontCapGlowR", (6.8, 1.6, 4.1), 5)):
        s.tool("object_add_light", name=name, kind="point", position=list(at), color=[.2, .85, .85], intensity=float(power), range=9.0, castsShadows=False)

    cables, first = Mesh(), True
    def garland(a, b, sag, names, lit, turn=0):
        nonlocal first
        at = lambda t: add(mix(a, b, t), (0, -4 * sag * t * (1 - t), 0))
        cables.join(tube([at(i / 24) for i in range(25)], .014, 5))
        for i, name in enumerate(names):
            p = at((i + 1) / (len(names) + 1))
            if first: s.mesh(name, moorish_lantern(.52), ["PalaceGold", "LanternGlass"], p)
            else: s.instance("WestMinaretGarland_1", name, p, (0, 40 * i, 0))
            first = False
            if i + 1 in lit: s.tool("object_add_light", name=name.replace("Garland_", "GarlandLight_"), kind="point", position=[p[0], p[1] - .75, p[2]], color=[1, .72, .36], intensity=5.0, range=11.0, castsShadows=False)
    y = base + 11.4 * .74 + 1.2
    for side, x in (("West", -1), ("East", 1)):
        garland((x * 8.9, y, front + .3), (x * 7.6, 4.3, 3.0), 1.1, [f"{side}MinaretGarland_{i}" for i in range(1, 8)], (3, 5))
        cables.join(lathe([(0, 0), (.14, 0), (.12, .1), (.05, .16), (.04, 4.2), (0, 4.4)], 12), (x * 7.6, 0, 3.0))
    garland((-8.8, y - .3, front + .8), (8.8, y - .3, front + .8), 2.9, [f"CourtyardCenterGarland_{i}" for i in range(1, 10)], (4, 7))
    s.mesh("GarlandCables", cables, "Cable")
    for i, (x, z) in enumerate(((-3.6, 3.3), (3.6, 3.3), (-3.6, -8.2), (3.6, -8.2))): s.instance("WestMinaretGarland_1", f"FloorLantern_{i + 1}", (x, .66, z), (0, 30 * i, 0), .95)
    s.mesh("SilkRoadJar_1", jar(1.0, 0, 1), ["Clay", "GlazedTurquoise"], (-3.9, 0, 2.4))
    for i, (x, z, k) in enumerate(((-4.35, 2.75, .7), (3.95, 2.3, .9), (4.5, 2.7, .65), (-3.9, -9.0, 1.1), (3.9, -9.0, 1.1))): s.instance("SilkRoadJar_1", f"SilkRoadJar_{i + 2}", (x, 0, z), (0, 60 * i, 0), k)
    s.mesh("GroveTree_1", light_tree(height=7, seed=9, leaves=740, leaf=.52, spread=.42), ["NightBark", "NightLeaf", "NightLeafDark"], (-14.5, -.05, -10))
    for i, (x, z, k) in enumerate(((14.8, -10.5, 1), (-17.5, -4, 1.1), (18, -4.6, 1.1), (-16, -18, 1.4), (16.5, -18.5, 1.4), (-22, -13, 1.4), (22.5, -13, 1.4), (-13, -24, 1.5), (13.6, -25, 1.5))): s.instance("GroveTree_1", f"GroveTree_{i + 2}", (x, -.05, z), (0, 75 * i, 0), k)
    s.mesh("NightFern_1", palm(.1, 5, 6, .8), ["NightBark", "NightLeaf"], (-7.6, 0, -2.6))
    for i in range(26):
        x, z = rng.choice((-1, 1)) * rng.uniform(6.4, 12.5), rng.uniform(-8, 6.5)
        s.instance("NightFern_1", f"NightFern_{i + 2}", (x, -.02, z), (0, 50 * i, 0), rng.uniform(.6, 1.3))

    s.mesh("SilkRoadMoon", sphere(4.2, 40, 20), "MoonRock", (-27, 33, -72)); s.modifier("SilkRoadMoon", "subdivide", levels=2); s.modifier("SilkRoadMoon", "displace", strength=.16, noiseScale=.9, octaves=6, seed=4)
    stars = Mesh()
    for _ in range(230):
        a, up = rng.uniform(-.75, .75), rng.uniform(.10, .62)
        p, q = (95 * sin(a), 95 * up, -95 * cos(a)), rng.choice((.06, .08, .10, .17))
        c = [stars.point(add(p, d)) for d in ((q, 0, 0), (0, q, 0), (-q, 0, 0), (0, -q, 0))]
        stars.face(c)
    s.mesh("NightStars", stars, "StarLight")
    s.tool("object_add_light", name="SilverMoonKey", kind="directional", position=[-15, 19, 13], target=[0, 3, -8], color=[.55, .76, 1.0], intensity=2.6, castsShadows=True)
    s.tool("object_add_light", name="IwanSanctuaryFill", kind="point", position=[0, base + 3.4, front + .5], color=[1, .66, .30], intensity=24.0, range=16.0, castsShadows=True)
    s.tool("object_add_light", name="DomeTurquoiseUplight", kind="point", position=[0, base + 11.0, front + .9], color=[.3, .85, .95], intensity=20.0, range=14.0, castsShadows=False)
    s.tool("scene_purge_unused_materials")
