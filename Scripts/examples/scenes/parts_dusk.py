"""The Queen's courtyard at the last light of day. All geometry is editable."""
import random
from math import sin, cos, pi, tau, atan2, degrees
from scenes import parts_alicestage as garden
from scenes.parts_fighter import Paint, put, rgb, mix, mul, add, rotate, lathe, sphere, box, tube, torus, fbm, noise, smoothstep, watch

TURN = -9
ROT = (0, TURN, 0)


def court(quick):
    # Slate and rose travertine, with a dark grout bed below the bevels.
    rnd = random.Random(224)
    stone = (rgb("#413441"), rgb("#e6bda3"))
    m = Paint(rgb("#302638"))
    m.join(box(10, .03, 12), (0, -.036, -3))
    for j in range(-17, 5):
        for i in range(-10, 10):
            x, z = (i + .5) * .42, (j + .5) * .42
            if abs(x) > 1.2 - z * .27 and z < 0: continue
            tint = mul(stone[(i + j) % 2], rnd.uniform(.84, 1.08))
            n = (6 if quick else 12) if z > -1.6 else 3
            rows = []
            for u in range(n+3):
                row = []
                for v in range(n+3):
                    a = x + max(-.209, min(.209, .41*((u-1)/n-.5)))
                    b = z + max(-.209, min(.209, .41*((v-1)/n-.5)))
                    bevel = u in (0,n+2) or v in (0,n+2)
                    vein = fbm(a*3,b*7+a*4,22,4)
                    m.now = mul(tint, (.56 if bevel else .92) + .23*vein + .08*noise(a*43,b*41,1))
                    row.append(m.point((a, -.006 if bevel else 0, b)))
                rows.append(row)
            for a,b in zip(rows, rows[1:]):
                for k in range(n+2): m.face((a[k],a[k+1],b[k+1],b[k]),0,False)
    return m


def spires():
    rnd = random.Random(9)
    m = Paint()
    m.now = rgb("#584659")
    m.join(box(15,.7,7),(0,-.32,-10))
    for depth in range(3):
        z = -19 + 4 * depth
        wall = rgb(("#998295", "#746579", "#5a5266")[depth])
        for k in range(32):
            x = rnd.uniform(-6, 6)
            h = rnd.uniform(.49, .84) + 1.75 * max(0, 1-abs(x-2.15)*.68) * (1-depth*.36)
            r = rnd.uniform(.075,.23)
            depth_z = z+rnd.uniform(-.45,.45)
            m.now = mul(wall, rnd.uniform(.84,1.19))
            m.join(lathe([(r,0),(r,h-.1),(r*1.16,h-.08),(r*1.16,h),(r*1.35,h),(r*.12,h+2.4*r),(0,h+3.5*r)],9),
                   (x,0,depth_z))
            m.now = rgb("#ffd496")
            for i in range(3):
                a = (i-1)*.7
                m.join(box(.036,.12,.04), (x+r*sin(a),h-.26,depth_z+r*cos(a)))
    return m


def ramp():
    """A winding stair between the parapet and the distant towers."""
    m = Paint()
    for i in range(120):
        t = i/120
        x = 1.28 + .54*sin(t*8) + .48*t
        y = .13 + t*1.98
        z = -2.4 - t*15
        m.now = mix(rgb("#594658"), rgb("#948091"), t)
        m.join(box(1.06,y,.19), (x,0,z))
        m.now = mix(rgb("#dbb097"), rgb("#9a879b"), t)
        m.join(box(1.09,.025,.19), (x,y,z))
    return m


def roses(quick, extra=0):
    stems, leaves, buds = Paint(rgb("#372221")), Paint(), Paint()
    rnd = random.Random(89)
    for side in (-1, 1):
        for branch in range(3):
            path = []
            for i in range(81):
                t = i / 80
                y = 2.17*t - .09
                x = side*(.702 + extra + .034*branch + .031*sin(t*18+branch*4) - .3*max(0, t-.85)*4)
                z = -.29 + .12*sin(t*15+branch)
                p = x + (.19*smoothstep(1.18,1.48,y) if side == 1 else 0),y,z
                path.append(p)
                for _ in range(2 if quick else 4):
                    q = add(p,tuple(rnd.uniform(-.06,.06) for _ in range(3)))
                    garden.leaf(leaves,q,(.1,.3,1),rnd.uniform(.055,.128),mix(rgb("#17232a"),rgb("#746035"),rnd.random()**2),rnd)
                if i%13 == 4 and branch < 2:
                    garden.rose(buds,add(p,(-side*.043,0,.075)),(-side*.48,.2,1),rnd.uniform(.033,.071),1,rnd)
            stems.join(tube(path,.009,7))
    buds.paint(lambda p,c: (c[0]*.76,c[1]*.22,c[2]*.38))
    leaves.paint(lambda p,c: mul(c,.54))
    return stems,leaves,buds


def rail():
    m = Paint(rgb("#997c76"))
    for side in (-1,1):
        x=side*1.17
        for y,w,d in ((.04,.26,.08),(.49,.18,.06),(.55,.24,.06)):
            m.join(box(w,d,5.5,.01), (x,y,-3.5))
        for i in range(25):
            m.join(lathe([(.08,0),(.08,.1),(.045,.13),(.068,.18),(.025,.36),(.05,.39),(.06,.44)],10),(x,.056,-.83-i*.22))
    return m


def lantern():
    frame,glass = Paint(rgb("#6a4028")),Paint(rgb("#ffcc71"))
    frame.join(lathe([(0,-.132),(.014,-.105),(.012,-.087),(.05,-.067),(.05,-.06),(.032,-.055)],8))
    frame.join(lathe([(.071,.054),(.084,.061),(.052,.073),(.038,.095),(.02,.10),(0,.116)],8))
    for i in range(6):
        a = tau*i/6
        frame.join(tube([(.042*cos(a),-.063,.042*sin(a)),(.069*cos(a),.061,.069*sin(a))],.004,6))
    frame.join(torus(.023,.004,24,6),(0,.115,0),(90,0,0))
    frame.join(tube([(0,.135,0),(.005,.176,0),(-.025,.213,0),(-.09,.226,0),(-.16,.19,0)],.008,7))
    glass.join(lathe([(.04,-.061),(.064,.061)],6))
    return frame,glass


def cards():
    from scenes.parts_wonder import heart_shape
    m = Paint()
    for i,(x,y,z) in enumerate(((1.08,1.17,-4),(.95,.98,-4),(1.29,.94,-4),(-1.06,1.27,-5))):
        rot = (9, -22, 17*sin(i+1))
        m.now=rgb("#ffd9b9")
        m.join(box(.14,.205,.008,.003), (x,y,z),rot)
        m.now=rgb("#a92946")
        m.join(heart_shape(.098,slot=0),add((x,y,z),rotate((0,.105,.006),rot)),rot)
    return m


def stage(s,quick=False,wide=False):
    def place(name,mesh,look,at=(0,0,0),rot=ROT):
        put(s,name,mesh,"Garden "+look,at=rotate(at,ROT),rot=rot)
    place("Checker Court",court(quick),"Marble",rot=(0,TURN+13,0))
    place("Palace",spires(),"Far")
    place("Stair to the Palace",ramp(),"Far")
    place("Balustrade",rail(),"Marble")
    place("Floating Hearts",cards(),"Far")
    sky = garden.sky()
    def evening(p,c):
        f = smoothstep(0,12,p[1])
        w = fbm(p[0]*.36,p[1]*.58+.14*p[0],2,5)
        return mix(mix(rgb("#ffbc85"),rgb("#645784"),f),rgb("#ffaf9d"),smoothstep(.10,.54,w)*.78)
    place("Apricot Clouds",sky.paint(evening),"Far")
    for m,name,look in zip(roses(quick,.12 if wide else 0),("Bramble","Rose Leaves","Crimson Roses"),("Wood","Leaf","Rose")):
        place(name,m,look)
    place("Petals",garden.petals().paint(lambda p,c: rgb("#b22139")),"Rose")
    lamp,glass=lantern()
    at=(-.65 if wide else -.495,1.66,-.08)
    place("Lantern Frame",lamp,"Metal",at)
    s.material("Lantern Glass",(1,.51,.13),.5,0,emissive=[5,1.9,.35],doubleSided=True)
    put(s,"Amber Glass",glass,"Lantern Glass",at=rotate(at,ROT),rot=ROT)
    dial=watch()
    dial.slots=[0]*len(dial.slots)
    put(s,"Six O'Clock",dial,"Garden Metal",at=rotate((.62,.84,-1),ROT),rot=(0,TURN-22,-18),scale=(2.4,)*3)


def light(s,wide=False):
    s.tool("environment_set",preset="studio",backgroundColor=[.33,.24,.38],exposureStops=-.32,ambientIntensity=.33,hdriVisibleInBackground=False)
    s.tool("object_add_light",name="Sunset",kind="directional",position=[3.6,4.2,3.2],target=[0,1,0],intensity=2.4,color=[1,.80,.64],castsShadows=True)
    s.tool("object_add_light",name="Twilight",kind="directional",position=[-2.8,3,-1.8],target=[0,1,0],intensity=2.2,color=[1,.61,.58],castsShadows=False)
    s.tool("object_add_light",name="Amber",kind="point",position=rotate((-.65 if wide else -.495,1.66,.07),ROT),intensity=.44,color=[1,.42,.13],castsShadows=False)
    s.tool("configure_post_process",preset="off")
    s.tool("configure_post_process",ssaoEnabled=True,bloomEnabled=True,bloomIntensity=.13,toneMapper="neutral",exposureStops=-.32)
