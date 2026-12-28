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

The [editing review](../Fixtures/Parity/Catalogue/editing.json) adds five mesh selection operators, 17 geometry nodes and three instance transforms. Each row names an implementation, an XCTest and the comparison still needed. Use the same flags on both commands to include these decisions alongside the earlier reviews.

```sh
python3 Scripts/Parity/inventory_delta.py "$base" --followup --modeling --editing --out .build/parity/editing
python3 Scripts/Parity/inventory_delta.py "$base" --followup --modeling --editing --verify .build/parity/editing
```

The combined inventory has **288 candidates and 17,924 unreviewed IDs**. Options and sockets keep their own status. Running `Scripts/check.sh unit` checks the source and test references without requiring Blender.

On the M4 Pro at `1c7252926`, Blender 5.3.0 build `02f0899d78e3` reproduced all 54 [axis selection references](PARITY_AXIS_SELECTION.md) byte for byte. The [curve spacing comparison](PARITY_GEOMETRY_SOCKETS.md#compare-curve-sampling) with Debug libraries matched 20 of 20 cases across 4,224 placements. Maximum position error was 0.00006104 model units on Links. These checks leave orientation, attribute transfer, performance and the other nodes open.
