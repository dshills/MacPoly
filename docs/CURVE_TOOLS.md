# Bend and repeat along a curve

Two modifiers follow a curve object. **Curve** bends a mesh along it. **Array**, set to **Along a curve**, repeats a mesh along it. Both stay live: editing, moving or animating the curve changes the result.

## Use

1. Add a curve, or let the modifier add one with **Add Curve**. That curve starts at the object and is left out of renders.
2. Select the mesh. In the Inspector, open Modifiers and choose Add, then Curve or Array.
3. For Array, set Arrange to Along a curve.
4. Pick the curve and the object axis to lay along it.

| Setting | Meaning |
| --- | --- |
| Along | The object axis laid along the curve |
| Start | Meters along the curve before the object or first copy |
| Roll | Turn around the curve, in degrees |
| Stretch to whole curve | Curve only. Scales the mesh along its axis to the curve's length |
| Spacing: Number of copies | Spreads the copies evenly. An open curve has one on each end |
| Spacing: Fixed distance | As many copies as fit at that distance |
| Spacing: Fill the curve | Places copies end to end with a gap. The gap changes slightly so that the first copy starts and the last one ends exactly at the ends. Copies overlap only when the gap is negative. If the curve is too short for two, one copy is centered on it |

A negative gap overlaps fitted copies, as in a chain. A chain needs a pair of links as its object, with the second link turned by 90 degrees.

A mesh bends only where it has points. Put Subdivide before Curve when a long face should bend.

Outside the app, the `modifier_add` tool of the Model Context Protocol (MCP) server and the `modifier.add` automation command take the kinds `curve` and `curveArray`. The command line tool has no modifier commands.

## Conventions

- Like Shrinkwrap, the modifiers work in the space of the object that has them. The curve is brought into that space with the inverse of the object's world transform times the curve's world transform. The result lies on the curve wherever the object is. Moving the object and the curve together changes nothing.
- Distances are meters in the object's space. An object scale of 2 doubles them in the world.
- The Curve modifier puts the mesh's lowest point on the chosen axis at Start. The other two axes are measured from the object's origin, which lies on the curve.
- Copies placed by number or distance have their origin on the curve. Fitted copies are placed by their extent along the axis.
- Direction follows the curve without extra roll. It starts with Y up, or X where the curve starts along Y, as the curve's own tube does. Point tilt is added. A closed curve spreads the angle left at its seam over its whole length.
- The exact curve is followed, whatever its display resolution. Polyline corners turn within the nearest eighth of each side.
- An open curve continues straight past its ends for the Curve modifier. A closed curve repeats, and an array on it never puts two copies on the seam.
- Point radius, bevel and taper shape the curve's own tube. They do not scale the result.

## What is kept

Curve splits faces with more than three corners into triangles, because a bent polygon is no longer flat. Points and their identities, texture coordinates, colors, sculpt masks, materials, creases, seams and sharp edges are unchanged. Authored normals turn with the surface. Array copies are rigid and keep what a straight Array keeps.

## Limits and messages

An array makes at most 100,000 copies along a curve, and the usual triangle limit applies. The needed number is checked before any copy is made, and the message names it. A deleted curve, a curve that was converted to a mesh, the object itself, or a curve without length leaves the mesh as it was and shows the reason on the modifier.

A bend tighter than the mesh is wide folds the mesh over itself. Nothing prevents this.

## Files

Projects that use either modifier need MacPoly 1.13 and declare `curve-modifiers.v1`. Projects with only straight arrays are stored as before.

| Output | Result |
| --- | --- |
| Render, GLB, FBX, USD, OBJ | The evaluated mesh |
| GLB, FBX, USD animation where the curve or object moves | Refused, with a message about target-dependent geometry. Export a single pose instead |
| Blender (.blend) | Refused until the modifier is applied and the curve is converted to a mesh. The message names Curve and curve Array |
| Apply Through Here | Writes the shown result into the mesh |
