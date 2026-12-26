# Blender comparison, sixth pass

These checks use Blender 5.3.0 (02f0899d78e3). Each benchmark measures a specific workflow.

## 1. Keep world motion under a parent

Import a Blender hierarchy with keyed children under a translated, rotated parent. The [motion importer](PARITY_BLEND.md#object-action-round-trips) puts the parent inverse on one or two editable empties, leaving each action on its original object. The probes also animate the parent and include a second nested offset.

Run `python3 Scripts/Parity/blend_motion.py --products <built-products> --output <motion.json>`. Both KeepWorld and KeepAxes previously failed to convert. Across the two scenes, four objects and 193 times each, peak position error was 5.64 µm or less on native import and 5.36 µm or less in the Blender scene copy. This measures motion fidelity. Neither baseline had a successful conversion time.
