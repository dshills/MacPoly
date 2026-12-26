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
