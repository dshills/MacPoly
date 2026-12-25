# Editing UVs

The map on the left of the UV & Materials workspace shows the surface of the active object laid flat. The square is the image. U runs to the right and V runs down.

## Select

Choose **Points**, **Edges**, **Faces** or **Pieces** above the map, or press 1 to 4.

* Click to select. Shift adds or removes, Command removes.
* Drag from an empty place to select with a box. With the Select tool, a drag always draws a box. Turn on **Lasso** to draw around things instead.
* Corners that share a vertex and a place on one piece are one point and move together.
* When you select edges on an outline, their partners on other pieces are marked. **Matching edges** under Show turns this off.

## Move, turn and scale

Use the same tools and keys as on the 3D canvas.

| Input | Result |
| --- | --- |
| W, and E or R in Object mode | Move, Rotate and Scale tools with handles |
| G, S, Shift-R (or R in Edit mode) | Start moving, scaling or turning at the pointer. Click or press Return to apply. |
| X or U, Y or V | Keep to one direction |
| Numbers | Exact value for the running drag |
| Escape | Cancel |
| Shift-Tab | Snapping on or off |
| F, Shift-F | Show the selection, or the whole tile |

The row below the map has exact numbers for the place, size and turn of the selection. **Snap** stops on pixels of the image, on other points or on a grid. The 3D canvas follows a drag, and each drag is one undo step.

## Change pieces

| Command | Result |
| --- | --- |
| Split | The selected faces become a piece of their own. |
| Rip | Opens a piece along the selected edges, or around the selected faces. An edge that touches no outline needs a second edge next to it, because one alone cannot open. |
| Stitch | Moves the piece on the other side of the selected edges here and joins it. A pinned piece stays, then the one with the selection, then the larger one. |
| Weld | Joins the selected edges halfway. |
| Relax | Reduces stretching in the selection, or everywhere without one. **Keep outlines** holds the border. Pins always stay. |
| Straighten | Makes a strip or grid of quads even. **Follow strip** goes on through connected quads. |

Split and Rip leave a gap of about a ten-thousandth of the image between the parts. Pinned points do not move. They add no cut marks, because cut marks belong to every map of the mesh. Stitch removes the cut marks on the edges it joins.

The **Relax Brush** evens out places under the pointer. [ and ] change its size.

**Live Unfold** lets pinned points lead. Pin a few points, select one and drag it. The rest of the piece unfolds around the pins.

**Stretch** under Show colors the map. Skewed Shapes compares angles, and Uneven Detail compares how much image each face gets.

## Unwrap by itself

**Smart UV Unwrap & Pack** in the inspector lays the whole mesh flat, gives every piece the same detail and packs the pieces. It cuts along sharp corners first. A piece that would fold over itself then gets more cuts, and only that piece. A barrel or an open pipe is rolled out with one straight cut at the back. A bent or closed surface is parted into the sides of a box, and into smaller patches where that is not enough. No face ends up on top of another.

For agents this is `uv_smart_unwrap`. `uv_unwrap_and_pack` works the same way unless `autoMarkSeams` is false. Scripts use the mesh operation `uvUnwrap`. The answer of both tools counts overlapping faces.

## Line up and pack

Align and even out the gaps between pieces, level them on their longest edge, stand them upright as in the scene, or stack pieces of the same shape. Pinned pieces stay.

**Pack Pieces** uses the options under Packing. It can turn pieces freely, in quarter turns or not at all, keep their sizes, give all the same detail, keep stacks together, pack only the selection, and fill a UDIM tile or an area you draw. Pinned pieces stay, and nothing is put on top of them. It also tries the simple layout and never returns one that fills less.

## Reuse a map

**Copy to Selected** gives the map to the other selected objects. They need the same faces in the same order. When other objects share a map with them, MacPoly names those and asks first. **Save Picture** writes a PNG of the outlines with a clear background.

When several objects share one mesh, the map says so before you change it, and **Change Only This One** separates the active object.

Paint keeps its place on the image, so it moves on the surface when the map changes. Before the first change of a painted map, MacPoly names the painted materials and asks. **Move the Paint** goes ahead, and later changes of that map do not ask again. Pins move nothing and do not ask.

## MCP

`uv_edit` runs all of this on faces, edges or corners by ID, and sets and clears pins. It refuses a mesh that several objects share unless `allowShared` is true. When a change moves paint, the result of `uv_edit`, `uv_project`, `uv_unwrap_and_pack` and `uv_smart_unwrap` has a `PAINT_MOVED` warning. `uv_layout_image` writes the PNG.

## Limits

* Relax, Live Unfold and Stretch measure the mesh itself. An uneven object scale is not taken into account. Apply the scale first.
* Relax holds points back where faces would turn over, so very crumpled places can stay stretched. Straighten or unfold them again.
* A piece that is collapsed to a line or a point is left alone by Relax, and a message says where it is.
* Straighten needs four-sided faces that form one regular strip or grid.
* Maps with more than 6,000 lines are drawn in the background, so lines can follow a fast zoom a moment later.
* Packing thousands of pieces can take a while. It runs in the background and can be stopped.
