# Build and pose a character

Use a ready figure to learn the controls. Rig your own mesh when you need a particular silhouette. A rig is a skeleton plus the weights that tell the surface which bones to follow.

## Fit the figure

![Hair options at the right of a clothed character with two braids](../shots/hair-drawn-panel.webp)

Choose **Add → Characters That Move**. Press **Space** to pause before editing. Select the character. Open **Hair**, choose a style and adjust length or part. Under **Outfit**, a complete outfit replaces the existing one. A single piece joins it.

Test the look in profile and during a run. Check where sleeves meet wrists and where hair crosses a collar. Change one piece at a time so you can trace any intersection.

## Rig a standing mesh

Face the figure toward positive Z. In **Skeleton and Skin**, choose **Add Human Rig…**. Place the markers inside the joints, first from the front and then from the side. Choose **Add Rig**. Try a slight bend and inspect the elbow before adding a complicated pose. If a sleeve follows the wrong bone, inspect its weights.

## Pose with a goal

Choose **Pose Bones**. A rotation turns a bone around its head. Drag the goal at the end of an inverse kinematics chain to position a hand and let the elbow follow. Use **K** on the selected bones to keep the pose. With Auto Key enabled, a drag writes keys at the current frame.

For dialogue, start with a face that has expressions. **File → Lip Sync…** can make a separate 24 fps clip from a short recording. Add the actual sound separately in the sequence.

[Illustrated reference](README.md) · [Anatomy](../../BODY_ANATOMY.md) · [Posing](../../CHARACTER_POSING.md) · [Outfits](../../OUTFITS.md) · [Hair](../../HAIR.md) · [Lip sync](../../LIP_SYNC.md)
