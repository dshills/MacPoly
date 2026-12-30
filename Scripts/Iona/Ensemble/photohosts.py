"""Compare paired photo fitting on one disposable standalone or attached portrait."""
import argparse
import json
from pathlib import Path
import subprocess

from hosts import LIBRARIES, connection


NAMES = ("Photo eyes", "Photo nose", "Photo mouth", "Photo jaw")
WEIGHTS = (0.625, 0.75, 0.875, 0.5)


def maps(package):
    """Compare actual stored offsets, including the packed form on skinned portraits."""
    objects = json.loads((package / "scene.json").read_bytes())["objects"]
    keys = {k["name"]: k["vertexDeltas"] for item in objects for k in item.get("shapeKeys", [])
            if k["name"] in NAMES}
    assert set(keys) == set(NAMES) and all(keys.values())
    return keys


def exercise(call, args):
    source = call("scene_open", path=str(args.project))
    assert not source["requiresRepair"]
    listing = call("character_studio_inspect")
    portrait, = listing["portraits"]
    head = portrait["portraitID"]
    target = head
    for actor in listing["characters"]:
        body = actor["characterID"]
        if call("character_studio_inspect", character=body)["state"].get("portraitID") == head:
            target = body
            break

    def inspect(who=head):
        return call("character_studio_inspect", character=who)["state"]

    def add(name, path):
        return call("scene_reference_picture", action="add", name=name, path=str(path), visible=False)["pictureID"]

    front, profile = add("Fit front", args.front), add("Fit side", args.profile)
    pair = dict(frontPhoto=front, profilePhoto=profile)
    original = inspect()
    assert "photoFit" not in original["face"]
    baseline = call("scene_inspect", limit=1)["semanticHash"]
    for invalid in (dict(frontPhoto=front), dict(frontPhoto=profile, profilePhoto=front),
                    dict(**pair, age=0.5), dict(frontPhoto=str(args.front), profilePhoto=profile)):
        call("character_studio_review", character=head, refuse=True, **invalid)
    review = call("character_studio_review", character=target, **pair)
    assert review["semanticHash"] == baseline and not review["applied"]
    assert review["before"] == inspect(target)
    keys = review["after"]["face"]["photoFit"]
    assert tuple(k["shape"] for k in keys) == NAMES
    assert all(k["vertices"] > 0 and k["peakMM"] > 0 and k["weight"] == 1 for k in keys)
    token = review["checkpoint"]
    call("character_studio_apply", checkpoint=token, accept=False, refuse=True)
    assert inspect() == original
    applied = call("character_studio_apply", checkpoint=token, accept=True)
    assert applied["previousHash"] == baseline
    call("character_studio_apply", checkpoint=token, accept=True, refuse=True)
    assert inspect(target) == review["after"]
    assert inspect()["face"]["photoFit"] == keys
    assert call("scene_undo")["semanticHash"] == baseline
    assert inspect() == original
    assert call("scene_redo")["semanticHash"] == applied["semanticHash"]
    for key, weight in zip(keys, WEIGHTS):
        reply = call("shape_key_set_weight", object=head, shapeKey=key["id"], weight=weight)
        assert reply["weight"] == weight
    final = inspect()
    assert tuple(k["weight"] for k in final["face"]["photoFit"]) == WEIGHTS
    assert [k for k in final["shapeKeys"] if k["name"] not in NAMES] == original["shapeKeys"]
    result = args.output / "Reviewed.macpoly"
    call("scene_save", path=str(result))
    assert not call("scene_open", path=str(result))["requiresRepair"]
    assert inspect() == final
    print("PASS MCP", "attached" if target != head else "standalone", head, NAMES, WEIGHTS, flush=True)

    script = args.output / "Fit.py"
    script.write_text(f'''import macpoly

with macpoly.script("Paired photo fit", needs=["tools.run"]) as scene:
    front = scene.tools.scene_reference_picture(action="add", name="Fit front", path={str(args.front)!r}, visible=False).result
    side = scene.tools.scene_reference_picture(action="add", name="Fit side", path={str(args.profile)!r}, visible=False).result
    head = {head!r}
    fit = scene.tools.character_studio_edit(character=head, front_photo=front["pictureID"], profile_photo=side["pictureID"]).result
    assert "checkpoint" not in fit
    assert fit["after"] == scene.tools.character_studio_inspect(character=head).result["state"]
    for name, value in zip({NAMES!r}, {WEIGHTS!r}):
        scene.tools.shape_key_set_weight(object=head, shape_key=name, weight=value)
''')
    command = [args.cli, "script", "run", script, "--libraries", LIBRARIES, "--allow", "tools.run", "--json"]
    denied = args.output / "Denied.macpoly"
    blocked = subprocess.run([*command, "--output", denied], capture_output=True, text=True)
    assert blocked.returncode and not denied.exists() and "--files" in blocked.stderr + blocked.stdout, blocked.stderr[-500:]
    saved = args.output / "Script.macpoly"
    run = subprocess.run([*command, "--project", args.project, "--output", saved, "--files", args.front.parent],
                         capture_output=True, text=True)
    assert run.returncode == 0, (run.stdout[:500], run.stderr[-500:])
    reopened = call("scene_open", path=str(saved))
    assert not reopened["requiresRepair"] and reopened["semanticHash"] == json.loads(run.stdout)["documentHash"]
    assert inspect() == final
    offsets = maps(saved)
    assert maps(result) == offsets
    print("PASS Python folder refusal, four exact saved maps, weights and reopen", saved, flush=True)
    if args.native:
        assert maps(args.native) == offsets
        print("PASS native maps", args.native, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("cli", "project", "front", "profile", "output"):
        parser.add_argument(name, type=lambda p: Path(p).resolve())
    parser.add_argument("--native", type=Path, help="Optional matching UI-fitted project, same original and photos")
    args = parser.parse_args()
    if args.front.parent != args.profile.parent:
        parser.error("Keep the two reference photos in one folder for --files.")
    args.output.mkdir()
    with connection(args.cli) as call:
        exercise(call, args)
