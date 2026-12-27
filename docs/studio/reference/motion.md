# Control the timing

A key stores a value at one instant. The clip defines the time range and playback rate. The curve between two keys determines how the motion feels.

## Read the timeline

![Key rows below the canvas with selected keys highlighted in blue](../shots/keys.webp)

Open **Animate** and choose the clip at the lower left. In **Keys**, rows identify the moving object and property. Diamonds mark frames with stored values. Scrub the ruler to inspect the motion between them. The frame field lets you return to the same instant precisely.

Select a prop, key its current transform with **K**, advance twelve frames, move it and key again. At 24 fps the move takes half a second. Select both keys. Drag the right edge of the selection to stretch the move to 24 frames. It now takes a full second and keeps the shape of the curve.

## Shape a transition

In **Curves**, look at the slope between two values. A steep section changes quickly. A flat section holds still. Choose linear for steady travel or an ease for a gradual start. A step holds the first value until the next key. Moving keys onto unselected keys replaces them, so check the destination first.

Rotation takes the short turn between poses. For a full spin, key intermediate quarter turns. For a clean loop, place the matching final pose one frame beyond the last frame you export.

## Transfer a performance

![Source and receiving figures side by side in Bring a Move](../shots/move-transfer.webp)

Select the receiving character and choose **Bring a Move from Elsewhere…**. Compare the two skeletons, review missing matches and play the result. For video, choose **Video…** and start with a short shot showing the whole performer. Inspect ankle drift before polishing hand poses.

[Illustrated reference](README.md) · [Animation curves](../../ANIMATION_EDITING.md) · [Video motion](../../MOVES_FROM_VIDEO.md) · [Shape keys](../../SHAPE_KEYS.md) · [Lantern lesson](../academy/lantern.md)
