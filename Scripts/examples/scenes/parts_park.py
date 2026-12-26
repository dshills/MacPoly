"""The park around the whirling leaves: ground that rolls away, a path, old trees in the mist, drifts of leaves and an evening sky."""
from kit import *
from scenes.parts_effects import odd, smooth_line
from scenes.parts_places import painted, real, texture

# The middle of the path and half its width.
WAY = smooth_line([(-13, 3.6, 1.0), (-7, 2.7, .98), (-3, 2.0, .95), (.4, 1.45, .95), (3.0, .5, .92), (4.9, -1.9, .9), (5.9, -5.5, .9), (7.4, -10, .9), (10.5, -16, .9)], 8)
NEAR = ((-4.3, -4.6, .86), (-2.3, -8.2, 1.0), (1.1, -7.0, .86), (3.5, -8.9, 1.1), (7.6, -4.6, 1.0), (-7.4, -8.4, 1.2))


def off_path(x, z):
    """Meters from the edge of the path, less than zero on it."""
    return min(sqrt((x - a) ** 2 + (z - b) ** 2) - w for a, b, w in WAY)


def rise(x, z):
    """Height of the ground. Level around the lamp, the bench and the path, then gentle hills."""
    far = max(0, sqrt((x - .4) ** 2 + (z - .3) ** 2) - 4.2)
    hill = .055 * far * smoothstep(0, 9, far) * (.35 + 1.3 * noise(x * .13 + 3, z * .13, 0, 5)) + .05 * (noise(x * .7, z * .7, 0, 2) - .5) * smoothstep(0, 1.5, far)
    return hill * smoothstep(.1, 2.6, off_path(x, z))


def park_ground(s):
    real(s, "Forest Floor", "fallen-leaves", tint=(.49, .36, .26), matte=.92, relief=1.2)
    real(s, "Path Gravel", "gravel", 768, tint=(.46, .37, .30), matte=.88)
    s.material("Damp Ground", (.085, .068, .058), .16)
    # Finer near the lamp, coarser far away.
    m, n = Mesh(), 52
    xs = [(-1 if t < 0 else 1) * (6 * abs(t) + 20 * abs(t) ** 3) for t in (2 * i / n - 1 for i in range(n + 1))]
    zs = [5.6 - 7 * t - 24 * t ** 2.6 for t in (i / n for i in range(n + 1))]
    grid = [[m.point((x, rise(x, z) - .012, z)) for x in xs] for z in zs]
    for a, b in zip(grid, grid[1:]):
        for i in range(n): m.face((a[i], a[i + 1], b[i + 1], b[i]), 0, True)
    s.mesh("Ground", m, "Forest Floor")
    m, rows = Mesh(), []
    for k, (x, z, w) in enumerate(WAY):
        a, b = WAY[max(0, k - 1)], WAY[min(len(WAY) - 1, k + 1)]
        side, row = unit((-(b[1] - a[1]), 0, b[0] - a[0])), []
        for i in range(9):
            t = i / 4 - 1
            reach = w * t * (1 + .16 * (odd(k * 5 + (i > 4)) - .5) * (abs(t) == 1))
            row.append(m.point((x + side[0] * reach, -.004 + .012 * (1 - t * t) - .02 * (abs(t) == 1), z + side[2] * reach)))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for i in range(8): m.face((a[i], a[i + 1], b[i + 1], b[i]), 0, True)
    s.mesh("Path", m, "Path Gravel")
    # Damp patches in the hollows of the path catch the light of the lamp.
    for k, (x, z, size) in enumerate(((-1.75, 1.72, .30), (-.55, 1.22, .24), (3.2, .15, .26))):
        def edge(a): return size * (.55 + .8 * noise(2 + cos(a) * 1.6, 2 + sin(a) * 1.6, k * 3.1, 4))
        m = Mesh()
        middle, ring = m.point((0, 0, 0)), [m.point((1.6 * edge(a) * cos(a), 0, -edge(a) * sin(a))) for a in (tau * i / 36 for i in range(36))]
        for i in range(36): m.face((middle, ring[i], ring[(i + 1) % 36]))
        s.mesh(f"Damp Patch {k + 1}", m, "Damp Ground", (x, .0095, z), (0, 14 + 20 * k, 0))


def branch(m, path, radii, sides):
    rows = []
    for k, (p, r) in enumerate(zip(path, radii)):
        way = unit(sub(path[min(len(path) - 1, k + 1)], path[max(0, k - 1)]))
        u = unit(cross(way, (0, 0, 1) if abs(way[2]) < .8 else (1, 0, 0)))
        v = cross(way, u)
        rows.append([m.point(add(p, add(mul(u, r * cos(tau * i / sides)), mul(v, r * sin(tau * i / sides))))) for i in range(sides)])
    for a, b in zip(rows, rows[1:]):
        for i in range(sides): m.face((a[i], a[(i + 1) % sides], b[(i + 1) % sides], b[i]), 0, True)


def trunk(seed):
    """An old trunk with roots that run into the ground, and branches that fork."""
    m, sides, r, rows = Mesh(), 26, .25, []
    lean = .25 * (odd(seed + 3) - .5)
    feet = [tau * (k + .5 * odd(seed * 5 + k)) / 5 for k in range(5)]

    def at(y): return (lean * y * .22 + .09 * sin(y * .9 + seed), y, .07 * sin(y * .7 + seed * 2))
    for y in (-.10, .0, .07, .17, .32, .6, 1.0, 1.7, 2.6, 3.7, 5.0, 6.6, 8.4):
        row, c = [], at(y)
        for i in range(sides):
            a = tau * i / sides
            root = max(exp(-((a - f + pi) % tau - pi) ** 2 * 9) for f in feet)
            flare = 1 + (.30 + 1.05 * root) * exp(-max(0, y) * 5.5)
            knots = 1 + .16 * (noise(cos(a) * 1.7 + 5, y * .8, sin(a) * 1.7 + seed, seed) - .5)
            rr = r * flare * knots * (1 - .055 * max(0, y))
            row.append(m.point((c[0] + rr * cos(a), y, c[2] - rr * sin(a))))
        rows.append(row)
    for a, b in zip(rows, rows[1:]):
        for i in range(sides): m.face((a[i], a[(i + 1) % sides], b[(i + 1) % sides], b[i]), 0, True)

    def limb(start, way, long, thick, depth, n):
        points, p = [start], start
        for k in range(5):
            way = unit(add(way, (.34 * (odd(n + k) - .5), .10 + .12 * odd(n + k + 50), .34 * (odd(n + k + 90) - .5))))
            p = add(p, mul(way, long / 5))
            points.append(p)
        path = smooth_line(points, 2)
        branch(m, path, [thick * (1 - .78 * i / (len(path) - 1)) for i in range(len(path))], (5, 6, 8)[depth])
        if depth:
            for k in range(3):
                turn = tau * odd(n + 200 + k)
                limb(points[2 + k], unit(add(way, (.95 * cos(turn), .25, .95 * sin(turn)))), long * (.62 - .1 * k), thick * (.50 - .08 * k), depth - 1, n * 3 + 17 * k + 7)
    for k, y in enumerate((2.0, 2.75, 3.4, 4.3)):
        turn = tau * (.38 * k + odd(seed * 9 + 1))
        limb(at(y), unit((cos(turn), .42, sin(turn))), 2.5 - .25 * k, .085 - .008 * k, 2 if k < 3 else 1, seed * 100 + k * 13)
    return m


def park_trees(s):
    real(s, "Bark", "bark-oak", 768, tint=(.46, .40, .37), matte=.93, relief=1.6)
    names = [s.mesh(f"Tree {i + 1}", trunk(i + 1), "Bark", (x, rise(x, z) - .03, z), (0, 97 * i, 0), size) for i, (x, z, size) in enumerate(NEAR[:3])]
    spots = list(NEAR[3:])
    # Behind them stand more, until the mist takes them.
    for i in range(60):
        x, z = -19 + 38 * odd(i + 31), -10.5 - 11 * odd(i + 77)
        if off_path(x, z) > 1 and all((x - a) ** 2 + (z - b) ** 2 > 5.5 for a, b, _ in spots): spots.append((x, z, .8 + .6 * odd(i + 5)))
        if len(spots) > 24: break
    for i, (x, z, size) in enumerate(spots): s.instance(names[i % 3], f"Tree {i + 4}", (x, rise(x, z) - .03, z), (0, 360 * odd(i + 400), 0), size)


def drift(seed, leaves=17, wide=.20):
    """A handful of leaves that lie flat and overlap. Slots: the four colors."""
    m = Mesh()
    for k in range(leaves):
        far, turn, size = wide * odd(seed * 50 + k) ** .62, tau * odd(seed * 60 + k), .062 + .045 * odd(seed * 70 + k)
        cx, cz, spin, slot = far * cos(turn), far * sin(turn), tau * odd(seed * 80 + k), (0, 1, 3, 2, 0, 3, 1)[(k + seed) % 7]
        base, tip, roll = .004 + .0016 * k * (1 - far / wide * .6), .05 * (odd(seed * 100 + k) - .3), .10 * (odd(seed * 110 + k) - .5)
        lobed, rows = slot in (0, 2), []
        for i in range(8):
            t = i / 7
            half = .002 if i == 7 else .5 * size * max(.03, (.92 if lobed else .62) * sin(pi * min(1, .06 + t) ** .85) * (1 - .30 * (i % 2) * lobed))
            row = []
            for side in (-1, 0, 1):
                x, z = side * half, size * (.5 - t)
                y = base + max(0, tip * size * (t - .3) * 2 + roll * x) + abs(side) * half * .12
                row.append(m.point((cx + x * cos(spin) + z * sin(spin), y, cz - x * sin(spin) + z * cos(spin))))
            rows.append(row)
        for a, b in zip(rows, rows[1:]):
            for i in range(2): m.face((a[i], a[i + 1], b[i + 1], b[i]), slot, True)
    return m


def tuft(seed, blades=26):
    m = Mesh()
    for k in range(blades):
        turn, far, tall, bend = tau * odd(seed * 30 + k), .07 * sqrt(odd(seed * 40 + k)), .09 + .13 * odd(seed * 45 + k), .03 + .08 * odd(seed * 55 + k)
        c, n, rows = cos(turn), sin(turn), []
        for t in (0, .55, 1):
            w, out = .0045 * (1 - .85 * t), far + bend * t * t
            rows.append([m.point((out * c - n * w * e, -.01 + tall * t * (1 - .15 * t), out * n + c * w * e)) for e in (-1, 1)])
        for a, b in zip(rows, rows[1:]): m.face((a[0], a[1], b[1], b[0]), 0, True)
    return m


def park_plants(s):
    s.material("Dry Grass", (.17, .15, .055), .8, doubleSided=True)
    names, count = [], 0
    for i in range(420):
        x, z = -8 + 16 * odd(i + 5100), 3.9 - 11 * odd(i + 5200) ** 1.4
        edge = off_path(x, z)
        # Most of it stands where the path ends. Nobody walks there.
        if edge < .02 or (edge > .5 and i % 4) or (x + .35) ** 2 + (z + .2) ** 2 < 1.0 or (abs(x - 1.25) < 1.0 and abs(z + .35) < .5): continue
        place, turn, size = (x, rise(x, z) - .01, z), (0, 360 * odd(i + 5300), 0), .75 + .7 * odd(i + 5400)
        if len(names) < 3: names.append(s.mesh(f"Grass {count + 1}", tuft(count + 1), "Dry Grass", place, turn, size))
        else: s.instance(names[count % 3], f"Grass {count + 1}", place, turn, size)
        count += 1
        if count == 170: break


class Sheet(Mesh):
    """A strip of faces that shares one picture."""
    def corner_uvs(self):
        n = len(self.faces)
        for i in range(n): yield from (i / n, 1, (i + 1) / n, 1, (i + 1) / n, 0, i / n, 0)


def dusk(s):
    """The evening sky, painted on a wide bent sheet behind the last trees. It shines a little by itself."""
    def color(u, v):
        y, right = 1 - v, smoothstep(.2, .85, u)
        cloud = fbm(u * 5, y * 26, 0, 4, 9)
        strip = exp(-(max(0, y - .10) / (.085 + .05 * right)) ** 2)
        glow = mix((.62, .17, .15), (1.0, .36, .10), right)
        sky = mix((.20, .11, .21), (.030, .036, .105), smoothstep(.10, .62, y))
        return add(mul(sky, .85 + .3 * cloud), mul(glow, strip * (.45 + .75 * right) * (.72 + .56 * cloud)))
    painted(s, "Dusk", 512, 256, color)
    s.material("Dusk Sky", (0, 0, 0), 1, emissive=[1.35, 1.35, 1.35])
    s.tool("build_steps", label="Look", steps=[{"op": "material.set", "materialID": "Dusk Sky", "settings": {"ior": 1}}])
    texture(s, "Dusk Sky", "Dusk", "emissive", "clampToEdge")
    m, n = Sheet(), 24
    low, high = ([m.point((27 * sin(a), y, 3 - 27 * cos(a))) for a in (-1.15 + 2.3 * i / n for i in range(n + 1))] for y in (-1.5, 15))
    for i in range(n): m.face((low[i], low[i + 1], high[i + 1], high[i]), 0, True)
    s.mesh("Dusk Sky", m, "Dusk Sky")
