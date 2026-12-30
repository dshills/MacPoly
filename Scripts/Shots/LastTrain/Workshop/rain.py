# Small arcs around isolated drops on the wet ground, broken by rough patches
for i in range(193):
    x=U(-2.328,2.322);z=U(-10.4,5.7)
    if (x+.74)**2+(z-3.23)**2<.185:continue
    radius=U(.009,.079)
    a=U(0,tau)
    for j in range(pick([1,1,2,3])):
        rr=radius+j*.014
        sector=U(.36,.98)*tau
        path([(x+rr*cos(a+t*sector),.00049+.00081*sin(19*t+i),z+rr*sin(a+t*sector)) for t in span(17)],.00074,glass,4)
    if i%3==0:
        for j in range(6):
            b=j*tau/6
            rod((x+.012*cos(b),.001,z+.012*sin(b)),(x+.019*cos(b),U(.006,.028),z+.019*sin(b)),.0008,zinc,4)
for i in range(11900):
    x=U(-2.633,2.633);y=U(.052,11.5);z=U(-16.6,4.77)
    if y<1.97 and (x+.38)**2+(z+2.72)**2<.54:continue
    L=U(.024,.142)
    k=pick([zinc,blue,glass,zinc,iron,drizzle,drizzle])
    if 1.15<y<1.989 and any(abs(x-.507+(6.30-z)*a)<.129 for a in (.592,.647,.504,.09)):continue
    rod((x,y,z),(x+.109*L,y+L,z-.053*L),U(.00047,.00148),k,3)
finish('Midnight - Rain')
