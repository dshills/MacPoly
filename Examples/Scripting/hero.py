import macpoly

with macpoly.script("Walking hero", needs=["tools.run"]) as scene:
    hero = scene.tools.character_add(name="Robin", moves=["walk"]).result
    walk = hero["clips"][0]["clip"]
    game = scene.tools.game_asset_export(objects=[hero["objectID"]], engine="godot", clips=[walk], output_path="robin.glb", overwrite=True).result
    print("Wrote", game["files"][0]["path"])
