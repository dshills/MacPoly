"""A gothic nave with a great pipe organ. Sun falls through a leaded rose window and throws its colours on the marble floor."""
from scenes.parts_interior import *


def pipe(r=.06, h=2.4):
    """A tin pipe on a conical foot, with its mouth toward +Z. Slots: tin, dark."""
    foot = h * .20
    p = lathe([(r * .28, 0), (r, foot), (r, h), (r * 1.04, h + .006), (r * .86, h + .006), (r * .86, h - .05)], 24, 0, crease=20)
    p.join(box(r * 1.15, r * .42, r * .3, slot=1), (0, foot + r * .16, r * .80))
    p.join(blade(smooth_line([(0, foot + r * .60, r * .95), (0, foot + r * 1.5, r * .97), (0, foot + r * 2.7, r * .97)], 3), [r * .60, r * .59, r * .57, r * .52, r * .40, r * .24, r * .05], r * .07, (0, 0, 1), 8, 0))
    return p.join(box(r * 1.3, r * .10, r * .2), (0, foot + r * .08, r * .93))


def tower(r=.46, tall=2.75):
    """A round pipe tower without its pipes: a corbel below and a crown above. Slots: oak, gilt."""
    m = Mesh()
    m.join(lathe([(0, -.62), (.05, -.60), (.10, -.50), (r * .5, -.36), (r * .9, -.16), (r * 1.08, -.10), (r * 1.16, -.04), (r * 1.16, .04), (r * 1.06, .06), (0, .06)], 36, 0, crease=30)); m.join(lathe([(r * 1.165, -.02), (r * 1.18, -.01), (r * 1.18, .015), (r * 1.165, .025)], 36, 1)); m.join(sphere(.06, 14, 8, 1), (0, -.64, 0))
    top = tall + .14
    m.join(lathe([(0, 0), (r * 1.08, 0), (r * 1.08, .10), (r * 1.14, .14), (r * 1.12, .22), (r * 1.22, .28), (r * 1.30, .36), (r * 1.34, .46), (0, .46)], 36, 0, crease=30), (0, top, 0)); m.join(lathe([(r * 1.09, .10), (r * 1.155, .13), (r * 1.155, .15), (r * 1.12, .18)], 36, 1), (0, top, 0))
    for p, turn in around(12, r * 1.20): m.join(blade(smooth_line([(0, 0, 0), (0, .10, .03), (0, .18, .0)], 3), [.045, .055, .05, .045, .03, .015, .004], .012, (0, 0, 1), 8, 1), (p[0], top + .46, p[2]), (0, turn, 0))
    m.join(lathe(smooth_line([(r * .9, .46), (r * .7, .62), (r * .28, .74), (.10, .84), (.14, .92), (.05, 1.0), (.03, 1.14), (.06, 1.20), (0, 1.28)], 2), 24, 0, crease=180), (0, top, 0)); m.join(sphere(.075, 14, 8, 1), (0, top + 1.28, 0))
    for i in range(9):
        a = lerp(-98, 98, i / 8) * pi / 180
        m.join(blade([(sin(a) * r, top - .34, cos(a) * r), (sin(a) * r * 1.04, top - .14, cos(a) * r * 1.04), (sin(a) * r * 1.06, top + .02, cos(a) * r * 1.06)], [.008, .045, .075], .012, (sin(a), 0, cos(a)), 6, 1))
    return m


def organ():
    """The organ case and console, 5.8 wide, faces +Z. Slots: tin, dark, oak, gilt, filigree, ivory, ebony."""
    m, w = Mesh(), 5.8
    m.join(box(w, 2.7, 1.1, .01, 1, 2), (0, 0, -.35)); m.join(box(w + .16, .22, 1.24, .02, 2, 2), (0, 0, -.35))
    y = 2.62
    m.join(rail(w + .1, cornice(.26), 2), (0, y, .20)); m.join(box(w + .1, .26, 1.1, slot=2), (0, y, -.35)); m.join(rail(w + .1, [(0, 0), (.015, .004), (.015, .03), (0, .034)], 3), (0, y - .05, .20))
    for x in (-2.35, -1.55, 1.55, 2.35):
        m.join(picture_frame(.66, 2.02, 1.3, 2), (x, .38, .20)); m.join(picture_frame(.50, 1.86, .6, 3), (x, .46, .20)); m.join(box(.46, 1.80, .012, slot=4), (x, .49, .20))
    for x in (-2.78, -1.95, -1.12, 1.12, 1.95, 2.78): m.join(blade([(x, .26, .21), (x, 2.58, .21)], .045, .04, (0, 0, 1), 10, 2)); m.join(box(.13, .10, .12, .01, 1, 3), (x, 2.46, .22)); m.join(box(.13, .10, .12, .01, 1, 3), (x, .24, .22))
    m.join(box(w - .1, 4.2, .30, slot=2), (0, 2.8, -.72))
    base = 2.88
    for s in (-1, 1):
        m.join(box(1.16, .14, .34, .02, 2, 2), (s * 1.27, base - .06, .06)); m.join(box(1.16, .16, .30, .02, 2, 2), (s * 1.27, base + 2.86, .06)); m.join(rail(1.16, [(0, 0), (.02, .01), (.05, .06), (.08, .10), (.08, .14), (0, .14)], 3), (s * 1.27, base + 3.02, .21)); m.join(box(1.16, .14, .22, slot=2), (s * 1.27, base + 3.02, .10))
        for k in (-1, 1):
            curl = [(s * 1.27 + k * (.54 - .30 * t), base + 2.86 - .50 * (1 - t) ** 1.5 - .02, .23) for t in (i / 10 for i in range(11))]
            m.join(tube(curl, [.012 + .022 * i / 10 for i in range(11)], 8, 3)); m.join(torus(.075, .018, 20, 8, 3), (s * 1.27 + k * .40, base + 2.72, .23), (90, 0, 0)); m.join(torus(.045, .013, 16, 8, 3), (s * 1.27 + k * .24, base + 2.78, .23), (90, 0, 0))
        m.join(lathe([(0, 0), (.05, .0), (.06, .06), (.03, .10), (.09, .22), (.08, .32), (.03, .40), (.04, .46), (0, .54)], 18, 3), (s * 1.27, base + 3.16, .10))
    # Console: stepped keyboards, stop knobs, music desk, pedals.
    m.join(box(1.9, 1.62, .10, .01, 1, 2), (0, .22, .22)); m.join(box(1.72, .70, .62, .012, 1, 2), (0, .22, .50))
    for s in (-1, 1): m.join(prism([(.22, .22), (.95, .22), (.95, .92), (.80, 1.02), (.62, 1.30), (.46, 1.58), (.22, 1.62)], .07, 2), (s * .86, 0, 0), (0, -90, 0))
    for k in range(4):
        y, z = .94 + .085 * k, .72 - .13 * k
        m.join(box(1.24, .06, .30, .004, 1, 2), (0, y - .035, z - .05))
        for i in range(35):
            x = -.58 + .0341 * i
            slab(m, [(x - .0162, z + .11), (x + .0162, z + .11), (x + .0162, z - .04), (x - .0162, z - .04)], y + .042, .0015, .014, 5)
            if (i % 7) not in (2, 6): m.join(box(.015, .012, .075, slot=6), (x + .017, y + .040, z - .0))
        for s in (-1, 1):
            for j in range(3): m.join(lathe([(0, 0), (.007, 0), (.007, .03), (.016, .034), (.017, .044), (0, .048)], 12, 5), (s * (.665 + .05 * j), y + .05, z - .04), (90, 0, 0))
    m.join(box(1.0, .40, .02, .006, 1, 2), (0, 1.32, .30), (-14, 0, 0)); m.join(box(1.0, .02, .07, .006, 1, 2), (0, 1.32, .33)); m.join(box(.44, .30, .006, slot=5), (0, 1.34, .325), (-14, 0, 0))
    for i in range(25): m.join(box(.022 if i % 7 not in (1, 3, 6) else .03, .03, .55, .004, 1, 2 if i % 7 not in (1, 3, 6) else 6), (-.60 + .05 * i, .06, 1.05))
    m.join(box(1.34, .06, .05, .008, 1, 2), (0, .05, 1.36)); m.join(box(1.30, .05, .34, .012, 2, 2), (0, .56, 1.28))
    for s in (-1, 1): m.join(blade(smooth_line([(s * .62, 0, 1.28), (s * .60, .20, 1.28), (s * .57, .40, 1.28), (s * .60, .57, 1.28)], 3), [.03] * 10, [.15, .12, .09, .07, .06, .07, .09, .11, .13, .14], (1, 0, 0), 10, 2))
    return m


def floor_patch(tile=.8):
    """Octagonal marble slabs with small dark squares between. Slots: light, dark."""
    m, h, c = Mesh(), tile / 2, tile * .16
    g = .002
    slab(m, [(-h + c, h - g), (h - c, h - g), (h - g, h - c), (h - g, -h + c), (h - c, -h + g), (-h + c, -h + g), (-h + g, -h + c), (-h + g, h - c)], 0, .002, .006, 0)
    slab(m, [(h - c + g, h), (h, h + c - g), (h + c - g, h), (h, h - c + g)][::-1], 0, .002, .006, 1)
    return m, tile


def runner(length_z, width=1.7):
    """A carpet with gold bands and gentle waves. Slots: crimson, gold, dark red."""
    m = heightfield(width, length_z, lambda x, z: .014 + .004 * noise(x * 1.5, z * 1.2, 0, 4), 24, 60)
    for i, f in enumerate(m.faces):
        e = width / 2 - abs(m.points[f[0]][0] + m.points[f[2]][0]) / 2
        m.slots[i] = 2 if e < .07 else 1 if e < .14 else 2 if .21 < e < .28 else 0
    return m


def corona(r=.75):
    """A hanging iron ring of candles. One iron slot; the candles stand at 0.05 above it."""
    m = Mesh().join(sweep(circle(r, 64), [(0, -.04), (.012, -.04), (.018, 0), (.012, .04), (0, .04), (-.01, 0)], True, ring=True), rot=(90, 0, 0))
    for k, (p, turn) in enumerate(around(12, r)):
        m.join(lathe([(0, .03), (.02, .03), (.05, .05), (.052, .062), (0, .055)], 16), p)
        m.join(lathe([(0, -.16), (.016, -.13), (.008, -.10), (.02, -.05), (0, -.04)], 10), p)
        if k % 3 == 0: m.join(tube([p, (0, 1.2, 0)], .007, 6))
    return m.join(torus(.05, .010, 20, 8), (0, 1.22, 0), (90, 0, 0)).join(tube([(0, 1.26, 0), (0, 7, 0)], .010, 6))


def build(s):
    bare(s, ["OrganPipeGalleryFill", "CandleWarm_L", "CandleWarm_R", "configure_atmosphere", "CathedralRoseSunbeam"], {
        "NaveCarraraMarble": {"patternScale": 1.3, "baseColor": [.66, .63, .57, 1], "roughness": .16, "clearcoat": .5},
        "GothicLimestoneAshlar": {"surfacePattern": "none", "baseColor": [.50, .44, .35, 1], "roughness": .82},
        "OrganFiligreeOak": {"patternScale": 1.9, "metallic": .3},
        "BrushedTinOrganPipes": {"baseColor": [.74, .74, .76, 1], "roughness": .20, "surfacePattern": "none"},
        "GildedIvoryKeys": {"baseColor": [.83, .57, .21, 1], "metallic": 1.0, "roughness": .28},
        "CausticRoseGlass": {"surfacePattern": "none", "baseColor": [.85, .06, .10, 1], "clearcoat": 0.0, "emissive": [.22, .012, .02]},
        "SanctuaryCashmereRunner": {"patternScale": 7, "baseColor": [.34, .02, .035, 1]},
        "ThresholdCobblestone": {"patternScale": 2.6, "roughness": .7},
        "CandleFlameGlow": {"emissive": [7, 3.8, 1.1]},
        "configure_post_process": {"anamorphicGlare": .08, "bloomIntensity": .3, "filmGrain": .04},
        "environment_set": {"ambientIntensity": .14, "exposureStops": -.1},
        "CathedralHeroCam": {"position": [2.1, 1.95, 6.6], "target": [.05, 3.25, -3.0], "focalLengthMM": 21.0}})
    s.fstop, s.focus = 8, 8.5
    s.material("StoneB", (.44, .385, .30), .85); s.material("StoneC", (.55, .49, .40), .80); s.material("VaultWeb", (.58, .53, .45), .85)
    s.material("DarkMarble", (.05, .045, .05), .16, clearcoat=.5, surfacePattern="marble", patternScale=2)
    s.material("Lead", (.05, .05, .055), .6, .6); s.material("OrganOak", (.15, .065, .025), .42, clearcoat=.25, surfacePattern="woodGrain", patternScale=9)
    s.material("PipeMouth", (.015, .012, .01), .8); s.material("Ivory", (.80, .75, .62), .3); s.material("Ebony", (.015, .013, .012), .3); s.material("Iron", (.04, .038, .036), .5, .8)
    s.material("CarpetGold", (.52, .32, .09), .9); s.material("CarpetDark", (.13, .008, .02), .95)
    glass = {"GlassBlue": (.03, .10, .75), "GlassGold": (1, .62, .10), "GlassGreen": (.06, .50, .18), "GlassViolet": (.36, .08, .62)}
    for n, c in glass.items(): s.material(n, c, .025, transmission=.96, ior=1.5, emissive=[v * .14 for v in c])
    panes = ["CausticRoseGlass", "GlassBlue", "GlassGold", "GlassGreen", "GlassViolet"]
    stone = ["GothicLimestoneAshlar", "StoneB", "StoneC"]

    cx, half, spring = 1.0, 4.8, 5.4
    patch, size = floor_patch(.8)
    tile_floor(s, "CathedralMarbleNave", patch, size, ["NaveCarraraMarble", "DarkMarble"], cx - 4.0, cx + 4.0, -6.8, 8.4)
    for k, x in enumerate((-4.4, 4.4)): s.mesh("CobbleEntryStrip" if not k else "CobbleEntryStrip_R", box(.8, .10, 15.2, .006, 1), "ThresholdCobblestone", (cx + x, -.10, .8))
    s.mesh("CrimsonKnitRunner", runner(11), ["SanctuaryCashmereRunner", "CarpetGold", "CarpetDark"], (cx, .002, 3.4))

    # Walls: a solid slab for shadow, then a face of cut stone.
    rose_y, rose_z, r = 3.95, -.50, 2.25
    s.mesh("LeftWallPierBack", holed_wall(16, 12.4, .5, 0, rose_y, r + .12), "StoneB", (cx - half - .30, 0, rose_z), (0, 90, 0))
    s.mesh("LeftWallDado", ashlar(16, 12, .46, 1.0, 2, 3, inside=lambda x, y: hypot(x, y - rose_y) < r + .30), stone, (cx - half, 0, rose_z), (0, 90, 0))
    s.mesh("RightNaveWall", box(.5, 12.4, 16), "StoneB", (cx + half + .30, 0, -.5)); s.mesh("RightNaveWall_Face", ashlar(16, 12, .46, 1.0, 3, 3), stone, (cx + half, 0, -.5), (0, -90, 0))
    s.mesh("ApseBackWall", box(10.6, 12.4, .5), "StoneB", (cx, 0, -6.75)); s.mesh("ApseBackWall_Face", ashlar(9.8, 12, .46, 1.0, 4, 3, inside=lambda x, y: abs(x) < 2.7 and y < 6.4), stone, (cx, 0, -6.45))
    s.mesh("CathedralVaultCeiling", box(10.8, .4, 16), "StoneB", (cx, 12.0, .4))
    rose_window(s, "SunlitRoseWindow", r, ["GothicLimestoneAshlar", "Lead", *panes], (cx - half - .04, rose_y, rose_z), side=True)

    # Vaults over three bays, on clustered piers.
    edges = [-6.4, -3.4, 2.4, 8.2]
    for k in (1, 0, 2):
        a, b = edges[k], edges[k + 1]
        if k == 1: s.mesh("RibVault_1", rib_vault(2 * half, b - a, .62, .10), ["VaultWeb", "GothicLimestoneAshlar"], (cx, spring, (a + b) / 2))
        else: s.instance("RibVault_1", f"RibVault_{k}", (cx, spring, (a + b) / 2), scale=(1, 1, (b - a) / 5.8))
    s.mesh("SanctuaryCol_L", cluster(spring + .02, .24, 8, .075), "GothicLimestoneAshlar", (cx - half + .12, 0, -3.4)); s.instance("SanctuaryCol_L", "SanctuaryCol_R", (cx + half - .12, 0, -3.4))
    for n, x, z in (("L2", -1, 2.4), ("R2", 1, 2.4), ("L0", -1, -6.3), ("R0", 1, -6.3)): s.instance("SanctuaryCol_L", "SanctuaryCol_" + n, (cx + x * (half - .12), 0, z))
    s.mesh("BlindArcade", blind_arcade(6, .80, 1.45), "StoneC", (cx + half, 0, -.5), (0, -90, 0))
    s.mesh("RightLancet", lancet(1.5, 4.6, 2, seed=5), ["GothicLimestoneAshlar", "Lead", *panes], (cx + half - .02, 2.15, .55), (0, -90, 0)); s.instance("RightLancet", "RightLancet_2", (cx + half - .02, 2.15, -1.65), (0, -90, 0))

    s.mesh("NotreDameGrandOrgan", organ(), ["BrushedTinOrganPipes", "PipeMouth", "OrganOak", "GildedIvoryKeys", "OrganFiligreeOak", "Ivory", "Ebony"], (cx, 0, -5.45))
    s.mesh("OrganTower", tower(), ["OrganOak", "GildedIvoryKeys"], (cx - 2.35, 2.88, -5.35)); s.instance("OrganTower", "OrganTower_R", (cx + 2.35, 2.88, -5.35)); s.instance("OrganTower", "OrganTower_C", (cx, 2.88, -5.35), scale=(1.30, 1.22, 1.30))
    s.mesh("OrganPipe", pipe(), ["BrushedTinOrganPipes", "PipeMouth"], (0, 0, 0)); s.calls.pop()
    places = []
    for x, r, tall, count in ((-2.35, .46, 2.75, 7), (0, .60, 3.35, 9), (2.35, .46, 2.75, 7)):
        for i in range(count):
            a, drop = lerp(-88, 88, i / (count - 1)) * pi / 180, abs(2 * i / (count - 1) - 1)
            places.append((x + r * .90 * sin(a), r * .90 * cos(a), r * 1.28 / count * (1.12 - .15 * drop), tall * (1 - .20 * drop), a * 180 / pi))
    for side in (-1, 1):
        for i in range(9): places.append((side * (.80 + .117 * i), .04, .052, 1.95 + .55 * abs(i - 4) / 4, 0))
    for k, (x, z, r, h, turn) in enumerate(places):
        spot = ((cx + x, 2.94, -5.35 + z), (0, turn, 0), (r / .06, h / 2.4, r / .06))
        if k: s.instance("OrganPipe", f"OrganPipe_{k}", *spot)
        else: s.place("OrganPipe", *spot)
    s.mesh("AltarCandle_L", candle_stand(1.05, .46, .055), ["GildedIvoryKeys", "CathedralBeeswax", "CandleFlameGlow", "Ebony"], (cx - 1.75, 0, -3.0)); s.instance("AltarCandle_L", "AltarCandle_R", (cx + 1.75, 0, -3.0))
    for k, (x, z, q) in enumerate(((-2.25, -3.3, .82), (2.25, -3.3, .82))): s.instance("AltarCandle_L", f"AltarCandle_{k}", (cx + x, 0, z), scale=q)
    s.mesh("CoronaLamp", corona(), "Iron", (cx, 6.5, -1.7))
    for k, (p, _) in enumerate(around(12, .75)):
        at = (cx + p[0], 6.55, -1.7 + p[2])
        if k: s.instance("CoronaCandle", f"CoronaCandle_{k}", at)
        else: s.mesh("CoronaCandle", candle(.17, .017), ["CathedralBeeswax", "CandleFlameGlow", "Ebony"], at)
    s.mesh("ChoirStall", pew(2.3), "OrganOak", (cx + 3.75, 0, .9), (0, 90, 0))
    for k, (x, z) in enumerate(((3.75, -1.7), (-3.75, -1.9), (-3.75, .9))): s.instance("ChoirStall", f"ChoirStall_{k}", (cx + x, 0, z), (0, 90 if x > 0 else -90, 0))

    s.tool("object_add_light", name="CathedralRoseSunbeam", kind="directional", position=[-9.6, 11.0, 1.2], target=[.4, 0, -.7], color=[1, .93, .80], intensity=26, castsShadows=True)
    s.tool("add_area_light", name="OrganPipeGalleryFill", position=[cx + 2.6, 6.4, 1.6], target=[cx, 4.2, -5.4], width=2.0, height=1.4, color=[1, .80, .55], intensity=17, castsShadows=True)
    s.tool("add_area_light", name="ClerestoryCool", position=[cx - 2.5, 8.2, 5.5], target=[cx + 1, 3.0, -2.0], width=3.0, height=2.0, color=[.62, .76, 1], intensity=6, castsShadows=True)
    s.tool("add_area_light", name="VaultGlow", position=[cx, 4.6, 1.0], target=[cx, 11, -1.0], width=2.4, height=2.4, color=[1, .82, .60], intensity=4.5, castsShadows=False)
    for n, x in (("L", -1.75), ("R", 1.75)): s.tool("object_add_light", name="CandleWarm_" + n, kind="point", position=[cx + x, 1.68, -2.94], color=[1, .66, .30], intensity=4.5, range=6, castsShadows=True)
    s.tool("object_add_light", name="CoronaGlow", kind="point", position=[cx, 6.85, -1.4], color=[1, .68, .34], intensity=9, range=9, castsShadows=True)
