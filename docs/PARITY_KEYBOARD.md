# Keyboard routes and accessibility checks

These are instructions for a Q33 walkthrough. They describe the intended routes. Keyboard focus, VoiceOver speech and task completion still require observation on the candidate app.

## Getting around

Enable Keyboard navigation in macOS Keyboard settings. Use Tab and Shift-Tab between controls, Space to activate a button, and the arrow keys in a list. In the 3D viewport, plain Tab changes edit mode and Shift-Tab toggles snapping. Use **Option-Tab** or **Option-Shift-Tab** to leave that viewport without changing these settings. Finish or cancel any active preview first. Enlarge the window if it has hidden a lower pane to keep space for the viewport.

### Animation

1. Open Animate with a clip that contains keys. **Keyframes…** or **Command-Option-K** opens the same browser from the Dope Sheet or Value Curves. Opening it pauses playback. Pick a track, then select keys with the arrow keys. Shift extends the selection within that track.
2. **Select and Go** places the playhead at the nearest whole frame of the earliest selected key. The keys stay selected for the timeline actions. Motion on a fractional frame retains its underlying tick.
3. **Edit Selected…** (Command-Option-E in the browser) accepts a signed whole-frame offset. For one key you can also edit values, interpolation and cubic slopes. Use a decimal point for fractions. Quaternion fields are X, Y, Z and W. Choose Step or Linear for rotations. For cubic slopes, leave the whole column blank for zero or supply one value per component.
4. Deliberately offset a key onto an unselected neighbor. Check the error and correct the offset. Apply should produce one undoable command. Verify Undo restores the original time, value, tangent and interpolation. Repeat and press Escape to discard the edit. Escape again closes the browser.
5. In **Actions**, choose **Motion path** with an object selected. Step through the frame and world X, Y, Z readout accompanying the plot. This is a sampled path, so longer clips can skip frames.

### Geometry and shader nodes

1. Open **Nodes** and a graph. **Node List** or **Command-Option-L** switches a geometry or legacy shader canvas to an ordered list. Typed material programs retain their own editor.
2. Choose a node and inspect its incoming and outgoing links. Move to an output button, activate it and choose another node from the list. Activate a destination input to connect. Escape cancels a pending connection. Activating a connected input with no pending wire disconnects it.
3. Try a cycle and check the diagnostic. Verify the prior graph remains usable. Open **Move Node…**, type X and Y, then Cancel. Repeat and Move. Verify the numeric position on the canvas and undo the edit.

### Tracking and video

- In **Render → Finishing → Track and stabilize…**, open a plate. In Plate view choose **Add at Pixel…**. Enter X and Y from the upper left. The first pixel center is 0.5, 0.5. Select the marker, check its frame, coordinates and confidence, then use **Set Sample…** to correct that loaded frame.
- Choose **Draw Key** and use **Add Point at Pixel…** three or more times. Check the count and last point. Escape in coordinate entry cancels that entry. In the mask controls it discards the unfinished polygon. During a tracking job Escape requests Stop. **Save Tracks** commits the tracking draft. Closing discards unsaved draft edits.
- In **Render → Finishing → Edit video and audio…**, add a color plate, select its strip and enter a zero-based sequence frame. Tab to a numeric parameter and its key button. Set a key, verify its count and try a frame outside the strip. Escape requests cancellation during export. Otherwise Cancel discards the sheet draft. **Apply to document** saves the timeline to the document. External files already saved or exported are separate.

## What to record

Repeat the routes keyboard-only, then with VoiceOver. Verify speech for control names, selection, values, errors and cancellation. Record focus after opening, selection changes, validation errors, sheet dismissal and return from a file panel. Repeat with a second document, high contrast, reduced motion and a smaller display. Confirm the other document keeps its own selection and history. Test mouse, trackpad and pressure tablet separately. Log candidate identity, OS, hardware, settings, task times, corrections, intervention, failures, recovery and evidence locations under [Q33](../specs/BLENDER_PARITY_ACCEPTANCE.md). Never mark a walk successful from control identifiers or compilation.

The automated KeyframeAdjustmentTests cover reducer behavior, numeric rejection, stable IDs, fractional timing, collisions, multiple selection and the inverse snapshot. They do not test UI event delivery. The two pane shortcuts are fixed. The browser selects one track at a time. The graph list describes links and exposes the existing parameter controls. It does not describe an arbitrary visual composition, texture preview, audio waveform or tracked footage. Shortcut customization, other workspaces, assistive input, focus across physical displays and the artist cohorts need separate coverage.

## Local AppKit smoke

Build the **MacPoly** app in Debug, then run `python3 Scripts/Parity/keyboard.py` from the project root. Set `MACPOLY_DERIVED_DATA` or pass `--derived-data` if your build is elsewhere. The runner links a temporary executable from the Debug app objects, replacing only the normal application entry point. Run it in a logged-in macOS session. It needs no UI automation, Accessibility trust, global keyboard events or changes to user settings.

This smoke mounts the keyframe browser and graph editor directly in unordered, transparent AppKit panels. It focuses the native lists locally and checks their accessibility roles, row counts and selected rows. It also checks offset-field focus, typed input, Escape, invalid offsets, Apply and Undo, separate editors, Shift selection, and the graph list shortcut. The test reads the native field editor role. It does not verify SwiftUI label speech, menu routing, presenting a sheet, traversal with Tab, or hardware input. These remain manual walk items.

### Additional studio checks

The in-process runner also opens the simulation cache, collection batch and exchange panels without activating the host. It opens Info & Reports, sends Return to **Add Pass** in the shader panel, confirms the named output and the corresponding operation in the session log, then undoes the edit. A second Return applies a drawing from Drawing Studio. Its undo restores the original state in one step. The test verifies that an independent editor has no corresponding operation or undo entry. No file chooser, system event, clipboard or voice feedback is involved. Import, batch publication and bake controls still need hands-on testing.

## Split and rejoin a workspace

Use **View → Split Area Right** or **Split Area Below**, or search for those commands. One new area opens empty. Choose Outliner, Properties or Operations in its header. The Outliner and Properties edit the same document as the main viewport. Operations shows this session’s history. Use Info & Reports for filtering and replay.

Drag the divider, use its accessibility adjustment or choose Smaller or Larger in the options menu. Moving the area between the right and bottom edges keeps its editor. Each direction remembers its own size for this window. Join Area removes the extra panel and requests keyboard focus in the Metal viewport. A fresh split starts empty. Viewport Only temporarily hides the area. If the window cannot fit both the minimum canvas and the auxiliary area, the area returns when space allows. A very narrow UV workspace can require moving the area below.

The in-process test switches from Empty to Outliner, places the insertion point in Search, joins the area and checks the actual AppKit first responder. The other editor and both document histories stay unchanged. Tests also cover resizing, minimums, temporary collapse and direction changes. This implementation supports one extra area. Arbitrary nesting, layout persistence across restarts and independent viewport cameras remain open.

Run `blender -b --factory-startup --disable-autoexec --python-exit-code 1 --python Scripts/Parity/areas.py -- areas.json` in a disposable session. Blender 5.3.0 and 5.3.1 each exposed EMPTY but left VIEW_3D unchanged on direct assignment. Splitting the view added one area and replacing its editor yielded VIEW_3D and OUTLINER. The native blank area is an explicit choice before editor replacement. The background comparison does not test pointer interaction or focus.

### Project Settings

The offscreen keyboard probe creates a disposable project and hosts the settings sheet. It selects the project name field, types a replacement and verifies that the active project keeps the previous value until Command-S. It then waits for the save, opens the file independently and checks for the edited name. The other session has no active project and the scene has no new undo entry. Folder selection, full-window menu routing and VoiceOver remain manual checks.
