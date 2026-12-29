"""Run inside macpoly script run via production_model_routes.py."""
import json
import sys

import macpoly


mode, rings, broken = json.loads(sys.argv[1])
with macpoly.script("Fill ducts", needs=["document.read", "document.edit", "mesh.read", "mesh.edit"]) as scene:
    ducts = [scene.find("Duct 40"), scene.find("Duct 56")]
    scene.selection = ducts
    if mode == "python":
        # A handled failure must roll back this batch and leave the session usable.
        original = [obj.mesh.read() for obj in ducts]
        steps = [dict(op="selection.set", ids=[ducts[0].id])]
        steps.extend(dict(op="mesh.edit", id=obj.id, operation="gridFill", edges=edges,
                          settings=dict(span=10, offset=-3, simple=False)) for obj, edges in zip(ducts, broken))
        try:
            scene.run(steps)
        except macpoly.ScriptError as error:
            if error.command != 2 or error.code != "invalid_command":
                raise
        else:
            raise ValueError("Expected an open-rim refusal")
        if original != [obj.mesh.read() for obj in ducts] or [obj.id for obj in scene.selection] != [obj.id for obj in ducts]:
            raise ValueError("Refused batch changed meshes or object selection")
    for obj, edges, count in zip(ducts, broken if mode == "broken" else rings, [100, 180]):
        result = obj.mesh.grid_fill(edges=edges, span=10, offset=-3, simple=False)
        if result["resultCount"] != count:
            raise ValueError("Wrong patch size")
    if [obj.id for obj in scene.selection] != [obj.id for obj in ducts]:
        raise ValueError("Lost duct selection")
    if mode == "python-marked":
        for obj in ducts:
            obj.mesh.shade_smooth(target="result")
