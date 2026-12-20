# Primary visibility checks on Metal

## Failure evidence

The original P11 Drift deliveries disagreed intermittently despite successful Metal command completion. In Distance frame 45, 740 alpha values differed between the two later deliveries within the tile beginning at film pixel (512, 256). In the affected area the first delivery lost 1/24 coverage at 739 pixels and 2/24 at one pixel. Depth, projected position, normal, diffuse, emission and beauty changed together. The first-sample IDs agreed. The second delivery matched a separate render and the two earlier frames at that exact time. That combination points to intermittent primary visibility loss before compositing. It does not establish a hardware or driver cause. Before the change, 450 further cropped renders of the suspect tile all matched the reference.

## Change

Tiled Metal renders with geometry and AOVs record a primary hit bit after the alpha tests for each accepted sample. A separate Metal dispatch traces only the camera ray, using the same absolute pixel, sample, lens, shutter, scene and alpha decisions. It compares every active pixel and sample against the recorded bit. Already converged pixels are skipped using the recorded prefix length. Each verification window contains at most 32 samples. A completion counter detects incomplete verification dispatches.

On a discrepancy the export discards the entire resident tile. After the completed commands have drained it recomputes the tile once using smaller row batches and rechecks it before passing any data to the writer or checkpoint store. A second discrepancy fails the export. The tile engine identifier changed so a checkpoint written without verification cannot be reused. Existing completed delivery receipts still require a fresh destination for a fresh rendering test.

The check reserves eight bytes per resident pixel and 256 bytes for status and alignment. Verification performs additional primary intersections. It does not trace subsequent bounces, evaluate direct lighting or write pass data. The viewport, CPU tracer, untiled still path and tiled renders without AOVs do not run this check. The audit compares hit versus miss. It cannot detect a wrong surface when both traces hit something, shared systematic errors, or secondary-ray disagreement.

## Reproduction

Run PrimaryVisibilityTests on an Apple Silicon Mac with hardware ray tracing. The tests use an injected MSL variant to suppress primary hits in a successful dispatch. They require exact recovery across beauty, depth, normals, albedo and all transport passes. A persistent fault must produce neither a consumed tile nor a reusable checkpoint. A second case crosses the 32-sample window with adaptive sampling and a nonzero sample offset.

After building Release, supply a known-good Drift directory containing reference EXRs. The comparison renders each frame afresh and compares all 53 channel planes by bit pattern without writing another film.

```sh
reference=.build/parity/p11-d/Drift/Repeat
for frame in 1 41; do
  bash Scripts/Parity/drift_visibility.sh "$reference" Aurora "$frame" 3
done
for frame in 25 26 28 32 41 42 45; do
  bash Scripts/Parity/drift_visibility.sh "$reference" Distance "$frame" 3
done
```

On the M4 Pro, all ten isolated tile, pass, temporal and visibility tests passed. The nine frames above were chosen from frames that differed across four archived jobs. Three fresh 800 × 500 renders per frame, at 24 samples and four bounces, matched the reference on all 53 channels. No natural disagreement was observed in these verification runs. Fault injection established the recovery path. Full-movie deterministic qualification and performance parity remain open.

The extra visibility traversal has a measurable cost. On the problematic 256 × 244 crop, two runs of 40 warm repeats averaged 56.1 and 62.2 ms before verification and 88.5 and 94.9 ms with it. These are isolated development-library timings during concurrent work. This narrow, mostly empty crop exaggerates primary-ray cost and does not estimate whole-job throughput.


## Command scheduling

The CPU now encodes up to one next command buffer during the preceding GPU submission. For tiled pass exports and dense scenes, the CPU checks successful completion before committing that next buffer. This preserves serial execution, command budgets and the same independent primary verification. The final verification command must complete before inspecting the status word. An injected fault on the very last sample and pixel of a calibrated 288 × 269 tile exercises this boundary.

In the isolated M4 Pro build, all ten focused tests and all 27 full-frame comparisons above passed again after the scheduling change. All 53 EXR planes matched bit for bit and no full-frame run needed a retry.

The table reports mean elapsed milliseconds per warm crop render including an alpha, depth and red channel comparison against the archive. Times use frame 45 and the same sample and bounce settings as the full-frame comparison. We interleaved the original and revised schedules in two rounds with opposite ordering. Each schedule had four runs of 40 warm repeats on Distance and four of 20 on Aurora. The pre-verification baseline ran twice per crop in the second round only.

| Crop origin and size | Before verification | Serial CPU encoding with verification | One buffer ahead with verification |
| --- | ---: | ---: | ---: |
| Distance (512, 256), 256 × 244 | 65.8 | 68.8 | 67.7 |
| Aurora (256, 0), 256 × 256 | 59.8 | 65.4 | 64.6 |

These development measurements vary with concurrent host load. Small differences may fall within run-to-run noise. The extra visibility traversal remains a cost of verified AOV output.
