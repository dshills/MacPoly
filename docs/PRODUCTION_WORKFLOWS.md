# Production workflow benchmarks on Apple silicon

The first question is how long an artist waits between changing a shot and seeing the result. The second is whether the change survives saving, undo, export and restart. These are automated local measurements. Human task time, discovery, final-quality animation, actual display presentation and release qualification remain open.

## Results from the first five projects

The M4 Pro used application code at `ec4dcd8d5`, the Release CLI with SHA-256 prefix `32bb8036cc8b` and shader `40632cbc59c0`. The native host used the Debug app library built with the same editor and rendering code before the CLI-only staging change. The native [Quick Render test](../Scripts/Parity/workflow_preview.swift) uses a nonactivating SwiftUI panel. It sends real editor commands, polls every 5 ms for a replacement draft and a completed refined image, writes a disposable copy and checks the reopened semantic hash. The panel keeps the scene open. API automation and a Release CLI process have different costs.

| Project and revision | Command | To draft | To refinement | Revised PNG | Cache restart | Native replay differences |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Hypercar, move four wheels and brakes | 1.8 ms | 68 ms | 2.073 s | 400 ms | 123 ms | 10/12 |
| Watch, 56 to 70 mm | 2.5 ms | 69 ms | 2.106 s | 350 ms | 141 ms | 2/12 |
| Lounge, daylight to 1/8 | 2.6 ms | 71 ms | 2.098 s | 391 ms | 151 ms | 6/12 |
| Autumn Island, thin trees and widen crowns | 2.9 ms | 39 ms | 0.662 s | 347 ms | 116 ms | 0/12 |
| Mira, revise nine wrist keys | 138.2 ms | 328 ms | 0.695 s | 359 ms | 209 ms | 0/12 |

Native times are medians of 14 changes per project. Each session opens a separate host process, applies one prepared revision and runs three undo/redo pairs. Two runs reverse the order within the Watch/Lounge and Hypercar/Autumn/Mira groups. Durations start just before the command. They include the command in both preview columns. Draft availability excludes the initial load. The first Watch draft took 6.328 s and 0.458 s in the two sessions. The first Mira draft took 5.418 s and 0.624 s. These are observed startups, without forced cache eviction. The app's refinement delay is included. Mira command medians were 137.8 and 138.5 ms. Profile its editor work and the first preview separately in an optimized app before changing renderer settings.

The native [independent replay check](../Scripts/Parity/workflow_replay.py) failed exact decoded RGBA comparison on 18 of 60 undo/redo frames. Hypercar differed by up to three pixels and Lounge by up to two, each with a maximum one-level channel change. The worst Watch result differed on 32 of 331,776 pixels with a maximum 12-level change. Keep this check red until resolved. All native undo/redo scene hashes and reopened copies matched. The test records any differing images before returning a failure.

The [Release delivery test](../Scripts/Parity/workflow_delivery.py) uses 768 × 432 Metal previews with 256-pixel tiles, four samples, four bounces and default denoising. Frame 10 is used for Autumn Island, frame 40 of Wave for Mira, and frame 0 for the other three. The revised PNG column is the median of three launches without checkpoints, through process exit. Mira's three launches took 3.354, 0.359 and 0.337 s. The restart column is one launch with a full cache. Each seven-run sequence includes an original, three revised previews, a new cache for the original, an edit using that cache and a restart of the edit. All 35 files decoded. Repeats matched within their scene and edit state, each revision visibly changed the image, no stale tiles were reused, and each restart reused all six. This is a preview workload. It does not estimate the time for a finished movie.

## Authoring checks and Blender 5.3 controls

- [Hypercar](../Scripts/Parity/workflow_hypercar.py) widened the front and rear tracks by 40 and 60 mm. Independent GLB reimports checked 39 mesh transforms, material slots, triangle counts and mesh sharing. Eight undo and redo steps recovered both states. Export without loss approval was refused. Automated open, edit, save, inspect and export across fresh processes took 0.291–0.992 s in MacPoly and 2.248–4.193 s in Blender over three trials. Blender started from a GLB conversion with lighting and pattern losses.
- [Watch and Lounge](../Scripts/Parity/workflow_shots.py) used three fresh MCP edit/save sessions per shot and reopened copies for inspection. Invalid lens and light values were refused. All untargeted scene content was preserved. Mean Lounge luma fell 38.3%. The [Blender control](../Scripts/Parity/workflow_shots_blender.py) repeated the numeric edits in-process three times from converted geometry. It restores an omitted area light for the relative change. The lighting and materials differ, so compare edit persistence only.
- [Autumn Island](../Scripts/Parity/workflow_autumn.py) reduced 860 trees to 645 at frame zero. Growth reached 731 at frame ten. All 21 seeks matched the expected counts and Blender visibility IDs and positions. MacPoly evaluated a live graph. Blender replayed visibility keys on a baked GLB.
- [Mira](../Scripts/Parity/workflow_mira.swift) used the bundled public character preset, with a separate [camera fixture](../Scripts/Parity/workflow_mira_camera.swift) for previewing the hand. Both GLB deliveries passed 741 joint comparisons within 0.1 mm. A duplicate key was refused. The Blender control started from baked motion. MacPoly solved live IK and included a reimport audit. This does not validate foot contact between frames.

## M1 mini comparison

The mini used its earlier H Release `f86d61e6…`, same shader prefix, same Metal preview settings and original frame 0. Times include launch through exit. Each row covers three no-cache launches, one empty cache and one full restart. All five images per scene were identical on that machine, without retries or resets. No images were transferred. Different local builds and scenes prevent a device speed ranking. Mira was generated only on the M4.

| Original | Three launches, ms | Empty cache, ms | Full restart, ms | Peak RSS, MB |
| --- | --- | ---: | ---: | ---: |
| Hypercar | 1281, 1290, 1290 | 1337 | 266 | 158 |
| Watch | 7733, 1324, 1329 | 1365 | 284 | 187 |
| Lounge | 1809, 1820, 1817 | 1854 | 301 | 147 |
| Autumn Island | 3430, 979, 997 | 1028 | 205 | 112 |

## Refinement and recovery

The native panel first shows a raster draft. When idle it gives a second input 100 ms to arrive before starting the selected renderer. Revisions during an active update retain the 350 ms settling period. The 85 ms draft limit applies between drafts. A completed draft can proceed directly to refinement once the input has settled. Neither output dimensions nor tracing settings change.

The workflow records command return, draft observation, refinement onset and final image availability on the main actor. A five millisecond poll can miss a short stage. Missing observations are unknown. The initial panel time omits package load, which is reported separately. `untilPanel` includes the test host, document setup and panel construction. The host can optionally call the app's asynchronous shader preparation before initializing AppKit. Always record the mode. A new process does not guarantee a cold system shader cache.

### Native panel

On the M4 Pro, each on-demand Debug run used a fresh host and the same original and revised projects. Times in milliseconds are medians across one edit and three undo/redo pairs. The observation starts just before the command and includes editor work. The second run used the preview change alone, before the skin optimization. The order and host load were not randomized.

| Project | Refined before | Refined after | Draft after | Refinement started |
| --- | ---: | ---: | ---: | ---: |
| Watch | 2128.8 | 1840.8 | 67.8 | 119.4 |
| Lounge | 2140.7 | 1779.3 | 63.3 | 117.4 |
| Hypercar | 2038.3 | 1817.4 | 67.2 | 111.8 |
| Autumn Island | 667.6 | 414.7 | 43.1 | 112.6 |
| Mira | 716.6 | 552.4 | 338.5 | 338.5 |

First draft startup ranged from 142 ms to 2.70 s before and 121 ms to 7.47 s after. These single observations include uncontrolled shader caches. All five revised scene JSON documents matched between runs. Exact replay failed on 14/30 undo and redo images before and 11/30 after, including a worst case of 32 pixels with a maximum channel difference of 12 on Watch. Comparing corresponding images across runs, 16/40 differed by at most four pixels and one channel level. The replay check still requires exact equality.

The extended probe follows the save check with 21 alternating undo and redo commands separated by 30 ms sleeps. It retains the saved revision on disk and finishes on the original in memory. It counts distinct drafts observed at input intervals, so short-lived drafts can be missed. The decoder checks the last image against the original and separately rejects a stale edited frame. Set `MACPOLY_BENCH_BURST=0` for the earlier workload.

### Integrated panel and pose checks

Two runs on application revision `ee6cbd0ae` enabled launch preparation, reversed the project order and ran during a Release build. Each row gives both panel-open draft times, medians over 14 settled inputs and the number of drafts observed during each 21-command burst. Values are in milliseconds except for counts. Compare the two launches directly. Shader caches were shared across processes.

| Project | First drafts | Command | Draft | Refined | Burst drafts |
| --- | ---: | ---: | ---: | ---: | ---: |
| Watch | 760 / 805 | 2.9 | 70.2 | 1955.6 | 5 / 5 |
| Lounge | 289 / 445 | 2.9 | 112.0 | 2831.5 | 5 / 3 |
| Hypercar | 318 / 324 | 1.9 | 65.1 | 1765.6 | 6 / 5 |
| Autumn Island | 116 / 142 | 3.0 | 42.9 | 425.6 | 6 / 6 |
| Mira | 681 / 650 | 14.2 | 77.7 | 317.4 | 7 / 6 |

All 210 rapid commands produced the expected undo counts and settled on the original scene. Four of ten final burst frames missed exact replay. Lounge differed by one and three pixels and Hypercar by one pixel twice, each at a maximum channel difference of one. Of the regular undo/redo frames, 20/60 differed. The worst remained Watch at 32 pixels and 12 channel levels. These results do not qualify exact replay. The native shortcut, pause, orbit, dimensions, stop during refinement, immediate cancellation and restart checks passed.

Lounge remained variable after compilation. Four fresh processes used the same build and ran with startup shader preparation on, off, off and on. First drafts arrived in 9.585, 1.745, 0.449 and 0.274 seconds. Median refined times per run were 2.718, 2.767, 1.862 and 1.803 seconds. The large variation within both modes prevents assigning the delay to shader preparation. A separate trace reached `OverlappingSurfaces.transportMarks` during a light edit. Fresh evaluations change scene identity, so that work is a candidate for direct timing. The trace had too few samples to establish its share of the delay.

Mira's wrist edit previously invalidated all three skins. The updated evaluator compares the solved joint matrices used by each skin while retaining the original checks for shape drivers, binding, joint order, inverse binds, rig placement and mesh inputs. It falls back to the complete pose when the usable joints are uncertain. Hair and skirt now reuse geometry while the body updates. Both cached meshes matched independent cold solves. A separate native Debug run measured 13.8 ms to commit, 13.9 ms to undo and 13.6 ms to redo.

The Release CPU probe alternated the two statically linked versions in four pairs after the foreground build finished. Each version supplied 28 timed solves per case. Median alternating-pose evaluation fell from 7.187 to 1.758 ms. Unchanged poses took 0.366 and 0.342 ms. In a prior run during compilation those medians were 6.799 and 3.984 ms for alternating poses and 0.374 and 0.768 ms for unchanged poses. Keep the idle and loaded results separate. These times exclude drawing and input handling.

The independent motion check retained 9.03467 mm of fingertip travel between poses, checked 741 joint positions, refused a duplicate key and verified undo, redo and reopening. Blender 5.3 measured a maximum error of 0.000562 mm on the MacPoly GLB at the 13 sampled poses. This check excludes contact and subframes.

### Release delivery on the integrated revision

The M4 Pro Release CLI built at `ee6cbd0ae` (binary SHA-256 prefix `648ea151b09a`) delivered all 35 Metal previews. The changed, repeated and restarted images matched the corresponding states exactly after decoding. No edit reused an original tile. All five restarts reused six tiles. Watch and Lounge also passed the independent MCP edit, refusal and persistence checks. The combined script still exits with a failure because the native panel misses exact pixel replay.

| Project | Revised PNG median, ms | Full restart, ms |
| --- | ---: | ---: |
| Watch | 366 | 146 |
| Lounge | 388 | 130 |
| Hypercar | 379 | 145 |
| Autumn Island | 366 | 123 |
| Mira | 346 | 217 |

These are 768 × 432 preview deliveries including process startup. The three revised launches can hide individual slow starts. Mira took 1272, 345 and 346 ms. They do not measure the Debug panel or final-resolution output.

### M1 mini

The separate Release worker used its retained build `f86d61e6`. It launched the original Watch and Lounge packages in alternating order 12 times each. All 24 matched their saved RGBA references. No warnings, resets or retries occurred. The median and nearest-rank p95 times to exit were 1.322 / 1.338 s and 1.815 / 1.828 s respectively. Interrupting Lounge after two tiles left no final PNG. Restart reused both tiles and produced the exact image in 1.274 s. Fresh process peaks were stable. This cannot measure leaks in a long-lived editor.

For the quality check, each cell shows seconds through PNG delivery and mean absolute error in decoded 8-bit RGB channels. Each sample count used one fresh process, at 768 × 432, four bounces, 256-pixel tiles and default denoising. The 32-sample frames provide a convergence reference with overlapping sample sequences. They cannot establish physical correctness. These are independent render costs. The panel does not currently accumulate all these passes.

| Samples per pixel | Watch time / error | Lounge time / error |
| ---: | ---: | ---: |
| 1 | 0.512 / 9.700 | 0.672 / 10.672 |
| 2 | 0.883 / 5.981 | 1.118 / 5.729 |
| 4 | 1.319 / 4.381 | 1.818 / 4.311 |
| 8 | 2.117 / 3.159 | 3.051 / 3.217 |
| 16 | 3.599 / 2.088 | 5.467 / 2.207 |
| 32 | 6.559 / reference | 10.270 / reference |

### Endurance checks

- Hypercar ran a scripted 25-frame CPU loop at 256 × 144 with four samples. An interrupt at frame 12 preserved the previous 12 images. Restart rejected a damaged tile and another frame's valid tile. Republishing a substituted PNG reused all 40 tiles. All 921,600 decoded pixels matched fresh renders with a different grid. The driver detects the wrong PNG. The renderer enforces overwrite refusal and verifies tiles. This exercise excludes GPU movie delivery.
- Autumn Island ran 120 sessions followed by an 80-session repeat with a persistent CPU evaluator and fresh history after each save. All 8,000 edit/undo/redo cycles, 40,200 forest checks, 200 reopens and 200 stale-writer refusals passed. Cache estimates plateaued after 40 sessions. Maximum physical footprint was 101.3 and 120.3 MiB. The first run had 34 seeks over 100 ms, with the slowest at 439 ms. The repeat peaked at 54 ms. The cause of the stalls is unresolved.

A third, instrumented 80-session run added process CPU time and mesh queue counters. It passed another 3,200 cycles. The 6,400 seeks took 0.96 ms at the median and 2.08 ms at p95. The slowest took 59.60 ms wall time but only 2.44 ms of process CPU. None of the slowest five required a new mesh evaluation. Test scheduling and waits before attributing these stalls to cache eviction.

Run the following after creating the matched Mira fixtures and defining `out`, `p` and `cli` as below. Give each run a fresh output path.

```sh
python3 -B Scripts/Parity/workflow_car_endurance.py "$cli" "$out/loop"
python3 -B Scripts/Parity/workflow_forest_endurance.py "$p" "$out/forest-long" --sessions 120
bash Scripts/Parity/workflow_edit_latency.sh "$out/framed"
PRODUCTS="$p" LIBRARY_ONLY=1 bash Scripts/Parity/workflow_edit_latency.sh "$out/framed"
bash Scripts/Parity/quick_preview.sh
MACPOLY_BENCH_PREPARE=1 bash Scripts/Parity/workflow_preview.sh "$out/prepared"
python3 -B Scripts/Parity/workflow_replay.py "$out/prepared"
```

## Reproducing a run

Use a fresh directory per pass, a Debug app with its debug library, and Release MacPolyCLI products. The two builds share the same tracked Xcode project. Use FFmpeg for independent decoding and a local Blender installation for controls. Serialize native and Metal jobs. Keep the authoring output even when the exact replay command returns a mismatch.

```sh
p="$PWD/.build/DerivedData/Build/Products/Release"
cli="$p/macpoly"
out=$(mktemp -d "$PWD/.build/workflows.XXXXXX")
python3 -B Scripts/Parity/workflow_hypercar.py "$cli" "$out/car"
python3 -B Scripts/Parity/workflow_autumn.py "$p" "$out/forest" --cli "$cli"
PRODUCTS="$p" bash Scripts/Parity/workflow_mira.sh | tee "$out/mira.log"
mira=$(sed -n 's/^Mira workflow in //p' "$out/mira.log" | head -1)
xcrun swiftc -parse-as-library -swift-version 6 -O -target arm64-apple-macos15.0 \
  -module-cache-path "$out/modules" -I "$p" -I Sources/PolyGeometry/include -L "$p" \
  -lPolyExchange -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Parity/workflow_mira_camera.swift -o "$out/frame"
"$out/frame" "$mira" "$out/framed"
bash Scripts/Parity/workflow_preview.sh "$out/panel" \
  Hypercar Examples/HypercarStudioReveal.macpoly "$out/car/Wide.macpoly" \
  Autumn docs/milestones/P06-AutumnIsland.macpoly "$out/forest/Growth.macpoly" \
  Mira "$out/framed/Source.macpoly" "$out/framed/Edited.macpoly"
python3 -B Scripts/Parity/workflow_replay.py "$out/panel"
```

Run the following groups separately so a failed exact replay never hides the independent delivery results.

```sh
python3 -B Scripts/Parity/workflow_delivery.py "$cli" Examples/HypercarStudioReveal.macpoly "$out/car/Wide.macpoly" "$out/car-render"
python3 -B Scripts/Parity/workflow_delivery.py "$cli" docs/milestones/P06-AutumnIsland.macpoly "$out/forest/Growth.macpoly" "$out/forest-render" --frame 10
python3 -B Scripts/Parity/workflow_delivery.py "$cli" "$out/framed/Source.macpoly" "$out/framed/Edited.macpoly" "$out/wave-render" --frame 40 --clip "Mira Wave"
bash Scripts/Parity/workflow_preview.sh "$out/shots"
python3 -B Scripts/Parity/workflow_shots.py "$cli" "$out/shots" "$out/shot-results"
```

For the Blender numeric controls, create only disposable conversion files and record the explicit lighting and material losses.

```sh
mkdir "$out/controls"
for name in CinematicWatchMacro MidCenturyLounge; do
  "$cli" export "Examples/$name.macpoly" --format glb --output "$out/controls/$name.glb" \
    --allow-loss lighting --allow-loss materials --json > "$out/controls/$name.glb.json"
done
/Applications/Blender.app/Contents/MacOS/Blender -b -t 2 --factory-startup --disable-autoexec --offline-mode \
  --python-exit-code 1 --python Scripts/Parity/workflow_shots_blender.py -- "$out/controls"
```
