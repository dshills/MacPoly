# Baked Light

Soft light and shadow cost a game a lot when it works them out for every picture. **Baked Light**, below Shared Textures in the Materials panel, traces them once and draws them into an image. A low-poly model then looks lit at almost no cost.

The light gets a second UV map of its own, in which no two places share a point. Colors and their UV map stay as they are.

## Bake

Select the objects that should keep their light and choose **Bake Light**. They share one image. Everything else in the scene still casts shadows on them. Baking runs in the background, can be cancelled, and is one undo step.

* **Draft**, **Good** and **Fine** trace 16, 64 or 256 rays for each point. More rays give less noise and take longer.
* **Image size** can be small, because light is soft.
* **Light bounces between surfaces** lets a red wall tint the floor beside it and keeps corners brighter.
* **Smooth out noise** evens the light out without crossing edges.

Large walls get fewer points for each meter than small objects, which people see from nearby. The difference is at most four times. With smoothing on, light goes on evenly where one piece of the new UV map meets the next.

Lamps, the sky and glowing surfaces give light. Glass lets it through. The scene is lit as it stands at its first frame, and objects that rendering leaves out cast no shadow. The sky counts with the strength set for the scene, as in the ordinary view. A path traced render lifts a dim sky to at least a quarter of its strength, so its shadows can be lighter.

The size, outline, pattern and reach of a lamp count, so a large bulb leaves a soft shadow. So does the sky of **Sun and Sky**.

Baking again replaces the earlier light. **Remove** takes the light and its UV map away.

Objects that share a mesh get meshes of their own, because the light differs from place to place. A material that other objects use too stays as it is, and the lit objects get a copy of it named *Lit*. Apply modifiers that do not keep UV maps first.

## Light in the points

**In the Points** keeps the light in the points of the mesh instead. That needs no image and no second UV map, and costs a game almost nothing. It suits small props and dense surfaces. Shadows are only as fine as the points, so a large wall with four corners shows none. MacPoly says so when the points cannot follow the light.

The light is traced all over the faces, and each point gets the value that comes closest to it. So a corner that touches the ground does not turn black. Hard edges keep a light of their own on each side.

* Painted colors stay as they are. The light lies beside them and only shows **In the Game**.
* Modifiers that make points, such as Bevel, Mirror and Subdivide, have to be applied first.
* An object holds its light in an image or in its points. **Remove** takes either away.
* Joined objects keep the light of every part. **Out of date** works as for images, but each object is renewed by itself.
* A shape has room for eight color layers, and the light takes one of them.

## Out of date

A bake remembers the models, lamps and sky it was made from. When a lit object changes its shape or place, or a lamp or the sky changes, the panel says **Out of date**. **Update** bakes again with the same settings, for all objects that share the image. **Keep** leaves the light as it is and stops comparing.

An object that only casts a shadow, a changed color and motion in a clip are not compared, so bake again yourself after changing those. Light baked before this was added is never marked.

## See what the game shows

**In the Game** shows color times baked light, without lamps and sky. **Lamps** goes back to the light of the scene. Highlights and reflections are not part of baked light, because they move with the viewer. Path tracing and final renders always use the real lamps.

## Export

* **GLB and glTF** write the light map as the second UV map and the image as `MOZ_lightmap`. MacPoly reads both back. That extension is not part of core glTF, so many engines need a plug-in for it, or the image set by hand.
* **FBX** writes the second UV map too. FBX has no place for a light image, so it lies in a folder beside the file. The export notes name the image and its strength.
* **Light in the points** is multiplied into the first vertex color layer of GLB and FBX files. Show such objects with an unlit material, because lamps in the engine would light them twice. For GLB and glTF, turn on **Keep the baked light as it is** in the export window, and the file brings unlit materials along (`KHR_materials_unlit`). Glowing and glass materials stay as they are, because an unlit material can be neither. For FBX, choose an unlit material in the engine. Light above 1 is scaled down for the whole project, and the export notes name the factor. Reading the file back gives painted colors with the light in them.
* **OBJ, USD and Blender files** leave the light out and say so.
* Detail levels that MacPoly reduces by itself have one UV map and no colors in their points, so they go without light. Choose **Make Editable** for a level and bake it as well.

The image is sRGB. A point holds what a white, matte surface would send back there, divided by the strength. A shader for it is `color × light × strength`. An engine that expects the light that arrives instead needs the strength times pi.

## Tools and scripts

* MCP: `light_bake` with `objects`, `into` set to `points` for light in the points, and `remove` to take light away. `again` set to true renews old light with its earlier settings. `game_asset_check` lists `light` under `outOfDate` and answers `ready: false` when it is old.
* Scripts and `build_steps`: `textures.bakeLight` with `ids`, `name` and `settings` (`size`, `samples`, `bounces`, `padding`, `smooth`), `textures.bakePointLight` with `ids` and `settings` (`samples`, `bounces`), and `textures.removeLight` with `ids`.
