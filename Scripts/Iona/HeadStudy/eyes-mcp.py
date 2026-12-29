import json,sys,subprocess
from pathlib import Path
cli,proj,folder=sys.argv[1:4]
with subprocess.Popen([cli,'mcp','--all-tools','--file',proj],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True) as server:
    serial=0
    def ask(method,params,notice=False):
        global serial
        serial+=1
        body=dict(jsonrpc="2.0",method=method,params=params)
        if not notice:body["id"]=serial
        print(json.dumps(body),file=server.stdin,flush=True)
        if notice:return
        for line in server.stdout:
            r=json.loads(line)
            if r.get('id')==serial:
                assert "result" in r,str(r)[:500]
                return r["result"]
        raise RuntimeError("closed")
    def call(name,**args):
        r=ask("tools/call",dict(name=name,arguments=args))
        assert not r.get("isError"),str(r)[:500]
        return r.get("structuredContent") or json.loads(r["content"][0]["text"])
    try:
        ask("initialize",dict(protocolVersion="2025-03-26",capabilities={},clientInfo=dict(name="HeadStudy",version="1")))
        ask("notifications/initialized",{},True)
        def look():
            data=json.loads(ask("resources/read", {"uri":"macpoly://scene/summary"})["contents"][0]["text"])
            return {m["name"]:m for m in data["materials"]}
        original=look()
        finish={"ior":1.32,"roughness":0.12}
        optics=["Cornea"] if "Cornea" in original else ["Iris","Pupil"]
        settings={n:finish for n in optics}
        settings["Sclera"]={"baseColor":[0.84,0.84,0.84,1]}
        def request(values):
            ops=[dict(op="material.set",materialID=original[n]["id"],settings=v) for n,v in values.items()]
            return json.dumps({"version":1,"commands":ops})
        bad=ask("tools/call",dict(name="automation_run",arguments={"request":request(dict({"Sclera":settings["Sclera"]}, **{optics[0]:{"ior":0.99}}))}))
        assert bad.get("isError") and look()==original
        call("automation_run",request=request(settings))
        expected={n:dict(m,**settings.get(n,{})) for n,m in original.items()}
        assert look()==expected
        call("scene_undo")
        assert look()==original
        call("scene_redo")
        assert look()==expected
        call("scene_undo")
        print("MCP rejected partial edit, applied linked eye finish, undo and redo passed",settings)
    finally:
        server.stdin.close()
