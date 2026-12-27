"""Exercise the --nested-ring CLI with real Blender edits and native reopens.

Usage: MACPOLY_CLI=… python3 geometry_nested_tests.py NEW_FOLDER
"""
import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys


CASES = {
    "Dial": (dict(count=4, radius=3, rise=.25, facing=False, size=.5), .875),
    "Rotor": (dict(count=7, radius=2.7, rise=-.18, start=17, sweep=-295, spread=.13, facing=True), .61),
    "Step": (dict(count=3, radius=4, start=-45, sweep=240, size=.75), .75 + 2**-24),
}
REFUSED = {
    "name": "attribute name height_m", "domain": "Face domain", "type": "Float type",
    "default": "Marked Ring nodes changed", "transform": "object transforms", "mesh": "base mesh edits",
    "duplicate": "duplicate objects", "missing": "Store Named Attribute", "links": "Marked Ring wiring",
    "inner": "Ring nodes changed", "revision": "Source revision differs", "identity": "group identity",
    "extra": "Changed input: count", "animation": "animation or drivers", "driver": "animation or drivers",
    "interface": "Ring interface changed", "spoof": "Radial Array interface", "muted": "Ring nodes changed",
    "one-step": "Changed input: radius", "range": "inside the original range",
}


def read(path):
    return json.loads(path.read_bytes())


def single(value):
    return struct.unpack("f", struct.pack("f", value))[0]


def edit_in_blender(folder):
    import bpy
    assert bpy.app.version[:2] == (5, 3)
    name = folder.name
    inputs, edit = CASES[name]

    def load(stem):
        bpy.ops.wm.open_mainfile(filepath=str(folder / (stem + ".blend")), load_ui=False, use_scripts=False)
        obj, = bpy.data.objects
        assert obj.name == name
        return obj

    def measure(stem):
        obj = load(stem)
        mod, = obj.modifiers
        slot = json.loads(mod.node_group["mp_interface"])["size"]
        size = mod.properties.inputs[slot]["value"]
        # Interface defaults are Float32. A Blender ID property can retain
        # the edited Python double. Compare the exact saved value on return.
        if stem == "edited":
            assert size in (edit, single(edit))
        else:
            assert size == single(inputs.get("size", .32))
        mesh = obj.evaluated_get(bpy.context.evaluated_depsgraph_get()).data
        attr = mesh.attributes["height_m"]
        assert (attr.domain, attr.data_type) == ("FACE", "FLOAT")
        assert len(mesh.edges) == 12 * inputs["count"] and all(len(f.vertices) == 4 for f in mesh.polygons)
        sample = dict(size=size, vertices=[list(v.co) for v in mesh.vertices],
                      faces=[[*p.center, attr.data[p.index].value] for p in mesh.polygons])
        (folder / (stem + ".json")).write_text(json.dumps(sample, allow_nan=False))

    measure("source")
    for case in ["edited", *(REFUSED if name == "Dial" else ())]:
        obj = load("source")
        mod, = obj.modifiers
        top = mod.node_group
        ids = json.loads(top["mp_interface"])
        outer, = [n.node_tree for n in top.nodes if n.type == "GROUP"]
        ring, = [n.node_tree for n in outer.nodes if n.type == "GROUP"]
        store, = [n for n in outer.nodes if n.type == "STORE_NAMED_ATTRIBUTE"]
        settings = mod.properties.inputs
        settings[ids["size"]]["value"] = edit
        if case == "edited":
            store.label = "Measured height"
            store.location.x += 24
        elif case == "name":
            store.inputs["Name"].default_value = "other_height"
        elif case == "domain":
            store.domain = "POINT"
        elif case == "type":
            store.data_type = "INT"
        elif case == "default":
            store.inputs["Selection"].default_value = False
        elif case == "transform":
            obj.location.x = 1
        elif case == "mesh":
            obj.data.vertices[0].co.x += .25
        elif case == "duplicate":
            bpy.context.collection.objects.link(obj.copy())
        elif case == "missing":
            outer.nodes.remove(store)
        elif case == "links":
            separate = store.inputs["Value"].links[0].from_node
            outer.links.new(separate.outputs["X"], store.inputs["Value"])
            # Replacing the file's own connection record cannot authorize the change.
            outer["mp_connections"] = json.dumps([[l.from_socket.identifier, l.to_socket.identifier]
                                                   for l in outer.links])
        elif case == "inner":
            next(n for n in ring.nodes if getattr(n, "operation", None) == "COSINE").operation = "SINE"
        elif case == "revision":
            bpy.context.scene["mp_source"] = "wrong"
        elif case == "identity":
            ring["mp_group"] = "different"
        elif case == "extra":
            settings[ids["count"]]["value"] = 5
        elif case == "range":
            settings[ids["size"]]["value"] = 10.25
        elif case == "one-step":
            settings[ids["radius"]]["value"] = 3 + 2**-22
        elif case == "animation":
            obj.keyframe_insert(data_path="location", frame=1)
        elif case == "driver":
            store.inputs["Selection"].driver_add("default_value").driver.expression = "frame > 2"
        elif case == "interface":
            ring.interface.new_socket(name="Unmapped", in_out="INPUT", socket_type="NodeSocketFloat")
        elif case == "spoof":
            ids["size"], ids["radius"] = ids["radius"], ids["size"]
            top["mp_interface"] = json.dumps(ids)
        elif case == "muted":
            next(n for n in ring.nodes if n.type == "REALIZE_INSTANCES").mute = True
        else:
            raise AssertionError(case)
        obj.update_tag()
        bpy.context.view_layer.update()
        bpy.ops.wm.save_as_mainfile(filepath=str(folder / (case + ".blend")))
    measure("edited")


def field(call, name, node, axis):
    program = dict(version=1, groups=[], sockets=[], nodes=[
        dict(id="p", op="position", inputs={}, muted=False),
        dict(id="y", op=axis, inputs={"vector": "p"}, muted=False)], outputs={"value": "y"})
    call("geo_nodes_edit_fields", object=name, node=node, programJSON=json.dumps(program))


def stamp(call, name, prior, node, attr):
    call("geo_nodes_edit_graph", object=name, steps=[
        {"do": "add", "kind": "storeValue", "name": node,
         "settings": {"name": attr, "on": "face", "value": .375}},
        {"do": "connect", "from": prior, "to": node},
        {"do": "connect", "from": node, "to": "Group Output"}])


def fixture(call, source, name, values):
    call("scene_new", template="empty")
    call("object_add_primitive", kind="cube", name=name)
    call("geo_nodes_apply_starter", object=name, starter="radial")
    call("geo_nodes_set_inputs", object=name, values=values)
    call("geo_nodes_realize", object=name)
    stamp(call, name, "Realize Instances", "Stamp", "height_m")
    field(call, name, "Stamp", "y")
    call("geo_group_create", object=name, name="Ring",
         nodes=["Axis", "Copies", "Face Outward", "Spiral", "Realize Instances"])
    call("geo_group_create", object=name, name="Marked Ring", nodes=["Ring", "Stamp"])
    # A second object shares the graph but owns independent overrides.
    call("object_add_primitive", kind="cube", name="Partner")
    call("geo_nodes_share", object=name, targets=["Partner"])
    call("geo_nodes_set_inputs", object="Partner", values={"size": .2, "count": 2})
    call("scene_save", path=str(source))


def compare(call, package, name, sample):
    call("scene_open", path=str(package))
    count = CASES[name][0]["count"]
    mesh = call("mesh_points", object=name, frame=0, space="object", limit=100)
    assert mesh["vertexCount"] == len(sample["vertices"]) == 8 * count
    vertices = [[x, -z, y] for x, y, z in (p["position"] for p in mesh["points"])]
    # Inspect the outer group's output on a downstream node, never saved.
    stamp(call, name, "Marked Ring", "Readback", "probe")
    sheets = {}
    for axis in "xyz":
        field(call, name, "Readback", axis)
        page = call("geo_nodes_spreadsheet", object=name, node="Readback", domain="face", limit=100)
        assert page["total"] == len(sample["faces"]) == 6 * count
        sheets[axis] = {r["stableID"]: r["values"] for r in page["rows"]}
    faces = []
    for fid, row in sheets["y"].items():
        x, y, z = (sheets[k][fid]["value"] for k in "xyz")
        faces.append([x, -z, y, row["stored.height_m"]])

    def pairs(actual, expected):
        remaining = list(expected)
        for p in actual:
            q, = [q for q in remaining if math.dist(p[:3], q[:3]) < 1.e-5]
            remaining.remove(q)
            yield p, q
        assert not remaining

    delta = max(math.dist(p, q) for p, q in pairs(vertices, sample["vertices"]))
    heights = []
    for p, q in pairs(faces, sample["faces"]):
        assert abs(p[2] - p[3]) < 1.e-5 and abs(q[2] - q[3]) < 1.e-5
        heights.append(abs(p[3] - q[3]))
    assert max(heights) < 1.e-5
    print(f"{name} {package.stem}: {len(vertices)} vertices (max {delta:.3g}), "
          f"{len(faces)} face heights (max {max(heights):.3g})", flush=True)


def fingerprint(project):
    return {p.relative_to(project): hashlib.sha256(p.read_bytes()).digest()
            for p in project.rglob("*") if p.is_file()}


def check(root):
    script = Path(__file__).resolve()
    sys.path.insert(0, str(script.parents[1]))
    import geometry_bridge as bridge
    from geometry_animation_tests import write_scene
    cli = os.getenv("MACPOLY_CLI", "/Applications/MacPoly.app/Contents/Helpers/macpoly")
    blender = os.getenv("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender")
    root.mkdir()
    command = [sys.executable, bridge.__file__, "--cli", cli, "--blender", blender]

    def exchange(source, dest, options, edited=None, reason=None):
        args = command + [source, dest, *options]
        if edited:
            args += ["--edited", edited]
        existed = dest.exists()
        result = subprocess.run(args, capture_output=True, text=True)
        if reason:
            message = result.stderr.partition("geometry_bridge.py: error: ")[2]
            assert result.returncode and reason in message and dest.exists() == existed, (dest, result.stderr)
        else:
            assert result.returncode == 0 and dest.exists(), result.stderr + result.stdout

    for name in ("Rotor", "Step", "Dial"):
        values, _ = CASES[name]
        folder = root / name
        folder.mkdir()
        source, output = folder / "original.macpoly", folder / "returned.macpoly"
        exported, edited = folder / "source.blend", folder / "edited.blend"
        opt = ["--nested-ring", "--object", name]
        with bridge.macpoly(cli) as call:
            fixture(call, source, name, values)
        before = fingerprint(source)
        exchange(source, exported, opt)
        subprocess.run([blender, "--background", "--factory-startup", "--disable-autoexec",
                        "--python-exit-code", "1", "--python", script, "--", folder], check=True)
        exchange(source, output, opt, edited)
        scene = read(source / "scene.json")
        host = next(o for o in scene["objects"] if o["name"] == name)
        host["geometryGraph"]["inputValues"]["size"] = {"type": "float", "value": read(folder / "edited.json")["size"]}
        assert read(output / "scene.json") == scene
        assert bridge.other_members(output) == bridge.other_members(source)
        with bridge.macpoly(cli) as call:
            compare(call, source, name, read(folder / "source.json"))
            compare(call, output, name, read(folder / "edited.json"))
        if name == "Rotor":
            unchanged = folder / "no-op.macpoly"
            exchange(source, unchanged, opt, exported)
            assert read(unchanged / "scene.json") == read(source / "scene.json")
        if name == "Dial":
            sentinel = fingerprint(output)
            exchange(source, output, opt, edited, "Choose a new")
            assert sentinel == fingerprint(output)
            original_blend = exported.read_bytes()
            exchange(source, exported, opt, reason="Choose a new")
            assert exported.read_bytes() == original_blend
            for file, edit_file in [("reject.blend", None), ("reject.macpoly", edited)]:
                for options, reason in [
                    (["--object", name], "Unsupported Geometry Nodes groups"),
                    (["--nested-ring"], "exactly one --object"),
                    (opt + ["--object", "Partner"], "exactly one --object"),
                    (opt + ["--animated-copies"], "not allowed with argument")]:
                    exchange(source, folder / file, options, edit_file, reason)
            for case, reason in REFUSED.items():
                exchange(source, folder / f"reject-{case}.macpoly", opt, folder / f"{case}.blend", reason)
            print(len(REFUSED), "unsupported Blender edits refused", flush=True)
            for bad in ("field", "binding", "socket"):
                package = folder / (bad + ".macpoly")
                shutil.copytree(source, package)
                scene = read(package / "scene.json")
                for obj in scene["objects"]:
                    graph = obj["geometryGraph"]
                    ring, marked = graph["groups"]
                    if bad == "field":
                        store = next(n for n in marked["nodes"] if n["kind"] == "storeValue")
                        store["fields"]["nodes"][1]["op"] = "x"
                    elif bad == "binding":
                        size = next(i for i in ring["inputs"] if i["id"] == "size")
                        size["targets"].pop()
                    else:
                        ring["inputs"][0]["name"] = "Changed Copies"
                write_scene(package, scene)
                exchange(package, folder / "reject.blend", opt, reason="Unsupported nested ring")
                exchange(package, folder / "reject.macpoly", opt, edited, "Unsupported nested ring")
            with bridge.macpoly(cli) as call:
                call("scene_open", path=str(source))
                call("clip_create", name="Grow", fps=24, startFrame=1, endFrame=11)
                call("geo_nodes_key_input", object=name, input="size", frame=1, value=.7)
                keyed = folder / "keyed.macpoly"
                call("scene_save", path=str(keyed))
            exchange(keyed, folder / "reject.blend", opt, reason="must be static")
            exchange(keyed, folder / "reject.macpoly", opt, edited, "must be static")
            # A static control may still be read by another object's driver.
            reader = folder / "reader.macpoly"
            shutil.copytree(keyed, reader)
            scene = read(reader / "scene.json")
            animation = scene["propertyAnimation"]
            variable = animation["curves"].pop()["target"]
            partner = next(o for o in scene["objects"] if o["name"] == "Partner")
            target = dict(variable, owner=partner["id"].upper(), key="radius")
            animation["drivers"].append(dict(target=target, variables={"size": variable}, expression="size * 2"))
            write_scene(reader, scene)
            exchange(reader, folder / "reject.blend", opt, reason="must be static")
            exchange(reader, folder / "reject.macpoly", opt, edited, "must be static")
            exchange(source, folder / "reject.macpoly", ["--nested-ring", "--object", "Partner"],
                     edited, "original nested ring object")
            extra = folder / "sidecar.macpoly"
            shutil.copytree(source, extra)
            (extra / "notes.txt").write_text("preserve me")
            exchange(extra, folder / "reject.macpoly", opt, edited, "differs outside")
        assert fingerprint(source) == before
    print("PASS nested ring edits, native reopens, unchanged sources and refusal boundaries")


if __name__ == "__main__":
    if "bpy" in sys.modules:
        edit_in_blender(Path(sys.argv[-1]))
    else:
        check(Path(sys.argv[1]).resolve())
