import macpoly
with macpoly.script("Transaction check",needs=["tools.run"]) as scene:
    head=next(obj for obj in scene.tools.scene_inspect(match="Mira").result["objects"] if "shapeKeys" in obj)
    target = head["id"]
    name = "Portrait • Jaw width"
    scene.tools.shape_key_set_weight(object=target,shape_key=name,weight=.65)
    scene.tools.shape_key_set_weight(object=target,shape_key="Unknown shape",weight=.65)
