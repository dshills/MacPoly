"""Figures, clothes, swords, sky and ridge for MoonlitDuel.

The clothes are shaped around the two bodies as they stand in the clash. Every point then goes back through the bones
to the rest pose, so the figures wear them in every frame.
"""
from kit import *
import hashlib, json, struct, uuid, zlib
from array import array
from pathlib import Path
from core import Scene, b64

FPS = 30
WHO = {
    "Red": dict(name="Crimson Fighter", build="tall", height=1.80, at=(-1.08, 0, .12), turn=90, moves=["twoHandReady", "twoHandChop"], clash=("Two Hand Chop", 16.0), guard="Two Hand Ready",
                colors=dict(skin="#d9a27c", hair="#120d10", top="#5a0f14", bottom="#1b1216", shoes="#1a1213", eyes="#2a1710", lips="#a8624f", belt="#1a1213")),
    "Blue": dict(name="Indigo Fighter", build="tall", height=1.80, at=(1.06, 0, -.138), turn=-90, moves=["swordReady", "swordSlash"], clash=("Sword Slash", 13.0), guard="Sword Ready",
                 colors=dict(skin="#e3b591", hair="#0f1016", top="#1a2350", bottom="#10131f", shoes="#12131a", eyes="#1a1d2c", lips="#ad6a5c", belt="#12131a")),
}


# ---- Matrices, stored column by column as MacPoly writes them ---------------
def m_mul(a, b): return [sum(a[k * 4 + r] * b[c * 4 + k] for k in range(4)) for c in range(4) for r in range(4)]
def m_at(m, p): return tuple(m[r] * p[0] + m[4 + r] * p[1] + m[8 + r] * p[2] + m[12 + r] for r in range(3))
def m_dir(m, p): return tuple(m[r] * p[0] + m[4 + r] * p[1] + m[8 + r] * p[2] for r in range(3))


def m_inv(m):
    a, b, c, d, e, f, g, h, i = m[0], m[4], m[8], m[1], m[5], m[9], m[2], m[6], m[10]
    A, B, C = e * i - f * h, c * h - b * i, b * f - c * e
    D, E, F = f * g - d * i, a * i - c * g, c * d - a * f
    G, H, I = d * h - e * g, b * g - a * h, a * e - b * d
    k = 1 / (a * A + b * D + c * G)
    out = [A * k, D * k, G * k, 0, B * k, E * k, H * k, 0, C * k, F * k, I * k, 0, 0, 0, 0, 1]
    t = m_dir(out, (m[12], m[13], m[14]))
    out[12:15] = [-x for x in t]
    return out


def flat(m):
    return [x for row in m for x in row] if isinstance(m[0], (list, tuple)) else list(m)


def cast(s, detail):
    for who, w in WHO.items():
        s.tool("character_add", name=w["name"], detail=detail, build=w["build"], height=w["height"], moves=w["moves"], translation=list(w["at"]), turnDegrees=w["turn"], colors=w["colors"])


# ---- Projects on disk ---------------------------------------------------------
def patch(package, change):
    """Rewrite scene.json of a saved project. change(scene, files) may add files by path."""
    package = Path(package)
    scene, manifest = json.loads((package / "scene.json").read_text()), json.loads((package / "manifest.json").read_text())
    files = {}
    gone = change(scene, files) or []
    files["scene.json"] = json.dumps(scene, sort_keys=True, separators=(",", ":")).encode()
    stock = {x["path"]: x for x in manifest["inventory"]}
    for path, data in files.items():
        (package / path).parent.mkdir(exist_ok=True)
        (package / path).write_bytes(data)
        stock[path] = {"bytes": len(data), "path": path, "sha256": hashlib.sha256(data).hexdigest()}
    for path in [k for k in stock if k in gone or k.startswith("clips/") and k[6:-5] not in scene["resources"]["clipIDs"]]:
        (package / path).unlink()
        del stock[path]
    manifest["inventory"] = [stock[k] for k in sorted(stock)]
    (package / "manifest.json").write_text(json.dumps(manifest, sort_keys=True, separators=(",", ":")))


def objects(scene):
    o = scene["objects"]
    return {x["name"]: x for x in (o.values() if isinstance(o, dict) else o)}


def weigh(scene, name, weights):
    """weights: for each point a list of (joint, share)."""
    out = {}
    for i, w in enumerate(weights):
        w = sorted(w, key=lambda x: -x[1])[:4]
        total = sum(x[1] for x in w)
        parts = [round(64 * k / total) for _, k in w]  # sixty-fourths keep the project small
        parts[0] += 64 - sum(parts)
        w = [(j, k / 64) for (j, _), k in zip(w, parts) if k] + [(0, 0)] * 4
        out[str(i + 1)] = {"jointIndices": [j for j, _ in w[:4]], "weights": [k for _, k in w[:4]]}
    objects(scene)[name]["skinBinding"]["vertexWeights"] = out


def posed_points(package, clip, frame, temp):
    """Points of every mesh as they stand in a frame: {object: [((u, v), world place), ...]}"""
    import subprocess, core
    out = Path(temp) / "pose.glb"
    done = subprocess.run([core.BINARY, "export", str(package), "--format", "glb", "--current-pose", str(frame), "--clip", clip, "--output", str(out), "--overwrite",
                           *(x for k in ("lighting", "optics", "materials", "animation", "hierarchy") for x in ("--allow-loss", k))], capture_output=True, text=True)
    if done.returncode: raise RuntimeError(done.stdout + done.stderr)
    data = out.read_bytes()
    n = struct.unpack("<I", data[12:16])[0]
    doc, body = json.loads(data[20:20 + n]), data[28 + n:]
    def read(i, parts):
        a = doc["accessors"][i]; v = doc["bufferViews"][a["bufferView"]]
        q = array("f", body[v.get("byteOffset", 0) + a.get("byteOffset", 0):][:4 * parts * a["count"]])
        return [tuple(q[k:k + parts]) for k in range(0, len(q), parts)]
    found = {}
    def walk(i, parent):
        node = doc["nodes"][i]
        m = node.get("matrix")
        if not m:
            x, y, z, w = node.get("rotation", (0, 0, 0, 1)); t, k = node.get("translation", (0, 0, 0)), node.get("scale", (1, 1, 1))
            m = [k[0] * (1 - 2 * (y * y + z * z)), k[0] * 2 * (x * y + z * w), k[0] * 2 * (x * z - y * w), 0, k[1] * 2 * (x * y - z * w), k[1] * (1 - 2 * (x * x + z * z)), k[1] * 2 * (y * z + x * w), 0,
                 k[2] * 2 * (x * z + y * w), k[2] * 2 * (y * z - x * w), k[2] * (1 - 2 * (x * x + y * y)), 0, *t, 1]
        m = m_mul(parent, m)
        if "mesh" in node:
            found[node["name"]] = [(uv, m_at(m, p)) for q in doc["meshes"][node["mesh"]]["primitives"] for uv, p in zip(read(q["attributes"]["TEXCOORD_0"], 2), read(q["attributes"]["POSITION"], 3))]
        for c in node.get("children", ()): walk(c, m)
    for i in doc["scenes"][0]["nodes"]: walk(i, [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])
    return found


def tidy(points, faces, slots):
    """Cut quads that fold over themselves into triangles and leave out faces without area."""
    def area(a, b, c): return cross(sub(points[b], points[a]), sub(points[c], points[a]))
    out, kinds = [], []
    for f, k in zip(faces, slots):
        if len(f) == 4:
            pairs = [((f[0], f[1], f[2]), (f[0], f[2], f[3])), ((f[1], f[2], f[3]), (f[1], f[3], f[0]))]
            flatness = [dot(unit(area(*a)), unit(area(*b))) if min(length(area(*a)), length(area(*b))) > 1e-9 else -1 for a, b in pairs]
            if min(flatness) > .5: out.append(f); kinds.append(k); continue
            for q in pairs[0 if flatness[0] >= flatness[1] else 1]:
                if length(area(*q)) > 1e-10: out.append(q); kinds.append(k)
        elif len(f) > 3 or length(area(*f)) > 1e-10: out.append(f); kinds.append(k)
    return out, kinds


def add_mesh(s, name, points, faces, uvs, materials, slots=None, colors=None, smooth=True):
    """Points keep their order, so that point i is vertex i + 1. uvs and colors are given for each point."""
    faces, slots = tidy(points, faces, slots or [0] * len(faces))
    ident = str(uuid.uuid5(uuid.NAMESPACE_URL, f"MoonlitDuel/{name}"))
    add_ = {"op": "mesh.add", "id": ident, "meshID": str(uuid.uuid5(uuid.NAMESPACE_URL, f"MoonlitDuel/{name}/mesh")), "name": name,
            "positions": b64("d", (v for p in points for v in p)), "counts": b64("I", map(len, faces)), "indices": b64("I", (i for f in faces for i in f)),
            "uvs": b64("f", (v for f in faces for i in f for v in uvs[i])), "materials": b64("I", slots)}
    if colors and any(c != colors[0] for c in colors): add_["colors"] = b64("f", (x for f in faces for i in f for x in (*colors[i], 1.0)[:4]))
    commands = [add_]
    if smooth: commands.append({"op": "mesh.edit", "id": ident, "operation": "shadeSmooth", "target": "all"})
    s.tool("automation_run", request=json.dumps({"version": 1, "label": name, "commands": commands}, separators=(",", ":")))
    for slot, m in enumerate([materials] if isinstance(materials, str) else materials): s.tool("material_assign", object=name, material=m, slot=slot)
    return name


JOINTS = 29


def marker_project(temp, extra=None):
    """The two figures and, for each, one small tetrahedron on every bone, which shows exactly how that bone moves the skin."""
    s = Scene("Duel Markers")
    s.tool("scene_new", template="empty", name="Markers")
    cast(s, "medium")
    s.material("Marker", (1, 1, 1))
    corner = ((0, 0, 0), (1, 0, 0), (0, 1, 0), (0, 0, 1))
    for who, w in WHO.items():
        pts, faces, uvs = [], [], []
        for j in range(JOINTS):
            b = len(pts)
            pts += [add((w["at"][0], 1, 0), c) for c in corner]
            uvs += [(j, k) for k in range(4)]
            faces += [(b, b + 2, b + 1), (b, b + 1, b + 3), (b, b + 3, b + 2), (b + 1, b + 2, b + 3)]
        add_mesh(s, f"Marker {who}", pts, faces, uvs, "Marker", smooth=False)
        s.tool("rig_bind_automatic_weights", object=f"Marker {who}", skeleton=w["name"] + " Rig")
    if extra: extra(s)
    package = Path(temp) / "markers.macpoly"
    replies = s._run(s.calls + [("scene_save", {"path": str(package)})], 900, "check")
    def change(scene, files):
        for who in WHO: weigh(scene, f"Marker {who}", [[(j, 1.0)] for j in range(JOINTS) for _ in range(4)])
        duel_clip(package, scene, files)
    patch(package, change)
    return package, [r for r in replies if isinstance(r, dict) and "skeleton" in r and "clips" in r]


def bone_moves(package, clip, frame, temp):
    """{who: [matrix for each joint]} from the rest pose to this frame, in world space."""
    seen, out = posed_points(package, clip, frame, temp), {}
    for who, w in WHO.items():
        if f"Marker {who}" not in seen: continue
        at = {}
        for uv, p in seen[f"Marker {who}"]: at[(round(uv[0]), round(uv[1]) % 4 if uv[1] >= 0 else 0)] = p
        base, moves = (w["at"][0], 1, 0), []
        for j in range(JOINTS):
            o = at[(j, 0)]
            x, y, z = (sub(at[(j, k)], o) for k in (1, 2, 3))
            m = [*x, 0, *y, 0, *z, 0, 0, 0, 0, 1]
            m[12:15] = sub(o, m_dir(m, base))
            moves.append(m)
        out[who] = moves
    return out


def read_mesh(package, name):
    """(points, faces, material slot of each face, weights) of a saved object."""
    import subprocess, core
    from base64 import b64decode
    scene = json.loads((Path(package) / "scene.json").read_text())
    o = objects(scene)[name]
    ask = json.dumps({"version": 1, "label": "Read", "commands": [{"op": "mesh.read", "id": o["id"], "include": ["materials"]}]})
    done = subprocess.run([core.BINARY, "automate", str(package), "--request", "-", "--json"], input=ask, capture_output=True, text=True)
    if done.returncode: raise RuntimeError(done.stdout[-500:] + done.stderr[-500:])
    reply = json.loads(done.stdout)
    def find(x):
        if isinstance(x, dict):
            if "positions" in x and "counts" in x: return x
            x = list(x.values())
        if isinstance(x, list):
            for y in x:
                hit = find(y)
                if hit: return hit
    m = find(reply)
    def nums(code, key):
        v = m[key]
        return list(array(code, b64decode(v))) if isinstance(v, str) else list(v)
    p, counts, idx, slots = nums("d", "positions"), nums("I", "counts"), nums("I", "indices"), nums("I", "materials")
    points, faces, k = [tuple(p[i:i + 3]) for i in range(0, len(p), 3)], [], 0
    for c in counts: faces.append(tuple(idx[k:k + c])); k += c
    held = o.get("skinBinding", {}).get("vertexWeights", {})
    weights = [[(j, q) for j, q in zip(w["jointIndices"], w["weights"]) if q > 0] for w in (held[str(i + 1)] for i in range(len(points)))] if held else None
    return points, faces, slots, weights


# ---- The duel as one clip -------------------------------------------------------
RECOIL, GUARD, STRIKE = 36, 54, 16
LOOP = RECOIL + GUARD + STRIKE  # frames until the blades meet again


def duel_clip(package, scene, files):
    """Frame 0 is the clash. The blades spring apart, both stand on guard, wind up and strike again."""
    clips = {}
    for i in scene["resources"]["clipIDs"]:
        c = json.loads((package / f"clips/{i}.json").read_text())
        clips[c["name"]] = c
    step = 27720000 // FPS
    def sample(keys, frame):
        n = len(keys) - 1
        frame = clamp(frame, 0, n)
        i = min(int(frame), n - 1)
        a, b, k = keys[i]["value"], keys[i + 1]["value"], frame - i
        if not isinstance(a, list): return lerp(a, b, k)
        if len(a) == 4:
            if sum(x * y for x, y in zip(a, b)) < 0: b = [-x for x in b]
            q = [lerp(x, y, k) for x, y in zip(a, b)]
            d = sqrt(sum(x * x for x in q))
            return [x / d for x in q]
        return [lerp(x, y, k) for x, y in zip(a, b)]
    # Her free hand rests on the hip in the clash: the forearm turns inward around the elbow, and lets go in the recoil.
    turned = {j["id"]: (.17457, 0, -.18336, .96742) for f in (package / "skeletons").glob("*.json") for g in [json.loads(f.read_text())] if g["name"] == WHO["Blue"]["name"] + " Rig" for j in g["joints"] if j["name"] == "Forearm.L"}
    def rest_hand(c, f, v):
        k = max(1 - smoothstep(0, 16, f), smoothstep(LOOP - 12, LOOP, f))
        if c.get("targetJointID") not in turned or c["property"] != "jointRotation" or k <= 0: return v
        x, y, z, w = turned[c["targetJointID"]]
        x, y, z, w = x * k, y * k, z * k, 1 + (w - 1) * k
        d = sqrt(x * x + y * y + z * z + w * w)
        x, y, z, w = x / d, y / d, z / d, w / d
        a, b, e, g = v
        return [g * x + a * w + b * z - e * y, g * y - a * z + b * w + e * x, g * z + a * y - b * x + e * w, g * w - a * x - b * y - e * z]
    made = dict(next(iter(clips.values())))
    made.update(id=str(uuid.uuid5(uuid.NAMESPACE_URL, "MoonlitDuel/clip")), name="Moonlit Duel", startFrame=0, endFrame=LOOP - 1, terminalFrame=LOOP, loop=True, channels=[])
    for who, w in WHO.items():
        strike, hit = clips[f"{w['name']} {w['clash'][0]}"], w["clash"][1]
        guard = clips[f"{w['name']} {w['guard']}"]
        same = lambda c: json.dumps({k: v for k, v in c.items() if k not in ("id", "keys")}, sort_keys=True)
        calm = {same(c): c["keys"] for c in guard["channels"]}
        for c in strike["channels"]:
            rest, keys, wait = calm.get(same(c)), [], LOOP - RECOIL - hit
            for f in range(LOOP + 1):
                if RECOIL < f < LOOP - hit and f % 9: continue
                if f <= RECOIL and f % 2: continue
                if f <= RECOIL:
                    t = f / RECOIL
                    v = sample(c["keys"], hit * (1 - smoothstep(0, 1, t)))
                elif f >= LOOP - hit: v = sample(c["keys"], f - (LOOP - hit))
                else: v = sample(rest, (f - RECOIL) / wait * (len(rest) - 1)) if rest else c["keys"][0]["value"]
                v = rest_hand(c, f, v)
                keys.append({"id": str(uuid.uuid5(uuid.NAMESPACE_URL, f"{who}/{c['id']}/{f}")), "interpolation": "linear", "tick": str(f * step), "value": [round(x, 5) for x in v] if isinstance(v, list) else v})
            made["channels"].append({**c, "keys": keys})
    files[f"clips/{made['id']}.json"] = json.dumps(made, sort_keys=True, separators=(",", ":")).encode()
    scene["resources"]["clipIDs"] = [made["id"]]
    scene["activeClipID"] = made["id"]


# ---- Shapes that know their bones -------------------------------------------------
def spline(points, n):
    """n + 1 points on a smooth curve through the given ones."""
    p = [points[0], *points, points[-1]]
    out = []
    for i in range(n + 1):
        t = i / n * (len(points) - 1)
        k = min(int(t), len(points) - 2)
        t -= k
        a, b, c, d = p[k:k + 4]
        out.append(tuple(.5 * (2 * b[j] + (c[j] - a[j]) * t + (2 * a[j] - 5 * b[j] + 4 * c[j] - d[j]) * t * t + (3 * b[j] - a[j] - 3 * c[j] + d[j]) * t ** 3) for j in range(len(b))))
    return out


class Wear:
    """A garment: points in the clash pose with bone weights, uvs, colors and material slots."""
    def __init__(self):
        self.p, self.w, self.uv, self.c, self.f, self.s = [], [], [], [], [], []

    def point(self, p, w, uv=(0, 0), c=(1, 1, 1)):
        self.p.append(tuple(p)); self.w.append(w); self.uv.append(uv); self.c.append(c)
        return len(self.p) - 1

    def sheet(self, rows, weight, slot=0, around=False, flip=False, color=None, uv=None):
        """rows of points. weight(i, j) gives bone shares, color(i, j) a tint, uv(i, j) a place in the pattern."""
        n, ids = len(rows[0]), []
        for i, row in enumerate(rows):
            ids.append([self.point(p, weight(i, j), uv(i, j) if uv else (j / 8, i / 8), color(i, j) if color else (1, 1, 1)) for j, p in enumerate(row)])
        for i in range(len(rows) - 1):
            for j in range(n if around else n - 1):
                k = (j + 1) % n
                q = (ids[i][j], ids[i][k], ids[i + 1][k], ids[i + 1][j])
                self.f.append(q[::-1] if flip else q)
                self.s.append(slot(i, j) if callable(slot) else slot)
        return ids

    def solid(self, rows, weight, thick, slots=(0, 1), color=None, uv=None, flip=False):
        """A cloth panel with two faces and closed edges. thick may be a function of (i, j)."""
        a, b = [], []
        m, n = len(rows), len(rows[0])
        for i in range(m):
            for j in range(n):
                du = sub(rows[i][min(n - 1, j + 1)], rows[i][max(0, j - 1)])
                dv = sub(rows[min(m - 1, i + 1)][j], rows[max(0, i - 1)][j])
                nn = unit(cross(du, dv))
                h = (thick(i, j) if callable(thick) else thick) / 2
                a.append(add(rows[i][j], mul(nn, h))); b.append(sub(rows[i][j], mul(nn, h)))
        cut = lambda q: [q[i * n:(i + 1) * n] for i in range(m)]
        front = self.sheet(cut(a), weight, slots[0], flip=flip, color=color, uv=uv)
        back = self.sheet(cut(b), weight, slots[1], flip=not flip, color=color, uv=uv)
        edge = [(i, 0) for i in range(m)] + [(m - 1, j) for j in range(1, n)] + [(i, n - 1) for i in range(m - 2, -1, -1)] + [(0, j) for j in range(n - 2, 0, -1)]
        for (i, j), (k, l) in zip(edge, edge[1:] + edge[:1]):
            q = (front[i][j], front[k][l], back[k][l], back[i][j])
            self.f.append(q[::-1] if flip else q); self.s.append(slots[2] if len(slots) > 2 else (slots[0] if not callable(slots[0]) else 0))

    def tube(self, path, radius, weight, sides=6, slot=0, color=None, squash=None):
        """A strand along a path. radius(t), and squash(t) flattens it across its own second axis."""
        u, rows, n = None, [], len(path) - 1
        for i, p in enumerate(path):
            d = unit(sub(path[min(n, i + 1)], path[max(0, i - 1)]))
            u = frame(d)[0] if u is None else unit(sub(u, mul(d, dot(u, d))))
            v, r = cross(d, u), radius(i / n)
            k = squash(i / n) if squash else 1
            rows.append([add(p, add(mul(u, r * cos(tau * q / sides)), mul(v, r * k * sin(tau * q / sides)))) for q in range(sides)])
        ids = self.sheet(rows, lambda i, j: weight(i / n) if callable(weight) else weight, slot, True, color=(lambda i, j: color(i / n)) if color else None, uv=lambda i, j: (j / sides, i / n))
        self.f.append(tuple(ids[0][::-1])); self.f.append(tuple(ids[-1])); self.s += [slot, slot]


class Figure:
    def __init__(self, who, package, bones, moves, rest):
        self.who, self.w, self.bones, self.m = who, WHO[who], bones, moves
        self.n = {b: i for i, b in enumerate(bones)}
        self.local = read_mesh(package, self.w["name"])
        a = self.w["turn"] * pi / 180
        self.turn = lambda p: (p[0] * cos(a) + p[2] * sin(a), p[1], -p[0] * sin(a) + p[2] * cos(a))
        self.rest = [add(self.w["at"], self.turn(p)) for p in self.local[0]]
        self.weights = self.local[3]
        self.elbow, self.wrist = ({k: rest[self.n[f'{b}.{k}']] for k in 'LR'} for b in ('Forearm', 'Hand'))
        self.stand = [self.pose(p, w) for p, w in zip(self.rest, self.weights)]
        self.joint = {b: m_at(moves[i], rest[i]) for b, i in self.n.items()}
        self.forward, self.right = self.turn((0, 0, 1)), self.turn((-1, 0, 0))
        self.torso = sorted({i for f, k in zip(self.local[1], self.local[2]) if k in (2, 7) for i in f})

    def blend(self, w):
        total = sum(k for _, k in w)
        return [sum(self.m[j][i] * k for j, k in w) / total for i in range(16)]

    def pose(self, p, w): return m_at(self.blend(w), p)
    def b(self, *pairs): return [(self.n[k], v) for k, v in pairs if v > 1e-4]

    def world(self, x, y, z):
        """A place at rest: x to the figure's left, y up, z ahead."""
        return add(self.w["at"], self.turn((x, y, z)))

    def near(self, p, count=5, among=None):
        """Bone shares of the skin around a place at rest."""
        best = sorted((dot(sub(self.rest[i], p), sub(self.rest[i], p)), i) for i in (among or self.torso))[:count]
        out = {}
        for d, i in best:
            for j, k in self.weights[i]: out[j] = out.get(j, 0) + k / (sqrt(d) + .008)
        return list(out.items())

    def chest(self, x, y, front=True):
        """How far the body reaches ahead (or behind) at a height, seen from the front."""
        hits = []
        for i in self.torso:
            q = self.local[0][i]
            if (q[2] > 0) != front: continue
            d = hypot(q[0] - x, q[1] - y)
            if d < .055: hits.append((d, q[2]))
        if not hits: return .05 if front else -.05
        total = sum(1 / (d + .006) for d, _ in hits)
        return sum(z / (d + .006) for d, z in hits) / total

    def onto(self, p, lift, reach=.030):
        """Lay a place at rest (in the figure's own axes) on the clothed body, lift above it."""
        for _ in range(3):
            near = sorted((dot(sub(q, p), sub(q, p)), q, n) for q, n in self.shell)[:8]
            ws = [exp(-d / reach ** 2) + 1e-9 for d, *_ in near]
            total = sum(ws)
            c = tuple(sum(w * q[k] for w, (_, q, _n) in zip(ws, near)) / total for k in range(3))
            n = unit(tuple(sum(w * m[k] for w, (_, _q, m) in zip(ws, near)) for k in range(3)))
            p = add(p, mul(n, lift - dot(sub(p, c), n)))
        return p

    def save(self, s, name, g, materials, smooth=True, weave=24):
        """Take the garment out of the clash pose and give it to the scene. Its weights are written into the project afterwards."""
        rest = [m_at(m_inv(self.blend(w)), p) for p, w in zip(g.p, g.w)]
        add_mesh(s, name, rest, g.f, [(u * weave, v * weave) for u, v in g.uv], materials, g.s, g.c, smooth)
        s.tool("rig_bind_automatic_weights", object=name, skeleton=self.w["name"] + " Rig")
        LATER[name] = g.w
        return name

    def pin(self, s, name, g, materials, bone, smooth=True):
        """Things that ride on one bone keep the place they have in the clash."""
        add_mesh(s, name, g.p, g.f, g.uv, materials, g.s, g.c, smooth)
        s.tool("object_attach_to_bone", action="attach", object=name, bone=bone, character=self.w["name"] + " Rig", clip="Moonlit Duel", frame=0)
        return name


LATER = {}


def ribbon(g, path, side, width, weight, thick=.004, slots=(0, 0), color=None, across=4):
    """A band of cloth along a path. side(i) is the direction across it."""
    n, rows = len(path) - 1, []
    for i, p in enumerate(path):
        d = unit(sub(path[min(n, i + 1)], path[max(0, i - 1)]))
        a = side(i / n) if callable(side) else side
        a = unit(sub(a, mul(d, dot(a, d))))
        w = width(i / n) if callable(width) else width
        rows.append([add(p, mul(a, w * (k / across - .5))) for k in range(across + 1)])
    g.solid(rows, lambda i, j: weight(i / n) if callable(weight) else weight, thick, slots, color=(lambda i, j: color(i / n, j / across)) if color else None, uv=lambda i, j: (j / across, i / n))


def bell(x, w): return exp(-(x / w) ** 2)


def pipe(s):
    """The section of soft pipe folds: round on top, pinched between. From -.5 to .5."""
    return abs(sin(pi * s)) ** .7 - .5


def pull(s):
    """The section of cloth under tension: narrow ridges with flat cloth between. From -.2 to .8."""
    return (1 - abs(sin(pi * s))) ** 1.7 - .2


def swell(s):
    """The section of soft, full cloth: wide round folds with shallow valleys. From -.45 to .55."""
    return (.5 + .5 * cos(tau * s)) ** 1.25 - .45


def curve(keys):
    """A smooth line through (place, value) pairs."""
    def at(x):
        if x <= keys[0][0]: return keys[0][1]
        for (a, p), (b, q) in zip(keys, keys[1:]):
            if x <= b: return lerp(p, q, smoothstep(a, b, x) * .5 + .5 * (x - a) / (b - a))
        return keys[-1][1]
    return at


class Head:
    """A head in the figure's own axes at rest. man: 1 broad and hard, 0 fine and soft."""
    Z0 = -.010
    ROWS = [1.440, 1.468, 1.490, 1.503, 1.510, 1.516, 1.524, 1.532, 1.541, 1.549, 1.555, 1.560, 1.5645, 1.5685, 1.5725, 1.577, 1.584, 1.591, 1.5965, 1.601, 1.606, 1.612, 1.620, 1.629, 1.638, 1.6445, 1.6495, 1.6545, 1.6595, 1.665, 1.671, 1.678, 1.687, 1.700, 1.715, 1.735, 1.752, 1.768]
    front = staticmethod(curve([(1.44, .052), (1.47, .056), (1.490, .060), (1.503, .068), (1.510, .090), (1.518, .103), (1.532, .108), (1.549, .101), (1.556, .104), (1.575, .106), (1.595, .104), (1.62, .104), (1.645, .103), (1.67, .110), (1.70, .110), (1.73, .103), (1.76, .088), (1.79, .058), (1.815, .02)]))
    wide = staticmethod(curve([(1.44, .062), (1.48, .057), (1.503, .062), (1.516, .080), (1.53, .087), (1.55, .092), (1.58, .096), (1.61, .099), (1.64, .102), (1.67, .104), (1.70, .105), (1.73, .102), (1.76, .092), (1.79, .067), (1.815, .02)]))
    back = staticmethod(curve([(1.44, .088), (1.50, .070), (1.55, .072), (1.60, .105), (1.65, .133), (1.70, .141), (1.75, .130), (1.79, .098), (1.815, .03)]))

    def __init__(self, man):
        self.man = man

    def skull(self, a, y):
        """The bare form without features: a = 0 ahead, a quarter turn to the figure's left."""
        c, s, m = cos(a), sin(a), self.man
        f, w, b = self.front(y), self.wide(y), self.back(y)
        low = smoothstep(1.62, 1.53, y) * smoothstep(1.49, 1.515, y)
        w *= 1 + low * lerp(-.11, .02, m)
        k = lerp(lerp(.88, .98, smoothstep(1.640, 1.600, y)), 1, smoothstep(1.50, 1.47, y))  # rounder below the eyes
        x = w * abs(s) ** k * (1 if s >= 0 else -1)
        z = self.Z0 + (f - self.Z0 if c > 0 else b + self.Z0) * abs(c) ** k * (1 if c >= 0 else -1)
        rise = bell(y - 1.512, .030) * smoothstep(.45, 1.75, abs(a if a <= pi else a - tau)) * .042  # the jaw climbs to the ear
        return (x, y + rise, z)

    def point(self, a, y):
        a = (a + pi) % tau - pi
        x, h, z = self.skull(a, y)
        m, X, d, o = self.man, abs(x), 0, 0
        if abs(a) < 1.9:
            # Nose: bridge, tip and wings.
            t = clamp((1.660 - y) / (1.660 - 1.611))
            high = lerp(.004, .035, t ** lerp(1.25, .92, m)) + lerp(0, .0035, m) * bell(y - 1.637, .008)
            high *= smoothstep(1.668, 1.655, y) * smoothstep(1.5965, 1.6055, y)
            half = lerp(.0065, lerp(.0105, .0130, m), t)
            d += high * exp(-abs(X / half) ** 2.2)
            d += .0085 * bell(X - lerp(.0135, .016, m), .0058) * bell(y - 1.6055, .0065)
            # Sockets, eyeballs, brows.
            d -= lerp(.009, .012, m) * bell(X - .035, .017) * bell(y - 1.657, .012)
            d += .0085 * bell(X - .036, .0125) * bell(y - 1.6515, .0075)
            d += lerp(.002, .0065, m) * bell(X - .036, .024) * bell(y - 1.674, .0075) + .002 * m * bell(X, .012) * bell(y - 1.672, .008)
            # Lips.
            full, bow = lerp(1.25, .85, m), 1 - .25 * bell(X, .004)
            lip = smoothstep(.029, .016, X)
            d += .0072 * full * bell(y - 1.5745 - .0015 * (X / .02) ** 2, .0044) * lip * bow + .0078 * full * bell(y - 1.5620, .0054) * smoothstep(.026, .010, X)
            d -= .0040 * bell(y - 1.5685, .0021) * smoothstep(.030, .024, X) + .0035 * bell(X - .028, .005) * bell(y - 1.5675, .007)
            d -= .0016 * bell(X, .004) * bell(y - 1.585, .007)
            # Chin, cheeks.
            d += lerp(.004, .008, m) * bell(X, lerp(.013, .020, m)) * bell(y - 1.531, .012)
            d -= .0018 * bell(X - .034, .015) * bell(y - 1.590 + .35 * (X - .034), .018)
            o += lerp(.0035, .0045, m) * bell(X - .064, .028) * bell(y - 1.626, .021)
            o -= lerp(.0008, .0028, m) * bell(X - .070, .028) * bell(y - 1.585, .026)
            o -= .004 * bell(X - .092, .020) * bell(y - 1.690, .022)
        n = unit((x / .10, 0, (z - self.Z0) / .115))
        return (x + n[0] * o, h, z + d + n[2] * o)

    def angles(self):
        """Dense over the eyes, nose and mouth, wider at the sides."""
        half = [0, .040, .085, .130, .178, .228, .280, .335, .395, .460, .530, .605, .690, .785, .890, 1.01, 1.14, 1.28, 1.43, 1.60, 1.80, 2.05, 2.35, 2.72]
        return [-a for a in half[:0:-1]] + half + [pi]


SPAN, LOW, HIGH = 2.15, 1.440, 1.775


def face_picture(s, name, man, tone, seed):
    """Paint of a face: skin with warm and cool places, eye, lid, lashes, brow, lips and the first fine hairs."""
    W, H = 576, 400
    rng = random.Random(seed)
    head = Head(man)
    strokes = [[] for _ in range(H)]
    def stroke(a, y, da, dy, wide, dark, curl=0):
        pts = [(a + da * t + curl * t * t, y + dy * t, wide * (1 - .75 * t)) for t in (0, .2, .4, .6, .8, 1)]
        px = [((q + SPAN) / (2 * SPAN) * W, (HIGH - v) / (HIGH - LOW) * H, w) for q, v, w in pts]
        for p, q in zip(px, px[1:]):
            for j in range(max(0, int(min(p[1], q[1]) - 2)), min(H, int(max(p[1], q[1]) + 3))): strokes[j].append((p, q, dark))
    side = lambda X, y: asin_(clamp(X / head.wide(y), 0, .999)) if X < head.wide(y) else 1.6
    for k in (1, -1):
        for i in range(80):  # brow: hairs that rise and sweep outward
            t = i / 79
            X = lerp(.013, .064, t)
            y = lerp(1.6695, 1.6825, smoothstep(0, .62, t)) - .0065 * smoothstep(.62, 1, t) + rng.uniform(-.0016, .0016) - .0015 * man
            stroke(k * side(X, y), y - .0015, k * rng.uniform(.045, .075), .0055 * (1 - 1.3 * t), lerp(1.5, 1.0, t) * lerp(.8, 1.25, man), .85)
        for i in range(230):  # hairline, thinning out over the forehead and temple
            a = rng.uniform(0, SPAN)
            y = hairline(a) + rng.uniform(-.013, .002)
            stroke(k * a, y, k * (.10 + .10 * smoothstep(.5, 1.3, a)), .020 * (1 - .6 * smoothstep(1.0, 1.5, a)), rng.uniform(.5, 1.0), rng.uniform(.35, .85))
    lips = (.36, .135, .115) if man > .5 else (.44, .115, .110)
    def pixel(i, j):
        a, y = lerp(-SPAN, SPAN, (i + .5) / W), lerp(HIGH, LOW, (j + .5) / H)
        x, h, z = head.skull(a, y)
        X, front = abs(x), smoothstep(1.55, 1.2, abs(a))
        c = tone
        red = .50 * bell(X - .058, .030) * bell(y - 1.612, .026) + .50 * bell(X, .016) * bell(y - 1.612, .014) + .7 * bell(abs(a) - 1.62, .22) * bell(y - 1.635, .03) + .25 * bell(X, .02) * bell(y - 1.533, .012)
        c = mix(c, (tone[0] * 1.02, tone[1] * .66, tone[2] * .60), clamp(red) * .8 * (1 if front or abs(a) > 1.3 else 0))
        c = mix(c, (tone[0] * 1.02, tone[1] * 1.03, tone[2] * .92), .5 * smoothstep(1.69, 1.73, y))
        beard = man * smoothstep(1.603, 1.585, y) * smoothstep(1.505, 1.520, y) * smoothstep(1.62, 1.35, abs(a)) * (1 - bell(X, .030) * bell(y - 1.5685, .011))
        c = mix(c, (tone[0] * .60, tone[1] * .66, tone[2] * .76), .52 * beard)
        c = mul(c, 1 + .07 * fbm(a * 9, y * 90, 0, 3, seed))
        c = mul(c, 1 - .30 * bell(X - .034, .020) * bell(y - 1.6625, .0055) - .16 * bell(X - .036, .020) * bell(y - 1.6415, .004) - .28 * bell(X, .012) * bell(y - 1.5945, .0035) - .20 * bell(X, .020) * bell(y - 1.5515, .0035))
        c = mul(c, 1 - .32 * man * bell(X - .0065, .0018) * bell(y - 1.670, .0075))  # frown
        c = mul(c, 1 - .09 * man * bell(X - .034 - .5 * (1.592 - y), .0050) * smoothstep(1.568, 1.587, y) * smoothstep(1.613, 1.597, y))
        if front:
            c = mix(c, (.030, .010, .008), .9 * smoothstep(1.3, .6, hypot((X - .0085) / .0052, (y - 1.5985) / .0024)))
            top, low = 1.5785 - .0022 * smoothstep(.006, .0, X) - .0085 * (X / .027) ** 2, 1.5555 + .0105 * (X / .027) ** 2
            if X < .027: c = mix(c, lips, .80 * smoothstep(low - .001, low + .0015, y) * smoothstep(top + .0010, top - .0010, y))
            c = mix(c, (.055, .014, .012), .9 * bell(y - 1.5685 + .0012 * man * (X / .02) ** 2, .0011) * smoothstep(.029, .025, X))
            # Eye: an almond, half closed in concentration.
            e = (X - .0365) / .0170
            if abs(e) < 1.25:
                up = 1.6515 + (.0052 if man > .5 else .0064) * (1 - abs(e) ** 2.3) + .0016 * e
                dn = 1.6515 - .0040 * (1 - abs(e) ** 2.0) + .0016 * e
                if abs(e) < 1 and dn < y < up:
                    white = mul((.62, .60, .56), .55 + .45 * smoothstep(up, up - .0035, y))
                    r = hypot(X - .0350, y - 1.6520)
                    iris = mix((.085, .036, .014), (.018, .008, .004), smoothstep(.0035, .0056, r)) if r > .0024 else (.004, .003, .003)
                    c = mix(iris, white, smoothstep(.0053, .0060, r))
                    if hypot(X - .0368, y - 1.6540) < .0010: c = (.95, .95, .92)
                lash = bell(y - up - .0004, .0011) * smoothstep(1.22, 1.0, abs(e)) if abs(e) < 1 else bell(y - 1.6515 - .0016 * e - .0006 * (abs(e) - 1) * 4, .0010) * smoothstep(1.25, 1.05, abs(e)) * (e > 0)
                c = mix(c, (.010, .006, .006), .96 * lash)
                c = mix(c, (.10, .045, .035), .55 * bell(y - dn + .0003, .0008) * (abs(e) < 1))
                c = mix(c, mul(tone, .45), .65 * bell(y - up - .0042, .0010) * smoothstep(1.05, .8, abs(e)))
        x_, y_ = i + .5, j + .5
        for (ax, ay, aw), (bx, by, bw), dark in strokes[j]:
            dx, dy = bx - ax, by - ay
            t = clamp(((x_ - ax) * dx + (y_ - ay) * dy) / (dx * dx + dy * dy + 1e-9))
            q, w = hypot(x_ - ax - dx * t, y_ - ay - dy * t), lerp(aw, bw, t)
            if q < w: c = mix(c, (.012, .009, .009), dark * smoothstep(w, w * .3, q))
        return c
    picture(s, name, W, H, pixel)


from math import asin as asin_


def hairline(a):
    """Height of the first hairs around the head: forehead, corner, sideburn, over the ear, down to the nape."""
    return curve([(0, 1.748), (.42, 1.752), (.80, 1.738), (1.05, 1.700), (1.22, 1.650), (1.36, 1.645), (1.47, 1.674), (1.62, 1.672), (1.78, 1.640), (1.95, 1.604), (2.25, 1.586), (pi, 1.575)])(abs((a + pi) % tau - pi))


def shape_head(s, fig, look):
    """Face, ears, lashes and hair that belongs to one head. Everything rides on the head bone."""
    shape, g = Head(look["man"]), Wear()
    H = fig.n["Head"]
    k_ = fig.w["height"] / 1.8
    to = lambda p: m_at(fig.m[H], fig.world(p[0], p[1] * k_, p[2]))
    w = [(H, 1.0)]
    angles, rows = shape.angles(), Head.ROWS
    ids = [[g.point(to(shape.point(a, y)), w, ((a + SPAN) / (2 * SPAN), (HIGH - y) / (HIGH - LOW))) for a in angles] for y in rows]
    M = len(angles)
    for i in range(len(rows) - 1):
        for j in range(M):
            k = j + 1
            a = angles[j]
            if k == M: continue
            if rows[i] > hairline(a) + .003 and rows[i] > hairline(angles[k]) + .003: continue  # under the hair
            if rows[i] > 1.60 and min(abs(a), abs(angles[k])) > 1.98 and rows[i] > hairline(a) + .004: continue
            back = abs(a) > 2.1 or abs(angles[k]) > 2.1
            g.f.append((ids[i][j], ids[i][k], ids[i + 1][k], ids[i + 1][j])); g.s.append(1 if back else 0)
    # Ears: rim, groove, inner ridge and hollow.
    for k in (1, -1):
        c = (k * (shape.wide(1.630) + .001), 1.630, -.014)
        size = lerp(.90, 1.04, look["man"])
        rings = []
        for r, lift in ((.80, -.004), (1.03, .006), (1.0, .0145), (.84, .0150), (.74, .0095), (.58, .0125), (.42, .0040), (.16, -.001)):
            ring = []
            for q in range(14):
                a = tau * q / 14
                up, ahead = .033 * r * cos(a) * size - (.004 if r < .6 else 0), .0205 * r * sin(a) * size * (1 - .30 * smoothstep(0, -1, cos(a)))
                ahead += .22 * up  # leans back
                out = lift + (.010 * (1 - sin(a)) * .9 if r > .5 else .006 * (1 - sin(a))) - .009 * smoothstep(-.6, -1, cos(a)) * (r > .7)
                ring.append(to((c[0] + k * out, c[1] + up, c[2] + ahead - (.004 if r > .5 else -.002))))
            rings.append(ring)
        g.sheet(rings, lambda i, j: w, 1, True, flip=k < 0)
    # Upper lashes stand off the lid and show in profile.
    for k in (1, -1):
        base, tip = [], []
        for i in range(8):
            e = lerp(-.80, 1.12, i / 7)
            X, y = .0365 + .0170 * e, 1.6515 + (.0052 if look["man"] > .5 else .0064) * (1 - min(1, abs(e)) ** 2.3) + .0016 * e
            p = shape.point(k * asin_(clamp(X / shape.wide(y), 0, .999) ** (1 / .88)), y)
            long = lerp(.0060, .0045, look["man"]) * (.75 + .5 * i / 7)
            base.append(to(add(p, (0, .0005, .0004)))); tip.append(to(add(p, (k * long * .35 * max(0, e), long * .30, long))))
        g.sheet([base, tip], lambda i, j: w, 2, flip=k < 0)
    fig.pin(s, look["head"], g, [look["head"] + " Skin", look["head"] + " Neck", "Hair"], "Head")


def hair_cap(s, fig, look):
    """Hair combed back over the skull in many small locks, gathered at the tie."""
    shape, g = Head(.6), Wear()
    H = fig.n["Head"]
    to = lambda p: m_at(fig.m[H], fig.world(p[0], p[1] * fig.w["height"] / 1.8, p[2]))
    w, M, N = [(H, 1.0)], 84, 7
    rng = random.Random(4)
    tie = (0, 1.783, -.118)
    ragged = [rng.uniform(-.006, .001) - (.007 if j % 2 else 0) * rng.uniform(.4, 1.3) for j in range(M)]
    rows = []
    for i in range(N + 1):
        t = (i / N) ** 1.15
        row = []
        for j in range(M):
            a = tau * j / M
            y0 = hairline(a) + ragged[j]
            b = (a + pi) % tau - pi
            start = shape.skull(a, y0)
            # Follow the skull toward the tie: the path is pushed out until it lies on the head.
            p = mix(start, tie, t)
            c = (0, 1.690, -.018)
            d = unit(sub(p, c))
            q = c
            r = 1 / sqrt((d[0] / .1075) ** 2 + (d[1] / (.133 if d[1] > 0 else .150)) ** 2 + (d[2] / (.127 if d[2] > 0 else .136)) ** 2)
            ball_ = add(c, mul(d, r + .0085))
            q = mix(add(start, mul(unit((start[0], 0, start[2] + .01)), .0005)), ball_, smoothstep(0, .34, t))
            q = mix(q, add(tie, mul(unit(sub(p, tie)) if t < .999 else (0, 0, 0), .020)), smoothstep(.72, 1, t))
            if q[1] < 1.80:  # never below the skin
                b2 = atan2(q[0], q[2] - Head.Z0)
                sk = shape.skull(b2, q[1])
                have, need = hypot(q[0], q[2] - Head.Z0), hypot(sk[0], sk[2] - Head.Z0) + lerp(.0022, .0085, smoothstep(0, .30, t))
                if have < need: q = (q[0] * need / have, q[1], Head.Z0 + (q[2] - Head.Z0) * need / have)
            groove = (.0040 * (j % 2 - .5) + .0060 * noise(j * .37, 0, 0, 5)) * smoothstep(0, .2, t) * smoothstep(1.05, .8, t)
            row.append(to(add(q, mul(d, groove))))
        rows.append(row)
    g.sheet(rows, lambda i, j: w, 0, True, uv=lambda i, j: (j / 28, i / N))
    fig.pin(s, look["cap"], g, ["Combed Hair"], "Head")


def loose_hairs(g, fig, look, rng):
    """Fine hairs at the temples, the ears and the neck that the tie does not hold."""
    H, back = fig.n["Head"], mul(fig.forward, -1)
    shape = Head(look["man"])
    for a, y, long, down, fat in look["wisps"]:
        for k in range(3):
            aa, yy = a + rng.uniform(-.09, .09), y + rng.uniform(-.006, .006)
            p = shape.skull(aa, yy)
            q = m_at(fig.m[H], fig.world(p[0] * 1.02, p[1] * fig.w["height"] / 1.8, p[2] * 1.02))
            out = m_dir(fig.m[H], fig.turn(unit((p[0], 0, p[2]))))
            path, L, ph = [], long * rng.uniform(.7, 1.15), rng.uniform(0, 3)
            for i in range(6):
                t = i / 5
                path.append(q)
                d = add(mul(out, .55 * (1 - t) ** 2), add(mul(back, .25 + 1.3 * t), (0, -down * (1 - .8 * t) + .35 * sin(4.5 * t + ph) * t, 0)))
                q = add(q, mul(unit(d), L / 5))
            g.tube(path, lambda t: fat * (1 - .08 * t), [(H, 1.0)], 3, 0)


def shape_hand(s, fig, name, side, wrist, center, axis, grip=True):
    """A modelled hand. Gripping: the fingers close around the handle that runs along axis through center."""
    g, k = Wear(), 1 if side == "R" else -1
    w = [(fig.n[f"Hand.{side}"], 1.0)]
    e3 = axis
    e1 = sub(center, wrist)
    reach = dot(e1, e3)
    e1 = unit(sub(e1, mul(e3, reach)))
    e2 = mul(cross(e3, e1), k)  # the way the palm faces
    at = lambda a, b, c: add(center, add(add(mul(e1, a), mul(e2, b)), mul(e3, c)))
    skin, warm = (1, 1, 1), (1.0, .80, .74)
    def finger(path, r0, r1, sides=8):
        path = spline(path, 11)
        n = len(path) - 1
        def fat(t):
            joints = .07 * bell(t - .36, .05) + .05 * bell(t - .68, .05)
            return lerp(r0, r1, t) * (1 + joints) * (1 if t < .93 else .72 if t < .999 else .30)
        g.tube(path, fat, w, sides, 0)
    palm = []
    if grip:
        R = .0275  # handle and half a finger
        spread = [.0335, .0125, -.0085, -.0285]
        for i, c in enumerate(spread):
            long = (0, .003, .001, -.004)[i]
            r = (.0098, .0102, .0098, .0086)[i]
            lag = -.10 * reach  # the hand lies a little aslant on the handle
            finger([at(-.004, -R - .004, c * .92), at(R * .82 + long, -R * .78, c), at(R + .006 + long, R * .10, c + lag * .02), at(R * .62, R * .92, c - .001), at(-R * .22, R * 1.10, c - .003), at(-R * .80, R * .72, c - .004)], r, r * .82)
        finger([at(-.052, -.004, .012), at(-.034, .006, .034), at(-.022, .024, .044), at(.000, .0345, .043), at(.0175, .0330, .036)], .0125, .0088)
        ends = [(-.22, None, .0165, .0150), (0, wrist, .0245, .0215), (.35, None, .034, .0180), (.7, None, .043, .0165), (1, at(.006, -R - .002, .002), .0425, .0120), (1.12, at(.020, -R + .001, .002), .036, .0075)]
        a0, a1 = wrist, ends[4][1]
        for t, p, tall, thick in ends:
            if p is None: p = add(mix(a0, a1, t), mul(e2, -.005 * sin(pi * max(0, t))))
            up = unit(sub(e3, mul(unit(sub(a1, a0)), dot(e3, unit(sub(a1, a0))))))
            nrm = mul(cross(up, unit(sub(a1, a0))), k)
            palm.append([add(p, add(mul(up, tall * cos(tau * j / 12)), mul(nrm, thick * sin(tau * j / 12) * (1.25 if sin(tau * j / 12) > 0 and .2 < t < .8 else 1)))) for j in range(12)])
        # Pad of the thumb.
        g.tube(spline([add(wrist, mul(e3, .012)), at(-.052, -.002, .016), at(-.030, .010, .034)], 5), lambda t: .018 - .006 * t, w, 8, 0)
        k = -k  # the rings of the palm run the other way around
    else:
        # At rest on the hip: the palm lies on the sash, the fingers follow its curve forward, the thumb hooks in behind.
        on = lambda deg, drop, out: fig.waist(deg * pi / 180, drop, out)
        knuckles = []
        for i, drop in enumerate((.086, .070, .0535, .038)):
            r, L = (.0096, .0100, .0096, .0084)[i], (.94, 1.0, .95, .80)[i]
            a = 73 + 2.2 * i
            path = [mix(on(a, drop, .040), wrist, .25), on(a, drop, .045), on(a - 9 * L, drop - .008 * L, .050), on(a - 15.5 * L, drop - .029 * L, .043), on(a - 18 * L, drop - .049 * L, .027)]
            knuckles.append(path[1])
            finger(path, r, r * .80)
        finger([mix(wrist, knuckles[0], .15), mix(wrist, on(76, .092, .030), .6), on(78, .076, .022), on(77, .056, .010)], .0115, .0086)
        base = tuple(sum(q[n] for q in knuckles) / 4 for n in range(3))
        up, arm = sub(knuckles[0], knuckles[3]), unit(sub(wrist, fig.joint[f"Forearm.{side}"]))
        # The palm grows out of the forearm: its first ring takes the very points of the arm's ring at the wrist.
        a_, b_ = frame(arm)
        palm.append([add(wrist, add(mul(a_, .0238 * cos(tau * j / 10)), mul(b_, .0238 * sin(tau * j / 10)))) for j in range(10)])
        for t, tall, thick in ((.12, .0244, .0228), (.40, .0295, .0184), (.7, .0350, .0155), (1, .0345, .0118), (1.10, .030, .0070)):
            p = mix(add(wrist, mul(arm, .010)), add(mix(wrist, base, t), mul(fig.turn((1, 0, 0)), .006 * sin(pi * min(t, 1)))), smoothstep(.05, .40, t))
            ahead = unit(mix(arm, unit(sub(base, wrist)), smoothstep(.05, .55, t)))
            u = unit(sub(up, mul(ahead, dot(up, ahead))))
            v = cross(ahead, u)
            at0 = atan2(dot(a_, v), dot(a_, u))
            palm.append([add(p, add(mul(u, tall * cos(at0 + tau * j / 10)), mul(v, thick * sin(at0 + tau * j / 10)))) for j in range(10)])
        k = 1  # these rings run the other way around
    ids = g.sheet(palm, lambda i, j: w, 0, True, flip=k < 0)
    g.f.append(tuple(ids[-1] if k > 0 else ids[-1][::-1])); g.s.append(0)
    fig.pin(s, name, g, [fig.w["name"] + " Skin"], f"Hand.{side}")


def lerp_point(a, b, t): return add(a, mul(sub(b, a), t))


def body(s, fig):
    """The ready body gives way to modelled parts. What stays skinned as the fighter itself: both forearms inside the sleeves."""
    pts, faces, slots, weights = fig.local
    m = Mesh(); m.points, m.faces = list(pts), faces
    normal = [(0, 0, 0)] * len(pts)
    for f in faces:
        n = m.normal(f)
        for i in f: normal[i] = add(normal[i], n)
    shirt = {i for f, k in zip(faces, slots) if k in (2, 7) for i in f}
    skin = {i for f, k in zip(faces, slots) if k == 0 for i in f}
    limb = {fig.n[f'{b}.{k}'] for b in ('Upper Arm', 'Forearm') for k in 'LR'}
    held = [sum(v for j, v in w if j in limb) / max(1e-6, sum(v for _, v in w)) for w in weights]
    fig.shell = [(add(pts[i], mul(unit(normal[i]), lerp(0, -.012, smoothstep(.10, .55, held[i])))), unit(normal[i])) for i in sorted(shirt | {i for i in skin if 1.40 < pts[i][1] < 1.56 and abs(pts[i][0]) < .16})]
    g = Wear()
    for k in "LR":
        E, H = fig.joint[f"Forearm.{k}"], fig.joint[f"Hand.{k}"]
        rows, d = [], unit(sub(H, E))
        u, v = frame(d)
        for t, r in ((.10, .040), (.35, .041), (.62, .034), (.85, .0265), (1.0, .0238), (1.05, .0215)):
            rows.append([add(lerp_point(E, H, t), add(mul(u, r * cos(tau * j / 10)), mul(v, r * sin(tau * j / 10)))) for j in range(10)])
        g.sheet(rows, lambda i, j: fig.b((f"Forearm.{k}", (1, 1, 1, .75, .35, .2)[i]), (f"Hand.{k}", (0, 0, 0, .25, .65, .8)[i])), 0, True)
    rest = [m_at(m_inv(fig.blend(w)), p) for p, w in zip(g.p, g.w)]
    a = -fig.w["turn"] * pi / 180
    points = [(lambda q: (q[0] * cos(a) + q[2] * sin(a), q[1], -q[0] * sin(a) + q[2] * cos(a)))(sub(p, fig.w["at"])) for p in rest]
    name = fig.w["name"]
    s.tool("automation_run", request=json.dumps({"version": 1, "label": name, "commands": [
        {"op": "mesh.replace", "id": fig.ident, "positions": b64("d", (v for p in points for v in p)), "counts": b64("I", map(len, g.f)), "indices": b64("I", (i for f in g.f for i in f)),
         "uvs": b64("f", (v for f in g.f for i in f for v in g.uv[i])), "materials": b64("I", [0] * len(g.f))},
        {"op": "mesh.edit", "id": fig.ident, "operation": "shadeSmooth", "target": "all"}]}))
    s.tool("rig_bind_automatic_weights", object=name, skeleton=name + " Rig")
    LATER[name] = g.w


def jacket(g, fig, look):
    """The crossed jacket: loose over the chest, drawn in by the sash, with folds from the armpits and gathers at the waist."""
    N, M = 21, 38
    rows, share = [], []
    for i in range(N + 1):
        v = i / N
        row = []
        for j in range(M):
            a = tau * j / M
            sa, ca = sin(a), cos(a)
            if v < .70:
                t = v / .70
                y = lerp(1.015, 1.370, t)
                p = (lerp(.125, .176, t) * sa, y, -.012 + lerp(.105, .112, t) * ca)
            else:
                t = (v - .70) / .30
                p = add(mix((.176 * sa, 1.370, -.012 + .112 * ca), (.070 * sa, 1.500 - .050 * max(0, ca), -.022 + .064 * ca), t), (0, .055 * sin(pi * t) * abs(sa), 0))
            y, x, front = p[1], p[0], 1 if ca > 0 else -1
            blouse = smoothstep(1.035, 1.115, y) * smoothstep(1.44, 1.26, y)
            gather = smoothstep(1.27, 1.10, y) * smoothstep(1.03, 1.08, y)
            lift = .010 + .034 * blouse
            lift += .022 * gather * pull(a * 17 / tau + .35 * sin(3 * a) + 1.2 * (y - 1.1))
            across = y * 5.0 + x * front * 9.0 * look["cross"] + .30 * sin(7 * x + 9 * y)
            lift += .022 * pull(across) * smoothstep(1.10, 1.20, y) * smoothstep(1.46, 1.38, y) * (.45 + .55 * abs(sa))
            for q in (1, -1):  # folds that run together under the arm
                dx, dy = abs(x) - .165, y - 1.345
                near = hypot(dx, dy)
                if x * q > 0: lift += .020 * pull(atan2(dy, -dx) * 1.9 + .4) * exp(-(near / .10) ** 2) * smoothstep(.02, .08, near)
            lift -= .020 * smoothstep(.150, .176, abs(x)) * smoothstep(1.31, 1.35, y) * smoothstep(1.43, 1.39, y)  # sinks into the sleeve
            row.append(fig.onto(p, lift, .034))
        rows.append(row)
    ws = [[fig.near(fig.world(*q)) for q in r] for r in rows]
    g.sheet([[fig.pose(fig.world(*q), w) for q, w in zip(r, wr)] for r, wr in zip(rows, ws)], lambda i, j: ws[i][j], 0, True, uv=lambda i, j: (j * 3 / M, i * 1.5 / N))


def robe(s, fig, look):
    """Jacket, three layers of collar, wide hanging sleeves with their inner side, and the wrapped sash with a knot."""
    g, back = Wear(), mul(fig.forward, -1)
    jacket(g, fig, look)
    shell = fig.shell
    y0 = fig.w["height"] / 1.8
    for lift, width, slot, inward in ((.014, .036, 4, .036), (.026, .040, 2, .020), (.040, .056, 1, 0)):
        for k in (1, -1):
            ends = [(0, 1.512, -.090), (.047, 1.508, -.072), (.078, 1.494, -.030), (.080, 1.470, .015), (.058, 1.425, .060), (.022, 1.33, .11), (-.022, 1.22, .11), (-.056, 1.14, .10), (-.076, 1.070, .09)]
            path = spline([(k * (x - inward * smoothstep(1.50, 1.44, y)), y, z) for x, y, z in ends], 16)
            high = lambda q: lift * (.55 + .45 * smoothstep(1.50, 1.40, q[1])) + .012 * smoothstep(1.40, 1.25, q[1]) * smoothstep(1.06, 1.15, q[1])
            path = [fig.onto(q, high(q)) for q in path]
            n = len(path) - 1
            rows, share = [], []
            for i, p in enumerate(path):
                d = unit(sub(path[min(n, i + 1)], path[max(0, i - 1)]))
                q = fig.onto(p, high(p) + .02)
                a = mul(unit(cross(d, sub(q, p))), k)
                over = .006 if k == 1 else 0
                rows.append([fig.onto(add(p, mul(a, width * (c / 3 - .5))), high(p) + over - (.012 if c in (0, 3) else 0)) for c in range(4)])
                share.append([fig.near(fig.world(*q)) for q in rows[-1]])
            posed = [[fig.pose(fig.world(*q), w) for q, w in zip(r, ws)] for r, ws in zip(rows, share)]
            g.sheet(posed, lambda i, j: share[i][j], slot, flip=k < 0, uv=lambda i, j: (j / 4, i / 1.6))
    # Sleeves: gathered at the shoulder, creased at the elbow, a deep pocket of cloth that hangs from the forearm.
    stops = [0, .04, .09, .15, .21, .27, .325, .375, .42, .46, .50, .54, .58, .625, .68, .74, .80, .86, .92, .975, 1.0]
    m = 22
    for side in ("L", "R"):
        A, E, H = (fig.joint[f"{b}.{side}"] for b in ("Upper Arm", "Forearm", "Hand"))
        S = fig.joint[f"Shoulder.{side}"]
        line = spline([mix(A, S, .50), mix(A, E, .08), mix(A, E, .55), E, mix(E, H, .40), mix(E, H, .74)], 60)
        path = [lerp_point(line[min(59, int(t * 60))], line[min(60, int(t * 60) + 1)], t * 60 - min(59, int(t * 60))) for t in stops]
        n, rows, ph = len(path) - 1, [], 0 if side == "L" else 2.2
        sagdir = unit(add((0, -1, 0), mul(back, look["trail"] * (.75 if side == "R" else .6))))
        for i, p in enumerate(path):
            t = stops[i]
            d = unit(sub(path[min(n, i + 1)], path[max(0, i - 1)]))
            u = unit(sub(sagdir, mul(d, dot(sagdir, d))))
            v = cross(d, u)
            r0 = lerp(.094, .078, smoothstep(.05, .40, t)) * lerp(.62, 1, smoothstep(0, .11, t))
            sag = look["sleeve"] * smoothstep(.28, .92, t) ** 1.1
            row = []
            for j in range(m):
                a = tau * j / m
                c = max(0, cos(a))
                fold = .022 * bell(t - .50, .17) * swell(t * 7 + .50 * cos(a + ph) + .2 * sin(2 * a)) * (1.15 - .5 * c)
                fold += .017 * smoothstep(.40, .05, t) * smoothstep(0, .06, t) * swell(a * 4 / tau + 1.1 * t + ph) + .014 * bell(t - .24, .12) * swell(t * 6 + .6 * sin(a + ph))
                fold += .016 * smoothstep(.55, .75, t) * (1 - c) * swell(t * 6 + .7 * sin(a))
                q = add(p, add(mul(u, (r0 + fold) * cos(a) + sag * c ** 1.25), mul(v, (r0 + fold) * sin(a) * (1 - .55 * c * smoothstep(.4, .9, t)))))
                hang = c * smoothstep(.45, .80, t)  # pipes that fall from the forearm to the lower edge
                q = add(q, mul(v, .048 * hang * (pipe(t * 6.0 + ph) * (1 if sin(a) >= 0 else -.35) + .25 * sin(9 * t))))
                q = add(q, mul(d, (-.045 * c ** 2 + .014 * sin(3 * a + ph)) * smoothstep(.8, 1, t)))
                row.append(add(q, mul(back, .045 * sin(8 * t + 2 * c) * c * t)))
            rows.append(row)
        def share(i, j):
            t = stops[i]
            e, sh = smoothstep(.42, .62, t), 1 - smoothstep(0, .16, t)
            return fig.b((f"Shoulder.{side}", .6 * sh), (f"Upper Arm.{side}", (1 - e) * (1 - .6 * sh)), (f"Forearm.{side}", e))
        g.sheet(rows, share, lambda i, j: 1 if i == n - 1 else 0, True, uv=lambda i, j: (j * 2 / m, stops[i] * 1.4))
        inside, picks = [], [n, n - 1, n - 2, n - 4, n - 7]
        for q_, i in enumerate(picks):
            c = tuple(sum(q[k] for q in rows[i]) / m for k in range(3))
            inside.append([mix(q, c, (0, .09, .19, .27, .36)[q_]) for q in rows[i]])
        g.sheet(inside, lambda i, j: share(picks[i], j), 2, True)
    # Sash, wrapped three times, and its knot.
    y0 = 1.035 * fig.w["height"] / 1.8
    ring = []
    for j in range(24):
        a = tau * j / 24
        reach = max((dot((fig.local[0][i][0], fig.local[0][i][2]) + (0,), (sin(a), cos(a), 0)) for i in fig.torso if abs(fig.local[0][i][1] - y0) < .07), default=.14)
        ring.append((sin(a) * (reach + .036), cos(a) * (reach + .036)))
    R = len(ring)
    for k in range(3): ring = [mul(add(add((*ring[j - 1], 0), mul((*ring[j], 0), 2)), (*ring[(j + 1) % R], 0)), .25)[:2] for j in range(R)]
    prof = [(-.072, -.010), (-.066, .008), (-.046, .009), (-.030, .002), (-.026, .011), (-.004, .012), (.010, .003), (.014, .013), (.034, .012), (.046, .002), (.050, .011), (.066, .010), (.074, -.010)]
    rows = [[(x * (1 + o / .15), y0 + y + .012 * sin(tau * j / R + .6) + .004 * sin(tau * j / R * 5 + y * 90), z * (1 + o / .15)) for j, (x, z) in enumerate(ring)] for y, o in prof]
    hips = lambda i, j: fig.b(("Hips", .55), ("Spine", .45))
    g.sheet([[fig.pose(fig.world(*q), hips(0, 0)) for q in r] for r in rows], hips, lambda i, j: 1 if 3 <= i <= 6 else 3, True, uv=lambda i, j: (j / 2, i / 4))
    fig.waist = lambda a, drop=0.0, out=0.0: fig.pose(fig.world(*(lambda q: (q[0] * (1 + out / .15), y0 + drop, q[1] * (1 + out / .15)))(tuple(lerp(ring[int(a / tau * R) % R][k], ring[(int(a / tau * R) + 1) % R][k], a / tau * R % 1) for k in (0, 1)))), fig.b(("Hips", .55), ("Spine", .45)))
    fig.save(s, look["robe"], g, look["cloth"], weave=1)


def hakama(s, fig, look):
    """Wide trousers in sharp knife pleats that fan out from the sash. They hang from the front knee and stream behind."""
    g, back = Wear(), mul(fig.forward, -1)
    up = unit(sub(fig.joint["Spine"], fig.joint["Hips"]))
    stops = [0, .06, .14, .23, .32, .41, .50, .58, .66, .75, .84, .92, .982, 1.0]
    PLEATS = 9
    steps = [0, .30, .62, .86, .94]  # a long flat side, then the cloth turns under
    height = [-.5, -.12, .27, .5, -.38]
    around = [((q + f) / PLEATS, h) for q in range(PLEATS) for f, h in zip(steps, height)]
    m = len(around)
    for side, k in (("L", 1), ("R", -1)):
        H, K, A = (fig.joint[f"{b}.{side}"] for b in ("Thigh", "Shin", "Foot"))
        rest_side = mul(fig.right, -k)
        top = add(add(fig.joint["Hips"], mul(up, .115)), mul(rest_side, .052))
        end = add(A, mul(unit(sub(A, K)), .010))
        fall = (K[0], end[1], K[2])  # straight below the knee
        low = lambda t: lerp_point(lerp_point(K, end, t), lerp_point(K, fall, t), .45)
        line = spline([top, add(mix(H, fig.joint["Hips"], .25), mul(up, .02)), mix(H, K, .35), mix(H, K, .75), K, low(.5), low(1)], 48)
        path = [lerp_point(line[min(47, int(t * 48))], line[min(48, int(t * 48) + 1)], t * 48 - min(47, int(t * 48))) for t in stops]
        n, rows = len(path) - 1, []
        for i, p in enumerate(path):
            t = stops[i]
            d = unit(sub(path[min(n, i + 1)], path[max(0, i - 1)]))
            d = unit(add(d, (0, -.9 * smoothstep(.45, 1, t), 0)))
            u = unit(sub(back, mul(d, dot(back, d))))  # behind the leg
            v = cross(d, u)
            r = lerp(.112, .152, t ** .75) + look["wide"] * smoothstep(.2, 1, t)
            stream = look["stream"] * smoothstep(.30, 1, t) ** 1.3
            depth = lerp(.008, .058, smoothstep(.0, .85, t))
            row = []
            for j, (at_, h) in enumerate(around):
                a = tau * at_
                b = (1 + cos(a)) / 2
                sway = .10 * sin(2.2 * t + 3 * a + k) * t  # pleats open unevenly in the wind
                q_ = int(at_ * PLEATS)
                deep = depth * (1 + .45 * sin(q_ * 2.4 + k)) * (.75 + .45 * b)
                rr = r + deep * h + .014 * sin(2 * a + 6 * t + k) * t
                a += sway * .6
                q = add(p, add(mul(u, rr * cos(a) + stream * b ** 1.5), mul(v, rr * sin(a) * .94)))
                q = add(q, mul(d, .022 * sin(q_ * 1.9 + k) * smoothstep(.8, 1, t) - .10 * stream * b))
                q = (q[0], q[1] + stream * .42 * b ** 2 * smoothstep(.5, 1, t), q[2] + .03 * sin(6 * t + a) * b * t)
                row.append((q[0], max(q[1], .035), q[2]))
            rows.append(row)
        def share(i, j):
            t = stops[i]
            h, kn = 1 - smoothstep(.02, .30, t), smoothstep(.54, .82, t)
            return fig.b(("Hips", h), (f"Thigh.{side}", (1 - h) * (1 - kn)), (f"Shin.{side}", (1 - h) * kn))
        g.sheet(rows, share, lambda i, j: 1 if i >= n - 1 else 0, True, uv=lambda i, j: (around[j][0] * 18, stops[i] * 14))
        inside = [[mix(q, tuple(sum(z[c] for z in rows[i]) / m for c in range(3)), x) for q in rows[i][::2]] for i, x in ((n, 0), (n - 2, .06), (n - 4, .10))]
        g.sheet(inside, lambda i, j: share(n - 2 * i, j), 2, True)
    # Two ties of the trousers cross over the front below the sash.
    for side, k in (("L", 1), ("R", -1)):
        x0 = k * .098
        def share(p):
            z = p[2]
            t = smoothstep(.085, .125, z)
            return fig.b((f"Foot.{side}", 1 - t), (f"Toes.{side}", t))
        def lay(rows, slot, around=True, flip=False):
            ws = [[share(q) for q in r] for r in rows]
            g.sheet([[fig.pose(fig.world(*q), w) for q, w in zip(r, wr)] for r, wr in zip(rows, ws)], lambda i, j: ws[i][j], slot, around, flip)
        def foot(z, wide, tall, y): return [(x0 + wide * cos(tau * j / 8) * (1 + .10 * k * cos(tau * j / 8) * (z > .08)), y + tall * sin(tau * j / 8), z) for j in range(8)]
        lay([foot(*q) for q in ((-.074, .004, .004, .050), (-.070, .024, .026, .050), (-.050, .034, .040, .058), (-.01, .038, .052, .068), (.05, .041, .040, .056), (.11, .045, .026, .044), (.16, .042, .021, .039), (.188, .030, .015, .034), (.198, .006, .004, .030))], 3)
        lay([[(x0 + r * cos(tau * j / 8), y, -.012 + r * 1.1 * sin(tau * j / 8)) for j in range(8)] for y, r in ((.07, .042), (.13, .039), (.22, .047))], 3, flip=True)
        sole = lambda r, y: [(x0 + r * cos(a) * (.040 + .010 * sin(a)), y, .062 + r * .142 * sin(a)) for a in (tau * j / 12 for j in range(12))]
        lay([sole(1.0, 0), sole(1.0, .017), sole(.05, .018)], 4, flip=True)
        for z in (.045, .105): lay([[(x0 + cos(a) * .047, .030 + sin(a) * (.062 if z < .1 else .046), z + d + .02 * sin(a)) for d in (-.008, .008)] for a in (pi * j / 6 for j in range(7))], 2, False, flip=True)
    fig.save(s, look["hakama"], g, look["trousers"], weave=1)


def tails(s, fig, look):
    """The long skirts of the coat, split behind and at both sides, thrown back by the charge."""
    g, back, side = Wear(), mul(fig.forward, -1), mul(fig.right, -1)
    for p, (a0, a1, long, lift, spread, phase) in enumerate(look["tails"]):
        n, m, rows = 15, 12, []
        for j in range(m + 1):
            u = [0, .020, .11, .21, .30, .40, .50, .60, .70, .79, .89, .980, 1][j]
            a = lerp(a0, a1, u) % tau
            q = fig.waist(a, -.03, look.get("off", .022))
            out = unit(add(mul(side, sin(a)), mul(fig.forward, cos(a))))
            col, reach = [q], long * (1 + .10 * sin(u * 5 + phase) + .02 * sin(u * 9 + phase)) / n
            for i in range(1, n + 1):
                t = i / n
                fly = smoothstep(.06, .75, t)
                d = add(mul((0, -1, 0), lerp(1.0, .15, fly)), add(mul(back, lerp(.10, 1.0, fly)), mul(out, lerp(look.get('flare', .55), spread, fly))))
                d = add(d, (0, lift * fly + .62 * sin(8.0 * t + phase + 1.7 * u) * smoothstep(.15, .8, t), 0))
                d = add(d, mul(fig.right, .55 * sin(6.2 * t + phase * 1.7 + 4 * u) * smoothstep(.2, 1, t)))
                q = add(q, mul(unit(d), reach * (1.05 if i < n else .16)))
                q = add(q, mul(out, .0045 * pipe(u * 3.5 + .5 * t + phase) * smoothstep(0, .4, t)))
                col.append(q)
            rows.append(col)
        grid = [[rows[j][i] for j in range(m + 1)] for i in range(n + 1)]
        hem = lambda i, j: 2 if i >= n - 1 or j == 0 or j == m - 1 else 0
        lining = lambda i, j: 2 if i >= n - 1 or j == 0 or j == m - 1 else 1
        share = lambda i, j: fig.b(("Hips", lerp(.55, 1, smoothstep(0, .2, i / n))), ("Spine", lerp(.45, 0, smoothstep(0, .2, i / n))))
        g.solid(grid, share, .008, (hem, lining, 2), uv=lambda i, j: (.9 * [0, .020, .11, .21, .30, .40, .50, .60, .70, .79, .89, .980, 1][j], 1 - i / n), flip=look.get("flip", False))
    fig.save(s, look["coat"], g, look["coats"], weave=1)


def streamers(s, fig, look):
    """Sash ends, scarf or headband ends: long narrow cloth that shows the wind."""
    back, side = mul(fig.forward, -1), mul(fig.right, -1)
    parts = {bone: Wear() for bone, *_ in look["streams"]}
    for bone, start, long, width, slot, lift, drift, waves, phase in look["streams"]:
        q = start(fig) if callable(start) else start
        g = parts[bone]
        path, n = [q], 20
        for i in range(1, n + 1):
            t = i / n
            d = add(mul(back, 1), add(mul(side, drift + .55 * sin(waves * t * 1.1 + phase * 1.3) * smoothstep(0, .3, t)), (0, lift + .75 * sin(waves * t + phase) * smoothstep(0, .25, t) - .35 * (1 - t), 0)))
            q = add(q, mul(unit(d), long / n))
            path.append(q)
        turn = lambda t: unit(add(mul(side, cos(2.6 * t + phase)), (0, sin(2.6 * t + phase) + .35, 0)))
        ribbon(g, path, turn, lambda t: width * (.55 + .45 * smoothstep(0, .18, t)) * (1 + .12 * sin(9 * t)), fig.b((bone, 1)), .005, (slot, slot), across=2)
    for bone, m in look.get("knots", ()): m(parts[bone], fig)
    for bone, g in parts.items():
        fig.pin(s, look["names"][bone], g, look["ribbons"], bone)
        s.modifier(look["names"][bone], "subdivide", levels=1)
        s.tool("modifier_shape", object=look["names"][bone], kind="waves", settings={"shape": "rows", "height": .016 if bone != "Head" else .007, "length": .55 if bone != "Head" else .3, "speed": 1.6, "angle": 0, "up": "y"})


def ball(g, at, size, weight, slot=0, turn=(0, 0, 0), sides=8):
    m = sphere(1, sides, sides // 2 + 2)
    base = len(g.p)
    for p in m.points: g.point(add(at, rotate((p[0] * size[0], p[1] * size[1], p[2] * size[2]), turn)), weight, (p[0], p[1]))
    for f in m.faces: g.f.append(tuple(base + i for i in f)); g.s.append(slot)


def hair(s, fig, look):
    """A high tail that streams behind, a tied root, and loose locks around the face."""
    g, back, side = Wear(), mul(fig.forward, -1), mul(fig.right, -1)
    rng = random.Random(look["seed"])
    H = fig.n["Head"]
    head = lambda x, y, z: m_at(fig.m[H], fig.world(x, y * fig.w["height"] / 1.8, z))
    w = [(H, 1.0)]
    out = lambda *v: m_dir(fig.m[H], fig.turn(v))
    root, axis = head(0, 1.782, -.112), unit(out(0, .22, -.97))
    tie = add(root, mul(axis, .026))
    g.tube([sub(root, mul(axis, .035)), root, tie, add(tie, mul(axis, .035))], lambda t: .038 - .008 * sin(pi * min(1, t * 1.4)), w, 14, 0)
    for k in range(3): g.tube([add(tie, add(mul(axis, .009 * (k - 1)), rotate_about((.0285, 0, 0), axis, tau * q / 10))) for q in range(11)], lambda t: .0062, w, 4, 1)
    top = add(tie, mul(axis, .035))
    for k in range(look["strands"]):
        a, r = rng.uniform(0, tau), .020 * sqrt(rng.random())
        off = rotate_about((r, 0, 0), axis, a)
        long, phase = look["tail"] * rng.uniform(.66, 1.05), look["phase"] + rng.uniform(-.16, .16)
        q, path, n = add(sub(top, mul(axis, .02)), off), [], 8
        spread = (rng.gauss(0, .05), rng.gauss(0, .06))
        for i in range(n + 1):
            t = i / n
            path.append(q)
            fly, wave = smoothstep(0, .25, t), smoothstep(.05, .35, t)
            d = add(mul(axis, 1 - fly), mul(add(mul(back, 1), add(mul(side, spread[0] + .30 * wave * sin(4.2 * t + phase)), (0, look["rise"] + spread[1] * (1 - .8 * t) + .62 * wave * sin(6.4 * t + phase) - .30 * (1 - t), 0))), fly))
            q = add(q, mul(unit(d), long / n))
        fat = rng.uniform(.013, .024)
        g.tube(path, lambda t: fat * (.75 + .5 * sin(pi * min(1, t * 1.5))) * (1 - .97 * smoothstep(.45, 1, t)) + .0016, w, 3, 2 if rng.random() < .3 else 0, None, lambda t: .7)
    loose_hairs(g, fig, look, rng)
    fig.pin(s, look["mane"], g, ["Hair", look["tie"], "Hair Shine"], "Head")
    s.modifier(look["mane"], "subdivide", levels=1)
    s.tool("modifier_shape", object=look["mane"], kind="waves", settings={"shape": "rows", "height": .007, "length": .5, "speed": 1.4, "angle": 0, "up": "y"})


def rotate_about(p, axis, a):
    """Turn a point that lies across the axis: its x runs along one side of the axis."""
    u, v = frame(axis)
    return mul(add(mul(u, cos(a)), mul(v, sin(a))), p[0])


def sword(length_=.80, wrap=0):
    """Along +Y from the middle of the right hand, edge toward +X. Slots: 0 steel, 1 polished edge, 2 fittings, 3 wrap, 4 ray skin."""
    m = Mesh()
    # Blade: ridge line, tempered edge, soft curve toward the back and a clean point.
    rows, n = [], 22
    y0 = .072
    for i in range(n + 1):
        t = i / n
        tip = clamp((t - .925) / .075)
        w = lerp(.0335, .0240, t)
        bend = -.026 * (1 - (2 * t - 1.0) ** 2) + .0
        x_edge, x_back = w * .52 + bend, -w * .48 + bend
        x_edge = lerp(x_edge, x_back + .0008, tip ** 1.7)
        h = lerp(.0040, .0029, t) * (1 - .92 * tip ** 1.4)
        ridge = lerp(x_back, x_edge, .30)
        temper = lerp(x_back, x_edge, .70 + .035 * sin(i * 1.7) + .02 * sin(i * 3.1))
        k = (x_edge - temper) / max(1e-6, x_edge - ridge)
        y = y0 + length_ * t
        rows.append([(x_edge, y, 0), (temper, y, h * k), (ridge, y, h), (x_back + .0004, y, h * .62), (x_back, y, 0), (x_back + .0004, y, -h * .62), (ridge, y, -h), (temper, y, -h * k)])
    for a, b in zip(rows, rows[1:]):
        for j in range(8):
            q = [a[j], a[(j + 1) % 8], b[(j + 1) % 8], b[j]]
            m.face([m.point(p) for p in q][::-1], 1 if j in (0, 7) else 0, False)
    m.face([m.point(p) for p in rows[-1]], 0)
    # Collar, guard with a rounded square outline, spacers.
    oval = lambda rx, rz, y, k=16, p=1.0: [(abs(cos(tau * i / k)) ** p * (1 if cos(tau * i / k) > 0 else -1) * rx, y, abs(sin(tau * i / k)) ** p * (1 if sin(tau * i / k) > 0 else -1) * rz) for i in range(k)]
    def stack(rings, slot):
        ids = m.grid(rings, True, slot, True, flip=True)
        m.face(ids[0], slot); m.face(ids[-1][::-1], slot)
    stack([oval(.0185, .0062, .070), oval(.0190, .0066, .073), oval(.0178, .0056, .098), oval(.0170, .0048, .100)], 2)
    stack([oval(.036, .034, .0600, 16, .72), oval(.0385, .0365, .0615, 16, .72), oval(.0390, .0370, .0635, 16, .72), oval(.0385, .0365, .0655, 16, .72), oval(.036, .034, .0670, 16, .72)], 2)
    stack([oval(.0225, .0155, .0670), oval(.0225, .0155, .0695)], 2)
    stack([oval(.0225, .0155, .0575), oval(.0225, .0155, .0600)], 2)
    # Handle with a slight waist, wrapped in crossing bands over ray skin.
    grip = lambda y: 1 - .10 * sin(pi * clamp((y + .215) / .27))
    lo, hi = -.205, .056
    ys = [lerp(lo, hi, i / 16) for i in range(17)]
    stack([oval(.0185 * grip(y), .0130 * grip(y), y, 16) for y in ys], 4)
    turns = 8
    for sgn in (1, -1):
        for start in (0, pi):
            path, rows = [], []
            steps = turns * 4
            for i in range(steps + 1):
                t = i / steps
                y, a = lerp(lo + .006, hi - .006, t), start + sgn * pi * turns * t
                e = .0018 + .0012 * (cos(a * 1.0 + (0 if sgn > 0 else pi)) > 0)
                c = (cos(a) * (.0185 * grip(y) + e), y, sin(a) * (.0130 * grip(y) + e))
                rows.append([(cos(a) * (.0185 * grip(y) + e * k), y + d, sin(a) * (.0130 * grip(y) + e * k)) for d, k in ((-.0052, .4), (-.0030, 1.2), (.0030, 1.2), (.0052, .4))])
            m.grid(rows, False, 3, True, flip=sgn < 0)
    stack([oval(.0212, .0157, y, 16) if k else oval(.018, .0125, y, 16) for y, k in ((-.226, 0), (-.223, 1), (-.206, 1), (-.203, 0))], 2)
    stack([oval(.0208, .0152, y, 16) for y in (.047, .049, .056, .058)], 2)
    return m


# ---- Painted sky -----------------------------------------------------------------
def png(path, w, h, pixel, alpha=False):
    """pixel(x, y) gives linear color, 0 to 1. Color is stored as sRGB."""
    curve = [int(255 * (12.92 * c if c <= .0031308 else 1.055 * c ** (1 / 2.4) - .055) + .5) for c in (i / 1023 for i in range(1024))]
    rows = []
    for y in range(h):
        row = bytearray([0])
        for x in range(w):
            c = pixel(x, y)
            for k in range(3): row.append(curve[max(0, min(1023, int(c[k] * 1023)))])
            if alpha: row.append(max(0, min(255, int(c[3] * 255))))
        rows.append(bytes(row))
    wide = 4 if alpha else 3
    best, above = [], bytes(1 + w * wide)
    for row in rows:
        tries = [row, b"\2" + bytes((a - b) & 255 for a, b in zip(row[1:], above[1:])), b"\1" + row[1:1 + wide] + bytes((a - b) & 255 for a, b in zip(row[1 + wide:], row[1:]))]
        best.append(min(tries, key=lambda q: sum(min(c, 256 - c) for c in q[1:])))
        above = row
    rows = best
    part = lambda k, d: struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))
    Path(path).write_bytes(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6 if alpha else 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(b"".join(rows), 9)) + part(b"IEND", b""))


MOON = unit((.012, .079, -1.0))


def sky_color(d):
    """Night from teal at the rim to deep blue-green above, warm around the moon."""
    y = d[1]
    low, mid, high = (.030, .165, .185), (.010, .078, .098), (.0025, .022, .036)
    c = mix(low, mid, smoothstep(-.02, .22, y)) if y < .22 else mix(mid, high, smoothstep(.22, .85, y))
    if y < 0: c = mix(low, (.010, .030, .034), smoothstep(0, -.5, y))
    q = acos(clamp(dot(d, MOON), -1, 1))
    glow = .62 * exp(-(q / .178) ** 2.6) + .050 * exp(-(q / .29) ** 2)
    return add(c, mul((1.0, .62, .20), glow))


def hdr(w=512, h=256):
    """A Radiance picture of the whole sky, packed row by row."""
    out = [b"#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n", f"-Y {h} +X {w}\n".encode()]
    from math import frexp
    for j in range(h):
        el = pi / 2 - pi * (j + .5) / h
        planes = [bytearray(), bytearray(), bytearray(), bytearray()]
        for i in range(w):
            az = tau * ((i + .5) / w - .5)
            d = (cos(el) * cos(az), sin(el), cos(el) * sin(az))
            c = sky_color(d)
            m, e = frexp(max(c))
            k = m * 256 / max(c)
            for q in range(3): planes[q].append(min(255, int(c[q] * k)))
            planes[3].append(e + 128)
        out.append(bytes((2, 2, w >> 8, w & 255)))
        for q in planes:
            i = 0
            while i < w:
                run = 1
                while i + run < w and run < 127 and q[i + run] == q[i]: run += 1
                if run >= 4: out.append(bytes((128 + run, q[i]))); i += run; continue
                k = i
                while k < w and k - i < 128 and not (k + 3 < w and q[k] == q[k + 1] == q[k + 2] == q[k + 3]): k += 1
                out.append(bytes((k - i,)) + bytes(q[i:k])); i = k
    return b"".join(out)


from kit import _hash


def picture(s, name, w, h, pixel, alpha=False):
    path = s._temp / f"{name}.png"
    png(path, w, h, pixel, alpha)
    s.tool("image_add", path=str(path), name=name)


def glowing(s, name, image, power=(1, 1, 1), blend=False, dull=False):
    """A painted surface that shines by itself and needs no light. `dull` ones do not mirror the moon either."""
    ident = str(uuid.uuid5(uuid.NAMESPACE_URL, "MoonlitDuel/material/" + name))
    s.tool("build_steps", label=name, steps=[
        {"op": "material.add", "materialID": ident, "name": name, "settings": {"baseColor": [0, 0, 0, 1], "roughness": 1, "emissive": list(power), "doubleSided": True, **({"alphaMode": "blend"} if blend else {}), **({"ior": 1.03} if dull else {})}},
        {"op": "material.texture", "materialID": ident, "channel": "emissive", "imageID": image},
        *([{"op": "material.texture", "materialID": ident, "channel": "baseColor", "imageID": image}] if blend else [])])


def card(s, name, material, center, u, v, nu=1, nv=1):
    """A flat painted card. u and v are half its sides."""
    pts, uvs, faces = [], [], []
    for j in range(nv + 1):
        for i in range(nu + 1):
            a, b = i / nu, j / nv
            pts.append(add(center, add(mul(u, 2 * a - 1), mul(v, 2 * b - 1)))); uvs.append((a, 1 - b))
    for j in range(nv):
        for i in range(nu):
            k = j * (nu + 1) + i
            faces.append((k, k + 1, k + nu + 2, k + nu + 1))
    add_mesh(s, name, pts, faces, uvs, material)


def heavens(s, eye):
    far = 300
    center = add(eye, mul(MOON, far))
    r = far * .176
    u, v = unit(cross(MOON, (0, 1, 0))), None
    v = cross(u, MOON)
    N = 448
    rng = random.Random(4)
    # Lava plains as (x, y, width, height, depth), right and down positive. An arrangement of our own.
    plains = [(-.50, -.18, .30, .46, 1.0), (-.36, -.50, .27, .20, .95), (-.10, -.56, .16, .10, .55), (.22, -.44, .20, .17, 1.0), (.36, -.12, .21, .17, 1.0), (.56, .12, .17, .19, .85), (.42, .30, .10, .10, .75), (.76, -.26, .10, .13, .95), (-.42, .30, .22, .16, .75), (-.66, .30, .09, .08, .9), (-.12, -.02, .13, .09, .5), (.05, -.78, .34, .05, .45)]
    rays = [(-.16, .66, .030, 1.15, 1.0, 17), (-.30, -.08, .024, .06, .22, 13), (-.58, -.16, .015, .22, .6, 11), (.47, .52, .016, .30, .45, 11), (.70, -.52, .014, .26, .5, 9), (-.62, -.52, .017, .10, .8, 7)]
    pits = []
    while len(pits) < 260:
        x, y = rng.uniform(-1, 1), rng.uniform(-1, 1)
        if x * x + y * y < .94: pits.append((x, y, .006 + .030 * rng.random() ** 4, rng.uniform(-.6, 1)))
    cells = {}
    for q in pits:
        for ci in range(int((q[0] - .08 + 1) * 10), int((q[0] + .08 + 1) * 10) + 1):
            for cj in range(int((q[1] - .08 + 1) * 10), int((q[1] + .08 + 1) * 10) + 1): cells.setdefault((ci, cj), []).append(q)
    def moon(i, j):
        x, y = 2 * (i + .5) / N - 1, 2 * (j + .5) / N - 1
        rr = hypot(x, y)
        z = sqrt(max(0, 1 - rr * rr))
        wx, wy = x + .17 * fbm(x * 3.4, y * 3.4, 0, 6, 41, .58), y + .17 * fbm(x * 3.4, y * 3.4, 7, 6, 42, .58)
        sea = 0
        for cx, cy, w, h, deep in plains:
            q = hypot((wx - cx) / w, (wy - cy) / h)
            if q < 1.3: sea = max(sea, deep * smoothstep(1.20, .72, q))
        fine = fbm(x * 13, y * 13, 0, 5, 23, .62)
        t = lerp(.90 + .20 * fine, .50 + .13 * fine + .20 * fbm(x * 4, y * 4, 3, 5, 9), sea)
        for cx, cy, size, long, power_, count in rays:
            dx, dy = x - cx, y - cy
            q = hypot(dx, dy)
            if q < long:
                a = atan2(dy, dx)
                beam = max(0, .10 + .7 * noise(cos(a) * count * .5, sin(a) * count * .5, 0, count) + .35 * noise(cos(a) * count * 1.6, sin(a) * count * 1.6, 3, count)) * (.7 + 1.0 * fbm(x * 11, y * 11, 0, 4, 6))
                t += power_ * .50 * max(0, beam) * (1 - q / long) ** 1.3 * smoothstep(size * .8, size * 2.2, q)
                t += power_ * (.34 * exp(-(q / size / 1.7) ** 2) - .26 * exp(-(q / size / .62) ** 2))
        for cx, cy, size, up in cells.get((int((x + 1) * 10), int((y + 1) * 10)), ()):
            q = hypot(x - cx, y - cy) / size
            if q < 2.6: t += up * .16 * exp(-(q / 1.25) ** 2) - .13 * exp(-(hypot(x - cx + .3 * size, y - cy + .2 * size) / size / .55) ** 2)
        t = round(t * (.66 + .34 * z ** .5) * 72) / 72
        warm = mix((1.0, .62, .20), (1.0, .83, .46), clamp(t * .95))
        warm = mix(warm, (1.0, .46, .10), .45 * smoothstep(-.1, 1, y))
        return (*mul(warm, clamp(t)), 1)
    # Stars as tiny bright cards, away from the moon.
    pts, uvs, faces = [], [], []
    while len(faces) < 100:
        d = unit((rng.uniform(-1, 1), rng.uniform(.10, 1), rng.uniform(-1, 1)))
        if acos(clamp(dot(d, MOON), -1, 1)) < .33: continue
        a, b = frame(d); q = add(eye, mul(d, 280)); k = .08 + .30 * rng.random() ** 5
        o = len(pts); pts += [add(q, mul(a, k)), add(q, mul(b, k)), sub(q, mul(a, k)), sub(q, mul(b, k))]; faces.append((o, o + 1, o + 2, o + 3))
        if not (d[2] < -.5 and abs(d[0]) < -.5 * d[2]): pts.pop(); faces[-1] = (o, o + 1, o + 2)  # three corners do outside the main view
    s.material("Starlight", (0, 0, 0), 1, emissive=[1.3, 1.6, 1.7], doubleSided=True)
    add_mesh(s, "Stars", pts, faces, [(0, 0)] * len(pts), "Starlight", smooth=False)
    bands = []
    # Cloud bands, torn at their edges and lit gold where they cross the moon.
    for n, (seed, thin) in enumerate(((3, 1.0), (8, .8), (15, 1.0))):
        W, Hh = 512, 128
        def cloud(i, j):
            x, y = i / W, 2 * (j + .5) / Hh - 1
            body = 1 - abs(y - .18 * noise(x * 5, seed, 0, seed)) ** 1.4 * (1.5 + .8 * noise(x * 7, 2, 0, seed))
            f = fbm(x * 9 + seed, y * 1.6 + 2.0 * noise(x * 6, y, 0, seed + 3) * .35, 0, 6, seed + 20, .56)
            a = smoothstep(.12, .85, body * .72 + .85 * f) * smoothstep(0, .22, x) * smoothstep(1, .78, x) * smoothstep(1, .75, abs(y))
            thick = clamp(a * 1.1 + .4 * f)
            rim = (1 - thick) ** 2.2
            top = smoothstep(.6, -.7, y)
            light = (1.0, .56, .17) if n < 2 else (.10, .34, .36)
            c = mix((.012, .070, .084), light, clamp(.03 + 1.1 * rim * (.35 + .65 * top)))
            return (*c, clamp(a * .92 * thin))
        bands.append([[cloud(i, j) for i in range(W)] for j in range(Hh)])
    clouds = ((1, -.07, .120, .24, .017), (2, .13, .196, .20, .013), (3, -.33, .205, .24, .018), (3, .36, .135, .24, .016), (3, -.40, .10, .28, .014), (2, .06, .040, .26, .013), (3, -.62, .25, .34, .03), (3, .70, .27, .36, .03))
    # Everything behind the mountains is one solid painting, so no see-through layers pile up.
    x0, x1, y0, y1, per = -.56, .56, -.12, .43, 1200
    PW, PH = round((x1 - x0) * per), round((y1 - y0) * per)
    mx, my, power = MOON[0] / -MOON[2], MOON[1] / -MOON[2], (1.45, 1.22, .92)
    def read(band, a, b):
        a, b = clamp(a) * 511, clamp(b) * 127
        i, j = min(int(a), 510), min(int(b), 126)
        return mix(mix(band[j][i], band[j][i + 1], a - i), mix(band[j + 1][i], band[j + 1][i + 1], a - i), b - j)
    def painting(i, j):
        x, y = lerp(x0, x1, (i + .5) / PW), lerp(y1, y0, (j + .5) / PH)
        if y < -.045: return tuple(k / z for k, z in zip((.030, .165, .185), power))  # behind the hills
        c = sky_color(unit((x, y, -1)))
        q = hypot(x - mx, y - my) / .176
        if q < 1.0:
            m = moon(((x - mx) / .176 + 1) / 2 * N - .5, ((my - y) / .176 + 1) / 2 * N - .5)
            c = mix(c, (m[0] * power[0], m[1] * power[1], m[2] * power[2]), smoothstep(1.0, .992, q))
        fade = smoothstep(x1, x1 - .08, abs(x))
        for n, (kind, cx, cy, w, h) in enumerate(clouds):
            a, b = (x - cx) / w * (1 if n % 2 else -1), (cy - y) / h
            if abs(a) < 1 and abs(b) < 1:
                p = read(bands[kind - 1], (a + 1) / 2, (b + 1) / 2)
                c = mix(c, p[:3], p[3] * fade)
        return tuple(k / z for k, z in zip(c, power))
    picture(s, "Moonrise Painting", PW, PH, painting)
    glowing(s, "Moonrise", "Moonrise Painting", power)
    card(s, "Moonrise Sky", "Moonrise", add(eye, (0, (y0 + y1) / 2 * 290, -290)), ((x1 - x0) / 2 * 290, 0, 0), (0, (y1 - y0) / 2 * 290, 0))
    side_sky(s, eye, lambda a, b: read(bands[2], a, b))
    # Mountain layers with valleys full of mist. They go all the way round: what the main camera sees is flat, the rest curves.
    layers = [(-235, 24, 3, .030, (.105, .215, .215), (.42, .36, .20)), (-190, 20, 9, .036, (.060, .145, .152), (.27, .30, .22)), (-145, 15, 14, .045, (.032, .092, .102), (.155, .235, .215)), (-100, 9.5, 21, .06, (.016, .054, .064), (.085, .175, .175)), (-62, 5.0, 33, .09, (.0075, .028, .036), (.045, .115, .122))]
    teal = [((.045, .150, .160), (.074, .200, .206)), ((.034, .112, .122), (.064, .176, .182)), ((.024, .080, .090), (.055, .150, .156)), layers[3][4:], layers[4][4:]]
    for n, (z, tall, seed, f, dark, mist) in enumerate(layers):
        picture(s, f"Mist {n + 1}", 8, 128, lambda i, j, a=dark, b=mist: mix(b, a, smoothstep(.10, .86, 1 - (j + .5) / 128)))
        glowing(s, f"Mountain Haze {n + 1}", f"Mist {n + 1}")
        def tone(i, j, dark=dark, mist=mist, side=teal[n]):
            t, b = 1 - (j + .5) / 128, smoothstep(.0, .8, i / 31)  # moonlit in the middle, plain night at the sides
            return add(SOFT, mix(mix(mist, side[1], b), mix(dark, side[0], b), smoothstep(.10, .86, t)))
        picture(s, f"Night Mist {n + 1}", 32, 128, tone)
        glowing(s, f"Night Haze {n + 1}", f"Night Mist {n + 1}", dull=True)
        far, base, K = -z, -tall * .9 - 2, 160
        reach = lambda q: (abs(q) * .24 + .76 * abs(q) ** 5) * (1 if q > 0 else -1)
        def crest(x, calm=0):
            gap = 1 - .52 * exp(-((x / far - .03) / .16) ** 2)  # a lower saddle in front of the moon
            wild = lerp(fbm(x * f * .62 + seed, seed * 1.3, 0, 3, seed, .42), fbm(x * f * .62 + seed, seed * 1.3, 0, 2, seed, .42), calm)
            return tall * (lerp(.42, .50, calm) + lerp(1.05, .85, calm) * wild + .10 * (1 - calm) * ridged(x * f * 2.6 + seed, 2.2, 0, 4, seed + 5, .5)) * gap - (.16 * tall if n > 2 else 0)
        middle = [x for x in (far * 1.7 * reach(2 * i / K - 1) for i in range(K + 1)) if abs(x) <= far * .41]
        lines = [([(x, crest(x), z, .1) for x in middle], 0)]
        for way in (1, -1):
            x0 = abs(middle[-1 if way > 0 else 0])
            behind = min(1.15 * far, 245)
            bow = [(x0, z), (x0 + .75 * far, z), (1.55 * far, .75 * z), (1.55 * far, 0), (1.55 * far, .6 * behind), (.9 * far, behind), (0, behind)]
            path, s_, last, turned = [(way * x0, crest(way * x0), z, 0)], x0, bow[0], atan2(x0, far)
            for i in range(1, 1201):
                t = i / 600
                a, b, e, d = bow[:4] if t <= 1 else bow[3:]
                t -= t > 1
                q = tuple((1 - t) ** 3 * a[k] + 3 * t * (1 - t) ** 2 * b[k] + 3 * t * t * (1 - t) * e[k] + t ** 3 * d[k] for k in (0, 1))
                s_ += hypot(q[0] - last[0], q[1] - last[1]); last = q
                az = atan2(q[0], -q[1])
                if az - turned < .017 and i < 1200: continue
                turned = az
                size = max(1, hypot(*q) / hypot(x0, far))
                near_ = smoothstep(x0, x0 + .30 * far, s_)
                y = crest(way * s_, near_) * size * (1 + near_ * .30 * noise(way * az * 2.3 + seed, n, 0, 6))
                y = lerp(y, tall * size * .55, smoothstep(2.75, pi, az))  # both ends meet behind the camera
                path.append((way * q[0], y, q[1], smoothstep(.40, 1.25, az)))
            lines.append((path if way > 0 else path[::-1], 1))
        pts, uvs, faces, slots = [], [], [], []
        def slim(line, slack):
            """Leaves out the points that a straight edge passes closer than anybody can see."""
            a, b = line[0], line[-1]
            worst, at = 0, 0
            for i in range(1, len(line) - 1):
                q = line[i]; t = clamp(((q[0] - a[0]) * (b[0] - a[0]) + (q[2] - a[2]) * (b[2] - a[2])) / ((b[0] - a[0]) ** 2 + (b[2] - a[2]) ** 2))
                off = hypot(*(q[k] - lerp(a[k], b[k], t) for k in range(3)))
                if off > worst: worst, at = off, i
            return [a, b] if worst < slack * far else slim(line[:at + 1], slack)[:-1] + slim(line[at:], slack)
        lines = [(slim(line, .0008 if slot else .00004), slot) for line, slot in lines]
        def corner(x, h, z_, u):
            size = max(1, hypot(x, z_) / hypot(far * .41, far))
            pts.append((x, h, z_)); uvs.append((u, 1 - clamp((h - base) / ((tall * 1.25 - base) * size))))
            return len(pts) - 1
        for line, slot in lines:
            i = 0
            top, low = corner(*line[0][:4]), corner(line[0][0], base, *line[0][2:])
            while i < len(line) - 1:  # tall slices with several top points each
                k, start = i + 1, atan2(line[i][0], -line[i][2])
                while k < len(line) - 1 and k < i + 14 and abs(atan2(line[k + 1][0], -line[k + 1][2]) - start) < (.2 if slot else 9): k += 1
                tops = [top] + [corner(*line[q]) for q in range(i + 1, k + 1)]
                next_ = corner(line[k][0], base, *line[k][2:])
                faces.append((low, next_, *tops[::-1])); slots.append(slot)
                i, top, low = k, tops[-1], next_
        add_mesh(s, f"Mountains {n + 1}", pts, faces, uvs, [f"Mountain Haze {n + 1}", f"Night Haze {n + 1}"], slots)
    # The valley: one still sea of mist in the very color of the nearest hills' feet.
    s.material("Valley Mist", (0, 0, 0), 1, emissive=list(add(SOFT, layers[4][5])), doubleSided=True, ior=1.03)
    m = Mesh()
    m.grid([[(cos(tau * k / 10) * 99 * q, MIST, sin(tau * k / 10) * 74 * q) for k in range(10)] for q in (.1, 1)], closed_u=True, flip=True)
    add_mesh(s, "Sea of Mist", m.points, m.faces, [(0, 0)] * len(m.points), "Valley Mist")


SOFT = (.0005, .0016, .0018)  # the little sky light that surfaces mirror by themselves, given to the dull ones by hand
MIST = -5.6  # height of the mist in the valley


def side_sky(s, eye, cloud):
    """The painted sky goes on from both edges of the moon's painting: teal night, a few torn clouds, a faint glow over the hills."""
    first, low, high = atan2(.56, 1), -.03, .445
    each = (tau - 2 * first) / 4  # the same picture four times, every second time mirrored, so the ends always fit
    W, H = 420, 150
    drift = [(.17, .205, .15, .020), (.40, .125, .13, .013), (.56, .285, .19, .026), (.80, .175, .13, .015), (.31, .335, .13, .018)]
    def pixel(i, j):
        a, t = (i + .5) / W, lerp(high, low, (j + .5) / H)
        az = first + a * each
        c = sky_color(unit((sin(az), t, -cos(az))))
        inner = smoothstep(0, .16, a) * smoothstep(1, .84, a)
        c = add(c, mul((.012, .034, .032), inner * exp(-((t - .06) / .075) ** 2)))
        c = add(c, mul(SOFT, smoothstep(.22, 0, a)))  # the moon's painting mirrors a little light, this one does not
        for ca, ct, w, h in drift:
            x, y = (a - ca) / w, (ct - t) / h
            if abs(x) < 1 and abs(y) < 1:
                p = cloud((x + 1) / 2, (y + 1) / 2)
                c = mix(c, p[:3], .9 * p[3])
        return c
    picture(s, "Night Clouds Painting", W, H, pixel)
    glowing(s, "Night Clouds", "Night Clouds Painting", dull=True)
    rim, back = .56 * 290, 290 - eye[2]
    bow = [(rim + eye[0], -back), (rim + 140, -back), (399.5, -190), (399.5, 0), (399.5, 165), (230, 266), (0, 266)]
    def out(az):
        """Where the ring stands in this direction, seen from the camera."""
        best = None
        for i in range(601):
            t = i / 300
            a, b, e, d = bow[:4] if t <= 1 else bow[3:]
            t -= t > 1
            q = tuple((1 - t) ** 3 * a[k] + 3 * t * (1 - t) ** 2 * b[k] + 3 * t * t * (1 - t) * e[k] + t ** 3 * d[k] for k in (0, 1))
            miss = abs(atan2(q[0], eye[2] - q[1]) - az)
            if best is None or miss < best[0]: best = (miss, hypot(q[0], q[1] - eye[2]))
        return best[1]
    pts, uvs, faces, N = [], [], [], 6
    for tile in range(4):
        base = len(pts)
        for i in range(N + 1):
            az = first + (tile + i / N) * each
            r = out(az if az <= pi else tau - az)
            for t, v in ((low, 1), (high, 0)):
                pts.append((eye[0] + sin(az) * r, eye[1] + t * r, eye[2] - cos(az) * r)); uvs.append((i / N if tile % 2 == 0 else 1 - i / N, v))
        faces += [(base + 2 * i, base + 2 * i + 2, base + 2 * i + 3, base + 2 * i + 1) for i in range(N)]
    add_mesh(s, "Side Sky", pts, faces, uvs, "Night Clouds")


# ---- The ridge --------------------------------------------------------------------
def ground(x, z):
    flat = smoothstep(2.6, 1.2, hypot(x * .75, z * 1.4))
    y = .14 * fbm(x * .5, z * .5, 0, 4, 3) - .05
    y += -.030 * max(0, z) ** 1.5 - .32 * max(0, -z - 2.2) ** 1.6 - .012 * max(0, abs(x) - 3) ** 2
    y += .35 * smoothstep(3.0, 5.2, x) * smoothstep(1.5, -.5, z)
    return lerp(y, -.004, flat)


def in_view(x, z, more=0): return abs(x + .1) < (8.7 - z) * .37 + .5 + more and z > -2.4


def hidden_from(eye, aim, land):
    """A test for the main view: can none of these points show in its picture? Either all lie past one edge, or land stands before each."""
    f = unit(sub(aim, eye)); u = unit(cross(f, (0, 1, 0))); v = cross(u, f)
    wide, low = .345, .235  # the picture reaches to .316 and .197
    def test(points):
        seen = [(dot(d, u), dot(d, v), dot(d, f)) for d in (sub(p, eye) for p in points)]
        if all(x > wide * z for x, _, z in seen) or all(-x > wide * z for x, _, z in seen) or all(-y > low * z for _, y, z in seen): return True
        return all(any(mix(eye, p, k / 60)[1] < land(mix(eye, p, k / 60)[0], mix(eye, p, k / 60)[2]) - .04 for k in range(6, 59)) for p in points)
    return test


def moss(m, faces, eye, aim):
    """Small patches of dark mossy ground, a finger above the earth, wherever the main view cannot see them.
    Each patch knows the largest tuft that stays out of the main view: 0 for none."""
    n = 22
    def land(x, z):
        a, b = clamp((x + 13) / 26 * 21, 0, 20.999), clamp((z + 9) / 16 * 13, 0, 12.999)
        i, j = int(a), int(b)
        p = [m.points[(j + q) * n + i + k][1] for q in (0, 1) for k in (0, 1)]
        return lerp(lerp(p[0], p[1], a - i), lerp(p[2], p[3], a - i), b - j)
    hidden, out = hidden_from(eye, aim, land), []
    for f in faces:
        a, b, c, d = (m.points[i] for i in f)
        k = max(1, ceil(max(length(sub(a, b)), length(sub(b, c)), length(sub(c, d)), length(sub(d, a))) / .44))
        lift = .012 + abs(a[1] - b[1] + c[1] - d[1]) / 2.4
        spot = lambda i, j: add(mix(mix(a, b, i / k), mix(d, c, i / k), j / k), (0, lift, 0))
        cells = {}
        for i in range(k):
            for j in range(k):
                q = [spot(i, j), spot(i + 1, j), spot(i + 1, j + 1), spot(i, j + 1)]
                if not hidden(q + [add(p, (0, .03, 0)) for p in q]): continue
                size = 0
                for t in (1, .75, .55, .4):
                    g = t * 1.1  # a tuft reaches so far to every side, and the higher it gets the more it leans
                    ring = [add(p, (reach * g * cos(w), h * g, reach * g * sin(w))) for p in q for reach, h in ((.34, 0), (.52, .17), (.62, .34)) for w in (tau * e / 6 for e in range(6))]
                    if hidden(ring): size = t; break
                cells[i, j] = size
        while cells:  # equal neighbors become one patch
            i, j = min(cells); size, w, h = cells[i, j], 1, 1
            while all(cells.get((i + w, j + e)) == size for e in range(h)): w += 1
            while all(cells.get((i + e, j + h)) == size for e in range(w)): h += 1
            for e in range(w):
                for g in range(h): del cells[i + e, j + g]
            out.append(([spot(i, j), spot(i + w, j), spot(i + w, j + h), spot(i, j + h)], size))
    return out


def ridge(s, eye, aim):
    """The hill they fight on. In front of the camera it stays as it was; all round it runs down into the mist, under scattered grass."""
    from scenes.parts_starlitcamp import program, slots_between, wire
    m = heightfield(26, 16, lambda x, z: ground(x, z - 1.0) + .02 * noise(x * 3, z * 3, 0, 9), 21, 13).bend(lambda x, y, z: (x, y, z - 1.0))
    n, k = 22, 14
    edge = [i for i in range(n)] + [n * j + n - 1 for j in range(1, k)] + [n * (k - 1) + i for i in range(n - 2, -1, -1)] + [n * j for j in range(k - 2, 0, -1)]
    rings = [edge]
    for d in (4.0, 14.0):
        ring = []
        for i in edge:
            x, y, z = m.points[i]
            a = atan2(z + 1, x * .62)
            out = unit((cos(a) * .62, 0, sin(a)))
            p = add((x, 0, z), mul(out, d))
            ring.append(m.point((p[0], max(-7.2, y - .075 * d ** 1.6 + .45 * noise(p[0] * .25, p[2] * .25, 0, 4) * min(1, d / 5)), p[2])))
        rings.append(ring)
    for a, b in zip(rings, rings[1:]):
        for i in range(len(edge)):
            j = (i + 1) % len(edge)
            q = (a[i], b[i], b[j], a[j])
            if max(m.points[e][1] for e in q) > MIST: m.face(q if m.normal(q)[1] > 0 else q[::-1], 0, True)
    for e, f in enumerate(m.faces):
        if not any(in_view(m.points[i][0], m.points[i][2]) for i in f): m.slots[e] = 1
    thick = {}
    for f in m.faces:
        for i in f:
            x, _, z = m.points[i]
            thick[i] = lerp(1, .22, smoothstep(7, 19, hypot(x, z * 1.3)))
    uvs = [(thick.get(i, 0), 1 - clamp((p[1] - MIST) / 3.6)) for i, p in enumerate(m.points)]
    colors = [(1, 1, 1)] * len(m.points)
    near = [f for e, f in enumerate(m.faces) for x, _, z in [mul(add(add(m.points[f[0]], m.points[f[1]]), add(m.points[f[2]], m.points[f[3]])), .25)]
            if m.slots[e] == 0 or (-5 < z < -1 and abs(x) < 7.5) or (z >= -1 and hypot(x - eye[0], z - eye[2]) < 18)]
    room = 0
    for q, size in moss(m, near, eye, aim):
        o = len(m.points)
        m.points += q; away = hypot((q[0][0] + q[2][0]) / 2 - eye[0], (q[0][2] + q[2][2]) / 2 - eye[2])
        uvs += [((.55 if size > .7 else .8 if size > .5 else 1) * lerp(1, .36, smoothstep(2.5, 10, away)) if size else 0, size)] * 4; colors += [(1, 1, 1)] * 4
        f = (o, o + 1, o + 2, o + 3)
        room += length(m.normal(f)) and length(cross(sub(q[2], q[0]), sub(q[3], q[1]))) / 2
        m.faces.append(f if m.normal(f)[1] > 0 else f[::-1]); m.slots.append(4)
    for slot, tuft in ((2, meadow_tuft()), (3, meadow_plumes()), (5, near_tuft())):
        o = len(m.points)
        m.points += tuft.points; uvs += [(0, 0)] * len(tuft.points); colors += tuft.colors
        m.faces += [tuple(o + i for i in f) for f in tuft.faces]; m.slots += [slot] * len(tuft.faces)
    add_mesh(s, "Ridge", m.points, m.faces, uvs, ["Ridge Earth", "Turf into Mist", "Grass Blades", "Silver Plumes", "Moss", "Grass Blades"], m.slots, colors)
    link = lambda a, x, b, y: {"do": "connect", "from": a, "fromSocket": x, "to": b, "toSocket": y}
    steps, fields, last = [{"do": "add", "kind": "separateGeometry", "name": "Hill", "settings": {"domain": "face"}}, link("Group Input", "Geometry", "Hill", "Geometry")], [("Hill", slots_between(0, 1))], ("Hill", "Selected")
    # Behind the crest, below the main camera's sight, the grass stays low and carries no feathers.
    nodes = {"uv": ("uv",), "x": ("x", {"vector": "uv"}), "slot": ("materialIndex",), "half": ("constant", {}, .5), "out": ("greaterThan", {"a": "slot", "b": "half"}), "none": ("constant", {}, .0), "one": ("constant", {}, 1.0), "short": ("constant", {}, .4),
             "thick": ("select", {"condition": "out", "a": "x", "b": "none"}), "at": ("position",), "z": ("z", {"vector": "at"}), "z0": ("constant", {}, -4.6), "z1": ("constant", {}, -1.5), "p": ("greaterThan", {"a": "z", "b": "z0"}), "q": ("lessThan", {"a": "z", "b": "z1"}), "behind": ("and", {"a": "p", "b": "q"}),
             "tall": ("select", {"condition": "behind", "a": "short", "b": "one"}), "feathers": ("select", {"condition": "behind", "a": "none", "b": "thick"})}
    for q, (slot, count, small, large) in enumerate(((2, 2700, .75, 1.35), (3, 190, .75, 1.2)), 1):
        shape, spots, copies, both = f"Tuft {q}", f"Places {q}", f"Grass {q}", f"Meadow {q}"
        steps += [{"do": "add", "kind": "separateGeometry", "name": shape, "settings": {"domain": "face"}}, link("Hill", "Rest", shape, "Geometry"),
                  {"do": "add", "kind": "distributePointsOnFaces", "name": spots, "settings": {"count": count, "seed": 5 * q + 2, "minScale": small, "maxScale": large}}, link("Hill", "Selected", spots, "Geometry"),
                  {"do": "add", "kind": "instanceOnPoints", "name": copies, "settings": {"alignNormal": False}}, link(spots, "Points", copies, "Points"), link(shape, "Selected", copies, "Instance"),
                  {"do": "add", "kind": "joinGeometry", "name": both}, link(*last, both, "GeometryA"), link(copies, "Geometry", both, "GeometryB")]
        fields += [(shape, slots_between(slot, slot)), (spots, program(nodes, density="thick" if q == 1 else "feathers", scale="tall"))]
        last = (both, "Geometry")
    # The ground close to the camera, seen when it turns on the spot: moss under a thick coat of short grass.
    steps += [{"do": "add", "kind": "separateGeometry", "name": "Moss", "settings": {"domain": "face"}}, link("Hill", "Rest", "Moss", "Geometry"),
              {"do": "add", "kind": "separateGeometry", "name": "Near Tuft", "settings": {"domain": "face"}}, link("Hill", "Rest", "Near Tuft", "Geometry"),
              {"do": "add", "kind": "distributePointsOnFaces", "name": "Near Places", "settings": {"count": round(room * 17), "seed": 21, "minScale": .8, "maxScale": 1.1}}, link("Moss", "Selected", "Near Places", "Geometry"),
              {"do": "add", "kind": "instanceOnPoints", "name": "Near Grass", "settings": {"alignNormal": False}}, link("Near Places", "Points", "Near Grass", "Points"), link("Near Tuft", "Selected", "Near Grass", "Instance"),
              {"do": "add", "kind": "joinGeometry", "name": "Mossy Hill"}, link(*last, "Mossy Hill", "GeometryA"), link("Moss", "Selected", "Mossy Hill", "GeometryB"),
              {"do": "add", "kind": "joinGeometry", "name": "Whole Hill"}, link("Mossy Hill", "Geometry", "Whole Hill", "GeometryA"), link("Near Grass", "Geometry", "Whole Hill", "GeometryB")]
    fields += [("Moss", slots_between(4, 4)), ("Near Tuft", slots_between(5, 5)),
               ("Near Places", program({"uv": ("uv",), "thick": ("x", {"vector": "uv"}), "size": ("y", {"vector": "uv"})}, density="thick", scale="size"))]
    last = ("Whole Hill", "Geometry")
    wire(s, "Ridge", steps + [link(*last, "Group Output", "Geometry")], fields)


def near_tuft():
    m = Tint()
    blades(m, random.Random(79), 25, .34, .30, 1.15, 3, .0075, grass_tone)
    reach, high = max(hypot(p[0], p[2]) for p in m.points), max(p[1] for p in m.points)
    if reach > .62 or high > .34: raise RuntimeError(f"the near tuft is too large: {reach:.2f} {high:.2f}")
    return m


def meadow_tuft():
    m = Tint()
    blades(m, random.Random(77), 26, .62, .36, 1.30, 2, .0105, grass_tone)
    return m


def meadow_plumes():
    """A light clump of silver grass for the distance: few leaves, broad feathers."""
    rng, m = random.Random(78), Tint()
    blades(m, rng, 8, .22, .75, 1.45, 2, .011, grass_tone)
    for _ in range(5):
        a, r, h, lean = rng.uniform(0, tau), .22 * sqrt(rng.random()), rng.uniform(.85, 1.15), rng.uniform(.6, .95)
        q, path, ang, dz = (r * cos(a), -.03, r * sin(a)), [], rng.uniform(0, .15), rng.uniform(-.2, .2)
        for i in range(6):
            path.append(q); ang += lean / 5 * (.4 + .3 * i)
            q = add(q, mul((sin(ang), cos(ang), dz * i / 5), h / 5))
        m.now = (.22, .24, .17)
        for p, q in ((path[0], path[2]), (path[2], path[5])): m.face([m.point(v) for v in (add(p, (0, 0, .003)), sub(p, (0, 0, .003)), sub(q, (0, 0, .002)), add(q, (0, 0, .002)))], 0, True)
        for k in range(8):
            t = lerp(3.2, 4.95, k / 7)
            p, d = mix(path[int(t)], path[int(t) + 1], t % 1), unit(sub(path[int(t) + 1], path[int(t)]))
            u, v = frame(d)
            out = add(mul(u, cos(k * 2.4)), mul(v, sin(k * 2.4)))
            tip = add(p, mul(unit(add(add(mul(d, .9), mul(out, .45)), (.6, -.1, 0))), .125 * (1.15 - .09 * k)))
            wide = mul(unit(cross(d, out)), .011)
            mid = mix(p, tip, .5)
            m.now = (.60, .63, .58)
            m.face([m.point(z) for z in (p, sub(mid, wide), tip, add(mid, wide))], 0, True)
    return m


def blades(m, rng, count, radius, tall, lean, segs=4, width=.007, col=None):
    for _ in range(count):
        shade = rng.random()
        a, r = rng.uniform(0, tau), radius * sqrt(rng.random())
        x, z = r * cos(a), r * sin(a)
        h, w = tall * rng.uniform(.55, 1.1), width * rng.uniform(.7, 1.3)
        b = lean * rng.uniform(.7, 1.35)
        dz, tw = rng.uniform(-.25, .25), rng.uniform(-.9, .9)
        pts, q, ang = [], (x, -.03, z), rng.uniform(-.05, .25)
        for i in range(segs + 1):
            t = i / segs
            pts.append((q, w * (1 - t ** 2.2)))
            ang += b / segs * (.5 + t)
            q = add(q, mul((sin(ang), cos(ang), dz * t), h / segs))
        rows = [(add(p, (0, 0, k * cos(tw))), add(p, (0, 0, -k * cos(tw)))) if i < segs else (p, p) for i, (p, k) in enumerate(pts)]
        rows = [((p[0] + k * sin(tw), p[1], p[2] + k * cos(tw)), (p[0] - k * sin(tw), p[1], p[2] - k * cos(tw))) for p, k in pts]
        ids = []
        for i, (l, rr) in enumerate(rows):
            if col: m.now = col(i / segs, shade)
            ids.append((m.point(l), m.point(rr)))
        for (l, rr), (l2, r2) in zip(ids, ids[1:]): m.face((l, rr, r2, l2), 0, True)


class Tint(Mesh):
    """A Mesh whose points carry a linear color. Set .now before adding points."""
    def __init__(self, now=(1, 1, 1)):
        super().__init__()
        self.now, self.colors = now, []

    def point(self, p):
        self.colors.append(self.now)
        return super().point(p)


def put(s, name, m, materials, at=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1), uv=lambda p: (p[0], p[2]), smooth=True):
    add_mesh(s, name, m.points, m.faces, [uv(p) for p in m.points], materials, m.slots, getattr(m, "colors", None), smooth)
    s.place(name, at, rot, scale)


def grass_tone(t, shade):
    """Deep blue-green at the root, a different green for each blade, and a pale moonlit tip."""
    green = mix((.028, .108, .118), (.090, .170, .105), shade ** 1.5)
    c = mix((.008, .028, .032), mul(green, .65 + .7 * (shade * 7 % 1)), smoothstep(0, .7, t))
    return mix(c, (.34, .38, .27), .75 * smoothstep(.72, 1, t) * (shade * 13 % 1))


def silver_grass(seed, plumes=7):
    """A clump of susuki: arching leaves and feathery heads that the wind lays toward +X. Slots: 0 leaf, 1 plume."""
    rng = random.Random(seed)
    m = Tint()
    leaf = grass_tone
    blades(m, rng, 31, .16, .80, 1.55, 4, .0070, leaf)
    for _ in range(plumes):
        a, r = rng.uniform(0, tau), .10 * sqrt(rng.random())
        h, lean, dz = rng.uniform(.85, 1.22), rng.uniform(.55, .95), rng.uniform(-.22, .22)
        q, path, ang, n = (r * cos(a), -.02, r * sin(a)), [], rng.uniform(0, .15), 9
        for i in range(n + 1):
            path.append(q); ang += lean / n * (.4 + 1.5 * i / n)
            q = add(q, mul((sin(ang), cos(ang), dz * i / n), h / n))
        m.now = (.22, .24, .17)
        w = .0022
        ids = [(m.point(add(p, (0, 0, w))), m.point(sub(p, (0, 0, w)))) for p in path]
        for (l, k), (l2, k2) in zip(ids, ids[1:]): m.face((l, k, k2, l2), 0, True)
        for k in range(17):  # feathers of the head
            t = lerp(.68, 1.0, k / 16)
            i = min(int(t * n), n - 1)
            p, d = mix(path[i], path[i + 1], t * n - i), unit(sub(path[i + 1], path[i]))
            a = k * 2.4
            u, v = frame(d)
            out = add(mul(u, cos(a)), mul(v, sin(a)))
            long = .115 * (1 - .62 * (t - .68) / .32) * rng.uniform(.8, 1.2)
            g, ang2 = p, 0
            pts = [p]
            for e in range(3):
                f = add(add(mul(d, .9), mul(out, .55 - .16 * e)), (.55 + .25 * e, -.12 * e, 0))
                g = add(g, mul(unit(f), long / 3)); pts.append(g)
            side = unit(cross(d, out))
            wd = (.0028, .0082, .0066, .0008)
            ids = []
            for e, g in enumerate(pts):
                m.now = mix((.40, .42, .38), (.82, .86, .82), e / 3)
                ids.append((m.point(add(g, mul(side, wd[e]))), m.point(sub(g, mul(side, wd[e])))))
            for (l, r_), (l2, r2) in zip(ids, ids[1:]): m.face((l, r_, r2, l2), 1, True)
    return m


def short_grass(seed):
    rng = random.Random(seed)
    m = Tint()
    blades(m, rng, 170, .36, .27, 1.35, 3, .0060, grass_tone)
    return m


def maple_leaf():
    """Seven slender lobes, cupped, about one unit wide."""
    line = []
    for k in range(7):
        a = (k - 3) * .66
        long = (1.0, .92, .70, .42)[abs(k - 3)]
        line += [(a - .31, long * .34), (a - .10, long * .70), (a, long)]
    line += [(3 * .66 + .34, .16)]
    pts = [(0, 0, 0)] + [(sin(a) * r * .5, .10 * r * r + .03 * cos(3 * a), cos(a) * r * .5) for a, r in line]
    pts += [(.006, .0, -.42), (-.006, .0, -.42), (0, .001, 0)]
    n = len(line)
    faces = [(0, i + 1, i + 2) for i in range(n - 1)] + [(0, n, 1)] + [(n + 3, n + 1, n + 2)]
    return pts, faces


def leaves(rng, places):
    """places: (x, y, z, size)."""
    lp, lf = maple_leaf()
    m = Tint()
    for x, y, z, k in places:
        turn = [rng.uniform(0, 360) for _ in range(3)]
        curl = rng.uniform(.6, 2.6)
        m.now = mix((.42, .012, .008), (.86, .085, .020), rng.random())
        base = len(m.points)
        for p in lp: m.point(add((x, y, z), rotate(mul((p[0], p[1] * curl, p[2]), k), turn)))
        for f in lf: m.face([base + i for i in f], 0, False)
    return m


def old_pine():
    """A wind-bent pine. Slots: 0 bark, 1 needles."""
    m, pads = Tint(), []
    def limb(path, radii, sides):
        n = len(path) - 1
        u, rows = None, []
        for i, p in enumerate(path):
            d = unit(sub(path[min(n, i + 1)], path[max(0, i - 1)]))
            u = frame(d)[0] if u is None else unit(sub(u, mul(d, dot(u, d))))
            v = cross(d, u)
            row = []
            for k in range(sides):
                a = tau * k / sides
                r = radii(i / n) * (1 + .16 * noise(cos(a) * 2.3 + p[0] * 2, sin(a) * 2.3, p[1] * 4 + p[2], 3) + .10 * sin(3 * a + 5 * i / n))
                row.append(add(p, add(mul(u, r * cos(a)), mul(v, r * sin(a)))))
            rows.append(row)
        ids = []
        for i, row in enumerate(rows):
            r_ = []
            for k, p in enumerate(row):
                m.now = mul((.105, .066, .046), .65 + .6 * clamp(.5 + .9 * noise(p[0] * 14, p[1] * 7, p[2] * 14, 8)))
                r_.append(m.point(p))
            ids.append(r_)
        for a, b in zip(ids, ids[1:]):
            for k in range(sides): m.face((a[k], a[(k + 1) % sides], b[(k + 1) % sides], b[k]), 0, True)
        m.face(ids[-1], 0, True)
    trunk = spline([(0, -.3, 0), (.05, .25, .02), (-.22, .85, .05), (-.52, 1.45, .0), (-.30, 2.05, -.12), (-.42, 2.60, -.05), (-.95, 2.95, .05), (-1.45, 3.05, .10)], 40)
    limb(trunk, lambda t: lerp(.20, .035, t ** .8) + .12 * max(0, .12 - t) / .12, 7)
    arms = [(13, (-1.0, .30, .45), 1.05), (17, (.75, .38, -.35), 1.0), (22, (-1.0, .25, -.3), 1.15), (25, (.9, .32, .3), .95), (29, (-.6, .22, .7), .9), (32, (.35, .5, -.6), .8), (35, (-1, .15, -.35), .8), (38, (-.8, .4, .5), .6), (40, (-1, .05, 0), .45)]
    for i, d, long in arms:
        p0, d = trunk[i], unit(d)
        bend = [add(p0, add(mul(d, long * t), (0, -.16 * sin(pi * t) * long + .10 * t * t, .07 * sin(5 * t + i)))) for t in (0, .25, .5, .75, 1)]
        path = spline(bend, 12)
        limb(path[::2], lambda t: lerp(.040, .010, t), 4)
        for j, k in ((4, .62), (8, 1.0), (12, .85)): pads.append((path[j], atan2(-d[2], d[0]) * 180 / pi, k * (.75 + .35 * long)))
    return m, pads


def pine_pad(seed):
    """A flat cloud of needles on a forked twig, about half a meter wide. Slots: 0 bark, 1 needles."""
    rng = random.Random(seed)
    m = Tint()
    for _ in range(46):
        a, r = rng.uniform(0, tau), .30 * sqrt(rng.random())
        p = (r * cos(a) * 1.15, .085 * (1 - (r / .30) ** 2) + rng.uniform(-.02, .02), r * sin(a) * .9)
        d = unit((cos(a) * r * 3, .85, sin(a) * r * 3))
        u, v = frame(d)
        for k in range(8):
            b = tau * k / 8 + rng.uniform(-.3, .3)
            e = unit(add(mul(d, rng.uniform(.3, 1.1)), add(mul(u, cos(b)), mul(v, sin(b)))))
            side = unit(cross(e, (rng.uniform(-1, 1), .3, rng.uniform(-1, 1))))
            m.now = (.018, .056, .040); a_, b_ = m.point(add(p, mul(side, .0044))), m.point(sub(p, mul(side, .0044)))
            m.now = (.095, .225, .140); c_ = m.point(add(p, mul(e, rng.uniform(.10, .16))))
            m.face((a_, b_, c_), 1, False)
    return m


def sparks():
    """Hot steel thrown off where the blades meet: thin streaks and a small star."""
    rng = random.Random(12)
    m = Mesh()
    for k in range(36):
        d = unit((rng.gauss(0, 1), rng.gauss(.35, .9), rng.gauss(0, .7)))
        a = .035 + .34 * rng.random() ** 1.8
        long, w = rng.uniform(.018, .085), rng.uniform(.0009, .0021)
        u, v = frame(d)
        drop = lambda r: add(mul(d, r), (0, -.55 * r * r, 0))
        p, q, e = drop(a), drop(a + long * .7), drop(a + long)
        ring = [m.point(add(q, add(mul(u, w * cos(tau * i / 3)), mul(v, w * sin(tau * i / 3))))) for i in range(3)]
        tip, tail = m.point(e), m.point(p)
        for i in range(3):
            m.face((ring[i], ring[(i + 1) % 3], tip), 0); m.face((ring[(i + 1) % 3], ring[i], tail), 0)
    for k in range(10):
        a = pi * k / 5 + .2
        r = (.105, .045)[k % 2] * rng.uniform(.8, 1.2)
        c, s_ = cos(a), sin(a)
        ids = [m.point(q) for q in ((c * r, s_ * r, 0), (-s_ * .0032, c * .0032, 0), (s_ * .0032, -c * .0032, 0), (0, 0, .0032), (0, 0, -.0032))]
        for i, j in ((1, 3), (3, 2), (2, 4), (4, 1)): m.face((ids[0], ids[i], ids[j]), 0)
    return m


# ---- Cloth pictures ---------------------------------------------------------------
def leaf_shape(x, y):
    """How deep inside a maple leaf of radius 1 a place is; below 0 is outside."""
    r, a = hypot(x, y), atan2(x, y)
    edge = 0
    for k in range(7):
        c = (k - 3) * .66
        long = (1.0, .92, .70, .42)[abs(k - 3)]
        edge = max(edge, long * max(0, 1 - abs(a - c) / .36) ** .8, .30 * long)
    if abs(x) < .035 and -.62 < y < 0: return .1
    return edge - r


def cloth_pictures(s):
    rng = random.Random(3)
    W, H = 320, 512
    falls = [(rng.random() * W, H * (1 - .74 * rng.random() ** 1.7), rng.uniform(16, 34), rng.uniform(0, tau)) for _ in range(34)]
    near = [[] for _ in range(H)]
    for f in falls:
        for y in range(max(0, int(f[1] - f[2])), min(H, int(f[1] + f[2]) + 1)): near[y].append(f)
    def red(x, y):
        t = y / H
        c = mix((.40, .010, .012), (.10, .004, .010), smoothstep(.45, 1, t))
        c = mul(c, .90 + .10 * sin(x * pi) * sin(y * pi) + .10 * noise(x / 24, y / 40, 0, 4))
        for fx, fy, r, a in near[y]:
            dx, dy = x - fx, y - fy
            if abs(dx) > r: continue
            d = leaf_shape((dx * cos(a) + dy * sin(a)) / r, (-dx * sin(a) + dy * cos(a)) / r)
            if d > 0: c = mix((.80, .42, .09), (.95, .62, .20), smoothstep(0, .5, d)); break
        return c
    def blue(x, y):
        t = y / H
        c = mix((.020, .050, .23), (.006, .022, .075), smoothstep(.4, 1, t))
        c = mul(c, .96)
        show = smoothstep(.30, .80, t + .10 * noise(x / 60, 3, 0, 8))
        if show > 0:  # overlapping arcs, like waves
            R = 32
            best = None
            for row in range(int(y / (R / 2)) + 3, int(y / (R / 2)) - 1, -1):
                off = R if row % 2 else 0
                cx = round((x - off) / (2 * R)) * 2 * R + off
                d = hypot(x - cx, y - row * R / 2)
                if d < R: best = d / R; break
            if best is not None:
                line = max(exp(-((best - k) / .045) ** 2) for k in (.95, .70, .45, .20))
                c = mix(c, (.50, .62, .68), .85 * line * show)
        return c
    picture(s, "Falling Leaves Pattern", W, H, red)
    picture(s, "Silver Waves Pattern", W, H, blue)
    N = 256
    def weave(x, y):
        a, b = x / N * tau * 32, y / N * tau * 32
        over = sin((a + b) / 2) > 0
        nx, ny = (.0, .30 * cos(b)) if over else (.30 * cos(a), .0)
        n = unit((nx, ny, 1))
        inv = lambda c: c / 12.92 if c <= .04045 else ((c + .055) / 1.055) ** 2.4
        return tuple(inv(.5 + .5 * k) for k in n)
    picture(s, "Fine Weave", N, N, weave)
    def stripes(x, y):
        q = x / N * 4 % 1
        k = .66 if q < .10 or .20 < q < .26 else 1.0
        return (k * (.93 if (x + y) % 4 < 2 else 1),) * 3
    picture(s, "Woven Stripes", N, 4 * 8, stripes)
    C = 384
    def crease(u, v):
        """Height of rumpled cloth, repeating in both directions."""
        a, b = tau * u, tau * v
        w1, w2 = .16 * sin(a + 1) + .10 * sin(2 * b + a), .14 * sin(b + 2) + .09 * sin(2 * a - b + 1)
        m1, m2, m3 = .5 + .5 * sin(a + b + .6), .5 + .5 * sin(2 * a - b + 2.2), .5 + .5 * sin(a - 2 * b + 4)
        return 1.0 * pull(3 * v + u + w1 * 1.6) * m1 ** 1.5 + .80 * pull(4 * v - 2 * u + w2 * 1.8) * m2 ** 1.6 + .60 * pull(5 * u + 2 * v + w1 * 2) * m3 ** 2
    tall = [[crease(x / C, y / C) for x in range(C)] for y in range(C)]
    for _ in range(9): tall = [[(tall[y][x] * 2 + tall[y][x - 1] + tall[y][(x + 1) % C] + tall[y - 1][x] + tall[(y + 1) % C][x]) / 6 for x in range(C)] for y in range(C)]
    def relief(x, y):  # green points down the picture
        n = unit((-(tall[y][(x + 1) % C] - tall[y][x - 1]) * 13, -(tall[(y + 1) % C][x] - tall[y - 1][x]) * 13, 1))
        inv = lambda c: c / 12.92 if c <= .04045 else ((c + .055) / 1.055) ** 2.4
        return tuple(inv(round((.5 + .5 * k) * 127) / 127) for k in n)
    picture(s, "Creased Cloth", C, C, relief)
    def lattice(x, y):  # small diamonds with a dot, woven tone on tone, darker in the creases
        a, b = (x + y) / C * 14 % 1, (x - y) / C * 14 % 1
        line = min(a, 1 - a, b, 1 - b)
        k = .80 if line < .07 or hypot(a - .5, b - .5) < .14 else 1.0
        return (round(k * (.70 + .30 * smoothstep(-.22, .10, tall[y][x])) * 40) / 40,) * 3
    picture(s, "Woven Diamonds", C, C, lattice)
    def combed(x, y):
        k = .35 + .65 * (abs(_hash(x // 2, 0, 0, 9)) ** 1.5) * (.75 + .25 * sin(x * .21 + 3 * y / 64))
        return (round(k * 30) / 30,) * 3
    picture(s, "Combed Strands", 256, 64, combed)


def dress(s, material, picture_=None, repeat=None, tone=None, relief="Fine Weave", deep=.35):
    steps = [{"op": "material.texture", "materialID": material, "channel": "baseColor", "imageID": tone}] if tone else []
    if picture_: steps += [{"op": "material.texture", "materialID": material, "channel": "baseColor", "imageID": picture_}, {"op": "material.set", "materialID": material, "settings": {"baseColor": [1, 1, 1, 1]}}]
    else: steps += [{"op": "material.texture", "materialID": material, "channel": "normal", "imageID": relief, **({"settings": {"scale": [repeat, repeat]}} if repeat else {})}, {"op": "material.set", "materialID": material, "settings": {"normalScale": deep}}]
    s.tool("build_steps", label=f"Pattern of {material}", steps=steps)
