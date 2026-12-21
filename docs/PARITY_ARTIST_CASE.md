# Q11 · Hinged case authoring regression

The [artist case](../Scripts/Parity/artist_case.swift) builds the [Side A player](../Scripts/Parity/enclosure.swift) with an editable two-tone badge on the front shell. The case includes a beveled cube body, a pivoted lid with child objects, a Boolean speaker port repeated nine times, and a leather grip projected onto an editable Bézier guide and deformed by a lattice.

![Hinged record player with the edited badge](milestones/Artist.png)

The local AppKit smoke in `Scripts/Parity/keyboard.py` also invokes menu handlers on real edit selections. It checks incomplete and corrected bevel dimensions, a knife crossing two faces, selecting the second vertex rail, a 12 mm constrained extrusion and undo after each action.

## Reproduce

Build the libraries and the CLI for the same configuration first. From the repository root, choose a fresh output location.

```sh
out=$(mktemp -d "$PWD/.build/artist-replay.XXXXXX")
export MACPOLY_DERIVED_DATA="$PWD/.build/artist/DD"
bash Scripts/Parity/artist_case.sh "$out/Artist.macpoly" Debug
```

The default build location is `.build/DerivedData` and the default configuration is Release. The runner never replaces a preexisting document. Within its own new package it performs a second coordinated save to verify replacement.

## Modeling sequence

1. Add a 720 × 66 × 24 mm cube blank above the handle. Delete the top face.
2. Select the four open edges and use **Extrude Boundary Edges and Move** by 66 mm along world Y. Use **Fill Boundary Loop** on the new rim.
3. Select the lower and upper horizontal edges of the front. Use **Knife Between Edges** at 50% on both edges. The cut crosses two quads and selects two new edges.
4. Use **Vertex Slide** to move the central crossing one quarter of the way toward its right neighbor. The new tip sits 90 mm right of center.
5. Assign vermilion to the two right front faces and retain brushed brass elsewhere. Unwrap and pack the UVs.

For each topology or slide edit, the runner cancels a preview, checks the original selection and scene, confirms a second preview, then verifies a single undo and redo. After the final reopen the badge must be one closed, positive-volume component with both finishes and unchanged mesh and UV data. It must have no degenerate, intersecting or unmapped faces and no flipped, collapsed or overlapping UV faces.

## Revision and results

After reopening the first save, the runner increases the guide radius from 98 to 105 mm. Only the guide and the grip may change geometry, and the grip must change. It reorders the grip modifiers, disables projection, applies the lattice, checks undo and redo, and restores the editable stack. It changes the hinge from −100° to −104°, saves again, and checks that the hinge and revised controls persist. A fresh reference evaluation must reproduce the revised grip.

The local Debug run reported 119 objects, 36,526 visible triangles, a 336-vertex grip, 12 badge faces and six UV islands. The CLI checked 124 package members and 113 meshes with zero errors and warnings. The original Side A run retained 118 objects and 36,500 visible triangles.

This scripted test exercises document transactions, mesh previews, evaluation and file I/O. A timed independent artist session through the graphical interface and hardware input testing remain separate checks.
