# Blender comparison, sixth pass

These checks use Blender 5.3.0 (02f0899d78e3). Each benchmark measures a specific workflow.

## 1. Keep world motion under a parent

Import a Blender hierarchy with keyed children under a translated, rotated parent. The [motion importer](PARITY_BLEND.md#object-action-round-trips) puts the parent inverse on one or two editable empties, leaving each action on its original object. The probes also animate the parent and include a second nested offset.

Run `python3 Scripts/Parity/blend_motion.py --products <built-products> --output <motion.json>`. Both KeepWorld and KeepAxes previously failed to convert. Across the two scenes, four objects and 193 times each, peak position error was 5.64 µm or less on native import and 5.36 µm or less in the Blender scene copy. This measures motion fidelity. Neither baseline had a successful conversion time.

## 2. Partial NLA loops

On an untrimmed Replace strip, set Repeat to a fractional value and use Hold. The last traversal stops at the strip end, preserving weighted handles and the normalized trajectory of linear quaternion channels. The imported keys stay editable. Reverse motion with stepped jumps and discontinuous loop boundaries still require baking.

The motion script above now tests 0.375, 1.375 and 1.5 passes forward and 1.625 in reverse. The previous reader blocked all four. Across 3,088 world transforms the highest position error was below 3.51 µm on import and 3.63 µm on return to Blender. The full script checked 38 comparisons and six expected refusals.

## 3. Linked Flat Faces

In Edit mode use **Edit → Mesh Selection → Linked Flat Faces** and preview how many faces the angle limit reaches. A gradual bend can stay selected across several small folds. A sharp ridge stops the search. The [folded panels](PARITY_LINKED_FLAT.md) matched 12 of 12 selections in Blender versus 4 of 12 using Select Linked. At 5° on a 128 × 128 panel the old tool selected 16,384 faces in 0.392 ms. The new optimized query selected 6,144 in 0.481 ms and Blender selected those same faces in 0.503 ms. The older tool measures connectivity alone.

## 4. Curve spacing and corners

Use **Evaluated** on Curve to Points to place an instance on every evaluated vertex. Use **Blender Length** on either that node or Resample Curve for Blender’s interval count. Existing graphs keep their previous settings. The [curve benchmark](PARITY_GEOMETRY_SOCKETS.md#compare-curve-sampling) matched 20 of 20 cases, up from 4, over 4,224 placements. The checks cover counts and positions on polylines, excluding orientation, custom attributes and differences in spline tessellation.

The median time for 1,024 direct placements dropped from 0.888 ms using Count to 0.381 ms using Evaluated. Blender took 0.224 ms. These optimized timings exclude drawing. The integrated Debug build also passed the position checks.

## 5. Color grading

In the compositor, open **Color** and add **Lift, Gamma, Gain** or **Offset, Power, Slope**. Set Amount to blend a grade with the input. Both support masks. Existing Color Balance and Grade nodes retain their earlier behavior.

The [grading comparison](PARITY_COMPOSITOR.md) uses Blender’s CPU compositor as the reference for four HDR grades. Across 3,538,944 scene-linear RGBA values per processor, the earlier approximations averaged 0.03709 absolute error. That fell to 5.09 × 10⁻¹⁰ on CPU and 1.24 × 10⁻⁸ on Metal. Peak Metal error was below 0.000001. This checks numerical agreement before the display transform.
