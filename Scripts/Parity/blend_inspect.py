"""Check Blender inspection and authorized conversion on four routes with disposable files."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from keyboard import ROOT, build_probe
from blend_shared_slots import geometry_warning


def require(ok, message):
    if not ok:
        raise RuntimeError(str(message))


def mcp(cli, call, *tools):
    requests = [("initialize", dict(protocolVersion="2025-03-26", capabilities={},
                                    clientInfo=dict(name="BlendCheck", version="1")))]
    requests.extend(("tools/call", dict(name=name, arguments=args)) for name, args in tools)
    lines = "".join(json.dumps(dict(jsonrpc="2.0", id=i, method=method, params=params)) + "\n"
                    for i, (method, params) in enumerate(requests, 1))
    replies = {row["id"]: row["result"] for row in map(json.loads, call(cli, "mcp", stdin=lines).splitlines())}
    return [replies[i] for i in range(2, len(requests) + 1)]


def check_automation(cli, work, call, source, inventory):
    path = str(source)
    discovery, result, invalid, broken = mcp(
        cli, call, ("tools_find", dict(query="inspect Blender project")),
        ("tools_run", dict(tool="inspect_blend", settings=dict(path=path))),
        ("inspect_blend", dict(path=path, acceptLosses=True)),
        ("inspect_blend", dict(path=str(work / "Broken.blend"))))
    found = json.loads(discovery["content"][0]["text"])["tools"][0]
    require(found["name"] == "inspect_blend" and found["annotations"]["readOnlyHint"], found)
    require(json.loads(result["content"][0]["text"]) == inventory, "MCP inventory differs from CLI")
    require(invalid["isError"] and broken["isError"], "MCP accepted conversion settings or broken input")

    script = work / "inventory.py"
    script.write_text(f'''import macpoly
with macpoly.script("Review Blender materials", needs=["tools.run"]) as scene:
    report = scene.tools.inspect_blend(path={source.name!r}).result
    if report != {inventory!r}:
        raise RuntimeError("Python inventory differs from CLI")
''')
    command = [cli, "script", "run", script, "--libraries", ROOT / "Scripts", "--preview", "--json"]
    require("tools.run" in call(*command, "--files", work, code=3), "Missing tools.run refusal")
    require("--files" in call(*command, "--allow", "tools.run", code=3), "Missing folder refusal")
    call(*command, "--allow", "tools.run", "--files", work)


def check_package(package, hidden):
    """Measure the saved values directly. The fixture uses binary fractions."""
    expected = {"Green": [.125, .5, .25, 1], "Border": [.5, .125, .75, 1], "Local": [.5, .25, .125, 1]}
    assignments = {"Left": ["Green", "Local", None, None, "Local", None],
                   "Right": [None, "Border", None, "Green", None, "Local"]}
    materials = [json.loads(path.read_text()) for path in (package / "materials").glob("*.json")]
    names = {m["id"]: m["name"] for m in materials}
    colors = {m["name"]: m["baseColorFactor"] for m in materials}
    scene = json.loads((package / "scene.json").read_text())
    objects = scene["objects"]
    require(len(objects) == 2 and objects[0]["meshID"] and objects[0]["meshID"] == objects[1]["meshID"],
            (package, "missing shared mesh"))
    if hidden:
        require(len(materials) == len(names) == len(colors) == 2, (package, materials))
        by_color = {tuple(m["baseColorFactor"]): m["id"] for m in materials}
        local = by_color[(.125, .25, .875, 1)]
        linked = by_color[(.125, .5, .25, 1)]
        left, right = objects
        require(names[local] == "Green" and [left["name"], right["name"]] == ["Left", "Right"]
                and left["materialSlots"] == [local] and right["materialSlots"] == [None], (package, objects))
        require(scene["blendSlotLinksV1"] == [
            dict(mesh=left["meshID"], defaults=[linked], users=[dict(id=o["id"], flags="1") for o in objects])
        ], (package, "wrong hidden mesh default or explicit object links"))
        return dict(colors=colors, meshDefault=names[linked], slots=dict(Left=[names[local]], Right=[None]))

    require(len(materials) == len(names) == 3 and None not in names and colors == expected, (package, materials))
    slots = {o["name"]: [names[i] if i is not None else None for i in o["materialSlots"]] for o in objects}
    require(slots == assignments, (package, slots))
    by_name = {o["name"]: o for o in objects}
    require(scene["blendSlotLinksV1"] == [
        dict(mesh=by_name["Left"]["meshID"], defaults=by_name["Left"]["materialSlots"],
             users=[dict(id=by_name["Right"]["id"], flags="111111")])
    ], (package, "lost explicit material overrides"))
    return dict(colors=colors, slots=slots)


def check_conversion(cli, probe, call, work, source, inventory, inspection):
    targets = {name: work / f"{name}.macpoly" for name in ("Native", "CLI", "MCP", "Python")}
    flags = ["--accept-losses", "--library-root", work]
    settings = dict(path=str(source), destination=str(targets["MCP"]), libraryRoot=str(work))
    script = work / "convert.py"

    def python(label, *, approved=True, preview=False, grant=True, allow=True, code=3):
        script.write_text(f'''import macpoly
with macpoly.script("Convert linked materials", needs=["tools.run"]) as scene:
    report = scene.tools.convert_blend(path={source.name!r}, destination="Python.macpoly",
                                       library_root=".", accept_losses={approved}).result
    if report != {inventory!r}:
        raise RuntimeError("Python conversion inventory differs from inspection")
''')
        output = work / f"{label}-session.macpoly"
        mode = ["--preview"] if preview else ["--output", output]
        result = call(cli, "script", "run", script, "--libraries", ROOT / "Scripts", "--json", *mode,
                      *(["--allow", "tools.run"] if allow else []), *(["--files", work] if grant else []), code=code)
        require(output.is_dir() == (code == 0), (label, "unexpected script session output"))
        return result

    # The palette is still offline. Explicitly requesting library resolution
    # must fail here, even though an approved no-library conversion is possible.
    call(probe, source, targets["Native"], code=1)
    call(cli, "blend", "convert", source, targets["CLI"], *flags, code=3)
    offline, = mcp(cli, call, ("convert_blend", dict(settings, acceptLosses=True)))
    require(offline["isError"], "MCP silently dropped offline materials")
    python("offline")
    require(not any(work.rglob("*.macpoly")), "Published with an offline library")
    (work / "Palette.offline").rename(work / "Palette.blend")

    call(cli, "blend", "convert", source, targets["CLI"], "--library-root", work, code=4)
    found, refused = mcp(cli, call, ("tools_find", dict(query="convert_blend")),
                         ("convert_blend", dict(settings, acceptLosses=False)))
    tool = json.loads(found["content"][0]["text"])["tools"][0]
    require(tool["name"] == "convert_blend" and tool["annotations"]["readOnlyHint"] is False, tool)
    require(refused["isError"] and "acceptLosses" in refused["content"][0]["text"], refused)
    python("decline", approved=False)
    python("preview", preview=True)
    require("--files" in python("no-folder", grant=False), "Missing conversion folder refusal")
    require("tools.run" in python("no-tools", allow=False), "Missing conversion permission refusal")
    require(not any(work.rglob("*.macpoly")), "Conversion refusal created a package")

    if source.stem == "LinkedMesh":
        # Loss approval and folder access cannot provide a local mesh.
        call(probe, source, targets["Native"], code=1)
        call(cli, "blend", "convert", source, targets["CLI"], *flags, code=3)
        blocked, = mcp(cli, call, ("convert_blend", dict(settings, acceptLosses=True)))
        require(blocked["isError"] and geometry_warning(source.stem) in blocked["content"][0]["text"], blocked)
        python("blocked")
        require(not any(work.rglob("*.macpoly")), "Created a package for an unavailable mesh")
        return dict(refused=list(targets), offlineRefused=True, previewRefused=True)

    native = json.loads(call(probe, source, targets["Native"]))
    require(native["inspection"] == inspection and native["folderCancel"] == "unchanged"
            and Path(native["destination"]) == targets["Native"], "Native review, folder Cancel or destination differed")
    command = [cli, "blend", "convert", source, targets["CLI"], *flags]
    require(json.loads(call(*command)) == inventory, "CLI conversion inventory changed")
    request = ("convert_blend", dict(settings, acceptLosses=True))
    saved, = mcp(cli, call, request)
    require(not saved["isError"] and json.loads(saved["content"][0]["text"]) == inventory, saved)
    python("success", code=0)
    measurements = {}
    for name, package in targets.items():
        call(cli, "validate", package, "--json")
        if source.stem == "LinkedObject":
            objects = json.loads((package / "scene.json").read_text())["objects"]
            require(len(objects) == 1 and objects[0]["name"] == "Anchor" and objects[0]["meshID"], objects)
            measurements[name] = dict(objects=["Anchor"])
        else:
            measurements[name] = check_package(package, source.stem == "Hidden")

    def fingerprints():
        return {p.relative_to(work): hashlib.sha256(p.read_bytes()).hexdigest()
                for package in targets.values() for p in package.rglob("*") if p.is_file()}

    published = fingerprints()
    call(*command, code=5)
    conflict, = mcp(cli, call, request)
    require(conflict["isError"] and "destination" in conflict["content"][0]["text"], conflict)
    python("conflict")
    require(published == fingerprints(), "A refused conversion changed package contents")
    return dict(routes=list(measurements), **measurements["Native"], folderCancel="unchanged",
                offlineRefused=True, overwriteRefused=list(targets), previewRefused=True)


def run(derived, blender, work):
    cli = derived / "Build/Products/Debug/macpoly"
    # Apple's Python can set SDKROOT to an older Command Line Tools SDK.
    # Compile the probe with the selected Xcode's SDK, as the app build does.
    os.environ["SDKROOT"] = subprocess.check_output(
        ["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True, timeout=15).strip()
    probe = build_probe(derived, work, Path(__file__).with_suffix(".swift"))
    shared = work / "Shared"
    shared.mkdir()
    result = check_fixture(cli, probe, blender, shared, "Library")
    for mode in ("Hidden", "Panel", "LinkedObject", "LinkedMesh"):
        case = work / mode
        case.mkdir()
        if mode in ("Hidden", "Panel"):
            (case / "Palette.blend").write_bytes((shared / "Palette.blend").read_bytes())
        result[mode.lower()] = check_fixture(cli, probe, blender, case, mode)
    return result


def check_fixture(cli, probe, blender, work, mode):
    fixture = Path(__file__).with_name("blend_shared_slots.py").resolve()
    env = dict(os.environ, HOME=str(work), CFFIXED_USER_HOME=str(work), TMPDIR=str(work),
               MACPOLY_ISOLATED_DEFAULTS="1", MACPOLY_RECOVERY_DIR=str(work / "Recovery"),
               MACPOLY_SIMULATE_NO_METAL="1", MACPOLY_OFFSCREEN="1",
               BLENDER_USER_RESOURCES=str(work / "Blender"), OMP_NUM_THREADS="1")

    def call(*args, code=0, timeout=30, stdin=None):
        result = subprocess.run(args, cwd=work, env=env, text=True, input=stdin, capture_output=True, timeout=timeout)
        require(result.returncode == code, (args, result.returncode, result.stdout[-1200:], result.stderr[-1200:]))
        return result.stdout

    # Each fixture produces a source and a separate Blender edit. Keep
    # all inputs immutable while probing the application.
    call(blender, "-b", "--factory-startup", "--disable-autoexec", "--offline-mode", "-t", "1",
         "--python-exit-code", "1", "--python", fixture, "--", mode, work, timeout=90)
    source, palette = work / f"{mode}.blend", work / "Palette.blend"
    original = source.read_bytes()
    (work / "Broken.blend").write_bytes(original[:40])
    library = palette.read_bytes()
    inventory = json.loads(call(cli, "blend", "inspect", source))
    require(inventory["sourceSHA256"] == hashlib.sha256(original).hexdigest(), "CLI inspected another fixture")
    losses = inventory["conversionLosses"]
    if mode in ("LinkedObject", "LinkedMesh"):
        linked_ids = ("OBRemotePanel",) if mode == "LinkedObject" else ("MERemoteShape",)
        require(len(losses) == 2 and geometry_warning(mode) in losses, losses)
    elif mode == "Hidden":
        linked_ids = ("MAGreen",)
        require(len(losses) == 2 and any(line.startswith("Mesh Mask ") and "hidden" in line
                                          and 'slot 1 (DATA) “Green”' in line for line in losses), losses)
    else:
        linked_ids = ("MAGreen", "MABorder")
        if mode == "Panel":
            require(len(losses) == 5 and any(line.startswith("Mesh Tile has custom split normals.") for line in losses)
                    and any("Object transform actions" in line for line in losses), losses)
        else:
            require(len(losses) == 3, losses)
        for name, binding in (("Left", "slot 1 (DATA) “Green”"), ("Right", "slot 2 (OBJECT) “Border”"),
                              ("Right", "slot 4 (OBJECT) “Green”")):
            require(any(line.startswith(f"Object {name}, mesh Tile ") and binding in line for line in losses), losses)
    require(not any("OBJECT to DATA" in line or "DATA to OBJECT" in line for line in losses), losses)
    call(cli, "blend", "convert", source, work / "Declined.macpoly", code=4)

    def files():
        return {p.relative_to(work): hashlib.sha256(p.read_bytes()).hexdigest()
                for p in work.rglob("*.blend")}

    originals = files()
    for online in (True, False):
        if not online:
            palette = palette.rename(work / "Palette.offline")
            require(json.loads(call(cli, "blend", "inspect", source)) == inventory, "Offline inventory changed")
        before = files()
        check_automation(cli, work, call, source, inventory)
        text = json.loads(call(probe, source))["inspection"]
        warning_text, separator, resources = text.partition("\n\n")
        require(separator and warning_text.splitlines() == losses, ("Different native review", text[:1400]))
        require(all(f"{name}  ·  ID  (linked)" in resources for name in linked_ids),
                "Missing linked resource rows")
        require(before == files() and original == source.read_bytes() and library == palette.read_bytes(),
                "Inspection modified a project or wrote a copy")
        require(not any(work.rglob("*.macpoly")), "Refusal or Cancel created a package")
    conversion = check_conversion(cli, probe, call, work, source, inventory, text)
    require(files() == originals, "Conversion changed the Blender files")
    return dict(controller="inspectBlend", response="Cancel", alerts=2, activation=False, conversion=conversion,
                sourceSHA256=inventory["sourceSHA256"], conversionLosses=losses,
                matchingInventories=["CLI", "stdio MCP", "Python"], discoveryVerified=True, grantsVerified=True,
                offlineInventoryMatched=True, documentUnchanged=True, inputFilesUnchanged=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--derived-data", type=Path, default=os.getenv("MACPOLY_DERIVED_DATA", ROOT / ".build/DerivedData"))
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    with TemporaryDirectory(prefix="blend-inspect-", dir=ROOT / ".build") as temp:
        print(json.dumps(run(args.derived_data.resolve(), args.blender.resolve(), Path(temp)), indent=2, ensure_ascii=False))
