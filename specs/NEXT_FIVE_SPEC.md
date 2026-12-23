# Next five functional additions

## Goal

An artist makes a prop, animates it and delivers it from MacPoly without needing Blender. Each addition removes a place where that work stops today. The baseline is git commit `33778112`.

## Shared rules

- **Native data.** New stored data uses its own feature name in `PackageFeatures.swift` with minimum reader `1.13.0`. A package that does not use it is written byte for byte as before. Every change goes through a document command and is one undo step.
- **No silent loss.** Exporters either carry the result or name the loss. Importers list what they left out.
- **Interface.** Controls follow `INTERFACE_SPEC.md`: plain words, a text label or a tooltip with an accessibility label, an accessibility identifier, and the shared Studio components. A setting that cannot be used says why.
- **Automation.** Anything new that an artist can do is also available through MCP, and through the command line where a matching command family exists.
- **Limits.** Input from files is untrusted. Bound sizes and counts, check cancellation in long work, and leave the document unchanged on failure.
- **Out of scope.** Changes to existing file output, shortcuts, menu names or preferences that a requirement below does not call for.

## Requirements

### REF: reference pictures and drag and drop

- **REF-01** An artist can add a PNG, JPEG, HEIC or TIFF picture as a reference. It is stored in the package and survives save, reopen, undo and duplicate.
- **REF-02** A reference has a position, rotation, real-world size, opacity, flip, visibility and lock. It can face front, back, left, right, top or bottom, or take the current view. It can be drawn behind the model or in place in depth, and shown only when looking straight at it.
- **REF-03** A reference can be scaled by marking two points on it and typing the real distance between them.
- **REF-04** References never appear in renders, the shot camera's output, exports, print checks or scene bounds. A locked reference cannot be picked in the viewport.
- **REF-05** Dropping files on the window works from Finder. A picture offers Reference, or a material's base color when dropped on a mesh. A model file opens the same import path and review as its menu command. A `.macpoly` project opens as a document. Unsupported files are refused with a reason. Several files can be dropped together.

### IMP: open more files

- **IMP-01** FBX import, binary 7.3 to 7.7, reads hierarchy, pivots, axis and unit settings, meshes with normals, UV sets and vertex colors, and materials with embedded or approved local textures.
- **IMP-02** FBX import reads skeletons, skin weights (four strongest, normalized), shape keys, and each animation stack as a clip.
- **IMP-03** An FBX written by MacPoly reopens with the same names, hierarchy, materials, skeleton and clips. Sampled vertex positions match within 1 mm on the game asset fixtures.
- **IMP-04** FBX files written by Blender import with matching positions, checked at several frames.
- **IMP-05** USDZ and USDC files with a binary layer import through the ordinary import commands and through drag and drop. Every bundled `.usdz` example reopens. When the system converter is missing, the message says what to do.
- **IMP-06** Importing adds to the current scene in one undo step, or opens as a new document, as GLB import does. Static-only import stays available.

### CUT: cut and bevel anywhere

- **CUT-01** A Knife tool in Edit mode cuts along points the artist clicks on edges, vertices and inside faces, across as many connected faces as the line crosses in the current view. The path previews live. Return applies, Escape cancels, Delete removes the last point.
- **CUT-02** Cuts can snap to edge midpoints and vertices, close into a loop, and optionally go through to the hidden side.
- **CUT-03** Bevel accepts a vertex where four or more selected edges meet, and selected edges that end on an open border.
- **CUT-04** Both keep the mesh valid, without cracks, T-junctions or flipped faces. They keep materials, all UV maps, colors, sharp marks, creases and seams on surviving elements. Bevels that worked at the baseline give the same result.
- **CUT-05** When a cut or width is impossible, nothing changes and the message names where and why, with the largest width that works for a bevel.

### CRV: bend and repeat along a curve

- **CRV-01** A Curve modifier wraps a mesh along an existing curve object, on a chosen axis, with offset, roll, and optional stretch to the curve's length.
- **CRV-02** The Array modifier gains a mode that spaces copies along a curve, by count, by distance, or fitted to the whole length, with copies turned to follow it. Existing arrays are unchanged.
- **CRV-03** Orientation is stable along the curve, without sudden twists, and a closed curve joins without a visible twist or a doubled copy.
- **CRV-04** Editing or animating the curve updates the result. A missing, looping or degenerate target gives a clear message and leaves the mesh as it was.
- **CRV-05** The result renders, exports, applies through the stack and survives save and reopen.

### WEAR: wear and dirt

- **WEAR-01** With one action, an artist adds worn edges, crevice dirt, or both to a mesh. The masks come from the object's own evaluated shape: convex edges for wear, enclosed areas for dirt.
- **WEAR-02** Controls: amount, width, breakup and color for each, roughness and metalness for worn areas, a seed, and starting presets for painted metal, bare metal, wood, stone and plastic.
- **WEAR-03** It stays editable and removable. Removing it restores the original material exactly. Another object that shares the material does not change unless the artist chooses that.
- **WEAR-04** The result is ordinary texture maps, so every renderer and exporter that carries maps shows it.
- **WEAR-05** A mesh without usable UVs gets an offer to unwrap first. When the shape changes afterwards, the section says the wear is out of date and offers an update.
- **WEAR-06** Baking runs off the main thread, shows progress, can be cancelled, and gives the same pixels for the same input.

## Acceptance

1. Unit tests cover each requirement that can be tested without the screen, including a failure case for each.
2. All non-UI test bundles pass on the combined branch, and the UI test bundle compiles.
3. Off-screen interface pictures of each new control are reviewed in dark and light.
4. All bundled examples still render the same pixels as at the baseline.
5. Independent readers check exchanged files where they are installed: Blender for FBX, Blender or `usdchecker` for USD.
6. UI tests for the new tools run on a free Mac.
