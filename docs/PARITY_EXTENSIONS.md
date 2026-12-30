# Extension workers, API 1 and 2

In the Extensions window, choose **Review package** and select one of the samples in [Examples/Extensions](../Examples/Extensions). Inspect its identifier, permissions, code and digest. Installation stores those reviewed bytes and leaves the extension disabled. **Grant** enables the requested permissions for the open document for this app session. A grant applies to one document at a time. Run a preview, inspect the proposed commands and explicitly apply or discard them.

* [Lift](../Examples/Extensions/Lift.mpx) adds a height slider. Select one or more objects, choose a height and run the panel.
* [Number](../Examples/Extensions/Number.mpx) renames the selected objects in document order.
* [Markers](../Examples/Extensions/Markers.mpx) reads [markers.json](../Examples/Extensions/markers.json) and creates three cubes. Choose the file on each import. The worker receives its contents without its path.
* [Finish prop](../Examples/Extensions/PropKit.mpx) uses API 2. Select one mesh and run the panel. It insets and recesses the largest top face, adds box UVs, a material, a bevel and weighted normals, builds a plinth with its own material, and exports both objects as one GLB to a new folder you choose.

Each accepted document edit creates one undo group. A selection-only operation changes selection without creating an edit. Disabling, revoking or closing the window cancels pending work. Safe mode blocks grants and execution, revokes existing grants and persists across launches. Launch with `MACPOLY_SAFE_MODE=1` to force safe mode. Leaving safe mode requires new grants. Opening a project never installs or launches these scripts.

## API 1 contract

A .mpx file is a UTF-8 JSON manifest with an inline JavaScript function body. Use the exact fields in the three examples. API v1 accepts `panel`, `operation` and `importer`. Controls are bounded numeric sliders. The script receives these two arguments.

* `input` supplies API version, permitted operation names, 256 fresh UUID strings in `ids`, and slider values in `controls`. With `document.read`, `objects` lists object IDs, names, translation, scale and selection flags. Without that grant, assets already in the document cannot be addressed.
* `api.readFile()` returns one explicitly selected regular UTF-8 text file up to 1 MiB for importers with `file.read`. No directories, ambient file APIs, network grants, native callbacks or process APIs are offered. API v1 rejects a network request in the manifest. Separate Python automation clients use the command registry outside this JavaScript host. Blender add-ons require porting.

Return a version 1 command envelope with up to 512 commands. The worker allowlist covers `object.add`, `object.transform`, `object.rename` and `selection.set`. Allocate object and mesh IDs for new primitives from different unused entries in `input.ids`. Target only IDs already disclosed or allocated in the batch. The host parses and checks the response, supplies the undo label, and invokes the shared automation registry. Any unknown operation, invalid field, missing grant, changed selection or stale document aborts the edit. A preview cannot be reused.

API 1 is frozen. Existing packages keep the same input, limits and four operations.

## API 2

Set `"version": 2` in the manifest and in the returned envelope. The other manifest fields are the same. API 2 adds geometry, materials, modifiers, images and exports. It uses the operations of [document automation](PARITY_AUTOMATION.md), so a command means the same in the console, CLI, MCP, Python and an extension.

### Permissions

Nothing is granted by default. **Review package** lists each request and **Grant** allows the listed set for one document in one app session. An operation without its permission is refused, and so is any object, material, modifier or image that was not disclosed.

| Permission | Allows |
| --- | --- |
| `document.read` | `input.objects`: names, transforms and selection. Required by the other document reads. |
| `document.edit` | `object.add`, `object.transform`, `object.rename`, `selection.set` |
| `mesh.read` | `input.meshes`: geometry of the **selected** meshes only |
| `mesh.edit` | `mesh.add`, `mesh.replace`, `mesh.edit` |
| `material.read` | `input.materials`, `input.images`, and `materials` on each object |
| `material.edit` | `material.add`, `.set`, `.assign`, `.unassign`, `.texture`, `.clearTexture` |
| `modifier.read` | `modifiers` on each object |
| `modifier.edit` | `modifier.add`, `.set`, `.move`, `.remove`, `.apply` |
| `image.read` | One to eight PNG or JPEG files the user picks on every run |
| `document.export` | `document.export` requests |
| `file.read` | One text file per run. Importers only. |

`network` stays blocked.

### Input

* `input.ids` holds 256 fresh UUIDs. Take each new object, mesh, material and modifier ID from here, once.
* `input.objects[]` has `id`, `name`, `selected`, `mesh`, `translation`, `rotation` (XYZW), `scale`, and, when granted, `materials` (an ID or null per slot) and `modifiers`.
* `input.meshes[objectID]` has base64 `positions`, `counts`, `indices`, `uvs`, `colors` (when present), `materials`, `edges` and `edgeFlags`. One run can read 50,000 vertices and 200,000 corners.
* `input.materials[]` has `id`, `name`, `settings` and `textures`. `input.images[]` has `id`, `name`, `format`, `width`, `height`, `missing` and `supplied`. Image bytes and paths are never sent to a script.
* `input.operations`, `input.controls` and `input.file` work as in API 1.
* `api.decode(text, type)` turns a buffer into an array and `api.encode(values, type)` does the reverse. Types are `"f64"`, `"f32"` and `"u32"`.

### Buffers

| Buffer | Type | Content |
| --- | --- | --- |
| `positions` | f64 | x, y, z per vertex, in metres |
| `counts` | u32 | corners per face, 3 to 4096 |
| `indices` | u32 | zero-based vertex per corner |
| `uvs` | f32 | u, v per corner |
| `colors` | f32 | r, g, b, a per corner |
| `materials` | u32 | material slot per face, below 64, and an existing slot for `mesh.replace` |
| `edges` | u32 | two vertices per edge. Read only. |
| `edgeFlags` | u32 | seam and sharp flags per edge. Read only. |

### Commands

Optional fields are in brackets. An unknown field or setting is an error.

| Command | Fields |
| --- | --- |
| `mesh.add` | `id`, `meshID`, `name`, `positions`, `counts`, `indices`, [`uvs`, `colors`, `materials`] |
| `mesh.replace` | `id`, then the same buffers. Refused for skinned, shape-keyed, sculpted, curve and text meshes. |
| `mesh.edit` | `id`, `operation`, one of `vertices`, `edges`, `faces` or `target`, [`settings`] |
| `material.add` | `materialID`, `name`, [`settings`] |
| `material.set` | `materialID`, [`name`, `settings`] |
| `material.assign`, `material.unassign` | `id`, [`slot`], and `materialID` to assign |
| `material.texture` | `materialID`, `channel`, `imageID`, [`settings`: `wrap`, `filter`] |
| `material.clearTexture` | `materialID`, `channel` |
| `modifier.add` | `id`, `modifierID`, `kind`, [`name`, `enabled`, `index`, `settings`] |
| `modifier.set` | `id`, `modifierID`, [`name`, `enabled`, `settings`] |
| `modifier.move` | `id`, `modifierID`, `index` |
| `objects.set` | `ids`, [`visible`, `renderVisible`, `locked`], and [`part`: `place`, `light` or `camera`, with `settings`]. Gives back the `ids` that changed and those `skipped`. |
| `objects.material` | `ids`, [`slot`], and `materialID` to assign or `settings` to change the materials they have |
| `objects.modifier` | `ids`, `kind`, [`index` among those of this kind, `enabled`, `settings`] |
| `rig.getWeights` | `id`. Gives back `skeletonID`, `bones`, `joints` and `weights`: four bone numbers and four shares for each point. When points follow more than four bones, also `moreJoints` and `moreWeights` with four more for each point. |
| `rig.setWeights` | `id`, `skeletonID`, `bones`, `joints` (u32), `weights` (f32), [`moreJoints`, `moreWeights`: bones five to eight], [`indices`: only these points, counted from 0] |
| `rig.reduceBones` | `skeletonID`, `bones`, [`count`]. Without `count` these bones go. With it, at most that many of them stay. Gives back `before`, `after`, `points`, `removed` with the bones that took over, `notes`, `summary` and `shift`: how far the surface moves at `most`, in meters, with the clip, frame and object. |
| `character.hair` | `id`, `skeletonID`, [`style`, `finish` (`locks`, `cards`, `strands`), `length`, `volume`, `parting`, `curl`, `mess`, `density`, `seed`, `color`, `layers`, `swing`, `stiffness`, `overEyes`, `ribbonColor`]. Gives back `newBones`: how many bones the change gave to hair that had some before |
| `character.blink` | `id`, [`enabled`]. Lets a face blink by itself, or stops it. |
| `character.dress` | `skeletonID`, [`outfit` (`everyday`, `explorer`, `rider`, `winter`), `pieces`, `takeOff`, `looseness`, `length`, `sleeves`, `color`, `trim`, `triangles`, `replace`] |
| `character.ruffle` | `id`, `skeletonID`, [`place` (`waist`, `neck`, `sleeves`, `wrists`), `settings`: `layers`, `length`, `fullness`, `depth`, `evenness`, `flare`, `rise`, `opening`, `slit`, `facing`, `spread`, `points`, `top`, `start`, `lift`, `swirl`, `gathers`, `waves`, `over`, `swing`, `stiffness`, `symbolSize`, `symbolRows`, `symbols`, `print`, `edge`, `stitches`, `bloomers`, `color`, `trim`, `seed`, `triangles`] |
| `scene.arrange` | [`ids`, `collectionIDs`], `place` (`inside`, `before`, `after`), and `toObjectID` or `toCollectionID` |
| `modifier.remove`, `modifier.apply` | `id`, `modifierID`. Apply also bakes every modifier above it. |
| `volume.add` | `id`, `name`, `kind` (`smoke`, `fire`, `fog`), [`translation`, `settings`] |
| `volume.set` | `id`, [`kind`, `settings`], and [`keep`] with a new size: sides of the box that stay in place |
| `volume.emitter` | `id`, `sourceID`, [`enabled`, `settings`] |
| `volume.obstacle` | `id`, `sourceID`, [`enabled`] |
| `volume.removeSource` | `id`, `sourceID` |
| `particles.set` | `id`, [`starter` (`sparks`, `droplets`, `snow`, `bubbles`, `embers`, `burst`), `settings`] |
| `force.add` | `id`, `name`, `kind` (`wind`, `vortex`, `attraction`, `turbulence`), [`nearID`, `settings`] |
| `force.set` | `id`, [`kind`, `settings`] |
| `shatter.break` | `id`, [`settings`] |
| `shatter.set` | `id` of a piece or the original, `settings`: `strength`, `mass` |
| `particles.remove`, `force.remove`, `shatter.restore` | `id` |
| `key.move`, `key.scale`, `key.handle`, `key.remove` | Keys by [`clipID`, `ownerID`, `curves`, `keys`, `fromFrame`, `toFrame`], and [`frames`, `value`, `axes`] to move, `pivotFrame` and `factor` to scale, or `side`, `slope`, [`axis`, `weight`, `aligned`] to turn a handle |
| `curve.edit` | `operation`: `insert`, `interpolation`, `ease`, `copy`, `cut`, `duplicate`, `extrapolation`, `addModifier` or `clearModifiers`, with keys chosen the same way |
| `marker.edit` | `operation` (`add`, `update`, `remove`), `markerID`, [`clipID`, `name`, `frame`, `cameraID`, `clearCamera`] |
| `clip.set` | [`clipID`, `name`, `startFrame`, `endFrame`] |
| `composite.get` | none. Returns `usedInRenders`, `nodes`, `links` and `outputID` |
| `composite.look` | `look`, [`objectIDs`, `distance`] |
| `composite.add` | `nodeID`, `operation`, [`name`, `settings`, `objectIDs`, `materialIDs`, `afterID`, `fromID`, `x`, `y`] |
| `composite.set` | `nodeID`, [`name`, `settings`, `objectIDs`, `materialIDs`, `x`, `y`] |
| `composite.source` | `nodeID`, [`name`, `sceneID`, `viewLayerID`, `cameraID`, `imageID`] |
| `composite.edit` | `operation`: `connect`, `disconnect`, `output`, `remove`, `duplicate`, `mute`, `unmute`, `tidy`, `useInRenders`, `skipInRenders` or `clear`, with [`nodeID`, `fromID`, `input`, `newNodeID`] |
| `mesh.paintColors` | `id`, `positions` (three numbers for each place in the world), `radius`, [`strength`, `hardness`, `color` (linear), `mode`: `paint`, `erase` or `smooth`, `wholeFaces`, `mirror`, `faces`, `paletteColor` in place of `color`] |
| `mesh.fillColors` | `id`, `color` (linear), [`faces`] |
| `palette.get` | none |
| `palette.edit` | [`look`, `looks` (`name`, `like`, `rename`, `remove`), `swatches` (`name`, `color` as `#6b4a2f`, `roughness`, `metallic`, `looks`, `rename`, `remove`), `links` (`material`, `color`), `fills` (`object`, `color`, `faces`), `collect`, `remove`] |
| `document.export` | `stem`, `format`, [`ids`, `frame`, `sidecars`] |

Texture channels are `baseColor`, `normal`, `occlusion`, `metallicRoughness` and `emissive`.

`mesh.edit` indices are zero-based in the order of `input.meshes`. An earlier edit in the batch changes that order. Use `"target": "result"` for the components the previous `mesh.edit` of that object produced, or `"target": "all"`.

| Needs | Operations and settings |
| --- | --- |
| Faces | `extrude` distance, [individual] · `inset` thickness, [depth] · `poke` [offset] · `subdivide` [cuts 1–4] · `spin` [axis, degrees, steps] · `flipNormals` · `shadeSmooth` · `shadeFlat` · `uvProject` [method planar, box or cylindrical, scale, axis] · `uvUnwrap` [angleDegrees, textureSize, paddingPixels], all faces only |
| Edges | `bevel` width, [segments 1–8] · `loopCut` [count, slide] · `bridge` [twist, cuts] · `fill` · [`gridFill`](PARITY_GRID_FILL.md) [span 0–4095, offset, simple] · `split` · `dissolve` · `markSharp` · `clearSharp` · `markSeam` · `clearSeam` |
| Vertices | `merge` · `weld` [distance] · `dissolveVertices` |
| `all` | `cut` points as one list of x, y, z, [closed, through, direction]. See [Cut and bevel](CUT_AND_BEVEL.md) |
| Any | `translate` offset · `rotate` degrees, [axis] · `scale` factors · `delete` · `smooth` [factor, iterations] · `sphere` [factor] · `shrinkFatten` distance · `triangulate` · `recalculateNormals` |

`translate`, `rotate` and `scale` also accept a `pivot`, which defaults to the object origin. Their offsets, axes and pivots are in world space. Distances, widths and positions elsewhere are in the object's own space.

Material settings are `baseColor` (RGBA), `metallic`, `roughness`, `normalScale`, `occlusionStrength`, `emissive`, `doubleSided`, `clearcoat`, `clearcoatRoughness`, `sheenColor`, `sheenRoughness`, `transmission`, `ior`, `dispersion`, `iridescence`, `iridescenceThicknessNM`, `surfacePattern`, `patternScale`, `subsurface`, `subsurfaceColor`, `alphaMode` (`opaque`, `mask`, `blend`) and `alphaCutoff` (mask only).

Settings of smoke, fire and fog have the names of the MCP `scene_volume` tool, and the app checks both in the same place. An emitter takes `smoke`, `heat`, `fuel`, `speed`, `inheritsMotion`, `startFrame` and `endFrame`. Smoke and fire show after a bake, which only the tool `volume_bake` makes.

Settings of particles, forces and shattering have the names of the MCP tools `object_particles`, `force_field` and `object_shatter`, and the app checks both in the same place. `sizeOverLife` and `colorOverLife` are one flat list of numbers: life and factor, or life, red, green, blue and opacity, for each point.

Modifier kinds and settings use the names of the MCP `modifier_add` tool.

| Kind | Settings |
| --- | --- |
| `array` | count, offset, rotationDegrees, scale |
| `bevel` | width, segments, filter, angleDegrees |
| `boolean` | targetObject (required), booleanOp |
| `decimate` | ratio, preserveBoundaries |
| `displace` | strength, noiseScale, octaves, seed |
| `mirror` | axis, weldCenter, weldTolerance, bisect |
| `remesh` | voxelSize, maxResolution |
| `screw` | angleDegrees, steps, screwOffset, axis |
| `shrinkwrap` | targetObject (required), axis, negativeDirection, bidirectional, surfaceOffset, maxDistance, strength |
| `simpleDeform` | deformMode, axis, angleDegrees, factor |
| `smooth` | factor, iterations |
| `solidify` | thickness, offset, createRim |
| `subdivide` | levels, viewportLevels, preserveBoundaries, pinBoundaryCorners |
| `transfer` | targetObject (required), transferChannel, maxDistance |
| `weightedNormal` | normalMode, normalWeight, normalThreshold, keepSharp |
| `weld` | weldTolerance, connectedOnly |
| `wireframe` | thickness, replaceOriginal |

Lattice, hair and particle modifiers can be listed, enabled, moved, applied and removed. Their settings are not exposed.

### Exports

A script never writes a file. `document.export` names a `stem` of letters, digits, hyphens and underscores and a `format` of `glb`, `gltf`, `fbx`, `obj`, `usda` or `usdz`. It cannot give a path. `ids` limits the export to those objects. Without it, the whole scene is exported. A run can request 16 files.

All exports use the document as it is after the batch's edits. The app lists the files, object counts and conversion losses. The user approves each loss and names a new folder. The host writes to a hidden folder beside it, then makes everything appear with one exclusive rename. An existing file, folder or link at that name is refused. If the edit fails, the files are removed. **Undo** reverses the edit but leaves exported files in place.

### Limits and failures

The script is limited to 64 KiB and the reply to 8 MiB and 512 commands. A mesh result is limited to 500,000 vertices and two million corners. The host stops between commands after 30 seconds of its own work. A long single operation, such as one large modifier bake, finishes first.

The whole batch is staged on a copy. A crash, timeout, refused command or invalid value leaves the document unchanged. An accepted batch is one undo step. The Extensions window shows the index of the refused command and the reason. The script does not receive it.

An app version without API 2 reports a catalog containing an API 2 package as damaged. Remove those packages before going back to an older version.

Split normals, images made by a script and STL, PLY or Alembic export are outside API 2.

## Runtime boundaries

Each preview launches a fresh child with a standalone macOS JavaScriptCore context, an empty environment, root working directory and closed inherited descriptors except private standard streams. The host passes bounded JSON through unlinked files. It enforces a 100–10,000 ms wall deadline, polls resident memory every 8 ms with a 192 MiB threshold, limits replies to 1 MiB for API 1 and 8 MiB for API 2, and kills expired or cancelled workers. The child sets CPU and output file limits. Memory sampling can miss brief spikes. Two consecutive execution failures suspend the grant until reviewed again. Activity history keeps 64 process-local entries with validated IDs, timestamps and host status codes. Worker exception strings, file contents and paths stay out of the activity history.

The app starts only `Contents/Helpers/macpoly-extension-worker`. Neither the app executable nor the CLI interprets extension code. Before handing over input the host checks the suspended process's code signature, bundle ID, runtime metadata and sole entitlement, `com.apple.security.app-sandbox`. A host with a signing team also checks the worker’s team and Apple trust anchor. Ad-hoc builds cannot establish a publisher identity. A missing or invalid worker blocks extensions. Normal app and CLI operations remain independent of it.

macOS provides [App Sandbox](https://developer.apple.com/documentation/xcode/configuring-the-macos-app-sandbox) for the helper with no network or user-selected file entitlements. The host reads only the explicitly chosen file and sends its contents. The OS still permits some access, including the [worker’s own container](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox). Before evaluating script code, the unprivileged worker sets and reads back hard and soft [resource limits](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/setrlimit.2.html) of zero for new descriptors, child processes and core dumps. Open streams remain available. Descriptor limits alone cannot restrict all path operations or prevent replacement of the running process image. Only use trusted scripts. An engine compromise, malicious local replacement on a development machine, or every possible channel of communication is outside the verification below.

## Q31 and Q34 verification

Build the app after running `Scripts/bootstrap.sh`. Use a normal user session. A pre-existing outer process sandbox can prevent macOS from initializing the worker's sandbox. Exercise the signed binary embedded in the app, then repeat the checks on the staged distribution. For the probe, keep the original compiled modules in `products` when replacing `worker` with the staged path.

```sh
set -eu
products=.build/DerivedData/Build/Products/Debug
worker="$products/MacPoly.app/Contents/Helpers/macpoly-extension-worker"
scratch=$(mktemp -d)
printf 'external test only\n' > "$scratch/canary"
test -r "$scratch/canary"
codesign --verify --strict "$worker"
codesign --display --entitlements - "$worker"
env -i "$worker" --check-isolation "$scratch/canary"
xcrun swiftc -swift-version 6 -parse-as-library -target arm64-apple-macos15.0 \
  -I "$products" -I Sources/PolyGeometry/include -L "$products" \
  -lPolyExchange -lPolyEvaluation -lPolyAutomation -lPolyCore -lPolyGeometry -lc++ Scripts/Parity/extensions.swift -o "$scratch/extensions"
"$scratch/extensions" Examples/Extensions "$worker"
```

The native self-test requires OS permission denial for opening the readable canary outside the helper directory and connecting to the loopback address. It checks new file and socket creation after lowering limits and rejects a successful spawn of `/usr/bin/true`. Success returns zero. The probe tests all four samples, hostile API 2 scripts, export withdrawal, refusal of an unrelated executable, unauthorized inputs and operations, interrupted work, undo, stale approval, one-shot review, cancellation ownership, bounded restarts and safe-mode reopen.

Packaging re-signs the worker with its own entitlement before signing the host. The package manifest and benchmark identity carry its digest. A local ad-hoc check provides no Developer ID, notarization, clean-account installation or upgrade evidence. Verify these independently, including a new worker launch after upgrade.
