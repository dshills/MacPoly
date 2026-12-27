# Body Dynamics in Character Studio

Studio uses ordinary skin weights and animation keys for secondary motion in the chest, glutes, upper thighs, abdomen, waist and upper arms. The controls describe an artistic response.

## Add Natural v1

Start with a medium or high detail adult wearing a fitted shirt. Choose **Body → Dynamics → Add Natural v1**, then preview Jump. Look at the landing and recovery, or choose Idle to review breathing. Use Undo to compare with the original draft and Redo to restore the edit. To adjust one area, expand its controls and change the response or garment support.

Natural v1 fills missing chest, lower and upper groups in one edit. It keeps existing groups exactly as authored, including disabled motion, zero values, asymmetric settings and painted masks. Once all groups exist the button becomes unavailable. To turn an existing group back on, use its own switch. A low-poly character needs a higher detail level first.

Save the recipe to keep the explicit settings. The shortcut itself is never stored. Adding movement can require a new motion fit. Review clothing at the most extreme pose, and rerun motion fitting if needed. A neutral chest does not change the static cut. A rest-shape change still requires refitting.

For MCP, call `character_studio_recipe` with the following input. Replace `preset` with `recipe` and the complete current draft to edit an existing character.

```json
{"preset":"Theo","changes":{"dynamicsPreset":"natural-v1"}}
```

The same edit from a Python script with the `tools.run` permission looks like this.

```python
import macpoly

with macpoly.script("Natural movement", needs=["tools.run"]) as scene:
    draft = scene.tools.character_studio_recipe(
        preset="Theo", changes={"dynamicsPreset": "natural-v1"}
    ).result["recipe"]
```

Explicit group edits win in the same request. For example, adding `"lowerBodyDynamics": null` inside `changes` leaves that group absent. The result is an editable draft. Use the usual preview and reviewed insertion steps to place it in the scene.

## Comparing a fitted character

1. In Character Studio, start with a medium or high detail adult, then choose a fitted shirt and a motion.
2. In **Body → Dynamics**, choose **Add Breast Dynamics**. Use **Rest shape** to set projection, spacing, placement and fullness. The default shape preserves the original cut.
3. Switch **Breast motion** off and on to compare the same cut. Increase **Garment support** to reduce travel. A value of 1 holds the rest position. With no fitted top the garment setting is inactive.
4. Adjust response frequency, damping, inertia, gravity, independent travel limits and tilt. Linked settings share parameters. The two sides solve separately, so the near arm can restrain one side. Unlink to edit either side, then choose which side to keep when linking again.
5. Review the garment across the motion. An existing fit can intersect the skin even with motion off. A changed nearest surface around the underarm can also flip the sign of a clearance sample. Review those frames directly.
6. Save the Studio recipe to retain shape and linking choices. Add the character to a scene to keep the rig, skin weights and editable motion. Export a GLB for baked playback. Studio checks the imported hierarchy, bind pose, weights and morphs and samples the animation at whole and half frames.

## Tuning the response

Travel fields are upper limits. In Studio the effective depth also depends on the figure's size, fullness and projection. This keeps a lean from pushing the entire region too far through the torso. A smaller artist limit still wins. The saved recipe retains what you entered. The generated rig stores the effective travel.

The spring stiffens progressively over the last 30% of each allowed axis. A compressed axis can settle while the others keep moving. This law also applies to newly solved custom dynamic bones. Existing scene keys keep their saved values. Rebuilding a Studio recipe or baking again can change motion near a travel limit.

After unlinking, select **Right** to edit its response separately. Use Return or leave the numeric field to commit, or Escape to drop the draft. A slider drag records one change at release. Cancelling restores the starting recipe, including the previous garment fit. Motion edits preserve static garment corrections and can invalidate a clip-specific fit. Shape edits require a new fit.

## Painting motion masks

Choose **Body → Dynamics → Add Breast Dynamics → Paint motion mask** in Character Studio. Pick a fitted shirt and Jump in Motion to see the effect. The map faces you. The character’s left is on your right. Teal retains the original influence. Dark blue anchors the core of a stroke to the original chest skinning. The map shows the fraction retained, so protected seams and the outer attachment still use their original falloff.

- **Pin**, **Soften** and **Restore** select target fractions of 0, 0.5 and 1. Set another target with **Influence**. The inner half of the radius reaches that value. The outer half fades smoothly back to the previous influence. Later strokes blend over earlier ones. Paint cannot extend movement beyond the existing region.
- Turn off **Mirror strokes** for a one-sided edit. The spring link is independent. Drag inside either disk to preview the mask and release to update the dressed figure. Escape drops the draft. One completed stroke is one history entry.
- In **Exact position**, set X (**Outward**) and Y (**Up**) from −1 to 1 relative to the region center. Both sides use positive X toward the arm. Apply a stamp or read the retained percentage at the selected coordinates. The map is zero outside the unit circle. Radius ranges from 0.08 to 2. Pinning at the center with radius 2 holds an entire side.
- **Clear mask** restores the generated M5 weights. The recipe holds up to 256 ordered marks. A long stroke can consume several marks. An edit beyond the limit is rejected in full. Keep the Studio recipe for editable paint. Inserted scenes and GLBs carry the resulting skin weights. GLB motion is baked.

### Equivalent automation

Use MCP `character_studio_recipe` with `changes.breastDynamics.mask`. A nonempty array replaces the list, an omitted key keeps it, and null clears it. Use `side` of `left`, `right` or `both`. Send `maskSamples` with individual left or right points to inspect the retained fractions after the edit. In Python the same call uses `mask_samples`.

```python
import macpoly

with macpoly.script("Inspect masked Jump", needs=["tools.run"]) as scene:
    studio = scene.tools
    stamp = {"side": "left", "x": 0, "y": 0, "radius": 0.9, "value": 0}
    points = [{"side": side, "x": 0, "y": 0} for side in ("left", "right")]
    painted = studio.character_studio_recipe(
        preset="Kai", mask_samples=points,
        changes={"motion": "jump", "customization": {"outerwear": "shirt"},
                 "breastDynamics": {"shape": {"projection": 0.6}, "mask": [stamp]}})
    assert [p["influence"] for p in painted["maskSamples"]] == [0, 1]
    mirrored = studio.character_studio_recipe(
        recipe=painted["recipe"], mask_samples=points,
        changes={"breastDynamics": {"mask": [dict(stamp, side="both")]}})
    assert [p["influence"] for p in mirrored["maskSamples"]] == [0, 0]
    cleared = studio.character_studio_recipe(
        recipe=mirrored["recipe"], changes={"breastDynamics": {"mask": None}})
    assert cleared["recipe"]["version"] == 2
```

Native callers use `BreastDynamics.mask` and `try settings.maskInfluence(left:x:y:)`. A retained fraction measures the multiplier on the generated mobile share, independent of the underlying skin weights. It does not predict a distance. Reuse a list on a compatible figure by passing the same stamps in its recipe. Check the resulting movement after changes in build, fit or detail.

### Mask comparison

With the focused testable Debug libraries built, run either command for a new offline replay, surface measurements and two editable recipes. The export option also writes a native scene and verifies a GLB of the one-sided response.

```sh
bash Scripts/render-anatomy-review.sh --mask --export
bash Scripts/render-anatomy-review.sh --mask --high --export
```

The replay measures the largest displacement from motion off on each side of the body or fitted top, including the partially painted rim. It compares four responses at the same frame and uses samples from the same mask evaluator as the native map.

## Lower body motion

Choose **Body → Dynamics → Add Lower Body Dynamics** on a medium or high detail Studio character. Start with **Run** and fitted trousers. Switch **Lower body motion** off to compare the same source pose. Both region pairs work without a chest setup.

1. Choose **Glutes** or **Upper thighs**. Switch **Enable this pair** off to isolate the other pair. The controls follow the pelvis or the corresponding thigh after the pose and IK have been evaluated.
2. Keep left and right linked for shared settings. Unlink, select **Right** and change its response to give the two sides different limits. Each leg still has its own movement when linked.
3. Open **Paint motion mask**. Turn off **Mirror strokes** and pin the left disk at (0, 0) with radius 2. Only the selected pair changes. Positive X goes outward, positive Y goes up. Use **Clear mask** to recover the generated weights.
4. Increase **Fitted bottom support** for trousers or shorts. At 1 both pairs stay at rest relative to their parents. Skirts have a separate swing rig. Studio reduces the movement under skirts and near long shirt and jacket hems to leave room for the fabric.
5. For a seated pose turn on **Seat contact** and enter the surface height in metres above the character’s floor. This is an infinite horizontal support plane. It damps movement near the seat, including on approach and release. It cannot place the feet, reposition the body or repair an existing intersection. Turn it off for unsupported movement.

Keep the Studio recipe to edit the plane and masks. Without an upper setup, any lower setup uses v4, even when disabled. Removing it chooses v3 with chest paint, v2 with unpainted chest settings or v1 without chest settings. The native scene keeps skin weights and ordinary animation keys. The seat restraint is baked into Studio keys. Rebuilding a custom bone separately does not recreate the Studio plane. GLB retains baked playback.

### Lower body automation and replay

Use MCP `character_studio_recipe` with `changes.lowerBodyDynamics` and `maskSamples[].region` of `glutes` or `thighs`. Native callers pass the member to `try recipe.applyingLowerBodyDynamicsPatch(data)`. In scripts use the same region and recipe keys. This example pins the inner half of a thigh brush and reads the falloff.

```python
import macpoly

with macpoly.script("Inspect upper thigh response", needs=["tools.run"]) as scene:
    stroke = {"side": "both", "x": 0, "y": 0, "radius": 0.8, "value": 0}
    result = scene.tools.character_studio_recipe(
        preset="Kai",
        changes={"outfit": "fitted", "motion": "run",
                 "lowerBodyDynamics": {"thighs": {"mask": [stroke]}}},
        mask_samples=[{"region": "thighs", "side": "left", "x": 0.5, "y": 0}])
    assert result["recipe"]["version"] == 4
    assert abs(result["maskSamples"][0]["influence"] - 0.15625) < 1e-10
```

Omission preserves a setting. A first partial `right` inherits the updated `left`. Use null for `right` to relink, `seatHeight` to remove the plane, `mask` to clear one region or `lowerBodyDynamics` to remove the setup. An array replaces the entire mask. Each region accepts up to 256 marks within the shared 256 KB recipe limit. A malformed edit leaves the original draft intact.

Run these against the focused Debug products to generate synchronized offline comparisons. The export option also verifies reimported GLB surfaces at whole and half frames.

```sh
bash Scripts/render-anatomy-review.sh --lower --export
bash Scripts/render-anatomy-review.sh --lower --theo --jump --export
bash Scripts/render-anatomy-review.sh --lower --theo --walk --skirt --export
bash Scripts/render-anatomy-review.sh --lower --seat --export
```

Open `replay.html`. Use **Highlight changes** to reveal pixel differences at the original motion amplitude. The readouts compare actual vertex positions. The leg lift, sit and stand are authored in the generated scene. Open `frames/Study.macpoly` for that motion. The companion Studio recipe stores only its settings.

## Upper body motion

1. Open **Character Studio → Body → Dynamics → Add Upper Body Dynamics**. Use a fitted shirt and Idle. Switch **Upper body motion** off and on at the same frame to see just the added response.
2. Choose **Follow Idle pose** to expand the abdomen and waist with the existing chest movement. This follows the evaluated posture on Idle, including a companion Idle. Other clips keep inertia alone. **Hold expansion** maintains a constant target. **Off** removes added expansion. Both leave the source pose and spring response intact. Use **Breath amount** to set the target from 0 to 1.
3. Choose **Abdomen**, **Waist** or **Upper arms**. Adjust a linked pair or unlink to tune the sides independently. Paint on the neutral figure. Positive Y runs up. Positive X runs outward on each side or from shoulder toward elbow on the extended arm. Pinning a region removes its secondary motion while keeping the authored movement.
4. **Arm and torso contact** reduces response near the other surface using approximate capsules. **Fitted top support** acts when a fitted top is present. Check the sleeve and elbow during reaches. These controls can reduce new crossings. They cannot repair an existing fit.

### Upper body automation and replay

Pass the member to `try recipe.applyingUpperBodyDynamicsPatch(data)` or use `changes.upperBodyDynamics` in `character_studio_recipe`. Choose `breathing` from `followPose`, `hold` and `off`. The remaining global keys are `enabled`, `armContact`, `breathAmount` (default 0.55) and `garmentSupport`. Each of `abdomen`, `waist` and `upperArms` accepts the same pair edits as a thigh. Use that exact name for `maskSamples[].region`.

```python
import macpoly

with macpoly.script("Inspect waist response", needs=["tools.run"]) as scene:
    stroke = {"side": "both", "x": 0, "y": 0, "radius": 0.8, "value": 0}
    result = scene.tools.character_studio_recipe(
        preset="Kai",
        changes={"upperBodyDynamics": {"waist": {"mask": [stroke]}}},
        mask_samples=[{"region": "waist", "side": "left", "x": 0.5, "y": 0}])
    assert result["recipe"]["version"] == 5
    assert abs(result["maskSamples"][0]["influence"] - 0.15625) < 1e-10
```

Keep the recipe to edit breathing, contact and masks. Even a disabled upper setup selects v5. Setting `upperBodyDynamics` to null restores the version required by the remaining profiles. Studio bakes these effects into ordinary joint keys for the scene and GLB. Rebuilding an individual dynamic bone outside Studio omits the Studio pose and contact inputs.

```sh
bash Scripts/render-anatomy-review.sh --upper --export
bash Scripts/render-anatomy-review.sh --upper --run --combined --export
bash Scripts/render-anatomy-review.sh --upper --reach --theo --combined --export
bash Scripts/render-anatomy-review.sh --upper --short --sample --run --export
```

Open `replay.html` and select **Highlight changes** for small differences. The combined runs keep lower motion active in every column, including Off. Free disables arm contact. Left arm pinned keeps contact and restricts only that arm. The native project and GLB contain the second case, Follow or Contact. Use the short sleeves to check exposed upper-arm points in GLB. Long sleeves can hide the entire moving patch.

## M9 volume study

This CPU experiment measures how much secondary motion changes the volume enclosed by a moving patch and its fixed edge. It starts from two versions of the same pose, with dynamics disabled and with the original bone response. Only the third, corrected version uses the local cage. The graph compares absolute changes. The readouts keep the sign. These values describe mesh geometry in millilitres, without estimating tissue volume.

Run from the root after building the Debug MacPoly-Focused-ExchangeTests scheme for testing in a private DerivedData directory. Set `MACPOLY_DERIVED_DATA` to that directory. Each command prints a fresh folder containing `replay.html` and `frames/volume.csv`.

```sh
# Morgan on the medium Kai cut
bash Scripts/render-anatomy-review.sh --volume
bash Scripts/render-anatomy-review.sh --volume --seat
bash Scripts/render-anatomy-review.sh --volume --run
# Robin on high Theo for the original blouse study, then medium Theo
bash Scripts/render-anatomy-review.sh --volume --theo --high --blouse
bash Scripts/render-anatomy-review.sh --volume --seat --theo
bash Scripts/render-anatomy-review.sh --volume --run --theo
```

Select **Peak** for the largest absolute change in the bone version. Use **Highlight changes** for the small pixel differences. The seat is an invisible 0.45 m support plane. The M7 study already damps motion when seated. Watch the descent and release to see the larger changes. **Run** uses M8 upper motion alone so the measurement excludes changes in leg volume. Intentional expansion on Idle is outside this experiment.

For quick checks add `--sample` or skip rendering with `--measure-only`. Check complete results by passing the three frame directories for one character, in order, to the checker. Run the geometry checks separately.

```sh
python3 Scripts/Parity/body_dynamics_volume_check.py "$lean/frames" "$seat/frames" "$run/frames"
mkdir -p .build
xcrun swiftc -j 2 -swift-version 6 Scripts/Parity/body-dynamics-{cage,cage-tests}.swift -o .build/volume-tests
.build/volume-tests
```

The experiment accepts no export option. The original native and GLB bone keys cannot reproduce this per-vertex correction. It adds no Studio settings, MCP tools, scripting calls, project features or persistent caches. The established M1–M8 workflows remain available. See the [research contract](../specs/HUMAN_ANATOMY_AND_BODY_DYNAMICS_SPEC.md#m9--volume-preservation) for the production prerequisites.

## M10 clothing interaction

This offline experiment measures pressure between a posed body and a fitted shirt or blouse, including its trim. The extra colored pieces are local patches cut from the fitted mesh. Blue is a loose panel, gold is lining and orange is an overlap. They help test pressure and layer order without changing the original garment.

Use the same Debug products as M9. Run from the repository root.

```sh
bash Scripts/render-anatomy-review.sh --pressure-checks
bash Scripts/render-anatomy-review.sh --pressure
bash Scripts/render-anatomy-review.sh --pressure --theo --blouse
bash Scripts/render-anatomy-review.sh --pressure --loose
bash Scripts/render-anatomy-review.sh --pressure --stack
bash Scripts/render-anatomy-review.sh --pressure --swap
bash Scripts/render-anatomy-review.sh --pressure --theo --blouse --stack
bash Scripts/render-anatomy-review.sh --pressure --run
bash Scripts/render-anatomy-review.sh --pressure --run --off
```

Open the printed replay pages. The first 23 frames of the lift and stop use support 0%, 50% and 100% in separate folders. Run uses the 18 frames of the original M8 upper movement. **One-way** includes M9. **Two-way** adds pressure. The graph compares the maximum shifts of skin and primary fabric from the one-way result. Select **Highlight changes** for small differences. Use `contact.csv` for signed gaps, added near crossings, trim, convergence, panel movement and the Run control. In that file, positive gaps indicate clearance.

Use `--off` to leave the one-way response intact and suppress pressure. Use `--measure-only` to skip rendering or `--sample` to inspect selected frames. A sample run cannot establish full-clip clearance. The checker stops an unsupported run before generating review pages. The stacked running cut exceeds the 1 mm limit. Do not use it as a passing example.

The trial has no persistent Studio control, MCP tool or scripting API. Generated fitted tops and experimental conforming panels are the supported inputs. Independent imported garments, wrapped sleeve layers and arbitrary clothing stacks need their own fit, collision and delivery work. Export is disabled. The existing Studio support controls and ordinary saves remain unchanged.

## M11 performance review

Run the focused Debug build with testable PolyEvaluation, PolyExchange and PolyStorage. Choose a single fixture to start, or omit the names for the full sweep.

```sh
bash Scripts/render-anatomy-review.sh --performance --movie Jump
bash Scripts/render-anatomy-review.sh --performance Idle Walk Reach
bash Scripts/render-anatomy-review.sh --performance --movie Combined
bash Scripts/render-anatomy-review.sh --performance Breathing Retimed
```

Each run creates a new review folder under `.build/anatomy`. Open the generated `.mpcharacter` to edit the recipe, `.macpoly` to inspect the inserted figure, or `.glb` to check the delivery. With FFmpeg available, `--movie` also creates `Matched.mp4`. The left column shows Studio and the right column shows the exported scene read back by MacPoly. Each column shows an overall view and a head detail. Playback is one third speed. The PNGs are whole frames. The numerical checks include half frames.

| Fixture | What to watch |
| --- | --- |
| Jump | Theo wears a fitted shirt. Track the gaze, left arm lift and left wink at frame 21. |
| Idle | The same recipe switches motion. Both lids close together without authored face keys on Idle. |
| Walk | The head turns from −19° to +21° while the gaze stays local. |
| Reach | Robin turns and reaches in the M8 fitted shirt. Follow the short haircut and sleeve. |
| Combined | Theo adds hair, Morgan’s M6 left mask and Robin’s lower and upper settings. Twelve helpers share the rig. |
| Breathing | Combined switches to Idle. The edit test turns off pose-driven breathing and restores it. |
| Retimed | Combined uses Studio speed 1.25. Check the projected gesture timing. |

Read `motion.csv` for source frame, lid weights, largest eye look weight, head position in metres and each helper’s displacement from its parent-relative rest point in millimetres. The look weight is a blend-shape coefficient. To check the authored direction the replay reconstructs yaw from both opposing channels. `matches.json` counts unambiguous surface matches, including GLB seam copies. `errors.json` records maximum distances in millimetres and dimensionless weight errors. The edit delta is intentional. Restore must recover the original playback.

Compare the motion before judging the materials. The native skin shader, lighting and hair fibers may differ on delivery. Use a viewer with eight-weight skinning. The GLB contains sampled animation. Keep the recipe and project for edits. M9 volume and M10 clothing pressure remain independent offline studies.

### Shared editable portrait check

Use a build with v7 portrait support and the shared Theo or Robin file. The replay requires exactly the Combined or Reach controls with `portraitMaterials` enabled. A changed motion, outfit or face would invalidate this comparison.

```sh
bash Scripts/render-anatomy-review.sh --performance --styled /path/to/Theo-styled-v7.mpcharacter --movie
bash Scripts/render-anatomy-review.sh --performance --styled /path/to/Robin-styled-v7.mpcharacter
```

The normal Studio preview, recipe insertion, package and delivery paths apply the selected materials directly. The replay also checks a separate unstyled control on the same build. `portrait.json` gives the motion difference between these versions and the maximum distance in metres between each native guide root and its moving mesh anchor. Strand guides remain native. GLB carries the fitted skinned haircut. Confirm the eye textures after import and judge highlights separately from motion.

## A custom rig

Select an unposed, unlocked, disconnected leaf joint with a parent and skin weights. In the rig pose controls open **Dynamic bone**, set the response and choose **Bake Dynamics to New Clip**. The source clip stays available. Edit the source and bake again to follow changed animation. The solver rejects conflicting channels. Edited keys on the driven joint are protected. For layered clips, return to the original action to change the bake.

## Native contracts

- An upper setup selects v5. Otherwise a lower setup selects v4. Without either, `StudioCharacter.breastDynamics` determines the version. Ordinary recipes retain v1. A setup without a mask uses v2. A painted setup uses v3, even with motion off. Clearing paint returns to v2. Clearing the setup returns to v1. Use `StudioCharacter.read(_:)` and `encoded()`.
- `try recipe.applyingBreastDynamicsPatch(data)` returns a validated value. For example, `{"shape":{"projection":0.6},"left":{"frequency":3},"right":{"support":0.4}}` inherits the updated left settings on the first right edit. `{"right":null}` links the sides and a patch of `null` clears the entire profile. Unknown names and out-of-range values fail before publication.
- `try DynamicMotion.bakeCommand(in: scene, rigID: rigID, clipID: clipID, joint: id, settings: DynamicBone())` returns one revision-guarded document edit. The rig carries `bodyDynamics` only when configured. The package then requires `body-dynamics.v1`. Native bindings store the driven joint, response and collider references. The sample cache stays transient.
- Reuse the same service for scripted and MCP workflows. Automation bindings are maintained separately. The native implementation alone does not establish client parity.

## Reproducing the review

Build the MacPoly-Focused scheme for testing in Debug and set `MACPOLY_DERIVED_DATA` to the private build directory (default `.build/DD`). Run from the repository root.

```sh
bash Scripts/render-anatomy-review.sh --contacts --export
bash Scripts/render-anatomy-review.sh --walk --front --contacts
bash Scripts/render-anatomy-review.sh --run --profile --contacts
```

Each invocation writes to a fresh directory. Open `replay.html` for synchronized views, slow playback and a frame slider. The readout is the right helper's local vertical offset in millimeters. The normal-speed clips use the Studio software renderer at 30 fps. The contact report uses unmasked skin, includes trim and compares each matching vertex and frame against motion off with a threshold of −0.01 mm. The export check compares posed world positions at every whole and half frame for visible points influenced by either helper. Hidden skin is omitted from the GLB by design.

## Matched pose study

Use the same pose script with each build's own Debug modules. The script writes a fresh output directory on each run. The first invocation captures Morgan in profile, the second captures Robin in three-quarter view. Run the session check with the private Debug app built. Use a Release build of the libraries for timing.

```sh
bash Scripts/render-anatomy-review.sh --poses --profile --render --contacts --export
bash Scripts/render-anatomy-review.sh --poses --theo --high --blouse --render --contacts --export
bash Scripts/render-anatomy-review.sh --session
bash Scripts/render-anatomy-review.sh --timing
```

Set `before` and `after` to the two matching run directories printed by the script. If the earlier revision predates the review tools, compile the current driver against its private modules using `MACPOLY_DERIVED_DATA`. Record which source revision produced the modules.

```sh
python3 Scripts/Parity/body_dynamics_metrics.py "$before/frames" "$after/frames"
python3 Scripts/Parity/body_dynamics_comparison.py "$before/frames" "$after/frames" "$after/review.html"
```

The signed mesh difference sums oriented triangle volumes on the same moving patch in two poses with a shared rim. A positive value indicates expansion relative to the motion-off surface. This comparison measures a change in mesh shape. It cannot measure tissue volume. Inspect the matching silhouette and the unmasked contact scan as well.

Open `Study.macpoly` for the scripted stop, arm lift, turn, lean and seated recline. The motion uses authored joint rotations on a copy of the solved initial stance with stationary IK goals removed. The camera tracks the chest. The Studio recipe saves the character and response with Idle selected. The custom action travels with the project and its GLB. The separate session check calls the real app's history and binding methods in a disposable process. It does not exercise desktop event routing.

## Review limits

The rig uses a single helper per side, capped travel and approximate arm capsules. A soft constraint reduces travel when the arm comes within two travel envelopes of the anchor. The hard constraint still applies if the center is inside a capsule. This is one-way contact. Imported garments, two-way cloth pressure, painting outside the generated regions and post-skin volume correction need separate evaluation. Existing paint tools can change ordinary weights on a rig. Studio stores regional paint in the recipe. Keep the recipe for rebuilding a figure.

See the [specification](../specs/HUMAN_ANATOMY_AND_BODY_DYNAMICS_SPEC.md) and [verification plan](../specs/HUMAN_ANATOMY_AND_BODY_DYNAMICS_PLAN.md) for acceptance criteria beyond this local review.
