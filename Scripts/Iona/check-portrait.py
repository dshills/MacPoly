"""Check the edited Iona portrait through local MCP and scripting against PortraitCheck's result."""
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

EDITS = {"Jaw contour": .7, "Nose projection": .9, "Lip projection": .6}


def verify(cli, project, photos=False):
    with subprocess.Popen([cli, "mcp", "--file", project, "--all-tools"], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, text=True) as server:
        serial = 0

        def ask(method, params, notice=False):
            nonlocal serial
            serial += 1
            data = dict(jsonrpc="2.0", method=method, params=params)
            if not notice:
                data["id"] = serial
            print(json.dumps(data), file=server.stdin, flush=True)
            if notice:
                return
            for line in server.stdout:
                response = json.loads(line)
                if response.get("id") == serial:
                    assert "result" in response, str(response)[:400]
                    return response["result"]
            raise RuntimeError("MacPoly closed unexpectedly")

        def call(name, **params):
            result = ask("tools/call", dict(name="character_studio_" + name, arguments=params))
            assert not result.get("isError"), str(result)[:500]
            return result.get("structuredContent") or json.loads(result["content"][0]["text"])

        def weights():
            data = call("inspect", character="Iona")
            return data["state"]["face"]["cranialDepthMM"], {key["name"]: key["weight"] for key in data["state"]["shapeKeys"] if key["name"] in EDITS}

        try:
            ask("initialize", dict(protocolVersion="2025-03-26", capabilities={},
                                   clientInfo=dict(name="Iona", version="1")))
            ask("notifications/initialized", {}, True)
            if photos:
                for invalid in (dict(frontPhoto="Front"), dict(frontPhoto="Side", profilePhoto="Front"),
                                dict(frontPhoto="Front", profilePhoto="Missing")):
                    bad = ask("tools/call", dict(name="character_studio_review", arguments=dict(character="Iona", **invalid)))
                    assert bad.get("isError")
                review = call("review", character="Iona", frontPhoto="Front", profilePhoto="Side")
                assert "photoFit" not in review["before"]["face"]
                assert len(review["after"]["face"]["photoFit"]) == 4
                assert "photoFit" not in call("inspect", character="Iona")["state"]["face"]
                applied = call("apply", checkpoint=review["checkpoint"], accept=True)
                assert call("inspect", character="Iona")["state"]["face"]["photoFit"] == review["after"]["face"]["photoFit"]
                return applied["semanticHash"]
            before = weights()
            assert abs(before[0] - 189.3791411514164) < 1e-8
            assert before[1] == {"Jaw contour": 1, "Nose projection": 1, "Lip projection": .2}
            for depth in (183.9, 210.1, "wrong"):
                denied = ask("tools/call", dict(name="character_studio_review",
                             arguments=dict(character="Iona", cranialDepthMM=depth, weights=EDITS)))
                assert denied.get("isError")
            invalid = ask("tools/call", dict(name="character_studio_review",
                          arguments=dict(character="Iona", weights={"Lip projection": 1.2})))
            assert invalid.get("isError")
            review = call("review", character="Iona", cranialDepthMM=202.5, weights=EDITS)
            assert weights() == before
            result = call("apply", checkpoint=review["checkpoint"], accept=True)
            assert weights() == (202.5, EDITS)
            return result["semanticHash"]
        finally:
            server.stdin.close()


def compare(cli, source, native, photos=False):
    scripts = Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(dir=native.parent) as folder:
        path = Path(folder)
        project = shutil.copytree(source, path / "mcp.macpoly")
        digest = verify(cli, project, photos)
        code = path / "portrait.py"
        settings = 'front_photo="Front", profile_photo="Side"' if photos else f'cranial_depth_mm=202.5, weights={EDITS!r}'
        code.write_text('import macpoly\nwith macpoly.script("Iona", needs=["tools.run"]) as scene:\n'
                        f'    scene.tools.character_studio_edit(character="Iona", {settings})\n')
        saved = path / "script.macpoly"
        output = subprocess.check_output([cli, "script", "run", code, "--project", project, "--output", saved,
                                          "--libraries", scripts, "--allow", "tools.run", "--json"])
        assert json.loads(output)["documentHash"] == digest
        def inventory(package):
            return json.loads((package / "manifest.json").read_text())["inventory"]

        if photos:
            def portrait(package):
                scene = json.loads((package / "scene.json").read_text())
                return next(o for o in scene["objects"] if o["name"] == "Iona")
            assert portrait(native) == portrait(saved)
        else:
            assert inventory(native) == inventory(saved)
        print("Matching scene and weights", digest)


if __name__ == "__main__":
    photos = sys.argv[-1] == "--photos"
    compare(*(Path(arg).resolve() for arg in sys.argv[1:4]), photos=photos)
