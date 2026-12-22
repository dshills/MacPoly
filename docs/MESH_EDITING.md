# Mesh editing

## Weld by Distance

Switch to Vertex mode in Edit mode and choose **Mesh → Weld Vertices by Distance** or search for **Weld by Distance**. Enter the maximum separation in local meters. Zero matches exact duplicates. If no vertices are selected, the sheet explicitly targets all vertices in the editable cages.

The sheet checks the result in the background. Review the vertex and face removal counts before applying. Cancel leaves the original intact. Changing the selection or editing the document invalidates the result. One Undo restores all participating meshes.

Each cluster includes transitive matches. It keeps the lowest vertex ID at the average position of all members. A weld can remove collapsed faces and clears custom split normals. Surviving corners retain their UV maps, pins and color layers. Unrelated loose points and wires survive.

The [stress test](../Scripts/Performance/Weld.swift) adds 12,000 exact duplicates to a triangle with an independent point, a second UV map and a color layer. On the local M4 Pro the median of five operations at 0.001 m fell from 79.38 ms at `a90d967` to 0.75 ms with the new optimized kernel. The original lost all three additional data items. The new test verifies that all survive. This measures stacked duplicates, excluding UI and history overhead.

## Bridge Edge Loops

In Edge mode, choose two disjoint, closed boundary loops on each mesh. Both must have the same number of edges. Choose **Mesh → Bridge Edge Loops**. Zero twist finds the least total squared distance between paired vertices. Enter a positive or negative edge count to move the alignment around the second loop. Choose 0–64 cuts for equally spaced intermediate rings. The sheet reports how many vertices and faces will be created. Apply once to select the new faces or cancel to leave the source untouched.

The bridge interpolates positions and sculpt masks. Planar cells stay quads. Warped cells split into two triangles. New corners use strip coordinates on each UV map and white on color layers. Original corners keep their layers. Check for self-intersection when twisting. The operation limits each loop to 16,384 edges and the full bridge to 262,144 cells, subject to the available memory budget.

The [two-cylinder test](../Scripts/Performance/Bridge.swift) verifies 2,048 new quads with no cuts. The paired Release median fell from 33.66 ms to 6.67 ms on the M4 Pro. Three cuts produced 8,192 quads. The matching search uses precomputed positions and stops evaluating an offset when it cannot improve on the previous best.
