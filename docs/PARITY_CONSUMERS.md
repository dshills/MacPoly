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
