# Light a glass bottle

**12 minutes · Beginner · Materials**

Open [Perfume Bottle and Rose](../../../Examples/PerfumeBottle.macpoly). Save a copy called *Amber*. Give the liquid color while leaving the stopper clear.

![A clear stopper above amber liquid beside a rose](../../assets/PerfumeBottle.webp)

## In the studio

1. Choose **Animate → Slow Drift** and pause on frame **0**. In **Render**, choose *Hero Camera* and **Realistic**. Save a small image called *Clear.png*.
2. Back in **Model**, type *Perfume* in the Scene search. Select **Perfume** itself. *Bottle Glass*, *Inner Wall* and *Crystal Stopper* are separate objects.
3. Choose **UV & Materials → Materials**. Select the liquid’s *Amber Perfume* slot. Choose a slightly warmer base color and keep the transmission setting. Open **Preview** with **Shot Camera**.
4. Increase **Color depth** from zero to a small positive distance. Compare the thin edges and the center. Double the distance and let the preview settle again.
5. Return to **Render** at the same frame and size. Save *Amber.png*. Look at the stopper and rose first, then the liquid.

## Check your work

The thick part of the liquid should show more color than the rim. Color depth is the distance light travels before taking on the chosen tint. A longer distance weakens the effect for this bottle.

**If you get stuck.** If the whole bottle changes, undo and check the selected material. If glass looks flat, check Realistic quality and allow a few more passes.

**Try another take.** Change only the roughness of *Gold Collar*. Find the setting where the bright stripe becomes a broad reflection.

[Academy](README.md) · [Watch the camera move](../motion/PerfumeBottle.mp4) · [Color depth](../../REAL_MATERIALS.md#color-that-depends-on-depth)
