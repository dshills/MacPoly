# Read a planetary gear train

**25 minutes · Advanced · Mechanical animation**

From the repository, open [Clockwork.macpoly](../../milestones/Clockwork.macpoly) with **File → Open…** and save a working copy. Keep the [Blender reference](../../milestones/Clockwork.blend) nearby for comparison.

![Three silver planet gears between a copper sun and a gold ring](../../assets/Clockwork.webp)

## In the studio

1. Choose **Animate → Orbit**. Locate *Ring · 60*, *Sun · 24*, *Carrier* and *Planet 0 · 18* in the Scene list. Frame the full assembly and pause at **0**.
2. Scrub to frame **72**. Follow the center of Planet 0 relative to the case. It has travelled a quarter of the way around. Track a single tooth and you will also see the planet spinning.
3. Inspect the rotation keys on Carrier, then on Planet 0. The planet is a child of the carrier. Its local rotation combines with the carrier’s rotation in the rendered view.
4. Render **0–143** at 24 fps. The center gear makes 1¾ turns in six seconds while the carrier makes half a turn. These keyed rotations illustrate the ratio without simulating torque.
5. Choose **File → Save Blender Scene Copy** and use a new filename. In Blender compare the exported and reference transforms at the start and three seconds later. Match elapsed time if the frame numbering differs.

## Check your work

The fixed ring stays put. The carrier’s speed is 24 ÷ (60 + 24), or 2/7 of the sun’s speed. Use the center of one planet as your marker. Identical teeth can fool the eye.

**If you get stuck.** If the whole assembly seems stationary, compare the red cap or carrier rather than adjacent teeth. If the exported file reports losses, keep the native copy and review them before continuing.

**Try another take.** Render a close-up of just one point of contact. Compare it with the wide shot at the same time.

[Academy](README.md) · [Watch six seconds](../../milestones/Clockwork.mp4) · [Interchange checks](../../PARITY_BLEND.md#clockwork-planetary-gears)
