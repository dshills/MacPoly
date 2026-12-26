# Match Video

The editor, camera solver and `match_video` share one tracking workflow. See [Help](HELP.md#put-3d-objects-into-your-own-video) for the controls.

## Reproduce a shot

1. Open a new scene and call `match_video` with the absolute path to `Tests/PolyMetalTests/Fixtures/Walk.mp4`. Check the returned quality and dimensions. The fixture contains 48 pictures at 30 fps.
2. Add an object near the origin, resting on the floor at Y = 0. Save the project and reopen it. Keep the original file available at the same path.
3. Call `render_movie` with that same path as `backgroundVideo` and a separate `.mp4` or `.mov` destination in `outputPath`. The camera and movie must match. For a shorter export use the original frame numbers. The output uses the original proportions by default and contains no sound.

The background is opt-in. The renderer does not read a path from a project without an explicit request. Regular stills and movies keep their previous backgrounds.

## Further checks and work

- Try handheld phone footage with changes in focus, motion blur and people crossing the shot. The automated tests use a synthetic clip with known motion.
- Check the complete drag, drop, measurement and playback sequence with a pointer. The offscreen checks exercise the model and controls programmatically.
- Add a shadow catcher, foreground occlusion, and estimates of light direction and color temperature.
