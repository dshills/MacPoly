"""A dragon on a broken tower breathes a long stream of fire into the evening."""
import hashlib
import inspect
import json
import os
import pickle
import subprocess
import tempfile
from concurrent.futures import ProcessPoolExecutor
from multiprocessing import get_context
from pathlib import Path
import core
import scenes.parts_emberdragon as parts
from kit import *
from scenes.parts_emberdragon import *
from scenes.parts_hummingbird import _TONE, euler, png

CAMERA, AIM, LENS = (9.6, .95, 20.5), (3.75, 4.25, 0), 37
VIEW = atan2(AIM[2] - CAMERA[2], AIM[0] - CAMERA[0]) * 180 / pi      # the way the camera looks
SUN = VIEW - 13                                                       # the glow stands left of the middle
parts.MIDDLE = VIEW
move = to_world(HEAD_AT, HEAD_X)
turn_only = to_world((0, 0, 0), HEAD_X)
HEAD_Z = unit(cross(HEAD_X, (0, 1, 0)))
HEAD_TURN = euler(HEAD_X, cross(HEAD_Z, HEAD_X), HEAD_Z)


# ---- Slow shapes, made side by side ------------------------------------------------
def make_hide(): return hide()
def make_scutes(): return scutes()
def make_belly(): return belly_plates(body_field())
def make_spines(): return spines(body_field())
def make_tiles(): return scale_pictures()


def make_head():
    f = head_field()
    fine, _ = polygonize(f, (-.80, -.95, -.05), (1.16, .52, .42), .0225)
    points, faces = polygonize(f, (-.80, -.95, -.040 * 2.5), (1.16, .52, .44), .040)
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
    color = vein_picture()
    return [bytes(_TONE[int(clamp(c) * 4095)] for x in range(512) for c in color(x, y)) for y in range(512)]


def make_banner(): return [bytes(_TONE[int(clamp(c) * 4095)] for x in range(224) for c in banner_color((x + .5) / 224, (y + .5) / 448)) for y in range(448)]


def slow():
    """Runs the slow jobs on several cores. EMBER_KEEP names a folder that keeps results between builds while working."""
    jobs = [(job, ()) for job in (make_hide, make_scutes, make_belly, make_spines, make_tiles, make_head, make_veins, make_banner)]
    first = len(jobs)
    jobs += [(make_sky, ((k * 80, k * 80 + 80),)) for k in range(SKY_H // 80)]
    keep = os.environ.get("EMBER_KEEP")
    text = inspect.getsource(parts)
    out, waiting = {}, []
    for i, (job, args) in enumerate(jobs):
        # The sky depends only on the end of the parts file, the dragon only on its start.
        at = text.index("SUN_WAY = 0.0")
        source = text[at:] + f"{VIEW} {SUN} {SKY_W}" if job is make_sky else text[text.index("# ---- The broken tower"):at] if job is make_banner else text[:text.index("# ---- The broken tower")]
        key = hashlib.sha256((source + inspect.getsource(job) + repr(args)).encode()).hexdigest()[:20]
        path = Path(keep) / f"{job.__name__}-{key}.pickle" if keep else None
        if path and path.exists(): out[i] = pickle.loads(path.read_bytes())
        else: waiting.append((i, job, args, path))
    if waiting:
        with ProcessPoolExecutor(6, mp_context=get_context("fork")) as pool:
            for (i, job, args, path), done in [(w, pool.submit(w[1], *w[2])) for w in waiting]:
                out[i] = done.result()
                if path: path.parent.mkdir(exist_ok=True, parents=True); path.write_bytes(pickle.dumps(out[i]))
    return [out[i] for i in range(first)], [row for i in range(first, len(jobs)) for row in out[i]]


def start(s, temp, pictures):
    """Begin from a small project that holds the pictures, because a relief names its picture by an ID made on import."""
    calls = [("scene_new", {"template": "empty", "name": "Ember Dragon"})]
    for name, (width, height, rows) in pictures.items():
        path = temp / f"{name}.png"
        png(path, width, height, rows)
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
            n = unit(((h(x, y) - h(x + 1, y)) * 1.6, (h(x, y + 1) - h(x, y)) * 1.6, 1))
            line += bytes(int(round(127.5 + 127.5 * v)) for v in n)
        rows.append(bytes(line))
    return rows


# ---- Look ------------------------------------------------------------------------
def materials(s):
    m = s.material
    m("Dragon Hide", (1, 1, 1), .36, .30, clearcoat=.35, clearcoatRoughness=.25)
    m("Bare Skin", (1, 1, 1), .50, .05, clearcoat=.2, clearcoatRoughness=.3)
    m("Dragon Scales", (1, 1, 1), .34, .30, clearcoat=.35, clearcoatRoughness=.22)
    m("Belly Plates", (1, 1, 1), .36, .45, clearcoat=.3, clearcoatRoughness=.25)
    m("Horn", (1, 1, 1), .38, clearcoat=.25, clearcoatRoughness=.3)
    m("Teeth", (1, 1, 1), .22, subsurface=.2, subsurfaceColor=[1, .7, .4])
    m("Tongue", (1, 1, 1), .22, clearcoat=.6, clearcoatRoughness=.12, subsurface=.3, subsurfaceColor=[1, .2, .1])
    m("Dragon Eye", (1, 1, 1), .10, emissive=[1.5, .52, .06], clearcoat=1, clearcoatRoughness=.02)
    m("Slit Pupil", (.002, .002, .002), .1, clearcoat=1, clearcoatRoughness=.02)
    m("Wing Skin", (1, 1, 1), .46, doubleSided=True, subsurface=.45, subsurfaceColor=[1, .30, .08])
    m("Tower Stone", (1, 1, 1), .86)
    m("Mortar", (.050, .046, .042), .95)
    m("Banner Cloth", (1, 1, 1), .82, doubleSided=True, subsurface=.4, subsurfaceColor=[1, .16, .08])
    m("Old Wood", (.075, .046, .028), .75)
    m("Black Iron", (.022, .021, .022), .45, .85)
    m("Valley Fields", (1, 1, 1), .95, emissive=[.010, .013, .014])
    m("River", (.05, .055, .06), .12, .0, emissive=[.36, .17, .085])
    m("Near Mountains", (1, 1, 1), .95, emissive=[.024, .034, .040])
    m("Middle Mountains", (1, 1, 1), .95, emissive=[.078, .074, .078])
    m("Far Mountains", (1, 1, 1), .95, emissive=[.24, .145, .112])
    m("Town Walls", (1, 1, 1), .9, emissive=[.020, .013, .010])
    m("Town Roofs", (1, 1, 1), .8)
    m("Lit Windows", (.1, .05, .02), .5, emissive=[4.2, 1.9, .55])
    m("Burning Roofs", (.05, .02, .01), .8, emissive=[3.4, .85, .12])
    m("Town Fires", (.0, .0, .0), .8, emissive=[6.0, 1.9, .30])
    m("Evening Sky", (0, 0, 0), 1, emissive=[SKY_TOP] * 3, doubleSided=True)
    def texture(material, channel, picture, wrap="repeat"): return {"op": "material.texture", "materialID": material, "channel": channel, "imageID": picture, "settings": {"wrap": wrap}}
    s.tool("build_steps", label="Pictures", steps=[
        texture("Evening Sky", "emissive", "Evening Sky", "clampToEdge"), texture("Wing Skin", "baseColor", "Wing Veins", "clampToEdge"),
        texture("Banner Cloth", "baseColor", "Banner", "clampToEdge"),
        texture("Dragon Hide", "baseColor", "Scale Color"), texture("Dragon Hide", "normal", "Scale Bumps"), texture("Horn", "normal", "Horn Rings")])


def dragon(s, made, pictures):
    skin, plates, belly, ridge, _, (hp, hf, head_plates), _, _ = made
    def smooth(name, levels): s.modifier(name, "subdivide", levels=levels)
    # Scales are raised from a picture that repeats over the whole skin.
    put(s, "Dragon", relax(skin), "Dragon Hide")
    smooth("Dragon", 3)
    s.tool("modifier_shape", object="Dragon", kind="relief", settings={"image": pictures["Scale Height"], "height": .040, "level": .4, "direction": "outward", "repeats": 1})
    put(s, "Raised Scales", plates, "Dragon Scales")
    put(s, "Belly Plates", belly, "Belly Plates"); smooth("Belly Plates", 2)
    put(s, "Spine Ridge", ridge, "Horn"); smooth("Spine Ridge", 2)
    toes, claws, bones = Skin(), Skin(), Skin()
    for k, (_, _, _, paw) in enumerate(FORE): foot(toes, claws, paw, (1, 0, .10 if k == 0 else -.05), .46, ground, size=1.12, seed=k + 1)
    for k, (_, _, _, paw) in enumerate(HIND): foot(toes, claws, paw, (1, 0, .35 if k == 0 else -.3), .50, ground, size=1.2, seed=k + 5)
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


def ruin(s):
    def worn(name): s.modifier(name, "bevel", width=.026, segments=2)
    put(s, "Broken Tower", tower(), "Tower Stone"); worn("Broken Tower")
    s.mesh("Tower Heart", tower_heart(), "Mortar")
    # The rest of the wall shares two pieces.
    for k in (0, 1): put(s, f"Wall {k + 1}", wall_piece(k + 3), "Tower Stone", (0, -3.2, 0), (0, 180 * k, 0)); worn(f"Wall {k + 1}")
    n = 2
    for row in range(5):
        for i in range(8):
            if row == 0 and i in (0, 4): continue
            n += 1
            s.instance(f"Wall {(i * 3 + row) % 2 + 1}", f"Wall {n}", (0, -3.2 - 1.2 * row, 0), (0, 45 * i + (0 if row == 0 else 17 * row), 0))
    rng = random.Random(8)
    fallen = [(rng.uniform(-1.9, 1.4), .02, rng.uniform(2.1, 3.0), rng.uniform(.14, .42)) for _ in range(16)] + [(-2.6, 0, 1.9, .55), (-3.0, 0, .9, .4), (.2, 0, 2.75, .5), (1.9, 0, 2.55, .46), (2.2, .0, 2.0, .3)]
    put(s, "Fallen Stones", rubble(fallen), "Tower Stone"); worn("Fallen Stones")
    # A pole leans out over the valley with what is left of the banner.
    a, b = (2.95, .12, 1.95), (5.45, 1.55, 3.0)
    s.mesh("Banner Pole", tube(curve([a, mix(a, b, .5), b], 5), [.055 - .004 * i for i in range(6)], 8), "Old Wood")
    d = unit(sub(b, a)); flat = unit((d[0], 0, d[2]))
    begin = mix(a, b, .50)
    cloth = banner_cloth()
    cloth.points = [add(begin, add(add(mul(d, (p[0] + .62)), (0, p[1] - .06, 0)), mul((-flat[2], 0, flat[0]), p[2]))) for p in cloth.points]
    put(s, "Torn Banner", cloth, "Banner Cloth"); s.modifier("Torn Banner", "subdivide", levels=2)
    s.mesh("Pole Tip", sphere(.085, 12, 8).join(lathe([(.05, 0), (.075, .08), (0, .34)], 10), (0, .04, 0)), "Black Iron", b, (0, 0, -60))


def world(s):
    put(s, "Valley", valley(), "Valley Fields")
    put(s, "Near Mountains", range_(900, 190, -70, 5, color=(.012, .022, .022), snow=0), "Near Mountains")
    put(s, "Middle Mountains", range_(1500, 380, -75, 11, color=(.025, .036, .044), snow=.35), "Middle Mountains")
    put(s, "Far Mountains", range_(2100, 640, -80, 23, color=(.05, .05, .055), snow=.5), "Far Mountains")
    for name, size, rough in (("Near Mountains", 14, .055), ("Middle Mountains", 20, .036), ("Far Mountains", 20, .025)):
        s.modifier(name, "subdivide", levels=1)
        s.modifier(name, "displace", strength=size, noiseScale=rough, octaves=5)
    s.modifier("Valley", "subdivide", levels=1)
    put(s, "Evening Sky", sky_dome(2600, VIEW), "Evening Sky")
    a = (VIEW + 15) * pi / 180
    cx, cz = CAMERA[0] + 420 * cos(a), CAMERA[2] + 420 * sin(a)
    m, fires = town(cx, cz)
    put(s, "Burning Town", m, ["Town Walls", "Town Roofs", "Lit Windows", "Burning Roofs"])
    put(s, "Town Fire 1", flame_tongues(), "Town Fires", fires[0])
    for k, p in enumerate(fires[1:], 2): s.instance("Town Fire 1", f"Town Fire {k}", p, (0, 70 * k, 0), .7 + .16 * (k % 4))
    s.tool("object_add_light", name="Town Glow", kind="point", position=[cx, land(cx, cz) + 26, cz], color=[1, .40, .12], intensity=2600, range=170, castsShadows=False)


MOUTH = move(add(mix((.46, -.11, 0), jaw((.46, -.11, 0)), .5), (.05, .01, 0)))
WAY = unit(turn_only((cos(JAW_OPEN * .42 * pi / 180), -sin(JAW_OPEN * .42 * pi / 180), 0)))


def fire(s):
    u, v = frame(WAY)
    def at(r, along, i, n): return add(add(MOUTH, mul(WAY, along)), add(mul(u, r * cos(tau * i / n)), mul(v, r * sin(tau * i / n))))
    disc = Mesh()
    middle = disc.point(MOUTH)
    ring = [disc.point(at(.2, 0, i, 20)) for i in range(20)]
    for i in range(20): disc.face((middle, ring[i], ring[(i + 1) % 20]))
    # A hidden throat sends the gas forward.
    throat = Mesh()
    rows = [[throat.point(at(r, y, i, 16)) for i in range(16)] if r else [throat.point(at(0, y, 0, 16))] * 16 for r, y in ((0, -.45), (.42, -.45), (.42, .35), (.27, .35), (.24, -.2), (0, -.2))]
    for a, b in zip(rows, rows[1:]):
        for i in range(16): throat.face(tuple(dict.fromkeys((a[i], b[i], b[(i + 1) % 16], a[(i + 1) % 16])))[::-1])
    s.mesh("Fire Source", disc, "Mortar")
    s.mesh("Throat", throat, "Mortar")
    size = (10.0, 5.2, 4.0)
    s.tool("scene_volume", action="add", kind="fire", name="Dragon Fire", position=list(add(MOUTH, (size[0] / 2 - .75, .6, 1.2))), size=list(size), cells=74, startFrame=0, endFrame=25,
           emitters=[{"object": "Fire Source", "smoke": 20, "heat": 400, "fuel": 900, "speed": 82}], obstacles=["Throat"], openSides=["left", "right", "bottom", "top", "back", "front"],
           buoyancy=27, swirl=.7, turbulence=15, cooling=.7, fade=.5, burn=2.0, density=2.4, glow=16, temperature=2000, flameDetail=.8, color=[.20, .17, .16], seed=5)
    s.tool("volume_bake", action="run", object="Dragon Fire")
    s.tool("objects_edit", objects=["Fire Source", "Throat"], visible=False, renderVisible=False)


def lights(s):
    add_ = lambda **k: s.tool("object_add_light", **k)
    a = SUN * pi / 180
    add_(name="Last Sun", kind="directional", position=[60 * cos(a), 14, 60 * sin(a)], target=[0, 0, 0], color=[1, .46, .17], intensity=6, castsShadows=True)
    p = add(MOUTH, add(mul(WAY, 1.9), (0, .1, .75)))
    add_(name="Fire Light", kind="point", position=list(p), color=[1, .42, .12], intensity=130, range=18, castsShadows=True)
    p = add(MOUTH, add(mul(WAY, 5), (0, .9, .8)))
    add_(name="Flame Glow", kind="point", position=list(p), color=[1, .38, .10], intensity=170, range=24, castsShadows=False)
    s.tool("add_area_light", name="Sky Fill", position=[-2, 13, 17], target=[0, 3, 0], width=14, height=9, color=[.30, .62, .78], intensity=1.6, range=60, castsShadows=False)


def build(s):
    temp = Path(tempfile.mkdtemp(prefix="macpoly-ember-"))
    made, sky = slow()
    height, color, bumps = made[4]
    pictures = start(s, temp, {"Evening Sky": (SKY_W, SKY_H, sky), "Wing Veins": (512, 512, made[6]), "Banner": (224, 448, made[7]), "Horn Rings": (128, 128, horn_bumps()),
                               "Scale Height": (384, 384, height), "Scale Color": (384, 384, color), "Scale Bumps": (384, 384, bumps)})
    materials(s)
    dragon(s, made, pictures)
    ruin(s)
    world(s)
    fire(s)
    lights(s)
    s.tool("environment_set", preset="studio", backgroundColor=[.02, .05, .07], exposureStops=0, ambientIntensity=.16, hdriVisibleInBackground=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", bloomEnabled=True, bloomIntensity=.30, bloomThreshold=1.2, vignetteIntensity=.18, ssaoEnabled=True, ssaoRadius=.35, ssaoIntensity=.9, filmGrain=0)
    s.tool("object_add_camera", name="Hero Camera", position=list(CAMERA), target=list(AIM), focalLengthMM=LENS, setActive=True, farClip=6000, nearClip=.1)
    s.camera = "Hero Camera"
    s.tool("clip_create", name="Dragon Breath", startFrame=0, endFrame=25, fps=24)
    s.usdz_animation = False
    s.frame = 24
    s.spp, s.denoise = 260, False
