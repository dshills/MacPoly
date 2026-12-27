# Build and pose a character

## Give Theo a wink

![Theo with his left eye closed in a styled portrait](../../assets/Theo-wink.png)

Open **File → Character Studio…** and choose **Theo**. Turn on **Surface → Portrait materials**. In **Expression → Performance**, choose **Wave**. At frame 9, click **Add pose**, **Use base**, then **Copy**. Paste at frame 21. At frame 15, add a pose, click **Blink** and set **Eyelid R** to zero. Scrub back. The eye on your right opens again.

Save the `.mpcharacter` draft. Choose **Add to Scene** to make an independent figure and save the scene separately.

## Fit the figure

![Hair options at the right of a clothed character with two braids](../shots/hair-drawn-panel.webp)

Choose **Add → Characters That Move**. Press **Space** to pause before editing. Select the character. Open **Hair**, choose a style and adjust length or part. Under **Outfit**, a complete outfit replaces the existing one. A single piece joins it.

Check the sleeves and collar during a run. Change one piece at a time.

## Rig a standing mesh

Face the figure toward positive Z. In **Skeleton and Skin**, choose **Add Human Rig…**. Place the markers inside the joints, first from the front and then from the side. Choose **Add Rig**. Try a slight bend and inspect the elbow before adding a complicated pose. If a sleeve follows the wrong bone, inspect its weights.

## Pose with a goal

Choose **Pose Bones**. A rotation turns a bone around its head. Drag the goal at the end of an inverse kinematics chain to position a hand and let the elbow follow. Use **K** on the selected bones to keep the pose. With Auto Key enabled, a drag writes keys at the current frame.

For dialogue, start with a face that has expressions. **File → Lip Sync…** can make a separate 24 fps clip from a short recording. Add the actual sound separately in the sequence.

[Portrait walkthrough](../portrait.md) · [Character Studio](../../CHARACTER_STUDIO.md) · [Illustrated reference](README.md) · [Anatomy](../../BODY_ANATOMY.md) · [Posing](../../CHARACTER_POSING.md) · [Outfits](../../OUTFITS.md) · [Hair](../../HAIR.md) · [Lip sync](../../LIP_SYNC.md)
