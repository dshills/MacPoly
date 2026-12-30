def curveknots(rows,u):
    j=clamp(u)*(len(rows)-1)
    i=min(len(rows)-2,int(j));t=j-i
    a,b,c,d=rows[max(0,i-1)],rows[i],rows[i+1],rows[min(len(rows)-1,i+2)]
    return tuple(y+.5*t*(z-x+t*((2*x-5*y+4*z-w)+t*(3*(y-z)+w-x))) for x,y,z,w in zip(a,b,c,d))
def sew(pts,width,k,n=6,proj=lambda p:p):
    path([proj(p) for p in pts],width,k,n)
def thread(pts,thick,k,proj=lambda p:p):
    for a,b in zip(pts,pts[1:]):
        if length(sub(a,b))<.0001:continue
        rod(proj(a),proj(mix(a,b,.62)),thick,k,5)
def bead(p,r,k,scale=(1,1,1)):ball(p,r,k,scale,16)
def sleeve(rows,proj,k,side,fold=.009):
    def section(t,a,extra=0):
        x,y,z,r=curveknots(rows,t)
        dr=unit(sub(curveknots(rows,t+.0008),curveknots(rows,t-.0008)))
        U=unit(cross(dr,(1.,0.,0.)))
        V=unit(cross(dr,U))
        fr=fold*(.12+.86*exp(-((t-.56)/.148)**2)+.55*exp(-((t-.85)/.069)**2))
        twist=29*t+.97*sin(2*a+8*t)+1.3*sin(a-5*t)
        noise=.0026*sin(8*a+8*t)+.00167*sin(13*a-13*t)+fr*(sin(twist*2)+.52*cos(twist*3.22))
        D=r+noise+extra
        return proj(add((x,y,z),add(mul(U,D*cos(a)),mul(V,D*.955*sin(a)))))
    m.grid([[section(t,j*tau/40) for j in range(40)] for t in span(58)],slot=k,closed_u=True)
    m.grid([[section(t,j*tau/40,w) for j in range(40)] for t,w in [(.87,.0001),(.872,.003),(.895,.003),(.988,.003),(1,.002),(1,-.014),(1,-.029)]],slot=facing if k==raincoat else k,closed_u=True)
    for t in [.88,.982]:
        thread([section(t,a*tau,.0034) for a in span(68)],.00051,cord)
    for j in (-1,1):
        a=side*pi/2+.045*j
        sew([section(t*.83+.042,a+.216*t,.0013) for t in span(76)],.00125,cuff)
    return section
# Tapered articulated fingers with a curved nail plate, cuticle and two joint creases
def digit(controls,proj,normal,k=warmSkin,nk=nail,detail=True):
    samples=[curveknots(controls,t) for t in span(27)]
    pts=[proj(p[:3]) for p in samples]
    rad=[p[3] for p in samples]
    m.join(tube(pts,rad,14,k))
    if not detail:return
    def framept(t,a,r=1):
        p=curveknots(controls,t)
        d=unit(sub(curveknots(controls,t+.006),curveknots(controls,t-.006)))
        l=unit(cross(d,normal))
        v=unit(cross(l,d))
        return proj(add(p,add(mul(l,r*p[3]*sin(a)),mul(v,r*p[3]*cos(a)))))
    def plate(t,u):
        return framept(.739+.216*t+.016*u*u*(1-2*t),u*(.535+.22*sin(pi*(.1+.77*t))),1.025+.024*sin(pi*t))
    for ta,tb,mat in [(0,.913,nk),(.913,1,nailTip)]:
        m.grid([[plate(lerp(ta,tb,t),2*u-1) for u in span(10)] for t in span(6)],slot=mat)
    sew([plate(.0,2*u-1) for u in span(14)],.00035,k)
    for t in [.406,.446,.676]:
        sew([framept(t+.009*sin(pi*u)+.004*cos(5*u+t*40),u*.92-.46,1.002) for u in span(10)],.000084,crease,4)
def grip(axis):
    def P(p):return axis((p[0],-.799+p[1],p[2]))
    # curved wood and ferrules
    rod(P((0,.057,0)),P((0,-.111,0)),.0132,belt,22)
    for t in (.054,.05,-.086,-.092):
        rod(P((0,t,0)),P((0,t+.003,0)),.0142,steel,20)
    sew([(.0,-.105,.0),(.0,-.133,.0),(.0,-.146,.006),(.0,-.153,.019),(.0,-.153,.03),(.0,-.148,.041),(.0,-.136,.048),(.0,-.123,.048)],.0098,belt,14,P)
    bead(P((0,-.123,.048)),.0102,steel)
    # wrist, thenar and metacarpals
    sew([(.062,-.112,.064),(.05,-.081,.049),(.039,-.059,.036),(.033,-.036,.018),(.029,-.011,.01)], [.033,.029,.028,.033,.029],warmSkin,20,P)
    bead(P((.03,.001,.004)),.029,warmSkin,(.75,1.45,.95))
    bead(P((.016,.006,.023)),.023,warmSkin,(1.01,1.49,.84))
    for j in range(4):
        y=[.031,.0087,-.011,-.0274][j];r=[.01035,.0101,.00935,.008][j]
        def f(x,dy,z,w):
            flex=[.225,.083,-.02,-.137][j]
            return (x+[.0,-.001,.0003,.0026][j],y+dy+flex*x+.056*z+j*.00045,z*(1.03-.02*j)+[.0,-.0027,-.001,.0][j],r*w)
        controls=[f(.037,-.004,.006,1.38),f(.033,-.002,-.013,1.25),f(.023,.001,-.024,1.11),f(.006,.001,-.026,.878),f(-.01,.0,-.026,1.113),f(-.022,-.001,-.015,.846),f(-.025,-.003,.001,.97),f(-.022,-.005,.012,.82),f(-.016,-.006,.020-j*.001,.737),f(-.013,-.006,.022-j*.001,.226)]
        digit(controls,P,(-1,0,.46))
        if j==2:
            for t in (.249,.263,.278):
                a,b=curveknots(controls,t),curveknots(controls,t+.019)
                rod(P(a),P(b),max(a[3],b[3])+.00068,steel,27)
    digit([(.031,-.019,.029,.021),(.011,.001,.033,.018),(-.008,.017,.035,.014),(-.023,.026,.027,.012),(-.033,.026,.014,.0118),(-.037,.019,.003,.0104),(-.038,.013,-.007,.0104),(-.037,.010,-.014,.0094),(-.036,.009,-.018,.0056),(-.035,.009,-.019,.0012)],P,(-1,.25,-.16))
def baghand():
    def P(p):return q(*add((-.324,.783,.023),p))
    bead(P((.001,.026,0)),.039,warmSkin,(.704,1.24,1.022))
    sew([(.014,.078,.002),(.002,.047,0),(.0,.02,0)],[.031,.029,.034],warmSkin,17,P)
    for j in range(4):
        z=-.032+.0201*j; r=[.0096,.0105,.0093,.0082][j]
        pts=[(-.016,.033,z,r*1.24),(-.021,.014,z,r*1.14),(-.023,-.005,z,r),(-.018,-.021,z,r*.98),(-.004,-.028,z,r*.91),(.008,-.026,z,r*.91),(.018,-.018,z,r*.83),(.023,-.009,z,.002)]
        digit(pts,P,(.9,-.5,0))
    digit([(.013,.053,-.02,.017),(.021,.035,-.04,.014),(.019,.012,-.048,.011),(.01,-.004,-.051,.01),(-.002,-.01,-.051,.004)],P,(.85,0,-.69))
    for d in [-1,1]:
        pts=[(d*.049,-.071,-.149),(d*.042,-.026,-.117),(d*.009,0,-.062),(d*.007,.002,0),(d*.008,0,.061),(d*.041,-.026,.119),(d*.05,-.073,.15)]
        sew([curveknots(pts,t) for t in span(41)],.0084,hide,12,P)
