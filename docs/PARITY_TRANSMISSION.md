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

## Converged Solstice reference

The [independent batch record](milestones/Convergence.json) contains all 64 source and report hashes, the two reference hashes, the mean hash and four candidate comparisons. The two 32,768-sample estimates differed by 0.40185% relative RGB RMS. Seeds 1448 and 1479 each needed a fresh Blender invocation after Metal discarded work. Each successful seed contributed once. Both runs used the pinned 5.3.0 build and the same studio. The measurements below compare unfiltered 256-sample images to the equally weighted 65,536-sample linear mean.

| Output | Relative RGB RMS | Glass RMS | Cap RMS | Mean display error in levels | Display SSIM |
| --- | ---: | ---: | ---: | ---: | ---: |
| Metal before | 17.63% | 65.65% | 24.32% | 5.37 | 0.9343 |
| Metal with transmission fix | 11.05% | 29.12% | 24.29% | 4.82 | 0.9285 |
| CPU before | 28.30% | 72.94% | 43.93% | 8.20 | 0.9041 |
| CPU with transmission fix | 24.92% | 49.27% | 42.63% | 6.10 | 0.9025 |

The principal gain is in the glass region. Both implementations still miss 3% globally. SSIM fell slightly on both. Alpha differences were zero. These observations address this scene and build only. They do not establish throughput or a hardware pass.

To recompute the means, verify the batch receipts, then check the linear EXRs and their matching CLI JSON files, use the reference directory from the preceding section.

```sh
"$py" Scripts/Parity/studio_report.py "$studio" "$before/raw.exr" "$before/cpu256.exr" "$after/metal.exr" "$after/cpu.exr"
```

## CPU glossy lighting

CPU v3 uses GGX visible normals to sample the reflection of a rectangular emitter on a smooth calibrated surface. Only the diffuse component still uses uniform emitter-area sampling there. The glossy path uses the ratio of the correlated masking and shadowing term to the view masking term. The same visible-normal distribution now drives calibrated indirect reflections. CPU and CPU temporal checkpoints use new identities. Keep the original build to resume an older job.

The normal-incidence conductor test verifies a uniform 4-unit rectangle times RGB reflectance, separately checks glossy and direct passes, and rejects contributions outside the emitter, its range or its receiver list. The [updated record](milestones/Convergence.json) adds `Gloss.exr` to the four earlier comparisons. At 256 samples, linear RMS fell from 24.92% to 10.43%. Glass fell from 49.27% to 26.87%, the cap from 42.63% to 23.65%, and the shadow region from 16.18% to 7.52%. Mean display error fell from 6.10 to 5.17 levels. Display SSIM rose from 0.9025 to 0.9208. This still misses the global 3% target. These runs were not isolated timing trials.

## How much does more sampling help?

The [Metal sampling sweep](milestones/Sampling.json) compares cumulative linear RGB means with the same converged Cycles image. Eight non-overlapping 256-sample blocks reduced relative RMSE from **11.05%** at 256 samples to **10.22%** at 512, **9.72%** at 1,024 and **9.54%** at 2,048. The two 1,024-sample halves differ by 4.25% of the reference norm. This leaves a substantial discrepancy even after increasing the sample count eightfold.

Using the CPU v3 albedo pass as an approximate first-hit label, Baltic glass accounts for 37.7% of squared RGB error at 2,048 samples, brushed brass 28.4% and porcelain 16.8%. Mixed and unmatched pixels remain separate. Reflections and refractions cross materials, so the first object a ray meets need not be the source of its error.

Use the exact reference directory and CPU pass file recorded in [Convergence.json](milestones/Convergence.json). The following saves each unfiltered block with its CLI receipt. The diagnostic checks reference, scene and pass hashes, verifies the requested sample intervals and records the hash of each new image.

```sh
mkdir "$blocks"
for start in 0 256 512 768 1024 1280 1536 1792
do
  stem="$blocks/metal-$start"
  "$cli" render-tiles docs/milestones/P10-Solstice.macpoly --engine metal \
    --width 800 --height 560 --tile-size 128 --bounces 8 --sample-start "$start" \
    --spp 256 --no-denoise --output "$stem.exr" --json > "$stem.json"
done
"$py" Scripts/Parity/studio_noise.py "$blocks" "$studio" "$after/Gloss.exr"
```

See the [calibrated reflection and camera follow-up](PARITY_GGX.md) for the subsequent estimator and checkpoint changes.

## Checking the saved Solstice scene independently

Use a new output directory for each command. The saved export reads the tracked package, verifies its semantic hash against [Calibrated.json](milestones/Calibrated.json) and writes the evaluated camera, lights, geometry and materials. Authoring a fresh scene can change bevel geometry. Keep the archived convergence inputs separate.

```sh
py=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
cli=.build/DerivedData/Build/Products/Release/macpoly
bash Scripts/Parity/solstice.sh .build/saved-solstice Release saved
"$py" -B Scripts/Parity/studio_batches_tests.py
"$py" -B Scripts/Parity/studio_partition.py "$cli" .build/solstice-metal
"$py" -B Scripts/Parity/studio_partition.py "$cli" .build/solstice-cpu --engine cpu --half 1
```

The Metal check renders samples 0–127 and 128–255 separately, then all 256 together. Every linear RGB value in Combined, Direct, Indirect, Emission and Volume must agree with the mean of the two blocks within `1e-5 + 1e-5 × abs(mean)`. The check also requires opaque alpha, additive reconstruction, distinct blocks, complete float32 passes and zero retries or reused tiles. The fixed budget ends before Metal can adaptively stop individual pixels. The small CPU check exercises the same arithmetic with two samples. A shared error in lighting can survive all of these checks.

### Why a black semicircle deserves investigation

The blue-green arch above the right plant consists of two meshes, Vault and Alcove. Their front faces share material, outward normal and depth at z = −4.375 m. An independent ray from pixel (620, 150) intersects both faces at the same distance. A ray through (620, 100) hits only Vault at the front. Both patches face the studio lights.

The check compares the lower patch `[585,650) × [135,190)` to the upper patch `[585,650) × [72,107)`, with coordinates from the top left. Every lower mean RGB channel must retain more than half the corresponding upper channel. This catches the black semicircle even if the sample blocks agree. It leaves every pixel in the full-frame error calculation.

| Control at 800 × 560 | Lower mean linear RGB | Black pixels of 3,575 |
| --- | --- | ---: |
| Cycles CPU, original depths | 0, 0, 0 | 3,575 |
| Cycles CPU, Vault 1 mm closer | 0.1005, 0.3422, 0.3093 | 0 |
| Cycles CPU, Vault 1 mm farther | 0.1005, 0.3421, 0.3092 | 0 |
| MacPoly Release Metal, original depths | 0.1012, 0.3434, 0.3095 | 0 |

The comparison used MacPoly `480fcdabd` and Blender 5.3.0. For the three controls, use a scratch copy of the studio reconstruction with Cycles on CPU, 32 samples, seed 2201 and eight bounces. Change only the Z coordinate of each Vault point in separate copies of the exported JSON by 0, +0.001 or −0.001 m. A separate direct-light test retained the black patch after removing custom normals. Disabling shadow casting on both overlapping objects restored illumination. The evidence points to mutual shadowing at coincident depths. Recreating the blackout in MacPoly would give the wrong lighting.

The first Cycles Metal attempt stopped during a GPU recovery. Two fresh 256-sample Cycles CPU frames with seeds 2201 and 2202 differed by 4.72% relative RMS, above the 0.5% convergence limit. Against their mean, the unfiltered 256-sample MacPoly Metal image measured 10.76% relative RMS, 0.90234 AgX SSIM and zero alpha disagreement. The cap, glass and shadow regions measured 10.97%, 10.97% and 4.03%. These figures are diagnostic only. The original reference files, masks and acceptance thresholds remain unchanged.

One early MacPoly trial retried a tile and was rejected. Two subsequent clean runs produced identical whole-frame EXRs. The maximum absolute Combined difference between split and whole was 0.00001049 for Metal and 0.000000954 for the two-sample CPU check.
