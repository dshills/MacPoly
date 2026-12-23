"""A colony in a cracked Martian basin: a panelled habitat with an airlock and lit windows, a heavy exo-mech,
a six-wheeled scout rover, an astronaut, layered mesas and a relay orbiter in the dust sky."""
from .parts_space import *

GEOMETRY = ["MartianBasinFloor", "OlympusRimMesas_L", "OlympusRimMesas_R", "AresPrimeHabitat", "AresBioModule", "ValkyrieExoMech", "PerseveranceScout", "MarsRelayOrbiter"]
PADS = [(-3.0, -4.6, 4.2), (-9.4, -11, 3.2), (3.25, -1.25, 1.5), (.25, 2.05, 1.3)]
PITS = crater_field([(6.5, -7.5, 2.2, .5), (-6.2, .8, 1.1, .25), (1.2, -10, 1.8, .4), (5.6, 1.9, .6, .14), (-1.6, 3.4, .4, .09), (12, -17, 4, .8), (-2.6, .6, .35, .07)])


def ground(x, z):
    calm = min(smoothstep(r * .8, r * 1.5, hypot(x - px, z - pz)) for px, pz, r in PADS)
    dunes = .10 * (.5 + .5 * sin(z * 1.3 + 2.2 * fbm(x * .16, z * .16, 0, 3, 5) + x * .25)) ** 2 * smoothstep(-.1, .3, fbm(x * .12, z * .12, 0, 2, 9))
    return (PITS(x, z) + dunes) * calm + .16 * fbm(x * .22, z * .22, 0, 4, 2) * lerp(.1, 1, calm) + .02 * fbm(x * 1.6, z * 1.6, 0, 3, 4)


def habitat_mesh(r=3.2, tall=3.3, sectors=16):
    """A quarter of the shell, and the roof. Slots: 0 hull, 1 grey panel, 2 frame, 3 window, 4 orange, 5 lamp."""
    m = Mesh()
    line = curve([(0, r), (.25, r * .985), (.5, r * .86), (.75, r * .60), (1, r * .27)])
    rise = curve([(0, .30), (.25, 1.35), (.5, 2.25), (.75, 2.88), (1, tall)])
    f = lambda u, v: (line(v) * cos(tau * u), rise(v), line(v) * sin(tau * u))
    us, vs = [i / sectors for i in range(5)], [0, .09, .30, .42, .60, .80, 1]
    windows = lambda a, b: b == 1 and a % 2 == 0 or b == 4 and a % 4 == 1
    m.join(lathe([(0, 0), (r * 1.06, 0), (r * 1.06, .22), (r * 1.0, .30), *[(line(i / 20) - .05, rise(i / 20)) for i in range(0, 21, 3)], (0, tall)], 12, 0, sweep=90, crease=50), rot=(0, -90, 0), slot=1)
    m.join(plates(f, us, vs, (0, 1, 0), .035, .035, 3, 2, slot=lambda a, b: 1 if b == 0 or (a * 7 + b * 3) % 11 == 0 else 4 if b == 5 and a % 4 == 0 else 0, keep=lambda a, b: not windows(a, b)))
    for u in us[:-1]:
        m.join(tube([f(u, i / 10) for i in range(11)], .052, 6), slot=2)
        m.join(box(.16, .34, .30, .02, 1), mul(f(u, 0), 1.03)[:1] + (0,) + mul(f(u, 0), 1.03)[2:], (0, 90 - u * 360, 0), slot=2)
    for v in (.31, .61): m.join(tube([mul(add(f(i / 48, v), (0, -1, 0)), 1.008)[:1] + (rise(v),) + mul(f(i / 48, v), 1.008)[2:] for i in range(13)], .03, 6, caps=False), slot=2)
    for a in range(4):
        for b in (1, 4):
            if not windows(a, b): continue
            u0, u1, v0, v1 = us[a] + .008, us[a + 1] - .008, vs[b] + .015, vs[b + 1] - .015
            g = lambda s_, t: f(lerp(u0, u1, s_), lerp(v0, v1, t))
            rows = [[g(i / 5, j / 4) for i in range(6)] for j in range(5)]
            m.grid(rows, slot=3, flip=True)
            edge = [g(i / 4, 0) for i in range(4)] + [g(1, i / 3) for i in range(3)] + [g(1 - i / 4, 1) for i in range(4)] + [g(0, 1 - i / 3) for i in range(3)]
            m.join(tube([mul(p, 1.008) for p in edge], .048, 6, closed=True), slot=0)
            for s_ in (.33, .67): m.join(tube([mul(g(s_, j / 4), 1.004) for j in range(5)], .018, 6), slot=2)
            m.join(tube([mul(g(i / 5, .55), 1.004) for i in range(6)], .014, 6), slot=2)
            for k in range(3): m.join(tube([mul(g(.03 + i * .188, .93 - k * .05), .999) for i in range(6)], .012, 3), slot=1)
    shell, m = m, Mesh()
    m.join(cylinder(line(1) + .12, .16, 48, bevel=.03), (0, tall - .02, 0), slot=2).join(bolt_ring(20, line(1) + .06, .022), (0, tall + .14, 0), slot=1)
    m.join(greebles(1.05, 1.05, 14, .30, 8, 3), (0, tall + .14, 0))
    m.join(tube([(-.3, tall + .1, -.3), (-.3, tall + 1.7, -.3)], .022, 8), slot=2).join(sphere(.045, 14, 8), (-.3, tall + 1.72, -.3), slot=5)
    for k in range(3): m.join(tube([(-.3 - .22, tall + .9 + k * .26, -.3), (-.3 + .22, tall + .9 + k * .26, -.3)], .010, 6), slot=2)
    return shell, m


def airlock_mesh():
    """A rounded entry module that points to +Z. Slots as in habitat_mesh."""
    m = Mesh()
    f = body([(0, 1.0, .98, 1.0, 1.32, 4.5), (1, 1.0, .98, 1.0, 1.32, 4.5)])
    g = lambda u, v: (lambda p: (p[0], p[1], lerp(2.55, 4.55, v)))(f(u, v))
    m.join(seamed(g, 32, 4, [.0, .17, .33, .5], [.3, .62], .02, .02, groove=1))
    for z in (2.9, 3.75, 4.5):
        m.join(tube([(p[0] * 1.02, p[1] * 1.01 - .01, z) for p in (f(i / 32, 0) for i in range(32))], .05, 6, closed=True), slot=2)
    m.join(box(1.30, 1.72, .08, .03, 2), (0, .42, 4.54), slot=1).join(box(1.08, 1.52, .08, .05, 2), (0, .50, 4.60), slot=0)
    m.join(box(1.10, .10, .012, .003, 1), (0, .62, 4.685), slot=4)
    m.join(torus(.23, .035, 40, 8), (0, 1.55, 4.69), (90, 0, 0), slot=2).join(cylinder(.225, .02, 40), (0, 1.55, 4.675), (90, 0, 0), slot=3)
    m.join(tube([(-.22, 1.55, 4.70), (.22, 1.55, 4.70)], .012, 6), slot=2)
    m.join(torus(.15, .018, 32, 8), (0, 1.02, 4.76), (90, 0, 0), slot=4).join(cylinder(.03, .09, 12), (0, 1.02, 4.68), (90, 0, 0), slot=2)
    for k in range(3): m.join(tube([(0, 1.02, 4.76), (.15 * cos(tau * k / 3 + .5), 1.02 + .15 * sin(tau * k / 3 + .5), 4.76)], .010, 6), slot=2)
    m.join(box(.16, .26, .05, .012, 1), (.80, 1.1, 4.56), slot=2).join(box(.10, .07, .02, .004, 1), (.80, 1.24, 4.60), slot=5)
    for x in (-.62, .62): m.join(box(.22, .08, .12, .02, 1), (x, 2.10, 4.58), slot=2).join(box(.17, .04, .02, .006, 1), (x, 2.12, 4.645), slot=5)
    m.join(box(1.7, .06, .9, .012, 1), (0, .28, 5.0), slot=2)
    for i in range(12): m.join(box(.035, .012, .86), (-.75 + i * .136, .34, 5.0), slot=1)
    for i in range(2): m.join(box(1.3, .05, .30, .01, 1), (0, .17 - i * .13, 5.60 + i * .30), slot=2)
    for x in (-.80, .80):
        m.join(bent([(x, .32, 4.62), (x, 1.30, 4.62), (x, 1.30, 5.38), (x, .32, 5.38)], .022, .10, 5, 8), slot=4).join(tube([(x, .84, 4.62), (x, .84, 5.38)], .015, 8), slot=4)
        for z in (4.7, 5.35): m.join(cylinder(.05, .30, 12), (x, 0, z), slot=2)
    for x in (-1, 1): m.join(bent([(x * 1.02, .5, 2.8), (x * 1.12, .5, 3.0), (x * 1.12, .5, 4.2), (x * 1.12, .02, 4.3)], .045, .1, 5, 10), slot=1)
    return m


def mech(s, at, rot):
    g, turning = Group(s, at, rot), []
    def pin(p, radius, width): turning.append((p, (width / .3, radius / .15, radius / .15)))
    """Slots: 0 armour, 1 gunmetal, 2 bright steel, 3 optic, 4 dark, 5 pale marking."""
    m = Mesh()
    # Pelvis and waist
    m.join(armor(.78, .34, .56, .05, .9), (0, 1.86, 0), slot=1).join(armor(.46, .40, .20, .04, .8), (0, 1.62, .27), (-10, 0, 0), slot=0)
    m.join(cylinder(.27, .26, 40, bevel=.03), (0, 2.16, 0), slot=4)
    for y in (2.20, 2.27, 2.34): m.join(torus(.275, .022, 40, 8), (0, y, 0), slot=1)
    # Torso
    hull = body([(-.62, .50, .40, .34, 2.86, 5), (-.35, .66, .50, .46, 2.86, 5), (.20, .70, .50, .46, 2.86, 5), (.52, .60, .34, .42, 2.84, 5), (.72, .46, .14, .34, 2.80, 5)])
    m.join(seamed(hull, 24, 9, [.07, .18, .32, .43, .58, .68, .82, .92], [.18, .42, .66, .84], .014, .014,
                  slot=lambda u, v: 1 if u > .5 and .2 < v < .8 and .56 < u < .94 else 5 if .70 < v < .74 and u < .5 else 0, groove=4))
    m.join(armor(1.02, .20, .10, .04, .92), (0, 2.86, .70), (-14, 0, 0), slot=4).join(armor(.90, .085, .05, .02, .96), (0, 2.915, .752), (-14, 0, 0), slot=3)
    for x in (-.30, -.10, .10, .30): m.join(box(.022, .11, .03, .004, 1), (x, 2.90, .775), (-14, 0, 0), slot=1)
    m.join(armor(.62, .24, .14, .04, .85), (0, 2.52, .68), (12, 0, 0), slot=1)
    for i in range(5): m.join(box(.50, .018, .03, .004, 1), (0, 2.555 + i * .038, .756 - i * .006), (12, 0, 0), slot=4)
    for x in (-.52, .52): m.join(cylinder(.075, .10, 24, bevel=.012), (x, 2.66, .60), (90, 0, 0), slot=1).join(cylinder(.058, .012, 24), (x, 2.66, .695), (90, 0, 0), slot=3)
    m.join(greebles(.9, .75, 13, .10, 12, 1), (0, 3.35, -.12), slot=1)
    m.join(cylinder(.17, .12, 32, bevel=.02), (.22, 3.36, -.05), slot=1)
    m.join(tube([(-.36, 3.34, -.30), (-.36, 4.02, -.38)], .012, 8), slot=2).join(sphere(.026, 12, 8), (-.36, 4.03, -.382), slot=3)
    # Back: engine pack with exhausts and grille
    m.join(armor(.94, .74, .34, .05, .92), (0, 2.50, -.78), slot=0)
    for x in (-.32, .32):
        m.join(bent([(x, 2.95, -.82), (x, 3.52, -.86), (x * 1.1, 3.66, -1.04)], .075, .1, 6, 16), slot=1).join(torus(.078, .014, 20, 6), (x, 3.42, -.855), slot=2)
    for i in range(8): m.join(box(.6, .02, .03, .004, 1), (0, 2.60 + i * .06, -.965), slot=4)
    # Arms: left claw, right drill
    for x in (-1, 1):
        sh, el = (x * .92, 3.02, .02), (x * 1.06, 2.36, -.02)
        wr = (x * 1.04, 2.10, .66)
        pin(sh, .19, .30)
        pad = seamed(body([(-.30, .19, .20, .16, 0, 3.4), (-.12, .235, .27, .2, 0, 3.4), (.16, .235, .27, .2, 0, 3.4), (.32, .18, .19, .14, 0, 3.4)]), 24, 8, [], [.3, .7], .012, .012, slot=lambda u, v: 5 if .3 < v < .5 and u < .5 else 0, groove=4)
        m.join(pad, (x * 1.03, 3.16, .02), (0, 0, -x * 12))
        m.join(aim(armor(.21, .46, .25, .035, .86), mix(sh, el, .24), el), slot=0)
        pin(el, .13, .30)
        m.join(aim(armor(.25, .56, .27, .04, .82), mix(el, wr, .12), wr, (0, 1, 0)), slot=0)
        m.join(piston(add(mix(sh, el, .3), (0, 0, .17)), add(mix(el, wr, .45), (0, .15, 0)), .032, 1, 2))
        m.join(bent([add(sh, (-x * .15, -.1, -.1)), add(el, (-x * .19, .1, -.2)), add(mix(el, wr, .6), (-x * .15, -.05, 0))], .024, .14, 6, 8), slot=4)
        hand = unit(sub(wr, el))
        m.join(aim(cylinder(.125, .13, 28, bevel=.015), wr, add(wr, hand)), slot=1)
        tip = add(wr, mul(hand, .13))
        if x < 0:
            for k in range(3):
                a = tau * k / 3 + pi / 2
                u, v = frame(hand)
                out = add(mul(u, cos(a)), mul(v, sin(a)))
                p1, p2, p3 = add(tip, mul(out, .07)), add(add(tip, mul(hand, .17)), mul(out, .17)), add(add(tip, mul(hand, .37)), mul(out, .045))
                m.join(beam(p1, p2, .055, .075, .012), slot=1).join(beam(p2, p3, .045, .062, .012), slot=0)
                m.join(sphere(.044, 12, 8), p2, slot=2)
        else:
            bit = lathe([(0, 0), (.11, 0), (.12, .05), (.012, .50), (0, .51)], 28, 2)
            m.join(aim(bit, tip, add(tip, hand)))
            turnsteps = 44
            spiral = []
            u, v = frame(hand)
            for i in range(turnsteps + 1):
                t = i / turnsteps
                r = lerp(.135, .02, t)
                spiral.append(add(tip, add(mul(hand, .05 + .44 * t), add(mul(u, r * cos(t * 22)), mul(v, r * sin(t * 22))))))
            m.join(tube(spiral, [lerp(.022, .006, i / turnsteps) for i in range(turnsteps + 1)], 6), slot=1)
    # Legs in stride
    for x, fwd in ((-1, .34), (1, -.30)):
        hip, knee, ankle = (x * .50, 1.96, 0), (x * .56, 1.20, fwd * .75 + .20), (x * .56, .36, fwd)
        pin(hip, .20, .30); pin(knee, .15, .34); pin(ankle, .11, .30)
        m.join(aim(armor(.30, .60, .34, .045, .84), mix(hip, knee, .16), knee), slot=0)
        m.join(aim(armor(.20, .34, .06, .02, .8), add(mix(hip, knee, .30), (0, 0, .17)), add(knee, (0, 0, .15))), slot=5)
        m.join(aim(armor(.24, .24, .12, .035, .8), add(knee, (0, -.13, .13)), add(knee, (0, .2, .16))), slot=0)
        m.join(aim(armor(.25, .74, .30, .045, 1.14), add(ankle, (0, .06, 0)), knee), slot=0)
        m.join(aim(armor(.15, .44, .05, .018, 1.1), add(mix(ankle, knee, .22), (0, 0, .16)), add(knee, (0, 0, .16))), slot=1)
        m.join(piston(add(mix(hip, knee, .35), (0, 0, -.21)), add(mix(ankle, knee, .55), (0, 0, -.20)), .038, 1, 2))
        for d in (-.10, .10): m.join(piston(add(mix(ankle, knee, .40), (d, 0, -.17)), (ankle[0] + d, .20, ankle[2] - .27), .024, 1, 2))
        m.join(bent([add(hip, (-x * .17, -.05, .1)), add(knee, (-x * .21, .15, .12)), add(mix(knee, ankle, .5), (-x * .16, 0, .1))], .02, .12, 6, 8), slot=4)
        m.join(armor(.40, .20, .54, .045, .74), (ankle[0], .10, ankle[2] + .02), slot=0).join(box(.46, .11, .62, .03, 2), (ankle[0], .0, ankle[2] + .02), slot=1)
        for d in (-.14, .14): m.join(armor(.17, .13, .26, .03, .8), (ankle[0] + d, 0, ankle[2] + .42), slot=1).join(armor(.14, .09, .17, .025, .8), (ankle[0] + d, .10, ankle[2] + .37), slot=0)
        m.join(armor(.20, .12, .20, .03, .8), (ankle[0], 0, ankle[2] - .38), slot=1)
    g.mesh("MechJoint1", joint(.15, .3, 0, 1), ["MechGunmetalJoints", "BrightSteel"], turning[0][0], scale=turning[0][1])
    for i, (p, size) in enumerate(turning[1:]): g.copy("MechJoint1", f"MechJoint{i + 2}", p, scale=size)
    g.copy("HabitatDish", "MechAntenna", (.22, 3.52, -.05), (28, 12, 0), .21)
    g.mesh("ValkyrieExoMech", m, ["MechOchreArmor", "MechGunmetalJoints", "BrightSteel", "MechCyanOptic", "DarkRecess", "PaintWhite"])


def scout(s, at, rot):
    """Slots: 0 foil, 1 frame, 2 white, 3 dark, 4 optic."""
    g = Group(s, at, rot)
    m = Mesh().join(foil_box(.72, .30, .92, 6, 8, .014), (0, .56, 0))
    m.join(box(.80, .03, 1.0, .01, 1), (0, .71, 0), slot=2).join(box(.74, .02, .94, .006, 1), (0, .395, 0), slot=1)
    m.join(greebles(.7, .85, 16, .07, 21, 2), (0, .74, 0), slot=2).join(greebles(.6, .5, 8, .06, 4, 1), (0, .74, -.1), slot=1)
    m.join(tube([(-.26, .74, .34), (-.26, 1.36, .34)], .028, 12), slot=1).join(box(.26, .12, .13, .02, 2), (-.26, 1.36, .35), slot=2)
    for x in (-.32, -.20): m.join(cylinder(.032, .04, 18), (x, 1.42, .415), (90, 0, 0), slot=3).join(cylinder(.022, .006, 18), (x, 1.42, .456), (90, 0, 0), slot=4)
    m.join(cylinder(.045, .05, 18), (-.26, 1.50, .35), slot=3)
    m.join(tube([(0, .66, -.46), (0, .78, -.74)], .11, 18), slot=3)
    for i in range(8):
        a = tau * i / 8
        m.join(beam(add((0, .67, -.48), (.12 * cos(a), .11 * sin(a), 0)), add((0, .78, -.74), (.12 * cos(a), .11 * sin(a), 0)), .09, .008), slot=1)
    for x in (-1, 1):
        pivot = (x * .43, .60, .05)
        m.join(cylinder(.055, .09, 20, bevel=.008), add(pivot, (.045, 0, 0)), (0, 0, 90), slot=1)
        m.join(beam(pivot, (x * .47, .42, .52), .05, .045, .008), slot=2).join(beam((x * .47, .42, .52), (x * .47, .20, .60), .045, .04, .008), slot=2)
        bogie = (x * .47, .38, -.24)
        m.join(beam(pivot, bogie, .05, .045, .008), slot=2).join(cylinder(.045, .08, 18, bevel=.006), add(bogie, (.04, 0, 0)), (0, 0, 90), slot=1)
        m.join(beam(bogie, (x * .47, .20, -.02), .04, .035, .006), slot=2).join(beam(bogie, (x * .47, .20, -.58), .04, .035, .006), slot=2)
    arm = [(.25, .50, .47), (.36, .62, .80), (.16, .40, 1.02), (.10, .22, 1.00)]
    for a, b in zip(arm, arm[1:]): m.join(tube([a, b], .026, 10), slot=1)
    for p in arm: m.join(sphere(.042, 14, 8), p, slot=2)
    m.join(cylinder(.075, .12, 20, bevel=.012), (.10, .12, 1.0), slot=1).join(cylinder(.02, .1, 10), (.10, .03, 1.0), slot=3)
    m.join(tube([(.24, .74, -.22), (.24, 1.02, -.22)], .018, 8), slot=1)
    g.mesh("PerseveranceScout", m, ["GoldKaptonFoil", "TitaniumRibFrame", "HabCeramicWhite", "DarkRecess", "MechCyanOptic"])
    g.copy("HabitatDish", "ScoutAntenna", (.24, 1.05, -.22), (48, 20, 0), .26)
    first = None
    for x in (-1, 1):
        for k, z in enumerate((.60, -.02, -.58)):
            n = f"ScoutWheel{k + 1 + (3 if x > 0 else 0)}"
            place = ((x * .56, .20, z), (0, 0 if x > 0 else 180, 0))
            if first: g.copy(first, n, *place)
            else: first = g.mesh(n, wheel(.20, .15, 18, 6), ["DarkRecess", "TitaniumRibFrame", "BrightSteel"], *place)


def build(s):
    s.base(drop=GEOMETRY, change={
        "MartianCrackedFloor": {"patternScale": 2.3, "baseColor": [.42, .155, .07, 1], "roughness": .95},
        "MartianMesaRock": {"surfacePattern": "none", "baseColor": [.36, .125, .06, 1]},
        "MarsDustSand": {"surfacePattern": "none", "baseColor": [.52, .21, .095, 1]},
        "HabCeramicWhite": {"surfacePattern": "none", "baseColor": [.74, .70, .64, 1], "roughness": .45, "clearcoat": .1},
        "HabWarmInteriorGlow": {"emissive": [1.7, .95, .36], "roughness": .3},
        "MechOchreArmor": {"surfacePattern": "none", "baseColor": [.70, .24, .045, 1], "metallic": .2, "roughness": .42, "clearcoat": .25},
        "MechGunmetalJoints": {"surfacePattern": "none", "roughness": .4}, "MechCyanOptic": {"emissive": [.35, 2.2, 3.0]},
        "TitaniumRibFrame": {"surfacePattern": "none", "roughness": .38}, "SolarGoldCircuit": {"patternScale": 7.0},
        "GoldKaptonFoil": {"surfacePattern": "none", "baseColor": [.92, .60, .17, 1], "roughness": .28},
        "MartianLowSun": {"position": [16, 9, 6], "intensity": 5.0}, "MartianFrontRim": {"intensity": 7},
        "HabWarmAirlockSpill": {"position": [-1.1, 2.2, .3], "intensity": 7}})
    s.material("DarkRock", (.20, .075, .042), .92)
    s.material("PanelGrey", (.38, .36, .34), .5, .15)
    s.material("BrightSteel", (.66, .67, .70), .25, 1)
    s.material("DarkRecess", (.035, .034, .036), .65)
    s.material("PaintWhite", (.78, .74, .68), .5)
    s.material("SafetyOrange", (.80, .20, .025), .5)
    s.material("DoorLamp", (1, .92, .75), .3, emissive=[2.6, 2.1, 1.3])
    s.material("SuitWhite", (.76, .72, .67), .75)
    s.material("SuitGrey", (.25, .24, .25), .6)
    s.material("GoldVisor", (.95, .62, .2), .06, 1)

    s.mesh("MartianBasinFloor", fan(ground, 5.5, -95, 9, 88, 36, 40, 2.0), "MartianCrackedFloor")
    drift = lambda x, z: ground(x, z) + .22 * (fbm(x * .30, z * .30, 0, 4, 15) - .10) - .02
    s.mesh("SandDrifts", fan(drift, 5.5, -60, 9, 58, 36, 42, 1.9), "MarsDustSand")
    s.modifier("SandDrifts", "subdivide", levels=2)
    s.modifier("MartianBasinFloor", "subdivide", levels=2)
    s.modifier("MartianBasinFloor", "displace", strength=.014, noiseScale=5.0, octaves=4)

    for k, (name, at, turned, size) in enumerate((("OlympusRimMesas_L", (-25, 0, -38), 20, (11, 9.5, 9)), ("OlympusRimMesas_R", (23, 0, -36), -25, (12, 11, 9)))):
        s.mesh(name, mesa(61 + k, 1.0, 42, 10, (1.6, 1.4, 1.0)[k]), ["MarsDustSand", "DarkRock", "MartianMesaRock"], at, (0, turned, 0), size)
        s.modifier(name, "subdivide", levels=2)
        s.modifier(name, "displace", strength=.045, noiseScale=6.0, octaves=6)
    for k, (src, at, turned, size) in enumerate((("OlympusRimMesas_R", (-47, 0, -58), 130, (15, 13, 12)), ("OlympusRimMesas_L", (47, 0, -60), 200, (15, 11, 13)), ("OlympusRimMesas_L", (-9, 0, -72), 10, (7, 11, 8)), ("OlympusRimMesas_R", (4, 0, -62), 70, (6, 13, 6)),
                                             ("OlympusRimMesas_L", (24, 0, -80), 75, (16, 10, 10)), ("OlympusRimMesas_R", (-37, 0, -34), 40, (3.4, 6, 3.4)))):
        s.instance(src, f"FarMesa{k + 1}", at, (0, turned, 0), size)
    rng, spots = random.Random(8), []
    while len(spots) < 120:
        z = 4.4 - 36 * rng.random() ** 1.7
        x = rng.uniform(-1, 1) * (4 + (5 - z) * .72)
        size = min(.75, .035 * rng.paretovariate(1.15)) * (1 + (5 - z) * .03)
        if z > -1: size = min(size, .16)
        if any(hypot(x - px, z - pz) < r * .92 + size for px, pz, r in PADS) or (-3 < x < 1 and -2 < z < 2.5 and size > .08): continue
        spots.append((x, ground(x, z), z, size))
    stones(s, "MarsRock", "DarkRock", spots, 4, 9, 52)

    hull = ["HabCeramicWhite", "PanelGrey", "TitaniumRibFrame", "HabWarmInteriorGlow", "SafetyOrange", "DoorLamp"]
    for k, (name, at, turned, size) in enumerate((("AresPrimeHabitat", (-3.0, ground(-3, -4.6) - .03, -4.6), 22, 1.0), ("AresBioModule", (-9.4, ground(-9.4, -11) - .03, -11), 48, .78))):
        g = Group(s, at, (0, turned, 0), size)
        if k == 0:
            shell, roof = habitat_mesh()
            g.mesh(name, shell, hull)
            g.mesh("HabitatRoof", roof, hull)
            g.mesh("HabitatAirlock", airlock_mesh(), hull)
            g.mesh("HabitatDish", dish(.8, .22, 14, 40), ["HabCeramicWhite", "TitaniumRibFrame"], (.35, 4.35, -.1), (52, 30, 0))
            g.mesh("HabitatDishMast", tube([(.32, 3.4, -.16), (.32, 4.32, -.16)], .06, 14), "TitaniumRibFrame")
        else:
            g.copy("AresPrimeHabitat", name)
            for n in ("Roof", "Airlock", "Dish", "DishMast"): g.copy("Habitat" + n, "BioModule" + n, *{"Dish": ((.35, 4.35, -.1), (52, 30, 0))}.get(n, ()))
        for q in (1, 2, 3): g.copy("AresPrimeHabitat", f"{name}Shell{q + 1}", rot=(0, 90 * q, 0))
    mech(s, (3.25, ground(3.25, -1.25) - .02, -1.25), (0, -40, 0))
    scout(s, (.45, ground(.45, 2.0) + .01, 1.95), (0, 34, 0))
    satellite(s, "MarsRelayOrbiter", (-.2, 8.6, -19), (16, -24, -20), 1.15, "GoldKaptonFoil", "SolarGoldCircuit", "TitaniumRibFrame", "DarkRecess", "HabCeramicWhite", "HabitatDish")
    s.mesh("Astronaut", astronaut((-.40, .98, .28), (.34, 1.30, .40), .13), ["SuitWhite", "SuitGrey", "GoldVisor", "SafetyOrange", "DarkRecess"], (.95, ground(.95, -1.1) + .01, -1.1), (0, 48, 0))

    m = box(.7, .42, .5, .03, 2)
    for x in (-.22, .22): m.join(box(.05, .43, .51, .008, 1), (x, 0, 0), slot=1)
    m.join(box(.12, .07, .02, .005, 1), (0, .25, .25), slot=1).join(box(.22, .10, .008), (0, .07, .251), slot=2)
    s.mesh("CargoCase1", m, ["PanelGrey", "TitaniumRibFrame", "SafetyOrange"], (-4.9, ground(-4.9, -.2), -.4), (0, 18, 0))
    for k, (x, z, a, up, size) in enumerate(((-4.05, -.55, -12, 0, .9), (-4.75, -.42, 26, .42, .8), (-5.5, .35, 60, 0, .7), (5.7, -4.2, 30, 0, 1.1), (6.55, -4.0, -8, 0, 1.0), (5.95, -4.15, 12, .46, .9))):
        s.instance("CargoCase1", f"CargoCase{k + 2}", (x, ground(x, z) + up, z), (0, a, 0), size)
    for k, side in enumerate((-.56, .56)):
        path = [(lambda p: (p[0] + .45, p[2] + 1.95))(rotate((side - .035 * (d + .7) ** 2, 0, d), (0, 34, 0))) for d in (-.75 - i * .35 for i in range(20))]
        s.mesh(f"ScoutTrack{k + 1}", track(path, ground, .15, .09, .016), "MarsDustSand")
    s.tool("configure_post_process", anamorphicGlare=.08, filmGrain=0, chromaticAberration=.03, vignetteIntensity=.2)
    s.tool("configure_atmosphere", fogDensity=.0085, fogColor=[.50, .25, .13], fogStartDistance=12.0, fogMaxOpacity=.5)
    s.fstop = 0.0
