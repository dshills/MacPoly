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
- Linux RTX rendering remains blocked. Metal and CPU results do not establish CUDA or OptiX compatibility.

## NVIDIA preflight

On the Ubuntu 24.04.4 x86-64 test machine, the [portable probe](../Workers/Portable/README.md) found the OptiX query symbol. CUDA initialization returned error 100 (`CUDA_ERROR_NO_DEVICE`). The process exited 1 with status `BLOCKED`, `enabled=false` and `qualified=false`. PCI showed NVIDIA device `10de:2c05`, with no graphics driver bound. The running kernel was `6.17.0-23-generic`. The installed 580-open module targeted `6.17.0-22-generic`, and `modinfo nvidia` found no module for the active kernel.

An installation simulation for the matching module reported a dependency on `nvidia-kernel-common-580` version 580.142 or later. The host had 580.126.09. No driver or system packages were installed. The CUDA compiler and OptiX SDK were also unavailable.

The portable diagnostic and simulated driver cases built and ran on Linux with GCC and on macOS with CMake. Hardware qualification still requires a working driver, SDK negotiation, an actual ray launch, matching diagnostics and beauty renders, interruption and a full delivery. The probe never advertises a worker.

### Driver repair and verification

The same host now sees its GeForce RTX 5070 Ti. The repair used Ubuntu's installed `nvidia-kernel-source-580-open` 580.126.09 and the headers for the running kernel, leaving the driver packages and previous kernel intact. An unprivileged build of the packaged source produced `nvidia.ko` and `nvidia-uvm.ko`. Both module versions and vermagic were checked. After interactive sudo authentication the two compute modules were installed in `/lib/modules/6.17.0-23-generic/updates/macpoly-nvidia-580`, checked again by SHA-256, indexed with depmod and loaded with modprobe. No reboot was required.

Both modules resolved to that directory with `modinfo -n`. `nvidia-smi` reported 580.126.09 and 16,303 MiB. The phase 5 probe returned `PREFLIGHT_ONLY`, one device with compute capability 12.0, CUDA driver API 13000, 16,609,378,304 total bytes, 16,368,009,216 free and a visible OptiX query entry point.

This is specific to the active kernel and NVIDIA package version. Before upgrading either, provision matching Ubuntu modules or DKMS for the target kernel. When switching to distribution modules for this kernel, drain workloads first, remove only the two locally built modules from the directory above and run depmod. Verify the selected module version and path before loading it. Other kernels, display modules and boot configuration were left alone.
