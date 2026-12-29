import macpoly
with macpoly.script("Head II",needs=["tools.run"]) as scene:
    def read():
        data=scene.tools.scene_inspect(match="Head II").result
        head=next(obj for obj in data["objects"] if "shapeKeys" in obj)
        return head["id"],{key["name"]:key["weight"] for key in head["shapeKeys"]}
    target,before=read()
    scene.tools.shape_key_set_weight(object=target,shape_key="Cheek compression lines",weight=.65)
    before["Cheek compression lines"]=.65
    assert read()==(target,before)
