# Keep a lantern in frame

**25 minutes · Advanced · Character animation**

Open [Girl with a Lantern](../../../Examples/LanternExplorer.macpoly) and save *Forest run*. Cut from a walk to a run without losing the pool of light.

![A small explorer walks under shafts of light in a forest](../../assets/LanternExplorer.webp)

## In the studio

1. In **Animate**, choose *Explorer Walk*. Turn **Auto Key** off while scouting. Find a foot contact with the left and right arrow keys after clicking the timeline. Note the frame and which foot touches down.
2. Find the same foot contact in *Explorer Run*. The cycles last **18** and **12** frames at 30 fps. Use the pose to match them. Equal frame numbers can give different poses.
3. Select *Explorer* and choose **Pose Bones** under **Skeleton and Skin**. Inspect the wrist and the hand goal with the lantern. Leave Pose Bones before changing the shot.
4. Use **Add → Camera** from a low three-quarter view. At both extremes of the running arm, check that the bottom of the lantern clears the frame. Widen the lens if it clips.
5. Use that camera to render *Explorer Walk* **0–17** and *Explorer Run* **0–11** to different MP4s. Under **Finish the Footage → Edit Video and Audio…**, add both movies and trim to matching contacts.

## Check your work

Scrub across the cut one frame at a time. The planted foot should stay on the same side of the body and the lantern should move in the same direction. Keep the original *Explorer Camera* for comparison.

**If you get stuck.** If a bone refuses to turn, an inverse kinematics goal may be driving it. Select the goal when posing. For this camera exercise you can leave the entire rig untouched.

**Try another take.** Make the change in speed happen behind a tree. Use the trunk to hide a mismatch in the arm pose.

[Academy](README.md) · [Watch the walk](../motion/LanternExplorer.mp4) · [Pose bones](../../CHARACTER_POSING.md#pose-bones) · [Sequencer](../../PARITY_SEQUENCER.md)
