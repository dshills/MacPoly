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
