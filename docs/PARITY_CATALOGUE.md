# Blender reference catalogue · P00

[Q01 acceptance](../specs/BLENDER_PARITY_ACCEPTANCE.md) requires both a reproducible inventory and an artist review. The [lock](../Fixtures/Parity/Catalogue/lock.json) identifies Blender 5.3.0 build `02f0899d78e3` on macOS. Two isolated factory profiles agreed on 18,212 records. The inventory is a list of work to check. It confers **zero qualified operations**.

## Run and audit

From the repository root with Python 3 and Blender installed, use a new evidence directory for each run.

```sh
python3 Scripts/Parity/catalogue_tests.py
python3 Scripts/Parity/catalogue.py check --out .build/parity/inventory-01
python3 Scripts/Parity/catalogue.py verify .build/parity/inventory-01
```

Without `--out`, check creates a fresh directory under `.build/parity/catalogue`. The check runs [Blender extraction](../Scripts/Parity/catalogue_blender.py) twice with factory settings, disabled autoexecution, separate temporary user roots and no project. Override the executable via `--blender` or `BLENDER`. The [offline verifier](../Scripts/Parity/catalogue.py) rederives every assignment from the working tree, including the command registry, menu actions, test oracles and phase table, then checks the reviewed lock. A missing record, changed option, missing curated action or mismatched assignment fails verification. Exit zero means the inventory is intact. Keep qualification states separate in the campaign evidence.

| File | Role |
|---|---|
| reference.json | Stable IDs, Blender version, type metadata, properties, menu targets, default sockets, factory key bindings and RNA warnings |
| catalogue.json | Join by the same ID under `rows`. Each item carries its phase, owners, test, missing behavior or candidate, constraints and evidence path. `tests` contains the shared oracle text. `queue` lists the IDs in work order, starting with motion delivery and measured performance issues. |
| candidate.json | Digests and counts for comparison with the checked-in lock. Ordinary runs never rewrite the lock. |

For instance, join `option:mesh.bevel.segments` to inspect its default, range, candidate action, constraints and test. Separate edges and vertices in the `affect` choice when authoring the test. Check the triggering selection, invalid inputs, generated elements, undo, reopened editability and timing under Q11. Keep a blocked operation in the queue.

## Evidence boundaries

- The snapshot includes 2,559 public operators, 6,523 operator options, 581 registered node types and 2,666 initial sockets. Other RNA properties live under the defining type, with `base` identifying inherited fields. Initial sockets exclude later user-created group interfaces. Dynamic enums and contexts still require a live walk. Blender emitted 57 distinct RNA warnings, retained in the snapshot. An empty choice list or invalid default is unresolved.
- The generator loads the bundled factory keymap in the disposable process because background Blender initializes most keymaps empty. Bindings group by keymap and action, preserving alternatives and their parameter values.
- All 700 menu classes are indexed. Static links record literal call targets, including conditional branches. Six menu draw routines also record actual layout requests against the startup cube and viewport. Visibility in other contexts and keyboard navigation require interactive review.
- [Review mappings](../Fixtures/Parity/Catalogue/review.json) cover all 20 editor type entries, all 25 import/export menu requests, and selected gestures, options and commands. Of 79 curated records, 51 point to candidates needing tests and 28 flag gaps. The remaining 18,133 records are unreviewed. Their family assignments are triage suggestions. A shared action name cannot establish equivalence.
- For an editor walkthrough, use the corresponding `editors` entry as the task. Record the actual context and selection, factory options and their alternatives, operator error, resulting data, edits after reopen, consumer result, timing and evidence path. Repeat in MacPoly. Use the [Blender manual](https://docs.blender.org/manual/en/5.3/getting_started/about/index.html) and the linked workflow references in the [specification](../specs/BLENDER_PARITY_SPEC.md) to identify additional tasks. File menu entries identify the native selector or a missing route. Review the format profile under Q30 even when a selector exists.

## Reference refresh

Keep the prior raw snapshot. Collect the new executable separately before editing any assignments.

```sh
python3 Scripts/Parity/catalogue.py capture --blender "$NEW_BLENDER" --out .build/parity/inventory-new
python3 Scripts/Parity/catalogue.py diff .build/parity/inventory-01/reference.json .build/parity/inventory-new/reference.json
python3 Scripts/Parity/catalogue.py map .build/parity/inventory-new
```

Diff exits 1 on reference drift and prints the versions, added and removed IDs and changed metadata. Reconcile each change in the review, spec and test ownership. Map rejects edits or additions to the editor and file menu sets until reviewed. Archive the old snapshot and candidate lock, review the new candidate independently, update the checked-in lock only through an explicit reviewed change, and rerun check with the new executable. Authoring an old version from the same executable with its label changed is invalid. Only one Blender build was available during P00. A synthetic two-version test verifies diff logic. A second live build comparison and artist walkthroughs remain unverified.
