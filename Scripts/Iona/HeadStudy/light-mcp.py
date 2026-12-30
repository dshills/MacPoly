"""Compare reviewed edits and Python on a standalone or walking Head II project."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Ensemble"))
from customize import script_run
from hosts import connection


def skin(package):
    materials = (json.loads(file.read_bytes()) for file in (package / "materials").glob("*.json"))
    complexion, = [item for item in materials if item["name"] == "Complexion"]
    color = complexion["textures"]["baseColor"]
    pixels = package / "images" / (color["imageSHA256"] + "." + color["imageExtension"])
    assert sha256(pixels.read_bytes()).hexdigest() == color["imageSHA256"]
    return complexion


def exercise(call, args):
    def opened(project):
        reply = call("scene_open", path=str(project))
        assert not reply["requiresRepair"]
        return reply["semanticHash"]

    def inspect(target):
        return call("character_studio_inspect", character=target)["state"]

    before = opened(args.project)
    listing = call("character_studio_inspect")
    portrait, = listing["portraits"]
    head = portrait["portraitID"]
    target = head
    if listing["characters"]:
        actor, = listing["characters"]
        target = actor["characterID"]
        assert inspect(target)["portraitID"] == head
    states = {who: inspect(who) for who in {head, target}}
    start = states[target]["skinLightMode"]
    assert start in ("source", "detail")
    assert all(state["skinLightMode"] == start for state in states.values())
    choice = "softLids" if start == "detail" else "detail"

    def state_at(who, mode):
        return dict(states[who], relightSkin=mode != "source", skinLightMode=mode)

    def verify(enabled):
        for who in states:
            assert inspect(who) == state_at(who, choice if enabled else start)

    def review(enabled, **settings):
        mode = choice if enabled else start
        return call("character_studio_review", character=target, skinLightMode=mode, **settings)

    for invalid in (start != "source", 1, "true", None):
        call("character_studio_review", character=target, relightSkin=invalid, refuse=True)
    for invalid in (start, "on", True, None):
        call("character_studio_review", character=target, skinLightMode=invalid, refuse=True)
    review(True, relightSkin=True, refuse=True)
    review(True, portrait={"age": 0.25}, refuse=True)
    review(True, frontPhoto="Front", profilePhoto="Side", refuse=True)
    for who in states:
        call("objects_edit", objects=[who], locked=True)
        review(True, refuse=True)
        assert call("scene_undo")["semanticHash"] == before

    stale = review(True)
    call("object_rename", object=head, newName="Edited after review")
    refusal = call("character_studio_apply", checkpoint=stale["checkpoint"], accept=True, refuse=True)
    assert refusal["code"] == "DOCUMENT_CHANGED", refusal
    assert call("scene_undo")["semanticHash"] == before

    plan = review(True)
    assert not plan["applied"] and plan["semanticHash"] == before
    assert plan["before"] == states[target] and plan["after"] == state_at(target, choice)
    token = plan["checkpoint"]
    call("character_studio_apply", checkpoint=token, accept=False, refuse=True)
    verify(False)
    result = call("character_studio_apply", checkpoint=token, accept=True)
    assert result["previousHash"] == before
    after = result["semanticHash"]
    assert after != before
    call("character_studio_apply", checkpoint=token, accept=True, refuse=True)
    review(True, refuse=True)
    verify(True)
    assert call("scene_undo")["semanticHash"] == before
    verify(False)
    assert call("scene_redo")["semanticHash"] == after

    saved = args.output / "Reviewed.macpoly"
    call("scene_save", path=str(saved))
    assert opened(saved) == after
    verify(True)
    # The legacy true request must not silently reset a relit map to Even.
    call("character_studio_review", character=target, relightSkin=True, refuse=True)
    legacy_off = call("character_studio_review", character=target, relightSkin=False)
    assert legacy_off["after"] == state_at(target, "source")
    even = call("character_studio_review", character=target, skinLightMode="even")
    assert even["after"] == state_at(target, "even")
    call("character_studio_apply", checkpoint=even["checkpoint"], accept=True)
    back = review(True)
    assert back["after"] == plan["after"]
    call("character_studio_apply", checkpoint=back["checkpoint"], accept=True)
    verify(True)
    assert opened(saved) == after
    source, changed = skin(args.project), skin(saved)
    assert source["textures"]["baseColor"]["imageSHA256"] != changed["textures"]["baseColor"]["imageSHA256"]
    restored = args.output / "Restored.macpoly"
    reverse = review(False)
    assert reverse["after"] == states[target]
    off = call("character_studio_apply", checkpoint=reverse["checkpoint"], accept=True)["semanticHash"]
    call("scene_save", path=str(restored))
    assert opened(restored) == off and skin(restored) == source
    verify(False)
    if start == "source":
        legacy = call("character_studio_review", character=target, relightSkin=True)
        assert legacy["after"] == even["after"]
    else:
        call("character_studio_review", character=target, relightSkin=True, refuse=True)
    print("PASS MCP", "attached" if head != target else "standalone", before, after, flush=True)

    code = Path(__file__).with_name("light.py").read_text()
    if start == "detail":
        code = Path(__file__).with_name("soft-lids.py").read_text()
    script, digest = script_run(args.cli, args.project, args.output, "Script", code)
    assert opened(script) == digest == after and skin(script) == changed
    verify(True)
    reverse, digest = script_run(args.cli, script, args.output, "Reverse", code)
    assert opened(reverse) == digest == off and skin(reverse) == source
    verify(False)
    rollback = code + "    tools.character_studio_edit(character=head, relight_skin=False, age=0.5)\n"
    script_run(args.cli, args.project, args.output, "Rollback", rollback, refuse=True)
    assert opened(args.project) == before
    print("PASS Python on, off, rollback, matching package hashes and original texture", flush=True)
    if args.native:
        assert skin(args.native) == changed and opened(args.native) == after
        verify(True)
        print("PASS native relit package", after, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("cli", "project", "output"):
        parser.add_argument(name, type=lambda p: Path(p).resolve())
    parser.add_argument("--native", type=Path, help="Optional relit UI copy of the same project")
    args = parser.parse_args()
    if args.project in args.output.parents or (args.native and args.native.resolve() in args.output.parents):
        parser.error("Use a fresh output directory outside the source projects")
    args.output.mkdir(parents=True)
    with connection(args.cli) as call:
        exercise(call, args)
