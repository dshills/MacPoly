# Body Dynamics in Character Studio

The first implementation uses ordinary skin weights and animation keys. It models the response of a bounded region on each side of the chest. This is an artist control for secondary motion. The parameters are not tissue measurements.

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

## A custom rig

Select an unposed, unlocked, disconnected leaf joint with a parent and skin weights. In the rig pose controls open **Dynamic bone**, set the response and choose **Bake Dynamics to New Clip**. The source clip stays available. Edit the source and bake again to follow changed animation. The solver rejects conflicting channels. Edited keys on the driven joint are protected. For layered clips, return to the original action to change the bake.

## Native contracts

- `StudioCharacter.breastDynamics` is optional. Ordinary recipes retain v1. A setup without a mask uses v2. A painted setup uses v3, even with motion off. Clearing paint returns to v2. Clearing the setup returns to v1. Use `StudioCharacter.read(_:)` and `encoded()`.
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
