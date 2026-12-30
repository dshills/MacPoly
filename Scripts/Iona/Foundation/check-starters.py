"""Compare the four native portrait launches against local MCP and script hosts."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

expected = {
    "kenji": "d4b4b7393f1e6093cfbddbaa4f908b8621fe591d3e4d58f6297d67bdf690947c",
    "evan": "f8ee1dd6cbedc8fa1940c28f015cde0c91ae39cda7bce2e579e5abae807bb3cf",
    "amara": "45f235ea7e711c41ecfe6635abc279c6fe3f91fe977816c6b83f094eb5483fa9",
    "priya": "9df17103e17a0b8c70d3bac979c8153b7f4400be95e73ac3144ee3ae290b81cb",
}


if sys.argv[3:] == ["--contact"]:
    expected = {
        "kenji": "370dc83a0d7cac5c7508687fb04c6afd35c723295b83efa698bd888d9ee99b92",
        "amara": "65403ce42139ad306b62e680cc8c6997beac4cbce4259165c18c9d799e165ab2",
        "priya": "145a79be158fb23bcd15d2bc4847a2cc54e12d456f2d2cc617a8dcc86a46942e",
        "evan": "c24b3723351c43b16250da05a0cb6e14c36099ad488e4b8242a6dba5b624c81f",
    }
elif sys.argv[3:] == ["--detail"]:
    expected = {
        "amara": "ccda83faefb260ca32d7502968ab7f087850d9f9e16e839fb25f2b3f72b55eaa",
        "evan": "b9fb0cb50e19169322ed75e7c9133407184d3f508f31fc984d80794c0c31306c",
        "kenji": "9cdec42b27b78c444c269a1e2b4f95229a41834a0dfb38cf79df08512cde66f7",
        "priya": "ba492099aa9cffb90c54860dee80242e6b7b2946d40e43b7cd5d37f072e8f09c",
    }
elif sys.argv[3:]:
    raise SystemExit("Expected an optional --contact or --detail")


def mcp(cli):
    with subprocess.Popen([cli, "mcp", "--all-tools"], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, text=True) as server:
        sequence = 0

        def request(method, params):
            nonlocal sequence
            sequence += 1
            message = dict(method=method, params=params, jsonrpc="2.0")
            if method != "notifications/initialized":
                message["id"] = sequence
            print(json.dumps(message), file=server.stdin, flush=True)
            if "id" in message:
                for line in server.stdout:
                    reply = json.loads(line)
                    if reply.get("id") == sequence:
                        assert "result" in reply, str(reply)[:300]
                        return reply["result"]
                raise RuntimeError("Server closed before responding")

        def new(name):
            return request("tools/call", dict(name="scene_new", arguments=dict(template=name)))

        try:
            request("initialize", dict(protocolVersion="2025-03-26", capabilities={},
                                       clientInfo=dict(name="StudioStarters", version="1")))
            request("notifications/initialized", {})
            tools = request("tools/list", {})["tools"]
            schema = next(t for t in tools if t["name"] == "scene_new")["inputSchema"]
            assert set(expected) <= set(schema["properties"]["template"]["enum"])
            seen = set()
            for name, digest in expected.items():
                reply = new(name)
                assert not reply.get("isError"), str(reply)[:300]
                result = reply.get("structuredContent") or json.loads(reply["content"][0]["text"])
                assert result["template"] == name and result["semanticHash"] == digest
                assert result["documentID"] not in seen
                seen.add(result["documentID"])
                print("PASS MCP", name, digest, flush=True)
            before = request("resources/read", {"uri": "macpoly://scene/summary"})
            assert new("unknown").get("isError")
            assert before == request("resources/read", {"uri": "macpoly://scene/summary"})
            print("PASS MCP refusal leaves scene intact")
        finally:
            server.stdin.close()


def scripts(cli):
    with tempfile.TemporaryDirectory() as tmp:
        script = Path(tmp) / "starter.py"
        script.write_text('''import macpoly
with macpoly.script("Portrait", needs=["material.read"]) as scene:
    names = {item["name"] for item in scene.materials_list()["materials"]}
    assert {"Cornea", "Pupil", "Sclera", "Tear film"} <= names
''')
        base = [cli, "script", "run", script, "--libraries", Path(__file__).resolve().parents[2],
                "--allow", "material.read", "--json"]
        for name, digest in expected.items():
            data = json.loads(subprocess.check_output(base + ["--template", name, "--preview"]))
            assert data["status"] == "ok" and data["documentHash"] == digest, str(data)[:300]
            print("PASS script", name, digest, flush=True)
        saved = Path(tmp) / "rejected.macpoly"
        for args in [["--template", "unknown"], ["--template", "kenji", "--project", "source.macpoly"]]:
            bad = subprocess.run(base + args + ["--output", saved], capture_output=True)
            assert bad.returncode and not saved.exists()
        print("PASS script refusal leaves no output")


if __name__ == "__main__":
    mode = sys.argv[1]
    if mode == "native":
        report = Path(sys.argv[2]).read_text()
        for name, digest in expected.items():
            assert any(line.startswith("PASS " + name.title() + " ") and line.endswith(digest)
                       for line in report.splitlines()), name
        print("PASS all native portrait fingerprints")
    else:
        {"mcp": mcp, "scripts": scripts}[mode](Path(sys.argv[2]).resolve())
