import macpoly
with macpoly.script("Transaction check",needs=["tools.run"]) as scene:
    head=next(obj for obj in scene.tools.scene_inspect(match="Head II").result["objects"] if "shapeKeys" in obj)
    target = head["id"]
    name = "Brow finesse" if any(k["name"]=="Brow finesse" for k in head["shapeKeys"]) else "Cheek compression lines"
    if any(k["name"]=="Scan relief" for k in head["shapeKeys"]): name = "Scan relief"
    scene.tools.shape_key_set_weight(object=target,shape_key=name,weight=.65)
    scene.tools.shape_key_set_weight(object=target,shape_key="Unknown shape",weight=.65)
