"""Exercise actual modifier edits in Blender and verify the returned graph in MacPoly."""
import hashlib
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import sys


NODES = {"Spiral": "Group Output", "Ivy": "Group Output", "Cable": "Group Output", "Scatter": "Stones", "Fence": "Posts", "Tower": "Window for Every Cell"}
CHANGES = {"Spiral": {"count": 24, "sweep": -720., "radius": 1.5, "rise": .2, "spread": .1,
                      "start": 90., "size": .5, "facing": False},
           "Ivy": {"leaf-spacing": .1, "leaf-lean": 20., "taper": .3, "seed": 42, "leaf-spiral": 137.5},
           "Cable": {"leaves": True, "thickness": .05, "leaf-spacing": .4},
           "Scatter": {"count": 120, "clearance": 1.2, "smallest": .1, "largest": .15},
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
            if name != "Spiral":
                assert len(obj.data.vertices) > 0
            counts[name] = sum(i.is_instance and i.parent == obj for i in graph.object_instances)
        return counts

    assert bpy.data.objects["Ivy"].modifiers[0].node_group == bpy.data.objects["Cable"].modifiers[0].node_group
    before = measure()
    assert before["Cable"] == 0
    def section():
        cable = bpy.data.objects["Cable"].evaluated_get(bpy.context.evaluated_depsgraph_get())
        # Straight four-metre path along X, profile perpendicular to X.
        verts = cable.data.vertices
        return [max(math.hypot(p.co.y, p.co.z) for p in verts if abs(p.co.x - x) < 1.e-4)
                for x in [min(p.co.x for p in verts), max(p.co.x for p in verts)]]
    assert all(math.isclose(a, b, abs_tol=.0001) for a, b in zip(section(), [.04, .02])), section()
    for name, edits in CHANGES.items():
        obj = bpy.data.objects[name]
        modifier, = [m for m in obj.modifiers if m.type == "NODES"]
        slots = json.loads(modifier.node_group["mp_interface"])
        for key, value in edits.items():
            modifier.properties.inputs[slots[key]]["value"] = value
        obj.update_tag()
    after = measure()
    assert all(before[k] != after[k] for k in NODES)
    assert before["Spiral"] == 16 and after["Spiral"] == 24
    assert after["Fence"] == 11 and after["Tower"] == 84
    assert math.isclose(bpy.data.objects["Tower"].dimensions.z, 24.14, abs_tol=1e-4)
    (root / "Blender.json").write_text(json.dumps([before, after]))
    spiral = bpy.data.objects["Spiral"]
    tree = spiral.modifiers[0].node_group
    group = next(n for n in tree.nodes if n.type == "GROUP_INPUT")
    group.name = "Artist controls"
    group.location.x -= 40
    alternative = bpy.data.scenes.new("Alternative")
    alternative.collection.objects.link(spiral)  # Sharing one object is safe.
    bpy.ops.wm.save_as_mainfile(filepath=str(root / "Edited.blend"))

    copy = spiral.copy()
    alternative.collection.objects.link(copy)
    slots = json.loads(tree["mp_interface"])
    copy.modifiers[0].properties.inputs[slots["count"]]["value"] = 8
    bpy.ops.wm.save_as_mainfile(filepath=str(root / "Duplicate.blend"))
    bpy.data.objects.remove(copy, do_unlink=True)

    # Swap two compatible inputs while leaving all slider IDs unchanged.
    outputs = {socket.identifier: socket for socket in group.outputs}
    radius, rise = outputs[slots["radius"]], outputs[slots["rise"]]
    a, b = radius.links[0].to_socket, rise.links[0].to_socket
    tree.links.new(radius, b)
    tree.links.new(rise, a)
    bpy.ops.wm.save_as_mainfile(filepath=str(root / "Swapped.blend"))


def fixture(call, source):
    call("scene_new", template="empty")
    call("object_add_primitive", kind="plane", name="Scatter", width=12, depth=8)
    call("object_add_primitive", kind="cube", name="Obstacle")
    call("object_add_primitive", kind="cube", name="Fence", translation=[0, 0, 4])
    call("object_add_primitive", kind="cube", name="Spiral", translation=[8, 0, 0])
    call("geo_nodes_apply_starter", object="Spiral", starter="radial")
    call("building_add", name="Tower", floors=3, position=[0, 0, -10])
    call("geo_nodes_apply_starter", object="Fence", starter="fence")
    call("geo_nodes_apply_starter", object="Scatter", starter="scatterAvoiding", source="Obstacle")
    for i, name in enumerate(["Ivy", "Cable"]):
        call("object_add_primitive", kind="cube", name=name, translation=[0, 0, 6+i])
        call("geo_nodes_apply_starter", object=name, starter="vine")
    call("geo_nodes_set_inputs", object="Cable", values={"leaves": False})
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
    # The six-object path bypasses the original radial graph for staging.
    # Export it alone too, exercising the field interpreter on the CLI worker.
    with bridge.macpoly(cli) as call:
        call("scene_new", template="empty")
        call("object_add_primitive", kind="cube", name="Host")
        call("geo_nodes_apply_starter", object="Host", starter="radial")
        call("scene_save", path=str(root / "Host.macpoly"))
        count = call("geo_nodes_spreadsheet", object="Host", node="Spiral", domain="instance", limit=1)["total"]
        call("export_glb", outputPath=str(root / "Host.glb"), allowLoss=["all"])
        with (root / "Host.glb").open("rb") as glb:
            glb.seek(12)
            size, chunk = struct.unpack("<I4s", glb.read(8))
            assert chunk == b"JSON"
            nodes = json.loads(glb.read(size))["nodes"]
            assert sum("mesh" in node for node in nodes) == count == 16
    old, new = root / "Original.macpoly", root / "Returned.macpoly"
    with bridge.macpoly(cli) as call:
        fixture(call, old)
        original, before = snapshot(call, old)
        # Both retain their starter interfaces. A grouped attribute would
        # disappear when the bridge stages just the original radial shape.
        call("geo_nodes_edit_graph", object="Spiral", steps=[
            {"do": "add", "kind": "storeValue", "name": "Stamp",
             "settings": {"name": "heat", "on": "face", "value": .375}},
            {"do": "connect", "from": "Shape", "to": "Stamp"},
            {"do": "connect", "from": "Stamp", "to": "Face Outward", "toSocket": "Instance"}])
        call("geo_group_create", object="Spiral", nodes=["Stamp"], name="Fired")
        call("geo_group_create", object="Tower", nodes=["Window for Every Cell"], name="Nested Window")
        grouped = root / "Grouped.macpoly"
        call("scene_save", path=str(grouped))
    def fingerprint():
        return {f: hashlib.sha256(f.read_bytes()).digest() for f in old.rglob("*") if f.is_file()}
    prior = fingerprint()
    command = [sys.executable, bridge.__file__, "--cli", cli, "--blender", blender]
    subprocess.run(command + [old, root / "Original.blend"], check=True)
    subprocess.run([blender, "--background", "--factory-startup", "--disable-autoexec",
                    "--python-exit-code", "1", "--python", script, "--", root], check=True)
    edited = ["--edited", root / "Edited.blend"]
    for name in ("Spiral", "Tower"):
        for suffix, args in [(".blend", []), (".macpoly", edited)]:
            dest = root / (name + suffix)
            run = subprocess.run(command + [grouped, dest, "--object", name] + args, capture_output=True, text=True)
            assert run.returncode and not dest.exists(), dest
            assert f"geometry_bridge.py: error: Unsupported Geometry Nodes groups on {name}" in run.stderr, run.stderr
    print("PASS grouped radial and nested building refused both ways")
    subprocess.run(command + [old, new] + edited, check=True)
    with bridge.macpoly(cli) as call:
        returned, after = snapshot(call, new)
    assert after["Cable"] == 11 and after["Ivy"] == 41
    assert [before, after] == json.loads((root / "Blender.json").read_text())
    for name, inputs in CHANGES.items():
        source, result = original[name], returned[name]
        assert (source["graphID"], source["links"]) == (result["graphID"], result["links"])
        assert [n["id"] for n in source["nodes"]] == [n["id"] for n in result["nodes"]]
        values = {i["id"]: i["value"] for i in source["inputs"]}
        for entry in result["inputs"]:
            key = entry["id"]
            if key in inputs:
                if entry["kind"] == "bool":
                    assert entry["value"] is inputs[key]
                else:
                    assert math.isclose(entry["value"], inputs[key], rel_tol=1e-6)
            else:
                assert entry["value"] == values[key]
    for name, source, scene, reason in [
            ("Stale", new, "Edited", "Source revision differs"),
            ("Duplicate", old, "Duplicate", "More than one object uses the MacPoly ID for Spiral"),
            ("Swapped", old, "Swapped", "The Geometry Nodes connections changed on Spiral")]:
        refused = root / f"{name}.macpoly"
        attempt = subprocess.run(command + [source, refused, "--edited", root / f"{scene}.blend"],
                                 capture_output=True, text=True)
        assert attempt.returncode and not refused.exists(), name
        # The app reads the argparse message, not the Blender traceback.
        assert f"geometry_bridge.py: error: {reason}" in attempt.stderr, attempt.stderr
    assert prior == fingerprint()
    print("Blender and MacPoly", before, "→", after, "• original unchanged • stale, duplicate and rewired edits refused")


if __name__ == "__main__":
    if "bpy" in sys.modules:
        edit_in_blender(Path(sys.argv[-1]))
    else:
        check(Path(sys.argv[1]).resolve())
