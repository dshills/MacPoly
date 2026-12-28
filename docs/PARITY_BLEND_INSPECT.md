# Inspecting a Blender project's material assignments

Use **File → Inspect Blender Project…** or drop a Blender file into a MacPoly window. Read the conversion losses above the resource list. The list shows up to 1,000 resources. The warnings include affected objects, meshes, one-based slot numbers, DATA or OBJECT links and available material names. A DATA slot reads from the mesh. An OBJECT override belongs to the individual object. Two slots can look identical until someone repaints the mesh.

- **Cancel** leaves the open document and the Blender file unchanged.
- **Convert to MacPoly…** asks for a new package. Choosing a destination accepts the displayed losses. Linked materials can become empty slots. Keep the original file and its library.
- **Save Blender Copy…** edits the source format in a separate file. See [Blender exchange](PARITY_BLEND.md) for supported edits and relative links.

## Automation coverage

Run `macpoly blend inspect Library.blend` to read the inventory, including `conversionLosses` and `sourceSHA256`. The CLI can convert a reviewed file with `macpoly blend convert Library.blend Converted.macpoly --accept-losses`. Omit the approval flag when checking refusal. With known losses, conversion exits with code 4 and leaves no package.

At revision `b566fa844`, MCP and the generated scripting tools have no equivalent for inspecting or converting a Blender project. `import_scene` excludes `.blend`. The MCP `export_blend` tool and Python `scene.tools.export_blend()` review the current native scene for [export](PARITY_BLEND.md#save-a-new-blender-scene). That report cannot recover the original file's material links.

## Disposable AppKit check

Build the tracked MacPoly scheme in Debug for Apple silicon. Run the check from the repository root with Blender 5.3 installed.

```sh
xcodebuild -project MacPoly.xcodeproj -scheme MacPoly -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/.build/DerivedData" -jobs 2 build
python3 -B Scripts/Parity/blend_inspect.py
```

Use `--derived-data` to select a different Debug build and `--blender` to select the Blender executable. The probe builds a temporary executable from the app's Debug objects with its own entry point. It uses private preferences and recovery data, disables the Metal viewport and prohibits activation. The native inspection subprocess has a 30-second timeout.

The probe generates [the shared-slot fixture](PARITY_BLEND.md#editing-a-shared-material-after-export) in a temporary folder. It checks the native review against the complete CLI warning list with the library present and again with it offline. Both runs must identify Green in Left's first mesh slot, Border and Green in Right's second and fourth object slots, and Right's link changes in slots 1, 3 and 4. The CLI must refuse unapproved conversion.

Only inside the disposable process, the probe intercepts `NSAlert.runModal()` during `StudioWindowController.inspectBlend`. It captures the controller's read-only text and returns the response for the Cancel button. The check covers document contents, revision, selection, undo count, edited state and file integrity. It does not show a dialog, drive the file picker, click a physical button or exercise the approved native conversion path.

The check passed on the Debug app and CLI built from `b566fa844` with Blender 5.3.0. The two native reviews matched all four CLI warnings in order. Both Cancel responses left the document and files unchanged, and the probe observed no activation or new package.
