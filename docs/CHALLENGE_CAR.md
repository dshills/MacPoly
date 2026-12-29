# Automotive challenge · Hypercar on rollers

In a clean checkout with a built MacPolyCLI and Blender installed, run the following command with a new output directory.

```sh
python3 -B Scripts/Parity/challenge_car.py .build/DerivedData/Build/Products/Debug/macpoly .build/car-run
```

The [driver](../Scripts/Parity/challenge_car.py) starts with the corrected Hypercar Studio Reveal. It uses MCP to add five rotation keys per wheel at 24 fps, saves a new project, then reopens it in a fresh process. One full revolution about world X takes one second. The four brake assemblies must remain stationary. All original mesh and material files must remain byte-identical in the new project. The script also checks the source and delivered project's contents after export.

The CLI must reject an unapproved export without writing a file. For this disposable test alone, the script explicitly allows the loss of lighting and materials. [Blender](../Scripts/Parity/challenge_car_blender.py) imports the resulting GLB offline. At every frame from 0 through 24 inclusive, each application's eight world matrices are checked against the analytic rotations, scales and hub centers within 0.00001 in matrix norm. The probe also checks mesh object names, wheel and brake triangle counts, material assignments, shared meshes and selected Principled factors.

## First run

At `ee0c3f245` on M4 Pro, the Debug CLI took 0.305 s for authoring and save, 0.634 s for reopen and 200 evaluations, and 0.761 s for approved export. These times include CLI launches. Blender 5.3.0 took 0.303 s for import, excluding launch. One run under background load establishes a baseline only.

All 39 mesh objects arrived. Each set of four wheels and four brakes retained its own shared mesh. The largest matrix errors were 1.35 × 10⁻¹⁵ in MacPoly and 2.11 × 10⁻⁶ in Blender. The first export requested only lighting approval, yet the carbon weave on ForgedCarbonAero and hexagonal pattern on IntakeMesh arrived as plain materials. The GLB had no textures. The delivery is incomplete for appearance.

Read `report.json` for observed losses and timings, `denied.json` and `approved.json` for approvals, and `native.json` and `blender.json` for the sampled matrices. A successful probe measures delivery and identifies plain materials. It does not certify rendered appearance, lighting reconstruction, motion blur or reciprocal Blender editing.

## Delivering the surface patterns

GLB preflight now lists the materials whose procedural patterns it will omit. For the unbaked car, approving lighting alone must leave the destination untouched. Approving both `lighting` and `materials` intentionally produces plain PBR materials for the two patterned surfaces. The expected status for that route in `report.json` is `reported loss`.

For a textured delivery, work on a copy. In MCP, run `texture_set` with `{"objects":["Intakes"],"size":512,"padding":2,"name":"AtlasIntakes"}`, then `scene_save` to a new package. The following check isolates the baked part because other car parts still use live patterns.

```sh
.build/DerivedData/Build/Products/Debug/macpoly export .build/Intakes.macpoly \
  --object Intakes --format glb --output .build/Intakes.glb --allow-loss lighting --json
```

The Intakes test produced two sets of 512 × 512 images. Blender read 104 distinct RGB values in one color map and 82 in the other. All four color and packed surface images matched the saved PNG bytes. Both normal maps matched every decoded RGB pixel after accounting for the reversed green channel in glTF. This isolates texture transport on one part. The next check covers the complete car.

## Full-car delivery

Run the [bake challenge](../Scripts/Parity/challenge_car_bake.py) in a fresh output directory.

```sh
python3 -B Scripts/Parity/challenge_car_bake.py .build/DerivedData/Build/Products/Debug/macpoly .build/car-bake
```

The driver keeps an editable control in `unbaked/Roll.macpoly` and writes a separate `Roll.macpoly` for delivery. The control must refuse export with only lighting approved. A direct six-part bake initially failed on Underside. The driver therefore calls MCP `uv_unwrap_and_pack` on that object before `texture_set`. It selects every mesh using either procedural material. After reopening the baked copy, only lighting loss is allowed. The final car is `Roll.glb` in the output root.

The [offline reader](../Scripts/Parity/challenge_car_bake_blender.py) matches the six parts’ triangles by local vertex coordinates and winding. It follows the imported shader connections, checks texture pixels against the native PNGs and samples the base color at each originally patterned triangle’s UV centroid. Metallic values must match the original material within half an 8-bit step and clearcoat weights within 0.00001. It also repeats the motion checks. See `control.json`, `bake.json`, `approved.json`, `textures.json` and `report.json` for the measurements.

On `558da3c45`, Debug on M4 Pro took 8.52 s to unwrap, bake and save, then 2.10 s to reopen and export. Blender 5.3.0 took 0.72 s to import the 8,247,952-byte GLB. A second run took 10.36 s, 0.86 s and 0.21 s respectively and produced a byte-identical GLB. Both runs used the same CLI under varying background load. All 39 mesh objects arrived. Three texture sets carried eight images, six at 1024 × 1024 and two at 128 × 128. The 10,220 patterned triangles sampled 51 to 66 distinct RGB values per part and source material.

This delivery retains motion and varied surface textures at the tested scale. The GLB alone still omits the five area lights and environment. Scaling the baked parts stretches their patterns. The probe does not establish equivalent shading under relighting or judge the weave at close range.

## Lit Blender delivery

The [lighting driver](../Scripts/Parity/challenge_car_lights.py) combines the baked car with the light and world settings from the tracked Hypercar example. Run it after the full-car delivery with a fresh output directory.

```sh
python3 -B Scripts/Parity/challenge_car_lights.py .build/car-bake/Roll.glb .build/car-lit
```

Open `Roll.blend` for the editable five-panel setup with eight packed textures and frames 0–24 at 24 fps. The [Blender script](../Scripts/Parity/challenge_car_lights_blender.py) reopens it offline in a fresh process, checks all light transforms, camera pose and framing, mesh count and quarter turns on the four wheels. It renders `Preview.png` at 640 × 360 with 24 CPU Cycles samples and CPU denoising. Those preview settings apply only after reopening. The saved project remains 1920 × 1080.

This particular package uses the [CPU tracer’s](../Sources/PolyMetal/CPUPathTracer.swift) uncalibrated light units. Each panel emits the authored intensity per square meter. Normalized rectangular lights in Blender use power equal to π × width × height × intensity. The uniform studio world has no HDR image to rotate. Camera rays see the full background color and indirect rays see one tenth.

The independent check isolates a copy of each reopened lamp above a white diffuse card at 5 m. It compares scene-linear RGB against intensity times the projected solid angle of the rectangle divided by π. Each measurement averages a 4 × 4 EXR at 1024 samples per pixel without denoising. The maximum permitted channel error is 0.5%. Camera and mirror probes check the world separately within 0.1%.

On `9382d5690` with Blender 5.3.0, the largest light transform column error was 5.59 × 10⁻⁷. The worst panel channel differed by 0.085%. Using the overhead intensity directly as watts in a negative control underlit the card by 95.79%. The run took 1.12 s to create the file and 9.89 s to reopen, preview and verify, including process starts. See `report.json` for measurements and input hashes.

This reconstructs one known setup using the native source. A standalone GLB has insufficient data to recover these lights. Native postprocessing such as bloom and vignette is not reproduced. The measurements do not establish agreement for the full rendered image or for calibrated light units.

## Where the neutral benchmark stops converging

This separate 800 × 560 control gives all 39 objects one neutral metal material. It excludes the production car’s paint and baked patterns. The [analysis](../Scripts/Parity/challenge_car_convergence.py) reads the original paired controls and the higher sample counts collected by [challenge_quality.py](../Scripts/Parity/challenge_quality.py). Supply the two original `pair-Hypercar` directories so their absolute receipt paths remain valid.

```sh
PY=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
"$PY" -B Scripts/Parity/challenge_car_convergence_tests.py
"$PY" -B Scripts/Parity/challenge_car_convergence.py \
  "$ORIGINAL/pair-Hypercar" "$SWEEP/pair-Hypercar" .build/car-convergence.json
```

Each MacPoly render is compared to the same mean of two independent 1024 spp Cycles frames. The table pools the two individual squared errors before taking the square root. The last three columns divide that squared error into estimated contributions.

| MacPoly spp | Individual relative RMS | Pooled RMS | MacPoly noise | Cycles reference noise | Repeatable difference |
| ---: | --- | ---: | ---: | ---: | ---: |
| 512 | 6.48%, 6.41% | 6.45% | 85.72% | 3.81% | 10.46% |
| 1024 | 5.98%, 5.99% | 5.99% | 84.87% | 4.42% | 10.71% |

Neither individual 1024 spp frame meets the 5% target. Averaging the two MacPoly frames first gives 4.54% at twice the sampling cost. MacPoly’s estimated noise power fell just 14.65% from 512 to 1024 spp. The repeatable component fell from 2.09% to 1.96% relative RMS.

For each engine, one quarter of the squared difference between replicates estimates noise in their mean. A single render contributes twice that noise power. The script checks that subtracting both mean noise estimates from the squared difference between means gives the same result as averaging the two cross-products of disjoint MacPoly-minus-Cycles differences. Region estimates retain negative values. Two replicates give limited precision, and correlated sampling could affect this split. A repeatable discrepancy alone cannot identify which engine is wrong.

The search for disjoint 128 × 128 windows used only the 256 spp pairs. At top-left origins (226, 342) and (649, 118), these windows captured 43.93% and 43.97% of the frame’s estimated repeatable error power on the held-out 512 and 1024 spp runs respectively. The report separately labels exploratory crops chosen after viewing higher-sample comparisons.

At 1024 spp, StudioWall contributed 48.2% of repeatable error power, ApexV12Hypercar 17.9%, RevealTurntable 11.4% and Wheel_FL 7.3%. The wall and turntable together contributed 73.2% of MacPoly sampling noise. Investigate lighting and sampling there before changing car materials. The labels come from projecting the frozen triangles and checking saved depths on 370,340 pixels whose 5 × 5 neighborhoods have the same object. Across six native frames the largest 90th-percentile interior depth error was below 0.25 mm. Silhouettes can mix several surfaces within one pixel.

## Checking the adaptive stopping decision

For the original Release CLI (`ee0c3f245`), compare the 1,024-sample render starting at 65536 with four unfiltered linear 256-sample blocks starting at 65536, 65792, 66048 and 66304. Average those four EXRs with equal weights. The result fell from 5.977% to 4.616% relative RMS on the same sample addresses. Exactly 76.03% of the adaptive pixels matched the first block. Equality alone cannot recover a stop count.

The calibrated guide now accumulates sample variance using Welford's recurrence. A deterministic draw indexed by absolute pixel and sample rounds the stored standard deviation between adjacent half values. It does not consume a path sample. A saturated guide prevents early stopping. The 256-sample minimum and 0.0075 relative standard error threshold are unchanged. The Metal test compares a constant, alternating HDR levels and sparse light against an independent two-pass calculation. Batch boundaries may still change the stopping point.

At 1,024 samples on the same two starts, the new pair scored 4.506% and 4.518%. Using the same pair decomposition above, estimated single-render squared error fell 43.19%, MacPoly noise power fell 49.96% and repeatable error power fell 7.33%. With only two trials these are estimates. The two windows selected at 256 samples now contain 53.93% of the estimated repeatable difference. The front-body window at (226, 342) warrants further investigation. Its repeatable power rose 32.21% even though its first trial's total relative RMS fell from 9.02% to 7.69%. The wall window at (649, 118) lost 1.45% of its repeatable power.

The front-body crop in the first trial also moved closer to the fixed four-block MacPoly image, from 5.86% to 2.38% relative RMS. Its mean remained 4.81% above the Cycles reference, while the fixed blocks were 5.73% above. This comparison does not establish which renderer's light transport is correct. Keep that investigation separate from sampling noise.

## Which surfaces explain the remaining difference?

The [bias probe](../Scripts/Parity/challenge_car_bias.py) compares two sets of native 1024 spp frames at starts 65536 and 73728 against the same Cycles seeds 7301 and 7302. Use the original sweep directory containing both engines and the newer delivery directory containing the two MacPoly frames. Both must contain the pinned neutral `Hypercar.json` and original receipts. Blender supplies the CPU ray intersection library. No render is launched.

```sh
BLENDER=/Applications/Blender.app/Contents
"$BLENDER/Resources/5.3/python/bin/python3.13" -B Scripts/Parity/challenge_car_bias_tests.py
"$BLENDER/MacOS/Blender" -b -t 2 --factory-startup --offline-mode --disable-autoexec \
  --python-exit-code 1 --python "$PWD/Scripts/Parity/challenge_car_bias.py" -- \
  "$SWEEP/pair-Hypercar" "$DELIVERY/Hypercar" "$PWD/.build/car-bias.json"
```

In the newer delivery, the body accounted for 81.69% of repeatable error power in the front window, and StudioWall for 99.86% in the wall window. Restricting each surface to pixels with a 5 × 5 neighborhood on that same object still accounted for 78.34% and 94.39% respectively. This points beyond silhouette alignment.

The table gives mean linear RGB over those interior pixels in the central 32 × 32 patches. Origins are zero-based from the top left. The first three measurements include indirect light. The last two are independent direct-light estimates.

| Origin and surface | Pixels | Cycles | Earlier MacPoly | New MacPoly | Single-scatter direct | Compensated direct |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| (274, 390) body | 426 | 0.013831 | 0.015771 | 0.016173 | 0.002087 | 0.002154 |
| (274, 390) underside | 457 | 0.002701 | 0.003073 | 0.002988 | 0.001543 | 0.001644 |
| (697, 166) wall | 744 | 0.034590 | 0.035764 | 0.035782 | 0.030509 | 0.031311 |

The probe checks projected depths against native EXRs, retraces patch centers against the triangles, then integrates visible panel light with a GGX conductor model. The compensated estimate numerically integrates directional energy instead of reading the shader lookup table. Changing the quadrature from 8 × 8 to 16 × 16 cells per lamp changed each surface mean by less than 3.1%.

On the body, the gain changes direct light by just 2.9% of the observed gap. FrontRimSoftbox dominates the direct estimate. Ideal mirror directions from those pixels hit the underside 223 times and the turntable 203 times. Check indirect reflections there. On the wall, WallWash dominates and the direct gain amounts to 67% of the gap. The depth test below checks that hypothesis. These are sensitivity estimates. Mirror directions omit the rough lobe, and the center-ray calculation omits pixel filtering and indirect paths. It cannot assign fault to either renderer.

## Isolating the first indirect bounce

Two 1,024-sample trials per engine use 32 × 32 crops on the neutral 800 × 560 film. Cycles depths 0, 1, 2, 3 and 7 correspond here to 1, 2, 3, 4 and 8 surface visits in MacPoly. These controls are opaque rough conductors with dark worlds and no emission. The direct-only check and reconstruction of combined light from EXR passes test that convention. Coordinates are top left. The body and wall masks are the same projected interior pixels as above. The Watch check covers the entire chapter-ring crop at (576, 192).

| Region | Direct MacPoly | Direct Cycles | Bias at depth 7 | Bias with Filter Glossy off |
| --- | ---: | ---: | ---: | ---: |
| Body | 0.002155 | 0.002152 | +16.07% | +0.002% |
| Underside | 0.001700 | 0.001709 | +11.19% | −4.21% |
| Wall | 0.031181 | 0.031175 | +3.54% | +0.014% |
| Watch ring | 0.006221 | 0.006222 | +8.26% | −0.465% |

On the body, mean RGB at the first reflection was 0.015494 in MacPoly, 0.013378 in default Cycles and 0.015479 with Filter Glossy disabled. The wall and ring also diverged mainly at this step. The wall's direct response agrees between engines despite the sensitivity to gain predicted above. These results give no reason to adjust lamp power. The independent direct model is 3–4% low on the underside for both engines.

The underside still came out darker than unfiltered Cycles in both mixed-depth runs. Averaging four 256-sample blocks over each identical set of 1,024 sample addresses reduced the two underside biases from −4.45% and −3.97% to −0.91% and −0.35%. The adaptive minimum is 256 in calibrated lighting, so those blocks cannot terminate early. This implicates early stopping here. A trial reducing the luminance floor from 0.08 to 0.02 still left −3.19% and −2.18%. No default changed. The crops use Release CLI `8711e2b6898f` from `46dd51b8f`, Blender 5.3 Metal and independent seeds 7511 and 7512. The exploratory floor change used the shared-query shader, which first reproduced both original underside values.

Run with the embedded Release CLI and the quality run's parent directory `$SWEEP`. Use fresh destinations. Keep receipts and paths in place. Omit `--render` on each command for replay. The final command prints RGB means across projected interiors. The [full-frame comparison](PRODUCTION_READINESS.md#isolating-glossy-filtering) separately retains the original default benchmark.

```sh
py=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
cli=.build/DerivedData/Build/Products/Release/macpoly
"$py" -B Scripts/Parity/challenge_bounces_tests.py
"$py" -B Scripts/Parity/challenge_bounces.py "$SWEEP" .build/depth --cli "$cli" --render
"$py" -B Scripts/Parity/challenge_bounces.py "$SWEEP" .build/unfiltered --cli "$cli" --unfiltered --render
"$py" -B Scripts/Parity/challenge_bounce_regions.py "$SWEEP/pair-Hypercar" .build/depth .build/unfiltered .build/blocks --cli "$cli" --render
```

### Stricter stopping experiment

Changing only the calibrated luminance floor to 0.01 reduced the underside deficits to 2.70% and 1.65% on the two crops. A full-frame trial on the first 1,024-sample range reported a graphics reset. The renderer recovered all 35 tiles with one retry. The benchmark correctly rejected its timing and the pair was discontinued. For diagnosis only, the recovered frame measured 4.616% RMS against default Cycles and 4.092% against unfiltered Cycles. The unchanged control measured 4.506% and 4.240%. The experiment was excluded from the production renderer and the timing table.

### Checking shadow brightness without a Blender reference

Use the existing neutral controls and a new directory. Omit `--render` to replay. Keep the executable and adjacent shader in place for verification. The script records their hashes, the exact commands, receipts and images. A hash identifies the supplied shader file. Verify experimental shader loading separately because the renderer can fall back to its embedded source.

```sh
py=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
cli=.build/DerivedData/Build/Products/Release/macpoly
"$py" -B Scripts/Parity/challenge_sampling_tests.py
"$py" -B Scripts/Parity/challenge_sampling.py "$SWEEP" .build/shadows --cli "$cli" --render
"$py" -B Scripts/Parity/challenge_sampling.py "$SWEEP" .build/shadows --cli "$cli"
```

The test compares each adaptive 1,024-sample region with four consecutive 256-sample blocks at the same pixel and sample addresses. Each block ends before calibrated early stopping can skip a sample. The signed shift is the difference between mean linear RGB values divided by the fixed mean. The two starts are separate from the ranges used to locate the original underside discrepancy. These comparisons isolate the effect of stopping on these samples. They cannot establish the physically correct radiance.

| Region | Pixels | Start 196608 | Start 204800 |
| --- | ---: | ---: | ---: |
| Hypercar underside | 457 | −3.047% | −3.952% |
| Hypercar wall | 744 | <0.001% | <0.001% |
| Watch ring | 1,024 | −0.563% | −0.518% |
| Lounge corner | 1,024 | −0.155% | −0.110% |

The M4 Pro used Release CLI `348a57baa0f7` with shader `40632cbc59c0` from `7073d3478`. On the underside the direct contribution changed by less than 0.012% while the indirect deficit was 6.70% and 8.78%.

Requiring less than 3% relative standard error in addition to the usual tolerance and keeping constant opaque dark pixels active reduced the first underside deficit to 0.237%. At 768 requested samples, 800 × 560, 64-pixel tiles and start 81920, the full frame missed the 5% default Cycles RMS limit. The comparison used the earlier Release host `8711e2b6898f` with matching shader A and experimental shader B `5859423de2a8`. Its baseline pixels matched the current Release host. B took 59.44 s versus 37.77 s and scored 5.013% versus 4.931%. The 1.5% trial on the current host scored 5.107%. Both trials were rejected after the first frame. The old two-start acceptance result stands only for the unchanged algorithm.

On the M1 mini, B reduced the maximum absolute linear luminance difference against fixed blocks from 0.002861 to 0.000000038 on the original Lounge shadow at (752, 720), 32 × 32, start 147456. Four warm full-frame runs per shader at 16 samples returned identical pixels. Mean wall time increased from 19.354 to 19.677 seconds. A later M4 Pro baseline warmup at 320 samples reported a graphics reset and one retried tile. All recovered EXR channels matched the 128-pixel control, but the timing was excluded.

Use `challenge_stopping.py` with Blender Python for controlled rare-light streams. A strict relative tolerance alone still loses rare light when the initial samples have almost no variation. The renderer defaults remain unchanged.

### Choosing a sample budget independently

Run the CPU experiments with the same Blender Python interpreter.

```sh
"$py" -B Scripts/Parity/challenge_stopping_tests.py
"$py" -B Scripts/Parity/challenge_pilot_tests.py
"$py" -B Scripts/Parity/challenge_stopping.py > .build/stopping.json
"$py" -B Scripts/Parity/challenge_pilot.py > .build/pilot.json
```

The pilot draws 64 samples, chooses the total budget once and gives its own mean a fixed weight of one eighth. The remaining seven eighths come from fresh samples. Conditional on the pilot, the fresh mean still has the correct expectation if samples are independent. With that assumption the weighted estimate has zero bias on eight two-valued examples.

For base 0.0017 plus a 0.18 contribution with probability 0.005, the existing stopping rule lost 8.31% of the mean. Both guarded pilot ramps spent all 1,024 samples, about 2.48 times the existing work. On the 0 or 0.02 example with probability 0.20, ramp D raised variance by 52% versus fixed sampling at equal average work. Reusing pilot samples in the second estimate introduced a 2.14% positive bias. The CPU study does not establish independence of the GPU's stratified samples or a speed improvement.
