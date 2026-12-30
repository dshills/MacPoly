# Small curved highlights shaped like a shop lamp and station strip for this locked lighting setup.
for mark in cast:
    who=mark['who']
    data=json.loads(Path(who+'-eyes.json').read_text())
    def at(p):return add(mark['location'],rotate(mul(p,mark['scale']),mark['angles']))
    for sign in (-1,1):
        cor=[p for p in data['Cornea'] if p[0]*sign>0]
        pupil=[p for p in data['Pupil'] if p[0]*sign>0]
        tear=[p for p in data['Tear film'] if p[0]*sign>0]
        lash=[p for p in data['Lash'] if p[0]*sign>0 and p[1]<.018]
        cx,cy=[sum(row)/len(row) for row in list(zip(*pupil))[:2]]
        def faceZ(x,y):
            nearest=sorted(((x-u)**2+(y-v)**2,z) for u,v,z in cor)[:5]
            return sum(z/(.000000025+d) for d,z in nearest)/sum(1/(.000000025+d) for d,z in nearest)
        def catchlight(x,y,w,h,k):
            def disk(t,r):
                u=cx+x+.001*r*w*cos(t)
                v=cy+y+.001*r*h*sin(t)-.105*(u-cx-x)
                return at((u,v,faceZ(u,v)+.00021))
            m.grid([[disk(tau*j/18,r) for j in range(18)] for r in (.005,.53,1)],slot=k,closed_u=True,flip=True)
        catchlight(-.00142,.00148,.764,.562,irisKey)
        catchlight(-.00246,.00142,.174,.38,irisKey)
        catchlight(.00267,.00044,.238,.527,irisFill)
        catchlight(.00233,-.00208,.372,.128,meniscus)
        for j in range(3):
            xx=cx+sign*(j-.25)*.0028
            pts=[]
            for t in span(7):
                u=xx+.0021*t
                a,b,c=max(sorted(tear,key=lambda p:abs(p[0]-u))[:8],key=lambda p:p[2])
                pts.append(at((u,b+.00012,c+.00018)))
            path(pts,[.000018+.000103*sin(t*pi) for t in span(7)],meniscus,5)
        if who=='Priya':
            for j in range(76):
                x=sign*(.020+.022*j/76+U(-.00025,.00025))
                a,y,z=min(sorted(lash,key=lambda p:abs(p[0]-x))[:7],key=lambda p:p[1])
                h=U(.00088,.00287)*(.46+.74*j/76);w=U(.00046,.0028)*sign*(j/76+.17)
                path([at((a+w*t,y+h*t*t-.00029,z+.0042*t-.0003)) for t in span(5)],[.000114,.000108,.000089,.000065,.000036,.000011],hair,4)
    finish('Street - '+who+' eye light')
