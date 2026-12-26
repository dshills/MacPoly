# Match Video

The editor, camera solver and `match_video` share one tracking workflow. See [Help](HELP.md#put-3d-objects-into-your-own-video) for the controls.

## Reproduce a shot

1. Open a new scene and call `match_video` with the absolute path to `Tests/PolyMetalTests/Fixtures/Walk.mp4`. Check the returned quality and dimensions. The fixture contains 48 pictures at 30 fps.
2. Add an object near the origin, resting on the floor at Y = 0. Save the project and reopen it. Keep the original file available at the same path.
3. Call `render_movie` with that same path as `backgroundVideo` and a separate `.mp4` or `.mov` destination in `outputPath`. The camera and movie must match. For a shorter export use the original frame numbers. The output uses the original proportions by default and contains no sound.

The background is opt-in. The renderer does not read a path from a project without an explicit request. Regular stills and movies keep their previous backgrounds.

## Anchor a model and put it behind something in the shot

Ask for “a soft shadow on the floor and the front box in front of the sculpture.” For `render_movie`, add the following options to the matched movie request. Coordinates here are for the small foreground box in Walk.mp4.

```json
{
  "shadowCatcher": true,
  "shadowDirection": [0.95, -1, -0.55],
  "shadowStrength": 0.68,
  "foregroundMask": [
    {"frame": 0, "vertices": [223,151,267,150,274,158,274,189,231,192,225,182], "feather": 0.65},
    {"frame": 24, "vertices": [208,154,251,155,257,161,257,195,209,195,208,187], "feather": 0.65},
    {"frame": 47, "vertices": [191,151,245,156,244,164,237,196,190,191,190,180], "feather": 0.65}
  ]
}
```

- The shadow catcher projects visible mesh silhouettes onto Y = 0. It follows the matched camera and animated geometry, with a sharper contact band in the lowest 10 cm. The receiver stays invisible. Use a horizontal floor. Transparent mesh surfaces also cast solid shadows. This effect does not reconstruct the geometry or lighting of the footage.
- The direction is the way rays travel in world space. Y must be negative. Omit it to follow a downward directional lamp, with a studio direction as the fallback. Strength runs from 0 to 1 and defaults to 0.6.
- Outline one foreground region in the original upright video pixels, measured from top left. Use a flat list of x,y pairs in the same order on each key, at least three points. The final edge closes itself. Use increasing absolute frame numbers, even when exporting a shorter range. Points interpolate linearly and hold at each end. A single key gives a fixed outline.
- `feather` softens an edge by 0–128 source pixels, default 1. `opacity` restores 0–1 of the original shot, default 1. Fade to zero when the real object leaves the shot. Shadow and mask are independent options. They apply to this export only.

For a saved Orbit scene with Walk.mp4 beside it, run `python3 Scripts/MatchedVideo/compare.py /path/to/macpoly /path/to/scene-folder /path/to/empty-output` to render matched movies and print elapsed times.

## Further checks and work

- Try handheld phone footage with changes in focus, motion blur and people crossing the shot. The automated tests use a synthetic clip with known motion.
- Check the complete drag, drop, measurement and playback sequence with a pointer. The offscreen checks exercise the model and controls programmatically.
- Estimate light direction and color temperature from the footage. Add direct polygon editing in the video window.
