# Select Similar

In mesh Edit mode, select one or more reference components. Choose **Edit → Mesh Selection → Select Similar** and pick a property. Review the predicted selection count before committing with **Select**. The command extends the selection across disconnected parts of the same mesh. A selected unmarked edge, for example, finds other unmarked edges.

| Domain | Match exactly | Match within an absolute tolerance |
| --- | --- | --- |
| Vertex | Connected edge count, adjacent face count | Sculpt mask from 0 to 1 |
| Edge | Adjacent face count, UV seam or sharp mark | Length in local meters or squared length in m² |
| Face | Side count, material slot or smooth shading | Area in local square meters or perimeter in meters |

**Equal** is the default. **Greater** uses the smallest selected measurement and **Less** uses the largest. Counts compare strictly. Length, area, perimeter and mask comparisons include the limit and the tolerance band. The original selection always stays selected. Material slots, marks and shading support equality only.

For instance, select a quad and choose **Side Count → Greater** to find n-gons with more than four sides. To add faces at least as large as the reference, choose **Face Area → Greater** with zero tolerance. Use **Squared Edge Length (Blender)** for Blender’s squared-distance thresholds. An edge of length 1.125 m differs from one of length 1 m by 0.125 m in length and 0.265625 m² in squared length.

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

The candidate reports the median of nine trials after a warmup. The [native tests](../Tests/PolyCoreTests/MeshShortestPathTests.swift) exercise the selection criteria, independent per-object references, stale IDs, a constrained memory budget and boundary cases.

## Compare directional selection with Blender

Run `PRODUCTS=<release-products> BASELINE_PRODUCTS=<previous-release-products> bash Scripts/Parity/similar.sh <new-output-directory>` on Apple silicon. Omit the baseline directory to replay the old equal-only workflow on the current build. The baseline uses length for adjacent edges and squared length, valence for incident faces at a vertex, and area for perimeter. The test stores both Blender operator output and expected indices and checks the complete selection after one warmup and eleven timed queries per case.

On the 128 × 128 grid, selecting faces of area at least 1.5 m² returned 8,064 faces in 0.381 ms. Blender 5.3.0 selected the same set in 0.897 ms. The earlier equality-only workflow selected 2,688 faces in 1.111 ms. Timings are medians for the optimized Swift query and the Blender operator, excluding mesh construction, UI and display. The comparison used the original release library for the baseline and linked the optimized updated query against the same geometry library. Different operations and overheads limit speed comparisons.

The earlier workflow matched 2 of 18 cases. The updated workflow matched 14 operator selections exactly. On the remaining four **Less** cases for length, perimeter and area, Blender 5.3.0 left only the original selection. MacPoly extends the selection according to the measured upper bound, which matched independent BMesh measurements in all four cases. The script records these operator differences explicitly.
