# Individual face extrusion (Q11)

In Edit mode, select faces on one or more meshes and choose **Mesh → Extrude Individual Faces**, also available through command search. Drag the signed distance in the inspector. Return commits the selected caps in one undo step. Escape restores the original meshes and selection. The existing **E** shortcut continues to extrude a connected region.

The displacement is a signed distance along each source face's **local** unit normal. Apply nonuniform object scale first if equal local offsets must also have equal world lengths. Adjacent selected faces acquire independent cap vertices and side walls. On flat adjacent faces the two walls at the common edge coincide with opposite winding. The command does not weld them or test for intersections with other surfaces.

* The moving caps retain their face IDs, loop IDs, UVs, split normals, corner colors, material slots and smoothing. The original vertices and edges stay at the base. New cap vertices inherit masks, and new cap edges inherit seam, crease and sharp flags. Vertical edges start unmarked.
* Each wall inherits its source face's material and smoothing. Each source edge's loop samples repeat along the two rails, including UV pin flags and colors on every map. These walls have zero UV area until unwrapped. Compute wall normals from the new surface.
* The kernel validates a fresh mesh before publication and reports the new vertex, edge and wall IDs. Reversing input order gives the same encoded mesh. Duplicate or stale IDs, zero and nonfinite offsets, unusable normals, invalid output geometry, more than five million triangles or an over-budget layer allocation block the edit. The shared edit path also checks locked cages, linked selection conflicts, skinning and shape keys.

An MCP client can call `mesh_extrude` with `{"object":"Cube","faceDirection":"all","distance":0.125,"individual":true}`. Use `faceIDs` to name specific faces. Omit `customDirection` for individual extrusion.

## Independent comparison

Build Release first. Pass `--blender` to select a specific Blender executable. The output JSON includes input cases and the native and Blender mesh records.

```sh
python3 Scripts/Parity/extrude_individual.py --output .build/parity/individual.json
```

The probe calls the Blender Edit Mode macro `mesh.extrude_faces_move` with `MESH_OT_extrude_faces_indiv` and signed shrink/fatten displacement, mirror and even-offset options off. It identifies duplicated vertices through unique source loop labels, so merging coincident caps cannot pass. The comparison allows face reordering and cyclic changes to the first corner. It checks winding, connectivity, selection, material slots, smoothing, seam and sharp flags, two UV sets and RGBA corner colors exactly. The vertex tolerance is 10⁻⁶ m.

Three tests on Blender 5.3.0 (`02f0899d78e3`) and 5.3.1 (`6dba84d904e6`) each selected two adjacent quads and left a third unselected. Each result contained 16 vertices, 26 edges, 11 faces and 44 loops. All exact checks matched on both builds.

| Case | Signed displacement | Maximum vertex distance |
| --- | ---: | ---: |
| Coplanar | +0.25 m | 0 |
| Folded, reversed selection order | +0.375 m | 5.34 × 10⁻⁸ m |
| Folded, inward | −0.125 m | 5.46 × 10⁻⁸ m |

`IndividualExtrudeTests` also checks two closed cubes in one preview, repeated updates from the original meshes, cancel, undo, redo, stable IDs, masks, split normals, map persistence and invalid inputs. `PolyMCPTests.testIndividualExtrudeUsesSeparateCapsAndUndo` checks the tool and refusal of conflicting directions. The comparisons do not qualify mirror editing, world-space offset correction or collision handling.
