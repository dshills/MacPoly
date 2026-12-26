"""Exercise actual modifier edits in Blender and verify the returned graph in MacPoly."""
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import sys


NODES = {"Scatter": "Stones", "Fence": "Posts", "Tower": "Window for Every Cell"}
CHANGES = {"Scatter": {"count": 120, "clearance": 1.2, "smallest": .1, "largest": .15},
           "Fence": {"spacing": .4, "height": 1.6, "rail": .04},
           "Tower": {"floors": 6, "height": 4., "width": 16., "front": 4}}


def edit_in_blender(root):
    import bpy
    bpy.ops.wm.open_mainfile(filepath=str(root / "Original.blend"), load_ui=False, use_scripts=False)

    def measure():
        bpy.context.view_layer.update()
        graph = bpy.context.evaluated_depsgraph_get()
        counts = {}
        for name in NODES:
            obj = bpy.data.objects[name].evaluated_get(graph)
            assert len(obj.data.vertices) > 0
            counts[name] = sum(i.is_instance and i.parent == obj for i in graph.object_instances)
        return counts

    before = measure()
    for name, edits in CHANGES.items():
        obj = bpy.data.objects[name]
        modifier, = [m for m in obj.modifiers if m.type == "NODES"]
        slots = json.loads(modifier.node_group["mp_interface"])
        for key, value in edits.items():
            modifier.properties.inputs[slots[key]]["value"] = value
        obj.update_tag()
    after = measure()
    assert all(before[k] != after[k] for k in NODES)
    assert after["Fence"] == 11 and after["Tower"] == 84
    assert math.isclose(bpy.data.objects["Tower"].dimensions.z, 24.14, abs_tol=1e-4)
    (root / "Blender.json").write_text(json.dumps([before, after]))
    bpy.ops.wm.save_as_mainfile(filepath=str(root / "Edited.blend"))


def fixture(call, source):
    call("scene_new", template="empty")
    call("object_add_primitive", kind="plane", name="Scatter", width=12, depth=8)
    call("object_add_primitive", kind="cube", name="Obstacle")
    call("object_add_primitive", kind="cube", name="Fence", translation=[0, 0, 4])
    call("building_add", name="Tower", floors=3, position=[0, 0, -10])
    call("geo_nodes_apply_starter", object="Fence", starter="fence")
    call("geo_nodes_apply_starter", object="Scatter", starter="scatterAvoiding", source="Obstacle")
    call("scene_save", path=str(source))


def snapshot(call, path):
    call("scene_open", path=str(path))
    graphs, counts = {}, {}
    for obj, node in NODES.items():
        graphs[obj] = call("geo_nodes_get", object=obj)
        counts[obj] = call("geo_nodes_spreadsheet", object=obj, node=node, domain="instance", limit=1)["total"]
    return graphs, counts


def check(root):
    script = Path(__file__).resolve()
    sys.path.insert(0, str(script.parents[1]))
    import geometry_bridge as bridge
    cli = os.getenv("MACPOLY_CLI", "/Applications/MacPoly.app/Contents/Helpers/macpoly")
    blender = os.getenv("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender")
    root.mkdir()
    old, new = root / "Original.macpoly", root / "Returned.macpoly"
    with bridge.macpoly(cli) as call:
        fixture(call, old)
        original, before = snapshot(call, old)
    def fingerprint():
        return {f: hashlib.sha256(f.read_bytes()).digest() for f in old.rglob("*") if f.is_file()}
    prior = fingerprint()
    command = [sys.executable, bridge.__file__, "--cli", cli, "--blender", blender]
    subprocess.run(command + [old, root / "Original.blend"], check=True)
    subprocess.run([blender, "--background", "--factory-startup", "--disable-autoexec",
                    "--python-exit-code", "1", "--python", script, "--", root], check=True)
    edited = ["--edited", root / "Edited.blend"]
    subprocess.run(command + [old, new] + edited, check=True)
    with bridge.macpoly(cli) as call:
        returned, after = snapshot(call, new)
    assert [before, after] == json.loads((root / "Blender.json").read_text())
    for name, inputs in CHANGES.items():
        source, result = original[name], returned[name]
        assert (source["graphID"], source["links"]) == (result["graphID"], result["links"])
        assert [n["id"] for n in source["nodes"]] == [n["id"] for n in result["nodes"]]
        values = {i["id"]: i["value"] for i in source["inputs"]}
        for entry in result["inputs"]:
            key = entry["id"]
            if key in inputs:
                assert math.isclose(entry["value"], inputs[key], rel_tol=1e-6)
            else:
                assert entry["value"] == values[key]
    refused = root / "Stale.macpoly"
    stale = subprocess.run(command + [new, refused] + edited, capture_output=True, text=True)
    assert stale.returncode and not refused.exists() and "Source revision differs" in stale.stdout + stale.stderr
    assert prior == fingerprint()
    print("Blender and MacPoly", before, "→", after, "• original unchanged • stale edit refused")


if __name__ == "__main__":
    if "bpy" in sys.modules:
        edit_in_blender(Path(sys.argv[-1]))
    else:
        check(Path(sys.argv[1]).resolve())
