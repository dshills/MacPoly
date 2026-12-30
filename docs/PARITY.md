# Blender parity evidence log

[Production scorecard](PARITY_SCORECARD.md) · [Implementation plan](../specs/BLENDER_PARITY_PLAN.md) · [Acceptance](../specs/BLENDER_PARITY_ACCEPTANCE.md) · [Historical audit](BLENDER_COMPARISON.md)

## When a Blender comparison disagrees

Keep compatibility and correctness as separate results. Record the Blender build, input, units, coordinate system and settings. Choose an expected result from the workflow or an independent calculation before comparing outputs. Preserve the smallest failing input and measure both applications against that expectation.

| Case | Independent check | Compatibility check |
| --- | --- | --- |
| [Curve placement](PARITY_GEOMETRY_SOCKETS.md) | Two perpendicular unit directions bisect at 45°. Scaling the path and spacing together leaves directions unchanged. | Compare instance axes and positions, accounting for each application's forward axis. |
| [Glass](PARITY_TRANSPORT.md) | For transmission through a smooth, parallel pane in air, check Snell refraction, Fresnel probabilities and cancellation of the two index factors. | Compare linear images with Filter Glossy both off and on. A closer match alone cannot establish optical accuracy. |
| [Shared materials](PARITY_BLEND.md#editing-a-shared-material-after-export) | Write down which objects should respond to a mesh edit. Verify object order, sharing and assignments, including empty overrides. | Reopen the exported file in Blender and edit the shared material. Matching the initial view can hide broken links. |

If both applications fail an independent check, keep the case open even when their outputs match. If only Blender fails, verify the setup and repeat on another build when available. Keep the independently verified behavior in MacPoly and document any compatibility difference. If there is no independent expectation, report the observed difference and leave correctness unresolved. These checks do not change the release thresholds.

## P00 · Baseline tools integrated, qualification open

Run from the repository root on an Apple silicon Mac with Xcode, XcodeGen, Python 3 and Blender 5.3.0 build `02f0899d78e3`. Use a fresh run directory and an idle machine. Preserve all output including failed trials outside the checkout when archiving a campaign. Do not overwrite the historical audit. See [catalogue review](PARITY_CATALOGUE.md) for the inventory lock and [fixture decisions](PARITY_DECISIONS.md) for risk investigations and reproduction steps.

```sh
run="$(mktemp -d "$PWD/.build/parity-run.XXXXXX")"
export MACPOLY_REPORTS_DIR="$run" MACPOLY_BENCH_DIR="$run/bench"
bash Scripts/bootstrap.sh
bash Scripts/benchmark.sh
python3 Scripts/build_identity.py .build/DerivedData/Build/Products/Release
bash Scripts/check.sh all
python3 -m unittest Scripts.test_build_evidence
export MACPOLY_FIXTURE_CLI="$PWD/.build/DerivedData/Build/Products/Release/macpoly"
python3 -m unittest discover -s Scripts/Parity -p '*test*.py'
python3 Scripts/Parity/catalogue.py check --out "$run/inventory"
python3 Scripts/Parity/fixtures.py --output "$run/fixtures"
python3 Scripts/Comparison/compare.py
python3 Scripts/Parity/campaign.py controls --output "$run/controls"
python3 Scripts/Parity/campaign.py grid --output "$run/w01" --blocks 20
```

Create `.build` first on a fresh checkout. Archive the manifest digest printed before measurement independently. Capture success only means the run finished. On another machine with Python 3 and a copy of the campaign directory, replace MANIFEST_DIGEST with that recorded value and run

```sh
python3 Scripts/Parity/verify.py "$run/w01" --expect-manifest MANIFEST_DIGEST > "$run/recomputed.json"
result=$?
cmp "$run/recomputed.json" "$run/w01/verdict.json"
echo "$result"
```

Verifier exits 0 for pass, 1 for observed failure, 2 for invalid evidence and 3 for unverified. Preserve the original manifest, index, raw files, events and verdict together. The checker derives timing from the trial events. A checksum protects against inadvertent edits. It does not authenticate an operator. The controls command expects two successful replays and three rejected injections. Unit tests also check missing hardware identity, ratio direction and incomplete data.

### Recorded run · 20 December 2026

M4 Pro, 64 GiB, macOS 27.2.1 (26B131), Xcode 27.2. P00 working tree based on `f37776d`. Release 9.6.0 (960). App executable SHA-256 `cc56a95bd4c3023427badfe8d5ff0dc576d874892652f80ab47d66c57f42d37e`, CLI/helper `ba5179217f341aded0693f963b5dce50b867de64d13255dba3ed35bf727382b3`. Identity checks and Release benchmarks completed. Debug unit, Metal, recovery, exchange and CLI smoke passed with **14 of 23** historical gates evidenced and nine unverified. All 20 Python tests passed. Both factory inventories matched. The recipe run generated 309 artifacts. Controls rejected cached output, delayed work and a missing texture.

W01 preregistration digest `a9187665bd4388c91010245fbd34d80ca3f67f8cfa6c9e33a224d8d5962a1261`. Twenty balanced paired blocks, two warmups and nine measured trials per side per case, 2,160 measured events. Offline recomputation matched the recorded failure byte for byte. Values are median paired duration ratios (MacPoly divided by Blender), with bootstrap bounds in parentheses. Smaller is better.

| Grid | Mirror | Array | Subdivision |
| --- | ---: | ---: | ---: |
| 32 × 32 | 11.15 (11.02–11.24) | 22.32 (22.13–22.42) | 4.36 (4.33–4.42) |
| 128 × 128 | 124.92 (123.90–126.70) | 216.29 (213.98–220.05) | 7.15 (7.11–7.18) |

All six failed. This diagnostic measures materialization with counts, bounds and sampled position-set checks. It cannot establish topology, attribute, presentation or workflow parity. Some startup work overlapped Debug checks. Repeat in isolation on both tiers before a claim. The original comparison also reproduced the silent loss of Tower motion. The generated fixture pair exported identical GLBs (SHA-256 `bc292f0887b6c812709d17be9986eccc8874616febbf42c89c41fca36cd6204f`).

**Open evidence.** Q01 requires a second Blender version and a manual artist walkthrough. Q02 needs independent operator replay for sign-off. Interactive presentation, additional Mac tier, hardware input, accessibility, UI, sanitizer and external workflow gates require separate evidence. No operation earns parity from the catalogue count or a native benchmark alone.

## P01 · Evaluated motion integrated, qualification open

See [reproduction instructions and before/after errors](PARITY_CONSUMERS.md). On the P00 Mac the Release benchmark completed, 199 tests across the unit and Metal suites passed, and the recovery, exchange and CLI smoke gates passed. The 25 Python parity tests and four build evidence tests passed. Rechecking the catalogue found no drift. UI automation was not part of this run.

The new command `macpoly inspect <package> --clip Turn --frame 12 --json` exposes the origin, column-major matrix and bounds from the same evaluated packet. MCP returns separate pre-constraint and evaluated matrices. In the relocated Windmill, Orbit and Follow Path cases all 882 MCP and 21 CLI checks passed. Six GLBs passed Khronos validation. Blender, OpenUSD and Godot at 240 samples/s passed the motion oracle. **Default Godot resampling still exceeds 0.1 mm** on Orbit and Follow Path.

The Release Metal raster job below produced 48 distinct PNGs in 1.23 s. This is a completion check on one Mac, without a paired Blender timing or image-quality comparison. Use the output directory of `motion.py` as `run`.

```sh
.build/DerivedData/Build/Products/Release/macpoly render "$run/relocated/Orbit.macpoly" \
  --clip Turn --range 0:47 --output "$run/frames" --width 960 --height 540 --samples 4 --json
```

Bake failure, unrepresentable local transforms and cyclic dependencies block export. Animated IK deformation, particles and potentially changing Boolean topology require a single evaluated pose. Multi-format MCP delivery now requires explicit `allowLoss` approvals and checks all formats before replacing a file. Rerun Q03–Q04 after character and simulation integration. Independent deformed markers, animated optics, live editor interaction and full release qualification remain open.

### P01 gallery

[Orrery movie](milestones/P01-orrery.mp4) · [Path-traced still](milestones/P01-orrery.png) · [Synthetic orbit diagnostic](milestones/P01-orbit-check.mp4)

The four-second 1280 × 720 movie uses the bundled Kinetic Orrery, clip OrreryMotion, frames 0–95 at 24 fps, with four raster samples. The still uses frame 12, 256 path samples and six bounces. The diagnostic is a separate 48-frame Windmill test. The deliberately detached Tower moves independently of the rotor. A path-traced movie attempt at 48 samples and five bounces reported a Metal GPU hang on frame 9 and returned exit 6. No failed output was published. Recheck that job independently before qualifying long path-traced sequences.

## P02 · Project safety and incremental evaluation

[View the reopened project render](milestones/P02-jade.png)

On the M4 Pro, all 224 unit and Metal suite tests passed, plus the recovery, exchange and CLI smoke gates. The P01 consumer replay retained its explicit profile pass and the two known default Godot failures. The Debug UI runner built and started, then timed out enabling macOS automation. The image link and pose sheets still require UI verification. Ad-hoc signing uses the standard non-hardened runtime for the Debug UI test runner only. The application and Release configuration retain their original runtime policy.

### Reproduce the storage demonstration

After the Release build, run the following command with a new directory.

```sh
python3 Scripts/Parity/reopen_render.py --output .build/parity/jade-replay
```

The script saves a native copy through MCP, relocates it, reopens both projects in fresh processes and compares identities, hashes, triangle counts and PNG bytes. Both 1600 × 900 Metal renders at 128 samples and six bounces had 9,964 triangles and PNG digest `4cdd0e1406d90eb0f8c02ba5c82d3d7871b2d67674db6826c66aae22453f1ef3`. Compare the two files within the run. Different hardware or image encoders can change the digest. The source remained unchanged.

### What changed

- **Storage.** The migration command publishes a new, disjoint destination only after staging, syncing and reopening the result. It checks authored content before publication. Tests migrated 72 bundled projects plus a legacy 0.9 fixture. Faults at staging, member and manifest writes, sync and publication preserved the source. Unknown required features are refused. Unsupported optional fields are preserved or trigger read-only protection.
- **Image links.** Use File → Manage Image Links. Match an embedded image to the same bytes on disk. Choose Check Folder to explicitly inspect availability. The app keeps the embedded copy for offline use. Make Local removes one link. Pack All removes all links. Undo and redo restore the inventory. Linked projects declare `linked-images.v1` and require reader 1.1.0. Ordinary portable projects keep 1.0.0. Link paths are relative. Neither opening a file nor rendering follows external paths automatically.
- **History.** Document-scoped properties use stable entity IDs. Changes report affected domains, linked users, vertex ranges and estimated bytes. Common edits use sparse inverse data. Structural edits keep snapshot pairs. Saving, undo and redo preserve the current package generation. A request carries window ownership and a serial in addition to the document and revision.
- **Evaluation.** Playback schedules bounded background work and publishes on the main actor. Superseded and closed requests are rejected. `SceneEvaluator(mode: .reference)` computes without inter-evaluation caches. `.differential` compares incremental and reference results and returns the clean result after clearing suspect caches on disagreement. A 10,000-step replay with seed `0xC0DE600D` and a 1 MiB cache passed in 6.77 s with no output differences. Selection and camera edits did no topology work.
- **Resource limits.** The broker accounts for CPU scratch, retained geometry, GPU uploads, cache files and background job slots. It reserves capacity for interaction and reduces admission during memory pressure. The diagnostics panel reports queue time, branch count, transform reuse and pressure. Upload leases follow Metal resource lifetime past cache eviction. Estimates for temporary render targets and non-kernel modifiers are approximate. These limits do not measure all process allocations.

**Remaining scope.** The optional descriptor schema preserves future data. Later phases still need the editors, evaluators and migration logic for those feature families. Linked images currently require identical bytes. P14 owns richer linked-asset updates. Further physical hardware and interactive presentation tests remain open.

**Release timing on this Mac.** The 1M material and 250k solid 1080p p95 times were 13.86 and 4.70 ms at P01. During concurrent movie work the P02 run measured 49.28 and 15.04 ms, missing the 40 ms material target. Two idle reruns measured 18.74 and 9.22 ms, then 20.88 and 9.03 ms. These are local offscreen checks. The slowdown merits investigation in P04 with paired runs and actual presentation timestamps.

## P03 · Editable geometry and modifier cost

[Interval render](milestones/P03-Interval.png) · [Editable scene](milestones/P03-Interval.macpoly)

Interval reuses the floor, plinths, lighting and mesh resources from the bundled Non-Destructive Modifier Atelier. Its three sculptures share a cube. Change the Array angle or scale on Solstice to reshape 257 individual gold plates. Lagoon adds subdivision before replication. The saved copy reopened at 48,250 evaluated triangles. The 1600 × 900 still used Metal path tracing with 192 samples and six bounces.

### Implementation

- The native mesh keeps contiguous editable vertex, edge, face and corner records. Incident lists use flat offset tables. Generated IDs resolve using checked ranges, with a retained reference to the sparse source index. Editing, triangulation and the binary codec still see complete records.
- Replication builds disjoint parallel slices. Reflections reverse face winding and remap outgoing edges and split normals. Welding and bisecting use an explicit clipping path. A source retains one orientation-specific connectivity plan, subject to a 64 MiB combined cap. Transforms, output records, bounds and geometric checks run again for every request. Releasing the source drops its cache reservation. Live outputs own their indices independently.
- Catmull–Clark reuses topology and stencils while a matching child remains alive. Positions, corner UVs and masks are resampled. Subdivision can pin open boundary corners and propagate fully creased edges. The inspector exposes both features. Bevel ignores coplanar internal diagonals when computing miter offsets. The validator and ear clipper switch to a local projection when a steep face would collapse an edge on the dominant plane.
- Swift evaluates under a host triangle budget of one triangle per 768 bytes of the nominal CPU scratch pool, capped at 20 million. Actual byte estimates, memory pressure and index capacity can reject work sooner. Explicit native budgets can exceed the earlier defaults. Passing zero to the C API still requests the original conservative limits. Packages with extended counts, crease flags or pinned corners require reader 1.2.0 and declare `extended-modifiers.v1`. The original import limits for external formats are separate.
- Each clean prefix can be reused under a key covering the base, active operations, quality, referenced geometry and transforms, time where applicable, document and limit. Errors and warnings bypass retention. A smaller limit cannot reuse a successful larger-budget result. Instruments signposts use the `com.macpoly.geometry` subsystem for both the Swift cache and native work.

### Reproduction

Use the P00 build and environment above. Use a new output directory for each run. The grid capture and offline verification commands in P00 are unchanged.

```sh
run="$(mktemp -d "$PWD/.build/geometry.XXXXXX")"
release=.build/DerivedData/Build/Products/Release
clang++ -std=c++20 -O2 -I Sources/PolyGeometry/include -I Sources/PolyGeometry/src \
  Scripts/Parity/geometry_topology.cpp "$release/libPolyGeometry.a" -o "$run/topology"
"$run/topology"
python3 Scripts/Parity/geometry.py --output "$run/corpus"
python3 Scripts/Parity/subdivision.py --sanitize
python3 Scripts/Parity/geometry_models.py --output "$run/models"
python3 Scripts/Parity/w01_topology.py --output "$run/grid-oracle"
python3 Scripts/Parity/w01.py --output "$run/reads" --blocks 20
"$release/macpoly" render docs/milestones/P03-Interval.macpoly --frame 0 --width 1600 --height 900 \
  --engine pathtracer --spp 192 --bounces 6 --output "$run/interval.png" --json
```

### Correctness on the M4 Pro

- All 235 unit and Metal suite tests passed, plus recovery, exchange and CLI checks and 32 Python tests. The Q08 integration test applied level four on a creased cage with a reduced preview, retained the 257-copy suffix and checked canonical mesh data after undo, redo and reopening. Commit intentionally assigns a fresh mesh ID. This Debug sample took 39.0 ms for evaluation and commit, 0.29 ms for undo and redo, and 68.3 ms for verified save and reopen.
- The seed-421 address and undefined-behaviour sanitizer campaign ran 100,000 operations, comprising 50,000 checked outputs, 25,000 rejections and 25,000 malformed inputs. Valid results were fully rechecked. Malformed data went through the full input validator. Separate tests checked every lookup, incidence row and face cycle after rebuilding editable indices.
- Six Blender comparisons covered nonplanar strips with UV and material boundaries, clipping and welding, transformed arrays, 257 copies, creases and level four. Sixteen additional subdivision comparisons had worst position error 1.453 × 10⁻⁷ m. The independent grid verifier compared 80 static and edited outputs including the curved UV seam. The sampled Boolean and bevel surfaces passed both directions and signed volume. The largest observed bevel difference fell from 37.116 mm to 0.016 mm. These are sampled bounds.
- A 128² grid replicated 153 times produced 5,013,504 triangles. The test read every domain and verified refusal with the default and one fewer triangle. Package round-trip at this size remains open.

### Timing scope

These diagnostic runs use the same Mac and Blender build as P00. Each grid run has 20 fresh-process pairs. The original grid probe measures a native materialized kernel against a Blender dependency graph update. It reads coordinates outside the timer. Every ratio is MacPoly time divided by Blender time. Smaller is better.

The first P03 run (manifest `7ef7e32d7b9410a267c6cac4334901d027f1213f12a435d8d504fb279af4ea78`) had larger-grid ratios of 1.224, 1.500 and 0.146 for Mirror, Array and subdivision. Reusing the orientation-specific connectivity plan (manifest `0a713cec73526838bf38f256bcfcebc64dd9aa6131e162800c3a7cef5eee4e8e`) improved these to 0.737, 1.068 and 0.142. Array still missed with a paired interval of 1.037–1.099. Both offline verdicts reproduced exactly.

The separate scene-level smoke test also computes a display packet or Blender loop triangles, then reads all coordinates and UVs. Each cell gives MacPoly / Blender median milliseconds on 128² with two diagnostic pairs after connectivity reuse. The dirty case moves one vertex or changes the first stack parameter. The resident case measures retrieving and consuming a previous result. Swift reads native records directly. Blender copies using Python bulk access into NumPy. This asymmetry affects the resident results in particular.

| Operation | Cache disabled | Changed input | Resident |
|---|---:|---:|---:|
| Mirror | 9.598 / 2.387 | 10.703 / 2.142 | 0.137 / 1.529 |
| Array | 16.451 / 4.049 | 17.591 / 3.880 | 0.239 / 3.174 |
| Subdivision | 17.762 / 19.136 | 18.142 / 8.067 | 0.240 / 3.029 |
| Array and subdivision | 33.104 / 38.425 | 28.272 / 16.396 | 0.469 / 6.185 |

**Remaining work.** All four dirty results were slower. Profile packet construction, hashing, display triangles and attribute transfer. Wider bevel, Boolean, remesh, decimation, split-normal, skin-weight and custom-attribute workflows still need coverage. The offscreen material p95 reached 137.21 ms during concurrent testing. P04 separates actual presentations and contention. Full qualification remains open.

### Final P03 kernel diagnostic

The final candidate avoids clearing the corner storage before the parallel replication pass writes every record. The 20-block grid run has manifest digest `8521a012fa71527eaff91ee2c11b2c5cf5012252c31023b1393672e900a9d040`. Offline verification reproduced the recorded verdict byte for byte. Times below are pooled trial medians in ms. Ratios and bounds come from paired block statistics.

| Grid and operation | MacPoly | Blender | Ratio | Interval | Timing |
|---|---:|---:|---:|---:|---|
| 32² Mirror | 0.0591 | 0.3146 | 0.1850 | 0.1812–0.1870 | pass |
| 32² Array | 0.0828 | 0.3173 | 0.2595 | 0.2502–0.2644 | pass |
| 32² Subdivision | 0.2341 | 1.6141 | 0.1455 | 0.1434–0.1468 | pass |
| 128² Mirror | 0.3263 | 0.5098 | 0.6292 | 0.6049–0.6545 | pass |
| 128² Array | 0.6086 | 0.6220 | 0.9260 | 0.8929–1.0657 | unverified |
| 128² Subdivision | 2.8294 | 19.3127 | 0.1414 | 0.1389–0.1443 | pass |

The final geometry, topology, sanitizer and app suites passed again. Offscreen p95 measured 14.66 ms for solid and 28.43 ms for material. These probes establish local kernel costs and regression coverage only. The scene-level and hardware qualification gaps above still apply.

## P04 · Presented response and document costs

The editor tags presented drawables with input serial, view, scene revision, packet identity, camera signature, quality and upload counts. Object clicks read one GPU ID pixel. Surface tools can request detailed world position, normal and face data. A 60-pose orbit caught repeated signatures for reflected cameras and now has a regression test. Metal tests compare 130 linked instances against a reference encoder in solid and wireframe modes. They produced identical pixels with two draws in place of 130. A local 50k edit staged 102,400 mesh bytes and copied 10.8 MB on the GPU to keep the previous buffer immutable.

Use fresh directories after the Release build. The presentation probes create a temporary visible 1920 × 1080 pixel window. Keep it on the same display and allow it to finish.

```sh
out="$(mktemp -d "$PWD/.build/p04.XXXXXX")"
export MACPOLY_REPORTS_DIR="$out" MACPOLY_BENCH_DIR="$out/bench"
bash Scripts/bootstrap.sh
bash Scripts/benchmark.sh
python3 Scripts/Parity/launch.py --output "$out/start"
python3 Scripts/Parity/presentation.py --output "$out/viewport"
python3 Scripts/Parity/presentation.py --output "$out/overlap" --contended
bash Scripts/check.sh all
```

The M4 Pro with 64 GiB ran five fresh processes per presentation campaign on a 1× display. Each workload has three warm-up states and 60 measured states per process. The harness keeps two distinct full-quality poses in flight during orbit. It serializes interactions, rejects superseded interaction results and includes evaluation, dispatch to Metal, and display delay from the scripted input timestamp. Each run checks the order, packet identity, revision and camera of each presented drawable. An initial drawable retry retains the original input time. Full traces include rejected callback counts and retries. Early harness revisions missed the first material drawable and once failed to establish a running background job. The probe now waits for the initial upload to present before streaming and rejects runs without a live job at cancellation.

| Workload | Worst p95, ms | Local budget, ms |
|---|---:|---:|
| 250k solid orbit | 16.67 | 20 |
| 1M material orbit, eight 2048² textures | 33.34 | 40 |
| Select or deselect the visible center object | 32.80 | 50 |
| 50k proportional move, 2% falloff | 32.80 | 75 |
| 50k animated twist stack | 116.09 | Separate diagnostic |

Before using the visible ID directly, clicks rebuilt the triangle BVH and the on-screen pick diagnostic took about 66 ms. The GPU pass alone took 2.17 ms p95 on the final run. The final offscreen solid and material p95s measured 8.78 and 20.62 ms. The unpaired on-screen run peaked at 2.61 GiB. Development builds and tests ran concurrently, so the numbers describe this session. Stack edits remain slow.

The 104,862,437-byte package took a median 354.41 ms for verified decode, 600.01 ms from opening through the first correct drawable in the editable probe, and 102.51 ms for replacement with validation and flush. The separate 50-cycle read and release loop retained zero decoded meshes. CLI cancellation exited with 130 in all five runs and cleanup took at most 53.17 ms. The path tracer checks cancellation between GPU batches and drains submitted work before returning.

Five Release launches from process creation through a presented, keyboard-ready empty editor took a median 616.25 ms (446–844 ms). Filesystem caches were warm and the orrery export was running. The earlier build measured a median 702.04 ms, with a maximum 2,858.24 ms. Cold startup after separate restarts remains unverified.

Two full-length overlap processes completed with a running job in another document. Cancellation reached the terminal state in 0.483 and 0.508 ms and neither published output. The third run lost material presentation callbacks. A repeat also timed out. The probe now records an explicit failure on occlusion, seen during material orbit in subsequent attempts, including a short run. The earlier timeouts have no recorded occlusion state. Keep the five-run overlap gate open. The harness cancels after switching documents at the first measured solid pose, so later workloads measure recovery from contention.

All 251 unit, Metal and integration tests passed along with recovery, exchange, CLI smoke and 40 Python tests. The original acceptance report remains at 14 passed and nine unverified. Q09 and Q10 still require an unobscured overlap campaign, input-device and external display calibration, Blender comparisons, the second physical tier, fault and memory pressure testing, a 100-edit timed undo loop, and more interaction coverage including brushes, UVs and scrubbing.

### Native renders

[Kyoto at sunset](milestones/P04-Kyoto.png) uses the bundled teahouse scene at 1600 × 1000, 192 samples and six bounces. [Orrery](milestones/P04-orrery.mp4) reruns the earlier failed animation with the tracked studio camera at 1280 × 720, 48 samples and five bounces. The 96 frames rendered in 41.72 seconds before encoding. FFmpeg decoded 96 unique frames at 24 fps. One successful rerun leaves the earlier GPU hang unexplained.

```sh
cli=.build/DerivedData/Build/Products/Release/macpoly
"$cli" render Examples/KyotoSakuraTeahouseKoiBridge.macpoly --width 1600 --height 1000 --frame 0 --engine pathtracer --spp 192 --bounces 6 --output "$out/Kyoto.png"
"$cli" render Examples/KineticOrreryTrackedCameraStudio.macpoly --clip OrreryMotion --range 0:95 --width 1280 --height 720 --format mp4 --engine pathtracer --spp 48 --bounces 5 --output "$out/orrery.mp4"
```

## P05 · Modeling and editable scene sources

[Side A project](milestones/P05-SideA.macpoly) · [Render](milestones/P05-SideA.png) · [Alpine project](milestones/P05-Alpine.macpoly) · [Render](milestones/P05-Alpine.png)

The editor supports simultaneous cage edits, numeric previews, target snapping, face-derived orientation, selection remaps and single-step history across objects. Tests cover failure after a successful preview, seam interpolation at a cut, reflected joins with material remapping, partial subdivision, and separating multiple cages. Projection, UV, normal, mask and material-slot transfer, lattice deformation, weighted normals and weld are editable stack operations. The UI and MCP share the same evaluated transforms for prefix application. Material slot transfer copies indices and requires suitable bindings on the receiver.

A 1.3.0 reader is required for the new geometry sources, scene layout or surface modifiers. Plain documents keep the earlier reader floors. Curve, type, loft, dense grid and metaball sources stay alongside portable meshes. A conversion can duplicate a source before destructive editing. Scene and layer changes are undoable. A collection can have different placement and visibility in different scenes. Exchange tests exercise placements in GLB and USD.

### Reproduction

Run the P00 build and test commands first. Both authoring tools require a fresh destination. They write a package, reopen it, revise drivers and verify the second generation.

```sh
out="$(mktemp -d "$PWD/.build/p05.XXXXXX")"
python3 Scripts/Parity/surface.py --output "$out/surface"
bash Scripts/Parity/enclosure.sh "$out/SideA.macpoly"
python3 Scripts/Parity/lettering.py "$out/Alpine.macpoly"
cli=.build/DerivedData/Build/Products/Release/macpoly
"$cli" render "$out/SideA.macpoly" --frame 0 --width 1600 --height 1000 --engine pathtracer --spp 192 --bounces 6 --output "$out/SideA.png"
"$cli" render "$out/Alpine.macpoly" --frame 0 --width 1440 --height 1080 --engine pathtracer --spp 192 --bounces 6 --output "$out/Alpine.png"
```

- Side A has 118 objects, a pivoted lid, a Boolean speaker port and array, a curved tonearm and a 336-vertex retopology cage. Changing the hidden Bézier guide after reopening invalidated the grip without changing unrelated geometry. The probe reorders, disables and applies a stack prefix, undoes those edits, checks the grip for closed topology, degeneracy and intersection, and compares its hash with a clean solve.
- Alpine has 70 objects and 34 authoring resources, a curved title, a loft and a converted copy in a separate collection. The second generation increases letter and loft depths by 22 mm and 44 mm respectively. The source collection is shared between two scenes.
- The 18 Blender comparisons passed against the Release geometry library. Maximum absolute errors were 2.59e−7 m in surface projection, 8.95e−8 in UVs, 2.20e−6 m in lattice deformation, 5.81e−5 in unit normals and 2.24e−10 m in welding. The authoring probe exposed a direction flag sent in nearest mode, now covered by a separate regression.
- A full-frame Metal trace of Side A failed with a GPU hang on sample 84. The new renderer splits large samples into row ranges with a 384² pixel budget and full-frame random coordinates. The uneven-tail Metal test and Alpine at full resolution produced identical pixels across both paths. Three tiled Side A runs took 5.93, 5.87 and 5.89 seconds. The last two PNGs were identical and supply the gallery file. The first differed by 0.0381 of 255 per channel on average and at most five levels. Neither the source of this variation nor the original intermittent device hang has been isolated.
- Release offscreen p95 on the M4 Pro was 9.71 ms for 250k solid, 21.28 ms for 1M material, 2.30 ms for the ID pass and 8.43 ms for a local 50k edit. These timings do not qualify displayed performance.

All 297 unit, Metal and integration tests and 40 Python checks passed.

**Qualification remains open.** The examples are scripted. Q11 and Q12 still need a timed artist walkthrough, broader modifier and attribute coverage, and multi-device validation. The knife currently connects two edges of a common face. Sliding requires an unbranched quad rail. The custom orientation is session-local. Surface targets use authored cages and their solved transforms. Curve text stores a copy of its baseline. Scene placements reject overlapping collection roots in one scene. Dense volumes are bounded isosurfaces, with no VDB import or volumetric transport qualification.

## P06 · Geometry fields and shared instances

[Autumn Island project](milestones/P06-AutumnIsland.macpoly) · [Render](milestones/P06-AutumnIsland.png) · [Node and spreadsheet walkthrough](PARITY_FOREST.md) · [Exchange checks](PARITY_PLACEMENTS.md)

Version 2 graphs store typed fields, captures, groups, repeat and simulation expressions. The spreadsheet can inspect an upstream node, a domain or a picked instance. Version 1 documents and the V9.5 MCP presets retain their original interpretation. The package feature version is 1.4.0. The island has 860 placements and 733 tints. Reopening and comparing a clean evaluation passed. The Release path tracer rendered the 1600 × 1000 image at 192 samples and six bounces in 4.65 s.

### W05 local measurements

Run the following after a Release build. Use a fresh directory for each run.

```sh
bash Scripts/Parity/instances.sh .build/placement-probe Release
```

Each process saves and reopens a seeded terrain with ten reflected trees per stand. It changes the host material, reduces density to 75%, edits the crown and realizes 16 trees. The probe checks unique IDs, a sampled pick, a stable surviving ID, prototype invalidation, zero mesh evaluations and triangulations for the material edit, and the face mapping after realization.

| Initial placements | Initial CPU | Material | Density | Crown at 75% | Realize 16 at 75% | Peak process bytes |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 100,000 | 12.21 ms | 0.68 ms | 8.27 ms | 8.46 ms | 27.63 ms | 96,158,368 |
| 1,000,000 | 109.08 ms | 3.64 ms | 78.42 ms | 81.25 ms | 131.37 ms | 785,269,864 |

These are single Release samples on the M4 Pro during a build. The peak includes retained comparisons and verification sets. Both sizes use a single 13,272-byte tree prototype. The million-placement packet represents 46,002,048 triangles with 112,000,000 CPU placement bytes. A separate Metal grid test checked every pick ID, 80,000,000 resident placement bytes and no second geometry or placement upload on an unchanged redraw. Other tests cover selection, path-traced colors, allocation failure and reflected realization.

All 321 unit, Metal and integration tests and 40 Python checks passed. The Blender and OpenUSD fixture independently checked eight placements at three frames.

**Qualification remains open.** Q13 and Q14 need the remaining node families, broader domain and group editing, persistent simulation caches, matched Blender timings, displayed updates and a second hardware tier. The simulation interface currently supports bounded field state. Realization records source IDs and colors by face range. Automatic material conversion of those colors and million-placement exports remain open. See the exchange checks for format limits.

## P07 · Surface authoring

[Daybreak project](milestones/P07-Daybreak.macpoly) · [Render](milestones/P07-Daybreak.png) · [Material measurements](PARITY_MATERIALS.md)

Daybreak is an editable 143-object radio. Select **Daybreak • speaker cloth** to inspect the two UV maps. The active **Cloth** layer drives the color and tangent normal maps. The hidden weave is the high-resolution source. The first UV map remains available for other bindings. The four visible birds are brush strokes. One crosses the boundary between tiles 1001 and 1002.

### Reproduce on a Mac with Blender

Build Release and use fresh output directories. The final argument to the first script is the resolution of each tile.

```sh
bash Scripts/Parity/tiles.sh .build/daybreak Release 2048
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
  --python-exit-code 1 --python Scripts/Parity/tile_consumer.py -- .build/daybreak
bash Scripts/Parity/materials.sh .build/surfaces Release
```

- **Q15 painting.** A stroke uses the slot's UV map, channel selection, optional clone offset and pressure. Touched tiles page out to lossless PNG. One undo restores the original encoded bytes. The birds used 389,392 bytes of history. Imported files whose encoding cannot be reproduced retain an original copy. The editor paints the first material's base color.
- **Q15 baking.** The four 2048² normal tiles covered 16,711,744 pixels after the four-pixel border. Zero missed rays and zero overlapping interiors. The inspector supports a matching cage, reports rejected bakes and keeps edits made while a job runs. Tests cover ordered corners, reflected tangent direction, missing tiles, pins, packing, layer reorder, corrupt data and retained legacy meshes. The native package records new required features at reader 1.5.0.
- **Delivery.** An explicit 2 × 2 atlas export copy preserved the editable tile images and map identities. Blender 5.3.0 imported the GLB with both UV sets. All 200 RGBA samples from the two 4096² atlases, including tile edges, matched the native files exactly. The native Metal path tracer rendered the 1600 × 1000 image at 256 samples and six bounces in 6.44 seconds on the M4 Pro.
- **Q16 materials.** Seven editable programs survived packaging. The Release GLB and USDA checks through Blender and OpenUSD measured maximum absolute errors of 0.001849 RGB, 0.001900 alpha, 0.001471 roughness and zero metallic across 224 samples.

**Qualification remains open.** These are texture and geometry checks. They do not measure agreement with a Cycles light transport reference. The interactive projection uses a center sample for spatially varying graph inputs until baking. Volume, hair and subsurface use approximations. Raster transparency sorts objects by bounds center and leaves placements within a batch in draw order. Shadows use cutoffs. Atlas export supports four equal-sized tiles up to 2048² each. Additional work includes wider UDIM delivery, arbitrary stencil and mask UI, trim alignment, interactive unwrap, broader closure matching, live tablet testing and cross-device performance.

All 343 native tests and 40 Python checks passed, along with recovery, exchange and CLI gates. The render and Release comparison used the build before the final channel-specific paint gutter change. The Debug suite includes the gutter and a masked-channel regression.

## P08 · Sculpt and groom

[Hazel still](milestones/P08-Hazel.png) · [Four-second turntable](milestones/P08-Hazel.mp4) · [Editable source](milestones/P08-Hazel.macpoly) · [Dynamic topology](PARITY_DYNAMIC_TOPOLOGY.md)

Run these after a Release build. Give the authoring script a new package path.

```sh
bash Scripts/Parity/hazel.sh .build/Hazel.macpoly Release
bash Scripts/Parity/brushes.sh .build/Hazel.macpoly Release
```

**Q17.** The 162-object project includes a four-level face with 1,126 displaced samples. A reversible cage move of 26 mm left a maximum error of 4.44 × 10⁻¹⁶ m. The package keeps the quad cage and sparse displacement separate. Editing supports mask, visibility, face sets, reshape, reprojection, preview levels and undo. Dynamic topology starts from a separate copy. The tests reject incompatible topology, exercise seams and check restoration. Reader 1.6.0 guards both new features.

**Q18.** One hundred adaptive strokes, hash-checked undo and a second replay passed. On the moving coat, 10,000 combed guides tracked their source triangles to within 4.59 × 10⁻¹⁶ m under scaling. Tests exercise invalid roots and rebind failures. The groom renderer builds tapered triangular tubes. The M4 Pro rendered the 1600 × 1100 still at 192 samples and six bounces in 10.77 seconds. The raster turntable rendered in 8.48 seconds before encoding. All 96 decoded frames were distinct at 1440 × 990 and 24 fps.

**Local timings.** Three optimized native replays on the M4 Pro gave p95 ranges of 1.00–1.04 ms for a dab on 38,402 vertices, 0.33–0.36 ms for its preview, 11.21–11.60 ms per adaptive stroke, 5.94–6.60 ms for comb and 1.50–1.64 ms for guide deformation. Retaining the active rest mesh reduced the observed 100-dab stroke completion from 173 ms to 120–155 ms. Peak process memory was about 141–143 MB. These unpaired CPU measurements include concurrent build activity. Long stroke completion still interrupts interaction.

**Open work.** The initial path trace hit a GPU hang at sample four. Smaller dispatches for dense prototypes produced the still and matched the original pixels on a 417 × 303 test, but GPU recovery interrupted a 1152 × 792 path-traced movie at frame 34. Long path-traced animation is unqualified. Other gaps include physical tablet and presented-frame timings, dense topology rebuilds, combining live multiresolution with skin, shapes or modifier stacks on one host, hair transport and matched Blender runs. All 357 native tests and 40 Python checks passed. The final still and turntable used the Debug build.

A final Release build with the rest-mesh cache and dense dispatch settings completed the same stroke in 115.47 ms. It measured p95 of 0.93 ms per dab, 0.23 ms for preview, 10.57 ms per adaptive stroke, 5.85 ms for comb and 1.48 ms for deformation.

## P09 · Character and animation

[Medusa still](milestones/P09-Medusa.png) · [Ten-second clip](milestones/P09-Medusa.mp4) · [Editable project](milestones/P09-Medusa.macpoly) · [Rig tools](PARITY_RIGGING.md) · [Drivers](PARITY_PROPERTY_ANIMATION.md)

Medusa exercises W06. Eight arms share one skin with 80,000 vertices, 120 bones and eight simultaneous pose correctives. The Tide action combines a swimming cycle, a reversed additive ripple and a moving IK goal. Expression drivers change the corrective weights, light power and coral color. The clip has 240 output frames at 24 fps. The terminal key at 240 closes the cycle.

After a Release build, use a fresh directory for this test. The first invocation authors the project. The second measures the reopened document and saves the GLB, reference samples and raw timings.

```sh
out=.build/medusa-proof
bash Scripts/Parity/medusa.sh "$out" Release
bash Scripts/Parity/medusa.sh "$out" Release benchmark
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
  --python-exit-code 1 --python Scripts/Parity/rig_consumer.py -- \
  "$out/Tide.glb" "$out/received.json" --reference "$out/Native.json"
```

**Q19.** Blender 5.3.0 received all 120 joints, 112 moving joint origins and eight moving shapes. At 16 sampled frames including strip boundaries, the maximum joint error was 0.001203 mm. The maximum nearest-vertex error for 9,344 deformed surface samples was 0.001216 mm. Maximum absolute weight sum and morph errors were each below 3 × 10⁻⁸. Export preserves per-corner attributes, expanding the skin to 477,600 vertices. Tests also exercise mirrored hierarchy edits, pole changes, locked weights, pose retargeting, corrective falloff and static IK/FK matching. A near-extension failure at frame 159 led to a pole-guided geometric projection with a residual check. A separate regression keeps driver targets available to the bake after constructing the undeformed bind mesh.

**Q20.** A rational clock maps absolute frame and audio sample indices with 128-bit intermediate arithmetic. Tests include an hour of fractional timing, weighted handles, offset and reversed strips, replacement and additive blending, mute, solo, slot remapping, driver cycles and division by zero. Reader 1.7.0 gates the new data. Normal and recovery opens share scene reconstruction. A checkpoint exercise restored layered animation, driver paths, rig controls, sculpt levels, grooms and layout into a fresh document.

### Local W06 measurements

The M4 Pro ran 240 pose solves, 240 mesh deformations, 240 sequential full-quality scene evaluations, the same frames shuffled with seed 421, 120 key edits and one GLB export. Values are milliseconds. A validated triangle mesh now shares topology and checks the changed geometric predicates directly. Other inputs retain complete validation. The old and new paths produced identical sampled joint, morph and surface data.

| Operation | Earlier median | Final Release median | Final p95 |
|---|---:|---:|---:|
| Pose solve including animation and world transforms | 0.568 | 0.490 | 0.546 |
| Skin and shape deformation | 147.873 | 4.858 | 6.218 |
| Sequential scene evaluation | 171.107 | 29.097 | 31.383 |
| Random scrub evaluation | 174.573 | 29.017 | 29.837 |
| Key edit | 0.299 | 0.311 | 0.328 |
| GLB export | 972.56 | 885.63 | — |

Earlier timings used optimized isolated evaluation and exchange builds. Both measurements had concurrent system activity. Frames 65 and 66 exceeded 41.67 ms during final sequential evaluation before presentation. The raster renderer completed all 240 frames in 27.15 seconds before encoding. All 240 decoded 1280 × 1024 frames were distinct. The 1600 × 1280 path-traced still took 4.05 seconds at 192 samples and six bounces.

**Qualification remains open.** These are local timings. Matched Blender performance, presented playback, longer production shots and the second hardware tier still need measurement. The GLB samples the action at output rate. Editable driver expressions, material animation, light curves and the environment stay in the native source. The independent consumer compares selected positions against their nearest imported vertices. A dense bind correspondence check, continuous moving-target IK/FK handoff and a single end-to-end retargeted walk with reach remain open.

All 386 native tests and 40 Python checks passed. The Release measurements used the completed rig, action, driver and triangle validation work. The subsequent shared recovery-reader refactor was covered by the Debug suite and recovery gates.

## P10 · Lighting, passes and color

[Solstice](milestones/P10-Solstice.png) and [Dayroom](milestones/P10-Dayroom.png) are native path traces. The editable [studio](milestones/P10-Solstice.macpoly) and [interior](milestones/P10-Dayroom.macpoly) contain 69 and 113 visible meshes respectively. The studio uses 256 samples per pixel at 1600 × 1120. The interior uses 192 samples at 1600 × 1000. Both allow eight bounces. Use **Render → Lighting and film** to toggle physical units, load a display profile and adjust exposure. The package embeds a sampled AgX transform. These features require reader 1.8.0. Legacy scenes retain the earlier lighting and display mapping by default.

### Reproduction on the M4 Pro

Use a fresh output directory with the Release CLI built by `Scripts/benchmark.sh`. Blender 5.3 provides OCIO, NumPy and OpenEXR. Run commands serially. Both Blender and MacPoly use the same GPU.

```sh
o=.build/studio-proof
cli=.build/DerivedData/Build/Products/Release/macpoly
bl=/Applications/Blender.app/Contents
py="$bl/Resources/5.3/python/bin/python3.13"
bash Scripts/Parity/solstice.sh "$o" Release
bash Scripts/Parity/solstice.sh "$o" Release room
"$cli" render-tiles "$o/Solstice.macpoly" --output "$o/Solstice.png" --width 1600 --height 1120 --tile-size 192 --bounces 8 --spp 256 --checkpoint-dir "$o/studio-cache" --json
"$cli" render-tiles "$o/Dayroom.macpoly" --output "$o/Dayroom.png" --width 1600 --height 1000 --tile-size 192 --bounces 8 --spp 192 --checkpoint-dir "$o/room-cache" --json
"$cli" render-tiles "$o/Dayroom.macpoly" --output "$o/insidepasses.exr" --width 800 --height 500 --tile-size 192 --bounces 8 --spp 128 --no-denoise --passes --json
for engine in metal cpu; do
  "$cli" render-tiles "$o/Solstice.macpoly" --engine "$engine" --output "$o/$engine.exr" --width 800 --height 560 --tile-size 192 --bounces 8 --spp 256 --no-denoise --passes --json
done
"$cli" render-tiles "$o/Solstice.macpoly" --output "$o/filtered.exr" --width 800 --height 560 --tile-size 192 --bounces 8 --spp 256 --json
bash Scripts/Parity/studio_resolution.sh "$o"
bash Scripts/Parity/studio_raster.sh "$o" Release
for seed in 421 422; do
  "$bl/MacOS/Blender" -b --factory-startup --python-exit-code 1 --python Scripts/Parity/studio_reference.py -- "$o" cycles 256 "$seed"
done
"$bl/MacOS/Blender" -b --factory-startup --python-exit-code 1 --python Scripts/Parity/studio_reference.py -- "$o" eevee 64 421
for candidate in cycles-256-422 metal cpu filtered; do
  "$py" Scripts/Parity/studio_compare.py "$o/cycles-256-421.exr" "$o/$candidate.exr"
done
"$py" Scripts/Parity/studio_compare.py "$o/eevee-64-421.exr" "$o/Raster.exr"
```

### Progressive lighting comparison

Use a fresh output directory and an existing build of the CLI and libraries. For a before/after measurement, copy the previous CLI before rebuilding, then pass the copy as the last argument. Omit that argument to compare just the current build with Cycles.

```sh
MACPOLY_DERIVED_DATA=.build/DD bash Scripts/Parity/studio_pair.sh .build/pair Debug /path/to/previous/macpoly
```

Each scene has one saved MacPoly package. The script rebuilds its evaluated triangles, normals, materials, camera and area lights in Blender using a private profile and disabled auto-execution. The reference explicitly disables the default 0.05 RGB Background node that remains active on Blender 5.3 even when the world color is black. Generate fresh references before comparing any earlier build. The older Q21 results below used the previous reference setup.

The calibrated CPU and Metal samplers now preserve a complete set of Sobol strata for each aligned power-of-two interval through 256 samples. This also applies to realistic surfaces. The change invalidates older tile checkpoints for those modes. Non-stratified sampling is unchanged.

| 800 × 560 studio | Triangles | Linear relative RMSE before → after | AgX SSIM before → after |
|---|---:|---:|---:|
| Swatches | 33,584 | 11.31% → 5.86% | 0.806 → 0.855 |
| Solstice | 24,836 | 11.45% → 10.23% | 0.806 → 0.840 |

The Metal measurements use 32 samples per pixel, eight bounces, an indirect clamp of 10 and no denoising. Both builds use the same 512-sample Cycles reference per scene with seed 11. Set `SPP` and `REFERENCE_SPP` to vary those budgets. The output includes EXRs, AgX PNGs, comparison JSON and render timings. MacPoly writes additional passes. The sample budgets, output work and stochastic reference error preclude claims about relative speed at converged quality.

### Q21 · Diagnostic results

The studio comparison rebuilds 24,836 evaluated triangles, split normals, camera, materials, three rectangular emitters and black world in Blender 5.3.0. The independent reader unassociates linear RGB, checks transport reconstruction when present, and applies the same OCIO AgX display transform. SSIM uses channel averages over valid 11 × 11 Gaussian windows. Display errors are the maximum absolute channel difference at each pixel on a 0–255 scale. All opacity values match on this opaque shot. The three regions in the script were selected during development.

| Candidate | Reference | Linear relative RMS | Display SSIM | Mean display error | p95 |
|---|---|---:|---:|---:|---:|
| Raster 1× | EEVEE 64 | 36.15% | 0.891 | 12.18 | 48.98 |
| Metal 256 raw | Cycles 256 | 17.82% | 0.914 | 5.63 | 14.43 |
| Metal 256 filtered | Cycles 256 | 18.92% | 0.933 | 5.81 | 18.04 |
| CPU 256 raw | Cycles 256 | 28.41% | 0.886 | 8.38 | 35.26 |
| Cycles 256 second seed | Cycles 256 | 4.65% | 0.949 | 2.37 | 7.09 |

Two Cycles seeds missed the required 0.5% convergence threshold. A 32,768-sample reference attempt was interrupted by a Metal reset. The 3% global quality target remains open. The glass region alone has 65.8% raw Metal error, the brass cap 24.8% and the shadow 9.0%. Denoising improved SSIM but increased linear error. These diagnostics cannot establish relative speed at matched quality.

| Release measurement | Observed result |
|---|---|
| Raster diagnostic linear readback, 800 × 560 | 60.76 ms cold, 14.00 ms warm |
| Raw Metal EXR with passes, 800 × 560 | 6.51 s including tile checkpoint writes |
| CPU raw EXR with passes, same camera | 63.99 s with 128 × 128 tiles during other tests |
| Filtered Metal EXR, same camera | 14.10 s including overlapping denoise margins |
| Interior raw Metal EXR with passes, 800 × 500 | 3.71 s at 128 samples |
| 3840 × 2160 PNG, 16 samples and denoising | 12.69 s process time, 591,266,656 bytes peak footprint |
| 7680 × 4320 PNG, 4 samples, no filter | 10.09 s process time, 577,127,240 bytes peak footprint |

The 8K frame used 336 tiles. A 601 × 509 crop at (3631, 2089) with a different tile size matched the decoded RGBA bytes exactly, including after verification and reuse of all six crop tiles. Earlier GPU interruptions left 42 of 54 studio tiles and 21 of 54 interior tiles intact. Restart validated and reused them. One interruption also affected the Windmill queue test. Calibrated tiles now limit each dispatch to roughly 192² sample pixels and retry an unpublished region once on a Metal timeout or internal error after draining its commands. Replay uses fresh scratch buffers and serialized batches of at most 64² sample pixels. Cancellation and resource faults propagate. The final resolution run needed no retry. The cause of the GPU resets remains unresolved.

### Q22 · Film verification

[Film tests and limits](PARITY_FILM.md) and [light transport](PARITY_TRANSPORT.md) document the reader, display transform, shutter, surface model and pass conventions. OpenEXR 3.4.10 read both layers of the synthetic file. All 88,023 values across 39 channels and their reconstruction matched exactly. The native reader recovered independent uncompressed, ZIP and ZIPS samples. A 65³ OCIO table on 16 patches gave 0.002422 maximum absolute display error. The milestone documents use 33³ tables. Both raw scene exports reconstructed linear beauty from direct, indirect, emission and volume channels within 0.0001 relative and absolute tolerances.

**Qualification remains open.** The CPU implementation traces rays through a two-level software hierarchy on the M4 Pro. It approximates material response and transmission. A physical device without accelerated tracing has not been tested. Render layers, per-light separation, fractional matte coverage, true subsurface and volume scattering, matching hair transport, the second hardware tier, time to converged quality and motion flicker remain open. The display SSIM, RMS and region checks above are diagnostic measurements on one opaque studio fixture. The 4K and 8K runs check output size and assembly only.

The final build passed 405 native tests across nine suites, the recovery rerun, CLI smoke and exchange checks, and 40 Python checks.

## P11 · Compositing and recoverable jobs

[Drift](milestones/P11-Drift.mov) combines two camera-matched 3D scenes over [a linear sunrise plate](milestones/P11-Sunrise.exr). [Frame 23](milestones/P11-Drift.png) shows the moving balloons, depth comparison and softened edges. Open the [native package](milestones/P11-Drift.macpoly) and use **Render → Linear compositor**. The editor can rewire compatible ports, insert effects, edit operations and preview named outputs from EXR or still-image sources. Draft changes take effect on **Save to scene**. File bindings are local to a preview session. The version 1.9 package stores the graph, and a [delivery job](milestones/P11-Drift-job.json) binds source shots and the plate for the [standalone graph](milestones/P11-Drift.json).

To reproduce from the committed assets, copy these four inputs to a fresh directory and render with the Release CLI. Allow approximately 8 GB of working space for the 96 uncompressed multilayer EXRs, 48 PNGs and ProRes master. The asset generator can alternatively build a fresh project and plate with new document IDs.

```sh
cli=.build/DerivedData/Build/Products/Release/macpoly
o=$(mktemp -d .build/drift-proof.XXXXXX)
cp -R docs/milestones/P11-Drift.macpoly docs/milestones/P11-Drift.json docs/milestones/P11-Drift-job.json docs/milestones/P11-Sunrise.exr "$o/"
"$cli" deliver "$o/P11-Drift-job.json" --json
"$cli" deliver "$o/P11-Drift-job.json" --resume --json
/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13 Scripts/Parity/drift_verify.py "$o/DriftReview"
```

### Q23 · Linear graph

`bash Scripts/Parity/drift.sh .build/new-drift Release` creates a 48-frame job at 24 fps. Run `macpoly deliver .build/new-drift/job.json --json` and `bash Scripts/Parity/drift.sh .build/new-drift Release verify` to check the first frame against the untiled CPU evaluator, write the second output as linear EXR, and change one plate channel. At 800 × 500 with 24 samples per pixel and four bounces, 140 Metal tiles agreed with the CPU to 2.30 × 10⁻⁷ maximum error using the absolute tolerance below unit magnitude and relative tolerance above. Plate revision reused 28 foreground tiles. The legacy grade path, invalid links, temporal references, cropped evaluation, channel identity, recovery and undo have separate tests. See [graph semantics](PARITY_COMPOSITOR.md) and [Metal coverage](PARITY_COMPOSITOR_GPU.md).

### Q24 · Delivery

The interruption suite uses deterministic mock images for 48-frame comparison at ten boundaries, with separate native video tests on both sides of movie publication. Stale graphs, package edits, invalid paths, collisions and corrupted staged frames have explicit cases. External FFmpeg decoding verified 48 frames at 24000/1001, 2.002 seconds, 48 kHz AAC and Rec.709 metadata for H.264, HEVC, ProRes 422 and ProRes 4444. The 4444 check verifies alpha endpoints and source timecode 01:00:00:00. See [job file and recovery behavior](PARITY_DELIVERY.md).

The M4 Pro initially retained autoreleased input data for each verification pass. A fixed-size read buffer capped at 1 MiB reduced peak process footprint on the same 7.6 GB job from 17.44 to 1.52 GB for a fresh delivery and from 8.25 GB to 203 MB for a completed resume. All 144 previous frame receipts verified in 3.20 seconds. These are single runs with other system activity.

The integrated build passed 423 native and 40 Python tests. Independent decoding of the [Drift ProRes](milestones/P11-Drift.mov) matched all 48 distinct frames in order (minimum normalized spatial correlation 0.99991). Use Blender’s bundled Python with `Scripts/Parity/drift_verify.py Print --repeat Repeat` from the appropriate paths for the stricter repeat check. The check fails on this Mac. Two fresh deliveries first differed in seven frames. Draining each pass command buffer before submitting the next reduced that to one frame in a second pair. Of 96 EXRs, 95 were byte-identical. Distance frame 45 changed alpha and depth at 740 pixels within a single row batch. After filtering, 756 of 19.2 million display pixels differed by more than two levels, maximum 29. A separate render of Distance 45 matched the second run exactly, so the example uses the second delivery. The cause of intermittent Metal primary visibility differences remains open. The receipt checks establish reuse of saved outputs. Fresh GPU rendering across interruption, larger film workloads, artist verification and matched performance are unqualified.

## P12 · Simulation and cache delivery integrated, qualification open

[Regatta still](milestones/P12-Regatta.png) · [movie](milestones/P12-Regatta.mp4) · [editable frame 17](milestones/P12-Regatta.macpoly). The saved scene is a frozen pose. To recreate the complete input package, timeline, three caches and delivery job from the repository root, run the following after a Release build.

```sh
d=.build/parity/new-regatta
cli=.build/DerivedData/Build/Products/Release/macpoly
bash Scripts/Parity/regatta.sh "$d" Release 60
"$cli" deliver "$d/job.json" --json
"$cli" deliver "$d/job.json" --resume --json
python3 Scripts/Parity/regatta_verify.py "$d"
"$cli" render-tiles "$d/Regatta.macpoly" --width 1440 --height 1080 --spp 192 --bounces 6 --tile-size 192 --checkpoint-dir "$d/tiles" --output "$d/Regatta.png"
```

### Q25 · Replay and simulation edits

443 native tests and 40 Python tests passed. The 240-frame box test on an M4 Pro recomputed frames 120–240 after changing a support, restoring frame 119. The initial Debug bake took 0.192 s, revision 0.123 s. The edited result agreed with a fresh run and a reopened cache. Separate checks exercise checkpoint eviction, corruption recovery, a field simulation zone, sparse reads, exact mesh identity on fluid replacement and rejection of stale delivery receipts. See [cache](PARITY_SIMULATION_CACHE.md) and [solid solver limits](PARITY_SOLIDS.md).

Regatta baked two cloth sails and one 28³ liquid tank in 0.71 s combined. The two sails reached 156 and 143 mm of deflection along Z with zero measured pin drift at frame 60. Independent SHA-256 checks covered all 183 chunks, 53,873,259 payload bytes in total. FFmpeg decoded 60 distinct 960 × 720 H.264 frames at 24 fps. Raster delivery took 10.05 s and a complete verified resume 0.22 s. The 48-tile path-traced still took 25.71 s with no tile retries. These are single local observations with other work running. The buoy follows the same trajectory as the obstacle. The boat is fixed and does not react to the water.

### Q26 · Fluids and volumes

The initial solver pushed water up through an obstacle's column. A 16³ tank test stranded 16 cells of water above the surface layer. Local redistribution removed that column and conserved 2,048 cells of liquid within 0.000001. The two 240-frame tank tests measured relative volume drift below 10⁻⁸, and both smoke tests showed a rising centroid. OpenVDB round trips and independent Blender 5.3.0 reads checked the transforms and fields. See [measurements and profile limits](PARITY_FLUIDS.md). Working grids remain dense, OpenVDB needs an external adapter, the gas preview omits multiple scattering, and continuous cloth contact, production scale and paired performance remain open.

## P13 · Finishing integrated, qualification open

[Signal still](milestones/P13-Signal.png) · [four-second film with sound](milestones/P13-Signal.mp4) · [project and media](milestones/P13-Signal) · [edit](milestones/P13-Signal/Signal.mpsequence)

### Q27 · Tracked camera, mask and drawing

A 240-frame calibrated synthetic survey placed four independent held-out landmarks per frame. Across all 960 projections, median error was 0.00499 px, p95 0.01068 px and maximum 0.01845 px. One fitting marker was obscured for four frames and reacquired. Separate tests verify planar stabilization, rectification, animated feather, occlusion, underconstrained input, drawing cels, undo and pressure. The tracking editor keeps markers driving masks enabled and separate from the holdout set. See [tracking](PARITY_TRACKING.md) and [drawing](PARITY_DRAWING.md) for the calibration and depth conventions.

Signal is a separate 960 × 600 shot. Its 19 tracked stars include four left out of the fit. The 384 held-out observations measured 0.0128 px median and 0.0224 px p95 against the tracked observations. The camera drives native 3D geometry. A tracked matte and two layers of pressure-sensitive drawing mark the constellation. Synthetic inputs, known survey coordinates and modeled pressure leave handheld footage, unsurveyed reconstruction and physical tablet behavior unqualified.

### Q28 · Picture and sound

The [long-form sync runs](PARITY_SEQUENCER.md) decoded 14,388 and 17,985 frames at 24000/1001 and 30000/1001 fps, respectively, with 28,804,776 samples per channel, the expected cuts and zero offset on the ten reference pulses in each PCM and AAC stream. The 32 × 32 timing fixture leaves 4K performance open.

Signal placed its rendered insert over an image sequence in a nested edit and mixed eight original bell tones at 48 kHz. Changing the optics for the final second required rendering 24 replacement frames in 1.67 s. The full 96-frame insert had taken 7.63 s. The author selected the changed range. Earlier insert frames, the plate and music stayed unchanged. The final mix and H.264 encode took 5.11 s. FFmpeg independently confirmed 96 distinct decoded frames and zero measured displacement of the eight attacks in the WAV and AAC. Exporting again with the CLI after relocation gave identical decoded picture and sound. Times are individual M4 Pro runs under load.

```sh
d=.build/parity/new-signal
cli=.build/DerivedData/Build/Products/Release/macpoly
bash Scripts/Parity/signal.sh "$d" Release 96
python3 Scripts/Parity/signal_notes.py "$d"
"$cli" deliver "$d/job.json" --json
bash Scripts/Parity/signal.sh "$d" Release revise
"$cli" deliver "$d/contact.json" --json
bash Scripts/Parity/signal.sh "$d" Release export
/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13 Scripts/Parity/signal_verify.py "$d"
```

### Regression and rerun

The first complete run exhausted a Debug MCP worker stack when a studio-stage batch called the full reducer recursively. Nested operations now execute in order through an iterative transaction wrapper. A 128-level test checks rollback, ordering, one revision and one-step undo. The isolated studio-stage case and the full rerun passed, with 464 distinct native tests and 40 Python tests. The rebuilt Release CLI reproduced all 24 revised insert frames byte for byte.

## P14 · Asset libraries and exchange

[Summit still](milestones/P14-Summit.png) · [Crossing film](milestones/P14-Summit.mp4) · [packed shot](milestones/P14-Summit.macpoly) · [editable source](milestones/P14-Cabin.macpoly) · [GLB](milestones/P14-Cabin.glb) · [USDZ](milestones/P14-Cabin.usdz)

The red gondola links to the cabin library. Changing the paint finish in both places produces a conflict. Choosing the local roughness (0.16) still brings in the upstream metallic factor (0.27). The yellow car is an appended copy that can be repainted independently. Both travel on their own cables in the 272-object shot. To continue updating the red cabin, relink the packed shot to the supplied source package.

* [Library operations and offline verification](PARITY_LIBRARIES.md) cover the animated, textured rig in two linked shots and an independent append. Both offline passes used the same macOS account, the second in a new process with an empty home directory. A clean account remains unverified.
* [Primary exchange](PARITY_EXCHANGE.md) and [additional formats](PARITY_ADDITIONAL_FORMATS.md) specify imported and exported fields separately. Library editing data stays in the native shot. With approval for hierarchy loss withheld, twelve available writers reported the lost links and preserved the original destination. The unconfigured OpenVDB profile blocked the request outright. The separate grid test supplies an OpenVDB runtime.
* Blender 5.3.0 read 52 parts and 18,432 vertices in each cabin. World extents measured 1.452 × 0.932 × 1.77524 m. The GLB and USDZ extents differed by at most 0.00000006 m. OpenUSD counted all 52 meshes and usdchecker accepted the archive. This measures the cabin alone. The landscape, animation and live link are available in the packed shot.

Reproduce with the Release tools and a new working directory.

```sh
d=$(mktemp -d)
bin=.build/DerivedData/Build/Products/Release/macpoly
bash Scripts/Parity/summit.sh "$d/Summit" Release 96
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup --disable-autoexec --python-exit-code 1 --python Scripts/Parity/summit_verify.py -- "$d/Summit"
python3 Scripts/Parity/linked_exports.py "$bin" "$d/Summit/Summit.macpoly"
bash Scripts/Parity/exchange_profiles.sh "$d/profiles" Release
python3 Scripts/Parity/additional_formats.py --output "$d/additional.json"
```

### Reruns and limits

Two Debug Windmill runs exhausted the cooperative worker stack, first entering the reducer and then during material comparison. Library transitions now store both snapshots indirectly. Six command families have independent stack frames with one exhaustive dispatcher, change set and undo boundary. The focused Windmill rerun, all 485 distinct native tests, 40 Python checks and the Release benchmark passed. The CLI now checks joint animation targets against skeletons. Medusa reopened without the previous false missing-target diagnostics.

Run `bash Scripts/Parity/exchange_regression.sh "$d/regression"` for the earlier character, texture and placement cases. The placement position error across three frames stayed below 0.00000048 m. All 200 independent texel samples matched. The 120-joint export had 112 moving joints, eight shape keys and a maximum surface discrepancy of 0.001216 mm across 9,344 samples.

Summit rendered at 1600 × 1000 with 192 samples, six bounces and 54 Metal tiles with no retries. The 1280 × 800 raster movie had 96 distinct decoded frames at 24 fps. This example and the exchange probes exercise the named subsets. Clean-account recovery, every externally authored field and the broader application inventory remain open under Q29 and Q30.

## P15 · Automation and Blender migration

[Matinee](milestones/P15-Matinee.png) · [four-second film](milestones/P15-Matinee.mp4) · [native edit](milestones/P15-Matinee.macpoly) · [original source](milestones/P15-Projector.blend)

* [Automation](PARITY_AUTOMATION.md) uses one transaction registry for the desktop console, CLI, MCP and Python. Preview, saved result and MCP redo agreed on the semantic hash. One undo restored the source. The Blender adapter verified reflected geometry and winding. The separate graphical automation walk remains open.
* [Extensions](PARITY_EXTENSIONS.md) includes three reviewed examples. The panel, batch operation and three-object import passed. Tests also cover interrupted edits, denied requests, stale previews, grant revocation, bounded restarts and reopening in safe mode. A previous test build added an XCTest exception permitting filesystem reads across the volume. The host refused the helper and the identity gate failed. Debug now signs the embedded helper separately using only its App Sandbox entitlement. Every app build verifies the embedded worker. Run `bash Scripts/Parity/worker_smoke.sh Release` to test its signature, resource limits, file and network denials and the three samples. These are local ad-hoc signatures.
* [Blender migration](PARITY_BLEND.md) was exercised with the installed Blender 5.3.0 and an independently verified Apple silicon build of [Blender 5.3.1](https://download.blender.org/release/Blender5.3/). Both exposed the same schema for the 33-resource reference. MacPoly changed eight bytes in the uncompressed copy, preserved the original, and read the second edit made by Blender. Two scenes, an action, a material group, an editable eight-vertex cage and a linked joint were checked. The maximum sampled action discrepancy was below 0.00000015 m. The Zstandard copy edit passed on both versions. The auto-execution canary stayed absent. The native command ran with isolated home and empty executable search path. An offline computer without Blender and a real third-party production migration remain unverified.

### Matinee workflow

Blender generated a 104-part film projector with eight finishes. MacPoly imported the scene and exported it back to GLB for an independent Blender comparison. All 104 names matched. Two-way nearest-vertex comparison against 21,656 original vertices gave a maximum discrepancy of 0.000000246 m. Direct Principled base color, metallic and roughness values agreed exactly. These checks precede the creative changes.

The Python client then changed film winding and the advance pointer, verifying preview against the committed package. Native authoring added the stage, calibrated lights, orbiting camera, spool pivots and animation. The reopened 112-object document matched its pre-save hash. During overlapping exports the 1600 × 1100 still recovered one Metal tile and the raster movie stopped at frame 87 following GPU recovery. The separate movie run passed with 96 distinct frames at 1280 × 880 and 24 fps in 7.01 seconds. Parallel rendering stays unverified.

```sh
bin=.build/DerivedData/Build/Products/Release/macpoly
blender=/Applications/Blender.app/Contents/MacOS/Blender
s=$(mktemp -d)/Matinee
"$blender" -b --factory-startup --disable-autoexec --python-exit-code 1 --python Scripts/Parity/reel_blender.py -- "$s"
"$bin" blend inspect "$s/Projector.blend" > "$s/inspect.json"
"$bin" blend convert "$s/Projector.blend" "$s/Camera.macpoly" --accept-losses
"$bin" exchange export "$s/Camera.macpoly" --format glb --output "$s/Converted.glb" --allow-loss lighting
"$blender" -b --factory-startup --disable-autoexec --python-exit-code 1 --python Scripts/Parity/reel_verify.py -- "$s"
python3 Scripts/Parity/reel_edit.py "$bin" "$s"
bash Scripts/Parity/reel.sh "$s" Release 96
"$bin" render-tiles "$s/Matinee.macpoly" --width 1600 --height 1100 --spp 192 --bounces 6 --tile-size 192 --output "$s/Print.png"
```

The final P15 run passed 500 distinct native tests, 41 Python checks, both embedded worker probes and the Release benchmark. The CLI identity gate passed again after removing the injected test permissions from the embedded worker. This integrates P15 with the scope limits above. Q31 and Q32 remain unqualified.

## P16 · Local integration and release checks, 20 December 2026

**Release decision remains unverified.** These runs used an Apple M4 Pro with 64 GiB on macOS 27.2.1. The [inventory review](PARITY_INVENTORY.md) identifies 187 implementation candidates, 31 explicit gaps and 17,994 entries awaiting review. Neither the original 18,212-entry catalogue nor the [21 changes in Blender 5.3.1](PARITY_STABLE.md) has a complete set of workflow checks. Use the [qualification procedure](PARITY_QUALIFICATION.md) for a release decision. Raw measurements below are engineering observations on a development build.

### Watch the results

[Showcase movie](milestones/P16-Showcase.mp4) · [Editable sequence](milestones/P16-Showcase.mpsequence) · [Contact sheet](milestones/P16-Contact.png) · [Slate project](milestones/P16-Slate.macpoly)

The sequence plays 16 shots in 24 seconds. Keep it beside the source media in this directory. Version 2 sequences support centering and cropping with Fill, transparent bars with Fit and the original Stretch option. Existing version 1 edits retain their previous appearance. Each shot spans 36 frames, including a 192-sample [slate](milestones/P16-Slate.png) with editable lettering. MacPoly rendered the edit at 1280 × 800 and 24 fps. FFmpeg decoded 576 distinct pictures and 1,152,000 samples per channel. In each of 16 bars, peak correlation between the original score and decoded mono audio occurred at zero offset. The smallest normalized correlation was 0.99983.

| Demonstration | What the local exercise established |
| --- | --- |
| [Bearing](milestones/P16-Bearing.mp4) · [mechanical measurements](PARITY_MECHANICAL.md) | A constrained pointer tracks a windmill sail. Preserving integral keys and dropping redundant subframe keys on the uniformly turning rotor brought the peak tip displacement under 0.1 mm. Blender 5.3.0 and 5.3.1 inspected GLB and USDZ. |
| [Marée](milestones/P16-Maree.mp4) · [editable studio](milestones/P16-Maree.macpoly) · [asset checks](PARITY_PRODUCT.md) | The cabinet grew from 272 to 304 mm. Both revisions retained 135 meshes and three textures in Blender. The largest observed landmark error was 4.33 × 10⁻⁸ m. The original center pixel test sampled glare. The revised check projects the full red key and verifies that the opposite ivory key stays clear across all 96 frames. |
| [A gust on Copper Hill](milestones/P16-CopperHill.mp4) · [still](milestones/P16-CopperHill.png) · [replay](PARITY_HABITAT.md) | Revision of a 112-tree forest left the simulation unchanged. A rig edit retained frames 0–8 and recomputed 9–47 to match a cold bake. The moving paw collider is sampled offline. Manual rig changes require a new collider sample and bake. |
| [Signal](milestones/P16-Signal.mp4) · [independent decode](PARITY_FINAL_SHOT.md) | Tracked synthetic landmarks, 61-channel film inspection, composited ink and 96-frame ProRes and H.264 delivery. All eight chime attacks survived the sound edit with zero measured sample displacement. |
| [Late Show](milestones/P16-LateShow) · [wide](milestones/P16-LateShow/Wide.mp4) · [close](milestones/P16-LateShow/Close.mp4) | An edit to a copy of the Blender projector survived conversion and scripted authoring. The 113-object shot retained the local switch name and paint when the linked library advanced from generation 3 to 4. The resync was undone and redone. Both shots rendered from a packed copy with the source moved away, an isolated home and no executable search path. All 36 frames were distinct within their shots and reused on resume. |

The studio input is this project's authored Blender fixture. The batch exercise establishes local operation with disconnected source files. It cannot establish unrestricted project compatibility, clean-account installation, firewall isolation or portability of third-party extensions.

### Regression checks

- [Sculpt publication](PARITY_BRUSH.md) reduced median stroke completion on Hazel from over 115 ms to 2.63 ms across ten unmirrored replays. Five mirrored replays measured 2.71 ms. Beginning the stroke still took about 18 ms.
- [Medusa evaluation](PARITY_RIG_CACHE.md) reduced sequential median CPU scene time from about 30 to 14 ms. All 240 canonical identities and display buffers matched the earlier reference. Cold frame zero still exceeded the 24 fps budget.
- [Metal primary visibility](PARITY_VISIBILITY.md) compares hit coverage before publishing a traced tile with passes. The integrated run matched all 53 planes across 27 renders of the nine suspect cases without replay. Repeating Drift rendered 144 frames and reused 144 on resume. The 48 Distance prints matched the prior independently repeated output at every one of 19.2 million pixels. This outcome does not identify the original fault or rule out driver errors. Offscreen rendering also clears failed upload state and bounds retries for transient Metal failures.
- [Keyboard checks](PARITY_KEYBOARD.md) exercised native accessibility rows, multi-selection, invalid input, Escape, undo and a graph node list in a local host. VoiceOver speech, physical tablet input, mixed displays and independent artist sessions remain open.
- [Recovery and rollback](PARITY_RECOVERY.md) use archived reader binaries and copies of source documents. Keep original packages, linked media, worker permissions and old readers for rollback. A local ad hoc DMG exercises packaging only. Developer ID signing, notarization and clean standard-account installation remain open.

For a fresh local rehearsal after building Release and the Debug app, keep large GPU jobs serial. These examples write under a new directory. The demonstration guides above specify the remaining consumer and decode commands.

```sh
run=$(mktemp -d .build/p16.XXXXXX)
bash Scripts/Parity/slate.sh "$run/Slate.macpoly" Release
bash Scripts/Parity/showcase.sh "$run/Reel" Release
python3 Scripts/Parity/studio.py "$run/Studio"
python3 Scripts/Parity/keyboard.py --derived-data .build/DerivedData
```

### Paired modifier and presentation diagnostics

The [development reports](milestones/P16-Diagnostics.json) preserve both manifests, raw index digests, all block ratios, absolute distributions and the five on-screen summaries. Each version ran in 20 paired blocks with balanced order, two warmups and nine measured operations per case. Medians are milliseconds. The upper value is the one-sided 95% bootstrap bound on the paired MacPoly / Blender cost ratio. The same Release library ran against both references. The source checkout was dirty while assembling this milestone.

| Grid | Operation | MacPoly / Blender 5.3.0 ms | Upper | MacPoly / Blender 5.3.1 ms | Upper |
| --- | --- | ---: | ---: | ---: | ---: |
| 32² | Mirror | 0.0503 / 0.3134 | 0.1635 | 0.0499 / 0.0665 | 0.7860 |
| 32² | Array | 0.0668 / 0.3131 | 0.2153 | 0.0678 / 0.0704 | 0.9811 |
| 32² | Subdivision | 0.2287 / 1.5776 | 0.1466 | 0.2269 / 1.3211 | 0.1741 |
| 128² | Mirror | 0.2323 / 0.4946 | 0.5087 | 0.2544 / 0.2516 | **1.0341** |
| 128² | Array | 0.3503 / 0.6080 | 0.5911 | 0.3412 / 0.3586 | 0.9630 |
| 128² | Subdivision | 2.6676 / 18.5975 | 0.1480 | 2.6236 / 18.2534 | 0.1460 |

The larger Mirror case remains inconclusive against 5.3.1. Its lower bound is 0.9005. The C++ operation and Blender dependency graph have different dispatch overheads. This diagnostic checks vertex counts, bounds and coordinate multisets. W01 also needs corner data, winding, curved seams, stack edits and end-to-end app comparisons. The verifier now checks the native CSV samples, per-process build IDs and coordinates against the event log. Replaying both original captures with those additional checks produced the same verdicts.

The on-screen probe used five fresh processes at 1920 × 1080 with 60 measured steps per case. Worst p95 frame intervals were 16.67 ms solid and 33.34 ms material. Worst p95 response was 32.76 ms to pick, 32.81 ms to edit and 32.75 ms to change the deformation stack, previously 116.09 ms. The full-quality CPU path retains triangular topology during deformation. Median open to presentation for the 100 MiB fixture was 526.97 ms. Each run recorded one retry and one to four stale callbacks. The checks require a matching displayed state for each recorded edit. A second display, Blender presentation traces, physical input timing and qualification hardware are outstanding.

```sh
for version in 5.3.0 5.3.1; do
  if [ "$version" = 5.3.0 ]; then exe="$BLENDER_530"; else exe="$BLENDER_531"; fi
  out="$run/w01-$version"
  BLENDER="$exe" python3 Scripts/Parity/campaign.py grid --output "$out" --reference "$version" --blocks 20
  python3 Scripts/Parity/verify.py "$out" --reference "$version"
done
python3 Scripts/Parity/presentation.py --output "$run/present"
```

### Verification before the local freeze

The full Debug run passed 520 distinct native tests. A second unit run included the new reader-floor resave test and passed 353 unit tests, bringing distinct native coverage to 521. Python passed 85 parity tests in the system interpreter and five build checks. Discovery there skips the film module because NumPy and OpenEXR are absent. All four of its tests passed under Blender's bundled Python. The Release benchmark, the embedded worker checks and schema checks on all five P16 native projects passed. The original gate report remains 14 pass, nine unverified.

All 94 source trees survived the final reader matrix unchanged, including 72 examples, 20 milestones and two generated packages. All 22 recovery cases reopened. Four archived readers made 386 successful validations and 62 expected reader-floor refusals. Sixteen historical calls misclassified joint targets in Articulated Robot, Medusa or Copper Hill. The current reader accepted all three. The disk image passed SHA-256 and disk-image verification. The read-only mounted app passed recursive strict verification of its local ad hoc signature. No independent release or distribution approval is implied.

### Frozen local build 15790e8

A fresh arm64 Release build of 9.6.0 (960) recorded a clean checkout, the full baseline benchmark, 4,965 hashed files and two factory captures apiece of Blender 5.3.0 and 5.3.1. The [offline decision](milestones/P16-Freeze.json) was byte-identical on replay. The build identity check passed. The other 71 gate groups remain unverified because this archive has no preregistered, independently reviewed evidence set. **Do not publish a replacement or general speed claim.** The development results above cannot be retroactively registered as release evidence.

The archive is local under `.build/parity/p16-rc1`. Its index SHA-256 is `e314bc7bee90a3f89bd86b77844a15055f69ecc415d39da7d33861738431128d`. It includes the source snapshot, MacPoly app and CLI, comparison executables, inventories and build logs. Replaying Blender also requires the matching app resources. A rebuild creates a separate identity. The CLI matched the embedded helper exactly. The frozen app passed a strict local code-signature check. The archived CLI reproduced the prior explicit-profile motion pass and both default Godot import failures.

```sh
python3 Scripts/Parity/qualification.py .build/parity/p16-rc1 \
  --candidate-sha256 e314bc7bee90a3f89bd86b77844a15055f69ecc415d39da7d33861738431128d \
  --stable-build 6dba84d904e6
```

Exit 3 records the unverified decision. See [remaining release requirements](PARITY_QUALIFICATION.md).

## Follow-up · Modifier validation

The kernel reuses validation of the unchanged original in a disjoint replica array only at the original geometric tolerance. When the combined bounds increase the tolerance, the original is checked again. Every transformed copy still undergoes geometric checks. Regression tests isolate a distant array in which only the original edges are too short, and a nearby array in which only the second copy collapses. AddressSanitizer and UndefinedBehaviorSanitizer exercised the topology and map checks plus 100,000 seeded operations.

The [new paired captures](milestones/Replica-Replay.json) repeat the same six isolated cases, 20 blocks per Blender version. Replay checked raw CSV rows, coordinates and per-process build identities. All six passed the timing threshold against 5.3.0. Against 5.3.1, 128² Mirror improved to 0.2020 ms versus 0.2484 ms and an upper ratio bound of 0.8659. Both subdivision cases and 32² Mirror also passed. Array remains inconclusive against 5.3.1 at both sizes. Its 32² upper bound was 1.0135 and its 128² upper bound was 1.0030. Both point estimates were below 1.00. The previous captures are retained. W01 remains unqualified.

### P03 triangle and quad validation replay

The validator now specializes its fixed-size triangle and quad loops. Larger faces use the existing general path. The standalone sanitizer build also links mesh layers. All 100,000 sanitizer cases passed, including 25,000 corrupt inputs. The [paired replay](milestones/Topology-Replay.json) records the two clean runs at `e095a97`. Each used 20 fresh process blocks per application and verified all six grid cases against raw captures. Values are median milliseconds and upper ratio bounds. Lower is better.

| Grid | Operation | MacPoly / 5.3.0 | Upper | MacPoly / 5.3.1 | Upper |
| --- | --- | ---: | ---: | ---: | ---: |
| 32² | Mirror | 0.0374 / 0.3075 | 0.1247 | 0.0364 / 0.0616 | 0.6097 |
| 32² | Array | 0.0612 / 0.3126 | 0.1993 | 0.0597 / 0.0680 | 0.8992 |
| 32² | Subdivision | 0.2262 / 1.5963 | 0.1424 | 0.2231 / 1.3415 | 0.1683 |
| 128² | Mirror | 0.1862 / 0.4951 | 0.4025 | 0.1869 / 0.2482 | 0.8624 |
| 128² | Array | 0.3502 / 0.6046 | 0.6022 | 0.3370 / 0.3606 | 0.9843 |
| 128² | Subdivision | 2.7478 / 19.0618 | 0.1454 | 2.7136 / 18.6816 | 0.1478 |

Both Array sizes cleared the threshold on this run. The 128² bound is close to one, and the previous capture was inconclusive. The comparison covers the C++ modifier entry point and the Blender evaluated mesh on one M4 Pro. End-to-end stack editing and additional hardware remain open under W01.
