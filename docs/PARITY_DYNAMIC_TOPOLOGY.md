# Dynamic topology

Dynamic topology refines an editable surface under the sculpt brush. The detail size is the target edge length in local mesh coordinates. A larger value permits coarsening. Use an independent copy before converting a live multiresolution surface. The transaction boundary is one stroke, including triangulation, the remesh and the brush deformation.

## Geometry policy

- Each accepted stroke works on an immutable mesh snapshot. The first effective dab triangulates any polygon faces. Cancellation leaves the input unchanged.
- Refinement checks the brush sphere against triangle interiors and edges, including the reflected brush when X symmetry is enabled. Candidate edges longer than 4/3 of the target are processed longest first. Edge IDs resolve ties. Splits extend to incident faces across the brush boundary so no T-junction is introduced.
- A pass with no splits may contract interior edges shorter than 0.6 times the target. Edge contractions require a manifold link, disjoint incident fans, and consistent winding. Boundary, crease, sharp, seam, fully masked and pinned vertices and chart boundaries are protected from contraction. Explicit split normals also prevent contraction.
- Each dab allows at most eight refinement passes and 8,192 edits. Further dabs can refine a coarse source. The kernel refuses invalid, read-only or loose-edge geometry and requests above the triangle or layer budget. It validates a candidate before publication. The brush operates on the refined triangles using tablet pressure, tilt, symmetry, masking and inversion.

## Attribute transfer

A split midpoint receives the mean endpoint mask. Its UVs and linear RGBA values use the two original corners on each side separately, including every named UV and color layer. Split edge segments inherit sharp, crease and seam flags. Children inherit material slots and smooth shading. Original loop values keep their pins. New interpolated loops do not introduce pins. A contraction averages the two endpoint samples within a continuous chart and keeps the lower vertex ID. The remesh leaves unaffected IDs and coordinates intact.

## Replay checks

`DynamicTopologyTests` records 100 distinct pressure-sensitive transactions, checks every undo against the preceding mesh hash, verifies the restored MPMS bytes, and compares a second full replay. Additional cases cover collapse, independent charts at a split seam, masks, named maps, pinned UVs, material slots, cancellation, no-contact and refusal under a small memory budget. This verifies the edit contract. Dense real-time playback still depends on mesh size because adjacency and brush acceleration are rebuilt for the resulting mesh.
