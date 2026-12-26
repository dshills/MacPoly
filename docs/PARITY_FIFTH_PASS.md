# Blender comparison, fifth pass

All reference checks use Blender 5.3.0 (02f0899d78e3). Each check addresses a specific editing workflow.

## 1. Multi-axis Mirror

Run `MACPOLY_DERIVED_DATA=.build/DerivedData bash Scripts/Parity/mirror_axes.sh <new-directory> Debug`. Convert a Blender file containing XY, XZ, YZ and XYZ mirrors, a cube with points on three weld planes and a disabled modifier. One mirror precedes a relative array. Save the converted scene back to Blender, then change the base geometry on both sides. The previous conversion retained none of the six mirrors, leaving 92 of 375 vertices at the first size. All six stacks now matched in both states, including all 750 positions rounded to four decimals, edge and face counts and axis order. This measures Blender evaluation of the saved stack. Native welding and vertex order can differ. See [supported settings](PARITY_BLEND.md#editable-edge-marks-and-uv-pins).

## 2. Animated light power

The [lamp check](PARITY_BLEND.md#animated-light-power) compares five objects over 25 frames at eighth-frame intervals. All began unlit and previously stayed there, with peak numerical power error 960. The new import and reopened package were within 0.000135 at all 965 samples. Blender evaluated the returned file identically to the original at every sample. The fixture includes two users of the same area light, object motion, step, weighted Bézier and linear keys, and both positive and negative exposure. This tests curve values, not photometric equivalence.
