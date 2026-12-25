"""A lone camp by a mirror-still mountain lake under the Milky Way: a lit canvas tent, a real fire, a canoe on the shore."""
from kit import *
from scenes.parts_starlitcamp import *

FX, FZ = FIRE
MIRROR = "Lake Reflections"
KETTLE = [a - b for a, b in zip((0, 1.2565, 0), rotate((0, .320, 0), (0, -152, 3)))]        # the top of its handle hangs in the last link of the chain


def texture(s, material, channel, image, **settings):
    step = {"op": "material.texture", "materialID": material, "channel": channel, "imageID": image}
    if settings: step["settings"] = settings
    s.tool("build_steps", label=f"{image} on {material}", steps=[step])


def see_through(s, name, color, emissive=(0, 0, 0), rough=1.0):
    s.tool("build_steps", label=name, steps=[{"op": "material.add", "materialID": name, "name": name, "settings": {
        "baseColor": [*color, 1], "roughness": rough, "emissive": list(emissive), "alphaMode": "blend", "doubleSided": True}}])


def reflect(s, name, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0):
    """The mirror image of an object below the water."""
    if isinstance(scale, (int, float)): scale = (scale,) * 3
    s.instance(name, f"{name} Reflection", (at[0], -at[1], at[2]), (-rot[0], rot[1], -rot[2]), (scale[0], -scale[1], scale[2]))
    s.tool("object_reparent", object=f"{name} Reflection", parent=MIRROR)


def both(s, name, m, materials, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0, **more):
    if isinstance(scale, (int, float)): scale = (scale,) * 3
    put(s, name, m, materials, at, rot, scale, **more)
    reflect(s, name, at, rot, scale)


def again(s, source, name, at, rot=(0, 0, 0), scale=1.0, mirrored=True):
    if isinstance(scale, (int, float)): scale = (scale,) * 3
    s.instance(source, name, at, rot, scale)
    if mirrored: reflect(s, name, at, rot, scale)


def softened(s, name, m, materials, at=(0, 0, 0), rot=(0, 0, 0), scale=1.0, soft=None, **more):
    if isinstance(scale, (int, float)): scale = (scale,) * 3
    put(s, name, m, materials, at, rot, scale, **more)
    soften(s, name, 1, **(soft or {}))
    reflect(s, name, at, rot, scale)


def on(x, z, up=0.0): return (x, ground(x, z) + up, z)


def grown(s, name, m, materials, kinds, carrier, at=(0, 0, 0), rough=5.0, keep=None, **more):
    """An object whose copies grow on its own hidden faces, and its reflection."""
    put(s, name, m, materials, at, **more)
    scatter(s, name, kinds, carrier, rough, keep)
    reflect(s, name, at)


def soften(s, name, levels=1, **bumps):
    s.modifier(name, "subdivide", levels=levels)
    if bumps: s.modifier(name, "displace", **bumps)


def materials(s):
    white = (1, 1, 1)
    s.material("Night Sky", (0, 0, 0), 1, emissive=[SKY_TOP] * 3, doubleSided=True)
    texture(s, "Night Sky", "emissive", "Milky Way")
    for i, (tint, power) in enumerate(zip(STAR_TINTS, (3.2, 3.0, 2.7, 2.4))):
        s.material(f"Star {i + 1}", (0, 0, 0), 1, emissive=[c * power for c in tint], doubleSided=True)
        see_through(s, f"Star Glow {i + 1}", (0, 0, 0), [c * 2.0 for c in tint])
    s.material("Moonlit Distance", (0, 0, 0), 1, emissive=[FAR_TOP] * 3)
    texture(s, "Moonlit Distance", "emissive", "Far Light", wrap="clampToEdge")
    s.material("Snowy Ridge", (0, 0, 0), 1, emissive=[FAR_TOP] * 3, doubleSided=True)
    texture(s, "Snowy Ridge", "emissive", "Ridge", wrap="clampToEdge")
    see_through(s, "Lake Mist", (0, 0, 0), (.026, .070, .092))
    see_through(s, "Lake Water", (.0030, .0125, .0185), rough=.55)
    s.material("Forest Floor", white, .92)
    texture(s, "Forest Floor", "baseColor", "Camp Ground", wrap="clampToEdge")
    texture(s, "Forest Floor", "normal", "Ground Bumps", wrap="clampToEdge")
    for i, c in enumerate(((.115, .110, .105), (.070, .074, .080), (.150, .130, .105), (.040, .045, .052))): s.material(f"Pebble {i + 1}", c, .48)
    s.material("Shore Rock", (.105, .108, .112), .8, surfacePattern="venetianPlaster", patternScale=2.4)
    s.material("Fir Bark", (.62, .60, .60), .95)
    s.material("Fir Boughs", white, .72, doubleSided=True)                # the closed middle of a bough, which no light has to look through
    texture(s, "Fir Boughs", "baseColor", "Fir Bough", wrap="clampToEdge")
    s.tool("build_steps", label="Fir Needles", steps=[{"op": "material.add", "materialID": "Fir Sprays", "name": "Fir Sprays", "settings": {
        "baseColor": [1, 1, 1, 1], "roughness": .72, "alphaMode": "mask", "alphaCutoff": .42, "doubleSided": True}}])
    texture(s, "Fir Sprays", "baseColor", "Fir Bough", wrap="clampToEdge")
    s.material("Night Grass", (.045, .075, .028), .8, doubleSided=True)
    s.material("Dry Grass", (.155, .115, .050), .8, doubleSided=True)
    s.material("Canvas", white, .92, doubleSided=True, emissive=[1.0] * 3)
    texture(s, "Canvas", "baseColor", "Canvas", wrap="clampToEdge")
    texture(s, "Canvas", "emissive", "Canvas Glow", wrap="clampToEdge")
    s.material("Peeled Pole", (.23, .145, .075), .75)
    s.material("Hemp Rope", (.36, .27, .15), .95)
    s.material("Tent Floor", (.12, .08, .045), .95)
    s.material("Quilt", (.40, .10, .035), .95, surfacePattern="knittedFabric", patternScale=9)
    s.material("Pillow", (.52, .45, .34), .95)
    s.material("Lantern Flame", (1, .75, .4), .4, emissive=[9, 4.6, 1.5])
    s.material("Lantern Brass", (.45, .27, .09), .35, 1)
    s.material("Fire Stone", (.135, .118, .105), .88, surfacePattern="venetianPlaster", patternScale=6)
    s.material("Sooty Stone", (.050, .046, .044), .9, surfacePattern="venetianPlaster", patternScale=6)
    s.material("Charred Wood", (.018, .014, .012), .85)
    s.material("Hot Embers", (.05, .01, .0), .9, emissive=[5.5, 1.35, .18])
    s.material("Red Embers", (.05, .01, .0), .9, emissive=[1.5, .20, .02])
    s.material("Spark", (.05, .01, .0), .9, emissive=[8, 3.0, .6], doubleSided=True)
    s.material("Red Spark", (.05, .01, .0), .9, emissive=[4.5, 1.0, .14], doubleSided=True)
    see_through(s, "Mirrored Flame", (0, 0, 0), [FLAME_TOP] * 3)
    texture(s, "Mirrored Flame", "emissive", "Flame", wrap="clampToEdge")
    s.material("Black Iron", (.030, .030, .032), .5, .9)
    s.material("Kettle Enamel", (.016, .085, .105), .16, clearcoat=.8, clearcoatRoughness=.08)
    s.material("Worn Steel", (.42, .40, .38), .35, 1)
    s.material("Soot", (.010, .009, .009), .9)
    s.material("Log Bark", white, .95)
    for name in ("Fir Bark", "Log Bark"):
        texture(s, name, "baseColor", "Bark")
        texture(s, name, "normal", "Bark Bumps")
    s.material("Sawn End", white, .88)
    texture(s, "Sawn End", "baseColor", "End Grain", wrap="clampToEdge")
    s.material("Split Face", white, .9)
    texture(s, "Split Face", "baseColor", "Split Wood")
    s.material("Cut Wood", (.36, .22, .11), .8, surfacePattern="woodGrain", patternScale=5)
    s.material("Plaid Wool", white, .95, doubleSided=True)
    texture(s, "Plaid Wool", "baseColor", "Plaid")
    s.material("Guitar Spruce", (.56, .30, .105), .28, surfacePattern="woodGrain", patternScale=2, clearcoat=.7, clearcoatRoughness=.12)
    s.material("Guitar Mahogany", (.15, .042, .018), .28, clearcoat=.7, clearcoatRoughness=.12)
    s.material("Rosewood", (.032, .016, .011), .45)
    s.material("Ivory Inlay", (.62, .54, .42), .4)
    s.material("Guitar Steel", (.62, .60, .56), .25, 1)
    s.material("Sound Hole", (.004, .003, .002), .9)
    s.material("White Enamel", (.66, .64, .58), .16, clearcoat=.7, clearcoatRoughness=.06)
    s.material("Enamel Rim", (.012, .040, .085), .2)
    s.material("Coffee", (.018, .008, .004), .06)
    s.material("Boot Leather", (.255, .115, .043), .55)
    s.material("Boot Sole", (.022, .018, .015), .85)
    s.material("Boot Lace", (.36, .25, .10), .9)
    s.material("Boot Lining", (.33, .235, .14), .95)
    s.material("Canoe Cedar", white, .46, clearcoat=.18, clearcoatRoughness=.38)
    texture(s, "Canoe Cedar", "baseColor", "Canoe Planks", wrap="clampToEdge")
    s.material("Canoe Inside", (.34, .150, .056), .5)
    s.material("Canoe Inside Light", (.40, .195, .078), .5)
    s.material("Canoe Ash", (.43, .27, .125), .42)
    s.material("Paddle Paint", (.42, .06, .018), .4)


def far(s, picture_of_ridge):
    """The sky, the ridge and the forest bring their own light, so they look the same in every view."""
    both(s, "Milky Way Sky", dome(430), "Night Sky", uv=dome_uv)
    places = star_field(415)
    m = Mesh()
    for i in range(4): m.join(star_disc(.030, 415, 6), slot=i).join(star_disc(STAR_SOFT, 412, 12, True), slot=i + 4)
    m.join(places, slot=8)
    grown(s, "Stars", m, [f"Star {i + 1}" for i in range(4)] + [f"Star Glow {i + 1}" for i in range(4)] + ["Night Sky"],
          [(i, i, n, .36, 2.1, True) for i, n in enumerate((1700, 2100, 1100, 620))] + [(i, i, n, .22, 1.5, True) for i, n in enumerate((62, 62, 38, 30), 4)],
          8, rough=6.0, uv=star_uv, color=star_light)
    m, uv = ridge(picture_of_ridge)
    both(s, "Snowy Ridge", m, "Snowy Ridge", uv=uv)
    grown(s, "Far Forest", far_forest(), ["Moonlit Distance"] * 5, [(1, 1, 560, 5.5, 15, False), (2, 2, 520, 4.5, 11.5, False), (3, 3, 420, 6.5, 18, False)], 4, rough=1.6, keep=0, uv=forest_uv)
    both(s, "Far Rocks", far_rocks(), ["Moonlit Distance"] * 6, uv=forest_uv)
    m, color = mist(100, 7.0, .50, 5)
    both(s, "Lake Mist", m, "Lake Mist", color=color)
    m, color = mist(200, 22, .40, 9)
    both(s, "Valley Mist", m, "Lake Mist", color=color)


def shoreline(s):
    both(s, "Shore", land(), "Forest Floor", uv=earth_uv)
    put(s, "Lake", lake(), "Lake Water", color=lake_color)
    tones = [f"Pebble {i + 1}" for i in range(4)] + ["Forest Floor"]
    def beach(x0, x1, z0, z1):
        m = Mesh()
        for i in range(4): m.join(pebble(i))
        return m.join(shore_places(-.05, 1.6, x0, x1, z0, z1))
    grown(s, "Shore Pebbles", beach(-4.4, 7.6, -8.2, -4.0), tones, [(i, i, n, .013, .085, True) for i, n in enumerate((560, 620, 430, 560))], 4, rough=3.2, uv=thick_uv)
    grown(s, "Near Pebbles", beach(-4.6, 6.8, -4.2, -.6), tones, [(i, i, n, .016, .11, True) for i, n in enumerate((230, 250, 170, 230))], 4, rough=3.0, uv=thick_uv)
    rng = random.Random(4)
    for i, (x, z, r) in enumerate(((-2.35, -3.30, .30), (-2.72, -3.02, .20), (3.02, -3.32, .36), (3.55, -3.62, .24), (-3.05, -8.4, .42), (-2.55, -8.9, .26), (5.0, -5.0, .34), (.02, -5.05, .13), (2.75, -4.72, .17), (6.2, -9.1, .5))):
        name = f"Boulder {i + 1}"
        place = ((x, max(0, ground(x, z)) + r * .10, z), (rng.uniform(-8, 8), rng.uniform(0, 360), rng.uniform(-8, 8)), r / .4)
        if i < 3:
            put(s, name, boulder(i + 3), "Shore Rock", *place)
            soften(s, name, 1, strength=.035, noiseScale=6, octaves=5)
            reflect(s, name, *place)
        else: again(s, f"Boulder {i % 3 + 1}", name, *place)


def woods(s):
    look = ["Fir Bark", "Fir Boughs", "Fir Sprays", "Fir Bark"]
    spots = [(5.6, -11.9, 10.5), (7.3, -10.6, 12.5), (3.9, -12.7, 7.4), (9.4, -11.6, 14.0), (6.6, -13.2, 9.0), (8.4, -8.6, 11.0), (2.35, -12.9, 4.6), (10.8, -9.4, 13.0), (11.5, -13, 12), (5.0, -10.9, 3.0), (9.9, -6.4, 9.0), (1.2, -12.55, 2.6)]
    rng = random.Random(31)
    for _ in range(18):                                                 # behind the camp, for a look around
        a, r = rng.uniform(.55, 2.6) * pi / 2 * .9 + .25, rng.uniform(15, 34)
        x, z = sin(a) * r + 3, -cos(a) * r + rng.uniform(-1, 1)
        if shore(x, z) > 1.5 and z > -14: spots.append((x, z, rng.uniform(7, 14)))
    for i in range(4):
        x, z, h = spots[i]
        place = on(x, z, -.05), (rng.uniform(-1.5, 1.5), rng.uniform(0, 360), rng.uniform(-1.5, 1.5)), h / 10
        low = i in (1, 3)                                               # the nearest ones, whose low boughs are large in the picture
        tree, uv, tones = fir(40 + i, wide=(.18, .21, .165, .195)[i], boughs=7, low=low)
        put(s, f"Fir {i + 1}", tree, look + look[1:] * low, place[0], place[1], (h / 10,) * 3, uv=uv, color=tones)
        fir_graph(s, f"Fir {i + 1}", tiers=(25, 22, 26, 23)[i], hanging=.40 * low)
        reflect(s, f"Fir {i + 1}", *place)
    for i, (x, z, h) in enumerate(spots[4:], 4):
        again(s, f"Fir {1 if i in (9, 11) else i % 4 + 1}", f"Fir {i + 1}", on(x, z, -.05), (rng.uniform(-2, 2), rng.uniform(0, 360), rng.uniform(-2, 2)), h / 10, z < -5)
    grass_ = ["Night Grass", "Dry Grass", "Fir Bark"]
    both(s, "Reeds 1", reeds(1, 30), grass_, on(3.42, -3.12, -.03))
    both(s, "Reeds 2", reeds(2, 24, .62, .24), grass_, on(-2.95, -3.35, -.02))
    for i, (x, z, k) in enumerate(((3.95, -3.45, .85), (4.5, -3.3, 1.1), (-3.3, -9.3, .9), (-3.55, -2.8, 1.0), (5.9, -4.9, 1.0)), 3):
        again(s, f"Reeds {1 + i % 2}", f"Reeds {i}", (x, max(0, ground(x, z)) - .02, z), (0, i * 77, 0), k)
    m = Mesh()
    for k in (0, 2):
        one = tuft(k + 1)
        one.slots = [q + k for q in one.slots]
        m.join(one)
    m.join(shore_places(.7, 9, -3.2, 8.6, -13, -4.4, .5))
    grown(s, "Meadow Grass", m, ["Night Grass", "Dry Grass", "Night Grass", "Dry Grass", "Forest Floor"], [(0, 1, 330, .06, .24, True), (2, 3, 260, .05, .20, True)], 4, rough=1.6, uv=meadow_uv)


def camp(s):
    # The tent, with its door toward the fire.
    both(s, "Canvas Tent", tent(), ["Canvas", "Canvas", "Peeled Pole", "Hemp Rope", "Tent Floor", "Quilt", "Pillow", "Lantern Flame", "Lantern Brass"], on(3.30, -8.0, -.01), (0, -52, 0), 1.12, uv=tent_uv)
    # Fire, tripod and kettle.
    fire = on(FX, FZ)
    softened(s, "Fire Ring", fire_ring(), ["Fire Stone", "Sooty Stone"], (FX, fire[1] - .02, FZ), soft=dict(strength=.012, noiseScale=14, octaves=4))
    grown(s, "Burning Logs", fire_logs(), ["Charred Wood", "Cut Wood", "Hot Embers", "Red Embers", "Charred Wood", "Charred Wood", "Cut Wood", "Hot Embers", "Red Embers"],
          [(5, 5, 90, .016, .040, True), (7, 7, 50, .012, .028, True), (8, 8, 95, .013, .036, True)], 4, fire, 1.5, 3, uv=lambda p, n, c, k: (1, 0) if k == 4 else (p[0], p[2]))
    both(s, "Tripod", tripod(), ["Peeled Pole", "Hemp Rope", "Black Iron"], fire, (0, 25, 0))
    softened(s, "Kettle", kettle(), ["Kettle Enamel", "Worn Steel", "Soot"], (FX + KETTLE[0], fire[1] + KETTLE[1], FZ + KETTLE[2]), (0, -152, 3), soft={})
    both(s, "Sparks", sparks(), ["Spark", "Red Spark"], fire)
    # The log seat with its blanket, the guitar, the mug.
    lx, lz, turn = 2.42, -6.05, -24
    def beside(along, out, up=0.0):
        """A place measured from the middle of the log: along it, and toward the lake."""
        a = turn * pi / 180
        return lx + along * cos(a) + out * sin(a), lz - along * sin(a) + out * cos(a)
    ly = ground(lx, lz) + .165
    softened(s, "Log Seat", log_seat(), ["Log Bark", "Sawn End"], (lx, ly, lz), (0, turn, 0), uv=log_uv, soft=dict(strength=.016, noiseScale=11, octaves=5))
    cloth = blanket()
    softened(s, "Plaid Blanket", cloth, "Plaid Wool", (*beside(.53, 0)[:1], ly, beside(.53, 0)[1]), (0, turn, 0), uv=lambda p, n, c, k: (p[0] * 3.4, atan2(p[2], p[1]) * .205 * 3.4 if p[1] > 0 else (1.6 * .205 + abs(p[1])) * 3.4 * (1 if p[2] > 0 else -1)), soft={})
    gx, gz = beside(-.60, .37)
    both(s, "Guitar", guitar(), ["Guitar Spruce", "Guitar Mahogany", "Rosewood", "Ivory Inlay", "Guitar Steel", "Sound Hole", "Guitar Mahogany"], on(gx, gz, .015), (-21, turn + 2, 0), 1.04)
    mx, mz = 1.50, -5.25                                                # in front of the gap between the fire ring and the guitar
    softened(s, "Coffee Stone", flat_stone(), "Fire Stone", on(mx, mz, .012), (0, 30, 0), soft=dict(strength=.003, noiseScale=16))
    both(s, "Enamel Mug", mug(), ["White Enamel", "Enamel Rim", "Coffee"], on(mx, mz, .012 + STONE_TOP), (0, -30, 0), 1.15)
    wx, wz = 4.45, -6.55
    pile, uv, tones = firewood()
    both(s, "Firewood", pile, ["Log Bark", "Sawn End", "Split Face"], on(wx, wz, 0), (0, -28, 0), 1.1, uv=uv, color=tones)
    # Boots that dry by the fire.
    # They stand apart on bare ground between the guitar and the blanket, toes toward the fire.
    look = ["Boot Leather", "Boot Sole", "Boot Lace", "Boot Lining"]
    (ax, az), (bx, bz) = beside(-.135, .52), beside(.12, .48)
    softened(s, "Boot 1", boot(), look, (ax, ground(ax, az) - .004, az), (0, -78, 0), 1.16, soft={})
    again(s, "Boot 1", "Boot 2", (bx, ground(bx, bz) - .004, bz), (0, -56, 0), (-1.16, 1.16, 1.16))
    # The canoe, half out of the water, and its paddle.
    cx, cz = -1.55, -6.45
    hull_, fittings, uv = canoe()
    place = (cx, .075, cz), (-2.4, 118, 4)
    softened(s, "Cedar Canoe", hull_, ["Canoe Cedar", "Canoe Inside", "Canoe Ash", "Canoe Cedar", "Canoe Inside Light"], *place, uv=uv)
    both(s, "Canoe Seats and Paddle", fittings, ["Canoe Ash", "Canoe Inside Light", "Paddle Paint"], *place)


def fire(s):
    base = ground(FX, FZ)
    s.mesh("Fire Source", cylinder(.30, .12, 14), "Charred Wood", (FX, base + .09, FZ))
    # It starts to burn 30 frames early, so the fire is there when the project opens at frame 0.
    s.tool("scene_volume", action="add", kind="fire", name="Campfire", position=[FX, base + .77, FZ], size=[.98, 1.44, .98], cells=33, startFrame=-30, endFrame=35,
           emitters=[{"object": "Fire Source", "smoke": .25, "heat": 11, "fuel": 34, "speed": .8}], obstacles=[],
           buoyancy=7.2, swirl=2.0, turbulence=3.6, cooling=1.0, fade=1.9, burn=2.1, density=2, glow=42, temperature=1850, flameDetail=.60, color=[.30, .28, .27], seed=3)
    s.tool("volume_bake", action="run", object="Campfire")
    # The baked fire has no mirror image, so the lake gets a painted one. It is below the water only.
    m, uv, color = flame_sheets()
    put(s, "Campfire Reflection", m, "Mirrored Flame", (FX, -base - .08, FZ), (0, -8.7, 0), (1, 1, 1), color=color, uv=uv)
    s.tool("object_reparent", object="Campfire Reflection", parent=MIRROR)


def lights(s):
    add_ = lambda **k: s.tool("object_add_light", **k)
    y = ground(FX, FZ)
    # The fire's lamp stands in front of the tripod, where no pole or guitar throws a hard shadow on the canoe, the blanket or the tent.
    for name, sign in (("", 1), (" Reflection", -1)):
        add_(name="Fire Light" + name, kind="point", position=[FX - .06, sign * (y + .90), FZ + .90], color=[1, .40, .11], intensity=11, range=16, castsShadows=True)
        add_(name="Tent Light" + name, kind="point", position=[3.0, sign * (y + 1.0), -7.7], color=[1, .52, .20], intensity=2.2, range=5, castsShadows=True)
        add_(name="Night Sky Light" + name, kind="point", position=[-70, sign * 55, 22], color=[.34, .60, 1], intensity=1350, castsShadows=True)
        # Firelight that comes back from the pebbles, for the guitar, the blanket and the log.
        add_(name="Log Glow" + name, kind="point", position=[2.45, sign * (ground(2.45, -5.0) + .75), -5.0], color=[1, .42, .13], intensity=1.0, range=3.2, castsShadows=False)
        if sign < 0:
            for k in ("Fire Light", "Tent Light", "Night Sky Light", "Log Glow"): s.tool("object_reparent", object=k + name, parent=MIRROR)


def rims(s):
    """Cool moonlight along the edges of the tall firs, high enough to miss the tent, and firelight on the nearest trunk."""
    s.tool("object_add_light", name="Moonlight on Firs", kind="spot", position=[-5, 9, -15], target=[8, 7.5, -10.6], color=[.36, .60, 1], intensity=850, range=45, innerConeDegrees=18, outerConeDegrees=27, castsShadows=True)
    # A little more moon from the lake side, so the firs at the right stand out from the sky. It passes above the tent.
    s.tool("object_add_light", name="Moonlight on Right Firs", kind="spot", position=[-12, 17, 3], target=[10.5, 7.6, -10.5], color=[.36, .60, 1], intensity=1100, range=60, innerConeDegrees=9, outerConeDegrees=16, castsShadows=True)
    s.tool("object_add_light", name="Firelight on Trunk", kind="spot", position=[3.5, 2.6, -6.5], target=[7.3, 1.5, -10.6], color=[1, .42, .13], intensity=55, range=12, innerConeDegrees=5, outerConeDegrees=14, castsShadows=False)


def build(s):
    s.tool("scene_new", template="empty", name="Starlit Camp")
    s.tool("object_add_empty", name=MIRROR)
    ridge_picture = pictures(s)
    materials(s)
    far(s, ridge_picture)
    shoreline(s)
    woods(s)
    camp(s)
    fire(s)
    lights(s)
    rims(s)
    s.tool("environment_set", preset="snowyMountainPeak", backgroundColor=[.004, .010, .024], exposureStops=0, ambientIntensity=.045, hdriVisibleInBackground=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", bloomEnabled=True, bloomIntensity=.30, bloomThreshold=1.1, vignetteIntensity=.18, ssaoIntensity=1.0, ssaoRadius=.35, filmGrain=0)
    s.tool("object_add_camera", name="Lakeside Camera", position=[0, 1.32, 0], target=[.0, 2.67, -10], focalLengthMM=21, setActive=True)
    s.camera = "Lakeside Camera"
    s.tool("clip_create", name="Campfire", startFrame=0, endFrame=35, fps=24)
    rng = random.Random(9)
    for f in range(0, 36, 3):
        v = 11 * (1 + .16 * sin(f * tau / 36 * 4) + rng.uniform(-.09, .09)) if 0 < f < 33 else 11
        for name in ("Fire Light", "Fire Light Reflection"): s.tool("keyframe_insert", object=name, channel="lightIntensity", frame=f, value=v)
    for f in range(0, 36, 5):
        a = f * tau / 35
        s.tool("keyframe_insert", object="Campfire Reflection", channel="scale", frame=f, value=[1 + .05 * sin(2 * a + 1), 1 + .07 * sin(3 * a), 1])
    s.usdz_animation = False
    s.spp, s.bounces = 256, 6
