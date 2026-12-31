"""A stripped-down endurance racer at the tunnel exit."""
from math import cos, sin, tau, pi
from random import Random

from kit import Mesh, box, cylinder, lathe, mix, torus, tube


def shell(stations):
    """Elliptical transverse sections (length, centre height, rise, half-beam)."""
    m = Mesh()
    rows = [[(x, y + h*sin(i*pi/16), w*cos(i*pi/16)) for i in range(32)]
            for x, y, h, w in stations]
    ids = m.grid(rows, True)
    m.face(ids[0][::-1])
    m.face(ids[-1])
    return m.turned()


def wheels(s):
    for front, x, width in [(False, -.76, .098), (True, .76, .069)]:
        label = "Front" if front else "Rear"
        hub = (x, .32, 0)
        hoop = Mesh()
        for z in [-.048, .048]:
            hoop.join(torus(.223, .012, 88, 10), (0, z, 0))
        for i in range(7):
            a = i*tau/7
            for sign in [-1, 1]:
                hoop.join(tube([(r*cos(t), 0, r*sin(t)) for r, t in
                                [(.03, a), (.142, a+.26), (.22, a+.33+sign*.14)]],
                               [.025, .014, .009], 8))
        s.mesh(label+" magnesium rim", hoop, "Anodized", hub, (90, 0, 0))
        tire = torus(.268, .052, 120, 24)
        # Compress the contact patch at the road after turning the axle to Z.
        tire.bend(lambda x, y, z: (x*1.014, y*width/.052, min(z*1.014, .32)))
        s.mesh(label+" slick", tire, "Rubber", hub, (90, 0, 0))
        disc = Mesh()
        for sign in [-1, 1]:
            disc.join(torus(.236, .003, 96, 6), (0, sign*.056, 0), slot=1)
            disc.join(torus(.255, .0018, 96, 6), (0, sign*(width*.97), 0), slot=0)
            disc.join(cylinder(.054, .074, 32, bevel=.004), (0, -.074 if sign<0 else 0, 0))
            disc.join(cylinder(.023, .028, 8), (0, -.104 if sign<0 else .076, 0), slot=2)
        disc.join(lathe([(.076, .059), (.155, .059), (.155, .066), (.076, .066), (.076, .059)], 80))
        for i in range(36):
            a = i*tau/36
            disc.join(cylinder(.005, .002, 8), (.138*cos(a), .066, .138*sin(a)), slot=3)
            if i%3 == 0:
                disc.join(cylinder(.01, .006, 8), (.09*cos(a), .066, .09*sin(a)), slot=2)
                disc.join(tube([(.036*cos(a), .059, .036*sin(a)), (.091*cos(a+.2), .059, .091*sin(a+.2))], .012, 6), slot=2)
        s.mesh(label+" floating rotor", disc, ["Titanium", "Lacquer", "Brass", "Rubber"], hub, (90, 0, 0))


def build(s):
    s.width, s.height = 1024, 576
    s.material("Rubber", (.016, .019, .025), .53)
    s.material("Anodized", (.05, .066, .087), .28, .8)
    s.material("Titanium", (.42, .47, .51), .26, .88)
    s.material("Brass", (.8, .36, .075), .26, .78)
    s.material("Lacquer", (.85, .043, .009), .19, .27)
    s.material("Smoke", (.015, .046, .06), .1, .64)
    s.material("Arc", (.6, .88, 1), .2, emissive=[5, 12, 18])
    s.material("Scarlet", (.9, .03, .01), .2, emissive=[6, .07, .008])
    wheels(s)

    # Build the bodywork as separate closed lofts so panels can be reshaped.
    s.mesh("Fuel cell", shell([(-.29, .725, .035, .06), (-.17, .764, .106, .155),
        (-.044, .805, .127, .21), (.12, .843, .136, .222), (.27, .84, .118, .182),
        (.365, .788, .072, .121), (.39, .764, .035, .065)]), "Lacquer")
    s.mesh("Rear cowl", shell([(-1.01, .922, .019, .055), (-.86, .902, .053, .116),
        (-.73, .865, .067, .14), (-.45, .769, .055, .11), (-.19, .692, .038, .088)]), "Lacquer")
    s.mesh("Saddle", shell([(-.79, .92, .014, .11), (-.65, .86, .039, .14),
        (-.51, .805, .036, .154), (-.34, .778, .034, .14), (-.2, .79, .013, .12)]), "Rubber")
    s.mesh("Tail blade", tube([(-1.006, .914, -.065), (-1.02, .921, 0), (-1.006, .914, .065)], .009), "Scarlet")
    s.mesh("Intake", shell([(.319, .881, .019, .083), (.495, .841, .096, .194),
        (.654, .824, .08, .166), (.77, .801, .05, .125), (.833, .789, .013, .058)]), "Lacquer")
    s.mesh("Wind deflector", shell([(.37, 1.064, .01, .119), (.483, 1.01, .04, .13),
        (.617, .929, .046, .15), (.758, .859, .022, .112), (.811, .827, .01, .05)]), "Smoke")
    s.mesh("Belly pan", shell([(-.39, .177, .022, .118), (-.106, .16, .06, .178),
        (.192, .17, .071, .192), (.326, .226, .102, .16), (.418, .32, .04, .109)]), "Lacquer")

    rails, suspension, bars, pipes = Mesh(), Mesh(), Mesh(), Mesh()
    for sign in (-1, 1):
        z = sign*.12
        def rail(points, radius, slot=0):
            rails.join(tube([(x, y, z*1.43) for x, y in points], radius, 10), slot=slot)
        rail([(-.78, .328), (-.56, .381), (-.194, .35)], [.037, .061, .064], 1)
        rail([(-.79, .313), (-.36, .276), (-.15, .35)], .023)
        rail([(-.162, .307), (-.28, .616), (.365, .74), (.48, .829)], .029)
        rail([(-.269, .615), (-.061, .517), (.34, .73)], .024)
        rail([(-.044, .412), (-.11, .641)], .018)
        rail([(-.24, .556), (-.68, .84), (-.32, .744), (-.26, .602)], .017, 1)
        rail([(-.35, .426), (-.31, .368), (-.17, .368)], .014, 2)
        rails.join(tube([(-.312, .378, z), (-.312, .378, z*2.3)], .017), slot=2)
        bottom, top = (.76, .32, z), (.481, .934, z)
        for a, b, r, slot in [(0, 1, .027, 0), (.41, 1, .036, 1), (.03, .21, .038, 2),
                           (.39, .43, .04, 2), (.74, .79, .043, 2), (.91, .96, .043, 2)]:
            suspension.join(tube([mix(bottom, top, a), mix(bottom, top, b)], r, 16), slot=slot)
        bars.join(tube([top, (.418, .963, z*1.43), (.35, .952, z*2.57)], .016), slot=0)
        bars.join(tube([(.405, .962, z*1.67), (.35, .952, z*2.57)], .023), slot=1)
        bars.join(tube([(.45, .961, z*1.43), (.449, .94, z*2.5)], .008), slot=0)
        s.mesh("Headlight "+str(sign), tube([(.67, .826, z*1.32), (.771, .81, z*1.04),
                (.821, .804, z*.59), (.83, .804, z*.14)], [.004, .011, .012, .006]), "Arc")
        s.mesh("Ram air "+str(sign), shell([(.102, .60, .011, .009), (.221, .644, .083, .049),
                (.331, .673, .105, .067), (.498, .738, .099, .041), (.588, .815, .028, .018)]),
               "Lacquer", at=(0, 0, z*1.39))
        for k in range(2):
            zz = z*(.42+k*.59)
            pipes.join(tube([(.191, .54, zz), (.31, .474, zz), (.33, .362, zz), (.29, .268, zz),
                    (.16, .225, zz*1.5), (-.18, .211, zz*1.5), (-.38, .259, z*1.76)], .025, 12))
        pipes.join(tube([(-.35, .248, z*1.76), (-.446, .293, z*1.87), (-.79, .491, z*1.88)],
                        [.042, .067, .065], 20), slot=1)
        pipes.join(tube([(-.766, .478, z*1.88), (-.799, .5, z*1.88)], .068, 20), slot=2)
        pipes.join(tube([(-.793, .496, z*1.88), (-.824, .513, z*1.88)], .055, 20), slot=1)
    # Helical spring with its own end stops. The sloping strut runs from the
    # swingarm up to the under-seat frame, at right angles to each winding.
    shock = Mesh()
    start, end = (-.514, .382, .157), (-.349, .685, .157)
    shock.join(tube([start, end], .021, 16))
    for u, v in [(0, .19), (.81, 1)]:
        shock.join(tube([mix(start, end, u), mix(start, end, v)], .044, 16), slot=1)
    winding = []
    for i in range(169):
        x, y, z = mix(start, end, .165+.67*i/168)
        angle = i*tau/21
        winding.append((x+.04*cos(angle), y-.0218*cos(angle), z+.045*sin(angle)))
    shock.join(tube(winding, .009, 8), slot=2)
    s.mesh("Monoshock", shock, ["Titanium", "Anodized", "Brass"])

    trim = Mesh()
    for sign in [-1, 1]:
        # Machined slits and captive bolts on the two side scoops.
        for k in range(3):
            a = .246+k*.034
            trim.join(tube([(a, .606+k*.013, .215*sign), (a+.036, .664+k*.013, .233*sign),
                            (a+.048, .694+k*.013, .233*sign)], [.004, .009, .004], 8), slot=1)
        for x, y, z in [(.207, .634, .215), (.442, .734, .217), (.33, .758, .21),
                      (-.275, .608, .198), (-.16, .325, .198), (-.43, .699, .186)]:
            trim.join(tube([(x, y, (z-.013)*sign), (x, y, (z+.006)*sign)], .009, 8))
            trim.join(tube([(x, y, (z+.005)*sign), (x, y, (z+.007)*sign)], .004, 6), slot=1)
        trim.join(tube([(-.928, .928, .101*sign), (-.846, .913, .121*sign),
                        (-.735, .87, .143*sign), (-.644, .834, .137*sign)], [.002, .005, .006, .002], 6), slot=2)
        trim.join(tube([(-.169, .76, .155*sign), (-.044, .805, .211*sign),
                        (.12, .843, .223*sign), (.269, .84, .182*sign)], [.001, .005, .005, .001], 6), slot=2)
    trim.join(cylinder(.05, .011, 28, bevel=.003), (.12, .974, 0))
    trim.join(cylinder(.033, .008, 20), (.12, .981, 0), slot=1)
    s.mesh("Intake gills and coachlines", trim, ["Titanium", "Rubber", "Brass"])
    s.mesh("Trellis and swingarms", rails, ["Lacquer", "Anodized", "Titanium"])
    s.mesh("Inverted forks", suspension, ["Titanium", "Brass", "Anodized"])
    s.mesh("Clip ons", bars, ["Titanium", "Rubber"])
    s.mesh("Four into two", pipes, ["Brass", "Anodized", "Titanium"])
    fender = lathe([(.335, -.09), (.35, -.08), (.36, 0), (.35, .08), (.335, .09), (.335, -.09)], 64, sweep=107)
    s.mesh("Fender", fender, "Lacquer", (.76, .32, 0), (90, 0, 41))
    s.mesh("Caliper", box(.077, .12, .066, .021), "Lacquer", (.648, .333, .088), (0, 0, 21))
    s.mesh("Crankcase", box(.476, .39, .33, .052), "Anodized", (-.002, .225, 0))
    fin = Mesh()
    for i in range(9):
        fin.join(box(.173, .009, .364, .003, 1), (.144, .43+i*.025, 0))
    s.mesh("Cooling fins", fin, "Titanium")
    cover = Mesh()
    for x, y, r in [(-.071, .373, .135), (.109, .353, .072)]:
        cover.join(cylinder(r, .38, 40, bevel=.013), (x, -.19, y), slot=0)
        cover.join(torus(r*.84, .005, 48, 8), (x, .191, y), slot=1)
        cover.join(cylinder(.032, .02, 12), (x, .19, y), slot=2)
        for i in range(10):
            cover.join(cylinder(.006, .007, 6), (x+r*.72*cos(i*tau/10), .19, y+r*.72*sin(i*tau/10)), slot=1)
    cover.bend(lambda x, y, z:(x, z, y)).turned()
    s.mesh("Clutch", cover, ["Anodized", "Titanium", "Brass"])
    s.material("Wet road", (.02, .028, .04), .235, .28)
    s.mesh("Runway", box(22, .1, 12), "Wet road", (0, -.1, 0))
    s.mesh("Tunnel wall", box(22, 6, .15), "Anodized", (0, 0, -3))
    rng = Random(783)
    streaks = Mesh()
    for i in range(47):
        x, y = rng.uniform(-6, 5), rng.uniform(.08, 2.5)
        streaks.join(box(rng.uniform(.4, 5), rng.uniform(.002, .04), .006), (x, y, -2.9+i*.009), slot=i%3)
    for z in [-.8, .71]:
        streaks.join(box(14, .001, .055), (0, 0, z), slot=2)
    s.mesh("Slipstream", streaks, ["Scarlet", "Arc", "Titanium"])
    s.tool("environment_set", preset="studio", ambientIntensity=.19, hdriVisibleInBackground=False,
           backgroundColor=[.008, .012, .018])
    for name, pos, color, power in [("Top", [-.4, 2.4, .7], [1, .9, .8], 6),
                                 ("Edge", [-1, 1.5, -1], [.14, .57, 1], 8),
                                 ("Apron", [2, 1.1, 1], [1, .45, .19], 4)]:
        s.tool("object_add_light", name=name, kind="area", position=pos, target=[0, .48, 0],
               width=2, height=.46, intensity=power, color=color, castsShadows=True)
    s.tool("object_add_camera", name="Chase", position=[1.42, .682, 3.32], target=[.06, .5, 0],
           focalLengthMM=52, setActive=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", bloomEnabled=True,
           bloomIntensity=.18, bloomThreshold=2, vignetteIntensity=.23, filmGrain=0)
