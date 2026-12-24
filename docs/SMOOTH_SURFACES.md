# Smooth surfaces

A smooth surface is shaped by a grid of control points, also known as a NURBS surface. A few points make a large, even form, such as a car hood, a hull or a shell.

## Use

1. Open **Add** and pick Patch, Barrel, Smooth Ball or Smooth Ring under **Smooth Surfaces**. Or open an FBX file that contains one.
2. Choose **Edit Surface** in the inspector. Drag points in the picture, or select some and type exact values.
3. Choose **Apply**. The whole edit is one undo step.
4. **Convert** turns the surface, or a copy of it, into an ordinary mesh for the modeling tools.

| Setting | Meaning |
| --- | --- |
| Pull | Above 1 draws the surface closer to a point. Below 1 lets it go |
| Add Row | More points after the selected row. The shape stays exactly the same |
| Remove Row | Fewer points. The surface settles on the ones that stay |
| Smoothness | 1 is straight between points, 3 is usual, 8 is the most |
| Detail | Mesh faces between two rows of points |
| Turn Inside Out | Swaps front and back |

Sides that meet share their points, so balls and rings are closed. The ball and the round sides of the starting shapes are exact, whatever the detail.

Over MCP, `surface_edit` adds, reads, changes and converts surfaces.

## Files

Projects with a smooth surface need MacPoly 1.17. FBX import keeps untrimmed surfaces editable. Trimmed surfaces, and more than one surface on the same object, are left out and named in the import report. Every export writes the mesh and says so. Blender (.blend) export asks to convert the surface first.

A surface holds at most 1,024 rows in each direction and 65,536 points.
