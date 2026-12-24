# Rotate Edge and Connect Vertex Path

Enter **Edit mode**. These commands are in **Mesh** and in the command palette. Each operation updates the selection to the resulting edges. A multi-object edit commits and undoes as one action.

## Rotate an interior edge

In Edge Domain, select one or more interior edges. Choose **Rotate Edge Clockwise** or **Rotate Edge Counterclockwise**. The endpoints advance one corner along the wound boundary of each incident pair. For two triangles both directions produce the other diagonal.

The replacement edge inherits the seam, sharp and crease flags. The edit records its old-to-new ID mapping. The two faces keep their IDs, material slots and shading. Each selected edge must have two incident faces, with no face participating in more than one rotation. Existing diagonals, pinched boundaries, collapsed or reversed faces, and UV, pin, color or split-normal discontinuities at the old endpoints stop the edit.

## Cut through a surface

Choose **Points**, select two endpoints per mesh and choose **Connect Vertex Path**. For three or more selected points, review the waypoint order before applying. Use the arrows to change that order. The initial order uses stable vertex IDs. The sheet displays mesh-local positions and checks the edit session and selection again on apply.

A leg follows the unique forward section cut by the chord and the average of its endpoint normals. The cut follows existing edges or passes through intermediate vertices when possible. At a crossing it splits the edge once, keeps its flags on both children and interpolates the mask and both sides of each corner chart independently. Outgoing edges, face IDs, split-normal data and all UV and color layers remain attached to the corresponding pieces. The first child retains its face ID.

This method needs a unique, monotonic route. Ambiguous or disconnected sections, multiple cuts across the same edge, revisited vertices and crossing legs are unsupported. A section through a concave face with more than two intersection points may require extra waypoints. A leg through folded surfaces can differ from Blender. Ordered paths allow 2–256 points per mesh. The work limit is 64 million combined vertex, edge and corner visits across the requested legs before constructing the edit.

## Comparison

The [probe](../Scripts/Parity/edge_route.py) runs Blender's edit-mode operators and records position, endpoint pairs, edge flags and selection, wound corner cycles with UVs, face count and material slots. Blender 5.3.0 and 5.3.1 produced byte-identical [reference data](../Fixtures/Parity/edge-route.json). Recompute it in a temporary file with either Blender executable.

```sh
out=$(mktemp)
"$blender" --background --factory-startup --disable-autoexec --threads 1 --python-exit-code 7 \
  --python Scripts/Parity/edge_route.py -- "$out"
cmp "$out" Fixtures/Parity/edge-route.json
```

[EdgeRouteTests](../Tests/PolyCoreTests/EdgeRouteTests.swift) matched 16 of 17 results, with positions and UVs rounded to 0.00001. Both Blender versions created a zero-area triangle through (0,0), (1,0) and (2,0) in the counterclockwise mixed triangle/quad case. MacPoly rejects this rotation. Offsetting the middle point by 0.25 produces a valid rotation matching both references. In a separate mixed-material probe Blender assigned one material to both faces based on rotation direction. MacPoly preserves the two material assignments. These are deliberate differences.

A single local diagnostic path from (0,0) to (n,n−1) on regular n × n grids took 2.21, 17.68 and 49.27 ms at n = 16, 64 and 128 respectively. The 128 × 128 case inserted 253 vertices and selected 254 path edges. This measured the mesh edit and remap in an isolated mixed build with the new kernel compiled at `-O1`, under other local activity. It excludes viewport redraw, has no paired Blender timing and provides no performance qualification.
