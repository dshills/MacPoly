from math import asin
from scenes.parts_perfumebottle import *

CRYSTAL = True                    # clear glass that both views look through, or facets that fade by alpha
TURN = 24.0                       # how far the bottle turns to its left
SUN = unit((.52, -.66, .74))      # where sunlight goes: from behind on the left to the front on the right
WATER = -.035
GROUND = (-7.0, -7.0, 14.0)       # the square of stone that the pictures cover: x, z and size


def shore(x, z):
    """Grows from the middle of the stone to its edge."""
    return hypot((x - .6) / 5.1, (z - .3) / 3.9) + .22 * fbm(x * .5, z * .5, 3, 4, 9)


def stone(x, z):
    """Dark rock with hollows that hold water. It is level under the bottle."""
    r = hypot(x * .92, z * 1.05)
    big = .15 * fbm(x * .46 + 3.1, z * .62, 0, 4, 7) + .030 * fbm(x * 2.1, z * 2.6, 0, 4, 11) + .006 * fbm(x * 11, z * 12, 0, 3, 5)
    crack = ridged(x * .5 + 8, z * .62, 0, 3, 21)
    y = big - .07 * smoothstep(.80, .97, crack) - .012
    y = min(y, .006 + .25 * y)
    y -= 1.7 * smoothstep(.74, 1.04, shore(x, z))
    y = lerp(y, max(y, .006), smoothstep(.5, .25, hypot(x + 1.26, z - 1.37)))     # no pinhole of water here
    return lerp(y, 0.0, smoothstep(1.75, 1.05, r))


def ripple(x, z):
    """Rings that spread from two drops, over a slow breath of wind."""
    y = .010 * sin(1.3 * x + 2.1 * z + 1.5 * noise(x * .4, z * .4, 0, 3)) + .007 * fbm(x * 1.1, z * 1.9, 0, 3, 8)
    for cx, cz, high, wave, far in ((-2.6, 2.3, .034, .50, 1.9), (3.9, .9, .024, .46, 1.6), (.1, 0, .012, .55, 2.4)):
        r = hypot(x - cx, z - cz)
        y += high * cos(tau * r / wave) * exp(-r / far) * smoothstep(far * 3.4, far * 1.6, r) / (1 + .6 * r)
    return y


def picture(s, name, material, channel):
    s.tool("build_steps", label=f"{name} on {material}", steps=[
        {"op": "material.texture", "materialID": material, "channel": channel, "imageID": name, "settings": {"wrap": "clampToEdge"}}])


def look(s, thing, slot=0, **settings):
    s.tool("objects_edit", objects=[thing], material={"slot": slot, "settings": settings})


def build(s):
    """A cut-glass perfume bottle on wet stone, with sunlight thrown through it."""
    s.tool("scene_new", template="empty", name="PerfumeBottle")
    temp = s._temp

    # Pictures: light focused by the glass, the skin of a petal, and the glow behind.
    size = 768
    ox, oz, span = -1.4, -1.9, 6.0
    light_map = soften(light_pattern(SUN, TURN, size, (ox, oz), span, 330000), size)
    top = 9.0
    # It lies in a larger black picture, the size of the pictures of slate, so that all of them share their coordinates.
    whole, left, above = 1344, 416, 448
    wide = whole * span / size
    sx, sz = ox - left * span / size, oz - above * span / size
    rows = [bytes(3 * whole)] * above
    for j in range(size):
        row = bytearray(3 * left)
        for i in range(size):
            fade = min(1, i / 40, j / 40, (size - 1 - i) / 40, (size - 1 - j) / 40)
            # Light that bounces about inside the bottle and leaks out round its foot
            x, z = ox + (i + .5) / size * span, oz + (j + .5) / size * span
            leak = .20 * exp(-((x - .15) / 1.15) ** 2 - ((z + .35) / .85) ** 2)
            for c, tint in zip(light_map, (1, .56, .17)): row.append(srgb((c[j * size + i] + leak * tint) / top * fade))
        rows.append(row + bytes(3 * (whole - left - size)))
    rows += [bytes(3 * whole)] * (whole - above - size)
    s.tool("image_add", name="Light Through Glass", path=png(temp / "Light Through Glass.png", whole, whole, rows))
    for name, path in zip(("Slate", "Slate Relief", "Slate Shine"), slate(temp, whole, (sx, sz), wide, lambda x, z: stone(x, z) - WATER, shore)):
        s.tool("image_add", name=name, path=path)

    rows = []
    n = 384
    for j in range(n):
        v, row = 1 - j / (n - 1), bytearray()
        for i in range(n):
            u = 2 * i / (n - 1) - 1
            # Veins spread like a fan from the foot. Fine ones fork off between them toward the rim.
            fan = u / (.35 + .65 * v) * (1 + .10 * v * abs(u)) + .035 * noise(u * 4, v * 3, 0, 4)
            vein = (.5 + .5 * sin(40 * fan)) ** 5 + .6 * (.5 + .5 * sin(97 * fan + 2)) ** 4 * smoothstep(.35, .8, v)
            deep = smoothstep(.15, 1, v) * .75 + .25 * abs(u) ** 3
            c = mix((.20, .022, .030), (.62, .185, .175), smoothstep(.12, .78, v))
            c = mix(c, (.80, .36, .32), .8 * smoothstep(.80, 1.0, v + .06 * abs(u) ** 3))
            k = (1 - .17 * vein * smoothstep(.1, .5, v) * smoothstep(1.02, .86, v)) * (1 + .06 * noise(u * 9, v * 9, 0, 6))
            row += bytes(srgb(x * k) for x in c)
        rows.append(row)
    s.tool("image_add", name="Petal", path=png(temp / "Petal.png", n, n, rows))
    rows = []
    for j in range(256):
        row = bytearray()
        for i in range(256):
            x, y = (i / 255 - .5) * 2, (.5 - j / 255) * 2
            g = exp(-((x + .02) / .24) ** 2 - ((y + .16) / .44) ** 2)
            g2 = exp(-((x - .10) / .42) ** 2 - ((y + .25) / .55) ** 2)
            c = add(add(mul((.085, .155, .110), g), mul((.010, .026, .020), g2)), (.0015, .004, .0035))
            # A soft line of light where the water ends, so that the horizon reads
            up = 4 + 10 * y
            c = add(c, mul((.040, .062, .046), exp(-(up / (.75 if up > 0 else .4)) ** 2) * (.45 + .55 * exp(-(x / .55) ** 2))))
            row += bytes(srgb(q + random.Random(i * 257 + j).uniform(-.0006, .0006)) for q in c)
        rows.append(row)
    s.tool("image_add", name="Backdrop Glow", path=png(temp / "Backdrop Glow.png", 256, 256, rows))

    # The long reflection of a softbox in the glass, and perfume that glows where it is deep
    rows = []
    for j in range(256):
        y, row = 3.4 * (1 - (j + .5) / 256), bytearray()
        for i in range(256):
            u = (i + .5) / 256
            if u < .5:
                a = (u - .25) * 4
                wall = .50 + .055 * y                       # the edge of the front face at this height
                g = smoothstep(-wall + .07, -wall + .09, a) * smoothstep(-wall + .23, -wall + .16, a) * (.45 + .55 * smoothstep(.2, 2.4, y))
                g += .16 * smoothstep(wall - .13, wall - .12, a) * smoothstep(wall - .07, wall - .08, a)
            else:
                a = (u - .75) * 4
                g = .55 * smoothstep(-.10, -.07, a) * smoothstep(.07, .02, a) * smoothstep(.2, 2.3, y)
            g *= smoothstep(.22, .40, y) * smoothstep(2.52, 2.40, y)
            foot = .030 * smoothstep(.56, .06, y)               # thick glass gathers a little light in its foot
            row += bytes(srgb(q * g + p * foot) for q, p in zip((1, .97, .92), (.72, 1, .90)))
        rows.append(row)
    s.tool("image_add", name="Softbox Reflection", path=png(temp / "Softbox Reflection.png", 256, 256, rows))
    rows = []
    for j in range(256):
        y, row = 3.4 * (1 - (j + .5) / 256), bytearray()
        for i in range(256):
            x = ((i + .5) / 256 - .5) * 2
            g = exp(-((x - .12) / .46) ** 2 - ((y - 1.05) / .85) ** 2)
            c = add(mix((.13, .040, .005), (.52, .215, .032), g), mul((.30, .17, .05), exp(-((x - .2) / .3) ** 2 - ((y - .62) / .16) ** 2)))
            row += bytes(srgb(q) for q in c)
        rows.append(row)
    s.tool("image_add", name="Perfume Glow", path=png(temp / "Perfume Glow.png", 256, 256, rows))

    # Materials
    veil = lambda alpha: 1 if CRYSTAL else alpha
    s.material("Glass Face", (.80, .90, .87, veil(.20)), .02, transmission=1.0, ior=1.5, emissive=[1, 1, 1])
    s.material("Glass Facet", (.55, .68, .64, veil(.42)), .03, transmission=1.0, ior=1.5, dispersion=.15, clearcoat=1, clearcoatRoughness=.05)
    s.material("Glass Edge", (.52, .66, .61, veil(.74)), .05, transmission=1.0, ior=1.5, clearcoat=1, clearcoatRoughness=.06, emissive=[.045, .058, .052])
    s.material("Glass Foot", (.66, .82, .76, veil(.86)), .05, transmission=1.0, ior=1.5, clearcoat=1, clearcoatRoughness=.06, emissive=[.12, .15, .135])
    s.material("Inner Wall", (1, 1, 1), .02, transmission=1.0, ior=1.5)
    s.material("Amber Perfume", (1, .974, .925, veil(.62)), .02, transmission=1.0, ior=1.10, emissive=[1, 1, 1])
    s.material("Perfume Surface", (1, .74, .36), .02, transmission=1.0, ior=1.36, emissive=[.05, .023, .006])
    s.material("Crystal", (1, .95, .92, veil(.40)), .02, transmission=1.0, ior=1.5, emissive=[.018, .013, .011])
    s.material("Crystal Dark", (.10, .13, .12, veil(.62)), .02, transmission=1.0, ior=1.5, clearcoat=1, clearcoatRoughness=.05)
    s.material("Crystal Bright", (1, .97, .94, veil(.60)), .02, transmission=1.0, ior=1.5, emissive=[.62, .59, .54])
    s.material("Crystal Edge", (.98, .96, .95), .02, transmission=1.0, ior=1.5, emissive=[.30, .28, .25])
    s.material("Water Drop", (.96, 1, 1, .98 if CRYSTAL else 1), .02, transmission=1.0, ior=1.33, clearcoat=1.0, clearcoatRoughness=.03)
    s.material("Champagne Gold", (.93, .66, .40), .16, 1.0)
    s.material("Polished Gold", (.95, .70, .43), .07, 1.0)
    s.material("Ornament Gold", (.80, .47, .15), .20, 1.0, emissive=[.09, .042, .010])
    s.material("Dip Tube", (.86, .84, .78), .15, transmission=0 if CRYSTAL else .3, ior=1.45, clearcoat=.6, clearcoatRoughness=.05)
    s.material("Wet Stone", (1, 1, 1), 1.0, emissive=[1, 1, 1])
    s.material("Dark Rock", (.62, .66, .64), .74)
    s.material("Pond Bed", (.030, .060, .048), .9)
    s.material("Water", (.13, .30, .235, veil(.90)), .03, transmission=1.0, ior=1.33)
    s.material("Rose Petal", (1, 1, 1), .55)
    s.material("Rose Leaf", (.030, .085, .030), .42, doubleSided=True, clearcoat=.3, clearcoatRoughness=.3)
    s.material("Rose Stem", (.045, .095, .035), .5)
    s.material("Blush Silk", (.46, .15, .135), .36)
    s.material("Backdrop", (.004, .007, .006), .9, emissive=[1, 1, 1])
    s.material("Softbox", (.8, .8, .8), .8, emissive=[2.6, 2.45, 2.25])
    s.material("Black Flag", (.003, .003, .003), .95)

    # The bottle
    turn = (0, TURN, 0)
    s.mesh("Bottle Glass", glass_body(), ["Glass Face", "Glass Facet", "Glass Edge", "Glass Foot"], rot=turn)
    if not CRYSTAL:
        for slot in range(4): look(s, "Bottle Glass", slot, alphaMode="blend")
    look(s, "Bottle Glass", 0, emissive=[2.5, 2.45, 2.35])
    picture(s, "Softbox Reflection", "Glass Face", "emissive")
    inner, line = cavity()
    if CRYSTAL:
        # The live view sees at most three clear things in a row, sorted by their middles: water, perfume, glass.
        # So the perfume is one object with its surface, and its middle lies lower than the bottle's.
        wet = part(inner, 1).join(liquid_top(line), slot=0)
        s.mesh("Perfume", wet, ["Perfume Surface", "Amber Perfume"], rot=turn)
        s.mesh("Inner Wall", part(inner, 0), ["Inner Wall"] * 2, rot=turn)
        picture(s, "Perfume Glow", "Amber Perfume", "emissive")
    else:
        s.mesh("Perfume and Inner Wall", inner, ["Inner Wall", "Amber Perfume"], rot=turn)
        picture(s, "Perfume Glow", "Amber Perfume", "emissive")
        look(s, "Perfume and Inner Wall", 1, alphaMode="blend")
        s.mesh("Perfume Surface", liquid_top(line), "Perfume Surface", rot=turn)
    tube_path = spline([(0, 3.26, 0), (.0, 2.4, .0), (-.02, 1.5, .02), (-.06, .78, .05), (-.10, .59, .08)], 10)
    s.mesh("Dip Tube", tube(tube_path, .045, 20), "Dip Tube", rot=turn)
    collar = lathe(turned([(0, 0), (.455, 0)], [(.455, 0), (.475, .02), (.455, .05)], [(.455, .05), (.43, .06)], [(.43, .06), (.43, .10)]), 72, 1, crease=30)
    collar.join(knurl(.445, .30, 72, .014, .012, per=4), (0, .09, 0), slot=0)
    collar.join(lathe(turned([(.43, 0), (.43, .012)], [(.43, .012), (.468, .03), (.43, .05)], [(.43, .05), (.34, .075), (.29, .13), (.285, .17), (.30, .19), (.27, .215)], [(.27, .215), (0, .215)], steps=3), 72, 1, crease=30), (0, .38, 0))
    s.mesh("Gold Collar", collar, ["Champagne Gold", "Polished Gold"], (0, 3.10, 0), turn)
    s.mesh("Crystal Stopper", stopper(), ["Crystal", "Crystal Edge", "Crystal Dark", "Crystal Bright"], (0, 3.675, 0), turn)
    if not CRYSTAL:
        for slot in (0, 2, 3): look(s, "Crystal Stopper", slot, alphaMode="blend")
    # A thin crescent with a star in its arms
    r, bite, cut_r = .17, .075, .150
    start = acos((r * r + bite * bite - cut_r * cut_r) / (2 * r * bite))
    tip = atan2(r * sin(start), r * cos(start) - bite)
    moon = [(r * cos(lerp(start, tau - start, i / 40)), r * sin(lerp(start, tau - start, i / 40))) for i in range(41)]
    moon += [(bite + cut_r * cos(lerp(tau - tip, tip, i / 32)), cut_r * sin(lerp(tau - tip, tip, i / 32))) for i in range(1, 32)]
    star = [((.062 if k % 2 == 0 else .017) * cos(tau * k / 8), (.062 if k % 2 == 0 else .017) * sin(tau * k / 8)) for k in range(8)]
    title = plate(moon, .014, .003).join(plate(star, .014, .003), (.085, 0, 0))
    lean = 2.4 * pi / 180
    y = 1.45
    at = rotate((.05, y, .56 + y * sin(lean) / cos(lean) + .004), turn)
    s.mesh("Gold Moon and Star", title, "Ornament Gold", at, (0, 0, 0))
    s.calls[-1][1]["rotationDegrees"] = [92.4, TURN, 0]
    if CRYSTAL: look(s, "Gold Moon and Star", alphaMode="blend")  # drawn last, or the glass behind it shows it twice

    # Water drops on the shoulders and a few that ran down
    planes, facets, count = cut(body_planes(), .022)
    drops, rng = Mesh(), random.Random(12)
    for i, poly in facets:
        n = planes[i][0]
        if i >= count or n[1] < -.2 or n[1] > .95: continue
        c = mul((sum(p[0] for p in poly), sum(p[1] for p in poly), sum(p[2] for p in poly)), 1 / len(poly))
        reach = max(length(sub(p, c)) for p in poly)
        shoulder = n[1] > .3
        placed = []
        for _ in range(60 if shoulder else 70):
            u, v = frame(n)
            p = add(c, add(mul(u, rng.uniform(-reach, reach)), mul(v, rng.uniform(-reach, reach))))
            size = .012 + .034 * rng.random() ** 2.6
            if max(dot(p, m) - e for j, (m, e) in enumerate(planes) if j != i) > -size * 1.5: continue
            if not shoulder and (rng.random() > .10 + .5 * smoothstep(1.8, 2.5, p[1])): continue
            if any(length(sub(p, q)) < (size + r) * 1.5 for q, r in placed): continue
            placed.append((p, size))
            bead(drops, p, n, size, rng.randrange(10 ** 6))
    s.mesh("Water Drops", drops, "Water Drop", rot=turn)
    if CRYSTAL: look(s, "Water Drops", alphaMode="blend")

    # Stone and water
    def spread(n, power=1.5):
        """Grid lines from -1 to 1, closer together near the middle."""
        return [(abs(2 * i / n - 1) ** power) * (1 if 2 * i > n else -1) for i in range(n + 1)]
    # The realistic view repeats pictures past their border, so all coordinates stay on the picture, whose rim is black.
    ground = Mapped(lambda p: (clamp((p[0] - sx) / wide), clamp((p[2] - sz) / wide)))
    ground.grid([[(.6 + 7 * a, 0, .8 + 6 * b) for a in spread(72, 1.35)] for b in spread(58, 1.35)], flip=True)
    ground.points = [(x, stone(x, z), z) for x, _, z in ground.points]
    # Only what rises above the bed of the pond, and one row more, is worth keeping.
    seen = {c for f in ground.faces if max(ground.points[c][1] for c in f) > -.95 for c in f}
    kept = [k for k, f in enumerate(ground.faces) if any(c in seen for c in f)]
    ground.faces, ground.slots, ground.smooth = ([line[k] for k in kept] for line in (ground.faces, ground.slots, ground.smooth))
    s.mesh("Wet Stone", ground, "Wet Stone")
    s.modifier("Wet Stone", "subdivide", levels=2, viewportLevels=2)
    s.modifier("Wet Stone", "displace", strength=.016, noiseScale=5.5, octaves=5, seed=8)
    k = .33
    look(s, "Wet Stone", emissive=[k * top * 1.0, k * top * .80, k * top * .52])
    picture(s, "Light Through Glass", "Wet Stone", "emissive")
    for material, depth in (("Wet Stone", 1.0), ("Dark Rock", .45)):
        for name, channel in (("Slate", "baseColor"), ("Slate Relief", "normal"), ("Slate Shine", "metallicRoughness")):
            if material == "Wet Stone" or channel != "metallicRoughness": picture(s, name, material, channel)      # far stones stay matte
        s.tool("build_steps", label=f"Relief of {material}", steps=[{"op": "material.set", "materialID": material, "settings": {"normalScale": depth}}])
    bed = Mesh()
    # It rises toward the back, so that the lit wall does not show between the bed and the water.
    bed.grid([[(6 * a, lerp(-.95, -.13, smoothstep(-5, -12.5, 1.25 * b - 5)), 1.25 * b - 5) for a in range(-4, 5)] for b in range(-10, 13)], flip=True)
    s.mesh("Pond Bed", bed, "Pond Bed")
    sea = Mapped(lambda p: (clamp((p[0] + 7) / 14), clamp((p[2] + 7) / 14)))
    sea.grid([[(.3 + 19 * a, 0, -1.5 + 14 * b) for a in spread(76, 1.6)] for b in spread(62, 1.6)], flip=True)
    sea.points = [(x, WATER + ripple(x, z) * (.35 + .65 * smoothstep(1.0, 2.6, hypot(x, z))), z) for x, _, z in sea.points]
    s.mesh("Rippling Water", sea, "Water")
    s.modifier("Rippling Water", "subdivide", levels=1, viewportLevels=1)
    if not CRYSTAL: look(s, "Rippling Water", alphaMode="blend")

    # Rose, stem and petals
    head, tilt = rose(), (63, -24, 0)
    low = min(rotate(q, tilt)[1] for q in head.points)
    flower = (2.35, -low - .03, -.25)
    s.mesh("Rose", head, "Rose Petal", flower, tilt)
    s.modifier("Rose", "subdivide", levels=1, viewportLevels=1, preserveBoundaries=False)
    s.modifier("Rose", "solidify", thickness=.007, solidifyOffset=0, createRim=True)
    picture(s, "Petal", "Rose Petal", "baseColor")
    back = mul(rotate((0, 1, 0), tilt), -1)
    path = [add(flower, mul(back, k)) for k in (-.06, .10, .38)] + [(3.05, .16, -1.45), (3.75, .07, -1.95), (4.4, .05, -2.2), (5.0, .02, -2.5)]
    stem = tube(spline(path, 10), [.075] * 6 + [.055] * 55, 14)
    line = spline(path, 10)
    for k, side in ((20, .8), (31, 2.6), (39, 4.4), (48, 1.5)):
        d = unit(sub(line[k + 1], line[k]))
        u, v = frame(d)
        out = add(mul(u, cos(side)), mul(v, sin(side)))
        stem.join(tube([add(line[k], mul(out, .04)), add(line[k], add(mul(out, .10), mul(d, -.02))), add(line[k], add(mul(out, .19), mul(d, -.07)))], [.05, .024, .002], 8))
    s.mesh("Rose Stem", stem, "Rose Stem")
    cup = lathe(turned([(0, -.10), (.075, -.08), (.13, .0), (.15, .09), (.10, .16)], steps=5), 24, crease=90)
    for k in range(5):
        cup.join(leaf(.86, .10, k, .5), rotate((0, .06, .11), (0, 72 * k, 0)), (18 + 9 * (k % 3), 72 * k, 0))
    s.mesh("Rose Sepals", cup, "Rose Leaf", flower, tilt)
    s.mesh("Rose Leaf", leaf(1.35, .40), "Rose Leaf", (3.0, .20, -1.35), (3, 205, 12))
    s.instance("Rose Leaf", "Rose Leaf 2", (3.35, .16, -1.7), (-4, 62, -10), .86)
    s.instance("Rose Leaf", "Rose Leaf 3", (3.1, .20, -1.5), (-16, 150, 20), .74)
    for i in range(5):
        s.mesh(f"Loose Petal {i + 1}", loose_petal(20 + i, 1 - .12 * i), "Rose Petal",
               ((-1.95, .03, 1.05), (-.30, .03, 2.15), (-3.3, .02, .1), (2.6, .02, 2.2), (3.5, .02, 1.3))[i],
               ((4, 40, 6), (-3, 205, -5), (2, 120, 0), (5, 300, 4), (0, 75, 3))[i], (.86, .95, .8, .78, .7)[i])
        s.modifier(f"Loose Petal {i + 1}", "subdivide", levels=1, viewportLevels=1, preserveBoundaries=False)
        s.modifier(f"Loose Petal {i + 1}", "solidify", thickness=.009, solidifyOffset=0, createRim=True)

    # Dark rocks that stand in the water behind
    for i, (x, z, r, squash, turned_by) in enumerate(((-5.6, -5.4, 1.5, .42, 20), (6.4, -6.2, 1.9, .40, 130), (-1.6, -8.2, 1.3, .30, 70), (3.4, -4.6, .6, .5, 200), (-3.7, -3.4, .55, .45, 310))):
        if i < 2:
            s.mesh(f"Rock {i + 1}", far_rock(4 + i * 5), "Dark Rock", (x, WATER - .1, z), (0, turned_by, 0), (r, r * squash, r * .8))
            s.modifier(f"Rock {i + 1}", "subdivide", levels=1, viewportLevels=1)
            s.modifier(f"Rock {i + 1}", "displace", strength=.09, noiseScale=3.2, octaves=6, seed=5 + i)
        else: s.instance(f"Rock {i % 2 + 1}", f"Rock {i + 1}", (x, WATER - .1, z), (0, turned_by, 0), (r, r * squash, r * .8))

    # Silk
    path = [(-7.5, 1.0, -3.2, 70, 1.0), (-5.0, 1.55, -2.8, 40, 1.0), (-3.3, 3.2, -2.6, 100, .95), (-1.9, 4.6, -2.9, 170, .9), (-.2, 4.2, -3.2, 215, 1.0),
            (1.2, 2.9, -3.0, 260, .95), (2.7, 2.7, -2.5, 330, 1.0), (4.0, 3.9, -2.4, 390, 1.05), (5.6, 5.0, -2.8, 430, 1.0), (8.0, 5.2, -3.4, 450, 1.0)]
    silk = ribbon(path, 1.05)
    s.mesh("Silk Ribbon", silk, "Blush Silk")
    # Where the main camera sees the ribbon mirrored in the water. The live view has no mirror images of its own.
    eye, n = (1.2, 8.6, 27.0), 128
    mirror = [0.0] * (n * n)
    for f in silk.faces:
        q = [silk.points[c] for c in f]
        for a in range(4):
            for b in range(4):
                p = mix(mix(q[0], q[1], (a + .5) / 4), mix(q[-1], q[2], (b + .5) / 4), (b + .5) / 4)
                k = eye[1] / (eye[1] + p[1])
                i, j = int((eye[0] + (p[0] - eye[0]) * k + 7) / 14 * n), int((eye[2] + (p[2] - eye[2]) * k + 7) / 14 * n)
                if 0 <= i < n and 0 <= j < n: mirror[j * n + i] = 1.0
    for _ in range(3):
        mirror = [0 if min(i % n, i // n) == 0 or max(i % n, i // n) == n - 1 else
                  (mirror[i - 1] + mirror[i + 1] + mirror[i - n] + mirror[i + n] + mirror[i]) / 5 for i in range(n * n)]
    rows = [bytes(srgb(mirror[j * n + i] * c * (.92 + .10 * sin(1.1 * j + noise(i * .12, j * .12, 0, 2) * 4))) for i in range(n) for c in (1, .36, .32)) for j in range(n)]
    s.tool("image_add", name="Ribbon in Water", path=png(temp / "Ribbon in Water.png", n, n, rows))
    look(s, "Rippling Water", emissive=[.09, .09, .09])
    picture(s, "Ribbon in Water", "Water", "emissive")
    s.modifier("Silk Ribbon", "subdivide", levels=1, viewportLevels=1)
    s.modifier("Silk Ribbon", "solidify", thickness=.024, solidifyOffset=0, createRim=True)
    look(s, "Silk Ribbon", sheenColor=[.42, .20, .17], sheenRoughness=.35)
    look(s, "Rose", sheenColor=[.20, .09, .08], sheenRoughness=.5)

    # The studio
    wall = Mapped(lambda p: ((p[0] + 20) / 40, (14 - p[1]) / 20))
    wall.grid([[(20 * sin(a / 24 * 1.2) / sin(1.2), y, -15.6 + 3 * (1 - cos(a / 24 * 1.2))) for a in range(-24, 25)] for y in (-6, 14)])
    s.mesh("Backdrop", wall, "Backdrop")
    picture(s, "Backdrop Glow", "Backdrop", "emissive")
    def card(name, at, target, w, h, material):
        d = unit(sub(target, at))
        u = unit(cross((0, 1, 0), d)); v = cross(d, u)
        m = Mesh()
        q = [add(mul(u, a * w / 2), mul(v, b * h / 2)) for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
        m.face([m.point(p) for p in q])
        s.mesh(name, m, material, at)
    card("Softbox Left", (-6.5, 4.4, 4.0), (0, 1.8, 0), 3.6, 8, "Softbox")
    card("Softbox Right", (7.4, 4.6, 1.5), (0, 1.8, 0), 2.0, 8, "Softbox")
    card("Softbox Above", (0, 11, 1), (0, 1, 0), 10, 6, "Softbox")

    # Black flags out of sight above keep hard sun off the front of the stone, the rose and the end of the ribbon.
    # Corners are where their shadow falls: its edge hides in the shadow of the ribbon, and the bottle stays in the sun.
    flags = Mesh()
    for outline in ([(-7, -1.4), (-4.7, -1.4), (-3.8, -1.06), (-.78, .99), (.6, 1.7), (.95, 2.7), (3.1, 5.8), (-7, 5.8)],
                    [(1.1, -1.4), (1.15, .2), (1.5, .7), (1.9, 1.25), (2.3, 1.7), (2.9, 2.5), (3.0, 3.3), (4.4, 5.8), (16, 5.8), (16, -1.4)],
                    [(-3.5, -.3), (-.78, -.3), (-.64, .25), (-.5, .5), (-.3, .9), (-3.5, .9)]):
        ring = [flags.point((x + SUN[0] / SUN[1] * 12.5, 12.5, z + SUN[2] / SUN[1] * 12.5)) for x, z in outline]
        middle = flags.point((sum(flags.points[k][0] for k in ring) / len(ring), 12.5, sum(flags.points[k][2] for k in ring) / len(ring)))
        for a, b in zip(ring, ring[1:] + ring[:1]): flags.face((a, b, middle))
    s.mesh("Sun Flags", flags, "Black Flag")

    s.tool("environment_set", preset="studio", backgroundColor=[.004, .008, .007], exposureStops=0.0, ambientIntensity=.30,
           hdriVisibleInBackground=False, hdriRotationDegrees=0)
    # Corner shading once drew fine lines on the smooth wall. MacPoly no longer does that, so it is on again.
    s.tool("configure_post_process", bloomEnabled=True, bloomIntensity=.22, bloomThreshold=1.1, ssaoEnabled=True, ssaoIntensity=1.1, ssaoRadius=.35,
           fxaaEnabled=True, vignetteIntensity=.25, toneMapper="aces")
    s.tool("object_add_light", kind="directional", name="Sun", position=list(mul(SUN, -20)), target=[0, 0, 0], color=[1, .86, .66], intensity=5.5, castsShadows=True)
    light(s, "Rose Fill", (4, 7, 11), (.5, .5, 0), (9, 6), (1, .66, .60), 2.5, False)
    light(s, "Low Side", (-7.6, 1.4, -.4), (.6, 0, .8), (3, .8), (1, .95, .88), 14)      # skims the stone, so that its layers show
    light(s, "Soft Key", (-7.5, 8.5, 9), (.4, .3, .3), (7, 5), (1, .95, .89), 11)

    eye, target = (1.2, 8.6, 27.0), (.45, 2.28, 0)
    s.tool("object_add_camera", name="Hero Camera", position=list(eye), target=list(target), focalLengthMM=85, setActive=True)
    s.camera = "Hero Camera"
    front = rotate((0, 1.2, .76), turn)
    d = unit(sub(target, eye))
    s.focus, s.fstop = dot(sub(front, eye), d), .22
    s.tool("camera_edit", action="set", camera="Hero Camera", blur=True, fStop=s.fstop, focusDistance=s.focus)
    # A slow drift from side to side that comes back to the first picture
    s.tool("clip_create", name="Slow Drift", fps=24, startFrame=0, endFrame=239, terminalKeyFrame=240)
    reach = sub(eye, target)
    for f in range(0, 241, 12):
        a = 9 * pi / 180 * sin(tau * f / 240)
        p = add(target, (reach[0] * cos(a) + reach[2] * sin(a), reach[1], reach[2] * cos(a) - reach[0] * sin(a)))
        w = unit(sub(target, p))
        for channel, value in (("translation", p), ("rotation", (asin(w[1]) * 180 / pi, atan2(-w[0], -w[2]) * 180 / pi, 0))):
            s.tool("keyframe_insert", object="Hero Camera", clip="Slow Drift", channel=channel, frame=f, value=list(value), interpolation="linear")
    s.spp, s.bounces, s.denoise = 600, 14, False
