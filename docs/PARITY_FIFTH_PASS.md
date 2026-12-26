# Blender comparison, fifth pass

All reference checks use Blender 5.3.0 (02f0899d78e3). Each check addresses a specific editing workflow.

## 1. Multi-axis Mirror

Run `MACPOLY_DERIVED_DATA=.build/DerivedData bash Scripts/Parity/mirror_axes.sh <new-directory> Debug`. Convert a Blender file containing XY, XZ, YZ and XYZ mirrors, a cube with points on three weld planes and a disabled modifier. One mirror precedes a relative array. Save the converted scene back to Blender, then change the base geometry on both sides. The previous conversion retained none of the six mirrors, leaving 92 of 375 vertices at the first size. All six stacks now matched in both states, including all 750 positions rounded to four decimals, edge and face counts and axis order. This measures Blender evaluation of the saved stack. Native welding and vertex order can differ. See [supported settings](PARITY_BLEND.md#editable-edge-marks-and-uv-pins).
