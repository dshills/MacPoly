"""Fit the hand-built Alice costume and hammer rig to an upright illustration."""
from math import atan2, degrees, sin, cos, tau
from random import Random

import costume
import drape
import portrait
from measure import measure
from scenes import parts_alice as alice, parts_fighter as F, parts_alicestage as garden, parts_dusk as dusk


def bound(x, low, high):
    return max(low, min(x, high))


def measurements(report):
    fit, size, sole = measure(report, F.TALL)
    p = report["joints"]
    if "rightWrist" not in p or p["rightWrist"][2] < .35:
        raise ValueError("Show the right hand holding the mallet.")
    aspect = report["width"] / report["height"]
    scale = F.TALL / size
    dx = lambda a, b: (p[a][0] - p[b][0]) * scale * aspect
    if dx("leftEye", "rightEye") < .015 or dx("leftAnkle", "rightAnkle") < .05:
        raise ValueError("Use a front view with both eyes visible and feet apart.")
    if dx("rightWrist", "neck") > -.1 or abs(p["rightWrist"][1]-p["neck"][1])*scale > .24:
        raise ValueError("The mallet hand should be near shoulder height on the left of the picture.")
    # Keep the costume's bind proportions. Move the feet relative to the rest
    # ankles and constrain reach so the elbow has room to bend.
    tilt = degrees(atan2((p["rightEye"][1]-p["leftEye"][1])*scale, dx("leftEye", "rightEye")))
    # Share the lateral shift with the bent knees. The free hand tracks the
    # belt even when the picture puts the weight on the opposite leg.
    balance = .5 * (dx("root", "leftAnkle") + dx("root", "rightAnkle"))
    return dict(size=size, balance=bound(.6*balance, -.035, .045), sole=sole, headScale=bound(fit["head"] * F.TALL / .159, .95, 1.14),
                feet=[bound(dx("leftAnkle", "root")-.073, .03, .235),
                      bound(dx("rightAnkle", "root")+.073, -.25, -.03)],
                tilt=bound(tilt, -8, 12)-2,
                # The artwork shows the wrist. Allow for the curled hand above
                # it and foreshortening of the shaft as it passes behind the head.
                grip=[bound(.87*dx("rightWrist", "neck"), -.395, -.26),
                      bound((sole-p["rightWrist"][1])*scale+.119, 1.44, 1.555), -.01])


def freckles(m):
    rng = Random(73)
    for sign in (-1, 1):
        for _ in range(34):
            x = sign * rng.uniform(.008, .054)
            y = rng.uniform(1.448, 1.463)
            radius = rng.uniform(.00028, .00105)
            ring = [(radius*cos(k*tau/8), radius*sin(k*tau/8)) for k in range(8)]
            F.patch(m, (x, y), ring, F.rgb(rng.choice(["#bf7359", "#d19170", "#dd9b7c"])),
                    F.face_at, .00083, 1, F.FACE_)


def style(part, m, head_scale, hair_preset=None):
    if part == "Head":
        portrait.sculpt(m, head_scale)
        freckles(m)
    elif part == "Hair":
        start = len(m.points)
        portrait.wisps(m)
        if hair_preset:
            F.tint_hair(m, tuple(map(F.rgb, alice.palette(hair_preset))), start)
    if part in ("Head", "Hair", "Ribbon"):
        def adjust(x, y, z):
            k = 1 + (head_scale-1)*F.smoothstep(1.385, 1.426, y)
            if part == "Ribbon":
                x -= .033
                y -= .017
            return x*k, 1.396+(y-1.396)*k, (z+.008)*k-.008
        m.points = [adjust(*point) for point in m.points]
    elif part.startswith("Braid"):
        # Keep the roots on the shoulders. A crosswind pulls the loose
        # ends past the ribbons, leaving the hand on her hip clear.
        def flow(x, y, z):
            loose = F.smoothstep(.995, .785, y)
            swing = F.smoothstep(1.35, .99, y)
            return (x-.026*swing-.072*loose if x < 0 else x+.006*swing-.028*loose,
                    1.415+(y-1.415)*.69+.026*loose, z+.016*F.smoothstep(1.35, 1.21, y)+.022*loose)
        m.points = [flow(*p) for p in m.points]
    elif part.startswith("Sleeve"):
        m.points = [(x, 1.283+(y-1.283)*.85, z*.85) for x, y, z in m.points]
    elif part.startswith("Skirt "):
        m.points = [costume.dress(*p) for p in m.points]


def hammer():
    m = F.mallet(splashed=True)
    # Narrow the barrel and ferrule together, retain the grip's cross section.
    def shape(x, y, z):
        if y > .70:
            return x*.71, .947+(y-1)*.53, z*.53
        return x*.76, y*.96 + .06*F.smoothstep(.18, .52, y), z*.76
    m.points = [shape(*p) for p in m.points]
    for face, slot in zip(m.faces, m.slots):
        if slot == F.LEATHER:
            for i in face:
                m.colors[i] = F.rgb("#ae7039" if m.points[i][1] > .72 else "#50221c")
    return m


def challenge(s, name="Hammer Alice", clip="Challenge", yaw=33, wind=0, hem=0, curls=False):
    # The right hand carries the hammer. Aim the free hand past the camera.
    wrist = (-F.WRIST[0], F.WRIST[1], 0)
    axis, angle, _ = F.turn_of((1, 0, 0), (0, -1, 0), F.unit((.36, .21, .92)), (0, 1, 0))
    moves = [
        {"bone": "Hips", "offset": [.04, -.092, .02]},
        *F.turns("Hips", 0, -15, 4), *F.turns("Spine", 5, -10, -4),
        *F.turns("Chest", 3, 1, -2), *F.turns("Head", -3, yaw, -5),
        {"bone": "Foot.L", "offset": [.20, 0, .21]},
        {"bone": "Foot.L", "flat": True, "axis": [0, 1, 0], "degrees": 16},
        {"bone": "Foot.R", "offset": [-.26, 0, -.16]},
        {"bone": "Foot.R", "flat": True, "axis": [0, 1, 0], "degrees": -31},
        *F.grab((-.39, 1.25, .12), F.unit((.016, .63, -.75)), (.12,.8,.24)),
        {"bone": "Hand.L", "offset": list(F.sub((.31, 1.33, .51), wrist))},
        {"bone": "Hand.L", "flat": True, "axis": list(axis), "degrees": angle}
    ]
    moves += drape.breeze(wind, hem)
    if curls:
        moves += drape.curls(.18, 4, False, wind)
    s.tool("rig_animate", skeleton=name+" Rig", clip=clip, keys=[dict(frame=0, moves=moves)])
    s.tool("character_hands", character=name, side="right", grip=name+" Mallet", clip=clip, wrist=False)
    s.tool("character_hands", character=name, side="left", pose="relaxed", spread=.48, curl=-.12, clip=clip)
    s.tool("animation_clip", clip=clip, activate=True)


def stand(s, fit, *, clip="Hammer Stand", reuse_rig=False, yaw=1, lift=0, wind=0, hem=0, curls=False):
    """A new stance may reuse the held prop and arm constraints without changing older clips."""
    shift = fit["balance"]
    stance = alice.Stance(pelvis=(shift, -.034, .01), lean=3, yaw=yaw, fist=(.26, .92, -.02),
                          right_pole=(.065, .92, -.48), free_wrist=(shift+.206, 1.118, .137),
                          fingers=(-.94, .06, .05), palm=(-.2, -.43, -1),
                          grip_curl=.13, grip_spread=-.16, grip_thumb=.25, free_thumb=.42)
    grip = list(fit["grip"])
    grip[1] = bound(grip[1] + lift, 1.40, 1.59)

    def secondary(t, seconds, walking):
        # Keep the two layers together at the waist through the full breath.
        # Let the outer hem, rather than the entire train, catch the gust.
        gust = [m for m in drape.breeze(wind, .55*hem) if m["bone"] != "Train"]
        gust += F.turns("Train", z=3*wind)
        if curls:
            gust += drape.curls(t, seconds, walking, wind)
        return drape.movement(t, seconds, walking) + gust

    alice.stand(s, clip=clip, reuse_rig=reuse_rig, across=(grip, (shift+.015, 1.594, -.134)), feet=fit["feet"], tilt=fit["tilt"],
                mallet=None if reuse_rig else hammer(), secondary=secondary, left_pole=(.59, 1.23, -.26), stance=stance)


def build(s, file, out, report, movie, *, rig_only=False, hair_preset=None):
    fit = measurements(report)
    hair = alice.palette(hair_preset) if hair_preset else (report["colors"]["hair"], "#643321", "#ffcf80")
    fit["hairPalette"] = hair
    h = F.TALL/fit["size"]
    s.tool("scene_new", template="empty")
    s.tool("scene_reference_picture", action="add", name="Alice illustration", path=str(file),
           height=h, position=[-1.6, (fit["sole"]-.5)*h, -.3], facing="front", locked=True)
    alice.materials(s, hair)
    alice.fighter(s, hair=hair, full_gloves=True, relaxed_braids=True, determined=True, bind_piece=drape.bind,
                  make_train=costume.train, make_belt=costume.accessories, tailor=lambda part, m: style(part, m, fit["headScale"], hair_preset))
    portrait.controls(s, "Hammer Alice Head")
    stand(s, fit, curls=True)

    def gait(t, seconds, walking):
        return drape.movement(t, seconds, walking) + drape.curls(t, seconds, walking)

    alice.stride(s, reuse_rig=True, hand_drop=.125, planted=True, step=.208, secondary=gait)
    # Leave the short walk focused. On the longer breathing loop the
    # expression changes once and returns to its starting values.
    for frame, smile, brow in [(0,.22,0), (32,.30,-.16), (65,.90,-.67), (96,.22,0)]:
        portrait.expression(s, "Hammer Stand", frame=frame, smirk=smile, arch=brow)
    challenge(s, curls=True)
    s.tool("animation_clip", clip="Hammer Stand", activate=True)
    s.tool("scene_save", path=str(out/"Alice Rig.macpoly"))
    if rig_only:
        s.tool("scene_validate")
    else:
        stage(s, out, fit["balance"], movie)
    return fit


def stage(s, out, shift, movie):
    """Add the cameras and garden to a fitted character without rebuilding it."""
    garden.materials(s)
    dusk.stage(s, quick=True, wide=True)
    dusk.light(s, wide=True)
    for name, pos, aim, mm in [
            ("Duel", [.52,.84,4.35], [0,1,0], 97),
            ("Garden", [-.27,.91,4.34], [.009,.874,0], 109),
            ("March", [-1.82,1.08,4.36], [0,1.01,0], 100),
            ("Portrait", [shift-.052,1.69,1.24], [shift-.012,1.64,0], 70)]:
        s.tool("object_add_camera", name=name, position=pos, target=aim, focalLengthMM=mm, setActive=name=="Garden")
        dusk.focus(s, name, portrait=name=="Portrait")
    s.tool("animation_clip", clip="Hammer Stand", activate=True)
    s.tool("motion_check", skeleton="Hammer Alice Rig", clips=["Hammer Stand", "Hammer Walk"])
    s.tool("scene_validate")
    s.tool("scene_save", path=str(out/"Alice.macpoly"))
    for view, clip, frame in [("Garden","Stand",0), ("Portrait","Stand",0), ("March","Walk",3), ("Duel","Challenge",0)]:
        s.tool("render_frame", camera=view, clip=clip if view=="Duel" else "Hammer "+clip, engine="raster", frame=frame, samples=4,
               width=1280, height=1320 if view=="Portrait" else 1920,
               outputPath=str(out/(view+".png")), includeBase64Image=False)
    if movie:
        s.tool("render_movie", camera="March", clip="Hammer Walk", engine="raster", samples=4,
               width=720, height=1080, format="mp4H264", outputPath=str(out/"Walk.mp4"))
        s.tool("render_movie", camera="Portrait", clip="Hammer Stand", engine="raster", samples=4,
               width=800, height=824, format="mp4H264", outputPath=str(out/"Expression.mp4"))
