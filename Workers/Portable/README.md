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

Every result has enabled and qualified set to false. Exit 2 means incorrect usage.

The probe uses the system loader for libcuda.so.1 and libnvoptix.so.1 without
an SDK dependency. It calls cuInit, reads the driver API version, enumerates
visible devices and reports each model, compute capability and byte counts.
The memory query temporarily retains the device primary context. Free memory
is a snapshot after context initialization. The driver API version does not
identify an installed CUDA toolkit or runtime version.

The OptiX check only locates optixQueryFunctionTable. SDK ABI negotiation,
a real ray launch and hardware qualification remain pending. CTest uses a
simulated driver for success, failure and cleanup cases. Run the command
separately to inspect real hardware.

See the [CUDA driver API](https://docs.nvidia.com/cuda/cuda-driver-api/),
[device attributes](https://docs.nvidia.com/cuda/cuda-driver-api/group__CUDA__TYPES.html)
and [NVIDIA OptiX loader](https://github.com/NVIDIA/optix-dev/blob/main/include/optix_stubs.h).
