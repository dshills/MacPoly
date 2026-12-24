# Geometry nodes

Geometry nodes build an object's shape from connected steps that stay editable. A graph can start from the object's own mesh, from curves, or from other objects in the scene.

## Start from a ready graph

Select an object, open **Procedural Shape** in the Inspector and pick a ready graph. The same graphs are under **Starters** in the node editor.

| Graph | What it needs | What it shows |
| --- | --- | --- |
| Cable or Vine | A curve. Without one it starts from a straight line | A tube that gets thinner, with leaves you can turn off |
| Fence along a Curve | A curve. Without one it starts from a straight line | Posts, and two rails at a height you choose |
| Scatter around an Object | A second object with geometry | Stones that keep a distance from that object |

Select the curve or the other object together with the host to choose it. Otherwise the first one that fits in the scene is used. You can pick another later.

## Find a node

**Add Node** lists every node by purpose. Type part of a name or of what it does, such as "copies" or "thickness", and press Return to add the first match.

| Group | New nodes |
| --- | --- |
| Curves | Curve Line, Curve Circle, Object Curve, Resample Curve, Trim Curve, Set Curve Radius, Curve to Points, Curve to Mesh, Mesh Edges to Curve |
| From the Scene | Object Info, Collection Info |
| Edit, choose, copy | Set Position, Delete Geometry, Separate Geometry, Bounding Box, Convex Hull, Triangulate, Flip Faces, Shade Smooth, Switch, Translate, Rotate and Scale Instances |

Curves have sockets of their own color. A curve becomes visible after Curve to Mesh, or after copies are placed on Curve to Points.

## Curves

- Thickness is a radius in meters. Curve to Mesh makes a round tube of that thickness, or follows a second curve connected to Profile. A profile keeps its own size unless **Scale Profile by Thickness** is on.
- **Close Ends** caps an open curve with a closed profile.
- Space By Length uses the nearest spacing that puts a point at both ends.
- Copies on a curve stand upright and face along it. Turn off **Keep Upright** to lean with the curve.

## Other objects

- Object Info and Collection Info read the finished shape, with modifiers, animation and nodes. A change to the source shows at once.
- **Where It Is in the Scene** keeps the source where it stands. **Its Own Space** ignores where the source stands.
- Shared copies use one mesh in memory. Turn sharing off to edit the geometry in the graph.
- A collection brings every mesh object in it and in the collections inside it, also hidden ones. Hair is left out.
- Materials come along. They are added after the object's own material slots.
- A missing source, or objects that read each other in a circle, gives a message that names the objects. The object keeps its mesh from before the nodes. A chain can be 64 objects long.

## Fields

A field is a small formula that gives each point, face or copy its own value. Open **Fields & Spreadsheet** on a node. **Presets** holds fields that fit the node.

- Math: sine, cosine, power, modulo, floor, absolute, clamp, and map range with linear, smooth or smoother steps. Sine and cosine take radians.
- Vectors: dot, cross, normalize, scale, add, subtract and combine.
- Texture: noise and Voronoi by position.
- Curve: the place along the curve from 0 to 1, and its direction. These work in Set Curve Radius and on points from Curve to Points.
- Another object: position, normal and distance of the nearest surface, a ray's hit, and the UV, mask, color or material slot at the nearest point.

The table lists fields on meshes, points and copies. Fields on a curve have no table. Baking a simulation zone also works with fields that read another object or the curve under the points.

## Settings on the object

**Show on Object** on a node puts a setting in the Inspector as a slider, switch, color or picker. The menu beside it changes the name and range, returns to the default, adds a key at the playhead, or takes the setting away again.

The range can be narrower than the setting allows. A wider one is kept, but the setting still decides what it takes. Keys and drivers on a setting move with it when it is shown on the object. Taking away a keyed or driven value asks first, and removes its keys in the same undo step.

Select more objects and choose **Use on Other Selected Objects** to give them the same graph. Each object keeps its own values. After changing the graph on one of them, **Update Them** brings the others along. Sharing is refused if an object would then read its own result.

## Groups

A group is a set of nodes that works as one node, so one fence or roof can serve many objects.

- **Start from a ready one.** Choose **Add a Group** under **Procedural Shape** in the Inspector, or pick one under **Groups** in **Add Node**. **Gable Roof** takes the size of the object it is put on. **Fence** sets posts and two rails along a path.
- **Make your own.** Click a node, Shift-click more, or hold Shift and drag a rectangle around them. Then choose **Make Group** and give it a name.
- **Open and close.** Double-click the title of a group, or choose **Open**. The path above the nodes leads back out. A group can hold other groups, but never itself.
- **Settings.** Inside a group, **Show on Group** on a node turns a setting into one of the group's own. **Settings** beside the group's name changes names, starting values and ranges.
- **Headings.** In the menu beside a setting, **Name, Range and Heading** puts it under a heading that opens and closes. A heading chosen in the group shows on every object, and an object can choose another for itself.
- **Find it by name.** Type "group", "roof", "fence" or the name of your own group in command search.
- **Edit once.** A change inside a group reaches every object that uses it, in one undo step. Each object keeps its own values.
- **Ungroup** puts the nodes back in place of the group.

A group lives in the objects that use it. When the last object stops using a group you made, it is gone after saving. The ready ones are always there.

## Files

- A project that uses these nodes needs MacPoly 1.14 or later. Projects without them are written as before. A project with groups needs MacPoly 1.17 or later.
- GLB, USD and FBX receive the finished shape and its materials. If a source moves, export one pose. The export check names the object. Do the same when nodes move, add or choose points by place on a mesh that bones or shape keys pose, because GLB and FBX apply the pose after the nodes. In MCP, set `poseFrame` on `export_glb`. Keyed node settings keep one shape in the file, and the export check says so.
- Saving as .blend stops while an object has geometry nodes, with a message. Export GLB, USD or FBX instead, or clear the graph.
- Joining an object that a graph reads into the object with that graph is refused, because the graph would lose its source.

## Outside the app

The Model Context Protocol (MCP) server has `geo_nodes_catalog`, `geo_nodes_get`, `geo_nodes_edit_graph`, `geo_nodes_apply_starter`, `geo_nodes_set_inputs`, `geo_nodes_key_input` and `geo_nodes_share`. An edit that cannot run is refused whole. An edit that takes away a keyed or driven value is refused unless it passes `removeKeys`.

For groups there are `geo_group_list`, `geo_group_get`, `geo_group_create`, `geo_group_edit`, `geo_group_use` and `geo_group_ungroup`. Use `geo_group_use` to put a ready or existing group on objects, then `geo_nodes_set_inputs` to give each object its own values. The steps `showOnObject` and `editInput` take a `heading`.
