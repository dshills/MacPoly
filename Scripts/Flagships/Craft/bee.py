"""The Last Bee. A rain impact at the edge of a poppy’s shelter."""
from math import cos, sin, pi, tau, sqrt
from random import Random
from kit import Mesh, sphere, tube, add, sub, mul, unit, mix, frame, rotate, noise, lathe
from scenes.parts_product import camera, light, spline

TITLE = "The Last Bee"


def compose(s):
    rng = Random(2244)
    water = s.material("Fresh rain", (.95, .994, 1), .032, transmission=1, ior=1.333, clearcoat=.74)
    ink = s.material("Oiled chitin", (.012,.007,.005), .315, clearcoat=.22)
    bronze = s.material("Tarsi", (.11,.042,.013), .36, .14)
    ochre = s.material("Cuticle", (.45,.183,.027), .38, .17)
    gold = s.material("Ochre setae", (.74,.343,.041), .57, subsurface=.24, subsurfaceColor=[1,.30,.04])
    pale = s.material("Cream setae", (.99,.71,.312), .44, subsurface=.21, subsurfaceColor=[1,.48,.25])
    dark = s.material("Black pile", (.022,.014,.008), .51)
    amber = s.material("Copper pile", (.414,.143,.009), .47)
    pollen = s.material("Poppy pollen", (.96,.425,.009), .68, emissive=[.18,.06,.001])
    crystal = s.material("Gold pollen", (1,.741,.028), .42)
    coat = [gold, pale, amber, dark]
    beads = Mesh()
    grains = Mesh()
    pearl = sphere(1,10,6)
    grain = sphere(1,5,3)

    def droplet(at,r):
        beads.join(pearl if r < .018 else sphere(1,20,12), at, scale=r)

    def dust(at,r):
        grains.join(grain,at,rot=(rng.randrange(180),rng.randrange(180),0),scale=r,slot=rng.randrange(2))

    def comb(mesh,root,normal,sweep,r,length,slot):
        # Fine triangular hairs combed towards the tip of the body.
        d = unit(add(normal,add(sweep,tuple(rng.gauss(0,.24) for _ in range(3)))))
        u,v = frame(d)
        base = sub(root,mul(normal,.0013))
        pts = [mesh.point(add(base,add(mul(u,r*cos(tau*j/3)),mul(v,r*sin(tau*j/3))))) for j in range(3)]
        tip = mesh.point(add(root,mul(d,length)))
        for j in range(3):
            mesh.face((pts[j],pts[(j+1)%3],tip),slot,True)
        mesh.face(pts[::-1],slot)

    # A honeybee has a distinct head, a hairy thorax, and a tapering banded abdomen.
    thorax = (-.125,.004,.025)
    head = (-.527,-.026,.167)
    face_turn = (0,31,9)
    def local(p):
        return add(head,rotate(p,face_turn))

    s.mesh("Thorax",sphere(1,60,36),amber,thorax,scale=(.322,.282,.282))
    mane = Mesh()
    for _ in range(10900):
        t,y = rng.random()*tau,rng.uniform(-1,1)
        n = (sqrt(1-y*y)*cos(t), y, sqrt(1-y*y)*sin(t))
        p = add(thorax,tuple(a*b for a,b in zip(n,(.322,.282,.282))))
        if n[2] < -.6: continue
        band = (2 if -.289<p[0]<-.21 else 0) if y>-.15 else 1
        choice = rng.choice((band,band,0,0,2,1,3 if band==2 else 0))
        comb(mane,p,n,(.49,-.32,.06),rng.uniform(.0016,.0041),rng.uniform(.031,.073),choice)
        if rng.random() < .013: dust(add(p,mul(n,.041)),rng.uniform(.004,.011))
        if rng.random() < .002: droplet(add(p,mul(n,.053)),rng.uniform(.007,.029))
    s.mesh("Ruff",mane,coat)
    s.mesh("Head",sphere(1,64,36),ink,head,face_turn,(.234,.25,.272))
    brow = Mesh()
    for _ in range(4750):
        y,t = rng.uniform(-1,1),rng.random()*tau
        n = (sqrt(1-y*y)*cos(t), y, sqrt(1-y*y)*sin(t))
        if abs(n[2])>.555 and -.67<y<.76: continue
        p = tuple(a*b for a,b in zip(n,(.234,.25,.272)))
        comb(brow,p,n,(.22,-.45,0),.0023,rng.uniform(.011,.045),
             rng.choice((0,1,2,3)) if y>.1 or n[0]<-.75 else 3)
        if rng.random() < .025: dust(local(add(p,mul(n,.025))),rng.uniform(.0045,.012))
    s.mesh("Face fringe",brow,coat,head,face_turn)
    eye = s.material("Eye facets",(.004,.011,.014),.083,.45,clearcoat=.91,clearcoatRoughness=.086)
    facets = s.material("Eye facets blue",(.012,.023,.024),.19,.27,clearcoat=.61)
    for sign in (-1,1):
        loc = (-.041,.008,.209*sign)
        shell = Mesh()
        def eye_point(a,b):
            return add(loc,rotate((.168*sin(a)*cos(b),.199*sin(b),sign*.105*cos(a)*cos(b)),(0,-7*sign,9)))
        # Hexagonal ommatidia under a wet specular surface.
        eye_mesh = Mesh()
        eye_mesh.join(sphere(1,48,36),loc,(0,-7*sign,9),(.166,.197,.103))
        for i in range(55):
            b = (i-27)*.046
            for j in range(59):
                a = (j-29+.5*(i%2))*.053
                ring = [shell.point(eye_point(a+.0306*sin(k*tau/6), b+.0306*cos(k*tau/6))) for k in range(6)]
                if sign==1: ring.reverse()
                shell.face(ring,1 if rng.random()<.192 else 0)
        s.mesh(f"Compound eye {sign}",eye_mesh.join(shell),[eye,facets],head,face_turn)
        antenna = [(-.201,.066,.07*sign),(-.28,.133,.108*sign),(-.358,.243,.154*sign),
                   (-.41,.267,.186*sign),(-.549,.226,.224*sign),(-.64,.163,.264*sign)]
        if sign == -1:
            antenna = [(x+.005*i,y+.025*i,z) for i,(x,y,z) in enumerate(antenna)]
        parts = Mesh()
        path = spline(antenna,6)
        parts.join(tube(path,[.009+.004*cos(i*pi/30)**2 for i in range(31)],10))
        parts.join(sphere(.02,16,8),antenna[2])
        for i in range(15,31,2):
            parts.join(sphere(.013,10,6),path[i],slot=1)
        parts.join(tube(spline([(-.14,-.143,.067*sign),(-.21,-.207,.051*sign),(-.23,-.238,.008*sign)]),
                        [.039-.036*i/16 for i in range(17)],10),slot=1)
        s.mesh(f"Feeler and mandible {sign}",parts,[ink,bronze],head,face_turn)
        droplet(local(antenna[-1]),.027)
        if sign == 1:
            droplet(local(eye_point(.43,.68)),.017)
            droplet(local(eye_point(.26,.58)),.008)
    for i in range(3):
        s.mesh(f"Ocellus {i}",sphere(.025,16,10),eye,local((-.062 if i==1 else -.013,.247,(i-1)*.069)))

    def profile(t,a):
        radial = .29*sin(pi*t)**.63*(1.25-.54*t)
        return (.083+1.05*t, -.006+.049*sin(pi*t)-.128*t*t+radial*cos(a),-.018-.205*t+radial*sin(a))

    for i,(start,end) in enumerate(zip([0,.224,.406,.565,.725,.87],[.224,.406,.565,.725,.87,1])):
        shell,band = Mesh(),Mesh()
        rows = []
        for k in range(17):
            row = []
            for j in range(64):
                a = j*tau/64
                p = profile(start+(end-start)*k/16,a)
                lip = .014*sin(pi*k/16)**.51
                row.append(add(p,(0,lip*cos(a),lip*sin(a))))
            rows.append(row)
        for k in range(16):
            shell.grid(rows[k:k+2],True,slot=1 if 1<=k<=7 and i<5 else 0)
        s.mesh(f"Tergite {i+1}",shell,[ink,ochre])
        for _ in range(2130):
            t,a = rng.random(),rng.uniform(-.61,3.75)
            v = start+t*(end-start)
            n = unit((v-.35,cos(a),sin(a)))
            p = add(profile(v,a),mul(n,.014*sin(pi*t)**.51))
            slot = rng.choice([0,0,1,2]) if .04<t<.55 and i<5 else 3
            comb(band,p,n,(1.15,-.20,0),.0025,rng.uniform(.019,.044),slot)
            if rng.random() < .0018:
                droplet(add(p,mul(n,.025)),rng.uniform(.012,.044))
        s.mesh(f"Band {i+1}",band,coat)

    legs(s,ink,bronze,comb,coat,dust,droplet,rng)
    wings(s,bronze,droplet)
    garden(s,Random(257),water,droplet,dust)
    impact(s,water,droplet)
    s.mesh("Beaded water",beads,water)
    s.mesh("Grains",grains,[pollen,crystal])
    s.tool("environment_set", preset="studio",ambientIntensity=.032,exposureStops=-.71)
    light(s,"Cloud break",(-.354,.653,-.79),(-.16,.24,0),(.93,.23),(1,.59,.245),115)
    light(s,"Skylight",(1.59,.395,-.91),(.458,.15,0),(.75,.65),(.41,.78,1),47)
    light(s,"Open sky",(-1.55,1.32,2.45),(-.4,0,.1),(1.42,1.27),(.91,.947,1),14)
    light(s,"Sun glint",(-1.58,.27,1.71),(-.5,0,0),(.48,.28),(1,.86,.64),11)
    light(s,"Water rim",(-.52,.36,-1.02),(-1.45,-.32,.01),(.092,.83),(.44,.88,1),76)
    light(s,"Storm break",(.73,.55,-.25),(-.65,.095,.1),(.25,.36),(1,.39,.086),101)
    light(s,"Low reflection",(-2.3,.14,.37),(-.64,.054,.084),(.34,.12),(.87,.95,1),8)
    light(s,"Blade of sun",(-1.76,.35,1.5),(-.475,.03,.335),(.141,.265),(1,.88,.68),21)
    light(s,"Silver lining",(-.87,.324,-.6),(-1.405,-.33,-.039),(.56,.055),(.62,.96,1),47)
    camera(s,"Impact",(-3.51,.615,2.58),(-.885,-.121,.092),56,1.32,3.555)


def leaf_y(x,z):
    return -.486 + .036*cos(x*2) - .104*abs(z) - .142*z*z + .012*sin(x*7 + z*8) + .006*noise(x*20,z*19)


def legs(s,ink,bronze,comb,coat,dust,droplet,rng):
    tuft = Mesh()
    for side in (1,-1):
        for i,(base,knee,heel,foot,step) in enumerate([
                ((-.31,-.113,.125),(-.582,-.251,.326),(-.654,-.450,.395),(-.758,.416),-.14),
                ((-.13,-.185,.168),(-.064,-.174,.37),(-.163,-.443,.469),(-.229,.506),-.081),
                ((.01,-.151,.132),(.296,-.084,.301),(.54,-.394,.424),(.613,.414),.146)]):
            def point(p):
                return (p[0]+((.015,.19,.22)[i] if side<0 else 0),p[1],p[2]*side)
            base,knee,heel = map(point,(base,knee,heel))
            def pad(t):
                x,z = foot[0]+step*t+((-.164,.32,.30)[i] if side<0 else 0),side*(foot[1]+.028*t)
                return x,leaf_y(x,z)+.004,z
            limb = Mesh()
            limb.join(tube([base,mix(base,knee,.54),knee],[.032,.052,.028],14))
            limb.join(sphere(.029,16,8),knee,slot=1)
            r = .061 if i==2 else .027
            limb.join(tube([knee,mix(knee,heel,.61),heel],[.021,r,.029],16))
            limb.join(sphere(.032,16,8),heel,slot=1)
            limb.join(tube([heel,pad(0)],[.026,.011],12))
            for j in range(5):
                limb.join(tube([pad(j/5),pad((j+1)/5)],[.008,.012],9),slot=1)
            for j in (-1,1):
                x,y,z = pad(1)
                tip = (x+.024*j, leaf_y(x+.024*j,z+.035)-.001, z+.035)
                limb.join(tube([pad(1),add(pad(1),(.021*j,.004,.021)),tip],
                               [.008,.005,.001],8))
            s.mesh(f"Leg {side} pair {i+1}",limb,[ink,bronze])
            for p,q in ((knee,heel),(base,knee),(heel,pad(0))):
                axis = unit(sub(q,p))
                u,v = frame(axis)
                for _ in range(365):
                    t,a = rng.random(),rng.random()*tau
                    n = add(mul(u,cos(a)),mul(v,sin(a)))
                    radius = (.03+.02*sin(t*pi)) if p==base else (.017 if p==heel else .024)
                    comb(tuft,add(mix(p,q,t),mul(n,radius)),n,mul(axis,.68),.0014,
                         rng.uniform(.009,.041), rng.choice([0,2,3,3]))
            if i==2:
                for _ in range(710):
                    h = rng.random()**.75
                    p = mix(knee,heel,.275+.686*h)
                    a,b = rng.random()*tau,.057*(.84+.34*h)*sqrt(sin(pi*h))*rng.random()**.55
                    crumb = add(p,(b*cos(a),b*cos(a)*.7,b*sin(a)+(.06+.014*cos(13*h))*side))
                    dust(crumb,rng.uniform(.005,.014))
                    if rng.random()<.09:
                        dust(add(crumb,(rng.gauss(0,.011),rng.gauss(0,.008),.011)),.006)
            droplet(add(knee,(0,0,side*.03)),.015)
    s.mesh("Leg combs",tuft,coat)


def wings(s,bronze,droplet):
    film = s.material("Flight membrane",(.99,.896,.724),.113,.19,iridescence=.46,
                      iridescenceThicknessNM=396,transmission=.91,ior=1.038,doubleSided=True)
    costa = s.material("Costa",(.22,.089,.019),.35,.32)
    for side in (-1,1):
        sheet,veins = Mesh(),Mesh()
        for front in (True,False):
            def pos(t,u):
                r = (.178 if front else .085)*(.36+t)*sin(pi*t)**.44
                v = r*u
                return (-.126+(1.126 if front else .821)*t,
                        .166+(.463 if front else .211)*t*(1 if side>0 else .91)+.055*sin(pi*t)+.815*v,
                        -.003+side*(.159+.105*t-.615*v-.016*u*u*sin(pi*t))-.104*t)
            sheet.grid([[pos(.002+.996*i/58,j/8) for i in range(59)] for j in range(-8,9)])
            for direction in (1,-1):
                veins.join(tube([pos(i/54,direction) for i in range(55)],
                                .006 if direction==1 else .003,8),slot=1)
            for i,path in enumerate([[(0,0),(.25,.43),(.625,.584),(.8,.608),(.93,1)],
                                     [(.14,1),(.25,.43),(.361,-.116),(.68,.109),(.786,.08),(.907,.21),(1,0)],
                                     [(.036,-1),(.256,-.673),(.371,-.511),(.562,-.409),(.712,-.568),(.93,-1)],
                                     [(.371,-.511),(.361,-.116)],[(.712,-.568),(.68,.109),(.625,.584),(.653,1)],
                                     [(.8,.608),(.786,.08),(.823,-.71)],[(.255,-.674),(.462,-1)],
                                     [(.545,-.409),(.568,.018),(.523,.547)],[(.8,.615),(.84,1)]]):
                if not front and i>2: continue
                veins.join(tube([pos(t,u) for t,u in spline(path,5)],.0038 if i<2 else .0025,7))
            if front:
                for t,u,r in ((.61,.99,.027),(.841,.68,.017),(.411,.95,.012),(.689,-.44,.011)):
                    droplet(pos(t,u),r)
        s.mesh(f"Flight wings {side}",sheet,film)
        s.mesh(f"Wing veins {side}",veins,[bronze,costa])


def garden(s,rng,water,droplet,dust):
    from scenes.parts_hummingbird import Sheet, put, leaf_picture, petal_picture, garden_picture, garden_dome
    from pathlib import Path
    cache = Path(__file__).resolve().parents[3] / ".build" / "Bee-surfaces"
    cache.mkdir(parents=True,exist_ok=True)
    def pattern(material,channel,fn,width,height):
        path = cache / f"{material}-{width}.png"
        if not path.exists():
            fn(path,width,height)
        s.tool("image_add",name=material+" veins",path=str(path))
        s.tool("build_steps",label="Map "+material,
               steps=[{"op":"material.texture","materialID":material,"channel":channel,
                       "imageID":material+" veins","settings":{"wrap":"clampToEdge"}}])

    sky = s.material("Rainforest",(0,0,0),1,1,emissive=[.134,.321,1.24],ior=1)
    pattern(sky,"emissive",garden_picture,768,384)
    put(s,"Distant foliage",garden_dome(),sky,rot=(0,-5,0))
    # The canopy scatters some of the distant backlight into out-of-focus glints.
    glint = s.material("Distant glints",(0,0,0),1,1,emissive=[.19,.381,.422])
    fire = s.material("Late sun",(0,0,0),1,1,emissive=[.381,.219,.086])
    glimmers = Mesh()
    mist_rng = Random(74)
    for _ in range(38):
        c = mist_rng.choice([(-1.41,-.72,-5.1),(1.04,-.2,-3.23),(2.46,-.49,-4.82),(3.42,.2,-2.28)])
        x,y,z = [mist_rng.gauss(v,sigma) for v,sigma in zip(c,(.54,.53,.70))]
        size = mist_rng.uniform(.022,.083)
        glimmers.join(sphere(1,20,8),(x,y,z),scale=(size,size,size*.23),slot=int(x<0))
    s.mesh("Forest glints",glimmers,[glint,fire])
    leaf = s.material("Wet leaf",(.6,1,.77),.392,ior=1.36,subsurface=.26,subsurfaceColor=[.3,.67,.12],
                      clearcoat=.31,clearcoatRoughness=.21,doubleSided=True)
    pattern(leaf,"baseColor",leaf_picture,384,512)
    def place(t,u):
        x = 2.37-4.47*t
        z = (.81+.16*t)*sin(pi*t)**.61*(u+.72*max(0,u)**2)
        return (x,leaf_y(x,z),z)
    grid = [[(i/72,j/120) for i in range(73)] for j in range(121)]
    blade = Sheet().grid([[place(t,u*2-1) for u,t in row] for row in grid],grid)
    put(s,"Single leaf",blade,leaf)
    meniscus = Mesh()
    pools = []
    for _ in range(198):
        t,u = rng.uniform(.14,.877),rng.uniform(-.95,.96)
        r = .003+.065*rng.random()**5
        x,y,z = place(t,u)
        # Do not grow a water bead through a foot or the crown.
        if abs(x)<.85 and abs(z)<.53: r *= .32
        if (-.42 < x < -.1 and .42 < z < .66) or (x+1.405)**2+(z+.039)**2 < .33**2:
            r *= .16
        if r < .011:
            droplet((x,y+r*.31,z),r)
        else:
            # The contact line follows the local tangent plane, with a shallow skirt.
            sx,sz = rng.uniform(.81,1.24),rng.uniform(.77,1.03)
            if any((x-px)**2+(z-pz)**2 < (1.18*(pr+r))**2 for px,pz,pr in pools):
                continue
            pools.append((x,z,r))
            rows = []
            for rad,h in [(0,-.22),(.88,-.24),(1.12,-.02),(.98,.155),(.936,.46),
                          (.83,.706),(.624,.93),(.381,1.068),(.17,1.116),(0,1.13)]:
                line = []
                for i in range(25):
                    a = i*tau/25
                    xx = x+r*sx*rad*cos(a)*(1+.09*sin(3*a))
                    zz = z+r*sz*rad*sin(a)
                    line.append((xx,y+h*r+.7*(leaf_y(xx,zz)-leaf_y(x,z)),zz))
                rows.append(line)
            meniscus.grid(rows,True,flip=True)
    s.mesh("Leaf menisci",meniscus,water)
    for _ in range(109):
        x,y,z = place(rng.uniform(.29,.71),rng.uniform(.44,.90))
        dust((x,y+.005,z),rng.uniform(.003,.009))
    # The overhanging lip shelters the bee. Its folds channel rain into large pendant drops.
    poppy = s.material("Poppy",(1,.95,1),.55,doubleSided=True,subsurface=.48,
                       subsurfaceColor=[1,.25,.082],emissive=[.141,.014,.002])
    pattern(poppy,"baseColor",petal_picture,704,384)
    for k in range(3):
        def petal(t,u):
            span = .39+.66*sin(pi*t*.58)
            x = (-1.26,0,1.259)[k]+span*u+.088*sin(1.3*k+t*4.8)
            y = (.894,1.04,.963)[k]-.288*t**2+.072*u*u+.027*cos(17*u+1.24*k+t*1.62)
            y += .01*noise(u*31,t*15)+.018*cos(4.88*u)
            z = -1.91+t*(2.10-.31*u*u+.174*k)
            return x,y,z
        grid = [[(i/88,j/32) for i in range(89)] for j in range(33)]
        veil = Sheet().grid([[petal(t,u*2-1) for u,t in row] for row in grid],
                            [[(.21+.174*u,.374+.624*t) for u,t in row] for row in grid])
        put(s,f"Canopy {k}",veil,poppy)
        for _ in range(52):
            droplet(petal(rng.uniform(.66,1),rng.uniform(-.73,.74)),rng.uniform(.004,.028))
        for u,r in [[(.238,.029),(.591,.033)],[(-.08,.022),(.249,.014)],[(-.221,.065),(.178,.026)]][k]:
            x,y,z = petal(1,u)
            # A liquid bridge, pinched under gravity, opens onto the underside of the petal.
            profile = [(0,-2.79),(.36,-2.727),(.697,-2.52),(.915,-2.18),(.962,-1.81),
                       (.875,-1.44),(.516,-.873),(.247,-.476),(.174,-.267),(.206,-.142),
                       (.334,-.051),(.436,0),(.352,.075),(0,.106)]
            drop = lathe(spline(profile,4),48)
            s.mesh(f"Canopy drop {k} {u}",drop,water,(x,y,z-.164*r),scale=r)


    stream = Mesh()
    mist = s.material("Mist",(.14,.208,.316),.53,emissive=[.08,.219,.34])
    ray = s.material("Glint",(.35,.37,.25),.38,emissive=[.46,.645,.614])
    for i in range(470):
        x,y,z = rng.uniform(-2.6,6.5),rng.uniform(-1.9,1.95),rng.uniform(-5.4,-1.34)
        h = rng.uniform(.084,.637)
        stream.join(tube([(x,y,z),(x-.176*h,y+h,z)],rng.uniform(.0011,.004),4),slot=rng.choice([0,0,0,1]))
    s.mesh("Rain beyond the petal",stream,[mist,ray])


def impact(s,water,droplet):
    # A thin, continuous annular sheet rises out of a shallow pool. Each jet
    # carries a bead on its rim and sheds smaller drops along the same tangent.
    rng = Random(355)
    x,z = -1.405,-.039
    y = leaf_y(x,z)
    jets = [(tau*(i+.19*rng.random())/15, rng.uniform(.04,.169),rng.uniform(.047,.113))
            for i in range(15)]
    def rim(a,t):
        sharp = sum(h*max(0,1-abs((a-angle+pi)%tau-pi)/(3*width))**4 for angle,h,width in jets)
        r = .206+.069*t*t+.03*t*sin(4*a)+.02*cos(3*a)+.64*sharp*t**4
        xx,zz = x+r*cos(a)+.035*t, z+r*sin(a)
        base = leaf_y(xx,zz)-.012
        height = (.175+.042*sin(3*a+.5)+.026*cos(5*a))*t+sharp*t**4
        return xx,base+height,zz
    wall = Mesh()
    lines = []
    for k in range(16):
        t = k/15
        lines.append([rim(tau*i/288,t) for i in range(288)])
    for k in range(15,-1,-1):
        t = k/15
        line = []
        for i,(xx,yy,zz) in enumerate(lines[k]):
            a = tau*i/288
            w = .005+.018*(1-t)**2
            line.append((xx-w*cos(a),yy,zz-w*sin(a)))
        lines.append(line)
    ids = wall.grid(lines,closed_u=True,flip=True)
    for i in range(len(ids[0])):
        j = (i+1)%len(ids[0])
        wall.face((ids[0][i],ids[0][j],ids[-1][j],ids[-1][i]))
    for a,h,_ in jets:
        pt = rim(a,1)
        droplet(pt,.011+rng.random()*.012)
        for j in range(rng.randint(2,5)):
            d = .084+j*.056+rng.uniform(-.04,.04)
            droplet(add(pt,(d*cos(a),d*(.92+h*3.4)-.76*d*d,d*sin(a))),rng.uniform(.005,.022))
    for j in range(72):
        a,r = rng.uniform(0,tau),rng.uniform(.21,.54)
        droplet((x+r*cos(a),y+r*rng.uniform(.65,1.46),z+r*sin(a)),rng.uniform(.002,.009))
    # A rebound jet rises through the broken annulus.
    stream = [(.0,0),(.119,.006),(.103,.025),(.081,.033),(.048,.072),(.032,.121),
              (.022,.17),(.018,.208),(.026,.242),(.032,.261),(.029,.276),(.012,.29),(0,.292)]
    spire = lathe(spline(stream,3),48).bend(lambda u,v,w:(u+.062*v,v,w+.086*v))
    wall.join(spire,(x,y-.01,z))
    droplet((x+.021,y+.357,z+.032),.041)
    droplet((x+.034,y+.426,z+.038),.008)
    s.mesh("Crown",wall,water)
    pool = Mesh()
    for j in range(3):
        p = []
        for i in range(128):
            a = tau*i/128
            xx,zz = x+(.324+j*.058)*cos(a),z+(.324+j*.058)*sin(a)
            p.append((xx,leaf_y(xx,zz)-.003,zz))
        pool.join(tube(p,.012-.002*j,8,closed=True))
    s.mesh("Outrunning ripples",pool,water)
