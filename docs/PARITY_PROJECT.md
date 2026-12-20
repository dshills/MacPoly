# Project Settings and asset folders

Use **File → Project Settings…** in a shot. **New…** creates a local `.macproject` file. Choose an unused filename in the folder that will travel with the project. The containing directory is the project root. **Open…** attaches existing settings to this editor session. **Close Project** detaches them and leaves the shot and its links intact.

1. Create or choose a folder such as `Assets` under that root. Put a native source package directly inside it, for example `Assets/Rig.macpoly`.
2. Choose **Add Folder…**, select the folder and edit the display name. The folder field accepts `{project_root}/Assets` or `Assets`. Nested library folders are allowed. Browsing a library lists only its immediate packages.
3. Pick an import method and choose **Validate Folders**. Select each row to inspect its resolved path or error. Disabled rows are skipped. An offline folder can remain configured for later repair. Save with **Save Project** or restore the last saved settings with **Discard Changes**.
4. Choose **Browse Library**, filter the filenames and choose **Review…** for one package. Check its path, content counts, generation and import policy. **Apply** adds the assets as one undoable shot edit. Canceling the review makes no edit.
5. Save the shot separately. When moving the project, move the root folder with its contents and explicitly open the moved project. For existing relative links keep the relative layout of shots and sources.

| Import method | Result |
| --- | --- |
| Pack (default) | Embeds this source with a packed link, removes its directory from the link and leaves other libraries intact. Choose a source explicitly to relink. |
| Link | Keeps a reference for future [resync and overrides](PARITY_LIBRARIES.md). Relative links require a saved shot and resolve from the shot's folder. Clear **Relative links** to store a machine-specific absolute path in the shot. |
| Append | Creates editable local copies without a library link. |
| Append Reuse | Creates new local objects and shares matching local meshes, materials and images across repeated imports. |

Project settings edits are separate from shot history. Changing or removing a library does not rewrite earlier imports. There is no project discovery on opening a shot, automatic script execution, persistent folder authorization or update to the shared library index. Reviewing and applying both check the selected source. After external edits or a move, reopen the project and review the intended package again.

## Scope and limits

Version 1 is a standalone, strictly parsed UTF-8 JSON file up to 256 KiB. A project contains an ID, name, version and up to 64 ordered library entries with unique IDs, names and paths. Libraries are local subdirectories on the project volume. Paths may have up to 32 components. Hidden and redirected folders, URL escapes, parent traversal and paths through native packages are rejected. Browsing is limited to 4096 visible entries per folder. Malformed settings and stale saves fail before replacing the project. No project data is added to the shot package schema.

This covers local library setup and use within Q29. Blender project configuration files, project discovery, global preferences, arbitrary variables, splash screens, color management, auto-save, nested library groups and browsing individual Blender assets are outside this profile. Use [the linked libraries workflow](PARITY_LIBRARIES.md) for conflicts, resync and archives.

## Reference controls and checks

The probe uses actual project operators with factory settings and separate scratch configuration directories. It records Blender's registered project panels, area type and available import methods. It creates a project, adds a local folder, edits both flags and the method, saves, closes, moves the root and reopens. The native side also re-enables the library, links a real package and verifies the saved shot by reopening it.

| Observation | Blender 5.3.0 and 5.3.1 | MacPoly |
| --- | --- | --- |
| New library | Enabled, `{project_root}/Assets`, Pack, relative | Same defaults |
| Project name, library name, root after move, Link selection | Preserved and root resolved to moved folder | Same |
| Edited enabled and relative flags | Both changed to false, both read back as true after close and move in these runs | Both read back as false |
| Import methods | Pack, Link, Append, Append Reuse | Pack, Link, Append, Append Reuse |
| Editor access | Area accepted `PROJECT` and registered an asset-library panel. In background mode the active section reported `UNSUPPORTED` and rejected `ASSETS`. | The offscreen panel accepted keyboard edits and saved with Command-S. The full-window menu path is unverified. | Document-scoped File menu sheet |

The Blender results concern the tested operator and RNA sequence. They do not verify interactive panel visibility. The native probe covers storage and imports. It does not drive the sheet.

After building the native libraries, use a fresh output directory for each reference executable.

```sh
python3 Scripts/Parity/project_settings.py \
  --products .build/DerivedData/Build/Products/Release \
  --output .build/parity/project-530 \
  --blender /Applications/Blender.app/Contents/MacOS/Blender
```

See [5.3.0 results](milestones/P16-Project-5.3.0.json) and [5.3.1 results](milestones/P16-Project-5.3.1.json). `ProjectSettingsTests` exercises failures, project relocation, relative and absolute links, packing one of multiple sources, appending, undo and redo.

## Repeated append

Choose **Append Reuse** as the project library import method or from the library browser’s entry menu. Review the shared count before applying. Transforms and object names remain independent. A material or mesh edit can affect every object sharing it. Choose ordinary Append to give the next object independent data.

Matching uses the source document and dependency IDs. Only earlier Append Reuse imports participate, including those saved and reopened in a shot. If the local or source copy has changed, the review stops before writing and offers ordinary Append. Animated material properties require ordinary Append. The project setting only affects subsequent imports.

`ProjectSettingsTests` checks three whole-package imports, shared IDs, per-object ownership, save and reopen, undo and redo, different source identities, a changed mesh and a changed local material. A separate reference probe appends three objects from one source file, including two objects that share mesh data. Both Blender 5.3.0 and 5.3.1 made three local objects and one mesh and material with reuse enabled. With reuse disabled they made three local objects, three meshes and three materials. This comparison covers shared data ownership. MacPoly still imports at package granularity.

```sh
blender -b --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/append_reuse.py -- append.json
```
