"""Compare one reviewed performance with the generated Python client on the same local character."""
import argparse
from pathlib import Path

from customize import script_run
from hosts import STARTERS, connection

ACTING = dict(glance=0.625, blink=1, breath=0.75, smile=0.875,
              speech="0 REST\n2 M\n5 IY\n10 T\n13 Y\n16 UW\n20 REST")


def program(body, rollback=False):
    code = f'''import macpoly
with macpoly.script("Portrait performance", needs=["tools.run"]) as scene:
    studio = scene.tools
    original = studio.character_studio_inspect(character={body!r}).result
    result = studio.character_studio_edit(character={body!r}, performance={ACTING!r}).result
    current = studio.character_studio_inspect(character={body!r}).result
    assert result["before"] == original["state"]
    assert result["after"] == current["state"]
    assert result["clipID"] == current["state"]["performanceClipID"] != original["state"]["performanceClipID"]
    assert "checkpoint" not in result
'''
    if rollback:
        code += f'    studio.character_studio_edit(character={body!r}, performance={{"blink": 1, "speech": "0 XX"}})\n'
    return code


def exercise(cli, call, project, output, extra):
    output.mkdir()
    opened = call("scene_open", path=str(project))
    assert not opened["requiresRepair"]
    before = opened["semanticHash"]
    actor, = call("character_studio_inspect")["characters"]
    body = actor["characterID"]

    def inspect():
        return call("character_studio_inspect", character=body)

    def curves(clip, owner):
        report = call("animation_curves", clip=clip, object=owner)
        assert "keysNotListed" not in report and report["clip"] == clip
        return report["curves"]

    def review(settings, **kwargs):
        return call("character_studio_review", character=body, performance=settings, **kwargs)

    def summary(rows):
        # Independent operations create new IDs. Compare the actual key data.
        result = {r["label"]: [{k: v for k, v in key.items() if k != "key"} for key in r["keys"]] for r in rows}
        assert len(result) == len(rows)
        return result

    original = inspect()
    state = original["state"]
    source = state["performanceClipID"]
    head = state["portraitID"]
    shirt, = [item["objectID"] for item in original["parts"] if item["kind"] == "garment"]
    source_clips = {r["clipID"]: r for r in original["clips"]}
    original_keys = curves(source, head)
    assert source in source_clips and len(original_keys) == 12

    def verify(current):
        clip = current["state"]["performanceClipID"]
        assert clip not in source_clips
        clips = {r["clipID"]: r for r in current["clips"]}
        assert clips.pop(clip)["lastFrame"] == source_clips[source]["lastFrame"]
        assert clips == source_clips
        for key in ("portrait", "portraitID", "scale", "measurements"):
            assert current["state"][key] == state[key], key
        for key in ("parts", "skeletonID", "characterID"):
            assert current[key] == original[key], key
        assert curves(source, head) == original_keys
        face = summary(curves(clip, head))
        old = summary(original_keys)
        for channel in ("Blink", "Smile", "Jaw open"):
            label = channel + " Weight"
            assert face[label] != old[label], channel
        assert any(face[k] != old[k] for k in ("Gaze Weight", "Look leftward Weight", "Look down Weight"))
        for label in ("Speech spread Weight", "Speech round Weight"):
            assert max(k["value"] for k in face[label]) > 0, label
        breath = summary(curves(clip, body))["Portrait breath Weight"]
        assert breath == summary(curves(clip, shirt))["Portrait breath Weight"]
        assert max(k["value"] for k in breath) == ACTING["breath"]
        assert breath[0]["value"] == breath[-1]["value"] == 0
        return face, breath

    for invalid in ({}, {"blink": True}, {"glance": 1.01}, {"blink": -0.1}, {"smile": 1.1},
                    {"breath": -0.5}, {"speech": 3}, {"blink": 1, "speech": "0 XX"},
                    {"glance": 0.25, "typo": 1}, {"speech": "   ", "smile": 0}):
        review(invalid, refuse=True)
    review(ACTING, heightMeters=1.9, refuse=True)
    review(ACTING, portrait={"age": 0.5}, refuse=True)
    assert call("scene_inspect", limit=1)["semanticHash"] == before
    if extra:
        stale = review({"glance": -1})
        call("object_rename", object=head, newName="Acting check")
        refusal = call("character_studio_apply", checkpoint=stale["checkpoint"], accept=True, refuse=True)
        assert refusal["code"] == "DOCUMENT_CHANGED", refusal
        assert call("scene_undo")["semanticHash"] == before

    plan = review(ACTING)
    assert not plan["applied"] and plan["before"] == state
    assert plan["clipID"] == plan["after"]["performanceClipID"] != source
    assert plan["performance"] == ACTING and inspect()["state"] == state
    assert call("scene_inspect", limit=1)["semanticHash"] == before
    token = plan["checkpoint"]
    call("character_studio_apply", checkpoint=token, accept=False, refuse=True)
    result = call("character_studio_apply", checkpoint=token, accept=True)
    assert result["previousHash"] == before
    call("character_studio_apply", checkpoint=token, accept=True, refuse=True)
    current = inspect()
    assert current["state"] == plan["after"]
    expected = verify(current)
    assert call("scene_undo")["semanticHash"] == before
    assert inspect()["state"] == state
    assert call("scene_redo")["semanticHash"] == result["semanticHash"]
    if extra:
        assert review({"smile": 0.5})["before"] == current["state"]
    print("PASS MCP", project.stem, "source preserved, review, refusal, undo and redo", flush=True)

    destination, saved = script_run(cli, project, output, "Acting", program(body))
    reopened = call("scene_open", path=str(destination))
    assert not reopened["requiresRepair"] and reopened["semanticHash"] == saved
    assert verify(inspect()) == expected
    if extra:
        script_run(cli, project, output, "Rollback", program(body, rollback=True), refuse=True)
    assert call("scene_open", path=str(project))["semanticHash"] == before
    print("PASS Python", project.stem, "matched face and breath keys after reopening", destination, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("input", type=Path, help="Phase 24 output root")
    parser.add_argument("output", type=Path, help="A fresh output directory")
    parser.add_argument("names", nargs="*", help="Optional subset of the four starters")
    args = parser.parse_args()
    names = [name.capitalize() for name in (args.names or STARTERS)]
    if len(set(names)) != len(names) or not all(n.lower() in STARTERS for n in names):
        parser.error("Expected a list of distinct starter names")
    projects = []
    for name in names:
        direct = args.input.resolve() / name / (name + ".macpoly")
        replay = args.input.resolve() / name.lower() / "Customized.macpoly"
        projects.append(direct if direct.is_dir() else replay)
    if not all((p / "manifest.json").is_file() for p in projects):
        parser.error("Expected a customized project for each name")
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    cli = args.cli.resolve()
    with connection(cli) as invoke:
        for index, project in enumerate(projects):
            exercise(cli, invoke, project, out / names[index], extra=index == 0)
