# Calibrated transmission · P10 follow-up

[Transit before](milestones/Transit-Before.png) · [Transit after](milestones/Transit.png) · [Editable gallery](milestones/Transit.macpoly)

The two 1600 × 1120 images used the same 60,276 triangles, camera, calibrated lighting, 192 samples, eight bounces and 54 tiles. The document hash was `c0a75c4525bbc8e556a26209635636ad5b1dffdde1d5b819b5a80f915b076023`. Each export retried one tile. These development renders overlapped other checks. They are useful for comparing appearance only.

The calibrated tracer previously sampled rectangular emitters for direct lighting but could miss the light completely after transmission. CPU and Metal now intersect the finite rectangles along the transmitted ray before the next surface, respecting receiver links, range, emissive side and visibility. The dielectric interface uses Fresnel reflectance, including total internal reflection. Throughput accounts for both interfaces. Engine identities changed for CPU, Metal and temporal checkpoints. Keep the older build with unfinished jobs.

## Solstice

[Measurements](milestones/Transmission.json) compare the 800 × 560, 256-sample, eight-bounce unfiltered Release outputs against the original two Cycles runs. Both outputs reconstruct from the linear passes. Silhouettes and alpha matched. Against seed 421, Metal relative RGB RMS decreased from 17.82% to 11.50%. The glass region fell from 65.76% to 30.38%. Display mean error improved from 5.63 to 5.13 levels, while SSIM decreased from 0.914 to 0.909. CPU relative RGB RMS fell from 28.41% to 25.12%. Against seed 422 the new global errors were 11.54% and 25.12%. These comparisons still miss the 3% target. The two historical references differ by 4.65%, far above the required 0.5% convergence limit.

## Replay

Follow the [P10 setup](PARITY.md) for the studio project, the independent Blender reconstruction and the reader. Build Release and run one long GPU operation at a time.

```sh
cli=.build/DerivedData/Build/Products/Release/macpoly
py=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
bash Scripts/Parity/solstice.sh "$out" Release transit
"$cli" render-tiles "$out/Transit.macpoly" --width 1600 --height 1120 --spp 192 --bounces 8 --tile-size 192 --checkpoint-dir "$out/tiles" --output "$out/Transit.png"
"$py" Scripts/Parity/studio_batches_tests.py
bash Scripts/Parity/solstice.sh "$studio" Release studio
"$py" Scripts/Parity/studio_batches.py "$studio" --pairs 32
```

The reference collector uses 32 independent batches of 1,024 samples per side with disjoint seed sequences and 64-bit accumulation in linear color. It accepts only opaque studio frames. A receipt binds each finished EXR and process report to its script, executable, seed and scene. An incomplete attempt is preserved separately on restart. Creating `PAUSE` in the job folder asks the collector to stop after the current pair. Move that marker aside and run the same command to resume. A pair above 0.5% or a requested pause exits 3. Only the final aggregate is checked for convergence. The technique is a reference-generation procedure. It does not provide a matched renderer speed comparison.
