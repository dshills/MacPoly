# Editing curves

This page covers the part of curve editing that lives in the document: point edits, drawing, profiles, links, files and the MCP tools. For bending and repeating along a curve see [Bend and repeat along a curve](CURVE_TOOLS.md).

## Edits

Every edit takes a curve and a selection, and returns a new curve with the selection that belongs to it. One edit is one undo step. An edit that cannot be done says why, and nothing changes.

| Edit | Result | Refused when |
| --- | --- | --- |
| Move, rotate, scale | Moves points with their handles, or single handles. A soft radius lets neighbours follow | The object has a zero scale |
| Extrude | Adds a point beyond a chosen end | The point is not an open end |
| Insert | Adds a point on a segment. Bézier and polyline shapes stay within 1e-9 m | The place is not inside the segment |
| Delete | Joins the neighbours | Fewer than 2 points would stay, or 3 on a closed curve |
| Split | An open curve becomes two objects. A closed curve opens | The point is an end, or the curve is trimmed |
| Join | Two curves become one, or the ends of one curve close. Curves stay where they are in the world | Another object shares the curve, or either curve is trimmed |
| Open, close | Removes or adds the segment between the ends | It is open or closed already, start and end taper differ, or fewer than 3 points stay |
| Reverse | Runs the other way, with taper and trim swapped. A lopsided profile is mirrored | |
| Thickness, tilt | Factor and turn per point | The factor is not above 0 |

Inserting into or splitting a NURBS curve changes its shape near the edit, because its points only pull on the curve.

## Handles

| Type | Behaviour |
| --- | --- |
| Free | Stays where it is put |
| Aligned | Stays opposite the other handle and keeps its own length |
| Smooth | Follows the neighbouring points |
| Straight | Points at the neighbour |

Moving a Smooth handle by hand makes it Aligned. Moving a Straight one makes it Free. Curves from older files have no types: their handles act as Free and their shape does not change until a type is set.

## Drawing

Freehand strokes are fitted with few Bézier points. Every sample lies within the tolerance of the result. Turns sharper than the corner angle stay corners, and pressure becomes point thickness. A stroke may have 20,000 samples.

## Profiles

A tube is round, or sweeps a profile: a ready-made shape, one drawn by hand, or the shape of another curve. One unit of a profile is the tube radius, so radius, point thickness and taper scale every profile. An outline may have 512 sides. An open profile makes a ribbon without caps.

## Links

A tube can take its profile from another curve, and text can run along one. Both store a copy of that curve and a link to it.

- When the source curve changes, its users are rebuilt in the same command, so one undo returns all of them.
- A source seen from the side is read along the axis it faces most. It starts at its real size.
- When the source is deleted or converted to a mesh, users keep their last shape and lose the link.
- A user that cannot be rebuilt, or is locked, skinned or has shape keys, keeps its last good mesh. The command names it (`CURVE_LINK_KEPT`). It follows again after the next change of either side that works.
- A link copies only the path of its source. Two curves that use each other therefore do not loop.
- Duplicating or importing a curve together with its user links the new pair to each other. Duplicating the user alone keeps the link to the original.
- In one batch, add the source before its user.

The Curve to Mesh node takes its profile from its own socket and ignores the profile of the curve object.

## Files

Handle types, profiles and text links are saved exactly. A file that uses one of them requires `curve-tools.v1` and reader 1.16.0. A file without them is written byte for byte as before and opens in older versions.

Library links, appends and packed imports give copies new IDs, and links move with them. Collection export writes finished meshes and needs no links.

## MCP

`curve_draw` makes a curve from world positions, placed or fitted, or continues an end of an existing one. `curve_edit` does every edit above and sets profiles, taper, curve type and the curve that text follows. Start with its `inspect` action, which lists the points.

## Speed

A drag step reuses the faces and texture coordinates of the last tube when only positions change. The result is the same mesh that a full build makes, which a test checks.

Measured with a Release build on a Mac that other work shared (load average 16). Each step moves points, runs the preview command and builds the mesh. It does not include drawing.

| Curve | Vertices | 95th percentile |
| --- | --- | --- |
| 200 Bézier points, one or all points moved | 28,668 | 2.2 ms |
| 400 points | 57,468 | 3.5 ms |
| 800 points | 115,068 | 6.3 ms |
| 200 points, tube folds at every bend | 28,668 | 54 ms |
| Profile curve edited, 200-point tube follows | 76,512 | 95 ms |

The last two build all faces at every step, as does the first step of a drag (about 35 ms for 200 points). `simplified(maxVertices:)` lowers samples and sides for a preview. Use it above 200,000 vertices, or whenever a step takes longer than 16 ms. Releasing the mouse commits full detail.

## Sharp corners

A curve passes a corner in its middle direction. The usual tangent leans to the longer side. Where that makes the curve point backwards, the sweep now aims exactly between both sides instead of refusing the curve. Curves that worked before keep their frames. A path that turns straight back on itself is still refused, as is a profile that crosses itself while its ends are closed.

Where a tube is wider than its bend, the faces along it fold over themselves. Such a curve used to be refused. Now only the folded faces become triangles, and all other tubes keep the exact mesh they had. The Curve to Mesh node still refuses them.
