import json,sys,subprocess
from pathlib import Path
cli,proj,folder=sys.argv[1:4]
scan = '--scan' in sys.argv[4:]
contact = scan or '--contact' in sys.argv[4:]
finish = contact or '--finish' in sys.argv[4:]
target = 'Scan relief' if scan else 'Brow finesse' if finish else 'Cheek compression lines'
def assert_key(keys):
    return {k["name"]:k["weight"] for k in keys}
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
        def head():
            data=call("scene_inspect",match="Head II")
            return next(o for o in data["objects"] if "shapeKeys" in o)
        obj=head()
        before=assert_key(obj["shapeKeys"]);assert len(before)==(67 if scan else 66 if contact else 65 if finish else 57)
        if contact:assert before["Lid contact"] == 0
        print(obj['name'],len(before),before[target])
        bad=ask('tools/call',dict(name='shape_key_set_weight',arguments=dict(object=obj['id'],shapeKey='Unknown shape',weight=.65)))
        assert bad.get('isError') and assert_key(head()["shapeKeys"])==before
        print("refusal passed")
        r=call("shape_key_set_weight",object=obj['id'],shapeKey=target,weight=.65)
        new=before.copy();new[target]=.65
        assert assert_key(head()["shapeKeys"])==new
        print("edit",str(r)[:300])
        call('scene_undo'); assert assert_key(head()["shapeKeys"])==before
        call('scene_redo'); assert assert_key(head()["shapeKeys"])==new
        print("undo and redo passed")
        call('scene_undo')
    finally:
        server.stdin.close()
