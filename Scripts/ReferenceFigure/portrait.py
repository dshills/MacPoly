"""Editable expressions for the fitted head, in the coordinates of its sculpt."""
from math import exp
from scenes import parts_fighter as F


def controls(scene, name):
    scene.tool("face_slider_edit", object=name, action="add")
    scene.tool("face_slider_edit", object=name, action="blink", on=True)


def expression(scene, clip, *, name="Hammer Alice", frame=0, smirk=None, arch=None, wink=None):
    """Key an expression without changing the head's resting sliders."""
    changes = []
    if smirk is not None:
        if not 0 <= smirk <= 1:
            raise ValueError("Smirk must be between 0 and 1.")
        changes.append(("Smirk", 0, smirk))
    if arch is not None:
        if not -1 <= arch <= 1:
            raise ValueError("Arch must be between -1 and 1.")
        changes.append(("Arch", arch, 0))
    if wink is not None:
        changes.append(("Blink", {"left": 1, "right": -1}[wink], 0))
    for slider, x, y in changes:
        scene.tool("face_slider_edit", action="move", slider=slider, object=name+" Head",
                   clip=clip, frame=frame, x=x, y=y)


def sculpt(m, scale):
    """Shape the eyes and mouth, then build three pads from five native shape keys."""
    m.morphs = {}
    skin_end = min(eye["eye"].start for eye in m.features.values())
    # Shape deltas are local distances. They go through the same scale and
    # vertical stretch below the eyes as set_head. Translation cancels out.
    def key(name, i, target):
        x, y, z = m.points[i]
        a, b, c = target
        def stretch(q):
            return min(q-1.470, 0)*.02 + q
        k = F.HEAD * scale
        m.morphs.setdefault(name, {})[i] = [round(d*k, 8) for d in (a-x, stretch(b)-stretch(y), c-z)]

    def slide(point, x, y):
        # Keep ink, lipstick and lash highlights at their original relief
        # above the cheek, even as they move across its curved surface.
        a, b, c = point
        depth = c - F.face_at(a, b)[2]
        return x, y, F.face_at(x, y)[2] + depth

    wine = F.rgb("#75182b")
    for i in m.lips:
        x, y, z = m.points[i]
        x *= 1.145
        y = 1.4296 + (y-1.4296)*1.09 + .0017*x/.020
        m.points[i] = slide(m.points[i], x, y)
        if m.colors[i][1] < .13:
            m.colors[i] = F.mix(m.colors[i], wine, .42)
        # Lift a single corner, with a little pressure on the other.
        lift = .0047 * F.smoothstep(-.006, .018, x) - .0006 * F.smoothstep(0, -.014, x)
        key("Smirk", i, slide(m.points[i], x + lift*.43, y + lift))

    for i in range(skin_end):
        x, y, z = m.points[i]
        if z < 0 or y < 1.397:
            continue
        # Warm reflected color on the cheeks with cooler, deeper sockets.
        u = abs(x)
        socket = exp(-((u-.034)/.026)**2 - ((y-1.481)/.013)**2)
        temple = F.smoothstep(.044,.083,u)*F.smoothstep(1.411,1.46,y)
        bridge = exp(-((x-.006)/.004)**2 - ((y-1.458)/.019)**2)
        m.colors[i] = F.mix(m.colors[i], F.rgb("#9d4c40"), .15+.35*socket+.14*temple+.15*bridge)
        if .003 < x < .034 and 1.413 < y < 1.447:
            # The diffuse crease at the mouth follows the lifted corner.
            amount = .0035 * exp(-((x-.020)/.007)**2 - ((y-1.431)/.007)**2)
            if amount > .00001:
                key("Smirk", i, slide(m.points[i], x+.43*amount, y+amount))

    for i in range(m.lips.stop, len(m.points)):
        if m.points[i][1] < 1.410:
            m.colors[i] = F.mix(m.colors[i], F.rgb("#af5741"), .15)

    for side, groups in m.features.items():
        suffix = " L" if side == 1 else " R"
        for region, indices in groups.items():
            for i in indices:
                x, y, z = m.points[i]
                u = (abs(x)-F.EYE_X) / F.EYE_W
                if region == "brow":
                    x *= .958
                    y -= .0014 + side*.0007
                    m.points[i] = slide(m.points[i], x, y)
                    weight = F.smoothstep(.066, .014, abs(x))
                    key("Arch"+suffix, i, slide(m.points[i], x+side*.001, y+.003+.008*weight))
                    continue
                # Keep the iris, whites and liner together as the aperture narrows.
                x = side*(.032 + .86*(abs(x)-F.EYE_X))
                y = F.EYE_Y + (y-F.EYE_Y)*.87
                m.points[i] = slide(m.points[i], x, y)
                if region == "eye":
                    m.colors[i] = F.mix(m.colors[i], F.rgb("#442b43"), .12)
                # Lashes retain thickness. The whites and iris fold behind
                # them and just inside the skin by the end of a blink.
                curve = F.EYE_Y - .0057 + .0038*u*u + .002*u
                if region == "eye":
                    target = (x, curve + .035*(y-F.EYE_Y), F.face_at(x, curve)[2]-.0016)
                else:
                    t = max(0, 1-u*u)
                    if region in ("upper", "fold"):
                        top = min(.93, u)
                        above = F.EYE_H*(.252*max(0, 1-top*top)**.63 + .192*top + .018)
                        above += max(0, u-.93)*F.EYE_W*.16
                        height = curve + y - (F.EYE_Y + .87*above)
                        if region == "fold":
                            height += .0025*t
                    else:
                        low = F.EYE_H*(-.324*t**.71 + .192*u + .018)
                        height = curve + y - (F.EYE_Y + .87*low)
                    target = slide(m.points[i], x, height)
                key("Blink"+suffix, i, target)


def wisps(m):
    """A side part, bent flyaways at the temples and long strands across the bow."""
    paths = [
        [(.014,1.597,.022), (.037,1.635,.031), (.071,1.648,.026), (.103,1.629,.013), (.100,1.595,.004)],
        [(.009,1.603,.022), (.005,1.633,.035), (-.015,1.647,.038), (-.037,1.624,.033), (-.062,1.591,.046)],
        [(.011,1.613,.074), (-.012,1.601,.115), (-.041,1.55,.132), (-.107,1.515,.12), (-.137,1.533,.076)],
        [(.001,1.618,.068), (-.035,1.611,.107), (-.070,1.562,.124), (-.114,1.547,.098), (-.164,1.559,.045)],
        [(.024,1.606,.079), (.058,1.595,.108), (.104,1.547,.099), (.136,1.534,.073), (.151,1.538,.062)],
        [(.062,1.564,.073), (.110,1.527,.084), (.126,1.495,.069), (.115,1.464,.054), (.098,1.453,.062)],
        [(-.073,1.531,.06), (-.113,1.484,.066), (-.158,1.447,.063), (-.165,1.415,.054), (-.145,1.393,.05)],
        [(-.072,1.520,.039), (-.114,1.479,.084), (-.155,1.458,.062), (-.182,1.410,.044), (-.159,1.378,.031)],
        [(-.009,1.600,.078), (-.063,1.597,.091), (-.117,1.571,.064), (-.168,1.510,.020), (-.202,1.502,.001)],
        [(-.073,1.548,.066), (-.106,1.513,.076), (-.149,1.491,.033), (-.198,1.460,-.005), (-.185,1.431,.016)],
        [(-.084,1.493,.057), (-.113,1.454,.072), (-.164,1.416,.054), (-.195,1.368,.045), (-.174,1.346,.023)],
        [(.051,1.601,.067), (.108,1.586,.061), (.139,1.556,.049), (.157,1.523,.070), (.141,1.511,.080)],
    ]
    for n, path in enumerate(paths):
        start = len(m.points)
        F.lock(m, path, .0021 if n%2 else .0018, .0014, (0,0,1), steps=21, sides=7, seed=n)
        for i in range(start,len(m.points)):
            m.colors[i] = F.mix(F.rgb("#915126"), m.colors[i], .72)

    # Broken arcs at the part and the temples. Each guide has a narrow
    # companion hair whose tip blows free of the heaviest part of the curl.
    layers = [
        (17, [(20,119,45), (39,137,52), (63,127,62), (89,91,59), (122,72,55), (153,76,32)]),
        (10, [(25,118,62), (4,132,70), (-32,135,52), (-72,119,29), (-115,111,14), (-148,122,25)]),
        (16, [(20,121,69), (2,120,110), (-28,95,130), (-56,50,134), (-97,20,122), (-145,24,86)]),
        (13, [(39,111,80), (58,84,106), (90,51,113), (121,35,104), (146,14,80), (136,-13,75)]),
        (12, [(-57,77,73), (-91,58,86), (-126,42,69), (-154,15,46), (-191,-1,30), (-217,10,12)]),
        (9, [(-69,51,41), (-101,36,60), (-142,23,45), (-175,-3,24), (-210,-11,11), (-236,-4,25)]),
        (11, [(-74,33,61), (-102,-6,70), (-138,-28,55), (-172,-69,42), (-169,-104,32), (-149,-130,31)]),
        (8, [(-81,21,49), (-105,-19,52), (-148,-52,37), (-181,-95,27), (-184,-141,30), (-165,-158,44)]),
        (12, [(84,38,72), (103,16,83), (108,-16,70), (132,-41,55), (145,-69,54), (134,-85,63)]),
        (8, [(-49,80,85), (-77,39,115), (-88,6,119), (-101,-14,103), (-123,-25,88)]),
    ]
    for n, (width, guide) in enumerate(layers):
        for fine in (False, True):
            path = []
            for i, (x, y, z) in enumerate(guide):
                f = i/(len(guide)-1) if fine else 0
                path.append(((x-8*f)/1000, 1.5+(y+f*(9 if n%2 else -12))/1000, (z+6*f)/1000))
            start = len(m.points)
            w = .0024 if fine else width/1000
            F.lock(m, path, w, w*.63, (0,0,1), steps=23, sides=6 if fine else 10, seed=n+41)
            shade = F.rgb("#ffcb80" if fine else "#743518")
            for i in range(start, len(m.points)):
                m.colors[i] = F.mix(shade, m.colors[i], .48 if fine else .65)
