"""Feathers, wings, trumpet flowers, leaves and painted pictures for the hummingbird scene. Standard library only.

One unit is about five centimetres, so the bird is near two units long. The bird faces +X, up is +Y, its right side is +Z.
"""
from kit import *
from array import array
from base64 import b64encode
import json, struct, uuid, zlib


# ---- Small tools ---------------------------------------------------------
def pack(code, values): return b64encode(array(code, values).tobytes()).decode("ascii")


class Sheet:
    """A mesh with its own texture places: every point carries a (u, v)."""
    def __init__(self): self.points, self.uvs, self.faces, self.slots = [], [], [], []

    def point(self, p, uv=(0.0, 0.0)):
        self.points.append((float(p[0]), float(p[1]), float(p[2])))
        self.uvs.append(uv)
        return len(self.points) - 1

    def grid(self, rows, uvs, slot=0, closed=False):
        """rows[j][i] with j along and i across. Outside is the side where across x along points."""
        ids = [[self.point(p, t) for p, t in zip(row, ts)] for row, ts in zip(rows, uvs)]
        n = len(rows[0])
        for a, b in zip(ids, ids[1:]):
            for i in range(n if closed else n - 1):
                k = (i + 1) % n
                self.faces.append((a[i], a[k], b[k], b[i]))
                self.slots.append(slot)
        return self

    def join(self, mesh, slot=0, uv=(0.5, 0.5), place=lambda p: p, uvs=None):
        """Add a kit.Mesh or a Sheet."""
        base = len(self.points)
        own = getattr(mesh, "uvs", None)
        for i, p in enumerate(mesh.points): self.point(place(p), own[i] if own else uv)
        o, x, y, z = (place(p) for p in ((0, 0, 0), (1e-3, 0, 0), (0, 1e-3, 0), (0, 0, 1e-3)))
        mirrored = dot(cross(sub(x, o), sub(y, o)), sub(z, o)) < 0  # such a place turns the faces inside out
        for f, k in zip(mesh.faces, mesh.slots):
            f = tuple(base + i for i in f)
            self.faces.append(f[::-1] if mirrored else f)
            self.slots.append(slot if slot is not None else k)
        return self

    def tidy(self):
        faces, slots = [], []
        for f, k in zip(self.faces, self.slots):
            out = []
            for i in f:
                if not out or length(sub(self.points[i], self.points[out[-1]])) > 1e-6: out.append(i)
            if len(out) > 1 and length(sub(self.points[out[0]], self.points[out[-1]])) <= 1e-6: out.pop()
            if len(out) == 4:
                # a strongly bent or crossed quad becomes two triangles
                a, b, c, d = (self.points[i] for i in out)
                one, two = cross(sub(b, a), sub(c, a)), cross(sub(c, a), sub(d, a))
                three, four = cross(sub(b, a), sub(d, a)), cross(sub(c, b), sub(d, b))
                if min(dot(unit(one), unit(two)), dot(unit(three), unit(four))) < .6:
                    if dot(unit(one), unit(two)) >= dot(unit(three), unit(four)): out = [(out[0], out[1], out[2]), (out[0], out[2], out[3])]
                    else: out = [(out[0], out[1], out[3]), (out[1], out[2], out[3])]
                    for f3 in out: faces.append(f3); slots.append(k)
                    continue
            if len(out) >= 3:
                faces.append(tuple(out)); slots.append(k)
        used = sorted({i for f in faces for i in f})
        new = {o: n for n, o in enumerate(used)}
        self.points, self.uvs = [self.points[i] for i in used], [self.uvs[i] for i in used]
        self.faces, self.slots = [tuple(new[i] for i in f) for f in faces], slots
        return self


def put(s, name, sheet, materials, at=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
    """Add a Sheet to the scene, smooth, with its texture places."""
    if isinstance(materials, str): materials = [materials]
    sheet.tidy()
    ids = [str(uuid.uuid5(uuid.NAMESPACE_URL, f"{s.name}/{name}{end}")) for end in ("", "/mesh")]
    request = {"version": 1, "label": name, "commands": [
        {"op": "mesh.add", "id": ids[0], "meshID": ids[1], "name": name,
         "positions": pack("d", [v for p in sheet.points for v in p]),
         "counts": pack("I", [len(f) for f in sheet.faces]),
         "indices": pack("I", [i for f in sheet.faces for i in f]),
         "uvs": pack("f", [v for f in sheet.faces for i in f for v in sheet.uvs[i]]),
         "materials": pack("I", sheet.slots)},
        {"op": "mesh.edit", "id": ids[0], "operation": "shadeSmooth", "target": "all"}]}
    s.tool("automation_run", request=json.dumps(request, separators=(",", ":")))
    for slot, material in enumerate(materials): s.tool("material_assign", object=name, material=material, slot=slot)
    s.place(name, at, rot, scale)
    return name


def euler(x, y, z):
    """Degrees for Scene.place from the three axes of a turned frame."""
    b = -x[2]
    return tuple(a * 180 / pi for a in (atan2(y[2], z[2]), atan2(b, hypot(y[2], z[2])), atan2(x[1], x[0])))


def quaternion(x, y, z):
    """(x, y, z, w) from three axes."""
    m = ((x[0], y[0], z[0]), (x[1], y[1], z[1]), (x[2], y[2], z[2]))
    t = m[0][0] + m[1][1] + m[2][2]
    if t > 0:
        k = sqrt(t + 1) * 2
        return ((m[2][1] - m[1][2]) / k, (m[0][2] - m[2][0]) / k, (m[1][0] - m[0][1]) / k, k / 4)
    i = max(range(3), key=lambda a: m[a][a]); j, l = (i + 1) % 3, (i + 2) % 3
    k = sqrt(1 + m[i][i] - m[j][j] - m[l][l]) * 2
    q = [0.0] * 4
    q[i], q[j], q[l], q[3] = k / 4, (m[j][i] + m[i][j]) / k, (m[l][i] + m[i][l]) / k, (m[l][j] - m[j][l]) / k
    return tuple(q)


def spline(points, t):
    """Catmull-Rom through tuples of any size. t runs from 0 to len - 1."""
    n = len(points) - 1
    t = clamp(t, 0, n); i = min(int(t), n - 1); f = t - i
    a, b, c, d = points[max(i - 1, 0)], points[i], points[i + 1], points[min(i + 2, n)]
    return tuple(.5 * (2 * q + (r - p) * f + (2 * p - 5 * q + 4 * r - w) * f * f + (3 * q - p - 3 * r + w) * f ** 3)
                 for p, q, r, w in zip(a, b, c, d))


def curve(points, steps): return [spline(points, (len(points) - 1) * i / steps) for i in range(steps + 1)]


# ---- Painted pictures ----------------------------------------------------
def srgb(x): return 12.92 * x if x <= .0031308 else 1.055 * x ** (1 / 2.4) - .055
_TONE = [min(255, int(255 * srgb(i / 4095) + .5)) for i in range(4096)]


def png(path, width, height, rows):
    """rows yields bytes of width * 3."""
    raw = b"".join(b"\x01" + row[:3] + bytes((a - b) & 255 for a, b in zip(row[3:], row)) for row in rows)
    def part(tag, data): return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
                     + part(b"IDAT", zlib.compress(raw, 9)) + part(b"IEND", b""))


def paint(path, width, height, color):
    """color(u, v) gives linear rgb. v = 0 is the top line, as MacPoly reads texture places."""
    def line(y):
        v, out = (y + .5) / height, bytearray()
        for x in range(width):
            for c in color((x + .5) / width, v): out.append(_TONE[int(clamp(c) * 4095)])
        return bytes(out)
    png(path, width, height, (line(y) for y in range(height)))


# ---- Feathers ------------------------------------------------------------
def vane(m, place, long, wide, slot=0, cell=(0, 0, 1, 1), shape=((0, .62), (.52, 1.14), (1.04, .80)), across=(-1, 0, 1)):
    """One small feather of four faces, which the live subdivide turns into a smooth rounded one.
    place(a, l) gives the 3D point for a across and l along, in metres. cell is the part of the picture (u0, v0, u1, v1)."""
    rows, uvs = [], []
    for v, w in shape:
        rows.append([place(u * w * wide / 2, v * long) for u in across])
        uvs.append([(lerp(cell[0], cell[2], .5 + .5 * u), lerp(cell[1], cell[3], v / shape[-1][0])) for u in across])
    m.grid(rows, uvs, slot)


CELLS = 4
def cell(i):
    x, y = i % CELLS, i // CELLS
    e = .004
    return (x / CELLS + e, y / CELLS + e, (x + 1) / CELLS - e, (y + 1) / CELLS - e)


def shell(m, rows, uvs, thick=.004, slot=0, closed=False, back=None, sides=False, rim=True):
    """A thin sheet with two sides, so that light from behind glows through whichever side one looks at."""
    n, h = len(rows[0]), len(rows)
    def normal(j, i):
        a = sub(rows[j][(i + 1) % n] if closed else rows[j][min(i + 1, n - 1)], rows[j][(i - 1) % n] if closed else rows[j][max(i - 1, 0)])
        b = sub(rows[min(j + 1, h - 1)][i], rows[max(j - 1, 0)][i])
        c = cross(a, b)
        return unit(c) if length(c) > 1e-12 else (0, 0, 0)
    up = [[add(p, mul(normal(j, i), thick / 2)) for i, p in enumerate(row)] for j, row in enumerate(rows)]
    down = [[add(p, mul(normal(j, i), -thick / 2)) for i, p in enumerate(row)] for j, row in enumerate(rows)]
    m.grid(up, uvs, slot, closed)
    # close the thin edge at the end, and along the sides when asked
    rims = [(up[-1], down[-1], uvs[-1])] * rim + ([([r[0] for r in up][::-1], [r[0] for r in down][::-1], [r[0] for r in uvs][::-1]),
                                            ([r[-1] for r in up], [r[-1] for r in down], [r[-1] for r in uvs])][::1] if sides else [])
    for k, (a, b, c) in enumerate(rims, 0 if rim else 1):
        m.grid([a, b] if k != 2 else [b, a], [c, c], slot)
    if closed:
        first = len(m.faces)
        m.grid(down, uvs, slot if back is None else back, True)
        for k in range(first, len(m.faces)): m.faces[k] = m.faces[k][::-1]
    else: m.grid([r[::-1] for r in down], [r[::-1] for r in uvs], slot if back is None else back)


# ---- Body ----------------------------------------------------------------
# Along the bird from the bill base to under the tail: x, y, dorsal radius, ventral radius, half width.
BODY = [(.225, -.006, .024, .023, .025), (.150, -.001, .060, .052, .054), (.065, .006, .112, .098, .100), (-.030, .000, .141, .130, .127),
        (-.105, -.052, .142, .146, .131), (-.168, -.140, .138, .160, .136), (-.228, -.250, .150, .188, .165), (-.292, -.375, .162, .196, .182),
        (-.360, -.505, .152, .178, .172), (-.428, -.630, .124, .140, .140), (-.488, -.742, .088, .096, .100), (-.535, -.835, .052, .056, .064), (-.565, -.900, .016, .018, .022)]
LAST = len(BODY) - 1
SHOULDER = (-.232, -.150, .105)
EYE = (2.36, 1.40)   # place on the body: along, turn (0 is the back, pi the belly)


def skin(k, turn, out=0.0):
    """Point and outward direction on the body. k runs along BODY; turn 0 is the back and +pi/2 the right side."""
    x, y, up, down, wide = spline(BODY, k)
    a, b = spline(BODY, k - .02), spline(BODY, k + .02)
    t = unit((b[0] - a[0], b[1] - a[1], 0))
    back = (t[1], -t[0], 0)
    c, s_ = cos(turn), sin(turn)
    h = up if c > 0 else down
    p = (x + back[0] * h * c, y + back[1] * h * c, wide * s_)
    n = unit((back[0] * c / max(h, 1e-3), back[1] * c / max(h, 1e-3), s_ / max(wide, 1e-3)))
    return add(p, mul(n, out)), n


def body_core(shrink=-.012):
    """The closed shape under the feathers. Slots by region come from `coat`."""
    m, n, steps = Sheet(), 20, 40
    rows = [[skin(LAST * j / steps, tau * i / n, max(shrink, -.5 * spline(BODY, LAST * j / steps)[4]))[0] for i in range(n)] for j in range(steps + 1)]
    ids = [[m.point(p) for p in row] for row in rows]
    for j in range(steps):
        for i in range(n):
            k = (i + 1) % n
            m.faces.append((ids[j][i], ids[j + 1][i], ids[j + 1][k], ids[j][k]))
            m.slots.append(0)
    q = rows[1]
    return m


def coat(k, turn, rng):
    """Which feather grows here: (slot, picture cells). Slots: 0 green, 1 throat, 2 soft."""
    belly = abs(pi - abs(turn if turn <= pi else turn - tau))   # 0 under the belly, pi on the back
    side = abs(belly)
    wob = .10 * noise(k * 3.1, turn * 4, 2, 5)
    eye = hypot((k - EYE[0]) * .085, (side - (pi - EYE[1])) * .125)
    # black line from the bill through the eye and the chin
    if k < .9 and side < 1.75: return 2, (12,)
    if side < 1.80 and k < 2.2 and side > 1.25: return 2, (12,)
    if eye < .050: return 2, (12,)
    # white spot behind the eye
    if hypot((k - EYE[0] - .95) * .8, (side - (pi - EYE[1]) - .10) * 1.25) < .30: return 2, (13,)
    if hypot((k - EYE[0] - .55) * .9, (side - (pi - EYE[1]) + .05) * 1.4) < .34: return 2, (12,)
    edge = 1.30 + .20 * smoothstep(2.2, 4.2, k) + wob
    low = 5.05 + .55 * cos(side * 1.05) + 2 * wob
    if side < edge and k < low:
        return 1, ((4, 5, 6, 4) if k < low - .35 else (7, 4, 5))
    if side < edge + .28 and 3.0 < k < 5.6: return 2, (12, 10)
    breast = 1.18 + .25 * smoothstep(5, 7, k) - .30 * smoothstep(7.5, 10.5, k) + 1.5 * wob
    # pale belly, light gray sides, dusky olive, then the green of the back, without a hard step
    d = side - breast + rng.gauss(0, .10)
    if d < -.60: return 2, (8, 8, 15, 14)
    if d < -.30: return 2, (8, 15, 14, 14, 9)
    if d < -.02: return 2, (14, 14, 11, 9)
    if d < .20: return 2, (11, 11, 14, 10)
    if d < .42: return 2, (10, 11, 10)
    if k < 1.9: return 0, (1, 0)
    return 0, ((0, 0, 1, 2) if k < 5 else (0, 2, 1, 3, 2) if k < 9.5 else (3, 0, 1))


def plumage(seed=3, fine=1.0):
    """Every small feather of head and body, in rows from bill to tail, each following the flow of the body."""
    rng, m, count = random.Random(seed), Sheet(), 0
    k, row = .30, 0
    while k < LAST - .35:   # only the right half, the left one is its mirror
        speed = length(sub(spline(BODY, k + .05)[:2] + (0,), spline(BODY, k - .05)[:2] + (0,))) / .1
        size = (.0205 + .027 * smoothstep(2.6, 7.5, k)) * fine
        ring = [skin(k, tau * i / 24)[0] for i in range(24)]
        around_ = sum(length(sub(a, b)) for a, b in zip(ring, ring[1:] + ring[:1]))
        n = max(8, int(around_ / (size * .62)))
        # two short rows of soft feathers grow where one row of green ones does
        for i, extra in [(i, e) for i in range(n) for e in (0, 1)]:
            turn = (tau * (i + .5 * ((row + extra) % 2) + rng.uniform(-.16, .16)) / n) % tau
            at = k + (extra * .33 * size + rng.uniform(-.14, .14) * size) / speed
            side = turn if turn <= pi else turn - tau
            slot, cells = coat(at, turn, rng)
            soft = slot == 2 and cells[0] in (8, 9, 11, 10, 14)
            if slot == 2 and cells[0] == 12: slot = 3
            if turn > pi or extra and not soft: continue
            fine_ = size * .74 if soft else size
            long = fine_ * (3.1 if soft else 1.75 if slot == 1 else 2.0) * rng.uniform(.88, 1.14)
            wide = fine_ * (1.05 if slot == 1 else 1.0) * rng.uniform(.9, 1.1)
            r = max(.02, spline(BODY, at)[4])
            if min(hypot((at + q * long / speed - EYE[0]) * speed, (side - EYE[1]) * .125) for q in (.1, .5, .95)) < .040: continue
            lift = size * (.30 if slot == 1 else .34 if not soft else .08) * rng.uniform(.7, 1.4)
            roll, turned = rng.gauss(0, .06 if soft else .10 if slot else .13) * wide, rng.gauss(0, .16 if soft else .09)
            def place(a, l, at=at, turn=turn):
                f = l / long
                p, nrm = skin(at + l / speed, turn + (a + turned * l) / r, 0)
                bulge = wide * (.09 if soft else .20) * (1 - (2 * a / wide) ** 2)
                return add(p, mul(nrm, .001 + lift * (f ** .8) * (1 - .25 * f * f) + bulge * f + roll * (2 * a / wide) * f))
            first = len(m.faces)
            vane(m, place, long, wide, slot, cell(rng.choice(cells)), ((0, .9), (.5, 1.42), (1.04, .74)) if soft else ((0, .62), (.52, 1.14), (1.04, .80)), (-1, 1) if soft else (-1, 0, 1))
            # a feather that folds over a tight bend is left out
            ways = [unit(cross(sub(m.points[f[i]], m.points[f[i - 1]]), sub(m.points[f[(i + 1) % 4]], m.points[f[i]]))) for f in m.faces[first:] for i in range(4)]
            if min(dot(x, y) for x in ways for y in ways) < .25:
                del m.faces[first:], m.slots[first:]
                continue
            count += 1
        k += size * .66 / speed
        row += 1
    # across x along points inward here, so turn every feather over
    m.faces = [f[::-1] for f in m.faces]
    return m, count


def head_parts():
    """Slots: 0 eye, 1 eye ring, 2 bill, 3 mouth line."""
    m = Sheet()
    for sign in (1, -1):
        p, n = skin(EYE[0], sign * EYE[1], -.014)
        m.join(sphere(.041, 16, 10), 0, place=lambda q: add(p, q))
        u, v = frame(n)
        ring = torus(.0375, .0062, 20, 6)
        m.join(ring, 1, place=lambda q: add(add(p, mul(n, .0165)), add(add(mul(u, q[0]), mul(v, q[2])), mul(n, q[1] * 1.1))))
        # the sun and the sky in the eye
        for way, size in (((.42, .62, sign * .66), .0092), ((-.35, -.30, sign * .88), .0042)):
            w = unit(way); a, b = frame(w)
            m.join(sphere(1, 12, 6), 4, place=lambda q: add(add(p, mul(w, .0402)), add(add(mul(a, q[0] * size), mul(b, q[2] * size * .8)), mul(w, q[1] * .0016))))
    # The bill: two halves that taper and bend down very slightly.
    def axis(t): return (.195 + .46 * t, -.005 + .012 * t - .030 * t * t, 0)
    for low in (0, 1):
        rows, uvs = [], []
        for j in range(15):
            t = j / 14 * (1 if not low else .985)
            c, r = axis(t), lerp(.0245, .0066, t ** .62) * (1 if t < .97 else .75)
            row = []
            for i in range(7):
                a = pi * i / 6
                x, y = cos(a) * r * 1.12, sin(a) * r * (1.05 if not low else -.80)
                row.append((c[0], c[1] + y + (.0012 if not low else -.0012), -x if low else x))
            row.append(row[0]); rows.append(row); uvs.append([(0, 0)] * 8)
        end = axis(1.004 if not low else .99)
        rows.append([end] * 8); uvs.append([(0, 0)] * 8)
        m.grid(rows, uvs, 2)
    # nostril grooves
    for sign in (1, -1):
        m.join(tube([(.245 + .05 * t, .009 - .002 * t, sign * (.0205 - .003 * t)) for t in (0, .33, .66, 1)], [.0012, .0032, .0028, .0008], 8), 3)
    return m


def feet():
    """Two tiny dark feet folded into the belly. Slots: 0 skin, 1 claw."""
    m = Sheet()
    for sign in (1, -1):
        root, n = skin(8.6, sign * 2.62, -.02)
        knee = add(root, (.055, -.035, .004 * sign))
        m.join(tube(curve([root, mix(root, knee, .5), knee], 6), .0095, 5), 0)
        for i, spread in enumerate((-.024, -.004, .018)):
            tip = [knee, add(knee, (.030, .004, spread * .6)), add(knee, (.050, -.014, spread)), add(knee, (.040, -.036, spread * 1.1))]
            m.join(tube(curve(tip, 5), [lerp(.0085, .0058, j / 5) for j in range(6)], 5), 0)
            claw = [tip[-1], add(tip[-1], (-.010, -.010, 0)), add(tip[-1], (-.022, -.008, 0))]
            m.join(tube(curve(claw, 5), [.0052, .0046, .0036, .0026, .0014, .0004], 6), 1)
        back = [knee, add(knee, (-.012, -.020, 0)), add(knee, (.004, -.040, 0))]
        m.join(tube(curve(back, 7), .0065, 5), 0)
    return m


# ---- Long feathers -------------------------------------------------------
def quill(m, root, out, side, up, long, wide, bend=0.0, sag=0.0, lead=.36, tip=.80, along=None, blunt=.34, slot=0, shaft=1, roll=0.0, notch=None):
    """A long feather from root along `out`; `side` is its trailing side and `up` its upper face.
    bend curves it toward side, sag curls the tip down. The leading half is the narrower one."""
    def spine(v): return add(add(add(root, mul(out, long * v)), mul(side, bend * long * v * v)), mul(up, -sag * long * v * v))
    def outline(v):
        body = .30 + .70 * smoothstep(.02, .30, v)
        return body * (sqrt(max(0, 1 - ((v - tip) / (1 - tip)) ** 2)) if v > tip else 1) * smoothstep(-.02, .05, v)
    rows, uvs = [], []
    for v in along:
        c, d = spine(v), unit(sub(spine(min(1, v + .01)), spine(max(0, v - .01))))
        s_ = unit(sub(side, mul(d, dot(side, d))))
        w = wide * (outline(v) if v < 1 else blunt)
        row, uv = [], []
        for f in (0, lead * .55, lead, lead + (1 - lead) * .5, 1):
            a = (f - lead) * w
            h = -.13 * w * ((f - lead) / (1 - lead)) ** 2 + roll * a
            row.append(add(c, add(mul(s_, a), mul(up, h))))
            uv.append((f, .005 + .99 * v))
        rows.append(row); uvs.append(uv)
    # rows run toward the trailing side, and along points out: side x out has to be the lower face
    shell(m, [r[::-1] for r in rows], [u[::-1] for u in uvs], .0035, slot)
    path = [add(spine(k / 7 * .97), mul(up, .001)) for k in range(8)]
    m.join(tube(path, [lerp(.0062, .0011, (k / 7) ** .8) for k in range(8)], 4), shaft)


LONG, SHORT = (0, .05, .18, .36, .56, .72, .85, .94, 1), (0, .08, .30, .60, .84, 1)

# length, angle from the leading edge, place on the hand, width
PRIMARIES = [(1.02, -3, 1.00, .118), (1.06, 4, .93, .142), (1.04, 11, .86, .150), (.985, 18.5, .78, .154), (.91, 26.5, .70, .154),
             (.83, 35, .61, .150), (.745, 44, .52, .145), (.665, 53, .42, .140), (.60, 62, .32, .135), (.545, 71, .22, .130)]
SECONDARIES = [(.500, 79, .12, .125), (.465, 86, .02, .120), (.430, 92, -.08, .118), (.395, 98, -.18, .115), (.355, 104, -.28, .110), (.31, 111, -.38, .105)]


def wing(seed=4):
    """The right wing, spread flat. +X runs out along the leading edge, +Y is the upper face and +Z the trailing side.
    Slots: 0 flight feather, 1 shaft, 2 green, 3 dusky lining."""
    m, rng = Sheet(), random.Random(seed)
    def hand(t): return (.155 + .165 * t, .012 - .010 * t, .010 + .012 * (1 - t)) if t >= 0 else (.155 + .30 * t, .012, .022 - .05 * t)
    for i, (long, angle, t, wide) in enumerate(PRIMARIES + SECONDARIES):
        a = angle * pi / 180
        out, side = (cos(a), 0, sin(a)), (-sin(a), 0, cos(a))
        root = add(hand(t), (0, -.0050 * (i - 6), 0))
        quill(m, root, out, side, (0, 1, 0), long * rng.uniform(.99, 1.01), wide, bend=.17 if i < 6 else .12 if i < 10 else .06, sag=.13 - .008 * min(i, 10),
              lead=.24 if i == 0 else .32 if i < 6 else .42, tip=.84 if i < 3 else .80 if i < 10 else .70, along=LONG if i < 10 else SHORT, blunt=.16 if i < 3 else .24 if i < 10 else .60, roll=.09)
    # Arm and hand under the small feathers.
    bone = curve([(-.05, 0, .03), (.02, .004, .035), (.10, .006, .020), (.17, .004, .008), (.26, 0, .004), (.35, -.006, .004), (.42, -.012, .010)], 8)
    m.join(tube(bone, [lerp(.040, .008, (j / 8) ** .8) for j in range(9)], 8), 2)
    for top in (1, -1):
        for r, (start, long, wide, n, lift) in enumerate(((.95, .30, .062, 17, .012), (.80, .215, .054, 21, .020), (.62, .150, .046, 25, .027), (.40, .100, .038, 30, .034), (.20, .070, .032, 34, .040))):
            for i in range(n):
                f = (i + .5 * (r % 2)) / (n - 1) + rng.uniform(-.008, .008)
                x = lerp(.44, -.06, f)
                a = lerp(4, 104, clamp(f * 1.02) ** 1.15) * pi / 180
                out, side = (cos(a), 0, sin(a)), (-sin(a), 0, cos(a))
                root = (x - .02 * r * cos(a), top * (lift + .010 * (1 - f)), -.012 + .026 * start * f + .018 * start)
                ln, wd = long * lerp(.80, 1.12, f) * rng.uniform(.92, 1.08), wide * rng.uniform(.92, 1.08)
                tilt = rng.gauss(0, .10)
                def place(a_, l):
                    v = l / ln
                    y = -lift * .80 * v * v + .012 * v + .16 * wd * (1 - (2 * a_ / wd) ** 2) * v + tilt * a_ * v
                    return add(add(root, mul(out, l)), add(mul(side, a_ + .10 * l * v), (0, top * y, 0)))
                first = len(m.faces)
                green = top > 0 and r >= 1
                vane(m, place, ln, wd, 2 if green else 3, cell(rng.choice((0, 1, 2, 3, 0) if green else (10, 10, 11))))
                if top < 0: m.faces[first:] = [f_[::-1] for f_ in m.faces[first:]]
    return m


def tail(seed=8):
    """A fanned, slightly forked tail, root at the origin. It runs along -Y, its upper side faces -X. Slots: 0 tail feather, 1 shaft, 2 green."""
    m, rng = Sheet(), random.Random(seed)
    for i in range(10):
        f = i - 4.5
        a = f * 9.5 * pi / 180
        depth = abs(f) - .5
        long = .47 + .032 * depth - .006 * depth * depth
        up = unit((-cos(a * .6), 0, sin(a) * .5))
        out = unit((.16 * abs(a), -cos(a), sin(a)))
        side = unit(cross(out, up)) if f > 0 else unit(cross(up, out))
        up = unit(cross(side, out)) if f < 0 else unit(cross(out, side))
        if up[0] > 0: up = mul(up, -1)
        root = (-.012 + .0075 * depth, .02, .009 * f)
        quill(m, root, out, side, up, long, .118, bend=-.05 * 0 + .04, sag=-.06, lead=.40, tip=.74, along=LONG, blunt=.42, roll=0)
    return m


# ---- Trumpet flower ------------------------------------------------------
class Trumpet:
    """A trumpet bloom that opens along +Y, with its base at the origin. One unit long before `size`."""
    def __init__(self, seed=1, flare=1.0, open_=1.0):
        self.seed, self.flare, self.open = seed, flare, open_
        self.cache = {}

    def lobe(self, a):
        c = abs(cos(2.5 * a + .15 * sin(a + self.seed)))
        return c ** .55

    def ray(self, a, steps=60):
        """The profile of one direction: (radius, height) from base to rim, for v from 0 to 1."""
        e = self.lobe(a)
        whim = noise(cos(a) * 1.4, sin(a) * 1.4, self.seed, 3)
        path, r, y = [(.040, 0.0)], .040, 0.0
        reach = (.17 + .33 * e) * (1 + .10 * whim) * self.flare
        for j in range(1, steps + 1):
            v = (j - .5) / steps
            if v < .55:
                f = v / .55
                slope = lerp(.02, .17, smoothstep(.10, .55, f)) + .10 * smoothstep(.75, 1, f)
                step = .78 / (.55 * steps)
            else:
                f = (v - .55) / .45
                slope = lerp(.27, (1.72 + .22 * whim) * self.open * (.70 + .30 * e), smoothstep(0, .85, f))
                step = reach / (.45 * steps)
            r += sin(slope) * step; y += cos(slope) * step
            path.append((r, y))
        return path

    def at(self, a, v):
        key = round(a * 1000) % 6283
        path = self.cache.get(key) or self.cache.setdefault(key, self.ray(key / 1000))
        x = clamp(v) * (len(path) - 1); i = min(int(x), len(path) - 2); f = x - i
        r, y = lerp(path[i][0], path[i + 1][0], f), lerp(path[i][1], path[i + 1][1], f)
        w = smoothstep(.58, 1, v)
        ruffle = w * w * (.026 * sin(a * 15 + self.seed) + .022 * sin(a * 24 + 2 * self.seed) + .030 * noise(cos(a) * 4, sin(a) * 4, self.seed * 2.3, 9))
        crease = -.010 * w * (1 - abs(cos(2.5 * a)) ** .4) + .012 * w * exp(-((sin(2.5 * a)) / .10) ** 2) * 0
        rib = .0035 * cos(a * 20) * smoothstep(.15, .5, v) * (1 - w)
        y += ruffle + crease
        r += rib
        # a gentle arch of the whole tube
        bow = .10 * (1 - y / .8) ** 2 if y < .8 else 0
        return (r * cos(a) + bow, y, r * sin(a))

    def normal(self, a, v):
        return unit(cross(sub(self.at(a + .02, v), self.at(a - .02, v)), sub(self.at(a, min(1, v + .01)), self.at(a, max(0, v - .01)))))

    def mesh(self, around_=70, along=18):
        """Slots: 0 petal, 1 calyx, 2 filament, 3 anther, 4 pollen, 5 stigma."""
        m = Sheet()
        place_ = [(j / along) ** .82 for j in range(along + 1)]
        rows = [[self.at(tau * i / around_, place_[j]) for i in range(around_)] for j in range(along + 1)]
        # the last column repeats the first one, so that the picture does not run backward over the seam
        rows = [r + [r[0]] for r in rows]
        uvs = [[(i / around_, .005 + .99 * place_[j]) for i in range(around_ + 1)] for j in range(along + 1)]
        shell(m, [r[::-1] for r in rows], [u[::-1] for u in uvs], .006, 0, rim=False)
        # calyx
        def cup(a, v):
            tooth = .5 + .5 * cos(5 * a)
            h = v * (.13 + .10 * tooth ** 1.3)
            r = .026 + .036 * sqrt(clamp(v * 1.6)) + .010 * v + .012 * v * v * tooth
            return (r * cos(a) + .10 * (1 - h / .8) ** 2, h - .035, r * sin(a))
        cups = [[cup(tau * i / 20, j / 5) for i in range(21)] for j in range(6)]
        cups.insert(0, [(.108, -.045, 0)] * 21)
        shell(m, [r[::-1] for r in cups], [[(.5, .5)] * 21 for _ in cups], .007, 1)
        # stamens and pistil lean on the upper side of the tube and bend out of its mouth
        rng = random.Random(self.seed * 7)
        for i in range(5):
            a = tau * i / 5 + rng.uniform(-.2, .2)
            top = (.050 * cos(a) + .015, rng.uniform(.93, 1.05), .050 * sin(a))
            path = curve([(.09 + .012 * cos(a), .08, .012 * sin(a)), (.035 + .03 * cos(a), .45, .03 * sin(a)), (.045 * cos(a), .75, .045 * sin(a)), top], 8)
            m.join(tube(path, [lerp(.0092, .0058, j / 8) for j in range(9)], 5), 2)
            d = unit((cos(a) * .7, .45, sin(a) * .7)); u, v = frame(d)
            for lobe in (-1, 1):
                bean = sphere(1, 8, 6)
                def put_(q, lobe=lobe): return add(add(top, mul(v, .011 * lobe)), add(add(mul(d, q[1] * .040), mul(u, q[0] * .012)), mul(v, q[2] * .012)))
                m.join(bean, 3, place=put_)
                for _ in range(11):
                    q = unit((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1)))
                    c = put_(mul(q, 1.05)); g = rng.uniform(.0045, .0075)
                    m.join(box(g, g, g), 4, place=lambda k: add(c, k))
        top = (.012, 1.16, -.012)
        m.join(tube(curve([(.095, .06, 0), (.035, .45, 0), (.0, .80, 0), top], 8), .0078, 5), 5)
        for sign in (-1, 1): m.join(sphere(1, 8, 6), 5, place=lambda q: add(top, (q[0] * .018 + sign * .012, q[1] * .013 + .006, q[2] * .022)))
        return m


def flower_bud(long=.55, seed=1):
    """A closed bud along +Y. Slots: 0 petal, 1 calyx."""
    m = Sheet()
    def r(v): return (.030 + .062 * smoothstep(.15, .72, v)) * sqrt(max(0, 1 - (max(0, v - .72) / .28) ** 2)) * long / .55
    rows, uvs = [], []
    for j in range(12):
        v = j / 11
        rows.append([((r(v) * (1 + .10 * cos(5 * a + 3 * v))) * cos(a) + .05 * (1 - v) ** 2, v * long, r(v) * (1 + .10 * cos(5 * a + 3 * v)) * sin(a)) for a in (tau * i / 20 for i in range(21))])
        uvs.append([(i / 20, .42 + .30 * v) for i in range(21)])
    m.grid([q[::-1] for q in rows], [q[::-1] for q in uvs], 0)
    rows = [[((.022 + .030 * sqrt(v) + .006 * v) * cos(a) + .05, v * (.10 + .07 * (.5 + .5 * cos(5 * a))) - .02, (.022 + .030 * sqrt(v) + .006 * v) * sin(a)) for a in (tau * i / 20 for i in range(21))] for v in (j / 5 for j in range(6))]
    rows.insert(0, [(.05, -.025, 0)] * 21)
    shell(m, [q[::-1] for q in rows], [[(.5, .5)] * 21 for _ in rows], .006, 1)
    return m


# ---- Leaves and tendrils -------------------------------------------------
class Leaf:
    """A serrated leaf along +X from the origin, upper face +Y."""
    def __init__(self, long=.8, wide=.40, seed=1, droop=.22, fold=.35, teeth=11):
        self.long, self.wide, self.seed, self.droop, self.fold, self.teeth = long, wide, seed, droop, fold, teeth

    def at(self, u, v):
        """u from -1 to 1 across, v from 0 to 1 along."""
        w = self.wide / 2 * (sin(pi * v ** .72) ** .85 if 0 < v < 1 else 0) * (1 - .25 * v)
        tooth = (v * self.teeth) % 1
        w *= 1 + .13 * (tooth - .35) * smoothstep(.75, 1, abs(u)) * (1 if .04 < v < .97 else 0)
        rib = abs(sin(pi * (v * 8 - abs(u) * 2.2)))
        z = u * w
        y = abs(z) * self.fold * (1 - .4 * abs(u)) - self.droop * self.long * v * v + .008 * rib * smoothstep(0, .25, abs(u)) * (1 - .6 * abs(u)) \
            + .030 * noise(v * 3, u * 1.2, self.seed, 4) * abs(u) + .012 * sin(v * 17 + self.seed) * u * u
        return (self.long * v * (1 - .10 * self.droop * v), y, z + .05 * self.long * sin(v * 2.4 + self.seed) * v)

    def normal(self, u, v):
        return unit(cross(sub(self.at(u + .02, v), self.at(u - .02, v)), sub(self.at(u, min(1, v + .01)), self.at(u, max(0, v - .01)))))

    def mesh(self, along=44, across=6):
        """Slots: 0 leaf, 1 rib."""
        m = Sheet()
        us = [2 * i / across - 1 for i in range(across + 1)]
        us = [abs(u) ** .85 * (1 if u > 0 else -1) for u in us]
        rows = [[self.at(u, j / along) for u in us] for j in range(along + 1)]
        shell(m, rows, [[(.5 + .49 * u, .005 + .99 * j / along) for u in us] for j in range(along + 1)], .005, 0, sides=True)
        path = [add(self.at(0, j / 10 * .98), (0, -.004, 0)) for j in range(11)]
        path = [(-.16, .03, 0), (-.08, .004, 0)] + path
        m.join(tube(path, [.013, .013] + [lerp(.012, .002, j / 10) for j in range(11)], 5), 1)
        return m


def tendril(start, direction, long=.6, coils=3.0, radius=.085, seed=1, thick=.0085):
    """A thin shoot that ends in a loosening coil."""
    d = unit(direction); u, v = frame(d)
    path, steps = [], 52
    for i in range(steps + 1):
        t = i / steps
        k = smoothstep(.30, .60, t)
        a = coils * tau * max(0, t - .30) / .70
        r = radius * k * (1 - .62 * t)
        sway = .06 * sin(t * 5 + seed)
        c = add(start, add(mul(d, long * (t if t < .5 else .5 + (t - .5) * .55)), mul(u, sway)))
        path.append(add(c, add(mul(u, r * sin(a)), mul(v, r * (1 - cos(a))))))
    return tube(path, [lerp(thick, thick * .35, i / steps) for i in range(steps + 1)], 5)


# ---- Pictures ------------------------------------------------------------
FEATHER_COLORS = [  # linear colors of the 16 small feathers
    (.030, .50, .125), (.012, .30, .085), (.30, .50, .035), (.010, .36, .24),
    (.86, .012, .070), (.80, .012, .24), (.90, .050, .022), (.30, .004, .035),
    (.72, .69, .64), (.62, .54, .44), (.15, .20, .11), (.34, .36, .27),
    (.010, .010, .012), (.90, .89, .86), (.50, .49, .46), (.62, .60, .56)]


def feather_picture(path, size=704):
    rng = random.Random(2)
    strands = [[rng.random() for _ in range(64)] for _ in range(16)]
    def color(u, v):
        x, y = min(CELLS - 1, int(u * CELLS)), min(CELLS - 1, int(v * CELLS))
        i = y * CELLS + x
        a, l = u * CELLS - x, v * CELLS - y
        side = abs(a - .5) * 2
        soft = 8 <= i <= 11 or i >= 13
        b = (l * 1.0 - side * .42) * 26
        k = floor(b); f = b - k
        grain = lerp(strands[i][(k + (32 if a > .5 else 0)) % 64], strands[i][(k + 1 + (32 if a > .5 else 0)) % 64], f)
        barb = .80 + .20 * cos(tau * b * 2) + (.30 if not soft else .50) * (grain - .5)
        shaft = exp(-((a - .5) / .022) ** 2) * (1 - l)
        root = lerp(.45, 1, smoothstep(.15, .55, l)) if not soft else lerp(.86, 1, smoothstep(.1, .5, l))
        rim = 1 - (.45 if not soft else -.04) * smoothstep(.72, 1, max(side, (l - .55) / .45))
        c = FEATHER_COLORS[i]
        k = barb * root * rim
        return tuple(clamp(q * k + .10 * shaft * (q + .1)) for q in c)
    paint(path, size, size, color)


def flight_picture(path, width=384, height=1024, dark=(.085, .074, .066), light=(.50, .44, .375)):
    """One flight feather: slanted barbs, a pale shaft, a darker tip and leading edge."""
    rng = random.Random(6)
    grain = [rng.random() for _ in range(512)]
    def color(u, v):
        a = u - .33
        slope = v * 100 - abs(a) * (26 if a > 0 else 40)
        k = floor(slope); f = slope - k
        g = lerp(grain[k % 256 + (256 if a > 0 else 0)], grain[(k + 1) % 256 + (256 if a > 0 else 0)], f * f * (3 - 2 * f))
        fine = .5 + .5 * cos(tau * slope * 1.0)
        t = .45 + .60 * (g - .5) + .22 * (fine - .5) + .42 * smoothstep(.05, .6, a) - .34 * smoothstep(.66, 1, v) - .30 * smoothstep(0, -.3, a)
        c = mix(dark, light, clamp(t))
        return mix(c, (.10, .06, .04), .8 * exp(-(a / .012) ** 2))
    paint(path, width, height, color)


def petal_picture(path, width=1024, height=768):
    """Around is u, from the base to the rim is v."""
    deep, coral, pink, gold = (.60, .012, .035), (.88, .060, .045), (.93, .135, .115), (.98, .47, .040)
    def color(u, v):
        a = u * tau
        e = abs(cos(2.5 * a))
        rim = smoothstep(.55, 1.0, v)
        c = mix(gold, coral, smoothstep(.38, .66, v + .05 * noise(cos(a) * 5, sin(a) * 5, v * 4)))
        c = mix(c, pink, .80 * smoothstep(.66, .98, v))
        # veins fan out from the middle of every lobe
        x = ((u * 5) % 1 + .5) % 1 - .5          # -.5 .. .5 around the middle of a lobe
        fan = x / lerp(1.0, 1.9, rim)
        wob = .010 * noise(v * 9, x * 6, 3)
        vein = 0
        for n, w in ((9, .055), (18, .035)):
            q = (fan + wob) * n
            d = abs(q - round(q)) / n
            vein = max(vein, exp(-(d / (w / n * 1.6)) ** 2) * (1 if n == 9 else .55 * rim))
        c = mix(c, deep, .66 * vein * smoothstep(.40, .62, v) * (1 - .45 * smoothstep(.8, 1, v)))
        c = mix(c, deep, .38 * smoothstep(.75, .98, abs(x) * 2) * smoothstep(.5, .7, v))
        k = 1 + .08 * noise(cos(a) * 30, sin(a) * 30, v * 40)
        return tuple(clamp(q * k) for q in c)
    paint(path, width, height, color)


def leaf_picture(path, width=512, height=768):
    dark, light, vein = (.022, .105, .016), (.075, .25, .030), (.20, .40, .085)
    def color(u, v):
        x = (u - .5) * 2
        s_ = abs(x)
        q = v * 8 - s_ * 2.2
        d = abs(q - round(q)) / 8
        side = exp(-(d / lerp(.0060, .0022, s_)) ** 2) * (1 - .6 * s_)
        q2 = (s_ * 9 + v * 3 + .8 * noise(u * 9, v * 14, 4))
        net = exp(-((abs(q2 - round(q2))) / .10) ** 2) * .22
        mid = exp(-(x / .022) ** 2)
        c = mix(dark, light, clamp(.40 + .35 * noise(u * 4, v * 6, 1) + .35 * abs(q - round(q)) * 2 - .1))
        return mix(c, vein, clamp(max(mid, side * .8, net)))
    paint(path, width, height, color)


# The garden behind: a sphere around everything whose picture holds more detail where the camera looks (toward -Z).
WARP_U, WARP_V = 9.0, 5.0
def _open(t, k): return tan_(t * atan_(k)) / k          # picture place -1..1 to angle -1..1
def tan_(x): return sin(x) / cos(x)
def atan_(x): return atan2(x, 1)
LOW, HIGH = -90.0, 40.0


def garden_angles(u, v):
    az = _open(2 * u - 1, WARP_U) * 180
    t = 2 * v - 1
    return az, _open(t, WARP_V) * (HIGH if t > 0 else -LOW)


def garden_dome(radius=16.0, across=56, along=36):
    m = Sheet()
    rows, uvs = [], []
    for j in range(along + 1):
        row, uv = [], []
        for i in range(across + 1):
            u, v = i / across, j / along
            az, el = (a * pi / 180 for a in garden_angles(u, v))
            row.append((radius * cos(el) * sin(az), radius * sin(el), -radius * cos(el) * cos(az)))
            uv.append((u, v))
        rows.append(row); uvs.append(uv)
    m.grid(rows, uvs)
    return m


def garden_picture(path, width=1536, height=768, seed=5):
    rng = random.Random(seed)
    def far(az, el):
        """Soft light and shade of a garden far out of focus."""
        n = fbm(az * .055, el * .075, 1.3, 3, 11)
        n2 = noise(az * .10 + 7, el * .12, 2.2, 12)
        up = smoothstep(-22, 26, el)
        c = mix((.012, .050, .018), (.13, .29, .055), clamp(up + .55 * n))
        sun = exp(-((az + 9) / 17) ** 2 - ((el - 12) / 13) ** 2)
        c = add(c, mul((.62, .58, .20), sun * (.75 + .3 * n2)))
        rose = exp(-((az - 12.5) / 6.5) ** 2 - ((el + 5) / 5.5) ** 2) + .8 * exp(-((az + 15) / 5.5) ** 2 - ((el + 7) / 5) ** 2) + .45 * exp(-((az - 4) / 5) ** 2 - ((el - 9) / 3.5) ** 2)
        c = mix(c, (.60, .125, .22), clamp(.72 * rose * (.75 + .5 * n)))
        cool = exp(-((az - 2) / 8) ** 2 - ((el + 9) / 6) ** 2)
        c = mix(c, (.020, .10, .060), .6 * cool)
        return mix(c, (.42, .56, .50), smoothstep(24, 39, el))
    # coarse picture first, then smooth between its places
    cw, ch = 256, 128
    coarse = [[far(*garden_angles(i / cw, j / ch)) for i in range(cw + 1)] for j in range(ch + 1)]
    angles_u = [garden_angles((x + .5) / width, .5)[0] for x in range(width)]
    angles_v = [garden_angles(.5, (y + .5) / height)[1] for y in range(height)]
    picture = []
    for y in range(height):
        fy = (y + .5) / height * ch; j = min(int(fy), ch - 1); t = fy - j
        blend = [[lerp(p, q, t) for p, q in zip(a, b)] for a, b in zip(coarse[j], coarse[j + 1])]
        line = []
        for x in range(width):
            fx = (x + .5) / width * cw; i = min(int(fx), cw - 1); f = fx - i
            a, b = blend[i], blend[i + 1]
            line += [a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f]
        picture.append(line)
    # disks of light, as a long lens draws every small bright spot
    tints = [(1.0, .92, .50), (.70, .95, .35), (1.0, .55, .60), (.95, .98, .80), (.45, .85, .45), (1.0, .40, .50)]
    for n in range(120):
        az, el = rng.gauss(-3, 15), rng.gauss(3, 8.5)
        glow = exp(-((az + 9) / 13) ** 2 - ((el - 9) / 10) ** 2)
        r = rng.uniform(.45, 1.55) * (1 + .3 * glow)
        c = mul(rng.choice(tints), rng.uniform(.05, .17) + .20 * glow * rng.random())
        for y in range(height):
            dy = angles_v[y] - el
            if abs(dy) > r * 1.1: continue
            half = sqrt(max(0, (r * 1.1) ** 2 - dy * dy))
            line = picture[y]
            lo, hi = az - half, az + half
            for x in range(width):
                q = angles_u[x]
                if q < lo or q > hi: continue
                d = hypot(q - az, dy) / r
                k = (1 - smoothstep(.86, 1.08, d)) * (.72 + .34 * d ** 5)
                line[3 * x] += c[0] * k; line[3 * x + 1] += c[1] * k; line[3 * x + 2] += c[2] * k
    def out(line): return bytes(_TONE[int(clamp(c + rng.uniform(-.0006, .0006)) * 4095)] for c in line)
    png(path, width, height, (out(line) for line in picture))
