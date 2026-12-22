# Region and boundary selection

**Region to Boundary Loop** switches from faces to edges. It keeps edges used by exactly one selected face. This includes holes and outside rims on an open sheet. An entire closed shell has no perimeter.

**Loop to Region** switches from edges to faces. Select simple, closed edge loops. Crossing any selected edge changes sides, so a loop inside another loop creates a hole. Only shells touched by the selection participate. Smaller and larger refer to face count on each shell. When both sides have the same count, the smaller option selects the side containing the lowest face ID. The outside rim of a sheet with only one available side selects that side with either option.

For example, select a cube face in Edit mode and convert it to its four boundary edges. Choosing the smaller region restores that face. Choosing the larger region selects the other five.

Open chains, branches, touching loops, loose wires and loops that fail to separate the surface cannot define an unambiguous region. Two diagonal faces touching at one vertex can produce touching boundaries. In that case, process one loop at a time. Errors leave the original selection on all edited meshes intact. Neither command changes the mesh.

## Benchmark

The [comparison](../Scripts/Performance/Regions.swift) targets the central 128 × 128 faces on a 256 × 256 grid and the 512 edges around them. It derives the expected IDs directly from vertex positions. The baseline uses the existing general domain conversions. They select every edge incident to a selected face, or every face with all its vertices on selected edges. Both conversions remain available for those purposes.

| Operation | Baseline differing IDs | New command differing IDs |
| --- | ---: | ---: |
| Find perimeter | 32,512 extra edges | 0 |
| Select smaller region | 16,384 missing faces | 0 |

Timings cover only the mesh queries, excluding drawing and input. The benchmark measures nine runs after one warmup. It compares selection accuracy because the operations compute different sets.

Build Release libraries at `a90d967` and the candidate into separate directories. Run from the repository root.

```sh
out=$(mktemp -d)
measure_region_selection() {
    lib="$1/Build/Products/Release"
    name="$2"
    shift 2
    xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -I "$lib" -L "$lib" \
        -I Sources/PolyGeometry/include -lPolyCore -lPolyGeometry -lc++ -lz "$@" \
        Scripts/Performance/Regions.swift -o "$out/$name"
    "$out/$name"
}
measure_region_selection .build/previous before -DBASELINE
measure_region_selection .build/current after
```

The [native tests](../Tests/PolyCoreTests/ModelingInventoryTests.swift) cover nested rims, independent shells, a nonseparating ring around a torus, stable ties, constrained memory and atomic multi-object selection.
