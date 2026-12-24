import macpoly

with macpoly.script("Light and picture") as scene:
    scene.add("Floor", "plane", size=(20, 0, 20))
    ball = scene.add("Ball", "sphere", position=(0, 1, 0))
    ball.set_material(scene.add_material("Red", base_color=(0.8, 0.1, 0.1), roughness=0.3))
    scene.tools.environment_set(preset="studio")
    scene.add_light("Key", "area", position=(2, 3, 2), look_at=(0, 1, 0), intensity=20)
    camera = scene.add_camera("Picture", position=(0, 2, 6), look_at=(0, 1, 0), focal_length=50)
    picture = scene.tools.render_frame(camera=camera, output_path="picture.png", width=1280, height=800).result
    print("Wrote", picture["outputPath"])
