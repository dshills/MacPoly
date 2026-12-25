# Shared Textures

A game draws objects faster when they share one material and one set of images. **Shared Textures**, right below the list of materials in the Materials panel, makes such a set in two ways: from the materials the objects have now, or from detailed models.

Both run in the background, can be cancelled, and are one undo step. The old materials stay in the project until you choose Delete Unused Materials and Images.

## Combine

Select the objects and choose **Combine**. MacPoly packs their UV maps into a new shared one and draws what they show into it. They keep their look. When other objects use the same mesh as a selected one, a button adds them too.

* **Image size** is the width of every shared image. None of them is higher than that.
* **Cut off the empty part** makes the images flatter, such as 2048 × 256, when one long piece takes the whole width and little else is there. Every surface stays as sharp. Turn it off for a tool that only accepts square images.
* **Cut rings and curves open** gives rings, frames and curved pieces extra seams in the new UV map when that leaves much less of the images empty. The mesh and its look stay as they are. A game stores a few more points along the seams.
* **Even Detail** makes every surface equally sharp. **Detail as Before** gives more room to pieces that had larger images.
* **Equal parts share a place** lets copies with the same material use the same part of the image. Turn it off when you bake light with another tool. [Baked Light](BAKED_LIGHT.md) in MacPoly makes a UV map of its own, so it works either way.

The set has a color image with opacity, one image for occlusion, roughness and metal, and a normal and a glow image when an object needs them. Normal maps are turned along with the pieces. Images that repeat across a surface are drawn out, so a floor with many small tiles needs a large image to stay sharp. An object without a usable UV map is unwrapped first, and a message says so. A [material that keeps its real size](REAL_MATERIALS.md) does not follow the UV map, so it has to have **Keep the true size** turned off first.

Combining the same objects again updates the material. It draws from the shared images, so undo first if you want a larger size at full quality.

### Several sets in one step

One material has one clear coat, sheen, transmission, index of refraction, iridescence, subsurface, anisotropy and volume density, and is either see-through or solid. When the selected objects differ in these, MacPoly makes one set for each group, in the same undo step. The panel says how many there will be and why. The size you choose is for the fullest set. The others are as sharp and get smaller images when that is enough.

One object can go into several sets. The glass of a lantern joins the glass of the others and its metal joins the metal, while the lantern stays one object with one mesh. It then has one material slot for each set, which is one draw call each in a game.

Combining all of them again updates the same materials.

## From Detail

Put a detailed model and its light copy in the same place. Name them `Barrel_high` and `Barrel_low`, or select both with the light one last. `Barrel_high_bolts` belongs to `Barrel_low` too. Several pairs can be drawn at once. When a detailed model stands somewhere else, **Put Them Together** moves it onto its light copy, which is an undo step of its own.

Choose what to take from the detailed models: color, roughness, metal, glow, normal, occlusion, curvature and height. What you leave out keeps the look of the light model. Curvature and height are data for other tools. They join the project's images and never change the material.

**New shared UV map** gives every light model its own place. Turn it off when their maps already fit together. **Find distance by itself** looks for detail within a twentieth of each object's size, and up to twice that where nothing lies straight above the surface. Places without any detail nearby are filled in from their surroundings, and a message says how much of the surface that is.

Faces that lie on each other in the UV map of a light model show the same part of the images. That is fine for mirrored halves that share a texture on purpose, and wrong for most other shapes, so a message counts such faces. **Separate and Draw Again** gives every face a place of its own in a new UV map and repeats the bake. Agents call `detail_bake` again with `pack` set to true. Its answer names the objects under `overlappingObjects`, and scripts find them under `overlapping`.

Give the light model a material for each kind of surface, such as one for the metal of a lantern and a see-through one for its glass, and the bake makes a set of images for each. The glass set takes its clear coat, transmission and the like from the material of the light model. An object with a single material is as see-through as its detailed model. **Update** makes all sets of a bake again together.

A bake remembers its models. When the light model gets another shape or UV map, or a detailed model changes or moves away from it, the panel says **Out of date**. **Update** draws everything again with the same models and settings. **Keep** leaves the images as they are and stops comparing. Moving both models together changes nothing, and neither does deleting the detailed one. A changed color of the detailed model is not noticed. Bakes from earlier versions are never marked, and **Combine** needs no mark, because it only rearranges images the objects already had.

Agents see `textures` under `outOfDate` in `game_asset_check`, which then answers `ready: false`, and renew the bake by calling `detail_bake` with nothing but `again` and the name of the light model.

## What cannot be combined

The panel lists every object that cannot join a set, with the reason, and **Leave Out** takes them out of the selection. Tools and scripts get the same list as an error before anything is drawn. These do not fit:

* Materials with an HDR image.
* Hair, objects with geometry nodes, and curves or text that are not a mesh yet.
* Some of the objects that use one mesh. Choose all of them, or make the mesh unique. Copies with different materials are fine: each look gets a mesh of its own.

Surface patterns such as wood grain, brick or lava are drawn into the images with their color, roughness, bumps and glow. Fine patterns on large objects need a large image. A pattern keeps its size when you resize an object, but an image stretches with it, so resize first. Copies of one mesh in different sizes show different parts of a pattern and get meshes of their own.

Animated materials are drawn with the values they have at rest.

## Size

A finished set can still be larger than the asset needs. **Game Asset** in the Object inspector says when an image is [too big for its size on screen](PARITY_GAME_ASSETS.md#texture-size) and brings it down in one step.

## Tools and scripts

* MCP: `texture_set` and `detail_bake`. The older `bake_maps` bakes one map for one pair. It no longer puts curvature or height into the color unless `assignToMaterial` is true.
* Scripts and `build_steps`: `textures.combine` with `ids`, and `textures.bake` with `pairs` such as `{"low": id, "high": [id]}`. Both accept `name` and `settings`.

## Painted point colors

A set leaves colors painted on points and faces on their objects, and they go on tinting the shared material. From Detail draws the painted colors of the detailed model into the image. If the low-poly object has painted colors too, they turn white, so that no color counts twice.

## Plain colors in a game file

Plain colors need no shared texture in the project. [Join them on export](PARITY_GAME_ASSETS.md#join-plain-colors-into-one-material) instead, and the project keeps its separate materials.
