# UV island and point editing

This page covers the selection rules and the UV Tools menu. See [Editing UVs](UV_EDITING.md) for dragging, relaxing, stitching and packing.

In the 2D UV editor, choose the edit map and a selection mode in the first toolbar. **Faces** is the default.

| Mode | Click behavior |
| --- | --- |
| Point | Pick the nearest point within seven screen points. Matching corners at the same mesh vertex on the same island move together. Selected points appear yellow. |
| Edge | Pick the nearest edge. Both of its points are selected. |
| Face | Pick the polygon under the pointer. |
| Piece | Pick a polygon and expand to all connected faces on its UV island. |

Shift-click to add or remove picks. Shift-clicking a partially selected island completes it. Point selection replaces face selection and vice versa. For overlapping faces the first hit in mesh order wins. For exactly coincident points the first hit in corner order wins.

To expand existing faces or points, choose **UV Tools → Select Linked UV Islands**. This uses the same connectivity as packing. A marked seam, missing twin or a difference greater than 0.0001 on either UV axis at either shared endpoint ends traversal. UV overlap alone cannot connect two islands. Selection applies to the active mesh and leaves undo history unchanged.

## Straighten or mirror

* To straighten a row, choose **Point** and Shift-click the points. **UV Tools → Align V (Horizontal)** sets their V coordinates to the midpoint of the selected V range. **Align U (Vertical)** does the same on U. Selecting every corner of a face blocks alignment to avoid flattening the face.
* Choose **Flip U** or **Flip V** to mirror around the center of the combined selection bounds. To mirror islands around their individual centers, select and flip them separately.
* **Move to Tile** and **Rotate 90°** are also in **UV Tools**.

Each edit uses one undo step. Transforms move selected pinned points while preserving their pin flags and other UV maps. Shared mesh instances see the same edit. Check the overlap and flipped-face overlays after moving UVs.

## Selection check

The [probe](../Scripts/Performance/Islands.swift) builds two 32 × 32 UV islands on one contiguous plane. It verifies exactly 1,024 face IDs and 4,096 corner IDs in every trial. A local M4 Pro run measured the previous face-by-face picking workflow at 1,024 picks and 2.680 ms versus one island pick and 0.228 ms. Times are median CPU elapsed time over nine trials after warmup. The baseline reconstructs face bounds and containment tests with known centroids and omits per-candidate corner allocations. The island path calls the new picker directly. Both exclude input, drawing and scene reevaluation.

The initial measurement compiled the new picker alongside the probe against the same Release libraries from `a90d967`. To compare independent Release builds, point the first and second paths below at the corresponding products.

```sh
old=.build/modeling/baseline/Build/Products/Release
new=.build/artist/Release/Build/Products/Release
out="$(mktemp -d)"
probe() {
    local lib="$1" name="$2"
    shift 2
    xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 \
        -I "$lib" -L "$lib" -I Sources/PolyGeometry/include \
        -lPolyCore -lPolyGeometry -lc++ -lz "$@" Scripts/Performance/Islands.swift -o "$out/$name"
    "$out/$name"
}
probe "$old" before -DBASELINE
probe "$new" after
```

[UVCanvasSelectionTests](../Tests/PolyCoreTests/MeshLayerTests.swift) cover seam and UV splits, active-layer picking, toggles, flips, alignment, pin preservation, stale seeds and undo/redo.
