"""The Dragon's Library. A retiring archivist reads one more chapter to her oldest friend."""
from math import sin, cos, pi, tau, sqrt
from random import Random

from kit import (Mesh, add, sub, cross, unit, mul, mix, rotate, length, clamp, arch,
                 tube, box, cylinder, sphere, torus)
from scenes.parts_emberdragon import curve, spline, vein_picture
from scenes.parts_villagegameset import png


HIDE = ["Bottle glass", "Peacock", "Patina", "Speckled", "Obsidian", "Amber", "Bronze", "Ivory"]
HEAD = (-2.32, 0, 1.48)
TURN = (0, -18, 0)


def oval(m, p, scale, slot, rot=(0, 0, 0), n=16):
    m.join(sphere(1, n, n//2), p, rot, scale, slot)


def branch(m, coords, widths, slot, steps=14, sides=10):
    path = curve([(*p, r) for p, r in zip(coords, widths)], steps)
    m.join(tube([p[:3] for p in path], [max(.002, p[3]) for p in path], sides), slot=slot)


def tile(m, position, normal, towards, size, width, height, slot):
    """A single overlapping scute. One raised keel, with its tip pointing down the spine."""
    v = unit(cross(normal, towards))
    u = cross(v, normal)
    def point(x, y, z):
        return m.point(add(position, add(mul(normal, z*height), add(mul(u, x*size), mul(v, y*width)))))
    ring = [point(x, y, z) for x, y, z in [(-.42, 0, -.3), (-.23, -.47, 0), (.14, -.52, .05),
            (.75, 0, .03), (.14, .52, .05), (-.23, .47, 0)]]
    high = point(.04, 0, 1)
    for i in range(6):
        m.face((ring[i-1], ring[i], high), slot, True)


def horns(m, path, radius, slot=5, rings=13):
    pts = curve(path, rings*4)
    sizes = [radius*(1-i/(4*rings))**.82*(1+.046*sin(i*pi*.5))+.004 for i in range(len(pts))]
    m.join(tube(pts, sizes, 14), slot=slot)
    for i in [4, 8, 12, 14]:
        m.join(tube(pts[i:i+2], [sizes[i]*1.03, sizes[i+1]*1.02], 14), slot=6)


def head(s):
    rng = Random(502)
    # x, lower lip, brow, half width. Cheek and nasal bridge have separate arches.
    profile = [(-1.56, .7, .84, .07), (-1.27, .37, 1.63, .86), (-.68, .24, 2.18, 1.26),
               (-.18, .28, 2.19, 1.25), (.27, .37, 1.99, 1.14), (.58, .42, 1.78, 1.01),
               (1.04, .46, 1.53, .78), (1.68, .48, 1.29, .62), (2.15, .44, 1.31, .73),
               (2.47, .45, 1.16, .62), (2.68, .52, .93, .38), (2.74, .69, .79, .07)]
    def point(t, a):
        x, low, high, width = spline(profile, t)
        # Flatten the line of the lips, making space for the lower jaw.
        def shaped(x):
            return x * max(abs(x), 1e-7)**(-.32)
        return x, low + (high-low)*(.5+.5*shaped(cos(a))), width*shaped(sin(a))
    skull, relief, crest = Mesh(), Mesh(), Mesh()
    def capped(rows, slot):
        bands = skull.grid(rows, closed_u=True, slot=slot)
        for ring in (bands[0][::-1], bands[-1]):
            middle = skull.point(tuple(sum(skull.points[i][axis] for i in ring)/len(ring)
                                     for axis in range(3)))
            for j in range(len(ring)):
                skull.face([ring[j-1], ring[j], middle], slot, True)
    capped([[point(k/7, a*tau/48) for a in range(48)] for k in range(78)], 0)
    chin = [(-1.32, .38, .07, .07), (-.46, .36, .36, 1.15), (.26, .34, .34, 1.1),
            (.88, .32, .32, .85), (1.68, .31, .29, .57), (2.2, .33, .27, .62),
            (2.51, .41, .18, .46), (2.69, .52, .04, .08)]
    capped([[(x, y+h*cos(i*tau/36), w*sin(i*tau/36)) for i in range(36)]
                for x, y, h, w in curve(chin, 50)], 2)
    for i in range(36):
        for k in range(-12, 13):
            t = .89 + i*.27
            a = (k+.5*(i%2))*.182
            pos = point(t, a)
            u = sub(point(t+.05, a), point(t-.05, a))
            v = sub(point(t, a+.05), point(t, a-.05))
            normal = unit(cross(v, u))
            if -.02 < pos[0] < .94 and .99 < abs(a) < 1.63:
                continue
            shrink = 1-.689*clamp((t-8.5)/2)
            tile(relief, add(pos, mul(normal, .011*shrink)), normal, mul(u, -1),
                 min(.34*shrink, length(u)*4), min(.37*shrink, length(v)*2.35),
                 rng.uniform(.028, .075)*shrink,
                 rng.choice([0, 1, 1, 1, 2, 3]))
    for side in (-1, 1):
        def mirror(x, y, z):
            return x, y, side*z
        # The closed eye, upper lid, and long eyebrow sweeping into the crown.
        eyelid = [(.04, 1.46, 1.235), (.25, 1.33, 1.18), (.58, 1.28, 1.036), (.86, 1.31, .875)]
        for dy, dz, width, mat in [(-.067, .019, .053, 5), (.135, -.041, .176, 1), (0, .063, .038, 4)]:
            branch(skull, [mirror(x, y+dy, z+dz) for x, y, z in eyelid],
                   [.012, width, width*.86, .01], mat)
        branch(skull, [mirror(x, y, z) for x, y, z in [(1.07, 1.34, .59), (.39, 1.77, .88),
            (-.4, 1.93, .94), (-1.2, 2.28, 1.21)]], [.042, .21, .29, .011], 1)
        # Dark split between the two jaws and a row of small enamel fangs.
        lip = [(-.2, .48, 1.14), (.55, .51, .976), (1.1, .524, .74), (1.67, .523, .555),
               (2.18, .51, .612), (2.51, .558, .47), (2.66, .62, .25), (2.71, .652, 0)]
        branch(skull, [mirror(*p) for p in lip], [.004, .036, .038, .032, .034, .028, .026, .019], 4, 40)
        for i in (1, 3, 4, 6, 8, 10, 11):
            x, y, z = spline(lip, .93+.341*i)
            size = .19 if i in (3, 10) else rng.uniform(.065, .14)
            branch(skull, [mirror(x, y+.065, z-.035), mirror(x, y, z+.01), mirror(x-.045, y-size, z+.012)],
                   [.055, .045, .003], 7, 6)
        oval(skull, mirror(2.28, 1.05, .55), (.34, .18, .19), 1, (0, side*23, -9))
        oval(skull, mirror(2.35, 1.105, .674), (.189, .082, .058), 4, (0, side*23, -20))
        for k in range(4):
            x = -.47 - k*.22
            branch(crest, [mirror(x, 1.34-k*.17, 1.01), mirror(x-.39, 1.44-k*.2, 1.33),
                           mirror(x-1.09+k*.065, 1.86-k*.28, 1.69)], [.28, .178, .003], 2)
        horns(crest, [mirror(x, y, z) for x, y, z in [(-.45, 1.89, .68), (-.98, 2.34, .93),
              (-1.87, 2.75, 1.33), (-2.48, 3.31, 1.5), (-2.72, 3.94, 1.43)]], .413, 5, 20)
        horns(crest, [mirror(-.74, 1.36, 1), mirror(-1.82, 1.96, 1.44), mirror(-2.69, 2.69, 1.81)], .229)
        horns(crest, [mirror(1.95, 1.14, .22), mirror(1.92, 1.45, .29), mirror(1.73, 1.64, .33)], .136, 2)
        # Fit the throat scutes directly to the jaw.
        for j in range(27):
            t = 1.1+j*.181
            x, y, h, width = spline(chin, t)
            axis = unit(sub(spline(chin, t+.01), spline(chin, t-.01)))
            for off in (-.11, .33, .82):
                p = mirror(x, y-h*sin(off), width*cos(off))
                n = unit(mirror(0, -sin(off), cos(off)))
                tile(crest, p, n, mul(axis, -1), .176, .178, .052, 1 if j%6 else 2)
    for x, y, h in [(-1.25, 1.55, 1.13), (-.83, 1.96, 1.14), (-.44, 2.05, .8), (-.01, 2, .64),
                  (.39, 1.89, .51), (.8, 1.62, .42), (1.2, 1.39, .31)]:
        branch(crest, [(x, y, 0), (x-.18, y+.44*h, 0), (x-.54*h, y+h, 0)], [.2*h, .146*h, .004], 2)
    for name, m in [("Slumber", skull), ("Facial scales", relief), ("Horn crown", crest)]:
        s.mesh(name, m, HIDE, HEAD, TURN)


def trunk(s):
    # Spine from the skull to the spiral at the tail tip, with maximum rib depth.
    sections = [(-2.87, 1.06, 1.27, .68), (-4.31, 1.23, .79, 1.03), (-4.93, 1.53, -.76, 1.1),
                (-3.88, 1.65, -2.11, 1.23), (-1.83, 1.77, -2.54, 1.57), (.52, 1.91, -2.48, 1.97),
                (2.88, 1.57, -2.08, 1.57), (4.43, 1.06, -.68, 1.12), (4.64, .79, 1.12, .81),
                (3.79, .625, 2.08, .63), (2.54, .49, 2.67, .49), (1.31, .33, 3.07, .33),
                (.16, .205, 3.34, .204), (-.37, .14, 3.89, .134), (-.11, .12, 4.38, .097), (.67, .052, 4.47, .021)]
    def section(t):
        values = spline(sections, t)
        d = unit(sub(spline(sections, t+.01), spline(sections, t-.01)))
        side = unit(cross(d, (0, 1, 0)))
        return values[:3], values[3], d, side, cross(side, d)
    skin, plates, ridge = Mesh(), Mesh(), Mesh()
    path = curve(sections, 135)
    skin.join(tube([p[:3] for p in path], [p[3] for p in path], 38))
    rng = Random(483)
    t = .09
    row = 0
    while t < 14.87:
        pos, r, d, side, up = section(t)
        size = .187*sqrt(r)
        steps = max(7, round(6*r/size))
        for k in range(steps):
            a = (k+.5*(row%2))*tau/steps
            n = add(mul(up, cos(a)), mul(side, sin(a)))
            if n[1] < -.45 or n[2] < -.73:
                continue
            tile(plates, add(pos, mul(n, r+.004)), n, d, size*1.38, size*1.42, size*.31,
                 rng.choice([0, 1, 1, 1, 2, 3]))
        t += size*.81/length(sub(spline(sections, t+.05), spline(sections, t-.05)))*.1
        row += 1
    for i in range(52):
        p, r, d, _, up = section(.71+i*.258)
        h = r*.7
        o = add(p, mul(up, r*.93))
        branch(ridge, [o, add(o, add(mul(up, .52*h), mul(d, .13*h))),
                       add(o, add(mul(up, h), mul(d, .48*h)))], [.165*r, .107*r, .003],
               5 if i%4 == 0 else 2, 10)
    s.mesh("Coiled spine", skin, HIDE)
    s.mesh("Dorsal shields", plates, HIDE)
    s.mesh("Quills", ridge, HIDE)
    # Two articulated feet, with curved claws resting on the floor.
    for j, (x, z) in enumerate([(-1.15, .03), (3.65, .42)]):
        m = Mesh()
        branch(m, [(x, 1.8, z-2), (x+.81, .99, z-.87), (x+.26, .54, z), (x, .35, z+.26)],
               [.63, .55, .336, .38], 1, 26, 20)
        oval(m, (x, .31, z+.33), (.66, .32, .57), 1, n=24)
        for k in range(4):
            dx = (k-1.5)*.32
            q = (x+dx, .234, z+.56-abs(dx)*.35)
            branch(m, [q, add(q, (-.17, .023, .28)), add(q, (-.31, -.057, .48))], [.18, .17, .12], 2)
            branch(m, [add(q, (-.29, -.036, .46)), add(q, (-.4, -.06, .62)), add(q, (-.61, -.228, .73))], [.127, .091, .004], 5)
        s.mesh("Talons "+str(j+1), m, HIDE)


def wings(s):
    for side in (1, -1):
        wrist = (-.57, 5.14, -1.04)
        fingers = [[(-2.04, 2.22, -1.48), (-2.38, 3.11, -1.36), (-1.94, 4.13, -1.22), wrist],
                   [(3.34, 1.64, -.55), (1.17, 2.86, -.29), (.32, 3.94, -.45), wrist],
                   [(4.81, 1.62, -.63), (2.87, 3.46, -.51), (.72, 4.59, -.66), wrist],
                   [(5.36, 2.08, -1), (3.75, 4.23, -1.04), (1.25, 4.96, -1.12), wrist]]
        def tilt(p):
            x, y, z = p
            return (x, y, z) if side == 1 else (x-.91, y+.57, -5.06-z)
        bones, silk = Mesh(), Mesh()
        fingers = [[tilt(p) for p in finger] for finger in fingers]
        for i, f in enumerate(fingers):
            branch(bones, f, [.031, .066, .078, .135] if i else [.36, .265, .164, .153], 1, 33, 16)
            # Short rows of plates between the knuckles taper to the finger tips.
            for j in range(2, 23):
                t = j/8
                p = spline(f, t)
                r = spline([(.031,), (.066,), (.078,), (.135,)] if i
                           else [(.36,), (.265,), (.164,), (.153,)], t)[0]
                tangent = unit(sub(spline(f, t+.001), spline(f, t-.001)))
                n = mul(unit(cross(tangent, (0, 0, 1))), -1)
                for a in (-.83, 0, .83):
                    dir = add(mul(n, sin(a)), (0, 0, cos(a)))
                    tile(bones, add(p, mul(dir, r)), dir, tangent, .20, r*1.12, r*.28, 2)
            if i:
                x, y, z = f[0]
                branch(bones, [f[0], (x+.133, y-.23, z), (x+.222, y-.37, z)], [.052, .025, .003], 5)
        x, y, z = tilt(wrist)
        horns(bones, [(x, y, z), (x-.28, y+.3, z), (x-.23, y+.62, z)], .158)
        for a, b in zip(fingers, fingers[1:]):
            rows = []
            for i in range(30):
                u = i/30
                row = []
                for k in range(21):
                    v = k/20
                    x, y, z = mix(spline(a, u*3), spline(b, u*3), v)
                    row.append((x, y+.42*sin(pi*v)*(1-u)**4,
                           z+side*(1-u)*sin(v*pi)*(.58+.031*sin(v*61+u*3)+.019*sin(v*92-u*4))))
                rows.append(row)
            silk.grid(rows)
            # A worn, raised hem follows the scalloped edge.
            bones.join(tube(rows[0], .019, 7), slot=5)
        for k in range(1, 10):
            p = spline(fingers[3], 2.93-.199*k)
            x, y, z = p
            h = .243-.014*k
            branch(bones, [(x, y, z), (x+.089, y+.56*h, z), (x+.184, y+h, z)], [.084, .051, .003], 2, 8)
        s.mesh("Folded wing "+str(side), bones, HIDE)
        # Veins run continuously from the knuckle to each scalloped end.
        silk.corner_uvs = lambda: (v for face in silk.faces for idx in face
                                   for v in ((idx%21)/20, ((idx//21)%30)/29))
        s.mesh("Flight membrane "+str(side), silk, "Leather")


BINDINGS = ["Oak", "Gold leaf", "Paper", "Claret", "Morocco", "Sage", "Printed", "Bark", "Garnet"]


def stacks(s):
    """A round room with two floors of book stacks and a tracery window."""
    rng = Random(937)
    deck = Mesh()
    for k in range(52):
        z = -7+.32*k
        for j in range(5):
            deck.join(box(4.2, .099, .315), (-9+4.21*j+(k%3)*1.2, -.1, z), slot=rng.choice([0, 1, 2]))
    for r in [4.6, 4.68, 4.94, 5.15, 5.24, 6.1, 6.14]:
        deck.join(torus(r, .014, 146, 6), slot=3)
    for i in range(120):
        a = i*3
        deck.join(box(.044, .003, .4 if i%5 == 0 else .16), rotate((0, 0, 4.9), (0, a, 0)), (0, a, 0), slot=3)
    s.mesh("Compass rose", deck, ["Oak", "Walnut", "Bark", "Gold leaf"])
    for k in range(-4, 5):
        turn = (0, k*24-8, 0)
        mount = rotate((0, 0, -8.0), turn)
        if k == 1:
            glass = Mesh()
            glass.join(box(3.48, 10, .18), (0, 0, -.4), slot=2)
            for x in [-1.34, -.67, 0, .67, 1.34]:
                glass.join(box(.05, 9, .1), (x, 0, 0))
                for y in [2.7, 4.8, 7.65]:
                    glass.join(arch(.57, 1.9, .065, .09, 10, .62), (x, y, 0), slot=1)
            for y in [2.6, 4.77, 7.65]:
                glass.join(box(3.6, .068, .19), (0, y, .04))
            for i in range(9):
                a = tau*i/9
                glass.join(torus(.27 if i else .96, .046, 32, 7),
                           (0 if not i else .661*cos(a), 6.57 if not i else 6.57+.661*sin(a), .16), (90, 0, 0))
            for j in range(12):
                a = tau*j/12
                glass.join(torus(.296, .024, 16, 5), (.96*cos(a), 6.57+.96*sin(a), .23), (90, 0, 0), slot=1)
            s.mesh("Window of frost", glass, ["Oak", "Gold leaf", "Twilight"], mount, turn)
            continue
        m = Mesh()
        m.join(box(3.4, 10, .31), (0, 0, -.32))
        for x in (-1.53, 1.53):
            m.join(box(.114, 9, .315), (x, 0, .624))
            m.join(cylinder(.031, 9, 8), (x, 0, .791), slot=1)
            for yy in (.58, 2.82, 3.2, 4.61, 5.01, 7.28):
                m.join(cylinder(.135, .115, 12, top=.17), (x, yy, .704), slot=1)
                m.join(cylinder(.172, .17, 12, top=.124), (x, yy+.11, .704))
        for floor_index in range(2):
            y = floor_index*4.64
            m.join(arch(3.01, 4.43, .151, .53, 20, .06), (0, y, .36))
            m.join(arch(2.96, 4.38, .043, .09, 20, .06), (0, y, .66), slot=1)
            m.join(box(3.47, .32, .81), (0, y-.1, .16))
            m.join(box(3.47, .048, .81), (0, y+.14, .19), slot=1)
            for j in range(10):
                level = y+.27+j*.421
                m.join(box(3.37, .043, .51), (0, level-.044, .1))
                x = -1.49
                while x < 1.45:
                    w = rng.uniform(.07, .17)
                    depth = rng.uniform(.19, .28)
                    h = rng.uniform(.25, .367)
                    at = x+w*.5
                    col = rng.choice([0, 3, 3, 4, 4, 5, 6, 7, 8])
                    m.join(box(w-.007, h, depth), (at, level, .18), slot=col)
                    for f in (.12, .78):
                        m.join(box(w*.91, .012, .014), (at, level+f*h, .18+depth*.5), slot=1)
                    if rng.random() < .4:
                        m.join(box(w*.78, .045, .011), (at, level+h*.56, .18+depth*.5), slot=2)
                    x += w
        s.mesh("Book stacks "+str(k+5), m, BINDINGS, mount, turn)
    # Lamps in the reading galleries.
    m = Mesh()
    for k in range(-3, 5):
        rot = (0, k*24-20, 0)
        for y in (2.93, 6.52):
            a = rotate((0, y, -7.12), rot)
            for dy, r, h, top, mat in [(-.46, .048, .29, .169, 1), (-.18, .188, .33, .188, 2),
                                       (.15, .223, .18, .039, 1), (.33, .044, .16, .003, 1)]:
                m.join(cylinder(r, h, 9, top=top), add(a, (0, dy, 0)), slot=mat)
            for j in range(6):
                m.join(cylinder(.015, .39, 6), add(a, (.189*sin(j*tau/6), -.2, .189*cos(j*tau/6))), slot=1)
            m.join(tube([a, add(a, rotate((0, -.35, -.69), rot))], .052, 8))
    s.mesh("Gallery lanterns", m, ["Oak", "Gold leaf", "Hearth"])


def folios(s):
    rng = Random(371)
    # Hand-bound volumes. The covers project a little past the endpapers.
    for i, (x, z, count) in enumerate([(-4, 3.17, 6), (-3.38, 3.52, 3), (-2.46, 4, 1),
            (3.8, 3.18, 4), (4.55, 2.99, 8), (2.34, 3.75, 2), (.78, 1.83, 3)]):
        m = Mesh()
        y = 0
        for j in range(count):
            rot = (0, rng.uniform(-29, 29), 0)
            w = rng.uniform(.49, .83)
            d = w*.72
            h = rng.uniform(.076, .156)
            slot = rng.choice([0, 3, 4, 5, 7, 8])
            m.join(box(w-.045, h, d-.04, .006, 1), (0, y+.018, 0), rot, slot=2)
            for dy in [0, h+.015]:
                m.join(box(w, .018, d, .006, 1), (0, y+dy, 0), rot, slot=slot)
            m.join(box(w, h+.036, .056, .016, 1), rotate((0, y, d*.47), rot), rot, slot=slot)
            for dx in [-.37, -.32, .27, .32]:
                m.join(box(.014, h+.038, .07), rotate((dx*w, y, d*.47), rot), rot, slot=1)
            y += h+.034
        s.mesh("Folio pile "+str(i+1), m, BINDINGS, (x, 0, z))


def point_light(s, name, pos, color, power, reach=4.5):
    s.tool("object_add_light", name=name, kind="point", position=list(pos), color=color,
           intensity=power, range=reach, castsShadows=True)


def candles(s):
    rng = Random(76)
    for i, (x, z, rise, count) in enumerate([(.634, 2.469, .74, 2), (-2.847, 3.154, .47, 3),
                  (3.36, 3.46, .35, 2), (5.702, 1.57, 1.46, 2), (-1.79, 3.66, .22, 1), (3.04, 1.13, 1.881, 3)]):
        m = Mesh()
        for j in range(count):
            xx = 0 if j == 0 else .226*cos(tau*j/count)
            zz = 0 if j == 0 else .226*sin(tau*j/count)
            height = rise if not j else rise*rng.uniform(.51, .84)
            m.join(cylinder(.107, .033, 20, top=.118), (xx, 0, zz))
            m.join(cylinder(.092, height*.51, 18, top=.042), (xx, .03, zz))
            m.join(cylinder(.046, .12, 18, top=.096), (xx, height*.51, zz))
            m.join(cylinder(.061, height*.49, 18), (xx, height*.51, zz), slot=1)
            for a in [0, .7, 2.7, 4.53]:
                oval(m, (xx+.06*sin(a), height-.06, zz+.06*cos(a)), (.013, .069, .012), 1, n=8)
            branch(m, [(xx, height, zz), (xx, height+.059, zz), (xx+.015, height+.103, zz),
                      (xx-.017, height+.179, zz)], [.009, .042, .029, .003], 2)
        s.mesh("Candlelight "+str(i+1), m, ["Gold leaf", "Wax", "Flame"], (x, 0, z))
        point_light(s, "Warm glow "+str(i+1), (x, rise+.25, z), [1, .385, .087], 2.33*count)


def reader(s):
    """Paprika velvet cloak over linen. Face inclines towards a brightly lit page."""
    person = Mesh()
    materials = ["Velvet", "Paper", "Bark", "Skin", "Obsidian", "Gold leaf", "Garnet", "Hair", "Ink"]
    oval(person, (.03, .36, .02), (.32, .39, .32), 6)
    branch(person, [(.05, .33, 0), (.04, .69, 0), (-.033, 1.056, -.021)], [.27, .238, .25], 0)
    # Skirt gathered underneath bent knees.
    for sign in [-1, 1]:
        branch(person, [(.05, .34, .142*sign), (-.57, .421, .209*sign), (-.77, .167, .272*sign)],
               [.175, .178, .101], 0)
        oval(person, (-.91, .124, .27*sign), (.25, .115, .119), 2, (0, 0, -16))
    # Folds spill over the floor in a long curved train.
    rows = []
    for k in range(17):
        t = k/16
        row = []
        for j in range(35):
            a = (j/34-.5)*3.61
            r = .244+.221*t+.297*t**6+.053*sin(a*13+t*2)*(.29+t)
            row.append((.036+r*cos(a), 1.212*(1-t)**1.37+.009, 1.012*r*sin(a)))
        rows.append(row)
    for j in range(2):
        dz = .124*(-1 if j else 1)
        branch(person, [(.032, 1.221, dz), (.17, 1.218, dz), (.312, 1.117, dz),
                         (.43, 1.013, dz)], [.043, .066, .074, .041], 0)
    person.grid(rows, slot=0)
    person.join(tube([row[-1] for row in rows], .019, 7), slot=5)
    person.join(tube(rows[-1], .017, 7), slot=5)
    oval(person, (-.035, 1.1, 0), (.118, .24, .123), 3)
    oval(person, (-.116, 1.383, 0), (.199, .246, .188), 3, (0, 0, 23), 24)
    oval(person, (-.284, 1.318, .018), (.055, .041, .043), 3)
    oval(person, (-.147, 1.236, .01), (.132, .104, .127), 3)
    oval(person, (-.043, 1.466, 0), (.236, .217, .218), 7, n=24)
    oval(person, (.146, 1.564, 0), (.154, .152, .136), 7, n=22)
    for i in range(8):
        z = .017*i
        branch(person, [(-.23+.02*i, 1.574, z), (-.062, 1.612-z, z+.101), (.126, 1.55, z+.069),
                 (.167, 1.33, z+.046), (.079, 1.124, z+.09)], [.012, .026, .028, .033, .012], 7)
    branch(person, [(-.286, 1.375, .094), (-.247, 1.363, .138), (-.22, 1.38, .152)],
           [.004, .012, .004], 4)
    oval(person, (-.043, 1.374, .183), (.038, .074, .029), 3)
    oval(person, (-.043, 1.305, .205), (.018, .03, .018), 5)
    # Rest the book against both palms. The four fingers support the covers
    # underneath and the thumbs wrap around the outer edge.
    book = (-.665, .657, 0)
    tilt = (0, 0, -27)
    def surface(x, z, side, lift):
        p = rotate((x, lift, (z-.162)*side), (-23*side, 0, 0))
        return add(book, rotate(add(p, (0, .064, .162*side)), tilt))
    for sign in [-1, 1]:
        elbow = (-.196, .726, sign*.347)
        hand = surface(.064, .293, sign, -.033)
        branch(person, [(-.043, 1.011, sign*.216), elbow, hand], [.137, .105, .063], 6)
        # Contrast cuffs and narrow stitched piping at the seam.
        for t in (.72, .79, .81):
            person.join(tube([mix(elbow, hand, t), mix(elbow, hand, t+.022)],
                        .108-.042*t, 13), slot=5)
        oval(person, hand, (.091, .05, .053), 3, (0, 0, -25))
        for i in range(4):
            x = .028-i*.031
            branch(person, [hand, surface(x, .257, sign, -.026), surface(x-.013, .192, sign, -.013)],
                   [.024, .013, .009], 3, 8, 6)
        branch(person, [hand, surface(.103, .35, sign, .025), surface(.078, .311, sign, .082),
                surface(.033, .281, sign, .071)], [.031, .021, .021, .013], 3, 10, 7)
    # Fine locks combed off the face.
    for j in range(34):
        k = j/33
        branch(person, [(-.236+.003*j, 1.534, .107), (-.127+.07*k, 1.486+.124*k, .19-.083*k),
                (.076, 1.428+.17*k, .183-.117*k),
                (.167, 1.491+.108*k, .015)], [.014, .017, .019, .01], 7 if j%7 else 1)
    branch(person, [(-.294, 1.423, .094), (-.247, 1.448, .153),
                   (-.189, 1.427, .173)], [.003, .013, .004], 7)
    person.join(torus(.066, .007, 24, 6), (-.238, 1.376, .147), (86, -34, 25), slot=5)
    person.join(tube([(-.176, 1.375, .193), (-.059, 1.399, .217)], .009, 7), slot=5)
    # Velvet collar follows the line of the shoulders, with a bronze moon pin.
    branch(person, [(-.039, .964, 0), (-.041, 1.04, 0), (-.043, 1.135, 0)], [.271, .249, .145], 0)
    for j in range(3):
        oval(person, (-.042, 1.108-.031*j, 0), (.207+.019*j, .05, .212+.023*j), 6)
    oval(person, (-.244, 1.014, .137), (.031, .047, .033), 5)
    branch(person, [(-.293, 1.256, .042), (-.277, 1.251, .071), (-.249, 1.259, .099)],
           [.003, .007, .001], 6, 7, 5)
    # Tightly braided hair loop, pinned with a gold wire.
    for j in range(13):
        a = j*tau/13
        points = [(.149+.156*cos(t), 1.557+.147*sin(t), .053+.043*sin(t+a))
                for t in [a-.54, a-.26, a, a+.26, a+.54]]
        branch(person, points, [.012, .024, .038, .031, .01], 7 if j != 9 else 5)
    person.join(tube([(.15, 1.51, -.154), (.12, 1.596, .171)], .011, 7), slot=5)
    oval(person, (.12, 1.597, .181), (.025, .025, .026), 5)
    def nod(x, y, z):
        shift = (0, 1.149, 0)
        return add(shift, rotate(sub((x, y, z), shift), (0, 0, 12*clamp((y-1.15)/.13))))
    person.bend(nod)
    base = (1.98, 0, 2.02)
    scale = 1.08
    s.mesh("The archivist", person, materials, base, scale=scale)
    pages = Mesh()
    for sign in [-1, 1]:
        half = Mesh()
        half.join(box(.46, .022, .347), slot=0)
        half.join(box(.423, .042, .314), (0, .022, 0), slot=1)
        for k in range(12):
            half.join(box(.01, .002, .213), (-.179+.031*k, .064, 0), slot=2)
        pages.join(half, (0, .064, .162*sign), (sign*-23, 0, 0))
    pages.join(tube([(-.234, .064, 0), (.234, .064, 0)], .022, 8), slot=0)
    s.mesh("Book of stars", pages, ["Bark", "Paper", "Ink"], add(base, mul(book, scale)), tilt, scale)
    point_light(s, "Reflected light", (1.296, 1.194, 2.146), [1, .61, .253], 1.57, 2.58)


def textures(s):
    """Use procedural grain for small skin pores, aged brass, timber and the wing membrane."""
    rng = Random(239)
    def texture(name, materials, channel, size, color):
        path = s._temp/(name+".png")
        def row(y):
            values = [color(x, y) for x in range(size)]
            return bytes(int(255*clamp(c)) for rgb in values for c in rgb)
        png(path, size, size, [row(y) for y in range(size)])
        s.tool("image_add", name=name, path=str(path))
        s.tool("build_steps", label=name, steps=[
              {"op":"material.texture", "materialID":mat, "channel":channel,
               "imageID":name, "settings":{"wrap":"mirroredRepeat"}} for mat in materials])

    def grain(x, y):
        vein = sin(.065*x+.037*y+sin(.18*x)+.92*sin(.17*y+.24*x))
        w = .858+.047*vein+.046*sin(.42*x+.36*y+vein)+rng.uniform(-.082, .082)
        return w, w, w
    def pores(x, y):
        a = .14*sin(.087*x+.17*y)+rng.uniform(-.33, .33)
        b = .09*sin(.096*y+.24*x)+rng.uniform(-.28, .28)
        return .5+.39*a, .5+.39*b, .98
    def timber(x, y):
        p = y+.29*sin(.08*x+.041*y)+.51*cos(x*.04+.41*y)
        w = .756 + .108*sin(p*2.56) + .056*cos(p*5.1) + rng.uniform(-.08, .08)
        return w, w, w
    surface = HIDE[:4]+["Amber", "Bronze", "Gold leaf"]
    texture("Flecked scales", surface, "baseColor", 191, grain)
    texture("Fine grain", surface, "normal", 191, pores)
    texture("Trefoil walnut", ["Oak", "Walnut", "Bark"], "baseColor", 255, timber)
    vein, _, _ = vein_picture(192)
    s.material("Leather", (.67, .5, .53), .584)
    texture("Veins", ["Leather"], "baseColor", 192,
            lambda x, y: tuple(c**.45 for c in vein(x, y)))


def build(s):
    s.width, s.height = 1600, 1000
    paints = [
        ("Bottle glass", (.01, .048, .05), .56, .06), ("Peacock", (.017, .139, .115), .43, .27),
        ("Patina", (.056, .223, .181), .44, .21), ("Speckled", (.053, .13, .119), .46, .26),
        ("Obsidian", (.004, .003, .002), .54, .01), ("Amber", (.512, .261, .101), .392, .182),
        ("Bronze", (.698, .417, .119), .28, .85), ("Ivory", (.885, .656, .348), .34, .03),
        ("Garnet", (.212, .021, .016), .55, .02), ("Oak", (.094, .038, .018), .35, .03),
        ("Walnut", (.155, .063, .027), .43, .03), ("Gold leaf", (.81, .426, .128), .28, .77),
        ("Paper", (.733, .568, .312), .72, 0), ("Claret", (.239, .041, .022), .62, .03),
        ("Morocco", (.093, .105, .163), .52, .01), ("Sage", (.096, .17, .104), .51, .05),
        ("Printed", (.336, .201, .092), .54, .02), ("Bark", (.124, .048, .023), .43, .03),
        ("Velvet", (.423, .021, .013), .7, .012), ("Hair", (.432, .394, .323), .34, .04),
        ("Skin", (.477, .207, .101), .68, 0), ("Wax", (.768, .551, .326), .55, .06),
        ("Ink", (.087, .029, .02), .74, 0)]
    for name, col, r, m in paints:
        s.material(name, col, r, m)
    for name, col in [("Twilight", [.213, .667, 1.51]), ("Hearth", [2.74, 1.11, .244]), ("Flame", [24, 9, 1.56])]:
        s.material(name, (.91, .68, .34), .326, emissive=col)
    textures(s)
    head(s)
    trunk(s)
    wings(s)
    reader(s)
    candles(s)
    folios(s)
    stacks(s)
    motes = Mesh()
    rng = Random(46)
    for _ in range(232):
        x, y, z = rng.uniform(-6, 6), rng.uniform(.3, 6.5), rng.uniform(-3, 2.6)
        if 0 < x < 1.5 and y < 2: continue
        motes.join(sphere(.003+rng.random()**3*.014, 6, 4), (x, y, z))
    s.mesh("Dust motes", motes, "Hearth")
    s.tool("environment_set", preset="studio", ambientIntensity=.052, exposureStops=-.69)
    for name, p, target, size, col, power in [
        ("Moonlit roof", [-2, 7, -2], [-2, 1, 1], 3.1, [.203, .531, 1], 15),
        ("Blue hour", [-6, 4, 2], [-1, 1, 1], 2.7, [.22, .539, 1], 8.4),
        ("Mirror in firelight", [-1.21, 2.49, 4.82], [-2.24, 1.13, 2.91], 1.52, [1, .587, .297], 4.63),
        ("Frosted skylight", [-3.48, 6.87, .31], [-3.71, .76, 1.99], 1.83, [.18, .528, 1], 11.83),
        ("Reading light", [2, 4.3, 3.6], [-1, 1, 1.4], 2.4, [1, .53, .223], 4.6),
        ("Balcony", [6.2, 5, .3], [4, 4, -6], 2.36, [1, .459, .171], 4)]:
        s.tool("add_area_light", name=name, position=p, target=target, width=size, height=size,
               color=col, intensity=power, castsShadows=True)
    s.tool("object_add_camera", name="An old tale", position=[.21, 4.83, 14.7],
           target=[.0, 2.09, .29], focalLengthMM=38, setActive=True)
    s.tool("camera_edit", action="set", camera="An old tale", blur=True, fStop=1.83, focusDistance=12.56)
    s.tool("object_add_camera", name="One more chapter", position=[-2.56, 2.59, 10.48],
           target=[.371, 1.447, 2.29], focalLengthMM=45, setActive=False)
    s.tool("camera_edit", action="set", camera="One more chapter", blur=True, fStop=1.48, focusDistance=9.87)
    s.tool("object_add_camera", name="The song of dawn", position=[2.36, 2.43, 12.00],
           target=[-.21, 1.63, 2.04], focalLengthMM=40, setActive=False)
    s.tool("camera_edit", action="set", camera="The song of dawn", blur=True, fStop=1.71, focusDistance=9.84)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", bloomEnabled=True,
           bloomIntensity=.34, bloomThreshold=1.13, vignetteIntensity=.29, filmGrain=.02)
