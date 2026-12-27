"""Black-box --animated-scale checks with Blender 5.3 and a native CLI.

Usage: MACPOLY_CLI=… python3 geometry_scale_tests.py NEW_FOLDER
"""
import json
import math
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys


# The five-key clip has spans of 2, 3, 1 and 6 frames. Denser clips also
# exercise adjacent edited keys and several keys moving by the same delta.
BASE = [(3, .375), (8, .75), (15, .625)]
EXTRA = [(5, .5), (9, .875), (4, .625), (7, 1), (11, .5)]
KEYS = {n: sorted(BASE + EXTRA[:n - 3]) for n in range(3, 9)}
FRAMES = (1, 3, 4, 5, 7, 8, 9, 11, 14, 15, 18)
SUBFRAMES = (3.5, 4.25, 5.75, 7.75, 8.25, 8.5, 9.5, 11.5)
EDITS = {
    "original": (3, {}), "edited": (3, {8: 1.125}), "decimal": (3, {8: .61}), "step": (3, {8: .75 + 2**-24}),
    "four": (4, {5: 1}), "five": (5, {}), "pair": (5, {5: 1.25, 9: .375}),
    "six": (6, {4: .5, 5: .75}), "seven": (7, {7: .61, 8: .61}),
    "eight": (8, {f: v + .125 for f, v in KEYS[8][1:-1]}),
}
BAD_BLENDS = {
    "endpoint": "endpoints", "retime": "key times", "subframe": "key times", "bezier": "linear interpolation",
    "remove": "key count", "add": "key count", "replace": "key times", "last": "endpoints",
    "range": "outside the starter range", "swapIDs": "original Copy Scale action",
    "extrapolate": "constant extrapolation", "mute": "active and unmodified", "noise": "active and unmodified",
    "fps": "24 fps", "mapping": "frame mapping", "clip": "range, 24 fps", "binding": "original Copy Scale action",
    "target": "original Copy Scale modifier socket", "extra": "original Copy Scale modifier socket",
    "driver": "drivers or NLA", "nla": "drivers or NLA", "influence": "full-weight", "slot": "action, slot",
    "slider": "Changed input: radius", "group": "Ring nodes changed", "height": "attribute name height_m",
    "treeDriver": "animation or drivers", "source": "Source revision differs", "rewire": "Marked Ring wiring",
}
BAD_SOURCES = {
    "decimalSource": "exactly as Float32", "tick": "increasing whole frames", "hold": "linear without tangents",
    "cycle": "constant extrapolation", "readDriver": "cannot transfer drivers", "writeDriver": "cannot transfer drivers",
    "owner": "exactly one curve", "slider": "exactly one curve", "twoKeys": "3 to 8 existing keys",
    "nineKeys": "3 to 8 existing keys",
    "rate": "plain 24 fps", "otherClip": "one active, editable clip", "otherCurve": "exactly one curve",
    "field": "Unsupported nested ring", "transform": "transform channels", "long": "100,000 frames",
}


def read(path):
    return json.loads(path.read_bytes())


def single(value):
    return struct.unpack("f", struct.pack("f", value))[0]


def expected_keys(case):
    count, changes = EDITS[case]
    return [(f, single(changes.get(f, v))) for f, v in KEYS[count]]


def blender_cases(root):
    import bpy
    assert bpy.app.version[:2] == (5, 3)

    def load(stem):
        bpy.ops.wm.open_mainfile(filepath=str(root / (stem + ".blend")), load_ui=False, use_scripts=False)
        obj, = bpy.data.objects
        mod, = obj.modifiers
        data = obj.animation_data
        bag = data.action.layers[0].strips[0].channelbag(data.action_slot)
        curve, = bag.fcurves
        slots = json.loads(mod.node_group["mp_interface"])
        assert curve.data_path == f'{mod.path_from_id()}.properties.inputs.{slots["size"]}.value'
        return obj, mod, slots, bag, curve

    def measure(stem):
        obj, mod, slots, bag, curve = load(stem)
        assert [(p.co.x, p.co.y) for p in curve.keyframe_points] == expected_keys(stem)
        assert all(p.interpolation == "LINEAR" for p in curve.keyframe_points)
        assert curve.extrapolation == "CONSTANT"
        samples = {}
        for frame in FRAMES + SUBFRAMES:
            bpy.context.scene.frame_set(int(frame), subframe=frame - int(frame))
            evaluated = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
            size = evaluated.modifiers[0].properties.inputs[slots["size"]]["value"]
            mesh = evaluated.data
            heights = mesh.attributes["height_m"]
            assert heights.domain == "FACE" and heights.data_type == "FLOAT"
            assert len(mesh.vertices) == 32 and len(mesh.polygons) == len(heights.data) == 24
            assert abs(size - curve.evaluate(frame)) < 1.e-6
            assert abs(size + min(v.co.z for v in mesh.vertices)) < 1.e-6
            samples[str(frame)] = dict(size=size, vertices=[list(v.co) for v in mesh.vertices],
                                       faces=[[*p.center, heights.data[p.index].value] for p in mesh.polygons])
        (root / (stem + ".json")).write_text(json.dumps(samples, allow_nan=False))

    for case in [*EDITS, *BAD_BLENDS]:
        # Mix each unsupported edit with a valid pair. No partial return is allowed.
        count, changes = EDITS.get(case, EDITS["pair"])
        obj, mod, slots, bag, curve = load(f"source-{count}")
        assert [(p.co.x, p.co.y) for p in curve.keyframe_points] == KEYS[count]
        for point in curve.keyframe_points:
            if point.co.x in changes:
                point.co_ui.y = changes[point.co.x]
        scene = bpy.context.scene
        outer, = [n.node_tree for n in mod.node_group.nodes if n.type == "GROUP"]
        inner, = [n.node_tree for n in outer.nodes if n.type == "GROUP"]
        store, = [n for n in outer.nodes if n.type == "STORE_NAMED_ATTRIBUTE"]
        late = curve.keyframe_points[-2]
        if case in EDITS:
            if changes:
                store.label = "Height in metres"
        elif case == "endpoint":
            curve.keyframe_points[0].co_ui.y += 2**-25
        elif case == "last":
            curve.keyframe_points[-1].co_ui.y += 2**-24
        elif case in ("retime", "subframe"):
            late.co_ui.x = 10 if case == "retime" else 9.5
        elif case == "bezier":
            late.interpolation = "BEZIER"
        elif case in ("remove", "add", "replace"):
            if case != "add":
                curve.keyframe_points.remove(curve.keyframe_points[2])
            if case != "remove":
                curve.keyframe_points.insert(10, 1).interpolation = "LINEAR"
        elif case == "range":
            late.co_ui.y = 10.5
        elif case == "extrapolate":
            curve.extrapolation = "LINEAR"
        elif case == "mute":
            curve.mute = True
        elif case == "noise":
            curve.modifiers.new("NOISE")
        elif case == "fps":
            scene.render.fps = 30
        elif case == "mapping":
            scene.render.frame_map_new = 150
        elif case == "clip":
            scene.frame_start = 2
        elif case == "source":
            scene["mp_source"] = "wrong"
        elif case == "binding":
            obj.animation_data.action["mp_scale"] = "wrong"
        elif case == "swapIDs":
            action = obj.animation_data.action
            binding = json.loads(action["mp_scale"])
            ids = binding[-1]
            ids[1], ids[-2] = ids[-2], ids[1]
            action["mp_scale"] = json.dumps(binding)
        elif case in ("target", "extra"):
            path = f'{mod.path_from_id()}.properties.inputs.{slots["radius"]}.value'
            if case == "target":
                curve.data_path = path
            else:
                bag.fcurves.new(path).keyframe_points.insert(1, 2)
        elif case == "driver":
            obj.driver_add("location", 0).driver.expression = "0"
        elif case == "nla":
            obj.animation_data.nla_tracks.new()
        elif case == "influence":
            obj.animation_data.action_influence = .5
        elif case == "slot":
            obj.animation_data.action_slot.name_display = "Another"
        elif case == "slider":
            mod.properties.inputs[slots["radius"]]["value"] = 9 + 2**-20
        elif case == "height":
            store.inputs["Name"].default_value = "other"
        elif case == "rewire":
            separate = store.inputs["Value"].links[0].from_node
            outer.links.new(separate.outputs["X"], store.inputs["Value"])
        elif case == "group":
            next(n for n in inner.nodes if getattr(n, "operation", None) == "COSINE").operation = "SINE"
        elif case == "treeDriver":
            store.inputs["Selection"].driver_add("default_value").driver.expression = "frame > 1"
        else:
            raise AssertionError(case)
        curve.update()
        # Deliberately save between keys. Its evaluated slider must never become a key or override.
        scene.frame_set(12)
        bpy.ops.wm.save_as_mainfile(filepath=str(root / (case + ".blend")))
        if case in EDITS:
            measure(case)


def add_observer(call, previous="Marked Ring"):
    """Read the stored face layer during actual animation, without saving the probe.

    The spreadsheet's frame argument samples simulation time, not keyed controls.
    For these axis-aligned cubes, project the face values onto three axes before
    averaging onto vertices. Each axis has exactly one contributor at each corner.
    """
    from geometry_nested_tests import stamp

    def install(name, nodes, outputs):
        program = dict(version=1, groups=[], sockets=[], nodes=nodes, outputs=outputs)
        call("geo_nodes_edit_fields", object="Dial", node=name, programJSON=json.dumps(program))

    def stored(identifier, key):
        return dict(id=identifier, op="storedValue", inputs={}, muted=False, value={"string": {"_0": key}}, key="float")

    for axis in "xyz":
        name = "Observe " + axis
        stamp(call, "Dial", previous, name, "height_" + axis)
        install(name, [stored("h", "height_m"), dict(id="n", op="normal", inputs={}, muted=False),
                       dict(id="axis", op=axis, inputs={"vector": "n"}, muted=False),
                       dict(id="weight", op="absolute", inputs={"value": "axis"}, muted=False),
                       dict(id="projection", op="multiply", inputs={"a": "h", "b": "weight"}, muted=False)],
                {"value": "projection"})
        previous = name
    call("geo_nodes_edit_graph", object="Dial", steps=[
        {"do": "add", "kind": "setPosition", "name": "Readback"},
        {"do": "connect", "from": previous, "to": "Readback"},
        {"do": "connect", "from": "Readback", "to": "Group Output"}])
    install("Readback", [stored(a, "height_" + a) for a in "xyz"] +
            [dict(id="offset", op="combine", inputs={a: a for a in "xyz"}, muted=False)], {"offset": "offset"})


def points(call, frame, name="Dial"):
    page = call("mesh_points", object=name, frame=frame, space="object", limit=64)
    return {p["vertexID"]: [x, -z, y] for p in page["points"] for x, y, z in [p["position"]]}


def face_values(vertices, moved):
    centers = [(9, 0, 0), (0, 9, .25), (-9, 0, .5), (0, -9, .75)]
    rows = {}
    assert len(vertices) == 32 and vertices.keys() == moved.keys()
    for key, v in vertices.items():
        center = min(centers, key=lambda c: math.dist(c, v))
        for axis, sign in enumerate((1, -1, 1)):
            side = v[axis] > center[axis]
            height = 3 * sign * (moved[key][axis] - v[axis])
            rows.setdefault((center, axis, side), []).append((*v, height))
    assert len(rows) == 24
    for corners in rows.values():
        assert len(corners) == 4
        heights = [v[3] for v in corners]
        assert max(heights) - min(heights) < 5.e-6
        yield [sum(values) / 4 for values in zip(*corners)]


def interpolated(keys, frame):
    # Independent weighted average between the two surrounding key times.
    left, a = max((k for k in keys if k[0] <= frame), default=keys[0])
    right, b = min((k for k in keys if k[0] >= frame), default=keys[-1])
    return a if left == right else (a * (right - frame) + b * (frame - left)) / (right - left)


def compare(call, package, samples, key_ids, keys):
    def pairs(actual, expected):
        remaining = expected.copy()
        for p in actual:
            q, = [q for q in remaining if math.dist(p[:3], q[:3]) < 1.e-5]
            remaining.remove(q)
            yield p, q
        assert not remaining

    max_vertex = max_height = 0
    for factor, frames in [(1, FRAMES), (4, SUBFRAMES)]:
        call("scene_open", path=str(package))
        # mesh_points takes whole frames. An unsaved 96 fps view samples the same
        # timestamps as Blender's quarter frames. Check the original ticks below.
        if factor == 4:
            call("animation_clip", frameRate=96, endFrame=72)
        track, = call("animation_curves", object="Dial")["curves"]
        assert [k["key"] for k in track["keys"]] == key_ids
        assert [(k["tick"], k["value"]) for k in track["keys"]] == [
            (f * 1155000, v) for f, v in keys]
        raw = {}
        for f in frames:
            frame = int(f * factor)
            raw[f] = points(call, frame)
            partner = points(call, frame, "Partner")
            assert len(partner) == 16 and abs(min(v[2] for v in partner.values()) + .2) < 1.e-6
        add_observer(call)
        for f in frames:
            sample = samples[str(f)]
            size = interpolated(keys, f)
            assert abs(size - sample["size"]) < 1.e-6 and abs(size + min(v[2] for v in raw[f].values())) < 1.e-6
            for p, q in pairs(raw[f].values(), sample["vertices"]):
                max_vertex = max(max_vertex, math.dist(p, q))
            faces = face_values(raw[f], points(call, int(f * factor)))
            for p, q in pairs(faces, sample["faces"]):
                assert abs(p[2] - p[3]) < 1.e-5 and abs(q[2] - q[3]) < 1.e-5
                max_height = max(max_height, abs(p[3] - q[3]))
    assert max(max_height, max_vertex) < 1.e-5
    print(f"{package.stem} {len(keys)} keys • {len(samples)} times • 32 vertices max {max_vertex:.3g} m • "
          f"24 face heights max {max_height:.3g} m", flush=True)


def native_case(call, source, dest, case):
    from geometry_animation_tests import write_scene

    if case in ("otherClip", "otherCurve", "rate", "transform", "long", "nineKeys"):
        call("scene_open", path=str(source))
        if case == "rate":
            call("animation_clip", frameRate=24000, frameRateDenominator=1001)
        elif case == "otherClip":
            call("clip_create", name="Unused", fps=24, startFrame=1, endFrame=18)
        elif case == "otherCurve":
            call("geo_nodes_key_input", object="Dial", input="radius", frame=4, value=4)
        elif case == "nineKeys":
            for frame, value in EXTRA + [(12, .875)]:
                call("geo_nodes_key_input", object="Dial", input="size", frame=frame, value=value)
        elif case == "long":
            call("animation_clip", endFrame=100001)
        else:
            call("keyframe_insert", object="Dial", channel="translation", frame=1, value=[0, 0, 0])
        call("scene_save", path=str(dest))
        return

    shutil.copytree(source, dest)
    scene = read(dest / "scene.json")
    anim = scene["propertyAnimation"]
    curve, = anim["curves"]
    partner = next(o["id"].upper() for o in scene["objects"] if o["name"] == "Partner")
    if case == "decimalSource":
        curve["keys"][1]["value"]["scalar"]["_0"] = .61
    elif case == "tick":
        curve["keys"][1]["tick"] += 1
    elif case == "hold":
        curve["keys"][0]["interpolation"] = "step"
    elif case == "cycle":
        curve["extrapolation"] = "cycle"
    elif case == "owner":
        curve["target"]["owner"] = partner
    elif case == "slider":
        curve["target"]["key"] = "radius"
    elif case == "twoKeys":
        curve["keys"].pop(1)
    elif case == "readDriver":
        anim["drivers"].append(dict(target=dict(curve["target"], owner=partner, key="radius"),
                                    variables={"scale": curve["target"]}, expression="scale * 2"))
    elif case == "writeDriver":
        anim["drivers"].append(dict(target=dict(curve["target"], key="rise"), variables={}, expression="0.25"))
    elif case == "field":
        for obj in scene["objects"]:
            for group in obj["geometryGraph"]["groups"]:
                for node in group["nodes"]:
                    if node["kind"] == "storeValue":
                        node["fields"]["nodes"][1]["op"] = "x"
    else:
        raise AssertionError(case)
    write_scene(dest, scene)
    call("scene_open", path=str(dest))


def check(root):
    script = Path(__file__).resolve()
    sys.path.insert(0, str(script.parents[1]))
    import geometry_bridge as bridge
    from geometry_nested_tests import fingerprint, fixture, stamp
    cli = os.getenv("MACPOLY_CLI", "/Applications/MacPoly.app/Contents/Helpers/macpoly")
    blender = os.getenv("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender")
    root.mkdir()
    sources = {n: root / ("Dial.macpoly" if n == 3 else f"Dial{n}.macpoly") for n in KEYS}
    opt = ["--animated-scale", "--object", "Dial"]

    def exchange(package, output, edited=None, reason=None, options=opt):
        cmd = [sys.executable, bridge.__file__, package, output, "--cli", cli, "--blender", blender, *options]
        if edited:
            cmd.extend(["--edited", root / (edited + ".blend")])
        existed = output.exists()
        run = subprocess.run(cmd, capture_output=True, text=True)
        omitted = not reason and edited is not None and (package / "preview.png").is_file()
        assert ("Omitted preview.png" in run.stdout) == omitted, (cmd, run.stdout, run.stderr)
        if reason:
            message = run.stderr.partition("geometry_bridge.py: error: ")[2]
            assert run.returncode and reason in message and output.exists() == existed, (cmd, reason, run.stderr)
        else:
            assert not run.returncode and output.exists(), run.stderr + run.stdout

    with bridge.macpoly(cli) as call:
        fixture(call, root / "base.macpoly", "Dial", dict(size=.5, count=4, radius=9, rise=.25, facing=False))
        for count, source in sources.items():
            call("scene_open", path=str(root / "base.macpoly"))
            call("clip_create", name="Scale", fps=24, startFrame=1, endFrame=18)
            for f, size in KEYS[count]:
                call("geo_nodes_key_input", object="Dial", input="size", frame=f, value=size)
            call("scene_save", path=str(source))
    # The five-key cases cover both an unchanged return and two edited values.
    shutil.copyfile(script.parents[2] / "Fixtures/Compositing/OwnGraph-Preview.png", sources[5] / "preview.png")
    before = {source: fingerprint(source) for source in sources.values()}
    for count, source in sources.items():
        exchange(source, root / f"source-{count}.blend")
    subprocess.run([blender, "--background", "--factory-startup", "--disable-autoexec",
                    "--python-exit-code", "1", "--python", script, "--", root], check=True)
    for case, (count, changes) in EDITS.items():
        source = sources[count]
        result = root / (case + ".macpoly")
        exchange(source, result, case)
        assert not (result / "preview.png").exists()
        expected = read(source / "scene.json")
        keys = expected["propertyAnimation"]["curves"][0]["keys"]
        ids = [k["id"] for k in keys]
        for key, (frame, _) in zip(keys, KEYS[count]):
            if frame in changes:
                key["value"]["scalar"]["_0"] = single(changes[frame])
        assert read(result / "scene.json") == expected
        assert bridge.other_members(result) == bridge.other_members(source)
        with bridge.macpoly(cli) as call:
            compare(call, result, read(root / (case + ".json")), ids, expected_keys(case))

    # Only the root preview may go missing. A nested namesake is an unrelated file.
    extra = root / "sidecar.macpoly"
    shutil.copytree(sources[5], extra)
    (extra / "notes").mkdir()
    shutil.copyfile(extra / "preview.png", extra / "notes/preview.png")
    before[extra] = fingerprint(extra)
    exchange(extra, root / "reject-sidecar.macpoly", "pair", "notes/preview.png")
    linked = root / "linked.macpoly"
    shutil.copytree(sources[3], linked)
    (linked / "preview.png").symlink_to("scene.json")
    exchange(linked, root / "reject-link.macpoly", "edited", "symbolic links")
    assert (linked / "preview.png").is_symlink()
    assert not any(root.glob(".mp-geometry-*"))

    source = sources[3]
    # Prove the observer reads the stored layer independently of current positions.
    with bridge.macpoly(cli) as call:
        call("scene_open", path=str(source))
        vertices = points(call, 8)
        stamp(call, "Dial", "Marked Ring", "Overwrite", "height_m")
        assert points(call, 8) == vertices
        add_observer(call, "Overwrite")
        assert all(abs(p[3] - .375) < 1.e-5 for p in face_values(vertices, points(call, 8)))

    returned = root / "edited.macpoly"
    sentinel = fingerprint(returned)
    exchange(source, returned, "edited", "Choose a new")
    assert fingerprint(returned) == sentinel
    for edited in (None, "edited"):
        dest = root / ("reject.macpoly" if edited else "reject.blend")
        for options, reason in [
            (["--object", "Dial"], "Animated MacPoly controls"),
            (["--nested-ring", "--object", "Dial"], "must be static"),
            (["--animated-copies", "--object", "Dial"], "stock Radial Array"),
            (["--animated-scale"], "exactly one --object"),
            (opt + ["--object", "Partner"], "exactly one --object"),
            (opt + ["--nested-ring"], "not allowed with argument"),
            (opt + ["--animated-copies"], "not allowed with argument")]:
            exchange(source, dest, edited, reason, options)
    with bridge.macpoly(cli) as call:
        for case, reason in BAD_SOURCES.items():
            package = root / ("native-" + case + ".macpoly")
            native_case(call, source, package, case)
            exchange(package, root / "reject.blend", reason=reason)
            exchange(package, root / "reject.macpoly", "edited", reason)
    print(len(BAD_SOURCES), "unsupported native cases refused both ways", flush=True)
    for case, reason in BAD_BLENDS.items():
        exchange(sources[5], root / ("reject-" + case + ".macpoly"), case, reason)
    assert all(fingerprint(source) == digest for source, digest in before.items())
    print("PASS", len(BAD_BLENDS), "Blender edits refused • source unchanged • static and Copies guards intact")


if __name__ == "__main__":
    if "bpy" in sys.modules:
        blender_cases(Path(sys.argv[-1]))
    else:
        check(Path(sys.argv[1]).resolve())
