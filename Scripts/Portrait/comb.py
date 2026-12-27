"""Reduce child density, adjust clumping and comb the crown on a copy."""
import macpoly

with macpoly.script("Refine the scalp", needs=["tools.run", "document.read", "document.edit"]) as scene:
    scalp = scene.find("Scalp").id
    scene.tools.mesh_groom(action="configure", object=scalp, children=1, clump=0.44)
    scene.tools.mesh_groom(
        action="stroke", object=scalp, brush="comb", radius=0.045,
        points=[[0, 0.116, -0.071], [0.009, 0.116, -0.077]],
    )
