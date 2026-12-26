"""A painted urn stands on its pedestal for a second. Then a blast tears it apart, with shards and clay dust.

The simulation starts at BREAK, and a clip without keys gives it the second before that. The blast is an attraction with a negative
strength that simply stands in the urn, so anybody can move it and simulate again. A gentle, wide push is tied to it. Beside the urn
the push topples it, because the blast itself does not reach that far. The clip holds the motion of the pieces, and the shards and the
dust are live particles."""
from kit import *
from scenes.parts_effects import *
from scenes.parts_hall import *
from scenes.parts_places import painted, real, texture
from scenes.parts_studio import camera, softbox

BREAK = 24
LAST = 71
FOOT = (0, .8701, 0)
BLAST = add(FOOT, (.10, .47, .03))
HAZE = [.050, .028, .019]
HAZINESS = .085
EYE = (.52, .66, 3.2)


def build(s):
    s.usdz_animation = False  # USDZ has no particles, so it shows the urn while it is whole
    s.light_motion = True
    s.tool("scene_new", template="empty", name="BreakingUrn")
    materials(s)
    floor_and_pedestal(s)
    hall(s)
    urn(s)
    light(s)
    shaft(s)
    s.tool("physics_scene", action="set", startFrame=BREAK, endFrame=LAST, substeps=16)
    s.tool("clip_create", name="Before the Blast", startFrame=0, endFrame=LAST)
    s.tool("physics_simulate", action="run", sourceClip="Before the Blast")
    picture_at(s, BREAK + 2)


def materials(s):
    s.material("Clay", (.56, .19, .08), .46)
    s.material("Painted Clay", (1, 1, 1), .42)
    paint_urn(s)
    texture(s, "Painted Clay", "Urn Painting")
    s.material("Dark Slip", (.035, .022, .02), .3)
    s.material("Clay Inside", (.88, .60, .40), 1)
    s.material("Clay Dust", (.20, .12, .08), 1)
    s.material("Joints", (.02, .017, .015), 1)
    real(s, "Pedestal Stone", "marble-white", tint=(.30, .235, .17), matte=.55)
    real(s, "Column Stone", "marble-white", tint=(.30, .235, .175), matte=.68)
    for i in range(4): real(s, f"Slab {i + 1}", "limestone", 768, tint=mul((.235, .205, .18), .74 + .15 * i), rough=.8 + .06 * i)
    for i in range(2): real(s, f"Wall Stone {i + 1}", "limestone", 768, tint=mul((.25, .205, .16), .64 + .15 * i))


def floor_and_pedestal(s):
    s.mesh("Ground", box(60, .2, 60), "Joints", (0, -.215, 0))
    obstacles(s, ["Ground"], .8)
    stones = Mesh()
    floor_stones(stones, (-7, 7), (-11, 3))
    s.mesh("Floor", stones, [f"Slab {i + 1}" for i in range(4)])
    # Moldings with sloped faces, so that no thin dark undersides show, and a frame around each side of the shaft.
    foot = [(.33, 0), (.33, .07), (.315, .085), (.315, .10), (.285, .125), (.265, .13), (.25, .155), (.23, .165)]
    head = [(.228, .735), (.24, .75), (.243, .765), (.262, .785), (.283, .797), (.287, .81), (.303, .822), (.303, .862), (.295, .87)]
    s.mesh("Pedestal Foot", square(foot), "Pedestal Stone")
    s.mesh("Pedestal Shaft", box(.44, .62, .44), "Pedestal Stone", (0, .15, 0))
    s.mesh("Pedestal Head", square(head), "Pedestal Stone")
    obstacles(s, ["Pedestal Foot", "Pedestal Shaft", "Pedestal Head"])
    made = {}
    for side in range(4):
        turn = (0, 90 * side, 0)
        for kind, size, places in (("Upright", (.055, .57, .02), ((-.193, .45, .225), (.193, .45, .225))), ("Rail", (.331, .055, .02), ((0, .1925, .225), (0, .7075, .225)))):
            for i, at in enumerate(places):
                name, place = f"Frame {kind} {side * 2 + i + 1}", rotate(at, turn)
                if kind in made: s.instance(made[kind], name, place, turn)
                else: made[kind] = s.mesh(name, bar(*size), "Pedestal Stone", place, turn)
        if side: s.instance("Wreath 1", f"Wreath {side + 1}", rotate((0, .46, .2205), turn), turn)
        else: s.mesh("Wreath 1", wreath(), "Pedestal Stone", (0, .46, .2205))


def stack(rings, up):
    """Rectangles on top of each other, joined by flat faces."""
    m = Mesh()
    rows = [[m.point(up(*p)) for p in ((-x, -y, h), (x, -y, h), (x, y, h), (-x, y, h))] for x, y, h in rings]
    m.face(rows[0][::-1])
    for a, b in zip(rows, rows[1:]):
        for k in range(4): m.face((a[k], a[(k + 1) % 4], b[(k + 1) % 4], b[k]))
    m.face(rows[-1])
    return m


def square(outline):
    """A square block with this outline on each side, half a width and a height at a time."""
    return stack([(x, x, y) for x, y in outline], lambda x, z, y: (x, y, -z))


def bar(w, h, d, cut=.015):
    """A bar with sloped front edges, which catch the light. They reach back to the shaft, so no dark underside shows. It faces +Z."""
    x, y, z = w / 2, h / 2, d / 2
    return stack([(x, y, -z), (x, y, z - cut), (x - cut, y - cut, z)], lambda x, y, z: (x, y, z))


def hall(s):
    """Columns that go back into the haze, a wall of old stones behind them, and an arch that opens on the evening."""
    foot = lathe([(0, 0), (.46, 0), (.46, .13), (.41, .15), (.43, .2), (.36, .26), (0, .26)], 48)
    made = False
    for row in range(4):
        for side, x in (("Left", -2.05), ("Right", 2.25)):
            place, names = (x, 0, -2.0 - 2.3 * row), (f"{side} Column {row + 1}", f"{side} Column Foot {row + 1}")
            if made:
                for source, name in zip(made, names): s.instance(source, name, place, (0, 90 * row + 45 * (x > 0), 0))
            else:
                s.mesh(names[0], fluted(6, 3, steps=6), "Column Stone", place)
                s.mesh(names[1], foot, "Column Stone", place)
                made = names
    paints, middle = ["Wall Stone 1", "Wall Stone 2"], 6.85  # Seen from the camera, the near post of the arch hides behind the urn
    m = Mesh()
    wall(m, 11.6, 6.4, opening=(middle, 1.25, 2.55), seed=3)
    arch_stones(m, middle, 1.25, 2.55, .75)
    s.mesh("Back Wall", m, paints, (-7.3, 0, -11.2))
    m = Mesh()
    wall(m, 11.2, 6.4, seed=8)
    s.mesh("Side Wall", m, paints, (4.3, 0, 0), (0, -90, 0))
    for name, size, at in (("Back Joints", (11.6, 6.4), (-7.3, 0, -11.222)), ("Side Joints", (11.2, 6.4), (4.322, 0, 0))):
        w, h = size
        m, hole = Mesh(), (middle - 1.4, middle + 1.4, 3.9)
        for x0, x1, y0 in (((0, hole[0], 0), (hole[1], w, 0), (hole[0], hole[1], hole[2])) if name == "Back Joints" else ((0, w, 0),)):
            m.face([m.point(p) for p in ((x0, y0, 0), (x1, y0, 0), (x1, h, 0), (x0, h, 0))])
        s.mesh(name, m, "Joints", at, (0, 0 if name == "Back Joints" else -90, 0))
    # The evening behind the arch shines a little by itself: a painted sky, and hills with cypresses cut out in front of it.
    painted(s, "Evening", 256, 256, evening)
    s.material("Evening View", (0, 0, 0), 1, emissive=[1, 1, 1])
    texture(s, "Evening View", "Evening", "emissive", "clampToEdge")
    s.tool("build_steps", label="Look", steps=[{"op": "material.set", "materialID": "Evening View", "settings": {"ior": 1}}])
    at, size, _ = farther((middle - 7.3, 0, -12.9), SKY)
    s.mesh("Evening View", Card([(-2.4, 0, 0), (2.4, 0, 0), (2.4, 4.8, 0), (-2.4, 4.8, 0)]), "Evening View", at, (0, 0, 0), size)
    for k, (shape, color) in enumerate(hills()):
        name = f"Hills {k + 1}"
        at, size, clear = farther((middle - 7.3, 0, -12.86 + .04 * k), SKY + .9 * (k + 1))
        s.material(name, (0, 0, 0), 1, emissive=clear(color))
        s.tool("build_steps", label="Look", steps=[{"op": "material.set", "materialID": name, "settings": {"ior": 1}}])
        s.mesh(name, shape, name, at, (0, 0, 0), size)


SKY = -15.48


def farther(at, z):
    """Moves something back to z so that the camera sees no difference: it grows as seen from there, and its color makes up for the
    haze in between. The sky and the hills stand .9 m apart this way. Closer together, the soft shading in corners drew a dark rim
    around every cypress."""
    more = (EYE[2] - z) / (EYE[2] - at[2])
    e = exp(HAZINESS * (at[2] - z) * 1.03)
    return add(EYE, mul(add(at, mul(EYE, -1)), more)), more, lambda color: [c * e - h * (e - 1) for c, h in zip(color, HAZE)]


class Card(Mesh):
    """One flat sheet with a whole picture on it."""
    def __init__(self, corners):
        super().__init__()
        self.face([self.point(p) for p in corners])

    def corner_uvs(self): return (0, 1, 1, 1, 1, 0, 0, 0)


def evening(u, v):
    """The sky around a low sun."""
    y = 1 - v
    sky = mix((.95, .40, .13), (.30, .15, .14), smoothstep(.22, .85, y + .06 * fbm(u * 3, y * 9, 0, 3, 5)))
    glow = exp(-((u - .30) ** 2 + (y - .30) ** 2) * 16)
    return farther((0, 0, -12.9), SKY)[2](mul(add(sky, mul((1.0, .55, .20), .55 * glow)), .50))


def hills():
    """Three rows of hills, the nearer the darker, and cypresses on the two in front. Flat shapes, 4.8 m wide, with their colors."""
    wide, n = 4.8, 160
    for far, (base, high, seed) in enumerate(((.30, .10, 3), (.235, .09, 7), (.15, .08, 12))):
        def top(u): return wide * (base + high * (fbm(u * 2.6 + seed, seed, 0, 4, seed) - .1))
        m = Mesh()
        line = [(m.point((wide * (i / n - .5), 0, 0)), m.point((wide * (i / n - .5), top(i / n), 0))) for i in range(n + 1)]
        for a, b in zip(line, line[1:]): m.face((a[0], b[0], b[1], a[1]))
        for i in range(7 if far else 0):
            u, tall = odd(i + 40 * far), wide * (.075 + .06 * odd(i + 60 * far)) * (.6 + .5 * far)
            x, foot, out, rows = wide * (u - .5), top(u) - .01, .002 + .001 * i, []
            # The outline of a cypress is a slim flame with a few loose twigs.
            for k in range(1, 40):
                t = k / 40
                half = tall * .13 * sin(pi * t ** .6) ** .7
                rows.append([m.point((x + side * half * (.88 + .24 * odd(k * 3 + i * 131 + far * 977 + (side > 0))), foot + tall * t, out)) for side in (-1, 1)])
            for a, b in zip(rows, rows[1:]): m.face((a[0], a[1], b[1], b[0]))
            m.face((rows[-1][0], rows[-1][1], m.point((x, foot + tall, out))))
        yield m, mul(mix((.42, .185, .095), (.075, .042, .032), (far + .25) / 2.25), .50)


OUTSIDE = [(.115, 0), (.12, .03), (.075, .07), (.12, .14), (.215, .27), (.25, .40), (.215, .52), (.125, .61), (.105, .67), (.15, .73)]
FADE = [[0, 1], [.55, 1], [1, 0]]


class Vase(Mesh):
    """Carries the painting once around the outside. The inside is plain clay."""
    def corner_uvs(self):
        for f, slot in zip(self.faces, self.slots):
            points = [self.points[c] for c in f]
            turn = atan2(sum(p[2] for p in points), sum(p[0] for p in points))
            for x, y, z in points:
                here = atan2(z, x)
                here += tau * round((turn - here) / tau)
                yield 1.06 - here / tau
                yield 1 - y / TALL


def vase():
    """One closed shape: outside from the foot to the lip, and inside back down. Slots: 0 painted outside, 1 clay inside.
    Where it breaks depends on every one of its faces, so the shape must stay as it is."""
    outer = smooth_line(OUTSIDE)
    inner = smooth_line([(.143, .734), (.0965, .67), (.1155, .606), (.206, .514), (.2405, .40), (.206, .276), (.1125, .150), (.03, .112)])  # about 1 cm of clay
    line, n, m = outer + inner, 96, Vase()
    bottom = m.point((0, 0, 0))
    rings = [[m.point((r * cos(tau * k / n), y, r * sin(tau * k / n))) for k in range(n)] for r, y in line]
    top = m.point((0, .110, 0))
    for k in range(n):
        j = (k + 1) % n
        m.face((bottom, rings[0][k], rings[0][j]), 0, True)
        for r, (a, b) in enumerate(zip(rings, rings[1:]), 1): m.face((a[k], b[k], b[j], a[j]), int(r > len(outer)), True)
        m.face((rings[-1][k], top, rings[-1][j]), 1, True)
    return m


def chip(seed):
    """A flat splinter with uneven corners."""
    m, n = Mesh(), 5
    ring = [((.28 + .24 * odd(seed * 10 + i)) * cos(tau * i / n), (.28 + .24 * odd(seed * 10 + i)) * sin(tau * i / n) * .8) for i in range(n)]
    top, low = [m.point((x, .05, z)) for x, z in ring], [m.point((x * .9, -.05, z * .9)) for x, z in ring]
    m.face(top[::-1])
    m.face(low)
    for i in range(n): m.face((top[i], top[(i + 1) % n], low[(i + 1) % n], low[i]))
    return m


def urn(s):
    s.mesh("Urn", vase(), ["Painted Clay", "Clay"], FOOT)
    s.tool("object_physics", action="apply", objects=["Urn"], kind="rigid", mass=5, friction=.7, bounce=.15)
    s.tool("object_shatter", action="run", object="Urn", pieces=170, seed=11, focus=list(add(FOOT, (.17, .47, .10))), focusStrength=.62, insideMaterial="Clay Inside",
           hold=True, strength=28000, mass=5)  # with 14000 it falls apart under its own weight
    thin_shards(s)

    # Shards and grains fly out of the clay. Neither their source nor their models are in the picture.
    for name, seed, paint, z in (("Shard", 1, "Clay", 0), ("Splinter", 5, "Clay Inside", .4), ("Dark Shard", 3, "Dark Slip", .8)):
        s.mesh(name, chip(seed), paint, (0, -3, z))
    # A grain of dust is smaller than a pixel. Eight triangles look the same there as the 224 of a ball, and there are almost 50,000 grains.
    s.mesh("Speck", sphere(.5, 4, 2), "Clay Dust", (0, -3, 1.2))
    # Crumbs and dust come off the clay itself, with hardly any speed of their own. The blast throws them just as it throws the
    # shards, so they fit wherever somebody puts it. Dust gets smaller toward the end of its life, so that none is left hanging in the air.
    skin = lathe([(r + .004, y) for r, y in OUTSIDE], 32, crease=180)
    s.mesh("Chips", skin, "Clay", FOOT)
    s.tool("object_particles", action="apply", objects=["Chips"], showEmitter=False, lookObjects=["Shard", "Splinter", "Dark Shard"], startFrame=BREAK, endFrame=BREAK + 1, rate=0, burst=620,
           speed=.5, speedVariation=.8, life=6, lifeVariation=0, size=.015, sizeVariation=.8, turn=800, turnVariation=.8, spreadDegrees=46, gravity=1, drag=.6, hit="bounce", bounce=.25, friction=.6, seed=3)
    # Three sorts of dust: a few grains that catch the light, many fine dim ones, and a powder that shows only where it is dense.
    for name, paint, frames, more in (
            ("Grit", "Clay Inside", 2, dict(look="ball", rate=2000, burst=520, speed=.6, size=.0032, sizeVariation=1, spreadDegrees=68.8, gravity=.6, drag=2.2, hit="stick", seed=9, life=3)),
            ("Dust", "Clay Dust", 3, dict(lookObjects=["Speck"], rate=40000, burst=11000, speed=.6, size=.0021, sizeVariation=1, spreadDegrees=74.5, gravity=.3, drag=3.6, hit="stick", seed=10, life=1.5, sizeOverLife=FADE)),
            ("Powder", "Clay Dust", 3, dict(lookObjects=["Speck"], rate=60000, burst=26000, speed=.5, size=.00105, sizeVariation=.8, spreadDegrees=74.5, gravity=.1, drag=4.4, hit="ignore", seed=11, life=1.1, sizeOverLife=FADE))):
        s.mesh(name, skin, paint, FOOT)
        s.tool("object_particles", action="apply", objects=[name], showEmitter=False, startFrame=BREAK, endFrame=BREAK + frames, speedVariation=1, lifeVariation=.4, **more)
    s.tool("force_field", action="add", name="Blast", kind="attraction", strength=-700, radius=.24, falloff=1, affects=["rigid", "particles"], position=list(BLAST))
    s.tool("force_field", action="add", name="Blast Push", kind="attraction", strength=-20, radius=.9, falloff=1, affects=["rigid", "particles"], position=list(BLAST))
    s.tool("object_reparent", object="Blast Push", parent="Blast")
    s.tool("force_field", action="add", name="Swirl", kind="turbulence", strength=1.3, swirlSize=.3, seed=4, affects=["particles"], position=[0, 1, 0])


def shaft(s):
    """One broad beam of the low sun that shows in the dust, on three thin sheets that lie along the light."""
    def beam(u, v):
        x = v * 2 - 1
        edge = smoothstep(1, .55, abs(x)) * (.72 + .5 * fbm(v * 7, 1, 0, 3, 4))
        return (1, .72, .42, clamp(edge * smoothstep(0, .22, u) * smoothstep(1, .55, u) * .15))
    painted(s, "Beam", 128, 128, beam, alpha=True)
    s.material("Light Beam", (.0, .0, .0), 1, emissive=[.72, .43, .21], doubleSided=True)
    texture(s, "Light Beam", "Beam", wrap="clampToEdge")
    texture(s, "Light Beam", "Beam", "emissive", "clampToEdge")
    s.tool("build_steps", label="Look", steps=[{"op": "material.set", "materialID": "Light Beam", "settings": {"alphaMode": "blend", "ior": 1}}])
    along, across = unit((4.6, -1.6, .9)), unit((1.6, 4.6, 0))
    for i in range(3):
        center = (.30, 1.62 + .03 * i, -.9 - .3 * i)
        corners = [add(center, add(mul(along, a * 2.9), mul(across, b * .36))) for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
        s.mesh(f"Light Beam {i + 1}", Card(corners), "Light Beam")


def light(s):
    s.tool("object_add_light", name="Low Sun", kind="directional", color=[1, .58, .28], intensity=15, position=[-4.6, 2.5, -.9], target=[0, .9, 0])
    softbox(s, "Warm Bounce", (2.2, 1.3, 3.2), (0, 1, 0), (2.4, 1.6), 3.2, (1, .72, .5))
    softbox(s, "Cool Fill", (-3.4, 2.6, 3.4), (-.6, 1.2, -2.5), (3, 3), 2.6, (.74, .80, 1))
    # A little light from the arch side, so that the old wall comes out of the dark.
    softbox(s, "Wall Glow", (1.2, 4.6, -7.2), (.2, 1.6, -11.2), (3.5, 1.2), 5.5, (1, .66, .42))
    s.tool("environment_set", preset="sunset", backgroundColor=HAZE, ambientIntensity=.10, hdriVisibleInBackground=False)
    s.tool("configure_atmosphere", fogDensity=HAZINESS, fogColor=HAZE, fogHeightFalloff=.02, fogStartDistance=3.4, fogMaxOpacity=1)
    s.tool("configure_post_process", fxaaEnabled=True, ssaoEnabled=True)
    camera(s, "Camera", EYE, (.22, 1.10, 0), 44)
