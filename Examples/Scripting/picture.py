import macpoly

with macpoly.script("Light and picture", needs=["document.edit", "material.edit", "tools.run"]) as scene:
    scene.add("Floor", "plane", scale=(10, 1, 10))
    ball = scene.add("Ball", "sphere", position=(0, 1, 0))
    ball.set_material(scene.add_material("Red", base_color=(0.8, 0.1, 0.1), roughness=0.3))
    scene.tools.environment_set(preset="studio")
    scene.tools.object_add_light(kind="area", name="Key", position=(2, 3, 2), target=(0, 1, 0), intensity=20)
    camera = scene.tools.object_add_camera(name="Picture", position=(0, 2, 6), target=(0, 1, 0)).result
    picture = scene.tools.render_frame(camera=camera["name"], output_path="picture.png", width=1280, height=800).result
    print("Wrote", picture["outputPath"])
