"""A brass orrery under an observatory dome, driven by live constraints.

Planets and their arms use Orbit Around, the arms and camera use Track To, and the rings copy the location of the sun,
which rises and falls on a ping-pong curve. Performance tests play this scene, so it stays under 150,000 triangles."""
from kit import *
from scenes.parts_studio import *

HEIGHT = 2.4
DROP = .78
ROOM = 10.5
BAYS = 12
ORBITS = (("Ruby", "RubyPlanet", 2.2, 90, 135), ("Sapphire", "SapphirePlanet", 3.6, 45, 15), ("Emerald", "EmeraldGiant", 5.1, 28, 205))


def build(s):
    s.base()
    remove(s, "Camera", "Key Light", "TrackedHeroCam", "CoolKeyArea", "SunPointLight", "SapphireSaturnRing", "RubyPlanet", "SapphirePlanet", "EmeraldGiant",
           "StarFloor", "OrreryBase", "BrassSpindle", "OrbitTrack_1", "OrbitTrack_2", "OrbitTrack_3", "MeridianRingA")
    materials(s)
    floor(s)
    dome_room(s)
    stand(s)
    planets(s)
    telescope(s)
    desk(s)
    light(s)
    s.tool("scene_purge_unused_materials")


def materials(s):
    s.material("Orrery Brass", (.80, .53, .21), .22, 1.0)
    s.material("Aged Brass", (.46, .29, .12), .38, 1.0)
    s.material("Sun Gold", (1, .66, .2), .35, emissive=[1.5, .78, .2], surfacePattern="solarGoldLeaf", patternScale=1.6)
    s.material("Ruby World", (.42, .055, .04), .35, clearcoat=.5, surfacePattern="crackedEarth", patternScale=3.2)
    s.material("Sapphire World", (.05, .20, .50), .22, clearcoat=.9, surfacePattern="marble", patternScale=2.2)
    s.material("Emerald World", (.03, .30, .16), .24, clearcoat=.8, surfacePattern="marble", patternScale=1.5)
    s.material("Moon Stone", (.55, .52, .48), .7)
    s.material("Halo", (.80, .74, .64), .2, .95, iridescence=.8, iridescenceThicknessNM=420)
    s.material("Black Marble", (.035, .037, .045), .16, clearcoat=.5, surfacePattern="marble", patternScale=1.2)
    s.material("Blue Marble", (.030, .065, .15), .2, surfacePattern="marble", patternScale=1.5)
    s.material("Cream Marble", (.52, .46, .37), .25, surfacePattern="marble", patternScale=1.4)
    s.material("Wall Stone", (.30, .27, .235), .8, surfacePattern="venetianPlaster", patternScale=.8)
    s.material("Trim Stone", (.42, .37, .30), .7)
    s.material("Night Vault", (.018, .035, .10), .6, surfacePattern="celestialStarfield", patternScale=2.4)
    s.material("Walnut", (.19, .095, .045), .42, surfacePattern="woodGrain", patternScale=2.6)
    s.material("Dark Iron", (.03, .03, .034), .5, .8)
    s.material("Paper", (.62, .53, .38), .9)
    s.material("Red Cloth", (.26, .035, .03), .8)
    s.material("Green Cloth", (.03, .11, .07), .8)
    s.material("Lens", (.05, .08, .12), .03, clearcoat=1.0)
    s.material("Lamp Glass", (1, .8, .5), .4, emissive=[2.6, 1.55, .7])


def floor(s):
    m = Mesh()
    for a, b, k in ((0, 1.5, 2), (1.56, 2.9, 0), (2.96, 4.3, 1), (4.36, 5.9, 0), (5.96, 7.6, 2), (7.66, ROOM + .3, 0)): m.join(disc(a or .001, b, 0, 96, k))
    m.join(disc(.001, ROOM + .3, -.004, 96, 3))
    for r in (2.93, 4.33, 5.93, 7.63): m.join(disc(r - .02, r + .02, .0015, 96, 3))
    for k in range(16):
        a, size = tau * k / 16, (5.86 if k % 4 == 0 else 5.0 if k % 2 == 0 else 4.2)
        w = .055 if k % 4 else .075
        def at(r, t): return (r * cos(a + t), r * sin(a + t))
        m.join(flat([at(1.6, -w * 2), at(size, 0), at(1.6, 0)], .002, 3)).join(flat([at(1.6, 0), at(size, 0), at(1.6, w * 2)], .002, 2))
    for k in range(72):
        a = tau * k / 72
        m.join(flat([(r * cos(a + t), r * sin(a + t)) for r, t in ((6.05, -.004), (6.05, .004), (6.3 if k % 6 else 6.6, .004), (6.3 if k % 6 else 6.6, -.004))], .002, 3))
    s.mesh("StarFloor", m, ["Black Marble", "Blue Marble", "Cream Marble", "Aged Brass"])


def dome_room(s):
    bay = 2 * ROOM * sin(pi / BAYS)
    opening, top, wall = 2.5, 4.4, 5.2
    path_top = top - opening / 2
    curve = [(opening / 2 * cos(pi * i / 24), path_top + opening / 2 * sin(pi * i / 24)) for i in range(25)]
    path = [(opening / 2, .9)] + curve + [(-opening / 2, .9)]
    outline = [(bay / 2 + .1, .9), (bay / 2 + .1, wall), (-bay / 2 - .1, wall), (-bay / 2 - .1, .9)] + path[::-1]
    m = prism(outline, .5)
    m.join(box(bay + .2, .9, .5), (0, 0, 0)).join(box(opening + .3, .07, .72, .015, 1), (0, .88, 0), slot=1)
    trim = [(x * 1.07, path_top + (y - path_top) * 1.07 if y > path_top else y, .25) for x, y in path]
    m.join(tube(trim, .06, 6), slot=1)
    m.join(box(bay - .7, .5, .04, .01, 1), (0, .2, .25), slot=1)
    for x in (-.625, 0, .625): m.join(box(.035, path_top + 1.2 * (1 if x == 0 else .82) - .95, .05), (x, .95, 0), slot=2)
    for y in (1.75, 2.55, path_top): m.join(box(opening, .035, .05), (0, y, 0), slot=2)
    m.join(tube([(.62 * cos(pi * i / 16), path_top + .62 * sin(pi * i / 16), 0) for i in range(17)], .018, 6), slot=2)
    pilaster = Mesh().join(box(.6, .3, .34, .02, 1)).join(box(.44, 4.3, .22, .015, 1), (0, .3, 0)).join(box(.62, .14, .36, .02, 1), (0, 4.6, 0)).join(box(.54, .16, .3, .02, 1), (0, 4.44, 0))
    for x in (-.12, 0, .12): pilaster.join(box(.05, 3.9, .02, .006, 1), (x, .5, .115))
    m.join(pilaster, (bay / 2, 0, .34), slot=1)
    m.join(box(bay + .3, .24, .5, .03, 1), (0, 4.74, .2), slot=1).join(box(bay + .3, .1, .7, .02, 1), (0, 4.98, .2), slot=1)
    sconce = lathe([(0, 0), (.02, .01), (.03, .06), (.07, .1), (.075, .115), (.05, .12), (0, .12)], 20).join(sphere(.085, 20, 12), (0, .2, 0), slot=1)
    sconce.join(tube([(0, .03, 0), (0, -.06, -.03), (0, -.05, -.12)], .012, 8))
    skipped = 0
    for i, (at, turn) in enumerate(around(BAYS, ROOM * cos(pi / BAYS))):
        name = f"ObservatoryBay_{i + 1}"
        if i == 0: s.mesh(name, m, ["Wall Stone", "Trim Stone", "Dark Iron"], at, (0, turn + 180, 0))
        else: s.instance("ObservatoryBay_1", name, at, (0, turn + 180, 0))
    for i, (at, turn) in enumerate(around(BAYS, ROOM - .56, pi / BAYS)):
        spot = (at[0], 2.55, at[2])
        if i == 0: s.mesh("Sconce_1", sconce, ["Orrery Brass", "Lamp Glass"], spot, (0, turn + 180, 0))
        else: s.instance("Sconce_1", f"Sconce_{i + 1}", spot, (0, turn + 180, 0))
    r, h = ROOM + .1, 5.0
    rows = [[(r * cos(a) * cos(-tau * i / 72), 5.05 + h * sin(a), r * cos(a) * sin(-tau * i / 72)) for i in range(72)] for a in (radians * pi / 180 for radians in range(0, 73, 6))]
    shell = Mesh()
    shell.grid(rows, True, flip=True)
    s.mesh("ObservatoryVault", shell, "Night Vault")
    rib = tube([((r - .06) * cos(a), 5.05 + (h - .06) * sin(a), 0) for a in (d * pi / 180 for d in range(0, 73, 6))], .085, 8)
    s.mesh("VaultRib_1", rib, "Aged Brass", rot=(0, 15, 0))
    for i in range(1, BAYS): s.instance("VaultRib_1", f"VaultRib_{i + 1}", rot=(0, 15 + 360 * i / BAYS, 0))
    rings = Mesh()
    for d in (30, 52, 72): rings.join(torus((r - .06) * cos(d * pi / 180), .07, 44, 5), (0, 5.05 + (h - .06) * sin(d * pi / 180), 0))
    s.mesh("VaultRings", rings, "Aged Brass")


def copy_sun(s, name, drop):
    s.tool("constraint_add", object=name, kind="copyLocation", targetObject="SolarCore", offset=[0, -drop, 0])


def stand(s):
    base = lathe([(0, 0), (1.42, 0), (1.44, .02), (1.44, .12), (1.40, .15), (1.24, .17), (1.24, .2), (1.2, .23), (1.16, .4), (1.18, .43), (1.18, .5), (1.14, .55), (0, .55)], 64, crease=30)
    for r, y in ((1.415, .15), (1.21, .22), (1.185, .465)): base.join(torus(r, .012, 64, 4), (0, y, 0), slot=1)
    for (x, y, z), turn in around(12, 1.175): base.join(box(.34, .13, .012, .004, 1), (x * 1.008, .26, z * 1.008), (0, turn, 0), slot=1)
    s.mesh("OrreryBase", base, ["Black Marble", "Orrery Brass"])
    works = Mesh().join(gear(.72, 48, .05, .09, 6), (0, .62, 0)).join(gear(.5, 34, .05, .09, 5), (0, .72, 0)).join(gear(.3, 22, .05, .09, 4), (0, .82, 0))
    for r, teeth, y, a in ((.26, 18, .62, .6), (.34, 24, .72, 2.5)):
        d = {.62: .72, .72: .5, .82: .3}[y] + r - .035
        works.join(gear(r, teeth, .045, .03, 4), (d * cos(a), y, d * sin(a)), (0, 4, 0)).join(cylinder(.025, .42, 16, bevel=.006), (d * cos(a), .55, d * sin(a)))
    s.mesh("OrreryClockwork", works, "Orrery Brass")
    spindle = lathe([(0, .55), (.2, .55), (.21, .57), (.2, .6), (.12, .62), (.085, .66), (.085, .9), (.13, .94), (.15, .98), (.13, 1.02), (.075, 1.06), (.065, 1.1), (.065, 1.55), (0, 1.55)], 40, crease=40)
    s.mesh("BrassSpindle", spindle, "Orrery Brass")
    sleeve = lathe([(.068, -.45), (.095, -.45), (.1, -.43), (.1, -.1), (.17, -.07), (.18, -.03), (.18, .03), (.14, .05), (.12, .08), (.12, .3), (.09, .33), (.06, .38), (.05, .5), (0, .5)], 40, crease=40)
    for y in (.09, .16, .23): sleeve.join(torus(.125, .018, 28, 6), (0, y, 0))
    for k in range(6):
        a = 60 * k + 30
        sleeve.join(beam((0, -.04, .15), (0, -.04, 5.12), .05, .035, .008), rot=(0, a, 0))
        for r in (2.2, 3.6): sleeve.join(cylinder(.035, .05, 12), rotate((0, -.03, r), (0, a, 0)))
    s.mesh("OrreryHub", sleeve, "Orrery Brass", (0, HEIGHT - DROP, 0))
    copy_sun(s, "OrreryHub", DROP)
    for i, (_, _, r, _, _) in enumerate(ORBITS, 1):
        n = (72, 96, 128)[i - 1]
        track = lathe([(r - .055, -.012), (r + .055, -.012), (r + .055, .02), (r + .04, .02), (r + .036, .012), (r - .036, .012), (r - .04, .02), (r - .055, .02), (r - .055, -.012)], n)
        for k in range(n // 2):
            a = tau * k / (n // 2)
            track.join(box(.05 if k % 6 else .07, .003, .007), (r * cos(a), .012, r * sin(a)), (0, -a * 180 / pi, 0), slot=1)
        s.mesh(f"OrbitTrack_{i}", track, ["Orrery Brass", "Dark Iron"], (0, HEIGHT - DROP, 0))
        copy_sun(s, f"OrbitTrack_{i}", DROP)
    rings = Mesh().join(torus(.86, .017, 56, 5)).join(torus(.80, .013, 56, 5), rot=(90, 0, 0)).join(torus(.92, .013, 56, 5), rot=(62, 0, 24))
    rings.join(cylinder(.014, .42, 12), (0, -.88, 0)).join(cylinder(.012, 1.72, 12), (0, -.86, 0))
    for k in range(12): rings.join(sphere(.018, 6, 4), (.86 * cos(tau * k / 12), 0, .86 * sin(tau * k / 12)))
    s.mesh("MeridianRingA", rings, "Orrery Brass", (0, HEIGHT, 0), (0, 0, 12))
    copy_sun(s, "MeridianRingA", 0)
    s.modifier("SolarCore", "subdivide", levels=1)
    s.tool("object_transform", object="SolarCore", scale=[.62, .62, .62])
    s.tool("material_assign", object="SolarCore", material="Sun Gold", slot=0)


def orbit(s, name, target, radius, speed, phase):
    s.tool("constraint_add", object=name, kind="orbitAround", targetObject=target, radius=radius, speedDegreesPerSecond=speed, phaseDegrees=phase, upAxis="y")


def planets(s):
    looks = {"Ruby": ("Ruby World", .27), "Sapphire": ("Sapphire World", .44), "Emerald": ("Emerald World", .56)}
    for i, (label, name, r, speed, phase) in enumerate(ORBITS):
        material, size = looks[label]
        if i == 0: s.mesh(name, sphere(1, 48, 24), material, rot=(0, 0, 14), scale=(size,) * 3)
        else:
            s.instance("RubyPlanet", name, rot=(0, 0, 14), scale=size)
            s.tool("material_assign", object=name, material=material, slot=0)
        orbit(s, name, "SolarCore", r, speed, phase)
        low = -DROP + .09 + .07 * i
        arm = lathe([(0, -DROP + .02), (.075, -DROP + .02), (.08, -DROP + .03), (.08, -DROP + .05), (.03, -DROP + .08), (.022, -DROP + .12), (.022, -size - .1), (.05, -size - .07), (.075, -size - .02), (.065, -size + .01), (0, -size + .01)], 28, crease=40)
        arm.join(tube([(0, low, 0), (0, low, -(r - .13))], [.02, .028], 12)).join(torus(.135, .022, 32, 8), (0, low, -r))
        for z in (-.32, -.42): arm.join(sphere(.045 if z < -.4 else .035, 16, 10), (0, low, z))
        weight = lathe([(0, -.09), (.06, -.09), (.075, -.07), (.075, .07), (.06, .09), (0, .09)], 24)
        arm.join(tube([(0, low, -r - .13), (0, low, -r - .62)], .018, 10)).join(weight, (0, low, -r - .66), (90, 0, 0))
        s.mesh(f"{label}Arm", arm, "Orrery Brass")
        orbit(s, f"{label}Arm", "SolarCore", r, speed, phase)
        s.tool("constraint_add", object=f"{label}Arm", kind="trackTo", targetObject="SolarCore")
    ring = lathe([(.60, 0), (.70, -.004), (.70, .004), (.60, 0)], 96)
    for a, b in ((.72, .80), (.815, .86)): ring.join(lathe([(a, -.004), (b, -.004), (b, .004), (a, .004), (a, -.004)], 96))
    s.mesh("SapphireSaturnRing", ring, "Halo", rot=(18, 0, 16))
    s.tool("constraint_add", object="SapphireSaturnRing", kind="copyLocation", targetObject="SapphirePlanet")
    for k, (r, speed, phase, size) in enumerate(((.86, 120, 40, .09), (1.02, 80, 250, .06)), 1):
        if k == 1: s.mesh("EmeraldMoon_1", sphere(1, 24, 12), "Moon Stone", scale=(size,) * 3)
        else: s.instance("EmeraldMoon_1", "EmeraldMoon_2", scale=size)
        orbit(s, f"EmeraldMoon_{k}", "EmeraldGiant", r, speed, phase)


def telescope(s):
    m = lathe([(0, -.9), (.05, -.9), (.055, -.88), (.055, -.7), (.075, -.68), (.075, -.45), (.1, -.42), (.1, .55), (.115, .56), (.115, .6), (.1, .61), (.1, 1.2), (.13, 1.22), (.13, 1.5), (.12, 1.5), (.12, 1.44), (0, 1.44)], 40, crease=30)
    m.join(cylinder(.119, .004, 40), (0, 1.44, 0), slot=1)
    m.join(lathe([(0, -.3), (.022, -.3), (.022, .2), (.03, .22), (.03, .3), (0, .3)], 20), (.15, 0, 0))
    for y in (-.2, .15): m.join(box(.08, .02, .02), (.12, y, 0))
    body = Mesh().join(m, (0, 1.55, 0), (52, 0, 0))
    for k in range(3):
        a = tau * k / 3 + .5
        body.join(tube([(.06 * cos(a), 1.4, .06 * sin(a)), (.62 * cos(a), .02, .62 * sin(a))], [.03, .02], 12), slot=2).join(sphere(.028, 12, 8), (.62 * cos(a), .028, .62 * sin(a)))
    body.join(cylinder(.075, .1, 28, bevel=.012), (0, 1.36, 0))
    s.mesh("ObservatoryTelescope", body, ["Orrery Brass", "Lens", "Walnut"], (-6.7, 0, -4.4), (0, 236, 0))


def desk(s):
    m = box(1.7, .05, .8, .012, 2)
    d = Mesh().join(m, (0, .74, 0)).join(box(1.56, .12, .68, .006, 1), (0, .62, 0))
    for x in (-.74, .74):
        for z in (-.3, .3): d.join(lathe([(0, 0), (.025, 0), (.03, .05), (.022, .12), (.035, .3), (.04, .5), (.03, .58), (.04, .62), (0, .62)], 16), (x, 0, z))
    s.mesh("ChartDesk", d, "Walnut", (5.2, 0, -6.6), (0, -38, 0))
    rng = random.Random(5)
    s.mesh("Book_1", book(), ["Red Cloth", "Paper"], (0, 0, 0))
    s.mesh("Book_2", book(.18, .26, .045), ["Green Cloth", "Paper"], (0, 0, 0))
    def on(x, y, z): return add(rotate((x, y, z), (0, -38, 0)), (5.2, .79, -6.6))
    s.place("Book_1", on(-.5, 0, .05), (0, 10, 0))
    s.place("Book_2", on(-.5, .035, .06), (0, -25, 0))
    s.instance("Book_1", "Book_3", on(-.49, .08, .05), (0, -60, 0))
    globe = sphere(.17, 28, 14, 1).join(torus(.195, .008, 36, 5), rot=(66, 0, 0)).join(lathe([(0, -.32), (.11, -.32), (.115, -.31), (.03, -.28), (.02, -.19), (0, -.19)], 28))
    s.mesh("DeskGlobe", globe, ["Orrery Brass", "Sapphire World"], on(.5, .32, -.05))
    sheet = heightfield(.62, .44, lambda x, z: .003 + .05 * max(0, abs(x) - .24) ** 1.2, 16, 4)
    s.mesh("StarChart", sheet, "Paper", on(.02, 0, .08), (0, -30, 0))


def light(s):
    s.tool("environment_set", preset="cosmicNebula", ambientIntensity=.16, exposureStops=-.45, hdriVisibleInBackground=True)
    s.tool("object_add_light", name="SunPointLight", kind="point", position=[0, HEIGHT, 0], color=[1, .72, .38], intensity=30, castsShadows=False)
    s.tool("constraint_add", object="SunPointLight", kind="copyLocation", targetObject="SolarCore")
    softbox(s, "CoolKeyArea", (5.5, 7.6, 4.5), (0, 2, 0), (3.5, 3.5), 40, (.66, .80, 1), "SolarCore")
    softbox(s, "WarmFillArea", (-7.5, 5.2, 5.0), (0, 2, 0), (2.2, 2.2), 24, (1, .78, .52))
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", bloomIntensity=.16, vignetteIntensity=.2)
    camera(s, "TrackedHeroCam", (3.4, 3.9, 9.0), (0, HEIGHT, 0), 27)
    s.tool("constraint_add", object="TrackedHeroCam", kind="trackTo", targetObject="SolarCore")
