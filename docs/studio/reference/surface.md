# Choose a finish and paint it

A material controls how the surface responds to light. Paint adds local variation. Check one change at a time under a light that produces a clear reflection.

## Read a reflection

![Vase in the center and the material swatches in the right panel](../shots/materials.webp)

Open *Marble Vase* in **Library → Examples**. Choose **UV & Materials → Materials** and select the vase. Keep the camera fixed. Increase roughness and watch the window reflection spread out. Try a metal preset, then undo. Use a transmitting material and Realistic quality for clear glass.

**Real Size** controls the physical width of a repeating picture. Use it for bricks or wood grain across several objects. **Soft edges** rounds the highlight while keeping the original outline. Use a bevel when the silhouette must change.

## Find the seam

![UV map beside the vase with the selected surface highlighted](../shots/unwrap.webp)

Choose **Unwrap**. The map on the left shows the model flattened into pieces. Select **Pieces** with **4**. Click an island and find it on the model. Mark a seam on the hidden side of a cylinder before unwrapping. Pack the pieces with space for the paint to bleed beyond an edge.

## Paint without losing the original

![Paint workspace with brush controls to the right of the model](../shots/paint.webp)

Switch to **Paint** and turn on **Brush is on**. Your first stroke creates a layer. Try a roughness stroke where a hand might grip the vase, then toggle the layer to compare. Use **Make Its Own** before painting a shared material. If mirrored surfaces still repeat a stroke, look for overlapping UV pieces.

[Illustrated reference](README.md) · [Edit UVs](../../UV_EDITING.md) · [Layers](../../LAYER_EDITING.md) · [Texture painting](../../TEXTURE_PAINTING.md) · [Material nodes](../../MATERIAL_NODES.md) · [Wear](../../WEAR_AND_DIRT.md)
