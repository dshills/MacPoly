# Artist tools: nodes, painting, sculpting, rigging and UVs

## Goal

An artist who knows Blender can do these five everyday jobs in MacPoly without going back: build shapes with geometry nodes, paint textures, sculpt, rig and pose a character, and lay out UVs. The baseline is git commit `19aabc83`.

## Shared rules

- **Check first.** Some of what a requirement asks may already exist in part, in the kernel or behind MCP only. Extend it and give it a proper place on screen. Do not build it twice.
- **Native data.** New stored data uses its own feature name in `PackageFeatures.swift` with minimum reader `1.14.0`. A package that does not use it is written byte for byte as before. Every change goes through a document command and is one undo step.
- **No silent loss.** Exporters either carry the result or name the loss, including `.blend`, GLB, FBX and USD.
- **Interface.** Controls follow `INTERFACE_SPEC.md`: plain words, a text label or a tooltip with an accessibility label, an accessibility identifier, and the shared Studio components. A setting that cannot be used says why. Direct manipulation on the canvas comes before number fields and sheets.
- **Automation.** Anything new that an artist can do is also available through MCP.
- **Limits.** Bound sizes and counts, check cancellation in long work, keep heavy work off the main thread, and leave the document unchanged on failure.
- **Responsiveness.** A brush dab or drag step on the acceptance asset for the feature takes at most 16 ms of CPU time at p95 in a Release build. Report the measured value and the asset, also when it misses.
- **Out of scope.** Changes to existing file output, shortcuts, menu names or preferences that a requirement below does not call for.

## Requirements

### NODE: geometry nodes

- **NODE-01** Curves flow through the graph as curves. Nodes: Curve Line, Curve Circle, Object Curve (an existing curve object), Resample Curve (count or length), Trim Curve, Set Curve Radius, Curve to Points, Curve to Mesh with an optional profile curve and end caps, and Mesh Edges to Curve.
- **NODE-02** Object Info and Collection Info bring another object's or collection's evaluated geometry in, in its own or relative space, as shared instances where possible. Editing or animating the source updates the result. A missing source or a dependency loop gives a clear message and leaves the mesh as it was.
- **NODE-03** Field-driven nodes: Set Position (position, offset, selection), Delete Geometry, Separate Geometry, Extrude by field, Switch, Translate, Rotate and Scale Instances, Bounding Box, Convex Hull, Triangulate, Flip Faces and Shade Smooth.
- **NODE-04** Surface lookups as fields: Nearest Surface (position, normal, distance), Raycast, and Sample Attribute from the nearest point.
- **NODE-05** Field math adds what a working graph needs: sine, cosine, power, modulo, floor, absolute, clamp, map range with smooth steps, vector dot, cross, normalize and scale, noise and Voronoi by position, and curve parameter and tangent.
- **NODE-06** A graph can expose inputs with a name, type, default and range. They appear as sliders, toggles, colors and object pickers on the object, can differ per object that uses the same graph, and can be keyed.
- **NODE-07** Starter graphs show the new nodes in use: a cable or vine along a curve, a fence or railing along a curve, and scatter on one object that avoids another.

### PAINT: texture painting

- **PAINT-01** A material can hold a stack of paint layers. Each has a name, visibility, opacity, blend mode (Normal, Multiply, Screen, Overlay, Add, Subtract, Color) and an optional painted mask. Layers can be added, filled, duplicated, reordered, merged down, flattened and removed.
- **PAINT-02** A layer can paint color, roughness, metalness and height together in one stroke, each switched on or off with its own value. Height shows as bumps through the normal map.
- **PAINT-03** The flattened result is written to ordinary texture maps, so every renderer and exporter that carries maps shows it. Layers stay editable after save and reopen. Removing all layers restores the original maps exactly.
- **PAINT-04** Brushes can use a picture as tip or as color, with spacing, scatter, rotation along the stroke and pressure. Several tips are built in and are generated, not downloaded.
- **PAINT-05** A picture can be placed over the canvas, moved, scaled and turned, then painted through onto the surface from the current view.
- **PAINT-06** Fill works on the whole object, the selected faces, a UV island, or a connected area of similar color. Linear and radial gradients are drawn by dragging on the object. Smear, Blur and Clone work across UV seams.
- **PAINT-07** Brush size is measured on the screen or in the scene, so a stroke keeps its width where UV pieces differ in scale. Strokes cross UV seams without gaps and can mirror left to right.

### SCULPT: sculpting

- **SCULPT-01** Artists paint face sets directly on the surface, each shown in its own color. They can start from the mask, from connected parts, from UV cuts or from sharp edges, and can grow, shrink, hide, isolate and show all.
- **SCULPT-02** Brushes can stay inside a face set, a connected part, or open borders, and can protect cavities or edges automatically.
- **SCULPT-03** Any deforming brush accepts a grayscale stamp from a picture or a built-in generated set (pores, cracks, scales, fabric, rock, skin), with drag-to-place, rolling along the stroke and random turns.
- **SCULPT-04** New brushes: Layer, Blob, Fill, Nudge, Slide Relax, Multi-plane Scrape, and Pose, which bends a limb around a pivot found from the shape or the face set.
- **SCULPT-05** Mask tools: lasso and box mask, grow, shrink, blur, sharpen, and mask by cavity. The masked part can become a new closed object of a chosen thickness.
- **SCULPT-06** Lasso and box trim cut away or fill part of the sculpt in the current view and leave a closed mesh.
- **SCULPT-07** All of it works on triangle, dynamic detail and multiresolution sculpts, or says why a tool cannot be used there. Strokes honour symmetry.

### RIG: character rigging and posing

- **RIG-01** Automatic weights follow the shape, not only the distance to a bone, so that one leg does not pull the other. They work on meshes that are open or made of several parts, and name any vertex they could not solve. The existing method stays available, and existing bindings do not change.
- **RIG-02** Weight tools: mirror left to right by bone name and position, smooth, sharpen, limit the number of bones, clean, and gradient. Painting works by dragging on the canvas with a live color overlay, with mirror and lock.
- **RIG-03** In Pose mode, bones are clicked and turned directly on the canvas with the Move, Rotate and Scale tools, several at once. Dragging the end of an IK chain solves it live. Posing works with auto key.
- **RIG-04** Copy, paste and paste mirrored a pose, reset a bone or all bones, blend toward a library pose with a slider, and set the in-between of two keys.
- **RIG-05** A Spline IK constraint makes a chain follow a curve object, with stable twist and optional stretch, for tails, ropes and spines. Bones also gain Damped Track, Limit Rotation, Copy Rotation from another bone, and Stretch To.
- **RIG-06** Motion trails show the path of selected objects and bones over a frame range, with key positions marked. Ghosts show nearby poses. Neither appears in renders or exports.
- **RIG-07** A ready human rig can be placed inside a mesh by dragging markers for hips, spine, neck, shoulders, elbows, wrists, knees and ankles, mirrored left to right. It then creates bones, IK and weights in one undo step.
- **RIG-08** Exports carry the evaluated motion as today: baked to keys in GLB and FBX. Constraints that `.blend` cannot store are named.

### UV: UV editing

- **UV-01** On the UV canvas, points, edges, faces and pieces are selected by click, box and lasso, and moved, turned and scaled by dragging with the same tools and keys as on the 3D canvas, with exact numbers, live preview and snapping to pixels, points and the grid.
- **UV-02** Rip pieces apart, stitch and weld them back, split off the selected faces, and see which edges belong together.
- **UV-03** Relax reduces stretching by brush or for the selection, and keeps pins and borders. A stretch overlay shows angle or area distortion.
- **UV-04** Live Unfold updates the unwrap while pins are dragged.
- **UV-05** Straighten a selected strip or grid of quads to a rectangle and follow it through connected quads. Align and distribute pieces, and turn a piece to its longest edge or to the world up direction.
- **UV-06** Packing can turn pieces, pack only the selection, fill a box or a UDIM tile, keep pinned pieces, and keep or equalize scale. It fills at least as much of the tile as the baseline on every bundled example.
- **UV-07** Copy UVs to objects with the same topology, place matching pieces on top of each other, and save the layout as a picture.
- **UV-08** Edits keep other UV maps, pins, marks and materials. Meshes that share data say so before they change together.

## Acceptance

1. Unit tests cover each requirement that can be tested without the screen, including a failure case for each.
2. All non-UI test bundles pass on the combined branch, and the UI test bundle compiles.
3. Off-screen interface pictures of each new control are reviewed in dark and light.
4. All bundled examples still render the same pixels as at the baseline with the raster renderer, and vary no more than the baseline does with the path tracer.
5. One combined project uses all five features, survives save and reopen, renders, and exports.
6. UI tests for the new tools run on a free Mac.
