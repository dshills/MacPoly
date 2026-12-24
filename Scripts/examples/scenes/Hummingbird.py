"""A hummingbird hovers at a trumpet flower in the morning sun: a close wildlife picture with a long lens.

One unit is about five centimetres. Everything is made in parts_hummingbird.py. The clip lets the wings beat and the bird sway.
"""
from pathlib import Path
import hashlib, inspect, tempfile
from kit import *
from scenes import parts_hummingbird
from scenes.parts_hummingbird import *

BIRD, YAW = (0.0, .10, 0.0), -16.0
BEAT, FRAMES = 15, 90


def turned(p, yaw=YAW): return rotate(p, (0, yaw, 0))


def wing_axes(stroke, rise, twist):
    """Axes of the right wing in the bird's frame. stroke: -90 is fully back, 90 fully forward. rise tips it toward the head.
    twist turns it about its leading edge."""
    head = unit((.50, .86, 0))
    front = unit((.86, -.50, 0))
    a, b, c = (x * pi / 180 for x in (stroke, rise, twist))
    span = unit(add(add(mul((0, 0, 1), cos(a) * cos(b)), mul(front, sin(a) * cos(b))), mul(head, sin(b))))
    chord = mul(head, -1)
    chord = unit(sub(chord, mul(span, dot(chord, span))))
    up = cross(chord, span)                       # span x up = chord
    chord, up = add(mul(chord, cos(c)), mul(up, sin(c))), add(mul(up, cos(c)), mul(chord, -sin(c)))
    return span, unit(up), unit(chord)


def beat(phase):
    """Stroke, rise and twist for a phase from 0 to 1. Phase 0 is the picture: the wings high and far back."""
    a = tau * phase
    return -6 - 36 * cos(a), 17 + 15 * cos(a) + 5 * sin(2 * a), 8 * cos(a) + 34 * sin(a - .25) * abs(sin(a)) ** .5


def texture(s, material, channel, image):
    s.tool("build_steps", label=f"{image} on {material}", steps=[{"op": "material.texture", "materialID": material, "channel": channel, "imageID": image}])


def pictures(s):
    # Painting takes a while, so finished pictures wait in the temporary folder until their code changes.
    source = inspect.getsource(parts_hummingbird)
    source = source[source.index("# ---- Painted pictures"):source.index("# ---- Feathers ---")] + source[source.index("# ---- Pictures ---"):]
    folder = Path(tempfile.gettempdir()) / f"macpoly-hummingbird-{hashlib.sha1(source.encode()).hexdigest()[:12]}"
    folder.mkdir(exist_ok=True)
    for name, make in (("Feathers", feather_picture), ("Flight Feather", flight_picture), ("Petal", petal_picture), ("Leaf", leaf_picture), ("Garden", garden_picture)):
        path = folder / (name.replace(" ", "") + ".png")
        if not path.exists(): make(path)
        s.tool("image_add", name=name, path=str(path))
    path = folder / "TailFeather.png"
    if not path.exists(): flight_picture(path, 256, 640, (.016, .022, .020), (.085, .070, .085))
    s.tool("image_add", name="Tail Feather", path=str(path))


def materials(s):
    white = (1, 1, 1)
    s.material("Emerald Feathers", white, .34, .88, iridescence=.55, iridescenceThicknessNM=330, doubleSided=True)
    s.material("Ruby Throat", white, .34, .92, iridescence=.55, iridescenceThicknessNM=480, doubleSided=True)
    s.material("Soft Feathers", white, .85, 0, subsurface=.30, subsurfaceColor=[1, .86, .66], doubleSided=True)
    s.material("Dark Feathers", white, .55, 0, ior=1.3, doubleSided=True)
    s.material("Wing Lining", white, .8, 0, doubleSided=True)
    s.material("Under Feathers", (.15, .15, .13), .9)
    s.material("Flight Feathers", white, .32, 0, subsurface=.30, subsurfaceColor=[.90, .78, .62], transmission=.46, ior=1.02, emissive=[.30, .26, .20], doubleSided=True)
    s.material("Tail Feathers", white, .42, 0, subsurface=.18, subsurfaceColor=[.62, .42, .40], iridescence=.12, iridescenceThicknessNM=390, doubleSided=True)
    s.material("Feather Shaft", (.13, .085, .055), .40, subsurface=.3, subsurfaceColor=[1, .6, .3])
    s.material("Eye", (.012, .007, .005), .05)
    s.material("Eye Glint", (1, 1, 1), .3, emissive=[1.6, 1.55, 1.4])
    s.material("Eye Ring", (.020, .019, .018), .55)
    s.material("Bill", (.014, .013, .014), .30, clearcoat=.35, clearcoatRoughness=.25)
    s.material("Bill Groove", (.003, .003, .003), .8)
    s.material("Feet", (.035, .028, .026), .6)
    s.material("Petals", white, .42, 0, subsurface=.48, subsurfaceColor=[1.0, .25, .22], doubleSided=True)
    s.material("Calyx", (.16, .20, .035), .45, subsurface=.5, subsurfaceColor=[.8, .75, .15], doubleSided=True)
    s.material("Filament", (.95, .74, .34), .45, subsurface=.5, subsurfaceColor=[1, .75, .3])
    s.material("Anther", (.80, .42, .05), .7)
    s.material("Pollen", (1.0, .66, .08), .75)
    s.material("Stigma", (.72, .80, .34), .35, subsurface=.5, subsurfaceColor=[.9, .95, .4])
    s.material("Leaves", white, .52, 0, subsurface=.5, subsurfaceColor=[.55, .85, .10], doubleSided=True)
    s.material("Vine", (.115, .16, .040), .55, subsurface=.3, subsurfaceColor=[.7, .8, .2])
    s.material("Tendril", (.24, .36, .070), .4, subsurface=.6, subsurfaceColor=[.8, .95, .25])
    s.material("Water", (.97, .99, 1.0), .015, transmission=1.0, ior=1.33)
    s.material("Garden", (0, 0, 0), .04, ior=1.0, emissive=[1.0, 1.0, 1.0], doubleSided=True)
    for material, image in (("Emerald Feathers", "Feathers"), ("Ruby Throat", "Feathers"), ("Soft Feathers", "Feathers"), ("Dark Feathers", "Feathers"), ("Wing Lining", "Feathers"), ("Flight Feathers", "Flight Feather"),
                            ("Tail Feathers", "Tail Feather"), ("Petals", "Petal"), ("Leaves", "Leaf")):
        texture(s, material, "baseColor", image)
    texture(s, "Garden", "emissive", "Garden")
    texture(s, "Flight Feathers", "emissive", "Flight Feather")   # morning light that shines through the vanes


def bird(s):
    s.tool("object_add_empty", name="Hummingbird")
    def part(name, smooth=0):
        if smooth: s.modifier(name, "subdivide", levels=smooth)
        s.tool("object_reparent", object=name, parent="Hummingbird", preserveWorld=False)
    put(s, "Body", body_core(), "Under Feathers"); part("Body", 1)
    coat_, _ = plumage()
    put(s, "Right Plumage", coat_, ["Emerald Feathers", "Ruby Throat", "Soft Feathers", "Dark Feathers"]); part("Right Plumage", 2)
    s.instance("Right Plumage", "Left Plumage", scale=(1, 1, -1)); part("Left Plumage")
    put(s, "Eyes and Bill", head_parts(), ["Eye", "Eye Ring", "Bill", "Bill Groove", "Eye Glint"]); part("Eyes and Bill", 1)
    put(s, "Feet", feet(), ["Feet", "Bill"]); part("Feet", 2)
    root, _ = skin(LAST - .75, 0, -.035)
    put(s, "Tail", tail(), ["Tail Feathers", "Feather Shaft", "Emerald Feathers"], root, (0, 0, -20)); part("Tail", 2)
    axes = wing_axes(*beat(0))
    put(s, "Right Wing", wing(), ["Flight Feathers", "Feather Shaft", "Emerald Feathers", "Wing Lining"], SHOULDER, euler(*axes)); part("Right Wing", 2)
    # The left wing mirrors the right one: same turn seen in a mirror, with its mesh flipped along its upper face.
    s.instance("Right Wing", "Left Wing", mirror(SHOULDER), euler(*left(axes)), (1, -1, 1)); part("Left Wing")
    s.place("Hummingbird", BIRD, (0, YAW, 0))


def mirror(p): return (p[0], p[1], -p[2])
def left(axes):
    """A mirrored wing is a turn after a flip of its own Y axis."""
    x, y, z = (mirror(a) for a in axes)
    return x, mul(y, -1), z


def flight(s):
    s.tool("clip_create", name="Hover", startFrame=0, endFrame=FRAMES - 1, fps=30, terminalKeyFrame=FRAMES)
    last = {}
    for f in range(FRAMES + 1):
        axes = wing_axes(*beat((f % BEAT) / BEAT))
        for name, a in (("Right Wing", axes), ("Left Wing", left(axes))):
            q = quaternion(*a)
            if name in last and sum(x * y for x, y in zip(q, last[name])) < 0: q = tuple(-x for x in q)
            last[name] = q
            s.tool("keyframe_insert", clip="Hover", object=name, channel="rotation", frame=f, value=list(q), interpolation="linear")
    for f in range(0, FRAMES + 1, 5):
        t = tau * f / FRAMES
        lift = .010 * cos(tau * f / BEAT)
        at = add(BIRD, (.020 * sin(t) * 1.0 - .012 * (1 - cos(t)), .022 * sin(2 * t) + lift - .010, .018 * sin(t + .6) - .018 * sin(.6)))
        s.tool("keyframe_insert", clip="Hover", object="Hummingbird", channel="translation", frame=f, value=list(at), interpolation="cubicHermite")
        s.tool("keyframe_insert", clip="Hover", object="Hummingbird", channel="rotation", frame=f, value=[0, YAW + 1.6 * sin(t), 1.5 * sin(2 * t)], interpolation="linear")


def frame_along(y, hint=(0, 0, 1)):
    """Axes of a turned object whose own +Y points along y."""
    y = unit(y); x = unit(cross(y, hint)); return x, y, cross(x, y)


def place_in(axes, at, size, p): return add(at, mul(add(add(mul(axes[0], p[0]), mul(axes[1], p[1])), mul(axes[2], p[2])), size))


def flowers(s):
    tip = add(BIRD, turned((.655, -.02, 0)))
    petals = ["Petals", "Calyx", "Filament", "Anther", "Pollen", "Stigma"]
    blooms = {"Trumpet Flower": (Trumpet(1), (-.84, .10, .36), 1.08, None), "Trumpet Flower Low": (None, (-.50, -.34, .78), .95, (1.62, -.98, .10)),
              "Trumpet Flower Far": (None, (-.30, .88, -.32), .82, (1.42, 1.12, -.95))}
    made, drops = {}, []
    for i, (name, (bloom, way, size, mouth)) in enumerate(blooms.items()):
        axes = frame_along(way, ((0, 0, 1), (.5, .8, 0), (1, 0, .3))[i])
        middle = mouth or add(tip, (.17, .0, .03))
        base = sub(middle, mul(axes[1], .86 * size))
        if bloom:
            put(s, name, bloom.mesh(), petals, base, euler(*axes), (size,) * 3)
            s.modifier(name, "subdivide", levels=2)
        else: s.instance("Trumpet Flower", name, base, euler(*axes), size)
        made[name] = (blooms["Trumpet Flower"][0], axes, base, size)
    rng = random.Random(12)
    # Water drops on the open petals, where the camera sees them.
    for name, n in (("Trumpet Flower", 17), ("Trumpet Flower Low", 12)):
        bloom, axes, base, size = made[name]
        tries = 0
        while n and tries < 4000:
            tries += 1
            a, v = rng.uniform(0, tau), rng.uniform(.56, .97)
            if bloom.lobe(a) < .45: continue
            p, k = bloom.at(a, v), bloom.normal(a, v)
            for sign in (1, -1):
                d = add(add(mul(axes[0], k[0] * sign), mul(axes[1], k[1] * sign)), mul(axes[2], k[2] * sign))
                if d[2] > .35 and d[1] > -.2:
                    q = place_in(axes, base, size, add(p, mul(k, sign * .003)))
                    if all(length(sub(q, o)) > .06 for o, *_ in drops):
                        drops.append((q, d, rng.uniform(.018, .030) if rng.random() < .65 else rng.uniform(.034, .052))); n -= 1
                    break
    # The vine and what grows on it.
    vine = curve([(2.55, -2.3, .0), (2.25, -1.5, -.25), (2.12, -.75, -.42), (2.16, -.05, -.50), (2.02, .55, -.62), (1.98, 1.15, -.70), (2.2, 1.9, -.75)], 40)
    stems = Sheet()
    stems.join(tube(vine, [lerp(.034, .022, i / 40) * (1 + .22 * exp(-((i % 8 - 4) / .8) ** 2)) for i in range(41)], 8), 0)
    def pedicel(name, along):
        _, axes, base, size = made[name]
        end = place_in(axes, base, size, (.10, -.04, 0))
        start = vine[along]
        a = add(add(start, mul(sub(end, start), .5)), (0, .03, 0))
        b = sub(end, mul(axes[1], .06 * size))
        stems.join(tube(curve([start, a, b, end], 8), [lerp(.019, .021, i / 8) for i in range(9)], 6), 0)
    pedicel("Trumpet Flower", 20); pedicel("Trumpet Flower Low", 12); pedicel("Trumpet Flower Far", 24)
    for i, (along, way, size) in enumerate(((28, (-.55, .62, .50), .66), (28, (-.10, .95, .30), .74), (27, (-.80, .20, .45), .62), (15, (.5, -.5, .7), .7), (32, (-.7, .5, .3), .55))):
        axes, start = frame_along(way), vine[along]
        base = add(start, mul(unit(way), .16))
        name = "Flower Bud" if i == 0 else f"Flower Bud {i + 1}"
        if i == 0:
            put(s, name, flower_bud(), ["Petals", "Calyx"], base, euler(*axes), (size,) * 3)
            s.modifier(name, "subdivide", levels=2)
        else: s.instance("Flower Bud", name, base, euler(*axes), size)
        end = place_in(axes, base, size, (.05, -.02, 0))
        stems.join(tube(curve([start, add(start, mul(sub(end, start), .5)), end], 5), .012, 6), 0)
    for i, (along, way, long, coils) in enumerate(((31, (-.75, .45, .45), .75, 3.2), (23, (-.35, .75, .7), .55, 2.6), (9, (-.8, -.2, .5), .72, 3.0))):
        stems.join(tendril(vine[along], way, long, coils, .075, i + 1), 1)
    put(s, "Vine and Tendrils", stems, ["Vine", "Tendril"])
    s.modifier("Vine and Tendrils", "subdivide", levels=1)
    shapes = {"Leaf": Leaf(.88, .44, 1), "Curled Leaf": Leaf(.80, .38, 5, .42, .55, 10)}
    leaves = ((33, (-.62, .25, .55), (0, .8, .6), 1.0), (26, (.70, .25, .50), (-.2, .9, .4), 1.05), (18, (.75, -.05, .55), (0, .8, .6), 1.1), (13, (-.80, -.42, .10), (-.2, .75, .65), 1.0),
              (10, (.65, .1, .6), (-.3, .7, .6), 1.0), (6, (-.85, .05, .35), (0, .75, .65), 1.15), (36, (.6, .5, .2), (-.4, .6, .7), 1.0), (22, (-.5, .55, -.60), (.2, .6, .75), .95), (4, (.3, .5, .8), (-.2, .6, .7), .9))
    for i, (along, way, up, size) in enumerate(leaves):
        kind = ("Leaf", "Curled Leaf")[i % 2]
        x = unit(way); z = unit(cross(x, up)); axes = (x, cross(z, x), z)
        base = add(vine[along], mul(x, .16 * size))
        name = kind if i < 2 else f"{kind} {i // 2 + 1}"
        if i < 2:
            put(s, name, shapes[kind].mesh(), ["Leaves", "Vine"], base, euler(*axes), (size,) * 3)
        else: s.instance(kind, name, base, euler(*axes), size)
        for _ in range(4 if i in (0, 3, 5) else 1):
            u, v = rng.uniform(-.7, .7), rng.uniform(.25, .85)
            k = shapes[kind].normal(u, v)
            if k[1] < 0: k = mul(k, -1)
            q = place_in(axes, base, size, add(shapes[kind].at(u, v), mul(k, .003)))
            drops.append((q, add(add(mul(axes[0], k[0]), mul(axes[1], k[1])), mul(axes[2], k[2])), rng.uniform(.022, .046)))
    s.tool("object_add_empty", name="Water Drops")
    for i, (q, d, size) in enumerate(drops):
        name = f"Water Drop {i + 1}"
        turn = euler(*frame_along(d, (1, 0, 0) if abs(d[2]) > .9 else (0, 0, 1)))
        if i == 0: put(s, name, Sheet().join(drop()), "Water", q, turn, (size,) * 3)
        else: s.instance("Water Drop 1", name, q, turn, size)
        s.tool("object_reparent", object=name, parent="Water Drops", preserveWorld=False)


def build(s):
    s.tool("scene_new", template="empty", name="Hummingbird")
    pictures(s); materials(s)
    put(s, "Garden", garden_dome(), "Garden")
    bird(s)
    flowers(s)
    flight(s)

    s.tool("environment_set", preset="emeraldForest", backgroundColor=[.42, .56, .50], exposureStops=0, ambientIntensity=.8, hdriRotationDegrees=0, hdriVisibleInBackground=False)
    s.tool("object_add_light", name="Morning Sun", kind="directional", position=[-5.5, 9.6, -7.5], target=[0, 0, 0], color=[1, .82, .55], intensity=15, castsShadows=True)
    s.tool("object_add_light", name="Soft Sky", kind="area", position=[-2.6, 4.2, 6.5], target=[0, -.1, 0], color=[.86, .94, 1], intensity=9, width=4, height=3, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", colorLook="neutral", filmGrain=0, anamorphicGlare=0, chromaticAberration=0, vignetteIntensity=.16, bloomIntensity=.18, bloomThreshold=1.2,
           ssaoRadius=.08, ssaoIntensity=.7)
    eye = add(BIRD, turned(skin(EYE[0], EYE[1])[0]))
    at = (.36, .22, 11.0)
    s.tool("object_add_camera", name="Long Lens", position=list(at), target=[.36, -.02, 0], focalLengthMM=100, setActive=True)
    far = sqrt(sum((a - b) ** 2 for a, b in zip(at, eye)))
    s.tool("camera_edit", action="set", camera="Long Lens", blur=True, fStop=.5, focusDistance=round(at[2] - eye[2], 3))
    s.camera, s.fstop, s.focus = "Long Lens", .5, round(at[2] - eye[2], 3)
    s.frame, s.spp, s.bounces, s.denoise = 0, 300, 10, False
