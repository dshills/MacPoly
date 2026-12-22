# MacPoly studio workflow results

Measured on an Apple M4 Pro with 64 GiB and a single 60 Hz 5120 × 1440 external display. Release baseline `abf6cb5` and candidate `4bb501a` ran the same workloads. See the [measurement commands](../Scripts/Performance/README.md#studio-workflow-comparisons) and [calibrated transport comparison](PARITY_GGX.md). These are local measurements. The physical M1 and Retina checks remain open.

## Delivery and painting

| Measurement | Before | After |
| --- | ---: | ---: |
| Entries left by an interrupted bundle | 2 | 0 |
| Complete delivery median | 202.79 ms | 201.39 ms |
| First 4K paint update | 148.72 ms | 42.59 ms |
| Warm 4K paint median | 113.97 ms | 7.96 ms |
| Median warm upload | 67,108,864 bytes | 36,480 bytes |

Package time was similar on the quiet repeat. During development a separate run measured 237 versus 268 ms. The important change is that a cancellation before OBJ leaves no partial delivery. The new workflow verifies the staged files and publishes a single directory. It checks cancellation between conversion stages.

Painting took 14.3× less time per warm update in the quiet run. Preview pixels and committed PNG bytes matched. Cancelling restored the previous frame. Path-traced views temporarily switch to raster while dragging. Live updates for mixed-resolution texture arrays use nearest-neighbor sampling. Stroke completion still encodes the final image.

## Rendering and Blender

At 256 samples per pixel, Solstice relative RMS against the frozen 32,768-sample reference fell from 5.00% to 3.85% on CPU and 4.21% to 3.83% on Metal. The extra work increased elapsed time. The higher-sample diagnostics below used the same scene and reference with denoising disabled.

| Engine | Samples | Time | Frame | Cap | Glass | Shadow | Display SSIM |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| CPU | 1,024 | 263.15 s | 2.99% | 3.93% | 6.32% | 2.19% | 0.9905 |
| Metal | 1,024 | 39.60 s | 3.07% | 4.02% | 6.30% | 2.29% | 0.9897 |
| Metal | 4,096 | 113.30 s | 2.90% | 3.14% | 5.69% | 2.24% | 0.9927 |

No tested setting met all the quality thresholds. Glass remained above 5%. The 256-sample settings also missed the 3% whole-frame target.

Blender 5.3.0 rejected no geometry in the revised fixture. The baseline MacPoly reader rejected fractional weights. In a separate binary-crease control it imported two of four modifiers and refused to save the stack. The new round trip preserved six weights, four ordered modifiers, 156 evaluated vertex positions at five decimals, 144 faces and two sets of UV pins. Use Limit Surface was off. Blender's limit surface can differ. The baseline texture fixture lost its packed image and replaced roughness 0.243 and metallic 0.72 with 0.4 and 0. The [optional bridge](PARITY_BLEND.md#materials-and-packed-images) retained the exact PNG bytes and both values within 0.000001. An external-only image remained unresolved.

## Responsiveness

| Quiet workload | Before | After |
| --- | ---: | ---: |
| Five fresh processes, median to usable empty viewport | 668.60 ms | 518.81 ms |
| 480 playback frames, p95 through readback | 19.16 ms | 18.23 ms |
| Playback peak | 350.5 MiB | 302.1 MiB |
| 240 interactive transform previews, p95 through readback | 19.47 ms | 18.91 ms |
| Transform peak | 278.3 MiB | 278.4 MiB |

All 60 sampled frame hashes matched. Measured candidate growth stayed under 0.2 MiB. The earlier run during compilation had a 7.1% slower edit p95. Small differences are sensitive to concurrent work. Process launches may use warm system caches.

On-screen measurements use CAMetalDrawable presentation timestamps. Each row takes the worst p95 across five runs of 60 measurements for each workload. Open is the median time to display a 100 MiB package. Peak covers the process. The 4K drawable ran in a 1920 × 1080 point window on the 1× display.

| Drawable | Build | Solid | Material | Pick | Edit | Stack | Open | Peak |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1080p | Before | 33.33 ms | 33.33 ms | 32.78 ms | 32.77 ms | 32.74 ms | 251.2 ms | 2.20 GiB |
| 1080p | After | 33.33 ms | 33.33 ms | 32.73 ms | 32.74 ms | 32.75 ms | 258.4 ms | 2.22 GiB |
| 4K simulated 2× | Before | 16.67 ms | 33.33 ms | 32.78 ms | 32.80 ms | 32.81 ms | 265.0 ms | 2.47 GiB |
| 4K simulated 2× | After | 16.67 ms | 33.33 ms | 32.80 ms | 32.79 ms | 32.78 ms | 265.0 ms | 2.47 GiB |

The **1080p check failed** the absolute 20 ms solid-mode budget in one baseline run and two candidate runs. Three candidate runs reached 16.67 ms. Both resolutions passed the relative regression limits. The separate 4K comparison does not waive the 1080p failure.

## Verification scope

The 559 CPU-suite and 229 Metal-suite tests passed. The disposable recovery run repeated 122 storage and job checks. Exchange validation and CLI smoke passed. The automated acceptance matrix recorded 14 passes and 9 unverified rows.

Xcode failed to enable automation mode on both a normal UI run and a serial retry before any UI case executed. The separate in-process AppKit probe checked the minimum-size window, viewport focus, Tab and number-key events, the actual viewport accessibility value for each domain and a recovered copy with a new document ID. The 17 external UI cases and manual VoiceOver coverage remain unverified.
