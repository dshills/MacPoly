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
            match = [m for m in json.loads(ask("resources/read", {"uri":"macpoly://scene/summary"})["contents"][0]["text"])["materials"] if m["name"]=="Complexion"]
            assert len(match)==1
            return match[0]
        original = look()
        settings = {"roughness":0.86,"subsurface":0.57,"skinDetail":0.75}
        def request(values):
            op = {"op":"material.set","materialID":original["id"],"settings":values}
            return json.dumps({"version":1,"commands":[op]})
        bad = ask("tools/call", dict(name="automation_run",arguments={"request":request(dict(settings, skinDetail=2.1))}))
        assert bad.get("isError") and look()==original
        call("automation_run",request=request(settings))
        assert look()==dict(original,**settings)
        call("scene_undo")
        assert look()==original
        call("scene_redo")
        assert look()==dict(original,**settings)
        call("scene_undo")
        print("MCP refusal, material edit, undo and redo passed",original["id"],settings)
    finally:
        server.stdin.close()
