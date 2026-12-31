"""The Cathedral Below. A diver crosses the nave of a sunken abbey."""
from math import cos, sin, tau, atan2, pi
from random import Random

from kit import Mesh, add, arch, box, cylinder, heightfield, lathe, mul, rock, sphere, torus, tube
from scenes.parts_studio import camera


def masonry(s):
    stone = ["Drowned limestone", "Tide marks", "Lichen"]
    # Each linked arcade carries eight attached shafts, octagonal bases and
    # acanthus capitals. The paired ribs meet in a two-centred ogive.
    column = lathe([(0, 0), (1.25, 0), (1.25, .45), (1.08, .59), (1.08, .69), (.95, .71),
                    (.91, .94), (.73, 1), (.69, 8), (.9, 8.22), (1.09, 8.8), (1.2, 8.82),
                    (1.2, 9.12), (0, 9.12)], 12)
    for j in range(12):
        a = tau*j/12
        column.join(cylinder(.18 if j%3 else .26, 7.24, 10), (.68*cos(a), .91, .68*sin(a)), slot=j%2)
        column.join(tube([(x*cos(a), y, x*sin(a)) for x, y in
                          ((.8, 8.2), (1, 8.52), (1.21, 8.61), (1.26, 8.55), (1.24, 8.49))],
                         [.035, .143, .122, .095, .025], 6), slot=2)
    for y, radius in ((.68, 1.06), (.95, .97), (8.06, .94), (8.79, 1.14), (9.18, 1.17)):
        column.join(torus(radius, .071, 32, 7), (0, y, 0), slot=1)
    for i in range(5):
        for sign in (-1, 1):
            point = (7.45*sign, 0, -10 + i*6.5)
            if not i and sign == -1:
                s.mesh("Pillar 1", column, stone, point)
            else:
                s.instance("Pillar 1", f"Pillar {2*i+(3+sign)//2}", point)

    def ogive(span, rise):
        # Circles have vertical tangents at their springers.
        m = Mesh()
        for side in (-1, 1):
            for y, z, radius, slot in ((.2, 0, .46, 0), (0, .31, .137, 1), (0, -.31, .137, 1),
                                       (-.11, 0, .146, 2), (.32, .38, .094, 0), (.32, -.38, .094, 0)):
                R = (rise*rise + span*span)/(2*span)
                end = atan2(rise, R-span)
                path = [(side*(span-R+R*cos(end*k/28)), y+R*sin(end*k/28), z) for k in range(29)]
                m.join(tube(path, radius, 8), slot=slot)
        return m
    archway = ogive(7.45, 10.7)
    aisle = ogive(3.25, 5.5)
    for i in range(4):
        z = -10 + i*6.5
        at = (0, 9.03, z)
        if not i:
            s.mesh("Nave 1", archway, stone, at)
        else:
            s.instance("Nave 1", f"Nave {i+1}", at)
        for sign in (-1, 1):
            at = (7.45*sign, 9.03, z+3.25)
            if not i and sign == -1:
                s.mesh("Bay 1", aisle, stone, at, (0, 90, 0))
            else:
                s.instance("Bay 1", f"Bay {2*i+(3+sign)//2}", at, (0, 90, 0))
    gallery = Mesh()
    for j in range(8):
        gallery.join(arch(1.46, 5.1, .21, .76, 12, .85), (1.68*(j-3.5), 0, 0))
        gallery.join(cylinder(.15, 3.82, 9), (1.68*(j-3), 0, .39), slot=1)
    gallery.join(box(14, .46, 1.19, .072, 1), (0, 5.25, 0), slot=1)
    for i, z in enumerate((-10.45, -17.3)):
        s.mesh(f"Choir screen {i+1}", gallery, stone, (0, 0, z))
    for side in (-1, 1):
        row = Mesh()
        for i in range(7):
            row.join(arch(3.88, 15.6, .76, 1.1, 14, .73), (i*4.64, -.7, 0))
        s.mesh(f"Ambulatory {side}", row, stone, (side*15, 0, -16), (0, -90, 0))
    stairs = Mesh()
    for i in range(8):
        stairs.join(box(10.6, .157*(i+1), .66, .032, 1), (0, 0, -4-i*.66), slot=i%2)
    stairs.join(box(9, 1.29, 3.3), (0, 0, -10.62))
    s.mesh("Presbytery", stairs, stone)


def rose(s):
    # The foil is broken where the east quadrant of the roof fell.
    frame, lead, panes = Mesh(), Mesh(), Mesh()
    shades = ["Vermilion", "Amber", "Pearl", "Indigo", "Cyan"]
    for radius, depth in [(.46, .074), (1.07, .14), (1.37, .066), (4.61, .106),
                          (5.12, .075), (5.37, .13), (5.68, .31), (6.08, .12)]:
        frame.join(torus(radius, depth, 112, 9), rot=(90, 0, 0))
    r = Random(31)
    for i in range(16):
        angle = i*tau/16
        def radial(radius, delta=0, z=0):
            a = angle+delta
            return radius*cos(a), radius*sin(a), z
        if i not in (2, 3):
            frame.join(tube([radial(1.06), radial(4.62)], .087, 7))
        for j in range(4):
            lo, hi = j*pi/32, (j+1)*pi/32
            lead.join(tube([radial(.43, lo), radial(1.36, lo)], .017, 4))
            lead.join(tube([radial(4.61, lo), radial(5.36, lo)], .023, 4))
            for a, b, col in ((.44, 1.08, [1, 2, 2, 1]), (1.09, 1.38, [0, 3, 0, 3]),
                              (4.56, 5.09, [3, 4, 4, 3]), (5.09, 5.36, [2, 0, 2, 0])):
                if r.random() < .075:
                    continue
                panes.face([panes.point(p) for p in (radial(a, lo), radial(b, lo), radial(b, hi), radial(a, hi))], col[j])
        if i in (2, 3, 5, 9):
            continue
        delta = pi/16
        frame.join(torus(.693, .065, 25, 5), radial(3.9, delta), (90, 0, 0))
        def petal(t, u):
            size = 1.33 + t*3.24
            return radial(size, delta + .17*u*(sin(pi*t)**.59), .012)
        for j in range(10):
            if i in (1, 4, 10, 11) and j > 5:
                break
            lo, hi = j/10, (j+1)/10
            if j < 9:
                lead.join(tube([petal(hi, -1), petal(hi, 1)], .024, 5))
            for k in range(4):
                u, v = -.999 + .5*k, -.499 + .5*k
                lead.join(tube([petal(lo, u), petal(hi, u)], .036 if k == 0 else .016, 5))
                if r.random() < .086:
                    continue
                colour = [3, 1, 1, 3] if i%2 else [2, 0, 0, 2]
                if j in (2, 6, 9):
                    colour = [4, 2, 2, 4]
                points = [petal(lo, u), petal(hi, u), petal(hi, v), petal(lo, v)]
                panes.face([panes.point(p) for p in points[:3 if r.random() < .06 else 4]], colour[k])
    at = (0, 11.57, -10.4)
    frame.join(torus(.27, .032, 35, 6), rot=(90, 0, 0))
    for i in range(8):
        frame.join(torus(.12, .015, 15, 4), (.34*cos(i*pi/4), .34*sin(i*pi/4), .01), (90, 0, 0))
    s.mesh("Rose • tracery", frame, "Drowned limestone", at)
    s.mesh("Rose • lead", lead, "Tide marks", at)
    s.mesh("Rose • shattered glass", panes, shades, at)


def seabed(s):
    r = Random(42)
    floor = heightfield(50, 52, lambda x, z: -.17 + .18*sin(.65*x+.3*z)*sin(z*.95)
                        + .04*sin(7*x+1.6*z) + .8*min(abs(x)*.1, 1)**2, 120, 105)
    s.mesh("Silt", floor, "Sand")
    ruins = Mesh()
    for i in range(280):
        side = r.choice((-1, 1))
        x = side*r.uniform(3.2, 13)
        z = r.uniform(-14, 12)
        size = r.uniform(.15, 1.21)
        shape = rock(size, 18+i, 6) if i%3 else box(size*1.86, size*.82, size*1.2, .047, 1)
        ruins.join(shape, (x, .24, z), (r.uniform(-41, 41), i*13, r.uniform(-24, 24)), slot=i%3)
    for j in range(62):
        a = j*tau/62
        x, z = -2.52 + .71*cos(a), 7.76+.82*sin(a)
        ruins.join(rock(r.uniform(.12, .39), j, 4), (x, r.uniform(.07, .54), z), slot=j%3)
    s.mesh("Fallen voussoirs", ruins, ["Lichen", "Tide marks", "Drowned limestone"])


def silversides(s):
    # A twisting shoal between the diver and the oculus. Each fish has a
    # tapered dark back, flashing flank, forked tail and slim fins.
    def fish(turn):
        m = Mesh()
        rings = []
        for x, radius in [(-.43, .024), (-.25, .062), (.06, .125), (.29, .104), (.45, .019)]:
            rings.append([m.point((x, radius*cos(tau*k/6), radius*.52*sin(tau*k/6)+turn*x*x)) for k in range(6)])
        for a, b in zip(rings, rings[1:]):
            for j in range(6):
                k = (j+1)%6
                m.face([a[j], a[k], b[k], b[j]], [1, 0, 2, 2, 0, 1][j], True)
        m.face(rings[-1], 0)
        m.face(rings[0][::-1], 0)
        for side in (-1, 1):
            m.face([m.point(p) for p in ((-.37, 0, .16*turn), (-.61, .148*side, .34*turn), (-.54, 0, .29*turn))], 1)
            m.face([m.point(p) for p in ((.13, .094*side, 0), (-.094, .18*side, 0), (-.026, .074*side, 0))], 1)
        return m
    shapes = [fish(.25), fish(-.3), fish(.1)]
    r = Random(152)
    for i in range(2):
        m = Mesh()
        for j in range(392 if not i else 98):
            t = r.random()
            x = -12 + t*23
            z = -1.2 + 3.55*cos(5*t) + r.gauss(0, .89)
            y = 8.9 - t*5 + 1.8*sin(6*t) + r.gauss(0, .17+.62*sin(2.8*t)**2)
            tilt = -12 + 23*cos(6*t) + r.uniform(-14, 14)
            if i:
                x, y, z = -8.3+9.4*t, 2.33+2.75*t**2+r.gauss(0, .32), 7.75+1.2*cos(5*t)+r.gauss(0, .5)
                tilt = 39*t + r.uniform(-9, 9)
            m.join(r.choice(shapes), (x, y, z), (r.uniform(-35, 35), 27*sin(5*t)+r.uniform(-25, 25), tilt),
                   r.uniform(.17, .47))
        s.mesh(f"Pilchard run {i+1}", m, ["Silver scale", "Indigo back", "Nacre"])


def diver(s):
    m = Mesh()
    m.join(sphere(.24, 12, 8), (0, 0, 0), scale=(1.55, .71, .93))
    m.join(sphere(.138, 13, 8), (-.4, .056, 0))
    m.join(sphere(.085, 12, 6), (-.48, .069, 0), scale=(.82, .71, 1.62), slot=1)
    m.join(sphere(.127, 12, 8), (.07, .19, 0), scale=(2.51, 1, 1), slot=1)
    for sign in (-1, 1):
        m.join(tube([(-.28, .045, sign*.18), (-.43, -.13, sign*.21), (-.71, .034, sign*.22)],
                    [.078, .059, .042], 7))
        dy = .17*sign
        m.join(tube([(.21, 0, .1*sign), (.57, dy-.09, .14*sign), (.9, dy+.062, .22*sign)],
                    [.11, .084, .039], 7))
        m.join(sphere(.132, 10, 6), (1.07, .096+dy, .22*sign), (19, 0, 8), (2.01, .11, .81), slot=1)
    m.join(tube([(-.72, .03, .22), (-.81, .07, .22)], .052, 9), slot=2)
    m.join(tube([(-.41, 0, .11), (-.31, -.06, .23), (-.2, .092, .26), (-.16, .239, .04)], .017, 6))
    at = (4.16, 4.04, 3.32)
    s.mesh("The surveyor", m, ["Neoprene", "Safety orange", "Torch"], at, (0, -14, -26))
    bubbles = Mesh()
    r = Random(71)
    for j in range(65):
        t = r.random()
        point = (-.41 + .22*sin(13*t)*t + r.uniform(-.098, .098), .37 + 3.6*t, r.gauss(0, .143))
        bubbles.join(sphere(r.uniform(.008, .048), 7, 4), point, scale=(1, .89, 1))
    s.mesh("Exhalation", bubbles, "Bubbles", at)
    s.tool("object_add_light", name="Edge of the beam", kind="spot", position=[5.2, 10.72, 2.24],
           target=[4.52, 3.88, 3.51], innerConeDegrees=6, outerConeDegrees=14, range=15,
           color=[.68, .93, 1], intensity=340, castsShadows=True)
    s.tool("object_add_light", name="Dive light", kind="spot", position=[3.34, 4.52, 3.37],
           target=[-1, 7.6, -.5], innerConeDegrees=3, outerConeDegrees=10, range=10, color=[1, .73, .37], intensity=223)


def marine_garden(s):
    """Gorgonian fans, ribbons of kelp and colonies on the piers."""
    r = Random(38)
    def fan():
        m = Mesh()
        def twig(p, reach, a, level):
            path = [p]
            for j in range(4):
                a += r.uniform(-.25, .25)
                path.append(add(path[-1], (reach*sin(a)*.27, reach*cos(a)*.27, reach*r.uniform(-.041, .036))))
            m.join(tube(path, [(.049-.006*i)*reach+.0051 for i in range(5)], 5), slot=int(level < 2))
            if level <= 1:
                m.join(sphere(.016, 5, 3), path[-1], slot=2)
            if level:
                twig(path[4], reach*.76, a*.72, level-1)
                for j, side in [(2, -1), (3, 1)]:
                    twig(path[j], reach*r.uniform(.47, .75), a*.68+side*r.uniform(.48, 1.37), level-1)
        for angle in (-.75, 0, .63):
            twig((0, 0, 0), 1-abs(angle)*.45, angle, 4)
        return m
    stations = [(-2.58, 7.84, .95), (6.13, 8.24, .8), (-5.68, 3.4, .74), (5.94, 2.98, .58),
                (-6.7, -3.1, .68), (6.09, -3.6, .55), (4.73, 8.04, .41), (-2.68, 8.18, .45)]
    strands = Mesh()
    for i, (x, z, h) in enumerate(stations):
        if i < 2:
            s.mesh(f"Fan {i}", fan(), ["Oxide", "Red coral", "Peach"] if i == 0 else ["Gold coral", "Peach", "Nacre"],
                   (x, .46, z), (0, 20 if i==0 else -22, -9), h)
        else:
            s.instance(f"Fan {i%2}", f"Fan {i}", (x, .19, z), (0, 25*sin(i), 11*cos(i)), h)
        for j in range(59):
            px, pz = x+r.uniform(-1, 1), z+r.uniform(-1, 1)
            angle, length = r.random()*tau, h*r.uniform(.69, 2.92)
            w = r.uniform(.018, .052)
            rows = []
            for k in range(22):
                t = (k+.001)/21.002
                center = (px+.33*length*t*cos(angle)+.153*sin(9*t+angle), .035+length*t,
                          pz+.33*length*t*sin(angle)+.067*cos(13*t+angle))
                breadth = w*(.24+sin(pi*t)**.46)*(1+.23*sin(13*t))
                side = mul((cos(5*t+angle), .28, sin(5*t+angle)), breadth)
                rows.append([add(center, mul(side, -1)), center, add(center, side)])
            strands.grid(rows, slot=r.choice([0, 1, 1]))
    s.mesh("Oarweed", strands, ["Sea lettuce", "Ochre kelp"])
    crust = Mesh()
    for j in range(42):
        a = r.uniform(0, tau)
        y = r.uniform(.72, 7.85)
        for i in range(r.randrange(4, 22)):
            b = a+r.gauss(0, .13)
            size = r.uniform(.04, .233)
            point = (.82*cos(b), y+r.gauss(0, .141), .82*sin(b))
            crust.join(sphere(size, 7, 4), point, (14, i*28, 19), (1.31, .53, 1.21), slot=j%3)
    s.mesh("Epiphytes", crust, ["Sea lettuce", "Oxide", "Ochre kelp"], (7.45, 0, 3))
    for j, p in enumerate([(-7.45, 0, 3), (7.45, 0, -3.5), (-7.45, 0, -3.5), (7.45, 0, 9.5)]):
        s.instance("Epiphytes", f"Epiphytes {j+2}", p, (0, j*83+18, 0))
    s.tool("object_add_light", name="Dive strobe", kind="area", position=[.4, 4.68, 10.53],
           target=[-3.7, 1.88, 8.3], color=[1, .69, .52], width=1.56, height=1.09, intensity=12, castsShadows=True)
    s.tool("object_add_light", name="Trace of late sun", kind="area", position=[4, 4.87, 7.1],
           target=[6.28, 1.65, 8.25], color=[1, .77, .53], width=1.09, height=1.2, intensity=11, castsShadows=True)


def roof(s):
    """Overhanging remnants sheltering the near end from the surface light."""
    shade = Mesh()
    r = Random(248)
    for i in range(34):
        z = -19 + i*1.14
        for side in (-1, 1):
            edge = r.uniform(-1.2, 2.1) + ((2.7 if side < 0 else 6.8) if z < 4 else .04)
            shade.join(box(25-edge, 1.4, 1.19), (side*(25+edge)*.5, 19.84, z), slot=i%2)
            if z < 3.5:
                for j in range(3):
                    block = box(r.uniform(.57, 1.04), r.uniform(.43, 1), .54, .057, 1)
                    shade.join(block, (side*(edge+.09), 19.68, z+.35*(j-1)),
                               (r.uniform(-21, 9), r.uniform(-24, 24), r.uniform(-11, 15)), slot=j%2)
    s.mesh("Broken vaults", shade, ["Tide marks", "Lichen"])


def compose(s):
    for name, tone in [("Drowned limestone", [.174, .196, .183]), ("Tide marks", [.029, .063, .054]),
                       ("Lichen", [.18, .22, .18]), ("Sand", [.32, .39, .36]), ("Neoprene", [.004, .006, .008]),
                       ("Safety orange", [.97, .262, .012])]:
        s.material(name, tone, .65)
    for name, tone in [("Vermilion", [1, .042, .013]), ("Amber", [1, .344, .012]), ("Pearl", [1, .71, .285]),
                       ("Indigo", [.019, .044, .53]), ("Cyan", [.013, .61, .76])]:
        s.material(name, tone, .23, emissive=mul(tone, 3.2), doubleSided=True)
    s.material("Torch", (1, .61, .24), emissive=[25, 19, 11])
    s.material("Bubbles", (.72, .93, 1), .035, transmission=.86, ior=1.32)
    s.material("Silver scale", (.72, .97, .99), .23, .47, emissive=[.012, .035, .059])
    s.material("Indigo back", (.023, .108, .139), .35, .39, doubleSided=True)
    s.material("Nacre", (.76, .96, 1), .25, .38)
    for name, tone in [("Oxide", (.32, .031, .009)), ("Red coral", (.95, .074, .023)),
                       ("Gold coral", (.75, .28, .026)), ("Peach", (.93, .45, .099)),
                       ("Sea lettuce", (.011, .088, .059)), ("Ochre kelp", (.111, .151, .021))]:
        s.material(name, tone, .49, doubleSided=True)
    marine_garden(s)
    roof(s)
    masonry(s)
    rose(s)
    seabed(s)
    silversides(s)
    diver(s)
    s.tool("environment_set", preset="tropicalLagoon", ambientIntensity=.043, hdriVisibleInBackground=False,
           backgroundColor=[.012, .185, .281])
    s.tool("object_add_light", name="Surface", kind="directional", position=[8, 19, -6], target=[0, 0, 0],
           color=[.39, .91, 1], intensity=3.38, castsShadows=True)
    s.tool("object_add_light", name="Lantern in the apse", kind="point", position=[0, 10, -9.5],
           color=[1, .41, .11], intensity=106, range=9, castsShadows=True)
    s.tool("object_add_light", name="Oculus", kind="spot", position=[6, 19, -2], target=[-3, 0, 4],
           color=[.58, .97, 1], intensity=4150, range=30, innerConeDegrees=6, outerConeDegrees=11, castsShadows=True)
    s.tool("scene_volume", action="add", name="Water column", kind="fog", position=[0, 10, -4], size=[42, 28, 42],
           color=[.083, .57, .82], anisotropy=.53, density=.040, noise=.19, noiseSize=4, edge=.08)
    motes = Mesh()
    r = Random(44)
    for i in range(880):
        point = (r.uniform(-9, 9), r.uniform(.54, 13), r.uniform(-7, 11))
        motes.join(sphere(r.uniform(.002, .014), 4, 2), point, scale=(1.14, .7, 1), slot=i%2)
    s.mesh("Marine snow", motes, ["Nacre", "Silver scale"])
    s.tool("configure_atmosphere", fogColor=[.003, .056, .084], fogDensity=.017,
           fogHeightFalloff=0, fogStartDistance=1, fogMaxOpacity=.81)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", bloomEnabled=True, bloomIntensity=.31,
           bloomThreshold=1.2, vignetteIntensity=.34)
    camera(s, "Down in the choir", (2.8, 2.68, 14), (1.29, 7.3, -7), 19)
