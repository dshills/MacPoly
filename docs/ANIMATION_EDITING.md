# Animation Editing

One edit engine serves the dope sheet, the graph editor and automation. It works on clip tracks (position, rotation, scale, bones, shape weights, light, focal length) and on property curves (materials, modifiers, constraints, custom properties and more).

## Keys

- **Move** shifts keys in time and value. Moved keys replace unselected keys at the same time. Two selected keys never merge: the edit is refused.
- **Scale timing** stretches selected keys around a pivot frame. Select both ends of a weighted curve and drag the edge of the selection to keep its shape. For example, doubling the time between two keys halves their handle slopes and keeps the weights. A selected key on the pivot stays in place but its slopes change too. Unselected keys keep their handles, so check the transitions at the edges of your selection.
- Values stop at the limit of their property, such as 0 to 1 for a shape weight. A scale curve may not pass through zero.
- When pasting an animated object without its parent, MacPoly preserves its position keys in the destination space. If the parent moves, or a change of axes or modifiers prevents a faithful paste, copy the parent with the object or bake the motion first.

- Rotation values are degrees about X, Y and Z.
- Locked objects and read-only documents refuse edits. A refused edit changes nothing.

## Copy and paste

Copies keep handles and eases. Paste puts the first key at the chosen frame, on the channels the keys came from or on one other object. Bones, shapes and constraints match by name. Channels without a match are left out and named. One copy holds up to 20,000 keys.

## Handles

A handle has a slope in units a second and a weight, the share of the segment it spans (a third by default). Aligned handles turn together. Rotation has no handles, because it takes the shortest turn.

## Easing

An ease shapes one linear segment and belongs to the key that starts it. The shapes are Sine, Cubic, Back, Bounce and Elastic, each In, Out, or In and Out. Back and Elastic go past the keys, also for rotation. A property that has a limit stops there. Choosing Step or Smooth removes the ease.

## Curve modifiers

Modifiers apply from top to bottom, up to 32 for each curve.

| Modifier | Effect |
| --- | --- |
| Scale and Offset | Multiplies, then adds |
| Limit | Keeps the value between two bounds |
| Wave | Adds a sine wave |
| Noise | Adds smooth random motion. The same seed gives the same motion, and each axis moves on its own |
| Stepped Time | Holds the curve and the modifiers above it for a time |

Rotation takes Stepped Time only.

## Outside the keys

Constant, Cycle, Ping-Pong, Continue Slope, and Cycle with Offset, where each run starts from where the last one ended. Rotation takes the first three.

## Camera markers

A timeline marker can bind a camera. From its frame on, the shot camera is that camera, until the next marker with one. Before the first such marker, and without any, the scene's active camera is the shot camera. Deleting a camera keeps its markers and removes the binding.

## Files

Eases, Noise, Stepped Time, Continue Slope, Cycle with Offset and camera bindings need MacPoly's package reader 1.16 (`animation-editing.v1`). Files without them ask for no newer reader than before.

GLB holds keys only. MacPoly samples a clip on every frame when it has eases, handles, modifiers or a curve that goes on outside its keys within the frame range, and names this before export. FBX and BVH always store sampled motion. USD samples as finely as the motion needs and keeps the jump of a Cycle whose last key differs from its first. A bake keeps the markers. GLB, FBX, USD and `.blend` leave out camera changes at markers and name them before export. A clip that holds only markers keeps its own keys in a `.blend` file.

## Automation

| MCP tool | Use |
| --- | --- |
| `animation_curves` | List curves, keys, handles, eases and modifiers |
| `animation_edit` | `move`, `scaleTime`, `handle`, `interpolation`, `ease`, `delete`, `copy`, `duplicate`, `cut`, `modifiers`, `extrapolation`, `insert` (an exact value, also the first key of a bone or property), `editableCopy` |
| `animation_markers` | `inspect`, `add`, `update`, `remove`, with camera binding and the shot camera at a frame |
| `animation_strips` | `inspect`, `add`, `set` (speed, repeats, backwards, fades, blend, strength), `move`, `trim`, `fade`, `split`, `duplicate`, `delete`, `mute`, `muteLayer`, `soloLayer`, `renameLayer`, `editKeys` |
| `animation_clip` | List clips, rename one, change its frame range or rate, and choose the one that plays |

Scripts and `build_steps` have commands for the same edits, which accept and refuse the same values: `key.move`, `key.scale`, `key.handle`, `key.remove`, `curve.edit`, `marker.edit` and `clip.set`.

Each edit is one undo step. Choose keys by UUID, or by object, curve and frame range:

```json
{"operation": "copy", "object": "Crate", "fromFrame": 0, "toFrame": 24, "toTimeFrame": 48, "toObject": "Barrel"}
```
