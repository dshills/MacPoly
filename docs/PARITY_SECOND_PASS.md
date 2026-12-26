# Blender comparison, second pass

These are focused measurements on one development Mac, using Blender 5.3.0 (02f0899d78e3). They do not establish general relative performance.

## 1. Stable faces while bending repeated meshes

Keep a folded quad intact when the next operations make disjoint copies before subdivision. Weld, bisect and limited modifier influence still require regular faces. Sparse changes check adjacent faces and legal diagonals before falling back to full validation. A folded cage cannot receive the ordinary mesh validation certificate.

Run `W01_POSE=1 W01_FOLD=1 python3 Scripts/Parity/w01.py --sizes 128 --release <optimized-products> --output <new-directory>`. This increases the lift from 1/64 to 1/8 on the stacked grid from [the earlier comparison](PARITY_FIVE.md). The native test also compares element IDs through Mirror, Array and their combination.

| Array followed by subdivision | Before | After | Blender |
|---|---:|---:|---:|
| Poses matching the expected 131,072 faces | 2/9 | 9/9 | 9/9 |
| Largest face count | 196,608 | 131,072 | 131,072 |
| Median CPU time including readback | 17.81 ms | 11.05 ms | 16.27 ms |

Three blocks, two warmups then nine changing poses per block, with alternating native order. Optimized Swift and C++ runners read every coordinate and corner UV. Counts and coordinate/UV totals and squared sums matched Blender after the change. Different topology affects the original timing. This measures evaluation and triangulation, excluding GPU drawing.

## 2. Fine checker previews

Run `python3 Scripts/Parity/live_uv.py --fine --products <products> --output <new-directory>`. A 96 × 96 procedural checker now gets a 480² tile with five texels per cell. The adaptive ceiling is 512². Recognized graphs can reuse equivalent rows or columns. Arbitrary graphs retain the instruction budget. The preview cache has room for 32 tiles and four MiB of RGBA pixels.

| Four samples at 512² | MacPoly before | MacPoly after | Blender 5.3 |
|---|---:|---:|---:|
| Absolute RGB error on a 0–255 scale | 35.354 | 8.952 | Reference |
| First picture, ms | 178.12 | 185.13 | 21.59 |
| Warm picture, ms | 98.00 | 100.35 | 17.76 |

The 8 × 8 control was pixel-identical across MacPoly versions. Timings are medians of three first and fifteen warm frames, interleaved while builds were idle. MacPoly Debug computed beauty and albedo. Cycles computed an unlit image. Treat the timings as cost context only.

## 3. Scale and rotate instances around a pivot

In the field editor use Stepped Heights on Scale Instances or Fan at the Base on Rotate Instances. The first varies height without moving the base or widening copies. The second turns each copy around a chosen pivot. Local space follows the copy. Object space uses the host axes. Existing object-space rotation nodes without a pivot still rotate in place. Nested copies are addressed as individual flattened placements.

The [1,024-column comparison](PARITY_GEOMETRY_SOCKETS.md#compare-the-stepped-heights-workflow) took 1.595 ms with eight operations, 0.473 ms with one field, and 0.461 ms in Blender 5.3. These are medians of four runs of eleven evaluations, excluding rendering. The Rising Tides example uses 110 columns in rings to illustrate the same controls.

## 4. Contact between moving fabric edges

A falling ribbon can miss all the opposite corners and still land on another strip. [Crossed ribbons](CLOTH.md#crossed-ribbons) measured −2,421.46 mm before, +20.00 mm after and +19.73 mm in Blender at frame 19. The target gap is 20 mm. Across 30 trials the median cost went from 0.700 to 0.948 ms, with 6.556 ms in single-threaded Blender. The denser control went from 102.89 to 113.41 ms, with 159.00 ms in Blender. The two solvers record motion differently. Run physics again to update existing bakes. Near-parallel edges and multiple crossings within a substep remain limitations.

## 5. Bring Blender strip timing into editable keys

Run `python3 Scripts/Parity/blend_motion.py --products <products> --output <report.json>` with Blender 5.3. The [import profile](PARITY_BLEND.md) covers one untrimmed Replace strip per object with Hold extrapolation. The four files move a pendulum on an animated rail. Each contains a parent, a pivot and two children. The reference samples every eighth of a frame from frames 1 through 25. The native sampler reopens each saved project. This is a fidelity benchmark. The old reader declined every file, so there is no successful baseline import time to compare.

| Timing | Before | Maximum position difference from Blender |
|---|---|---:|
| Start frame 4 | Refused | 3.74 µm |
| 75% duration | Refused | 3.43 µm |
| 150% duration | Refused | 3.66 µm |
| Reverse | Refused | 3.74 µm |

Across 3,088 sampled transforms, the largest absolute matrix component difference was 0.00000335. This checks the sampled scene interval only. The comparison also checks that repeating, muted, time-animated and disabled strips produce no output. It does not recreate Blender’s track editor.
