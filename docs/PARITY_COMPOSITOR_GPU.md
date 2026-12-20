# Scene-linear Metal compositor

Use the same graph and film inputs with either implementation.

```swift
let gpu = try MetalCompositeKernel()
let renderer = CompositeProcessor(kernel: gpu)
let outputs = try renderer.render(graph: graph, frame: frame, inputs: inputs, tileSize: 256)
let reference = try CompositeProcessor(cacheBytes: 0).render(
    graph: graph, frame: frame, inputs: inputs, tileSize: max(graph.canvas.width, graph.canvas.height)
)
```

Keep a processor alive across frames to reuse unchanged branches. Call `clearCache()` to discard those tiles. The processor reports rendered, GPU and reused tile counts for the latest render. The kernel reports cumulative operations, dispatches, completed pixels, CPU fallbacks and elapsed milliseconds. Its maximum resident byte count is the largest single operation's Metal buffer allocation, excluding graph cache entries, pipeline storage and driver overhead.

## Data and filtering

Color tiles are row-major, premultiplied linear Rec.709 float4 images with an upper-left origin. Straight operations rely on explicit conversion nodes. ID and Cryptomatte extraction use integer bit patterns, preserving subnormals and nonfinite ID encodings. HDR and negative values survive the linear path.

Metal implements solid, moving ellipse, alpha, ID matte, Cryptomatte, mask, invert, over, depth combine, mix, exposure, premultiplied grade, key, despill, denoise, blur, glare, defocus, vector blur, transform, track, distortion, unpremultiply, premultiply and straight grade. Blur and glare use private horizontal scratch followed by a vertical dispatch. Edges use transparent or clamped addressing. A missing halo fails before dispatch. Transform, tracking and distortion require the whole source and use bilinear sampling. Transform and radial distortion honor pixel aspect.

[Denoise](PARITY_COMPOSITOR.md#denoise-a-render) reads the full filter radius from the image and every connected guide. It clips the window only at the canvas boundaries. The image, albedo and normal tiles may have different origins. One Metal dispatch evaluates each output tile, including both guides when requested.

Inputs come from the graph reader. Groups and the explicit display/legacy operations use the CPU evaluator. Metal initialization is optional for CPU-only clients. A selected Metal backend reports memory reservation or command errors to the caller. Each operation reserves GPU residency and readback memory before submission and releases those reservations after the readback. Cancellation is checked before submission and after completion. An in-flight Metal command must finish before its storage can be reclaimed.

## Verification and limits

`PolyMetalTests/CompositeDenoiseTests` checks noise reduction, alpha, HDR highlights, independent guide edges, cached guide edits and all four guidance configurations. It compares whole, 7-pixel tile and 5-pixel cropped partitions on a 39 × 23 canvas. The guided radius reaches 8 pixels, wider than the tiles. GPU checks require real dispatches with zero fallbacks. `PolyJobsTests/CompositeDenoiseDeliveryTests` reopens the saved graph, renders the source EXR with passes, compares delivered pixels against a tiled CPU reference and checks resume after a guide change.

Run `PolyMetalTests/MetalCompositeTests` on a Mac with a Metal device. The suite compares all supported operations with the CPU evaluator in whole and cropped regions, including non-square pixels and HDR colors. It also compares a two-scene composite with moving mask, plate, depth, blur and two outputs on frames 0 and 5. Channel error must stay within 0.0001 absolute on [0,1] and 0.0001 relative elsewhere. A repeat render must reuse the warm cache without a new dispatch. Tests skip on devices without Metal.

Each operation currently stages its input into a shared Metal buffer and returns a CPU-visible tile before the next graph node. Small tiles and short chains can cost more to dispatch than to evaluate on CPU. Large defocus kernels perform a variable-size neighborhood sum per pixel. These tests establish numerical agreement on their fixtures, with no throughput claim.
