# Editing and rendering measurements

Local Apple M4 Pro results against `829b896`. These are separate tests, with a [reproduction guide](../Scripts/Performance/README.md#stroke-completion-solid-shading-and-import-measurements). Compile and test work overlapped some runs, so small timing differences may reflect system load.

| Workflow | Before | After |
| --- | ---: | ---: |
| First 4K paint commit | 321.99 ms | 186.56 ms |
| Warm 4K commit, median | 318.45 ms | 71.63 ms |
| Immediate undo, median | 106.74 ms | 0.290 ms |
| Immediate redo, median | 106.65 ms | 0.254 ms |
| Solid orbit p95, 1080p offscreen | 9.95 ms | 9.08 ms |
| Solid orbit median | 8.18 ms | 8.52 ms |
| Metal glass error, 256 samples | 8.55% | 7.80% |
| Metal glass error, 4,096 samples | 5.69% | 4.67% |
| Native Blender save, one 8 × 8 PNG | 0.703 ms, texture omitted | 1.122 ms, exact packed image |
| 240-part OBJ import, median | 87.71 ms | 68.16 ms |
| OBJ work assigned to the main thread | 87.71 ms | 23.51 ms |
| Undo steps to remove all parts | 240 | 1 |

## What the checks cover

* **Paint.** All six output PNGs matched. Sparse history occupied 384,448 bytes on each build. Encoded results have a separate cache capped at 64 entries and 64 MiB. Evicted results use the slower patch reconstruction path. The brush drag timing in [the previous study](STUDIO_BENCHMARKS.md) excludes this completion cost.
* **Solid mode.** The specialized pipeline covers opaque studio surfaces. Masked, blended, normal-mapped, procedural, diagnostic and X-ray surfaces retain the full path. Three paired runs of 40 views used a 250,000-triangle grid and a Metal queue fence. Final raw BGRA bytes matched in each pair. The p95 improved while median time rose. The on-screen baseline was occluded and aborted. The 20 ms presentation budget remains unverified for this build.
* **Glass.** At 4,096 samples the Solstice Metal render measured 2.80% frame RMS, 4.67% glass, 3.14% cap, 2.24% shadow and 0.99269 SSIM. This meets those image targets on this fixture with denoising off. Elapsed time rose from 113.30 to 153.07 seconds while the candidate competed with build and test work. At 256 samples both engines reduced glass RMS but lost about 0.0004 SSIM. CPU took longer. See [transport details](PARITY_GGX.md).
* **Blender.** Blender 5.3 reopened both PNG and JPEG fixtures. Two editable Principled materials shared one image per scene. All original image bytes matched. See the [supported texture settings](PARITY_BLEND.md#materials-and-packed-images).
* **Imports.** Five trials followed a warmup. The new publication step runs on the main actor after parsing and reference remapping. This test excludes viewport refresh, window creation and dialog time. The checks cover stale destinations, cancellation, undo, redo, shared meshes and rig references. The in-process AppKit test also checks separate documents and read-only previews.
