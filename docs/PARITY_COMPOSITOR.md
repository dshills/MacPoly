# Linear compositor

`CompositeGraph` is stored in scene JSON and in recovery checkpoints. Graph version 1 stores typed links with stable node IDs and explicit output names. Versioned ports reject duplicate connections, cycles, missing inputs and incompatible socket types before processing. The document stores source labels. The caller resolves those labels to authorized images, rendered scene passes or decoded movie frames.

## Input contract

A pixel sits at its center in a top-left canvas. Coordinates increase right and down. Input images must match the declared canvas. Linear Rec.709 color is associated with alpha unless metadata declares straight alpha. PNG inputs are converted from sRGB. OpenEXR passes retain their native values, including signed HDR and integer IDs. The processor interprets a mask as a scalar in the first component. Depth uses increasing distance from the camera and chooses the first input on ties. Motion uses pixels per frame. Alpha over places Front over Back. Translation and tracked offsets use pixels. Rotation and lens distortion respect pixel aspect.

`CompositeGraph.shot(canvas:)` binds SceneA and SceneB to ViewLayer Combined and Depth passes. Plate supplies Combined. A moving feathered matte isolates SceneA before depth comparison and a box filter. Beauty and Preview share the composited result. Named outputs can instead address distinct branches. Write EXR for linear delivery or PNG for a display transform. A graph input's frame offset is relative to the requested frame. Movie decoding expects an explicit presentation time and preserves orientation. The caller supplies the time base.

## Linear color grading

In **Color**, use **Lift, Gamma, Gain** for Blender-style control over shadows, middle tones and highlights. Start at 1 in each RGB field. Lift above 1 lightens the dark end while keeping white fixed. Increase gamma to brighten middle tones or gain to brighten the whole lifted channel. For a gentle sunrise try Lift (1.03, 1.02, 0.96), Gamma (1.07, 0.98, 1.1) and Gain (1.2, 1.07, 0.85).

For an ASC CDL grade use **Offset, Power, Slope**. Slope multiplies the channel. Offset adds to it, allowing negative values. Power above 1 darkens middle tones. For either tool adjust **Amount** or connect a mask to blend the grade with the input. Enter effective RGB values including any base component from Blender. Power and Gamma range from 0.25 to 4.

Both nodes process stored linear RGB directly and retain the input alpha. Negative values are clipped before exponentiation. To work on straight colors, surround the grade with unpremultiply and premultiply nodes. The existing Color Balance node keeps its own warmth control and response. Projects with either new node declare `color-grading.v1` and reader 1.17.0.

Run `bash Scripts/Parity/grading.sh <fresh-directory> <built-products-directory>` on Apple silicon. For a visual check set `MACPOLY_GRADE_PLATE` to the absolute path of a 3:2 PNG. Otherwise the script grades a 576 × 384 linear HDR chart including negative values and partial coverage. It compares four grades against Blender 5.3.0 CPU compositor output at full and 65% strength. Error is measured on all 3,538,944 floating-point channel values per processor. The display previews are sRGB on black.

For the baseline, Color Balance used matching shadow, middle-tone and highlight triplets. A linear Grade approximated slope and offset without a power stage. Mean absolute error fell from 0.03709249 to 5.09 × 10⁻¹⁰ on CPU and 1.24 × 10⁻⁸ on Metal. Peak Metal error was 9.54 × 10⁻⁷. This measures the four grades on that chart, excluding display transforms.

## Filter

In **Light and Blur → Filter**, start with **Sobel** to trace an outline. Use **Amount** to mix in the unfiltered image or connect a mask to limit the effect. **Prewitt** produces a lighter outline. **Kirsch** emphasizes directional changes. **Laplace** responds to small isolated details. **Soften**, **Box Sharpen**, **Diamond Sharpen** and **Shadow** affect the color and opacity together. For a larger adjustable detail radius use the existing **Sharpen** node.

The CPU and Metal kernels read a 3 × 3 neighborhood with repeated edge pixels. The first four filters combine the lengths of two responses per color channel and preserve opacity. The other four clamp negative channels after mixing and can produce opacity above 1 in linear output. Mask strength multiplies Amount. Projects using the node require `composite-filter.v1` and reader 1.17.0.

Run `bash Scripts/Parity/filter.sh <fresh-output-directory> <build-products>` on Apple silicon with Blender 5.3 and Metal. The script compares all eight filters to Blender’s CPU compositor at Factor 0.75 on a 576 × 320 linear chart with HDR lines, partial coverage, negative samples and contrasting edges. The baseline uses the previous one-pixel box blur for Soften, a radius-one Sharpen at strength 0.75 for both sharpening modes and the unchanged image where no equivalent existed. The script repeats those baseline operations with the supplied build.

Across 5,898,240 linear RGBA samples per processor, mean absolute error against Blender 5.3.0 fell from 0.301826 to zero on CPU and 8.47 × 10⁻⁹ on Metal. The largest Metal discrepancy was 1.53 × 10⁻⁵ in Kirsch. This measures fidelity for this fixture.

## Gaussian Blur

On the compositing canvas, open **Light and Blur → Gaussian Blur**. Increase **Horizontal Size** and **Vertical Size** together for softer highlights. Set one to zero to soften along the other axis only. **Amount** mixes the original back in. A connected mask limits where the filtered image appears. The separate **Blur** node retains its box filter.

Each size is a three-sigma radius from 0 through 128 pixels. CPU and Metal share normalized weights with one pass per active axis. The kernel clamps edges, keeps the original canvas and filters premultiplied linear RGBA. The optional mask applies after filtering. This corresponds to Blender's Separable Gaussian with Extend Bounds off. The filter accepts fixed radii, including fractional values. It does not support per-pixel radii or expanding the canvas. Projects using the node require `gaussian-blur.v1` and reader 1.17.0.

Run `bash Scripts/Parity/gaussian.sh <new-directory> <build-products>` on a Mac with Metal and Blender 5.3. The probe reads a 576 × 320 HDR light chart and Blender's 32-bit OpenEXR results. Each measurement compares 737,280 linear RGBA channel values against Blender 5.3.0. The original box result compares the closest previous node at the same radius with the requested Gaussian. The benchmark measures fidelity.

| MacPoly filter | CPU mean absolute error | Metal mean absolute error | Largest absolute difference |
|---|---:|---:|---:|
| Previous box, 16 × 16 | 0.0363272 | 0.0363272 | 1.840735 |
| Gaussian, 16 × 16 | 6.95e-8 | 6.95e-8 | 9.54e-7 |
| Gaussian, 12.5 × 3.25 | 4.55e-8 | 4.55e-8 | 1.43e-6 |
| Gaussian, 9 × 0 | 5.24e-8 | 5.24e-8 | 1.43e-6 |

## Denoise a render

Open **Lighting and film → Linear compositor…**. To preserve an existing graph, select a color operation and choose **Insert after this node → Denoise**. To start a new draft, choose **Graph → Denoise image** for an ordinary image or **Denoise with render passes** for a multilayer EXR. Choose a source matching the canvas dimensions.

- Set **Radius** from 1 to 8 pixels. Start at 2. Larger neighborhoods cost more and can soften fine texture.
- Set **Strength** to blend the filtered result with the input. Zero preserves the original pixels.
- Use **Guide passes** to protect material boundaries with **Albedo**, changes of surface direction with **Normal**, or both. The new readers inherit the chosen source, layer and frame offset. The default channels are `ViewLayer.Albedo.R/G/B` and `ViewLayer.Normal.X/Y/Z`. A missing or mistyped guide produces a channel error. Choose **Image only** to disconnect both guides.
- Choose **Preview** to inspect the result. The presets offer a linear **Beauty** EXR and display **Preview** PNG. **Save to scene** commits the graph as a single undoable edit. Source paths remain local to the sheet. Rebind them when reopening the scene.

For [shot delivery](PARITY_DELIVERY.md), use **Graph → Export graph…** to save the guided preset as `Filter.json` next to the job. Match the job dimensions to the graph canvas and use the following entries in the job's `shots` array.

```json
[
  { "name": "Noisy", "start": 0, "end": 0, "image": "exr", "passes": true },
  { "name": "Clean", "start": 0, "end": 0, "image": "exr", "graph": "Filter.json",
    "output": "Beauty", "inputs": { "Render": "Noisy" } }
]
```

The first shot retains the original passes. The second writes the filtered color and alpha. Editing a guide or parameter after delivery requires a new generation. Saved operations, grouped image denoisers and individual normal or albedo sockets require the `composite-denoise.v1` package feature and reader 1.12.0. Other compositor graphs keep their existing requirements.

This is a spatial joint bilateral filter. It compares straight linear colors relative to the dimmer sample, weights covered energy by color, distance, coverage and optional surface guides, and restores center alpha. It preserves signed HDR values and excludes transparent neighbors. Each frame runs independently. Fine grain can remain in a highly noisy image, and the filter has no temporal history or learned model.

**Albedo, normal and isolated highlight removal** adds a test for single bright samples before smoothing. It requires at least six neighbors with matching coverage, albedo and normal, and a peak above 2.5 times the brightest covered neighbor plus 0.08 in scene-linear units. The strength slider blends in their coverage-weighted mean. This mode can remove a real pinprick reflection or a distant star. Use **Albedo and normal** to retain these highlights. Both modes leave the source passes intact.

## Preview and compatibility

`CompositeProcessor.render` accepts a region and tile size. Neighborhood filters expand upstream support before computing the requested pixels. The processor switches to full-frame evaluation for transforms, distortion, tracked offsets, groups and legacy grades. Transparent border samples contribute zero. Clamp repeats the nearest canvas pixel. Cache entries include node parameters, ordered upstream fingerprints, source channel precision and contents, relevant frame, canvas and region. The CPU kernel is the reference. A supplied Metal kernel can delegate individual operations to the CPU.

`CompositeGraph.legacy` surrounds the old grade with explicit display encoding and decoding. `CompositeIO.legacyPNG` preserves the original premultiplied 8-bit processing and opaque delivery. Reopening a grade does not silently change its transfer function.

## Verification and limits

The Q23 CPU tests compare cropped and tiled 61 × 37 results against a single tile, change the plate and check that the foreground remains cached. They also cover temporal offsets, bit-exact matte IDs, fractional Cryptomatte coverage, negative scene-linear values, PNG alpha, EXR planes and the pixels of a reopened legacy grade. Separate tests cover undo state, package persistence and recovery. A local 64 × 36 red ProRes frame decoded at 2/24 s into floating-point linear color.

Groups contain unary color effects. Tracking consumes a supplied offset and velocity. Solving tracks belongs to the tracking workspace. Defocus uses a depth-dependent box filter, vector blur samples a bounded line segment, and glare uses a bright-pass box filter. The compositor accepts one Cryptomatte rank pair per input. Preview processing still reads the source planes in full for content hashing when caching is enabled.
