# Character Studio over MCP and scripts

A Studio recipe is a portable draft. Draft tools return new values without changing the Studio window or open scene. Keep earlier drafts for comparison, undo and redo. An inserted figure is independent of its recipe. Save the scene to preserve later sculpting, rig changes and other scene edits.

## Start a portrait project

The four portraits are full **.macpoly** scenes. With the local portrait assets installed, choose a card in **File → Character Studio…**. The equivalent MCP call is `scene_new` with `{"template":"kenji"}`. Use `kenji`, `evan`, `amara` or `priya`. Save pending changes first because MCP replaces its host scene. The native gallery opens a new window.

Start a script from the same local template in any supported language. For example, from the checkout, give Kenji the eye finish used in the [optics check](../Scripts/Iona/HeadStudy/eyes.py).

```sh
macpoly script run Scripts/Iona/HeadStudy/eyes.py --template kenji --libraries Scripts \
  --allow material.read,material.edit --output Kenji-study.macpoly
```

Choose either `--template` or `--project`. Scripts work on a private copy. A project change such as `scene_new` stays outside the script transaction. The old `iona` template remains available with the separate legacy fixture.

## Fit a portrait from two photos

Open Kenji, Evan, Amara or Priya, with or without a body. In **File → Character Studio… → Scene portrait… → Photo fit**, choose a straight-on view and a full left or right profile of the same person with a relaxed expression. Choose **Fit photos**, compare both views and adjust **Photo eyes**, **Photo nose**, **Photo mouth** and **Photo jaw** before applying. Zero removes a region’s contribution and one gives its full fit. Refitting replaces the four offsets and resets their weights to one. The fit estimates proportions on the existing mesh and keeps its other controls.

**Photo eyes** includes the eyelids and brow arch. Studio measures each eye opening independently. When both eyebrows have a clear contrast edge, the fit follows the local curve of the hairs. Shadows or inconsistent readings leave that extra refinement out. The mouth follows the front lip line and the depth of the profile. **Photo jaw** tapers the front width adjustment near the chin and protects the inner ear folds. With a clear side silhouette it also follows the slope from the chin into the upper throat. Keep the full chin and a strip of plain background beneath it in frame, with the head level in both views. The fit compensates for a small tilt. If it cannot trace a consistent edge, it omits that correction. Beards, collars and pronounced head tilt can mislead it, so check the profile before applying. The same fit runs in Studio, MCP and scripts. Existing saved photo keys stay as they were until you refit.

On MCP, call `character_studio_inspect` without arguments. Use a `portraitID` from `portraits` for the head. An attached character’s `characterID` also works for the fit. Add each picture with `scene_reference_picture` using `{"action":"add","name":"Fit front","path":"/absolute/front.jpg","visible":false}` and the equivalent for the side. Reuse the returned picture IDs or give unique names.

1. Call `character_studio_review` with `{"character":"Head II","frontPhoto":"Fit front","profilePhoto":"Fit side"}`. The fields refer to existing pictures in the project. Review the pair separately from other edits.
2. Show the person the proposed `after.face.photoFit` entries, including the affected vertex counts and peak offsets in millimeters. Only with approval, call `character_studio_apply` on the same connection with the checkpoint and `accept: true`. One `scene_undo` reverses the fit.
3. Inspect the head using `character_studio_inspect` with the `portraitID` as `character`. Use the IDs in `state.face.photoFit` to adjust each weight via `shape_key_set_weight`, for example `{"object":"Head II","shapeKey":"Photo nose","weight":0.75}`. Weights belong to the portrait mesh even when you fit via the body. If a key is missing, renamed or linked to animation, check `state.shapeKeys` before attempting a refit.

For a script on a private project copy with the two scene pictures already present, grant `tools.run` and use the same names.

```python
import macpoly

with macpoly.script("Fit portrait", needs=["tools.run"]) as scene:
    head, = scene.tools.character_studio_inspect().result["portraits"]
    mesh = head["portraitID"]
    scene.tools.character_studio_edit(character=mesh, front_photo="Fit front", profile_photo="Fit side")
    scene.tools.shape_key_set_weight(object=mesh, shape_key="Photo nose", weight=0.75)
```

The native picker keeps the files local and saves only the shapes. Pictures you explicitly import as scene references stay in the project, even when hidden. To import them from a trusted CLI script, use `scene.tools.scene_reference_picture(action="add", path=…, name=…, visible=False)` with `--files` limited to their directory. A confined script can use pictures already in the scene. See [the local replay](../Scripts/Iona/Ensemble/photohosts.py) for an independent import through each host, permission refusal, undo and comparison with an optional native project.

## Fit a body to a portrait

In **File → Character Studio…**, open Kenji, Evan, Amara or Priya and choose **Add body**. On a saved project, select the original facial performance and open **Scene portrait…** first. Use the standalone portrait before adding other meshes. Save the assembled character as a new `.macpoly` project. The portrait keeps its object ID and editable shape keys. Its skin binding follows the new body’s armature. The original starter stays intact.

Without a recipe, Studio measures the edited neck on the Head II mesh to choose starting proportions and a low crew neck. This is an estimate. A cropped face cannot tell us someone’s build. Use **Body and Skin** to adjust shoulders, chest, waist and hips. The starting shirt has a tailored collar. **Fit Again** recuts it with the standard shirt collar. Providing a complete recipe keeps its body dimensions and standard garment cut.

With the same project open in MCP, use `scene_inspect` with `{"match":"Head II"}` to get the portrait mesh name or UUID. Call `character_studio_review_add` with `{"portrait":"Head II"}`. This prepares a fitted walking body at the origin. The review identifies the existing head as `portraitID` and the proposed body as `characterID`. Check the placement, measurements and motion with the person. After approval, send `character_studio_apply` the returned `checkpoint` and `accept: true` on the same connection. A changed scene requires a new review. One `scene_undo` restores the original portrait.

A script performs the same operation on its private scene copy. For example, save this as `Assemble.py` and run it with `macpoly script run Assemble.py --template kenji --libraries Scripts --allow tools.run --output Kenji-walk.macpoly`.

```python
import macpoly

with macpoly.script("Fit walking body", needs=["tools.run"]) as scene:
    body = scene.tools.character_studio_add(portrait="Head II")
    info = scene.tools.character_studio_inspect(character=body["characterID"])
    assert any(part["objectID"] == body["portraitID"] for part in info["parts"])
```

On both hosts, optional `translation` places the feet in metres. To use a custom body, supply a complete `recipe` with `portrait`. Use a natural body at medium or high detail with the fitted outfit. The portrait supplies its own skin tone, hair, teeth and facial performance. An unsupported mesh, a locked portrait, an already bound character or a legacy Iona rig cannot be used as a new head. Omit `portrait` to keep the ordinary recipe insertion workflow.

## Customize a fitted portrait

After **Add body**, open **File → Character Studio… → Scene portrait…** on the fitted head. Adjust the build and complexion, compare the result and use **Apply to Scene**. The sliders are offsets from that character's starting appearance.

Use `character_studio_inspect` with the body's `characterID`. Its `state.portraitID` identifies the visible head. Use `state.portrait` to see the available settings and current values. Each takes a number from −1 to 1. Positive values widen the named region, increase age or lighten skin. Zero resets one setting. Omitted settings stay as they were.

For MCP, request a preview using the body ID.

```json
{"tool":"character_studio_review","settings":{"character":"<body UUID>","portrait":{"shoulders":0.25,"chest":-0.125,"waist":-0.375,"hips":0.25,"age":0.375,"skinTone":-0.125}}}
```

Compare `before.portrait` with `after.portrait`. After approval, pass the checkpoint to `character_studio_apply` with `accept` set to true. One undo restores the previous body and complexion. You may include `heightMeters` for a uniform resize of the rig and head. Without it, the character keeps its scale. Use separate calls for other edits.

The body measurements describe the rest cage and joints. Use `state.portrait` to read the fitted offsets. Change linked weights through those settings so a shirt cannot move independently of its wearer. A new cut rebuilds these shapes for its own vertices. If you have sculpted the linked shapes or keyed their weights, restore them before changing the cut.

The visible face has its own shape keys. Use `scene_inspect` with `match` set to the portrait ID for the names and ranges. For example, use `shape_key_set_weight` with `{"object":"<portrait UUID>","shapeKey":"Nose projection","weight":-0.25}`. This applies immediately as its own edit. The carrier's `state.face` and `state.shapeKeys` describe the carrier mesh.

In a script opened on an assembled character, use the same settings with `tools.run` permission.

```python
import macpoly

with macpoly.script("Customize portrait", needs=["tools.run"]) as scene:
    studio = scene.tools
    actor, = studio.character_studio_inspect()["characters"]
    body = actor["characterID"]
    state = studio.character_studio_inspect(character=body)["state"]
    studio.shape_key_set_weight(object=state["portraitID"], shape_key="Nose projection", weight=-0.25)
    studio.character_studio_edit(character=body, portrait={
        "shoulders": 0.25, "chest": -0.125, "waist": -0.375, "hips": 0.25,
        "age": 0.375, "skinTone": -0.125
    })
```

[Replay the MCP and Python checks](../Scripts/Iona/Ensemble/customize.py) with a local CLI, a fitted `.macpoly` project and a fresh output directory. The replay checks a signed facial edit, refusal, undo, redo, a resized preview and a saved project after reopening.

## Direct a fitted portrait performance

Select the combined walk and portrait take. In **File → Character Studio… → Scene portrait… → Acting**, adjust **Glance**, **Blink**, **Smile** and **Breath**. Choose **Try example** in **Speech cues** for a short mouth performance. Preview and choose **Apply to Scene** to select an editable copy. The source take stays available.

Call `character_studio_inspect` with the body ID. `state.performanceClipID` identifies a supported active take. If absent, check that the character has a fitted head and the combined take is selected. Send `performance` separately from appearance or height edits.

```json
{"tool":"character_studio_review","settings":{"character":"<body UUID>","performance":{"glance":0.625,"blink":1,"smile":0.875,"breath":0.75,"speech":"0 REST\n2 M\n5 IY\n10 T\n13 Y\n16 UW\n20 REST"}}}
```

- `glance` ranges from −1 for left to 1 for right. `blink`, `smile` and `breath` range from 0 to 1. Zero keeps that component of the selected take. Give at least one nonzero adjustment or a speaking cue.
- `speech` sets mouth timing. Each line has a frame, a sound such as `IY`, `OPEN` or `REST`, and an optional strength from 0 to 1. Use increasing frame numbers. Include at least one open sound. This animates the mouth without generating audio.

Compare `before.performanceClipID` and `after.performanceClipID`, the requested settings and the new clip name and frame range. After approval use `character_studio_apply` with that checkpoint and `accept` set to true. One undo restores the previous take. Use `animation_curves` with the returned `clipID` and `state.portraitID` as `object` to inspect the editable facial keys.

The same edit on a script’s private scene copy uses `tools.run` permission.

```python
import macpoly

with macpoly.script("Portrait performance", needs=["tools.run"]) as scene:
    studio = scene.tools
    actor, = studio.character_studio_inspect()["characters"]
    change = studio.character_studio_edit(character=actor["characterID"], performance={
        "glance": 0.625, "blink": 1, "smile": 0.875, "breath": 0.75,
        "speech": "0 REST\n2 M\n5 IY\n10 T\n13 Y\n16 UW\n20 REST"
    }).result
    assert change["clipID"] == change["after"]["performanceClipID"]
```

[Replay the performance checks](../Scripts/Iona/Ensemble/acting.py) with `python3 -B Scripts/Iona/Ensemble/acting.py /path/to/macpoly /path/to/Studio-24 /fresh/output`. Append a name such as `Kenji` to check one portrait. Each character gets a separate `Acting.macpoly` in the output directory.

## Edit an artist-defined portrait

An unbound mesh can offer sculpt sliders without adopting a particular vertex
layout. Give the independent shape keys you want to expose the exact prefix
`Portrait • ` followed by the display name. For example, `Portrait • Jaw width`
appears as **Jaw width**. Keys must have a unique name, vertex offsets and
a range of 0 to 1 or −1 to 1. Use a camera in the scene. Select the mesh,
open **File → Character Studio… → Scene portrait**, choose **Profile** or
**All** if a region picker is shown, then adjust **Jaw width**. Enter 65 for
65 percent. Compare with **Original**, then **Apply to Scene**. Undo and redo
work on the whole edit. [Mira](../Scripts/Iona/HeadStudy/Recognition/README.md)
has eight such sliders and a separate facial performance.

The prefix is part of the stored name. In MCP use `scene_inspect` with
`{"match":"Mira"}` to find the object and ranges. Use `shape_key_set_weight`
with `{"object":"Mira","shapeKey":"Portrait • Jaw width","weight":0.65}`.
Use the object UUID if a name is ambiguous. The equivalent Python script is

```python
import macpoly

with macpoly.script("Mira jaw", needs=["tools.run"]) as scene:
    scene.tools.shape_key_set_weight(
        object="Mira", shape_key="Portrait • Jaw width", weight=0.65)
```

This panel skips muted, masked, relative, animated, face-pad and driven
keys. Turn off shape solo mode first. Prefer independent keys that have
no effect on any fitted attachments. Use the animation editor for a timed
performance. MCP and scripts make direct shape edits, so check the target
and its range before writing. Marking a custom mesh does not fit new
geometry, create a rig, or enable the fitted-head photo or body tools.
Existing Head II and rigged Studio characters use their own controls.

## Tune brows and lids on a fitted head

Select a Head II mesh and open **File → Character Studio… → Scene portrait… → Sculpt**.
Under **Eyes**, raise **Brow finesse** to thin the brow strands or **Eye • rest**
to relax the outer lids and reduce the pupils. **Cheeks** includes **Surface • volume**
and **Profile** includes **Surface • contour**. Compare the result on the take,
then choose **Apply to Scene**. Undo restores the previous weights in one step.

Each slider appears only when the project has that independent shape. It must
have offsets, a unique name and a 0–1 range. Muted, relative, masked, linked or
animated finish shapes stay in their own editors. The five optional shapes are
independent of the required sculpt set and the four replaceable photo shapes.
Opening an older character adds no geometry or keys.

On the [Kenji scan study](../Scripts/Iona/HeadStudy/ScanRelief/README.md), scroll
down in **Cheeks** to **Scan relief**. This adjusts the depth of the cheek
and chin surface. At zero, Kenji keeps the new skin maps. Only the shape
returns to its previous position. In MCP use `shape_key_set_weight` with
`{"object":"Head II","shapeKey":"Scan relief","weight":0.65}`. In a Python
script with `tools.run` use
`scene.tools.shape_key_set_weight(object="Head II", shape_key="Scan relief", weight=.65)`.
The scan registration itself is an offline experiment with one source pair.

For MCP, read the selected object's `shapeKeys` with `scene_inspect`. On a project
with a unique Head II, call `shape_key_set_weight` with
`{"object":"Head II","shapeKey":"Brow finesse","weight":0.65}`. This is a direct
shape edit. Use the mesh UUID when names repeat. In a Python script with
`tools.run` permission, the equivalent edit is

```python
import macpoly

with macpoly.script("Fine brows", needs=["tools.run"]) as scene:
    scene.tools.shape_key_set_weight(object="Head II", shape_key="Brow finesse", weight=0.65)
```

The generic shape tool uses the key's stored bounds. The brow control affects
the strand mesh. Pigment in the skin map and the scalp groom remain separate.

## Style a fitted portrait and add a breeze

In **File → Character Studio… → Scene portrait… → Hair**, style the linked hair layers on a fitted Head II character. Select the combined performance first if you want wind. Preview the result and choose **Apply to Scene**. One undo restores the previous styling and take.

Inspect the body with `character_studio_inspect`. The matching layers appear in `state.groom.hosts` as object IDs. The other fields in `state.groom` describe their shared settings. If the layers have different settings, use their individual groom controls. Use `character_studio_groom` for a draft recipe.

Submit `groom` in its own review. This example keeps the original frizz.

```json
{"tool":"character_studio_review","settings":{"character":"<body UUID>","groom":{"clump":0.325,"luster":0.72,"children":3,"breeze":0.75}}}
```

- `clump`, `frizz` and `luster` range from 0 to 1. They control grouping around guides, strand variation and fiber sheen across the layers. `children` is an integer from 0 to 4 per guide. Each layer allows up to 500,000 segments including its children. These settings apply across takes and preserve the guides.
- `breeze` ranges from −1 for left to 1 for right. A nonzero value creates and selects a copy of the performance with an editable gust. Omit it or use zero to keep the current take. Change at least one setting or add a gust.

Compare `before.groom` and `after.groom` and, for a breeze, `before.performanceClipID` and `after.performanceClipID`. After approval, call `character_studio_apply` with the checkpoint and `accept` set to true. Inspect `animation_curves` on the body with the new `clipID` for the `studio.portrait.breeze.v1` curve.

On a script’s private scene copy, the same operation uses `character_studio_edit`.

```python
import macpoly

with macpoly.script("Style portrait", needs=["tools.run"]) as scene:
    studio = scene.tools
    actor, = studio.character_studio_inspect()["characters"]
    change = studio.character_studio_edit(character=actor["characterID"], groom={
        "clump": 0.325, "luster": 0.72, "children": 3, "breeze": 0.75
    }).result
    assert change["clipID"] == change["after"]["performanceClipID"]
    assert change["before"]["groom"]["hosts"] == change["after"]["groom"]["hosts"]
```

[The four-character styling replay](../Scripts/Iona/Ensemble/style.py) changes proportions, fits garments with `character_dress` and then styles hair. It compares reviewed and scripted changes after reopening, including the facial performance and breathing keys.

## Preview a fitted portrait in Film

With a standalone or fitted Head II portrait, open **File → Character Studio… → Scene portrait…**. Select **Front** and turn off **Refine**. Choose **Traced** for a native, denoised look through the corneas or **Film** for AgX highlight rolloff and FXAA edge smoothing under the scene lights. On a fitted stage, choose **Orbit** and drag the picture or adjust **Turn**, **Elevation** and **Zoom**. **Reset** returns to the authored front view. The preview and camera changes are temporary. Applying character edits leaves your camera, lights and display settings intact.

For **Traced**, give the portrait, camera, clip and frame. This preview always uses the path tracer, the scene lights, 512 × 640 pixels, eight samples, four bounces, native denoising and AgX. No external finishing libraries are required. Use a Mac with hardware ray tracing. The tool rejects incompatible engines, sizes, sample overrides, light overrides, an active compositor, regions, passes and transparent output. The receipt includes `portraitMode`, `samplesRendered`, `bounces` and `engine`.

```json
{"tool":"render_frame","settings":{"portraitCharacter":"<portrait or fitted body UUID>","portraitMode":"traced","camera":"Front","clip":"<active clip UUID>","frame":23}}
```

For a **standalone head**, get the portraitID from the portraits list in `character_studio_inspect` and the activeClipID from `scene_inspect` under renderSettings. Use those IDs in `render_frame` with portraitCharacter, clip, camera, frame and `portraitMode="film"`. Leave out orbit settings on unmounted cameras. Compare the two previews in a script with tools.run.

```python
head, = scene.tools.character_studio_inspect()["portraits"]
take = scene.tools.scene_inspect(limit=1)["renderSettings"]["activeClipID"]
traced = scene.tools.render_frame(
    portrait_character=head["portraitID"], portrait_mode="traced",
    clip=take, camera="Front", frame=23, include_base64_image=True)
view = scene.tools.render_frame(
    portrait_character=head["portraitID"], portrait_mode="film", camera="Front",
    clip=take, frame=23, engine="raster", shading_mode="sceneLit",
    width=512, height=640, samples=4, include_base64_image=True)
```

For an **attached head** via MCP, get the body UUID from `character_studio_inspect`, then inspect that body for `state.performanceClipID`. Pass the body UUID and the take UUID to `render_frame`. These are the quick preview settings at frame 23.

```json
{"tool":"render_frame","settings":{"portraitCharacter":"<body UUID>","portraitMode":"film","camera":"Front","clip":"<take UUID>","frame":23,"engine":"raster","shadingMode":"sceneLit","width":512,"height":640,"samples":4,"portraitYaw":35,"portraitPitch":8,"portraitZoom":1.25}}
```

- For Film, always specify a camera and clip. Use scene lighting, raster and no active compositor. Omit light overrides and tracing options. The path tracer has separate `portraitFinish` options.
- For orbit, use the original **Front**, **Three-quarter** and **Profile** cameras together on their static stage and pass **Front** as the camera. Turn ranges from −180° to 180°, elevation from −50° to 50° and zoom from 0.65 to 2.5. To compare the original scene display at the same angle, omit `portraitMode`.

A script with one fitted actor can read the PNG directly.

```python
import macpoly

with macpoly.script("Inspect fitted portrait", needs=["tools.run"]) as scene:
    actor, = scene.tools.character_studio_inspect()["characters"]
    body = actor["characterID"]
    take = scene.tools.character_studio_inspect(character=body)["state"]["performanceClipID"]
    view = scene.tools.render_frame(
        portrait_character=body, portrait_mode="film", camera="Front", clip=take,
        frame=23, engine="raster", shading_mode="sceneLit", width=512, height=640,
        samples=4, portrait_yaw=35, portrait_pitch=8, portrait_zoom=1.25,
        include_base64_image=True)
    png = view.pictures[0].data
```

[The preview replay](../Scripts/Iona/Ensemble/look.py) compares MCP and Python pixels on the four styled characters, checks the scene display at the same angle and verifies that the project files stay unchanged.

## Create, edit and insert

Examples use `tools_run`. With the full MCP list, call the named tool directly with the contents of `settings`. Use `tools_find` to inspect each schema.

```json
{"tool":"character_studio_recipe","settings":{"preset":"Kai","changes":{"name":"Sol","height":1.78,"motion":"wave","face":{"settings":{"eyeTilt":0.25}},"customization":{"outerwear":"shirt","ease":0.42},"adjustments":{"upperArm":1.04},"rightLook":[0.3,-0.2]}}}
```

Choose Mira, Theo, Aya or Kai. For another edit, send the returned `recipe` object in place of `preset` and supply `changes`. Omitting both starts with Mira. Objects merge recursively. Arrays replace their previous value. Set a stored optional section to JSON null to clear it. The reader checks native validation, the 256 KiB size limit and whether re-encoding preserves the input. Unsupported versions, misspellings and attempts to set `changes.version` fail.

| Native settings | Meaning |
| --- | --- |
| `height`, `head`, `legs`, `width`, `tone`, `detail` | Height in metres from 1.3 to 2.25, head and leg fractions, build, definition and medium or high detail. |
| `customization`, `adjustments`, `profileDepths` | Torso widths, clothing and expressions, limb proportions and hands, then chest, waist and hip depth as three values. |
| `face.settings`, `profileSculpt`, `contours` | Face sliders, nose and chin depth, independent cheek and jaw offsets. A zero resets a face slider. |
| `skin`, `eyes`, `hair`, `top`, `bottom`, `shoes` | Linear RGB triples. Use `roughness`, `scatter` and `teeth` for surface and mouth detail. |
| `smile`, `blink`, `jaw`, `brows`, `gaze`, `rightLook` | Expressions, horizontal gaze and an optional independent right-eye pair. Sides belong to the wearer. |
| `wearsHair`, `layers`, `cut`, `length`, `volume`, `curl`, `fringe`, `part`, `swing`, `stiffness` | Layered or procedural hair and its dynamics. Clear an existing layered cut before switching to procedural hair. |
| `outfit`, `hem`, `flare`, `drape`, `tiers` | Base clothes and skirt. Outerwear, boots and gloves live under `customization`. A cut or motion change invalidates applicable saved fits. |
| `posture`, `motion`, `speed`, `autoBlink` | Optional picture pose, selected action, speed from 0.5 to 1.5, and automatic blinking. Insertion uses Idle, the chosen action and any picture pose. |

Call `character_studio_save` with the complete recipe and a fresh `outputPath` ending in `.mpcharacter`. Read it with `character_studio_open` and `inputPath`. Existing files are preserved. Save a new copy for each revision.

Call `character_studio_review_add` with the recipe and optional `translation` in metres. Without a position it finds floor space. Review the assigned name, placement, measurements, parts and clips with the person. After approval, call `character_studio_apply` with the returned checkpoint and `accept` set to true. Use the same connection throughout. Insertion and edits share one pending checkpoint.

## Use a script

All six generated libraries expose the draft tools and `character_studio_inspect`. Scripts use `character_studio_add` and `character_studio_edit` on their private scene copy. The whole script commits as one undo step. Folder approval is separate, and scene undo leaves saved files in place. Confined scripts cannot open or save recipes.

```python
import macpoly

with macpoly.script("Cast Sol", needs=["tools.run"]) as scene:
    studio = scene.tools
    draft = studio.character_studio_recipe(preset="Kai", changes={"name":"Sol", "height":1.78, "motion":"wave"})
    studio.character_studio_save(recipe=draft["recipe"], output_path="Sol.mpcharacter")
    opened = studio.character_studio_open(input_path="Sol.mpcharacter")
    assert draft["recipe"] == opened["recipe"]
    added = studio.character_studio_add(recipe=opened["recipe"], translation=(1,0,0))
    studio.character_studio_edit(character=added["characterID"], height_meters=1.81)
    measured = studio.character_studio_inspect(character="Sol")["state"]["measurements"]["height"]
    assert abs(measured - 1.81) < 1e-6
    print("Sol", measured)
```

Run the script in an approved folder. In the CLI, grant `--allow tools.run` and `--files <folder>`. Other language conventions are in [Scripts](SCRIPTING.md).

## Body diagram

Call `character_studio_shape` with a recipe to list the ten native controls and their current, neutral, minimum and maximum values. The keys match the diagram labels, including spaces and capitalization. Pass `values` to change any subset. Pass `reset` for controls to return to neutral and `locked` for controls to protect in this call. An explicit edit of a locked or reset control fails. Reset skips locked controls.

```python
shaped = studio.character_studio_shape(
    recipe=draft["recipe"], values={"Upper arm":1.08, "Chest depth":0.15},
    reset=["Waist", "Hips"], locked=["Hips"])
```

## Face and gaze

Use `facePreset` for the **Face → Face preset** menu. Choose `natural`, `classic`, `fighter`, `gentle`, `resolute`, `defiant` or `atelier`. The preset replaces the face style and all sliders first. Then `changes.face.settings` applies individual overrides. Omit `facePreset` for a sparse edit of the existing face. Contours, profile offsets, keys and wardrobe selections stay in place. As in Studio, changing the cut can invalidate saved garment corrections.

```python
classic = studio.character_studio_recipe(
    recipe=draft["recipe"], face_preset="classic", changes={"face":{"settings":{"eyeTilt":0.2}}})
```

Recipe and open results include `faceSettings` with every supported slider for the current face style, including neutral values. Edit the corresponding `face.settings` from −1 to 1. Read `face`, `leftEye` and `rightEye` for the unkeyed expression. Preview returns the same fields for the requested pose or animation frame.

In front view, positive horizontal gaze looks toward screen right. Use `gaze` and `customization.lookUp` for the shared direction, each from −1 to 1. To aim just the left eye, also set `rightLook` to the right eye's current gaze. Clear a stored `rightLook` with null to link both again. For independent smiles use the smaller value for `smile` and left minus right for `customization.asymmetricSmile`. The same rule applies to `blink` and `customization.wink`.

```python
draft = studio.character_studio_recipe(preset="Theo")
turned = studio.character_studio_recipe(
    recipe=draft["recipe"], changes={
        "gaze":0.15, "rightLook":draft["rightEye"]["gaze"],
        "contours":{"left":{"jaw":0.25}}, "profileSculpt":{"nose":0.3}})
```

## Standing pose

Set `posture` on a draft to pose it before playback. Joint offsets are in degrees except for `step` and `lift`, which use fractions of leg length. Change just one side while preserving the other. Set `posture.offsets` to null to clear a stored articulation, or `posture` to null to remove the standing pose.

```json
{"tool":"character_studio_recipe","settings":{"changes":{"posture":{"tilt":6,"offsets":{"headTurn":-13,"left":{"wristRoll":23},"right":{"pitch":11,"step":0.08}}}}}}
```

## Motion keys

`character_studio_keys` works on the selected motion in the recipe. Supply `track` and, for eyes and hands only, `side` set to `left` or `right`. The default action lists keys. Inspect `lastFrame` and `limit` before editing. Use `add`, `replace` or `delete` with a playable `frame`. Replace can move an existing key from `fromFrame` and preserves unspecified values. Use `clear` without a frame to clear just that track. Colliding keys, unavailable axes and out-of-range settings fail.

| Track | Cue fields |
| --- | --- |
| `face` | `smileL`, `smileR`, `lidL`, `lidR` and `jaw` from 0 to 1. `browL` and `browR` from −1 to 1. |
| `eye` | `gaze` as two values from −1 to 1 and `squint` from 0 to 1. |
| `hand` | `gesture`, `fingers` and optional `only` finger index. An empty cue keeps the source motion. |
| `head`, `spine`, `leftArm`, `rightArm`, `leftWrist`, `rightWrist`, `leftFoot`, `rightFoot` | A `degrees` object. Read the returned `axes` for the limits and names. |
| `leftLeg`, `rightLeg` | A `centimeters` object with `raise`, `stride` or `outward` offsets. |

```python
look = studio.character_studio_keys(
    recipe=shaped["recipe"], track="eye", side="right",
    action="add", frame=7, cue={"gaze":[-0.24,0.11]})
wrist = studio.character_studio_keys(
    recipe=look["recipe"], track="rightWrist",
    action="add", frame=7, cue={"degrees":{"bend":23}})
```

Copy a face or eye pose by listing at the source frame and passing the returned `sample` as the `cue` at the destination. For a hand, copy the stored `cue` of the chosen key. Read the hand track’s `gestures` and `digits` for supported gestures, digit names, `only` indices and per-axis degree limits in index order. Gesture values include `open`, `fist`, `point`, `hold` and `pinch`. Set `only` to a digit number from 0 for thumb through 4 for little finger. The `fingers` object accepts `curl`, `spread` and `thumb` from −1 to 1. A sparse `angles` map such as `{"Index":{"1":37}}` sets an individual joint in degrees.

Choosing a keyed gesture starts from its preset, as in **Motion → Hands**. Setting `cue.gesture`, even to the current gesture, resets earlier finger angles, curl, spread and thumb adjustments. The digit restriction (`only`), frame and other hand stay unchanged unless explicitly edited. Include `fingers` in the same call to override the new preset, or omit `gesture` to patch existing finger settings. Select `source` or JSON null to follow the original motion. A stored Source key has no `gesture` field, so pass `gesture="source"` explicitly to replace a different gesture.

```python
opened = studio.character_studio_keys(
    recipe=draft["recipe"], track="hand", side="left",
    frame=7, action="replace", cue={"gesture":"open"})
```

## Layered hair

Call `character_studio_groom` with just a layered recipe for the fitted layers. Select one by `layer` to see its settings and guide points in head heights. The `numbers` map edits supported settings. A null value restores the default for that control.

Pass distinct zero-based `guides` and set absolute `tip` or `bend` offsets. Comb locks by adding a `sweep` vector and a `lengthDelta` between −1 and 1. Native length saturates at 0.65 and 1.45. Choose `linked` for unpaired locks. For mirrored locks use `left` or `right`, and enable `mirror` to reflect the new stroke on the other side. Existing asymmetry survives. Use `clearComb` to remove strokes while preserving handles, or `reset` to restore the whole layer. Each cut keeps its own edits. The guide selection belongs to the call.

Use the padlock in **Hair → Comb** or **Guides**, or pass `guides` and `locked` together in a separate call. Each returned guide reports `locked`. A lock protects the numbered guide on both sides. Edits that include a protected guide and resets of its layer fail as a whole. Set `locked` to false to release it. Fitting and layer styling remain live. After a head change, inspect the same layer again for its refitted points.

```python
mira = studio.character_studio_recipe(preset="Mira")
combed = studio.character_studio_groom(
    recipe=mira["recipe"], layer="Side Locks", side="left",
    guides=[0,1], sweep=(0.12,0.03,0.02), length_delta=0.12, mirror=True)
held = studio.character_studio_groom(
    recipe=combed["recipe"], layer="Side Locks", guides=[0], locked=True)
refit = studio.character_studio_recipe(recipe=held["recipe"], changes={"head":0.185})
right = studio.character_studio_groom(
    recipe=refit["recipe"], layer="Side Locks", side="right")
assert right["guides"][0]["locked"]
```

## Check fitted garments

`character_studio_fit` measures native posed surfaces. The original recipe stays unchanged. A non-null `proposal` is a separate complete recipe that can be previewed, compared, saved or discarded. A trial can have worse frames. Check those frames and the measured contact points before choosing it.

| Action | Inputs and result |
| --- | --- |
| `pose` | Supply a playable `frame` to inspect fabric, trim and contacts by region. Add `garment` for a local trial on a shirt, jacket, gloves or boots. A blouse uses `shirt`. The optional `region` targets a sleeve, torso or hip. `budgetMM` ranges from 1 to 10. |
| `pose` with `coverage` | Compare the selected piece at `keys`, a wider `sample` or `all` frames. The reply includes only measured rows. |
| `measure`, `ease` | Measure outerwear clearance in millimetres or try alternate ease values. Use `allFrames` for a full motion check with `measure`. |
| `motion`, `refine` | Check a native rest fit through the clip, or refine the existing fit. A new motion fit takes `limitMM` from 2 to 16. |
| `wear` | Compare a clip-specific outerwear correction with the same limit range. Use `allFrames` for a complete comparison. |
| `arm` | Compare both poses through the clip. Supply a `side` and a `lift` or wrist `bend` adjustment in degrees. |
| `hem` | Compare the current opening with `hemRoomMM` from 0 to 6 at a single `frame`. |
| `strength`, `reset` | Scale an existing garment fit using `amount` from 0 to 1, or remove that garment’s fit. |

```python
dressed = studio.character_studio_recipe(
    preset="Theo", changes={"motion":"wave","customization":{"outerwear":"shirt"}})
check = studio.character_studio_fit(
    recipe=dressed["recipe"], frame=36, garment="shirt", coverage="keys")
for piece in check["pieces"]:
    print(piece["name"], piece["fabric"]["crossed"], piece["trim"]["inside"])
if check["proposal"]:
    trial = studio.character_studio_preview(recipe=check["proposal"], frame=36)
```

## Preview and measure before insertion

Use `character_studio_preview` with a complete `recipe`. It uses the software renderer from the Studio window and returns the picture inline. The default view shows the standing figure. Set `view` to `portrait`, `leftHand` or `rightHand` for a closer look. Set `azimuth` in degrees and `size` in pixels from 64 to 1024. Body and portrait accept `zoom` from 0.5 to 3.

For natural faces at medium or high detail, **Surface → Portrait materials** corresponds to `character_studio_recipe` with `changes.portraitMaterials` set to true. Save the returned version 7 recipe to keep the iris, lid and skin maps, eye coating and supported hair. Set the change to false or null to clear it. The remaining settings determine the recipe version.

**View → Show portrait materials** and the optional Boolean `portraitMaterials` on `character_studio_preview` make a temporary comparison. Omit the argument to follow the saved recipe. False shows the plain view even on a version 7 character. The reply includes `portraitMaterials: true` when enabled. The original draft and any pending insertion stay unchanged.

```python
theo = studio.character_studio_recipe(preset="Theo", changes={
    "motion": "jump", "portraitMaterials": True})
shot = studio.character_studio_preview(
    recipe=theo["recipe"], view="portrait", frame=8, size=640)
plain = studio.character_studio_preview(
    recipe=theo["recipe"], view="portrait", frame=8, portrait_materials=False, size=640)
png = shot.pictures[0].data
```

Insertion uses the saved choice. Eligible short, swept and curly single-material locks carry up to 3,600 guides with one child per guide on the fitted mesh. Layered hair stays intact. GLB carries the skinned locks and portrait textures. Attached fibers and exact native lighting are excluded. See the [matched render and movement checks](../Scripts/StudioPortrait/README.md).

For the neutral editing camera, use one of the three editor views. They clear the posture on a preview copy and leave the draft untouched. Omit `frame`. Omit `azimuth` for the default angle. The editor refuses an animation frame or an unsupported angle. Choose `size` of 1024 to match the settled editor image. Ordinary `portrait` and `body` keep the standing pose or selected animation frame.

| Studio editor | Preview view | Angle and initial zoom |
| --- | --- | --- |
| Body width markers | `editFigure` | Front, 1×, centered on the torso |
| Front cheek and jaw markers | `editPortrait` | Front by default, also −35° and 35°, 1.45× |
| Profile nose and chin markers | `editProfile` | −90°, 1.45× |

For **Face → Natural portrait study**, pass `changes.portraitStudy` to `character_studio_recipe`. This requires a natural face at medium or high detail. In MCP or a script set `contours.left.depth` or `contours.right.depth` from −1 to 1. A positive offset brings that cheek forward. To mirror, change both sides. To protect one side, omit it. Turn the study off with `false` to clear its depth offsets. The `clay` preview option works in both face editors and leaves the draft intact.

```python
study = studio.character_studio_recipe(preset="Kai", changes={
    "portraitStudy": True, "contours": {"left": {"depth": 0.375}}})
oblique = studio.character_studio_preview(
    recipe=study["recipe"], view="editPortrait", azimuth=35, clay=True, size=192)
```

For **Hide hair in preview**, set `hideHair` to true on either face editor view. This omits hair in the image and depth test without changing the hairstyle or guides.

```python
profile = studio.character_studio_preview(
    recipe=draft["recipe"], view="editProfile", hide_hair=True, size=1024)
print(profile["facePins"]["nose"])
```

With capture on, each projected point uses the PNG's coordinates from the upper left, divided by image size. Multiply both coordinates by the returned `size` for pixels.

- A standing front body image includes `widthPins`, a screen-left and screen-right pair for each visible width in the body diagram.
- A standing front portrait includes visible `facePins` for `leftCheek`, `leftJaw`, `rightCheek` and `rightJaw` on the character's anatomical sides. Set `azimuth` to −90 for `nose` and `chin`. Each pin has a `point`, world `position` in metres, string `vertexID` on the generated mesh and an `occluded` flag. A profile pin can remain behind the silhouette. Cropped pins may be absent.
- Hand images include `fingerPins` even during playback, in order from thumb through little finger. Each digit has three points from its base outward. A projected joint may be hidden or outside the image.

For clip playback or scrubbing, send `frame: 0` to read `lastFrame` and `fps`. Then choose any whole frame from zero through that last playable frame. The reply includes sampled face and eye cues. `measurements` and `dimensions` use the rest body regardless of the sampled motion. Dimensions describe torso widths and depths, segment lengths and knee height in metres. For measurements alone, use `capture: false`.

```python
shot = studio.character_studio_preview(recipe=draft["recipe"], frame=11, size=384, azimuth=-15)
print(shot["dimensions"], shot["lastFrame"])
png = shot.pictures[0].data
```

## Body dynamics and versioned recipes

A draft starts at version 1. To opt in, send an object under `changes.breastDynamics`. An empty object takes Studio’s defaults. Chest settings alone use version 2 without paint and version 3 with paint. For example, a fitted shirt can add support during a wave.

```json
{"tool":"character_studio_recipe","settings":{"preset":"Theo","changes":{"name":"Vale","motion":"wave","customization":{"outerwear":"shirt"},"breastDynamics":{"shape":{"projection":0.32},"garmentSupport":0.4,"armContact":true,"left":{"frequency":3.25,"damping":0.8}}}}}
```

Pass the returned `recipe` with the next edit. Each side solves independently. When `right` is absent, its settings follow `left`. Send `{"breastDynamics":{"right":{"support":0.7}}}` in `changes` to override only that side. Set `right` to null to relink. Set `enabled` to false to retain the shape without driven joints. Set `breastDynamics` to null to remove the chest setup. If no other dynamics remain, this returns to version 1.

A toggle or response adjustment keeps the static outerwear, boots and gloves if the cut is unchanged. Changing the response clears a clip-specific outerwear correction so it can be checked again. Reapplying identical settings preserves that correction. Changing the body shape clears all garment corrections.

| Control | Accepted values |
| --- | --- |
| `shape.projection`, `garmentSupport`, `left.support`, `right.support` | 0 to 1 |
| `shape.spacing`, `shape.placement`, `shape.fullness` | −1 to 1 |
| `enabled`, `armContact` | Boolean |
| `frequency`, `damping` | 0.5 to 16 Hz and 0.1 to 3 respectively |
| `inertia`, `gravityResponse` | 0 to 2 |
| `travel`, `tiltDegrees` | Three XYZ distances of 0 to 0.5 metres, and 0 to 60 degrees respectively |

The bone settings from `frequency` through `tiltDegrees`, plus `support`, belong under `left` or `right`. Inspect an inserted character’s `bodyDynamics` to see the actual rig controls. Fitting may limit travel and increase support.

### Paint and sample motion influence

Use `changes.breastDynamics.mask` to protect points on the body and fitted top from motion. Send the complete list of 1 to 256 brush stamps in painting order. With chest settings alone, a painted draft uses recipe version 3. Send `{"breastDynamics":{"mask":null}}` in `changes` to clear only the chest paint. This returns to version 2 unless lower or upper profiles are present. To remove chest dynamics as well, send `{"breastDynamics":null}`.

Each stamp needs all five fields.

| Field | Meaning |
| --- | --- |
| `side` | `left` or `right` on the character. Use `both` to mirror the same local coordinates. |
| `x`, `y` | Each from −1 to 1, measured from that side’s center. Positive X moves outward and positive Y moves up. A brush centered outside the unit circle can overlap its edge. |
| `radius` | 0.08 to 2 in those same coordinates. |
| `value` | 0 pins, 1 restores the original response and intermediate values retain a fraction of the motion. |

The brush applies the full value through half its radius, then fades smoothly to the edge. Each stamp blends over the previous result. For example, pin both centers and restore only the left center.

```json
{"tool":"character_studio_recipe","settings":{"preset":"Kai","changes":{"customization":{"outerwear":"shirt"},"breastDynamics":{"mask":[{"side":"both","x":0,"y":0,"radius":0.9,"value":0},{"side":"left","x":0,"y":0,"radius":0.9,"value":1}]}},"maskSamples":[{"side":"left","x":0,"y":0},{"side":"right","x":0,"y":0}]}}
```

Use `maskSamples` to query 1 to 256 locations on a draft with dynamics. Use optional `region` to select `chest` (default), `glutes`, `thighs`, `abdomen`, `waist` or `upperArms`. Each location needs a single side (`left` or `right`) and `x` and `y` in the same range. The reply preserves their order and adds `influence` after the edits. The two centers above return 1 and 0. Unpainted points inside the circle return 1. Points on or outside the circle return 0.

```python
pin = {"side": "both", "x": 0, "y": 0, "radius": 0.9, "value": 0}
restore = {**pin, "side": "left", "value": 1}
draft = scene.tools.character_studio_recipe(
    preset="Kai",
    changes={"customization": {"outerwear": "shirt"},
             "breastDynamics": {"mask": [pin, restore]}},
    mask_samples=[{"side": side, "x": 0, "y": 0} for side in ("left", "right")])
assert [p["influence"] for p in draft["maskSamples"]] == [1, 0]
```

A sample measures the fraction retained by the mask alone. Shape, shoulder protection, garment fit and existing skinning also affect each vertex. After insertion, use `character_studio_inspect` to find the body’s `characterID` and the top’s `parts[].objectID`. Pass each ID as `object` to `rig_get_weights` with `bone` set to `Breast.L` or `Breast.R` to read actual shares. The Python equivalent is `scene.tools.rig_get_weights(object=object_id, bone="Breast.L")`. Pass the returned `continueAfter` as `after` to read the next page.

### Lower-body profiles

Use `changes.lowerBodyDynamics` to configure glutes and upper thighs independently. A lower-body setup selects version 4 even if disabled, unless upper profiles are present. Removing that setup with `{"lowerBodyDynamics":null}` leaves other regions and their masks intact.

| Draft contents | Recipe version |
| --- | --- |
| No dynamics | 1 |
| Chest only, unpainted | 2 |
| Chest only, painted | 3 |
| Lower-body settings, with or without chest settings, no upper profiles | 4 |
| Upper-body settings, alone or with any other regions | 5 |

Set `enabled` for the whole lower body or for either profile. Each profile (`glutes`, `thighs`) takes `left`, optional `right` and optional `mask`. Use the same bone ranges and brush fields as for the chest. An initial right override starts from the updated left settings. Set `right` to null to relink a profile, or `mask` to null to remove only its paint. Set `garmentSupport` from 0 to 1 and an optional `seatHeight` from 0.1 to 1.5 metres above the figure’s floor. Set `seatHeight` to null to remove the seat. This horizontal support approximation is baked into Studio motion. Keep the recipe to change the seat and regenerate motion.

This example adjusts one side, mirrors a thigh stamp and checks the two profiles before insertion.

```json
{"tool":"character_studio_recipe","settings":{"preset":"Kai","changes":{"motion":"jump","outfit":"pleated","lowerBodyDynamics":{"glutes":{"left":{"frequency":4.2},"right":{"frequency":5.6}},"thighs":{"mask":[{"side":"both","x":0,"y":0,"radius":0.9,"value":0}]}}},"maskSamples":[{"region":"glutes","side":"left","x":0,"y":0},{"region":"thighs","side":"left","x":0,"y":0}]}}
```

```python
pin = {"side": "both", "x": 0, "y": 0, "radius": 0.9, "value": 0}
profiles = {"glutes": {"left": {"frequency": 4.2}, "right": {"frequency": 5.6}},
            "thighs": {"mask": [pin]}}
reply = scene.tools.character_studio_recipe(
    preset="Kai", changes={"motion": "jump", "outfit": "pleated",
                           "lowerBodyDynamics": profiles},
    mask_samples=[{"region": region, "side": "left", "x": 0, "y": 0}
                  for region in ("glutes", "thighs")])
assert [p["influence"] for p in reply["maskSamples"]] == [1, 0]
```

Inspect the inserted rig for `Glute.L`, `Glute.R`, `UpperThigh.L` and `UpperThigh.R`. Read shares with `rig_get_weights` on the body and each separate skirt. Studio’s fitted trousers and shorts use the body mesh. On these outfits, `garmentSupport` sets a minimum support for each enabled lower helper. Pleated and layered skirts keep their existing cloth rigs, including their waistbands, and add no fitted support. Keep the recipe for editable profiles and stamps. GLB carries baked motion and weights on the exported surfaces. A layered skirt can hide all glute-weighted points under its bloomers. The GLB can then have glute tracks without any visible vertices following those joints.

### Upper-body profiles and breathing

Set `changes.upperBodyDynamics` to an object to edit the abdomen, waist and upper arms. These profiles select version 5, including when disabled. Use `enabled: false` to keep the settings without driving the helpers. Send `{"upperBodyDynamics":null}` to remove this setup and return to the version required by the other regions.

Each profile (`abdomen`, `waist`, `upperArms`) has its own `enabled`, `left`, optional `right` and optional `mask`. Use the same bone ranges and brush stamps as for the other regions. Set `right` to null to follow the left settings again. Set `mask` to null to clear only that profile’s paint. The shared controls are `armContact`, `garmentSupport` from 0 to 1, `breathing` (`followPose`, `hold` or `off`) and `breathAmount` from 0 to 1.

- `followPose` uses chest pitch relative to the hips in the generated Idle clip. It adds no breathing cycle to a Run or Jump.
- `hold` maintains expansion, including on other moves. `off` removes the breathing input while leaving inertia and gravity active.
- Breathing expands the abdomen forward and the waist outward. `armContact` reduces motion near the torso or arms without moving a keyed limb. It cannot guarantee clearance for every pose.
- On a fitted shirt or jacket, `garmentSupport` sets a minimum support for each enabled upper helper. Support reduces expansion, and the generated rig limits travel to fit the region. Read the effective values with `character_studio_inspect`.

Use `maskSamples` to read the painting alone. On an outstretched upper arm, positive X runs from the shoulder toward the elbow.

```json
{"tool":"character_studio_recipe","settings":{"preset":"Kai","changes":{"motion":"jump","customization":{"outerwear":"shirt"},"upperBodyDynamics":{"armContact":true,"garmentSupport":0.5,"breathing":"followPose","breathAmount":0.75,"upperArms":{"left":{"frequency":5},"right":{"frequency":6}}}}}}
```

```python
pin = {"side": "both", "x": 0, "y": 0, "radius": 0.8, "value": 0}
sample = {"region": "waist", "side": "left", "x": 0.5, "y": 0}
result = studio.character_studio_recipe(
    preset="Kai", changes={"upperBodyDynamics": {"waist": {"mask": [pin]}}},
    mask_samples=[sample])
print(result["recipe"]["version"], result["maskSamples"][0]["influence"])
```

The example returns version 5 and a retained mask fraction of 0.15625. For actual vertex weights after insertion, use `rig_get_weights` on each mesh. The helper pairs are `Abdomen.L` and `Abdomen.R`, `Waist.L` and `Waist.R`, and `UpperArmSoft.L` and `UpperArmSoft.R`. Keep the recipe to edit the profiles after exporting baked motion.

### Bake one dynamic bone

Use an armature, a free unconnected leaf joint and a clip. Names or UUIDs work. For the example above, use the skeleton name returned by `character_studio_inspect`. Its left helper is `Breast.L`. The tool also accepts a generic armature without a Studio figure. Give a partial `controls` object or `{}` to keep existing settings or use defaults.

```json
{"tool":"character_studio_review_bake","settings":{"skeleton":"Armature","joint":"Tip","clip":"Move","controls":{"frequency":4.25,"tiltDegrees":5.5}}}
```

Review the source and new take, control changes and any `copyNote` with the person. After approval, use `character_studio_apply` with the single-use checkpoint and `accept` set to true. Baking makes a new active take, records controls on the rig and preserves the original clip. Locked objects or joints, incompatible scales, hand-authored keys and edited response keys can block the bake. Revert the operation with one undo.

Scripts use `scene.tools.character_studio_bake(skeleton="Armature", joint="Tip", clip="Move", controls={"frequency":4.25})` on their private scene copy. The script has no access to live checkpoints.

## Review a rigged GLB

Like Studio’s **Export GLB**, `character_studio_export` builds the character, reimports the GLB and checks the rig, skin weights, morphs, animation and materials. Choose a complete `recipe` or an inserted `character` by name or ID. The latter exports the character with its bound parts and associated clips. Unrelated objects stay out.

1. Call with the source alone. Review the returned `report` with the person, including motion sampling and any appearance losses.
2. Once approved, repeat with the same source, a new `outputPath` ending in `.glb`, and the returned `reviewID` as `acceptReview`. A changed draft, scene or report requires a new review. Existing files are preserved.

Scripts use `studio.character_studio_export(recipe=draft["recipe"])`, then pass `output_path` and `accept_review` after approval. Delivery requires a script with file access. Keep the recipe for editable Studio controls.

## Inspect and measure

```json
{"tool":"character_studio_inspect","settings":{}}
{"tool":"character_studio_inspect","settings":{"character":"Ada"}}
```

The first call lists names and UUIDs. Use a `characterID` or `skeletonID` from that list when names overlap. The second call includes the project revision, lock state, bone count, bound parts and motion clips. It does not change the selection, document or history.

Read `state.measurements` in meters. The server visits the current base body vertices and reads the armature's rest matrices with its current placement. It excludes separately modeled hair, clothes and props. Shape key weights, pose, animated transforms and modifiers can change what a particular frame looks like.

| Field | How to read it |
| --- | --- |
| `height`, `span`, `depth` | Extents along the character's up, side and forward axes. Span includes outstretched arms. |
| `hips`, `chest`, `head`, `left`, `right` | World coordinates of joint origins. Left and right belong to the character. |
| `hipHeight`, `hipWidth`, `shoulderWidth` | Height of the hips joint above the lowest body vertex, distance between thigh origins, and distance between upper-arm origins. |
| `left.armLength`, `left.legLength` and right equivalents | Shoulder through elbow to wrist, and hip through knee to ankle. |
| `headWeightedSize` | Extents of vertices whose strongest weight follows the head joint, when present. This is an approximation of head size. |
| `vertices`, `weightedVertices`, `triangles` | Base topology and number of vertices with a positive skin weight. |

Use `state.face` for the stored preset, settings, look and base sliders. A mixed expression can have a null look. A body without a fitted face still supports measurements. `state.shapeKeys` lists each key's name, UUID, base weight, range, mute and solo state. Use `mesh_points` with a frame for evaluated positions and `motion_check` to check motion clips.

## Review changes before applying them

For a fitted face with expression sliders and the jawOpen shape key, a combined proposal can look like this.

```json
{"tool":"character_studio_review","settings":{"character":"Ada","heightMeters":1.82,"face":{"eyeTilt":0.25,"look":"smirk","amount":0.45},"weights":{"jawOpen":0.2}}}
```

Give at least one change. The server prepares native document commands and simulates them on a private copy. Review returns `before` and `after` in the same format as the inspection's `state`, along with the project ID, revision, semantic hash, undo label and a single-use `checkpoint`.

- `heightMeters` applies a uniform scale factor about the body origin to reach the requested base mesh height after any face changes. It preserves existing proportions, skin data and rig animation. For a different build, use the Studio creation controls or `character_add`.
- `face` accepts the settings of `character_face` except the target. A preset or reset sets the starting shape. Individual values from −1 to 1 adjust that shape. Choosing a look resets the other expression sliders. Shaping requires an editable, unique body mesh.
- `weights` sets base shape key weights by exact name or UUID within the reported range. A slider, driver or clip can also influence the displayed result. Check the frame before judging a change.

Show the proposed differences to the person. If they decline, stop. A new successful review replaces the pending checkpoint. Only after they approve that change, use the exact returned checkpoint on the same connection.

```json
{"tool":"character_studio_apply","settings":{"checkpoint":"<returned checkpoint>","accept":true}}
```

Apply accepts only those two arguments. It checks the document identity, revision, semantic hash, read-only state and locks, then submits the reviewed commands through the host in one guarded undo step. The checkpoint is consumed on a matching accepted attempt. After an intervening edit, failed attempt or reconnection, inspect again and obtain fresh approval. Use `session_wait` if the person has control. The acceptance flag records the caller's decision and cannot grant edit permission or independently prove a person's consent.

The checkpoint exists in memory for the review. It does not create a saved copy of the scene. If the accepted edit is still the latest step, `scene_undo` can take it back. Check `scene_history` first when others are working. Review, insertion review and apply belong to the MCP session and are excluded from scripts. Existing tools such as `character_hair`, `character_dress`, `character_hands`, `character_moves` and `face_slider_edit` make their own edits and do not use the pending checkpoint.

## Capture the committed result

Use the existing render tools with the same frame and clip before and after an edit. Pick a clip from inspection and a camera that frames the character for `render_frame`. The contact sheet shows the whole scene from four views.

```json
{"tool":"render_frame","settings":{"clip":"Ada Idle","frame":0,"width":768,"height":1024,"engine":"raster","includeBase64Image":true}}
{"tool":"render_multiview_contact_sheet","settings":{"clip":"Ada Idle","frame":0,"width":1024,"height":1024,"includeBase64Image":true}}
```

These examples return inline images and omit output paths. They capture the current scene, so a pending numeric review is invisible until applied. Keep file output, camera edits, saving and export separate and use their normal permissions.
