"""The Glasshouse. A forgotten winter garden along an ornamental canal."""
from math import cos, pi, sin, tau
from random import Random

from kit import Mesh, add, arch, box, bush, cylinder, grass, heightfield, lathe, mul, mix, sub
from kit import palm, paving, sphere, torus, tree, tube
from scenes.parts_studio import camera, icosphere


def roof_point(a):
    return 5.5 * cos(a), 3.15 + 5.5 * sin(a)


def arcade(s, r):
    # Paired hoops with circular tracery and gilded spandrels.
    rib = Mesh()
    for radius in (5.34, 4.86):
        rib.join(arch(radius*2, 3.15 + radius, .09, .14))
    for i in range(31):
        angle = pi * (i+.5) / 31
        rib.join(torus(.195, .021, 16, 5), (5.145*cos(angle), 3.15+5.145*sin(angle), 0), (90, 0, 0), slot=1)
    for sign in (-1, 1):
        rib.join(cylinder(.24, 3.3, 10, top=.16), (sign * 5.12, 0, 0))
        for y in (.34, 2.89, 3.08, 3.24):
            rib.join(cylinder(.32, .083, 10), (sign * 5.12, y, 0), slot=1)
    for j in range(9):
        at = (0, 0, -13+j*3)
        if j:
            s.instance("Hoop 1", f"Hoop {j+1}", at)
        else:
            s.mesh("Hoop 1", rib, ["Verdigris", "Old brass"], at)
    lattice, panes = Mesh(), Mesh()
    for i in range(21):
        x, y = roof_point(pi*i/20)
        lattice.join(box(.047, .055, 24), (x, y, -1))
        if i == 20:
            break
        u, v = roof_point(pi*(i+1)/20)
        for j in range(16):
            z = -13 + 1.5*j
            lattice.join(tube([(x, y, z), (u, v, z)], .022, 5))
            if r.random() < .21:
                continue
            corners = [(x, y, z), (x, y, z+1.5), (u, v, z+1.5), (u, v, z)]
            panes.face([panes.point(p) for p in corners[:3 if r.random() < .14 else 4]])
    for side in (-5.5, 5.5):
        for j in range(33):
            lattice.join(box(.036, 3.18, .036), (side, 0, -13 + .75*j))
        for y in (1, 2):
            lattice.join(box(.054, .054, 24), (side, y, -1))
    s.mesh("Purlins and mullions", lattice, "Verdigris")
    s.mesh("Hail damage", panes, "Weathered glass")
    rose = Mesh()
    for i in range(25):
        x, y = roof_point(pi*i/24)
        rose.join(tube([(0, 3.15, 0), (x, y, 0)], .033, 6))
        rose.join(box(.052, 3.15, .056), (x, 0, 0))
    for radius in (.49, 1.84, 2.06, 4.08):
        rose.join(torus(radius, .053, 72, 6), (0, 3.15, 0), (90, 0, 0), slot=1)
    rose.join(arch(2.15, 3.28, .15, .18), (0, 0, .16))
    s.mesh("Sunburst fanlight", rose, ["Verdigris", "Old brass"], (0, 0, -13))


def fountain(s):
    stone = lathe([(0, 0), (1.05, 0), (1.05, .26), (.94, .32), (.94, .39), (.76, .44),
                   (.72, .6), (.42, .84), (.33, 1.3), (.44, 1.38), (.83, 1.47), (1.18, 1.75),
                   (1.2, 1.82), (1.25, 1.86), (1.26, 1.95), (1.12, 1.95), (.74, 1.7), (0, 1.7)], 64)
    stone.join(lathe([(0, 1.65), (.44, 1.65), (.25, 2.04), (.18, 2.38), (.23, 2.56),
                      (.5, 2.64), (.71, 2.86), (.74, 2.97), (.65, 2.97), (.6, 2.89), (0, 2.75)], 48))
    stone.join(cylinder(.18, .62, 18, top=.062), (0, 2.75, 0), slot=1)
    stone.join(sphere(.18, 20, 14), (0, 3.4, 0), slot=1)
    for y, r0, width in [(.31, .96, .028), (.45, .71, .022), (.83, .46, .027),
                         (1.32, .368, .035), (1.83, 1.19, .026), (2.57, .25, .02), (2.91, .73, .021)]:
        stone.join(torus(r0, width, 52, 6), (0, y, 0), slot=1)
    for i in range(24):
        a = i*tau/24
        stone.join(tube([(x*cos(a), y, x*sin(a)) for x, y in ((.22, 2.56), (.51, 2.63), (.728, 2.88))],
                        [.017, .041, .012], 6))
        stone.join(tube([(x*cos(a), y, x*sin(a)) for x, y in ((.42, 1.33), (.84, 1.47), (1.2, 1.8))],
                        [.025, .068, .023], 6))
    s.mesh("Silent cascade", stone, ["Alabaster", "Old brass"], (0, -.04, -2.4))
    s.mesh("Waterline", heightfield(3.4, 22, lambda x, z: .0035*sin(15*z+sin(4*x))*cos(9*x), 36, 180),
           "Still pond", (0, -.05, -1))
    s.mesh("Soil", box(14, .18, 26), "Peat", (0, -.31, -1))
    for i, side in enumerate((-1, 1)):
        s.mesh(f"Mossy flags {i+1}", paving(3.96, 24, stone=.68, seed=i+35),
               ["Slate", "Marl", "Peat"], (side * 3.65, 0, -1))
        curb = Mesh()
        for j in range(24):
            curb.join(box(.23, .32, .987, .025, 1), (0, -.21, j-12))
        s.mesh(f"Canal lip {i+1}", curb, "Alabaster", (side*1.7, 0, -.5))


def laurel(size, seed):
    # Keep the creased midrib and pointed tip as the branches bend.
    source = bush(size, seed=seed, leaves=155, leaf=size*.26)
    result = Mesh()
    for face, tone in zip(source.faces, source.slots):
        points = [source.points[i] for i in face]
        if not tone:
            result.face([result.point(p) for p in points])
            continue
        base, left, tip, right = points
        half = mul(sub(left, right), .35)
        rows = []
        for j in range(1, 5):
            f = j/5
            ridge = add(mix(base, tip, f), (0, .029*size*sin(pi*f), 0))
            delta = mul(half, sin(pi * f)**.77)
            edge = add(ridge, (0, -.018*size*sin(pi*f), 0))
            rows.append([sub(edge, delta), ridge, add(edge, delta)])
        ids = result.grid(rows, slot=tone)
        for i in range(2):
            result.face((result.point(base), ids[0][i+1], ids[0][i]), tone)
            result.face((result.point(tip), ids[-1][i], ids[-1][i+1]), tone)
    return result


def leaves(s, r):
    vines = Mesh()
    for i in range(70):
        angle = r.choice((.18, 2.63, 2.86, .61)) + r.uniform(-.15, .15)
        x, y = roof_point(angle)
        z = 3*r.randrange(8)-13
        length = r.uniform(.8, min(y, 4.4))
        line = [(x + .11*sin(j*.67+i), y - j*length/30, z + .13*sin(i+j*.5)) for j in range(31)]
        vines.join(tube(line, .014, 4))
        for j, p in enumerate(line):
            a = j * 2.4 + i
            offset = (cos(a), -.66, sin(a))
            side = (-sin(a), .4, cos(a))
            tip = add(p, mul(offset, r.uniform(.18, .34)))
            mid = add(p, mul(offset, .09))
            tone = r.choice((1, 2))
            shape = [(.04, 0), (-.07, .022), (.11, .052), (.47, .044), (1, 0),
                     (.47, -.044), (.11, -.052), (-.07, -.022)]
            points = [add(add(mix(p, tip, u), mul(side, w)), (0, -.012*sin(u*pi), 0)) for u, w in shape]
            center = vines.point(add(mid, (0, .011, 0)))
            ring = [vines.point(q) for q in points]
            for l, n in zip(ring, ring[1:] + ring[:1]):
                vines.face([center, l, n], tone)
    s.mesh("Climbing fig", vines, ["Peat", "Fern", "Lime"])
    for i, side in enumerate((-1, 1)):
        tangle = Mesh()
        for j in range(27):
            size = r.uniform(.42, 1.05)
            tangle.join(laurel(size, seed=i*50+j), (side*r.uniform(2.1, 4.9), 0, r.uniform(-12, 9)))
        s.mesh(f"Laurel bed {i+1}", tangle, ["Peat", "Fern", "Lime"])
        s.mesh(f"Sedge {i+1}", grass(1.5, 22, 1450, .32, 25+i), ["Lime", "Fern"], (side*2.27, 0, -1))
    pads, scatter = Mesh(), Mesh()
    for j in range(58):
        z = r.uniform(-9, 9)
        x = r.choice((-1, 1))*r.uniform(.64, 1.46)
        if 3 < z < 6 and x < 0:
            continue
        pads.join(cylinder(r.uniform(.072, .21), .012, 15), (x, -.049+r.uniform(-.004, .005), z),
                  (0, 0, r.uniform(-2, 2)), slot=j%2)
        if j % 5 == 0:
            for k in range(8):
                a = k*tau/8
                pads.join(sphere(.036, 7, 4), (x+.044*sin(a), .004, z+.044*cos(a)), (40, 45*k, 0), (1, 2.1, .48), slot=2)
    s.mesh("Water lilies", pads, ["Fern", "Lime", "Petal"])
    for i in range(134):
        x, z = r.uniform(-2.9, 1.5), r.uniform(-5.1, 6)
        y = -.032 if abs(x) < 1.57 else .119 if abs(x)<1.82 else .013
        scatter.join(sphere(.036, 6, 3), (x, y, z), (0, r.uniform(0, 180), 0), (1, .18, 2), slot=i%2)
    s.mesh("Fallen petals", scatter, ["Carmine", "Rose"])


def wisteria(s):
    """The east beds broke free of their original wire supports."""
    r = Random(203)
    wood, blooms = Mesh(), Mesh()

    def sprig(p, a, length):
        reach = (cos(a)*length, -.42*length, sin(a)*length)
        side = (-.28*reach[2], .05*length, .28*reach[0])
        middle = add(p, mul(reach, .47))
        end = add(p, reach)
        q = add(middle, (0, .16*length, 0))
        tone = r.choice((1, 1, 2))
        for direction in (1, -1):
            edge = add(middle, mul(side, direction))
            row = [p, mix(add(edge, (0, .013, 0)), p, .31), edge, mix(edge, end, .52), end]
            for a, b in zip(row, row[1:]):
                wood.face([wood.point(v) for v in (a, b, q)], tone, True)

    for z, sign, reach in ((2, 1, 1.12), (-1, -1, .53), (5, -1, .75), (-4, 1, .8)):
        for j in range(3):
            path = []
            for i in range(35):
                a = i*.39 + 2.1*j
                path.append((sign*5.11+.33*cos(a), 3.15*i/34, z+.32*sin(a)))
            for i in range(1, 56):
                a = i*reach/55
                path.append((sign * 5.21*cos(a)+.12*sin(17*a+j), 3.15+5.08*sin(a), z+.23*cos(19*a+2.1*j)))
            wood.join(tube(path, [.065-.00062*i for i in range(len(path))], 6))
            for i, p in enumerate(path):
                sprig(p, 2.4*i, r.uniform(.19, .37))
                if i < 39 or r.random() < .77:
                    continue
                drop = r.uniform(.31, 1.55)
                stem = [add(p, (.08*sin(k*.49+i), -drop*k/20, .082*cos(k*.35+j))) for k in range(21)]
                wood.join(tube(stem, .009, 4))
                flowering = sign == 1 and r.random() < .49
                for k, pt in enumerate(stem):
                    if flowering:
                        a = 2.4*k
                        size = .11-.004*k
                        point = add(pt, (.65*size*cos(a), 0, .65*size*sin(a)))
                        blooms.join(icosphere(size*.68, 0), point, (14, 61*k, 8), (1, 1.28, .89), slot=r.randrange(2))
                    else:
                        sprig(pt, 2.41*k, r.uniform(.14, .25)*(1-.022*k))
    s.mesh("Escaped vines", wood, ["Peat", "Fern", "Lime"])
    s.mesh("Last wisteria", blooms, ["Lilac", "Petal"])

    mantle = Mesh()
    for i in range(14):
        a = r.uniform(1.82, 2.58)
        length = r.uniform(.19, .95)*(.8 + .31*cos(11*a))
        root = (1.29*cos(a), 1.93, 1.29*sin(a)-2.4)
        path = [add(root, (.044*sin(k*.6+i), -length*k/14, .035*cos(k*.4))) for k in range(15)]
        mantle.join(tube([add(root, (-.14*cos(a), 0, -.14*sin(a))), *path], .012, 5))
        for k, p in enumerate(path):
            radius = r.uniform(.052, .11)*(1-k/25)
            mantle.join(sphere(radius, 6, 4), p, (18, 14*k, 42*(-1)**k), (.78, 1, .26), slot=r.choice((1, 2)))
    s.mesh("Lysimachia on the lip", mantle, ["Peat", "Fern", "Lime"])


def old_maple(s):
    """Fold five pointed lobes on each twig, with a paler autumn canopy."""
    source = tree(6.25, 33, leaves=11000, leaf=.156, spread=.44, lean=.05)
    trunk = Mesh()
    crowns = [Mesh() for _ in range(4)]
    r = Random(1934)
    for i, (face, slot) in enumerate(zip(source.faces, source.slots)):
        p = [source.points[k] for k in face]
        if slot == 0:
            trunk.face([trunk.point(q) for q in p], smooth=True)
            continue
        leaf = crowns[i%4]
        stem, left, tip, right = p
        length = sub(tip, stem)
        width = mul(sub(right, left), .74)
        center = add(stem, mul(length, .32))
        root = leaf.point(center)
        ring = []
        for u, v in ((0, 0), (-.72, .23), (-.42, .36), (-.97, .71), (-.32, .57), (0, 1.15),
                     (.31, .58), (.96, .71), (.4, .38), (.7, .2)):
            q = add(add(stem, mul(length, v)), mul(width, u))
            ring.append(leaf.point(add(q, (0, -.018*u*u, 0))))
        tone = slot-1 if r.random() < .82 else 2
        for a, b in zip(ring, ring[1:] + ring[:1]):
            leaf.face((root, a, b), tone, True)
    at = (-3.86, 0, .22)
    s.mesh("Blood maple", trunk, "Peat", at)
    for i, layer in enumerate(crowns):
        s.mesh(f"Acer palmatum {i+1}", layer, ["Rose", "Carmine", "Ember"], at)


def understorey(s):
    """Near the water, the last lilies and fine, dew-laden ferns."""
    r = Random(97)
    plants, dew = Mesh(), Mesh()
    bead = sphere(1, 7, 4)
    # Arch the rachis in the direction of the light. Leaflets flick upwards
    # and shorten near the tip. The tiny drops collect on the leaf edges.
    for x, z in [(1.95, 6.63), (-1.94, 5.86), (2.08, 4.76),
                 (-1.91, 2.18), (2.26, 2.25), (-1.94, -1.43)]:
        for i in range(14):
            az = i*2.4
            dx, dz = cos(az), sin(az)
            reach, height = r.uniform(.44, .85), r.uniform(.31, .83)
            def center(t):
                return (x + dx*reach*t**1.5, .07+height*sin(t*pi*.72), z + dz*reach*t**1.5)
            plants.join(tube([center(k/16) for k in range(17)], [.008*(1-k/17) for k in range(17)], 4), slot=2)
            for k in range(18):
                t = (k+5)/23
                p = center(t)
                for sign in (-1, 1):
                    tone = r.choice((0, 0, 1, 1, 1, 2))
                    reach_side = .153 * sin(pi*t)**.67 * r.uniform(.85, 1.1)
                    lift = r.uniform(.024, .064)
                    def leaf(u):
                        out = reach_side*u
                        lateral = out*sign
                        return add(p, (out*.6*dx-lateral*dz, lift*sin(u*pi*.82), out*.6*dz+lateral*dx))
                    half = mul((dx, .22, dz), .014*(1-.7*t))
                    points = [p, add(leaf(.41), half), add(leaf(.8), mul(half, .61)), leaf(1),
                              sub(leaf(.82), mul(half, .65)), sub(leaf(.4), half)]
                    plants.face([plants.point(v) for v in points], tone)
                    if z >= 4 and r.random() < .23:
                        dew.join(bead, leaf(r.uniform(.19, .96)), scale=r.uniform(.0022, .0072))
    s.mesh("Maidenhair ferns", plants, ["Bottle green", "Fern", "Celadon"])
    s.mesh("Dew on the fronds", dew, "Droplets")
    clumps = Mesh()
    for x, z, h in [(1.93, 6.65, .87), (-1.86, 5.86, .91), (2.06, 3.71, .8), (-2.06, 1.34, .83)]:
        for i in range(3):
            y = h*r.uniform(.7, 1.11)
            a = r.random()*tau
            origin = (x+.19*cos(a), .045, z+.25*sin(a))
            tip = add(origin, (.127*cos(a), y, .116*sin(a)))
            clumps.join(tube([origin, add(mix(origin, tip, .57), (.035, 0, -.042)), tip], [.012, .009, .007], 5))
            corolla = Mesh()
            rows = []
            for k in range(11):
                t = k/10
                radius = .009+.047*t**1.93
                ring = []
                for j in range(20):
                    angle = (j/19-.5)*(7.21-1.41*t) + .72*t
                    edge = t**2 * (.26+.72*cos(angle-.72)**3)
                    r0 = radius*(1+.18*sin(angle)+.083*cos(4*angle))
                    ring.append((r0*cos(angle)+.024*t**3, .127*t+.061*edge, r0*sin(angle)))
                rows.append(ring)
            corolla.grid(rows, slot=1)
            corolla.join(tube([(0, .061, 0), (.004, .147, 0)], [.009, .005], 8), slot=2)
            clumps.join(corolla, tip, (r.uniform(-22, 28), r.uniform(0, 360), r.uniform(-26, 26)))
    s.mesh("Calla lilies", clumps, ["Celadon", "Ivory", "Old brass"])


def monarchs(s):
    """Pairs of tapered, veined wings with a dark scalloped rim."""
    insect = Mesh()
    insect.join(sphere(.004, 8, 5), scale=(1, 5.9, 1))
    for side in (-1, 1):
        insect.join(tube([(0, .018, 0), (.006*side, .032, 0), (.012*side, .038, -.005)], .00074, 4))
        for outline in [[(.002, .006), (.019, .025), (.041, .037), (.067, .042), (.073, .04),
                        (.067, .022), (.062, .012), (.055, .002), (.042, -.012), (.015, -.009)],
                       [(.002, .004), (.038, .001), (.06, -.011), (.053, -.021), (.05, -.027),
                        (.041, -.03), (.036, -.034), (.025, -.032), (.016, -.027), (.01, -.018)]]:
            fore = outline[1][1] > 0
            def transform(x, y):
                return (x*side, y, (.47*x if fore else .28*x) + .002*y)
            center = transform(.022, .009 if fore else -.009)
            vertices = [transform(x, y) for x, y in outline]
            for j, (p, q) in enumerate(zip(vertices, vertices[1:] + vertices[:1])):
                inner_p, inner_q = mix(center, p, .79), mix(center, q, .79)
                insect.face([insect.point(v) for v in (p, q, inner_q, inner_p)])
                insect.face([insect.point(v) for v in (inner_p, inner_q, center)], 1 if j%4 else 2)
                insect.join(tube([p, center], .00059, 4))
                if j in range(2, 8):
                    insect.join(sphere(.00148, 5, 3), mix(center, mix(p, q, .45), .88), slot=3)
    for i, (point, rot, size) in enumerate([((1.33, 1.498, 6.27), (24, 34, -29), 1.24),
                                           ((.94, 1.67, 5.43), (11, -42, 17), .95),
                                           ((-1.48, 1.32, 3.92), (-12, 56, 15), .83)]):
        s.mesh(f"Monarch {i+1}", insect, ["Ink", "Tangerine", "Ember", "Petal"], point, rot, size)


def weep(s):
    """A few broken streams, ripples and moss where water wets the lip."""
    r = Random(9)
    moss, drops = Mesh(), Mesh()
    for j in range(18):
        a = r.uniform(.08, 3.07)
        x, z = 1.28*cos(a), -2.4+1.28*sin(a)
        for k in range(46):
            t = a+r.uniform(-.14, .14)
            scale = r.uniform(.017, .092)
            moss.join(icosphere(scale, 0), (1.25*cos(t), 1.91+r.uniform(-.111, .04), -2.4+1.25*sin(t)),
                      scale=(1, .74, 1), slot=k%2)
        if j%3 == 1:
            continue
        for k in range(1, 22):
            t = k/22
            f = .129*t
            point = (x+f*cos(a), 1.91-1.93*t*t, z+f*sin(a))
            drops.join(sphere(.012, 6, 4), point, (0, 0, 0), (.69, r.uniform(2, 6), .85))
        for k in range(3):
            drops.join(torus(.045+k*.055, .004, 24, 5), (x+.13*cos(a), -.048, z+.13*sin(a)))
    water = Mesh()
    for j in range(7):
        a = tau*j/7 + .29
        def stream(t):
            radius = .74 + .195*t
            return (radius*cos(a), 2.94-.985*t*t, -2.4+radius*sin(a))
        water.join(tube([stream(k/15) for k in range(16)], [.017-.009*k/15 for k in range(16)], 6))
        for k in range(10):
            stride = .039
            sample = add(stream(1), tuple(r.uniform(-stride, stride) for _ in range(3)))
            drops.join(sphere(.009, 6, 4), sample)
    s.mesh("Spill from the upper bowl", water, "Droplets")
    s.mesh("Travertine moss", moss, ["Lime", "Bottle green"])
    s.mesh("A last trickle", drops, "Droplets")


def compose(s):
    r = Random(32)
    s.material("Verdigris", (.026, .12, .105), .39, .58)
    s.material("Old brass", (.59, .32, .08), .26, .71)
    s.material("Weathered glass", (.73, .89, .95), .13, transmission=.93, ior=1.04, doubleSided=True)
    s.material("Alabaster", (.82, .69, .5), .41, surfacePattern="marble", patternScale=3.4)
    s.material("Still pond", (.015, .049, .038), .034, .56)
    s.material("Peat", (.059, .034, .025), .67)
    s.material("Slate", (.091, .14, .13), .28)
    s.material("Marl", (.26, .25, .19), .39)
    for name, color in [("Fern", (.017, .13, .059)), ("Lime", (.22, .4, .046)), ("Rose", (.95, .082, .085)),
                        ("Carmine", (.47, .009, .024)), ("Petal", (.96, .7, .56)), ("Blue oak", (.08, .23, .16))]:
        s.material(name, color, .52, doubleSided=True)
    s.material("Lilac", (.44, .18, .69), .52, emissive=[.051, .017, .083])
    s.material("Ember", (.99, .135, .021), .49, doubleSided=True)
    s.material("Tangerine", (.99, .303, .018), .31, doubleSided=True, emissive=[.47, .089, .016])
    s.material("Ivory", (.94, .97, .79), .43, doubleSided=True, emissive=[.133, .11, .087])
    s.material("Ink", (.009, .004, .014), .53, doubleSided=True)
    s.material("Bottle green", (.024, .13, .069), .35, doubleSided=True)
    s.material("Celadon", (.26, .43, .098), .44, doubleSided=True)
    s.material("Droplets", (.83, .98, .99), .06, transmission=.94, ior=1.33)
    arcade(s, r)
    wisteria(s)
    fountain(s)
    leaves(s, r)
    old_maple(s)
    understorey(s)
    monarchs(s)
    weep(s)
    for i, (x, z, h) in enumerate([(3.7, -6.5, 4.9), (-3.3, -9, 4.1), (4.23, .88, 5.1)]):
        s.mesh(f"Canary palm {i+1}", palm(h, 11+i, fronds=20, frond=2.34, lean=-.14),
               ["Peat", "Fern"], (x, 0, z))
    for i, (x, z) in enumerate([(-7, -15), (4, -18), (8, 2), (-10, -3), (11, -7), (-9, 4)]):
        s.mesh(f"Estate grove {i+1}", tree(8.8, 44+i, leaves=3400, leaf=.39), ["Peat", "Blue oak", "Lime"], (x, -1, z))
    s.mesh("South lawn", heightfield(32, 32, lambda x, z: -.62+.41*sin(.63*x)*cos(.5*z), 28, 28),
           "Blue oak", (0, 0, -4))
    for i, side in enumerate((-1, 1)):
        yews = Mesh()
        for j in range(13):
            yews.join(bush(r.uniform(1.63, 2.7), seed=76+j, leaves=360, leaf=.44),
                      (side*r.uniform(8.7, 11.5), -.84, 2*j-15))
        s.mesh(f"Yew hedge {i+1}", yews, ["Peat", "Blue oak", "Fern"])
    s.tool("environment_set", preset="daylight", ambientIntensity=.295, hdriVisibleInBackground=False, backgroundColor=[.98, .86, .66])
    s.tool("object_add_light", name="September sun", kind="directional", position=[10, 9, -7], target=[0, 0, 0],
           color=[1, .76, .43], intensity=9.6, castsShadows=True)
    s.tool("object_add_light", name="Hole in the canopy", kind="spot", position=[2.2, 6.1, -.9],
           target=[0, 1.9, -2.4], innerConeDegrees=10, outerConeDegrees=24,
           color=[1, .84, .59], intensity=128, range=11, castsShadows=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", bloomEnabled=True, bloomIntensity=.21, vignetteIntensity=.26)
    s.tool("configure_atmosphere", fogDensity=.027, fogColor=[.20, .32, .31], fogHeightFalloff=.18,
           fogStartDistance=9.7, fogMaxOpacity=.82)
    s.tool("scene_volume", action="add", name="Evaporation", kind="fog", size=[15, 10, 24],
           position=[0, 4, -3], color=[.74, .82, .83], density=.0078, anisotropy=.47, edge=.15, noise=.26, noiseSize=1.3)
    camera(s, "The old bath", (.48, 1.2, 9.4), (0, 2.65, -2.4), 24)
