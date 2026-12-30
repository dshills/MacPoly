# Geometry nodes · surface spacing and nesting depth

## Space the points of a scatter

Open a scatter graph and select **Distribute Points**. Enable **Poisson Disk**, set **Distance Min** in local metres and adjust **Darts**. Use the point spreadsheet to inspect the accepted positions and stable IDs. Larger distances leave more space. More darts can fill gaps, with diminishing returns as the surface fills.

The initial number of candidates is the dart count multiplied by the area-weighted mean density on selected faces, rounded to the nearest integer. Each candidate samples a triangle with probability proportional to its area and density. A candidate survives if it is at least the requested distance from every accepted point. All faces and islands in the distribution share this test, including nearby folded surfaces. Distances are Euclidean in the emitter's local space. Scaling the object later scales that spacing. Prototypes may still overlap.

Each seed replays an ordered stream. Increasing the number of darts keeps the accepted prefix and IDs if other inputs stay fixed. IDs use the original candidate ordinal, so rejecting a candidate does not renumber later candidates. Rejected darts consume the evaluation budget. An unrepresentably small spacing, excessive coordinates relative to spacing or an exhausted budget produces an error. A zero or absent distance preserves the pre-existing random sampling path. Enabling the toggle upgrades a legacy graph to version 2 with shared instances.

## Realize one level at a time

Add **Realize Instances** before the output. **Realize All** consumes all nesting levels in the selected range. Turn it off to set **Depth** from 0 to 16384. Zero keeps the current instances. One consumes one layer, so any geometry directly in that layer becomes mesh geometry while deeper prototypes remain shared. The instance spreadsheet shows the remaining depth of each placement.

For example, instance a cluster containing a box and three shared saplings twice. Depth one builds two boxes and keeps six saplings shared. A second depth-one node builds those six saplings. Depth two on the original cluster achieves the same full expansion. Existing mesh geometry flows through either operation.

A group set to **Every Copy** keeps each incoming copy’s depth. If the group itself creates instances, their levels add to the parent’s remaining depth. Copies at different depths can still share one evaluated mesh. For example, a cluster with two direct and four mirrored nested copies of a two-material cube pair produces 24 faces at depth one. The four mirrored pairs stay shared until the next level, bringing the total to 72 faces.

**Start** and **Count** independently select a contiguous range in the incoming flattened placement stream. **All remaining placements** includes every placement from Start onward. A count of zero affects none. The range acts on leaf placements, so it can split a cluster. Remaining levels are stored per prototype batch alongside the composed leaf transforms. The existing triangle and placement limits still apply.

When realizing in stages, each pass keeps the existing vertices first, even if they have no faces. It appends the newly selected copies in incoming order. A copy with only loose vertices contributes an empty face range and keeps its stable ID. The memory limit includes both the existing geometry and the selected copies.

### Choose individual copies

Open the field editor on **Realize Instances**. Pick **Every Nth Copy**, **Random Share**, **Above a Height**, or **Alternating Depth** from **Presets**. The first preset counts from index zero. Set Every to 4 to realize copies 0, 4, 8 and so on. Start and Count further narrow the selection without renumbering copies. Apply to save the field or remove it to return to range controls.

A boolean `selection` field chooses leaves. A numeric `depth` field overrides fixed depth with whole numbers from 0 through 16384. Combining both leaves unselected copies untouched. Fields read the incoming flattened leaf stream in prototype order, including any stored copy values. This differs from selecting entire parent clusters in Blender. Highly fragmented partial depths are bounded to avoid unbounded draw batches.

With fields attached, the node’s Instance spreadsheet previews all incoming copies. **index** shows the original placement order, **depth** the incoming nesting, **levels** the amount consumed, and **realized** whether the copy will become mesh. The table is sorted by stable ID. Inspect the output to see only the remaining shared copies.

## Editing and compatibility

- MCP tools `geo_nodes_create_forest` and `geo_nodes_edit_fields` take an optional `distanceMin` in local metres. Set it to zero to clear spacing.
- `geo_nodes_realize` accepts `depth` in addition to `start` and `count`. Omit `depth` to realize every level. Inspect `depth` on the `instance` domain with `geo_nodes_spreadsheet`.
- Search `geo_nodes_catalog` for `realize` and copy a preset from `fieldStarters`. Use `geo_nodes_edit_fields` with the realization node name or ID and `programJSON` to set selection and depth. Use `geo_nodes_spreadsheet` on that node with domain `instance` to check the result. For the Every Nth Copy preset, change socket `step` to adjust the interval. Projects with fields on Realize Instances require `realization-fields.v1` and reader 1.17.0.
- Positive spacing or an explicit realization depth requires `geometry-sockets.v1` and reader 1.12.0. Graphs using neither keep their previous reader requirements. The primitive grid's existing floating-point Depth dimension stays independent.

## Reproduce the independent checks

Build the current arm64 MacPoly libraries first. From the repository root, supply a fresh output directory and the matching Debug or Release products directory. Set `BLENDER` to a specific executable to override the default in Applications.

```sh
bash Scripts/Parity/geometry_sockets.sh .build/q13-sockets .build/parity/p12-c/Clean/Build/Products/Debug
```

The probe writes native and Blender point coordinates and realized face counts as JSON, then checks replay, seed response, bounds and every pairwise distance. Both emitters are 6 m squares with 1800 candidates at unit density (Blender Density Max 50/m²). Both returned 1800 points at zero spacing. At 0.35 m the observed results were

| Implementation | Seed 421 count | Closest pair (m) | Seed 422 count | Closest pair (m) |
| --- | ---: | ---: | ---: | ---: |
| MacPoly | 169 | 0.350368 | 173 | 0.351128 |
| Blender 5.3.0 `02f0899d78e3` | 166 | 0.350302 | 181 | 0.350114 |
| Blender 5.3.1 `6dba84d904e6` | 166 | 0.350302 | 181 | 0.350114 |

The implementations use different sampling streams. Counts and individual coordinates may differ. This check measures spacing and repeatability.

For depth, the probe keeps one base face and instances two clusters, each containing one direct cube and three nested cubes. The native and Blender probes independently construct the same nesting with different placement coordinates. All three builds produced these mesh face counts.

| Depth sequence | 0 | 1 | 2 | 3 | 1 then 0 | 1 then 1 | All |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Realized faces including base | 1 | 13 | 49 | 49 | 13 | 49 | 49 |

The focused Swift tests also compare the spatial index with a brute-force spacing check across adjacent surfaces and check stable IDs, transforms, partial ranges, undo and redo, package reopening and MCP edits.

### Measure field selection

Run the selection probe with optimized PolyCore and PolyEvaluation products. When libPolyGeometry.a lives in another directory, pass its location as the third argument. The script starts a background Blender process with an isolated profile.

```sh
bash Scripts/Parity/realize_fields.sh .build/selection-run .build/DD/Build/Products/Release
```

The probe spaces 256 unit cubes two metres apart on a line. It checks all 64 realized centers, all 192 remaining copy positions, 384 mesh faces and 512 vertices. Before fields, realizing every fourth placement took 64 single-copy range nodes, advancing by three after each removal. One field now selects the same positions in one operation.

| Workflow | Run 1 | Run 2 | Run 3 | Median |
| --- | ---: | ---: | ---: | ---: |
| MacPoly, 64 ranges | 6.087 ms | 6.006 ms | 5.976 ms | 6.006 ms |
| MacPoly, one field | 1.420 ms | 1.432 ms | 1.439 ms | 1.432 ms |
| Blender 5.3.0, one field | 0.398 ms | 0.409 ms | 0.402 ms | 0.402 ms |

Each run used one warm-up followed by 11 timed evaluations. Both MacPoly workflows used the same Swift `-O` libraries. MacPoly timed graph evaluation and Blender timed a dependency graph update after a data tag, using one thread. Timings exclude setup, verification, display and rendering. The 4.19× gain measures the change in workflow. Blender remained 3.56× faster on this case. The comparison covers a single nesting level.

## Grow or turn copies from a fixed point

1. Add **Scale Instances** after **Instance on Points**. Keep **Local Space** on.
2. In **Fields → Presets**, choose **Stepped Heights** and apply it. Adjust **Steps** and **Growth per Step**. The base starts at (0, −0.5, 0), the foot of a unit cube. Set the Y value to the bottom of your own shape. A column can now grow while its footprint and base stay fixed.
3. To tilt the columns around a hinge, add **Rotate Instances** and choose **Fan at the Base**. Set **Degrees per Copy** and **Hinge**. For a common pivot in the host object's coordinates, turn **Local Space** off.

The scale field output `axes` is a three-component factor. A scalar `scale` field multiplies all three components when both are present. Either output replaces the manual Scale setting. A zero factor is rejected on selected copies. The `pivot` vector field overrides the manual point. Unselected copies, IDs, colors, sharing and nesting remain intact. Instance transforms act on the existing flattened copy stream.

A legacy Rotate Instances node with Local Space off and no pivot keeps turning each copy in place until a pivot is set. **Use Object Origin as Pivot** explicitly sets a zero point on such a node. Projects using the new controls declare `instance-axes.v1`. The Alternating Depth preset now switches between two independently editable integer depths. Existing saved programs are unchanged.

Search `geo_nodes_catalog` for `pivot` and pass a returned starter's `programJSON` to `geo_nodes_edit_fields`. Edit `rise`, `steps` and `pivot` on Stepped Heights, or `angle` and `pivot` on Fan at the Base.

### Compare the stepped heights workflow

Run `bash Scripts/Parity/instance_axes.sh .build/axes-run .build/DD/Build/Products/Release` with optimized products. Provide an optional third directory for the native geometry library if it is stored separately.

The matched probe places 1,024 shared unit cubes on a line. The height starts at 1 and increases by 0.5 for each of eight steps. Each cycle begins again at 1. Every iteration verifies the copy count, spacing, center height, vertical scale and constant transverse scale. MacPoly also checks stable ID uniqueness. Before the new sockets, this took seven masked scales and one corrective translation.

| Graph | Median ms |
| --- | ---: |
| MacPoly before, eight operations | 1.595 |
| MacPoly after, one Scale Instances field program | 0.473 |
| Blender 5.3.0, one Scale Instances node with fields | 0.461 |

The comparison used optimized Swift builds before and after, alternating order for four runs. Values are medians of the four run medians, with one warm-up and eleven measured evaluations per run. The supplied script can run both workflows in a single new build. Timing covers graph evaluation in MacPoly and a single-threaded dependency graph update after a data tag in Blender. Scene construction, checks and rendering are outside the interval. The measured 3.37× gain is specific to this graph.

## Alternate local and object space

On **Translate Instances**, **Rotate Instances** or **Scale Instances**, choose **Alternate Local Space** from the field presets. Set **Local Every** to 2 to use each copy’s own axes for copies 0, 2, 4 and so on. The other copies follow the object’s axes. A higher interval picks fewer local copies. Try moving a row of tilted copies up by one meter to see the two directions. The length of a local move follows the copy’s scale.

The boolean `local` output overrides the Local Space switch. It works with the existing selection, vector and pivot fields. Local rotation and scale use the copy’s pivot. Object-space rows use the host pivot, defaulting to the host origin. The older in-place rotation behavior only applies when both the pivot and space field are absent. The index counts flattened placements across all incoming sets, including unselected rows. Remove the field to restore the stored switch. Only graphs with the new output need the `instance-space.v1` reader feature.

Search `geo_nodes_catalog` for `translate`, `rotate` or `scale` to get the preset’s `programJSON`. With `geo_nodes_edit_fields` set socket `step` to change the interval.

### Compare mixed translations

Run `bash Scripts/Parity/instance_space.sh <new-directory> <release-products>`. The graph tilts 1,024 shared cubes by 30 degrees, doubles their height and moves them 0.625 m along alternating local and object axes. Both probes check the height axis and center coordinates to 0.001 after each evaluation. The old workflow needs two complementary selection masks on two Translate Instances nodes. The new one uses one space field. Neither graph realizes the copies.

| Workflow | Median evaluation |
|---|---:|
| MacPoly with two masks | 0.743 ms |
| MacPoly with a space field | 0.547 ms |
| Blender 5.3.0 with a space field | 0.523 ms |

These are medians over six interleaved blocks of eleven timed evaluations each, after one warm-up per block, alternating MacPoly run order. The comparison used optimized Swift libraries before and after the change. The script reruns both graph variants on the supplied build. Blender used one thread and a dependency graph update. MacPoly timed the graph evaluator. Both exclude placement checks, display and drawing.

## Rotate and stretch copies on the source points

Choose **Instance on Points** and open its field presets. Use **Twisting Blades** on a line of cubes running along X. Adjust **Degrees per Point** to control the twist and **Scale XYZ** to shape each blade. With **Swaying Reeds**, a seed controls the lean and height. Change **Width** to vary both horizontal dimensions together. Both use the prototype origin as the center. Place the origin at the foot of a reed to keep its base on the surface.

The `rotation` vector supplies local XYZ Euler angles in degrees after the point’s existing orientation. The `axes` vector multiplies the existing uniform scale, including the seed range and `scale` field. Keep all resulting scale magnitudes at least 0.000001. A negative component reflects that axis. The fields read original point indices before selection. A nested prototype receives the transform as a whole. Applying a later field on its flattened leaves can give a different result.

Search `geo_nodes_catalog` for `instance on points` and use a preset’s `programJSON` with `geo_nodes_edit_fields`. For Twisting Blades the sockets are `angle` and `axes`. Inspect the Point spreadsheet for `field.rotation` and `field.axes`. Only graphs using these new point outputs request `point-transforms.v1`. Existing scalar-only graphs retain their reader requirements.

### Compare point transforms

Run `bash Scripts/Parity/point_transforms.sh <new-directory> <release-products>`. The graph places 1,024 cubes on a 2,046 m line, turning 15 degrees farther per point around X with local scale (0.35, 2, 0.6). The tests check every world matrix element against the analytical result in each application’s coordinate system, accounting for the change of up axis. They use an absolute tolerance of 0.0002. At the far end of the line one 32-bit position increment exceeds 0.0001 m.

| Workflow | Median evaluation | Largest matrix component error |
|---|---:|---:|
| MacPoly with separate local rotation and scale | 0.454 ms | 0.0000292 |
| MacPoly with both fields on Instance on Points | 0.343 ms | 0.0000292 |
| Blender 5.3.0 with both inputs on Instance on Points | 0.397 ms | 0.0001221 |

Six interleaved blocks each measured eleven updates after one warm-up. MacPoly order alternated. The local run linked the optimized geometry evaluator before and after the change. The script repeats both workflows on the supplied build. Timings cover the MacPoly graph evaluator and Blender’s single-threaded dependency graph update. They exclude rendering and matrix verification.

## Keep source corners or match Blender spacing

Choose **Space By** on **Curve to Points** or **Resample Curve**. The new modes measure a polyline through the evaluated vertices at display resolution.

- **Evaluated** keeps those vertices. Use this for fence posts at bends or to retain the exact corners of a polyline. On a Bézier or NURBS path the curve resolution affects the number of vertices. A closed loop uses its first vertex only once.
- **Blender Length** fits one point plus the number of complete intervals along each spline, using local meters. A 5.8 m open line at 1 m gives six points spaced 1.16 m apart. A 10 m closed loop at 1 m gives eleven points. On open splines a single sample sits at the start.
- The original **Count** and **Length** still use MacPoly’s existing spacing. For the closest fit to a requested interval choose Length.

**Curve to Points** bisects the directions of adjoining polyline edges in **Evaluated** and **Blender Length**. The two edges have equal weight even if one is much longer. Blender Length blends these tangents linearly between vertices and normalizes the result. With **Keep Upright** off and **Follow Point Direction** enabled on **Instance on Points**, local X follows this direction. Keep Upright projects the heading onto the ground. Count and Length retain their original orientations.

**Resample Curve** interpolates tilt and thickness onto a new polyline. To place copies on its vertices, follow it with **Curve to Points → Evaluated**. A resampled polyline needs at least two points, or three for a loop. If the length is too large, lower it or use Curve to Points directly. The existing limits apply, including 4,096 points per resampled spline. Extremely short or coincident segments at single precision can require a lower resolution.

The serialized values of the `mode` parameter are `evaluated` and `blenderLength`. Saving either requires `curve-sampling.v1` and reader 1.17.0. Earlier graphs retain their existing reader requirements.

### Compare curve sampling

Run `BASELINE_PRODUCTS=<prior-products> bash Scripts/Parity/curve_spacing.sh <new-directory> <current-products>` on Apple silicon. Omitting BASELINE_PRODUCTS replays prior settings in the current build. Blender 5.3.0 Geometry Nodes evaluates six poly splines including a 3D climb, two loops and a 1,024-point zigzag. Each runs directly and through Resample Curve in both modes.

- By default the earlier workflow uses nearest-fit Length or Count set to the number of original vertices. After resampling it gives Curve to Points the intended count. Four of 24 earlier position results matched. All 24 now match across 4,256 placements, within 0.000001 m on small splines and 0.0001 m on the zigzag extending beyond 1 km.
- Set `COMPARE_SAME_MODES=1` with `BASELINE_PRODUCTS` to compare Evaluated and Blender Length on both revisions. With Debug products from `a5f3fd29b` and the polyline tangent fix, forward directions improved from 4/24 to 24/24 matches at those same numeric tolerances on unit vectors. Peak angular error fell from 26.5651° to 0.00232° on the full set. Positions were identical between revisions. The probe compares MacPoly’s local X and Blender’s local Z after applying point rotation to the instances.

These checks exclude roll around the tangent, custom attributes, Blender's optional Keep Last Segment and differences in spline tessellation. A collapsed segment can still fail validation. A reversal has no unique bisector. The evaluator retains the existing frame direction when available and rejects paths without a usable frame.

Earlier position-only timing used the original five planar paths. Direct placement at 1,024 evaluated vertices took 0.381 ms versus 0.888 ms with Count and 0.224 ms in Blender. The Blender and MacPoly evaluations place shared cubes. Eleven updates follow one warm-up. Medians exclude graph construction, verification and drawing. The local Swift test used the existing Release libraries and optimized updated curve units, and the Blender test measured a single-threaded dependency update.

## Object Info and meshes without faces

In Geometry Nodes, add **From the Scene → Object Info** and choose a mesh. Isolated vertices remain available to downstream nodes, including when **Shared Copy** is on and followed by **Realize Instances**. A mesh without vertices contributes nothing. An object with no geometry still gives an error. **Collection Info** uses the same import path. Realization counts the memory of every selected copy, including copies with zero faces. The direct mesh path now checks the same triangle and 1 GiB estimated memory limits before transforming the mesh.

Choose the coordinate space explicitly when comparing applications. MacPoly defaults to **Where It Is in the Scene** (`relative`) and Blender defaults to **Original** (`original`). For a source vertex `p`, host world matrix `H`, source world matrix `S` and output vertex `q` in host space, the checks are independent of the implementation of the inverse matrix.

| Space | Expected world position |
| --- | --- |
| Where It Is in the Scene | `H × q = S × p` |
| Its Own Space | `H × q = H × p` |

Run `bash Scripts/Parity/object_info.sh <fresh-output-directory> <MacPoly-build-products>` on Apple silicon. Optionally set `BASELINE_PRODUCTS` to earlier libraries. The probe uses the same four positions as a tetrahedron and as a mesh of isolated vertices. It checks direct geometry and an instance followed by realization, both spaces, and three rotated and translated configurations with unequal scales, including a mirrored source and a mirrored host.

Against Blender 5.3.0 build `02f0899d78e3`, the Debug evaluator at `487acd8f4` matched 12 of 24 cases. All 12 isolated-vertex cases lost their vertices. After the fix all 24 cases matched, with 96 output vertices and a maximum host-local difference of 0.000001438 model units. The maximum world error was 0.000000160 for MacPoly and 0.000001383 for Blender. The tolerance was 0.00001. The comparison checks vertex order, positions and counts. Shading, separate transform outputs and nested instance behavior remain open.

### Transferring attributes to isolated vertices

When a face, corner or edge field is read on vertices, only connected elements contribute. Isolated vertices get zero, false, the zero vector or transparent black. A wire edge contributes to its endpoints but has no incident face or corner. These rules apply to constant fields and individually stored rows alike.

The [join and realization regression](../Tests/PolyEvaluationTests/GeometryStoredValueTests.swift) uses two triangles, each with a fourth vertex off the triangle. One branch stores a constant face tint and the other a vertex tint. Joining the branches directly or realizing them as instances must leave the isolated vertex on the face branch transparent. The vertex branch keeps its tint on all four vertices. The [field tests](../Tests/PolyEvaluationTests/GeometryFieldTests.swift) also cover wires, meshes without any faces and fully connected cubes.

### Mirrored Object Info winding

The same command writes `after-volumes.json` and, if a baseline is supplied, `before-volumes.json`. It checks all 24 distinct cases, including the vertex, edge, face and corner counts. For the 12 solids it also reads the actual face loops in each tool. Cyclic shifts of a triangle preserve its winding. Reversing just some faces fails the check.

The authored tetrahedron has signed volume +1. Preserving its corner order predicts a world volume of `det(S) × 1` in Relative space or `det(H) × 1` in Original space. The probe sums signed tetrahedral volumes around the output centroid. Both tools must preserve the authored winding and match the prediction within 0.00001 cubic model units. The optional baseline may reverse every face under reflection so the report can measure earlier differences.

Blender 5.3.0 and the MacPoly Debug evaluator agreed on winding for **12 of 12 solids** after the fix, up from **8 of 12**. All four differences involved a Relative reflection, with both direct geometry and realized instances. All 96 positions still passed. The largest absolute volume error was below 0.000000635 in Blender and 0.000000086 in MacPoly.

| Relative case | Authored world volume | Blender | MacPoly before | MacPoly after |
| --- | ---: | ---: | ---: | ---: |
| Mirrored source | −2.250 | −2.250 | +2.250 | −2.250 |
| Mirrored host | +2.625 | +2.625 | −2.625 | +2.625 |

**Object Info** keeps the original face loops when moving the source into host space. Under reflection, the geometric normal follows the cross product of the transformed edges. MacPoly transforms custom split normals by the inverse transpose, normalizes them and changes their sign with the winding correction. Independent CPU tests check a tilted custom normal, UV seams, corner colors, material slots and persistent IDs. Two reflected Object Info steps cancel. Ordinary transforms and Collection Info retain their previous winding behavior.

A shared copy keeps its prototype and defers this correction until realization. The Metal viewport still adjusts front-face culling for negative placement determinants. A retained copy and a realized mesh can therefore expose different faces with culling enabled. This comparison covers evaluated geometry. It does not verify viewport shading or Blender custom normals.

A separate M1 Pro check with Blender 5.3.0 at `b1167747b` compared a retained instance with its explicitly realized mesh. In each mirrored case, world signed volume stayed the same. After transforming Blender’s polygon normals into world space by the inverse transpose, four of four normals pointed outward for the retained instance and zero of four for the realized mesh. This measurement did not test culling.

### Reopen a mirrored mesh on all three routes

With the arm64 Debug app and CLI built, run `python3 Scripts/Parity/object_info_surfaces.py --out <fresh-directory> --derived-data <DerivedData>`. The disposable source contains a tetrahedron named **Mirror** and the default **Cube** as the host.

| Route | Edit on Cube |
| --- | --- |
| Native editor controller | **Geometry Nodes → From the Scene → Object Info**. Choose **Mirror** and **Where It Is in the Scene**. Connect directly to **Group Output** with **Shared Copy** off. With it on, insert **Realize Instances**. |
| MCP | `geo_nodes_edit_graph` with `objectInfo`, `object: "Mirror"`, `space: "relative"` and `asInstance` false or true. Add `realizeInstances` for the shared case. |
| Python | `scene.tools.geo_nodes_edit_graph(object="Cube", steps=steps)` with the same settings and links. |

Each route saves both graphs. The probe reopens all six projects, checks the source and settings, then measures the evaluated host. The tetrahedron has base area 1 and height 3. Scaling it by (−1.5, 0.75, 2) predicts signed volume **−2.25**. The check also requires the four translated vertices, six edges, four oriented triangles and twelve corners. It exercises one native undo per graph, MCP undo and redo, and refusal of a Realize Instances node wired to itself on all three routes. The native check calls the editor controller directly. It does not exercise pointer interaction or rendering.

The Debug run at `1175313ca` measured **−2.25 in all six reopened projects**. Both undo checks passed and all three routes refused the cycle. The output directory contains the saved projects, raw geometry in `captures.json` and the measurements in `report.json`.

### Picking and shading reflected copies

Run `PolyMetalTests.PlacementMetalTests/testObjectInfoMirrorsPickTheSameFacesBeforeAndAfterRealization` on a Metal Mac. It hides the original tetrahedron, reads a relative shared copy on a host and repeats with **Realize Instances**. It tests an ordinary transform, a reflected source, a reflected host and a double reflection. Each case aims at each face from outside and inside, for 64 geometric rays and 64 offscreen visibility checks.

The geometric picker hit all 64 expected faces. World hit positions and distances from the near plane were within 0.00001 scene units of the analytic values. The normal followed the outward direction for every retained copy. Realization reversed it only when the source and host had opposite determinant signs. Blender 5.3.0 on the M1 Pro also hit all 48 rays for the first three transforms. Its largest measured depth error was 0.00000178 scene units. Those ray queries include back faces.

For the offscreen Metal ID pass, an exterior camera 0.4 units from the face clips at 0.41 so a triangle behind it cannot supply the same object ID. The test queries the visible ID directly. The front side was selectable and the culled side was empty in all 64 views. This checks single-sided geometry and the pick buffer.

The same test also draws each view through the scene-lit viewport with a transparent background and no ambient light. The expected colors come from the transformed vertices. A red directional light shines onto the outward side, a blue light onto the inward side and four green lights shine along the plane in both directions of two perpendicular axes. A tilted normal can therefore collect green even when it points toward the correct side.

The test reads the central 4 × 4 pixels of each 128 × 128 linear RGBA16Float frame before display conversion. A visible face must be opaque, the expected channel must exceed 0.1, and both other channels must stay below 0.001 in magnitude. A culled face must leave all four components zero.

All **1,024 pixels** passed on the M4 Pro. Retained copies show the outward side for all four source and host transform pairs. Two realized pairs also show the outward side, and the two with a single reflection show the inward side. Across four faces per pair and sixteen pixels per face, that gives 384 red pixels, 128 blue and 512 transparent. Independent ray–triangle intersections confirmed that each sample reached only the intended triangle between the clip planes.

### Rotated copies under unequal scales

Run `PolyMetalTests.PlacementMetalTests/testRotatedObjectInfoMirrorsMatchAnalyticNormalsAndDiffuseLight` to repeat the four reflection cases with different rotations, translations and unequal scales on both objects. The relative transform contains shear. The host transform should cancel when the copy returns to world space.

The test calculates world vertices directly from the source rotation and scale. It checks each outward face normal two ways, by crossing transformed edges and by dividing the local normal by the signed scales before rotating and normalizing. Multiplying by the scales instead moves the slanted face’s unit normal by more than 0.3, well outside the pick tolerance of 0.00001.

The red and blue lights now strike at a cosine of 3/5. An index of refraction of 1 removes specular reflection. With intensity 3 and diffuse reflectance 0.5, the expected linear channel value is **3 × 0.5 × (3/5) / π ≈ 0.28648**. The test allows an absolute error of 0.001 and keeps the grazing green lights and transparent background checks.

On the M4 Pro, all 64 additional geometric picks and 64 Metal ID checks passed. All 384 red and 128 blue samples met the brightness prediction, and all 512 culled samples stayed transparent. Independent ray–triangle intersections placed every sample on the intended face within the clip planes.

These checks cover flat faces and the offscreen viewport draw path. Pointer interaction, display presentation and agreement with Blender’s rendered colors remain unverified.

## Reusing the same copies on two branches

A shelf assembly can use one pair of unit boxes twice. In the Geometry Nodes editor, place the boxes at X = 0 and 3 with **Curve Line → Curve to Points → Instance on Points**. Set Count to 2 and turn off Follow Point Direction. Store **Index** as `Slot` on copies. Send that pair to two **Transform** nodes with X translations of −6 and +6. On their outputs use **Store Value** on copies to set `Side` to 2 and 5 respectively. Connect both to **Join Geometry**.

Use another two points at X = 0 and 24. Add **Store Value on Points** with **Index** as `Bank`, then instance the joined assembly on these points. **Realize Instances** can flatten it at once or in two passes, first with Depth 1 and then with Realize All. Swapping the Join sockets changes copy order. The values should stay on their own boxes.

When two inputs share a placement ID, the A copy keeps it and the B copy receives a distinct ID derived from the join node. Other IDs stay unchanged. In existing graphs that reuse placements, a selection or random field based on the old shared ID may change on the B branch. Previously one branch could inherit the other branch’s values or lose stored data during partial realization.

For MCP use `geo_nodes_edit_graph` and `geo_nodes_edit_fields`. For scripting use `scene.tools.geo_nodes_edit_graph` and `scene.tools.geo_nodes_edit_fields`. The [probe](../Scripts/Parity/geometry_shelves.py) contains the exact steps and index fields. After building the Debug app and CLI, choose a new output directory and run

```sh
SDKROOT="$(xcrun --sdk macosx --show-sdk-path)" python3 -B Scripts/Parity/geometry_shelves.py --out .build/parity/shelves
```

The editor controller applies each serialized MCP graph to a fresh document and checks undo. The probe reopens editor, MCP and Python projects and rejects an empty attribute name through both automation routes. The controller check does not exercise pointer interaction.

For each socket order and realization mode, the [Blender graph](../Scripts/Parity/geometry_shelves_blender.py) and MacPoly must satisfy the same independent calculation. Each box center is at `24 × Bank + translation + 3 × Slot` on X. All eight corners are half a unit from the center on each axis. The expected output has 64 distinct corners, 96 edges and 48 faces. Each corner carries its box’s tags. The CPU test also realizes just copies 1 and 2, verifies the other six remain shared and checks the final result after a second pass.

### A 4,096-panel solar field

The [production instance test](../Tests/PolyEvaluationTests/GeometryStoredValueTests.swift) places 32 panels on each of two wings and repeats the pair across 64 racks. One wing reflects X. Both tilt 30° about X. The two **Curve to Points** nodes have **Keep Upright** off and the two **Instance on Points** nodes have **Follow Point Direction** off, so the second line supplies positions without turning the whole rack.

Panel centers are `(Side × (2 + 4 × Slot), 1, 3 × Rack)`. Undoing the tilt must put the eight corners at every combination of ±1, ±1/16 and ±1/2 relative to the center. Only the positive wing stores `Gain` = 0.875. The reflected wing must read zero. The CPU test checks one shared prototype, the signed placement matrices, unique stable IDs and four values per copy. It checks each source ID, six-face range and all vertex values after realization. Selecting Z > 72 realizes 2,496 panels while preserving 1,600 shared copies. A second pass and a separate single-pass graph each produce 32,768 vertices, 49,152 edges and 24,576 faces.

Run the following from the repository root for a fresh [Blender comparison](../Scripts/Parity/production_instances_blender.py). The ordinary test runs independently without Blender or output files.

```sh
set -e
mkdir -p .build
run=$(mktemp -d "$PWD/.build/solar.XXXXXX")
MACPOLY_PRODUCTION_INSTANCES="$run/field.json" Scripts/focused_cpu.sh --narrow --jobs 2 \
  PolyEvaluationTests.GeometryStoredValueTests/testProductionSolarFieldPreservesNestedCopiesAndAttributes
mkdir "$run/config" "$run/scripts"
BLENDER_USER_CONFIG="$run/config" BLENDER_USER_SCRIPTS="$run/scripts" \
  "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" --background --factory-startup --disable-autoexec \
  --threads 2 --python-exit-code 1 --python Scripts/Parity/production_instances_blender.py -- "$run/field.json"
```

On MacPoly `0163cc0dc` with the new test and Blender 5.3.0 `02f0899d78e3`, the direct, subset and staged outputs matched on 85,504 vertices and all 342,016 stored values. Against the analytic coordinates, maximum absolute error per axis was 7.772 × 10⁻⁹ model units for MacPoly and 1.214 × 10⁻⁶ for Blender. The maximum difference between the two was 1.222 × 10⁻⁶, within the 10⁻⁵ tolerance. The comparison ignores vertex order. Stable IDs and remaining shared placements are MacPoly-only checks. Rendered appearance remains untested.

### W05 with 100,000 shared panels

The opt-in CPU check scales the same field to 200 racks with 250 panels per wing. It checks all 100,000 unique placement IDs, one shared prototype, nesting depth two, four stored values and every transform, including 50,000 reflections. The first evaluation must produce no mesh vertices. The second uses a 192-triangle budget and realizes only the 16 zero-based placements from 49,993 through 50,008. This crosses the join from the last seven west panels to the first nine east panels.

```sh
MACPOLY_W05_100K=1 Scripts/focused_cpu.sh --narrow --jobs 2 \
  PolyEvaluationTests.GeometryStoredValueTests/testW05HundredThousandSharedPanelsWithBoundedRealization
```

On `81cc3eb85` with the additional test, the 99,984 remaining placements kept their IDs, transforms, shared prototype and values. The 16 realized panels had 128 vertices, 192 edges and 96 faces. The largest local coordinate error was 7.22 × 10⁻⁹ model units. The placement arrays held 11,200,000 bytes of records. A standalone Debug XCTest repeat took 2.197 seconds with a maximum resident set size of 122,716,160 bytes reported by `/usr/bin/time -l`. Timing and memory are observations only. This check covers shared geometry and a bounded subset. Full realization, a Blender comparison at this size and rendering remain untested.

### W05 at the million-placement limit

The opt-in CPU test uses 1,000 racks with 500 panels per wing. It also checks that an extra rack triggers the production placement limit before the nested copies expand. The test leaves the evaluator budgets unchanged.

```sh
MACPOLY_W05_1M=1 Scripts/focused_cpu.sh --narrow --jobs 2 \
  PolyEvaluationTests.GeometryStoredValueTests/testW05MillionSharedPanelsWithBoundedRealization
```

On `1853cfe64` with the additional test, all 1,000,000 placements shared one prototype at depth two. All IDs were unique. The checks covered every matrix, including 500,000 reflections, and the Rack, Slot, Side and Gain values. Under a 192-triangle budget, realizing indices 499,993 through 500,008 produced 16 panels with 128 vertices, 192 edges and 96 faces. Their signed volume was 4 within 10⁻⁶. The largest local coordinate error was 7.22 × 10⁻⁹ model units. The other 999,984 placements kept their IDs, transforms and values.

The standalone Debug test took 20.912 seconds, including the refusal, both evaluations and all comparisons. Its peak resident set was 727,449,600 bytes (macOS `wait4`). Placement records alone held 112,000,000 bytes. This check covers the stored values and a bounded realization. The [Release terrain measurements](PARITY.md#w05-local-measurements) use a separate scene and workload. Full realization, export, GPU rendering and a Blender comparison of the million-panel field remain untested.

### W05 selection and Metal placement residency

`PlacementMetalTests/testPlacementSelectionChangesAndReturns` evaluates two nested **Instance on Points** nodes. Each row holds 1,000 reflected cubes. An orthographic camera maps each center to the center of its own pixel. The default run uses 10,000 copies. Run both larger sizes on a Metal Mac with the following commands.

```sh
xcodebuild build-for-testing -project MacPoly.xcodeproj -scheme MacPoly-Focused-MetalTests \
  -configuration Debug -destination platform=macOS,arch=arm64 -derivedDataPath .build/DerivedData -jobs 2
MACPOLY_W05_SELECTION=1 xcrun xctest \
  -XCTest PolyMetalTests.PlacementMetalTests/testPlacementSelectionChangesAndReturns \
  .build/DerivedData/Build/Products/Debug/PolyMetalTests.xctest
```

The first and last cubes are A and B. C and D straddle the middle row boundary. Starting with no selection, the test selects A, B, A, C, D, B, B and clears the selection. Each pick supplies the stable ID for the next evaluation. The test checks all pick IDs and CPU selection flags, the selected matrix and index, rejection of stale pick results and reuse of the prototype. It requires a single placement upload across all nine states.

Geometry Nodes now provides the selected copy’s index during packet assembly. Metal uses its pick ID for each draw so a change of selection leaves the placement buffer intact. This also works when positive and negative determinants draw in separate groups. Host selection still applies to the whole batch. Manual batches, particles and ambiguous selections keep the per-copy selection bits. Camera movement preserves the page. Changes to prototype geometry, local transforms, colors, stable IDs or the starting pick ID invalidate it.

Two smaller Metal tests check the visible highlight with the first upload already selected, then change the selection, select the entire host, clear it and move the camera. They also cover hidden objects, an earlier object shifting the pick range and edits to the prototype, transform and tint.

| Copies | Uploaded before | Uploaded now | Peak cached before | Peak cached now |
| ---: | ---: | ---: | ---: | ---: |
| 100,000 | 40 MB | 8 MB | 40 MB | 8 MB |
| 1,000,000 | 560 MB | 80 MB | 240 MB | 80 MB |

The M4 Pro ran the baseline on `2367dad5f` with the original test and the revised version on `09198f59c` with the page reuse change. Totals include the initial page and count bytes written to shared Metal buffers. MB means 1,000,000 bytes. The original cache fit three 80 MB pages under its 256 MiB limit. Returning to B after D and clearing the selection each cost another 80 MB. Neither action now uploads a page. Mesh evaluations, display triangulations and additional mesh uploads stayed at zero after the initial packet.

The following wall-clock medians exclude the initial load. A pick includes waiting for the Metal ID pass and reading back its pixels. Both runs used Debug builds and include no interactive presentation or Blender comparison.

| Copies | Run | Packet | New page | Cached page | Offscreen pick |
| ---: | --- | ---: | ---: | ---: | ---: |
| 100,000 | Before | 10.23 ms | 27.56 ms | 7.5 µs | 4.52 ms |
| 100,000 | Now | 10.45 ms | — | 12.5 µs | 4.71 ms |
| 1,000,000 | Before | 103.21 ms | 301.24 ms | 14 µs | 25.67 ms |
| 1,000,000 | Now | 187.10 ms | — | 14 µs | 38.56 ms |

The two large cases together took 8.437 seconds before and 7.713 seconds now. Peak process RSS was 920,289,280 and 408,010,752 bytes respectively. Packet assembly still visits each placement. In the revised million-copy run, packet time ranged from 98 to 353 ms and pick time from 11 to 186 ms. These are single-run observations. The test imposes no timing threshold.

### When only one branch stores a name

A named number stored on either instance input of **Join Geometry** belongs to every joined copy. A copy without an authored number gets zero. This also applies when only the untagged branch is realized. If neither branch has the name, an outer point can still supply it.

In the shelves example, skip **Slots** and put **Store Value** on the left copies only. Set `Left` to 2. On the outer points use **Store Value on Points** to set `Left` to 99.5 and `Right` to 44.5. Repeat with a second **Store Value** on the right copies setting `Right` to 5. The [same probe](../Scripts/Parity/geometry_shelves.py) uses `geo_nodes_edit_graph` and `geo_nodes_edit_fields` through MCP, or `scene.tools.geo_nodes_edit_graph` and `scene.tools.geo_nodes_edit_fields` through Python.

| Inner names | Left boxes after realization (Left, Right) | Right boxes after realization (Left, Right) |
| --- | --- | --- |
| Left only | (2, 44.5) | (0, 44.5) |
| Left and Right on separate inputs | (2, 0) | (0, 5) |

These eight additional graphs cover both socket orders, full realization and two passes by depth. Before the fix, blank cells on the missing branch could inherit 99.5 or 44.5 from the outer points. The [CPU regression](../Tests/PolyEvaluationTests/GeometryStoredValueTests.swift) also inspects the four joined spreadsheet rows and realizes just the two right copies. Their 16 vertices must carry `Left` as zero while both left copies stay shared.

For a color example, store `Tint` only on the left copies. In **Store Value** use a constant color field with RGBA (0.25, 0.5, 0.75, 0.625). On the outer points set `Tint` to opaque white. The same MCP and Python calls above set both color fields through `geo_nodes_edit_fields`.

The shelf probe adds four color graphs for both socket orders and both realization modes. It checks position, `Bank` and all four channels at each vertex through the editor controller, MCP, Python and Blender. Each graph must keep the authored color on 32 left vertices and give the 32 right vertices transparent black, RGBA (0, 0, 0, 0). The CPU test also realizes just the right copies. Missing rows in a named instance color use transparent black. A missing layer when joining two meshes still uses opaque black.

### Rejoining copies after partial realization

When two branches share a row of instances, each contributes only the values of its remaining copies to **Join Geometry**. A copy already realized on the left keeps its values on the mesh. Its former instance ID can still belong to a live copy on the right.

The [CPU regression](../Tests/PolyEvaluationTests/GeometryStoredValueTests.swift) splits three boxes into two rows. It realizes the middle box on the left and moves the other two up one unit with **Translate Instances**. After joining in either socket order, five copies remain. The middle box on the right must keep its own side number and transparent black tint. A final **Realize Instances** checks all 48 corner positions, slot indices, side numbers and colors.

The same rule applies when **Delete Geometry** removes a copy and **Every Face** adds new copies before the branches meet. In the second regression, the left row has slot numbers 0, 1 and 2. Delete slot 1 and place untagged boxes on one or two grid faces. Rejoining the untagged sibling row must leave slot 2 on its eight original corners and zero everywhere else. The test covers both socket orders with 72 and 80 vertices. Matching row and copy counts alone cannot identify which copy was removed.

### Placing a box on a tagged face

**Every Face** can place a box on a grid while existing copies pass through. When a face and the existing copies store the same name, the boxes keep the more precise type. Missing values from an earlier **Join Geometry** still count as zero.

The [mapped-value regression](../Tests/PolyEvaluationTests/GeometryStoredValueTests.swift) places a box with a face value of 5.625 between two pairs of boxes. The left pair stores indices 0 and 1 and a tint. The right pair is either tagged separately or left blank. Copy this assembly onto two points with conflicting values of 99.5 and opaque white, then realize it in stages. In either join order, all 16 vertices of the two center boxes keep 5.625. The 32 vertices of the blank right pairs keep zero and transparent black. Tagging the right pairs preserves their own indices and tint.

### Joining whole numbers and fractions

When two inputs store the same scalar name, **Join Geometry** and **Realize Instances** now preserve fractions in either socket order. A number takes precedence over a whole number, and either takes precedence over a yes/no value. Yes becomes 1 and no becomes 0. On meshes the output domain is chosen separately, in order of priority from face corners to vertices, edges and faces. A realized instance contributes a vertex value.

In the shelf assembly, use **Store Value** on copies after each **Transform**. Call both values `Level`. Give the left store an **Index** field and the right store a constant 5.25. Keep `Bank` on the outer points. Swap the **Join Geometry** inputs and repeat with both realization modes. Previously the integer input on A rounded 5.25 to 5. Each bank should keep 0 and 1 on its two left boxes and 5.25 on both right boxes.

The [shelf probe](../Scripts/Parity/geometry_shelves.py) uses `geo_nodes_edit_graph` for the stores and `geo_nodes_edit_fields` for the index, with `scene.tools.geo_nodes_edit_graph` and `scene.tools.geo_nodes_edit_fields` in Python. Its four mixed cases check all 64 vertices per graph after reopening. The [CPU tests](../Tests/PolyEvaluationTests/GeometryStoredValueTests.swift) also check the joined instance column before realization and split the two middle copies from the outer two.

### Joining vectors and colors

When same-name attributes meet in **Join Geometry** or **Realize Instances**, a color takes precedence over a vector and a vector takes precedence over a scalar. A scalar fills all three components. A vector supplies red, green and blue in XYZ order. Both acquire alpha 1 when widened to a color. Authored colors keep their alpha, and values outside the range 0 to 1 survive the join.

The order in which a missing value acquires its type matters. Join a numbered pair to a blank pair. The blank copies now have numeric zero. If another join or **Every Face** later widens that name to a color, those zeros become opaque black, RGBA (0, 0, 0, 1), just like explicitly stored zero. Copies that first acquire the name as a color still get transparent black, RGBA (0, 0, 0, 0).

The [CPU regressions](../Tests/PolyEvaluationTests/GeometryStoredValueTests.swift) compare both kinds of black in both socket orders before and after staged realization. A repeated row of 8,196 copies checks eight names, including values outside 0 to 1. Each name stores only four explicit colors. All eight share the same list of IDs for the earlier numeric defaults.

Simulation checkpoints account for the alpha of each implicit color the field reads. A manual resume rejects a change from opaque to transparent black, and a disk bake recomputes it. Starting from clear and mixing halfway toward opaque black for two frames gives alpha 0.75. Starting from clear and mixing with transparent black leaves alpha 0. Changing the membership of an unused copy or editing an unrelated name leaves the checkpoint valid.

In the shelf assembly, use **Store Value** on instances after each **Transform**. Keep the outer `Bank` field. Try each pair below in both socket orders, realizing everything together or first realizing one level. The [probe](../Scripts/Parity/geometry_shelves.py) creates each graph with MCP `geo_nodes_edit_graph` and sets the fields with `geo_nodes_edit_fields`. The Python equivalents are `scene.tools.geo_nodes_edit_graph` and `scene.tools.geo_nodes_edit_fields`.

| Name | Left field | Right field | Expected result on each bank |
| --- | --- | --- | --- |
| `Axis` | Index | Vector (0.25, 0.5, 0.75) | Left vectors (0, 0, 0) and (1, 1, 1). Both right vectors stay unchanged. |
| `Coat` | Vector (0.25, 0.5, 0.75) | Color (0.875, 0.25, 0.5, 0.625) | Left colors (0.25, 0.5, 0.75, 1). Both right colors retain alpha 0.625. |

These eight graphs check every component at all 64 vertices after reopening. The [CPU tests](../Tests/PolyEvaluationTests/GeometryStoredValueTests.swift) also combine face values with vertex or instance values and check the joined instance rows before partial realization.

The widening rule applies only when combining stored layers. **Stored Value** still rejects reading a scalar as a vector or color, a vector as a color, or a color as a vector. A prototype’s own layer still supplies its values ahead of an instance tag. Curve fields keep their existing type rules.

### Mixing a mesh and nested copies on the same points

**Instance on Points** also widens a named value when an outer point and a nested copy supply different types. The nested copy keeps its own value. A direct mesh without a matching layer receives the outer point's value.

For the right branch, use two **Transform** nodes to place unit cubes at X = 6 and 9. Combine those meshes with **Join Geometry** before joining them to the two shared boxes on the left. Use **Store Value** on the left copies and **Store Value on Points** on the two outer points. Keep the outer `Bank` index. Use these fields in both banks.

| Name | Left copies | Outer points | Left boxes after realization | Right boxes after realization |
| --- | --- | --- | --- | --- |
| `Level` | Index | 5.25 | 0 and 1 as floating-point numbers | 5.25 |
| `Axis` | Vector (0.25, 0.5, 0.75) | 2.5 | (0.25, 0.5, 0.75) | (2.5, 2.5, 2.5) |
| `Coat` | Vector (0.25, 0.5, 0.75) | Color (0.875, 0.25, 0.5, 0.625) | (0.25, 0.5, 0.75, 1) | (0.875, 0.25, 0.5, 0.625) |
| `Tint` | Color (0.25, 0.5, 0.75, 0.625) | No field | (0.25, 0.5, 0.75, 0.625) | (0, 0, 0, 0) |

The [shelf probe](../Scripts/Parity/geometry_shelves.py) builds this layout with MCP `geo_nodes_edit_graph` and `geo_nodes_edit_fields` or Python `scene.tools.geo_nodes_edit_graph` and `scene.tools.geo_nodes_edit_fields`. It checks the reopened projects from both routes and the editor controller against the table and box positions. It checks Blender independently with the same expectations. The four cases swap the join inputs and compare realizing everything at once with realizing one level first. Each bank now has three distinct copy IDs because the right pair forms one mesh. Before the fix, the right boxes showed 5 instead of 5.25 and zero vectors for both `Axis` and `Coat`.

### Filtering out every copy on one branch

**Join Geometry** takes instance attributes only from branches with copies. An **Instance on Points** node with **Selection** set to false can still show its empty columns when inspected on its own. Joining that output to another pair leaves the other pair’s names and values alone.

In the shelf assembly, send the first two sites through **Store Value on Points** twice. Set `Level` to a color and `Orphan` to true. On this branch, instance the unit box with **Selection** set to false. Join that empty result to the original untagged pair before sending the pair to the two **Transform** nodes. On the two outer points, store `Level` as −5.625 alongside the `Bank` index.

Use MCP `geo_nodes_edit_graph` and `geo_nodes_edit_fields`, or Python `scene.tools.geo_nodes_edit_graph` and `scene.tools.geo_nodes_edit_fields`. The [shelf probe](../Scripts/Parity/geometry_shelves.py) sets `selection` to a constant false field. Its four cases test both socket orders and both realization modes. After reopening, all 64 vertices should have a numeric `Level` of −5.625. None should have `Orphan`. A branch with actual copies still contributes its attributes, including when their values are zero.

### Keeping a few banks from a long row

Start with the paired shelf assembly that stores `Slot`, `Side` and `Bank`. For the outer row use **Curve Line** from X = 0 to 1536 and **Curve to Points** with Count 65. On the outer **Instance on Points**, connect **Index → Greater Than 62** to **Selection**. The two remaining banks keep their original indices of 63 and 64. Their boxes are centered at `24 × Bank ± 6 + 3 × Slot`. Each bank still has four boxes.

The [shelf probe](../Scripts/Parity/geometry_shelves.py) creates this selection using MCP `geo_nodes_edit_graph` and `geo_nodes_edit_fields` or Python `scene.tools.geo_nodes_edit_graph` and `scene.tools.geo_nodes_edit_fields`. Four graphs check both join orders and realization in one or two passes. The [CPU tests](../Tests/PolyEvaluationTests/GeometryStoredValueTests.swift) also select points 0, 512 and 1024 from 1025, with and without a direct mesh in the prototype. Selecting no points keeps the empty stored columns available for inspection.

#### Measuring sparse selection

After running the shelf probe, use its executable to measure graph evaluation without realization or drawing. Replace the path with your probe output directory.

```sh
.build/parity/shelves/geometry_shelves --measure-sparse
```

The benchmark places N shared boxes two units apart on X, then places that row at N sites four units apart on Y. It stores the inner and outer indices as `Slot` and `Bank`. Selecting only the last bank should produce N copies at (2 × Slot, 4 × (N − 1), 0). Selecting none should produce zero copies. The probe checks the positions and both attributes outside the timed interval.

Previously the evaluator computed every nested copy ID even for rejected points. It now checks one child to identify a selected point before expanding its row. When no copies survive, it skips the row traversal entirely.

| N | Keep none, before | Keep none, after | Keep last, before | Keep last, after |
| --- | ---: | ---: | ---: | ---: |
| 128 | 3.11 ms | 1.41 ms | 4.05 ms | 1.97 ms |
| 512 | 30.75 ms | 4.11 ms | 37.17 ms | 6.45 ms |
| 1024 | 113.01 ms | 7.65 ms | 137.70 ms | 12.48 ms |

These are local Debug evaluator measurements against `5e0d71086`. The runs alternated before, after, after, before, with one warm-up and five measured evaluations per run. Each table entry is the median of ten measurements. A separate Blender 5.3.0 `02f0899d78e3` check realized the six outputs and matched all 13,312 expected vertex positions and tags. The timing comparison covers MacPoly only.
