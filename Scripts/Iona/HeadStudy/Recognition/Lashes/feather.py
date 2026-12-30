import macpoly
with macpoly.script("Feather the upper lashes", needs=["tools.run"]) as scene:
    guides = scene.tools.mesh_groom
    upper = '1aa20130-4cdd-492b-b11e-df1fac904eb0'
    lower = '1f0c4304-75eb-40b9-adf5-44ec5966d278'
    top = guides(action="inspect", object=upper).result
    bottom = guides(action="inspect", object=lower).result
    assert top["count"] == 304 and bottom["count"] == 140
    changed = guides(object=upper, action="stroke", brush="radius", radius=0.075, strength=0.25,
                     points=[[0,-0.007,0.015]], invert=True).result
    assert changed["hash"] != top["hash"]
    assert guides(action="inspect", object=lower).result["hash"] == bottom["hash"]
