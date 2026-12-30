# Five production challenges

See the [five-shot workflow benchmarks](PRODUCTION_WORKFLOWS.md) for edit-to-preview latency, save and reopen checks, Blender controls and M1 mini measurements.

A shot is ready when it survives editing, reopen, rendering and delivery for its intended use. These are first passes. They do not close a Blender parity requirement. Keep failures visible in the [scorecard](PARITY_SCORECARD.md) until the relevant workflow passes on a named build.

| Challenge | Reproduced | Next acceptance test |
| --- | --- | --- |
| [Hypercar in motion](CHALLENGE_CAR.md) | All four 768-sample neutral frames passed 5% RMS. The six-part bake preserved 39 meshes, 8 images and 200 wheel and brake transforms. | Two fresh underside checks measured 3.05% and 3.95% dimming. Reduce that shift while retaining both 5% full-frame passes and throughput. |
| [Watch macro](CHALLENGE_WATCH.md) | Both 96-sample neutral trials passed 5% RMS. Two reflected-ray controls repeated on M4. | The adaptive ring was 0.52–0.56% below fixed samples. Keep the larger Filter Glossy difference separate and check focus motion. |
| [Lounge relighting](CHALLENGE_LOUNGE.md) | The mini matched the nearer surface at the book, glass, tabletop, rug and print. The two lighting edits survived save and reopen. | A stricter stopping rule corrected the mini shadow crop but cost 1.67% at 16 samples. Check the edited lighting at convergence. |
| [Autumn Island](CHALLENGE_ENVIRONMENT.md) | All 860 roots passed the terrain check. The Blender visibility bake matched 81 native growth samples in both seek directions, from 645 to 731 trees. | A relinked static copy preserved 731 trees and 633 tint pairs through a shared edit and undo. Verify animated return and appearance. |
| [Mira character motion](CHALLENGE_CHARACTER.md) | The wrist edit survived round trip. Whole-frame contact passed, but the original Wave slipped 0.128 mm laterally and drifted 0.224 mm vertically between frames. | A 60 fps disposable Wave preserved both subframe and whole-frame edits. Check held-frame duration and walking contact. |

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

## Restarting an interrupted CPU preview

The [restart check](../Scripts/Parity/production_checkpoints_restart.py) uses the original Cinematic Watch Macro package, Release products and FFmpeg. Give it a new output directory. Use `--cli` to select a separate Release executable.

```sh
python3 -B Scripts/Parity/production_checkpoints_restart.py \
  .build/DerivedData/Build/Products/Release .build/watch-restart
```

The [camera edit](../Scripts/Parity/production_checkpoints_restart.swift) saves a disposable 70 mm version of the 56 mm shot with the same document and camera IDs. The preview uses frame 0 at 768 × 432 with 64-pixel tiles, four samples, four bounces and no denoising. Every render launches a fresh CLI process. Timings run from process launch through exit, including scene loading, checkpoint I/O and image writing. They exclude verification and any time spent away from the workstation.

The check sends SIGINT to its own render process after tile 48 of 84. It verifies exit 130, an empty output receipt, no staged file and an unchanged prior export even when replacement was requested. A separate attempt without replacement permission must refuse the existing file. The restart and uninterrupted control both write checkpoints and must match in PNG bytes and decoded RGBA. Their order alternates across three comparisons.

On the M4 Pro, the Release CLI with SHA-256 prefix `348a57baa0f7` reused exactly 48 tiles in all six comparisons across two runs. Fresh launches took 1.041–1.445 s and restarts took 0.370–0.433 s. The median saving after interruption was 0.665 s, or 62.3% of the paired fresh launch time. This measures remaining wait time. Including the work done before interruption, the two processes together took 1.016–1.180 s. Other work on the Mac continued during measurement.

Changing the camera reused zero tiles from the old view. The check then substitutes a valid tile from the previous view and truncates another. The next run must reuse exactly 82 tiles and restore both payloads. Subsequent renders resumed all 84 tiles for each view. The check preserves the original project and prior export. Only the disposable cache is damaged. See `report.json` for the timings, input fingerprints, tile counts and image digests.

This tests graceful CLI cancellation on a CPU preview. Sudden power loss, GPU recovery and interactive cancellation remain separate checks.

## Restarting a Metal render on the M1 mini

The mini ran Lounge at 1600 × 900, 16 samples, six bounces, 256-pixel tiles and default denoising on its retained H Release executable (`f86d61e6…`, shader `40632cbc…`). These are single launch-to-exit observations on an earlier build. They establish the value of preserving work on this scene.

| Case | Wall time | Verified tiles reused |
| --- | ---: | ---: |
| No checkpoints | 25.756 s | 0 |
| Populate an empty cache | 25.946 s | 0 |
| Restart after SIGINT | 16.231 s | 10 of 28 |
| Reuse complete cache | 0.490 s | 28 of 28 |

SIGINT after 10.068 s left the ten completed tiles and no staged or final PNG. The restart preserved all ten payloads and saved 9.525 s of waiting compared with starting from scratch without checkpoints. Including the interrupted attempt, the total was 26.299 s. The full cache took 80.64 MB. All four exports matched byte for byte and after independent RGBA decoding. Both complete caches passed all 28 checksum checks.

## Choosing a tile size for Lounge

On the M1 mini with the retained H Release, changing `render-tiles --tile-size 256` to `--tile-size 512` cut the mean time to a finished Lounge PNG by 3.286 s (12.8%). The 512-pixel option needs more memory and gives fewer opportunities to save partial progress. Leave the default at 256 for untested scenes. This comparison used 1600 × 900, 16 samples, six bounces, default denoising and no checkpoints.

| Tile edge | Four launch-to-exit times in seconds | Mean trace | Peak process RSS | Peak tile estimate |
| --- | --- | ---: | ---: | ---: |
| 256 px | 25.690, 25.744, 25.712, 25.666 | 24.060 s | 150.80 MB | 58.25 MB |
| 512 px | 22.394, 22.462, 22.406, 22.407 | 21.019 s | 233.54 MB | 200.44 MB |

Runs used the order ABBA BAAB with 256 first. The 28-tile and 8-tile images had identical decoded RGBA and decompressed scanlines. Encoded PNG size differed by 12 bytes. All eight runs finished without a retry or reset.

## Multi-pass delivery and cancellation

Three focused M4 Pro checks separate the costs of tracing, reading passes and reopening completed work.

- **Metal passes.** The output now copies only the visible region of each shared buffer. A 256 × 256 tile with 16 pixels of border on each side and 12 passes skips a 15.19 MiB intermediate copy. In an optimized shared-buffer test the median readback took 0.202 ms versus 0.638 ms in the prior implementation across 12 pairs of eight iterations. This isolates copying. The GPU still traces the borders. The [transport tests](../Tests/PolyMetalTests/TransportPassTests.swift) check raw ID bits, custom planes, cropped rows and independence from later buffer writes.
- **Checkpoint planes.** A 256 × 256 tile with 12 passes and filtered display avoids 16.5 MiB of zero fills on restore. The Debug CPU median dropped from 7.872 to 6.724 ms in 93 warm restores per build. A short payload with an otherwise valid digest triggered a fresh render.
- **Denoised restart.** The first missing tile now triggers the whole-film calibration. A 64 × 32 two-tile Metal test counted two calibration command buffers on a fully cached restart before the change and zero afterward. A missing second tile still calibrated once and matched the fresh image.

A separate Watch test timed launch to exit on M4 Pro Metal with all four tiles cached (256 × 144, 128-pixel tiles, four samples, three bounces, denoising and passes). With a shared cache written by the earlier Release build, the median fell from 169.4 ms to 137.4 ms across four runs each in ABBA BAAB order. The earlier build ranged from 153.9 to 388.4 ms and the new build from 133.5 to 143.1 ms. All ten EXRs including two fresh controls were byte-identical. Both binaries used shader `40632cbc59c0`. This compares complete builds `348a57baa0f7` and `32bb8036cc8b` on restart only. It does not isolate one optimization or establish a fresh rendering speedup.

Cancel All now reaches an active movie encoder. Cancelling one export keeps the quit warning active until the worker settles. A separate headless AVFoundation check used 128 × 128 CPU-generated frames and `ffprobe`. The old manager replaced an existing three-frame H.264 movie with 40 frames after cancellation. Both cancellation paths preserved the earlier movie in five runs of the fix. Once publication wins the race, the 40-frame export reports completion even if the user cancels before the status row updates. The repeatable queue probe below substitutes a paused encoder to control the order of those events.

## Interrupted exports and concurrent writers

Run both checks from the repository root with fresh paths. The [publication check](../Scripts/Parity/production_tile_publication.py) launches only its own CPU workers and uses FFmpeg to decode PNG and the EXR Combined layer. It suspends one writer while another finishes, then resumes the original writer without overwrite permission. It also kills an authorized replacement after the first tile and checks that unrelated hidden files and the published image remain unchanged.

```sh
p=.build/DerivedData/Build/Products/Release
python3 -B Scripts/Parity/production_checkpoints_restart.py "$p" .build/watch-hard-stop --abrupt
python3 -B Scripts/Parity/production_tile_publication.py "$p/macpoly" .build/tile-publication
```

On T9 the previous CLI left two hidden files totalling 930,554 bytes beside a Watch export after SIGKILL at tiles 48 and 72. The updated CLI asks Foundation for a private replacement directory on the destination volume. The final rename still refuses a competing publication unless replacement was authorized. Only the render's own stage and empty temporary directory are removed. SIGKILL can still leave data in system temporary storage. On volumes where Foundation cannot provide a replacement directory the previous sibling staging behavior remains.

The Release CLI at `6f41512c7` left no stages in the Watch export folder after either hard stop. The final restart reused 72 of 84 tiles and verified every checksum. On T9 and internal storage, the PNG and EXR checks each preserved the winning file and two unrelated hidden files. Folder contents matched exactly, with the same final PNG and EXR bytes as the earlier build.

## Sequence delivery and render history

Build the MacPolyCLI scheme in Release with DerivedData in `.build/DerivedData`. Use a fresh output folder for each [sequence check](../Scripts/Parity/production_sequence.swift).

```sh
p=.build/DerivedData/Build/Products/Release
xcrun swiftc -parse-as-library -O -swift-version 6 -target arm64-apple-macos15.0 \
  -module-cache-path .build/SequenceModules -I "$p" -I Sources/PolyGeometry/include -L "$p" Scripts/Parity/production_sequence.swift \
  -lPolyJobs -lPolyExchange -lPolyMetal -lPolyStorage -lPolyAutomation \
  -lPolyEvaluation -lPolyCore -lPolyGeometry -lc++ -lz -o .build/sequence-probe
MACPOLY_SIMULATE_NO_METAL=1 .build/sequence-probe windmill .build/windmill-preview
MACPOLY_SIMULATE_NO_METAL=1 .build/sequence-probe progress .build/progress-probe
```

The runner now keeps verified paths in frame order and reuses them between frame publications. The clock includes rendering, progress delivery, PNG writes and manifest updates. It excludes preflight and a second preflight that checks whether every output can be reused. The M4 Pro comparison used the same optimized probe with the PolyJobs libraries before and after `ab35862cb`. Each pair alternated which build ran first.

| Workload | Runs per build | Old median | New median |
| --- | ---: | ---: | ---: |
| Windmill CPU, 48 animated frames, 256 × 144, one sample, two bounces, 673 updates | 18 | 1.409 s | 1.369 s |
| Simulated renderer, 120 frames, 50 progress calls per frame, 6,241 updates including job events | 6 | 1.790 s | 1.047 s |

A separate Python check compared each PNG with its manifest SHA-256 and its counterpart in every run. All 3,168 files matched and each sequence contained distinct frames. The simulated case improved in all six pairs. Windmill improved in 10 of 18 pairs. Its first six pairs had an 8.1% slower median and the next twelve a 6.9% faster median. Treat the scene timing as inconclusive. The simulated result measures savings in a busy queue and says nothing about Metal ray tracing speed.

With Debug libraries built, run `bash Scripts/Parity/challenge_render_history.sh`. The [history check](../Scripts/Parity/challenge_render_history.swift) runs the app manager and queue headlessly with a simulated render backend and a stand-in for the unrelated delivery panel. It checks that cleared rows stay cleared when more jobs arrive, late progress cannot revive a terminal row, and pending submissions count as unfinished work. It exercises cancellation, errors and concurrent submissions. A separate CPU tile test checks cancellation during the last tile write or progress callback, including reuse. Interactive app termination and GPU cancellation on this revision still need separate verification.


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

## Calibrated variance and ray replay

These follow-up measurements use the same 5% target, controls and two Cycles references per scene as above. The M4 Pro Release CLI from `bb01a6928` (SHA-256 prefix `b14df6d80e00`) used the final shader from `46dd51b8f` (`64a980c9846e`) alongside the executable. Only the shader and its embedded copy changed between these pins. The GPU jobs ran serially with CPU work in the background. Wall times are sensitive to load. Each pair uses distinct sample ranges. The second sweep tests lower budgets and repeats Hypercar at 768 with fresh sample addresses.

| Neutral shot | Sweep | Samples | Individual relative RMS | Median seconds | Both ≤ 5% |
| --- | --- | ---: | ---: | ---: | --- |
| Hypercar | Initial | 768 | 4.931%, 4.945% | 17.35 | Yes |
| Hypercar | Initial | 1024 | 4.506%, 4.518% | 21.67 | Yes |
| Hypercar | Follow-up | 640 | 5.301%, 5.314% | 17.89 | No |
| Hypercar | Follow-up | 704 | 5.136%, 5.103% | 17.11 | No |
| Hypercar | Follow-up | 768 | 4.963%, 4.938% | 19.16 | Yes |
| Watch | Initial | 128 | 4.080%, 4.027% | 3.27 | Yes |
| Watch | Follow-up | 96 | 4.630%, 4.635% | 2.80 | Yes |
| Lounge | Initial | 512 | 3.580%, 3.415% | 11.86 | Yes |
| Lounge | Follow-up | 320 | 4.239%, 4.295% | 9.29 | Yes |

Hypercar's two 768-sample pairs both passed. Neither 704-sample frame did. Cycles still reached 5% in 2.89 s at 256 on this control. The [Hypercar analysis](CHALLENGE_CAR.md) separates sample noise from the persistent difference around the front bodywork. [Lounge repeatability](CHALLENGE_LOUNGE.md) measures the cost of checking ambiguous hits on the original assets. The neutral timing runs cannot establish full material parity.

Use the previous quality run as the input directory and a fresh directory for each sweep. For the tracked Release build, use its embedded shader. Omit `--render "$cli"` from each invocation to recheck the saved trials against the recorded EXRs, settings and receipts. Each sweep reports its own first passing sample count.

```sh
cli=.build/DerivedData/Build/Products/Release/macpoly
"$py" -B Scripts/Parity/challenge_transport_tests.py
"$py" -B Scripts/Parity/challenge_transport.py "$root" .build/transport --render "$cli"
"$py" -B Scripts/Parity/challenge_transport.py "$root" .build/transport-followup --bracket --render "$cli"
```

## Isolating glossy filtering

The default Cycles comparison above remains the acceptance test. In a second experiment, only Cycles Filter Glossy changed from 1 to 0. The previously rendered MacPoly frames stayed fixed. With the same two 1,024-sample Cycles seeds, estimated repeatable squared error dropped 72% for Hypercar at 1,024 samples and 93% for Watch at 128. Lounge at 512 was unchanged to the precision shown. These are paired estimates, sensitive to noise. They do not rank either renderer's physical accuracy.

| Control | Mean bias vs default | Mean bias vs filter off | Relative RMS vs filter off |
| --- | ---: | ---: | --- |
| Hypercar 768 | +1.071% | −0.881% | 4.626%, 4.654% |
| Hypercar 1,024 | +0.953% | −0.997% | 4.240%, 4.243% |
| Watch 128 | +0.831% | −0.015% | 3.932%, 3.877% |
| Lounge 512 | −0.270% | −0.270% | 3.580%, 3.415% |

The [depth checks](CHALLENGE_CAR.md#isolating-the-first-indirect-bounce) compare direct light, the first reflection and longer paths against an independent CPU lighting calculation. They also isolate a remaining dark-region bias with fixed sample counts.

From the same quality and transport runs, use the original controls directory, the initial transport output and a fresh destination. Drop `--render` for replay.

```sh
"$py" -B Scripts/Parity/challenge_gloss_filter.py "$root" .build/transport .build/filter-off --render
```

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
