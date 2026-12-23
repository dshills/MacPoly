from scenes.parts_product import *

TEETH, SMALL, MODULE = 45, 15, .0275
GEAR, DIRECTION = (-.5, 0, .1), -36.0


def tray():
    """The machined enclosure. Slots: 0 body, 1 dark floor, 2 bright edge."""
    m = Mesh()
    outer, inner = round_rect(2.5, 1.7, .16, 12), round_rect(2.3, 1.5, .09, 12)
    m.join(plate(round_rect(2.42, 1.62, .14, 12), .06, .015, slot=1), (0, .03, 0))
    m.join(plate(outer, .09, .02, slot=0, steps=3), (0, .08, 0))
    m.join(plate(offset(outer, -.018), .05, slot=1), (0, .16, 0))
    m.join(plate(outer, .23, .024, inner, 0, steps=3), (0, .2, 0))
    m.join(plate(offset(inner, .01), .04, slot=1), (0, .31, 0))
    for x in (-1, 1):
        for z in (-1, 1):
            m.join(cylinder(.1, .05, 40, bevel=.01, slot=1), (x * 1.02, 0, z * .64))
    return m


def cooling():
    """Fins milled in the front and side faces, inside dark pockets."""
    m = Mesh()
    m.join(plate(round_rect(.74, .13, .03), .004, slot=1), (.68, .315, .8485), (90, 0, 0))
    for i in range(15):
        m.join(box(.018, .11, .02, .006, 2), (.68 - .315 + i * .045, .26, .852))
    return m


def spring(radius, wire, height, turns, steps=32):
    """A compression spring with closed, ground ends on Y = 0."""
    path = []
    count = round(turns * steps)
    for i in range(count + 1):
        t = i / steps
        lift = smoothstep(.6, 1.6, t) * smoothstep(turns - .6, turns - 1.6, t)
        path.append((t, lift))
    total = sum(p[1] for p in path)
    y, points = wire, []
    for t, lift in path:
        closed = 1 - lift
        y += closed * wire * 1.7 / steps + lift * 0
        points.append([t, y, lift])
    free = (height - 2 * wire) - (points[-1][1] - wire)
    done = 0.0
    out = []
    for t, base, lift in points:
        done += lift
        out.append((radius * cos(tau * t), base + free * done / total, -radius * sin(tau * t)))
    return tube(out, wire, 14)


def crystal(width=.4, height=1.12, rows=26):
    """A square bar with a pointed top, with close lines at its edges so that subdivision keeps them crisp."""
    m, half = Mesh(), width / 2
    c = half * .86
    ring = [(half, -c), (half, 0), (half, c), (c, half), (0, half), (-c, half), (-half, c), (-half, 0), (-half, -c), (-c, -half), (0, -half), (c, -half)]
    levels = [(0, .86), (.012, .97), (.03, 1)] + [(.03 + (height * .8 - .03) * i / rows, 1) for i in range(1, rows)]
    levels += [(height * .8 - .012, 1), (height * .8 + .012, .965), (height * .9, .53), (height * .985, .13), (height, .05)]
    grid = [[(x * k, y, z * k) for x, z in ring] for y, k in levels]
    ids = m.grid(grid, True, flip=True)
    m.face(ids[0], 0)
    m.face(ids[-1][::-1], 0)
    return m


def build(s):
    """A gold gear train, a crimson spring and a twisted crystal, mounted in a machined titanium tray."""
    s.tool("scene_new", template="empty", name="MechanicalShowcase")
    s.material("AnodizedTitanium", (.50, .53, .58), .3, .95, surfacePattern="brushedMetal", patternScale=9)
    s.material("BlastedFloor", (.035, .038, .045), .55, .6)
    s.material("PolishedSteel", (.78, .8, .84), .14, 1.0)
    s.material("BlackSteel", (.03, .03, .035), .32, .8)
    s.material("MachinedGold", (.95, .66, .24), .2, 1.0)
    s.material("PolishedGold", (.98, .72, .30), .09, 1.0)
    s.material("ClearcoatCrimson", (.62, .02, .03), .22, .25, clearcoat=1.0, clearcoatRoughness=.04)
    s.material("SapphireGlass", (.13, .48, 1.0), .02, transmission=.985, ior=1.52, clearcoat=1.0, clearcoatRoughness=.02)
    s.material("EngravedInk", (.75, .78, .82), .5)
    s.material("StudioFloor", (.045, .05, .062), .36)

    s.mesh("StudioCyclorama", backdrop(24, 16, 9, 3.4), "StudioFloor", (0, 0, 0))
    s.mesh("ChassisBase", tray(), ["AnodizedTitanium", "BlastedFloor"])
    s.mesh("CoolingFins", cooling(), ["AnodizedTitanium", "BlastedFloor"])
    s.mesh("TrayScrew", cap_screw(.052, .06), ["PolishedSteel", "BlackSteel"], (-1.05, .35, .65), (0, 14, 0))
    for i, (x, z, turn) in enumerate(((1.05, .65, 40), (1.05, -.65, 3), (-1.05, -.65, 55)), 2):
        s.instance("TrayScrew", f"TrayScrew{i}", (x, .35, z), (0, turn, 0))
    s.mesh("FrontLabel", lettering("MACPOLY", .075, .15, .003).join(lettering("DRIVE UNIT 01  1:3", .034, .13, .003), (.012, 0, .085)),
           "EngravedInk", (-.72, .325, .849), (90, 0, 0))

    # The gear train. Both wheels turn in the GearDrive360 clip.
    floor = .35
    gear = wheel(TEETH, MODULE, .1, .085, 6, 2.2, .19)
    for k in range(6):
        a = tau * (k + .5) / 6
        gear.join(cap_screw(.021, .03, 1, 2, k * 17), (.137 * cos(a), .115, .137 * sin(a)))
    gear.join(lathe([(.0, .0), (.085, 0), (.085, .16), (.075, .17), (.028, .17), (.02, .16), (0, .16)], 48, 1))
    gear.join(round_text("45 T  M 2.75", MODULE * TEETH / 2 - .055, .032, weight=.13, depth=.002, slot=2), (0, .1, 0))
    gear_turn = 11.0
    s.mesh("PrecisionGear", gear, ["MachinedGold", "PolishedSteel", "BlackSteel"], (GEAR[0], floor + .1, GEAR[2]), (0, gear_turn, 0))
    reach, a = MODULE * (TEETH + SMALL) / 2 * 1.004, DIRECTION * pi / 180
    at = (GEAR[0] + reach * cos(a), GEAR[2] - reach * sin(a))
    pinion = plate(gear_outline(SMALL, MODULE), .15, .004, ring_like(gear_outline(SMALL, MODULE), .06))
    pinion.join(lathe([(0, .12), (.1, .12), (.1, .17), (.094, .176), (.06, .176), (.06, .24), (.052, .25), (0, .25)], 48, 1))
    pinion.join(box(.018, .006, .05), (0, .25, 0), slot=2)
    s.mesh("SteelPinion", pinion, ["PolishedSteel", "MachinedGold", "BlackSteel"], (at[0], floor + .075, at[1]),
           (0, meshing(TEETH, gear_turn, SMALL, DIRECTION), 0))
    seat = lathe([(0, 0), (.25, 0), (.25, .03), (.24, .04), (.15, .04), (.15, .085), (.142, .093), (0, .093)], 72)
    for k in range(4):
        a = tau * (k + .5) / 4
        seat.join(cap_screw(.024, .028, 1, 2, k * 23), (.2 * cos(a), .038, .2 * sin(a)))
    s.mesh("GearBearing", seat, ["AnodizedTitanium", "PolishedSteel", "BlackSteel"], (GEAR[0], floor, GEAR[2]))
    s.instance("GearBearing", "PinionBearing", (at[0], floor, at[1]), scale=(.76, .72, .76))

    # The spring, held between two cups on a guide rod.
    cup = lathe([(0, 0), (.31, 0), (.31, .035), (.3, .045), (.292, .045), (.292, .1), (.284, .108), (.276, .1), (.276, .05), (.13, .05), (.13, .1), (.12, .11), (0, .11)], 72)
    s.mesh("SpringCup", cup, "PolishedGold", (.74, floor, .3))
    s.mesh("CoilSpring", spring(.2, .036, .78, 6.5), "ClearcoatCrimson", (.74, floor + .05, .3))
    top = floor + .05 + .78
    s.mesh("SpringCap", lathe([(0, 0), (.12, -.05), (.13, -.04), (.13, 0), (.262, 0), (.27, .01), (.27, .05), (.262, .06), (.1, .06), (.092, .068), (.092, .12), (.082, .13), (0, .13)], 72),
           "PolishedGold", (.74, top, .3))
    s.mesh("GuideRod", cylinder(.045, .98, 40, bevel=.012), "PolishedSteel", (.74, floor + .05, .3))
    s.mesh("SpringNut", plate([(.085 * cos(tau * i / 6), .085 * sin(tau * i / 6)) for i in range(6)], .05, .008), "PolishedSteel", (.74, top + .13, .3), (0, 12, 0))

    # The crystal keeps its live subdivide and twist modifiers.
    base = lathe([(0, 0), (.33, 0), (.33, .04), (.32, .05), (.3, .05), (.29, .062), (.29, .1), (.282, .108), (0, .108)], 72)
    for k in range(8):
        a = tau * (k + .5) / 8
        base.join(screw(.02, .02, 1, k * 41), (.255 * cos(a), .108, .255 * sin(a)))
    s.mesh("CrystalSocket", base, ["AnodizedTitanium", "PolishedGold"], (.2, floor, -.42))
    s.mesh("TwistedCrystal", crystal(), "SapphireGlass", (.2, floor + .11, -.42), (0, 20, 0))
    s.modifier("TwistedCrystal", "subdivide", levels=2)
    s.modifier("TwistedCrystal", "simpleDeform", deformMode="twist", axis="y", angleDegrees=150.0)

    s.tool("animation_create_turntable", mode="spinObject", object="PrecisionGear", frameCount=72, fps=24, clipName="GearDrive360")
    start = meshing(TEETH, gear_turn, SMALL, DIRECTION)
    for frame in range(0, 73, 6):
        s.tool("keyframe_insert", clip="GearDrive360", object="SteelPinion", channel="rotation", frame=frame,
               value=[0, start - 3 * 360 * frame / 72, 0], interpolation="linear")

    s.tool("environment_set", preset="studio", backgroundColor=[.012, .015, .022], exposureStops=0.0, ambientIntensity=.22, hdriVisibleInBackground=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx")
    light(s, "KeySoftbox", (2.6, 3.4, 2.2), (0, .5, 0), (2.4, 1.6), (1, .92, .8), 11)
    light(s, "RimStrip", (-1.6, 2.6, -3.2), (0, .5, 0), (3.6, .8), (.75, .88, 1), 13)
    light(s, "FillCard", (-3.6, 1.5, 2.0), (0, .5, 0), (1.2, 2.4), (.5, .7, 1), 4)
    camera(s, "HeroCam", (1.25, 2.3, 4.55), (.03, .62, 0), 50, 8.0, 4.7)
    light(s, "WallGlow", (.2, 1.2, -3.4), (.2, 1.5, -8), (2.6, 1.6), (.4, .62, 1), 12)
    s.spp = 640
