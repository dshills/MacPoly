# Medusa CPU evaluation and cache identity

On an M4 Pro, a 19-frame profile of [Medusa](milestones/P09-Medusa.macpoly) found a 17.50 ms median cost to compute the full canonical mesh digest after deformation. The 80,000 vertices moved, but the digest also read every edge, face and corner. Median deformation took 5.51 ms, display triangulation 5.41 ms and full scene evaluation 31.49 ms. Stage medians come from separate calls and need not sum to the full time.

A successful position-only mesh clone preserves the source topology, layers, masks, material assignments and IDs. Directly displayed clones use the canonical source digest plus every resulting vertex ID and double-precision position in order. The temporary buffer is 16 KiB regardless of mesh size. An explicit prefix keeps these addresses distinct from canonical hexadecimal mesh digests. The CPU and GPU caches share the address. A change in the source, including a new render UV layer, invalidates the cache even if the final positions agree.

Modifier stacks, geometry graphs, grooms and topology repair retain the general evaluation path. Persistent mesh hashes remain canonical. The deterministic frame signature uses the original content key and canonical evaluated digest. Asking for either canonical value explicitly can still incur the full digest cost.

## Isolated measurements

Two runs per build used a fresh evaluator each time, 240 full-quality frames, then the same 240 frames shuffled with seed 421. The baseline and revised builds ran in that order, then the order was reversed. Times are milliseconds on the M4 Pro, using Release dependencies and optimized Swift. The median column uses the upper middle sample, and p95 uses zero-based sorted index 228. Other compilation activity varied across runs.

| Evaluation | Baseline medians | Revised medians | Baseline p95 | Revised p95 |
| --- | ---: | ---: | ---: | ---: |
| Sequential | 29.54, 30.36 | 13.67, 13.99 | 51.78, 47.82 | 15.55, 17.69 |
| Random scrub | 30.33, 29.60 | 13.82, 13.26 | 32.27, 31.65 | 15.27, 14.51 |

In each revised run, cold frame 0 alone exceeded 41.67 ms, at 41.91 and 42.43 ms. The timed section ends when the scene packet returns. It excludes GPU upload, presentation and any explicit request for canonical hashes. W06 interactive playback and a matched Blender speed comparison remain open.

## Reproduce correctness

From the repository root after a Release build, run the following command.

```sh
bash Scripts/Parity/medusa.sh .build/parity/rig-check Release verify-display
```

The command reads the committed P09 fixture. The pre-change reference combines all 240 canonical arm mesh hashes and content keys with every display vertex, material submesh, triangle index and wire index byte on arm64. Independent baseline and revised evaluations produced identical signature files. The check fails on drift. Never replace the pinned digest from a changed implementation alone. The fixture contains random document IDs, so reauthoring it changes the reference.

`DeformationCacheTests` exercises same-revision edits to weights, joint transforms, the last record of a partially filled chunk, UV and color layers, and a switch between direct display and an array stack. Differential mode also compares canonical mesh content and display bytes against uncached evaluation.
