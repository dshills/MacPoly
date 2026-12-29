# Linear light transport and shutter sampling

The default scene retains legacy lighting. **Calibrated lighting** interprets light color as a linear RGB multiplier. Directional intensity is normal-incidence irradiance in W/m². Local emitters use total power in watts. Distances and source dimensions are in meters.

| Emitter | Geometric term before the receiving BRDF |
|---|---|
| Directional | Irradiance |
| Isotropic point | Power / (4π r²) |
| Spot | Power × smooth cone / (2π (1 − (cos inner + cos outer)/2) r²) |
| One-sided rectangle | Power × emitter cosine / (π r²) for a uniform area sample |

The calibrated raster shader integrates the rectangle with four Gaussian quadrature points. Legacy raster lights use a softened closest point. The path tracer samples the emitter for direct illumination. On plain isotropic, low-roughness calibrated surfaces without alpha masking, a separate visible-normal sample evaluates the narrow specular lobe against the finite rectangle. Glass uses surface tint per interface and the radiance correction for the index change. Calibrated shadows omit the legacy colored-glass shortcut. Focused refractive caustics are still missing. A finite light range applies a smooth attenuation window. In calibrated path tracing, zero ambient intensity disables environment lighting. Four diffuse proposals compete by HDR environment luminance at the first two bounces. The reciprocal selection probability keeps occluded and indirect paths in the estimate. Legacy highlight suppression and the legacy ambient floor are disabled for calibrated sampling.

## Transport planes

The tiled Metal path tracer retains raw linear beauty on pass export. Denoising is a separate display operation. The following two sums reconstruct the combined RGB before display processing.

* Direct + Indirect + Emission + Volume
* Diffuse + Glossy + Transmission + Emission + Volume

The first sum separates visible primary lighting from later bounces. The second splits direct BRDF terms, then classifies later radiance by the sampled primary lobe. Camera-visible sky belongs to Emission. Volume contains the primary fog and slab contribution. Shadow reports the missing radiance from blocked direct samples. It is a diagnostic and is excluded from both sums. This is a surface model with analytic height fog, slab extinction and a fiber approximation. Heterogeneous participating media and full hair scattering still require dedicated transport.

Position is in world meters. Single-hit ObjectID and MaterialID retain the first sample's unsigned bits through float-buffer transport. Background and absent material are zero. The film writer emits integer channels. Object IDs refer to the evaluated pick table, and material IDs follow the one-based sorted material UUIDs. These IDs are local to the frame.

## Bright skies

A sun in a sky picture covers a few points and gives a large part of the light. A ray that leaves a surface at random seldom meets it, and each meeting leaves a bright speck. So the Metal path tracer looks through the sky picture once and notes where it is brighter than its average (`SkyAim.swift`). Matte and shiny bounces then aim a part of their rays there. Each ray is weighed by the chance of both ways of choosing it, so the expected brightness is the same. No extra shadow rays are sent.

* It works for drawn skies and for loaded HDR pictures, wherever at least 5 percent of the light comes from parts more than four times as bright as the average. Other skies use the kernel without this code and give the same pixels as before.
* This belongs to "Full sunlight from the sky", which is on in new projects. Projects saved earlier have it off and give the same pixels as before (`fullSkyLight` in `scene.json`, feature `full-sky-light.v1`).
* A ray toward a small, strong sun counts for little by itself, because the sun is so bright. The limit that ends useless paths and the random end of long ones leave that part of the weight out. Otherwise dark surfaces such as grass lost about a fifth of their sunlight.
* Light below skin and other soft materials is aimed as well, also through the far side of thin parts.
* Clear coats, glass and smoke still meet the sun by chance. So does the processor tracer.
* A pixel stops early once its samples look alike, after 16 of them or 256 with real-world light units. Where chance had not met the sun by then, the pixel stayed too dark. With aimed rays this happens less, so a picture can come out slightly brighter than before. In the test scene it was up to 2 percent. `SkyAimTests` compares both ways without this rule, and there they agree within 0.5 percent.
* Light that comes in by a bounce is still limited per ray, as before. Where that limit cut off a hit on the sun, a picture can become slightly brighter, closer to the true value. It still costs very bright surfaces a few percent: snow in full sun kept 93 percent of the light of a scene lit by an equal lamp, a garden 99. Without "Full sunlight from the sky" it was 39 and 70.

## Tiled rendering

```sh
macpoly render-tiles Shot.macpoly --output Shot.exr --passes --calibrated \
  --width 3840 --height 2160 --spp 32 --shutter 0.5 --strata 8
macpoly render-tiles Shot.macpoly --output Left.exr --panoramic --eye left \
  --interocular-distance 0.064 --convergence-distance 10 --width 4096 --height 2048
```

Choose `--eye right` to render the other eye. The equirectangular frame looks forward at the center and backward at the seam. Each panoramic eye follows the azimuth tangent, with a convergence sphere at the chosen distance. Panoramic projection uses a pinhole. Use `--links links.json` to restrict direct light to named receivers. The file contains an array of entries like the following, using object UUIDs from the scene.

```json
[{"light":"00000000-0000-0000-0000-000000000001","receivers":["00000000-0000-0000-0000-000000000002"]}]
```

An omitted light reaches every receiver. An empty receiver list blocks that light everywhere. Generated placements use their host as receiver. Links are checked against the active scene lights and cannot be combined with the studio lighting override.

### Resuming after a camera switch

CPU and Metal tile checkpoints now include the evaluated camera position, axes, raw clip distances, orthographic width and focal length when depth of field is enabled. Older checkpoints are left on disk and skipped on the first render. Even a pinhole camera can have the same projection matrix as a camera with a different far clip. Equivalent pinhole views can still share new tiles.

The CPU regression interrupts camera A after one of four tiles. A has a 36 mm lens on a 36 mm sensor and B uses 72 mm for both. At f/1 their framing matches but B has twice the aperture diameter. B reuses zero tiles, A resumes one, and a repeat of B resumes all four. Both images match independent fresh renders. With the aperture disabled the two views share all four tiles. A separate center ray checks a face 1.00005 m away. Far clips of 1.00002 m and 1.00008 m give identical projection matrices but the face must be visible only in the second render.

## Temporal integration

The shutter opens on the requested frame and closes after the selected fraction of the next interval. The scheduler samples actual subframe ticks, including camera transforms, skinning, shapes and other deformation. Each time interval consumes a disjoint portion of the global sample range. The linear result is weighted by sample count and only a complete tile is checkpointed. This favors bounded memory over reusing animation samples across tiles. Time-discrete simulation fields retain their existing nearest-frame policy.

The middle stratum supplies the IDs and position used for motion. Vector XY is the pixel displacement to shutter close, ZW the displacement to shutter open. For deforming geometry the renderer projects the same barycentric material location using persistent vertex IDs. A vanished correspondence yields a zero vector. The vector approximation is for rectilinear camera projection. Very thin surfaces, changing topology and disocclusions cannot guarantee exact correspondence. Temporal rendering uses the configured display processor, or a straight sRGB preview if none is installed.

The hardware tests cover unit irradiance at a rough dielectric, inverse-square falloff, four emitter kinds, stereo separation and convergence, panorama coverage, light exclusion, HDR values of 64, both pass identities, exact integer IDs, cancellation, and the combined displacement of camera, object and shape motion.

## Window reflections on rough surfaces

With Full sunlight from the sky enabled, the Metal tracer can aim broad glossy reflections through the largest clear rectangular pane. It mixes uniform samples on the pane with visible GGX normals. Both distributions contribute to the weight for either draw, including when a reflected ray misses the aperture. A ray still has to pass through the glass. Narrow mirror lobes keep the original sampler. The same code runs in the main, tile and wavefront kernels. CPU rendering keeps its original sampler.

Run `PolyMetalTests.SkyAimTests/testGlossThroughGlassKeepsEnergyAndLowersGrain` with `MACPOLY_WINDOW_BENCH=1` for the warm timing trials. For a separate reference, use Blender in background mode with the same room and a fresh output directory.

```sh
blender -b --factory-startup --disable-autoexec --python-exit-code 1 --python Scripts/Parity/window_gloss_blender.py -- .build/WindowReference
```

The fixture looks at metal through an orthographic camera inside a dark room. A glass pane admits light from a neutral sky. Grain is the RMS horizontal difference of adjacent linear pixel averages divided by the square root of two. For small projected windows, the tracer now directs up to three quarters of broad glossy samples at the glass. Wide panes retain a half share. Both proposals still contribute to the weight of every path.

On an M4 Pro at 48 × 48, four bounces and 64 samples, the fixed sample range gave these results. Cycles rows are medians of three seeds. Denoising was off.

| Renderer | Linear mean | Grain |
|---|---:|---:|
| MacPoly Metal, no window proposal | 0.006825 | 0.002569 |
| MacPoly Metal, half share | 0.006724 | 0.000868 |
| MacPoly Metal, projected share | 0.006720 | 0.000562 |
| Blender 5.3 Cycles CPU, default Filter Glossy | 0.005242 | 0.003695 |
| Blender 5.3 Cycles CPU, Filter Glossy off | 0.006684 | 0.003850 |

At 768 samples, changing just Filter Glossy from 1 to 0 moves the Cycles reference from 0.005219 to 0.006646. The default render still differs by about 29%. Compare the unfiltered reference when checking energy through the pane. MacPoly averages blocks of 16 samples and uses an HDR sky with a small dark disk outside the view through the pane. Cycles uses a box filter and a uniform world.

In the approximately one-second trials at 256 × 256, the previous Metal build rendered 256 samples in 1.087 s with grain 0.000427. The updated build rendered 352 in 0.989 s with grain 0.000227. Cycles CPU rendered 229 in 1.023 s with grain 0.001965 at default settings. Sample counts adapt to machine load. Use the fixed-sample results to judge the change in quality.

The live Metal viewport skips the widest denoising pass during camera-only motion and restores it as soon as the view settles. Shot previews and finals retain their normal filtering. After a graphics reset the renderer reduces work per command for the rest of that picture on adaptive and volume paths, preserving original sample numbers and fixed visibility bands for pass exports.

### Matching the camera and the sky

The paired comparison keeps the older box-filter and timing trials separate. For this test, both rooms have a uniform sky at 204/512 in linear RGB. The value survives MacPoly’s Radiance RGBE encoding exactly. The test checks every decoded texel. Cycles uses Blackman–Harris at width 1.5 to match the [calibrated camera](PARITY_GGX.md). Filter Glossy is a separate light-path setting. Both its factory value of 1 and the unfiltered value of 0 run at each Cycles seed.

Run these commands from the repository root on a ray-tracing Metal Mac. Use a new directory for each replay. The original Metal test also runs its existing energy and noise assertions.

```sh
mkdir -p .build
out=$(mktemp -d "$PWD/.build/window.XXXXXX")
xcodebuild build-for-testing -project MacPoly.xcodeproj -scheme MacPoly-Focused-MetalTests \
  -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/.build/DerivedData" -jobs 2
MACPOLY_WINDOW_CAPTURE="$out/metal.json" xcrun xctest \
  -XCTest PolyMetalTests.SkyAimTests/testGlossThroughGlassKeepsEnergyAndLowersGrain \
  .build/DerivedData/Build/Products/Debug/PolyMetalTests.xctest
/Applications/Blender.app/Contents/MacOS/Blender -b -t 2 --factory-startup --disable-autoexec \
  --python-exit-code 1 --python Scripts/Parity/window_gloss_blender.py -- "$out/cycles" --paired
python3 Scripts/Parity/window_gloss_compare.py "$out/cycles/report.json" "$out/metal.json"
python3 Scripts/Parity/window_gloss_tests.py
```

Both captures store all 48 × 48 linear RGB averages for each trial. The verifier recomputes mean and grain from those pixels. Each aimed Metal trial must fall within 0.00030 of the median unfiltered Cycles mean at 768 samples. The filtered reference is a negative control and must lie outside that tolerance. At 64 samples the aimed mean must also be within 8% of its unassisted counterpart and grain must be below 28% of unassisted grain. Exit 1 means a comparison failed and exit 2 means invalid input. A skipped Metal test leaves no candidate to compare.

On Blender 5.3.0 (`02f0899d78e3`), three 768-sample CPU trials gave a median linear mean of 0.006620 with Filter Glossy off and 0.005199 with it on. At identical seeds, enabling the filter reduced the mean by 21.18% to 21.48%. The difference persists after matching the camera and sky. The mean alone does not show where the light falls. The following checks compare full frames and individual light paths.

### Checking the pane independently of Cycles

The Debug CPU probe follows 4,096 samples at pixel (24, 24) in the same room. It records the roughness used at the glass, the incoming and outgoing directions, the path weight and the reflection probability. The pane has authored roughness 0.02. The CPU material floor raises it to 0.035, still below the smooth-interface cutoff of 0.04.

Of the 152 paths that went directly from the metallic wall to the pane, none broadened that lobe. Replacing the wall with a dielectric control broadened 105 of 120 hits. The calibrated CPU tracer raises the roughness floor after diffuse and volume events. The first glossy reflection here leaves it unchanged.

For 147 paths transmitted through both parallel faces, the test checked Snell’s law on entry and the Fresnel reflection probability at each interface for index 1.5. The outgoing ray must be parallel to the incoming ray. The two index-squared factors in the path weight must cancel. Fresnel still reduces expected transmitted light through the probability of taking each branch. These checks passed. They apply to the smooth, untinted slab model and do not establish the accuracy of every indirect path or a bug in Cycles.

Run the probe with the Debug bundle above. The second command saves an optional CPU capture using the same sample ranges as Metal, with two rows in flight. It takes several minutes. Reuse the earlier Metal and Cycles captures from the same fixture.

```sh
bundle=.build/DerivedData/Build/Products/Debug/PolyMetalTests.xctest
xcrun xctest -XCTest PolyMetalTests.SkyAimTests/testWindowRoughnessAfterGlossyAndDiffuseBounces "$bundle"
MACPOLY_WINDOW_CPU_CAPTURE="$out/cpu.json" xcrun xctest \
  -XCTest PolyMetalTests.SkyAimTests/testGlossThroughGlassCPUReference "$bundle"
python3 Scripts/Parity/window_gloss_compare.py "$out/cycles/report.json" "$out/metal.json" --cpu "$out/cpu.json"
```

### Full-frame results

For each renderer and sample count, the verifier averages three frames pixel by pixel, flipping the bottom-up Cycles capture into native film order. Relative RMSE divides the RMS pixel difference by the reference frame’s RMS, with no exposure adjustment. The table uses all 2,304 linear grayscale pixels. Mean and horizontal grain are medians of the three individual trials. These historical CPU frames predate the window proposal described below.

| Renderer | Samples | Mean | Grain | Relative RMSE vs Cycles off | Relative RMSE vs Cycles on |
|---|---:|---:|---:|---:|---:|
| MacPoly CPU | 64 | 0.006794 | 0.003897 | 43.48% | 60.96% |
| Metal, unassisted | 64 | 0.006710 | 0.002478 | 36.75% | 52.21% |
| Metal, aimed | 64 | 0.006731 | 0.000562 | 30.90% | 46.49% |
| MacPoly CPU | 768 | 0.006728 | 0.001086 | 12.75% | 33.12% |
| Metal, aimed | 768 | 0.006729 | 0.000152 | 8.91% | 30.98% |

At 768 samples the Metal and CPU median means differed by 0.016%. Their mean frames still differed by 9.38% relative RMSE with CPU as reference. Sampling noise contributes to these errors. The RMS distance of individual trials from their own mean frame was 0.000883 for MacPoly CPU, 0.000124 for Metal and 0.000817 for both Cycles settings. The report leaves this scatter visible and makes no noise subtraction.

Every CPU trial must meet the same 0.00030 energy and negative-control checks as aimed Metal. Each native 768-sample mean frame must also have lower absolute RMSE against unfiltered Cycles than against filtered Cycles. These are regression checks for this room. Matching the filtered look, convergence at higher sample counts, other materials and equal-quality render time remain open.

### Separating repeatable differences from sampling noise

Reuse the three paired reports above. The additional Cycles run renders the same unfiltered room at 8,192 samples for each of 24 new seeds (100–123). The verifier checks that the Blender build and controls match and rejects repeated captures. The holdout adds diagnostics only. All earlier pass criteria still apply.

```sh
/Applications/Blender.app/Contents/MacOS/Blender -b -t 2 --factory-startup --disable-autoexec \
  --python-exit-code 1 --python Scripts/Parity/window_gloss_blender.py -- "$out/holdout" --holdout
python3 Scripts/Parity/window_gloss_compare.py "$out/cycles/report.json" "$out/metal.json" \
  --cpu "$out/cpu.json" --holdout "$out/holdout/report.json"
```

The new reference averages 196,608 samples per pixel. The uncertainty of its brightness estimate uses the standard deviation of the 24 whole-frame means divided by √24. The pixel uncertainty uses the same calculation separately at each pixel and reports their RMS. Neighboring pixels need not be independent. All comparisons in this section use arithmetic means, with the original three 768-sample frames held fixed for each renderer.

For a separate repeatability check, subtract the even-seed reference average from the first trial and the odd-seed average from the last. The native ranges start at 192 and 1,728. The middle range shares 256-sample scrambling blocks with its neighbors, so it contributes only to the three-trial comparison. Given the two residual images A and B, the MSE of their average equals the mean square of (A − B)/2 plus the mean of A × B. Independent zero-mean sampling errors cancel in expectation in that product. Subtracting the product of the two frame means isolates repeatable spatial differences. Both estimates can be negative in finite samples. A single pair cannot bound a small spatial bias.

On Blender 5.3.0 (`02f0899d78e3`), the reference mean was **0.00664174**, with a standard error of 0.00000103. Individual seed means spanned 0.00663343–0.00665407. The RMS pixel standard error was 0.00005880. All six native trial means were higher than every reference seed mean. The lowest native result was 0.00671806. This is a repeatable difference in returned light on this fixture. The uncertainty estimates describe the Cycles reference alone.

| Three 768-sample frames | Mean | Mean difference | Relative image RMSE vs holdout | RMS departure from square symmetry |
|---|---:|---:|---:|---:|
| Unfiltered Cycles | 0.00662698 | −0.22% | 8.81% | 0.000539 |
| Metal, aimed | 0.00672912 | +1.32% | 2.07% | 0.000082 |
| MacPoly CPU | 0.00673104 | +1.34% | 9.64% | 0.000588 |

The square room, isotropic wall, centered orthographic film and uniform sky predict equal light at reflected and quarter-turned pixels. The final column measures each frame average against its own symmetry-group average, independently of Blender. The holdout itself departs from symmetry by 0.000056 RMS. Asymmetry can arise from noise or directional error. A uniform brightness offset preserves the symmetry.

With Metal frames unchanged, replacing the three unfiltered Cycles trials with the holdout reduced relative RMSE from 8.91% to 2.07%. The original Cycles frames themselves differ from the holdout by 8.81%. Most of the earlier Metal discrepancy is consistent with reference noise. In the two-trial Metal check, the mean residual product was 7.48 × 10⁻⁹, of which the brightness product contributed 7.98 × 10⁻⁹. The remaining −4.98 × 10⁻¹⁰ gives no positive evidence of a repeating spatial pattern. The noisier CPU comparison returned a centered product of 3.84 × 10⁻⁸, versus 1.45 × 10⁻⁸ in the same-engine Cycles control. Resolving small spatial effects requires more independent native trials. These measurements do not identify which engine better approximates the physical scene.

### Does the wall conserve energy?

A white furnace replaces the room with uniform unit illumination and a perfectly reflecting white metal. Multiple scattering should return unit radiance at every view angle. This check needs no Blender reference, GPU or scene render. From a trusted checkout on macOS with Swift and Python 3, run

```sh
mkdir -p .build
python3 Scripts/Parity/window_energy.py > .build/windowEnergy.json
python3 Scripts/Parity/window_energy_tests.py
```

The probe interprets the checked-out `CalibratedGloss.directionalFit` and metal compensation expressions from `CPUPathTracer.swift` with Swift Float inputs. It checks that the Metal source appears in its embedded copy. It does not execute the Metal kernel. A changed Swift source layout may require updating the probe.

The independent reference integrates the unit-Fresnel isotropic GGX reflection term with height-correlated Smith masking. For view cosine μ and α equal to squared roughness, the single-scatter energy E(μ) is the outgoing-hemisphere integral of D × G₂ / (4μ) over solid angle. The cosine average A integrates 2μE(μ) from zero to one. The reference evaluates azimuth analytically and applies Gauss–Legendre quadrature across the mirror lobe. Doubling the order from 64 to 128 changed the grid energies by at most 1.89 × 10⁻¹⁰. The tests independently integrate azimuth at selected angles and verify the fully rough solution E(μ) = 1 − μ ln(1 + 1/μ). The numerical convergence check is separate from the renderer errors reported below.

| Roughness | View cosine | White furnace return | Error vs unit radiance |
|---:|---:|---:|---:|
| 0.14 | 0.01 | 1.044459 | +4.45% |
| 0.65 | 1.00 | 1.025517 | +2.55% |
| 1.00 | 1.00 | 0.933136 | −6.69% |

The first and last rows are the extrema among 64 sampled combinations at revision `b566fa844`. The middle row uses the window wall’s roughness and orthographic viewing direction. At that point the original fit estimated E = 0.745588 and A = 0.777841. Integration gives E = 0.764613 and A = 0.756720.

For the actual 0.45 gray metal, keep MacPoly’s Schlick average tint T = 0.45 + 0.55/21 and repeated-scattering gain 1 + T A (1/E − 1) / (1 − T (1 − A)). Substituting the integrated energies gives a gain of 1.125467. The gain of 1.141342 at `b566fa844` was **1.41% higher**. This could explain much of the +1.32% Metal and +1.34% CPU differences observed above. It isolates the first wall reflection. The gray gain still depends on MacPoly’s scattering model, and the furnace check says nothing about refraction at the pane or the full path distribution. The sign change across the grid argues against a global exposure adjustment.

### Offline lookup table experiment

Run the candidate with Python 3 alone. It compares against the scalar fit from `b566fa844` evaluated in double precision. It leaves the application and renderer unchanged.

```sh
mkdir -p .build
python3 Scripts/Parity/window_energy_lut.py > .build/windowEnergyLut.json
python3 Scripts/Parity/window_energy_lut_tests.py
```

The candidate stores 25 × 25 values of E and 25 averages A as unsigned normalized 16-bit integers, totaling 1,300 bytes. For roughness r and α = r², the coordinates are (r − 0.04)/0.96 and √((1 + α)μ/(μ + α)). This places more angle samples near grazing for sharper reflections. The lookup simulates Float32 bilinear interpolation of E and linear interpolation of A. The white furnace return is the independently integrated E divided by the estimated E. The gray gain uses the same 0.45 metal as above.

The fixed off-grid sweep uses 124 roughness strata from 0.05 to 1 and equal numbers of linear and logarithmic cosine samples. A separate boundary sweep includes exact grazing and normal incidence at roughness 0.04, 0.05, 0.65 and 1. Errors below are measured on these samples. The JSON stores fractions.

| Metric | Original fit | Candidate |
|---|---:|---:|
| Peak absolute furnace error, 20,832 off-grid pairs | 6.357% | 0.197% |
| RMS furnace error, same pairs | 1.664% | 0.061% |
| Peak absolute furnace error, 2,056 boundary pairs | 6.686% | 0.178% |
| Window wall relative gain error | +1.4105% | +0.0232% |

The report keeps 2,016 additional off-grid pairs below 0.05 separate. Metal floors the opaque sampling width α at 0.0025. The CPU uses α = r² between roughness 0.04 and 0.05 and treats reflection as ideal below 0.04. The continuous GGX integral alone cannot establish agreement in that region. This offline experiment measures interpolation accuracy in isolation.

### GGX energy correction in the renderer

The table now follows each opaque lobe’s sampled width. The CPU uses it from roughness 0.04 and preserves the previous fit below that boundary, where it samples a single mirror direction. The Metal path tracer uses max(r, 0.05) to match its minimum α of 0.0025. The live shader follows the Metal path tracer. Neither the sampling widths nor the effective Fresnel cosine changed. Below 0.05 the CPU and Metal can still sample different directions for the same input.

Run `python3 Scripts/Parity/window_energy_codegen.py` to check all three tables and both embedded shader copies against the integrated data. Add `--write` to regenerate them after editing the generator or Metal sources. The Swift probe checks 105 pairs against the table and the retained mirror fit.

The earlier correction at `3283f2b5d` kept the old fit through roughness 0.05 and blended into the table by 0.06. At 0.05 the independent white furnace check measured the following signed errors in the Swift compensation.

| View cosine | Single-scatter energy | Earlier error | Corrected error |
|---:|---:|---:|---:|
| 0.001 | 0.930583 | +5.0843% | +0.0020% |
| 0.005 | 0.913619 | +0.3274% | −0.1217% |
| 0.010 | 0.964548 | +1.2262% | +0.0848% |

`testSharpSwiftFurnace` sweeps 17 roughnesses from 0.04 through 0.06 and 130 view cosines including zero, one and logarithmically spaced values down to 0.00001. Across those 2,210 pairs the peak absolute error fell from **5.304% to 0.179%**. At seven sharp angles, direct quadrature with 512 samples per axis agrees with the azimuthally reduced integral to within 10⁻⁹. This checks one isotropic reflection and excludes the CPU mirror path below 0.04.

Across the full 64-pair furnace grid the largest absolute error was **0.164%**. At the window wall, white returned 1.000522 and gray gain was **1.125728** (+0.0232% against the same model with integrated energies). A scene replay is needed to assess the complete light path.

### Matched window renders with the correction

The same 48 × 48 window scene used three new 768-sample frames on each MacPoly backend, with the same sample ranges, sky, glass, and denoising settings as the earlier captures. The reference remained the 24 independent unfiltered Cycles seeds above. Each row compares the average of three frames to that 196,608-sample reference.

| Backend | Mean before | Mean after | Brightness error before → after | Relative image RMSE before → after |
| --- | ---: | ---: | ---: | ---: |
| Metal, aimed | 0.00672912 | 0.00663706 | +1.316% → −0.070% | 2.066% → 1.582% |
| MacPoly CPU | 0.00673104 | 0.00663868 | +1.344% → −0.046% | 9.642% → 9.491% |

These captures used the renderer sources from `85d39a232`. Run the paired capture commands above with fresh output paths and pass both new reports to the holdout comparison. The mean brightness difference shrank on both backends. Pixel noise remains substantial in the CPU result. This fixture does not establish convergence of other materials or a match to the default filtered Cycles image.

Calibrated lighting and realistic surfaces now use new checkpoint identities for stills and shutter samples. Previous tiles in those modes remain on disk and cannot be resumed with the new weights. Unchanged legacy lighting keeps its identity. The tile tests seed old checkpoints with a distinct color and verify replacement and subsequent reuse. The embedded shader test compares both live and final Metal energy functions to Swift at the Metal sampling width for 192 pairs of roughness and viewing angle, including the minimum width and its neighbors.


### CPU sampling through a clear pane

The CPU path tracer and Metal now select the same largest eligible clear pane. CPU rays use world coordinates. Metal uses camera-relative coordinates. This changes sampling automatically for calibrated or realistic CPU reflections with full sky lighting and positive ambient intensity. An indirect clamp keeps the previous CPU sampling distribution because that limit is nonlinear in the path weight.

The CPU draws a mixture of GGX visible normals and uniform points on the pane. At least 25% of draws stay with the surface distribution. Sharp lobes with α ≤ 0.04 stay entirely with it. On either kind of draw the integrator multiplies the original contribution by p / ((1 − w)p + wq), where p is the GGX direction density, w is the pane probability and q is distance squared divided by area and the absolute projected cosine. The pane density is zero for directions that miss its rectangle. Occluders and refraction still determine how much light reaches the wall.

Survival accounts for small weights caused by dense sampling of distant panes. The CPU tests include a pane 100 metres away, a rotated rectangle with known solid-angle density, rays pointing away, the sharp-lobe exclusion and a paired 256-sample crop with and without the proposal. The glass probe checked 2,837 paths transmitted through both faces in the new metallic-wall run. Still and shutter checkpoints distinguish affected CPU renders from the earlier estimator.

The capture and comparison commands above accept both historical CPU reports and the new reports marked `windowProposal`. All six rows must agree on the flag. The same 24-seed unfiltered Cycles holdout, native sample ranges and 48 × 48 resolution are used below. Grain is the median over three native frames. Relative image RMSE compares the average frame with the holdout.

| Measurement | Before CPU window sampling | After |
|---|---:|---:|
| CPU grain at 64 samples | 0.0038684 | 0.0005088 |
| CPU grain at 768 samples | 0.0010738 | 0.0001564 |
| CPU brightness error at 768 samples | -0.046% | +0.028% |
| CPU relative image RMSE at 768 samples | 9.491% | 1.597% |
| Metal brightness error at 768 samples | -0.070% | -0.070% |
| Metal relative image RMSE at 768 samples | 1.582% | 1.582% |

These are equal-sample comparisons. Extra paths survive through glass, so a fixed render-time comparison may give different results. The measurements cover a rough metal wall, one clear pane and a uniform sky. CPU diffuse paths still use their original sampler.

### CPU window renders at the same deadline

The CPU tracer now tests each placement’s world bounds before transforming a ray into a shared mesh. Oblique rays test three slabs together. Parallel rays retain an explicit on-plane check. When two slab endpoints round apart by a small amount, the CPU rechecks the interval with direct division. Triangles still apply the exact near and far limits. The integrator skips area-light scoring when there are no panels and avoids the opaque reflection fit for fully transmissive glass without explicit lamps.

The independent ray tests compare hits with six box planes. A separate two-box test targets a scaled face at exactly t = 100 and its grazing edge. The first optimization missed both because world-space reciprocals rounded the entry up. The corrected traversal finds them and rejects the face at the previous representable far limit.

To compare with the earlier CPU path, build the tracked `MacPoly-Focused-MetalTests` scheme for testing in Debug in two checkouts. Use `4f4ea6a68` with only the updated `Tests/PolyMetalTests/SkyAimTests.swift` timing harness for the baseline. Keep each checkout’s `.build/DerivedData` separate. Use the 24-seed holdout from above and a fresh results directory.

```sh
bundle=.build/DerivedData/Build/Products/Debug/PolyMetalTests.xctest
python3 -B Scripts/Parity/window_budget_tests.py
python3 -B Scripts/Parity/window_budget.py "$baseline/$bundle" "$bundle" \
  "$out/holdout/report.json" "$out/window-budget" --seconds 12
```

Each trial warms up once and then renders full 48 × 48 frames in blocks of eight samples per pixel, two rows at a time. The measured time includes preparation and tracing. It excludes writing the report. The first block past the deadline is recorded and excluded. The order alternates between baseline first and candidate first. The verifier rejects any mismatch in an overlapping block’s linear RGB average at any pixel.

| First sample | Before spp | After spp | Before relative RMSE | After relative RMSE |
|---:|---:|---:|---:|---:|
| 0 | 80 | 88 | 6.96% | 6.58% |
| 65536 | 80 | 80 | 7.01% | 7.01% |
| 131072 | 56 | 96 | 8.25% | 6.25% |
| 196608 | 88 | 96 | 6.83% | 6.48% |

On an M4 Pro, all 87,552 overlapping pixel averages agreed exactly. At the same sample count the median of the four paired throughput ratios was 1.110. At 12 seconds the medians were 80 and 92 samples per pixel, grain 0.000464 and 0.000432, and relative image RMSE 6.98% and 6.53% against the same Cycles holdout. Concurrent CPU tests affected wall time, especially in the third pair. The measurements apply to this Debug CPU fixture only. Per-channel equality, optimized builds and GPU throughput require separate checks.

The M1 mini repeated the same 48 × 48 room at a fixed 64 samples per pixel, with two rows in flight. Each arm64 Debug build ran one warmup and nine measurements cycling through starts 0, 64 and 128. From `4f4ea6a68` to `aa250e046`, median frame time fell from 6.314 to 5.430 seconds (14.0%). Median tracing time fell from 5.761 to 4.877 seconds. Preparation took 0.551 and 0.552 seconds respectively. All 6,912 saved mean RGB intensities agreed exactly.

### Measuring Release CPU and Metal performance

Use the tracked scheme to build the production libraries. The standalone probe uses their public interfaces. Release has Swift whole-module optimization (`-O`), C++ optimization level 3 and testability disabled. The Metal path requires a device with ray tracing and fails if one is unavailable. Run the comparison on a Mac with the 24-seed Cycles reference described above. Use a fresh output directory.

```sh
xcodebuild build -project MacPoly.xcodeproj -scheme MacPoly-Focused-MetalTests \
  -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$PWD/.build/DerivedData" -jobs 3
prod="$PWD/.build/DerivedData/Build/Products/Release"
xcrun swiftc -swift-version 6 -O -parse-as-library -target arm64-apple-macos15.0 \
  -I "$prod" -L "$prod" -I Sources/PolyGeometry/include Scripts/Parity/window_release.swift \
  -lPolyMetal -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz \
  -framework Metal -framework MetalKit -framework SceneKit -framework ModelIO -o .build/window-release
python3 -B Scripts/Parity/window_release_tests.py
python3 -B Scripts/Parity/window_release.py .build/window-release \
  "$out/holdout/report.json" "$out/release" --seconds 2
.build/window-release metal 256 0 0 "$out/metal-256.json"
.build/window-release cpu2 48 0 0 "$out/rows-48.json"
```

The executable arguments are the engine, square image width, deadline in seconds, first sample and a new JSON path. A zero deadline requests three consecutive 64-sample frames. Each process warms up with a complete 64-sample frame. The timer covers scene preparation for each render call, tracing, readback, pixel checks and summation. It excludes setup of the test room, the warmup, final scaling and file output.

The main comparison uses full frames in 16-sample blocks on both engines with denoising off. Four paired trials alternate order and start at samples 0, 65,536, 131,072 and 196,608. The sequences are disjoint but can be correlated. The first block beyond the deadline is excluded. Each frame must meet the existing 0.00030 absolute light tolerance. The report includes local grain, error against the Cycles reference and departure from the room’s reflection and rotation symmetries. The last check is independent of Blender.

Use `--baseline` with an earlier CPU binary compiled with the same probe to check all three linear channels at each matched pixel. Timed frames can contain different numbers of samples. The separate `cpu2` control renders 64 samples at once in two-row crops, repeating scene preparation for each crop. Compare this mode only with other two-row captures.

For two Release Metal builds, use the same Swift probe on each revision. Keep each executable in its own directory with no shader override.

```sh
python3 -B Scripts/Parity/window_release.py .build/window-release \
  "$out/holdout/report.json" "$out/paired-metal" --seconds 2 \
  --previous-metal "$previous/window-release"
```

The paired run checks the GPU name and both binary hashes. It rejects repeated fixed-work images, altered sample ranges and any linear RGB difference across the 12 matched 48 × 48 frames. The reported speedup is the median of four paired ratios of previous time to current time. For equal time, compare the median sample count, relative RMSE against the Cycles holdout, symmetry and mean light. Only whole blocks completed by the deadline count. This scene measures a small room with a glass pane. Report full-frame timings separately.

To repeat the wider comparison, add `--baseline PATH_TO_EARLIER_PROBE --debug-metal PATH_TO_DEBUG_PROBE` to the Python command. Build the earlier executable with this same Swift probe and the earlier PolyMetal sources. Build the Debug control with the same command against the Debug libraries. The comparison requires exact RGB agreement between the two CPU binaries and between the two Metal hosts at 64 samples per pixel. It also checks that the GPU stays the same across all trials.

#### Grazing light at the frame

The first 256 × 256 comparison caught three darker pixels out of 786,432. At 48 × 48 the images agreed. Each difference came from one path where a ray just cleared the window after leaving the glass. The earlier CPU optimization treated narrowly separated intervals as overlapping. A rounded triangle calculation could then report a hit on the frame. The replacement repeats only ambiguous interval tests using direct division of the local distances by the direction components. This avoids rounding the reciprocal before multiplication. Recomputing in Double from an already rounded local ray could exclude an exact endpoint on a scaled object. The regression suite also covers exact near, far and grazing hits at four and five units after a threefold scale.

| Pixel | Sample | Clearance from the frame in scene units |
|---|---:|---:|
| (130, 55) | 65,579 | 2.14 × 10⁻⁹ |
| (88, 58) | 131,125 | 1.21 × 10⁻¹⁰ |
| (210, 244) | 196,729 | 1.53 × 10⁻⁹ |

The independent test calculates the position at the back plane using the original Float dimensions promoted to Double. All three paths miss. Moving each origin a millionth of a unit toward its frame produces a hit. The existing exact-distance and edge hits remain in the suite. These fixtures test finite precision at a specific scale.

#### Independent Apple silicon measurements

On `59b3881a7`, before the precision correction, the M1 mini measured a median 171.68 ms for a 48 × 48 frame at 64 samples per pixel with two CPU rows in flight. Nine measurements ranged from 171.21 to 183.29 ms. Its 6,912 mean RGB intensities matched the earlier Debug capture exactly. On the M1 Pro the Release Metal medians at 64 samples per pixel were 28.04 ms for 48 × 48 and 278.26 ms for 256 × 256, with three measurements at each size. Four two-second runs at 48 × 48 completed 4,416 to 4,432 samples per pixel. The largest brightness deviation from 0.00664636 was 0.00001771. The ray correction changes CPU traversal only.

#### M4 Pro after the frame correction

The CPU comparator uses the pre-optimization PolyMetal sources at `4f4ea6a68` built with Swift `-O -whole-module-optimization` and the current Release dependencies. The corrected build uses the tracked Release scheme. Each fixed-work median covers twelve warm frames. The two-second columns give medians over four trials at 48 × 48. Relative image RMSE uses the mean of 24 unfiltered Cycles images at 8,192 samples per pixel each.

| Renderer | 48 × 48 at 64 spp | 256 × 256 at 64 spp | Samples per pixel in 2 s | Relative image RMSE |
|---|---:|---:|---:|---:|
| Earlier CPU | 31.76 ms | 842.49 ms | 3,960 | 1.325% |
| Corrected CPU | 25.75 ms | 750.79 ms | 4,664 | 1.273% |
| Release Metal | 19.17 ms | 152.16 ms | 5,328 | 1.259% |
| Debug Metal host | — | 294.69 ms | — | — |

The corrected CPU delivered 17.8% more samples in the two-second trial by median count. The fixed-work CPU images matched the earlier implementation exactly across 814,080 pixels at both sizes combined. Both Metal hosts also matched each other exactly across 786,432 pixels. These are within-engine comparisons. The GPU shader stayed unchanged.

Other tests were running. At 256 × 256 the corrected CPU ranged from 667 to 1,155 ms and lost one of four paired comparisons. Release Metal ranged from 119 to 209 ms. The measurements cover this room, sampling plan and machine only. The Cycles reference has residual noise, so small differences in error do not establish which renderer is more accurate.

### What changes when the window is open

On `6703d10b9` the M4 Pro rendered a second set of controls in Release. Each number below is the mean of four 48 × 48 frames at 2,048 samples per pixel, four bounces and no denoising. All use the same 204/512 sky. Each pair uses the same sample starts within one renderer. Removing the glass also removes the window sampling proposal in MacPoly, so the comparison measures expected light. It cannot isolate the cost of tracing glass.

| Renderer | Open aperture | With pane | Light retained |
|---|---:|---:|---:|
| MacPoly CPU | 0.007175 | 0.006642 | 92.57% |
| MacPoly Metal | 0.007175 | 0.006640 | 92.54% |
| Cycles 5.3.0, Filter Glossy 0 | 0.007174 | 0.006646 | 92.64% |
| Cycles 5.3.0, Filter Glossy 0.5 | 0.007174 | 0.006144 | 85.65% |
| Cycles 5.3.0, Filter Glossy 1 | 0.007174 | 0.005226 | 72.86% |

At normal incidence, an air–glass interface with refractive index 1.5 reflects ((1.5 − 1) / (1.5 + 1))² = 0.04 of incident energy. A single crossing through both surfaces retains 0.96² = 92.16%. This estimate ignores internal reflections, oblique incidence, the aperture and slight roughness. It supplies a separate sanity check with a two percentage point tolerance. The absolute 0.00030 unfiltered light check still applies independently to every native image.

Changing only Filter Glossy from 0 to 1 reduced pane light by 21.36% relative to unfiltered Cycles. The open means moved by less than 0.003%. The CPU result is 27.08% brighter than the default Cycles result, using the default as denominator. These matched controls explain the earlier roughly 29% difference without adjusting the native light transport to match the filter. The experiment makes no claim that the filter is defective.

Use the Release probe built above. The final optional argument requests the four fixed-work frames. The Cycles companion uses seeds 200–203 and the Blackman-Harris filter at width 1.5.

```sh
control=$(mktemp -d "$PWD/.build/pane.XXXXXX")
/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup -t 3 \
  --python-exit-code 1 --python Scripts/Parity/window_filter_blender.py -- "$control/filter"
for engine in cpu metal; do
  for pane in glass open; do
    .build/window-release "$engine" 48 0 262144 "$control/$engine-$pane.json" "$pane"
  done
done
python3 -B Scripts/Parity/window_filter.py "$control"
```

### Repeatable production frames

Build the MacPolyCLI scheme in Release. The probe needs FFmpeg for independent PNG decoding. It opens the tracked examples read-only and writes each run to a fresh directory. Use the same Xcode destination and DerivedData path as above.

```sh
python3 -B Scripts/Parity/production_frames_tests.py
frames=$(mktemp -d "$PWD/.build/frames.XXXXXX")
for scene in CinematicWatchMacro MidCenturyLounge HypercarStudioReveal P10-Solstice; do
  python3 -B Scripts/Parity/production_frames.py .build/DerivedData/Build/Products/Release/macpoly \
    "$frames/$scene" "$scene"
done
```

Each run renders frame zero with four samples per pixel, four bounces, 256-pixel tiles and denoising disabled. It verifies the requested size, source identity, output receipt, completed tiles and a nonuniform image. A second grid of 64-pixel tiles must reproduce the exact center region at (923, 497), size 97 × 89, doubled in each dimension at 4K. A third run must reuse all checkpoints and reproduce every RGBA byte. Three further pairs alternate resolution order in fresh processes and compare full decoded images against the initial frame. Median wall time includes CLI startup, project loading, tracing, readback and PNG output. It excludes the initial full frame, crop runs and independent decoding. Four samples are a throughput and repeatability test. A final-quality image needs additional sampling.

#### Defects exposed by the scenes

- The P10 Solstice color transform used crop-relative coordinates for dithering. A 36 × 29 crop starting at (13, 7) on a 64 × 48 CPU render changed 1,006 of 4,176 decoded channels by one level each. After using the film position, CPU and Metal matched the full image on both fresh and resumed renders. The test also covers negative coordinates in overscan.
- The Metal timer included the final display conversion and effects in denoising time. It now counts just filter work. The unfiltered delivery check requires zero denoising time.
- The original Hypercar had 576 pairs of coincident rim quads on a mesh shared by four wheels. The two windings can triangulate along opposite diagonals. Adding camera translation before subtracting triangle vertices changed the plane classification of small faces. Three wheels missed 437 overlapping triangles in all. Across three earlier repeats per resolution, 33 pixel comparisons differed, by as much as 64 code values. Direct and reflected ray checks traced them to the rim. Transforming local edges as vectors keeps translation out of the normal calculation and detects all 9,216 overlapping rim triangles. The original overlap remains covered by the synthetic regression and the historical package below. Stale Metal tile, shutter, sequence and delivery checkpoints must be rendered again.

#### Hypercar wheel geometry

Use `python3 -B Scripts/Parity/hypercar_wheels.py` to check the packaged transforms and material slots against the generator. The wheel and rotor meshes turn about local Y. Applying the spoke angles about X instead put the discs across the hubs and angled the tires away from the body. All four local Y axes now face out along the car’s X axis. The front calipers face rearward and the rear calipers face forward. The generated meshes have at least 10.64 mm of undertray clearance and a 1 mm gap from rotor to caliper. The rim uses one double-sided surface. Clearance and duplicate-face checks use the generated vertices, while the delivery test checks the saved document hash.

The 4K reflection measurements below, including the pixel at (1880, 1439), used the original geometry. Keep those comparisons on the same document. The previous hash starts with `b11332d3c355` and the corrected one with `78bce18c1a7d`. To reproduce the earlier scene without replacing the working example, use a fresh directory and pass the extracted package to `render-tiles`.

```sh
old=$(mktemp -d "$PWD/.build/hypercar-old.XXXXXX")
git archive ff247d773 Examples/HypercarStudioReveal.macpoly | tar -xf - -C "$old"
.build/DerivedData/Build/Products/Release/macpoly validate "$old/Examples/HypercarStudioReveal.macpoly" --json
```

#### Checking filtered reflections

The Metal filter fits color to local surface guides. The center contributes unit weight with zero guide offsets. Its remaining weight after elimination must therefore be at least one. Each regularized predictor must also retain at least its diagonal regularization. Half-precision accumulation can violate these bounds for correlated guides. An invalid fit now uses the weighted neighborhood mean for that sample half. Both kernels have a constant-light regression. The bright-lamp test still requires a real 20,000-unit source to survive.

Use Blender's Python for OpenEXR and NumPy. The optional original package comes from the preceding archive command. The comparison renders linear RGB without a display transform, using a 192 × 144 crop from each 1600 × 900 frame. Two raw 1,024-sample blocks starting at 8,192 and 16,384 form a reference independent of the tested samples. Each filtered crop must reduce RMS error against that estimate compared with its own raw crop. The estimate still contains sampling noise and does not establish physical correctness or equivalence to Cycles.

```sh
py=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
"$py" -B Scripts/Parity/production_denoise.py .build/DerivedData/Build/Products/Release/macpoly \
  .build/production-denoise --original "$old/Examples/HypercarStudioReveal.macpoly"
```

On the original Hypercar, the M4 Pro produced a channel above 2,061 in the filtered hub crop at 192 samples starting at zero. The raw peak was 4.343. With the corrected filter the peak is 4.058. On the current scenes the measured linear RGB errors were as follows.

| Scene | Samples | Start | Raw RMSE | Filtered RMSE |
|---|---:|---:|---:|---:|
| Hypercar | 32 | 0 | 0.11358 | 0.04370 |
| Hypercar | 192 | 0 | 0.04714 | 0.02783 |
| Hypercar | 192 | 4096 | 0.04616 | 0.02764 |
| Watch | 32 | 0 | 0.11308 | 0.04186 |
| Watch | 192 | 0 | 0.04908 | 0.02990 |
| Watch | 192 | 4096 | 0.04931 | 0.02777 |

Filtered Metal tiles, affected shutter accumulations and denoised sequence and delivery sources invalidate older cached results. Raw tracing keeps its previous revision.

#### Independent M1 checks

Both Macs used `6703d10b9`, before the corrections above, on CinematicWatchMacro. The M1 mini CPU rendered the 480 × 270 frame in 0.673 s with 256-pixel tiles and 0.727 s with 64-pixel tiles, measured inside the renderer. Both the full frame and the 1080p crop matched decoded M4 Pro CPU output byte for byte. All four resumed crop tiles were reused. The M1 Pro Metal wall times were 6.28 s at 1080p and 6.46 s at 4K. The 1080p first tile alone took 2.392 s, compared with 0.081 s at 4K. These are single launches with different startup costs. Its 8,633-pixel crop exactly matched its own full image. Cross-device GPU byte equality is not required or claimed.

#### Color-managed CPU output

When a CPU tile uses both a film color profile and denoising, the filter now passes premultiplied linear pixels to the display transform. The old path applied the transform to unfiltered pixels. EXR beauty and the individual passes still retain their original linear data. The extra display plane costs 16 bytes per pixel in memory and in the checkpoint payload for those tiles. Their checkpoint key has changed. Ordinary CPU and unfiltered tile formats remain compatible.

The regression calculates the display result separately from raw pixel colors, object IDs, normals, depth and coverage. It checks the profile, crop offsets, transparency, EXR planes, six resumed tiles and refusal when the extra plane would exceed the memory budget. The combined Debug CLI also reproduced a denoised Solstice crop exactly after checkpoint recovery.

#### M4 Pro Release results at `63495f521`

All 24 full-frame repeats matched, covering 124,416,000 decoded pixels. All eight crops and eight checkpoint restarts matched their respective original frames. Forty tiles completed at 1080p and 135 at 4K. No render reported a warning or retry. The table shows wall-time medians with the range of three launches in parentheses. A separate older regression suite was active on the same machine. These are scene-specific measurements under load.

| Scene | 1920 × 1080 | 3840 × 2160 |
|---|---:|---:|
| Hypercar Studio Reveal | 0.74 s (0.74–0.75) | 2.52 s (2.50–2.54) |
| Cinematic Watch Macro | 0.66 s (0.65–0.66) | 2.16 s (2.15–2.17) |
| Mid-Century Lounge | 1.04 s (1.01–1.09) | 3.65 s (3.51–3.73) |
| P10 Solstice | 1.17 s (0.96–1.19) | 3.66 s (3.58–3.94) |

The later CPU display-plane change is covered by the focused Debug checks above. These Metal measurements were taken before that change. Exact repetition tests stability within a renderer and device. The four production frames do not have matched Cycles references.

#### Hypercar repeat investigation at `480fcdabd`

The two M1 Macs exposed variation that the M4 Pro checks missed. All three used the same Release source. The M1 Pro and M4 Pro passed the crop and checkpoint checks at both sizes. These timings include process launch. The machines had different loads, so use the times as observations on each machine.

| Metal GPU | Resolution | Median repeat time | Exact repeats |
| --- | --- | ---: | ---: |
| M1 mini | 1920 × 1080 | 4.02 s | 2 of 3 |
| M1 Pro | 1920 × 1080 | 2.12 s | 1 of 3 |
| M1 Pro | 3840 × 2160 | 7.63 s | 0 of 3 |
| M4 Pro | 1920 × 1080 | 1.07 s | 3 of 3 |
| M4 Pro | 3840 × 2160 | 3.08 s | 3 of 3 |

The M1 Pro used ImageIO for RGBA decoding. The initial check stopped on a mismatch. A separate diagnostic run recorded all six repeats and retained each failure. One or two pixels changed per failing frame. Maximum channel differences reached 4 levels at 1080p and 6 at 4K. The updated [driver](../Scripts/Parity/production_frames.py) still stops at the first mismatch, saving the change count, largest channel difference, inclusive bounds and up to eight decoded RGBA pairs in a `*-diff.json` file.

Both M1 machines changed pixel (1212, 295) at 1080p. On the mini, twelve fresh launches per single-sample index isolated the difference to index 2. Five gave opaque black and seven gave (57, 59, 64, 255). The other three indices were stable. On the M1 Pro, ten four-sample EXR launches split evenly into two groups. Only that pixel varied. Its normal, position and linear lighting passes changed before display conversion. Twelve single-sample M4 Pro launches were identical across every EXR channel.

To isolate that pixel, render fresh crops without checkpoints and inspect (188, 39) from the top left. Compare floats before display conversion. Repeat without `--passes` and use PNG for the display check.

```sh
dir=$(mktemp -d "$PWD/.build/hypercar-tile.XXXXXX")
for i in {1..12}; do
  .build/DerivedData/Build/Products/Release/macpoly render-tiles Examples/HypercarStudioReveal.macpoly \
    --engine metal --frame 0 --width 1920 --height 1080 --tile-size 256 --crop 1024,256,256,256 \
    --spp 1 --sample-start 2 --bounces 4 --no-denoise --passes --output "$dir/$i.exr" --json > "$dir/$i.json"
done
```

#### Rear-wing silhouette

The [CPU check](../Scripts/Parity/wing.swift) intersects two RearWing triangles in both primitive orders. For the reconstructed Float camera direction, the ray enters triangle 1986 at 7.8143820004 m and exits triangle 1915 at 7.8143826041 m. The Float depths are adjacent. The two triangles share edge positions but use separate vertex records for their normals. They have no overlapping area, so marking them as coincident layers would be incorrect.

The M1 Pro reported exactly 7.81438160 m and object 25 for both outcomes at sample 2. The lit normal agreed with the entry normal and the black normal with the reversed exit normal. In a separate two-triangle Metal test with 25 nearby rays, reversing primitive order changed the winning triangle for two rays with equal reported depths. Both candidates were available to a non-opaque intersection query.

An independent Double pinhole projection just clears the wing, as does an adjacent Float direction. On the M4 Pro this sample consistently saw the studio wall, object 16, at 15.663536 m. Tests must preserve misses and must avoid imposing one device's coverage on the other. For a ray that hits both faces, the first surface of a closed, outward-wound solid is its entry face.

Run the checks with a Release CLI and FFmpeg. The second command compares every RGBA byte in the tile across 31 fresh processes, including the first capture. A failure records the full-frame coordinates and values at the target pixel.

```sh
xcrun swift Scripts/Parity/wing.swift
python3 -B Scripts/Parity/production_frames.py .build/DerivedData/Build/Products/Release/macpoly \
  .build/hypercar-edge HypercarStudioReveal --hypercar-edge --repeats 30
```


The Metal row and wavefront paths resolve this case on the first camera hit. The candidate must be in the same instance and submesh, have the same Float depth bits, share the reversed edge by position, and face the incoming ray. Both hits must be close to that edge (opposite barycentric weight at most 0.001). The four-ULP query margin only finds candidates. A one-ULP depth difference disqualifies the replacement. The initial camera fix skipped marked overlaps, rays that had passed through a surface or portal, and later bounces. New Metal checkpoint revisions invalidate tiles using the old rule.

#### Release checks for the camera edge change

The M1 tests used isolated builds of `480fcdabd` plus the shader prototype. The final source also excludes row-kernel portal crossings and updates checkpoint revisions. The M1 runs used fresh processes without portals or checkpoint reuse. All times below are wall seconds for HypercarStudioReveal, four samples and four bounces, with denoising disabled.

| GPU | Size | Original median | Prototype median | Exact repeats with prototype |
|---|---|---:|---:|---:|
| M1 mini | 1920 × 1080 | 3.913 | 3.882 | 3 of 3 |
| M1 Pro | 1920 × 1080 | 2.120 | 2.134 | 3 of 3 |
| M1 Pro | 3840 × 2160 | 7.628 | 7.559 | 0 of 3 |

Both M1 GPUs kept the lit entry in 12 fresh sample-2 crops each. On the M1 Pro all 53 EXR channels repeated exactly. On the mini all RGBA bytes repeated, including (57, 59, 64, 255) at the target. Compared with the original mini frames, two other pixels changed consistently. Single-sample EXRs isolated (440, 199) to sample 1 and (374, 831) to sample 3. Each retained its depth, object and material IDs and alpha, with a different normal and lighting. The other six sample comparisons matched across every channel.

On the M4 Pro the final shader repeated across 31 fresh crops and all 24 full-frame comparisons on the four scenes above (124,416,000 decoded pixels). All eight crops and eight checkpoint restarts matched the full images with no retries. An alternating comparison with the prototype used 64 full renders, discarding the first of four runs per version, scene and resolution for timing. Median changes were within 1% at 1080p. At 4K the prototype cost 3.2–4.7% more wall time. The final shader matched all eight prototype frame hashes. Across the eight before/after images, 32 pixels changed. Separate EXRs confirmed unchanged object IDs and depths with different normals for all 32.

#### M1 Pro 4K repeat failures before the reflection fix

Each 4K repeat differed at two pixels from its first frame. In 79 single-sample EXR launches on the prototype, only Combined, Glossy and Indirect RGB changed at the three locations below. Depth, normal, albedo, position, object and material IDs stayed identical. This isolated the observed variation to reflected lighting. The next section traces each sample to a shared edge.

| Pixel from top left | Sample index | Initial RGB | Alternate RGB | Indirect RGB |
|---|---:|---|---|---|
| (3189, 1016) | 0 | 29, 32, 39 | 23, 26, 33 | Two nonzero states |
| (1903, 2108) | 0 | 62, 62, 64 | 63, 63, 65 | Zero in one state |
| (2674, 1020) | 1 | 127, 11, 18 | 127, 10, 16 | Zero in one state |

All three locations varied on the original M1 Pro build. The original full-frame repeats showed the first two. For the third pixel, two fresh launches of the original CLI at sample 1 matched both prototype states bit for bit across all 53 EXR channels. Neither launch retried a tile. Keep the strict full-frame repeat check enabled.

#### Resolving the M1 Pro 4K reflections

At `7f09ab5b1` all three pixels first varied at two bounces. The primary hits stayed fixed. Recording the next hit in diagnostic pass buffers showed two primitives at exactly the same Float distance in the same instance and submesh. The table uses zero-based Metal indices.

| Pixel | Instance / submesh | Candidates | Metal depth (m) | Independent Double reconstruction |
|---|---|---|---:|---|
| (3189, 1016) | 15 / 15 | 849, 862 | 2.964106798 | Both faces point toward the ray. Only 862 contains the intersection when local vertices are transformed in Double. |
| (1903, 2108) | 32 / 58 | 25, 168 | 1.109705210 | The ray enters 168 and exits 25. |
| (2674, 1020) | 12 / 12 | 1155, 1474 | 2.560124159 | The ray just misses the rim. When Metal reports both faces, only 1474 faces the ray. |

The [independent CPU calculation](../Scripts/Parity/reflections.swift) captures the camera-relative ray, model matrix and local vertices as Float and transforms and intersects in Double. It checks both triangle orders. A negative control at (3189, 1016) reproduces an error in the earlier calculation. Rounding each world vertex to Float before solving reverses containment and selects 849. The calculation using the original mesh agrees with the independent rational solve on the M1 Pro. A reported miss stays a miss.

The previous camera rule also applies to reflected hits outside a surface, before any cutout or portal traversal. It still requires bit-identical distance, a reversed edge with identical endpoint positions and the same instance and submesh. For two entering faces, both opposite barycentric weights must be at most 0.000001. The first version used the less grazing normal. The current rule measures the ray's side of the shared edge, with the same endpoint as origin in either traversal order. Only an exact zero falls back to the less grazing normal and then primitive ID. The wider 0.001 band still handles entry against exit. The wavefront tracer queues possible ties before alpha sampling, including scenes without any coplanar layers. The first rule used Metal checkpoints v8 and v16. The current rule uses v10 and v18, including shutter samples.

The first experiment handled entry against exit alone. It stabilized two pixels but (3189, 1016) still split five launches to three. The expanded [sample check](../Scripts/Parity/reflected_samples.py) compares all 53 decoded EXR channels bit for bit in fresh processes. Run from the repository root with fresh output folders.

```sh
xcrun swift Scripts/Parity/reflections.swift
py=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
cli=.build/DerivedData/Build/Products/Release/macpoly
"$py" -B Scripts/Parity/reflected_samples_tests.py
"$py" -B Scripts/Parity/reflected_samples.py "$cli" .build/reflections --repeats 11
python3 -B Scripts/Parity/production_frames.py "$cli" .build/hypercar-repeat HypercarStudioReveal --repeats 5
```

Release measurements used the renderer changes applied to `7f09ab5b1` and the embedded shader. The combined Debug build used `7fe383845` plus the same changes. Timings include process startup and output encoding.

On the M1 Pro, all 36 EXR launches matched at their respective locations. All six 4K full captures matched (median repeat 7.453 s) and all four 1080p captures matched (2.101 s). Both 4K crops matched their region in the full image, with all 12 tiles restored on resume. All 48 runs completed without warnings or retries.

On the M4 Pro, 36 EXR launches and 31 wing crops matched. Four scenes at two resolutions passed all 24 full-frame comparisons, eight crops and eight restarts in complete runs. An earlier 4K Lounge repeat retried one tile. Its PNG was byte-identical to the original, but it failed the no-retry requirement and was excluded. A fresh run passed. An exploratory comparison with an earlier shader prototype also found two mismatched Watch tiles, one on the original renderer at 4K and one on the prototype at 1080p. These affected tens of thousands of pixels. The Watch comparison passed on that build. See the subsequent fault injection results below.

## Watch tile recovery for color output

In two saved M4 Pro Watch frames, one 256 × 256 tile differed in each frame. In a diagnostic copy of each original shader, forcing misses on the first two camera samples reproduced all 65,200 wrong pixels of the 1080p tile at (256, 0). At 4K, missing camera sample 1 reproduced 41,113 of the 45,896 wrong pixels at (1024, 1792). Allowing any subset of misses across four bounces of that sample matched 64,217 of the 65,536 tile pixels including unchanged pixels. Both zero-mask controls matched the clean images. Adding missed shadow queries on the same sample explained a further 1,043 pixels. The best match per pixel still leaves 276 differences in tile rows 54 through 117. This experiment does not establish a single sequence of failures or identify a driver fault.

All tiled Metal renders with geometry now compare accepted primary hits against a separate replay, even when the only output is a PNG. A mismatch retries the tile with smaller dispatches. Persistent mismatches stop publication and checkpointing. The replay cannot detect a secondary-only discrepancy or the same error in both passes. Memory budgeting includes the replay buffers. Metal versions v9 and v17 invalidate earlier checkpoints, including shutter samples.

An injected primary miss reached the color consumer on the old path. The focused tests check recovery, refusal and checkpoint safety with and without pass export, plus 35 samples at strides one and two. In alternating Release captures with the same shader, eight Watch frames at 1080p on M1 mini and eight Hypercar frames at 4K on M1 Pro matched within each set. Median warm wall time rose from 3.52 to 3.76 seconds and from 7.466 to 7.790 seconds respectively. Neither machine reproduced the spontaneous fault.

On the M4 Pro, 32 alternating Release launches of Watch and Hypercar at 1080p and 4K produced identical decoded pixels for each scene and size with and without the visibility check. Warm 4K wall time increased from 2.428 to 2.619 seconds for Watch and 2.543 to 2.744 seconds for Hypercar. These are medians of the last three launches per build. At the two Watch crop locations an injected loss of two primary samples on the original dispatch recovered in one retry, matching clean RGBA. Losing those samples on every retry stopped the CLI with code 6 and wrote neither image nor checkpoint.

## Two entering faces at the same Metal depth

The M1 mini identified two lighting changes in HypercarStudioReveal at 3840 × 2160. An instrumented shader showed the primary surface and direct lighting stayed fixed. Independent intersections used captured ray and model data before world vertex rounding.

| Pixel and sample | Geometry evidence | Result |
|---|---|---|
| (1631, 1552), 0 | At bounce 2, face 62 enters about 0.000000118 m before face 87 exits. | Retain 62. |
| (3187, 159), 3 | At bounce 1, the minimum barycentric weights are +0.000002171 for 762 and −0.000005681 for 765. | Restore 762, the more grazing entry. |
| (3189, 1016), 0 | At bounce 1, face 849 is outside by 0.000005455. Only 862 contains the ray. | Select 862. |

With the revised shader alongside a private Release CLI, six launches per sample matched all 53 channels for each of the five cases, split between the mini and Pro. Three full 4K renders on the mini and four on the Pro matched within each set. Compared with the prior normal-based rule, both Macs changed only (3187, 159) and (3189, 1016). The synthetic Metal test forces the wrong starting face on either side of a crease and checks rays that start inside separately.

On the M4 Pro, 40 fresh Release EXR launches were repeatable. The five samples matched the previous M4 shader across all 53 channels. At (1631, 1552) the M4 second reflected ray starts a few Float steps away from the M1 ray. Reconstructing this ray independently gives minimum weights of −0.000210 and −0.0000638. It misses both triangles, consistent with the recorded M4 miss. Repeating the same build on one device does not establish identical radiance between GPU generations.

The four Release scenes at 1080p and 4K passed 24 full-frame repeats, eight crops and eight checkpoint resumes. Each full image matched its earlier M4 reference byte for byte after decoding. The 31 wing crops also agreed.

### Watch primary hits on M1

The earlier tile failures and these two individual pixels have different signatures. On M1 mini, three fresh 4K Watch frames with the embedded shader differed by one or two pixels. The checkpoint resume matched all 135 tiles, and the original suspect regions agreed on both grids. The two individual pixels varied in fresh process crops with both the old and new shared-edge rules. The M1 Pro also reproduced the variation.

| Pixel | Sample | Instance / submesh | Competing primary triangles | Observed full-frame RGB |
|---|---|---|---|---|
| (1967, 1324) | 0 | 42 / 63 | 9, 130 | 3, 14, 64 or 3, 14, 65 |
| (2023, 536) | 3 | 38 / 59 | 47, 263 | 37, 42, 81 or 37, 40, 79 |

Both alternatives at each location report the same Float distance on M1. At (1967, 1324) the hit falls inside both triangles, away from a shared edge. The primary visibility check sees a surface in either case. On M4 Pro, five launches for each of the eight samples agreed on all 53 channels. Keep a strict comparison for each device. A stable checkpoint resume alone cannot detect this failure.

```sh
py=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
cli=.build/DerivedData/Build/Products/Release/macpoly
"$py" -B Scripts/Parity/reflected_samples.py "$cli" .build/watch-samples --watch --repeats 7
```

### Resolving crossing triangles

Using the captured camera ray, local vertices and model matrix, independent CPU calculations identify opposite primitive orders at the two crossings. At (1967, 1324), the ray reaches 9 at 4.279824302 m and 130 at 4.279825053 m. At (2023, 536), it reaches 263 at 5.445641084 m and 47 at 5.445641232 m. The geometrically nearer face has the lower index in only one case.

For the initial camera ray, the Metal row and wavefront kernels compare triangle interiors only within the same instance and submesh at bit-identical hit distances. The existing coplanar layer and shared-edge rules keep their own cases. A fused multiply-add reconstructs the reported point relative to the instance translation. The signed distance from there to each plane along the ray determines which face comes first. The renderer retains Metal's depth and uses the winning face's barycentric coordinates. Checkpoints advance to v11 and v19 for Metal, including shutter samples.

The synthetic crossing test sends rays to either side of two planes whose depths differ by 2⁻²⁵ m. Both round to 2 m. Switching the ray's side must switch the winning triangle. A third ray confirms that a one-step difference in reported depth prevents replacement.

On each M1 Mac, three fresh 4K Watch frames matched within the set. The M1 Pro crop and 16-tile restart agreed with the full image. Reconstructing the other changed samples confirmed the nearer triangle at all four. The new choices were 259 at (2019, 541), 34 at (1997, 542), 131 at (1018, 1032) and 380 at (697, 468) in the 1080p frame.

The M4 Pro passed 40 Watch sample launches and 32 alternating Watch and Hypercar full-frame launches. Only (2023, 536) changed in the four scene and resolution combinations. An earlier baseline Watch frame retried one tile and matched the clean frame. That run was excluded. The combined Debug build used the embedded shader. The Release comparisons used a private copy of the prior CLI with the exact new Metal source alongside it. The warm 4K trace medians changed by less than 1% on the M4, but wall times varied substantially between launches. The separate primary visibility check still has a cost.

## Equal-time rendering with independent visibility checks

Small color tiles can trace four consecutive samples together when the full batch fits the command budget. The same camera rays still run through a separate visibility check before a tile can reach a consumer or a checkpoint. Up to 32 layers fit in one replay for small tiles. A retry reverts to individual dispatches. Pass exports, denoiser halves, skin, volumes and large tiles retain their existing paths.

The albedo and normal guides normally pass through half-float textures between samples. Their store rounding also affects the variance estimate that stops sampling. The batch reproduces that rounding between samples. A test compares all guides, linear beauty, depth and display bytes against the same shader with batching off, including blended materials, sample start 23 and a 35-sample tail. Injected faults exercise the fourth sample inside a batch and bit 31 of a full replay.

For tiled PNGs the CPU can compress one finished band while the next renders. At most one additional band of up to 4 MiB is pending. Compression uses the same ordered deflate stream. The writer waits on cancellation and before closing the file, and propagates deferred write failures. Output milliseconds measure time spent in the output calls. Compression running concurrently with tracing is included in elapsed time. Compare total wall time separately from GPU tracing time.

### M4 Pro comparison with 744494a66

The Release probe used four alternating two-second trials on the 48 × 48 glass room. The reference is the mean of 24 held-out Cycles renders at 8,192 samples each. All RGB values matched at fixed work across 12 pairs of 64-sample frames.

| Median at two seconds | Previous | Revised |
|---|---:|---:|
| Samples per pixel | 4,656 | 5,088 |
| Relative RMSE | 1.3092% | 1.2703% |
| Mean light | 0.00663967 | 0.00663914 |
| Horizontal grain | 0.00006271 | 0.00005984 |

All four starting ranges had lower relative error. This is a small-scene measurement. For full frames, 48 Release launches of HypercarStudioReveal and CinematicWatchMacro at 1080p and 4K produced identical PNG bytes by scene and size. Each used four samples, four bounces, 256-pixel tiles and no denoising. Earlier timing attempts that retried a tile were excluded. The recovered images matched. Alternating executables introduced substantial startup variation, so report both the renderer's elapsed time and whole-process wall time.

### Calibrated Watch material crossing

At 1920 × 1080, pixel (393, 453), sample 38, two triangle interiors on object 15 report the same Metal depth word `409cd2da`. The M1 mini returned both materials across eight launches. The M4 Pro returned the farther material in all 24 launches. Double-precision plane intersections put submesh 24, triangle 482, material 9 at 4.90073882964 and submesh 25, triangle 83, material 12 at 4.90073907538. The correction compares each triangle using its own index buffer offsets. It keeps the depth, changes the winning material and excludes cutouts, blended layers and marked coplanar faces from cross-material comparisons.

The probe checks the fixture identity, the winning material, the object and the reported depth. It also checks all 53 EXR channels across fresh launches. The analytic test in OverlappingSurfacesTests forces both possible starting faces and includes a one-step depth difference that must keep the original hit.

```sh
py=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
cli=.build/DerivedData/Build/Products/Release/macpoly
"$py" -B Scripts/Parity/reflected_samples.py "$cli" .build/watch-crossing --watch-crossing --repeats 23
```

### Adaptive verification

Transport records an explicit stop when a pixel converges. It publishes a completed batch to visibility history after writing beauty, albedo, normal and depth. A dropped batch or a gap in the sample sequence triggers a retry. A second failure rejects that tile and prevents reuse through checkpoints. Fully stopped tiles can omit later windows after successful replay. A single active pixel preserves the next window. This optimization leaves denoiser halves and strided passes on their existing paths.

### Watch hits one Float step apart

At 1920 × 1080 in standard lighting, sample 1 of (814, 328) reaches two different materials on object 55. On the M1 mini and M1 Pro, hardware puts material 9 one Float step in front. The [independent plane calculation](../Scripts/Parity/reflections.swift) evaluates the captured local vertices and transform in Double. Material 12 is nearer by 0.000000143288427 scene units. Both plane distances round to the same Float.

For a single competing triangle in another submesh, the primary ray can use that triangle when all of these checks pass.

- A separate query sees the original triangle again at the original distance.
- The competitor reports the next larger Float. Both geometric distances round to that value, and the competing plane is strictly nearer.
- The usual interior, instance, opacity and coplanar checks pass.

The resolver keeps the original depth and uses the nearer triangle for shading. Additional candidates leave the existing exact-depth search in charge. The two M1 Macs changed just (814, 328) at 1080p and (1703, 662) at 4K in the four-sample Watch comparison. At the second pixel, sample 2, material 12 was nearer by 0.00000005794099 scene units. Both colors matched the earlier M4 Pro results.

```sh
xcrun swift Scripts/Parity/reflections.swift
py=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
cli=.build/DerivedData/Build/Products/Release/macpoly
"$py" -B Scripts/Parity/reflected_samples.py "$cli" .build/watch-adjacent --watch-adjacent --repeats 7
```

The probe accepts either observed hardware depth only for this captured sample and checks every channel bit for repeatability within a run. Tile and shutter checkpoint identities advance together. Sequence and delivery manifests also reject material results produced before the correction. Existing completed images are left in place.

### Full-frame tiled PNG output

When a horizontal band exceeds 4 MiB, the writer compresses the excess rows immediately. It retains at most 4 MiB of remaining rows for background compression during the next band. Both parts use one deflate stream and share a partially filled IDAT buffer. Full-width strips and the final band still finish synchronously. The tests compare encoded bytes across the 273/274-row boundary at 3840 pixels and simulate failing writes on both sides of the handoff.

For Metal PNG output without a shutter or checkpoint, `render-tiles` reads just the resolved display bytes, or the filtered linear color if a film profile needs it. Visibility verification and denoising still run before readback. A checkpoint retains every plane for future use. The full tile callback and EXR path retain beauty, guides, depth and passes. A PNG request with extra passes is rejected.

On the M4 Pro, 48 alternating Release launches compared the PNG change against `71c987469` with the same renderer and scenes. Each pair rendered frame 0 at 3840 × 2160, four samples, four bounces and no denoising. The table gives median wall seconds over four launches per binary and tile size. Each fixed grid produced identical PNG files and all three grids decoded to identical RGBA within each scene. The comparison required zero retries, resumes and warnings.

| Scene | Tile | Before | After |
| --- | ---: | ---: | ---: |
| Hypercar | 256 | 2.183 | 2.106 |
| Watch | 256 | 1.927 | 1.956 |
| Hypercar | 320 | 2.694 | 2.073 |
| Watch | 320 | 2.406 | 1.981 |
| Hypercar | 384 | 2.718 | 2.158 |
| Watch | 384 | 2.306 | 1.865 |

The main change is at grids above the old cutoff. At tile 320, median time blocked on output fell from 626 to 162 ms on Hypercar and from 624 to 154 ms on Watch. Default-grid results varied. Separate runs stopped on a GPU reset in a candidate Hypercar frame and a retried baseline Watch tile. Both recovered files matched their references, and neither interrupted run contributes to this table.

### Visibility and display on the default grid

The independent primary replay uses the same camera, cutout, intersection and history checks as before. Specializing the kernel lets Metal remove secondary transport from this dispatch. On a display-only PNG tile without denoising, a film profile, weather or ink, the final replay command also encodes display conversion. The writer still waits for the entire replay and a successful visibility check. An early adaptive stop uses the separate conversion. Full passes and checkpoints retain their own readback.

The [fault test](../Tests/PolyMetalTests/PrimaryVisibilityTests.swift) flips only the final pixel of sample four in the specialized verifier. The same writer must reject this tile and accept a fresh one at the original position. A reset followed by a visibility mismatch on one tile counts once in `retriedTiles`. The metric counts each affected tile once regardless of the number of resets. The [recovery check](../Tests/PolyMetalTests/TraceRecoveryTests.swift) compares PNG bytes after a lost final command and checks the adaptive fallback.

On the M4 Pro, ten warm Release pairs per scene compared the renderer to `67668fdc2`. Each launch rendered frame 0 at 3840 × 2160 with four samples, four bounces and denoising disabled. Omitting `--tile-size` selected 256 pixels and 135 tiles. The first four pairs included a third experimental executable, excluded here. Both series alternated launch order. Every paired PNG matched in bytes and decoded RGBA with zero retries, warnings or resumed tiles.

| Scene | Median wall time before | Median wall time after | Median paired time saved | Faster pairs |
| --- | ---: | ---: | ---: | ---: |
| Hypercar | 2.155 s | 2.038 s | 2.6% | 9 of 10 |
| Watch | 1.896 s | 1.858 s | 2.7% | 7 of 10 |

These are full process times. The percentage is the median of the ten individual pair reductions. Separate 1080p checks using all sampling and filter defaults matched on both scenes. An eight-sample baseline run reported a reset and one retried tile. It matched the other PNGs but was excluded from timing. The [ray controls](../Scripts/Parity/reflected_samples.py) repeated 16 disputed samples across 64 launches with all 53 EXR channels unchanged.

### Low-sample display tiles

For the same plain PNG path, up to 16 samples per pixel, the transport shader can skip guide texture reads and writes. The first adaptive decision needs 16 completed samples. A nonzero starting offset moves the sample sequence but leaves the number of completed samples unchanged. At 17 samples or more, and whenever filtering, extra passes or a checkpoint need guides, the tracer keeps the usual guide data. This saves GPU traffic. The textures are still allocated.

The [threshold test](../Tests/PolyMetalTests/PathTraceTileTests.swift) compares PNG output to the full guide path with 15, 16 and 17 samples, starting at offset 37. It covers both a batched tile and a tile split into rows. At those same boundaries, all four scenes in the Release comparison matched the original PNG bytes and decoded pixels.

Six new alternating Release pairs per scene compared **both** optimizations together to `67668fdc2` using the 4K settings above. The median process time on the M4 Pro fell from 2.048 to 1.912 seconds on Hypercar and from 1.786 to 1.659 seconds on Watch. Hypercar was faster in all six pairs and Watch in five. The median of the individual pair reductions was 7.6% and 5.2% respectively. All 24 frames completed without warnings, retries or resumed tiles and matched their scene's baseline PNG exactly. These warm measurements exclude first-use shader compilation.

### Hypercar fold at (351, 1551)

At 3840 × 2160, frame 0, sample 1, the M1 Pro returned either triangle 24 or 25 on object 17 with material 6 at depth word `409e50d4`. Normal X and linear RGB varied. The triangles share an edge, yet the ray passes through the interiors of both. Their minimum barycentric weights straddle 0.001. This prevented either of the previous comparisons from handling the pair.

[The captured geometry](../Scripts/Parity/reflections.swift) gives an entry at 4.947366300247606 and an exit at 4.947366993107740 using the original float inputs and double-precision arithmetic. For equal depth in one material slot, a mixed pair now uses the plane correction when both weights exceed 0.000001. Both faces inside the edge band still use the edge resolver. The reported depth remains unchanged.

The Metal regression forces both initial primitive IDs, swaps the true winner by moving the ray across two planes and checks a one-step depth separation. [The repeat probe](../Scripts/Parity/reflected_samples.py) checks all 53 channels and the entry normal. Repeatability alone would let a consistently wrong exit pass.

The M1 Pro matched the entry state in 16 independent 256 × 256 crops and four full 4K EXRs agreed pixel for pixel. The mini repeated 16 single pixels, six larger crops and five Watch controls. These were isolated Release worker tests with the candidate shader supplied separately. Previously saved Metal tiles, shutter results and traced deliveries have distinct identities so the exit shading cannot be reused.

### Resuming after a surface edit

An opaque cube and its transmissive variant had the same document fingerprint. In the 256 × 256 CPU check, all 16 cached opaque tiles were accepted after the edit. The uncached glass image differed. The shared tile key now includes the evaluated material records in stable ID order, even when all settings have their default values. This also protects the reverse edit. The change is confined to checkpoint identity and leaves document and library fingerprints intact.

The [tile tests](../Tests/PolyMetalTests/PathTraceTileTests.swift) hold the source identity fixed, vary one material property at a time and verify the returned pixel payload and trace count. Returning to either a previous glass or opaque state can reuse its own tiles. Existing checkpoints from before the camera and surface corrections need one fresh render.

## Time to matched quality on the glossy window

This is a 48 × 48 linear-light test of the uniform-sky glass room above. It favors an integrator that can explicitly sample the window. It says little about a large outdoor frame. The full-frame Hypercar and Watch tests use different scenes and measure delivery and reproducibility separately.

On the M4 Pro, the serial sweep used unmodified Release libraries from `492e7c063` and Blender 5.3.0 build `02f0899d78e3`. Each entry is the median wall time of four independently sampled frames at the lowest **tested** passing count. Parentheses give the range. Trial order alternated up and down within each sweep. The serial run excluded concurrent render benchmarks. Background builds and CPU tests were active, so treat elapsed times as indicative.

| Renderer | 5% target · spp | Seconds | 2% target · spp | Seconds |
| --- | ---: | ---: | ---: | ---: |
| MacPoly Metal | 256 | 0.139 (0.112–0.146) | 2,048 | 0.893 (0.781–1.269) |
| Cycles Metal | 8,192 | 0.312 (0.299–0.337) | 65,536 | 2.260 (2.236–2.270) |
| MacPoly CPU | 256 | 0.173 (0.146–0.220) | 2,048 | 1.311 (1.025–2.576) |
| Cycles CPU | 8,192 | 1.887 (1.655–1.944) | 65,536 | 16.261 (14.637–17.353) |

The targets were fixed before capture. **Every** frame at a level must satisfy relative image RMSE and relative RMS departure from the room's eight square symmetries at that target, plus at most 2% absolute relative mean bias. The image comparison uses the arithmetic RGB average at each pixel, normalized by the reference RMS. The reference averages 24 independent Cycles CPU seeds, 8,192 spp each. Half the RMS difference of two disjoint 12-frame means estimates a 0.888% reference noise level. No noise was subtracted. The analytic symmetry check is independent of Blender. It cannot detect a common symmetric bias.

Native trials start 8,192 samples apart at 262,144. Cycles uses seeds 40–43. Within a trial the levels reuse sample prefixes. Both start at 64 and double through 4,096. Neither Cycles device reached 5% by then, so its separate high sweep continued through 65,536. No interpolation or extrapolation. Native times include setup and accumulation in 16-sample calls after scene evaluation. Cycles times include the render operator with persistent data. Each process warms once. Output encoding, analysis and launch are excluded.

**Failed reference run retained.** In the initial concurrent sweep Cycles Metal failed the 2% target. At 65,536 samples seed 40 averaged 0.022089 versus a reference 0.006642. An independent OpenEXR read localized the excess to 720 pixels in 45 aligned 4 × 4 blocks. Three fresh sessions repeated the high sweep and reproduced a mean of 0.006646 for that seed. The first two replays matched CPU within 0.0000059 per pixel. Cause unknown. The table reports the separate serial session in full. No failed frame was replaced in the original sweep.

Use the Release probe build and 24-frame holdout commands above. Use a new directory per session. Keep the reports from all attempts.

```sh
set -e
run=$(mktemp -d "$PWD/.build/quality.XXXXXX")
for engine in METAL CPU; do
  for sweep in cycles high; do
    extra=""
    if [ "$sweep" = high ]; then extra=--high; fi
    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --disable-autoexec \
      --python-exit-code 1 --python Scripts/Parity/quality_cycles.py -- \
      "$run/$sweep-$engine" "$engine" $extra
  done
done
for engine in metal cpu; do
  .build/window-release "$engine" 48 0 262144 "$run/native-$engine.json" curve
done
python3 -B Scripts/Parity/quality_curve.py "$run" "$out/holdout/report.json"
python3 -B Scripts/Parity/quality_curve_tests.py
```

## Cross-device 4K differences

Check each source hash against its original receipt. Use Blender's bundled Python with NumPy and FFmpeg on PATH. The first input is the M1 image. The second is the M4 image. The JSON reports raw 8-bit RGB metrics and a separate alpha count. The PGM records the largest absolute channel difference per pixel from the top left. Its full resolution preserves isolated outliers.

```sh
py=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
"$py" -B Scripts/Parity/device_difference_tests.py
"$py" -B Scripts/Parity/device_difference.py "$m1" "$m1sha" "$m4" "$m4sha" "$run/difference"
```

At `0163cc0dc`, both M1 Macs produced the same Hypercar PNG. Against M4 Pro, 8,912 of 8,294,400 pixels differed, 1,397 by more than one step and 653 by more than four. RGB RMSE was 0.214232 steps. Alpha matched. An independent ImageIO read confirmed the peak, counts and total squared error of 1,142,019. The three largest peaks were (1880,1439), (609,1905) and (236,1353), at 218, 136 and 127 steps. Four individual samples per pixel repeated exactly across two launches on each of M1 Pro and M4 Pro in all 53 EXR channels.

At (1880,1439) sample 1, both chips hit brake steel first. The M4 reflection entered wheel triangle 2434, then hit the caliper and brake steel. M1 Pro went straight to the caliper. Solving the captured Float rays against the local vertices and instance transforms in higher precision gave a minimum barycentric weight of +0.00002007 on M4 and −0.00001748 on M1 Pro for that wheel face. Swapping the ray directions changed which surface won. Swapping the origins did not. The M4 indirect red contribution jumped to 6.398 at four bounces, while M1 Pro stayed at zero. This case does not justify a wider depth tie tolerance.

## Camera projection and reflected detail

At `75e9aa40a` the row, depth and wavefront paths use a precise reciprocal square root for the projected camera direction. Stereo, lens and panorama adjustments keep their existing code. The initial projection retains its fallback for invalid or near-zero vectors. The Metal tile, temporal, sequence and source EXR revisions changed. Quick delivery and sequence resumes also check the visibility revision when an active graph needs rendered masks.

Frame 0 uses 3,840 × 2,160, four samples, four bounces, 256-pixel tiles and no denoising. These cross-device runs used an isolated Release CLI from `0163cc0dc` and a verified shader override. The revised source SHA-256 is `4506f6b7ee6170f4700beb11df2c7a3fb54225f9ba583a50d0a541743db3bd16`. All 8,294,400 Hypercar pixels were decoded with FFmpeg and checked independently with ImageIO. Alpha matched. A difference is the largest absolute RGB byte change at a pixel. RMS includes every RGB channel.

| M1 Pro versus M4 Pro | Different | Above 1 | Above 4 | Above 64 | Peak | RGB RMS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Previous GGX shader | 8,304 | 1,282 | 593 | 25 | 218 | 0.204947 |
| Precise camera | 7,733 | 1,156 | 532 | 23 | 127 | 0.189783 |

At (1880,1439), sample 1, the unnormalized vector and squared length matched bit for bit before normalization. On the revised GGX baseline, substituting only the M4 reflection origin reproduced the wheel contact on M1 Pro. The first surface hit was brake steel on both. The two reflected origins differed by two Float steps in Y. Unlike the older rays above, **both** rays intersect face 2434 before 2425 when solved in Double. Run `xcrun swift Scripts/Parity/reflections.swift` for the independent solve. The camera change reduced the direction error from 6.22 × 10⁻⁸ to 2.83 × 10⁻⁸ on M1 Pro. `PathTraceTileTests/testPrimaryCameraDirectionAtWheelSilhouette` exercises the actual embedded Metal helper.

At four samples the wheel pixel now reads (219,205,158) on M4 Pro, M1 Pro and M1 mini. The two Pro machines also matched at requested limits 16, 64 and 256. The new largest gap at (236,1353) was already present. It falls from 127 to 13 levels at a limit of 256. The sum of squared RGB differences across the frame fell from 1,045,174 to 896,237. Excluding (1880,1439) it fell from 931,385 to 896,237.

| Warm wall time | Before | Precise camera |
| --- | ---: | ---: |
| Hypercar · M1 Pro | 6.995 s | 7.083 s |
| Hypercar · M4 Pro | 1.634 s | 1.565 s |
| Watch · M1 mini | 12.237 s | 12.285 s |
| Watch · M4 Pro | 1.389 s | 1.449 s |

Each row uses the median of four launches per shader after discarding the first pair in ABABBABAAB. Timings include process startup and PNG writing. The measurements do not establish a speedup.

### Open Watch discrepancy

At (1266,591) the old four-sample Watch frame was black on M1 mini and M4 Pro. The new one reads (225,217,197) on the mini and black on M4 Pro. Sample 3 alone supplies the bright glossy indirect contribution. The candidate M1 Pro and M4 Pro directions match, but primary Metal distances are 5.59258461 and 5.59258413. Both hit the same plate. A small interpolated position difference affects the brushed finish. The paths diverge through two more reflections and hit objects 18 and 2 at bounce 3. With a requested limit of 256 the red values are 53 and 1. A separate material-coordinate experiment cleared this pixel but changed 50,644 Watch pixels on the mini, including 218 changes above 64 levels. It remains outside the renderer. Across four sample starts (0, 4,096, 8,192 and 12,288), the M1 mini Watch mean changed by +0.000040 levels and matched-start RGB RMS was 0.271304. Disjoint four-sample ranges differed by about 27.94 levels on either shader. The M1 Pro Hypercar mean changed by +0.000011 levels. Neither comparison rules out isolated large changes. Full-frame Watch cross-device agreement remains unverified.

## Production geometry control

`bash Scripts/Parity/hypercar_control.sh .build/car-control Release` exports frame 0 to a fresh directory after building the Release libraries. The saved copy has one neutral metal at roughness 0.45, calibrated area lights, black sky and no original paint, textures or emissive effects. Reopening must preserve the evaluated geometry, camera, five light panels and material. Blender 5.3 reconstructed all 111,596 triangles in order. Maximum vertex component difference was 3.58 × 10⁻⁷ m. The largest normal-vector difference after custom-normal encoding was 0.000953.

Use the same 800 × 560 horizontal 41 mm camera, 8 bounces, indirect clamp 10, 256 samples and undenoised linear EXR. For each pair use a fresh folder and the same exported files.

```sh
run="$PWD/.build/car-control"
for seed in 6041 6042; do
  /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup --disable-autoexec \
    --python-exit-code 1 --python Scripts/Parity/studio_reference.py -- "$run" cycles 256 "$seed" "$run/Hypercar.json"
done
for start in 0 8192; do
  .build/DerivedData/Build/Products/Release/macpoly render-tiles "$run/Hypercar.macpoly" \
    --engine metal --frame 0 --width 800 --height 560 --tile-size 128 --bounces 8 \
    --spp 256 --sample-start "$start" --clamp-indirect 10 --no-denoise \
    --output "$run/m-$start.exr" --json > "$run/m-$start.json"
done
```

On the M4 Pro at `75e9aa40a`, MacPoly reported 9.86 and 9.25 seconds elapsed. Cycles reported 3.07 and 3.06 seconds for render and EXR writing. The two Cycles images differed by 5.39% relative linear RGB RMS. The MacPoly pair differed by 10.67%. The two pair means differed by 7.37%, using the Cycles mean as denominator. Each frame was opaque and finite. The pair means were 0.012028 and 0.012322 across all RGB values. These are noisy fixed-sample controls under background CPU load. Equal quality on this scene remains open.

## Paired Solstice time to quality

Use Blender 5.3.0 and a Release CLI. The older W07 archive used a different reconstruction driver. Its world color was zero, while the active Background node could still emit. This run sets the node strength to zero. It uses the archived native document identity and the current saved-scene export. The 69 visible meshes have 24,836 triangles.

```sh
py=/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13
run=$(mktemp -d "$PWD/.build/studio-compare.XXXXXX")
bash Scripts/Parity/solstice.sh "$run/original" Release saved
"$py" -B Scripts/Parity/studio_batches.py "$run/original" --pairs 32
```

An ordinary converged reference can go straight to `production_cycles.py`. Preserve a failed run. In this run the original two 32,768-sample halves differed by 0.9655%, above 0.5%. The first two anomalies prompted a replay rule before scoring MacPoly. A third batch triggered the same rule later. The rule compares each whole frame to the mean of the first ten original batches. Above 3% relative RMS, capture two independent reruns of the identical seed in new processes. Both must differ from the original by more than 3% and agree with each other within 0.001%. A normal seed must reproduce within the same tolerance. Use the first replay in full only when all checks pass. Never pick the closest render or replace individual pixels. The cause of the inconsistent original renders remains unknown.

For this capture the flagged seeds were 1454, 1455 and 1481, with 1453 as a normal control. Reproduce the audit with the original folder and fresh replay folders. An audit of a different run must match its own flagged seeds.

```sh
PYTHONPATH=Scripts/Parity "$py" -B - "$run" <<'PY'
import json, shutil, sys
from pathlib import Path
import studio_batches as batches
from studio_replays import BLENDER, DRIVER
root = Path(sys.argv[1])
source = root / "original"
inputs = json.loads((source / "reference-inputs.json").read_bytes())
for name, seeds in [("a", [1454, 1455, 1453, 1481]), ("b", [1454, 1455, 1481])]:
    dest = root / name
    dest.mkdir()
    shutil.copyfile(source / "Solstice.json", dest / "Solstice.json")
    for seed in seeds:
        batches.batch(dest, inputs, BLENDER, DRIVER, seed)
PY
"$py" -B Scripts/Parity/studio_replays.py "$run/original" "$run/a" "$run/b" "$run/verified"
"$py" -B Scripts/Parity/production_cycles.py "$run/verified" "$run/measurements" \
  --cli .build/DerivedData/Build/Products/Release/macpoly
```

All three replay pairs agreed within 0.000022%. The normal seed repeated within 0.000015%. Corrected halves differed by 0.4047%. Recomputing both halves and their 65,536-sample mean from the recorded inputs reproduced all stored values. The mean EXR SHA-256 is `1116aeeb94f1fb16434deccb4fb55ddfc61bf445b823c3edb18e571ccaf0a75b`. The corrected image estimates this particular Cycles configuration. It cannot establish absolute physical correctness.

Both engines use 800 × 560, 8 bounces, indirect clamp 10 and no denoising. MacPoly uses tiles of 128 and sample offsets 0 and 8,192. Its sample settings are upper limits because calibrated tracing can stop adaptively after 256 samples. Cycles uses fixed samples and independent seeds 9041 and 9042. Starting at 256 and doubling through 4,096, stop each engine at its first setting where **both** trials pass. The limits are 3% relative linear RGB RMS over the full frame, 5% in each fixed cap, glass and shadow rectangle, AgX display SSIM at least 0.98 and exact opaque alpha.

On the M1 mini the two 256-sample controls took 64.655 and 63.193 seconds elapsed. On M1 Pro they took 35.389 and 33.097 seconds. Each used the same shader override on `0163cc0dc`. Both machines reported the same linear channel means to eight decimals and a 4.49% relative RMS between sample ranges. These aggregate checks leave pixel equality between machines open.

### Separating the brass reflection from sampling noise

The largest repeated 20 × 20 error in the cap lies at x = 406–425, y = 167–186, inclusive from the top left. It was located after examining the renders. It is a diagnostic region only. In the first two independent 512-sample ranges, four columns (410, 417, 418 and 425) carried 92.8% of the patch's shared error power, estimated as the sum of products of the two signed linear RGB residuals. All 400 ideal center rays hit the fluted brass. Of these, 72 ideal mirror rays hit another face of the brass, all in those four columns. An adjacent control to the left had zero such returns. This geometric check does not model the spread of a rough reflection.

Check a 40 × 20 crop. The left half is the control. Preserve the clamp of 10 for qualification and change it separately for diagnosis.

```sh
for start in 0 8192; do
  for clamp in 10 0; do
    .build/DerivedData/Build/Products/Release/macpoly render-tiles docs/milestones/P10-Solstice.macpoly \
      --engine metal --frame 0 --width 800 --height 560 --tile-size 128 --bounces 8 \
      --crop 386,167,40,20 --spp 4096 --sample-start "$start" --passes \
      --clamp-indirect "$clamp" --no-denoise --output "$run/brass-$start-$clamp.exr" --json
  done
done
```

Mean linear red over the four columns, 80 pixels. MacPoly uses the same isolated shader as the M1 controls. The independent Cycles CPU check used seed 9021 at 16,384 samples, with a one-pixel margin around the crop. Sum each Direct or Indirect pass multiplied by its corresponding Color for diffuse, glossy and transmission.

| Device and start | Clamp | Direct | Indirect | Combined |
| --- | ---: | ---: | ---: | ---: |
| M1 Pro and mini · 0 | 10 | 0.56973 | 0.55531 | 1.12504 |
| M1 Pro and mini · 0 | Off | 0.56973 | 1.35210 | 1.92183 |
| M1 Pro · 0 | 100 | 0.56973 | 1.20214 | 1.77186 |
| M1 mini · 8,192 | 10 | 0.56964 | 0.55756 | 1.12720 |
| M1 mini · 8,192 | Off | 0.56964 | 1.38154 | 1.95119 |
| Cycles CPU · 9021 | 10 | 0.56819 | 1.29435 | 1.86254 |
| Cycles CPU · 9021 | Off | 0.56819 | 1.29435 | 1.86254 |

The CPU crop at clamp 10 differs from the verified Metal reference by 1.47% relative RGB RMS on the right half. Maximum decoded normal error on the 8,640 brass corners was 0.000325 in vector length. On M1 Pro, indirect red fell by more than 0.01 in all 80 pixels at clamp 10 compared with the same range unclamped. Direct lighting stayed stable. The production clamp removes a substantial share of real reflected light in these columns. The unclamped estimate overshoots the reference. This test alone cannot settle absolute brightness or explain the separate glass result.

### M4 Pro Release measurements at `75e9aa40a`

Metal discarded a Cycles command buffer during the first 1,024-sample attempt. A new sweep also failed validation because MacPoly retried one tile. The two 1,024-sample EXRs on that rerun were byte-identical to the original pair. No timing from that rerun is used. To continue the first sweep, the coordinator rechecked the reference, input hashes, recorded commands, EXR and receipt hashes, settings and scores for each completed pair. Both Cycles 1,024 trials and all later pairs used a fresh folder with the same inputs. All timings below require zero tile retries. The machine also ran background CPU tests. Wall times varied substantially. Renderer times include EXR writing, counting overlapping output only once for MacPoly. Process wall time also includes startup and Blender's PNG preview. Both times are medians of two. Each error is the worse of the two trials and SSIM is the lower value. Alpha and silhouette matched throughout.

| Engine | Samples | Frame | Cap | Glass | Shadow | SSIM | Renderer | Wall | Both pass |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| MacPoly | 256 | 4.25% | 9.98% | 9.26% | 2.96% | 0.96786 | 8.490 s | 9.106 s | No |
| MacPoly | 512 | 3.61% | 9.01% | 7.69% | 2.40% | 0.98132 | 16.769 s | 16.855 s | No |
| MacPoly | 1,024 | 3.29% | 8.49% | 6.85% | 2.14% | 0.98860 | 30.878 s | 30.957 s | No |
| MacPoly | 2,048 | 3.13% | 8.20% | 6.31% | 2.03% | 0.99175 | 105.154 s | 105.652 s | No |
| MacPoly | 4,096 | 3.06% | 8.03% | 6.08% | 2.00% | 0.99285 | 185.146 s | 185.347 s | No |
| Cycles | 256 | 3.35% | 6.77% | 8.31% | 2.33% | 0.97007 | 3.103 s | 4.111 s | No |
| Cycles | 512 | 2.35% | 4.70% | 6.01% | 1.62% | 0.98455 | 5.751 s | 6.663 s | No |
| Cycles | 1,024 | 1.67% | 3.43% | 4.25% | 1.14% | 0.99204 | 22.263 s | 23.445 s | Yes |

There is no measured equal-quality speed ratio at these settings.

### Indirect panel sampling

For a rough conductor reflecting another conductor, a uniform panel draw can give a rare direction hundreds of times its expected radiance. Dividing a selected lamp's contribution by a small selection probability can amplify the problem. Clipping those estimates makes ordinary broad highlights too dim even with many samples.

The focused change keeps the current list of lights at eligible indirect hits instead of reducing it to one. For ordinary isotropic materials it pairs the panel sample with a GGX visible-normal sample, using the same multiple importance weights as at the first hit. The branch requires a positive indirect limit, calibrated shading, no transmission, roughness below 0.32 after path widening and no alpha masks. The indirect limit still applies to each estimate. Existing light links, light clustering and material restrictions for paired samples remain in effect.

In a separate 4,096-sample M1 mini diagnostic, the four columns had mean indirect red 0.555 with the earlier camera shader at sample start 0. Extending only glossy panel sampling on M1 Pro recovered part of the loss. On the mini, retaining all selected lights alone gave 1.001 and both changes together gave 1.349. With the narrower branch the mini measured 1.348 and 1.354 across two independent ranges. Direct red stayed at 0.570. At 512 samples the cap took 4.670 s versus 4.315 s in warm ABBA runs. At 256 samples over the full frame on M1 Pro, three warm trials per shader took median 34.123 s versus 33.250 s. These trials used an equivalent experimental override on the archived CLI. All three new warm EXRs matched exactly. One earlier-shader run and a new-shader warmup each showed a one-pixel fluctuation below 0.000402 linear RGB relative to their respective repeats.

Without an explicit indirect limit, each new 4K PNG matched its own earlier precise-camera baseline, across every pixel and channel, on M1 Pro for Hypercar and on M1 mini for Watch. This preserves the Watch difference at (1266,591).

The wavefront path can issue two shadow rays per lamp. With 32,768 paths, a 131,072-entry queue and 16 lamps, each strip can hold at most 4,096 paths. At 4,097 pixels across, even a single row can overflow. Dispatch falls back to tracing the row directly when needed. The boundary test checks the capacity calculation. It does not measure a full 16-light production frame.

The analytic regression in `TransportPassTests/testSecondaryMetalPanelRetainsIndirectEnergyAtClampTen` uses a unit-radiance rectangle reflected between two white conductors. At normal incidence the second rough reflection should retain about 0.99. The old renderer returned 0.34044. The revised renderer passed the 0.94–1.03 interval, the direct and indirect pass checks, and a second control with limit 0.1.

### Paired check with the new sampler

To isolate the shader in `b1effbc4e`, use the same frozen Release CLI from `75e9aa40a` in an empty directory. Copy the new `Sources/PolyMetal/Shaders/MacPolyPathTracer.metal` alongside the executable. Its SHA-256 is `96b39d7699d777e5f090c508435b950baa253fb3ffb92ced5ff69aaf36d54aae`. This comparison tests the shader in the existing host. The new dispatch fallback and checkpoint revisions are covered separately. Start at 1,024 requested samples with offsets 0 and 8,192. Keep the same settings, EXR checks and audited reference as above. The two 160 × 88 cap crops matched the corresponding full-frame pixels exactly with both shaders.

| Samples | Start | Frame | Cap | Glass | Shadow | SSIM | Render and EXR | Pass |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 1,024 | 0 | 2.50% | 3.35% | 5.46% | 2.15% | 0.98891 | 31.127 s | No |
| 1,024 | 8,192 | 2.53% | 3.37% | 5.64% | 2.14% | 0.98898 | 78.428 s | No |
| 2,048 | 0 | 2.30% | 2.57% | 4.86% | 2.05% | 0.99204 | 60.649 s | Yes |
| 2,048 | 8,192 | 2.31% | 2.56% | 4.96% | 2.04% | 0.99201 | 60.170 s | Yes |

The original 20 × 20 brass patch fell from 31.81% and 31.40% to 5.65% and 6.01% relative RMS at 1,024 samples. The fixed cap passed in both trials. Glass still missed the target at that setting. Under varying background load, elapsed times varied too widely to infer a reliable speed ratio. The two checks at 1,024 samples also leave lower sample settings unmeasured for the new shader.

### Standalone Release replay

Rebuilt the Release CLI at `b3b5735e8`. Its application sources and project match `b1effbc4e`. The only subsequent change to that revision corrects test setup. The executable ran in a fresh directory without a shader override. The four processes ran serially on the M4 Pro with the original inputs, reference, regions and limits. Each trial passed every check. The table uses render and EXR time, without process startup. Peak is the largest absolute linear RGB component difference from the same seed or start in the earlier sweep or shader check.

| Engine | Samples | Seed or start | Seconds | Frame | Cap | Glass | SSIM | Peak |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Cycles | 1,024 | 9041 | 10.727 | 1.67% | 3.43% | 4.25% | 0.99204 | 4.77e-06 |
| MacPoly | 2,048 | 0 | 62.164 | 2.30% | 2.57% | 4.86% | 0.99204 | 0 |
| MacPoly | 2,048 | 8192 | 56.473 | 2.31% | 2.56% | 4.96% | 0.99201 | 0 |
| Cycles | 1,024 | 9042 | 10.734 | 1.65% | 3.39% | 4.17% | 0.99207 | 4.77e-06 |

Median render and EXR time at passing settings was 59.318 s for MacPoly at 2,048 requested samples and 10.730 s for Cycles at 1,024 fixed samples. MacPoly took 5.53 times as long in this replay. These are two trials per engine on one scene with background CPU work. The settings meet a common threshold but the errors differ. Neither the fastest possible setting nor a general speed ratio has been established.
