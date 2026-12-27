"""Exchange editable MacPoly starter controls with Blender's Geometry Nodes modifier."""
import argparse
import contextlib
import hashlib
import json
import math
from pathlib import Path
import os
import shutil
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


def native_motion(animation):
    # Check every clip, including inactive ones. A driver's variables only read
    # their inputs. Its target is the control it overrides.
    motion = {}
    for collection, reason in (("curves", "keyframes"), ("drivers", "driver")):
        for track in animation.get(collection, []):
            path = track["target"]
            if path["channel"] == "geometryInput":
                target = (path["owner"].lower(), path["element"].lower(), path["key"])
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


def profiles(call, source, choices):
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
        if row["graph"] != reply["graph"] or set(reply["values"]) != set(controls):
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
            # Blender sockets use single precision. Leave untouched Double values alone.
            if math.isclose(control["value"], value, rel_tol=1.e-7):
                continue
            if not control["minimum"] <= value <= control["maximum"]:
                raise ValueError(f"{row['name']} {k} outside starter range")
            edits[k] = value
        if edits:
            call("geo_nodes_set_inputs", object=key, values=edits)
            expected[key] = edits
    return expected


def exchange(args):
    source, dest = args.source.resolve(), args.output.absolute()
    returning = args.edited is not None
    suffix = ".macpoly" if returning else ".blend"
    if dest.suffix.lower() != suffix or dest.exists() or dest.is_symlink():
        raise ValueError(f"Choose a new {suffix} destination")
    if any(parent.suffix.lower() == ".macpoly" for parent in dest.resolve().parents):
        raise ValueError("Keep the destination outside the source package")
    digest = identity(source)
    with tempfile.TemporaryDirectory(prefix=".mp-geometry-", dir=dest.parent) as tmp, macpoly(args.cli) as call:
        folder = Path(tmp)
        call("scene_open", path=str(source))
        records = profiles(call, source, args.object)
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
            changes = apply(call, records, json.loads((folder / "changes.json").read_text()))
            call("scene_save", path=str(result))
            call("scene_open", path=str(result))
            for key, values in changes.items():
                actual = {x["id"]: x["value"] for x in call("geo_nodes_get", object=key)["inputs"]}
                if any(actual[k] != v for k, v in values.items()):
                    raise ValueError("Reopened controls differ for " + records[key]["name"])
                print(records[key]["name"], values)
        if digest != identity(source) or dest.exists() or dest.is_symlink():
            raise ValueError("Source or destination changed during exchange")
        result.rename(dest)
        print(f"{dest} • {len(records)} editable modifier(s)")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Original .macpoly package, unchanged in both directions")
    parser.add_argument("output", type=Path, help="New .blend file, or new .macpoly package with --edited")
    parser.add_argument("--edited", type=Path, help="Return modifier values from this edited .blend")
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
