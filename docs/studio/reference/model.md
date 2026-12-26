# Shape a mesh

Start from a primitive when proportions matter. Edit its surface once you know which edges and openings you need.

## Choose what to change

![Edit mode with Faces selected in the upper left and mesh tools on the left rail](../shots/model-edit.webp)

In **Model**, add a cube and adjust **Shape** in the inspector. Those dimensions remain editable until you change the mesh directly. Press **Tab** to enter Edit mode. The keys **1**, **2** and **3** select points, edges and faces. Shift-click extends a selection.

Try a recessed panel. Press **3**, click one face, press **I**, drag inward and press **Return**. Keep the center face selected, press **E** and push it slightly into the cube. Check the depth from the side before accepting.

## Keep edges adjustable

Select edges with **2** and use **⌘B** for a direct bevel. Drag for width and use brackets to change segments. If you will revisit the width, use **Object → Modifiers → Add** and search for Bevel. The stack runs top to bottom. Compare beveling before subdivision with beveling after it.

To restrict a modifier, use **Where → Only the Selection**. To make one change affect a whole family of parts, duplicate a linked mesh. Choose **Mesh → Make Mesh Unique** before breaking that relationship.

## Repeat a shape along a path

Select a curve and open **Procedural Shape**. Start with **Fence along a Curve**. Move a control point and inspect the spacing around a corner. When a connected part appears twice, inspect what enters the graph before editing individual copies.

[Illustrated reference](README.md) · [Mesh tools](../../MESH_EDITING.md) · [Cut and bevel](../../CUT_AND_BEVEL.md) · [Modifiers](../../MODIFIERS.md) · [Curves](../../CURVE_TOOLS.md) · [Geometry nodes](../../GEOMETRY_NODES.md)
