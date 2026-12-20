# Linear compositor

`CompositeGraph` is stored in scene JSON and in recovery checkpoints. Graph version 1 stores typed links with stable node IDs and explicit output names. Versioned ports reject duplicate connections, cycles, missing inputs and incompatible socket types before processing. The document stores source labels. The caller resolves those labels to authorized images, rendered scene passes or decoded movie frames.

## Input contract

A pixel sits at its center in a top-left canvas. Coordinates increase right and down. Input images must match the declared canvas. Linear Rec.709 color is associated with alpha unless metadata declares straight alpha. PNG inputs are converted from sRGB. OpenEXR passes retain their native values, including signed HDR and integer IDs. The processor interprets a mask as a scalar in the first component. Depth uses increasing distance from the camera and chooses the first input on ties. Motion uses pixels per frame. Alpha over places Front over Back. Translation and tracked offsets use pixels. Rotation and lens distortion respect pixel aspect.

`CompositeGraph.shot(canvas:)` binds SceneA and SceneB to ViewLayer Combined and Depth passes. Plate supplies Combined. A moving feathered matte isolates SceneA before depth comparison and a box filter. Beauty and Preview share the composited result. Named outputs can instead address distinct branches. Write EXR for linear delivery or PNG for a display transform. A graph input's frame offset is relative to the requested frame. Movie decoding expects an explicit presentation time and preserves orientation. The caller supplies the time base.

## Preview and compatibility

`CompositeProcessor.render` accepts a region and tile size. Neighborhood filters expand upstream support before computing the requested pixels. The processor switches to full-frame evaluation for transforms, distortion, tracked offsets, groups and legacy grades. Transparent border samples contribute zero. Clamp repeats the nearest canvas pixel. Cache entries include node parameters, ordered upstream fingerprints, source channel precision and contents, relevant frame, canvas and region. The CPU kernel is the reference. A supplied Metal kernel can delegate individual operations to the CPU.

`CompositeGraph.legacy` surrounds the old grade with explicit display encoding and decoding. `CompositeIO.legacyPNG` preserves the original premultiplied 8-bit processing and opaque delivery. Reopening a grade does not silently change its transfer function.

## Verification and limits

The Q23 CPU tests compare cropped and tiled 61 × 37 results against a single tile, change the plate and check that the foreground remains cached. They also cover temporal offsets, bit-exact matte IDs, fractional Cryptomatte coverage, negative scene-linear values, PNG alpha, EXR planes and the pixels of a reopened legacy grade. Separate tests cover undo state, package persistence and recovery. A local 64 × 36 red ProRes frame decoded at 2/24 s into floating-point linear color.

Groups contain unary color effects. Tracking consumes a supplied offset and velocity. Solving tracks belongs to the tracking workspace. Defocus uses a depth-dependent box filter, vector blur samples a bounded line segment, and glare uses a bright-pass box filter. The compositor accepts one Cryptomatte rank pair per input. Preview processing still reads the source planes in full for content hashing when caching is enabled.
