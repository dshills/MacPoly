# Dissolve Faces and Triangles to Quads

In **Edit mode**, choose **Face Domain** and select adjoining faces. Open **Mesh → Dissolve Faces…** or **Mesh → Triangles to Quads…**. Both are also in the command palette. Set the angle limit and choose which boundaries to keep. Apply once to update all participating meshes. Undo restores the original geometry and selections together.

- **Dissolve Faces** removes edges inside connected regions. It keeps every perimeter vertex and removes only vertices that lose their last incident edge. A protected edge that would be bypassed through other faces in the same region stops the operation. Split the selection along that edge. A region with holes, a pinched boundary, reversed faces or no outer loop also stops the edit.
- **Triangles to Quads** pairs neighboring selected triangles. The face limit measures the angle between normals. The shape limit measures the greatest deviation from a right angle. Both default to 40°. Concave and folded candidates are excluded. The best combined angle score wins, with edge ID breaking ties. **Deselect new quads** keeps the remaining selected faces.
- **Keep boundaries** protects material changes, marked seams, sharp edges, creases, smooth or split normal discontinuities and UV or color differences. Every UV and color layer participates, including inactive UVs and pin flags. All protections start enabled. Turning a comparison off permits losing that boundary. The region uses the first source face's material and shading. A paired quad uses the second in mesh order. Surviving outgoing corners carry their original IDs, UVs, colors and split normals.

## Reference check

The [Blender script](../Scripts/Parity/face_merge.py) runs the actual edit operators on generated grids, a sloped patch, skewed triangles, disconnected selections, limited selections and four protected boundaries with each comparison enabled or disabled. Blender 5.3.0 and 5.3.1 emitted byte-identical [reference cases](../Fixtures/Parity/face-merge.json). The native [FaceMergeTests](../Tests/PolyCoreTests/FaceMergeTests.swift) matched all 18 cases for vertex count and positions, edge endpoints, seam and sharp flags, face winding up to cyclic rotation, UVs, material slots and result selection.

Regenerate the reference in a temporary file with either Blender executable.

```sh
out=$(mktemp)
"$blender" --background --factory-startup --disable-autoexec --threads 1 --python-exit-code 7 \
  --python Scripts/Parity/face_merge.py -- "$out"
cmp "$out" Fixtures/Parity/face-merge.json
```

These comparisons do not establish general Q11 parity. Blender exposes optional degree-two perimeter removal and a topology influence control. Neither is implemented here. The native pairing order may differ on competing diagonals and irregular meshes. Blender's triangle comparison toggles default off. The reference explicitly enables the comparisons being tested. Dissolve comparisons use simple regions with `use_verts=False`. The native boundary protections during dissolve are additional safeguards. Separate native checks cover custom layers, creases, stale IDs, invalid angles, holed regions and multi-object undo and redo.
