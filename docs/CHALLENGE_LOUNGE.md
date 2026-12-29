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

At (850, 660), Metal reported the same distance for primitives 1627 and 1633. Independent double-precision plane intersections in `reflections.swift` put 1627 nearer by 1.04926 × 10⁻⁷ m. Both hits were interior. Only 1627 carried a coplanar overlap mark. At (840, 615), samples 0–9 and 11–15 each repeated eight times. The two-bounce result for sample 10 was stable. At higher limits the first surface, depth, normal and direct light stayed fixed. The precise transmission event remains unknown.

The optional probe checks repeatability only. It compares decoded words within a run and records changed channel counts and full-frame coordinates in `report.json` before failing on a mismatch. The default book probe also checks the geometric answer. Use fresh directories for each limit.

```sh
"$py" -B Scripts/Parity/challenge_lounge_seam.py "$cli" .build/lounge-reflection --launches 12 --probe 850 660 1 4
"$py" -B Scripts/Parity/challenge_lounge_seam.py "$cli" .build/lounge-glass --launches 8 --probe 840 615 10 3
```

## M4 comparison

With the tracked Debug CLI at `e1e86bde2` (binary SHA-256 prefix `2d47039a63e0`), the book check passed six launches. The reflection repeated 12 times at four bounces and 12 times at six. At the wine glass, sample 10 repeated six times at two bounces and eight times each at three and six. All 53 channels at all 289 pixels matched within each group. The center IDs were 57 and 24. At both higher limits, the M4 returned linear RGB (0.138989, 0.187826, 0.211684), distinct from either mini cluster. Identical sample indices and first-surface IDs do not establish identical secondary rays across devices. Capture those rays before assigning a correct color.

## Cost of comparing every eligible interior hit

The experimental shader (`94a1dcb641cf`) passed four captures at each known book and reflection location on the mini. One full pair still differed by 32 pixels denoised (peak 3/255) and one pixel raw (peak 2/255 at the wine glass). After a warm-up per shader, the mini ran four raw renders in the order below, with 16 samples, six bounces and 256-pixel tiles.

| Shader | Wall seconds | Trace seconds |
| --- | ---: | ---: |
| Camera fix | 18.367 | 18.131 |
| Experiment | 22.449 | 22.175 |
| Experiment | 22.399 | 22.151 |
| Camera fix | 18.452 | 18.226 |

Both within-shader pairs matched in this run. The cross-shader difference was one green level at (850, 660). Mean wall time rose from 18.410 s to 22.424 s (+21.8%). The experiment remains unpublished. A narrower approach must consider both possible starting faces in both row and wavefront tracing, while avoiding a second traversal for unrelated rays.
