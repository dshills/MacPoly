"""Plain low-poly geometry, as an agent would write it for mesh.add."""
import math, random, struct, base64
class Mesh:
    def __init__(s): s.v=[]; s.f=[]; s.m=[]
    def part(s,v,f,mat):
        vol=0
        for q in f:
            a=v[q[0]]
            for i in range(1,len(q)-1):
                b,c=v[q[i]],v[q[i+1]]
                vol+=a[0]*(b[1]*c[2]-b[2]*c[1])-a[1]*(b[0]*c[2]-b[2]*c[0])+a[2]*(b[0]*c[1]-b[1]*c[0])
        if vol<0: f=[q[::-1] for q in f]
        o=len(s.v); s.v+=v; s.f+=[[i+o for i in q] for q in f]
        s.m+=[mat]*len(f) if isinstance(mat,str) else mat(v,f)
        return s
    def loft(s,rings,n,mat,axis='y',turn=0,jit=0,seed=1):
        """rings: (center, a, b). A radius of 0 closes to a point."""
        r=random.Random(seed); v=[];ids=[]
        for c,a,b in rings:
            if a<=0: ids.append([len(v)]); v.append(list(c)); continue
            row=[]
            for k in range(n):
                t=2*math.pi*k/n+turn; w=1+r.uniform(-jit,jit)
                p,q=a*math.cos(t)*w,b*math.sin(t)*w
                d={'y':(p,0,q),'x':(0,p,q),'z':(p,q,0)}[axis]
                row.append(len(v)); v.append([c[i]+d[i] for i in range(3)])
            ids.append(row)
        f=[]
        for A,B in zip(ids,ids[1:]):
            for k in range(n):
                j=(k+1)%n
                if len(A)==1: f.append([A[0],B[j],B[k]])
                elif len(B)==1: f.append([A[k],A[j],B[0]])
                else: f.append([A[k],A[j],B[j],B[k]])
        if len(ids[0])>1: f.append(ids[0][::-1])
        if len(ids[-1])>1: f.append(ids[-1][:])
        return s.part(v,f,mat)
    def box(s,c,size,mat,taper=1.0,cut=0.0):
        """A box whose upright edges are cut, so it catches light."""
        x,y,z=[d/2 for d in size]; k=min(cut,x*.9,z*.9)
        def row(yy,t):
            if k: p=[(x-k,z),(x,z-k),(x,-z+k),(x-k,-z),(-x+k,-z),(-x,-z+k),(-x,z-k),(-x+k,z)]
            else: p=[(x,z),(x,-z),(-x,-z),(-x,z)]
            return [[c[0]+a*t,c[1]+yy,c[2]+b*t] for a,b in p]
        A,B=row(-y,1),row(y,taper); n=len(A); v=A+B
        f=[[i,(i+1)%n,n+(i+1)%n,n+i] for i in range(n)]+[list(range(n))[::-1],list(range(n,2*n))]
        return s.part(v,f,mat)
    def ball(s,c,r,mat,sub=1,jit=0,seed=1,squash=(1,1,1),floor=None):
        g=(1+5**.5)/2; V=[(-1,g,0),(1,g,0),(-1,-g,0),(1,-g,0),(0,-1,g),(0,1,g),(0,-1,-g),(0,1,-g),(g,0,-1),(g,0,1),(-g,0,-1),(-g,0,1)]
        F=[(0,11,5),(0,5,1),(0,1,7),(0,7,10),(0,10,11),(1,5,9),(5,11,4),(11,10,2),(10,7,6),(7,1,8),(3,9,4),(3,4,2),(3,2,6),(3,6,8),(3,8,9),(4,9,5),(2,4,11),(6,2,10),(8,6,7),(9,8,1)]
        nm=lambda p:[q/math.sqrt(sum(w*w for w in p)) for q in p]; V=[nm(p) for p in V]
        for _ in range(sub):
            mid={};G=[]
            def m(a,b):
                k=(min(a,b),max(a,b))
                if k not in mid: mid[k]=len(V); V.append(nm([(V[a][i]+V[b][i])/2 for i in range(3)]))
                return mid[k]
            for a,b,d in F:
                x,y,z=m(a,b),m(b,d),m(d,a); G+=[(a,x,z),(b,y,x),(d,z,y),(x,y,z)]
            F=G
        q=random.Random(seed); out=[]
        for p in V:
            w=r*(1+q.uniform(-jit,jit)); o=[c[i]+p[i]*w*squash[i] for i in range(3)]
            if floor is not None: o[1]=max(o[1],floor)
            out.append(o)
        return s.part(out,[list(t) for t in F],mat)
    def tris(s): return sum(len(q)-2 for q in s.f)
    def step(s,name,slots):
        used=[]
        for k in s.m:
            if k not in used: used.append(k)
        slots[name]=used; b=lambda f,x: base64.b64encode(struct.pack('<%d%s'%(len(x),f),*x)).decode()
        return dict(op='mesh.add',id=name,meshID=name+' Mesh',name=name,positions=b('d',[c for p in s.v for c in p]),
            counts=b('I',[len(q) for q in s.f]),indices=b('I',[i for q in s.f for i in q]),materials=b('I',[used.index(k) for k in s.m]))
