"""Equivalent to Scene portrait > Eyes on an unrenamed Head XX, XXI or XXII project."""
import macpoly

with macpoly.script("Eye finish", needs=["material.read", "material.edit"]) as scene:
    names = {m["name"] for m in scene.materials_list()["materials"]}
    optics = ("Cornea",) if "Cornea" in names else ("Iris", "Pupil")
    for name in optics:
        scene.material_set(material_id=scene.find_material(name).id,
                           settings={"ior": 1.32, "roughness": 0.12})
    scene.material_set(material_id=scene.find_material("Sclera").id,
                       settings={"baseColor": [0.84, 0.84, 0.84, 1]})
