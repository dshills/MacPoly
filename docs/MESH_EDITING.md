# Mesh editing

## Weld by Distance

Switch to Vertex mode in Edit mode and choose **Mesh → Weld Vertices by Distance** or search for **Weld by Distance**. Enter the maximum separation in local meters. Zero matches exact duplicates. If no vertices are selected, the sheet explicitly targets all vertices in the editable cages.

The sheet checks the result in the background. Review the vertex and face removal counts before applying. Cancel leaves the original intact. Changing the selection or editing the document invalidates the result. One Undo restores all participating meshes.

Each cluster includes transitive matches. It keeps the lowest vertex ID at the average position of all members. A weld can remove collapsed faces and clears custom split normals. Surviving corners retain their UV maps, pins and color layers. Unrelated loose points and wires survive.

The [stress test](../Scripts/Performance/Weld.swift) adds 12,000 exact duplicates to a triangle with an independent point, a second UV map and a color layer. On the local M4 Pro the median of five operations at 0.001 m fell from 79.38 ms at `a90d967` to 0.75 ms with the new optimized kernel. The original lost all three additional data items. The new test verifies that all survive. This measures stacked duplicates, excluding UI and history overhead.
