# Blender comparison, third pass

The comparison build of Blender is 5.3.0 (02f0899d78e3). These checks measure individual workflows. A reference match on a fixture does not establish application-wide parity.

## 1. Relative array spacing

In the Array modifier, set all three fixed offsets to zero, enable **Relative spacing**, and set X to 1.2. Each step now leaves a gap equal to 20% of the width of the input, even when the mesh or an earlier modifier changes. Fixed and relative offsets add together. The automation and MCP option is `relativeOffset` with three factors. Supplying that option makes the default fixed step zero. Saving a relative array requires `relative-arrays.v1`.

Run `MACPOLY_DERIVED_DATA=.build/DerivedData bash Scripts/Parity/relative_array.sh <new-directory> Debug`. This imports a row, negative spacing, stairs with a fixed rise and a two-axis grid, then exports them and measures evaluated local-space geometry in Blender both at original size and after enlarging the base meshes by 50%. Before, all five relative modifiers were dropped and 4 of the 35 blocks remained. After, all 35 remained and all 560 positions matched the Blender originals to five decimal places over the two sizes. Blender may report a library-file warning for a scene-only export. Native tests separately evaluate negative spacing and stacked bounds.

## 2. Mix local and object space per copy

Use **Alternate Local Space** in the field editor to change which axes each copy follows. Translate, Rotate and Scale Instances all read the new Boolean field. In the [1,024-cube check](PARITY_GEOMETRY_SOCKETS.md#compare-mixed-translations) two complementary masks took 0.743 ms, one field took 0.547 ms and Blender took 0.523 ms. These are median graph evaluations excluding drawing. Water Lily uses 100 shared petals.

## 3. Spin a profile into connected geometry

Select an open chain in Edit mode and use **Mesh → Spin Profile…**. The [vase probe](PARITY_SPIN_PROFILE.md#blender-comparison) now matches Blender's topology counts on three sweeps within 0.50 µm of each reference vertex. For 360°, the previous strip-copy command took 11.865 ms and left 2,400 boundary edges. Connected Spin took 0.508 ms with 96 boundary edges. Blender BMesh took 7.464 ms with 96. These commands do different work. The new result is a separate mesh and retains neither the source modifiers nor its custom layer data.

## 4. Gaussian Blur on CPU and Metal

In the compositor, select **Light and Blur → Gaussian Blur**. Set each axis from 0 to 128 pixels. The [HDR comparison](PARITY_COMPOSITOR.md#gaussian-blur) measures mean absolute error in linear RGBA against Blender. At 16 pixels it fell from 0.0363272 with the existing box filter to 0.0000000695 with the new filter. The largest absolute channel error across three sizes was 0.00000143. Canvas size stays fixed. The optional contact sheet now accommodates the source and all nine current looks.

## 5. Editable animation loops

Run `python3 Scripts/Parity/blend_motion.py --products <products> --output <report.json>`. For the [object NLA workflow](PARITY_BLEND.md), the reader expands seamless whole cycles on one untrimmed Replace strip with Hold, including reverse playback. The forward test has two cycles at half duration. The reverse test has three at quarter duration with a hold after frame 19. The baseline refused both. Both native packages now reopen with editable keys. The peak position errors against Blender were 3.50 µm forward and 3.07 µm reversed, measuring four objects at 193 times per file. The largest absolute matrix entry difference across all 1,544 samples was 0.00000313.

The complete motion probe checks 20 comparisons and seven expected refusals. Partial cycles, unmatched endpoint values and unsupported mixing still require baking in Blender. This measures fidelity on the sampled frame range. No successful pre-change import time exists for the two new cases.
