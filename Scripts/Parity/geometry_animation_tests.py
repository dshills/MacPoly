"""Refuse animated Geometry Nodes controls in either direction and preserve unrelated animation.

Usage: MACPOLY_CLI=… python3 geometry_animation_tests.py NEW_FOLDER
"""
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import sys


# Every case also sets Spiral's radius to 1.5, an ordinary constant edit.
# Refused cases list the exact findings. Accepted ones list the values that return.
REFUSED = {
    "keys": ["Spiral count (keyframes)"],
    "bracket_path": ["Spiral facing (keyframes)"],
    "muted_keys": ["Spiral count (keyframes)"],
    "driver": ["Spiral radius (driver)"],
    "renamed_modifier": ["Spiral count (keyframes)"],
    "nla": ["Spiral count (NLA strip)"],
    "nla_meta": ["Spiral count (NLA strip)"],
    "nla_tweak": ["Spiral count (keyframes)"],
    "scene_action": ["Spiral count (keyframes)"],
    "shared_tree": ["Ivy taper (keyframes)"],
    "several": ["Ivy taper (driver)", "Spiral count (driver, keyframes)", "Spiral size (keyframes)"],
}
ACCEPTED = {
    "constant": {},
    "object_motion": {},
    "other_modifier": {},
    "other_slot": {},
    "extra_input": {},
    "stale_path": {},
    "removed_keys": {"count": 24},
}


def make_cases(root):
    import bpy

    def load():
        bpy.ops.wm.open_mainfile(filepath=str(root / "Original.blend"), load_ui=False, use_scripts=False)
        put("Spiral", "radius", 1.5)

    def modifier(name):
        result, = [m for m in bpy.data.objects[name].modifiers
                   if m.type == "NODES" and m.node_group and "mp_interface" in m.node_group]
        return result

    def slot(name, key):
        return json.loads(modifier(name).node_group["mp_interface"])[key]

    def put(name, key, value):
        modifier(name).properties.inputs[slot(name, key)]["value"] = value
        bpy.data.objects[name].update_tag()

    def path(name, key):
        return f"{modifier(name).path_from_id()}.properties.inputs.{slot(name, key)}.value"

    def key(owner, data_path, values=((1, 4), (11, 24))):
        """Add an action with one curve in its own slot."""
        action = bpy.data.actions.new("Motion")
        channel = action.slots.new(owner.id_type, owner.name)
        strip = action.layers.new("Layer").strips.new(type="KEYFRAME")
        curve = strip.channelbag(channel, ensure=True).fcurves.new(data_path)
        for frame, value in values:
            curve.keyframe_points.insert(frame, value)
        data = owner.animation_data_create()
        data.action, data.action_slot = action, channel
        return action, channel, curve

    def moves(name, control):
        """Prove that Blender itself plays the animation in this case."""
        seen = []
        for frame in (1, 11):
            bpy.context.scene.frame_set(frame)
            seen.append(modifier(name).properties.inputs[slot(name, control)]["value"])
        return seen[0] != seen[1]

    def strip(owner, action, channel):
        data = owner.animation_data
        data.action = None
        track = data.nla_tracks.new()
        clip = track.strips.new("Clip", 1, action)
        clip.action_slot = channel
        return track, clip

    def drive(name, control):
        curve = bpy.data.objects[name].driver_add(path(name, control))
        curve.driver.type = "SUM"
        variable = curve.driver.variables.new()
        variable.type = "CONTEXT_PROP"
        variable.targets[0].context_property = "ACTIVE_SCENE"
        variable.targets[0].data_path = "frame_current"

    def keys():
        # Insert keys through Blender's own API, as an artist's script would.
        for frame, value in ((1, 4), (11, 24)):
            put("Spiral", "count", value)
            assert spiral.keyframe_insert(path("Spiral", "count"), frame=frame)
        assert moves("Spiral", "count")

    def bracket_path():
        key(spiral, f'{modifier("Spiral").path_from_id()}.properties.inputs["{slot("Spiral", "facing")}"]["value"]',
            ((1, 0), (11, 1)))
        assert moves("Spiral", "facing")

    def muted_keys():
        key(spiral, path("Spiral", "count"))[2].mute = True

    def driver():
        drive("Spiral", "radius")
        assert moves("Spiral", "radius")

    def renamed_modifier():
        keys()
        modifier("Spiral").name = 'My "own".properties.inputs.name'
        assert moves("Spiral", "count")

    def nla():
        action, channel, _ = key(spiral, path("Spiral", "count"))
        strip(spiral, action, channel)
        assert moves("Spiral", "count")

    def nla_meta():
        action, channel, _ = key(spiral, path("Spiral", "count"))
        track, clip = strip(spiral, action, channel)
        # Grouping strips needs an NLA editor area. Borrow any area in background.
        area = bpy.context.screen.areas[0]
        area.type = "NLA_EDITOR"
        clip.select = track.select = True
        region = next(r for r in area.regions if r.type == "WINDOW")
        bpy.context.view_layer.objects.active = spiral
        spiral.select_set(True)
        with bpy.context.temp_override(area=area, region=region):
            bpy.ops.nla.meta_add()
        assert track.strips[0].type == "META" and moves("Spiral", "count")

    def nla_tweak():
        action, channel, _ = key(spiral, "location")
        track, clip = strip(spiral, action, channel)
        key(spiral, path("Spiral", "count"))
        spiral.animation_data.nla_tracks.active = track
        clip.select = track.select = True
        spiral.animation_data.use_tweak_mode = True
        assert spiral.animation_data.action == action, "Tweaking should hide the control's action"

    def scene_action():
        scene = bpy.context.scene
        key(scene, f'objects["Spiral"].{path("Spiral", "count")}')
        assert moves("Spiral", "count")

    def shared_tree():
        # Ivy and Cable use one node group and equal socket identifiers.
        assert modifier("Ivy").node_group == modifier("Cable").node_group
        key(bpy.data.objects["Ivy"], path("Ivy", "taper"), ((1, 0), (11, .5)))
        assert moves("Ivy", "taper")

    def several():
        drive("Ivy", "taper")
        action, channel, _ = key(spiral, path("Spiral", "count"))
        curves = action.layers[0].strips[0].channelbag(channel).fcurves
        curves.new(path("Spiral", "size")).keyframe_points.insert(1, .5)
        drive("Spiral", "count")

    def constant():
        assert not spiral.animation_data

    def object_motion():
        spiral.keyframe_insert("location", frame=1)
        spiral.driver_add("rotation_euler", 2).driver.expression = "frame"
        modifier("Spiral").keyframe_insert("show_viewport", frame=1)
        modifier("Spiral").node_group.nodes[1].keyframe_insert("location", frame=1)
        bpy.context.scene.keyframe_insert("gravity", frame=1)

    def other_modifier():
        # Same object and same socket identifier on a modifier of the artist's own.
        extra = spiral.modifiers.new("Extra", "NODES")
        tree = modifier("Spiral").node_group.copy()
        del tree["mp_interface"]
        extra.node_group = tree
        key(spiral, f'{extra.path_from_id()}.properties.inputs.{slot("Spiral", "count")}.value')
        bpy.context.scene.frame_set(1)
        before = extra.properties.inputs[slot("Spiral", "count")]["value"]
        bpy.context.scene.frame_set(11)
        assert before != extra.properties.inputs[slot("Spiral", "count")]["value"]

    def other_slot():
        # One action, two slots: this object's slot moves it, another slot holds the control's path.
        action, channel, _ = key(spiral, "location")
        other = action.slots.new("OBJECT", "Other")
        curve = action.layers[0].strips[0].channelbag(other, ensure=True).fcurves.new(path("Spiral", "count"))
        for frame, value in ((1, 4), (11, 24)):
            curve.keyframe_points.insert(frame, value)
        assert spiral.animation_data.action_slot == channel and not moves("Spiral", "count")
        action.use_fake_user = True

    def extra_input():
        tree = modifier("Spiral").node_group
        added = tree.interface.new_socket(name="Mine", in_out="INPUT", socket_type="NodeSocketFloat")
        bpy.context.view_layer.update()
        assert spiral.keyframe_insert(
            f"{modifier('Spiral').path_from_id()}.properties.inputs.{added.identifier}.value", frame=1)

    def stale_path():
        key(spiral, f'modifiers["Gone"].properties.inputs.{slot("Spiral", "count")}.value')
        assert not moves("Spiral", "count")

    def removed_keys():
        keys()
        for frame in (1, 11):
            assert spiral.keyframe_delete(path("Spiral", "count"), frame=frame)
        put("Spiral", "count", 24)

    bpy.ops.wm.open_mainfile(filepath=str(root / "Native.blend"), load_ui=False, use_scripts=False)
    put("Constant", "count", 8)
    bpy.ops.wm.save_as_mainfile(filepath=str(root / "Native-edited.blend"))

    recipes = locals()
    for name in [*REFUSED, *ACCEPTED]:
        load()
        spiral = bpy.data.objects["Spiral"]
        recipes[name]()
        bpy.ops.wm.save_as_mainfile(filepath=str(root / f"{name}.blend"))
        print("Prepared", name)


def native_fixture(call, source):
    """Three users of one graph. The constant slider is also read by another object's driver."""
    call("scene_new", template="empty")
    for name in ("Constant", "Keyed", "Driven"):
        call("object_add_primitive", kind="cube", name=name)
    call("geo_nodes_apply_starter", object="Constant", starter="radial")
    call("geo_nodes_share", object="Constant", targets=["Keyed", "Driven"])
    call("clip_create", name="Still", fps=24, startFrame=1, endFrame=11)
    call("clip_create", name="Grow", startFrame=1, endFrame=11)
    for frame, value in ((1, 4), (11, 10)):
        call("geo_nodes_key_input", object="Keyed", input="count", clip="Grow", frame=frame, value=value)
    call("scene_save", path=str(source))

    # MCP can key an input but has no driver authoring tool. Add a driver to
    # this disposable fixture and let MacPoly validate the package on open.
    scene_path = source / "scene.json"
    scene = json.loads(scene_path.read_bytes())
    objects = {o["name"]: o for o in scene["objects"]}
    assert len({o["geometryGraph"]["id"] for o in objects.values()}) == 1
    animation = scene["propertyAnimation"]
    curve, = animation["curves"]
    assert curve["clipID"] != scene["activeClipID"]
    read = dict(curve["target"], owner=objects["Constant"]["id"].upper())
    target = dict(read, owner=objects["Driven"]["id"].upper(), key="radius")
    animation["drivers"].append(dict(target=target, variables={"copies": read}, expression="copies / 4 + time"))
    # Same owner and key as the Radius slider, but a different destination.
    axis = next(n for n in objects["Constant"]["geometryGraph"]["nodes"] if n["name"] == "Axis")
    unrelated = dict(read, element=axis["id"].upper(), key="radius")
    animation["drivers"].append(dict(target=unrelated, variables={}, expression="0.05 + time"))
    data = json.dumps(scene, separators=(",", ":")).encode()
    scene_path.write_bytes(data)
    manifest = source / "manifest.json"
    info = json.loads(manifest.read_bytes())
    entry, = [e for e in info["inventory"] if e["path"] == "scene.json"]
    entry.update(bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
    manifest.write_text(json.dumps(info))
    call("scene_open", path=str(source))
    return animation


def check_native(root, command, cli, bridge, animation):
    source = root / "Native.macpoly"
    edited = ["--edited", root / "Native-edited.blend"]
    reasons = {"Keyed": "Keyed Copies [count] (keyframes)", "Driven": "Driven Radius [radius] (driver)"}
    for name in ("Keyed", "Driven", "Both"):
        selection = [] if name == "Both" else ["--object", name]
        expected = sorted(reasons.values()) if name == "Both" else [reasons[name]]
        for suffix, args in [(".blend", []), (".macpoly", edited)]:
            dest = root / (name + suffix)
            run = subprocess.run(command + [source, dest] + selection + args, capture_output=True, text=True)
            assert run.returncode and not dest.exists(), dest
            message = run.stderr.partition("geometry_bridge.py: error: Animated MacPoly controls: ")[2]
            assert sorted(message.split(". Only constant", 1)[0].split(" • ")) == expected, run.stderr
    new = root / "Native-returned.macpoly"
    subprocess.run(command + [source, new, "--object", "Constant"] + edited, check=True)
    assert json.loads((new / "scene.json").read_bytes())["propertyAnimation"] == animation
    with bridge.macpoly(cli) as call:
        call("scene_open", path=str(new))
        inputs = call("geo_nodes_get", object="Constant")["inputs"]
        assert next(i["value"] for i in inputs if i["id"] == "count") == 8
        # Confirm the edit reached the evaluated geometry and the driver
        # reading it still produces the expected first cube center.
        call("geo_nodes_realize", object="Constant")
        assert call("mesh_points", object="Constant", frame=1, limit=1)["vertexCount"] == 8 * 8
        call("geo_nodes_realize", object="Driven")
        points = call("mesh_points", object="Driven", frame=1, limit=8)["points"]
        assert math.isclose(sum(p["position"][0] for p in points) / 8, 8 / 4 + 1 / 24, abs_tol=1e-5)
        call("geo_nodes_key_input", object="Keyed", input="count", clip="Grow", frame=11, value=12)
    print("PASS native keys and driver refused both ways • shared graph constant returned • animation editable")


def check(root):
    script = Path(__file__).resolve()
    sys.path.insert(0, str(script.parents[1]))
    import geometry_bridge as bridge
    from geometry_bridge_tests import NODES, fixture
    cli = os.getenv("MACPOLY_CLI", "/Applications/MacPoly.app/Contents/Helpers/macpoly")
    blender = os.getenv("BLENDER", "/Applications/Blender.app/Contents/MacOS/Blender")
    root.mkdir()
    old = root / "Original.macpoly"

    def values(call, package):
        call("scene_open", path=str(package))
        return {name: {i["id"]: i["value"] for i in call("geo_nodes_get", object=name)["inputs"]}
                for name in NODES}

    native = root / "Native.macpoly"

    def fingerprint():
        return {f: hashlib.sha256(f.read_bytes()).digest() for p in (old, native) for f in p.rglob("*") if f.is_file()}

    with bridge.macpoly(cli) as call:
        fixture(call, old)
        original = values(call, old)
        animation = native_fixture(call, native)
    prior = fingerprint()
    command = [sys.executable, bridge.__file__, "--cli", cli, "--blender", blender]
    subprocess.run(command + [native, root / "Native.blend", "--object", "Constant"], check=True)
    subprocess.run(command + [old, root / "Original.blend"], check=True)
    subprocess.run([blender, "--background", "--factory-startup", "--disable-autoexec",
                    "--python-exit-code", "1", "--python", script, "--", root], check=True)
    check_native(root, command, cli, bridge, animation)

    def attempt(name):
        """Return one edited file through the real bridge, into its own package."""
        new = root / f"{name}.macpoly"
        run = subprocess.run(command + [old, new, "--edited", root / f"{name}.blend"],
                             capture_output=True, text=True)
        output = run.stdout + run.stderr
        if name in REFUSED:
            found = [line.split("cannot import animation on ", 1)[1].split(". Only constant", 1)[0]
                     for line in output.splitlines() if "geometry_bridge.py: error: MacPoly cannot import animation on " in line]
            good = (run.returncode != 0 and not new.exists() and len(found) == 1
                    and sorted(found[0].split(" • ")) == REFUSED[name])
            return good, found or f"exit {run.returncode}, package written: {new.exists()}\n{output[-800:]}"
        if run.returncode or not new.exists():
            return False, output[-800:]
        expected = json.loads(json.dumps(original))
        expected["Spiral"].update({"radius": 1.5, **ACCEPTED[name]})
        with bridge.macpoly(cli) as call:
            actual = values(call, new)
        good = all(math.isclose(v, actual[o][k], rel_tol=1e-6) if type(v) in (int, float)
                   else v == actual[o][k] for o in expected for k, v in expected[o].items())
        return good, "returned" if good else actual["Spiral"]

    names = [*REFUSED, *ACCEPTED]
    failures = []
    # Each case has its own processes and output. Four at a time leave the Mac responsive.
    with ThreadPoolExecutor(4) as pool:
        for name, (good, result) in zip(names, pool.map(attempt, names)):
            print("PASS" if good else "FAIL", name, "•", result)
            if not good:
                failures.append(name)
    assert prior == fingerprint(), "The source package changed"
    assert not failures, failures
    print(len(REFUSED), "animated cases refused •", len(ACCEPTED), "constant or unrelated cases returned"
          " • original unchanged")


if __name__ == "__main__":
    if "bpy" in sys.modules:
        make_cases(Path(sys.argv[-1]))
    else:
        check(Path(sys.argv[1]).resolve())
