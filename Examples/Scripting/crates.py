import random
import macpoly

with macpoly.script("Ten crates", needs=["document.edit", "mesh.edit", "material.edit", "modifier.edit"]) as scene:
    for i in range(10):
        size = random.uniform(0.6, 1.1)
        # A cube is 2 m wide, so half the size is the scale.
        crate = scene.add(f"Crate {i + 1}", "cube", position=(i % 5 * 1.5, size / 2, i // 5 * 1.5),
                          rotation=(0, random.uniform(0, 90), 0), scale=[size / 2] * 3)
        # A sunken panel on every side.
        crate.mesh.inset(0.1, individual=True, target="all")
        crate.mesh.extrude(-0.04, individual=True, target="result")
        crate.modifiers.bevel(width=0.01)
        shade = random.uniform(0.8, 1.2)
        crate.set_material(scene.add_material(f"Wood {i + 1}", surface_pattern="woodGrain",
                                              base_color=(0.55 * shade, 0.35 * shade, 0.2 * shade)))
    print("Made 10 crates")
