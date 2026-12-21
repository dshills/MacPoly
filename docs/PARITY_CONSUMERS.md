# Windmill motion in external applications

Run this [Q03 and Q04](../specs/BLENDER_PARITY_ACCEPTANCE.md) check with a MacPoly Release build. It covers the original Windmill, an Orbit constraint and Follow Path from native save through import. It uses generated documents and leaves the shipped example untouched.

## Reproduce

The readers use Blender 5.3.0 Release with its bundled OpenUSD 0.26.8 bindings, Godot 4.8 and Node.js with the Khronos validator. The package installation step is needed once. Everything else works offline. Override executables with `--cli`, `--blender` or `--godot`. Pass a local validator package directory via `--validator`.

```sh
npm install --prefix .build/parity/tools --ignore-scripts --no-audit --no-fund --save-exact gltf-validator@2.0.0-dev.3.10
python3 Scripts/Parity/consumer_tests.py
python3 Scripts/Parity/motion.py --output .build/parity/motion --require-default
```

Use a fresh output directory for each run. The command above returns nonzero for any consumer drift. Omit `--require-default` only to gate the explicit high-fidelity profile while still measuring and reporting default failures. **A default import failure leaves Q04 open even if the explicit profile passes.** Inspect `summary.json` for native errors and `imports/summary.json` for consumer errors, exact file hashes and the frames with the largest deviations. The CLI reports are next to the exported files.

To repeat only the receiving side, use this command on trusted generated files. Omit `--include-path` and `--include-pose` to check only the two animated [P00 fixtures](PARITY_DECISIONS.md).

```sh
python3 Scripts/Parity/consumers.py --input .build/parity/motion/exports \
  --output .build/parity/recheck --include-path --include-pose --require-default
```

## What the check establishes

The harness saves copies via MCP, moves the directory, reopens each package in fresh processes and checks the native constraints for edits. It compares 294 MCP responses per document across sequential playback and a seeded scramble of frames 0 through 48. It checks world matrices and origins for Tower, Tip and Rotor, with separate assertions for Tower bounds and the authored Tower transform. It also verifies that reading and exporting left the relocated package unchanged.

The harness also calls `macpoly inspect <package> --clip Turn --frame 12 --json` at seven frames per document and checks the Tower origin, matrix and bounds under `result.pose`. The CLI exports a full two-second Turn animation plus a frozen pose at frame 12 in each format. Only GLB receives lighting loss approval. Only the frozen poses receive animation loss approval. Separate tests request overwrite of temporary marker files and expect refusal for a Tower–Rotor dependency cycle, a 10,000,000°/s orbit beyond the 12-level sampling budget and missing animation loss approval. The reader must still find the exact marker bytes. A cycle must also fail MCP evaluation and name both participants.

- The Khronos validator requires zero errors and warnings. Keep informational messages in the raw reports.
- Blender imports each GLB into a fresh 24 fps scene. The probe converts Blender world positions and orientations into MacPoly axes before comparison.
- OpenUSD evaluates the actual USDZ stage and composes parent transforms. Stage units, time range and basis must match. Check the GLB schedule plus each stage transform sample and internal checkpoints.
- Godot loads GLBs through `GLTFDocument`, seeks the imported `AnimationPlayer` and reads world transforms. The normal profile calls `generate_scene(state)`. The high-fidelity profile calls `generate_scene(state, 240.0)`. Static poses require no player.

The verifier samples frames 0 through 48, GLB sampler times, quarter points and held-out fractions of one seventh and five sevenths per interval. It checks Tower and Tip world origins within 0.1 mm, Rotor orientation within 0.1° by absolute quaternion dot product, and scale within 0.0001 per axis for all three. The normal Tower stays at (0, 2, 0). Orbit follows a half circle from (3, 0, 0) to (−3, 0, 0). The central Catmull–Rom segment of Follow Path reduces to (−1 + 2u, 2, −2u(1 − u)) with u = frame / 48. Tip completes a full turn in every scene. The expressions are independent of the implementation. This check covers rigid motion. Separate tests are required for camera optics, deformation, shear and singular parents.

## Before P01

The pre-change Release CLI (SHA-256 `ba5179217f341aded0693f963b5dce50b867de64d13255dba3ed35bf727382b3`) returned success for all six GLBs with zero Khronos errors or warnings. The animated GLBs had identical bytes across all three documents (`bc292f08…`), as did the animated USDZs (`2fb609d3…`). The same hashes occurred when testing the original two P00 exports directly and after native save and relocation.

| Observation | Largest measured error or effect |
|---|---|
| Native Orbit and Follow Path | MCP world positions and matrices missed Tower by 3,605.551 mm and 1,000 mm respectively. Bounds centers matched. The raw position field was absent. |
| Normal animated GLB in Blender | 36.033 mm at Tip on frame 26 + 5/7 and 0.918° at Rotor on frame 14 + 5/7. The old six-frame sample step missed both errors. |
| Animated Orbit and Follow Path | Every reader missed Tower by 3,605.551 mm and 1,000 mm respectively. |
| Frame 12 USDZ | OpenUSD measured a 90° Rotor error and a 3,181.981 mm Tip error on all three documents. |
| Denied export cases | Both formats overwrote destinations on a cycle and excessive motion. Both correctly preserved destinations when animation loss was unapproved. |

## P01 verification

The Release CLI tested here has SHA-256 `df3282a9cdb937301c354bccc299604ae1446dbf7c291b0477cca8e7a0d7cbad`. The explicit profile passed. **Q04 remains open for Godot default import.** Across 882 pose requests the largest native position error was below 2 × 10⁻¹² mm. The cycle returned an MCP error naming both objects. All six denied exports preserved the existing destination. All six GLBs passed Khronos with zero errors and warnings.

The following table gives maximum observed world position errors in millimeters across each full clip. Every imported scale axis stayed within 0.0000005 of unity. Frozen frame 12 passed in all four readers, with maximum position error below 0.00034 mm.

| Reader | Orbit Tower | Follow Path Tower | Tip across all scenes | Largest Rotor error |
|---|---:|---:|---:|---:|
| Blender 5.3 | 0.025288 | 0.013611 | 0.004229 | 0.000104° |
| OpenUSD 0.26.8 | 0.025100 | 0.013563 | <0.000001 | 0.000003° |
| Godot 4.8 at 240 fps | 0.040334 | 0.013620 | 0.001034 | 0.000028° |
| Godot 4.8 default | **1.047945** | **0.151946** | 0.001005 | 0.000029° |

Both moving Tower tracks had 61 Godot keys after default import and 481 with the requested rate. The Orbit probe inspected 3,072 times for GLB and 4,898 for USDZ. These results apply to the tested loader versions, settings, scenes and sample times.

## Godot import settings for this asset

For a recipient using Godot's runtime loader, set the **animation bake rate to 240 samples per second**. The application still plays at the original duration. This Godot 4.8 example uses the same runtime loader as the probe.

```gdscript
var source := GLTFDocument.new()
var state := GLTFState.new()
if source.append_from_file("user://Orbit.glb", state) == OK:
    var scene := source.generate_scene(state, 240.0)
    if scene:
        add_child(scene)
```

At 30 samples per second the straight segment between samples on this 3 m orbit deviates from the true circle by about 1.03 mm halfway through a segment. Denser exported keys alone cannot remove interpolation error introduced by a second coarse bake. Inspect the per-track key counts in the two Godot result files. Recheck error for other speeds, radii and recipients. Do not generalize 240 samples per second to all assets.

## Optional GLB motion pivots

For a Godot runtime that uses its default bake rate, choose **Add rigid motion pivots for 30 Hz import** in the animated GLB export sheet. The CLI equivalent is `--motion-pivots`. Export to a new file and review the conversion notes. This option adds a named parent above each eligible moving root. The object keeps its name, scale and descendants. Local transforms and node paths change in this copy. Rebind scripts or state machines that address nodes by path. Leave the option off if consumers rely on the original hierarchy.

```sh
python3 Scripts/Parity/motion_pivots.py --output .build/parity/check-pivots
.build/DerivedData/Build/Products/Release/macpoly export \
  .build/parity/check-pivots/ordinary/relocated/Orbit.macpoly \
  --format glb --output .build/parity/Orbit-pivot.glb --clip Turn --motion-pivots --allow-loss lighting --json
```

The first command reruns the original motion check, including save and relocation, and then repeats the same receiving-side checks with pivot copies of Orbit and Follow Path. Both Godot rates are mandatory for those copies. `ordinary/imports/summary.json` and `imports/summary.json` keep their results separate. Add `--require-default` to require the ordinary files to pass the default loader too. That stricter gate remains open. The checker also compares sampling schedules, re-exports the ordinary files byte for byte and tests refusal before overwrite. The original `motion.py`, reader scripts and thresholds remain unchanged.

### Supported curves

Use one clip spanning 0.1–10 seconds, no action or controlled rig bake, and a rigid unskinned root with positive constant scale, constant orientation and no keyed transforms. Each moving root must have exactly one active full-strength constraint. Pivot samples must lie within 16 m of the origin and be at most 1/24 second apart. The exporter refuses unsupported requests before replacing an existing file. Disable pivots and test a higher Godot bake rate for other curves.

- **Orbit Around** uses a fixed axis through the origin, a radius from 0.001 to 16 m and a speed of 1–180°/s in either direction. The helper rotates the radial offset. The child's inverse rotation keeps its world orientation.
- **Follow Path** supports a single unclamped quadratic Catmull–Rom segment with constant acceleration magnitude from 0.001 to 2 m/s², no wrap and no tangent alignment. At each source key, let the position be `p`, acceleration `a` and angular speed `ω = 1 rad/s`. Rotate a helper by `R` about an axis perpendicular to `a`. Set its translation to `p − a/ω²` and the child offset to `R⁻¹(a/ω²)`. Their composition gives `p`. Between samples the offset's interpolation error cancels the leading quadratic chord error. The remaining error depends on the sampler, floating-point precision and interval length. Neither helper uses animated scale.

### Observations

These are maximum Tower errors in millimeters from an isolated macOS CLI build. The schedules retained 3,072 Orbit samples and 1,920 Follow Path samples. Both copies retained the two-second duration. The default Godot motion channels still had 61 keys each.

| Reader | Orbit ordinary | Orbit pivot | Path ordinary | Path pivot |
|---|---:|---:|---:|---:|
| Godot 4.8 default | 1.047945 | 0.000944 | 0.151945 | 0.001057 |
| Godot 4.8 at 240 fps | 0.040334 | 0.001206 | 0.013620 | 0.000396 |
| Blender 5.3.0 and 5.3.1 | 0.025288 | 0.001648 | 0.013611 | 0.000473 |

The GLBs had zero Khronos warnings or errors. The pivot runs also passed the original Tip, Rotor and scale checks. Scale error stayed below 0.0000011 per axis. USDZ and frozen poses use the ordinary exports. These measurements cover the generated Windmill scenes and the tested loaders only. They leave general-purpose path fidelity, editor-specific import optimizations and full Q03/Q04 qualification open.

### Integrated replay after the P16 freeze

The Release export extension was tested against both 5.3.0 and 5.3.1. Both runs reproduced the two ordinary Godot default failures before the pivot exports passed every sampled reader. Tests also exercised refusal without destination replacement. Enabling the option changes node paths. Existing code or rigs that depend on those paths should continue to use the ordinary profile and verify their import rates.

## Choosing a Godot delivery

**Keep node paths.** In the GLB export sheet choose Original paths. Export an embedded GLB and use the 240 Hz converter to make a new, self-contained Godot scene. The sheet can reveal the bundled Python script in Finder. Leave its GDScript companion beside it. With Python 3 and Godot installed, run this from the project checkout or substitute the full path to the bundled script.

```sh
python3 Scripts/Parity/godot_import.py Orbit.glb Orbit.scn
```

Use `--godot /path/to/Godot` for another installation. Open the resulting `.scn` directly in Godot. The script uses a temporary project and checks the packed scene after reopening it. A failed conversion leaves the destination untouched. External image and buffer references are rejected. The high-frequency bake increases the number of keys. Check your own clips, especially if your importer renames nodes.

**Use the default 30 Hz GLB loader.** Choose Godot 30 Hz pivots in the sheet, pass `--motion-pivots` to `macpoly export`, or set `motionPivots` to true in MCP `export_glb`. The preflight lists each changed root. The CLI JSON and MCP response include `motionPathChanges` with the MacPoly object UUID and the original and exported path components. For each descendant replace only the matching prefix and keep the remaining components. For example, `Tower/Panel` becomes `Tower_MotionPivot/Tower/Panel` when the exported prefix is `["Tower_MotionPivot", "Tower"]`. Use the reported names because a name conflict can add a suffix.

Ordinary GLB export stays unchanged. Extra translation keys alone cannot force a 30 Hz loader to retain a curved trajectory between its samples. The two delivery options above solve different constraints for supported clips. Ordinary Orbit and Follow Path GLBs still exceed the 0.1 mm limit with the default loader.

Run the pivot check above first, then check relocation of all three ordinary scenes in fresh Godot projects with no original GLBs present.

```sh
python3 Scripts/Parity/godot_replay.py --input .build/parity/check-pivots/ordinary/exports \
    --output .build/parity/check-native-scenes
```

### Artist replay

The Debug CLI and MCP produced identical pivot GLBs on both paths, including the same root mapping. Blender 5.3.0, Godot 4.8 at both rates and the Khronos validator passed the pivot examples. In the [native-scene replay](milestones/Artist-Godot.json), the original hierarchy survived across 5,824 poses. Worst Tower error was 0.040334 mm on Orbit and 0.013589 mm on Follow Path. The sample Windmill GLB has also been regenerated with the current exporter. Its old sparse rotation keys were accurate at six-frame intervals but produced up to 35.42 mm of Tip error on intermediate integer frames in Blender. The dense copy measured below 0.004 mm on every frame from 0 through 48.
