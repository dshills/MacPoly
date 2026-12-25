"""Shapes for the Rune Armory: eight weapons by one smith and their rack. Meters, Y up, front to +Z, origin at the grip.

One family: every hook, guard and horn is the same tapering crescent (horn), and every piece carries the smith's mark,
two crescents that hold a pointed gem (mark). Slots: 0 steel, 1 dark trim, 2 wood or leather, 3 gem.
"""
from kit import *
import json, struct, uuid, zlib
from array import array
from core import b64

STEEL, TRIM, WOOD, GEM = range(4)
KINDS = ("steel", "brass", "wood", "gem")


# ---- Shapes that know their place in the picture --------------------------
class Chart:
    """A flat piece of the shared picture, measured in meters. res is how finely it is painted, 1 for a weapon."""
    def __init__(self, kind, res=1.0):
        self.kind, self.res, self.cells, self.signs = kind, res, [], []

    def cell(self, pts, kind=None, true=1.0):
        """One face. true is its real width as a share of its width here."""
        self.cells.append(Cell(self, pts, kind or self.kind, true))
        return self.cells[-1]


class Cell:
    def __init__(self, chart, pts, kind, true):
        self.chart, self.pts, self.kind, self.true, self.at = chart, pts, kind, true, None


class Part(Mesh):
    """A Mesh whose faces remember their cell. Copies and mirror images share their cells."""
    def __init__(self):
        super().__init__()
        self.spots = []

    def face(self, corners, slot=0, smooth=False, spot=None):
        super().face(corners, slot, smooth)
        self.spots.append(spot)

    def join(self, other, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0, slot=None):
        first = len(self.faces)
        super().join(other, at, rot, scale, slot)
        flip = not isinstance(scale, (int, float)) and scale[0] * scale[1] * scale[2] < 0
        for i, spot in enumerate(getattr(other, "spots", ())):
            self.spots[first + i] = (spot[0], spot[1][::-1]) if flip and spot else spot
        return self

    def turn(self):
        self.faces = [f[::-1] for f in self.faces]
        self.spots = [s and (s[0], s[1][::-1]) for s in self.spots]

    def loose(self, kind, res=1.0):
        """Every face without a place gets a small one of its own."""
        for i, f in enumerate(self.faces):
            if self.spots[i]: continue
            p, n = [self.points[k] for k in f], self.normal(f)
            u = unit(max((sub(b, a) for a, b in zip(p, p[1:] + p[:1])), key=length)); v = cross(n, u)
            self.spots[i] = (Chart(kind, res).cell([(dot(q, u), dot(q, v)) for q in p]), list(range(len(f))))
        return self


Mesh = Part


# ---- Building blocks -----------------------------------------------------
def bezier(p, n):
    out = []
    for i in range(n + 1):
        t = i / n; q = [tuple(map(float, a)) for a in p]
        while len(q) > 1: q = [tuple(lerp(a, b, t) for a, b in zip(u, v)) for u, v in zip(q, q[1:])]
        out.append(q[0])
    return out


def closed(m, piece):
    """Adds a closed piece with its outside out."""
    volume = 0
    for f in piece.faces:
        for a, b in zip(f[1:], f[2:]): volume += dot(piece.points[f[0]], cross(piece.points[a], piece.points[b]))
    if volume < 0: piece.turn()
    m.join(piece)
    return m


def loft(m, path, sections, slot=STEEL, z=0.0, smooth=False, kind=None, fold=True, res=1.0, start=True, signs=()):
    """Sections of (across, depth) points along a path in the XY plane, closed at both ends.
    With fold, the back shares the picture of the front. signs holds (side, meters along, number, size) of glowing runes."""
    piece, rows, kind = Mesh(), [], kind or KINDS[slot]
    for i, ((x, y), section) in enumerate(zip(path, sections)):
        a, b = path[max(0, i - 1)], path[min(len(path) - 1, i + 1)]
        l = hypot(b[0] - a[0], b[1] - a[1]) or 1
        tx, ty = (b[0] - a[0]) / l, (b[1] - a[1]) / l
        rows.append([(x + ty * s, y - tx * s, z + d) for s, d in section])
    ids = piece.grid(rows, closed_u=True, slot=slot, smooth=smooth)
    n = len(rows[0])
    if not smooth: piece.smooth = [2 + k % n for k in range(len(piece.faces))]  # soft along the length, hard across
    chart, along = Chart(kind, res), [0.0]
    for a, b in zip(path, path[1:]): along.append(along[-1] + hypot(b[0] - a[0], b[1] - a[1]))
    wide = [[hypot(q[k][0] - q[(k + 1) % n][0], q[k][1] - q[(k + 1) % n][1]) for q in sections] for k in range(n)]
    middle = sections[len(sections) // 2]
    mate = [next((j for j, q in enumerate(middle) if abs(q[0] - p[0]) + abs(q[1] + p[1]) < 1e-7), None) for p in middle]
    bands, y = [], 0.0
    for k in range(n):
        a, b = mate[k], mate[(k + 1) % n]
        twin = next((j for j in range(k) if fold and None not in (a, b) and {j, (j + 1) % n} == {a, b}), None)
        if twin is None:
            h = max(wide[k]) + 1e-5
            bands.append((y, y + h, None)); y += h
        else: bands.append((bands[twin][1], bands[twin][0], twin))
    cells = {}
    for i in range(len(rows) - 1):
        for k in range(n):
            lo, hi, twin = bands[k]
            if twin is None:
                cells[i, k] = chart.cell([(along[i], lo), (along[i], hi), (along[i + 1], hi), (along[i + 1], lo)], None, clamp((wide[k][i] + wide[k][i + 1]) / 2 / (hi - lo), .05, 1))
                piece.spots[i * n + k] = (cells[i, k], [0, 1, 2, 3])
            else: piece.spots[i * n + k] = (cells[i, twin], [1, 0, 3, 2])
    for k, t, number, size in signs:
        i = max(i for i in range(len(along) - 1) if along[i] <= t)
        w = lerp(wide[k][i], wide[k][i + 1], (t - along[i]) / (along[i + 1] - along[i]))
        chart.signs.append(((t, (bands[k][0] + bands[k][1]) / 2), (1, 0) if size > 0 else (0, -1), number, abs(size), (bands[k][1] - bands[k][0]) / w))
    if start: piece.face(ids[0][::-1], slot)
    piece.face(ids[-1], slot)
    piece.loose(kind, res * .4)
    return closed(m, piece)


def oval(r, d=None, n=8, turn=0.0):
    d = r if d is None else d
    return [(r * cos(tau * (i + turn) / n), d * sin(tau * (i + turn) / n)) for i in range(n)]


def edge(left, right, thick, bl, br=None, groove=0.0, deep=0.0):
    """A blade's section: sharp at both sides, a bevel, and a flat or grooved middle."""
    br = bl if br is None else br
    a, b = -left + min(bl, left * .98), right - min(br, right * .98)
    if not groove: return [(-left, 0), (a, thick), (b, thick), (right, 0), (b, -thick), (a, -thick)]
    c = (a + b) / 2; g = min(groove, (b - a) * .49); t = thick - min(deep, thick * .5)
    return [(-left, 0), (a, thick), (c - g, thick), (c - g * .72, t), (c + g * .72, t), (c + g, thick), (b, thick),
            (right, 0), (b, -thick), (c + g, -thick), (c + g * .72, -t), (c - g * .72, -t), (c - g, -thick), (a, -thick)]


def horn(m, curve, wide, thick, slot=STEEL, z=0.0, n=8, belly=.35, lean=False, **more):
    """The smith's one curve: a crescent that swells a little after its root and runs into a point.
    Its outer side is the sharp one."""
    path, sections = bezier(curve, n), []
    for i in range(n + 1):
        t = i / n
        w = wide * (1 + belly * sin(pi * min(1, t * 1.6)) * (1 - t)) * (1 - t ** 1.9) + .0008
        d = thick * (1 - .75 * t ** 1.5) * (1 if i < n else .05)
        if lean: sections.append([(-w * .5, 0), (-w * .12, d), (w * .5, 0), (-w * .12, -d)])
        else: sections.append([(-w * .5, d * .5), (-w * .22, d), (w * .12, d), (w * .5, 0), (w * .12, -d), (-w * .22, -d), (-w * .5, -d * .5)][:7])
    return loft(m, path, sections, slot, z, **more)


def mirrored(m, make, weld=False):
    """Builds a piece on both sides of the YZ plane. weld joins two open halves in the middle."""
    piece, both = Mesh(), Mesh(); make(piece)
    both.join(piece); both.join(piece, scale=(-1, 1, 1))
    if weld:
        n = len(piece.points)
        both.points = [(0.0, *q[1:]) if abs(q[0]) < .02 else q for q in both.points]
        both.faces = [tuple(i - n if i >= n and abs(both.points[i][0]) < 1e-7 else i for i in f) for f in both.faces]
    return m.join(both)


def gem(m, x, y, w, h, z, d, slot=GEM, back=False, res=1.0):
    """A pointed stone with a flat table."""
    piece = Mesh()
    ring = [piece.point((x + a * w, y + b * h, z)) for a, b in ((0, -1), (1, 0), (0, 1), (-1, 0))]
    table = [piece.point((x + a * w * .45, y + b * h * .45, z + d)) for a, b in ((0, -1), (1, 0), (0, 1), (-1, 0))]
    for i in range(4): j = (i + 1) % 4; piece.face((ring[i], ring[j], table[j], table[i]), slot)
    piece.face(table, slot)
    if back:
        other = [piece.point((x + a * w * .45, y + b * h * .45, z - d)) for a, b in ((0, -1), (1, 0), (0, 1), (-1, 0))]
        for i in range(4): j = (i + 1) % 4; piece.face((ring[j], ring[i], other[i], other[j]), slot)
        piece.face(other[::-1], slot)
    else: piece.face(ring[::-1], slot)
    return closed(m, piece.loose(KINDS[slot], res))


_mark = {}


def mark(m, x, y, size, z, thick, both=True, glow=True):
    """The smith's mark: two crescents that hold a pointed gem. On the front, and on the back too."""
    if glow not in _mark:  # one mark in the picture serves all of them
        _mark[glow] = piece = Mesh()
        mirrored(piece, lambda q: horn(q, [(-.02, -.62), (.74, -.62), (.78, .32), (.30, .80)], .27, .15, TRIM, n=5, lean=True, res=.16))
        gem(piece, 0, .04, .27, .48, 0, .225, GEM if glow else TRIM, res=.16)
    for way in (1, -1) if both else (1,): m.join(_mark[glow], at=(x, y, z * way), rot=(0, 0 if way > 0 else 180, 0), scale=(size, size, thick / .15))
    return m


def stick(m, rows, n=8, slot=WOOD, flat=1.0, smooth=True, turn=.5, **more):
    """A haft or grip from rows of (y, radius) or (y, radius, x)."""
    more.setdefault("res", .75)
    return loft(m, [(r[2] if len(r) > 2 else 0, r[0]) for r in rows], [oval(r[1], r[1] * flat, n, turn) for r in rows], slot, smooth=smooth, **{"fold": not smooth, **more})


def collar(m, y, r, h, n=8, flat=1.0, x=0.0, slot=TRIM):
    """A forged ring with a strong bevel."""
    return stick(m, [(y - h / 2, r * .82, x), (y - h * .22, r, x), (y + h * .22, r, x), (y + h / 2, r * .82, x)], n, slot, flat, False)


def grip(m, low, high, r, turns, flat=.8):
    """A leather wrap: a swelling grip with raised turns."""
    rows, k = [], turns * 2
    for i in range(k + 1):
        t = i / k
        rows.append((lerp(low, high, t), r * (.88 + .20 * sin(pi * t)) * (1.0 if i % 2 else .86)))
    return stick(m, rows, 8, WOOD, flat, kind="leather")


def pommel(m, y, size, x=0.0):
    """Every pommel is the smith's gem set in steel."""
    collar(m, y + size * .95, size * .62, size * .5, flat=.85, x=x)
    return gem(m, x, y, size * .78, size * 1.12, 0, size * .56, TRIM, True)


def mirrored_up(m, y, make):
    """Builds a piece above and below the height y."""
    piece = Mesh(); make(piece)
    for way in (1, -1): m.join(piece, at=(0, y, 0), scale=(1, way, 1))
    return m


# ---- The eight weapons ---------------------------------------------------
def greatsword():
    m = Mesh()
    grip(m, -.17, .165, .032, 5)
    pommel(m, -.245, .075)
    collar(m, .200, .064, .085, flat=.75)
    # The guard: two big horns that rise around the blade.
    mirrored(m, lambda q: horn(q, [(.015, .195), (.19, .150), (.310, .195), (.300, .395)], .082, .034, TRIM, n=13))
    # (height, half width): a slim root, two thorns, a waist, a swelling, the point.
    rows = [(.21, .058), (.325, .058), (.350, .098), (.405, .132), (.412, .100), (.50, .086), (.68, .079), (.88, .083), (1.05, .095), (1.15, .099), (1.27, .076), (1.36, .042), (1.43, .001)]
    path = [(0, y) for y, _ in rows]
    sections = [edge(w, w, .024 * (1 if y < 1.14 else lerp(1, .12, (y - 1.14) / .29)), .036 if w > .06 else w * .58, groove=.030 * clamp((1.24 - y) / .14, .10, 1), deep=.009 if y < 1.2 else .001) for y, w in rows]
    loft(m, path, sections, kind="blade", signs=[(3, .305 + .170 * i, (0, 5, 2, 6)[i], .037) for i in range(4)])
    mark(m, 0, .215, .118, .044, .016)
    return m


def saber():
    m = Mesh()
    # A curved grip whose end hooks forward.
    rows = [(lerp(-.085, .090, i / 8), .0285 * (.90 + .16 * sin(pi * i / 8)) * (1 if i % 2 else .86), -.014 + .026 * (i / 8 - .45) ** 2 * 4) for i in range(9)]
    stick(m, rows, 8, WOOD, .8, kind="leather")
    gem(m, .006, -.128, .046, .066, 0, .036, TRIM, True)
    collar(m, -.086, .040, .034, flat=.85, x=.006)
    collar(m, .108, .050, .048, flat=.75, x=.006)
    # The knuckle bow and the short horn behind it.
    horn(m, [(.018, .118), (.165, .140), (.180, -.060), (.045, -.150)], .046, .020, TRIM, n=10)
    horn(m, [(-.010, .108), (-.080, .095), (-.125, .115), (-.130, .200)], .048, .020, TRIM, n=6)
    # Curved blade, the cutting side in front, a widened end with a hollow back.
    path = bezier([(.004, .115), (.075, .40), (.040, .72), (-.215, .98)], 14)
    sections = []
    for i in range(15):
        t = i / 14
        front = lerp(.040, .046, t) + .066 * smoothstep(.36, .78, t)
        back = .032 + {2: .012, 3: .044, 4: .004}.get(i, 0) + .020 * smoothstep(.60, .72, t) * (1 - smoothstep(.74, 1, t))
        front, back = front * clamp((1 - t) / .24) ** .75 + .0005, back * clamp((1 - t) / .32) ** .5 + .0005
        sections.append(edge(back, front, .027 * (1 - .6 * t ** 3) * (1 if i < 14 else .05), min(back * .40, .014), front * .56, (.016 + .012 * t) * clamp((.92 - t) / .16, .1, 1), .007 if t < .82 else .001))
    loft(m, path, sections, kind="blade", signs=[(3, .32 + .135 * i, i + 3, .0215 + .0015 * i) for i in range(4)])
    mark(m, .006, .114, .070, .038, .012)
    return m


def haft(m, low, high, r, wraps=()):
    """A wooden haft that swells at the hand and at its foot, with leather where it is held."""
    rows = [(low, r * .95), (low + .05, r * 1.15), (low + .16, r * .88), (0, r * 1.05), (lerp(0, high, .5), r * .88), (high, r)]
    stick(m, rows, 8, WOOD, .85)
    collar(m, low + .035, r * 1.50, .065, flat=.85)
    gem(m, 0, low - .040, r * 1.25, r * 2.0, 0, r * .9, TRIM, True)
    for a, b, turns in wraps: grip(m, a, b, r * 1.22, turns, .85)
    return m


def battle_axe():
    m = Mesh()
    haft(m, -.36, .66, .029, ((-.10, .13, 4),))
    collar(m, .272, .046, .046, flat=.9)
    # The bit: a wide crescent between a rising horn and a long beard. Rows from the socket to the edge.
    n = 16
    piece, outer = Mesh(), bezier([(.150, .920), (.400, .790), (.430, .360), (.120, .120)], n)
    rows = []
    for k, b in enumerate(outer):
        u = k / n * 2 - 1  # -1 top, 1 beard
        a = (.005, .505 - .172 * u)
        row = []
        for t, d in ((0, .050), (.30, .040), (.58, .036), (.74, .040), (1, .0012)):
            x, y = lerp(a[0], b[0], t), lerp(a[1], b[1], t)
            pinch = sin(pi * t ** 1.35) * abs(u) ** 1.5 * (.082 if u < 0 else .072)
            row.append((x + (.045 * abs(u) ** 3 if 0 < t < 1 else 0), y + (-pinch if u < 0 else pinch), d))
        rows.append(row)
    front = [[piece.point(p) for p in q] for q in rows]; back = [[piece.point((p[0], p[1], -p[2])) for p in q] for q in rows]
    for i in range(n):
        for k in range(4):
            piece.face((front[i + 1][k], front[i + 1][k + 1], front[i][k + 1], front[i][k]), STEEL, 2 + (k == 3))
            piece.face((back[i][k], back[i][k + 1], back[i + 1][k + 1], back[i + 1][k]), STEEL, 4 + (k == 3))
        piece.face((back[i + 1][0], front[i + 1][0], front[i][0], back[i][0]), STEEL)
        piece.face((front[i + 1][4], back[i + 1][4], back[i][4], front[i][4]), STEEL)
    for k in range(4):
        piece.face((front[0][k], front[0][k + 1], back[0][k + 1], back[0][k]), STEEL, 6)
        piece.face((back[n][k], back[n][k + 1], front[n][k + 1], front[n][k]), STEEL, 7)
    # The picture of the bit is its view from the side, and both sides share it.
    chart, shared = Chart("blade"), {}
    for i, f in enumerate(piece.faces):
        p = [piece.points[k] for k in f]
        if abs(piece.normal(f)[2]) < .5: continue
        key = tuple(sorted((round(q[0], 6), round(q[1], 6)) for q in p))
        if key not in shared: shared[key] = chart.cell([q[:2] for q in p], "well" if i % 10 < 6 else None)
        cell = shared[key]; piece.spots[i] = (cell, [min(range(4), key=lambda j: hypot(cell.pts[j][0] - q[0], cell.pts[j][1] - q[1])) for q in p])
    for number, i in enumerate((3, 8, 13)):
        x, y, _ = [lerp(rows[i][2][c], rows[i][1][c], .28) for c in range(3)]
        out = unit((x + .10, y - .505, 0)); chart.signs.append(((x, y), out[:2], 2 * number + 1, .045, 1))
    piece.loose("steel", .5)
    closed(m, piece)
    # The socket and the horn at the back.
    loft(m, [(0, .300), (0, .335), (0, .670), (0, .705)], [oval(.044, .042, 8, .5), oval(.064, .060, 8, .5), oval(.064, .060, 8, .5), oval(.044, .042, 8, .5)], TRIM)
    mirrored_up(m, .505, lambda q: horn(q, [(.040, .110), (.110, .150), (.190, .105), (.225, .030)], .050, .088, TRIM, n=5, lean=True))
    horn(m, [(-.030, .545), (-.150, .605), (-.275, .545), (-.270, .345)], .115, .036, n=13)
    gem(m, 0, .772, .038, .080, 0, .030, STEEL, True)
    mark(m, 0, .505, .118, .060, .016)
    return m


def war_hammer():
    m = Mesh()
    haft(m, -.38, .66, .031, ((-.11, .14, 4),))
    collar(m, .330, .050, .050, flat=.9)
    # The head: a thick waist that flares into two heavy faces, all with wide bevels.
    def block(h, d, c): return [(-h, d - c), (-h + c, d), (h - c, d), (h, d - c), (h, -d + c), (h - c, -d), (-h + c, -d), (-h, -d + c)]
    y0 = .535
    rows = [(.0, .078, .066, .020), (.070, .076, .064, .020), (.110, .104, .086, .026), (.135, .136, .108, .036), (.220, .144, .114, .040), (.248, .116, .090, .032)]
    path = [(-x, y0) for x, *_ in rows[:0:-1]] + [(x, y0) for x, *_ in rows]
    loft(m, path, [block(*q[1:]) for q in rows[:0:-1]] + [block(*q[1:]) for q in rows], signs=[(1, .068, 1, -.066), (1, .428, 5, -.066)], res=.8)
    for way in (1, -1): loft(m, [(way * .240, y0), (way * .272, y0), (way * .284, y0)], [block(.094, .072, .026), block(.094, .072, .026), block(.080, .058, .022)], TRIM)
    # Horns rise from the waist and hold the top stone; two more grip the haft.
    mirrored(m, lambda q: horn(q, [(.015, .600), (.120, .625), (.125, .735), (.050, .840)], .056, .032, TRIM, n=9))
    gem(m, 0, .745, .038, .080, 0, .030, STEEL, True)
    mirrored(m, lambda q: horn(q, [(.020, .470), (.090, .455), (.105, .370), (.050, .290)], .046, .026, TRIM, n=5, lean=True))
    for way in (0, 180): m.join(gem(Mesh(), 0, .535, .046, .064, .060, .026), rot=(0, way, 0))
    return m


def spear():
    m = Mesh()
    rows = [(-.76, .023), (-.69, .030), (-.54, .0235), (0, .0265), (.36, .0235), (.70, .026)]
    stick(m, rows, 8, WOOD, .95)
    gem(m, 0, -.815, .036, .095, 0, .028, STEEL, True); collar(m, -.74, .041, .060)
    grip(m, -.14, .14, .0325, 5, .95)
    collar(m, .48, .037, .040)
    stick(m, [(.585, .032), (.625, .048), (.73, .043), (.80, .032)], 8, TRIM, .85, False)
    mirrored(m, lambda q: horn(q, [(.012, .670), (.125, .610), (.205, .655), (.185, .815)], .070, .026, TRIM, n=11))
    # The head: a broad leaf with a thorn on each shoulder, then a long hollow run to the point.
    rows = [(.74, .030), (.815, .034), (.850, .078), (.905, .112), (.925, .092), (.985, .088), (1.08, .064), (1.18, .040), (1.26, .020), (1.325, .0006)]
    sections = [edge(w, w, .026 * (1 if y < .95 else lerp(1, .08, (y - .95) / .375)), w * .56) for y, w in rows]
    loft(m, [(0, y) for y, _ in rows], sections, kind="blade", signs=[(1, .160, 0, .030), (1, .232, 4, .025), (1, .295, 6, .020)])
    mark(m, 0, .675, .076, .043, .013)
    return m


def bow():
    m = Mesh()
    grip(m, -.085, .085, .031, 4, .95)
    for way in (1, -1):
        limb = Mesh()
        # From the handle forward, back to the string, then the tip turns away again.
        path = bezier([(.000, .070), (.110, .170), (.120, .340), (-.045, .520)], 11) + bezier([(-.045, .520), (-.150, .635), (-.205, .745), (-.040, .835)], 9)[1:]
        sections = []
        for i in range(21):
            t = i / 20
            w = lerp(.066, .036, t) + .014 * sin(pi * t)
            if i > 15: w *= (1 - ((i - 15) / 5) ** 2 * .98)
            sections.append(edge(w * .5, w * .5, lerp(.030, .017, t) * (1 if i < 20 else .1), w * .25))
        loft(limb, path, sections, WOOD, signs=[(1, .25 + .100 * i, i + 2, .0235) for i in range(4)])
        horn(limb, [(.058, .190), (.135, .205), (.180, .285), (.150, .400)], .052, .020, TRIM, n=6)
        collar(limb, .092, .045, .040, flat=.9)
        loft(limb, [(-.086, .575), (-.112, .606), (-.133, .640)], [oval(.031, .024, 6), oval(.036, .029, 6), oval(.029, .022, 6)], TRIM)
        m.join(limb, scale=(1, way, 1))
    loft(m, [(-.150, -.655), (-.150, .655)], [oval(.0036, .0036, 4)] * 2, TRIM, kind="string", res=.4)
    for way in (0, 180): m.join(gem(Mesh(), 0, 0, .019, .040, .026, .014), rot=(0, way, 0))
    return m


def quiver():
    """Hangs from its rim: origin at the top of the back."""
    m = Mesh()
    stick(m, [(-.50, .046), (-.36, .062), (-.10, .080), (-.02, .088)], 8, WOOD, .80, kind="leather", signs=[(1, .16, 7, .026), (1, .095, 3, .022)])
    collar(m, -.475, .074, .070, 8, .80); collar(m, -.045, .102, .065, 8, .80)
    gem(m, 0, -.555, .038, .062, 0, .028, TRIM, True)
    mirrored(m, lambda q: horn(q, [(.070, -.055), (.140, -.050), (.170, .020), (.125, .115)], .050, .020, TRIM, n=5, lean=True))
    for x, z, lean, up in ((-.050, .012, -10, .190), (-.004, -.018, 0, .245), (.048, .010, 10, .185)):
        arrow = Mesh()
        loft(arrow, [(0, -.06), (0, up)], [oval(.0075, .0075, 3)] * 2, WOOD, res=.5)
        for turn in (0, 90):
            feather = Mesh()
            loft(feather, [(0, up - .150), (0, up - .110), (0, up - .015), (0, up + .022)], [[(-w, 0), (0, .003), (w, 0), (0, -.003)] for w in (.003, .029, .034, .020)], TRIM, kind="feather", res=.6)
            arrow.join(feather, rot=(0, turn, 0))
        m.join(arrow, at=(x, 0, z), rot=(0, 0, -lean))
    mark(m, 0, -.22, .082, .070, .014, False)
    return m


def staff():
    m = Mesh()
    # Grown wood with a slow bend, not a turned pole.
    rows = [(lerp(-.86, .56, i / 11), .0265 + .007 * (i % 3 == 1) + .005 * (i / 11), .018 * sin(i * .9)) for i in range(12)]
    stick(m, rows, 8, WOOD, .95, signs=[(1, 1.065 + .118 * i, 2 * i + 4, .027) for i in range(3)])
    collar(m, -.835, .043, .060, x=rows[0][2]); gem(m, rows[0][2], -.920, .036, .080, 0, .030, TRIM, True)
    grip(m, -.13, .13, .0385, 5, .95)
    collar(m, .545, .060, .070)
    # Two great crescents open like a flower and hold the floating stone; two short ones point outward.
    mirrored(m, lambda q: horn(q, [(-.004, .582), (.305, .582), (.325, .900), (.165, 1.070)], .100, .036, TRIM, n=16, signs=[(1, .17 + .125 * i, 2 * i + 2, .0255) for i in range(3)]))
    mirrored(m, lambda q: horn(q, [(.215, .665), (.300, .640), (.360, .720), (.345, .860)], .058, .024, TRIM, n=6, lean=True))
    mark(m, 0, .528, .135, .050, .020)
    return m


def crystal():
    """The floating stone: a tall crystal and three splinters."""
    m = Mesh()
    def stone(x, y, z, r, h, n, turn):
        piece = Mesh()
        rows = [[(x + r * k * cos(tau * (i + turn) / n), y + b * h, z + r * k * sin(tau * (i + turn) / n)) for i in range(n)] for b, k in ((-.50, .0), (-.05, 1.0), (.14, .90), (.50, .0))]
        piece.grid(rows, closed_u=True, slot=GEM, smooth=False)
        closed(m, piece.loose("crystal", .8))
    stone(0, .960, 0, .082, .430, 6, .3)
    stone(-.118, .860, .012, .020, .100, 5, .1); stone(.122, .935, -.010, .024, .125, 5, .6); stone(.082, .790, .026, .015, .070, 5, .4)
    return m


def shield():
    """The smith's mark as a shield: two horns rise around a pointed gem, the body runs down to a point."""
    m, piece = Mesh(), Mesh()
    def loop(*curves):
        half = bezier(curves[0], 7) + bezier(curves[1], 17)[1:]
        return half + [(-x, y) for x, y in half[-2:0:-1]]
    rim = loop([(0, .115), (.23, .110), (.325, .190), (.255, .385)], [(.255, .385), (.425, .235), (.670, -.090), (0, -.420)])
    field = loop([(0, .050), (.15, .050), (.240, .070), (.292, .135)], [(.292, .135), (.430, .085), (.460, -.110), (0, -.325)])
    n, mid = len(rim), (0, -.085)
    def ring(k, z, a=field, b=rim): return [(lerp(u[0], v[0], k), lerp(u[1], v[1], k), z) for u, v in zip(a, b)]
    def core(k, z): return [(lerp(mid[0], u[0], k), lerp(mid[1], u[1], k), z) for u in field]
    piece.grid([core(0, .084), core(.55, .072), ring(0, .036), ring(.10, .064), ring(.50, .074), ring(1, .026), ring(1, .004), ring(.12, -.014), core(.9, .008), core(0, .062)], closed_u=True, slot=WOOD, smooth=False)
    for i in range(len(piece.faces)): piece.slots[i] = WOOD if i // n in (0, 1, 7, 8) else TRIM; piece.smooth[i] = 2 + i // n
    # Seen from the front, both halves share one picture. The narrow rim is a strip of its own.
    front, back, strip, around, shared = Chart("board"), Chart("board", .5), Chart("brass", .6), [0.0], {}
    for a, b in zip(rim[:n // 2], rim[1:]): around.append(around[-1] + hypot(b[0] - a[0], b[1] - a[1]))
    for i, f in enumerate(piece.faces):
        row, k = divmod(i, n); half = k if k < n // 2 else n - 1 - k
        chart = strip if row == 5 else front if row < 5 else back
        p = [(abs(piece.points[j][0]), piece.points[j][1]) for j in f]
        if row == 5: p = [(around[half + ((q in (1, 2)) != (k != half))], .022 * (q > 1)) for q in range(4)]
        if (row, half) not in shared: shared[row, half] = chart.cell(p, "board" if row in (0, 1, 7, 8) else "brass")
        cell = shared[row, half]; piece.spots[i] = (cell, [min(range(4), key=lambda j: hypot(cell.pts[j][0] - q[0], cell.pts[j][1] - q[1])) for q in p] if k != half else [0, 1, 2, 3])
    for x, y, a, number, size in ((.278, .020, 69, 1, .036), (.288, -.088, 90, 5, .032)): front.signs.append(((x, y), (sin(a * pi / 180), cos(a * pi / 180)), number, size, 1))
    closed(m, piece)
    gem(m, 0, .195, .052, .110, .030, .034, STEEL, True)
    # The mark again, large, around a high boss.
    mirrored(m, lambda q: horn(q, [(-.004, -.245), (.225, -.245), (.265, -.040), (.135, .040)], .066, .026, STEEL, .078, n=8))
    gem(m, 0, -.085, .082, .130, .072, .058, GEM)
    # The handle: origin of the shield.
    loft(m, [(-.085, 0), (.085, 0)], [oval(.015, .015, 6)] * 2, WOOD, -.004, kind="leather", res=.5)
    return Mesh().join(m, scale=.92)


# ---- The rack ------------------------------------------------------------
RAILS = (.60, 1.24)  # top of the ledge, middle of the upper rail
ENDS, BOARD = 1.96, .305  # the posts, and the top of the foot board
LEAN = 9.9  # degrees that spear and staff lean back, from their foot block to the rail


def crest(x): return RAILS[1] + .070 * (1 - (x / ENDS) ** 2)


def rack():
    """Heavy carved oak: two posts with horns, a foot board, a ledge, and a rail with a fork for every haft."""
    m = Mesh()
    def plank(h, d, c=.36): e = min(h, d) * c; return [(-h, d - e), (-h + e, d), (h - e, d), (h, d - e), (h, -d + e), (h - e, -d), (-h + e, -d), (-h, -d + e)]
    def beam(q, path, sizes, z=0.0, **more): return loft(q, path, [plank(*k) for k in sizes], WOOD, z, kind="oak", res=.45, **more)
    def end(q):
        x = ENDS
        beam(q, [(x, .08), (x, .34), (x, .41), (x, .50), (x, .74), (x, 1.06), (x, 1.15), (x, 1.36), (x, 1.44)],
             [(.135, .125), (.130, .120), (.092, .092), (.092, .092), (.080, .082), (.080, .082), (.112, .108), (.112, .108), (.078, .078)], signs=[(1, .13, 101, .070)])
        foot, lie = Mesh(), [(-.47, .165), (-.40, .080), (-.20, .078), (.20, .078), (.40, .080), (.47, .165)]
        loft(foot, lie, [[(-h, .13), (-h + .035, .165), (h - .035, .165), (h, .13), (h, -.13), (h - .035, -.165), (-h + .035, -.165), (-h, -.13)] for h in (.045, .080, .078, .078, .080, .045)], WOOD, kind="oak", res=.45)
        q.join(foot, at=(x, 0, 0), rot=(0, 90, 0))
        # The mark in wood on top of each post.
        crown = Mesh()
        mirrored(crown, lambda k: horn(k, [(-.004, 1.425), (.225, 1.425), (.240, 1.620), (.085, 1.790)], .125, .062, WOOD, n=11, lean=True, kind="oak", res=.6))
        gem(crown, 0, 1.590, .052, .100, 0, .042, TRIM, True, .6)
        q.join(crown, at=(x, 0, 0))
        horn(q, [(x - .05, 1.13), (x - .22, 1.12), (x - .30, 1.03), (x - .29, .87)], .110, .046, WOOD, -.045, n=6, lean=True, kind="oak", res=.45)
        mark(q, x, 1.245, .150, .104, .030, False, False)
        horn(q, [(x + .02, .50), (x + .075, .62), (x + .06, .84), (x - .03, 1.02)], .050, .022, WOOD, .080, n=6, lean=True, kind="oak", res=.45)
    mirrored(m, end)
    carved = lambda first, size: [(1, first + .17 * i, 102 + i % 2, size) for i in range(10)]
    mirrored(m, lambda q: beam(q, [(0, BOARD - .115), (1.90, BOARD - .115)], [(.115, .115)] * 2, start=False), True)
    mirrored(m, lambda q: horn(q, [(.24, .160), (.70, .120), (1.05, .250), (1.44, .195)], .085, .026, WOOD, .112, n=8, lean=True, kind="oak", res=.45))
    deep = [(0, .115), (.90, .092), (1.20, .080), (1.90, .080)]
    mirrored(m, lambda q: beam(q, [(x, RAILS[0] - h) for x, h in deep], [(h, .145) for _, h in deep], start=False, signs=carved(.10, .048)), True)
    # The upper rail rises to the middle and swells between the weapons.
    xs = [i * (ENDS - .06) / 5 for i in range(6)]
    mirrored(m, lambda q: beam(q, [(x, crest(x)) for x in xs], [(.088 + .020 * (i % 2), .080) for i in range(6)], -.068, start=False), True)
    # Forks: small crescents that hold each haft, two large ones for the greatsword.
    for x, wide in FORKS:
        mirrored_at(m, x, lambda q: horn(q, [(.010, crest(x) - .085), (wide * 1.35, crest(x) - .075), (wide * 1.45, crest(x) + .02), (wide * 1.02, crest(x) + .10)], .042 + wide * .20, .038, TRIM, .034, n=4, lean=True, res=.6))
    # Spear and staff stand on blocks in front of the foot board and lean against ledge and rail. A riser lifts the greatsword.
    foot = Mesh(); beam(foot, [(0, .045), (0, BOARD - .030), (0, BOARD)], [(.105, .145), (.105, .145), (.085, .125)])
    for x in (-1.65, 1.68): m.join(foot, at=(x, 0, .165))
    beam(m, [(0, RAILS[0] - .01), (0, RISER - .02), (0, RISER)], [(.125, .060), (.105, .055), (.090, .046)], .080)
    # Forged cups: every weapon stands in one.
    for x, y, z, r in CUPS: m.join(stick(Mesh(), [(y - .015, r * 1.08), (y + .036, r), (y + .050, r * .74)], 6, TRIM, smooth=False, res=.6), at=(x, 0, z))
    return m


def mirrored_at(m, x, make):
    piece = Mesh(); mirrored(piece, make)
    return m.join(piece, at=(x, 0, 0))


RISER, TOE = .665, .235
FORKS = ((-1.65, .048), (-1.17, .052), (-.70, .076), (0, .150), (.60, .054), (1.152, .056), (1.68, .056))
WEAPONS = {"Greatsword": greatsword, "Saber": saber, "Battle Axe": battle_axe, "War Hammer": war_hammer, "Spear": spear, "Bow": bow, "Quiver": quiver, "Staff": staff, "Crystal": crystal, "Shield": shield}
CUPS = ((-1.65, BOARD, TOE, .056), (-1.17, RAILS[0], .060, .056), (-.646, RAILS[0], .060, .056), (0, RISER, .085, .068), (.60, RAILS[0], .066, .058), (1.44, RAILS[0], .100, .052), (1.68, BOARD, TOE, .056))


def leaning(x, l): return (x, BOARD + .010 + l * cos(LEAN * pi / 180), TOE - l * sin(LEAN * pi / 180))


# Where each piece stands on the rack: position and turn in degrees.
HANGS = {"Spear": (leaning(-1.65, .900), (-LEAN, 0, 0)), "Battle Axe": ((-1.17, 1.042, .060), (0, 0, 0)), "Saber": ((-.64, .780, .060), (0, 180, 0)), "Greatsword": ((0, RISER + .315, .085), (0, 0, 0)), "War Hammer": ((.60, 1.067, .066), (0, 0, 0)),
         "Bow": ((1.09, 1.455, .060), (0, 0, 0)), "Quiver": ((1.44, 1.205, .100), (0, 0, 0)), "Staff": (leaning(1.68, .985), (-LEAN, 0, 0)), "Crystal": (leaning(1.68, .985), (-LEAN, 0, 0)), "Shield": ((0, .388, .300), (-11, -16, 0))}


# ---- The shared picture ---------------------------------------------------
SIZE = 2048


def tile(seed, low, high, n=512):
    """Soft noise that repeats, as numbers from 0 to 1."""
    out = [0.0] * (n * n)
    f, k = low, 1.0
    while f <= high:
        g = [[random.Random(f"{seed} {f} {i} {j}").random() for i in range(f)] for j in range(f)]
        px = []
        for i in range(n):
            x = i * f / n; a = int(x); t = x - a; px.append((a, (a + 1) % f, t * t * (3 - 2 * t)))
        for j, (a, b, t) in enumerate(px):
            row = [lerp(p, q, t) for p, q in zip(g[a], g[b])]
            for i, (u, v, w) in enumerate(px): out[j * n + i] += k * (row[u] + (row[v] - row[u]) * w)
        f *= 2; k *= .55
    lo, hi = min(out), max(out)
    return array("f", ((v - lo) / (hi - lo) for v in out))


class Shade:
    """How open each place is: short rays against the triangles of one piece."""
    def __init__(self, part, reach):
        self.reach, self.tris = reach, []
        for f in part.faces:
            p = [part.points[i] for i in f]
            for a, b in zip(p[1:], p[2:]):
                self.tris.append((p[0], sub(a, p[0]), sub(b, p[0]), tuple(min(q[k] for q in (p[0], a, b)) for k in range(3)), tuple(max(q[k] for q in (p[0], a, b)) for k in range(3))))
        self.root = self.split(list(range(len(self.tris))))
        self.ways = [(sqrt(t) * cos(a), sqrt(t) * sin(a), sqrt(1 - t)) for i in range(14) for t, a in (((i + .5) / 14, i * 2.399963),)]

    def split(self, ids):
        lo = tuple(min(self.tris[i][3][k] for i in ids) for k in range(3)); hi = tuple(max(self.tris[i][4][k] for i in ids) for k in range(3))
        if len(ids) <= 6: return lo, hi, ids, None
        k = max(range(3), key=lambda q: hi[q] - lo[q]); ids.sort(key=lambda i: self.tris[i][3][k] + self.tris[i][4][k])
        return lo, hi, self.split(ids[:len(ids) // 2]), self.split(ids[len(ids) // 2:])

    def near(self, p):
        """The triangles within reach of a place."""
        out, todo, r = [], [self.root], self.reach
        while todo:
            lo, hi, a, b = todo.pop()
            if any(p[k] < lo[k] - r or p[k] > hi[k] + r for k in range(3)): continue
            if b is None: out += [self.tris[i][:3] for i in a]
            else: todo += (a, b)
        return out

    def open(self, p, n):
        u, v = frame(n)[:2]
        o = add(p, mul(n, .0012)); tris, total = self.near(o), 0.0
        for a, b, c in self.ways:
            d = (u[0] * a + v[0] * b + n[0] * c, u[1] * a + v[1] * b + n[1] * c, u[2] * a + v[2] * b + n[2] * c); best = self.reach
            for q, e, f in tris:
                hx, hy, hz = d[1] * f[2] - d[2] * f[1], d[2] * f[0] - d[0] * f[2], d[0] * f[1] - d[1] * f[0]
                det = e[0] * hx + e[1] * hy + e[2] * hz
                if -1e-14 < det < 1e-14: continue
                sx, sy, sz = o[0] - q[0], o[1] - q[1], o[2] - q[2]
                s = (sx * hx + sy * hy + sz * hz) / det
                if s < 0 or s > 1: continue
                x, y, z = sy * e[2] - sz * e[1], sz * e[0] - sx * e[2], sx * e[1] - sy * e[0]
                t = (d[0] * x + d[1] * y + d[2] * z) / det
                if t < 0 or s + t > 1: continue
                t = (f[0] * x + f[1] * y + f[2] * z) / det
                if 0 < t < best: best = t
            total += best / self.reach
        return total / len(self.ways)


def frame(n):
    u = unit(cross((0, 1, 0) if abs(n[1]) < .9 else (1, 0, 0), n))
    return u, cross(n, u)


def settle(part):
    """Merge the ends of empty edges, keep every place in the picture."""
    root = list(range(len(part.points)))
    def find(i):
        while root[i] != i: root[i] = i = root[root[i]]
        return i
    for f in part.faces:
        for a, b in zip(f, f[1:] + f[:1]):
            if a != b and length(sub(part.points[a], part.points[b])) < 1e-7: root[find(a)] = find(b)
    faces, slots, smooth, spots, order = [], [], [], [], {}
    for f, slot, group, spot in zip(part.faces, part.slots, part.smooth, part.spots):
        g = [find(i) for i in f]
        keep = [k for k in range(len(g)) if g[k] != g[k - 1]]
        if len(keep) < 3 or len({g[k] for k in keep}) < len(keep): continue
        pieces = [keep]
        if len(keep) == 4:  # a strongly bent quad becomes two triangles
            p = [part.points[g[k]] for k in keep]
            side = lambda a, b, c: unit(cross(sub(p[b], p[a]), sub(p[c], p[a])))
            one, two = dot(side(0, 1, 2), side(0, 2, 3)), dot(side(1, 2, 3), side(1, 3, 0))
            if min(one, two) < .5: pieces = [keep[:3], [keep[0], *keep[2:]]] if one > two else [keep[1:], [keep[3], *keep[:2]]]
        for keep in pieces:
            faces.append(tuple(order.setdefault(g[k], len(order)) for k in keep)); slots.append(slot); smooth.append(group)
            spots.append((spot[0], [spot[1][k] for k in keep]))
    part.points = [part.points[i] for i in order]
    part.faces, part.slots, part.smooth, part.spots = faces, slots, smooth, spots
    return part


def survey(part, reach):
    """Tell every cell where it lies, which of its edges are hard, and how open it is. Returns the cells that are new."""
    normals, beside, new = [part.normal(f) for f in part.faces], {}, []
    for i, f in enumerate(part.faces):
        for a, b in zip(f, f[1:] + f[:1]): beside.setdefault((min(a, b), max(a, b)), []).append(i)
    part.hard = {e for e, q in beside.items() if len(q) != 2 or part.smooth[q[0]] is False or part.smooth[q[0]] != part.smooth[q[1]]}
    around = {}
    for i, f in enumerate(part.faces):
        for a in f: around.setdefault((a, part.smooth[i]), []).append(i)
    shade = None
    for i, (f, (cell, spots)) in enumerate(zip(part.faces, part.spots)):
        if cell.at: continue
        shade = shade or Shade(part, reach)
        n, k = normals[i], len(cell.pts); cell.at, cell.ny, cell.edges = [None] * k, [0.0] * k, [0.0] * k
        for a, q in zip(f, spots):
            cell.at[q] = part.points[a]
            cell.ny[q] = unit([sum(normals[j][c] for j in around[a, part.smooth[i]]) for c in range(3)])[1] if part.smooth[i] else n[1]
        for q in range(k):
            if cell.at[q] is None:
                j = next(j for d in range(1, k) for j in ((q + d) % k, (q - d) % k) if cell.at[j]); cell.at[q], cell.ny[q] = cell.at[j], cell.ny[j]
        for a, b, p, q in zip(f, f[1:] + f[:1], spots, spots[1:] + spots[:1]):
            e = (min(a, b), max(a, b))
            if e not in part.hard: continue
            for j in beside[e]:
                if j == i: continue
                angle = acos(clamp(dot(n, normals[j]), -1, 1))
                middle = mul((sum(part.points[c][0] for c in part.faces[j]), sum(part.points[c][1] for c in part.faces[j]), sum(part.points[c][2] for c in part.faces[j])), 1 / len(part.faces[j]))
                if (q - p) % k in (1, k - 1): cell.edges[p if (q - p) % k == 1 else q] = angle if dot(sub(middle, part.points[a]), n) < 0 else -angle
        if k == 4:
            long = max(length(sub(cell.at[0], cell.at[3])), length(sub(cell.at[1], cell.at[2])))
            m = max(2, min(25, int(long / (.2 * reach)) + 2)); cell.open = []
            for t in (.25, .75):
                cell.open.append([shade.open(tuple(lerp(lerp(cell.at[0][c], cell.at[3][c], clamp(s / (m - 1), .02, .98)), lerp(cell.at[1][c], cell.at[2][c], clamp(s / (m - 1), .02, .98)), t) for c in range(3)), n) for s in range(m)])
        else: cell.open = [[shade.open(tuple(sum(p[c] for p in cell.at) / k for c in range(3)), n)]] * 2
        new.append(cell)
    return new


def pack(charts):
    """Lay all charts on shelves, as large as they fit. Returns pixels per meter."""
    for c in charts:
        xs, ys = [p[0] for q in c.cells for p in q.pts], [p[1] for q in c.cells for p in q.pts]
        c.box = (min(xs), min(ys), max(xs) - min(xs), max(ys) - min(ys))
    def room(c, scale):
        w, h = c.box[2] * c.res * scale, c.box[3] * c.res * scale
        gap = 8 if min(w, h) > 40 else 5 if min(w, h) > 16 else 3
        return int(w) + 2 * gap + 1, int(h) + 2 * gap + 1, gap
    def lay(scale):
        """Each chart goes to the highest free place below the ones already there."""
        line = [(0, 0, SIZE)]  # x, depth, width
        for c in sorted(charts, key=lambda c: (-round(c.box[3] * c.res * scale), -c.box[2] * c.res)):
            w, h, gap = room(c, scale)
            if w > SIZE: return False
            spot = None
            for k, (x, _, _) in enumerate(line):
                if x + w > SIZE: break
                deep, waste, j, left = 0, 0, k, w
                while left > 0: deep = max(deep, line[j][1]); left -= line[j][2]; j += 1
                if deep + h <= SIZE and (spot is None or deep < spot[1]): spot = (x, deep)
            if spot is None: return False
            x, y = spot; new = []
            for a, d, l in line:
                if a + l <= x or a >= x + w: new.append((a, d, l)); continue
                if a < x: new.append((a, d, x - a))
                if a + l > x + w: new.append((x + w, d, a + l - x - w))
            line = sorted(new + [(x, y + h, w)])
            c.x, c.y, c.scale = x + gap - c.box[0] * c.res * scale, y + gap - c.box[1] * c.res * scale, c.res * scale
        return True
    lo, hi = 50.0, 4000.0
    for _ in range(16):
        mid = (lo + hi) / 2
        if lay(mid): lo = mid
        else: hi = mid
    lay(lo)
    return lo


def sign(number):
    """Our own signs, made of the smith's crescent and gem. Returns how far a place is inside, from (-1,-1) to (1,1), y up."""
    arcs = {0: ((0, .15, .62, 200, 340),), 1: ((-.62, 0, .55, -65, 65), (.62, 0, .55, 115, 245)), 2: ((0, -.42, .62, 25, 155), (0, .42, .62, 205, 335)), 3: ((0, .55, .60, 205, 335), (0, .05, .60, 205, 335)),
            4: ((0, 0, .66, 125, 325),), 5: ((0, .05, .70, 195, 345), (0, -.62, .36, 20, 160)), 6: ((0, -.30, .62, 15, 165), (0, .20, .30, 190, 350)), 7: ((-.05, .30, .50, 40, 270), (.05, -.30, .50, -140, 90)),
            101: ((0, .10, .80, 185, 355), (0, .30, .42, 195, 345)), 102: ((0, .55, .95, 215, 325),), 103: ((0, -.55, .95, 35, 145),)}[number if number > 100 else number % 8]
    gems = {0: ((0, .35, .20, .42),), 1: ((0, 0, .15, .34),), 2: ((0, 0, .17, .24),), 3: ((0, .62, .16, .28),), 4: ((.10, .02, .20, .34),), 5: ((0, .32, .19, .50),), 6: ((0, .62, .16, .30), (0, -.42, .12, .22)), 7: (),
            101: ((0, .55, .16, .34),), 102: ((0, .28, .16, .24),), 103: ((0, -.28, .16, .24),)}[number if number > 100 else number % 8]
    def inside(x, y):
        best = -1.0
        for cx, cy, r, a, b in arcs:
            dx, dy = x - cx, y - cy
            t = ((atan2(dy, dx) * 180 / pi - a) % 360) / (b - a)
            if t > 1: continue
            best = max(best, .155 * (1 - (2 * t - 1) ** 2) ** .6 - abs(hypot(dx, dy) - r))
        for cx, cy, w, h in gems: best = max(best, (1 - abs(x - cx) / w - abs(y - cy) / h) * w * h / hypot(w, h))
        return best
    return inside


def paint(charts, look=print):
    """Color, relief, gloss with metal and openness, and glow. All as rows of bytes."""
    rough_noise, grain = tile(1, 8, 128), tile(2, 4, 32)
    fine = tile(3, 32, 256)
    N = SIZE * SIZE
    tone, tall, best = array("f", bytes(12 * N)), array("f", bytes(4 * N)), array("f", [-9.0]) * N
    gloss, glow = bytearray(b"\xff\x99\x00" * N), bytearray(3 * N)
    # Base in shadow, base in light, worn edge, roughness, roughness of the edge, metal.
    looks = {"well": ((.008, .014, .028), (.036, .060, .112), (.42, .50, .60), .46, .26, .70), "steel": ((.016, .024, .042), (.070, .106, .172), (.55, .62, .70), .40, .24, .72), "blade": ((.018, .028, .048), (.080, .120, .192), (.66, .73, .80), .34, .20, .75),
             "brass": ((.070, .032, .010), (.360, .178, .050), (.92, .60, .25), .42, .28, .78), "wood": ((.013, .0058, .0029), (.066, .029, .013), (.170, .086, .040), .50, .44, 0), "oak": ((.012, .0056, .0028), (.050, .0232, .0108), (.130, .067, .032), .82, .78, 0),
             "leather": ((.034, .010, .006), (.150, .045, .024), (.330, .130, .070), .56, .44, 0), "board": ((.020, .009, .0045), (.105, .047, .021), (.240, .125, .060), .46, .40, 0), "gem": ((.002, .060, .062), (.012, .260, .240), (.30, .85, .80), .16, .12, 0),
             "crystal": ((.004, .100, .105), (.030, .360, .340), (.55, 1, .96), .10, .08, 0), "string": ((.16, .11, .06), (.42, .32, .19), (.42, .32, .19), .7, .7, 0), "feather": ((.075, .040, .026), (.40, .30, .21), (.55, .44, .33), .75, .7, 0)}
    for number, chart in enumerate(charts):
        S, seed = chart.scale, (number * 7919) % (512 * 512)
        for cell in chart.cells:
            pts, k = [(chart.x + p[0] * S, chart.y + p[1] * S) for p in cell.pts], len(cell.pts)
            area = sum(a[0] * b[1] - a[1] * b[0] for a, b in zip(pts, pts[1:] + pts[:1])); turn = 1 if area > 0 else -1
            lines = []
            for (a, b), angle in zip(zip(pts, pts[1:] + pts[:1]), cell.edges):
                l = hypot(b[0] - a[0], b[1] - a[1])
                if l < 1e-6: continue
                nx, ny = -(b[1] - a[1]) / l * turn, (b[0] - a[0]) / l * turn
                lines.append((nx, ny, -(nx * a[0] + ny * a[1]), angle, cell.true if k == 4 and abs(ny) > .9 else 1.0))
            quad = k == 4 and len(lines) == 4
            kind = cell.kind; dark, light, worn, rough, rough_worn, metal = looks[kind]
            low, high = cell.open; m = len(low); y0, y1, y2, y3 = (cell.ny + cell.ny)[:4]
            cutting = kind == "blade" and max(cell.edges) > 1.9
            wear = {"steel": .0052, "blade": .0046, "well": .0046, "brass": .0050, "wood": .0055, "oak": .013, "leather": .004, "board": .005, "gem": .004, "crystal": .008}.get(kind, .002)
            roll = {"steel": .0050, "blade": .0030, "well": .0030, "brass": .0045, "oak": .016, "wood": .006, "crystal": .004}.get(kind, .003)
            for j in range(max(0, int(min(p[1] for p in pts) - 2.5)), min(SIZE, int(max(p[1] for p in pts) + 3.5))):
                Y = j + .5
                for i in range(max(0, int(min(p[0] for p in pts) - 2.5)), min(SIZE, int(max(p[0] for p in pts) + 3.5))):
                    X, o = i + .5, j * SIZE + i
                    d = [a * X + b * Y + c for a, b, c, _, _ in lines]
                    q = min(d); q = 0.0 if q > 0 else q
                    if q < -2.6 or q <= best[o]: continue
                    best[o] = q
                    if quad:
                        s, t = d[3], d[0]
                        s = clamp(s / (s + d[1] + 1e-9)) if s > 0 else 0.0; t = clamp(t / (t + d[2] + 1e-9)) if t > 0 else 0.0
                        s, t = t, s  # t goes across from edge 3 to edge 1, s along from edge 0 to edge 2
                        u = s * (m - 1); a = int(u); b = min(a + 1, m - 1); u -= a
                        l0, l1 = low[a] + (low[b] - low[a]) * u, high[a] + (high[b] - high[a]) * u
                        wide = l0 + (l1 - l0) * clamp(t * 2 - .5)
                        up = (y0 + (y1 - y0) * t) * (1 - s) + (y3 + (y2 - y3) * t) * s
                    else: wide, up, s, t = low[0], sum(cell.ny) / k, .5, .5
                    x, y = (X - chart.x) / S, (Y - chart.y) / S
                    e, w, h, crack = 0.0, 0.0, 0.0, 0.0
                    n1 = rough_noise[(int(y * 900) * 512 + int(x * 700) % 512 + seed) % 262144]
                    n2 = grain[(int(y * 1500) * 512 + int(x * 260) % 512 + seed * 3) % 262144]
                    border = 1.0
                    for c, (_, _, _, angle, true) in zip(d, lines):
                        if angle > .12:
                            c = c * true / S if c > 0 else 0.0
                            if c < border: border = c
                            f = angle if angle < 1 else 1.0
                            v = 1 - c / (wear * (.35 + 1.3 * n1))
                            if v > 0 and v * f > e: e = v * f
                            v = 1 - c / roll
                            if v > 0: h -= .5 * roll * v * v * .75 * f
                        elif angle < -.12:
                            c = c * true / S if c > 0 else 0.0
                            v = 1 - c / .010
                            if v > crack: crack = v
                    g = .30 + .30 * up + .55 * (n1 - .5) + .35 * (wide - .5)
                    ro, me = rough + .16 * (n1 - .5), metal
                    if kind in ("blade", "steel", "well"):
                        f = fine[(int(y * 1600) * 512 + int(x * 160) % 512 + seed) % 262144]
                        g += .22 * (f - .5) + (.62 if cutting else 0)
                        ro += .10 * (f - .5) - (.08 if cutting else 0)
                        h += .00022 * n1
                    elif kind == "brass":
                        v = (border - .0075) / .0011  # one thin line follows every edge of the broad sides
                        if -2 < v < 2 and border < .5: v = exp(-v * v); h -= .0007 * v; g -= .55 * v
                        h += .0005 * n1
                    elif kind in ("wood", "oak", "board"):
                        z = n2 * 7 + y * (34 if kind == "oak" else 70); z -= int(z)
                        z = (1 - abs(2 * z - 1)) ** 3
                        g += .42 * (n2 - .5) - .42 * z; h -= (.0006 if kind == "oak" else .0005) * z; ro += .10 * z
                        if kind == "board":
                            z = abs((y * 9.5 + 40) % 1 - .5)
                            if z > .485: g -= .5; h -= .0012
                        if kind == "oak":  # a carved line inside every edge
                            v = (border - .026) / .0042
                            if -2 < v < 2 and border < .5: v = exp(-v * v); h -= .0036 * v; g -= .60 * v
                    elif kind == "leather":
                        z = (x * 31 + y * 9) % 1; z = min(z, 1 - z) * 2
                        v = clamp(1 - z / .30); h -= .0014 * v * v; g -= .60 * v * v; g += .35 * clamp((z - .75) * 4)
                        h += .0006 * fine[(int(y * 2400) * 512 + int(x * 2400) % 512) % 262144]
                    elif kind == "feather":
                        z = (abs(y * 40 % 1 - .5) + x * 260) % 1; g += .5 * abs(z - .5); h += .0003 * z
                    elif kind in ("gem", "crystal"):
                        g += .30 * s + .25 * (n1 - .5)
                        v = clamp(.40 + .28 * up + .35 * (n1 - .4) + .5 * e) * (1 if kind == "crystal" else .85)
                        c = 3 * o; glow[c], glow[c + 1], glow[c + 2] = int(70 + 105 * v * v), int(150 + 105 * v), int(150 + 95 * v)
                    g = clamp(g - .45 * crack)
                    shut = .34 + .66 * clamp(wide * 1.25)
                    e = e * e * (3 - 2 * e) * (.55 + .45 * clamp(wide * 1.5)) * .92
                    c = 3 * o
                    for z in range(3):
                        v = (dark[z] + (light[z] - dark[z]) * g) * shut
                        tone[c + z] = v + (worn[z] - v) * e
                    tall[o] = h
                    gloss[c] = int(255 * (.30 + .70 * clamp(wide * 1.2))); gloss[c + 1] = int(255 * clamp(ro + (rough_worn - ro) * e, .08, .95)); gloss[c + 2] = int(255 * clamp(me + .2 * e * (me > 0)))
        for (cx, cy), (ux, uy), which, size, stretch in chart.signs:  # signs are cut in after everything else
            inside, R = sign(which), size * S
            ox, oy, glowing, l = chart.x + cx * S, chart.y + cy * S, which < 100, size * S
            for j in range(max(0, int(oy - 1.35 * R * max(1, stretch))), min(SIZE, int(oy + 1.35 * R * max(1, stretch)) + 1)):
                for i in range(max(0, int(ox - 1.35 * R)), min(SIZE, int(ox + 1.35 * R) + 1)):
                    o = j * SIZE + i
                    if best[o] < 0: continue
                    dx, dy = (i + .5 - ox) / R, (j + .5 - oy) / R / stretch
                    d = inside(dx * uy - dy * ux, dx * ux + dy * uy) * R  # in pixels
                    v, c = clamp(d / 1.4 + .5), 3 * o
                    halo = clamp(1 + d / (.20 * R)) if d < 0 else 1.0
                    if halo <= 0: continue
                    if glowing:
                        core = clamp(d / (.10 * R))
                        for z in range(3):
                            tone[c + z] = lerp(tone[c + z] * (1 - .62 * halo), (.010, .230, .215)[z], v)
                            glow[c + z] = max(glow[c + z], int(v * lerp((30, 170, 165)[z], (165, 255, 244)[z], core)), int((halo ** 2) * (4, 46, 45)[z]))
                        gloss[c + 1] = int(lerp(gloss[c + 1], 80, v)); gloss[c + 2] = int(lerp(gloss[c + 2], 0, v)); tall[o] -= .0012 * v
                    else:
                        for z in range(3): tone[c + z] *= 1 - .58 * v
                        tall[o] -= .0050 * clamp(d / (.09 * R))
    scale = array("f", bytes(4 * N))
    curve = [int(255 * (12.92 * c if c <= .0031308 else 1.055 * c ** (1 / 2.4) - .055) + .5) for c in (i / 4095 for i in range(4096))]
    color = bytes(curve[int(v * 4095)] if v < 1 else 255 for v in tone)
    bumps = bytearray(b"\x80\x80\xff" * N)
    for chart in charts:
        S = chart.scale
        for j in range(max(1, int(chart.y + chart.box[1] * S) - 2), min(SIZE - 1, int(chart.y + (chart.box[1] + chart.box[3]) * S) + 3)):
            for i in range(max(1, int(chart.x + chart.box[0] * S) - 2), min(SIZE - 1, int(chart.x + (chart.box[0] + chart.box[2]) * S) + 3)):
                o = j * SIZE + i
                if best[o] < -5: continue
                a, b, c, d = (o + k if best[o + k] > -5 else o for k in (1, -1, SIZE, -SIZE))
                x, y = (tall[b] - tall[a]) * S * .5, (tall[d] - tall[c]) * S * .5
                if x == y == 0: continue
                l = 1 / sqrt(x * x + y * y + 1)
                c = 3 * o; bumps[c], bumps[c + 1], bumps[c + 2] = int(42.5 + 42.5 * x * l + .5) * 3, int(42.5 + 42.5 * y * l + .5) * 3, int(127.5 + 127.5 * l + .5)
    used = sum(1 for v in best if v > -5) / N
    # Whatever is empty takes over the nearest painted place, so no dark seams show from far away.
    color, done = bytearray(color), bytearray(1 if v > -5 else 0 for v in best)
    front = [o for o in range(N) if done[o] and not (done[o - 1] and done[(o + 1) % N] and done[o - SIZE] and done[(o + SIZE) % N])]
    while front:
        fresh = []
        for o in front:
            for q in (o - 1, o + 1, o - SIZE, o + SIZE):
                if 0 <= q < N and not done[q]:
                    done[q] = 1; fresh.append(q)
                    for data in (color, bumps, gloss, glow): data[3 * q:3 * q + 3] = data[3 * o:3 * o + 3]
        front = fresh
    color = bytes(color)
    look(f"picture: {S and charts[0].scale / charts[0].res:.0f} pixels per meter on the weapons, {used:.0%} of it used")
    return color, bytes(bumps), bytes(gloss), bytes(glow)


def save(path, data, size=SIZE):
    """Write rows of RGB bytes as a PNG."""
    out, above, w = [], bytes(size * 3), size * 3
    for j in range(size):
        row = data[j * w:(j + 1) * w]
        left = bytes((a - b) & 255 for a, b in zip(row, bytes(3) + row[:-3])); up = bytes((a - b) & 255 for a, b in zip(row, above))
        half = bytes((a - (b + c) // 2) & 255 for a, b, c in zip(row, bytes(3) + row[:-3], above))
        out.append(min((b"\1" + left, b"\2" + up, b"\3" + half), key=lambda q: sum(v if v < 128 else 256 - v for v in q[1::2]))); above = row
    part = lambda k, d: struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(b"".join(out), 9)) + part(b"IEND", b""))


def add_part(s, name, part, material, at=(0, 0, 0), rot=(0, 0, 0), parent=None):
    """Add a finished shape with its places in the picture and its hard edges."""
    ident, order = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}")), {}
    for f in part.faces:
        for a, b in zip(f, f[1:] + f[:1]): order.setdefault((min(a, b), max(a, b)), len(order))
    def place(cell, k): c = cell.chart; return (c.x + cell.pts[k][0] * c.scale) / SIZE, (c.y + cell.pts[k][1] * c.scale) / SIZE
    commands = [{"op": "mesh.add", "id": ident, "meshID": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}/mesh")), "name": name,
                 "positions": b64("d", (v for p in part.points for v in p)), "counts": b64("I", map(len, part.faces)), "indices": b64("I", (i for f in part.faces for i in f)),
                 "uvs": b64("f", (v for cell, spots in part.spots for k in spots for v in place(cell, k)))}]
    smooth = [i for i, g in enumerate(part.smooth) if g]
    if smooth: commands.append({"op": "mesh.edit", "id": ident, "operation": "shadeSmooth", "faces": smooth})
    sharp = [order[e] for e in part.hard if e in order]
    if smooth and sharp: commands.append({"op": "mesh.edit", "id": ident, "operation": "markSharp", "edges": sorted(sharp)})
    s.tool("automation_run", request=json.dumps({"version": 1, "label": name, "commands": commands}, separators=(",", ":")))
    s.tool("material_assign", object=name, material=material, slot=0)
    s.place(name, at, rot)
