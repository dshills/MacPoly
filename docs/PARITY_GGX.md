# Calibrated reflections and the camera response

## Tint-weighted glass in CPU v7 and Metal v6

A rough dielectric reflects white light but transmits the material tint. Previously both calibrated engines chose the reflection branch with probability equal to the Fresnel reflectance alone. On saturated glass that can spend many rays tracing a dim transmission while missing bright reflected highlights.

The new sampler uses the mean of the linear RGB transmission tint at a single interface, bounded below by 0.05. Denote that mean by T, the Fresnel reflectance by R and the normalizer by Z = R + (1 − R)T. Reflection is selected with probability R/Z and multiplied by Z. Transmission receives the remaining probability and is multiplied by Z/T in addition to tint and the normal index-of-refraction factor. The expected contributions are still R and (1 − R) times the tint. This equality holds before any optional nonlinear indirect clamp. Equal incident radiance on both sides gives equal mean-channel branch weights for tint means above the lower bound, excluding reversible index factors. Total internal reflection, ideal interfaces, legacy transport and the number of camera samples are unchanged.

The energy identity is checked across black, near-black, saturated and white tints. A simulated window with roughness 0.05 and IOR 1.5 recovered the expected red, green and blue transmission to within 0.00004 on both engines. Two independent 256-sample blocks still transmitted 245–246 rays at every ideal-interface pixel. The calibrated checkpoint IDs change for both still and shutter renders.

### Local comparison

The same frozen Solstice reference, 800 × 560 image, eight bounces, sample start zero, indirect clamp 10 and disabled denoiser were used on an M4 Pro. Render times are single runs on a shared machine.

| Engine | Samples | Seconds | Frame RMS | Glass RMS | Cap RMS | Shadow RMS | Display SSIM |
|---|---:|---:|---:|---:|---:|---:|---:|
| CPU v6 | 256 | 53.02 | 3.85% | 8.54% | 6.27% | 2.81% | 0.97268 |
| CPU v7 | 256 | 61.04 | 3.78% | 7.87% | 6.28% | 2.83% | 0.97229 |
| Metal v5 | 256 | 9.94 | 3.83% | 8.55% | 6.20% | 2.74% | 0.97334 |
| Metal v6 | 256 | 9.84 | 3.75% | 7.80% | 6.20% | 2.75% | 0.97296 |
| Metal v5 | 1024 | 39.60 | 3.07% | 6.30% | 4.02% | 2.29% | 0.98968 |
| Metal v6 | 1024 | 40.98 | 2.97% | 5.39% | 4.02% | 2.30% | 0.98954 |

The 256-sample results improve glass error on both engines, with a slight reduction in structural similarity. Shadow error increased by less than 0.02 percentage points. The candidate CPU run overlapped other build and rendering work. At 1,024 samples Metal reached the 3% whole-frame and 0.98 display thresholds, while glass remained above the 5% regional target. That comparison uses the previous recorded v5 run. All 256-sample images had exact alpha and silhouette agreement, with a maximum absolute beauty reconstruction residual below 0.000012.

## Calibrated transport in CPU v6 and Metal v5

Smooth normals shape reflections. Triangle normals determine which side of a surface the path occupies. The CPU now uses the latter for visibility, ray offsets, refraction and rejection of glossy samples below the surface. This prevents false bright reflections at grazing angles. Both engines evaluate the GGX energy correction at the roughness actually sampled after an indirect diffuse bounce.

The choice of lobe and the Fresnel branch at a glass interface now use a separate stratified pair. Paths whose first event transmits through glass have a two-event allowance before stochastic termination to account for entry and exit. Metal allows the first 256 samples before adaptive early exit on calibrated renders. This costs extra work on flat regions but prevents classifying an initially uniform set of transmitted rays as fully converged. At normal incidence on glass of index 1.5, a 256-sample block must transmit 245 or 246 rays. Both backends check this per pixel in two consecutive blocks in `TransportPassTests`.

The new checkpoint revisions cover stills and temporal renders. Repeating a single-tile Solstice job on each backend with shutter 0 and 0.25 confirmed that the new engine ignored the old tiles, then reused its own tiles with byte-identical EXRs. Legacy checkpoint revisions are unchanged.

### Solstice comparison

Same fixture and frozen reference as the artist comparison below. Both local optimized builds used 800 × 560, 128-pixel tiles, 256 samples starting at zero, eight bounces, indirect clamp 10, passes on and denoising off. Timings are the CLI's reported elapsed seconds on a shared Mac during development. They describe one run per build and do not establish a speed ratio.

| Backend | Frame RMS | Cap RMS | Glass RMS | Shadow RMS | Display SSIM | Seconds |
|---|---:|---:|---:|---:|---:|---:|
| CPU v5 | 5.00% | 12.71% | 10.15% | 3.12% | 0.9692 | 52.94 |
| CPU v6 | 3.85% | 6.27% | 8.54% | 2.81% | 0.9727 | 82.04 |
| Metal v4 | 4.21% | 6.22% | 9.86% | 3.19% | 0.9686 | 9.68 |
| Metal v5 | 3.83% | 6.20% | 8.55% | 2.74% | 0.9733 | 10.01 |

Concurrent builds affected elapsed time. Process user CPU time rose from 634 to 695 seconds across all cores. A separate CPU v6 run took 63.85 seconds elapsed and 675 seconds of user CPU time with the same metrics.

The largest change was the CPU cap error, reduced by half. Alpha and silhouette matched throughout. Global RMS remains above 3%, cap and glass exceed 5%, and display SSIM remains below 0.98.

## Artist update for CPU v5 and Metal v4

Both calibrated engines now estimate directional dielectric reflectance and compensate for repeated GGX scattering. After a diffuse bounce they filter very narrow reflection lobes. Film sampling uses a shifted Sobol sequence. The light, hemisphere and visible-normal samples use separately scrambled pairs. Seeds use absolute film coordinates and sample indices so crop and checkpoint restarts keep the same rays. The calibrated checkpoint revisions changed on both backends, including temporal renders.

For the Solstice comparison use `render-tiles --clamp-indirect 10` to match the Cycles studio's indirect light limit. The flag requires calibrated lighting in the document or `--calibrated`. It limits each indirect contribution by mean absolute RGB with a common scale across channels and accounts for expected path survival. This is a biased estimator. It leaves directly visible highlights and emission unrestricted. Zero or omission disables the limit. The CLI records enabled limits in its JSON result.

Run the following with Blender's Python, a Release CLI, the original batch directory and a new output directory.

```sh
"$py" Scripts/Parity/artist_render.py "$cli" "$studio" "$out"
```

The script rechecks the 64 input batches and the frozen reference, then renders both engines at 256 samples, eight bounces, no denoising and the original resolution. It checks the passes, emits `report.json` and exits nonzero for a missed threshold. Use a separate output directory for a higher-sample diagnostic. This single-frame check cannot qualify time to quality, flicker or the five independent seeds.

In an M4 Pro Metal development run, 256 samples yielded 4.21% whole-frame RMS and 9.86% glass RMS. At 4096 samples the corresponding errors were 3.18% and 5.77%, with 3.23% on the cap, 2.73% in shadow and 0.9920 SSIM. Residual error in glass and overall brightness deserves investigation. The 3% global and 5% region goals remain open.

## Earlier CPU v4 and Metal v3 measurements

The calibrated path changes in CPU v4 and Metal visibility v3. Select calibrated lighting in the document or tiled render plan. The uncalibrated path retains its original camera footprint, BRDF and checkpoint identity. Temporal renders use the new version of the selected calibrated engine too. Use the same executable to resume an existing job. Mixing old and new samples would combine different estimators.

## Surface and light transport

A metallic and dielectric mixture gives diffuse reflection only to the dielectric fraction. Applying the metallic Fresnel tint to that residual fraction was subtracting light twice. Direct diffuse now uses the dielectric Fresnel term at the light half-angle. CPU indirect diffuse keeps the existing view-angle approximation for its dielectric term. The [Cycles Principled implementation](https://github.com/blender/blender/blob/main/intern/cycles/kernel/svm/closure.h) provides a useful comparison for how these components are layered. MacPoly still uses a simpler model, including single-scattering GGX.

A smooth normal can put a mirror reflection below its actual triangle. On opaque surfaces the tracer rotates such a normal toward the triangle just far enough for the ray to clear it. For view coordinates `(x,z)` in the normal plane and tilt θ from the face normal, the outgoing height is `z cos(2θ) + x sin(2θ)`. The minimum height is `min(0.9 z, 0.01)`, as in the [Cycles reflection validity check](https://github.com/blender/blender/blob/main/intern/cycles/kernel/closure/bsdf_util.h). Transmission keeps the prior interface orientation. Applying the opaque correction there degraded glass in a preliminary trial.

For a uniform rectangle with power Φ, area A, incidence cosine c and distance r, radiance is Φ/(π A). The emitter sample has density r²/(A c) per steradian. The reflected visible-normal sample has density D G₁/(4 N·V). On narrow isotropic lobes, weight each estimate by its squared density divided by the sum of both squared densities. This handles tiny as well as broad light panels, without counting the reflection twice. The CPU delta mirror is sampled exactly. Metal retains its existing eligibility restrictions for layered materials, anisotropy and masked scenes. Calibrated area sampling, intersection and normalization now agree on the evaluator’s 0.1 mm minimum. The old 1 mm floor could change the radiance of smaller emitters. The Solstice light dimensions, powers, bounces, exposure and radiance limits were unchanged.

## Camera sampling

The calibrated camera now draws rays under a separable four-term Blackman–Harris response of width 1.5, the setting measured in the installed Blender 5.3 studio. The [Cycles film convention](https://github.com/blender/blender/blob/main/intern/cycles/scene/film.cpp) gives support extending 1.5 pixels either side of the center. CPU uses a tabulated inverse integral. Metal inverts the same CDF by bisection. Both consume the original two sample coordinates. Sampling stays tied to absolute film coordinates and sample index. A crop edge can see scene detail just outside the crop. Tile partitioning requires no additional stored halo for this operation.

This changes primary rays and thus edge coverage, albedo, depth and other first-hit passes even with denoising disabled. There is no convolution of finished pixels. Denoising the display copy still uses its own neighborhood. EXR comparisons below use raw linear beauty without denoising.

## Checks

`CalibratedGlossTests` exercises the analytic camera moment, horizon geometry, complementary weights, three independent rectangle integrations, and stable crop and tile edges including denoised display bytes. The independent midpoint quadrature integrates over physical emitter coordinates with normal incidence and an orthographic camera. It separately tests the red diffuse and specular energies of a dielectric, a mixed surface and a conductor. A finite stochastic estimate of a rough mirror can exceed the emitter radiance in one pixel. The satin test checks mean energy, and the ideal delta test retains its per-pixel bound.

Use the [converged studio workflow](PARITY_TRANSMISSION.md) to obtain the reference file. Point `cli` at a Release executable, `py` at Blender's bundled Python, and `studio` at the reference directory.

```sh
"$cli" render-tiles docs/milestones/P10-Solstice.macpoly --engine cpu \
    --width 800 --height 560 --tile-size 128 --bounces 8 --sample-start 0 \
    --spp 256 --no-denoise --output "$out/Gloss-v4.exr" --json > "$out/Gloss-v4.json"
"$py" Scripts/Parity/studio_compare.py "$studio/reference-32768-mean.exr" "$out/Gloss-v4.exr"
```

## CPU development measurements

The development harness used three CPU workers and the 800 × 560 Solstice document at 256 samples, eight bounces and linear beauty without denoising. The reference is the same opaque, equally weighted 65,536-sample Cycles mean used in [Convergence.json](milestones/Convergence.json). The harness traced absolute pixels with the candidate integrator and used the unchanged `studio_compare.py` regions. These are accuracy trials, unsuitable for a speed claim or a Metal result.

| Measurement | CPU v3 | Candidate |
| --- | ---: | ---: |
| Whole-frame relative RGB RMS | 10.43% | 8.95% |
| Cap | 23.65% | 12.84% |
| Glass | 26.87% | 23.35% |
| Shadow | 7.52% | 9.13% |
| Display mean, levels | 5.17 | 4.19 |
| Display SSIM | 0.9208 | 0.9333 |

Alpha and silhouette disagreement remained zero. The shadow region regressed. Among pixels identified as porcelain by the earlier CPU albedo pass, relative RMS rose from 9.79% to 11.92%. This approximate first-hit grouping cannot distinguish the material from reflections and lighting. The global result remains above the 3% goal.

We rejected a separate trial using the viewing angle for direct diffuse Fresnel. It improved cap error to 12.98% while darkening the travertine to 82.6% of reference energy and increasing global error to 14.08%. The half-angle calculation restored that material to 99.7%. In a separate fixed cap crop, changing only the camera response took error from 23.65% to 20.92%. The remaining improvement required the surface and sampling changes.

## Release replay on both backends

The [four-image report](milestones/Calibrated.json) verifies document identity and reference hashes before comparing each Release EXR. The images use the same 256 samples per pixel, eight bounces, 800 × 560 film, no denoising and the original region definitions.

| Relative RGB RMS | CPU v3 | CPU v4 | Metal v2 | Metal v3 |
| --- | ---: | ---: | ---: | ---: |
| Full frame | 10.43% | 8.95% | 11.05% | 9.44% |
| Cap | 23.65% | 12.84% | 24.29% | 7.86% |
| Glass | 26.87% | 23.35% | 29.12% | 25.74% |
| Shadow | 7.52% | 9.13% | 8.81% | 10.99% |

Both full frames improved and both still miss the 3% target. The darker region regressed on both paths. Further work should isolate rough indirect transport, occlusion and transmission from camera coverage. All four alpha and silhouette checks agreed exactly. Neither timing nor cross-machine qualification follows from these images.
