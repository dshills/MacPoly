# Dim daylight in MidCenturyLounge

This check uses the shipped 73-object interior. It isolates the sun and the window softbox in two successive edits, keeping both indoor lamps on. It measures the actual delivered image after each save.

Run from the repository root with a built CLI, Metal and FFmpeg. Use a fresh output directory.

```sh
python3 -B Scripts/Parity/challenge_lounge.py \
  .build/DerivedData/Build/Products/Debug/macpoly .build/lounge
```

One MCP session uses `light_edit` to reduce WindowSun from 11 to 1.375, calls `scene_save` with `saveCopy`, then reduces WindowSunSoftbox from 5.5 to 0.6875. A further request combining a green tint with negative intensity must fail. The second save must still report revision 2 with no trace of the tint.

Fresh MCP processes inspect all four lights on reopen. The reader also compares the entire scene JSON against the original with only the intended intensities changed. Every other payload file must match byte for byte. Copy manifests can differ. The original package and CLI must remain unchanged. The two saved projects, MCP replies, render receipts, PNGs and `report.json` remain in the output directory.

## First local run

The Debug CLI from `ee0c3f245` ran against the example on `8196e738a` on an M4 Pro. Editing, validation and reopening took 0.93 seconds. Three separate Metal invocations rendered frame 0 at 640 × 360, four samples per pixel and four bounces, with denoising off.

| Frame | Mean luma (0–255) | Drop from previous | Pixels darker by ≥1 | Wall seconds |
| --- | ---: | ---: | ---: | ---: |
| Original daylight | 106.99 | — | — | 6.07 |
| Sun reduced | 97.82 | 8.57% | 56.84% | 1.02 |
| Softbox also reduced | 66.63 | 31.89% | 95.73% | 1.20 |

FFmpeg decodes each PNG independently. The check applies Rec. 709 weights to the encoded RGB samples. Each step must reduce mean luma by more than 1% and darken more than 5% of pixels by at least one code value. Replaying an identical frame and reversing each pair both failed these checks.

The final frame was 37.73% darker overall. All three frames show visible sampling noise. This tests the direction of the lighting response and preservation of the scene. Physical illuminance, final-quality convergence, Cycles agreement, UI and scripting remain unverified. The single-run times include startup and may include shader compilation.

## Repeating a near-edge camera hit

On the M1 mini at 1600 × 900, pixel (706, 493), zero-based sample 5 alternated between two book surfaces even at one bounce without denoising. In 16 independent EXR captures the flat cover won ten times and the angled spine six. The object, cloth, depth and albedo matched. Twenty-two of the 53 channels varied. Deterministic Swift hashing did not remove the variation.

The two triangles start on the same directed edge. Both interior weights are below 0.001 and above 0.000001. The original interior comparison skipped both and the shared seam check expected reversed endpoints. The measured Metal depth was identical. Using the captured ray and vertices in double precision puts the angled spine 0.75134 micrometres closer. The primary hit comparison now handles that pair at equal reported depth in the same geometry. Reversed edges, masked layers, other instances and distinct depths retain their existing handling.

Run from the checkout with a built CLI and a free Metal GPU. The Swift command independently intersects the captured geometry. The Python probe uses a fresh process per EXR, checks the expected hit and compares all decoded words across the 17 × 17 crop. The tests cover a consistently wrong surface, changes away from the center, signed zero and a single path affecting multiple passes.

```sh
xcrun swift Scripts/Parity/reflections.swift
py=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
cli=.build/DerivedData/Build/Products/Release/macpoly
"$py" -B Scripts/Parity/challenge_lounge_seam_tests.py
"$py" -B Scripts/Parity/challenge_lounge_seam.py "$cli" .build/lounge-seam --launches 24
python3 -B Scripts/Parity/challenge_repeat.py "$cli" .build/lounge-full --scene Lounge
python3 -B Scripts/Parity/challenge_repeat.py "$cli" .build/lounge-raw --scene Lounge --no-denoise
```

The camera fix in `99d21904d` on the mini returned the nearer spine on 24 of 24 launches with identical decoded channels throughout the crop. A different CPU sample hit another material. CPU and Metal ray sequences need to be aligned before treating these as the same ray.

## Two intermittent paths after the camera fix

On the mini, the Release CLI built at `3c862665e` loaded a separate shader matching the published source (SHA-256 prefix `e57520579d6f`). The first 1600 × 900 raw pair matched. The denoised pair differed at eight pixels by one channel level. Both odd crops matched both full frames. Later independent captures found two raw differences before filtering. A matching pair alone is insufficient evidence of repeatability.

| Full-frame pixel | Sample, zero-based | First varying bounce limit | Evidence |
| --- | ---: | ---: | --- |
| (850, 660) | 1 | 4 | Four bright and four dark captures at four bounces. Glossy and Indirect varied. The first three bounce limits were stable. |
| (840, 615) | 10 | 3 | WineGlass_R, LeadCrystal. Three bright and three dark captures at three bounces, four of each at six. Only Transmission, Indirect and Combined RGB varied. |

At (850, 660), Metal reported the same distance for primitives 1627 and 1633. Independent double-precision plane intersections in `reflections.swift` put 1627 nearer by 1.04926 × 10⁻⁷ m. Both hits were interior. Only 1627 carried a coplanar overlap mark. At (840, 615), samples 0–9 and 11–15 each repeated eight times. The two-bounce result for sample 10 was stable. At higher limits the first surface, depth, normal and direct light stayed fixed. The transmission event is traced below.

The optional probe checks repeatability only. It compares decoded words within a run and records changed channel counts and full-frame coordinates in `report.json` before failing on a mismatch. The default book probe also checks the geometric answer. Use fresh directories for each limit.

```sh
"$py" -B Scripts/Parity/challenge_lounge_seam.py "$cli" .build/lounge-reflection --launches 12 --probe 850 660 1 4
"$py" -B Scripts/Parity/challenge_lounge_seam.py "$cli" .build/lounge-glass --launches 8 --probe 840 615 10 3
```

## M4 comparison

With the tracked Debug CLI at `e1e86bde2` (binary SHA-256 prefix `2d47039a63e0`), the book check passed six launches. The reflection repeated 12 times at four bounces and 12 times at six. At the wine glass, sample 10 repeated six times at two bounces and eight times each at three and six. All 53 channels at all 289 pixels matched within each group. The center IDs were 57 and 24. At both higher limits, the M4 returned linear RGB (0.138989, 0.187826, 0.211684), distinct from either mini cluster. Identical sample indices and first-surface IDs do not establish identical secondary rays across devices. Capture those rays before assigning a correct color.

## Following the ray through the wine glass

At (840, 615), sample 10, both M1 mini paths hit WineGlass_R primitives 787 and 1359 first. The next ray had the same origin, direction, RNG state and throughput. The differing hit was on a separate object (ID 36, material 16). Primitives 6 and 28 shared a directed edge. Both had interior weights in (0.000001, 0.001] and the hardware reported depth bits `0x403ba2a5` for both. The independent plane calculation places 6 nearer by 2.93915 × 10⁻⁷ m. Its rounded depth is `0x403ba2a3`.

The ray still had its within flag set. Both the row and wavefront paths now compare equal-depth, same-direction edge layers for that case. The search skips portal crossings, subsequent mask steps, alpha materials, marked overlaps, exact seams and rays outside the narrow edge band. Reversed edges retain their existing behavior. The Metal checkpoint revision changes for regular and temporal tiles.

The mini loaded shader `3b97c93cf494` alongside its existing Release CLI at `3c862665e`. The three- and six-bounce probes each matched primitive 6 across 12 launches, all 53 channels. Center RGB was (0.179279, 0.220805, 0.238066). A separate instrumented copy retained all seven starts on 6 and redirected all three starts on 28 to 6. Four book controls also passed. This independently settles the nearer surface for the captured M1 ray. Other devices may have different incoming rays.

Two warm 1600 × 900 raw sequences used 16 samples, six bounces and 256-pixel tiles. A is the camera fix, B adds the directed transmission check. ABBA wall times were 18.481, 18.856, 18.853 and 18.417 s. BAAB took 18.726, 18.400, 18.455 and 18.767 s. The means were 18.438 s for A and 18.800 s for B (+1.96% wall and +2.15% tracing). The higher-cost mixed-interior experiment below remains excluded.

The first B pair differed by one green level at (850, 660). The second B pair was byte-identical. The B denoised pair differed at eight pixels by at most one level. Raw 17 × 17 EXRs around those denoised differences found two more paths. AreaRug / Wool at (1114, 795) varied at sample 8 and WallPrint / Paper at (1301, 215) at sample 3. Only Combined, Diffuse and Indirect RGB differed. In each crop the varying sample divided by 16 explained the 16-sample change within 3.06 × 10⁻⁷. Full-frame repeatability remains open.

On the M4 Pro the rebuilt Debug CLI repeated the wine crop at six bounces eight times with identical decoded channels and unchanged RGB (0.138989, 0.187826, 0.211684). The independent depth calculation verifies the M1 path only. Cross-device appearance remains open.

## Cost of comparing every eligible interior hit

The experimental shader (`94a1dcb641cf`) passed four captures at each known book and reflection location on the mini. One full pair still differed by 32 pixels denoised (peak 3/255) and one pixel raw (peak 2/255 at the wine glass). After a warm-up per shader, the mini ran four raw renders in the order below, with 16 samples, six bounces and 256-pixel tiles.

| Shader | Wall seconds | Trace seconds |
| --- | ---: | ---: |
| Camera fix | 18.367 | 18.131 |
| Experiment | 22.449 | 22.175 |
| Experiment | 22.399 | 22.151 |
| Camera fix | 18.452 | 18.226 |

Both within-shader pairs matched in this run. The cross-shader difference was one green level at (850, 660). Mean wall time rose from 18.410 s to 22.424 s (+21.8%). The experiment remains unpublished. A narrower approach must consider both possible starting faces in both row and wavefront tracing, while avoiding a second traversal for unrelated rays.

## Replaying both sides of a reflected crossing

The captured ray and throughput agreed up to the disputed surface. The rug ray reached a shared directed edge without a transmission flag. The print and tabletop rays each reached two triangle interiors with the same rounded depth, one marked for coplanar stacks and one unmarked. The nearer triangle belongs to a different class in each shot, so prioritizing either class would be wrong.

| Pixel | Sample start | Nearer primitive | Other primitive | Depth gap |
| --- | ---: | ---: | ---: | ---: |
| Tabletop (850, 660) | 1 | 1627 | 1633 | 0.105 µm |
| Area rug (1114, 795) | 8 | 6 | 28 | 0.128 µm |
| Wall print (1301, 215) | 3 | 1473 | 1451 | 0.379 µm |

Run the double-precision plane checks independently of Metal. The launch checks below require exact agreement across the 17 × 17 crop in all 53 channels. They test repeatability. The mini also compared the center with forced near-hit captures.

```sh
xcrun swift Scripts/Parity/reflections.swift
"$py" -B Scripts/Parity/challenge_lounge_seam.py "$cli" .build/lounge-rug --launches 6 --probe 1114 795 8 6
"$py" -B Scripts/Parity/challenge_lounge_seam.py "$cli" .build/lounge-print --launches 6 --probe 1301 215 3 6
"$py" -B Scripts/Parity/challenge_lounge_seam.py "$cli" .build/lounge-table --launches 6 --probe 850 660 1 6
"$py" -B Scripts/Parity/challenge_lounge_seam.py "$cli" .build/lounge-glass-six --launches 6 --probe 840 615 10 6
```

The CPU retains stack membership and adds a separate bit for potential crossings on both sides. Dense parts fall back to broad replay. The shader compares only a single eligible pair in the same instance and slot at identical float depth, with both interiors away from the edge. The forced-seed test exercises the actual row and wavefront paths. Its first run caught a wavefront specialization that queued the rays but skipped the comparison.

On M4 Pro at `f4740d321`, six launches at each of the five locations repeated exactly. On the M1 mini, the interleaved Release candidate with shader `7e598a386676` matched 40 of 40 near-hit controls and repeated all three raw frames and both denoised frames. The preceding glass fix varied by one green level at the tabletop. At 1600 × 900, 16 samples and six bounces, the two warm pairs averaged 18.902 s for the glass fix and 21.460 s with the crossing masks (+13.5%). This is a cost, even though the earlier broad replay experiment cost more. The timing baselines differ.

The combined shader `64a980c9846e` adds calibrated variance and requires the second triangle's candidate bit as well. All 20 mini checks matched the nearer-hit controls. An experiment that moved the two query helpers out of line changed 13,793 pixels in the warm-up. It was rejected.

On the mini the combined shader used a Release host based on `3c862665e` with the interleaved CPU masks (CLI `36224008`). The full three raw and two denoised PNGs matched the corresponding corrected controls byte for byte. Warm raw mean wall and tracing times were 21.527 and 21.244 s. The denoised frames took 34.486 and 28.032 s. The rejected experiment repeated the same 13,793 changed pixels and averaged 21.678 s. These checks isolate the shader and mask on M1. They do not qualify a complete application build on that machine.

## Sharing the secondary ray query

At `0647f9cdc`, directed-edge and mixed-interior checks share one query site. Each ray passes through at most one of those two checks. The row and wavefront paths still exclude prior portal crossings and later alpha sheets. Rays inside a surface still use only the directed-edge rule.

On the mini, two warmed raw 1600 × 900 trials in reverse order averaged 21.650 s with the previous shader and 19.719 s with shared traversal (−8.92%). Tracing took 19.468 and 19.443 s. All 20 forced-reference probes and the raw and denoised repeats matched. This used the retained interleaved Release host with shader `40632cbc59c0`. Simply removing the interior check had changed the tabletop by one green level in a warm-up and was rejected.

M4 Pro full-frame raw checks matched decoded pixels on Lounge, Watch and Hypercar. Timing varied with load and warm-up. The M1 improvement is specific to this shot and device.

## Avoiding replay on flat walls

The mixed-hit mask now checks a narrower condition for triangles lying in exactly the same axis-aligned plane. It projects their inset interiors on perpendiculars to both triangles' edges. A separation must exceed projected rounding allowances plus 0.0005 local units to skip the pair. Tilted pairs, close margins and pairs beyond the refinement budget keep the broad-phase decision.

For the 111,288-triangle neutral Lounge, an independent mask calculation agreed on every triangle. Only six BackWall triangles lost their mixed flags. The two DriedGrass pairs still qualify for replay. Estimated primary camera coverage dropped from 78,688 to 8,925 pixels out of 448,000. That projection estimates mask coverage, not the number of indirect rays saved.

On the M1 mini, two warm raw pairs at 1600 × 900 and 16 samples ran in reverse order against the previous shared query. Mean wall time fell from 19.848 s to 19.340 s (2.56%). Mean tracing time fell from 19.581 s to 19.081 s. Both runs favored the refinement. Raw pixels, warm-ups and 20 nearer-hit captures across 53 channels matched. This measurement used the row kernel with the same shader (`40632cbc`) on both builds. Wavefront timing remains unverified. The earlier 8.92% and this 2.56% come from separate comparisons.

The M4 Pro repeated all five Lounge locations three times and checked two Watch and six Hypercar rays. Raw full frames on all three scenes matched the earlier controls.
