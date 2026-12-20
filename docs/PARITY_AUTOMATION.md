# Document automation v1

An automation request is UTF-8 JSON conforming to [automation-v1.schema.json](../Schemas/automation-v1.schema.json). The same request can run in **Edit → Automation Console**, the headless CLI, MCP or Python. Start with this read-only request.

```json
{"version":1,"commands":[{"op":"capabilities"},{"op":"objects.list","count":20}]}
```

The console reviews an isolated document revision. Editing the text invalidates the review. Apply submits one named undo group through the editor. A document change between review and Apply invalidates the transaction. An active preview prevents commitment. Clicking **Insert Example** creates a panel request with fresh object and mesh UUIDs.

```sh
macpoly automate Source.macpoly --request commands.json --preview --json
macpoly automate Source.macpoly --request commands.json --output Edited.macpoly --json
```

Headless edits require a new destination or explicit preview. A query or selection change alone creates no package. A dash in place of the request filename reads standard input. The CLI opens a specific source and verifies a staged package before publishing. It never silently overwrites the source. MCP accepts the same payload in the string argument named `request` on `automation_run`. Use `scene_undo` or `scene_redo` on the same host. Neither requests nor embedded assets can grant file or network permission. Dedicated exchange commands handle explicit file conversion separately.

For a conditional edit, supply both `documentID` and `revision` from a prior request. A stale request, unsupported operation, invalid value, cancellation during preparation or reducer failure leaves the document unchanged. The reply records the input revision, ordered action results, final selection and expected undo boundaries. Events report change kind, command index and affected objects where available. During review these are proposed events. Publish them to listeners only after successful application. There is no persistent event subscription in v1.

## Python example

Add `Scripts/Python` to your import path. The client uses Python 3.10 or later and only the standard library.

```python
from pathlib import Path
from macpoly import Client, Transaction, Mesh

client = Client(Path(".build/DerivedData/Build/Products/Release/macpoly"))
tx = Transaction("Add pennant")
object_id = tx.add("Pennant", mesh=Mesh([(0,0,0), (1,0,0), (0,1,0)], [(0,1,2)]))
tx.transform(object_id, translation=(0,2,0)).select([object_id])
reply = client.run(Path("Source.macpoly"), tx, output=Path("Pennant.macpoly"))
print(reply.semantic_hash, reply.events)
```

Positions are metre-space float64 triples. Polygon counts and indices are little-endian UInt32 with zero-based indices. Each buffer uses base64. Position replacement requires the same vertex order and count and retains authored mesh attributes. Editing shared mesh data affects all its users. Mesh reads return authored topology. Counts are limited to 500,000 vertices, 500,000 faces and two million corners, subject to the smaller request and reply limits of 24 MiB. Requests contain at most 512 commands. Use object-list pagination to control output size.

## Blender script migration

| Existing script intent | MacPoly v1 |
| --- | --- |
| Inspect named objects | Use objects.list, then retain returned UUIDs. Names can change. |
| Select multiple objects | Send selection.set with ordered IDs. The last is active. |
| Add primitives or custom polygon data | Use Transaction.add with explicit identifiers for reproducible scripts. |
| Edit location and scale | Use object.transform or property.set. Rotation is an XYZW quaternion. |
| Edit geometry nodes | graph.get, graph.mute and graph.clear operate on existing graphs. |
| Move data between Blender and a native document | Import macpoly.blender explicitly inside Blender. Use from_object for transformed polygon data and to_object for a new object in a chosen collection. Supply the scene's metres per unit. |
| Run arbitrary bpy operators, register UI code, open another file or use network services | These are outside this document API. Unknown names are rejected. Port custom interactions to the separately authorized extension host. |

The Blender helper transforms Z-up coordinates to Y-up, fixes reflected polygon winding and only moves polygon geometry. It does not carry modifiers, materials, normals, skin or editable Blender history. It does not import bpy when used outside Blender. The client is a native command adapter, not a general bpy interpreter.

## Verification

Run the native suites for AutomationRegistryTests and AutomationMCPTests. Run AutomationConsoleUITests in a graphical session. For repeatable CLI, Python and MCP checks, use fresh destinations.

```sh
cli=.build/DerivedData/Build/Products/Release/macpoly
src=docs/milestones/P11-Drift.macpoly
python3 Scripts/Parity/automation_api.py "$cli" "$src" .build/q31-new
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup --disable-autoexec \
  --python-exit-code 1 --python Scripts/Parity/automation_blender.py -- "$cli" "$src" .build/q31-new
```

The isolated development run passed 96 core tests, the additional MCP transaction test, identical semantic hashes across CLI, Python preview, Python saved output and MCP redo, one MCP undo restoring the initial hash, a typed triangle transfer and a reflected Blender 5.3 cube round trip. The console and its GUI test were type-checked separately. An end-to-end graphical run remains to be verified.
