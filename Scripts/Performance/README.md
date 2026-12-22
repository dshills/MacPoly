# Release performance comparison

Run from the repository root on Apple silicon with a Metal device. Build the
MacPoly scheme in Release for each revision with separate derived data directories.
Keep the same compiler, architecture and settings. Use the newer checkout to run
both sides. Allow about 1 GB for the two sets of images and geometry.

```sh
Scripts/Performance/compare.sh .build/previous .build/current .build/comparison-run
```

The output directory must be new. Each input directory should contain
`Build/Products/Release` with the Swift modules and static libraries. The first
side performs a full evaluation for every camera change. The second uses the
camera-only API. Both call the same API for every other operation.

* **Orbit** measures 40 camera changes after five warmups on 4,096 linked
  cubes at 1920 × 1080. The first interval covers scene evaluation. The second
  covers the entire operation through a fence on the viewport's Metal queue.
  It excludes AppKit input dispatch, SwiftUI layout and physical display timing.
  The last packet is checked against an independent full evaluation.
* **Film** uses the bundled Hypercar Studio Reveal scene at 3840 × 2160.
  It measures rasterization with readback, opaque PNG encoding, decoding back into
  linear compositor channels, and compositor PNG output. A deterministic 33³
  test color processor exercises padded half-float and four-sample float readback.
  The combined frame and PNG measurement includes rasterization and lossless
  encoding in memory. Every operation has a warmup. See `timings.json` for
  individual samples in milliseconds.
* **Mesh** measures a proportional transform at a fixed radius using dispersed
  selections on seed-421 grids. It times display generation separately. The
  single-vertex case on one million triangles is a control. Timings exclude
  the subsequent canonical hash, verification, editor UI and persistence.

The script fails if the final orbit pixels, raster pixels, decoded PNG pixels,
edited mesh digests, or sampled display vertex and index buffers differ.
Compressed PNG bytes and file sizes may change.

For document I/O and the other standard workloads, run a second comparison.
It builds the current CLI against each set of libraries, so both sides use
the same mesh UUIDs even if the older CLI randomized them. Both library
versions must support the current CLI's APIs.

```sh
Scripts/Performance/native.sh .build/previous .build/current .build/native-run
```

This runs `benchmark --seed 421 --json` on each side. It checks the two reported
mesh digests and package payload sizes and requires passing workloads. The CLI
uses ImageIO for fixture textures because it sets the residual mesh size from
their compressed size. This keeps changes to the production encoder from
altering the geometry in the storage comparison. Keep other workloads quiet
during timed runs. Repeat to check variance.

## Release measurements on an Apple M4 Pro

Median wall times in milliseconds. The reference libraries came from
`2ce4669` and the optimized libraries from `4929bf1`. Results apply to these
workloads on one machine. Actual UI frame rates depend on display timing and
other work on the main thread.

| Workload | Before | After | Speedup |
| --- | ---: | ---: | ---: |
| Proportional edit, 12,000 selected, 250k triangles | 685.30 | 12.93 | 53.0× |
| Proportional edit, 4,096 selected, 50k triangles | 44.04 | 2.30 | 19.1× |
| Display mesh generation, 1M triangles | 38.24 | 11.51 | 3.3× |
| Linked scene orbit through GPU completion | 44.34 | 8.32 | 5.3× |
| 4K raster + PNG in memory | 234.88 | 36.42 | 6.4× |
| 4K PNG encoding alone | 190.08 | 8.89 | 21.4× |
| 4K color-managed raster | 257.94 | 49.31 | 5.2× |
| 4K color-managed raster, four samples per pixel | 281.05 | 87.91 | 3.2× |
| 4K composite to PNG | 235.31 | 38.72 | 6.1× |
| 100 MiB package decode after replacement | 412.72 | 90.21 | 4.6× |
| 100 MiB package decode, 50 repeated reads | 406.02 | 90.49 | 4.5× |

Both storage payloads contained 104,859,058 bytes. No decoded meshes remained
alive after those reads. The storage clocks end at snapshot creation, before
viewport setup. The final orbit frame, raw image buffers, decoded PNG samples,
edited mesh hashes and sampled display buffers matched across builds. The
Hypercar image grew from 3,452,949 to 3,905,210 bytes (+13.1%) because the
parallel encoder favors speed over compression.

Plain rasterization at 4K was essentially flat (28.20 to 28.36 ms), as was
transforming one vertex on the million-triangle mesh (4.95 to 5.05 ms).
The short 1080p solid test on a single 250k-triangle grid was slower in the
paired run (3.37 to 4.35 ms). A follow-up repeated that same 20-view loop
11 times per process, in reference, optimized, optimized, reference order.
After the first loop, both builds sustained about 3.2 ms per frame. Short
runs varied most at startup. The linked-scene orbit gain depends on reusing
an unchanged scene across camera moves.
