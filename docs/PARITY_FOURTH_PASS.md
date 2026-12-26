# Blender comparison, fourth pass

These are scoped workflow checks against Blender 5.3.0 (02f0899d78e3).

## 1. Independent rotation curves

In Blender, key the individual Euler axes of an object on different frames. Convert the file to MacPoly to edit sampled quaternion keys. The [motion check](PARITY_BLEND.md) uses a moving pivot under a rotated parent. The first axis has a shorter keyed span, the second uses a different set of Bézier keys, and the third is linear. Each source curve is sampled on its own clock.

Run `python3 Scripts/Parity/blend_motion.py --products <products> --output <motion.json>`. All six orders previously stopped at the alignment check. All six now reopen, with a maximum position error of 3.95 µm or less over 4,632 world matrices. The measurement samples four objects every eighth of a frame from 1 to 25. This is a fidelity check. Quaternion and axis-angle components still require aligned keys.

## 2. Checker Deselect

Use **Edit → Mesh Selection → Checker Deselect** on a connected region. Skip and Keep count steps from the active element. Offset shifts the pattern. The [comparison](PARITY_CHECKER.md) matched all nine Blender selections. The prior shortest-path workaround matched none. The 128² grid query took 0.715 ms for 8,192 selected faces versus 1.105 ms for the prior 129-face path and 2.299 ms for Blender’s 8,192-face operator. This compares different operations and excludes display.

## 3. Place, rotate and scale on points

The **Twisting Blades** preset on Instance on Points uses XYZ rotation in degrees and a separate scale factor for each axis. The [point transform probe](PARITY_GEOMETRY_SOCKETS.md#compare-point-transforms) took 0.454 ms previously, 0.343 ms with a single node and 0.397 ms in Blender. All 1,024 matrices per evaluation matched the expected transforms within 0.0002. These are median graph evaluation times without drawing. For nested geometry the fields apply to the whole incoming prototype.

## 4. Wave spacing and Ripple Enamel

Use **Ready Materials → Ripple Enamel** or set a Wave node’s Spacing to Blender. At zero distortion the [24-case material check](MATERIAL_NODES.md#match-waves-from-blender) found mean absolute error of 77.49 out of 255 with native spacing and 0 with Blender spacing. The comparison uses the centers of 393,216 8-bit grayscale texels, covering bands and rings on four axes with three wave profiles. Existing spacing remains the default. Distortion still uses MacPoly noise. Blender spacing requires the baked map for Metal.

## 5. Animated camera zoom

The [zoom check](PARITY_BLEND.md#animated-zoom) compares 772 samples from four cameras over 25 frames. It includes a moving parent, an animated camera object, shared data, horizontal, vertical and automatic fit, and step, linear and weighted Bézier keys. The previous import held frame 1, with a peak error of 117.33333 mm. The new import stayed within 0.000022 mm of the original Blender projection, Blender reading the exported project within 0.000035 mm, and MacPoly reopening it within 0.000027 mm. These values measure focal length on an equivalent 36 mm horizontal sensor. This check measures framing fidelity.
