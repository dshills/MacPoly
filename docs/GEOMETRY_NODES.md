# Geometry nodes

Geometry nodes build an object's shape from connected steps that stay editable. A graph can start from the object's own mesh, from curves, or from other objects in the scene.

## Start from a ready graph

Select an object, open **Procedural Shape** in the Inspector and pick a ready graph. The same graphs are under **Starters** in the node editor.

| Graph | What it needs | What it shows |
| --- | --- | --- |
| Radial Array | A mesh to repeat | A ring, growing spiral or rising staircase of linked copies |
| Cable or Vine | A curve. Without one it starts from a straight line | A tube that gets thinner, with leaves you can turn off |
| Fence along a Curve | A curve. Without one it starts from a straight line | Posts, and two rails at a height you choose |
| Scatter around an Object | A second object with geometry | Stones that keep a distance from that object |
| Building | Nothing. It is always a new object, and the selected one stays as it is | Floors, a front door, balconies and lit windows that differ. Sliders set its size, windows, variety and colors. **Low Detail** makes flat windows and plain balconies for games |

Select the curve or the other object together with the host to choose it. Otherwise the first one that fits in the scene is used. You can pick another later.

## Make a spiral staircase

Select a step with its long edge along X and choose **Procedural Shape → Radial Array**. Set **Copies** to 24, **Sweep Degrees** to 720, **Radius** to 1.5, **Copy Scale** to 1 and **Rise per Copy** to 0.18 m. Edit the original mesh to change every step together.

**Start Degrees** turns the whole array around the local Y axis. The angle between copies is Sweep Degrees divided by Copies, so 360° closes the ring without a duplicate. A negative sweep runs backwards. **Growth per Copy** adds to the radius each time. Turn off **Face Outward** to keep the original orientation. Existing graphs can also choose the **Radial Array** field on **Translate Instances**. Set its Copies value to the number of incoming instances for one full ring.

Agents can use `geo_nodes_apply_starter` with `starter: "radial"`, then set `count`, `sweep`, `radius`, `size`, `rise`, `spread`, `start` and `facing` through `geo_nodes_set_inputs`.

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

A field can call up to 12 nested groups along any one path. Each repeat or simulation body counts as one level. Reordering the groups leaves this limit unchanged. A simulation zone must start at the top level. If the path is too deep, MacPoly lists the groups along it.

## Stored values

A stored value is a number, yes or no, direction or color that you give a name. Every point, edge, face, corner or copy keeps its own, and a later node can read it.

- **Store Value** saves the result of a field under a name. Choose what it is stored on, such as faces.
- **Store Value on Curve** and **Store Value on Points** do the same for places along a curve and for scattered points. A tube, a trimmed curve or copies made later keep the values. A curve needs enough points for a smooth change, so use Resample Curve first.
- **Stored Value** in the field editor reads it again. If no value has that name, the message lists the names there are.
- A value stays with its part when the part is moved, extruded, subdivided, deleted or copied. A copy takes over the values of the point or face it stands on.
- Subdivide, Convex Hull and Boolean make new faces. Each takes the values of the nearest place on the shape before. Bounding Box starts without any.
- **Show as Point Colors** turns a stored color into the point colors of the mesh, so the color brush and game files can use it.
- **Fields & Spreadsheet** has a column for each stored value.

## A different result for each part

A group can run once for every part of a shape, so each floor, window or plank gets its own result.

1. Choose **For Each Part** in **Add Node**, or type "for each part" in command search. An empty group appears before the result.
2. Set **Run Once For** to every copy, face, separate piece, or stored value. Faces with the same stored value count as one part.
3. Open the group and add the nodes that every part should go through.
4. Choose **Make Settings Differ** to give a setting its own value for each part: its number, how many parts there are, a random number, its size, its place, or a stored value.

**Set Results onto the Faces** builds each result once, lying flat, and stands it on its face. Equal results share one mesh, which keeps many windows light. One group can run for up to 4,096 parts.

To see it at work, start with **Building** and open **Window for Every Cell**.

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

- **Keep it.** Open the group and choose **Add to Library**. It then stays in the project when no object uses it, and you can add it to objects in all your projects. A change reaches the library too, in the same undo step.

A group that is not in the library lives in the objects that use it, and is gone after saving when the last one stops using it. The ready ones are always there.

## Files

- A project that uses these nodes needs MacPoly 1.14 or later. Projects without them are written as before. A project with groups or stored values needs MacPoly 1.17 or later. A project that keeps a group in its library is refused by versions that do not know this.
- GLB, USD and FBX receive the finished shape and its materials. If a source moves, export one pose. The export check names the object. Do the same when nodes move, add or choose points by place on a mesh that bones or shape keys pose, because GLB and FBX apply the pose after the nodes. USD writes the finished shape for each frame instead and leaves out the skeleton. In MCP, set `poseFrame` on `export_glb`. Keyed node settings keep one shape in the file, and the export check says so.
- Stored values stay in MacPoly. A color shown as point colors goes along with the mesh.
- Direct .blend save stops while an object has geometry nodes. For editable starter controls use the [Blender bridge](#edit-starter-controls-in-blender). For a finished shape export GLB, USD or FBX.
- Joining an object that a graph reads into the object with that graph is refused, because the graph would lose its source.

## Outside the app

The Model Context Protocol (MCP) server has `geo_nodes_catalog`, `geo_nodes_get`, `geo_nodes_edit_graph`, `geo_nodes_apply_starter`, `geo_nodes_set_inputs`, `geo_nodes_key_input` and `geo_nodes_share`. An edit that cannot run is refused whole. An edit that takes away a keyed or driven value is refused unless it passes `removeKeys`.

For groups there are `geo_group_list`, `geo_group_get`, `geo_group_create`, `geo_group_edit`, `geo_group_use` and `geo_group_ungroup`. Use `geo_group_use` to put a ready or existing group on objects, then `geo_nodes_set_inputs` to give each object its own values. The steps `showOnObject` and `editInput` take a `heading`.

`building_add` adds a building in one step, with the same sliders as in the app. In `geo_nodes_edit_graph`, the step `addForEach` adds a group that runs for each part, and `forEach` chooses the parts and what differs. `geo_nodes_spreadsheet` shows stored values in columns that start with `stored.`.


## Grow a spiral of leaves

Select a curve and choose **Procedural Shape → Cable or Vine**. Leave **Spiral Step** at zero for random angles or set it to 137.5° for a spiral. Try 180° for alternating leaves. The angle is calculated from each instance index, so changing leaf spacing adds or removes leaves without changing the step. The control can be animated like the other scalar inputs. Turn **Leaves** off to keep only the tapered cable. Existing saved graphs retain their original controls.

For animated growth, select the **Leaves** node. Open **Fields & Spreadsheet → Presets → Grow Along Curve** and switch the table to points. Play or scrub from frame 0 to 48. Each leaf grows as the front reaches it. **Path Fraction per Frame** sets the speed and **Growth Distance** controls how gradually leaves open. The preset uses the simulation cache. Use an unmodified starter for the Blender bridge, which transfers the constant controls but leaves this simulation in MacPoly.

## Edit starter controls in Blender

Use the Geometry bridge to adjust starter sliders, a nested ring’s Copy Scale or existing animation keys in Blender. Keep the original MacPoly project. The bridge creates a separate Blender project with standard Geometry Nodes modifiers. Opening the result needs no add-on or embedded script.

1. Start with the ready graphs in a saved project. Use unique, short object names. With Blender 5.3 installed in Applications, choose **File → Blender Geometry Nodes…**, leave **Starter Sliders** selected and click **Send a Copy…**. Choose a fresh file name. The commands below also work from the MacPoly source folder.
2. Open `Garden.blend` in Blender 5.3. Select the vine, cable, fence, building or scatter surface and open **Modifiers**. Adjust the **MacPoly** sliders. For example, change **Post Spacing** from 0.8 m to 0.4 m on a four-metre fence and watch the post count go from six to eleven.
3. Save as `Garden-edited.blend`. From the unchanged original project, open **File → Blender Geometry Nodes…** with the same mode, click **Bring Edits Back…** and select the edited Blender file. Choose a new MacPoly file name. Open `Garden-returned.macpoly` and adjust the same values under **Procedural Shape**.

The panel opens in **Starter Sliders** each time. For any other mode, choose the **same mode and object** on both trips. The list shows Radial Array meshes from the saved project. Their names must be unique across all objects, on one line and at most 63 UTF-8 bytes. Spaces and Unicode are supported. If an object is missing, check its graph and name, save and send a fresh copy. The bridge checks the graph and keys for the chosen mode. If a check fails, the exchange stops without switching modes or writing the destination.

| Mode | What you can change in Blender | Command-line equivalent |
| --- | --- | --- |
| Starter Sliders | Constant controls on supported starters | No mode or object flag |
| Static Nested Ring | Only Copy Scale on a Ring inside Marked Ring | `--nested-ring --object "Dial"` |
| Animated Copy Scale | Interior values of 3–8 linear Copy Scale keys on a nested ring | `--animated-scale --object "Dial"` |
| Animated Copies | Integer values of existing linear Copies keys on a stock Radial Array | `--animated-copies --object "Drum"` |

```sh
python3 Scripts/geometry_bridge.py Garden.macpoly Garden.blend
python3 Scripts/geometry_bridge.py Garden.macpoly Garden-returned.macpoly --edited Garden-edited.blend
```

The commands use Python 3, MacPoly's local MCP server and Blender in background mode. To choose programs, set `MACPOLY_CLI` and `BLENDER` to the executables. To select specific starters, add `--object "Garden Fence"` to both commands and repeat for each name. Other visible objects appear as context.

| Starter | Controls that return | Blender preview |
| --- | --- | --- |
| Radial Array | All eight controls | The original mesh repeats as editable instances. |
| Cable or Vine | Thickness, taper, leaves switch, leaf spacing, lean, seed and spiral step when available | An open path sampled every 5 cm. Compatible objects share a Blender node group with independent modifier values. Individual leaf rotations, colors and random sizes are approximate. |
| Fence along a Curve | Height, post spacing, post and rail thickness | Posts and two rails follow a single open path sampled every 5 cm. Tight bends may differ. |
| Scatter around an Object | Count, clearance, smallest and largest sizes | MacPoly supplies ordered sites with a fixed seed. Blender measures clearance to the original obstacle and places instances on the surviving sites. Count is capped at twice the original or 512, whichever is higher, up to the MacPoly limit. |
| Building | Width, depth, floors, floor height, front and side window counts, window width and height | A simplified shell with a roof and framed windows shows the changing size and layout. The original graph rebuilds the door, balconies, lighting and fine trim in MacPoly. |

### Default slider exchange

**Starter Sliders** and the default command use visible starter meshes with unmodified graphs and constant controls. The scene must support a temporary GLB export. The command prints conversion warnings for the preview. Scattering requires a separate, uniquely named obstacle and a surface that yields all candidate sites at zero clearance. Keep the seed and obstacle fixed. The bridge transfers the listed controls only. Blender edits to wiring, paths, materials, animation and object transforms stay in Blender.

**Animation in MacPoly.** Both sending and returning stop if a listed control on a selected object has MacPoly keyframes in any clip or a driver. For example, a keyed **Copies** slider would override the count brought back from Blender. The message names the object and control. Your keys and drivers stay editable. You can select other starters with `--object` or keep the animated project and send a separate MacPoly copy with constant controls. Use that same copy for the return. Unrelated animation and drivers that only read a transferred control can stay.

**Animation in Blender.** Bringing edits back stops if a transferred control has keyframes, an NLA strip, or a driver on the object or its scene. Muting the animation still leaves keys behind. Keep the animated project and make a separate Blender copy. In that copy, remove animation from the listed controls, set the constant values you want, save and try the return again. Unrelated animation can stay in the Blender file.

**Custom groups.** The default commands reject added geometry group nodes on Radial Array, Cable or Vine, Fence and Scatter. Building supports its built-in Window group. Additional or nested groups stop the exchange. The default bridge does not check every possible edit to a starter or transfer custom groups and named attributes. Choose **Static Nested Ring** or **Animated Copy Scale** for the nested ring described below. Keep the original MacPoly project.

Both commands require fresh output paths. Returning edits checks the original project revision and graph IDs, applies changes in a temporary MacPoly session, saves a new package and verifies the changed inputs after reopening. A changed source, missing modifier or duplicated procedural object stops the return. A second scene may share the same object. A separate copy carrying the same MacPoly ID is ambiguous even in another scene. Fresh exports record node connections so the return can detect rewired controls. Renaming or moving a node is fine. Older exports lack the wiring check. Send a fresh copy before relying on it.

For a worked example, run `python3 Scripts/Parity/geometry_bridge_tests.py .build/Garden-check` with a new destination. It creates the two projects in both formats, edits the modifiers in Blender, checks cable radii and compares all six instance counts with MacPoly and checks rejection of stale changes. Run `python3 Scripts/Parity/geometry_animation_tests.py .build/Garden-animation` with a fresh folder for the animation and driver checks.

### Edit a nested ring in Blender

Choose **Static Nested Ring** and one object in both directions. On the command line, use `--nested-ring` and exactly one `--object`. This profile sends just the selected object to Blender 5.3. The only value that returns is the **Copy Scale** float on the modifier. Other objects, including users of the same graph, stay in the MacPoly project.

For a working example, run `python3 Scripts/Parity/geometry_nested_tests.py .build/Ring-check` with a fresh folder. Use its `Dial/original.macpoly` as the source. From the repository root, send a new copy.

```sh
python3 Scripts/geometry_bridge.py .build/Ring-check/Dial/original.macpoly .build/Dial.blend --nested-ring --object Dial
```

Open `Dial.blend` in Blender. On **Dial → Modifiers**, change **Copy Scale** from 0.5 to 0.875 and save as `.build/Dial-edited.blend`. Inspect the evaluated mesh in Blender's Spreadsheet on the Face domain. The 24 values in `height_m` now range from −0.875 to 1.625 metres. Return the edit to a fresh file.

```sh
python3 Scripts/geometry_bridge.py .build/Ring-check/Dial/original.macpoly .build/Dial-returned.macpoly --nested-ring --object Dial --edited .build/Dial-edited.blend
```

**Supported graph.** Start with a plain MacPoly cube at its original transform and apply Radial Array. Keep the starter controls and bindings. The source can vary the number of copies, radius, sweep, start, growth, rise, scale and facing. The example constructs the following exact graph using the native tools.

1. Insert **Realize Instances** after **Spiral**. Add a **Store Value** node named **Stamp** before **Group Output**. Store `height_m` on faces with the field Position → Y. MacPoly Y becomes Blender Z.
2. Group **Axis**, **Copies**, **Face Outward**, **Spiral** and **Realize Instances** as **Ring**. Group **Ring** and **Stamp** as **Marked Ring**. Keep **Shape** and **Group Output** at the root. Both groups forward the controls.
3. Keep the native project unchanged. The bridge checks the native template and recreates both live Blender groups. Returning edits rebuilds a reference from that source and checks interfaces, links, node settings and the attribute field. MacPoly recalculates the heights from the returned scale. The bridge reopens the new package and verifies the scalar, scene and other package files before publishing it.

**Limits.** This is a static geometry preview. It excludes scene context, materials and UV transfer. Use the example’s node names, group boundaries, field program and input bindings. Canvas positions can vary. Arbitrary groups and fields, host animation, drivers reading the host, and action clips are unsupported. A changed source, ambiguous object, mesh or transform edit, changed group, renamed or retyped attribute, animation, or another changed slider stops the return. Blender labels and layout stay in Blender. Keep a separate Blender file for those edits.

**Finder previews.** Both `--nested-ring` and `--animated-scale` omit the optional root `preview.png` from the returned package to avoid a stale Finder thumbnail, even when no value changed. The app’s status message and the command-line output report the omission. The original package keeps its preview. A missing unrelated file, including a nested `preview.png`, or a symbolic link stops the return before the destination is written.

### Edit animated Copy Scale in Blender

Choose **Animated Copy Scale** and one object in both directions. On the command line, use `--animated-scale` and exactly one `--object`. The nested ring described above can have **3 to 8 existing Copy Scale keys**. Change any combination of interior key values in Blender. Keep the first and last keys fixed. The base slider stays in MacPoly. The static `--nested-ring` command still refuses animation, and `--animated-copies` is for a different control on a stock Radial Array.

For an example, run `python3 Scripts/Parity/geometry_scale_tests.py .build/Scale-check` with a fresh folder. Send its `Dial5.macpoly` to a new file.

```sh
python3 Scripts/geometry_bridge.py .build/Scale-check/Dial5.macpoly .build/Scale.blend --animated-scale --object Dial
```

In Blender 5.3, select **Dial** and open the Graph Editor. Change **Copy Scale** from 0.5 to 1.25 at frame 5 and from 0.875 to 0.375 at frame 9. Leave frames 3, 8 and 15 at 0.375, 0.75 and 0.625 respectively. Playback should give 0.8125 at frame 4 and 0.5625 at frame 8.5. At frame 5 the 24 face values of `height_m` range from −1.25 to 2 metres. Save as `.build/Scale-edited.blend`. You can save on any frame.

```sh
python3 Scripts/geometry_bridge.py .build/Scale-check/Dial5.macpoly .build/Scale-returned.macpoly --animated-scale --object Dial --edited .build/Scale-edited.blend
```

- Use one active, editable 24 fps clip of at most 100,000 frames counting both ends, within frames 0–1,048,574. The project must have a single property curve targeting the selected ring's Copy Scale, with no drivers, transform tracks, action settings or terminal key. Drivers that only read the scale also stop the transfer.
- Use strictly increasing whole frames in the clip, linear interpolation, constant extrapolation and values from 0.001 through 10. Native key values must be exactly representable as Blender Float32 values. For example, a native 0.61 would lose precision on export. If you enter 0.61 in Blender, the return uses the value Blender saved, approximately 0.6100000143.
- Keep the original action, slot, frame rate, range, time mapping, key times, endpoints, modifier, graph and other sliders. A change to the saved key count or any key time stops the entire return, even if the new count is in range. Replacing a point at the same frame is indistinguishable from editing its value. Extra curves, NLA tracks, muted curves, drivers, curve modifiers and edits to the face field stop the return. Blender labels and layout stay in Blender.
- The bridge checks scalar playback at every quarter frame to within 0.000001. It evaluates the mesh and face heights at each key and half a frame on either side of each interior key (at most 20 samples). On return it updates changed values by the original native key IDs, reopens a temporary package and checks all key IDs, times, values, the scene and other package contents before publishing. The example test compares vertices and stored heights at 11 whole frames and eight subframes. It uses an unsaved 96 fps view to sample the same native key ticks at quarter-frame times.

### Edit animated Copies in Blender

Choose **Animated Copies** and one stock Radial Array in both directions to change the **values of existing Copies keys**. On the command line, use `--animated-copies` and exactly one `--object`. For example, give an object named Drum a linear Copies curve with 4 copies at frame 1 and 10 at frame 11. Save the project and send a fresh copy.

```sh
python3 Scripts/geometry_bridge.py Drum.macpoly Drum.blend --animated-copies --object Drum
```

In Blender 5.3, select Drum and open the Graph Editor. On the MacPoly modifier's Copies curve, select the frame 11 key and change its value to 12. Keep the frame number and linear interpolation. Frame 6 now shows 8 copies instead of 7. Save as `Drum-edited.blend` and return against the unchanged original.

```sh
python3 Scripts/geometry_bridge.py Drum.macpoly Drum-returned.macpoly --animated-copies --object Drum --edited Drum-edited.blend
```

- Use one active, editable 24 fps clip within frames 0–1,048,574, with no terminal key and no extra action settings. The Blender preview allows up to 100,000 frames per clip, counting both ends. Keep the original frame range, frame rate and action slot. Copies keys use the original frame numbers. The GLB preview keeps its own sampled transform timing, which can differ for a clip starting after frame zero.
- Keep at least two distinct Copies values from 1 through 4096 on whole frames inside the clip. Only linear segments and constant extrapolation are supported. Drivers on Copies, NLA playback, curve modifiers, retiming and adding or deleting keys stop the exchange. Keep the other modifier sliders unchanged. Even the smallest change Blender can store on Radius stops the return.
- MacPoly drivers that **read** Copies can stay. When you change a key, the bridge checks native animation on every whole frame of the reopened clip if a driver reads that control. A change can cause a driver to fail between keys. For example, a driver using `1 / (12 - copies)` fails when the curve reaches 12. The return stops before writing the destination and reports the failing frame and reason. Adjust the Copies keys in Blender and try again.
- Sending and returning check the Copies curve at every whole frame. Blender and MacPoly can round differently between identical keys. For example, a change from 22 copies at frame 0 to 1 at frame 14 gives 8 copies in MacPoly and 9 in Blender at frame 9. The bridge reports the first differing frame and both counts, leaves the keys untouched and writes no destination. Adjust the values in a separate copy and retry.
- The return applies only the key values to a new MacPoly package. It checks the reopened scene and other package members before publishing. The base Copies slider, original key identities and timing, unrelated curves, attributes and transforms stay in MacPoly. Changes to Blender objects, materials or other animation are outside this profile.
