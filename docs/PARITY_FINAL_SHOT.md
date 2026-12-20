# Final shot · Signal contact pass

The P16 finish uses the [Signal project and plate](milestones/P13-Signal) from P13.
The 96 frames span four seconds at 24 fps. The working space is linear Rec.709
with premultiplied alpha. The synthetic landmarks, survey coordinates and original
bells keep the inputs reproducible.

## Replay

Build the Release products first. Run on an Apple silicon Mac with Metal, FFmpeg and
FFprobe. The independent checks use NumPy and OpenEXR from Blender's Python distribution.

```sh
PY=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
OUT=.build/parity/contact
"$PY" Scripts/Parity/final_shot_tests.py
bash Scripts/Parity/final_shot.sh "$OUT"
"$PY" Scripts/Parity/final_shot_verify.py "$OUT" > "$OUT/checks.json"
```

Choose a fresh output path. Set `PRODUCTS` to use another native build. For a quick
lighting preview append `--pilot` to both render and verification commands. The pilot
solves the saved tracks and renders frame 78 only. It skips media tracking, mixing and encoding.

## What to inspect

1. The full run starts with only the first observation for each of 19 stars. It tracks the
   96 source plates again, requires the observations to match Signal and solves a calibrated
   camera while holding out four stars. A second implementation projects those four points
   from quaternion poses and compares the errors. The native script checks the rendered
   camera position against each solve.
2. `Contact.macpoly` retains the camera, editable orbiter, tracked matte, two drawing layers,
   compositor and timeline. The graph and the edit also reopen from `Contact.json` and
   `Contact.mpsequence`. The original plate remains in the P13 folder. The edit consumes
   the new prints in `Frames` and a copy of the original `Chimes.wav`.
3. Each transparent Metal render uses 48 samples, four bounces and no denoiser. The graph
   isolates the thermal trim using the material ID, grades the accent and blends a 3 × 3
   filter into the insert. It then places the satellite over the plate and adds pressure
   strokes rendered with the moving matte. The 960 × 600 print preserves highlights until
   the sRGB PNG conversion. The sequence exporter works from these display frames.
4. `Reference.exr` at frame 78 contains raw passes, plate, mask, ink and linear print.
   The native run compares 256-pixel tiles with an untiled CPU composite. OpenEXR and NumPy
   independently sum direct, indirect and emitted light, reconstruct the graded composite,
   and compare its display transform with the PNG. Limits are 0.0001 in linear values and
   one display code.
5. The revised score pans across the stereo field, dips under the middle phrase and
   returns to center at frame 72. The last eight frames fade out. A sample-by-sample
   reference mix starts with the original mono WAV and checks all 192,000 stereo pairs.
   Cross-correlation measures the displacement of each of eight attacks in PCM and AAC.
6. `Master/movie.mov` carries ProRes 422 and an embedded timecode track starting at
   01:00:00:00. `Review/movie.mp4` carries H.264. Both use stereo 48 kHz AAC. FFprobe
   checks frame timestamps and stream metadata. FFmpeg decodes every frame and both audio
   channels. The checker requires unique frames, a best match to the corresponding print
   after channel normalization, correlation above 0.98 and visible cyan at every traced
   segment midpoint. PCM may shift by at most one sample and decoded AAC by half a frame.

This is a scripted integration demonstration. Broader Q21–Q28 cases, the full-length
W07–W08 workloads, W09 artist observations, hardware tiers and paired comparisons remain open.
The pilot alone cannot verify motion or sound.

## Recorded run

The M4 Pro Release run re-tracked all 96 plates and matched the saved observations.
[Independent checks](milestones/P16-Signal-checks.json) use the full render and both decoded
movies. Checksums identify those specific outputs. Encoder metadata can vary between runs.

| Check | Observation |
|---|---|
| 384 held-out marker observations | Median 0.0128 px, p95 0.0224 px |
| 61-channel EXR at frame 78 | 871 selected trim pixels, 1,438 ink pixels |
| Maximum absolute error | Light reconstruction 0.00000477, composite reconstruction 0.000000954, PNG one display level |
| Decoded picture | 96 distinct frames in order per movie, 396 visible segment midpoints each |
| Minimum frame correlation | ProRes 0.999754, H.264 0.999069 |
| ProRes timecode | 01:00:00:00 with associated timecode stream |
| Stereo edit | 192,000 sample pairs match the independent PCM mix exactly |
| Attack displacement | Zero samples for all eight attacks in PCM and each AAC stream |
