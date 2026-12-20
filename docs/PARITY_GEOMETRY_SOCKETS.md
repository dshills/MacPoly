# Geometry nodes · surface spacing and nesting depth

## Space the points of a scatter

Open a scatter graph and select **Distribute Points**. Enable **Poisson Disk**, set **Distance Min** in local metres and adjust **Darts**. Use the point spreadsheet to inspect the accepted positions and stable IDs. Larger distances leave more space. More darts can fill gaps, with diminishing returns as the surface fills.

The initial number of candidates is the dart count multiplied by the area-weighted mean density on selected faces, rounded to the nearest integer. Each candidate samples a triangle with probability proportional to its area and density. A candidate survives if it is at least the requested distance from every accepted point. All faces and islands in the distribution share this test, including nearby folded surfaces. Distances are Euclidean in the emitter's local space. Scaling the object later scales that spacing. Prototypes may still overlap.

Each seed replays an ordered stream. Increasing the number of darts keeps the accepted prefix and IDs if other inputs stay fixed. IDs use the original candidate ordinal, so rejecting a candidate does not renumber later candidates. Rejected darts consume the evaluation budget. An unrepresentably small spacing, excessive coordinates relative to spacing or an exhausted budget produces an error. A zero or absent distance preserves the pre-existing random sampling path. Enabling the toggle upgrades a legacy graph to version 2 with shared instances.

## Realize one level at a time

Add **Realize Instances** before the output. **Realize All** consumes all nesting levels in the selected range. Turn it off to set **Depth** from 0 to 16384. Zero keeps the current instances. One consumes one layer, so any geometry directly in that layer becomes mesh geometry while deeper prototypes remain shared. The instance spreadsheet shows the remaining depth of each placement.

For example, instance a cluster containing a box and three shared saplings twice. Depth one builds two boxes and keeps six saplings shared. A second depth-one node builds those six saplings. Depth two on the original cluster achieves the same full expansion. Existing mesh geometry flows through either operation.

**Start** and **Count** independently select a contiguous range in the incoming flattened placement stream. **All remaining placements** includes every placement from Start onward. A count of zero affects none. The range acts on leaf placements, so it can split a cluster. Remaining levels are stored per prototype batch alongside the composed leaf transforms. Arbitrary per-instance depth fields and selection masks on the realization node are outside this implementation. The existing triangle and placement limits still apply.

## Editing and compatibility

- MCP tools `geo_nodes_create_forest` and `geo_nodes_edit_fields` take an optional `distanceMin` in local metres. Set it to zero to clear spacing.
- `geo_nodes_realize` accepts `depth` in addition to `start` and `count`. Omit `depth` to realize every level. Inspect `depth` on the `instance` domain with `geo_nodes_spreadsheet`.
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
