"""A chapel that has lost part of its vault. Morning sun falls through tall colored windows into the dust and lies on rubble and moss."""
from scenes.parts_interior import *

HALF, BAY, SPRING, SHARP = 3.5, 3.4, 4.4, .72
TOP = SPRING + arch_rise(2 * HALF, SHARP) + .2
BAYS = [BAY * k - 1.7 for k in range(3, -3, -1)]      # Middles, from behind the eye to the altar
BROKEN = -1.7                                          # The bay whose vault fell
FALL = (.9, -1.3)                                      # Where most of it landed


def pierced(half, top, width, height, sill, thick, sharp=1.0):
    """A wall with one pointed opening. It faces +Z with its front on z = 0."""
    spring = height - arch_rise(width, sharp)
    cy, r, cut = sill + spring * .62, width * sharp, []
    def reach(a):
        """How far the opening goes from its middle in direction a."""
        lo, hi = 0.0, height + width
        for _ in range(40):
            q = (lo + hi) / 2
            x, y = abs(q * cos(a)), cy - sill + q * sin(a)
            inside = y >= 0 and (x <= width / 2 if y <= spring else (x + r - width / 2) ** 2 + (y - spring) ** 2 <= r * r)
            lo, hi = (q, hi) if inside else (lo, q)
        return lo
    corners = [atan2(y - cy, x) % tau for x in (-half, half) for y in (0, top)]
    corners += [atan2(sill - cy, x) % tau for x in (-width / 2, width / 2)] + [pi / 2]
    angles = sorted(set([tau * i / 72 for i in range(72)] + corners))
    outer = []
    for a in angles:
        c, s = cos(a), sin(a)
        q = min(half / abs(c) if abs(c) > 1e-9 else 1e9, (top - cy) / s if s > 1e-9 else cy / -s if s < -1e-9 else 1e9)
        outer.append((q * c, cy + q * s)); q = reach(a); cut.append((q * c, cy + q * s))
    m = Mesh()
    return m.join(prism(outer, thick, hole=cut), (0, 0, -thick / 2))


def clip(shape, a, b, c):
    """The part of a convex outline where a x + b y <= c."""
    out = []
    for (p, q) in zip(shape, shape[1:] + shape[:1]):
        d, e = a * p[0] + b * p[1] - c, a * q[0] + b * q[1] - c
        if d <= 0: out.append(p)
        if d * e < 0: out.append(mix2(p, q, d / (d - e)))
    return out


def mix2(p, q, t): return (p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t)


def leaded(m, shape, tone, cell, z=0.0, lost=None, keep=None):
    """Diamond panes with lead between them, cut to a convex counterclockwise outline."""
    xs, ys = [p[0] for p in shape], [p[1] for p in shape]
    w, h = cell, cell * 1.5
    def within(piece):
        for p, q in zip(shape, shape[1:] + shape[:1]):
            if len(piece) < 2: return []
            a, b = q[1] - p[1], p[0] - q[0]
            piece = clip(piece, a, b, a * p[0] + b * p[1])
        return piece
    for j in range(floor(min(ys) / h * 2) - 1, ceil(max(ys) / h * 2) + 2):
        for i in range(floor(min(xs) / w) - 1, ceil(max(xs) / w) + 2):
            x, y = (i + .5 * (j % 2)) * w, j * h / 2
            diamond = [(x + w / 2, y), (x, y + h / 2), (x - w / 2, y), (x, y - h / 2)]
            pane = within(diamond)
            if len(pane) < 3 or keep and not keep(x, y): continue
            for a, b in ((0, 1), (1, 2)):
                line = within([diamond[a], diamond[b]])
                if len(line) >= 2 and hypot(line[0][0] - line[1][0], line[0][1] - line[1][1]) > .01:
                    m.join(tube([(*line[0], z), (*line[1], z)], .0055, 4, 1, caps=False))
            if lost and lost(x, y): continue
            for f, turn in ((.004, 1), (-.004, -1)): m.face([m.point((px, py, z + f)) for px, py in pane][::turn], 2 + tone(x, y))


def gothic_window(width, height, lights, seed=1, lost=()):
    """Leaded glass in stone tracery, with colored borders and medallions. It faces +Z with its sill on Y = 0.
    Slots: stone, lead, light blue, straw, ruby, cobalt, amber, green. `lost` lists circles (x, y, radius) without glass."""
    rng, m = random.Random(seed), Mesh()
    spring = height - arch_rise(width)
    m.join(sweep(pointed(width, spring, 1.0, 12), [(.16, -.10), (.16, .06), (.10, .14), (.05, .10), (.0, .12), (-.03, .06), (-.03, -.06), (0, -.10)], ring=True, slot=0, crease=28))
    m.join(box(width + .32, .10, .30, .02, 1), (0, -.08, .02))
    w, b, low = width / lights, .021 + width * .006, spring * .98
    for i in range(1, lights): m.join(ring_bar([(-width / 2 + w * i, 0), (-width / 2 + w * i, low)], b * 1.25, 0, False))
    top, r = low + arch_rise(w) * .72 + width * .20, width * .205
    m.join(ring_bar(circle(r, 36, 0, top), b, 0))
    m.join(ring_bar([(x, top + y) for x, y in foil(6 if lights > 2 else 4, r * .88, 5)], b * .7, 0))
    holes = {}
    def missing(x, y):
        return holes.setdefault((round(x, 3), round(y, 3)), rng.random() < .03) or any(hypot(x - a, (y - c) * .8) < q * (1 + .3 * noise(x * 9, y * 9, 0, seed)) for a, c, q in lost)
    def field(x, y):
        """Blue and gold drift into each other, with a dark pane here and there."""
        if rng.random() < .16: return rng.choice((3, 3, 4, 2))
        return 1 if noise(x * 3, y * 3, 0, seed) > .02 else 0
    for i in range(lights):
        x0 = -width / 2 + w * (i + .5)
        light = [(x0 + x, y) for x, y in pointed(w * .97, low, 1.0, 8)]
        m.join(ring_bar([p for p in light if p[1] >= low], b, 0, False))
        edge = .085 * w / .75
        inner = [(x0 + x * (1 - 2 * edge / w), edge + y * (1 - 1.7 * edge / (low + arch_rise(w)))) for x, y in pointed(w * .97, low, 1.0, 8)]
        medals = [(x0, low * q) for q in ((.2, .5, .8) if lights < 3 else (.17, .39, .61, .83))]
        size = w * .27
        def tone(x, y):
            for n, (a, c) in enumerate(medals):
                q = hypot(x - a, y - c)
                if q < size * .42: return (4, 2, 5)[(n + i) % 3]
                if q < size: return (3, 5, 3, 2)[(n + i) % 4]
                if q < size * 1.32: return 4
            return field(x, y)
        leaded(m, inner, tone, w * .115, lost=missing)
        for a, c in medals: m.join(tube([(x, y, 0) for x, y in circle(size, 24, a, c)] + [(a + size, c, 0)], .009, 4, 1, caps=False))
        # The border: short colored strips between two lead lines
        for (p, q), (g, h) in zip(zip(light, light[1:] + light[:1]), zip(inner, inner[1:] + inner[:1])):
            n = max(1, round(hypot(q[0] - p[0], q[1] - p[1]) / .17))
            for k in range(n):
                quad = [mix2(p, q, k / n), mix2(p, q, (k + 1) / n), mix2(g, h, (k + 1) / n), mix2(g, h, k / n)]
                m.join(tube([(*quad[3], 0), (*quad[2], 0)], .007, 4, 1, caps=False)); m.join(tube([(*quad[0], 0), (*quad[3], 0)], .005, 4, 1, caps=False))
                if missing(*mix2(quad[0], quad[2], .5)): continue
                color = (2, 3, 4)[(k + (q[1] > p[1])) % 3] if n > 1 else 3
                for f, turn in ((.004, 1), (-.004, -1)): m.face([m.point((x, y, f)) for x, y in quad][::turn], 2 + color)
    # Between the arches of the lights and the large arch
    def above(x, y):
        a = (x + width / 2) % w - w / 2
        reach = w * .97
        return y > low and (abs(a) + reach / 2) ** 2 + (y - low) ** 2 > (reach * .97) ** 2
    def crown(x, y):
        q = hypot(x, y - top)
        return 4 if q < r * .3 else 2 if q < r * .75 else 3 if q < r else 3 if noise(x * 4, y * 4, 0, 2) > .1 else 1
    leaded(m, pointed(width, spring, 1.0, 12), crown, w * .13, -.012, missing, above)
    return m


def gone(x, z, size=1.0):
    """Whether the vault is missing there. x and z count from the middle of its bay."""
    edge = 1.45 * size + .55 * noise(x * 1.1 + 7, z * 1.1, 0, 4) + .22 * noise(x * 4, z * 4, 0, 9)
    return hypot((x - 1.1) * .72, z * 1.0) < edge


def broken_vault(seed=5):
    """A bay with a hole, thick at the break. Slots: web, stone."""
    whole, m, rng = rib_vault(2 * HALF, BAY, SHARP, n=16), Mesh(), random.Random(seed)
    m.points = list(whole.points)
    edges = {}
    for f, slot, smooth in zip(whole.faces, whole.slots, whole.smooth):
        c = [sum(whole.points[i][k] for i in f) / len(f) for k in range(3)]
        if gone(c[0], c[2], 1.0 if slot == 0 else .62): continue
        m.face(f, slot, smooth)
        if slot == 0:
            for a, b in zip(f, f[1:] + f[:1]): edges[tuple(sorted((a, b)))] = edges.get(tuple(sorted((a, b))), 0) + 1
    # The upper side, and stones that still hang at the edge of the hole.
    for f in [f for f, s in zip(m.faces, m.slots) if s == 0]:
        m.face([m.point(add(m.points[i], (0, .2, 0))) for i in reversed(f)], 0, True)
    for (a, b), n in edges.items():
        p = mix(m.points[a], m.points[b], .5)
        if n == 1 and abs(p[0]) < HALF - .1 and abs(p[2]) < BAY / 2 - .08 and rng.random() < .6:
            m.join(box(rng.uniform(.14, .3), rng.uniform(.16, .24), rng.uniform(.14, .26), .02, 1, 1), (p[0], p[1] - .03, p[2]), (rng.uniform(-14, 14), rng.uniform(0, 90), rng.uniform(-14, 14)))
    return m


def lies(rng, spread=1.0):
    """A place in the heap, and how high it is there."""
    a, q = rng.random() * tau, abs(rng.gauss(0, .85)) * spread
    x, z = FALL[0] + q * cos(a) * 1.15, FALL[1] + q * sin(a)
    return x, z, .8 * exp(-(q / .85) ** 2) * (.6 + .4 * rng.random())


def heap(seed=3):
    """What fell: cut stones, broken lumps, pieces of rib and small chips. Slots: web, stone."""
    rng, m = random.Random(seed), Mesh()
    lumps = [rock(1, 20 + i, 5, .5, .8) for i in range(6)]
    for lump in lumps: lump.smooth = [False] * len(lump.faces)
    for _ in range(26):
        x, z, y = lies(rng)
        w = rng.uniform(.3, .58)
        m.join(box(w * rng.uniform(1.1, 1.7), w * .75, w, .035, 1), (x, y - w * .12, z), (rng.uniform(-32, 32), rng.uniform(0, 360), rng.uniform(-32, 32)), slot=rng.randrange(2))
    for _ in range(24):
        x, z, y = lies(rng, 1.3)
        m.join(rng.choice(lumps), (x, y + .05, z), (0, rng.uniform(0, 360), rng.uniform(-30, 30)), rng.uniform(.12, .36), slot=rng.randrange(2))
    for _ in range(170):
        x, z, y = lies(rng, 1.7)
        m.join(box(1, .7, .8), (x, y * .6, z), (rng.uniform(-50, 50), rng.uniform(0, 360), 0), rng.uniform(.03, .09), slot=rng.randrange(2))
    # Two pieces of rib keep their curve.
    for at, turn, n in (((-.5, .13, .1), (0, 35, 82), 9), ((1.9, .45, -.6), (24, -50, 68), 7)):
        m.join(tube([(1.9 * cos(.11 * i) - 1.9, 1.9 * sin(.11 * i), 0) for i in range(n)], .085, 8, 1), at, turn)
    return m


def cushions(on, seed=1, share=.5, reach=.05, steep=.72):
    """Moss that has settled on the upper sides of a mesh. Every patch bulges in the middle and dips under the stone at its rim."""
    m = Mesh()
    for f in on.faces:
        if len(f) not in (3, 4): continue
        p = [on.points[i] for i in f]
        n = unit(cross(sub(p[1], p[0]), sub(p[2], p[0])))
        a, b = dist(p[0], p[1]), dist(p[1], p[2])
        if n[1] < steep or min(a, b) < .05: continue
        q = p if len(p) == 4 else p + [p[2]]
        nx, ny = (max(3, min(22, round(e / .028))) for e in (a, b))
        rows = []
        for j in range(ny + 1):
            row = []
            for i in range(nx + 1):
                u, v = i / nx, j / ny
                c = mix(mix(q[0], q[1], u), mix(q[3], q[2], u), v)
                here = fbm(c[0] * 3.1 + seed, c[1] * 3.1, c[2] * 3.1, 4, seed) * 1.6 + share - .5
                rim = min(1, 6 * min(u, 1 - u), 6 * min(v, 1 - v))
                up = reach * min(1, max(-.4, here * 2.2)) * rim - .004 + .007 * noise(c[0] * 60, c[1] * 60, c[2] * 60, seed)
                row.append(add(c, mul(n, up if here > 0 else -.012)))
            rows.append(row)
        if max(dot(sub(c, p[0]), n) for row in rows for c in row) > .004: m.grid(rows)
    return m


def dist(a, b): return hypot(*(p - q for p, q in zip(a, b)))


def young_tree(height=2.9, seed=6):
    """A birch about ten years old. Slots: bark, then two greens."""
    rng, m = random.Random(seed), Mesh()
    def leaf(at, size):
        a, tip = rng.random() * tau, rng.uniform(-.75, .1)
        out = unit((cos(a), tip, sin(a)))
        side = unit(cross(out, (0, 1, 0)))
        fold = mul(cross(side, out), size * .10)
        q = [m.point(p) for p in (at, add(at, add(mul(out, size * .45), add(mul(side, size * .34), fold))), add(at, mul(out, size)), add(at, add(mul(out, size * .45), add(mul(side, -size * .34), fold))))]
        tone = 1 + (rng.random() < .55)
        m.face((q[0], q[1], q[2]), tone); m.face((q[0], q[2], q[3]), tone)
    def grow(start, way, length, r, level):
        line, p, n = [start], start, 5
        for _ in range(n):
            way = unit(add(way, (rng.uniform(-.16, .16), .05 + .05 * level, rng.uniform(-.16, .16))))
            p = add(p, mul(way, length / n)); line.append(p)
        for i in range(n): m.join(tube([line[i], line[i + 1]], r * (1 - .13 * i), 6, 0, caps=False))
        if level == 2 or level == 1:
            for i in range(1, n + 1):
                for _ in range(5 if level == 2 else 2): leaf(add(line[i], (rng.uniform(-.05, .05), rng.uniform(-.05, .05), rng.uniform(-.05, .05))), rng.uniform(.07, .125))
        if level == 2: return
        for k in range(11 if level == 0 else 5):
            t = rng.uniform(.34, 1) if level == 0 else rng.uniform(.25, 1)
            i = min(n - 1, int(t * n))
            a = 2.4 * k + rng.uniform(-.4, .4)
            grow(mix(line[i], line[i + 1], t * n - i), unit((cos(a), rng.uniform(.35, .9), sin(a))), length * (.42 if level == 0 else .55) * (1.25 - .6 * t), r * .42, level + 1)
    grow((0, -.05, 0), (.06, 1, .03), height * .82, .032, 0)
    return m


def motes(count=1600, seed=12):
    """Dust that floats between the visitor and the altar and lights up where the sun reaches it."""
    rng, m = random.Random(seed), Mesh()
    for _ in range(count):
        x, y, z, r = rng.uniform(-HALF, HALF), rng.uniform(.2, 5.5), rng.uniform(-7, 7.6), rng.uniform(.0008, .0022)
        a = [m.point((x + r * i, y + r * j, z + r * k)) for i, j, k in ((1, 1, 1), (-1, -1, 1), (-1, 1, -1), (1, -1, -1))]
        for f in ((0, 1, 3), (0, 2, 1), (0, 3, 2), (1, 2, 3)): m.face([a[i] for i in f])
    return m


def moss(width, depth, seed=2):
    """Low cushions that come up between the stones, thickest along the walls and in the open bay."""
    def y(x, z):
        side = smoothstep(HALF - 1.1, HALF, abs(x)) * .55 + .5 * exp(-((x - FALL[0]) ** 2 + (z - FALL[1]) ** 2) / 5)
        return -.085 + .15 * (side + .9 * fbm(x * 1.6, z * 1.6, 0, 5, seed) - .10) + .008 * fbm(x * 9, z * 9, 0, 3, seed + 9)
    return heightfield(width, depth, lambda x, z: min(y(x, z - 1.7), .07), 170, 380)


def build(s):
    s.width, s.height = 1600, 1000
    s.tool("scene_new", template="empty", name="RuinedChapel")
    s.material("Pale Stone", (.52, .47, .39), .92)
    s.material("Worn Stone", (.42, .38, .32), .94)
    s.material("Plaster Web", (.55, .51, .44), .95, doubleSided=True)
    s.material("Old Oak", (.17, .10, .055), .72)
    s.material("Lead", (.05, .05, .055), .6, .5)
    s.material("Green Moss", (.10, .17, .035), 1.0)
    s.material("Earth", (.10, .075, .05), 1.0)
    greens = {"Light Blades": (.17, .27, .065), "Dark Blades": (.07, .145, .035), "Old Ivy": (.035, .085, .025), "Ivy Leaves": (.075, .14, .035), "Young Ivy": (.15, .21, .05), "Birch Leaves": (.12, .22, .05), "Birch Shoots": (.22, .27, .07)}
    for tone, color in greens.items(): s.material(tone, color, .6, doubleSided=True, subsurface=.3, subsurfaceColor=[.32, .50, .14])
    glass = {"Sky Glass": (.22, .42, .90), "Straw Glass": (1, .74, .26), "Ruby Glass": (.86, .05, .05), "Cobalt Glass": (.06, .16, .88), "Amber Glass": (1, .58, .08), "Emerald Glass": (.08, .58, .22)}
    for name, color in glass.items(): s.material(name, color, .06, transmission=.96, ior=1.5)
    window = ["Pale Stone", "Lead", *glass]
    s.material("Birch", (.8, .78, .72), .8)
    s.material("Dust", (.75, .70, .60), 1.0)

    # Walls, one bay at a time
    wide, tall, sill = 1.5, 5.3, 1.75
    s.mesh("Wall Bay", pierced(BAY / 2, TOP, wide, tall, sill, .75), "Worn Stone", (HALF + .02, 0, BAYS[0]), (0, -90, 0))
    spring = tall - arch_rise(wide)
    def opening(x, y): return sill - .12 < y < sill + tall + .2 and abs(x) < (wide / 2 + .24 if y < sill + spring else wide / 2 + .24 - (y - sill - spring) * .42)
    s.mesh("Cut Stones", ashlar(BAY, TOP, .55, 1.1, 4, 2, inside=opening), ["Pale Stone", "Worn Stone"], (HALF, 0, BAYS[0]), (0, -90, 0))
    s.mesh("Window", gothic_window(wide, tall, 2, 3, [(.42, 1.1, .20)]), window, (HALF + .30, sill, BAYS[0]), (0, -90, 0))
    for k, z in enumerate(BAYS):
        for side, name, turn in ((1, "Right", -90), (-1, "Left", 90)):
            if k == 0 and side == 1: continue
            s.instance("Wall Bay", f"Wall Bay {name} {k + 1}", (side * (HALF + .02), 0, z), (0, turn, 0))
            s.instance("Cut Stones", f"Cut Stones {name} {k + 1}", (side * HALF, 0, z), (0, turn, 0))
            s.instance("Window", f"Window {name} {k + 1}", (side * (HALF + .30), sill, z), (0, turn, 0))
    end, front = BAYS[-1] - BAY / 2, BAYS[0] + BAY / 2
    great, high, foot = 3.1, 6.3, 2.0
    s.mesh("Altar Wall", pierced(HALF + .8, TOP, great, high, foot, .75), "Worn Stone", (0, 0, end - .02))
    up = high - arch_rise(great)
    def far(x, y): return foot - .12 < y < foot + high + .2 and abs(x) < (great / 2 + .24 if y < foot + up else great / 2 + .24 - max(0, y - foot - up) * .5)
    s.mesh("Altar Wall Stones", ashlar(2 * HALF, TOP, .55, 1.1, 8, 2, inside=far), ["Pale Stone", "Worn Stone"], (0, 0, end))
    s.mesh("Great Window", gothic_window(great, high, 3, 11, [(-1.0, 3.0, .26), (.35, 4.9, .2)]), window, (0, foot, end - .30))
    s.mesh("Door Wall", box(2 * HALF + 1.6, TOP, .5), "Worn Stone", (0, 0, front + .25))

    # Piers along the walls, and the vault
    s.mesh("Pier", cluster(SPRING, .17, 8, .055), "Pale Stone", (HALF - .1, 0, front))
    for k in range(len(BAYS) + 1):
        for side in (1, -1):
            if k or side < 0: s.instance("Pier", f"Pier {k + 1}{'R' if side > 0 else 'L'}", (side * (HALF - .1), 0, front - BAY * k))
    s.mesh("Vault", rib_vault(2 * HALF, BAY, SHARP), ["Plaster Web", "Pale Stone"], (0, SPRING, BAYS[0]))
    for k, z in enumerate(BAYS[1:], 2):
        if z != BROKEN: s.instance("Vault", f"Vault {k}", (0, SPRING, z))
    s.mesh("Broken Vault", broken_vault(), ["Plaster Web", "Pale Stone"], (0, SPRING, BROKEN))
    fallen = heap()
    s.mesh("Fallen Stones", fallen, ["Worn Stone", "Pale Stone"])
    s.mesh("Moss on Fallen Stones", cushions(fallen, 3, .52), "Green Moss")
    s.mesh("Young Birch", young_tree(), ["Birch", "Birch Leaves", "Birch Shoots"], (1.35, .1, -.55), (0, 0, 0), (1.12, 1.12, 1.12))
    # Ivy found its way in through the hole.
    ivy, late = ["Old Ivy", "Old Ivy", "Ivy Leaves"], ["Old Ivy", "Ivy Leaves", "Young Ivy"]
    vines = [trailing(.13, 1.0, 7, 4, 2, .07), trailing(.2, 1.0, 11, 9, 2, .085)]
    for i, m in enumerate(vines): s.mesh(f"Ivy {i + 1}", m, (late, ivy)[i], (0, -9, 0))
    rng, radius = random.Random(21), 2 * HALF * SHARP
    for k in range(13):
        a = tau * k / 13 + rng.uniform(-.2, .2)
        q = 1.62 + .55 * noise(1.1 * (1.1 + 2.2 * cos(a)) + 7, 1.6 * sin(a), 0, 4)
        x, z = 1.1 + q / .72 * cos(a), q * sin(a)
        if abs(x) > HALF - .1 or abs(z) > BAY / 2 - .05 or rng.random() < .2: continue
        y = SPRING + sqrt(radius ** 2 - (min(abs(x) / HALF, abs(z) / (BAY / 2)) * HALF + radius - HALF) ** 2)
        s.instance(f"Ivy {1 + k % 2}", f"Ivy at the Hole {k + 1}", (x, y + .05, BROKEN + z), (0, rng.uniform(0, 360), 0), (1.2, rng.uniform(.5, 2.1), 1.2))
    for k, (z, y, long) in enumerate(((.15, .3, 1.5), (-3.2, .25, 2.4), (-3.55, .1, 1.1))):
        s.instance("Ivy 2", f"Ivy at the Wall {k + 1}", (-HALF + .38, SPRING + y, z), (0, 70 * k, 0), (1.3, long, 1.3))

    # The floor. The walls stand on footings, or the sun would shine in below them.
    length_z, middle = front - end, (front + end) / 2
    footings = Mesh()
    for side in (-1, 1): footings.join(box(.9, .75, length_z + 1.8, .01), (side * (HALF + .47), -.70, 0))
    for z in (-length_z / 2 - .47, length_z / 2 + .47): footings.join(box(2 * HALF + .2, .75, .9, .01), (0, -.70, z))
    s.mesh("Footings", footings, "Worn Stone", (0, 0, middle))
    s.mesh("Earth Below", heightfield(2 * HALF + .4, length_z + .4, lambda x, z: -.075 + .02 * fbm(x * 2, z * 2, 0, 4, 6), 60, 140), "Earth", (0, 0, middle))
    s.mesh("Floor", paving(2 * HALF, length_z, .92, .026, .09, 5, tones=2, keep=lambda x, z: noise(x * 1.7, (z + middle) * 1.7, 0, 12) > -.62), ["Worn Stone", "Pale Stone"], (0, 0, middle))
    s.mesh("Moss Cushions", moss(2 * HALF, length_z), "Green Moss", (0, 0, middle))
    def grows(x, z): return abs(x) > HALF - .75 + .5 * noise(x, z * 1.3, 0, 3) or hypot(x - FALL[0], z + middle - FALL[1]) < 1.9 + noise(x * 2, z * 2, 0, 8)
    s.mesh("Grass", grass(2 * HALF - .1, length_z, 5200, .15, 7, where=grows), ["Light Blades", "Dark Blades"], (0, 0, middle))

    # Altar, pews and a column that fell long ago
    altar = Mesh()
    altar.join(box(3.6, .16, 2.2, .02), (0, 0, 0)); altar.join(box(2.9, .16, 1.6, .02), (0, .16, 0))
    altar.join(box(1.7, .82, .62, .015), (0, .32, 0)); altar.join(box(2.05, .13, .86, .025), (0, 1.14, 0))
    s.mesh("Altar", altar, "Pale Stone", (0, 0, end + 1.7))
    s.mesh("Moss on the Altar", cushions(altar, 8, .42), "Green Moss", (0, 0, end + 1.7))
    s.mesh("Pew", pew(2.1), "Old Oak", (-1.95, 0, -5.0), (0, 3, 0))
    s.instance("Pew", "Pew Aslant", (-2.0, 0, -3.6), (0, -9, 0))
    s.instance("Pew", "Fallen Pew", (-2.1, .30, .6), (-90, 24, 0))
    drum = Mesh()
    for i, (x, turn) in enumerate(((0, 0), (.82, 7), (1.72, -11))):
        drum.join(cylinder(.27, .74, 32, bevel=.02), (x, .27, .05 * i), (turn, turn * 2, -90 + turn))
    s.mesh("Column Drums", drum, "Pale Stone", (.9, 0, 4.3), (0, 32, 0))
    s.mesh("Moss on the Drums", cushions(drum, 5, .6, .04, .55), "Green Moss", (.9, 0, 4.3), (0, 32, 0))
    s.mesh("Dust in the Air", motes(), "Dust")

    # Light and view
    s.tool("environment_set", preset="daylight", ambientIntensity=.09, exposureStops=1.2)
    s.tool("object_add_light", name="Morning Sun", kind="directional", position=[8.4, 8.6, -5.6], target=[-.4, 0, -.9], color=[1, .87, .68], intensity=14, castsShadows=True)
    # The live view lets sky light through walls, so there is little of it. These stand for what the lit stone gives back.
    for name, at, strength, color in (("Light from the Floor", (-.4, 2.4, 3.6), 2.2, [1, .90, .76]), ("Light from the Rubble", (-.9, 2.5, -2.4), 2.0, [1, .92, .80]), ("Light from the Altar", (0, 3.2, -7.6), 1.6, [.86, .92, 1])):
        s.tool("object_add_light", name=name, kind="point", position=list(at), color=color, intensity=strength, range=11, castsShadows=False)
    s.tool("configure_atmosphere", fogDensity=.04, fogColor=[.10, .11, .13], fogHeightFalloff=0, fogStartDistance=0, fogMaxOpacity=.9)
    s.tool("object_add_camera", name="Visitor", position=[-1.5, 1.6, 9.0], target=[.35, 3.35, -5], focalLengthMM=21, setActive=True)
    s.camera = "Visitor"
