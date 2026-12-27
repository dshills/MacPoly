# Shortest path selection

Enter Edit Mode and select two vertices, two edges or two faces on a mesh. Choose **Edit → Mesh Selection → Shortest Path…**. The active endpoint starts the checker pattern. The default keeps the whole path. To keep alternate elements, set Select to 1 and Skip to 1. Offset shifts the pattern and allows negative values. On paths longer than two elements the checker keeps both endpoints. If the entire path consists of the two selected elements, the command normally clears them. A checker interval can keep the active element or both.

- **Local Distance** runs Dijkstra on mesh-local coordinates. Vertex steps measure lengths. Edge and face steps favor straighter crossings. Object transforms do not change the route.
- **Fewest Steps** counts each transition equally.
- **Face stepping** allows vertex diagonals, edge rings across polygons and faces connected at a vertex.
- **Fill Shortest Region** uses two breadth-first distance maps. For edges, click order matters. The distance limit is the number of steps from the first edge to the farther endpoint of the active edge. Include edges whose two vertices fall within that combined distance from the seeds. Fill clears a region containing just the original pair in any selection mode. Fill ignores other options.

Several visible, unlocked meshes can participate. Select two endpoints per participating mesh. Empty cages remain untouched. A disconnected pair, stale endpoint or ambiguous selection fails without changing the other selections. This command changes selection only. It does not mark seams, bevels, creases or sharp edges.

## Comparison

The [Blender probe](../Scripts/Parity/mesh_paths.py) creates a 5 × 4 sheet with one raised vertex and two endpoints for each call. Blender 5.3.0 and 5.3.1 produced the same [72 reference selections](../Fixtures/Parity/shortest-path.json). MacPoly selects the same elements in all 72, equal-cost routes and checker subsets included. The [tests](../Tests/PolyCoreTests/MeshShortestPathTests.swift) require every one, and also check checker patterns against the full route, identical routes on a rebuilt mesh, and minimal edge step counts.

Several routes often share the lowest cost. The search settles them the same way every time:

- The waiting list is a binary heap in which an entry never moves past an equal cost.
- Edges around a vertex are visited in the order the polygon list first uses them, starting each polygon with its closing side. Loose edges come last.
- Fewest Steps keeps one state per edge. Local Distance keeps one per edge end, because the cost of a turn depends on the side it leaves by.

Ties therefore depend on the start element and on the stored order of elements. Swapping the endpoints or reordering polygons can choose another route of equal cost.

A separate exploratory comparison on seven small meshes matched 1,227 of 1,512 selections after tie handling changed, up from 1,008. That run preceded the edge Fill change below. Only 44 of 84 edge rings with Face stepping matched. MacPoly uses edge midpoints for that metric and accumulates lengths in double precision. The seven-mesh comparison has not been repeated after the Fill change.

### Two selected endpoints

The [216 endpoint cases](../Fixtures/Parity/endpoint-pairs.json) cover adjacent and longer rows of vertices, edges and faces with six combinations of Select and Skip and six offsets. The first interior step begins with the Skip interval. The edit command applies the toggle to a full two-element route. A longer route can still leave just the endpoints selected after filtering. The underlying route query always returns the connected path so callers can distinguish it from disconnected geometry.

Face stepping still has edge direction differences. MacPoly stores each edge as a sorted vertex pair and cannot reconstruct Blender’s original endpoint order.

### Edge Fill and click order

The [edge Fill generator](../Scripts/Parity/edge_fill.py) tests every ordered pair of different edges on 22 meshes, including triangulated sheets, quads, polygons and open tubes. The [reference selections](../Fixtures/Parity/edge-fill.json) use one bit per edge in sorted vertex-pair order. The outer loop iterates the first click and the inner loop iterates the active edge, skipping equal pairs. The native selection test matches all 5,890 results from Blender 5.3.0, including pairs that toggle off. This comparison covers visible geometry.

For example, on the 3 × 2 sheet split into triangles, select edge (0,1) followed by (2,5). Four edges are selected. Reverse the clicks and seven edges are selected.

With `blender` pointing to a Blender executable, regenerate the oracle in a temporary file and compare it without changing the fixture.

```sh
out=$(mktemp)
"$blender" --background --threads 1 --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/mesh_paths.py -- "$out"
cmp "$out" Fixtures/Parity/shortest-path.json
"$blender" --background --threads 1 --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/mesh_paths.py -- --endpoint-pairs "$out"
cmp "$out" Fixtures/Parity/endpoint-pairs.json
"$blender" --background --threads 1 --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/edge_fill.py -- "$out"
cmp "$out" Fixtures/Parity/edge-fill.json
```

Blender’s [path implementation](https://github.com/blender/blender/blob/main/source/blender/bmesh/tools/bmesh_path.cc) and [operator options](https://github.com/blender/blender/blob/main/source/blender/editors/mesh/editmesh_path.cc) informed the adjacency and metric comparison.
