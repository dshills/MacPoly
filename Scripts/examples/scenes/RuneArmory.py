"""Eight weapons by one smith, their runes glowing cold blue in a stone chamber lit by a forge."""
import subprocess

from kit import *
from scenes.parts_runearmory import *
from scenes.parts_runearmory import tile, save
from scenes.parts_lanternexplorer import Tint, put
from scenes.parts_blacksmithforge import anvil, tongs

FRAMES = 180  # six seconds
FLOOR, BACK, SIDE, ROOF = -.16, -1.80, 5.3, 4.9  # the chamber
SKY = unit((.24, 1.0, .36))  # toward the opening in the roof
HEARTH = 2.3  # where the forge stands along the left wall
GLOW = {"Greatsword": 3.4, "Saber": 3.4, "Battle Axe": 3.2, "War Hammer": 3.0, "Spear": 3.4, "Bow": 3.2, "Quiver": 3.0, "Staff": 3.4, "Crystal": 6.2, "Shield": 3.0}


def weapons(s):
    """The rack, the weapons and the one picture set they share."""
    parts = {name: settle(make()) for name, make in WEAPONS.items()}
    parts["Weapon Rack"] = settle(rack())
    charts = []
    for name, part in parts.items():
        for cell in survey(part, .30 if name == "Weapon Rack" else .10):
            if cell.chart not in charts: charts.append(cell.chart)
    for chart in charts: chart.cells = [cell for cell in chart.cells if cell.at]
    pack(charts)
    for name, data in zip(("Color", "Relief", "Gloss", "Glow"), paint(charts, lambda text: print(text, flush=True))):
        path = s._temp / f"Armory {name}.png"
        save(path, data)
        if name in ("Color", "Gloss"):  # saved small
            small = path.with_suffix(".jpg")
            subprocess.run(["/usr/bin/sips", "-s", "format", "jpeg", "-s", "formatOptions", "84" if name == "Color" else "74", str(path), "--out", str(small)], check=True, capture_output=True)
            path = small
        s.tool("image_add", path=str(path), name=f"Armory {name}")
    for name, part in parts.items():
        glowing = name in GLOW
        material = f"{name} Surface"
        s.material(material, (1, 1, 1), 1, 1, **({"emissive": [GLOW[name]] * 3} if glowing else {}))
        s.tool("build_steps", label=f"Pictures of {name}", steps=[{"op": "material.texture", "materialID": material, "channel": channel, "imageID": f"Armory {image}"}
               for channel, image in (("baseColor", "Color"), ("normal", "Relief"), ("metallicRoughness", "Gloss"), ("occlusion", "Gloss"), ("emissive", "Glow")) if glowing or channel != "emissive"])
        at, turn = HANGS.get(name, ((0, 0, 0), (0, 0, 0)))
        add_part(s, name, part, material, at, turn)
    s.tool("object_reparent", object="Crystal", parent="Staff", preserveWorld=True)


def game_ready(s):
    """Detail levels and collision shapes."""
    levels = [{"triangles": .5, "below": .30}, {"triangles": .25, "below": .12}]
    for name in WEAPONS:
        if name != "Crystal": s.tool("game_asset_set", objects=[name], levels=levels, collision=[{"shape": "convex"}])
    boxes = [((x, .82, 0), (.30, 1.64, .30)) for x in (-ENDS, ENDS)] + [((x, .08, 0), (.34, .17, .94)) for x in (-ENDS, ENDS)]
    boxes += [((0, .185, 0), (3.9, .24, .24)), ((0, .50, 0), (3.9, .22, .30)), ((0, 1.29, -.068), (3.9, .26, .17))]
    s.tool("game_asset_set", objects=["Weapon Rack"], levels=levels, collision=[{"shape": "box", "center": list(c), "size": list(z)} for c, z in boxes])


def runes(s):
    """A slow wave of light runs along the rack, and the crystal floats and turns."""
    s.tool("clip_create", name="Runes", fps=30, startFrame=0, endFrame=FRAMES - 1, terminalKeyFrame=FRAMES)
    steps = []
    for name, power in GLOW.items():
        phase = HANGS[name][0][0] / 3.33 * .40  # from left to right, with the middle of the rack brightest at the start
        for k in range(25):
            wave = .5 + .5 * cos(tau * (k / 24 - phase))
            value = lerp(1.1 if name == "Crystal" else .5, power * 1.24, wave ** 1.4)
            for color in ("Red", "Green", "Blue"):
                steps.append({"op": "curve.edit", "operation": "insert", "clipID": "Runes", "ownerID": f"{name} Surface", "channel": f"emission{color}", "frame": round(FRAMES * k / 24), "value": round(value, 4), "interpolation": "linear"})
    for i in range(0, len(steps), 390): s.tool("build_steps", label="Rune light", steps=steps[i:i + 390])
    for k in range(13):
        s.tool("keyframe_insert", clip="Runes", object="Crystal", channel="translation", frame=FRAMES // 12 * k, value=[0, round(.028 * sin(tau * k / 12), 5), 0])
        s.tool("keyframe_insert", clip="Runes", object="Crystal", channel="rotation", frame=FRAMES // 12 * k, value=[0, 30 * k, 0])
        wave = .5 + .5 * cos(tau * (k / 12 - .20))
        for light, most in (("Stage Crystal Light", 2.4), ("Stage Crystal Halo", 5.5)): s.tool("keyframe_insert", clip="Runes", object=light, channel="lightIntensity", frame=FRAMES // 12 * k, value=round(most * (.30 + .70 * wave), 4))
    s.tool("animation_clip", clip="Runes", activate=True)


def stone_pictures(s):
    """Worn stone that repeats without a seam: color, relief and gloss."""
    n = 512
    big, small, chips = tile(11, 4, 32), tile(12, 32, 256), tile(13, 16, 64)
    tall = [.55 * big[i] + .20 * small[i] - .55 * max(0, chips[i] - .66) for i in range(n * n)]
    color, relief, gloss = bytearray(), bytearray(), bytearray()
    for j in range(n):
        for i in range(n):
            o = j * n + i
            v = .52 + .40 * big[o] + .16 * (small[o] - .5) - .5 * max(0, chips[o] - .66)
            v = int(255 * clamp(v) ** (1 / 2.2)); color += bytes((v, v, v))
            x, y = (tall[j * n + i - 1 if i else o + n - 1] - tall[o + 1 if i < n - 1 else o - i]) * 5, (tall[(j - 1) % n * n + i] - tall[(j + 1) % n * n + i]) * 5
            relief += bytes(int(127.5 + 127.5 * q + .5) for q in unit((x, y, 1)))
            gloss += bytes((255, int(255 * clamp(.72 + .55 * (big[o] - .5) + .5 * max(0, chips[o] - .62))), 0))
    for name, data in (("Color", color), ("Relief", relief), ("Gloss", gloss)):
        path = s._temp / f"Stone {name}.png"
        save(path, bytes(data), n)
        s.tool("image_add", path=str(path), name=f"Stone {name}")
    for material, tint, rough, deep in (("Stage Back Stone", (.013, .020, .034), 1.0, .8), ("Stage Wall Stone", (.046, .052, .066), 1.0, .8), ("Stage Floor Stone", (.050, .058, .078), .66, .24)):
        s.material(material, tint, rough)
        s.tool("build_steps", label=material, steps=[*({"op": "material.texture", "materialID": material, "channel": k, "imageID": f"Stone {v}"} for k, v in (("baseColor", "Color"), ("normal", "Relief"), ("metallicRoughness", "Gloss"))),
                                                     {"op": "material.set", "materialID": material, "settings": {"normalScale": deep, **({} if "Floor" in material else {"ior": 1.22})}}])


def toned(mesh, shade):
    """Give stones a tone each from their slot, and darken them by place."""
    m = Tint(); tones = ((1.0, .98, .95), (.80, .82, .88), (.62, .64, .70), (.40, .40, .43))
    ids = {}
    for f, slot, smooth in zip(mesh.faces, mesh.slots, mesh.smooth):
        q = []
        for i in f:
            if (i, slot) not in ids:
                p = mesh.points[i]; m.now = mul(tones[slot % 4], shade(*p)); ids[i, slot] = m.point(p)
            q.append(ids[i, slot])
        m.face(q, 0, False)
    return m


def chamber(s):
    stone_pictures(s)
    foot = lambda x, y, z: .45 + .55 * smoothstep(FLOOR, FLOOR + .9, y)
    wall = lambda wide, seed, opening=None, shade=lambda x, y, z: .45 + .55 * smoothstep(0, .9, y): toned(stone_wall(wide, ROOF - FLOOR, .45, .70, 1.40, .018, .030, seed, opening, 3), shade)
    put(s, "Stage Back Wall", wall(2 * SIDE + .4, 3, None, lambda x, y, z: .22 + .78 * exp(-(x / 2.5) ** 2 - ((y - 1.5) / 1.35) ** 2) + .9 * smoothstep(3.3, 3.9, x)), "Stage Back Stone", (0, FLOOR, BACK - .17), tile=.42)
    deep = 8.2
    middle = BACK + deep / 2
    put(s, "Stage Left Wall", wall(deep, 4, lambda a, b, c, d: abs((a + b) / 2 - (middle - HEARTH)) < 1.15 and c < 1.6), "Stage Wall Stone", (-SIDE - .17, FLOOR, middle), (0, 90, 0), tile=.42)
    put(s, "Stage Right Wall", wall(deep, 5), "Stage Wall Stone", (SIDE + .17, FLOOR, middle), (0, -90, 0), tile=.42)
    put(s, "Stage Floor", toned(paving(2 * SIDE + .2, 9.4, 1.15, .014, .10, 6, .014, 3), lambda x, y, z: 1), "Stage Floor Stone", (0, FLOOR, BACK + 4.7), tile=.45)
    put(s, "Stage Dais", toned(paving(5.5, 2.5, .84, .012, .17, 9, .020, 2), lambda x, y, z: 1), "Stage Floor Stone", (0, 0, .16), tile=.45)
    # Pillars, and an arch around the hearth.
    m = Mesh()
    def pillar(x, z):
        for y, h, w, b in ((0, .34, .74, .05), (.34, .16, .62, .04), (.50, ROOF - FLOOR - 1.0, .48, .07), (ROOF - FLOOR - .50, .18, .62, .04), (ROOF - FLOOR - .32, .40, .74, .05)): m.join(box(w, h, w, b, 1), (x, FLOOR + y, z))
    for x in (-3.12, 3.12): pillar(x, BACK + .24)
    for x, z in ((-SIDE + .2, .35), (-SIDE + .2, 4.35), (SIDE - .2, .35), (SIDE - .2, 2.6), (SIDE - .2, 4.85)): pillar(x, z)
    for i in range(9):  # the arch of the hearth
        a = pi * (i + .5) / 9
        m.join(box(.50, .44, .46, .04, 1), (-SIDE + .10, FLOOR + .92 + 1.06 * sin(a) - .10, HEARTH + 1.06 * cos(a)), (90 - a * 180 / pi, 0, 0))
    for z in (-1.13, 1.13): m.join(box(.50, .95, .46, .04, 1), (-SIDE + .10, FLOOR, HEARTH + z))
    m.join(box(.70, .42, 2.0, .05, 1), (-SIDE - .10, FLOOR, HEARTH))
    put(s, "Stage Pillars", toned(m, foot), "Stage Wall Stone", tile=.5)
    # The roof, with an opening for the shaft of light, and the dark inside of the hearth.
    m = Mesh()
    a, b, d, w = -3.4, 5.2, .14, SIDE + .4  # the opening is wide, so its edge falls outside the picture
    for x0, x1, z0, z1 in ((-w, w, BACK - .4, d), (-w, a, d, 6.6), (b, w, d, 6.6)): m.join(box(x1 - x0, .3, z1 - z0), ((x0 + x1) / 2, ROOF - .02, (z0 + z1) / 2))
    for sign_ in (-1, 1): m.join(box(.16, 3.0, 1.6), (-SIDE - .16, FLOOR, HEARTH + 2.02 * sign_))
    m.join(box(.16, 1.14, 3.0), (-SIDE - .16, FLOOR + 1.86, HEARTH))
    for q, at in (((.1, 2.0, 2.6), (-SIDE - .95, FLOOR, HEARTH)), ((.9, .1, 2.6), (-SIDE - .5, FLOOR + 1.9, HEARTH)), ((.9, 2.0, .1), (-SIDE - .5, FLOOR, HEARTH - 1.2)), ((.9, 2.0, .1), (-SIDE - .5, FLOOR, HEARTH + 1.2))): m.join(box(*q), at)
    put(s, "Stage Roof and Hearth", toned(m, lambda *p: .5), "Stage Wall Stone", tile=.42)
    m, rng = Tint(), random.Random(5)
    for i in range(42):
        m.now = mix((.9, .10, .01), (5.0, 1.6, .25), rng.random() ** 1.6)
        m.join(rock(rng.uniform(.09, .17), i, 3, .4, .7), (-SIDE - .25 + rng.uniform(-.42, .25), FLOOR + .42 + rng.uniform(0, .14), HEARTH + rng.uniform(-.80, .80)))
    for i in range(13):  # tongues of flame, tall in the middle, each with a bright heart
        z, bend, front = (i - 6) * .105 + rng.uniform(-.03, .03), rng.uniform(0, tau), rng.uniform(-.16, .10)
        h, a = (.98 - 1.05 * abs(z) + rng.uniform(-.16, .10)) * .95, rng.uniform(.085, .13)
        for k, (color, size, tall) in enumerate((((3.0, .7, .08), 1, 1), ((6.5, 2.0, .3), .62, .60))):
            m.now, at = color, len(m.points)
            m.join(lathe([(0, 0), (a * size * .8, h * tall * .10), (a * size, h * tall * .24), (a * size * .80, h * tall * .45), (a * size * .46, h * tall * .68), (a * size * .18, h * tall * .87), (0, h * tall)], 8))
            for n in range(at, len(m.points)):
                p = m.points[n]; t = p[1] / h
                m.points[n] = (-SIDE - .32 + front + .10 * k + p[0], FLOOR + .46 + p[1], HEARTH + z + p[2] + .16 * h * t * sin(3.6 * t + bend))
    glowing(s, "Stage Embers", m)


def glowing(s, name, m):
    """Things that shine by themselves, in three strengths."""
    out, slots, ids = Mesh(), {}, {}
    for f in m.faces:
        k = min(2, int(m.colors[f[0]][0] / 2.4))
        slot = slots.setdefault(k, len(slots))
        q = []
        for i in f:
            if (i, k) not in ids: ids[i, k] = out.point(m.points[i])
            q.append(ids[i, k])
        out.face(q, slot, True)
    for k in slots: s.material(f"{name} {k + 1}", (.02, .01, .01), .9, emissive=[(1.1, .12, .012), (3.6, .80, .09), (6.2, 1.9, .28)][k])
    put(s, name, out, [f"{name} {k + 1}" for k in slots])


def workbench(s):
    """The smith's corner on the right: a bench, two unfinished blades, tongs on the wall and an anvil with hot steel."""
    s.material("Stage Bench Wood", (.044, .027, .016), .80); s.material("Stage Raw Steel", (.105, .125, .155), .46, .75)
    s.material("Stage Hot Steel", (.10, .03, .01), .6, emissive=[3.4, .62, .06]); s.material("Stage Lamp Glass", (.2, .08, .02), .5, emissive=[4.2, 1.7, .42])
    def blank(rows):
        """An unfinished blade along Y from rows of (y, half width, half depth)."""
        return loft(Mesh(), [(0, y) for y, _, _ in rows], [[(-w, 0), (-w * .55, d), (w * .55, d), (w, 0), (w * .55, -d), (-w * .55, -d)] for _, w, d in rows])
    sword = lambda: blank([(-.17, .011, .006), (0, .014, .007), (.004, .044, .010), (.62, .038, .009), (.84, .001, .002)])
    m = Mesh()
    for k in range(4): m.join(box(1.46, .065, .148, .010, 1), (0, .80, -.225 + k * .150))  # planks of the top
    for x in (-.62, .62):
        for z in (-.20, .20): m.join(box(.10, .80, .10, .012, 1), (x, 0, z))
        m.join(box(.07, .08, .40, .01, 1), (x, .16, 0))
    m.join(box(1.30, .045, .42, .01, 1), (0, .24, 0)); m.join(box(1.40, .10, .05, .012, 1), (0, 1.62, -.36))
    m.join(cylinder(.25, .52, 14, .23, .02), (-.62, 0, 1.05))  # the block below the anvil
    steel = Mesh().join(anvil(), (-.62, .52, 1.05), (0, 24, 0), slot=0)
    for x, turn, wide in ((-.36, 4, .05), (-.05, -3, .06), (.24, 5, .045)):
        steel.join(tongs(.48, wide), (x, 1.62, -.315), (0, 0, turn)); steel.join(cylinder(.010, .07, 8), (x, 1.632, -.335), (90, 0, 0))
    flat = lambda piece, yaw: Mesh().join(Mesh().join(piece, rot=(90, 0, 0)), rot=(0, yaw, 0))
    steel.join(flat(sword(), 68), (-.16, .877, .10)); steel.join(sword(), (.56, 1.035, -.10), (-14, 0, 3))
    for y, r_ in ((.865, .075), (1.085, .070)): steel.join(cylinder(r_, .022, 8), (-.50, y, -.02))
    for k in range(4): steel.join(cylinder(.006, .21, 5), (-.50 + .062 * cos(tau * k / 4), .880, -.02 + .062 * sin(tau * k / 4)))
    on_anvil = (-.66, .874, .78)
    steel.join(flat(blank([(-.12, .012, .008), (.10, .032, .011), (.24, .031, .010)]), 14), on_anvil)
    glow = flat(blank([(.24, .031, .010), (.50, .028, .009), (.62, .010, .004)]), 14); glow = Mesh().join(glow, on_anvil)
    lamp = Mesh().join(cylinder(.045, .17, 8, .038), (-.50, .888, -.02))
    place = ((SIDE - .40, FLOOR, 1.48), (0, -90, 0))
    for name, mesh, material in (("Bench", m, "Bench Wood"), ("Tools", steel, "Raw Steel"), ("Hot Blade", glow, "Hot Steel"), ("Lamp", lamp, "Lamp Glass")): put(s, f"Stage {name}", mesh, f"Stage {material}", *place)


def light_shaft(s):
    """Thin sheets of light under the opening, and dust that hangs in them."""
    for name, glow in (("Stage Light Shaft", [.36, .62, .78]),):
        ident = str(uuid.uuid5(uuid.NAMESPACE_URL, s.name + name))
        s.tool("automation_run", request=json.dumps({"version": 1, "label": name, "commands": [
            {"op": "material.add", "materialID": ident, "name": name, "settings": {"baseColor": [0, 0, 0, 1], "roughness": 1, "ior": 1.0, "emissive": glow, "alphaMode": "blend", "doubleSided": True}}]}))
    m, down, side = Tint(), mul(SKY, -1), unit(cross(SKY, (0, .3, 1)))
    rng = random.Random(8)
    for k, (x, z, wide, power) in enumerate(((-1.35, -.95, 1.1, .085), (-.35, -1.05, 1.5, .10), (.85, -.90, 1.2, .085), (1.75, -1.10, .8, .07), (.25, .75, 1.7, .030), (-1.55, .60, .9, .026))):
        fade, rows = (0, .5, 1, .75, .95, .45, 0), []
        for j in range(8):
            t, row = j / 7, []
            for i in range(7):
                m.now = (1, 1, 1, power * fade[i] * sin(pi * min(1, .05 + .95 * t ** .8)) * (0 if j in (0, 7) else 1))
                p = add(add((x, .9, z), mul(SKY, 4.2 * (1 - t) - .5)), mul(side, wide * (i / 6 - .5) * (.8 + .5 * t)))
                row.append(m.point(p))
            rows.append(row)
        for a, b in zip(rows, rows[1:]):
            for i in range(6): m.face((a[i], a[i + 1], b[i + 1], b[i]), 0, True)
    put(s, "Stage Light Shaft", m, "Stage Light Shaft")
    s.material("Stage Dust", (.5, .6, .65), .8, emissive=[.55, .80, .92])
    s.material("Stage Sparks", (.2, .05, .01), .8, emissive=[5.0, 1.5, .22])
    dust = Mesh()
    def mote(m, p, r):
        i = [m.point(add(p, mul(q, r))) for q in ((1, 1, 1), (-1, -1, 1), (-1, 1, -1), (1, -1, -1))]
        for f in ((0, 2, 1), (0, 1, 3), (0, 3, 2), (1, 2, 3)): m.face(tuple(i[k] for k in f), 0, True)
    for _ in range(90):
        t = rng.uniform(-.6, 2.6); mote(dust, add((rng.uniform(-2.2, 2.2), .9, rng.uniform(-1.0, 1.5)), mul(SKY, t)), rng.uniform(.0018, .0036))
    put(s, "Stage Dust", dust, "Stage Dust")
    sparks = Mesh()
    for _ in range(26): mote(sparks, (rng.uniform(-4.6, -1.9), rng.uniform(.1, 2.3), rng.uniform(-.6, 2.6)), rng.uniform(.0030, .0060))
    put(s, "Stage Sparks", sparks, "Stage Sparks")


def build(s):
    s.tool("scene_new", template="empty", name="Rune Armory")
    s.width, s.height, s.spp, s.bounces, s.denoise = 2560, 1600, 320, 6, False
    s.camera, s.frame, s.fstop, s.focus, s.usdz_animation = "Armory Camera", 0, 0, 7.2, False
    weapons(s)
    game_ready(s)
    chamber(s)
    workbench(s)
    light_shaft(s)
    s.tool("environment_set", preset="studio", backgroundColor=[.006, .007, .010], exposureStops=0, ambientIntensity=.12, hdriVisibleInBackground=False)
    add_ = lambda **k: s.tool("object_add_light", **k)
    add_(name="Stage Sky Shaft", kind="directional", position=[9 * v for v in SKY], target=[0, 0, 0], color=[.62, .84, 1.0], intensity=1.3, castsShadows=True)
    add_(name="Stage Sky Pool", kind="spot", position=[1.0, 4.5, 1.7], target=[0, .2, .15], color=[.60, .82, 1.0], intensity=78, range=12, innerConeDegrees=3, outerConeDegrees=37, castsShadows=True)
    s.tool("add_area_light", name="Stage Forge Glow", position=[-SIDE + 1.55, FLOOR + 1.25, HEARTH], target=[0, 1.1, 0], width=1.4, height=1.4, color=[1, .46, .15], intensity=118, range=14, castsShadows=True)
    s.tool("add_area_light", name="Stage Warm Fill", position=[-2.8, 1.9, 5.2], target=[0, 1.0, 0], width=2.4, height=1.8, color=[1, .74, .50], intensity=9, range=14, castsShadows=False)
    # Cones instead of areas: the live view and Realistic calculate them the same way, and they pass in front of the wall.
    for side, x, power in (("Right", 3.0, 78), ("Left", -2.9, 66)):
        add_(name=f"Stage Cool Rim {side}", kind="spot", position=[x, 4.3, .30], target=[0, 1.30, 0], color=[.42, .72, 1.0], intensity=power, range=7, innerConeDegrees=9, outerConeDegrees=25, castsShadows=False)
    add_(name="Stage Wall Wash", kind="spot", position=[.2, 4.65, -.35], target=[.2, 1.2, BACK], color=[.45, .66, 1.0], intensity=62, range=9, innerConeDegrees=5, outerConeDegrees=40, castsShadows=False)  # behind the weapons, so it touches only the wall
    # A glint on the right face of the spear, weak enough not to bloom.
    add_(name="Stage Spear Glint", kind="spot", position=[0, 4.6, 2.2], target=[-1.65, 1.95, -.05], color=[.45, .66, 1.0], intensity=9, range=9, innerConeDegrees=3, outerConeDegrees=7, castsShadows=False)
    add_(name="Stage Hearth Glow", kind="point", position=[-SIDE - .10, FLOOR + 1.0, HEARTH], color=[1, .40, .12], intensity=22, range=3.5, castsShadows=False)
    add_(name="Stage Hearth Floor", kind="spot", position=[-SIDE + .35, FLOOR + 1.9, HEARTH], target=[-SIDE + 1.45, FLOOR, HEARTH], color=[1, .46, .15], intensity=38, range=5, innerConeDegrees=8, outerConeDegrees=48, castsShadows=False)
    add_(name="Stage Corner Light", kind="spot", position=[4.25, 4.2, .9], target=[4.3, 1.1, BACK], color=[.60, .72, .92], intensity=48, range=8, innerConeDegrees=6, outerConeDegrees=34, castsShadows=False)
    add_(name="Stage Hearth Spill", kind="point", position=[-SIDE + 1.35, FLOOR + 2.0, HEARTH - .15], color=[1, .50, .20], intensity=6.5, range=5, castsShadows=False)
    add_(name="Stage Bench Lamp", kind="point", position=[SIDE - .62, 1.22, 1.02], color=[1, .56, .24], intensity=2.6, range=4, castsShadows=False)
    crystal_at = add(HANGS["Staff"][0], rotate((0, .96, .16), HANGS["Staff"][1]))
    add_(name="Stage Crystal Light", kind="point", position=list(crystal_at), color=[.10, .92, .84], intensity=1.9, range=3.2, castsShadows=False)
    add_(name="Stage Crystal Halo", kind="point", position=[crystal_at[0], crystal_at[1], BACK + .75], color=[.10, .92, .84], intensity=4.4, range=2.6, castsShadows=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", colorLook="neutral", filmGrain=0, bloomEnabled=True, bloomIntensity=.34, bloomThreshold=1.2, vignetteIntensity=.24, ssaoEnabled=True, ssaoIntensity=1.0, ssaoRadius=.25)
    s.tool("object_add_camera", name="Armory Camera", position=[1.15, 1.45, 7.15], target=[0, 1.10, 0], focalLengthMM=44, setActive=True)
    runes(s)
