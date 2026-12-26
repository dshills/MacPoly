# Character reference study

## Generate a character on this Mac

Choose **Add → Detailed Characters That Move → From Veyra**. Choose the local
Veyra app and FLUX.2 klein 4B folder if needed. Enter a character description
or pick **Try Alice**. **Create & Fit** keeps the original full-length picture
and opens a side-by-side preview. Use **Picture** to match the arms when
detected, or **Walk** to check the rig in motion. **Add Character** makes
one undoable edit. Cancel leaves the current document unchanged.

An unchanged Alice prompt applies the Atelier outfit and mallet automatically.
**Restore my look** returns to the fit from the picture. Custom prompts use
the editable figure and sampled colors. A single view cannot recover unseen
surfaces or arbitrary costume geometry. **Show artwork** opens the separate
attempt folder in Application Support/MacPoly/Veyra. It contains Request.json,
Generation.log and, on success, Artwork/Stand.png and the Veyra project.
A fit failure leaves the artwork available for another try with From Picture.

The optional helper can be prepared before building the Debug app.

```sh
Scripts/ReferenceFigure/generate.sh --prepare /path/to/Veyra
```

Build MacPoly after preparing the helper. A distribution build requires an
explicit MACPOLY_VEYRA_HELPER path to that executable. The helper uses the
local Veyra runtime and model. No model weights are bundled. For a repeatable
offscreen test on a configured Mac, launch Debug MacPoly with
MACPOLY_OFFSCREEN=1, MACPOLY_ISOLATED_DEFAULTS=1, MACPOLY_SNAPSHOT_ONLY=figure-veyra-check
and separate writable directories for MACPOLY_VEYRA_OUTPUT_ROOT, MACPOLY_RECOVERY_DIR
and MACPOLY_SNAPSHOT_DIR. VEYRA_RESOURCES and MACPOLY_VEYRA_MODEL can point to
Veyra.app/Contents/Resources and the local model folder.

## Start with a saved picture

Open **Add → Detailed Characters That Move → From Picture**. If the image
is already in the scene, select the reference and choose **Make Character…**.
Pick one upright, full-length person facing forward. Both eyes, shoulders,
hips, knees and ankles need to be visible. A photo or a Veyra illustration
works. Detection and preview run on this Mac.

To preview a complete costume, click **Try Alice**. It keeps the source
shoulder width, skin tone and arm marks. The illustrated proportions set the
head to 12.4% of total height and the hip to 60%. It applies the Atelier face
with a 32% smirk, ribbon braids, a cream and burgundy dress, boots and a separate mallet. Switch
between **Carry** and **Walk** to check the grip. Turn off **Mallet** to
preview the ordinary stance and walk. **Restore my look** returns to all
the settings you had before trying Alice.

Compare the original and the 3D preview. Drag **Legs** to raise or lower
the hip without changing overall height. **Head** changes the head size.
The sliders leave enough space for the torso. The front hem rises slightly
on long-legged Storybook figures. Adjust the face, hair and colors. Choose **Compare faces** to see the original beside a close-up of the
actual 3D head. Try **Face → Anime · Defiant** for narrower eyes and
lower brows. In this close-up, every anime preset offers **Calm**,
**Smirk** and **Fierce**. Drag **Strength** to blend the expression while
checking the pose. **Calm** clears the expression. The natural face
ignores these controls. After insertion use the Smirk and Fierce sliders
beside the face to adjust or animate the look. You can still change the
underlying face shape and colors independently.
**Reset** only resets the visible swatches.
To borrow a color directly from the drawing, open **Sample** beside
**Colors**, choose a swatch and click the original. Drag to inspect a
color before releasing. Press **Esc** to cancel sampling. Use **Compare
faces** for small areas such as eyes and lips. Sampling updates the live
3D preview and leaves the source picture untouched.
Choose **Full figure** to return to arm handles and clothing colors.
For a complete costume, try **Ribbon braids** and
**Outfit → Storybook dress**. This fits a buttoned blouse, collar, puff sleeves, bodice,
belt and hanging accessories, three printed tiers under a long train,
full leather gloves and short heeled boots. The new lacing and buckles fit
the height of the boots. It turns on **Bare legs**, which you can change.
Choose **Walk** and scrub past the hip to check how the swinging hand
clears the train. MacPoly measures the waist layers when it makes a walk.
Existing clips keep their keys.
After adding her, the **Temple Curls** layer controls the loose locks beside
the face. Select **Crown Bow** to adjust the width, thickness, twist and
tail length. **Fold** softens the loops and changes how the tails fall.
The slider keeps the vertex count fixed. Existing bows open at zero.
Agents can set `fold` between 0 and 1 on this layer with `character_hair`. **Twin braids** keeps the
original cut.

In **Hair → Layers**, select a layer of locks such as **Fringe** or
**Temple Curls**. Increase **Smooth Bends** for softer arcs in close-ups.
The artist’s guide points stay editable. The smoothing pass adds mesh detail
and preserves each guide’s root and tip. Set it to zero for the previous
interpolation and triangle budget. Older files use zero automatically.
Agents can pass `layers: [{"name":"Fringe","smoothing":0.9}]` to
`character_hair`. Braids and bows keep their own controls.

Agents can choose `hair: "ribbonBraids"` when adding a figure.
Select the shirt in **Outfit** to change **Cut → Plain / Blouse**.
The blouse has a shorter hem, a gathered front and buttons that bend
with the cloth. Adjust the sleeves, fit and trim independently of the skirt.
Agents can use `character_dress` with `pieces: ["shirt"]` and
`shirtShape: "blouse"` or `"plain"`. Leaving out the cut keeps it when recoloring.

Use the **Train**, **Dress** and **Leather** swatches to recolor the
outfit. The waist layers follow the hips with editable keys.
**Card skirt** and **Tiered skirt** give you the skirt alone.
Color changes repaint the cached poses. Reset restores the swatches.

Choose **Front**, **¾**, **Side** or **Back** to turn the preview, then
switch from **Stand** to **Walk**. Drag the slider to inspect a step or
press Play to loop it. The first pass renders the poses on demand. The
sheet reuses them for the next pass at that angle. Changing the angle
keeps the rig, while changing a character setting refreshes the fit.

When both arms are clear, select **Picture** to match the head tilt,
arm bends and stance. Try **Front** to compare the two silhouettes.
Drag the four dots on the original to line the elbows and wrists up
with the drawing. The preview follows each adjustment. **Reset** beside
the pose controls restores the detected joints and leaves colors alone.
Corrections stay with the preview when switching views and poses.
Set **Right hand** and **Left hand** independently. **Holding** curls
the fingers. **On the Hip** moves the arm to the waist and fits the
fingers to it. Dragging that elbow or wrist releases the hip.
**Swap hands** swaps the choices. **Clear** returns both hands to
the default while keeping your marks. These choices affect only the
Picture Pose clip.
Select **Add Character** with Picture showing to keep **Picture Pose**
as a separate editable key at frame zero. In a scene without clips it
opens on that still. Stand and Walk start playback instead. The figure includes
editable bones, expressions and five basic moves. With **Mallet** on,
MacPoly also saves **Shoulder Carry**, **Carry Walk** and, when it could
read both arms, **Picture Pose**. The mallet rests beside the figure in
the other clips. **Picture** keeps both hands available for manual poses.
Use **Pose Bones** to change the
stance. Undo removes the entire addition in one step. For a new picture,
turn off **Keep reference in project** to leave the source out of the file.

### From one illustration to a posed and walking Alice

Agents can set `mallet: true` on `character_add` to create a prop with the
figure in one undo step. It requires individual fingers and defaults to
medium detail. The reply includes `malletID`. Select the prop to edit its
shape and five finishes, or choose either carry clip to pose the arm.
With full gloves, MacPoly adjusts the finger bends against the mallet
surface before writing the carry keys. Fingerless gloves use the standard grip.
The following script adds lighting, a courtyard and a left hand on the hip.

With `MACPOLY_BIN` pointing to your local build, try this from the repository root.

```sh
python3 Scripts/ReferenceFigure/atelier.py Atelier.png Study --atelier-marks --movie
```

Use a new output folder. **--atelier-marks** applies four hand-placed
elbow and wrist positions and the head and leg proportions from Try Alice.
Omit it for another standing figure so MacPoly estimates its proportions and arms.
The drawing supplies proportions and the Picture Pose. This recipe supplies
Alice’s outfit, palette, face preset, hair, mallet and courtyard. It needs
a clear view of both arms. It does not reconstruct unseen parts of the image.

Open **Carry.macpoly** for a smaller scene with the rig, or **Alice.macpoly**
to keep the backdrop. Select **Alice Picture Pose** to adjust the original
stance. **Alice Idle** and **Alice Walk** have empty hands. **Alice Shoulder
Carry** and **Alice Carry Walk** hold the same editable prop.
**Compare.html** opens locally and includes a slider on **Art**.
**--movie** adds the garden walk. **Validation.json** and **Resume.json**
report scene checks, motion and grip after saving and reopening.

### Put a prop in her hand

Choose **Walks and Other Moves…** for the figure. Deselect any basic
moves you want to keep unchanged. Choose **Carry** and **Carry Walk**
together. Use the **Carry** picker to choose a loose mesh with its
origin at the grip, then **Add Moves**. Choose **Pose only** to try
just the stance. The handle should run along the longest axis of
the object. Keep its far end clear of the head. Check the side and
back views for clearance, especially with wide or curved props.

Agents can call `character_moves` once with
`{"skeleton":"Alice Rig","moves":["shoulderCarry","carryWalk"],"carryObject":"Alice Mallet"}`.
The prop needs to be in the scene and free of bone attachments. Only
these two moves pick it up. For a hand with articulated fingers the
reply reports contact counts under `carry.fingersTouching`. Undo
removes the move and its grip together.

For the native Alice study, use the **Starter.macpoly** that has
**Alice Rig**, **Alice Picture Pose** and a **Hero** camera. Point
`MACPOLY_BIN` at the local CLI build and choose a new folder.

```sh
python3 Scripts/ReferenceFigure/carry.py Starter.macpoly Carry --hip --review Atelier.png
```

This builds the mallet, saves a separate **Carry.macpoly** with both
loops and renders two stills. **--hip** fits the free hand to the
waist throughout Shoulder Carry. **--review** reopens the saved model,
checks it and renders both movies for an offline **Compare.html**.
Open **Art** to slide between the original PNG and the 3D pose.

### Take just one move into Blender

Open the studio character in MacPoly, export as GLB and set **Clips** to
**Alice Carry Walk**. Leave **Animation for** on **Most apps**. Review the
conversion list before saving. Set Blender to 30 fps for this study and import
the GLB into an empty scene. The walk and its mallet motion load together.
**All clips** still exports the whole collection with the active move first.

For an agent, pass `clip: "Alice Carry Walk"` to `export_glb`. A name or
UUID works. The reply lists `exportedClips`. For the CLI use

```sh
macpoly export Study/Carry.macpoly --format glb --clip "Alice Carry Walk" --output CarryWalk.glb --json
```

Review any conversion warnings before approving them. The studio example
needs `--allow-loss animation --allow-loss materials --allow-loss lighting`.
The file carries the sampled animation. Keep the MacPoly project for the
original editable constraints, materials and lighting. With `--current-pose`
the clip selects the source of a frozen frame and no animation is exported.

### Fit the figure from an agent

For agents, add a reference with `scene_reference_picture` and give
`character_add` its `picture` ID and `matchPose: true`. Set `facePreset: "atelier"` to
start with that face in the same undo step. Presets imply anime and need
at least medium detail. To match Try Alice, specify `head: 0.124` and
`legs: 0.60`, then call `character_face` after insertion with the character
name, `look: "smirk"` and `amount: 0.32`.
Call `character_face` with only `character` to inspect the saved settings,
preset and base expression without editing. A customized face may have no
matching preset. Mixed sliders have no single look or amount. A clip can
animate the sliders beyond these base values.
The `character_add` reply includes
`picturePose.name` and `picturePose.clipID` alongside the requested moves.
Omit matchPose for a normal fit. If the arm marks are uncertain, that
fit still works and `pictureFit.poseAvailable` is false.

For a correction, also pass `armMarks` with the joints to move. Names
are anatomical left and right. Each coordinate is a fraction of the
original width and height, measured from the upper left. For example

```json
{"name":"Alice","picture":"Atelier","matchPose":true,
 "pictureHands":{"right":"hold","left":"hip"},
 "armMarks":{"leftWrist":[0.665,0.352],"rightWrist":[0.225,0.182]},
 "hair":"twinBraids","skirt":"storybook","bareLegs":true}
```

You can also supply `leftElbow` and `rightElbow`. For further edits,
use `character_hands` with `clip` set to the returned Picture Pose ID.

The fit estimates proportions and samples color swatches. Depth is
inferred. Wrist placement can need adjustment and grips are separate. The rig, face
and wardrobe use presets. The custom Alice costume, props and stage below
are a separate scripted study.

For local verification, give the Debug snapshot harness an absolute
`MACPOLY_FIGURE_REFERENCE` file path, a fresh `MACPOLY_SNAPSHOT_DIR` and
`MACPOLY_SNAPSHOT_ONLY=figure-picture,figure-walk,figure-picture-check`. The checks
cover changing the preview, scrubbing and playing the walk, reusing frames,
adding the rig and undoing the import. With a clear view of both arms,
include `figure-match,figure-match-check` for pose fitting and undo.
Use `figure-match-hands,figure-match-hands-check` for hand posing.
Use `figure-match-storybook,figure-match-storybook-check` for the full
costume, recoloring, hand posing, walking and undo. To inspect **Try Alice**,
use `figure-alice,figure-alice-face,figure-alice-walk,figure-alice-check`.
These show the carry, portrait and stride and check insertion and undo.

To compare a starter with a separately built costume, put the native
`figure-picture.png` snapshot in a `UI` subfolder of the starter directory
and a render of the starter walk in `Walk.mp4` at its root. For a posed
starter, use `UI/figure-match.png` instead and include `Picture Pose.png`.
An optional `Adjusted.png` from the same camera before finger posing
enables a comparison slider in the Pose tab. For an outfit comparison,
include the earlier outfit as `Base.png` instead. Add `Portrait.png`
and `Classic.png` from a matching close camera to compare faces. Run
`python3 Scripts/ReferenceFigure/review.py original.png /tmp/Alice --starter /tmp/Starter`.
This creates a standalone `Compare.html` in the starter directory, leaving
the original pose review untouched.

## Optional local illustration

Use a built Veyra checkout with a working local FLUX.2 klein 4B installation.
The script builds VeyraCore in MacPoly's scratch directory. It uses the
managed runtime in Veyra's .build/Veyra.app/Contents/Resources. Set
VEYRA_RESOURCES to use another copy of that resources folder.

From the MacPoly checkout, supply a new output folder under an existing parent.

```sh
Scripts/ReferenceFigure/generate.sh /path/to/Veyra "/path/to/FLUX.2 klein 4B" \
    Scripts/ReferenceFigure/Alice.json /tmp/MyReferences
```

The result includes Stand.png and References.veyraproject with the attempt
history. Edit a copy of Alice.json to try other prompts and seeds. Each run
can have one to eight requests with distinct names. Inspect the picture
before using it. A model can draw an impossible grip or a hidden joint.

## Fit and pose

Use Python 3.10 or later, Xcode with Vision, and a MacPoly command-line
build from this checkout. Use an upright, opaque PNG of a single adult
standing toward the viewer in a relaxed stance, both feet visible. Each
output directory must be new.

```sh
export MACPOLY_BIN=/path/to/macpoly
python3 Scripts/ReferenceFigure/fit.py /tmp/MyReferences/Stand.png /tmp/Alice --alice --movie
python3 Scripts/ReferenceFigure/review.py /tmp/MyReferences/Stand.png /tmp/Alice
python3 Scripts/ReferenceFigure/pose.py /tmp/Alice/Alice.macpoly /tmp/Challenge
python3 Scripts/ReferenceFigure/test_fit.py
```

The image can come from any source. Vision estimates 2D joints locally.
Measurements.json includes the estimates, confidence, colors and fit. The
picture stays alongside the figure as a locked viewport reference. It never
appears in the rendered image. The program rejects ambiguous or incomplete
poses. A foreshortened view or shadows on the hair can still skew a fit.

* With --alice, put the mallet hand near shoulder height on the viewer's
  left. The script adjusts the head scale and tilt, hair palette, hand
  target, weight shift and foot spacing on the existing Hammer Alice rig.
  The hammer follows the right hand. The other wrist follows the belt.
  Gloves are fitted before the fingers close. On a full hand, use
  `character_dress` with `pieces=["gloves"]` and `sleeves=1` for covered
  fingertips, or `sleeves=0` for fingerless gloves. The `grips` list in
  Validation.json reports the peak number of fingers touching the prop
  per clip, so also check the motion for slips between poses. Costume,
  expression, back of the figure, depth and motion are artist-authored.
  Alice Rig.macpoly omits the garden for easier editing. Alice.macpoly has
  cameras and scenery. Hammer Stand, Hammer Walk and Challenge use one skeleton.
  In the editor use Pose Bones and the hand goals to adjust the figure.
  review.py makes a standalone Alice.html to compare the art, poses and
  walk on a phone. pose.py reopens the staged file, changes the direction
  of her gaze and saves a separate document with an additional clip.
* Without --alice, use a front view with arms down for the Rowan courier.
  Shoulder span, head and leg proportions and sampled colors drive a
  generic dressed rig. Use --height to set its height in meters.
* --movie also renders a short walk, and run and jump for Rowan. Look at
  Validation.json for the scene check and export information. Check the
  output visually before relying on grip contact or foot placement.

## Posing her face

In a newly fitted Alice project, select **Hammer Alice Head** and open
**Shape Keys → Face Sliders**. The **Blink** and **Arch** pads work on
both sides when dragged up and just one when dragged sideways. **Smirk**
lifts the corner of her mouth. Each shape is editable. Automatic blinking
runs on clips at least two seconds long. Play **Hammer Stand** to see the
brow and smile keys with the blink. The shorter walk keeps her eyes open.

For a pose in a separate file, try the following command.

```sh
python3 Scripts/ReferenceFigure/pose.py /tmp/Alice/Alice.macpoly /tmp/Wink \
    --wind -0.7 --look 30 --wink left --arch -0.7 --smirk 0.85
```

The eyes are named from Alice's point of view. Arch ranges from -1 for
her right brow to +1 for her left. Smirk ranges from 0 to 1. For older
rigs without these controls, leave the three expression options out.
With `--movie`, the Alice fit also writes `Expression.mp4`. The offline
review includes it when available. Pass `--save-as /tmp/NewReview.html`
to review.py to keep earlier comparisons intact.

For a direct comparison, use two sets of renders with the same cameras.
Drag the divider on a still to reveal the earlier or latest image.
Arrow keys move the divider when it has focus. Outside the slider and
movie controls, they switch views. The HTML file embeds the pictures
and clips, so it can be large.

```sh
python3 Scripts/ReferenceFigure/review.py /tmp/Art.png /tmp/Alice \
    --previous /tmp/EarlierAlice --save-as /tmp/Compare.html
```

## Adjusting the braids and dress

New Alice documents include seven bones for the braids and skirt. In **Pose Bones**, turn
**Plait.L** or **Plait.R** at the shoulder, then adjust the loose ends
with **Tassel.L** or **Tassel.R**. **Petticoat** moves the four lace
layers together. **Train** moves the long burgundy fabric separately.
Rotate **Train Hem** to raise or lower its trailing edge. The two bones
have independent timing in the walk so the velvet follows the turn of
the hips and the edge catches up a little later.

The stand and walk clips carry ordinary editable rotation keys. A damped
response to the rhythm of the step gives the longer pieces a delay.
The roots blend into the head or torso and the waist stays with the hips.
This movement is authored for these clips. There is no collision solver
to keep cloth clear of the legs for every possible pose.

For a quick comparison, change the head angle and sweep the costume to
the left in a new copy. The head angle is relative to the chest.

```sh
python3 Scripts/ReferenceFigure/pose.py /tmp/Alice/Alice.macpoly /tmp/Breeze --look 32 --wind -0.8 --hem 0.6
python3 -B -m unittest discover -s Scripts/ReferenceFigure
```

Wind runs from -1 to 1. Leave it at zero on rigs without the plait and
cloth bones. The optional hem control runs from -1 (lower) to 1 (lift).
Leave it at zero on earlier rigs without **Train Hem**.

For an edit-first workflow, add `--rig-only` to `fit.py --alice`. The result
is Alice Rig.macpoly, Measurements.json and Validation.json. This saves all
the same character controls and clips and validates the document. The fast
path skips the garden, render cameras, motion analysis, stills and movie.
After editing that rig, stage the saved version directly. Use a fresh
output directory and keep the fitted object names and clips. Place the
measurements file beside the rig to recover its portrait framing. Without
it the portrait camera aims near the center.

```sh
python3 Scripts/ReferenceFigure/stage.py "/tmp/Alice/Alice Rig.macpoly" /tmp/Garden
```

This reopens the character, checks the motions and saves a separate
`Alice.macpoly` with the garden and four rendered views. Add `--movie`
to include the two animation loops. Use the rig without scenery as
input so that the cameras, lighting and garden are added just once.
The original illustration isn't needed to render the saved rig.

## Put the same Alice in a different stance

Use the staged project from `--alice` and another front view with the
mallet at shoulder height. Reusing the original illustration works too.

```sh
python3 Scripts/ReferenceFigure/pose.py /tmp/Alice/Alice.macpoly /tmp/Defiant \
  --stance-from /tmp/MyReferences/Stand.png --clip Defiant --lift-cm -4 \
  --look 9 --smirk .43 --arch -.81 --wind -.65 --hem .65
```

Open `Stance.macpoly` in the new folder and choose **Defiant** on the
timeline. The four-second breathing loop uses the picture for weight
shift, feet, head tilt and grip. The same bones, clothing, face and
held prop carry over. `--lift-cm` adjusts the gripping hand by up to
five centimeters in either direction, within reach. The other hand
stays at the belt. Use a new clip name for each variation you keep.
The folder also includes a still and the motion check in Validation.json.
Without `--stance-from` the script uses the forward-reaching Challenge pose.

## Hair motion

Select **Hammer Alice Rig** and open **Pose Bones**. The two new bones
**Curl.L** and **Curl.R** move the loose hair at each temple. Try a small
rotation around Z. The fringe stays near the eyes and the crown follows
the head. **Plait** and **Tassel** still control the braids separately.
The walking and breathing loops include both kinds of motion.

The pose script uses the temple bones when it finds them on this rig.
It can reopen an older fitted project without adding bones to the skeleton.


## Try another hair color

With `--alice`, leave the color to the source image, or pass
`--hair honey`, `--hair copper`, `--hair walnut` or `--hair midnight`.
The chosen palette covers the crown, fine temple curls, braids and loose
ends, leaving the red ribbons alone. The original swatches stay in
`Measurements.json` alongside the applied `fit.hairPalette`.

## Compare the original illustration

```sh
python3 Scripts/ReferenceFigure/review.py /tmp/Art.png /tmp/Alice --compare-art --save-as /tmp/ArtReview.html
```

On the **Art** tab, drag left for the illustration and right for the
standing model. The review preserves both aspect ratios and uses the
same full-size image as the **Stand** tab. Combine this with `--previous`
to compare the four rendered views with an earlier fit in the same file.

To put the editable starter directly beside its source on **Art**, use
`--starter /tmp/Starter --compare-starter`. The comparison reuses the
full-resolution `Picture Pose.png` from the **Pose** tab. The custom
garden model stays available under **Dress**.

## Fit a four-view turnaround

In Character from Veyra choose **Four-view turnaround**, describe one standing adult and use Create & Fit. For a saved sheet use Character from Picture. Use a landscape image up to 4096 pixels wide, with equally spaced front, profile, back and turned views on white. One shared prompt generates the four columns. Check the view order and likeness since the model can vary the pose. The angle selector pairs the original panels with the rig. Portrait, arm editing and color sampling always use the front.

The fitter separates the figures at low-ink gaps, measures Vision landmarks and compares outlines. It rejects incompatible scales and estimates hip level from the waist when clothing obscures the legs. Check Build, Head and Legs before adding. These measurements drive a parametric mesh. Hidden surfaces and depth come from the template. Keep reference saves all four images as locked, editable guides.

On the Rowan sheet, the prior single-image workflow refused the input. Four views contributed to the new fit. Vision missed the hips. The front estimate placed the hip at 53.9% of standing height, and the combined fit at 55.7%. The native walk test exported through GLB and reopened in Blender 5.3.0 with three character meshes, 105 bones and one action. This checks interchange rather than anatomical ground truth.

## Fit face

Choose Fit face in Character from Picture. On a frontal portrait check the detected eyes and drag the landmarks to the cheek, jaw, nose and mouth. If Vision misses the face, the sheet seeds the points from the eye line. The solver adjusts the selected Natural or Anime head. The resulting face settings are editable. A single front view cannot determine the depth of a nose or the hidden profile.

Using 14 hand-placed pins on Rowan, the mean error for eye spacing, mouth width, eye-to-mouth and eye-to-nose distances fell from 1.60 to 0.25 pixels after normalizing eye-to-chin distance to 30 pixels. This compares projected parameter guides, not rendered likeness. In Blender 5.3.0 both GLBs opened with 22 non-basis shapes and the same 105-bone skeleton.
