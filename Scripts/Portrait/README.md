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

## Groom study

Use the two static Milestone 3 packages at their original scale and pose.
Keep the license and credit alongside any copy. These scripts use the existing
groom model and MacPoly libraries. They do not add a Studio rig or a file format.

```sh
export PRODUCTS="$PWD/.build/DerivedData/Build/Products/Debug"
Scripts/Portrait/grooms.sh build .build/Eyes/Optical.macpoly .build/Mira/Mira.macpoly .build/Hair
Scripts/Portrait/grooms.sh check .build/Hair
Scripts/Portrait/grooms.sh measure .build/Hair/Lee.macpoly .build/Hair/Mira.macpoly 64000 500000
```

Use matching Apple silicon products with testing enabled for the MCP check.
Use a fresh destination and run check once per output. The optional stress
sizes exercise a separate default cube. The larger one builds three million
strand triangles in memory. No ray tracing commands are submitted by measure.

### Editing

Open Lee.macpoly or Mira.macpoly, select Scalp and use the existing
[groom brushes](../../docs/HAIR.md). The generator binds peach fuzz to the
evaluated head and other guides to separate fitted meshes under the head.
The wet margins and gaze pivots follow rigid turns. The lash strips follow
the study's fixed lid rings. An animated Studio lid needs its own deformation
binding. The scan has a few folded seam faces. The generator omits these
only in a temporary surface index. Some projection-based brushes may
therefore fail on the original skin. Use the fitted scalp for the comb test.

An optional final JSON argument to build controls new layers. For example,
this reduces the number of crown guides, changes their angle by five degrees
and paints a soft exclusion at the crown.

```json
{"layers":{"Scalp":{"density":0.8,"length":0.94,"radius":0.92,"tone":1.08,"tilt":5,"paint":[{"center":[0,116,-71],"radius":24,"opacity":0}]}}}
```

Layer keys are `Scalp`, `Part`, `Hairline`, `Temples` (Lee only), `Brow guides`,
`Upper lashes`, `Lower lashes` and `Fuzz`. Length, radius, density and tone
multiply the defaults. Tone scales linear color per layer. Tilt rotates around
the local surface normal. Dabs use head-local millimetres and opacity from
zero to one. They redistribute the requested count within anatomical masks.
Each layer has a separate repeatable stream derived from the optional
top-level integer `seed`. Existing bound guides take priority on regeneration.
To restyle from scratch start with the optical packages. Use `{"fiber":true}`
to enable the experimental Hair response on newly generated strand materials.

[comb.py](comb.py) calls `scene.tools.mesh_groom` to set one child per guide
and 0.44 clumping, then combs the crown. [CheckGrooms.swift](CheckGrooms.swift)
compares a native transaction, the MCP `mesh_groom` tool and the script output.
It exercises invalid input, undo, redo, reload, regeneration, head rotation
and root positions on the evaluated hosts. It uses the built CLI scripting
interface and an in-memory MCP host. It does not exercise GUI pointer input.

### Lighting and costs

The default scene uses ordinary materials so existing installations can reopen
and render the same portraits. Hair is opt-in through the existing closure or
positive hair roughness. The Metal path tracer derives the strand direction
from increasing UV V. Under direct lights it separates the pale surface
reflection, light transmitted through the fibre and a broader coloured
return. Hair roughness controls the spread. Shadow rays accumulate the
strand tint at each crossing. The single traversal stops at solid geometry
and defers to the ordered walk for mixed cutouts and translucent materials.

For compatible grooms and skinned Studio filament layers the Metal path
tracer intersects round cubic Bézier curves. It reconstructs each centerline
from the evaluated rings, follows the taper and uses the tangent at the hit
for direct lighting. Thin tips transmit more of the light through each
shadow crossing. The optical depth scales with the local radius in groom
space relative to 70 μm, bounded between 0.24 and 2.25 times the reference.
Direct lighting also estimates the path through the fibre from the viewing
angle. See [Curved strands](../Iona/README.md#curved-strands)
for the eligibility rules. Environment and indirect bounces still use
surface shading. The direct lobes approximate scattering in a cylinder.
Preflight retains `MATERIAL_APPROXIMATION`. CPU, raster and interchange
continue to use mesh geometry. Metal tile keys add `-fiber-v4` for Hair,
including shutter samples. Settings-only sequence and source EXR revisions
are `vg` and `dg` for all path-traced jobs.

One M4 Pro run, Debug libraries at the 7371e2eee base with the Hair patch.
Times cover SceneEvaluator only. Sizes sum the device's uncompacted per-mesh
bottom-level acceleration structure requirements. They exclude scratch,
top-level structures and texture or vertex memory. Sampling in the viewport
can change the totals slightly. Each portrait uses multiple grooms.

| Input | Strand triangles | Unique triangles | BLAS bytes | Evaluation seconds |
| --- | ---: | ---: | ---: | ---: |
| Lee viewport | 947,160 | 1,058,048 | 100,602,624 | 6.78 |
| Lee full | 947,160 | 1,058,048 | 100,602,624 | 6.23 |
| Mira viewport | 716,934 | 823,502 | 78,275,520 | 7.76 |
| Mira full | 1,044,300 | 1,150,868 | 109,453,248 | 15.02 |
| 64,000 segments, viewport | 384,000 | 384,012 | 36,573,568 | 4.54 |
| 500,000 segments, full | 3,000,000 | 3,000,012 | 285,716,480 | 23.75 |

Matched comparisons used signed MacPoly 49fbf0b83, frame 1, six bounces,
no shutter, depth of field or glow. Front and ThreeQuarter were 384 × 480
at 48 spp, Profile 320 × 400 at 40 spp, Eyes 560 × 224 at 64 spp with
denoising both on and off. The raster comparison used four samples.
All regular shots finished without warnings. The rear hair reaches the
profile framing edge. The hairline and nape still have some abrupt edges.
Subpixel strands sparkle in raster and denoising softens fine hairs.

A separate earlier groom compared the installed Hair accent with the private
Metal change at 192 × 240 and 24 spp. Both CLIs reported the original
Hair approximation notice. The updated wording was tested separately.
Both optical controls at 160 × 200 and 16 spp remained byte-identical.
No graphics reset was reported in these runs.

## Portrait Studio

Open a groomed static portrait, then choose **Asset Library → Studios →
Portrait Studio**. Select the head mesh and the two iris objects. Choose
Front, Three-quarter or Profile and Neutral or Rim-lit. For the supplied
studies, check **Exclude other lights from renders** so the old key, fill
and rim do not double the exposure. Click **Set Up Portrait Studio**.
Render from the active camera. To reverse all changes use Undo once.

The same operation is available through MCP `studio_stage_scene` and the
generated clients. The MCP arguments for an example mesh named Head are

```json
{
  "style": "portraitRim",
  "subject": "Head",
  "leftEye": "Left iris",
  "rightEye": "Right iris",
  "view": "threeQuarter",
  "muteOtherLights": true
}
```

Use names or object UUIDs. Both eyes and the subject are required. Supply
an object with its origin at each iris. The stage uses head-local +Y up and
+Z forward. Omit the product-only `includeCyclorama` option. Use
`portraitNeutral` for the lower strip intensity. The view defaults to
`threeQuarter`. Other scene lights remain enabled by default. Muting
sets their render flags off and preserves their viewport flags. To recover
a previous lighting arrangement use Undo or restore the render flags.

[portrait.py](portrait.py) exercises the same tool from Python.

```python
scene.tools.studio_stage_scene(
    style="portraitNeutral", subject="Head", left_eye="Left iris",
    right_eye="Right iris", view="profile", mute_other_lights=True,
)
```

The stage frames the chosen head and renderable descendant meshes at
their authored transforms. Full modifier geometry, strand children and tube
radii contribute to the projection. The framing ignores bust vertices more
than 2.35 eye spacings below the eye line and keeps long strand tips.
A separate prop outside the head hierarchy does not affect framing.
Apply unsupported instances first. Reapply after changing the pose or hair.
There is no tracking of an animated head or automatic discovery of anatomical
landmarks on a body mesh. The camera focus does follow its target object.

The 85 mm lens uses horizontal sensor fit, a 4:5 frame, f/5.6 and the nearer
iris depth along the optical axis. The project size becomes 1600 × 2000.
An explicit render aperture or focus override takes priority for that shot.
The neutral and rim-lit options share camera, exposure, gray background,
key and fill. All three rectangles cast shadows. The mirrored key and fill
have equal area and distance to their aim point and a 4:1 power ratio.
The rear strip changes from 1.5 to 9. No creative grade is added.

The rig uses stable IDs derived from the root collection and role. Renaming
a rig light does not lose it. A user copy has an independent ID. Prefixes
alone no longer grant deletion rights, including for older unmarked product
studios. Inspect an old set manually before restaging. Reapplying a portrait
updates the owned lights and camera in place. Unlock the rig before editing.
A product backdrop belonging to this studio is removed on a portrait switch.

### Reproduce and check the portrait series

Use matching Debug libraries and CLI from the private build. The editor
check also needs the Debug app from the same build. Each study or check
destination must be new. The script and MCP tests use the original projects
as read-only inputs. The editor harness invokes the native button action
without launching the app or simulating pointer events.

```sh
export PRODUCTS="$PWD/.build/DerivedData/Build/Products/Debug"
Scripts/Portrait/stage.sh build .build/Hair .build/Scenes
Scripts/Portrait/stage.sh check .build/Hair .build/Scenes .build/Checked
Scripts/Portrait/stage.sh editor .build/Hair .build/Scenes .build/Checked
python3 Scripts/Portrait/stage_render.py .build/Scenes .build/Pilots \
  --cli "$CLI" --revision "$CLI_REVISION" --views front
python3 Scripts/Portrait/stage_render.py .build/Scenes .build/Full \
  --cli "$CLI" --revision "$CLI_REVISION" --width 1600 --samples 48
```

Set CLI and CLI_REVISION to the actual rendering binary and its source
revision. The renderer uses the saved camera focus, six bounces, MacPoly
denoising, no shutter and no glow. Each render runs serially. The runner
stops on a warning, unexpected resolution, sample count or CPU fallback.
Review the small pair before increasing the resolution. Keep the source
credit and license with exported studies.

### Measured study

The authoring baseline was 4e5611465 plus the Portrait Studio changes.
The signed 49fbf0b83 CLI rendered all twelve saved projects sequentially on
an M4 Pro. Each report confirmed hardware ray tracing and no warnings.
These are single runs, including the cost of the unmodified Milestone 4
hair and skin. They do not establish an orbit rate or a warm-run median.

| Subject | Front, neutral / rim | Three-quarter, neutral / rim | Profile, neutral / rim |
| --- | --- | --- | --- |
| Lee | 24.05 / 27.12 s | 20.78 / 21.26 s | 13.92 / 14.80 s |
| Mira | 60.69 / 60.67 s | 62.42 / 54.60 s | 45.61 / 44.42 s |

Peak process RSS was 2,443,640,832 bytes. In separate 240 × 300 tests
at 16 samples and four bounces with denoising off, disabling shadows one
light at a time increased mean image brightness for both portraits. Key,
fill and rim changed Lee by 3.18%, 1.11% and 8.76% and Mira by 7.93%,
5.09% and 5.94%. The two head studies keep their original hairlines.
Individual hairs can still look coarse at full resolution. Mira’s ear
is mostly covered by her hairstyle.

## Hairline and part refinement

Use the original rim-lit Portrait Studio scenes as input. This optional
pass writes six new native packages to a fresh directory. It preserves
the existing groom guides, including hand edits, and uses the original
camera, focus, lights, eye and skin assets. The only existing material
change is the Undercoat roughness (0.94). Each new layer is a native
groom on a fitted mesh parented to the portrait head.

```sh
Scripts/Portrait/grooms.sh detail .build/Scenes .build/Detail
python3 Scripts/Portrait/check_detail.py .build/Scenes .build/Detail
python3 Scripts/Portrait/stage_render.py .build/Detail .build/DetailPreview \
  --cli "$CLI" --revision "$CLI_REVISION" --lights Rim --width 384 --samples 48

# Exercise editing, undo, redo, reopen and a head turn on disposable copies.
mkdir .build/DetailChecks
for name in Lee Mira; do
  cp -R ".build/Detail/${name}-front-Rim.macpoly" ".build/DetailChecks/$name.macpoly"
done
Scripts/Portrait/grooms.sh check .build/DetailChecks
```

The extra layers use independent seeds. Soft hairline grows single fine
strands with varied root density and lift. Layered part puts more curves
near the visible end of the part. Swept fringe groups the arcs by the
root angle and varies length and curl within each group. Lee also has a
short Taper layer behind the ears. These dimensions and curves are fitted
to the two static studies. A moving Character Studio head needs its own
skinned anchors.

The package check compares the original scene objects, groom data,
mesh and image files, materials and render settings. It requires the same
groom data in all three angles for each subject. The editing check compares
a crown comb stroke across native transactions, MCP and Python and verifies
root attachment for every layer, including the new ones.

In the paired test, 23,770 Lee roots and 16,940 Mira roots passed the
attachment check. The new layers added 76,500 and 84,360 evaluated
segments respectively. The 384 × 480 three-quarter comparison with the
signed 49fbf0b83 CLI took 1.72 to 2.85 seconds for Lee and 3.22 to 3.60
seconds for Mira (original to revised, single runs under concurrent CPU
load). Inspect the full front images at 100% as well. The short cut
still has a distinct edge behind the ear and the longer cut can look
wispy at the ends.

## Crown and ends

This optional pass combs existing guides in the six refined portraits.
Start from the `detail` output each time. Applying the displacement twice
would compound it. Use a new output directory for each step.

```sh
Scripts/Portrait/grooms.sh finish .build/Detail .build/Finish
python3 Scripts/Portrait/check_finish.py .build/Detail .build/Finish
python3 Scripts/Portrait/stage_render.py .build/Finish .build/FinishPreview \
  --cli "$CLI" --revision "$CLI_REVISION" --lights Rim --width 384 --samples 48
```

To repeat the editing test above, copy the two front packages from
`.build/Finish` into a fresh check directory and run `grooms.sh check`
there. The layers are ordinary editable grooms. Select the Scalp object
and use the Comb brush, the MCP `mesh_groom` stroke action or the Python
`scene.tools.mesh_groom` call in [comb.py](comb.py).

- Lee uses the upper segments of Scalp, Part, Layered part and Hairline.
  Points at or below 74 mm in local Y stay put. A turn about an offset
  crown and staggered crests vary the direction across the top.
- Mira uses Scalp and Swept fringe below −40 mm in local Y. Neighbouring
  ends share a curved cut line with some variation from their original
  lengths. The middle 90% of Scalp guide tip heights spanned about 46 mm
  before the pass and 24 mm afterwards. This excludes generated children.

The authoring command checks attachment roots, segment counts, matching
guide geometry across views and package reopen. The package comparison
requires the same scene outside the selected grooms, including identical
mesh, image, material and render files. These are static, head-local
adjustments for Lee and Mira. No new guides, simulation or Studio rig
changes are involved.

## Moving Studio eyes and lash verification

This independent comparison uses the **pre-lash** Studio libraries. The v7
baseline is `f78172192` (same product sources as `0d2690f66`). Set
`PRODUCTS` to a matching Apple silicon Build/Products/Debug or Release folder.
Use an unmodified, detailed natural v7 portrait recipe with portrait materials
on. Theo and Robin below denote the shared, locally staged v7 derivatives.
No character data is bundled with this study.

```sh
review=Scripts/Portrait/optics.sh
"$review" build
"$review" /tmp/theo-check "$THEO" check 7.5 8 8.5 21
"$review" /tmp/robin-check "$ROBIN" check 16 34 38 48 62
"$review" /tmp/robin-edit "$ROBIN" edit 16 62
"$review" /tmp/theo-edit "$THEO" edit 8 21
"$review" /tmp/theo-delivery "$THEO" export
"$review" /tmp/robin-delivery "$ROBIN" export
"$review" /tmp/theo-lids "$THEO" coverage 8 18 19 20 21 22 23 24
"$review" /tmp/robin-lids "$ROBIN" coverage 16 59 60 61 62 63 64 65 66 67 68 69
"$review" /tmp/theo-metal "$THEO" metal 8 21
"$review" /tmp/robin-metal "$ROBIN" metal 16 62
```

Each run needs a new directory. The script never edits the input. For the
earlier v5 controls with libraries from `46514bb4b`, append `--legacy` to
`check` or a render action to compare the whole optical treatment. The
native v7 preview already includes the surface work. The review adds only
`StudioOptics.applyLashes(to:bodyID:)` and stops if the source already has
the generated lash material. Do not run the study pass on top of the
integrated product. The product owns its own generation and face editing.

- `check` reopens a native package, compares original geometry, UVs, paint,
  modifiers, rig, controls, morphs and visible vertex positions, then checks
  every lash root against its animated skin triangle. It includes the peak
  left blink. An existing groom on the body is preserved and the adapter skips
  fitting. The lash sampler requires a shared head influence at each root.
- `edit` inserts the character and changes eye spacing and height using the
  native face command. The script applies the extra refit step and measures
  attachment after saving and reopening. The product hook belongs inside
  `FigureShape.faceCommand` after dentition, before applying position and
  expression changes. Identify generated geometry independently of user
  material names. The helper assumes the original triangular rings.
- `export` exercises Studio delivery and its GLB reimport audit. The lash
  triangles carry weights and morphs. Scalp strand instances, the skin profile
  and the exact wet-eye highlights remain renderer dependent.
- `coverage` isolates lash visibility by comparing software renders with the
  same face shading. It counts pixels differing by at least eight intensity
  levels on each side. `stills` accepts integer frames and `motion` writes
  every software frame. `metal` requires hardware ray tracing and renders
  sequential 576 × 288 pairs with 32 samples per pixel. The tracking camera
  and two area lights are review settings. Only the documented strand
  lighting approximation is expected.
