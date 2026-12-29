import macpoly
with macpoly.script("Transaction check",needs=["tools.run"]) as scene:
    target=next(obj["id"] for obj in scene.tools.scene_inspect(match="Head II").result["objects"] if "shapeKeys" in obj)
    scene.tools.shape_key_set_weight(object=target,shape_key="Cheek compression lines",weight=.65)
    scene.tools.shape_key_set_weight(object=target,shape_key="Unknown shape",weight=.65)
