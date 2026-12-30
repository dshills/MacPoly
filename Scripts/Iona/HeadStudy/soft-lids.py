"""Toggle Detail and Soft lids on a single fitted Detail portrait."""
import macpoly

with macpoly.script("Soften lid shadows", needs=["tools.run"]) as scene:
    tools = scene.tools
    portrait, = tools.character_studio_inspect().result["portraits"]
    head = portrait["portraitID"]
    original = tools.character_studio_inspect(character=head).result["state"]
    assert original["skinLightMode"] in ("detail", "softLids")
    mode = "softLids" if original["skinLightMode"] == "detail" else "detail"
    edit = tools.character_studio_edit(character=head, skin_light_mode=mode).result
    assert "checkpoint" not in edit and edit["before"] == original
    assert edit["after"] == dict(original, relightSkin=True, skinLightMode=mode)
    assert tools.character_studio_inspect(character=head).result["state"] == edit["after"]
