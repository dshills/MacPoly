# CPU panoramic camera checks

The [tiled renderer](PARITY_TRANSPORT.md#tiled-rendering) uses an equirectangular
pinhole for a panorama. Both perspective and orthographic cameras start at the
optical center. The stereo eye offset rotates with longitude. Opening the
aperture leaves the panorama sharp.

```sh
macpoly render-tiles Shot.macpoly --engine cpu --panoramic --eye left \
  --width 4096 --height 2048 --checkpoint-dir .build/left --output Left.exr
```

CPU panoramas from before this correction retrace once, including tiles that
integrate motion blur. Other CPU projections and Metal retain their checkpoint
identities for this change.

## Regression fixture

`TransportPassTests/testCPUPanoramaStartsAtEyeAndIgnoresLensBlur` places the
camera at (2, 3, 4) in the center of a two-meter cube. Pixel (128, 128) of a
512 × 256 panorama looks left and hits the wall at x = 1. The old orthographic
ray with width 8 started outside the room. With eyes 20 cm apart converging
at 10 m, each hit shifts about 9 cm in opposite directions along Z. The test
reads world positions from the CPU tracer and checks ordinary projections too.

`TransportPassTests/testCPUPanoramaCheckpointsRetraceOnlyAffectedProjection`
seeds previous static and temporal checkpoint keys and checks both the first
render and a second restart. These tests exercise CPU rendering only. The
[Vector pass](PARITY_TRANSPORT.md#temporal-integration) still assumes rectilinear
projection.
