"""A painted urn stands on its pedestal for a second. Then a blast tears it apart, with shards and clay dust.

The pieces wait until a force is strong enough to move them. The blast is an attraction with a negative strength that rests far
below the floor and jumps to the urn at BREAK. The clip holds the solver's motion, and the shards and the dust are live particles."""
from kit import *
from scenes.parts_effects import *
from scenes.parts_studio import camera, softbox

BREAK = 24
LAST = 95
FOOT = (0, .8701, 0)
HAZE = [.050, .028, .019]


def build(s):
    s.usdz_animation = False  # USDZ has no particles, so it shows the urn while it is whole
    s.tool("scene_new", template="empty", name="BreakingUrn")
    materials(s)
    floor_and_pedestal(s)
    hall(s)
    urn(s)
    light(s)
    s.tool("physics_scene", action="set", startFrame=0, endFrame=LAST, substeps=16)
    s.tool("clip_create", name="Blast Arrives", startFrame=0, endFrame=LAST)
    s.tool("keyframe_insert", clip="Blast Arrives", object="Blast", channel="translation", frame=0, value=[.1, -50, .03], interpolation="step")
    s.tool("keyframe_insert", clip="Blast Arrives", object="Blast", channel="translation", frame=BREAK, value=list(add(FOOT, (.10, .47, .03))), interpolation="step")
    s.tool("physics_simulate", action="run", sourceClip="Blast Arrives")
    picture_at(s, BREAK + 4)


def materials(s):
    s.material("Clay", (.56, .19, .08), .46)
    s.material("Dark Slip", (.035, .022, .02), .3)
    s.material("Clay Inside", (.88, .60, .40), 1)
    s.material("Pedestal Stone", (.34, .30, .26), .85)
    s.material("Dark Stone", (.10, .085, .075), .85)
    s.material("Joints", (.02, .017, .015), 1)
    for i in range(4):
        s.material(f"Slab {i + 1}", mul((.155, .132, .112), .72 + .17 * i), .62 + .08 * i)


def floor_and_pedestal(s):
    s.mesh("Ground", box(60, .2, 60), "Joints", (0, -.215, 0))
    obstacles(s, ["Ground"], .8)
    first = {}
    for i in range(-6, 7):
        for k in range(-8, 5):
            n = (i + 40) * 31 + k + 40
            stone = int(odd(n) * 3.99) + 1
            place, turn = (i + (.5 if k % 2 == 0 else 0), -.02 - .007 * odd(n + 500), k + .25), (.69 * (odd(n + 900) - .5), 0, 0)
            name = f"Slab {i + 7}-{k + 9}"
            if stone in first: s.instance(first[stone], name, place, turn)
            else: first[stone] = s.mesh(name, centered(.985, .04, .985), f"Slab {stone}", place, turn)
    parts = [("Plinth", .62, .12, 0), ("Shaft", .46, .66, .12), ("Cornice", .52, .05, .75), ("Top", .60, .07, .80)]
    for name, wide, high, y in parts:
        s.mesh(name, box(wide, high, wide), "Pedestal Stone", (0, y, 0))
    obstacles(s, [p[0] for p in parts])


def fluted(height):
    """A plain shaft with twenty flutes."""
    n, m = 80, Mesh()
    ring = [((.30 - .022 * abs(cos(tau * k / n * 10))) * cos(tau * k / n), (.30 - .022 * abs(cos(tau * k / n * 10))) * sin(tau * k / n)) for k in range(n)]
    low, high = ([m.point((x * w, y, z * w)) for x, z in ring] for y, w in ((0, 1.08), (height, .94)))
    m.face(low)
    m.face(high[::-1])
    for k in range(n): m.face((low[k], high[k], high[(k + 1) % n], low[(k + 1) % n]))
    return m


def hall(s):
    """Columns that go back into the haze, and a broken one on the floor."""
    foot = lathe([(0, 0), (.46, 0), (.46, .13), (.41, .15), (.43, .2), (.36, .26), (0, .26)], 64)
    made = False
    for row in range(4):
        for side, x in (("Left", -2.05), ("Right", 2.25)):
            place, names = (x, 0, -2.0 - 2.3 * row), (f"{side} Column {row + 1}", f"{side} Column Foot {row + 1}")
            if made:
                for source, name in zip(made, names): s.instance(source, name, place)
            else:
                s.mesh(names[0], fluted(6), "Dark Stone", place)
                s.mesh(names[1], foot, "Dark Stone", place)
                made = names
    s.mesh("Fallen Column", fluted(1.5).bend(lambda x, y, z: (y, -x, z)), "Dark Stone", (-1.55, .29, -1.0), (0, 20, 0))


def vase():
    """One closed shape: outside from the foot to the lip, and inside back down. Slots: 0 clay, 1 dark slip."""
    outer = smooth_line([(.115, 0), (.12, .03), (.075, .07), (.12, .14), (.215, .27), (.25, .40), (.215, .52), (.125, .61), (.105, .67), (.15, .73)])
    inner = smooth_line([(.135, .735), (.085, .67), (.10, .60), (.19, .51), (.224, .40), (.19, .28), (.10, .165), (.03, .13)])
    line, n, m = outer + inner, 96, Mesh()

    def slot(r, k):
        if r > len(outer) or r == 0: return 0
        y = line[r - 1][1]
        if y < .055 or y > .715 or .305 <= y <= .33 or .455 <= y <= .48 or .605 <= y <= .625: return 1
        if .345 <= y < .44: return int((k % 8 < 4) == (y > .39))
        return int(.12 <= y < .24 and k % 6 < 2)

    bottom = m.point((0, 0, 0))
    rings = [[m.point((r * cos(tau * k / n), y, r * sin(tau * k / n))) for k in range(n)] for r, y in line]
    top = m.point((0, .128, 0))
    for k in range(n):
        j = (k + 1) % n
        m.face((bottom, rings[0][k], rings[0][j]), 0, True)
        for r, (a, b) in enumerate(zip(rings, rings[1:]), 1): m.face((a[k], b[k], b[j], a[j]), slot(r, k), True)
        m.face((rings[-1][k], top, rings[-1][j]), 0, True)
    return m


def chip(seed):
    """A flat splinter with uneven corners."""
    m, n = Mesh(), 5
    ring = [((.28 + .24 * odd(seed * 10 + i)) * cos(tau * i / n), (.28 + .24 * odd(seed * 10 + i)) * sin(tau * i / n) * .8) for i in range(n)]
    top, low = [m.point((x, .09, z)) for x, z in ring], [m.point((x * .9, -.09, z * .9)) for x, z in ring]
    m.face(top[::-1])
    m.face(low)
    for i in range(n): m.face((top[i], top[(i + 1) % n], low[(i + 1) % n], low[i]))
    return m


def urn(s):
    s.mesh("Urn", vase(), ["Clay", "Dark Slip"], FOOT)
    s.tool("object_physics", action="apply", objects=["Urn"], kind="rigid", mass=5, friction=.7, bounce=.15, startsAsleep=True)
    s.tool("object_shatter", action="run", object="Urn", pieces=170, seed=11, focus=list(add(FOOT, (.17, .47, .10))), focusStrength=.62, insideMaterial="Clay Inside",
           hold=True, strength=14000, mass=5)

    # Shards and grains fly out of the clay. Neither their source nor their models are in the picture.
    for name, seed, paint, z in (("Shard", 1, "Clay", 0), ("Splinter", 5, "Clay Inside", .4), ("Dark Shard", 3, "Dark Slip", .8)):
        s.mesh(name, chip(seed), paint, (0, -3, z))
    source = add(FOOT, (.11, .47, .04))
    s.mesh("Chips", sphere(.17, 32, 20), "Clay", source)
    s.tool("object_particles", action="apply", objects=["Chips"], showEmitter=False, lookObjects=["Shard", "Splinter", "Dark Shard"], startFrame=BREAK, endFrame=BREAK + 1, rate=0, burst=520,
           speed=3.6, speedVariation=.8, life=6, lifeVariation=0, size=.015, sizeVariation=.8, turn=800, turnVariation=.8, spreadDegrees=46, gravity=1, drag=.6, hit="bounce", bounce=.25, friction=.6, seed=3)
    s.mesh("Dust", sphere(.15, 32, 20), "Clay Inside", source)
    s.tool("object_particles", action="apply", objects=["Dust"], showEmitter=False, look="ball", startFrame=BREAK, endFrame=BREAK + 5, rate=30000, burst=5500, speed=4.2, speedVariation=1,
           life=3, lifeVariation=.4, size=.0036, sizeVariation=.8, spreadDegrees=69, gravity=.25, drag=3.6, hit="stick", seed=9)
    s.tool("force_field", action="add", name="Blast", kind="attraction", strength=-700, radius=.24, falloff=1, affects=["rigid"], position=[.1, -50, .03])
    s.tool("force_field", action="add", name="Swirl", kind="turbulence", strength=1.3, swirlSize=.3, seed=4, affects=["particles"], position=[0, 1, 0])


def light(s):
    s.tool("object_add_light", name="Low Sun", kind="directional", color=[1, .58, .28], intensity=15, position=[-4.4, 2.5, -2.4], target=[0, .9, 0])
    softbox(s, "Warm Bounce", (2.2, 1.3, 3.2), (0, 1, 0), (2.4, 1.6), 6, (1, .72, .5))
    s.tool("environment_set", preset="sunset", backgroundColor=HAZE, ambientIntensity=.10, hdriVisibleInBackground=False)
    s.tool("configure_atmosphere", fogDensity=.16, fogColor=HAZE, fogHeightFalloff=.02, fogStartDistance=3.4, fogMaxOpacity=1)
    camera(s, "Camera", (.52, .66, 3.2), (.24, 1.09, 0), 41)
