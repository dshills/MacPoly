from scenes.parts_product import *

M = .0165
CENTRE, BARREL, THIRD, FOURTH, TOURBILLON = (0, 0), (-.33, .30), (.362, .16), (.366, -.27), (0, -.42)


def put(p, y):
    """Dial positions use y toward 12 o'clock, which is -Z."""
    return (p[0], y, -p[1])


def case():
    """Slots: 0 brushed sides, 1 polished edges."""
    m = Mesh()
    m.join(lathe([(0, 0), (1.0, 0), (1.06, .02), (1.13, .07), (1.155, .1), (1.155, .27), (1.13, .285)], 64, 0, crease=25))
    m.join(lathe([(1.13, .285), (1.15, .3), (1.15, .325), (1.13, .345)], 64, 1, crease=50))
    m.join(lathe([(1.13, .345), (1.06, .425), (1.045, .435), (1.0, .435), (.985, .425), (.975, .40), (.925, .272), (.925, .2)], 64, 1, crease=18))
    return m


def lug():
    """One lug, 0.17 wide in X, that reaches along -Z and bends down."""
    side = spline([(.80, .06), (1.1, .05), (1.38, -.02), (1.47, -.06), (1.52, -.03), (1.5, .06), (1.4, .16), (1.22, .25), (1.0, .285), (.80, .27)], 5)
    m = plate(side, .17, .022, steps=2, crease=40)
    return Mesh().join(m, rot=(0, 90, 0)).join(cylinder(.03, .012, 24, bevel=.004, slot=1), (.17, .02, -1.36), (0, 0, -90))


def strap(length_z=2.7, seed=3):
    """Padded leather with a square scale grain, from the lugs toward -Z. Slots: 0 top, 1 edge."""
    rng = random.Random(seed)
    m = Mesh()
    nx, nz = 26, 42
    cuts = [0.0]
    while cuts[-1] < length_z:
        cuts.append(cuts[-1] + rng.uniform(.13, .19))
    def edge(value, lines, width):
        return min(1, min(abs(value - q) for q in lines) / width)
    def shape(u, v):
        half = .445 - .04 * v / length_z
        x = u * half
        y = .10 * (1 - smoothstep(.0, 1.1, v)) + .035 - .01 * v
        pad = .075 * (1 - abs(u) ** 4) * smoothstep(-.02, .12, v) * (1 - .35 * v / length_z)
        row = next((i for i, q in enumerate(cuts) if q > v), len(cuts))
        wander = .02 * noise(x * 7, v * 7, 0, 5)
        across = [k * .16 + (.03 * _hash1(row, k)) + (.0 if row % 2 else .07) for k in range(-4, 5)]
        groove = min(edge(v + wander, cuts, .022), edge(x + wander, across, .02))
        inside = smoothstep(.86, .78, abs(u))
        scale = (groove ** .5) * .013 * inside + .003 * fbm(x * 30, v * 30, 0, 3)
        line = -.012 * smoothstep(.04, 0, abs(abs(u) - .885))
        return (x, y + pad + scale + line, -1.2 - v)
    rows = [[shape(2 * i / nx - 1, length_z * j / nz) for i in range(nx + 1)] for j in range(nz + 1)]
    m.grid(rows, slot=0)
    for sign, k in ((-1, 0), (1, nx)):
        curve = []
        for a in range(3):
            t = a / 2
            curve.append([(row[k][0] + sign * .018 * sin(pi * t), row[k][1] - .075 * t, row[k][2]) for row in rows])
        m.grid(curve, slot=1, flip=sign > 0)
    front = rows[0]
    m.grid([[(p[0], p[1] - .075, p[2]) for p in front], front], slot=1)
    for sign in (-1, 1):
        for j in range(int(length_z / .062)):
            v = .05 + j * .062
            a, b = shape(sign * .885, v), shape(sign * .885, v + .044)
            lift = (0, .008, 0)
            m.join(capsule(add(a, lift), add(b, lift), .0085, 4), slot=2)
    return m


def _hash1(a, b):
    return random.Random(a * 977 + b * 31).uniform(-1, 1)


def jewel(radius):
    """A ruby bearing in a gold setting. Slots: 0 gold, 1 ruby."""
    r = radius
    m = lathe([(r * 1.5, 0), (r * 1.5, r * .32), (r * 1.42, r * .4), (r * 1.12, r * .4), (r * 1.02, r * .3)], 40, 0)
    return m.join(lathe([(r * 1.04, 0), (r * 1.02, r * .3), (r * .8, r * .4), (r * .42, r * .36), (r * .26, r * .16), (r * .2, r * .05), (0, r * .05)], 40, 1, crease=80))


def bridge(points, widths, thick=.03):
    return plate(arm(points, widths), thick, .009, crease=30)


def escape_wheel(radius=.1, teeth=15, thick=.012):
    out = []
    for k in range(teeth):
        a = tau * k / teeth
        for r, d in ((.74, 0), (.76, .5), (.97, .86), (1.0, .8), (.98, .62), (.8, .28)):
            out.append((radius * r * cos(a + d * tau / teeth), radius * r * sin(a + d * tau / teeth)))
    out = sorted(out, key=lambda p: atan2(p[1], p[0]) % tau)
    m = plate(out, thick, .0015, ring_like(out, radius * .62))
    m.join(plate(circle(radius * .2, 24), thick * 1.4))
    for k in range(4):
        m.join(box(radius * 1.3, thick * .8, radius * .09) if k < 2 else Mesh(), rot=(0, 45 + 90 * k, 0))
    return m


def balance(radius=.225):
    """The balance wheel with its timing screws."""
    m = plate(circle(radius, 72), .034, .004, circle(radius * .87, 72))
    for k in range(3):
        m.join(box(radius * .9, .02, .02, .004, 1), (radius * .45 * cos(tau * k / 3), .007, -radius * .45 * sin(tau * k / 3)), (0, 120 * k, 0))
    m.join(cylinder(.03, .04, 32, bevel=.004))
    for k in range(12):
        a = tau * (k + .5) / 12
        m.join(cylinder(.0125, .02, 8), (radius * .99 * cos(a), .017, -radius * .99 * sin(a)), (0, a * 180 / pi, -90), slot=1)
    return m


def hand(length_y, width, tail=.12):
    """A faceted open hand that points to 12. Slots: 0 metal, 1 lume."""
    o = [(-width * .32, -tail), (width * .32, -tail), (width * .45, 0), (width, length_y * .42), (width * .28, length_y * .9), (0, length_y),
         (-width * .28, length_y * .9), (-width, length_y * .42), (-width * .45, 0)]
    c = (0, length_y * .5)
    window = [(0, length_y * .13), (width * .12, length_y * .13), (width * .22, length_y * .18), (width * .62, length_y * .43), (width * .14, length_y * .82), (0, length_y * .86),
              (-width * .14, length_y * .82), (-width * .62, length_y * .43), (-width * .22, length_y * .18)]
    m = plate(o, .018, .005, window)
    m.join(plate(offset(window, .003), .011, slot=1), (0, .003, 0))
    return m.join(cylinder(width * .9, .022, 48, bevel=.004))


def ticks():
    """Minute track, hour batons and lettering on the chapter ring. Slots: 0 gold, 1 lume, 2 print."""
    m = Mesh()
    for i in range(60):
        a = i * 6
        rot, at = (0, -a, 0), lambda r: (r * sin(a * pi / 180), 0, -r * cos(a * pi / 180))
        if i % 5:
            m.join(box(.0045, .0015, .02), at(.90), rot, slot=2)
        else:
            m.join(box(.011, .002, .02), at(.90), rot, slot=2)
            if i % 15 == 0 and i != 30:
                for x in (-.022, .022):
                    m.join(box(.026, .022, .1, .006, 1), add(at(.80), rotate((x, 0, 0), rot)), rot)
            else:
                m.join(box(.03, .022, .09, .006, 1), at(.80), rot)
                m.join(box(.016, .003, .066), add(at(.80), (0, .021, 0)), rot, slot=1)
    for i in range(1, 13):
        m.join(round_text(f"{i * 5:02d}", .862 if i != 6 else .862, .022, i * 30, inward=3 < i < 9, weight=.15, depth=.0015), slot=2)
    return m


def spiral(radius, turns, wire, inner=.03, steps=26):
    n = int(turns * steps)
    path = []
    for i in range(n + 1):
        a = tau * i / steps
        r = lerp(inner, radius, i / n)
        path.append((r * cos(a), 0, -r * sin(a)))
    return tube(path, wire, 4)


def build(s):
    """An open-worked tourbillon wristwatch on a stitched leather strap, seen through a macro lens."""
    s.tool("scene_new", template="empty", name="CinematicWatchMacro")
    s.material("WatchTitanium", (.55, .57, .61), .27, 1.0, surfacePattern="brushedMetal", patternScale=14)
    s.material("PolishedSteel", (.80, .81, .84), .08, 1.0)
    s.material("SatinSteel", (.62, .64, .68), .24, 1.0, surfacePattern="brushedMetal", patternScale=22)
    s.material("RoseGold", (.93, .55, .38), .13, 1.0)
    s.material("YellowGold", (.95, .70, .32), .17, 1.0)
    s.material("BluedSteel", (.03, .10, .52), .14, 1.0)
    s.material("DialObsidian", (.012, .014, .02), .16, .1, clearcoat=1.0, clearcoatRoughness=.03)
    s.material("MainPlate", (.10, .105, .12), .34, .9, surfacePattern="brushedMetal", patternScale=18)
    s.material("RubyJewel", (.75, .01, .07), .05, clearcoat=1.0, emissive=[.05, .0, .004])
    s.material("LumeCyan", (.62, .95, .92), .5, emissive=[.10, .26, .25])
    s.material("DialPrint", (.82, .82, .78), .6)
    s.material("LeatherStrap", (.15, .055, .025), .42, clearcoat=.25, clearcoatRoughness=.35)
    s.material("LeatherEdge", (.055, .022, .012), .5)
    s.material("LinenThread", (.78, .66, .46), .75)
    s.material("DeskLeather", (.022, .028, .036), .55)
    s.material("BokehAmber", (1, .7, .35), .5, emissive=[5, 2.7, .8])
    s.material("BokehCyan", (.4, .9, 1), .5, emissive=[.9, 3.0, 3.8])

    s.mesh("StudioCyclorama", backdrop(30, 24, 12, 5), "DeskLeather", (0, -.03, 0))
    s.mesh("TitaniumBezel", case(), ["WatchTitanium", "PolishedSteel"])
    s.modifier("TitaniumBezel", "subdivide", levels=1)
    s.mesh("CaseBack", cylinder(1.0, .04, 48, bevel=.01), "PolishedSteel", (0, -.03, 0))
    s.mesh("Lug", lug(), ["WatchTitanium", "PolishedSteel"], (.475, 0, 0))
    s.instance("Lug", "Lug2", (-.645, 0, 0))
    s.instance("Lug", "Lug3", (.645, 0, 0), (0, 180, 0))
    s.instance("Lug", "Lug4", (-.475, 0, 0), (0, 180, 0))
    s.mesh("StrapTop", strap(), ["LeatherStrap", "LeatherEdge", "LinenThread"])
    s.modifier("StrapTop", "subdivide", levels=1)
    s.instance("StrapTop", "StrapBot", rot=(0, 180, 0))
    s.mesh("SpringBar", tube([(-.48, .0, -1.36), (.48, 0, -1.36)], .028, 12), "PolishedSteel")
    s.instance("SpringBar", "SpringBar2", rot=(0, 180, 0))
    crown = knurl(.155, .17, 36, .016, .022, per=4)
    crown.join(lathe([(.13, .16), (.13, .182), (.12, .192), (0, .2)], 40), slot=1)
    crown.join(cylinder(.1, .07, 40), (0, -.06, 0), slot=1)
    s.mesh("WindingCrown", crown, ["RoseGold", "PolishedSteel"], (1.2, .185, 0), (0, 0, -90))

    # Dial: a dark chapter ring round an open movement.
    s.mesh("ChapterRing", plate(circle(.93, 96), .03, .004, circle(.715, 96), bottom=False), "DialObsidian", (0, .235, 0))
    s.mesh("InnerRing", plate(circle(.722, 96), .042, .006, circle(.70, 96), bottom=False), "RoseGold", (0, .23, 0))
    s.mesh("HourMarkers", ticks(), ["RoseGold", "LumeCyan", "DialPrint"], (0, .2652, 0))
    s.mesh("MainPlate", plate(circle(.95, 64), .03), "MainPlate", (0, .035, 0))
    s.mesh("DialName", lettering("TOURBILLON", .026, .14, .002, .5).join(lettering("28 800 A/H", .019, .14, .002, .4), (0, 0, .042)), "DialPrint", put((-.41, -.28), .0655))

    # The going train. Every wheel meshes with its neighbour.
    def angle(a, b): return atan2(b[1] - a[1], b[0] - a[0]) * 180 / pi
    drum = plate(gear_outline(36, M, 2), .035, .003, ring_like(gear_outline(36, M, 2), .245), bottom=False)
    drum.join(lathe([(0, .0), (.246, 0), (.246, .045), (.238, .052), (.09, .052), (.085, .06), (.05, .06), (.045, .05), (0, .05)], 40))
    drum.join(round_text("MAINSPRING  72 H  ", .19, .03, 0, weight=.15, depth=.002, spacing=.45, slot=1), (0, .052, 0))
    drum.join(round_text("12 JEWELS", .19, .03, 180, weight=.15, depth=.002, spacing=.45, slot=1), (0, .052, 0))
    s.mesh("Barrel", drum, ["YellowGold", "BluedSteel"], put(BARREL, .075), (0, 3, 0))
    s.mesh("CentrePinion", plate(gear_outline(18, M, 2), .045, .003, ring_like(gear_outline(18, M, 2), .1), bottom=False), "PolishedSteel", put(CENTRE, .072),
           (0, meshing(36, 3, 18, angle(BARREL, CENTRE)), 0))
    s.mesh("MainWheel", wheel(33, M, .024, .03, 5, 1.5, .06, flank=2, bottom=False), "RoseGold", put(CENTRE, .135), (0, 0, 0))
    s.mesh("ThirdPinion", plate(gear_outline(15, M, 2), .045, .003, bottom=False), "PolishedSteel", put(THIRD, .125), (0, meshing(33, 0, 15, angle(CENTRE, THIRD)), 0))
    s.mesh("ThirdWheel", wheel(31, M, .022, .025, 5, 1.4, .05, flank=2, bottom=False), "YellowGold", put(THIRD, .185))
    turn = meshing(31, 0, 21, angle(THIRD, FOURTH))
    s.mesh("FourthWheel", wheel(21, M, .022, .02, 4, 1.2, .045, flank=2, bottom=False), "RoseGold", put(FOURTH, .185), (0, turn, 0))
    s.mesh("CarriageWheel", wheel(27, M, .022, .02, 3, 1.2, .05, flank=2, bottom=False), "YellowGold", put(TOURBILLON, .185), (0, meshing(21, turn, 27, angle(FOURTH, TOURBILLON)), 0))

    # Tourbillon: a cage round the escape wheel, balance and hairspring.
    cage = plate(circle(.262, 48), .012, .003, circle(.245, 48), bottom=False)
    for k in range(3):
        a = tau * k / 3 + .5
        cage.join(plate(arm([(0, 0), (.13 * cos(a), .13 * sin(a)), (.252 * cos(a), .252 * sin(a))], [.022, .012, .018], 4, 5), .012, .003, bottom=False))
    upper = Mesh().join(cage).join(cage, (0, .118, 0))
    for k in range(3):
        a = tau * k / 3 + .5
        upper.join(cylinder(.012, .11, 10), (.252 * cos(a), .01, -.252 * sin(a)))
        upper.join(screw(.017, .01, 1, k * 50), (.252 * cos(a), .13, -.252 * sin(a)))
    s.mesh("TourbillonCage", upper, ["PolishedSteel", "BluedSteel"], put(TOURBILLON, .212))
    s.mesh("EscapePinion", escape_wheel(), "PolishedSteel", put((.09, -.42), .232))
    s.mesh("BalanceWheel", balance(), ["RoseGold", "YellowGold"], put(TOURBILLON, .258))
    s.mesh("BalanceSpring", spiral(.12, 7, .0035), "BluedSteel", put(TOURBILLON, .312))

    # Bridges with polished bevels, jewels and blued screws.
    arms = {"BarrelBridge": ([(-.68, .13), (-.52, .19), BARREL, (-.14, .52), (-.13, .67)], [.045, .036, .062, .036, .045], .135),
            "TrainBridge": ([(.60, .36), (.45, .27), THIRD, (.33, -.05), FOURTH, (.45, -.39), (.60, -.36)], [.042, .03, .05, .028, .045, .03, .04], .215),
            "TourbillonBridge": ([(-.40, -.56), (-.2, -.47), TOURBILLON, (.2, -.47), (.40, -.56)], [.04, .02, .038, .02, .04], .352)}
    for name, (points, widths, y) in arms.items():
        s.mesh(name, bridge(points, widths), "SatinSteel", (0, y, 0))
    s.mesh("RubyBearing", jewel(.026), ["YellowGold", "RubyJewel"], put(BARREL, .165))
    for i, (p, y, size) in enumerate(((THIRD, .245, .9), (FOURTH, .245, .8), (TOURBILLON, .382, .75), ((-.5, -.1), .065, .8), ((-.2, -.12), .065, .6)), 2):
        s.instance("RubyBearing", f"RubyBearing{i}", put(p, y), scale=size)
    s.mesh("BluedScrew", screw(.028, .018), "BluedSteel", put((-.655, .137), .165), (0, 30, 0))
    spots = [((-.13, .645), .165), ((.585, .352), .245), ((.585, -.363), .245), ((-.385, -.55), .382), ((.385, -.55), .382),
             ((-.6, -.2), .065), ((-.35, -.08), .065), ((.12, .6), .065), ((.45, .5), .065)]
    for i, (p, y) in enumerate(spots, 2):
        s.instance("BluedScrew", f"BluedScrew{i}", put(p, y), (0, i * 47, 0))
    for i, (p, high) in enumerate((((-.655, .137), .07), ((-.13, .645), .07), ((.585, .352), .15), ((.585, -.363), .15), ((-.385, -.55), .29), ((.385, -.55), .29))):
        s.mesh(f"Pillar{i + 1}", cylinder(.03, high, 16), "PolishedSteel", put(p, .065))

    s.mesh("HandPost", cylinder(.024, .27, 32, bevel=.004), "PolishedSteel", (0, .12, 0))
    s.mesh("HourHand", hand(.50, .05), ["RoseGold", "LumeCyan"], (0, .30, 0), (0, 54, 0))
    s.mesh("MinuteHand", hand(.80, .042), ["RoseGold", "LumeCyan"], (0, .33, 0), (0, -56, 0))
    second = plate([(-.004, 0), (.004, 0), (.002, .86), (-.002, .86)], .008)
    second.join(plate(arm([(0, .02), (0, -.12), (0, -.2)], [.004, .007, .018], 5), .008, .002)).join(cylinder(.026, .02, 32, bevel=.004))
    s.mesh("SecondHand", second, "BluedSteel", (0, .362, 0), (0, 152, 0))

    # Out of focus behind: a loupe, a screwdriver and lamps.
    driver = knurl(.07, .5, 20, .012, .02, per=2).join(cylinder(.075, .06, 32, bevel=.012), (0, .52, 0), slot=1).join(cylinder(.025, .55, 20), (0, -.55, 0), slot=1)
    s.mesh("Screwdriver", driver, ["YellowGold", "PolishedSteel"], (1.75, .05, -1.25), (90, 62, 0))
    s.mesh("Loupe", lathe([(.3, 0), (.42, 0), (.42, .1), (.34, .5), (.30, .55), (.26, .55), (.26, .5), (.30, .1), (.3, 0)], 64), "DialObsidian", (-1.75, -.03, -1.05))
    s.instance("ThirdWheel", "SpareWheel", (-1.15, -.02, -1.55), scale=1.3)
    s.instance("CarriageWheel", "SpareWheel2", (1.1, -.02, -1.95), scale=1.2)
    for i, (x, z) in enumerate(((-1.45, -1.75), (-1.62, -1.5), (1.45, -1.75), (.92, -1.62), (1.3, -1.5))):
        s.instance("BluedScrew" if i % 2 else "RubyBearing", f"SpareScrew{i + 1}", (x, -.03, z), scale=1.6)
    for i, (x, y, z, r, m) in enumerate(((-2.6, 1.5, -6.4, .12, "BokehAmber"), (1.9, 1.1, -6.8, .11, "BokehCyan"), (.4, 1.9, -7.0, .1, "BokehAmber"),
                                         (3.6, 1.9, -6.6, .13, "BokehAmber"), (-1.2, .8, -6.7, .09, "BokehCyan"), (-4.2, .9, -6.5, .11, "BokehAmber")), 1):
        if i == 1: s.mesh("BokehOrb1", sphere(.1, 14, 8), m, (x, y, z), scale=(r * 10,) * 3)
        else:
            s.instance("BokehOrb1", f"BokehOrb{i}", (x, y, z), scale=r * 10)
            recolor(s, f"BokehOrb{i}", m)

    s.tool("animation_create_turntable", mode="spinObject", object="MainWheel", frameCount=72, fps=24, clipName="TourbillonDrive")
    s.tool("environment_set", preset="studio", backgroundColor=[.01, .012, .018], exposureStops=0.0, ambientIntensity=.2, hdriVisibleInBackground=False)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx")
    light(s, "KeySoftbox", (2.4, 4.6, -1.2), (0, .2, 0), (2.4, 1.8), (1, .93, .84), 12)
    light(s, "RimStrip", (-3.6, 2.4, -1.6), (0, .2, 0), (3.2, .7), (.66, .84, 1), 10)
    light(s, "FrontCard", (-1.2, 2.6, 4.4), (0, .2, 0), (2.6, .9), (1, .9, .78), 4)
    camera(s, "MacroBokehCam", (1.75, 3.25, 3.45), (.12, .12, .04), 56, 2.8)
