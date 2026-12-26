"""A grinning cat on a velvet cushion, freshly designed from Carroll's public-domain book."""
from math import cos, sin, tau
import random
from scenes import parts_wonder as W
from kit import Mesh, sphere, lathe, torus, tube

NAME = "Cheshire Cat"
TAIL = "Question mark"
CLIP = "A little mischief"


def stripes(s):
    """One continuous curled tail. Its pivot lies at the root under the haunches."""
    line = W.curve([(0, 0, 0), (-.20, .02, -.04), (-.33, .18, -.04), (-.28, .33, .01),
                    (-.14, .38, .06), (-.045, .316, .09), (-.105, .259, .112)], 66)
    m = W.Paint()
    for i in range(11):
        m.now = W.rgb(("#22426b", "#58c7bd")[i % 2])
        path = line[6 * i:6 * i + 7]
        r = [.048 - .015 * (6 * i + j) / 66 for j in range(7)]
        m.join(tube(path, r, 16), slot=W.HAIR)
    m.join(sphere(.034, 16, 10), path[-1], slot=W.HAIR)
    W.figure(s, TAIL, m, (-.46, .092, -.066))


def perch(s):
    """The velvet seat and its gilt piping sit on a carved, fluted stand."""
    s.material("Plum", W.rgb("#873453"), .8)
    s.material("Brass", W.rgb("#e4af55"), .32, .68)
    s.material("Teak", W.rgb("#412345"), .36, .1)
    s.material("Fireflies", (0, 0, 0), emissive=[4, 2.8, .75])
    p = (-.125, -.022, 0)
    s.mesh("Velvet", sphere(1, 80, 36), "Plum", p, scale=(.846, .123, .464))
    s.mesh("Gold braid", torus(1, .008, 112, 8), "Brass", p, scale=(.846, 1, .464))
    profile = [(0, -.34), (.60, -.34), (.623, -.29), (.68, -.25), (.79, -.19), (.81, -.135), (.80, -.099), (0, -.099)]
    s.mesh("Carved walnut", lathe(profile, 96), "Teak", p, scale=(1, 1, .54))
    gold = Mesh()
    for y, r in ((-.268, .66), (-.232, .719), (-.16, .815), (-.094, .8)):
        gold.join(torus(r, .008, 96, 8), (0, y, 0))
    for i in range(64):
        a = tau * i / 64
        gold.join(sphere(1, 8, 6), (.793 * sin(a), -.198, .793 * cos(a)), scale=(.019, .023, .019))
    s.mesh("Inlaid brass", gold, "Brass", p, scale=(1, 1, .54))
    s.mesh("Foot", lathe([(0, -.87), (.27, -.87), (.24, -.79), (.19, -.71), (.12, -.58),
                           (.18, -.46), (.34, -.42), (.48, -.34), (0, -.34)]), "Teak", p)
    m = Mesh()
    rng = random.Random(85)
    for i in range(130):
        x, y, z = rng.uniform(-1.9, 1.8), rng.uniform(-.84, 1.2), rng.uniform(-2.3, -.45)
        if abs(x) < .92 and -.2 < y < .58: continue
        m.join(sphere(.002 + .007 * rng.random() ** 3, 8, 5), (x, y, z))
    s.mesh("Garden lights", m, "Fireflies")


def build(s):
    s.tool("scene_new", template="empty")
    W.wonder_materials(s)
    perch(s)
    W.cat(s, NAME, at=(0, .073, 0))
    stripes(s)
    s.tool("environment_set", preset="studio", backgroundColor=[.025, .010, .058],
           ambientIntensity=.4, hdriVisibleInBackground=False)
    for name, pos, power, color in (("Moon", (-2, 2.5, 1.9), 2.3, [.72, .98, 1]),
                                    ("Honey", (2, 1.05, 1.4), 1.7, [1, .72, .5]),
                                    ("Edge", (-1, 1, -2), 5.5, [.55, .55, 1])):
        s.tool("object_add_light", name=name, kind="directional", position=list(pos),
               target=[0, .1, 0], intensity=power, color=color, castsShadows=name=="Moon")
    s.tool("configure_post_process", toneMapper="neutral", ssaoEnabled=True)
    s.camera = s.tool("object_add_camera", name="Grin", position=[.27, .54, 2.44],
                      target=[-.117, .207, 0], focalLengthMM=47, setActive=True)
    s.tool("clip_create", name=CLIP, fps=24, startFrame=0, endFrame=71, terminalKeyFrame=72)
    for i in range(9):
        a = i * tau / 8
        for name, angles in ((TAIL, [6 * sin(a), 12 * sin(a), 7 * sin(2 * a)]),
                             (NAME + " Head", [4 + 3 * sin(a), 14 + 6 * sin(a), -7 + 5 * sin(a)])):
            s.tool("keyframe_insert", clip=CLIP, object=name, channel="rotation", frame=i * 9,
                   value=angles, interpolation="linear")
    s.tool("animation_clip", clip=CLIP, activate=True)
    s.width, s.height = 2000, 1500
