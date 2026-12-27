#!/usr/bin/env python3
"""Compare natural Studio performances via headless MCP and the generated Python client.

Run from the repository root with an already-built CLI:
  python3 Scripts/StudioPortrait/Automation/compare.py /path/to/macpoly

Use --actor Theo, Robin or Guides for one case. --combined-theo replaces the
Theo input with a local Jump recipe carrying all three body profiles. The
printed temporary directory holds editable derivatives, not the originals.
Use --styled-dir with the saved v7 Theo and Robin inputs to check persistent
materials, lock/version transitions, appearance on reopen and GLB fallback.
All acceptances refer to fresh, disposable test documents and exports only.
"""
import argparse
import base64
import contextlib
import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import time

HERE = Path(__file__).resolve().parent
TOOLS = "character_studio_"


class Refusal(Exception):
    pass


@contextlib.contextmanager
def server(cli, folder, project=None):
    argv = [cli, "mcp", "--all-tools"]
    if project:
        argv.extend(["--file", project])
    with subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as proc:
        serial = 0

        def request(method, **params):
            nonlocal serial
            serial += 1
            proc.stdin.write(json.dumps(dict(jsonrpc="2.0", method=method, id=serial, params=params)) + "\n")
            proc.stdin.flush()
            reply = json.loads(proc.stdout.readline())
            if reply.get("id") != serial or "result" not in reply:
                raise RuntimeError(str(reply)[:500])
            return reply["result"]

        def call(name, **args):
            for key in ("inputPath", "outputPath"):
                if key in args:
                    args[key] = str(folder / args[key])
            reply = request("tools/call", name=name, arguments=args)
            text = reply["content"][0]["text"]
            if reply.get("isError"):
                raise Refusal(text)
            return json.loads(text), [base64.b64decode(i["data"]) for i in reply["content"] if i["type"] == "image"]

        try:
            request("initialize", protocolVersion="2025-03-26", capabilities={},
                    clientInfo=dict(name="Studio portrait QA", version="1"))
            yield call
        finally:
            proc.stdin.close()


def python_client(scene):
    from macpoly.script import ScriptError
    names = {"facePreset": "face_preset", "inputPath": "input_path", "outputPath": "output_path",
             "acceptReview": "accept_review", "portraitMaterials": "portrait_materials"}

    def call(name, **args):
        options = {names.get(k, k): v for k, v in args.items()}
        try:
            reply = getattr(scene.tools, name)(**options)
        except ScriptError as error:
            raise Refusal(str(error)) from error
        return reply.result, [pic.data for pic in reply.pictures]
    return call


def summary(info):
    state = info["state"]
    measured = state["measurements"]
    assert measured["weightedVertices"] == measured["vertices"] > 0
    assert info["hasFittedFace"]
    return dict(name=info["character"], bones=info["bones"], helpers=len(info["bodyDynamics"]),
                shapes=sorted(key["name"] for key in state["shapeKeys"]),
                parts=sorted([item["kind"], item["object"]] for item in info["parts"]),
                clips=sorted([clip["name"], clip["lastFrame"]] for clip in info["clips"]),
                height=round(measured["height"], 7), vertices=measured["vertices"])


def refusal(operation, reason):
    try:
        operation()
    except Refusal as error:
        assert reason.lower() in str(error).lower(), error
    else:
        raise AssertionError("Expected refusal: " + reason)


def portrait_options(studio, draft):
    """Reject unsupported combinations before writing. Both ways of clearing restore v5."""
    refusal(lambda: studio("recipe", preset="Theo", changes={"detail": "lowPoly", "portraitMaterials": True}),
            "natural face")
    refusal(lambda: studio("recipe", recipe=draft, facePreset="classic"), "natural face")
    refusal(lambda: studio("recipe", recipe=draft, changes={"portraitMaterials": "yes"}), "true, false or null")
    for clear in (False, None):
        ordinary = studio("recipe", recipe=draft, changes={"portraitMaterials": clear})["recipe"]
        assert ordinary["version"] == 5 and "portraitMaterials" not in ordinary
        assert studio("recipe", recipe=ordinary, changes={"portraitMaterials": True})["recipe"] == draft


def appearance(call, actor):
    hair = actor + " Hair"
    groom, _ = call("mesh_groom", object=hair, action="inspect")
    assert groom["count"] > 0 and groom["children"] == 1 and groom["segments"] > groom["count"]
    usage, _ = call("scene_inspect_material_usage", object=hair)
    assert {m["name"] for m in usage["materials"]} == {"Studio fibers", "Studio strand emitter"}
    return groom


PORTRAIT_MAPS = {
    " Skin": {"baseColor": "Studio complexion", "normal": "Studio pores",
              "metallicRoughness": "Studio lid moisture"},
    " Eyes": {"baseColor": "Optical iris", "normal": "Corneal slope"},
    " Eye Whites": {"baseColor": "Studio scleral tint"},
}


def native_maps(package, actor):
    files = (package / "materials").glob("*.json")
    materials = {m["name"]: m for m in (json.loads(f.read_bytes()) for f in files)}
    assert materials["Studio fibers"]["hairRoughness"] > 0
    assert materials["Studio strand emitter"]["alphaMode"] == "mask"
    assert materials[actor + " Skin"]["skinProfile"]["detail"] > 0
    for suffix, channels in PORTRAIT_MAPS.items():
        maps = materials[actor + suffix]["textures"]
        for channel in channels:
            binding = maps[channel]
            digest = binding["imageSHA256"]
            image = package / "images" / (digest + "." + binding["imageExtension"])
            assert binding["imageID"] and hashlib.sha256(image.read_bytes()).hexdigest() == digest


def check_fallback(gltf, hair, draft):
    # Only the weighted cut travels, never the invisible emitter or its guide paths.
    materials = gltf["materials"]
    for suffix, channels in PORTRAIT_MAPS.items():
        m = next(m for m in materials if m["name"] == draft["name"] + suffix)
        for channel, name in channels.items():
            owner = m if channel == "normal" else m["pbrMetallicRoughness"]
            index = owner[channel + "Texture"]["index"]
            image = gltf["images"][gltf["textures"][index]["source"]]
            assert image["name"] == name and gltf["bufferViews"][image["bufferView"]]["byteLength"] > 0
    assert all(m.get("name") != "Studio strand emitter" for m in materials)
    for part in gltf["meshes"][hair["mesh"]]["primitives"]:
        m = materials[part["material"]]
        color = m["pbrMetallicRoughness"]["baseColorFactor"]
        assert m.get("alphaMode", "OPAQUE") == "OPAQUE" and color[3] == 1
        assert all(abs(a - b) < 1e-6 for a, b in zip(color[:3], draft["hair"]))


def guides(studio, reopen, draft, styled):
    """Exercise a layered derivative. Natural short locks are not editable guide layers."""
    draft = studio("recipe", recipe=draft, changes={"layers": "layered"})["recipe"]
    options = dict(layer="Side Locks", side="left")
    offset = [0.01, 0.04, -0.02]
    first = studio("groom", recipe=draft, **options, guides=[0], tip=offset, sweep=[0.09, 0.02, 0.01])
    assert first["guides"][0]["tip"] == offset and first["guides"][0]["combed"]
    edited = first["recipe"]
    assert edited["version"] == (7 if styled else 5)
    if styled:
        edited = studio("recipe", recipe=edited, changes={"portraitMaterials": None})["recipe"]
        assert edited["version"] == 5
    # Out-of-order protection, an idempotent relock, then release only one.
    # Keep a single asymmetric stroke and deliberately switch to another cut.
    layer = options["layer"]
    protected = studio("groom", recipe=edited, layer=layer, guides=[2, 0], locked=True)
    assert [x["locked"] for x in protected["guides"]] == [True, False, True]
    held = protected["recipe"]
    assert held["version"] == 6
    assert studio("groom", recipe=held, layer=layer, guides=[0], locked=True)["recipe"] == held
    released = studio("groom", recipe=held, layer=layer, guides=[2], locked=False)
    assert [x["locked"] for x in released["guides"]] == [True, False, False]
    edited = released["recipe"]
    assert edited["version"] == 6
    other = studio("recipe", recipe=edited, changes={"layers": None})["recipe"]
    assert "layers" not in other and other["version"] == 6 and other["grooming"] == edited["grooming"]
    assert studio("recipe", recipe=other, changes={"layers": "layered"})["recipe"] == edited
    if styled:
        edited = studio("recipe", recipe=edited, changes={"portraitMaterials": True})["recipe"]
        assert edited["version"] == 7
    refit = studio("recipe", recipe=edited, changes={"head": 0.146, "posture": {"tilt": 4}})["recipe"]
    restored = reopen(refit, "guides")
    assert restored["head"] == 0.146 and restored["posture"]["tilt"] == 4
    assert restored["poseTracks"] == draft["poseTracks"]
    assert restored["upperBodyDynamics"] == draft["upperBodyDynamics"]
    state = studio("groom", recipe=restored, **options)
    guide = state["guides"][0]
    assert guide["tip"] == offset and guide["combed"] and guide["points"]
    assert guide["locked"]
    right = studio("groom", recipe=restored, layer=layer, side="right")["guides"][0]
    assert right["locked"] and not right["combed"] and right["tip"] != offset
    for operation, reason in [
        (lambda: studio("recipe", recipe=restored, changes={"grooming": None}), "locked"),
        (lambda: studio("groom", recipe=restored, layer=layer, guides=[2, 0], side="right",
                        sweep=[0.01, 0.03, 0], mirror=True), "protected"),
    ]:
        refusal(operation, reason)
    if styled:
        assert restored["portraitMaterials"] and restored["version"] == 7
        restored = studio("recipe", recipe=restored, changes={"portraitMaterials": False})["recipe"]
        assert restored["version"] == 6 and "portraitMaterials" not in restored
    unlocked = studio("groom", recipe=restored, layer=layer, guides=[0], locked=False)
    assert not any(row["locked"] for row in unlocked["guides"])
    assert unlocked["recipe"]["version"] == 5
    assert unlocked["recipe"]["grooming"] == first["recipe"]["grooming"]
    editable = studio("groom", recipe=unlocked["recipe"], layer=layer, guides=[0],
                      side="right", sweep=[0.01, 0.03, 0])
    assert editable["guides"][0]["combed"]
    assert not studio("inspect")["characters"]


def audit_glb(path, draft, frame, fps, report):
    # Read the actual delivery independently. Studio emits dense float animation
    # samplers at half frames. Never assume that frame 8 means sample index 8.
    data = path.read_bytes()
    magic, version, size, length, kind = struct.unpack_from("<4sIII4s", data)
    assert (magic, version, size, kind) == (b"glTF", 2, len(data), b"JSON")
    gltf = json.loads(data[20:20 + length])
    assert data[24 + length:28 + length] == b"BIN\0"
    animation = next(a for a in gltf["animations"] if a["name"] == draft["name"] + " " + draft["motion"].title())
    assert len(gltf["skins"][0]["joints"]) == report["bones"]
    assert sorted(a["name"] for a in gltf["animations"]) == sorted(name for name, _ in report["clips"])
    hair = next(n for n in gltf["nodes"] if n.get("name") == draft["name"] + " Hair")
    assert "skin" in hair
    if draft.get("portraitMaterials"):
        check_fallback(gltf, hair, draft)
    channel = next(c for c in animation["channels"] if c["target"]["path"] == "weights")
    node = gltf["nodes"][channel["target"]["node"]]
    names = gltf["meshes"][node["mesh"]]["extras"]["targetNames"]
    assert sorted(names) == report["shapes"]
    if draft.get("portraitMaterials"):
        # These edited fixtures keep the lid geometry on the animated body.
        parts = gltf["meshes"][node["mesh"]]["primitives"]
        lashes = [p for p in parts if gltf["materials"][p["material"]]["name"] == draft["name"] + " Lid lashes"]
        assert len(lashes) == 1 and "skin" in node
        lash = lashes[0]
        assert {"POSITION", "JOINTS_0", "WEIGHTS_0", "NORMAL"}.issubset(lash["attributes"])
        assert len(lash["targets"]) == len(names)
        count = gltf["accessors"][lash["indices"]]["count"]
        assert count % 90 == 0 and 50 <= count // 90 <= 112


    def values(key):
        sampler = animation["samplers"][channel["sampler"]]
        acc = gltf["accessors"][sampler[key]]
        view = gltf["bufferViews"][acc["bufferView"]]
        assert acc["componentType"] == 5126 and acc["type"] == "SCALAR" and view.get("byteStride", 4) == 4
        offset = 28 + length + view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        return struct.unpack_from("<%df" % acc["count"], data, offset)

    times, weights = values("input"), values("output")
    assert len(weights) == len(names) * len(times)
    index = next(i for i, t in enumerate(times) if abs(t * fps - frame) < 1e-4)
    sample = dict(zip(names, weights[len(names) * index:]))
    assert abs(sample["eyeBlinkLeft"] - 0.91) < 1e-5 and abs(sample["eyeBlinkRight"]) < 1e-5
    assert sample["eyeLookInRight"] > 0 and sample["eyeLookDownRight"] > 0
    report["morphsAtKey"] = sample


def exercise(call, folder, actor, sdk=False):
    def studio(tool, **args):
        start = time.monotonic()
        result, pictures = call(TOOLS + tool, **args)
        print(actor, tool, round(time.monotonic() - start, 2), flush=True)
        if tool == "preview":
            assert len(pictures) == 1
            return result, pictures[0]
        return result

    def reopen(draft, tag):
        file = tag + ".mpcharacter"
        studio("save", recipe=draft, outputPath=file)
        restored = studio("open", inputPath=file)["recipe"]
        assert restored == draft == json.loads((folder / file).read_bytes()), tag
        return restored

    source = studio("open", inputPath="source.mpcharacter")["recipe"]
    assert source == json.loads((folder / "source.mpcharacter").read_bytes())
    if actor == "Guides":
        return guides(studio, reopen, source, source["version"] == 7)
    assert source["name"] == actor and source["face"]["style"] == "natural"
    draft = studio("recipe", recipe=source, changes={"wearsHair": True, "part": 0.24})["recipe"]
    assert draft["wearsHair"] and draft["cut"] == "short" and draft["part"] == 0.24
    version = source["version"]
    assert version in ((2, 5, 7) if actor == "Theo" else (5, 7))
    styled = version == 7
    if styled:
        assert source["portraitMaterials"] is True
        portrait_options(studio, draft)
    assert draft["version"] == version
    frame = 8 if actor == "Theo" else 16
    for track, cue in [("head", {"degrees": {"turn": -12}}),
                       ("face", {"lidL": 0.91, "lidR": 0}),
                       ("eye", {"gaze": [0.31, -0.14]})]:
        side = {"side": "right"} if track == "eye" else {}
        keyed = studio("keys", recipe=draft, track=track, frame=frame, action="add", cue=cue, **side)
        draft = keyed["recipe"]
        assert any(row["frame"] == frame for row in keyed["keys"])
        for field, value in cue.items():
            assert keyed["sample"][field] == value, keyed["sample"]
    draft = studio("recipe", recipe=draft, changes={"head": 0.139})["recipe"]
    draft = reopen(draft, "edited")
    for key in ("breastDynamics", "lowerBodyDynamics", "upperBodyDynamics"):
        assert draft.get(key) == source.get(key)
    for name, track in source["poseTracks"].items():
        assert draft["poseTracks"][name] == track
    assert draft["head"] == 0.139 and draft["part"] == 0.24
    assert draft["version"] == version

    args = dict(recipe=draft, view="portrait", size=256, frame=frame)
    # Omitting the override follows the saved version 7 preference.
    override = {} if styled else {"portraitMaterials": True}
    enhanced, image = studio("preview", **args, **override)
    assert enhanced["portraitMaterials"] is True
    assert enhanced["face"]["lidL"] == 0.91 and enhanced["face"]["lidR"] == 0, enhanced["face"]
    assert enhanced["rightEye"]["gaze"] == [0.31, -0.14]
    assert enhanced["leftEye"]["gaze"] != enhanced["rightEye"]["gaze"]
    (folder / "portrait.png").write_bytes(image)
    if styled:
        off, plain = studio("preview", **args, portraitMaterials=False)
        assert plain != image and "portraitMaterials" not in off
        assert off["face"] == enhanced["face"] and off["rightEye"] == enhanced["rightEye"]
        (folder / "plain.png").write_bytes(plain)
        assert studio("open", inputPath="edited.mpcharacter")["recipe"] == draft

    assert not studio("inspect")["characters"]
    if sdk:
        added = studio("add", recipe=draft)
    else:
        review = studio("review_add", recipe=draft)
        assert not review["applied"] and not studio("inspect")["characters"]
        added = studio("apply", checkpoint=review["checkpoint"], accept=True)
        assert added["applied"] and added["characterID"] == review["characterID"]
    info = studio("inspect", character=added["characterID"])
    report = summary(info)
    helpers = 10 if actor == "Robin" else (12 if version >= 5 else 2)
    assert report["helpers"] == helpers and report["bones"] == 57 + helpers, report
    assert ["hair", actor + " Hair"] in report["parts"]
    assert ["garment", actor + " Shirt"] in report["parts"]
    assert report["name"] == actor and len(report["shapes"]) > 10
    assert [actor + " " + draft["motion"].title(), enhanced["lastFrame"]] in report["clips"]
    if styled:
        groom = appearance(call, actor)
        (folder / "groom.json").write_text(json.dumps(groom))
    check = studio("export", character=actor)
    assert not check["written"]
    if styled:
        assert "Attached strands and individual guide edits stay in MacPoly" in check["report"]
        assert "fitted hair mesh with its tint and motion" in check["report"]
        assert "Portrait textures travel" in check["report"] and "renderer" in check["report"]
        (folder / "report.txt").write_text(check["report"])
        refusal(lambda: studio("export", character=actor, outputPath="rejected.glb", acceptReview="bad"), "review")
        assert not (folder / "rejected.glb").exists()
    delivery = studio("export", character=actor, acceptReview=check["reviewID"], outputPath="actor.glb")
    assert delivery["written"] and delivery["report"] == check["report"]
    print(delivery["report"].splitlines()[:3], flush=True)
    if not sdk:
        undone, _ = call("scene_undo")
        assert undone["semanticHash"] == review["semanticHash"] and not studio("inspect")["characters"]
        if styled:
            assert call("scene_redo")[0]["semanticHash"] == added["semanticHash"]
            assert appearance(call, actor) == groom
            call("scene_save", path=str(folder / "inserted.macpoly"))
    audit_glb(folder / "actor.glb", draft, frame, enhanced["fps"], report)
    report["portrait"] = hashlib.sha256(image).hexdigest()
    (folder / "results.json").write_text(json.dumps(report, indent=2))


def run(cli, folder, actor, sdk, combined, styled_dir):
    folder.mkdir()
    source = HERE.parent / ("Theo.mpcharacter" if actor == "Theo" else "Contact.mpcharacter")
    if actor == "Theo" and combined:
        source = combined
    styled = bool(styled_dir)
    if styled:
        source = styled_dir / (("Robin" if actor == "Guides" else actor) + "-styled-v7.mpcharacter")
        assert json.loads(source.read_bytes())["version"] == 7
    shutil.copyfile(source, folder / "source.mpcharacter")
    package = folder / "inserted.macpoly"
    if sdk:
        script = folder / "study.py"
        shutil.copyfile(__file__, script)
        mode = ["--preview"] if actor == "Guides" else ["--output", package]
        subprocess.run([cli, "script", "run", script, *mode, "--libraries", HERE.parent.parent,
                        "--allow", "tools.run", "--files", folder, "--json", "--", "--sdk", actor], check=True)
    else:
        with server(cli, folder) as call:
            call("scene_new", template="empty")
            exercise(call, folder, actor)
    if actor == "Guides":
        return
    if sdk or styled:
        with server(cli, folder, package) as call:
            info, _ = call(TOOLS + "inspect", character=actor)
            result = json.loads((folder / "results.json").read_bytes())
            result.pop("portrait")
            result.pop("morphsAtKey")
            assert summary(info) == result
            if styled:
                assert appearance(call, actor) == json.loads((folder / "groom.json").read_bytes())
                native_maps(package, actor)
    with server(cli, folder) as call:
        call("scene_new", template="empty")
        imported, _ = call("import_scene", paths=[str(folder / "actor.glb")])
        assert imported["files"][0]["animated"], imported
        print(imported["files"][0]["comesIn"])
        hair, _ = call("rig_get_weights", object=actor + " Hair", limit=1)
        assert hair["matching"] > 0 and hair["points"][0]["bones"]


def main():
    if not __debug__:
        raise RuntimeError("Run without Python -O to keep the checks enabled.")
    if sys.argv[1:2] == ["--sdk"]:
        import macpoly
        with macpoly.script("Portrait automation QA", needs=["tools.run"]) as scene:
            exercise(python_client(scene), HERE, *sys.argv[2:], sdk=True)
        return
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("--actor", choices=["Theo", "Robin", "Guides"])
    fixtures = parser.add_mutually_exclusive_group()
    fixtures.add_argument("--combined-theo", type=Path)
    fixtures.add_argument("--styled-dir", type=Path, help="Folder with Theo-styled-v7.mpcharacter and Robin-styled-v7.mpcharacter")
    parser.add_argument("--via", choices=["mcp", "python"])
    args = parser.parse_args()
    if args.combined_theo and args.actor not in (None, "Theo"):
        parser.error("--combined-theo only applies to Theo")
    os.environ["MACPOLY_SIMULATE_NO_METAL"] = "1"
    root = Path(tempfile.mkdtemp(prefix="portrait-qa-")).resolve()
    print(root, flush=True)
    for actor in [args.actor] if args.actor else ["Theo", "Robin", "Guides"]:
        for via in [args.via] if args.via else ["mcp", "python"]:
            run(args.cli.resolve(), root / (actor + "-" + via), actor, via == "python", args.combined_theo, args.styled_dir)
        if not args.via:
            files = ["guides.mpcharacter"] if actor == "Guides" else ["results.json", "edited.mpcharacter", "portrait.png"]
            if args.styled_dir and actor != "Guides":
                files.append("plain.png")
            for file in files:
                left, right = (root / (actor + "-" + name) / file for name in ("mcp", "python"))
                assert left.read_bytes() == right.read_bytes(), (actor, file)
        print("PASS", actor, flush=True)


if __name__ == "__main__":
    main()
