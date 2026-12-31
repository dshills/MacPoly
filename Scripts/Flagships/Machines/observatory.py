"""Totality. The astronomer is standing on the approach to a giant transit circle."""
from math import atan2, cos, sin, tau, exp, hypot
from random import Random

from scenes.parts_villagegameset import png
from kit import clamp, mix, smoothstep, Mesh, box, cylinder, fbm, heightfield, lathe, sphere, torus, tube

CENTRE = (0, 6.6, 0)
METALS = ["Electrum", "Oxidised bronze", "Blackened brass", "Ivory", "Amber", "Obsidian"]


def sky(s):
    """Solar wind streams from the limb. The moon, photosphere and beads are separate solids."""
    rng = Random(93)
    # The sight line passes through the centre of the meridian, 23 m down the optical axis.
    size, rad = 1536, 3.06
    stream = [rng.uniform(-1,1) for _ in range(511)]
    def flare(a, frequency):
        n = frequency*((a/tau)%1)
        j = int(n)
        return stream[j]+(stream[(j+1)%frequency]-stream[j])*(n-j)
    def sky_pixel(x, y):
        h = smoothstep(-5, 4.3, y + sin(x*.36)*.47 + .35*sin(x*.72+y*.42))
        dusk = mix((240, 143, 70), (11, 34, 58), h)
        a, d = atan2(y, x), hypot(x, y)/rad
        wind = a+.035*sin(a*9)*d
        haze = .42+.22*flare(wind,11)+.14*flare(wind,37)+.09*flare(wind,91)+.16*flare(wind,387)
        haze *= (.87+.52*abs(cos(a-.6)))
        rays = exp(-abs(d-1)*3.73) * (.43+haze) + .27*exp(-abs(d-1)*1.43)*haze
        thin = .44*exp(-abs(d-1)*12)
        wisp = sin(7*y+x+sin(4*x+2*y))*1.9+sin(y*2+sin(.8*x))*3+sin(.4*x-y*.2)*6
        dust = rng.uniform(-1.4,1.4)+wisp
        return bytes(int(clamp(base+strength*(rays+thin)+dust, 0, 255))
                     for base,strength in zip(dusk, (208, 153, 96)))
    path = s._temp / "Solar wind.png"
    rows = [bytearray(b"".join(sky_pixel((i-size*.5)/48, (size*.5-j)/48) for i in range(size)))
            for j in range(size)]
    # Subpixel stars on the luminous sky avoid isolated pinpoints in the denoiser.
    for _ in range(1450):
        x,y = rng.randrange(10,size-10),rng.randrange(10,877)
        if hypot(x-768,y-768) < 196:
            continue
        value = int(rng.uniform(53,248))
        for dx,dy in [(0,0),(1,0),(-1,0),(0,1),(0,-1)]:
            for channel, factor in enumerate((.73,.87,1)):
                i = 3*(x+dx)+channel
                rows[y+dy][i] = min(255,rows[y+dy][i]+int(value*factor*(.19 if dx or dy else 1)))
    png(path, size, size, rows)
    s.tool("image_add", name="Solar wind", path=str(path))
    s.material("Stratosphere", (0,0,0), 1, 1, emissive=[1.28,1.28,1.28], ior=1)
    s.tool("build_steps", label="Sky", steps=[{"op":"material.texture", "materialID":"Stratosphere",
                                                "channel":"emissive", "imageID":"Solar wind"}])
    horizon = Mesh()
    horizon.grid([[(x, y, 0) for x in (-48,48)] for y in (-48,48)])
    horizon.corner_uvs = lambda: iter((0,1,1,1,1,0,0,0))
    s.mesh("Aurora", horizon, "Stratosphere", (0, 14.6, -46))
    s.mesh("Solar disc", cylinder(rad*2.3, .15, 224), "Photosphere", (0, 11.8, -29.9), (90,0,0))
    s.mesh("New moon", cylinder((rad-.061)*2, .1, 224), "Umbra", (-.081,10.54,-23), (90,0,0))
    beads = Mesh()
    for _ in range(59):
        a = rng.gauss(.56, .048)
        beads.join(sphere(.013+.096*rng.random()**3, 8, 5), (6.19*cos(a), 6.19*sin(a), 0))
    s.mesh("Diamond ring", beads, "Flare", (0, 10.6, -23.15))


def ring(s, name, r, width, deep, turn, n):
    """Build a transit circle in the XY plane with double mouldings and a vernier."""
    wheel, dial = Mesh(), Mesh()
    ri, ro = r-width*.5, r+width*.5
    wheel.join(lathe([(ri,0),(ro,0),(ro,deep),(ri,deep),(ri,0)], 192), (0,0,-deep/2), (90,0,0), slot=1)
    for side in [-1,1]:
        z = side*deep/2
        for rr, thick in [(ri,.061),(ro,.067),(ri+.095,.021),(ro-.095,.021)]:
            wheel.join(torus(rr, thick, 192, 7), (0,0,z), (90,0,0))
    for i in range(n):
        a = tau*i/n
        phi = (0,0,360*i/n)
        def mount(mesh, radial, z, slot=0):
            dial.join(mesh, (radial*cos(a),radial*sin(a),z), phi, slot=slot)
        is_hour = i%15==0
        length = width*(.9 if i%5==0 else .54 if i%2==0 else .27)
        mount(box(length, .063 if i%5==0 else .026, .043), ri+length*.5, deep*.5, 3 if i%5 else 0)
        if is_hour:
            mount(box(width+.38,.21,deep+.16,.03,1),r,0,2)
            mount(sphere(.086,10,6),ri-.24,0,4)
            mount(sphere(.068,8,5),r,deep*.5+.1,0)
        if n>300 and i%5==0:
            mount(sphere(.044,8,5),ro-.136,deep*.5+.015,0)
            mount(box(.064,.058,.06),ri+.148,deep*.5+.02,2)
        if is_hour and n>300:
            for side in (-1,1):
                for half in (-1,1):
                    x = half*width*.52
                    dial.join(tube([(r+x,side*.11,deep*.5+.025),(r,side*.453,deep*.5+.024)],.026,6),
                              rot=phi)
            mount(sphere(.091,12,8),r,-deep*.5-.06,3)
        if n>300 and i%2==0:
            mount(box(.275,.194,deep*.74),ro+.125,0,2)
    # Bake the rotation once so vernier and meridian use identical axes.
    s.mesh(name, Mesh().join(wheel, rot=turn), METALS, CENTRE)
    s.mesh(name+" markings", Mesh().join(dial, rot=turn), METALS, CENTRE)


def armillary(s):
    ring(s, "Meridian", 7.29, .65, .49, (0,-17,0), 360)
    ring(s, "Inclined orbit", 9.23, .52, .31, (36,0,-31), 270)
    ring(s, "Polar axis", 10.91, .84, .62, (0,53,18), 360)
    ring(s, "Sidereal clock", 13.96, .76, .52, (-52,0,19), 420)
    for k,(r, angle, radius) in enumerate([(4.56, 2.94, .53), (5.01, .56, .22), (6.47,4.86,.24)]):
        orbit = Mesh()
        # Interrupt the outer wire behind the observer instead of crossing the sight line.
        start = 4.86 if k==2 else 0
        end = 4.54+tau if k==2 else tau
        orbit.join(tube([(r*cos(t),r*sin(t),0) for t in [start+j*(end-start)/192
                         for j in range(193 if k==2 else 192)]],.016,6,closed=k!=2))
        if k==2:
            orbit.join(sphere(.115,18,10),(r*cos(end),r*sin(end),0))
        centre = (r*cos(angle),r*sin(angle),0)
        orbit.join(sphere(radius,32,20),centre,slot=1 if k==0 else 2)
        orbit.join(torus(radius*1.43,.026,72,6),centre,(23,0,-32))
        s.mesh("Epicycle "+str(k+1), orbit, METALS, CENTRE)


def causeway(s):
    rng = Random(11)
    stone = Mesh()
    for row in range(15):
        y = -.14*row
        z = 10.25 + row*.48
        for col in range(-2,3):
            stone.join(box(.919,.54,.478,.015,1), (col*.925,y-.54,z),slot=rng.choice([2,5,5,5,1]))
        for x in [-2.12,2.12,-.87,.87]:
            stone.join(box(.026,.008,.48), (x,y,z))
    for i in range(9):
        stone.join(box(4.61,.43,.498,.012,1), (0,-.43,9.75-.5*i),slot=5)
    stone.join(cylinder(2.93,.41,96), (0,-.401,7.16),slot=1)
    for i in range(7):
        stone.join(torus(.48+.31*i,.019 if i%3 else .041,96,6), (0,.012,7.16))
    for i in range(120):
        a = tau*i/120
        stone.join(box(.52 if i%5==0 else .19,.03,.032), (2.62*cos(a),0,7.16+2.62*sin(a)),(0,-3*i,0))
    s.mesh("Processional stair", stone, METALS)
    brass = Mesh()
    for sign in (-1,1):
        for i in range(7):
            x,y,z = sign*2.21, -.28*i, 10.25+.96*i
            for base, r, h, t, mat in [(0,.14,.17,.115,2),(.17,.09,.66,.053,1),(.83,.1,.12,.1,0),(.95,.162,.19,.084,2)]:
                brass.join(cylinder(r,h,12,top=t), (x,y+base,z),slot=mat)
            brass.join(sphere(.083,12,8), (x,y+1.18,z),slot=4)
            if i<6:
                brass.join(tube([(x,y+.93-.28*t-.27*sin(t*tau/2),z+.96*t)
                                 for t in (j/12 for j in range(13))], .027,7))
    s.mesh("Pilot lamps",brass,METALS)


def astronomer(s):
    # Silhouette viewed from behind. A wind-blown cloak wraps the shoulders.
    at = (-.32,.016,7.51)
    body, cape = Mesh(),Mesh()
    for sign in (-1,1):
        x = .138*sign
        body.join(tube([(x,.05,0),(x,.44,0),(x*.72,.85,0)],[.072,.061,.105],10),slot=5)
        body.join(sphere(.115,16,8),(x,.05,-.048),scale=(.64,.47,1.4),slot=2)
    body.join(sphere(.15,24,16),(0,1.61,-.04),scale=(.93,1.24,1.08),slot=5)
    body.join(sphere(.09,18,11),(-.016,1.69,.084),slot=5)
    body.join(cylinder(.084,.22,14),(0,1.36,0),slot=2)
    cape.join(tube([(.14,1.36,0),(.35,1.04,-.14),(.576,1.228,-.26)],
                   [.115,.089,.067],14))
    cape.join(tube([(.54,1.196,-.24),(.562,1.216,-.255)],.078,14),slot=1)
    body.join(sphere(.068,12,9),(.626,1.254,-.27),scale=(.9,1.25,.82),slot=2)
    for i in range(15):
        a = i*tau/15
        body.join(tube([(.064*cos(a),1.77,.052*sin(a)),
                        (.145*cos(a),1.64,.165*sin(a)-.04),(.082*cos(a),1.582,.136)],
                       [.023,.018,.01],8),slot=2)
    body.join(torus(.12,.018,24,6),(0,1.54,-.006))
    s.mesh("Observer",body,METALS,at)
    def cloth(t,a):
        pleat = .02*sin(11*a+t*2)+.04*t*sin(6*a-t)
        r = .185+.235*t*t+pleat
        return (1.27*r*cos(a)-.52*t**3,1.464-1.31*t+.05*t*sin(4*a)+.14*t*t*(1-cos(a)),.8*r*sin(a)+.16*t*t)
    cape.grid([[cloth(i/33,tau*j/64) for j in range(64)] for i in range(34)],closed_u=True)
    cape.join(torus(.16,.063,38,12), (0,1.434,0))
    cape.join(tube([cloth(.94,tau*i/90) for i in range(90)],.011,6,closed=True),slot=1)
    cape.join(tube([cloth(.9,tau*i/90) for i in range(90)],.006,6,closed=True),slot=1)
    cape.join(tube([cloth(t,1.57-.27*t) for t in [i/30 for i in range(28)]],.008,6),slot=1)
    s.mesh("Vermilion mantle",cape,["Cinnabar","Electrum"],at)
    scope = Mesh()
    for k in range(3):
        a = tau*k/3
        scope.join(tube([(.74+.44*cos(a),0,-.55+.44*sin(a)),(.74,1.31,-.55)], [.017,.036],8),slot=2)
    scope.join(sphere(.075,12,8),(.74,1.31,-.55))
    for y,r,h,slot in [(0,.05,.31,2),(.26,.07,.6,0),(.68,.081,.26,1),(.9,.105,.12,0)]:
        scope.join(cylinder(r,h,24),(.74,1.235+.46*y,-.27-.888*y),(-62.6,0,0),slot=slot)
    scope.join(cylinder(.027,.29,12),(.74,.94,-.55),slot=2)
    # Turn the scope on its tripod, so both the barrel and the eyepiece read in silhouette.
    pivot = (.74,1.31,-.55)
    aimed = Mesh().join(scope,tuple(-u for u in pivot))
    s.mesh("Refractor",Mesh().join(aimed,pivot,(0,-33,0)),METALS,at)


def pylons(s):
    tower = Mesh()
    for y,r,h,rt,slot in [(-15,1.7,12,.92,5),(-3,1.14,.36,1.1,0),(-2.64,1.05,1.4,.81,1),
        (-1.24,1,.24,1,2),(-1,.91,.84,.62,5),(-.16,.76,.16,.76,0),(0,.71,3.8,.57,1),
        (3.8,.76,.19,.76,0),(3.99,.69,.48,.51,2),(4.47,.52,.98,.56,4),
        (5.45,.78,.18,.78,0),(5.63,.71,.9,.22,1),(6.53,.21,2.81,.01,0)]:
        tower.join(cylinder(r,h,32,top=rt),(0,y,0),slot=slot)
    for i in range(16):
        a = i*tau/16
        x,z = cos(a),sin(a)
        tower.join(tube([(.61*x,4.43,.61*z),(.62*x,5.49,.62*z)],.054,8),slot=2)
        tower.join(tube([(.78*x,-.14,.78*z),(.58*x,3.86,.58*z)],.045,7))
        if i%2==0:
            tower.join(tube([(1.19*x,-3,1.19*z),(.85*x,-.1,.85*z),(.84*x,2,.84*z)], [.143,.113,.009],7),slot=2)
    for y,r in [(.26,.733),(3.58,.647),(6.47,.29),(6.67,.25),(7.17,.215)]:
        tower.join(torus(r,.04,40,6),(0,y,0))
    s.mesh("Western pier",tower,METALS,(-7.74,1,1.65))
    for i,(x,y,z,k) in enumerate([(7.66,1,-.1,1.15),(-11,4,7,1.52),(10,3,6,1.65),(-15,-1,-13,1.1),
                                   (19,-1,-24,1.48),(-8,-4,-22,1.12),(9,-5,-19,1),(-28,-3,-28,1.42)]):
        s.instance("Western pier", "Limb tower "+str(i), (x,y,z),scale=k)
def clouds(s):
    rng = Random(293)
    puffs = [(rng.uniform(-33, 33), rng.uniform(-26, 28), rng.uniform(1, 5), rng.uniform(1.2, 5.7))
             for _ in range(180)]
    def billow(x, z):
        high = max(h*exp(-((x-u)**2+(z-v)**2)/r**2) for u, v, r, h in puffs)
        return high + 1.64*fbm(.33*x, .33*z, 1, 4, 21)
    s.mesh("Cloud mould", heightfield(69, 56, billow, 98, 80), "Ivory", (0, -6.62, -12))
    s.modifier("Cloud mould", "solidify", thickness=4, solidifyOffset=-1)
    s.tool("objects_edit", objects=["Cloud mould"], visible=False, renderVisible=False)
    s.tool("scene_volume", action="add", kind="smoke", name="Sea of clouds", position=[0, -6, -12],
           size=[70, 16, 58], cells=192, startFrame=-1, endFrame=0, density=.93, color=[.95, .95, 1],
           anisotropy=.34, buoyancy=0, weight=0, swirl=0, turbulence=390, fade=0,
           openSides=["left", "right", "top", "bottom", "back", "front"],
           emitters=[{"object":"Cloud mould", "smoke":24, "heat":0, "speed":0}])
    s.tool("volume_bake", action="run", object="Sea of clouds")


def build(s):
    s.width, s.height = 1920, 1200
    s.material("Electrum", (.86,.56,.23), .3,.83, surfacePattern="brushedMetal",patternScale=8)
    s.material("Oxidised bronze", (.024,.06,.067),.56,.52,surfacePattern="venetianPlaster",patternScale=6)
    s.material("Blackened brass", (.14,.068,.024),.4,.77)
    s.material("Ivory", (.86,.71,.46),.4)
    s.material("Amber", (1,.6,.16),.4, emissive=[5,1.9,.4])
    s.material("Obsidian", (.03,.045,.084),.29,.37, surfacePattern="venetianPlaster",patternScale=5)
    s.material("Cinnabar", (.42,.015,.009),.84)
    s.material("Umbra", (.0005,.001,.003),1,0,ior=1)
    s.material("Photosphere", (1,.7,.4),.7,emissive=[18,7,1.1])
    s.material("Flare", (1,.8,.6),.7,emissive=[120,72,29])
    sky(s)
    armillary(s)
    causeway(s)
    astronomer(s)
    pylons(s)
    clouds(s)
    s.tool("environment_set",preset="sunset",ambientIntensity=.22,hdriRotationDegrees=176,exposureStops=-.4)
    s.tool("object_add_light",name="Grazing light",kind="directional",position=[-12,8,-18],
           target=[0,0,0],intensity=6.1,color=[1,.52,.24],castsShadows=True)
    s.tool("object_add_light",name="Ice",kind="directional",position=[15,7,7],
           target=[0,0,0],intensity=2,color=[.27,.45,.78],castsShadows=True)
    s.tool("object_add_light",name="Watch fire",kind="point",position=[-1,2.2,9.5],
           intensity=19,color=[1,.37,.07],range=5,castsShadows=True)
    s.tool("object_add_camera",name="Totality",position=[0,2.6,23],target=[0,4.05,0],focalLengthMM=31,setActive=True)
    s.tool("configure_post_process",preset="cinema",toneMapper="aces",bloomEnabled=True,
           bloomIntensity=.31,bloomThreshold=1.35,vignetteIntensity=.27,filmGrain=0)
