"""A suspended armillary observatory and its two outlying relay stations."""
from math import cos, sin, tau, exp
from random import Random

from scenes.parts_villagegameset import png
from kit import clamp, mix, smoothstep, Mesh, box, cylinder, fbm, heightfield, lathe, sphere, torus, tube

MERIDIAN = (0, 1.45, 0)
ALLOYS = ["Gilt", "Verdigris", "Copper", "Porcelain", "Lamp"]


def band(radius, width, height):
    r, t, h = radius, width/2, height/2
    return lathe([(r-t, -h), (r+t, -h), (r+t, h), (r-t, h), (r-t, -h)], 128)


def circle(radius, angle, y=0):
    return (radius*cos(angle), y, radius*sin(angle))


def armillary(s):
    groups = [("Solstice", 5.5, .31, (76, 18, 9)), ("Equinox", 4.94, .43, (81, -48, -21)),
              ("Ecliptic", 4.39, .22, (7, -10, 28)), ("Lunar orbit", 3.82, .18, (29, 0, -29))]
    for name, r, h, rotation in groups:
        m = Mesh()
        m.join(band(r, .143, h), slot=1)
        for sign in [-1, 1]:
            m.join(torus(r, .079, 128, 8), (0, sign*h*.5, 0))
        for k in range(144):
            a = k*tau/144
            height = h*(.87 if k%6==0 else .42 if k%2==0 else .23)
            m.join(box(.179, height, .085 if k%6==0 else .033), circle(r, a, -h/2),
                   (0, -360*k/144, 0), slot=3 if k%6==0 else 0)
            if k%12==0:
                m.join(box(.31, h+.18, .159, .025, 1), circle(r, a, -h/2-.09),
                       (0, -360*k/144, 0), slot=2)
                m.join(sphere(.078, 10, 6), circle(r+.15, a), slot=4)
        s.mesh(name, m, ALLOYS, MERIDIAN, rotation)
    for i, (r, rot) in enumerate([(3.43, (6, 0, -28)), (3.14, (17, 0, -28)), (2.81, (37, 0, 18)),
            (2.48, (40, 0, 18)), (2.08, (84, 0, 0)), (1.94, (84, 0, 0))]):
        m = Mesh().join(torus(r, .026, 96, 8))
        a = 2.9 + i*1.91
        m.join(sphere([.43, .12, .29, .22, .15, .094][i], 24, 16), circle(r, a), slot=i%3+1)
        s.mesh("Epicycle "+str(i+1), m, ALLOYS, MERIDIAN, rot)
    s.mesh("Captured sun", sphere(1.15, 64, 36), "Sun", MERIDIAN)
    s.tool("object_add_light", name="Heart", kind="point", position=[0, 1.45, 1.3],
           intensity=42, color=[1, .47, .105], range=11, castsShadows=True)


def architecture(s):
    concert = Mesh()
    for y, r, h, top, slot in [(-7.35, .014, 1.75, .39, 0), (-5.62, .35, 1, 2.31, 1),
        (-4.65, 2.25, .19, 2.45, 2), (-4.49, 2.4, .14, 2.5, 0), (-4.39, 2.5, .42, 3.3, 1),
        (-4.01, 3.3, .09, 3.33, 0), (-3.93, 3.32, .5, 3.4, 1), (-3.44, 3.52, .08, 3.52, 0),
        (-3.37, 3.49, .08, 3.42, 2), (-3.31, 2.9, .1, 2.81, 3)]:
        concert.join(cylinder(r, h, 88, top=top), (0, y, 0), slot=slot)
    s.mesh("Transit hall", concert, ALLOYS)
    details = Mesh()
    for i in range(96):
        a = tau*i/96
        details.join(box(.15, .29, .075), circle(3.34, a, -3.83), (0, -i*3.75, 0), slot=4 if i%3 else 0)
        if i%2==0:
            details.join(cylinder(.016, .251, 6), circle(3.451, a, -3.32))
        if i%4==0:
            details.join(tube([circle(r, a, y) for r, y in [(.27, -5.8), (2.4, -4.6), (2.55, -4.31), (3.38, -3.94)]], .045, 8))
    details.join(torus(3.45, .019, 128, 6), (0, -3.079, 0))
    s.mesh("Lantern gallery", details, ALLOYS)
    turret = Mesh()
    for y, r, h, top, slot in [(-5.76, .01, 1.13, .27, 0), (-4.64, .24, .74, .51, 1),
           (-3.9, .56, .16, .59, 0), (-3.75, .51, 1.46, .45, 1), (-2.31, .54, .14, .54, 0),
           (-2.17, .4, .68, .4, 4), (-1.5, .55, .17, .42, 2), (-1.33, .43, .56, .108, 1),
           (-.79, .1, .85, .01, 0)]:
        turret.join(cylinder(r, h, 32, top=top), (0, y, 0), slot=slot)
    for i in range(12):
        turret.join(cylinder(.032, .74, 8), circle(.42, tau*i/12, -2.2))
    for y, r in [(-1.34, .41), (-1.08, .29), (-.83, .16), (-.53, .074)]:
        turret.join(torus(r, .033, 32, 6), (0, y, 0))
    for y, r in [(-4.64, .26), (-3.51, .53), (-3.37, .53), (-2.57, .49)]:
        turret.join(torus(r, .027, 32, 6), (0, y, 0))
    for i in range(24):
        a = i*tau/24
        turret.join(tube([circle(.52, a, -3.62), circle(.46, a, -2.36)], .017, 6))
        turret.join(tube([circle(.525, a, -3.88), circle(.26, a, -4.67)], .024, 6), slot=2)
    s.mesh("Transit tower 1", turret, ALLOYS, (3.78, 0, 0))
    for i in range(1, 4):
        s.instance("Transit tower 1", "Transit tower "+str(i+1), circle(3.78, i*tau/4))
    links = Mesh()
    for i in range(4):
        a = i*tau/4
        links.join(tube([circle(2.8, a, -3.65), circle(3.8, a, -3.65)], .21))
    s.mesh("Spokes", links, "Copper")
    for name, p, scale in [("West", (-11, 3, -7), 1.28), ("East", (10, 2, -5), 1.06)]:
        s.instance("Transit tower 1", name+" relay", p, scale=scale)
        s.mesh(name+" dish", torus(1.5, .069), "Gilt", (p[0], p[1]-.83, p[2]), (24, 4, 24))
        wire = Mesh()
        for side in [-1, 1]:
            wire.join(tube([((3 if p[0]>0 else -3)*(1-t)+p[0]*t, -3.41+(p[1]+.34)*t-3*sin(t*tau/2),
                side*.32+p[2]*t) for t in [k/30 for k in range(31)]], .025, 7))
        s.mesh(name+" cables", wire, "Copper")


def twilight(s):
    # Slightly oblique sunset behind the cloud bank. The map is embedded on save.
    rng = Random(144)
    def colour(u, v):
        streak = fbm(u*5, v*32, 1, 3, 42)
        elevation = v + .125*(u-.5) + streak*.04
        dusk = mix((12, 29, 72), (97, 111, 151), smoothstep(.13, .29, elevation))
        colour = mix(dusk, (255, 160, 88), smoothstep(.27, .49, elevation))
        jitter = rng.uniform(-.9, .9) + 8*streak
        return bytes(int(clamp(c+jitter, 0, 255)) for c in colour)
    path = s._temp / "Twilight.png"
    png(path, 384, 192, [b"".join(colour(i/384, j/192) for i in range(384)) for j in range(192)])
    s.tool("image_add", name="Twilight", path=str(path))
    s.material("Afterglow", (0, 0, 0), 1, 1, emissive=[.98, .98, .98], ior=1)
    s.tool("build_steps", label="Horizon", steps=[{"op":"material.texture", "materialID":"Afterglow",
                                                "channel":"emissive", "imageID":"Twilight"}])
    horizon = Mesh()
    horizon.grid([[(x, y, -43) for x in (-67, 50)] for y in (-46, 26)])
    horizon.corner_uvs = lambda: iter((0, 1, 1, 1, 1, 0, 0, 0))
    s.mesh("Distant sky", horizon, "Afterglow")
    stars = Mesh()
    for _ in range(155):
        radius = rng.uniform(.012, .081)
        stars.join(sphere(radius, 6, 4), (rng.uniform(-53, 35), rng.uniform(-4, 19), -42))
    s.mesh("Star field", stars, "Lamp")


def clouds(s):
    rng = Random(293)
    puffs = [(rng.uniform(-33, 33), rng.uniform(-26, 28), rng.uniform(1, 5), rng.uniform(1.2, 5.7))
             for _ in range(180)]
    def billow(x, z):
        high = max(h*exp(-((x-u)**2+(z-v)**2)/r**2) for u, v, r, h in puffs)
        return high + 1.64*fbm(.33*x, .33*z, 1, 4, 21)
    s.mesh("Cloud mould", heightfield(69, 56, billow, 98, 80), "Porcelain", (0, -10, -12))
    s.modifier("Cloud mould", "solidify", thickness=4, solidifyOffset=-1)
    s.tool("objects_edit", objects=["Cloud mould"], visible=False, renderVisible=False)
    s.tool("scene_volume", action="add", kind="smoke", name="Sea of clouds", position=[0, -9, -12],
           size=[70, 16, 58], cells=144, startFrame=-1, endFrame=0, density=.93, color=[.95, .95, 1],
           anisotropy=.34, buoyancy=0, weight=0, swirl=0, turbulence=390, fade=0,
           openSides=["left", "right", "top", "bottom", "back", "front"],
           emitters=[{"object":"Cloud mould", "smoke":24, "heat":0, "speed":0}])
    s.tool("volume_bake", action="run", object="Sea of clouds")


def build(s):
    s.width, s.height = 1024, 640
    s.material("Gilt", (.99, .61, .18), .23, .79)
    s.material("Verdigris", (.024, .152, .16), .39, .59)
    s.material("Copper", (.35, .12, .043), .29, .76)
    s.material("Porcelain", (.89, .75, .61), .36)
    s.material("Lamp", (1, .74, .39), .3, emissive=[4, 1.56, .34])
    s.material("Sun", (1, .79, .34), .36, emissive=[9, 4, .8])
    armillary(s)
    architecture(s)
    clouds(s)
    twilight(s)
    s.tool("environment_set", preset="sunset", hdriVisibleInBackground=True, ambientIntensity=.52,
           hdriRotationDegrees=186, hdriBackgroundBlur=.28, exposureStops=-.35)
    s.tool("object_add_light", name="Dusk", kind="directional", position=[-20, 7, 6],
           target=[0, 0, 0], intensity=6.7, color=[1, .56, .24], castsShadows=True)
    s.tool("object_add_camera", name="Arrival", position=[3, 5, 22], target=[0, .04, 0],
           focalLengthMM=29, setActive=True)
    s.tool("configure_post_process", preset="cinema", toneMapper="aces", bloomEnabled=True,
           bloomIntensity=.28, bloomThreshold=1.42, vignetteIntensity=.19, filmGrain=0)
