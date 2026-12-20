# Q11 · Dissolve Vertices

In **Edit → Vertex** mode, select the points to remove. Choose **Mesh → Dissolve Vertices** or search for **Dissolve Vertices** in the command palette. The status banner reports the number removed. The result stays in Vertex mode with the dissolved points deselected. Undo restores every participating object and its selection in one step.

On a subdivided plane, selecting the middle point of four neighboring quads creates a single eight-sided face. A selected boundary point shortens the rim. A point on a two-edge chain between faces shortens the chain on both sides and keeps the faces separate. The command also removes isolated selected points.

## Protected geometry

Dissolve keeps the surviving positions, masks, edge flags, material assignments and source corner samples, including named UV and color layers, pins and split normals. New edges spanning a shortened chain replace its original edge IDs. Each changed face receives a new ID with a mapping from its source faces. Values at removed points are discarded, so the interpolation inside the new faces can change.

The whole edit stops if any participating mesh would lose a marked seam, sharp edge, crease or pinned point, cross discontinuous UV, color or normal samples, or combine faces with different materials or shading. Check inactive maps too. Deselect the affected points or resolve the conflicting attributes first.

The supported profile uses the default vertex dissolve action. It excludes wire chains, split-face variants, regions enclosing unselected edges, holed or self-touching output faces and new polygons above 8192 corners. A dissolve that reverses an incident face, leaves too few points or fails mesh validation is rejected. Existing binding, editability and memory checks apply.

## Blender comparison

From the repository root, run the probe and compare it with the committed reference.

```sh
BLENDER=/Applications/Blender.app/Contents/MacOS/Blender
mkdir -p .build/parity
"$BLENDER" -b -t 1 --factory-startup --disable-autoexec --python-exit-code 1 \
  --python Scripts/Parity/vertex_dissolve.py -- .build/parity/vertex-reference.json
cmp Fixtures/Parity/vertex-dissolve.json .build/parity/vertex-reference.json
```

Blender 5.3.0 and 5.3.1 generated identical references for 14 cases, including a cube corner, adjacent and disconnected selections, two-sided chains and open boundaries. `PolyCoreTests/VertexDissolveTests` compares the surviving vertex identities and positions, edge counts, oriented face cycles and selection. It ignores polygon ordering and the starting corner of each cycle. All 14 matched. The suite also checks layer and pin protection, remapping, deterministic replay, scratch refusal, native mesh round-trip and atomic undo and redo.
