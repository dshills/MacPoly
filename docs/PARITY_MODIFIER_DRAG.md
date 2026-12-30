# One vertex through Mirror → Subdivision → Array

**Both slides and lifts must match Blender by default.** The editable mesh still splits four warped quads into triangles during a lift. Subdivision uses the recorded split history to reconstruct eligible control quads temporarily. The original triangles and their IDs remain available for editing and picking.

## Ordinary grid comparison

Saved Debug CPU runs compared the baseline `6e077a767` and the candidate `ff7c5a573` with Blender 5.3.0 `02f0899d78e3` in single-thread background mode. Each gesture had 24 changed positions, including 21 warm steps. The table gives the final center displacement along the drag axis. Both MacPoly paths agreed at each revision.

| Grid and drag | Editable faces in MacPoly | Baseline mm | Candidate mm | Blender mm | Matched vertices / faces on candidate |
|---|---:|---:|---:|---:|---:|
| 8² slide | 64 | 35.15625 | 35.15625 | 35.15625 | 1,156 / 1,024 |
| 8² lift | 68 | 45.138889 | 35.15625 | 35.15625 | 1,156 / 1,024 |
| 32² slide | 1,024 | 8.7890625 | 8.7890625 | 8.7890625 | 16,900 / 16,384 |
| 32² lift | 1,028 | 11.284722 | 8.7890625 | 8.7890625 | 16,900 / 16,384 |

Both baseline slides passed and both baseline lifts failed. The candidate passed all four cases. All 24 lift center samples matched Blender exactly on each grid. At the final offset, position and UV errors were zero, winding agreed and maximum geometric face-normal vector error was below 7.03 × 10⁻⁸. All 144 tilted faces matched on each lift. Each unchanged scene control recorded one mesh hit. These Debug runs establish geometry agreement. The optimized timings below come from earlier revisions.

**Legacy meshes.** MPMS v1 and v2 contain no split history. A pair of triangles saved without that history stays triangulated, even when the faces look like a split quad. A fresh transform can record new splits. Meshes carrying that history require MPMS v3, even without an active subdivision modifier. Older readers cannot decode those meshes.

## Seamed slides and lifts

Run `python3 Scripts/Comparison/drag.py --seamed` for seven changes per gesture on the 8² and 32² grids. The two halves have separate UV islands. The outer quarters carry split normals tilted in opposite directions. The central band starts with normals pointing straight up. Sliding the center vertex should leave that band unchanged. Lifting it should turn the normals around the raised patch, including at stationary neighbors.

The earlier probe at `7b5d60fed` passed the slides but missed both lifts by **3.547853°**. The [normal transport change](../Sources/PolyGeometry/src/pg_modeling.cpp) at `79cf608a7` carries the authored directions through the changing control surface before splitting warped quads. The comparison requires four extra editable faces on each native lift and none on the slide. The evaluated topology must agree with Blender in both cases.

The final stack and scene captures must match byte for byte. The Blender check pairs the four sheets by lattice position and verifies face order around each cell, seam flags on both sides of each island, UV coordinates, geometric face normals and custom normals at every corner. The maximum split-normal angle must stay within **0.1°**. The report also counts Blender’s central corners that move more than 0.1° from vertical. A lift with no such movement fails even if both sides produce the same flat result.

A direct Release PolyGeometry check at `1c7252926` compared the final offsets to Blender 5.3.0 (`02f0899d78e3`). All four surfaces matched in position, winding, seam flags and UVs, with peak geometric normal error below 6.06 × 10⁻⁸ and peak split-normal error **0.007593°**. The 8² and 32² grids had 64 and 256 seam edges respectively. On each lift, 768 central corners moved by more than 0.1° in Blender. Resetting the central normals to vertical in a disposable control capture reproduced the **3.547853°** miss on each lift. The same reset passed on both slides. Changing one seam flag failed the comparison on all four surfaces.

Use `--dense` for the same 8² checks followed by a 128² slide with 80 warm samples. The large-grid timing covers only the slide.

## Preview retention and cancellation

The editor now marks a solve as a mesh preview only when the active history transaction has an outcome with changed meshes. The synchronous editor refresh, queued playback submission and followed updates carry that signal. Edit mode, viewport quality and committed change hints alone leave the ordinary cache policy in place.

The evaluator reuses existing entries and keeps the latest preview's visible stack outputs and display buffers per document. It skips new intermediate modifier prefixes during the preview. Overlapping requests can share a build. The newest solve retires older transient entries, releasing their broker leases. The next ordinary evaluation promotes matching entries after commit or drops provisional entries after cancellation. Calling `cancelPreview()` alone does not notify an evaluator. The editor follows it with a scene refresh.

The general limit remains **512 MiB**. Under a tight budget transient entries are evicted first, so a preview may need rebuilding if both states cannot fit. Broker admission and critical pressure still take precedence. Render packets held by callers can outlive cache eviction. Transform caching is unchanged.

A shape key or skin binding can deform the cage before the first modifier runs. Each preview keeps at most one temporary deformation per object alongside the committed result. A new input releases its previous temporary lease before requesting another. An unchanged preview can reuse the temporary mesh. A commit promotes it on the next matching evaluation. A cancellation refresh reuses the original mesh. The shape-key tests cover both endings and a broker sized for the base and exactly one preview.

A broker can fit the committed scene and one preview but refuse the next preview while the old one still holds leases. After the newest packet retires superseded entries for its document, it retries refused visible stacks and displays once using the same broker. The initial refusals still count. Concurrent callers can repeat work while a result lacks a lease.

On the 8 × 8 slide with a dedicated 2.5 MiB broker and 5 MiB evaluator limit, the second preview retained 2,309,264 bytes after retry. Committing immediately reused the mesh and both displays, up from zero mesh hits and one display hit. In a separate cancellation run, the restored scene reused the original mesh and both displays at 1,345,440 bytes. The regression is in `MeshPreviewResidencyTests`.

### Measured before and after

On an 8 × 8 grid with a 5 MiB limit, first evaluate the committed edit cage, then slide the center through 12 distinct positions, repeat the last preview unchanged, cancel once and evaluate the restored document. The committed cache began at 1,345,440 bytes.

| Measurement | Original | Bounded previews |
|---|---:|---:|
| Last preview estimate, bytes | 4,999,120 | 2,309,264 |
| Unchanged preview mesh hits | 1 | 1 |
| First restored mesh / display hits | 0 / 0 | 1 / 2 |
| Cache after cancellation refresh, bytes | 4,999,120 | 1,345,440 |

The 32 × 32 follow-up used the default limit and a cold start without a primed committed mesh. Each path ran 83 changed samples including 80 warm steps. Both unchanged controls hit. The new estimate stayed constant for the entire drag. Final surface data matched the original MacPoly output exactly, including the lift discrepancy with Blender at that revision.

| Gesture | Final cache MiB before → after | Process peak RSS MiB before → after |
|---|---:|---:|
| Slide | 509.9 → 14.5 | 568.1 → 94.2 |
| Lift | 510.9 → 14.5 | 601.9 → 74.6 |

Three more alternating pairs of runs reproduced the same final surfaces, unchanged hits and cache estimates. Process peaks ranged from 546.1–562.2 MiB before and 70.5–74.3 MiB after for the slide, and 599.2–696.5 MiB before and 71.6–74.7 MiB after for the lift. The first updated slide had an 11.185 ms warm p95. Its three repeats ranged from 2.387 to 2.686 ms. These runs establish the residency change, with too much timing variability to claim a tail-latency improvement.

The table gives individual optimized CPU runs. The comparison used the same Release PolyCore and PolyGeometry libraries from `d6a8fd8fd` on both sides. The only library source change through the starting checkout `75f2aab4e` was unrelated shortest-path selection. The updated evaluator and driver were compiled with Swift `-O`. Peak RSS is a process high-water mark through the final edit, separate from estimated cache residency.

To repeat, build the current driver from the repository root, then run the optional cancellation input directly. Only this input primes the committed mesh and records restored hits.

```sh
python3 Scripts/Comparison/drag.py --grids 32 --samples 80
python3 -B - <<'PY'
import json
from pathlib import Path
from subprocess import run
folder = Path(".build/drag")
source, result = folder / "cancel.json", folder / "restored.json"
source.write_text(json.dumps(dict(n=8, axis=0, offsets=[i/512 for i in range(1, 13)],
                                  cache_limit_bytes=5*1024**2)))
run([folder / "drag", source, "scene", result], check=True)
data = json.loads(result.read_text())
print({k: v for k, v in data.items() if k not in ("samples", "surface")})
assert data["repeat_hits"] == data["cancel_mesh_hits"] == 1
assert data["cancel_display_hits"] == 2 and data["cancel_bytes"] == data["committed_bytes"]
PY
```

## Original smoke measurements before preview retention changes

26 December 2026, MacPoly libraries at `d6a8fd8fd`, Apple Swift 6.4.4, Blender 5.3.0 `02f0899d78e3`, macOS 27.2.1, Apple M4 Pro, 14 CPU cores, 64 GiB. Three consecutive default-size runs used the same optimized binary. Cold is the median of three first edits. Warm p50 and p95 are ranks 32 and 60 in the sorted pool of 63 changed edits per row. Peak is the highest process RSS observed through the last sample across those runs.

| Grid and drag | Path | Cold ms | Warm p50 ms | Warm p95 ms | Peak MiB |
|---|---|---:|---:|---:|---:|
| 8² slide | Stack | 0.708 | 0.141 | 0.155 | 15.1 |
| | Scene | 1.175 | 0.322 | 0.350 | 45.5 |
| | Blender | 0.880 | 0.640 | 0.739 | 242.5 |
| 8² lift | Stack | 0.753 | 0.152 | 0.163 | 15.4 |
| | Scene | 1.213 | 0.342 | 0.478 | 49.9 |
| | Blender | 0.903 | 0.642 | 0.743 | 241.3 |
| 32² slide | Stack | 2.264 | 1.411 | 6.565 | 46.7 |
| | Scene | 3.944 | 2.865 | 3.215 | 462.7 |
| | Blender | 3.026 | 1.369 | 1.437 | 248.0 |
| 32² lift | Stack | 2.531 | 1.430 | 1.768 | 41.0 |
| | Scene | 3.927 | 2.927 | 3.347 | 495.8 |
| | Blender | 3.174 | 1.347 | 1.510 | 246.8 |

The 32² direct-stack slide was noisy. Its per-run p95 was 7.976, 1.553 and 1.642 ms. The runs were sequential on a shared machine, with no CPU isolation. The first run followed the build. The table retains the slow samples.

**Cache behavior.** All 24 distinct edits in each scene run missed the mesh, prefix and display caches. The unchanged final control hit the mesh cache once every time. On the 32² slide, estimated scene cache residency rose from 20.2 to 161.4, 322.9 and 484.3 MiB at steps 1, 8, 16 and 24 in each run. This approached the default 512 MiB cache budget. Estimated residency and measured process RSS are different quantities. This short run does not establish behavior after eviction or prove a leak.

**Surface findings.** The two MacPoly paths agreed in every case. On both slides, all positions, face windings and UVs matched Blender, with maximum face-normal error below 6 × 10⁻⁸. The 32² slide covered 16,900 vertices, 16,384 faces and 65,536 corners.

In these original runs, [MacPoly’s transform](../Sources/PolyGeometry/src/pg_modeling.cpp) split the four warped cage quads and subdivision treated the triangles as control faces. Blender kept the quads. The 32² cage therefore had 1,028 versus 1,024 faces. After subdivision and replication, MacPoly had 16,932 vertices and 16,416 faces versus Blender’s 16,900 and 16,384. A 15.625 mm input lift moved the nearest evaluated center by 11.285 mm in MacPoly and 8.789 mm in Blender. Treat the lift timings as costs for **different outputs**.

At both grid sizes, 132 MacPoly vertices and 100 Blender vertices lacked counterparts. That left 176 and 144 unmatched faces respectively. UVs, winding and normals agreed on the remaining faces, but none of the tilted faces had a full match. Those runs could not establish geometric normal agreement on the raised patch.

## Reproduce on Apple silicon

From the repository root with Xcode, Python 3 and a local Blender installation, run

```sh
python3 Scripts/Comparison/drag.py
```

The runner builds the tracked project's **Release PolyEvaluation target** and dependencies, then compiles the Swift driver with `-O`. All products, logs and evidence go under `.build/drag/`. Override `BLENDER` with the path to a Blender executable if needed. The default is `/Applications/Blender.app/Contents/MacOS/Blender`. No project generation, add-ons, UI automation, rendering or GPU tests are involved.

Each invocation prints a unique `run-*/` directory. Keep its `result.json` together with each case's input `gesture.json`, raw `stack.json`, `scene.json`, `blender.json` and process logs. A raw file contains every timing and the final surface. To repeat a short run on the **same binary**, either command applies the same checks. The runner still accepts `--strict` for compatibility.

```sh
python3 Scripts/Comparison/drag.py --reuse
python3 Scripts/Comparison/drag.py --reuse --strict
```

Rebuild after source changes. The runner accepts distinct even grid sizes from 4 to 64 and 1–100 warm steps. Use `--grids 8 --samples 5` for a quick harness check. Both gestures require agreement between stack and scene and between scene and Blender. A failed step stops the run immediately. A final surface mismatch causes exit 1 after the runner saves the case results. To reproduce the original smoke table, use the three commands above in order at the original harness revision `4d5da3aee`, take cold from each raw sample 0, pool samples from index 3 onward and take the maximum final `peak_bytes` divided by 2²⁰.

## Inputs and timing

Each case starts a fresh process per path. A 2 m square grid in XZ has its center at (2, 0, 0), +Y winding and one UV layer with U increasing along X and V along Z. The grid has N × N quads. Move just its center vertex in +X (slide) or +Y (lift), from zero to one quarter of a cell width. Steps use the same list of increasing absolute offsets in all three runs. The stack stays attached for the whole gesture.

1. Mirror across X = 0 without welding or bisecting.
2. Apply one Catmull–Clark level, smoothing boundary corners, with linear face-varying UVs. Blender uses `ALL` boundary smoothing, `NONE` UV smoothing and no limit projection.
3. Array twice in total with a constant +8 m X offset. The four disjoint sheets avoid coincident vertices, making correspondence unambiguous.

| Path | Start and finish of one timed step |
|---|---|
| MacPoly stack | Begin `MeshEditOperation.transform.preview` against the original cage in a live `TransactionHistory` session. Obtain the edited snapshot and run `ModifierStackEvaluator.evaluate` to an evaluated mesh. |
| MacPoly scene | Same preview. Reuse one incremental `SceneEvaluator` across steps and obtain the evaluated mesh from its CPU render packet. Includes cache lookup, scene work and display triangulation for the result and edit cage. |
| Blender | Set one original mesh vertex via Python in Object Mode, call `Mesh.update()`, update the dependency graph and read the evaluated object's mesh data directly. No `to_mesh()` copy. |

MacPoly uses `.viewport` so the one requested subdivision level actually runs. Its `.interactive` setting would drop this stack to zero levels. Stack bypasses the scene cache but can reuse kernel data. Scene records actual mesh hits, prefix stages reused, display hits and cache size. An additional identical scene evaluation must hit the mesh cache and is excluded from the drag timings. Blender uses its regular background dependency graph. Neither side measures mouse handling, a frame on screen or undo commit. The two native callers and Python have different overheads.

Cold is the first changed sample with no preceding evaluation of the stack. Process launch, grid creation, modifier setup and beginning the preview are outside the timer. Two subsequent changes settle the process. Warm p50 and p95 are nearest ranks over the remaining 21 changed samples by default. `edit_ms` ends after the MacPoly preview or Blender mesh update. It is part of the total. Peak memory is Darwin `getrusage(RUSAGE_SELF).ru_maxrss` in bytes converted to MiB. Setup, cold and end-of-drag readings are cumulative process high-water marks. They include the host, allocators, caches and prior untimed probes. They exclude the final cache control, surface serialization and external comparison. These numbers cannot isolate modifier allocations.

## Geometry checks

After each step, the evaluated vertex nearest the original center must advance. On a regular quad grid the central Catmull–Clark weight is 9/16. The harness checks that displacement and the expected 4(2N + 1)² vertices and 16N² faces on every step of both gestures in all three paths. These counts describe the evaluated surface. The editable cage can change topology.

At the final offset, map vertices one-to-one by position within 10⁻⁵ m using neighboring spatial cells. Reject ambiguous matches. Pair faces by mapped vertex membership, then check cyclic order without allowing reversal. Compare per-corner UVs by their corresponding vertices and geometric face normals from each engine. Euclidean tolerances are 10⁻⁵ in UV space and 10⁻⁴ for normal vectors. The ordinary grid mode does not test smooth shading or custom split normals. Use the seamed comparison above to check custom normals. Unmatched vertices and faces are reported on each side separately. Error maxima and winding, UV and normal checks cover **matched geometry only**. A missing face cannot count as a passing face.
