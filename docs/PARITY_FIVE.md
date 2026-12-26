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
