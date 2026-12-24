"""Autumn leaves whirl around an old street lamp in the evening haze, beside an empty bench.

All flying leaves are live particles. A vortex turns them, a wind lifts them, an attraction holds them near the lamp, and gusts stir them."""
from kit import *
from scenes.parts_effects import *
from scenes.parts_studio import camera, softbox

LAST = 119
LAMP = (-.35, 0, -.2)
BENCH, BENCH_TURN = (1.25, 0, -.35), 18.3
HAZE = [.40, .245, .145]
LEAVES = (("Red Leaf", (.52, .055, .018), 4, .42, .55), ("Orange Leaf", (.80, .24, .02), 0, .27, .8), ("Gold Leaf", (.86, .52, .05), 3, .38, .35), ("Brown Leaf", (.26, .10, .04), 0, .22, 1.1))


def build(s):
    s.usdz_animation = False  # USDZ has no particles
    s.tool("scene_new", template="empty", name="WhirlingLeaves")
    materials(s)
    s.mesh("Path", box(80, .2, 80), "Path", (0, -.2, 0))
    obstacles(s, ["Path"], .9)
    bench(s)
    lamp(s)
    trees(s)
    leaves(s)
    forces(s)
    light(s)
    s.tool("physics_scene", action="set", startFrame=0, endFrame=LAST)
    s.tool("clip_create", name="Evening Wind", startFrame=0, endFrame=LAST)
    picture_at(s, 60)


def materials(s):
    for name, color, *_ in LEAVES: s.material(name, color, .6)
    s.material("Path", (.115, .10, .088), .9)
    s.material("Bench Wood", (.21, .095, .045), .55)
    s.material("Iron", (.022, .024, .026), .4)
    s.material("Bark", (.05, .043, .04), .95)
    s.material("Lamp Glass", (1, .85, .62), .4, emissive=[5, 3.1, 1.5])


def bench(s):
    parts = [(f"Seat {i + 1}", (1.7, .035, .095), "Bench Wood", (0, .45, .17 - .115 * i), 0) for i in range(4)]
    parts += [(f"Back {i + 1}", (1.7, .095, .03), "Bench Wood", (0, .58 + .13 * i, -.27 - .03 * i), -12.6) for i in range(3)]
    for side, x in (("Left", -.72), ("Right", .72)):
        parts += [(f"{side} Front Leg", (.05, .44, .05), "Iron", (x, .22, .15), 0), (f"{side} Back Leg", (.05, .92, .05), "Iron", (x, .46, -.27), -5.7), (f"{side} Side", (.05, .04, .5), "Iron", (x, .42, -.04), 0),
                  (f"{side} Arm Rest", (.06, .035, .46), "Bench Wood", (x, .68, -.04), 0), (f"{side} Arm", (.045, .24, .045), "Iron", (x, .56, .15), 0)]
    for name, size, paint, at, tilt in parts:
        s.mesh(name, centered(*size), paint, add(BENCH, rotate(at, (0, BENCH_TURN, 0))), (tilt, BENCH_TURN, 0))
    obstacles(s, [p[0] for p in parts])


def lamp(s):
    s.mesh("Lamp Post", lathe([(0, 0), (.13, 0), (.13, .05), (.085, .09), (.07, .3), (.04, .36), (.032, 2.35), (.06, 2.4), (.06, 2.44), (0, 2.44)], 32), "Iron", LAMP)
    obstacles(s, ["Lamp Post"])
    s.mesh("Lamp Globe", sphere(.135, 40, 24), "Lamp Glass", add(LAMP, (0, 2.57, 0)))
    s.mesh("Lamp Hat", lathe([(0, .02), (.155, -.01), (.16, 0), (.03, .12), (0, .13)], 40), "Iron", add(LAMP, (0, 2.66, 0)))


def trees(s):
    for i, (x, z, r) in enumerate(((-4.4, -5.5, .20), (-2.4, -8.5, .25), (.9, -7.2, .21), (3.3, -9.8, .28), (4.9, -5.9, .23), (-6.6, -9.4, .3), (6.9, -9.0, .26))):
        s.mesh(f"Tree {i + 1}", lathe([(0, 0), (r * 1.6, 0), (r * 1.1, .35), (r, 1.2), (r * .7, 18), (0, 18)], 24), "Bark", (x, 0, z), (0, 0, 2.86 * (odd(i) - .5)))


def leaf(seed, lobes, wide, curl):
    """A leaf with points at its sides, folded along its rib and curled at the tip."""
    m, rows, n = Mesh(), [], 24
    for i in range(n + 1):
        t = i / n
        half = .004 if i == n else max(.012, wide * sin(pi * t ** .8) * (1 - .34 * abs(sin(pi * lobes * t)) if lobes else 1))
        rise, bend = curl * (t - .4) ** 2, .03 * sin(t * 5 + seed)
        rows.append([m.point(p) for p in ((bend - half, rise + half * .38, .5 - t), (bend, rise, .5 - t), (bend + half, rise + half * .30, .5 - t))])
    for a, b in zip(rows, rows[1:]):
        for k in range(2): m.face((a[k], a[k + 1], b[k + 1], b[k]))
    return m


def leaves(s):
    names = [s.mesh(name, leaf(i + 1, lobes, wide, curl), name, (i, -3, 0)) for i, (name, _, lobes, wide, curl) in enumerate(LEAVES)]
    # A carpet of leaves that stay where they are. It thins out away from the lamp and leaves the middle open.
    for i in range(900):
        far, turn, size = .5 + 5.2 * odd(i + 1000) ** .75, tau * odd(i + 2000), .085 + .055 * odd(i + 3000)
        x, z = LAMP[0] + far * cos(turn), LAMP[2] + far * sin(turn)
        if z < 3.7:
            s.instance(names[int(odd(i + 4000) * 3.99)], f"Fallen Leaf {i + 1}", (x, .008 + size * .05, z), (17.2 * (odd(i + 6000) - .5), 360 * odd(i + 5000), 0), size)

    # Leaves rise from a round patch on the ground. Some are in the air before the first frame.
    s.mesh("Leaf Patch", lathe([(0, 0), (1.15, 0), (1.15, .02), (0, .02)], 48), "Path", (LAMP[0], .02, LAMP[2]))
    s.tool("object_particles", action="apply", objects=["Leaf Patch"], showEmitter=False, lookObjects=names, startFrame=-96, endFrame=LAST, rate=150, burst=0, speed=.9, speedVariation=.5, life=4.6, lifeVariation=.25,
           size=.115, sizeVariation=.3, turn=183, turnVariation=.7, spreadDegrees=28.6, gravity=.16, drag=2.4, hit="bounce", bounce=.1, friction=.6, sizeOverLife=[[0, 0], [.04, 1], [.94, 1], [1, 0]], seed=21)
    # A few are carried past the camera.
    s.mesh("Leaf Gust", centered(.9, .5, .1), "Path", (-2.0, .55, 2.35))
    s.tool("object_particles", action="apply", objects=["Leaf Gust"], showEmitter=False, origin="volume", lookObjects=names, startFrame=-72, endFrame=LAST, rate=5, burst=0, speed=.2, speedVariation=.5, life=3.2, lifeVariation=.2,
           size=.13, sizeVariation=.25, turn=149, turnVariation=.7, spreadDegrees=57.3, gravity=.06, drag=1.6, hit="bounce", bounce=.1, friction=.6, seed=33)


def forces(s):
    def force(name, at, **settings): s.tool("force_field", action="add", name=name, position=list(at), affects=["particles"], **settings)
    force("Breeze", (-1.3, .8, 2.6), kind="wind", strength=1.5, radius=1.8, falloff=.3, direction=[1, 0, 0])
    force("Vortex", add(LAMP, (0, .9, 0)), kind="vortex", strength=5, radius=3, falloff=.4)
    force("Lift", add(LAMP, (0, .3, 0)), kind="wind", strength=2.6, radius=2.4, falloff=1, direction=[0, 1, 0])
    force("Hold", add(LAMP, (0, .95, 0)), kind="attraction", strength=9, radius=3.2, falloff=.2)
    force("Gusts", add(LAMP, (0, 1, 0)), kind="turbulence", strength=.7, swirlSize=.9, seed=5)


def light(s):
    softbox(s, "Evening Sky", (-4.5, 4.2, 3.6), (0, 1, 0), (5, 4), 9, (1, .80, .62))
    s.tool("object_add_light", name="Last Sun", kind="directional", color=[1, .66, .40], intensity=4.5, position=[5, 2, -5], target=[0, 1, 0])
    s.tool("object_add_light", name="Lamp Light", kind="point", color=[1, .68, .36], intensity=14, range=9, castsShadows=False, position=list(add(LAMP, (0, 2.57, .18))))
    s.tool("environment_set", preset="sunset", backgroundColor=HAZE, ambientIntensity=.30, hdriVisibleInBackground=False)
    s.tool("configure_atmosphere", fogDensity=.13, fogColor=HAZE, fogHeightFalloff=.05, fogStartDistance=4.5, fogMaxOpacity=.96)
    camera(s, "Camera", (-.55, .40, 3.95), (.22, 1.22, 0), 30)
