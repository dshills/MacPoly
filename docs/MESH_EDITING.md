# Mesh editing

## Basic shapes

The **Add** panel has Cube, Sphere, Geo Sphere, Cylinder, Tube, Torus, Cone, Open Cone, Circle, Plane, Grid and Ground. Each new shape stands on the ground in a color of its own.

Size, segments and other settings stay adjustable: select the shape in Object mode and use **Shape** in the inspector. A material, smooth or flat shading and modifiers stay. The section disappears once the surface itself is edited, and comes back if you undo that edit. Nothing extra is stored, so it also works for untouched shapes in older projects.

Over MCP, `object_add_primitive` adds a shape and `object_set_shape` changes one.

## Separate a painted part

In Edit mode, select the faces for a piece such as a sleeve. Choose **Mesh → Separate Selected Faces**. The new object keeps the group weights on its own points, along with each modifier’s **Where** and **Shown in** settings. A modifier limited to a painted cuff still affects the cuff. Switch between the canvas and a render to check any modifiers you hid in one view.

[Limit a modifier to part of a mesh](MODIFIERS.md#limit-a-modifier-to-part-of-a-mesh)

## Make 3D lettering

Choose **Add → 3D Text…** and enter a title. Each visible character needs an outline the app can extrude. If a character such as a color emoji has no outline, MacPoly identifies it and its line and leaves the scene unchanged. Replace that character or choose a font with an outline for it, then create the title again.

The same check applies to editable text and fixed meshes made with `object_add_3d_text` over MCP or `scene.tools.object_add_3d_text(text="Studio")` in Python.

## Exact edge values

Select edges in Edit mode and open **Selected Edges** in the inspector. A typed value applies to all of them in one undo step. A field that shows **Mixed** has different values.

- **Length** in the unit of the project. Each group of connected edges stays centered.
- **Crease** sets how sharp the edges stay under Subdivide.
- **Bevel Weight** is the share of the width used by a **Bevel** modifier whose **Where** is set to **Weighted Edges**.

Projects with bevel weights need MacPoly 1.17 or later. Over MCP, use `edge_set_values`.

## Weld by Distance

Switch to Vertex mode in Edit mode and choose **Mesh → Weld Vertices by Distance** or search for **Weld by Distance**. Enter the maximum separation in local meters. Zero matches exact duplicates. If no vertices are selected, the sheet explicitly targets all vertices in the editable cages.

The sheet checks the result in the background. Review the vertex and face removal counts before applying. Cancel leaves the original intact. Changing the selection or editing the document invalidates the result. One Undo restores all participating meshes.

Each cluster includes transitive matches. It keeps the lowest vertex ID at the average position of all members. A weld can remove collapsed faces and clears custom split normals. Surviving corners retain their UV maps, pins and color layers. Unrelated loose points and wires survive.

The [stress test](../Scripts/Performance/Weld.swift) adds 12,000 exact duplicates to a triangle with an independent point, a second UV map and a color layer. On the local M4 Pro the median of five operations at 0.001 m fell from 79.38 ms at `a90d967` to 0.75 ms with the new optimized kernel. The original lost all three additional data items. The new test verifies that all survive. This measures stacked duplicates, excluding UI and history overhead.

## Bridge Edge Loops

In Edge mode, choose two disjoint, closed boundary loops on each mesh. Both must have the same number of edges. Choose **Mesh → Bridge Edge Loops**. Zero twist finds the least total squared distance between paired vertices. Enter a positive or negative edge count to move the alignment around the second loop. Choose 0–64 cuts for equally spaced intermediate rings. The sheet reports how many vertices and faces will be created. Apply once to select the new faces or cancel to leave the source untouched.

The bridge interpolates positions and sculpt masks. Planar cells stay quads. Warped cells split into two triangles. New corners use strip coordinates on each UV map and white on color layers. Original corners keep their layers. Check for self-intersection when twisting. The operation limits each loop to 16,384 edges and the full bridge to 262,144 cells, subject to the available memory budget.

The [two-cylinder test](../Scripts/Performance/Bridge.swift) verifies 2,048 new quads with no cuts. The paired Release median fell from 33.66 ms to 6.67 ms on the M4 Pro. Three cuts produced 8,192 quads. The matching search uses precomputed positions and stops evaluating an offset when it cannot improve on the previous best.
