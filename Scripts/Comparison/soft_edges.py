"""Crate, barrel and cannon of the pirate cove set, side by side. The number is the width of their soft edges in meters; 0 leaves them hard.

macpoly script run Scripts/Comparison/soft_edges.py --project Examples/PirateCoveGameSet.macpoly --output new.macpoly --allow document.read,document.edit,material.read,material.edit --libraries Scripts -- 0.012
"""
import sys
import macpoly

width = float(sys.argv[1]) if len(sys.argv) > 1 else 0
stands = {"Crate": ((-1.25, 0, 0), (0, 28, 0)), "Barrel": ((0, 0, -0.25), (0, 0, 0)), "Cannon": ((1.45, 0.02, 0.1), (0, -50, 0))}
with macpoly.script("Three things with soft edges", needs=["document.read", "document.edit", "material.read", "material.edit"]) as scene:
    kept = {name: scene.find(name) for name in stands}
    others = [thing.id for thing in scene.objects() if thing.id not in [k.id for k in kept.values()]]
    scene.command("objects.set", ids=others, visible=False, renderVisible=False)
    for name, (position, degrees) in stands.items():
        kept[name].place(position=position, degrees=degrees)
    floor = scene.add("Stage", "plane", position=(0, 0, 0), size=(30, 0, 30))
    floor.set_material(scene.add_material("Stage", base_color=(0.32, 0.3, 0.28, 1), roughness=0.8))
    scene.add_light("Low sun", "directional", position=(-3.2, 2.4, 1.6), look_at=(0, 0.3, 0), intensity=5, color=(1, 0.86, 0.68))
    scene.add_camera("Edges", position=(0.5, 1.4, 4.2), look_at=(0.12, 0.42, 0), focal_length=36)
    if width:
        names = {id for thing in kept.values() for id in scene.command("material.slots", id=thing.id)["slots"] if id}
        for id in names:
            scene.command("material.set", materialID=id, settings={"softEdges": width})
