# Additional review of 45 mesh operators

The [modeling decisions](../Fixtures/Parity/Catalogue/modeling.json) cover 45 mesh operator IDs from the pinned Blender 5.3.0 catalogue. All were unreviewed in P00 and absent from the [218-row review](PARITY_INVENTORY.md). Each decision retains its Q11 assignment. Each points to a specific implementation and a native test. For gaps these anchors show the nearest supported behavior and where it falls short.

**No operation qualifies from this audit.** The generator verifies evidence locations and file digests. It runs no modeling operations. A candidate covers only its stated action. The review grants no credit to separate option, gesture or menu IDs.

## Reproduce

Use a verified P00 evidence folder containing `reference.json` and `catalogue.json`. Write to a fresh output directory. Both flags must match when verifying.

```sh
base=.build/parity/inventory-p00
out=.build/parity/modeling-audit
python3 Scripts/Parity/inventory_delta_tests.py
python3 Scripts/Parity/inventory_delta.py "$base" --followup --modeling --out "$out"
python3 Scripts/Parity/inventory_delta.py "$base" --followup --modeling --verify "$out"
```

Omit `--followup` to combine the original P15 decisions directly with these rows. Omit `--modeling` to reproduce the earlier review modes. The [separate checksum](../Fixtures/Parity/Catalogue/modeling.sha256) covers the canonical JSON. An unknown ID, overlap, reassignment, invalid test or ambiguous anchor stops the audit.

## Original scope

There are 33 candidate routes and 12 gaps among these 45 decisions. The combined review covers 263 of 18,212 IDs and leaves 17,949 unreviewed.

| Area | Examples and remaining checks |
| --- | --- |
| Selection | Compare edge-loop termination, ring delimiters, open boundaries, connectivity, angle cutoffs and multi-object selection. A flood does not compute a shortest path. |
| Topology | Check delete scope, disconnection, weld, cut offsets, poke, refinement and separation. Gaps cover loose deletion, vertex and face dissolve, rotating an edge, grid fill, triangle pairing and connecting a path across several faces. |
| Movement | Verify arbitrary translation after region extrusion. Individual face extrusion remains a gap. Spin currently covers disconnected copies. |
| Normals and layers | Compare winding, seams and active UV map replacement. Sharp marking and flat or smooth face shading have kernel support. Selected-component editor commands were missing at review. |
| Primitives | Four generation routes need independent comparisons for dimensions, caps, poles, generated UVs and alignment in Edit mode. |

The [focused native tests](../Tests/PolyCoreTests/ModelingInventoryTests.swift) check selections on a grid and separated islands, invert and clear, independent sharp and seam flags, face smoothing and winding, and duplicate-only spin endpoints. Run `ModelingInventoryTests` in `PolyCoreTests` separately from the inventory audit. Cross-tool geometry, modal behavior and the complete hinged case in Q11 remain distinct checks.

## Follow-up

With both flags, the [modeling follow-up](../Fixtures/Parity/Catalogue/modeling_followup.json) revisits explicit gaps while retaining the original 45 decisions when only `--modeling` is specified. [Select Mirror and Side of Active](PARITY_AXIS_SELECTION.md) work in local coordinates. [Shortest paths](PARITY_SHORTEST_PATH.md) match the 72 reference selections, with additional edge cases under study. The Mesh menu now also exposes Mark Sharp, Clear Sharp, Shade Smooth and Shade Flat on selected components in Edit mode. These actions apply across cages with a single Undo. Custom split normals still take precedence.

[Delete Loose Selected](PARITY_TOPOLOGY.md#delete-loose-selected) supports one domain per operation. [Dissolve Faces and Triangles to Quads](PARITY_FACE_MERGE.md) now have selected-region workflows with boundary protection. The original 45 decisions above remain available.

The latest follow-up adds five more candidate routes on this sample.

| Action | Measured scope |
| --- | --- |
| [Grid Fill](PARITY_GRID_FILL.md) | Simple and smooth match 15 sampled Blender rims within 0.000001 model units, with matching quads and winding. |
| [Dissolve Vertices](PARITY_VERTEX_DISSOLVE.md) | Default tested fans and chains. Protected attribute boundaries can block a merge. |
| [Extrude Individual Faces](PARITY_INDIVIDUAL_EXTRUDE.md) | Local face normals with separate sidewalls. Adjacent faces can produce overlapping walls. |
| [Rotate Edges](PARITY_EDGE_ROUTE.md) | Disjoint pairs. A reference rotation producing a zero-area face is rejected. |
| [Connect Vertex Path](PARITY_EDGE_ROUTE.md) | Ordered waypoints with an unambiguous forward route. |

With both flags the audit now contains 263 scoped candidates. Another **17,949 IDs await review**. These are sampled workflows with known limitations. Zero operations qualify from the review.

## Selection and Geometry Nodes

The [editing review](../Fixtures/Parity/Catalogue/editing.json) adds five mesh selection operators, 22 geometry nodes and three instance transforms. Each row names an implementation, an XCTest and the comparison still needed. Use the same flags on both commands to include these decisions alongside the earlier reviews.

```sh
python3 Scripts/Parity/inventory_delta.py "$base" --followup --modeling --editing --out .build/parity/editing
python3 Scripts/Parity/inventory_delta.py "$base" --followup --modeling --editing --verify .build/parity/editing
```

The combined inventory has **293 candidates and 17,919 unreviewed IDs**. Options and sockets keep their own status. Running `Scripts/check.sh unit` checks the source and test references without requiring Blender.

### Five additional Q13 candidates

The live Blender 5.3.0 catalogue lists Cube, Index, Object Info, Join Geometry and Group as separate Geometry nodes. Each was unreviewed in P00. The expected results below follow from the graph inputs and geometry. The overlay checks evidence locations only. It runs zero comparisons and qualifies zero operations.

| Node | Independent check in MacPoly | Boundary for further comparison |
| --- | --- | --- |
| Cube | A cube with scalar side length `s` spans `s` along X. Five generated prototypes must span 1 through 5 respectively. A separate switch test counts six faces on the cube branch. | Check per-axis dimensions and subdivisions, winding and UVs. |
| Index | Among 16 incoming placements, the even indices in the eight-element range starting at 3 are 4, 6, 8 and 10. Realizing those must preserve the other placements and their order. | Check other domains, input reordering and nested instances. An index can change while a stable ID stays the same. |
| Object Info | A unit cube centered at X = 5 relative to a host at X = 1 has minimum X = 3.5. Moving the source to 8 raises that bound to 6.5 in both shared and mesh form. | MacPoly defaults to relative space. Blender’s pinned factory default is original space. Select the same space explicitly and check nonuniform transforms and separate transform outputs. |
| Join Geometry | Combining a red input and a blue input must retain both materials when the second input is a mesh or an instance. Losing either input fails this check. | Compare multi-input order, mixed geometry types and attribute conflicts. |
| Group | Grouping, nesting and ungrouping a valid selection must preserve positions, face corner counts and placements. Ungrouping restores node IDs. | Check interface edits, updates to shared groups and recursion errors. |

### Separate Blender measurements

On the M4 Pro at `1c7252926`, Blender 5.3.0 build `02f0899d78e3` reproduced all 54 [axis selection references](PARITY_AXIS_SELECTION.md) byte for byte. The extended [curve spacing comparison](PARITY_GEOMETRY_SOCKETS.md#compare-curve-sampling) at `2077bbb50` matched positions and forward directions in 24 of 24 cases across 4,256 placements. Maximum position error was 0.00006104 model units on Links. Roll around the tangent, attribute transfer, performance and the five Q13 comparisons above remain open.

### Cube sizes and Join Geometry order

In the native Geometry Nodes editor, add **Shapes → Cube** and enter **Size**. A new MacPoly Cube uses the catalog default of 2. Blender 5.3.0 starts at 1. Enter the same value when comparing them. The editor accepts a typed value beyond the old slider range of 0.1 to 4. A saved explicit size stays as authored until edited. Choose **Separate X, Y, Z** to edit three lengths, starting from the current side. **Use X for All Axes** copies X to Y and Z and returns to one size. Undo restores the previous dimensions. Direct edits constrain each length to 0.00001 through 1,000,000. A size exposed on the object keeps its type and can have narrower limits. Hide that input before changing its type.

For MCP, call `geo_nodes_edit_graph` with the object name and these `steps`. For Python, use `scene.tools.geo_nodes_edit_graph(object="Cube", steps=steps)` in a session with `tools.run`. The same edits work in both clients.

```json
[
  {"do":"add","kind":"primitiveCube","name":"Box","settings":{"size":8}},
  {"do":"connect","from":"Box","to":"Group Output"}
]
```

For a box, use `"settings":{"size":[2,4,8]}` in the add step or call the same tool with `[{"do":"set","node":"Box","settings":{"size":[2,4,8]}}]`. A single number restores equal sides. MCP `geo_nodes_catalog` and Python `scene.tools.geo_nodes_catalog(search="Cube")` describe both forms. The existing steps schema accepts either form. A vector with the wrong number of components rejects the entire edit.

To combine two displaced cubes, connect them to **Join Geometry** in order, using `GeometryA` then `GeometryB`. The [comparison](../Scripts/Parity/cube_join.py) uses `geo_nodes_edit_fields` (Python `scene.tools.geo_nodes_edit_fields`) on **Delete Geometry** with face selection **Index < 6** to test which cube survives. Blender places each newly connected link above the previous link. The test matches the displayed input order.

After a Debug build for testing, run the following commands with a fresh output directory.

```sh
python3 -B Scripts/Parity/cube_join_tests.py
python3 -B Scripts/Parity/cube_join.py --out .build/parity/cube-join
```

The probe reopens native editor, MCP and Python projects, checks native undo and rejects a two-component size through both automation clients. It verifies the eight distinct corners, six outward quads, paired edges, area and signed volume of each cube. For dimensions x, y and z, the independent expectations are 2(xy + yz + zx) and xyz. The native path drives the editor controller directly. Pointer interaction, UVs, subdivisions and overlapping inputs remain unverified.

The original twelve cases matched on the three MacPoly paths and Blender 5.3.0 build `02f0899d78e3`. These include sides 0.125, 1, 3.5 and 8, the MacPoly default against an explicit Blender side of 2, both join orders with and without deleting the first six faces, and three unequal boxes. The 0.125 × 1 × 3.5 box had area 8.125 and signed volume 0.4375. Both 2 × 4 × 8 and 8 × 2 × 4 had area 112 and volume 64. Corner checks distinguish the two orientations. The joined surface area was 73.59375 and the volume was 42.876953125. Deletion left exactly the second input in both orders.

Zero is an intentional difference. Blender returned eight coincident points and six collapsed quads at zero. Each MacPoly path saved and evaluated 0 and −1 as 0.00001 and 2,000,000 as 1,000,000. Mixed vector inputs also exercised both bounds. These five boundary cases are excluded from the 24 shared cases.

### Joining shared copies in socket order

**Join Geometry** assigns shared copy indices to **GeometryA** first, then **GeometryB**. This keeps the copy indices consistent with ordinary mesh faces and stored values. Connecting B first or reconnecting A used to change which prototype **Realize Instances** selected. Existing graphs saved with B wired first may now realize a different copy when using index-based selection.

The four additional cases in the same probe use a 1 × 2 × 4 box at x = −2 and a 2 × 4 × 8 box at x = 4. Connect **Curve Line** from the origin along +X to **Curve to Points** with count 1. Feed that point to two **Instance on Points** nodes, one for each translated box. Connect **GeometryB** before **GeometryA** on **Join Geometry**, then realize both copies and optionally delete the first six faces. Repeat with the boxes exchanged.

The editor controller builds these links directly. MCP uses `geo_nodes_edit_graph` and Python uses `scene.tools.geo_nodes_edit_graph`. Both send the [same steps](../Scripts/Parity/cube_join.py), with `copies=True` in the probe, and apply the deletion field as above.

Blender 5.3.0 and the MacPoly CPU evaluation of reopened graphs both yielded area 140 and signed volume 72 for the full join. Deleting faces 0–5 retained the B box with volume 64 or 8 respectively. A separate CPU test realizes only the first copy and verifies that the other prototype stays shared. For the small box on A, the first volume changed from 64 to 8 and the retained volume from 8 to 64.

### Joining meshes with loose vertices

A mesh can have vertices without any faces. **Join Geometry** and version 2 **Instance on Points** used to discard those meshes, losing the vertices and their stored values. After **Realize Instances**, direct mesh vertices precede realized copies. Within each component the join follows A, then B.

In the Geometry Nodes editor, connect **Group Input** from a mesh with three loose vertices at (−4, 0, 0), (−5, 2, 1) and (−6, −1, 3) to **Join Geometry**. Connect a 2 × 4 × 8 box translated by +4 along X to the other socket. Test both orders and pass either branch, both or neither through **Instance on Points** with one point at the origin as above. Realize any copies after joining. The [probe](../Scripts/Parity/cube_join.py) uses the same graphs in the editor controller, MCP `geo_nodes_edit_graph` and Python `scene.tools.geo_nodes_edit_graph`. The `loose` argument to its `steps` helper chooses A (0) or B (1). The `copyLoose` and `copies` flags control the input and box respectively.

Blender 5.3.0 and MacPoly CPU evaluation after save and reopen passed all eight new cases. Each result needs 11 vertices, 12 edges, six outward quads, area 112 and signed volume 64. The three points retain their coordinates and have no attached edges. A separate CPU test stores each loose vertex’s X coordinate and verifies that the value follows the vertex and defaults to zero on the box. This fixture does not cover wire edges or legacy instancing.

### Storing separate face values on branches of one cube

In the Geometry Nodes editor, connect one **Cube** to two **Store Value** nodes. Store a number named `Tag` on faces, using 2 on A and 5 on B. Join the results in **Join Geometry**. Use **Instance on Points** at the origin on either branch, both or neither, and **Realize Instances** after the join when needed. For MCP use `geo_nodes_edit_graph`, or call `scene.tools.geo_nodes_edit_graph` in Python. Set each `storeValue` node’s `settings` to `{"name":"Tag","on":"face","value":2}` or its counterpart with 5.

Each box contributes six faces. In mesh order, expect six 2s followed by six 5s, except when only A is instanced. In that case the direct B faces come first. Swapping the numbers reverses each expected array. The [CPU regression](../Tests/PolyEvaluationTests/GeometryStoredValueTests.swift) checks all eight arrays and verifies that two instanced branches still share their underlying cube storage. Previously all 12 faces took the first branch’s number. This check covers a pair of mesh attributes on the same domain. A collision between a mesh attribute and an instance attribute is a separate case.

### Realizing a named value on copies

In the Geometry Nodes editor, use **Store Value** on copies after **Instance on Points**. Join that branch with a direct cube, then use **Realize Instances**. For inspection, append a **Store Value** node named **Read** on vertices with a different attribute name and a Position → X value field. Open **Fields & Spreadsheet** on **Read**. MCP `geo_nodes_edit_graph` and Python `scene.tools.geo_nodes_edit_graph` take a `storeValue` step with `settings` such as `{"name":"Tag","on":"instance","value":77.25}`. Attach the field with `geo_nodes_edit_fields` or `scene.tools.geo_nodes_edit_fields`. Read `stored.Tag` with `geo_nodes_spreadsheet` or `scene.tools.geo_nodes_spreadsheet` using node `Read` and domain `vertex`.

A copy supplies the value at each vertex, including loose vertices, when the prototype lacks that name. A prototype’s own value takes precedence. A same-name numeric face layer on a box contributes the mean of the three incident faces at each vertex. A layer stored only on faces stays on faces. This can change a later face read when neighboring faces have different values and the same name also occurs on copies.

The [CPU test](../Tests/PolyEvaluationTests/GeometryStoredValueTests.swift) checks both input orders. The direct cube comes first with eight zeros. Three loose vertices receive 77.25 each or retain their own 3.25, 6.5 and 9.75. A copied cube receives 99.5 per vertex or uses the incident means of face values 1, 2, 3, 4, 8 and 16. The test derives those means from the prototype’s face corners and checks the stored domain directly. See the float comparisons below for edge and corner collisions.

On the integrated Debug build the editor controller, MCP and Python each saved and reopened twelve graphs. All eight shared-cube cases retained the two six-face arrays in the expected order. The other four cases used three loose vertices in both socket orders, with either an instance value of 77.25 or a prototype value of 3.25. All three routes previously returned just six zeros for the instance-only cases. Each now returns eight zeros for the direct cube followed by the three authored values. Undo restored the source after every editor edit.

A separate Blender 5.3.0 run on the M1 Pro measured vertex-domain floats in both socket orders, including all three loose points. The prototype’s varying face values agreed with the incident-face means to within 0.00000032. The independent CPU check uses MacPoly’s own topology to calculate each vertex’s expected value.

### Joining same-name float attributes on different mesh domains

**Join Geometry** now chooses the same domain regardless of which socket receives each float layer. The order of priority is face corners, vertices, edges, then faces. A realized instance value has vertex priority. The prototype still supplies the values when the name matches. A prototype edge value therefore contributes to the mean at each vertex, while a corner value stays on its own face corner.

In the Geometry Nodes editor, connect one **Cube** to two **Store Value** nodes with the same name, `Tag`. Choose different domains. Use fields **Index + 10** on A and **Index + 100** on B, join and inspect as above. Repeat with the domains exchanged. For the copy test, use the first store as the prototype, store 99.5 on its copy, join with an untagged cube in both orders and realize. MCP `geo_nodes_edit_graph` and Python `scene.tools.geo_nodes_edit_graph` use `face`, `edge`, `vertex` or `corner` for `on`. Use `geo_nodes_edit_fields` or `scene.tools.geo_nodes_edit_fields` for the indexed values.

The [CPU test](../Tests/PolyEvaluationTests/GeometryStoredValueTests.swift) and a Blender 5.3.0 build `02f0899d78e3` comparison covered twelve ordered mesh pairs and eight copy cases. The independent checks used each cube’s own vertex, edge and face order. They averaged the two faces at an edge, the three faces or edges at a vertex, and the two edges meeting at a corner within its face. A corner takes its own face or vertex value directly. Each engine supplied 592 floats. The largest Blender error was 0.00000509. The CPU test checks each value to 0.000000000001. Mixed types, non-float conflicts and nonmanifold meshes remain unverified.

The Debug CLI ran these 20 graphs through MCP and saved each Python result. After reopening the Python projects, all 592 spreadsheet values matched the MCP results in mesh index order. For automation, a `storeValue` setting takes a plain number. A float constant inside `programJSON` instead uses the field program’s encoding, for example `{"id":"base","op":"constant","inputs":{},"muted":false,"value":{"float":{"_0":10}}}`.

### Disconnected vertices and wires

A constant float stored on faces, edges or corners follows the same incidence rules as an indexed field. A vertex with no contributing elements receives zero. An edge with no incident face receives zero from faces and corners. On a wire, its endpoints still receive the edge’s value. A joint Blender 5.3.0 and independent topology check covered 140 cases and 3,784 values. The maximum Blender difference from the calculated means was below 0.00000064.

To repeat the loose-point check, use the direct loose-vertices join above with the points on A. Store a constant 7 named `Tag` on faces after the join. With the vertex inspection setup above, the three loose points read zero, followed by eight sevens on the box. Repeat with edges and face corners. The editor, MCP and Python returned these same eleven values in each case. Reopening preserved the results and undo restored the source in the editor. The integrated editor also matched the 592 values in the mixed-domain check above after save and reopen.

A corner layer has no rows for loose vertices or wires. When joining a vertex layer with a same-name corner float layer, reading back the result on an isolated vertex gives zero in both applications. Use separate names to retain those isolated values. The constant-field correction covers floats. Other field types need separate verification.

### Moving a reflected Object Info copy with the pointer

With the arm64 Debug app built on a Metal Mac, run `python3 Scripts/Parity/visibility.py --derived-data .build/DerivedData --out .build/visibility-1`. Use a fresh output directory. The [probe](../Scripts/Parity/visibility.swift) sends mouse and Escape events to the native viewport in an isolated hidden window. It uses the Debug hook to mark the current frame as displayed, then the viewport's Metal ID pass handles selection.

The **Object Info** graph uses Original space so moving the host moves the copy. Its tetrahedron has unequal scales and a quarter turn about Z. A small cube sits behind the projected triangle. The first click must select the host, with the stable placement ID only for a retained copy. A click inside the bounding box but outside the triangle must clear selection.

An orthographic width of 8 across 800 logical points gives 100 points per scene unit. Dragging the Move tool's XY handle 200 points right and 50 up must move the host by (2, 0.5, 0) within 0.000001 scene units. Escape must restore the original scene without a history step. A completed drag must create one step, expose the cube at the old position and make the copy selectable at the new one. Undo and redo must restore both scene contents and pick results.

All eight cases passed on the M4 Pro, crossing ordinary and reflected hosts, retained and realized copies, and 1× and 2× drawable scales. This exercises the pointer handlers and the editor's transform history. Physical input routing, visible display presentation and Blender interaction timing remain unverified.

### Exposing a brake in Hypercar Studio Reveal

The same [pointer probe](../Scripts/Parity/visibility.swift) opens the tracked [Hypercar Studio Reveal](../Examples/HypercarStudioReveal.macpoly) package read-only and edits an in-memory copy at 1× and 2×. It looks along −X at the rear-left wheel from two metres away. A 27 mm lens on a 36 mm horizontal sensor gives a focal length of 600 logical points in this 800 × 600 view. Dragging the Move tool’s YZ handle 222 points right and 132 up must translate only that wheel by (0, 0.44, −0.74) metres within 0.000001 metres.

For each click at (x, y), the probe casts a ray from (2.85, 0.49, −1.32) along (−1, (300 − y) / 600, (400 − x) / 600) against the saved mesh positions. It independently computes the nearest triangle before and after the prescribed translation. The expected picks are fixed as a second check on the scene and the ray calculation.

| Logical point | Before, after Escape or after undo | After the drag and redo |
| --- | --- | --- |
| (405, 296) | Rear-left wheel | Rear-left brake |
| (622, 168) | Car body | Rear-left wheel |
| (744, 158) | Studio wall | Rear-left tire |
| (760, 158) | Studio wall | Studio wall |

Perspective brings the near side of the tire into the third ray, beyond the wheel’s radius projected at the pivot depth. The fourth ray clears the tire throughout.

The probe first presses Escape during a full YZ drag. It checks the scene contents, document revision, saved or unsaved state, wheel selection and both history counts immediately, then checks them again after mouse-up. Both checks require the preview to have ended. All four original picks must still work.

The probe then commits the full move and undoes it. With one redo entry pending, it cancels a half-distance drag (111 points right and 66 up). Redo must still restore the full move. The probe repeats the four picks at each step using the native viewport handlers in a hidden window, with the same limitations as the reflected-copy check.

Both display scales passed on the M4 Pro, including 48 production-scene picks across the two scales. The eight reflected-copy cases also passed in the same run.

### Picking overlapping copies after partial realization

Create three boxes on a line from (−0.75, 0, −2) to (0.75, 0, 2). Each box measures 1.2 × 2 × 1 in the host's local coordinates. In **Geometry Nodes**, use **Curve to Points** with a count of 3, turn off **Keep Upright** and turn off **Follow Point Direction** in **Instance on Points**. Name the host Boxes and scale it by (1.5, 0.5, 1). Select the middle copy. Set up **Realize Instances** with **Start** 1, turn off **All remaining placements** and enter **Count** 1. Connect it before the output.

The equivalent MCP call is `geo_nodes_realize` with `{"object":"Boxes","start":1,"count":1}`. In a Python session with `tools.run`, use `scene.tools.geo_nodes_realize(object="Boxes", start=1, count=1)`.

The selected middle box becomes part of the host mesh. **Move to Collection** and the Python console can use the host immediately. Undo brings back the middle copy and its selection. Redo selects the host again. If the last copy was selected instead, it keeps the same stable ID even though its position in the remaining list changes.

The [viewport probe](../Scripts/Parity/visibility.swift) uses the same camera width and display scales as the reflected Object Info check. Viewed along −Z, the box centers are 112.5 points apart and each half-width is 90 points. The click 55 points left of center must hit the middle box in front of the first. The click 55 points right of center must hit the last box in front of the middle. The probe also reverses the depths and mirrors the host independently. Object IDs alone cannot distinguish the three boxes, so it checks the selected placement ID on each click.

The probe repeats the picks after a cancelled move, a completed move of (1, 1.5, 0), two undos and two redos. It also checks a graph preview across a frame change, cancellation, the command used by automation and restoration of a prior selection. These checks use synthetic events in a hidden Debug viewport.

On the M4 Pro, all eight combinations passed at 1× and 2×, including 408 clicks. Before the repair, all eight kept a stale placement ID after the selected box became mesh. A separate local check sent the same partial realization through the MCP registry with an editor-backed test host and through the Python client with the app’s script runner. Both allowed immediate use of the host in the console. A negative MCP start index left the scene, history and selection unchanged.

### Removing a selected copy or clearing its graph

Start with the three boxes above, before realization. Name the **Curve to Points** node Places. Select the last box and reduce **Count** from 3 to 2. Undo, then choose **Clear Graph** in the Geometry Nodes editor. Each committed edit should select Boxes and enable **Move to Collection**. Undo should restore the three boxes and the original selected copy.

| Action | MCP name and arguments | Python with `tools.run` |
| --- | --- | --- |
| Reduce count | `geo_nodes_edit_graph` with `{"object":"Boxes","steps":[{"do":"set","node":"Places","settings":{"count":2}}]}` | `scene.tools.geo_nodes_edit_graph(object="Boxes", steps=[{"do":"set","node":"Places","settings":{"count":2}}])` |
| Clear graph | `geo_nodes_clear` with `{"object":"Boxes"}` | `scene.tools.geo_nodes_clear(object="Boxes")` |

The endpoints stay fixed when count drops to two. The middle copy keeps its identity and moves to the last endpoint. A field selecting only indices below two produces the same two remaining IDs but keeps the underlying third row. Its selection must survive. The [probe](../Scripts/Parity/visibility.swift) also checks hidden hosts, slider preview, automation restoring the previous selection, undo and redo.

The count check covers one **Instance on Points** connected to the output directly or through **Scale Instances**, **Rotate Instances** and **Translate Instances**. The visible batch must match the count on a single spline. The probe checks explicit and default Count mode, including a reduction to one copy. Missing picks in nested or joined graphs, or when the filter still hides rows, remain ambiguous.

When an object input supplies Count, a copy may disappear for only one frame. The editor preserves its selection. The probe keys three copies on frame 0 and two on frame 1. On frame 1 it changes the prototype box size. Returning to frame 0 must restore the third copy with its selection. Separate editor-backed MCP and Python checks repeated this change on ordinary and reflected hosts.

On the M4 Pro, the hidden Debug viewport passed all eight combinations of display scale, depth order and reflection. A separate local check repeated both edits on ordinary and reflected hosts through the editor-backed MCP registry and Python script runner. All eight edits restored host access in the console. Undo restored the original selected copy and redo selected the host again. Rejected MCP calls left the document, history and selection unchanged.

### Reducing the count after transforming copies

In the same three-box graph, connect **Scale Instances** (0.5, 0.5, 1), **Rotate Instances** (90° around local Z) and **Translate Instances** (0, 0.5, 0 in host space) between the emitter and Output. Select the last box and reduce **Places → Count** from 3 to 2. Use the same `geo_nodes_edit_graph` MCP call or `scene.tools.geo_nodes_edit_graph` Python call shown above.

The last endpoint still has a box, but it now belongs to the former middle row. The host becomes active on commit. Clicking the endpoint selects the surviving row. Undo restores the original last row and its selection. The [viewport probe](../Scripts/Parity/visibility.swift) checks the projected half-width of 75 points and half-height of 15 points with clicks one point inside and outside the edges. It checks both endpoint centers to within 0.000001 model units.

Before this repair, all eight combinations of display scale, depth order and reflection retained a stale selection after the reduction. All eight passed afterward, including a rejected graph edit during preview and the hidden, filtered and animated controls. A separate local check used the editor-backed MCP registry and the Python script runner on ordinary and reflected hosts. Both selected the host after the edit, restored the original copy on Undo and rejected a missing node without changing the scene, history or selection.

### Keeping a copy selected across animated splines

**Curve to Points** applies Count to each spline. A cube passed through **Mesh Edges to Curve** has twelve separate splines when all its edges are selected. Select **Index < Edge Limit** and animate Edge Limit from 12 on frame 0 to 1 on frame 1. With Count fixed at 2, the first frame has 24 placements and the next has two. Select the last copy on frame 0. On frame 1, set the prototype cube **Box → Size** to 1. Undo or redo the edit on frame 1, then return to frame 0. The same copy should still be selected.

| Entry point | Prototype edit on frame 1 |
| --- | --- |
| Geometry Nodes | On the Boxes host, set the Box node to a uniform size of 1. |
| MCP | `geo_nodes_edit_graph` with `{"object":"Boxes","steps":[{"do":"set","node":"Box","settings":{"size":1}}]}` |
| Python with `tools.run` | `scene.tools.geo_nodes_edit_graph(object="Boxes", steps=[{"do":"set","node":"Box","settings":{"size":1}}])` |

A visible batch matching Count only proves that the current frame contains one spline. The editor uses Count to repair a missing selection when the source guarantees one spline, including Curve Line, Curve Circle and Object Curve. It follows the curve through Resample Curve, Trim Curve, Set Curve Radius and Store Value on Curve. It leaves selections on mesh-derived curves alone because even an unselected edge can return on another frame.

For the three-box count reduction above, try an ordinary **Transform** with a Y translation of 0.5, then try a muted **Translate Instances** with the same translation. Use the same Places count edit in the UI, MCP or Python. Both paths preserve the row IDs. After reducing Count to 2 the host should be selected, and clicking the last endpoint should select the former middle row. Only the active transform moves the endpoint.

The hidden viewport check passed all eight variants at 1× and 2×, including undo, redo and a rejected prototype edit. Reflected hosts included an intermediate Resample Curve node. Separate editor-backed MCP and Python runs repeated all three edits on ordinary and reflected hosts. All 12 edits and 12 missing-node refusals passed.

### Removing a copy when fields or stored values are present

Start with the three boxes above. In **Geometry Nodes**, try each of these changes separately.

- On **Instance on Points**, give the **Scale** field a constant value of 0.5.
- Insert **Store Value on Points** between **Places** and **Instance on Points**.
- Insert **Store Value** after **Instance on Points** and set **Store On** to **Copies**.

Select the last box and reduce **Places → Count** from 3 to 2. The equivalent MCP call is `geo_nodes_edit_graph` with `{"object":"Boxes","steps":[{"do":"set","node":"Places","settings":{"count":2}}]}`. In Python with `tools.run`, use `scene.tools.geo_nodes_edit_graph(object="Boxes", steps=[{"do":"set","node":"Places","settings":{"count":2}}])`.

The host becomes selected and **Move to Collection** is available. Undo restores the third copy and its selection. Keeping Count at 3 and adding the **Selection** field **Index < 2** to **Instance on Points** shows the same two copies but preserves the selection of the hidden row.

The [probe](../Scripts/Parity/visibility.swift) reverses the stored node and link order and applies equal and opposite translations. It checks the two surviving IDs, scale, net displacement, endpoint pick, a rejected graph edit, undo and redo.

Before the fix, all 24 count reductions across the three cases left a stale copy selected. Afterward, all 24 passed at 1× and 2×, including filtered and rejected edits with a redo step available. Local editor-backed MCP and Python checks repeated the three cases on ordinary and reflected hosts. All 12 edits and 12 missing-node refusals passed.

### Deleting a copy while it is hidden

Select the third box and apply **Index < 2** as above. The two visible boxes have the same IDs before and after reducing **Places → Count** to 2. Only the reduction removes the third row. At that point the two visible IDs account for every point on the single spline, so the editor selects Boxes. Undo restores the hidden row's selection.

Alternatively, hide Boxes with its eye button, reduce Count or clear the graph, then choose **Show while working**. The selection stays in place while the host is hidden. Showing the host selects Boxes if the row was removed. If the row is still filtered, showing the host preserves the row selection.

Use the reduction and clear commands above. To show Boxes through MCP, use `scene_batch_set_visibility` with `{"objects":["Boxes"],"visible":true}`. In Python with `tools.run`, use `scene.tools.scene_batch_set_visibility(objects=["Boxes"], visible=True)`. Both automation calls also enable rendering for Boxes. The eye button affects only the viewport.

Before the fix, the [viewport probe](../Scripts/Parity/visibility.swift) retained a deleted row in all 16 filtered reductions and all 16 reveals after a hidden reduction. The same cases passed at 1× and 2× after the fix, along with 16 reveals after clearing the graph. The probe covers both depth orders, reflections, direct and transformed copies, rejected edits, undo and redo. Separate local editor-backed MCP and Python checks each passed four filtered reductions and eight reveals, with a missing target refused before every edit.

### Showing a collection after deleting a copy

Place Boxes in a collection named Display. Select the third box, hide Display with its eye button and reduce **Places → Count** to 2 or clear the graph. In a document without an explicit scene layout the selected row remains recorded while hidden. Choose **Show while working** on Display. The editor selects Boxes and enables **Move to Collection**. Undo restores the hidden state and the earlier selection. Redo selects Boxes again. The same rule applies when an ancestor collection hides Display.

For MCP, call `automation_run` with `request` set to the JSON string `{"version":1,"commands":[{"op":"collection.set","collectionID":"<Display UUID>","visible":true}]}`. In Python with `document.edit`, use `scene.collection_set(collection_id=display_id, visible=True)`. Use the same Count and Clear commands as above. The collection eye changes viewport visibility only.

Renaming Display, changing render inclusion or showing a sibling collection leaves selection alone. A row hidden by a keyed Count keeps its selection when the collection returns. In documents with an explicit scene layout, hiding the collection already drops the selection. Showing it again keeps that selection empty.

If a client restores the third row while a view layer hides Boxes, reduce Count to 2 or clear the graph using the same editor, MCP or Python commands above. In **Scene and layer settings**, turn **Visible in viewport** back on for the hidden ancestor and choose **Apply**. If a sibling was isolated, choose **Exit Local View** instead. Both reveals select Boxes when the row was deleted. A filtered row keeps its selection. Undo restores the hidden state and the selected row. Leaving local view while Boxes was already visible leaves its selection alone.

The layer reveal itself is a native step. The MCP and Python collection commands above change the collection's own visibility and cannot remove a view layer restriction.

The [probe](../Scripts/Parity/visibility.swift) found a stale selected row after all 32 collection reveals and redos before the fix. It also found eight cases where excluding the host from rendering cleared a client-restored row. All passed after the fix at 1× and 2×. Local editor-backed MCP and Python checks each repeated eight reveals with undo and redo and confirmed that a missing collection ID left the document, selection and history unchanged.

### A referenced object changes which copy becomes mesh

Let A, B and C denote the three copies on Boxes in their original order. On a second object, Reader, use **Object Info** to read Boxes as an instance. Add **Realize Instances** with **First Copy** 1, **Copies** 1 and **Levels** 2. Reader turns B into mesh. Select A on Reader.

In **Geometry Nodes** on Boxes, realize C alone with **First Copy** 2 and **Copies** 1. The MCP call is `geo_nodes_realize` with `{"object":"Boxes","start":2,"count":1}`. In Python with `tools.run`, use `scene.tools.geo_nodes_realize(object="Boxes", start=2, count=1)`.

Object Info places the mesh from C before the shared copies A and B. Reader still realizes the second row, which now holds A. The editor selects Reader as a whole. Undo restores the selection of A and redo selects Reader again. The [viewport probe](../Scripts/Parity/visibility.swift) verifies A's stable ID in the realized rows even though Reader's own graph is unchanged.

Before the correction all eight viewport cases retained the stale selection. All eight passed afterward, including reflection, both depth orders and both display scales. Separate editor-backed MCP and Python checks on ordinary and reflected hosts rejected an out-of-range index without changing selection or history, then realized C and verified undo and redo.

### Moving a hidden object or collection into view

Put Boxes in Display, inside Folder. Create a hidden collection called Other. In a document without an explicit scene layout, select the third copy on Boxes, then move Display or Folder into Other. Reduce Count to 2 or clear the graph as above. Use the row's context menu in the scene tree to bring Boxes back into view.

| Scene tree action | MCP command inside `automation_run` | Python with `document.edit` |
| --- | --- | --- |
| On Boxes choose **Move to Collection…** and pick Scene | `{"op":"object.collection","ids":["<Boxes UUID>"],"collectionID":"<Scene UUID>"}` | `scene.object_collection(ids=[boxes_id], collection_id=root_id)` |
| On Display or Folder choose **Move Collection Into → Scene** | `{"op":"collection.set","collectionID":"<moved collection UUID>","parentCollectionID":"<Scene UUID>"}` | `scene.collection_set(collection_id=branch_id, parent_collection_id=root_id)` |

For MCP, send the command in the `commands` array of a version 1 JSON request string. Scene is the root collection. After the move, Boxes is selected as a whole. Undo restores the hidden state and the original copy selection. Redo selects Boxes again. If the third row was only filtered, moving it back into view preserves its selection.

Before the fix, the [viewport probe](../Scripts/Parity/visibility.swift) found a stale copy in all 32 object moves and 32 collection moves after deletion, including redo. All 64 passed after the fix. Another 32 moves preserved a filtered row. The checks also covered moves between visible collections. Local editor-backed MCP and Python checks each passed 24 moves and 24 refusals for unknown destinations or collection cycles.
