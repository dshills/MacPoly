# Five production challenges

A shot is ready when it survives editing, reopen, rendering and delivery for its intended use. These are first passes. They do not close a Blender parity requirement. Keep failures visible in the [scorecard](PARITY_SCORECARD.md) until the relevant workflow passes on a named build.

| Challenge | Reproduced | Next acceptance test |
| --- | --- | --- |
| [Hypercar in motion](CHALLENGE_CAR.md) | A six-part bake preserved 39 meshes, 8 images and all 200 wheel and brake transforms. Blender checked 10,220 patterned triangle centers. | The rebuilt lights passed within 0.085% on diffuse probes. Inspect moving reflections and resizing. |
| [Watch macro](CHALLENGE_WATCH.md) | Four MCP renders at 800 × 450. Detail on the near and far dial improved by 27.0% and 27.3% against opposite focus, measured by agreement with pinhole gradients. | The receipt passed on M4 and M1. Trace the chapter ring’s indirect lighting, then check the native UI, scripting and focus animation. |
| [Lounge relighting](CHALLENGE_LOUNGE.md) | The two saved lighting edits reduced mean encoded luma from 107.0 to 97.8 to 66.6. An invalid edit left the second save intact. | The mini passed the glass check. Resolve the tabletop, rug and wall print paths before comparing converged lighting. |
| [Autumn Island](CHALLENGE_ENVIRONMENT.md) | All 860 roots passed the terrain check. Blender recovered 645 and 731 trees, with stable placements and colors. | Blender switches from 645 to 731 trees at frame 10. Verify intermediate growth and editing across tint variants. |
| [Mira character motion](CHALLENGE_CHARACTER.md) | A 20° wrist edit survived export back from Blender, native import and reopen. Errors stayed below 0.0016 mm at 153 edited and 8,625 unchanged joint positions. | Standing clips stayed below 0.004 mm of lateral slip. Check walking, rig controls, skin weights and shading. |

The four workstreams now share these shots. Rendering checks quality and repeatability. Modeling checks dimensions, assembly and edits. Procedural evaluation checks growth, animation and scale. Exchange checks the receiving application's result and explicit losses. Measure end-to-end authoring time, interactive response and memory in both apps before ranking them. Native UI, MCP and scripting still need equivalent edit, persistence and rejection checks.

## Evidence boundaries

The original probes and Release renders used `ee0c3f245`. The GLB fix was rechecked on `e833284f9` with 59 focused tests, both transfer challenges and the tracked Debug CLI. The Watch receipt correction on `02eb59db8` passed all four focused camera tests. The five before/after PNG pairs were byte-identical and the saved-camera receipt now agrees with the explicit settings. The M1 mini Release retest on `3c862665e` confirmed f/2.8 at 4.907331250282581 m after reopen. Its saved-camera, explicit-override and pre-fix 640 × 360 PNGs were byte-identical. The original package was unchanged.

The initial Intakes bake was extended to every affected car part in `04d06033e`. Direct export still drops live patterns after explicit loss approval. The primary character project was outside this exercise.

One M4 Pro Release library run measured 7.97 ms to evaluate 100,000 nested instances, 8.30 ms to edit the crown and 1.95 ms for bark. One million took 61.56 ms with 351,584,256 peak resident bytes for the process. This is a CPU evaluation measurement. It excludes drawing, interactive latency and export.

## Repeatability on original materials

Run each command independently with the tracked Release CLI and FFmpeg. Every output directory must be new. The script writes a report before failing on a repeat or crop mismatch. A full repeat needs identical PNG bytes and decoded pixels. The crop must match both decoded frames. Inspect the counts even when a difference is hard to see.

```sh
cli="$PWD/.build/DerivedData/Build/Products/Release/macpoly"
python3 -B Scripts/Parity/challenge_repeat.py "$cli" .build/production-shots
python3 -B Scripts/Parity/challenge_repeat.py "$cli" .build/production-raw --scene Lounge --no-denoise
```

The M1 mini repeated the original Watch and Hypercar exactly at 1600 × 900, frame 0, 16 samples, six bounces, 256-pixel tiles and default denoising. Two Lounge frames differed at 50 pixels, with a peak channel gap of 2/255. The crop starting at (503, 251) differed from the two frames at 26 and 44 pixels. Without denoising, three full-frame pixels differed and the crop differed at two pixels per comparison. Alpha was stable. Variation exists before filtering. Four one-sample launches at each of sample starts 0, 1 and 5 matched within each group on a 16 × 16 region around pixel (706, 493). They did not reproduce the 16-sample issue. A later one-sample test at the same coordinates reproduced the book discrepancy across independent launches.

The camera hit fix in `99d21904d` passed 24 of 24 book captures on the mini. Two more intermittent paths were found at (850, 660) in Glossy and (840, 615) in Transmission. An experimental change corrected the first reflected hit but added 21.8% to warm raw wall time and left full-frame variability. It is excluded from main. The narrower transmission fix stabilized the wine-glass path at a 1.96% mean wall cost. See the [Lounge evidence](CHALLENGE_LOUNGE.md) for the isolated samples and the comparison order.

## Neutral lighting controls

Use Blender 5.3 with Metal. Build MacPolyCLI in Release first. The script requires fresh directories and checks the source fingerprints, evaluated geometry, camera, panels, reopened package, reference JSON, receipts, EXR channels and the sample schedules.

```sh
root=$(mktemp -d "$PWD/.build/production-controls.XXXXXX")
for shot in Hypercar Watch Lounge; do
  bash Scripts/Parity/hypercar_control.sh "$root/pair-$shot" Release "$shot"
done
python=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
"$python" -B Scripts/Parity/challenge_controls.py "$root" --render cycles --render macpoly
"$python" -B Scripts/Parity/challenge_controls.py "$root"
```

Hypercar has 106,988 triangles after the rim correction. Watch has 119,423. Both use one neutral metal. Lounge has 111,288 triangles and uses neutral plaster with only the rectangular daylight panel active. Two unfiltered renders per engine use 800 × 560, 256 samples, eight bounces, indirect clamp 10 and a black world. MacPoly starts at samples 0 and 8,192. Cycles uses seeds 6041 and 6042.

The comparison divides the RMS difference between mean linear RGB frames by the RMS of the Cycles pair mean. Within-engine pair differences use the same denominator and show the scale of sampling variation. The signed bias compares overall mean RGB. Cycles is a reference with sampling error. These controls do not measure full-material appearance, equal-quality speed or artistic preference.

## M4 Pro isolated comparison

The rerun used the same Release CLI at `ee0c3f245` (SHA-256 prefix `2a56d948582d`) and regenerated neutral controls. Blender and MacPoly ran serially. The earlier suite was suspended for this measurement, then resumed. During the 114-second window, 148 process checks found no competing test or renderer in the monitored set. The normal desktop and unrelated CPU work remained active. All 12 EXRs passed validation. Times are seconds per render, including image writing but excluding launch. The two observations per engine show the spread, especially for Watch.

| Neutral shot | MacPoly trials | Cycles 5.3 trials | Relative RMS | Estimated repeatable RMS | Mean RGB bias |
| --- | --- | --- | ---: | ---: | ---: |
| Hypercar | 7.23, 10.89 | 2.93, 2.85 | 6.42% | 2.27% | +1.93% |
| Watch | 14.82, 22.58 | 3.15, 2.61 | 2.84% | 1.12% | +0.83% |
| Lounge | 9.59, 9.99 | 4.88, 5.07 | 3.95% | 1.34% | −0.11% |

Cycles finished faster on each pair at the same sample count. The next section compares times at common error limits. Estimate the repeatable component by subtracting one quarter of each engine's squared within-pair relative RMS from the squared between-means relative RMS, then taking the square root if positive. This assumes independent sampling errors. With only two trials, uncertainty remains. The [Watch region analysis](CHALLENGE_WATCH.md) identifies a bright discrepancy on the chapter ring and a darker one on the crown. A uniform exposure correction would move at least one the wrong way. In a separate 32 × 32 chapter ring crop, two held-out 2,048-sample comparisons showed a mean +7.785% brightness difference. Indirect light accounted for 99.8% of that local gap.

## Time to a common error target

Run with the same Release CLI and the existing 256-sample control pairs above. Keep the original directories in place because the MacPoly receipts include output paths. The additional renders require unused output names. Omit `--render` to verify the files again without using the GPU.

```sh
py=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
"$py" -B Scripts/Parity/challenge_quality_tests.py
"$py" -B Scripts/Parity/challenge_quality.py "$root" --render --cli .build/DerivedData/Build/Products/Release/macpoly
```

Each scene has a separate reference, the mean of two Cycles 5.3 Metal frames at 1,024 samples with seeds 7301 and 7302. The test compares each individual linear RGB frame with that mean across all 800 × 560 pixels. Relative RMS is the Euclidean norm of the RGB difference divided by the norm of the reference. Both trials must pass. Each cell gives the median time including EXR writing at the lowest tested qualifying sample count. The thresholds are diagnostic choices. They do not certify perceptual equality.

| Neutral control | Target | MacPoly time and samples | Cycles time and samples |
| --- | ---: | ---: | ---: |
| Hypercar | 5% | Miss through 1,024 | 2.89 s at 256 |
| Watch | 5% | 3.35 s at 128 | 1.46 s at 128 |
| Lounge | 5% | 9.56 s at 512 | 1.51 s at 64 |
| Hypercar | 8% | 11.60 s at 512 | 1.64 s at 128 |
| Watch | 8% | 1.78 s at 64 | 1.00 s at 64 |
| Lounge | 8% | 3.82 s at 128 | 1.51 s at 64 |

The M4 Pro used the same `ee0c3f245` binary as the isolated comparison, before the book and glass fixes. The two engines ran serially. Background CPU work continued. An interrupted Lounge sweep was discarded and rerun. Two timings give limited precision. At 1,024 requested samples the two Hypercar trials took 39.13 and 19.74 s, with errors of 5.977% and 5.995%. At 256 the errors were 8.132% and 7.968%, so only one passed 8%. Inspect bias and sampling behavior before increasing budgets. MacPoly can stop sampling adaptively above 256 under calibrated lighting.

Both engines used 64, 128 and 256 requested samples. The extra 512 and 1,024 MacPoly runs followed misses at the 5% target. No interpolation was used. Half the RMS distance between reference frames, normalized by the mean’s RMS, estimates noise in the reference mean at 1.26% for Hypercar, 0.80% for Watch and 0.68% for Lounge. No noise correction was subtracted. Cycles defines this particular target and can share systematic errors with its own reference. These are neutral controls. Original materials, postprocessing and artist preferences require separate checks.

## First M4 Pro results

**Timing excluded from performance comparisons.** The full suite on `67668fdc2` was running PolyMetalTests during these M4 renders. GPU contention can affect both engines and the observations below cannot rank them. Repeat the timed renders with the GPU reserved for this test. The counts, decoded image comparisons and camera regression checks remain useful.

Both full renders and the crop matched exactly on all three original shots. The unfiltered Lounge rerun also matched. Each pair ran in fresh processes. The elapsed times in the CLI receipts were 1.78 and 1.71 seconds for Watch, 1.77 and 2.01 for Hypercar, and 6.52 and 2.71 for Lounge. The first interior was much slower, so retain both observations. Peak tile storage was 58,253,568 bytes. Pixel hashes differ between the M1 and M4 for each scene. No cross-device pixel count is inferred from hashes.

The neutral M4 Pro controls produced these two-run medians. MacPoly time includes trace and EXR encoding with overlapping writes counted once. Blender time covers the Cycles render call including the still write. The recorded timings exclude application launch.

| Control | MacPoly | Cycles 5.3 | Relative RMS between means | Signed brightness bias | MacPoly pair difference | Cycles pair difference |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Hypercar | 7.45 s | 3.37 s | 6.42% | +1.93% | 10.78% | 5.30% |
| Watch | 6.96 s | 2.89 s | 2.84% | +0.83% | 3.79% | 3.59% |
| Lounge | 7.61 s | 5.20 s | 3.95% | −0.11% | 6.86% | 2.82% |

Prioritize convergence of the car reflections and interior indirect light. Compare independent sample sets to a higher-sample reference, examine the same highlight and shadow regions and measure time to a fixed image target. Keep the unmodified delivery scenes separate from the neutral controls.
