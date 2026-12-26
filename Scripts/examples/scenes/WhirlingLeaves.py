"""Autumn leaves whirl around an old street lamp at dusk, beside an empty bench.

All flying leaves are live particles. A vortex turns them, a wind lifts them, and gusts stir them. An attraction at the
foot of the lamp fades with height, so the higher a leaf rises, the wider it swings, and the whirl becomes a funnel. A second,
quicker stream fills its middle and thins out toward the top."""
from math import log

from kit import *
from scenes.parts_effects import *
from scenes.parts_park import *
from scenes.parts_studio import camera, softbox

LAST = 119
LAMP = (-.35, 0, -.2)
BENCH, BENCH_TURN = (1.25, 0, -.35), 18.3
HAZE = [.040, .034, .068]
LEAVES = (("Red Leaf", (.52, .055, .018), 4, .42, .55), ("Orange Leaf", (.80, .24, .02), 0, .27, .8), ("Gold Leaf", (.86, .52, .05), 3, .38, .35), ("Brown Leaf", (.26, .10, .04), 0, .22, 1.1))


def build(s):
    s.usdz_animation = False  # USDZ has no particles
    s.tool("scene_new", template="empty", name="WhirlingLeaves")
    materials(s)
    park_ground(s)
    bench(s)
    lamp(s)
    park_trees(s)
    park_plants(s)
    leaves(s)
    dusk(s)
    forces(s)
    light(s)
    s.tool("physics_scene", action="set", startFrame=0, endFrame=LAST)
    s.tool("clip_create", name="Evening Wind", startFrame=0, endFrame=LAST)
    picture_at(s, 60)


def materials(s):
    # Gold is a little darker in the air than on the ground, or the leaves close to the lamp shine like lamps themselves.
    for name, color, *_ in LEAVES: s.material(name, mul(color, .76) if name == "Gold Leaf" else color, .6, doubleSided=True)
    s.material("Kerb", (.05, .047, .046), .9)
    s.material("Bench Wood", (.21, .095, .045), .55)
    s.material("Iron", (.022, .024, .026), .4)
    s.material("Lamp Glass", (1, .85, .62), .4, emissive=[7, 3.8, 1.5])


def bench(s):
    parts = [(f"Seat {i + 1}", (1.7, .035, .095), "Bench Wood", (0, .45, .17 - .115 * i), 0) for i in range(4)]
    parts += [(f"Back {i + 1}", (1.7, .095, .03), "Bench Wood", (0, .58 + .13 * i, -.27 - .03 * i), -12.6) for i in range(3)]
    for side, x in (("Left", -.72), ("Right", .72)):
        parts += [(f"{side} Front Leg", (.05, .44, .05), "Iron", (x, .22, .15), 0), (f"{side} Back Leg", (.05, .92, .05), "Iron", (x, .46, -.27), -5.7), (f"{side} Side", (.05, .04, .5), "Iron", (x, .42, -.04), 0),
                  (f"{side} Arm Rest", (.06, .035, .46), "Bench Wood", (x, .68, -.04), 0), (f"{side} Arm", (.045, .24, .045), "Iron", (x, .56, .15), 0)]
    # Stone blocks under the feet tie the bench to the ground.
    parts += [(f"{side} Footing", (.16, .03, .62), "Kerb", (x, .012, -.06), 0) for side, x in (("Left", -.72), ("Right", .72))]
    boxes = [(name, size, paint, add(BENCH, rotate(at, (0, BENCH_TURN, 0))), (tilt, BENCH_TURN, 0)) for name, size, paint, at, tilt in parts]
    for name, size, paint, at, turn in boxes: s.mesh(name, centered(*size), paint, at, turn)
    obstacles(s, [p[0] for p in parts])
    bench_shadow(s, [(size, at, [rotate(e, turn) for e in ((1, 0, 0), (0, 1, 0), (0, 0, 1))]) for _, size, _, at, turn in boxes])
    # One parent for all parts, so that the bench moves as a whole and its shadow comes along.
    s.tool("object_add_empty", name="Bench", translation=list(BENCH), rotationDegrees=[0, BENCH_TURN, 0])
    for name in [p[0] for p in parts] + ["Bench Shadow"]: s.tool("object_reparent", object=name, parent="Bench")


def bench_shadow(s, boxes):
    """Lamps cast no shadows on the canvas, only the sun does. So the shadow of the bench is worked out here, with the soft edge that a
    globe of this size gives, and lies on the ground as a thin dark sheet."""
    x0, x1, z0, z1, high = .35, 3.75, -1.75, .75, .034
    globe = [add(LAMP, (.10 * cos(tau * i / 7), 2.57 + .07 * (i % 3 - 1), .10 * sin(tau * i / 7))) for i in range(7)]

    def hidden(p, lamp):
        way = sub(lamp, p)
        for size, at, axes in boxes:
            near, far, off = 0, 1, sub(p, at)
            for half, axis in zip(size, axes):
                a, b = dot(off, axis), dot(way, axis)
                if abs(b) < 1e-9: b = 1e-9
                u, v = sorted(((-half / 2 - a) / b, (half / 2 - a) / b))
                near, far = max(near, u), min(far, v)
            if near < far: return 1
        return 0

    def color(u, v):
        p = (x0 + (x1 - x0) * u, high, z0 + (z1 - z0) * v)
        rim = min(1, 12 * min(u, 1 - u, v, 1 - v))
        return (0, 0, 0, .66 * rim * sum(hidden(p, lamp) for lamp in globe) / len(globe))
    painted(s, "Bench Shadow", 170, 125, color, alpha=True)
    s.material("Bench Shadow", (1, 1, 1), 1)
    texture(s, "Bench Shadow", "Bench Shadow", wrap="clampToEdge")
    s.tool("build_steps", label="Look", steps=[{"op": "material.set", "materialID": "Bench Shadow", "settings": {"alphaMode": "blend", "ior": 1}}])
    m = Sheet()
    m.face([m.point(q) for q in ((x0, high, z1), (x1, high, z1), (x1, high, z0), (x0, high, z0))])
    s.mesh("Bench Shadow", m, "Bench Shadow")


def lamp(s):
    s.mesh("Lamp Footing", lathe([(0, 0), (.215, 0), (.215, .02), (.20, .035), (0, .035)], 48), "Kerb", LAMP)
    s.mesh("Lamp Post", lathe([(0, 0), (.13, 0), (.13, .05), (.085, .09), (.07, .3), (.04, .36), (.032, 2.35), (.06, 2.4), (.06, 2.44), (0, 2.44)], 32), "Iron", LAMP)
    obstacles(s, ["Lamp Post"])
    s.mesh("Lamp Globe", sphere(.135, 40, 24), "Lamp Glass", add(LAMP, (0, 2.57, 0)))
    s.mesh("Lamp Hat", lathe([(0, .02), (.155, -.01), (.16, 0), (.03, .12), (0, .13)], 40), "Iron", add(LAMP, (0, 2.66, 0)))


def leaf(seed, lobes, wide, curl):
    """A leaf with points or fine teeth at its sides, folded a little along its rib and curled at the tip."""
    m, rows, n = Mesh(), [], 24
    for i in range(n + 1):
        t = i / n
        half = .004 if i == n else max(.012, wide * sin(pi * t ** .8) * (1 - .34 * abs(sin(pi * lobes * t)) if lobes else 1 - .10 * (i % 2)))
        rise, bend = curl * (t - .4) ** 2, .03 * sin(t * 5 + seed)
        rows.append([m.point(p) for p in ((bend - half, rise + half * .20, .5 - t), (bend, rise, .5 - t), (bend + half, rise + half * .15, .5 - t))])
    for a, b in zip(rows, rows[1:]):
        for k in range(2): m.face((a[k], a[k + 1], b[k + 1], b[k]))
    return m


def leaves(s):
    names = [s.mesh(name, leaf(i + 1, lobes, wide, curl), name, (i, -3, 0)) for i, (name, _, lobes, wide, curl) in enumerate(LEAVES)]
    # Leaves that stay where they are lie flat, in drifts that overlap. Most lie in the three arms of a spiral that the whirl has
    # swept together, the others where the wind leaves them: at the bench and at the trunks.
    paints, spots, drifts = [], [], []
    # They are damp and older than those in the air, so they are darker, and the whirl stays the brightest.
    for name, color, *_ in LEAVES:
        s.material(f"Damp {name}", mix(mul(color, .42), (.13, .055, .022), .35), .55, doubleSided=True)
        paints.append(f"Damp {name}")
    for i in range(330):
        far = .62 + 4.4 * odd(i + 1000) ** .85
        turn = i % 3 * tau / 3 - 1.7 * log(far) + (.5 if i % 5 else 2.4) * (odd(i + 2000) + odd(i + 2500) - 1)
        spots.append((LAMP[0] + far * cos(turn), LAMP[2] + far * sin(turn), .75 + .5 * odd(i + 3000)))
    for i in range(46): spots.append((BENCH[0] + 1.9 * (odd(i + 700) - .5), BENCH[2] - .16 + .42 * (odd(i + 750) - .5) - .6 * (odd(i + 700) - .5), .8 + .5 * odd(i + 770)))
    for i in range(90):
        x, z, size = NEAR[i % 4]
        turn, far = tau * odd(i + 800), size * (.42 + .55 * odd(i + 850) ** 1.5)
        spots.append((x + far * cos(turn), z + far * sin(turn), 1 + .8 * odd(i + 870)))
    for i, (x, z, size) in enumerate(spots):
        if z > 4 or (x - LAMP[0]) ** 2 + (z - LAMP[2]) ** 2 < .3: continue
        place, turn = (x, rise(x, z) + .004, z), (0, 360 * odd(i + 5000), 0)
        if len(drifts) < 5: drifts.append(s.mesh(f"Drift {i + 1}", drift(len(drifts) + 1), paints, place, turn, size))
        else: s.instance(drifts[i % 5], f"Drift {i + 1}", place, turn, size)

    # Leaves rise from a round patch on the ground. Some are in the air before the first frame.
    s.mesh("Leaf Patch", lathe([(0, .02), (.42, .02), (.42, .04), (0, .04)], 48), "Path Gravel", (LAMP[0], .02, LAMP[2]))
    s.tool("object_particles", action="apply", objects=["Leaf Patch"], showEmitter=False, lookObjects=names, startFrame=-144, endFrame=LAST, rate=230, burst=0, speed=.6, speedVariation=.5, life=3.9, lifeVariation=.25,
           size=.105, sizeVariation=.35, turn=183, turnVariation=.7, spreadDegrees=28.6, gravity=.16, drag=2.4, hit="bounce", bounce=.1, friction=.6, sizeOverLife=[[0, 0], [.04, 1], [.9, 1], [1, 0]], seed=21)
    # The vortex throws those out of the middle, so a lighter, quicker stream fills it. Most of these leaves have a short way.
    s.mesh("Inner Patch", lathe([(.09, 0), (.40, 0), (.40, .02), (.09, .02)], 48), "Path Gravel", (LAMP[0], .25, LAMP[2]))
    s.tool("object_particles", action="apply", objects=["Inner Patch"], showEmitter=False, lookObjects=names, startFrame=-48, endFrame=LAST, rate=430, burst=0, speed=.6, speedVariation=.5, life=.62, lifeVariation=.75,
           size=.09, sizeVariation=.35, turn=183, turnVariation=.7, spreadDegrees=28.6, gravity=.16, drag=11, hit="bounce", bounce=.1, friction=.6, sizeOverLife=[[0, 0], [.10, 1], [.8, 1], [1, 0]], seed=44)


def forces(s):
    def force(name, at, **settings): s.tool("force_field", action="add", name=name, position=list(at), affects=["particles"], **settings)
    force("Vortex", add(LAMP, (0, 1, 0)), kind="vortex", strength=2.1, radius=4, falloff=.15)
    force("Lift", add(LAMP, (0, 1.2, 0)), kind="wind", strength=3.6, radius=3.6, falloff=.2, direction=[0, 1, 0])
    force("Hold", add(LAMP, (0, .15, 0)), kind="attraction", strength=9, radius=3.4, falloff=1)
    force("Gusts", add(LAMP, (0, 1, 0)), kind="turbulence", strength=.3, swirlSize=.8, seed=5)


def light(s):
    # A blue sky from above, the last red light from behind, and the lamp, which does most of the work.
    softbox(s, "Evening Sky", (-3.5, 5.5, 4.2), (0, 1, 0), (6, 5), 5, (.42, .55, 1))
    s.tool("object_add_light", name="Afterglow", kind="directional", color=[1, .46, .36], intensity=3.4, position=[4.4, 3, -4.6], target=[0, 1, 0])
    # Both lights of the lamp cast no shadows. The bench has its shadow as a sheet, and a ray traced picture would show it twice.
    s.tool("object_add_light", name="Lamp Light", kind="point", color=[1, .60, .26], intensity=30, range=14, castsShadows=False, position=list(add(LAMP, (0, 2.57, 0))))
    # Most of its light falls straight down and makes a warm pool around the foot.
    s.tool("object_add_light", name="Lamp Pool", kind="spot", color=[1, .60, .26], intensity=34, range=14, innerConeDegrees=6, outerConeDegrees=50, castsShadows=False,
           position=list(add(LAMP, (0, 2.57, 0))), target=list(add(LAMP, (.02, 0, 0))))
    s.tool("environment_set", preset="sunset", backgroundColor=HAZE, ambientIntensity=.12, hdriVisibleInBackground=False)
    s.tool("configure_atmosphere", fogDensity=.10, fogColor=HAZE, fogHeightFalloff=.03, fogStartDistance=5.5, fogMaxOpacity=.82)
    s.tool("configure_post_process", fxaaEnabled=True, ssaoEnabled=True, ssaoIntensity=1.2, bloomEnabled=True, bloomThreshold=2.2)
    camera(s, "Camera", (-.75, 2.05, 5.3), (.10, 1.12, 0), 31)
