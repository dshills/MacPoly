"""A small sunny island for a low-poly game, with one palette in three looks: Spring, Autumn and Winter.

It has no textures and no UV maps. Every color comes from project_palette and is painted on the faces with mesh_paint_colors.
The sea has a second, glossy material, which shows how painted colors tint any material."""
from kit import *
from scenes.parts_studio import camera, icosphere

# Each color in spring, autumn and winter. The names are what people see in the palette.
LOOKS = ("Spring", "Autumn", "Winter")
PALETTE = {
    "sand": ((.95, .84, .60), (.90, .76, .54), (.93, .93, .92)), "wet sand": ((.83, .69, .46), (.74, .60, .42), (.72, .74, .76)),
    "grass": ((.52, .74, .32), (.74, .66, .30), (.93, .96, .98)), "light grass": ((.66, .82, .38), (.84, .74, .36), (.98, .99, 1)), "deep grass": ((.34, .60, .30), (.58, .52, .24), (.80, .88, .93)),
    "rock": ((.58, .57, .60), (.55, .52, .53), (.52, .55, .62)), "light rock": ((.72, .70, .70), (.70, .66, .64), (.88, .92, .96)), "dark rock": ((.42, .42, .48), (.39, .37, .42), (.36, .40, .48)),
    "foam": ((.93, .98, .97), (.93, .96, .94), (.95, .99, 1)), "shallow": ((.40, .84, .80), (.44, .74, .70), (.72, .89, .93)), "lagoon": ((.20, .69, .74), (.24, .58, .62), (.50, .76, .85)),
    "sea": ((.10, .50, .66), (.13, .42, .54), (.28, .56, .70)), "deep sea": ((.06, .35, .55), (.08, .29, .44), (.13, .36, .53)), "sea bed": ((.05, .24, .42), (.06, .20, .34), (.07, .22, .38)),
    "pine 1": ((.10, .38, .32), (.16, .32, .26), (.10, .30, .33)), "pine 2": ((.15, .47, .34), (.26, .42, .26), (.20, .44, .46)),
    "pine 3": ((.24, .57, .35), (.44, .52, .26), (.66, .80, .84)), "pine 4": ((.42, .69, .36), (.68, .62, .30), (.95, .98, 1)),
    "leaves 1": ((.90, .46, .58), (.72, .22, .15), (.62, .70, .78)), "leaves 2": ((.97, .62, .70), (.90, .42, .17), (.80, .87, .92)), "leaves 3": ((1, .79, .83), (.98, .66, .24), (.95, .98, 1)),
    "bark": ((.40, .27, .20), (.38, .25, .18), (.34, .26, .24)), "cream": ((.97, .92, .81), (.95, .87, .73), (.93, .90, .84)),
    "roof": ((.85, .33, .24), (.72, .27, .19), (.90, .94, .98)), "roof dark": ((.70, .24, .20), (.55, .19, .16), (.97, .99, 1)), "red": ((.90, .34, .27), (.82, .30, .20), (.80, .25, .23)),
    "door": ((.16, .44, .52), (.20, .36, .36), (.16, .34, .48)), "glass": ((1, .84, .46), (1, .76, .34), (1, .80, .36)), "wood": ((.74, .54, .35), (.66, .46, .29), (.58, .46, .38)),
    "white": ((1, 1, 1), (1, .98, .94), (1, 1, 1)), "cloud shade": ((.83, .90, .97), (.93, .86, .86), (.76, .82, .90)), "petal": ((.98, .55, .62), (.72, .36, .50), (.80, .90, .97)),
}
NAMES = list(PALETTE)


def at(name): return NAMES.index(name)


def palette(s):
    """One palette for the project. Everything follows it, so one step changes the season."""
    def code(c): return "#" + "".join(f"{round(v * 255):02x}" for v in c)
    s.tool("project_palette", looks=[{"name": n} for n in LOOKS],
           colors=[{"name": name[0].upper() + name[1:], "color": code(tones[0]), "looks": [{"look": n, "color": code(c)} for n, c in zip(LOOKS[1:], tones[1:])]}
                   for name, tones in PALETTE.items()])


def paint(s, name, mesh, material="Paper White", place=(0, 0, 0), rot=(0, 0, 0), scale=1.0):
    """Add a mesh whose slots are colors of the palette, then paint each face."""
    mesh.clean()
    colors = list(mesh.slots)
    mesh.set(slot=0, smooth=False)
    s.mesh(name, mesh, material, place, rot, scale)
    first = len(mesh.points) + 1  # numbers go to the points first, then to the faces
    # The most common color goes on everything first, so that each other color needs one list of faces.
    order = sorted(set(colors), key=colors.count, reverse=True)
    s.tool("mesh_paint_colors", action="fill", objects=[name], paletteColor=NAMES[order[0]])
    for color in order[1:]:
        s.tool("mesh_paint_colors", action="fill", objects=[name], paletteColor=NAMES[color],
               faceIDs=[first + i for i, c in enumerate(colors) if c == color])


def flat(mesh, pick):
    """Give each face a color from pick(center, normal)."""
    for i, f in enumerate(mesh.faces):
        center = mul(tuple(map(sum, zip(*(mesh.points[c] for c in f)))), 1 / len(f))
        mesh.slots[i] = at(pick(center, mesh.normal(f)))
    return mesh


def disc_grid(radius, rings, sides, height, seed, jitter=.32):
    """A round field of triangles with uneven points."""
    rng, m = random.Random(seed), Mesh()
    rows = [[m.point((0, height(0, 0), 0))]]
    for r in range(1, rings + 1):
        n, row = max(6, round(sides * r / rings)), []
        for k in range(n):
            free = 0 if r == rings else jitter
            a = 2 * pi * (k + rng.uniform(-free, free) + .5 * (r % 2)) / n
            q = radius * (r + rng.uniform(-free, free)) / rings
            x, z = q * cos(a), q * sin(a)
            row.append((a, m.point((x, height(x, z), z))))
        rows.append([i for _, i in row])
    first = rows[1]
    for i, p in enumerate(first): m.face((rows[0][0], first[(i + 1) % len(first)], p))
    def angle(i): return atan2(m.points[i][2], m.points[i][0])
    for inner, outer in zip(rows[1:], rows[2:]):
        i = j = 0
        start = min(range(len(outer)), key=lambda k: abs((angle(outer[k]) - angle(inner[0]) + pi) % (2 * pi) - pi))
        outer = outer[start:] + outer[:start]
        while i < len(inner) or j < len(outer):
            a, b = inner[i % len(inner)], outer[j % len(outer)]
            if j >= len(outer) or (i < len(inner) and (i + 1) / len(inner) < (j + 1) / len(outer)):
                m.face((a, inner[(i + 1) % len(inner)], b)); i += 1
            else:
                m.face((a, outer[(j + 1) % len(outer)], b)); j += 1
    m.rim = rows[-1]
    return m


def shore(a): return 3.05 + .34 * sin(a * 2 + .6) + .22 * sin(a * 3 - 1.1) + .1 * sin(a * 7)


def ground(x, z):
    """The height of the island. The sea is at 0."""
    r, a = hypot(x, z), atan2(z, x)
    inland = 1 - r / shore(a)
    land = .52 * smoothstep(-.06, .34, inland) - .30 * smoothstep(0, -.25, inland) - .02
    hill = 1.75 * smoothstep(1.55, .15, hypot(x + 1.05, z + 1.05)) * (1 + .22 * noise(x * 2.1, z * 2.1, 0, 4))
    return land + hill + .05 * noise(x * 1.7, z * 1.7, 0, 9) * smoothstep(.1, .4, inland)


def island(s):
    rng = random.Random(3)
    def color(c, n):
        path = abs(c[0] - .95 - .32 * sin(c[2] * 1.5)) < .2 and .75 < c[2] < 2.9
        if c[1] < .06: return "wet sand"
        if c[1] < .27 or (path and c[1] < .8): return "wet sand" if path and c[1] > .2 else "sand"
        if n[1] < .66 or c[1] > 1.75: return rng.choice(("rock", "light rock", "rock", "dark rock"))
        return rng.choices(("grass", "light grass", "deep grass"), (6, 3 if c[1] < .8 else 1, 1 if c[1] < .8 else 4))[0]
    paint(s, "Island", flat(disc_grid(3.95, 21, 84, ground, 5), color))


def sea(s):
    rng = random.Random(8)
    def wave(x, z): return .045 * noise(x * 1.3, z * 1.3, 0, 2) + .02 * noise(x * 3, z * 3, 0, 6)
    m = disc_grid(6.4, 22, 84, wave, 11)
    def color(c, n):
        out = hypot(c[0], c[2]) - shore(atan2(c[2], c[0])) + .12 * noise(c[0] * 2, c[2] * 2, 0, 3)
        if out < .14: return "foam"
        for limit, name in ((.55, "shallow"), (1.15, "lagoon"), (2.15, "sea")):
            if out + rng.uniform(-.13, .13) < limit: return name
        return "deep sea"
    flat(m, color)
    # Cut like a slab, so that the scene stands on a table.
    rim, levels = m.rim, ((-.28, "sea"), (-.62, "deep sea"), (-1.0, "sea bed"))
    above = rim
    for depth, name in levels:
        row = [m.point((m.points[i][0], depth, m.points[i][2])) for i in rim]
        for k in range(len(rim)):
            q = (k + 1) % len(rim)
            m.face((above[k], above[q], row[q], row[k]), at(name))
        above = row
    m.face(tuple(above), at("sea bed"))
    paint(s, "Sea", m, "Glossy Water")


def cone(radius, height, sides, rng, rough=.09):
    m = Mesh()
    ring = [m.point((radius * (1 + rng.uniform(-rough, rough)) * cos(2 * pi * i / sides), rng.uniform(-.04, .02) * height, radius * (1 + rng.uniform(-rough, rough)) * sin(2 * pi * i / sides)))
            for i in range(sides)]
    top = m.point((rng.uniform(-.03, .03), height, rng.uniform(-.03, .03)))
    for i in range(sides): m.face((ring[(i + 1) % sides], ring[i], top))
    m.face(tuple(ring))
    return m


def pine(seed):
    rng, m = random.Random(seed), Mesh()
    m.join(cylinder(.075, .4, 6, top=.055), slot=at("bark"))
    for k, (y, r, h) in enumerate(((.24, .46, .56), (.52, .37, .50), (.79, .27, .45), (1.03, .165, .36))):
        tier = cone(r, h, 8, rng)
        sunny = lambda c, n, k=k: f"pine {min(4, 1 + k // 2 + (n[0] + n[2] * .6 > .35) + (n[0] + n[2] * .6 > .85))}" if n[1] > -.2 else "pine 1"
        m.join(flat(tier, sunny), (0, y, 0), (0, rng.uniform(0, 360), 0))
    return m


def round_tree(seed):
    rng, m = random.Random(seed), Mesh()
    m.join(cylinder(.07, .55, 6, top=.045), slot=at("bark"))
    for x, y, z, r in ((0, .82, 0, .38), (.22, .66, .12, .24), (-.2, .70, -.1, .25)):
        ball = icosphere(r, 1)
        ball.points = [mul(p, rng.uniform(.9, 1.1)) for p in ball.points]
        flat(ball, lambda c, n: "leaves 3" if n[1] + n[0] * .5 > .75 else "leaves 2" if n[1] + n[0] * .5 > -.05 else "leaves 1")
        m.join(ball, (x, y, z))
    return m


def stone(seed):
    rng, m = random.Random(seed), icosphere(1, 1)
    m.points = [mul(p, rng.uniform(.82, 1.12)) for p in m.points]
    m.bend(lambda x, y, z: (x, max(-.45, y * .72), z * .85))
    return flat(m, lambda c, n: "light rock" if n[1] > .6 else "rock" if n[1] > .05 else "dark rock")


def plants(s):
    for i, (x, z, k) in enumerate(((-2.05, .15, 1.0), (-1.55, .62, .82), (-2.3, -.65, .9), (-.2, -1.95, 1.05), (.45, -2.2, .85), (-.95, .55, .7), (-2.45, .72, .72), (.95, -1.75, .95),
                                   (-1.2, -2.25, .8), (.25, -1.45, .72))):
        paint(s, f"Pine {i + 1}", pine(20 + i), place=(x, ground(x, z) - .05, z), rot=(0, i * 47, 0), scale=k)
    for i, (x, z, k) in enumerate(((2.15, -.75, 1.0), (1.85, -1.4, .78), (-.35, 1.75, .85))):
        paint(s, f"Blossom Tree {i + 1}", round_tree(40 + i), place=(x, ground(x, z) - .04, z), rot=(0, i * 80, 0), scale=k)
    for i, (x, z, k) in enumerate(((2.55, .55, .22), (2.78, .25, .13), (-1.7, 1.95, .24), (-1.98, 1.75, .12), (-1.0, 2.35, .17), (-3.35, 1.7, .3), (3.45, -1.55, .34), (3.05, -1.95, .18))):
        paint(s, f"Stone {i + 1}", stone(60 + i), place=(x, max(-.02, ground(x, z)) + k * .2, z), rot=(0, i * 71, 0), scale=k)
    rng, m = random.Random(77), Mesh()
    for _ in range(46):
        x, z = rng.uniform(-2.4, 2.4), rng.uniform(-.4, 2.3)
        y = ground(x, z)
        if not .36 < y < .75 or (.3 < x < 1.65 and -.75 < z) : continue
        m.join(cone(.02, .09, 4, rng), (x, y - .01, z), slot=at("deep grass"))
        m.join(icosphere(rng.uniform(.028, .042), 0), (x, y + .1, z), slot=at(rng.choice(("petal", "white", "glass"))))
    paint(s, "Flowers", m)


def cabin(s):
    m, w, h, d = Mesh(), 1.0, .58, .8
    walls = flat(box(w, h, d), lambda c, n: "cream" if abs(n[2]) > .5 else "sand")
    m.join(walls)
    for z in (d / 2, -d / 2):  # the triangles under the roof
        p = [m.point(v) for v in ((-w / 2, h, z), (w / 2, h, z), (0, h + .46, z))]
        m.face(p if z > 0 else p[::-1], at("cream"))
    rng = random.Random(5)
    for side in (-1, 1):
        for row in range(4):  # rows of shingles
            t = row / 4
            x, y = side * (w / 2 + .13) * (1 - t - .125), h - .12 + .60 * (t + .125)
            for k in range(5):
                tile = box(.205, .045, .205)
                m.join(tile, (x, y, -.42 + k * .21), (0, 0, -side * 43.5), slot=at(rng.choice(("roof", "roof", "red", "roof dark"))))
    m.join(box(.12, .06, 1.1), (0, h + .455, 0), slot=at("roof dark"))
    m.join(box(.15, .42, .15), (.27, h + .16, -.18), slot=at("rock")).join(box(.19, .06, .19), (.27, h + .56, -.18), slot=at("dark rock"))
    m.join(box(.22, .38, .04), (0, 0, d / 2 + .012), slot=at("door")).join(icosphere(.016, 0), (.07, .19, d / 2 + .045), slot=at("glass"))
    for x in (-.32, .32):
        m.join(box(.2, .2, .03), (x, .22, d / 2 + .01), slot=at("wood")).join(box(.15, .15, .03), (x, .245, d / 2 + .02), slot=at("glass"))
    for z in (-.18, .18):
        m.join(box(.03, .2, .2), (w / 2 + .01, .22, z), slot=at("wood")).join(box(.03, .15, .15), (w / 2 + .02, .245, z), slot=at("glass"))
    m.join(box(.42, .05, .22), (0, -.02, d / 2 + .12), slot=at("wood")).join(box(1.08, .2, .88), (0, -.17, 0), slot=at("light rock"))
    paint(s, "Cabin", m, place=(1.02, ground(1.02, .1) + .03, .1), rot=(0, 14, 0), scale=1.12)


def harbor(s):
    m, rng = Mesh(), random.Random(2)
    for i in range(11):
        m.join(box(.52, .045, .15), (rng.uniform(-.02, .02), .2, i * .17), (0, rng.uniform(-3, 3), 0), slot=at(rng.choice(("wood", "wood", "bark"))))
    for i in (1, 5, 9):
        for x in (-.24, .24): m.join(cylinder(.035, .85, 6), (x, -.5, i * .17), slot=at("bark"))
    paint(s, "Jetty", m, place=(.98, .03, 2.65), rot=(0, -4, 0))
    # Two barrels with a plain material. It follows the palette by a link.
    for i, (x, z, k) in enumerate(((.80, 2.86, 1), (1.13, 3.34, .85))):
        m = Mesh()
        for y, low, high in ((0, .062, .078), (.07, .078, .078), (.12, .078, .062)): m.join(cylinder(low, .07 if y != .07 else .05, 10, top=high), (0, y, 0))
        s.mesh(f"Barrel {i + 1}", m.clean(), "Barrel Wood", (x, .25, z), (0, 0, 0), k)
    m, n = Mesh(), 9
    rows = []
    for y, wide, long in ((0, .1, .42), (.13, .21, .56), (.25, .25, .64)):
        row = []
        for i in range(n):
            t = i / (n - 1)
            row.append((wide * sin(pi * min(1, t * .82 + .18)) ** .7, y + .07 * (2 * t - 1) ** 2, long * (2 * t - 1)))
        rows.append(row)
    for side in (1, -1):
        for (a, b), name in zip(zip(rows, rows[1:]), ("door", "red")):
            for i in range(n - 1):
                q = [m.point((p[0] * side, p[1], p[2])) for p in (a[i], a[i + 1], b[i + 1], b[i])]
                m.face(q[::-1] if side > 0 else q, at(name))
    top, low = rows[2], rows[0]
    left, right = [m.point(p) for p in top], [m.point((-p[0], p[1], p[2])) for p in top]
    for i in range(n - 1): m.face((left[i], right[i], right[i + 1], left[i + 1]), at("wood"))
    left, right = [m.point(p) for p in low], [m.point((-p[0], p[1], p[2])) for p in low]
    for i in range(n - 1): m.face((left[i], left[i + 1], right[i + 1], right[i]), at("door"))
    stern = [m.point(p) for p in (rows[0][0], rows[1][0], rows[2][0])] + [m.point((-p[0], p[1], p[2])) for p in (rows[2][0], rows[1][0], rows[0][0])]
    m.face(stern, at("red"))
    m.join(cylinder(.02, 1.25, 6), (0, .2, .08), slot=at("bark")).join(box(.03, .03, .62), (0, .42, -.22), slot=at("bark"))
    for tip, low, name, fold in (((0, 1.38, .06), ((0, .47, .04), (0, .47, -.52)), "white", .1), ((0, 1.25, .12), ((0, .42, .14), (0, .36, .58)), "red", .07)):
        middle = mul(add(add(tip, low[0]), low[1]), 1 / 3)
        for bulge in (fold, fold - .012):  # two thin sides
            c = [m.point(p) for p in (tip, *low, add(middle, (bulge, 0, 0)))]
            for a, b in ((0, 1), (1, 2), (2, 0)):
                f = (c[a], c[b], c[3])
                m.face(f if (m.normal(f)[0] > 0) == (bulge == fold) else f[::-1], at(name))
    paint(s, "Sailing Boat", m, place=(2.75, -.03, 3.5), rot=(0, 118, 3), scale=1.18)


def clouds(s):
    for i, (x, y, z, k, seed) in enumerate(((-2.6, 3.65, -1.5, 1.0, 1), (2.7, 3.25, -2.3, .8, 2), (.6, 4.15, -3.2, .62, 3))):
        rng, m = random.Random(seed), Mesh()
        for q, (dx, dy, r) in enumerate(((0, .1, .52), (.55, 0, .38), (-.56, -.02, .4), (.98, -.08, .24), (-.95, -.1, .23))):
            ball = icosphere(r, 1)
            ball.points = [mul(p, rng.uniform(.93, 1.07)) for p in ball.points]
            m.join(ball, (dx, dy, rng.uniform(-.1, .1)))
        m.bend(lambda a, b, c: (a, max(b, -.2), c))
        paint(s, f"Cloud {i + 1}", flat(m, lambda c, n: "cloud shade" if n[1] < -.15 else "white"), place=(x, y, z), rot=(0, 12 * i - 10, 0), scale=k)


def build(s):
    s.tool("scene_new", template="empty", name=s.name)
    s.width, s.height, s.spp = 2560, 1440, 512
    s.material("Paper White", (1, 1, 1), .82)
    s.material("Glossy Water", (1, 1, 1), .16)
    s.material("Barrel Wood", PALETTE["red"][0], .7)
    palette(s)
    s.tool("project_palette", links=[{"material": "Barrel Wood", "color": "Red"}])
    island(s)
    sea(s)
    plants(s)
    cabin(s)
    harbor(s)
    clouds(s)
    s.tool("environment_set", preset="daylight", backgroundColor=[.62, .80, .90], exposureStops=0.0, ambientIntensity=.55, hdriVisibleInBackground=False)
    s.tool("object_add_light", name="Sun", kind="directional", position=[5, 8, 6], target=[0, 0, 0], intensity=3.2, color=[1, .93, .80], castsShadows=True)
    camera(s, "Postcard", (8.1, 8.2, 17.0), (0, .22, 0), 41)
