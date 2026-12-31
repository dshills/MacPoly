# Distributed rendering hardware report

[Run the pilot](DISTRIBUTED_RENDERING.md) · [Qualification plan](../specs/DISTRIBUTED_RENDERING_PLAN.md)

## What ran

The M4 Pro coordinated two Apple Silicon workers on the LAN. The mini ran macOS 27.3.1 and the M1 Pro ran 27.2.1. Both used the same Debug renderer from `6e465d3ad`. The mini used the optional TLS adapter for system Python. These tests used temporary pairing, verified certificates and isolated scratch folders. Both workers were stopped after the run. The coordinator used the phase 3 batch code in a command-line harness. The integrated CLI then reopened the completed generation and reused all 48 frames.

The test used [ProofScene](../Scripts/Distributed/ProofScene.swift), 24 fps, 640 × 360, 64 samples, four bounces and two 24-frame shots. Hold is static. Slide moves the subject and switches cameras. The source hash was `2ed0614e47621b10845b87a896528b7740e23d22dccd1810596630783ee83d56`. The first run assigned Hold to the mini and Slide to the Pro. The repeat swapped them.

| Check | Observation |
| --- | --- |
| Small chart on each M1 | 168 asset bytes per cold replay, zero on warm replay. 98,304 film bytes per return. Both M1s agreed exactly. |
| 640 × 360 still | M1 films were byte-identical. Relative linear RGB RMS against the M4 Pro was 0.00796%, with zero maximum alpha error. |
| Concurrent delivery | 48 frame receipts, two 24-frame ProRes 422 movies, 53,008 asset bytes uploaded, 176,947,200 raw film bytes returned. Counts exclude protocol and manifest overhead. |
| End-to-end observation | 97.62 seconds including preparation and movies, about 0.49 frames/s for this run. No matched speedup experiment. |
| Interrupted coordinator | Four accepted films survived. The new epoch retried two interrupted attempts and completed the other 42 frames. |
| Reversed assignment | All 48 raw films matched their counterparts byte for byte. The hold contained one distinct image, the moving shot 24. All 50 delivered artifacts in each run matched their receipt digests. |
| 3840 × 2160 on M1 Pro | Four samples. 132,710,400 bytes returned. Preparation 0.89 s, render and polling 14.76 s, return 14.82 s. EXR dimensions verified. |

The 4K transfer took roughly as long as tracing this low-sample image. Larger sample counts increase work without changing film size. Use independent shots first. Measure full delivery on the actual network before expecting acceleration.

## Other checks and open gates

- The Swift and C++ readers replayed the asymmetric fixture. The C++ CPU diagnostic on macOS and Ubuntu 24.04 produced SHA-256 `ebf60b0041f135f509e7edb2fcff6b794286750060e4767a3ed0842320525fd5`. This is an unlit interchange test.
- Local Metal replay and direct controls included textured, opaque, transparent and uneven 17-sample work. Queue tests cover stale results, duplicate submissions, cancellation, profile restrictions, recovery and simulated worker loss.
- A separate M4 Pro loopback test uses a real SwiftUI panel with a supplied file choice, the native service, MCP over stdio and generated Python. It compares four PNGs per delivery, exercises owner review and rejects unavailable backends, changed reviews and unauthorized requests. The native service and automation clients pause, cancel, resume and retry the same job. The test uses a pre-paired device for the panel. Full editor navigation, the system file chooser and the complete owner-administration matrix remain open.
- The M1 run establishes functional offload with the Debug pilot. Controlled Release trials, thermal and power logs, complete same-device direct reference and region gates, interactive editor latency, a physical disconnect and same-shot failover are outstanding. Do not qualify alternating devices within one shot from these samples. No Windows, cloud, tile or sample distribution is enabled.
- The Linux follow-up below uses these same M1 references.

## Initial NVIDIA preflight before repair

On the Ubuntu 24.04.4 x86-64 test machine, the [portable probe](../Workers/Portable/README.md) found the OptiX query symbol. CUDA initialization returned error 100 (`CUDA_ERROR_NO_DEVICE`). The process exited 1 with status `BLOCKED`, `enabled=false` and `qualified=false`. PCI showed NVIDIA device `10de:2c05`, with no graphics driver bound. The running kernel was `6.17.0-23-generic`. The installed 580-open module targeted `6.17.0-22-generic`, and `modinfo nvidia` found no module for the active kernel.

An installation simulation for the matching module reported a dependency on `nvidia-kernel-common-580` version 580.142 or later. The host had 580.126.09. No driver or system packages were installed. The CUDA compiler and OptiX SDK were also unavailable.

The portable diagnostic and simulated driver cases built and ran on Linux with GCC and on macOS with CMake. At that point hardware qualification still required a working driver, SDK negotiation, an actual ray launch, matching diagnostics and beauty renders, interruption and a full delivery. The probe never advertises a worker.

### Driver repair and verification

The same host now sees its GeForce RTX 5070 Ti. The repair used Ubuntu's installed `nvidia-kernel-source-580-open` 580.126.09 and the headers for the running kernel, leaving the driver packages and previous kernel intact. An unprivileged build of the packaged source produced `nvidia.ko` and `nvidia-uvm.ko`. Both module versions and vermagic were checked. After interactive sudo authentication the two compute modules were installed in `/lib/modules/6.17.0-23-generic/updates/macpoly-nvidia-580`, checked again by SHA-256, indexed with depmod and loaded with modprobe. No reboot was required.

Both modules resolved to that directory with `modinfo -n`. `nvidia-smi` reported 580.126.09 and 16,303 MiB. The phase 5 probe returned `PREFLIGHT_ONLY`, one device with compute capability 12.0, CUDA driver API 13000, 16,609,378,304 total bytes, 16,368,009,216 free and a visible OptiX query entry point.

This is specific to the active kernel and NVIDIA package version. Before upgrading either, provision matching Ubuntu modules or DKMS for the target kernel. When switching to distribution modules for this kernel, drain workloads first, remove only the two locally built modules from the directory above and run depmod. Verify the selected module version and path before loading it. Other kernels, display modules and boot configuration were left alone.

## Initial Linux RTX pilot after repair

The Linux x86-64 Release build used GCC 13.3.0, CUDA Toolkit 12.8.1 (nvcc 12.8.93), OptiX 8.1.0 headers at `50021ea0af6d41609a97777ceebbdf1e1d34efe7`, CMake 3.31.6 and the repaired 580.126.09 driver. The renderer from `4d2959f1` had SHA-256 `2220602c0b98599bcdca4afd78d2df24cc7b9cf94dfb08fb459cad8ceb2661fa`. It ran on one GeForce RTX 5070 Ti. The Debug M4 Pro coordinator used a pinned TLS 1.3 connection. All timing observations are single runs.

| Case | Result |
| --- | --- |
| Startup and chart | Real OptiX launch. Relative RGB RMS 0.11754% against the common M1 film. Maximum alpha delta 2.98 × 10⁻⁸. Both lit rectangles passed. |
| Geometry | All 5,426 interior and background probes matched IDs and hit flags. Maximum barycentric, normal and albedo errors were 3.04 × 10⁻⁷, 5.96 × 10⁻⁸ and 5.08 × 10⁻⁷. The one-pixel edge exclusion affected only these diagnostic probes. |
| LAN delivery | Same source hash, 48 matching scene digests, 26,504 uploaded asset bytes and 176,947,200 returned film bytes. Both ProRes 422 movies decoded to 24 frames at 24 fps. The run took 38.27 s with finishing, excluding the initial check. |
| Cross-device sequence | 96 films and 100 finished artifacts checked against receipts. No byte-identical frames across backends. Worst relative RGB RMS 0.03167% for frame 26 and 0.15935% across 2,880 blocks. Alpha exact. Peak absolute channel difference 0.05313 in red at (224, 220) on frame 26. |
| Motion | All 47 decoded PNG transitions passed. Worst residual RMS 0.000480 at the 35 → 36 cut, below 1/255. No same-shot device alternation tested. |
| 3840 × 2160, four samples | **Failed** against M1 Pro. Camera-relative transforms reduced frame RMS from 0.08886% to 0.07045%. Five of 2,040 regions still exceeded 1%, worst 1.3651%. Peak red error 0.3115 at (922, 316). Alpha exact. See the revision 2 results below. |
| 3840 × 2160, 64 samples | Passed against M4 Pro at 0.02096% frame RMS, 0.24422% worst region, exact alpha. The RTX transfer returned 132,710,400 bytes. Preparation took 0.19 s, render and polling 1.04 s and return 2.77 s. |
| Interruption | Stopped the test listener during live GPU replay of frame 2. The coordinator exhausted retries with no publication. Two original receipts survived unchanged. Explicit resume completed the other eight frames. All ten films matched uninterrupted RTX output byte for byte. |
| Capacity | A 1 MiB explicit buffer budget allowed startup and refused a 640 × 360 frame before allocation. One attempt, no publication. After restoring capacity the same paired worker completed attempt 2 in epoch 2. Driver OOM was not forced. |
| Three entry points | SwiftUI panel with fixed test file choice, native service, MCP stdio and generated Python produced matching PNGs within each of RTX-only, mixed M4 Metal plus RTX, and Metal-only runs. Two shots of two frames each. Tests check backend and worker assignments, stale review and wrong profile refusal, permission boundaries, retry, pause, cancel, resume and source preservation. |

### Where the low-sample proof diverged

We repeated the four-sample UHD still at each bounce limit on M4 Pro and the RTX. All 2,040 regions passed with direct lighting only. The first failures appeared at bounce two, when indirect paths enter the image. The table gives relative linear RGB RMS. Alpha matched throughout.

| Bounce limit | Frame | Worst 64 × 64 region | Failed regions |
| --- | --- | --- | --- |
| 1 | 0.02027% | 0.42290% | 0 |
| 2 | 0.06850% | 1.54489% | 6 |
| 3 | 0.06886% | 1.37944% | 5 |
| 4 | 0.06869% | 1.36506% | 4 |

With the original M1 Pro control, three of the five failed regions peaked on dark blue chart texels, one on the wall and one on the track. The largest single-pixel error at (922, 316) landed on a red chart texel. On the M4 Pro comparison, the same red-channel difference of 0.3115 appeared at bounce two and persisted through bounce four. Comparing the M1 Pro and M4 Pro at four samples and four bounces also failed two regions (worst 1.08686%). This localizes the onset without identifying a single root cause. The 64-sample RTX standalone and LAN films were byte-identical. Peak explicit device allocations were 133,282,280 bytes for that still, excluding driver and pipeline overhead.

## RTX revision 2

The corrected [CUDA tracer](DISTRIBUTED_SHADING.md) from `4d939e6f2` used the same RTX 5070 Ti and driver. The Linux executable SHA-256 was `7d1bb5c285b8e9671e3d59083b985f13f454bb6d7d8fa736405a764d0916567a`. Coordinator and worker changes in `2eb915048` pin tracer revision 2 for delivery. The cross-device limits remain 0.5% frame RMS and 1% regional RMS with the existing near-black and alpha checks.

### Matched UHD films

All rows use the same 3840 × 2160 still, four bounces, unprocessed linear Float32 RGBA and 2,040 regions, including partial edge regions. Alpha matched exactly. These results test the stated sample counts and fixture only.

| Metal reference | Samples | Frame RGB RMS | Worst regional RGB RMS | Failed regions | Peak absolute channel difference |
| --- | ---: | ---: | ---: | ---: | ---: |
| M1 Pro | 4 | 0.04776% | 0.87354% | 0 | 0.26076 |
| M4 Pro | 4 | 0.04288% | 0.64667% | 0 | 0.23670 |
| M1 Pro | 64 | 0.01175% | 0.21600% | 0 | 0.01946 |
| M4 Pro | 64 | 0.01155% | 0.21617% | 0 | 0.04219 |

The M1 Pro rendered the 64-sample reference in 63.828 s. The coordinator received the original 132,710,400-byte film over pinned mutual TLS and verified SHA-256 `aabddd3f5534604c36ab9d685b46aa30be81bc3179dd6814e9ad8d7a4c76466b`. The UHD scene digest matched the revision 2 LAN receipt.

Against that M1 Pro reference, the original RTX build also passed at 64 samples with 0.02100% frame RMS and 0.24411% worst regional RMS. Revision 2 reduced frame RMS by 44.0%. The worst region began at (3072, 896) on both builds. The revision 2 peak was in red at (2924, 630). Comparing M4 Pro with M1 Pro at 64 samples gave 0.00677% frame RMS and 0.12270% worst regional RMS. All three comparisons passed every region with exact alpha.

Both LAN films matched their respective direct RTX replays byte for byte. Each returned 132,710,400 bytes.

| Samples | Prepare | Render and poll | Return | Film SHA-256 |
| ---: | ---: | ---: | ---: | --- |
| 4 | 0.26 s | 0.47 s | 3.20 s | `e0d7bb1d5ecb519bc75992b79855928d91657ca9c823f4899800c1a87b6f6b91` |
| 64 | 0.27 s | 1.27 s | 2.63 s | `4aedbb2c5c5b0332a5d1179fef878197df602955500b9a9fb0bc47c4901cfa0e` |

The SwiftUI panel, native service, MCP stdio and generated Python script published identical PNGs for two shots of two frames each at four samples and UHD. The service, MCP and script rejected three samples before delivery. The run also checked permission and stale review refusals, pause, cancellation, resume, receipts, revocation and unchanged source packages. The panel used a fixed test file choice.

At four samples, the 12-bit linear texture grid removed three dark-blue failures against the M1 Pro. Matching camera arithmetic and accounting for competing opaque primitives inside the Float32 rounding footprint cleared the remaining regions. The two Metal controls themselves exceeded the regional threshold in two regions at four samples. Single pixels still differ, especially near edges. The new GPU tests cover the full sRGB ramp, interpolation, a shared edge and unambiguous surfaces.

### Cost and motion before optimization

On the RTX host, each executable ran once to warm up, then four measured times per input in alternating order with the CUDA driver initialized. Each build repeated its own film hash. Median standalone wall time including process startup and film write increased from 0.321 to 0.345 s at four samples and from 0.844 to 1.157 s at 64 samples. The extra primary-ray queries cost more at high sample counts. These measurements exclude network transfer, coordinator resolve and movie encoding.

The repeated 640 × 360 sequence matched all 48 M1 scene digests. The checker verified 96 films and 100 published files. Frame 26 had the largest frame and regional RMS (0.02005% and 0.10343% across 2,880 regions). Alpha matched exactly. All 47 transitions passed with worst residual RMS 0.0002012 at 35 → 36. Both RTX ProRes movies decoded to 24 frames at 24 fps.

### Optimized revision 2

The RTX 5070 Ti on driver 580.126.09 ran the original renderer, the qualified revision 2 renderer and the optimized revision 2 build from `e678e6421` (Linux executable SHA-256 `a3bc4a308f3f89acab16ae036613e0a52888c14c576f928af004b17f6bd83fb2`). The [benchmark](../Workers/Portable/benchmark.py) held the CUDA driver open, warmed each program once, then used each of the six possible program orders once. Times are median wall seconds for a new process, including startup, tracing, validation, film write and receipt generation. They exclude the network and coordinator.

| UHD case | Original | Revision 2 | Optimized | Time saved vs revision 2 |
| --- | ---: | ---: | ---: | ---: |
| 64 samples, 52 triangles | 0.839 | 1.126 | 0.703 | 37.5% |
| 4 samples, 52 triangles | 0.324 | 0.343 | 0.279 | 18.7% |
| 64 samples, 268 triangles, all probes | 0.843 | 1.131 | 0.847 | 25.2% |

At 64 samples the optimized build took 16.2% less time than the original on the standard still. The visibility test covered 29,588 of 32,400 tiles. The last case added 18 off-camera cube instances to exceed the mask work limit. Its median was within 0.5% of the original. That case tests the fallback and does not predict performance on complex production scenes.

All timed films matched the qualified revision 2 hashes for their respective scenes, including the fallback. The original renderer served only as a timing control. The optimized renderer also matched all 48 saved animation films and the chart's beauty, albedo, normal and ID films byte for byte. A separate diagnostic build retraced the skipped corners on both stills and all 48 frames, checking for a miss or a different nearest primitive. None disagreed.

Both optimized UHD films returned over pinned mutual TLS with the same hashes as the corresponding revision 2 films above. Single-run render and polling times were 0.896 s at 64 samples and 0.417 s at four. The raw film returns took 6.168 s and 3.941 s respectively. Transfer remains the dominant cost on this LAN.

### Lossless film return over the LAN

The [transfer benchmark](../Scripts/Distributed/benchmark-transfer.py) compared the two download paths on the same ready film from each worker. The M4 Pro timed one host at a time over pinned mutual TLS. Each trial warmed both paths once, then alternated which went first over four measured pairs. Timings include the coordinator's reconstruction, SHA-256, write and sync to temporary storage. Independent byte comparisons, upload and rendering were outside the timer.

| Worker | UHD samples | Pairs | Original median | Stream median | Time saved |
| --- | ---: | ---: | ---: | ---: | ---: |
| M1 Pro | 4 | 8 | 12.890 s | 2.630 s | 79.6% |
| M1 mini | 4 | 4 | 4.766 s | 2.501 s | 47.5% |
| RTX 5070 Ti | 4 | 4 | 2.778 s | 1.086 s | 60.9% |
| RTX 5070 Ti | 64 | 4 | 2.754 s | 1.150 s | 58.3% |

The M1 Pro row pools both trials. Two streamed returns took over 16 seconds in the first trial. The other six took 2.44–2.69 seconds. The mini used Wi-Fi while its RC2 sanitizer run continued. The timings describe these LAN sessions. Throughput can vary substantially.

Each 3840 × 2160 film had exactly opaque alpha. One response carried 99,532,800 payload bytes in place of 32 requests for 132,710,400 bytes, saving 25% before HTTP and TLS overhead. All 50 downloads including warmups matched their renderer's saved film hash. Both M1s matched each other. No rendering code or acceptance thresholds changed.

| Samples | Scene SHA-256 | Metal film SHA-256 | CUDA/OptiX film SHA-256 |
| ---: | --- | --- | --- |
| 4 | `86608bb8a91207473aff9d45a3f8692b8840933af455de13f87374f1abf5eb98` | `ea8fa84b130461e37d1069180f99aa468491f25aeaabbd98b0acdcc7749f4e97` | `e0d7bb1d5ecb519bc75992b79855928d91657ca9c823f4899800c1a87b6f6b91` |
| 64 | `1cea46c7b45b45eb25ddb7d8d97d182195e809daf41f9280f7109e92b3093779` | saved M1 Pro reference above | `4aedbb2c5c5b0332a5d1179fef878197df602955500b9a9fb0bc47c4901cfa0e` |

An additional RTX test started a fresh coordinator helper and rerendered at 64 samples for each transfer to T9. It alternated the original helper from `4e3a0718a` and the built helper from `87ed7491e` against the same updated worker. After one warmup each, four measured pairs with cached scene assets took **4.116 s → 2.155 s** median wall time (47.6% saved). This includes launch, preparation, tracing, polling, download, disk sync and release. It excludes final image processing and publication. All ten films matched the saved RTX output byte for byte. A separate cold submission with 26,504 asset bytes took 2.881 s for the return alone.

Against the saved M1 Pro film, the streamed 64-sample RTX frame had 0.01175% frame RMS and 0.21600% worst regional RMS. All 2,040 regions passed with exact alpha. The isolated SwiftUI panel, native service, MCP and generated Python published matching PNGs for four small frames from the RTX worker. The service and automation runs checked stale reviews, unsupported requests, cancellation and resume.

### Reproduction and limits

Run the [hardware tests](../Workers/Portable/README.md) and [studio checks](DISTRIBUTED_RENDERING.md). Compare sealed proof directories with `python3 Scripts/Distributed/check-sequence.py "$M1" "$RTX" --report metrics.json`. Use `python3 Scripts/Distributed/compare.py reference.rgba candidate.rgba 3840 2160 --gate cross` for a matched UHD pair. For beauty, invoke `macpoly-portable distributed replay SCENE OUTPUT.rgba`. The two-argument form produces an albedo diagnostic. At 8,294,400 pixels or more, dispatch requires at least four samples for revision 2 and 64 for legacy workers.

The pilot supports the documented surface-1 subset with a worker pinned per shot. Startup checks a small chart and does not certify an arbitrary GPU, scene or future driver. A real power loss, device removal, driver reset and full-device OOM remain untested. Separate Apple and Linux builds, timing conditions and coordinator revisions preclude a controlled acceleration claim.

## Local and three-worker delivery

**On this animated chart, the M4 Pro finished sooner locally in all ten pairs.** The equal shot assignment kept the slowest worker on the critical path. For short jobs like this one, use local Metal for the fastest finish. Offloading can still free the workstation's GPU. These measurements do not cover interactive performance or an RTX-only delivery.

| Resolution | Samples | Frames | Pairs | Local | Pool incl. check | Pool run only | Pool / local |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 640 × 360 | 16 | 36 | 4 | 3.25 s | 27.29 s | 26.49 s | 8.39× |
| 1920 × 1080 | 16 | 12 | 2 | 6.80 s | 54.57 s | 53.91 s | 8.03× |
| 640 × 360 | 64 | 36 | 4 | 8.41 s | 55.64 s | 54.88 s | 6.62× |

Times are median wall seconds for a fresh CLI delivery to T9. Each local run used `deliver`. Each remote run used `distributed check` followed by `distributed run` on the same coordinator. Pool totals include both calls. Timing covers process startup, scene preparation, network traffic where applicable, rendering, saving every PNG, encoding three ProRes 422 movies at 24 fps, receipts and final publication. It excludes building, provisioning, pairing, copying the fixture before each run and independent checks afterward. The 50 ms sampling interval can add up to about 0.05 s to the pool timer.

The [benchmark and verification commands](DISTRIBUTED_RENDERING.md#compare-local-delivery-with-three-workers) alternate which mode goes first. A six-frame pilot exercised both modes before timing. All measured trials were retained. The first local 64-sample run took 17.64 s, the other three 7.42–8.78 s. Local Metal can stop quiet pixels after 16 samples. Distributed replay processes the entire budget in blocks of at most 16. The 64-sample row compares the same requested settings. The 16-sample rows hold sample work equal. The coordinator's CPU regression suite was active during timing. No regression GPU suite ran concurrently. These are Debug measurements on this LAN.

The source was the existing synthetic ProofScene with semantic hash `2ed0614e47621b10845b87a896528b7740e23d22dccd1810596630783ee83d56`. Splitting the camera cut made three equal-length shots. The mini rendered Hold, the M1 Pro rendered Slide and the RTX 5070 Ti rendered Side. The M4 Pro coordinated the pool without contributing a local render worker. All Macs used the same Debug executable (SHA-256 `84a2c25522a711279e7c0a876edb3e54bbe81d9300d3d8983183d60ac74e4289`). RTX used optimized revision 2 (`a3bc4a30` above) on driver 580.126.09. The pinned TLS worker adapter matched `87ed7491e`.

Every pooled run had at least 142 observations with three outstanding leases. Each lease matched its assigned worker, scene, transport receipt and film SHA-256. No frame was reused or retried. For the four frames per worker at 1080p, median total render and polling time per worker was 34.88 s on the mini, 22.18 s on the Pro and 1.80 s on RTX. Median film return times were 2.42 s, 3.11 s and 1.68 s respectively. These concurrent worker times cannot be added as wall time. The next useful experiment is assigning more work to the faster device while keeping shots intact.

### Recovered GPU hangs

Three local command buffers timed out. The timed local 640 × 360, 64-sample delivery reported `RENDER_GRAPHICS_RESET` just before Side 45 finished. Its 17.64 s includes the retry. Retaining all four local timings gives the 8.41 s median above. The other three runs had an 8.04 s median. The recovered run's PNGs matched those three runs byte for byte.

Two further resets occurred **outside the timers** during linear validation. Correlating 84 consecutive export/replay process pairs with the macOS GPU reports and render logs identifies Slide 24 at 1920 × 1080 (16 samples) and Side 43 at 640 × 360 (64 samples). Both replays retried and passed the numerical gates. These events establish a stability problem even though the output checks passed. The benchmark alone cannot identify the underlying driver or renderer fault.

### Output checks

Each mode published 312 PNGs and 30 movies across ten runs. The checker verified both source inventories, every published digest and receipt, all 312 returned films and all movie timings. Within each mode, per-frame PNG hashes repeated exactly across trials. Between modes the images differed slightly. RMS values below are on the decoded 0–255 scale. Motion measures the change in the local-versus-pool difference between adjacent frames, including cuts.

| Case | PNG RMS | ProRes RMS | Worst PNG motion RMS | Worst ProRes motion RMS |
| --- | ---: | ---: | ---: | ---: |
| 360p, 16 samples | 0.030 | 0.279 | 0.059 | 0.648 |
| 1080p, 16 samples | 0.035 | 0.276 | 0.057 | 0.650 |
| 360p, 64 samples | 0.096 | 0.250 | 0.145 | 0.494 |

All 302 transitions passed the 1-code RMS motion gate in each format. Individual differences reached 38 codes on the 16-sample Slide frame 27. Its worst linear region had 0.278% relative RGB RMS.

A separate local fixed-budget Metal replay checked each of the 84 scene and frame combinations once. The checker matched all repeated film hashes and scene digests to these comparisons. All 10,440 regions passed with exact alpha. Worst frame and regional relative linear RGB RMS were 0.03473% and 0.37675% against 0.5% and 1% limits. These raw comparisons isolate cross-device rendering before display processing. The decoded comparisons above use the actual local delivery, including local adaptive sampling.

### After GPU recovery changes

The M4 Pro repeated the ten pairs with the Release CLI from `14f17e2cb` (SHA-256 `42944135bb91088d3d28c94f162dd81d676d4603ece9d1e6de8de6830c8a1854`). This kept the changed Metal code on the coordinator. Both M1 Macs still used the original Debug CLI, and RTX used the same optimized CUDA/OptiX worker. The patched coordinator handled both local rendering and pooled delivery. The same CPU regression run was now in Exchange. The build type and CPU workload changed, so these timings do not isolate the cost of the [GPU command limits](GPU_HANG_NOTES.md).

| Resolution | Samples | Frames | Pairs | Local | Pool incl. check | Pool run only | Pool / local |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 640 × 360 | 16 | 36 | 4 | 4.96 s | 26.87 s | 26.22 s | 5.41× |
| 1920 × 1080 | 16 | 12 | 2 | 12.48 s | 44.31 s | 43.64 s | 3.55× |
| 640 × 360 | 64 | 36 | 4 | 14.71 s | 50.73 s | 49.96 s | 3.45× |

Local delivery won every pair. For the 64-sample job, the mini spent a median 41.59 s rendering and polling for its 12 frames and 1.84 s returning them. The corresponding times were 25.88 s and 3.05 s for the M1 Pro, 3.68 s and 1.04 s for RTX. The worker timings overlap. An equal share of the frames left the much faster RTX device idle while the two Metal workers finished. The results favor local delivery for this fixture. A performance-oriented scheduling experiment should vary the assigned workload before pursuing another wire format.

The ten new pairs again produced 312 frames and 30 movies per mode. Every pooled linear film and every PNG in each mode matched its corresponding pre-fix hash. All decoded motion checks passed. The 84 independent local replays matched the earlier local film hashes and passed the 10,440 regional comparisons. There were no recovered resets in the ten local delivery summaries or the 84 replay reports. A search of the coordinator's macpoly and kernel logs from 07:21:43 through 07:32:09 CST on December 31 found no matching GPU hang or restart entries. This run did not reproduce the intermittent failure.
