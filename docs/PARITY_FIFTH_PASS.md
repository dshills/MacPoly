# Blender comparison, fifth pass

All reference checks use Blender 5.3.0 (02f0899d78e3). Each check addresses a specific editing workflow.

## 1. Multi-axis Mirror

Run `MACPOLY_DERIVED_DATA=.build/DerivedData bash Scripts/Parity/mirror_axes.sh <new-directory> Debug`. Convert a Blender file containing XY, XZ, YZ and XYZ mirrors, a cube with points on three weld planes and a disabled modifier. One mirror precedes a relative array. Save the converted scene back to Blender, then change the base geometry on both sides. The previous conversion retained none of the six mirrors, leaving 92 of 375 vertices at the first size. All six stacks now matched in both states, including all 750 positions rounded to four decimals, edge and face counts and axis order. This measures Blender evaluation of the saved stack. Native welding and vertex order can differ. See [supported settings](PARITY_BLEND.md#editable-edge-marks-and-uv-pins).

## 2. Animated light power

The [lamp check](PARITY_BLEND.md#animated-light-power) compares five objects over 25 frames at eighth-frame intervals. All began unlit and previously stayed there, with peak numerical power error 960. The new import and reopened package were within 0.000135 at all 965 samples. Blender evaluated the returned file identically to the original at every sample. The fixture includes two users of the same area light, object motion, step, weighted Bézier and linear keys, and both positive and negative exposure. This tests curve values, not photometric equivalence.

## 3. Select Similar

Use **Edit → Mesh Selection → Select Similar**. Compare the perimeter, area, counts, length or squared length of other components to your selection and preview the new count. The [18 cases](SELECT_SIMILAR.md#compare-directional-selection-with-blender) improved from two to fourteen exact operator matches. In four Less cases Blender kept only the original selection. MacPoly selected through the upper bound, matching the separate BMesh measurement. On a 128 × 128 grid MacPoly took 0.381 ms and Blender 0.897 ms to select the same 8,064 faces. The old equality query took 1.111 ms and selected 2,688. These are optimized query and operator timings for different workflows. The integrated Debug probe independently confirmed all 18 sets of component IDs.

## 4. Compositor Filter

Choose **Light and Blur → Filter** and adjust Amount or connect a mask. The [filter comparison](PARITY_COMPOSITOR.md#filter) evaluates all eight modes on a 576 × 320 linear HDR chart with partial coverage and negative samples. The prior workflow used Sharpen, Blur or the unchanged image where there was no equivalent. Mean absolute RGBA error against Blender was 0.301826. The new CPU output matched all 5,898,240 channel values. The Metal mean error was 8.47 × 10⁻⁹ and peak error was 0.00001526 with no CPU fallback. Amount and mask behavior have separate native tests.

## 5. Voronoi materials and Lapis Mosaic

Choose **Ready Materials → Lapis Mosaic** or **Voronoi Cells → Sampling → Blender**. The [26 Cycles charts](MATERIAL_NODES.md#match-voronoi-cells-from-blender) gave mean absolute sRGB error of 37.081 levels out of 255 with the old sampler. With Blender sampling, one channel differed by one level across 1,277,952 channels. Existing materials retain their original sampling.

An additional local Swift microbenchmark timed 256 × 256 Euclidean samples at 0.65 randomness. Median time over seven runs after warmup was 9.22 → 6.63 ms for F1, 9.43 → 6.64 ms for F2 and 31.13 → 9.04 ms for Distance to Edge. Smooth F1 increased from 20.40 to 35.86 ms because the Blender mode considers 125 neighbors instead of 27. These are MacPoly sampler timings without encoding. The Cycles comparison measures image fidelity.
