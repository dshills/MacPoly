# Q11 · Grid Fill

In Edit mode, switch to Edge selection and select one closed boundary on each mesh to fill. Choose **Mesh → Grid Fill…** or search the command palette for **Grid Fill**. The new quads become the face selection. Undo restores the original mesh and selected edges on all participating objects in one step.

- **Span** sets the column count. On a boundary of N edges the grid has N/2 − Span rows. For example, Span 2 on a 12-edge rim gives 2 × 4 quads. Zero fits the strongest pairs of opposite corners and favors balanced dimensions when turns are equal.
- **Offset** rotates the four corners by a signed number of edges. With explicit span, the starting point is the vertex with the lowest stable ID. Automatic span starts at a detected corner. Input selection order has no effect. Positive offsets run against the new face winding.
- **Simple Interpolation** blends rows and columns between opposite boundary points. This is the default and the closest match to Blender's simple option in the cases below.
- **Smooth Boundary Blend** uses a Coons patch, subtracting the bilinear corner surface from the two rail interpolants. This changes interior placement while fixing the boundary.

## Limits and data handling

The selection must contain one connected, consistently oriented loop of 4–8192 edges per mesh, with an even edge count and one adjacent face per edge. Its projection along the dominant normal axis must be simple. The operation rejects reversed cells, invalid topology and oversized allocations before publishing the edit. It does not test for intersections with unrelated surfaces. Use Bridge for pairs of loops. Existing restrictions for bound and shape-keyed meshes apply.

Grid Fill preserves existing element IDs, edge flags, corner data and pins. New faces inherit the material slot and shading of the face beside the starting edge. New corners are unpinned. At UV or color discontinuities the outgoing rim sample supplies the boundary value. All UV and color layers and vertex masks extend inward using the simple interpolation weights, including when using the smooth geometry option. This can blend values across UV seams. Check the new island before painting.

## Reproduce the comparison

Run from the repository root with the Blender executable set to the reference build.

```sh
BLENDER=/Applications/Blender.app/Contents/MacOS/Blender
mkdir -p .build/parity
"$BLENDER" -b -t 1 --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/grid_fill.py -- .build/parity/grid-reference.json
cmp Fixtures/Parity/grid-fill.json .build/parity/grid-reference.json
```

Run `PolyCoreTests/GridFillTests` with the project's test scheme. The fixture generator selects the inner rim of an annulus or the top of a tube and makes the first rim vertex active. Blender 5.3.0 and 5.3.1 produced byte-identical references. Native tests compare ordered quad indices and winding, topology counts, interior positions, remap results and repeatability. All 11 cases matched the reference connectivity.

| Interpolation | Cases | Largest vertex deviation in model units |
| --- | ---: | ---: |
| Simple, including rectangular holes, offset rings and a wavy tube | 9 | 0.00000007336 |
| Smooth, unit-radius 12-edge ring | 1 | 0.032693 |
| Smooth, unit-radius 16-edge ring | 1 | 0.044896 |

The smooth results are approximate. Tests bound deviations for those two fixtures only. They also cover automatic corner fitting, extreme signed offsets, invalid selections, scratch budget refusal, native mesh codec round-trip, named layers and multi-object undo and redo.
