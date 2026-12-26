"""Editable follow-through for the fitted Alice costume, in meters at bind pose."""
from collections import defaultdict
from math import atan2, degrees, hypot, pi, sin, tau


def fade(y, fixed, free):
    t = max(0., min(1., (y-fixed)/(free-fixed)))
    return t*t*(3-2*t)


def groups(points, chain):
    """Quantize a smooth vertical gradient so neighboring points can share a command."""
    bands = defaultdict(list)
    for i, (_, y, _) in enumerate(points, 1):
        for a, b, fixed, free in chain:
            if y >= free:
                break
        bands[a, b, round(256*fade(y, fixed, free))].append(i)
    return weights(bands)


def weights(bands):
    return [{"bones": {bone: n for bone, n in ((a, 256-share), (b, share)) if n},
             "vertexIDs": ids} for (a, b, share), ids in bands.items()]


def locks(points):
    """Leave the scalp and bangs attached to the head. Only the outer curls swing."""
    bands = defaultdict(list)
    for i, (x, y, _) in enumerate(points, 1):
        free = fade(abs(x), .101, .188)
        # Ease the lower ends loose while keeping the part and temple fixed.
        tip = fade(y, 1.642, 1.535) * fade(abs(x), .076, .125)
        share = max(free, .57 * tip)
        bands["Head", "Curl.L" if x > 0 else "Curl.R", round(256*share)].append(i)
    return weights(bands)


def bind(s, name, part):
    """Bind the hanging costume, plaits and loose hair to editable bones."""
    rig = name + " Rig"

    def child(parent, label, delta):
        s.tool("rig_extrude_bone", skeleton=rig, joint=parent, endpoint="tail", name=label, delta=delta)

    if part == "Hair":
        child("Head", "Curl.L", [.158, -.115, .058])
        child("Head", "Curl.R", [-.158, -.115, .058])
        obj = name + " Hair"
        s.tool("rig_set_weights", object=obj, skeleton=rig, weights=locks(s.shapes[obj][0]))
        return True
    if part.startswith("Braid "):
        side = part[-1]
        sign = 1 if side == "L" else -1
        plait, tip = "Plait."+side, "Tassel."+side
        child("Chest", plait, [.108*sign, -.143, .146])
        child(plait, tip, [.018*sign, -.32, .024])
        # The roots follow head turns. At shoulder height the weight transfers
        # to the blouse, keeping the plaits clear of the hammer on her back.
        chain = [("Head", "Chest", 1.555, 1.486), ("Chest", plait, 1.486, 1.38),
                 (plait, tip, 1.38, 1.20)]
    elif part == "Overskirt":
        child("Hips", "Train", [-.12, -.31, -.32])
        child("Train", "Train Hem", [-.18, -.27, -.12])
        chain = [("Hips", "Train", 1.025, .81), ("Train", "Train Hem", .81, .49)]
    elif part.startswith("Skirt "):
        if part == "Skirt 1":
            child("Hips", "Petticoat", [0, -.52, .10])
        # Give all four layers the same motion at the same height, including
        # lace and card suit appliques. Leave the waistband with the pelvis.
        chain = [("Hips", "Petticoat", 1.035, .79)]
    else:
        return False
    obj = name + " " + part
    s.tool("rig_set_weights", object=obj, skeleton=rig, weights=groups(s.shapes[obj][0], chain))
    return True


def response(phase, frequency, natural, damping):
    """Steady periodic response of a damped oscillator to harmonic forcing.

    Frequencies are cycles per second. Starting in the steady state keeps the
    first and last gait cycles identical, including the derivative at the seam.
    """
    ratio = frequency / natural
    a, b = 1-ratio*ratio, 2*damping*ratio
    return sin(phase-atan2(b,a))/hypot(a,b)


def curls(t, seconds, walking, wind=0):
    """Separate the lift at each temple from the heavier braids on the chest."""
    from scenes.parts_fighter import turns
    phase, f = tau*t, 1/seconds
    moves = []
    for sign, side in ((1, "L"), (-1, "R")):
        # Shorter, stiffer locks on her left answer the head turn first.
        natural = 2.35 if sign > 0 else 1.85
        flutter = response(phase + .36*sign, f, natural, .53)
        lift = response(phase*2 + .53*sign, f*2, natural, .58)
        sway = (3.1 if walking else 1.85)*flutter + sign*(1.6 if walking else .81)*lift
        moves += turns("Curl."+side, x=sign*1.6*lift, z=sway+5*wind)
    return moves


def movement(t, seconds, walking):
    """Counter the chest sway and hip twist with successively softer joints."""
    from scenes.parts_fighter import turns
    phase = tau*t
    f = 1/seconds
    # A 16 mm side-to-side root excursion drives the hanging plaits.
    lean = degrees(atan2(.016*(tau*f)**2, 9.81)) if walking else .38
    sway = lean * response(phase, f, 1.55, .56)
    end = lean * response(phase, f, .96, .51)
    bob = (1.1 if walking else .24) * response(2*phase+.5, 2*f, 1.65, .66)
    moves = []
    for sign, side in ((1, "L"), (-1, "R")):
        moves += turns("Plait."+side, z=.36*sway+.18*sign*bob)
        moves += turns("Tassel."+side, x=-abs(bob)*.7, z=.78*end+.24*sign*bob)
    twist = response(phase+pi/2, f, 1.18, .64)
    trail = response(phase+pi/2, f, .85, .56)
    moves += turns("Petticoat", x=-.48*bob, y=(3.4 if walking else .6)*twist, z=.4*sway)
    hem = response(phase+pi/2, f, .65, .63)
    moves += turns("Train", x=.6*bob, y=(5 if walking else 1.7)*trail, z=.76*end)
    moves += turns("Train Hem", x=(4 if walking else 1.8)*hem, z=(8 if walking else 2.5)*hem)
    return moves


def breeze(amount, hem=0):
    """Art direction for a single posed frame. Positive blows toward +X."""
    from scenes.parts_fighter import turns
    if not -1 <= amount <= 1:
        raise ValueError("Wind must be between -1 and 1.")
    moves = []
    for side in ("L", "R"):
        moves += turns("Plait."+side, z=3*amount)
        moves += turns("Tassel."+side, x=-3*abs(amount), z=9*amount)
    moves += turns("Petticoat", z=3*amount)
    moves += turns("Train", x=5*abs(amount), y=-8*amount, z=10*amount)
    if not -1 <= hem <= 1:
        raise ValueError("Hem must be between -1 and 1.")
    moves += turns("Train Hem", z=-18*hem)
    return moves
