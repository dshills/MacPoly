# Blender comparison, sixth pass

These checks use Blender 5.3.0 (02f0899d78e3). Each benchmark measures a specific workflow.

## 1. Keep world motion under a parent

Import a Blender hierarchy with keyed children under a translated, rotated parent. The [motion importer](PARITY_BLEND.md#object-action-round-trips) puts the parent inverse on one or two editable empties, leaving each action on its original object. The probes also animate the parent and include a second nested offset.

Run `python3 Scripts/Parity/blend_motion.py --products <built-products> --output <motion.json>`. Both KeepWorld and KeepAxes previously failed to convert. Across the two scenes, four objects and 193 times each, peak position error was 5.64 µm or less on native import and 5.36 µm or less in the Blender scene copy. This measures motion fidelity. Neither baseline had a successful conversion time.

## 2. Partial NLA loops

On an untrimmed Replace strip, set Repeat to a fractional value and use Hold. The last traversal stops at the strip end, preserving weighted handles and the normalized trajectory of linear quaternion channels. The imported keys stay editable. Reverse motion with stepped jumps and discontinuous loop boundaries still require baking.

The motion script above now tests 0.375, 1.375 and 1.5 passes forward and 1.625 in reverse. The previous reader blocked all four. Across 3,088 world transforms the highest position error was below 3.51 µm on import and 3.63 µm on return to Blender. The full script checked 38 comparisons and six expected refusals.
