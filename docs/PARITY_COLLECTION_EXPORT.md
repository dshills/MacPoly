# Collection batch export

Use one recipe to deliver several collections or several versions of one collection. This covers the native batch workflow corresponding to Blender’s `wm.collection_export_all`. It uses MacPoly exchange profiles and the active scene and view layer.

## Editor

1. Open **File → Exchange Profiles… → Collection Batch…**. The first row uses the active object’s collection when available. **Add Selected Collections** adds a row for each collection directly containing a selected object.
2. Choose a collection, a filename stem and an explicit format for each row. **Descendants** includes nested collections recursively. Enable **Selection only** to capture the selected, render-enabled members of that row as object UUIDs. Clear and re-enable the toggle to replace the captured list.
3. Optionally enable **Freeze frame** and enter a frame. For OBJ, enable **Include MTL** to write a Wavefront material library and supported diffuse images.
4. **Save Recipe…** writes a reusable JSON file. **Load Recipe…** lets you edit it. Review the output names and chosen collections after loading. Missing collections can be reassigned. Recipes live separately from native projects and require no storage migration.
5. Choose **Review All**. Check each row’s membership, hidden count, external dependencies and conversion disclosures. Approve only acceptable loss codes. Editing a row resets approvals.
6. Choose **Publish Batch…** and name a new folder under an existing parent. Keep its sidecar folders with the files. The output also includes `manifest.json` with the recipe, document hash, resolved collection and member IDs, external object dependency IDs and per-file conversion reports.

The sheet reviews and publishes the same committed revision. Close it and reopen Exchange Profiles to pick up later scene or selection changes. A saved recipe carries neither output paths nor permission to discard data.

## Shared recipe

```json
{
  "version": 1,
  "jobs": [
    {"collection":"Product","stem":"Full","format":"glb","descendants":true},
    {"collection":"Product","stem":"Body","format":"obj","descendants":false,"frame":12,"sidecars":true}
  ]
}
```

- Supply all four required fields in each row. `collection` is a stable UUID or a unique exact collection name. The editor saves resolved UUIDs. A captured selection adds `only`, a nonempty array of distinct object UUIDs. Missing, moved or render-hidden selected members require a new review.
- Formats are `glb`, `gltf`, `fbx`, `obj`, `usda` and `usdz`. Omit `frame` to use the format’s regular animation behavior. Only OBJ accepts `sidecars`. External glTF and USD resources travel with their root file automatically.
- Recipes contain 1–128 jobs and fit in 1 MiB. Stems use 1–96 ASCII letters, digits, underscores or hyphens. The extension comes from the format. Filenames must be unique disregarding case.
- Only render-enabled objects in the active scene are eligible. Hidden viewport objects still qualify when render-enabled. Object parenting and collection membership are independent. A child object in an excluded collection stays excluded. The full document remains available during evaluation. External parents contribute transforms, and constraints, modifiers, armatures and materials retain their evaluation inputs. GLB and USD retain transform ancestors as needed. OBJ flattens to world space. Existing exchange restrictions and full-scene evaluation errors still apply.
- Each publish stages every entry, its resources and the report in one private sibling folder. A single exclusive rename makes the completed directory visible. Existing files, folders and links are never replaced. Errors and cancellation before the rename remove the stage. A process crash may leave a hidden `.macpoly-batch-…` folder in the output parent.

## CLI and MCP

```sh
macpoly exchange collection-preflight Product.macpoly --recipe jobs.json --json
macpoly exchange collection-export Product.macpoly --recipe jobs.json --output Delivery01 \
  --allow-loss hierarchy,materials,lighting --json
```

The second command shows an example approval list. Use the reviewed codes under `result.report.requiredLossCodes` for your own scene. Omit the option when no approval is needed. The per-file reports are in `result.batch.entries`. CLI and MCP each take a fresh snapshot and run preflight on every request.

For MCP, call `collection_export_all` with a `recipe` object containing the same JSON. Omit `outputDirectory` to review. To publish, add `outputDirectory` with a new path and `allowLoss` with the approved codes as strings. Check `batch.entries` and `published`. There is no overwrite or blanket approval option.

## Independent verification

After building the arm64 CLI and matching libraries, run the following command with a fresh evidence directory and your products directory. Override the default Blender executable with `BLENDER` or the CLI with `MACPOLY_CLI`.

```sh
bash Scripts/Parity/collection_export.sh .build/collection-check .build/parity/p12-c/Clean/Build/Products/Debug
```

The probe creates a native package, reviews it in the CLI, verifies denial without approval, publishes five files, rejects a repeat publish and moves the complete directory. A factory-startup, single-threaded Blender process reads the moved files independently. Blender 5.3.0 (`02f0899d78e3`) and 5.3.1 (`6dba84d904e6`) both recovered the following world-space X bounds in metres and the Amber material. No imported mesh used the external parent’s material. OBJ uses the importer’s split-groups option.

| File | Included scope | X intervals |
| --- | --- | --- |
| Complete.glb, Complete.obj | Main object plus nested detail | [10, 12], [3, 5] |
| Direct.gltf, Direct.usda | Direct members only | [10, 12] |
| Selected.usdz | Captured detail only | [3, 5] |

The fixture includes a render-hidden member, an external mesh parent and an external child of the main object. Swift tests also cover target-driven transforms, stale selections, unsupported payloads, unsafe paths, cancellation after staging a file, a destination created during publication and MCP review and publish. These checks cover the native workflow and the five listed formats. Blender exporter settings stored in a `.blend` file are outside this recipe format.
