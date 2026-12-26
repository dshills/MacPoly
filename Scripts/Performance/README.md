# Release performance comparison

Run from the repository root on Apple silicon with a Metal device. Build the
MacPoly scheme in Release for each revision with separate derived data directories.
Keep the same compiler, architecture and settings. Use the newer checkout to run
both sides. Allow about 1 GB for the two sets of images and geometry.

```sh
Scripts/Performance/compare.sh .build/previous .build/current .build/comparison-run
```

The output directory must be new. Each input directory should contain
`Build/Products/Release` with the Swift modules and static libraries. The first
side performs a full evaluation for every camera change. The second uses the
camera-only API. Both call the same API for every other operation.

* **Orbit** measures 40 camera changes after five warmups on 4,096 linked
  cubes at 1920 × 1080. The first interval covers scene evaluation. The second
  covers the entire operation through a fence on the viewport's Metal queue.
  It excludes AppKit input dispatch, SwiftUI layout and physical display timing.
  The last packet is checked against an independent full evaluation.
* **Film** uses the bundled Hypercar Studio Reveal scene at 3840 × 2160.
  It measures rasterization with readback, opaque PNG encoding, decoding back into
  linear compositor channels, and compositor PNG output. A deterministic 33³
  test color processor exercises padded half-float and four-sample float readback.
  The combined frame and PNG measurement includes rasterization and lossless
  encoding in memory. Every operation has a warmup. See `timings.json` for
  individual samples in milliseconds.
* **Mesh** measures a proportional transform at a fixed radius using dispersed
  selections on seed-421 grids. It times display generation separately. The
  single-vertex case on one million triangles is a control. Timings exclude
  the subsequent canonical hash, verification, editor UI and persistence.

The script fails if the final orbit pixels, raster pixels, decoded PNG pixels,
edited mesh digests, or sampled display vertex and index buffers differ.
Compressed PNG bytes and file sizes may change.

For document I/O and the other standard workloads, run a second comparison.
It builds the current CLI against each set of libraries, so both sides use
the same mesh UUIDs even if the older CLI randomized them. Both library
versions must support the current CLI's APIs.

```sh
Scripts/Performance/native.sh .build/previous .build/current .build/native-run
```

This runs `benchmark --seed 421 --json` on each side. It checks the two reported
mesh digests and package payload sizes and requires passing workloads. The CLI
uses ImageIO for fixture textures because it sets the residual mesh size from
their compressed size. This keeps changes to the production encoder from
altering the geometry in the storage comparison. Keep other workloads quiet
during timed runs. Repeat to check variance.

## Release measurements on an Apple M4 Pro

Median wall times in milliseconds. The reference libraries came from
`2ce4669` and the optimized libraries from `4929bf1`. Results apply to these
workloads on one machine. Actual UI frame rates depend on display timing and
other work on the main thread.

| Workload | Before | After | Speedup |
| --- | ---: | ---: | ---: |
| Proportional edit, 12,000 selected, 250k triangles | 685.30 | 12.93 | 53.0× |
| Proportional edit, 4,096 selected, 50k triangles | 44.04 | 2.30 | 19.1× |
| Display mesh generation, 1M triangles | 38.24 | 11.51 | 3.3× |
| Linked scene orbit through GPU completion | 44.34 | 8.32 | 5.3× |
| 4K raster + PNG in memory | 234.88 | 36.42 | 6.4× |
| 4K PNG encoding alone | 190.08 | 8.89 | 21.4× |
| 4K color-managed raster | 257.94 | 49.31 | 5.2× |
| 4K color-managed raster, four samples per pixel | 281.05 | 87.91 | 3.2× |
| 4K composite to PNG | 235.31 | 38.72 | 6.1× |
| 100 MiB package decode after replacement | 412.72 | 90.21 | 4.6× |
| 100 MiB package decode, 50 repeated reads | 406.02 | 90.49 | 4.5× |

Both storage payloads contained 104,859,058 bytes. No decoded meshes remained
alive after those reads. The storage clocks end at snapshot creation, before
viewport setup. The final orbit frame, raw image buffers, decoded PNG samples,
edited mesh hashes and sampled display buffers matched across builds. The
Hypercar image grew from 3,452,949 to 3,905,210 bytes (+13.1%) because the
parallel encoder favors speed over compression.

Plain rasterization at 4K was essentially flat (28.20 to 28.36 ms), as was
transforming one vertex on the million-triangle mesh (4.95 to 5.05 ms).
The short 1080p solid test on a single 250k-triangle grid was slower in the
paired run (3.37 to 4.35 ms). A follow-up repeated that same 20-view loop
11 times per process, in reference, optimized, optimized, reference order.
After the first loop, both builds sustained about 3.2 ms per frame. Short
runs varied most at startup. The linked-scene orbit gain depends on reusing
an unchanged scene across camera moves.


## Mesh editing, inspection and export

Use the same derived data layout as above. This run compares a second group
of workloads with the same probe programs linked to each build.

```sh
Scripts/Performance/hotspots.sh .build/previous .build/current .build/hotspot-run
```

The table gives median milliseconds on an Apple M4 Pro, starting at
`cea0adc` and including all five subsequent optimizations. The measurements
cover the underlying operations and exclude interactive UI latency.

| Workload | Before | After | Speedup |
| --- | ---: | ---: | ---: |
| OBJ export, 10,000 reflected triangles | 1,677.38 | 8.45 | 198.4× |
| Shrink 500,000 faces | 109.14 | 2.21 | 49.4× |
| Grow 500,000 faces | 72.88 | 2.25 | 32.3× |
| Convert 500,000 faces to edges | 91.66 | 3.00 | 30.6× |
| Select all connected faces from one seed | 58.06 | 25.41 | 2.3× |
| First ray on a fresh mesh | 33.43 | 29.40 | 1.1× |
| 12 rays including index construction | 392.09 | 29.41 | 13.3× |
| Complete mesh inspection | 144.10 | 48.80 | 3.0× |
| 4K EXR, 256 px tiles | 3,852.39 | 286.66 | 13.4× |
| 4K EXR, full width | 1,538.60 | 133.87 | 11.5× |

* OBJ covers preflight, evaluation and in-memory serialization in five trials.
  The harness compares every output byte, including winding and UV records.
* Selection uses seven trials on one million triangles. The dense tests start
  with a contiguous selection. All four sorted ID lists matched.
* Rays and inspection each use five 250,000-triangle grids. The ray cache holds
  one immutable mesh index at a time. Switching targets requires another build.
  Inspection constructs its own index and performs full validation. The harness
  compares hit records, diagnostic IDs, surface area and signed volume.
* EXR measures three synchronized file exports after warmup with 12 float
  channels at 3840 × 2160. Both tile layouts decode to the expected values
  and produce identical file digests across versions. Input generation and
  decoding are outside the timer. Tiled export uses up to 64 MiB of scanline
  scratch space, with direct writes for bands exceeding that budget.

## Studio workflow comparisons

Keep the previous Release products, including the Swift modules, before building the next version. Use new output directories. The delivery and paint comparison spans the APIs introduced after `abf6cb5`. The playback script works on either side of that change.

```sh
Scripts/Performance/studio.sh .build/previous .build/current .build/studio-run
Scripts/Performance/playback.sh .build/previous .build/current .build/playback-run
```

* Delivery includes review, conversion, writes and manifest for a 10,000-triangle mesh. Interrupt just before OBJ and count remaining destination entries. Record the median of five complete packages after one warmup. The new workflow also verifies its staging area.
* Paint times a brush on a 4,096 × 4,096 texture in a 960 × 720 material viewport through a Metal fence. Compare the first update separately from nine warm updates. Check live BGRA, cancellation and committed PNG. Pointer picking, UI dispatch and final compression are outside the live measurement.
* Playback runs 480 full-quality 1080p Kinetic Orrery frames and 240 transform previews, each following 24 warmups. Time through readback, check two pixel digests per 24 frames and verify undo and redo. The default limits are 30% p95 time growth, 64 MiB peak increase, 128 MiB retained growth and 4 GiB absolute peak. See playback.sh for overrides. These offscreen timings include readback.

### Display and launch

Reserve the desktop before running these commands. Each launch run opens five temporary empty windows with isolated recovery. Timing ends when the empty editable viewport has keyboard focus and a presented frame. File system caches may be warm. The display probe shows a borderless Metal window. Run the pair once with no scale option and again with `--double` on both sides in new directories. Use `--screen N` to select another attached display by its zero-based NSScreen index.

```sh
old=.build/previous/Build/Products/Release
new=.build/current/Build/Products/Release
python3 Scripts/Parity/launch.py --app "$old/MacPoly.app" --output .build/open-before
python3 Scripts/Parity/launch.py --app "$new/MacPoly.app" --output .build/open-after --baseline .build/open-before/launch.json --enforce
python3 Scripts/Parity/presentation.py --products "$old" --output .build/view-before
python3 Scripts/Parity/presentation.py --products "$new" --output .build/view-after --baseline .build/view-before/summary.json --enforce
(cd Scripts/Parity && python3 -m unittest presentation_tests)
```

Each display report covers five runs with 60 measured frames per workload, after three warmups per workload. The probe verifies every drawable size and presentation timestamp. A 3840 × 2160 drawable in a 1920 × 1080 point view on a 1× monitor is marked simulated. Physical Retina, display migration and reference-Mac qualification require separate hardware. The default 1080p mode applies PERF-01 budgets. Both modes check opening and footprint, cancellation cleanup when contended and a 20% regression threshold against matching runs. Launch uses the same relative limit and a 3 s absolute median. Quick samples cannot pass enforcement.

### Local qualification

Run `Scripts/check.sh all` for the automated gates and disposable recovery tests. Reserve keyboard and pointer for `Scripts/check.sh ui`. The accessibility checks read selection domain changes and exercise keyboard cancellation. They do not establish VoiceOver or physical input coverage. Use `Scripts/package.sh --local-signed` and `python3 Scripts/verify_dmg.py DIST --commit "$(git rev-parse HEAD)" --output NEW_REPORT.json` for offline signature, private installation and CLI checks. This local procedure leaves notarization, Gatekeeper and clean-machine launch unverified.

For a separate in-process check after a Debug build with the app's debug dylib, run `MACPOLY_DERIVED_DATA=.build/artist/DD Scripts/Parity/interaction.sh` with the actual derived-data directory. This check uses an invisible window, events sent directly to its viewport and a temporary recovery repository. It verifies AppKit accessibility values and the recovered copy independently of Xcode's UI runner. See [local results and limitations](../../docs/STUDIO_BENCHMARKS.md).

### Stroke completion, solid shading and import measurements

Use `829b896` as the previous build. Preserve both sets of Release libraries and modules, then run the same inputs against them.

```sh
Scripts/Performance/stroke.sh .build/previous .build/current .build/paint-commit
Scripts/Performance/import.sh .build/previous .build/current .build/import-timing
```

The stroke test checks six exact 4096² output hashes and exercises undo and redo. The first stroke is timed separately. Immediate undo and redo can use the bounded PNG cache. The import test generates 240 OBJ sections, checks bounds, counts undo steps and verifies both history directions. It times parsing and publication separately from UI reevaluation. For the old importer, all parsing and each object command ran on the main thread.

Pass `--solid` after the output folder when invoking the Orbit executable from `compare.sh` for the 250,000-triangle scene. Build both executables without `-DBASELINE` when comparing shading alone. Use a fresh output folder per trial and compare the final `orbit.bgra` files. The CPU timer spans camera reprojection and the full timer includes a GPU fence. Neither measures physical presentation.

### Mesh editing and UV selection

Keep separate Release products for `a90d967` and the updated checkout. Run `Scripts/Performance/modeling.sh .build/previous .build/current .build/mesh-timings` with a fresh output directory. It compiles each workload against both sets of modules. The local M4 Pro measurements below exclude UI events, drawing and reevaluation. Other compilation overlapped the measurements.

| Fixture | Previous | Updated |
| --- | ---: | ---: |
| [Weld](../../docs/MESH_EDITING.md), 12,000 exact duplicates | 85.44 ms, lost 1 point and 2 layers | 0.59 ms, preserved all three |
| [Select Similar](../../docs/SELECT_SIMILAR.md), 30,000 edges | 9,999 individual picks after the seed | 1 command, 1.40 ms |
| [Region to Boundary Loop](../../docs/SELECT_REGION.md), 512 required edges | Domain switch differed by 32,512 edges, 0.63 ms | Exact, 2.71 ms |
| Loop to Region, 16,384 required faces | Domain switch differed by 16,384 faces, 0.26 ms | Exact, 7.84 ms |
| [Bridge](../../docs/MESH_EDITING.md), 2,048 quads without cuts | 33.66 ms | 6.67 ms |
| [UV island](../../docs/UV_ISLANDS.md), 1,024 faces | 1,024 simulated face picks, 2.63 ms | 1 pick, 0.24 ms |

The region rows compare selection accuracy against the closest previous command. Generic domain switching remains available for its original purpose. Individual pick counts describe selected workflows, not measured user time. The weld input stresses coincident points. Other distributions have different costs.

## Layered mesh editing

Run `Scripts/Performance/attributes.sh OLD_DERIVED_DATA NEW_DERIVED_DATA NEW_OUTPUT_DIRECTORY` with two arm64 Release builds. The fixture adds a second UV map, selects it for rendering and adds per-corner RGBA. Each row times one geometry operation after a warm-up and reports the median of seven calls. Outside timing, the harness checks mesh validity, layer metadata, active and render UV choices and sample counts. See `MeshLayerTests` for sample values, pinning, seams, map name collisions and transaction checks.

Local timings in milliseconds against 4bed2c9. The plane has 10,000 quads. Separate takes half and Join appends a second grid. Extrude and Inset use one cube face, Bevel uses all twelve cube edges and three segments.

| Operation | Before (layers missing) | After (layers retained) |
| --- | ---: | ---: |
| Apply scale | 7.6230 | 3.5353 |
| Reflect | 7.2805 | 4.5395 |
| Move one corner | 1.0816 | 1.2285 |
| Flip normals | 7.2886 | 4.6351 |
| Recalculate normals | 7.8852 | 4.0278 |
| Extrude | 0.0145 | 0.0132 |
| Inset | 0.0107 | 0.0109 |
| Loop cut, three cuts | 7.8723 | 8.2285 |
| Bevel | 0.0793 | 0.0702 |
| Separate | 9.3733 | 6.1382 |
| Join | 17.0772 | 11.7126 |

The earlier geometry results failed the layer check in all eleven cases. The editor guarded against committing missing layers and blocked layered joins and separations. These measurements exclude the editor and undo history. Small cube operations are particularly sensitive to timing noise. The comparison ran during a local build.

## Speed targets

`speed.py` measures what people wait for in the reference scenes and says pass or miss for each target in `speed_targets.json`. Build the MacPoly scheme in Release first. Run it on a Mac on power that nobody else is using.

```sh
python3 Scripts/Performance/speed.py measure --cli .build/dd/Build/Products/Release/macpoly --output .build/speed/run
python3 Scripts/Performance/speed.py report .build/speed/run
```

A run can be stopped and started again with the same command. Finished parts are kept. `--scenes`, `--parts` and `--runs` limit the work, and `--quick` only tries the script. Put a command that takes turns on a shared Mac after `--wrap`. Every part runs alone in a fresh process. Its result records the load, how busy the graphics chip was just before, and the processor use of other programs, and is marked quiet only when both were low.

| Part | What is timed |
| --- | --- |
| live | Opening until the first picture, turning the view for 100 frames, and dragging a material, light and position, at 2560 by 1440. Then the same turn without effects and with a quarter of the pixels. |
| traced | The ray traced view after the view turned: the first picture, then 1 to 64 samples. |
| reference | The 4,096 sample picture without denoising that final pictures are compared with. Made once. |
| final | 1920 by 1080 pictures with 16 samples and then twice as many each time, once with and once without the denoiser, until each is clean or stops getting better. After three plain pictures it goes straight to the samples that should be clean. Then 3840 by 2160 and three animation frames with those samples. |

Things to know when reading the numbers:

- The live view is the app's own canvas without a window. Each time ends when the graphics chip has finished. The wait for the display and for the app's panels comes on top.
- Opening does not include starting the app. The file is usually already in memory, so a first open after a restart takes longer.
- Clean means a similarity (SSIM) of at least 0.98 at full size. For judging light in the ray traced view it means 0.95 against the same view after 256 samples, with both reduced to a quarter of the width and height. Look at the pictures too: a score does not see every blotch.
- 4K and animation reuse the samples that were clean at 1080p. Flicker is not measured.

Before merging, `guard` measures two Release builds in turns and reports each wait that got more than 5 percent slower and each picture that changed.

```sh
python3 Scripts/Performance/speed.py guard --before OLD/macpoly --after NEW/macpoly --output .build/speed/guard
```

### Realism and the ruined chapel

Run the same revision of the scene scripts against both binaries. The scene scripts build geometry locally, including the broken vault, stained glass, ivy, benches and rubble. No downloaded assets or installed material library are needed.

```sh
python3 Scripts/Performance/realism.py --binary "$BEFORE" --out .build/chapel-a --scene RuinedChapel --plain-only
python3 Scripts/Performance/realism.py --binary "$AFTER" --out .build/chapel-b --scene RuinedChapel --plain-only --reference .build/chapel-a
python3 Scripts/Performance/realism.py --binary "$AFTER" --out .build/realism-pair
```

The first two runs compare the same plain scene across versions. Omit `--plain-only` on both once both binaries support `make_realistic`. The last run compares the original and treated chapel and still life within one build. Each saves the editable projects, renders and timings. Use an empty output directory. To make a larger proof, set `--width 2400 --spp 64`.

The default is a 1152 × 720 picture, 24 samples and eight bounces with denoising. The first render is reported separately from the median of three warm runs. Compare the same resolution, sample count, camera and scene revision on both sides. With `--reference`, the paired detail crop shows the previous version on the left and the new one on the right. Similarity is one minus the mean absolute RGB error divided by 255. Below 0.98 the command fails by default. The report also records RMS error and the fraction of pixels where a channel changed by more than ten levels. Review both the nave and the fine stained glass visually before accepting a changed reference.

### Detailed figure creation

With the Release PolyCore and PolyGeometry products already built, run
`Scripts/Performance/figures.sh .build/DD .build/Figures 5`. Each line reports
the case, elapsed milliseconds, vertex and face counts, and mesh content hash.
The timer covers the full figure, including hands, skinning and expressions.
Validation and hashing run separately. Compare the same configuration and
machine across revisions. The script fixes the mesh ID and enables deterministic
Swift hashing for the benchmark process only.

### Open surface classification

Run `Scripts/Performance/surface-rims.sh` on macOS for seven optimized trials
of each fixture. An optional path to another copy of OpenSurfaces.swift
lets you compare revisions under the same compiler. It reports median
milliseconds for one surface classification, excluding mesh generation and
drawing. Cloth and ribbons have long shared seams. Petals stress separate
boundaries, and the doubled sheet exercises cancellation on closed surfaces.

## Storybook character preview

Use the build products directory containing the Swift modules and static
libraries. Run both revisions with the same configuration and compiler.

```sh
Scripts/Performance/storybook.sh .build/DerivedData/Build/Products/Release .build/storybook 3
```

Each row times a fresh fitted character with the blouse, train and braids,
then the shoulder carry with hair motion, the fitted grip and mallet, and
the expression. The fit includes the Defiant face and its expression controls.
The final column of stage timings measures applying Smirk at 48% to the
cached pose, as in the picture sheet.
The total excludes landmark detection, image rendering and mesh validation.
Object and triangle counts help identify changes in the work being timed.
