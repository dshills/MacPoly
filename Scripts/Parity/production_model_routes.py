"""Q11 paired duct Grid Fill through the editor controller, MCP and a Python script session."""
import argparse
from base64 import b64decode
import json
import os
from pathlib import Path
import struct
import subprocess

from fixtures import digest, write_json
from keyboard import ROOT, build_probe
from motion import mcp

OPEN_RIM = "mesh.edit gridFill: The selected edges do not go all the way around"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def request(commands):
    return "automation_run", {"request": json.dumps(dict(version=1, label="Fill ducts", commands=commands))}


def mesh_files(package):
    meshes = {file.name: digest(file) for file in (package / "meshes").glob("*.mpmesh")}
    require(len(meshes) == 2, f"Missing duct meshes in {package}")
    return meshes


def rims(cli, source):
    # Derive the client's indices independently from the endpoints in mesh.read order.
    objects = {o["name"]: o["id"] for o in json.loads((source / "scene.json").read_text())["objects"]}
    ids = [objects[f"Duct {n}"] for n in (40, 56)]
    asks = [dict(op="mesh.read", id=obj, include=["edges"]) for obj in ids]
    reply, = mcp(cli, source, [request([dict(op="capabilities"), *asks])])
    require("gridFill" in reply["results"][0]["meshOperations"], "Grid Fill missing from discovery")
    rings = []
    for n, result in zip((40, 56), reply["results"][1:], strict=True):
        edges = list(struct.iter_unpack("<II", b64decode(result["edges"], validate=True)))
        rings.append([i for i, (a, b) in enumerate(edges) if max(a, b) < n])
        require(len(rings[-1]) == n, "Expected a complete rim")
    broken = [rings[0], [i for i in rings[1] if 1 not in edges[i]]]
    require(len(broken[1]) == 54, "The second rim should lack two neighbors")
    return ids, rings, broken


def check_mcp(cli, work, source, ids, rings, broken):
    def steps(objects, edges):
        return [dict(op="mesh.edit", id=obj, operation="gridFill", edges=rim,
                     settings=dict(span=10, offset=-3, simple=False)) for obj, rim in zip(objects, edges)]

    def fill(edges):
        return request([dict(op="selection.set", ids=ids), *steps(ids, edges)])

    def save(label):
        return "scene_save", dict(path=str(work / (label + ".macpoly")), saveCopy=True)

    history = ("scene_history", {})
    selected = request([dict(op="selection.get")])
    calls = [fill(rings), history, ("scene_undo", {}), selected, fill(broken), selected, history,
             save("rollback"), ("scene_redo", {}), selected, save("mcp")]
    replies = mcp(cli, source, calls, expect_error=True)
    for i, reply in enumerate(replies):
        require(reply["isError"] == (i == 4), reply)

    def row(i):
        return json.loads(replies[i]["content"][0]["text"])

    require(row(4)["code"] == "INVALID_AUTOMATION" and OPEN_RIM in row(4)["message"], row(4))
    require([r["resultCount"] for r in row(0)["results"][1:]] == [100, 180], row(0))
    require(row(0)["undoSteps"] == row(1)["undoCount"] == 1 and row(1)["undoActionName"] == "Fill ducts", row(1))
    require(row(3)["selection"] == row(5)["selection"] and row(6)["undoCount"] == 0 and row(6)["redoCount"] == 1,
            "Failed edit changed selection or destroyed redo")
    require(row(9)["selection"] == ids, "Redo did not select the ducts")
    require(mesh_files(work / "rollback.macpoly") == mesh_files(source), "Partial MCP edit")

    # The named build_steps tool must advertise the same settings and
    # remember each object's result while the other object is filled.
    names = ["Duct 40", "Duct 56"]
    marked = steps(names, rings) + [dict(op="mesh.edit", id=obj, operation="shadeSmooth", target="result") for obj in names]
    found, _, _ = mcp(cli, source, [("build_commands", dict(names=["gridFill"])),
                                    ("build_steps", dict(steps=marked, label="Mark the patches")), save("mcp-marked")])
    tool, = found["meshOperations"]
    require(tool["name"] == "gridFill" and tool["on"] == "edge" and
            {p["name"]: p["type"] for p in tool["settings"]} == {"span": "integer", "offset": "integer", "simple": "flag"},
            tool)


def check_python(cli, work, source, rings, broken):
    path = Path(__file__).with_name("production_model_routes_client.py")
    for name in ("denied", "broken", "python", "python-marked"):
        output = work / (name + ".macpoly")
        allow = "document.read,document.edit,mesh.read" + ("" if name == "denied" else ",mesh.edit")
        run = subprocess.run([cli, "script", "run", path, "--project", source, "--output", output,
                              "--libraries", ROOT / "Scripts", "--allow", allow, "--json", "--",
                              json.dumps([name, rings, broken])],
                             capture_output=True, text=True, timeout=90)
        reply = json.loads(run.stdout)
        reason = {"denied": "mesh.edit", "broken": OPEN_RIM}.get(name)
        if reason:
            require(run.returncode == 3 and reply["status"] == "error" and not reply["outputs"] and not output.exists()
                    and reason in run.stdout + run.stderr, run)
        else:
            require(run.returncode == 0 and reply["result"]["changed"], run)


def run(derived, work):
    work.mkdir(parents=True, exist_ok=False)
    cli = derived / "Build/Products/Debug/macpoly"
    probe = build_probe(derived, work, Path(__file__).with_suffix(".swift"))
    env = dict(os.environ, MACPOLY_ISOLATED_DEFAULTS="1", MACPOLY_SIMULATE_NO_METAL="1",
               HOME=str(work), CFFIXED_USER_HOME=str(work), MACPOLY_RECOVERY_DIR=str(work / "recovery"))
    subprocess.run([probe, work], env=env, check=True, timeout=60)
    source = work / "source.macpoly"
    original = mesh_files(source)
    ids, rings, broken = rims(cli, source)
    check_mcp(cli, work, source, ids, rings, broken)
    check_python(cli, work, source, rings, broken)
    require(mesh_files(source) == original, "Changed source")
    report = {}
    for suffix in ("", "-marked"):
        expected = mesh_files(work / f"native{suffix}.macpoly")
        for route in ("mcp", "python"):
            require(mesh_files(work / f"{route}{suffix}.macpoly") == expected, f"{route}{suffix} differs from editor")
        report["marked" if suffix else "filled"] = expected
    write_json(work / "report.json", report)
    print("Editor, MCP and Python matched both meshes and 280 targeted faces. Refusals preserved the source.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path, help="New disposable directory")
    parser.add_argument("--derived-data", type=Path, default=ROOT / ".build/DerivedData")
    args = parser.parse_args()
    run(args.derived_data.resolve(), args.out.resolve())
