# Inspecting a Blender project's material assignments

Use **File → Inspect Blender Project…** or drop a Blender file into a MacPoly window. Read the conversion losses above the resource list. The list shows up to 1,000 resources. The warnings include affected objects, meshes, one-based slot numbers, DATA or OBJECT links and available material names. A DATA slot reads from the mesh. An OBJECT override belongs to the individual object. Two slots can look identical until someone repaints the mesh.

- **Cancel** leaves the open document and the Blender file unchanged.
- **Convert to MacPoly…** lets you authorize a library folder before saving a new package. **Continue Without Libraries** leaves linked materials unavailable and can leave empty slots. Keep the original file and its library.
- **Save Blender Copy…** edits the source format in a separate file. See [Blender exchange](PARITY_BLEND.md) for supported edits and relative links.

## Automation coverage

Run `macpoly blend inspect Library.blend` to read the inventory, including `conversionLosses` and `sourceSHA256`. The CLI can convert a reviewed file with `macpoly blend convert Library.blend Converted.macpoly --accept-losses`. Omit the approval flag when checking refusal. With known losses, conversion exits with code 4 and leaves no package.

The same inspection works through MCP and scripting. Both return the CLI inventory, including the complete list of resources and editable controls. Neither runs embedded code, opens linked libraries, imports objects or writes a copy. Check `sourceSHA256` when comparing reports for a file that might have changed.

| Route | Inspect the source |
| --- | --- |
| Native | **File → Inspect Blender Project…** and select `Library.blend` |
| MCP | Find `inspect_blend` with `tools_find`. Call it with `{"path":"/path/to/Library.blend"}` |
| Python | `scene.tools.inspect_blend(path="Library.blend").result` |

A script needs `tools.run` and access to the folder containing the source. Relative paths start beside the script. Confined scripts cannot use this file tool. A CLI script can inspect in preview mode with `--allow tools.run --files /path/to/folder --preview`.

```python
import macpoly

with macpoly.script("Check linked materials", needs=["tools.run"]) as scene:
    report = scene.tools.inspect_blend(path="Library.blend").result
    for warning in report["conversionLosses"]:
        print(warning)
```

## Principled materials with scalar groups

Use **File → Inspect Blender Project… → Convert to MacPoly…**, MCP `convert_blend` or Python `scene.tools.convert_blend`. Review the material warnings before accepting losses. A static Value node inside a reusable group can drive Roughness, Metallic or Alpha. An ordinary brass surface keeps that group editable. The Principled Alpha input controls coverage independently of the color swatch's alpha.

A four-input material graph would reset a nondefault IOR, transmission, emission, anisotropy or subsurface weight. In those cases the warning names the material and conversion copies the group's scalar into the editable material instead. Muted or animated groups and mismatched group outputs stay in Blender. Unsupported linked inputs such as a driven IOR are reported separately.

Conversion follows the active Material Output even when other outputs have connected surfaces. If its Surface is disconnected or its link is muted, conversion reports the loss and uses the viewport factors. Different render targets, such as All and Cycles, can select different outputs. Conversion reports that ambiguity and keeps the viewport factors. A single Cycles target still transfers its supported surface.

The following CPU check creates and reopens sixteen materials in Blender, compares eight sets of constant inputs against exact values, and checks the warnings, approval gate and saved packages through the CLI, MCP and Python. It does not render the materials.

```sh
python3 -B Scripts/Parity/production_material.py \
  --products .build/DerivedData/Build/Products/Debug --output .build/principled.json
```

## Scene Time Stretching

In **File → Inspect Blender Project…**, MCP `inspect_blend` or Python `scene.tools.inspect_blend`, look for the scene name and Blender’s **Old** and **New** settings in the conversion losses. The inspection controls still show the original key times for source-copy edits. The conversion routes below use the same timing rules after approval.

Blender evaluates an action at the display frame multiplied by Old divided by New. Conversion moves key times and Bézier handles to display frames. The frame range and FPS stay unchanged. A scene starting at frame 4 with Old 100 and New 200 evaluates the source at frame 2. The frame range does not shift the origin. A supported Hold strip is expanded before the scene timing is applied.

Time Stretching requires one scene, a saved playback rate exactly equal to Old divided by New, and an integral 1–120 fps rate with whole native ticks per frame. The display range must stay within 0–1048574. Conversion checks the actual retimed keys for range and tick precision.

If timing cannot be preserved, work in a separate Blender copy. Bake the evaluated motion onto the display timeline with equal Old and New values, verify the motion at intermediate frames and inspect again. Changing Old or New without compensating the keys changes playback.

The shared-slot and inspection probes use `HalfSpeed.blend` and `InexactSpeed.blend`. Both start at frame 4, end at 16 and use 25 fps. Blender reopens each at frame 4.25. The probes check 49 quarter-frame positions. Half speed moves the two keys from source frames 0.5 and 32.5 to display frames 1 and 65. The second file uses 100 divided by 300, which Blender rounds in the stored rate. Approval still returns CLI code 4 and creates no converted package.

### Editing a stretched Nothing strip

Blender 5.3 files can retain one enabled **Replace** strip with **Nothing** extrapolation, whole repeats and optional reverse playback. Use a single unparented animated object with all three location axes keyed together, linear interpolation and the full action range. The source keys, their positions within the display cycle, and the strip edges must land on exact ticks. The display edges and adjusted scale must also fit Blender’s single-precision fields exactly. Bake fades, blended layers, animated strip controls, constraints and pose channels first. Remove muted groups from the assigned action in a Blender copy. Conversion refuses a segment if rounding its source time by half a tick could move the object by 0.00001 m or more. This support applies to original Blender files. Compact exports already use display time and keep their authored rest pose.

In **File → Inspect Blender Project…**, review the timing warning and convert to a new project. In **Timeline → Strips**, drag the end of the strip to keep two cycles. MCP `inspect_blend` and `convert_blend` and Python `scene.tools.inspect_blend` and `scene.tools.convert_blend` use the same review and conversion rules. On the converted project, get the strip ID with `animation_strips` using `operation="inspect"`. Use `operation="trim"`, `edge="end"`, `frame=55` and `strips=[id]` through that MCP tool or `scene.tools.animation_strips` in Python.

The carriage example uses Old 100, New 200, a scale of 1.5 and three cycles of source frames 1–9. Its Blender strip spans 3.5–39.5 in scene time. Conversion keeps the source keys at 1, 3, 7 and 9 and places the strip at display frames 7–79. Trimming at 55 retains two cycles. After 55 the carriage returns to zero location.

Run `python3 -B Scripts/Parity/production_motion.py --output .build/production-motion.json` after building the Debug CLI. The probe uses a disposable Blender process and checks 333 quarter-frame positions per stage against both reopened Blender scenes and an independent rational timing model. It compares the initial conversion, saved MCP and Python edits and the editable compact round trip. It also checks fast reverse playback, 1.5× playback, an unchanged-speed control, enabled and muted groups, a scaled parent and a pair of slopes on opposite sides of the precision limit.

## Multiplying location layers

In a Blender NLA stack with **Nothing** extrapolation, **Multiply** applies a factor along each location axis. When converting the axis system, MacPoly changes the sign of the base location along Blender Y. It preserves the sign of the factor applied to that axis. For example, at frame 5.25 the carriage position (3.25, 6.5, −3.25) multiplied by (2, 3, 4) gives (6.5, 19.5, −13) in Blender coordinates.

If one Blender action supplies both positions and factors, duplicate it in Blender and assign the copy to the Multiply strip. Conversion refuses this combination because a single editable native curve cannot represent both axis conventions. Sharing a source between **Replace** and **Add** still works. Existing MacPoly compact files retain their native convention.

Reconvert from the original through **File → Inspect Blender Project… → Convert to MacPoly…**, MCP `convert_blend` or Python `scene.tools.convert_blend`. The production motion probe checks all four blend modes, two-frame fades, signed factors and shared actions over 49 quarter-frame samples, including editable compact round trips.

## Muted groups on Blender NLA strips

Blender 5.3 skips a muted group on an NLA strip even when each F-curve in the group is enabled. Converting **Hold** or **Nothing** strips with such curves in the assigned action slot would introduce motion. Conversion refuses these strips even with loss approval. Bake the intended motion in a Blender copy before converting. A muted group in an unused slot does not block conversion.

The production motion probe above checks 49 quarter-frame positions per case for unstretched location animation. It exercises the CLI, MCP `convert_blend` and Python `scene.tools.convert_blend` and checks that refusal leaves no package. With a muted group, the two strips keep the saved location (2, −3, 4) at frame 5.25. Enabled strips reach (3.25, 6.5, −3.25). A directly assigned action still plays in Blender with the group muted and reaches (5.25, 10.5, −5.25). MacPoly preserves that direct action.

## Location outside a Nothing strip

Blender 5.3 returns each keyed location axis to zero when no NLA strip contributes. Saving inside a strip stores the evaluated location on the object. Conversion restores the zero base for supported Blender object stacks with all three location axes keyed together. Static scale and rotation stay intact. Compact MacPoly files retain their authored rest transform. Bone animation is unchanged.

The inspection probes reopen `RestInside` and `RestAdd` at frame 4.25 and `RestOutside` at 1.25. They check 61 quarter-frame positions across frames 1–16 for strips spanning frames 3–15. `RestPartial` keys only X, leaving Y and Z at their authored values. Conversion refuses that partial stack and creates no package.

## Where two Nothing strips meet

When one strip ends on the frame another begins in the same Blender NLA track, Blender 5.3 evaluates the ending strip at that frame. The next strip takes over immediately afterward. Conversion preserves this choice for tracks with a shared endpoint. The rule stays with that layer when reopening the MacPoly project or saving and reopening an editable compact Blender file. Native layers and older MacPoly projects keep their existing rule that the starting strip wins. Reconvert from the original Blender file to correct a previously imported join.

The `JoinReplace`, `JoinAdd` and `JoinFade` probes use the same linear action twice on frames 3–11 and 11–19. At frame 11, X is 9 in all three cases. At 11.25, X is 1.25 for Replace and Add, and 0.3125 with the incoming one-frame fade. Use **File → Inspect Blender Project… → Convert to MacPoly…**, MCP `convert_blend` or Python `scene.tools.convert_blend` with the same source and approval as above.

**Split at Playhead** snaps a repeating strip to a cycle boundary. If the ending strip would play a different source time at that boundary, MacPoly refuses the whole selection. Leave the repeat intact or bake the motion first. The same check applies to MCP `animation_strips` with operation `split` and Python `scene.tools.animation_strips(operation="split", strips=ids, frame=frame)`.

## When a repeat restarts

A repeat inside a single Nothing strip restarts at the first source pose. Its final frame keeps the last pose. For example, `Repeat29` plays frames 1–5 twice over 1–9 at 29 fps. X at frames 1, 5 and 9 is 1, 1 and 5. In `Repeat29Reverse` the values are 5, 5 and 1. The `Repeat24` control uses the same forward motion at 24 fps.

For rates with fractional ticks per frame or repeats whose start or cycle length falls between ticks, conversion saves the original frame rate on repeating strips whose start, end and cycle length fall exactly on quarter frames. It multiplies the action span by the scale at Blender’s single precision and requires the repeated duration to match the saved bounds exactly. MacPoly rounds each restart once on that clock. A change to the scene rate leaves these absolute times intact. Moving an edge or a cycle off the quarter-frame grid uses the usual tick timing. Restore the original frame rate or bake before exporting editable strips at another rate. Reconvert older projects from Blender to recover the original repeat clock.

The `Scale29` probe plays an action from frame 1 to 6 at scale 0.8. Blender stores the scale as approximately 0.800000012 and computes a four-frame cycle. X restarts at 1 on frame 5. The `Quarter29Reverse` probe runs backward from frame 1.25 through 8.75, repeating after 3.75 frames. X restarts at 6 on frame 5. Both probes check the original poses and converted strip timing through the inspection and conversion routes above.

Whole frames fit the native clock at 32, 64 and 96 fps, but a quarter frame can fall between ticks. `Repeat32` and `Repeat64` check three cycles. `Repeat96Reverse` checks seven reverse cycles. At 96 fps the starting frame 1.75 lands halfway between ticks 505312 and 505313. MacPoly rounds to the even tick, 505312, and rounds each subsequent boundary independently. A neighbouring strip ending there uses the same tick. Negative display starts remain unsupported for these strips.

The Strips panel, MCP `animation_strips` and Python `scene.tools.animation_strips` use the imported timing for the selected strip. When positioning a cut or edge exactly on an imported boundary, specify its absolute frame. This rule leaves durations, unrelated keys, source clip settings and custom frame rates unchanged.

Trim snaps a repeating strip to whole cycles on its original clock, including when you extend it. For example, trimming the start of `Repeat64` to frame 4 snaps to frame 4.5 and keeps the restart at frame 8.

## Delta transforms

The review names any local object whose delta location, active delta rotation or delta scale blocks conversion. Approving losses cannot bake a transform. In a separate Blender copy, bake the affected object's deltas into its ordinary transforms, reset the deltas to neutral and check its world position and orientation. Save and inspect the copy again. Check animated objects across the timeline.

The rotation mode determines which stored delta matters. For example, a half turn about Z stored as a delta quaternion reverses the local X axis in Quaternion mode. The same value has no effect in XYZ Euler mode. The inspector ignores dormant static rotation channels.

An assigned action can contain delta keys even when the saved frame looks neutral. For direct object actions and single enabled Replace strips with Hold or Nothing extrapolation, the review names the object and the keyed property, such as `delta_rotation_quaternion`. An unused slot in the same action does not count. The converter rejects keyed deltas even if the current rotation mode ignores them. Bake active motion and remove unused delta curves from the assigned slot in your Blender copy.

Muted F-curves still block conversion. The review identifies them separately so you can remove the muted curves in a copy and keep the original for editing. A property with both enabled and muted components gets both warnings. A muted strip or track gets the general NLA refusal without attributing motion to its keys.

The named review covers actions with a single keyframe data block. Actions with multiple keyframe data blocks and layered NLA retain the general animation warning.

## Recovering linked materials

Review the inventory before approving the losses. The [conversion guide](PARITY_BLEND.md#inspect-convert-or-edit-an-existing-file) covers the native dialog, MCP `convert_blend`, Python `scene.tools.convert_blend` and the CLI. For `Library.blend` linked to `//Palette.blend` in the same folder, grant access only to that folder. This command saves a new package with the supported material values.

```sh
macpoly blend convert Library.blend Converted.macpoly --accept-losses --library-root .
```

The CLI, MCP and Python return the original inventory, including warnings for conversion without library access. Open the new package to check what was recovered. Static material values become local copies. Changes to the Blender library no longer update them. A requested library that cannot be read stops conversion.

Conversion writes a separate package. Undo in the original scene does not remove the copy. A script needs `tools.run` and folder grants for the source, destination and library. Preview and confined scripts cannot convert. For example, run `macpoly script run convert.py --allow tools.run --files /work --output /work/Session.macpoly` with the script in `/work`. Give the script session output and the converted package different fresh names. The separate `export_blend` tool reviews the current native scene for [export](PARITY_BLEND.md#save-a-new-blender-scene).

## Disposable AppKit check

Build the tracked MacPoly scheme in Debug for Apple silicon. Run the check from the repository root with Blender 5.3 installed.

```sh
xcodebuild -project MacPoly.xcodeproj -scheme MacPoly -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/.build/DerivedData" -jobs 2 build
python3 -B Scripts/Parity/blend_inspect.py
```

Use `--derived-data` to select a different Debug build and `--blender` to select the Blender executable. The probe builds a temporary executable from the app's Debug objects with its own entry point. It uses private preferences and recovery data, disables the Metal viewport and prohibits activation. The native inspection subprocess has a 30-second timeout.

The probe generates [the shared-slot fixture](PARITY_BLEND.md#editing-a-shared-material-after-export) in a temporary folder. It checks the native review against the complete CLI warning list and compares the full MCP and Python inventories to the CLI. It runs with the library present and again with it offline. It checks discovery, refusal of a truncated file and conversion settings, and refusal when either the tool permission or the folder grant is missing. Both runs must identify Green in Left's first mesh slot and Border and Green in Right's second and fourth object slots. The four conversion routes must preserve all six explicit object overrides, including the empty ones, in each saved package. The CLI must refuse unapproved conversion.

Only inside the disposable process, the probe intercepts `NSAlert.runModal()` during `StudioWindowController.inspectBlend`. It captures the controller's read-only text and returns the response for the Cancel button. The check covers document contents, revision, selection, undo count, edited state and file integrity. The probe calls the native conversion controller separately with scripted review, folder and destination choices. It checks Cancel at the library decision and folder picker, skipping libraries then cancelling at the destination, and an approved save. It does not display windows or click physical buttons.

With Blender 5.3.0, both native reviews matched the three CLI warnings in order. The earlier warning about changed slot links disappeared. The four conversion routes preserved all six explicit overrides. The complete inventories from stdio MCP and the Python binding matched the CLI in both library states. Both Cancel responses left the document and files unchanged, and the probe observed no activation or new package.

The conversion check requires all four routes to refuse a missing requested library and an existing destination. It also checks loss refusal, tool discovery, missing script grants, preview refusal and source integrity. Each approved package must pass `macpoly validate` and preserve one shared mesh. The six-face fixture must contain exactly three materials. The expected linear RGBA values are Green (0.125, 0.5, 0.25, 1), Border (0.5, 0.125, 0.75, 1) and Local (0.5, 0.25, 0.125, 1).

| Object | Slot 1 | Slot 2 | Slot 3 | Slot 4 | Slot 5 | Slot 6 |
| --- | --- | --- | --- | --- | --- | --- |
| Left | Green | Local | Empty | Empty | Local | Empty |
| Right | Empty | Border | Empty | Green | Empty | Local |

The probe repeats inspection, refusal and conversion on a second fixture. Both objects override the DATA default on mesh Mask. Inspection should warn once about the hidden Green in slot 1. All four routes must keep the two Green materials distinct. Left uses the local value (0.125, 0.25, 0.875, 1), Right has an explicit empty override and the underlying mesh uses the authorized library value (0.125, 0.5, 0.25, 1). The [shared-slot probe](PARITY_BLEND.md#editing-a-shared-material-after-export) separately switches Left to DATA in Blender and reopens the saved edit.

The animated panel combines the six shared slots with [custom split normals](PARITY_BLEND.md#custom-split-normals). The four routes must agree on all five warnings, including one for the shared Tile mesh and one for animation. The test repeats the offline library, approval and overwrite refusals and checks all twelve material bindings after conversion. A separate headless Blender check measures the change in shading normals and samples the motion before and after a material edit.

### Linked geometry

When several linked object records have the same display label, the warning shows their count. This can happen if two library names use equivalent Unicode spellings or the file lacks library identifiers. The count describes records in the inspected file. It does not measure visible instances or meshes in external libraries.

The [linked geometry cases](PARITY_BLEND.md#linked-objects-and-meshes) use a local cube called Anchor and an external triangle with three custom corner normals. Blender 5.3 authors and reopens the original scenes before the conversion checks. The probe compares online and offline inventories and checks that refusal leaves no destination.

- In `LinkedObject.blend`, the source names RemotePanel from Palette.blend. With approval, the converted package contains only Anchor. This holds with and without library access.
- In `DeltaRotation.blend`, the local Anchor uses the same saved delta quaternion as in `LinkedObject.blend`. Only the rotation mode changes. Blender reopens Anchor with its X axis pointing along −X instead of +X. Conversion stops and requests a bake for Anchor even with library access and loss approval.
- In `KeyedDelta.blend`, Anchor starts at identity on frame 1. Its X axis points along +Y on frame 5 and −X on frame 9. The probe checks all nine directions against the angle `2 × atan2(frame − 1, 9 − frame)` for the linearly keyed quaternion. The review must identify Anchor’s keyed quaternion once and omit the delta scale in a separate unused slot. The approved CLI conversion still exits with code 4 for unsupported animation.
- In `HoldDelta.blend` and `NothingDelta.blend`, the same turn runs on frames 3–11. Both point along +Y at frame 7 and −X at 11. On frame 12 Hold stays at −X and Nothing returns to +X. Both conversions still refuse with code 4 and name the quaternion.
- In `MutedHoldCurves.blend` and `MutedNothingCurves.blend`, all four quaternion curves are muted. Anchor points along +X for all 13 frames. Review and conversion identify the muted curves. In `MutedNothingStrip.blend` and `MutedNothingTrack.blend`, the entire strip or track is muted instead. The approved CLI conversion still refuses with code 3 for the disabled strip or track.
- In `LinkedParent.blend`, the same Anchor is a child of RemotePanel. Its local origin is (0, 0, 0), but its world position in Blender is (1.25, −0.75, 2). Dropping the parent would move the cube. Inspection names both objects and Palette.blend and explains why conversion stops even with folder access. Make the parent local in Blender, save a new file and inspect it before converting.
- In `LinkedCollection.blend`, LocalStand displays RemoteSet from Palette.blend. Blender’s evaluated scene shows RemotePanel as an instance, even though only the collection is listed as a linked resource in the file. The review names LocalStand, RemoteSet and Palette.blend. Approved conversion keeps Anchor and the empty LocalStand. The triangle and its custom normals stay in Blender.
- In `LinkedMesh.blend`, the local object LocalPanel uses RemoteShape from Palette.blend. Approval and library access still leave conversion blocked. The message directs the user to make the mesh local in Blender.

The shared-slot probe checks the source IDs and CLI outcomes independently. The controller probe repeats the online and offline inspections and checks the same approval decisions through the native controller, CLI, MCP and Python.
