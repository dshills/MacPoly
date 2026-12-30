# Iona • first face study

This is a local character and lighting fixture. Start from the v7 Headland draft in `Original.mpcharacter`. The unstyled control and the new study both switch to High and remove the fitted hair for inspection. The original file stays unchanged. The control still has the stock painted cap. The study gives it a skin finish.

## Local portrait gallery

For a local build, run `bash Scripts/Iona/prepare-starters.sh /path/to/Head-XXII` from the checkout before building the MacPoly app. The input contains Kenji, Evan, Amara and Priya, each with `Name.macpoly` and `After-Studio.png` under its own name. The script copies these into the ignored `LocalAssets/CharacterStudio` folder. It refuses to replace a previous set. Xcode embeds this folder under `Resources/CharacterStudio/Starters`. Builds without the local projects still offer the procedural body presets. The unmodified master projects and pictures stay private.

For the [blink-corrected kits](HeadStudy/README.md#eyelid-contact-on-the-four-private-portraits), use `bash Scripts/Iona/prepare-starters.sh --contact /path/to/Studio-38` in a checkout without staged assets. Keep the old kits in a separate checkout. Copies edited by the artist open as ordinary documents.

For the [Detail gallery](HeadStudy/README.md#detail-gallery), run `bash Scripts/Iona/prepare-starters.sh --detail /path/to/Studio-47`. This stages the four matching project and picture pairs in a separate ignored directory. The app build prefers that directory when present. Each featured name accepts the original, Contact and Detail fingerprints.

Open **File → Character Studio…** on a fresh scene. Press a portrait to open an untitled copy or choose **Full-body presets**. See [MCP and script equivalents](../../docs/CHARACTER_STUDIO_MCP.md#start-a-portrait-project). Each approved file is checked against its own content fingerprint before starting a document. Save edits as a new `.macpoly` project.

For local verification with testable Debug products, compile `Foundation/StarterCheck.swift` like `PortraitCheck.swift` below. Put the executable beside MacPoly.app and use the isolated home and offscreen settings below. Run once per lowercase name, optionally passing an existing output directory as a second argument for gallery snapshots. Collect the four runs in one log. Run `python3 Scripts/Iona/Foundation/check-starters.py native LOG`, then repeat with `mcp` and `scripts` in place of `native` and the path to the CLI in place of LOG. For the storage checks, link `Foundation/StarterRoundTrip.swift` with PolyStorage, PolyCore and PolyGeometry. Run it beside the app with an empty directory for its four saved projects.

For the fitted portraits, run `bash Scripts/Iona/Ensemble/check.sh /absolute/path/to/Debug --customize`. This runs the offscreen panel and replays the [body and skin edits](../../docs/CHARACTER_STUDIO_MCP.md#customize-a-fitted-portrait) on disposable copies using MCP and Python. It requires a testable build and the private starter projects. To render the two camera views of each attached starter, use `--render` instead.

Use `--acting` to include the fitted edits followed by [performance controls](../../docs/CHARACTER_STUDIO_MCP.md#direct-a-fitted-portrait-performance). The panel test reopens the new take. The MCP and Python replays compare the facial tracks and the breath on both the carrier and its shirt.


Use `--style` to continue through wardrobe, shared hair settings and an editable breeze. This runs [the native panel](Ensemble/StyleCheck.swift) on Kenji, then [MCP and Python](Ensemble/style.py) for each performance. Open the resulting Styled.macpoly and compare its original performance and Portrait breeze at the same frame. The strands move most around frame 23 of the supplied takes.

Use `--look` for the full sequence through [Film preview and Orbit](../../docs/CHARACTER_STUDIO_MCP.md#preview-a-fitted-portrait-in-film). This adds an offscreen control check and four local MCP and Python image comparisons using ffmpeg. Use a Metal ray tracing Mac for the Traced checks. For standalone heads, run LookCheck with the project, a new output directory and `--standalone`. Run `look.py CLI PROJECTS NEW_OUTPUT Evan Amara Kenji Priya --standalone --native EVAN_OUTPUT` with the matching four packages. It checks Traced and Film against the generated Python client and compares both modes and Scene against the first native capture. For a shorter replay on existing styled projects, run `python3 -B Scripts/Iona/Ensemble/look.py /path/to/macpoly /path/to/styled /new/output/directory`. Use `Name/Styled.macpoly` or `Name/Name.macpoly` for each input.

To test Film before adding a body, build `Ensemble/LookCheck.swift` as in the --look check. Run it with a standalone Head II project, a fresh capture directory and `--standalone`. Then run `python3 -B Scripts/Iona/Ensemble/look.py /path/to/macpoly /path/to/Projects /fresh/comparisons Priya --standalone --native /path/to/capture` with the same first character. These checks expect a Front camera, frames through 23 and default post-processing. They verify that a custom grade starts outside Film, the Film switch leaves no edit and the rendered pixels match between all three hosts.

Build `Ensemble/LookProof.swift` with the same libraries as `Ensemble/Proof.swift`. Pass one styled project and a fresh directory to capture the scene and film previews at frame 30. Add `--orbit` for a 96-frame loop around that pose, numbered from 000.

## Iona foundation

Iona is a compatibility fixture. To resume an older project, open its saved `.macpoly` file and choose **File → Character Studio… → Scene portrait…**. A legacy kit can also create a copy through MCP or the CLI. The smaller procedural `.mpcharacter` recipes cannot store this sculpt.

Choose **Sculpt** and a region. Reset restores only unlocked controls in that
region. Apply to Scene commits the proposed values together. Use Undo to
restore the prior state. The foundation has 26 independent 0–1 sculpt weights
plus cranial depth in millimetres. The newest weights are grouped as follows.

| Region | Controls |
|---|---|
| Eyes | Eye alignment, Brow relief, Upper lid drape, Lower lid contour, Inner corner taper, Upper lid fold, Outer corner softness, Upper lid cushion |
| Nose | Tip projection, Nostril rims |
| Cheeks | Nose to cheek, Lower lid to cheek |
| Profile | Forehead arc |

Photo fit, expression keys, iris and lip finish, age, skin tone, hair controls,
gaze, lights and views remain separate. The photo-fit section appears first on
previously fitted characters. Return to Sculpt for the regional weights. Earlier
portrait projects retain their own controls. Each optional group requires its
complete shape set. The current template is local to this build. A missing,
damaged or different master cannot start a new Iona copy.

### Automation

Use MCP `scene_new` with `{"template":"iona"}` in a fresh session.
Use `character_studio_inspect` with `{"character":"Iona"}`. The response
`state.face.sculpt` lists names, regions, ranges and base weights.
Use `character_studio_review` with
`{"character":"Iona","weights":{"Upper lid cushion":0.8,"Lower lid to cheek":0.9}}`.
Review the changes before sending the returned checkpoint to
`character_studio_apply` with `accept:true`. To save, choose a fresh project path.

For a script, invoke the bundled CLI with `script run edit.py --template iona
--output Study.macpoly --allow tools.run`. Use `--project PATH` instead of
`--template iona` to edit a prior project. The same starting option works with
the other script languages as well. The example uses Python.

```python
import macpoly
with macpoly.script("Lid study", needs=["tools.run"]) as scene:
    scene.tools.character_studio_edit(
        character="Iona", weights={"Upper lid cushion": .8, "Lower lid to cheek": .9})
```

### Local reproduction

The versioned master is the approved Eye Volume project. Its content fingerprint
is checked when creating the untitled document. Only the private local package
contains the large asset. Run the packaging script with an unused output path.
The standalone CLI can also find the asset when placed beside MacPoly.app.

```sh
bash Scripts/Iona/package-foundation.sh "$P/MacPoly.app" "$MASTER" "$KIT/MacPoly.app"
bash Scripts/Iona/build.sh foundation
.build/foundation "$MASTER" "$GAZE/Iona.macpoly" "$WING" "$NEW" Kenji Priya Evan Amara
```

`$WING` holds the saved registered subjects, each at `NAME/NAME.macpoly`.
`$GAZE` contains the neutral comparison project. Use an empty directory for
`$NEW`. The transfer is an offline release tool for this matching topology. Arbitrary meshes require separate registration. It preserves each subject's photo shapes,
pigmentation, mouth assembly, rig, motion and groom. It adds the missing
sculpts, transfers changes in the registered skin maps, reattaches the new
lash fans to the triangle beneath each root, and creates matching front and
profile takes using the subject's own motion. Every output is reopened and
checked against its in-memory scene hash. Keep the original Iona project as
the fifth portrait.

For the focused check below, put the check executable beside the packaged
MacPoly.app, or provide the template in `CharacterStudio/Iona.macpoly` beside
the executable. Use `--foundation` as the final argument to both commands.
The native check takes the master path and a scratch directory, the Python
comparison takes the bundled CLI path and the resulting `native.macpoly`.

For a separate launch check, compile `Foundation/StarterCheck.swift` with the
same testable app flags as PortraitCheck.swift. Place the master in
`CharacterStudio/Iona.macpoly` next to the executable. Run with the argument `iona`
with `MACPOLY_OFFSCREEN=1`, `MACPOLY_ISOLATED_DEFAULTS=1` and isolated
`HOME`, `CFFIXED_USER_HOME` and `MACPOLY_RECOVERY_DIR` scratch paths. It verifies Iona is absent from the gallery, invokes the legacy loader and checks the new untitled document, original
scene, content fingerprint and sculpt sheet.

## Master portrait

The approved master is a byte-for-byte copy of the approved Iona Profile project (semantic hash `61c4d1214bbd9f9056c1e5ea174d640298cad92b14a96a0511d8b5af47a25c21`). Keep that copy untouched. Work in a second copy called **Iona Working.macpoly**. The earlier draft cannot rebuild the finished portrait, including its skinned hair, eye placement and complexion.

Open the working project via **File → Open** in the local build. Choose **File → Character Studio… → Scene portrait…**. If the scene contains more than one eligible character, first select the body to edit. The separate Studio Open button loads drafts.

| Control | Master | Effect |
| --- | ---: | --- |
| Jaw contour | 100% | Zero restores the earlier jawline |
| Nose projection | 100% | Zero restores the earlier profile |
| Lip projection | 20% | Zero restores the earlier lip placement |
| Cranial depth | 189.4 mm | 184–210 mm, moving the rear skull and fitted hair together |

Depth is the front-to-back extent of the bare rest mesh across the brow (130–150 mm above the chin). Values are in the unscaled model’s millimetres. Increasing depth moves the back of the head away from the face. Reset restores the exact starting depth, including fractions below the display precision. The edit changes base vertex positions. Existing animation, facial shapes and skin weights stay on their original vertices.

Depth appears on Iona’s calibrated 240.8 mm head with its 39,170-vertex body and a single 791,996-vertex fitted hair mesh bound to the same skeleton. Both meshes must be unique and unlocked to apply a change. Other eligible portraits retain the three facial sliders. This control is specific to the hand-finished scene. It does not change the character draft format.

Use the silhouette camera to check depth and Face or Three quarter to check expression. Frame 36 shows a blink and 80 a smile. Path trace refines a still. Moving a shape slider returns to the faster preview. Original shows the values when this panel opened. The locks protect individual values during this edit, including Reset unlocked. Apply to Scene commits one undoable edit. Save the project from the document window. Reopening the panel reads the saved scene values. The camera, frame, locks and preview settings are local to the panel.

This follows the multi-view editing and protected controls in the [Humanoit editor](https://github.com/azakhary/humanoit). MacPoly uses existing shape keys for jaw, nose and lips. The panel needs all three exact names, independent unmuted 0–1 weights and a scene camera. It rejects keyed weights, linked face sliders and solo shapes.

For MCP, read `state.face.cranialDepthMM` from `character_studio_inspect`, then call `character_studio_review` with `{"character":"Iona","cranialDepthMM":202.5,"weights":{"Lip projection":0.6}}`. Review the result, then use `character_studio_apply` with its checkpoint and consent on the same connection. In Python use `scene.tools.character_studio_edit(character="Iona", cranial_depth_mm=202.5, weights={"Lip projection":0.6})` inside a script with `tools.run`. Submit procedural face settings separately. Omit protected keys and keep starting weights for reset. Automation uses the existing scene edit transaction. Preview choices and temporary locks belong to the interactive session.

### Fit Iona from two photos

1. Open the working copy of the master in the local app. Choose **File → Character Studio… → Scene portrait… → Photo fit**.
2. Choose **Front** and **Side** to load two local files. Use a straight-on view and a full left or right profile of the same person. Choose photos with a similar relaxed expression, a visible chin, open eyes and no other faces. Use one still per file, JPEG, PNG, HEIC or TIFF, up to 32 MiB each.
3. Choose **Fit photos** and review **Face**, **Silhouette** and **Three quarter**. The fit generates four independent sets of polygon vertex offsets on Iona's existing rig. Adjust **Photo eyes**, **Photo nose**, **Photo mouth** and **Photo jaw**. **Iona** sets the unlocked photo shapes to zero. **Full fit** applies them at 100%. Use **Sculpt** for the original controls.
4. Click **Apply to Scene** and save the project. This is one undoable edit. The file picker images stay out of the document. The shape keys remain editable in Scene portrait and in the mesh's shape key editor. Refitting replaces the four generated offsets. Save a copy first to keep a different fit.

The on-device Vision landmark detector estimates proportions. The front view sets transverse and vertical proportions. The profile contributes nose height, projection and the lip and chin relationship. This is a bounded, symmetric estimate calibrated on the Iona master. Perspective, expression, makeup, hidden contours and camera angle affect the result. The model keeps the master's textures, hair, skull depth, body, mesh connectivity and motion. It does not reconstruct hidden anatomy or project photo pixels onto skin.

**Automation.** In MCP use `scene_reference_picture` with `action: "add"` to import each file into a scratch project. Use distinct names such as Front and Side. Submit `{"character":"Iona","frontPhoto":"Front","profilePhoto":"Side"}` to `character_studio_review`, inspect `after.face.photoFit`, then use the approved checkpoint with `character_studio_apply`. In a script with `tools.run`, call `scene.tools.character_studio_edit(character="Iona", front_photo="Front", profile_photo="Side")`. Both paths use the original picture pixels. Reference pictures added explicitly to a scene are stored in that scene. Submit weight edits separately, for example `weights={"Photo nose": 0.7}`.

### Age and Skin Tone

Open an Iona master or fitted Iona project. In **File → Character Studio… → Scene portrait… → Appearance**, both sliders are relative to the fitted character. A value of zero restores the fitted look for that control. **Restore saved values** recalls the values at the start of this edit, respecting any locks. Compare the preview with the original, refine it and apply the changes together for one undo.

* **Age** runs from younger to older. It affects cheek and jaw contours, folds, fine lines, surface roughness and the amount of silver in the fitted hair. The numbers represent visual changes, not years.
* **Skin Tone** runs from deeper to lighter. It preserves fine skin texture and the shape of the face. It leaves the hair and eyes alone.

The appearance state travels with the editable scene. Resetting Age rebinds the original atlas and leaves the inactive shape and one reusable texture in the project. The controls require Iona’s calibrated body and fitted hair. They do not change generic character presets.

The panel displays −100 through +100. Automation uses −1 through +1. For example, apply Age +75 and Skin Tone −20 to a script copy with `scene.tools.character_studio_edit(character="Iona", age=0.75, skin_tone=-0.2)`. MCP takes `age` and `skinTone` on `character_studio_review` before `character_studio_apply`. Omit a value to keep it unchanged. Apply a new photo fit separately.

### Focused local check

From the repository root, point `P` at a testable Debug products directory, and `source` at the untouched master. Use a fresh scratch directory on a Mac with Metal.

```sh
run=$(mktemp -d "$PWD/.build/portrait.XXXXXX")
xcrun swiftc -j 2 -parse-as-library -swift-version 6 -target "$(uname -m)-apple-macos15.0" \
  -module-cache-path "$run/cache" -I Sources/PolyGeometry/include -I "$P" -L "$P" \
  Scripts/Iona/DepthCheck.swift -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ -lz -o "$run/depth"
"$run/depth" "$source"
bin="$P/MacPoly.app/Contents/MacOS"
xcrun swiftc -j 2 -parse-as-library -swift-version 6 -target "$(uname -m)-apple-macos15.0" \
  -module-cache-path "$run/cache" -I Sources/PolyGeometry/include -I "$P" -L "$P" \
  -Xlinker -rpath -Xlinker "$bin" "$bin/MacPoly.debug.dylib" Scripts/Iona/PortraitCheck.swift -o "$run/check"
MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_OFFSCREEN=1 MACPOLY_RECOVERY_DIR="$run/Recovery" \
  HOME="$run" CFFIXED_USER_HOME="$run" "$run/check" "$source" "$run"
python3 Scripts/Iona/check-portrait.py "$P/macpoly" "$source" "$run/native.macpoly"
```

For appearance, set `fitted` to an unedited fitted Iona scene. Test lock, reset, preview, apply, undo, redo, reopening and agreement with MCP and Python.

```sh
look=$(mktemp -d "$PWD/.build/appearance.XXXXXX")
MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_OFFSCREEN=1 MACPOLY_RECOVERY_DIR="$look/Recovery" \
  HOME="$look" CFFIXED_USER_HOME="$look" "$run/check" "$fitted" "$look" --appearance
python3 Scripts/Iona/check-portrait.py "$P/macpoly" "$fitted" "$look/native.macpoly" --appearance
```

For a fresh photo test, run the same check binary with two additional arguments, the absolute front and profile file paths. Use a new scratch directory. Then run the automation comparison against the temporary scene with picture resources.

```sh
photoRun=$(mktemp -d "$PWD/.build/fit.XXXXXX")
MACPOLY_ISOLATED_DEFAULTS=1 MACPOLY_OFFSCREEN=1 MACPOLY_RECOVERY_DIR="$photoRun/Recovery" \
  HOME="$photoRun" CFFIXED_USER_HOME="$photoRun" "$run/check" "$source" "$photoRun" "$front" "$profile"
python3 Scripts/Iona/check-portrait.py "$P/macpoly" "$photoRun/references.macpoly" "$photoRun/native.macpoly" --photos
```

## Open the work

* Open `Iona.macpoly` to inspect the editable figure, facial shapes, material maps, fitted shirt, lights and cameras. Scrub the active Idle clip. The 30 fps arc covers frames 0–119, the eyes close at 36–37 and the smile peaks around 80. The six named cameras use 85 mm lenses.
* In this local build choose **File → Character Studio… → Open** for `Iona.mpcharacter`. The v9 draft holds the new rest shape, left and right cheek adjustments, portrait material selection and performance. Go to **Face → Front → Edit on face** for oblique and clay views. Use **Pin for drag** to hold one side. Use **Drag cheeks in depth** or the numerical depth fields. The draft and inserted scene are independent.
* Open `Pearl/Iona.macpoly` for the blonde styling. It has an additional pass on the same facial cage, a revised blink falloff, complexion, lashes, optical catchlight maps, dark shirt and skinned, tapered hair ribbons. The highlights on the eye maps move with the eyes. They are not reflections calculated from the light positions. Hair follows the skull without a wind solver. The styled scene contains its own geometry, rig, keyframes, textures and framing. These scene edits are not stored in the base draft. Save a copy before regenerating a fitted character.
* Open `Lips/Iona.macpoly` for the second pass on the blonde portrait. It narrows the mouth, lowers the corners and sculpts a small opening at rest. The skin and lip UVs around the mouth carry the new complexion through the existing performance. The underlying Studio draft is unchanged.
* Open `Chin/Iona.macpoly` for the jaw study. It brings the chin forward under the revised mouth, shortens its lower edge and blends the light into the neck. The sculpt and complexion maps are editable in the scene. The previous lip shape, binding and expression keys stay intact.
* Open `Silk/Iona.macpoly` for the hair and nose study. Select **01   Centre part • Flax** to edit the skinned mesh. Its 3,780 tapered ribbons curve down past the shoulders. The nose is part of the original figure mesh. Its complexion and roughness maps define the finish around the tip and nostril rims. The lip and chin sculpts stay intact. Only the saved scene contains these changes.
* Open `Eyes/Iona.macpoly` for the eye-depth study. Check **07 Silhouette** at frame 0 for the new side view with the hair visible. Switch to **05 Arc** for playback. Both irises and pupils sit 4.05 mm farther forward. The lid margins and lash roots follow the new curve. The same 3,780 hair ribbons sweep away from the cheek and fall forward again over the sweater.
* Open `Gossamer/Iona.macpoly` to work with the finer roots and layered waves. Select **01 Centre part • Flax** for the hair mesh. The face, expression shapes, clothes, lighting, cameras and clip come directly from the saved eye study.
* Open `Cascade/Iona.macpoly` for the exposed profile with swept hair. Select **Iona** and adjust the **Jaw contour** and **Nose projection** shape keys independently. Each runs from 0 (original) to 1 (sculpted). Setting both to zero retains the hair and cleaned skin pigment. Camera **07   Silhouette** shows the side at frame 0.
* Open `Petal/Iona.macpoly` to adjust **Lip projection** on the same face. Its saved value of 0.8 moves the upper lip forward up to 2 mm and the lower lip about 1.56 mm at center. Set this key to zero to recover Cascade.
* The hair-free three-view comparison uses identical cameras, samples and lights before and after the study. The styled scene changes these settings and is an art-direction reference only. The skin pigment step uses a local frontal portrait. Only the resulting texture travels with the styled scene. The input photo is separate and is not tracked.

## Rebuild locally

The scripts expect the local arm64 Mac build products. Set `P` to the folder containing the compiled modules and libraries if they are outside `.build/DD/Build/Products/Debug`. Run from the repository root with a fresh output directory. The beauty passes require a Metal device.

```bash
bash Scripts/Iona/build.sh
bash Scripts/Iona/build.sh pearl
bash Scripts/Iona/build.sh mouth
bash Scripts/Iona/build.sh chin
bash Scripts/Iona/build.sh silk
bash Scripts/Iona/build.sh eyes
bash Scripts/Iona/build.sh gossamer
bash Scripts/Iona/build.sh review
out="$PWD/.build/portrait-render"
draft="Scripts/Iona/Original.mpcharacter"
STOCK=1 WIDTH=896 SAMPLES=112 .build/iona "$out/Stock" "$draft"
WIDTH=896 SAMPLES=112 .build/iona "$out" "$draft"
.build/review "$out"
SAVE=1 WIDTH=1024 SAMPLES=112 .build/pearl "$out" "$out/Pearl" "$PORTRAIT"
SAVE=1 WIDTH=1024 SAMPLES=112 .build/mouth "$out" "$out/Lips" "$PORTRAIT"
SAVE=1 WIDTH=1024 SAMPLES=112 .build/chinpass "$out" "$out/Chin"
BASE=1 WIDTH=1024 SAMPLES=112 .build/chinpass "$out" "$out/Chin/Previous"
SAVE=1 WIDTH=1024 SAMPLES=112 .build/silkpass "$out" "$out/Silk"
BASE=1 WIDTH=1024 SAMPLES=112 .build/silkpass "$out" "$out/Silk/Previous"
SAVE=1 WIDTH=1024 SAMPLES=112 .build/eyepass "$out" "$out/Eyes"
BASE=1 WIDTH=1024 SAMPLES=112 .build/eyepass "$out" "$out/Eyes/Previous"
SAVE=1 WIDTH=1024 SAMPLES=112 SHOTS=Front,Turn,Side,Portrait .build/gossamerpass "$out/Eyes" "$out/Gossamer"
CASCADE=1 CONTOUR=1 SAVE=1 WIDTH=1024 SAMPLES=112 SHOTS=Front,Turn,Side,Portrait .build/gossamerpass "$out/Eyes" "$out/Cascade"
LIPS=1 SAVE=1 WIDTH=1024 SAMPLES=112 SHOTS=Front,Turn,Side,SideSmile .build/gossamerpass "$out/Cascade" "$out/Petal"
MOVIE=1 WIDTH=576 SAMPLES=24 .build/iona "$out" "$out/frames"
MOVIE=1 WIDTH=640 SAMPLES=28 .build/iona "$out/Pearl" "$out/Pearl/frames"
MOVIE=1 WIDTH=640 SAMPLES=28 .build/iona "$out/Lips" "$out/Lips/frames"
MOVIE=1 WIDTH=640 SAMPLES=28 .build/iona "$out/Chin" "$out/Chin/frames"
MOVIE=1 WIDTH=640 SAMPLES=28 .build/iona "$out/Silk" "$out/Silk/frames"
MOVIE=1 WIDTH=640 SAMPLES=28 .build/iona "$out/Eyes" "$out/Eyes/frames"
MOVIE=1 WIDTH=640 SAMPLES=28 .build/iona "$out/Gossamer" "$out/Gossamer/frames"
for folder in "$out" "$out/Pearl" "$out/Lips" "$out/Chin" "$out/Silk" "$out/Eyes" "$out/Gossamer"; do
  ffmpeg -framerate 30 -i "$folder/frames/%03d.png" \
    -vf 'scale=out_color_matrix=bt709,format=yuv420p' -colorspace bt709 \
    -color_primaries bt709 -color_trc bt709 -c:v libx264 -crf 15 \
    -movflags +faststart -an "$folder/Iona.mp4"
done
cp Scripts/Iona/Review.html "$out/"
```

The optional `pearl` pass expects `PORTRAIT` to point to the specific 1024 × 1280 local blonde reference. Its hand-placed landmarks and fixed material order are specific to this fixture. It is not a general photo importer. Run without that pass for the unstyled study. Project files are written and reopened before rendering. Rendering uses the path tracer's independent sample budget. The project keeps the supported four-sample viewport setting.

The `mouth` pass needs the saved Pearl scene, its base draft and the same private reference. It checks vertex IDs and corner bindings before writing. It compares the reopened scene hash and verifies that the object records, rigs and animation match Pearl. The stills use cameras 01, 02, 04 and 06 at frame 0 and 05 at frame 78. When working without the reference, skip the styled passes and their movie commands.

The `chin` build produces `.build/chinpass`. It uses the base draft for scale and the saved lip study for all inputs to the sculpt. The centerline vertex IDs and surrounding loops belong to this specific portrait. The script protects the lip vertices and checks the reopened rig, objects and clip. Only the diagnostic `Profile.png` uses a tighter side camera and hides the hair in a temporary copy. Set `BASE=1` alone to render that view before the sculpt. The saved project keeps the original cameras and hair visibility.

The `silk` build produces `.build/silkpass`. It reads the chin study and uses the same draft for scale. It shapes the bridge, tip and wings on the existing topology. Shading gives the impression of openings at the nostrils. The hair uses the existing seven Flax material slots. The upper strands follow the skull and the lengths gradually blend into chest motion. The animation uses the existing rig without a dynamics solver. As with the chin pass, `BASE=1` renders the earlier profile with the hair hidden.

The `eyes` build produces `.build/eyepass`. It reads the base draft and saved Silk scene. `BASE=1` keeps the earlier eyes. Both runs use the same swept hair, cameras and illumination to isolate the change in the sockets. The outer sclera tapers back into the head to keep the blink closed. The editable **Lid clearance** shape carries the upper lids over the cornea between frames 32 and 42. If you retime the blink, move its clearance keys with it. Gaze, iris placement and the original expression tracks remain independent. Set both `SAVE=1` and `SAVE_ONLY=1` to save and verify the package without rendering stills. The new camera 07 stays in the saved project. The extra close-up `Profile.png` temporarily hides the hair. `Blink.png` and `Smile.png` use frames 36 and 78 of the active clip.

By default the `gossamer` build replaces only the hairstyle and its surface treatment on a copy of the eye study. It fits the forehead and drape to Iona’s specific proportions. The hair has 11,084 tapered mesh ribbons with UVs running along the strands. Short tufts follow the part and the front edge. Longer locks separate at the temple and curve behind the collar. Each ribbon retains more samples at bends than on straight runs to stay within the scene file budget. This study uses skull and chest skinning. It has no independent wind or collision simulation. To render the original for comparison, set `BASE=1` and pass a separate output folder. The saved scene can be edited independently of the draft.

Set `CASCADE=1` to sweep one side behind the shoulder. Add `CONTOUR=1` to append the two profile keys and clean the projected hair from the complexion beside the jaw. This variant retains the original figure mesh, expression keys and animation. For a matched control run the same command without `CONTOUR` into a different output folder.

The `LIPS=1` pass uses Cascade as input and skips hair fitting. It adds a single depth-only offset field to the lips and their supporting loops. The mouth corners taper into the cheek, with the existing smile curves intact. Camera 07 shows both `Side` at frame 0 and `SideSmile` at frame 78.

The review checks source and package rest vertices by stable ID and compares evaluated meshes at 0, 36, 37, 78 and 119. Set `CHECK_ONLY=1` for the comparison without additional renders. For the native replay and MCP/script coverage see [Character Studio parity](../../docs/CHARACTER_STUDIO_PARITY.md).

## Eye anatomy

This is a local geometry pass on the calibrated Iona master or an existing fit on the same cage. Preserve the input package and use a fresh output folder.

```sh
bash Scripts/Iona/build.sh orbit
.build/orbitpass "$source" "$destination" Iona
```

The tool adds camera **08 Orbit** and four unit-range shape keys. Use **File → Character Studio → Scene portrait → Sculpt**. The native editor recognizes all four together so older projects keep their controls. The new inner corner is part of Lid contour. A warm tint on the skin atlas and the corrected Photo eyes fit are independent of those four sliders. The blink correction is separate. **Lid contour** narrows the lid opening at the corners. **Orbital fold** shapes the upper fold and lower roll. **Iris scale** progressively contracts the iris and pupil from their original size. **Lash curl** bends the upper fringe while anchoring the roots.

For photo fits, set `ORBIT_LANDMARKS` to the local Vision front landmark JSON (one face with `le` and `re` eye outlines, both in image pixels). The Orbit tool measures the opening after combining the original full-weight Photo eyes fit with Lid contour. It uses the mean height-to-width ratio of the two reference eyes to restore up to 2.8 mm of lost aperture, moving the eyelids and attached lash roots together. Without landmarks the tool uses a conservative 0.27 ratio on fitted scenes. The unfitted master only gets the shared anatomy pass. This is an offline fitting step. The new offsets are editable in Photo fit → Photo eyes. Inspect the blink after changing the fit.

The fitted blink keeps both track IDs and timing. The pass measures the vertical compression of each eye from the active Photo eyes offsets, then adjusts the two blink shapes to avoid moving the lid through the lower rim. This correction is calculated when building the project. For a different photo fit, run the tool on that fit’s original pre-orbit scene. The generator assumes the master’s rest space, 39,170 vertices, optical slots and 112 six-ring lashes. It is not an importer for arbitrary meshes.

Use `--save-only` to skip rendering. For matched renders set `ORBIT_BASELINE` to a scratch package path to save the unmodified face with the same new camera. Compare at frame 0 and inspect closure at frames 35–38 of Iona Idle. For the native and automation checks, follow the [focused local check](#focused-local-check) with the newly generated package and a fresh scratch folder. Both commands take `--orbit` instead of `--appearance`. MCP and Python use the ordinary named shape weights.

### Fitted brow strands

Start with one of the four fitted orbit projects. Supply the same frontal image and its six-point-per-brow Vision JSON from calibration. The PNG and landmark coordinates must have matching dimensions and orientation. Write a separate package.

```sh
bash Scripts/Iona/build.sh brows
.build/browpass Orbit.macpoly Strands.macpoly Input-Front.json Input-Front.png
```

The fitter samples nine cross-sections per brow against local forehead luminance. The two sides contribute to a shared arch, thickness, taper and shaft width. A deterministic distribution gives the sides different hairs. The five fibre materials take their hue from the fitted scalp. The skin atlas blends adjacent forehead texture over the old painted marks, retaining a soft shadow under the growth. The old transparent ribbon stays inside the head to preserve its IDs.

Each brow has 480 tapered triangular tubes. Each of the six rings per shaft inherits the projected skin triangle’s head weights and barycentric shape deltas. The new vertices share the existing face controls and animation. Adjust the five Brow materials for colour or edit the geometry on the body. These are mesh strands without independent groom guides or a dynamics solver. The specialized cranial depth control expects the original cage or the fitted cage with its intact isolated strands. The fitter verifies the reopened semantic hash, original shape offsets, skin influences and clip identities. An Orbit close-up on the original and output at 1200 × 720 shows the full brow. Frame 36 shows closure.

### Fitted skin

Use the same per-photo registration output as the strand fit, keeping the original package untouched.

```sh
bash Scripts/Iona/build.sh dermis
.build/dermispass Strands.macpoly Skin.macpoly Registration/fit.json
```

The local batch tool expects a neutral Age setting and the original square 1024 maps from the strand projects. It produces three 2048 maps on the existing UVs. The source complexion supplies pigment and freckles. Procedural pore relief and fine lines use rest coordinates in millimetres, with regional strength derived from the fit’s contrast and hair cues. These cues are artistic weights. They cannot establish a subject's age or reproduce individual pores from a photograph. The new skin and lips still share the pigment atlas. The lips keep their normal texture. The mesh, rig, expression keys and clip remain unchanged.

In File → Character Studio → Scene portrait, use Appearance to adjust Age or Skin Tone. The existing character_studio_review and character_studio_edit tools and scene.tools.character_studio_edit script call use the same relative values. Age zero is the generated baseline. The pore and roughness maps stay fixed when moving the sliders. Use the material editor for strength changes. Run the PortraitCheck.swift and check-portrait.py appearance checks on disposable copies of the resulting project.

### Expression lines on registered skin

Run after the skin pass with the same registration JSON. Use separate output paths.

```sh
bash Scripts/Iona/build.sh wrinkles
.build/wrinklepass Skin.macpoly Expression.macpoly Registration/fit.json
.build/wrinklepass --verify Expression.macpoly Skin.macpoly Registration/fit.json
.build/wrinklepass --drives Expression.macpoly
```

The batch writes three custom properties on Iona. Studio.ExpressionWrinkles is a strength from 0 to 1. Studio.CreaseDetail is a relative response estimated from the same cues as the skin pass. Studio.CreasePhase aligns the pattern to the fitted maps. They use the existing property and animation formats. The batch expects the fitted 2048-square maps on the original UV layout. It does not process arbitrary UVs.

With this evaluator, brow lift, frown, blink, squint and smile weights drive the wrinkle bands independently on the two sides. Age modifies the response. These are pigment and tangent-normal changes in the render packet, without geometry displacement. At zero strength the saved maps pass through. Missing or shared maps outside the skin and lips are skipped to avoid changing other materials. Old readers that do not implement this evaluation and exports using only stored images show the underlying static skin.

### Corneas and wet lids

Run this local pass on a fitted strand-brow Iona with 56,450 vertices and 19 material slots. The four comparisons used the saved projects from the expression line pass. Start with a new folder for each actor.

```sh
bash Scripts/Iona/build.sh optics
mkdir MyPortrait
.build/opticpass Expression.macpoly MyPortrait --save
```

This writes and reopens MyPortrait/MyPortrait.macpoly. The pupil and inner rim sit behind a transmitting cornea. The cap follows the eye and the tear strip follows the lower lid. The script appends weights and deltas to the existing rig and keeps the original animation. Fit the face first. Keep the fitted vertex order, material slots and UVs intact.

Use the matching build for the camera-dependent highlights on camera 08   Orbit. Studio.CornealReflection on Iona adjusts their strength from 0 to 1. Studio.ReflectionSource marks the Catch area light. Each eye uses its own evaluated orientation, the active camera and that light to approximate a reflected studio panel. The iris material uses a tinted emissive fill behind the glass. For very dark scenes, lower the iris emission too. This effect targets the native path tracer. Older builds and exported meshes do not reproduce the moving reflection.

The continuous eyelid pass uses the same optics command on the expression project. It follows both margins from the upper lashes, around the nasal corner to the lower lid. It uses 58 sections per eye and 14 points per section, clustered along the short inner fold and the front of the tissue. The tighter spacing here keeps scene.json under the package limit for the four registered fits. Keep the original rig and eye maps. The current evaluator also reads the earlier 57 × 8 lower strip.

For a saved result, use File → Character Studio → Scene portrait for Lid contour, Orbital fold, Iris scale and Lash curl. These controls drive existing shape keys. MCP character_studio_edit and the script call scene.tools.character_studio_edit use the same weights. The fitted tear surface follows the existing keys automatically. This is an offline asset pass, without a new user-facing operation. Run the native PortraitCheck.swift and check-portrait.py with --orbit on disposable copies for the control roundtrip.

## Smile study on the fitted lid-contact portraits

Use the four local 59,808-vertex Iona portraits with the previous tear rim and cornea pass. These are fitted study assets. This generator assumes that specific coordinate system, mouth landmarks, shape keys and 2048-square complexion UV layout. It is not a general rig converter.

Build MacPoly and MacPolyCLI from this checkout before using the output files. Use fresh destination directories. Set P to the directory containing the matching Debug libraries and INPUT to the folder containing the four original portraits.

```sh
bash Scripts/Iona/build.sh smile
for person in Kenji Priya Evan Amara; do
    .build/smilestudy "$INPUT/$person/$person.macpoly" "$STUDY/after/$person" --save --pair
done
```

The paired option saves a control in `$STUDY/control/$person` using the same new clip, settings and property curves as the revised model. The original Iona Idle clip stays in both projects. The new Iona Smile take is active. Use camera 04 Eyes at 1:1 and 01 Face at 4:5 for comparisons. Frame 36 holds the blink, 49 the soft smile and 70 the open smile. The original eye movements and head animation remain intact.

The layered lip volume key is named Lip roll. The left and right smile keys also pull the corners back and raise the cheek pads. Open Mouth travels down on the original pad. Change curve values on the active take, or pose the controls with playback disabled. Upper teeth is an eight-crown skinned mesh scaled from the fitted center and corner. This study covers a smile rather than wide-open speech. It does not generate lower teeth or a tongue.

Large skin bindings now use the required package feature `rigid-weights.v1` when they contain at least 65,536 weighted points and an exactly representable single-joint record. The scene JSON keeps each vertex ID and stores a joint index for a full share with all other slots zero. Multi-bone records and records with nonzero unused joint slots keep their existing representation. The same reader handles earlier expanded records. Earlier builds refuse the new feature. The normal JSON size limit remains 64 MiB per member.

## Paired Iona dental and tongue study

Use the output of the smile pass as INPUT. STUDY must be a separate, fresh directory. This local study targets Iona’s 59,808-point topology, existing upper arch, active smile rig and lip landmarks. It does not apply to arbitrary head meshes.

```sh
bash Scripts/Iona/build.sh dental
for person in Kenji Priya Evan Amara; do
    .build/dentalpass "$INPUT/$person/$person.macpoly" "$STUDY/after/$person" --save --pair
done
```

Each pair shares a new Iona Laugh take, including the same Open Mouth curve. The control in `before` keeps the prior eight upper teeth. The result in `after` keeps the body mesh, skin and previous expression keys. Oral cavity moves the inner mouth loops back. The two arches carry twelve crowns each and their own gum material. The upper arch retains its mesh and object IDs. Lower teeth and Tongue have separate Jaw follow shapes driven by the downward Open Mouth pad. Tongue lift animates on the laugh take. Tongue forward is available for manual posing.

Use frame 65 on Iona Laugh and frame 70 on Iona Smile with cameras 04 Eyes (square) and 01 Face (4 by 5). The film uses 40–93 at 30 fps. Iona Smile and Iona Idle are retained. The script checks outward winding and verifies the saved clips, property animation and semantic hash after reopening. This is a fitted portrait rig with no automatic dental collision solve or phoneme model.

## Five portraits with individual hair strands

Run in the local worktree with built MacPoly libraries. MASTER is the approved blonde Iona Depth project. INPUT contains the four projects from the dental pass. PHOTOS contains their matched 768 × 1024 Input-Front.png and Input-Side.png pairs in one directory per portrait. Use a new STUDY directory.

```sh
set -eu
bash Scripts/Iona/build.sh filaments
bash Scripts/Iona/build.sh strandshots
mkdir -p "$STUDY/base"
.build/filamentpass "$MASTER" "$STUDY/base/Iona.macpoly"
for person in Kenji Priya Evan Amara; do
    .build/filamentpass "$INPUT/$person/$person.macpoly" "$STUDY/base/$person.macpoly" "$PHOTOS/$person"
done
for person in Iona Kenji Priya Evan Amara; do
    mkdir -p "$STUDY/$person"
    .build/strandshots "$STUDY/base/$person.macpoly" "$STUDY/$person/$person.macpoly"
done
```

The first pass recognizes the calibrated 791,996-vertex skinned hair mesh, reads ordered paired rails as guides and replaces the strips. Long hair keeps its part and wave pattern. Short styles use gradient coherence, local contrast and rear contour from the registered photo pairs. The fixed sampling regions assume these studio portraits, their orientation and a light background. This is a local portrait study. No external model or per-name adjustments are involved.

The dense layer uses individual tapered mesh fibers with strand-aligned UVs and radial normals. A second native groom on the same object carries the fine hairs. Select **01   Strand hair** for grooming or use `mesh_groom` through MCP or scripting. Children, clumping, curl and frizz affect the fine layer. The Breeze and Settle curves tilt root frames on the active take. The remaining fibers follow the rig. This motion is keyed and does not simulate collisions. The Metal path tracer approximates internal scattering. Preserve mesh topology for grooming and portrait edits.

The optional second pass adds cameras 07, 08 and 09 with an 86 mm lens. Compare front and profile at frame 24 in 4:5, or play the orbit from frame 24 to 68. It appends two camera tracks, preserves existing tracks and verifies the 45 reopened poses against the render views. Both passes require a new output path.

Build the optional edit check with `bash Scripts/Iona/build.sh strandcheck`. Run `.build/strandcheck "$STUDY/Iona/Iona.macpoly" "$STUDY/Edited.macpoly"` to change the groom on a disposable copy, check undo and redo, measure both key displacements and verify the reopened edit. Omit the last argument to skip writing a copy.

## Skin and facial lighting

Use the five saved strand portraits from the previous section as `INPUT`. Choose a fresh output directory for `STUDY`. The study needs the Iona face layout, the original skin material in slot 0 and lips in slot 6. It accepts either 1024 or 2048 square input maps. Local MacPoly libraries are required. Rendering uses Metal.

```sh
set -eu
bash Scripts/Iona/build.sh daylight
for person in Iona Kenji Priya Evan Amara; do
    src="$INPUT/$person/$person.macpoly"
    dest="$STUDY/$person"
    .build/daylightpass "$src" "$dest" build
    .build/daylightpass "$src" "$dest" control
    .build/daylightpass "$dest/$person.macpoly" "$dest" after
    .build/daylightpass "$dest/$person.macpoly" "$dest/frames" film
done
```

The same procedure runs on every portrait. It seeds pigment and pores from the original color map. Each project retains the original meshes, skeletons, hair, animation clips and source images. Three new Daylight maps control skin color, normal detail, and a packed scattering mask and roughness. Pores affect reflections through normals. They do not displace vertices. The build checks the saved snapshot, including the original performance at seven frames on all four lighting clips.

Choose **10   Skin study** and frame 24 in the realistic path tracer. Switch between **Light • Studio**, **Light • Sun** and **Light • Side** for the matched 90 mm shots. Both passes use the same lighting, camera and pose. Light intensity keys on each clip select the active lamps. Edit the keys for per-clip gain or the scene lights for shared position, color and shape. **Light • Sweep** moves a softbox across the performance from frame 24 to 68. The film pass renders every other frame at 320 × 400. Play at 15 fps.

The stills use 768 × 960, 28 samples, three bounces and denoising. The film uses 12 samples and two bounces. Rendering hair with the Metal path tracer approximates scattering within strands. The study targets these Iona projects and does not change application defaults.

## Nose and cheek contours

Use the five Daylight projects as `INPUT` and choose a new `STUDY` directory. The contour pass uses the fitted face in each project. It follows skin quads on the existing Iona cage, rolls the lower tip and nasal wings, and fills the transition into the upper cheek. It stores additive offsets in two ordinary shape keys. The offset field is limited to 3.7 mm, with a shared falloff between keys. Material boundaries are pinned. The script checks both diagonals of the affected quads for reversals at 46 pre-skinning poses with either key alone and both together. It checks the saved result again after reopening.

```sh
set -eu
bash Scripts/Iona/build.sh contour
bash Scripts/Iona/build.sh daylight
for person in Iona Kenji Priya Evan Amara; do
    src="$INPUT/$person/$person.macpoly"
    dest="$STUDY/$person"
    .build/contourpass "$src" "$dest/$person.macpoly"
    .build/daylightpass "$dest/$person.macpoly" "$dest" after
    .build/daylightpass "$dest/$person.macpoly" "$dest/frames" film
done
```

The original Daylight renders serve as the matched controls. The camera, three lighting clips, moving softbox, skin maps, expression tracks and hair are unchanged. Frame 24 on **Light • Sun** shows the cast shadow. **Light • Side** shows the highlight moving over the cheek when comparing the two shapes.

Select the **Iona** figure in the scene and use **Shape Keys** to set **Nasal contour** and **Cheek contour** independently from 0 to 1. Both start at 1. Set both to 0 to recover the Daylight geometry. The person object is called Iona in all five files. These are editable scene assets. The character recipe and app defaults remain unchanged.

The same weight adjustment uses MCP `shape_key_set_weight` with `{"object":"Iona","shapeKey":"Nasal contour","weight":0.35}` or Python `scene.tools.shape_key_set_weight(object="Iona", shape_key="Nasal contour", weight=0.35)` in a script with `tools.run` permission. Substitute `Cheek contour` for the second shape.

## Nostril and upper cheek refinement

Run `contourpass --polish` on a Contour scene with both original keys at 1.
The pass estimates opposite directions on regular four-edge skin vertices. It
balances the unequal lengths on either side of each vertex before blending.
It preserves the lower nostril opening with a separate falloff. The same
neutral-coordinate masks and 2.2 mm displacement limit apply to all five faces.

```sh
set -eu
bash Scripts/Iona/build.sh contour
bash Scripts/Iona/build.sh daylight
for person in Iona Kenji Priya Evan Amara; do
    src="$CONTOUR/$person/$person.macpoly"
    dest="$OUTPUT/$person"
    .build/contourpass --polish "$src" "$dest/$person.macpoly"
    .build/daylightpass "$dest/$person.macpoly" "$dest" after
    .build/daylightpass "$dest/$person.macpoly" "$dest/frames" film
done
```

Choose a fresh OUTPUT directory. The script checks both triangles of each
possible quad split before skinning for each of the new keys alone and together
at 46 poses. It repeats the checks on a reopened project. Existing keys,
performance clips, topology, light takes, skin textures and rig stay intact.

Select **Iona → Shape Keys** on the scene figure. Set **Nostril roll** and
**Upper cheek blend** independently between 0 and 1. Both start at 1. Set
both to zero to return to the previous Contour shape. Leave **Nasal contour**
and **Cheek contour** at 1. These are scene edits, independent of the recipe.

Use the same weight operation through MCP `shape_key_set_weight` with
`{"object":"Iona","shapeKey":"Nostril roll","weight":0.35}` or a local
Python script with permission `tools.run` and
`scene.tools.shape_key_set_weight(object="Iona", shape_key="Nostril roll", weight=0.35)`.
Repeat with `Upper cheek blend` for the second control.

### Iona eye study

Start with the blonde Iona scene from the nostril and upper cheek pass, with
**Light • Studio** active. Use the 39,170-vertex master before strand brows
and optical geometry. Set SOURCE to the package and OUTPUT to a new folder.

```sh
set -eu
bash Scripts/Iona/build.sh gaze
bash Scripts/Iona/build.sh gazeshots
mkdir -p "$OUTPUT"
.build/gazepass "$SOURCE" "$OUTPUT/Iona.macpoly"
for stage in Before After; do
    project="$SOURCE"
    if [ "$stage" = After ]; then project="$OUTPUT/Iona.macpoly"; fi
    for view in 0 1 2; do
        .build/gazeshots "$project" "$OUTPUT/$stage" "$view" 768 960 28 24
    done
    .build/gazeshots "$project" "$OUTPUT/$stage" 4 960 480 32 24
done
.build/gazeshots "$OUTPUT/Iona.macpoly" "$OUTPUT/arc" 3 400 500 12 $(seq 24 2 82)
```

The front, 42° and 90° cameras use the head frame at frame 24. The arc is
keyed on camera 14. The comparison renderer creates the same cameras in
memory for the original scene. The fit keeps the existing eye centers and
wraps the outer lids back toward the globe. Brow hairs follow their skin
triangles and the corneal and tear layers inherit the motion of the eye and
lid keys. The source photos informed the proportions and are not required
to run the pass.

On **Iona → Shape Keys**, try **Lid contour**, **Orbital fold**, **Iris
scale**, **Lash curl**, **Canthal tilt** and **Orbital support** between 0
and 1. They use the same MCP and script weight operation as above. To see
the exact earlier version, open the original package. Setting weights to
zero retains the new surfaces and their materials.

### Regional sculpting

Open the saved project. Choose File → Character Studio → Scene portrait → Sculpt.
Select Eyes, Nose, Cheeks or Profile to work with that region, or All to see
every available control. The camera initially follows the project's active
camera. Lock a slider before using Reset unlocked. Reset applies only to
the displayed region and leaves the other regions and photo fit alone.
Apply to Scene commits the whole edit with one undo. The filter and locks
are temporary editing aids. Older projects show only their available groups.

For automation use `character_studio_inspect` to read the original weights.
For example, review `{"character":"Iona","weights":{"Orbital support":0.85,"Upper cheek blend":0.77}}`
with `character_studio_review`, then approve with `character_studio_apply`.
A script can call `scene.tools.character_studio_edit(character="Iona", weights={"Orbital support":.85, "Upper cheek blend":.77})`.
For a selective reset send the original weights only for the unlocked
shapes in the region. Omitted keys keep their values. Both use the existing
named weights interface. Run both portrait checks above with `--regions`
on the eye study project to compare the saved edits.

### Three views

Choose **File → Character Studio… → Scene portrait… → Three views**.
Click a thumbnail to enlarge the front, three-quarter or profile shot.
They follow the same frame, expression and pending edits. **Original**
compares against the saved appearance. **Path trace** refines only the
large picture. Choosing another camera leaves the three-view layout.
This changes neither the scene’s active camera nor the timeline.

The panel uses the complete Gaze front, three-quarter and profile rig
(11–13), falling back to Face, Three quarter and Profile (01–03). If a
set is incomplete or ambiguous, the regular camera picker still works.

For MCP, use `render_frame` for each camera. For the same three images
from a Python script with `tools.run` on the current project copy, use

```python
for name in ["11   Gaze front", "12   Gaze three-quarter", "13   Gaze profile"]:
    shot = scene.tools.render_frame(camera=name, clip="Light • Studio", frame=24,
                                    width=512, height=640, samples=4, include_base64_image=True)
    png = shot.pictures[0].data
```

Use the scene’s clip, camera names and frame. MCP spells the last setting
`includeBase64Image`. To compare a variation, apply it on a scratch copy.
Run PortraitCheck with `--angles` and give check-portrait.py the same
source project, the capture directory and `--angles`. The check uses
ffmpeg to compare decoded RGB for all three views.

### Iris color

On the optical Iona portraits, open **Scene portrait → Appearance → Iris color**.
Pick one of the six swatches or click the color well for a custom tint.
The arrow recalls the color at the start of the edit. The iris lock also
protects against **Restore saved values**. Original shows the starting color.
The two irises share the same material. The color affects its base and
scattered light together, leaving the mapped fibers, pupil, cornea, eye
whites, skin, hair and motion intact. A custom shader, independent emission,
shared material or keyed or driven pigment makes this control unavailable.

Read `state.face.irisColor` from `character_studio_inspect`. When present,
pass a linear RGB triplet in 0–1 to `character_studio_review` as
`"irisColor":[0.204,0.144,0.052]` for Hazel, then use `character_studio_apply`
with the returned checkpoint. In Python the equivalent is
`scene.tools.character_studio_edit(character="Iona", iris_color=(.204,.144,.052))`.
Omit the setting to keep the current color. The material itself stores
the result. No new scene version is required. Run both Iona portrait
checks with `--iris` to compare the saved scene and exercise refusal cases.

### Strand density and finish

In **Scene portrait → Hair**, a fitted strand portrait can grow more fine
hairs around each combed guide. **Density** sets the number of children
per guide. **Grouping** gathers their ends and **Flyaways** adds individual
variation. **Luster** changes both the raster roughness and the fiber
response in the path tracer. The **Silky** preset adjusts the four values
together. **Restore** recalls the saved hair settings. Original, Three
views and Apply to Scene work as for sculpting.

These controls use the fitted hair’s native groom. They leave the roots,
guide paths, underlying mesh, rig and wind curves intact. The estimate
assumes full guide density. An ordinary viewport may thin the display.
The maximum child count follows the current guide and segment budget.
Custom shader or animated roughness edits must be resolved before changing
Luster. The Hair panel does not appear for older ribbon-only projects.

In MCP read `state.face` with `character_studio_inspect`. Check
`hairGuideCount` and `hairMaxChildren`, then use `character_studio_review`
and `character_studio_apply`. Silky uses `hairChildren` 5 (capped by
the guide limit), `hairClump` 0.625, `hairFlyaways` 0.06 and `hairLuster`
0.65. In Python on the strand master use
`scene.tools.character_studio_edit(character="Iona", hair_children=5, hair_clump=.625, hair_flyaways=.06, hair_luster=.65)`.
Omit any field to keep its current value. Grouping and Flyaways take 0–1,
Luster takes −1 to +1. Run the two portrait checks with `--strands`.

### Root and tip tint

In **Scene portrait → Hair**, choose separate **Roots** and **Tips** colors,
start from **Honey** or **Copper**, or **Clear tint**. The gradient filters
the current strand palette. White leaves the original color visible.
Moving the hair, changing its density or adding silver with Age keeps the
gradient attached. All fitted hair slots use the same small texture, with
V running from zero at each root to one at the tip. Clear removes the
bindings and leaves the image available for reuse. The controls become
unavailable on an artist-modified binding, a custom texture or shader, or
materials shared with other objects.

On a supported portrait, `character_studio_inspect` returns `hairRoots`
and `hairTips` under `state.face`. Both are sRGB hex colors. In MCP use
`character_studio_review` with `"hairRoots":"#B1937C","hairTips":"#FFF3E1"`
then `character_studio_apply` for Honey. In Python use
`scene.tools.character_studio_edit(character="Iona", hair_roots="#B1937C", hair_tips="#FFF3E1")`.
Omit an endpoint to preserve it, or set both to `#FFFFFF` to clear.
Use both portrait checks with `--tint` on an untinted strand portrait.

### Sculpt inspection

In **Scene portrait**, use **Hide hair** to check the head silhouette or
**Clay** to inspect the lips, scalp and skin in the shot's lighting.
Combine them with **Three views**, **Original**, or **Path trace**.
Clay keeps the eyes and brows visible for orientation. These switches
affect only the previews. Applying a sculpt while inspecting it leaves
the saved hair and materials intact.

Use MCP `render_frame` with `"portraitCharacter":"Iona"` and
`"portraitMode":"bareClay"`. Use `bare` for hidden hair alone or `clay`
to keep the hair. Specify the same camera, clip and frame in each call.
In a Python script with `tools.run`:

```python
view = scene.tools.render_frame(
    portrait_character="Iona", portrait_mode="bareClay",
    camera="11   Gaze front", clip="Light • Studio", frame=24,
    width=512, height=640, samples=4, include_base64_image=True)
```

This requires the calibrated portrait and fitted hair. An ambiguous or
unsupported character is refused. Run the offscreen portrait check with
`--inspection`, followed by `check-portrait.py CLI PROJECT OUTPUT --inspection`
using the same input and output folder to compare the three views.

### Sculpt pins

Open **Scene portrait → Sculpt** and turn on **Pins**. Click a pin to
focus its controls. Drag left to reduce the shape or right to increase it.
A 120-point drag covers the full range. Release to review the change.
The two handles on a paired feature edit one shape. Locks protect the
same values as the sliders. **Original** hides pins while comparing.

Pins follow the posed mesh under the active camera. They mark jaw contour,
lip and nose projection, cheek contour, orbital support and iris scale
where those calibrated shapes exist. The far-side twin drops out when
turning the head. These are editing guides and can appear over a lock of
hair. **Hide hair** clears the silhouette.

A 60-point left drag from a full cheek is equivalent to a
`character_studio_review` with `"character":"Iona","weights":{"Cheek contour":0.5}`,
then `character_studio_apply` with the reviewed checkpoint and consent.
For scripting use `scene.tools.character_studio_edit(character="Iona",
weights={"Cheek contour":0.5})` with `tools.run`. Run `PortraitCheck` and
`check-portrait.py` with `--pins` on the full cheek starting project.

### Expression keys

In **Scene portrait → Portrait controls → Expression**, choose a frame in
the active clip. Adjust the sliders, move to another frame and repeat.
The diamond marks a staged slider at this frame. Undo its proposed change
with the adjacent arrow, or use **Discard all** to drop all staged
expression keys. **Original** previews the unedited shot. **Apply to Scene**
writes the reviewed changes as one undo step.

An edit keys all moving axes of that slider at the chosen frame. A key
already present there keeps its identity and interpolation. Existing
animation between keys follows the edited curve. Rest values and other
clips are preserved. This panel requires an unlayered shot and skips
driver-controlled sliders. Authored shape weights still contribute to
the final expression.

Use `face_slider_edit` with `action="move"`, a clip and frame, and
`keyOnly=true` for the same behavior in MCP. The `keyed` result describes
the authored position, while `sliders` shows the resting value. Omit
`keyOnly` for the original behavior that updates the rest value too.
In a local script using `tools.run`:

```python
for f, x, y in [(61, .03, .78), (80, -.11, .42)]:
    scene.tools.face_slider_edit(
        object="Iona", action="move", slider="Smile",
        clip="Light • Studio", frame=f, x=x, y=y, key_only=True)
```

Run the native and automation portrait checks with `--expression`
on the same Light • Studio project. The fixture uses existing keys
so their IDs are the same in independent saves.

### Gaze and glance

In **Scene portrait → Gaze**, click or drag to aim both eyes in the
character's front view. Right and up are positive. Use **Center** to
stage zero or adjust either slider for precision. The portrait must
have a single undriven two-axis Look control and an editable, unlayered
clip. Scrub to an arrival frame before aiming.

For the first glance on a take, choose **Make a glance**. The eyes leave
their resting direction about 100 ms before arrival, hold for 200 ms
and return in about 130 ms. Times round to whole frames, with at least
one frame per segment. Four ordinary editable keys appear on each axis.
Jump to a staged frame to adjust it, use **Discard gaze** to remove just
the pending eye changes, or **Apply to Scene** to save all staged edits
in one undo step. The template requires room on the timeline and no prior
keys for this slider in the clip. For an already animated gaze, edit
individual frames using the same pad or the key-only move command.

MCP and scripts use `face_slider_edit`. For example, run this with
`tools.run` permission on a copy of Iona.

```python
scene.tools.face_slider_edit(
    action="glance", object="Iona", slider="Look", clip="Light • Studio",
    frame=48, x=.58, y=.21)
```

At 30 fps this keys frames 45, 48, 54 and 58. The response includes
`frames`. The native and automation portrait checks accept `--gaze`.
They compare curve values and timing because the new keys have unique IDs.

### Light comparisons

In Scene portrait use **Studio**, **Sun** or **Side** under View to
compare the same expression and camera under three light setups. **Scene**
restores the take's own lighting. The rig uses authored intensity keys from
**Light • Studio**, **Light • Sun** and **Light • Side**. All three
studies and the target take need a matching set of static lamp intensity
tracks. Duplicates, animation on those intensities, missing tracks and
layered takes are unsupported. The light buttons are hidden if the set
does not match. Other animated properties, including the camera and gaze,
stay on the current take. Neither Apply to Scene nor undo saves a preview
light choice. To edit lights use the scene's own lamp tracks.

In MCP `render_frame` supply `portraitCharacter`, `clip` and
`portraitLighting` with `studio`, `sun` or `side`. The choice can be
combined with `portraitMode` for clay or hair inspection. Omit `viewLight`.
For a local script with `tools.run` permission, the equivalent call is

```python
scene.tools.render_frame(
    camera="11   Gaze front", clip="Light • Studio", frame=48,
    portrait_character="Iona", portrait_lighting="sun",
    width=512, height=640, samples=4)
```

Run both portrait checks with `--lighting` on the project from
`--gaze`. The checks compare the same frame and camera in Studio,
MCP and scripting, and verify that editing the lips in Sun keeps
the original lighting and performance when reopened.

### Reviewed frames

In Scene portrait, scrub to a few frames. A filmstrip of frame numbers
appears under the frame slider. Click a number to return to a recent frame
with exactly the current edits, camera, lights and display options. Reuse
is limited to twelve preview images within one open portrait. Three views
use three slots. At most two distinct edits involving material, photo
or depth data stay in the cache. Closing the portrait releases the history.
The strip saves no new animation.

To inspect the same frames in automation, use `render_frame` or
`scene.tools.render_frame` with the take, frame and camera. These requests
do not access the app’s private image cache. The portrait checks accept
`--review` with the gaze project to compare frames 45, 48 and 58 in both
directions, check cache isolation and apply a cheek edit.

### Orbit inspection

In a fitted Iona portrait, press Orbit in View. Drag the image to turn or
tilt the camera after release. Turn ranges from −180° to 180°, elevation
from −50° to 50°. Positive elevation looks down. Zoom moves the camera
toward the head by dividing the initial viewing distance by 0.65 to 2.5.
Reset returns to the front. Exit orbit restores the camera selected before
entering. Selecting Three views leaves orbit. These inspection controls
leave the authored cameras, lights and animation intact.

Orbit needs matching static Gaze front and Gaze profile cameras aimed
at the same point. It can be combined with Hide hair, Clay and lighting
previews. For MCP use `render_frame` with `portraitCharacter`, `camera`
set to `11   Gaze front`, an explicit `clip`, and one or more of
`portraitYaw`, `portraitPitch` and `portraitZoom`. In Python, for example,

```python
image = scene.tools.render_frame(
    portrait_character="Iona", clip="Light • Studio", camera="11   Gaze front",
    frame=48, portrait_mode="bare", portrait_yaw=-34, portrait_pitch=12,
    portrait_zoom=1.28, samples=4, width=512, height=640, include_base64_image=True)
```

Use `--turn` with both portrait checks on the gaze project to compare the
front and two opposite elevations. Only the native host keeps a camera
selection between calls.

### Strand light check

The quick renderer estimates the average light across thin curved fibers
with Hair roughness. U runs around each guide and V runs along it. This is
an approximation at small screen sizes. It leaves the authored color,
groom geometry, guide motion and final path tracer untouched. The strand
controls apply in Scene portrait, `character_studio_review` and
`scene.tools.character_studio_edit`.

Run both `--lighting` checks on the same Iona glance project. To compare
the old and new preview under all three lighting presets, use

```sh
python3 Scripts/Iona/check-strand-light.py old-light new-light old-review/Review-48-render.png
```

Use the original hair-hidden frame from `--review`. The measurement checks
the parting at 512 × 640, with the face stationary between the old and new
renders. It compares luma to four neighboring pixels, checks brightness and
compares eye, mouth and hair-hidden controls. It is specific to this camera
and fixture. Start new Quick sequences after changing the raster renderer.

### Exact face values

Click a gold number beside a sculpt or photo weight to enter a percentage,
including fractions. Cranial depth takes millimeters. Press Return or Set
to review it, or Escape to discard the number. Values outside the displayed
range leave the face untouched. Locking the control, changing region or
choosing Original dismisses an unfinished number. Apply to Scene uses the
last confirmed preview.

A weight of 70.125% corresponds to `0.70125` in the `weights` dictionary
on `character_studio_edit` and `scene.tools.character_studio_edit`.
Use `cranialDepthMM` or the Python argument `cranial_depth_mm` for depth
in millimeters. Use `--numbers` in both portrait checks with the gaze
project to compare a precise cheek edit, including save and reopen.

### Lip finish

In Scene portrait → Appearance, Lip tint goes from pale to rose and Lip
gloss from matte to glossy. These are relative adjustments. Zero returns
to the underlying pigment and roughness, including any Skin Tone changes.
The lock protects each slider from direct edits and resets in this
session. The face atlas, lip grooves, smile curves and skin weights stay
intact. The controls require independent textured lips with a separate
color map, a normal map and unanimated color and roughness. Materials
with a custom shader are left alone.

Use `character_studio_review` with `lipTint` and `lipGloss`, or script with
`scene.tools.character_studio_edit(character="Iona", lip_tint=.68, lip_gloss=.55)`.
The tool range is −1 to 1, corresponding to −100 to +100 in the panel.
Omit a value to preserve it. Both portrait checks accept `--lips` on
the glance study. They compare editable packages, material isolation,
locks, rejected settings, history and restoration after reopening.

### Portrait finishing

Open the fitted project and choose **File → Character Studio → Scene
portrait → Path trace** (**Refine** on Head II). The large preview uses 32 samples, three bounces
and a 640 × 800 frame. Select **1024 × 1280** to trace the larger picture,
then **Save PNG** to save the displayed result. These settings belong
to the current inspection. The scene, Quick previews, thumbnails, EXR
outputs, sequence renderer and checkpoints stay unchanged.

| Studio | MCP `render_frame` field `portraitFinish` | Python `portrait_finish` | Denoiser | Display |
| --- | --- | --- | --- | --- |
| Native | omit | omit | MacPoly | Scene |
| OIDN | `oidn` | `"oidn"` | Open Image Denoise RT | Scene |
| AgX | `agx` | `"agx"` | MacPoly | OpenColorIO AgX |
| Both | `oidnAgx` | `"oidnAgx"` | Open Image Denoise RT | OpenColorIO AgX |

The optional runtime uses the local macOS Blender 5.3 distribution at
`/Applications/Blender.app`. It starts its isolated Python 3.13 interpreter
to use the included OIDN 2 CPU library and PyOpenColorIO with the bundled
AgX configuration. Blender itself does not launch. Only temporary float
planes, image dimensions and exposure are shared with the worker. The
worker has no project, user code or custom configuration input. MacPoly
does not download or redistribute the runtime. Select Native if absent.

OIDN receives the full noisy HDR frame and its matching noisy linear
albedo and world-normal guides before display or glow. The OCIO path uses
linear Rec.709, applies the shot's exposure once and outputs AgX for sRGB
instead of the scene tone mapper. Disable custom film color, grading,
grain, vignette, glare and chromatic aberration when choosing AgX.
These finishes support opaque whole Metal stills up to 2.5 megapixels,
with denoising on, at least two samples and no shutter or AOV export.
Use a scene without an active compositor for matching automation.

```python
from pathlib import Path
import macpoly

with macpoly.script("Studio portrait", needs=["tools.run"]) as scene:
    shot = scene.tools.render_frame(
        engine="pathtracer", camera="11   Gaze front", clip="Light • Studio",
        frame=48, width=1024, height=1280, spp=32, bounces=3,
        denoise=True, portrait_finish="oidnAgx", include_base64_image=True)
    Path("Iona.png").write_bytes(shot.pictures[0].data)
```

On the editable gaze or lip study use `--film` with PortraitCheck.swift
and check-portrait.py. This checks the combined finish on the same
hair-hidden frame at 640 × 800 through Studio, MCP and Python, including
reset and unsupported requests. Use the source project and the capture
directory as the final two paths for the Python check.

Run the isolated gray-patch, noise, invalid-input and cancellation controls
from the project root after building testable Debug products.

```bash
P="$PWD/.build/DD/Build/Products/Debug"
xcrun swiftc -j 2 -swift-version 5 -O -target arm64-apple-macos15.0 \
    -I "$P" -I Sources/PolyGeometry/include -L "$P" Scripts/Iona/CheckFilm.swift \
    -lPolyMetal -lPolyStorage -lPolyEvaluation -lPolyAutomation -lPolyCore \
    -lPolyGeometry -lc++ -lz -o .build/check-film
.build/check-film
```

### Directional hair lighting

Use Scene portrait → Path trace with hair visible. The shared Metal path
tracer uses the existing Hair materials in Studio, MCP and scripts. Compare
the same camera, clip, frame, exposure, sample count and finish before
changing the strand tint. In particular, lightening Roots changes the
pigment as well as the colour of the shadow. Keep a separate project for
that comparison. Quick preview still uses its own shading.

The controls in `PathTraceTileTests` integrate the direct response over a
white environment, check the two UV triangles, measure one and two strand
crossings and put a cutout or an opaque blocker on either side. See
[Portrait lighting](../Portrait/README.md#lighting-and-costs) for limits.

### Curved strands

With the hair visible, choose Scene portrait → Path trace. The same geometry
is automatic in MCP `render_frame` and Python `scene.tools.render_frame`
with `engine="pathtracer"` on Metal. For the blonde comparison use frame
48 of Light • Studio, the front camera, 1024 × 1280, 32 samples, 3 bounces
and OIDN + AgX. The optional +1 EV review is a separate display exposure.

The renderer reconstructs round Bézier segments from the evaluated groom
and its skinned filament base. The guide roots, animation, scalp attachments
and mesh remain editable. The generated scalp attachment triangles locate
roots and are omitted from this strand pass. Each control ring sets a point
on the curve. Its perimeter sets the circular diameter, matching average
width. Longitudinal V and material boundaries follow the original spans.

The taper controls shadow transmission and the coloured return. A thin
tip lets more light through. The surface highlight follows the strand
direction and narrows with lower Hair roughness. This approximation uses
the radius in groom space. Use Scene portrait to edit the fine layer's
clumping, flyaways and luster. MCP `character_studio_edit` and Python
`scene.tools.character_studio_edit` accept `hair_clump`, `hair_flyaways`
and `hair_luster`. The lower-wave Iona study uses 0.57, 0.026 and 0.8
respectively. Its swept base and combed guides are stored in the project.

Use an opaque Hair material on every slot, with either plain colour or the
Studio strand tint. Custom maps, painted point attributes, incompatible
geometry and mixed surface materials keep their triangle representation.
This does not convert arbitrary imported tubes. Quick preview, CPU tracing
and mesh export continue to use the original geometry.

`PathTraceTileTests/testRoundStrandGeometryAndFallback` checks continuity,
taper, changing material slots, an off-chord Metal hit and rejection of
incompatible layouts. Renderer revisions prevent reuse of older hair tiles.

For a matched hair-visible check use `--curves` in place of `--film`
with both PortraitCheck.swift and check-portrait.py on the same blonde
project. The Swift check saves the 640 × 800 frame and resets the finish.
The second check validates rejected settings, then compares each channel
of the MCP and Python renders to that native frame. Use a fresh output
directory. Both checks read the document without saving over it.
