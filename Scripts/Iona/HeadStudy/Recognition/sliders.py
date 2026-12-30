import macpoly
with macpoly.script("Mira jaw",needs=["tools.run"]) as scene:
    def read():
        data=scene.tools.scene_inspect(match="Mira").result
        head=next(obj for obj in data["objects"] if "shapeKeys" in obj)
        return head["id"],{key["name"]:key["weight"] for key in head["shapeKeys"]}
    target,before=read()
    name = "Portrait • Jaw width"
    scene.tools.shape_key_set_weight(object=target,shape_key=name,weight=.65)
    before[name]=.65
    assert read()==(target,before)
