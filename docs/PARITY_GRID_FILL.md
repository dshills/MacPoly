# Q11 · Grid Fill

In Edit mode, switch to Edge selection and select one closed boundary on each mesh to fill. Choose **Mesh → Grid Fill…** or search the command palette for **Grid Fill**. The new quads become the face selection. Undo restores the original mesh and selected edges on all participating objects in one step.

- **Span** sets the column count. On a boundary of N edges the grid has N/2 − Span rows. Type a span or use the stepper to see the dimensions and quad count before filling. With several openings, the count covers all selected rims. For example, Span 2 on a 12-edge rim gives 2 × 4 quads. Zero fits the strongest pairs of opposite corners and favors balanced dimensions when turns are equal.
- **Offset** rotates the four corners by a signed number of edges. With explicit span, the starting point is the vertex with the lowest stable ID. Automatic span starts at a detected corner. Input selection order has no effect. Positive offsets run against the new face winding.
- **Simple Interpolation** blends rows and columns between opposite boundary points. This is the default.
- **Smooth Boundary Blend** follows the curvature of the opening. Try this for a saddle, flared end or rounded fairing. A local frame in each column carries the side profiles across the gap while the rim stays fixed. Where the column and its tangent are nearly parallel, Grid Fill falls back to a corner-corrected blend of the boundary curves.

For a 16-edge opening, try Span 4 for a 4 × 4 patch or Span 3 for 3 × 5. Use Offset to turn the grid if a column bends too sharply. If a cell would flip, the edit stops with the rim intact. Try a different span or choose Simple Interpolation.

## Limits and data handling

The selection must contain one connected, consistently oriented loop of 4–8192 edges per mesh, with an even edge count and one adjacent face per edge. Its projection along the dominant normal axis must be simple. The operation rejects reversed cells, invalid topology and oversized allocations before publishing the edit. It does not test for intersections with unrelated surfaces. Use Bridge for pairs of loops. Existing restrictions for bound and shape-keyed meshes apply.

Grid Fill preserves existing element IDs, edge flags, corner data and pins. New faces inherit the material slot and shading of the face beside the starting edge. New corners are unpinned. At UV or color discontinuities the outgoing rim sample supplies the boundary value, except on single rows and columns of two or more quads. These strips copy both endpoints of each long-side edge from the adjacent wall. Where a short end wall has different values at the same corner, the long side takes precedence. A single quad keeps the outgoing sample rule.

All UV and color layers and vertex masks extend inward using the simple interpolation weights, including when using the smooth geometry option. This can blend values across UV seams. Check the new island before painting.

## Reproduce the comparison

Run from the repository root with the Blender executable set to the reference build.

```sh
BLENDER=/Applications/Blender.app/Contents/MacOS/Blender
mkdir -p .build/parity
"$BLENDER" -b -t 1 --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/grid_fill.py -- .build/parity/grid-reference.json
cmp Fixtures/Parity/grid-fill.json .build/parity/grid-reference.json
```

Run `PolyCoreTests/GridFillTests` with the project's test scheme. The fixture generator selects the inner rim of an annulus or the top of a tube and makes the first rim vertex active. Blender 5.3.0 generated the 15 references. Native tests compare ordered quad indices and winding, topology counts, interior positions, remap results and repeatability. All 15 cases match the reference connectivity. Every interior vertex must be within 0.000001 model units of the reference.

| Interpolation | Cases | Largest vertex deviation before | Largest vertex deviation now |
| --- | ---: | ---: | ---: |
| Simple, including rectangular holes, offset rings and a wavy tube | 9 | 7.34 × 10⁻⁸ | 7.34 × 10⁻⁸ |
| Smooth, unit-radius 12-edge ring | 1 | 0.032693 | 5.83 × 10⁻⁸ |
| Smooth, unit-radius 16-edge ring | 1 | 0.044896 | 8.39 × 10⁻⁸ |
| Smooth, wavy tube, signed offset, lifted corner and elliptical rim | 4 | 0.089385 | 3.13 × 10⁻⁷ |

These are bounds on the samples above. MacPoly uses stable IDs to orient its starting corner. Blender can enumerate an equivalent grid from the opposite corner on other rims. Native tests also cover a rotated and rescaled opening, rejection of a folded grid followed by a successful simple fill, automatic corner fitting, extreme signed offsets, invalid selections, scratch budget refusal, native mesh codec round-trip, named layers and multi-object undo and redo.

## Denser saddles

Use a Release build of PolyCore and PolyGeometry. Set `PRODUCTS` to its products folder. The benchmark writes the actual native coordinates and faces to a separate JSON file.

```sh
"$BLENDER" -b -t 1 --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/grid_fill.py -- --bench .build/parity/saddles.json
xcrun swiftc -O -parse-as-library -I "$PRODUCTS" -I Sources/PolyGeometry/include \
  Scripts/Parity/grid_fill.swift -L "$PRODUCTS" -lPolyCore -lPolyGeometry -lc++ -lz \
  -o .build/parity/grid-probe
.build/parity/grid-probe .build/parity/saddles.json .build/parity/native-grid.json
```

Each run warms up once and times 31 fills. Compare geometric errors using the same file on both builds. The Apple silicon measurements below use the median of five runs. The native call includes validation and remapping. Blender times the Python Edit mode operator. Both exclude input creation and file I/O. These numbers describe the individual operations, with different calling overheads.

| Saddle | Maximum deviation before → now | Native before → now | Blender 5.3.0 |
| --- | --- | --- | --- |
| wave64-0, 256 quads | 0.340772 → 2.96 × 10⁻⁷ | 178 → 174 µs | 307 µs |
| wave128-0, 1,024 quads | 0.351012 → 4.71 × 10⁻⁷ | 638 → 672 µs | 553 µs |

## Two duct openings in one edit

The [paired duct comparison](../Scripts/Parity/production_model_grid.py) creates two asymmetric, nonplanar openings that face opposite directions. Select both rims in Edge mode. Use **Mesh → Grid Fill…**, **Span** 10, **Offset** −3 and **Smooth Boundary Blend**. The 40-edge opening takes a 10 × 10 patch and the 56-edge opening takes a 10 × 18 patch. All 280 new faces should be selected. Undo restores both rims together.

The [native test](../Tests/PolyCoreTests/GridFillTests.swift) checks the expected vertex, edge and face counts without a reference file. It reconstructs directed edges from the new face corners. Each rim edge must oppose the adjacent wall, each interior edge must occur once in each direction and every quad must have positive signed area when viewed from outside its duct. Original vertex IDs and positions must stay fixed.

The two ducts also check how Grid Fill carries attributes across a seam. The test assigns a unit rectangle to the outgoing rim samples and deliberately different values to the other side. At normalized grid coordinates (u, v), the render UV must be (u, v), the active Bake UV (1 − v, u), the linear color (u, v, uv, 1 − uv) and the sculpt mask uv. Interpolation along either row or column gives these same values, so the test can check all 1,120 new corners without copying the kernel’s blending formula.

Only the wall beside the offset starting edge uses material slot 2 and smooth shading. Every new face inherits both. Each UV layer keeps its own original pin and gains none. Two marked rim edges retain their distinct crease and bevel weights. The test repeats the checks after native mesh encoding and decoding, then compares the encoded meshes before undo and after redo. These are MacPoly attribute checks. The Blender comparison covers geometry.

To include a fresh Blender comparison, run from the repository root on an Apple silicon Mac.

```sh
mkdir -p .build/parity
/Applications/Blender.app/Contents/MacOS/Blender -b -t 1 --factory-startup \
  --disable-autoexec --python-exit-code 1 --python Scripts/Parity/production_model_grid.py \
  -- "$PWD/.build/parity/ducts.json"
/Applications/Blender.app/Contents/MacOS/Blender -b -t 1 --factory-startup \
  --disable-autoexec --python-exit-code 1 --python Scripts/Parity/production_model_grid.py \
  -- --tapered "$PWD/.build/parity/tapered.json"
/Applications/Blender.app/Contents/MacOS/Blender -b -t 1 --factory-startup \
  --disable-autoexec --python-exit-code 1 --python Scripts/Parity/production_model_grid.py \
  -- --mixed "$PWD/.build/parity/mixed.json"
xcodebuild build-for-testing -project MacPoly.xcodeproj -scheme MacPoly-Focused-CoreTests \
  -configuration Debug -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$PWD/.build/DerivedData" -jobs 2
MACPOLY_DUCT_REFERENCE="$PWD/.build/parity/ducts.json" \
MACPOLY_TAPERED_REFERENCE="$PWD/.build/parity/tapered.json" \
MACPOLY_MIXED_REFERENCE="$PWD/.build/parity/mixed.json" \
  xcrun xctest -XCTest PolyCoreTests.GridFillTests \
  .build/DerivedData/Build/Products/Debug/PolyCoreTests.xctest
```

On Blender 5.3.0 (`02f0899d78e3`), all 280 ordered quads matched, including winding. The 81 and 153 new vertices stayed within the existing 0.000001 model unit tolerance. Maximum deviations were 2.97 × 10⁻⁷ on the 40-edge opening and 4.38 × 10⁻⁷ on the 56-edge opening, rounded up.

For the refusal check, undo the successful fill and deselect two neighboring edges of the larger rim. Its 54 remaining edges satisfy the count and span limits but form an open chain. Blender reported `FINISHED` and added 100 faces to the first duct and zero to the second. MacPoly rejected the edit as invalid topology. Both original meshes were byte-identical after the refusal. The edge selection and pending redo survived, and redo restored both complete patches.

### Narrow openings

The tapered ducts use four straight sides on a twisted bilinear surface. The test predicts the position of each quad corner from the surface equation. This checks the orientation of every cell even when the grid adds no vertices. All four cases stayed within 5 × 10⁻¹⁶ model units of the predicted positions.

| Columns × rows | Rim edges | New vertices | Comparison with Blender 5.3.0 |
| --- | ---: | ---: | --- |
| 1 × 1,499 | 3,000 | 0 | All 1,499 ordered quads matched |
| 999 × 1 | 2,000 | 0 | All 999 ordered quads matched |
| 5 × 251 | 512 | 1,000 | All 1,255 ordered quads matched. Maximum vertex difference below 4.14 × 10⁻⁷ |
| 1,499 × 1 | 3,000 | 0 | Analytic check only. Blender caps Span at 1,000 |

The mixed-wall test paints one complete UV square per quad on two tapered strips. A distinct blue value identifies each cell. It checks a 1 × 7 strip with Offset −3 and a reversed 7 × 1 strip with Offset +3. Taking one sample per vertex used to collapse UV edges and assign the wrong UV and color to 28 of 56 corners. All 56 now match the square and color predictions on both the render map and a rotated active map. A separate continuous UV map stays continuous. Original pins and wall attributes survive the fill and native mesh round trip.

With the starting corners aligned, Blender 5.3.0 matched all 14 ordered quads and 52 of 56 UV and color samples. At four corners Blender chose the competing short end wall. MacPoly preserves both long sides so each square stays intact. Blender's active material matched the MacPoly starting wall's slot 2 on all 14 quads. Shading differed. Blender made one of seven faces smooth on the first strip and all seven smooth on the second. MacPoly inherited smooth shading on the entire first strip and flat shading on the second.

On a separate 3,000-edge tube, `AutomationAuthoringTests/testLargeGridFillDistinguishesInvalidRimsFromGrowthLimits` checks both narrow spans. Span 1 and Span 1,499 each add 1,499 quads. Span 750 and automatic span return `limit_exceeded` under the scripting budget. Deselecting one rim edge leaves an odd count. Scripting returns `invalid_command` for that selection even when the requested span would otherwise trigger a budget refusal. MCP reports both refusals as `INVALID_AUTOMATION`. Its message distinguishes a missing edge from a budget problem.

### Running the edit through MCP or a Python script

The editor’s **Mesh → Grid Fill…**, MCP and scripting share the same modeling operation. For MCP, call `automation_run` with a version 1 JSON request encoded as a string in `request`. Send one `mesh.edit` command per object in the same request. Each command takes that object's UUID and zero-based edge indices from `mesh.read` with `include: ["edges"]`. For a four-edge opening, a request before string encoding looks like this.

```json
{
  "version": 1,
  "label": "Cap duct",
  "commands": [
    {"op": "mesh.edit", "operation": "gridFill", "id": "00000000-0000-0000-0000-000000000001",
     "edges": [3, 6, 9, 11], "settings": {"span": 1, "offset": -1, "simple": false}}
  ]
}
```

When the mesh has just one opening, replace `"edges": [3, 6, 9, 11]` with `"part": "open edges"` or use `duct.mesh.grid_fill(part="open edges", span=1, offset=-1, simple=False)` in Python. Use exactly one selector per edit. The [named-part check](../Scripts/Parity/grid_fill_parts.cjs) compares both forms on a duct with one capped end.

MCP also supports `build_steps` with a label and the same commands in `steps`. That tool accepts unique object names as IDs, such as `Duct 40` and `Duct 56`. Call `build_commands` with `{"names":["gridFill"]}` for the current settings.

For the paired ducts, use the two index lists in one Python script session. The session needs `document.read` to look up objects by name and `mesh.edit` to change geometry.

```python
import macpoly

with macpoly.script("Fill ducts", needs=["document.read", "mesh.edit"]) as scene:
    for name, rim in [("Duct 40", edges40), ("Duct 56", edges56)]:
        duct = scene.find(name)
        result = duct.mesh.grid_fill(edges=rim, span=10, offset=-3, simple=False)
        print(result["resultCount"])
```

The settings default to automatic span, offset zero and simple interpolation. Automation accepts spans from 0 through 4095, subject to the rim size, and signed 32-bit offsets. Requests must fit the scripting limits of 500,000 vertices and 2,000,000 corners per mesh. Automatic span uses a balanced rectangle to bound the allocation. An explicit span can fit a narrower patch under those limits.

The editor selects the new faces. Automation preserves object selection and makes the new faces available as `target: "result"` on each object in the transaction or script. The paired edit returns 100 and 180 faces. Run both commands in one MCP transaction or let a Python refusal end the script so a broken second rim leaves neither patch committed. To catch an error and continue the script, submit both commands in one `scene.run(steps)` batch. The [Python check](../Scripts/Parity/production_model_routes_client.py) verifies that this rolls back the two meshes and object selection before retrying.

The [route check](../Scripts/Parity/production_model_routes.py) links the Debug editor controller. It checks refusal when the graphics device is unavailable, simulates a restored device notification, then calls the fill action directly. It runs without a viewport, GPU rendering or a modal dialog. It reads the client rims, checks missing permission and the broken second rim, exercises editor and MCP undo and redo, and compares both saved mesh files byte for byte. A second pass marks only the target faces with smooth shading and compares the files again. The [editor check](../Scripts/Parity/production_model_routes.swift) verifies the marked face IDs against the difference between the original and filled meshes.

```sh
xcodebuild build -project MacPoly.xcodeproj -scheme MacPoly-CPU \
  -configuration Debug -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$PWD/.build/DerivedData" -jobs 2
python3 -B Scripts/Parity/production_model_routes.py .build/parity/duct-routes
```

Choose a fresh output directory for each run.
