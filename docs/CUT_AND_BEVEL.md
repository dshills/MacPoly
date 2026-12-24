# Cut and bevel

## Knife

The Knife cuts a line across a mesh along the points you click.

1. Select a mesh and enter Edit mode.
2. Choose **Mesh > Knife**, or **More > Knife** in the tool rail.
3. Click where the cut starts, then click each place where it turns or ends. A point can be on a vertex, on an edge or inside a face. The line crosses every face between two points as you see them, and it is drawn before you apply it.
4. Press Return to cut. The new edges are selected, and one Undo takes the whole cut back.

| Key or control | What it does |
| --- | --- |
| Return, **Apply** | Makes the cut |
| Escape, **Cancel** | Stops and changes nothing |
| Delete, **Remove Last** | Takes back the last point |
| **Snap Middles** | Jumps to the middle of an edge when the pointer is near it. Points always snap |
| **Cut Through** | Also cuts the side you cannot see |
| **Close Loop** | Joins the last point to the first. Clicking the first point does the same. Needs three points |

Hold Option and drag to turn the view between clicks. Each part of the path keeps the view it was clicked in.

When several meshes are being edited, the path belongs to the mesh under your first click. If that mesh changes while a path is open, for example through Undo, the path starts again.

**Knife Between Edges** is still there. It joins two selected edges at exact fractions.

### How open ends and loops are joined

Faces in MacPoly are simple outlines without holes or loose ends, so the Knife adds edges where a cut would leave one:

- A cut that ends inside a face is joined in a straight line to the nearest corner or cut point it can reach.
- A closed loop inside one face is joined to the outline of that face by two edges.

In a face crowded with cuts, an open end may have no clear line to join. The cut is then refused, and the message names the face.

These joining edges are not part of the selected result. To avoid them, end the cut on an edge or a vertex.

### Cut Through

With Cut Through on, the cut also passes through hidden faces between the two lines of sight. Without perspective, a side that lies exactly along the line of sight is cut too, so a cut from edge to edge goes all the way around a box.

### What is kept

Both parts of a cut face keep its material and smoothing. New corners take their UV coordinates, in every map, and their colors from the face they lie in. Both halves of a split edge keep its sharp mark, seam and crease. Vertices do not move.

A mesh with a skin or shape keys cannot get new vertices. The message says so and nothing changes.

## Bevel

Bevel accepts corners where any number of selected edges meet, and selected edges that end on an open border. The Bevel modifier does the same. A border edge itself cannot be beveled, as it has a face on one side only.

Edges that are not selected keep their sharp mark, seam and crease when a bevel moves their ends.

The tool and the modifier share these choices:

| Choice | What it does |
| --- | --- |
| **Segments** | Faces across the curve, from 1 to 32 |
| **Profile** | The curve from edge to edge. 0 is hollow, 0.25 straight, 0.5 round and 1 square |
| **Corner** | How strips meet where edges come together. Smooth makes a rounded patch, part of a sphere on a cube. Flat cuts the corner off with one face. Point lets the strips run on until they meet in a sharp corner |

To round corners instead of edges, use **More > Bevel Points**, or set the modifier to **Corners**. The modifier leaves places alone where an edge only runs straight through, unless it works **Everywhere**. A bevel with these choices keeps textures in place.

When a width does not fit, nothing changes. The message names the place and a width that works there, found by trying smaller ones.

Some selections cannot be beveled at any width. This happens at very sharp angles between neighboring edges, such as next to the pole of a sphere or at the slivers a Boolean can leave. The message names the place to leave out.

A nearly square Smooth profile can be too tight for a slanted corner. That corner is then cut straight, which looks almost the same. Where no flat face or clean point fits, the corner is rounded. The bevel always works, and a note says how many corners differ: at the bottom of the window for the tool, in the modifier's own panel, and for agents in the `notes` of `mesh_bevel` or, for a modifier, in `scene_validate`.

Known limits:

- A hollow profile, below 0.25, is limited at corners that are sharper than those of a box, because the curves would reach past each other. The note then says how many corners are less hollow. With 8 or more segments, a few faces can still overlap at a Flat corner of six edges, or at a Point corner between very different widths.
- Where three edges meet, widths up to about two to one give clean corners. Where one edge is much wider than another, or where four or more edges of different widths meet, a corner can still show a notch or be rounded instead.

Bevel modifiers saved by versions before 1.17 keep the corners they had. **Use Rounder Corners** in the modifier gives them the new ones. Scripts do the same by setting `earlierCorners` to false.

## MCP

`mesh_cut` cuts along explicit points in the object's local space.

```json
{"object": "Cube", "points": [{"edgeID": 4, "fraction": 0.25}, {"position": [0.2, 0.5, 0.1]}, {"vertexID": 7}], "closed": false}
```

A point has a `vertexID`, an `edgeID` with an optional `fraction`, or a `faceID` with a `position`. A `position` alone is taken to the nearest place within 1% of the mesh size. Points on one face are joined there. Others are joined as seen from `eye`, along `direction`, or by default looking straight at the surface between them. `through` also cuts the hidden side. The reply lists the edges along the cut in `cutEdgeIDs`.

`mesh_bevel` takes the same edges as the Bevel tool.

## Scripts and `macpoly automate`

The `cut` operation of `mesh.edit` takes its points as one list of numbers, x, y and z for each point, on the surface in the object's own space. `closed`, `through` and `direction` work as above. Its result is the edges along the cut.

```json
{"op": "mesh.edit", "id": "<object>", "operation": "cut", "target": "all", "settings": {"points": [-0.5, 0.5, 0, 0.5, 0.5, 0]}}
```
