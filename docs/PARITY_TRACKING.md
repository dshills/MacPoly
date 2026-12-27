# Tracking a plate

In the Render workspace, choose **Track or Steady a Video…** and open a local movie or still. MacPoly records the filename, a content digest, the rational presentation rate, survey, marker samples and mask keys in the native document. It leaves the original media untouched. Reconnect the original file after opening the document. Reconnection checks its digest and dimensions. Frame numbers start at zero and map directly to presentation times at the chosen rate.

## Marker workflow

1. Open the plate, set its rate and load the reference frame. Click to place the center of a distinctive patch. Drag a marker to refine a sample. Patch radius and search extent are in pixels. The tracker compares against the original template throughout the range, predicts motion from earlier samples and rejects ambiguous or low-contrast matches.
2. Choose the range and run **Track Range**. Inspect missing markers. Short occlusions can be reacquired. For longer gaps, place a fresh marker sample and track from that reference. Re-tracking replaces detected observations in the chosen range.
3. In **Calibration and motion**, choose a **Solve** mode. **Surveyed Camera** is the default. Enter world positions in meters for at least six visible landmarks per frame. Spread them across the plate at varied depths. For **Active Mesh**, enter positions in local mesh coordinates and use a fixed camera. Select an unlocked top-level mesh with applied scale and no constraints. For a camera shot without measured positions, choose **Unsurveyed Camera** as described below.
4. Enter focal length in pixels, principal point and radial coefficients. **Use Scene Camera** copies the pose and focal length of the active top-level perspective camera. **Fit Lens at Reference** is available only for **Surveyed Camera** and requires surveyed points and an accurate reference pose. Reserve additional markers with **Hold out** to check accuracy. They stay out of calibration and motion fitting. Use **File** → **Import Survey…** or **Export Survey…** for `.tracking.json` files, including tracks without positions.
5. Choose **Solve Motion** and inspect the errors. **Stop** cancels the operation. **Save Tracks** stores the draft alone. **Apply Motion** adds a camera or keys the active mesh, creates a motion clip at the plate rate and updates the render settings and tracking data in one undoable edit. Changes to the solve mode, range, draft, target or document invalidate the result. Solve again after a change.

## When the document’s tracks change

The workspace keeps your draft separate from the document until you save or apply. If another edit replaces or removes the document’s tracking data, for example through **Match Video**, a warning appears. **Solve Motion**, **Save Tracks** and **Apply Motion** stay unavailable while the draft is out of date.

Choose **Export Draft…** to keep a separate copy of local edits. **Reload Tracks…** asks before replacing the draft. **Keep Draft** cancels the reload. **Discard Draft and Reload** takes the latest document tracks, or starts an empty draft if they were removed. It clears the current solution and disconnects the plate. Check the range and reconnect the matching plate before working with images again.

An unrelated document edit invalidates the motion result but leaves your draft available. You can save the draft or solve again without reloading.

## Unsurveyed Camera

Use a short shot of a static scene with a known, fixed lens. The camera must change position enough to see landmarks shift against one another. A pan from a tripod or a view of a single flat wall cannot establish reliable depth.

1. Set **Range** to 2–120 frames inclusive. For a 48-frame shot starting at zero, enter 0 and 47. Keep at least 16 fitting markers visible in **both** endpoint frames. Spread them across the image and include near and distant features. Each frame needs at least 12 reliable reconstructed markers. The range can contain up to 256 active tracks and 30,000 samples, including validation tracks.
2. Leave fitting markers’ 3D positions empty. If a marker already has a position, disable it or switch to **Surveyed Camera** to use that survey. Choosing the mode never erases positions. Set aside extra **Hold out** tracks with samples at both ends and in between.
3. Press **Solve Motion**. The first frame uses the draft’s initial pose. Choose **Use Scene Camera** before solving to start at the scene camera instead. The distance from the first camera position to the last is **one arbitrary scene unit**. The shot alone cannot establish physical scale. Estimated points help fit the camera and stay out of the saved survey.
4. Review the fit below the plate. Endpoint agreement and median parallax describe how well the two end views constrain depth. Check the minimum number of inliers across frames and the highest frame RMS in pixels. Skipped tracks could not supply a usable 3D point. Rejected samples fell outside the three-pixel pose threshold on reconstructed tracks.
5. The **Held-out check** uses each validation track’s two endpoints to place its point, then scores only interior samples. The median and p95 are pixel errors. A high p95 is a reason to check for drifting markers or an inaccurate lens. An unscored track lacks usable endpoint geometry or an interior measurement. **No score** means there is no independent error measurement. With only two frames there is no interior frame to check.
6. Choose **Review Markers** to check individual observations. Select a row, then choose **Show frame** for the suggested observation or **All samples** for another observed frame. The list number is the marker’s position in the draft. Markers with identical names remain separate. **Done** closes the list without navigating.
7. If the result looks sound, check the box accepting the fit and scale, then choose **Apply Motion**. A failed or stopped solve leaves no partial motion to apply. For insufficient parallax, choose endpoints farther apart in space. For a weak frame, repair the missing or drifting samples there. The workspace never switches solve modes automatically.

### Inspect a marker

- **Used in fit** shows reconstructed markers with samples more than three pixels from the returned projection or an endpoint warning. The list normally opens the largest miss. A suggested endpoint takes priority because an incorrect endpoint can still fit the reconstructed point. **All samples** marks the frames over three pixels.
- **Skipped** means the marker supplied no reconstructed point. A missing endpoint alone does not establish a tracking error.
- **Held out** lists validation observations separately, starting with the first available interior sample. Missing endpoints or a lack of interior samples prevent scoring. Even a complete track can have weak endpoint geometry. The held-out scores above the list are aggregate measurements and cannot identify an individual marker.

A suggested endpoint needs at least six interior observations, a majority agreeing with the interior estimate and only one endpoint outside three pixels. The estimate uses the solved camera path, which the marker itself may have influenced. Check both ends when they disagree. If support or parallax is weak, inspect the observations before deciding what to change.

Navigation selects the marker and shows the original **Plate** at its zero-based frame. Only positive-confidence observations within the solved range are available. If the plate is offline, inspect the sample coordinates under **Markers**, then choose **Reconnect…**. A connected jump verifies the file and dimensions before changing the displayed image. **Stop** cancels the load.

Inspection leaves the tracks, camera motion and acceptance checkbox unchanged. It never disables a marker or reruns the solve. Correcting a sample or changing the solve inputs clears the review and acceptance. Solve again to see updated results.

## Compositing and drawing

The plate has square pixels and an upper-left origin. Pixel centers are at half-integers. The camera looks along local negative Z with Y up. For normalized image point `q`, the distorted image is `principal + focal × q × (1 + k1 × r² + k2 × r⁴)`. Focal length is converted to a 36 mm horizontal sensor. The native scene camera renders in centered, rectified coordinates. Composite against the **Rectified** plate, or use `TrackingFilm.distortRender` to match a rendered film to the original plate.

**Stabilized** samples the current plate in reference coordinates. The fit uses enabled, visible, non-held-out markers. One drives translation, two similarity, three affine and four or more a planar homography. Choose points on a common physical plane. **Draw Key** creates a polygon on the plate. With tracking enabled the reference polygon follows its source markers. Later keys interpolate the corresponding vertices, feather and opacity in reference space. **Matte** exposes coverage as premultiplied RGBA and a linear mask pass. Export the selected view as EXR or PNG.

**Draw Overlay** keeps the plate frame, matte, lens and camera pose from the moment you open it. A document edit can invalidate the workspace solve while the drawing is open. World-space clicks and strokes in that drawing still use the captured pose. Close the drawing, solve again and reopen the overlay to use a new pose.

Surveyed camera and mesh solves need measured correspondences and a reasonable initial pose. Unsurveyed camera motion uses the endpoint views to reconstruct fitting landmarks. The fixed patch tracker assumes limited change in scale, appearance and rotation per shot. Large viewpoint changes may need a new reference. The camera model handles two radial coefficients and a common focal length. Rolling shutter, tangential distortion and automatic lens zoom fitting remain outside this model.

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

For a headless workspace check, run `Scripts/Parity/tracking_workspace_tests.sh "$products"` against matching Debug products. It extracts the workspace handlers and uses synthetic observations and disposable PNGs. It checks marker and frame selection, changed media, cancellation, stale inputs, explicit acceptance and document history. Verify keyboard navigation, VoiceOver and layout in the app separately.

## Check for motion without a survey

`Scripts/Parity/unsurveyed_tracking.py` and its Swift probe check `TrackingSolver.solveUnsurveyed(_:frames:)`, the camera solve for a fixed, calibrated lens and markers without positions. This check exercises the solver and its undoable command independently of the workspace controls.

Each of five seeds gives six matched 48-frame shots covering clean input, noise with gaps, handheld motion with gross outliers, pure rotation, a baseline of 0.5% and a single plane. The first three must solve. The last three must be refused with a `TrackingError` and no partial poses. Noise, gaps and outliers are the same in the handheld, rotation, low-baseline and planar shots, so only the geometry explains a refusal.

- **Blind input.** The scored solve gets a project without its 16 held-out tracks, under a neutral file name. Truth and held-out answers stay in the Python process and are never written for the probe. Further solves with the held-out tracks present, corrupted or cut short, with disabled tracks and with samples of zero confidence must give exactly the same poses and points.
- **Gauge.** The first pose is `initialCamera` and the last camera is one unit away from it. There is no alignment over all frames. A moved and turned initial camera must carry the same motion along.
- **Held-out errors.** The first and last frame place each held-out point halfway between its two rays. Only the 46 frames between them are scored, 736 errors per shot. The solver's `heldOutErrors` must equal these, be empty at both ends and leave out tracks without both end samples, counted in `unscoredHeldOutTracks`.
- **Limits.** Median at most 0.5 px and 95th percentile at most 1.2 px, or 0.00001 px for the clean shot. Camera centers within 1% RMS of the baseline, rotations within 0.2° and points within 5% of their range at the 95th percentile. At least 36 points, 20 inliers per frame, 60% epipolar support of the common tracks and 1.5° median parallax. Fit RMS below 1 px in each frame.
- **Apply.** `command` with the original draft must give one undoable edit with exact ticks, keys equal to the poses and no invented survey positions.

The scripts need NumPy 2.3, which Blender 5.3 brings along. A digest stops the check if the generated data differs from the calibrated fixtures. First check the harness itself, which needs no build.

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
"$python" -IB Scripts/Parity/unsurveyed_tracking.py run --jobs 2 --probe .build/parity/unsurveyed_tracking --work .build/parity/unsurveyed-1
```

`report.json` in the work folder keeps the verdict, measurements, faults and digests of the probe and its answers. Only `NATIVE PASS` counts. A probe built with `-D PARITY_STANDIN` tests the harness and never reports a pass.

These are synthetic correspondences of a static scene. They say nothing about marker detection, real footage, zoom, rolling shutter, moving subjects or true scale.
