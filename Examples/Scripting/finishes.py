"""Five copper finishes, left to right. Run in an empty document."""
import macpoly

with macpoly.script("Compare copper finishes", needs=["document.edit", "material.edit"]) as scene:
    slate = scene.add_material("Ink", base_color=(0.025, 0.06, 0.07, 1), roughness=0.38)
    scene.add("Table", "plane", size=(40, 0, 40)).set_material(slate)
    for i, roughness in enumerate((0.08, 0.22, 0.38, 0.58, 0.85)):
        finish = scene.add_material(f"Copper {i + 1}", base_color=(0.82, 0.34, 0.15, 1),
                                    metallic=1, roughness=roughness)
        ball = scene.add(f"Sample {i + 1}", "sphere", position=((i - 2) * 1.08, 0.5, 0), size=(1, 1, 1))
        ball.set_material(finish)

    scene.add_light("Window", "area", position=(-2, 4, 2), look_at=(0, 0, 0),
                    width=3, height=1.5, intensity=20)
    scene.add_light("Rim", "area", position=(2, 2, -3), look_at=(0, 0, 0),
                    width=4, height=0.4, intensity=12)
    scene.add_camera("Counter", position=(1.7, 3.2, 7.5), look_at=(0, 0.5, 0), focal_length=47)
