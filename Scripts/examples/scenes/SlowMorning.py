"""A slow breakfast at a window: a still life in low morning sun.

One unit is ten centimeters. See parts_slowmorning.py."""
from scenes.parts_slowmorning import *
from kit import box

SUN = unit((.82, .37, -.44))  # toward the sun
HONEY_DEPTH = {"tintDepth": .5}  # light has traveled 5 cm when it has the honey's full color


def build(s):
    rng = random.Random(11)
    s.tool("scene_new", template="empty", name="Slow Morning")
    steps = lambda *list_: s.tool("build_steps", label="Paint a surface", steps=list(list_))
    folder = s._temp

    # ---- Pictures -------------------------------------------------------
    def picture(name, file): s.tool("image_add", name=name, path=str(jpeg(folder / file, 86) if file in solid else folder / file))
    solid = ("label.png", "plate.png", "cup.png", "crema.png", "garden.png", "weave.png", "weave-bumps.png")
    tones(folder / "colors.png"); picture("Breakfast Colors", "colors.png")
    weave(folder); picture("Linen Weave", "weave.png"); picture("Linen Threads", "weave-bumps.png")
    stoneware(folder / "plate.png", 640, 3, (233, 224, 205), (150, 104, 66)); picture("Speckled Glaze", "plate.png")
    cup_glaze(folder / "cup.png"); picture("Poured Glaze", "cup.png")
    crema(folder / "crema.png"); picture("Crema", "crema.png")
    garden(folder / "garden.png"); picture("Garden Light", "garden.png")
    vase_light(folder / "vase-light.png"); picture("Light through Water", "vase-light.png")
    steam(folder / "steam.png"); picture("Steam", "steam.png")
    sheer_linen(folder / "curtain.png", 11); picture("Sheer Folds", "curtain.png")
    half = half_fig(1)
    wood_maps(folder, "boards", TABLE); crust(folder); fig_skin(folder); fig_flesh(folder, half.ring); berry_skin(folder); petals(folder); butter_maps(folder)
    honey_maps(folder, "honey", cloudiness=.22); label(folder / "label.png"); picture("Honey Label", "label.png")
    worn(folder / "plate-shine.png", 640, 5, .34, 130, 26); worn(folder / "cup-shine.png", 512, 6, .30, 50, 18)
    for name, file, kinds in (("Table Boards", "boards", "cbs"), ("Baked Dough", "crust", "cbs"), ("Fig Skin", "figskin", "cbs"), ("Fig Threads", "figflesh", "cbs"),
                              ("Berry Bloom", "berry", "cs"), ("Swirled Honey", "honey", "bs"), ("Petal Veins", "petals", "cb"), ("Cut Butter", "butter", "cb"), ("Plate Wear", "plate", "s"), ("Cup Wear", "cup", "s")):
        for k in kinds: picture(name + {"c": "", "b": " Relief", "s": " Shine"}[k], file + {"c": "", "b": "-bumps", "s": "-shine"}[k] + ".jpg")

    # ---- Materials ------------------------------------------------------
    def mat(name, color=(1, 1, 1), rough=.5, metal=0.0, image=None, bumps=None, shine=None, extra=None, **more):
        """`shine` is a picture of the roughness."""
        s.material(name, color, 1.0 if shine else rough, metal, **more)
        todo = []
        if extra: todo.append({"op": "material.set", "materialID": name, "settings": extra})
        if image: todo.append({"op": "material.texture", "materialID": name, "channel": "baseColor", "imageID": image})
        if bumps: todo.append({"op": "material.texture", "materialID": name, "channel": "normal", "imageID": bumps})
        if shine: todo.append({"op": "material.texture", "materialID": name, "channel": "metallicRoughness", "imageID": shine})
        if todo: steps(*todo)
        return name
    def painted(name, picture, color=(1, 1, 1), depth=1.0, **more):
        return mat(name, color, image=picture, bumps=picture + " Relief", shine=picture + " Shine", extra={"normalScale": depth}, **more)
    C = "Breakfast Colors"
    painted("Baked Crust", "Baked Dough", depth=1.1, doubleSided=True)
    painted("Fig Skin", "Fig Skin")
    painted("Fig Flesh", "Fig Threads", depth=1.6, clearcoat=.65, clearcoatRoughness=.13, subsurface=.12, subsurfaceColor=[1, .75, .68])
    mat("Blueberry Skin", image="Berry Bloom", shine="Berry Bloom Shine")
    mat("Petals", rough=.62, image="Petal Veins", bumps="Petal Veins Relief", emissive=[.21, .19, .155], doubleSided=True)
    steps({"op": "material.texture", "materialID": "Petals", "channel": "emissive", "imageID": "Petal Veins"})  # light that shines through
    mat("Stems and Leaves", rough=.5, image=C, emissive=[.008, .014, .003], doubleSided=True)
    mat("Dry Grass", rough=.6, image=C, subsurface=.15, subsurfaceColor=[1, .95, .8])
    painted("Old Oak", "Table Boards", depth=1.15)
    painted("Dark Handle", "Table Boards", (.50, .38, .32))
    painted("Beech Wood", "Table Boards", depth=.8)
    painted("Honeyed Wood", "Table Boards", (.66, .36, .12), .8, clearcoat=.7, clearcoatRoughness=.10)
    mat("Table Dust", (.050, .036, .025), 1.0)

    mat("Butter", rough=.42, image="Cut Butter", bumps="Cut Butter Relief", emissive=[.25, .165, .060])
    mat("Linen", (.93, .93, .92), .88, image="Linen Weave", bumps="Linen Threads", doubleSided=True,
        extra={"normalScale": 1.3, "sheenColor": [.10, .095, .085], "sheenRoughness": .6})
    mat("Linen behind Honey", (.74, .70, .62), .9, doubleSided=True)
    mat("Linen Stripe", (.17, .25, .36), .88, image="Linen Weave", bumps="Linen Threads", doubleSided=True, extra={"normalScale": 1.3})
    mat("Speckled Stoneware", image="Speckled Glaze", shine="Plate Wear Shine", clearcoat=.12, clearcoatRoughness=.25)
    mat("Poured Glaze", image="Poured Glaze", shine="Cup Wear Shine", clearcoat=.18, clearcoatRoughness=.18)
    mat("Coffee", rough=.22, image="Crema", clearcoat=.5, clearcoatRoughness=.06)
    # Opaque, for light passes by transmission: with "blend" the live view does not look through and bend what lies behind.
    clear = {"alphaMode": "opaque"}
    mat("Clear Glass", (.97, .985, .98), .01, transmission=1.0, ior=1.5, extra=clear)
    mat("Vase Glass", (.90, .97, .93), .01, transmission=1.0, ior=1.5, extra=clear)
    mat("Water", (.90, .97, .94), .01, transmission=1.0, ior=1.33, extra=clear)
    mat("Water Surface", (.96, .99, .98), .01, transmission=1.0, ior=1.33, extra=clear)
    mat("Light on the Table", rough=.9, image="Light through Water", extra={"alphaMode": "blend"})
    # The way through the honey gives its color: pale in the thread, amber in the jar (needs tint-depth.v1).
    mat("Honey", (.86, .40, .03), bumps="Swirled Honey Relief", shine="Swirled Honey Shine", extra={**clear, "normalScale": .12, **HONEY_DEPTH}, transmission=.92, ior=1.49)
    # Glass hides clear things inside or on it in the live view. So the thread is solid, and the drip on the jar is drawn last.
    strand = dict(rough=.10, clearcoat=1, clearcoatRoughness=.04, emissive=[.16, .062, .004])
    mat("Honey Thread", (.90, .43, .035), **strand); mat("Honey Drip", (.86, .38, .028), extra={"alphaMode": "blend"}, **strand)
    mat("Paper Label", rough=.82, image="Honey Label", doubleSided=True)
    mat("Twine", (.50, .34, .17), .9)
    mat("Brushed Steel", rough=.27, metal=.72, image=C, emissive=[.045, .048, .052])
    mat("Painted Window", (.78, .70, .56), .5)
    mat("Sheer Curtain", rough=.9, image="Sheer Folds", doubleSided=True, emissive=[.74, .68, .56], extra={"alphaMode": "blend"})
    steps({"op": "material.texture", "materialID": "Sheer Curtain", "channel": "emissive", "imageID": "Sheer Folds"})  # the garden shines through
    mat("Garden", (0, 0, 0), 1.0, emissive=[2.6, 2.5, 2.2])
    steps({"op": "material.texture", "materialID": "Garden", "channel": "emissive", "imageID": "Garden Light"})
    mat("Steam", (.5, .5, .5), 1.0, image="Steam", emissive=[.26, .245, .22], doubleSided=True, extra={"alphaMode": "blend"})

    def put(name, mesh, mats, at=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1), smooth=0):
        s.mesh(name, mesh, mats, at, rot, scale)
        if smooth: s.modifier(name, "subdivide", levels=smooth, viewportLevels=smooth)
        return name

    # ---- Table ----------------------------------------------------------
    planks, dust, gaps, x0, x1 = Sheet(), Sheet(), [], -7.0, 7.4
    side = [(-.5, -.30), (-.5, -.075), (-.494, -.035), (-.480, -.012), (-.455, -.002), (-.25, .002), (0, .003)]
    side += [(-a, h) for a, h in side[-2::-1]]
    def plank(tile, left, right, z, w, k, start, flip=False):
        drop, tip, n = -.0008 * rng.randrange(0, 12), rng.uniform(-.004, .004), 17
        xs = [lerp(left, right, i / n) for i in range(n + 1)]
        rows = []
        for a, h in side:
            chip = .016 * max(0.0, noise(a * 9, k, 3)) if abs(a) > .47 else 0
            rows.append([(x, min(h, 0) + drop + tip * a + (.0035 * noise(x * .9, a * 3, k) - chip * max(0.0, noise(x * 2.7, k, a)) if h > -.2 else 0),
                          z - w / 2 - a * (w - .024) + (.008 * noise(x * 1.3, k, 5 + (a > 0)) if abs(a) > .4 else 0)) for x in xs])
        planks.rows(rows, lambda i, j, p: board_uv(tile, p[0] - start, .5 - side[i][0] if flip else .5 + side[i][0]))
    z = 4.1
    for k, tile in enumerate((0, 1, 2, 3, 4, 0, 1, 2, 3)):
        w = rng.uniform(.92, 1.20)
        if k == 2:
            rng.randrange(0, 12), rng.uniform(0, 1)  # keeps the other boards as they are
            plank(4, x0, x1, z, w, k, 1.3)
        else:
            start = rng.uniform(0, 7)
            plank((tile + (3 if tile == 2 else 0)) % 5, x0, x1, z, w, k, -1.60 - .5 * BOARD_LONG if k == 3 else start, k % 2 > 0)  # the third one has the mark of the cup, beside the cup
        z -= w; gaps.append(z)
    for q, g in enumerate(gaps):  # years of dust, flour and crumbs between the boards
        dust.rows([[(lerp(x0, x1, i / 60), -.040 + .016 * noise(i * .9, q, 1) + .010 * noise(i * 3.1, q), g + d) for i in range(61)] for d in (.03, -.03)], lambda i, j, p: (0, 0))
    put("Oak Table", planks, "Old Oak")
    put("Dust in the Gaps", dust, "Table Dust")

    # ---- Linen ----------------------------------------------------------
    cloth = linen_points()
    hx, hz = 2.11, -.25
    press(cloth, hx, hz, .47)
    bx, bz = 1.24, -1.02
    press(cloth, bx, bz, .27)
    for k, p in enumerate(cloth):  # no high fold behind the honey
        if p[2] < -.55: cloth[k] = (p[0], min(p[1], .10 + .4 * max(0.0, abs(p[0] - hx) - .6)), p[2])
    turn1, turn2, size2 = (-62, 24, 0), (-64, -46, 0), (-.96, .96, .96)
    fig1, fig2 = nestle(cloth, half, 2.52, 1.24, turn1), nestle(cloth, half, 1.66, 1.86, turn2, size2)
    fig3 = nestle(cloth, fig(), 2.84, .36, (4, 40, -7), sink=.03)
    sheet = linen(cloth)
    for k, f in enumerate(sheet.faces):  # honey blurs what lies behind it: no weave there, or it shows as a crosshatch
        if all(behind_jar(sheet.points[i], hx, hz) for i in f): sheet.slots[k] = 2
    put("Crumpled Linen", sheet, ["Linen", "Linen Stripe", "Linen behind Honey"], smooth=1)
    put("Loose Threads", loose_threads(cloth), "Linen")
    def on_cloth(x, z, r): return rest_height(cloth, x, z, r)

    # ---- Plate and croissant ----------------------------------------------
    px, pz = .45, .5
    plate = [(0, .0), (.66, 0), (.69, .012), (.69, .040), (.80, .052), (1.02, .100), (1.17, .172), (1.215, .215), (1.222, .238), (1.205, .252), (1.180, .244),
             (1.10, .200), (.96, .135), (.80, .088), (.62, .066), (.35, .060), (0, .060)]
    put("Stoneware Plate", turned(plate, 38, lambda i, j, p: (.5 + p[0] / 2.5, .5 + p[2] / 2.5), pot_wobble(.018, 2)), "Speckled Stoneware", (px, .030, pz), smooth=1)
    put("Croissant", croissant(), "Baked Crust", (px + .02, .082, pz + .13), (0, 164, 0), (1.10, 1.06, 1.06), smooth=2)
    s.modifier("Croissant", "displace", strength=.004, noiseScale=40, octaves=4, seed=7)

    crumbs = []
    while len(crumbs) < 62:
        a, r = rng.uniform(0, tau), rng.uniform(.60, 1.04)
        x, z_ = r * cos(a), r * sin(a)
        if abs(x) > .86 and abs(z_) < .3: continue
        n = len(crumbs)
        crumbs.append((px + x, .030 + (.066 + .07 * smoothstep(.62, 1.02, r) + .008), pz + z_, rng.uniform(.10, .16) if n < 5 else rng.uniform(.035, .07) if n < 17 else rng.uniform(.010, .024)))
    for n in range(58):
        x, z_ = rng.gauss(.6, .85), rng.gauss(1.80, .20)
        if hypot(x - px, z_ - pz) > 1.27: crumbs.append((x, on_cloth(x, z_, .06), z_, rng.uniform(.06, .09) if n < 3 else rng.uniform(.03, .05) if n < 11 else rng.uniform(.009, .022)))
    for g in gaps[1:4]:
        for _ in range(9): crumbs.append((rng.uniform(-2.4, 2.0), -.036, g + rng.uniform(-.006, .006), rng.uniform(.010, .022)))
    put("Crumbs", flakes(crumbs), "Baked Crust")

    # ---- Coffee -----------------------------------------------------------
    cx, cz = -1.95, .05
    cup = [(0, .0), (.27, 0), (.30, .012), (.312, .035), (.345, .075), (.395, .16), (.428, .29), (.440, .43), (.440, .57), (.446, .70), (.458, .775), (.457, .795), (.445, .802), (.430, .795),
           (.420, .765), (.410, .66), (.404, .45), (.38, .26), (.30, .13), (0, .10)]
    along = [0]
    for a, b in zip(cup, cup[1:]): along.append(along[-1] + hypot(b[0] - a[0], b[1] - a[1]))
    rim = along[12]
    def cup_uv(i, j, p): return (j / 36, clamp((rim - along[i]) / (rim - along[2]) * .98 + .01) if i <= 12 else clamp((along[i] - rim) / 1.1 * .55 + .01))
    def cup_shape(a, r, y, i):
        r, y = pot_wobble(.022, 5)(a, r, y, i)
        return r + (.0045 * sin(y * 62 + a) if 4 < i < 12 else 0), y
    put("Coffee Cup", turned(cup, 36, cup_uv, cup_shape), "Poured Glaze", (cx, .004, cz), smooth=1)
    ear = curve([(.432, .575, 0), (.55, .625, 0), (.685, .575, 0), (.715, .42, 0), (.61, .26, 0), (.418, .20, 0)], 4)
    put("Cup Handle", pipe(ear, lambda t: .060 + .014 * (2 * t - 1) ** 4, 10, lambda t, k: (.1 + .3 * k, .22 + .25 * t), squash=.52, up=(0, 0, 1)), "Poured Glaze", (cx, .004, cz), (0, 158, 0), smooth=1)
    surface = [(0, .700), (.2, .700), (.36, .700), (.398, .702), (.416, .714)]
    put("Coffee", turned(surface[::-1], 40, lambda i, j, p: (.5 + p[0] / .83, .5 + p[2] / .83)), "Coffee", (cx, .004, cz))
    card = Sheet()
    card.rows([[((i / 6 - .5) * 1.0, v / 10 * 2.0, .10 * sin(i / 6 * pi)) for i in range(7)] for v in range(11)], lambda i, j, p: (j / 6, 1 - i / 10))
    put("Steam", card, "Steam", (cx + .02, .70, cz), (0, 8, 0))

    # ---- Honey --------------------------------------------------------------
    hy = on_cloth(hx, hz, .40)
    # The honey fills the jar to its outer wall, so that light passes two surfaces and not eight. The glass goes on above it.
    glass = [(.410, .542), (.431, .542), (.407, .585), (.372, .622), (.358, .655), (.358, .690), (.384, .703), (.396, .725), (.390, .750), (.368, .762),
             (.346, .752), (.336, .720), (.336, .655), (.350, .615), (.386, .572), (.410, .542)]
    put("Honey Jar", turned(glass, 32, lambda i, j, p: (j / 32, 1 - p[1] / .762), pot_wobble(.006, 9)), "Clear Glass", (hx, hy, hz), smooth=1)
    rolled, slope = 38 * pi / 180, atan2(.148, .736)
    way = (cos(rolled), 0, -sin(rolled))  # the dipper lies across the mouth of the jar, its handle to the back
    axis = (way[0] * cos(slope), -sin(slope), way[2] * cos(slope))
    lean = (acos(axis[1]) * 180 / pi, atan2(axis[0], axis[2]) * 180 / pi, 0)
    start = sub(add(mul(way, -.368), (0, .762 + .180, 0)), mul(axis, .20))
    land = add(start, mul(axis, .36))
    honey = [(0, 0), (.36, 0), (.42, .015), (.450, .055), (.458, .13), (.458, .26), (.458, .38), (.450, .46), (.427, .531), (.412, .534), (.388, .519), (.33, .513), (.27, .512), (.21, .512), (.15, .512), (.09, .512), (.04, .512), (0, .512)]
    body = turned(honey, 32, lambda i, j, p: (j / 32, 1 - p[1] / .534 if i < 9 else .15 + .5 * (1 - hypot(p[0], p[2]) / .43)), pot_wobble(.006, 9))
    for k, p in enumerate(body.points):  # soft folds where the thread lands
        d = hypot(p[0] - land[0], p[2] - land[2])
        if p[1] > .50 and hypot(p[0], p[2]) < .39: body.points[k] = (p[0], p[1] + .024 * exp(-(d / .06) ** 2) + .005 * cos(d * 75) * exp(-d / .09), p[2])
    put("Honey", body, "Honey", (hx, hy, hz), smooth=1)
    head = [(0, 0), (.06, .004), (.10, .03)]
    for k in range(6):
        y, r = .045 + .062 * k, .10 + .045 * sin(pi * (k + .8) / 6.6)
        head += [(r, y), (r, y + .034), (r * .60, y + .040), (r * .60, y + .056)]
    head += [(.07, .43), (.038, .47), (.032, .60), (.030, 1.0), (.034, 1.30), (.046, 1.38), (.042, 1.43), (.02, 1.455), (0, 1.46)]
    def turned_wood(i, j, p):
        if i > len(head) - 5: return board_uv(5, 1, .15 + 9 * hypot(p[0], p[2]))  # end grain: rings round the middle
        return board_uv(5, 2 + p[1] + .3 * hypot(p[0], p[2]), .12 + .76 * abs(2 * j / 16 - 1))
    dipper = turned(head, 16, turned_wood)
    dipper.slots = [1 if max(dipper.points[i][1] for i in f) < .47 else 0 for f in dipper.faces]
    put("Honey Dipper", dipper, ["Beech Wood", "Honeyed Wood"], add(start, (hx, hy, hz)), lean)
    # One smooth closed coat of honey round the head. It sags, and draws out to a point where the thread leaves.
    # Coat, thread, drip, honey and glass keep a hair's breadth apart: light must never meet two surfaces in one place.
    coat = [(0, -.034), (.070, -.030), (.118, -.004)] + [(.122 + .042 * sin(pi * (k + .9) / 9.8), .036 + .046 * k) for k in range(9)] + [(.092, .452), (.050, .484), (.0, .490)]
    cling = turned(coat, 24, lambda i, j, p: (j / 24, .2 + .5 * i / len(coat)))
    done = []
    for p in cling.points:
        a, out = rotate(p, lean), rotate((p[0], 0, p[2]), lean)
        down = max(0.0, -out[1] / .16)
        sag = down ** 3 * (.030 * exp(-((p[1] - .36) / .08) ** 2) + .010) + (.075 * exp(-((a[0] + start[0] - land[0]) ** 2 + (a[2] + start[2] - land[2]) ** 2) / .042 ** 2) if out[1] < 0 else 0)
        done.append((a[0], a[1] - sag, a[2]))
    cling.points = done
    put("Honey on the Dipper", cling, "Honey", add(start, (hx, hy, hz)), smooth=1)
    top = min(start[1] + p[1] for p in done if hypot(p[0] + start[0] - land[0], p[2] + start[2] - land[2]) < .04)
    fall = [(land[0], lerp(top + .075, .531, k / 10), land[2]) for k in range(11)]  # starts inside the coat
    put("Honey Thread", pipe(fall, lambda t: .0135 + .020 * smoothstep(.5, 0, t) + .012 * smoothstep(.85, 1, t), 9, lambda t, k: (k, .15 + .5 * t)), "Honey Thread", (hx, hy, hz), smooth=1)
    run = curve([(-way[0] * d + .012 * sin(y * 30), y, -way[2] * d) for d, y in ((.426, .748), (.420, .705), (.412, .655), (.428, .610), (.459, .545), (.480, .455), (.484, .33), (.496, .235))], 4)
    put("Honey Drip", pipe(run, lambda t: .014 + .006 * smoothstep(.2, 0, t) + .003 * sin(t * 11) + .013 * smoothstep(.82, .97, t), 9, lambda t, k: (k, .15 + .5 * t)), "Honey Drip", (hx, hy, hz), smooth=1)
    paper = Sheet()
    paper.rows([[((.4635 + .012 * (abs(u) > .95) * (v in (0, 5))) * sin(-.24 + .56 * u), .165 + .275 * v / 5 + .010 * u, (.4635 + .012 * (abs(u) > .95) * (v in (0, 5))) * cos(-.24 + .56 * u)) for u in [i / 8 - 1 for i in range(17)]] for v in range(6)],
               lambda i, j, p: (j / 16, 1 - i / 5))
    put("Honey Label", paper, "Paper Label", (hx, hy, hz), smooth=1)
    cord = [((.368 + .006 * sin(5 * a)) * sin(a), .650 + .011 * (a / tau) + .004 * sin(3 * a), (.368 + .006 * sin(5 * a)) * cos(a)) for a in (.35 + tau * 2.02 * i / 36 for i in range(37))]
    twine = pipe(cord, lambda t: .0115, 5, lambda t, k: (0, 0))
    knot = (.368 * sin(.40) + .012, .655, .368 * cos(.40) + .014)
    for path in ([(0, 0, 0), (.05, .05, .02), (.13, .060, .02), (.155, .015, .035), (.09, -.012, .035), (.01, .0, .012)], [(0, 0, 0), (-.05, .045, .03), (-.125, .040, .045), (-.14, -.005, .055), (-.08, -.018, .05), (-.01, 0, .014)],
                 [(0, 0, .01), (.03, -.05, .045), (.05, -.13, .095), (.075, -.21, .100)], [(0, 0, .01), (-.02, -.06, .055), (-.015, -.13, .092), (-.04, -.18, .092)]):
        pipe([add(knot, p) for p in curve(path, 3)], lambda t: .0105, 5, lambda t, k: (0, 0), into=twine)
    put("Twine", twine, "Twine", (hx, hy, hz))

    # ---- Butter -----------------------------------------------------------
    # A low foot lifts the dish, so that the butter shows above the croissant.
    dish = [(0, 0), (.21, 0), (.225, .012), (.20, .035), (.125, .09), (.105, .17), (.13, .235), (.26, .262), (.37, .285), (.425, .325), (.418, .338), (.36, .305), (.26, .290), (0, .286)]
    put("Butter Dish", turned(dish, 36, lambda i, j, p: (.5 + p[0] / 1.07, .5 + p[2] / 1.07), pot_wobble(.012, 6)), "Speckled Stoneware", (bx, .020, bz), smooth=1)
    put("Butter", butter(), "Butter", (bx - .03, .308, bz), (0, 16, 0), smooth=1)

    # ---- Figs and blueberries --------------------------------------------------
    put("Half Fig", half, ["Fig Skin", "Fig Flesh"], fig1, turn1)
    put("Fig", fig(), "Fig Skin", fig3, (4, 40, -7), smooth=1)
    s.instance("Half Fig", "Second Half Fig", fig2, turn2, size2)
    berries = [(-.78, 1.52), (-.98, 1.62), (-.86, 1.72), (-.62, 1.66), (-1.16, 1.86), (-.40, 1.88), (-1.02, .98), (2.10, 1.42), (2.26, 1.56), (2.44, 1.84), (1.18, 1.86)]
    berry = blueberry()
    put("Blueberry", berry, "Blueberry Skin", smooth=1)
    for k, (x, z_) in enumerate(berries):
        big = rng.uniform(.80, 1.26)
        size = (big * rng.uniform(.96, 1.06), big * rng.uniform(.88, 1.0), big)
        turn = (rng.uniform(-70, 75), rng.uniform(0, 360), rng.uniform(-35, 35)) if k not in (3, 8) else (rng.uniform(150, 200), 0, 25)
        low = min(rotate(tuple(a * b for a, b in zip(p, size)), turn)[1] for p in berry.points)
        at = (x, on_cloth(x, z_, .05) - low - .003, z_)
        if k: s.instance("Blueberry", f"Blueberry {k + 1}", at, turn, size)
        else: s.place("Blueberry", at, turn, size)

    # ---- Knife ------------------------------------------------------------
    knife(put, (-1.92, .009, 1.58), (0, 50, 0), .74)

    # ---- Flowers -----------------------------------------------------------
    flowers(s, put, steps, (-.72, -1.72))

    # ---- Window and garden ---------------------------------------------------
    wood = Sheet()
    def bar(x, y, z, w, h, d):
        b = box(w, h, d, min(w, h, d) * .18, 1)
        base = len(wood.points)
        wood.points += [add(p, (x, y, z)) for p in b.points]
        for f, m in zip(b.faces, b.smooth): wood.poly([base + i for i in f], [(0, 0)] * len(f), 0, m)
    for x, w in ((-9.6, .8), (-4.1, .34), (1.7, .75), (7.3, .34), (12.8, .8)): bar(x, -9, -15, w, 22, .5)
    for x, w in ((-4.015, 10.87), (7.29, 10.62)):  # the ends reach a little way into the posts
        for y, h in ((-9, .8), (-1.9, .3), (3.0, .3), (12.6, .8)): bar(x, y, -15, w, h, .42)
    put("Window Frame", wood, "Painted Window")
    for name, wall, edge, phase in (("Left Curtain", -8.3, -4.45, 0), ("Right Curtain", 9.4, 5.15, 4)):
        # Shallow folds: deep ones shade each other in the low sun, with hard borders. The picture does the rest.
        # The left one ends beside the post, so that the steam rises before dark wood.
        veil, n = Sheet(), 36
        rows = [[(lerp(wall, edge + .20 * noise(y * .55, phase) + .03 * y, j / n), y, -13.4 + .10 * noise(j * .42, y * .10, phase) + .04 * noise(j * 1.1, y * .2, phase + 5)) for j in range(n + 1)] for y in (-3.4, .2, 3.9, 7.6)]
        veil.rows(rows, lambda i, j, p: (j / n, 1 - i / 3), flip=wall > 0)
        put(name, veil, "Sheer Curtain", smooth=1)
    view = Sheet()
    view.rows([[(-16, 10, -34), (17, 10, -34)], [(-16, -12, -34), (17, -12, -34)]], lambda i, j, p: (j, i), flip=True)
    put("Garden", view, "Garden")

    # ---- Light and camera ------------------------------------------------------
    s.tool("environment_set", preset="studio", ambientIntensity=.05, exposureStops=0, hdriVisibleInBackground=False, backgroundColor=[.05, .06, .04], hdriRotationDegrees=0)
    s.tool("object_add_light", kind="directional", name="Morning Sun", position=list(mul(SUN, 20)), target=[0, 0, 0], intensity=11, color=[1, .73, .42], castsShadows=True)
    s.tool("add_area_light", name="Window Light", position=[1.5, 5.5, -9.5], target=[0, .4, 0], width=9, height=6, intensity=2.6, color=[1, .95, .84])
    s.tool("add_area_light", name="Soft Room Light", position=[-4, 8.5, 12], target=[0, 0, -4], width=11, height=8, intensity=2.1, color=[1, .97, .92])
    eye, target = (.3, 4.3, 14.0), (.12, 1.17, 0)
    s.tool("object_add_camera", name="Breakfast Camera", position=list(eye), target=list(target), focalLengthMM=85, setActive=True)
    s.camera = "Breakfast Camera"
    s.fstop, s.focus = .32, length(sub(eye, (.45, .45, .75)))
    s.tool("camera_edit", action="set", camera="Breakfast Camera", blur=True, fStop=s.fstop, focusDistance=round(s.focus, 2))
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="kodak2383", vignetteIntensity=.16, bloomEnabled=True, bloomIntensity=.12, bloomThreshold=1.6, ssaoEnabled=True, ssaoIntensity=.8, ssaoRadius=.25)
    s.bounces, s.spp = 10, 300


def knife(put, at, turn, size):
    """A table knife. The round handle lies on the boards, and the blade slopes down to its tip."""
    blade, rows = Sheet(), []
    for i in range(15):
        t = i / 14
        half = .036 + .058 * smoothstep(.06, .55, t) * (1 - .92 * smoothstep(.84, 1, t))
        lie = .046 * (1 - smoothstep(0, 1, t)) + .003
        # The back edge lies lower, so that the flat of the blade mirrors the bright garden and not the dark above it.
        rows.append([(t * 1.05, y + lie, z + .018 * smoothstep(.2, 1, t)) for y, z in ((.004, -half), (.010, -half * .4), (.015, half * .5), (.0065, half), (.0015, half * .5), (0, -half * .4), (.0010, -half))])
    shades = (.45, .70, .98, .80, .2, .2, .3)
    blade.rows([[mix(rows[0][0], rows[0][3], .5)] * 7] + rows + [[mix(rows[-1][0], rows[-1][3], .5)] * 7], lambda i, j, p: tone("steel", shades[j % 7]), True, flip=True)
    grip = pipe([(-.95, .050, 0), (-.91, .050, 0), (-.72, .052, 0), (-.45, .051, 0), (-.2, .049, 0), (-.03, .049, 0), (.03, .050, 0)], lambda t: .066 - .016 * smoothstep(.25, .9, t) - .022 * smoothstep(.06, 0, t), 12,
                lambda t, k: board_uv(1, 1 + 1.05 * t, .12 + .55 * abs(2 * k - 1)), squash=.70, up=(0, 1, 0))
    put("Knife Blade", blade, "Brushed Steel", at, turn, (size,) * 3, smooth=1)
    put("Knife Handle", grip, "Dark Handle", at, turn, (size,) * 3, smooth=1)


WATER = .845
STEM_SHIFT = 1.0  # how much wider the stems stand under water. 1 = straight: the renderer bends the light. 1.06 = a slight bend in the model


def in_water(path):
    """The path with STEM_SHIFT under the surface, and how many of its points are under water."""
    k = next(i for i, p in enumerate(path) if p[1] > WATER)
    a, b = path[k - 1], path[k]
    cross_ = mix(a, b, (WATER - a[1]) / (b[1] - a[1]))
    wide = lambda p: (p[0] * STEM_SHIFT, p[1], p[2] * STEM_SHIFT)
    wet = [wide(p) for p in path[:k] if p[1] < WATER - .04] + [wide(mix(a, cross_, .8) if cross_[1] - a[1] > .03 else (cross_[0], WATER - .02, cross_[2]))]
    wet.insert(1, mix(wet[0], wet[1], .02 / length(sub(wet[1], wet[0]))))  # keeps the cut end crisp
    return wet + [cross_] + [p for p in path[k:] if p[1] > WATER + .03], len(wet)


def flowers(s, put, steps, at):
    x0, z0 = at
    rng = random.Random(21)
    # As with the honey: the water reaches the outer wall, and the glass goes on above it.
    rim = [(.366, .858), (.380, .862), (.375, 1.05), (.385, 1.20), (.392, 1.225), (.388, 1.24), (.372, 1.236), (.360, 1.20), (.350, 1.05), (.352, .862), (.366, .858)]
    put("Glass Vase", turned(rim, 32, lambda i, j, p: (j / 32, p[1] / 1.24), pot_wobble(.010, 3)), "Vase Glass", (x0, 0, z0), smooth=1)
    water = [(0, 0), (.36, 0), (.392, .015), (.402, .045), (.400, .09), (.388, .14), (.386, .24), (.384, .70), (.380, .852), (.370, .846), (.32, .842), (0, .842)]
    body = turned(water, 32, lambda i, j, p: (j / 32, p[1] / 1.24), pot_wobble(.010, 3))
    body.slots = [1 if all(body.points[i][1] > .83 for i in f) else 0 for f in body.faces]
    put("Water", body, ["Water", "Water Surface"], (x0, .003, z0), smooth=1)

    card, far = Sheet(), atan2(.44, -.82)  # away from the sun
    card.rows([[(u * cos(far) - v * sin(far) * .62, 0, u * sin(far) + v * cos(far) * .62) for u in (.22, .8, 1.4, 2.0)] for v in (1, 0, -1)], lambda i, j, p: (j / 3, i / 2))
    put("Light through the Vase", card, "Light on the Table", (x0, .013, z0))

    kinds = {"daisy": (daisy(), "Daisy", "Petals"), "blue": (cornflower(), "Cornflower", ["Petals", "Stems and Leaves"]), "yellow": (buttercup(), "Buttercup", "Petals"),
             "lace": (lace(), "Lace Flower", "Petals"), "oat": (oat(), "Wild Oat", "Dry Grass")}
    # Head place from the middle of the vase, the way it faces, and its size.
    heads = [("daisy", (-.22, 2.22, .42), (-.15, .62, .78), 1.12), ("daisy", (.42, 2.02, .34), (.35, .75, .6), 1.0), ("daisy", (-.72, 1.80, .30), (-.55, .55, .65), 1.0),
             ("daisy", (.12, 2.72, -.05), (.1, .85, .5), .92), ("daisy", (.86, 1.72, .12), (.7, .6, .45), .9),
             ("blue", (.12, 1.86, .52), (.1, .62, .8), 1.15), ("blue", (-.52, 2.38, .10), (-.4, .8, .5), 1.05), ("blue", (.62, 2.42, -.02), (.4, .85, .35), 1.1), ("blue", (-.98, 2.12, -.10), (-.6, .7, .3), .95),
             ("lace", (-.18, 2.52, -.28), (-.15, .9, .25), 1.15), ("lace", (.36, 2.24, -.30), (.25, .9, .3), 1.05), ("lace", (-.62, 2.02, -.32), (-.5, .8, .3), 1.0),
             ("yellow", (.62, 1.96, .42), (.4, .8, .5), 1.1), ("yellow", (-.40, 1.72, .50), (-.3, .7, .65), 1.0), ("yellow", (.98, 2.12, -.15), (.5, .8, .2), .95), ("yellow", (-.05, 2.98, -.2), (0, .95, .2), .9),
             ("oat", (.72, 2.30, -.32), (.35, .92, 0), 1.1), ("oat", (-.92, 2.30, -.34), (-.35, .92, 0), 1.05), ("oat", (.30, 2.66, -.40), (.1, .99, 0), 1.0)]
    stems, seen = Sheet(), {}
    for k, (kind, p, face, size) in enumerate(heads):
        p = (p[0], 1.2 + (p[1] - 1.2) * .86, p[2])
        n = unit(face)
        flat = unit((p[0], 0, p[2])) if hypot(p[0], p[2]) > .05 else (1, 0, 0)
        turn = rng.uniform(-.7, .7)
        side = (flat[0] * cos(turn) - flat[2] * sin(turn), 0, flat[0] * sin(turn) + flat[2] * cos(turn))
        foot = add(mul(side, -rng.uniform(.10, .24)), (0, .135 + rng.uniform(0, .05), 0))
        neck = add(mul(side, rng.uniform(.10, .30)), (0, 1.17, 0))
        neck = (clamp(neck[0], -.29, .29), neck[1], clamp(neck[2], -.29, .29))
        end = sub(p, mul(n, {"blue": .13, "lace": .0, "oat": .0}.get(kind, .02) * size))
        before = sub(end, mul(n, .22))
        mid = add(mix(neck, before, .5), (rng.uniform(-.04, .04), .05, rng.uniform(-.04, .04)))
        path = curve([foot, mix(foot, neck, .5), neck, mid, before, end], 3)
        path, wet = in_water(path)
        thick = {"daisy": .017, "blue": .016, "lace": .019, "yellow": .013, "oat": .010}[kind]
        last, base = len(path) - 1, len(stems.points)
        dry = lambda t: clamp((t * last - wet) / (last - wet))
        pipe(path, lambda t: thick * (1.10 - .30 * dry(t) + (.14 if STEM_SHIFT > 1 else 0) * smoothstep(wet + .5, wet - 1.5, t * last)), 4,
             lambda t, q, k=k: tone("leaf", .34 + .22 * dry(t) + .10 * sin(k * 2.3) + .14 * (q > .5) + .30 * smoothstep(.6, 0, t * last)), into=stems)
        along, tilt = unit(sub(path[1], path[0])), k * 2.4  # the lower end is cut at a slant
        for q in range(base + 1, base + 9):
            out = sub(stems.points[q], path[(q - base - 1) // 4])
            stems.points[q] = add(stems.points[q], mul(along, 1.5 * (out[0] * cos(tilt) + out[2] * sin(tilt))))
        path = path[wet:]
        for _ in range({"daisy": 2, "blue": 2, "yellow": 1, "lace": 1}.get(kind, 0)):
            t = rng.uniform(.50, .82)
            i = next(q for q, at_ in enumerate(path) if at_[1] > 1.1) + int((t - .5) * 12)
            a = rng.uniform(0, tau)
            leaf(stems, path[i], (cos(a), rng.uniform(.5, 1.1), sin(a)), rng.uniform(.26, .52), rng.uniform(.045, .085), rng.uniform(.6, 1.5), k)
        turn = (acos(clamp(n[1], -1, 1)) * 180 / pi, atan2(n[0], n[2]) * 180 / pi, 0)
        mesh, title, material = kinds[kind]
        place = add(p, (x0, 0, z0))
        if kind not in seen:
            seen[kind] = 1
            put(title, mesh, material, place, turn, (size,) * 3, smooth=1 if kind in ("daisy", "blue", "yellow") else 0)
        else:
            seen[kind] += 1
            s.instance(title, f"{title} {seen[kind]}", place, turn, size)
    put("Stems and Leaves", stems, "Stems and Leaves", (x0, 0, z0), smooth=1)
