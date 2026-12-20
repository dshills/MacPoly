# Shortest path selection

Enter Edit Mode and select two vertices, two edges or two faces on a mesh. Choose **Edit → Mesh Selection → Shortest Path…**. The active endpoint starts the checker pattern. The default keeps the whole path. To keep alternate elements, set Select to 1 and Skip to 1. Offset shifts the pattern and allows negative values. Both original endpoints remain selected.

- **Local Distance** runs Dijkstra on mesh-local coordinates. Vertex steps measure lengths. Edge and face steps favor straighter crossings. Object transforms do not change the route.
- **Fewest Steps** counts each transition equally.
- **Face stepping** allows vertex diagonals, edge rings across polygons and faces connected at a vertex.
- **Fill Shortest Region** uses two breadth-first distance maps. An edge region includes the edges inside the vertex corridor. Fill ignores other options.

Several visible, unlocked meshes can participate. Select two endpoints per participating mesh. Empty cages remain untouched. A disconnected pair, stale endpoint or ambiguous selection fails without changing the other selections. This command changes selection only. It does not mark seams, bevels, creases or sharp edges.

## Comparison

The [Blender probe](../Scripts/Parity/mesh_paths.py) creates a 5 × 4 sheet with one raised vertex and two endpoints for each call. Blender 5.3.0 and 5.3.1 produced the same [72 reference selections](../Fixtures/Parity/shortest-path.json). MacPoly selected the same elements in 60 cases. Twelve differed in equal-cost routes and their checker subsets. MacPoly resolves equal costs by stable mesh ID. The [tests](../Tests/PolyCoreTests/MeshShortestPathTests.swift) check the tied costs, checker intervals and deterministic replay. These measurements cover the fixture. Other topologies, especially irregular edge-ring paths and non-manifold regions, may differ. The edge-ring metric uses edge midpoints.

With `blender` pointing to a Blender executable, regenerate the oracle in a temporary file and compare it without changing the fixture.

```sh
out=$(mktemp)
"$blender" --background --threads 1 --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/mesh_paths.py -- "$out"
cmp "$out" Fixtures/Parity/shortest-path.json
```

Blender’s [path implementation](https://github.com/blender/blender/blob/main/source/blender/bmesh/tools/bmesh_path.cc) and [operator options](https://github.com/blender/blender/blob/main/source/blender/editors/mesh/editmesh_path.cc) informed the adjacency and metric comparison.
