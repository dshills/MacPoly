# Q17 and Q18 sculpt publication

The 115.47 ms P08 measurement covers `MultiresSession.finish()`. The editor calls the same method before committing the stroke. Instrumenting this path on the saved [Hazel](milestones/P08-Hazel.macpoly) head located two whole-mesh validations, one at the end of sculpting and another after encoding and restoring local displacement patches. Each took approximately 59–66 ms. Transaction commit and display happen outside this interval.

For fixed-topology strokes and patch restoration, the kernel keeps the validation of the immutable source's incidence, element IDs and corner attributes. The two callers can change only positions and masks. Each publication checks finite vertex data, recalculates scale tolerance, and tests affected edges and faces with the standard geometric predicates. A tolerance change triggers a full geometry scan, including remote edges. Missing source certification, an unsupported face type or a failed predicate routes through the full validator and its original diagnostics. The explicit validation API and topology-changing operations retain their existing behavior.

## CPU replay

Two interleaved batches of ten strokes per build exercised 38,402 vertices and 38,400 quads at the fourth detail level on the M4 Pro. The first batch ran the original kernel first and the second reversed the order. The probe used optimized C++ and Swift with Release libraries. Values are milliseconds across 20 independent replays of 100 pressure samples each.

| Operation | Baseline median | Revised median | Baseline p95 | Revised p95 |
| --- | ---: | ---: | ---: | ---: |
| Start session | 18.06 | 18.79 | 19.23 | 19.37 |
| Apply one dab | 0.83 | 0.83 | 0.95 | 0.94 |
| Snapshot every fourth dab | 0.20 | 0.21 | 0.24 | 0.23 |
| Finish | 117.19 | 2.72 | 119.27 | 2.78 |
| Commit one transaction | 0.86 | 0.85 | 0.97 | 1.11 |

Five more replays per build with X symmetry enabled measured median finish times of 117.51 and 2.76 ms respectively. For each brush configuration the original and revised kernels produced identical encoded meshes and sparse record digests, one revision and 296,640 bytes of history. Undo and redo restored the respective original and edited record and active mesh. The editor still checks the source revision before accepting a result.

## Repeat

After a Release build, run the commands from the repository root. To isolate the kernel effect, use the same probe source with both sets of libraries and compare `quadResult` for the same symmetry setting. Each invocation times undo and redo once, on the first replay.

```sh
bash Scripts/Parity/brushes.sh docs/milestones/P08-Hazel.macpoly Release 10 off
bash Scripts/Parity/brushes.sh docs/milestones/P08-Hazel.macpoly Release 5 mirror
```

The [publication tests](../Tests/PolyGeometryTests/SculptPublicationTests.swift) compare certified and uncertified clones for masks, collapse, self-crossing quads and changed global tolerance. A mirrored stroke checks both footprints and independent ownership of previews before and after publication.

These CPU operations do not measure queue delay or a displayed frame. W03 still requires input-to-visible timing on a million-vertex sculpt and physical tablet testing. W05 measures procedural placement and has a separate workload.
