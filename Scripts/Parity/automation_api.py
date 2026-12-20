"""Q31 deterministic native operator probe via CLI, MCP and the typed Python client."""
from pathlib import Path
import json
import subprocess
import sys
from uuid import UUID
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Python"))
from macpoly import Client, Mesh, Transaction, AutomationError

binary, source, work = (Path(arg).resolve() for arg in sys.argv[1:])
work.mkdir()
client = Client(binary)
caps = client.run(source, Transaction().call("capabilities"))
if "mesh.add" not in caps.results[0]["operations"]:
    raise ValueError("No bulk geometry API")
tx = Transaction("Build panel", document_id=caps.document_id, revision=caps.revision)
obj = tx.add("Panel", object_id=UUID("fe92ba4c-dc95-422d-9057-3dba66eecdeb"),
             mesh_id=UUID("77f451c7-f12f-4fa4-83ef-5fb0129dd9e2"))
tx.transform(obj, translation=(1,2,3), scale=(1,1,0.2)).select([obj])
payload = tx.payload()
request = work / "transaction.json"
request.write_bytes(payload)
preview = client.run(source, tx, preview=True)
result = client.run(source, tx, output=work / "python.macpoly")
cli = json.loads(subprocess.check_output([binary,"automate", source, "--request", request,
                                         "--output", work/"cli.macpoly","--json"]))
calls = [("automation_run", {"request":payload.decode()}), ("scene_history", {}),
         ("scene_undo", {}), ("scene_redo", {})]
messages = [json.dumps({"jsonrpc":"2.0","method":"tools/call","id":index,
                       "params":{"name":name, "arguments":args}}) for index,(name,args) in enumerate(calls, 1)]
raw = subprocess.check_output([binary,"mcp","--file",source],input=("\n".join(messages)+"\n").encode(), timeout=45)
replies = [json.loads(line)["result"] for line in raw.splitlines()]
if any(item["isError"] for item in replies):
    raise ValueError(replies)
mcp, history, undo, redo = [json.loads(row["content"][0]["text"]) for row in replies]
if mcp != cli["result"]["reply"] or history["undoCount"] != 1 or history["undoActionName"] != tx.label:
    raise ValueError("Inconsistent command reply or history boundary")
if len({result.semantic_hash, preview.semantic_hash, cli["documentHash"], redo["semanticHash"]}) != 1:
    raise ValueError("Semantic output mismatch")
if undo["semanticHash"] != caps.semantic_hash or not preview.preview or result.undo_steps != 1:
    raise ValueError("Source or undo history mismatch")
for op in ["network.connect","file.open","python.eval"]:
    try:
        client.run(source,Transaction().call(op))
        raise ValueError("Unscoped operation accepted")
    except AutomationError as error:
        if error.code != 3:
            raise
mesh = Mesh([(0,0,0),(1,0,0),(0,1,0)], [(0,1,2)])
tx = Transaction("Triangle")
tri = tx.add("Triangle",mesh=mesh)
client.run(source,tx,output=work/"triangle.macpoly")
if client.mesh(work/"triangle.macpoly",tri) != mesh:
    raise ValueError("Mesh bulk transfer differs")
report = {"hash": result.semantic_hash, "source":caps.semantic_hash, "history":history,
          "events":result.events, "operators":caps.results[0]["operations"]}
(work/"report.json").write_text(json.dumps(report,indent=2))
print("Q31 CLI/MCP/Python edit, one-step undo, bulk geometry and permission denials verified")
