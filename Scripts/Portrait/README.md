# Portrait baseline

This is the first study in the [portrait plan](../../specs/PORTRAIT_RENDERING_PLAN.md).
The [skin comparison](#skin-comparison) builds on the same rig. No source images, models or rendered examples are stored in Git.

## Reproduce

Run from the repository root on an Apple silicon Mac with Xcode and an existing
Release build of MacPoly. PRODUCTS can point to another compatible Release
directory containing the Swift modules, libraries and CLI. Use new output
directories for each run.

```sh
export PRODUCTS="$PWD/.build/DerivedData/Build/Products/Release"
bash Scripts/Portrait/study.sh build
python3 Scripts/Portrait/test_study.py -v
bash Scripts/Portrait/study.sh synthetic .build/Control
```

The control uses MacPoly's generated figure, a procedural grid and a clay
surface. It exercises persistence without any downloaded data. The tests cover
camera and light setup, missing embedded images, refusal to overwrite an
existing study and refusal of an unknown archive.

For the real study, review [the credit and license](CREDIT.md) first. This is the
LPS Head distribution from the [McGuire archive](https://casual-effects.com/data/).
The script checks the archive SHA-256 before unpacking. Keep the attribution
files alongside the native packages and images. CC BY 3.0 allows commercial
adaptations and sharing with attribution. The archive supplies no separate
permission for identity-based advertising or endorsements.

```sh
curl -fL https://casual-effects.com/g3d/data10/research/model/lpshead/lpshead.zip -o .build/lpshead.zip
bash Scripts/Portrait/study.sh scan .build/HeadStudy .build/lpshead.zip
bash Scripts/Portrait/study.sh verify .build/HeadStudy
# Set RUNTIME_REVISION to the commit that built PRODUCTS.
bash Scripts/Portrait/study.sh render .build/HeadStudy .build/HeadRenders --runtime-revision "${RUNTIME_REVISION:?}"
```

Open Head-4096.macpoly or Head-2048.macpoly and choose Front, ThreeQuarter
or Profile in the camera list. Use Realistic rendering. Toggle the Rim light
for a backlight comparison. The default is ThreeQuarter with all three lights.
The render script uses 96 samples at 640 × 800 for matched comparisons, with
glow, denoising, motion blur and depth of field disabled. The saved settings
use 32 samples at 800 × 1000. Use the CLI for exact replication, since this
version does not persist the scene glow switch. Render verification requires
hardware ray tracing. Keep this job separate from other GPU benchmarks.

## Asset and scale

- The OBJ is Y up and faces +Z. Treat source units as meters based on the
  0.421 m bust height and approximately 0.245 m crown-to-chin span. Scale
  is an estimate. Eye spacing is unverified because both eyelids are closed.
  Use a separate open-eye asset before accepting eye shading.
- Group switches describe one skin. Import as a single UV mesh. The source
  contains 8,844 vertices, 8,842 quads and no authored vertex normals. Three
  folded quads fail the native projection test. Split those on the shorter
  diagonal while preserving corner UVs. Smooth shade all faces and add one
  editable subdivision level. The result has 8,845 base faces.
- Color comes from the 4096 square Lambertian JPEG as sRGB. Independent
  verification of de-lighting is unavailable. Derive a linear tangent normal
  from the 6000 square 16-bit height map by central differences after resizing.
  The gain is an artistic estimate. No measured roughness, separate eyes,
  displacement geometry or scattering mask is provided. Use roughness 0.48,
  zero metal and zero subsurface for the control.
- Each variant shares identical lights, camera transforms, geometry and UVs.
  Cameras use an 85 mm lens and a fixed target in mesh coordinates. The
  512 square UV grid and neutral clay use the same rig. The author checks
  a save/read round trip, removes the extracted inputs and verifies again
  in a new process. The original archive stays available for rebuilding.

## First run

Source base a1a6197dd, linked libraries and CLI 3c2105b8a, MacPoly 9.6.0,
Apple M4 Pro. All 14 CLI runs reported hardware ray tracing with no warnings.
The frontal, three-quarter and profile 4K-map pictures took 0.679, 0.636
and 0.649 seconds respectively at 640 × 800. The projection, UV alignment
and silhouettes were visually checked against the supplied reference.
The ear remains opaque in this baseline.

| Color and normal | RGBA8 base levels | Median render time | Median peak process RSS |
| --- | ---: | ---: | ---: |
| 2048 square | 32 MiB | 0.285 s | 256 MiB |
| 4096 square | 128 MiB | 0.528 s | 510 MiB |

Each size has one warm-up followed by three interleaved CLI launches at
400 × 500 and 32 samples. Times are CLI-reported elapsed seconds. RSS is
from macOS time -l and includes the whole process. The map column counts
two individual four-byte slices before mipmaps. Neither number measures
total Metal residency. Use 2K for iteration and 4K for final inspection.
The JSON report records the source checkout HEAD separately from the
caller-supplied runtime revision. During development HEAD is the base of
any uncommitted script edits.

## Skin comparison

Use a build with the [skin profile](../../docs/REAL_MATERIALS.md#skin-at-portrait-scale)
and the directory that contains the original Head-4096.macpoly study, its credit
and its license. Use fresh output paths. Set PRODUCTS to the build directory.

```sh
bash Scripts/Portrait/study.sh skin .build/Scan .build/Skin
python3 Scripts/Portrait/render.py .build/Skin .build/SkinFrames --skin --runtime-revision "$(git rev-parse HEAD)"
```

Open Review.html in the output folder. The generator saves and reopens
13 documents. The renderer checks 19 MacPoly hardware captures, including
a byte comparison of the original surface and zero strength. A separate rim
setup aims the light at the visible ear. All variants within a pair share
lights, camera, object transforms, texture resolution, exposure and sampling.
The three preset comparisons replace the scan maps with MacPoly library maps.

This is direct diffusion, with a normalized exponential distance sample per
channel and correlated directions. An inward segment and the first outward
hit check the same instance and submesh. Failed probes retain local diffuse.
Backlight uses a first exit up to six times the longest channel distance.
Surface probes stop at 25 mm. These geometric checks assume consistently
wound faces. They cannot establish topology for every intersecting shell
within a single submesh. Visibility rays treat blockers as opaque. The skin
profile works on opaque nontransmitting surfaces outside the anime shader.
Specular lighting stays local. No separate pore map is synthesized.

On the M4 Pro the Debug CLI reported the following single-run times at
480 × 600, 96 samples, four bounces, no bloom or denoising. The scan used
the same 4K color and normal maps in each capture. Builds ran concurrently,
so these timings describe the study only.

| View | Off | Existing glow | Skin |
| --- | ---: | ---: | ---: |
| Front | 5.38 s | 4.89 s | 6.67 s |
| Three-quarter | 7.36 s | 7.50 s | 8.21 s |
| Profile | 4.79 s | 5.29 s | 8.32 s |
| Rim | 6.33 s | 7.38 s | 9.61 s |

The initial backlight test reported a graphics reset. After bounding work
per command, the same scene passed at 256 × 320 and 480 × 600. All 19
comparison captures reported hardware tracing with no warnings. At 160 × 200,
16 samples, wax, jade and all three skin presets without profiles matched
the earlier 3c2105b8a runtime byte for byte. Keep the scan and outputs local.

## Optical eyes

On the same machine, point PRODUCTS at a compatible product directory and run
the following from the repository root. The source directory holds the M2
Skin.macpoly and attribution files. Use a new destination. The last command
uses Debug modules with testing enabled for the in-process MCP registry.

```sh
bash Scripts/Portrait/study.sh eyes .build/Skin .build/Eyes
python3 Scripts/Portrait/render.py .build/Eyes .build/EyeRenders --eyes --runtime-revision "$CLI_REVISION"
PRODUCTS="$PWD/.build/DerivedData/Build/Products/Debug" bash Scripts/Portrait/study.sh check-eyes .build/Eyes
```

Set CLI_REVISION to the commit of the CLI being tested. The serial render
suite stops on any warning, retaining the CLI report. It captures all three
portrait views, both eyes together and the right eye at 68° with four and
eight bounces. The generator checks the scan mesh after normalizing its
per-import ID. Keep both credit files with local packages and renders.

Open Optical.macpoly, pick the Eyes, Detail or Grazing camera and use
Realistic for final reflections. Closed preserves the original geometry.
Base opens the lids with plain eyes. Softbox moves only Key. Look aims
both eyes at (325, −6, 1200) mm in head space. Scripted adds warm irises
and opens each pupil from 2.18 to 2.75 mm radius at that gaze.

| Edit | Native inspector | MCP automation_run v1 | Python |
| --- | --- | --- | --- |
| Fit | Right gaze or Left gaze → Transform, translation and uniform scale | object.transform with id, translation in metres and scale | fit_eye with center and radius in mm |
| Gaze | Same pivot, local XYZ rotation in degrees | object.transform with degrees | fit_eye with target in mm |
| Pupil | Right pupil or Left pupil → scale X and Y equally | object.transform with scale [factor,factor,1] | fit_eye with pupil in mm |
| Iris tint | UV & Materials → Iris → Base Color | material.set with materialID and settings.baseColor | scene.find_material("Iris").set(base_color=rgba) |

Use objects.list and materials.list to resolve IDs in each document.
[aim.py](aim.py) shows the script edit and [CheckEyes.swift](CheckEyes.swift)
builds the matching request. The check compares native transactions, a
reopened script result and the MCP registry, including one undo and redo.
It checks the cap seams, pole normals, layer order and fixed wet margins.
For live editing, keep the pivot's scale uniform. The lids have a fixed
fit and large adjustments can intersect them.

The static scan has no separable eyes. Only on a working copy, trace two
34-point socket loops, remove their enclosed patches, and rebuild smooth
lid strips. Each 14.4 mm globe looks along local +Z with +Y up. Right and
left centers in mm are (−31.45, −6.95, 2.00) and (31.45, −6.50, 2.65).
A 6 mm iris recess sits inside a closed corneal cap of curvature radius
8.5 mm. A shared clear medium extends behind the recessed iris to avoid
the false internal reflection seen at 68° with an air gap. IOR 1.376 stays
above the tracer's water cutoff of 1.361. The highlights come from the
existing rectangular lamps. Raster shows the textured iris but lacks the
same transmitted depth and reflected key. Evaluate optics in Realistic.

The scan remains independent of Character Studio. For a rigged adaptation,
supply head-local pivots and fit each socket on its own topology. Preserve
head weights and morph IDs. Studio owns gaze animation and blink deformations,
including moving the wet strip with the lid. Do not use these scan vertex
loops on a generated character. Native shading is the reference for review.

### M3 measurements

Source 844a50ea9, MacPoly 9.6.0 Debug runtime 0bcf5e649 on the M4 Pro.
Single hardware-traced samples of elapsed time at 240 × 300, 32 spp, four
bounces and native denoising, with other CPU activity on the machine.

| Camera | Closed | Optical |
| --- | ---: | ---: |
| Front | 5.15 s | 7.11 s |
| Three-quarter | 5.48 s | 6.79 s |
| Profile | 5.10 s | 7.53 s |

These six checks completed without warnings. At 720 × 292, 160 spp and
eight bounces, the closed and moved-key shots each reported one recovered
graphics reset. Both completed, as did the other four close-ups. The cause
is unresolved. Keep warning checks enabled.

## Mira

Mira is an adult female character sculpted on the local optical study.
She has a new document ID. The generator changes the head and neck
shape, bakes skin pigment in the original UV layout and softens normal
detail. It retains the 272 new lid vertices, eye components, lights and
cameras. Use the same controls as above. This is a static portrait and
uses the same licensed source, with no additional scan or hair assets.

```sh
bash Scripts/Portrait/study.sh mira .build/Eyes .build/Mira
python3 Scripts/Portrait/render.py .build/Mira .build/MiraRenders --mira --runtime-revision "$CLI_REVISION"
PRODUCTS="$PWD/.build/DerivedData/Build/Products/Debug" bash Scripts/Portrait/study.sh check-eyes .build/Eyes .build/Mira
```

Mira.macpoly opens with the original blue-green eyes. The separate
Scripted.macpoly shows the amber side glance. Keep CREDIT.md and the
license with the study.
