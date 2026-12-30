"""Toggle the skin texture on a single Head II portrait on the script's copy."""
import macpoly

with macpoly.script("Relight skin", needs=["tools.run"]) as scene:
    tools = scene.tools
    portrait, = tools.character_studio_inspect().result["portraits"]
    head = portrait["portraitID"]
    original = tools.character_studio_inspect(character=head).result["state"]
    enabled = not original["relightSkin"]
    mode = "detail" if enabled else "source"
    edit = tools.character_studio_edit(character=head, skin_light_mode=mode).result
    assert "checkpoint" not in edit and edit["before"] == original
    assert edit["after"] == dict(original, relightSkin=enabled, skinLightMode=mode)
    assert tools.character_studio_inspect(character=head).result["state"] == edit["after"]
