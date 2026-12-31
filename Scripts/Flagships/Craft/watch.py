"""The Watchmaker, movement study. One scene unit is a pocket watch radius."""
from math import cos, sin, tau, exp, sqrt
from random import Random
from kit import Mesh, noise, sphere, torus, cylinder, lathe, tube, box
from scenes.parts_product import (
    wheel, meshing, arm, plate, circle, knurl, screw, light, camera, round_text
)

TITLE = "The Watchmaker"


def compose(s):
    gold = s.material("Honey gold", (.93, .49, .135), .18, .96)
    satin = s.material("Satin brass", (.78, .415, .108), .33, .87,
                       surfacePattern="brushedMetal", patternScale=28)
    steel = s.material("Nickel", (.64, .72, .79), .18, .97)
    blue = s.material("Heat blued", (.022, .115, .42), .16, .85)
    slate = s.material("Black rhodium", (.042, .06, .085), .3, .76,
                       surfacePattern="brushedMetal", patternScale=16)
    red = s.material("Corundum", (.71, .001, .025), .075, .25, clearcoat=1,
                     emissive=[.135, .001, .009])
    pad = s.material("Bottle green wool", (.019, .074, .061), .83,
                     surfacePattern="knittedFabric", patternScale=29)
    s.mesh("Bench mat", box(12, .08, 12), pad, (0, -.08, 0))
    driver = Mesh().join(knurl(.084, 1.21, 46, .008, .018), (0, .519, 0))
    driver.join(cylinder(.022, .414, 36, top=.033), slot=1)
    driver.join(cylinder(.055, .153, bevel=.01), (0, .382, 0))
    for y in (.566, .597, .633, 1.66):
        driver.join(torus(.083, .005, 48, 8), (0, y, 0), slot=2)
    s.mesh("Turnscrew", driver, [satin, steel, slate], (.324, .089, -1.225), (90, 69, 0))
    for i, (x, z) in enumerate(((1.14,-.167),(1.245,-.199),(1.206,-.308),(-.904,.65))):
        s.mesh(f"Loose fastener {i}", screw(.041,.032,turn=42*i,dark=1), [steel, slate], (x,0,z))
    s.mesh("Coin edge", knurl(1, .187, 220, .011, .017), gold)
    s.mesh("Recessed ebauche", cylinder(.94, .015, 144), slate, (0, .187, 0))
    milling = Mesh()
    for r in range(1, 9):
        for j in range(6*r):
            a = tau*(j+.5*(r%2))/(6*r)
            milling.join(torus(.051, .00145, 20, 5), (.098*r*sin(a),0,.098*r*cos(a)))
    brushed = s.material("Pearly steel", (.16,.188,.211), .47,.88)
    s.mesh("Engine turning", milling, brushed, (0, .202, 0))
    s.mesh("Rolled case", lathe([(.91, .178), (1, .178), (1.013, .19), (1, .211),
                                (.986, .216), (.982, .232), (.967, .24), (.91, .24), (.91, .178)], 180), gold)
    for i, r in enumerate((.859, .907, .982)):
        s.mesh(f"Bezel ridge {i}", torus(r, .009, 156, 10), steel, (0, .239, 0))
    s.mesh("Chapter ring", plate(circle(.965, 156), .035, .003, circle(.857, 156)), slate, (0, .21, 0))
    marks = Mesh()
    for i in range(120):
        a = i*tau/120
        marks.join(box(.013 if i%5 == 0 else .006, .005, .037 if i%5 == 0 else .017),
                   (.936*sin(a), 0, -.936*cos(a)), (0, -3*i, 0))
    marks.join(round_text("ATELIER  /  1894", .882, .037, 180, inward=True))
    marks.join(round_text("N. 0246", .882, .034))
    s.mesh("Applied markings", marks, gold, (0, .246, 0))
    pendant = Mesh().join(cylinder(.069, .28), (0, .89, 0))
    pendant.join(knurl(.128, .126, 48, .016, .034), (0, 1.126, 0))
    pendant.join(torus(.244, .026), (0, 1.352, 0), (0, 0, 90))
    s.mesh("Winding crown and bow", pendant, gold, (0, .132, 0), (0, 0, 90))

    # A common pitch gives the three upper gears matching tooth spacing.
    pitch = .015
    angles = [7, meshing(54, 7, 32, 0)]
    angles.append(meshing(32, angles[1], 25, -90))
    for i, (x, z, n) in enumerate(((-.29, -.12, 54), (.355, -.12, 32), (.355, .3075, 25))):
        s.mesh(f"Wheel {i+1}", wheel(n, pitch, .034, .027, 6, curve=13),
               [gold, steel, gold][i], (x, .236, z), (0, angles[i], 0))
    s.mesh("Lower barrel", wheel(52, .014, .018, .024, 8), satin, (.065, .207, .36))
    for i, (x, z, dx, dz) in enumerate(((-.29, -.12, -.606, -.446), (.355, -.12, .289, -.688),
                                        (.355, .3075, .69, .258), (-.145, .435, -.578, .514))):
        bridge = plate(arm([(dx, -dz), ((x+dx)/2+.024, -(z+dz)/2+.053), (x, -z)],
                           [.098, .051, .086]), .036, .009)
        bridge.join(cylinder(.078, .142, 36), (dx, -.14, dz))
        s.mesh(f"Bridge {i+1}", bridge, satin, (0, .342, 0))
        s.mesh(f"Anchor {i+1}", screw(.057, .018, turn=43*i+12, dark=1), [blue, slate], (dx, .378, dz))
        if i == 1:
            seat = lathe([(.018,0), (.061,0), (.061,.058), (.052,.065), (.018,.065), (.018,0)], 48)
            seat.join(cylinder(.018, .021, 24), slot=1)
            for j in range(3):
                seat.join(torus(.061, .002, 48, 8),(0,.028+.011*j,0),slot=1)
            s.mesh("Threaded socket", seat, [steel, slate], (x,.378,z))
            continue
        bearing = Mesh().join(cylinder(.026, .194, 36), slot=0)
        bearing.join(torus(.053, .013, 48, 10), (0, .182, 0), slot=0)
        bearing.join(sphere(.039, 32, 16), (0, .188, 0), scale=(1, .55, 1), slot=1)
        bearing.join(torus(.067,.002,48,6),(0,.177,0))
        bearing.join(cylinder(.008,.018,18,bevel=.002),(0,.192,0))
        s.mesh(f"Jewel {i+1}", bearing, [steel, red], (x, .201, z))

    spring = [(.039+.000405*k, .313, k*tau/56) for k in range(500)]
    s.mesh("Nine turn hairspring", tube([(r*cos(a), h, r*sin(a)) for r,h,a in spring], .005, 8),
           blue, (-.145, 0, .435))
    balance = Mesh().join(plate(circle(.298, 108), .031, .004, circle(.266, 108)))
    for i in range(12):
        a = tau*i/12
        balance.join(cylinder(.012, .015, 16, bevel=.003), (.281*sin(a), .03, .281*cos(a)), slot=1)
        if i%4 == 0:
            balance.join(box(.022, .014, .28, .003), (.14*sin(a), 0, .14*cos(a)), (0, i*30, 0))
    s.mesh("Balance", balance, [gold, steel], (-.145, .284, .435))

    # A screw held just clear of its seat in a pair of long, tapered jaws.
    skin = s.material("Fingertip", (.54, .216, .121), .53, subsurface=.27, subsurfaceColor=[.93, .24, .12])
    nail = s.material("Nail bed", (.64, .297, .208), .33, subsurface=.17, subsurfaceColor=[.92, .52, .39])
    crescent = s.material("Nail tip", (.76, .54, .38), .42)
    tarnish = s.material("Forceps patina", (.211,.245,.264), .36,.87)
    tool = s.material("Forged nickel",(.58,.64,.67),.224,.918,
                      surfacePattern="brushedMetal",patternScale=37)
    for sign in (-1, 1):
        points = [(sign*.044, 0), (sign*.084, .27), (sign*.138, .64), (sign*.17, 2.6)]
        jaw = plate(arm(points, [.009, .024, .048, .089]), .038, .005)
        grain = Random(46+sign)
        # Fine serrations along the upper jaw and isolated nicks on the polished steel.
        for j in range(19):
            dist = .486 + j*.024
            jaw.join(box(.058, .001, .0037), (sign*(.127+.038*(dist-.486)), .0375, -dist),slot=4)
        for j in range(48):
            dist = grain.uniform(.116,.63)
            x = .044+.143*dist+grain.uniform(-.018,.018)
            jaw.join(box(grain.uniform(.007,.025), .0008, .001),
                     (sign*x,.0376,-dist),(0,grain.uniform(-83,84),0),slot=4)
        jaw.bend(lambda x, y, z: (x, y-.5*z, z))
        jaw.join(fingertip(sign))
        s.mesh(f"Forceps {sign}", jaw, [tool, skin, nail, crescent, tarnish], (.355, .554, -.12), (0, -62, 0))
    s.mesh("Suspended fastener", screw(.037, .026, dark=1), [blue, slate], (.355, .558, -.12))
    s.mesh("Thread", knurl(.016, .042, 18, .003, .002), steel, (.355, .516, -.12))
    for i, (x,z,r) in enumerate(((1.33, .285, 1), (1.185, .72, .71), (-1.165, .614, .85))):
        s.mesh(f"Spare train {i}", wheel(38, .014, .026, .025, 5), satin, (x, .005, z), scale=r)
    loupe = lathe([(.34, 0), (.46, 0), (.46, .055), (.306, .53), (.31, .61), (.24, .61),
                   (.241, .49), (.34, 0)], 96)
    loupe.join(torus(.298, .012), (0, .521, 0), slot=1)
    loupe.join(sphere(.26), (0, .55, 0), scale=(1, .18, 1), slot=2)
    s.mesh("Eyeglass", loupe, [slate, gold, blue], (-1.29, 0, -.905))

    bench_detail(s, gold, steel, satin, slate)
    s.tool("clip_create", name="First beat", startFrame=0, endFrame=48, fps=24)
    for obj, height in (("Forceps -1",.554), ("Forceps 1",.554), ("Suspended fastener",.558), ("Thread",.516)):
        for frame, drop in ((0, 0), (10,.023), (34,.115), (48,.115)):
            retreat = .186 if frame == 48 and obj.startswith("Forceps") else 0
            s.tool("keyframe_insert", clip="First beat", object=obj, channel="translation",
                   frame=frame, value=[.355+retreat, height-drop+retreat, -.12-retreat*.5],
                   interpolation="linear")
    for k in range(49):
        s.tool("keyframe_insert", clip="First beat", object="Balance", channel="rotation",
               frame=k, value=[0, 95*sin(k*tau/12), 0], interpolation="linear")
    s.tool("animation_clip", clip="First beat", activate=True)
    s.tool("environment_set", preset="studio", ambientIntensity=.08, exposureStops=-.8)
    light(s, "Bench lamp", (-1.5, 2.6, -1.6), (0, 0, 0), (1.96, .87), (1, .65, .325), 18)
    light(s, "Blue window", (2.8, 1.4, -.4), (0, .2, 0), (.56, 2.2), (.38, .66, 1), 9)
    light(s, "Reflector", (.12, 2.25, 2.1), (0, 0, 0), (2.8, .58), (1, .87, .72), 5.5)
    light(s, "Edge of the lamp", (1.05, 1.84, 1.36), (1, .936, -.39), (.118, .693), (1,.83,.72), 1.52)
    camera(s, "The last screw", (.53, 3.28, 3.4), (0, .245, .02), 49, .62, 4.28)


def fingertip(sign):
    """Distal pad and nail in a local frame along each jaw. Travel with its animation."""
    m = Mesh()
    def place(d, a, lifted=0):
        cap = sqrt(max(0, 1 - min(1, max(0, 1-d/.229))**2))
        skin = .0008*noise(d*105, 30*cos(a), 30*sin(a)) + .0007*sin(460*d + 12*cos(a))
        crease = sum(exp(-((d-x-.025*cos(2*a))/.006)**2) for x in (.52,.543,.566,.61))
        r = cap*(.217 + .019*sin(8*d) - .012*crease + skin) + lifted
        u = .383 + .68*max(0, d-.255)**1.5 + r*cos(a)
        if u < .214:
            u = .181 + .033*exp((u-.214)/.033)
        h = r*1.18*sin(a)
        along = (.657 if sign == 1 else .578) + .89*d
        return (sign*u, .015 + .5*along + .894*h, -along+.447*h)
    rows = [[place(i*.005, j*tau/100) for j in range(100)] for i in range(250)]
    m.grid(rows, True, slot=1, flip=sign == 1)
    # Slightly flared edges and a pale sliver of free nail at the tip.
    def shell(t,v):
        d = .045 + .049*v**4 + t*(.387-.113*v**4)
        a = .27 + .572*v*(.9+.1*sin(3.14*t))
        return place(d, a, .003 + .009*(1-v*v)*sin(t*3.14) + .0007*sin(v*63))
    m.grid([[shell(i/36,j/20) for j in range(-20,21)] for i in range(37)],
           slot=2, flip=sign == 1)
    # The first two rows of faces mark the pale free edge.
    start = len(m.slots) - 36*40
    m.slots[start:start+80] = [3]*80
    edge = [shell(i/30,1) for i in range(31)] + [shell(1,j/16) for j in range(15,-17,-1)]
    edge.extend(shell(i/30,-1) for i in range(29,-1,-1))
    m.join(tube(edge,.006,8),slot=1)
    return m


def bench_detail(s,gold,steel,satin,slate):
    rng = Random(1894)
    patina = s.material("Old brass", (.24,.103,.024), .49,.77)
    wool = s.material("Combed wool", (.026,.095,.073), .92)
    # Fine diagonal nicks are most visible against the black chapter ring.
    wear = Mesh()
    for i in range(275):
        a = rng.random()*tau
        r = rng.uniform(.869,.953)
        wear.join(box(rng.uniform(.008,.031),.00065,rng.uniform(.0006,.0016)),
                  (r*sin(a), .24525, r*cos(a)),(0,rng.uniform(-90,90),0),
                  slot=rng.choice([0,0,0,1]))
    s.mesh("Case wear", wear,[patina,steel])
    # The countersunk rims around the blued steel anchors.
    lines = Mesh()
    for x,z in [(-.606,-.446), (.289,-.688), (.69,.258), (-.578,.514)]:
        for i,r in enumerate((.061,.067,.077,.081)):
            lines.join(torus(r,.0017,56,6),(x,.378,z),slot=i%2)
    s.mesh("Chased anchors",lines,[gold,patina])
    fibers = Mesh()
    for _ in range(5900):
        x,z = rng.uniform(-1.9,1.9),rng.uniform(-1.7,1.41)
        if x*x+z*z<1.01: continue
        a = rng.uniform(0, tau)
        fibers.join(box(rng.uniform(.006,.028),.0016,.002),
                    (x,.0003,z),(0,a*57,rng.uniform(-7,7)),slot=rng.randrange(3))
    s.mesh("Loose fibers",fibers,[wool,wool,slate])
    filings = Mesh()
    for i in range(74):
        x,z = rng.choice([(1.18,-.26),(-1.21,.67),(1.05,.94)])
        filings.join(box(.008,.003,.004),(rng.gauss(x,.112),.002,rng.gauss(z,.118)),
                     (0,rng.randrange(180),0),slot=i%3)
    s.mesh("Brass swarf",filings,[satin,steel,patina])
