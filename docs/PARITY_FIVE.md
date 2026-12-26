# Blender comparison runs

## 1. Animated modifier stacks

An animated cage used to trigger an extra full digest of every generated vertex and corner for display. Clean replica stacks now use their input and operation identity. Consumers asking for a canonical mesh digest still get it.

Median milliseconds for CPU mesh evaluation, display packet (Blender loop triangulation), and readback of all positions and UVs. Each cell is the median of six block medians with two warmups and nine measured edits per block, alternating native order. Diagnostics on a shared development Mac with background compiles. This measures neither GPU drawing nor interactive FPS.

| 128 × 128 quads | Before | After | Blender 5.3.0 |
|---|---:|---:|---:|
| Mirror | 10.968 | 6.089 | 2.580 |
| Array ×4 | 17.961 | 7.997 | 4.465 |
| Subdivide | 16.702 | 6.802 | 11.139 |
| Array ×2 then subdivide | 35.286 | 13.713 | 20.443 |

Run `W01_POSE=1 python3 Scripts/Parity/w01.py --sizes 128 --release <products> --output <new-directory>` with optimized arm64 products. For the local comparison the same runner linked Swift -O builds of PolyEvaluation before and after against shared Release PolyCore and PolyGeometry. Counts and coordinate/UV moments matched, with identical moments across the two native builds. The grid has a center shape key with lift 1/64 at full strength. A separate stress attempt at 1/8 caused MacPoly to split folded quads before Array and produced different topology from Blender. That mismatch remains outside these timings.

## 2. Unbaked UV materials

A procedural UV surface now previews a repeating tile in the viewport, Metal renderer and CPU path tracer. Color, opacity, roughness and metallic are sampled. The transient projection is bounded to 128² or smaller. Other channels still use a center sample. Position- and normal-dependent graphs need an explicit bake. Baked materials and the editable source graph are preserved.

Run `python3 Scripts/Parity/live_uv.py --products <products> --output <new-directory>` with Pillow. On the same 256² checker, four samples, mean absolute RGB error against Blender 5.3 Cycles unlit color fell from 59.789 to 3.093 out of 255. The Metal albedo pass also computes beauty and other passes. These timings are diagnostic, with different work per engine.

| Median ms, three rotated runs | Before Debug | After Debug | Blender |
|---|---:|---:|---:|
| First picture | 44.70 | 102.52 | 8.79 |
| Cached, 15 samples | 29.48 | 28.65 | 5.88 |

The new first-picture cost includes generating the tile. All nine outputs exactly repeated the original result from the corresponding build.

## 3. Geometry Nodes selection and depth

In Realize Instances, use the field editor to select copies and vary how many nesting levels to realize. The spreadsheet previews the incoming placements. For every fourth cube out of 256, evaluation fell from 6.006 ms with 64 range nodes to 1.432 ms with one field. Blender 5.3 took 0.402 ms. Both native workflows ran in the same optimized build. Selection addresses flattened placements, so a nested parent group cannot be picked as one unit. See the [geometry probe and controls](PARITY_GEOMETRY_SOCKETS.md#measure-field-selection).

## 4. Cloth and soft-body contact

Released deformable bodies in overlapping collision groups now share loads. In the two-sheet drop, 169 of 169 upper vertices passed through the canvas before the change, zero afterward, and one in Blender at frame 19. The updated MacPoly bake took 140.28 ms versus 104.80 ms before. Blender evaluated its version in 160.26 ms. These are medians across 15 trials. The solvers and motion recording differ. Long edges can still cross between vertices. The [cloth guide](CLOTH.md#reproduce-the-layer-benchmark) describes the settings and reproduction steps.

## 5. Blender rotation imports

Object transforms and their active actions now support six Euler orders plus fixed-axis angle animation. For joints, aligned Euler lanes in any of the six orders use the adaptive rotation sampler. Imported animation remains editable as native quaternion keys. Changing an object's rotation axis over time needs an explicit quaternion bake. NLA and driver conversion are still outside this change.

Run `python3 Scripts/Parity/blend_motion.py --products <products> --output motion.json`. The new Blender 5.3.0 fixtures include a rotated parent, a child with unkeyed rotation components, and two descendants. Before the change only XYZ imported, with maximum absolute matrix error 0.000002694. Afterward all seven imported. Across 5,404 world matrices at eighth-frame intervals, the largest component difference was 0.000003449 (ZYX), within the 0.00001 tolerance. XYZ retained the same accuracy. The full motion probe passed 14 comparisons, including the original edit and resave checks. Blender logged a library-file warning during that probe. The sampled objects and their transforms were independently verified.
