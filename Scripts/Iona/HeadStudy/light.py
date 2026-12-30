"""Toggle the skin texture on a single Head II portrait on the script's copy."""
import macpoly

with macpoly.script("Relight skin", needs=["tools.run"]) as scene:
    tools = scene.tools
    portrait, = tools.character_studio_inspect().result["portraits"]
    head = portrait["portraitID"]
    original = tools.character_studio_inspect(character=head).result["state"]
    enabled = not original["relightSkin"]
    edit = tools.character_studio_edit(character=head, relight_skin=enabled).result
    assert "checkpoint" not in edit and edit["before"] == original
    assert edit["after"] == dict(original, relightSkin=enabled)
    assert tools.character_studio_inspect(character=head).result["state"] == edit["after"]
