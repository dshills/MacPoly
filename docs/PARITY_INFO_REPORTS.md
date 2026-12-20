# Info & Reports

Choose **View → Info & Reports…**, search for **Info & Reports** in the command palette, or use the link in Scene Diagnostics. The command ID is `view.infoReports` and can be assigned a shortcut. Each document editor keeps the most recent 500 entries in memory. New editors start with an empty history of reports, including when reopening the same document.

## Find an edit or issue

The list runs oldest to newest. Search by operation, revision, recorded parameter, object ID or diagnostic code. Filters separate operations, replayable entries, reports, warnings and errors. Select a row to inspect the time, revision and details. **Reveal** frames a surviving object in the inspector or opens Scene Diagnostics with the current matching issue first. Removed targets and resolved issues can become unavailable.

**Copy Selected** and **Copy Results** put plain text on the clipboard. The transcript includes numeric parameters and document entity IDs. It omits user-supplied names and labels, file paths, unrecognized codes, raw diagnostic text, scripts, credentials and request payloads. The existing **Copy Raw Diagnostics** control in Scene Diagnostics is separate and can include private data. **Clear…** removes all reports, including rows outside the current filter. It leaves the document, undo stack and dirty state unchanged. Saving the document does not save the log.

The log follows document transactions, including automated edits, committed previews, failed commits, undo and redo. Selection changes, intermediate preview samples, canceled previews, arbitrary keystrokes and console text are outside its scope. Persistent evaluation diagnostics are grouped by known code, severity and entity until they resolve. Up to 128 current diagnostics are sampled per evaluation, with excess reported as a count. Up to 64 diagnostics accompany an individual commit. Check Scene Diagnostics for full current details.

## Replay an operation

1. Select a row marked with the repeat icon. Choose **Review Replay…** to see target IDs and parameters. This step makes no edit.
2. Confirm the proposed local transform, material, visibility, units or primitive details. Choose **Cancel Replay** to leave the scene unchanged, or **Apply Replay** to commit one new undoable transaction. Close the sheet to use Undo or Redo normally.
3. A translation can repeat its local delta if the object is still at the recorded destination. At the starting pose the original transform is reapplied. A fresh primitive uses a new ID and automatic name at the recorded transform, so it can overlap the original. Other supported changes require their original starting values. Use Undo to restore those values first.
4. Replay uses recorded identities regardless of current selection. It refuses missing or locked targets, changed hierarchy or mesh bindings, stale reviews, read-only documents, active previews and operations over the undo budget. Selection changes, edits and undo or redo invalidate an existing review, even when they return to the same revision. Review again before applying.

Only typed, bounded operations can be replayed. Object transform, viewport visibility and render visibility operations may target up to 16 objects. Material assignment needs an existing slot. Other examples include display unit changes and native primitive creation. General batches, mesh payloads, resource edits and arbitrary command text remain report-only. The log cannot execute pasted text.

## Verification

Seven session report tests and 43 existing PolyCore tests passed in isolation. The full editor type-checked. The command below builds a CPU test host with the actual DocumentEditorState and AppKit UndoManager. Use the matching built modules, libraries and a fresh output directory.

```sh
bash Scripts/Parity/info_reports.sh .build/DerivedData/Build/Products/Release .build/parity/info-replay
```

The isolated probe passed on two editor sessions initialized from the same snapshot. It checks stale selection and cross-session rejection, a repeated move after selecting another object, a single named undo step, redo, redaction and preservation of undo after clearing. It creates no windows. A placeholder type covers the unused tabbing preference check. Keyboard, VoiceOver, focus restoration, clipboard and multi-window behavior still require a [Q33 walkthrough](PARITY_KEYBOARD.md).

For that walkthrough, open two documents, move an object in the first, switch selection and inspect the log. Review and cancel once. Apply the move again and confirm that only the original object moves. Check one Undo and Redo, use Reveal, then verify that the second window has its own records. Test an unsupported edit and an active preview. Compare the copied report with the raw message locally before sharing anything.
