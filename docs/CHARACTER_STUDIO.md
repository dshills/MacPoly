# Character Studio

[Make a three-pose wink](studio/portrait.md) · [Compare body motion](BODY_DYNAMICS.md) · [Automate a draft](CHARACTER_STUDIO_MCP.md)

Open **File → Character Studio…** in the MacPoly window that should receive the character. Starting the app with `--character-studio --empty` opens the workspace on an empty scene. The Studio window belongs to that document. You can switch to another window without applying the draft.

## Start with a portrait

On a local build with the [four portrait projects](../Scripts/Iona/README.md#local-portrait-gallery), **File → Character Studio…** opens a gallery for a fresh scene. Choose **Kenji**, **Evan**, **Amara** or **Priya**. The new untitled document opens with **Scene portrait** ready to edit. Its 45 sculpt controls are independent of the 12 shapes used by the animation. Use **Apply to Scene**, then save the document as a **.macpoly** project to keep the groom, expression, eye materials, lights and cameras together.

Choose **Full-body presets** to start a procedural draft. From a draft, **Portraits…** brings back the gallery without replacing the draft. If the open scene already contains a portrait, use **Scene portrait…** to resume editing it. Portraits start as head studies. Add a body for a fitted walk, or start from a full-body preset for a procedural draft.

The same four names work through [MCP and scripting](CHARACTER_STUDIO_MCP.md#start-a-portrait-project).

### Fit the face from photographs

Choose **Scene portrait… → Photo fit** on a starter or a portrait already fitted to a body. Pick two upright pictures of the same person with open eyes and a resting mouth. Show the entire chin. Use a straight-on front view and a full profile facing either way. The picker reads a single JPEG, PNG, HEIC or TIFF up to 32 MB. **Fit photos** uses on-device landmarks and the visible side contour.

Under **Compare**, choose **Front** or **Side**. Drag the divider to reveal more of the photo or portrait. Studio lines up the eyes and scales both views to the same eye-to-chin height. A mirrored label means the profile photo faces the other way. Choose **Side by side** for the full, uncropped pictures. Studio also shows them side by side when it cannot confidently align them. This comparison leaves the fit and the source photos unchanged. Return to **Sculpt** for local corrections.

Adjust **Photo eyes**, **Photo nose**, **Photo mouth** and **Photo jaw** independently. **Base** turns the unlocked fit weights down to zero. **Full fit** sets them to one. **Apply to Scene** stores the four shapes as one undoable edit. A refit replaces those four shapes using the saved sculpt, so apply any changes you want included in its measurements first. Unlock all four before refitting. A renamed, animated or otherwise linked photo shape can still be edited separately, but blocks automatic replacement.

The photos suggest proportions, not a measured scan. Tilt, lens distance, glasses, heavy facial hair and different expressions can change the result. The fitter keeps the current head size, complexion, hairstyle, expression tracks and rig. Pictures chosen in the panel stay local and are not embedded. [MCP and scripting](CHARACTER_STUDIO_MCP.md#fit-a-portrait-from-two-photos) use explicit scene pictures, which **are** saved with the project. A dense fit can require a newer reader for indexed shape keys. Save to a new project if sharing with older builds.

### Put a portrait on a body

In **Scene portrait…**, apply any face edits first, then choose **Add body**. Use an unparented starter with its original facial take active. The operation fits the neck to a clothed figure, binds the head and hair to the same skeleton, and selects a new take that combines the walk with the portrait's expressions. Choose **Full length** to see the feet, or **Portrait • motion** to watch the face. The cameras stay in the studio.

Use **Undo** to restore the bust. Save the assembled figure as a new `.macpoly` project to keep its original portrait controls, grooms, separate source clips and combined performance. The custom portrait and its new stage live in the scene. Saving a procedural body recipe alone cannot recreate them. [Review and apply with MCP or automate the fit in a script](CHARACTER_STUDIO_MCP.md#fit-a-body-to-a-portrait).

### Customize a fitted portrait

Reopen **Scene portrait…** after adding the body. Use **Body** with the **Full length** camera to adjust shoulders, chest, waist and hips. The fitted clothes follow the same changes. Use **Portrait • motion** and **Skin** for age and skin tone. Age adds or softens fine relief. These controls are relative to the original portrait and do not estimate a person's age.

Use **Sculpt** to adjust facial proportions in the same review. A slider at zero returns to the starter value. **Reset body** or **Reset skin** restores that page to the values at the start of this edit. Check the preview and choose **Apply to Scene** to commit the changes together. Undo restores the previous fit.

### Direct a new performance

With a fitted portrait selected, choose its combined walk and portrait take. Open **Scene portrait… → Acting**, select **Portrait • motion**, and scrub the timeline. A signed **Glance** steers the eyes. **Blink** closes the lids, **Smile** raises the cheeks and mouth corners, and **Breath** moves the chest and fitted clothing. Zero leaves that part of the source motion alone.

Under **Speech cues**, try the example or enter one frame, sound and optional strength per line. For example, enter `5 IY`, `16 UW` and `20 REST` on successive lines to spread the lips, round them and let them settle. This is silent animation. Choose **Apply to Scene** to create and select an editable copy. The original take stays available. Undo removes the copy and restores the previous selection. [MCP and script walkthrough](CHARACTER_STUDIO_MCP.md#direct-a-fitted-portrait-performance).


[Reviewed MCP edits and scripting examples](CHARACTER_STUDIO_MCP.md#customize-a-fitted-portrait) use the same six values.

### Style the fitted hair

Select the fitted portrait, choose **Scene portrait… → Hair** and scrub to about a third of the way through the performance. Set children per guide, clumping, frizz and luster together across the matched layers. The controls require separate materials and matching settings on the shadow, body, glint and optional silver layers. Reset hair restores the values from when you opened the panel.

Set **Breeze** left or right to add a seven-key gust on a new copy of the active performance. Zero keeps the current take. Apply acting changes first, then reopen the panel to add wind. Later you can edit the body's custom breeze curve. The original guides stay pinned and each strand keeps its segment lengths. This is a posed bend with no collision simulation. Use the body's **Outfit** controls to change clothing separately.

Use [the same groom settings in MCP and scripts](CHARACTER_STUDIO_MCP.md#style-a-fitted-portrait-and-add-a-breeze). Undo removes the whole reviewed hair edit, including the new take.

### Compare the quick preview to the finished portrait

Open **Scene portrait…** on a Head II portrait, before or after adding a body. The three preview choices leave the scene and its undo history intact.

- **Traced** shows how the lights reach the eyes, skin and hair. It renders 512 × 640 at eight samples and four bounces with native denoising and AgX. It starts selected on a Mac with Metal ray tracing when the display is unmodified. Use it to judge gaze and eyelid shadows.
- **Film** smooths edges and softens highlights in the raster preview. It is the default without hardware ray tracing.
- **Scene** uses the saved display settings in the raster preview. It starts selected when you have a custom display, film color configuration or active compositor. Traced is unavailable with an active compositor.

Use **Refine** for the larger, 32-sample path trace with separate finish controls. On older Iona portraits this is called **Path trace**. Expect differences in color and detail between finishes.

**Orbit** uses the matching Front, Three-quarter and Profile cameras on the original static portrait stage. Drag the picture or use Turn, Elevation and Zoom. Reset returns to Front. Exit orbit restores your previous camera. The orbit stays centered on the stage as the character moves. These view changes leave the saved camera, grade and undo history alone.

For automation, see [Traced, Film and Orbit](CHARACTER_STUDIO_MCP.md#preview-a-fitted-portrait-in-film). During ordinary viewport playback, dense fitted hair with a breeze uses a consistent set of strand samples across frames. The portrait editor and finished renders use the full strands.

## Create and edit

1. Choose a starting point from **Presets**. Theo and Kai use natural proportions. Mira and Aya use illustrated faces. The presets are editable starting shapes.
2. Name the character. In **Body → Sliders**, set height in meters, head and leg shares, build and muscle definition. A share of 0.50 means half the standing height. Shape shoulders, chest, waist and hips independently. These four contour controls keep the joint centers fixed. Upper arm and forearm lengths are multipliers from 0.80 to 1.20. Knee height is the fraction of the vertical distance from ankle to hip. Changing it leaves the feet and total height in place. Both sides share the new proportions. **Medium** is a useful starting resolution. **High** rebuilds a denser surface.
3. Select **Face → Front → Linked**. Drag the paired points on the front diagram to change width, cheeks, eyes, mouth or jaw. Drag the nose vertically for height and horizontally for size. The chin controls face length. Switch to **Profile** for a side view. Drag the nose or lips outward for nose size or lip fullness, and vertically for height. Drag the chin outward for projection and vertically for face length. Linked and Profile edit the shared base. For an individual cheek or jaw, select **Left** or **Right** on the front map. The feature selector underneath gives finer adjustments. Natural faces offer 15 settings and illustrated faces offer 29.
4. In **Expression → Base**, set each smile corner and eyelid separately. L and R are the character's own sides. Use **Expression → Eyes** for independent squint and two-axis gaze on either face style. The brow and jaw sliders affect the whole face. Enable fitted teeth to add two arches with 28 crowns. Lower teeth share the jaw morph. **Surface** sets skin and eye colors, skin roughness and subsurface scattering. Scattering depends on the shader and lighting.
5. In **Hair**, choose a guided cut, sculpted locks or [windblown strands](#windblown-strands). Use **Comb** to sweep and resize groups of locks. For individual offsets, select **Guides**. Select a layer and guide, drag its tip sideways and up or down, then adjust depth. The root stays attached as the head changes. Tip offsets use head heights, with the center of the pad at the original tip. Use **Bend** to reshape the middle of a guide while keeping its root and tip in place. On mirrored layers, **Linked** moves both sides. **Left** and **Right** add separate offsets for the character’s own sides. Reset a handle to remove just that adjustment. Settings such as curl, taper and loose strands affect the selected layer. Each cut remembers its own edits. Turning off fitted hair keeps the painted scalp of the original figure.
6. In **Wardrobe**, choose the base clothing. Add a shirt, blouse or jacket and adjust ease, sleeves and trim. Boots and gloves follow the same skeleton. Pleats use a pinned waistband and a deterministic relaxation against the hips during fitting. The skirt is a separate skinned object. For a layered skirt, adjust tiers, edging, length, fullness, flare and gathers. **Swing** adds motion through skirt bones. **Stiffness** sets how quickly it settles. Inspect motion for intersections, especially when mixing fitted layers with extreme proportions.
7. In **Hands**, choose the character's left or right hand. Pick a gesture and adjust curl, spread and thumb. Open **Fingers** and select a digit. Edit knuckle, middle and tip bends and the side angle. For thumbs, edit opposition, movement across the palm and two bends. Static angle edits stay fixed across gestures and clips unless animated with **Keys**. Other angles still follow the gesture. **Reset finger** releases the selected digit. **From clip** follows the motion between overrides. Copy transfers the static gesture and finger edits to the other hand. **Reset hand** clears this side’s static settings. **Shape** affects both hands.
8. In **Motion → Standing**, choose **Arms** for independent upper arm, forearm, wrist bend and roll angles. Arm angles start at zero pointing down and increase outward. **Spine** controls head turn, nod, tilt, chest turn and lean. **Legs** controls stance width and each foot's forward step, lift, ankle pitch and turn. Step and lift are fractions of leg length. The solver bends the knees to reach the feet. Wrist, head and torso angles are offsets from the starting pose. The custom pose becomes a separate **Picture Pose** clip. **Reset pose** removes it while keeping the hand gestures.
9. Select the clip tab to preview movement with natural, bouncy or heavy timing. The scrubber samples 24 intervals. Switch to **Hands** to examine the same sample close up. Drag to orbit or use the viewfinder to return to the front. The first loop renders on demand. Repeated frames use cached images. Measurements run along the rig in its rest pose.

**Save** writes an editable `.mpcharacter` file. **Open** restores it in Studio. **Add to Scene** creates a new figure with its own rig, meshes, materials, facial controls and animation. One undo in the scene removes the insertion. Use the normal MacPoly scene save to keep edits made there, including sculpting, rig changes, hair guides, surface work and animation. The Studio file and scene are independent. Reopening the Studio file and adding again creates another character. Hand edits to scene geometry do not flow back into the recipe.

With the Studio window active, Command-O opens recipes and Command-S saves the current recipe. Use Shift-Command-S to choose a new location. Command-Z and Shift-Command-Z step through draft edits. A slider, face marker or hair guide drag occupies one history step, including any pause. Returning to its starting value keeps the redo history. Opening a recipe starts a fresh history. Switch to the scene window to save or undo scene changes.

## Windblown strands

Open **File → Character Studio… → Hair** and turn on **Windblown strands**. Keep fitted hair enabled. Use the hair color to tint the strands. Play the clip and orbit to see the roots and ends together.

- **Length** sets the nominal free length from 10 to 78 cm. The layered tips end at different distances.
- **Density** changes the number of strands. Use a lower density while trying different lengths.
- **Wind response** controls how strongly the hair reacts to gusts. At zero it follows the head without wind.
- **Scalp coverage** adjusts how far the roots spread over the scalp.

Strands use version 8 of the editable `.mpcharacter` recipe. Combining them with **Natural portrait study** selects version 10 so older editors cannot silently drop the hair. Turn off **Windblown strands** to return to the previous cut, guide edits and locks. **Comb** and **Guides** work on layered hair. The recipe returns to the version required by the remaining settings.

In MCP, call `character_studio_recipe` with `{"preset":"Theo","changes":{"strandHair":{"length":0.9,"density":0.75,"windResponse":0.8,"scalpCoverage":0.95}}}`. All four values run from 0 to 1. Pass the returned `recipe` instead of `preset` to edit just one value. An empty `strandHair` object selects the defaults on first use. Set it to `null` to restore the prior cut.

The same changes work in a Python script with `tools.run` permission.

```python
draft = scene.tools.character_studio_recipe(
    preset="Theo",
    changes={"strandHair": {"length": 0.9, "density": 0.75,
                            "windResponse": 0.8, "scalpCoverage": 0.95}}
).result["recipe"]
calm = scene.tools.character_studio_recipe(
    recipe=draft, changes={"strandHair": {"windResponse": 0}}
).result["recipe"]
```

## Check movement in clothes

Choose **Body → Dynamics → Add Natural v1** to set up chest, lower body and upper body motion in one step. The preset fills in missing groups. It keeps your painted masks, adjustments for each side and any groups you switched off. Once all three groups are present, the button is dimmed. Use the individual controls below it to change the result.

1. Choose **Idle** and a fitted shirt. Under [upper body motion](BODY_DYNAMICS.md#upper-body-motion), choose **Follow Idle pose** to see the waist move with the chest.
2. Try **Run** with fitted trousers. Pause as a foot lands and toggle [lower body motion](BODY_DYNAMICS.md#lower-body-motion). Check the trouser legs at that same frame.
3. [Paint a motion mask](BODY_DYNAMICS.md#painting-motion-masks) to reduce movement in one area. Save the draft to keep the individual settings.

For [MCP and scripts](CHARACTER_STUDIO_MCP.md#body-dynamics-and-versioned-recipes), pass `{"dynamicsPreset": "natural-v1"}` inside `changes` on `character_studio_recipe`. In Python, use `scene.tools.character_studio_recipe(preset="Theo", changes={"dynamicsPreset": "natural-v1"})`. To work on an existing character, supply its `recipe` in place of `preset`. Explicit group settings in the same call take priority. A group cleared with `null` stays absent for that call.

## Save a portrait appearance

For a natural face at medium or high detail, choose **Surface → Portrait materials**. This saves the iris detail, wet eye coating, skin maps and eligible fitted hair in the character recipe. **View → Show portrait materials** makes a temporary comparison without changing the file or what **Add to Scene** creates. Reopening restores the saved setting. Switching to a face style that cannot use these materials turns them off.

The saved option requires recipe version 7 or later. Turning it off returns to the version required by the other settings, including guide locks. Short, swept and curly single-material cuts can carry strands. Layered cuts retain their original styling. In a native project the materials, rig and strand guides are editable. GLB carries textures, animation and the skinned haircut. Individual fibers and the exact scattering and eye lighting stay in MacPoly.

When Studio can fit upper lashes to both eyelids, it adds them to the animated face. They follow blinks and travel with the face in GLB. If a custom groom cannot use the fitted haircut, export names the affected object and stops. Keep the native project and remove the unsupported groom only from a separate export copy.

Use [the same setting in MCP and scripts](CHARACTER_STUDIO_MCP.md) with `character_studio_recipe` and `changes.portraitMaterials`. Use `character_studio_preview` to compare the two looks.

## Sculpt the resting face

On a natural face with medium or high detail, choose **Face → Natural portrait study**. This reshapes the rest surface around the eyes, nose, lips and jaw. Turn on **Surface → Portrait materials** to see the fine skin and brows. The study saves a version 9 draft, or version 10 with windblown strands. Keep a copy of the original for older readers. Turning the study off clears its extra depth values and restores the minimum version for the remaining settings.

In **Front → Edit on face**, compare **Front**, **−35°** and **35°**. Toggle **Clay view** to check the shape without changing the saved materials. With **Drag cheeks in depth** enabled, drag outward to bring the cheek forward. **Linked** moves both sides. **Pin for drag** protects one side for a linked adjustment. Escape cancels the current drag and a completed drag takes one undo. Use the numerical depth fields for a precise change. The [automation guide](CHARACTER_STUDIO_MCP.md) shows how to set those same values from MCP or a script.

1. Open **Face → Front**. **Linked** is the default. Choose **Left** or **Right** to see the cheek and jaw handles. L and R follow the character, so L appears on the viewer’s right.
2. Drag either cheek point outward to widen and project the cheek, or inward to flatten it. Drag a jaw point outward for a broader jaw or inward for a narrower one. Touching a point selects its side. Use the two sliders for finer adjustments. Zero follows the shared face. Values are normalized offsets from −1 to +1.
3. Press Escape during a point drag to cancel. A completed drag is one undo step. **Reset Left** or **Reset Right** clears just that side. Returning to **Linked** keeps both offsets as you change the underlying shape. Use **Clear both offsets** to return to the symmetric base. This is also undoable.
4. Inspect the face during a blink or smile in **Expression → Performance**. These offsets change the rest mesh for every frame and keep the original rig, teeth and expression tracks. Save the Studio recipe to keep the controls editable. Inserted figures and GLB use the sculpted geometry. The two offsets do not become separate animation channels or shared figure parameters.

The diagram is schematic. Falloff depends on head size, face proportions and the lower lid. The center strip stays fixed. Hair and clothing still fit the shared shape, so inspect close-fitting locks at large offsets. Studio uses the draft name to time automatic blinks. With the same name, motion and speed, the preview, reopened draft and exported GLB blink on the same frames. Renaming the draft can shift a blink. Author eyelid keys for exact timing.

### Edit directly on the portrait

Choose **Face → Front → Edit on face**. Studio starts with a front portrait and locks the camera to the selected angle. It temporarily sets aside the standing pose so a head turn cannot swap the handles. The current facial expression remains visible. **Done · Enable orbit** restores the previous view.

- Start on **Linked** to adjust shared cheek fullness or jaw width. Existing side offsets stay in place. Changes to the shared face can invalidate a garment fit as they do on the map.
- Select **Left** or **Right** for side offsets. Drag a dot on either side to select that side. **L** is the character’s left, on the viewer’s right. Drag outward to build up a cheek or widen the jaw. Drag inward to reduce it. Hold **Shift** when starting to reduce sensitivity to one quarter.
- **Escape** restores the starting shape. Returning to the starting point leaves history alone. A completed drag makes one undo step. Use the sliders for fine changes and **Reset** to clear the selected side.

The portrait follows vertices near each landmark on the generated head. The same software camera, evaluated mesh and depth buffer supply the image and handle positions. A point hidden by hair may move to a nearby visible vertex or be unavailable. Try **Hide hair in preview**, the map or the sliders if a point is hidden. Drag distance controls a normalized feature value, so a vertex can travel less than the pointer. Check the silhouette from other angles after leaving the locked view.

## Sculpt the side profile

Choose **Face → Profile → Edit on profile**. The locked camera shows the character facing right. Drag **Nose** or **Chin** right to bring the feature forward, or left to draw it back. Hold **Shift** when starting the drag for quarter sensitivity. **Escape** cancels without spending an undo step. **Done · Enable orbit** restores the previous view.

These two sliders control additional rest depth from −1 to +1. They move the surface along the head’s front-to-back axis. The profile map still controls the underlying nose size, chin shape, lips and height. A depth of zero follows that base shape. **Reset both depths** removes both offsets together. Front edits, expressions and garment fits are retained. Offsets are optional in the Studio recipe and baked into inserted and exported meshes.

**Hide hair in preview** works in both face editing views. It removes hair from the software image and its depth test until you choose **Show hair** or leave editing. The hairstyle, guides and history stay intact. Use a slider if a feature is still hidden. Each profile dot follows one projected mesh vertex. A hollow dot means the depth test could not confirm that point on the visible surface. You can still drag it, even when hair or a fold of the chin covers the point. Front handles continue to prefer visible neighbors.

## Comb selected hair guides

Choose **Hair → Comb** on a guided cut. **Use Layered cut for combing** switches a sculpted style to a guided one in one undoable step. It starts from the Layered design, without converting the sculpted mesh. Comb works on lock layers. Braids, bows and individual tip or bend offsets stay under **Guides**.

1. Pick a layer and, where available, the character’s **Left** or **Right** side. Click tip markers or their numbered buttons to toggle membership. **All** and **None** select within that layer. Use the buttons when tips overlap.
2. Choose **Sweep** and drag from a selected tip or the background to comb the selection together. Dragging an unselected tip targets that guide alone. **Front** works across and up, with the character’s left on screen right. **Profile** works forward and up, with forward on screen right. The map uses the fitted guides in head coordinates, independent of the portrait camera. Dashes show the guides before comb edits.
3. Choose **Length**. Drag up to grow or down to trim. The ±5% buttons change length by five percentage points. The readout is the selected side’s range of guide lengths relative to those guides before combing, from 65% to 145%. A sweep preserves guide segment lengths. Length edits distribute the change over the outer 60% of each guide. Roots stay fixed. The layer Length control, smoothing, eye clearance and individual lock variation also affect the rendered strands.
4. **Mirror edits** adds each new movement to the other side with the sideways direction reflected. It leaves earlier asymmetry in place. Each side stops at its own limits. **Reset** removes the selected comb and length changes, keeping the earlier tip, bend and layer settings. **Reset both** clears the selected indices on both sides. Escape during a drag cancels that stroke. Each completed drag is one undo step.

5. Use the padlock in **Comb** or **Guides** to protect a guide’s tip, bend, sweep and length on both sides. A selection that includes a locked guide cannot be edited as a group. Select an unlocked neighbor to keep working. Unlock every guide in a layer before resetting it. Head fitting and layer controls still affect the result. Locking and unlocking support undo and redo.

Guide locks are saved with the draft, including on inactive cuts. They require recipe version 6. Removing the last lock restores the version required by the other settings. [MCP and scripting](CHARACTER_STUDIO_MCP.md) use `character_studio_groom` with `guides` and `locked`.

Comb edits belong to the cut, layer, guide number and side in the Studio recipe. Reopening starts with mirroring off. A native insertion retains the resulting guides. GLB contains the resulting skinned mesh and baked motion. Keep the recipe for the separate comb changes. Guide editing does not guarantee strand or body clearance.

## Shape a figure

Open **Body → Shape** for a mirrored front diagram. Drag a marker on either side or click a label and adjust the selected setting. Moving away from the center widens the shoulders, chest, waist or hips. Drag the elbow down to lengthen the upper arm or the wrist down to lengthen the forearm. Move either knee vertically. The diagram changes immediately and the adjacent preview rebuilds from the recipe. Press Escape during a marker drag to cancel. A completed drag has one undo step.

Choose **Front → Edit on figure** to work directly on the dressed torso. The camera locks to the front and temporarily sets aside the standing pose. The six dots track the actual body vertices used to measure shoulders, waist and hips, even when the outfit covers them. A seam or loose sleeve can extend beyond a dot. Drag either dot away from the center to widen both sides, or inward to narrow. Start with **Shift** for quarter sensitivity. **Escape** cancels. Use the inspector rows to select a width, **Hide handles** for a clean comparison and **Done · Enable orbit** to return to the diagram and previous camera.

While dragging, Studio deforms the existing dressed preview from the start of the gesture. Release to regenerate the cut, refit the clothes and update the measurements. This may take several seconds. Each completed change is one undo step. The original shape controls also affect torso fullness. Measured depth can change even when the profile settings stay the same.

**Lock** protects the selected parameter on the figure, diagram and in **Sliders**. **Reset** restores the selected unlocked setting. **Reset limbs** skips locked settings. A lock fixes the setting, so a change to overall build or height can still change its measured size. Locks belong to the current editing session and clear when opening a recipe or choosing a preset. The left and right sides share these shape settings. Hand poses, finger angles and expressions are independent.

The slider and the minus and plus buttons use the original recipe values. Each button moves by 0.001. Torso values run from −1 to +1. Arm lengths use a percentage of the original segment. Knee height uses a percentage of ankle-to-hip height. The diagram is schematic. Centimeter readings in both views come from the generated rest pose. A dash means Studio is updating or has no measurement.

- Widths marked **≈** are estimated horizontal spans of the base figure mesh. Studio measures the outermost vertices in a narrow band around each shaping control, including the blended shoulder seam and excluding the free arms and separate garments. These are widths across the front. They do not measure circumference.
- Arm readings are joint-center distances from shoulder to elbow and elbow to wrist. Knee height is measured from the base mesh sole to the knee joint. Posing and separate footwear do not change those readings.
- A new cut clears saved motion-fit offsets. Undo or cancel restores them. Run **Wardrobe → Fit through motion** again after reshaping. Existing expression poses keep their relative timing as a move changes duration with the figure’s leg length.

## Give a fitted hem room

After changing widths, choose **Body → Shape → Front → Edit on figure → Review hem in motion**. A shirt, blouse or jacket must be fitted. If the cut already has an outerwear fit, Studio asks you to reset that fit in Wardrobe first. Width edits already clear offsets for the old cut.

1. Switch between **Current** and **Adjusted** at the same frame. **Right** and **Left** show the wearer’s sides. Drag the frame slider to inspect the thigh lift and the neighboring frames.
2. Use **−** and **+** to change the maximum horizontal movement in millimeters. Studio pulls the inside of the turned hem toward its outer rim by up to 6 mm, limited to a quarter of each local return. The hem height, outer edge, fabric, coverage and skin weights stay fixed. **Reset** previews the original fold.
3. The counts cover the entire top at the selected frame, including the collar. Each crossed fabric or trim triangle counts once. **Exposed ≈** estimates how many crossed triangles could be seen from eight directions. The counts can include an inner edge meeting trousers. They do not measure penetration depth or the number of visible holes.
4. **Cancel** drops the trial without editing the recipe. **Apply hem** commits just the inner fold, separately from the body edit. Undo restores the previous fold. The cut applies to the standing figure and all clips. Check other motions in Wardrobe. Changing the outerwear type resets the adjustment.

## Shape a side profile

1. In **Body → Shape**, choose **Profile**. Studio turns to the side and frames the torso. The diagram faces right. Drag either end of the chest, waist or hip line away from the middle for more depth, or inward for less. Both ends adjust one front-to-back span. Click its label to select it without dragging.
2. Fine-tune with the slider or the ± buttons. Each parameter runs from −1 to +1 with a maximum central scale change of 18% in either direction. **Reset** removes the selected offset. **Lock** applies on both the diagram and **Sliders**. Press Escape during a marker drag to cancel. Returning to the starting value keeps the redo history.
3. Use **Neutral** to inspect the rest proportions and the motion button to check the current clip. Scrub to a frame with the arm lifted or the hip bent. These preview choices leave the saved standing pose and keyframes intact. Return to **Front** for width and limb controls.
4. Profile measurements are approximate spans in centimeters from the rearmost to the foremost torso vertices within each rest band. They exclude separate garments. The character’s width, height and joint locations stay fixed during a depth edit. The existing Front settings still affect overall proportions, including the baseline depth.

The same smooth displacement shapes the rest mesh and its fitted layers, including trim. It fades toward the limbs and neck. The original cut, material slots, skin coverage and binding are retained. A depth edit clears earlier motion-fit corrections. Undo and cancelled drags restore them. Run the wardrobe clearance inspector again after changing proportions. Body contact and clothing intersections can remain, especially at bent joints or contrasting settings. This is a fitted rest-shape change without a dynamic cloth solve. Save the Studio recipe to keep these controls editable. Scene insertion and GLB carry the resulting skinned geometry.

## Review a dressed profile

1. In **Wardrobe**, choose a shirt, blouse or jacket. Set the local movement limit and click **Review dressed fit**. This runs only on request. Reset an existing outerwear fit first if you want to make a new one.
2. **Before** and **After** keep the pose, zoom and camera together. **Peak** finds the largest source crossing count. **Most exposed** looks for skin breaking through the fabric or trim. Drag the graph to a measured frame. Orange marks an increase in exposed contacts, crossed panel triangles or crossed trim triangles. Click the warning to visit each one.
3. **Check all frames** tests the same proposed offsets at every playable frame. The quick check uses the pose keys, midpoint and eighths of the clip, with a fallback to 13 evenly spaced frames for dense keys. Gaps on a sampled plot are unmeasured. Stopping or leaving the review discards the trial.
4. Inspect **After** before choosing **Apply**. This records one undoable fit on the current clip. **Reset clip fit** removes it. A new cut, new body proportions, another motion, speed, movement style, or joint or finger key edits invalidate the correction. Save the recipe to keep editing it. Scene and GLB playback use one garment morph on that clip. The neutral mesh, standing pose and other clips keep the original cut.

Crossing counts use the body after its existing clothing coverage, with fabric and trim counted separately. Each crossed garment triangle counts once per frame. The exposed subset checks for a swap in the first skin and outerwear surfaces across a crossing from eight fixed viewing directions. This estimates where to look. It can miss small or oblique contacts and ignores hair and other layers in front. Orbit to verify. Near counts outside vertices under 5 mm from that skin, including close seams. These counts differ from Motion’s full-body diagnostics, which include covered regions. The rest-cut tool **Fit through motion** still supports those measurements and alters the cut for every pose.

The correction uses one horizontal offset field throughout the clip. It searches the crossing triangles at the sample poses, constrains changes along neighboring edges, and leaves the height of every point fixed. Panel shifts are limited to the smaller of the requested budget and 14 mm. Trim, its shared boundary and attached skin stay pinned. A trial requires fewer crossings in total without an increase in total exposed or trim crossings over the frames checked. Individual frames can still get worse. Dense arm–hip contact may require editing the pose. This is a local fitting aid without dynamic cloth simulation.

Set `MACPOLY_STUDIO_WEAR_INPUT` to a profile replay folder containing the shaped Mira and Theo Wave recipes to run the focused checks. Include `MACPOLY_STUDIO_CONTROLS=1` for the native software replay, inspector captures, per-frame CSV, native packages and rigged GLBs.

## Move a hand away from the hem

In **Wardrobe → Motion fit**, choose **Review arm clearance**. You can keep an applied clip fit. Opening the review leaves the pose alone.

1. Choose the character’s left or right arm. **Arm lift** turns the upper arm outward as the angle increases. **Wrist bend** changes hand orientation. The two lift shortcuts set the offset to the shown angle. Switching sides previews the same offsets on the other arm. Only the selected side can be applied.
2. Check the wrist close-up and full body. Step one frame at a time or jump between pose and hand keys, including the ends of the motion. **Before** shows your saved pose and **After** previews the offsets. **Reset** zeros both offsets. **Cancel** drops the trial.
3. **Check all frames** measures the two dressed poses at every playable frame. Drag the graph to compare them. **Peak** finds the most original forearm and hand crossings. The orange button visits increases in that subset, fabric, trim or estimated exposure. Changing the angle or side discards the previous check.
4. From **After**, choose **Apply pose** to update the selected motion in one undo step. The reviewed garment correction stays intact. Save the recipe to retain editable keys. Ordinary changes to motion keys outside this review still invalidate a clip fit.

The offsets apply across the selected clip, including existing keys. Studio makes implicit endpoints explicit where needed, with a single start key for a loop. A change that would shift existing keys, exceed eight keys per region or exceed pose limits is refused. For local timing edits, use **Motion → Pose keys**. The opposite arm and finger tracks are preserved. Fingers travel with their wrist.

**Forearm + hand** counts crossed garment triangles touching a skin triangle with at least one vertex weighted at least halfway to the selected forearm, hand or fingers. This subset overlaps the fabric and trim totals. Review includes retained body skin and one outer layer. It does not check gloves as a separate contact surface, self-contact or subframe collisions. A lower count can still leave visible clipping.

For a focused replay, set `MACPOLY_STUDIO_ARM_INPUT` to the previous dressed review’s output containing fitted Mira and Theo Wave recipes. Use `MACPOLY_STUDIO_CONTROLS=1` with `Scripts/check-character-studio.sh` to exercise the software UI, save and reopen, insert and undo, and reimport GLB. The replay records paired captures at frames 35–37 and per-frame CSV files.

## Key the upper body

Open **Motion → Pose keys → Upper body**. Choose a clip, then select the character’s left or right arm, either wrist, the spine or the head. Switch between **Upper body** and **Full body** to check the edit in context. The orange line marks the current whole frame. A small diamond beside a region means it has keys. It fills at a keyed frame. Click a numbered button to inspect that region’s key.

1. On Wave, select **Right wrist**. At frame 12 choose **Add key → Use source here → Apply key**. Repeat at 48 to mark the end of the edit.
2. Add a key at 36. Set Wrist roll to +34° and Wrist bend to +22°. The preview follows the moving arm. **Apply key** records one edit. Finger keys authored in **Hands** continue to play relative to the wrist.
3. Select **Head**. Add a turn of +39° at frame 18 and −39° at 36. Scrub between the two turns or press Play. Regions can share a frame.
4. To retime a pose, select its numbered frame, choose **Edit key**, scrub to a free frame and press **Move key**. A collision in this region blocks the move and shows the saved pose. **Cancel** or Escape discards the whole trial. Undo and Redo include timing and angles together.
5. **Use source here** sets the current region’s offsets to zero at a single frame. **Delete** removes one key. **Compare source** temporarily mutes this region. **Back to keys** restores it. **Clear region** removes all its keys on this clip and is undoable. Finish the preview before saving or adding to the scene.

Each region has up to eight keys per motion. Values are signed offsets in degrees from the moving clip. A new key starts at the displayed interpolated values. The offsets interpolate linearly in frame time. The unkeyed start and one-shot end follow the source. Loops close on their first frame. Changes of speed project the keys to distinct frames. Adding or moving a key adopts the current frame grid.

Arm lift and swing rotate the upper arm in its parent’s coordinates. Elbow bends follow the moving arm plane and stop at straight or 150° of flexion. A deeper source bend is preserved. Wrist bend and roll use the same local axes as Standing. Turn and lean split between spine and chest. Head rotation splits between neck and head. Moving a parent moves its descendants in space without changing their local keys. The rig keeps its constraints and lengths. Arm keys move the wrist target and elbow guide with the edited arm. Spine keys carry both arms’ targets and guides. Wrist rotation also drives the existing forearm twist helper. Pose edits retain garment fittings. Recheck clearance after changing a motion. Keys do not pin hands to props or solve clothing collisions.

**Pose keys**, **Hands → Keys** and **Expression → Performance** share an exact frame cursor. **Clip** keeps its 24-interval playback control. The recipe stores all motions. Scene insertion and GLB include Idle, the selected motion and any static Picture Pose. GLB carries sampled rotations. Keep the recipe for the editable region tracks.

## Key legs and feet

Choose **Motion → Pose keys → Legs & feet**. Select the character’s own left or right leg or foot. Check the close-up from the side, then switch to **Full body** to see the hands, torso and balance together.

1. To make a step in Wave, select **Left leg** and add zero offsets at frames 12 and 48 using **Use source here**. These bracket the change. Add a key at 36 with Step height 18 cm, Forward 18 cm and Outward 6 cm. Negative Forward moves back. Negative Outward moves toward the other leg.
2. Choose **Left foot**. Give it its own zero anchors at 12 and 48. At 36 set Heel up to −21° to lift the toes and Turn out to +14°. Positive pitch raises the heel. The leg and foot have separate keys, even on the same frame.
3. **Compare source** temporarily mutes only the selected region. Clear a region to remove its offsets or delete a single frame. Move a key by editing it and scrubbing. Occupied destinations are protected. **Cancel** discards the trial and returns to its starting frame. Applying a change creates one undo step.

The leg target uses centimeters along the figure’s up, forward and outward axes. The pelvis stays on the source path. The two-bone solver follows the original knee guide. The inspector reports the resolved change in ankle height relative to the source, including the effect of foot rotation. **Step limited** indicates a reduced horizontal offset or a reach limit. Step and foot tracks have the same eight-key limit and timing rules as the upper body.

- On standing gestures and Idle, lift before moving sideways or forward. Horizontal travel blends in over the first 2 cm of clearance. Pitch pivots near the toe or heel while grounded. An intentional turn can swivel the shoe in place. Use zero anchors to mark where a planted interval must stay unchanged.
- On Walk, Run, Dance and Jump, orange marks protect estimated source contacts. Three sole landmarks use the generated rig and measured shoe dimensions on a flat floor. At or below 2 mm of estimated clearance the original leg and foot motion plays intact. Offsets blend in over the next centimeter. A key over an orange interval can still affect nearby airborne frames. Scrub to a gap to see its effect.
- The preview keeps the original motion’s travel, including any original sliding or intersections. This is a flat-floor estimate. There is no terrain tracking, balance correction, shoe collision test or automatic cloth refit. Check the feet and clothing after a large change. GLB stores the sampled motion. Save the recipe for editable keys.

## Bend joints on the hand

1. In **Hands**, choose a side and a gesture. For a static change, choose **Standing pose → Fingers → Edit joints on hand**. To edit one motion instead, open **Keys**, choose a frame, then **Add key** or **Edit key**. Pick a gesture and **Fingers**. Enable **Index only** to confine the key to the selected digit, then choose **Edit joints on hand**. A source cue takes its angles from the clip and has no editable bends.
2. Pick **Back**, **Oblique** or **Side**. The camera follows the palm. Dots show the rig through the skin, including joints behind other fingers. Where dots would overlap, short lines connect separated targets to their pivots. Click a dot to select its digit and joint. **Show just Index dots** hides other targets while you work on Index. This display option leaves the key scope unchanged. The numbered buttons also select the knuckle, middle or tip joint. The thumb starts with opposition. Side angle and movement across the palm stay on the sliders.
3. Drag right to increase the angle or left to reduce it. Hold Shift as the drag starts for quarter speed. The inspector shows the angle and its allowed range. Escape cancels a drag. **Reset joint** returns just this angle to the current gesture. **Reset finger** releases all four overrides on the selected digit.
4. Each completed standing drag takes one undo step. **Done** restores the ordinary view. For a scoped key only the chosen digit has targets. **Back to key** keeps the draft. **Apply key** or **Move key** saves that draft in one undo step. **Cancel** discards it. Save the Studio recipe to keep the editable settings.

This is a rotation editor. It does not solve contact between fingers or stop a finger from going through a prop. Switch views to check the pose. The normal Studio fit invalidation rules still apply.

## Animate hands

Open **Hands → Keys** and select a motion. The two rows show the character’s left and right hands. Click a row to select that hand and frame or click a frame number to inspect a key. The orange line marks the playhead. The scrubber and arrows use exact frames. **Hand** follows the moving fingers. Use **Full body** to check both gestures together.

1. Choose Wave and the left hand. Go to the first frame, click **Add key**, choose **Fist**, then **Apply key**. Add **Open** at frame 24. Scrub to frame 12 to see the hand opening.
2. Switch to the right hand and add **Pointing** at frame 24. At frame 36 start another Pointing key, choose **Fingers**, select Index and enable **Index only**. Increase Middle bend. Other fingers continue on their own paths. Apply to save this edit to the draft.
3. Choose a frame number and **Edit key**. Scrub to a free frame and click **Move key**. An occupied destination shows the saved pose and blocks the move. **Cancel** or Escape discards the trial and returns to the starting frame. Applying a pose and its new time takes one undo step.
4. **Source** creates a hollow diamond that follows the original motion, even over a static gesture. **Compare source clip** temporarily plays the selected hand without its static settings or keys. **Back to my keys** exits without changes. **Use source** replaces that side’s keys on the current motion with source keys at both endpoints. Undo restores the whole track.
5. **Delete** removes the selected key. **Clear left** or **Clear right** removes that side’s keys on this motion and reveals its static pose or the original hand motion. Save the Studio recipe after leaving the preview.

Each motion supports eight keys per hand, one per side at a given frame. A key can tune all five digits together or target one digit. A new key starts with the static gesture or Relaxed. Selecting a preset resets that key's adjustments. Untouched digits keep their motion. The wrist follows the clip and any Motion wrist keys. Gesture keys interpolate joint rotations, with moving source angles sampled at each frame. An unkeyed start or one-shot end uses the static hand if set. Loops return to the first frame. A speed change projects the keys onto distinct frames. Adding or moving a key adopts the current frame grid.

Hand and facial performances share the frame cursor. They are stored separately per motion. Insertion and GLB include the selected motion and Idle. A standing Picture Pose keeps the static hands. The header flags other keyed motions as recipe only. GLB bakes joint rotations and does not carry editable Studio keys or finger constraints. Check contacts visually. Hand keys do not solve for collisions, props or grips.

## Aim the eyes

Choose **Expression → Eyes** on a natural or illustrated face. Start in front view. Drag the target, choose a glance or use the sliders. Horizontal positive points to screen right in front view, toward the character’s left. Vertical positive points up. The sliders use normalized units, with −1 to +1 for gaze and 0 to 1 for squint. The minus and plus buttons change a value by 0.01.

- **Linked** edits both eyes. Choose **Left** or **Right** to work on one side. The white outline marks the selected target. LR means both targets coincide. Linking from a single eye copies its gaze and squint to the other eye in one undo step.
- **Center** resets only the selected gaze. **Reset** clears gaze and squint for the selected eye or both linked eyes. These controls leave the eyelids, brows, jaw, smile and performance keys alone. **Neutral expression** on Base clears the full base expression.
- A drag makes one undo step. The recipe stores the resulting values. It omits the second gaze when both match, so older shared gaze settings remain linked. Editor selection is temporary. Illustrated faces retain the Base squint and shared gaze sliders when gaze is linked.

Without eye keys, both gaze and squint hold across the performance. Scrub **Performance** to judge them with the authored lids. Squint narrows the opening and each blink closes the remaining distance to the original closed pose. Natural faces turn each complete eye using four directional morphs. Studio fits the directional morphs to the rotation arc at the chosen gaze. This also keeps the illustrated iris and pupil together on partial and diagonal turns.

In the scene, unkeyed matching gaze values use a shared Look pad. Different values produce Look L and Look R. The blink and gaze targets are fitted to the squint and gaze selected on insertion. Set new looks in Studio to refit them. Arbitrary blends of the delivered targets in another editor can lose those corrections. GLB delivers morphs and baked playback. Keep the recipe for the pad linkage, authored keys and future adjustments.

## Animate the eyes

Open **Expression → Eye keys**. Choose a motion, stop at a frame and select **Left** or **Right**. The sides are the character's own. A positive horizontal value aims toward the character's left, which appears on the right in front view. Positive vertical aims up. The pad uses this same orientation when the head turns.

- **Add key** records the current interpolated look. Each eye has its own eight slots on each motion. Use the frame buttons to jump to existing keys. Drag the target, adjust the sliders or use ± for 0.01 steps. A drag is one undo step. Between keys the readouts show the sampled look.
- **Copy** samples the selected eye at any frame. **Paste** adds a new key, **Replace** overwrites an existing one. **Link L → R** and **Link R → L** copy that one frame to the other eye. Further edits are independent.
- **Center** zeros this key's gaze. **Use base** restores the selected eye's saved gaze and squint at this frame. **Remove** deletes one key. **Clear L** or **Clear R** returns one eye to its base for this motion. Undo and Redo cover these changes.
- Scrub or play, then switch to **Performance** to check eyelids and mouth at the same frame. Eye keys have separate timings from facial poses. If a motion has no authored facial performance, procedural blinking still follows the generated figure's timing.

The animator linearly interpolates the two gaze coordinates and squint between that eye's keys. An unkeyed first or final frame uses the base eye on a one-shot clip. A loop returns to its first value at the terminal sample. A full blink closes to the original endpoint while gaze continues underneath. Squint affects only the remaining opening. Motion speed changes project saved times onto distinct playable frames.

Inserting a keyed motion replaces the keyed side's static Look links with sampled morphs. Four additional targets per animated eye carry the vertical turn through the horizontal turn. Small signed weights keep the illustrated iris on the eye. Use a glTF reader that supports negative morph weights. Studio and GLB agree at whole frames. Linear interpolation by other players between baked frames can deviate from the eye surface. Only the active motion and Idle are delivered, along with any Picture Pose. Keep the recipe for the editable keys and any additional motions.

## Animate a face

Use **Expression → Base** for the standing expression, then switch to **Performance** and choose a motion. The green graph follows the smile and the gold graph follows eyelid closure. Solid lines are the character’s left side and dashed lines are the right. Drag the graph or scrubber to any whole frame. The arrows step one frame and the numbered buttons jump to an authored pose.

1. In Wave, go to frame 9 and click **Add pose**, then **Use base**. Click **Copy**.
2. Go to frame 21 and click **Paste**. This creates a second pose with the same expression.
3. Go to frame 15, click **Add pose**, then **Grin** and **Blink**. Set one brow higher, lower the other, or reduce one eyelid for a wink. Enable **Fitted teeth** to see the lower teeth follow the jaw.
4. Scrub to frame 12 to inspect the transition or press Play. Software playback advances frame by frame and can run slower than the clip rate.

Each motion stores up to eight poses. **Add pose** starts from the interpolated values. Sliders edit the selected pose directly. **Copy** remembers the displayed expression. On an empty frame **Paste** creates a pose. On an occupied frame **Replace** overwrites that pose with the copy. **Delete** removes only that pose. Each operation and slider gesture is undoable. **Use base** copies the current base values into the selected pose. Deleting the last pose restores ordinary playback.

The animator interpolates left and right values independently. Positive brow settings lift each outer brow. Both sides must rise to lift the shared inner brow. Negative values lower the selected brow. Jaw opening is shared. Teeth and the base expression remain character settings. Eye keys can override the base gaze and squint. Authored poses take priority over automatic blinking throughout their motion. Studio samples automatic blinks into each motion without facial poses, including the companion Idle. In a scene, these motions carry their blink keys. Turning off automatic blinking in the draft leaves authored eyelid poses intact.

An unkeyed start or one-shot end uses the base face. A loop interpolates back to its first frame. Changing speed redistributes poses over the new playback range, reserving distinct frames. Adding a pose establishes the current timing grid. The recipe retains poses for other motions. Adding to the scene or exporting includes the selected motion, Idle and any standing Picture Pose. The latter keeps the base expression. The Studio window flags other keyed motions as recipe only. GLB carries baked morph weights at the clip rate. It cannot restore editable Studio poses or guarantee identical subframe interpolation.

## Check clothing at a keyed pose

1. In **Motion → Pose keys**, pause at the frame to check. Apply or cancel any unfinished pose key. Choose **Check clothing at this frame**. The check includes the current motion, keyed arms, hands, legs, feet and face.
2. Choose a fitted piece. The menu lists crossed triangles on each shirt, blouse, jacket, pair of boots or pair of gloves. The highest count opens first. The base outfit belongs to the body surface. Separate procedural skirts, hair and contacts between garments are outside this check.
3. Select a region to center the ring on the midpoint of its longest source intersection segment. The region uses the dominant skin joints and is approximate. Rotate the figure to see a hidden area. **Full body** returns to the whole figure.
4. Set **Max shift** in millimeters. Optionally choose **Adjust only the selected area**. Choose **Preview adjustment** to try small local shifts on crossed faces. **Source** and **Adjusted** use the same camera and frame. A new selection or shift can require a new trial. **Cancel** discards the trial. Save and scene insertion are disabled until the review closes.
5. Choose **Review motion range** to inspect the same adjustment across the clip. While viewing the adjustment, choose **Apply…**, review the warnings and choose **Apply to garment**. This replaces the selected garment's offsets at full strength in one undo step, including the effect of any prior partial strength. It changes the rest cut across poses and motions. **Undo** restores the previous fit and strength. Save the recipe to keep the revised cut. Shape or cut edits clear incompatible fits.

**Crossed triangles** counts each displayed garment triangle once if it passes through a body triangle, even if no sampled vertex lies inside. Both triangles must cross the other's plane and share a segment longer than 0.00001 mm. Point and edge touches, coplanar overlap, degenerate triangles and attached skin strips are excluded. The full posed body includes skin covered by the garment. A crossing can be hidden or intentional. Fabric and trim are separate. **Intersection mm** adds the lengths of all triangle-pair intersections in mm. It measures line length, not penetration depth.

**Inside samples** counts vertices more than 0.01 mm behind the nearest oriented body surface. **Near** counts vertices on its outward side from zero to under 5 mm. Each vertex counts once, with shared vertices assigned to fabric. Creases can change the closest surface normal. These warnings are separate from triangle crossings.

The search checks the current frame and constrains close vertex gaps at up to 17 evenly spaced frames. The displacement budget is relative to the saved shape. The existing absolute limit (14 mm for a new fit), attached skin, seam and mean movement limits still apply. Studio rebuilds the quantized garment and requires fewer crossed triangles at this frame with no increase in total cut length, crossings in any region, fabric or trim crossings, or inside counts for either surface. Some poses have no qualifying trial. The adjustment does not guarantee fewer crossings at other frames, in other motions, at rest or between frames. Use the Wardrobe checks below for a separate through-motion review of the upper garment. This is a fixed skinned shape with no cloth simulation.

### Review a fit across a motion

Choose **Review motion range** from the clothing inspector. You can inspect the source alone and use **Fit at F…** to choose a new fitting frame. After **Preview adjustment**, the same review compares that fixed adjustment with the saved garment. It never re-fits separately at each frame.

- **Pose keys** checks the fitting frame and distinct keyed joint poses in this clip, including the projected arm, leg, foot, wrist, head and spine keys. Separate hand and facial tracks play at their authored values but do not add sample times.
- **Sample** adds up to nine evenly spaced frames, including the endpoints. Duplicate frames count once.
- **All frames** includes every whole playable frame. A loop's duplicate terminal key is excluded.

Select a scope, then **Check … more**. Nothing starts automatically. **Stop** keeps completed frames and **Resume** checks the missing ones. Coverage is cumulative for this preview. Changing scope keeps previous measurements and warnings. **Edit fit** stops the scan and returns to the original cursor. Changing the shift, target area or garment discards the old comparison. **Cancel** abandons the trial and all its measurements.

The graph leaves gaps for unchecked frames. Drag to a checked frame or step with the arrows. Gray is the source, green the adjustment and orange an increase in the selected measurement. **Peak** jumps to the highest value on the displayed cut. **Worse** jumps to the largest increase and cycles through the others. The metric menu separates the whole garment, fabric, trim, individual regions, summed intersection length and inside samples. **Source** and **Adjusted** keep the inspected frame and camera fixed. **Focus** centers on a region with an increase or a frequent source contact. **Full** restores body framing.

The warning counts are numbers of checked frames. Categories can overlap. An area warning means at least one regional triangle count rose, even if the garment total fell. Length warnings use a 0.01 mm tolerance. Inside samples are vertex tests. Peak and warning navigation cover completed frames only. **Apply…** shows these counts, the checked fraction and any unchecked frames before **Apply to garment** commits the cut. You can inspect the worst total increase or return to review. A partial review can miss regressions, and a complete review leaves other clips, standing poses and subframes unchecked.

## Check fitted clothing in motion

Choose a motion, fit a shirt, blouse or jacket, then choose **Wardrobe → Check clearance**. Studio samples up to 13 distinct frames across the clip, including both ends, plus the custom standing pose if present. **Inspect lowest gap** shows the current fit at its smallest measured fabric gap. The first column shows the current ease. The highlighted column shows an alternative when one improves the fit. **Apply ease** makes one undoable edit. Changes to the draft clear the measurements.

Each sample is a fabric vertex at one pose. Studio checks the signed distance to the nearest point on the posed body, including base clothing and covered areas. Negative values flag possible intersections. The target is 5 mm. Trim is counted separately and skin strips at openings are excluded. Up to five ease settings are tested in both directions because a wide sleeve can meet the torso. A suggestion must preserve or improve the counts and proportions of tight and inside samples, inside trim, and the lowest gap up to the target.

For a local correction, set **Limit per point (mm)** from 2 to 16 and choose **Fit through motion**. Studio estimates shifts at contact points from the same sampled poses. It carries the shifts back into the garment’s rest shape, smooths them along connected edges and checks the bent garment again. The correction keeps ease, garment faces, skin weights and body coverage intact. It limits average displacement to 2.5 mm across fabric and trim.

Studio rebuilds the proposed garment and compares it with the original on every whole frame of the chosen clip. **Before** and **After** show the same frame. Choose **Fabric** or **Trim**, then drag across the graph or step one frame at a time. Orange shows the original inside count and green shows the trial. **Lowest gap** jumps to the worst gap on the selected surface. If fabric or trim intersections increase on some frames, click the corresponding orange warning to visit each affected frame. Review lists inside counts and minimum gaps for fabric and trim separately. Inside counts use a 0.01 mm tolerance. Studio withholds the proposal if a frame with no inside samples on either surface gains one on that surface. The standing pose contributes to fitting when present and is separate from the clip totals.

Choose **Apply fit** to record the adjustment in one undo step. **Fit strength** blends between the original shape and the full correction. Choose **Check current fit** to measure the result at the selected strength on any clip. Changing the cut, face shape or body proportions clears the correction because these can reshape the cuffs or collar. Choosing a different motion retains the fitted shape. Recheck each motion you intend to use. A better Wave can have a deeper contact on Walk.

### Refine a saved fit

1. Open a fitted recipe and select the motion. Choose **Wardrobe → Refine fit**. **Before** shows the current fit at its saved strength. **After** previews new garment geometry. The existing point limit still applies from the original cut, including any previous adjustment.
2. Choose **Fabric** or **Trim**. Select a sleeve, torso or hip/hem to jump to its lowest gap across the clip. The regions follow the strongest skin joint, so the labels are approximate. The ring centers the camera on the selected contact. Toggle **Before** and **After** to keep the frame and camera fixed. The region cards show clip minima, which can move to a different frame. **Show all** returns to garment framing.
3. Review the separate fabric and trim totals, the held-out frame counts, the rest result and the saved standing pose when present. The check covers vertices against the full skin, including covered areas. A negative gap is a warning. At creases the closest triangle can change abruptly. The check cannot guarantee intersection-free triangles or motion between frames.
4. **Replace fit** writes one new set of offsets at full strength. **Undo** restores the old offsets and strength. **Cancel** discards the trial. Save, export and scene insertion stay unavailable during comparison. A failed trial has no apply action.

The refinement uses the standard samples, the deepest saved fabric and trim frames, the rest surface and any saved standing pose. Repeated samples count once. The remaining clip frames contribute to validation only. The solver searches in garment coordinates, evaluates the resulting motion on posed skin and projects the shifts back within the seam constraints. It pins endangered trim and standing contacts to their saved positions. Studio then measures the quantized garment again. It rejects increases in total or held-out inside counts on either surface, loss of a previously clean frame, deeper contacts beyond tolerance, or regressions in rest or standing inside counts. Some individual frames can still get worse.

Both checks cover the fitted upper garment against the body. A reduction in total contacts can leave individual intersections. The check does not test subframes, contacts between vertices, other garments or self-contact. The result is a skinned garment with a revised rest shape. It does not simulate moving cloth.

## Document and interchange contract

- `PolyEvaluation.StudioCharacter` owns a versioned JSON recipe. It includes a name, proportions, face settings, expression values, appearance, garment and hair settings, a motion and speed. Colors are linear RGB. Finger angles, pose offsets and motion-specific upper body, hand and expression tracks are optional in version 1. Older files inherit their gestures and original joint settings. The file stores the chosen ease and any accepted motion fit. Optional vertex offsets are signed little-endian 16-bit triples in hundredths of a millimeter, bound to the original cut by a digest of topology, rest positions and material slots. Rebuilding rejects a mismatched cut. Optional guide bends and side offsets are per hairstyle. Older recipes have no motion correction or side offsets. Clearance reports are temporary. Settings are checked before building and after decoding. The file has a 256 KiB limit. The encoder sorts object keys. Version 1 contains no paths, linked assets, executable content or scene identifiers.
- `make(in:at:animated:)` builds against a specific document revision. The returned command checks its document and revision, commits one change and selects the body. An existing scene's clip selection is retained. A new scene starts on the chosen motion. Names are disambiguated by the workspace at insertion time.
- The figure stands on the floor facing +Z, with +Y up and meters as units. Left and right refer to the character. Mesh weights refer to the ordered joints of the shared skeleton. Hair and skirts can add joints. Facial shape keys use the existing MacPoly expression names. The standard body and its garments are generated procedurally from native MacPoly code.
- `StudioDelivery.export(_:bodyID:)` collects the selected rig and its bound pieces. Studio exports Idle, the selected motion if different, and Picture Pose when set. It reopens the bytes with MacPoly's GLB importer before offering to save. Review includes joint hierarchy, bind transforms, normalized weights, per-point bone influences and morph offsets, morph names and defaults, visible material colors and PBR factors. The audit checks playback ranges, joint transforms and morph weights at each baked frame. UV and material seams can increase the exported vertex count. Multiple points at one position can match the same source point with the same weights and offsets.
- MacPoly stores the last playable frame of a one-shot Studio clip as `macpolyInclusiveLastFrame` in the glTF animation extras. A reader that ignores this hint still gets the standard timestamped samples. A loop's terminal key marks the start of its next cycle.
- GLB bakes movement. Editable controls, the Studio recipe, native lighting, custom illustrated shading and skin scattering remain native. Review the reported losses before saving. Prefer `.macpoly` for continued scene editing.
- [MCP and scripts](CHARACTER_STUDIO_MCP.md) can create, edit, preview and export independent recipes. Open a saved recipe in Studio to continue there. Scene tools work on inserted characters. Neither path changes an unsaved draft in the Studio window.

## Focused checks

Build the tracked `MacPoly` scheme in Debug. Set `MACPOLY_DERIVED_DATA` to its DerivedData directory, optionally set `MACPOLY_REPORTS_DIR`, and run `Scripts/check-character-studio.sh`. This compiles a small XCTest bundle against the built modules and runs the Studio checks, two GLB timing checks, two skinning checks and the MCP inventory assertion. Each run writes a fresh disposable fixture with the recipe, scene package and exported GLB under the report directory. Scene resource IDs are fresh on each run. Tests compare settings, geometry and relationships instead of requiring byte-identical exported scenes.

Set `MACPOLY_STUDIO_CONTROLS=1` when running the focused script to also check the native workspace. The Debug app uses the software renderer, a private defaults and recovery directory, an offscreen window and in-process accessibility actions. It exercises individual fingers, both wrists, torso and foot controls, ease and local motion fitting, frame scrubbing, profile edits, independent guide handles, paused and cancelled drags, recipe undo and redo, save, reopening over a changed draft, insertion, scene undo and redo, and GLB export with reimport. The input and output file URLs replace the file panels in this check. It writes full-window and inspector-only PNGs, before and after Wave recipes, per-frame fabric and trim measurements in `Motion-clearance.csv`, the final recipe, a GLB and a reimport report under `controls` in the run directory.

Add `MACPOLY_STUDIO_HEM=1` to the figure replay to inspect the folded edge after width edits. It compares the same camera at Wave 36, samples frames 35–37, checks preview isolation, cancellation, apply and history, then reopens and exports the corrected cut.

Set `MACPOLY_STUDIO_FIGURE=1` for focused width, endpoint, dressed draft, depth, fit invalidation and contour checks. For an offscreen software replay also set `MACPOLY_STUDIO_CONTROLS=1` and point `MACPOLY_STUDIO_PROFILE_INPUT` at fitted Mira and Theo Wave recipes with the saved motion correction from arm review. The replay checks both sides, projected hit targets, cancel, return to origin, undo/redo, lock, fine drag, reset, camera restoration, reopening, scrubbing, insertion and GLB. It records the measured starting and edited spans in each character’s widths CSV.

Set `MACPOLY_STUDIO_PROFILE=1` for focused body depth, placement, garment, legacy and body-shape checks. For software replay set `MACPOLY_STUDIO_CONTROLS=1` and point `MACPOLY_STUDIO_PROFILE_INPUT` to the previous contour replay’s fitted Mira and Theo Wave recipes. The harness checks both ends of profile handles, reset, lock, cancellation, history, measured dimensions, neutral and motion previews, save/reopen, insertion and GLB. The native package beside each GLB records the exact inserted figure and automatic-blink identity for playback comparisons.

Set `MACPOLY_STUDIO_PORTRAIT=1` for focused face landmark tests. Add `MACPOLY_STUDIO_CONTROLS=1` to replay on the original Mira and Theo presets with software captures, saved recipes, inserted native scenes and reimported GLBs.

Add `MACPOLY_STUDIO_SIDE=1` to the portrait replay for side-view drags, temporary hair hiding, reset, cancellation, history, camera restore, save and reopen, insertion and GLB reimport on both originals.

Set `MACPOLY_STUDIO_CONTOUR=1` for focused face tests. For the offscreen software replay, set `MACPOLY_STUDIO_CONTROLS=1` and point `MACPOLY_STUDIO_CONTOUR_INPUT` at the previous comb replay’s unsculpted Mira and Theo Wave recipes. The replay drags both cheeks and jaws, tests cancellation, history, reset, linking, save and reopen, then inserts, undoes, redoes and exports each figure.

Set `MACPOLY_STUDIO_COMB=1` for focused tests of grouped locks, mirrored edits, old recipes and GLB. For the software replay set `MACPOLY_STUDIO_CONTROLS=1` and `MACPOLY_STUDIO_COMB_INPUT` to the saved eye-keyed Mira and Theo Wave recipe directory. The replay adds asymmetric legacy handles and sends local events directly to the fitted lock map.

Set `MACPOLY_STUDIO_EYE_KEYS=1` for focused eye animation checks. For the offscreen controls add `MACPOLY_STUDIO_CONTROLS=1` and set `MACPOLY_STUDIO_EYE_KEYS_INPUT` to the directory of the previous saved Mira and Theo Wave recipes with independent base eyes. The harness checks pad mapping, gesture history, link, copy, reset, remove, clear, reopen, insertion and GLB.

Set `MACPOLY_STUDIO_PERFORMANCE=1` for focused eye, lid and facial motion tests. For the Debug offscreen control harness, set `MACPOLY_STUDIO_CONTROLS=1` and point `MACPOLY_STUDIO_EYES_INPUT` at the original fitted, keyed Mira and Theo Wave recipes. The app checks both face styles, writes new copies under the snapshot directory and verifies scene history and GLB reimport.

Set `MACPOLY_STUDIO_CLOTH=1` for the triangle, keyed limb, clothing and delivery checks. For software control verification, set `MACPOLY_STUDIO_CONTROLS=1` and point `MACPOLY_STUDIO_CLOTH_INPUT` at the leg run containing the original keyed Mira and Theo Wave recipes. The check verifies source pixels, preview, cancellation, one-step undo, redo, save, reopen, scene history and GLB delivery. It also stops and resumes a motion scan, checks redraw and edit invalidation, expands pose keys through samples to all frames, visits peak and regression frames, and inspects the apply warning. The output includes separate copies of both recipes, per-frame comparison CSVs, and full and panel captures.

Set `MACPOLY_STUDIO_LEGS=1` for the lower-body, pose, hand and facial checks. For native verification set `MACPOLY_STUDIO_CONTROLS=1` and point `MACPOLY_STUDIO_LEG_INPUT` to the prior upper-body run containing both Wave recipes. The check saves new copies, exports GLBs and verifies visible close-ups of the source, step, comparison, foot, full body, swing and protected plant for each character.

Set `MACPOLY_STUDIO_POSES=1` for focused upper body, hand and facial animation checks. For the native controls, set `MACPOLY_STUDIO_CONTROLS=1` and point `MACPOLY_STUDIO_POSE_INPUT` at a completed native hands run containing `Mira.mpcharacter` and `Theo.mpcharacter`. The harness edits disposable copies, checks source comparisons, cancellation, retiming, cross-panel scrubbing, save/reopen and scene history, then writes captures and audited rigged GLBs.

Set `MACPOLY_STUDIO_HANDS=1` for focused gesture timing, source restoration, single-digit isolation, static poses, facial playback and GLB checks. For the native run, set `MACPOLY_STUDIO_CONTROLS=1` and set `MACPOLY_STUDIO_HAND_INPUT` to a prior native refinement run’s output directory containing `Mira.mpcharacter` and `Theo.mpcharacter`. The harness keeps the originals intact, drives both hands through the native controls and saves new recipes, software captures, scene exports and GLB audits in its own run directory.

Set `MACPOLY_STUDIO_REFINE=1` for focused shirt, jacket and legacy Wave checks. The tests can recreate both fitted cuts. To exercise the native replacement workflow, set `MACPOLY_STUDIO_REFINE_INPUT` to a directory containing the saved body-shaping results `Mira-refit.mpcharacter` and `Theo-refit.mpcharacter` and set `MACPOLY_STUDIO_CONTROLS=1`. The harness opens those inputs read-only and writes revised recipes, per-frame CSVs, screenshots, scene GLBs and reimport reports to the fresh run directory.

Set `MACPOLY_STUDIO_FINGER_DRAG=1` for focused hand, wrist and joint checks. With `MACPOLY_STUDIO_CONTROLS=1` the private software replay creates both presets, exercises separated targets on curled hands, drags the index in the standing pose and at Wave frame 36, and checks cancellation, limits, history, save/reopen, insertion and GLB delivery. No input recipe is needed.

Set `MACPOLY_STUDIO_BODY=1` for the body and facial performance tests. With `MACPOLY_STUDIO_CONTROLS=1`, the harness sends mouse and Escape events directly to the native silhouette. It checks an illustrated shirt and a natural jacket with independent fingers and timed expressions, including insertion, undo, redo and delivery. To also exercise cancellation and undo with a previously accepted motion fit, set `MACPOLY_STUDIO_BODY_FIT` to an illustrated Mira shirt recipe with a saved correction and no existing Wave keys. The harness reads this input and writes separate disposable recipes and audit reports.

Set `MACPOLY_STUDIO_PERFORMANCE=1` for just the facial performance checks. With `MACPOLY_STUDIO_CONTROLS=1` as well, the app captures the same Wave frame before and after authoring, an intermediate frame and the reopened pose. The test checks both native and reimported morph weights and enamel deformation. The standard control run keeps the earlier wardrobe inspection and Wave fixture.

Use the run directory printed by the successful check. The native runner inspects the encoded panel before writing either PNG. It rejects consecutive identical panels and requires light controls across at least three horizontal bands on a dark background. It redraws and waits between attempts, failing after six. The run's `controls.log` records a `STUDIO PANEL` visibility result for every view. A failed run can have incomplete evidence.

For a coordinated offscreen Metal check, use the Debug app executable with isolated defaults, private temporary and recovery directories, no MCP socket, `MACPOLY_SNAPSHOT_ONLY=character-studio` and a private `MACPOLY_SNAPSHOT_DIR`. Check for `READY character-studio true`, the full-body, face and wave PNGs, and successful process exit.

## Provenance

All figure geometry, clothing, teeth, hair, motion, presets and materials in the fixture come from MacPoly's procedural generators and Studio source. The feature uses no Humanoit, Epic, speech, downloaded model or third-party texture assets. Existing repository notices remain in place.
