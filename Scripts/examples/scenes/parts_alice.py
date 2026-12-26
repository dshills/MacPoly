"""Alice with the hammer on the newest body: her own head, hair and clothes from parts_fighter, full hands with fingerless grip, and the drawn look with calm skin and hair."""
from math import sin, atan2, pi, tau
from typing import NamedTuple
from scenes import parts_fighter as F

# Points of the newest body in high detail, chosen by the bones that move them: the head, the waist under the corset and the chest under the blouse.
HEAD = ((235, 550), (1340, 1408), (2403, 2720), (3517, 3590), (4831, 5465), (7050, 7190), (9603, 10874), (14059, 14354), (19259, 21800), (28153, 28730), (35075, 35534))
WAIST = ((65, 128), (2259, 2322), (4500, 4500), (4503, 4503), (4505, 4505), (4507, 4507), (4509, 4509), (4511, 4511), (4513, 4513), (4515, 4515), (4517, 4517), (4519, 4519), (4521, 4521),
         (4523, 4523), (4525, 4525), (4527, 4527), (4529, 4627), (4629, 4630), (4632, 4632), (4634, 4634), (4636, 4636), (4638, 4638), (4640, 4640), (4642, 4642), (4644, 4644), (4646, 4646),
         (4648, 4648), (4650, 4650), (4652, 4652), (4654, 4654), (4656, 4656), (8965, 8966), (8969, 8970), (8973, 8974), (8977, 8978), (8981, 8982), (8985, 8986), (8989, 8990), (8993, 8994),
         (8997, 8998), (9001, 9002), (9005, 9006), (9009, 9010), (9013, 9014), (9017, 9018), (9021, 9022), (9025, 9282), (17960, 17964), (17969, 17972), (17977, 17980), (17985, 17988),
         (17993, 17996), (18001, 18004), (18009, 18012), (18017, 18020), (18025, 18028), (18033, 18036), (18041, 18044), (18049, 18052), (18057, 18060), (18065, 18068), (18073, 18076),
         (18080, 18471), (18473, 18475), (18477, 18480), (18482, 18483), (18485, 18488), (18490, 18491), (18493, 18496), (18498, 18499), (18501, 18504), (18506, 18507), (18509, 18512),
         (18514, 18515), (18517, 18520), (18522, 18523), (18525, 18528), (18530, 18531), (18533, 18536), (18538, 18539), (18541, 18544), (18546, 18547), (18549, 18552), (18554, 18555),
         (18557, 18560), (18562, 18563), (18565, 18568), (18570, 18571), (18573, 18576), (18578, 18579), (18581, 18584), (18586, 18587), (18589, 18591), (18593, 18593))
CHEST = ((113, 116), (118, 124), (126, 170), (2307, 2354), (4596, 4596), (4599, 4599), (4601, 4601), (4607, 4607), (4609, 4609), (4611, 4611), (4613, 4613), (4615, 4615), (4617, 4617), (4623, 4623),
         (4625, 4695), (4697, 4698), (4700, 4701), (4703, 4704), (4706, 4707), (4709, 4710), (4712, 4712), (4714, 4714), (4716, 4716), (4718, 4718), (4720, 4721), (4723, 4724), (4726, 4727),
         (4729, 4730), (4732, 4732), (9219, 9410), (10894, 10894), (10897, 10897), (10918, 10918), (10921, 10921), (14371, 14371), (14376, 14376), (14395, 14395), (14400, 14400), (18344, 18344),
         (18348, 18348), (18353, 18353), (18356, 18356), (18361, 18361), (18364, 18364), (18372, 18372), (18377, 18377), (18385, 18385), (18388, 18388), (18393, 18393), (18396, 18396),
         (18401, 18401), (18404, 18404), (18409, 18409), (18412, 18412), (18417, 18417), (18420, 18420), (18425, 18425), (18428, 18428), (18436, 18436), (18441, 18441), (18449, 18449),
         (18452, 18452), (18457, 18457), (18460, 18460), (18464, 18464), (18466, 18735), (18737, 18739), (18741, 18744), (18746, 18747), (18749, 18754), (18756, 18757), (18759, 18764),
         (18766, 18767), (18769, 18774), (18776, 18777), (18779, 18784), (18786, 18787), (18789, 18792), (18794, 18795), (18797, 18800), (18802, 18803), (18805, 18808), (18810, 18811),
         (18813, 18816), (18818, 18819), (18821, 18826), (18828, 18829), (18831, 18836), (18838, 18839), (18841, 18846), (18848, 18849), (18851, 18856), (18858, 18859), (18861, 18864),
         (18866, 18867), (18869, 18871), (18873, 18873), (21810, 21810), (21834, 21834), (21850, 21850), (21882, 21882), (28733, 28733), (28759, 28759), (28775, 28775), (28807, 28807))
HANDS = dict(kind="full")
KIND = {"Anime Skin": "skin", "Anime Cloth": "cloth", "Anime Hair": "hair", "Anime Eye": "flat", "Anime Glint": "flat", "Anime Metal": "metal", "Anime Leather": "leather", "Anime Face": "face", "Anime Stone": "scenery", "Anime Glow": "flat"}
BODY_KIND = dict(skin="skin", top="cloth", bottom="skin", shoes="leather", hair="hair", belt="leather")
# The handle rests behind her neck, below the hair: the middle of her hand, then a point at the nape.
ACROSS = ((-.318, 1.292 + F.LEG, .012), (.02, 1.352 + F.LEG, -.109))
# One skin from face to hands, with only a soft shadow under the chin, and hair as one pale mass.
CALM = dict(face=dict(tones=1, line=.83, rim=.03, bounce=.13, paper=.06, gradient=.45, receivedShadow=0, softness=.66,
                      inkColor=[.19, .058, .045], shadowColor=[.92, .77, .75]),
            skin=dict(rim=0, bounce=0, paper=0, gradient=.4, receivedShadow=.5, shadowColor=[.93, .76, .71]),
            cloth=dict(line=.62, innerLine=.33, rim=.10, bounce=.23, gradient=.70, softness=.13,
                       receivedShadow=.57, shadowColor=[.78, .59, .52], inkColor=[.22, .11, .08]),
            leather=dict(line=.61, innerLine=.28, rim=.12, bounce=.16, shineStrength=.35, inkColor=[.14, .07, .05]),
            hair=dict(line=.83, innerLine=.28, innerTint=.88, inkColor=[.18, .073, .040],
                      accentColor=[.80, .62, .42], shadowColor=[.86, .70, .50],
                      contact=.09, rim=.12, bounce=.17, softness=.29, shineStrength=.05, receivedShadow=.20, speckle=0, paper=.17))


HAIR_COLORS = {
    "honey": ("#e7b676", "#8c4a32", "#ffedbd"),
    "copper": ("#ca5937", "#863628", "#ffb577"),
    "walnut": ("#714036", "#412532", "#bf7750"),
    "midnight": ("#413455", "#261d3c", "#8471a5"),
}


def illustrate(s):
    """Apply the ink wash to the dressed character, keeping the individual colors and highlights."""
    names = [name for name, kind in KIND.items() if kind != "flat"]
    names.extend(f"Anime Body {part}" for part in BODY_KIND)
    s.tool("material_anime", materials=names, action="set", illustrated=True)


# A small lift on the painted face compensates for the dusk film curve.
ALICE_FACE = dict(CALM["face"], glow=.15)


def palette(hair):
    return HAIR_COLORS[hair] if isinstance(hair, str) else hair


def materials(s, hair="honey"):
    for name, kind in (*KIND.items(), *((f"Anime Body {part}", kind) for part, kind in BODY_KIND.items())):
        color = F.rgb(F.BODY["colors"][name.split()[-1]]) if name.startswith("Anime Body") else (1, 1, 1)
        if name == "Anime Body skin": color = F.rgb("#ffcfb6")
        if name == "Anime Body hair": color = F.rgb(palette(hair)[0])
        s.material(name, color, .8, 0)
        s.tool("material_anime", materials=[name], action="set", preset=kind, **(ALICE_FACE if kind == "face" else CALM.get(kind, {})))
    illustrate(s)


def longer(m, tier, by=(.095, .060, .025, 0)):
    """The skirt is cut shortest over her left thigh. Some more cloth there keeps it at the strap in a deep stance too."""
    top = max(p[1] for p in m.points); out = []
    for x, y, z in m.points:
        away = (atan2(x, z) - .50 + pi) % tau - pi
        out.append((x, y - by[tier] * F.smoothstep(.95, .25, abs(away)) * F.smoothstep(.02, .17, top - y), z))
    m.points = out; return m


def inward(line, by=.016):
    """The end of her left braid falls toward the middle, so that it doesn't hide the hand on her hip."""
    if line is F.BEHIND:
        # Drape both plaits over the blouse, keeping them clear of the hammer behind the neck.
        line = [(.068, 1.415, -.040), (.090, 1.385, .015), (.114, 1.345, .076),
                (.126, 1.285, .126), (.135, 1.205, .145), (.142, 1.120, .142),
                (.156, 1.035, .135), (.177, .980, .140)]
    top, low = line[0][1], line[-1][1]
    return [(x - by * F.smoothstep(.35, .95, (top - y) / (top - low)), y, z) for x, y, z in line]


def fighter(s, name="Hammer Alice", hair="honey", *, full_gloves=False, **options):
    """Add her, facing +Z with her feet on the ground at the origin. Call materials first, then stand or wind_up."""
    F.fighter(s, name, body=dict(hands=HANDS, bareLegs=True), places=(HEAD, WAIST, CHEST),
              braid_path=inward, fit_skirt=longer, hair_colors=tuple(map(F.rgb, palette(hair))), **options)
    gloves(s, name, full=full_gloves)
    return name


def gloves(s, name="Hammer Alice", *, full=False):
    """Dress the hands before solving the grip. Full gloves fit closer around the bent knuckles."""
    s.tool("character_dress", character=name, pieces=["gloves"], sleeves=1 if full else 0,
           length=1, looseness=.24 if full else .5, color="#5b3322", trim="#2f1912")
    for part in ("Gloves", "Gloves Trim"): s.tool("material_anime", materials=[f"{name} {part}"], action="set", preset="leather", contact=.5, contactSize=.01, wear=.35, wearSize=.006)


class Stance(NamedTuple):
    """World-space targets for the breathing loop, independent of her foot placement."""
    pelvis: tuple = (-.046, -.049, .01)
    lean: float = 5
    yaw: float = 1
    fist: tuple = (.05, .92, .24)
    right_pole: tuple = (-.24, .38, -.24)
    free_wrist: tuple = (.151, .964 + F.LEG + F.ARM, .081)
    fingers: tuple = (-.60, -.26, .68)
    palm: tuple = (-.86, .06, -.50)
    grip_curl: float = 0
    grip_spread: float = 0
    grip_thumb: float = 0
    free_thumb: float = 0


def stand(s, name="Hammer Alice", clip="Hammer Stand", *, across=ACROSS,
          feet=(.195, -.181), tilt=-6, mallet=None, left_pole=(.90, 1.28, -.16), secondary=None,
          stance=Stance(), reuse_rig=False):
    """Balance the mallet on the nape, with the free elbow outside the silhouette."""
    if not reuse_rig:
        F.take_mallet(s, name, splashed=True, mesh=mallet)
    grip, nape = across
    along = F.unit(F.sub(nape, grip))
    axis, angle, _ = F.turn_of((1, 0, 0), (0, -1, 0), F.unit(stance.fingers), F.unit(stance.palm))
    wrist = (-F.WRIST[0], F.WRIST[1], 0)
    keys = []
    for k in range(0, 96, 12):
        breath = sin(tau * k / 96)
        # The pelvis settles just after the shoulders. Both heels stay grounded.
        settle = sin(tau * k / 96 - .54)
        moves = [
            {"bone": "Hips", "offset": list(F.add(stance.pelvis, (.007 * settle, .003 * breath, 0)))},
            *F.turns("Hips", 0, 10, -8 + .7 * settle), *F.turns("Spine", 0, -6, 8 - .7 * settle),
            *F.turns("Chest", -2 - breath, -5, stance.lean), *F.turns("Head", -2 + .8 * breath, stance.yaw, tilt),
            {"bone": "Foot.L", "offset": [feet[0], 0, -.086]},
            {"bone": "Foot.L", "flat": True, "axis": [0, 1, 0], "degrees": 20},
            {"bone": "Foot.R", "offset": [feet[1], 0, .135]},
            {"bone": "Foot.R", "flat": True, "axis": [0, 1, 0], "degrees": -6},
            *F.grab(F.add(grip, (0, .003 * breath, 0)), along, stance.fist),
            {"bone": "Hand.L", "offset": list(F.sub(F.add(stance.free_wrist, (.007 * settle, 0, 0)), wrist))},
            {"bone": "Hand.L", "flat": True, "axis": list(axis), "degrees": angle},
        ]
        if secondary: moves += secondary(k/96, 4, False)
        keys.append({"frame": k, "moves": moves})
    if not reuse_rig:
        F.elbows(s, name, stance.right_pole, left_pole)
    s.tool("rig_animate", skeleton=f"{name} Rig", clip=clip, keys=keys, loopFrame=96)
    s.tool("character_hands", character=name, side="right", grip=f"{name} Mallet", clip=clip, wrist=False,
           curl=stance.grip_curl, spread=stance.grip_spread, thumb=stance.grip_thumb)
    s.tool("character_hands", character=name, side="left", pose="hip", spread=.15, curl=.06,
           thumb=stance.free_thumb, clip=clip, wrist=False)


# The handle on her right shoulder: the middle of her hand in front of the chest, then the point where it rests.
SHOULDER = ((-.215, 1.185 + F.LEG, .250), (-.150, 1.350 + F.LEG, -.040))


def planted_step(u, step):
    """Constant ground speed for nine keys, then lift before rolling off the toe."""
    contact = 9 / 16
    if u <= contact:
        return F.lerp(step, -step, u/contact), 0, 0
    t = (u-contact)/(1-contact)
    lift = F.sin(F.pi*t)
    return (F.lerp(-step, step, F.smoothstep(0, 1, t)), .104*lift,
            lift * (24 - 34*F.smoothstep(.24, .85, t)))


def stride(s, name="Hammer Alice", clip="Hammer Walk", long=32, across=SHOULDER, step=.25, reuse_rig=False, hand_drop=0, planted=False, secondary=None):
    """She walks on the spot with the hammer on her right shoulder, one hand on the handle, and the left arm swings."""
    if not reuse_rig: F.take_mallet(s, name, splashed=True)
    grip, rest = across
    d, keys, count = F.unit(F.sub(rest, grip)), [], 16
    for k in range(count):
        t = k / count
        a = F.tau * t                                   # the left heel lands at 0, the right one half a turn later
        bob, sway, twist = .014 * F.cos(2 * a + .5), .016 * F.sin(a), F.cos(a)
        moves = [{"bone": "Hips", "offset": [sway, -.040 - bob, 0]}, *F.turns("Hips", 2, -7 * twist, -3 * F.sin(a)), *F.turns("Spine", 1, 5 * twist, 2 * F.sin(a)),
                 *F.turns("Chest", 0, 5 * twist, 1.5 * F.sin(a) - 2), *F.turns("Head", 2, -3 * twist, 0)]
        for q, side, u in (("L", 1, t), ("R", -1, (t + .5) % 1)):
            if planted: z, y, pitch = planted_step(u, step)
            elif u < .6: z, y, pitch = F.lerp(step, -step, u / .6), .075 * F.smoothstep(.42, .6, u), F.lerp(-16, 0, F.smoothstep(0, .09, u)) + 38 * F.smoothstep(.40, .6, u)
            else:
                v = (u - .6) / .4
                z, y, pitch = F.lerp(-step, step, F.smoothstep(0, 1, v)), .075 * (1 - v) + .055 * F.sin(F.pi * v), F.lerp(38, -16, F.smoothstep(0, .85, v))
            moves += [{"bone": f"Foot.{q}", "offset": [-.030 * side, y, z]}, {"bone": f"Foot.{q}", "flat": True, "axis": [1, 0, 0], "degrees": pitch}]
        moves += F.grab(F.add(grip, (sway * .8, -bob * .8, .006 * twist)), d, (.25, .85, .45))
        swing = -.17 * twist                            # the free arm goes against its leg
        axis, angle, _ = F.turn_of((1, 0, 0), (0, -1, 0), F.unit((.10, -1, .12 + swing)), (-1, 0, 0))
        moves += [{"bone": "Hand.L", "offset": list(F.sub((.300 + sway, .905 + F.LEG + F.ARM - hand_drop + .5 * abs(swing) * .3, .045 + swing), (-F.WRIST[0], F.WRIST[1], 0)))}, {"bone": "Hand.L", "flat": True, "axis": list(axis), "degrees": angle}]
        if secondary: moves += secondary(t, long/24, True)
        keys.append({"frame": k * long // count, "moves": moves})
    if not reuse_rig: F.elbows(s, name, (-.42, 1.02, -.12), (.42, 1.15, -.60))
    s.tool("rig_animate", skeleton=f"{name} Rig", clip=clip, keys=keys, loopFrame=long)
    s.tool("character_hands", character=name, side="right", grip=f"{name} Mallet", clip=clip, wrist=False)
    s.tool("character_hands", character=name, side="left", pose="relaxed", clip=clip, wrist=False)


def wind_up(s, name="Hammer Alice", clip="Hammer Wind Up"):
    F.wind_up(s, name, clip, splashed=True)
    for side in ("right", "left"): s.tool("character_hands", character=name, side=side, grip=f"{name} Mallet", clip=clip, wrist=False)
