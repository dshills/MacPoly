# Character Studio automation coverage

A character made with the same settings should behave the same in the native editor, over MCP and from a script. The [Studio guide](CHARACTER_STUDIO.md) describes the artist's controls. The [MCP guide](CHARACTER_STUDIO_MCP.md) describes the scene tools. Update this table as operations ship. Record a callable name and a passing example or test for each surface before marking a row complete.

## Workflow checks

Drafts use version one by default. Chest dynamics alone uses version two without paint or three with paint. Lower profiles select version four. Removing them restores the version selected by any remaining chest settings. See the [MCP and Python examples](CHARACTER_STUDIO_MCP.md). “Scene” means the operation acts on a figure already added to the document. “Partial” means related operations exist but do not cover the whole row. “Open” means a working equivalent still needs to be demonstrated.

| Artist operation | MCP | Scripting | Completion check |
| --- | --- | --- | --- |
| Start from Theo, Kai, Mira or Aya and edit a named draft | `character_studio_recipe` | `character_studio_recipe` | Edit one preset without changing another or inserting into the scene |
| Inspect a fitted character, review edits and accept or discard | Scene, `character_studio_inspect`, `character_studio_review`, `character_studio_apply` | `character_studio_inspect` and `character_studio_edit` on the script copy | Compare measurements and proposed results, reject a stale proposal, undo once |
| Save and reopen an editable `.mpcharacter` | `character_studio_save` and `character_studio_open` | Same tools with folder permission | Reopen across clients with all settings and keys intact. Reject unsupported versions without overwriting the input |
| Add a draft to a scene | `character_studio_review_add` then `character_studio_apply` | `character_studio_add` | Verify independent rig, meshes, materials, bound parts, shape keys and clips, including undo and redo |
| Set proportions, rest shape, profile, locks and resets | `character_studio_shape` and `character_studio_recipe` | Same draft tools | Compare dimensions and rest joints, reset unlocked controls only |
| Sculpt the face, set appearance, aim each eye and animate expressions | Partial, `character_studio_keys` for face and eyes, `character_face`, `face_slider_edit` | Partial, same tools | Check a one-sided change and keyed samples across a save and reopen |
| Comb hair, edit individual guides, mirror and lock them | Partial, `character_studio_groom` and `character_hair` | Partial, same tools | Compare guide positions and locks after changing the head |
| Dress, adjust hems and trim, inspect and refine motion fit | Partial, `character_studio_fit`, `character_dress`, `character_strap`, `character_ruffle` | Partial, same tools | Compare fit metrics and sample frames, cancel without changes, then apply and reopen |
| Pose and key the spine, limbs, feet, wrists and fingers | `character_studio_keys` | `character_studio_keys` | Add, replace and delete keys on one side. Compare joint transforms and timing |
| Preview a draft, measure, scrub and capture a frame | `character_studio_preview` | `character_studio_preview` | Match the chosen character, camera, expression and sample time before insertion |
| Export just the edited character to rigged GLB | `character_studio_export` with a reviewed report | `character_studio_export` with file permission and review | Reimport and compare joints, weights, morphs, materials, motion, timing and reported losses. Exclude unrelated objects |
| Configure, preview and bake body dynamics | `character_studio_recipe`, `character_studio_preview`, `character_studio_review_bake` then `character_studio_apply` | Same draft tools, then `character_studio_bake` on the script copy | Disabled output matches the baseline. Preserve asymmetric settings, garment response and editable source clips |
| Paint, mirror, restore or clear motion influence (native editor verification pending) | `character_studio_recipe` with `changes.breastDynamics.mask` and `maskSamples`, then `rig_get_weights` on the inserted body and top | Same recipe tool with Python `mask_samples`, then `rig_get_weights` | Check both sides, brush order, edge falloff, invalid stamps, version transitions, preview, insertion and undo |
| Configure lower profiles, seat height and independent paint (native editor verification pending) | `character_studio_recipe` with `changes.lowerBodyDynamics`, `maskSamples[].region`, then `rig_get_weights` | Same recipe tool with `mask_samples`, then `rig_get_weights` | Verify asymmetric controls, mirroring, relinking, versions 1–4, reopens, wardrobe, undo and baked motion |

## Draft and insertion evidence

- [MCP checks](../Tests/PolyMCPTests/CharacterToolTests.swift) cover recipe edits, reviewed insertion, undo and refusal of unsupported drafts and locked targets.
- [Script checks](../Tests/PolyMCPTests/ScriptToolsTests.swift) cover approved files, private scene edits and a single undo. Live review tokens stay on the MCP connection.
- The Python example created Sol from Kai, saved and reopened the 1.78 m recipe, inserted the figure and set scene height to 1.81 m. Reopening the scene produced a 57-joint figure with Idle and Wave. The draft and inserted character remain independent.
- Seven native fixture files passed an MCP rename, save and reopen comparison. Both invalid fixture files were refused. Direct control of an open Studio window and full garment review remain separate work.
- In CharacterToolTests, `testStudioPreviewAndScriptCaptureMatchNative` compares draft captures. `testStudioHandViewUsesDegreesLikeBodyView` checks camera angles. Choose a whole clip frame for motion. Measurements describe the body at rest.
- `testStudioExportRequiresReviewedSourceAndReopensOnlyThatCharacter` checks GLB delivery and review. Changing the source invalidates approval.
- The five `testStudioLower` methods cover versions 1–4, profile edits, sampling, refusals, insertion, skirt weights, undo and GLB delivery. All six scripting clients returned version 4 and the expected thigh sample of 0.15625. In a Python Run with medium Kai in fitted trousers, the four lower helpers affected 272 distinct points. A radius 2 left pin left 136 points on the right. Mirroring the pin left none.
- Python Jump checks verified support 0.5 on fitted trousers and shorts and zero added support on both skirt styles. Neither skirt took lower helper weights. The layered example hid all 32 glute-weighted skin points under the bloomers. Both glute tracks remained in the GLB. Across four exports, 4,032 helper translation samples stayed within the rig limits. These software checks do not cover desktop input.
- The four `testStudioMotionMask` methods cover draft validation, native sampling, file exchange, preview, reviewed insertion and actual skin weights. Python, Go, Rust, C, C++ and TypeScript each read 0.15625 at X 0.5 and Y 0 with a centered radius 0.8 pin. In the Python Kai shirt study, a radius 0.9 left pin reduced 22 body and 20 shirt shares, leaving the right side unchanged. Mirroring reduced 22 body and 20 shirt shares on the right too. Restoring both gave the original weights and the same Jump frame 10 preview bytes. These checks used software preview and the native solver. Desktop painting is a separate check.
- `testStudioDynamicsOptInRelinkClearAndRoundTrip`, `testStudioBakeReviewScriptAndHandAuthoredProtection` and `testStudioDynamicsInspectionAndBoundRigLock` cover the [body dynamics](BODY_DYNAMICS.md) workflow. A Python script previewed Vale at frame 33, reopened both version-two drafts and baked a separate take while keeping the original Wave clip.

## Draft control checks

- `character_studio_recipe` accepts a partial standing pose under `posture.offsets`. A wrist edit keeps the other side and fills missing joint settings with native defaults.
- `character_studio_preview` returns projected width, facial or finger controls for supported views. The [preview guide](CHARACTER_STUDIO_MCP.md) describes the view conditions. `testStudioLockedViewsUseNeutralDraftAndNativeEditorFraming` checks `editPortrait`, `editProfile` and `editFigure` with a tilted, raised-arm draft. These views clear posture on a copy, match the native editor crop and project the controls. Ordinary body and portrait captures retain the requested pose. A Python replay preserved all six facial landmark IDs through save and reopen.

- `testStudioShapeLocksResetAndScript` compares ten diagram controls. Pass the locks on each call. A reset leaves locked values alone.
- In **Face → Face preset**, choosing a preset replaces the style and sliders before applying individual overrides. Use `character_studio_recipe` with `facePreset` in MCP or `face_preset` in Python. `testStudioFacePresetsReplaceOnlyShapeBeforeOverridesAcrossHosts` covers this order. All seven choices survived a Python save and reopen with the jacket, contours, profile edits and expression key intact.
- In **Motion → Hands**, selecting a gesture resets previous finger adjustments. Pass `cue.gesture` to `character_studio_keys` in MCP or scripts, or omit it to keep other finger settings. `testStudioKeyGestureSelectionStartsFreshButSparseEditsKeepAngles` checks both paths.
- `testMotionPatchPreservesFittedPiecesAcrossReopen` checks that changing the dynamics response retains static garment offsets. A different cut still invalidates them. A Python replay toggled dynamics and reopened Theo with unchanged jacket, glove and boot offsets.
- `testStudioKeysFaceEyesHandsAndPose` checks independent cues and timing. A Python example changed a head turn, expression and two mirrored hair guides at the same camera angle and clip frame.
- `testStudioMirroredGroomEditsKeepRootsAndNativeOffsets` checks side-specific strokes against native offsets. Layered cuts expose editable guide points. A mirrored comb stroke and tip adjustment survived a head refit and recipe reopen.
- `testStudioFitPosePiecesAndHemAreDisposable` checks the returned jacket proposal on fresh geometry, preserving gloves and boots. Clothing analysis excludes procedural blinks so sleeve contacts stay reproducible. Playback retains automatic blinks and authored expressions. Review the proposed recipe before keeping it and check the worst frames even when total contact counts improve.

## How to verify a change

1. Use the same small, disposable fixture and edit in the native workflow, an MCP connection and a supported script. Exercise actual tool dispatch and the script host. Compare the affected values, including units and sample times. Check persistence where applicable.
2. Keep approvals local to the caller. A live MCP edit must honor the current document, revision, locks and consent. A script works on its private copy and commits through the normal undoable transaction. Never share live approval tokens between clients.
3. Exercise a denied or invalid edit and confirm the document and existing files stay intact. Check path permissions for recipe and export operations. Report any unsupported settings or lost data.
4. Keep the tool guide, generated clients and examples aligned. Run `python3 Scripts/scripting/generate.py --check` for generated bindings. Use the focused `ToolGuideTests` and `ScriptToolsTests` checks for discoverability and schema drift. These checks complement the behavioral comparisons above.

A numeric parameter or keyframe command can provide the result of a drag. Expose the selection, units, limits and resulting state needed to reproduce it. Window positions and pointer movements are presentation details.
