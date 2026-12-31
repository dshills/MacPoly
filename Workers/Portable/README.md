# Portable scene diagnostic

Use CMake 3.20 or newer, a C++20 compiler with floating-point `to_chars`,
pkg-config, json-c 0.15+, OpenSSL libcrypto 1.1.1+ and Python 3 for tests.
Run from a MacPoly checkout on a little-endian macOS or Linux host.

```sh
cmake -S Workers/Portable -B .build/portable -DCMAKE_BUILD_TYPE=Release
cmake --build .build/portable
ctest --test-dir .build/portable --output-on-failure
.build/portable/macpoly-portable Fixtures/Distributed/Chart .build/portable/chart.rgba
```

The output path must be new. Each pixel is four little-endian Float32 values
in RGBA order, top row first. Standard output identifies the exact scene bytes,
film digest, frame, tick, dimensions and rate. Input errors return exit code 1.

This CPU diagnostic tests interchange independently of the Mac editor. It
applies column-major model, view and projection transforms, solves the primary
hit at each pixel center, and samples repeating bilinear textures in linear
light. RGB shows unlit base color. Lights, normals and tracing parameters are
validated but do not shade the chart. Visible geometry is opaque. Transparent
misses are zero and opaque misses use the environment. The diagnostic stops
above 500 million candidate tests. It does not qualify an integrator or GPU.

## NVIDIA preflight

Run this local diagnostic explicitly on Linux x86-64. It reads no scene and starts
no network service. Ordinary chart runs never load GPU drivers.

~~~sh
.build/portable/macpoly-portable --probe-nvidia
~~~

The command writes one JSON object. Check its top-level status and process exit code.

| Status | Exit | Meaning |
| --- | --- | --- |
| UNSUPPORTED_PLATFORM | 1 | This host is outside the Linux x86-64 target. No NVIDIA libraries were opened. |
| BLOCKED | 1 | Read cuda.error, cuda.devices[].error and optix.error for details. Check driver visibility, permissions and free GPU memory. |
| PREFLIGHT_ONLY | 0 | All visible CUDA devices returned memory readings and the OptiX query entry point was found. |

Every probe result has enabled and qualified set to false. Exit 2 means incorrect usage.

The probe uses the system loader for libcuda.so.1 and libnvoptix.so.1 without
an SDK dependency. It calls cuInit, reads the driver API version, enumerates
visible devices and reports each model, compute capability and byte counts.
The memory query temporarily retains the device primary context. Free memory
is a snapshot after context initialization. The driver API version does not
identify an installed CUDA toolkit or runtime version.

The OptiX check only locates optixQueryFunctionTable. The optional renderer below separately checks the ABI and launches real rays. CTest uses a
simulated driver for success, failure and cleanup cases. Run the command
separately to inspect real hardware.

See the [CUDA driver API](https://docs.nvidia.com/cuda/cuda-driver-api/),
[device attributes](https://docs.nvidia.com/cuda/cuda-driver-api/group__CUDA__TYPES.html)
and [NVIDIA OptiX loader](https://github.com/NVIDIA/optix-dev/blob/main/include/optix_stubs.h).

## CUDA and OptiX worker

Build on Linux x86-64 with GCC 13, CUDA Toolkit 12.8.1, OptiX headers 8.1.0
(NVIDIA optix-dev tag v8.1.0 at 50021ea0af6d41609a97777ceebbdf1e1d34efe7),
Python 3, a working driver, OpenSSL, pkg-config and json-c development headers.
The CPU build stays independent of CUDA. From the repository root run

```sh
cmake -S Workers/Portable -B .build/rtx -DCMAKE_BUILD_TYPE=Release \
  -DMACPOLY_OPTIX=ON -DCUDAToolkit_ROOT="$CUDA_ROOT" -DOPTIX_INCLUDE_DIR="$OPTIX_ROOT/include"
cmake --build .build/rtx --parallel 3
ctest --test-dir .build/rtx --output-on-failure
bin=.build/rtx/macpoly-portable
"$bin" --self-test
out=$(mktemp -d)
for mode in albedo ids normals replay; do
  name=$mode
  if [ "$mode" = replay ]; then name=chart; fi
  "$bin" distributed "$mode" Fixtures/Distributed/Chart "$out/$name.rgba"
done
python3 Scripts/Distributed/check-rtx.py "$out"
```

The executable embeds its PTX, chart, four-sample M1 film and Metal studio dome.
The build checks the fixed inputs by SHA-256. The dome comes from
[StudioDome.swift](../../Scripts/Distributed/StudioDome.swift) using the same
link flags as ProofScene. The reference is the byte-identical result from both
M1 workers for the committed chart. The self-test renders it on device zero
and compares linear RGB and alpha before the network worker can start.
Select a GPU with CUDA_VISIBLE_DEVICES. Use a separate process per device.

The commands above reserve new output paths. IDs are one-based instance and
triangle indices followed by triangle barycentrics. Normals are oriented
world-space shading normals with a hit flag. Diagnostic modes use pixel centers.
Beauty uses the absolute sampler and returns premultiplied linear Float32 RGBA.
No scene can supply executable code. The adapter supports up to sixteen standard
point lights and requires equal dimensions for all texture images.

Run `python3 Workers/Portable/test_gpu.py "$bin"` on a free GPU for the
camera-translation, sRGB lookup, shared-edge, missing-device, parent lifetime
and memory checks. The sRGB test exercises all 256 input codes and bilinear
interpolation. The edge test checks a shared boundary and unmixed interiors.
The revision 2 self-test reports `tracerRevision` alongside the profile. Pair
the matching worker adapter and binary with an updated coordinator to use
four samples at UHD. Legacy advertisements retain the 64-sample minimum. The
translation test moves the complete scene by 100 million units along each axis
and requires byte-identical output. An unavailable GPU or failed startup
comparison prevents the [network worker](../Metal/README.md) from listening.

The renderer subtracts the camera in double precision before uploading positions.
It reserves 128 MiB from driver-reported free memory after pipeline creation.
Set `MACPOLY_CUDA_BUDGET_MIB` on the worker to further restrict explicit device
allocations. The value is a positive integer. Driver, context and pipeline
overhead are outside this limit. Each replay reports peak explicit buffer
bytes on stderr and exits 75 on a capacity refusal. The worker propagates the
refusal to the coordinator. Restore capacity and explicitly resume the job.

The startup comparison is a minimal per-launch check. Use the
[qualification report](../../docs/DISTRIBUTED_PROOF.md) to distinguish the
tested hardware and settings from experimental standalone replays.

## Compare optimized and reference builds

Run on an idle GPU with an exported scene and two trusted local binaries.
Use the qualified revision 2 build as the reference. The optional original
binary is a timing control that predates the parity fixes.

```sh
python3 Workers/Portable/benchmark.py "$scene" "$reference" "$candidate" \
  --original "$original" --runs 6 > timings.json
```

The checker verifies scene, format, size, receipt and film digest after
every run. It rejects any difference between the candidate and reference,
including warm-up. Each timed run starts a new process with the driver
already initialized. The optimized build retains tracer revision 2. Pair
its new executable digest and review the assignment before dispatch.
