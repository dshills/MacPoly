"""A cat asleep in an attic window seat, on a rainy evening. X right, Y up, the window is toward -Z. Meters."""
from scenes.parts_rainylibrary import *

HALF = .70                        # half the width of the window seat
WALL = -.64                       # inside of the wall that holds the window
SEAT = .53                        # top of the mattress
WIN = (1.12, .665, 1.09, .40)     # window: width, sill, start of the arch, rise of the arch
RIDGE, SLOPE = 2.75, .60          # the roof
CAT = (-.10, SEAT + .048, -.25)
CAT_SIZE = 1.15
SHADE = (.40, 1.115, -.10)        # the lamp's shade
WARM = [1, .60, .27]


def roof(x): return RIDGE - SLOPE * abs(x)


def pillows():
    """The mustard pillow leans on the window, the plum one on it and on the side of the niche."""
    def room(p):
        x, y, z = p
        floor = SEAT + (.026 if z > -.30 and abs(x + .445) < .23 else .003)
        if y < floor: yield floor - y, (0, 1, 0)
        if x < -HALF + .020: yield -HALF + .020 - x, (1, 0, 0)
        if z < WALL + .034: yield WALL + .034 - z, (0, 0, 1)
        if z < WALL + .140 and .605 < y < .647 and x > -.665:      # the window sill
            up, out = .647 - y, WALL + .140 - z
            yield (up, (0, 1, 0)) if up < out else (out, (0, 0, 1))
        u, v = (x + .10) / .352, (z + .24) / .267                   # the cat's cushion
        r = (abs(u) ** 2.6 + abs(v) ** 2.6) ** (1 / 2.6)
        if r < 1 and y < SEAT + .080:
            rim = (1 - r) * .30
            top = SEAT + .080 - y
            yield (top, (0, 1, 0)) if top < rim else (rim, unit((u, 0, v)))
    first = stuffed(.40, (-.475, SEAT + .004, -.455), (-15, 13, 4), room, .168, seed=2, steps=320)
    near = {}
    for p in first[0]: near.setdefault(tuple(floor(c / .03) for c in p), []).append(p)
    def both(p):
        yield from room(p)
        a, b, c = (floor(v / .03) for v in p)
        for i in (a - 1, a, a + 1):
            for j in (b - 1, b, b + 1):
                for k in (c - 1, c, c + 1):
                    for q in near.get((i, j, k), ()):
                        d = sub(p, q); l = length(d)
                        if l < .020: yield (.020 - l) * .6, (mul(d, 1 / l) if l > 1e-6 else (0, 0, 1))
    second = stuffed(.31, (-.555, SEAT + .026, -.245), (-17, 27, -8), both, .205, seed=5, steps=320)
    return (*first, .40), (*second, .31)


def build(s):
    folder = s._temp
    s.tool("scene_new", template="empty", name="Rainy Library")

    # ---- Pictures and materials ----------------------------------------------
    def steps(*list_): s.tool("build_steps", label="Paint a surface", steps=list(list_))
    def mat(name, color=(1, 1, 1), rough=.5, metal=0.0, image=None, glow=None, wrap=None, extra=None, **more):
        s.material(name, color, rough, metal, **more)
        todo = [{"op": "material.set", "materialID": name, "settings": extra}] if extra else []
        for channel, picture in (("baseColor", image), ("emissive", glow)):
            if picture: todo.append({"op": "material.texture", "materialID": name, "channel": channel, "imageID": picture, **({"settings": {"wrap": wrap}} if wrap else {})})
        if todo: steps(*todo)
    def picture(name, path, small=True):
        s.tool("image_add", name=name, path=jpeg(path) if small else str(path))
    picture("Walnut Grain", wood_picture(folder / "walnut.png", (.270, .140, .066), (.080, .036, .017), 3, bumps=folder / "walnut-bumps.png"))
    s.tool("image_add", name="Walnut Relief", path=jpeg(folder / "walnut-bumps.png", 55))
    picture("Floor Grain", wood_picture(folder / "floor.png", (.24, .125, .060), (.10, .045, .020), 8, 256, 512))
    picture("Book Spines", spine_picture(folder / "spines.png"))
    picture("Printed Page", page_picture(folder / "page.png"))
    picture("Striped Linen", linen_picture(folder / "linen.png", (.40, .31, .21), (.10, .14, .18)))
    cloth_pictures(folder / "cloth.png", folder / "folds.png")
    s.tool("image_add", name="Pillow Cloth", path=jpeg(folder / "cloth.png", 60))
    s.tool("image_add", name="Pillow Folds", path=jpeg(folder / "folds.png", 72))
    picture("Old Rug", rug_picture(folder / "rug.png"))
    path, top = city_picture(folder / "city.png")
    picture("City in the Rain", path)
    picture("Steam", steam_picture(folder / "steam.png"), False)
    picture("Rain", rain_picture(folder / "rain.png"), False)
    mat("Walnut", rough=.92, image="Walnut Grain", wrap="mirroredRepeat", extra={"normalScale": .45})
    steps({"op": "material.texture", "materialID": "Walnut", "channel": "normal", "imageID": "Walnut Relief", "settings": {"wrap": "mirroredRepeat"}})
    mat("Floor Boards", rough=.72, image="Floor Grain", wrap="mirroredRepeat")
    mat("Books", rough=.55, image="Book Spines", wrap="clampToEdge")
    mat("Printed Page", rough=.8, image="Printed Page", wrap="clampToEdge")
    mat("Page Edges", (.62, .50, .34), .85)
    mat("Striped Linen", rough=.9, image="Striped Linen")
    mat("Old Rug", rough=.95, image="Old Rug", wrap="clampToEdge")
    mat("Green Wall", (.055, .098, .072), .95)
    mat("Plaster", (.34, .27, .19), .9)
    mat("City in the Rain", (0, 0, 0), 1, emissive=[top * .80] * 3, glow="City in the Rain", wrap="clampToEdge")
    mat("Rain", (.15, .15, .15), .5, image="Rain", glow="Rain", wrap="clampToEdge", emissive=[.85] * 3, extra={"alphaMode": "blend"})
    velvet = lambda c: {"sheenColor": list(c), "sheenRoughness": .32}
    mat("Teal Velvet", (.008, .070, .090), .88, extra=velvet((.03, .11, .13)))
    mat("Mustard Velvet", (.42, .20, .022), .88, extra=velvet((.12, .07, .02)))
    mat("Plum Velvet", (.105, .014, .035), .88, extra=velvet((.07, .02, .03)))
    for name, tint in (("Mustard Cloth", (.62, .30, .040)), ("Plum Cloth", (.27, .036, .080))):
        mat(name, tint, .92, image="Pillow Cloth", wrap="clampToEdge", extra={"normalScale": 1})
        steps({"op": "material.texture", "materialID": name, "channel": "normal", "imageID": "Pillow Folds", "settings": {"wrap": "clampToEdge"}})
    mat("Cream Wool", (.66, .55, .41), .92, extra={"sheenColor": [.20, .17, .13], "sheenRoughness": .6}, subsurface=.10, subsurfaceColor=[1, .78, .5])
    mat("Brass", (.78, .50, .18), .24, 1.0)
    mat("Lamp Glow", (1, .85, .6), .6, emissive=[9, 5.2, 2.2])
    mat("Lamp Lining", (.95, .80, .55), .5, emissive=[2.0, 1.0, .34])
    mat("Fairy Light", (1, .7, .3), .4, emissive=[2.3, 1.2, .38])
    mat("Fairy Wire", (.06, .045, .03), .5)
    mat("Blue Glaze", (.045, .10, .15), .22, clearcoat=.6, clearcoatRoughness=.08)
    mat("Oat Glaze", (.58, .46, .32), .4, clearcoat=.4, clearcoatRoughness=.15)
    mat("Tea", (.20, .055, .010), .06, clearcoat=1, clearcoatRoughness=.02)
    mat("Steam", rough=1, image="Steam", wrap="clampToEdge", emissive=[.16, .13, .10], doubleSided=True, extra={"alphaMode": "blend"})
    mat("Candle Wax", (.85, .70, .48), .5, subsurface=.6, subsurfaceColor=[1, .55, .22], emissive=[.10, .045, .010])
    mat("Flame", (1, .7, .3), .5, emissive=[5, 2.6, .75])
    mat("Leaf", (.075, .20, .045), .42, doubleSided=True)
    mat("Pale Leaf", (.20, .34, .09), .42, doubleSided=True)
    mat("Red Cloth", (.30, .030, .025), .6)

    # ---- Outside -------------------------------------------------------------
    m = SkinMesh()
    m.add([(-3.6, -.65, -4.6), (3.6, -.65, -4.6), (3.6, 3.85, -4.6), (-3.6, 3.85, -4.6), (-3.6, -3, -4.6), (3.6, -3, -4.6)], [(0, 1, 2, 3), (4, 5, 1, 0)],
          [[(0, 1), (1, 1), (1, 0), (0, 0)], [(0, 1), (1, 1), (1, .999), (0, .999)]], 0, False)
    s.mesh("City in the Rain", m, "City in the Rain")

    # ---- The window ----------------------------------------------------------
    w, low, spring, rise = WIN
    outer, hole = ring_wall(arch_line(w, low, spring, rise), (-1.95, 1.95, -.02, 2.80))
    s.mesh("Window Wall", prism(outer, .14, hole=hole), "Green Wall", (0, 0, WALL - .07))
    def ring(grow_, inner, depth, z):
        a = arch_line(w + 2 * grow_, low - grow_, spring, rise + grow_)
        b = arch_line(w + 2 * inner, low - inner, spring, rise + inner)
        return prism(a, depth, hole=b), (0, 0, z)
    def crown(x): return spring + rise * sqrt(max(0, 1 - (x / (w / 2)) ** 2))
    m = Wood(4)
    for args in ((.0, -.040, .07, WALL - .070), (.060, -.002, .022, WALL + .010), (.066, .044, .034, WALL + .014)):
        mesh, at = ring(*args)
        m.solid(mesh, at)
    for x in (-w / 6, w / 6):
        m.board(.024, crown(x) - low - .02, .034, (x, low + .01, WALL - .070), bevel=.006)
    for y in (low + .265, low + .530):
        half = w / 2 if y < spring else w / 2 * sqrt(max(0, 1 - ((y - spring) / rise) ** 2))
        m.board(2 * half - .04, .022, .032, (0, y, WALL - .070), bevel=.006)
    m.board(w + .20, .032, .15, (0, low - .055, WALL + .060), bevel=.010, steps=3)
    s.mesh("Window Frame", m, "Walnut")

    m = SkinMesh()
    h = spring + rise - low
    line = arch_line(w - .01, low + .005, spring, rise - .005)
    m.add([(x, y, 0) for x, y in line], [tuple(range(len(line)))], [[(x / w + .5, 1 - (y - low) / h) for x, y in line]], 0, False)
    s.mesh("Rain on the Glass", m, "Rain", (0, 0, WALL - .074))

    # ---- Shelves -------------------------------------------------------------
    LEVELS = (.07, .40, .72, 1.02, 1.31, 1.60)
    m = Wood(2)
    depth, front = .27, 0.0
    for side in (-1, 1):
        for x0, x1, tall in ((HALF, 1.32, 5), (1.32, 1.90, 4)):
            c, wide = side * (x0 + x1) / 2, x1 - x0
            high = LEVELS[tall] + (.27 if tall == 5 else .02)
            for x in (x0 + .012, x1 - .012):
                m.board(.024, high, depth if x > HALF + .1 else .64, (side * x, 0, front - (depth if x > HALF + .1 else .64) / 2), bevel=.004)
            for y in LEVELS[:tall + (tall == 5)] + ((high,) if tall == 5 else (LEVELS[4],)):
                m.board(wide - .046, .022, depth - .008, (c, y - .022, front - depth / 2), bevel=.004)
            m.board(wide - .046, high, .012, (c, 0, front - depth + .008), bevel=0)
            m.board(wide, .07, .02, (c, 0, front - .02), bevel=.003)
    # The bridge of books over the window.
    for y in (1.60, 1.87):
        m.board(2 * HALF - .004, .024, depth - .008, (0, y - .024, front - depth / 2 - .30), bevel=.004, steps=2)
    # The seat: a thick front board and four open boxes for more books.
    m.board(2 * HALF - .004, .036, .665, (0, .405, -.3125), bevel=.012, steps=3)
    m.board(2 * HALF - .004, .024, .60, (0, .046, -.33), bevel=.004)
    m.board(2 * HALF - .004, .05, .022, (0, 0, -.045), bevel=.003)
    m.board(2 * HALF - .004, .335, .012, (0, .07, -.24), bevel=0)
    for i in range(1, 4): m.board(.024, .335, .58, (-HALF + 2 * HALF * i / 4, .07, -.33), bevel=.004)
    # The sides of the niche: green panels in a walnut frame.
    panels = Mesh()
    for side in (-1, 1):
        x = side * (HALF - .006)
        panels.join(box(.010, 1.78, .60), (side * (HALF - .003), .44, -.33))
        for z in (-.052, -.602): m.board(.016, 1.78, .062, (x, .44, z), bevel=.003)
        for y, tall_ in ((.50, .06), (1.095, .070), (2.10, .08)): m.board(.016, tall_, .49, (x, y, -.327), bevel=.003)
    s.mesh("Green Panels", panels, "Green Wall")
    s.mesh("Bookshelves", m, "Walnut")

    heights = [b - a - .03 for a, b in zip(LEVELS, LEVELS[1:])] + [.24]
    rows = {}
    def row(name, at, rot=(0, 0, 0), width=.565, height=.27, seed=1, gap=None, fit=None):
        key = (width, height, seed)
        if key in rows:
            s.instance(rows[key], name, at, rot)
            if fit: s.place(name, at, rot, (fit / width, .96, 1))
        elif True: rows[key] = s.mesh(name, shelf_of_books(width, height, seed, gap), "Books", at, rot)
    n = 0
    GAPS = {(1, 3): (-.28, -.13), (-1, 2): (.13, .28), (1, 1): (-.28, -.10), (-1, 4): (.15, .28)}
    for side in (-1, 1):
        for level in range(6):
            n += 1
            if level == 5:
                row(f"Books {n}", (side * 1.01, LEVELS[level], front - .012), seed=10 + n - 5, height=.262)
                continue
            row(f"Books {n}", (side * 1.01, LEVELS[level], front - .012), seed=10 + n, height=min(heights[level], .262) if level < 5 else .24, gap=GAPS.get((side, level)))
    for i in range(4):
        n += 1
        row(f"Books Under the Seat {i + 1}", (-HALF + 2 * HALF * (i + .5) / 4, .07, -.06), seed=50 + max(i, 1), width=.31, height=.29)
    # Low shelves along both sides of the room share the same rows.
    m = Wood(6)
    for side in (-1, 1):
        for y in LEVELS[:4]: m.board(.24, .022, 1.80, (side * 1.78, y - .022, 1.0), bevel=.004)
        for z in (.10, .70, 1.30, 1.90): m.board(.24, 1.02, .024, (side * 1.78, 0, z), bevel=.004)
    s.mesh("Low Shelves", m, "Walnut")
    pool = [k for k in rows if k[0] == .565 and k[1] > .24]
    for i in range(2):
        width, height, seed = pool[2 + i * 4]
        row(f"Books Over the Window {i + 1}", (-.345 + .69 * i, 1.60, -.312), (0, 0, 0), width, height, seed, fit=.67)
        s.place(f"Books Over the Window {i + 1}", (-.345 + .69 * i, 1.60, -.312), (0, 0, 0), (.67 / width, .88, 1))
    for side in (-1, 1):
        for level in range(4):
            n += 1
            width, height, seed = pool[(level * 3 + side + 1) % len(pool)]
            row(f"Books {n}", (side * 1.61, LEVELS[level], front - .012), (0, 0, 0), width, height, seed, fit=.525)
    for k, side in enumerate((-1, 1)):
        for i, z in enumerate((.40, 1.0, 1.60)):
            for level in range(3):
                n += 1
                width, height, seed = pool[(k * 5 + i * 3 + level * 7) % len(pool)]
                row(f"Books {n}", (side * 1.67, LEVELS[level], z), (0, -90 * side, 0), width, height, seed)

    # ---- Small things on the shelves ------------------------------------------
    s.mesh("Blue Vase", lathe([(0, 0), (.028, 0), (.050, .035), (.056, .070), (.040, .115), (.018, .145), (.017, .165), (.024, .178), (.020, .176), (.013, .160), (0, .15)], 28, crease=60), "Blue Glaze", (.80, LEVELS[3], -.10))
    m = Mesh()
    m.join(cylinder(.040, .012, 24, bevel=.004)).join(cylinder(.006, .05, 10), (0, .01, 0))
    m.join(tube([(.078 * sin(a), .135 + .078 * cos(a), 0) for a in [pi * i / 14 + .25 for i in range(15)]], .0035, 5, caps=False))
    m.join(sphere(.066, 16, 9), (0, .135, 0), slot=1)
    s.mesh("Small Globe", m, ["Brass", "Blue Glaze"], (-.80, LEVELS[2], -.11), (0, -30, 0))
    s.mesh("Oat Jar", lathe([(0, 0), (.045, 0), (.052, .02), (.052, .11), (.040, .13), (.042, .137), (.034, .150), (.010, .156), (.012, .170), (0, .175)], 26, crease=40), "Oat Glaze", (.79, LEVELS[1], -.10))

    # ---- The seat ------------------------------------------------------------
    m = SkinMesh()
    b = box(2 * HALF - .012, .092, .635, .034, 4)
    m.add(b.points, b.faces, [[(b.points[i][0] / .16, (b.points[i][2] + b.points[i][1]) / .16) for i in f] for f in b.faces], 0)
    for y in (.017, .075):
        x, z, r = HALF - .008, .3195, .03
        line = [(sx * (x - r) + r * cos(a), y, sz * (z - r) + r * sin(a)) for sx, sz, a0 in ((1, 1, 0), (-1, 1, pi / 2), (-1, -1, pi), (1, -1, pi * 1.5)) for a in (a0 + pi / 2 * i / 4 for i in range(5))]
        m.plain(tube(line, .0045, 6, closed=True), 1)
    s.mesh("Seat Mattress", m, ["Striped Linen", "Blue Glaze"], (0, .440, -.310))
    s.mesh("Cat Cushion", nest(.70, .53, .085), ["Teal Velvet", "Brass"], (CAT[0], SEAT - .002, CAT[2] + .01))
    s.modifier("Cat Cushion", "subdivide", levels=1, viewportLevels=1)
    for name, cloth, piping, (points, faces, seam, size) in zip(("Mustard Pillow", "Plum Pillow"), ("Mustard Cloth", "Plum Cloth"), ("Mustard Velvet", "Plum Velvet"), pillows()):
        middle = mul((sum(p[0] for p in points), sum(p[1] for p in points), sum(p[2] for p in points)), 1 / len(points))
        s.mesh(name, pillow_mesh([sub(p, middle) for p in points], faces, seam, size, seed=3 if size > .35 else 6), [cloth, piping], middle)
        s.modifier(name, "subdivide", levels=1, viewportLevels=1)

    # The blanket lies on the mattress, turns over its edge and hangs in soft folds.
    gauge, across, count = .034, 13, 23
    def drape(u, v):
        x, d = (u / across - .5) * .46, v * gauge * .86
        flat, r = .30, .040
        if d < flat: y, z = SEAT + .006, -.295 + d
        elif d < flat + r * pi / 2:
            a = (d - flat) / r
            y, z = SEAT + .006 - r + r * cos(a), .005 + r * sin(a)
        else: y, z = SEAT + .006 - r - (d - flat - r * pi / 2), .005 + r
        hang = smoothstep(flat, flat + .30, d)
        z += .026 * hang * (sin(x * 34 + .6) + .4 * sin(x * 71 + d * 5)) + .012 * hang
        y += .008 * (1 - hang) * noise(x * 9, d * 9, 0, 3) + .012 * (1 - hang) * smoothstep(.5, 1, sin(x * 20 + d * 14))
        return (x * (1 + .06 * hang) + .035 * sin(d * 4) * hang, y - .05 * hang * x, z)
    def stitch(u, v):
        p, e = drape(u, v), .15
        return p, unit(cross(sub(drape(u, v + e), p), sub(drape(u + e, v), p)))
    def under(p): return p[1] > SEAT - .02 and hypot((p[0] - .445 - CAT[0]) / .35, (p[2] - CAT[2] - .01) / .265) < .84
    yarn, lining = knitted(stitch, across, count, gauge, under), SkinMesh()
    grid = [add(stitch(across * i / 12, count * j / 20)[0], mul(stitch(across * i / 12, count * j / 20)[1], -.004)) for j in range(21) for i in range(13)]
    faces = [(j * 13 + i, j * 13 + i + 1, j * 13 + i + 14, j * 13 + i + 13) for j in range(20) for i in range(12)]
    a, b, c = (grid[k] for k in faces[-1][:3])
    if cross(sub(b, a), sub(c, a))[2] < 0: faces = [f[::-1] for f in faces]
    yarn.add(grid, faces, [[(0, 0)] * 4] * len(faces), 0)
    s.mesh("Knitted Blanket", yarn, "Cream Wool", (-.445, 0, 0))
    s.modifier("Knitted Blanket", "subdivide", levels=1, viewportLevels=1)

    # ---- Lamp, book, tea -----------------------------------------------------
    m = Mesh()
    tilt = (-36, 0, -12)
    def on_shade(p): return add(SHADE, rotate(p, tilt))
    root = (HALF - .010, 1.13, -.30)
    m.join(cylinder(.040, .014, 22, bevel=.004), root, (0, 0, 90))
    elbow = (.60, 1.245, -.20)
    neck = on_shade((0, .125, 0))
    m.join(tube(smooth([(HALF - .01, 1.13, -.30), (.645, 1.135, -.27), (.615, 1.17, -.23), elbow], 4), .0065, 7))
    m.join(sphere(.012, 16, 10), elbow)
    m.join(tube(smooth([elbow, (.54, 1.305, -.19), (.455, 1.290, -.185), neck], 4), .0060, 8))
    m.join(cylinder(.016, .040, 20, bevel=.004), on_shade((0, .088, 0)), tilt)
    bell = [(.024, .092), (.040, .086), (.062, .062), (.082, .026), (.098, -.012), (.104, -.018)]
    m.join(lathe(bell[::-1], 30, crease=80), SHADE, tilt)
    m.join(torus(.104, .0032, 30, 5), add(SHADE, rotate((0, -.018, 0), tilt)), tilt)
    m.join(lathe([(r - .003, y) for r, y in bell], 30, crease=80), SHADE, tilt, slot=1)
    m.join(sphere(.025, 16, 8), on_shade((0, .036, 0)), slot=2)
    s.mesh("Reading Lamp", m, ["Brass", "Lamp Lining", "Lamp Glow"])
    s.mesh("Open Book", open_book(), ["Printed Page", "Page Edges", "Red Cloth"], (.440, SEAT + .002, -.165), (0, -16, 0))
    m = Mesh()
    for x in (-.026, .026): m.join(torus(.021, .0013, 20, 5), (x, .030, 0), (0, 0, 0))
    m.join(tube([(-.006, .031, 0), (0, .034, -.002), (.006, .031, 0)], .0012, 6))
    for x in (-.047, .047): m.join(tube(smooth([(x, .030, 0), (x * 1.02, .024, -.045), (x * 1.0, .012, -.085), (x * .96, .004, -.100)], 4), .0011, 6))
    s.mesh("Reading Glasses", m, "Brass", (.500, SEAT + .001, -.130), (0, -40, 0))
    m = SkinMesh()
    for i, (t, l, d, k, turn) in enumerate(((.036, .235, .165, 2, 8), (.028, .205, .150, 16, -9))):
        y = .036 if i else 0
        book(m, t, l, d, k, lambda p: add((0, y, 0), rotate((p[1] - l / 2, t / 2 - p[0], p[2]), (0, turn, 0))), True)
    stack = (.500, SEAT, -.475)
    s.mesh("Two Old Books", m, "Books", stack)
    cup = (stack[0] - .01, SEAT + .0645, stack[2] + .005)
    m = lathe([(0, 0), (.030, 0), (.038, .008), (.042, .030), (.042, .085), (.0435, .090), (.0405, .091), (.0385, .084), (.0385, .02), (0, .014)], 30, crease=60)
    m.join(tube(smooth([(.040, .074, 0), (.062, .073, 0), (.069, .050, 0), (.058, .026, 0), (.040, .021, 0)], 6), .0055, 10), rot=(0, 205, 0))
    m.join(cylinder(.0386, .002, 36), (0, .074, 0), slot=1)
    s.mesh("Mug of Tea", m, ["Blue Glaze", "Tea"], cup)
    m = SkinMesh()
    grid = [(.085 * (i / 4 - .5) , .20 * j / 8, .012 * sin(j * .8) * (i / 4)) for j in range(9) for i in range(5)]
    faces = [(j * 5 + i, j * 5 + i + 1, j * 5 + i + 6, j * 5 + i + 5) for j in range(8) for i in range(4)]
    m.add(grid, faces, [[((k % 5) / 4, 1 - (k // 5) / 8) for k in f] for f in faces], 0)
    s.mesh("Steam", m, "Steam", (cup[0], cup[1] + .078, cup[2]), (0, -8, 0))

    # ---- Fairy lights and the plant ------------------------------------------
    m = Mesh()
    line = []
    for i in range(61):
        a = pi * (1.06 - 1.12 * i / 60)
        r = .085 + .016 * sin(i * 1.1)
        line.append(((w / 2 + r) * cos(a), spring + (rise + r) * sin(a) - (.24 * smoothstep(.0, -.2, sin(a)) if sin(a) < 0 else 0), WALL + .040 + .008 * sin(i * .7)))
    m.join(tube(line, .0016, 3), slot=0)
    rng = random.Random(3)
    for i in range(1, 60, 2):
        p, turn = line[i], (rng.uniform(-50, 50), rng.uniform(0, 360), rng.uniform(-50, 50))
        m.join(tube([(0, 0, 0), (0, .010, 0)], .0036, 3, caps=False), p, turn, slot=0)
        m.join(sphere(.0062, 6, 4), add(p, rotate((0, .014, 0), turn)), scale=(1, 1.35, 1), slot=1)
    s.mesh("Fairy Lights", m, ["Fairy Wire", "Fairy Light"])
    m = SkinMesh()
    for i, path_ in enumerate((((0, .12, .0), (.03, .16, .07), (.05, .05, .12), (.06, -.13, .125), (.045, -.30, .13), (.06, -.43, .125)),
                               ((-.02, .12, .0), (-.05, .17, .06), (-.07, .03, .115), (-.08, -.12, .12), (-.06, -.24, .125)),
                               ((.02, .12, 0), (.09, .15, .05), (.13, .04, .10), (.145, -.10, .11), (.13, -.19, .11)),
                               ((0, .12, -.02), (-.03, .21, -.02), (-.09, .23, .03), (-.15, .16, .06)), ((0, .12, 0), (.04, .22, 0), (.10, .25, .02), (.17, .18, .03)))):
        v = vine(path_, i + 3, .052)
        base = len(m.points)
        m.points += v.points
        for f, slot, u in zip(v.faces, v.slots, v.uv): m.face([base + k for k in f], slot, True); m.uv.append(u)
    pot = lathe([(0, 0), (.050, 0), (.068, .10), (.074, .11), (.070, .115), (.062, .10), (0, .095)], 22, crease=50)
    m.plain(pot, 3)
    s.mesh("Trailing Plant", m, ["Leaf", "Leaf", "Pale Leaf", "Oat Glaze"], (-.50, 1.60, -.40))

    # ---- The ladder -----------------------------------------------------------
    m = Wood(9)
    lean = 11.0
    for x in (-.19, .19): m.board(.050, 2.02, .024, (x, 0, 0), (-lean, 0, 0), bevel=.006, steps=2)
    for i in range(7):
        y = .24 + i * .255
        m.board(.37, .024, .072, add((0, 0, 0), rotate((0, y, 0), (-lean, 0, 0))), bevel=.006, steps=2)
    s.mesh("Rolling Ladder", m, "Walnut", (-.915, .035, .435))
    m = Mesh()
    for side in (-1, 1): m.join(tube([(side * 1.32 - .62, 1.86, .045), (side * 1.32 + .57, 1.86, .045)] if side < 0 else [(.72, 1.86, .045), (1.31, 1.86, .045)], .011, 14))
    for x in (-1.30, -.74, .76, 1.28): m.join(tube([(x, 1.86, .045), (x, 1.86, -.01)], .007, 8))
    for x in (-1.105, -.725):
        m.join(cylinder(.036, .020, 18, bevel=.006), (x + .01, .038, .445), (0, 0, 90))
        m.join(torus(.018, .005, 14, 6), (x, 1.86, .045), (0, 0, 90))
    s.mesh("Ladder Rail and Wheels", m, "Brass")

    # ---- Foreground: a stool with a candle ------------------------------------
    m = Wood(12)
    m.solid(cylinder(.165, .030, 40, bevel=.010), (0, .43, 0), long_=0)
    for i in range(3):
        a = tau * i / 3 + .5
        m.solid(tube([(.14 * cos(a), 0, .14 * sin(a)), (.09 * cos(a), .435, .09 * sin(a))], [.012, .017], 12))
    STOOL = (.66, 0, .60)
    s.mesh("Stool", m, "Walnut", STOOL)
    m = SkinMesh()
    y = 0
    for t, l, d, k, turn in ((.034, .23, .16, 0, 24), (.026, .21, .15, 5, 6), (.030, .19, .13, 7, 31)):
        at = (0, y, 0)
        book(m, t, l, d, k, lambda p: add(at, rotate((p[1] - l / 2, t / 2 - p[0], p[2]), (0, turn, 0))), True)
        y += t + .0005
    s.mesh("Books on the Stool", m, "Books", (STOOL[0] - .01, .46, STOOL[2]))
    m = Mesh()
    m.join(lathe([(0, 0), (.050, 0), (.056, .006), (.055, .012), (.030, .010), (.026, .022), (0, .022)], 32, crease=40), slot=0)
    m.join(lathe([(0, .012), (.021, .012), (.021, .092), (.0195, .097), (.013, .092), (0, .090)], 28, crease=60), slot=1)
    m.join(lathe([(0, 0), (.0040, .004), (.0056, .011), (.0040, .022), (.0014, .033), (0, .038)], 14, crease=90), (0, .098, 0), slot=2)
    m.join(cylinder(.0009, .012, 5), (0, .089, 0), slot=3)
    s.mesh("Candle", m, ["Brass", "Candle Wax", "Flame", "Fairy Wire"], (STOOL[0] - .02, .46 + y, STOOL[2]))

    # ---- The room --------------------------------------------------------------
    m = Wood(7)
    z, k = WALL, 0
    rng = random.Random(5)
    while z < 3.0:
        x = -1.95 - rng.random() * .8
        while x < 1.95:
            l = rng.uniform(.9, 1.7)
            a, b_ = max(x, -1.95), min(x + l, 1.95)
            if b_ - a > .02: m.board(b_ - a - .003, .02, .137, ((a + b_) / 2, -.02 + rng.uniform(-.001, .001), z + .07), bevel=0)
            x += l
        z += .14
    s.mesh("Floor", m, "Floor Boards")
    m = SkinMesh()
    n1, n2 = 14, 10
    points = [((i / n1 - .5) * 2.0, .010 + .003 * noise(i * .5, j * .6, 0, 2), (j / n2 - .5) * 1.36) for j in range(n2 + 1) for i in range(n1 + 1)]
    faces = [(j * (n1 + 1) + i, (j + 1) * (n1 + 1) + i, (j + 1) * (n1 + 1) + i + 1, j * (n1 + 1) + i + 1) for j in range(n2) for i in range(n1)]
    m.add(points, faces, [[((k % (n1 + 1)) / n1, (k // (n1 + 1)) / n2) for k in f] for f in faces], 0)
    m.plain(box(2.0, .009, 1.36), 1)
    for side in (-1, 1):
        for i in range(28):
            zz = (i / 27 - .5) * 1.34
            m.plain(tube([(side * 1.0, .007, zz), (side * 1.03, .004, zz + rng.uniform(-.006, .006)), (side * 1.055, .002, zz + rng.uniform(-.012, .012))], .0022, 3, caps=False), 1)
    s.mesh("Worn Rug", m, ["Old Rug", "Cream Wool"], (0, .001, 1.05), (0, 4, 0))
    m = Mesh()
    for side in (-1, 1):
        q = [(side * 1.95, 0, WALL), (side * 1.95, 0, 3.0), (side * 1.95, roof(1.95), 3.0), (side * 1.95, roof(1.95), WALL)]
        ids = [m.point(p) for p in q]
        m.face(ids[::-1] if side > 0 else ids)
        q = [(side * 1.95, roof(1.95), WALL), (side * 1.95, roof(1.95), 3.0), (0, RIDGE, 3.0), (0, RIDGE, WALL)]
        ids = [m.point(p) for p in q]
        m.face(ids[::-1] if side > 0 else ids)
    s.mesh("Attic Walls", m, "Plaster")
    m = Wood(8)
    angle = atan2(SLOPE, 1) * 180 / pi
    for z in (.15, 1.15, 2.15, 2.95):
        for side in (-1, 1): m.board(2.32, .085, .085, (side * .985, roof(.985) - .055, z), (0, 0, -side * angle), bevel=.010, steps=2)
    m.board(.11, .13, 3.64, (0, RIDGE - .15, 1.18), bevel=.012, steps=2)
    s.mesh("Roof Beams", m, "Walnut")

    # ---- The cat -----------------------------------------------------------------
    cat(s, folder, CAT, 4, CAT_SIZE)

    # ---- Light, camera, picture --------------------------------------------------
    s.tool("environment_set", preset="studio", backgroundColor=[.012, .016, .030], exposureStops=0, ambientIntensity=.055, hdriVisibleInBackground=False)
    s.tool("add_area_light", name="Lamp Light", position=list(add(SHADE, rotate((0, -.046, 0), (-36, 0, -12)))), target=[.12, .56, -.09], width=.15, height=.15, color=WARM, intensity=210, castsShadows=True)
    s.tool("add_area_light", name="Dusk Through the Window", position=[-.05, 1.30, WALL - .42], target=[-.10, .62, -.1], width=1.2, height=.9, color=[.28, .50, 1], intensity=1.0, castsShadows=True)
    s.tool("add_area_light", name="Room Glow", position=[-.9, 1.75, 2.0], target=[-.1, .7, -.3], width=1.4, height=1.0, color=[1, .66, .36], intensity=.75, castsShadows=False)
    s.tool("object_add_light", name="Candle Light", kind="point", position=[STOOL[0] - .02, .70, STOOL[2] + .03], color=[1, .45, .13], intensity=1.6, range=3, castsShadows=False)
    for i, (x, y) in enumerate(((-.60, 1.20), (0, 1.60), (.60, 1.20))):
        s.tool("object_add_light", name=f"String Light Glow {i + 1}", kind="point", position=[x, y, WALL + .13], color=[1, .55, .20], intensity=.10, range=.9, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", bloomEnabled=True, bloomThreshold=1.1, bloomIntensity=.22, vignetteIntensity=.22, ssaoEnabled=True, ssaoRadius=.08, ssaoIntensity=.8)
    eye, aim = (-.02, 1.17, 2.24), (.0, .838, -.30)
    s.tool("object_add_camera", name="Window Seat Camera", position=list(eye), target=list(aim), focalLengthMM=41, setActive=True)
    focus = length(sub(eye, add(CAT, mul(HEAD_AT, CAT_SIZE))))
    s.tool("camera_edit", action="set", camera="Window Seat Camera", blur=True, fStop=2.0, focusDistance=focus)
    s.camera, s.fstop, s.focus = "Window Seat Camera", 2.0, focus
    s.usdz_animation = False
    # The cat breathes and the candle flickers. The clip loops.
    LAST = 96
    s.tool("clip_create", name="Breathing", startFrame=0, endFrame=LAST - 1, fps=24, terminalKeyFrame=LAST)
    k = CAT_SIZE
    head = add(CAT, rotate(mul(HEAD_AT, k), (0, 4, 0)))
    for frame_, full in ((0, 0), (40, 1), (52, 1), (LAST, 0)):
        s.tool("keyframe_insert", object="Sleeping Cat", channel="scale", frame=frame_, value=[k * (1 + .010 * full), k * (1 + .030 * full), k * (1 + .012 * full)], interpolation="cubicHermite")
        for part in ("Cat Head", "Cat Face"):
            s.tool("keyframe_insert", object=part, channel="translation", frame=frame_, value=[head[0], head[1] + .0016 * full, head[2]], interpolation="cubicHermite")
    for i in range(17):
        s.tool("keyframe_insert", object="Candle Light", channel="lightIntensity", frame=i * 6, value=1.6 * (1 + (.16 * sin(i * 2.4) + .10 * sin(i * 5.1) if i % 16 else 0)), interpolation="cubicHermite")
    s.spp, s.bounces = 300, 6
