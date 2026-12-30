# Character challenge · animated costume handoff

Can a Blender artist reopen the delivered character, switch from idle to wave with the fitted hair and pleated skirt following the pose, and return an edited wave to MacPoly?

Build the MacPolyCLI scheme from the tracked Xcode project and run the probe with the matching libraries. The script defaults to Debug products in this checkout. Use `PRODUCTS` for a different products directory and `BLENDER` for a different Blender executable.

```sh
bash Scripts/Parity/challenge_character.sh
```

Each run creates a fresh directory under `.build` and prints its path. Keep the recipe, project, GLB, Blender file, `native.json`, `consumer.json` and exit status together. The consumer writes measurements before applying its motion thresholds so a failed trial can be inspected. A zero exit status is required.

## Independent checks

The [native probe](../Scripts/Parity/challenge_character.swift) edits the public Mira preset to 1.79 m with a pleated skirt, teeth and a partially open jaw. It checks recipe equality, saves and reopens the project, verifies its semantic hash, then records the solved motion before export. The [Blender probe](../Scripts/Parity/challenge_character_blender.py) imports the GLB with auto-execution and networking disabled, writes a Blender project, clears the scene and reopens that project.

The receiver selects the matching action slots at 30 fps. It converts Z-up coordinates back to Y-up and checks each joint head at every integer frame including terminal keys. Each clip must move at least one joint by more than 1 mm. For each clip, the probe also tracks 64 bind points on each of the hair and skirt at the start, quarter and midpoint. Every Blender vertex matching a bind point within 0.01 mm must follow the native pose, including seam splits. Both head and surface positions must agree within 0.1 mm.

## First observation

M4 Pro, native libraries from `ee0c3f245` in Debug, Blender 5.3.0. These single-run timings exclude compilation and process startup. They are diagnostic.

Figure generation took 12.778 s. Native save and reopen took 1.364 s. Native evaluation took 1.923 s. GLB delivery including MacPoly's reimport audit took 4.472 s. Blender imported in 0.472 s, saved and reopened in 0.198 s, and measured the poses and materials in 0.529 s.

| Action | Frames | Joint positions | Maximum head error | Hair and skirt matches | Maximum surface error |
| --- | ---: | ---: | ---: | ---: | ---: |
| Mira Idle | 73 | 4,161 | 0.000522 mm | 1,572 | 0.000357 mm |
| Mira Wave | 81 | 4,617 | 0.000610 mm | 1,572 | 0.000235 mm |

All three skins had normalized weights within 0.00001. All 24 used base RGB factors agreed within 0.00001. A separate negative control shifted the expected hips by 10 mm at wave frame 40 in a disposable copy. The receiver reported a 10 mm discrepancy and exited with failure.

## Blender wrist edit and return

The Blender probe writes an unedited `Control.glb` from the reopened scene, then turns the right wrist around world Z during the Wave action. Nine quaternion keys at frames 36–44 ramp up and back down in 4° steps, peaking at 20° on frame 40. Both exports use the complete actions, with animation optimization disabled. The edit lives in `Edited.glb`. The original `Mira.blend` stays unchanged.

The [return probe](../Scripts/Parity/challenge_character_return.swift) reads both exports with the standard GLB importer and saves and reopens `Edited.macpoly` with a semantic hash check. It compares the joint hierarchy and both clip ranges including terminal frames at 30 fps. The expected turn is calculated directly from the original MacPoly joint positions around the original wrist and world Y. Every edited and unchanged head position must agree within 0.1 mm. The control must miss the intended turn by more than 1 mm while matching the original pose.

`Control.json` and `Edited.json` record the measurements. The probe checks normalized weights at every returned vertex. It also compares named joint influences on 64 bind points per skin, using the closest weight match among split vertices within 0.01 mm. Blender 5.3's glTF exporter discards influences at or below 0.0001. The probe reports drift against the source separately and requires agreement with the renormalized remaining weights within 0.00001. The skin reports must match across exports.

The first Blender 5.3.0 return moved finger joints by up to 27.925 mm. The worst discrepancy was 0.000987 mm over 153 edited positions and 0.001512 mm over 8,625 unchanged positions. The unedited control missed the turn by 27.924 mm. Both actions kept their names and timing. All 55,262 returned vertices had normalized weights. The largest measured weight drift was 0.00001338 on the skirt in both exports, with a residual below 0.00000003 after accounting for Blender’s cutoff. The importer emitted no warnings. Blender renamed the body object to `Mira.001` while retaining the mesh name `Mira`.

## Foot contact through the wrist edit

Run the [shoe contact check](../Scripts/Parity/challenge_character_contact.py) on the evidence folder printed by the character challenge. Replace the example path below and choose a fresh JSON output. The three input GLBs stay read-only.

```sh
evidence=.build/character.XXXXXX
OPENBLAS_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 \
  "${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}" \
  -b -t 2 --factory-startup --offline-mode --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/challenge_character_contact.py -- "$evidence" .build/contact.json
```

The check assumes the Idle and Wave poses should keep both feet planted on the flat Z=0 plane in Blender. It uses the evaluated shoe surfaces. At bind time it identifies sole vertices within 0.1 mm of the floor, requiring both heel and toe coverage. It follows those same points relative to frame zero at whole and half frames, including terminal keys. This catches sliding even if a different point becomes the lowest. It also measures the lowest point of each entire shoe. Between files it matches sole points by bind position in both directions within 0.01 mm. Horizontal slip, vertical drift, absolute floor distance of the lowest point and between-file sole displacement must each stay within 0.1 mm.

Blender 5.3.0 evaluated 145 Idle poses and 161 Wave poses per file, 918 across the original and both returns. Each foot supplied 119 sole points. The first run gave these maxima across both feet and all three GLBs.

| Action | Horizontal slip | Below floor at whole frames | Below floor including half frames | Original to edited sole distance |
| --- | ---: | ---: | ---: | ---: |
| Idle | 0.000287 mm | 0.000505 mm | 0.001012 mm | 0.000397 mm |
| Wave | 0.003958 mm | 0.000649 mm | 0.024588 mm | 0.000480 mm |

The deepest floor crossing occurred at Wave frame 2.5, before the wrist edit. It measured 0.024568 mm in the original and 0.024588 mm in both returns. The edited and control soles matched exactly at the sampled times while the right fingertip changed by 9.035 mm at frame 40. A temporary 10 mm lateral translation of the left foot at that frame failed the contact criterion as intended, measuring 10.00014 mm of slip with the right foot still planted. A separate trial substituting the control export for the edited file failed the wrist check.

## Native contact after reopening the return

Run the [native contact probe](../Scripts/Parity/challenge_character_native_contact.sh) against the same evidence directory. This separate check requires Debug libraries with testability enabled. Use `PRODUCTS` as above to select a different build.

```sh
bash Scripts/Parity/challenge_character_native_contact.sh "$evidence"
```

The [Swift check](../Scripts/Parity/challenge_character_native_contact.swift) opens `Mira.macpoly` and `Edited.macpoly` read-only and writes `contact.json` to a fresh directory under `.build`. It identifies shoe faces by material, evaluates the full-quality native mesh after shape keys and skinning, and measures world positions before modifiers. It applies the same 0.1 mm contact criteria in Y-up coordinates and matches bind positions in both directions. The right fingertip must move by more than 1 mm between the two projects at Wave frame 40, confirming a changed pose. A second evaluation offsets only the returned left foot by 10 mm in world X, converted to its parent’s coordinates. The left shoe must fail the slip check and the right shoe must remain planted. This negative control changes only an in-memory pose.

**Open failure.** The first native run on `37b0ace22` exceeded the limit in the original Wave and in the source-to-return comparison. This manual diagnostic writes its measurements before exiting with status 1. Preserve that failure until the original motion and comparison pass. Each package supplied 119 sole points per foot over 306 poses.

| Action | Original slip | Returned slip | Largest sole difference at whole frames | Largest difference including half frames |
| --- | ---: | ---: | ---: | ---: |
| Idle | 0.014484 mm | 0.000224 mm | 0.000438 mm | 0.014485 mm at 18.5 |
| Wave | 0.128055 mm | 0.003943 mm | 0.000460 mm | 0.261307 mm at 0.5 |

Both projects pass contact at every whole frame, with at most 0.000318 mm vertical drift. The probe also imports the unedited Blender return, `Control.glb`. Its soles matched the reopened edit exactly at Wave frames 0, 0.5, 2.5, 3.5 and 40.

Wave reached 0.224484 mm of vertical drift on the original left shoe. Its deepest floor crossing was 0.134273 mm at frame 3.5. The reopened return reached only 0.024438 mm below the floor at frame 2.5. The fingertip moved 9.035 mm at frame 40. The negative control measured 10.000064 mm of left slip with 0.000135 mm on the right.

The original rig has foot IK, cubic Hermite hip translation and linear foot rotation keys. The sampled GLBs have no live IK. At frame 3.5 the original left ankle stayed fixed while the toe joint dropped 0.07418 mm from its starting height. The probe repeats Wave with only the in-memory hip translation replaced by the midpoint of adjacent keys at each half frame. With rotations and IK unchanged, peak vertical drift fell to 0.020535 mm and peak slip to 0.011114 mm. This implicates the interaction between hip interpolation and the foot solve. The alternative pose never substitutes for the original in the acceptance checks.

These generated standing clips leave walking, captured motion, continuous time between samples, contact forces and uneven ground unverified.

## Isolating the Wave contact failure

Run the [foot rotation experiment](../Scripts/Parity/challenge_mira_plant.sh) with the same Debug libraries and character evidence folder.

```sh
bash Scripts/Parity/challenge_mira_plant.sh "$evidence"
```

The [experiment](../Scripts/Parity/challenge_mira_plant.swift) reads `Mira.macpoly` and its original sampled export `Mira.glb` before the Blender edit. The comparison uses MacPoly’s own GLB reader. A fresh `.build` folder holds `plant.json` and a disposable `Wave-midpoints.macpoly`. An exit status of 1 still flags the original failure. The experiment changes no product defaults or source project.

At 80 half frames the probe separately replaces hip translation channels with their linear midpoints, then tests a different pose with just the two foot IK constraints removed. All trials use the original frame-zero sole as the reference. Each row reports the peak across both shoes.

| Temporary change | Horizontal slip | Vertical drift | Distance from sampled GLB |
| --- | ---: | ---: | ---: |
| Linear hip X | 0.113629 mm | 0.222795 mm | 0.252700 mm |
| Linear hip Y | 0.031120 mm | 0.021482 mm | 0.039364 mm |
| Linear hip XYZ | 0.011114 mm | 0.020535 mm | 0.033722 mm |
| Foot IK off | 0.190928 mm | 0.240945 mm | 0.310206 mm |

Vertical hip interpolation accounts for most of the discrepancy in this clip. The original hip translation uses cubic Hermite tangents. At frame 0.5 the curve lies 0.24485 mm above the straight midpoint, calculated from the outgoing and incoming Y slopes using their difference divided by eight times the frame rate. The foot rotations interpolate linearly between authored orientations as the shin follows the IK solve. Removing the foot constraints increases ankle movement to 0.30736 mm. The discrepancy already exists before any Blender round trip.

For a bounded test of planted feet, the probe preserves the hip curve and adds only one rotation key per foot between adjacent Wave frames. It transforms the starting world orientation back through the solved shin at each midpoint. After saving and reopening the copy, the probe removes the 160 additions in memory and requires exact equality with the original clip.

On `81e3aa67e`, the experiment sampled 238 sole vertices at 641 times through frame 80 in eighth-frame increments. The candidate passed the 0.1 mm limit. The original still failed it.

| Wave | Horizontal slip | Vertical drift | Distance from sampled GLB |
| --- | ---: | ---: | ---: |
| Original project | 0.128055 mm | 0.224484 mm | 0.261404 mm at frame 0.5 |
| Reopened midpoint copy | 0.041771 mm | 0.073954 mm | 0.087445 mm at frame 0.25 |
| Original sampled GLB | 0.003904 mm | 0.024472 mm | Reference |

The check computes linear blend skinning separately from MacPoly’s full mesh evaluation. It cross-checks the entire source and candidate sole sets at all 321 quarter frames and the sampled GLB at six times. The largest disagreement was 0.00000568 mm. Whole-frame sole positions and all 55 joint heads outside the toes stayed unchanged at their checked times.

This experiment assumes two continuously planted feet. It does not establish a general correction for walking, heel lifts, new rigs or uneven ground. This first comparison uses the original pre-edit GLB. The native return check retains its original failure.

## Re-exporting the midpoint copy

Pass the disposable project from the previous experiment as a second argument. The one-argument command keeps its original failure. This separate test verifies the behavior of the sampled delivery.

```sh
copy=.build/mira-plant.XXXXXX/Wave-midpoints.macpoly
bash Scripts/Parity/challenge_mira_plant.sh "$evidence" "$copy"
```

The test verifies that stripping the half-frame keys in memory restores the source semantic hash. It exports the unchanged copy, imports the resulting GLB, saves and reopens a new `Reopened.macpoly` and checks its semantic hash. The fresh output directory also contains the GLB, `delivery.txt`, `return.json` and `times.json`. The [independent timing reader](../Scripts/Parity/challenge_mira_times.py) reads the GLB binary animation samples directly.

On `0647f9cdc` the output matched the original 5,590,356 bytes exactly. Each foot retained 81 Wave rotation samples and 73 Idle samples at 30 fps, including the terminal poses. All 57 joint heads and all 238 sole points matched the original GLB across 641 evaluated Wave times. The returned soles slipped at most 0.003904 mm and drifted vertically by at most 0.024473 mm. The largest difference from the corrected native copy was 0.087445 mm at frame 0.25, below the 0.1 mm limit. The native mesh cross-check at seven times differed from the independent skin calculation by at most 0.00000568 mm.

**The extra keys affect native playback only.** In two disposable exports, the probe tilts one foot by 4° on a single key. At frame 0.5 this moved the native sole by 15.036 mm and left the GLB byte-identical. At frame 1 it changed the GLB and moved the reimported sole by more than 1 mm. The timing reader also rejected a GLB timestamp changed to half a frame in memory. Byte equality here records the current whole-frame sampling behavior. Preserving a future intentional subframe edit will require revisiting this expectation.

The pass applies to the standing Wave copy and its sampled GLB. It does not resolve the original subframe failure or prove that arbitrary subframe edits survive delivery.

## Doubling Wave's sample rate on a disposable copy

Run the [60 fps experiment](../Scripts/Parity/challenge_mira_double.swift) using the same two paths as the re-export check. This optional diagnostic leaves both projects and the 30 fps tests intact.

```sh
bash Scripts/Parity/challenge_mira_plant.sh "$evidence" "$copy" --double
```

The probe uses the native document reducer to change only Wave from frames 0–80 at 30 fps to 0–160 at 60 fps. It requires the same key ticks and the same last sample at 8/3 seconds. Idle stays at 30 fps through its terminal sample at 2.4 seconds. These durations measure the first-to-last key span. A player that holds the inclusive final frame for a whole frame period would end Wave 1/60 second earlier at the higher rate. Playback in such a player is unverified.

The probe saves and reopens the 60 fps project, exports it to GLB, imports it and reopens the resulting native package. A refusal check requires the reducer to reject 121 fps. All outputs, including `double.json` and `times.json`, go into a fresh directory under `.build`.

On `7073d3478` the source sole positions stayed unchanged across all 641 samples. After GLB delivery, peak horizontal slip was 0.017076 mm, vertical drift was 0.009765 mm, and maximum distance to the native copy was 0.085091 mm. All passed the 0.1 mm threshold. At the 161 key times the largest joint-head error was 0.000076 mm. The unmodified 60 fps GLB occupied 5,743,996 bytes, up from 5,590,356 at 30 fps.

The independent binary reader found 161 Wave rotation keys per foot and 73 Idle keys. All original whole-frame foot orientations agreed within 0.000003°. In two additional exports the probe deliberately changed only the left foot at one key.

| Tilt time | Recovered rotation | Recovered sole movement | Error from intended sole pose |
| --- | ---: | ---: | ---: |
| 1/60 s | 3.999998° | 15.035871 mm | 0.000021 mm |
| 1/30 s | 4.000000° | 15.035880 mm | 0.000025 mm |

Each tilted export also included one intermediate left-foot rotation key halfway to the next sample. The reader checks its timestamp and angle. The same half-frame tilt was lost in the 30 fps export. This test supports a 60 fps copy for edits on the half-frame grid. It leaves production defaults unchanged and does not establish preservation of arbitrary subframes or fix the original Wave contact failure.

## Remaining production work

The delivery report flags loss of editable rig controls, skin scattering, studio environment lighting and stylized shading. Motion travels as sampled keys. This fixture uses modeled hair. Final strand appearance, facial motion, cloth collisions, bone twist about the joint axis, full surface coverage and return edits beyond this wrist turn remain unverified. This CPU handoff does not test an artist session, MCP, scripting or a rendered sequence.
