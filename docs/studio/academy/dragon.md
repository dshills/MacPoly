# Give the flame a second pulse

**20 minutes · Advanced · Effects and timing**

Open [Fire-Breathing Dragon](../../../Examples/EmberDragon.macpoly) and save *Double pulse*. Build a change in reflected light that leaves the outline of the flame intact.

![A winged dragon lights the stones of a tower with fire](../../assets/EmberDragon.webp)

## In the studio

1. Choose **Animate → Dragon Breath**. Step through **0–23**. This shot uses four animated flame shapes and three animated lights. The shape and the glow have separate controls.
2. Select *Fire Core* and inspect **Scale** in **Keys**. Compare frames **6**, **9** and **12**. Write down the scale at 9 so you can verify that it stays the same.
3. Select *Fire Light*. In **Curves**, find its intensity peak at **9** and the smaller peak at **18**. Render frame 18 through *Hero Camera* as your reference.
4. Select only the key at **18**. Use **Move** to raise its value while keeping the frame unchanged. Leave *Flame Glow* and *Far Flame* alone. Compare the stones near the dragon’s head before changing a second light.
5. Render **0–23**. Watch the last frame flow into the first. The matching end key at 24 belongs outside the exported range.

## Check your work

A second pulse should appear near the dragon while the far flame keeps its old rhythm. Return to Fire Core at 9 and check the original scale.

**If you get stuck.** If you see a change only on one frame in the inspector, check that you edited the curve key. If the white center hides all detail, reduce the change and compare the stone, away from the flame.

**Try another take.** Shift only the second peak one frame later. Does the reflected light still feel connected to the burst?

[Academy](README.md) · [Watch Dragon Breath](../motion/EmberDragon.mp4) · [Edit keys](../../ANIMATION_EDITING.md#keys)
