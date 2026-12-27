# Select Mirror and Side of Active

In Edit mode, use **Edit → Mesh Selection** or the command palette. Choose X, Y or Z in the mesh's local coordinates. Check the selection counts before choosing **Select**. Cancel leaves the original selection alone. These commands change only the selection, so the document stays clean and there is no separate Undo step.

- **Select Mirror…** reflects selected vertices, edges or faces across the mesh origin. Enable **Keep original selection** to add the matches. With it off, unmatched components drop out. A vertex on the plane can match itself. Matching prefers exact coordinates, then a unique reciprocal match within 0.00002 local units. Coincident or ambiguous vertices are skipped. Edges and faces need matching connectivity.
- **Side of Active…** extends a vertex selection. Select the reference vertex last. **Aligned** adds vertices within the threshold of its coordinate. **Positive** and **Negative** include that band and the chosen side. The threshold defaults to 0.0001 local units and ranges from 0.000001 to 50. Points exactly on the outer boundary are excluded from the band.

Each participating mesh has its own origin and active element. Use one visible, unlocked edit object per mesh. Hidden components are excluded. Invalid inputs or insufficient working memory leave all selections unchanged. World axes, custom orientations and topology-based symmetry are outside this comparison.

## Blender comparison

The [generator](../Scripts/Parity/axis_selection.py) offsets a grid object from the world origin. Blender 5.3.0 supplied [18 mirror and 36 side selections](../Fixtures/Parity/axis-selection.json) across all three axes. [AxisSelectionTests](../Tests/PolyCoreTests/TopologyQueryTests.swift) compares exact element sets, using vertex pairs to identify edges. Additional tests cover hidden components, stale inputs, multi-object failure, working-memory limits and selection history.

```sh
out=$(mktemp)
"$blender" --background --threads 1 --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/axis_selection.py -- "$out"
cmp "$out" Fixtures/Parity/axis-selection.json
```

## Local performance checks

Point `lib` at Release products containing PolyCore and PolyGeometry. Run from the checkout root.

```sh
mkdir -p .build
xcrun --sdk macosx swiftc -O -parse-as-library -swift-version 6 \
  -module-cache-path "$PWD/.build/axis-cache" -I "$lib" -L "$lib" \
  -I Sources/PolyGeometry/include -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Parity/axis_benchmark.swift -o .build/axisbench
.build/axisbench
xcrun clang++ -std=c++20 -O3 -I Sources/PolyGeometry/include \
  Scripts/Parity/selection_shrink.cpp -L "$lib" -lPolyGeometry -lz -o .build/shrinkbench
.build/shrinkbench
```

The Swift probe checks the exact vertex set after each query on a 257 × 257 grid. It skips three warmups and records 40 runs. One local run while CPU tests were active produced the following timings. These exclude scene setup, drawing and UI events.

| Query | Selected vertices | Median | p95 |
| --- | ---: | ---: | ---: |
| Mirror one vertex | 1 | 6.69 ms | 7.32 ms |
| Positive X from center | 33,153 | 1.46 ms | 1.51 ms |
| Shortest path across the center row | 257 | 3.20 ms | 3.23 ms |

The C++ probe checks all returned corner IDs on a single fully selected polygon. With 4,096 corners, Shrink took 15.393 ms before and 0.106 ms after visiting each loop only once. These are medians of three paired runs of 15 timed calls each after warmup. This comparison covers the corner query in isolation.
