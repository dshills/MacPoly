"""A wide alpine valley: eroded peaks with snow, a clear lake, spruce woods, boulders and flowers."""
from kit import *
from scenes.parts_mountain import *


def build(s):
    s.base(drop=["AlpineRange", "GlacialLake", "PineA", "PineB", "PineC", "studio_stage_scene", "GraniteRock", "GlacialWater", "PineBark", "PineNeedles", "AlpineMeadow", "GlacierSnow"])
    s.material("AlpineMeadow", (.12, .17, .045), .92)
    s.material("DryMeadow", (.24, .24, .075), .92)
    s.material("GraniteRock", (.25, .24, .235), .88, surfacePattern="venetianPlaster", patternScale=.4)
    s.material("GlacierSnow", (.88, .91, .96), .6)
    s.material("GlacialWater", (.012, .07, .085), .03, clearcoat=1.0, surfacePattern="waterRipples", patternScale=1.7)
    s.material("ShoreGravel", (.33, .31, .27), .9)
    s.material("PineBark", (.13, .085, .055), .9)
    s.material("PineNeedles", (.022, .07, .03), .75, doubleSided=True)
    s.material("PineTips", (.05, .12, .04), .75, doubleSided=True)
    s.material("GrassLight", (.2, .27, .07), .7, doubleSided=True)
    s.material("GrassDark", (.09, .15, .035), .75, doubleSided=True)
    s.material("PetalWhite", (.9, .88, .8), .6, doubleSided=True)
    s.material("PetalViolet", (.3, .1, .55), .6, doubleSided=True)
    s.material("PetalYellow", (.95, .62, .05), .6, doubleSided=True)

    def lift(x, z):
        return max(1.0 * hump(9, -6, 30, 22, .85)(x, z), .62 * hump(-18, -2, 24, 22, .9)(x, z), .5 * hump(37, 4, 22, 24, .9)(x, z), .42 * hump(-42, 8, 20, 22)(x, z), .2 * hump(-6, -22, 60, 16)(x, z))
    high = mountains(s, "AlpineRange", ["AlpineMeadow", "GraniteRock", "GlacierSnow"], (0, -.9, -56), 100, 64, 43, lift, seed=7, n=64, snow=.36, meadow=.12, levels=2)

    def shore(x, z): return hypot((x - 2) / 17, (z + 9) / 9.5) + .16 * fbm(x * .16, z * .16, 0, 4, 5) - 1
    def ground(x, z):
        d = shore(x, z)
        y = 1.5 * smoothstep(0, 1.1, d) - .9 * smoothstep(0, -.35, d)
        return y + .5 * fbm(x * .09, z * .09, 0, 4, 3) * smoothstep(-.05, .5, d) + .05 * fbm(x * .8, z * .8, 0, 3, 4)
    m = heightfield(90, 56, ground, 72, 46)
    paint(m, lambda p, n: noise(p[0] * .13, p[2] * .13, 0, 21) - .1, 1)
    paint(m, lambda p, n: .1 - shore(p[0], p[2]) + .06 * noise(p[0], p[2], 0, 23), 2)
    s.mesh("ValleyFloor", m, ["AlpineMeadow", "DryMeadow", "ShoreGravel"])
    s.tool("object_add_primitive", kind="plane", name="GlacialLake", width=46, depth=28, translation=[2, -.12, -9], material="GlacialWater")

    for i in range(3):
        s.mesh(f"Spruce{i}", spruce(8, i + 1, .19 + .02 * i, *((190, 11) if i == 0 else (125, 9))), ["PineBark", "PineNeedles", "PineTips"], (0, -60, 0))
    rng = random.Random(4)
    spots = [(-11.2, 5.0, 1.15), (-13.4, 3.4, .95), (-9.6, 2.6, .8), (12.8, 3.6, .95), (15.2, 2.2, 1.2), (17.0, 4.4, .85)]
    while len(spots) < 150:
        x, z = rng.uniform(-42, 42), rng.uniform(-30, 0)
        if shore(x, z) < .16 or noise(x * .12, z * .12, 0, 8) < -.05 or hypot(x, z - 10) < 14: continue
        spots.append((x, z, rng.uniform(.45, 1.05)))
    for i, (x, z, size) in enumerate(spots):
        y = ground(x, z)
        if z < -23: y = max(y, high(clamp(x, -47, 47), clamp(z + 56, -31, 31)) - .9)
        place = ((x, y - .1, z), (rng.uniform(-2, 2), rng.uniform(0, 360), rng.uniform(-2, 2)), size)
        if i < 3: s.place(f"Spruce{i}", *place)
        else: s.instance(f"Spruce{0 if i < 6 else 1 + i % 2}", f"Tree{i}", *place)

    for i in range(3): s.mesh(f"Boulder{i}", rock(1, i + 3, 13), ["GraniteRock"], (0, -60, 0))
    for i in range(3): s.modifier(f"Boulder{i}", "subdivide", levels=1)
    for i in range(3): s.modifier(f"Boulder{i}", "displace", strength=.05, noiseScale=3, octaves=5)
    placed = [(-5.4, 5.2, .75), (-4.3, 5.9, .32), (6.6, 4.6, .9)]
    while len(placed) < 90:
        x, z = rng.uniform(-22, 24), rng.uniform(-20, 10)
        if abs(shore(x, z) - .02) > .07: continue
        placed.append((x, z, rng.choice((.1, .14, .18, .25, .4))))
    for i, (x, z, size) in enumerate(placed):
        place = ((x, ground(x, z) + size * .2, z), (rng.uniform(-20, 20), rng.uniform(0, 360), rng.uniform(-20, 20)), size)
        if i < 3: s.place(f"Boulder{i}", *place)
        else: s.instance(f"Boulder{i % 3}", f"Stone{i}", *place)

    s.mesh("Turf", grass(1.6, 1.6, 520, .13, 5), ["GrassLight", "GrassDark"], (0, -60, 0))
    m, f = Mesh(), random.Random(9)
    for _ in range(26):
        x, z, h, tone = f.uniform(-.8, .8), f.uniform(-.8, .8), f.uniform(.14, .3), f.choice((1, 1, 2, 3))
        m.join(tube([(x, 0, z), (x + .01, h * .5, z), (x + .02, h, z)], .003, 4, caps=False))
        for k in range(6):
            a = k * tau / 6
            c = (x + .02, h, z)
            m.face([m.point(add(c, v)) for v in ((0, 0, 0), (.014 * cos(a - .5), .006, .014 * sin(a - .5)), (.03 * cos(a), .012, .03 * sin(a)), (.014 * cos(a + .5), .006, .014 * sin(a + .5)))], tone, True)
    s.mesh("Flowers", m, ["GrassDark", "PetalWhite", "PetalViolet", "PetalYellow"], (0, -60, 0))
    n = 0
    for _ in range(260):
        z = 12.5 - 11 * rng.random()
        x = rng.uniform(-1, 1) * (4 + (15 - z) * 1.0)
        if shore(x, z) < .1: continue
        place = ((x, ground(x, z) - .02, z), (0, rng.uniform(0, 360), 0), rng.uniform(.75, 1.25))
        n += 1
        s.place("Turf", *place) if n == 1 else s.instance("Turf", f"Turf{n}", *place)
        if n % 3 == 1: s.place("Flowers", *place) if n == 1 else s.instance("Flowers", f"Flowers{n}", *place)

    s.tool("environment_set", preset="daylight", exposureStops=-.05, ambientIntensity=.42, hdriRotationDegrees=0, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="MorningSun", kind="directional", position=[-34, 17, -4], target=[0, 0, -20], color=[1, .8, .55], intensity=7.5, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="fujiVelvia", vignetteIntensity=.15)
    s.tool("configure_atmosphere", fogDensity=.0035, fogColor=[.34, .46, .66], fogHeightFalloff=.06, fogBaseHeight=0, fogStartDistance=25, fogMaxOpacity=.5)
    s.tool("object_add_camera", name="ValleyCam", position=[-1.5, 3.4, 14.5], target=[1.5, 6.0, -20], focalLengthMM=26, setActive=True)
    s.camera, s.fstop = "ValleyCam", 0
