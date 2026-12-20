# Text Editor and reviewed scripts

Open **Edit → Text Editor…** in the active document. Choose an existing text, **New**, **Example** or **Open File…**. Name the block and select Plain text or Python. **Find** and **Replace** open the native text finder. Enter a one-based line number and choose **Go**. Undo and Redo here act on typing in the local buffer.

**Apply to Document** (⌘S in the editor) commits the new or edited block as one undoable document edit. Save the document afterward to update its package. **Discard** abandons local edits. Commit or discard local changes before switching blocks. **Duplicate** creates a new buffer with a distinct identity. **Delete…** removes a stored block after confirmation.

## Review a script

The Example creates a cube and previews an object count. Scripts never run on open, apply, recovery or conversion.

1. Select Python and choose **Review Script** (⌘Return). Review uses the [bounded console language](PARITY_AUTOMATION.md) with fresh bindings. It computes a proposal against the current document and selection. The preview shows output and proposed edits. Numbered errors select their source line.
2. Read the proposed changes. **Run Reviewed Script** (⌥⌘R) applies the exact reviewed plan. **Cancel Review** drops it. Editing the buffer invalidates the review. Changes to the document or selection prevent a stale run.
3. Close the editor. Undo reverses the script changes in one step. A separate Undo reverses a preceding text edit.

The reviewer accepts up to 32 KiB. Syntax coloring highlights selected keywords, numbers, quoted strings and comments up to 32,768 UTF-16 units. Highlighting does not imply that a construct can run. The reviewer has no general Python interpreter, dynamic imports, filesystem or network access. A stored script may contain unsupported statements. The full Blender Python API, live module registration, autocomplete, syntax-aware refactoring, block-to-3D conversion and shader updating are outside this profile.

## Files and compatibility

**Open File…** reads a regular local UTF-8 `.py`, `.txt` or `.md` file into a buffer. **Save Copy…** creates a new file at an unused location. **Save File…** confirms replacement of the opened file and checks its identity and original contents first. Reopen a changed file or choose a new filename. Replacement creates an owner-readable, owner-writable file and drops executable bits and prior metadata. File operations are independent of document Undo. Symlink files, files inside native packages, null bytes and invalid UTF-8 are rejected.

The document stores ordered `textBlocks` in `scene.json`. Each contains a UUID, unique name, language and body. External paths, bindings, reviews and permissions are never serialized. Limits are 128 blocks, 160 UTF-8 bytes per name, 256 KiB per body and 2 MiB of combined names and bodies. A nonempty list requires `text-blocks.v1` and minimum reader 1.12.0. Earlier builds lacking the feature reject it even if they advertise the same reader version. Deleting the last block removes the requirement. No project settings, trust grants or extensions are required. Exchange profiles disclose omitted document text as an authoring loss. Keep the native package for the editable blocks.

[Blender project conversion](PARITY_BLEND.md) reads owner-scoped local text lines with bounds and chain validation. The reader never follows a script filename or honors the Blender module flag. Linked text and library overrides are skipped. It rejects malformed or over-budget local texts.

## Independent checks

Run from the repository root after a build. Choose a fresh directory per run. Supply `--before /path/to/older/macpoly` to test compatibility with a prior reader and `--blender /path/to/Blender` for another reference executable.

```sh
python3 Scripts/Parity/text_studio.py \
  --products .build/DerivedData/Build/Products/Release \
  --output .build/parity/text-check
```

[Blender 5.3.0](milestones/P16-Text-5.3.0.json) and [5.3.1](milestones/P16-Text-5.3.1.json) accepted a TEXT_EDITOR area and performed Find, Replace and Jump. Each wrote plain and Zstandard fixtures. The native probe matched four texts byte-for-byte against Blender RNA including Unicode, a long line, empty text and a module-marked script. Both native package reopens preserved their semantic hashes. Review rejected unsupported code at line 1. A supported cube edit was explicitly applied and undone. Three separate malformed files tested a line cycle, invalid length and invalid UTF-8. The older CLI reported `doc.unsupported_required_features`.

The independent Blender probe uses a fixed test author with auto-execution disabled. The app and the native probe require no Python process. The reference checks exercise Blender's editing operators and native conversion. The native keyboard smoke separately checks the editor, review, source-line selection and undo. It does not certify VoiceOver or every Find/Replace interaction.

## Pendulum

[Watch the six-second shot](milestones/Pendulum.mp4) or open the [1600 × 1040 still](milestones/Pendulum.png). The [native document](milestones/Pendulum.macpoly) contains the animation, lighting and editable Python block. To reproduce the base model, start **another empty document** and open [Pendulum.py](milestones/Pendulum.py) in the editor. Review the 84 operations and apply once. The script constructs 21 objects. Undo removes them together. The [static Blender scene](milestones/Pendulum-Model.blend) contains that model. Blender can report an absent workspace when it uses its own layout.

Run `bash Scripts/Parity/pendulum.sh .build/parity/pendulum-rebuild` with Release products and a fresh directory. This independently runs the script in Blender and MacPoly, checks every named object's bounds, then writes a new Blender file in MacPoly and reopens it in Blender. Maximum discrepancies were 0.274 µm from the script and 0.239 µm after export for both pinned reference builds. The authoring helper adds individual finishes, pivots, suspensions and lights, then bakes 12 independent pendulums at 960 steps per second. It uses velocity Verlet with fixed lengths and no collisions or damping. Across the saved clip the maximum length error was below 10⁻¹⁵ m. Relative energy drift during integration stayed under 0.000002.

The still uses frame 95 at 160 samples and eight bounces. The 960 × 624 movie uses 24 samples and five bounces. Concurrent rendering triggered GPU recovery at movie frame 41. The still retried one tile. A separate movie run completed all 144 frames at 24 fps and all decoded frame hashes were distinct.
