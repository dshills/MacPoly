# Product challenge · Watch focus pull

The [probe](../Scripts/Parity/challenge_watch.py) renders the tracked Watch Close-Up through MacroBokehCam. Use a built MacPoly CLI, ffmpeg on PATH and a fresh output directory.

```sh
python3 -B Scripts/Parity/challenge_watch.py .build/DerivedData/Build/Products/Debug/macpoly .build/watch-focus
```

Append `--check-only` to repeat the checks on saved PNGs and MCP records without using the GPU. Each render opens a fresh process and calls `render_frame` at frame 0. Fixed settings are 800 × 450, 32 samples, six bounces, no denoising and zero shutter. The pinhole render keeps all depths sharp. Three f/2.8 exposures shift the focus plane from the near side of the dial through its center to the far side.

## Independent check

Read the 56 mm perspective camera and the HourMarkers transform directly from the package. Project pixel centers onto the horizontal marker plane using the inverse camera projection. Keep the annulus between radii 0.73 and 0.88 around the dial center, within 0.25 m of each target depth along the camera axis. These regions come from geometry alone. The hands, raised lettering and reflections can fall outside the nominal plane.

For each region compute signed horizontal and vertical RGB differences between neighboring decoded pixels. Score each exposure by the dot product of its differences with the pinhole differences, divided by the pinhole differences’ squared norm. A pinhole compared with itself scores 1. This estimates agreement in edge direction and strength. Noise in the reference depresses the scores. Compare exposures **within each row**.

Each region must have at least 3,000 pixels, peak at its intended focus and score above 0.20 there. Near and far must beat the opposite setting by at least 10%. Central focus must beat both by at least 5% in the center. These are fixture-specific regression checks based on the first run.

## First run

M4 Pro, Debug CLI built at `ee0c3f245`, challenge checkout `8196e738a`. All four renders used hardware ray tracing and took 1.89–2.24 s each according to MCP. A single run gives no Release timing guarantee.

| Dial region | Pixels | Near 4.15 m | Center 4.90 m | Far 5.65 m |
| --- | ---: | ---: | ---: | ---: |
| Near | 9,386 | **0.603** | 0.539 | 0.475 |
| Center | 7,943 | 0.296 | **0.330** | 0.301 |
| Far | 3,989 | 0.268 | 0.330 | **0.342** |

Swapping the near and far images in disposable copies while matching the byte counts failed the focus check. Replacing the near image with the center image failed the duplicate check.

**Delivery gap.** The [scene recipe](../Scripts/examples/scenes/CinematicWatchMacro.py) sets f/2.8 with a target about 4.907 m away. Its [camera helper](../Scripts/examples/scenes/parts_product.py) keeps those settings for generation. The tracked project has neither value saved in the camera or render settings. This check supplies explicit overrides and rounds the center distance to 4.90 m. Reopening with defaults, keyframed transitions, final resolution, denoised highlights and comparison with Cycles remain open.

## Save the focus and verify the receipt

Add `--saved-camera` to both the render and replay commands for a five-frame check. The probe saves a disposable copy via `camera_edit` and `scene_save` with the same f/2.8 and 4.9 m settings as the central dial test. A fresh MCP session opens the copy and calls `render_frame` with neither lens override. Its reported lens must match the camera and its decoded pixels must match the explicit override exactly. The regular path-traced frame receipt uses the evaluated camera, preserving each per-picture override independently.

On the M1 mini before the correction, a separate 640 × 360 test using the recipe's precise 4.907331250282581 m focus reproduced the override image byte for byte while reporting a pinhole and 6 m. The tracked source example remains unchanged.

## Neutral metal comparison with Cycles

This separate control uses a sharp camera, neutral metal across the scene and a black world. Keep the original `pair-Watch` directory produced by [challenge_controls.py](../Scripts/Parity/challenge_controls.py). The [surface analysis](../Scripts/Parity/challenge_watch_regions.py) reads its four existing linear EXRs, receipts and geometry. Run it with Blender’s bundled Python and NumPy. It never launches Blender or renders a frame.

```sh
python=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
"$python" -B Scripts/Parity/challenge_watch_regions.py /path/to/pair-Watch > .build/watch-regions.json
```

On the isolated M4 Pro run, each engine produced two 800 × 560 frames at 256 samples per pixel. Cycles used seeds 6041 and 6042. MacPoly used sample starts 0 and 8192. Relative RMS between the pair means was 2.838%. The estimated repeatable component was **1.116% relative RMS**, or **15.47% of the squared gap**. The MacPoly mean exceeded Cycles by 0.835%.

For each channel, subtract one quarter of the sum of the two within-engine squared differences from the squared difference of the engine means. This equals the average product of the two MacPoly-minus-Cycles differences over both pairings. The estimate assumes independent errors between runs. Correlated sampling can skew it. Two pairs cannot establish convergence. Retain negative regional estimates when summing. Each split bias below divides the mean linear RGB difference by the region’s mean across both Cycles samples.

| Visible surface | Pixels | Split 1 bias | Split 2 bias | Share of repeatable squared gap |
| --- | ---: | ---: | ---: | ---: |
| Chapter ring | 32,771 | +2.32% | +2.36% | 23.17% |
| Titanium bezel | 99,546 | +0.59% | +0.57% | 19.98% |
| Studio backdrop | 155,875 | +0.43% | +0.45% | 19.43% |
| Loupe | 17,896 | +2.61% | +2.53% | 10.80% |
| Winding crown | 5,636 | −1.26% | −1.62% | 2.12% |

The probe projects 119,423 triangles to pixel centers with perspective-correct depth. Median distance error against both MacPoly depth passes was below 0.000022 m. Silhouettes can mix surfaces within one pixel. Even keeping only pixels whose 5 × 5 neighborhood belongs to the chapter ring, the mean difference is +2.12%. Opposite signs on the ring and crown argue against a uniform exposure correction.

Both splits independently ranked the 32 × 32 patch starting at (576, 192) highest by absolute mean RGB difference. Coordinates start at the top left. Ranking uses only complete grid cells, excluding the bottom 16 rows. The patch contains 729 chapter ring and 246 bezel pixels. Split biases are +9.27% and +8.52%. No ideal mirror direction there intersects a facing area light rectangle. This check uses interpolated normals and ignores occlusion. Rough reflections can still reach the lights. These controls do not establish which engine is correct or measure the original materials, focus blur or denoiser.

### Direct and indirect light at 2,048 samples

Use the original [neutral Watch controls](PRODUCTION_READINESS.md) as the registration reference. Run serially on a free GPU. The second command replays the receipts, checksums and linear EXR measurements without rendering.

```sh
py=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
"$py" -B Scripts/Parity/challenge_watch_patch.py "$root/pair-Watch" .build/watch-patch
"$py" -B Scripts/Parity/challenge_watch_patch.py "$root/pair-Watch" .build/watch-patch --check-only
```

Two held-out renders per engine used the same camera and crop at 2,048 samples each. The M4 Pro run used the Release CLI at `ee0c3f245`, Blender 5.3 and the original full-frame controls. Each cropped render had to align better at (576, 192) than at all eight neighboring offsets. Registration uses depth on Metal and linear RGB on Cycles. The probe multiplies the Cycles glossy passes by glossy color and checks that both engines' direct and indirect layers reconstruct their own combined RGB.

| Linear mean, 32 × 32 | Cycles | MacPoly | Gap as % of Cycles combined |
| --- | ---: | ---: | ---: |
| Direct | 0.006221 | 0.006223 | +0.016% |
| Indirect | 0.008742 | 0.009905 | +7.769% |
| Combined | 0.014963 | 0.016128 | +7.785% |

MacPoly was brighter in both held-out comparisons (+7.55% and +8.02%). Indirect light accounts for about 99.8% of the mean difference here. This is a local finding on a neutral metal control. The [depth sweep](CHALLENGE_CAR.md#isolating-the-first-indirect-bounce) locates most of the discrepancy at the first indirect bounce. With Cycles Filter Glossy off, the ring bias at depth 7 fell from +8.26% to −0.465% on fresh seeds. The full-frame timing target still uses the default filter.
