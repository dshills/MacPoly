"""Shared parts for the desert, palace and temple scenes. Units and axes follow kit.py."""
from kit import *


# ---- Lines and mouldings -------------------------------------------------
def spline(points, steps=5):
    """A smooth curve through 2D or 3D points."""
    out, p = [], [points[0], *points, points[-1]]
    for i in range(1, len(p) - 2):
        for k in range(steps):
            t = k / steps
            out.append(tuple(.5 * (2 * p[i][c] + (p[i+1][c] - p[i-1][c]) * t + (2 * p[i-1][c] - 5 * p[i][c] + 4 * p[i+1][c] - p[i+2][c]) * t * t
                                   + (3 * p[i][c] - p[i-1][c] - 3 * p[i+1][c] + p[i+2][c]) * t ** 3) for c in range(len(points[0]))))
    return out + [points[-1]]


def arch_line(width, height, point=.3, steps=10, rise=None):
    """Points of a pointed arch opening from the right foot over the top to the left foot."""
    a = width / 2
    rise = rise or a * (1 + point * .6)
    spring = height - rise
    right = [(a, 0.0)] + [(a * cos(pi / 2 * i / steps), spring + rise * ((1 - point) * sin(pi / 2 * i / steps) + point * (1 - cos(pi / 2 * i / steps)))) for i in range(steps)]
    return right + [(0.0, height)] + [(-x, y) for x, y in reversed(right)]


def moulding(path, profile, slot=0, closed=False, smooth=False):
    """Sweep a (distance out, z) profile along a 2D path. Out is to the right of the walking direction."""
    m, n = Mesh(), len(path)
    rows = []
    for d, z in profile:
        row = []
        for i, (x, y) in enumerate(path):
            a = path[i - 1] if i or closed else None
            b = path[(i + 1) % n] if i < n - 1 or closed else None
            dirs = [unit((q[0] - p[0], q[1] - p[1], 0)) for p, q in ((a, (x, y)), ((x, y), b)) if p and q]
            normals = [(v[1], -v[0]) for v in dirs]
            nx, ny = sum(v[0] for v in normals), sum(v[1] for v in normals)
            k = len(normals) / max(.3, nx * nx + ny * ny)
            row.append((x + nx * d * k, y + ny * d * k, z))
        rows.append(row)
    m.grid(rows, closed, slot, smooth)
    return m


def arch_trim(width, height, thick, depth, point=.3, steps=10, slot=0, rise=None):
    """A raised moulding round an arch, standing out from Z = 0."""
    line = arch_line(width, height, point, steps, rise)[::-1]
    t = thick
    return moulding(line, [(0, -.01), (0, depth * .5), (-t * .25, depth), (-t * .7, depth), (-t, depth * .45), (-t, -.01)], slot)


def frame_trim(width, height, thick, depth, slot=0):
    """A raised rectangular frame, open at the foot, standing out from Z = 0."""
    line = [(-width / 2, 0), (-width / 2, height), (width / 2, height), (width / 2, 0)]
    t = thick
    return moulding(line, [(0, -.01), (0, depth * .5), (t * -.25, depth), (t * -.75, depth), (-t, depth * .5), (-t, -.01)], slot)


def arch_panel(width, height, outer_width, outer_height, depth, point=.3, steps=10, slot=0, rise=None):
    """A wall slab centred on Z = 0 with a pointed opening that reaches the floor."""
    w, h = outer_width / 2, outer_height
    return prism([(-w, 0), *arch_line(width, height, point, steps, rise)[::-1], (w, 0), (w, h), (-w, h)], depth, slot)


def slab(width, height, slot=0, z=0.0):
    m = Mesh()
    m.face([m.point(p) for p in ((-width/2, 0, z), (width/2, 0, z), (width/2, height, z), (-width/2, height, z))], slot)
    return m


def lattice(width, height, cell=.2, bar=.03, depth=.03, slot=0, thick=False):
    """A pierced screen of eight-pointed stars, facing +Z."""
    m = Mesh()
    nx, ny = max(1, round(width / cell)), max(1, round(height / cell))
    cx, cy = width / nx, height / ny
    def strip(a, b):
        d = unit((b[0] - a[0], b[1] - a[1], 0))
        n = (-d[1] * bar / 2, d[0] * bar / 2)
        c = [(a[0] - n[0], a[1] - n[1]), (b[0] - n[0], b[1] - n[1]), (b[0] + n[0], b[1] + n[1]), (a[0] + n[0], a[1] + n[1])]
        f = [m.point((*p, depth / 2)) for p in c]
        m.face(f, slot)
        if thick:
            k = [m.point((*p, -depth / 2)) for p in c]
            m.face((k[0], k[1], f[1], f[0]), slot); m.face((k[2], k[3], f[3], f[2]), slot)
    for i in range(nx + 1): strip((-width/2 + i * cx, 0), (-width/2 + i * cx, height))
    for j in range(ny + 1): strip((-width/2, j * cy), (width/2, j * cy))
    for i in range(nx):
        for j in range(ny):
            x, y = -width/2 + (i + .5) * cx, (j + .5) * cy
            strip((x - cx/2, y), (x, y + cy/2)); strip((x, y + cy/2), (x + cx/2, y))
            strip((x + cx/2, y), (x, y - cy/2)); strip((x, y - cy/2), (x - cx/2, y))
    return m


# ---- Domes and towers ----------------------------------------------------
ONION = [(1.0, 0), (1.07, .14), (1.14, .34), (1.165, .56), (1.13, .80), (1.02, 1.04), (.84, 1.26), (.60, 1.45), (.36, 1.60), (.17, 1.73), (.07, 1.88)]


def onion(radius, tall=1.0, sides=48, steps=2, ribs=0, slot=0):
    """A bulbous dome that sits on a drum of the given radius."""
    line = spline([(r * radius, y * radius * tall) for r, y in ONION], steps) + [(0, 1.9 * radius * tall)]
    m = lathe(line, ribs * 6 if ribs else sides, slot, crease=80)
    if ribs:
        def rib(x, y, z):
            soft = smoothstep(0, .15, y / (radius * tall)) * smoothstep(1.85, 1.4, y / (radius * tall))
            k = 1 + .055 * soft * (abs(sin(ribs * atan2(z, x) / 2)) - .5)
            return x * k, y, z * k
        m.bend(rib)
    return m


def finial(height, slot=0, crescent=False, sides=16):
    """A gilded spike of stacked bulbs, base at Y = 0."""
    h = height
    line = [(.10, 0), (.12, .02), (.05, .06), (.05, .10), (.13, .17), (.135, .22), (.05, .30), (.035, .36), (.09, .42), (.09, .46), (.03, .53),
            (.025, .58), (.05, .63), (.045, .67), (.018, .73), (.012, .85), (0, 1.0 if not crescent else .86)]
    m = lathe([(r * h, y * h) for r, y in line], sides, slot, crease=180)
    if crescent:
        r = h * .11
        path = [(r * sin(a), h * .95 - r * cos(a), 0) for a in (-2.35 + 4.7 * i / 16 for i in range(17))]
        m.join(tube(path, [h * .022 * sin(pi * (i + .6) / 17.2) for i in range(17)], 6, slot))
    return m


def lotus(radius, height, petals=16, slot=0):
    """A ring of upright petals that leans outward, as at the foot or top of a dome."""
    m = Mesh()
    for i in range(petals):
        a, w = tau * i / petals, pi / petals
        def at(da, r, y): return m.point((r * cos(a + da), y, r * sin(a + da)))
        low, mid, tip = (at(w, radius, 0), at(-w, radius, 0)), (at(w * .95, radius * 1.06, height * .55), at(-w * .95, radius * 1.06, height * .55)), at(0, radius * 1.12, height)
        c, d = at(0, radius * 1.05, 0), at(0, radius * 1.13, height * .55)
        for f in ((low[0], c, d, mid[0]), (c, low[1], mid[1], d), (mid[0], d, tip), (d, mid[1], tip)): m.face(f, slot, True)
    return m


def chhatri(radius, height, columns=8, stone=0, gold=1, tile=None, steps=6):
    """A domed kiosk: slender columns, pointed arches, a sloping eave and an onion dome."""
    m = Mesh()
    tile = stone if tile is None else tile
    ch = height * .42
    m.join(lathe([(0, 0), (radius * 1.12, 0), (radius * 1.12, height * .03), (radius * 1.05, height * .045), (0, height * .045)], 32, stone))
    side = 2 * radius * sin(pi / columns)
    apothem = radius * cos(pi / columns)
    for (p, turn), (q, turn2) in zip(around(columns, radius, pi / columns), around(columns, apothem)):
        m.join(cylinder(radius * .075, ch, 8, slot=stone), (p[0], height * .045, p[2]))
        m.join(arch_panel(side * .72, ch * .92, side, ch, radius * .1, .35, steps, stone), (q[0], height * .045, q[2]), (0, turn2, 0))
    y = height * .045 + ch
    r = radius
    m.join(lathe([(0, y), (r * 1.02, y), (r * 1.42, y - height * .05), (r * 1.42, y - height * .032), (r * 1.04, y + height * .05), (r * 1.04, y + height * .09), (0, y + height * .09)], 32, stone))
    dome_y, dr = y + height * .09, r * .88
    m.join(lotus(dr * 1.02, height * .05, 16, stone), (0, dome_y, 0))
    m.join(onion(dr, (height * .29) / (dr * 1.9), 32, 2, 0, tile), (0, dome_y, 0))
    m.join(finial(height * .17, gold, sides=10), (0, dome_y + height * .28, 0))
    return m


def minaret(height, radius, balconies=2, stone=0, gold=1, band=None, tile=None, course=.5, sides=32, kiosk=True):
    """A tapering tower with stone courses, bracketed balconies and a domed kiosk on top."""
    m = Mesh()
    band = stone if band is None else band
    shaft = height * .78
    def r(y): return radius * (1 - .32 * y / shaft)
    m.join(lathe([(0, 0), (radius * 1.5, 0), (radius * 1.5, height * .025), (radius * 1.3, height * .035), (radius * 1.3, height * .05), (radius * 1.08, height * .062), (0, height * .062)], 8, stone, smooth=False))
    y, line = height * .05, []
    n = round((shaft - y) / course)
    d = (shaft - y) / n
    for i in range(n):
        a, b = y + i * d, y + (i + 1) * d
        line += [(r(a), a + d * .03), (r(b), b - d * .03), (r(b) - radius * .03, b)]
    m.join(lathe(line, sides, stone, crease=20))
    for k in range(balconies + 1):
        y = shaft * (k + 1) / (balconies + 1)
        q = r(y)
        h = radius * .9
        m.join(lathe([(q * .99, y - h), (q * 1.08, y - h * .8), (q * 1.12, y - h * .55), (q * 1.4, y - h * .2), (q * 1.62, y - h * .08), (q * 1.66, y), (0, y)], sides, band, crease=40))
        for p, turn in around(12, q * 1.18):
            m.join(prism([(0, -h * .5), (q * .42, -h * .06), (q * .42, 0), (0, 0)], q * .1, stone), (p[0], y - h * .06, p[2]), (0, turn - 90, 0))
        m.join(lathe([(q * 1.5, y + h * .5), (q * 1.64, y + h * .5), (q * 1.64, y + h * .62), (q * 1.5, y + h * .62), (q * 1.5, y + h * .5)], sides, gold, crease=30))
        m.join(lathe([(q * 1.54, y + h * .06), (q * 1.58, y + h * .06), (q * 1.58, y + h * .5)], sides, stone))
        m.join(lathe([(q * 1.52, y + h * .5), (q * 1.52, y + h * .06), (q * 1.54, y + h * .06)], sides, stone))
    if kiosk: m.join(chhatri(r(shaft) * 1.05, height * .24, 8, stone, gold, tile, 5), (0, shaft, 0))
    return m


# ---- Stone ---------------------------------------------------------------
def shell_block(width, height, depth, bevel=.03, slot=0, top=True):
    """The visible sides of a laid block: front (+Z), ends and top, with a cut edge. Base at Y = 0, back at Z = 0."""
    m = Mesh()
    w, h, d, b = width / 2, height, depth, bevel
    p = [m.point(q) for q in ((-w, 0, d - b), (-w + b, 0, d), (w - b, 0, d), (w, 0, d - b),
                              (-w, h - b, d - b), (-w + b, h - b, d), (w - b, h - b, d), (w, h - b, d - b),
                              (-w + b, h, d - b), (w - b, h, d - b), (-w + b, h, 0), (w - b, h, 0), (-w, 0, 0), (w, 0, 0), (-w, h - b, 0), (w, h - b, 0))]
    faces = [(1, 2, 6, 5), (0, 1, 5, 4), (2, 3, 7, 6), (5, 6, 9, 8), (4, 5, 8), (6, 7, 9), (12, 0, 4, 14), (3, 13, 15, 7)]
    if top: faces += [(8, 9, 11, 10), (14, 4, 8, 10), (7, 15, 11, 9)]
    for f in faces: m.face([p[i] for i in f], slot)
    return m


def pyramid_side(base, height, courses, block=1.0, tones=3, seed=1, worn=.05, stop=1.0):
    """One of four sides of a stepped pyramid of separate blocks, facing +Z. Turn copies by 90 degrees."""
    rng = random.Random(seed)
    m, h = Mesh(), height / courses
    step = base / 2 / courses
    for c in range(int(courses * stop)):
        half = base / 2 - c * step
        x = -half
        while x < half - .01:
            w = block * rng.uniform(.75, 1.35)
            if half - x - w < block * .5: w = half - x
            jut = rng.uniform(-worn, worn * .4)
            corner = x <= -half + .01 or x + w >= half - .01
            deep = min(step * 1.5 + jut, half)
            if rng.random() > .015 or corner:
                m.join(shell_block(w - .015, h * rng.uniform(.96, 1), deep, min(.05, h * .1)), (x + w / 2, c * h, half - step * 1.5), slot=rng.randrange(tones))
            x += w
    return m


def cliff(width, height, seed=1, nx=70, ny=40, lean=.18, deep=2.5, top=None, slot=0):
    """A layered sandstone face toward +Z with ledges, gullies and a broken top edge that runs back."""
    rows = []
    for j in range(ny + 1):
        v = j / ny
        row = []
        for i in range(nx + 1):
            x = width * (i / nx - .5)
            crest = height * (top(i / nx) if top else 1) * (1 + .16 * fbm(x * .16, seed * 3.1, 0, 4, seed))
            up = min(1, v / .84)
            y = crest * up
            gully = ridged(x * .13, y * .025, seed, 4, seed) * deep
            layer = y * .62 + .8 * noise(x * .07, seed, 0, seed)
            ledge = (layer - floor(layer))
            shelf = (floor(layer) + smoothstep(.55, 1, ledge)) / .62
            z = -lean * shelf * 1.1 + gully + .55 * fbm(x * .5, y * .35, seed, 4, seed) + .28 * noise(x * .2, floor(layer) * 1.7, seed)
            if v > .84:
                back = (v - .84) / .16
                z -= back * height * .7
                y += height * .10 * back * (1 + noise(x * .2, back * 3, seed)) - height * .02
            row.append((x, y, z))
        rows.append(row)
    m = Mesh()
    m.grid(rows, slot=slot)
    return m


# ---- Plants and fire -----------------------------------------------------
def light_tree(least=.035, **settings):
    """A kit tree without its thinnest twigs, which the leaves hide anyway."""
    m = tree(**settings)
    keep = [k or min(length(sub(m.points[a], m.points[b])) for a, b in zip(f, f[1:] + f[:1])) > least * .5 for f, k in zip(m.faces, m.slots)]
    m.faces, m.slots, m.smooth = ([v for v, k in zip(values, keep) if k] for values in (m.faces, m.slots, m.smooth))
    return m


def cypress(height=5.0, radius=.55, seed=1, leaves=4200, leaf=.17):
    """A tall garden cypress of upright sprays. Slots: 0 bark, 1 light leaves, 2 dark leaves."""
    rng = random.Random(seed)
    m = Mesh()
    m.join(cylinder(height * .016, height * .2, 8, height * .012))
    def r(t): return radius * (sin(pi * min(1, t * .9 + .1)) ** .7) * (1 - t * .55)
    def lump(a, t): return 1 + .22 * noise(cos(a) * 2.5, t * 11, sin(a) * 2.5, seed)
    rows = [[(q * cos(a), height * (.05 + .93 * t), q * sin(a)) for a in (tau * i / 16 for i in range(16)) for q in (r(t) * .8 * lump(a, t),)] for t in (j / 18 for j in range(19))]
    m.grid(rows, True, 2, True, flip=True)
    for _ in range(leaves):
        t, a = rng.random() ** 1.2, rng.uniform(0, tau)
        q = r(t) * rng.uniform(.74, .98) * lump(a, t)
        s, turn, tilt = leaf * rng.uniform(.5, 1.5), a + rng.uniform(-1, 1), rng.uniform(.15, .75)
        p = (q * cos(a), height * (.04 + .93 * t), q * sin(a))
        side = (-sin(a + turn) * s * .13, 0, cos(a + turn) * s * .13)
        tip = add(p, (cos(turn) * s * tilt, s, sin(turn) * s * tilt))
        m.face([m.point(v) for v in (add(p, side), tip, sub(p, side))], 1 if rng.random() < .45 else 2)
    return m


def flame(height=.5, seed=1, tongues=7, slot=0):
    """Curling flame tongues round a middle one, base at Y = 0."""
    rng = random.Random(seed)
    m = Mesh()
    for k in range(tongues):
        a = k * 2.4
        reach = 0 if k == 0 else height * .2
        h = height * (1 if k == 0 else rng.uniform(.4, .75))
        phase = rng.uniform(0, tau)
        path = [(reach * cos(a) * (1 - .5 * t) + h * .10 * sin(t * 5 + phase) * t, h * t, reach * sin(a) * (1 - .5 * t) + h * .10 * cos(t * 4 + phase) * t) for t in (i / 10 for i in range(11))]
        m.join(tube(path, [max(.002, h * .19 * (sin(pi * min(1, t * .8 + .2)) ** 1.4) * (1 - t * .6)) for t in (i / 10 for i in range(11))], 6, slot))
    return m


def brazier(height=1.6, bowl=.36, metal=0, coal=1, fire=2, seed=1):
    """A bronze fire bowl on three curved legs. Slots by argument."""
    m = Mesh()
    b, y = bowl, height - bowl * .7
    m.join(lathe(spline([(0, y - b * .28), (b * .35, y - b * .24), (b * .75, y), (b, y + b * .45)], 4) + [(b * 1.1, y + b * .5), (b * 1.1, y + b * .58), (b * .93, y + b * .58), (b * .85, y + b * .35), (0, y + b * .3)], 32, metal, crease=50))
    for k in range(3):
        a = tau * k / 3 + .4
        path = [((r * cos(a)), h, r * sin(a)) for r, h in spline([(b * .7, y + b * .05), (b * .45, height * .45), (b * .55, height * .18), (b * 1.0, .03)], 5)]
        m.join(tube(path, b * .06, 8, metal)).join(sphere(b * .11, 10, 6, metal), path[-1])
    m.join(torus(b * .5, b * .035, 28, 6, metal), (0, height * .42, 0))
    m.join(rock(b * .8, seed, 7, .9, .28, coal), (0, y + b * .42, 0))
    m.join(flame(b * 2.0, seed, 6, fire), (0, y + b * .5, 0))
    return m


def paved(width, depth, stone=1.0, seed=1, tones=3, gap=.02, bevel=.012, keep=None):
    """Flat paving that stores only the visible top of each stone. Its top is near Y = 0."""
    rng = random.Random(seed)
    m = Mesh()
    rows = max(1, round(depth / stone))
    d = depth / rows
    for r in range(rows):
        x, z = -width / 2, -depth / 2 + (r + .5) * d
        first = True
        while x < width / 2 - 1e-6:
            w = stone * rng.uniform(.8, 1.5) * (.5 + rng.random() * .5 if first else 1)
            first = False
            if width / 2 - x - w < stone * .4: w = width / 2 - x
            if not keep or keep(x + w / 2, z):
                a, b, t = w / 2 - gap / 2, d / 2 - gap / 2, rng.randrange(tones)
                lift, tx, tz = rng.uniform(-.004, .004), rng.uniform(-.003, .003), rng.uniform(-.003, .003)
                low = [m.point((x + w / 2 + u * a, -.05, z + v * b)) for u, v in ((-1, 1), (1, 1), (1, -1), (-1, -1))]
                rim = [m.point((x + w / 2 + u * a, lift - bevel, z + v * b)) for u, v in ((-1, 1), (1, 1), (1, -1), (-1, -1))]
                top = [m.point((x + w / 2 + u * (a - bevel), lift + u * tx + v * tz, z + v * (b - bevel))) for u, v in ((-1, 1), (1, 1), (1, -1), (-1, -1))]
                m.face(top, t)
                for i in range(4):
                    j = (i + 1) % 4
                    m.face((rim[i], rim[j], top[j], top[i]), t)
                    m.face((low[i], low[j], rim[j], rim[i]), t)
            x += w
    return m


def stairs(width, steps, rise, run, slot=0, bevel=.02, cheek=0.0):
    """Steps that climb toward -Z from Z = 0, with optional side walls."""
    m = Mesh()
    for i in range(steps):
        m.join(shell_block(width, rise, run * 1.6, bevel, slot), (0, i * rise, -(i + 1) * run - run * .6))
    if cheek:
        for x in (-1, 1):
            m.join(prism([(0, 0), (run * steps, 0), (run * steps, rise * steps + rise), (run * .3, rise * 1.4), (0, rise * 1.2)], cheek, slot), (x * (width + cheek) / 2, 0, 0), (0, 90, 0))
    return m


# ---- Egypt ---------------------------------------------------------------
def stroke(path, width, depth, slot=0, closed=False):
    """A flat raised line on a wall that faces +Z."""
    w = width / 2
    return moulding(path, [(w, 0), (w, depth), (-w, depth), (-w, 0)], slot, closed)


def _oval(x, y, rx, ry, a=0.0, b=360.0, n=14):
    closed = b - a >= 360
    return [(x + rx * cos((a + (b - a) * i / n) * pi / 180), y + ry * sin((a + (b - a) * i / n) * pi / 180)) for i in range(n if closed else n + 1)]


def glyph(kind, size=.3, depth=.012, slot=0):
    """One of twelve hieroglyphs as low relief, standing on Y = 0 and facing +Z."""
    m, w = Mesh(), .085
    def line(path, closed=False, width=w): m.join(stroke([(x * size, y * size) for x, y in path], width * size, depth, slot, closed))
    def shape(points): m.join(prism([(x * size, y * size) for x, y in points], depth * 2, slot))
    kind %= 12
    if kind == 0:
        line(_oval(0, .72, .15, .24), True); line([(0, 0), (0, .48)], width=.11); line([(-.28, .44), (.28, .44)], width=.11)
    elif kind == 1:
        line([(-.42, .5), (-.2, .66), (.05, .68), (.3, .56), (.42, .46), (.2, .38), (-.05, .34), (-.25, .38)], True)
        shape(_oval(0, .51, .1, .12, n=10)); line([(-.42, .8), (-.1, .87), (.4, .74)]); line([(-.02, .34), (-.05, .1)]); line([(.12, .36), (.3, .14), (.42, .2)])
    elif kind == 2:
        for y in (.22, .48, .74): line([(-.45 + .15 * i, y + (.07 if i % 2 else -.07)) for i in range(7)])
    elif kind == 3:
        shape([(-.06, 0), (.06, 0), (.08, .3), (.2, .5), (.22, .8), (.1, 1), (-.08, .92), (-.12, .6), (-.08, .3)])
    elif kind == 4:
        line(_oval(0, .5, .32, .32, n=18), True); shape(_oval(0, .5, .12, .12, n=10))
    elif kind == 5:
        shape([(-.45, .16), (-.12, .36), (.1, .62), (.12, .82), (.24, .92), (.42, .78), (.28, .76), (.3, .56), (.2, .36), (.02, .22), (.02, .04), (.16, 0), (-.1, 0), (-.06, .2), (-.2, .2)][::-1])
    elif kind == 6:
        line([(-.36, .3), (-.36, .75), (.36, .75), (.36, .25), (.12, .25)], width=.1)
    elif kind == 7:
        shape(_oval(0, .45, .2, .3, n=12)); shape(_oval(0, .82, .12, .1, n=10))
        for s in (-1, 1):
            line([(s * .18, .6), (s * .36, .74), (s * .34, .92)], width=.06); line([(s * .2, .42), (s * .42, .4)], width=.06); line([(s * .17, .26), (s * .34, .08)], width=.06)
    elif kind == 8:
        line([(-.45 + .9 * i / 14, .34 + .1 * sin(i * .9)) for i in range(12)] + [(.36, .62), (.46, .66)], width=.09)
    elif kind == 9:
        shape([(-.42, .62), *[(x, y) for x, y in _oval(0, .62, .42, .38, 180, 360, 10)][1:]])
    elif kind == 10:
        line([(0, 0), (0, .95)], width=.07); shape([(.04, .3), (.22, .5), (.26, .8), (.04, .95)])
    else:
        shape([(-.4, .3), *_oval(0, .3, .4, .4, 0, 180, 10)])
    return m


def glyph_column(height, size=.3, seed=1, slot=0, depth=.012, gap=1.25):
    """Hieroglyphs stacked in a column on Y = 0."""
    rng, m, y, last = random.Random(seed), Mesh(), 0.0, -1
    while y + size < height:
        kind = rng.choice([k for k in range(12) if k != last])
        m.join(glyph(kind, size, depth, slot), (0, y, 0))
        last, y = kind, y + size * gap
    return m


def obelisk(height=8.0, base=1.2, stone=0, gold=1, seed=1):
    """A monolith with a gilded tip and inlaid signs on every face, on a stepped foot."""
    m, foot = Mesh(), height * .11
    m.join(box(base * 1.9, foot * .35, base * 1.9, .04, 2, stone)).join(box(base * 1.6, foot * .65, base * 1.6, .05, 2, stone), (0, foot * .35, 0))
    shaft, taper = height * .81, .66
    m.join(box(base, shaft, base, .03, 2, stone).bend(lambda x, y, z: (x * lerp(1, taper, y / shaft), y, z * lerp(1, taper, y / shaft))), (0, foot, 0))
    top = base * taper
    m.join(lathe([(top * .73, 0), (0, height * .08)], 4, gold, smooth=False), (0, foot + shaft, 0), (0, 45, 0))
    m.join(box(top * 1.03, .05, top * 1.03, .01, 1, gold), (0, foot + shaft - .045, 0))
    size = base * .36
    lean = atan2(base * (1 - taper) / 2, shaft) * 180 / pi
    for k in range(4):
        col = glyph_column(shaft * .93, size, seed + k, gold).bend(lambda x, y, z: (x * lerp(1, taper, y / shaft), y, z))
        for x in (-1, 1): col.join(stroke([(x * base * .30, 0), (x * base * .30 * taper, shaft * .97)], .025, .008, gold))
        side = Mesh().join(col, (0, shaft * .02, 0), (-lean, 0, 0))
        m.join(Mesh().join(side, (0, foot, base / 2 + .001)), rot=(0, 90 * k, 0))
    return m


def lotus_column(height, radius, stone=0, blue=1, red=2, gold=3):
    """An Egyptian bundle column with painted bands and an open flower capital."""
    m, r = Mesh(), radius
    m.join(lathe([(0, 0), (r * 1.5, 0), (r * 1.55, r * .1), (r * 1.5, r * .4), (0, r * .4)], 28, stone, crease=50))
    y0, y1 = r * .4, height - r * 2.7
    line = [(r * k, lerp(y0, y1, t)) for k, t in ((.86, 0), (.98, .05), (1.0, .15), (.97, .45), (.90, .8), (.84, 1))]
    m.join(lathe(spline(line, 2), 48, stone, crease=180).bend(lambda x, y, z: (x * (.93 + .1 * abs(cos(4 * atan2(z, x))) ** .6), y, z * (.93 + .1 * abs(cos(4 * atan2(z, x))) ** .6))))
    for i, tone in enumerate((blue, gold, red, gold, blue)):
        y = y1 - r * .75 + i * r * .15
        m.join(lathe([(r * .82, y), (r * .93, y + .01), (r * .93, y + r * .13), (r * .82, y + r * .14)], 28, tone, crease=30))
    bell = spline([(.84, 0), (.88, .5), (1.05, 1.1), (1.5, 1.65), (1.72, 1.8)], 2)
    m.join(lathe([(a * r, y1 + b * r) for a, b in bell] + [(r * 1.72, y1 + r * 1.9), (0, y1 + r * 1.95)], 32, stone, crease=60))
    def on(b):
        for (a0, b0), (a1, b1) in zip(bell, bell[1:]):
            if b <= b1: return lerp(a0, a1, clamp((b - b0) / (b1 - b0)))
        return bell[-1][0]
    for i in range(16):
        a, tall = tau * i / 16, 1.68 if i % 2 else 1.25
        rows = []
        for j in range(6):
            t = j / 5
            q, w = r * (on(t * tall) + .025), (pi / 16) * .86 * (1 - t ** 3) + .004
            rows.append([(q * cos(a - s * w), y1 + r * t * tall, q * sin(a - s * w)) for s in (-1, 1)])
        m.grid(rows, slot=blue if i % 2 else red, smooth=True)
    return m.join(box(r * 2.0, r * .75, r * 2.0, r * .06, 1, stone), (0, y1 + r * 1.95, 0))


def cavetto(width, height, depth, stone=0, colours=(1, 2), feathers=0):
    """The flared Egyptian cornice above a round moulding. Front is +Z, centred on X, base at Y = 0."""
    m, r = Mesh(), height * .11
    m.join(tube([(-width / 2, r, depth / 2), (width / 2, r, depth / 2)], r * 1.2, 10, stone))
    curve = [(height * .42 * (1 - cos(pi / 2 * i / 5)), r * 2 + (height * .72 - r * 2) * i / 5) for i in range(6)]
    n = feathers or max(4, round(width / (height * .22)))
    for i in range(n):
        x0, x1 = -width / 2 + width * i / n, -width / 2 + width * (i + .9) / n
        m.grid([[(x0, y, depth / 2 + z), (x1, y, depth / 2 + z)] for z, y in curve], slot=(stone, colours[0], stone, colours[1])[i % 4])
    out = height * .42
    m.join(box(width + out * .4, height * .28, depth + out * 2 + .04, .02, 1, stone), (0, height * .72, 0))
    return m.join(box(width - .01, height * .74, depth - .02, slot=stone))


def pylon(width, height, depth, courses=9, block=.9, seed=1, tones=3, batter=.14):
    """A sloping temple tower of separate blocks. Slots: stone tones, then the two cornice colours."""
    rng, m, h = random.Random(seed), Mesh(), height / courses
    for turn, w, d in ((0, width, depth), (90, depth, width), (180, width, depth), (270, depth, width)):
        side = Mesh()
        for c in range(courses):
            x = -w / 2
            while x < w / 2 - .01:
                b = block * rng.uniform(.7, 1.3)
                if w / 2 - x - b < block * .5: b = w / 2 - x
                side.join(shell_block(b - .012, h - .008, .3 + rng.uniform(-.012, .012), .022, top=c == courses - 1), (x + b / 2, c * h, d / 2 - .3), slot=rng.randrange(tones))
                x += b
        m.join(side, rot=(0, turn, 0))
    m.bend(lambda x, y, z: (x * (1 - batter * y / height), y, z * (1 - batter * y / height)))
    k = 1 - batter
    return m.join(cavetto(width * k, height * .15, depth * k, 0, (tones, tones + 1)), (0, height, 0))


def lily_pad(radius, flower=True, seed=1):
    """Floating pads with one water lily. Slots: 0 pad, 1 petal, 2 centre."""
    rng, m = random.Random(seed), Mesh()
    for x, z, r, a in ((0, 0, 1, 0), (1.5, .5, .7, 2), (-.9, 1.3, .8, 4), (.5, -1.5, .6, 1)):
        c = m.point((x * radius, .012, z * radius))
        rim = [m.point((x * radius + r * radius * cos(-t), .02 + .008 * sin(3 * t), z * radius + r * radius * sin(-t))) for t in (a + .15 + (tau - .3) * i / 18 for i in range(19))]
        for i in range(18): m.face((c, rim[i], rim[i + 1]), 0, True)
    if flower:
        for ring, (n, out, up) in enumerate(((9, .62, .22), (8, .46, .42), (6, .26, .5))):
            for i in range(n):
                t = tau * (i + ring * .5) / n
                d, s = (cos(t), sin(t)), (-sin(t), cos(t))
                q = lambda f, w, y: m.point((radius * (d[0] * out * f + s[0] * w) + .45 * radius, .03 + radius * y, radius * (d[1] * out * f + s[1] * w) - .5 * radius))
                a, b, c, e = q(.1, 0, 0), q(.6, .11, up * .55), q(1, 0, up), q(.6, -.11, up * .55)
                m.face((a, b, c, e), 1, True)
        m.join(sphere(radius * .1, 8, 5, 2), (.45 * radius, .03 + radius * .2, -.5 * radius))
    return m


def reeds(radius=.5, height=1.5, count=40, seed=1):
    """Papyrus with tufted heads. Slots: 0 stem, 1 tuft."""
    rng, m = random.Random(seed), Mesh()
    for _ in range(count):
        a, q, h = rng.uniform(0, tau), radius * rng.random() ** .5, height * rng.uniform(.6, 1.1)
        lean = rng.uniform(.05, .3) * h * .6
        x, z = q * cos(a), q * sin(a)
        path = [(x + cos(a) * lean * t * t, h * t, z + sin(a) * lean * t * t) for t in (0, .35, .7, 1)]
        m.join(tube(path, [.012, .011, .009, .006], 3, 0, caps=False))
        top = path[-1]
        for k in range(11):
            b, up = tau * k / 11 + a, rng.uniform(.2, 1.1)
            s = height * .14
            tip = add(top, (cos(b) * s, s * (up - .35), sin(b) * s))
            mid = add(top, (cos(b) * s * .55, s * up * .75, sin(b) * s * .55))
            w = (-sin(b) * .006, 0, cos(b) * .006)
            m.face([m.point(p) for p in (top, sub(mid, w), tip, add(mid, w))], 1, True)
    return m


def jar(height=.7, slot=0, band=None):
    """A clay storage jar with two handles."""
    h = height
    line = spline([(.07 * h, 0), (.2 * h, .14 * h), (.3 * h, .42 * h), (.27 * h, .65 * h), (.13 * h, .79 * h), (.10 * h, .9 * h), (.14 * h, .98 * h)], 3)
    m = lathe([(0, 0)] + line + [(.15 * h, h), (.12 * h, h), (.08 * h, .9 * h), (0, .85 * h)], 24, slot, crease=60)
    for s in (-1, 1): m.join(tube([(s * x * h, y * h, 0) for x, y in spline([(.1, .93), (.24, .92), (.29, .8), (.26, .66)], 3)], .018 * h, 6, slot))
    if band is not None:
        m.join(lathe([(.293 * h, .36 * h), (.306 * h, .4 * h), (.306 * h, .46 * h), (.293 * h, .5 * h)], 24, band))
    return m


# ---- Classical and desert ------------------------------------------------
def leaf_column(height, radius, sides=28, slot=0):
    """A smooth column with a turned base and a capital of two leaf rings."""
    m, r = Mesh(), radius
    m.join(box(r * 2.7, r * .35, r * 2.7, r * .05, 1, slot))
    base = [(0, r * .35), (r * 1.25, r * .35)] + [(r * (1.25 + .1 * sin(pi * i / 5)), r * (.35 + .28 * i / 5)) for i in range(1, 6)] + [(r * 1.08, r * .7), (r * 1.08, r * .8)] + [(r * (1.08 + .08 * sin(pi * i / 4)), r * (.8 + .18 * i / 4)) for i in range(1, 5)] + [(r, r * 1.05)]
    top = height - r * 2.5
    shaft = [(r * (1 - .14 * t ** 1.7), lerp(r * 1.05, top, t)) for t in (i / 8 for i in range(9))]
    m.join(lathe(base + shaft[1:] + [(r * .95, top + r * .04), (r * .95, top + r * .14), (r * .84, top + r * .18), (r * .86, top + r * 1.2), (r * 1.15, top + r * 2.0), (0, top + r * 2.0)], sides, slot, crease=40))
    for ring, (tall, out) in enumerate(((1.0, 1.0), (1.75, 1.12))):
        for i in range(8):
            a = tau * (i + ring * .5) / 8
            rows = []
            for t in (0, .35, .7, .9, 1.0):
                q = r * (.9 + .12 * t + (.42 * out * max(0, t - .55) ** 1.1))
                y, w = top + r * .16 + r * tall * (t if t < .95 else .86), .34 * (1 - t ** 3 * .75)
                rows.append([(q * k * cos(a - s * w), y, q * k * sin(a - s * w)) for s, k in ((-1, .97), (0, 1.05), (1, .97))])
            m.grid(rows, slot=slot)
    for i in range(4):
        a = pi / 4 + i * pi / 2
        m.join(tube([(r * k * cos(a), top + r * y, r * k * sin(a)) for k, y in ((1.0, 1.3), (1.25, 1.8), (1.55, 1.95), (1.62, 1.75), (1.48, 1.68))], [r * .06, r * .1, r * .12, r * .1, r * .06], 6, slot))
    return m.join(box(r * 2.75, r * .3, r * 2.75, r * .05, 1, slot), (0, top + r * 2.0, 0)).join(box(r * 2.3, r * .2, r * 2.3, slot=slot), (0, top + r * 2.3, 0))


def entablature(length, height, depth, slot=0, dentil=0.0):
    """A moulded beam along X: two fasciae, a frieze, dentils and a cornice. Front is +Z, base at Y = 0."""
    h, d = height, depth / 2
    line = [(d, 0), (d, h * .16), (d + h * .05, h * .17), (d + h * .05, h * .34), (d + h * .12, h * .38), (d + h * .12, h * .43), (d, h * .44), (d, h * .66),
            (d + h * .08, h * .70), (d + h * .08, h * .80), (d + h * .34, h * .82), (d + h * .36, h * .92), (d + h * .44, h), (-d, h), (-d, 0)]
    m = Mesh()
    for (za, ya), (zb, yb) in zip(line, line[1:] + line[:1]):
        xa, xb = length / 2 + max(0, za - d), length / 2 + max(0, zb - d)
        m.face([m.point(p) for p in ((-xa, ya, za), (xa, ya, za), (xb, yb, zb), (-xb, yb, zb))], slot)
    for s in (-1, 1):
        ids = [m.point((s * (length / 2 + max(0, z - d)), y, z)) for z, y in line]
        for a, b, c in triangles([(z, y) for z, y in line]): m.face((ids[c], ids[b], ids[a]) if s > 0 else (ids[a], ids[b], ids[c]), slot)
    step = dentil or h * .16
    for i in range(int(length / step)):
        m.join(box(step * .55, h * .1, h * .13, slot=slot), (-length / 2 + (i + .5) * step, h * .70, d + h * .14))
    return m


def pediment(width, height, depth, slot=0, half=0):
    """A triangular gable with a raised rim. half -1 or 1 keeps only the outer slope on that side."""
    m, t = Mesh(), height * .2
    if half:
        w = width
        flip = lambda pts: pts if half > 0 else [(-x, y) for x, y in reversed(pts)]
        m.join(prism(flip([(0, 0), (w, 0), (0, height)]), depth, slot)).join(prism(flip([(0, height - t * 1.2), (w + t * .6, -t * .1), (w + t, t * .55), (0, height + t * .4)]), depth + t * 1.6, slot), (0, 0, t * .3))
        return m
    w = width / 2
    m.join(prism([(-w, 0), (w, 0), (0, height)], depth, slot))
    rim = [(w, 0), (w + t, t * .55), (0, height + t * .45), (-w - t, t * .55), (-w, 0), (0, height - t)]
    return m.join(prism(rim, depth + t * 1.6, slot), (0, 0, t * .3))


def urn(height, slot=0):
    h = height
    return lathe([(0, 0)] + spline([(.16 * h, 0), (.17 * h, .06 * h), (.07 * h, .14 * h), (.1 * h, .2 * h), (.3 * h, .42 * h), (.32 * h, .56 * h), (.22 * h, .66 * h), (.12 * h, .72 * h), (.18 * h, .78 * h), (.12 * h, .86 * h), (.04 * h, .93 * h), (0, h)], 2), 24, slot, crease=70)


def rug(width, depth, slot=0, fringe=1, seed=1):
    """A woven rug with soft waves and fringed ends."""
    rng = random.Random(seed)
    m, y = Mesh(), lambda x, z: .02 + .008 * noise(x * 2.2, z * 2.2, 0, seed)
    m.grid([[(width * (i / 12 - .5), y(width * (i / 12 - .5), depth * (.5 - j / 16)), depth * (.5 - j / 16)) for i in range(13)] for j in range(17)], slot=slot)
    for s in (-1, 1):
        for i in range(int(width / .035)):
            x = -width / 2 + (i + .5) * .035
            tip = (x + rng.uniform(-.015, .015), .006, s * (depth / 2 + rng.uniform(.06, .1)))
            c = [m.point(p) for p in ((x - .009, .018, s * depth / 2), (x + .009, .018, s * depth / 2), tip)]
            m.face(c if s > 0 else c[::-1], fringe)
    return m


def tent(width=4.4, depth=3.4, eave=1.75, peak=3.1, cloth=0, trim=1, pole=2, cord=3, inside=4):
    """A caravan pavilion: a swept cloth roof with a cut valance, draped walls on three sides, turned poles, ropes and pegs. Open toward +Z."""
    m, w, d = Mesh(), width / 2, depth / 2
    def roof(u, v):
        t = max(abs(u), abs(v))
        sag = .16 * (1 - (min(abs(u), abs(v)) / t) ** 2 if t > 1e-6 else 0) * t ** 3
        return (u * w, eave + (peak - eave) * (1 - t) ** 1.45 - sag, -v * d)
    n = 28
    rows = [[roof(2 * i / n - 1, 2 * j / n - 1) for i in range(n + 1)] for j in range(n + 1)]
    first = len(m.faces)
    m.grid(rows)
    for k in range(first, len(m.faces)):
        i, j = (k - first) % n, (k - first) // n
        r = max(abs(i + .5 - n / 2), abs(j + .5 - n / 2)) / (n / 2)
        m.slots[k] = trim if .82 < r < .9 or r < .1 else cloth
    edge = [roof(2 * i / n - 1, -1) for i in range(n)] + [roof(1, 2 * i / n - 1) for i in range(n)] + [roof(1 - 2 * i / n, 1) for i in range(n)] + [roof(-1, 1 - 2 * i / n) for i in range(n)]
    N = len(edge)
    for i in range(N):
        a, b = edge[i], edge[(i + 1) % N]
        c = mix(a, b, .5)
        ids = [m.point(p) for p in (add(a, (0, -.13, 0)), add(c, (0, -.26, 0)), add(b, (0, -.13, 0)), b, a)]
        m.face(ids, trim if i % 2 else cloth)
    m.join(tube(edge, .018, 5, trim, closed=True))
    def drape(a, b, lift):
        rows = []
        for j in range(7):
            t, row = j / 6, []
            for i in range(41):
                p = mix(a, b, i / 40)
                nrm = unit((b[2] - a[2], 0, a[0] - b[0]))
                row.append((p[0] + nrm[0] * .055 * sin(i * 1.25) * (1 - .6 * t), .02 + (eave - .02 - lift(i / 40)) * t, p[2] + nrm[2] * .055 * sin(i * 1.25) * (1 - .6 * t)))
            rows.append(row)
        m.grid(rows, slot=inside)
    sag = lambda t: .16 * (1 - (2 * t - 1) ** 2)
    drape((-w * .98, 0, -d * .98), (w * .98, 0, -d * .98), sag)
    drape((-w * .98, 0, d * .5), (-w * .98, 0, -d * .98), lambda t: .1)
    drape((w * .98, 0, -d * .98), (w * .98, 0, d * .5), lambda t: .1)
    for x in (-1, 1):
        for z in (-1, 1):
            c = (x * w, 0, z * d)
            m.join(lathe([(0, 0), (.035, 0), (.035, eave * .3), (.05, eave * .32), (.035, eave * .34), (.032, eave * 1.0), (.05, eave * 1.03), (.02, eave * 1.1), (0, eave * 1.18)], 12, pole), c)
            peg = (x * (w + 1.0), .1, z * (d + .75))
            m.join(tube([(c[0], eave, c[2]), mix((c[0], eave - .1, c[2]), peg, .5), peg], .012, 5, cord))
            m.join(cylinder(.022, .3, 8, .016, slot=pole), (peg[0], -.1, peg[2]), (z * 18, 0, -x * 18))
    m.join(cylinder(.045, peak - .02, 14, .04, slot=pole))
    return m.join(finial(.4, pole, sides=10), (0, peak - .04, 0))


def camel(slot=0, saddle=1, cord=2, dark=3):
    """A standing dromedary with saddle bags, about 2 m at the hump, facing +Z."""
    m = Mesh()
    def limb(points, squash=1.0, sides=16, s=slot):
        path, radii = [p[:3] for p in points], [p[3] for p in points]
        fine = [spline([(p[a], p[b]) for p in points], 3) for a, b in ((0, 1), (2, 3))]
        path = [(a[0], a[1], b[0]) for a, b in zip(*fine)]
        part = tube([(x / squash, y, z) for x, y, z in path], [max(.004, b[1]) for b in fine[1]], sides, s)
        m.join(part, scale=(squash, 1, 1))
    limb([(0, 1.30, -.78, .02), (0, 1.32, -.72, .20), (0, 1.34, -.45, .34), (0, 1.33, 0, .40), (0, 1.30, .35, .36), (0, 1.32, .6, .24), (0, 1.36, .74, .10)], .78, 24)
    limb([(0, 1.45, -.46, .10), (0, 1.66, -.26, .20), (0, 1.80, -.05, .22), (0, 1.66, .16, .20), (0, 1.45, .36, .10)], .7, 20)
    limb([(0, 1.36, .56, .22), (0, 1.24, .82, .17), (0, 1.30, 1.06, .125), (0, 1.60, 1.2, .10), (0, 1.94, 1.24, .095), (0, 2.10, 1.28, .10)], .85)
    limb([(0, 2.06, 1.18, .06), (0, 2.14, 1.26, .125), (0, 2.10, 1.42, .105), (0, 2.02, 1.58, .075), (0, 1.99, 1.68, .07), (0, 1.98, 1.72, .03)], .85)
    limb([(0, 1.42, -.76, .035), (0, 1.2, -.86, .025), (0, .92, -.86, .02), (0, .78, -.84, .045), (0, .68, -.83, .008)], 1, 8)
    for x in (-1, 1):
        limb([(x * .15, 1.3, .48, .15), (x * .17, .98, .50, .095), (x * .17, .72, .53, .07), (x * .17, .40, .51, .042), (x * .17, .12, .50, .04), (x * .17, .05, .53, .08), (x * .17, .0, .54, .085)], 1, 10)
        limb([(x * .15, 1.3, -.52, .20), (x * .17, .98, -.56, .12), (x * .17, .70, -.66, .07), (x * .17, .40, -.60, .042), (x * .17, .12, -.56, .04), (x * .17, .05, -.53, .08), (x * .17, .0, -.52, .085)], 1, 10)
        m.join(prism([(-.035, 0), (.035, 0), (.03, .08), (0, .13), (-.03, .08)], .02, slot), (x * .09, 2.2, 1.2), (0, 0, -x * 35))
        m.join(sphere(.018, 8, 5, dark), (x * .088, 2.14, 1.37))
        m.join(box(.16, .52, .62, .07, 2, saddle), (x * .42, 1.02, -.02), (0, 0, x * 6))
        for z in (-.2, .16): m.join(box(.17, .04, .05, .01, 1, cord), (x * .425, 1.3, z))
    cover = Mesh()
    rows = [[(.40 * sin(a) * 1.02, 1.36 + .52 * cos(a) * (1 - .35 * abs(z) / .42), -.05 + z) for z in (-.42 + .84 * i / 8 for i in range(9))] for a in (-1.75 + 3.5 * j / 14 for j in range(15))]
    m.grid(rows, slot=saddle, flip=True)
    m.join(tube([(x, y, z) for x, y, z in ((-.09, 2.0, 1.6), (-.11, 2.05, 1.4), (-.1, 1.7, 1.0), (-.2, 1.65, .5), (0, 1.7, .3))], .01, 5, cord))
    return m.join(torus(.082, .01, 16, 5, cord), (0, 2.02, 1.55), (75, 0, 0))


# ---- Balloons ------------------------------------------------------------
ENVELOPE = [(.17, 0), (.31, .30), (.60, .78), (.86, 1.27), (.99, 1.74), (.98, 2.12), (.82, 2.50), (.52, 2.78), (.20, 2.92), (.0, 2.95)]


def envelope(radius, gores=24, rows=22, pattern=None):
    """A balloon envelope whose gores bulge between their seams. Its mouth is at Y = 0.
    pattern(gore, height 0 to 1) picks the colour slot."""
    m, line, sides = Mesh(), spline(ENVELOPE, 8), 4
    total = len(line) - 1
    rings = []
    for j in range(rows + 1):
        r, y = line[round(total * j / rows)] if j < rows else (.012, ENVELOPE[-1][1])
        ring = []
        for i in range(gores * sides):
            a, s = tau * i / (gores * sides), (i % sides) / sides
            k = 1 + .045 * sin(pi * s) * smoothstep(.0, .3, y)
            ring.append((radius * r * k * cos(a), radius * y, -radius * r * k * sin(a)))
        rings.append(ring)
    m.grid(rings, True)
    for f in range(len(m.faces)):
        j, i = divmod(f, gores * sides)
        m.slots[f] = pattern(i // sides, (j + .5) / rows) if pattern else 0
    return m.join(lathe([(.0, 2.945), (.13, 2.90), (.14, 2.93), (.03, 2.985), (0, 2.985)], 24, 3), scale=radius)


def gondola(radius):
    """Everything that hangs under an envelope: skirt, ropes, burners, wicker basket and three passengers.
    The envelope mouth is at Y = 0. Slots: 0 wicker, 1 leather, 2 metal, 3 flame, 4 rope, 5 skirt, 6 skin, 7 and 8 clothes."""
    m, r = Mesh(), radius
    w, h, floor_ = r * .40, r * .27, -r * .82
    m.join(lathe([(.165 * r, .02 * r), (.15 * r, -.1 * r), (.17 * r, -.2 * r)], 24, 5)).join(lathe([(.166 * r, -.2 * r), (.146 * r, -.1 * r), (.161 * r, .02 * r)], 24, 5).bend(lambda x, y, z: (x * .98, y, z * .98)))
    m.join(box(w, h, w * .8, r * .035, 3, 0), (0, floor_, 0)).join(box(w * 1.06, h * .13, w * .86, r * .02, 2, 1), (0, floor_, 0))
    rim = [(x * w * .5, floor_ + h, z * w * .4) for x, z in ((1, 1), (-1, 1), (-1, -1), (1, -1))]
    path = [mix(rim[i], rim[(i + 1) % 4], t) for i in range(4) for t in (.08, .3, .7, .92)]
    m.join(tube(path, r * .02, 8, 1, closed=True))
    burner = floor_ + h + r * .27
    for x in (-1, 1):
        for z in (-1, 1):
            foot, head = (x * w * .46, floor_ + h * .4, z * w * .36), (x * w * .32, burner, z * w * .24)
            m.join(tube([foot, head], r * .011, 6, 1))
            for q in (.55, 1): m.join(tube([head, (x * .160 * r * q, 0, z * .160 * r * (1.54 - q))], r * .0035, 4, 4))
    m.join(tube([(x * w * .32, burner, z * w * .24) for x, z in ((1, 1), (-1, 1), (-1, -1), (1, -1))], r * .01, 6, 2, closed=True))
    for x in (-1, 1):
        m.join(cylinder(r * .03, r * .09, 12, slot=2), (x * r * .045, burner - r * .04, 0)).join(torus(r * .036, r * .006, 16, 5, 2), (x * r * .045, burner + r * .03, 0))
        m.join(flame(r * .30, 3 + x, 4, 3), (x * r * .045, burner + r * .05, 0), scale=(.55, 1, .55))
    for x, z, tall, coat in ((-.28, .16, 1.0, 7), (.05, .2, .92, 8), (.28, -.05, 1.05, 7)):
        b = r * .115 * tall
        body = lathe(spline([(b * .7, 0), (b * .72, b * 1.0), (b * .85, b * 1.9), (b * .55, b * 2.25), (b * .2, b * 2.35)], 2) + [(0, b * 2.4)], 12, coat, crease=180).bend(lambda x, y, z: (x, y, z * .65))
        at = (x * w, floor_ + h * .45, z * w)
        m.join(body, at, (0, 0, 0)).join(sphere(b * .38, 12, 8, 6), (at[0], at[1] + b * 2.75, at[2]), scale=(.9, 1.1, 1)).join(sphere(b * .41, 12, 6, 1), (at[0], at[1] + b * 2.9, at[2] - b * .05), scale=(.95, .85, 1))
        for s in (-1, 1): m.join(tube([(at[0] + s * b * .75, at[1] + b * 2.0, at[2]), (at[0] + s * b * 1.05, at[1] + b * 1.35, at[2] + b * .3), (at[0] + s * b * .8, floor_ + h + r * .03, z * w + b * .6)], b * .17, 6, coat))
    for x in (-.35, .1, .4): m.join(tube([(x * w, floor_ + h * .9, w * .41), (x * w + r * .01, floor_ + h * .4, w * .425), (x * w + r * .04, floor_ + h * .75, w * .425)], r * .006, 4, 4))
    return m


def chimney(height, radius, seed=1, cap=True, sides=30, rings=20):
    """A fairy chimney: a fluted cone of soft rock under a harder cap. Slots: 0 cone, 1 cap, 2 and 3 darker and lighter beds."""
    m, h, r = Mesh(), height, radius
    def skin(a, t):
        q = r * ((1 - t) ** .8 * .82 + .20 + .25 * (1 - t) ** 6)
        return q * (1 + .16 * noise(cos(a) * 1.8, t * 1.4, sin(a) * 1.8, seed) - .24 * ridged(a * 1.9, t * .5, 0, 3, seed) + .05 * sin(t * 40 + seed))
    m.grid([[(skin(a, j / rings) * cos(a), h * j / rings, skin(a, j / rings) * sin(a)) for a in (tau * i / sides for i in range(sides))] for j in range(rings + 1)], True, flip=True)
    m.slots = [(0, 0, 3, 0, 2, 0, 0, 3, 3, 0, 2)[(f // sides + seed) % 11] for f in range(len(m.faces))]
    if cap:
        top = r * .20
        line = [(0, 0)] + [(top * k, h * y) for k, y in ((1.1, .0), (2.0, .02), (2.3, .06), (1.9, .12), (1.1, .175), (.4, .2))] + [(0, h * .2)]
        m.join(lathe(spline(line, 3), 40, 1, crease=180).bend(lambda x, y, z: (x * (1 + .3 * noise(x * 3 / r, y, z * 3 / r, seed)), y + .12 * x + .05 * h * noise(x * 4 / r, 0, z * 4 / r, seed), z * (1 + .3 * noise(z * 3 / r, y, x * 3 / r, seed + 1)))), (0, h * .96, 0))
    else:
        m.join(sphere(r * .22, 16, 8), (0, h, 0))
    return m


def cave_window(w=.5, h=.8, door=False):
    """An arched opening cut in rock. Slots: 0 rim, 1 dark inside, 2 wood."""
    m = arch_panel(w, h, w * 1.5, h * 1.25, .35, .15, 6, 0)
    m.join(arch_trim(w, h, w * .12, .06, .15, 6), (0, 0, .175)).join(slab(w, h, 1), (0, 0, -.1))
    if door:
        for i in range(4): m.join(box(w / 4 - .02, h * .86, .05, .01, 1, 2), (-w * .375 + i * w / 4, 0, -.05))
    else:
        m.join(box(.03, h, .03, slot=2), (0, 0, -.03)).join(box(w, .03, .03, slot=2), (0, h * .5, -.03))
    return m


def block_wall(width, height, depth, course=.3, block=.6, gap=.014, bevel=.025, seed=1, opening=None, tones=3, worn=.012):
    """A wall face of cut blocks toward +Z, standing on Y = 0 with its back at Z = 0. opening(x, y) leaves a block out."""
    rng, m = random.Random(seed), Mesh()
    rows = max(1, round(height / course))
    h = height / rows
    for r in range(rows):
        x, first = -width / 2, True
        while x < width / 2 - 1e-6:
            w = block * rng.uniform(.75, 1.3) * (.55 if first and r % 2 else 1)
            first = False
            if width / 2 - x - w < block * .4: w = width / 2 - x
            if not (opening and opening(x + w / 2, (r + .5) * h)):
                m.join(shell_block(w - gap, h - gap, depth + rng.uniform(-worn, worn), bevel, top=r == rows - 1), (x + w / 2, r * h, 0), slot=rng.randrange(tones))
            x += w
    return m


# ---- Moorish and Timurid work --------------------------------------------
def star_tiles(count=5, pitch=.36, seed=1, tones=3, gap=.94, slots=(0, 3)):
    """A square patch of eight-pointed star and cross floor tiles with real joints, its top at Y = 0.
    Star colours use `tones` slots from slots[0] and crosses use slots[1]."""
    rng, m, R = random.Random(seed), Mesh(), pitch / 2
    inner = R * cos(pi / 4) / cos(pi / 8)
    star = [((R if k % 2 == 0 else inner) * cos(pi * k / 8), (R if k % 2 == 0 else inner) * sin(pi * k / 8)) for k in range(16)]
    cross_ = []
    for cx, cy, first in ((-R, -R, 0), (R, -R, 4), (R, R, 8), (-R, R, 12)):
        cross_ += [(cx + star[(first + 4 - k) % 16][0], cy + star[(first + 4 - k) % 16][1]) for k in range(4)]
    cross_ = [(x, y) for x, y in cross_]
    if sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(cross_, cross_[1:] + cross_[:1])) < 0: cross_.reverse()
    start = -(count - 1) / 2 * pitch
    for i in range(count):
        for j in range(count):
            for shape, dx, slot in ((star, 0, slots[0] + (i + 2 * j + rng.randrange(2)) % tones), (cross_, R, slots[1])):
                x, z, y = start + i * pitch + dx, start + j * pitch + dx, rng.uniform(-.0015, .0015)
                ids = [m.point((x + p * gap, y, z - q * gap)) for p, q in shape]
                for a, b, c in triangles(shape): m.face((ids[a], ids[b], ids[c]), slot)
    return m


def lobed_line(width, height, lobes=7, steps=4):
    """A cusped arch opening from the right foot to the left foot."""
    a, spring = width / 2, height - width / 2
    arc = []
    for i in range(lobes * steps + 1):
        t = i / (lobes * steps)
        q = a * (.86 + .14 * abs(sin(pi * lobes * t)) ** .7) * (1.0 + .06 * sin(pi * t))
        arc.append((q * cos(pi * t), spring + q * sin(pi * t)))
    return [(a * .86, 0.0)] + arc + [(-a * .86, 0.0)]


def lobed_panel(width, height, outer_width, outer_height, depth, lobes=7, slot=0):
    w = outer_width / 2
    return prism([(-w, 0), *lobed_line(width, height, lobes)[::-1], (w, 0), (w, outer_height), (-w, outer_height)], depth, slot)


def slim_column(height, radius, slot=0, gold=None, sides=16):
    """A slender Nasrid column with ring mouldings and a block capital."""
    r, h, m = radius, height, Mesh()
    gold = slot if gold is None else gold
    m.join(lathe([(0, 0), (r * 1.7, 0), (r * 1.7, r * .5), (r * 1.3, r * .8), (r * 1.3, r * 1.1), (r, r * 1.4), (r * .94, h - r * 6), (r * 1.2, h - r * 5.9), (r * 1.2, h - r * 5.6), (r * .94, h - r * 5.5), (r * .94, h - r * 5.0),
                  (r * 1.2, h - r * 4.9), (r * 1.2, h - r * 4.6), (r * .95, h - r * 4.5), (r * 1.1, h - r * 3.2), (0, h - r * 3.2)], sides, slot, crease=30))
    m.join(lotus(r * 1.05, r * 1.6, 8, gold), (0, h - r * 4.4, 0))
    return m.join(box(r * 2.9, r * 2.4, r * 2.9, r * .25, 1, slot), (0, h - r * 3.2, 0)).join(box(r * 3.4, r * .8, r * 3.4, r * .15, 1, slot), (0, h - r * .8, 0))


def moorish_lantern(size=.5, metal=0, glass=1):
    """A hanging lantern: faceted glass in a pierced metal cage. Its hook is at Y = 0."""
    s, m = size, Mesh()
    m.join(lathe([(0, -s * 1.0), (.10 * s, -s * .97), (.27 * s, -s * .74), (.27 * s, -s * .38), (.10 * s, -s * .2), (0, -s * .2)], 8, glass, smooth=False))
    for i in range(8):
        a = tau * i / 8
        path = [(r * s * cos(a), y * s, -r * s * sin(a)) for r, y in ((.02, -1.02), (.115, -.98), (.285, -.75), (.285, -.37), (.115, -.17), (.03, -.08))]
        m.join(tube(path, .011 * s, 5, metal))
        b = tau * (i + 1) / 8
        for y in (-.74, -.56, -.38): m.join(tube([(.285 * s * cos(a), y * s, -.285 * s * sin(a)), (.285 * s * cos(b), y * s, -.285 * s * sin(b))], .008 * s, 4, metal))
        for u, v in (((a, -.56), (b, -.38)), ((a, -.38), (b, -.56)), ((a, -.74), (b, -.56)), ((a, -.56), (b, -.74))):
            m.join(tube([(.283 * s * cos(u[0]), u[1] * s, -.283 * s * sin(u[0])), (.283 * s * cos(v[0]), v[1] * s, -.283 * s * sin(v[0]))], .006 * s, 4, metal))
    m.join(lathe([(.0, -.22 * s), (.16 * s, -.22 * s), (.13 * s, -.12 * s), (.04 * s, -.03 * s), (0, 0)], 12, metal)).join(finial(s * .22, metal, sides=8), (0, -s * 1.0, 0), scale=(1, -1, 1))
    return m


def citrus(height=2.6, seed=3, leaves=1500, leaf=.15):
    """A clipped orange tree with fruit. Slots: 0 bark, 1 light leaves, 2 dark leaves, 3 fruit."""
    rng = random.Random(seed)
    m = light_tree(height=height, seed=seed, leaves=leaves, leaf=leaf, spread=.34, trunk=height * .026)
    for _ in range(26):
        d = unit((rng.gauss(0, 1), rng.gauss(0, .8), rng.gauss(0, 1)))
        q = height * .31 * rng.uniform(.85, 1.02)
        m.join(sphere(height * .017, 8, 6, 3), (d[0] * q, height * .66 + d[1] * q, d[2] * q))
    return m


def pot(height=.5, slot=0, soil=1):
    h = height
    return lathe([(0, 0), (.26 * h, 0), (.30 * h, .05 * h), (.27 * h, .1 * h), (.40 * h, .55 * h), (.44 * h, .8 * h), (.42 * h, .86 * h), (.52 * h, .9 * h), (.52 * h, 1.0 * h), (.42 * h, 1.0 * h), (.40 * h, .9 * h)], 24, slot, crease=30).join(lathe([(.41 * h, .92 * h), (0, .94 * h)], 24, soil))


def tile_panel(width, height, cell, pattern, z=0.0):
    """A flat field of small glazed bricks at Z = z. pattern(column, row) gives a slot, or None to leave a gap."""
    m = Mesh()
    nx, ny = max(1, round(width / cell)), max(1, round(height / cell))
    m.grid([[(width * (i / nx - .5), height * j / ny, z) for i in range(nx + 1)] for j in range(ny + 1)], smooth=True)
    slots = [pattern(k % nx - nx // 2, k // nx) for k in range(len(m.faces))]
    m.faces = [f for f, k in zip(m.faces, slots) if k is not None]
    m.slots = [k for k in slots if k is not None]
    m.smooth = [True] * len(m.faces)
    return m


def muqarnas(width, depth, height, tiers=5, slot=0, alt=1):
    """The stalactite vault of a half-domed recess, opening toward +Z. Base at Y = 0, back at Z = -depth."""
    m = Mesh()
    for k in range(tiers):
        t = k / tiers
        q, y, h = cos(pi / 2 * t) ** .8, height * sin(pi / 2 * t) * .96, height / tiers * 1.15
        n = max(3, round(11 * q) | 1)
        for i in range(n):
            a = pi * (i + .5) / n
            x, z = width / 2 * q * cos(a), -depth * q * sin(a)
            w = 1.08 * pi / n * q * (width / 2 + depth) / 2
            turn = atan2(-x / (width / 2) ** 2, -z / depth ** 2) * 180 / pi
            cell = arch_panel(w * .72, h * .80, w, h, .12, .4, 4, slot if (i + k) % 2 else alt)
            cell.join(slab(w * .8, h * .85, alt if (i + k) % 2 else slot, -.055))
            m.join(cell, (x, y, z), (0, turn, 0))
    return m


def mushroom(height=5.0, radius=2.2, seed=1):
    """A giant toadstool with gills, a ragged ring and buttress roots. Slots: 0 stalk, 1 cap, 2 glowing gills and spots."""
    rng, m, h, r = random.Random(seed), Mesh(), height, radius
    stalk = spline([(r * .30, 0), (r * .19, h * .12), (r * .14, h * .4), (r * .13, h * .7), (r * .19, h * .84)], 4)
    m.join(lathe(stalk, 28, 0, crease=180).bend(lambda x, y, z: (x * (1 + .16 * sin(6 * atan2(z, x) + y) * (1 - y / h) ** 2) + .18 * r * sin(y / h * 2.6) * (1 - y / h) * y / h * 2, y, z * (1 + .16 * sin(6 * atan2(z, x) + y) * (1 - y / h) ** 2))))
    wave = lambda x, y, z: (x, y + .035 * r * sin(5 * atan2(z, x) + seed) * (hypot(x, z) / r) ** 3, z)
    cap = [(r * .98, h * .80), (r * 1.02, h * .82), (r * .96, h * .87), (r * .78, h * .935), (r * .5, h * .985), (r * .2, h * 1.0), (0, h * 1.003)]
    m.join(lathe(spline(cap, 3), 48, 1, crease=180).bend(wave))
    under = lathe([(0, h * .845), (r * .5, h * .835), (r * .98, h * .80)], 48, 1, crease=180).bend(wave)
    m.join(under)
    for i in range(44):
        a = tau * i / 44
        c, s_ = cos(a), sin(a)
        p = [wave(q * c, y, q * s_) for q, y in ((r * .16, h * .842), (r * .97, h * .801), (r * .72, h * .775), (r * .2, h * .80))]
        m.face([m.point(q) for q in p], 2)
    m.join(lathe(spline([(r * .13, h * .69), (r * .20, h * .705), (r * .29, h * .66), (r * .30, h * .645), (r * .26, h * .65), (r * .13, h * .68)][::-1], 2), 40, 0, crease=180).bend(lambda x, y, z: (x, y - .035 * r * sin(5 * atan2(z, x)) * hypot(x, z) / (r * .3), z)))
    for i in range(15):
        a, q = i * 2.4, r * (.18 + .72 * ((i + .5) / 15) ** .6)
        y = h * lerp(1.0, .87, (q / r) ** 2.4)
        m.join(sphere(r * rng.uniform(.028, .055), 10, 6, 2), (q * cos(a), y, q * sin(a)), scale=(1, .45, 1))
    return m
