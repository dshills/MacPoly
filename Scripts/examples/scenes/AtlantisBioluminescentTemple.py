"""Sunken Atlantis: a ruined round temple with a gold trident, a winged opal guardian, and a glowing reef
of brain, staghorn and fan corals under rippling sunlight, with fish, kelp and jellyfish."""
from kit import _hash
from scenes.parts_ancient import *


def mirror(m):
    m.points = [(-x, y, z) for x, y, z in m.points]
    m.faces = [tuple(f)[::-1] for f in m.faces]
    return m


def horn(path, thick, sides=10, slot=1):
    line = spline(path, 3)
    return tube(line, [thick * (1 - i / (len(line) - 1)) ** .8 + .004 for i in range(len(line))], min(sides, 8), slot)


def dragon_body():
    """The neck, trunk and tail in one piece with raised scales, and the row of spines. Slots: 0 hide, 1 belly or spines."""
    knots = [((0, 3.26, .52), .15), ((0, 3.30, .28), .165), ((0, 3.10, .06), .17), ((0, 2.78, .06), .19), ((0, 2.42, .24), .25), ((0, 2.02, .32), .36), ((0, 1.68, .10), .41),
             ((0, 1.42, -.24), .37), ((0, 1.18, -.52), .34), ((.12, .98, -.84), .23), ((.52, .88, -1.05), .17), ((1.02, .86, -.86), .135), ((1.26, .85, -.36), .11), ((1.20, .84, .16), .08), ((.98, .84, .50), .05), ((.80, .88, .62), .015)]
    line = spline([k[0] for k in knots], 5)
    n, sides, m = len(line), 24, Mesh()
    radii = []
    for i in range(n):
        q = i / (n - 1) * (len(knots) - 1); j = min(int(q), len(knots) - 2)
        radii.append(lerp(knots[j][1], knots[j + 1][1], q - j))
    rows, backs, side = [], [], (1, 0, 0)
    for i, p in enumerate(line):
        d = unit(sub(line[min(i + 1, n - 1)], line[max(i - 1, 0)]))
        side = unit(sub(side, mul(d, dot(side, d))))
        belly = cross(d, side)
        row = []
        for k in range(sides):
            a = tau * k / sides
            front = sin(a) > .62
            bump = .05 * (i % 3) / 2 if front else .06 * max(0, 1 - hypot((k % 4) - 1.5 + 2 * ((i // 4) % 2) - 1, (i % 4) - 1.5) / 2)
            row.append(add(p, add(mul(side, radii[i] * (1 + bump) * cos(a)), mul(belly, radii[i] * (1.08 + bump) * sin(a)))))
        rows.append(row); backs.append((p, d, belly, radii[i]))
    m.grid(rows, True, 0, True)
    if dot(m.normal(m.faces[sides * 17]), sub(m.points[m.faces[sides * 21][0]], line[17])) < 0: m.faces = [tuple(f)[::-1] for f in m.faces]
    m.slots = [1 if sin(tau * (f % sides + .5) / sides) > .62 else 0 for f in range(len(m.faces))]
    spines = Mesh()
    for i in range(3, n - 5, 5):
        p, d, belly, r = backs[i]
        root, tall = add(p, mul(belly, -r)), .10 + .42 * r
        spines.join(horn([root, add(root, add(mul(belly, -tall * .6), mul(d, tall * .25))), add(root, add(mul(belly, -tall), mul(d, tall * .7)))], .035 + .06 * r, 5))
    return m, spines


def dragon_head():
    """Open jaws, brow ridges, horns and lit eyes, looking along +Z. Slots: 0 hide, 1 gold, 2 eyes."""
    m, n = Mesh(), 18
    def loft(sections):
        rows = []
        for z, y, w, up, down in sections:
            rows.append([(w * cos(a) * (1 - .12 * abs(sin(2 * a))), y + (up if sin(a) > 0 else down) * sin(a), z) for a in (tau * i / n for i in range(n))])
        part = Mesh(); part.grid(rows, True, 0, True, flip=False)
        part.face([part.point(q) for q in rows[-1]], 0)
        f = part.faces[n // 4]
        if part.normal(f)[1] < 0: part.faces = [tuple(q)[::-1] for q in part.faces[:-1]] + part.faces[-1:]
        return part
    top = [(-.10, .02, .13, .13, .12), (.06, .05, .185, .16, .10), (.20, .05, .175, .15, .07), (.36, .03, .125, .10, .05), (.52, .015, .105, .085, .045), (.64, .01, .085, .075, .04), (.70, .0, .045, .04, .02)]
    def dense(rows):
        out = []
        for a, b in zip(rows, rows[1:]): out += [mix(a, b, smoothstep(0, 1, t) * .5 + t * .5) for t in (0, .25, .5, .75)]
        return out + [rows[-1]]
    m.join(loft(dense(top)))
    jaw = [(-.06, -.08, .10, .04, .07), (.14, -.13, .125, .035, .07), (.34, -.20, .09, .03, .05), (.50, -.25, .07, .025, .045), (.58, -.27, .035, .015, .025)]
    m.join(loft(dense(jaw)))
    for x in (-1, 1):
        m.join(sphere(.036, 10, 6, 2), (x * .142, .115, .24))
        m.join(tube([(x * .10, .19, .10), (x * .165, .185, .20), (x * .15, .145, .31), (x * .10, .11, .38)], [.02, .034, .028, .01], 8, 1))
        m.join(horn([(x * .10, .14, -.02), (x * .19, .30, -.20), (x * .27, .38, -.48), (x * .26, .56, -.74)], .062, 12))
        m.join(horn([(x * .16, .02, -.02), (x * .29, .05, -.18), (x * .36, .14, -.36)], .038, 8))
        m.join(horn([(x * .12, -.12, .02), (x * .22, -.16, -.12), (x * .28, -.12, -.26)], .03, 8))
        m.join(sphere(.018, 10, 6, 1), (x * .045, .085, .645))
        for k in range(7):
            z = .24 + k * .062; w = lerp(.145, .07, k / 6)
            m.join(horn([(x * w, -.005, z), (x * w, -.05 - .025 * (k in (1, 5)), z + .008)], .013, 5))
            if k < 5: m.join(horn([(x * w * .56, -.155 - .022 * k, z + .02), (x * w * .58, -.075 - .022 * k, z + .03)], .012, 5))
    return m


def dragon_wing():
    """The right wing: arm, four fingers and a scalloped skin. Slots: 0 hide, 1 gold claws, 2 skin."""
    m = Mesh()
    shoulder, elbow, wrist = (.24, 1.98, -.02), (.95, 2.62, -.42), (1.38, 3.62, -.34)
    tips = [(2.78, 3.62, -.72), (2.86, 2.62, -1.0), (2.36, 1.80, -1.05), (1.48, 1.42, -.92), (.22, 1.42, -.42)]
    m.join(tube(spline([shoulder, mix(shoulder, elbow, .5), elbow], 5), [lerp(.14, .075, i / 10) for i in range(11)], 14))
    m.join(tube(spline([elbow, add(mix(elbow, wrist, .5), (.06, 0, .05)), wrist], 5), [.075 - .02 * sin(pi * i / 10) for i in range(11)], 12)).join(sphere(.085, 14, 8), elbow).join(sphere(.075, 14, 8), wrist)
    m.join(horn([wrist, add(wrist, (.02, .22, .06)), add(wrist, (.14, .38, .12))], .05, 8))
    def finger(tip, t):
        out = sub(tip, wrist)
        return add(add(wrist, mul(out, t)), (0, .16 * sin(pi * t) * length(out) / 2, .10 * sin(pi * t)))
    fingers = [[finger(tip, i / 14) for i in range(15)] for tip in tips[:4]]
    fingers.append([(add(mix(wrist, elbow, i / 7) if i < 7 else mix(elbow, tips[4], (i - 7) / 7), (0, 0, 0))) for i in range(15)])
    for line in fingers[:4]: m.join(tube(line, [.042 * (1 - .8 * i / 14) for i in range(15)], 8))
    for a, b in zip(fingers, fingers[1:]):
        rows = []
        for i in range(0, 15, 2):
            t = i / 14
            row = []
            for k in range(7):
                u = k / 6
                p = mix(a[i], b[i], u)
                pull = .20 * sin(pi * u) * t ** 3
                p = mix(p, wrist, pull)
                row.append(add(p, (0, 0, -.14 * sin(pi * u) * sin(pi * min(1, t * .9)) + .012 * sin(u * 25) * t)))
            rows.append(row)
        m.grid(rows, slot=2)
    return m


def dragon_legs():
    """Four crouching legs with clawed feet on a surface at Y = 0.78. Slots as the body."""
    m = Mesh()
    for x in (-1, 1):
        m.join(sphere(1, 22, 12), (x * .34, 1.24, -.42), (20, 0, 0), (.21, .37, .33))
        m.join(tube(spline([(x * .40, 1.12, -.22), (x * .46, 1.02, .06), (x * .46, .90, -.16), (x * .46, .83, -.02)], 4), [.17, .16, .14, .125, .11, .095, .085, .08, .075, .07, .07, .07, .07], 12))
        m.join(sphere(1, 18, 10), (x * .30, 1.92, .30), (0, 0, 0), (.17, .27, .22))
        m.join(tube(spline([(x * .34, 1.86, .34), (x * .43, 1.50, .32), (x * .37, 1.14, .52), (x * .36, .85, .56)], 4), [.16, .15, .135, .12, .10, .09, .085, .08, .075, .07, .07, .07, .07], 12))
        for fx, fz in ((.46, .02), (.36, .62)):
            m.join(sphere(1, 8, 5), (x * fx, .83, fz), (0, 0, 0), (.095, .055, .11))
            for k in (-1, 0, 1):
                m.join(tube(spline([(x * fx + k * .05, .84, fz + .04), (x * fx + k * .085, .855, fz + .13), (x * fx + k * .10, .815, fz + .19)], 2), .032, 6))
                m.join(horn([(x * fx + k * .10, .825, fz + .18), (x * fx + k * .108, .84, fz + .235), (x * fx + k * .11, .79, fz + .275)], .024, 5))
    return m


def brain_coral(radius=1.0, seed=1):
    """A mound with winding ridges."""
    def skin(x, y, z):
        q = unit((x, y, z))
        w = fbm(q[0] * 2.2, q[1] * 2.2, q[2] * 2.2, 3, seed)
        r = radius * (1 + .10 * noise(q[0] * 1.6, q[1] * 1.6, q[2] * 1.6, seed) + .035 * sin(24 * w + 7 * q[0] + 6 * q[2]))
        return (q[0] * r, q[1] * r * (.78 if q[1] > 0 else .30), q[2] * r)
    return sphere(1, 56, 26).bend(skin)


def staghorn(height=1.6, seed=1):
    """A thicket of forked branches. Slots: 0 branch, 1 lit tips."""
    rng, m = random.Random(seed), Mesh()
    def grow(p, d, size, r, level):
        path = [p]
        for _ in range(3): d = unit(add(d, (rng.uniform(-.16, .16), .12, rng.uniform(-.16, .16)))); path.append(add(path[-1], mul(d, size / 3)))
        m.join(tube(path, [r, r * .92, r * .84, r * .76], 5, caps=False))
        if level == 0: m.join(sphere(r * .82, 7, 4, 1), path[-1], scale=(1, 1.5, 1)); return
        for k in range(2 + (rng.random() < .35)):
            a = rng.uniform(0, tau)
            grow(path[-1], unit(add(d, (.62 * cos(a), .1, .62 * sin(a)))), size * rng.uniform(.62, .86), r * .78, level - 1)
    for i in range(5):
        a = i * tau / 5 + rng.uniform(-.3, .3)
        grow((.12 * cos(a), -.08, .12 * sin(a)), unit((cos(a) * .7, 1, sin(a) * .7)), height * .36, height * .045, 2)
    return m


def fan_coral(size=1.5, seed=1):
    """A flat, finely forked sea fan facing +Z."""
    rng, m = random.Random(seed), Mesh()
    def grow(p, a, step, r, level):
        path = [p]
        for _ in range(2): a += rng.uniform(-.12, .12); path.append(add(path[-1], (step / 2 * sin(a), step / 2 * cos(a), rng.uniform(-.02, .02))))
        m.join(tube(path, [r, r * .9, r * .8], 4, caps=False))
        if level:
            for turn in (-1, 1): grow(path[-1], a * .96 + turn * rng.uniform(.16, .42), step * rng.uniform(.76, .94), max(.005, r * .72), level - 1)
    grow((0, -.05, 0), 0, size * .27, size * .03, 5)
    return m


def tube_sponge(seed=1):
    rng, m = random.Random(seed), Mesh()
    for i in range(5):
        a, h, r = i * 2.4, rng.uniform(.35, 1.0), rng.uniform(.07, .11)
        q = .05 + .07 * i ** .7
        line = [(0, 0), (r * .7, 0), (r * .85, h * .3), (r, h * .7), (r * 1.12, h * .96), (r * 1.05, h), (r * .86, h * .97), (r * .7, h * .6), (0, h * .55)]
        m.join(lathe(spline(line[1:], 2), 12, crease=180), (q * cos(a), -.03, q * sin(a)), (sin(a) * 14, 0, -cos(a) * 14))
    return m


def anemone(seed=1):
    """Slots: 0 foot, 1 arms."""
    rng, m = random.Random(seed), Mesh()
    m.join(lathe([(.16, 0), (.13, .12), (.17, .22), (0, .24)], 18, crease=180))
    for i in range(26):
        a, q, tall = i * 2.4, .16 * sqrt((i + .5) / 26), rng.uniform(.2, .34)
        p, out = (q * cos(a), .22, q * sin(a)), .4 + 4 * q
        m.join(tube([p, add(p, (tall * .3 * out * cos(a), tall * .5, tall * .3 * out * sin(a))), add(p, (tall * .75 * out * cos(a + .3), tall * .9, tall * .75 * out * sin(a + .3)))], [.018, .015, .011], 5, 1))
    return m


def kelp(height=6.0, seed=1):
    """Swaying stems with long wavy blades. Slots: 0 stem, 1 blade."""
    rng, m = random.Random(seed), Mesh()
    for s in range(3):
        x0, z0, ph, tall = rng.uniform(-.4, .4), rng.uniform(-.4, .4), rng.uniform(0, 6), height * rng.uniform(.7, 1)
        at = lambda t: (x0 + .35 * sin(t * 5 + ph) * t + .5 * t * t, tall * t, z0 + .25 * cos(t * 4 + ph) * t)
        m.join(tube([at(i / 16) for i in range(17)], .022, 5))
        for i in range(24):
            t = .08 + .92 * i / 24
            a, long, w = i * 2.4 + rng.uniform(-.4, .4), rng.uniform(.5, .95), rng.uniform(.045, .07)
            p, d, across = at(t), (cos(a) * .7, .72, sin(a) * .7), (-sin(a), 0, cos(a))
            rows = []
            for j in range(7):
                u = j / 6
                c = add(add(p, mul(d, long * u)), (.10 * u * u, .07 * sin(u * 9 + ph + i) * u - .25 * u * u, 0))
                g = w * sin(pi * min(1, u * .93 + .07)) ** .6
                rows.append([add(c, mul(across, -g)), add(c, mul(across, g))])
            m.grid(rows, slot=1)
    return m


def fish():
    """A small reef fish swimming along +X. Slots: 0 body, 1 fins, 2 eye."""
    m, rows = Mesh(), []
    for i in range(15):
        t = i / 14
        h, w = .105 * sin(pi * t ** .75) ** .8 + .018 * (0 < i < 14), .04 * sin(pi * t ** .62) ** .8 + .006 * (0 < i < 14)
        rows.append([(.25 - .5 * t, h * sin(a) + .004, w * cos(a)) for a in (tau * k / 14 for k in range(14))] if 0 < i < 14 else [(.25 - .5 * t, .010 * sin(tau * k / 14), .005 * cos(tau * k / 14)) for k in range(14)])
    m.grid(rows, True, 0, True)
    if m.normal(m.faces[7 * 14 + 3])[1] < 0: m.faces = [tuple(f)[::-1] for f in m.faces]
    m.slots = [1 if k // 14 in (3, 6, 7) else 0 for k in range(len(m.faces))]
    def fin(points, z=0.0):
        m.join(prism(points, .006, 1), (0, 0, z))
    fin([(-.22, 0), (-.36, .11), (-.32, 0), (-.36, -.11)][::-1]); fin([(.07, .085), (-.14, .06), (-.17, .12), (-.03, .165)]); fin([(-.02, -.09), (-.09, -.15), (-.15, -.055)])
    for z in (-1, 1): m.join(sphere(.013, 8, 6, 2), (.175, .022, z * .026))
    return m


def jellyfish(seed=1):
    """Slots: 0 bell, 1 lit arms."""
    rng, m = random.Random(seed), Mesh()
    bell = spline([(.42, 0), (.45, .10), (.38, .28), (.22, .40), (0, .44)], 4)
    m.join(lathe(bell, 24, 0, crease=180).bend(lambda x, y, z: (x, y - .025 * cos(8 * atan2(z, x)) * (hypot(x, z) / .45) ** 4, z)))
    for i in range(11):
        a = tau * i / 11; long = rng.uniform(.8, 1.7)
        m.join(tube([(.40 * cos(a) + .06 * sin(t * 1.3 + i), -long * t / 8, .40 * sin(a) + .06 * cos(t + i)) for t in range(9)], [.009 - .0008 * t for t in range(9)], 3, 1))
    for i in range(5):
        a = tau * i / 5
        rows = [[(.10 * cos(a) + .05 * sin(t * .9 + i) + k * .05 * sin(a + t * .4), .30 - .12 * t, .10 * sin(a) + k * .05 * cos(a + t * .4) + .02 * sin(t * 2.2)) for k in (-1, 0, 1)] for t in range(12)]
        m.grid(rows, slot=1)
    return m


def light_net(width, depth, cell, seed=3):
    """Floating plates with wavy gaps between them, so sunlight falls in the net that waves make."""
    m = Mesh()
    nx, nz = int(width / cell), int(depth / cell)
    at = {(i, j): ((i + .5 + .42 * _hash(i, j, 0, seed)) * cell - width / 2, (j + .5 + .42 * _hash(i, j, 1, seed)) * cell - depth / 2) for i in range(-2, nx + 2) for j in range(-2, nz + 2)}
    for i in range(nx):
        for j in range(nz):
            cx, cz = at[i, j]
            poly = [(cx - 2 * cell, cz - 2 * cell), (cx + 2 * cell, cz - 2 * cell), (cx + 2 * cell, cz + 2 * cell), (cx - 2 * cell, cz + 2 * cell)]
            for di in range(-2, 3):
                for dj in range(-2, 3):
                    if (di, dj) == (0, 0) or (i + di, j + dj) not in at: continue
                    ox, oz = at[i + di, j + dj]
                    nxx, nzz = ox - cx, oz - cz
                    lim = (nxx * nxx + nzz * nzz) / 2
                    side = lambda p: (p[0] - cx) * nxx + (p[1] - cz) * nzz - lim
                    out = []
                    for a, b in zip(poly, poly[1:] + poly[:1]):
                        fa, fb = side(a), side(b)
                        if fa <= 0: out.append(a)
                        if fa * fb < 0: out.append(mix(a, b, fa / (fa - fb)))
                    poly = out
            for _ in range(1): poly = [q for a, b in zip(poly, poly[1:] + poly[:1]) for q in (mix(a, b, .22), mix(a, b, .78))]
            m.face([m.point((lerp(cx, x, .88), 0, lerp(cz, z, .88))) for x, z in poly])
    return m


def ruined_dome(radius, height, gores, rows, gone):
    """A coffered dome of thick marble panels held by gold ribs. gone(gore, row) is true for a fallen panel. Slots: 0 marble, 1 gold."""
    m, top = Mesh(), 1.36
    def at(a, b, r): return (radius * r * cos(b) * cos(a), height * r * sin(b), radius * r * cos(b) * sin(a))
    for g in range(gores):
        for j in range(rows):
            if gone(g, j): continue
            a0, a1, b0, b1 = tau * (g + .05) / gores, tau * (g + .95) / gores, top * (j + .04) / rows, top * (j + .96) / rows
            n, nv = 2, 2
            shell = {}
            for lift in (0, 1):
                for u in range(n + 1):
                    for v in range(nv + 1):
                        shell[lift, u, v] = m.point(at(lerp(a0, a1, u / n), lerp(b0, b1, v / nv), 1 if lift else .975 if 0 < u < n and v == 1 else .95))
            for u in range(n):
                for v in range(nv):
                    m.face((shell[1, u, v], shell[1, u, v + 1], shell[1, u + 1, v + 1], shell[1, u + 1, v]), 0, True)
                    m.face((shell[0, u, v], shell[0, u + 1, v], shell[0, u + 1, v + 1], shell[0, u, v + 1]), 0)
            for u in range(n):
                m.face((shell[0, u, 0], shell[1, u, 0], shell[1, u + 1, 0], shell[0, u + 1, 0])); m.face((shell[0, u + 1, nv], shell[1, u + 1, nv], shell[1, u, nv], shell[0, u, nv]))
            for u in range(nv):
                m.face((shell[0, 0, u + 1], shell[1, 0, u + 1], shell[1, 0, u], shell[0, 0, u])); m.face((shell[0, n, u], shell[1, n, u], shell[1, n, u + 1], shell[0, n, u + 1]))
    for g in range(gores): m.join(tube([at(tau * g / gores, top * i / 10, .99) for i in range(11)], .055, 4, 1))
    for j in range(rows + 1):
        b = top * j / rows
        m.join(torus(radius * .99 * cos(b), .05 if j < rows else .09, 60, 4, 1), (0, height * .99 * sin(b), 0))
    return m


def trident(height=3.0):
    """Slots: 0 gold, 1 crystal."""
    m, h = Mesh(), height
    m.join(lathe(spline([(.05, 0), (.055, h * .1), (.04, h * .3), (.045, h * .5), (.05, h * .58)], 3), 14, crease=180))
    for y in (.12, .30, .48, .565): m.join(torus(.062, .022, 16, 6), (0, h * y, 0))
    for x in (-1, 1):
        m.join(tube(spline([(0, h * .58, 0), (x * .22, h * .60, 0), (x * .38, h * .68, 0), (x * .36, h * .80, 0), (x * .40, h * .90, 0)], 4), [.05 - .012 * i / 16 for i in range(17)], 7))
        m.join(prism([(-.10, 0), (0, -.04), (.10, 0), (.035, .06), (0, .34), (-.035, .06)], .05), (x * .40, h * .89, 0))
        m.join(tube(spline([(0, h * .60, 0), (x * .12, h * .64, 0), (x * .14, h * .70, 0), (x * .07, h * .71, 0)], 4), .016, 8))
    m.join(tube([(0, h * .58, 0), (0, h * .92, 0)], .042, 14)).join(prism([(-.13, 0), (0, -.05), (.13, 0), (.045, .07), (0, .42), (-.045, .07)], .06), (0, h * .92, 0))
    gem = lathe([(0, -.19), (.13, -.02), (.13, .04), (0, .20)], 8, 1, smooth=False)
    return m.join(gem, (0, h * .72, .10)).join(torus(.15, .018, 24, 6), (0, h * .725, .10), (0, 0, 0))


def build(s):
    s.base(drop=["AtlantisSeabed", "PoseidonTridentTemple", "OpalGuardianDragon", "BioCoralMound_L1", "BioCoralMound_L2", "BioCoralMound_R1", "StaghornCoral_L", "StaghornCoral_R"],
           change={"AbyssalReefFloor": dict(baseColor=[.30, .33, .29, 1], metallic=0.0, roughness=.92, clearcoat=0.0, surfacePattern="desertSandRipples", patternScale=.8),
                   "BioluminescentBrainCoral": dict(baseColor=[.42, .10, .20, 1], roughness=.6, patternScale=1.6),
                   "AtlantisVenetianMarble": dict(baseColor=[.62, .66, .62, 1], roughness=.5, clearcoat=.15, patternScale=1.3),
                   "AtlanteanOrichalcumGold": dict(baseColor=[.92, .62, .22, 1], roughness=.26, patternScale=5.0),
                   "TridentAquaCrystal": dict(emissive=[.7, 3.4, 4.0]),
                   "BlackFireOpalDragon": dict(baseColor=[.035, .10, .16, 1], roughness=.22, metallic=.45, patternScale=2.6),
                   "DragonAmberFireEyes": dict(emissive=[5.0, 2.2, .35]),
                   "AbyssalSunbeamShaft": dict(position=[7.0, 20.0, 8.0], target=[0, 0, -4], color=[.62, .95, 1.0], intensity=3.4),
                   "TridentAltarRadiance": dict(position=[-1.4, 4.0, -4.9], intensity=16.0, range=11.0),
                   "DragonWarmGoldKey": dict(position=[4.8, 5.0, 5.6], target=[3.2, 2.6, .2], intensity=15.0),
                   "AtlantisHeroCam": dict(position=[.3, 1.95, 9.9], target=[.2, 4.0, -4.2], focalLengthMM=25.0)})
    s.fstop = 0.0
    s.tool("environment_set", ambientIntensity=.62, exposureStops=.1, hdriBackgroundBlur=1.0, hdriVisibleInBackground=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="agx", colorLook="moonlightTeal", filmGrain=.0, anamorphicGlare=.08, chromaticAberration=.0, vignetteIntensity=.26)
    s.tool("configure_atmosphere", fogDensity=.055, fogColor=[.015, .15, .21], fogHeightFalloff=.02, fogBaseHeight=6.0, fogStartDistance=7.0, fogMaxOpacity=.88)
    marble, gold, crystal = "AtlantisVenetianMarble", "AtlanteanOrichalcumGold", "TridentAquaCrystal"
    s.material("GuardianScute", (.80, .50, .17), .36, .9, clearcoat=.3)
    s.material("SeaStone", (.035, .05, .045), .95, surfacePattern="venetianPlaster", patternScale=2.0)
    s.material("WingSkin", (.03, .16, .20), .35, .2, iridescence=.9, iridescenceThicknessNM=460.0, clearcoat=.6, doubleSided=True, surfacePattern="starryOpal", patternScale=1.4)
    s.material("StaghornAmber", (.62, .30, .10), .7); s.material("StaghornTip", (1, .75, .4), .5, emissive=[1.8, .95, .32])
    s.material("StaghornBlue", (.10, .20, .52), .7); s.material("TipCyan", (.3, .95, 1), .5, emissive=[.4, 1.9, 2.3])
    s.material("FanViolet", (.42, .07, .36), .75); s.material("FanGold", (.70, .36, .06), .75)
    s.material("SpongeYellow", (.72, .50, .06), .85); s.material("SpongePink", (.62, .16, .28), .85)
    s.material("AnemoneFoot", (.32, .10, .10), .8); s.material("AnemoneArm", (.35, .9, .55), .5, emissive=[.12, .55, .30])
    s.material("KelpStem", (.10, .09, .02), .7); s.material("KelpBlade", (.17, .19, .035), .45, doubleSided=True, clearcoat=.3)
    s.material("FishOrange", (.85, .26, .03), .35, clearcoat=.6); s.material("FishWhite", (.80, .78, .66), .4, doubleSided=True); s.material("FishBlue", (.03, .20, .66), .3, clearcoat=.7); s.material("FishYellow", (.86, .62, .05), .4, doubleSided=True); s.material("FishEye", (.01, .01, .01), .1)
    s.material("JellyBell", (.45, .55, .85), .2, emissive=[.16, .30, .62], clearcoat=.8, doubleSided=True); s.material("JellyArm", (.8, .5, .9), .4, emissive=[.65, .35, .9], doubleSided=True)
    s.material("Bubble", (.75, .95, 1), .03, transmission=1.0, ior=1.1)
    s.material("SeaGrass", (.05, .22, .09), .6, doubleSided=True); s.material("SeaGrassDark", (.03, .13, .08), .6, doubleSided=True)
    s.material("SeaClay", (.40, .20, .11), .85); s.material("WaveShade", (.01, .03, .04), 1.0, doubleSided=True)

    tx, tz, R = -1.6, -6.2, 4.3
    def land(x, z):
        flat = min(smoothstep(5.0, 7.6, hypot(x - tx, z - tz)), smoothstep(1.7, 2.7, hypot(x - 3.3, z - .2)))
        rise = 3.6 * smoothstep(11, 26, abs(x + .3) + max(0, -z - 14) * .5) * (.6 + .5 * fbm(x * .09, z * .09, 0, 4, 5))
        return flat * (.30 * fbm(x * .28, z * .28, 0, 4, 2) + .02 * sin(z * 5.5 + 1.8 * noise(x * .6, z * .6, 0, 4))) + rise
    s.mesh("AtlantisSeabed", heightfield(64, 46, lambda x, z: land(x, z - 13), 46, 32), "AbyssalReefFloor", (0, 0, -13)); s.modifier("AtlantisSeabed", "subdivide", levels=1)

    temple = Mesh()
    for k, (r, y) in enumerate(((R + .95, 0), (R + .62, .24), (R + .30, .48))): temple.join(lathe([(0, y - .3 * (k == 0)), (r - .02, y - .3 * (k == 0)), (r, y), (r, y + .20), (r - .035, y + .235), (0, y + .24)], 60, 0))
    for r, n in ((1.35, 9), (2.3, 14), (3.25, 19), (4.2, 24)):
        for i in range(n):
            a0, a1 = tau * (i + .03) / n, tau * (i + .97) / n
            ring = [((r - q) * cos(a), -(r - q) * sin(a)) for q, a in ((.92, a0), (.03, a0), (.03, a1), (.92, a1))]
            temple.join(prism(ring, .03, (i + n) % 2).bend(lambda x, y, z: (x, z + .735, -y)))
    beam = R - .35
    line = [(-.36, 0), (.34, 0), (.34, .22), (.38, .23), (.38, .48), (.45, .54), (.40, .58), (.40, .98), (.48, 1.02), (.52, 1.10), (.74, 1.14), (.76, 1.30), (.70, 1.36), (-.36, 1.36), (-.36, 0)]
    temple.join(lathe([(beam + x, y) for x, y in line], 60, 0, crease=30), (0, 6.02, 0)).join(torus(beam + .43, .05, 60, 4, 2), (0, 6.80, 0))
    for p, a in around(40, beam + .54): temple.join(box(.14, .13, .20), (p[0], 6.02 + 1.0, p[2]), (0, a, 0))
    for p, a in around(10, beam + .425): temple.join(lathe([(0, 0), (.14, 0), (.12, .03), (.05, .045), (0, .06)], 12, 2), (p[0], 6.02 + .78, p[2]), (90, a, 0))
    s.mesh("PoseidonTridentTemple", temple, [marble, "SeaStone", gold], (tx, 0, tz), (0, 16, 0))
    s.mesh("TempleColumn_1", leaf_column(5.28, .36), marble, (tx + beam * sin(.3), .755, tz + beam * cos(.3)))
    for i in range(1, 10):
        a = .3 + tau * i / 10
        s.instance("TempleColumn_1", f"TempleColumn_{i + 1}", (tx + beam * sin(a), .755, tz + beam * cos(a)), (0, a * 180 / pi, 0))
    s.mesh("TempleDome", ruined_dome(beam + .15, 2.5, 16, 5, lambda g, j: _hash(g, j, 0, 9) > .55 - .12 * j or (g in (4, 5, 6) and j > 1)), [marble, gold], (tx, 7.36, tz))
    s.mesh("TridentAltar", lathe([(0, 0), (1.05, 0), (1.05, .18), (.95, .22), (.95, .36), (.72, .42), (.60, .55), (.56, 1.0), (.62, 1.12), (.78, 1.2), (.80, 1.32), (.74, 1.36), (0, 1.36)], 36, crease=25).join(torus(.60, .035, 36, 5, 1), (0, .58, 0)).join(torus(.80, .03, 36, 5, 1), (0, 1.26, 0)), [marble, gold], (tx, .765, tz))
    s.mesh("PoseidonTrident", trident(3.3), [gold, crystal], (tx, 2.1, tz), (0, 8, 0))

    at, turn, k = (3.3, .0, .2), (0, -28, 0), (1.22, 1.22, 1.22)
    plinth = lathe([(0, -.3), (1.62, -.3), (1.62, .20), (1.56, .25), (1.42, .27), (1.40, .33), (1.32, .36), (1.30, .60), (1.40, .66), (1.46, .70), (1.46, .77), (1.42, .79), (0, .79)], 42, crease=25)
    plinth.join(torus(1.31, .03, 42, 5, 1), (0, .40, 0)).join(torus(1.31, .03, 42, 5, 1), (0, .57, 0))
    for p, a in around(20, 1.305): plinth.join(sphere(.045, 8, 4, 1), (p[0], .485, p[2]), scale=(1, 1.3, .6))
    s.mesh("OpalGuardianDragon", plinth, [marble, gold], at, turn, k)
    hide = ["BlackFireOpalDragon", gold, "DragonAmberFireEyes"]
    trunk, spines = dragon_body()
    s.mesh("GuardianBody", trunk, [hide[0], "GuardianScute"], at, turn, k); s.modifier("GuardianBody", "subdivide", levels=1)
    s.mesh("GuardianLegs", spines.join(dragon_legs()), [hide[0], "GuardianScute"], at, turn, k)
    s.mesh("GuardianHead", dragon_head().bend(lambda x, y, z: (x * 1.25, 3.24 + y * 1.25 - z * .12, .50 + z * 1.25)), hide, at, turn, k)
    wing = [hide[0], gold, "WingSkin"]
    s.mesh("GuardianWing_R", dragon_wing(), wing, at, turn, k); s.mesh("GuardianWing_L", mirror(dragon_wing()), wing, at, turn, k)

    s.mesh("BioCoralMound_L1", brain_coral(1.35, 3), "BioluminescentBrainCoral", (-5.4, land(-5.4, .4) + .15, .4), (0, 0, 0), (1.15, .95, 1.0)); s.modifier("BioCoralMound_L1", "subdivide", levels=1)
    for i, (x, z, q, a) in enumerate(((-7.6, -3.2, .95, 70), (6.7, -3.4, 1.0, 140), (5.9, 1.3, .62, 200), (-3.7, 2.4, .42, 260), (4.6, 2.9, .30, 20), (-9.4, -7, 1.3, 40), (9.6, -8, 1.4, 90))):
        s.instance("BioCoralMound_L1", ("BioCoralMound_L2", "BioCoralMound_R1")[i] if i < 2 else f"BioCoralMound_{i + 2}", (x, land(x, z) + .1 * q, z), (0, a, 0), q)
    s.mesh("ReefRock_1", rock(1.0, 4, 12, .7, .7), "SeaStone", (-6.3, land(-6.3, 1.8), 1.8), (0, 30, 0), (1.3, .8, 1.1)); s.modifier("ReefRock_1", "subdivide", levels=1)
    s.mesh("StaghornCoral_L", staghorn(1.7, 5), ["StaghornAmber", "StaghornTip"], (-4.4, land(-4.4, 1.9) + .02, 1.9)); s.mesh("StaghornCoral_R", staghorn(1.6, 11), ["StaghornBlue", "TipCyan"], (5.5, land(5.5, .1) + .02, .1))
    s.mesh("SeaFan_1", fan_coral(1.7, 3), "FanViolet", (-6.4, land(-6.4, -.2), -.2), (0, 25, 0))
    s.mesh("TubeSponge_1", tube_sponge(4), "SpongeYellow", (-3.5, land(-3.5, 1.0), 1.0)); s.mesh("Anemone_1", anemone(2), ["AnemoneFoot", "AnemoneArm"], (-2.7, land(-2.7, 2.7), 2.7))
    s.mesh("Kelp_1", kelp(7.5, 2), ["KelpStem", "KelpBlade"], (-8.6, land(-8.6, -5) - .05, -5))
    s.mesh("SeaGrass_1", grass(1.0, 1.0, 130, .34, 6), ["SeaGrass", "SeaGrassDark"], (-1.8, land(-1.8, 3.2) - .02, 3.2))
    rng, count = random.Random(21), {}
    def free(x, z): return hypot(x - tx, z - tz) > 5.8 and hypot(x - 3.3, z - .2) > 2.5 and not (abs(x) < 1.5 and z > -1)
    def scatter(source, total, zone, low, high, sink=.03, swap=None, tilt=8):
        made = 0
        while made < total:
            x, z = rng.uniform(-zone[0], zone[0]), rng.uniform(zone[1], zone[2])
            if not free(x, z) or (z > 0 and abs(x) > 2.2 + (10.0 - z) * .8 - .3): continue
            made += 1; q = rng.uniform(low, high)
            count[source] = count.get(source, 0) + 1
            name = s.instance(source, f"{source}{count[source] + 20}", (x, land(x, z) - sink * q, z), (rng.uniform(-tilt, tilt), rng.uniform(0, 360), rng.uniform(-tilt, tilt)), q)
            if swap and made % 2:
                for slot, material in enumerate(swap): s.tool("material_assign", object=name, material=material, slot=slot)
    scatter("ReefRock_1", 34, (12, -16, 5.5), .2, 1.3, .15, tilt=25); scatter("StaghornCoral_L", 13, (11, -13, 4.6), .45, 1.1, swap=["FanViolet", "TipCyan"]); scatter("StaghornCoral_R", 11, (11, -13, 4.6), .45, 1.1)
    scatter("SeaFan_1", 14, (11, -14, 2.5), .6, 1.4, swap=["FanGold"]); scatter("TubeSponge_1", 22, (10, -12, 5.6), .6, 1.4, swap=["SpongePink"]); scatter("Anemone_1", 24, (8, -8, 6.2), .6, 1.3)
    scatter("SeaGrass_1", 80, (13, -16, 6.8), .7, 1.5, tilt=4); scatter("Kelp_1", 22, (16, -24, -8), .8, 1.35, tilt=2)
    for i, (x, z, q) in enumerate(((8.8, -4.8, 1.0), (-10.4, -8, 1.2), (10.4, -7, 1.15))): s.instance("Kelp_1", f"Kelp_{i + 2}", (x, land(x, z) - .05, z), (0, 100 * i, 0), q)

    s.instance("TempleColumn_1", "FallenColumn_1", (4.6, .62, -8.6), (0, 24, 78)); s.instance("TempleColumn_1", "FallenColumn_2", (-9.0, .5, -12.5), (0, -40, 70), 1.1)
    for i, (x, z, q) in enumerate(((9.5, -16, 1.3), (13, -18, 1.1), (-12, -18, 1.3), (6, -21, 1.35), (-7, -22, 1.4))): s.instance("TempleColumn_1", f"LostColumn_{i + 1}", (x, land(x, z) - .3, z), (4 * (i % 3) - 4, 40 * i, 3), q)
    s.mesh("Amphora_1", jar(.85), "SeaClay", (1.0, land(1.0, 3.6) + .20, 3.6), (0, 40, 74))
    for i, (x, z, a, b) in enumerate(((-.6, 2.3, 150, 82), (-2.4, 3.4, 20, 12), (4.6, 4.0, 200, 70))): s.instance("Amphora_1", f"Amphora_{i + 2}", (x, land(x, z) + (.18 if b > 30 else -.1), z), (0, a, b), .85)

    s.mesh("ReefFish_1", fish(), ["FishOrange", "FishWhite", "FishEye"], (-2.4, 2.0, 4.0), (0, 20, 0))
    n = 1
    for group, (cx, cy, cz, spread, total, head, blue) in enumerate(((-3.6, 2.2, 3.6, 1.0, 9, 15, 0), (-3.4, 4.7, -.6, 1.6, 22, 200, 1), (5.4, 5.9, -5.0, 2.1, 26, 170, 1), (-5.2, 2.3, -.4, .8, 8, -10, 0))):
        for i in range(total):
            n += 1
            p = (cx + spread * rng.gauss(0, .6), cy + spread * .4 * rng.gauss(0, .6), cz + spread * .6 * rng.gauss(0, .6))
            s.instance("ReefFish_1", f"ReefFish_{n}", p, (0, head + rng.uniform(-16, 16), rng.uniform(-10, 12)), rng.uniform(.7, 1.2))
            if blue:
                for slot, material in enumerate(("FishBlue", "FishYellow")): s.tool("material_assign", object=f"ReefFish_{n}", material=material, slot=slot)
    s.mesh("Jellyfish_1", jellyfish(2), ["JellyBell", "JellyArm"], (5.9, 5.1, -2.6), (8, 0, -10), (1.1, 1.1, 1.1))
    for i, (p, q) in enumerate((((-6.6, 5.6, -3.4), 1.2), ((7.9, 7.4, -7.5), 1.5), ((3.4, 8.2, -9.5), 1.2), ((-8.8, 8.4, -9), 1.4))): s.instance("Jellyfish_1", f"Jellyfish_{i + 2}", p, (10, 60 * i, 8 - 6 * i), q)
    s.mesh("Bubble_1", sphere(.05, 20, 12), "Bubble", (-2.6, 1.2, 2.4))
    for i in range(46):
        x, z = ((-2.6, 2.4), (4.3, 1.2), (-5.2, -.6))[i % 3]
        y = rng.uniform(.6, 6.5)
        s.instance("Bubble_1", f"Bubble_{i + 2}", (x + rng.gauss(0, .08 + .03 * y), y, z + rng.gauss(0, .1)), (0, 0, 0), rng.uniform(.25, 1.1))
    s.mesh("SurfaceWaves", light_net(12, 9, .80), "WaveShade", (0, 18.0, 10.0))
    for i, (x, z, a) in enumerate(((12, 10, 180), (0, 1, 180), (12, 1, 0), (-12, 10, 180), (-12, 1, 0), (0, -8, 0), (12, -8, 180))): s.instance("SurfaceWaves", f"SurfaceWaves_{i + 2}", (x, 18.0, z), (0, a, 0))
    s.tool("object_add_light", name="OpenWaterLight", kind="directional", position=[7, 20, 8], target=[0, 0, -4], color=[.55, .9, 1.0], intensity=2.6, castsShadows=False)
    s.tool("object_add_light", name="ReefGlow_L", kind="point", position=[-5.0, 1.9, 2.4], color=[.95, .35, .6], intensity=5.0, range=6.0, castsShadows=False)
    s.tool("object_add_light", name="ReefGlow_R", kind="point", position=[6.0, 1.7, 1.6], color=[.25, .8, 1.0], intensity=5.0, range=6.0, castsShadows=False)
    s.tool("scene_purge_unused_materials")
