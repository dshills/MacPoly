# Elevated line, open underpass and backlit stop beyond.
for x in [-4.8,4.8]:
    B(x,2.46,-19.5,1.6,5.39,5.3,wall[1],.075)
    B(x,4.9,-19.21,2.91,.84,5.37,wall[2],.061)
    for z in [-20,-18,-17.2]:
        B(x,2.57,z,2.03,4.46,.21,wall[2])
for z in [-17.38,-19.1,-21.1]:
    B(0,5.014,z,25,1.14,.26,iron)
    for y in [4.43,5.533]:B(0,y,z,26,.134,.53,wall[3])
    for i in range(-13,14):
        B(.896*i,5,z+.16,.067,1.125,.091,zinc)
        for y in [4.601,5.41]:
            ball((.896*i,y,z+.213),.037,iron)
B(0,5.562,-19,32,.123,5.14,ink)
for i in range(4):rod((-9,4.66+i*.14,-17.064),(9,4.66+i*.14,-17.064),.047,iron)
for x in [-2.78,-1.19,1.19,2.78]:
    B(x,4.233,-19.4,.272,.138,4.824,fluor)
    B(x,4.378,-17.174,.59,.124,.184,iron)
B(0,4.98,-16.887,6.92,.87,.201,ink)
billboard('station',-1.661,4.989,-16.72,3.35,.676,0,2)
billboard('last',1.734,4.989,-16.72,3.19,.674,0,3)
# Concrete service arcade at far end.
for i in range(-14,15):
    x=i*.785
    B(x,2.46,-28,.779,5.03,.91,pick([fluor,aqua,white,white]))
    B(x-.344,2.47,-27.53,.073,5.01,.183,iron)
    B(x,1.23,-27.52,.781,.027,.149,iron)
    if i%5==3:B(x,1.798,-27.28,.307,4.891,.554,ink)
    if i%4==1:B(x,.671,-25.427,.18,1.45,.246,yellow)
for i in range(9):
    B(0,.06+.129*i,-23.2-.397*i,18,.128,.41,wall[3])
    B(0,.113+.129*i,-22.984-.397*i,18,.024,.042,fluor)
for i in range(6):
    B(0,.007,-12.65-.692*i,4.72,.006,.341,mark)
finish('Transit - South entrance')
for car in range(-1,2):
    x=car*16.61+2.97
    B(x,7.24,-19.39,16.41,3.026,2.92,iron,.21)
    B(x,7.37,-17.916,16.261,2.457,.144,zinc,.05)
    B(x,6.486,-17.829,16.255,.226,.037,jade)
    B(x,6.311,-17.823,16.25,.063,.04,aqua)
    B(x,8.428,-17.827,16.24,.115,.03,red)
    B(x,8.711,-19.311,13.925,.436,1.721,iron,.077)
    for j in range(10):
        xx=x+1.569*(j-4.5)
        if j%3==0:
            B(xx,7.22,-17.813,1.543,2.471,.098,iron,.036)
            for d in [-1,1]:
                B(xx+d*.349,7.215,-17.744,.676,2.43,.062,zinc)
                B(xx+d*.349,7.565,-17.703,.464,1.113,.028,white,.013)
                B(xx+d*.348,6.494,-17.7,.672,.223,.058,jade)
        else:
            B(xx,7.552,-17.847,1.494,1.411,.16,rubber,.067)
            B(xx,7.552,-17.743,1.39,1.283,.067,pick([white,sodium,white]),.026)
            B(xx,7.99,-17.703,1.41,.049,.044,ink)
            B(xx,8.109,-17.699,1.327,.052,.029,white)
            for k in range(rng.randint(1,4)):
                xx1=xx+U(-.486,.486);yy=U(7.21,7.715)
                ball((xx1,yy,-17.618),.112,iron,(.857,1.17,.63))
                ball((xx1,yy-.363,-17.617),.166,iron,(1.24,1.619,.57))
                rod((xx1,yy-.14,-17.617),(xx1,yy-.196,-17.617),.066,iron)
                if k%2:
                    rod((xx1-.168,yy-.241,-17.617),(xx1-.264,yy-.098,-17.615),.048,iron)
                    rod((xx1-.264,yy-.098,-17.615),(xx1-.247,yy+.188,-17.613),.035,iron)
            for disp in [-.383,0,.383]:
                rod((xx+disp,7.982,-17.669),(xx+disp,7.841,-17.668),.009,iron)
                m.join(torus(.052,.009,12,5,iron),(xx+disp,7.795,-17.661),(90,0,0))
            B(xx,6.86,-17.48,1.461,.129,.026,zinc)
for j in range(41):
    B((j-20)*.475,6.114,-17.293,.032,1.091,.045,iron)
B(0,6.665,-17.295,31,.072,.063,iron)
for i in range(5):rod((-13,9.23+i*.25,-18-.41*i),(14,9.23+i*.25,-18-.41*i),.021,ink)
finish('Transit - Last train')
# Cylindrical transmission tower and a broken red halo
for j in range(46):
    y=12+j*.72
    r=3.34-.028*j
    cyl(-.93,y,-35.1,r,.741,blackglass,44)
    if j%4==0:cyl(-.93,y,-35.1,r+.055,.045,blue,48)
    for i in range(-8,9):
        a=i*.167
        B(-.93+r*sin(a),y+.361,-35.1+r*cos(a),.272,.443,.096,pick([glass,iron,dim,fluor,blue,glass]),0,(0,degrees(a),0))
for i in range(3):
    rr=2.91-.165*i
    path([(.067+rr*cos(t*tau*.91+.45),20.044+rr*sin(t*tau*.91+.45),-30.5) for t in span(112)],.057,tubeRed,7)
for j in range(23):
    y=(j-11)*.207
    w=sqrt(2.36**2-y*y)
    B(.067,20.044+y,-30.63,w*2,.03+.096*(j/22),.033,tubeRed)
finish('Midnight - Beacon')
