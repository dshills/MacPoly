# Dim daylight in MidCenturyLounge

This check uses the shipped 73-object interior. It isolates the sun and the window softbox in two successive edits, keeping both indoor lamps on. It measures the actual delivered image after each save.

Run from the repository root with a built CLI, Metal and FFmpeg. Use a fresh output directory.

```sh
python3 -B Scripts/Parity/challenge_lounge.py \
  .build/DerivedData/Build/Products/Debug/macpoly .build/lounge
```

One MCP session uses `light_edit` to reduce WindowSun from 11 to 1.375, calls `scene_save` with `saveCopy`, then reduces WindowSunSoftbox from 5.5 to 0.6875. A further request combining a green tint with negative intensity must fail. The second save must still report revision 2 with no trace of the tint.

Fresh MCP processes inspect all four lights on reopen. The reader also compares the entire scene JSON against the original with only the intended intensities changed. Every other payload file must match byte for byte. Copy manifests can differ. The original package and CLI must remain unchanged. The two saved projects, MCP replies, render receipts, PNGs and `report.json` remain in the output directory.

## First local run

The Debug CLI from `ee0c3f245` ran against the example on `8196e738a` on an M4 Pro. Editing, validation and reopening took 0.93 seconds. Three separate Metal invocations rendered frame 0 at 640 × 360, four samples per pixel and four bounces, with denoising off.

| Frame | Mean luma (0–255) | Drop from previous | Pixels darker by ≥1 | Wall seconds |
| --- | ---: | ---: | ---: | ---: |
| Original daylight | 106.99 | — | — | 6.07 |
| Sun reduced | 97.82 | 8.57% | 56.84% | 1.02 |
| Softbox also reduced | 66.63 | 31.89% | 95.73% | 1.20 |

FFmpeg decodes each PNG independently. The check applies Rec. 709 weights to the encoded RGB samples. Each step must reduce mean luma by more than 1% and darken more than 5% of pixels by at least one code value. Replaying an identical frame and reversing each pair both failed these checks.

The final frame was 37.73% darker overall. All three frames show visible sampling noise. This tests the direction of the lighting response and preservation of the scene. Physical illuminance, final-quality convergence, Cycles agreement, UI and scripting remain unverified. The single-run times include startup and may include shader compilation.
