"""Exchange editable MacPoly starter controls with Blender's Geometry Nodes modifier."""
import argparse
import contextlib
import hashlib
import json
import math
from pathlib import Path
import os
import shutil
import struct
import subprocess
import tempfile


# The module running inside Blender never invokes MacPoly or interprets project scripts.
BLENDER_SCRIPT = Path(__file__).resolve().with_name("Parity") / "geometry_bridge_blender.py"
PROFILES = {
    "Radial Array": ("radial", "count radius sweep start spread rise size facing"),
    "Cable or Vine": ("vine", "thickness taper leaves leaf-spacing leaf-lean seed"),
    "Fence along a Curve": ("fence", "height spacing post rail"),
    "Scatter around an Object": ("scatter", "count smallest largest clearance"),
    "Building": ("building", "width depth floors height front side windowWidth windowHeight"),
}


@contextlib.contextmanager
def macpoly(executable):
    with subprocess.Popen([executable, "mcp", "--all-tools"], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, text=True) as server:
        serial = 0

        def request(method, **params):
            nonlocal serial
            serial += 1
            server.stdin.write(json.dumps(dict(jsonrpc="2.0", id=serial, method=method, params=params)) + "\n")
            server.stdin.flush()
            response = json.loads(server.stdout.readline())
            if response.get("id") != serial or "result" not in response:
                raise ValueError(str(response.get("error", "Missing MacPoly reply"))[:512])
            return response["result"]

        def call(name, /, **args):
            result = request("tools/call", name=name, arguments=args)
            text = result["content"][0]["text"]
            if result.get("isError"):
                raise ValueError(f"{name}: {text[:512]}")
            return json.loads(text)

        try:
            request("initialize", protocolVersion="2025-03-26", capabilities={},
                    clientInfo=dict(name="MacPoly Geometry Bridge", version="1"))
            yield call
        finally:
            server.stdin.close()


def identity(project):
    return hashlib.sha256((project / "manifest.json").read_bytes()).hexdigest()


def geometry_target(path):
    if path["channel"] == "geometryInput":
        return path["owner"].lower(), path["element"].lower(), path["key"]


def native_motion(animation):
    # Check every clip, including inactive ones. A driver's variables only read
    # their inputs. Its target is the control it overrides.
    motion = {}
    for collection, reason in (("curves", "keyframes"), ("drivers", "driver")):
        for track in animation.get(collection, []):
            target = geometry_target(track["target"])
            if target:
                motion.setdefault(target, set()).add(reason)
    return motion


def animated_controls(host, controls, motion):
    graph = host["geometryGraph"]
    owner = host["id"].lower()
    animated = []
    for entry in graph["inputs"]:
        key = entry["id"]
        if key not in controls:
            continue
        reasons = set(motion.get((owner, graph["id"].lower(), key), ()))
        # MacPoly also moves older node-setting tracks to the input feeding
        # that setting on edit (followingGeometryInputs).
        for binding in entry["targets"]:
            if binding["place"] == "setting":
                reasons.update(motion.get((owner, binding["nodeID"].lower(), binding["key"]), ()))
        if reasons:
            animated.append(f"{host['name']} {entry['name']} [{key}] ({', '.join(sorted(reasons))})")
    return animated


def supported_groups(graph, kind):
    # Only Building uses a group node (Window). Ignore unused definitions
    # and field programs, which are separate from geometry group nodes.
    groups = [n["group"].lower() for n in graph["nodes"] if n["kind"] == "group"]
    if not groups:
        return True
    if kind != "building" or len(groups) != 1:
        return False
    window = next((g for g in graph.get("groups", []) if g["id"].lower() == groups[0]), None)
    return window is not None and not any(n["kind"] == "group" for n in window["nodes"])


def radial_structure(graph):
    # Starter node IDs are stable. Graph and link IDs are allocated per copy.
    result = dict(graph)
    result.pop("id")
    result.pop("inputValues", None)
    result["links"] = [dict(link, id=None) for link in graph["links"]]
    result["nodes"] = [dict(node, canvasPosition=None) for node in graph["nodes"]]
    return result


def stock_radial(call, folder):
    # Ask this version of MacPoly for the actual fields and input bindings.
    # Use only the disposable session, before opening the user's project.
    package = folder / "Starter.macpoly"
    call("scene_new", template="empty")
    call("object_add_primitive", kind="cube", name="Reference")
    call("geo_nodes_apply_starter", object="Reference", starter="radial")
    call("scene_save", path=str(package))
    return radial_structure(json.loads((package / "scene.json").read_bytes())["objects"][0]["geometryGraph"])


def reference_ring(call, folder):
    """Build the supported graph with this CLI, before opening the user's document."""
    call("scene_new", template="empty")
    call("object_add_primitive", kind="cube", name="Reference")
    call("geo_nodes_apply_starter", object="Reference", starter="radial")
    call("geo_nodes_realize", object="Reference")
    call("geo_nodes_edit_graph", object="Reference", steps=[
        {"do": "add", "kind": "storeValue", "name": "Stamp", "settings": {"name": "height_m", "on": "face"}},
        {"do": "connect", "from": "Realize Instances", "to": "Stamp"},
        {"do": "connect", "from": "Stamp", "to": "Group Output"}])
    field = dict(version=1, sockets=[], groups=[], nodes=[
        dict(id="p", op="position", inputs={}, muted=False),
        dict(id="y", op="y", inputs={"vector": "p"}, muted=False)], outputs={"value": "y"})
    call("geo_nodes_edit_fields", object="Reference", node="Stamp", programJSON=json.dumps(field))
    call("geo_group_create", object="Reference", name="Ring",
         nodes=["Axis", "Copies", "Face Outward", "Spiral", "Realize Instances"])
    call("geo_group_create", object="Reference", name="Marked Ring", nodes=["Ring", "Stamp"])
    package = folder / "Reference.macpoly"
    call("scene_save", path=str(package))
    return ring_structure(package, json.loads((package / "scene.json").read_bytes())["objects"][0])


def ring_structure(package, host, cube_size=None):
    # Compare the entire template, including field programs, group calls, socket
    # endpoints and input targets. Only project-specific IDs and layout vary.
    graph = host["geometryGraph"]
    groups = graph.get("groups", [])
    if len(groups) != 2:
        raise ValueError("A nested ring needs exactly the Ring and Marked Ring groups.")
    group_ids = {g["id"]: i for i, g in enumerate(groups)}

    def tree(t):
        ids = {n["id"]: i for i, n in enumerate(t["nodes"])}
        if len(ids) != len(t["nodes"]):
            raise ValueError("Duplicate native node in " + t["name"])
        nodes = []
        for node in t["nodes"]:
            item = dict(node, id=ids[node["id"]], canvasPosition=None)
            if "group" in node:
                item["group"] = group_ids.get(node["group"], -1)
            if node["kind"] == "storeValue":
                # The checked field supplies Value, so its unused fallback is immaterial.
                item["parameters"] = dict(node["parameters"], value=None)
            nodes.append(item)
        inputs = [dict(i, targets=[dict(target, nodeID=ids[target["nodeID"]]) for target in i["targets"]])
                  for i in t["inputs"]]
        links = [dict(link, id=None, fromNodeID=ids[link["fromNodeID"]], toNodeID=ids[link["toNodeID"]])
                 for link in t["links"]]
        return dict(t, id=None, nodes=nodes, links=links, inputs=inputs)

    shape = tree(graph)
    shape["groups"] = [tree(g) for g in groups]
    shape.pop("inputValues", None)
    # pg_mpmesh.cpp stores a 16-byte per-mesh UUID after magic + version.
    # Comparing everything else catches changes to topology, UVs and vertex data.
    path = package / "meshes" / (host["meshID"] + ".mpmesh")
    if cube_size is not None and path.stat().st_size != cube_size:
        raise ValueError("The nested ring base must be the original plain cube.")
    mesh = path.read_bytes()
    fixed = {k: v for k, v in host.items() if k not in
             ("id", "meshID", "name", "childOrder", "collectionID", "geometryGraph")}
    return shape, fixed, mesh[:8] + bytes(16) + mesh[24:]


def scale_profile(call, source, scene, host, control):
    """The only supported animation is one scalar curve on this ring's root input."""
    clips = call("animation_clip")["clips"]
    if len(clips) != 1 or not clips[0]["active"] or clips[0]["readOnly"]:
        raise ValueError("Animated Copy Scale needs one active, editable clip.")
    clip = json.loads((source / "clips" / (clips[0]["clip"] + ".json")).read_bytes())
    start, end = clip["startFrame"], clip["endFrame"]
    if (clip["fps"] != 24 or clip.get("action") is not None or clip.get("terminalFrame") is not None
            or clip["channels"] or not 0 <= start < end <= 1048574 or end - start + 1 > 100_000):
        raise ValueError("Use one plain 24 fps clip of at most 100,000 frames in 0–1,048,574. "
                         "Remove action settings, transform channels and terminal keys.")
    animation = scene.get("propertyAnimation", {})
    if animation.get("drivers"):
        raise ValueError("Animated Copy Scale cannot transfer drivers, including drivers reading the scale.")
    curves = animation.get("curves", [])
    target = (host["id"].lower(), host["geometryGraph"]["id"].lower(), "size")
    if (len(curves) != 1 or curves[0]["clipID"] != clip["id"] or geometry_target(curves[0]["target"]) != target):
        raise ValueError("Keep exactly one curve on the selected nested ring's Copy Scale.")
    curve, = curves
    if curve.get("channel") is not None or curve["extrapolation"] != "constant":
        raise ValueError("Copy Scale requires constant extrapolation without modifiers, handles or easing.")
    ids = [k["id"] for k in curve["keys"]]
    if not 3 <= len(ids) <= 8 or len(set(ids)) != len(ids):
        raise ValueError("Copy Scale needs 3 to 8 existing keys with distinct IDs.")
    keys = []
    for k in curve["keys"]:
        frame, remainder = divmod(k["tick"] * clip["fps"], clip["ticksPerSecond"])
        if remainder or not start <= frame <= end or (keys and frame <= keys[-1][0]):
            raise ValueError("Keep Copy Scale keys at increasing whole frames inside the clip.")
        if k["interpolation"] != "linear" or k.get("inTangent") is not None or k.get("outTangent") is not None:
            raise ValueError("Copy Scale keys must be linear without tangents.")
        value = k["value"]["scalar"]["_0"]
        if not control["minimum"] <= value <= control["maximum"]:
            raise ValueError(f"Copy Scale at frame {frame} is outside the starter range.")
        if struct.unpack("f", struct.pack("f", value))[0] != value:
            raise ValueError(f"Blender cannot store Copy Scale {value} at frame {frame} exactly as Float32.")
        keys.append([frame, value])
    return dict(clip=clip["id"], curve=curve["id"], ids=ids, start=start, end=end, keys=keys)


def edit_scale(call, source, row, reply):
    spec = row["scale"]
    keys = reply.get("keys", [])
    original = spec["keys"]
    if (reply.get("curve") != spec["curve"] or reply.get("graph") != row["graph"]
            or len(keys) != len(original) or keys[0] != original[0] or keys[-1] != original[-1]
            or [f for f, _ in keys] != [f for f, _ in original]):
        raise ValueError("Keep the original Copy Scale target, key count, endpoints and key times.")

    # Validate the entire edit before moving any keys. Only the source supplies
    # IDs, and the evaluated Blender slider never becomes a base override.
    control = row["controls"]["size"]
    expected = json.loads((source / "scene.json").read_bytes())
    curve, = expected["propertyAnimation"]["curves"]
    moves = {}
    for index, (frame, value) in enumerate(keys[1:-1], start=1):
        if (type(value) is not float or not control["minimum"] <= value <= control["maximum"]
                or struct.unpack("f", struct.pack("f", value))[0] != value):
            raise ValueError(f"Copy Scale at frame {frame} needs an in-range Float32 value.")
        previous = original[index][1]
        if value != previous:
            curve["keys"][index]["value"]["scalar"]["_0"] = value
            moves.setdefault(value - previous, []).append(spec["ids"][index])
    for delta, ids in moves.items():
        call("animation_edit", operation="move", clip=spec["clip"], curves=[spec["curve"]],
             keys=ids, frames=0, value=delta)
    return expected


def verify_scale(call, spec, keys):
    report = call("animation_curves", clip=spec["clip"])
    curves = report["curves"]
    if (report["clip"] != spec["clip"] or report["fps"] != 24 or len(curves) != 1
            or curves[0]["curve"] != spec["curve"] or [k["key"] for k in curves[0]["keys"]] != spec["ids"]
            or [[k["frame"], k["value"]] for k in curves[0]["keys"]] != keys):
        raise ValueError("Reopened Copy Scale key identities, times or values changed.")


def ring_profile(call, source, name, reference, animated=False):
    flag = "--animated-scale" if animated else "--nested-ring"
    scene = json.loads((source / "scene.json").read_bytes())
    hosts = [o for o in scene["objects"] if o["name"] == name]
    if len(hosts) != 1 or len(name.encode()) > 63 or not hosts[0].get("geometryGraph"):
        raise ValueError(f"{flag} needs one uniquely named mesh with Geometry Nodes (up to 63 UTF-8 bytes).")
    host, = hosts
    key, graph = host["id"], host["geometryGraph"]
    if host["kind"] != "mesh" or graph["name"] != "Radial Array":
        raise ValueError(f"{flag} needs a Radial Array on a plain cube.")
    shape, fixed, mesh = ring_structure(source, host, len(reference[2]))
    if (fixed, mesh) != reference[1:]:
        raise ValueError(f"Keep the original plain cube, identity transform and unmodified mesh for {flag}.")
    if shape != reference[0]:
        raise ValueError("Unsupported nested ring. Keep the Ring and Marked Ring wiring, inputs and "
                         "height_m face field (Position Y) intact.")
    controls = {i["id"]: i for i in call("geo_nodes_get", object=key)["inputs"]}
    if set(graph.get("inputValues", {})) - set(controls):
        raise ValueError("Unknown nested ring input override.")
    groups = {g["name"]: g["id"] for g in graph["groups"]}
    row = dict(name=name, graph=graph["id"], kind="nested-ring", groups=groups, controls=controls)
    if animated:
        row["scale"] = scale_profile(call, source, scene, host, controls["size"])
    else:
        animation = scene.get("propertyAnimation", {})
        for track in animation.get("curves", []) + animation.get("drivers", []):
            paths = [track["target"], *track.get("variables", {}).values()]
            if any(p["owner"].lower() == key.lower() for p in paths):
                raise ValueError(f"{name} must be static. Remove keyframes and drivers affecting or reading this object.")
        for clip in (source / "clips").glob("*.json"):
            data = json.loads(clip.read_bytes())
            if data.get("action") or any(c["targetObjectID"].lower() == key.lower() for c in data["channels"]):
                raise ValueError("--nested-ring cannot transfer actions or animated host transforms.")
    return {key: row}


def edit_ring(call, source, records, replies):
    key, = records
    row = records[key]
    if "scale" in row:
        if set(replies) != {key}:
            raise ValueError("Return only the selected animated nested ring.")
        return edit_scale(call, source, row, replies[key]), {}
    if set(replies) != {key} or replies[key]["graph"] != row["graph"] or set(replies[key]["values"]) != {"size"}:
        raise ValueError("Return just the original nested ring Copy Scale.")
    value = replies[key]["values"]["size"]
    control = row["controls"]["size"]
    if type(value) is not float or not math.isfinite(value) or not control["minimum"] <= value <= control["maximum"]:
        raise ValueError("Copy Scale must be a finite float inside the original range.")
    expected = json.loads((source / "scene.json").read_bytes())
    # A no-op must preserve the native Double (and an absent override).
    original, = struct.unpack("f", struct.pack("f", control["value"]))
    if value != original:
        host = next(o for o in expected["objects"] if o["id"] == key)
        host["geometryGraph"].setdefault("inputValues", {})["size"] = {"type": "float", "value": value}
        call("geo_nodes_set_inputs", object=key, values={"size": value})
    return expected, {key: {"size": control["value"] if value == original else value}}


def ring_files(package):
    # Include unlisted sidecars. Refuse a lossy save instead of silently dropping one.
    files = {}
    for path in package.rglob("*"):
        if path.is_symlink():
            raise ValueError("Nested ring packages cannot contain symbolic links.")
        if path.is_file():
            digest = hashlib.sha256()
            with path.open("rb") as stream:
                for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                    digest.update(chunk)
            files[str(path.relative_to(package))] = digest.digest()
    return files


def check_ring_package(source, original, result, expected):
    def metadata(package):
        manifest = json.loads((package / "manifest.json").read_bytes())
        # A normal save advances the generation, timestamp and scene inventory.
        for field in ("generation", "savedAt"):
            manifest.pop(field, None)
        manifest["inventory"] = [m for m in manifest["inventory"] if m["path"] != "scene.json"]
        return manifest

    actual = ring_files(result)
    allowed = {"scene.json", "manifest.json"}
    # CLI saves omit the Finder thumbnail. Even a directory at that path is a replacement.
    omitted_preview = ("preview.png" in original and "preview.png" not in actual
                       and not (result / "preview.png").exists())
    if omitted_preview:
        allowed.add("preview.png")
    changed = sorted(k for k in (original.keys() | actual.keys()) - allowed if original.get(k) != actual.get(k))
    if changed:
        raise ValueError("Reopened package differs outside the ring edit: " + ", ".join(changed[:3]))
    if metadata(source) != metadata(result) or json.loads((result / "scene.json").read_bytes()) != expected:
        raise ValueError("Reopened package differs outside the requested Copy Scale edit.")
    return omitted_preview


def copies_profile(call, source, scene, host, row, motion):
    label = host["name"] + " Copies"
    target = (host["id"].lower(), row["graph"].lower(), "count")
    if "driver" in motion.get(target, ()):
        raise ValueError(f"{label} has a driver. Only existing linear key values can transfer.")
    if target not in motion:
        raise ValueError(f"{label} needs an existing animated Copies curve.")
    clips = call("animation_clip")["clips"]
    if len(clips) != 1 or not clips[0]["active"] or clips[0]["readOnly"]:
        raise ValueError(f"{label} requires one active, editable clip.")
    clip = json.loads((source / "clips" / (clips[0]["clip"] + ".json")).read_bytes())
    start, end = clip["startFrame"], clip["endFrame"]
    if (clip["fps"] != 24 or clip.get("action") or clip.get("terminalFrame") is not None
            or not 0 <= start < end <= 1048574):
        raise ValueError(f"{label} requires a plain 24 fps clip with nonnegative Blender frames and no terminal key.")
    # The animated GLB preview uses AnimationEvaluator.bakedAction.
    if end - start + 1 > 100_000:
        raise ValueError(f"{label} needs at most 100,000 frames for the Blender preview, including both ends.")
    tracks = [c for c in scene["propertyAnimation"]["curves"] if geometry_target(c["target"]) == target]
    if (len(tracks) != 1 or tracks[0]["clipID"].lower() != clip["id"].lower()
            or tracks[0].get("channel") or tracks[0]["extrapolation"] != "constant"):
        raise ValueError(f"{label} requires one unmodified curve with constant extrapolation.")
    keys = []
    control = row["controls"]["count"]
    for key in tracks[0]["keys"]:
        frame, remainder = divmod(key["tick"] * clip["fps"], clip["ticksPerSecond"])
        value = key["value"]["scalar"]["_0"]
        if (remainder or not start <= frame <= end or key["interpolation"] != "linear"
                or key.get("inTangent") is not None or key.get("outTangent") is not None
                or int(value) != value or not control["minimum"] <= value <= control["maximum"]):
            raise ValueError(f"{label} needs linear, in-range integer keys on whole frames within the clip.")
        keys.append([frame, int(value)])
    if len({v for _, v in keys}) < 2:
        raise ValueError(f"{label} needs at least two distinct values.")
    # Exempt only this exact target from the normal checks, including those
    # for older node bindings that MacPoly redirects on edit.
    del motion[target]
    return dict(clip=clip["id"], curve=tracks[0]["id"], start=start, end=end, keys=keys)


def profiles(call, source, choices, stock=None):
    scene = json.loads((source / "scene.json").read_bytes())
    motion = native_motion(scene.get("propertyAnimation", {}))
    objects = scene["objects"]
    names = {x["id"]: x["name"] for x in objects}
    records = {}
    animated, grouped = [], []
    for host in objects:
        if choices and host["name"] not in choices:
            continue
        if not host.get("geometryGraph"):
            continue
        key = host["id"]
        graph = call("geo_nodes_get", object=key)
        if graph["name"] not in PROFILES:
            continue
        kind, keys = PROFILES[graph["name"]]
        if list(names.values()).count(host["name"]) != 1 or len(host["name"].encode()) > 63:
            raise ValueError("Use unique object names up to 63 UTF-8 bytes: " + host["name"])
        inputs = {i["id"]: i for i in graph["inputs"]}
        if kind == "vine" and "leaf-spiral" in inputs:
            keys += " leaf-spiral"
        if (any(n["muted"] for n in graph["nodes"]) or any(k not in inputs for k in keys.split())
                or any(inputs[k]["kind"] not in (("bool",) if k in ("leaves", "facing") else ("int", "float"))
                       for k in keys.split())):
            raise ValueError(f"{host['name']} needs the unmodified {kind} starter interface")
        row = dict(kind=kind, name=host["name"], graph=graph["graphID"],
                   controls={k: inputs[k] for k in keys.split()})
        if stock is not None:
            if kind != "radial" or radial_structure(host["geometryGraph"]) != stock:
                raise ValueError(f"{host['name']} needs the stock Radial Array for --animated-copies.")
            row["copies"] = copies_profile(call, source, scene, host, row, motion)
        animated.extend(animated_controls(host, row["controls"], motion))
        if not supported_groups(host["geometryGraph"], kind):
            grouped.append(host["name"])
        if kind == "building":
            row["colors"] = {k: v["value"] for k, v in inputs.items() if v["kind"] == "color"}
        if kind == "scatter":
            row["avoid"] = names[inputs["avoid"]["value"]]
            if len(row["avoid"].encode()) > 63:
                raise ValueError("Shorten the scatter obstacle name to 63 UTF-8 bytes")
            if list(names.values()).count(row["avoid"]) != 1:
                raise ValueError("Give the scatter obstacle a unique name")
            count = inputs["count"]
            count["maximum"] = min(count["maximum"], max(512, 2 * count["value"]))
        records[key] = row
    if animated:
        raise ValueError(f"Animated MacPoly controls: {' • '.join(animated)}. "
                         "Only constant controls transfer. Keep the animated project and use a separate "
                         "copy with constant controls.")
    if grouped:
        raise ValueError(f"Unsupported Geometry Nodes groups on {' • '.join(grouped)}. "
                         "Use the unmodified starter. Custom groups and their attributes cannot transfer.")
    missing = set(choices) - {r["name"] for r in records.values()}
    if not records or missing:
        raise ValueError(f"Select a Radial Array, Building, Fence, Cable or Vine, or Scatter starter. Missing: {sorted(missing)}")
    return records


def prepare(call, records, folder):
    # Change only the transient MCP scene. Capture ordered candidate placements
    # BEFORE clearance filtering, and a normalized scale for every stone.
    for key, row in records.items():
        if row["kind"] == "scatter":
            call("geo_nodes_set_inputs", object=key, values=dict(
                count=row["controls"]["count"]["maximum"], clearance=0, smallest=1, largest=2))
        elif row["kind"] == "radial":
            # Stage only the original host mesh. Blender creates its own editable copies.
            call("geo_nodes_edit_graph", object=key,
                 steps=[{"do": "connect", "from": "Shape", "to": "Group Output"}])
        elif row["kind"] == "vine":
            # Even a bare cable needs ordered samples to reconstruct its path.
            call("geo_nodes_set_inputs", object=key, values={"leaves": True, "leaf-spacing": 0.05})
        elif row["kind"] == "fence":
            call("geo_nodes_set_inputs", object=key, values={"spacing": 0.05})
    result = call("export_glb", outputPath=str(folder / "stage.glb"), allowLoss=["all"])
    for warning in result.get("lost", []) + result.get("warnings", []):
        print("Blender preview:", warning)


def apply(call, records, replies):
    if set(replies) != set(records):
        raise ValueError("Missing or additional procedural objects. Export the source again.")
    expected = {}
    for key, row in records.items():
        controls = row["controls"]
        reply = replies[key]
        sliders = set(controls) - ({"count"} if "copies" in row else set())
        if row["graph"] != reply["graph"] or set(reply["values"]) != sliders:
            raise ValueError("The starter interface changed. Export the source again.")
        edits = {}
        for k, value in reply["values"].items():
            control = controls[k]
            if control["kind"] == "bool":
                if type(value) is not bool:
                    raise ValueError(f"{k} must be a switch")
                if control["value"] != value:
                    edits[k] = value
                continue
            if type(value) not in (int, float) or not math.isfinite(value):
                raise ValueError(f"Invalid value for {k}")
            if control["kind"] == "int" and type(value) is not int:
                raise ValueError(f"{k} must be an integer")
            if "copies" in row:
                # These sliders are read-only. Compare to the actual Float32 sent
                # to Blender so even one representable step counts as an edit.
                original, = struct.unpack("f", struct.pack("f", control["value"]))
                if value == original:
                    continue
            elif math.isclose(control["value"], value, rel_tol=1.e-7):
                continue  # Preserve the default bridge's tolerance for Double values.
            if not control["minimum"] <= value <= control["maximum"]:
                raise ValueError(f"{row['name']} {k} outside starter range")
            edits[k] = value
        if edits:
            if "copies" in row:
                raise ValueError("Only Copies key values can change with --animated-copies. Other sliders changed: "
                                 + ", ".join(edits))
            call("geo_nodes_set_inputs", object=key, values=edits)
            expected[key] = edits
    return expected


def edit_copies(call, source, row, reply):
    # Use IDs from the original, never an editable Blender property, to
    # select the existing keys. Keep a complete expected scene for reopening.
    spec, keys = row["copies"], reply["keys"]
    if (reply["curve"] != spec["curve"] or [f for f, _ in keys] != [f for f, _ in spec["keys"]]
            or len({v for _, v in keys}) < 2):
        raise ValueError("Keep the original Copies curve, key count and frame numbers with distinct values.")
    scene = json.loads((source / "scene.json").read_bytes())
    track, = [c for c in scene["propertyAnimation"]["curves"] if c["id"] == spec["curve"]]
    control = row["controls"]["count"]
    moves = {}
    for key, (_, value) in zip(track["keys"], keys):
        if type(value) is not int or not control["minimum"] <= value <= control["maximum"]:
            raise ValueError("Copies must be an integer within the starter range.")
        scalar = key["value"]["scalar"]
        if value != scalar["_0"]:
            moves.setdefault(value - scalar["_0"], []).append(key["id"])
            scalar["_0"] = value
    for delta, ids in moves.items():
        call("animation_edit", operation="move", clip=spec["clip"], curves=[spec["curve"]],
             keys=ids, frames=0, value=delta)
    return scene


def check_copies_drivers(call, scene, host, row):
    # Every dependency chain starts with a variable reading this exact input.
    target = (host.lower(), row["graph"].lower(), "count")
    if not any(geometry_target(path) == target for driver in scene["propertyAnimation"]["drivers"]
               for path in driver["variables"].values()):
        return

    spec = row["copies"]
    label = row["name"] + " Copies"

    def check(first, last):
        # Motion trails run native animation and driver diagnostics without
        # building meshes. Split a failed range to name the first bad frame.
        try:
            result = call("motion_trails", objects=[host], clip=spec["clip"], startFrame=first, endFrame=last)
        except ValueError as exc:
            if first < last:
                mid = (first + last) // 2
                check(first, mid)
                check(mid + 1, last)
            detail = str(exc).removeprefix("motion_trails: ")
            with contextlib.suppress(ValueError, KeyError, TypeError):
                detail = json.loads(detail)["message"]
            for obj in scene["objects"]:
                if detail.startswith(obj["id"].upper() + "/"):
                    detail = obj["name"] + " " + detail.partition("/")[2]
                    break
            when = f"frame {first}" if first == last else f"frames {first}–{last}"
            raise ValueError(f"{label} failed native driver playback at {when}: {' '.join(detail.split())}") from exc
        if result["frameStep"] != 1 or result["paths"][0]["frames"] != list(range(first, last + 1)):
            raise ValueError(f"{label} could not verify driver playback on every frame.")

    # MotionTrails.sample increases its stride beyond 512 frames.
    for first in range(spec["start"], spec["end"] + 1, 512):
        check(first, min(first + 511, spec["end"]))


def other_members(project):
    manifest = json.loads((project / "manifest.json").read_bytes())
    return {m["path"]: m["sha256"] for m in manifest["inventory"] if m["path"] != "scene.json"}


def exchange(args):
    source, dest = args.source.resolve(), args.output.absolute()
    returning = args.edited is not None
    suffix = ".macpoly" if returning else ".blend"
    if dest.suffix.lower() != suffix or dest.exists() or dest.is_symlink():
        raise ValueError(f"Choose a new {suffix} destination")
    if any(parent.suffix.lower() == ".macpoly" for parent in dest.resolve().parents):
        raise ValueError("Keep the destination outside the source package")
    if args.animated_copies and len(args.object) != 1:
        raise ValueError("--animated-copies requires exactly one --object.")
    ring = args.nested_ring or args.animated_scale
    if ring and len(args.object) != 1:
        flag = "--animated-scale" if args.animated_scale else "--nested-ring"
        raise ValueError(f"{flag} requires exactly one --object.")
    original = ring_files(source) if ring else None
    omitted_preview = False
    digest = identity(source)
    with tempfile.TemporaryDirectory(prefix=".mp-geometry-", dir=dest.parent) as tmp, macpoly(args.cli) as call:
        folder = Path(tmp)
        stock = stock_radial(call, folder) if args.animated_copies else None
        reference = reference_ring(call, folder) if ring else None
        call("scene_open", path=str(source))
        if ring:
            records = ring_profile(call, source, args.object[0], reference, args.animated_scale)
            scope = "Only interior Copy Scale key values return." if args.animated_scale else "Only Copy Scale returns."
            print(f"Nested ring: only the selected object is previewed. {scope} "
                  "Blender presentation edits stay in Blender.")
        else:
            records = profiles(call, source, args.object, stock)
            if not returning:
                prepare(call, records, folder)
        (folder / "inputs.json").write_text(json.dumps({"source": digest, "objects": records}))
        command = [args.blender, "--background", "--factory-startup", "--disable-autoexec",
                   "--python-exit-code", "1", "--python", BLENDER_SCRIPT, "--", folder]
        if returning:
            command.append(args.edited.resolve())
        try:
            subprocess.run(command, check=True)
        except subprocess.CalledProcessError as exc:
            # Blender emits a traceback followed by process status lines. The
            # app displays the final argparse error, so forward validation
            # failures from this private exchange directory explicitly.
            report = folder / "bridge-error.txt"
            if report.is_file():
                with report.open(encoding="utf-8") as stream:
                    reason = " ".join(stream.read(600).split())
                if reason:
                    raise ValueError(reason) from exc
            raise ValueError(f"Blender could not complete the Geometry Nodes exchange (exit {exc.returncode}).") from exc
        result = folder / ("result" + suffix)
        if returning:
            replies = json.loads((folder / "changes.json").read_text())
            if ring:
                expected, changes = edit_ring(call, source, records, replies)
            else:
                changes = apply(call, records, replies)
            if args.animated_copies:
                host, = records
                expected = edit_copies(call, source, records[host], replies[host])
            call("scene_save", path=str(result))
            call("scene_open", path=str(result))
            if ring:
                omitted_preview = check_ring_package(source, original, result, expected)
                if args.animated_scale:
                    host, = records
                    verify_scale(call, records[host]["scale"], replies[host]["keys"])
                    print(records[host]["name"], "Copy Scale keys", replies[host]["keys"])
            if args.animated_copies:
                if (json.loads((result / "scene.json").read_bytes()) != expected
                        or other_members(result) != other_members(source)):
                    raise ValueError("Reopened scene differs from the requested Copies key edits.")
                if replies[host]["keys"] != records[host]["copies"]["keys"]:
                    check_copies_drivers(call, expected, host, records[host])
                print(records[host]["name"], "Copies keys", replies[host]["keys"])
            for key, values in changes.items():
                actual = {x["id"]: x["value"] for x in call("geo_nodes_get", object=key)["inputs"]}
                if any(actual[k] != v for k, v in values.items()):
                    raise ValueError("Reopened controls differ for " + records[key]["name"])
                print(records[key]["name"], values)
        if ring and ring_files(source) != original:
            raise ValueError("Source package changed during nested ring exchange.")
        if digest != identity(source) or dest.exists() or dest.is_symlink():
            raise ValueError("Source or destination changed during exchange")
        result.rename(dest)
        if omitted_preview:
            print("Omitted preview.png from the returned package to avoid a stale Finder thumbnail.")
        print(f"{dest} • {len(records)} editable modifier(s)")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Original .macpoly package, unchanged in both directions")
    parser.add_argument("output", type=Path, help="New .blend file, or new .macpoly package with --edited")
    parser.add_argument("--edited", type=Path, help="Return modifier values from this edited .blend")
    profile = parser.add_mutually_exclusive_group()
    profile.add_argument("--nested-ring", action="store_true",
                         help="Edit only Copy Scale on one static Ring inside Marked Ring with face height_m.")
    profile.add_argument("--animated-scale", action="store_true",
                         help="Edit interior values of 3 to 8 existing linear Copy Scale keys on one nested ring.")
    profile.add_argument("--animated-copies", action="store_true",
                         help="Edit only existing linear Copies keys on one --object with a stock Radial Array.")
    parser.add_argument("--object", action="append", default=[], help="Limit to named starters. Repeat on return.")
    parser.add_argument("--cli", default=os.getenv("MACPOLY_CLI") or shutil.which("macpoly")
                        or "/Applications/MacPoly.app/Contents/Helpers/macpoly")
    parser.add_argument("--blender", default=os.getenv("BLENDER") or shutil.which("blender")
                        or "/Applications/Blender.app/Contents/MacOS/Blender")
    try:
        exchange(parser.parse_args())
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
