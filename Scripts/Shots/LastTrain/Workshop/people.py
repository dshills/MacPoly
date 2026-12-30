# Local coordinates in metres, shoulder axis along x, looking toward -Z.
def patron(origin,yaw,jacket,seated=False,job=False,scale=1,lean=0,swing=1,bag=False,parasol=False):
    def pt(x,y,z):return add(origin,mul(rotate((x,y,z),(0,yaw,0)),scale))
    def ell(p,rad,k):
        m.join(sphere(1,19,12,k),pt(*p),rot=(0,yaw,0),scale=mul(rad,scale))
    def trail(v,r,k,n=10):
        path([pt(*p) for p in v],[scale*i for i in r] if type(r)==list else r*scale,k,n)
    def weave(levels,k):
        def section(o,t):
            x,y,z,w,d=o
            S=1+.031*sin(t*6+17*y)+.021*sin(t*11-8*z)+.013*sin(14*t+y*32)
            return pt(x+w*cos(t)*S, y+.009*sin(t*3+y*31),z+d*sin(t)*S)
        if seated or job:levels=[curveknots(levels,t) for t in span(len(levels)*4)]
        m.grid([[section(o,i*tau/47) for i in range(47)] for o in levels],slot=k,closed_u=True,flip=True)
    h=.801 if seated else .914
    for d in [-1,1]:
        g=d*swing
        hip=(d*.093,h,-.025*g)
        if seated:
            knee=(d*.155,.723,-.351)
            ankle=(d*.14,.322+.083*(g>0),-.214+.146*(g>0))
        else:
            ankle=(d*.095,.104+(.031 if g<0 else 0),-.249*g)
            dist=length(sub(hip,ankle)); side=sqrt(max(.0001,.443**2-(dist/2)**2))
            knee=add(mix(hip,ankle,.506),mul(unit((0,hip[2]-ankle[2],ankle[1]-hip[1])),side))
        v=[mix(hip,knee,t) for t in [0,.22,.46,.723,.92,1]]+[mix(knee,ankle,t) for t in [.089,.32,.511,.79,.861,.934,1]]
        trail(v,[.109,.116,.107,.092,.084,.078,.075,.081,.079,.066,.073,.067,.062],denim if seated else ink,13)
        ax,ay,az=ankle
        ell((ax,ay-.046,az-.048),(.064,.063,.124),rubber)
        ell((ax,ay-.083,az-.056),(.064,.022,.137),iron)
    offset=(.272+lean if seated else .168 if job else .074)
    def body(v,w,b,f):return (.02*sin(v*6),h+v,-offset*f,w,b)
    weave([body(*row) for row in [(-.092,.191,.143,-.071),(-.05,.224,.187,-.06),(.052,.229,.175,.08),(.113,.203,.181,.128),(.168,.21,.16,.23),(.19,.193,.157,.281),(.283,.194,.164,.46),(.367,.209,.156,.597),(.425,.236,.162,.723),(.472,.235,.157,.848),(.509,.189,.141,.896),(.551,.093,.083,.965)]],jacket)
    if job:
        weave([body(.385,.237,.184,.707),body(.452,.246,.192,.803),body(.499,.206,.177,.92),body(.543,.173,.144,.986),body(.572,.104,.109,1.09),body(.581,.069,.067,1.09)],chef)
        weave([body(.529,.181,.146,.96),body(.556,.128,.131,1.04),body(.575,.103,.117,1.08),body(.589,.091,.094,1.09)],dye)
        trail([(.137,1.453,-.223),(.096,1.427,-.289),(.067,1.382,-.331),(-.002,1.293,-.309),(-.043,1.219,-.272)],.0069,dye,9)
        for i in range(3):
            ell((.087-.025*i,1.394-.049*i,-.327+.011*i),(.008,.008,.01),dye)
    if not job:ell((0,h+.552,-offset),(.068,.102,.077),face if job else wool)
    if not job:
        weave([body(.456,.22,.176,.735),body(.5,.224,.167,.746),body(.536,.199,.142,.816),body(.543,.157,.151,.883),body(.588,.11,.118,.949)],jacket)
        for d in [-1,1]:
            trail([(d*.073,h+.539,-offset*.72+.107),(d*.121,h+.464,-offset*.841+.139),(d*.21,h+.367,-offset*.644+.033)],.004,ink,6)
    hx=.024*lean;hy=h+.673-(.047 if seated else 0);hz=-offset-.053
    if job or seated:
        name,angles=('Kenji',[12,37,-3]) if job else (('Amara',[8,-29,4]) if origin[2]>0 else ('Evan',[17,-53,-3]))
        cast.append(dict(who=name,location=pt(hx,hy+.036,hz+.026),angles=angles,scale=scale))
    else:
        def head(x,y,z):
            return add((hx,hy,hz),rotate((x,y,z),(-24 if job else (-19 if seated else -7),9 if job else 0,2)))
        def hairline(pts,r,k):
            trail([head(*p) for p in pts],r,k,7)
        # Profile from chin to crown. A finer brow, ears, temples and bridge for the counter camera.
        profile=[(-.108,.017,-.071,.021),(-.102,.039,-.056,.039),(-.083,.057,-.031,.063),(-.062,.066,-.018,.077),(-.041,.069,-.014,.082),(-.017,.079,-.006,.086),(.016,.077,.001,.088),(.029,.08,.001,.095),(.056,.085,.009,.096),(.081,.083,.011,.088),(.117,.061,.013,.063),(.131,.025,.01,.033),(.136,.004,.012,.003)]
        def anatomy(a,row):
            y,w,z,l=row
            return head(w*cos(a),y,z+l*sin(a))
        m.grid([[pt(*anatomy(tau*i/32,v)) for i in range(32)] for v in profile],closed_u=True,slot=face,flip=True)
        for d in [-1,1]:
            ell(head(d*.077,-.015,.002),(.014,.031,.018),face)
            hairline([(d*.087,.005,.015),(d*.092,.009,.002),(d*.093,-.007,-.011),(d*.089,-.023,-.003)],.0034,belt)
            hairline([(d*.011,.024,-.093),(d*.034,.028,-.085),(d*.061,.017,-.068)], [.0038,.005,.0021],hair)
            hairline([(d*.016,.008,-.091),(d*.033,.006,-.085),(d*.052,.01,-.071)],.0028,hair)
            hairline([(d*.011,.005,-.09),(d*.036,.002,-.087),(d*.051,.007,-.073)],.0019,belt)
        hairline([(0,.025,-.089),(0,-.012,-.099),(0,-.029,-.114),(0,-.037,-.102)],[.006,.009,.012,.01],face)
        hairline([(-.019,-.062,-.093),(0,-.062,-.098),(.019,-.062,-.093)],.0026,hide)
        # Layer short tousled hair with a folded tenugui tied above the ear.
        ell(head(0,.056,.031),(.092,.09,.082),hair)
        for i in range(119 if seated or job else 23):
            a=i*2.399963
            da=U(.022,.41)
            H=.043-.107*max(0,sin(a)) if job else .034-.12*max(0,sin(a))
            if abs(cos(a))>.89:H=U(-.018,.026)
            def tuft(t):
                b=a+da*t
                return (.092*cos(b)*(.6+.47*sin(t*1.942)),lerp(.128,H,t),.018+.102*sin(b)*(.62+.393*sin(t*1.922)))
            hairline([tuft(t) for t in span(6)],[.004,.009,.009,.009,.007,.005,.001],pick([wool,hair,brown,hair]))
        if job:
            def wrap(a,t):
                return head(.106*cos(a),.03+.051*t+.004*sin(4*a+2*t),.011+.122*sin(a))
            m.grid([[pt(*wrap(i*tau/36,t)) for i in range(36)] for t in span(8)],closed_u=True,slot=chef,flip=True)
            for y in [.11,.81]:
                hairline([wrap(t*tau,y) for t in span(40)],.0022,indigo)
            for d in [-1,1]:
                hairline([(0,.06,.116),(.011*d,.04,.139),(.045*d,-.06,.159),(.043*d,-.11,.177)],[.017,.021,.016,.009],chef)
            hairline([(.004,-.025,-.09),(.001,-.052,-.099),(.001,-.083,-.089)],.003,hide)
            for d in [-1,1]:
                trail([(d*.078,h+.5,-offset-.119),(d*.098,h+.425,-offset-.105),(d*.149,h+.21,-offset-.043)],.015,dye)
                hairline([(d*.081,-.003,-.008),(d*.075,-.036,-.059),(d*.032,-.059,-.094)],.0025,ink)
            # Cloth face covering with a seam along the cheek.
            def mask(t,u):
                return head(.079*t,-.034-.078*u+.032*t*t-.009*(1-t*t),-.115+.068*t*t+.019*u)
            m.grid([[pt(*mask(2*t-1,u)) for t in span(22)] for u in span(9)],slot=dye)
            for u in [.086,.63,.913]:
                hairline([mask(t*2-1,u) for t in span(22)],.0021,ink)
    for d in [-1,1]:
        shoulder=(d*.175,h+.449,-offset*.81)
        if seated:
            elbow=(d*.232,1.103,-.272)
            wrist=(d*.126,1.26+(d>0)*.079,-.464)
        elif job:
            elbow=(d*.23,1.13,-.249);wrist=(d*.11,1.292,-.46)
        else:
            elbow=(d*.237,1.073,.077*d*swing)
            wrist=(d*.251,.824,.159*d*swing-.115)
            if parasol and d==1:
                elbow=(d*.228,1.036,-.102);wrist=(.134,1.261,-.264)
        hand=add(wrist,(-d*.024,-.035,-.052))
        v=[shoulder,add(shoulder,(d*.037,-.024,0)),mix(shoulder,elbow,.35),mix(shoulder,elbow,.74),mix(shoulder,elbow,.926),elbow,mix(elbow,wrist,.121),mix(elbow,wrist,.46),mix(elbow,wrist,.84),wrist]
        if not (job or seated):
            trail(v,[.083,.092,.082,.071,.076,.074,.071,.068,.055,.05],jacket,15)
            ell(hand,(.036,.041,.055),rubber)
            continue
        project=lambda p:pt(*p)
        sleeve([(*p,r) for p,r in zip(v,[.083,.092,.082,.071,.076,.074,.071,.068,.055,.047])],project,jacket,d,.0054)
        tone=warmSkin if job or origin[2]<0 else chestnut
        palm=add(wrist,(-d*.013,-.009,-.047))
        trail([add(wrist,(.0,-.011,.024)),wrist,palm,add(palm,(0,-.002,-.016))],[.03,.031,.031,.028],tone,16)
        ell(palm,(.027,.036,.038),tone)
        def fingerpt(p):return pt(*add(palm,(p[0]*d,p[1],p[2])))
        for i in range(4):
            y=.026-.017*i
            r=.0094-.00038*i
            digit([(.009,y,-.004,r*1.23),(.015,y,-.022,r*1.17),(.011,y,-.044+i*.002,r),(.001,y-.003,-.059+.003*i,r*.95),(-.015,y-.008,-.06+.003*i,r*.84),(-.028,y-.012,-.05+.003*i,r*.731),(-.029,y-.013,-.045+.003*i,.002)],fingerpt,(-1,0,-.426),tone,detail=False)
        digit([(-.014,.007,.012,.016),(-.026,.021,-.009,.014),(-.031,.025,-.024,.012),(-.026,.021,-.042,.011),(-.018,.019,-.048,.003)],fingerpt,(-1,.3,0.),tone,detail=False)
        if seated and d>0:
            for k in [-1,1]:trail([add(palm,(.036,.047,.017*k)),add(palm,(-.013,.015,-.047+.007*k)),(.016,1.199,-.551+k*.012)],.0034,wood[3],8)
    if seated or job:
        for d in [-1,1]:
            trail([(d*.127,h+.476,-offset*.716+.129),(d*.171,h+.426,-offset*.719+.111),(d*.187,h+.311,-offset*.55+.064)],.0029,wood[1] if job else ink)
        if job:
            for j in range(2):
                trail([(-.145,h+.45,-offset+.08),(-.081,h+.524,-offset+.084),(.034,h+.536,-offset+.09),(.129,h+.49,-offset+.116),(.16,h+.438,-offset+.117)],.009,dye)
            trail([(.109,h+.53,-offset-.09),(.178,h+.417,-offset-.074),(.159,h+.237,-offset-.009)],.017,dye)
    if bag:
        trail([(-.163,h+.48,-offset+.077),(-.11,h+.436,-offset*.736+.161),(.109,h+.234,.124),(.216,h+.012,.083)],.024,hide)
        B(*pt(.197,h-.043,.092),.25*scale,.237*scale,.145*scale,hide,.026,(0,yaw+34,-6))
    if parasol:
        mat=pick([indigo,iron,jade,denim])
        trail([(.122,1.181,-.283),(.143,2.108,-.153)],.011,zinc)
        def canopy(i,t):
            a=tau*i/16
            return pt(.143+.684*cos(a)*t,2.058-t*.108-t*t*.212+.106*cos(a)*t,-.16+.684*sin(a)*t)
        m.grid([[canopy(i,t) for i in range(16)] for t in span(9)],closed_u=True,slot=mat)
        for i in range(16):path([canopy(i,t) for t in span(9)],.004,rubber,4)
# Two late diners in different stages of a meal.
patron((-2.936,.034,.527),86,denim,True,lean=.032,bag=False)
patron((-2.941,.026,-1.091),104,hide,True,scale=.954,lean=-.056)
patron((-3.992,.033,-1.006),-103,chef,job=True)
finish('Noodle bar - Night shift')
for x,y,z,a,k,sc,step,b,p in [
    (-1.681,-.002,-8.446,161,indigo,.948,1,True,True),
    (1.63,-.003,-11.9,219,wood[0],1.01,-1,False,True),
    (1.236,-.002,-17.3,201,ink,.955,1,True,False),
    (2.71,.149,-22.961,183,coat,1,-1,False,False),
    (-1.83,.512,-24.342,8,iron,.928,1,True,False),
    (-1.034,.652,-24.886,164,ink,1.031,-1,False,False),
    (1.136,.263,-23.535,-19,denim,.989,1,False,False)]:
    patron((x,y,z),a,k,scale=sc,swing=step,bag=b,parasol=p)
finish('Transit - Southbound')
