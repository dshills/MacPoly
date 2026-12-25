"""Parts for the whale in the clouds: a painted sunrise sky, clouds, the whale and the village on its back.

The whale swims toward +X in its own space, Y up. Lengths are in metres of the scene, where a house is about half a metre high."""
import hashlib
import json
import math
import shutil
import subprocess
import uuid
from pathlib import Path
from core import BINARY, b64
from kit import *


# ---- Sky -------------------------------------------------------------------
SUN_TURN, SUN_UP = 17.0, 3.6                # degrees right of the view, and above the horizon
SUN_SIZE = math.radians(.82)


def toward(turn, up):
    """A direction measured from the view of the camera, which looks along -Z."""
    a, b = math.radians(turn), math.radians(up)
    return (sin(a) * cos(b), sin(b), -cos(a) * cos(b))


def ramp(stops, x):
    for (a, p), (b, q) in zip(stops, stops[1:]):
        if x <= b:
            return mix(p, q, smoothstep(a, b, x))
    return stops[-1][1]


SUNNY = [(-1, (.52, .40, .46)), (-.30, (.60, .43, .44)), (-.04, (.86, .52, .38)), (.015, (1.12, .64, .34)), (.09, (1.02, .66, .47)),
         (.19, (.56, .55, .76)), (.36, (.20, .38, .80)), (1, (.08, .21, .60))]
COOL = [(-1, (.46, .38, .50)), (-.30, (.44, .38, .52)), (-.04, (.56, .50, .64)), (.02, (.70, .58, .68)), (.12, (.74, .60, .68)),
        (.24, (.32, .43, .78)), (.42, (.14, .31, .74)), (1, (.08, .21, .60))]


def sky_light(d, sun):
    along = dot(d, sun)
    c = mix(ramp(COOL, d[1]), ramp(SUNNY, d[1]), smoothstep(-.35, .85, along))
    if d[1] > .02:                                   # thin high clouds, stretched along the horizon
        k = 1 / (d[1] + .16)
        x, z = d[0] * k, d[2] * k
        veil = fbm(x * 1.1 + .35 * z, z * 3.4 + 1.2 * noise(x * .8, z * .8, 3), 7, 5, 21)
        veil = smoothstep(.02, .55, veil + .18 * noise(x * .6, z * .9, 1, 5)) * smoothstep(.03, .16, d[1]) * smoothstep(.95, .45, d[1])
        glow = smoothstep(-.1, 1, along)
        c = mix(c, mix((.74, .62, .76), (1.30, .82, .50), glow), .42 * veil)
    a = max(0.0, along)
    halo = .32 * a ** 10 + .75 * a ** 70 + 1.3 * a ** 500
    c = add(c, mul((1.0, .62, .30), halo))
    # The sun is a soft round swell, wide enough for the places of the picture (a third of a degree each).
    # A sharp disc of that size turns into a square with round corners as soon as it is brighter than white.
    away = 2 * (1 - along) / SUN_SIZE ** 2
    return add(c, mul((19, 12.5, 6.6), exp(-away))) if away < 30 else c


# The scene camera sees only a small window of this sky. Around it, faint far clouds are painted, for whoever turns the view.
WINDOW = (.452, .32)                          # half the width and height of the window that stays plain, at a distance of 1
FAR_LIGHT = toward(96, 14)                   # the side of the morning sun
FAR_TOWERS = [(-52, -1.5, 8.5, 9.5, 3), (53, -1.5, 9, 7.5, 8), (172, -1.5, 11, 10, 5)]      # turn, foot, half width, height, seed
FAR_BANKS = [(-78, 1.6, 30, 1.5, 1), (-44, 4.6, 13, .8, 2), (84, 2.4, 27, 1.6, 3), (74, 6.2, 13, .8, 4), (128, 5.0, 24, 1.3, 5), (-140, 3.2, 32, 1.7, 6), (-108, 6.4, 17, .9, 7)]


def _outside(d, eye, aim):
    """0 inside the window of the camera, growing softly to 1 around it."""
    fore = unit(sub(aim, eye)); right = unit(cross(fore, (0, 1, 0))); up = cross(right, fore)
    f = dot(d, fore)
    if f < .2: return 1.0
    return smoothstep(0, .24, max(abs(dot(d, right)) / f - WINDOW[0], abs(dot(d, up)) / f - WINDOW[1]))


def _far_puffs():
    towers = []
    for turn, foot, wide, high, seed in FAR_TOWERS:
        rng, puffs = random.Random(seed), []
        for i in range(70):
            y = rng.random() ** 1.25
            half = wide * (1 - .74 * y ** .8) * (1 + .22 * sin(y * 9 + seed))
            puffs.append((rng.gauss(0, .42) * half + .10 * wide * sin(y * 4 + seed), y * high, wide * lerp(.30, .15, y) * rng.uniform(.6, 1.15)))
        towers.append((turn, foot, wide, high, seed, puffs))
    return towers


def _sea_height(x, z, far):
    """The same rounded heaps as in the cloud sea near the whale. What would be finer than the picture fades away with the distance."""
    h = .5 * noise(x * .3, 0, z * .3, 1)
    for size, much, seed in ((2.6, .95, 2), (1.15, .62, 3), (.50, .34, 4)):
        seen = smoothstep(1.0, .25, far * far * .0062 / size)
        if seen > 0: h += much * seen * (heaps(x, z, size, seed) - .66) * 1.7
    return h


def far_clouds(d, c, towers):
    """The sky color c in the direction d, with clouds. They only shade the color of the sky, so its light stays the same."""
    turn, rise = math.degrees(math.atan2(d[0], -d[2])), math.degrees(math.asin(clamp(d[1], -1, 1)))
    low, lit = (.65, .67, .88), (1.30, 1.28, 1.23)
    if rise < 0:
        far = 1 / (.035 - d[1])
        x, z = d[0] * far, d[2] * far
        x, z = x + .35 * noise(x * .8, 3, z * .8, 11), z + .35 * noise(x * .8, 7, z * .8, 12)
        n = length((FAR_LIGHT[0], 0, FAR_LIGHT[2])); lx, lz = FAR_LIGHT[0] / n, FAR_LIGHT[2] / n
        h = _sea_height(x, z, far)
        s = clamp(.46 + .75 * (h - _sea_height(x + .20 * lx, z + .20 * lz, far)) + .48 * h)
        k = smoothstep(.3, 8, -rise) * lerp(1, .55, smoothstep(40, 85, -rise))
        c = mix(c, tuple(a * b for a, b in zip(c, mix(low, lit, s))), k)
    for at, foot, wide, thick, seed in FAR_BANKS:
        q = (turn - at + 180) % 360 - 180
        if abs(q) > wide * 1.2 or abs(rise - foot) > 5: continue
        n = fbm(turn * .11, rise * .5, seed * 7.0, 4, 30)
        shape = 1 - (q / wide) ** 2 + .7 * n
        top, bottom = foot + thick * shape * (1 + .5 * fbm(turn * .35, 0, seed, 3, 31)), foot - .35 * thick * shape
        k = smoothstep(0, .5, shape) * smoothstep(top + .5, top - .5, rise) * smoothstep(bottom - .8, bottom + .5, rise)
        if k > 0: c = mix(c, tuple(a * b for a, b in zip(c, mix((.80, .79, .95), (1.16, 1.14, 1.16), smoothstep(bottom, top, rise)))), .75 * k)
    for at, foot, wide, high, seed, puffs in towers:
        q, y = (turn - at + 180) % 360 - 180, rise - foot
        if abs(q) > wide * 1.7 or not -1 < y < high * 1.35: continue
        a = math.radians(turn)
        side, front = FAR_LIGHT[0] * cos(a) + FAR_LIGHT[2] * sin(a), -(FAR_LIGHT[0] * sin(a) - FAR_LIGHT[2] * cos(a))
        rough = .34 * fbm(turn * .60, rise * .60, seed, 4, 41)
        cover, shade = 0.0, 0.0
        for px, py, r in puffs:
            u, v = (q - px) / r, (y - py) / r
            e = u * u + v * v
            if e > 1.7: continue
            k = smoothstep(1.14, .50, sqrt(e) + rough)
            if k <= 0: continue
            deep = sqrt(max(0, 1 - .7 * min(1.4, e)))
            s = clamp(.46 + .40 * (u * side + v * .55 + deep * front) + .16 * (y / high) + .5 * rough)
            cover, shade = cover + k * (1 - cover), lerp(shade, s, k)
        k = cover * smoothstep(-.3, 2.2, y)
        c = mix(c, tuple(a_ * b for a_, b in zip(c, mix((.66, .66, .86), (1.30, 1.27, 1.27), shade))), .85 * k)
    return c


def _coded(c, whole=0.0):
    m, e = math.frexp(max(c))
    k = m * 256 / max(c)
    return (*(max(0, min(255, int(v * k + whole))) for v in c), e + 128)


def _plain(code):
    k = math.ldexp(1, code[3] - 136)
    return (code[0] * k, code[1] * k, code[2] * k)


def _sky_direction(x, y, width, height):
    t, p = (y + .5) / height * pi, ((x + .5) / width - .5) * tau
    return (sin(t) * cos(p), cos(t), sin(t) * sin(p))


def _sky_row(job):
    """One row: the plain sky as bytes, the sky with clouds, and how far each place is from the window of the camera."""
    y, width, eye, aim = job
    height, sun, towers = width // 2, toward(SUN_TURN, SUN_UP), _far_puffs()
    # Inside the window little happens below the horizon, and clouds hide most of it, so every eighth place is enough there.
    t = (y + .5) / height * pi
    step = 1 if t < pi * .53 else 8
    row = []
    for x in range(0, width, step):
        p = ((x + step * .5) / width - .5) * tau
        row += [_coded(sky_light((sin(t) * cos(p), cos(t), sin(t) * sin(p)), sun))] * step
    painted, out = [], []
    for x in range(width):
        d = _sky_direction(x, y, width, height)
        k = _outside(d, eye, aim)
        c = _plain(row[x])
        if k > 0:
            clean = sky_light(d, sun)
            c = mix(mix(c, clean, min(1, 30 * k)), far_clouds(d, clean, towers), k)
        painted.append(c); out.append(k)
    return row, painted, out


def _light_probes(width, height):
    """Sums over places of the sky, for the light from six sides: once as a finished picture gathers it, and once as the
    live view does for clouds, from nine directions each. The new sky has to give the same sums as the plain one."""
    probes = []
    for n in ((1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)):
        t = unit(cross((0, 1, 0) if abs(n[1]) < .99 else (1, 0, 0), n)); b = cross(n, t)
        spots = [(n, 1.0)]
        for flat, high, turn in ((.587785, .809017, 0), (.927184, .374607, pi / 4)):
            for i in range(4):
                a = i * pi / 2 + turn
                spots.append((add(mul(n, high), mul(add(mul(t, cos(a)), mul(b, sin(a))), flat)), high))
        sums = {}
        for d, w in spots:
            u = (math.atan2(d[2], d[0]) / tau + .5) * width - .5; v = math.acos(clamp(d[1], -1, 1)) / pi * height - .5
            for i in (0, 1):
                for j in (0, 1):
                    key = (min(height - 1, max(0, floor(v) + j)), (floor(u) + i) % width)
                    sums[key] = sums.get(key, 0) + w * (u - floor(u) if i else 1 - u + floor(u)) * (v - floor(v) if j else 1 - v + floor(v))
        probes.append((n, sums))
    return probes


def _solve(a, b):
    n = len(b); m = [list(r) + [v] for r, v in zip(a, b)]
    for i in range(n):
        p = max(range(i, n), key=lambda r: abs(m[r][i])); m[i], m[p] = m[p], m[i]
        for r in range(n):
            if r != i:
                f = m[r][i] / m[i][i]
                m[r] = [x - f * y for x, y in zip(m[r], m[i])]
    return [m[i][n] / m[i][i] for i in range(n)]


def _same_light(rows, width, height, firm=6e-4):
    """Bring the light of the painted sky back to that of the plain one, with broad and faint changes outside the window."""
    sides = [(1, -.25, 0), (-1, -.25, 0), (0, -1, 0), (0, -.25, 1), (.7, -.5, .7), (-.7, -.5, .7), (.7, -.5, -.7), (-.7, -.5, -.7), (1, .35, .3), (-1, .35, .3), (0, .4, 1), (0, 1, 0)]
    sides = [unit(s) for s in sides]
    sides = [(s, 5) for s in sides] + [(unit(s), 40) for s in ((1, -.73, 0), (-1, -.73, 0), (0, -.73, 1), (0, -.73, -1))]
    probes = _light_probes(width, height)
    count = 2 * len(probes) + 1
    miss, reach = [[0.0] * 3 for _ in range(count)], [[[0.0] * len(sides) for _ in range(count)] for _ in range(3)]
    norm = [[0.0] * 3 for _ in range(count)]
    fields = []
    for y, (row, painted, out) in enumerate(rows):
        area, line = sin((y + .5) / height * pi), []
        for x in range(width):
            old, c, k = _plain(row[x]), painted[x], out[x]
            d = _sky_direction(x, y, width, height)
            g = [k * exp(tight * (dot(d, s) - 1)) for s, tight in sides] if k > 0 else None
            line.append(g)
            for j in range(count):
                w = area if j == count - 1 else area * max(0.0, dot(d, probes[j][0])) if j < len(probes) else probes[j - len(probes)][1].get((y, x), 0)
                if w == 0: continue
                for i in range(3):
                    norm[j][i] += w * old[i]; miss[j][i] += w * (old[i] - c[i])
                    if g:
                        into, much = reach[i][j], w * c[i]
                        for q, v in enumerate(g): into[q] += much * v
        fields.append(line)
    share = []
    for i in range(3):
        a = [[v / norm[j][i] for v in reach[i][j]] for j in range(count)]; b = [miss[j][i] / norm[j][i] for j in range(count)]
        n = len(sides)
        share.append(_solve([[sum(r[p] * r[q] for r in a) + (firm if p == q else 0) for q in range(n)] for p in range(n)], [sum(r[p] * v for r, v in zip(a, b)) for p in range(n)]))
    return [[c if g is None else tuple(c[i] * (1 + sum(s * v for s, v in zip(share[i], g))) for i in range(3)) for c, g in zip(painted, line)] for (_, painted, _), line in zip(rows, fields)]


def sky_file(path, width=1024, eye=(0, 3.2, 44), aim=(.3, 2.4, 0), slack=1):
    """A panorama in the Radiance format. Inside the window of the camera it is the plain sky, byte for byte."""
    from multiprocessing import get_context
    height = width // 2
    with get_context("fork").Pool(2) as pool: rows = pool.map(_sky_row, [(y, width, eye, aim) for y in range(height)], 8)
    painted = _same_light(rows, width, height)
    out = bytearray(f"#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y {height} +X {width}\n".encode())
    for y, ((row, _, far), colors) in enumerate(zip(rows, painted)):
        loose = slack + (y > height * .60)           # far below the horizon, clouds hide a larger step
        coded = [r if k <= 0 else _coded(c, .5) for r, c, k in zip(row, colors, far)]
        out += bytes((2, 2, width >> 8, width & 255))
        for channel in range(4):
            values = [c[channel] for c in coded]
            if channel < 3:                          # outside the window, a value that differs by one step may stay as it was, for longer runs
                for x in range(1, width):
                    if far[x] > 0 and coded[x][3] == coded[x - 1][3] and abs(values[x] - values[x - 1]) <= loose: values[x] = values[x - 1]
            values = bytes(values)
            i = 0
            while i < width:                         # runs of equal bytes, and other bytes as they are
                run = 1
                while i + run < width and run < 127 and values[i + run] == values[i]: run += 1
                if run > 3:
                    out += bytes((128 + run, values[i])); i += run
                    continue
                start = i
                while i < width and i - start < 128 and not (i + 3 < width and values[i] == values[i + 1] == values[i + 2] == values[i + 3]): i += 1
                out += bytes((i - start,)) + values[start:i]
    path.write_bytes(out)
    return path


def open_with_sky(s, folder, name):
    """Begin with a project whose sky is our own panorama. The app imports such a sky from a file, and a tool cannot,
    so the panorama goes into a saved project, which is then opened. Everything the scene asked for so far goes along.
    Returns the saved scene, which holds the IDs of its shape keys."""
    package = folder / "sky.macpoly"
    calls = [("scene_new", {"template": "empty", "name": name}), *s.calls, ("scene_save", {"path": str(package)})]
    s.calls = []
    requests = [{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-03-26", "clientInfo": {"name": "MacPolyExamples", "version": "3.0"}}}]
    requests += [{"jsonrpc": "2.0", "id": i, "method": "tools/call", "params": {"name": t, "arguments": a}} for i, (t, a) in enumerate(calls, 2)]
    done = subprocess.run([BINARY, "mcp"], input="\n".join(map(json.dumps, requests)) + "\n", text=True, capture_output=True, timeout=900, check=True)
    for line in done.stdout.splitlines():
        if line.startswith("{"):
            reply = json.loads(line)
            if "error" in reply or reply.get("result", {}).get("isError"): raise RuntimeError(f"{calls[reply['id'] - 2][0]}: {line[:600]}")
    if not package.exists(): raise RuntimeError("The first part of the scene could not be saved.")
    picture = sky_file(folder / "sky.hdr").read_bytes()
    digest = hashlib.sha256(picture).hexdigest()
    (package / "images").mkdir(exist_ok=True)
    (package / f"images/{digest}.hdr").write_bytes(picture)
    scene = json.loads((package / "scene.json").read_text())
    key = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{name}/sky"))
    scene["resources"].setdefault("imageResources", []).append({"displayName": "Sunrise Sky.hdr", "extension": "hdr", "id": key, "sha256": digest})
    scene["environment"].update(hdriImageID=key, hdriVisibleInBackground=True, hdriBackgroundBlur=0)
    data = json.dumps(scene, separators=(",", ":"), sort_keys=True).encode()
    (package / "scene.json").write_bytes(data)
    manifest = json.loads((package / "manifest.json").read_text())
    for entry in manifest["inventory"]:
        if entry["path"] == "scene.json": entry.update(bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
    manifest["inventory"].append({"bytes": len(picture), "path": f"images/{digest}.hdr", "sha256": digest})
    manifest["inventory"].sort(key=lambda e: e["path"])
    (package / "manifest.json").write_text(json.dumps(manifest, separators=(",", ":"), sort_keys=True))
    s.tool("scene_open", path=str(package))
    return scene


# ---- Clouds ----------------------------------------------------------------
def heaps(x, z, size, seed):
    """Round heaps side by side, 0 in the valleys to 1 on top."""
    x, z = x / size, z / size
    xi, zi, best = floor(x), floor(z), 0.0
    for i in range(xi - 1, xi + 2):
        for j in range(zi - 1, zi + 2):
            a, b, c = _pick(i, j, seed), _pick(i, j, seed + 7), _pick(i, j, seed + 13)
            dx, dz = i + .5 + .38 * a - x, j + .5 + .38 * b - z
            r = .86 + .22 * c
            q = 1 - (dx * dx + dz * dz) / (r * r)
            if q > 0: best = max(best, sqrt(q) * (.80 + .20 * c))
    return best


def _pick(i, j, seed):
    h = (i * 374761393 + j * 668265263 + seed * 1274126177) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((h ^ (h >> 16)) & 0xFFFF) / 32767.5 - 1


def sheet(width, depth, top, nx, nz, keep):
    """A surface that follows top(x, z), without the cells for which keep(x, z) is false."""
    m, ids = Mesh(), {}
    def at(i, j):
        if (i, j) not in ids:
            x, z = width * (i / nx - .5), depth * (j / nz - .5)
            ids[i, j] = m.point((x, top(x, z), z))
        return ids[i, j]
    for j in range(nz):
        for i in range(nx):
            if keep(width * ((i + .5) / nx - .5), depth * ((j + .5) / nz - .5)): m.face((at(i, j), at(i, j + 1), at(i + 1, j + 1), at(i + 1, j)))
    return m


def cauliflower(rng):
    """Balls for one towering cloud on Y = 0, about 1 wide each way and 1.7 tall: large ones, medium ones growing out of them, small ones out of those."""
    large = [((.0, .22, .0), .62), ((.42, .16, .10), .46), ((-.48, .18, -.05), .44), ((.10, .16, -.42), .46), ((-.05, .14, .46), .44),
             ((.10, .66, .02), .50), ((-.26, .58, .12), .38), ((.02, 1.04, -.04), .38), ((.16, 1.32, .04), .25)]
    out, parents = list(large), large
    for count, low, high in ((64, .34, .52), (130, .30, .50), (90, .42, .62)):
        grown = []
        while len(grown) < count:
            p, r = rng.choice(parents)
            d = unit((rng.gauss(0, 1), rng.gauss(.35, .9), rng.gauss(0, 1)))
            k = r * rng.uniform(low, high)
            q = add(p, mul(d, r * rng.uniform(.80, .98)))
            if k < .035 or q[1] < k * .4: continue                       # flat below
            if any(length(sub(q, c)) < s * .72 for c, s in out[:9 + 64]): continue      # hidden inside a larger one
            grown.append((q, k))
        out += grown
        parents = grown
    return out


# ---- The whale: its form ------------------------------------------------------
LONG = 30.0
LOW, HIGH = 22, 14                          # rows from the belly to the mouth line, and from there to the top of the back
# share of the length from the snout: top, bottom, half width, height of the widest place, mouth line and edge of the throat
FORM = [(.05, .012, -.052, .046, -.020, -.016), (.09, .019, -.074, .058, -.026, -.021), (.14, .028, -.095, .069, -.030, -.029),
        (.18, .037, -.108, .078, -.032, -.040), (.22, .047, -.118, .086, -.032, -.055), (.30, .064, -.128, .096, -.028, -.066), (.40, .076, -.123, .098, -.020, -.068),
        (.52, .074, -.100, .087, -.010, -.066), (.62, .062, -.073, .066, -.004, -.054), (.72, .046, -.046, .043, 0, -.036),
        (.81, .031, -.028, .025, .001, -.022), (.89, .021, -.017, .0145, .002, -.012), (.95, .014, -.010, .011, .002, -.007), (.975, .007, -.003, .008, .002, 0)]


def curve_at(k, t):
    """A smooth curve through one column of FORM."""
    if t <= FORM[0][0]: return FORM[0][k] + (t - FORM[0][0]) * (FORM[1][k] - FORM[0][k]) / (FORM[1][0] - FORM[0][0])
    if t >= FORM[-1][0]: return FORM[-1][k]
    i = max(j for j in range(len(FORM) - 1) if FORM[j][0] <= t)
    def slope(j):
        a, b = FORM[max(0, j - 1)], FORM[min(len(FORM) - 1, j + 1)]
        return (b[k] - a[k]) / (b[0] - a[0])
    a, b = FORM[i], FORM[i + 1]
    h = b[0] - a[0]
    u = (t - a[0]) / h
    return a[k] * (1 + 2 * u) * (1 - u) ** 2 + slope(i) * h * u * (1 - u) ** 2 + b[k] * u * u * (3 - 2 * u) + slope(i + 1) * h * u * u * (u - 1)


def form(t):
    top, low, wide, mid, line = (curve_at(k, t) for k in range(1, 6))
    if t < .05:                                 # the round tip of the snout
        k = sqrt(max(0.0, 1 - (1 - t / .05) ** 2))
        middle = -.014
        top, low, wide = middle + (top - middle) * k, middle + (low - middle) * k ** .85, wide * k ** .9
        mid, line = middle + (mid - middle) * k, middle + (line - middle) * k
    if t > .955:                                # the end, hidden between the flukes
        k = sqrt(max(0.0, 1 - ((t - .955) / .030) ** 2))
        top, low, wide, mid, line = .002 + (top - .002) * k, .002 + (low - .002) * k, wide * k, .002 + (mid - .002) * k, .002 + (line - .002) * k
    return top, low, wide, mid, line


def side_point(f, a, t):
    """A place on one side: a = 0 below, pi on top."""
    top, low, wide, mid, _ = f
    c = -cos(a)
    if c > 0: y = mid + (top - mid) * c ** lerp(.80, 1.0, smoothstep(.12, .3, t))
    else: y = mid - (mid - low) * (-c) ** .92
    return y, wide * max(0.0, sin(a)) ** lerp(.80, .95, smoothstep(.0, .3, t))


def line_angle(f, t):
    a, b = .3, pi * .9
    for _ in range(24):
        c = (a + b) / 2
        if side_point(f, c, t)[0] < f[4]: a = c
        else: b = c
    return a


def pleats(t, row):
    """How deep the throat is folded here, 0 to 1."""
    return smoothstep(.035, .09, t) * smoothstep(.60, .42, t + .10 * row / LOW * smoothstep(.3, .5, t)) * smoothstep(LOW - .6, LOW - 3.5, row)


def body_at(t, row, plain=False):
    """A place on the +Z side of the whale. row runs from 0 under the belly to LOW + HIGH on the back."""
    f = form(t)
    split = line_angle(f, t)
    a = split * row / LOW if row <= LOW else split + (pi - split) * ((row - LOW) / HIGH)
    y, z = side_point(f, a, t)
    if not plain:
        out = (y - f[3], z)
        n = max(1e-6, hypot(*out))
        out = (out[0] / n, out[1] / n)
        push = -.0052 * pleats(t, row) * (.5 - .5 * cos(pi * row))
        # The mouth: the lower lip stands out and folds in at the line.
        mouth = smoothstep(.0, .012, t) * smoothstep(.232, .195, t)
        push += mouth * (.0050 * smoothstep(LOW - 5, LOW - 1, row) * (row < LOW) - .0060 * max(0, 1 - abs(row - LOW)) + .0010 * (row == LOW + 1))
        # The bulge over the eye, and the ridge before the blowholes.
        push += .0050 * exp(-((t - .222) / .020) ** 2 - ((row - LOW - 2.4) / 1.5) ** 2)
        y, z = y + out[0] * push, z + out[1] * push
        up = LOW + HIGH - row
        y += .0085 * exp(-((t - .172) / .016) ** 2 - (up / 1.7) ** 2) + .0035 * smoothstep(.17, .10, t) * smoothstep(0, .05, t) * exp(-(up / 1.1) ** 2)
        # The small fin on a hump, and the knuckles behind it.
        hump = exp(-((t - .655) / .030) ** 2) * exp(-(up / 1.9) ** 2) * .008
        fin = smoothstep(.628, .668, t) * smoothstep(.688, .674, t) * exp(-(up / .62) ** 2) * .021
        y += hump + fin + .0022 * exp(-(up / .8) ** 2) * smoothstep(.69, .72, t) * smoothstep(.93, .88, t) * (.5 + .5 * sin(t * 150))
    return y, z


def to_space(t, y, z): return ((.5 - t) * LONG, y * LONG, z * LONG)


def back_height(x, z):
    """How high the back is at a place seen from above."""
    t, z = .5 - x / LONG, abs(z) / LONG
    a, b = 0.0, float(HIGH)
    if z >= body_at(t, LOW + 5, True)[1] * .999: return None
    a, b = 5.0, float(HIGH)
    for _ in range(18):
        c = (a + b) / 2
        if body_at(t, LOW + c, True)[1] > z: a = c
        else: b = c
    return body_at(t, LOW + a, True)[0] * LONG


ATLAS = .72                                 # the body takes this share of the picture, the fins and flukes the rest


class Flesh(Mesh):
    """A mesh with UVs, and with the share of the length for each point, for the swimming."""
    def __init__(self):
        super().__init__()
        self.uv, self.kind = [], []

    def strip(self, a, b, ua, ub, flip, closed=False, leave=()):
        n = len(a)
        for i in range(n if closed else n - 1):
            if i in leave: continue
            j = (i + 1) % n
            q, w = (a[i], a[j], b[j], b[i]), (ua[i], ua[i + 1], ub[i + 1], ub[i])
            self.face(q[::-1] if flip else q, 0, True)
            self.uv.append(w[::-1] if flip else w)

    def clean(self, tolerance=1e-6): return self

    def corner_uvs(self):
        for u in self.uv:
            for a, b in u:
                yield a
                yield b


def stations():
    out = [.0022, .008, .018, .031]
    t = .046
    while t < .20: out.append(t); t += .0165
    while t < .30: out.append(t); t += .0135
    while t < .62: out.append(t); t += .0165
    while t < .70: out.append(t); t += .0095
    while t < .972: out.append(t); t += .0160
    return [v for v in out if v < .955] + [.960, .970, .978, .983]


def whale():
    m = Flesh()
    ts, rows, uvs = stations(), [], []
    whole = LOW + HIGH
    order = [(r, 1) for r in range(0, whole + 1)] + [(r, -1) for r in range(whole - 1, 0, -1)]
    for t in ts:
        ring, uv = [], []
        for r, side in order:
            y, z = body_at(t, r)
            ring.append(m.point(to_space(t, y, z * side))); m.kind.append(("body", t, r, side))
            uv.append((t, 1 - ATLAS * r / whole))
        rows.append(ring); uvs.append(uv + [uv[0]])
    opening = [*range(DOOR[2], DOOR[3]), *(2 * whole - 1 - r for r in range(DOOR[2], DOOR[3]))]
    for i, (a, b, ua, ub) in enumerate(zip(rows, rows[1:], uvs, uvs[1:])): m.strip(a, b, ua, ub, False, True, opening if DOOR[0] <= i < DOOR[1] else ())
    for ring, uv, t, y, flip in ((rows[0], uvs[0], 0, -.014, True), (rows[-1], uvs[-1], .985, .002, False)):
        tip = m.point(to_space(t, y, 0)); m.kind.append(("body", t, 0, 1))
        for i in range(len(ring)):
            j = (i + 1) % len(ring)
            f, u = (ring[i], ring[j], tip), (uv[i], uv[i + 1], (t, uv[i][1]))
            m.face(f[::-1] if flip else f, 0, True); m.uv.append(u[::-1] if flip else u)
    for side in (1, -1): flipper(m, rows, side)
    wing(m, fluke_station, [(abs(i) / 15, 1 if i >= 0 else -1) for i in range(-15, 16)], "fluke")
    return m


SECTION = [(0, 0), (.055, .62), (.20, 1.0), (.45, .92), (.75, .42), (1.0, .07), (1.0, -.07), (.75, -.42), (.45, -.92), (.20, -1.0), (.055, -.62)]


def wing(m, station, places, kind):
    """A closed fin from sections. station(s) gives the front and back edge, the up direction and the thickness.
    Negative places are the same fin on the other side."""
    rings, uvs, n = [], [], len(SECTION)
    low = .145
    for s, side in places:
        front, back, up, thick = station(s)
        ring = []
        for c, h in SECTION:
            p = add(add(front, mul(sub(back, front), c)), mul(up, thick * h))
            ring.append(m.point((p[0], p[1], p[2] * side))); m.kind.append((kind, s, c, side))
        rings.append(ring)
        uvs.append([(.02 + .46 * s, low + .115 * k / n) for k in range(n + 1)])
    flip = places[-1][1] < 0
    for a, b, ua, ub in zip(rings, rings[1:], uvs, uvs[1:]): m.strip(a, b, ua, ub, flip, True)
    for ring, uv, out in ((rings[0], uvs[0], flip), (rings[-1], uvs[-1], not flip)):
        tip = m.point(mul(tuple(map(sum, zip(*(m.points[i] for i in ring)))), 1 / n)); m.kind.append(m.kind[ring[3]])
        for i in range(n):
            f, u = (ring[i], ring[(i + 1) % n], tip), (uv[i], uv[i + 1], (uv[0][0], uv[i][1]))
            m.face(f if out else f[::-1], 0, True); m.uv.append(u if out else u[::-1])


# The place on the side of the body where a flipper grows out: stations from, to, and rows from, to.
DOOR = (17, 23, 19, 23)
ROUND = 2 * (DOOR[1] - DOOR[0] + DOOR[3] - DOOR[2])            # points around a flipper
SHOULDER = .24                                                 # the share of the flipper that belongs to the shoulder
KNUCKLES = [(.255, .17), (.335, .27), (.425, .15), (.505, .24), (.585, .13), (.655, .20), (.725, .11), (.79, .16), (.85, .09), (.905, .11), (.95, .06)]


def door(k):
    """Station and row of a place on the edge of the opening. k runs from 0 to ROUND: front, upper side, back, lower side."""
    i0, i1, r0, r1 = DOOR
    long_, tall = i1 - i0, r1 - r0
    k = k % ROUND
    if k <= tall / 2: return i0, (r0 + r1) / 2 + k
    k -= tall / 2
    if k <= long_: return i0 + k, r1
    k -= long_
    if k <= tall: return i1, r1 - k
    k -= tall
    if k <= long_: return i1 - k, r0
    return i0, r0 + k - long_


def fin_station(s, side=1):
    root = add(to_space(.300, *body_at(.300, LOW + 1.2, True)), (0, .10, -1.35))
    reach = 10.2
    # It leaves the body sideways, hangs down and sweeps back in a long curve. The far one hangs a little steeper.
    out, down = (.62, .50) if side > 0 else (.50, .60)
    p = add(root, (reach * (-.10 * s - .40 * s ** 1.8), reach * (-down * s - .12 * sin(pi * s)), reach * (out * s + .10 * sin(pi * s))))
    chord = 2.36 * (1 - .60 * s ** 1.7) * sqrt(max(.05, 1 - s ** 9))
    knob = sum(h * exp(-((s - a) / .019) ** 2) for a, h in KNUCKLES)
    scallop = .05 * sin(s * 41) * smoothstep(.3, .5, s)
    along = unit((1, -.10 - .25 * s, -.30 - .10 * s))
    front, back = add(p, mul(along, chord * .42 + knob)), add(p, mul(along, -chord * .58 + scallop))
    up = unit(cross(unit((-.35 * s, -.55, .75)), along))
    if up[1] < 0: up = mul(up, -1)
    return front, back, up, lerp(.34, .075, s ** .62)


def fin_point(s, k, side):
    a = tau * k / ROUND
    c, h = (1 - cos(a)) / 2, 0
    h = (2.969 * sqrt(c) - 1.26 * c - 3.516 * c * c + 2.843 * c ** 3 - 1.036 * c ** 4 + .10 * c) * (1 if sin(a) >= 0 else -1) if 0 < k < ROUND and k != ROUND / 2 else 0
    front, back, up, thick = fin_station(s, side)
    p = add(add(front, mul(sub(back, front), c)), mul(up, thick * h))
    return p[0], p[1], p[2] * side


def flipper(m, rows, side):
    """One flipper, sewn to the edge of its opening in the body, so that both are a single skin."""
    whole = LOW + HIGH
    first = []
    for k in range(ROUND):
        i, row = door(k)
        first.append(rows[int(i)][int(row) if side > 0 else 2 * whole - int(row)])
    edge = [m.points[i] for i in first]
    middle = mul(tuple(map(sum, zip(*edge))), 1 / ROUND)
    away = on_skin(.296, LOW - .8, side)[1]
    rings, shares = [first], [0.0]
    for u in (.10, .22, .36, .52, .70, .86, 1.0):
        s, ring = SHOULDER * u, []
        for k, p in enumerate(edge):
            q = fin_point(SHOULDER, k, side)
            go = mul(sub(fin_point(SHOULDER + .01, k, side), fin_point(SHOULDER - .01, k, side)), 50 * SHOULDER)
            inward = sub(middle, p)
            along = smoothstep(-.4, .6, dot(unit(inward), unit(go)))      # above, the skin runs on smoothly into the flipper; below, it folds
            start = add(mul(inward, lerp(.5, 2.1, along)), mul(go, lerp(.45, .22, along)))
            a, b, c, d = 1 - 3 * u * u + 2 * u ** 3, u - 2 * u * u + u ** 3, 3 * u * u - 2 * u ** 3, u ** 3 - u * u
            ring.append(m.point(tuple(a * p[n] + b * start[n] + c * q[n] + d * go[n] for n in range(3)))); m.kind.append(("fin", s, k, side))
        rings.append(ring); shares.append(s)
    count = 30
    for j in range(1, count + 1):
        s = lerp(SHOULDER, .99, j / count)
        rings.append([m.point(fin_point(s, k, side)) for k in range(ROUND)]); shares.append(s)
        m.kind += [("fin", s, k, side) for k in range(ROUND)]
    uvs = [[(.02 + .46 * s + (.5 if side < 0 else 0), .015 + .115 * k / ROUND) for k in range(ROUND + 1)] for s in shares]
    for a, b, ua, ub in zip(rings, rings[1:], uvs, uvs[1:]): m.strip(a, b, ua, ub, side < 0, True)
    last, uv = rings[-1], uvs[-1]
    tip = m.point(add(mul(tuple(map(sum, zip(*(m.points[i] for i in last)))), 1 / ROUND), mul(sub(fin_point(.99, 0, side), fin_point(.97, 0, side)), .25))); m.kind.append(("fin", .995, 0, side))
    for k in range(ROUND):
        f, u = (last[k], last[(k + 1) % ROUND], tip), (uv[k], uv[k + 1], (uv[0][0] + .003, uv[k][1]))
        m.face(f if side > 0 else f[::-1], 0, True); m.uv.append(u if side > 0 else u[::-1])


def fluke_station(s):
    k = s ** 1.06
    z = 5.3 * k
    front = lerp(.915, 1.004, k ** 1.45) - .010 * sin(pi * k)
    back = .985 + .022 * smoothstep(0, .20, k) - .016 * smoothstep(.25, .85, k) + .018 * k ** 3 + .0011 * sin(k * 60) * smoothstep(.1, .3, k) * (1 - k)
    if s > .97: front = back - .018            # a blunt tip: a sharper one folds over itself as the tail bends
    y = .002 * LONG + .35 * k ** 2 - .10 * sin(pi * k)
    a, b = to_space(front, 0, 0), to_space(back, 0, 0)
    return (a[0], y, z), (b[0], y + .10 * k, z), (0, 1, 0), lerp(.33, .04, k ** .5)


def _knobs():
    """Station, row, size, sides where it grows (1 near, 2 far, 3 both), and whether a barnacle sits on it."""
    rng, out = random.Random(12), []
    def line(count, t0, t1, row, size, loose):
        for i in range(count):
            t = lerp(t0, t1, (i + rng.uniform(-.28, .28)) / max(1, count - 1))
            k = size * rng.uniform(.62, 1.35) * smoothstep(-.03, .075, t)
            place = (t * LONG, row(t) * .33)
            if t > .012 and all(hypot(place[0] - a * LONG, place[1] - b * .33) > 1.75 * (k + c) for a, b, c, _, _ in out): out.append((t, row(t) + rng.uniform(-loose, loose), k, rng.choice((3, 3, 3, 1, 2)), rng.random() < .22))
    line(7, .026, .150, lambda t: LOW + HIGH, .15, 0)                        # the ridge of the snout
    line(9, .020, .176, lambda t: LOW + 8.4 - 6 * t, .125, 1.0)              # beside it
    line(10, .014, .188, lambda t: LOW + 3.6 + 2 * t, .150, .75)             # above the lip
    line(4, .050, .150, lambda t: LOW + 6.0, .085, .9)
    line(6, .016, .075, lambda t: LOW - 3.0, .125, 1.3)                      # the chin
    line(5, .070, .180, lambda t: LOW - 2.3, .105, .7)                       # along the lower jaw
    return out


KNOBS = _knobs()


# ---- The whale: its skin ------------------------------------------------------
def _marks():
    rng = random.Random(12)
    lines = []
    for _ in range(46):
        t, r = rng.uniform(.03, .86), rng.uniform(2, LOW + HIGH - 1)
        lines.append((t, r, rng.uniform(-.9, .9), rng.uniform(.02, .10), rng.uniform(-1.5, 1.5), rng.uniform(.25, .8)))
    rings = [(rng.choice((rng.uniform(.02, .2), rng.uniform(.2, .9))), rng.uniform(1, LOW + HIGH), rng.uniform(.0025, .0062)) for _ in range(60)]
    return lines, rings


MARKS = _marks()
BACK, FLANK, PALE, FOLD = (.026, .046, .070), (.060, .098, .135), (.78, .77, .74), (.20, .18, .20)


def skin_color(u, v):
    """Linear color, height and roughness of the skin at a place in the picture."""
    if v < 1 - ATLAS:
        return _fin_color(u, v)
    return body_color(u, (1 - v) / ATLAS * (LOW + HIGH))


EYE = (.2235, LOW + 1.9)


def body_color(t, row):
    girth = row * .020
    x, y = t * 9, girth * 9
    big = fbm(x * .8, y * .8, 2, 4, 31)
    fine = fbm(x * 5, y * 5, 7, 4, 8)
    edge = LOW * lerp(1.02, .78, smoothstep(.04, .5, t)) * lerp(1, .74, smoothstep(.55, .85, t))
    pale = smoothstep(3.4, -3.4, row - edge - 1.6 + 6.5 * big + 2.6 * fine)
    pale *= .70 + .30 * smoothstep(-.42, .12, big + .4 * fine)
    back = mix(FLANK, BACK, smoothstep(edge - 1, LOW + 10, row + 3 * fine))
    back = mul(back, 1 + .55 * fine + .30 * big)
    back = mix(back, (.13, .18, .21), .55 * smoothstep(.22, .55, fbm(x * 2.2, y * 3.4, 4, 4, 77)))
    c = mix(back, mul(PALE, 1 + .20 * fine), pale)
    height = .10 * fine + .06 * noise(x * 22, y * 22, 3, 4)
    fold = pleats(t, row)
    if fold > 0 and row < LOW:
        g = .5 - .5 * cos(pi * row)
        cut = smoothstep(.55, .98, g) * fold
        c = mix(c, mix(FOLD, BACK, .35), .72 * cut)
        height -= .75 * cut
    mouth = smoothstep(.0, .015, t) * smoothstep(.236, .222, t)
    m = exp(-((row - LOW) / .20) ** 2) * mouth
    c = mix(c, (.012, .016, .022), .92 * m)
    height -= 1.4 * m
    c = mix(c, (.30, .33, .35), .5 * mouth * exp(-((row - LOW + 1.2) / .5) ** 2) * (.6 + fine))
    lines, rings = MARKS
    for a, r, turn, size, bend, strong in lines:
        dt, dr = (t - a), (row - r) * .020
        if abs(dt) > size or abs(dr) > size: continue
        p, q = dt * cos(turn) + dr * sin(turn), -dt * sin(turn) + dr * cos(turn)
        if abs(p) > size: continue
        d = abs(q - bend * p * p) * 1500
        w = max(0, 1 - d / 2.0) * .8 * (1 - (p / size) ** 2) * strong
        c = mix(c, mix(c, (.42, .47, .50), .6), w); height -= .25 * w
    for a, r, size in rings:
        d = hypot(t - a, (row - r) * .020) / size
        if d < 1.4:
            w = exp(-((d - .85) / .22) ** 2) * .6 + .25 * smoothstep(.8, .2, d)
            c = mix(c, (.45, .47, .46), .65 * w); height += .25 * w
    # The knobs are the same skin, a little worn and lighter on top.
    if t < .26:
        for a, b, size, _, _ in KNOBS:
            d = hypot((t - a) * LONG, (row - b) * .33) / size
            if d < 1.6: c = mix(c, add(mul(c, 1.25), (.060, .068, .072)), .62 * exp(-(d / .62) ** 2)); height += .10 * exp(-(d / .3) ** 2)
        d = hypot((t - EYE[0]) * LONG / .62, (row - EYE[1]) * .33 / .42)
        c = mix(c, mul(c, .55), .55 * smoothstep(1.25, .35, d))
    # Creases before the shoulder, where the skin folds as the flipper moves.
    d = hypot((t - .296) * LONG / 1.55, (row - 21.3) * .25 / .80)
    if d < 2: height += .55 * sin(d * 17 + 1.2 * fine) * smoothstep(1.0, 1.12, d) * smoothstep(1.75, 1.2, d) * smoothstep(.02, -.03, t - .296)
    # Moss and earth run out from the land over the skin.
    if row > LOW + 5.5 and .06 < t < .68:
        x, z = (.5 - t) * LONG, body_at(t, row, True)[1] * LONG
        e = shore(x, z)
        if e < 1.9:
            n = fbm(x * 2.0, row * .7, 6, 4, 13)
            k = smoothstep(1.50, .98, e + .36 * n + .045 * max(0, LOW + 12 - row))
            c = mix(c, mix((.040, .058, .034), mix((.050, .095, .026), (.115, .165, .040), smoothstep(-.2, .5, n + fine)), k), .94 * smoothstep(.05, .75, k))
            height += .14 * k * (fine + noise(x * 7, z * 7, 2, 9))
            big = lerp(big, 2.6, .8 * k)
    up = LOW + HIGH - row
    slit = exp(-((up - 1.0 - 9 * (t - .182)) / .20) ** 2) * smoothstep(.180, .184, t) * smoothstep(.202, .197, t)
    c = mix(c, (.006, .008, .010), .95 * slit); height -= .25 * slit
    return c, height, clamp(.30 + .10 * big + .16 * fine + .10 * pale)


STATIONS = stations()


def _fin_color(u, v):
    fluke = v > .14
    k = clamp((v - (.145 if fluke else .015)) / .115)
    s = clamp((u % .5 - .02) / .46)
    under = k > .5
    x = u * 22
    chord = 2 * k if not under else 2 * (1 - k)          # 0 at the front edge, 1 at the back
    n = fbm(x, chord * 3 + (9 if under else 0), 5, 5, 17)
    if fluke: pale = (smoothstep(-.10, .30, n + .55 * chord * (1 - s) - .12) * .85 if under else .16 * smoothstep(.1, .5, n))
    else:
        n += .35 * fbm(u * 95, chord * 9 + (31 if under else 0), 2, 4, 23)
        pale = smoothstep(-.45, .20, n + .1) if under else smoothstep(-.16, .34, n + .62 * s - .34)
    c = mix(mul(mix(BACK, FLANK, .4), 1 + .5 * n), mul(PALE, .92 + .2 * n), pale)
    c = mix(c, BACK, .6 * smoothstep(.86, 1, chord) * (1 if fluke else .4))
    height, rough = .12 * n, clamp(.34 + .16 * n)
    if not fluke:
        c = mix(c, mul(PALE, .80 + .2 * n), .55 * smoothstep(.16, .02, chord) * smoothstep(-.35, .3, n + .25) * smoothstep(.22, .4, s))      # worn front edge
        i, row = door(k * ROUND)
        t = lerp(STATIONS[int(i)], STATIONS[min(len(STATIONS) - 1, int(i) + 1)], i % 1)
        away = clamp(s / .36)
        body = body_color(lerp(t, .296, .55 * away), lerp(row, 21, .55 * away))
        keep = smoothstep(.36, .10, s + .10 * n)                      # the color of the body flows out over the shoulder
        if s < .005: keep = 1.0
        c, height, rough = mix(c, body[0], keep), lerp(height, body[1], keep), lerp(rough, body[2], keep)
    return c, height, rough


def picture(path, width, height, pixel):
    """A PNG whose rows are stored as differences, which makes it smaller. pixel gives sRGB, or sRGB and alpha."""
    import struct, zlib
    n, before, data = 0, None, bytearray()
    for y in range(height):
        row = bytes(int(clamp(c) * 255 + .5) for x in range(width) for c in pixel(x, y))
        n = len(row) // width
        before = before or bytes(len(row))
        kinds = [row, bytes((row[i] - (row[i - n] if i >= n else 0)) & 255 for i in range(len(row))), bytes((a - b) & 255 for a, b in zip(row, before))]
        best = min(range(3), key=lambda k: sum(min(v, 256 - v) for v in kinds[k]))
        data += bytes((best,)) + kinds[best]
        before = row
    def chunk(kind, body): return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    Path(path).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6 if n == 4 else 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(bytes(data), 9)) + chunk(b"IEND", b""))
    return str(path)


def jpeg(path, quality=88):
    small = Path(path).with_suffix(".jpg")
    subprocess.run(["/usr/bin/sips", "-s", "format", "jpeg", "-s", "formatOptions", str(quality), str(path), "--out", str(small)], check=True, capture_output=True)
    return str(small)


def _skin_rows(job):
    width, height, first, last = job
    return [[skin_color((x + .5) / width, (y + .5) / height) for x in range(width)] for y in range(first, last)]


def skin_pictures(folder, width=1280):
    """Color, bumps, and roughness. Worked out on several processor cores."""
    from multiprocessing import get_context
    from scenes.parts_snowfox import srgb
    height = width * 5 // 8
    jobs = [(width, height, height * i // 40, height * (i + 1) // 40) for i in range(40)]
    with get_context("fork").Pool(2) as pool: rows = [r for part in pool.map(_skin_rows, jobs, 1) for r in part]
    def flat(x, y):
        dx = rows[y][min(width - 1, x + 1)][1] - rows[y][max(0, x - 1)][1]
        dy = rows[min(height - 1, y + 1)][x][1] - rows[max(0, y - 1)][x][1]
        return tuple(.5 + .5 * a for a in unit((-dx * 1.0, dy * 1.0, 1)))
    return (jpeg(picture(folder / "skin.png", width, height, lambda x, y: srgb(tuple(clamp(a) for a in rows[y][x][0])))),
            jpeg(picture(folder / "bumps.png", width, height, flat), 92),
            jpeg(picture(folder / "wet.png", width // 2, height // 2, lambda x, y: (1, rows[y * 2][x * 2][2], 0))))


def swim(m, wave):
    """How far each point moves for one share of the stroke: 0 and 1 for the tail, 2 for the fins."""
    out = {}
    for i, (p, (kind, a, b, side)) in enumerate(zip(m.points, m.kind)):
        t = .5 - p[0] / LONG
        if wave < 2:
            size = 2.5 * smoothstep(.56, 1.05, t) ** 1.25
            angle = 5.2 * (t - .60)
            if kind == "fluke": angle += .35 * a + .25 * b
            d = (0, size * (cos(angle) if wave == 0 else sin(angle)), 0)
        elif kind == "fin":
            d = (-.25 * a * a, 1.5 * a ** 1.5, .75 * a ** 1.6 * side)
        else: continue
        if length(d) > 1e-4: out[str(i + 1)] = [round(v, 4) for v in d]   # points are numbered from 1
    return out


# ---- The land on its back -------------------------------------------------------
GORGE, FALL = -.35, 2.05                    # where the stream crosses the back, and where it leaves the land
LAND = (2.05, 5.75, 2.25)                   # middle along the back, half length, half width


def shore(x, z):
    """0 in the middle of the land, 1 on its edge, and more outside."""
    dx, dz = (x - LAND[0]) / LAND[1], z / LAND[2]
    r = sqrt(abs(dx) ** 2.6 + abs(dz) ** 2.4)
    return r + .13 * noise(x * .9, z * .9, 1, 3) + .06 * noise(x * 2.6, z * 2.6, 4, 3)


def stream(z): return GORGE + .16 * sin(z * 1.7 + .5)


def gorge(x, z): return exp(-((x - stream(z)) / (.24 + .10 * smoothstep(.4, -.8, z))) ** 4) * smoothstep(-1.25, -.75, z)


STEPS = .24


def lift(x, z):
    """How high the land stands above the skin."""
    e = shore(x, z)
    inside = smoothstep(1.0, .62, e)
    y = .46 * inside
    y += .95 * exp(-((x - 6.0) / .95) ** 2 - ((z + .25) / 1.1) ** 2)               # the rock of the lighthouse
    y += .95 * exp(-((x - 2.9) / 1.7) ** 2 - ((z + .75) / 1.15) ** 2)              # the hill of the village
    y += .62 * exp(-((x + 1.75) / 1.0) ** 2 - ((z + .1) / 1.1) ** 2)               # the grove behind the stream
    y += .10 * noise(x * 1.3, z * 1.3, 2, 6)
    y *= smoothstep(1.04, .72, e)
    level = floor(y / STEPS) * STEPS                                              # terraces
    part = (y - level) / STEPS
    y = lerp(y, level + STEPS * smoothstep(.62, .98, part), .82 * smoothstep(.2, .5, y))
    y = lerp(y, min(y, .16), gorge(x, z))
    return y - .30 * smoothstep(.97, 1.12, e)


def ground(x, z):
    t = clamp((back_height(x, z) or -9) / 3, -9, 9) * 3
    return t + lift(x, z)


def land(nx=64, nz=29):
    """The land as a skin over the back. Its UVs look straight down."""
    m = Flesh()
    x0, x1, z1 = LAND[0] - LAND[1] * 1.13, LAND[0] + LAND[1] * 1.13, LAND[2] * 1.16
    rows = [[(lerp(x0, x1, i / nx), lerp(-z1, z1, j / nz)) for i in range(nx + 1)] for j in range(nz + 1)]
    ids = [[m.point((x, ground(x, z), z)) if shore(x, z) < 1.14 else None for x, z in row] for row in rows]
    for j in range(nz):
        for i in range(nx):
            q = (ids[j][i], ids[j + 1][i], ids[j + 1][i + 1], ids[j][i + 1])
            if None in q: continue
            m.face(q, 0, True)
            m.uv.append([(a / nx, b / nz) for a, b in ((i, j), (i, j + 1), (i + 1, j + 1), (i + 1, j))])
    return m


HOMES = [  # x, z, turn, size, kind, roof
    (3.55, .62, 8, 1.0, 0, 0), (2.45, .78, -12, .95, 1, 1), (1.45, .55, 14, .92, 2, 2), (4.45, .30, 24, .90, 1, 2), (3.05, -.20, -6, 1.02, 2, 1),
    (2.02, -.32, 10, 1.0, 0, 0), (3.70, -.72, 18, .95, 1, 0), (2.70, -1.02, 0, 1.08, 0, 2), (1.10, -.62, -20, .9, 1, 1), (-1.45, .62, 10, .92, 2, 0), (-2.25, -.05, -14, .85, 0, 1)]
PATHS = [[(5.7, .55), (4.95, .72), (4.0, 1.12), (3.0, 1.22), (1.9, 1.18), (.9, .98), (.12, .86), (-.35, .86), (-.9, .95), (-1.8, .98), (-2.5, .45)],
         [(3.0, 1.22), (2.95, .5), (2.5, .1), (2.55, -.55), (2.0, -.85)], [(4.0, 1.12), (4.1, .0), (3.3, -.55)]]


def off_path(x, z):
    best = 9
    for path in PATHS:
        for a, b in zip(path, path[1:]):
            dx, dz = b[0] - a[0], b[1] - a[1]
            t = clamp(((x - a[0]) * dx + (z - a[1]) * dz) / (dx * dx + dz * dz))
            best = min(best, hypot(x - a[0] - dx * t, z - a[1] - dz * t))
    return best


BEDS = [(4.95, 1.18, .42, .26, 5), (.55, 1.42, .42, .22, -8), (2.4, 1.62, .55, .17, 2), (3.6, 1.60, .45, .17, -4), (-1.5, 1.42, .50, .22, 6), (.35, .25, .30, .30, 0), (4.9, -.45, .32, .34, 10)]


def bed_at(x, z):
    for k, (bx, bz, w, d, turn) in enumerate(BEDS):
        a = turn * pi / 180
        u, v = (x - bx) * cos(a) - (z - bz) * sin(a), (x - bx) * sin(a) + (z - bz) * cos(a)
        if abs(u) < w and abs(v) < d: return k, u / w, v / d
    return None


def land_color(u, v):
    x = lerp(LAND[0] - LAND[1] * 1.13, LAND[0] + LAND[1] * 1.13, u)
    z = lerp(-LAND[2] * 1.16, LAND[2] * 1.16, v)
    e, h, w = shore(x, z), lift(x, z), .03
    steep = hypot(lift(x + w, z) - h, lift(x, z + w) - h) / w
    n, f = noise(x * 1.6, z * 1.6, 3, 12), fbm(x * 9, z * 9, 1, 3, 4)
    c = mix((.105, .205, .035), (.27, .34, .060), smoothstep(-.5, .6, n + .5 * f))
    c = mix(c, (.045, .110, .030), smoothstep(.1, .7, f) * .6)
    c = mix(c, (.50, .30, .10), .35 * smoothstep(.35, .8, noise(x * 3.1, z * 3.1, 8, 2)))
    stone = mix((.30, .25, .22), (.48, .41, .35), .5 + .5 * noise(x * 14, h * 22, z * 14, 5))
    c = mix(c, stone, smoothstep(.55, 1.15, steep + .25 * f))
    c = mix(c, mix((.050, .095, .026), (.115, .165, .040), smoothstep(-.2, .5, n * .6 + f)), smoothstep(.80, .97, e + .10 * f))
    p = off_path(x, z)
    c = mix(c, mul((.60, .46, .31), 1 + .25 * f), smoothstep(.105, .07, p + .02 * f) * smoothstep(1.0, .9, e))
    b = bed_at(x, z)
    if b:
        k, a, d = b
        rows = .5 + .5 * cos(d * pi * (5 if k % 2 else 4))
        crop = [(.62, .16, .13), (.12, .30, .05), (.80, .50, .10), (.30, .16, .42), (.16, .34, .08), (.85, .42, .38), (.42, .20, .50)][k]
        c = mix((.095, .055, .032), mul(mix(crop, (.10, .24, .04), .45 * (noise(x * 26, z * 26, 0, 7) > .1)), .8 + .4 * f), smoothstep(.35, .6, rows))
    c = mix(c, (.10, .20, .20), smoothstep(.55, .85, gorge(x, z)))
    return tuple(clamp(a, .01, .9) for a in c)


def _land_rows(job):
    width, height, first, last = job
    return [[land_color((x + .5) / width, (y + .5) / height) for x in range(width)] for y in range(first, last)]


def land_picture(folder, width=768):
    from multiprocessing import get_context
    from scenes.parts_snowfox import srgb
    height = 336
    with get_context("fork").Pool(2) as pool:
        rows = [r for part in pool.map(_land_rows, [(width, height, i, i + 8) for i in range(0, height, 8)], 1) for r in part]
    return jpeg(picture(folder / "land.png", width, height, lambda x, y: srgb(rows[y][x])))


# ---- The village ------------------------------------------------------------------
def home(kind):
    """A small house, front toward +Z. Slots: 0 wall, 1 roof, 2 wood, 3 light in the windows, 4 stone, 5 door."""
    w, d, h, pitch = ((.80, .56, .44, 46), (.62, .54, .62, 50), (.92, .52, .40, 42))[kind]
    m, a = Mesh(), pitch * pi / 180
    rise = d / 2 * sin(a) / cos(a)
    m.join(box(w, .40, d), (0, -.32, 0), scale=(1.04, 1, 1.05), slot=4)
    m.join(prism([(-d / 2, 0), (d / 2, 0), (d / 2, h), (0, h + rise), (-d / 2, h)], w), rot=(0, 90, 0), slot=0)
    slope, eave = (d / 2 + .075) / cos(a), .075
    for e in (1, -1):
        for i in range(5):                     # overlapping rows of shingles
            t = (i + .5) / 5 * slope
            y, z = h + rise + .02 - t * sin(a), t * cos(a) * e
            m.join(box(w + .14 + .012 * (i % 2), .026, slope / 5 + .035), (0, y, z), ((pitch - 5) * e, 0, 0), slot=1)
    m.join(box(w + .16, .035, .05), (0, h + rise + .012, 0), slot=2)
    x = w * .30
    m.join(box(.11, rise + .16, .11), (-x, h + .05, -d * .16), slot=4).join(box(.14, .03, .14), (-x, h + rise + .20, -d * .16), slot=4)
    def window(p, turn, k=1.0):
        for part, at, size, slot in ((1, (0, 0, .004), (.125 * k, .155 * k, .016), 2), (2, (0, .014, .010), (.092 * k, .124 * k, .016), 3), (3, (0, .07 * k, .017), (.10 * k, .010, .012), 2),
                                     (4, (0, .014, .017), (.010, .124 * k, .012), 2), (5, (-.093 * k, .0, .008), (.052 * k, .15 * k, .014), 5), (6, (.093 * k, .0, .008), (.052 * k, .15 * k, .014), 5)):
            m.join(box(*size), add(p, rotate(at, (0, turn, 0))), (0, turn, 0), slot=slot)
    f = d / 2
    if kind == 0:
        for q in (-.26, .24): window((q, .15, f), 0)
        window((w / 2, .16, 0), 90), window((-w / 2, .16, 0), -90), window((w / 2, h + .03, 0), 90, .8)
        door = -.02
    elif kind == 1:
        window((.17, .12, f), 0), window((-.15, .40, f), 0), window((.15, .40, f), 0), window((w / 2, .38, .1), 90), window((-w / 2, .2, 0), -90), window((w / 2, .12, -.08), 90)
        m.join(box(.50, .02, .16), (0, .335, f + .07), slot=2)      # a balcony
        for i in range(6): m.join(box(.012, .09, .012), (-.24 + i * .096, .35, f + .14), slot=2)
        m.join(box(.50, .012, .014), (0, .44, f + .14), slot=2)
        door = -.13
    else:
        for q in (-.33, .02, .32): window((q, .12, f), 0)
        window((w / 2, .14, 0), 90), window((-w / 2, .14, 0), -90)
        door = -.155
    m.join(box(.125, .25, .016), (door, 0, f + .004), slot=2).join(box(.098, .232, .018), (door, 0, f + .009), slot=5)
    m.join(box(.20, .03, .10), (door, -.03, f + .05), slot=4)
    for i in (-1, 1):
        for j in (-1, 1): m.join(box(.035, h, .035), (i * (w / 2 - .008), 0, j * (d / 2 - .008)), slot=2)
    for e in (-1, 1): m.join(box(.03, .03, d), (e * (w / 2 + .002), h - .02, 0), slot=2)
    return m


def lighthouse():
    """Slots: 0 white, 1 coral bands, 2 dark metal, 3 lamp, 4 stone."""
    m = Mesh()
    m.join(lathe([(.46, -.5), (.44, .06), (.36, .10), (.34, .16)], 20, 4))
    r = lambda y: lerp(.30, .185, (y / 1.75) ** .8)
    for i in range(5):
        a, b = .14 + i * .33, .14 + (i + 1) * .33
        m.join(lathe([(r(a), a), (r(b), b)], 20, i % 2))
    m.join(lathe([(.19, 1.79), (.29, 1.84), (.29, 1.88), (.0, 1.88)], 20, 2))
    for i in range(12):
        a = tau * i / 12
        m.join(box(.012, .12, .012), (.27 * cos(a), 1.88, .27 * sin(a)), slot=2)
    m.join(torus(.27, .009, 20, 5, 2), (0, 2.0, 0))
    m.join(lathe([(.0, 1.88), (.085, 1.89), (.115, 2.02), (.085, 2.15), (0, 2.16)], 14, 3, crease=180))
    for i in range(8):
        a = tau * i / 8
        m.join(box(.016, .30, .016), (.155 * cos(a), 1.88, .155 * sin(a)), (0, -a * 180 / pi, 0), slot=2)
    m.join(lathe([(.20, 2.17), (.185, 2.21), (.10, 2.33), (.025, 2.38), (.012, 2.52), (0, 2.53)], 16, 1))
    for y, a in ((.55, 80), (1.0, 60), (1.45, 85), (.62, 180), (1.2, 10)):
        q = a * pi / 180
        m.join(box(.07, .12, .03), (r(y) * cos(q), y, r(y) * sin(q)), (0, 90 - a, 0), slot=3)
    m.join(box(.15, .30, .05), (.02, .12, .33), slot=2)
    return m


def rope_bridge(length_=1.15, wide=.24, sag=.13):
    """Along X, its ends at Y = 0. Slots: 0 planks, 1 rope, 2 posts."""
    m, n = Mesh(), 17
    def y(t): return -sag * 4 * t * (1 - t)
    for i in range(n):
        t = (i + .5) / n
        m.join(box(length_ / n * .74, .018, wide * (1 + .06 * sin(i * 2.3))), ((t - .5) * length_, y(t) - .01, .008 * sin(i * 1.7)), (0, 5 * sin(i * 3.1), 0))
    for e in (-1, 1):
        for up, dip in ((0, 1), (.20, .75)):
            m.join(tube([((t - .5) * length_, y(t) * dip + up, e * wide * .54) for t in (k / 8 for k in range(9))], .009, 4, 1))
        for k in range(1, 8): m.join(tube([((k / 8 - .5) * length_, y(k / 8), e * wide * .54), ((k / 8 - .5) * length_, y(k / 8) * .75 + .2, e * wide * .54)], .005, 3, 1))
        for q in (-1, 1): m.join(cylinder(.026, .46, 7, .022, slot=2), (q * length_ * .5, -.2, e * wide * .56), (0, 0, -q * 6))
    return m


def leafy(s, name, shape, leaves, seed, at, rot=(0, 0, 0), scale=1.0, size=.05, wood="Bark", leaf="Leaves", shade="Leaf Shade", tones=((.10, .22, .04), (.30, .40, .07))):
    """A plant whose leaves grow on hidden round shapes by geometry nodes. shape gives (wood mesh, [(middle, radii)])."""
    from scenes.parts_snowfox import SkinMesh, pick_slot, program
    trunk, crowns = shape
    m, rng = SkinMesh(), random.Random(seed)
    m.plain(trunk, 2)
    for c, r in crowns:
        ball = sphere(1.0, 10, 6)
        m.plain(ball, 0, move=lambda p: tuple(c[i] + p[i] * r[i] * (1 + .16 * noise(p[0] * 2 + c[0] * 9, p[1] * 2 + c[1] * 9, p[2] * 2, seed)) for i in range(3)))
    m.add([(0, 0, 0), (.36, .18, .10), (0, .10, 1.0), (-.36, .18, .10)], [(0, 3, 2, 1)], [[(0, 0)] * 4], 1)
    m.points[-4:] = [mul(p, size) for p in m.points[-4:]]
    s.mesh(name, m, [shade, leaf, wood], at, rot, scale)
    low, high = min(c[1] - r[1] for c, r in crowns), max(c[1] + r[1] for c, r in crowns)
    steps = [{"do": "add", "kind": "separateGeometry", "name": "Crown", "settings": {"domain": "face"}}, {"do": "add", "kind": "separateGeometry", "name": "Leaf", "settings": {"domain": "face"}},
             {"do": "add", "kind": "distributePointsOnFaces", "name": "Places", "settings": {"count": leaves, "seed": seed, "minScale": .6, "maxScale": 1.35}},
             {"do": "add", "kind": "instanceOnPoints", "name": "Leaves", "settings": {"alignNormal": True}}, {"do": "add", "kind": "joinGeometry", "name": "Plant"}, {"do": "add", "kind": "joinGeometry", "name": "Whole"}]
    links = [("Group Input", "Geometry", "Crown", "Geometry"), ("Crown", "Rest", "Leaf", "Geometry"), ("Crown", "Selected", "Places", "Geometry"), ("Places", "Points", "Leaves", "Points"),
             ("Leaf", "Selected", "Leaves", "Instance"), ("Leaf", "Rest", "Plant", "GeometryA"), ("Leaves", "Geometry", "Plant", "GeometryB"),
             ("Plant", "Geometry", "Whole", "GeometryA"), ("Crown", "Selected", "Whole", "GeometryB"), ("Whole", "Geometry", "Group Output", "Geometry")]
    steps += [{"do": "connect", "from": a, "fromSocket": b, "to": c, "toSocket": d} for a, b, c, d in links]
    s.tool("geo_nodes_edit_graph", object=name, steps=steps)
    s.tool("geo_nodes_edit_fields", object=name, node="Crown", programJSON=pick_slot(0))
    s.tool("geo_nodes_edit_fields", object=name, node="Leaf", programJSON=pick_slot(1))
    s.tool("geo_nodes_edit_fields", object=name, node="Places", programJSON=program({
        "seed": ("constant", {}, seed), "luck": ("random", {"seed": "seed"}), "a": ("constant", {}, (*tones[0], 1)), "b": ("constant", {}, (*tones[1], 1)),
        "eight": ("constant", {}, 8.0), "seven": ("constant", {}, 7.0), "wide": ("multiply", {"a": "luck", "b": "eight"}), "whole": ("floor", {"value": "wide"}),
        "shade": ("divide", {"a": "whole", "b": "seven"}),          # eight shades, so that the scene can be exported
        "all": ("mixColor", {"a": "a", "b": "b", "factor": "shade"})}, color="all"))
    return name


def round_tree(seed, tall=1.0):
    rng, m = random.Random(seed), Mesh()
    top = (.05 * tall, .55 * tall, .02)
    m.join(tube([(0, -.15, 0), (.0, .15 * tall, .01), (.03 * tall, .35 * tall, 0), top], [.05 * tall, .036 * tall, .028 * tall, .016 * tall], 7, caps=False))
    crowns = [((top[0], .72 * tall, 0), (.27 * tall, .24 * tall, .26 * tall))]
    for i in range(5):
        a = i * tau / 5 + rng.uniform(-.3, .3)
        c = (.05 * tall + cos(a) * .22 * tall, rng.uniform(.52, .74) * tall, sin(a) * .22 * tall)
        m.join(tube([(.03 * tall, .34 * tall, 0), c], [.018 * tall, .006 * tall], 5, caps=False))
        k = rng.uniform(.13, .19) * tall
        crowns.append((c, (k, k * .82, k)))
    return m, crowns


def cypress_tree(tall=1.1):
    return cylinder(.028, tall * .3, 7).bend(lambda x, y, z: (x, y - .1, z)), [((0, tall * .30, 0), (.115, tall * .25, .115)), ((.01, tall * .60, 0), (.085, tall * .30, .085))]


# ---- Small things on the whale ------------------------------------------------------
def on_skin(t, row, side=1):
    """A place on the skin, and the direction away from it."""
    def p(a, b):
        y, z = body_at(a, b, True)
        return to_space(a, y, z * side)
    u, v = sub(p(t + .003, row), p(t - .003, row)), sub(p(t, row + .3), p(t, row - .3))
    n = unit(cross(u, v))
    y, z = body_at(t, row)
    if n[2] * side < 0 and row < LOW + HIGH - 1: n = mul(n, -1)
    if row >= LOW + HIGH - 1 and n[1] < 0: n = mul(n, -1)
    return to_space(t, y, z * side), n


def settle(m, part, place, out, turn=0.0, slot=None):
    """Join a part whose own +Y goes along `out`."""
    u, v = frame(out)
    c, k = cos(turn), sin(turn)
    a, b = add(mul(u, c), mul(v, k)), add(mul(u, -k), mul(v, c))
    if dot(cross(a, out), b) > 0: b = mul(b, 1)
    else: b = mul(b, -1)
    copy = Mesh().join(part)
    copy.points = [add(place, add(add(mul(a, p[0]), mul(out, p[1])), mul(b, p[2]))) for p in copy.points]
    return m.join(copy, slot=slot)


def dome(m, t, row, side, size, high, sides=8):
    """A soft swelling that follows the skin and takes its color from the same picture."""
    whole = LOW + HIGH
    p0, n = on_skin(t, row, side)
    fore = unit(sub((1, 0, 0), mul(n, n[0])))
    up = cross(n, fore)
    if up[1] < 0: up = mul(up, -1)
    y0, z0 = body_at(t, row - .5, True); y1, z1 = body_at(t, row + (.5 if row < whole - .5 else 0), True)
    wide = max(.05, hypot(y1 - y0, z1 - z0) * LONG / (1 if row < whole - .5 else .5))
    lean = 1.7 * t + row
    rings, uvs = [], []
    for far, h in ((1.75, -.040), (1.30, .08 * high), (.84, .58 * high), (.44, .95 * high)):
        ring, uv = [], []
        for i in range(sides + 1):
            a = tau * i / sides + lean
            d = size * far * (1 + .10 * sin(2 * a + 5 * lean))
            x, y = d * cos(a), d * sin(a)
            tt, rr = max(.004, t - x / LONG), row + y / wide if row < whole - .5 else whole - abs(y) / wide
            rr = min(rr, whole)
            q = on_skin(tt, rr, side if row < whole - .5 or y * up[2] * side >= 0 else -side)[0]
            sink = clamp(dot(sub(q, p0), n), -.55 * d, .25 * d)          # how the skin falls away from the flat plane of the knob
            if i < sides: ring.append(m.point(add(p0, add(add(mul(fore, x), mul(up, y)), mul(n, sink + h)))))
            uv.append((tt, 1 - ATLAS * rr / whole))
        rings.append(ring); uvs.append(uv)
    top = m.point(add(p0, mul(n, high)))
    first = len(m.faces)
    for a, b, ua, ub in zip(rings, rings[1:], uvs, uvs[1:]): m.strip(a, b, ua, ub, False, True)
    for i in range(sides): m.face((rings[-1][i], rings[-1][(i + 1) % sides], top), 0, True); m.uv.append((uvs[-1][i], uvs[-1][i + 1], (t, 1 - ATLAS * row / whole)))
    out = on_skin(t, row, side)[1]
    if dot(m.normal(m.faces[-1]), out) < 0:
        for k in range(first, len(m.faces)): m.faces[k], m.uv[k] = m.faces[k][::-1], m.uv[k][::-1]


def bumps():
    """The knobs on the head, as soft swellings of the skin."""
    m = Flesh()
    for t, row, size, where, _ in KNOBS:
        middle = row >= LOW + HIGH
        for side, bit in ((1, 1), (-1, 2)):
            if where & bit and not (middle and side < 0) or middle and side > 0: dome(m, t, row, side, size * (1 if side > 0 else .9), size * .60)
    return m


def barnacles(seed=1, count=12, spread=.27):
    """A patch of small cones with open tops, on Y = 0. Slots: 0 shell, 1 dark inside."""
    rng, m, places = random.Random(seed), Mesh(), []
    while len(places) < count:
        a, r, size = rng.uniform(0, tau), spread * rng.random() ** .7, rng.uniform(.045, .095)
        p = (cos(a) * r * 1.4, sin(a) * r)
        if all(hypot(p[0] - q[0], p[1] - q[1]) > (size + k) * .8 for q, k in places): places.append((p, size))
    for (x, z), r in places:
        m.join(lathe([(r, -.06), (r * .86, r * .35), (r * .50, r * .72), (r * .36, r * .66)], 8, 0), (x, 0, z), (rng.uniform(-12, 12), rng.uniform(0, 90), rng.uniform(-12, 12)))
        m.join(lathe([(r * .40, 0), (0, r * .02)], 8, 1), (x, r * .55, z))
    return m


def eye(side):
    """A calm eye, half closed, in a soft swelling with folds. Slots: 0 skin, 1 eye, 2 iris, 3 pupil, 4 light in the eye."""
    m, whole = Flesh(), LOW + HIGH
    p0, n = on_skin(*EYE, side)
    fore = unit(sub((1, .02, 0), mul(n, dot((1, .02, 0), n))))
    up = cross(n, fore) if side > 0 else cross(fore, n)
    if up[1] < 0: up = mul(up, -1)
    y0, z0 = body_at(EYE[0], EYE[1] - .5, True); y1, z1 = body_at(EYE[0], EYE[1] + .5, True)
    wide = hypot(y1 - y0, z1 - z0) * LONG
    R, deep = .27, .135
    def ball(x, y, r=R): return sqrt(max(0.0, r * r - x * x - y * y)) - deep
    def rim(a):                                   # the opening between the lids: an almond, flatter above
        c, s = cos(a), sin(a)
        return .215 * c, (.075 if s > 0 else .070) * s * (1 - .25 * c * c) - .018 * c
    def skin(a, far):
        """Out from the opening: the thick edge of the lid, folds that die away, and at last the skin of the body."""
        x, y = rim(a)
        d = lerp(0, .40, far)
        s = sin(a)
        x, y = x + cos(a) * d * 1.05, y + s * d * (.92 if s > 0 else .80)
        tt, rr = EYE[0] - x / LONG, EYE[1] + y / wide
        q, nn = on_skin(tt, rr, side)
        near = ball(*rim(a)) + .020
        swell = .105 * (1 - far) ** 1.9 * (1 - .35 * abs(cos(a)))
        folds = .022 * sin(far * 21 - 1.0) * smoothstep(.04, .2, far) * smoothstep(.85, .35, far) * abs(s) ** .5
        h = lerp(near, swell + folds, smoothstep(0, .16, far)) - .02 * smoothstep(.80, 1, far)
        return add(q, mul(nn, h)), (tt, 1 - ATLAS * rr / whole)
    around, rings, uvs = 24, [], []
    inner = [add(p0, add(add(mul(fore, rim(tau * i / around)[0]), mul(up, rim(tau * i / around)[1])), mul(n, ball(*rim(tau * i / around)) - .03))) for i in range(around)]
    rings.append([m.point(p) for p in inner]); uvs.append([skin(tau * i / around, 0)[1] for i in range(around + 1)])
    for far in (0, .06, .13, .21, .29, .37, .45, .54, .66, .82, 1):
        made = [skin(tau * i / around, far) for i in range(around + 1)]
        rings.append([m.point(p) for p, _ in made[:-1]]); uvs.append([u for _, u in made])
    for a, b, ua, ub in zip(rings, rings[1:], uvs, uvs[1:]): m.strip(a, b, ua, ub, False, True)
    if dot(m.normal(m.faces[around * 9]), n) < 0: m.faces, m.uv = [f[::-1] for f in m.faces], [u[::-1] for u in m.uv]
    def cap(x, y, wide_, tall, r, slot, sides=20, rings_=4):
        def at(a, k): 
            px, py = x + wide_ * k * cos(a), y + tall * k * sin(a)
            return m.point(add(p0, add(add(mul(fore, px), mul(up, py)), mul(n, ball(px, py, r)))))
        first, middle = len(m.faces), at(0, 0)
        loops = [[at(tau * i / sides, k / rings_) for i in range(sides)] for k in range(1, rings_ + 1)]
        for i in range(sides): m.face((middle, loops[0][i], loops[0][(i + 1) % sides]), slot, True)
        for a, b in zip(loops, loops[1:]):
            for i in range(sides): m.face((a[i], b[i], b[(i + 1) % sides], a[(i + 1) % sides]), slot, True)
        for k in range(first, len(m.faces)):
            if dot(m.normal(m.faces[first]), n) < 0: m.faces[k] = m.faces[k][::-1] if k > first else m.faces[k]
        if dot(m.normal(m.faces[first]), n) < 0: m.faces[first] = m.faces[first][::-1]
        m.uv += [[(.3, .9)] * len(f) for f in m.faces[first:]]
    cap(0, 0, .224, .086, R, 1)
    cap(.012, .000, .094, .079, R + .002, 2)
    cap(.014, -.006, .052, .034, R + .004, 3, 16, 3)
    cap(.048, .030, .017, .017, R + .007, 4, 10, 2)
    return m


# ---- Water and air --------------------------------------------------------------
def fall_path(q, t, lag, tall=9.0, wide=.40):
    y = -tall * (.06 * t + .94 * t ** 1.55)
    return (q * wide * (.5 + .95 * t) - (1.7 + lag) * t ** 2.1, y, .10 + .75 * sqrt(t) + .15 * lag * t)


def veil_color(u, v):
    """Falling water, 0 at the lip to 1 far below: a closed sheet that tears into strands and then into wisps. Gives sRGB and alpha."""
    pull = .38 * noise(u * 3, v * 3.0, 3, 5) * v
    strand = fbm((u + pull) * 5, v * 4.5, 2, 4, 14) + .24 * noise((u + pull) * 17, v * 8, 7, 3)
    wisp = fbm(u * 5 + pull * 6, v * 7, 9, 5, 6)
    body = strand * lerp(1, .5, v) + .95 * v * wisp
    edge = min(u, 1 - u) + .07 * noise(v * 7, u * 2, 1, 8)
    a = smoothstep(lerp(-1.3, .10, v ** .55), lerp(-.4, 1.0, v ** .55), body) * smoothstep(0, lerp(.07, .30, v), edge) * smoothstep(1.0, .42, v + .16 * wisp)
    k = .5 + .5 * smoothstep(-.6, .6, strand)
    return (*mix((.72, .82, .90), (1, 1, 1), k), clamp(a * lerp(.94, .70, v)))


def _veil_rows(job):
    width, height, first, last = job
    return [[veil_color((x + .5) / width, (y + .5) / height) for x in range(width)] for y in range(first, last)]


def veil_picture(folder, width=224, height=512):
    from multiprocessing import get_context
    with get_context("fork").Pool(2) as pool: rows = [r for part in pool.map(_veil_rows, [(width, height, i, i + 16) for i in range(0, height, 16)], 1) for r in part]
    return picture(folder / "veil.png", width, height, lambda x, y: rows[y][x])


def waterfall():
    """Three veils of falling water behind each other. They leave the land at the origin toward +Z in one curved sheet and drift toward -X."""
    m = Flesh()
    for k, (wide, lag, deep, tall, mirror) in enumerate(((.80, 0, 0, .92, False), (.66, .22, -.10, .80, True), (.50, -.25, .09, .68, False))):
        rows, uvs = [], []
        for j in range(23):
            v = (j / 22) ** 1.25
            t = v * tall
            row, uv = [], []
            for i in range(9):
                q = i / 4 - 1
                p = fall_path(q * wide * 1.9 / (1 + .5 * t), t, lag)
                fold = (.05 + .16 * t) * sin(q * 4.2 + k * 2 + t * 3.1) + .05 * t * sin(q * 9 + k)
                row.append(m.point((p[0] + .10 * t * sin(t * 6 + k + q), p[1] - .03 * (1 - q * q) * (t < .02), p[2] + deep * smoothstep(0, .15, t) + fold * smoothstep(0, .25, t) + .10 * (1 - q * q) * smoothstep(0, .1, t)))); m.kind.append(None)
                uv.append(((1 - i / 8) if mirror else i / 8, v))
            rows.append(row); uvs.append(uv)
        for a, b, ua, ub in zip(rows, rows[1:], uvs, uvs[1:]): m.strip(a, b, ua, ub, False)
    return m


def roots():
    """Roots that leave the edge of the land, fork, and creep down over the skin."""
    rng, m = random.Random(21), Mesh()
    def creep(t, row, side, reach, lean, thick, depth, seed):
        path, steps = [], 9
        for j in range(steps):
            q = j / (steps - 1)
            tt = t + (lean * q + .0065 * sin(q * 5.5 + seed) * q + .0022 * sin(q * 14 + 2 * seed)) * reach / 4
            p, n = on_skin(tt, row - reach * q, side)
            path.append((tt, row - reach * q, add(p, mul(n, .35 * thick * (1 - q) - .006))))
        m.join(tube([p for _, _, p in path], [thick * (1 - .86 * (j / (steps - 1)) ** .8) for j in range(steps)], 5))
        if depth:
            for k in range(rng.choice((1, 2))):
                a = path[rng.choice((2, 3, 4))]
                creep(a[0], a[1], side, reach * rng.uniform(.35, .6), (1 if k else -1) * rng.uniform(.012, .026), thick * .58, depth - 1, seed + k + 1.7)
    for i in range(17):
        side = 1 if i < 13 else -1
        x = lerp(LAND[0] - LAND[1] * .9, LAND[0] + LAND[1] * .95, ((i + rng.uniform(0, 1)) / 13) if i < 13 else rng.random())
        if side > 0 and abs(x - stream(2.0)) < .6: continue
        t = .5 - x / LONG
        row = next((r / 5 for r in range(5 * (LOW + HIGH) - 1, 5 * (LOW + 4), -1) if shore(x, body_at(t, r / 5, True)[1] * LONG * side) > .97), None)
        if row is not None: creep(t, row + .3, side, rng.choice((1.2, 1.8, 2.6, 3.6)) * rng.uniform(.8, 1.2), rng.uniform(-.014, .014), rng.uniform(.030, .062), 1, i * 2.3)
    return m


def balloon():
    """A small balloon with a basket, the mouth of its bag at Y = 0. Slots: 0 coral, 1 cream, 2 gold, 3 wicker, 4 rope, 5 flame, 6 dark."""
    from scenes.parts_ancient import envelope
    def pattern(g, t):
        if t < .10 or t > .93: return 2
        if .50 < t < .60: return 1 if g % 2 else 2
        return 0 if g % 2 else 1
    m = envelope(1.0, 12, 13, pattern)
    m.join(lathe([(.17, -.98), (.21, -.72)], 14, 3)).join(lathe([(.17, -.98), (0, -.98)][::-1], 14, 3)).join(torus(.21, .022, 16, 6, 3), (0, -.72, 0)).join(lathe([(.20, -.73), (0, -.80)], 14, 6))
    for i in range(8):
        a = tau * i / 8
        m.join(tube([(.205 * cos(a), -.72, .205 * sin(a)), (.165 * cos(a), .02, .165 * sin(a))], .006, 3, 4))
    m.join(cylinder(.05, .06, 8, slot=6), (0, -.32, 0)).join(lathe([(.03, -.26), (.045, -.16), (0, .06)], 8, 5))
    for x, z in ((-.07, .04), (.08, -.02)): m.join(sphere(.048, 8, 6, 6), (x, -.58, z)).join(cylinder(.06, .16, 8, .035, slot=2 if x < 0 else 0), (x, -.76, z))
    return m


def bird(up=.35):
    """A white seabird, beak toward +X, wings of 1.6 m. Slots: 0 white, 1 gray tips."""
    m = Mesh()
    line = [(.0, -.42), (.05, -.30), (.085, -.10), (.08, .10), (.055, .24), (.05, .32), (.02, .40), (0, .46)]
    m.join(lathe(line, 9, crease=180), rot=(0, 0, -90))
    m.join(prism([(-.62, .11), (-.62, -.11), (-.30, -.04), (-.30, .04)], .012), rot=(-90, 0, 0))
    for side in (1, -1):
        rows = []
        for i in range(8):
            t = i / 7
            z = .80 * t
            y = .03 + up * (sin(min(1, t * 1.9) * pi / 2) * .55 + (.45 - .9 * (up < 0)) * t) * .9
            front = .11 + .06 * sin(t * 2.4) - .30 * max(0, t - .42) ** 1.1
            back = front - lerp(.24, .03, t ** 1.6)
            rows.append([(front, y, z * side), (lerp(front, back, .4), y + .022, z * side), (back, y, z * side)])
        first = len(m.faces)
        m.grid(rows, flip=side < 0)
        for f in range(first, len(m.faces)): m.slots[f] = 1 if f - first >= 11 else 0
    return m
