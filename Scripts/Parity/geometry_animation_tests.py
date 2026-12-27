"""Check editable Copies, refusals and preservation of unrelated animation in both directions.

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


COPIES_EDITS = {"unchanged": None, "endpoint": 12, "half": 9, "interior": 9}
# Key frames, matching values, mismatching values, first difference (frame, MacPoly, Blender).
# Shared also differs on its second segment. Precision is just below a half step.
PLAYBACK_CASES = {
    "Descending": ([0, 14], [22, 2], [22, 1], (9, 8, 9)),
    "Shared": ([20, 34, 44], [22, 2, 7], [22, 1, 86], (29, 8, 9)),
    "Precision": ([0, 4097], [2048, 2047], [2050, 2049], (2049, 2049, 2050)),
}
SHARED_EDIT = [17, 10, 5]
COPIES_REFUSED = {
    "retime": "frame numbers", "insert": "key count", "retarget": "exactly one Copies",
    "bezier": "linear integer", "fraction": "linear integer", "flat": "distinct values",
    "timing": "clip range", "socket_driver": "Additional animation", "extra_curve": "curve targets",
    "strip": "NLA", "slider": "Other sliders changed", "muted": "active unmodified",
    "slider_step": "Other sliders changed: radius",
    "range": "starter range", "modifier": "active unmodified", "wrong_clip": "curve targets",
    "missing": "exactly one Copies", "remapped": "clip range",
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


    # Reopen both sides of the editable Copies exchange.
    def copies_action(stem):
        bpy.ops.wm.open_mainfile(filepath=str(root / f"{stem}.blend"), load_ui=False, use_scripts=False)
        owner = bpy.data.objects["Drum"]
        data = owner.animation_data
        bag = data.action.layers[0].strips[0].channelbag(data.action_slot)
        curve, = [f for f in bag.fcurves if f.data_path == path("Drum", "count")]
        return owner, bag, curve

    def evaluated_count(owner, curve, frame):
        bpy.context.scene.frame_set(frame)
        graph = bpy.context.evaluated_depsgraph_get()
        evaluated = owner.evaluated_get(graph)
        count = sum(i.is_instance and i.parent == evaluated for i in graph.object_instances)
        assert count == evaluated.path_resolve(curve.data_path) == curve.evaluate(frame)
        return count

    def measure(stem):
        owner, bag, curve = copies_action(stem)
        scene = bpy.context.scene
        counts = [evaluated_count(owner, curve, f) for f in range(scene.frame_start, scene.frame_end + 1)]
        keys = [[k.co.x, k.co.y, k.interpolation] for k in curve.keyframe_points]
        def transforms(channels):
            return [[f.data_path, f.array_index, [list(k.co) for k in f.keyframe_points]]
                    for f in channels.fcurves if f != curve]

        # The original GLB action survives in a muted strip. Its sampled
        # transforms must match the active action without any frame shift.
        track, = owner.animation_data.nla_tracks
        strip, = track.strips
        assert track.mute and strip.action != owner.animation_data.action
        imported = strip.action.layers[0].strips[0].channelbag(strip.action_slot)
        assert transforms(imported) == transforms(bag)
        return dict(keys=keys, counts=counts, transforms=transforms(bag))

    measured = {stem: measure(stem) for stem in ("Two", "Three")}
    for case in [*COPIES_EDITS, *COPIES_REFUSED]:
        stem = "Three" if case == "interior" else "Two"
        owner, bag, curve = copies_action(stem)
        point = curve.keyframe_points[1]
        if case in COPIES_EDITS:
            if COPIES_EDITS[case] is not None:
                point.co_ui.y = COPIES_EDITS[case]
        elif case == "retime":
            point.co_ui.x = 10
        elif case == "insert":
            curve.keyframe_points.insert(6, 7).interpolation = "LINEAR"
        elif case == "retarget":
            curve.data_path = path("Drum", "radius")
        elif case == "bezier":
            curve.keyframe_points[0].interpolation = "BEZIER"
        elif case == "fraction":
            point.co_ui.y = 10.5
        elif case == "flat":
            point.co_ui.y = 4
        elif case == "timing":
            bpy.context.scene.render.fps = 30
        elif case == "socket_driver":
            drive("Drum", "count")
        elif case == "extra_curve":
            bag.fcurves.new(path("Drum", "radius")).keyframe_points.insert(1, 2)
        elif case == "strip":
            data = owner.animation_data
            track = data.nla_tracks.new()
            track.strips.new("More", 1, data.action).action_slot = data.action_slot
        elif case == "slider":
            put("Drum", "radius", 4.25)
        elif case == "slider_step":
            point.co_ui.y = 12
            put("Drum", "radius", 1 - 2**-24)  # Adjacent Float32 below 1.
        elif case == "muted":
            curve.mute = True
        elif case == "range":
            point.co_ui.y = 4097
        elif case == "modifier":
            curve.modifiers.new("CYCLES")
        elif case == "wrong_clip":
            owner.animation_data.action["mp_copies"] = "wrong clip"
        elif case == "missing":
            bag.fcurves.remove(curve)
        elif case == "remapped":
            bpy.context.scene.render.frame_map_new = 50
        if case != "missing":
            curve.update()
        bpy.context.scene.frame_set(4)  # Saving between keys must not set the native base.
        bpy.ops.wm.save_as_mainfile(filepath=str(root / f"{case}.blend"))
        if case in COPIES_EDITS:
            measured[case] = measure(case)
            assert measured[case]["transforms"] == measured[stem]["transforms"]

    copies_action("slider_step")
    assert modifier("Drum").properties.inputs[slot("Drum", "radius")]["value"] == 1 - 2**-24

    def change_values(stem, values, output):
        _, _, curve = copies_action(stem)
        for point, value in zip(curve.keyframe_points, values):
            point.co_ui.y = value
        curve.update()
        bpy.ops.wm.save_as_mainfile(filepath=str(root / f"{output}.blend"))

    for stem, (_, _, values, (frame, _, blender)) in PLAYBACK_CASES.items():
        change_values(stem, values, stem + "-bad")
        owner, _, curve = copies_action(stem + "-bad")
        assert evaluated_count(owner, curve, frame) == blender
    for stem, end, expected in [("Reader-safe", 9, 8), ("Reader-unsafe", 14, 12)]:
        change_values("Reader", [4, end], stem)
        owner, _, curve = copies_action(stem)
        assert evaluated_count(owner, curve, 522) == expected
    change_values("Shared", SHARED_EDIT, "Shared-edit")
    measured["Shared"] = measure("Shared")
    measured["Shared-edit"] = measure("Shared-edit")
    assert measured["Shared"]["transforms"] == measured["Shared-edit"]["transforms"]
    (root / "Copies.json").write_text(json.dumps(measured, indent=2))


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
    write_scene(source, scene)
    call("scene_open", path=str(source))
    return animation


def write_scene(source, scene):
    scene_path = source / "scene.json"
    data = json.dumps(scene, separators=(",", ":")).encode()
    scene_path.write_bytes(data)
    manifest = source / "manifest.json"
    info = json.loads(manifest.read_bytes())
    entry, = [e for e in info["inventory"] if e["path"] == "scene.json"]
    entry.update(bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
    manifest.write_text(json.dumps(info))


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


def copies_fixtures(call, root):
    call("scene_new", template="empty")
    for obj in ("Drum", "Badge"):
        call("object_add_primitive", kind="cube", name=obj)
        call("mesh_paint_colors", action="fill", objects=[obj], color=[.75, .5, .25])
        call("geo_nodes_apply_starter", object=obj, starter="radial")
        call("geo_nodes_set_inputs", object=obj, values={"count": 6, "radius": 1.0})
    # Preserve an unrelated animated graph with a named face attribute.
    call("geo_nodes_edit_graph", object="Badge", steps=[
        {"do": "add", "kind": "storeValue", "name": "Stamp",
         "settings": {"name": "heat", "on": "face", "value": .375}},
        {"do": "connect", "from": "Shape", "to": "Stamp"},
        {"do": "connect", "from": "Stamp", "to": "Face Outward", "toSocket": "Instance"}])
    call("clip_create", name="Grow", fps=24, startFrame=1, endFrame=11)
    for frame, value in ((1, 4), (11, 10)):
        call("geo_nodes_key_input", object="Drum", input="count", frame=frame, value=value)
        call("geo_nodes_key_input", object="Badge", input="radius", frame=frame, value=value / 4)
        call("keyframe_insert", object="Drum", channel="translation", frame=frame, value=[frame - 1, 0, 0])
    call("scene_save", path=str(root / "Two.macpoly"))
    call("geo_nodes_key_input", object="Drum", input="count", frame=6, value=7)
    call("scene_save", path=str(root / "Three.macpoly"))


def reader_fixture(call, package):
    # The singularity is between keys, after MotionTrails' first 512 frames.
    # Checking the whole range in one request would skip even frames.
    call("scene_new", template="empty")
    for name in ("Drum", "Badge"):
        call("object_add_primitive", kind="cube", name=name)
    call("geo_nodes_apply_starter", object="Drum", starter="radial")
    call("geo_nodes_set_inputs", object="Drum", values={"count": 6})
    call("clip_create", name="Grow", fps=24, startFrame=1, endFrame=524)
    for frame, value in [(514, 4), (524, 10)]:
        call("geo_nodes_key_input", object="Drum", input="count", frame=frame, value=value)
    call("scene_save", path=str(package))
    scene = json.loads((package / "scene.json").read_bytes())
    badge = next(o["id"] for o in scene["objects"] if o["name"] == "Badge")
    animation = scene["propertyAnimation"]
    curve, = animation["curves"]
    animation["drivers"].append(dict(target=dict(owner=badge.upper(), channel="locationX"),
                                     variables={"copies": curve["target"]}, expression="1 / (12 - copies)"))
    write_scene(package, scene)
    call("scene_open", path=str(package))
    assert math.isclose(call("pose_evaluate", object="Badge", frame=522)["worldPosition"][0], .3125)


def playback_fixtures(call, root):
    for stem, (frames, original, edited, _) in PLAYBACK_CASES.items():
        call("scene_new", template="empty")
        call("object_add_primitive", kind="cube", name="Drum")
        call("geo_nodes_apply_starter", object="Drum", starter="radial")
        call("clip_create", name="Grow", fps=24, startFrame=frames[0], endFrame=frames[-1])
        if stem == "Shared":
            call("object_add_primitive", kind="cube", name="Partner")
            call("geo_nodes_share", object="Drum", targets=["Partner"])
            for frame, count in ((20, 3), (44, 7)):
                call("geo_nodes_key_input", object="Partner", input="count", frame=frame, value=count)
                call("keyframe_insert", object="Drum", channel="translation", frame=frame, value=[frame - 20, 0, 0])
        for name, values in [(stem, original), (stem + "-bad", edited)]:
            for frame, value in zip(frames, values):
                call("geo_nodes_key_input", object="Drum", input="count", frame=frame, value=value)
            call("scene_save", path=str(root / f"{name}.macpoly"))


def check_copies(root, command, cli, bridge):
    opt = command + ["--animated-copies", "--object", "Drum"]
    measured = json.loads((root / "Copies.json").read_bytes())

    def counts(call, package, frames=range(1, 12), name="Drum"):
        call("scene_open", path=str(package))
        call("geo_nodes_realize", object=name)
        return [call("mesh_points", object=name, frame=f, limit=1)["vertexCount"] // 8 for f in frames]

    def refused(args, dest, reason):
        run = subprocess.run(args + [dest], capture_output=True, text=True)
        assert run.returncode and not dest.exists() and reason in run.stderr.splitlines()[-1], run.stderr

    two = root / "Two.macpoly"
    with bridge.macpoly(cli) as call:
        for stem, (_, _, _, (frame, native, blender)) in PLAYBACK_CASES.items():
            bad = root / f"{stem}-bad.macpoly"
            assert counts(call, bad, [frame]) == [native]
            reason = f"Drum Copies differs at frame {frame}: MacPoly {native}, Blender {blender}."
            refused(opt + [bad], root / f"reject-{stem}.blend", reason)
            refused(opt + [root / f"{stem}.macpoly", "--edited", root / f"{stem}-bad.blend"],
                    root / f"reject-{stem}.macpoly", reason)
            assert not list(root.glob(".mp-geometry-*"))
            print("PASS refused both ways without output", reason)
        old, new = root / "Reader.macpoly", root / "Reader-returned.macpoly"
        refused(opt + [old, "--edited", root / "Reader-unsafe.blend"], root / "reject-reader.macpoly",
                "Drum Copies failed native driver playback at frame 522: Badge locationX – Division by zero.")
        assert not list(root.glob(".mp-geometry-*"))
        subprocess.run(opt + [old, new, "--edited", root / "Reader-safe.blend"], check=True)
        expected = json.loads((old / "scene.json").read_bytes())
        expected["propertyAnimation"]["curves"][0]["keys"][1]["value"]["scalar"]["_0"] = 9
        assert json.loads((new / "scene.json").read_bytes()) == expected
        call("scene_open", path=str(new))
        assert call("pose_evaluate", object="Badge", frame=522)["worldPosition"][0] == .25
        assert counts(call, new, [522]) == [8]
        print("PASS driver reading Copies at frame 522 • singular edit refused • safe edit kept")
        old, new = root / "Shared.macpoly", root / "Shared-returned.macpoly"
        subprocess.run(opt + [old, new, "--edited", root / "Shared-edit.blend"], check=True)
        frames = range(20, 45)
        assert counts(call, old, frames) == measured["Shared"]["counts"]
        assert counts(call, new, frames) == measured["Shared-edit"]["counts"]
        assert counts(call, old, frames, "Partner") == counts(call, new, frames, "Partner")
        expected = json.loads((old / "scene.json").read_bytes())
        assert len({o["geometryGraph"]["id"] for o in expected["objects"]}) == 1
        drum = next(o["id"] for o in expected["objects"] if o["name"] == "Drum")
        track, = [c for c in expected["propertyAnimation"]["curves"] if c["target"]["owner"].lower() == drum]
        for key, value in zip(track["keys"], SHARED_EDIT):
            key["value"]["scalar"]["_0"] = value
        assert json.loads((new / "scene.json").read_bytes()) == expected
        print("PASS descending half steps, multiple edits and shared graph on frames 20–44")
        for stem in ("Two", "Three"):
            before = counts(call, root / f"{stem}.macpoly")
            assert before == measured[stem]["counts"] and before[::5] == [4, 7, 10]
        for case, value in COPIES_EDITS.items():
            stem = "Three" if case == "interior" else "Two"
            old, new = root / f"{stem}.macpoly", root / f"{case}.macpoly"
            subprocess.run(opt + [old, new, "--edited", root / f"{case}.blend"], check=True)
            expected = json.loads((old / "scene.json").read_bytes())
            curve, = [c for c in expected["propertyAnimation"]["curves"] if c["target"]["key"] == "count"]
            if value is not None:
                curve["keys"][1]["value"]["scalar"]["_0"] = value
            assert expected == json.loads((new / "scene.json").read_bytes())
            assert all(f.read_bytes() == (new / f.relative_to(old)).read_bytes() for f in old.rglob("*")
                       if f.is_file() and f.name not in ("scene.json", "manifest.json"))
            clip = json.loads((old / "clips" / (curve["clipID"] + ".json")).read_bytes())
            keys = [[k["tick"] * clip["fps"] / clip["ticksPerSecond"], k["value"]["scalar"]["_0"], "LINEAR"]
                    for k in curve["keys"]]
            after = counts(call, new)
            assert measured[case]["keys"] == keys and measured[case]["counts"] == after
            assert after[::5] == {"endpoint": [4, 8, 12], "interior": [4, 9, 10],
                                  "half": [4, 7, 9], "unchanged": [4, 7, 10]}[case]
            print("PASS Copies", case, after)
        for case, reason in (("rate", "24 fps"), ("long", "at most 100,000 frames"),
                             ("other", "Radius"), ("step", "linear"),
                             ("subframe", "whole frames"), ("driven", "driver")):
            call("scene_open", path=str(two))
            package = root / f"{case}.macpoly"
            if case == "rate":
                call("animation_clip", frameRate=30)
            elif case == "long":
                call("animation_clip", endFrame=100001)  # Starts at 1, both ends included.
            elif case == "other":
                call("geo_nodes_key_input", object="Drum", input="radius", frame=1, value=2)
            elif case in ("step", "subframe"):
                track, = [c for c in call("animation_curves", object="Drum")["curves"] if c.get("property")]
                edit = (dict(operation="interpolation", interpolation="step") if case == "step"
                        else dict(operation="move", frames=.5))
                call("animation_edit", keys=[track["keys"][0]["key"]], **edit)
            call("scene_save", path=str(package))
            if case == "driven":
                scene = json.loads((package / "scene.json").read_bytes())
                anim = scene["propertyAnimation"]
                target, = [c["target"] for c in anim["curves"] if c["target"]["key"] == "count"]
                anim["drivers"].append(dict(target=target, expression="4 + time", variables={}))
                write_scene(package, scene)
            refused(opt + [package], root / f"reject-{case}.blend", reason)
    flag = command + ["--animated-copies"]
    refused(flag + [two], root / "no-host.blend", "exactly one")
    refused(opt + [two, "--object", "Badge"], root / "two-hosts.blend", "exactly one")
    refused(flag + [root / "Original.macpoly", "--object", "Spiral"], root / "static.blend", "existing animated")
    refused(flag + [two, "--object", "Badge"], root / "custom.blend", "stock Radial")
    refused(flag + [root / "Native.macpoly", "--object", "Keyed"], root / "multi.blend", "one active")
    refused(command + [two], root / "default.blend", "Animated MacPoly controls")
    refused(command + [two, "--edited", root / "Two.blend"], root / "default.macpoly", "Animated MacPoly controls")
    refused(opt + [two, "--edited", root / "Three.blend"], root / "stale.macpoly", "Source revision differs")
    for case, reason in COPIES_REFUSED.items():
        refused(opt + [two, "--edited", root / f"{case}.blend"], root / f"reject-{case}.macpoly", reason)
    print("PASS Copies source, timing, target, curve, driver, slider, default and stale refusals")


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
        return {f: hashlib.sha256(f.read_bytes()).digest() for p in sources
                for f in p.rglob("*") if f.is_file()}

    with bridge.macpoly(cli) as call:
        fixture(call, old)
        original = values(call, old)
        animation = native_fixture(call, native)
        copies_fixtures(call, root)
        reader_fixture(call, root / "Reader.macpoly")
        playback_fixtures(call, root)
    exports = [root / f"{name}.macpoly" for name in ("Two", "Three", "Reader", *PLAYBACK_CASES)]
    sources = [old, native, *exports, *(root / f"{name}-bad.macpoly" for name in PLAYBACK_CASES)]
    prior = fingerprint()
    command = [sys.executable, bridge.__file__, "--cli", cli, "--blender", blender]
    for source in exports:
        subprocess.run(command + [source, source.with_suffix(".blend"), "--animated-copies", "--object", "Drum"],
                       check=True)
    subprocess.run(command + [native, root / "Native.blend", "--object", "Constant"], check=True)
    subprocess.run(command + [old, root / "Original.blend"], check=True)
    subprocess.run([blender, "--background", "--factory-startup", "--disable-autoexec",
                    "--python-exit-code", "1", "--python", script, "--", root], check=True)
    check_native(root, command, cli, bridge, animation)
    check_copies(root, command, cli, bridge)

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
