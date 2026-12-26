# Asset library

Keep models, materials, worlds, poses, geometry nodes and groups of nodes from any project and use them again everywhere.

## Keep something

Right-click an object or collection in the Scene panel and choose **Add to Library**, or choose **Edit > Add to Library** for the selected object. MacPoly draws its picture, also when an AI agent adds the asset. Catalog, tags, author and description are optional. To keep a material or the scene's world, open **Library > Assets** and choose it from the **Libraries** menu.

To keep a pose, open **Saved Poses** while posing, save it, and choose **Add to Library**. To keep geometry nodes, use **Add to Library** below the nodes in the inspector. To keep one group of nodes, open it in the node editor and choose **Add to Library** beside its name, or use **Add Group to Library** in the inspector. All of these are in the **Edit** menu and in command search too.

Save the project. Its assets then show up in the Library of all your projects. Nothing is copied to another place: the project itself is the library.

## Use something

Open **Library > Assets** and drag.

- A model stands on the surface under the pointer. A box shows where. Hold Option to stand it straight up on a slope.
- A material goes on the part under the pointer.
- A world replaces the sky, light and finish of the scene.
- A pose moves the character under the pointer. Bones are matched by name, so it works on another character with the same bone names. With Auto Key on, it sets keys. While you pose with bones selected, only those move.
- Geometry nodes go on the object under the pointer and replace the nodes it had. Objects that the nodes read come along and keep their places around it.
- A group of nodes joins the nodes of the object under the pointer. Objects that the group reads come along the first time.

A click adds a model in the middle of the ground, and puts a material on the selected object. Every one of these is one undo step. MacPoly's own models and materials can be dragged the same way.

**Bring in by** sets how assets arrive:

| Choice | What you get |
| --- | --- |
| Append and Reuse | A copy that shares meshes, materials and pictures with copies already in the project. If something shared was changed since, the new copy gets its own version, and MacPoly says so. |
| Append | A copy with everything of its own. |
| Link | A copy that stays connected. **Library > Linked Files > Review updates** brings in later changes of its project. What you changed here stays. |

Hold Command while dragging to link one asset without changing the setting. Worlds, poses, geometry nodes and groups always arrive as a copy. If the project has another version of a group, the new one gets a name of its own, such as Window 2, and nothing that is there changes.

Linked assets are stored in your project too. It opens and renders without the project they came from.

## Libraries

**Libraries > Add Folder or Project** adds any number of folders. MacPoly finds all projects inside them. Type a catalog with slashes, such as `Furniture/Chairs`, to put it inside another. Search looks at names, tags, catalogs, authors, descriptions and project names.

**Take Out of the Library** removes a folder or project from the list. The files stay where they are.

Libraries that come with MacPoly are always there. They live in the `Libraries` folder of the app's resources, and are copied there from `Libraries` in the source tree and from `.build/Libraries`, where a build step can put projects that are too large for git. Use anything in them. The originals stay as they are.

## What comes along

An object brings its children, meshes, materials, pictures, rig, modifiers, node graphs, animation and the objects those depend on, also those that its node graphs read. Animation of other objects stays behind. Recorded physics results stay behind and are made again in the new project.

## Files

Marks are stored in the project as `asset-marks.v1`, which needs reader 1.17.0. Groups of nodes in the library are stored as `geometry-group-assets.v1`, so versions that do not know them refuse the project instead of losing them. Projects without assets and without linked single assets are written as before. The list of libraries is in `~/Library/Application Support/MacPoly/AssetLibraries.json`.

## Online assets

Open **Library > Online**. Search all providers together or choose one. Filter by type, category, longest side in metres or texture resolution. **Auto** prefers 2K where available. Choosing a specific resolution shows assets offered at that size. **Downloaded** reflects the chosen size. A different resolution gets a separate cache entry. Switching between sizes leaves earlier downloads intact.

Click a picture to download. Click it again to use the downloaded asset or drag it into the scene. Models stand on the drop point. A material applies to the selection or to a mesh you drop it onto. **Set Environment** lights the scene with the downloaded panorama. Each action is undoable and the project stores its own copy. Opening the page can load previews, but searching the bundled catalog and using downloaded assets work offline.

### Semantic search and scene planning

Turn on **Semantic Search** in **Library > Online** to find related terms across providers, for example “low poly vehicles” or “running animation”. The library ranks up to 200 matches using catalog text, synonyms and, where installed, English word embeddings. This uses the local catalogs and installed Sketchfab metadata. A live Sketchfab page uses its own search order.

Choose **Plan Scene** to arrange models together. Start from an empty project for a clear stage. Enter a short English description such as “Scandinavian living room with oak flooring, a cream sofa, two plants, a reading lamp and soft afternoon lighting”. **Try Living Room** fills in an example. If the on-device Apple language model is available, **Suggest Props** turns a general idea into an editable list. Use **Restore Text** to get the original back. You can also enter a list yourself.

**Preview Plan** works offline. It shows the selected assets, positions in metres, source links, licenses, suggested supports, unmatched items and unverified finishes. The planner searches all local catalogs with the selected license filter. It estimates spacing from model bounds. Check fits and materials after placement. A lamp contributes a model, while a sky supplies lighting. A color in the description helps rank assets. For seating with one opaque material and no confirmed color match, the preview can propose replacing the base color on an independent copy while retaining surface relief.

**Download & Build** fetches missing assets, adds up to 16 models and can add a floor and set the environment. It prefers 1K files and checks a 512 MiB transfer budget. Turn off the camera option to keep the current camera. Existing objects remain in the project. A scene change during preparation stops the edit. Undo removes the whole layout in one step. Completed downloads remain in the cache after cancellation or failure.

### Licenses and model credits

Use **All Licenses**, **Commercial Use**, **CC0 Only** or **CC BY Only** to filter the catalog. Commercial Use includes the recognized CC0 and CC BY licenses. CC BY requires attribution. Check the source for other conditions, such as rights in a depicted design. Open the information button for the license, original URL and a copyable credit.

**Model Credits** collects unique credits from imported objects in the open scene, including those on hidden objects. Copy these for a published render or animation. When exporting a model, keep the accompanying `.credits.txt` file with it and make the required credits available to viewers.

### Smithsonian

Select **Smithsonian** to browse museum collections. Use **Pack** to select a museum or **Category** to narrow the subject, then search for a title such as “Wright Flyer”. The catalog is a [curated selection of CC0 scans](SMITHSONIAN.md). Choose individual models to download. The importer checks the source file against its recorded checksum and converts the documented units to metres.

### Sketchfab

Choose **Sketchfab** and click **Search Sketchfab** to send the query and category to the service. **Next Page** requests another page. **Show Local** returns to the index of previously installed models. **Downloaded** restricts it to available cache entries. Live results are limited to eligible CC0 and CC BY downloads. A page can be empty after filtering.

Use **Connect Sketchfab** to open the account panel and follow the link to your personal token. Enter the token only in the secure field. MacPoly verifies the account before saving the token in your Mac’s Keychain. Disconnect in **Sketchfab Account**. Public search needs no token. Click a result to review its creator, source and license before confirming a download. See [Sketchfab](SKETCHFAB.md) for account and archive details.

### Poly Haven

[Poly Haven](https://polyhaven.com/) provides CC0 models, materials and photographic environments. This catalog snapshot lists 522 models, 878 materials and 1,087 environments. Browse up to 4K. The information button requests the exact transfer size from the [Poly Haven API](https://polyhaven.com/our-api). The download plan is checked against the catalog revision, with a 256 MiB limit. If a resolution is too large or unavailable, try a smaller one. If the source revision has changed, the catalog must be refreshed.

Models use glTF with local dependencies. Materials use the available color, OpenGL normal and packed or individual surface maps. Environments retain Radiance HDR lighting data. MacPoly identifies the provider in the Library. These [CC0 assets](https://polyhaven.com/license) require no credit in your work.

Regenerate the catalog with `python3 Scripts/polyhaven_catalog.py`. Run the opt-in `OnlineAssetToolTests.testLivePolyHaven` with `MACPOLY_LIVE_PROVIDERS=1` to check all three types against the service.

### ambientCG materials

Choose **ambientCG** under **Provider**. The [v3 catalog](https://docs.ambientcg.com/api/v3/assets/) includes 2,072 [CC0](https://docs.ambientcg.com/license/) materials with downloadable color maps. Pick **1K**, **2K** or **4K** before downloading to choose a texture size. The button shows the published archive size. Changing the resolution does not modify materials already applied to a scene.

MacPoly reads the color and OpenGL normal maps and packs available roughness, metallic and ambient occlusion channels. It checks archive size, member paths, expansion limits and ZIP checksums. For the 527 materials with published dimensions, a tile repeats at its real size. For unmeasured materials, use the object's UVs or set the physical width in the material inspector. The same sizing rules apply to Poly Haven materials. See [Real materials](REAL_MATERIALS.md).

Run `python3 Scripts/ambientcg_catalog.py` to refresh the bundled metadata. Use `MACPOLY_LIVE_PROVIDERS=1` to exercise `OnlineAssetToolTests.testLiveAmbientMaterials` with three sample archives.

## Kenney and Quaternius

Choose **Kenney** for 858 models in 14 kits, including 24 skinned characters. Choose **Quaternius** for two mannequins and 86 individual animation entries. Select a **Pack** to narrow the grid. **Install Pack** prepares every remaining item in the pack, including those hidden by the current search. The size shown is an upper bound for the transfer. Converted entries use additional disk space. Cancel any time, then use **Install Pack** again to resume.

Download a motion, then choose **Add Figure** to bring in the clip and its mannequin together. To use the motion on a character already in the scene, choose the character's armature from **Apply**. Check the retargeted pose and contacts on the timeline. Proportions and bone matching affect the result. Both operations support Undo.

See [Game assets](GAME_PROVIDERS.md) for licenses, pinned download mirrors, previews and checksums.

## NVIDIA SimReady

Choose **SimReady** in **Library > Online**. The catalog ships with 88 models across 14 categories. Search by name, category, author or ID. Use **Longest side** to fit the model to a space. Dimensions are width × height × depth in metres. **Downloaded** shows just the models already available on this Mac.

The list works offline. Opening the page loads visible previews from Hugging Face. A model transfers only when you click its picture or **Download**. The size on the button covers source layers and images. MacPoly checks the file list and each download, reads the scene and saves a verified native project locally. Canceling before publication leaves no partial library item. **Details** explains any import limitations.

Click **Add to Scene** or drag the downloaded model to a surface. Even in Link mode this makes a local copy that can reuse existing data. A project keeps working if macOS clears the cache. A later revision of a catalog item downloads separately.

### Sharing a model

NVIDIA licenses this selection under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Use the information button to copy a credit or visit the versioned source. The project keeps the credit on each imported part. Exchange Studio and `macpoly exchange export` write a text file such as `room.glb.credits.txt` beside the exported model. Include it with the model and note your edits. Existing credit files are never overwritten. If one already exists, review the warning and update the credits before sharing. For renders or other delivery paths, use **Copy Credit**. Other catalogs can have different terms.

### Adding a provider

Implement `OnlineAssetProvider` in PolyJobs. Give it a stable ID, a display name and a local catalog of immutable `OnlineAsset` records. Each ID must be unique in its catalog. Supply dimensions in metres, transfer bytes, an optional HTTPS thumbnail, attribution, license and a revision. Change the revision whenever the source content changes. Register the provider in `OnlineAssets.providers`. Use a unique provider ID. The Library and scripting tools share the registry.

The provider owns network policy, authorization, manifest and file verification. Write only inside the supplied empty directory, support cancellation, report progress from zero to one and return the local entry scene, an OnlineMaterialMaps manifest with local filenames, or a Radiance HDR file. List available resolutions in K and implement the resolution-aware download method when there are multiple options. For unknown transfer sizes, return zero bytes in the catalog, implement downloadSize and enforce a 256 MiB limit per asset. The shared store handles import, grouping, credits, verification and publication. Its cache key includes provider ID, asset ID and revision. No provider URL is taken from a scene.

For NVIDIA, review the IDs and pinned revision in `Sources/PolyJobs/SimReadyCatalog.swift`, then run `python3 Scripts/simready_catalog.py` on macOS. The generator checks authorship, license, dimensions, file plan and thumbnails. Run `OnlineAssetTests` and `SimReadyProviderTests` in PolyJobsTests. Set `MACPOLY_SIMREADY_LIVE=storage_crate_plasticBlack_a01,warehouse_computer_keyboard_a01,warehouse_box_cube_a07` to also exercise real transfers into a disposable cache. The default suite works offline.

### Materials and detail levels

SimReady downloads use the default USD choices. See the chosen variants under **Model Information**. To import a different supported USD variant from a local package, open its root layer in the scene importer and authorize the folder holding its dependencies. MacPoly resolves layers on this Mac and converts the selected geometry and hierarchy into a native project. The native model does not include other USD variants or run NVIDIA MDL shaders.

The USD importer uses the connected preview surface. It bakes supported 2D texture transforms into UVs and packs roughness and metal channels as needed. Images with incompatible coordinate transforms on the same material use the first map and produce a warning. Mesh repair can split warped faces or discard faces with zero area.

For visible static meshes of at least 2,000 triangles with one compatible UV map or none, the online importer sets up two editable **Game Asset** detail levels targeting 50% and 25% of the original triangles. The native render mesh stays intact. Game export realizes the reductions and preserves boundaries, so the actual triangle counts can be higher. Meshes with authored game settings, skinning, shape keys or modifiers keep their original settings. For meshes with vertex colors, reductions require a base color texture on every slot. Vertex colors stay on the original mesh.

### Physics and AI placement

MacPoly reads supported USD rigid bodies, collisions and physical materials into native object settings. Check **Physics** on the mesh, which can be a child of the placed model. A body on a parent with a single collider can transfer to that mesh. Dynamic bodies use the authored mass in kilograms where available. MacPoly prefers dynamic friction over static friction and maps restitution to bounce. Static and kinematic colliders become obstacles.

Primitive shapes, bounding boxes, bounding spheres and convex hulls map to their native counterparts. Moving triangle meshes and complex moving collisions use convex hulls. For example, the opening of a crate may behave as if it were closed. For a hollow collider, review the object's collision settings before simulation. Compound rigid bodies with multiple colliders keep their geometry with a warning. This import does not run PhysX, MuJoCo or Newton, or recreate engine-specific joints and inertia tensors.

The [MCP guide](MCP.md#online-asset-placement) shows how an agent can search the same catalog and position several models in one undoable operation.
