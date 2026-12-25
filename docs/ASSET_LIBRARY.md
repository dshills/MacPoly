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
