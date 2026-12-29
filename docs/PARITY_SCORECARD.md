# Production parity scorecard

[Five production challenges](PRODUCTION_READINESS.md) tracks the shot-level evidence and outstanding acceptance tests.

The [campaign](milestones/Production-Parity.json) records individual results on the revisions that produced them. The base identifies the initial rendering build. Later workstreams can have different revisions. Failed attempts stay visible even when a new revision passes.

Build and open the offline scorecard from the repository root.

```sh
python3 -B Scripts/Parity/parity_scorecard.py docs/milestones/Production-Parity.json .build/scorecard
open .build/scorecard/index.html
```

The HTML file works by itself. Search by scene, hardware, check, revision or requirement. Expand a row for measurements and provenance. The same data is in `.build/scorecard/scorecard.json`.

## Reading the results

- **Focused checks** record one experiment each. A pass covers only the behavior described in that row. The revision identifies the code under test. A Blender match may share a bug, so the rows describe independent expectations where available.
- **Release gates** come from the [parity protocol](../specs/BLENDER_PARITY_ACCEPTANCE.md), [original tests](../specs/ACCEPTANCE.md) and [offline verifier](PARITY_QUALIFICATION.md). There are 34 parity gates, 23 original tests, nine workloads and six program gates. Without a qualification report they remain unverified. The scorecard never converts the focused pass count into a percentage of Blender parity.
- For a frozen candidate, use a campaign with its exact base and pass `--qualification path/to/verified-report.json`. Only use trusted output from a separate run of `qualification.py`. The scorecard checks revision, coverage and verdict consistency. The verifier owns archive validation, signatures and review.

## Repeat a production render

Use a clean, isolated checkout of the intended revision. The probe records the checkout and CLI digest separately. Build the binary there and retain its build log to establish provenance. Use the tracked Xcode project, a Metal device and ffmpeg on PATH. The probe checks each scene against a pinned document fingerprint. Review fixture changes before updating the matching entry in `production_delivery.py`. Keep the GPU free of other tests.

```sh
set -e
mkdir -p .build
run=$(mktemp -d "$PWD/.build/production.XXXXXX")
xcodebuild build -project MacPoly.xcodeproj -scheme MacPolyCLI \\
  -configuration Release -destination 'platform=macOS,arch=arm64' \\
  -derivedDataPath "$PWD/.build/DerivedData" -jobs 4 > "$run/build.log"
cli="$PWD/.build/DerivedData/Build/Products/Release/macpoly"
python3 -B Scripts/Parity/production_delivery.py "$cli" "$run/watch" CinematicWatchMacro
python3 -B Scripts/Parity/production_delivery.py "$cli" "$run/car8" HypercarStudioReveal --width 7680
```

The third scene is `EmeraldForestVikingFjord`. A new directory is required for every run. Each probe uses frame 0, four samples per pixel, four bounces, Metal and no denoising. It checks the following in fresh processes.

1. Compare two full 3840 × 2160 or 7680 × 4320 outputs using the default 256-pixel grid. Require identical PNG bytes and decoded RGBA, with visible variation.
2. Compare a 273 × 263 crop starting at (503, 251) to the full frame. It crosses both tile axes.
3. Switch to 64-pixel tiles for a central 1027 × 769 region. Interrupt after the first progress message. Require cancellation with exit 130 and no published PNG.
4. Restart with the same cache and require some but fewer than 221 cached tiles. Repeat with all 221 tiles cached and zero tracing time. Both crops must match the original full frame. Completed renders must report zero retries and no warnings.

To replay the checks against local images and receipts, create a fresh campaign with an empty check list and its base set to the tested revision. Keep the original output paths. Add one `--delivery` argument per report. Import rejects duplicates and mismatched revisions. Preserve the raw output directories separately. The compact snapshot contains measurements and hashes, and cannot recreate the original pixels.

```sh
python3 -B - "$run" <<'PY'
import json, pathlib, subprocess, sys
data = json.loads(pathlib.Path("docs/milestones/Production-Parity.json").read_text())
data.update(base=subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(), checks=[])
(pathlib.Path(sys.argv[1]) / "campaign.json").write_text(json.dumps(data))
PY
python3 -B Scripts/Parity/parity_scorecard.py "$run/campaign.json" "$run/card" \\
  --delivery "$run/watch/report.json" --delivery "$run/car8/report.json"
python3 -B Scripts/Parity/production_frames_tests.py
python3 -B Scripts/Parity/parity_scorecard_tests.py
```

## Camera and surface regressions

After the Release build, run the following with the same products directory. Use a new output directory each time.

```sh
python3 -B Scripts/Parity/production_checkpoints.py "$(dirname "$cli")" "$run/keys"
```

The [fixture generator](../Scripts/Parity/production_checkpoints.swift) saves and reopens four disposable packages. The cube, material and camera IDs are identical across packages. Camera A uses a 36 mm lens and a 36 mm sensor. Camera B doubles both at the same f-stop. The field of view stays constant while the lens diameter changes.

The [probe](../Scripts/Parity/production_checkpoints.py) runs CPU and Metal in 30 fresh processes sharing one cache. The first render of each distinct state and backend must trace all 16 tiles. The next uncached render must match. The last render must restore all 16 tiles with no tracing. The glass and second-camera images must each differ from the original image. The coat and skin edits must also change the Metal image. On CPU the latter two edits check cache isolation only. The [tile test](../Tests/PolyMetalTests/PathTraceTileTests.swift) also changes individual surface parameters with the source identity held constant.

## Scope

| Workstream | Independent check | Remaining evidence |
| --- | --- | --- |
| [Rendering](PARITY_TRANSPORT.md) | Repeated deliveries, separate tile grids and sample continuity. The glass-room diagnostic also measures deviations from symmetry and a held-out Cycles reference. | Equal-quality timing on all W07 fixtures, animation, memory, passes and fallback devices. |
| [Modeling](PARITY_GRID_FILL.md) | Grid winding, corner attributes, masks, serialization and atomic refusal on damaged input. | Full Q11 prop workflow and the same edit through all three entry points. |
| [Geometry Nodes](PARITY_GEOMETRY_SOCKETS.md) | Analytic rack geometry, sharing and selective realization. | W05 terrain updates, GPU behavior, export and million-placement stress. |
| [Blender exchange](PARITY_BLEND_INSPECT.md) | Editable location strips sampled against exact timeline arithmetic and Blender. | Q32 linked rigs, nodes and broader data preservation. |

The render protocol measures process wall time including launch and image output. Two frames do not establish a speedup. Full-frame repeatability alone cannot establish physical correctness or equal-time quality.

## First production campaign

The base is `0163cc0dc`. The M4 Pro ran the full protocol on all three scenes at both resolutions. Watch and Hypercar also matched their earlier local 4K PNG controls. The M1 mini ran Watch and the M1 Pro ran Hypercar. Each M1 rendered two full 4K frames, a 4K odd crop and a fully cached repeat, plus two overlapping crops on an 8K film at one sample per pixel. Neither M1 rendered a full 8K frame in this campaign. The worker crop replays used complete caches. Only the M4 run exercised interruption.

| Scene | Device | 4K first / repeat | 8K first / repeat |
| --- | --- | --- | --- |
| Watch | M4 Pro | 3.44 / 1.66 s | 7.89 / 7.86 s |
| Hypercar | M4 Pro | 1.91 / 1.97 s | 8.13 / 7.08 s |
| Forest | M4 Pro | 1.79 / 1.95 s | 7.38 / 7.58 s |
| Watch | M1 mini | 14.29 / 12.17 s | Crops only |
| Hypercar | M1 Pro | 9.08 / 6.91 s | Crops only |

Each within-device pair matched. Comparing first frames across devices, the Watch and Hypercar pairs differed in all 135 tiles. A reproducible sample found four different Watch pixels and three different Hypercar pixels among 1,500 per pair. The largest sampled difference was one 8-bit channel step. The sample cannot bound unsampled pixels. Keep cross-device image quality open until the full difference maps have been reviewed.

To repeat this comparison, decode each PNG to top-down RGBA8. Split the frame into 256-pixel tiles, including partial tiles on the last row. Compare the first ten hexadecimal digits of the SHA-256 of each tile's tightly packed rows. For the sample, take the four bytes at pixel index `(7919 × n + 157) mod 8294400` in row-major order for n from 0 through 1499. Compare the largest absolute channel difference per pixel.

The [glass-room check](PARITY_TRANSPORT.md) uses a separate, small workload. Its 24 held-out Blender 5.3.0 Cycles renders each used 8,192 samples per pixel. Across four two-second trials at 48 × 48, median relative RMSE was 1.29% on Metal and 1.40% on CPU. Other CPU work overlapped. This diagnostic does not measure the time Blender takes to reach equivalent quality on production frames.

Two animation failures in the scorecard refer to the initial candidate. The [corrected importer](PARITY_BLEND_INSPECT.md) refuses the lossy and muted examples. A compositor timeout on `16f2c11d8` remains unresolved even though three isolated replays passed.

At the [known crossings](PARITY_TRANSPORT.md), 64 M4 Pro, eight M1 mini and 24 M1 Pro captures each delivered 53 EXR channels. Each sample was rendered four times on its device. No pass changed across repeats. The mini checked the two 1080p Watch cases with its local decoder. The Pro checked six Hypercar samples. The standard Watch depth differed by one Float step between chips and the Hypercar fold by two. The nearer materials and entry normal still matched the geometric expectations.

## Release replay after the fixes

At `492e7c063`, the M4 Pro repeated the six deliveries using the updated camera, surface and panorama logic. Every completed output matched its counterpart on `0163cc0dc` in both PNG and decoded RGBA. The scorecard's revision selector switches between these runs. Build and machine load differed, so use the timings for diagnosis only.

| Scene | 4K first / repeat | 8K first / repeat |
| --- | --- | --- |
| Watch | 1.70 / 1.47 s | 6.23 / 5.94 s |
| Hypercar | 1.84 / 1.68 s | 7.11 / 7.08 s |
| Forest | 1.79 / 1.62 s | 7.13 / 6.57 s |

The camera and surface probe restored 160 tiles over ten repeated states. All 30 Release PNGs and decoded images matched the corresponding Debug outputs. The M1 results above remain on the original build.

## Reflected paths and matched quality

The [transport measurements](PARITY_TRANSPORT.md#time-to-matched-quality-on-the-glossy-window) include fixed image-quality targets, a retained failed Cycles Metal trial and repeatable full-frame comparison instructions. The 48 × 48 room is one controlled workload. Full production comparisons against Cycles are still outstanding.

The original MacPoly sampler failed 31 of 97 Metal normal comparisons against a Double calculation. Near the rim of the sampling disk, subtraction magnified small differences between GPUs. The shader in `35d01bdd0` preserves the sampled radius and computes the small remaining view tilt from the squared tangent length. It passed 130 comparisons, including the polished clearcoat limit. The renderer versions for Metal tile, temporal, sequence and EXR caches changed to exclude earlier samples.

### 4K Hypercar on M1 Pro and M4 Pro

The controlled runs kept the Release CLI at `0163cc0dc` and changed only the shader in a disposable copy. The revised source SHA-256 was `bd166014cb2237a446a581a858717ede9a4080d12a30d1f3a4adadaa1fb3d863`. Each row compares all 8,294,400 pixels. The counts use the largest absolute RGB channel difference at a pixel. Alpha matched. FFmpeg and ImageIO agreed.

| Shader | Changed | Over 1 | Over 4 | Over 16 | Over 64 | Peak | RGB RMSE |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Original | 8,912 | 1,397 | 653 | 212 | 25 | 218 | 0.214232 |
| Revised | 8,304 | 1,282 | 593 | 192 | 25 | 218 | 0.204947 |

Of the original differences, 1,150 cleared and 542 new ones appeared. Three pixels fell below or equal to 64 steps and three others crossed above it. At (609,1905) the 136-step peak disappeared. The largest peak at (1880,1439) persisted. On the revised M1 Pro ray a high-precision intersection of the recorded Float geometry predicts a narrow wheel hit, with minimum barycentric weight 0.00001010. Metal reported the caliper. An emulated Float transform can reproduce a miss. The hardware cause remains open.

The following individual-pixel checks used the revised shader and sample prefixes from zero. Entries are the largest absolute RGB channel differences. Both Watch probes matched at every tested count. The full Watch comparison remains open.

| 4K coordinate from top left | Pair | 4 spp | 16 spp | 64 spp | 256 spp |
| --- | --- | ---: | ---: | ---: | ---: |
| Hypercar (1880,1439) | M1 Pro / M4 Pro | 218 | 151 | 66 | 26 |
| Hypercar (236,1353) | M1 Pro / M4 Pro | 127 | 79 | 37 | 12 |
| Watch (1967,1324) | M1 mini / M4 Pro | 0 | 0 | 0 | 0 |
| Watch (2023,536) | M1 mini / M4 Pro | 0 | 0 | 0 | 0 |

### Paired wall times

Warm process medians in seconds, four pairs per row after one warm-up per version. A is original and B is revised. Order was AB, BA, BA, AB. The output did not vary within a version on each machine. All completed with zero tile retries. The M4 Watch revised series includes a 6.119 s outlier. Four pairs cannot establish a speedup.

| Scene | Device | Original | Revised |
| --- | --- | ---: | ---: |
| Hypercar | M1 Pro | 6.996 | 6.991 |
| Hypercar | M4 Pro | 1.937 | 1.959 |
| Watch | M1 mini | 12.241 | 12.207 |
| Watch | M4 Pro | 1.600 | 1.556 |

### Other workstreams

- [Grid Fill](PARITY_GRID_FILL.md) now reached the same 280 marked faces through the editor controller, MCP and Python. The controller ran offscreen with simulated device recovery. The visible dialog remains unverified.
- [Shared placements](PARITY_GEOMETRY_SOCKETS.md#w05-at-the-million-placement-limit) reached one million in the CPU test. A separate Metal residency check verified an 80 MB page and reuse on unchanged redraw. Exact-depth picks previously disagreed for reflected-first instances. The corrected CPU fallback follows the visible winding order within a batch.
- [Animation exchange](PARITY_BLEND_INSPECT.md#muted-groups-on-blender-nla-strips) now refuses muted groups bound to NLA strips. The offscreen controller rejected three unsupported cases before writing and preserved all eleven sources on cancellation. Eight controls reopened and matched all 676 positions.

### Release quality replay at `35d01bdd0`

A separate run using the revised Release libraries and the original Cycles serial session reached the same passing sample counts at both error targets. The embedded shader was checked against the standalone Metal source. At 5% the new Metal median was 0.088 s (0.076–0.142) and CPU was 0.124 s (0.112–0.172). At 2% Metal took 0.753 s (0.645–0.815) and CPU took 0.927 s (0.906–1.410). Worst Metal relative RMSE at 2,048 samples was 1.683%. The different system loads preclude attributing timing changes to the sampling correction.

The rebuilt Release CLI ran the delivery protocol below. The two 4K outputs used in the cross-device study matched the corresponding revised sidecar PNGs byte for byte. Each fresh repeat, odd crop, interrupted restart and cached replay passed the pixel checks at both sizes.

| Scene | 4K first / repeat | 8K first / repeat |
| --- | --- | --- |
| Watch | 1.87 / 1.48 s | 7.01 / 6.11 s |
| Hypercar | 5.49 / 1.61 s | 8.72 / 8.09 s |
| Forest | 2.46 / 2.50 s | 7.19 / 6.40 s |
