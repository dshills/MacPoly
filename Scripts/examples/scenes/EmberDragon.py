"""A dragon on a broken tower breathes a long stream of fire into the evening."""
import hashlib
import inspect
import json
import os
import pickle
import struct
import subprocess
import tempfile
import zlib
from concurrent.futures import ProcessPoolExecutor
from multiprocessing import get_context
from pathlib import Path
import core
import scenes.parts_emberdragon as parts
from kit import *
from scenes.parts_emberdragon import *
from scenes.parts_hummingbird import _TONE, euler, png

CAMERA, AIM, LENS = (9.6, .95, 20.5), (4.35, 4.15, 0), 33.5
VIEW = atan2(AIM[2] - CAMERA[2], AIM[0] - CAMERA[0]) * 180 / pi      # the way the camera looks
SUN = VIEW - 13                                                       # the glow stands left of the middle
parts.MIDDLE = VIEW
LAMPS = (("Fire Light", 340), ("Flame Glow", 1100), ("Far Flame", 900))
FLAME = 3.4                                                           # brightness of the flames
move = to_world(HEAD_AT, HEAD_X)
turn_only = to_world((0, 0, 0), HEAD_X)
HEAD_Z = unit(cross(HEAD_X, (0, 1, 0)))
HEAD_TURN = euler(HEAD_X, cross(HEAD_Z, HEAD_X), HEAD_Z)


# ---- Slow shapes, made side by side ------------------------------------------------
def make_hide(): return hide()
def make_limbs(): return limbs()
def make_limb_tiles(): return limb_pictures()
def make_range(k): return paint_range(k)
def make_valley(first, last): return valley_rows(first, last, SUN, (VIEW + 15, 420))
def make_scutes(): return scutes()
def make_belly(): return belly_plates(body_field())
def make_spines(): return spines(body_field())
def make_tiles(): return scale_pictures()


def make_head():
    f = head_field()
    fine, _ = polygonize(f, (-.80, -.95, -.05), (1.16, .52, .42), .0225)
    points, faces = polygonize(f, (-.80, -.95, -.045 * 2.5), (1.16, .52, .44), .045)
    return points, faces, head_scales(fine, None, f)


SKY_W, SKY_H = 1792, 640


def make_sky(part):
    first, last = part
    out = []
    for y in range(first, last):
        line = bytearray()
        for x in range(SKY_W):
            a, e = sky_place((x + .5) / SKY_W, 1 - (y + .5) / SKY_H, VIEW)
            c = sky_color(a, e, SUN)
            grain = .006 * _hash_(x, y)
            for k in c: line.append(_TONE[int(clamp(k / SKY_TOP * (1 + grain)) * 4095)])
        out.append(bytes(line))
    return out


def _hash_(x, y): return ((x * 374761393 + y * 668265263) >> 7 & 255) / 128 - 1


def make_veins():
    color, rough, glow = vein_picture()
    return ([bytes(_TONE[int(clamp(c) * 4095)] for x in range(512) for c in color(x, y)) for y in range(512)],
            [bytes(v for x in range(256) for v in (56, int(255 * rough(x * 2, y * 2)), 0)) for y in range(256)],
            [bytes(_TONE[int(clamp(c) * 4095)] for x in range(256) for c in glow(x * 2, y * 2)) for y in range(256)])


def make_banner(): return [bytes(_TONE[int(clamp(c) * 4095)] for x in range(224) for c in banner_color((x + .5) / 224, (y + .5) / 448)) for y in range(448)]


def make_flames(k): return flame_strip(k)


def make_stones(k): return stone_paint(k)
def make_mortar(): return mortar_paint()


def slow():
    """Runs the slow jobs on several cores. EMBER_KEEP names a folder that keeps results between builds while working."""
    jobs = [(job, ()) for job in (make_hide, make_scutes, make_belly, make_spines, make_tiles, make_head, make_veins, make_banner, make_limbs, make_limb_tiles)]
    first = len(jobs)
    jobs += [(make_sky, ((k * 80, k * 80 + 80),)) for k in range(SKY_H // 80)]
    skies = len(jobs)
    jobs += [(make_flames, (k,)) for k in range(STRIPS)]
    blazes = len(jobs)
    jobs += [(make_stones, (k,)) for k in range(ACROSS * DOWN)] + [(make_mortar, ())]
    chains = len(jobs)
    jobs += [(make_range, (k,)) for k in range(3)]
    fields = len(jobs)
    jobs += [(make_valley, (y, y + VALLEY_H // 4)) for y in range(0, VALLEY_H, VALLEY_H // 4)]
    keep = os.environ.get("EMBER_KEEP")
    text = inspect.getsource(parts)
    out, waiting = {}, []
    for i, (job, args) in enumerate(jobs):
        # The sky depends only on the end of the parts file, the dragon only on its start.
        at, blaze = text.index("SUN_WAY = 0.0"), text.index("# ---- Fire breath")
        source = text[at:] + f"{VIEW} {SUN} {SKY_W}" if job is make_sky else inspect.getsource(flame_strip) + inspect.getsource(fire_ramp) if job is make_flames else text[text.index("# ---- The broken tower"):blaze] if job is make_banner else "".join(map(inspect.getsource, (eroded, finer, paint_range))) + repr((CHAINS, TILE, RANGE_W, RANGE_GRID, RANGE_DEEP, RANGE_TOP)) if job is make_range else inspect.getsource(valley_color) + inspect.getsource(valley_rows) + repr((VIEW, SUN, VALLEY_W, VALLEY_H, VALLEY_TOP)) if job is make_valley else inspect.getsource(stone_paint) if job is make_stones else inspect.getsource(mortar_paint) if job is make_mortar else text[:text.index("# ---- The broken tower")]
        key = hashlib.sha256((source + inspect.getsource(job) + repr(args)).encode()).hexdigest()[:20]
        path = Path(keep) / f"{job.__name__}-{key}.pickle" if keep else None
        if path and path.exists(): out[i] = pickle.loads(path.read_bytes())
        else: waiting.append((i, job, args, path))
    if waiting:
        with ProcessPoolExecutor(int(os.environ.get("EMBER_WORKERS", 6)), mp_context=get_context("fork")) as pool:
            for (i, job, args, path), done in [(w, pool.submit(w[1], *w[2])) for w in waiting]:
                out[i] = done.result()
                if path: path.parent.mkdir(exist_ok=True, parents=True); path.write_bytes(pickle.dumps(out[i]))
    return [out[i] for i in range(first)], [row for i in range(first, skies) for row in out[i]], [row for i in range(skies, blazes) for row in out[i]], [out[i] for i in range(blazes, chains)], [out[i] for i in range(chains, fields)], [row for i in range(fields, len(jobs)) for row in out[i]]


JPEG = {"Evening Sky": 90, "Wing Glow": 88, "Wing Gloss": 80, "Mountain Chains": 69, "Valley Floor": 62, "Roof Fire": 88, "Limb Color": 86, "Limb Bumps": 84, "Scale Bumps": 90, "Banner": 88, "Scale Color": 90, "Wing Veins": 86, "Old Stone": 74, "Old Stone Relief": 62, "Old Stone Shine": 60, "Old Mortar": 72, "Old Mortar Relief": 72}      # pictures that are saved small


def start(s, temp, pictures):
    """Begin from a small project that holds the pictures, because a relief names its picture by an ID made on import."""
    calls = [("scene_new", {"template": "empty", "name": "Ember Dragon"})]
    for name, (width, height, rows) in pictures.items():
        path = temp / f"{name}.png"
        png(path, width, height, rows)
        if name in JPEG:
            small = path.with_suffix(".jpg")
            subprocess.run(["/usr/bin/sips", "-s", "format", "jpeg", "-s", "formatOptions", str(JPEG[name]), str(path), "--out", str(small)], check=True, capture_output=True)
            path = small
        calls.append(("image_add", {"name": name, "path": str(path)}))
    package = s._temp / "pictures.macpoly"
    requests = [{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-03-26", "clientInfo": {"name": "MacPolyExamples", "version": "3.0"}}}]
    requests += [{"jsonrpc": "2.0", "id": i, "method": "tools/call", "params": {"name": n, "arguments": a}} for i, (n, a) in enumerate(calls + [("scene_save", {"path": str(package)})], 2)]
    subprocess.run([core.BINARY, "mcp"], input="\n".join(map(json.dumps, requests)) + "\n", text=True, capture_output=True, check=True)
    s.tool("scene_open", path=str(package))
    return {r["displayName"]: r["id"] for r in json.loads((package / "scene.json").read_text())["resources"]["imageResources"]}


def horn_bumps(size=128):
    """Growth rings, for horns, claws and spines."""
    rows = []
    for y in range(size):
        line = bytearray()
        for x in range(size):
            def h(i, j): return abs(sin(8 * pi * j / size + .5 * noise(i * 6 / size, 0, 0, 2))) ** .6 + .25 * noise(i * 24 / size, j * 4 / size, 0, 3)
            n = unit(((h(x, y) - h(x + 1, y)) * 1.6, (h(x, y) - h(x, y + 1)) * 1.6, 1))
            line += bytes(int(round(127.5 + 127.5 * v)) for v in n)
        rows.append(bytes(line))
    return rows


# ---- Look ------------------------------------------------------------------------
def materials(s):
    m = s.material
    m("Dragon Hide", (1, 1, 1), .36, .30, clearcoat=.35, clearcoatRoughness=.25)
    m("Limb Hide", (1, 1, 1), .40, .30, clearcoat=.30, clearcoatRoughness=.30)
    m("Bare Skin", (1, 1, 1), .50, .05, clearcoat=.2, clearcoatRoughness=.3)
    m("Dragon Scales", (1, 1, 1), .34, .30, clearcoat=.35, clearcoatRoughness=.22)
    m("Belly Plates", (1, 1, 1), .36, .45, clearcoat=.3, clearcoatRoughness=.25)
    m("Horn", (1, 1, 1), .38, clearcoat=.25, clearcoatRoughness=.3)
    m("Teeth", (1, 1, 1), .22, subsurface=.2, subsurfaceColor=[1, .7, .4])
    m("Tongue", (1, 1, 1), .22, clearcoat=.6, clearcoatRoughness=.12, subsurface=.3, subsurfaceColor=[1, .2, .1])
    m("Dragon Eye", (1, 1, 1), .10, emissive=[1.5, .52, .06], clearcoat=1, clearcoatRoughness=.02)
    m("Slit Pupil", (.002, .002, .002), .1, clearcoat=1, clearcoatRoughness=.02)
    m("Wing Skin", (1, 1, 1), 1, doubleSided=True, emissive=[.34, .34, .34])
    m("Tower Stone", (1, 1, 1), 1)
    m("Fire-lit Stone", (1, 1, 1), 1)
    m("Mortar", (1, 1, 1), .95)
    m("Banner Cloth", (1, 1, 1), .82, doubleSided=True, emissive=[.34, .24, .20])
    m("Old Wood", (.075, .046, .028), .75)
    m("Black Iron", (.022, .021, .022), .45, .85)
    m("Valley Fields", (1, 1, 1), 1, emissive=[VALLEY_TOP] * 3)
    m("River", (.05, .055, .06), .12, .0, emissive=[.17, .085, .045])
    m("Mountain Chains", (0, 0, 0), 1, emissive=[RANGE_TOP] * 3)
    m("Town Walls", (1, 1, 1), .9, emissive=[.050, .036, .030])
    m("Town Roofs", (1, 1, 1), .8, emissive=[.020, .015, .016])
    m("Lit Windows", (.1, .05, .02), .5, emissive=[4.2, 1.9, .55])
    m("Burning Roofs", (.05, .02, .01), .8, emissive=[1.5, .32, .04])
    m("Town Fires", (.0, .0, .0), .8, emissive=[3.4] * 3)
    m("Evening Sky", (0, 0, 0), 1, emissive=[SKY_TOP] * 3, doubleSided=True)
    def texture(material, channel, picture, wrap="repeat"): return {"op": "material.texture", "materialID": material, "channel": channel, "imageID": picture, "settings": {"wrap": wrap}}
    s.tool("build_steps", label="Pictures", steps=[
        texture("Evening Sky", "emissive", "Evening Sky", "clampToEdge"), texture("Wing Skin", "baseColor", "Wing Veins", "clampToEdge"),
        # Only the live view can see the room around the scene. The red part of the gloss picture keeps that room from shining on the wings.
        # It must not be set as "occlusion" too: the realistic view darkens the color of the skin with that.
        texture("Wing Skin", "metallicRoughness", "Wing Gloss", "clampToEdge"), 
        texture("Town Fires", "emissive", "Roof Fire", "clampToEdge"), texture("Valley Fields", "emissive", "Valley Floor", "clampToEdge"), texture("Valley Fields", "metallicRoughness", "Wing Gloss", "clampToEdge"),
        texture("Mountain Chains", "emissive", "Mountain Chains", "clampToEdge"), texture("Mountain Chains", "occlusion", "Wing Gloss", "clampToEdge"),
        texture("Limb Hide", "baseColor", "Limb Color"), texture("Limb Hide", "normal", "Limb Bumps"), texture("Banner Cloth", "baseColor", "Banner", "clampToEdge"),
        texture("Wing Skin", "emissive", "Wing Glow", "clampToEdge"), texture("Banner Cloth", "emissive", "Banner", "clampToEdge"),
        texture("Tower Stone", "baseColor", "Old Stone", "clampToEdge"), texture("Tower Stone", "normal", "Old Stone Relief", "clampToEdge"), texture("Tower Stone", "metallicRoughness", "Old Stone Shine", "clampToEdge"),
        texture("Fire-lit Stone", "baseColor", "Old Stone", "clampToEdge"), texture("Fire-lit Stone", "normal", "Old Stone Relief", "clampToEdge"), texture("Fire-lit Stone", "metallicRoughness", "Old Stone Shine", "clampToEdge"),
        {"op": "material.set", "materialID": "Fire-lit Stone", "settings": {"normalScale": 1.5}},
        texture("Mortar", "baseColor", "Old Mortar", "mirroredRepeat"), texture("Mortar", "normal", "Old Mortar Relief", "mirroredRepeat"),
        texture("Dragon Hide", "baseColor", "Scale Color"), texture("Dragon Hide", "normal", "Scale Bumps"), texture("Horn", "normal", "Horn Rings")])


def dragon(s, made, pictures):
    skin, plates, belly, ridge, _, (hp, hf, head_plates), _, _, arms, _ = made
    def smooth(name, levels): s.modifier(name, "subdivide", levels=levels)
    # Scales are raised from a picture that repeats over the whole skin.
    put(s, "Dragon", relax(skin), "Dragon Hide")
    smooth("Dragon", 3)
    s.tool("modifier_shape", object="Dragon", kind="relief", settings={"image": pictures["Scale Height"], "height": .040, "level": .4, "direction": "outward", "repeats": 1})
    put(s, "Dragon Limbs", relax(arms), "Limb Hide")
    smooth("Dragon Limbs", 2)
    s.tool("modifier_shape", object="Dragon Limbs", kind="relief", settings={"image": pictures["Limb Height"], "height": .018, "level": .4, "direction": "outward", "repeats": 1})
    put(s, "Raised Scales", plates, "Dragon Scales")
    put(s, "Belly Plates", belly, "Belly Plates"); smooth("Belly Plates", 2)
    put(s, "Spine Ridge", ridge, "Horn"); smooth("Spine Ridge", 2)
    ahead = unit(sub(AIM, CAMERA)); right = unit(cross(ahead, (0, 1, 0)))
    put(s, "Tail Spade", tail_spade(CAMERA, right, cross(right, ahead)), "Bare Skin"); smooth("Tail Spade", 2)
    toes, claws, bones = Skin(), Skin(), Skin()
    for k, (_, _, _, paw) in enumerate(FORE): foot(toes, claws, paw, (1, 0, .10 if k == 0 else -.05), .46, ground, size=1.12, seed=k + 1)
    for k, (_, _, _, paw) in enumerate(HIND): foot(toes, claws, paw, (1, 0, .42 if k == 0 else .10), .50, perch(k), size=1.34, seed=k + 5, hook=.8)
    for side in (1, -1): fingers(bones, claws, side)
    put(s, "Dragon Toes", relax(toes), "Bare Skin"); smooth("Dragon Toes", 2)
    put(s, "Wing Bones", bones, "Bare Skin"); smooth("Wing Bones", 2)
    put(s, "Claws", claws, "Horn"); smooth("Claws", 2)
    # One half of the head, mirrored.
    head = Skin()
    for p in hp:
        flesh = smoothstep(.02, .10, p[0]) * (1 if -.42 < p[1] < -.05 else 0) if abs(p[2]) < .19 - .10 * max(0, p[0]) else 0
        color = mix(mix(BLACK, EMERALD, .55), (.16, .022, .018), flesh)
        if p[0] > .30 and not flesh: color = mix(color, mul(BRONZE, .35), smoothstep(.55, 1.0, p[0]) * .6)
        head.point(p, color)
    for f in hf: head.face(f, 0, True)
    for name, m, look, levels in (("Dragon Head", head, "Bare Skin", 1), ("Head Scales", head_plates, "Dragon Scales", 0), ("Horns", horns(), "Horn", 2),
                                  ("Teeth and Tongue", mouth(), ["Teeth", "Tongue"], 1), ("Dragon Eyes", eyes(), ["Dragon Eye", "Slit Pupil", "Bare Skin"], 1)):
        put(s, name, m, look, HEAD_AT, HEAD_TURN)
        s.modifier(name, "mirror", axis="z", bisect=name in ("Dragon Head", "Teeth and Tongue"))
        if levels: smooth(name, levels)
    put(s, "Nose Horns", nose_horns(), "Horn", HEAD_AT, HEAD_TURN); smooth("Nose Horns", 2)
    put(s, "Near Wing", relax(membrane(1, 1)), "Wing Skin"); smooth("Near Wing", 1)
    put(s, "Far Wing", relax(membrane(-1, 2)), "Wing Skin"); smooth("Far Wing", 1)


STONE = ["Tower Stone", "Fire-lit Stone"]


def ruin(s):
    def worn(name, width=.030):
        s.modifier(name, "bevel", width=width, segments=2)
        s.modifier(name, "displace", strength=.030, noiseScale=5.5, octaves=3)
    put(s, "Broken Tower", tower(), STONE); worn("Broken Tower")
    put(s, "Tower Heart", tower_heart(), "Mortar")
    # The rest of the wall shares two pieces.
    for k in (0, 1): put(s, f"Wall {k + 1}", wall_piece(k + 3), STONE, (0, -3.2, 0), (0, 180 * k, 0)); worn(f"Wall {k + 1}")
    n = 2
    for row in range(5):
        for i in range(8):
            if row == 0 and i in (0, 4): continue
            n += 1
            s.instance(f"Wall {(i * 3 + row) % 2 + 1}", f"Wall {n}", (0, -3.2 - 1.2 * row, 0), (0, 45 * i + (0 if row == 0 else 17 * row), 0))
    rng = random.Random(8)
    fallen = [(rng.uniform(-1.9, 1.4), .02, rng.uniform(2.1, 3.0), rng.uniform(.14, .42)) for _ in range(16)] + [(-2.6, 0, 1.9, .55), (-3.0, 0, .9, .4), (1.15, 0, 2.85, .36), (1.9, 0, 2.55, .46), (2.2, .0, 2.0, .3)]
    # The hind feet stand on two flat blocks. Nothing large lies before them.
    clear = lambda x, z: any(x0 - .3 < x < x1 + .3 and z0 - .3 < z < z1 + .3 for x0, x1, z0, z1, _ in PERCHES)
    fallen = [(x, y, z, min(k, .13) if -1.4 < x < .9 and z > 1.9 else k) for x, y, z, k in fallen if not clear(x, z)]
    stones, luck = rubble(fallen), random.Random(3)
    for x0, x1, z0, z1, top in PERCHES:
        flat = ((x0, z0), (x0 + .05, z1 - .06), (x1, z1), (x1 - .03, z0 + .05))
        stones.stone([(x, -.03, z) for x, z in flat] + [(x, top, z) for x, z in flat], luck, (.33, .30, .25))
    put(s, "Fallen Stones", stones, STONE); worn("Fallen Stones", .022)
    small = [(rng.uniform(-3, 2.2), .01, rng.uniform(1.9, 3.3), rng.uniform(.05, .13)) for _ in range(30)]
    small = [q for q in small if hypot(q[0], q[2]) < 3.25 and not clear(q[0], q[2])]
    put(s, "Loose Rubble", rubble(small, 9), STONE); s.modifier("Loose Rubble", "bevel", width=.006, segments=1)
    # A pole leans out over the valley with what is left of the banner.
    a, b = (2.95, .12, 1.95), (5.45, 1.55, 3.0)
    s.mesh("Banner Pole", tube(curve([a, mix(a, b, .5), b], 5), [.055 - .004 * i for i in range(6)], 8), "Old Wood")
    d = unit(sub(b, a)); flat = unit((d[0], 0, d[2]))
    begin = mix(a, b, .50)
    cloth = banner_cloth()
    cloth.points = [add(begin, add(add(mul(d, (p[0] + .62)), (0, p[1] - .06, 0)), mul((-flat[2], 0, flat[0]), p[2]))) for p in cloth.points]
    put(s, "Torn Banner", cloth, "Banner Cloth"); s.modifier("Torn Banner", "subdivide", levels=2)
    s.mesh("Pole Tip", sphere(.085, 12, 8).join(lathe([(.05, 0), (.075, .08), (0, .34)], 10), (0, .04, 0)), "Black Iron", b, (0, 0, -60))


def world(s, chains):
    put(s, "Valley", valley(), "Valley Fields")
    # Each chain is one bent wall with a painted picture, set five times around the valley.
    for k, name in ((2, "Near Mountains"), (1, "Middle Mountains"), (0, "Far Mountains")):
        put(s, name, range_card(k, list(chains[k][1])), "Mountain Chains")
        for i in range(1, 360 // TILE): s.instance(name, f"{name} {i + 1}", (0, 0, 0), (0, TILE * i, 0))
    s.modifier("Valley", "subdivide", levels=1)
    put(s, "Evening Sky", sky_dome(2600, VIEW), "Evening Sky")
    a = (VIEW + 15) * pi / 180
    cx, cz = CAMERA[0] + 420 * cos(a), CAMERA[2] + 420 * sin(a)
    m, fires = town(cx, cz)
    put(s, "Burning Town", m, ["Town Walls", "Town Roofs", "Lit Windows", "Burning Roofs"])
    rng = random.Random(12)
    for k in range(3):
        put(s, f"Town Fire {k + 1}", flame_tongues(k + 2), "Town Fires", fires[k], (0, 40 * k, 0), (1.5, 1.0, .7)[k])
        s.modifier(f"Town Fire {k + 1}", "subdivide", levels=1)
    for k, p in enumerate(fires[3:], 4):
        size = rng.choice((.35, .5, .7, 1.0, 1.5))
        s.instance(f"Town Fire {k % 3 + 1}", f"Town Fire {k}", p, (rng.uniform(-9, 9), rng.uniform(-35, 35), 0), (size * rng.uniform(.9, 1.5), size, size))
    # Fires light the roofs around them from low down.
    for k in range(0, min(len(fires), 9), 3):
        x, y, z = fires[k]
        s.tool("object_add_light", name=f"Roof Glow {k // 3 + 1}", kind="point", position=[x + 2, y + 1.5, z + 3], color=[1, .36, .09], intensity=(1500, 900, 600)[k // 3], range=70, castsShadows=False)
    return fires


MOUTH = move(add(mix((.46, -.11, 0), jaw((.46, -.11, 0)), .5), (.05, .01, 0)))
WAY = unit(turn_only((cos(JAW_OPEN * .42 * pi / 180), -sin(JAW_OPEN * .42 * pi / 180), 0)))


def flames_png(path, rows):
    """Eight bits each for red, green, blue and opacity."""
    def part(tag, data): return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))
    raw = b"".join(b"\x01" + r[:4] + bytes((a - b) & 255 for a, b in zip(r[4:], r)) for r in rows)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", FLAME_W, len(rows), 8, 6, 0, 0, 0)) + part(b"IDAT", zlib.compress(raw, 9)) + part(b"IEND", b""))


def fire(s, temp, picture, town_fires):
    """The breath: sheets of painted flame around the jet, sparks, and a little smoke at its end."""
    path = temp / "flames.png"
    flames_png(path, picture)
    s.tool("image_add", name="Painted Flames", path=str(path))
    steps = [{"op": "material.add", "materialID": "Dragon Flame", "name": "Dragon Flame", "settings": {"baseColor": [0, 0, 0, 1], "roughness": 1, "emissive": [FLAME] * 3, "alphaMode": "blend", "doubleSided": True}}]
    steps += [{"op": "material.texture", "materialID": "Dragon Flame", "channel": c, "imageID": "Painted Flames", "settings": {"wrap": "clampToEdge"}} for c in ("baseColor", "emissive")]
    s.tool("build_steps", label="Dragon Flame", steps=steps)
    out = unit(cross(WAY, (0, 1, 0)))
    turn = euler(WAY, cross(out, WAY), out)
    up, ahead = cross(out, WAY), unit(sub(AIM, CAMERA))
    right = unit(cross(ahead, (0, 1, 0)))
    above = cross(right, ahead)
    def project(p):
        d = sub(add(MOUTH, add(add(mul(WAY, p[0]), mul(up, p[1])), mul(out, p[2]))), CAMERA)
        return dot(d, right) / dot(d, ahead), dot(d, above) / dot(d, ahead)
    for k, (name, m) in enumerate(fire_layers(picture, project).items()):
        shift = .04 * (k - 3)                      # see-through objects are drawn from the farthest to the nearest
        m.points = [(x, y, z - shift) for x, y, z in m.points]
        put(s, name, m, "Dragon Flame", add(MOUTH, mul(out, shift)), turn)
    # Low glow and thin smoke over the largest fires of the town.
    haze = Skin()
    side = unit((-ahead[2], 0, ahead[0]))
    for k, base in enumerate(town_fires[:7]):
        size = (1.5, 1.0, .8, .9, .7, .6, .8)[k]
        for strip, long, wide, lean, fade, near in ((5, 17, 17, .1, .36, 0), (4, 27, 7, .75, .38, 1)):
            rows = []
            for i in range(9):
                q = i / 8
                c = add(add(base, mul(side, long * size * lean * q ** 1.5)), add(mul(ahead, -2 - near), (0, long * size * q - 2.5, 0)))
                rows.append([haze.point(add(c, mul(side, v * wide * size * (.5 + .5 * q))), (1, 1, 1, fade), (.004 + .992 * q, (strip + .5 + v * .485) / STRIPS)) for v in (-1, 0, 1)])
            for a, b in zip(rows, rows[1:]):
                for j in range(2): haze.face((a[j], a[j + 1], b[j + 1], b[j]), 0, True)
    middle = town_fires[0]
    haze.points = [sub(p, middle) for p in haze.points]
    put(s, "Town Smoke", haze, "Dragon Flame", middle)
    s.material("Flying Sparks", (0, 0, 0), 1, emissive=[9, 3.0, .45], doubleSided=True)
    put(s, "Sparks", sparks(), "Flying Sparks", MOUTH, turn)


def lights(s):
    add_ = lambda **k: s.tool("object_add_light", **k)
    a = SUN * pi / 180
    add_(name="Last Sun", kind="directional", position=[60 * cos(a), 14, 60 * sin(a)], target=[0, 0, 0], color=[1, .46, .17], intensity=3.6, castsShadows=True)
    # Lamps under and before the jet. The first is close to the jaws, the others reach the chest, the wing and the stones.
    for name, along, lift, power, far, shadow in (("Fire Light", 1.7, (0, -1.3, .9), 340, 20, True), ("Flame Glow", 4.0, (0, -2.6, 1.4), 1100, 30, False), ("Far Flame", 7.5, (0, -3.0, 1.6), 900, 34, False)):
        add_(name=name, kind="point", position=list(add(MOUTH, add(mul(WAY, along), lift))), color=[1, .36, .085], intensity=power, range=far, castsShadows=shadow)
    s.tool("add_area_light", name="Sky Fill", position=[-2, 13, 17], target=[0, 3, 0], width=14, height=9, color=[.30, .62, .78], intensity=1.1, range=60, castsShadows=False)


def flicker(s):
    """The jet surges and the light on the dragon follows. One second that repeats."""
    s.tool("clip_create", name="Dragon Breath", startFrame=0, endFrame=23, fps=24, terminalKeyFrame=24)
    for f in range(0, 25, 3):
        a = tau * f / 24
        for k, name in enumerate(("Fire Back", "Fire Middle", "Fire Core", "Fire Front")):
            surge = [1 + .022 * sin(a * 2 + k * 1.7), 1 + .045 * sin(a * 3 + k * 2.1), 1 + .045 * cos(a * 2 + k)]
            s.tool("keyframe_insert", object=name, channel="scale", frame=f, value=[round(v, 4) for v in surge], clip="Dragon Breath")
        for name, power in LAMPS: s.tool("keyframe_insert", object=name, channel="lightIntensity", frame=f, value=round(power * (1 + .09 * sin(a * 3) + .06 * sin(a * 5 + 1)), 1), clip="Dragon Breath")


def build(s):
    temp = Path(tempfile.mkdtemp(prefix="macpoly-ember-"))
    made, sky, flames, stones, chains, fields = slow()
    height, color, bumps = made[4]
    faces, faces_relief, faces_shine = stone_rows(stones[:-1], ACROSS, 4.4)
    filling, filling_relief, _ = stone_rows(stones[-1:], 1, 3.0)
    wide, high = CELL_W * ACROSS, CELL_H * DOWN
    pictures = start(s, temp, {"Old Stone": (wide, high, faces), "Old Stone Relief": (wide, high, faces_relief), "Old Stone Shine": (wide, high, faces_shine),
                               "Old Mortar": (256, 256, filling), "Old Mortar Relief": (256, 256, filling_relief),
                               "Evening Sky": (SKY_W, SKY_H, sky), "Mountain Chains": (RANGE_W, sum(CHAIN_ROWS), [row for rows, _ in chains for row in rows]),
                               "Valley Floor": (VALLEY_W, VALLEY_H, fields), "Roof Fire": (64, 64, [bytes(_TONE[int(clamp(v) * 4095)] for c in row for v in c) for row in roof_fire()]),
                               "Limb Height": (240, 496, made[9][0]), "Limb Color": (240, 496, made[9][1]), "Limb Bumps": (240, 496, made[9][2]), "Wing Veins": (512, 512, made[6][0]), "Wing Gloss": (256, 256, made[6][1]), "Wing Glow": (256, 256, made[6][2]), "Banner": (224, 448, made[7]), "Horn Rings": (128, 128, horn_bumps()),
                               "Scale Height": (384, 384, height), "Scale Color": (384, 384, color), "Scale Bumps": (384, 384, bumps)})
    materials(s)
    dragon(s, made, pictures)
    ruin(s)
    town_fires = world(s, chains)
    fire(s, temp, flames, town_fires)
    lights(s)
    s.tool("environment_set", preset="studio", backgroundColor=[.02, .05, .07], exposureStops=0, ambientIntensity=.16, hdriVisibleInBackground=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", exposureStops=-.7, bloomEnabled=True, bloomIntensity=.30, bloomThreshold=1.2, vignetteIntensity=.18, ssaoEnabled=True, ssaoRadius=.35, ssaoIntensity=.9, filmGrain=0)
    s.tool("object_add_camera", name="Hero Camera", position=list(CAMERA), target=list(AIM), focalLengthMM=LENS, setActive=True, farClip=6000, nearClip=.1)
    s.camera = "Hero Camera"
    flicker(s)
    s.spp, s.denoise = 200, False
