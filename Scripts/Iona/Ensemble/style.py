"""Compare reviewed styling and a generated Python client on local Studio performances."""
import argparse
from pathlib import Path

from customize import script_run
from hosts import STARTERS, connection

# Shared groom and art direction. Keep each character's frizz, complexion and scalp guides.
HAIR = dict(clump=0.325, luster=0.72, children=3, breeze=0.75)
BASE = dict(pieces=["trousers", "boots"], bootShape="soft")
LOOKS = {
    "Kenji": (dict(shoulders=-0.55, chest=-0.25, waist=-0.15, hips=-0.4), [
        BASE,
        dict(pieces=["shirt"], sleeves=0.28, length=1, looseness=0.12, color="#344862", trim="#253140"),
    ]),
    "Priya": (dict(shoulders=-0.95, chest=-0.45, waist=-0.72, hips=-0.25), [
        BASE,
        dict(pieces=["shirt"], sleeves=0.68, length=0.84, looseness=0.12, color="#882f4b", trim="#562339"),
    ]),
    "Amara": (dict(shoulders=-0.8, chest=-0.15, waist=-0.6, hips=-0.05), [
        BASE,
        dict(pieces=["shirt"], sleeves=0.45, looseness=0.1, color="#e6dac2", trim="#cdbfa7"),
        dict(pieces=["jacket"], sleeves=0.95, length=0.91, looseness=0.21, color="#16615d", trim="#103f42"),
    ]),
    "Evan": (dict(shoulders=-0.35, chest=-0.15, waist=-0.35, hips=-0.35), [
        dict(**BASE, color="#29323d", trim="#19212b"),
        dict(pieces=["shirt"], sleeves=0.7, looseness=0.1, color="#7392a8", trim="#56718b"),
        dict(pieces=["jacket"], sleeves=1, length=0.95, looseness=0.18, color="#864b34", trim="#603624"),
    ]),
}
BREEZE = "studio.portrait.breeze.v1"


def program(body, proportions, outfit, rollback=False):
    code = f'''import macpoly
with macpoly.script("Style portrait", needs=["tools.run"]) as scene:
    studio = scene.tools
    body = {body!r}
    studio.character_studio_edit(character=body, portrait={proportions!r})
'''
    for patch in outfit:
        settings = {("boot_shape" if k == "bootShape" else k): v for k, v in patch.items()}
        kwargs = ", ".join(f"{key}={value!r}" for key, value in settings.items())
        code += f'    studio.character_dress(character=body, {kwargs})\n'
    code += f'''    change = studio.character_studio_edit(character=body, groom={HAIR!r}).result
    actor = studio.character_studio_inspect(character=body).result
    assert change["after"] == actor["state"]
    assert change["clipID"] == change["after"]["performanceClipID"] != change["before"]["performanceClipID"]
    assert "checkpoint" not in change
'''
    if rollback:
        code += '    studio.character_studio_edit(character=body, groom={"children": 5, "clump": 0.2})\n'
    return code


def exercise(cli, call, project, output, extra):
    name = project.parent.name
    proportions, outfit = LOOKS[name]
    output.mkdir()
    opened = call("scene_open", path=str(project))
    assert not opened["requiresRepair"]
    actor, = call("character_studio_inspect")["characters"]
    body = actor["characterID"]

    def inspect():
        return call("character_studio_inspect", character=body)

    def review(**settings):
        return call("character_studio_review", character=body, **settings)

    def curves(clip, owner):
        result = call("animation_curves", clip=clip, object=owner)
        assert result["clip"] == clip and "keysNotListed" not in result
        # Compare authored data across independent take IDs and key IDs.
        return {c["label"]: [{k: v for k, v in key.items() if k != "key"} for key in c["keys"]]
                for c in result["curves"]}

    original = inspect()
    state = original["state"]
    source = state["performanceClipID"]
    face = state["portraitID"]
    hosts = state["groom"]["hosts"]
    expression = curves(source, face)
    motion = curves(source, body)
    assert BREEZE not in motion and len(hosts) == (4 if name in ("Kenji", "Priya") else 3)
    assert set(hosts) == {part["objectID"] for part in original["parts"] if part["kind"] == "hair"}

    def verify(current):
        saved = current["state"]
        clip = saved["performanceClipID"]
        assert saved["portrait"] == {**state["portrait"], **proportions}
        assert saved["portraitID"] == face and current["skeletonID"] == original["skeletonID"]
        assert {c["clipID"] for c in current["clips"]} - {clip} == {c["clipID"] for c in original["clips"]}
        assert saved["groom"]["hosts"] == hosts and saved["groom"]["frizz"] == state["groom"]["frizz"]
        for key in ("clump", "luster", "children"):
            assert abs(saved["groom"][key] - HAIR[key]) < 1e-6
        assert curves(source, face) == expression == curves(clip, face)
        assert curves(source, body) == motion
        animated = curves(clip, body)
        wind = animated.pop(BREEZE)
        assert animated == motion
        assert wind[0]["value"] == wind[-1]["value"] == 0
        assert abs(max(wind, key=lambda k: abs(k["value"]))["value"] - HAIR["breeze"]) < 1e-6
        garments = [p["objectID"] for p in current["parts"] if p["kind"] == "garment"]
        assert len(garments) == len({part for row in outfit for part in row["pieces"]})
        breathing = [curves(clip, owner).get("Portrait breath Weight") for owner in garments]
        assert any(breathing)
        assert all(keys == motion["Portrait breath Weight"] for keys in breathing if keys)
        return wind, saved["groom"]

    # Proportions and wardrobe are existing independent operations.
    build = review(portrait=proportions)
    call("character_studio_apply", checkpoint=build["checkpoint"], accept=True)
    for patch in outfit:
        fitted = call("character_dress", character=body, **patch)
    findings = fitted["showsThrough"]
    print(name, "final outfit samples with exposed skin", len(findings), findings[:2], flush=True)

    before = inspect()["state"]
    digest = call("scene_inspect", limit=1)["semanticHash"]
    for invalid in ({}, {"clump": -0.1}, {"frizz": True}, {"frizz": 1.01}, {"children": 1.5},
                    {"children": 5}, {"luster": 1.1}, {"breeze": 0}, {"clump": 0.3, "breeze": -1.01},
                    {"clump": 0.4, "curl": 0.2}):
        review(groom=invalid, refuse=True)
    review(groom=HAIR, portrait={"age": 0}, refuse=True)
    review(groom=HAIR, performance={"blink": 1}, refuse=True)
    assert call("scene_inspect", limit=1)["semanticHash"] == digest
    if extra:
        call("animation_clip", clip="Portrait body Idle", activate=True)
        review(groom={"breeze": 0.5}, refuse=True)
        assert call("scene_undo")["semanticHash"] == digest
        static = review(groom={"frizz": 0.375, "breeze": 0})
        assert static["after"]["performanceClipID"] == source and "clipID" not in static
        stale = review(groom={"breeze": -0.5})
        call("object_rename", object=body, newName="Stale review")
        rejected = call("character_studio_apply", checkpoint=stale["checkpoint"], accept=True, refuse=True)
        assert rejected["code"] == "DOCUMENT_CHANGED"
        assert call("scene_undo")["semanticHash"] == digest

    plan = review(groom=HAIR)
    assert not plan["applied"] and plan["before"] == before
    assert plan["clipID"] == plan["after"]["performanceClipID"] != source
    assert inspect()["state"] == before and plan["semanticHash"] == digest
    token = plan["checkpoint"]
    call("character_studio_apply", checkpoint=token, accept=False, refuse=True)
    result = call("character_studio_apply", checkpoint=token, accept=True)
    call("character_studio_apply", checkpoint=token, accept=True, refuse=True)
    current = inspect()
    assert current["state"] == plan["after"]
    expected = verify(current)
    assert call("scene_undo")["semanticHash"] == digest
    assert inspect()["state"] == before
    assert call("scene_redo")["semanticHash"] == result["semanticHash"]
    print("PASS MCP", name, "wardrobe, groom, breeze, refusal, undo and redo", flush=True)

    destination, saved = script_run(cli, project, output, "Styled", program(body, proportions, outfit))
    reopened = call("scene_open", path=str(destination))
    assert not reopened["requiresRepair"] and reopened["semanticHash"] == saved
    assert verify(inspect()) == expected
    if extra:
        script_run(cli, project, output, "Rollback", program(body, proportions, outfit, rollback=True), refuse=True)
    assert call("scene_open", path=str(project))["semanticHash"] == opened["semanticHash"]
    print("PASS Python", name, "matching hair and breeze, retained expression and breathing", destination, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("input", type=Path, help="Phase 25 output root")
    parser.add_argument("output", type=Path, help="A fresh output directory")
    parser.add_argument("names", nargs="*", help="Optional subset of the four starters")
    args = parser.parse_args()
    names = [name.capitalize() for name in (args.names or STARTERS)]
    if len(set(names)) != len(names) or not all(n in LOOKS for n in names):
        parser.error("Expected distinct starter names")
    projects = []
    for name in names:
        folder = args.input.resolve() / name
        direct = folder / (name + ".macpoly")
        projects.append(direct if direct.is_dir() else folder / "Acting.macpoly")
    if not all((p / "manifest.json").is_file() for p in projects):
        parser.error("Expected a phase 25 project for each name")
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    cli = args.cli.resolve()
    with connection(cli) as invoke:
        for index, project in enumerate(projects):
            exercise(cli, invoke, project, out / project.parent.name, extra=index == 0)
