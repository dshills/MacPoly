# Try the modeling tools by hand

A short round with a real mouse through the tools of the **More** panel. It takes about 15 minutes. `ModelingToolsUITests` does the rows marked ● by itself.

## Before each row

1. Make a new project. Click **Cube** in the scene list and press Tab. This is the **plain cube**: 8 points, 6 faces.
2. If the row says **divided cube**, press Command-A, open **More** in the tool rail and choose **Divide in 2**. Now it has 26 points and 24 faces.
3. Press 1 for points, 2 for edges or 3 for faces, then select what the row says. Shift-click adds to the selection. Press Command-A to select everything.
4. Start the tool from **More**. Drag starts anywhere in the canvas.

To count points or faces, open **Find a Point, Edge or Face by Number** below the scene list. It shows the total.

## True for every tool with a number

| Do | Should happen |
| --- | --- |
| Start the tool | A preview shows at once, with Apply and Cancel at the top of the canvas and the values in the inspector |
| Drag right, then left | The number goes up, then down. It also shows beside the pointer |
| Drag with Shift held | The number changes ten times slower |
| Type `0.2` without clicking the canvas first | The number is exactly 0.2 |
| Press Escape | The shape is as it was |
| Press Return, then Command-Z once | The tool is applied, then completely gone |

Rip is different: the gap opens toward the side you drag to, in any direction.

## The tools

| | Tool | On | Select | Drag or type | Should happen |
| --- | --- | --- | --- | --- | --- |
| ● | Push/Pull | plain | top face | drag right | The top spreads wider and stays flat. Still 6 faces |
| ● | Solidify | plain | top face | type `0.2` | The top becomes a panel 0.2 m thick. 11 faces |
| | Shear | plain | everything | type `45` | The cube leans over sideways by 45°. The bottom and top stay flat |
| ● | Bevel Points | plain | the corner nearest to you | type `0.5` | The corner is cut off by one triangle. 7 faces |
| ● | Bevel Points | plain | the same corner | type `0.5`, then press `]` three times | The corner is round. 30 faces |
| ● | Rip | divided | the point in the middle of the top | drag to one side, then to the other without letting go | A gap opens toward the pointer and changes sides with it. 27 points |
| | Rip | divided | the two edges that make a straight line across the top | drag away from the line | The line opens like a mouth. 27 points |
| | Rip, **Fill Gap** on | divided | the point in the middle of the top | type `0.2`, then tick Fill Gap in the inspector | The gap is closed with new faces. 26 faces |
| | Offset Loops | divided | the same two edges | type `0.2` | A new line runs along each side of the old one. 28 faces |
| ● | Collapse | plain | top face | Return | The top shrinks to one point, like a pyramid. 5 faces |
| ● | Flat Areas | divided | everything | Return | The plain cube is back. 6 faces |
| ● | Coarser | divided | everything | Return | The plain cube is back. 6 faces |
| | Tris to Quads | plain | everything, after **Mesh > Triangulate Mesh** | Return | 12 triangles become 6 square faces |

**Intersect** needs two shapes in one object:

1. In Object mode, choose **Duplicate** (Shift-Command-D) and move the copy by about half its size along all three arrows.
2. Select both cubes and choose **Join Selected Meshes**. Press Tab, then 3.
3. Select the six faces of one cube. Start **Intersect** and press Return.

New edges should run exactly where the two cubes cross. No face should be missing, and Command-Z once should remove the edges.

**Bevel edges** (Command-B, or **Bevel** in the rail): select one edge of the plain cube and drag. In the inspector, move **Profile** from 0 to 1. The edge should go from hollow, through straight (0.25) and round (0.5), to square. Then select all edges and try **Corner**: Smooth, Flat and Point. The corners should stay closed each time.

**Delete Loop**, **Wireframe Faces** and the choices of Intersect:

| Tool | On | Select | Do | Should happen |
| --- | --- | --- | --- | --- |
| Delete Loop | divided | one edge of the line across the top | Return | The whole line around the cube is gone and the surface stays closed |
| Wireframe Faces | divided | everything | drag right | The faces become bars, and the bars get wider |
| Intersect | two joined cubes, see above | the six faces of one cube | set **Result** to Combine, then Subtract, then Keep Overlap | One closed shape each time: both, the first without the second, only the shared part |

## Shapes and exact edges

| Do | Should happen |
| --- | --- |
| Open **Add** and click **Geo Sphere** | A ball in a calm color stands on the ground and is selected |
| In the inspector, open **Shape** and set Detail to `1` | The ball has 20 flat triangles. Command-Z once brings the round one back |
| Add a **Tube**, look inside, then tick **Closed Ends** | The inside is visible, then both ends are closed |
| Press Tab, move one point, press Tab again | **Shape** is gone from the inspector. Undo brings it back |
| On the plain cube, select two edges on opposite sides and type Length `1` under **Selected Edges** | Both edges are 1 m long and stay centered |
| Add a **Bevel** modifier, set More > Where to **Weighted Edges**, then type Bevel Weight `100` for one edge and `30` for another | The first gets a wide bevel, the second a narrow one, the others none |

## Smooth surfaces

| Do | Should happen |
| --- | --- |
| Open **Add** and click **Patch** under Smooth Surfaces | A smooth arch stands on the ground |
| Choose **Edit Surface** in the inspector and drag a point in the picture | The lines of the surface follow the point |
| Drag beside the points | The view turns and nothing else changes |
| Click a point and choose **Add Row** | A new row of points is selected and the surface looks the same |
| Choose Apply, then press Command-Z once | The whole edit is gone |
| Choose **Convert > Convert in Place**, then press Tab | It is an ordinary mesh with points, edges and faces |

## As a first-time user

| Do | Should happen |
| --- | --- |
| Open **More** with nothing selected and choose **Bevel Points** ● | The canvas switches to points, and the line at the bottom says what to select |
| Point at a tool in the panel | A short text says what it does |
| Make the window as small as it goes, then start **Rip** | The bar with Apply and Cancel covers neither the tool rail nor the view controls |

## When something is wrong

Note the row, what you saw instead, and what the line at the bottom of the window said. A picture of the whole window helps most.
