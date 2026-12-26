"""The Queen's courtyard, a moment before the croquet swing."""
from scenes import parts_alice as alice, parts_fighter as F, parts_alicestage as garden, parts_dusk as dusk

CLIP = "Hammer Wind Up"


def take(s, name):
    """A shorter shaft with a long leather grip, and the barrel turned to show its heart."""
    mallet = F.mallet(splashed=True)

    def adjust(p):
        x, y, z = p
        if y > .70:  # keep the bands, studs and ferrule together with the barrel
            x, y, z = .80 * x, .59 + .80 * (y - 1), .80 * z
        elif y >= .50:
            y = .28 + .70 * (y - .52)
        elif y >= .18:
            y = .175
        elif y <= -.20:
            y -= .052
        return F.rotate((x, y, z), (0, 58, 0))

    mallet.points = [adjust(p) for p in mallet.points]
    F.piece(s, f"{name} Mallet", mallet, F.KNUCKLES, (90, 0, 0))
    F.hold(s, name, "Hand.R", f"{name} Mallet")


def wind_up(s, name="Hammer Alice", clip=CLIP):
    """Keep both hands on one shaft, lean into the forward leg and look over the front shoulder."""
    take(s, name)
    high, direction = (-.286, 1.496, .065), F.unit((.461, .545, -.72))
    low = F.sub(high, F.mul(direction, .19))
    moves = [
        {"bone": "Hips", "offset": [.024, -.216, 0]},
        *F.turns("Hips", 2, -12, -4),
        *F.turns("Spine", 1, -14, -8),
        *F.turns("Chest", -2, -21, -6),
        *F.turns("Head", 17, 77, 12),
        {"bone": "Foot.L", "offset": [.479, 0, -.04]},
        {"bone": "Foot.L", "flat": True, "axis": [0, 1, 0], "degrees": 42},
        {"bone": "Foot.R", "offset": [-.479, 0, .12]},
        {"bone": "Foot.R", "flat": True, "axis": [0, 1, 0], "degrees": -19},
        *F.grab(high, direction, (-.19, .8, .31)),
        *F.grab(low, direction, (-.85, .10, .30), 1),
    ]
    F.elbows(s, name, (-.14, 1.37, -1), (.05, .84, 1))
    s.tool("rig_animate", skeleton=f"{name} Rig", clip=clip, keys=[{"frame": 0, "moves": moves}])
    for side in ("right", "left"):
        s.tool("character_hands", character=name, side=side, grip=f"{name} Mallet", clip=clip, wrist=False)


def build(s, quick=False, hair="honey"):
    s.tool("scene_new", template="empty")
    alice.materials(s, hair)
    alice.fighter(s, hair=hair, two_hands=True)
    wind_up(s)
    garden.materials(s)
    dusk.stage(s, quick=quick, wide=True)
    dusk.light(s, wide=True)
    s.camera = s.tool("object_add_camera", name="High Guard", position=[-.68, .76, 4.34],
                      target=[0, .94, 0], focalLengthMM=79, setActive=True)
    dusk.focus(s,s.camera)
    s.tool("animation_clip", clip=CLIP, activate=True)
    s.width, s.height = 1680, 1880
