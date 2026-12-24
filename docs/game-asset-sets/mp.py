"""Small headless MCP client for MacPoly, clean environment."""
import subprocess, json, os, base64, time
S='/private/tmp/claude-501/s/481263011198/scratchpad'
CLI=S+'/App.app/Contents/Helpers/macpoly'
ENV={k:os.environ[k] for k in('HOME','PATH','TMPDIR') if k in os.environ}
class MP:
    def __init__(s,file=None):
        s.log=[]; s.n=0
        s.p=subprocess.Popen([CLI,'mcp','--all-tools']+(['--file',file] if file else []),stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=open(S+'/try/err.log','a'),text=True,env=ENV)
        s.send('initialize',protocolVersion='2025-03-26',capabilities={},clientInfo={'name':'try','version':'1'})
    def send(s,m,**p):
        s.n+=1; s.p.stdin.write(json.dumps(dict(jsonrpc='2.0',id=s.n,method=m,params=p))+'\n'); s.p.stdin.flush()
        while True:
            l=s.p.stdout.readline()
            if not l: raise RuntimeError('server ended')
            r=json.loads(l)
            if r.get('id')==s.n: return r.get('result') or r
    def call(s,tool,ok=True,png=None,**a):
        t=time.time(); r=s.send('tools/call',name=tool,arguments=a); dt=time.time()-t
        text=next((c['text'] for c in r.get('content',[]) if c['type']=='text'),json.dumps(r))
        err=r.get('isError',True) if 'content' in r else True
        s.log.append((tool,err,round(dt,2)))
        if err:
            print('REFUSED',tool,text[:500])
            if ok: raise SystemExit(1)
        for c in r.get('content',[]):
            if c['type']=='image' and png: open(png,'wb').write(base64.b64decode(c['data']))
        try: return json.loads(text)
        except Exception: return text
