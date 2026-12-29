import sys, math, json, statistics
from pathlib import Path
from statistics import mean,median
root=Path(sys.argv[1])
def measure(base,name):
    def read(angle):
        return json.loads((root/base/(name+'-'+angle+'.json')).read_text())
    a=read('Front')
    def avg(p,i): return mean(x[i] for x in p)
    def span(p,i): return max(x[i] for x in p)-min(x[i] for x in p)
    l,r=a['left'],a['right']
    D=avg(r,0)-avg(l,0)
    X,Y=avg(l+r,0),avg(l+r,1)
    H=a['edge'][8][1]-Y
    W=span(a['edge'],0)
    scale=math.sqrt((W**2+H**2+D**2)/(144**2+118**2+61**2))
    def eye(fn):return mean([fn(l),fn(r)])/scale
    vals=dict(height=H/scale,width=W/scale,eye=D/scale,ew=eye(lambda t:span(t,0)),eh=eye(lambda t:span(t,1)),tilt=eye(lambda t:t[3][1]-t[0][1]),brow=(Y-avg(a['lb']+a['rb'],1))/scale,arch=mean([t[4][1]-t[2][1] for t in [a['lb'],a['rb']]])/scale,
         nose=span(a['nose'],0)/scale,tip=(a['ridge'][3][1]-Y)/scale,base=(a['nose'][4][1]-Y)/scale,lip=(avg(a['lip'],1)-Y)/scale,lw=span(a['lip'],0)/scale,lh=(span(a['lip'],1)-span(a['mouth'],1))/scale)
    f=a['edge']
    def width(t):
        y=Y+H*t
        h=0
        for half in [f[:9],f[8:][::-1]]:
            for p,q in zip(half,half[1:]):
                if y<=q[1]:
                    h+=abs(p[0]+(y-p[1])*(q[0]-p[0])/(q[1]-p[1])-X)
                    break
        return h/scale
    for k,t in zip(['cheek','jaw','angle','chin'],[.35,.64,.8,.925]):vals[k]=width(t)
    if (root/base/(name+'-Side.json')).exists():
        s=read('Side');tr=s['trace'][0]
        x=avg(s['right'],0)*.4+s['rp'][0][0]*.6
        y=avg(s['right'],1)
        h=s['edge'][8][1]-y
        def z(t):
            i=round(y+h*t); d=round(.012*h)
            sample=[p for p in tr[i-d:i+d+1] if p>0]
            return (x-median(sample))*116/h if sample else 0
        def avgz(seq):return mean(z(t) for t in seq)
        vals.update(ridge=avgz([-.17,-.135,-.10]),bridge=avgz([.02,.06,.10]),tipZ=max(z(i/100) for i in range(18,41)),lipZ=max(z(i/100) for i in range(48,73)),chinZ=avgz([.84,.88,.92]))
    vals['outer']=mean((Y-avg([b[0],b[-1]],1))/scale for b in [a['lb'],a['rb']])
    vals['inner']=mean((Y-avg(b[2:4],1))/scale for b in [a['lb'],a['rb']])
    return vals

def targets(subject):
    f=json.loads((root/'refs'/(subject+'-Front.json')).read_text())
    g=json.loads((root/'before'/(subject+'-Front.json')).read_text())
    ref=measure('refs',subject)
    src=measure('before',subject)
    def uv(a):
        mid=lambda k,i:mean(x[i] for x in a[k])
        return [mid("left",0),mid("right",0),(mid("left",1)+mid("right",1))/2,a['edge'][8][1],mid("lip",1),a['nose'][4][1],(mid('lb',1)+mid('rb',1))/2,
            a['nose'][6][0]-a['nose'][2][0],a['lip'][7][0]-a['lip'][0][0],min(v[1] for v in a['lip']),max(v[1] for v in a['lip']),mid("lip",0)]
    if not (len(src)==len(ref) and 'chinZ' in src):raise ValueError('Need both profile views')
    delta={k:ref[k]-src[k] for k in ref}
    print(subject,' '.join(k+'%+.1f'%v for k,v in delta.items()))
    # A foreground edge ahead of the entire nose in the lower face can
    # be a curl or clothing. Do not drive either depth from that trace.
    # Keep observed values for scoring separate from the solver input.
    occluded=any(max(m['lipZ'],m['chinZ'])>=m['tipZ'] for m in (src,ref))
    if occluded:
        print(subject,'occlusion: holding both lower profile depths')
        common=(delta['ridge']+delta['bridge'])*.5
        for key in ['lipZ','chinZ']:ref[key]=src[key]+common
    path=root/'fit'/(subject+'.json')
    path.write_text(json.dumps({'occluded':occluded,'ref':ref,'src':src,'photo':uv(f),'render':uv(g)}))

if __name__=='__main__':
    for n in sys.argv[2:]:targets(n)
