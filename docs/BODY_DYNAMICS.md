# Body Dynamics in Character Studio

The first implementation uses ordinary skin weights and animation keys. It models the response of a bounded region on each side of the chest. This is an artist control for secondary motion. The parameters are not tissue measurements.

## Comparing a fitted character

1. In Character Studio, start with a medium or high detail adult, then choose a fitted shirt and a motion.
2. In **Body → Dynamics**, choose **Add Breast Dynamics**. Use **Rest shape** to set projection, spacing, placement and fullness. The default shape preserves the original cut.
3. Switch **Breast motion** off and on to compare the same cut. Increase **Garment support** to reduce travel. A value of 1 holds the rest position. With no fitted top the garment setting is inactive.
4. Adjust response frequency, damping, inertia, gravity, independent travel limits and tilt. Linked settings share parameters. The two sides solve separately, so the near arm can restrain one side. Unlink to edit either side, then choose which side to keep when linking again.
5. Review the garment across the motion. An existing fit can intersect the skin even with motion off. A changed nearest surface around the underarm can also flip the sign of a clearance sample. Review those frames directly.
6. Save the Studio recipe to retain shape and linking choices. Add the character to a scene to keep the rig, skin weights and editable motion. Export a GLB for baked playback. Studio checks the imported hierarchy, bind pose, weights and morphs and samples the animation at whole and half frames.

## A custom rig

Select an unposed, unlocked, disconnected leaf joint with a parent and skin weights. In the rig pose controls open **Dynamic bone**, set the response and choose **Bake Dynamics to New Clip**. The source clip stays available. Edit the source and bake again to follow changed animation. The solver rejects conflicting channels. Edited keys on the driven joint are protected. For layered clips, return to the original action to change the bake.

## Native contracts

- `StudioCharacter.breastDynamics` is optional. Ordinary recipes retain v1. Adding settings selects v2 even with motion switched off. Clearing settings returns to v1. Use `StudioCharacter.read(_:)` and `encoded()`.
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

## Review limits

The rig uses a single helper per side, capped travel and approximate arm capsules. A soft constraint reduces travel when the arm comes within two travel envelopes of the anchor. The hard constraint still applies if the center is inside a capsule. This is one-way contact. Imported garments, two-way cloth pressure, arbitrary anatomy masks and post-skin volume correction need separate evaluation. Existing paint tools can change ordinary weights on a rig. Studio does not store a hand-painted region mask. Keep the recipe for rebuilding a figure.

See the [specification](../specs/HUMAN_ANATOMY_AND_BODY_DYNAMICS_SPEC.md) and [verification plan](../specs/HUMAN_ANATOMY_AND_BODY_DYNAMICS_PLAN.md) for acceptance criteria beyond this local review.
