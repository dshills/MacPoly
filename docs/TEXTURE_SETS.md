# Shared Textures

A game draws objects faster when they share one material and one set of images. **Shared Textures**, right below the list of materials in the Materials panel, makes such a set in two ways: from the materials the objects have now, or from detailed models.

Both run in the background, can be cancelled, and are one undo step. The old materials stay in the project until you choose Delete Unused Materials and Images.

## Combine

Select the objects and choose **Combine**. MacPoly packs their UV maps into a new shared one and draws what they show into it. They keep their look. When other objects use the same mesh as a selected one, a button adds them too.

* **Image size** is the width and height of every shared image.
* **Even Detail** makes every surface equally sharp. **Detail as Before** gives more room to pieces that had larger images.
* **Equal parts share a place** lets copies with the same material use the same part of the image. Turn it off for baked light.

The set has a color image with opacity, one image for occlusion, roughness and metal, and a normal and a glow image when an object needs them. Normal maps are turned along with the pieces. Images that repeat across a surface are drawn out, so a floor with many small tiles needs a large image to stay sharp. An object without a usable UV map is unwrapped first, and a message says so. A [material that keeps its real size](REAL_MATERIALS.md) does not follow the UV map, so it has to have **Keep the true size** turned off first.

Combining the same objects again updates the material. It draws from the shared images, so undo first if you want a larger size at full quality.

## From Detail

Put a detailed model and its light copy in the same place. Name them `Barrel_high` and `Barrel_low`, or select both with the light one last. `Barrel_high_bolts` belongs to `Barrel_low` too. Several pairs can be drawn at once. When a detailed model stands somewhere else, **Put Them Together** moves it onto its light copy, which is an undo step of its own.

Choose what to take from the detailed models: color, roughness, metal, glow, normal, occlusion, curvature and height. What you leave out keeps the look of the light model. Curvature and height are data for other tools. They join the project's images and never change the material.

**New shared UV map** gives every light model its own place. Turn it off when their maps already fit together. **Find distance by itself** looks for detail within a twentieth of each object's size, and up to twice that where nothing lies straight above the surface. Places without any detail nearby are filled in from their surroundings, and a message says how much of the surface that is.

## What cannot be combined

The panel lists every object that does not fit, with the reason, and **Leave Out** takes them out of the selection. The largest group that fits together stays. Tools and scripts get the same list as an error before anything is drawn. These do not fit:

* Materials with a different clear coat, sheen, transmission, index of refraction, iridescence, subsurface, anisotropy or volume density. One material has one value for each.
* See-through materials together with solid ones. Cut-out materials are fine, and different cutoffs are matched.
* Materials with an HDR image.
* Hair, objects with geometry nodes, and curves or text that are not a mesh yet.
* Some of the objects that use one mesh. Choose all of them, or make the mesh unique. Copies with different materials are fine: each look gets a mesh of its own.

Surface patterns such as wood grain, brick or lava are drawn into the images with their color, roughness, bumps and glow. Fine patterns on large objects need a large image. A pattern keeps its size when you resize an object, but an image stretches with it, so resize first. Copies of one mesh in different sizes show different parts of a pattern and get meshes of their own.

Animated materials are drawn with the values they have at rest.

## Tools and scripts

* MCP: `texture_set` and `detail_bake`. The older `bake_maps` bakes one map for one pair. It no longer puts curvature or height into the color unless `assignToMaterial` is true.
* Scripts and `build_steps`: `textures.combine` with `ids`, and `textures.bake` with `pairs` such as `{"low": id, "high": [id]}`. Both accept `name` and `settings`.
