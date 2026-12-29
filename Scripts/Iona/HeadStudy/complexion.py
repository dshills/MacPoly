"""Adjust a mapped head study using the same settings as Scene portrait > Skin."""
import macpoly

with macpoly.script("Portrait skin", needs=["material.read", "material.edit"]) as scene:
    skin = scene.find_material("Complexion")
    scene.material_set(material_id=skin.id,
                       settings={"roughness": 0.86, "subsurface": 0.57, "skinDetail": 0.75})
