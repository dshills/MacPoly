"""A marble nave: moulded pointed arches, ribbed vaults, a checkered floor, carved pews, stained glass, and an altar with a jewelled reliquary."""
from scenes.parts_interior import *


def altar():
    """A carved walnut altar with a marble top, 2.9 wide. Slots: walnut, gold, marble, linen."""
    m, w = Mesh(), 2.9
    m.join(box(w - .1, .84, 1.0, .006, 1), (0, .06, 0)); m.join(box(w + .06, .09, 1.14, .02, 2)); m.join(box(w + .04, .06, 1.12, .015, 2), (0, .86, 0)); m.join(box(w + .30, .075, 1.30, .022, 3, 2), (0, .915, 0))
    for i in range(5):
        x = -1.12 + .56 * i
        m.join(picture_frame(.46, .62, .8), (x, .18, .50)); arch_line = pointed(.32, .27, .8, 7)
        m.join(sweep(arch_line, [(.03, 0), (.03, .02), (.015, .028), (0, .018), (0, 0)], slot=1), (x, .24, .50))
        for k in range(8): m.join(blade([(0, .025, .008), (0, .055, .020), (0, .085, .008)], [.006, .020, .003], .006, (0, 0, 1), 6, 1), (x, .47, .50), (0, 0, 45 * k))
        m.join(sphere(.02, 10, 6, 1), (x, .47, .512))
    for i in range(6):
        x = -1.40 + .56 * i
        m.join(lathe([(.03, 0), (.045, .02), (.028, .05), (.030, .12), (.022, .62), (.032, .66), (.045, .70), (.045, .74), (0, .74)], 14, 1), (x, .11, .52))
    cloth = heightfield(1.5, 1.34, lambda x, z: .004, 30, 4, smooth=True).set(3)
    fall = Mesh()
    fall.grid([[(x, y, .665 + .012 * (1 + sin(x * 22)) * (0 if y > .97 else (.99 - y) / .4)) for x in (1.5 * (i / 48 - .5) for i in range(49))] for y in (.52, .60, .72, .84, .95, .994)], slot=3)
    fall.grid([[(x, y, .668 + .012 * (1 + sin(x * 22)) * ((.99 - y) / .4)) for x in (1.5 * (i / 48 - .5) for i in range(49))] for y in (.535, .575)], slot=1)
    return m.join(cloth, (0, .991, 0)).join(fall)


def monstrance():
    """A gold sunburst stand for the gem. Slots: gold, ruby."""
    m = Mesh().join(lathe(smooth_line([(.22, 0), (.225, .03), (.18, .05), (.13, .08), (.06, .13), (.035, .18), (.07, .22), (.07, .25), (.03, .29), (.025, .36), (.06, .42), (.15, .47), (.17, .50), (.12, .50), (.05, .47)], 3) , 40, crease=60)).join(cylinder(.21, .01, 40))
    for p, turn in around(8, .19): m.join(sphere(.016, 10, 6, 1), (p[0], .046, p[2]))
    y = .86
    m.join(sweep(circle(.40, 72), [(0, -.02), (.03, -.02), (.04, 0), (.03, .02), (0, .02), (-.01, 0)], True, ring=True), (0, y, 0)); m.join(sweep(circle(.335, 72), [(0, -.01), (.012, -.01), (.012, .01), (0, .01)], True, ring=True), (0, y, 0))
    for k in range(32):
        a, long = tau * k / 32, .22 if k % 2 == 0 else .13
        m.join(blade([(.43 * cos(a), .43 * sin(a), 0), ((.43 + long * .6) * cos(a), (.43 + long * .6) * sin(a), 0), ((.43 + long) * cos(a), (.43 + long) * sin(a), 0)], [.017, .010, .001], .006, (0, 0, 1), 6), (0, y, 0))
        if k % 4 == 0: m.join(sphere(.018, 10, 6, 1), (.368 * cos(a), y + .368 * sin(a), .012)); m.join(tube([(.335 * cos(a), .335 * sin(a), 0), (.40 * cos(a), .40 * sin(a), 0)], .008, 6), (0, y, 0))
    for s in (-1, 1): m.join(tube(smooth_line([(s * .10, .47, 0), (s * .20, .50, 0), (s * .22, .58, 0), (s * .16, .56, 0)], 4), .010, 8))
    m.join(box(.05, .20, .02, .006, 1), (0, y + .44, 0)); m.join(box(.15, .045, .02, .006, 1), (0, y + .54, 0))
    return m


def gem(r=.17):
    """A brilliant cut stone, point down, with its girdle on Y = 0."""
    m, n = Mesh(), 16
    ring = lambda q, y, off: [m.point((q * cos(tau * (i + off) / n), y, q * sin(tau * (i + off) / n))) for i in range(n)]
    table, star, girdle, low, tip = ring(r * .56, r * .34, 0), ring(r * .80, r * .20, .5), ring(r, .0, 0), ring(r * .52, -r * .46, .5), m.point((0, -r * .86, 0))
    m.face(table[::-1])
    for i in range(n):
        j = (i + 1) % n
        m.face((table[i], table[j], star[i])); m.face((star[i], table[j], star[j])); m.face((star[i], star[j], girdle[j])); m.face((star[i], girdle[j], girdle[i])); m.face((girdle[i], girdle[j], low[i])); m.face((low[i], girdle[j], low[j])); m.face((low[i], low[j], tip))
    return m


def build(s):
    bare(s, ["AltarSanctuarySpot", "ClerestoryKey_L", "ClerestoryFill_R", "CandleGlow_L", "CandleGlow_R", "configure_atmosphere", "RelicHalo"], {
        "NaveCheckerMarble": {"surfacePattern": "marble", "patternScale": 1.4, "baseColor": [.74, .70, .62, 1], "roughness": .10, "clearcoat": .6},
        "CarraraMarble": {"patternScale": 1.3, "baseColor": [.68, .64, .57, 1], "roughness": .32, "clearcoat": .15},
        "NeroMarquina": {"patternScale": 1.7, "roughness": .2},
        "SanctuaryTerrazzo": {"patternScale": 5.5, "baseColor": [.62, .56, .48, 1]},
        "ChoirWalnut": {"baseColor": [.19, .085, .035, 1], "patternScale": 9, "roughness": .36},
        "BrushedAltarGold": {"surfacePattern": "none", "baseColor": [.84, .58, .22, 1], "roughness": .26},
        "ReliquaryDiamond": {"dispersion": .6},
        "RoseGlassGold": {"emissive": [.85, .44, .05]}, "RoseGlassRuby": {"emissive": [.75, .02, .03]}, "RoseGlassSapphire": {"emissive": [.03, .10, .90]},
        "CandleFlame": {"emissive": [6, 3.2, .9]},
        "environment_set": {"ambientIntensity": .10, "exposureStops": -.1},
        "CathedralNaveCam": {"position": [.55, 1.75, 6.4], "target": [0, 3.35, -6.5], "focalLengthMM": 23.0}})
    s.fstop, s.focus = 8, 11
    s.material("RoseGlassEmerald", (.04, .42, .16), .1, emissive=[.03, .36, .12]); s.material("RoseGlassViolet", (.30, .06, .55), .1, emissive=[.26, .04, .55])
    s.material("NaveDark", (.05, .045, .05), .10, clearcoat=.6, surfacePattern="marble", patternScale=1.8)
    s.material("VaultWeb", (.60, .54, .45), .8); s.material("Lead", (.05, .05, .055), .6, .5); s.material("Linen", (.78, .75, .68), .9, doubleSided=True)
    s.material("Beeswax", (.90, .76, .48), .4, subsurface=.6, subsurfaceColor=[1, .5, .15]); s.material("Wick", (.03, .02, .02), .9)
    s.material("ScreenBlue", (.02, .045, .13), .5); s.material("ScreenRed", (.19, .012, .02), .5)
    s.material("Ruby", (.45, .01, .03), .06, clearcoat=1.0); s.material("Runner", (.27, .018, .03), .95, sheenColor=[.5, .1, .12]); s.material("RunnerGold", (.50, .31, .09), .9)
    panes = ["RoseGlassSapphire", "RoseGlassRuby", "RoseGlassGold", "RoseGlassEmerald", "RoseGlassViolet"]

    patch, size = checker(.66)
    tile_floor(s, "NaveFloor", patch, size, ["NaveCheckerMarble", "NaveDark"], -6.6, 6.6, -10.0, 7.2)
    # Nave: three bays on clustered piers, with side aisles behind.
    half, spring, sharp = 3.9, 4.5, .74
    edges = [-7.2, -2.6, 2.0, 6.6]
    pier = cluster(spring + .02, .24, 8, .075)
    k = 0
    for z in edges:
        for side in (-1, 1):
            if k: s.instance("NaveCol_L1", f"NaveCol_{'L' if side < 0 else 'R'}{edges.index(z) + 1}", (side * half, 0, z))
            else: s.mesh("NaveCol_L1", pier, "CarraraMarble", (side * half, 0, z))
            k += 1
    arch3 = Mesh().join(moulded_arch(2 * half - .5, 0, sharp, .42, .62, 12))
    for n, z in (("Apse", -7.2), ("Mid", -2.6), ("Front", 2.0)):
        if n == "Apse": s.mesh("NaveArch_Apse", arch3, "CarraraMarble", (0, spring + .02, z))
        else: s.instance("NaveArch_Apse", "NaveArch_" + n, (0, spring + .02, z))
    for i, (a, b) in enumerate(zip(edges, edges[1:])):
        z = (a + b) / 2
        if i: s.instance("NaveVault_0", f"NaveVault_{i}", (0, spring, z))
        else: s.mesh("NaveVault_0", rib_vault(2 * half, b - a, sharp, .085), ["VaultWeb", "CarraraMarble"], (0, spring, z))
    side_arch = moulded_arch(3.9, 0, .74, .34, .5, 10)
    rise = arch_rise(3.9, .74)
    # Walls above the side arches, with the opening cut out.
    line = pointed(3.9, 0, .74, 12)
    over = prism([(-2.3, 0), (-1.95, 0)] + line[::-1][1:-1] + [(1.95, 0), (2.3, 0), (2.3, 7.0), (-2.3, 7.0)], .30)
    aisle = Mesh().join(box(4.6, 9, .3)).join(rail(4.6, [(0, 0), (.06, 0), (.06, .30), (.04, .34), (.02, .36), (0, .36)], 1), (0, 0, .15)).join(rail(4.6, [(0, 0), (.02, 0), (.06, .04), (.05, .09), (0, .10)], 1), (0, 1.55, .15))
    for x in (-1.72, 1.72): aisle.join(picture_frame(.80, .95, 1.3, 1), (x, .48, .15)); aisle.join(picture_frame(.80, 3.9, 1.3, 1), (x, 1.80, .15))
    aisle.join(picture_frame(2.0, .95, 1.3, 1), (0, .48, .15))
    n = 0
    for i, (a, b) in enumerate(zip(edges, edges[1:])):
        for side in (-1, 1):
            z, turn = (a + b) / 2, -90 * side
            tag = f"{'L' if side < 0 else 'R'}{i + 1}"
            if n:
                s.instance("SideArch_L1", "SideArch_" + tag, (side * half, spring, z), (0, turn, 0)); s.instance("Triforium_L1", "Triforium_" + tag, (side * (half + .18), spring + .02, z), (0, turn, 0)); s.instance("NaveWall_L", "NaveWall_R" if n == 1 else "NaveWall_" + tag, (side * 6.3, 0, z), (0, turn, 0)); s.instance("AisleWindow_L1", "AisleWindow_" + tag, (side * 6.13, 1.95, z), (0, turn, 0))
            else:
                s.mesh("SideArch_L1", side_arch, "CarraraMarble", (side * half, spring, z), (0, turn, 0)); s.mesh("Triforium_L1", over, "VaultWeb", (side * (half + .18), spring + .02, z), (0, turn, 0)); s.mesh("NaveWall_L", aisle, ["NeroMarquina", "CarraraMarble"], (side * 6.3, 0, z), (0, turn, 0))
                s.mesh("AisleWindow_L1", lancet(1.55, 4.1, 2, seed=4), ["CarraraMarble", "Lead", *panes], (side * 6.13, 1.95, z), (0, turn, 0))
            n += 1
    s.mesh("NaveVaultCeiling", box(13.2, .3, 18), "VaultWeb", (0, 11.6, -1)); s.mesh("AisleCeiling_L", box(2.6, .2, 14), "VaultWeb", (-5.1, 8.6, -.3)); s.instance("AisleCeiling_L", "AisleCeiling_R", (5.1, 8.6, -.3))

    # Apse wall with its rose and a gilded screen behind the altar.
    rose_y, r = 5.75, 1.75
    s.mesh("ApseWall", holed_wall(13, 11.8, .5, 0, rose_y, r + .1), "NeroMarquina", (0, 0, -9.5))
    rose_window(s, "RoseFrameOuter", r, ["CarraraMarble", "Lead", *panes], (0, rose_y, -9.2), 12, seed=6)
    trim = Mesh().join(sweep(circle(r + .42, 72), [(o * 1.6, z * 1.6) for o, z in PICTURE], True), (0, rose_y, 0))
    for x in (-3.3, 3.3): trim.join(picture_frame(1.5, 4.6, 1.7), (x, 1.0, 0)); trim.join(picture_frame(1.2, 4.3, .7), (x, 1.15, 0))
    s.mesh("ApsePanels", trim, "BrushedAltarGold", (0, 0, -9.24))
    screen = Mesh().join(box(5.0, .5, .5, .015, 1), (0, 0, 0)).join(box(5.1, .10, .58, .02, 2, 1), (0, .5, 0)).join(box(4.9, 2.1, .12), (0, .6, -.15)).join(rail(5.0, cornice(.22), 0), (0, 2.62, -.09))
    for i in range(7):
        x = -2.1 + .7 * i
        screen.join(sweep(pointed(.50, 1.35, .85, 8), [(.05, 0), (.05, .05), (.03, .08), (.01, .07), (0, .03), (0, 0)], slot=1), (x, .66, -.09)); screen.join(box(.50, 1.30, .012, slot=2 + i % 2), (x, .66, -.09))
        screen.join(sweep(foil(4, .075, 5), [(.02, 0), (.02, .02), (0, .02), (0, 0)], True, 1), (x, 2.36, -.09))
        g = 1.0 - .10 * abs(i - 3)
        screen.join(blade([(x, 2.84, -.02), (x, 2.84 + .30 * g, -.02), (x, 2.84 + .55 * g, -.02)], [.09, .05, .004], [.05, .03, .004], (0, 0, 1), 8, 1)); screen.join(sphere(.035, 10, 6, 1), (x, 2.86 + .56 * g, -.02))
    for i in range(8): screen.join(stem(1.96, .030, 10, slot=1), (-2.45 + .7 * i, .62, -.02))
    s.mesh("AltarScreen", screen, ["ChoirWalnut", "BrushedAltarGold", "ScreenBlue", "ScreenRed"], (0, .48, -8.3))

    step = lambda w, d: Mesh().join(box(w, .16, d, .0)).join(box(w + .06, .04, d + .06, .014, 2), (0, .12, 0))
    s.mesh("ChancelStep1", step(6.6, 5.2), "SanctuaryTerrazzo", (0, 0, -6.75)); s.mesh("ChancelStep2", step(5.7, 4.3), "SanctuaryTerrazzo", (0, .16, -6.95)); s.mesh("ChancelStep3", step(4.8, 3.4), "SanctuaryTerrazzo", (0, .32, -7.15))
    s.mesh("AltarBase", altar(), ["ChoirWalnut", "BrushedAltarGold", "CarraraMarble", "Linen"], (0, .48, -6.75))
    top = 1.478
    s.mesh("ReliquaryPedestal", monstrance(), ["BrushedAltarGold", "Ruby"], (0, top, -6.75)); s.mesh("SanctuaryRelicGem", gem(.20), "ReliquaryDiamond", (0, top + .84, -6.75), (68, 0, 0))
    s.mesh("AltarCandle", candle_stand(.42, .34, .024), ["BrushedAltarGold", "Beeswax", "CandleFlame", "Wick"], (-1.28, top, -6.85))
    for q, x in enumerate((-.98, -.68, .68, .98, 1.28)): s.instance("AltarCandle", f"AltarCandle_{q}", (x, top, -6.85), scale=(1, 1.12 - .12 * (abs(x) - .68) / .6, 1))
    s.mesh("SanctuaryCandelabra_L", candle_stand(1.35, .50, .05), ["BrushedAltarGold", "Beeswax", "CandleFlame", "Wick"], (-2.05, .48, -6.1)); s.instance("SanctuaryCandelabra_L", "SanctuaryCandelabra_R", (2.05, .48, -6.1))
    s.instance("SanctuaryCandelabra_L", "ChancelCandle_L", (-2.75, 0, -3.75)); s.instance("SanctuaryCandelabra_L", "ChancelCandle_R", (2.75, 0, -3.75))

    # Pews, and a carpet up the middle.
    s.mesh("Pew_L1", pew(2.15), "ChoirWalnut", (-2.15, 0, 3.3))
    rows = [3.3, 2.2, 1.1, 0, -1.1, -2.2]
    for q, z in enumerate(rows):
        for side in (-1, 1):
            if q or side > 0: s.instance("Pew_L1", f"Pew_{'L' if side < 0 else 'R'}{q + 1}", (side * 2.15, 0, z))
    carpet = heightfield(1.15, 10.4, lambda x, z: .008 + .003 * noise(x * 2, z * 1.4, 0, 2), 16, 40)
    for f_, face in enumerate(carpet.faces):
        e = .575 - abs(carpet.points[face[0]][0] + carpet.points[face[2]][0]) / 2
        carpet.slots[f_] = 1 if .06 < e < .14 else 0
    s.mesh("NaveCarpet", carpet, ["Runner", "RunnerGold"], (0, .002, 1.05))

    s.tool("object_add_light", name="AltarSanctuarySpot", kind="spot", position=[1.2, 7.6, -3.4], target=[0, 1.4, -6.8], color=[1, .86, .60], intensity=130, range=18, innerConeDegrees=16, outerConeDegrees=34, castsShadows=True)
    s.tool("object_add_light", name="ClerestorySun", kind="spot", position=[-3.2, 8.6, 5.0], target=[2.2, .6, -2.6], color=[1, .80, .54], intensity=230, range=22, innerConeDegrees=14, outerConeDegrees=30, castsShadows=True)
    s.tool("add_area_light", name="ClerestoryKey_L", position=[-2.2, 6.6, 3.6], target=[1.4, 2.0, -5.0], width=2.4, height=1.8, color=[1, .86, .66], intensity=9, castsShadows=True)
    s.tool("add_area_light", name="ClerestoryFill_R", position=[3.0, 5.0, 5.8], target=[-1.0, 3.0, -4.5], width=2.2, height=1.8, color=[.52, .68, 1], intensity=5, castsShadows=True)
    s.tool("add_area_light", name="VaultGlow", position=[0, 4.4, 0], target=[0, 10, -1.5], width=2.6, height=2.6, color=[1, .84, .62], intensity=4, castsShadows=False)
    for n, side in (("L", -1), ("R", 1)):
        s.tool("object_add_light", name="CandleGlow_" + n, kind="point", position=[side * 2.0, 2.65, -5.95], color=[1, .66, .30], intensity=4, range=7, castsShadows=True)
        s.tool("add_area_light", name="AisleWindowLight_" + n, position=[side * 5.95, 4.0, .0], target=[0, 1.0, -1.0], width=2.2, height=3.4, color=[.60, .62, .95] if side < 0 else [.95, .70, .60], intensity=4.5, castsShadows=True)
