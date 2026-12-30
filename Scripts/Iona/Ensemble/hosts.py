"""Exercise a locally built CLI and its generated Python client on disposable portraits."""
import argparse
from contextlib import contextmanager
import json
from pathlib import Path
import subprocess

LIBRARIES = Path(__file__).resolve().parents[2]
STARTERS = ("kenji", "evan", "amara", "priya")
SCRIPT = '''import macpoly

with macpoly.script("Fit walking body", needs=["tools.run"]) as scene:
    result = scene.tools.character_studio_add(portrait="Head II").result
    assert "checkpoint" not in result
    actor = scene.tools.character_studio_inspect(character=result["characterID"]).result
    assert result["after"] == actor["state"]
    assert result["portraitID"] in [part["objectID"] for part in actor["parts"]]
    assert result["clipID"] in [clip["clipID"] for clip in actor["clips"]]
'''


@contextmanager
def connection(cli):
    with subprocess.Popen([cli, "mcp", "--all-tools"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          text=True) as server:
        serial = 0

        def request(method, params):
            nonlocal serial
            serial += 1
            msg = dict(jsonrpc="2.0", method=method, params=params)
            if method != "notifications/initialized":
                msg["id"] = serial
            print(json.dumps(msg), file=server.stdin, flush=True)
            if "id" in msg:
                for line in server.stdout:
                    reply = json.loads(line)
                    if reply.get("id") == serial:
                        assert "result" in reply, str(reply)[:400]
                        return reply["result"]
                raise RuntimeError("MCP server closed before replying")

        def call(name, /, *, refuse=False, **settings):
            reply = request("tools/call", dict(name=name, arguments=settings))
            assert bool(reply.get("isError")) == refuse, (name, str(reply)[:400])
            return reply.get("structuredContent") or json.loads(reply["content"][0]["text"])

        try:
            request("initialize", dict(protocolVersion="2025-03-26", capabilities={},
                                       clientInfo=dict(name="StudioEnsemble", version="1")))
            request("notifications/initialized", {})
            yield call
        finally:
            server.stdin.close()


EXPECTED_KEYS = 57


def head(call, match):
    found = call("scene_inspect", match=match)["objects"]
    item, = [obj for obj in found if obj["id"] == match or obj["name"] == match]
    assert len(item["shapeKeys"]) == EXPECTED_KEYS
    if EXPECTED_KEYS == 66:
        assert sum(k["name"] == "Lid contact" for k in item["shapeKeys"]) == 1
    return item


def check_body(call, original, carrier):
    bound = head(call, original["id"])
    def keys(obj):
        return [(k["id"], k["name"], k["weight"]) for k in obj["shapeKeys"]]
    assert keys(bound) == keys(original)
    assert bound["skinBinding"]["weightedVertexCount"] == bound["vertexCount"]
    actor = call("character_studio_inspect", character=carrier)
    assert bound["skinBinding"]["skeletonID"] == actor["skeletonID"]
    assert any(part["objectID"] == bound["id"] for part in actor["parts"])
    assert any(part["kind"] == "garment" for part in actor["parts"])
    assert any(take["lastFrame"] > take["firstFrame"] for take in actor["clips"])
    return actor


def exercise(cli, call, name, directory, script):
    before = call("scene_new", template=name)["semanticHash"]
    original = head(call, "Head II")
    assert "skinBinding" not in original
    args = dict(portrait=original["id"])
    call("character_studio_review_add", portrait="Front", refuse=True)
    if name == "kenji":
        stale = call("character_studio_review_add", **args)
        call("object_rename", object="Front", newName="Moved on")
        refusal = call("character_studio_apply", checkpoint=stale["checkpoint"], accept=True, refuse=True)
        assert refusal["code"] == "DOCUMENT_CHANGED", refusal
        assert call("scene_undo")["semanticHash"] == before
    plan = call("character_studio_review_add", **args)
    assert plan["semanticHash"] == before and not plan["applied"]
    assert plan["portraitID"] == original["id"] and plan["translation"] == [0, 0, 0]
    token = plan["checkpoint"]
    call("character_studio_apply", checkpoint=token, accept=False, refuse=True)
    result = call("character_studio_apply", checkpoint=token, accept=True)
    assert result["characterID"] == plan["characterID"] and result["previousHash"] == before
    call("character_studio_apply", checkpoint=token, accept=True, refuse=True)
    inspected = check_body(call, original, result["characterID"])
    assert plan["after"] == inspected["state"]
    assert plan["clipID"] in [clip["clipID"] for clip in inspected["clips"]]
    call("character_studio_review_add", **args, refuse=True)
    assert call("scene_undo")["semanticHash"] == before
    assert call("scene_redo")["semanticHash"] == result["semanticHash"]
    print("PASS MCP", name, "review, binding, refusal, one undo and redo", flush=True)

    dest = directory / (name + ".macpoly")
    cmd = [cli, "script", "run", script, "--libraries", LIBRARIES, "--allow", "tools.run",
           "--template", name, "--output", dest, "--json"]
    run = subprocess.run(cmd, capture_output=True, text=True)
    assert run.returncode == 0, (run.stdout[:500], run.stderr[:500])
    record = json.loads(run.stdout)
    assert record["status"] == "ok"
    reopened = call("scene_open", path=str(dest))
    assert not reopened["requiresRepair"] and reopened["semanticHash"] == record["documentHash"]
    figure, = call("character_studio_inspect")["characters"]
    saved = check_body(call, original, figure["characterID"])
    assert saved["state"]["measurements"] == inspected["state"]["measurements"]
    assert sorted(x["kind"] for x in saved["parts"]) == sorted(x["kind"] for x in inspected["parts"])
    print("PASS Python", name, f"reopen, {EXPECTED_KEYS} keys, matching body measurements and parts", dest, flush=True)


def legacy(cli, call, path, folder):
    source = call("scene_open", path=str(path.resolve()))
    assert not source["requiresRepair"]
    iona, = [o for o in call("scene_inspect", match="Iona")["objects"] if o["name"] == "Iona"]
    assert "skinBinding" in iona
    refusal = call("character_studio_review_add", portrait=iona["id"], refuse=True)
    assert refusal["code"] == "CHARACTER_REFUSED", refusal
    assert call("scene_inspect")["semanticHash"] == source["semanticHash"]
    script = folder / "RejectLegacy.py"
    script.write_text('''import macpoly
with macpoly.script("Legacy check", needs=["tools.run"]) as scene:
    scene.tools.character_studio_add(portrait="Iona")
''')
    rejected = folder / "Rejected.macpoly"
    result = subprocess.run([cli, "script", "run", script, "--libraries", LIBRARIES, "--allow", "tools.run",
                             "--project", path.resolve(), "--output", rejected, "--json"],
                            capture_output=True, text=True)
    assert result.returncode != 0 and not rejected.exists()
    details = json.loads(result.stdout)
    assert details["status"] == "error" and details["errors"], details
    assert refusal["message"].split(".")[0] in result.stderr, result.stderr[-500:]
    print("PASS legacy Iona refused in both hosts without modification", refusal["message"], flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("output", type=Path, help="Fresh output directory")
    parser.add_argument("names", nargs="*", help="Optional subset of kenji evan amara priya")
    parser.add_argument("--legacy", type=Path, help="Optional legacy Iona.macpoly project")
    parser.add_argument("--contact", action="store_true", help="Require the animated contact kits")
    options = parser.parse_args()
    if options.contact:
        EXPECTED_KEYS = 66
    names = options.names or STARTERS
    if not set(names) <= set(STARTERS):
        parser.error("Unknown starter")
    folder = options.output.resolve()
    folder.mkdir(parents=True, exist_ok=False)
    script = folder / "Assemble.py"
    script.write_text(SCRIPT)
    cli = options.cli.resolve()
    with connection(cli) as call:
        for name in names:
            exercise(cli, call, name, folder, script)
        if options.legacy:
            legacy(cli, call, options.legacy, folder)
