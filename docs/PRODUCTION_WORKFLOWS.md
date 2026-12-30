# Production workflow benchmarks on Apple silicon

The first question is how long an artist waits between changing a shot and seeing the result. The second is whether the change survives saving, undo, export and restart. These are automated local measurements. Human task time, discovery, final-quality animation, actual display presentation and release qualification remain open.

## First use of glass and Quick Render readiness

The archive at `bf10067f8` adds the two glass pipelines requested by Lounge. A diagnostic run observed both reflections and lamp shadows, with no point colors, stage, soft sun, ripples, soft shadows or varied copies on glass. The other four projects did not request glass. Both the build helper and live renderer use [the same glass descriptor](../Sources/PolyMetal/SurfacePipeline.swift). Unarchived combinations still compile on demand. On the M4 Pro, the archive grew from 16,310,640 to 17,516,768 bytes. All 27 states reopened under strict lookup.

The M4 Pro ran eight separate processes with fresh mesh and fragment entry point names. A test copy of the shared descriptor selected the renamed functions. The order was archive, control, control, archive, repeated twice. Starting after library load, the median for both glass pipelines together fell from **1,580 ms to 280 ms**. The measured interval includes opening the matching two-state archive and waiting for both concurrent pipeline requests. Archive generation and the subsequent strict lookup checks were untimed. This isolates cold glass preparation. It does not measure total app startup.

At `ac035a7fc`, the [native Quick Render probe](../Scripts/Parity/workflow_preview.swift) checks ordinary offscreen readiness. Earlier probes checked the viewport, which also requires stage pipelines after the stage deferral change. All 60 captures from the 25-state comparison lacked a positive observation. Their draft and refinement clocks are still valid. The [analyzer](../Scripts/Parity/workflow_startup.py) separates legacy and offscreen runs and refuses mixed scopes.

Two Debug pairs per project compared the 25-state and 27-state archives in both orders with warm system caches. All 20 drafts matched the first control draft for their project, and all 20 refinements matched independent replay anchors. The ordinary catalog was ready by panel open in all 20 runs. With a deliberate 1.5-second delay on Lounge, the catalog first appeared 1,353 ms after panel open and the draft arrived at 1,576 ms. Normal Lounge entry-to-draft times were 477 and 506 ms with the prior archive, 479 and 480 ms with the new one. These runs do not establish a warm speedup.

## Mira draw grouping control

The M4 Pro Debug CLI `5c5547d981bd` reproduced all 32 frame-40 raster images in 16 alternating pairs with normal and deterministic Swift hashing. The mini used its own retained instrumented build from `3c862665e` with deterministic hashing. Of 32 launches, both depth buffers matched every time, first-draw HDR matched 31 times, and pre-ink color and decoded PNG matched 30 times. The two PNG outliers differed at one and six pixels, each by at most one code value. This is separate evidence from different executable versions.

A disposable M4 diagnostic changed only the submission of the 36,168-index skin draw in the fixed wrist shot. It used four repetitions per mode and the same evaluated packet, shader and reference. Stock, copying the index buffer, and prefixing two, four or eight degenerate triangles each matched all four times. A single degenerate prefix changed the same three pixels every time. Splitting after triangle 8,192 changed the same two pixels every time. At (264, 101), blue decreased by one, matching mini launch 17. The split also increased blue at (292, 101), which did not change on the mini. This demonstrates sensitivity to grouping. It does not identify what triggered the stock outliers.

No geometry, shading, reference image or tolerance changed. [The repeat probe](../Scripts/Parity/workflow_mira_repeat.py) reports the first 32 changed pixels in row order with signed RGBA differences (actual minus reference). Bounds, peak, recurrence and pass or fail use all changed pixels. Every output image is retained.

## Surface pipeline archives

Release packaging at `e4776854d` adds a read-only Metal binary archive alongside the compiled raster library. The [generator](../Scripts/compile_pipelines.swift) shares [the function constants and render descriptors](../Sources/PolyMetal/SurfacePipeline.swift) with live rendering. It reopens the serialized file and asks Metal to reject any pipeline that would require compilation. The 25 states cover ordinary and stage lighting, lamps, two ink variants and three reflection variants. No shader source or material setting changed.

The archive targets the **packaging GPU**. Different devices or drivers may compile at runtime. With no GPU the helper returns 77 and packaging retains the library. With no Metal tools, runtime source compilation remains available. The app and its bundled command-line helper use the same resources. Standalone clients retain their own bundle lookup. MacPoly never writes to the archive at runtime. Rebuild the app before staging because an older executable with matching shader text can ignore the new resource.

- The M4 Pro verified all 25 states. Initial generation took 25.7 seconds. The final staged archive was 16,310,640 bytes.
- The M1 mini independently built an archive of 15,978,896 bytes using retained sources. All 25 states passed strict lookup in a fresh process. An eight-state control correctly missed all 17 extra states. Its retained app could not load the new archive, so end-to-end tests of the updated executable on M1 remain open.
- The packaged layout test loaded all 25 states and the same probe in standalone layout selected embedded source. Focused tests cover a missing archive, an unreadable archive, an unarchived variant, helper location and unchanged frame output.

The disposable M4 Release app and bundled CLI `ca20325cd99e` passed local signature verification. The CLI and dSYM shared a UUID. The packaged archive passed all 25 strict lookups and the packaged fallback test. The bundled CLI reproduced all 25 raster exports across the five projects, 24 additional Mira exports and five four-sample path-traced frames exactly. This was a local ad-hoc signing check. Distribution signing, installation and testing the new executable on other hardware remain separate.

### Cold compilation and warm launches

Eight M4 Pro trials used unique vertex and fragment names with a matching precompiled library, in archive, control, control, archive order twice. A test copy of the catalog loaded each renamed library directly. The table gives medians in milliseconds from four processes per method. Archive creation was outside the timer. Every archived trial also passed strict lookup for all eight states. A separate stock-name trial with warm caches measured roughly 3 ms of overhead for opening the archive.

| Setup step | Library alone | With archive |
| --- | ---: | ---: |
| Load library and ordinary catalog, fresh names | 1558 | 185 |
| Request stage after ordinary setup, fresh names | 1574 | 145 |
| Load library and ordinary catalog, warm names | 5.8 | 8.8 |

Stage preparation can overlap the ordinary catalog in the editor. The isolated figures should not be added to predict panel latency. A separate compiler concurrency experiment reported a limit of 14 tasks under either setting and showed no consistent speedup. The app leaves the system preference unchanged.

### Native Quick Render comparison

Both runs used the same Debug app code, isolated homes, asynchronous preparation and a 768 × 432 panel. The first observed run for each project is separated from five additional pairs in alternating order. Numbers are milliseconds from benchmark entry to the first draft, including document setup. The Release build was running concurrently and OS caches were not cleared. First observations can share earlier projects' shader specializations.

| Project | First, standard | First, archive | Warm median, standard | Warm median, archive |
| --- | ---: | ---: | ---: | ---: |
| Watch | 4465 | 1918 | 650 | 639 |
| Lounge | 471 | 1995 | 480 | 467 |
| Hypercar | 511 | 685 | 554 | 521 |
| Autumn Island | 1657 | 442 | 293 | 407 |
| Mira | 5791 | 1948 | 1653 | 1636 |

All 60 drafts matched their project baseline. All 60 refinements matched the independent replay anchors. Of the 25 warm pairs, 14 drafts and 13 refinements arrived earlier with the archive. The median paired savings were 11 ms and 9 ms respectively. These results support a cold compilation improvement. They do not establish a general warm speedup or resolve the intermittent Mira variation.

To repeat the packaged archive check, set `MACPOLY_SURFACE_BUNDLE` to the absolute path of a locally staged MacPoly.app containing both compiled resources. Run `PolyMetalTests.StageTests/testPackagedSurfaceArchiveAndFallback` on the packaging GPU. Run `python3 -B Scripts/test_compile_shaders.py` for tool discovery, missing GPU and incomplete staging checks.

## Release launch and the Mira triangle control

The Release CLI at `ac85e2247` strips local symbols after writing its dSYM and before code signing. The built executable shrank from 91,541,184 to 64,508,160 bytes. The executable and dSYM UUIDs matched. In 12 counterbalanced pairs of newly ad-hoc signed copies, every first `--version` launch improved. The paired median saving was 143 ms. Warm results depended on order. In the five-project comparison, all 100 raster exports, 36 additional Mira launches and five traced frames matched. Typical render times moved in both directions.

When packaging a Release app, [the staging helper](../Scripts/compile_shaders.py) looks for a matching Metal compiler and linker. It checks the staged source against the checkout and the complete embedded literal in both binaries before compiling Metal 2.4 with safe math. Missing tools leave runtime compilation available. A stale source, unexpected library or compiler error stops staging. The loader at `ee0ead0f8` now checks for all seven previously omitted fixed kernels before selecting a library.

The table shows medians in milliseconds for four trials per method per device. The order was offline, runtime, runtime, offline, repeated twice. Each trial used a warmed device and fresh function names. Times exclude offline compilation. Combined medians use the sum from each trial. The M4 renamed the fixed entry points as well as the mesh and surface functions. The mini used its retained instrumented code, renamed only mesh and surface functions and omitted the four stage pipelines. Compare methods within each device.

| Device | Shader source | Library | Ordinary pipelines | Combined |
| --- | --- | ---: | ---: | ---: |
| M4 Pro | Runtime | 604 | 1522 | 2114 |
| M4 Pro | Precompiled | 48 | 1502 | 1550 |
| M1 mini | Runtime | 734 | 2080 | 2814 |
| M1 mini | Precompiled | 0.19 | 2060 | 2060 |

These numbers isolate setup. They do not establish an end-to-end preview improvement. The mini's first instrumented precompiled launch took 14.4 seconds, with uncontrolled caches. Its later 12 launches had a 342 ms median compared with an earlier runtime median of 344 ms. One of 13 PNGs differed by one level across five pixels. The mini did not receive the new executable.

A disposable copy of the M4 Release app at `ee0ead0f8` passed strict local signature verification after staging and re-signing. A probe given the app bundle confirmed the precompiled library and 30 exact Mira renders. The bundled helper matched all 20 exports across five projects. Its library origin was not separately instrumented. The standalone CLI `541bf4a56fe4` matched 19 of 20 raster images, all 24 additional Mira trials and five four-sample traced images. The outlier differed only at (602,149) and (601,151), with peak channel change 22. Both pixels exactly matched the triangle control below.

### Why the normal-width change stays experimental

For the orthographic Mira wrist shot, software coverage at 1/256-pixel precision placed all 149 intermittent raw-width pixels and all 1218 changed finished pixels within 2 × 2 groups touching a face's adjacent indexed triangle. This supports sensitivity to how the GPU groups neighboring fragments. It does not prove the compiler's implementation.

The new triangle control reconstructs adjacent normals on the current triangle's interpolation plane. It reproduced its own M4 image 200 times but failed the stock comparison at 1218 pixels, with peak change 54. The ordinary diagnostic yielded 80 identical normal images and two width outliers in 80 images. On the mini, two otherwise inert discard conditions each produced the same repeatable image in 97 launches, changing 1354 stock pixels. Production keeps the original shading and exact references.

## Stage startup and Mira shading investigation

The local renderer at `9505b80cc` compiles the ordinary scene shaders first for offscreen use. A viewport requests stage lighting in its background preparation, including when a thumbnail has populated the catalog already. The viewport checks readiness without waiting for the stage lock. An initial viewport load submits both sets concurrently. Subsequent callers share the resulting pipeline objects.

In eight M4 Pro trials with fresh mesh and fragment function names, median catalog setup was 1843 ms with both sets requested concurrently and 1721 ms with only the ordinary set. The library itself was compiled before timing. Adding stage lighting after ordinary compilation took a further 1656 ms at the median. Deferring it to the first interactive draw would be a poor trade for the editor.

The signed M4 Pro Release CLI `9c5894ebe478` and prior `6a604f8e2511` ran ten launches per project per build in four blocks of five, updated, prior, prior, updated. These are fresh process medians in milliseconds with existing system caches.

| Project | First progress, prior | First progress, updated | Exit, prior | Exit, updated |
| --- | ---: | ---: | ---: | ---: |
| Watch | 70.9 | 69.6 | 147.4 | 126.9 |
| Lounge | 68.3 | 66.6 | 130.7 | 130.2 |
| Hypercar | 64.3 | 62.2 | 133.1 | 126.3 |
| Autumn Island | 66.5 | 65.8 | 107.8 | 100.0 |
| Mira | 124.6 | 124.3 | 189.3 | 188.4 |

First progress was earlier in 33 of 50 pairs. The first updated Watch export still took 1867 ms, with 1266 ms before first progress. The maximum prior Watch time was 1327 ms. The first-use stall remains open. All 100 ordinary exports and 36 further Mira launches matched the references. The five four-sample traced outputs also matched. The mini has not run this executable.

The moving-camera stage comparison with the previous shader matched all 26,438,400 compared RGB channels. Median GPU times were 4.07 and 4.08 ms.

### What is fixed in the ink pass

The guide now preserves the backs of open sheets visible in the main pass. The contact filter follows the display scale of a unit-weight line, independently of the thickest outline in the scene. Previously a 768 × 432 render with all lines disabled used a contact radius of two guide pixels instead of four and one quarter of the filter weight. Editing an off-camera material could therefore change on-camera shading. The earlier line-off experiment changed both effects. A regression checks a visible groove while varying an off-camera line weight between 0, 1 and 4. A separate control removes contact to verify that the groove responds. Raster and traced jobs reject earlier frames on resume.

### What still varies

Two of 48 M4 Pro Release diagnostic iterations differed from the verified frame by one green level at (261,106), both with fresh renderers. All other planes compared exactly. The test retained both frames and returned failure. Separate renders for each diagnostic plane cannot locate a transient within one submission.

The M1 mini reproduced two earlier outliers in 40 ordinary launches of `e7aca6ba8309`. Forty interleaved launches with Metal validation enabled produced no mismatches and no API errors. Scratch instrumentation then used older retained H libraries with the matching raster shader. The reference frame matched the retained CLI. This measures a mechanism on the mini, with a different Swift build from the current renderer.

- In 128 fresh processes with fixed Swift hashing, the 1536 × 864 ink guide and edge texture were byte-identical in every submission. Seven pre-ink HDR images already differed. No new changed locations appeared during ink compositing. The largest final difference was 19 channel levels.
- In another 128 launches, the first scene draw differed alone nine times, the reflection redraw alone five times and both twice. All 256 full-resolution depth images were identical. The redraw HDR always matched the pre-ink input. The recurring contour at (505,155)–(507,159) appeared independently in both passes.
- Restricting the surface fragment to safe math still gave seven final outliers in 97 launches. Zeroing only the normal-width argument to the drawn shader gave two outliers with peak delta one in 97, but changed 9683 reference pixels with a peak delta of 70. Neither experiment is a production fix.

On M4 Pro the shader diagnostic below produced 0/200 mismatches displaying interpolated normals and 12/200 displaying their screen-space width. A separate direct interpolation experiment repeated its width image 256 times, but changed 1218 pixels of the finished reference, with a peak delta of 54. Explicit quad exchange preserved the reference yet produced seven finished-frame outliers in 256 trials. These controls implicate derivative-sensitive shading. They do not prove a single cause for all outliers. Production retains the original normal-width calculation and exact image checks.

## Where startup time goes

The previous Release CLI was `acb3c1e8b997` at application revision `ab465d9b8`. The new reader may extend one small batch for previously budgeted JSON and mesh members. It keeps the same worker count and publishes results in manifest order. The wider batch is limited to 16 MiB of declared file sizes and one eighth of the working budget. These are byte estimates, not measurements of resident memory. Writers and serial reads retain their existing windows.

During a CLI render, device discovery now runs alongside document loading. Unavailable Metal is reported after validating the source, dimensions, camera and clip. An invalid input may have initiated device discovery. The forced-unavailable path skips it. Creating the rendering backend and checking the output destination still happen after validation.

### Native document preparation

Ten alternating pairs per project after warmup with an optimized standalone reader produced the following median read times in ms. Another ten pairs used Debug. All 100 pairs agreed on snapshots, semantic hashes, manifests, diagnostics, migration and repair flags. The last two columns show individual native Debug captures from two launches per build with existing system caches and concurrent CPU work.

| Project | Optimized read, old | Optimized read, new | Native read, old | Native read, new |
| --- | ---: | ---: | ---: | ---: |
| Watch | 6.67 | 5.43 | 76 / 79 | 56 / 63 |
| Lounge | 7.40 | 6.56 | 79 / 81 | 72 / 71 |
| Hypercar | 6.27 | 5.82 | 77 / 77 | 100 / 83 |
| Autumn Island | 6.34 | 5.44 | 33 / 33 | 148 / 29 |
| Mira | 53.65 | 48.65 | 273 / 278 | 265 / 254 |

Mira's updated native editor initialization took 206 and 193 ms. The editor starts at frame 0. Switching to the benchmark's frame 40 took a further 150 and 144 ms. The probe's own semantic hash cost another 53 and 51 ms. The total from benchmark entry to draft was 2277 and 1894 ms, compared with 1891 and 1934 ms previously. Faster isolated reads did not yield a consistent native preview speedup. All 20 drafts and 20 refinements matched and all 45 edit and replay frames reproduced the previous references.

### Diagnostic timing

In a separately compiled timing copy of the previous CLI, one 1870 ms Watch process spent 704 ms creating the Metal backend and 488 ms executing the job. Another 582 ms lay outside the interval from the first instrumentation point to the call to execute, before the first progress message arrived. Warm median backend creation was about 8 ms. The remaining interval includes process startup and pipe delivery. It cannot be attributed to any specific system service from this trace. The original 1506 ms Watch and 1346 ms Mira launches have no corresponding internal trace.

Two timing builds then alternated over eight matched pairs per project. Starting Metal device discovery earlier cut the median wait to first progress for Mira from 164 to 129 ms. The discovery version reached first progress earlier in 39 of 40 pairs. A 710 ms first launch remains in the results. These probes were separate from the shipping configuration.

### Integrated Release launch results

On M4 Pro, the integrated CLI `e7aca6ba8309` at `7a459f378` ran five fresh processes per project, followed by two such sets on the previous CLI and a final set on the updated CLI. Scene order reversed on even passes within each set. Times are independent medians in milliseconds across ten trials per build, with first launches retained. The external timer begins before process creation. First progress is the arrival of the initial render progress line after loading, backend setup and preflight. Receipt elapsed time measures the job. Pipe delivery can coalesce messages.

| Project | First progress, prior | First progress, new | Total, prior | Total, new | Highest total, new |
| --- | ---: | ---: | ---: | ---: | ---: |
| Watch | 88.9 | 78.3 | 168.7 | 170.7 | 1949 |
| Lounge | 84.8 | 74.4 | 160.2 | 152.0 | 226 |
| Hypercar | 82.3 | 75.3 | 170.6 | 146.6 | 212 |
| Autumn Island | 99.0 | 69.8 | 151.6 | 123.3 | 184 |
| Mira | 168.8 | 132.9 | 238.8 | 207.4 | 769 |

First progress improved in 37 of 50 paired observations. All 100 single-sample raster exports matched the verified project, camera, clip and decoded image. All five direct four-sample path-traced renders matched the prior CLI. Twelve diagnostic controls preserved exit codes, document hashes and error codes, including invalid inputs with and without forced Metal failure, CPU inspection and existing output protection.

First use remains unpredictable. The first Watch process reached progress at 1254 ms and spent 688 ms in the render job. The first Mira process reached progress at 132 ms but spent 630 ms in the job. A further 32 Watch and Hypercar launches switched between builds in pairs. Only the initial launch of each binary in this check exceeded 800 ms. All subsequent switches finished within 206 ms, so switching alone is insufficient to explain the stalls.

On a fixed binary, Watch first progress took 71 ms after a 25-second gap and 71 ms on the immediate repeat. Total time was 281 versus 152 ms. For Mira, first progress took 121 versus 130 ms and total time was 203 versus 211 ms. Waiting 25 seconds was insufficient to reproduce the long pre-progress delay in these trials.

### M1 mini and repeatability

The mini tested the same signed arm64 Release executable as the M4 baseline (`acb3c1e8b997`). This validates the previous shader and geometry changes on the mini. The next section records the follow-up with concurrent device lookup and the revised package reader.

All five document hashes matched the M4. Three raster and two tiled Metal processes per scene completed without warnings. All 60 Metal tiles finished without retry or resume. Forced Metal unavailability returned exit 6 and wrote no image. The first Watch raster process took 1813 ms including 1676 ms before first progress. Mira's first raster process took 6793 ms including 230 ms before first progress and 6558 ms in the job. After 56 seconds idle, Mira took 341, 342 and 344 ms. These two first-use delays occurred in different phases.

All ten scene and engine combinations had different decoded RGBA hashes across devices. For the initial images, the largest difference in a whole-image channel mean was 0.0081 on a 0–255 scale (Lounge, Metal). Aggregate statistics cannot bound individual pixel differences. Only summary measurements were returned from the mini.

The initial 25 renders repeated on the mini. Extra frame-40 tests exposed intermittent raster differences in Mira. Three ordinary renders after idle produced one 33-pixel outlier. In a second series, two of 20 standard launches differed by 1 and 36 pixels. The three differences had no overlapping positions. An independent Apple decoder confirmed each outlier. The first 12 runs with fixed Swift hashing matched.

A separate 72-run interleaved control gave 0/24 mismatches on the original, 2/24 with fixed Swift hashing and 5/24 on a validated shadow-disabled copy, compared with that copy's own reference. The largest fixed-hashing change covered 59 pixels with a peak channel delta of 27. Four shadow-disabled outliers repeated an identical 20-pixel difference. Disabling the three directional shadows changed 10,076 pixels in the reference. Neither control eliminated the instability. Raster depth and object coverage are candidates for a frozen-packet comparison. The cause is open.

On M4 Pro the previous and updated CLIs each matched in 20 ordinary and 12 fixed-hashing Mira launches. A further 12 alternating pairs on the updated CLI also matched. A deliberately wrong reference failed after both diagnostic images were retained. A repeatability failure is never counted as a pass on the strength of a small average difference.

### Startup validation on the M1 mini

The mini verified the signed Release CLI `e7aca6ba8309` against `acb3c1e8b997` using six alternating pairs of fresh processes per project. These are median milliseconds to first progress and through process exit. The first ever launch of the new build on Mira took 1900 ms and matched its reference. It is separate from the paired measurements.

| Project | First progress, prior | First progress, updated | Total, prior | Total, updated |
| --- | ---: | ---: | ---: | ---: |
| Watch | 120.8 | 104.8 | 258.8 | 238.9 |
| Lounge | 115.9 | 100.2 | 234.5 | 221.6 |
| Hypercar | 114.9 | 99.9 | 246.6 | 229.0 |
| Autumn Island | 111.7 | 96.7 | 193.3 | 179.3 |
| Mira | 230.1 | 183.4 | 340.2 | 292.4 |

All ten tiled Metal images matched the mini's references. All 60 tiles completed without retries or resumes. Forced Metal unavailability exited 6 without writing an image. Across the 60 paired raster images, 59 matched. One updated Mira image differed at 116 pixels with a peak channel difference of 15. A subsequent 24 ordinary launches matched.

### Mira raster controls on the mini

All controls used `e7aca6ba8309`, frame 40 and validated disposable copies. Each series interleaved fresh processes and compared decoded pixels to the same variant's first render. The two series used separate references.

| Variant | Outliers / repeats | Pixels per outlier | Peak channel difference |
| --- | ---: | --- | ---: |
| Original, series A | 2 / 24 | 5, 31 | 14 |
| Folds off | 1 / 24 | 4 | 1 |
| Anime settings removed | 0 / 24 | — | 0 |
| Original, series B | 1 / 36 | 1 | 1 |
| Contact off | 2 / 36 | 2, 4 | 4 |
| Line off | 4 / 36 | 6, 2, 26, 26 | 11 |
| Contact and line off | 0 / 36 | — | 0 |

Disabling folds changed 275 reference pixels. None overlapped the original outlier pixels examined in series A. Eleven saved outliers across the paired and control runs contained 223 changed pixel observations with unchanged alpha. Of 87 eight-connected components, 59 had at most two pixels. A six-pixel contour at (505,155)–(507,159) recurred in three frames, one with line weight zero. The controls implicate the ink path but cannot distinguish guide generation, contact shading, edge processing or later compositing. Disabling both effects changes 55,931 reference pixels and is diagnostic only.

### Ink ownership and reflection compilation on M4 Pro

The local renderer at `5f1ca6c9e` addresses two independent correctness issues. A synthetic 2× Metal guide proved that swapping only packed material order could change a red fold to blue even when blue contributed zero. The strongest sample now supplies the color, ties use spatial order and coverage still averages both contributions. A second GPU test evicts the scene cache between preparing and drawing the guide. Both passes now use the same packed material buffer. Raster and traced resume identifiers changed because both paths composite ink. Neither fix has been verified on the mini.

For the framed Mira shot, the prior renderer requested both plain and painted mirror variants. The revised renderer requested only painted. An isolated eight-trial experiment alternated both variants and painted alone in balanced order, renaming the vertex and fragment entry points each trial. Median time for function specialization and pipeline construction fell from 3128 to 1575 ms. The timing excludes Metal library creation and scene rendering. Fresh names exercise compilation without clearing system caches. A production launch may already have those pipelines cached.

The revised Release libraries passed 16 cycles of frozen packet reuse, fresh renderer creation and fresh scene evaluation on M4 Pro. The final RGBA bytes, object IDs, unlit color, world normals and lit linear diagnostic were bit-identical across all 48 iterations and to the previous build. All floating-point samples were finite. A deliberately wrong same-device RGBA hash failed the check.

The signed M4 Release CLI `6a604f8e2511` and its predecessor `e7aca6ba8309` ran in four blocks of five launches per scene, updated, previous, previous, updated. All 100 raster exports matched their verified device references. The five updated four-sample path-traced outputs matched their predecessors. A further 18 pairs of ordinary and fixed-hashing Mira launches matched the verified raster image.

| Project | Median exit, prior (ms) | Median exit, updated (ms) |
| --- | ---: | ---: |
| Watch | 131.5 | 128.8 |
| Lounge | 123.0 | 134.5 |
| Hypercar | 128.8 | 136.7 |
| Autumn Island | 107.3 | 101.2 |
| Mira | 187.9 | 183.7 |

Watch's first updated launch took 1782 ms. The process spawned in 3 ms and reached first progress at 1180 ms. Rendering took 596 ms. The first Watch launch in the second updated block completed in 126 ms. The long pre-progress interval remains unresolved.

Because Lounge and Hypercar were slower in those blocks, a second test paired each launch immediately with the other build, alternating which ran first and rotating the three projects. All 120 images matched. The table reports the median **within-pair** difference over 20 pairs, updated minus prior. A negative difference means less waiting.

| Project | Render job (ms) | Through exit (ms) | Faster render jobs |
| --- | ---: | ---: | ---: |
| Lounge | +1.0 | +1.0 | 6 / 20 |
| Hypercar | +1.0 | +2.9 | 7 / 20 |
| Mira | −3.1 | −1.9 | 17 / 20 |

The large saving in forced compilation did not translate into a similar change in routine launches. Recheck the small slowdowns on the other projects before claiming a general performance improvement.

## First preview and scene preparation

The M4 Pro comparison uses the previous application at `e6213b462` and the updated one at `ab465d9b8`. The native Debug probe opens a fresh Quick Render panel at 768 × 432 with background shader preparation, then waits for the draft and the four-sample denoised refinement. Entry starts inside the probe before AppKit setup. Image availability is polled every 5 ms and excludes monitor presentation. The probe encodes the saved draft after timing both images.

All 20 drafts matched the first baseline draft for each project. All 20 refinements matched the saved full replay references. Scene order was Watch, Lounge, Mira, Autumn and Hypercar, then the reverse. Previous and updated builds ran in opposite order on the second pass. Each cell in the first four timing columns lists the two observations in milliseconds. The last two columns show medians for seven settled changes on the updated build, including three undo and redo cycles.

| Project | Panel to draft, previous | Panel to draft, updated | Entry to draft, previous | Entry to draft, updated | Edit to draft | Edit to refined |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Watch | 509 / 476 | 808 / 403 | 1052 / 732 | 1071 / 652 | 64 | 1064 |
| Lounge | 293 / 290 | 268 / 271 | 514 / 497 | 469 / 491 | 69 | 1124 |
| Hypercar | 337 / 336 | 288 / 292 | 553 / 558 | 492 / 500 | 63 | 1518 |
| Autumn Island | 130 / 162 | 135 / 128 | 331 / 392 | 365 / 282 | 40 | 410 |
| Mira | 643 / 630 | 628 / 613 | 1471 / 1412 | 1373 / 1404 | 71 | 294 |

The first pass overlapped a Release build. Caches remained intact. The shared shader catalog was ready at panel open in 19 of 20 launches. In the 808 ms Watch launch it was first observed 439 ms after panel open. Mira took longest from entry. Package reading accounted for 276–304 ms and editor creation for 197–213 ms on the updated build. Entry includes the probe's initial document hash and setup. These measurements cannot establish shipping startup times.

All 45 native replay frames reproduced their prior state exactly in two independent decoders. All five bursts of 21 commands returned to the original image.

After compilation finished, five additional matched pairs each on Watch and Hypercar reproduced all 20 drafts and refinements. The updated build reached a draft sooner in every pair. Median within-pair savings from panel open were 53 ms on Watch and 31 ms on Hypercar. The individual savings were 439, 43, 46, 93 and 53 ms on Watch and 11, 43, 21, 109 and 31 ms on Hypercar. In the first Watch baseline the shared shaders were first observed after 411 ms. Both revisions can encounter this delay.

### Isolated measurements

* **Scene-specific Metal work.** The renderer submits independent vertex and fragment specializations before waiting. Cutout and alpha blending share a pair of functions. Screen reflections omit the unused blending state. A lit surface plus its reflection took a median 2590 ms with serial specialization and 2360 ms with asynchronous specialization. Each path ran four times in alternating order with new entry point names. Both paths included the duplicate removal. This isolates the scheduling change after library creation and excludes the shared shader catalog. Warm timings were close to 5.4 ms in a separate variant test.
* **Mirror selection.** Sorting compact candidates and avoiding small arrays per triangle reduced median CPU time from 6.04 to 2.30 ms for Watch and 4.15 to 1.66 ms for Hypercar. The optimized standalone probe used 11 repetitions on approximate reflective subsets of 46 and 27 slots respectively. The full 94 mesh and material slots matched the old results bit for bit, including tie order.
* **Hypercar geometry.** Moving the wheels still triggers a world-space overlap search on 77 parts with 106,988 placed triangles. Unchanged local crossings were reusable on 32 of 35 refined parts. Over 11 alternating track-width edits, median CPU mask preparation in an optimized standalone probe fell from 9.8 to 6.2 ms. The cache charges the original work and plane costs. A separate probe varied both budgets around the cumulative costs of each part. All 474 comparisons across 103 distinct mask outputs matched the prior implementation. Another 150 synthetic transform variants agreed.

### Release checks on M4 Pro

The updated CLI (SHA-256 prefix `acb3c1e8b997`) and previous CLI (`4ad0e7bbc30a`) produced identical decoded pixels for 70 one-sample raster exports across the five projects. The first updated Watch launch took 1506 ms to export, of which the CLI reported 64 ms for rendering. A further five paired launches per project yielded the following medians in milliseconds. Both sides used fresh processes and the existing system caches. The renderer's timer excludes part of the process lifetime.

| Project | Launch through export, previous | Launch through export, updated | Render timer, previous | Render timer, updated |
| --- | ---: | ---: | ---: | ---: |
| Watch | 165 | 166 | 67 | 59 |
| Lounge | 158 | 155 | 52 | 63 |
| Hypercar | 231 | 143 | 67 | 54 |
| Autumn Island | 115 | 149 | 31 | 38 |
| Mira | 246 | 251 | 63 | 63 |

Watch took 144–186 ms in the five updated repeats. Mira reached 1346 ms in one updated run with 132 ms on the render timer. An older Hypercar run took 730 ms with 67 ms on the timer. The source of these delays is unresolved. Autumn's higher median also warrants a repeat under controlled load. There is no across-the-board Release speedup.

All 35 path-traced previews matched their previous Release references. All five edits rejected stale tiles and every restart reused six tiles. Camera and lighting edits also passed the Watch and Lounge MCP refusal, save and reopen checks.

### M1 mini control

The mini used its retained Release build `f86d61e6…` for ten fresh CLI launches in opposite orders. Original and edited Watch and Lounge plus original Hypercar reproduced the saved images exactly. At 768 × 432, four samples, four bounces, default denoising and 256-pixel tiles, launch to first tile took 400–520 ms. The renderer's first-tile timer alone omitted 156–190 ms of that wait. This checks repeatability on the previous mini build. The new application code still needs M1 testing.

## Geometry reuse and exact replay

The M4 Pro native Quick Render panel at `bbedff33b` ran two passes in opposite orders with app shader preparation enabled. The references are the prepared runs in [Integrated panel and pose checks](#integrated-panel-and-pose-checks). Each median covers 14 settled commands. First drafts are two individual panel openings. All durations are in milliseconds. The test polls for available images every 5 ms.

| Project | First drafts | Command | Edit to draft | Edit to refined, previous | Edit to refined, current | Overlap searches in six states |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Watch | 466 / 442 | 2.6 | 66.8 | 1955.6 | 1083.8 | 1 |
| Lounge | 1741 / 1098 | 2.7 | 70.4 | 2831.5 | 1129.6 | 1 |
| Hypercar | 358 / 322 | 1.8 | 65.3 | 1765.6 | 1750.7 | 6 |
| Autumn Island | 544 / 418 | 3.0 | 40.6 | 425.6 | 449.4 | 6 |
| Mira | 7510 / 1518 | 13.9 | 73.4 | 317.4 | 327.5 | 6 |

Lighting and focal length changes can reuse the spatial overlap search. The renderer checks ordered mesh identities, submesh ranges and camera-relative transforms. Translation that changes those transforms, geometry changes and crowds still require new searches on fresh packets. After the initial load, alternating Watch and Lounge states took 2.3–4.5 ms for Watch and 4.3–8.0 ms for Lounge to prepare geometry and other scene data in the isolated probe. This excludes evaluation and drawing. Timings include uncontrolled shader cache and machine load effects. Autumn and Mira were slightly slower to refine. These runs do not establish a general speedup.

A repeated-packet check isolated variation in the wavefront rendering path. Before the correction, repeated renders produced two different Watch images, four Lounge images and seven Hypercar images. Shadow contributions for each path now accumulate in emission order. The shadow entry remains 48 bytes. Scene preparation also avoids caching partially packed geometry after a refused upload.

A disposable ten-light Lounge stress case split each window source into four quarter-power copies with 0.25-unit spacing along X. The older Debug host ran the old, current, current and old Metal sources in order. The old shader produced six images in 16 attempts. The current shader produced one in 16 and every pixel value appeared at that location in an older image. Across six warm same-packet renders per shader, medians were 868.5 and 875.5 ms respectively. This 0.8% difference is smaller than within-run variation. Larger workloads still need measurement.

All 90 native frames had identical decoded RGBA within their ten scene states across both runs. Undo and redo failures fell from 20/60 to 0/60. Each of ten 21-command bursts settled on the correct original, compared with 6/10 previously. An independent comparison found every new RGBA value at the same pixel in a prior image of that state. Hypercar combined previously observed values into a new whole image. These tests establish repeatability on this workload. They do not establish physical accuracy or agreement with Blender.

A third pass on `e6213b462` after the denoised checkpoint change brought the total to 135/135 exact captures in ten states. All 15 rapid sequences ended correctly after 315 commands. The third pass took 1152 ms to refine Watch and 1165 ms for Lounge at the median. Three repeats per mode on the original Watch, Lounge and Hypercar shots gave 27 exact hardware renders. The reused and fresh packets shared one reference per scene. The row control used its own reference.

### First draft and refinement

The first raster pass now requests the combined lighting variant before building fallback variants. A separate startup-only probe at `e6213b462` found the shared raster catalog ready before panel open on 9 of 10 runs. Across those nine, panel-to-draft time ranged from 185 to 937 ms. Mira took 883 and 937 ms after spending another 1035 and 1053 ms before panel open. A Debug control delayed shared shaders 1.5 s. The first readiness observation was 1.56 s after benchmark entry. All 11 refined frames matched the native references. Shared catalog readiness excludes specialized pipelines and scene setup. The 7.51 s Mira outlier above remains unexplained.

An isolated timing copy of the draft worker reproduced the real worker's decoded draft for every project. In one fresh Mira process evaluation used 206.4 ms, backend setup 1.2 ms and the render call 1592.2 ms. The same request with the same worker then spent 2.5, 0.0 and 53.9 ms respectively. The render call includes scene-specific shader work, uploads, drawing and encoding. It is the next place to isolate startup costs.

### Recovery and independent controls

The render revision changed for sequence and EXR recovery. The denoised tile suffix also advanced to `-film-v3` because the small calibration render can use wavefront tracing. This prevents a restart from combining tiles calibrated under different accumulation orders. Direct Metal and temporal checkpoint rejection tests cover older filtered tiles.

The M4 Pro Release CLI at `e6213b462` (SHA-256 prefix `4ad0e7bbc30a`) decoded identically to the earlier Release results for all 35 PNGs. All five revisions rejected stale tiles, and each restart used six tiles. Timings below are launch to exit for the edited 768 × 432 preview with four samples, four bounces and default denoising. The first three launches use no checkpoints. Each takes place after an original render. The Lounge spread remains substantial.

| Project | Three launches (ms) | Median (ms) | Cached restart (ms) |
| --- | ---: | ---: | ---: |
| Watch | 386 / 494 / 339 | 386 | 139 |
| Lounge | 6956 / 1088 / 374 | 1088 | 130 |
| Hypercar | 403 / 534 / 329 | 403 | 138 |
| Autumn Island | 400 / 376 / 352 | 376 | 110 |
| Mira | 996 / 307 / 291 | 307 | 265 |

The M1 mini stayed on retained Release `f86d61e6…`. Three original → edited → original cycles per project gave 18/18 exact Watch and Lounge references. First tiles took 262–298 ms and 322–329 ms respectively. Edited previews finished in median times of 1424 and 1807 ms. Both invalid edit values were refused and all 136 original package file hashes survived. This exercises a different revision on the mini.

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

The native [independent replay check](../Scripts/Parity/workflow_replay.py) failed exact decoded RGBA comparison on 18 of 60 undo/redo frames. Hypercar differed by up to three pixels and Lounge by up to two, each with a maximum one-level channel change. The worst Watch result differed on 32 of 331,776 pixels with a maximum 12-level change. The later [geometry reuse and exact replay](#geometry-reuse-and-exact-replay) checks address these failures. All native undo/redo scene hashes and reopened copies matched. The test records any differing images before returning a failure.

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

After the native `shots` and `panel` runs above, these focused checks use the testable Debug products. The geometry check alternates original and saved scenes six times. The transport check keeps the packet fixed, then reevaluates it, and optionally tests the row renderer against its own reference. The probe verifies Metal ray tracing and availability of wavefront pipelines. It does not identify the dispatch for each sample.

```sh
debug="$PWD/.build/DerivedData/Build/Products/Debug"
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macos15.0 \
  -module-cache-path "$out/debug-modules" -I "$debug" -I Sources/PolyGeometry/include -L "$debug" \
  -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Parity/workflow_geometry.swift -o "$out/geometry"
"$out/geometry" "$out/shots" "$out/panel" "$out/framed/Source.macpoly"
python3 -B Scripts/Parity/workflow_replay.py "$out/shots"
python3 -B Scripts/Parity/workflow_replay_analysis.py "$out/shots" "$out/panel" > "$out/exact.json"
REPEATS=3 ROW_CONTROL=1 bash Scripts/Parity/workflow_transport_replay.sh "$out/transport"
MACPOLY_BENCH_PREPARE=1 MACPOLY_BENCH_STARTUP=1 bash Scripts/Parity/workflow_preview.sh "$out/startup"
```

Pass additional replay directories with distinct names to compare across runs. Startup-only mode saves `draft.png`, `open.png` and `startup.json` without running edits. Times in the capture are seconds. `packageRead` and `editorInit` separate package loading from editor construction within the interval before panel open. The first raster observation is zero when already ready at panel open. Otherwise it records elapsed seconds from panel open to the first positive observation. A missing value means readiness was never observed by the first draft. Use `MACPOLY_SLOW_SHADERS=1.5` only for the Debug delay control.

To measure all five projects in one folder, include the two built-in project names alongside the three package pairs. Use fresh output directories on each build. Run the same projects once in reverse order as well. Keep the original probe and updated probe on the same capture format.

```sh
MACPOLY_BENCH_PREPARE=1 MACPOLY_BENCH_STARTUP=1 bash Scripts/Parity/workflow_preview.sh "$out/updated" \
  CinematicWatchMacro MidCenturyLounge \
  Mira "$out/framed/Source.macpoly" "$out/framed/Edited.macpoly" \
  Autumn docs/milestones/P06-AutumnIsland.macpoly "$out/forest/Growth.macpoly" \
  Hypercar Examples/HypercarStudioReveal.macpoly "$out/car/Wide.macpoly"
python3 -B Scripts/Parity/workflow_startup.py --reference "$out/verified-panel" \
  "$out/previous" "$out/updated" "$out/previous-reverse" "$out/updated-reverse" > "$out/paired.json"
```

Use a previously verified full replay folder with all five projects and `replay.json` for the reference. The analyzer compares all drafts to the first baseline draft for each project and each refinement to its saved replay anchor. Supply pairs in baseline then candidate order even when the candidate ran first. For the two built-in projects alone, add `--scene CinematicWatchMacro --scene MidCenturyLounge`. The report gives milliseconds and retains outliers.

An RGBA mismatch writes a per-launch `mismatch.json` and the benchmark finishes the other scheduled scenes. It then writes `mismatches.json`, exits with failure and withholds `launch.json`. Changed shots and invalid receipts still stop immediately.

For Release launch timing, first capture a reference set with a known-good CLI. The scene directories under pass `1` should contain `open.png` and `result.json` from a verified render with the same camera, document, clip, frame, size and sample count. Use a previously reviewed set as the initial reference. Keep the same framed Mira package in every pass. The tool never blesses a new baseline automatically.

```sh
python3 -B Scripts/Parity/workflow_launch_tests.py
python3 -B Scripts/Parity/workflow_startup_tests.py
python3 -B Scripts/Parity/workflow_launch.py "$cli" "$out/launch" \
  --mira "$out/framed/Source.macpoly" --reference "$reference" --repeats 5
```

`$reference` contains Watch, Lounge, Mira, Autumn and Hypercar subdirectories. Inspect `launch.json` for the build hash, raw observations and medians. Compare the first progress time with the job and whole-process timers. The first and last progress lines are pipe observations. Output encoding, receipt emission and process teardown may overlap these observations.

The native capture also records `frameSelection` and `verificationHash` in seconds. Compare captures with the same timing fields. For Mira use a verified raster reference on the **same device**, and a new output directory. This test alternates normal fresh processes and a diagnostic process that fixes Swift hashing. It retains mismatches, tracks their inclusive pixel bounds and returns failure if either series differs.

```sh
python3 -B Scripts/Parity/workflow_mira_repeat.py "$cli" "$out/framed/Source.macpoly" \
  "$reference/Mira" "$out/mira-repeat" --pairs 12
```

To separate scene evaluation from renderer reuse, run the [Mira plane comparison](../Scripts/Parity/workflow_mira_planes.swift) with the same Release libraries. Use the same-device RGBA hash from a verified launch. Each cycle renders three times. The tool retains the baseline planes and every differing plane, and exits unsuccessfully on a wrong reference, nonfinite sample or byte mismatch.

```sh
xcrun swiftc -parse-as-library -swift-version 6 -O -target arm64-apple-macos15.0 \
  -module-cache-path "$out/modules" -I "$p" -I Sources/PolyGeometry/include -L "$p" \
  -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
  Scripts/Parity/workflow_mira_planes.swift -o "$out/planes"
rgba=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["anchors"]["Mira"]["rgba"])' "$out/launch/launch.json")
"$out/planes" "$out/framed/Source.macpoly" "$out/planes-run" "$rgba" 16
```

For the derivative control use a fresh output folder and the same verified reference. The optional mode creates two local diagnostic shader bundles from the linked renderer, then requires that Metal loaded each bundle's source. It displays interpolated world normals in the first series and the drawn shader's normal width in the second. Each render uses a fresh renderer with the same scene packet and catalog for its series. The count is renders per series, including the first reference. Output is raw 768 × 432 RGBA8. Every differing frame is retained with its zero-based index and any mismatch fails the command. Compare each series with its own first image. The diagnostic colors are intentionally different from the finished image.

```sh
"$out/planes" "$out/framed/Source.macpoly" "$out/shading-run" "$rgba" 200 --shading
```

Run the isolated triangle control on the same unperturbed orthographic Mira fixture. It writes `stock` and `triangle` as raw 768 × 432 RGBA8 and retains differing repeats. The command fails on reference drift even if every repeat agrees.

```sh
"$out/planes" "$out/framed/Source.macpoly" "$out/triangle-run" "$rgba" 200 --triangle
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
