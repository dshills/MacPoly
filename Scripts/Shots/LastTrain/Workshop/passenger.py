# A single winter commuter, walking away with a commuter bag.
X=-.203;Z=-2.697
def q(x,y,z):return (x+X,y,z+Z)
def tapered(pts,r,k):
    path([q(*p) for p in pts],r,k,14)
def stitch(pts,r,k):
    path([q(*p) for p in pts],r,k,6)
def cloth(rows,k):
    def pt(row,a):
        x,y,z,w,h=rows[row]
        b=a+.24*sin(row*.61)
        f=1+(.027*sin(7*b)+.015*sin(13*b)+.034*cos(9*a-.46*row))*(1+.67*(row<3))
        return q(x+cos(a)*w*f,y+.009*sin(a*5+row),z+sin(a)*h*f)
    m.grid([[pt(i,tau*j/48) for j in range(48)] for i in range(len(rows))],closed_u=True,slot=k,flip=True)
# Straight shin sweeps. Trailing heel is lifted and the toe stays on the road.
for d in [-1,1]:
    ankle=(.091*d,.106 if d==1 else .171,-d*.269)
    knee=(.092*d,.536 if d==1 else .534,-.269 if d==1 else .029)
    hip=(.093*d,.951,-.035*d)
    pts=[mix(ankle,knee,t) for t in [.002,.106,.165,.258,.49,.63,.841,1]]+[mix(knee,hip,t) for t in [.174,.374,.69,1]]
    tapered(pts,[.057,.066,.072,.064,.076,.075,.071,.073,.085,.091,.112,.12],denim)
    for t in [.189,.217,.318]:
        x,y,z=mix(ankle,knee,t)
        rr=.068 if t>.23 else .07
        m.join(torus(rr,.004,27,5,wool),q(x,y,z),(0 if d>0 else -28,0,0))
    for t in [0,.095,.222]:
        x,y,z=mix(ankle,knee,t)
        for e in [-1,1]:
            ball(q(x+e*.042,y,z-.049),.0058,steel)
    a=0 if d==1 else -27
    def shoe(x,y,z):return q(*add(ankle,rotate((x,y,z),(a,0,0))))
    B(*shoe(0,-.084,-.048),.111,.04,.259,rubber,.013,(a,0,0))
    for j in range(6):B(*shoe(0,-.103,-.137+j*.038),.096,.008,.016,wool,.002,(a,0,0))
    m.join(sphere(.063,22,14,wool),shoe(0,-.048,-.052),rot=(a,0,0),scale=(.876,.79,1.965))
    B(*shoe(0,-.062,-.048),.105,.04,.235,wool,.018,(a,0,0))
    ball(shoe(0,-.006,.005),.067,wool,(.84,1.246,.987),16)
    tapered([(ankle[0],ankle[1]-.041,ankle[2]+.004),ankle,mix(ankle,knee,.115),mix(ankle,knee,.202)],[.06,.067,.064,.071],wool)
    for j in range(3):
        B(*shoe(0,-.096,.057-j*.019),.089,.02,.014,wool,.002,(a,0,0))
def local(p):return q(*p)
# Raglan shell, panel seams and a placket that follows the torso
rows=[(-.039,.565,.032,.261,.217),(-.034,.608,.029,.26,.207),(-.03,.737,.011,.239,.185),(-.014,.892,.004,.208,.163),(-.013,.967,-.003,.185,.152),(-.011,1.015,-.014,.184,.147),(-.009,1.058,-.021,.19,.152),(-.002,1.159,-.04,.207,.166),(.008,1.267,-.056,.211,.182),(.005,1.359,-.073,.242,.183),(.004,1.406,-.079,.229,.171),(.006,1.439,-.087,.185,.145),(.006,1.476,-.09,.105,.123),(.006,1.486,-.09,.075,.079)]
def shell(t,a,extra=0):
    x,y,z,w,d=curveknots(rows,t)
    v=a+.092*sin(t*7+2*a)
    folds=.0065*sin(9*v+1.7*sin(7*t))+.0037*cos(15*a-8*t)+.0021*cos(23*a+7*sin(3*t))
    folds+=.009*sin(6*a+t*49+sin(a*4))*exp(-((t-.462)/.12)**2)+.0042*sin(6*a+74*t)*exp(-((t-.68)/.139)**2)
    r=extra+folds*(.28+.96*min(1,abs(t-.86)*4))
    return q(x+(w+r)*cos(a),y+.005*sin(a*4+5*t),z+(d+r)*sin(a))
m.grid([[shell(t,j*tau/112) for j in range(112)] for t in span(97)],closed_u=True,slot=raincoat,flip=True)
def patch(fn,t0,t1,k,cols=6,rows=44):
    m.grid([[fn(lerp(t0,t1,t),u) for u in span(cols)] for t in span(rows)],slot=k,flip=True)
def button(pos,r=.0107):
    ball(pos,r,cuff,(1.17,1.17,.62),18)
    ball(add(pos,(0,0,-.0046)),r,steel,(.906,.906,.427),20)
    ball(add(pos,(0,0,-.0077)),r,brass,(.7,.7,.25),18)
def foldover(t,u):
    return shell(t,-pi/2-.106+u*.267+.02*cos(3*t),.0038+.002*sin(pi*u))
patch(foldover,.003,.91,facing)
for i in [0,1]:
    sew([foldover(.003+.907*t,i) for t in span(94)],.0015,cuff)
    thread([foldover(.003+.907*t,abs(i-.078)) for t in span(181)],.00055,cord)
for t in [.112,.194,.275,.461,.537,.61,.687,.773]:
    button(foldover(t,.55))
def waist(t,u):
    return shell(t,(u-.25)*tau,.008+.0019*sin(54*t+7*u))
patch(waist,.336,.405,facing,108,10)
for t in [.342,.399]:
    sew([waist(t,u) for u in span(106)],.0018,cuff)
    thread([waist(t,u) for u in span(236)],.00052,cord)
for d in [-1,1]:
    for j in range(2):
        sew([shell(.008+.895*t,-pi/2+d*(.891+.16*sin(5*t)+j*.025),.001) for t in span(109)],.0012,facing)
    def vent(t,u):return shell(t,-pi/2+d*(.555+(t-.195)*2.66+.141*u),.0039)
    patch(vent,.181,.291,facing)
    for e in (0.,1.):sew([vent(.181+.11*t,e) for t in span(39)],.0025,cuff)
    def yoke(t,u):return shell(t,-pi/2+d*(.157+u*1.63),.005+.003*sin(pi*u)-.003*t)
    patch(yoke,.62,.912,raincoat,33)
    for t in [.621,.632]:
        sew([yoke(t,u) for u in span(80)],.0015,facing)
    thread([yoke(.629,u) for u in span(66)],.0006,cord)
    button(yoke(.648,.12),.008)
arm=sleeve([(.118,1.371,-.078,.059),(.191,1.361,-.079,.086),(.233,1.307,-.091,.081),(.266,1.208,-.119,.077),(.297,1.128,-.148,.075),(.298,1.109,-.181,.071),(.275,1.152,-.215,.071),(.248,1.22,-.228,.06),(.222,1.303,-.211,.051)],local,raincoat,1,.0069)
carry=sleeve([(-.11,1.386,-.075,.047),(-.18,1.366,-.064,.083),(-.222,1.316,-.042,.079),(-.254,1.218,-.009,.071),(-.275,1.136,.016,.068),(-.28,1.074,.025,.072),(-.298,.992,.019,.064),(-.308,.909,.022,.062),(-.316,.843,.02,.053)],local,raincoat,-1,.009)
for surf in [arm,carry]:
    for a in (.18,3.27):
        sew([surf(t*.84+.024,a+.15*sin(5*t),.0009) for t in span(72)],.0014,facing)
    for theta in [1.51,4.51]:
        thread([surf(.061+t*.756,theta+.226*t,.00152) for t in span(112)],.00058,cord)
    for _ in range(61):
        t=U(.11,.375);a=U(-pi,pi)
        bead(surf(t,a,.001),U(.00045,.00149),drop,(1,1.37,1))
# Raglan seams under the cowl
for sign in [-1,1]:
    def rag(t,d):
        return shell(.62+.242*t,-pi/2+sign*(.972-.381*t+d),.0069)
    for d in [-.024,.024]:
        sew([rag(t,d) for t in span(49)],.00105,facing)
    thread([rag(t,0) for t in span(61)],.0006,cord)
    for _ in range(44):
        a=U(.33,1.61)
        t=U(.68,.848)
        bead(shell(t,-pi/2+sign*a,.0066),U(.00058,.00156),drop,(1,1.49,1))
baghand()
B(*q(-.324,.565,.025),.152,.313,.396,hide,.042,(0,6,-3))
B(*q(-.314,.587,.217),.145,.089,.019,brass,.008,(0,6,-3))
# Folded wool muffler with rib knit and narrow woven stripes
def neck(t,a,h=0):
    rad=.069+.078*sin(pi*(t*.87+.09))+.007*sin(6*pi*t+1.28*sin(2*a-2*t)+a)+.004*sin(4*a+7*t)+h
    y=1.373+.150*t+.013*sin(a+.53+1.78*t)+.004*sin(a*3+2*t)
    return q(.004+rad*1.12*cos(a),y,-.093+rad*sin(a))
m.grid([[neck(t,tau*i/108) for i in range(108)] for t in span(64)],closed_u=True,slot=merino,flip=True)
for t in [.087,.145,.729,.78,.875,.89,.984]:
    sew([neck(t,tau*u,.00058) for u in span(124)],.00147 if t==.875 else .00094,hem if t in [.875,.145,.89] else wool)
for i in range(307):
    a=tau*i/307
    sew([neck(t,a+.037*sin(t*3+a),.00009) for t in span(27)],.000424,merino,4)
# Handle, zipper, folded corner seams, brass hardware and rectangular shoulder strap.
for sign in [-1,1]:
    for k in range(2):
        stitch([(-.323+sign*(.056+k*.003),.673,.208),(-.321+sign*(.062+k*.002),.511,.219),(-.32+sign*.055,.431,.221)],.0014,cord)
    m.join(torus(.017,.0035,20,6,steel),q(-.329,.71,.021+sign*.127),(90,0,0))
for i in range(19):
    ball(q(-.307,.687,.249-i*.002),.00136,steel,n=6)
# Ribbed lacquered umbrella with a slight tilt.
def axis(p):return q(*add((.135,2.192,-.169),rotate(p,(5.75,0,2.59))))
grip(axis)
rod(axis((0,-.885,0)),axis((0,.087,0)),.008,brass,14)
rod(axis((0,-.388,0)),axis((0,-.308,0)),.016,iron,18)
for h in [-.31,-.315,-.348]:
    rod(axis((0,h,0)),axis((0,h+.002,0)),.018,steel,22)
ball(axis((0,.041,0)),.034,iron,(1,1.77,1))
def canopy(i,s,t):
    a=tau*(i+s)/24
    r=t*.768*(1-.012*sin(pi*s))
    return axis((r*cos(a),-.108*t-.233*t**2-.018*sin(pi*s)*t**1.29-.0054*sin(8*pi*s+3*t)*t**3,r*sin(a)))
for i in range(24):
    m.grid([[canopy(i,j,t) for j in span(7)] for t in span(18)],slot=silk if i%4 else dusk)
    path([canopy(i,0,t) for t in span(18)],.0024,rust)
    path([canopy(i,s,1) for s in span(7)],.0036,brass)
    rod(axis((0,-.332,0)),canopy(i,0,.674),.0027,iron)
    ball(canopy(i,0,1),.008,brass,n=6)
    path([canopy(i,s,.941) for s in span(10)],.00105,rust)
    for f in range(5):
        r=U(.0011,.003)
        ball(canopy(i,rand(),1),r,drop,(1,1+rand()*2.8,1),n=7)
for j in range(895):
    i=rng.randrange(24);s=rand();t=rand()**.52
    ball(canopy(i,s,t),U(.001,.0036),zinc,n=6)
def turn(x,y,z):return add((X,0,Z),rotate((x-X,y,z-Z),(0,124,0)))
m.bend(turn)
cast.append(dict(who='Priya',location=turn(*q(.008,1.647,-.101)),angles=[1,-9,-3],scale=1.027))
finish('Street - Red umbrella')

# A tucked knot and the fine wet strands coming loose under the canopy
headmark=cast[-1]
def hairpt(x,y,z):return add(headmark['location'],rotate(mul((x,y,z),headmark['scale']),headmark['angles']))
ball(hairpt(.018,.086,-.102),.052,hair,(1.08,.968,.928),30)
for j in range(147):
    a=j*2.3999
    r=U(.046,.055)
    path([hairpt(.018+r*cos(a+2*t)*sin(pi*t),.085+r*sin(a+2*t)*sin(pi*t),-.102+r*cos(pi*t)) for t in span(16)],U(.00042,.0013),pick([hair,brown,hair,hair]),5)
for sign in (-1,1):
    for j in range(35):
        a=U(0,tau); S=U(.855,1.09); l=U(.097,.218);b=U(-.016,.009);k=U(-.011,.009)
        def wisp(t):
            return hairpt(sign*(.044+.034*(1-exp(-6*t))+.007*sin(t*7.4)+k*t+.004*sin(9*t+a)),.089*S-(l+.025)*t,.027+.015*sin(pi*t)+b*t-.021*t*t+.0055*sin(a+9*t))
        path([wisp(t) for t in span(17)],[.000068+.00026*(1-t) for t in span(17)],pick([hair,hair,hair,brown]),4)
    if sign<0:continue
    ball(hairpt(sign*.076,-.03,.008),.0044,steel,n=14)
    path([hairpt(sign*(.076+.007*cos(tau*t)),-.035+.011*sin(tau*t),.01+.002*cos(tau*t)) for t in span(24)],.00102,steel,7)
    ball(hairpt(sign*.076,-.048,.01),.0038,brass,(1,1.44,1),12)
finish('Street - Knot and loose strands')
