# Character Studio over MCP

Use one MacPoly MCP connection for inspection, review and acceptance. The tools work on characters already in the scene, including bodies created by Character Studio through `NewFigure.add`. They require a mesh that carries its own recognizable human armature. Hair and garments bound to that armature are separate parts.

The examples below are arguments to `tools_run`. With the full tool list, call the named tool directly with the contents of `settings`. Search for `character_studio_inspect`, `character_studio_review` or `character_studio_apply` with `tools_find`.

## Inspect and measure

```json
{"tool":"character_studio_inspect","settings":{}}
{"tool":"character_studio_inspect","settings":{"character":"Ada"}}
```

The first call lists names and UUIDs. Use a `characterID` or `skeletonID` from that list when names overlap. The second call includes the project revision, lock state, bone count, bound parts and motion clips. It does not change the selection, document or history.

Read `state.measurements` in meters. The server visits the current base body vertices and reads the armature's rest matrices with its current placement. It excludes separately modeled hair, clothes and props. Shape key weights, pose, animated transforms and modifiers can change what a particular frame looks like.

| Field | How to read it |
| --- | --- |
| `height`, `span`, `depth` | Extents along the character's up, side and forward axes. Span includes outstretched arms. |
| `hips`, `chest`, `head`, `left`, `right` | World coordinates of joint origins. Left and right belong to the character. |
| `hipHeight`, `hipWidth`, `shoulderWidth` | Height of the hips joint above the lowest body vertex, distance between thigh origins, and distance between upper-arm origins. |
| `left.armLength`, `left.legLength` and right equivalents | Shoulder through elbow to wrist, and hip through knee to ankle. |
| `headWeightedSize` | Extents of vertices whose strongest weight follows the head joint, when present. This is an approximation of head size. |
| `vertices`, `weightedVertices`, `triangles` | Base topology and number of vertices with a positive skin weight. |

Use `state.face` for the stored preset, settings, look and base sliders. A mixed expression can have a null look. A body without a fitted face still supports measurements. `state.shapeKeys` lists each key's name, UUID, base weight, range, mute and solo state. Use `mesh_points` with a frame for evaluated positions and `motion_check` to check motion clips.

## Review changes before applying them

For a fitted face with expression sliders and the jawOpen shape key, a combined proposal can look like this.

```json
{"tool":"character_studio_review","settings":{"character":"Ada","heightMeters":1.82,"face":{"eyeTilt":0.25,"look":"smirk","amount":0.45},"weights":{"jawOpen":0.2}}}
```

Give at least one change. The server prepares native document commands and simulates them on a private copy. Review returns `before` and `after` in the same format as the inspection's `state`, along with the project ID, revision, semantic hash, undo label and a single-use `checkpoint`.

- `heightMeters` applies a uniform scale factor about the body origin to reach the requested base mesh height after any face changes. It preserves existing proportions, skin data and rig animation. For a different build, use the Studio creation controls or `character_add`.
- `face` accepts the settings of `character_face` except the target. A preset or reset sets the starting shape. Individual values from −1 to 1 adjust that shape. Choosing a look resets the other expression sliders. Shaping requires an editable, unique body mesh.
- `weights` sets base shape key weights by exact name or UUID within the reported range. A slider, driver or clip can also influence the displayed result. Check the frame before judging a change.

Show the proposed differences to the person. If they decline, stop. A new successful review replaces the pending checkpoint. Only after they approve that change, use the exact returned checkpoint on the same connection.

```json
{"tool":"character_studio_apply","settings":{"checkpoint":"<returned checkpoint>","accept":true}}
```

Apply accepts only those two arguments. It checks the document identity, revision, semantic hash, read-only state and locks, then submits the reviewed commands through the host in one guarded undo step. The checkpoint is consumed on a matching accepted attempt. After an intervening edit, failed attempt or reconnection, inspect again and obtain fresh approval. Use `session_wait` if the person has control. The acceptance flag records the caller's decision and cannot grant edit permission or independently prove a person's consent.

The checkpoint exists in memory for the review. It does not create a saved copy of the scene. If the accepted edit is still the latest step, `scene_undo` can take it back. Check `scene_history` first when others are working. These three tools belong to the MCP session and are excluded from the scripting API. Existing tools such as `character_hair`, `character_dress`, `character_hands`, `character_moves` and `face_slider_edit` make their own edits and do not use the pending checkpoint.

## Capture the committed result

Use the existing render tools with the same frame and clip before and after an edit. Pick a clip from inspection and a camera that frames the character for `render_frame`. The contact sheet shows the whole scene from four views.

```json
{"tool":"render_frame","settings":{"clip":"Ada Idle","frame":0,"width":768,"height":1024,"engine":"raster","includeBase64Image":true}}
{"tool":"render_multiview_contact_sheet","settings":{"clip":"Ada Idle","frame":0,"width":1024,"height":1024,"includeBase64Image":true}}
```

These examples return inline images and omit output paths. They capture the current scene, so a pending numeric review is invisible until applied. Keep file output, camera edits, saving and export separate and use their normal permissions.
