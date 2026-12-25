# Document automation v1

To write scripts, start with [Scripts](SCRIPTING.md). It runs these same commands from any language.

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

## Geometry, materials and modifiers

Later releases added these operations to version 1. Existing requests are unchanged, and `capabilities` lists what a build supports.

- `mesh.read` accepts `include` with `uvs`, `colors`, `materials`, `edges` and `edgeFlags`. `mesh.add` accepts `uvs`, `colors` and `materials`.
- `mesh.replace` and `mesh.edit` change topology. `mesh.edit` runs the editor's own mesh operations on components named by index.
- `materials.list`, `images.list`, `material.add`, `material.set`, `material.assign`, `material.unassign`, `material.texture` and `material.clearTexture`. A request can bind only images already in the document.
- `textures.combine` and `textures.bake`, see [Shared Textures](TEXTURE_SETS.md).
- `textures.bakeLight`, `textures.bakePointLight` and `textures.removeLight`, see [Baked Light](BAKED_LIGHT.md).
- `modifiers.list`, `modifier.add`, `modifier.set`, `modifier.move`, `modifier.remove` and `modifier.apply`. Apply bakes at frame 0.

The envelope still says `"version":1` here. Only extension packages use version 2. Fields, settings and buffer layouts are in the [API 2 reference](PARITY_EXTENSIONS.md#api-2). `document.export` and `input` exist only for extensions.

```json
{"version":1,"label":"Panel","commands":[
  {"op":"mesh.edit","id":"<object>","operation":"inset","faces":[0],"settings":{"thickness":0.05}},
  {"op":"mesh.edit","id":"<object>","operation":"extrude","target":"result","settings":{"distance":-0.02}}]}
```

## Python subset console

Choose **Edit → Automation Console → Python subset** in Object mode. Return inserts a new line. **Review** (⌘Return) checks the whole block against an isolated copy of the committed scene and shows its output and planned edits. **Run** (⌥⌘R) applies the reviewed block to this document and retains its local variables. Changing the input, document revision or selection invalidates review. A failed command or cancellation leaves the document untouched.

```python
import bpy
for i in range(3):
    bpy.ops.mesh.primitive_cube_add(location=(i * 2.5, 0, 1))
    block = bpy.context.object
    block.name = "Panel " + str(i)
    block.scale = (1, 0.25, 1)

print(len(bpy.data.objects))
print(bpy.data.objects["Panel 0"].location)
```

**Undo Edit** reverses all document changes from one Run. **Redo Edit** restores them. Local variables and history are separate from undo. **Previous** (⌘[) and **Next** (⌘]) recall up to 32 reviewed inputs, including failed submissions, and preserve the draft when browsing. Recalling an input, switching tabs or opening the console never runs a command. **Clear Session** or closing the console discards local variables, history and recent output.

The Swift parser implements a small, explicit Python vocabulary. The app does not launch a Python interpreter. The supported `import bpy` spelling identifies the built-in adapter without loading code.

- Read the active scene through `bpy.data.objects`, `bpy.context.object`, `bpy.context.active_object` and `bpy.context.selected_objects`. Named lookup needs a unique match. Numeric indices follow document or selection order. Object variables hold stable IDs and fail if the object disappears. Numbers, strings and vectors are values.
- Read or assign local `name`, `location` and `scale`. Set components with `.x`, `.y`, `.z` or indices 0–2. The adapter uses Blender Z-up metre coordinates. MacPoly stores a position as (x, z, −y) and scale as (x, z, y). Names must be unique with no surrounding whitespace.
- Create native defaults with `bpy.ops.mesh.primitive_cube_add`, `primitive_plane_add`, `primitive_uv_sphere_add`, `primitive_cylinder_add`, `primitive_cone_add` and `primitive_torus_add`. The only creation keyword is `location` and it defaults to the origin. Set object scale on a separate line. Native topology and tessellation can differ from Blender.
- Use ASCII variable names, comments, quoted strings, finite numbers, three-component tuples or lists, numeric arithmetic, string concatenation, `print`, `str`, `len` on object lists, and one level of `for` over objects or `range(n)`. Indent with spaces. Errors identify the line in the submitted block.
- The submission limits are 32 KiB, 256 statements, 512 executed statements, 128 edit actions, 64 bindings, 64 iterations per loop and 16 KiB of output. File access, network operations, external imports, dynamic evaluation, arbitrary calls, reflection, callbacks and automatic execution are unavailable.

The reusable `PythonConsole.prepare` returns a `ConsoleReview`. It stages supported actions via `AutomationRegistry` and validates the complete request against the same transaction budgets as JSON. Before committing, validate the source, revision and selection again and submit only the reviewed automation plan. Publish `nextBindings` after success.

To reproduce the independent check, run `bash Scripts/Parity/console.sh .build/q31-console .build/DerivedData/Build/Products/Release` with a new output directory. Set `BLENDER` to the desired executable. The test harness runs a fixed repository fixture in a factory background process. The same statements run through the native parser with one undo and redo. Blender 5.3.0 and 5.3.1 agreed with the native probe on eight names, active object, selection, and local transforms and world bounds to within 0.000001 across 27 edit actions.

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
