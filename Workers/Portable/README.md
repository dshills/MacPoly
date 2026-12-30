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
