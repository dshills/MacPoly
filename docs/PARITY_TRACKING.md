# Tracking a plate

The tracking workspace uses local movies or stills opened explicitly by the artist. It records the filename, a content digest, the rational presentation rate, survey, marker samples and mask keys in the native document. It leaves the original media untouched. Reconnect the original file after opening the document. Reconnection checks its digest and dimensions. Frame numbers start at zero and map directly to presentation times at the chosen rate.

## Marker workflow

1. Open the plate, set its rate and load the reference frame. Click to place the center of a distinctive patch. Drag a marker to refine a sample. Patch radius and search extent are in pixels. The tracker compares against the original template throughout the range, predicts motion from earlier samples and rejects ambiguous or low-contrast matches.
2. Choose the range and run **Track Range**. Inspect missing markers. Short occlusions can be reacquired. For longer gaps, place a fresh marker sample and track from that reference. Re-tracking replaces detected observations in the chosen range.
3. For camera motion, enter surveyed world coordinates in meters for at least six visible landmarks. Spread them across the plate at varied depths. Check **Hold out** on additional validation points. The solver excludes these from both calibration and the pose fit. Import and export survey data as `.tracking.json` to edit larger sets.
4. Set the focal length in pixels, principal point and radial coefficients. **Use Scene Camera** adopts the active top-level perspective camera as the initial pose. **Fit Lens at Reference** requires surveyed points and an accurate known pose. For a moving prop, use local mesh coordinates, applied scale and a fixed camera.
5. **Solve Motion** reports inlier RMS and held-out landmark errors. Inspect bad tracks before **Apply Motion**. This adds a camera and motion clip or keys the active mesh. It also sets the render dimensions, active clip and tracking resource in one undoable edit. **Save Tracks** stores only the draft.

## Compositing and drawing

The plate has square pixels and an upper-left origin. Pixel centers are at half-integers. The camera looks along local negative Z with Y up. For normalized image point `q`, the distorted image is `principal + focal × q × (1 + k1 × r² + k2 × r⁴)`. Focal length is converted to a 36 mm horizontal sensor. The native scene camera renders in centered, rectified coordinates. Composite against the **Rectified** plate, or use `TrackingFilm.distortRender` to match a rendered film to the original plate.

**Stabilized** samples the current plate in reference coordinates. The fit uses enabled, visible, non-held-out markers. One drives translation, two similarity, three affine and four or more a planar homography. Choose points on a common physical plane. **Draw Key** creates a polygon on the plate. With tracking enabled the reference polygon follows its source markers. Later keys interpolate the corresponding vertices, feather and opacity in reference space. **Matte** exposes coverage as premultiplied RGBA and a linear mask pass. Export the selected view as EXR or PNG. **Draw Overlay** supplies the original plate, matte and projection in that coordinate system.

The rigid pose solver needs surveyed correspondences and a reasonable initial pose. It does not reconstruct unknown scene geometry. The fixed patch tracker assumes limited change in scale, appearance and rotation per shot. Large viewpoint changes may need a new reference. The camera model handles two radial coefficients and a common focal length. Rolling shutter, tangential distortion and automatic lens zoom fitting remain outside this model.

## Reproducible check

After building the Debug targets, run from the repository root.

```sh
products=.build/DerivedData/Build/Products/Debug
mkdir -p .build/parity
xcrun swiftc -O -module-cache-path .build/parity/swift-cache -target arm64-apple-macos15.0 -I "$products" -L "$products" \
  -I Sources/PolyGeometry/include -lPolyCore -lPolyGeometry -lPolyEvaluation -lc++ \
  Scripts/Parity/tracking.swift -o .build/parity/tracking
.build/parity/tracking
```

The probe independently projects 20 landmarks through a moving camera, synthesizes 240 varying-exposure plates and withholds four landmarks. It checks all 960 held-out projections against the analytic plate coordinates. One fitting marker disappears for four frames. The check requires its rejection and recovery, median error at most 0.5 px and 95th-percentile error at most 1.5 px. The synthetic plate tests numerical correctness under controlled motion. It does not establish reliability on arbitrary footage. Run TrackingSolverTests, TrackingFilmTests and TrackingStorageTests for scene evaluation, degenerate surveys, occlusion, mask animation, lens resampling, storage and undo.

## Check for motion without a survey

`Scripts/Parity/unsurveyed_tracking.py` and its Swift probe check `TrackingSolver.solveUnsurveyed(_:frames:)`, the camera solve for a fixed, calibrated lens and markers without positions. The solver is developed separately. This section describes the check and its limits. It is not evidence that the native solver passes.

Five seeds each give six matched shots of 48 frames: clean, noise with gaps, handheld with gross outliers, pure rotation, a baseline of 0.5% and a single plane. The first three must solve. The last three must be refused with a `TrackingError` and no partial poses. Noise, gaps and outliers are the same in the handheld, rotation, low-baseline and planar shots, so only the geometry explains a refusal.

- **Blind input.** The scored solve gets a project without its 16 held-out tracks, under a neutral file name. Truth and held-out answers stay in the Python process and are never written for the probe. Further solves with the held-out tracks present, corrupted or cut short, with disabled tracks and with samples of zero confidence must give exactly the same poses and points.
- **Gauge.** The first pose is `initialCamera` and the last camera is one unit away from it. There is no alignment over all frames. A moved and turned initial camera must carry the same motion along.
- **Held-out errors.** The first and last frame place each held-out point halfway between its two rays. Only the 46 frames between them are scored, 736 errors per shot. The solver's `heldOutErrors` must equal these, be empty at both ends and leave out tracks without both end samples, counted in `unscoredHeldOutTracks`.
- **Limits.** Median at most 0.5 px and 95th percentile at most 1.2 px, or 0.00001 px for the clean shot. Camera centers within 1% RMS of the baseline, rotations within 0.2° and points within 5% of their range at the 95th percentile. At least 36 points, 20 inliers per frame, 60% epipolar support of the common tracks and 1.5° median parallax. Fit RMS below 1 px in each frame.
- **Apply.** `command` with the original draft must give one undoable edit with exact ticks, keys equal to the poses and no invented survey positions.

The scripts need NumPy 2.3, which Blender 5.3 brings along. A digest stops the check if the generated data differs from the calibrated fixtures. First check the harness itself, which needs no build:

```sh
python=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
"$python" -IB Scripts/Parity/unsurveyed_tracking.py selftest --verbose
```

This passes perfect answers and must catch 35 wrong ones, such as errors counted at the end frames, points fitted to every frame, a camera on a straight line and motion made up for a pure rotation. After building the Debug targets with the solver, run the native check. The work folder must be new.

```sh
products=.build/DerivedData/Build/Products/Debug
mkdir -p .build/parity
xcrun swiftc -O -module-cache-path .build/parity/swift-cache -target arm64-apple-macos15.0 -I "$products" -L "$products" \
  -I Sources/PolyGeometry/include -lPolyCore -lPolyGeometry -lPolyEvaluation -lc++ \
  Scripts/Parity/unsurveyed_tracking.swift -o .build/parity/unsurveyed_tracking
"$python" -IB Scripts/Parity/unsurveyed_tracking.py run --probe .build/parity/unsurveyed_tracking --work .build/parity/unsurveyed-1
```

`report.json` in the work folder keeps the verdict, measurements, faults and digests of the probe and its answers. Only `NATIVE PASS` counts. A probe built with `-D PARITY_STANDIN` tests the harness and never reports a pass.

These are synthetic correspondences of a static scene. They say nothing about marker detection, real footage, zoom, rolling shutter, moving subjects or true scale.
