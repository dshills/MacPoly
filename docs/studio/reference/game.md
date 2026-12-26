# Prepare an asset for a game

Define a small deliverable first. For example, a chest needs an origin that sits on the floor, a lid that hinges, a collision shape and a material that looks right in the receiving engine.

## Build a consistent set

Choose **Add → Game Set…**. Describe a pirate island, pick a look and choose **Build Set**. Leave **Stand them on an island** on for a presentation picture. Hide the staging collection while working on the parts.

Save a reusable prop with **Add to Library** and save the project. Append gives you an independent copy. Link lets you review changes from the original later. For online models, check the provider, dimensions and source information before downloading. Keep a local project for offline use.

## Prepare the mesh

Check the origin, dimensions and orientation in the inspector. Turn on **Show both sides** for leaves that must be seen from behind. Use **Shared Textures** to combine surface finishes for export. Look at the result on a duplicate before removing any original materials.

Check collision separately from the visible surface. A crate can use a box, a wheel a cylinder. Keep a lighter version for objects seen only in the distance.

## Test the handoff

![Export dialog showing a review step before saving a GLB](../shots/export.webp)

Choose **Export → Game Engine or Web** for GLB. Read the change list before accepting. For an Apple preview, choose USDZ. Keep the native project for modifiers, constraints and editable materials. Open the exported file in a new scene and in the target engine. Check the scale beside a known object, play each intended clip and inspect both sides of thin geometry.

[Illustrated reference](README.md) · [Game sets](../../GAME_SETS.md) · [Online packs](../../GAME_PROVIDERS.md) · [Asset library](../../ASSET_LIBRARY.md) · [Texture sets](../../TEXTURE_SETS.md) · [Import files](../../OPEN_MORE_FILES.md)
