# Fitted head studies

Open an editable Phase XVII head in MacPoly. Choose **File → Character Studio… → Scene portrait…**. The editor recognizes the complete set of 45 independent shapes on the unrigged study. Use **Three views**, choose **Cheeks**, and set **Cheek compression lines** to 65%. Press **Apply to Scene** after the preview finishes. Undo returns to the previous weight. Signed anatomy values cover −100 to 100 percent. The fitted refinements run from 0 to 100 percent. Locks protect staged edits in this window.

The shot has its own timeline. The twelve animated controls including Blink, Smile and Gaze stay on that timeline. Missing or duplicated required shapes disable recognition. A solo, muted, animated or linked sculpt control prevents unsafe edits. Each material variant is a separate scene. The photographic fit step runs in the accompanying local study scripts. These projects do not require a full body, a fitted hair object or an Iona draft.

For MCP, use `scene_inspect` with `match` set to `Head II`, then `shape_key_set_weight` with the returned object ID, `shapeKey` set to `Cheek compression lines` and `weight` set to `0.65`. Inspect again and use `scene_undo` to restore. The Python equivalent is `scene.tools.shape_key_set_weight(object=target, shape_key="Cheek compression lines", weight=0.65)` with `tools.run` permission. See [sliders.py](sliders.py) for a complete example. These use the ordinary shape operations already available to clients. Use the rigged character tools for full-body figures.

Run `bash Scripts/Iona/HeadStudy/check.sh "$products" "$project"` from the checkout with a testable Debug build and an unchanged study package. The check covers range entry, lock and reset, missing and duplicate controls, three-camera rendering, undo and redo, an invalid MCP shape and the Python result. The UI is exercised offscreen.

## Optional finish controls

On a saved study with **Brow finesse**, **Eye • rest**, **Surface • volume** and **Surface • contour**, use [the sculpt controls and their script equivalents](../../../docs/CHARACTER_STUDIO_MCP.md#tune-brows-and-lids-on-a-fitted-head). The check below expects all 45 base controls, four finish keys, four photo keys and twelve animated shapes. It edits a disposable in-memory snapshot and uses fresh output paths. Omit the last argument for the original Phase XVII fixture.

```sh
bash Scripts/Iona/HeadStudy/check.sh "$debugProducts" "$portrait" --finish
```

## Eyelid contact on the four private portraits

Select a portrait in **File → Character Studio…**, use MCP `scene_new` with e.g. `template="kenji"`, or use `macpoly script run <script.py> --template kenji`. Play the active take. The iris should remain visible through the narrowing aperture until the lids meet. Closure happens at frame 17 for Kenji and Evan, 15 for Amara and 16 for Priya. The [same sculpt operations](../../../docs/CHARACTER_STUDIO_MCP.md#tune-brows-and-lids-on-a-fitted-head) remain available across all three hosts. The 66th shape, **Lid contact**, follows **Blink** through a property driver and stays off the sculpt panel. There is no extra artist slider, recipe field or new tool.

The original 65-key projects are local inputs. The builder verifies their manifests before using their specific face grid, lash indices and optical layers. With matching optimized libraries, NumPy and SciPy available locally, run from the checkout root. Both destination folders must be new.

```sh
PRODUCTS="$releaseProducts" PYTHON=python3 bash Scripts/Iona/HeadStudy/LidContact/run.sh "$study37" "$study38"
bash Scripts/Iona/prepare-starters.sh --contact "$study38"
```

It measures the closed-lid depth, spreads the outer fold adjustment in physical space, moves each whole lash with its root, and estimates clearance across a grid of gaze values. The optical surfaces move forward during partial closure. The correction is zero at rest and full closure. This is a fitted corrective for these four heads, not a collision solver. The fixed rest thumbnails come from the matching input study. For a different topology or take, remeasure and check new renders before approving any kit.

The builder reopens all four projects and checks the native driver, undo/redo, unchanged clips, materials and grooms. It samples both eyes at 145 times on each take. The depth checks compare optical sheets to the white and closed face surfaces in the forward direction. They do not certify arbitrary edits. Re-run the [gallery checks](../README.md#local-portrait-gallery) with `MACPOLY_CHECK_CONTACT=1` on the native probe and `--contact` as the last argument to each `check-starters.py` command. For the editable controls run

```sh
bash Scripts/Iona/HeadStudy/check.sh "$debugProducts" "$study38/Projects/Kenji.macpoly" --contact
```

For body attachment, compile `BodyCheck.swift` as in `../Ensemble/check.sh`, set `MACPOLY_CHECK_CONTACT=1` on that probe, and pass `--contact` to `Ensemble/hosts.py`. The native check uses the reopened body's active take. Earlier studies retain their original shape counts and test modes.

## Mapped skin in Phase XIX

Open one of the fitted head studies, choose **File → Character Studio… → Scene portrait… → Skin** and turn on **Path trace** to see the scattering. Subsurface scales the diffusion mask. Roughness scales the green channel of the finish map. Pore detail scales the normal map. Try 0.57, 0.86 and 0.75 respectively. **Original** shows the stored material. **Reset skin** discards this panel’s edits while retaining any staged sculpt work. Review and **Apply to Scene** for one undoable edit.

The panel recognizes a fitted study with its own first-slot complexion, an existing skin profile, color, normal and metallic/roughness maps, and no material graph or keyed roughness. A shared material can affect other objects, so use the material editor for shared surfaces. The maps are embedded in the project. Reconstructing them from portrait photographs still runs outside the app.

Use the existing **automation_run** MCP tool with a version 1 JSON string in its **request** field. Read the material ID from **macpoly://scene/summary** and substitute it in this example.

```json
{"version":1,"commands":[{"op":"material.set","materialID":"<Complexion UUID>","settings":{"subsurface":0.57,"roughness":0.86,"skinDetail":0.75}}]}
```

In [Python](complexion.py) use `scene.material_set(material_id=skin.id, settings=values)` with `material.read` and `material.edit`. These are the existing material commands. They operate directly on the requested material, including shared materials. The ranges are 0–1 for subsurface and roughness and 0–2 for detail. Check invalid values and undo with [the MCP replay](complexion-mcp.py). Run `bash Scripts/Iona/HeadStudy/check-complexion.sh "$products" "$project"` on an unchanged XIX head with a testable Debug build containing the app and CLI.

## Fitted tear film in Phase XXII

These four Head II projects use the same **File → Character Studio… → Scene portrait… → Eyes → Path trace** controls, MCP recipe and Python example as Phase XXI. Select the OIDN portrait finish to guide the denoiser with the pigment directly under a clear, smooth surface. The first refracted hit supplies the extra color information. This only affects the portrait denoiser. Ordinary renders and exported albedo passes keep the original first-hit behavior.

The iris texture uses the existing photo palette. A separate **Tear film** material on two curved strips follows the lower lids through the existing shape keys. The fitted strips are part of the head mesh. The eye sliders leave this material alone. For independent adjustments, select **Tear film** in the material editor and change Roughness. MCP can apply the same edit using `automation_run` with a `material.set` operation and the film's ID. Python can use `scene.material_set(material_id=scene.find_material("Tear film").id, settings={"roughness": 0.12})`. Changing roughness does not change the geometry. The fitting step runs offline on this specific head topology. There is no automatic retrofit of earlier heads or simulated tear flow.

## Curved corneas in Phase XXI

Open the fitted Head II project, select the head, then use **File → Character Studio… → Scene portrait… → Eyes → Path trace**. The clear cap has its own mesh faces and a Cornea material. Its IOR changes refraction through the cap and the reflected light. Roughness softens the highlights. Sclera brightness still affects the whites. **Apply to Scene** groups the edits for Undo. The cap follows the existing gaze, facial proportions and blinks. These four fitted projects already contain the geometry. Opening an older head leaves its topology intact.

For MCP use `automation_run` with this request serialized as JSON. Use the actual private material IDs from `macpoly://scene/summary`.

```json
{"version":1,"commands":[
  {"op":"material.set","materialID":"<Cornea UUID>","settings":{"ior":1.32,"roughness":0.12}},
  {"op":"material.set","materialID":"<Sclera UUID>","settings":{"baseColor":[0.84,0.84,0.84,1]}}
]}
```

The [Python example](eyes.py) uses the same two edits via `scene.material_set` on the supplied projects. Keep the cap fully transmissive. Leave the pigment materials independent. Run `check-eyes.sh` as below to check either layout. The supplied eye uses one air-to-fluid interface. Only the path tracer shows its optical behavior.

## Eye finish in Phase XX

Open a Phase XX project and choose **File → Character Studio… → Scene portrait… → Eyes**. Enable **Path trace**. Use the same lighting collection as your reference. Corneal IOR changes reflection strength and corneal roughness spreads the catchlight. Both sliders edit Iris and Pupil together. Sclera brightness changes the neutral multiplier on the whites while retaining the tinted texture. The separate Enamel material keeps the teeth unchanged. Reset eyes restores the opening values. Apply to Scene groups the staged changes into one undo step.

The fitted study must have the dedicated sclera maps and the matching corneal normal binding on the iris and pupil. The panel leaves shared, graph-driven and animated eye materials to their own editors. Earlier heads use a single material for enamel and sclera and keep their existing controls.

For MCP, get the three material IDs from `macpoly://scene/summary`. Pass the JSON below as the `request` string to `automation_run`. Use private materials for a single portrait. Direct material edits apply to every user of a material.

```json
{"version":1,"commands":[
  {"op":"material.set","materialID":"<Iris UUID>","settings":{"ior":1.32,"roughness":0.12}},
  {"op":"material.set","materialID":"<Pupil UUID>","settings":{"ior":1.32,"roughness":0.12}},
  {"op":"material.set","materialID":"<Sclera UUID>","settings":{"baseColor":[0.84,0.84,0.84,1]}}
]}
```

The [Python example](eyes.py) sends these three `scene.material_set` calls in one script with material.read and material.edit permissions. The existing material settings accept IOR from 1 to 5 and roughness and brightness from 0 to 1. Start near 1.3 for a wet surface. These portraits model reflection over an opaque iris using a shared tangent-space normal map. They have no refractive lens or iris depth parallax.

Run `bash Scripts/Iona/HeadStudy/check-eyes.sh "$products" "$project"` with a testable Debug build and a fresh Phase XX, XXI or XXII copy. The check compares Studio and Python document hashes, checks MCP readback on all materials, exercises invalid edits and checks undo/redo.

### Local replay for the four fitted heads

Run the [waterline study](Waterline/run.sh) from the checkout with matching testable Debug products. Set `PYTHON` to a local Python 3 interpreter with NumPy and `PRODUCTS` to the Debug products path if it differs from `.build/DD/Build/Products/Debug`.

```sh
bash Scripts/Iona/HeadStudy/Waterline/run.sh /path/to/Head-XXI /path/to/new-projects
```

This is a reproducibility fixture. The four package manifests are checked before relying on the existing vertex layout. The script reuses the per-photo pigment samples, fits the two strips to the intersection of the skin, sclera and curved cap, interpolates movement from the neighboring lid vertices, and checks the written snapshots. It writes a new directory. The resulting material IDs vary on each rebuild. The delivered projects already contain the editable results.

## Paired photographs on the current gallery

Use **Scene portrait… → Photo fit** with an original local Head II kit. The four additional relative shape keys work before and after adding a body. [Studio guide](../../../docs/CHARACTER_STUDIO.md#fit-the-face-from-photographs) · [MCP and Python](../../../docs/CHARACTER_STUDIO_MCP.md#fit-a-portrait-from-two-photos).

For the local check, use an untouched starter or its fitted body without a previous photo fit. Place both photos in the same private folder.

```sh
bash Scripts/Iona/Ensemble/check-photos.sh .build/DD/Build/Products/Debug \
    LocalAssets/CharacterStudio/Kenji.macpoly /path/to/front.png /path/to/side.png
```

The check exercises the offscreen panel, save and reopen, rejected changes, MCP review and the generated Python client. It compares all four persisted offset maps across the three workflows. Generated projects in the reported scratch folder can contain the two supplied pictures.

## Crown study

This is an offline art pass for the four private contact portraits and their matching walking projects. It preserves the source files. It does not install a gallery, add a brush or provide a general haircut from photographs. To replay with built MacPoly libraries, NumPy and SciPy, use a new output directory.

```sh
PRODUCTS="$releaseProducts" PYTHON=python3 bash Scripts/Iona/HeadStudy/Crown/run.sh "$study38" "$study39" "$study40"
```

The script checks both sets of source manifests. On the fitted head grid the last strip previously interpolated across the face atlas. The edit spans eight U coordinates per ring. It leaves the other UV layer, mapping flags and end caps alone. The checks compare the exact changed bytes between the two versions of each head because the walking project already has a different neckline.

Only long, curved guides receive the wave treatment. Evan meets both thresholds in this set. The solver groups nearby guides across colour layers, sweeps them around the temples and estimates clearance on the neutral skin grid. The clearance check samples guide points. Children, interpolation between points and wind can still cross skin. The scalp projection and styling curves assume the scale and axes of these fitted heads.

Open an output from **Walk** in **File → Character Studio → Scene portrait → Hair**. Try three children, clumping 0.325, luster 0.72 and breeze 0.75. Preview and apply. This creates a separate take. To automate the same edit, supply the character ID from `character_studio_inspect` to `character_studio_review` with `groom` set to the dictionary below. Inspect the proposed changes, then call `character_studio_apply` with the checkpoint and `accept=true`. In a permitted Python script the equivalent call is

```python
scene.tools.character_studio_edit(
    character=body_id,
    groom={"children": 3, "clump": 0.325, "luster": 0.72, "breeze": 0.75},
)
```

The **Projects** directory holds the original portrait takes with the same groom and UV repairs. Attach a body before using the walking character's hair controls.

## Outline study

The offline builder accepts the four **Crown** portraits, the corresponding walks, the original generated front images and the neutral front renders. Keep the source tree intact. All sixteen inputs are pinned in [source.sha256](Outline/source.sha256). This study uses CPU Vision landmarks and the same uniform-background contour measurement on each pair. Front silhouettes constrain span, lobe height and jaw width. Ear slant and insertion use the local mesh. The side views are for visual review only. This is calibrated to these portraits and does not establish a general fit for unseen photos.

From the repository root with local Release libraries and a Python environment containing NumPy, SciPy and OpenCV, choose a fresh output directory.

```sh
PRODUCTS="$releaseProducts" PYTHON="$python" bash Scripts/Iona/HeadStudy/Outline/run.sh "$crown" "$newFolder"
```

The builder revises two existing shape keys in **Projects** and **Walk**. It retains the original key IDs, motion, lids, groom and material assignments. It bounds the precision of changed offsets to a tenth of a micrometre to keep the portrait scene JSON within the existing package limit. It checks the patches for triangle reversal, saves and reopens, then checks the root loops against the head grid at rest and at twelve expression endpoints. The root check measures overlap, not a welded seam. No application installation or starter replacement is involved.

Open the resulting portrait and choose **File → Character Studio → Scene portrait → Sculpt → Profile**. Adjust **Helix span** or **Jaw and pinna**, then **Apply to Scene**. To reproduce the same edit from MCP use `shape_key_set_weight` with `{"object":"Head II","shapeKey":"Helix span","weight":0.65}`. The Python call is

```python
scene.tools.shape_key_set_weight(object="Head II", shape_key="Helix span", weight=0.65)
```

Use `scene_inspect` for the head ID when more than one head is present. These two 0–1 controls include earlier sculpt work. The original packages remain the exact previous version. The separate **Refit photos** operation does not re-run this offline contour measurement.

## Relight skin

Select a fitted Head II head in its portrait or walking project. Open **File → Character Studio → Scene portrait → Skin → Relight skin** and choose a treatment. Compare the eye sockets and cheeks in the front and three-quarter views. Choose **Apply to Scene**. Reset returns to the state when the panel opened.

- **Source** restores the embedded original color texture.
- **Even** uses the earlier broad shadow and color correction. It can soften freckles and lower lids.
- **Detail** estimates illumination over a wider area around the eyes and mouth. It preserves more local contrast in freckles and folds while reducing bright patches around the lips and bridge. It can retain shadows from the source. Check the face under a second light.
- **Soft lids** starts from Detail and reduces bands of shadow around the eyes while keeping fine texture. Compare the lower fold during a smile. Strong under-eye markings can convey age or likeness, so keep Detail if they matter to the portrait.

These are estimates for the 2304 × 2048 Head II chart. None can recover details absent from the source. The finish, scene lights, geometry, normal map, hair and animation stay unchanged. Each alternate is created once. Undo of the first application removes the new image. The alternate remains embedded after switching to another mode and reopening. Renamed, painted, replaced or shared maps can make this control unavailable. Older builds may show the saved texture without recognizing the control.

Inspect the portrait or attached character with `character_studio_inspect`. If `state.skinLightMode` is present, supply `character` and `skinLightMode` alone in `character_studio_review`. Choose `source`, `even`, `detail` or `softLids`. Apply the reviewed checkpoint with `character_studio_apply` and `accept` set to true. For Python, call `scene.tools.character_studio_edit(character=head, skin_light_mode="detail")` with the script's `tools.run` permission. See [light.py](light.py) for Source and Detail, or [soft-lids.py](soft-lids.py) to switch between Detail and Soft lids. Existing `relightSkin` callers see true for any corrected texture. Setting the boolean to true from Source selects Even. Setting it to false restores Source. Reapplying the current state or mixing a boolean with the mode is refused.

Run the following from the repository root with a testable Debug build and a single portrait project. A Source project tests Detail. A Detail project tests Soft lids. The test uses a private output folder and checks preview, reset, comparison, Apply, history, package readback, MCP review, Python rollback and matching document hashes.

```sh
bash Scripts/Iona/HeadStudy/check-light.sh "$debugProducts" "$portrait"
```

## Brow and lid fit for the private gallery

This offline pass rebuilds the existing four pairs of **Projects** and **Walk** documents. Supply the unchanged Studio-41 directory before the skin lighting pass. It contains the original front references and the two sets of packages. The builder refits the orbital region and applies the existing Relight skin operation last. A current local build with PolyEvaluation, PolyCore, PolyGeometry, PolyStorage, PolyMetal and PolyAutomation is required. Use a Python environment with NumPy, SciPy and OpenCV. From the checkout root run

```sh
PRODUCTS="$debugProducts" PYTHON=python3 bash Scripts/Iona/HeadStudy/ExpressionFrame/run.sh "$source41" "$newDirectory"
```

The source manifest and reference digests pin the chart and vertex layout. The script refuses an existing destination. It uses CPU Vision eye and eyebrow points, the visible boundary of each modeled eye, and local contrast against the forehead. The two eyes and outer brow tips can vary independently. The skin patch bridges the lower lid and cheek while carrying the tear line and optical surfaces through the eye adjustment. The brow fit follows 560 existing strands per head, including those sharing the lash material. The builder rounds changed offsets to a micrometre and softens the shadow and brow pigment in the fitted face chart. It leaves scalp guides, normal maps, shape IDs, cameras, lights, animation and the blink driver intact.

Select **Head II** and open **File → Character Studio → Scene portrait → Sculpt → Eyes**. Adjust **Brow finesse**, **Eye • rest** or **Lower lid roll**, then choose **Apply to Scene**. For the same weight through MCP use `shape_key_set_weight` with `{"object":"Head II","shapeKey":"Brow finesse","weight":0.65}`. In a Python script with the `tools.run` permission use

```python
scene.tools.shape_key_set_weight(object="Head II", shape_key="Brow finesse", weight=0.65)
```

These controls adjust the fitted shapes. Zeroing them does not recover a previous build. **Skin → Relight skin** switches between the new fitted chart and its relit variant. Retain the input projects for a full comparison. The generator does not replace any installed starter kit or add a general photo import option.

Each build checks undo, redo, package readback and restoration of both light states. After reopening, it samples the original take at half-frame intervals in local head coordinates. It checks iris and cap clearance over the sclera, full blink coverage, and strand centers entering the forehead. These are sampled surface checks. They do not guarantee collision-free geometry at arbitrary slider combinations.

## Detail gallery

The local Detail kits include the fitted brows, lid contact, original motion and Detail complexion. The Front, Three-quarter and Profile cameras share projection and optics. Match all three before checking Orbit on a fitted body. The loader checks a fingerprint for each approved portrait. Saving over one with a modified project prevents it from opening as a new template.

Stage the approved set with `bash Scripts/Iona/prepare-starters.sh --detail /path/to/Studio-47`. Supply a directory with `Projects/Name.macpoly` and `Portraits/Name/Front.png` for each person. The script refuses to overwrite an existing set. It leaves earlier kits in `LocalAssets/CharacterStudio` intact. Xcode prefers `LocalAssets/CharacterStudioDetail` when present. To use the earlier set again, move the Detail folder outside LocalAssets and rebuild the app. Do not check either directory into Git.

Open **File → Character Studio…** and press a portrait. Use `scene_new` with the lowercase template name through MCP, or `macpoly script run … --template kenji` in a script host. For a standalone portrait, inspect **Scene portrait… → Traced** or **Film** before fitting a body. A custom display setting takes precedence. See the [gallery checks](../README.md#local-portrait-gallery). For this set, run the native helper with `MACPOLY_CHECK_DETAIL=1` and append `--detail` to each of the native log, MCP and script checks. Run the storage helper beside the app to test another save, reopen and mismatched-template refusal.

## Ear and jaw study from two views

The **Auricle** study is an offline experiment for the four local Detail portraits. It writes new projects in a fresh directory and leaves the gallery alone. It requires the original front and side reference images and the neutral renders at the recorded camera settings. It cannot fit arbitrary photographs. Run from the checkout with the same local libraries and Python environment as the Outline study.

```sh
PRODUCTS="$releaseProducts" PYTHON="$python" bash Scripts/Iona/HeadStudy/Auricle/run.sh "$detail" "$newFolder"
```

The script checks the 20 source digests, projects the upper ear rim into the original profile camera and fits its visible edge in the side reference and render. It estimates the frontal width from the face silhouette. A second constraint limits how much the ear can turn inward in the front view. It uses the same model on all four heads, assumes a mirrored hidden ear and uses a shared prior for the internal folds. Perspective, hairstyle and lighting can shift the visible edges. The images do not establish real-world dimensions.

The saved results retain all 66 keys. Open a project from the new **Projects** directory. Use **File → Character Studio → Scene portrait → Sculpt → Profile** to set **Helix span** or **Jaw and pinna** to 65%, then choose **Apply to Scene**. The edits include the earlier outline changes on those same keys. Reopen the previous package for a faithful comparison with the gallery.

| Native slider | MCP tool and arguments | Python |
| --- | --- | --- |
| Helix span | `shape_key_set_weight` with `{"object":"Head II","shapeKey":"Helix span","weight":0.65}` | `scene.tools.shape_key_set_weight(object="Head II", shape_key="Helix span", weight=0.65)` |
| Jaw and pinna | `shape_key_set_weight` with `{"object":"Head II","shapeKey":"Jaw and pinna","weight":0.65}` | `scene.tools.shape_key_set_weight(object="Head II", shape_key="Jaw and pinna", weight=0.65)` |

The builder verifies transaction history and saved scene identity. After reopening each project it compares the saved performance, checks the ear attachments and tests both possible triangle splits across the affected grid cells at integer and half frames. The checks cover the saved take at the fitted weights. They do not certify every possible combination of sliders.

## Nasal curvature study

This offline experiment starts from the same four private Detail projects as Auricle.
It leaves the starter gallery untouched. It needs the exact neutral views, the local
[credited head scan](../../Portrait/CREDIT.md) with its license, the matching release libraries,
and Python with NumPy, SciPy and OpenCV. Use a new output directory.

```sh
PRODUCTS="$releaseProducts" PYTHON="$python" bash Scripts/Iona/HeadStudy/Cartilage/run.sh "$detail" "$scanFolder" "$newFolder"
```

The fit measures the tip of the left-facing profile and projects a limited region of the scan
on a tilted plane to include the underside. It fits that curvature between the character's
bridge and cheeks. Where the rendered outline already follows the reference, the center is
protected. All four use the same rules. No scan color or complete scan geometry is included.
Keep the generated credit and license files with the study.

After reopening each package, the builder tests both possible triangle splits through
145 samples of the stored performance. These checks cannot measure resemblance or
the shape of the hidden nasal cavity. The outline is one constraint among many and the
underside may still appear flat in profile. The study is separate from the default gallery.

To try a softer result, open the fitted project. Choose **File → Character Studio → Scene
portrait → Sculpt → Nose**, set **Nose planes** to **65%**, then **Apply to Scene**.
This adjusts the entire existing shape including earlier work on the bridge. Use the
source project for a matched before view. MCP uses `shape_key_set_weight` with
`{"object":"Head II","shapeKey":"Nose planes","weight":0.65}`. In a script with
`tools.run`, use `scene.tools.shape_key_set_weight(object="Head II", shape_key="Nose planes", weight=0.65)`.
The study adds no control, tool or file version. Fitting these four inputs is a developer
experiment only.

## Portrait lamp balance

This offline study tests whether the light intended to put a dot in the eyes
was overpowering the other four lamps. The [replay](LampBalance/run.sh) works
on the four private Detail projects with the original Studio collection enabled.

```sh
PRODUCTS="$releaseProducts" bash Scripts/Iona/HeadStudy/LampBalance/run.sh "$detail" "$newFolder"
```

The command writes new editable projects and never replaces the gallery.
It changes the power of five area lights and the position, orientation and
dimensions of the first two. All four heads get the same values. Power is total
watts per source under calibrated lighting. The other collections stay off.
The comparison uses the same front camera, performance and Film finish.
The [check](LampBalance/check.py) compares the saved scenes and every mesh,
clip, material, image and render settings file with the originals.

To audition less frontal light, expand **Studio** in the scene, select
**05  Catch** and adjust **Light → Brightness** to 0.5. The lamp name has
two spaces. Use its ID instead if it has been renamed.

* In MCP call `light_edit` with `{"action":"set","light":"05  Catch","intensity":0.5}`.
  Use `action: "inspect"` and omit intensity to read back the power.
* In a script with `tools.run`, use
  `scene.tools.light_edit(action="set", light="05  Catch", intensity=0.5)`.
  Inspect the script output before adopting the change.

The area lamp has width and height. Passing a bulb size is refused. Use undo
to restore the previous power after a native or MCP edit. Script edits run
on a separate project copy. This uses the existing lamp editor, independently
of the portrait's **Skin → Relight skin** control. The lighting study does
not add a Studio preset or require a new package version.

## Kenji · Silver study

This is a local, art-directed variant of the five-lamp Kenji portrait.
It leaves the gallery, application defaults, three camera transforms,
lights, guide roots and performance intact. The study adjusts eleven
existing weights and four face materials, reshapes **Mouth surround** and
**Nostril rims**, and restyles the four existing hair layers. The two
reshaped fields use a 2 µm authoring grid to keep them eligible for exact
indexed storage. The scene is close to the 64 MiB JSON member limit.
Adding large custom shapes may exhaust the remaining space.

Run from the repository root on Apple silicon with matching Release products,
NumPy, SciPy and OpenCV. The input is the private Studio-51 output.
The script checks the original manifest and requires a fresh destination.

```sh
PYTHON=python3 PRODUCTS="$PWD/.build/Film/Build/Products/Release" \
  bash Scripts/Iona/HeadStudy/Silver/run.sh "$source" "$new_folder"
```

The replay checks undo, redo, package reopen and exact motion fields. It
samples both triangulations of the nose patch against their original
oriented areas through 145 half frames and runs the existing brow and eye
clearance checks. This limited test does not prove a collision-free face
at arbitrary control settings. To compare silhouettes, run
`Silver/contour.py` from a review directory containing
`Reference/Kenji.png`, `Before/Front.png` and `After/Front.png` at
768 × 1024. The row bands assume the gray backdrop and matched framing.
They estimate foreground width in pixels. They cannot measure identity.

For an edit, open **Projects/Kenji.macpoly** in the new folder. In **File →
Character Studio… → Scene portrait… → Sculpt**, select **Jaw width** and change
36.5% to 14.5%. Apply to the scene or reset the preview. On the same
project use `scene_inspect` with `match` set to `Head II` to find the mesh
object ID. In MCP use `shape_key_set_weight` with that object, `shapeKey`
set to `Jaw width` and `weight` set to `0.145`. With Python and `tools.run`,
call `scene.tools.shape_key_set_weight(object=target, shape_key="Jaw width", weight=0.145)`.
The study uses existing editing operations. It adds no new tool or preset.


## Registered scan detail

[Study 56](ScanRelief/README.md) adds optional **Scan relief** in **Cheeks**
to the bound Kenji study. `check.sh` accepts `--scan` for the 67-key project.
The two original inputs and derived assets remain local.

## Recognition

[Study 57](Recognition/README.md) starts from the separate scan-derived Mira
cage. Explicitly named shape keys opt an unbound mesh into the Scene portrait
editor without giving it the layout-dependent Head II tools.
