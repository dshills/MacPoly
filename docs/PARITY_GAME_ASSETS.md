# Game assets

Give a mesh detail levels and collision shapes, then deliver them with its materials, rig and motion in one GLB, glTF or FBX file.

## Author

Select a mesh and open **Game Asset** in the Object inspector.

- **Levels of Detail.** LOD0 is the object itself. A generated level reduces the evaluated mesh to a share of its triangles. A level can also use another mesh you modeled. **Below** is the share of the screen height under which the level replaces the previous one. **Hide below** removes the object at small sizes. **Make Editable** turns a generated level into a mesh beside the object.
- **Collision.** Fit a box, sphere, capsule or convex hull to the evaluated mesh, use the mesh itself, or take the convex hull of another object. A fitted box, sphere or capsule follows the mesh when you change it later. **Set by Hand** keeps its present size so that you can type your own, and the round arrow makes it follow the mesh again.
- **Keep Openings Free**, at the top of the collision menu, is for hollow props. It splits the mesh into up to 16 convex hulls that follow it, so that a character can walk through an arch, enter a hut or sit on a chair. It replaces the other shapes. The hulls keep their form when the mesh changes. The section then says **Out of date**, and the round arrow fits them again.
- Select the object to see its collision as fine lines on the canvas. **Show physics shapes, joints and pins** in the view options hides them.

- **Textures** shows how much graphics memory the images take, compressed and with their smaller copies. **Closest on screen** is how many pixels the longest side of the object covers when the player is closest to it. It starts at 1080. Images with more points than that are listed as **Too big for its size on screen**, and **Fit to Size** brings them down. See [Texture size](#texture-size).

An authored level is placed as if its origin were the owner's origin, so it can stand beside the owner in the scene. A collision object counts where it stands relative to the owner. Meshes used as levels or collision are not exported a second time on their own.

The data is saved in the `.macpoly` package under the `game-assets.v1` feature, which needs MacPoly 1.12 or later to open. Fitted hulls add `hollow-collision.v1`, and shapes that follow their mesh add `following-collision.v1`. Both need 1.17. Packages that do not use it are unchanged. Generated levels are recipes, so they follow later edits of the mesh. Nothing here changes the viewport or renders.

From the command line, write a new package and export it. For an arch, a hut or a chair, use `--collision hollow`. AI agents use `game_asset_hollow`.

```sh
macpoly exchange game-asset Crate.macpoly --object Crate --output Asset.macpoly \
  --lods 0.5,0.25 --screen 0.4,0.1 --cull 0.02 --collision convex
macpoly exchange preflight Asset.macpoly --format fbx --engine unreal
macpoly exchange export Asset.macpoly --format fbx --engine unreal --output Crate.fbx --allow-loss lighting
```

In the app, choose **File → Exchange Profiles**, then GLB, GLTF or FBX. **Game engine** appears once the scene has detail levels or collision, and for FBX also with pictures of roughness, metal or occlusion. **Collection Batch** writes one FBX per asset.

## Why each engine gets its own spelling

No convention is read everywhere, so the engine is a choice and the file format only sets the default.

| Choice | Detail levels | Collision | Reason |
| --- | --- | --- | --- |
| glTF extensions, default for GLB and glTF | `MSFT_lod`, thresholds in `extras.MSFT_screencoverage` | `OMI_physics_shape` and `OMI_physics_body`, static bodies | [`MSFT_lod`](https://github.com/KhronosGroup/glTF/tree/main/extensions/2.0/Vendor/MSFT_lod) is the published extension. UnityGLTF reads it. Godot imports the [OMI](https://github.com/omigroup/gltf-extensions/tree/main/extensions/2.0/OMI_physics_shape) records itself. `KHR_physics_rigid_bodies` was still a review draft when this was chosen. |
| Unreal Engine, default for FBX | FBX LOD group with `_LODn` meshes | `UBX_`, `USP_`, `UCP_` and `UCX_` plus the LOD0 mesh name and a number, beside the render mesh | These are the names in Epic's [static mesh pipeline](https://dev.epicgames.com/documentation/en-us/unreal-engine/fbx-static-mesh-pipeline-in-unreal-engine). We know of no `MSFT_lod` support in its glTF importer. |
| Unity | `_LODn` meshes below one parent | Ordinary meshes ending in `_Collider_NN` | Unity builds an LOD Group from the names. It has no collision naming rule, so the preflight says to assign the meshes to Mesh Colliders. |
| Godot | `MSFT_lod` in GLB. LOD0 only in FBX. | `-convcolonly` and `-colonly` | These are Godot's [import suffixes](https://docs.godotengine.org/en/stable/tutorials/assets_pipeline/importing_3d_scenes/node_type_customization.html). Godot generates its own levels and would draw all FBX levels at once, so they are left out with a `hierarchy` loss. |

Two details follow from reading the importers rather than the specifications.

- OMI capsules go out as convex meshes. The specification measures the straight section, while Godot reads the same number as the full height.
- Unreal treats every `UCX_` mesh as convex. Mesh collision gets a warning, because hollows would be filled. Fitted hulls are convex already, so they arrive as they are.

Other formats omit detail levels and collision with a `hierarchy` loss.

## FBX scenes

FBX carries the hierarchy, normals, all UV maps, vertex colors, materials with embedded textures, skeletons, skin weights, shape keys and one animation stack per clip. Motion is sampled on every frame, including constraints and IK. A chosen frame freezes the pose.

- Polygons are written as triangles.
- Stepped keys blend over the last frame before the step.
- Shape keys carry positions. Importers recompute their normals.
- Materials carry base color, normal and emission. Roughness and metallic use the legacy Phong fields, which importers read differently. With a picture, they hold its average.
- Pictures of roughness, metal and occlusion have no slot in FBX. See below.
- Cameras carry their whole [lens](COMPATIBILITY.md) and its motion. Lights and the environment are omitted with loss codes. GLB carries lights.
- An unselected parent is written as an empty transform.

[Importing FBX](OPEN_MORE_FILES.md) reads the hierarchy, materials, skeletons, shape keys and clips. It skips lower levels and collision meshes by name, so a delivered file comes back as its render mesh. GLB import does the same, and also reads lights, skins and motion.

## Texture size

An image with more points than the screen can show costs memory and looks no better. A mug that never gets taller than 200 pixels does not need an image of 2048 points.

- **What it measures.** For each material on the object it compares the points of the image on the surface with the pixels on screen. Repeats and shared sheets count as they are, because it looks at the map and not at the image alone. It measures the parts of the surface that get the fewest points, and only a tenth of the surface may have fewer.
- **When it speaks.** An image is too big when half of it would still give every pixel a point of its own. So an image that fits is never made blurry.
- **Shared images** stay as large as the object that needs most. An object without its own setting counts with 1080 pixels.
- **Fit to Size** halves the images as often as it can, in one undo step. Colors are mixed as light, directions in normal maps keep their length, and cutouts keep their outline. The smaller images are saved as PNG.
- **Left alone:** painted layers, shader nodes, materials with a real size in meters, images in several UDIM tiles, baked light, the sky, HDR images, an image that serves as color and as normal map at once, and images from a linked library. Each side stays at 16 points or more.
- It evaluates every object that shows the images, so the numbers follow a moment after an edit.

Agents set the pixels with `screenPixels` in `game_asset_set`, see `textureMB` and `tooBig` in `game_asset_check`, and bring the images down with `game_asset_textures`. The setting is saved under the `screen-size.v1` feature.

### Roughness, metal and occlusion

These pictures go into a folder beside the FBX file, packed the way the chosen engine reads them. The file links each one to its material through a property of its own (`MacPoly|…`), so no engine mistakes the channels for something else. MacPoly reads them back when the folder is still beside the file. Factors of the material are already in the pixels.

| Engine | Picture | Red | Green | Blue | Alpha | By hand |
| --- | --- | --- | --- | --- | --- | --- |
| Unreal Engine | `Wood_ORM.png` | Occlusion | Roughness | Metal | | Choose Masks compression, then connect the channels to Ambient Occlusion, Roughness and Metallic |
| Unity | `Wood_MetalOcclusionSmoothness.png` | Metal | Occlusion | | Smoothness | Turn off sRGB, then choose it as [Metallic Map and Occlusion Map](https://docs.unity3d.com/Manual/urp/shaders-in-universalrp-channel-packed-texture.html) |
| Godot | `Wood_ORM.png` | Occlusion | Roughness | Metal | | Choose it in an [ORM Material 3D](https://docs.godotengine.org/en/stable/tutorials/3d/standard_material_3d.html) |

When occlusion uses another UV map than roughness, it gets a picture of its own, ending in `_Occlusion`. The export window and `game_asset_export` name the step. This follows the documentation of the engines and has not been tried in them yet. GLB carries all of it without a step.

## Far-away pictures

A tree at the end of the road covers a few pixels. **Add > Far-Away Picture** draws the object from several sides onto flat cards and uses them as the last detail level. Other programs call them impostors or billboards. The cards are an ordinary mesh with ordinary images, so they travel wherever detail levels do, without a special shader.

- **Two upright cards** cross each other, with a picture for each of their four sides. That makes 8 triangles. One card suits a sign or a fence, three suit a round tree. **Card From Above** adds one for a camera that looks down.
- **What the pictures hold:** color, outline, roughness, metal, small bumps, the shade of baked corners, and glow. They hold no light, so a game lights the cards like the object. Baked light is left out.
- **Outlines** are cut at half coverage. The cut moves a little so that thin railings and twigs keep the area they really cover. See-through surfaces are drawn as a fine pattern that averages out.
- **Size:** the pictures have as many points as the object covers pixels at the size where the cards take over, on a screen of 1080 lines. Points left over in the image make them sharper.
- **Out of date** appears when the shape, a material, an image, the scale or the way up changes, or when the cards take over at a much larger size. The round arrow draws them again and keeps the same object, mesh and material.
- The cards stand beside the object, hidden in renders. A flat side, such as the edge of a sign, gets no card.
- **Godot** builds its own detail levels on import and shows only LOD0 of a file, so it does not use the cards by itself. Export the card object on its own, and set Visibility Range on both nodes in Godot.
- **Limits:** cards show steps when a camera circles the object closely, so keep them small on screen. Parts that hang below an object as separate objects are not drawn. Join them first. A pose is not drawn either, only the object at rest. Patterns with a real size in meters become one color. Glass is drawn as if it were half there.

Agents and scripts use `game_asset_far_picture`. `game_asset_check` lists `farPicture` under `outOfDate`. How the cards were drawn is saved under the `far-pictures.v1` feature.

## Join plain colors into one material

A game draws an object once for every material on it. A low-poly figure with nine plain colors takes nine draw calls. **Join plain colors into one material** in the export window puts the colors into one small picture, points the texture coordinates at them and writes one material. It is off by default, and the window says what it would save. Only the file changes.

- It works on the finished shapes, after modifiers, geometry nodes and detail levels. Bones, weights, face shapes and collision stay the same.
- All objects and detail levels in a file share the picture. Objects stay separate, so a street becomes one material and not one object. Engines can then batch them.
- Glass, glow, textures, shader nodes, coats, animated materials and painted parts keep their own material. So do materials that show their back sides, unless several do, which then share one. The review names what stays apart.
- GLB and glTF carry different roughness and metal in a second picture. FBX has no such picture here, so only colors with equal roughness and metal join.
- A picture holds 256 colors. More colors get another picture and material.
- Swatches are as large as the number of colors allows and every corner points to the middle of one. GLB and glTF ask for nearest sampling without smaller copies. In an engine that makes them anyway, colors stay pure down to 4 pixels for up to 16 colors, and 16 pixels for 256.

From the command line, add `--join-colors` to `exchange preflight` or `exchange export`. There, `--unlit` gives objects with [light in their points](BAKED_LIGHT.md) unlit materials in GLB and glTF files, as `unlit` does for `game_asset_export`. Agents and scripts pass `joinColors` to `game_asset_export`, and `game_asset_check` with an engine or format tells the saving. To share one material inside the project itself, use `game_asset_palette` or [shared textures](TEXTURE_SETS.md).

## Eight bones for each point

A point of a mesh can follow up to eight bones, which faces from other apps often use. GLB, glTF and FBX files keep the four strongest by default, because every engine reads four, and the review says how many points that changes. **Keep up to eight bones for each point** in the export window writes all of them. It only appears when the scene has such points. An engine that reads only four bends those points differently, so check its import settings first.

From the command line, add `--eight-bones` to `exchange preflight` or `exchange export`. Agents and scripts pass `eightBones` to `game_asset_export`. A project with such points needs MacPoly 1.17 or newer. Automatic weights still use up to four bones.

## Lights in GLB

`KHR_lights_punctual` uses lux for directional lights and candela for point and spot lights. Scenes with default lighting units already use those. Calibrated scenes store W/m² and total watts, converted at 683 lm/W, with point watts spread over the full sphere and spot watts over the cone. Area lights have no glTF form and stay a named `lighting` loss. Spot falloff differs slightly between renderers.

## Check with independent readers

The fixture tests write files when `MACPOLY_ASSET_DIR` is set. Blender and Godot then compare names, sizes, placement, bone matrices, weights, shape values and deformed vertices with authored numbers.

```sh
mkdir -p .build/game-assets
MACPOLY_ASSET_DIR=$PWD/.build/game-assets DYLD_FRAMEWORK_PATH=<products> xcrun xctest <products>/PolyExchangeTests.xctest
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup --python-exit-code 1 \
  --python Scripts/Parity/game_assets_blender.py -- .build/game-assets
Scripts/Parity/game_assets_godot.sh .build/game-assets
```

| Reader | Result |
| --- | --- |
| Blender 5.3.0, glTF importer and both FBX importers | 963 checks. Largest vertex error over the animated fixture 1.0 mm. |
| Godot 4.8 | 32 checks, including OMI and suffix collision and the skinned clip from GLB and FBX. |
| Khronos glTF validator | No errors or warnings. It does not know `MSFT_lod` or OMI and says so. |

Unreal Engine and Unity were not available. Their files follow the documented names and still need an import test in each editor.
