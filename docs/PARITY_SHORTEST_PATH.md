# Shortest path selection

Enter Edit Mode and select two vertices, two edges or two faces on a mesh. Choose **Edit → Mesh Selection → Shortest Path…**. The active endpoint starts the checker pattern. The default keeps the whole path. To keep alternate elements, set Select to 1 and Skip to 1. Offset shifts the pattern and allows negative values. Both original endpoints remain selected.

- **Local Distance** runs Dijkstra on mesh-local coordinates. Vertex steps measure lengths. Edge and face steps favor straighter crossings. Object transforms do not change the route.
- **Fewest Steps** counts each transition equally.
- **Face stepping** allows vertex diagonals, edge rings across polygons and faces connected at a vertex.
- **Fill Shortest Region** uses two breadth-first distance maps. An edge region includes the edges inside the vertex corridor. Fill ignores other options.

Several visible, unlocked meshes can participate. Select two endpoints per participating mesh. Empty cages remain untouched. A disconnected pair, stale endpoint or ambiguous selection fails without changing the other selections. This command changes selection only. It does not mark seams, bevels, creases or sharp edges.

## Comparison

The [Blender probe](../Scripts/Parity/mesh_paths.py) creates a 5 × 4 sheet with one raised vertex and two endpoints for each call. Blender 5.3.0 and 5.3.1 produced the same [72 reference selections](../Fixtures/Parity/shortest-path.json). MacPoly selects the same elements in all 72, equal-cost routes and checker subsets included. The [tests](../Tests/PolyCoreTests/MeshShortestPathTests.swift) require every one, and also check checker patterns against the full route, identical routes on a rebuilt mesh, and minimal edge step counts.

Several routes often share the lowest cost. The search settles them the same way every time:

- The waiting list is a binary heap in which an entry never moves past an equal cost.
- Edges around a vertex are visited in the order the polygon list first uses them, starting each polygon with its closing side. Loose edges come last.
- Fewest Steps keeps one state per edge. Local Distance keeps one per edge end, because the cost of a turn depends on the side it leaves by.

Ties therefore depend on the start element and on the stored order of elements. Swapping the endpoints or reordering polygons can choose another route of equal cost.

These rules were also compared once with Blender 5.3.0 on seven other small meshes: flat, wide and uneven sheets, triangles, a tube, a sheet with holes and one with shuffled elements. Of 1,512 selections, 1,227 matched, up from 1,008 with ties resolved by stable ID. That comparison is not part of the fixture. The largest remaining differences are edge regions from Fill (16 of 84 matched) and edge rings with Face stepping (44 of 84). Fill has no tie to resolve, so its rule for edges differs. Ties between lengths that are not exact in binary can also differ, because MacPoly adds in double precision. The edge-ring metric uses edge midpoints.

With `blender` pointing to a Blender executable, regenerate the oracle in a temporary file and compare it without changing the fixture.

```sh
out=$(mktemp)
"$blender" --background --threads 1 --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/mesh_paths.py -- "$out"
cmp "$out" Fixtures/Parity/shortest-path.json
```

Blender’s [path implementation](https://github.com/blender/blender/blob/main/source/blender/bmesh/tools/bmesh_path.cc) and [operator options](https://github.com/blender/blender/blob/main/source/blender/editors/mesh/editmesh_path.cc) informed the adjacency and metric comparison.
