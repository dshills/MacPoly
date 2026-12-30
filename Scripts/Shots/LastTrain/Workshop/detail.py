# Pocket doors, kick plates and reflections in front of the machines.
for i in range(5):
    zz=-2.302-i*.932
    B(2.847,1.421,zz,.012,2.56,.901,windowpane)
    B(2.862,1.415,zz+.469,.103,2.724,.052,zinc,.005)
    B(2.862,.281,zz,.11,.236,.931,iron)
    B(2.857,1.084,zz,.092,.037,.93,zinc)
    B(2.875,2.6,zz,.12,.104,.946,ink)
    if i==2 or i==3:
        dz=.374 if i==3 else -.374
        rod((2.723,.87,zz+dz),(2.723,1.37,zz+dz),.018,zinc,12)
        for y in [.87,1.37]:rod((2.724,y,zz+dz),(2.842,y,zz+dz),.018,zinc)
    if i in (0,4):
        label('poster'+str(i+2),2.833,1.623,zz+.08,.337,.624,1,1)
    for j in range(116):
        x=U(-.437,.437);y=U(.41,2.5)
        if abs(x-.08)<.227 and i in (0,4) and 1.26<y<2:continue
        w=.0017+.0058*rand()**3
        ball((2.838,y,zz+x),w,drop,(.87,1.5+rand()*1.2,1),6)
finish('Arcade - Rain on glass')
# Pots at the door, leaf clusters leaning out of the gutters and off the two little balconies.
def pot(x,y,z,r,h):
    m.join(lathe([(0,0),(.8*r,0),(.96*r,r*1.431),(1.048*r,r*1.45),(1.041*r,1.593*r),(.922*r,1.577*r),(.848*r,1.28*r),(0,r*1.252)],22,pick([rust,wall[2],wood[3]])),(x,y,z))
    for branch in range(11):
        a=tau*branch/11
        w=U(.476,1)*h
        def stem(t):
            return (x+.419*w*t**1.6*cos(a),y+r*1.279+w*(t-.511*t*t),z+.49*w*sin(a)*t)
        path([stem(t) for t in span(8)],.0046,tea,4)
        for j in range(8):
            t=.23+.099*j;theta=a+.94*(-1)**j
            D=(cos(theta),0,sin(theta));N=(-sin(theta),0,cos(theta))
            k=U(.053,.143)
            def blade(u,v):
                return add(stem(t),add(add(mul(D,k*u),mul(N,sin(u*3.14)*v*k*.328)),(0,k*(.56*u-.742*u*u+.081*abs(v)),0)))
            m.grid([[blade(a,b) for b in [-1,0,1]] for a in [.02,.39,.742,.993]],slot=pick([tea,leaves]))
for origin in [(-2.473,.129,1.698,.138,.71),(-2.347,.033,1.338,.114,.519),(-2.573,.17,-2.656,.159,.924),(2.362,.12,-6.643,.16,1.09),(-2.916,3.44,.743,.22,1.26),(-3.088,3.41,1.26,.24,1.36),(2.936,3.381,.764,.221,1.077)]:pot(*origin)
for i in range(38):
    t=U(-.67,1.81)
    aa=U(0,pi)
    a=(-2.506,2.717,t)
    path([add(a,(.012*sin(j*1.216),-.034*j-.024*rand(),.033*j*cos(aa))) for j in range(3)],.0023,zinc,4)
for sign,z in [(-1,-5.19),(1,-8.29)]:
    for j in range(5):
        t=z-.24*j
        B(3.232*sign,1.491,t,.151,2.524,.227,wood[1])
        for u in range(6):
            B(3.14*sign,.611+u*.345,t,.046,.312,.204,honey if sign<0 else fluor)
for j in range(13):
    z=-1.52-j*.767
    if j in [3,4,8,12]:continue
    B(-3.149,2.454,z,.231,.107,.449,ink)
    B(-3.15,2.386,z,.209,.046,.425,amber if j%4!=1 else white)
for i in range(72):
    x=pick([-1,1])*U(1.831,2.432)
    z=U(-5.48,3.996)
    a=U(0,tau)
    r=U(.022,.092)
    m.grid([[(x+r*(t*cos(a)+u*sin(a)*.458),.009+.009*sin(t*3.141)+.006*u*u,z+r*(t*sin(a)-u*cos(a)*.458)) for u in [-1,0,1]] for t in [-.73,0,.65]],slot=pick([wood[1],wood[2],rust,tea]))
finish('Street - Thresholds')
# A brushed steel stair rail, ticket gates and glass doors on the station landing.
for x in [-2.63,2.63]:
    for j in [0,4,8]:
        y=.119+j*.129; z=-23.2-j*.397
        rod((x,y,z),(x,y+.909,z),.031,zinc,10)
    for y in [1.031,.583]:
        rod((x,y,-23.202),(x,y+1.032,-26.377),.031,zinc,10)
for i in range(-4,5):
    x=i*1.018
    B(x,1.661,-26.893,.223,1.049,1.204,zinc,.061)
    B(x,2.206,-26.713,.234,.09,.823,iron,.012)
    B(x,2.239,-26.46,.112,.057,.188,fluor if i%3 else amber)
    B(x,1.993,-26.281,.198,.071,.042,aqua if i%3 else tubeRed)
    B(x,3.846,-26.693,.057,1.69,.063,iron)
    B(x,3.366,-26.632,.993,.034,.133,iron)
    B(x,3.803,-26.632,.993,.021,.133,iron)
for x in [-2.32,2.406]:
    billboard('city' if x<0 else 'last',x,3.372,-23.32,1.682,.451,0,2)
finish('Transit - Gates')
