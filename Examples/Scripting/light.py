import macpoly

with macpoly.script("Light and sculpt", needs=["document.edit", "tools.run"]) as scene:
    ball = scene.add("Clay ball", "sphere")
    light = scene.tools.object_add_light(kind="area", name="Window", position=(2, 3, 2), width=2)
    scene.tools.mesh_sculpt_stroke(object=ball.id, brush="draw", points=[(0, 0, 0.5), (0.15, 0, 0.45)], radius=0.2, strength=0.8)
    scene.tools.object_physics(action="apply", objects=[ball.id], kind="rigid", mass=2)
    print("light", len(light.selection), "selected")
