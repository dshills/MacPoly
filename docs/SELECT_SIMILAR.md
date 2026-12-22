# Select Similar

In mesh Edit mode, select one or more reference components. Choose **Select Similar** and pick a property. The command extends the selection across disconnected parts of the same mesh. A selected unmarked edge, for example, finds other unmarked edges.

| Domain | Match exactly | Match within an absolute tolerance |
| --- | --- | --- |
| Vertex | Connected edge count | Sculpt mask from 0 to 1 |
| Edge | UV seam or sharp mark | Length in local meters |
| Face | Side count, material slot or smooth shading | Area in local square meters |

Choose zero tolerance for an exact numeric match. The comparison includes the tolerance boundary. If the selected edge is 1 m long and tolerance is 0.125 m, the command includes a 1.125 m edge and excludes a 1.25 m edge. Only the original references contribute to that range.

The operation uses the unmodified mesh in local space. Face area uses the length of the polygon area vector, which gives projected area for a nonplanar polygon. Each edited mesh uses its own references. Meshes without reference components keep their selection. A stale reference, hidden or locked participating mesh, or invalid tolerance cancels the entire change. The active reference is preserved when possible. The command leaves geometry and undo history unchanged.

## Reproduce the selection benchmark

The fixture contains 10,000 disconnected right triangles with three distinct edge lengths. Starting with one horizontal edge, select all 10,000 horizontal edges. The original workflow adds 9,999 individual edge picks. The new workflow uses one length match at 0.001 m tolerance. Both checks compare the final IDs to the independently constructed set of horizontal edges. These counts compare editing actions. The timed portion measures only the new selection computation, excluding pointer movement, hit testing and viewport drawing.

Use separate Release products directories for baseline `a90d967` and the new code. Run from the repository root.

```sh
out=$(mktemp -d)
measure_similarity() {
    lib="$1/Build/Products/Release"
    name="$2"
    shift 2
    xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -I "$lib" -L "$lib" \
        -I Sources/PolyGeometry/include -lPolyCore -lPolyGeometry -lc++ -lz "$@" \
        Scripts/Performance/Similar.swift -o "$out/$name"
    "$out/$name"
}
measure_similarity .build/previous before -DBASELINE
measure_similarity .build/current after
```

The candidate reports the median of nine trials after a warmup. The [native tests](../Tests/PolyCoreTests/MeshShortestPathTests.swift) exercise all nine criteria, independent per-object references, stale IDs, a constrained memory budget and boundary cases.
