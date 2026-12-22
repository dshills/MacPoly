# MacPoly interface redesign

## Goal

An artist makes a prop, animates it and delivers it without leaving MacPoly or reading a manual. This goal explains the design and is not itself a test. The numbered requirements below are what gets checked.

The baseline for "existing" and "today" in this document is git commit `2f1a8f9`.

The design works backwards from delivery. Each question the artist has gets one place on screen, and that place never moves between stages.

| Question | Place |
| --- | --- |
| What stage of the work am I in? | Stage picker, centre of the toolbar |
| What is in my scene? | Scene panel, left |
| What am I holding? | Tool rail, left edge of the canvas |
| What am I changing: the object or its shape? | Mode switch, top left of the canvas |
| How am I looking at it? | View controls, top right of the canvas |
| What light and look does it have? | Look bar, bottom centre of the canvas |
| What are the selection's settings? | Inspector, right |
| What do I do next? | Guide line, bottom of the window |
| How do I get it out? | Preview and Export, right of the toolbar |

## Scope

The redesign covers the document window in all five workspaces (Model, Sculpt, UV & Materials, Animate, Render), the Add, Library, Materials, Lighting, Effects, Lens and Export panels, the Render Preview window, and the shared styling used by sheets.

## Implementation constraints

Pictures for UX-10 never render on the main thread, and only one renders at a time. Pictures are cached in memory for the session.

## Out of scope

File formats, the scene model, rendering output, the Model Context Protocol (MCP) and command line behaviour, keyboard shortcuts, and the names or order of existing menu commands.

## Requirements

**UX-01 Labels.** Every control in the toolbar, tool rail, mode switch and look bar shows a text label at window widths of 1440 points or more. A control that shows only an icon has a tooltip and an accessibility label. Tooltips name the shortcut that the active keymap assigns, or no shortcut.

**UX-02 Selected state.** The selected stage, tool, mode and shading are drawn as a filled accent shape with contrasting content. An open panel uses the same fill. A setting that is on without its panel being open, such as an effect, is marked with a dot and an accessibility value, never with the selected fill.

**UX-03 Toolbar.** The window uses one unified native toolbar. In order: scene panel toggle, title, Add, Library, stage picker, command search, Preview, Export, inspector toggle. The stage picker has one choice for each workspace. The order is the same in every workspace. In Render, the scene panel toggle, Add and Library are hidden and the inspector toggle shows or hides the render controls.

**UX-04 Canvas.** The viewport keeps at least 480 by 320 points at the minimum window size of 1024 by 700. Tool rail, mode switch, view controls and look bar never overlap each other at that size. In UV & Materials they cover only the 3D view and not the texture coordinate (UV) canvas.

**UX-05 Tool rail.** Shows Select, Move, Rotate and Scale. In Edit mode it adds Extrude, Inset, Bevel, Loop Cut, Soft Select and More. Snap is always last. In Sculpt mode the brushes replace the rail, so it is hidden. When height is short the rail scrolls.

**UX-06 View controls.** A compass drawn from the live camera shows where X, Y and Z point. Clicking an axis end aligns the view to that axis. Fit All, Frame Selection, projection, and shot camera sit directly below it. Shading is chosen from Wireframe, Solid, Material, Scene Light and Ray Traced, the five existing shading modes, and the current mode's name is always visible.

**UX-07 Guide line.** States what is selected at all times. Beside it, one next action, taken from the first row that applies:

| State | Next action |
| --- | --- |
| A live tool preview is open | Apply it or cancel it |
| Looking through a scene camera | Return to the free view |
| Render workspace | Set the shot, then render |
| Animate workspace, object selected | Move the playhead, pose the object, add a key |
| Animate workspace, nothing selected | Select an object to animate |
| Sculpt mode | Drag on the surface, and how to resize the brush |
| Edit mode, nothing selected | Click a point, edge or face, matching the current domain |
| Edit mode, faces selected | Extrude, Inset |
| Edit mode, edges selected | Bevel, Loop Cut |
| Edit mode, points selected | Move, Connect |
| UV & Materials workspace, mesh selected | Pick a material |
| Object mode, mesh selected | Edit its shape |
| Object mode, other object selected | Move it or change its settings in the inspector |
| Nothing selected, scene has objects | Click an object to select it, or add one |
| Empty scene | Add the first object |

 Shortcuts in it come from the active keymap. Error counts, scene totals and render progress are written as numbers with words, such as "3 objects" or "Rendering frame 4 of 48", never as codes such as "0E / 0W". A message from the app takes the place of the next action while it is present. The selection text stays. The newest message wins, and it is dismissed when the app clears it, as at the baseline.

**UX-08 Scene panel.** The panel header holds search and one filter control. Scene and view layer controls stay available in the header menu and are shown inline only when the document has more than one scene or view layer. Visibility, render and lock buttons appear on hover, on selected rows, and wherever a flag differs from its default.

**UX-09 Inspector.** Three tabs: Object, Material, Scene. Each group is a section with an icon, a title, an optional count and one disclosure control. Whether each section is open is stored in the user's preferences and a stored value always wins. With no stored value, Transform and Modifiers are open and the rest are closed. The primitive creator with exact dimensions moves to the Add panel. With nothing selected the inspector offers Add and explains selection.

**UX-10 Real pictures.** The Add panel, generators and material presets show pictures rendered by MacPoly from the actual geometry and material.  An item shows its symbol until its picture is ready, and keeps the symbol when its picture fails or Metal is unavailable. A failure does not stop the pictures after it.

**UX-11 Export.** The Export button lists destinations by purpose: game engine or web (GLB), Apple devices and augmented reality (USDZ), other 3D apps (OBJ), Blender (.blend), 3D printing (STL), image, movie, and a delivery package. Each opens the same preflight, save panel or workspace that its menu command opens today.

**UX-12 Render Preview.** The preview states which view it shows, in words, and how to change it. "Shot Camera" and "My View" are the two choices. When the main window is looking through the shot camera, both choices use the same camera, and the window says so. Without an active shot camera, including when it is deleted while selected, the preview shows My View, Shot Camera is disabled and the window says how to add one.

**UX-13 Render.** The panel leads with a choice of Image or Movie, then the shot, size and quality needed for it, then one primary button. Every other existing setting stays reachable in a labelled section below. The canvas uses the lighting of the chosen quality, so it matches the finished picture.

**UX-14 Themes.** All thirteen appearances keep working. Text on accent fills has a contrast ratio of at least 4.5:1 in each. With Reduce Transparency or Increase Contrast on, panels over the canvas have an opaque background. With Reduce Motion on, layout changes are not animated.

**UX-15 Compatibility.** Every accessibility identifier that the UI tests use stays on a control with the same function. Where this design moves or renames a control, the test changes in the same commit. No menu command, shortcut or preference key is removed.

**UX-16 First view.** Opening a saved project copies the position, direction and projection of its active shot camera into a free editor view. A project without an active shot camera is framed to fit. A new default scene keeps the angle of the last editor view and is framed to fit.

**UX-17 Surface tasks.** UV & Materials offers three tasks: Materials, Paint and Unwrap. The texture coordinate canvas shows only for Unwrap. Entering this stage from Solid or Wireframe turns Material shading on, and leaving restores the earlier shading.

**UX-18 Export losses.** Each kind of content that the chosen file cannot hold has its own checkbox in plain words, always visible without scrolling. Export stays disabled until every one is ticked.

## Acceptance criteria

1. A Debug build launched with `MACPOLY_SNAPSHOT_DIR=<folder>` and `MACPOLY_ISOLATED_DEFAULTS=1` writes one image file for each picture listed in `Sources/MacPoly/InterfaceSnapshots.swift` and exits with 0, or exits with 1 when a picture fails. Each workspace is reviewed in dark and light at 1728 by 1080, and Model and Materials also at 1024 by 700.
2. All non-UI test bundles pass, and the UI test bundle compiles.
3. The UI tests pass in a run on a free Mac.
4. A unit test checks contrast (UX-14) and guide-line content for each workspace and mode (UX-07).
