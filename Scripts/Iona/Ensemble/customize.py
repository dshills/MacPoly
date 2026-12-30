"""Replay fitted body edits through MCP and a generated client on the same phase 23 project."""
import argparse
import json
from pathlib import Path
import subprocess

from hosts import LIBRARIES, STARTERS, connection, head

SLIDERS = dict(shoulders=0.25, chest=-0.125, waist=-0.375, hips=0.25, age=0.375, skinTone=-0.125)
NOSE = "Nose projection"


def script_run(cli, project, output, name, content, refuse=False):
    script = output / (name + ".py")
    destination = output / (name + ".macpoly")
    script.write_text(content)
    run = subprocess.run([cli, "script", "run", script, "--libraries", LIBRARIES, "--allow", "tools.run",
                          "--project", project, "--output", destination, "--json"],
                         capture_output=True, text=True)
    assert (run.returncode != 0) == refuse, (run.stdout[:500], run.stderr[-500:])
    record = json.loads(run.stdout)
    if refuse:
        assert record["status"] == "error" and record["errors"] and not destination.exists()
    else:
        assert record["status"] == "ok" and destination.is_dir()
        return destination, record["documentHash"]


def exercise(cli, call, project, directory, extra):
    output = directory / project.stem
    output.mkdir()
    initial = call("scene_open", path=str(project))
    assert not initial["requiresRepair"]
    actor, = call("character_studio_inspect")["characters"]
    body = actor["characterID"]

    def inspect():
        return call("character_studio_inspect", character=body)

    start = inspect()
    state = start["state"]
    face = state["portraitID"]
    assert state["portrait"] == dict.fromkeys(SLIDERS, 0), state.get("portrait")
    original = head(call, face)
    assert original["parentID"] == body
    expected = {item["id"]: item["weight"] for item in original["shapeKeys"]}
    nose, = [k for k in original["shapeKeys"] if k["name"] == NOSE]
    tweak = -0.25 if nose["weight"] != -0.25 else -0.375
    expected[nose["id"]] = tweak

    def verify(snapshot):
        assert snapshot["state"]["portrait"] == SLIDERS
        assert snapshot["state"]["portraitID"] == face
        assert snapshot["state"]["scale"] == state["scale"]
        for key in ("characterID", "skeletonID", "clips", "parts"):
            assert snapshot[key] == start[key], key
        found = call("scene_inspect", match=face)["objects"]
        obj, = [item for item in found if item["id"] == face]
        for key in ("meshID", "parentID", "translation", "rotationDegrees", "scale", "skinBinding"):
            assert obj[key] == original[key], key
        actual = {item["id"]: item["weight"] for item in obj["shapeKeys"]}
        assert all(actual.get(key) == value for key, value in expected.items())
        assert any(k["name"] == "Portrait age" and k["deltaCount"] > 0 for k in obj["shapeKeys"])

    def review(settings, **kwargs):
        return call("character_studio_review", character=body, portrait=settings, **kwargs)

    for invalid in ({}, {"age": 1.01, "chest": 0.25}, {"waist": -1.01, "skinTone": 0.5},
                    {"shoulders": True}, {"skinTone": None}, {"age": 0.25, "hip": 0.25}):
        review(invalid, refuse=True)
    review(SLIDERS, age=0.1, refuse=True)
    assert call("scene_inspect", limit=1)["semanticHash"] == initial["semanticHash"]
    stale = review({"waist": -0.5})
    signed = call("shape_key_set_weight", object=face, shapeKey=NOSE, weight=tweak)
    assert signed["weight"] == tweak
    error = call("character_studio_apply", checkpoint=stale["checkpoint"], accept=True, refuse=True)
    assert error["code"] == "DOCUMENT_CHANGED", error
    before = call("scene_inspect", limit=1)["semanticHash"]
    plan = review(SLIDERS)
    assert not plan["applied"] and plan["before"] == state
    assert plan["after"]["portrait"] == SLIDERS
    assert plan["semanticHash"] == before
    token = plan["checkpoint"]
    call("character_studio_apply", checkpoint=token, accept=False, refuse=True)
    result = call("character_studio_apply", checkpoint=token, accept=True)
    assert result["previousHash"] == before
    call("character_studio_apply", checkpoint=token, accept=True, refuse=True)
    after = inspect()
    assert after["state"] == plan["after"]
    verify(after)
    assert call("scene_undo")["semanticHash"] == before
    assert inspect()["state"] == state
    assert call("scene_redo")["semanticHash"] == result["semanticHash"]
    review(SLIDERS, refuse=True)
    if extra:
        original_keys = {k["id"] for k in state["shapeKeys"]}
        managed = [k for k in after["state"]["shapeKeys"] if k["id"] not in original_keys]
        assert managed, "Expected linked body controls on the carrier"
        call("character_studio_review", character=body, weights={managed[0]["name"]: 0}, refuse=True)
        call("shape_key_set_weight", object=face, shapeKey="Portrait age", weight=-0.5, refuse=True)
        call("shape_key_set_weight", object=body, shapeKey="Portrait chest", weight=-0.5, refuse=True)
        assert inspect()["state"] == after["state"]
        for patch in ({"age": 0}, {"hips": -0.25}):
            adjusted = review(patch)["after"]["portrait"]
            assert adjusted == {**SLIDERS, **patch}
        taller = review({"age": 0.25}, heightMeters=1.875)
        assert abs(taller["after"]["measurements"]["height"] - 1.875) < 1e-8
        call("character_studio_apply", checkpoint=taller["checkpoint"], accept=True)
        assert inspect()["state"] == taller["after"]
        resized, = call("scene_inspect", match=face)["objects"]
        for key in ("parentID", "translation", "rotationDegrees", "scale"):
            assert resized[key] == original[key]
        assert call("scene_undo")["semanticHash"] == result["semanticHash"]
    print("PASS MCP", project.stem, "signed face, six sliders, stale refusal, undo and redo", flush=True)

    code = f'''import macpoly
with macpoly.script("Customize portrait", needs=["tools.run"]) as scene:
    scene.tools.shape_key_set_weight(object={face!r}, shape_key={NOSE!r}, weight={tweak!r})
    change = scene.tools.character_studio_edit(character={body!r}, portrait={SLIDERS!r}).result
    current = scene.tools.character_studio_inspect(character={body!r}).result
    assert change["after"] == current["state"]
    assert change["after"]["portrait"] == {SLIDERS!r}
'''
    destination, saved = script_run(cli, project, output, "Customized", code)
    reopened = call("scene_open", path=str(destination))
    assert not reopened["requiresRepair"] and reopened["semanticHash"] == saved
    restored = inspect()
    verify(restored)
    assert restored["state"]["measurements"] == after["state"]["measurements"]
    if extra:
        failed = code + f'    scene.tools.character_studio_edit(character={body!r}, portrait={{"waist": 0.2, "age": -2}})\n'
        script_run(cli, project, output, "Rollback", failed, refuse=True)
    assert call("scene_open", path=str(project))["semanticHash"] == initial["semanticHash"]
    print("PASS Python", project.stem, "saved and reopened", destination, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("input", type=Path, help="A fitted .macpoly project or the phase 23 output root")
    parser.add_argument("output", type=Path, help="A fresh output directory")
    parser.add_argument("names", nargs="*", help="Optional subset of the four starters for a root")
    args = parser.parse_args()
    root = args.input.resolve()
    if root.suffix == ".macpoly":
        if args.names:
            parser.error("Pass starter names only with a root directory")
        projects = [root]
    else:
        projects = []
        for name in args.names or STARTERS:
            if name.lower() not in STARTERS:
                parser.error("Unknown starter")
            title = name.capitalize()
            project = root / title / (title + ".macpoly")
            projects.append(project if project.is_dir() else root / (name.lower() + ".macpoly"))
    if not all((p / "manifest.json").is_file() for p in projects):
        parser.error("Expected a fitted phase 23 project for each name")
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    cli = args.cli.resolve()
    with connection(cli) as call:
        for index, project in enumerate(projects):
            exercise(cli, call, project, out, extra=index == 0)
