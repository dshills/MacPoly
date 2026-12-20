# Adding sculpt levels and creating empty grooms

These follow-ups address the P15 inventory findings for `object.multires_subdivide` (Q17) and `object.curves_empty_hair_add` (Q18). The historical inventory stays unchanged.

## Sculpt an existing surface at a higher level

In **Sculpt surface**, choose **Subdivide to level …**. The command always appends one level above the highest detailed surface, including when the cage is displayed. It activates that level, retains existing sparse displacements, masks and saved brushes, and gives each face set its four child faces per parent. Hidden faces participate in subdivision. Undo returns to the prior active level.

The same operation is available as `mesh_multires` with `action = subdivide`. A missing sculpt, changed cage, locked linked user, populated groom, exhausted six-level limit or exceeded subdivision budget prevents the edit. Use a separate copy without guides to change topology under a groom.

## Start a groom without generating hair

Select a mesh and open **Groom → Create empty groom**. Adjust children, clump and material settings before adding guides. In Object mode enable **Plant in viewport** and click the surface to place one root. Escape before release cancels. **Add guides** distributes a batch across the surface and retains previous root IDs and edits. Each click or batch is one undoable operation. The layer belongs to its emitter. MacPoly supports one groom per mesh object.

Use `mesh_groom` with these actions.

| Action | Behavior |
| --- | --- |
| `empty` | Create a layer without roots. `bind` still requires a positive count. |
| `inspect` | Return zero guides, zero segments and a null first root on an empty layer. |
| `plant` | Supply world-space `points` and positive `maxDistance` in emitter-local meters. A single miss cancels the batch. |
| `append` | Supply a positive `count` and optional `seed`. Existing guide IDs, lengths and styles are preserved. |

Both planting operations accept `length`, `rootRadius` and `segments`. The existing 100,000-guide and 500,000-segment limits include earlier batches and children. Empty grooms emit no geometry. Brush, rebind and simulation operations require guides.

Empty layers use the existing binary groom header with a count of zero. While any layer is empty, `empty-groom.v1` raises the required reader to 1.12.0 because earlier readers reject zero. Populated grooms and multiresolution keep the 1.6.0 floor when no other features raise it. Tests save, reopen, populate and reopen again.

## Evidence and limits

With `BLENDER` set to Blender 5.3.1 build `6dba84d904e6`, run from the project root.

```sh
"$BLENDER" --background --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/brush_operators.py -- "$PWD/.build/brush-operators.json"
cmp .build/brush-operators.json Fixtures/Parity/BrushGaps/reference.json
```

Two headless captures matched byte for byte. `BrushOperatorTests` compares the reference counts and prints the native relief peak and measured groom root drift. The test starts with a two-meter plane and reshapes level two with a radial relief of peak height 0.125 m. Both workflows advance from 25 vertices and 16 quads to 81 vertices and 64 quads while viewing the cage. MacPoly's existing pinned-corner Catmull–Clark step yields a peak of 0.109375 m. Blender's default multiresolution operator yields 0.108180091 m. The 1.195 mm difference remains open. Tests verify exact native replay at the previous level and agreement with independent native subdivision at the new level.

Both groom workflows start at zero and reach two guides. MacPoly's two planted roots showed zero measured drift after doubling the surface coordinates. The existing 10,000-guide test over six poses measured maximum root drift of 2.49 × 10⁻¹⁶ m rounded up. `BrushOperatorStorageTests` and `BrushOperatorToolTests` cover persistence, undo, failure atomicity and the headless commands. These checks do not establish Blender's full deformation or hair-object semantics.
