# Linear compositor

`CompositeGraph` is stored in scene JSON and in recovery checkpoints. Graph version 1 stores typed links with stable node IDs and explicit output names. Versioned ports reject duplicate connections, cycles, missing inputs and incompatible socket types before processing. The document stores source labels. The caller resolves those labels to authorized images, rendered scene passes or decoded movie frames.

## Input contract

A pixel sits at its center in a top-left canvas. Coordinates increase right and down. Input images must match the declared canvas. Linear Rec.709 color is associated with alpha unless metadata declares straight alpha. PNG inputs are converted from sRGB. OpenEXR passes retain their native values, including signed HDR and integer IDs. The processor interprets a mask as a scalar in the first component. Depth uses increasing distance from the camera and chooses the first input on ties. Motion uses pixels per frame. Alpha over places Front over Back. Translation and tracked offsets use pixels. Rotation and lens distortion respect pixel aspect.

`CompositeGraph.shot(canvas:)` binds SceneA and SceneB to ViewLayer Combined and Depth passes. Plate supplies Combined. A moving feathered matte isolates SceneA before depth comparison and a box filter. Beauty and Preview share the composited result. Named outputs can instead address distinct branches. Write EXR for linear delivery or PNG for a display transform. A graph input's frame offset is relative to the requested frame. Movie decoding expects an explicit presentation time and preserves orientation. The caller supplies the time base.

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
