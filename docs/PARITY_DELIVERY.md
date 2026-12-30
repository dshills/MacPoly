# Shot delivery and recovery

In **Render → Shot delivery**, add a shot for each active scene, layer, camera and clip. Set a cut frame, switch cameras and use **Cut to Active Camera** to update the last shot. **Save Job and Source** writes a new directory with a frozen package and a portable JSON plan. Use **Queue Job** to select that plan, or **Resume** after an interruption. The queue stays with the global render manager when a document window closes. The two review slots compare PNG frames and inspect individual EXR channels, with the displayed scalar range under each channel.

For paired Metal workers, see [Render Network](DISTRIBUTED_RENDERING.md) for native, MCP and scripting instructions.

A headless worker on a Mac with Metal accepts the same file. All input paths are relative to its containing directory. Copy the whole directory to another worker.

```sh
macpoly deliver job.json --json
macpoly deliver job.json --resume --json
```

This plan reads a package with an active camera. The optional audio file spans at least 2.002 seconds at 48 kHz. Omitting the audio key produces silent video.

```json
{
  "version": 1,
  "package": "Source.macpoly",
  "generation": "Review-01",
  "width": 1920,
  "height": 1080,
  "rate": {"numerator": 24000, "denominator": 1001},
  "filename": "{shot}-{frame}",
  "transparent": true,
  "samples": 4,
  "shots": [
    {
      "name": "Turn",
      "start": 0,
      "end": 47,
      "image": "png",
      "movie": "proRes4444",
      "transfer": "rec709",
      "timecodeStart": 86400,
      "audio": "sound.wav"
    }
  ]
}
```

- Use package UUIDs for `scene`, `layer`, `clip`, and `camera`. A `cuts` array contains ascending objects with `frame` and `camera`. Frames are absolute at the job rate and both endpoints are included.
- The same source shot can deliver PNG images or linear EXR using the tiled Metal path tracer. Set `"passes": true` on EXR shots for AOVs. PNG sources use the raster backend. Dimensions are 16 through 4096. Plans containing a raster source use 1 or 4 samples. Plans with only EXR sources accept 1 through 4096 samples, including when the final graph writes PNG.
- For a composite, add a shot containing `"graph": "grade.json"`, `"output": "Final"`, `"inputs": {"SceneA": "Turn"}` and optionally `"files": {"Plate": "plates/plate-{frame}.png"}`. Use the graph's exact source names and output name. Each reference can request a frame offset. Include handles in upstream ranges to cover all requested frames. The job validates all dependencies and rejects missing frames and cycles. Job files currently accept PNG or EXR plates.
- Optional movie values are `mp4H264`, `mp4HEVC`, `proRes422` and `proRes4444`. Use PNG source sequences and even dimensions for broad compatibility. Only ProRes 4444 preserves transparency. Transfer choices are `rec709` (default) and `sRGB`. Audio is optional mono or stereo 48 kHz source material encoded as AAC from the beginning of that file. ProRes accepts a non-drop starting frame number as `timecodeStart`.
- For PNG composites, choose delivery `"version": 2` and set `"useFilmColor": true` on the graph shot to apply the package’s embedded display transform after the linear graph. The source must have a film configuration. Feed linear EXR passes into the graph to avoid transforming a display image twice. This option also controls the PNG frames used for movie encoding. Version 1 and unmarked graph outputs retain the sRGB conversion. EXR stays linear. Older workers reject version 2.
- Use a distinct generation for each review version. A per-generation lock excludes concurrent writers. The worker validates the package inventory, source, graph and file dependencies, renderer, plan, and individual frame receipts. A changed dependency requires a new generation. A damaged or missing partial output is retried. Completed generations remain immutable.
- While work is incomplete, verified receipts and outputs live in `.Review-01.partial`. After the worker checks every output, it seals the manifest and exclusively renames that directory to `Review-01`. A retry after publication verifies the final manifest and files. Cancellation is cooperative. A crash can leave unreferenced hidden temporary files outside the generation.

## Verification

`DeliveryTests` injects cancellation before and after manifest, image, receipt, seal and publication boundaries for 48 frames, then compares all resumed PNGs with an uninterrupted run. Short movie tests cover the two movie boundaries, frame rate and timecode track. Other cases exercise stale source and graph detection, damaged output repair and temporal links.

To check native codec output independently, supply a camera-ready package with visible opaque foreground and clear background. The output directory must be new. The script requires FFmpeg and ffprobe.

```sh
python3 Scripts/Parity/delivery.py path/to/macpoly path/to/Turn.macpoly .build/q24-run
```
