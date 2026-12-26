# Linked Flat Faces

In Edit mode, select a face and choose **Edit → Mesh Selection → Linked Flat Faces**. Adjust the angle limit, review the predicted face count and press **Select**. The command palette also offers **Select Linked Flat Faces**. Pick multiple starting faces to include more than one patch. Each edited object uses its own starting faces.

The command measures each bend between neighboring faces on the local mesh. A 10° limit can travel around a bent panel made of 6° folds. A 40° ridge stops it. Materials, seams, sharp marks and smooth shading do not affect the measurement. Hidden faces, open boundaries, degenerate normals and edges shared by more than two faces stop the search. A zero limit keeps only the starting selection. Comparisons use single-precision normal dot products and a strict cosine cutoff, so very small bends or angles at the limit can depend on rounding.

## Blender comparison

Run `PRODUCTS=<release-products> bash Scripts/Parity/flat_faces.sh <new-directory>` on Apple silicon. Set `BASELINE_PRODUCTS` to products from commit `c8ac002eb` to measure the previous build. By default, both queries use the supplied libraries. The comparison uses **Select Linked** as the previous workflow. Blender 5.3.0 runs its native Linked Flat Faces operator, with the same starting faces and angle in radians. The script compares every selected face index on a curved panel, right-angle folds and a 128 × 128 grid with two 12° folds.

The original Select Linked matched four of the twelve reference selections. Linked Flat Faces matched all twelve. On the grid, the old query returned all 16,384 faces in 0.392 ms. With a 5° limit the new query and Blender both selected the center 6,144 faces. Their respective median times were 0.481 ms and 0.503 ms. Measurements cover eleven queries after one warmup, excluding mesh construction, display and ID comparisons. The native timings use an optimized Swift query linked against the same Release geometry library. Blender's timing includes Python operator invocation. The original query does less work and selects a different region.

The [unit tests](../Tests/PolyCoreTests/MeshShortestPathTests.swift) cover hidden faces, disconnected islands, resource refusal, angle validation and multi-object selection. The comparison does not establish behavior on arbitrary nonplanar polygons or malformed meshes.
