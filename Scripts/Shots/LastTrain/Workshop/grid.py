def sag(p,q,drop,k=ink,r=.015,n=26):
    path([add(mix(p,q,t),(0,-drop*4*t*(1-t),0)) for t in span(n)],r,k,5)
def ac(d,y,z):
    x=3.045*d
    B(x,y,z,.535,.824,1.029,pick([wall[3],wall[4],iron,ivory]),.027)
    for j in [-1,1]:
        B(x,y-.461,z+.338*j,.888,.058,.064,iron)
        rod((x-.39*d,y-.46,z+.34*j),(x+.45*d,y-1.04,z+.338*j),.023,iron)
    rod((x-.294*d,y,z+.091),(x-.272*d,y,z+.091),.327,rubber,32)
    for i in range(10):
        m.join(torus(.045+i*.03,.0056,36,4,zinc),(x-.306*d,y,z+.091),(0,0,90))
    for j in range(5):
        a=j*1.257
        rod((x-.31*d,y,z+.091),(x-.31*d,y+.32*cos(a),z+.091+.32*sin(a)),.008,zinc,5)
    B(x-.276*d,y+.221,z-.351,.028,.057,.161,blue)
    for j in range(10):B(x-.271*d,y-.147+j*.027,z-.378,.015,.013,.154,ink)
for d in [-1,1]:
    for i in range(19):
        z=U(-15,2); y=pick([3.75,5.96,7.16,9.28,12.86])+U(-.208,.235)
        ac(d,y,z)
    for j in range(7):
        x=d*U(3.01,3.34);y=3.56+j*.095
        rod((x,y,3.8),(x,y,-16.21),.034,pick([iron,ink,rubber,brass]))
    for j in range(15):
        z=U(-17,2.8)
        x=3.25*d
        rod((x,0,z),(x,12,z),.044,pick([iron,zinc,rubber]))
        for h in range(4,12):cyl(x,h,z,.058,.075,iron)
    for j in ([0,2,4] if d<0 else [0,1,4]):
        z=2.8-j*3.86+(d>0)*1.11
        x=(2.85 if d>0 else 2.5)*d
        cyl(x,.01,z,.115,11.2,wall[2],16)
        for h in [2.3,3.61,4.338,5.082,6.671,7.793,8.087,8.273,8.427,9.846,10.2,10.8]:
            cyl(x,h,z,.131,.081,iron,16)
            rod((x-.228,h,z),(x+.228,h,z),.024,iron)
        for y in [5.23,7.876,10.106]:
            B(x,y,z,1.36,.095,.119,iron)
            for k in range(4):
                xx=x+(k-1.5)*.392
                for t in range(3):cyl(xx,y+.109+t*.079,z,.073,.047,ivory,9)
                sag((xx,y+.273,z),(xx,y+.273,z-7.72),U(.21,.664),rubber,.018)
        for k in range(8):
            h=U(4.5,8.5)
            a=U(-.72,.73)
            sag((x,h,z),(x+d*.866,h+a,z-U(.5,2)),U(.3,1.4),rubber,.011)
        for y in ([8.386] if d<0 else [9.063]):
            cyl(x+.251*d,y,z,.237,.872,iron)
            for k in range(8):cyl(x+.251*d,y+.093*k,z,.259,.034,zinc)
        if j%2==0:
            for k in range(5):cyl(x,.197+k*.184,z,.119,.088,yellow if k%2 else ink)
        label('street',x,1.929,z+.121,.252,.124,0,1)
    finish('Street - '+('East' if d>0 else 'West')+' services')
for j in range(8):
    z=U(-17,-.53);y=U(6.76,12.917)
    if j<4:y+=4.271
    delta=U(-2.27,2.27);droop=U(.42,1.588)
    rise=U(-1.561,2.796)
    projected=(y+.5*rise-droop-1.25)/(6.62-z-.5*delta)
    if .373 < projected < .63:
        y+=(.694-projected)*(6.62-z-.5*delta)
    for i in range(pick([1,1,2,3,4])):
        sag((-3.75,y+i*.111,z),(3.76,y+rise+i*.11,z+delta),droop+i*.061,rubber,U(.011,.023))
finish('Street - Overhead')
