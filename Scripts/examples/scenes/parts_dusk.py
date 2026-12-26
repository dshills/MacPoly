"""The Queen's courtyard at the last light of day. All geometry is editable."""
import random
from math import sin, cos, pi, tau, atan2, degrees, sqrt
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


def sunset():
    """Dense along the horizon so the cloud edges hold up in portraits."""
    sky = Paint()
    peach, lilac, violet, light = map(rgb, ("#ffbe9e", "#a47a99", "#494674", "#ffd2a4"))
    rows = []
    for i in range(170):
        y = -3 + 32 * (i / 169) ** 1.3
        row = []
        for j in range(221):
            a = (j/220 - .5) * 1.32
            x = 38 * sin(a)
            horizon = smoothstep(1.6, 12, y)
            c = mix(peach, lilac, horizon)
            c = mix(c, violet, smoothstep(6, 18, y))
            cloud = fbm(x*.49, y*.86 + .19*x, 29, 6)
            crest = smoothstep(.02, .34, cloud)
            c = mix(c, mix(rgb("#e49891"), light, smoothstep(.16,.36,cloud)), crest*.84)
            c = mix(c, violet, .26 * smoothstep(.01,-.4,cloud))
            sky.now = c
            row.append(sky.point((x,y,-38*cos(a))))
        rows.append(row)
    for a,b in zip(rows,rows[1:]):
        for i in range(len(a)-1):
            sky.face((a[i],a[i+1],b[i+1],b[i]),0,True)
    return sky


def spires():
    """Three terraces with varied rooflines, brass finials and amber lancet windows."""
    from scenes.parts_wonder import heart_shape
    rnd = random.Random(9)
    m = Paint()
    fog, brass, glass = map(rgb, ("#e4a697", "#db9775", "#ffdfad"))
    for depth, (z, tone) in enumerate(((-20, "#755d80"), (-15, "#524263"), (-11, "#43374f"))):
        wall = rgb(tone)
        for k in range(26):
            x = -6 + (k + rnd.random()) * .47
            h = rnd.uniform(.6,1.4) + (2.5 - depth) * max(0, 1-abs(x-2.1)*.65)
            if depth==0:
                h += 1.4 * max(0,1-abs(x+2.25)*.7)
            r = rnd.uniform(.11, .28)
            p = (x,0,z+rnd.uniform(-.65,.65))
            stone = mul(wall, rnd.uniform(.91,1.25))
            m.now = stone
            m.join(lathe([(r,0),(r,h-.16),(r*1.20,h-.10),(r*1.14,h-.07),(r*1.14,h)],10),p)
            m.now = mul(stone,.58)
            m.join(lathe([(r*1.38,h),(r*1.15,h+.22*r),(.34*r,h+1.71*r),(.06*r,h+3.4*r)],10),p)
            m.now = brass
            m.join(lathe([(.03*r,h+3.3*r),(.11*r,h+3.5*r),(0,h+4.2*r)],6),p)
            for i in range(-1,2):
                a = i*.75
                m.now = mix(glass,brass,rnd.random())
                m.join(lathe([(.026,h-.32),(.026,h-.21),(0,h-.16)],5),
                       add(p,(r*sin(a),0,r*cos(a))))
    # The front gate faces the end of the bridge.
    m.now = rgb("#5e4866")
    m.join(box(1.44,2.94,.72), (2.02,0,-14.3))
    m.now = rgb("#412e53")
    m.join(box(.64,.94,.10), (2.02,1.91,-13.9))
    m.now = glass
    m.join(heart_shape(.45,slot=0),(2.02,2.49,-13.83))
    for j in range(11):
        m.now = rgb("#6c536c")
        m.join(box(.084,.15,.19),(1.37+j*.13,2.94,-13.98))
    return m.paint(lambda p,c: mix(c,fog,.13+.52*smoothstep(2.8,.12,p[1])+.16*smoothstep(-12,-20,p[2])))


def ramp():
    """Open arcade, winding over the valley, with a lit stone parapet."""
    m = Paint()
    for i in range(132):
        t = i / 131
        x = 1.18 + .84*t + .55*sin(t*4*pi)*sin(t*pi)
        y = .08 + t*1.97
        z = -2.1 - t*11.85
        m.now = mix(rgb("#543750"), rgb("#92667b"), t)
        m.join(box(.72,.19,.125),(x,y-.19,z))
        if i%11==0:
            for side in (-1,1):
                m.join(lathe([(.12,0),(.078,y*.83),(.17,y)],8),(x+side*.22,0,z))
        m.now = mix(rgb("#d7947b"),rgb("#efb797"),t)
        m.join(box(.74,.024,.12),(x,y,z))
        for side in (-1,1):
            m.join(box(.037,.068,.12),(x+side*.35,y,z))
            if i%8==0:
                m.join(box(.052,.12,.052),(x+side*.35,y,z))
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
    # Short clusters interrupt the regular spacing of the climbing roses.
    for side in (-1,1):
        for i in range(14):
            y = rnd.uniform(.03,2.03)
            x = side * (.65 + extra + rnd.uniform(-.05,.09))
            if side == 1:
                x += .18*smoothstep(1.18,1.48,y)
            size = rnd.uniform(.013,.039)
            garden.rose(buds, (x,y,-.13),(-side*.35,.35,1),size,1,rnd)
        for x,z in ((.81,-1.48),(1.13,-3.22)):
            for i in range(12):
                a = i * 2.4
                r = .17*sqrt(i/12)
                q = side*x+r*sin(a),1.02-.52*r+rnd.uniform(-.03,.03),z+r*cos(a)
                for j in range(3):
                    garden.leaf(leaves,add(q,(.04*sin(j*2),-.036,.04*cos(j*2))),(.2,1,.6),.11,rgb("#486036"),rnd)
                garden.rose(buds,q,(sin(a),.6,cos(a)),rnd.uniform(.035,.059),1,rnd)
    # Curl the tips toward the sunset and keep a deep garnet core.
    def velvet(p,c):
        t = smoothstep(.034,.49,c[0])
        return mix(rgb("#430e24"),mix(rgb("#ca1641"),rgb("#fd7261"),t**4),t)
    buds.paint(velvet)
    leaves.paint(lambda p,c: mul(c,.72))
    return stems,leaves,buds


def inlays():
    """Four-pointed gilded stone set into the junctions of the marble squares."""
    m = Paint()
    for i in range(-4,5):
        for j in range(-10,4):
            x,z = i*.42,j*.42
            center = m.point((x,.002,z))
            ring = []
            for k in range(8):
                r = .012 if k%2 else .042
                a = k*pi/4
                m.now = rgb("#77432b" if k%2 else "#ce975c")
                ring.append(m.point((x+r*cos(a),.0004,z+r*sin(a))))
            for k in range(8):
                m.face((center,ring[k],ring[k-1]),0,False)
    return m


def urns():
    """Turned stone vases on stepped pedestals, with a narrow brass lip."""
    m = Paint()
    for side in (-1,1):
        for x,z in ((.81,-1.48),(1.13,-3.22)):
            pos = side*x, 0, z
            m.now = rgb("#b18781")
            m.join(box(.21,.54,.21,.012),pos)
            for h, w in ((0,.29),(.067,.25),(.53,.24),(.566,.29)):
                m.now = rgb("#dbb399")
                m.join(box(w,.042,w,.007), (side*x,h,z))
            m.now = rgb("#c69d8e")
            m.join(lathe([(.093,.61),(.098,.637),(.048,.66),(.037,.713),(.12,.756),(.16,.84),(.143,.92),(.16,.943)],24),pos)
            m.now = rgb("#d19858")
            for r,h in ((.155,.93),(.052,.72),(.086,.65)):
                m.join(torus(r,.009,28,6),(side*x,h,z))
    return m


def focus(s, camera, portrait=False):
    """Leave the face and braid in focus while the lanterns and distant palace soften."""
    s.tool("camera_edit",action="set",camera=camera,blur=True,
           focusDistance=1.19 if portrait else 4.34,fStop=9 if portrait else 5.6)


def rail():
    m = Paint(rgb("#997c76"))
    # Cross rail framing the path to the palace.
    for side in (-1,1):
        for y,d,h in ((.03,.21,.082),(.53,.24,.058),(.59,.27,.045)):
            m.now = rgb("#b88c81" if y < .59 else "#ecc4a6")
            m.join(box(2.35,h,d,.012), (side*1.65,y,-2.24))
        for i in range(17):
            m.now = rgb("#d8ac9b" if i%2 else "#c69e92")
            m.join(lathe([(.058,.10),(.063,.15),(.038,.19),(.051,.24),(.032,.40),(.06,.50),(.056,.53)],10),
                   (side*(.54+.14*i),0,-2.24))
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
    place("Apricot Clouds",sunset(),"Far")
    place("Gilt Rosettes",inlays(),"Metal",rot=(0,TURN+13,0))
    place("Rose Urns",urns(),"Marble")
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
