# Checker Deselect

In Edit mode, select an area, chain or edge ring. Choose **Edit → Mesh Selection → Checker Deselect…** or search for **Checker Deselect** in the command palette. Set **Skip**, **Keep** and **Offset**. The highlighted steps in the strip will remain selected. The count shows the actual result across the selected meshes. Apply changes the selection only. Cancel leaves the original selection intact.

- Skip 1, Keep 1 alternates components. Offset 1 swaps the pattern.
- Skip 2, Keep 1 leaves every third element.
- Try selecting a grid of faces, applying the default pattern, then extruding individual faces.

Each mesh starts at its selected active component, falling back to the smallest selected ID. The first step is zero. Skip comes first and a positive offset advances through the period. Steps count shortest distances in the selected island. Other selected islands are left alone. Vertices connect across edges and faces across shared edges. Edges connect at shared vertices. An isolated starting edge follows opposite edges through visible quads. Edges belonging only to hidden faces cannot connect vertex islands. Non-quad rings and Blender’s full selection history are outside this comparison. Keep and Skip range from 1 to 1,000 in the sheet. Offset ranges from −1,000 to 1,000.

## Reproduce the comparison

After a Release build run `PRODUCTS=.build/DD/Build/Products/Release bash Scripts/Parity/checker.sh .build/checker-local` with a new output folder. Run `PolyCoreTests/CheckerDeselectTests` for multi-mesh rollback, extreme offsets and island boundaries.

Blender 5.3.0 ran `mesh.select_nth` with the same selected region and active element. The closest older option was a shortest path between two endpoints with a checker interval. It cannot operate on the full selection. For comparison we used the active element and last selected index as endpoints, adjusted the phase for Keep-first ordering, and enabled face stepping for the ring. That operation forces both endpoints to stay selected.

| Test | Prior path | Checker Deselect | Blender |
|---|---:|---:|---:|
| Exact selected sets over nine cases | 0/9 | 9/9 | 9/9 |
| 16 × 12 grid, selected faces | 15 | 96 | 96 |
| 128 × 128 grid, selected faces | 129 | 8,192 | 8,192 |
| 128 × 128 grid, median | 1.105 ms | 0.715 ms | 2.299 ms |

The nine cases include vertex and edge grids, a strip, a ring, offset bands, separated selections and a dense grid. The comparison checks every selected element by vertex index, face index, or pair of edge endpoints. Eleven trials follow one warmup. Timings cover optimized Swift queries and the Blender operator, excluding fixture setup and display. The tools do different work and the numbers apply to this fixture only.
